// @ts-nocheck
import { basename, extname, resolve } from 'node:path';
import { readFile } from 'node:fs/promises';
import { walk } from '../sources/local.js';
import { parseDocument, supportedExtensions } from '../parsers/index.js';
import { chunkDocument } from './chunking.js';
import { sha256File, sha256Text } from '../util/fs.js';
import { stableId, id } from './ids.js';
import { extractDomains } from '../domains/index.js';
import { NotionSource } from '../sources/notion.js';
import { extractEntities } from './entities.js';
export class Indexer {
    db;
    cfg;
    embeddings;
    constructor(db, cfg, embeddings) {
        this.db = db;
        this.cfg = cfg;
        this.embeddings = embeddings;
    }
    // Never suspend while a SQLite write transaction owns the database lock.
    async prepareChunks(parsed, documentId) {
        const prepared = [];
        for (const chunk of chunkDocument(parsed)) {
            const hash = sha256Text(chunk.text);
            let embedding = null;
            try {
                embedding = await this.embeddings.embed(chunk.text);
            }
            catch { }
            prepared.push({ chunk, chunkId: stableId('chk', `${documentId}:${chunk.ordinal}:${hash}`), hash, embedding, provider: embedding ? this.embeddings.id : null });
        }
        return prepared;
    }
    async purgeExpiredIndexData(retentionDays = 30) {
        const days = Math.max(1, Math.floor(retentionDays));
        const expired = this.db.db.prepare(`SELECT id FROM documents WHERE deleted_at IS NOT NULL AND julianday(deleted_at) < julianday('now') - ? AND NOT EXISTS (SELECT 1 FROM medical_observations m WHERE m.source_document_id = documents.id AND m.verified = 1)`).all(days);
        await this.db.beginWrite();
        try {
            // DL-03 historical & orphan derived-content purge: tombstones (even inside the
            // retention window) and dangling document_ids must never retain derived body text
            // in chunks/chunks_fts. User-verified medical observations and user_correction
            // structured records are strictly preserved.
            this.db.db.prepare('DELETE FROM chunks_fts WHERE document_id NOT IN (SELECT id FROM documents WHERE deleted_at IS NULL)').run();
            const purgedChunks = Number(this.db.db.prepare('DELETE FROM chunks WHERE document_id NOT IN (SELECT id FROM documents WHERE deleted_at IS NULL)').run().changes || 0);
            this.db.db.prepare('DELETE FROM document_entities WHERE document_id NOT IN (SELECT id FROM documents WHERE deleted_at IS NULL)').run();
            this.db.db.prepare('DELETE FROM structured_records WHERE authority != ? AND source_document_id NOT IN (SELECT id FROM documents WHERE deleted_at IS NULL)').run('user_correction');
            let purgedDocuments = 0;
            const delDoc = this.db.db.prepare('DELETE FROM documents WHERE id=?');
            for (const row of expired) {
                purgedDocuments += Number(delDoc.run(row.id).changes || 0);
            }
            const purgedSyncStates = Number(this.db.db.prepare(`DELETE FROM sync_state WHERE julianday(last_scan_at) < julianday('now') - ? AND NOT EXISTS (SELECT 1 FROM documents WHERE documents.source_id = sync_state.source_id)`).run(days).changes || 0);
            this.db.db.exec('COMMIT');
            return { purgedDocuments, purgedChunks, purgedSyncStates };
        }
        catch (error) {
            this.db.db.exec('ROLLBACK');
            throw error;
        }
    }
    async pruneHistoryTables(retentionDays = 30) {
        const days = Math.max(1, Math.floor(retentionDays));
        await this.db.beginWrite();
        try {
            const prunedCorrections = Number(this.db.db.prepare(`
    DELETE FROM corrections
    WHERE rowid NOT IN (
      SELECT MAX(rowid) FROM corrections GROUP BY target_id, field
    )
   `).run().changes || 0);
            const trimmedMutations = Number(this.db.db.prepare(`
    UPDATE mutations
    SET before_json = NULL, after_json = NULL
    WHERE (before_json IS NOT NULL OR after_json IS NOT NULL)
      AND julianday(timestamp) < julianday('now') - ?
      AND (
        undone_at IS NOT NULL
        OR rowid NOT IN (
          SELECT MAX(rowid) FROM mutations WHERE undone_at IS NULL GROUP BY uri
        )
      )
   `).run(days).changes || 0);
            this.db.db.exec('COMMIT');
            return { prunedCorrections, trimmedMutations };
        }
        catch (error) {
            this.db.db.exec('ROLLBACK');
            throw error;
        }
    }
    async syncAll() { const stats = { sources: 0, scanned: 0, indexed: 0, skipped: 0, errors: [] }; const roots = this.cfg.sourceRoots.filter(x => x.enabled !== false); for (const s of roots) {
        stats.sources++;
        const nestedExcludes = roots.filter(x => x.id !== s.id && resolve(x.root).startsWith(resolve(s.root) + '/')).map(x => x.root);
        const configuredExcludes = (s.exclude || []).map((x) => resolve(s.root, x));
        const excludes = [...nestedExcludes, ...configuredExcludes];
        const r = await this.syncRoot(s.id, s.type, s.name, s.root, excludes);
        stats.scanned += r.scanned;
        stats.indexed += r.indexed;
        stats.skipped += r.skipped;
        stats.errors.push(...r.errors);
    } if (this.cfg.notion?.enabled) {
        const r = this.cfg.notion.auth === 'notion_snapshot' && this.cfg.notion.snapshotPath ? await this.syncNotionSnapshot(this.cfg.notion.snapshotPath) : this.cfg.notion.token ? await this.syncNotion() : null;
        if (r) {
            stats.sources++;
            stats.scanned += r.scanned;
            stats.indexed += r.indexed;
            stats.skipped += r.skipped;
            stats.errors.push(...r.errors);
        }
    } return stats; }
    refreshPathTags(documentId, path) {
        const row = this.db.db.prepare('SELECT tags_json FROM documents WHERE id=?').get(documentId);
        if (!row)
            return;
        const prev = JSON.parse(row.tags_json || '[]');
        const next = [...catalogTagsForPath(path, prev)];
        if (JSON.stringify(prev) !== JSON.stringify(next))
            this.db.db.prepare('UPDATE documents SET tags_json=? WHERE id=?').run(JSON.stringify(next), documentId);
    }
    // The tombstone and its derived rows are one atomic state transition.
    // A scan must not delete documents indexed by another writer after it began.
    async finalizeMissingDocuments(sourceId, seen, scanStartedAt) {
        const precheck = this.db.db.prepare('SELECT id,uri FROM documents WHERE source_id=? AND deleted_at IS NULL AND (last_indexed_at IS NULL OR last_indexed_at<=?)').all(sourceId, scanStartedAt);
        if (!precheck.some((row) => !seen.has(row.uri)))
            return 0;
        await this.db.beginWrite();
        try {
            const rows = this.db.db.prepare('SELECT id,uri FROM documents WHERE source_id=? AND deleted_at IS NULL AND (last_indexed_at IS NULL OR last_indexed_at<=?)').all(sourceId, scanStartedAt);
            const mark = this.db.db.prepare("UPDATE documents SET deleted_at=?,index_status='deleted' WHERE id=?");
            const purgeFTS = this.db.db.prepare('DELETE FROM chunks_fts WHERE document_id=?');
            const purgeChunks = this.db.db.prepare('DELETE FROM chunks WHERE document_id=?');
            let deleted = 0;
            for (const row of rows) {
                if (!seen.has(row.uri)) {
                    mark.run(new Date().toISOString(), row.id);
                    purgeFTS.run(row.id);
                    purgeChunks.run(row.id);
                    deleted++;
                }
            }
            this.db.db.exec('COMMIT');
            return deleted;
        }
        catch (error) {
            this.db.db.exec('ROLLBACK');
            throw error;
        }
    }
    async syncRoot(sourceId, sourceType, name, root, excludeRoots = []) {
        const now = new Date().toISOString();
        const existingSource = this.db.db.prepare('SELECT type,name,root_uri,enabled FROM sources WHERE id=?').get(sourceId);
        if (!existingSource || existingSource.type !== sourceType || existingSource.name !== name || existingSource.root_uri !== root || Number(existingSource.enabled) !== 1) {
            this.db.db.prepare(`INSERT INTO sources(id,type,name,root_uri,enabled,created_at,updated_at) VALUES(?,?,?,?,1,?,?) ON CONFLICT(id) DO UPDATE SET type=excluded.type,name=excluded.name,root_uri=excluded.root_uri,enabled=1,updated_at=excluded.updated_at`).run(sourceId, sourceType, name, root, now, now);
        }
        const stats = { scanned: 0, indexed: 0, skipped: 0, errors: [] };
        const seen = new Set();
        let scanFailed = false;
        for await (const e of walk(root, excludeRoots, (failedPath, error) => { scanFailed = true; stats.errors.push({ path: failedPath, error: String(error) }); })) {
            stats.scanned++;
            seen.add(e.path);
            try {
                const existing = this.db.db.prepare('SELECT id,content_hash,modified_at,size,index_status,last_indexed_at,tags_json FROM documents WHERE uri=? AND deleted_at IS NULL').get(e.path);
                if (existing)
                    this.refreshPathTags(existing.id, e.path);
                const unchanged = existing && existing.modified_at === e.modifiedAt && Number(existing.size) === e.size;
                if (unchanged && existing.content_hash) {
                    stats.skipped++;
                    continue;
                }
                if (unchanged && existing.index_status === 'deferred' && existing.last_indexed_at && Date.now() - Date.parse(existing.last_indexed_at) < 6 * 60 * 60 * 1000) {
                    stats.skipped++;
                    continue;
                }
                if (!supportedExtensions.has(extname(e.path).toLowerCase())) {
                    if (unchanged && existing?.index_status === 'metadata_only') {
                        stats.skipped++;
                        continue;
                    }
                    await this.indexMetadataOnlyFile(sourceId, sourceType, e.path, e.modifiedAt, e.createdAt, e.size);
                    stats.indexed++;
                    continue;
                }
                const hash = await sha256File(e.path);
                if (existing?.content_hash === hash) {
                    this.db.db.prepare('UPDATE documents SET modified_at=?,size=?,deleted_at=NULL WHERE id=?').run(e.modifiedAt, e.size, existing.id);
                    stats.skipped++;
                    continue;
                }
                const indexed = await this.indexFile(sourceId, sourceType, e.path, e.modifiedAt, e.createdAt, e.size, hash);
                if (indexed)
                    stats.indexed++;
                else
                    stats.skipped++;
            }
            catch (err) {
                if (isDeferredReadError(err)) {
                    await this.indexDeferredFile(sourceId, sourceType, e.path, e.modifiedAt, e.createdAt, e.size, err);
                    stats.indexed++;
                }
                else {
                    stats.errors.push({ path: e.path, error: String(err?.message || err) });
                }
            }
        }
        const deleted = !scanFailed ? await this.finalizeMissingDocuments(sourceId, seen, now) : 0;
        const nextStatsJson = JSON.stringify(stats);
        const nextLastError = scanFailed ? JSON.stringify(stats.errors[0]) : null;
        const existingSync = this.db.db.prepare('SELECT stats_json,last_error FROM sync_state WHERE source_id=?').get(sourceId);
        if (!existingSync || stats.indexed > 0 || deleted > 0 || scanFailed || existingSync.last_error !== nextLastError) {
            this.db.db.prepare(`INSERT INTO sync_state(source_id,last_scan_at,stats_json,last_error) VALUES(?,?,?,?) ON CONFLICT(source_id) DO UPDATE SET last_scan_at=excluded.last_scan_at,stats_json=excluded.stats_json,last_error=excluded.last_error`).run(sourceId, now, nextStatsJson, nextLastError);
        }
        return stats;
    }
    async indexMetadataOnlyFile(sourceId, sourceType, path, modifiedAt, createdAt, size) {
        const documentId = stableId('doc', path);
        const now = new Date().toISOString();
        await this.db.beginWrite();
        try {
            this.db.db.prepare(`INSERT INTO documents(id,source_id,source_type,uri,canonical_uri,title,mime_type,created_at,modified_at,content_hash,size,document_type,tags_json,index_status,last_indexed_at,metadata_json,deleted_at)
    VALUES(?,?,?,?,?,?,?,?,?,NULL,?,'generic','[]','metadata_only',?,?,NULL)
    ON CONFLICT(id) DO UPDATE SET source_id=excluded.source_id,source_type=excluded.source_type,title=excluded.title,mime_type=excluded.mime_type,modified_at=excluded.modified_at,content_hash=NULL,size=excluded.size,index_status='metadata_only',last_indexed_at=excluded.last_indexed_at,metadata_json=excluded.metadata_json,deleted_at=NULL`)
                .run(documentId, sourceId, sourceType, path, path, basename(path), 'application/octet-stream', createdAt, modifiedAt, size, now, JSON.stringify({ availability: 'filename_only', reason: 'unsupported_content_type' }));
            this.db.db.prepare('DELETE FROM chunks_fts WHERE document_id=?').run(documentId);
            this.db.db.prepare('DELETE FROM chunks WHERE document_id=?').run(documentId);
            this.db.db.prepare('DELETE FROM medical_observations WHERE source_document_id=? AND verified=0').run(documentId);
            this.db.db.prepare('DELETE FROM structured_records WHERE source_document_id=? AND authority != ?').run(documentId, 'user_correction');
            this.db.db.prepare('DELETE FROM document_entities WHERE document_id=?').run(documentId);
            this.db.db.exec('COMMIT');
        }
        catch (e) {
            this.db.db.exec('ROLLBACK');
            throw e;
        }
        this.refreshPathTags(documentId, path);
        return documentId;
    }
    async indexDeferredFile(sourceId, sourceType, path, modifiedAt, createdAt, size, error) { const documentId = stableId('doc', path); const now = new Date().toISOString(); const title = basename(path); const metadata = { availability: 'cloud_placeholder', readError: String(error?.message || error), errno: error?.errno ?? null, code: error?.code ?? null }; await this.db.beginWrite(); try {
        this.db.db.prepare(`INSERT INTO documents(id,source_id,source_type,uri,canonical_uri,title,mime_type,created_at,modified_at,content_hash,size,document_type,tags_json,index_status,last_indexed_at,metadata_json,deleted_at) VALUES(?,?,?,?,?,?,?,?,?,NULL,?,?,'[]','deferred',?,?,NULL) ON CONFLICT(id) DO UPDATE SET source_id=excluded.source_id,source_type=excluded.source_type,title=excluded.title,modified_at=excluded.modified_at,content_hash=NULL,size=excluded.size,index_status='deferred',last_indexed_at=excluded.last_indexed_at,metadata_json=excluded.metadata_json,deleted_at=NULL`).run(documentId, sourceId, sourceType, path, path, title, 'application/octet-stream', createdAt, modifiedAt, size, 'generic', now, JSON.stringify(metadata));
        this.db.db.prepare('DELETE FROM chunks_fts WHERE document_id=?').run(documentId);
        this.db.db.prepare('DELETE FROM chunks WHERE document_id=?').run(documentId);
        this.db.db.prepare('DELETE FROM medical_observations WHERE source_document_id=? AND verified=0').run(documentId);
        this.db.db.prepare('DELETE FROM structured_records WHERE source_document_id=? AND authority != ?').run(documentId, 'user_correction');
        this.db.db.prepare('DELETE FROM document_entities WHERE document_id=?').run(documentId);
        this.db.db.exec('COMMIT');
    }
    catch (e) {
        this.db.db.exec('ROLLBACK');
        throw e;
    } this.refreshPathTags(documentId, path); return documentId; }
    async indexFile(sourceId, sourceType, path, modifiedAt, createdAt, size, hash, expectedManagedMutationId) { const h = hash || await sha256File(path); const parsed = await parseDocument(path); const existing = this.db.db.prepare('SELECT id FROM documents WHERE uri=?').get(path); const documentId = existing?.id || stableId('doc', path); const observedDate = inferObservedDate(path, parsed.text, modifiedAt); const domain = extractDomains(parsed.text, observedDate); const title = String(parsed.metadata.title || basename(path)); const indexStatus = path.toLowerCase().endsWith('.pdf') && !parsed.text.trim() ? 'metadata_only' : 'indexed'; const catalogTags = catalogTagsForPath(path, domain.tags || []); const preparedChunks = await this.prepareChunks(parsed, documentId); const now = new Date().toISOString(); await this.db.beginWrite(); try {
        if ((await sha256File(path)) !== h) {
            this.db.db.exec('ROLLBACK');
            return null;
        }
        if (expectedManagedMutationId !== undefined) {
            const latest = this.db.db.prepare('SELECT id FROM mutations WHERE uri=? AND undone_at IS NULL ORDER BY rowid DESC LIMIT 1').get(path);
            if ((latest?.id ?? '') !== expectedManagedMutationId) {
                this.db.db.exec('ROLLBACK');
                return null;
            }
        }
        this.db.db.prepare(`INSERT INTO documents(id,source_id,source_type,uri,canonical_uri,title,mime_type,created_at,modified_at,content_hash,size,document_type,tags_json,index_status,last_indexed_at,metadata_json,deleted_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,NULL) ON CONFLICT(id) DO UPDATE SET source_id=excluded.source_id,source_type=excluded.source_type,title=excluded.title,modified_at=excluded.modified_at,content_hash=excluded.content_hash,size=excluded.size,document_type=excluded.document_type,tags_json=excluded.tags_json,index_status=excluded.index_status,last_indexed_at=excluded.last_indexed_at,metadata_json=excluded.metadata_json,deleted_at=NULL`).run(documentId, sourceId, sourceType, path, path, title, 'application/octet-stream', createdAt, modifiedAt, h, size, domain.documentType || 'generic', JSON.stringify([...catalogTags]), indexStatus, now, JSON.stringify(parsed.metadata));
        this.db.db.prepare('DELETE FROM chunks_fts WHERE document_id=?').run(documentId);
        this.db.db.prepare('DELETE FROM chunks WHERE document_id=?').run(documentId);
        this.db.db.prepare('DELETE FROM medical_observations WHERE source_document_id=? AND verified=0').run(documentId);
        this.db.db.prepare('DELETE FROM structured_records WHERE source_document_id=? AND authority != ?').run(documentId, 'user_correction');
        this.db.db.prepare('DELETE FROM document_entities WHERE document_id=?').run(documentId);
        for (const { chunk: c, chunkId, hash: contentHash, embedding: emb, provider } of preparedChunks) {
            this.db.db.prepare('INSERT INTO chunks(id,document_id,ordinal,text,start_offset,end_offset,page,heading_path,embedding_json,embedding_provider,embedding_dim,content_hash) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)').run(chunkId, documentId, c.ordinal, c.text, c.startOffset ?? null, c.endOffset ?? null, c.page ?? null, c.headingPath ?? null, emb ? JSON.stringify(emb) : null, provider, emb?.length ?? null, contentHash);
            this.db.db.prepare('INSERT INTO chunks_fts(chunk_id,document_id,title,text) VALUES(?,?,?,?)').run(chunkId, documentId, title, c.text);
        }
        for (const o of domain.observations || []) {
            const corrected = this.db.db.prepare(`SELECT id FROM medical_observations WHERE source_document_id=? AND observation_type=? AND verified=1 LIMIT 1`).get(documentId, o.observationType);
            if (!corrected)
                this.db.db.prepare('INSERT INTO medical_observations(id,observation_type,value,unit,observed_at,source_document_id,source_anchor,extraction_method,confidence,verified,created_at) VALUES(?,?,?,?,?,?,?,?,?,0,?)').run(id(), o.observationType, o.value, o.unit || null, o.observedAt || null, documentId, o.sourceAnchor || null, o.extractionMethod || 'automatic', o.confidence ?? 0.8, now);
        }
        for (const e of extractEntities(parsed.text)) {
            const entityId = stableId('ent', `${e.type}:${e.name.toLowerCase()}`);
            this.db.db.prepare(`INSERT INTO entities(id,type,name,normalized_name,created_at,updated_at) VALUES(?,?,?,?,?,?) ON CONFLICT(type,normalized_name) DO UPDATE SET name=excluded.name,updated_at=excluded.updated_at`).run(entityId, e.type, e.name, e.name.toLowerCase(), now, now);
            this.db.db.prepare('INSERT OR REPLACE INTO document_entities(document_id,entity_id,relation,source_anchor,confidence) VALUES(?,?,?,?,?)').run(documentId, entityId, e.relation, e.anchor || null, e.confidence);
        }
        for (const r of domain.records || [])
            this.db.db.prepare('INSERT INTO structured_records(id,domain,record_type,entity_key,data_json,source_document_id,authority,confidence,observed_at,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)').run(id(), r.domain, r.recordType, r.entityKey, JSON.stringify(r.data), documentId, r.authority || 'automatic_extraction', r.confidence ?? 0.8, r.observedAt || null, now, now);
        this.db.db.exec('COMMIT');
    }
    catch (e) {
        this.db.db.exec('ROLLBACK');
        throw e;
    } return documentId; }
    async syncNotionSnapshot(snapshotPath) { const sourceId = 'notion'; const now = new Date().toISOString(); const stats = { scanned: 0, indexed: 0, skipped: 0, errors: [] }; const seen = new Set(); try {
        const snapshot = JSON.parse(await readFile(snapshotPath, 'utf8'));
        const entries = snapshot.results ?? snapshot.pages;
        if (!Array.isArray(entries) || snapshot.has_more === true || entries.some((x) => !x || typeof x !== 'object' || (x.object === 'page' && (typeof x.id !== 'string' || !x.id.trim()))))
            throw new Error('Incomplete or invalid Notion snapshot; existing index retained');
        const pages = entries.filter((x) => x.object === 'page');
        const rootUri = snapshot.workspaceId ? `notion://workspace/${snapshot.workspaceId}` : 'notion://workspace';
        this.db.db.prepare(`INSERT INTO sources(id,type,name,root_uri,enabled,config_json,created_at,updated_at) VALUES(?,?,?,?,1,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,root_uri=excluded.root_uri,config_json=excluded.config_json,updated_at=excluded.updated_at`).run(sourceId, 'notion', snapshot.workspaceName ? `Notion · ${snapshot.workspaceName}` : 'Notion', rootUri, JSON.stringify({ mode: 'metadata_snapshot', snapshotPath, fetchedAt: snapshot.fetchedAt || null }), now, now);
        for (const page of pages) {
            stats.scanned++;
            const uri = `notion://${page.id}`;
            seen.add(uri);
            try {
                const title = String(page.title || notionTitle(page) || `Notion ${page.id}`);
                const modifiedAt = page.last_edited_time || snapshot.fetchedAt || now;
                const text = title;
                const hash = sha256Text(JSON.stringify({ title, modifiedAt, parent: page.parent || null, url: page.url || null }));
                const existing = this.db.db.prepare('SELECT id,content_hash FROM documents WHERE uri=? AND deleted_at IS NULL').get(uri);
                if (existing?.content_hash === hash) {
                    stats.skipped++;
                    continue;
                }
                await this.indexVirtualDocument(sourceId, 'notion', uri, title, text, modifiedAt, hash, { notionPageId: page.id, url: page.url || null, parent: page.parent || null, availability: 'metadata_snapshot', fetchedAt: snapshot.fetchedAt || null, workspaceId: snapshot.workspaceId || null });
                stats.indexed++;
            }
            catch (e) {
                stats.errors.push({ page: page.id, error: String(e?.message || e) });
            }
        }
        await this.finalizeMissingDocuments(sourceId, seen, now);
    }
    catch (e) {
        stats.errors.push({ source: 'notion_snapshot', error: String(e?.message || e) });
    } this.db.db.prepare(`INSERT INTO sync_state(source_id,last_scan_at,stats_json,last_error) VALUES(?,?,?,?) ON CONFLICT(source_id) DO UPDATE SET last_scan_at=excluded.last_scan_at,stats_json=excluded.stats_json,last_error=excluded.last_error`).run(sourceId, now, JSON.stringify(stats), stats.errors.length ? JSON.stringify(stats.errors[0]) : null); return stats; }
    async syncNotion() { const sourceId = 'notion'; const now = new Date().toISOString(); this.db.db.prepare(`INSERT INTO sources(id,type,name,root_uri,enabled,created_at,updated_at) VALUES(?,?,?,?,1,?,?) ON CONFLICT(id) DO UPDATE SET updated_at=excluded.updated_at`).run(sourceId, 'notion', 'Notion', 'notion://workspace', now, now); const stats = { scanned: 0, indexed: 0, skipped: 0, errors: [] }; try {
        const notion = new NotionSource(this.cfg.notion.token);
        let cursor = undefined;
        do {
            const body = await notion.search('', cursor);
            for (const page of body.results || []) {
                if (page.object !== 'page')
                    continue;
                stats.scanned++;
                try {
                    const title = notionTitle(page) || `Notion ${page.id}`;
                    const blocks = await notion.pageBlocks(page.id);
                    const text = notion.blocksToText(blocks);
                    const uri = `notion://${page.id}`;
                    const hash = sha256Text(text);
                    const existing = this.db.db.prepare('SELECT id,content_hash FROM documents WHERE uri=? AND deleted_at IS NULL').get(uri);
                    if (existing?.content_hash === hash) {
                        stats.skipped++;
                        continue;
                    }
                    await this.indexVirtualDocument(sourceId, 'notion', uri, title, text, page.last_edited_time || now, hash, { notionPageId: page.id, url: page.url });
                    stats.indexed++;
                }
                catch (e) {
                    stats.errors.push({ page: page.id, error: String(e?.message || e) });
                }
            }
            cursor = body.has_more ? body.next_cursor : undefined;
        } while (cursor);
    }
    catch (e) {
        stats.errors.push({ source: 'notion', error: String(e?.message || e) });
    } this.db.db.prepare(`INSERT INTO sync_state(source_id,last_scan_at,stats_json,last_error) VALUES(?,?,?,?) ON CONFLICT(source_id) DO UPDATE SET last_scan_at=excluded.last_scan_at,stats_json=excluded.stats_json,last_error=excluded.last_error`).run(sourceId, now, JSON.stringify(stats), stats.errors.length ? JSON.stringify(stats.errors[0]) : null); return stats; }
    async indexVirtualDocument(sourceId, sourceType, uri, title, text, modifiedAt, hash, metadata = {}) { const documentId = stableId('doc', uri); const parsed = { text, sections: [{ text, startOffset: 0, endOffset: text.length }], metadata }; const domain = extractDomains(text, inferObservedDate(title, text, modifiedAt)); const preparedChunks = await this.prepareChunks(parsed, documentId); const now = new Date().toISOString(); await this.db.beginWrite(); try {
        this.db.db.prepare(`INSERT INTO documents(id,source_id,source_type,uri,canonical_uri,title,mime_type,created_at,modified_at,content_hash,size,document_type,tags_json,index_status,last_indexed_at,metadata_json,deleted_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,'indexed',?,?,NULL) ON CONFLICT(id) DO UPDATE SET title=excluded.title,modified_at=excluded.modified_at,content_hash=excluded.content_hash,size=excluded.size,document_type=excluded.document_type,tags_json=excluded.tags_json,index_status='indexed',last_indexed_at=excluded.last_indexed_at,metadata_json=excluded.metadata_json,deleted_at=NULL`).run(documentId, sourceId, sourceType, uri, uri, title, 'text/plain', modifiedAt, modifiedAt, hash, Buffer.byteLength(text), domain.documentType || 'generic', JSON.stringify(domain.tags || []), now, JSON.stringify(metadata));
        this.db.db.prepare('DELETE FROM chunks_fts WHERE document_id=?').run(documentId);
        this.db.db.prepare('DELETE FROM chunks WHERE document_id=?').run(documentId);
        for (const { chunk: c, chunkId, hash: contentHash, embedding: emb, provider } of preparedChunks) {
            this.db.db.prepare('INSERT INTO chunks(id,document_id,ordinal,text,start_offset,end_offset,page,heading_path,embedding_json,embedding_provider,embedding_dim,content_hash) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)').run(chunkId, documentId, c.ordinal, c.text, c.startOffset ?? null, c.endOffset ?? null, c.page ?? null, c.headingPath ?? null, emb ? JSON.stringify(emb) : null, provider, emb?.length ?? null, contentHash);
            this.db.db.prepare('INSERT INTO chunks_fts(chunk_id,document_id,title,text) VALUES(?,?,?,?)').run(chunkId, documentId, title, c.text);
        }
        this.db.db.exec('COMMIT');
    }
    catch (e) {
        this.db.db.exec('ROLLBACK');
        throw e;
    } return documentId; }
}
function isDeferredReadError(err) { const message = String(err?.message || err || ''); return err?.errno === -11 || err?.code === 'EAGAIN' || err?.code === 'EDEADLK' || /Unknown system error -11|Resource deadlock avoided/i.test(message); }
function inferObservedDate(path, text, modifiedAt) { const candidates = [path, text.slice(0, 1500)]; for (const c of candidates) {
    const m = c.match(/(20\d{2})[-_\/.年](1[0-2]|0?[1-9])[-_\/.月](3[01]|[12]\d|0?[1-9])(?:日)?/);
    if (m)
        return `${m[1]}-${String(m[2]).padStart(2, '0')}-${String(m[3]).padStart(2, '0')}`;
} return modifiedAt.slice(0, 10); }
function notionTitle(page) { const props = page.properties || {}; for (const v of Object.values(props)) {
    if (v?.type === 'title' && Array.isArray(v.title)) {
        const s = v.title.map((x) => x.plain_text || '').join('').trim();
        if (s)
            return s;
    }
} return ''; }
function catalogTagsForPath(path, prior = []) {
    const tags = new Set(prior);
    if (path.toLowerCase().endsWith('.pdf'))
        tags.add('PDF');
    if (/英语|雅思|english|vocabulary|grammar|ielts|speakout|conversation/i.test(path)) {
        tags.add('英语学习');
        if (/雅思|ielts/i.test(path))
            tags.add('雅思');
        if (/vocabulary|词汇/i.test(path))
            tags.add('词汇');
        if (/grammar|语法/i.test(path))
            tags.add('语法');
        if (/listening|听力/i.test(path))
            tags.add('听力');
        if (/conversation|speakout|口语|phrases/i.test(path))
            tags.add('口语');
    }
    return tags;
}
