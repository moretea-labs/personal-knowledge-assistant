# DL-16 Churn Soak 与故障/并发压力测试报告

> 关联 Issue: [#47](https://github.com/moretea-labs/personal-knowledge-assistant/issues/47) (`P2 DL-16`)  
> 原则: 所有写入、损坏注入、低磁盘模拟、权限拒绝与取消压测均在隔离临时目录（`temp_dir()` / `FileManager.default.temporaryDirectory`）的合成数据集上执行，不触碰真实用户知识库。

## 1. 复现命令与测试覆盖

- **Rust `pks-core` 15 轮 500 文档 Churn Soak（Release）**:
  ```bash
  cargo run --manifest-path native/pks-core/Cargo.toml --release --example soak_embedded -- --rounds 15 --corpus 500 --json
  ```
- **Rust `pks-core` DL-16 专项测试（6/6 通过）**:
  ```bash
  cargo test --manifest-path native/pks-core/Cargo.toml --test dl16_churn_soak_and_faults
  ```
- **Swift `LeafspanShared` DL-16 专项测试（5/5 通过）**:
  ```bash
  swift test --package-path integrations/leafspan-shared --filter DL16SoakAndFaultTests
  ```

## 2. 固定语料多轮 Churn Soak 实测趋势（`corpus = 500`, `rounds = 15`）

每轮对固定 500 文档语料（400 主源 + 100 副源）执行：**10% 文档编辑、5% URI 重命名、5% 删后重加、每 3 轮整源移除与重加、每 5 轮 Shadow Rebuild 晋升、每 2 轮关闭重启、以及重复维护幂等性校验**。

| Round | 事件 | DB (Bytes) | FTS (Bytes) | WAL (Bytes) | Pages / Freelist | Active (Docs/Chunks/FTS) | Ghost Hits | Integrity | Peak RSS (MiB) |
| ---: | --- | ---: | ---: | ---: | ---: | :---: | ---: | :---: | ---: |
| 1 | 常规 churn | 3,317,760 | 671,744 | 0 | 810 / 15 | 500 / 500 / 500 | 0 | `true` | 10.48 |
| 2 | 重启 | 3,375,104 | 684,032 | 0 | 824 / 19 | 500 / 500 / 500 | 0 | `true` | 10.55 |
| 3 | 源移除重加 | 3,428,352 | 729,088 | 0 | 837 / 12 | 500 / 500 / 500 | 0 | `true` | 10.64 |
| 4 | 重启 + 幂等 | 3,514,368 | 712,704 | 0 | 858 / 26 | 500 / 500 / 500 | 0 | `true` | 10.69 |
| 5 | Shadow 重建 | 3,194,880 | 651,264 | 0 | 780 / 0 | 500 / 500 / 500 | 0 | `true` | 11.02 |
| 6 | 重启 + 源重加 | 3,317,760 | 704,512 | 0 | 810 / 7 | 500 / 500 / 500 | 0 | `true` | 11.02 |
| 8 | 重启 + 幂等 | 3,465,216 | 733,184 | 0 | 846 / 18 | 500 / 500 / 500 | 0 | `true` | 11.06 |
| 10 | 重启 + 重建 | 3,198,976 | 651,264 | 0 | 781 / 0 | 500 / 500 / 500 | 0 | `true` | 11.11 |
| 12 | 重启 + 源重加 | 3,391,488 | 724,992 | 0 | 828 / 11 | 500 / 500 / 500 | 0 | `true` | 11.11 |
| 14 | 重启 | 3,502,080 | 720,896 | 0 | 855 / 19 | 500 / 500 / 500 | 0 | `true` | 11.13 |
| 15 | 重建 + 源重加 | 3,198,976 | 651,264 | 0 | 781 / 0 | 500 / 500 / 500 | 0 | `true` | 11.11 |

- **有界增长判定 (`bounded_pass = true`)**:
  - 预热后 DB 体积最大倍率 `db_growth_ratio_post_warmup = 1.041x`（空闲页复用 + Shadow 重建回收后回归 `3,198,976` bytes，无线性无界增长）。
  - 预热后 Peak RSS 最大倍率 `rss_growth_ratio_post_warmup = 1.064x`（稳定在 `10.48–11.13 MiB`）。
  - 维护后 `wal_bytes = 0`。
- **不变量验证**:
  - **无幽灵搜索结果**: 所有轮次 `ghost_hits = 0`。
  - **源文件与批注侧车校验和不变**: `20` 个 `.md` 源文件与 `20` 个 `.leafspan-annotations.json` 侧车文件 SHA-256 全程 `all_checksums_invariant = true`。
  - **移除 source 后无残留派生正文**: 全源 `purge_embedded_source` 后 `documents / chunks / chunks_fts` 派生行数 `post_purge_derived_rows = 0`。
  - **重启与重复维护幂等**: 连续两次 `maintain_embedded_storage_with_options` 第二次稳定返回 `below_threshold`，`maintenance_idempotent = true`。

## 3. 故障注入与并发场景验证矩阵

| 场景 | 覆盖测试 | 实测行为 |
| --- | --- | --- |
| 长期 reader | `dl16_long_running_reader_defers_wal_then_reclaims` | WAL >= 16 MiB 时因长读事务返回 `deferred` 且读快照一致；reader 提交后返回 `truncated`、`wal_bytes_after = 0` |
| 低磁盘 | `dl16_low_disk_skips_compaction_safely` | `available_bytes = 4096` 时返回 `skipped_low_disk`，不破坏已有索引与完整性 |
| 数据库损坏 | `dl16_corrupt_database_quarantine_and_idempotent_recovery` | 覆盖头部字节后 `recover_corrupt_embedded_database` 隔离损坏文件并重建；二次调用幂等返回 `recovered = false` |
| 外部并发 | `dl16_external_concurrent_readers_and_writer_integrity` / `testDL16ExternalConcurrencyPreservesConflictCopyAndUntouchedChecksums` | Rust 3 读线程 + 1 写线程并发无损坏；Swift `LeafspanSafeFileWriter` 检测到外部修改后保留外部版本并写出冲突副本 |
| 升级回滚 | `dl16_upgrade_and_rollback_preserves_data_and_cleans_shadow` | Shadow 晋升 `gen 2` 后 `rollback_shadow_database` 恢复 `gen 1` 数据并清理残留 shadow 文件 |
| 取消 | `testDL16CancellationDuringSearchAndClassification` | `Task.cancel()` 后搜索与 Markdown 分类立即安全退出，无挂起 |
| 扫描失败 | `testDL16ScanFailurePermissionDeniedAndChecksumInvariance` | `chmod 000` 文件被计入 `skippedFiles = 1`，其余可读文档正常命中且源文件/批注 SHA-256 不变 |
| iCloud placeholder | `testDL16ICloudPlaceholderSafeHandlingAndNoGhostResults` | `.icloud` 占位文件不引发崩溃，也不产生幽灵搜索命中 |

## 4. 已知局限与边界

1. **合成环境边界**: `soak_embedded`、`dl16_churn_soak_and_faults` 与 `DL16SoakAndFaultTests` 均基于隔离临时目录与合成数据，不代表真实 macOS/iPadOS App 打包签名环境下的 File Provider / iCloud Drive 守护进程行为。
2. **宿主 `PKSService` 原生引擎测试**: `npm test` 中 `PKSService defaults to native search` 在无原生绑定构建的默认 TS 测试配置下按既有设计保持 `skipped`（1 skipped）。
