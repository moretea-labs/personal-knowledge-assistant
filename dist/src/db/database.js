// @ts-nocheck
import { DatabaseSync } from 'node:sqlite';
import { createHash } from 'node:crypto';
import { statSync, statfsSync } from 'node:fs';
import { join } from 'node:path';
import { ensureDir } from '../util/fs.js';
export function defaultHostIndexVersion(embeddingProvider = 'hash-ngram-v1-256', embeddingDimensions = 256) {
    return {
        schemaVersion: 1,
        parserVersion: 1,
        chunkMaxChars: 1800,
        chunkOverlapChars: 180,
        embeddingProvider,
        embeddingDimensions,
        tokenizer: 'unicode61 remove_diacritics 2',
        indexGeneration: 1,
    };
}
export function computeHostIndexConfigFingerprint(v) {
    const canonical = `schema=${v.schemaVersion}|parser=${v.parserVersion}|chunk=${v.chunkMaxChars}:${v.chunkOverlapChars}|emb=${v.embeddingProvider}:${v.embeddingDimensions}|tok=${v.tokenizer}|gen=${v.indexGeneration}`;
    return createHash('sha256').update(canonical).digest('hex');
}
export class KnowledgeDB {
    dataDir;
    db;
    constructor(dataDir) {
        this.dataDir = dataDir;
    }
    async open() {
        await ensureDir(this.dataDir);
        this.db = new DatabaseSync(join(this.dataDir, 'knowledge.db'));
        this.db.exec('PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA temp_store=MEMORY;');
        this.migrate();
        return this;
    }
    migrate() {
        this.db.exec(`
CREATE TABLE IF NOT EXISTS sources(id TEXT PRIMARY KEY,type TEXT NOT NULL,name TEXT NOT NULL,root_uri TEXT NOT NULL,config_json TEXT NOT NULL DEFAULT '{}',enabled INTEGER NOT NULL DEFAULT 1,created_at TEXT NOT NULL,updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS documents(id TEXT PRIMARY KEY,source_id TEXT NOT NULL,source_type TEXT NOT NULL,uri TEXT NOT NULL UNIQUE,canonical_uri TEXT NOT NULL,title TEXT NOT NULL,mime_type TEXT,created_at TEXT,modified_at TEXT,content_hash TEXT,size INTEGER,language TEXT,document_type TEXT,sensitivity TEXT DEFAULT 'normal',tags_json TEXT DEFAULT '[]',index_status TEXT NOT NULL DEFAULT 'pending',last_indexed_at TEXT,deleted_at TEXT,metadata_json TEXT DEFAULT '{}');
CREATE INDEX IF NOT EXISTS idx_documents_source ON documents(source_id, deleted_at);
CREATE INDEX IF NOT EXISTS idx_documents_type_date ON documents(document_type, modified_at);
CREATE TABLE IF NOT EXISTS chunks(id TEXT PRIMARY KEY,document_id TEXT NOT NULL,ordinal INTEGER NOT NULL,text TEXT NOT NULL,start_offset INTEGER,end_offset INTEGER,page INTEGER,heading_path TEXT,embedding_json TEXT,embedding_provider TEXT,embedding_dim INTEGER,content_hash TEXT NOT NULL,FOREIGN KEY(document_id) REFERENCES documents(id) ON DELETE CASCADE);
CREATE INDEX IF NOT EXISTS idx_chunks_document ON chunks(document_id,ordinal);
CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(chunk_id UNINDEXED, document_id UNINDEXED, title, text, tokenize='unicode61 remove_diacritics 2');
CREATE TABLE IF NOT EXISTS entities(id TEXT PRIMARY KEY,type TEXT NOT NULL,name TEXT NOT NULL,normalized_name TEXT NOT NULL,metadata_json TEXT DEFAULT '{}',created_at TEXT NOT NULL,updated_at TEXT NOT NULL);
CREATE UNIQUE INDEX IF NOT EXISTS idx_entities_type_name ON entities(type,normalized_name);
CREATE TABLE IF NOT EXISTS document_entities(document_id TEXT NOT NULL,entity_id TEXT NOT NULL,relation TEXT NOT NULL,source_anchor TEXT,confidence REAL NOT NULL,PRIMARY KEY(document_id,entity_id,relation));
CREATE INDEX IF NOT EXISTS idx_document_entities_entity ON document_entities(entity_id);
CREATE TABLE IF NOT EXISTS structured_records(id TEXT PRIMARY KEY,domain TEXT NOT NULL,record_type TEXT NOT NULL,entity_key TEXT NOT NULL,data_json TEXT NOT NULL,source_document_id TEXT,authority TEXT NOT NULL,confidence REAL NOT NULL,observed_at TEXT,created_at TEXT NOT NULL,updated_at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS idx_records_domain_key ON structured_records(domain,entity_key,observed_at);
CREATE TABLE IF NOT EXISTS medical_observations(id TEXT PRIMARY KEY,observation_type TEXT NOT NULL,value REAL NOT NULL,unit TEXT,observed_at TEXT,source_document_id TEXT NOT NULL,source_anchor TEXT,extraction_method TEXT NOT NULL,confidence REAL NOT NULL,verified INTEGER NOT NULL DEFAULT 0,created_at TEXT NOT NULL,FOREIGN KEY(source_document_id) REFERENCES documents(id) ON DELETE CASCADE);
CREATE INDEX IF NOT EXISTS idx_medical_type_date ON medical_observations(observation_type,observed_at);
CREATE TABLE IF NOT EXISTS memory_profiles(domain TEXT PRIMARY KEY,profile_json TEXT NOT NULL,evidence_json TEXT NOT NULL,generated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS mutations(id TEXT PRIMARY KEY,actor TEXT NOT NULL,action TEXT NOT NULL,source TEXT NOT NULL,uri TEXT NOT NULL,before_json TEXT,after_json TEXT,timestamp TEXT NOT NULL,reason TEXT,reversible INTEGER NOT NULL,undone_at TEXT);
CREATE TABLE IF NOT EXISTS corrections(id TEXT PRIMARY KEY,target_id TEXT NOT NULL,field TEXT NOT NULL,old_value TEXT,new_value TEXT NOT NULL,reason TEXT,created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS sync_state(source_id TEXT PRIMARY KEY,cursor TEXT,last_scan_at TEXT,last_error TEXT,stats_json TEXT DEFAULT '{}');
CREATE TABLE IF NOT EXISTS collections(id TEXT PRIMARY KEY,name TEXT NOT NULL UNIQUE,description TEXT,created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS document_collections(document_id TEXT NOT NULL,collection_id TEXT NOT NULL,PRIMARY KEY(document_id,collection_id));
CREATE TABLE IF NOT EXISTS index_meta(key TEXT PRIMARY KEY,value TEXT NOT NULL,updated_at TEXT NOT NULL);
`);
        for (const sql of ["ALTER TABLE chunks ADD COLUMN embedding_provider TEXT", "ALTER TABLE chunks ADD COLUMN embedding_dim INTEGER"]) {
            try {
                this.db.exec(sql);
            }
            catch { }
        }
        this.reconcileIndexVersion(defaultHostIndexVersion());
    }
    reconcileIndexVersion(expected = defaultHostIndexVersion()) {
        const now = new Date().toISOString();
        const expectedFp = computeHostIndexConfigFingerprint(expected);
        const expectedJson = JSON.stringify(expected);
        const uvRow = this.db.prepare('PRAGMA user_version').get();
        const currentGen = Number(uvRow ? Object.values(uvRow)[0] ?? 0 : 0);
        const storedDescRow = this.db.prepare("SELECT value FROM index_meta WHERE key='index_version_descriptor'").get();
        const storedFpRow = this.db.prepare("SELECT value FROM index_meta WHERE key='config_fingerprint'").get();
        const storedDescJson = storedDescRow?.value ?? null;
        const storedFp = storedFpRow?.value ?? null;
        const writeMeta = (prevFp, scope) => {
            const upsert = this.db.prepare('INSERT INTO index_meta(key,value,updated_at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_at=excluded.updated_at');
            upsert.run('index_version_descriptor', expectedJson, now);
            upsert.run('config_fingerprint', expectedFp, now);
            upsert.run('last_invalidation_scope', scope, now);
            if (prevFp)
                upsert.run('previous_fingerprint', prevFp, now);
            this.db.exec(`PRAGMA user_version = ${Math.trunc(expected.indexGeneration)}`);
        };
        if ((currentGen === 0 && !storedDescJson) || (currentGen === expected.indexGeneration && !storedDescJson && !storedFp)) {
            writeMeta(null, 'none');
            return { invalidationScope: 'none', configFingerprint: expectedFp, previousFingerprint: null };
        }
        if (currentGen === expected.indexGeneration && storedFp === expectedFp) {
            return { invalidationScope: 'none', configFingerprint: expectedFp, previousFingerprint: null };
        }
        let prevDesc = null;
        try {
            prevDesc = storedDescJson ? JSON.parse(storedDescJson) : null;
        }
        catch { }
        const isContentOnly = prevDesc &&
            prevDesc.schemaVersion === expected.schemaVersion &&
            prevDesc.indexGeneration === expected.indexGeneration &&
            prevDesc.tokenizer === expected.tokenizer &&
            (prevDesc.parserVersion !== expected.parserVersion ||
                prevDesc.chunkMaxChars !== expected.chunkMaxChars ||
                prevDesc.chunkOverlapChars !== expected.chunkOverlapChars ||
                prevDesc.embeddingProvider !== expected.embeddingProvider ||
                prevDesc.embeddingDimensions !== expected.embeddingDimensions);
        const scope = isContentOnly ? 'content_chunks' : 'schema_generation';
        this.db.exec('BEGIN IMMEDIATE');
        try {
            if (scope === 'content_chunks') {
                this.db.prepare("UPDATE documents SET content_hash=NULL, index_status='pending' WHERE deleted_at IS NULL AND index_status != 'metadata_only'").run();
            }
            else {
                this.db.prepare("UPDATE documents SET content_hash=NULL, index_status='pending' WHERE deleted_at IS NULL").run();
            }
            writeMeta(storedFp, scope);
            this.db.exec('COMMIT');
        }
        catch (error) {
            try {
                this.db.exec('ROLLBACK');
            }
            catch { }
            throw error;
        }
        return { invalidationScope: scope, configFingerprint: expectedFp, previousFingerprint: storedFp };
    }
    getIndexVersionStatus() {
        const readMeta = (key) => {
            const row = this.db.prepare('SELECT value FROM index_meta WHERE key=?').get(key);
            return row?.value ?? null;
        };
        let version = defaultHostIndexVersion();
        const raw = readMeta('index_version_descriptor');
        if (raw) {
            try {
                version = JSON.parse(raw);
            }
            catch { }
        }
        const configFingerprint = readMeta('config_fingerprint') || computeHostIndexConfigFingerprint(version);
        const previousFingerprint = readMeta('previous_fingerprint');
        const invalidationScope = readMeta('last_invalidation_scope') || 'none';
        const pendingRow = this.db.prepare("SELECT COUNT(*) n FROM documents WHERE deleted_at IS NULL AND index_status='pending'").get();
        return {
            version,
            configFingerprint,
            previousFingerprint,
            invalidationScope,
            pendingReindexCount: Number(pendingRow?.n ?? 0),
        };
    }
    // SQLite is the one cross-process write coordinator. Yield between BUSY attempts
    // instead of blocking another connection's asynchronous filesystem operation.
    async beginWrite(timeoutMs = 5000) {
        const deadline = Date.now() + timeoutMs;
        while (true) {
            try {
                this.db.exec('BEGIN IMMEDIATE');
                return;
            }
            catch (error) {
                if (!/SQLITE_BUSY|database is locked/i.test(String(error?.message || error)) || Date.now() >= deadline)
                    throw error;
                await new Promise(resolve => setTimeout(resolve, 10));
            }
        }
    }
    maintainStorage(walThresholdBytes = 16 * 1024 * 1024, compactionThresholdBytes = 16 * 1024 * 1024) {
        const pragmaNum = (name) => {
            const row = this.db.prepare(`PRAGMA ${name}`).get();
            return row ? Number(Object.values(row)[0] ?? 0) : 0;
        };
        const walPath = join(this.dataDir, 'knowledge.db-wal');
        const readWalBytes = () => {
            try {
                return statSync(walPath).size;
            }
            catch {
                return 0;
            }
        };
        const pageSize = pragmaNum('page_size');
        let pageCount = pragmaNum('page_count');
        let freelistCount = pragmaNum('freelist_count');
        const walBytesBefore = readWalBytes();
        let walBytesAfter = walBytesBefore;
        let checkpoint = 'below_threshold';
        if (walBytesBefore >= walThresholdBytes) {
            const passive = this.db.prepare('PRAGMA wal_checkpoint(PASSIVE)').get();
            const busy = Number(passive?.busy ?? 1);
            const log = Number(passive?.log ?? 0);
            const checkpointed = Number(passive?.checkpointed ?? -1);
            if (busy === 0 && log === checkpointed) {
                try {
                    this.db.exec('PRAGMA wal_checkpoint(TRUNCATE)');
                    walBytesAfter = readWalBytes();
                    checkpoint = 'truncated';
                }
                catch {
                    checkpoint = 'passive_deferred';
                }
            }
            else {
                checkpoint = 'passive_deferred';
            }
        }
        let reclaimableBytes = freelistCount * pageSize;
        let compaction = 'below_threshold';
        if (reclaimableBytes >= compactionThresholdBytes && freelistCount * 4 >= pageCount) {
            const dbBytes = pageCount * pageSize;
            const requiredBytes = dbBytes * 2 + 64 * 1024 * 1024;
            let availBytes = Number.POSITIVE_INFINITY;
            try {
                const fsStats = statfsSync(this.dataDir);
                availBytes = Number(fsStats.bavail) * Number(fsStats.bsize);
            }
            catch { }
            if (availBytes < requiredBytes) {
                compaction = 'skipped_low_disk';
            }
            else {
                try {
                    try {
                        this.db.exec("INSERT INTO chunks_fts(chunks_fts) VALUES('optimize')");
                    }
                    catch { }
                    this.db.exec('VACUUM');
                    pageCount = pragmaNum('page_size') ? pragmaNum('page_count') : pageCount;
                    freelistCount = pragmaNum('freelist_count');
                    reclaimableBytes = freelistCount * pageSize;
                    compaction = 'vacuumed';
                }
                catch {
                    compaction = 'deferred';
                }
            }
        }
        return {
            pageSize,
            pageCount,
            freelistCount,
            reclaimableBytes,
            walBytesBefore,
            walBytesAfter,
            checkpoint,
            compaction,
        };
    }
    close() { this.db?.close(); }
}
