# PKS Dual-Runtime Architecture: Service and Embedded Leafspan

**Decision date:** 2026-11-23  
**Status:** Implemented architecture; release acceptance still has explicit remaining gates.

## Product rule

PKS has **one canonical retrieval/index core** and two deployment adapters:

1. **Local service mode** for Forge and other authorized host clients.
2. **Embedded Leafspan mode** for the distributed macOS app.

These are deployment modes, not separate search products. The Rust core owns search semantics and the embedded derived index. Transport, UI, permissions and lifecycle remain adapter responsibilities.

```text
                     Shared PKS contract
          search / index / finalize / versioned JSON
                            |
               +------------+------------+
               |                         |
        Local service adapter      Leafspan adapter
        Node + N-API addon         Swift actor + C ABI
        HTTP + Forge socket        in-process calls
               |                         |
               +----------+--------------+
                          |
                    Rust PKS Core
                          |
             SQLite + FTS5 + hash vectors
```

## Implemented runtime boundaries

### Local service / Forge host

The existing Node service remains the process and transport owner:

- HTTP API and Forge Unix-socket contracts remain unchanged.
- `PKSService` now defaults to the native Rust search engine.
- The native Node addon is built as `dist/native/pks.node`.
- `PKS_SEARCH_ENGINE=typescript` is an explicit diagnostic fallback only; there is no silent fallback from native to TypeScript.
- Service status exposes the selected search engine.
- The macOS installer rebuilds the JavaScript service from `package-lock.json` and source in an isolated temporary root, builds the native addon, validates the native module graph, and only then swaps the running service. It refuses dirty service-source installs before any service interruption.
- TypeScript still owns host-side source parsing, ingestion orchestration, watching, writes, and capabilities that are not part of Leafspan embedded indexing.

The source implementation is canonical-native. On 2026-11-24, exact clean source commit `672ebd56a35b3e057f91e5d95f41afe092ce6747` was rebuilt and installed through the canonical macOS installer. The restarted daemon reported `searchEngine: native` with the pre-install document/chunk counts preserved; HTTP and Forge Unix-socket health agreed, and `auto`, `metadata`, and `fts` search calls produced identical HTTP/socket result payloads by count and SHA-256 without exposing indexed content. The socket remained mode `0600` and the provider handshake succeeded. The earlier rollout failure was traced to stale/incomplete committed `dist`; the installer no longer treats repository `dist` as a deployment input.

### Embedded Leafspan

Leafspan contains no runtime dependency on the host PKS service:

- No `127.0.0.1:3217`, `/api/search`, or `/api/read` path remains in Leafspan source.
- No Node runtime, LaunchAgent, Forge install, helper daemon, login, or network request is required for embedded library search.
- Swift calls the same Rust core in-process through a narrow C ABI.
- The embedded database lives under Leafspan Application Support and is separate from the host PKS database.
- Leafspan never opens or writes `~/.pks`.

The active Leafspan workspace keeps its existing local Quick Open/body-search behavior. Additional library folders use embedded PKS indexing. Overlap with the active workspace is rejected to prevent duplicate indexing.

## Native core responsibilities

The Rust core currently implements:

- metadata retrieval
- FTS5 full-text retrieval
- automatic evidence fusion
- offline hash-vector semantic retrieval
- related-result evidence gating
- structured observation dispatch
- source/document/date filters
- verified aliases
- tags
- deferred and metadata-only states
- deterministic bounded results
- embedded database migration
- embedded document upsert
- chunking
- hash embeddings
- FTS projection
- source finalization/deletion
- incremental refresh

The embedded refresh path updates source/document metadata on every scan, but rebuilds chunks, FTS rows and embeddings only when content, title or indexability changes, or when a previously deleted document is restored.

## Leafspan ownership

Swift owns:

- macOS folder selection
- security-scoped bookmark persistence/resolution
- app lifecycle
- cancellation
- filesystem enumeration
- UI and search presentation
- result merging/deduplication
- local workspace search

Rust owns:

- derived database schema
- document/chunk identity
- content hashing
- FTS/vector projections
- search/ranking semantics
- embedded derived-index lifecycle

Original user files remain canonical. The embedded SQLite database is rebuildable derived state.

## Additional library behavior

Users can manage additional search libraries from Global Search settings:

- add a security-scoped folder
- list granted folders
- refresh one source
- refresh all sources
- remove a source and purge its derived index
- see indexing status

Current content policy:

- `.md`, `.markdown`, and `.txt`: content indexed when UTF-8 and within the configured size bound.
- PDF in additional libraries: metadata-only for now.
- Active-workspace PDF behavior remains the existing Leafspan implementation.

