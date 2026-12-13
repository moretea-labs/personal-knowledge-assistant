# Leafspan 1.2 Cloud-Backed Workspace Feasibility & Provider Capability Matrix (#50)

**Status**: Research & Codebase Audit Completed (Non-Blocking Companion to #49; Not a Mandatory 1.2 Ship Gate)  
**Target Recommendation**: Keep direct OAuth / custom cloud sync engines **out of 1.2**; rely on Apple native Files / File Provider folder selection (`NSOpenPanel` + security-scoped bookmarks on macOS, `UIDocumentPicker` open-in-place on iOS/iPadOS) and defer third-party provider support claims until real-device end-to-end verification passes.

## 1. Current Codebase Audit (Verified Against `main`)

| Capability | Existing Implementation | Current Verification Status | Identified Gap for Cloud Providers |
| :--- | :--- | :--- | :--- |
| Security-Scoped Access | `LeafspanShared/WorkspaceAccess.swift`, `NotesModel.swift`, `IPadWorkspaceCoordinator.swift`, `IPadCoordinatedFileReader.swift` | Covered by unit tests (`DataLifecycleTests.testDL13BookmarkStaleRefreshAndRevokedHandling`) | Bookmarks & revoked-permission detection work locally; needs real-device provider permission-revoke verification on iOS/iPadOS. |
| Coordinated Reading | `IPadCoordinatedFileReader.swift`, `IPadImagePreview.swift`, `IPadPDFSupport.swift` (`NSFileCoordinator(filePresenter: nil)`) | Verified in iOS simulator & unit tests | macOS writes/reads in `SafeFileIO` / `WorkspaceFiles` do not uniformly wrap writes in `NSFileCoordinator` for macOS FileProvider domains. |
| Live External Change Presentation | FSEvents / foreground refresh / explicit refresh | Verified for local & iCloud manual refresh | **Zero `NSFilePresenter` registrations** across `integrations/`; remote edits/evictions are not pushed via live file presenter callbacks. |
| iCloud Placeholder & Eviction Safety | `MultiDeviceConsistency.swift` (`ubiquitousItemDownloadingStatusKey`), `IPadCoordinatedFileReader.swift`, `WorkspaceFiles.swift` (`startDownloadingUbiquitousItem`) | Covered by `DL16SoakAndFaultTests.testDL16ICloudPlaceholderSafeHandlingAndNoGhostResults` | Avoids whole-vault hydration; explicit UI state distinction (`metadata-only`, `hydrating`, `provider sync unknown`, `permission revoked`) is not yet surfaced uniformly in status badges. |
| Conflict & Atomicity Protection | `MultiDeviceConsistency.swift` & `SafeFileIO.swift` (atomic temp-write + conflict copy preservation) | Covered by `DL16SoakAndFaultTests.testDL16ExternalConcurrencyPreservesConflictCopyAndUntouchedChecksums` | Single-file `.md`/`.pdf` writes are atomic locally; multi-file `.leafnote` packages (`manifest.json` + stroke chunks) risk torn states on file-by-file third-party cloud sync providers. |
| Derived Index Isolation | `LeafspanWorkspaceIndex` (`.md` / `.leafnote` / `.pdf`) & local caches | Rebuilt from disk on demand; never stored inside synced content folders (`LeafspanSharedTests` 120/120 PASS) | Invariant satisfied: zero SQLite/FTS/index database placed in user cloud vault. |

## 2. Native File Provider Capability Matrix (Real-Device Verification Gate)

> **Policy**: Do **not** claim support for a provider merely because folder selection succeeds. Every cell marked `Pending Real-Device Test` must be validated on signed-in macOS + iOS/iPadOS hardware before marketing or shipping as supported.

| Provider | macOS (`NSOpenPanel` + Bookmark) | iOS/iPadOS (`UIDocumentPicker` Open-in-Place) | Directory Enum & Rename/Move | `.md` / `.pdf` Edit & Conflict Safety | `.leafnote` Package Atomicity | 1.2 Ship Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Local / On My Mac / iPhone / iPad** | Supported & Verified | Supported & Verified | Verified | Verified | Verified | **Shipped** |
| **iCloud Drive** | Native Apple File Provider (code path present; real-device soak pending) | Native Apple File Provider (code path present; real-device soak pending) | Placeholder-safe scan verified in unit tests | Atomic write + conflict copy verified in unit tests | Package-aware on APFS/iCloud; needs 2-device concurrent edit soak | **Experimental / Real-Device Gate** |
| **Google Drive for Desktop / iOS** | Pending Real-Device Test (Google Docs native formats excluded) | Pending Real-Device Test (verify whether folder open-in-place is writable vs copy-only) | Pending Real-Device Test | Pending Real-Device Test | High risk of file-by-file torn sync for `.leafnote` bundles | **Not Claimed in 1.2** |
| **OneDrive** | Pending Real-Device Test (macOS FileProvider domain) | Pending Real-Device Test | Pending Real-Device Test | Pending Real-Device Test | High risk of file-by-file torn sync for `.leafnote` bundles | **Not Claimed in 1.2** |
| **Dropbox** | Pending Real-Device Test (macOS FileProvider domain) | Pending Real-Device Test | Pending Real-Device Test | Pending Real-Device Test | High risk of file-by-file torn sync for `.leafnote` bundles | **Not Claimed in 1.2** |
| **Domestic / Non-FP Cloud Drives (Baidu / 115 / Quark)** | Out of Scope (no private API reverse engineering) | Copy-import only (must be explicitly labeled as Copy, never Sync) | N/A | N/A | N/A | **Excluded** |

## 3. Architectural Decision & 1.3 Deferral Plan

1. **1.2 Decision**: Keep `#50` as research-only and **do not** introduce direct OAuth/REST cloud sync engines or a second content database in 1.2.
2. **Pre-requisites Before Claiming Multi-Provider Support (1.3)**:
   - Wrap macOS canonical writes (`WorkspaceMarkdownPersistence` / `SafeFileIO`) in `NSFileCoordinator` when operating on cloud-backed volumes.
   - Add an explicit workspace availability/sync state badge (`local`, `metadata-only`, `hydrating`, `local-saved / provider sync unknown`, `conflict`, `permission revoked`) — never display "uploaded" without provider evidence.
   - Define a `.leafnote` package integrity/generation manifest check on open so partial-sync bundles fail safe into read-only recovery rather than overwriting strokes.
   - Execute the real-device matrix above across macOS + iPadOS + iPhone for iCloud Drive, Google Drive, OneDrive, and Dropbox.
