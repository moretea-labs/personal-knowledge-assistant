# DL-15 大规模基准测试基线报告 (Scale & Specialized Corpus Baseline)

> 关联 Issue: [#47](https://github.com/moretea-labs/personal-knowledge-assistant/issues/47) (`P2 DL-15`)  
> 原则: **先定基线再定预算，不假称已达标**。本报告仅记录在隔离合成数据集（`temp_dir()` / `/tmp`）下实测得到的数据，不触碰真实用户知识库。

## 1. 测试环境与执行命令

- **主机硬件**: Apple M4, 10 CPU cores, 24 GiB RAM (`25,769,803,776` bytes)
- **系统与运行时**: macOS 27.0 (`arm64e-apple-macos14.0` target), Node `v26.7.0`, Rust release (`--release`), Swift release (`-c release`)
- **隔离方式**: 所有写入与查询均在临时目录（`tempfile::tempdir()` / `FileManager.default.temporaryDirectory`）执行并在测试结束清理。
- **复现命令**:
  - Rust 全量规模与专项基准:
    ```bash
    cd native/pks-core
    cargo build --release --example bench_embedded
    for s in 1000 10000 50000 100000; do ./target/release/examples/bench_embedded --scales "$s" --json; done
    ./target/release/examples/bench_embedded --scales "" --specialized --json
    ```
  - Swift Release 专项基准:
    ```bash
    swift test --package-path integrations/leafspan-shared -c release --filter DL15ScaleBaselineTests
    ```
  - Node 元数据基准 (`20,000` 文档):
    ```bash
    npm run benchmark:metadata
    ```

## 2. 关键发现：冷建库 $O(N^2)$ FTS5 全表扫描瓶颈修复

在首次运行 50,000 文档规模基准时，发现 `native/pks-core/src/embedded.rs` 中 `index_embedded_document` 对全新文档（`existing.is_none()`）仍无条件执行：

```sql
DELETE FROM chunks_fts WHERE document_id = ?1
DELETE FROM chunks WHERE document_id = ?1
```

由于 `chunks_fts` 中 `document_id` 为 `UNINDEXED` 列，每次插入新文档都会触发 FTS5 全表扫描，导致冷建库复杂度退化为 $O(N^2)$（100k 规模预计 >14.6 分钟）。将上述两条 `DELETE` 包裹在 `if existing.is_some() { ... }` 后：

| 规模 | 修复前冷建库 (ms) | 修复后冷建库 (ms) | 加速比 |
| --- | ---: | ---: | ---: |
| 10,000 docs | 7,847.40 | 1,818.41 | 4.32x |
| 50,000 docs | 219,066.58 | 11,376.05 | 19.26x |
| 100,000 docs | 取消（预计 ~876,000） | 25,199.86 | ~34.8x |

## 3. Rust `pks-core` 规模基线 (1k / 10k / 50k / 100k)

以下数据来自修复后的 `bench_embedded --json` 独立进程实测（`chunks = documents`, `fts_rows = documents`, `pending_tasks = 0`）：

### 3.1 建库与检索延迟 (ms)

| 规模 (docs) | Cold Index | Unchanged Reindex | Cold Auto p50 / p95 | Warm Auto p50 / p95 | Cold FTS p50 / p95 | Warm FTS p50 / p95 | Cold Semantic p50 / p95 | Warm Semantic p50 / p95 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1,000 | 177.98 | 50.14 | 2.36 / 3.31 | 2.21 / 2.31 | 1.47 / 1.63 | 1.50 / 2.12 | 0.16 / 4.85 | 0.16 / 0.17 |
| 10,000 | 1,818.41 | 498.44 | 22.14 / 28.84 | 23.02 / 24.55 | 15.96 / 16.86 | 15.86 / 18.17 | 49.67 / 51.97 | 46.32 / 48.79 |
| 50,000 | 11,376.05 | 3,029.21 | 199.51 / 261.11 | 138.34 / 198.86 | 122.96 / 156.53 | 118.47 / 209.55 | 271.03 / 276.89 | 318.96 / 426.11 |
| 100,000 | 25,199.86 | 5,735.88 | 431.18 / 502.12 | 295.49 / 467.27 | 368.67 / 390.42 | 234.76 / 400.51 | 795.13 / 1013.44 | 625.06 / 943.19 |

### 3.2 存储、内存与系统资源 (`getrusage` + SQLite PRAGMA)

| 规模 (docs) | DB Bytes | WAL Before/After Maint | SHM Bytes | Page Count / Freelist | Checkpoint | Peak RSS | CPU User / Sys (ms) | I/O In/Out Blocks |
| ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 1,000 | 5,439,488 (5.19 MiB) | 4,223,032 (4.03 MiB) | 32,768 | 1,327 / 0 | `below_threshold` | 13,107,200 (12.50 MiB) | 249.39 / 164.22 | 0 / 0 |
| 10,000 | 53,358,592 (50.89 MiB) | 4,243,632 (4.05 MiB) | 32,768 | 13,026 / 0 | `below_threshold` | 34,930,688 (33.31 MiB) | 3,887.07 / 1,952.50 | 0 / 0 |
| 50,000 | 266,665,984 (254.31 MiB) | 5,755,672 (5.49 MiB) | 32,768 | 65,102 / 0 | `below_threshold` | 101,269,504 (96.58 MiB) | 24,507.85 / 14,213.82 | 0 / 0 |
| 100,000 | 533,487,616 (508.77 MiB) | 5,607,352 (5.35 MiB) | 32,768 | 130,244 / 0 | `below_threshold` | 166,084,608 (158.39 MiB) | 50,721.61 / 31,513.43 | 0 / 0 |

## 4. 专项语料基线：长文档 / 大 PDF / 大导图

### 4.1 Rust `pks-core` (`--specialized`, 3 docs / 673 chunks)

- `long_doc_index_ms` (~500 KB Markdown): `28.64 ms`
- `large_pdf_index_ms` (200-page PDF 文本): `13.87 ms`
- `large_mindmap_index_ms` (2,000 节点导图): `21.05 ms`
- `cold_auto`: p50 `2.85 ms`, p95 `3.68 ms`
- `warm_auto`: p50 `2.59 ms`, p95 `3.62 ms`
- `db_bytes`: `4,718,592` (4.50 MiB), `wal_bytes_after_maint`: `5,079,992` (4.84 MiB), `peak_rss_bytes`: `35,667,968` (34.02 MiB), `cpu_user_ms`: `156.34`, `cpu_sys_ms`: `26.86`

### 4.2 Swift `LeafspanShared` (`DL15ScaleBaselineTests`, `-c release`)

| 用例 | 核心指标 | 内存 / CPU |
| --- | --- | --- |
| `large_pdf_200p_extract` | `ms=1.48`, `pages=200`, `chars=17582` | — |
| `backlinks_1k` | `cold_ms=114.39`, `warm_unchanged_ms=34.16`, `search_cold_ms=234.91`, `search_warm_p50_ms=166.09`, `search_warm_p95_ms=200.33` | `rss_bytes=69,074,944` (65.88 MiB) |
| `long_markdown_500kb_classify` | `ms=18.17`, `lines=12000`, `bytes=314049` | — |
| `large_mindmap_2000_nodes` | `project_ms=3.84`, `cached_add_child_ms=6.55`, `nodes=2001` | `rss_bytes=71,139,328` (67.84 MiB), `cpu_user_ms=31.86` |

### 4.3 Node `benchmark:metadata` (`20,000` docs, 6 warmup / 30 measured)

| 查询 | p50 (ms) | p95 (ms) | Hits |
| --- | ---: | ---: | ---: |
| `notes` | 2.52 | 4.79 | 20 |
| `预算` | 1.24 | 1.36 | 20 |
| `学习资料` | 1.25 | 1.38 | 20 |
| `notes-project-19999` | 2.70 | 2.78 | 1 |

## 5. 现有缓存与存储治理上限（已核实源码常量）

- `native/pks-core/src/embedded.rs`: `WAL_MAINTENANCE_BYTES = 16 MiB`, `COMPACTION_THRESHOLD_BYTES = 16 MiB`, `COMPACTION_HEADROOM_BYTES = 64 MiB`
- `native/pks-core/src/lib.rs`: `LIMIT 5000`, `SEMANTIC_CACHE_VECTOR_BUDGET_BYTES = 12 MiB`
- `integrations/leafspan-shared` / `docs/LEAFSPAN-NATIVE-PKS-ARCHITECTURE.md`:
  - iPad: `IPadPDFDocumentMemoryCache` (96 MiB), `IPadPageThumbMemoryCache` (32 MiB), `IPadEditorialMarkdownReader.preparedCache` (8 MiB)
  - macOS: `LocalAttachmentImageCache` (96 MiB)

## 6. 建议初始预算（待 DL-16 与 CI 持续门禁固化）

基于上述实测基线，建议以下初始防回归预算（留出 ~1.5x–2x 运行波动余量，**尚未作为强制 CI 门禁**）：

- **10k 规模**: `cold_index <= 3,500 ms`, `unchanged_reindex <= 1,000 ms`, `warm_auto_p95 <= 50 ms`, `peak_rss <= 64 MiB`
- **50k 规模**: `cold_index <= 20,000 ms`, `unchanged_reindex <= 5,000 ms`, `warm_auto_p95 <= 350 ms`, `peak_rss <= 160 MiB`
- **100k 规模**: `cold_index <= 45,000 ms`, `unchanged_reindex <= 10,000 ms`, `warm_auto_p95 <= 700 ms`, `peak_rss <= 256 MiB`
- **专项语料 (Swift release)**: 200p PDF 文本提取 `<= 20 ms`, 500 KB Markdown 分类 `<= 50 ms`, 2,000 节点导图投影/增量插入 `<= 25 ms`

## 7. 已知局限与边界

1. **合成语料 vs. 真实文档**: `bench_embedded` 与 `DL15ScaleBaselineTests` 使用确定性合成文本；真实 `PDFKit` 含高分辨率扫描图像或复杂矢量页面时的渲染耗时与内存占用需结合实机真文档进一步观测。
2. **WAL 阈值未在纯冷建库触发**: 单事务批量建库后 WAL 仅约 `4.0–5.8 MiB`（低于 `16 MiB`），因此 `checkpoint` 为 `below_threshold`；高频增删改引发的 WAL 膨胀与 freelist 回收行为将由 `DL-16` 多轮 churn soak 专项覆盖。
3. **100k `semantic` 模式线性扫描**: 100k 规模下 `cold_semantic_p95 = 1013.44 ms`、`warm_semantic_p95 = 943.19 ms`，受限于全量向量扫描与 `LIMIT 5000` 候选集，后续若将 `semantic` 模式作为大库默认高频路径需引入近似索引或分片预过滤。
4. **`getrusage` `io_in_blocks`/`io_out_blocks = 0`**: 在 macOS APFS 统一内存与页缓存下，短时基准进程未触发阻塞物理块计数上报，I/O 压力需在长时间 soak (`DL-16`) 或冷盘条件下补充测量。
