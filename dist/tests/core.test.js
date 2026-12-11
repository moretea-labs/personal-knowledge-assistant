// @ts-nocheck
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PKSService } from '../src/core/service.js';
async function setup() { const root = await mkdtemp(join(tmpdir(), 'pks-')); const docs = join(root, 'docs'); const managed = join(root, 'managed'); const data = join(root, 'data'); await mkdir(docs, { recursive: true }); await mkdir(managed, { recursive: true }); const cfg = { dataDir: data, managedStore: managed, port: 0, host: '127.0.0.1', sourceRoots: [{ id: 'docs', type: 'local', name: 'Docs', root: docs }, { id: 'managed', type: 'managed', name: 'Managed', root: managed }], semantic: { provider: 'hash', dimensions: 128 } }; return { root, docs, managed, svc: await new PKSService(cfg).open() }; }
test('indexes, searches, structures health and preserves provenance', async () => { const x = await setup(); await writeFile(join(x.docs, 'lab-2026-07-10.md'), '# Lab\n肌酐 112 μmol/L\n胱抑素C 1.57 mg/L\n'); await x.svc.sync(); const r = await x.svc.search('肌酐'); assert.ok(r.length); assert.match(r[0].uri, /lab-2026-07-10/); const rows = x.svc.db.db.prepare('select * from medical_observations order by observation_type').all(); assert.equal(rows.length, 2); assert.ok(rows.every(r => r.source_document_id)); assert.ok(rows.every(r => r.observed_at === '2026-07-10')); x.svc.db.close(); });
test('writes canonical markdown and can undo', async () => { const x = await setup(); await x.svc.sync(); const m = await x.svc.writer.create({ domain: 'movies', title: 'Dune', content: 'Great world building.', structuredData: { type: 'movie_watch', rating: 4, watched_at: '2026-08-10', genres: ['science fiction', 'drama'] } }); assert.match(await readFile(m.uri, 'utf8'), /rating: 4/); const rs = await x.svc.search('Dune'); assert.ok(rs.length); const mem = x.svc.memory.build('movies'); assert.equal(mem.profile.count, 1); await x.svc.writer.undo(m.mutationId); assert.equal((await x.svc.search('Dune')).length, 0); assert.equal(x.svc.memory.get('movies').profile.count, 0); x.svc.db.close(); });
test('explicit semantic mode catches related Chinese character patterns', async () => { const x = await setup(); const note = join(x.docs, 'guitar.md'); await writeFile(note, '# 稳定性练习\n切换和弦时手提前离开，导致尾音 sustain 不足。'); await x.svc.sync(); const rs = await x.svc.search('和弦切换尾音太短', { mode: 'semantic' }); assert.ok(rs.some((r) => r.uri === note)); x.svc.db.close(); });
test('auto search does not mix weak hash-ngram-only candidates into routine results', async () => {
    const x = await setup();
    const note = join(x.docs, 'guitar.md');
    await writeFile(note, '# 稳定性练习\n切换和弦时手提前离开，导致尾音 sustain 不足。');
    await x.svc.sync();
    const automatic = await x.svc.search('和弦切换尾音太短', { mode: 'auto', limit: 10 });
    assert.deepEqual(automatic, []);
    assert.equal(x.svc.searcher.semanticCache, null);
    const explicit = await x.svc.search('和弦切换尾音太短', { mode: 'semantic', limit: 10 });
    assert.ok(explicit.some((r) => r.uri === note));
    x.svc.db.close();
});
test('full-text search ranks meaningful term coverage and drops single-term noise', async () => {
    const x = await setup();
    const partial = join(x.docs, 'partial.md');
    const complete = join(x.docs, 'complete.md');
    const noise = join(x.docs, 'noise.md');
    await writeFile(partial, '# Partial\n' + 'night '.repeat(20) + 'piano');
    await writeFile(complete, '# Complete\nnight piano practice');
    await writeFile(noise, '# Noise\nnight only');
    await x.svc.sync();
    const results = await x.svc.search('night piano practice', { mode: 'fts', limit: 10 });
    assert.deepEqual(results.map((r) => r.uri), [complete, partial]);
    x.svc.db.close();
});
test('full-text query coverage handles adjacent Han and Latin terms', async () => {
    const x = await setup();
    const note = join(x.docs, 'music.md');
    await writeFile(note, '# Music\n夜的钢琴曲 PDF practice notes.');
    await x.svc.sync();
    const results = await x.svc.search('夜的钢琴曲PDF practice', { mode: 'fts', limit: 10 });
    assert.ok(results.some((r) => r.uri === note));
    x.svc.db.close();
});
test('auto search ranks filename evidence before body matches and preserves PKS navigation', async () => {
    const x = await setup();
    const direct = join(x.docs, 'Night Piano.md');
    const bodyOnly = join(x.docs, 'practice.md');
    await writeFile(direct, '# Night Piano\nNight piano practice with exact content.');
    await writeFile(bodyOnly, '# Practice\nNight piano practice for a separate note.');
    await x.svc.sync();
    const results = await x.svc.search('night piano', { mode: 'auto', limit: 10 });
    assert.equal(results[0].uri, direct);
    assert.ok(results[0].chunkId);
    assert.ok(results[0].reasons.includes('metadata'));
    assert.ok(results[0].reasons.includes('full_text'));
    assert.ok(results[0].snippet?.toLowerCase().includes('night'));
    x.svc.db.close();
});
test('related suggestions require content matches rather than filename-only evidence', async () => {
    const x = await setup();
    const titleOnly = join(x.docs, 'guitar-chord.md');
    await writeFile(titleOnly, '# Guitar practice\nGuitar maintenance and setup tips.');
    await x.svc.sync();
    const results = await x.svc.search('guitar chord', { mode: 'related', limit: 8 });
    assert.ok(!results.some((r) => r.uri === titleOnly));
    x.svc.db.close();
});
test('user health correction survives reindex', async () => { const x = await setup(); const p = join(x.docs, '2026-07-10-lab.md'); await writeFile(p, '肌酐 172 μmol/L'); await x.svc.sync(); const row = x.svc.db.db.prepare("select * from medical_observations where observation_type='creatinine'").get(); x.svc.correctObservation({ id: row.id, value: 112, observedAt: '2026-07-10' }); await writeFile(p, '肌酐 172 μmol/L\n# rescanned'); await x.svc.sync(); const rows = x.svc.db.db.prepare("select * from medical_observations where observation_type='creatinine'").all(); assert.equal(rows.length, 1); assert.equal(rows[0].value, 112); assert.equal(rows[0].verified, 1); x.svc.db.close(); });
test('remote embedding provider speaks OpenAI-compatible protocol', async () => { const { RemoteEmbeddingProvider } = await import('../src/core/embedding.js'); const { createServer } = await import('node:http'); const server = createServer(async (req, res) => { let raw = ''; for await (const c of req)
    raw += c; const body = JSON.parse(raw); assert.equal(body.model, 'test-model'); res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ data: [{ embedding: [1, 0, 0] }] })); }); await new Promise(r => server.listen(0, '127.0.0.1', r)); const port = server.address().port; const p = new RemoteEmbeddingProvider(`http://127.0.0.1:${port}/v1`, 'test-model', 3); assert.deepEqual(await p.embed('hello'), [1, 0, 0]); server.close(); });
