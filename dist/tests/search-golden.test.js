// @ts-nocheck
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { PKSService } from '../src/core/service.js';
const corpus = JSON.parse(await readFile(new URL('./fixtures/search-golden-v1.json', import.meta.url), 'utf8'));
test('PKS search contract golden corpus v1', async () => {
    assert.equal(corpus.schemaVersion, 1);
    assert.equal(corpus.contract, 'pks.search.golden.v1');
    const root = await mkdtemp(join(tmpdir(), 'pks-golden-'));
    const docs = join(root, 'docs');
    const managed = join(root, 'managed');
    await mkdir(docs, { recursive: true });
    await mkdir(managed, { recursive: true });
    const cfg = {
        dataDir: join(root, 'data'), managedStore: managed, port: 0, host: '127.0.0.1',
        sourceRoots: [
            { id: 'docs', type: 'local', name: 'Docs', root: docs },
            { id: 'managed', type: 'managed', name: 'Managed', root: managed }
        ],
        semantic: { provider: 'hash', dimensions: 128 }
    };
    const service = await new PKSService(cfg).open();
    try {
        for (const doc of corpus.documents) {
            await writeFile(join(doc.source === 'managed' ? managed : docs, doc.file), doc.content, 'utf8');
        }
        await service.sync();
        for (const scenario of corpus.queries) {
            const results = await service.search(scenario.query, {
                mode: scenario.mode, source: scenario.source,
                excludeUri: scenario.excludeFile ? join(docs, scenario.excludeFile) : undefined,
                limit: 20
            });
            const files = results.map(result => result.uri.split('/').pop());
            if (scenario.expectedFiles)
                assert.deepEqual(files, scenario.expectedFiles, `golden case: ${scenario.id}`);
            if (scenario.expectedPrefixFiles)
                assert.deepEqual(files.slice(0, scenario.expectedPrefixFiles.length), scenario.expectedPrefixFiles, `golden ranking prefix: ${scenario.id}`);
            if (scenario.expectedContainsFiles) {
                for (const file of scenario.expectedContainsFiles) {
                    assert.ok(files.includes(file), `golden candidates: ${scenario.id} must include ${file}`);
                }
            }
            for (const reason of scenario.requiredReasons) {
                assert.ok(results.some(result => result.reasons.includes(reason)), `golden case ${scenario.id} must preserve reason ${reason}`);
            }
        }
    }
    finally {
        service.db.close();
    }
});
test('Han literal substring fallback enforces rowid batch scan cap and handles rowid gaps', async () => {
    const root = await mkdtemp(join(tmpdir(), 'pks-han-bound-'));
    const docs = join(root, 'docs');
    const managed = join(root, 'managed');
    await mkdir(docs, { recursive: true });
    await mkdir(managed, { recursive: true });
    const cfg = {
        dataDir: join(root, 'data'), managedStore: managed, port: 0, host: '127.0.0.1',
        sourceRoots: [
            { id: 'docs', type: 'local', name: 'Docs', root: docs },
            { id: 'managed', type: 'managed', name: 'Managed', root: managed }
        ],
        semantic: { provider: 'hash', dimensions: 128 }
    };
    const service = await new PKSService(cfg).open();
    const { SearchEngine } = await import('../src/core/search.js');
    const origBatch = SearchEngine.literalBatchRows;
    const origCap = SearchEngine.maxLiteralScanChunks;
    try {
        for (let i = 0; i < 30; i += 1) {
            await writeFile(join(docs, `filler-${String(i).padStart(2, '0')}.md`), `# Filler ${i}\n普通英文占位内容 alpha beta ${i}\n`, 'utf8');
        }
        await writeFile(join(docs, 'target-late.md'), '# Late Note\n深度学习框架中的量子纠缠检索测试文档\n', 'utf8');
        await service.sync();
        SearchEngine.literalBatchRows = 5;
        SearchEngine.maxLiteralScanChunks = 15;
        const capped = await service.search('量子纠缠', { mode: 'fts', limit: 10 });
        assert.equal(capped.length, 0, 'scan cap of 15 chunks must not reach chunk 31');
        SearchEngine.maxLiteralScanChunks = 100;
        const found = await service.search('量子纠缠', { mode: 'fts', limit: 10 });
        assert.equal(found.length, 1, 'higher scan cap must find the Han literal match across batches');
        assert.ok(found[0].uri.endsWith('target-late.md'));
        assert.ok(found[0].reasons.includes('literal_substring'));
        service.db.db.prepare('DELETE FROM chunks WHERE rowid <= 10').run();
        const afterGaps = await service.search('量子纠缠', { mode: 'fts', limit: 10 });
        assert.equal(afterGaps.length, 1, 'rowid-bounded windowing must traverse rowid gaps cleanly');
        assert.ok(afterGaps[0].uri.endsWith('target-late.md'));
    }
    finally {
        SearchEngine.literalBatchRows = origBatch;
        SearchEngine.maxLiteralScanChunks = origCap;
        service.db.close();
    }
});