The embedded library index refreshes on add/manual refresh, via a single-flight launch and background reconciler (`EmbeddedPKSLibraryReconciler`, 15-minute cooldown) using a per-source `mtime`/size fast path, and via bounded FSEvents watchers (`WatchedSource`, cap 8 sources, 2-second debounce).

## Build and packaging

Leafspan links a generated `PKSCore.xcframework`.

The builder:

- rebuilds the Rust standard library for the deployment target using `build-std`
- builds both `arm64` and `x86_64`
- links against macOS 14 deployment targets
- verifies per-architecture link smoke binaries report `minos 14.0`
- creates a universal static library and XCFramework
- performs the build in temporary crate storage so Cargo/build-std cannot rewrite repository lockfiles

Both App Store packaging and the canonical local release/install path generate the native core before building Leafspan. A normal source-only SwiftPM checkout may still omit the generated binary target until the builder is run; release/install paths may not.

## Shared contract and parity evidence

The repository contains a privacy-safe language-neutral Golden Corpus used by TypeScript and Rust conformance runners.

Verified evidence to date includes:

- Rust native search unit/contract/CJK tests passing; explicit scale runs covered 10k and 50k documents.
- Rust embedded index lifecycle test passing.
- Embedded incremental test proves unchanged content preserves the existing chunk row and a title change refreshes FTS.
- Node service native-vs-TypeScript deterministic parity test passing.
- Swift embedded core/index/finalize tests passing.
- Swift embedded provider tests passing.
- Global Search regression suite passing after localhost removal.
- Search concurrency/local-first/superseded-query tests passing with provider injection.
- Universal `arm64+x86_64` PKSCore build completed with macOS `minos 14.0`.
- Leafspan production Swift build completed with PKSCore linked.
- Clean committed host-daemon install/restart completed from `672ebd5`; post-install HTTP/Forge-socket native search parity, socket permissions and provider handshake passed.

## Guardrails

- Do not ship an embedded Node server or hidden Node child process.
- Do not add an HTTP server inside Leafspan.
- Do not make Leafspan depend on Forge or the host PKS installation.
- Do not duplicate search/ranking algorithms in Swift.
- Do not point the sandboxed app at the host PKS database.
- Do not bypass security-scoped access.
- Do not index the active workspace a second time as an embedded library source.
- Do not treat a build as App Store, sandbox, signing, notarization, or clean-machine acceptance.

## Remaining acceptance gates

The architecture is implemented, but the following are still separate acceptance work:

1. **Clean-machine packaged acceptance:** verify Leafspan with no Node, no PKS LaunchAgent, no Forge and no port 3217 service.
2. **App Sandbox acceptance:** exercise persisted security-scoped bookmarks in the signed packaged app, including revoke/stale-bookmark recovery.
3. **Signing/notarization/App Store packaging:** validate the generated universal native core inside the final signed artifact.
4. **PDF content indexing for added libraries:** currently metadata-only; no claim of embedded PDF text extraction.
5. **Refresh lifecycle (packaged sandbox):** verify launch/background/watcher behavior with security-scoped bookmarks in the signed sandboxed bundle.

## Data Lifecycle & Maintenance Contract (Issue #47)

### Store Ownership & Classification
- **Canonical user files** (`.md`, `.leafnote`, `.pdf`, `.mindmap`, attachments): owned solely by the user's filesystem/workspace; never mutated or deleted by index maintenance or attachment auditing.
- **Derived embedded index** (`pks-core` SQLite + FTS5 + vector tables, `EMBEDDED_INDEX_GENERATION = 1` via `PRAGMA user_version`): rebuildable cache owned by `EmbeddedPKSCore`.
- **Host PKS database** (`KnowledgeDB`): derived index rows plus user-protected rows (`verified = 1` medical observations, latest `(target_id, field)` in `corrections`, latest `undone_at IS NULL` per `uri` in `mutations`).
- **Transient UI/render caches**: in-memory `NSCache` stores and workspace-scoped `UserDefaults` study-note keys.

