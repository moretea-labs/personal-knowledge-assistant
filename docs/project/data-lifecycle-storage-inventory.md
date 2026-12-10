# Data Lifecycle & Storage Inventory — DL-01

> **审计性质说明**：本文档是基于 `main` 分支代码（审计时间：2026-12-06）的**源码静态盘点**，记录各类存储的声明路径、schema、所有权和现有治理机制。
> 它不是已安装版本的真实存储盘点证明（行数、文件大小、page_count 等真实数字已在 GitHub Issue #47 的评论里单独记录）。
> 本文档的读者和实施约束：**不读出用户正文；不对用户真实知识库做任何写入或实验性清理。**

---

## 目录

1. [存储全景图](#1-存储全景图)
2. [Host PKS 服务（独立 Node.js 进程）](#2-host-pks-服务独立-nodejs-进程)
3. [macOS Leafspan App — Embedded Knowledge Base](#3-macos-leafspan-app--embedded-knowledge-base)
4. [macOS Leafspan App — 其他本地状态](#4-macos-leafspan-app--其他本地状态)
5. [iPad Leafspan App](#5-ipad-leafspan-app)
6. [跨平台共享存储（Source-of-truth 是用户文件系统）](#6-跨平台共享存储source-of-truth-是用户文件系统)
7. [无清理/保留期限机制的存储汇总（DL-05/07 目标）](#7-无清理保留期限机制的存储汇总dl-0507-目标)

---

## 1. 存储全景图

```
用户文件系统（Markdown / PDF / .leafnote / .mindnode）
     │  source-of-truth，永远不由 PKS 自动修改
     │
     ├── Host PKS Service（macOS 后台 Node.js 进程，可选）
     │      ~/.pks/knowledge.db          ← 主索引库（SQLite WAL）
     │      ~/.pks/config.json           ← 服务配置
     │      ~/.pks/forge.sock            ← Forge IPC socket（Unix domain）
     │      ~/Documents/Personal Knowledge/  ← managedStore（AI 写入区）
     │
     ├── macOS Leafspan App（Sandbox App）
     │      ~/Library/Application Support/Leafspan/PKS/knowledge.db
     │                                   ← embedded 知识库（SQLite WAL）
     │      ~/Library/Application Support/<BundleID>/Drafts/
     │                                   ← 匿名草稿（.md + .json sidecar）
     │      <workspace-root>/.leafspan/pdf-annotations.json
     │                                   ← PDF 批注 sidecar（workspace 级）
     │      UserDefaults（NSUserDefaults，标准域）
     │
     └── iPad Leafspan App（Sandbox App）
            ~/Library/Caches/LeafspanThumbnails/  ← 缩略图磁盘缓存（.jpg）
            UserDefaults（标准域）        ← workspace bookmark + 近期文档 + session context
```

---

## 2. Host PKS 服务（独立 Node.js 进程）

### 2-A. 主索引数据库

| 属性 | 详情 |
|------|------|
| **路径** | `~/.pks/knowledge.db`（默认；可通过 `PKS_DATA_DIR` 环境变量或 `config.json` 的 `dataDir` 字段覆盖） |
| **伴生文件** | `knowledge.db-wal`、`knowledge.db-shm`——由 SQLite WAL 模式自动管理 |
| **格式** | SQLite 3，`PRAGMA journal_mode=WAL; synchronous=NORMAL; foreign_keys=ON; temp_store=MEMORY` |
| **Owner** | Host TypeScript 服务（`src/db/database.ts` migrate；`src/core/indexer.ts` 写入；`src/core/writer.ts` 写入；`native/pks-core/src/lib.rs` 只读） |
| **可重建** | **是**（全量重索引可从 `sourceRoots` 重建所有衍生表）；`mutations` 和 `corrections` 不可自动重建 |

#### Schema 表清单

| 表名 | 内容概述 | 关键字段 |
|------|---------|---------|
| `sources` | 索引来源注册表 | `id, type, name, root_uri, enabled, config_json` |
| `documents` | 每个文档的元数据和索引状态 | `id, source_id, uri, title, content_hash, size, document_type, tags_json, index_status, last_indexed_at, deleted_at` |
| `chunks` | 正文分块 + embedding 向量 | `id, document_id, ordinal, text, start_offset, end_offset, page, heading_path, embedding_json, embedding_provider, embedding_dim, content_hash`；FK → `documents(id) ON DELETE CASCADE` |
| `chunks_fts` | 全文索引虚拟表（FTS5） | `chunk_id UNINDEXED, document_id UNINDEXED, title, text`；tokenize=`unicode61 remove_diacritics 2`；**无外键，必须手动 DELETE** |
| `entities` | 命名实体 | `id, type, name, normalized_name` |
| `document_entities` | 文档-实体关联 | `document_id, entity_id, relation, confidence` |
| `structured_records` | 领域结构化记录（书影音等） | `id, domain, record_type, entity_key, data_json, source_document_id, authority` |
| `medical_observations` | 健康/检验数据 | `id, observation_type, value, unit, observed_at, source_document_id, verified`；FK → `documents(id) ON DELETE CASCADE` |
| `memory_profiles` | 领域记忆快照（衍生缓存） | `domain, profile_json, evidence_json, generated_at` |
| `mutations` | 托管笔记写操作审计日志 | `id, actor, action, source, uri, before_json, after_json, timestamp, undone_at` |
| `corrections` | 用户手动校正（健康数据、search alias） | `id, target_id, field, old_value, new_value, reason, created_at` |
| `sync_state` | 每个来源的上次扫描时间和错误 | `source_id, cursor, last_scan_at, last_error, stats_json` |
| `collections` / `document_collections` | 命名文档集合 | — |

#### 派生数据清理现状

| 派生表 | 清理时机（已实现） | 有定期/容量触发清理？ |
|--------|------------------|-------------------|
| `chunks` + `chunks_fts` | 重新索引（`indexFile`/`indexDeferredFile`/`indexMetadataOnlyFile`/`indexVirtualDocument`）时先 DELETE 旧行再写入新行；软删除时（`syncRoot`/`syncNotionSnapshot` 中 `!seen.has(r.uri)` 的文档，commit `4743b7a`）同步 DELETE | **无** |
| `medical_observations` | 重索引同一文档时 DELETE `verified=0` 的行；用户 `undo` 创建操作时全量 DELETE | **无** |
| `structured_records` | 重索引时 DELETE `authority != 'user_correction'` 的行 | **无** |
| `document_entities` | 重索引时全量 DELETE | **无** |
| `memory_profiles` | `KnowledgeWriter` 的每次写/撤销操作后 `DELETE FROM memory_profiles`（全清），下次查询时重建 | **无** |
| `mutations` | **从未清理**——只有 `undone_at` 软标记，行永不删除 | **无** |
| `corrections` | **从未清理** | **无** |
| `sync_state` | 仅 UPSERT，行不删除 | **无** |
| 软删除文档行（`deleted_at IS NOT NULL`） | **从未物理删除**——`documents` 表里软删除行永久保留 | **无** |

### 2-B. 配置文件

| 属性 | 详情 |
|------|------|
| **路径** | `~/.pks/config.json`（默认；`PKS_CONFIG` 环境变量可指定其他路径） |
| **内容** | `PKSConfig`：`dataDir, managedStore, port, host, sourceRoots, notion, semantic, forge` |
| **Owner** | 用户手动编辑；`src/config.ts` 的 `initConfig()` 创建初始默认值 |
| **可重建** | 是（丢失后 `initConfig()` 重建默认值，sourceRoots 配置需手动补填） |
| **清理机制** | 无 |

### 2-C. Forge Unix Socket

| 属性 | 详情 |
|------|------|
| **路径** | `~/.pks/forge.sock`（默认；`config.json` 的 `forge.socketPath` 可覆盖） |
| **内容** | Unix domain socket，进程退出时自动消失；不持久化 |
| **Owner** | Host 服务进程（`src/forge/` 模块） |
| **可重建** | 是，服务重启即重建 |
| **清理机制** | 进程退出自动消失；无额外清理 |

### 2-D. Managed Store（AI 写入区）

| 属性 | 详情 |
|------|------|
| **路径** | `~/Documents/Personal Knowledge/`（默认；`config.json` 的 `managedStore` 可覆盖） |
| **内容** | 由 Forge AI 通过 `KnowledgeWriter` 创建/更新的 Markdown 笔记（`.md`）；这些文件同时也是用户的 source-of-truth |
| **Owner** | `src/core/writer.ts`（创建、更新、undo）；用户文件系统 |
| **可重建** | 文件本身是 source-of-truth，不需重建；`mutations` 表里的 `before_json` 保存了历次修改前的文本内容（undo 依赖它） |
| **清理机制** | 无——`KnowledgeWriter.undo(create)` 可删除指定笔记，但无批量清理/过期机制 |

### 2-E. Notion 元数据快照文件

| 属性 | 详情 |
|------|------|
| **路径** | 由 `config.json` 的 `notion.snapshotPath` 指定（例如 `~/.pks/notion-metadata.json`），无内置默认路径 |
| **内容** | Notion workspace 元数据快照（JSON）：页面 ID、标题、last_edited_time、parent、URL |
| **Owner** | 外部工具写入（Leafspan macOS App 的 Notion 集成或用户脚本）；`src/core/indexer.ts` 的 `syncNotionSnapshot()` 只读 |
| **可重建** | 是，重新拉取 Notion API 即可 |
| **清理机制** | 无——旧快照文件永不自动删除 |

---

## 3. macOS Leafspan App — Embedded Knowledge Base

macOS App 内嵌了完全独立于 Host 服务的 Rust 知识库引擎（`native/pks-core`），通过 C FFI 调用。每个用户在 App 里手动添加的"资料库"（Library Source）都对应该数据库里的一个 `source`，所有数据共享同一个数据库文件。

### 3-A. Embedded knowledge.db

| 属性 | 详情 |
|------|------|
| **路径** | `~/Library/Application Support/Leafspan/PKS/knowledge.db`（由 `EmbeddedPKSCore.defaultDatabaseURL()` 返回：`FileManager.applicationSupportDirectory` / `Leafspan/PKS/knowledge.db`） |
| **伴生文件** | `knowledge.db-wal`、`knowledge.db-shm`（SQLite WAL） |
| **格式** | SQLite 3，`PRAGMA journal_mode=WAL; synchronous=NORMAL; foreign_keys=ON; temp_store=MEMORY`；由 Rust `embedded.rs` 的 `migrate()` 初始化 |
| **Owner** | macOS App 通过 C FFI 调用 Rust `pks_open_embedded` / `pks_index_document_json` / `pks_finalize_source_json` / `pks_search_json`；Swift 层：`EmbeddedPKSCore`（actor）、`EmbeddedPKSLibraryIndexer` |
| **可重建** | **是**——通过 `EmbeddedPKSLibraryIndexer.refresh()` 重新扫描各资料库目录完全重建；`corrections` 表不可自动重建（该表在 embedded schema 中存在但目前无写入路径） |

#### Embedded Schema 表清单（`native/pks-core/src/embedded.rs` `migrate()`）

| 表名 | 内容 | 与 host schema 的差异 |
|------|------|--------------------|
| `sources` | 资料库来源注册表 | 字段一致 |
| `documents` | 文档元数据和索引状态 | 字段一致 |
| `chunks` | 正文分块 + embedding（固定 256 维 hash-ngram） | 字段一致；向量由 Rust 内置 hash 生成，不调用远程 API |
| `chunks_fts` | 全文索引（FTS5） | tokenize=`unicode61`（不含 `remove_diacritics 2`，与 host 略有差异） |
| `corrections` | 用户校正记录 | 字段一致；当前无写入路径 |
| `medical_observations` | 健康观测值 | 字段一致；当前无写入路径（embedded 侧无领域提取） |
| `structured_records` | 领域结构化记录 | 字段一致；当前无写入路径 |
| `sync_state` | 每个来源的同步状态 | 字段一致 |

> **注**：embedded schema 比 host schema 少 `entities`、`document_entities`、`memory_profiles`、`mutations`、`collections`、`document_collections` 表，这些功能仅由 host 服务提供。

#### 派生数据清理现状（Embedded）

| 派生表 | 清理时机（已实现） | 有定期/容量触发清理？ |
|--------|------------------|-------------------|
| `chunks` + `chunks_fts` | `index_embedded_document`（重索引同一 URI）时先 DELETE 旧行；`finalize_embedded_source`（移除资料库，commit `4c49bbf`）时对本次新产生的删除同步 DELETE | **无** |
| 软删除文档行（`deleted_at IS NOT NULL`） | **从未物理删除** | **无** |
| 历史残留 chunks（pre-`4c49bbf` 软删除留下的孤儿行） | **未清理**——需要单独迁移，Issue #47 DL-03 有记录 | **无** |

---

## 4. macOS Leafspan App — 其他本地状态

### 4-A. 匿名草稿（Anonymous Draft Store）

| 属性 | 详情 |
|------|------|
| **路径** | `~/Library/Application Support/<BundleID>/Drafts/<UUID>.md`（正文）；`<UUID>.json`（显示名 sidecar） |
| **BundleID** | `Bundle.main.bundleIdentifier ?? "Leafspan"` |
| **内容** | 用户在未命名状态下编写、尚未保存为 workspace 文件的 Markdown 草稿 |
| **Owner** | macOS App，`AnonymousDraftStore`（`integrations/pks-notes-macos/Sources/PKSNotes/AnonymousDraftStore.swift`） |
| **可重建** | 否——草稿本身是 source-of-truth |
| **清理机制** | 用户明确丢弃时（`remove(_:)`）删除文件；`save()` 在内容为空时自动调用 `remove()`；**无过期/容量触发的自动清理** |
| **权限** | 文件权限 0o600（仅当前用户可读） |

### 4-B. PDF 批注 Sidecar

| 属性 | 详情 |
|------|------|
| **路径** | `<workspace-root>/.leafspan/pdf-annotations.json`（每个 workspace 各有一份） |
| **内容** | `StorageEnvelope { version: Int, annotations: [pdfRelativePath: [PDFStudyAnnotation]] }`；每条 annotation 含 `id, pdfKey, page, quote, note, color, anchorFragment, createdAt` |
| **Owner** | macOS App，`PDFAnnotationStore`（`integrations/pks-notes-macos/Sources/PKSNotes/PDFAnnotationStore.swift`）；文件存在于用户 workspace 目录内，属于用户文件系统 |
| **可重建** | 否——批注是用户创作内容，无法从 PDF 自动重建 |
| **清理机制** | 随 PDF 文件移动/重命名/删除时自动迁移/剔除对应条目（`removePath`/`replacePath`）；**无过期/容量触发的自动清理**；文件随 workspace 目录一起被用户管理 |

### 4-C. UserDefaults（macOS App）

以下是源码中找到的全部 UserDefaults key，均在 `UserDefaults.standard` 标准域：

| Key | 类型 | 内容 | Owner | 清理机制 |
|-----|------|------|-------|---------|
| `PKSNotesWorkspaceBookmark` | `Data` | 当前打开 workspace 的 security-scoped bookmark | `NotesModel` | 切换 workspace 时覆盖写；打开失败时 `removeObject` |
| `PKSNotesWorkspace` | `String` | 当前 workspace 路径（遗留兼容字段） | `NotesModel` | 随 bookmark 一起维护 |
| `PKSNotesLastOpenedMarkdown` | `String` | 最近打开的 Markdown 文件路径 | `NotesModel` | 文件删除/移动时自动更新或 `removeObject` |
| `LeafspanRegisteredVaultsV1` | `Data`（PropertyList encoded `[RegisteredVault]`） | 已注册的所有 workspace 列表（bookmark + lastOpenedAt） | `VaultRegistry` | 用户在 UI 中"移除工作区"时调用 `remove(path:)` |
| `LeafspanEmbeddedPKSLibrarySourcesV1` | `Data`（PropertyList encoded `[EmbeddedPKSLibrarySource]`） | 已添加的 embedded 资料库列表（security-scoped bookmark + lastKnownPath） | `EmbeddedPKSLibrarySourceRegistry` | 用户移除资料库时调用 `remove(id:)`；无过期机制 |
| `LeafspanActiveAnonymousDraftID` | `String`（UUID） | 当前激活的匿名草稿 ID | `NotesModel` | 草稿保存/丢弃时更新 |
| `LeafspanAnonymousDraftFolders` | `Dictionary<String, String>` | 各草稿 ID → 相对保存路径 | `NotesModel` | 随 workspace 路径变更自动迁移；无过期清理 |
| `LeafspanAnonymousDraftWorkspaces` | `Dictionary<String, String>` | 各草稿 ID → workspace 绝对路径 | `NotesModel` | 同上 |
| `PKSNotesAppearance` | `String` | 外观设置（system/light/dark） | `AppPreferences` | 用户修改时覆盖 |
| `PKSNotesLanguage` | `String` | 语言设置（system/zh-Hans/en） | `AppPreferences` | 用户修改时覆盖 |

---

## 5. iPad Leafspan App

iPad App 没有内嵌 Rust PKS Core，也不运行独立 Host 服务。它是一个纯粹的 Markdown/PDF/手写笔记阅览和编辑器，workspace 搜索完全在内存中完成（`LeafspanWorkspaceSearch`，基于文件名 + 拼音索引），没有 SQLite 数据库。

### 5-A. 缩略图与摘要缓存

| 属性 | 详情 |
|------|------|
| **路径** | `~/Library/Caches/LeafspanThumbnails/`（`FileManager.cachesDirectory` / `LeafspanThumbnails`） |
| **内容** | PDF 首页、`.leafnote` 手写包、图片文件的 JPEG 缩略图（约 240×290 px，压缩率 0.78），文件名格式：`{fnv1a_hex(path)}_{mtime_unix}.jpg` |
| **Owner** | iPad App，`IPadShelfThumbnailCache`（`integrations/pks-notes-ipad/Sources/IPadShelfThumbnailCache.swift`） |
| **可重建** | **是**——完全从源文件重新渲染 |
| **清理机制** | 文件移动/删除时 `invalidate(url:)` 删除对应前缀文件；**磁盘文件超过 450 个时触发 LRU 裁剪（保留最近 300 个）**；内存缩略图缓存上限 `countLimit = 180` / `totalCostLimit = 40 MB`，摘要缓存上限 `countLimit = 300`；监听 `UIApplication.didReceiveMemoryWarningNotification` 自动释放内存缓存（`eb663ec`） |

### 5-B. 临时导出文件（Temporary Directory）

| 属性 | 详情 |
|------|------|
| **路径** | `FileManager.default.temporaryDirectory`（iPad App 沙盒 `tmp/`） |
| **内容** | 图表/公式/手写笔记分享与导出时生成的临时文件（`RichBlockViews.swift`、`IPadHandwrittenNoteView.swift`） |
| **Owner** | iPad App 视图导出路径 |
| **可重建** | **是**——一次性分享/导出产物，不承载持久化状态 |
| **清理机制** | iOS 沙盒 `tmp/` 由系统在低存储或重启时自动回收；仅存放瞬时导出副本 |

### 5-C. UserDefaults（iPad App，2026-12-10 源码快照核验）

| Key | 类型 | 内容 | Owner | 清理机制 |
|-----|------|------|-------|---------|
| `leafspan.ipad.workspace.bookmark` | `Data` | 当前 workspace 的 security-scoped bookmark | `IPadWorkspaceBookmarkStore`（`IPadWorkspaceCoordinator.swift:1135`） | 切换 workspace 时覆盖；bookmark 失效时自动 `removeObject` |
| `leafspan.ipad.recentDocuments` | `[String]`（文件绝对路径数组） | 最近打开的文档路径（上限 16 条） | `IPadWorkspaceCoordinator` | 文件移动/删除时自动迁移/剔除 |
| `leafspan.ipad.session-context.<base64(workspacePath)>` | `Data`（JSON encoded `PersistedWorkspaceContext`） | 每个 workspace 的 Primary/Companion 文档和 session 状态（presentation mode、PDF 页码） | `IPadWorkspaceFoundationState` | workspace 切换时重建；文件移动/删除时自动迁移；旧遗弃 workspace 的 key 仍需跨 workspace 清理（P1） |
| `leafspan.ipad.study-note.<pdfAbsolutePath>` | `String`（note 绝对路径） | PDF 文件与学习笔记的关联 | `IPadWorkspaceCoordinator` / `LeafspanDocumentDetail` | 文件移动/删除时自动迁移，且已在 `9b77c4c` 补齐当前 workspace 内已删除 PDF 对应 stale key 的自动清理 |
| `leafspan.ipad.favorites.<standardizedRootPath>` | `[String]`（排序后的 workspace 相对 locator 数组） | 收藏夹中的 workspace 相对路径集合 | `IPadWorkspaceCoordinator`（`IPadWorkspaceCoordinator.swift:887`） | 文件移动/删除时自动迁移/剔除 |
| `leafspan.ipad.paperTemplate.<standardizedNotePath>` | `String` | 单篇 `.leafnote` 手写笔记的纸张模板偏好 | `IPadHandwrittenNoteView`（`IPadHandwrittenNoteView.swift:123`） | 覆盖写入；旧已删除笔记的偏好 key 体积极小（几十字节），后续可随笔记删除联动清理 |

---

## 6. 跨平台共享存储（Source-of-truth 是用户文件系统）

以下文件/目录存在于用户 workspace 内，不属于任何 App 私有存储，各平台都可读写：

| 路径模式 | 内容 | 创建方 | 读取方 |
|---------|------|--------|--------|
| `<workspace>/**/*.md` | Markdown 笔记 | 用户、`KnowledgeWriter`（host）、macOS/iPad App | 所有平台 |
| `<workspace>/**/*.pdf` | PDF 文件 | 用户 | 所有平台（host 建索引，App 渲染） |
| `<workspace>/**/*.leafnote/` | 手写笔记包（目录）：`manifest.json` + `layers/` + `previews/` | macOS/iPad App，`LeafspanInkPackageStore` | macOS/iPad App（通过 `LeafspanInkPackageStore`） |
| `<workspace>/**/*.mindnode` | MindNode 格式导入文件（只读引用） | 外部 MindNode App | macOS App（导入时读取） |
| `<workspace>/**/*.xmind` | XMind 格式导入文件 | 外部 XMind App | macOS App（导入时读取） |
| `<workspace>/.leafspan/pdf-annotations.json` | PDF 批注 sidecar | macOS App，`PDFAnnotationStore` | macOS App（当前版本） |

---

## 7. 无清理/保留期限机制的存储汇总（DL-05/07 目标）

以下存储在当前代码中**完全没有**定期清理、容量上限或保留期限机制，是后续 DL-05（容量预算和清理触发）和 DL-07（历史残留数据回收）的具体目标：

| 存储 | 路径/位置 | 问题描述 |
|------|----------|---------|
| `documents` 表软删除行 | Host `~/.pks/knowledge.db` + Embedded `~/Library/.../knowledge.db` | 软删除文档行（`deleted_at IS NOT NULL`）永不物理删除；随时间积累 |
| `mutations` 表 | Host `~/.pks/knowledge.db` | 写操作审计日志只增不减；`before_json`/`after_json` 存储了每次修改前后的完整文本 |
| `corrections` 表 | Host `~/.pks/knowledge.db` | 用户校正记录只增不减；search alias 的历史版本也全部保留 |
| `sync_state` 表 | Host `~/.pks/knowledge.db` + Embedded | 已移除 source 的 sync_state 行不删除 |
| Embedded 历史残留 chunks（pre-`4c49bbf`） | Embedded `knowledge.db` | 修复 DL-03 前已软删除文档的孤儿 chunks/chunks_fts 行，需单独迁移处理 |
| Host 历史残留 chunks（pre-`4743b7a`） | Host `~/.pks/knowledge.db` | 同上 |
| 匿名草稿 | macOS App `~/Library/.../Drafts/` | 无过期/容量上限；用户放弃的草稿可无限积累 |
| iPad session-context UserDefaults keys | iPad App UserDefaults | 旧 workspace（已不再使用）的 session context key 永不清理 |
| iPad study-note UserDefaults keys | iPad App UserDefaults | 已删除 PDF 的 study-note key 永不清理 |
| Notion 元数据快照文件 | 用户指定路径 | 旧快照文件不自动删除 |

---

## 附录：数据所有权速查

| 存储 | Owner（创建/更新/清理责任方） | Authority（真实数据来源） | 重建来源 |
|------|------------------------------|--------------------------|---------|
| Host `knowledge.db` | Host TS 服务 | 衍生（来自用户文件） | 用户文件 + Notion API |
| Embedded `knowledge.db` | macOS App Rust FFI 层 | 衍生（来自 Library Sources） | Library Source 目录 |
| `mutations` 表 | `KnowledgeWriter` | **原始**（唯一 undo 依据） | 不可重建 |
| `corrections` 表 | `PKSService.correctObservation` / `setSearchAliases` | **原始**（用户明确输入） | 不可重建 |
| PDF 批注 sidecar | `PDFAnnotationStore`（macOS） | **原始**（用户批注） | 不可重建 |
| 匿名草稿 | `AnonymousDraftStore`（macOS） | **原始**（未保存的用户内容） | 不可重建 |
| 缩略图缓存 | `IPadShelfThumbnailCache`（iPad） | 衍生（来自用户文件） | 源文件 |
| `memory_profiles` | `MemoryBuilder` | 衍生（来自 observations/records） | 重新 `memory.build()` |
| `chunks_fts` | Indexer / Rust FFI | 衍生（来自 chunks.text） | 重索引 |
| UserDefaults（workspace bookmarks） | macOS/iPad App UI 层 | **原始**（macOS security scope 授权凭据） | 需用户重新选择文件夹 |
