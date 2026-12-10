# Data Lifecycle & Classification — DL-02

> **文档性质**：本文档是 Issue #47 "[P0] Leafspan Data Lifecycle & Runtime Reliability" DL-02 的交付物。
> 基于 [`data-lifecycle-storage-inventory.md`](./data-lifecycle-storage-inventory.md)（DL-01，commit `8d18ef3`）的盘点结果，
> 对所有已识别的存储实体进行数据分类治理，建立 purge/rebuild/migration 的操作边界。
> 不引用真实用户数据。

---

## 目录

1. [分类体系与治理总则](#1-分类体系与治理总则)
2. [Class A：Canonical 原始文件](#2-class-a-canonical-原始文件)
3. [Class B：不可重建的用户数据](#3-class-b-不可重建的用户数据)
4. [Class C：可重建的派生数据](#4-class-c-可重建的派生数据)
5. [Class D：临时缓存](#5-class-d-临时缓存)
6. [Class E：历史及诊断数据（含边界说明）](#6-class-e-历史及诊断数据含边界说明)
7. ["不可访问 ≠ 删除"规则：现有代码的实现分析](#7-不可访问--删除规则现有代码的实现分析)
8. [跨分类边界案例](#8-跨分类边界案例)
9. [分类汇总速查表](#9-分类汇总速查表)

---

## 1. 分类体系与治理总则

### 分类框架

| 分类 | 标识 | 核心判定标准 |
|------|------|------------|
| Canonical 原始文件 | **Class A** | 用户业务数据的 source-of-truth；任何自动化流程不得删除或覆盖 |
| 不可重建的用户数据 | **Class B** | 用户明确创建、不能从 Class A 自动重生成的数据（批注、校正、草稿等） |
| 可重建的派生数据 | **Class C** | 完全由 Class A 或 Class B 推导而来，索引全量重建即可还原；允许安全清理和重建 |
| 临时缓存 | **Class D** | 纯粹的性能加速层；丢失不影响数据完整性，允许按容量/时间无条件清理 |
| 历史及诊断数据 | **Class E** | 操作审计日志和撤销历史；有限期保留；见第 6 节的边界说明 |

### **治理总则（供 DL-05/DL-07 直接引用）**

> **GR-01（操作前置检查）**：所有 purge、rebuild、migration 操作，执行前必须先确认目标数据归属 Class C（可重建派生数据）或 Class D（临时缓存）。任何归属 Class A（Canonical 原始文件）或 Class B（不可重建用户数据）的存储，禁止被任何自动化批量清理流程触达，无论触发原因是容量阈值、时间过期还是重建需求。
>
> **GR-02（不可访问 ≠ 删除）**：文件暂时不可访问（cloud placeholder、权限失效、扫描中断、iCloud 未下载）不构成删除依据。系统在无法完成完整扫描时，必须保留现有索引状态不变（见第 7 节）。
>
> **GR-03（软删除行的派生数据清理）**：对 `documents` 表中被软删除（`deleted_at IS NOT NULL`）的记录，其对应的 `chunks`、`chunks_fts` 派生数据（Class C）可以安全清理；但软删除的 `documents` 行本身归入 Class E，不在 Class C 范围内——清理前需通过 DL-07 的保留策略评审。
>
> **GR-04（Class E 的 undo 边界）**：删除 `mutations` 表中的历史记录，会不可逆地废除该记录所承载的 undo 能力。在任何 Class E 保留策略生效前，必须明确 undo 语义边界（见第 6 节）。

---

## 2. Class A：Canonical 原始文件

**定义**：用户 workspace 里的原始文件，是整个系统的 source-of-truth。系统所有索引、派生数据都从这里读取，任何自动化流程不得修改或删除。

| 存储实体 | 路径/位置 | 说明 |
|---------|----------|------|
| Markdown 笔记 | `<workspace>/**/*.md` | 包括 `KnowledgeWriter` 创建的 managed notes；写入只通过 `writer.ts` 的原子操作进行，外部路径无写权限 |
| PDF 文件 | `<workspace>/**/*.pdf` | 只读；系统从不写入 |
| 手写笔记包 | `<workspace>/**/*.leafnote/` | `manifest.json` + `layers/` + `previews/`；由 macOS/iPad App 写入，是用户的笔记 source-of-truth |
| 其他文档文件 | `<workspace>/**/*.txt`、图片等 | 只读扫描 |
| MindNode / XMind 文件 | `<workspace>/**/*.mindnode`、`*.xmind` | 外部 App 创建，系统只读 |
| `~/.pks/config.json` | Host 服务配置 | 路径和来源配置；丢失可重建（`initConfig()` 重建默认值），但内容是用户意图的声明，改动前需确认 |

**Class A 的绝对保护规则**：
- `KnowledgeWriter` 的 `undo(create)` 操作会物理删除文件，这是**用户主动发起的撤销**，不是自动化清理；受 `mutations` 表里最新 mutation 的一致性检查保护（`latest.id !== mutationId` 时拒绝）。
- Forge AI 写入（`create`/`update`）通过 `checkedManagedPath` 保证不能逃出 `managedStore` 范围。
- 系统的索引扫描是只读的（`readFile` + `sha256File`），不写入 workspace。

---

## 3. Class B：不可重建的用户数据

**定义**：用户明确输入或创建、无法从 Class A 自动重生成的数据。这类数据丢失后，重索引无法还原。

### 3-A. `corrections` 表（Host `knowledge.db`）

| 属性 | 详情 |
|------|------|
| **内容** | 两类：① 用户手动校正的健康观测值（`field='medical_observation'`，含 `before/after` 值和 `verified=1` 标记）；② 用户为文件设置的 search alias（`field='search_aliases'`，含 alias 字符串数组） |
| **不可重建原因** | 这是用户的显式输入（"这个值应该是 112，不是 172"、"这个文件别名叫韦氏小绿书"），没有任何来源文件可以反推出这些内容 |
| **当前保护** | 重索引时 `medical_observations` 只删除 `verified=0` 的行，`verified=1` 的行受保护；`structured_records` 只删除 `authority != 'user_correction'` 的行；alias 存在 `corrections` 表，索引不触碰 |
| **风险** | 整个 `corrections` 表从未清理；历史 alias 更新会堆积旧版本（alias 更新是 INSERT 新行，不 UPDATE），但 `setSearchAliases` 读取时只取最新的 `rowid DESC LIMIT 1`，历史行对功能无影响，仅占用空间 |

### 3-B. PDF 批注 Sidecar（macOS App）

| 属性 | 详情 |
|------|------|
| **位置** | `<workspace-root>/.leafspan/pdf-annotations.json` |
| **内容** | 用户在 PDF 上添加的高亮、引注、标注颜色、个人笔记（`note` 字段） |
| **不可重建原因** | 是用户的阅读批注，无法从 PDF 文件内容推导 |
| **特殊地位** | 存放在 workspace 目录内（`.leafspan/` 子目录），随 workspace 一起被用户的备份/同步工具覆盖；既是 Class B，也是用户文件系统的一部分（相当于"隶属于 workspace 的用户数据"） |

### 3-C. 匿名草稿（macOS App）

| 属性 | 详情 |
|------|------|
| **位置** | `~/Library/Application Support/<BundleID>/Drafts/<UUID>.md` |
| **内容** | 用户正在编写、尚未保存为 workspace 文件的 Markdown 内容 |
| **不可重建原因** | 用户未保存的写作内容，只存在于这里；一旦删除即永久丢失 |
| **清理边界** | 只有用户明确"丢弃草稿"或内容为空时才允许删除；**任何容量触发的自动清理必须完全排除此目录** |

### 3-D. UserDefaults — Workspace Security-Scoped Bookmarks（macOS + iPad）

| 属性 | 详情 |
|------|------|
| **内容** | `PKSNotesWorkspaceBookmark`（macOS）、iPad 对应 key：持有 macOS 授予的 security-scoped resource access |
| **不可重建原因** | 丢失后需用户在 UI 中重新选择文件夹（`NSOpenPanel`）才能恢复访问权限；无法自动重建 |
| **注意** | 这是"权限凭据"类数据，不是业务内容；但在 macOS Sandbox 体系下，它是访问用户文件系统的唯一凭证，丢失等同于"App 失去对该 workspace 的访问能力" |

### 3-E. `LeafspanRegisteredVaultsV1` / `LeafspanEmbeddedPKSLibrarySourcesV1`（macOS UserDefaults）

| 属性 | 详情 |
|------|------|
| **内容** | 用户手动添加的 workspace 列表和 embedded Library Sources 列表，各含 security-scoped bookmark |
| **不可重建原因** | 同 3-D；丢失后需用户逐一重新授权 |

---
## 4. Class C：可重建的派生数据

**定义**：完全由 Class A 或 Class B 推导而来，全量重索引可还原的数据。丢失不代表用户业务数据丢失，允许安全清理和重建。

### 4-A. `chunks` 表（Host + Embedded）

存储文档正文分块：`text`、偏移量、`page`、`heading_path`、`embedding_json`（向量）、`content_hash`。重建方式：对所有 `index_status='indexed'` 文档重新执行 `indexFile()`（host）或 `index_embedded_document()`（embedded），分块逻辑是确定性的。Host 侧使用 `remote` provider 时，重建会调用外部 embedding API，结果语义等价但数值可能因模型更新略有偏差；`hash-ngram` provider（默认及 embedded 侧）是确定性算法，重建结果完全一致。

### 4-B. `chunks_fts` 虚拟表（Host + Embedded）

FTS5 全文索引，字段 `chunk_id`、`document_id`、`title`、`text`。随 `chunks` 重建时同步写入。**无外键约束**，不会通过 CASCADE 自动清理——这是 DL-03 修复（commits `4743b7a`、`4c49bbf`）的核心。

### 4-C. `entities` 和 `document_entities` 表（Host）

命名实体及文档-实体关联，由 `extractEntities(parsed.text)` 确定性提取。重索引文档时先 `DELETE FROM document_entities WHERE document_id=?` 再重新 INSERT；`entities` 表通过 `ON CONFLICT DO UPDATE` 去重。

### 4-D. `structured_records` 表中 `authority != 'user_correction'` 的行（Host）

由 `extractDomains()` 自动提取的领域结构化记录（书影音评分等）。重索引时全量替换。`authority='user_correction'` 的行归入 Class B。

### 4-E. `medical_observations` 表中 `verified=0` 的行（Host）

由 `extractDomains()` 自动从健康文档提取的检验数值。重索引时删除并重建。`verified=1` 的行是用户校正结果，归入 Class B（见 3-A）。

### 4-F. `memory_profiles` 表（Host）

领域记忆快照（health、books、movies），由 `MemoryBuilder.build(domain)` 从 `medical_observations`/`structured_records` 聚合生成。`KnowledgeWriter` 每次写/撤销后 `DELETE FROM memory_profiles`（全清），下次查询自动重建。这是派生缓存，不是原始数据。

### 4-G. `documents` 表中活跃行的派生字段

`documents` 表本身横跨分类，各字段分类不同：

| 字段子集 | 分类 | 说明 |
|---------|------|------|
| `content_hash`、`size`、`document_type`、`tags_json`、`index_status`、`last_indexed_at`、`metadata_json` | Class C | 从源文件扫描派生，重索引即可还原 |
| `uri`、`title`、`source_id`、`created_at`、`modified_at` | Class C | 文件系统元数据的镜像，源文件存在即可还原 |
| `deleted_at`（软删除标记） | Class E | 见第 6 节 |

### 4-H. `sources` 和 `sync_state` 表（Host + Embedded）

`sources` 是来源注册表，内容可从 `config.json`（host）或 `LeafspanEmbeddedPKSLibrarySourcesV1`（embedded）重建；`sync_state` 是扫描状态记录，丢失后下次全量扫描即可重建。两者均归 Class C。

---
## 5. Class D：临时缓存

**定义**：纯粹的性能加速层。丢失不影响数据完整性，允许按容量/时间无条件清理，无需通知用户或备份。

### 5-A. iPad 缩略图磁盘缓存

| 属性 | 详情 |
|------|------|
| **位置** | `~/Library/Caches/LeafspanThumbnails/` |
| **内容** | PDF 首页、`.leafnote` 手写包、图片的 JPEG 缩略图（约 240×290 px），文件名 `{fnv1a_hex(path)}_{mtime_unix}.jpg` |
| **重建方式** | 随时从源文件重新渲染 |
| **现有清理** | 文件移动/删除时 `invalidate(url:)` 清除对应条目；**磁盘文件超过 450 个时 LRU 裁剪（保留最近 300 个）**——这是整个代码库中唯一实现了容量触发自动清理的存储 |
| **内存缓存** | `NSCache`，180 条 / 40 MB 上限；进程退出自动清空，不持久 |

### 5-B. `PksHandle` 内存缓存（Rust native search engine）

Host 服务的 Rust 搜索引擎（`native/pks-core/src/lib.rs`）在进程内维护三个内存缓存：

| 缓存 | 内容 | 大小上限 | 失效机制 |
|------|------|---------|---------|
| `SemanticCache` | 所有 chunks 的 embedding 向量（Vec<f32>） | 12 MB（`SEMANTIC_CACHE_VECTOR_BUDGET_BYTES`） | `(total_changes, data_version)` revision 变化时丢弃 |
| `LiteralCache` | 汉字字面量子串搜索候选集 | 一次查询结果集 | 同上，另加 query key 变化 |
| `CatalogCache` | 全量 documents 元数据 + search aliases | 整张表（约 7,500 行） | 同上 |

这三个缓存纯粹驻留内存，进程退出即消失，没有磁盘持久化，不需要任何额外清理机制。

### 5-C. macOS Markdown 语义快照缓存（`MarkdownSemanticSnapshot`）

`NotesModel` 在内存中维护当前文档的 `markdownSemanticSnapshotCache`（单个文档，按 `identity + revision` 失效）。纯内存，进程退出消失。

---
## 6. Class E：历史及诊断数据（含边界说明）

**定义**：操作审计日志、撤销历史、软删除墓碑行。这类数据不是用户的业务内容本身，但可能承载有限期的操作能力（undo）或诊断价值。有限期保留，到期后需通过保留策略评审方可清理。

### 6-A. `mutations` 表（Host）——最复杂的分类边界

`mutations` 表同时具备"历史诊断数据"和"不可重建用户能力"两种特征，是本文档中唯一需要双重说明的存储。

**作为 Class E 的部分**：
- 记录的是系统行为（Forge AI 写了什么），是操作日志，不是用户的业务内容本身
- 随时间无限积累，`before_json`/`after_json` 存储了每次修改前后的完整笔记文本，是磁盘占用最大的风险点

**承载不可重建能力的部分**：
- `undo(mutationId)` 操作依赖 `before_json` 恢复文件内容；一旦某条 `mutations` 行被删除，该 mutation 对应的 undo 能力永久失去
- 这个 undo 能力在用户视角等价于"Class B 不可重建用户数据"——用户可能认为"我上次让 AI 改了这个文件，我还能撤销"

**undo 语义边界（GR-04 的具体内容）**：

| 情形 | undo 是否可用 |
|------|-------------|
| `mutations` 行存在且 `undone_at IS NULL`，对应文件内容与 `after_json` 一致 | **可用** |
| `mutations` 行存在且 `undone_at IS NULL`，但文件内容已被其他操作修改 | **被 `latest.id !== mutationId` 检查拒绝**（`writer.ts` 实现） |
| `mutations` 行已被清理（DL-07 保留策略生效后） | **永久不可用** |
| `mutations` 行存在但 `undone_at IS NOT NULL` | 已撤销，不再承载 undo 能力 |

**DL-07 的操作约束**：清理 `mutations` 行前，必须满足以下至少一个条件：
1. 该行 `undone_at IS NOT NULL`（已撤销，undo 能力已消耗）
2. 该行对应的文件（`uri`）已被后续 mutation 再次修改（即该行不再是最新的 undo 目标）
3. 明确向用户披露"此操作将清除 N 天前的 undo 历史，无法再撤销这些 AI 编辑"并获得确认

**清理时保留内容**：即使清理历史行，`uri`、`actor`、`action`、`timestamp` 字段的诊断价值高于 `before_json`/`after_json` 的存储成本——DL-07 应优先考虑只清理 `before_json`/`after_json` 而保留行本身（通过 `UPDATE mutations SET before_json=NULL, after_json=NULL WHERE ...`），而不是物理删除行。

**已落地 Host Undo 契约（`6d8ff3e` — `Indexer.pruneHistoryTables(retentionDays = 30)`）**：
- **活跃可撤销行绝对保护**：每个 `uri` 最新一条未撤销记录（`undone_at IS NULL` 且 `rowid IN (SELECT MAX(rowid) FROM mutations WHERE undone_at IS NULL GROUP BY uri)`）永远不清空 `before_json`/`after_json`，保证 `KnowledgeWriter.undo(mutationId)` 契约不被破坏。
- **过期历史载荷裁剪**：仅对超过保留窗口（默认 `30` 天）且已撤销（`undone_at IS NOT NULL`）或已被同 `uri` 后续未撤销 mutation 覆盖的历史行执行 `UPDATE mutations SET before_json = NULL, after_json = NULL`，保留 `uri`/`actor`/`action`/`timestamp` 审计元数据行本身。
- **`corrections` 历史版本清理**：同一 `(target_id, field)` 仅保留最新 `MAX(rowid)` 记录，清理历史覆盖版本。
- **Authority 边界**：上述策略仅适用于独立 Host PKS 服务的 `mutations`/`corrections` 表，不套用于 Leafspan 匿名草稿或用户本地文档。

### 6-B. `documents` 表中软删除行（`deleted_at IS NOT NULL`）（Host + Embedded）

| 属性 | 详情 |
|------|------|
| **内容** | 文档元数据的墓碑：URI、标题、来源 ID、软删除时间戳 |
| **为何归 Class E** | 软删除行不是活跃的用户数据，但可能承载诊断价值（"这个文件什么时候被移出资料库的"）；过早物理删除会丢失这些历史记录 |
| **派生数据已分离** | `chunks`/`chunks_fts` 是 Class C，软删除时已同步清理（DL-03 修复后）；墓碑行本身不包含正文内容，仅有元数据 |
| **清理时机** | DL-07 评审后，可以在软删除一定时间后（如 90 天）物理删除墓碑行；条件：对应来源（`source_id`）仍在配置中，且文件确认不存在，非 iCloud 未下载状态 |

### 6-C. `corrections` 表中的历史版本行（Host）

`corrections` 表主记录是 Class B（见 3-A），但 alias 更新时会产生旧版本行（每次更新 INSERT 新行，不 DELETE 旧行）。旧版本 alias 行（非最新 `rowid DESC LIMIT 1` 的行）对功能无影响，归入 Class E，可以安全清理。

### 6-D. `sync_state` 表中已移除来源的行（Host + Embedded）

来源被移除后，`sync_state` 中该 `source_id` 的行永不删除。这是无害的诊断数据，不影响功能，归入 Class E。

---
## 7. "不可访问 ≠ 删除"规则：现有代码的实现分析

本节基于 `src/core/indexer.ts` 的 `syncRoot` 方法（host 路径）的实际代码，逐层分析当文件不可访问时系统的真实行为。GR-02 治理规则的代码依据在此。

### 7-A. 五层保护机制（`syncRoot` 中）

**第 1 层：`scanFailed` 守卫（最重要）**

```
let scanFailed = false;
for await (const e of walk(root, excludeRoots, (failedPath, error) => {
    scanFailed = true;
    stats.errors.push(...)
})) { ... }

if (!scanFailed) {
    // 软删除循环只在 scanFailed===false 时执行
    const rows = db.prepare('SELECT id,uri FROM documents WHERE source_id=? AND deleted_at IS NULL').all(...)
    for (const r of rows) {
        if (!seen.has(r.uri)) { /* 软删除 */ }
    }
}
```

`walk()` 的 `errorHandler` 回调在遇到任何文件系统错误时被调用，同时设置 `scanFailed=true`。整个软删除循环被 `if (!scanFailed)` 守卫。这意味着：**只要目录遍历过程中发生任何错误（权限失败、IO 错误、目录不存在等），软删除循环完全不执行。** 未扫描到的文件不会被误标记为 deleted。

**第 2 层：`isDeferredReadError`（文件存在但读取失败）**

```
catch (err) {
    if (isDeferredReadError(err)) {
        await this.indexDeferredFile(...)  // 标记为 deferred，不删除
    } else {
        stats.errors.push(...)  // 记录错误但不删除
    }
}
```

`isDeferredReadError` 识别 `EAGAIN`（errno -11）、`EDEADLK`、`Unknown system error -11`——这是 macOS iCloud File Provider 返回的错误码，表示文件是 cloud-only placeholder，尚未下载。遇到这类错误时，文件被索引为 `index_status='deferred'`，不删除现有索引内容，也不标记 deleted。

其他非 deferred 错误（如权限失败 `EACCES`）会走到 `stats.errors.push()`——也就是说，单个文件读取权限失败会导致该文件被跳过（`seen.add` 在 `walk` 层已完成，文件路径仍在 `seen` 集合中）。

> **澄清**：`walk()` 负责枚举目录内的文件路径，会调用 `seen.add(e.path)`；实际读取文件内容是在内层的 `indexFile()` 调用里。权限错误发生在 `indexFile()` 内部时，该路径已经在 `seen` 集合里了，所以不会被软删除循环识别为"消失的文件"。

**第 3 层：不支持的扩展名 → `metadata_only`（不删除）**

```
if (!supportedExtensions.has(extname(e.path).toLowerCase())) {
    if (unchanged && existing?.index_status === 'metadata_only') {
        stats.skipped++; continue;  // 跳过，不删除
    }
    await this.indexMetadataOnlyFile(...)  // 标记为 metadata_only，不删除
    stats.indexed++; continue;
}
```

PDF 等不支持文本提取的文件类型，标记为 `index_status='metadata_only'`，保留在索引中。这类文件即使内容无法读取，也不会被删除。

**第 4 层：内容哈希一致时的 `deleted_at=NULL` 复活**

```
const hash = await sha256File(e.path);
if (existing?.content_hash === hash) {
    db.prepare('UPDATE documents SET modified_at=?,size=?,deleted_at=NULL WHERE id=?').run(...)
    stats.skipped++; continue;
}
```

如果文件已在索引中且内容哈希未变（但 mtime 变了），系统不重索引，而是更新 mtime/size 并**显式将 `deleted_at` 置 NULL**。这是一个复活操作，处理了文件被删除后又恢复（例如从 iCloud 重新下载）的场景。

**第 5 层：`deferred` 文件的 6 小时冷却跳过**

```
if (unchanged && existing.index_status === 'deferred'
    && existing.last_indexed_at
    && Date.now() - Date.parse(existing.last_indexed_at) < 6 * 60 * 60 * 1000) {
    stats.skipped++; continue;
}
```

最近 6 小时内已经尝试过但失败（deferred）的文件，直接跳过，不重试也不删除。避免反复触发 iCloud 下载请求。

### 7-B. Embedded 侧（Rust `finalize_embedded_source`）

Embedded 侧同样有对等保护：`EmbeddedPKSLibraryIndexer.refresh()` 在枚举出错时抛出 `EmbeddedPKSLibraryError.enumerationFailed`，整个 `finalize` 调用不执行。此外，dataless（cloud placeholder）目录会触发 `datalessPlaceholder` 错误，同样阻止 `finalize` 执行，从而保护所有子目录下的已索引内容。

### 7-C. 结论：当前实现是否存在误判风险

**未发现真实风险。**

`scanFailed` 守卫（第 1 层）是全局性的：只要目录遍历层面发生任何错误，软删除循环就完全不执行。这覆盖了"权限错误导致扫描提前失败"的场景——扫描提前失败意味着 `scanFailed=true`，软删除循环的 `if (!scanFailed)` 条件不满足，没有文件会被误标记为 deleted。

Embedded 侧同样通过 `throw EmbeddedPKSLibraryError.enumerationFailed` 阻止了 `finalize` 的调用。

有一个值得记录的设计决策（不是风险，而是有意为之的权衡）：如果某个来源目录的**部分**子目录权限失败（例如 `~/Documents/Research/Restricted/` 权限不足，但其他子目录正常扫描），`errorHandler` 会被调用，`scanFailed` 置 `true`，整个软删除循环取消。这意味着这次扫描中即使有文件被物理删除了，它的索引也会被保留。这是安全的权衡（宁可留着过期条目，也不误删）——与 GR-02 完全一致。

---
## 8. 跨分类边界案例

以下存储实体同时具备多个分类的特征，不能简单归入单一分类。这里集中说明边界在哪里、如何操作。

### 8-A. `mutations` 表——Class E 与 Class B 的交叉

**问题描述**：`mutations` 表是操作审计日志（Class E 的典型特征），但每行的 `before_json` 字段存储了文件修改前的完整文本，支撑 `undo` 操作（用户视角接近 Class B：一旦删除，这个撤销能力永久消失）。

**边界划分**：
- **行本身归 Class E**：`mutations` 行是系统生成的，不是用户的业务内容
- **`before_json`/`after_json` 字段的 undo 价值归 Class B 保护范围**：在 `undone_at IS NULL` 且对应文件是当前最新版本的期间，这两个字段承载不可重建的 undo 能力

**操作规则**（见 GR-04 和第 6 节）：
- 未到 DL-07 保留策略生效前，整行不清理
- DL-07 生效后，优先清理 `before_json`/`after_json` 两个字段（`UPDATE SET before_json=NULL, after_json=NULL`），保留行结构和 `uri`/`timestamp` 诊断信息；物理删除行是更激进的选项，需要额外的用户告知

### 8-B. PDF 批注 Sidecar——Class B 与 Class A（workspace 文件系统）的交叉

**问题描述**：`<workspace>/.leafspan/pdf-annotations.json` 是用户不可重建的批注内容（Class B），但它物理存放在 workspace 目录下，会随 workspace 一起被 iCloud Drive / Time Machine / 用户手动备份覆盖——它同时也是用户文件系统的一部分（Class A 的特征）。

**边界划分**：
- **内容分类是 Class B**：批注数据本身不可重建，受 Class B 的不可删除保护
- **文件系统位置赋予了 Class A 的保护**：任何索引/清理流程都不得触碰 `<workspace>/.leafspan/` 目录——这个目录不在 host 服务的 `sourceRoots` 扫描范围内（`walk()` 只扫描支持的文档扩展名），所以实际上也不会被误索引

**操作规则**：
- DL-05/07 的任何清理操作必须明确排除 `<workspace>/.leafspan/` 路径，即使它出现在 `sourceRoots` 覆盖的目录树下
- 该文件的生命周期应与 workspace 目录绑定：workspace 被用户删除时，`.leafspan/pdf-annotations.json` 随之消失（这是用户的主动操作，不是自动化清理）

### 8-C. `documents` 表——跨三个分类

同一张 `documents` 表的不同部分归属不同分类：

| 行/字段状态 | 分类 | 理由 |
|-----------|------|------|
| 活跃行（`deleted_at IS NULL`）的派生字段（`content_hash`、`tags_json` 等） | Class C | 可由重索引还原 |
| 活跃行的 `uri` / `title` | Class C（严格说是 Class A 的镜像） | 是源文件元数据的缓存副本 |
| 软删除行（`deleted_at IS NOT NULL`）整行 | Class E | 墓碑；不是活跃业务数据，但有诊断价值 |
| 软删除行对应的 `chunks`/`chunks_fts` | Class C | 已软删除的文档，派生内容可以安全清理（已由 DL-03 修复实现） |

**操作规则**：清理"软删除文档的派生数据"（Class C，安全）和"清理软删除的 `documents` 墓碑行"（Class E，需 DL-07 评审）是两件不同的事，不能混为一谈。

### 8-D. `corrections` 表——Class B 与 Class E 的行级混合

同一张表里：
- **最新 alias 记录**（每个 `target_id` 的 `rowid DESC LIMIT 1`）：Class B，是用户当前有效的设置，不可删除
- **历史 alias 旧版本行**（同一 `target_id` 的非最新行）：Class E，对功能无影响，可在 DL-07 中清理

---
## 9. 分类汇总速查表

基于 DL-01 [`data-lifecycle-storage-inventory.md`](./data-lifecycle-storage-inventory.md) 附录"数据所有权速查"，按 Class A–E 重新整理。

| 存储实体 | 分类 | 路径/位置 | 可否自动清理 | DL-05/07 操作 |
|---------|------|----------|------------|--------------|
| Markdown/PDF/手写笔记等用户文件 | **Class A** | `<workspace>/` | ❌ 禁止 | 不涉及 |
| `~/.pks/config.json` | **Class A** | `~/.pks/` | ❌ 禁止 | 不涉及 |
| `corrections` 表（最新行） | **Class B** | Host `knowledge.db` | ❌ 禁止 | DL-07 仅清理非最新历史行 |
| `medical_observations`（`verified=1`） | **Class B** | Host `knowledge.db` | ❌ 禁止 | 不涉及 |
| PDF 批注 sidecar | **Class B** | `<workspace>/.leafspan/` | ❌ 禁止 | 不涉及 |
| 匿名草稿（`Drafts/*.md`） | **Class B** | macOS App Support | ❌ 禁止 | DL-05 明确排除此目录 |
| Workspace security-scoped bookmarks | **Class B** | macOS/iPad UserDefaults | ❌ 禁止 | 不涉及 |
| `LeafspanRegisteredVaultsV1` | **Class B** | macOS UserDefaults | ❌ 禁止 | 不涉及 |
| `LeafspanEmbeddedPKSLibrarySourcesV1` | **Class B** | macOS UserDefaults | ❌ 禁止 | 不涉及 |
| `chunks` 表 | **Class C** | Host + Embedded `knowledge.db` | ✅ 安全 | DL-05 容量清理；DL-07 孤儿行回收 |
| `chunks_fts` 虚拟表 | **Class C** | Host + Embedded `knowledge.db` | ✅ 安全 | 随 `chunks` 一起清理 |
| `entities` / `document_entities` | **Class C** | Host `knowledge.db` | ✅ 安全 | 重索引还原 |
| `structured_records`（非 user_correction） | **Class C** | Host `knowledge.db` | ✅ 安全 | 重索引还原 |
| `medical_observations`（`verified=0`） | **Class C** | Host `knowledge.db` | ✅ 安全 | 重索引还原 |
| `memory_profiles` | **Class C** | Host `knowledge.db` | ✅ 安全 | 下次查询自动重建 |
| `documents` 活跃行的派生字段 | **Class C** | Host + Embedded `knowledge.db` | ✅ 安全（通过重索引） | DL-07 全量重建 |
| `sources` 表 | **Class C** | Host + Embedded `knowledge.db` | ✅ 安全 | 从 config/UserDefaults 重建 |
| `sync_state` 表 | **Class C** | Host + Embedded `knowledge.db` | ✅ 安全 | 下次扫描重建 |
| Notion 元数据快照文件 | **Class C** | 用户配置路径 | ✅ 安全 | 重新拉取 Notion API |
| iPad 缩略图磁盘缓存 | **Class D** | `~/Library/Caches/LeafspanThumbnails/` | ✅ 随时清理 | DL-05 已有容量触发（450→300） |
| Rust 进程内存缓存（Semantic/Literal/Catalog） | **Class D** | 进程内存 | ✅ 进程退出消失 | 不涉及 |
| macOS Markdown 语义快照缓存 | **Class D** | 进程内存 | ✅ 进程退出消失 | 不涉及 |
| `mutations` 表（`undone_at IS NOT NULL` 行或历史行的 `before_json`） | **Class E** | Host `knowledge.db` | ⚠️ 见 GR-04 | DL-07 分两步：先清 `before_json`，再评估物理删除 |
| `mutations` 表（`undone_at IS NULL`，当前最新 undo 目标） | **Class B/E 交叉** | Host `knowledge.db` | ❌ 禁止 | 见第 8-A 节 |
| `documents` 软删除墓碑行（`deleted_at IS NOT NULL`） | **Class E** | Host + Embedded `knowledge.db` | ⚠️ 见 GR-03 | DL-07 评审后按时间窗口清理 |
| `corrections` 历史旧版本行（非最新） | **Class E** | Host `knowledge.db` | ✅ 安全 | DL-07 清理同一 `target_id` 的非最新行 |
| `sync_state`（已移除来源的行） | **Class E** | Host + Embedded `knowledge.db` | ✅ 安全 | DL-07 清理 `source_id` 不在 config 中的行 |
| iPad session-context UserDefaults keys | **Class E** | iPad UserDefaults | ✅ 安全 | DL-07 按策略清理废弃 workspace 对应 key |
| iPad study-note UserDefaults keys（已删除 PDF） | **Class E** | iPad UserDefaults | ✅ 安全 | DL-07 清理 PDF 路径不存在的 key |

### 速查：可安全批量操作的 Class C/D 存储

以下操作不涉及任何 Class A/B 数据，DL-05 容量维护可以直接执行：

1. **清理软删除文档的 chunks/chunks_fts**：`DELETE FROM chunks WHERE document_id IN (SELECT id FROM documents WHERE deleted_at IS NOT NULL)` ——DL-03 修复后，新产生的软删除已实时清理；这条 SQL 只针对历史孤儿行
2. **清理 memory_profiles**：`DELETE FROM memory_profiles` ——随时可执行，下次查询自动重建
3. **清理 iPad 缩略图**：`~/Library/Caches/LeafspanThumbnails/` 目录，`IPadShelfThumbnailCache` 已有自动 LRU 机制，可额外补充"清空全部"的用户操作
4. **全量重建索引**：删除 `chunks`/`chunks_fts`/`entities`/`document_entities`/`structured_records`（非 user_correction）/`medical_observations`（非 verified）行，然后重新 `syncAll()`——不会丢失任何 Class A/B 数据

---

## 9. DL-02 自动化测试证据（不可访问根目录 / iCloud 占位符不触发破坏性清理）

以下测试均已纳入仓库自动化回归，直接验证 GR-02（不可访问 ≠ 删除）：

| 管道 | 测试文件 | 验证用例 |
|------|---------|---------|
| macOS Embedded | `integrations/pks-notes-macos/Tests/PKSNotesTests/EmbeddedPKSLibraryTests.swift` | `testIncompleteEnumerationDoesNotPurgePreviouslyIndexedDocuments` |
| macOS Embedded | `integrations/pks-notes-macos/Tests/PKSNotesTests/EmbeddedPKSLibraryTests.swift` | `testUnreadableTextPreservesPreviouslyIndexedBodyAndAllowsRecovery` |
| macOS Embedded | `integrations/pks-notes-macos/Tests/PKSNotesTests/EmbeddedPKSLibraryTests.swift` | `testDatalessPlaceholdersAreDeferredWithoutReadingOrPurgingExistingIndex` |
| macOS Embedded | `integrations/pks-notes-macos/Tests/PKSNotesTests/EmbeddedPKSLibraryTests.swift` | `testDatalessRootDoesNotEnumerateOrFinalizeExistingIndex` |
| macOS Embedded | `integrations/pks-notes-macos/Tests/PKSNotesTests/EmbeddedPKSLibraryTests.swift` | `testDatalessSubdirectoryAbortsRefreshWithoutPurgingIndexedChildren` |
| Host TS Service | `tests/core.test.ts` | Cloud placeholder (`EAGAIN`/deferred) 保留记录不误删；离线根目录 (`ENOENT`) `scanFailed` 阻断软删除并保留诊断错误 |


---

## 10. DL-08 Index Versioning、影子重建与回滚契约

### 版本描述符与 Config Fingerprint
Rust Embedded (`native/pks-core/src/embedded.rs`) 与 Host TS (`src/db/database.ts`) 均在 `index_meta` 表中持久化结构化版本描述符（`index_version_descriptor`）与确定性 SHA-256 指纹（`config_fingerprint`），覆盖全部 6 类索引语义参数：
- `schemaVersion`、`parserVersion`、`chunkMaxChars` / `chunkOverlapChars`、`embeddingProvider` / `embeddingDimensions`、`tokenizer`、`indexGeneration`（同步映射至 `PRAGMA user_version`）。

### 定向失效与搜索语义一致性
- **`content_chunks` 作用域**（仅 parser / chunking / embedding 参数变化）：在 `BEGIN IMMEDIATE` 事务内仅将 `deleted_at IS NULL AND index_status != 'metadata_only'` 的活跃正文文档标记为 `content_hash = NULL, index_status = 'pending'`；`metadata_only` 文档（如未抽取正文的 PDF）与软删除墓碑保持不变。
- **`schema_generation` 作用域**（schema / tokenizer / indexGeneration 变化）：将全部活跃文档（`deleted_at IS NULL`）标记为 `pending`，仍保留软删除墓碑与 Class B 用户数据（`corrections`、`medical_observations`、`structured_records`）。
- **搜索语义一致性**：增量迁移期间不清空在线 `chunks` / `chunks_fts`，旧索引保持可检索，避免升级窗口期搜索结果“白屏”；客户端（`EmbeddedPKSLibraryIndexer`）检测到 `configFingerprint` 变化或 `pendingReindexCount > 0` 时自动清空内存 mtime/inode 快路径缓存，确保待重建文档被完整重算。

### 影子重建、原子切换、旧 Generation 清理与回滚
- **影子库创建（`open_shadow_embedded`）**：在主库同目录创建 `<db>.gen-<N>.shadow-<stamp>-<pid>`（同文件系统保证 `rename` 原子性），并从主库复制 Class B 用户数据（`corrections`、已验证 `medical_observations`、`authority='user_correction'` 的 `structured_records`）。
- **原子切换（`promote_shadow_database`）**：切换前对影子库执行 `PRAGMA quick_check(1)` + `chunks_fts` `integrity-check` + `PRAGMA wal_checkpoint(TRUNCATE)` 刷盘；随后将旧主库（含 `-wal`/`-shm`）原子移至 `<db>.gen-<old>.prev-<stamp>` 作为回滚快照，再将影子库原子 `rename` 为主库路径；若切换中途失败自动还原旧快照。
- **旧 Generation 清理（`cleanup_stale_generations`）**：自动清理残留 `.gen-*.shadow-*` 临时文件及超出 `keep_rollback_count` 配额的旧 `.gen-*.prev-*` 快照（含伴随 `-wal`/`-shm`），绝不删除在线主库或 `.corrupt-*` 隔离样本。
- **回滚（`rollback_shadow_database`）**：校验回滚快照完整性后原子换回主库路径，确保升级异常时可一键回退到上一可用 generation。