### Purge, Compaction & History Budgets
- **Library removal (`DL-03`)**: `EmbeddedPKSLibrarySettingsModel.remove(_:)` calls `EmbeddedPKSCore.purgeSource(sourceId:)` (`pks_purge_source_json`) to delete all source-scoped chunks, FTS, and vectors before removing the registry entry; `EmbeddedPKSLibraryReconciler` re-verifies registry membership prior to `finalizeWithReport`.
- **Expired data & history (`DL-05`, `DL-07`)**: `purgeExpiredIndexData(retentionDays: 30)` runs on a 24-hour throttle in both macOS `EmbeddedPKSLibrarySettingsModel.refreshAll()` and host `PKSService.sync()`, protecting `verified = 1` observations; host `Indexer.pruneHistoryTables(retentionDays: 30)` prunes stale corrections and nulls expired mutation payloads while preserving active undo heads.
- **WAL & compaction (`DL-05`)**: `maintainStorage()` runs `PASSIVE` checkpoint and `TRUNCATE` when WAL >= 16 MiB, and runs FTS5 `'optimize'` + `VACUUM` (zero busy timeout) only when reclaimable freelist >= 16 MiB and >= 25% of pages with >= `2x DB + 64 MiB` free disk headroom.
- **Workspace preferences (`DL-07`)**: `LeafspanWorkspacePreferenceCleanup` prunes stale study-note `UserDefaults` keys when binding an active iPad workspace.

### Crash, Corruption & File Safety (`DL-06`, `DL-08`)
- **Corrupt embedded DB recovery**: `EmbeddedPKSCore.recoverIfCorrupt(databaseURL:)` (`pks_recover_embedded_json`) checks `PRAGMA quick_check(1)` and FTS5 `'integrity-check'`; on failure it quarantines the DB plus `-wal`/`-shm` to `.corrupt-<ms>` and rebuilds a clean schema.
- **Atomic writes & conflict protection**: `LeafspanSafeFileWriter` and `LeafspanMarkdownFileIO` detect external disk modifications (`diskModifiedAt`) and save user edits to a conflict copy instead of silently overwriting; iPad `MarkdownFilePreview` surfaces an alert and refreshes the shelf.

### Cache & Attachment Governance (`DL-09`, `DL-10`, `DL-12`)
- **Memory-bounded caches**: iPad `IPadPDFDocumentMemoryCache` (96 MiB), `IPadPageThumbMemoryCache` (32 MiB), and `IPadEditorialMarkdownReader.preparedCache` (8 MiB) enforce byte-cost accounting and clear on `UIApplication.didReceiveMemoryWarningNotification`; macOS `LocalAttachmentImageCache` enforces a 96 MiB byte-cost budget.
- **Read-only attachment audit**: `LeafspanAttachmentAuditor.audit(workspaceRoot:)` is wired into macOS Library Settings (`Check Orphaned Attachments`) and reports unreferenced assets without deleting files.
- **Diagnostics & manual action (`DL-12`)**:
  - `LeafspanShared/MaintenanceDiagnostics.swift` defines `LeafspanStorageInventorySnapshot` (separating `canonicalDocumentsBytes` from `reclaimableBytes`), `LeafspanMaintenanceStatus` (`autoMaintenanceEnabled` default `true`, `lastSuccessAt`, `lastErrorSummary`, `deferredCount`, `lastIntegrityStatus`), `LeafspanTempAndCacheCleaner`, and `LeafspanLocalDiagnosticsReport` (privacy-safe: `uploadsContent == false`, `includesDocumentBodies == false`, paths redacted).
  - macOS `EmbeddedPKSLibrarySettingsModel` + `GlobalSearchSettingsView` and iPadOS `IPadWorkspaceCoordinator` expose compact local diagnostics and essential maintenance actions (**Clear Caches**, **Optimize**, **Rebuild Index**, **Check Integrity** backed by `pks_check_integrity_json`).

### Benchmark & Churn Soak Baselines (`DL-15`, `DL-16`)
- **DL-15 baseline report**: [`docs/DL-15-BASELINE-REPORT.md`](DL-15-BASELINE-REPORT.md) records isolated `1k / 10k / 50k / 100k` Rust baselines, specialized long-doc/200p-PDF/2k-mindmap metrics, Swift `LeafspanShared` release timings, Node `benchmark:metadata` (`20k`) timings, and initial regression budgets.
- **Rust embedded benchmark**: `cargo run --manifest-path native/pks-core/Cargo.toml --release --example bench_embedded -- --scales 1000,10000,50000,100000 --specialized --json`.
- **Swift scale baseline tests**: `swift test --package-path integrations/leafspan-shared -c release --filter DL15ScaleBaselineTests`.
- **Rust 10-round soak**: `cargo test --manifest-path native/pks-core/Cargo.toml --release storage_maintenance` (bounded size, zero ghost hits).
- **Host 5-round soak**: `npm test` (`tests/core.test.ts` multi-round churn soak).

## Source-of-truth principle

Runtime claims require executable evidence. Source compilation, release build, signed package, clean-machine launch, sandbox behavior, and live-daemon rollout are distinct acceptance levels and must not be reported as interchangeable.

## Multi-Device Consistency & Mac/iPad Parity (DL-11)