test('Notion metadata snapshot indexes titles without a token and reconciles deletions', async () => { const x = await setup(); const snapshot = join(x.root, 'notion-metadata.json'); x.svc.cfg.notion = { enabled: true, auth: 'notion_snapshot', snapshotPath: snapshot, contentMode: 'metadata', workspaceId: 'workspace-test' }; await writeFile(snapshot, JSON.stringify({ schemaVersion: 1, mode: 'metadata', workspaceId: 'workspace-test', workspaceName: 'Test', fetchedAt: '2026-08-11T00:00:00Z', results: [{ object: 'page', id: 'page-1', title: 'Reading List', last_edited_time: '2026-08-10T00:00:00Z', url: 'https://www.notion.so/page-1', parent: { type: 'workspace', workspace: true } }] })); const first = await x.svc.sync(); assert.equal(first.errors.length, 0); const rs = await x.svc.search('Reading List'); assert.equal(rs.length, 1); assert.equal(rs[0].sourceType, 'notion'); const row = x.svc.db.db.prepare("select metadata_json from documents where uri='notion://page-1' and deleted_at is null").get(); assert.match(row.metadata_json, /metadata_snapshot/); await writeFile(snapshot, JSON.stringify({ schemaVersion: 1, mode: 'metadata', workspaceId: 'workspace-test', workspaceName: 'Test', fetchedAt: '2026-08-11T01:00:00Z', results: [] })); await x.svc.sync(); assert.equal((await x.svc.search('Reading List')).length, 0); x.svc.db.close(); });
test('file locating uses catalog and aliases, including metadata-only cloud PDFs', async () => {
    const x = await setup();
    const pdf = join(x.docs, 'English-Vocabulary-Handbook.pdf');
    await writeFile(pdf, 'synthetic PDF with no native text');
    await writeFile(join(x.docs, 'unrelated.md'), '# Utilities\nSome text about unrelated pages and a Spotify collection.');
    await x.svc.sync();
    const row = x.svc.db.db.prepare('SELECT id,index_status,tags_json FROM documents WHERE uri=?').get(pdf);
    assert.equal(row.index_status, 'metadata_only');
    assert.match(row.tags_json, /英语学习/);
    assert.deepEqual((await x.svc.search('韦氏小绿书')).map(x => x.uri), []);
    const name = await x.svc.search('English-Vocabulary-Handbook.pdf');
    assert.equal(name.length, 1);
    assert.equal(name[0].uri, pdf);
    assert.equal(name[0].indexStatus, 'metadata_only');
    assert.deepEqual(x.svc.setSearchAliases(row.id, ['韦氏小绿书', 'The Green Vocabulary Book']).aliases, ['韦氏小绿书', 'The Green Vocabulary Book']);
    const alias = await x.svc.search('韦氏小绿书');
    assert.equal(alias.length, 1);
    assert.equal(alias[0].uri, pdf);
    assert.ok(alias[0].reasons.includes('verified_alias'));
    await x.svc.sync();
    assert.equal((await x.svc.search('韦氏小绿书')).length, 1, 'explicit aliases survive rebuild');
    x.svc.db.db.prepare("UPDATE documents SET index_status='deferred',content_hash=NULL WHERE id=?").run(row.id);
    const deferred = await x.svc.search('帮我找English-Vocabulary-Handbook.pdf在哪里');
    assert.equal(deferred.length, 1);
    assert.equal(deferred[0].indexStatus, 'deferred');
    assert.ok(deferred[0].snippet.includes('Cloud placeholder'));
    assert.deepEqual((await x.svc.search('我把不相关的韦氏资料放在哪里')).map(x => x.uri), []);
    assert.ok(x.svc.status().indexStatusCounts.some((s) => s.status === 'deferred' && s.count >= 1));
    x.svc.db.close();
});
test('English-learning catalog tags let PDF location queries find a source folder', async () => {
    const x = await setup();
    const folder = join(x.docs, '雅思');
    await mkdir(folder, { recursive: true });
    const pdf = join(folder, '500-Real-English-Phrases.pdf');
    await writeFile(pdf, 'PDF without native text');
    await x.svc.sync();
    const matches = await x.svc.search('我的英语学习相关PDF在哪里');
    assert.equal(matches.length, 1);
    assert.equal(matches[0].uri, pdf);
    assert.equal(matches[0].indexStatus, 'metadata_only');
    x.svc.db.close();
});
test('unchanged deferred PDF catalog refreshes topic tags without touching content', async () => {
    const x = await setup();
    const folder = join(x.docs, '雅思');
    await mkdir(folder, { recursive: true });
    const pdf = join(folder, 'Cambridge-English-Vocabulary.pdf');
    await writeFile(pdf, 'cloud placeholder fixture');
    await x.svc.sync();
    const doc = x.svc.db.db.prepare('SELECT id FROM documents WHERE uri=?').get(pdf);
    x.svc.db.db.prepare("UPDATE documents SET tags_json='[]',index_status='deferred',content_hash=NULL,last_indexed_at=? WHERE id=?").run(new Date().toISOString(), doc.id);
    const result = await x.svc.sync();
    assert.equal(result.indexed, 0);
    const row = x.svc.db.db.prepare('SELECT index_status,tags_json FROM documents WHERE id=?').get(doc.id);
    assert.equal(row.index_status, 'deferred');
    assert.match(row.tags_json, /英语学习/);
    assert.match(row.tags_json, /雅思/);
    const found = await x.svc.search('我的英语学习相关PDF在哪里');
    assert.equal(found.length, 1);
    assert.equal(found[0].uri, pdf);
    assert.equal(found[0].indexStatus, 'deferred');
    x.svc.db.close();
});
test('semantic candidate reuse preserves ranking and invalidates on local/external DB writes', async () => {
    const { DatabaseSync } = await import('node:sqlite');
    const x = await setup();
    const note = join(x.docs, 'guitar-chord.md');
    await writeFile(note, '# Guitar practice\nChord switching technique and finger positioning.');
    await x.svc.sync();
    const q = 'guitar chord switching technique';
    const first = await x.svc.search(q, { mode: 'semantic', limit: 12 });
    assert.ok(first.some((r) => r.uri === note));
    const firstRevision = x.svc.searcher.semanticCache?.revision;
    assert.ok(firstRevision, 'small hash-vector index should be cached after first query');
    const repeated = await x.svc.search(q, { mode: 'semantic', limit: 12 });
    assert.deepEqual(repeated.map((r) => r.documentId), first.map((r) => r.documentId));
    assert.equal(x.svc.searcher.semanticCache?.revision, firstRevision);
    // A separate database connection must invalidate the same derived cache.
    const other = new DatabaseSync(join(x.svc.cfg.dataDir, 'knowledge.db'));
    other.prepare('UPDATE documents SET title=? WHERE uri=?').run('Externally Renamed Guitar Note', note);
    other.close();
    const external = await x.svc.search(q, { mode: 'semantic', limit: 12 });
    assert.equal(external.find((r) => r.uri === note)?.title, 'Externally Renamed Guitar Note');
    const externalRevision = x.svc.searcher.semanticCache?.revision;
    assert.notEqual(externalRevision, firstRevision);
    // The existing Indexer writes through our connection and invalidates too.
    const added = join(x.docs, 'second-guitar.md');
    await writeFile(added, '# Guitar practice\nChord switching technique and finger positioning.');
    await x.svc.sync();
    const afterSync = await x.svc.search(q, { mode: 'semantic', limit: 20 });
    assert.ok(afterSync.some((r) => r.uri === added), 'newly indexed document must appear without restarting PKS');
    assert.notEqual(x.svc.searcher.semanticCache?.revision, externalRevision);
    x.svc.db.close();
});
test('semantic source filters cannot reuse candidates from the wrong source', async () => {
    const x = await setup();
    await writeFile(join(x.docs, 'docs-chord.md'), 'Chord switching practice and fine motor precision.');
    await mkdir(x.managed, { recursive: true });
    await writeFile(join(x.managed, 'managed-chord.md'), 'Chord switching practice and fine motor precision.');
    await x.svc.sync();
    const docsOnly = await x.svc.search('chord switching practice', { mode: 'semantic', source: 'docs', limit: 15 });
    assert.ok(docsOnly.length > 0);
    assert.ok(docsOnly.every((r) => r.uri.startsWith(x.docs + '/')));
    const managedOnly = await x.svc.search('chord switching practice', { mode: 'semantic', source: 'managed', limit: 15 });
    assert.ok(managedOnly.length > 0);
    assert.ok(managedOnly.every((r) => r.uri.startsWith(x.managed + '/')));
    x.svc.db.close();
});
test('single-term literal search avoids the full vector scan without disabling semantic queries', async () => {
    const x = await setup();
    for (let i = 0; i < 16; i++) {
        await writeFile(join(x.docs, `kafka-${i}.md`), `# Kafka ${i}\nKafka stream event processing and consumer notes ${i}.`);
    }
    await x.svc.sync();
    const literal = await x.svc.search('Kafka', { mode: 'auto', limit: 10 });
    assert.equal(literal.length, 10);
    assert.equal(x.svc.searcher.semanticCache, null, 'sufficient FTS results must avoid loading all embedding vectors');
    // Explicit semantic mode continues to provide related conceptual evidence.
    const conceptual = await x.svc.search('Kafka event consumption', { mode: 'semantic', limit: 10 });
    assert.ok(conceptual.length > 0);
    assert.ok(x.svc.searcher.semanticCache);
    x.svc.db.close();
});
test('ordinary recent/latest search terms do not get routed to health-only structured retrieval', async () => {
    const x = await setup();
    const p = join(x.docs, '最近读书笔记.md');
    await writeFile(p, '# 最近读书笔记\n这是一份最新英语学习和阅读记录。');
    await x.svc.sync();
    const recent = await x.svc.search('最近读书笔记');
    assert.ok(recent.some((r) => r.uri === p));
    const latest = await x.svc.search('最新英语学习');
    assert.ok(latest.some((r) => r.uri === p));
    const explicitStructured = await x.svc.search('最新英语学习', { mode: 'structured' });
    assert.deepEqual(explicitStructured, []);
    x.svc.db.close();
});
test('related suggestions require content evidence, exclude self and suppress generic collisions', async () => {
    const x = await setup();
    const source = join(x.docs, 'guitar-practice.md');
    const relevant = join(x.docs, 'chord-finger-exercises.md');
    const noise = join(x.docs, 'guitar-shopping.md');
    const unrelated = join(x.docs, 'finance.md');
    await writeFile(source, '# Guitar practice\nChord switching and finger positioning exercises for smooth transitions.');
    await writeFile(relevant, '# Chord switching technique\nGuitar finger positioning exercises improve chord switching precision.');
    await writeFile(noise, '# Guitar price comparison\nGuitar accessories and retail store prices.');
    await writeFile(unrelated, '# Financial planning\nMonthly budget and banking transaction analysis.');
    await x.svc.sync();
    const query = 'Guitar chord switching finger positioning exercises';
    const results = await x.svc.search(query, { mode: 'related', excludeUri: source, limit: 8 });
    assert.ok(results.some((r) => r.uri === relevant), 'strong overlapping evidence must survive');
    assert.ok(!results.some((r) => r.uri === source), 'the current file is not a recommendation');
    assert.ok(!results.some((r) => r.uri === noise), 'one shared topic word is insufficient');
    assert.ok(!results.some((r) => r.uri === unrelated), 'unrelated content must be omitted');
    assert.ok(results.every((r) => r.reasons.includes('related_content')));
    assert.equal(new Set(results.map((r) => r.documentId)).size, results.length);
    assert.deepEqual(await x.svc.search('notes about the page', { mode: 'related' }), [], 'generic note UI terms alone must not generate suggestions');
    x.svc.db.close();
});
test('related Chinese evidence distinguishes a specific topic from generic learning notes', async () => {
    const x = await setup();
    const relevant = join(x.docs, 'renal-diet.md');
    const noise = join(x.docs, 'english-study.md');
    await writeFile(relevant, '# 慢性肾病饮食控制\n注意蛋白质摄入与钾磷管理，记录饮食控制方案。');
    await writeFile(noise, '# 学习笔记\n英语听力学习与阅读记录。');
    await x.svc.sync();
    const results = await x.svc.search('慢性肾病饮食控制蛋白质摄入', { mode: 'related', limit: 8 });
    assert.ok(results.some((r) => r.uri === relevant), 'CJK content overlap must be usable');
    assert.ok(!results.some((r) => r.uri === noise), 'generic shared Chinese text is not evidence');
    x.svc.db.close();
});
test('indexing does not hold SQLite write transactions while awaiting embeddings', async () => {
    const { DatabaseSync } = await import('node:sqlite');
    const { Indexer } = await import('../src/core/indexer.js');
    const { stat } = await import('node:fs/promises');
    const x = await setup();
    const source = join(x.docs, 'delayed-embedding.md');
    await writeFile(source, '# Test\nStudy concepts with enough text to create an indexed chunk.');
    const st = await stat(source);
    for (const mode of ['local', 'virtual']) {
        let started;
        let release;
        const begun = new Promise(resolve => { started = resolve; });
        const gate = new Promise(resolve => { release = resolve; });
        const embedder = { id: 'test-slow-embedding', dimensions: 3, async embed() { started(); await gate; return [1, 0, 0]; } };
        const indexer = new Indexer(x.svc.db, x.svc.cfg, embedder);
        const pending = mode === 'local'
            ? indexer.indexFile('docs', 'local', source, st.mtime.toISOString(), st.birthtime.toISOString(), st.size)
            : indexer.indexVirtualDocument('notion', 'notion', 'notion://slow-test', 'Slow indexing', 'Study concepts for indexing.', new Date().toISOString(), 'slow-hash');
        await begun;
        const another = new DatabaseSync(join(x.svc.cfg.dataDir, 'knowledge.db'));
        another.exec('PRAGMA busy_timeout=0');
        let concurrentError = null;
        try {
            another.prepare('INSERT INTO corrections(id,target_id,field,new_value,created_at) VALUES(?,?,?,?,?)')
                .run('concurrent-' + mode, 'fixture', 'scan_probe', 'ok', new Date().toISOString());
        }
        catch (error) {
            concurrentError = error;
        }
        finally {
            release();
            await pending;
            another.close();
        }
        assert.equal(concurrentError, null, mode + ' indexing must not hold write lock during remote embedding');
    }
    x.svc.db.close();
});
test('unavailable source root does not delete previously indexed documents', async () => {
    const { rename } = await import('node:fs/promises');
    const x = await setup();
    const path = join(x.docs, 'existing-note.md');
    await writeFile(path, '# Canonical study note\nSource file content remains the authority.');
    await x.svc.sync();
    const before = x.svc.db.db.prepare('SELECT index_status FROM documents WHERE uri=? AND deleted_at IS NULL').get(path);
    assert.equal(before?.index_status, 'indexed');
    const offline = x.docs + '-temporarily-offline';
    await rename(x.docs, offline);
    try {
        const scan = await x.svc.sync();
        const after = x.svc.db.db.prepare('SELECT index_status,deleted_at FROM documents WHERE uri=?').get(path);
        assert.equal(after?.deleted_at, null, 'temporary source unavailability must not erase the catalog');
        assert.equal(after?.index_status, 'indexed');
        assert.ok(scan.errors.some((error) => error.path === x.docs), 'incomplete scan must be visible');
        const failure = x.svc.db.db.prepare('SELECT last_error FROM sync_state WHERE source_id=?').get('docs');
        assert.match(failure?.last_error || '', /temporarily-offline|docs|ENOENT/, 'incomplete scan must retain a diagnosable source error');
    }
    finally {
        await rename(offline, x.docs);
    }
    await x.svc.sync();
    assert.ok(x.svc.db.db.prepare('SELECT id FROM documents WHERE uri=? AND deleted_at IS NULL').get(path));
    assert.equal(x.svc.db.db.prepare('SELECT last_error FROM sync_state WHERE source_id=?').get('docs')?.last_error, null, 'successful scan clears the source error');
    x.svc.db.close();
});
test('memory excludes health and media evidence from documents removed in complete scans', async () => {
    const { unlink } = await import('node:fs/promises');
    const x = await setup();
    const source = join(x.docs, 'lab-2026-07-10.md');
    await writeFile(source, '# Labs\n肌酐 112 μmol/L\n胱抑素C 1.57 mg/L\n');
    const movie = join(x.docs, 'movie.md');
    await writeFile(movie, '---\ntype: movie\ntitle: Cinema Evidence\nrating: 4\n---\n# Cinema Evidence');
    await x.svc.sync();
    assert.equal(x.svc.memory.get('movies').profile.count, 1);
    const before = x.svc.memory.get('health');
    assert.ok(before.profile.observations.length > 0, 'original evidence should contribute to memory');
    await unlink(source);
    await x.svc.sync();
    const document = x.svc.db.db.prepare('SELECT deleted_at FROM documents WHERE uri=?').get(source);
    assert.ok(document?.deleted_at, 'complete scan should tombstone removed source');
    const after = x.svc.memory.get('health');
    assert.deepEqual(after.profile.observations, [], 'deleted source must not remain in derived memory');
    assert.deepEqual(after.evidence, [], 'deleted source must not persist as memory evidence');
    await unlink(movie);
    await x.svc.sync();
    assert.equal(x.svc.memory.get('movies').profile.count, 0, 'removed media source must not remain in memory');
    x.svc.db.close();
});
test('explicit search modes do not silently blend catalog, FTS and semantic evidence', async () => {
    const x = await setup();
    const pdf = join(x.docs, 'Exclusive-Catalog-PDF.pdf');
    const note = join(x.docs, 'lexical-lesson.md');
    await writeFile(pdf, 'synthetic PDF with no native text');
    await writeFile(note, '# Lexical relevance\nLexical relevance distinguishes related concepts from unrelated vocabulary.');
    await x.svc.sync();
    assert.ok((await x.svc.search('Exclusive-Catalog-PDF.pdf', { mode: 'auto' }))
        .some((hit) => hit.uri === pdf), 'auto file locator should still use metadata');
    assert.ok(!(await x.svc.search('Exclusive-Catalog-PDF.pdf', { mode: 'fts' }))
        .some((hit) => hit.uri === pdf), 'FTS must not promote metadata-only PDFs');
    assert.ok(!(await x.svc.search('Exclusive-Catalog-PDF.pdf', { mode: 'semantic' }))
        .some((hit) => hit.uri === pdf), 'semantic must not promote metadata-only PDFs');
    const exact = await x.svc.search('lexical', { mode: 'fts' });
    assert.ok(exact.length > 0);
    assert.ok(exact.every((hit) => hit.reasons.every((reason) => reason === 'full_text')));
    const conceptual = await x.svc.search('lexical relevance', { mode: 'semantic' });
    assert.ok(conceptual.length > 0);
    assert.ok(conceptual.every((hit) => hit.reasons.every((reason) => reason === 'semantic_hash')));
    x.svc.db.close();
});
test('concurrent managed note creation preserves all original content without overwrites', async () => {
    const x = await setup();
    const results = await Promise.allSettled(Array.from({ length: 8 }, (_, i) => x.svc.writer.create({ title: 'Concurrent Study Note', domain: 'Inbox', content: 'Unique payload ' + i })));
    const errors = results.filter((item) => item.status === 'rejected');
    assert.deepEqual(errors, [], 'each concurrent new note must have its own canonical destination');
    const uris = results.map((item) => item.value.uri);
    assert.equal(new Set(uris).size, 8, 'all created files must use distinct paths');
    const stored = await Promise.all(uris.map(uri => readFile(uri, 'utf8')));
    for (let i = 0; i < 8; i++)
        assert.ok(stored[i].includes('Unique payload ' + i), 'a newer create must never overwrite an earlier note');
    x.svc.db.close();
});
test('managed writer rejects symlink paths that escape the canonical store', async () => {
    const { symlink, unlink, stat: fileStat } = await import('node:fs/promises');
    const x = await setup();
    const outside = join(x.root, 'outside');
    await mkdir(outside, { recursive: true });
    const linkedFolder = join(x.managed, 'outside-folder');
    await symlink(outside, linkedFolder, 'dir');
    await assert.rejects(x.svc.writer.create({ destination: linkedFolder, title: 'escaped-note', content: 'must remain inside' }), /managedStore|symbolic|symlink|outside/i);
    await assert.rejects(fileStat(join(outside, 'escaped-note.md')), { code: 'ENOENT' });
    const outsideNote = join(outside, 'existing.md');
    await writeFile(outsideNote, 'original outside content');
    const linkedNote = join(x.managed, 'linked-note.md');
    await symlink(outsideNote, linkedNote, 'file');
    await assert.rejects(x.svc.writer.update({ uri: linkedNote, replace: 'unauthorized replacement' }), /managedStore|symbolic|symlink|outside/i);
    assert.equal(await readFile(outsideNote, 'utf8'), 'original outside content');
    const legitimate = await x.svc.writer.create({ title: 'safe-note', content: 'original inside' });
    await x.svc.writer.update({ uri: legitimate.uri, replace: 'updated inside' });
    assert.match(await readFile(legitimate.uri, 'utf8'), /updated inside/);
    const outsideUndo = join(outside, 'undo-target.md');
    await writeFile(outsideUndo, 'outside remains untouched');
    const undoCreate = await x.svc.writer.create({ title: 'undo-symlink-create', content: 'created inside' });
    await unlink(undoCreate.uri);
    await symlink(outsideUndo, undoCreate.uri, 'file');
    await assert.rejects(x.svc.writer.undo(undoCreate.mutationId), /symbolic|symlink|managedStore/i);
    assert.equal(await readFile(outsideUndo, 'utf8'), 'outside remains untouched');
    const undoUpdate = await x.svc.writer.create({ title: 'undo-symlink-update', content: 'before update' });
    const updateMutation = await x.svc.writer.update({ uri: undoUpdate.uri, append: '\\nupdated' });
    await unlink(undoUpdate.uri);
    await symlink(outsideUndo, undoUpdate.uri, 'file');
    await assert.rejects(x.svc.writer.undo(updateMutation.mutationId), /symbolic|symlink|managedStore/i);
    assert.equal(await readFile(outsideUndo, 'utf8'), 'outside remains untouched');
    x.svc.db.close();
});
test('managed writer serializes concurrent appends and rejects stale update undo', async () => {
    const x = await setup();
    const created = await x.svc.writer.create({ title: 'Concurrent Update Note', content: 'original' });
    const [first, second] = await Promise.all([
        x.svc.writer.update({ uri: created.uri, append: '\\nfirst concurrent append' }),
        x.svc.writer.update({ uri: created.uri, append: '\\nsecond concurrent append' })
    ]);
    const combined = await readFile(created.uri, 'utf8');
    assert.ok(combined.includes('first concurrent append') && combined.includes('second concurrent append'), 'concurrent append operations must not lose either update');
    await assert.rejects(x.svc.writer.undo(first.mutationId), /newer managed note mutation/i, 'an older update cannot overwrite a later update');
    await x.svc.writer.undo(second.mutationId);
    const afterSecond = await readFile(created.uri, 'utf8');
    assert.ok(afterSecond.includes('first concurrent append'));
    assert.ok(!afterSecond.includes('second concurrent append'));
    await x.svc.writer.undo(first.mutationId);
    const restored = await readFile(created.uri, 'utf8');
    assert.match(restored, /original/);
    assert.ok(!restored.includes('concurrent append'));
    x.svc.db.close();
});
test('undoing creation never removes a note changed after that creation', async () => {
    const x = await setup();
    const created = await x.svc.writer.create({ title: 'Retained study note', content: 'original' });
    const updated = await x.svc.writer.update({ uri: created.uri, append: ' Important new material' });
    await assert.rejects(x.svc.writer.undo(created.mutationId), /newer managed note mutation/i, 'undoing an older create must not delete subsequent note edits');
    assert.match(await readFile(created.uri, 'utf8'), /Important new material/);
    await x.svc.writer.undo(updated.mutationId);
    await x.svc.writer.undo(created.mutationId);
    await assert.rejects(readFile(created.uri, 'utf8'), { code: 'ENOENT' });
    x.svc.db.close();
});
test('independent PKS connections preserve concurrent appends and index the final file', async () => {
    const x = await setup();
    const second = await new PKSService(x.svc.cfg).open();
    try {
        const created = await x.svc.writer.create({ title: 'Shared managed note', content: 'original' });
        const { sha256File } = await import('../src/util/fs.js');
        for (let round = 0; round < 3; round++) {
            const left = ' [left-' + round + ']';
            const right = ' [right-' + round + ']';
            const outcomes = await Promise.allSettled([
                x.svc.writer.update({ uri: created.uri, append: left }),
                second.writer.update({ uri: created.uri, append: right })
            ]);
            assert.deepEqual(outcomes.map(r => r.status), ['fulfilled', 'fulfilled']);
            const content = await readFile(created.uri, 'utf8');
            assert.ok(content.includes(left) && content.includes(right), 'a second PKS process must not silently overwrite an accepted append');
            const indexed = x.svc.db.db.prepare('SELECT content_hash FROM documents WHERE uri=?').get(created.uri);
            assert.equal(indexed.content_hash, await sha256File(created.uri), 'the canonical index must match the final managed file');
        }
    }
    finally {
        second.db.close();
        x.svc.db.close();
    }
});
test('late embeddings cannot publish an obsolete managed-file index', async () => {
    const x = await setup();
    const second = await new PKSService(x.svc.cfg).open();
    let resume, notify, timer;
    const gate = new Promise(resolve => { resume = resolve; });
    const reached = new Promise(resolve => { notify = resolve; });
    try {
        const created = await x.svc.writer.create({ title: 'Delayed index writer', content: 'original' });
        const originalEmbed = x.svc.embeddings.embed.bind(x.svc.embeddings);
        let intercepted = false;
        x.svc.embeddings.embed = async (text) => {
            if (!intercepted && text.includes('slow older revision')) {
                intercepted = true;
                notify();
                await gate;
            }
            return originalEmbed(text);
        };
        const older = x.svc.writer.update({ uri: created.uri, append: ' slow older revision' });
        await Promise.race([
            reached,
            new Promise((_, reject) => { timer = setTimeout(() => reject(new Error('first embedding was not reached')), 2500); })
        ]);
        clearTimeout(timer);
        await second.writer.update({ uri: created.uri, append: ' newer canonical revision' });
        resume();
        await older;
        const content = await readFile(created.uri, 'utf8');
        assert.match(content, /slow older revision/);
        assert.match(content, /newer canonical revision/);
        const { sha256File } = await import('../src/util/fs.js');
        const indexed = x.svc.db.db.prepare('SELECT content_hash FROM documents WHERE uri=?').get(created.uri);
        assert.equal(indexed.content_hash, await sha256File(created.uri), 'stale embedding must not overwrite the latest canonical index');
    }
    finally {
        clearTimeout(timer);
        resume();
        second.db.close();
        x.svc.db.close();
    }
});
test('a delayed source scan cannot publish an obsolete managed-file snapshot', async () => {
    const x = await setup();
    const second = await new PKSService(x.svc.cfg).open();
    let resume, notify, timer;
    const gate = new Promise(resolve => { resume = resolve; });
    const reached = new Promise(resolve => { notify = resolve; });
    try {
        const created = await x.svc.writer.create({ title: 'Delayed source scan', content: 'original' });
        await writeFile(created.uri, (await readFile(created.uri, 'utf8')) + ' stale scan revision');
        const { stat } = await import('node:fs/promises');
        const { sha256File } = await import('../src/util/fs.js');
        const snapshot = await stat(created.uri);
        const snapshotHash = await sha256File(created.uri);
        const originalEmbed = x.svc.embeddings.embed.bind(x.svc.embeddings);
        let intercepted = false;
        x.svc.embeddings.embed = async (text) => {
            if (!intercepted && text.includes('stale scan revision')) {
                intercepted = true;
                notify();
                await gate;
            }
            return originalEmbed(text);
        };
        const staleIndex = x.svc.indexer.indexFile('managed', 'managed', created.uri, snapshot.mtime.toISOString(), snapshot.birthtime.toISOString(), snapshot.size, snapshotHash);
        await Promise.race([
            reached,
            new Promise((_, reject) => { timer = setTimeout(() => reject(new Error('stale scan embedding was not reached')), 2500); })
        ]);
        clearTimeout(timer);
        await second.writer.update({ uri: created.uri, append: ' newer writer revision' });
        resume();
        assert.equal(await staleIndex, null, 'changed source snapshots must be discarded rather than committed');
        const content = await readFile(created.uri, 'utf8');
        assert.match(content, /stale scan revision/);
        assert.match(content, /newer writer revision/);
        const indexed = x.svc.db.db.prepare('SELECT content_hash FROM documents WHERE uri=?').get(created.uri);
        assert.equal(indexed.content_hash, await sha256File(created.uri), 'the catalog hash must match the latest canonical file');
        const chunks = x.svc.db.db.prepare('SELECT c.text FROM chunks c JOIN documents d ON d.id=c.document_id WHERE d.uri=?').all(created.uri).map((row) => row.text).join('\\n');
        assert.match(chunks, /newer writer revision/, 'the published chunks must contain the latest file revision');
    }
    finally {
        clearTimeout(timer);
        resume();
        second.db.close();
        x.svc.db.close();
    }
});
test('managed undo requires the newest active mutation even when content is identical', async () => {
    const x = await setup();
    const created = await x.svc.writer.create({ title: 'Identical Revision Note', content: 'original' });
    const first = await x.svc.writer.update({ uri: created.uri, replace: 'same content' });
    const second = await x.svc.writer.update({ uri: created.uri, replace: 'same content' });
    await assert.rejects(x.svc.writer.undo(first.mutationId), /newer managed note mutation/i);
    assert.equal(await readFile(created.uri, 'utf8'), 'same content');
    await x.svc.writer.undo(second.mutationId);
    await x.svc.writer.undo(first.mutationId);
    assert.match(await readFile(created.uri, 'utf8'), /original/);
    await x.svc.writer.undo(created.mutationId);
    await assert.rejects(readFile(created.uri, 'utf8'), { code: 'ENOENT' });
    x.svc.db.close();
});
test('related Chinese suggestions do not count overlapping bigrams from one phrase as independent evidence', async () => {
    const x = await setup();
    const note = join(x.docs, 'night-piano.md');
    await writeFile(note, '# Night piano\\n夜的钢琴曲。');
    await x.svc.sync();
    const results = await x.svc.search('夜的钢琴曲', { mode: 'related', limit: 8 });
    assert.deepEqual(results, [], 'one Chinese concept must not satisfy the related-search evidence threshold through overlapping bigrams');
    x.svc.db.close();
});
test('related Chinese plant-care suggestions use full note evidence and suppress nearby-topic collisions', async () => {
    const x = await setup();
    const source = join(x.docs, '多肉浇水记录.md');
    const watering = join(x.docs, '多肉浇水间隔.md');
    const soil = join(x.docs, '盆栽土壤与光照.md');
    const variety = join(x.docs, '多肉品种记录.md');
    const unrelated = join(x.docs, '家庭日程安排.md');
    const body = '记录多肉植物浇水时间、土壤湿度、盆土干燥程度、光照、通风以及季节调整情况。';
    await writeFile(source, '# 多肉浇水记录\n' + body);
    await writeFile(watering, '# 多肉浇水间隔\n多肉植物需要控水，记录每次浇水量、土壤湿度和浇水间隔。');
    await writeFile(soil, '# 盆栽土壤与光照\n多肉植物土壤配比、光照、通风和控水记录。');
    await writeFile(variety, '# 多肉品种记录\n记录多肉植物品种、花期和叶片颜色。');
    await writeFile(unrelated, '# 家庭日程安排\n家庭成员日程、每周计划和待办事项。');
    await x.svc.sync();
    const query = '多肉浇水记录 ' + body;
    const results = await x.svc.search(query, { mode: 'related', excludeUri: source, limit: 8 });
    assert.ok(results.some((hit) => hit.uri === watering), 'watering interval note should be recommended');
    assert.ok(results.some((hit) => hit.uri === soil), 'soil and light-care note should be recommended');
    assert.ok(!results.some((hit) => hit.uri === variety), 'shared plant vocabulary without care evidence is insufficient');
    assert.ok(!results.some((hit) => hit.uri === unrelated), 'generic family scheduling must be suppressed');
    x.svc.db.close();
});
test('searches arbitrary filenames in additional opted-in roots without reading binary files', async () => {
    const x = await setup();
    const outside = join(x.root, 'outside-notes');
    await mkdir(outside, { recursive: true });
    x.svc.cfg.sourceRoots.push({ id: 'outside', type: 'local', name: 'Outside notes', root: outside });
    const movie = join(outside, 'trip-video.mov');
    await writeFile(movie, Buffer.from([0, 255, 1, 2, 3, 4]));
    const sheet = join(outside, 'budget.xlsx');
    await writeFile(sheet, Buffer.from('not an actual spreadsheet'));
    await writeFile(join(x.docs, 'study.md'), '# Study notes\nonly workspace content');
    const initial = await x.svc.sync();
    assert.equal(initial.errors.length, 0);
    const hit = (await x.svc.search('trip-video', { mode: 'metadata' })).find(r => r.uri === movie);
    assert.ok(hit, 'binary file should be visible in the file catalog');
    assert.equal(hit.indexStatus, 'metadata_only');
    assert.match(hit.snippet, /not indexed/);
    const row = x.svc.db.db.prepare('SELECT content_hash,index_status FROM documents WHERE uri=?').get(movie);
    assert.equal(row.content_hash, null, 'binary file should not be hashed or read');
    assert.equal(row.index_status, 'metadata_only');
    assert.equal(x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks WHERE document_id=?').get(hit.documentId).n, 0);
    const repeated = await x.svc.sync();
    assert.equal(repeated.errors.length, 0);
    assert.equal((await x.svc.search('trip-video', { mode: 'metadata' })).length, 1);
    const { unlink } = await import('node:fs/promises');
    await unlink(movie);
    const removed = await x.svc.sync();
    assert.equal(removed.errors.length, 0);
    assert.equal((await x.svc.search('trip-video', { mode: 'metadata' })).length, 0);
    x.svc.db.close();
});
test('metadata ranking, aliases and catalog cache invalidate after local and external writes', async () => {
    const { DatabaseSync } = await import('node:sqlite');
    const { unlink } = await import('node:fs/promises');
    const x = await setup();
    const exact = join(x.docs, '预算.md');
    const prefix = join(x.docs, '预算清单.md');
    const contains = join(x.docs, '年度预算备份.md');
    await writeFile(exact, '# 预算\\n去年账目');
    await writeFile(prefix, '# 预算清单\\n本月计划');
    await writeFile(contains, '# 预算备份\\n审核记录');
    await x.svc.sync();
    const initial = await x.svc.search('预算', { mode: 'metadata', limit: 8 });
    assert.deepEqual(initial.map((r) => r.uri).slice(0, 2), [exact, prefix], 'filename prefixes must outrank a later substring match');
    assert.equal(initial[2].uri, contains);
    const firstRevision = x.svc.searcher.catalogCache?.revision;
    assert.ok(firstRevision, 'small catalog should be cached');
    await x.svc.search('预算', { mode: 'metadata', limit: 8 });
    assert.equal(x.svc.searcher.catalogCache?.revision, firstRevision);
    const row = x.svc.db.db.prepare('SELECT id FROM documents WHERE uri=?').get(contains);
    x.svc.setSearchAliases(row.id, ['月度账目']);
    const alias = await x.svc.search('月度账目', { mode: 'metadata' });
    assert.equal(alias.length, 1);
    assert.equal(alias[0].uri, contains);
    assert.ok(alias[0].reasons.includes('verified_alias'));
    assert.notEqual(x.svc.searcher.catalogCache?.revision, firstRevision, 'local alias ledger writes must invalidate catalog projection');
    const other = new DatabaseSync(join(x.svc.cfg.dataDir, 'knowledge.db'));
    other.prepare('UPDATE documents SET title=? WHERE uri=?').run('专项数据备份.md', contains);
    other.close();
    assert.equal((await x.svc.search('专项数据', { mode: 'metadata' }))[0]?.uri, contains, 'another connection changing a filename must invalidate the catalog');
    const pathMatch = await x.svc.search('年度预算', { mode: 'metadata' });
    assert.equal(pathMatch[0]?.uri, contains, 'renaming display title must not hide a still-matching original filesystem path');
    assert.equal(pathMatch[0]?.title, '专项数据备份.md');
    await unlink(exact);
    await x.svc.sync();
    assert.ok(!(await x.svc.search('预算', { mode: 'metadata' })).some((r) => r.uri === exact), 'deleted files must disappear without a PKS restart');
    x.svc.db.close();
});
test('Chinese substring FTS fallback finds exact phrases inside longer Chinese text', async () => {
    const x = await setup();
    const matched = join(x.docs, 'dialysis-study.md');
    const unrelated = join(x.docs, 'unrelated-study.md');
    await writeFile(matched, '# 临床笔记\n患者正在进行腹膜透析治疗，需要观察血压。');
    await writeFile(unrelated, '# 临床笔记\n透析相关知识和腹腔观察是不同的内容。');
    await x.svc.sync();
    const results = await x.svc.search('腹膜透析', { mode: 'fts', limit: 10 });
    assert.ok(results.some((r) => r.uri === matched), 'Chinese substring must be found even when unicode61 groups long Han text');
    assert.ok(!results.some((r) => r.uri === unrelated), 'unrelated character overlap must not be treated as an exact phrase');
    x.svc.db.close();
});
test('syncRoot soft-delete physically removes chunks and FTS rows, not just the tombstone', async () => {
    // Regression for DL-03 (TS host path): deleting a document from the scan set
    // must delete derived rows from chunks and chunks_fts, not only set deleted_at.
    const { unlink } = await import('node:fs/promises');
    const x = await setup();
    const source = join(x.docs, 'deleted-source.md');
    await writeFile(source, '# Knowledge Note\nThis is indexable content that should leave no trace after deletion.');
    await x.svc.sync();
    // Confirm the document is indexed and has at least one chunk + FTS row.
    const doc = x.svc.db.db.prepare('SELECT id FROM documents WHERE uri=? AND deleted_at IS NULL').get(source);
    assert.ok(doc, 'document must be indexed before deletion');
    const chunksBefore = x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks WHERE document_id=?').get(doc.id);
    assert.ok(chunksBefore.n > 0, 'document must have at least one chunk before deletion');
    const ftsBefore = x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks_fts WHERE document_id=?').get(doc.id);
    assert.ok(ftsBefore.n > 0, 'document must have at least one FTS row before deletion');
    // Remove the file from disk so the next scan marks it deleted.
    await unlink(source);
    await x.svc.sync();
    // The document row must be tombstoned.
    const tombstone = x.svc.db.db.prepare('SELECT deleted_at FROM documents WHERE id=?').get(doc.id);
    assert.ok(tombstone?.deleted_at, 'document row must carry a deleted_at tombstone');
    // Derived data must be physically gone — zero rows, not just invisible.
    const chunksAfter = x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks WHERE document_id=?').get(doc.id);
    assert.equal(chunksAfter.n, 0, 'chunks must be physically deleted when the source document is soft-deleted');
    const ftsAfter = x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks_fts WHERE document_id=?').get(doc.id);
    assert.equal(ftsAfter.n, 0, 'chunks_fts rows must be physically deleted when the source document is soft-deleted');
    // Restore identical bytes and mtime: a tombstone must never hit either unchanged fast path.
    const { utimes } = await import('node:fs/promises');
    await writeFile(source, '# Knowledge Note\nThis is indexable content that should leave no trace after deletion.');
    const previous = x.svc.db.db.prepare('SELECT modified_at FROM documents WHERE id=?').get(doc.id);
    const restoredTime = new Date(previous.modified_at);
    await utimes(source, restoredTime, restoredTime);
    await x.svc.sync();
    const restored = x.svc.db.db.prepare('SELECT deleted_at,index_status FROM documents WHERE id=?').get(doc.id);
    assert.equal(restored.deleted_at, null);
    assert.equal(restored.index_status, 'indexed');
    assert.ok(x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks WHERE document_id=?').get(doc.id).n > 0);
    assert.ok(x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks_fts WHERE document_id=?').get(doc.id).n > 0);
    x.svc.db.close();
});
test('syncNotionSnapshot soft-delete physically removes chunks and FTS rows for removed Notion pages', async () => {
    // Regression for DL-03 (TS host path, Notion code path): same guarantees as
    // syncRoot but exercised through the Notion metadata snapshot reconciliation loop.
    const x = await setup();
    const snapshot = join(x.root, 'notion-dl03.json');
    x.svc.cfg.notion = { enabled: true, auth: 'notion_snapshot', snapshotPath: snapshot, contentMode: 'metadata', workspaceId: 'ws-dl03' };
    // First sync: index a single Notion page.
    await writeFile(snapshot, JSON.stringify({ schemaVersion: 1, mode: 'metadata', workspaceId: 'ws-dl03', workspaceName: 'DL03', fetchedAt: '2026-08-20T00:00:00Z', results: [{ object: 'page', id: 'dl03-page-1', title: 'DL03 Test Page', last_edited_time: '2026-08-19T00:00:00Z', url: 'https://www.notion.so/dl03-page-1', parent: { type: 'workspace', workspace: true } }] }));
    await x.svc.sync();
    const doc = x.svc.db.db.prepare("SELECT id FROM documents WHERE uri='notion://dl03-page-1' AND deleted_at IS NULL").get();
    assert.ok(doc, 'Notion page must be indexed before removal');
    const chunksBefore = x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks WHERE document_id=?').get(doc.id);
    assert.ok(chunksBefore.n > 0, 'Notion page must have at least one chunk before removal');
    const ftsBefore = x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks_fts WHERE document_id=?').get(doc.id);
    assert.ok(ftsBefore.n > 0, 'Notion page must have at least one FTS row before removal');
    // Second sync: snapshot no longer contains the page → reconciliation marks it deleted.
    await writeFile(snapshot, JSON.stringify({ schemaVersion: 1, mode: 'metadata', workspaceId: 'ws-dl03', workspaceName: 'DL03', fetchedAt: '2026-08-20T01:00:00Z', results: [] }));
    await x.svc.sync();
    const tombstone = x.svc.db.db.prepare("SELECT deleted_at FROM documents WHERE id=?").get(doc.id);
    assert.ok(tombstone?.deleted_at, 'Notion page must be tombstoned after removal from snapshot');
    const chunksAfter = x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks WHERE document_id=?').get(doc.id);
    assert.equal(chunksAfter.n, 0, 'chunks must be physically deleted when a Notion page is soft-deleted');
    const ftsAfter = x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks_fts WHERE document_id=?').get(doc.id);
    assert.equal(ftsAfter.n, 0, 'chunks_fts rows must be physically deleted when a Notion page is soft-deleted');
    // Restoring the exact previous snapshot must rebuild the purged rows.
    await writeFile(snapshot, JSON.stringify({ schemaVersion: 1, mode: 'metadata', workspaceId: 'ws-dl03', workspaceName: 'DL03', fetchedAt: '2026-08-20T00:00:00Z', results: [{ object: 'page', id: 'dl03-page-1', title: 'DL03 Test Page', last_edited_time: '2026-08-19T00:00:00Z', url: 'https://www.notion.so/dl03-page-1', parent: { type: 'workspace', workspace: true } }] }));
    await x.svc.sync();
    assert.equal(x.svc.db.db.prepare('SELECT deleted_at FROM documents WHERE id=?').get(doc.id).deleted_at, null);
    assert.ok(x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks WHERE document_id=?').get(doc.id).n > 0);
    assert.ok(x.svc.db.db.prepare('SELECT COUNT(*) n FROM chunks_fts WHERE document_id=?').get(doc.id).n > 0);
    // An incomplete snapshot must not be interpreted as an intentional empty list.
    for (const invalid of [{ schemaVersion: 1 }, { results: [], has_more: true }, { results: [{ object: 'page' }] }]) {
        await writeFile(snapshot, JSON.stringify(invalid));
        const result = await x.svc.sync();
        assert.ok(result.errors.some((e) => String(e.error).includes('invalid Notion snapshot')));
        assert.equal(x.svc.db.db.prepare('SELECT deleted_at FROM documents WHERE id=?').get(doc.id).deleted_at, null);
    }
    x.svc.db.close();
});
test('source reconciliation rolls back tombstone and FTS purge together on failure', async () => {
    const { unlink } = await import('node:fs/promises');
    const x = await setup();
    try {
        const source = join(x.docs, 'atomic-purge.md');
        await writeFile(source, '# Atomic purge fixture\nSearchable body.');
        await x.svc.sync();
        const db = x.svc.db.db;
        const doc = db.prepare('SELECT id FROM documents WHERE uri=?').get(source);
        const count = (table) => Number(db.prepare(`SELECT COUNT(*) n FROM ${table} WHERE document_id=?`).get(doc.id).n);
        const chunks = count('chunks'), fts = count('chunks_fts');
        assert.ok(chunks > 0 && fts > 0);
        await unlink(source);
        db.exec("CREATE TRIGGER fixture_purge_failure BEFORE DELETE ON chunks BEGIN SELECT RAISE(ABORT,'fixture purge failure'); END");
        await assert.rejects(x.svc.sync(), /fixture purge failure/);
        assert.equal(db.prepare('SELECT deleted_at FROM documents WHERE id=?').get(doc.id).deleted_at, null);
        assert.equal(count('chunks'), chunks);
        assert.equal(count('chunks_fts'), fts);
        db.exec('DROP TRIGGER fixture_purge_failure');
        await x.svc.sync();
        assert.ok(db.prepare('SELECT deleted_at FROM documents WHERE id=?').get(doc.id).deleted_at);
        assert.equal(count('chunks'), 0);
        assert.equal(count('chunks_fts'), 0);
    }
    finally {
        x.svc.db.close();
    }
});
test('KnowledgeDB.maintainStorage checkpoints oversized WAL and skips below threshold', async () => {
    const x = await setup();
    try {
        const below = x.svc.db.maintainStorage();
        assert.ok(below.pageSize > 0);
        assert.equal(below.checkpoint, 'below_threshold');
        const p = join(x.docs, 'wal-seed.md');
        await writeFile(p, '# WAL seed\n' + 'data '.repeat(2000));
        await x.svc.sync();
        const forced = x.svc.db.maintainStorage(1);
        assert.equal(forced.checkpoint, 'truncated');
        assert.equal(forced.walBytesAfter, 0);
    }
    finally {
        x.svc.db.close();
    }
});
test('Indexer.purgeExpiredIndexData removes expired tombstones and preserves verified observations', async () => {
    const x = await setup();
    try {
        const db = x.svc.db.db;
        db.exec(`
      INSERT INTO sources (id, type, name, root_uri, created_at, updated_at)
      VALUES ('src_old', 'local', 'Old', '/tmp/old', datetime('now', '-60 days'), datetime('now', '-60 days'));
      INSERT INTO documents (id, source_id, source_type, uri, canonical_uri, title, index_status, deleted_at, created_at, modified_at)
      VALUES
        ('doc_exp', 'src_old', 'local', '/tmp/old/a.md', '/tmp/old/a.md', 'Exp', 'deleted', datetime('now', '-45 days'), datetime('now', '-60 days'), datetime('now', '-45 days')),
        ('doc_verified', 'src_old', 'local', '/tmp/old/v.md', '/tmp/old/v.md', 'Verified', 'deleted', datetime('now', '-45 days'), datetime('now', '-60 days'), datetime('now', '-45 days')),
        ('doc_recent', 'src_old', 'local', '/tmp/old/b.md', '/tmp/old/b.md', 'Recent', 'deleted', datetime('now', '-2 days'), datetime('now', '-10 days'), datetime('now', '-2 days'));
      INSERT INTO chunks (id, document_id, ordinal, text, start_offset, end_offset, content_hash)
      VALUES ('chk_exp', 'doc_exp', 0, 'orphan', 0, 6, 'h1');
      INSERT INTO chunks_fts (chunk_id, document_id, title, text)
      VALUES ('chk_exp', 'doc_exp', 'Exp', 'orphan');
      INSERT INTO medical_observations (id, observation_type, value, unit, observed_at, source_document_id, extraction_method, confidence, verified, created_at)
      VALUES ('obs_v', 'creatinine', 90, 'umol/L', '2026-01-01', 'doc_verified', 'manual', 1.0, 1, datetime('now', '-45 days'));
      INSERT INTO sync_state (source_id, last_scan_at, stats_json)
      VALUES ('src_old', datetime('now', '-45 days'), '{}');
    `);
        const res = await x.svc.indexer.purgeExpiredIndexData(30);
        assert.equal(res.purgedDocuments, 1);
        assert.equal(res.purgedChunks, 1);
        assert.equal(res.purgedSyncStates, 0);
        assert.equal(db.prepare("SELECT COUNT(*) n FROM documents WHERE id='doc_verified'").get().n, 1);
        assert.equal(db.prepare("SELECT COUNT(*) n FROM medical_observations WHERE id='obs_v'").get().n, 1);
        assert.equal(db.prepare("SELECT COUNT(*) n FROM chunks_fts WHERE document_id='doc_exp'").get().n, 0);
    }
    finally {
        x.svc.db.close();
    }
});
test('Indexer.purgeExpiredIndexData cleans historical soft-deleted and dangling orphan chunks idempotently', async () => {
    const x = await setup();
    try {
        const db = x.svc.db.db;
        db.exec(`
      PRAGMA foreign_keys = OFF;
      INSERT INTO sources (id, type, name, root_uri, created_at, updated_at)
      VALUES ('src_hist', 'local', 'Hist', '/tmp/hist', datetime('now', '-10 days'), datetime('now', '-10 days'));
      INSERT INTO documents (id, source_id, source_type, uri, canonical_uri, title, index_status, deleted_at, created_at, modified_at)
      VALUES
        ('doc_recent_del', 'src_hist', 'local', '/tmp/hist/del.md', '/tmp/hist/del.md', 'RecentDel', 'deleted', datetime('now', '-2 days'), datetime('now', '-10 days'), datetime('now', '-2 days')),
        ('doc_active', 'src_hist', 'local', '/tmp/hist/live.md', '/tmp/hist/live.md', 'Active', 'indexed', NULL, datetime('now', '-10 days'), datetime('now', '-1 day'));
      INSERT INTO chunks (id, document_id, ordinal, text, start_offset, end_offset, content_hash)
      VALUES
        ('chk_hist_del', 'doc_recent_del', 0, 'legacy soft-deleted body', 0, 24, 'h_del'),
        ('chk_dangling', 'doc_ghost_missing', 0, 'dangling ghost body', 0, 19, 'h_ghost'),
        ('chk_active', 'doc_active', 0, 'live active body', 0, 16, 'h_live');
      INSERT INTO chunks_fts (chunk_id, document_id, title, text)
      VALUES
        ('chk_hist_del', 'doc_recent_del', 'RecentDel', 'legacy soft-deleted body'),
        ('chk_dangling', 'doc_ghost_missing', 'Ghost', 'dangling ghost body'),
        ('chk_active', 'doc_active', 'Active', 'live active body');
      INSERT INTO medical_observations (id, observation_type, value, unit, observed_at, source_document_id, extraction_method, confidence, verified, created_at)
      VALUES ('obs_hist_v', 'creatinine', 88, 'umol/L', '2026-01-01', 'doc_recent_del', 'manual', 1.0, 1, datetime('now', '-2 days'));
      PRAGMA foreign_keys = ON;
    `);
        const first = await x.svc.indexer.purgeExpiredIndexData(30);
        assert.equal(first.purgedDocuments, 0);
        assert.equal(first.purgedChunks, 2);
        assert.equal(db.prepare('SELECT COUNT(*) n FROM chunks').get().n, 1);
        assert.equal(db.prepare('SELECT COUNT(*) n FROM chunks_fts').get().n, 1);
        assert.equal(db.prepare("SELECT COUNT(*) n FROM medical_observations WHERE id='obs_hist_v'").get().n, 1);
        const second = await x.svc.indexer.purgeExpiredIndexData(30);
        assert.equal(second.purgedDocuments, 0);
        assert.equal(second.purgedChunks, 0);
    }
    finally {
        x.svc.db.close();
    }
});
test('KnowledgeDB.maintainStorage vacuums fragmented freelist pages above threshold', async () => {
    const x = await setup();
    try {
        const db = x.svc.db.db;
        db.exec(`
      CREATE TABLE scratch(payload TEXT);
      WITH RECURSIVE cnt(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM cnt WHERE x<400)
      INSERT INTO scratch(payload) SELECT hex(randomblob(500)) FROM cnt;
      DROP TABLE scratch;
    `);
        const report = x.svc.db.maintainStorage(16 * 1024 * 1024, 1024);
        assert.equal(report.compaction, 'vacuumed');
        assert.equal(report.freelistCount, 0);
        assert.equal(report.reclaimableBytes, 0);
    }
    finally {
        x.svc.db.close();
    }
});
test('Indexer.pruneHistoryTables keeps latest corrections and active undo targets while trimming expired history', async () => {
    const x = await setup();
    try {
        const db = x.svc.db.db;
        db.exec(`
      INSERT INTO corrections (id, target_id, field, old_value, new_value, reason, created_at)
      VALUES
        ('c1', 'doc1', 'search_aliases', '[]', '["a"]', 'old', datetime('now', '-60 days')),
        ('c2', 'doc1', 'search_aliases', '["a"]', '["a","b"]', 'latest', datetime('now', '-1 day'));
      INSERT INTO mutations (id, actor, action, source, uri, before_json, after_json, timestamp, reason, reversible, undone_at)
      VALUES
        ('m_undone_old', 'user', 'update', 'managed', 'fixture:a.md', '{"content":"v0"}', '{"content":"v1"}', datetime('now', '-45 days'), 'r', 1, datetime('now', '-44 days')),
        ('m_superseded_old', 'user', 'update', 'managed', 'fixture:a.md', '{"content":"v1"}', '{"content":"v2"}', datetime('now', '-40 days'), 'r', 1, NULL),
        ('m_active_old', 'user', 'update', 'managed', 'fixture:a.md', '{"content":"v2"}', '{"content":"v3"}', datetime('now', '-35 days'), 'r', 1, NULL),
        ('m_recent_undone', 'user', 'update', 'managed', 'fixture:b.md', '{"content":"b0"}', '{"content":"b1"}', datetime('now', '-2 days'), 'r', 1, datetime('now', '-1 day'));
    `);
        const res = await x.svc.indexer.pruneHistoryTables(30);
        assert.equal(res.prunedCorrections, 1);
        assert.equal(res.trimmedMutations, 2);
        const corr = db.prepare('SELECT id FROM corrections').all();
        assert.deepEqual(corr.map(r => r.id), ['c2']);
        const row = (id) => db.prepare('SELECT before_json, after_json FROM mutations WHERE id=?').get(id);
        assert.equal(row('m_undone_old').before_json, null);
        assert.equal(row('m_superseded_old').before_json, null);
        assert.equal(row('m_active_old').before_json, '{"content":"v2"}');
        assert.equal(row('m_recent_undone').before_json, '{"content":"b0"}');
    }
    finally {
        x.svc.db.close();
    }
});
test('PKSService multi-round churn soak keeps host index and storage bounded with zero ghost hits', async () => {
    const { unlink } = await import('node:fs/promises');
    const x = await setup();
    try {
        for (let round = 0; round < 5; round++) {
            for (let i = 0; i < 10; i++) {
                const name = i < 2 ? `round_${round}_doc_${i}.md` : `stable_doc_${i}.md`;
                await writeFile(join(x.docs, name), `# Doc ${i} Round ${round}\nHostSoakTokenR${round}I${i} ` + 'body '.repeat(80));
            }
            if (round > 0) {
                for (let i = 0; i < 2; i++) {
                    try {
                        await unlink(join(x.docs, `round_${round - 1}_doc_${i}.md`));
                    }
                    catch { }
                }
            }
            await x.svc.sync();
            x.svc.db.maintainStorage(64 * 1024, 16 * 1024);
        }
        const db = x.svc.db.db;
        const activeDocs = Number(db.prepare('SELECT COUNT(*) n FROM documents WHERE deleted_at IS NULL').get().n);
        const activeChunks = Number(db.prepare('SELECT COUNT(*) n FROM chunks').get().n);
        const activeFts = Number(db.prepare('SELECT COUNT(*) n FROM chunks_fts').get().n);
        assert.equal(activeDocs, 10);
        assert.equal(activeChunks, 10);
        assert.equal(activeFts, 10);
        const ghostHits = await x.svc.search('HostSoakTokenR0I0', { mode: 'fts' });
        assert.equal(ghostHits.length, 0);
        const m1 = x.svc.db.maintainStorage(64 * 1024, 16 * 1024);
        const m2 = x.svc.db.maintainStorage(64 * 1024, 16 * 1024);
        assert.equal(m2.compaction, 'below_threshold');
        assert.ok(m2.freelistCount <= m1.freelistCount);
    }
    finally {
        x.svc.db.close();
    }
});
test('DL-08 host index version config fingerprint and targeted invalidation preserve live chunks and tombstones', async () => {
    const { unlink } = await import('node:fs/promises');
    const x = await setup();
    try {
        await writeFile(join(x.docs, 'keep.md'), '# Keep\nHostDL08SearchableBody');
        await writeFile(join(x.docs, 'gone.md'), '# Gone\nWillBeDeleted');
        await x.svc.sync();
        // Soft-delete gone.md
        await unlink(join(x.docs, 'gone.md'));
        await x.svc.sync();
        const status0 = x.svc.db.getIndexVersionStatus();
        assert.equal(status0.configFingerprint.length, 64);
        assert.equal(status0.invalidationScope, 'none');
        assert.equal(status0.pendingReindexCount, 0);
        // 1) Chunking change -> targeted content_chunks invalidation, preserving live chunks & tombstones
        const vChunk = { ...status0.version, chunkMaxChars: 2048 };
        const r1 = x.svc.db.reconcileIndexVersion(vChunk);
        assert.equal(r1.invalidationScope, 'content_chunks');
        assert.equal(r1.previousFingerprint, status0.configFingerprint);
        const status1 = x.svc.db.getIndexVersionStatus();
        assert.equal(status1.pendingReindexCount, 1);
        const liveHits = await x.svc.search('HostDL08SearchableBody', { mode: 'fts' });
        assert.ok(liveHits.length >= 1, 'live chunks remain searchable during incremental migration');
        const goneRow = x.svc.db.db.prepare("SELECT index_status FROM documents WHERE title='gone.md'").get();
        assert.equal(goneRow?.index_status, 'deleted');
        // Idempotent repeat
        const r1Repeat = x.svc.db.reconcileIndexVersion(vChunk);
        assert.equal(r1Repeat.invalidationScope, 'none');
        // 2) Generation upgrade -> schema_generation invalidation
        const vGen2 = { ...vChunk, indexGeneration: 2 };
        const r2 = x.svc.db.reconcileIndexVersion(vGen2);
        assert.equal(r2.invalidationScope, 'schema_generation');
    }
    finally {
        x.svc.db.close();
    }
});
test('DL-14: Chinese word segmentation and semantic recall beyond 5000 chunks without unbounded cache', async () => {
    const { SearchEngine, evaluateSemanticRecall } = await import('../src/core/search.js');
    const { HashEmbeddingProvider } = await import('../src/core/embedding.js');
    const x = await setup();
    try {
        const db = x.svc.db.db;
        const emb = new HashEmbeddingProvider(64);
        const now = new Date().toISOString();
        db.prepare(`INSERT OR IGNORE INTO sources(id,type,name,root_uri,config_json,enabled,created_at,updated_at) VALUES('src_dl14','local_folder','DL14','/tmp/dl14','{}',1,?,?)`).run(now, now);
        // 1) Chinese segmentation: query "数据库索引优化" matches "数据库的索引需要全面优化"
        const zhText = '今天整理了数据库的索引需要全面优化的实施方案。';
        const zhVec = JSON.stringify(await emb.embed(zhText));
        db.prepare(`INSERT INTO documents(id,source_id,source_type,uri,canonical_uri,title,document_type,modified_at,index_status) VALUES('doc_zh','src_dl14','local_folder','/tmp/dl14/zh.md','/tmp/dl14/zh.md','zh.md','note','2026-01-01T00:00:00.000Z','indexed')`).run();
        db.prepare(`INSERT INTO chunks(id,document_id,ordinal,text,embedding_json,embedding_provider,embedding_dim,content_hash) VALUES('chk_zh','doc_zh',0,?,?,?,64,'h_zh')`).run(zhText, zhVec, emb.id);
        db.prepare(`INSERT INTO chunks_fts(chunk_id,document_id,title,text) VALUES('chk_zh','doc_zh','zh.md',?)`).run(zhText);
        const engine = new SearchEngine(x.svc.db, emb);
        const zhHits = await engine.search('数据库索引优化', { mode: 'fts', limit: 5 });
        assert.ok(zhHits.some((h) => h.documentId === 'doc_zh'), 'Segmented Chinese FTS query should recall doc_zh');
        // 2) Semantic > 5000 chunks: place target document in the oldest chunk, then add 5050 newer filler chunks
        const targetText = 'quantum lattice entanglement spectroscopy calibration notes';
        const targetVec = JSON.stringify(await emb.embed(targetText));
        db.prepare(`INSERT INTO documents(id,source_id,source_type,uri,canonical_uri,title,document_type,modified_at,index_status) VALUES('doc_old_target','src_dl14','local_folder','/tmp/dl14/old.md','/tmp/dl14/old.md','old.md','note','2020-01-01T00:00:00.000Z','indexed')`).run();
        db.prepare(`INSERT INTO chunks(id,document_id,ordinal,text,embedding_json,embedding_provider,embedding_dim,content_hash) VALUES('chk_old_target','doc_old_target',0,?,?,?,64,'h_old')`).run(targetText, targetVec, emb.id);
        const fillerText = 'daily meeting grocery list weather forecast';
        const fillerVec = JSON.stringify(await emb.embed(fillerText));
        const insDoc = db.prepare(`INSERT INTO documents(id,source_id,source_type,uri,canonical_uri,title,document_type,modified_at,index_status) VALUES(?,'src_dl14','local_folder',?,?,'filler.md','note','2026-12-01T00:00:00.000Z','indexed')`);
        const insChk = db.prepare(`INSERT INTO chunks(id,document_id,ordinal,text,embedding_json,embedding_provider,embedding_dim,content_hash) VALUES(?,?,0,?,?,?,64,'h_f')`);
        db.exec('BEGIN');
        for (let i = 0; i < 5050; i++) {
            const did = `doc_f_${i}`;
            const uri = `/tmp/dl14/f_${i}.md`;
            insDoc.run(did, uri, uri);
            insChk.run(`chk_f_${i}`, did, fillerText, fillerVec, emb.id);
        }
        db.exec('COMMIT');
        const evalResult = await evaluateSemanticRecall(engine, [{ query: 'quantum lattice entanglement spectroscopy', expectedDocumentId: 'doc_old_target' }], 10);
        assert.equal(evalResult.meanRecallAtK, 1, 'Oldest chunk beyond 5000 must still be recalled');
        assert.equal(engine.semanticCache, null, 'Large corpus (>5000 chunks) must not populate unbounded semanticCache');
    }
    finally {
        x.svc.db.close();
    }
});
test('unchanged sync does not write SQLite or bump PRAGMA data_version on concurrent readers', async () => {
    const { DatabaseSync } = await import('node:sqlite');
    const x = await setup();
    const notePath = join(x.docs, 'stable-note.md');
    await writeFile(notePath, '# Stable Note\n肌酐 100 μmol/L\n');
    await x.svc.sync();
    const reader = new DatabaseSync(join(x.svc.cfg.dataDir, 'knowledge.db'));
    try {
        const readVersion = () => Number(reader.prepare('PRAGMA data_version').get().data_version);
        const initialVersion = readVersion();
        const initialHealth = x.svc.db.db.prepare('SELECT generated_at FROM memory_profiles WHERE domain=?').get('health');
        const initialSource = x.svc.db.db.prepare('SELECT updated_at FROM sources WHERE id=?').get('docs');
        const initialSyncState = x.svc.db.db.prepare('SELECT last_scan_at FROM sync_state WHERE source_id=?').get('docs');
        const idleScan = await x.svc.sync();
        assert.equal(idleScan.indexed, 0);
        assert.equal(idleScan.skipped, 1);
        assert.equal(readVersion(), initialVersion, 'Unchanged sync must not bump PRAGMA data_version on concurrent readers');
        assert.equal(x.svc.db.db.prepare('SELECT generated_at FROM memory_profiles WHERE domain=?').get('health')?.generated_at, initialHealth.generated_at);
        assert.equal(x.svc.db.db.prepare('SELECT updated_at FROM sources WHERE id=?').get('docs')?.updated_at, initialSource.updated_at);
        assert.equal(x.svc.db.db.prepare('SELECT last_scan_at FROM sync_state WHERE source_id=?').get('docs')?.last_scan_at, initialSyncState.last_scan_at);
        await new Promise((resolve) => setTimeout(resolve, 25));
        await writeFile(notePath, '# Stable Note\n肌酐 108 μmol/L\nupdated line\n');
        const changedScan = await x.svc.sync();
        assert.equal(changedScan.indexed, 1);
        assert.ok(readVersion() > initialVersion, 'Real document change must bump PRAGMA data_version');
    }
    finally {
        reader.close();
        x.svc.db.close();
    }
});