- **Shared File & Workspace Identity (`LeafspanShared/MultiDeviceConsistency.swift`)**: `LeafspanWorkspaceIdentity` computes a deterministic workspace ID from the canonical symlink-resolved root, and `LeafspanFileIdentityResolver` tracks files via `fileResourceIdentifierKey`, `documentIdentifierKey`, modification timestamp, and optional SHA-256 so renames/moves inside a workspace can be matched without cross-workspace collisions.
- **External File Provider / iCloud Conflict Detection & Non-LWW Protection**: `LeafspanSafeFileWriter` and `LeafspanCloudConflictDetector` check `NSFileVersion.unresolvedConflictVersionsOfItem(at:)`, `ubiquitousItemHasUnresolvedConflictsKey`, `expectedModifiedAt`, and `expectedSHA256` before writing. Conflicting local edits are saved as `Conflict` copies rather than silently overwriting external or synced edits (last-writer-wins is forbidden). Explicit resolution strategies (`keepCurrentAndPreserveConflictCopies`, `keepConflictCopyAndArchiveCurrent`, `keepBoth`) preserve both versions.
- **Offline Recovery & Permission Reauthorization**: `LeafspanOfflineWriteJournal` persists deferred writes under `<workspace>/.leafspan/offline-pending.json` and replays them through `LeafspanSafeFileWriter` upon recovery, emitting conflict copies if the remote file changed while offline. `LeafspanWorkspaceAccessEvaluator` surfaces stale/revoked security-scoped bookmarks for explicit user reauthorization on both macOS (`NotesModel`) and iPadOS (`IPadWorkspaceCoordinator`).
- **Workspace Isolation & Mac/iPad Feature Parity Boundary (`LeafspanPlatformParityContract`)**:
  - **Shared**: Markdown/PDF/MindMap/Ink formats, `LeafspanFileIdentity`, `LeafspanSafeFileWriter`, `LeafspanCloudConflictDetector`, `LeafspanOfflineWriteJournal`, and workspace-scoped preference/cache keys (`LeafspanWorkspaceIsolationGuard`).
  - **macOS-only**: Embedded PKS Rust FTS/semantic index, global Spotlight/hotkey launcher, multi-window workspace tabs, `NSOpenPanel` vault registry.
  - **iPadOS-only**: Apple PencilKit handwritten studio, `UIDocumentPickerViewController` workspace bookmark, `scenePhase` background flush.
  - **No Unauthorized Cloud Accounts**: `allowsUnauthorizedCloudAccounts == false`; Leafspan only operates on user-granted local directories and system File Provider / iCloud Drive folders.


### Security & Portability (DL-13)
- **Security-Scoped Bookmark Lifecycle (`LeafspanBookmarkCoordinator`)**: Resolves bookmarks with explicit `isStale` detection; when `startAccessingSecurityScopedResource()` succeeds on a stale bookmark, refreshes and persists the updated bookmark data, and otherwise transitions to `.staleNeedsReauthorization` or `.revokedOrInvalid` without falling back to unprivileged paths.
- **Symlink & Path Traversal Guard (`LeafspanPathSecurity`, `LeafspanWorkspacePathUtilities.isContained`)**: Rejects null bytes, `..` traversal, absolute paths in relative locators, and symlink components inside workspace boundaries via canonical `resolvingSymlinksInPath()` prefix checks. Enforced in `LeafspanWorkspaceScanner.scan` and backup/restore flows.
- **Workspace Unlink Cleanup Scope (`LeafspanWorkspaceUnlinkCleaner`)**: Unlinking a workspace removes registered bookmarks, stops security-scoped access, purges derived index rows for that source, clears rebuildable caches, and prunes workspace-scoped `UserDefaults` keys while guaranteeing canonical user documents and attachments remain untouched.
- **Portable Backup, Restore & Version Compatibility (`LeafspanPortableExportManager`, `LeafspanCompatibilityMatrix`)**: Exports canonical documents, attachments, and `.leafspan/` user metadata with per-file SHA-256 checksums and `formatVersion` manifest (`manifest.json`), excluding derived `.db`/WAL/SHM/cache/temp files and `.leafspanignore` entries. Restore validates version compatibility, path safety, and SHA-256 integrity before writing, defaulting to `.createConflictCopy` to prevent silent overwrites.
- **Encoding, Line Endings & Ignore Rules (`LeafspanTextEncodingPolicy`, `LeafspanLineEnding`, `LeafspanIgnoreRules`)**: Decodes UTF-8 (with/without BOM) and UTF-16 LE/BE while rejecting binary null-byte payloads, normalizes/preserves LF/CRLF/CR line endings, and enforces `.leafspanignore` rules (comments, globs, directory-only patterns, negation) in `LeafspanWorkspaceScanner`.
