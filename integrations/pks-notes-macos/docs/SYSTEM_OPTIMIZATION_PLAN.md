# Leafspan System Optimization Plan

Date: 2026-12-05  
Authority: GitHub Issue #37  
Related scopes: #45 navigation/chrome P0, #44 Bug Bash, #36 release gate, #42 deferred cross-format work.

## Product goal

Leafspan is a local-first personal knowledge workspace centered on Markdown, with PDF reading/citation and Mind Map projection integrated into one filesystem-backed workflow.

The optimization goal is not to add isolated features. It is to remove whole classes of inconsistency, state churn, and performance regressions so the existing capabilities behave like one product.

## Product rules

1. Real directories and files remain the user-facing source of truth. Do not introduce a second content database or a Vault mental model.
2. Markdown, PDF, and portable source formats remain content authorities. Mind Map remains a projection of Markdown structure.
3. Content-first native macOS presentation: minimal chrome, restrained borders, no decorative card proliferation, no visual effects without a product purpose.
4. Prefer stable structure over conditional view removal. Mode changes should update document content, not reconstruct the whole app shell.
5. UI work is accepted through preview/manual app inspection; do not expand UI-test surface merely for visual tuning.
6. Data, navigation, parsing, export, persistence, and state-machine behavior retain focused regression coverage.
7. Preserve the existing PDF → Markdown → Mind Map → PDF evidence loop and release gates.

## P0-1 — Design system convergence

### Goal

Replace page-by-page styling decisions with a small two-layer design system.

### Layers

- Raw tokens: spacing, target sizes, symbol sizes, radii, typography scales.
- Semantic tokens: primary/secondary interaction tint, hover fill, active fill, disabled opacity, chrome/content boundaries.
- Shared components consume semantic tokens.
- Feature views compose components and avoid inventing new visual constants without a documented exception.

### Initial migration targets

- document navigation controls;
- toolbar/chrome icon controls;
- sidebar icon rail;
- mode control;
- inspector/header actions;
- contextual menu triggers;
- scroll indicators;
- empty states.

### Acceptance

- equivalent controls use the same target size, icon weight, hover/active/disabled behavior;
- dark/light differences are centralized;
- common visual changes can be made in one token/component layer rather than many feature files.

## P0-2 — Stable App Shell and toolbar

### Goal

Read/Edit/Split, Mind Map, PDF, file switching, filename/path changes and chart expansion must not rebuild or visually shift the persistent workspace chrome.

### Implementation progress — 2026-12-05

- Window toolbar mode control now remains mounted through Mind Map transitions, eliminating one primary-action toolbar reflow source.
- Standalone Markdown Read / Edit / Split now shares one stable `markdownDocumentHost`.
- The host uses `AnyLayout` to change geometry while retaining Editor and Preview subtree identity.
- Hidden Editor explicitly resigns focus in Read mode so an invisible `NSTextView` cannot continue receiving keyboard input.
- Hidden Preview remains mounted but `renderEnabled = false` in Edit mode, preserving its snapshot/view identity without reparsing every draft revision.
- Dual-Markdown primary panes reuse the same host and collapse Split to Read to preserve the two-pane product rule.
- PDF Study note panes reuse the same host and collapse Split to Edit to preserve existing PDF + editable-note semantics without creating a third pane.
- Document Host lifetime is now explicitly keyed by `documentIdentity`: mode changes preserve the host, while switching to another document remounts the AppKit editor/preview subtree once so selection, scroll and undo presentation state cannot bleed across files.
- Editor position restoration uses an immediate post-render attach on stable mode switches and only falls back to an 80 ms mount wait after an identity change.
- File-switch restoration has one authority: identity change persists/detaches the old tracker; `selectedNoteChanged` restores the new document mode/position. The previous duplicate `loadingNote` and identity restoration schedules were removed.
- Heavy-surface lifecycle now follows “release the view, retain lightweight presentation state” rather than keeping every surface invisibly mounted.
- Mind Map uses a bounded session-local `MindMapPresentationStore` keyed by `documentIdentity`; leaving the map saves zoom, viewport offset and collapsed-node presentation without publishing high-frequency pan/zoom changes through `NotesWindow`.
- Returning to the same Mind Map restores zoom/viewport. Collapsed nodes restore only when the Markdown revision still matches; a changed revision discards line-based collapse IDs to avoid attaching stale IDs to different nodes.
- PDF keeps the existing complementary policy: `PDFView` may remount, while window-level `PDFReaderController` and `PDFReadingPositionStore` retain document/page presentation authority.
- The 112pt Read/Edit/Split toolbar slot now remains mounted during PDF Study. Read/Edit still control the note pane; Split stays visible but disabled because PDF + Note already consumes the two-pane budget.
- Inspector container choice is now decoupled from transient PDF Study / Mind Map internal width requirements. Ordinary single-document surfaces use one stable auxiliary threshold; only true Dual Markdown keeps the larger floor. This prevents Outline/Links from flipping between inline and sheet merely because the same document changes sub-surface.
- The document title/path toolbar keeps its two-line geometry when entering Mind Map: the window path row becomes visually hidden/non-interactive while Mind Map owns its in-surface path, rather than removing the row and changing toolbar height.
- Native install/GUI acceptance remains pending while the canonical `~/Applications/Leafspan.app` is open; source/build verification must not be reported as native GUI acceptance.

### Target structure

- Persistent App Shell:
  - sidebar;
  - workspace navigation;
  - document toolbar;
  - inspector host.
- Document Host:
  - Markdown editor;
  - Markdown reader;
  - split;
  - PDF reader;
  - Mind Map;
  - chart/content surface.

### Rules

- high-frequency toolbar actions keep stable slots;
- temporarily unavailable actions prefer disabled/visually-hidden/accessibility-hidden behavior over removal when removal would reflow neighboring controls;
- filename/path state must not move primary targets;
- content-area expansion occupies the document region, not a replacement full-window modal unless the task truly requires a modal.

## P0-3 — Unified document/navigation model

Use a directory-backed workspace with one path semantic across open/save, nested links, search, Finder reveal, copy-path, history, backlinks and export.

### Implementation progress — 2026-12-05

- Added canonical `WorkspacePathMutation` for file/folder rename and move; descendants rebase through one path rule instead of feature-local prefix logic.
- Added symmetric `WorkspacePathRemoval` for Trash so removed files cannot leave stale per-document state that later attaches to a newly created file at the same path.
- `NotesModel` now owns the successful filesystem path transaction boundary: local rename, local move and externally detected clean-note rename call one `applyPathMutation`; Trash calls one `applyPathRemoval`.
- Persistent path-keyed presentation state now follows mutations/removals: `NoteNavigationStore`, `DocumentReadingModeStore`, `DocumentEditorPositionStore`, `PDFReadingPositionStore` and legacy last-opened Markdown.
- Session navigation history rebases/removes visits and Read-mode section positions instead of leaving Back/Forward targets on stale URLs.
- The in-memory note cache and prefetch identity follow successful path mutation/removal, avoiding dead cache keys and unnecessary post-rename disk reads.
- Window-local state consumes the rare model path event: tree expanded paths/cursor/scroll anchor, pending editor/backlink/map navigation, link repair, loaded PDF, PDF capture, secondary `DocumentSession`, workbench PDF/image panes and Mind Map presentation memory.
- PDF annotations now rebase their workspace-relative sidecar keys on file/folder rename/move and are removed on Trash, preserving highlights through path changes without attaching them to unrelated future files.
- Anonymous draft suggested save folders rebase on folder rename/move and fall back to workspace root when their folder is trashed.
- Focused non-UI state regression coverage verifies folder-descendant mutation semantics, reading mode, editor position, history/Mind Map session state and PDF annotation migration/removal.
- Promoted the complete-vault scan into `WorkspaceFileIndexSnapshot`: Quick Open presentation entries and Markdown link candidates now share one generation/root identity instead of feature-local candidate sets.
- `WorkspaceFileIndexSnapshot.resolve` and `.matches` are now the resolver boundary used by link activation and backlink matching; basename ambiguity and source/root-relative precedence therefore come from the same snapshot semantics.
- The Relationships/Outgoing Links inspector no longer performs its own full `WorkspaceFiles.flatFiles(in:)` scan on every draft refresh. It parses links after the existing debounce, then resolves them against the model-owned complete index.
- Backlink scans consume the same `WorkspaceFileIndexSnapshot`; legacy `candidateIndex` call sites retain a compatibility overload while new product code no longer reads basename maps directly.
- Rename/move/copy link-repair APIs now accept `WorkspaceFileIndexSnapshot` from `NotesModel`, keeping raw `markdownFiles` / `candidateBasenames` details inside `WorkspaceLinkRelocation`.
- Focused path + resolver + relocation regression suite now passes 37/37 with zero failures.
- `WorkspaceFileIndexSnapshot` now supports deterministic in-memory `applying`, `removing`, `adding` and `copyingSubtree` transforms. Local create/rollback/Trash/rename/move/copy/image-attachment operations patch a ready complete snapshot instead of automatically forcing a second full-vault scan.
- If the complete snapshot is not ready, local mutations still invalidate/cancel the in-flight scan; this prevents an operation-before-scan-completion race from publishing stale inventory.
- Directory rename/move keeps the conservative lazy-tree refresh but can preserve the already-rebased complete flat-file snapshot, separating sidebar tree reconciliation from global inventory reconstruction.
- Added `globalFileIndexRevision` distinct from scan generation. Generation changes only when a complete scan is invalidated; revision changes for any query-visible snapshot publication/patch and is used to reject stale Search/Relationship work.
- Global index invalidation no longer clears the user's Search session. Search owns its own cancellation/reset; local workspace search retries once if the index revision changes while a detached search is running.
- Relationship warmup keys include index revision, and incoming Backlinks reload only after a ready snapshot revision publishes, keeping relationship results aligned with the current workspace candidate set.
- External FSEvents batches that only modify already-indexed regular-file contents reuse the current inventory snapshot, bump queryable-workspace revision, and skip parent-directory tree rescans. New/deleted paths, directory events and incomplete scans remain conservative structural invalidations.
- Validation checkpoint: the local incremental-snapshot stage completed a product build successfully (104.84s). After the later revision/content-only refinements, scoped `git diff --check` and `swiftc -parse` pass; final heavy build/test admission was rejected twice by Forge host `HOST_RESOURCE_PRESSURE`, so no later runtime PASS is claimed.

Long-term boundaries:

- Document Identity
- Document Session
- Link Resolver
- Workspace Index
- View State
- Export Service

These are interface/lifecycle boundaries, not a new private content format.

## P0-4 — Markdown core quality

### Implementation progress — 2026-12-05

- Added `MarkdownSemanticSnapshot`, a raw-Markdown derived snapshot keyed by `documentIdentity + draftRevision`. It contains canonical code-line flags, headings, Mind Map nodes, UTF-16 line starts, node presentations, parent-node IDs and distinct knowledge links.
- `NotesModel` now owns one single-flight semantic task/cache per active Markdown revision. Concurrent Outline, Relationships and Mind Map requests share the same detached parse; any draft mutation cancels and discards the previous revision before autosave scheduling.
- `MindMapOutline.blockCodeLineFlags` and `linkOccurrences` accept already-parsed nodes. The semantic snapshot therefore avoids rebuilding a second structural node projection for code classification and top-level link extraction.
- The right Outline inspector no longer launches its own `MarkdownOutline.headings(in:)` detached parse after the idle debounce; it reads `semantic.headings`.
- Relationships/Outgoing Links no longer separately runs `MindMapOutline.knowledgeLinks(in:)`; it reads `semantic.knowledgeLinks` before resolving links through the shared Workspace index.
- `MindMapCanvas` no longer independently recomputes nodes, line-start offsets, presentations and parent IDs for the same revision. It consumes the shared semantic snapshot and only computes stateful old→new line-index rebasing locally.
- Preview intentionally remains a separate `MarkdownPreviewSnapshot`: math and compact-PDF-link preprocessing transform the render input, so raw semantic state is not incorrectly reused as transformed MarkdownUI content.
- Write paths intentionally retain immediate canonical parsing/validation (rename/delete/rollback/link creation) rather than trusting a cached read projection.
- Added semantic equivalence regression coverage in `MarkdownOutlineTests`: shared snapshot output must match canonical direct headings/code/nodes/links/line offsets/presentations, and precomputed-node scanners must preserve legacy results.
- Validation: scoped `git diff --check` PASS and all affected Swift source/tests `swiftc -parse` PASS. Product build initially exposed and led to fixing the missing parser overloads; after that fix the build advanced to 25/31 with no compiler diagnostics but hit the 120s host timeout. A later host window completed the full P0-4 product build successfully.
- Mind Map entry no longer performs a synchronous full-document `nodes(in:)` parse merely to choose the first node. New maps, imports and ordinary Read→Map entry leave selection unresolved until the shared semantic projection is ready.
- Edit→Map no longer calls `nodeID(atUTF16Offset:in:)` on the UI entry path. The app records only the editor caret offset; `MindMapCanvas` resolves it from semantic snapshot `lineStartOffsets + nodes`.
- Initial selection is resolved by `MindMapInitialSelectionResolver` after the first projection (including anonymous drafts where both document URLs are nil): preferred caret intent → still-valid existing selection → first projected node.
- One-shot navigation intent is cleared on document change / map exit and consumed by the Canvas after projection, preventing stale offsets from leaking across documents.
- PDF Study “quote to current Mind Map node” no longer falls back to synchronous `nodes(in:)`; if selection is not ready it awaits the shared semantic snapshot and uses its first node.
- Mind Map node→Markdown reveal no longer reparses the document twice. A canonical projected node ID is carried directly into Markdown navigation; arbitrary backlink lines preserve only a UTF-16 offset for future semantic selection resolution.
- After this cleanup the App layer has exactly one deliberate direct `MindMapOutline.nodes(in: model.draft)` call: the save-then-revalidate write guard before creating a linked note. Read/navigation hot paths no longer own full-document node parsing.
- Regression: `MindMapDragTargetSafetyTests` passes 33/33 including initial selection from caret, retained valid selection and first-node fallback semantics.
- Validation checkpoints for this batch: product build PASS 59.43s; focused Mind Map regression 33/33 PASS (test build 99.30s); final incremental product build PASS 35.25s.
- Outline navigation now carries semantic provenance with the rows: `outlineSemanticKey` records the `MarkdownSemanticSnapshot.Key` that produced `outlineHeadings`.
- Clicking an outline heading no longer calls `MarkdownOutline.currentUTF16Offset(...)` against the draft and then reparses the native TextView a second time. Current identity/revision + exact row identity are validated, then the heading's snapshot-owned UTF-16 offset is used directly.
- The native editor path still verifies `textView.string == expectedSource` before moving the caret, so avoiding a heading parse does not permit an offset from a stale text buffer.
- Outline provenance is cleared whenever the rows are invalidated by document/PDF transitions; stale rows fail closed rather than attempting to self-heal through another full parse.
- Outline navigation validation: incremental product build PASS 45.82s; `MarkdownOutlineTests` 12/12 PASS, test build 37.59s.
- Editor→reader and canonical-line→preview navigation now reuse a compact raw section locator in `MarkdownSemanticSnapshot`: `rawPreviewSectionStartLines` plus the existing UTF-16 `lineStartOffsets`. The snapshot stores only integer boundaries, not duplicated Markdown section text.
- `MarkdownOutline.previewSectionStartLines` is built with the same raw `MarkdownPreviewParsing.previewSections` rules and the already-computed semantic `codeLines`; no second fenced-code scan is introduced.
- `setReadingMode` first uses the current revision's synchronous semantic cache to map the visible editor UTF-16 offset to a preview section with binary search. If the user toggles immediately after typing and the idle semantic warmup is not ready, it falls back to the previous canonical lookup, preserving behavior rather than blocking the mode switch.
- `requestMarkdownLineNavigation` uses the same cached section boundaries when available and preserves the old full-source fallback when they are not.
- The compact locator preserves the old out-of-range contract: invalid line indexes still return nil rather than falling through to the final section.
- Preview rendering remains intentionally separate because math preprocessing can change line count (for example single-line display math expands to a fenced render block). The cached raw locator preserves the existing raw navigation semantics; it is not promoted into transformed Preview content authority.
- Regression coverage compares compact cached lookup against canonical direct lookup across heading/fenced-code documents, emoji/UTF-16 offsets and >8 KB paragraph-chunked prose, including invalid line indexes.
- Validation: product build PASS 46.89s; `MarkdownOutlineTests` 13/13 PASS with 0 failures, test target build 100.56s.
- P0-4 closure audit: App/Model read-navigation paths now either use the current semantic cache or a compatibility fallback. The only remaining App-level full `MindMapOutline.nodes(in: model.draft)` call is the deliberate save-then-revalidate write guard before create-linked-note; Preview keeps its transformed render parser by design.

- converge parsing semantics used by preview, outline, Mind Map projection and navigation;
- avoid full-document work for every edit when incremental/bounded work is possible;
- preserve IME, CRLF/LF, undo/redo and atomic save correctness;
- retain document/scroll/session state when switching Read/Edit/Split;
- cache or defer expensive block rendering where appropriate.

## P0-5 — Performance governance

### Implementation progress — 2026-12-05

- Main-thread persistence audit found synchronous Markdown writes in the secondary-pane close/read/swap/promote/open-replacement paths and in explicit primary Save.
- Added `DocumentSessionPersistence` as the shared secondary-session persistence boundary. Disk writes run in detached utility work, while `DocumentSession` is marked saved only after the file path and revision are still current on the main actor.
- Secondary explicit flush now cancels **and joins** any scheduled autosave before writing the latest snapshot. This closes a stale-write race where cancelling the outer Task could not stop an already-started detached writer and the older snapshot could finish after a newer synchronous flush.
- Secondary toolbar Read/Swap/Promote/Close waits for the asynchronous flush before performing the state-changing action; controls are temporarily disabled while the flush transaction owns the session.
- `openSecondaryNote` waits for an existing dirty secondary session to flush before replacing it. App-level synchronous secondary writes in open/close/swap were removed; ordinary programmatic close relies on the mounted pane's disappear flush.
- Secondary persistence refuses to recreate a path that no longer exists. A dirty pane whose note was moved to Trash/external deletion returns unavailable instead of writing a new file at the deleted path.
- Added `NotesModel.saveAsync()` for production explicit saves. It cancels and joins a pending autosave, reuses the existing off-main named-note writer/conflict checks, and keeps flushing if a newer revision appears while the explicit save is in flight.
- Production `⌘S`, Mind Map linked-note transactions and Primary↔Secondary swap now await `saveAsync()`. No production source call to synchronous `model.save()` remains; the synchronous method is retained only as a compatibility/test API for the existing regression matrix.
- Mind Map linked-note creation preserves its transaction ordering: source save → node revalidation → create note → add link → async source save → rollback the newly-created note if the source link cannot be persisted.
- Performance audit also confirmed existing Mind Map protections: layout rebuilds already run off-main; live pan uses buffered/overscanned connector and overview surfaces; placement/connector viewport culling already uses cell-based spatial indexes. These paths are not rewritten without measurement evidence.
- Regression: `DocumentSessionPersistenceTests` verifies dirty-session persistence and that a removed note is never recreated; `ExplicitSaveAsyncTests` verifies successful explicit persistence and external-conflict preservation.
- Validation: persistence focused tests 4/4 PASS (0 failures; test build 78.56s), final product build PASS (incremental 0.54s), scoped diff/Swift parse PASS.
- Search result/progress publication is now isolated in `WorkspaceSearchPresentationState`. `hits`, `searching`, `searchStatus` and `searchFailed` are compatibility properties on `NotesModel` backed by the search-only observable object, so async result updates no longer emit `NotesModel.objectWillChange`.
- Search result rows, progress/shortcut accessory and status line are hosted under `SearchStateInvalidationHost`, which observes only `WorkspaceSearchPresentationState`; the rest of `NotesWindow` does not subscribe to derived search result churn.
- The second isolation step moved `query` itself into `WorkspaceSearchPresentationState` while keeping `NotesModel.query` as a compatibility computed property. Search task cancellation/stale-result clearing still runs through the model setter, but query edits no longer emit root `NotesModel.objectWillChange`.
- The whole Search bar is hosted under the local search-state observer and uses an explicit Binding through `NotesModel.query`; result rows and status are also locally observed. Search typing/result delivery therefore does not invalidate the document surface, toolbar or file tree.
- `SearchObservationIsolationTests` asserts zero root publications for both query mutation and derived search-state mutation. `GlobalSearchStaleQueryTests` and `SearchConcurrencyTests` preserve stale-query and race semantics.
- Search regression after full isolation: 8/8 PASS, 0 failures; product build PASS 35.30s; test target build 42.46s. The earlier test build exposed an unrelated shared-core migration compile omission in `MarkdownRichBlockTests`; adding the missing `import LeafspanShared` restored the existing test's module boundary without changing Rich Block behavior.
- Markdown editor scroll tracking now separates selection-change capture from bounds-change capture. A scroll-frame notification updates only `scrollY` using the last known selection instead of calling `NSTextView.selectedRange()` on every frame.
- Added `MarkdownVisiblePositionSampleGate` for the expensive `characterIndexForInsertion(at:)` glyph→character lookup used by the floating editor outline. Sampling now requires both at least 48 pt viewport travel and at least 80 ms since the previous sample (about 12.5 Hz maximum), while attach/restore and re-enabling outline tracking force one exact sample.
- Editor position persistence remains the existing 600 ms debounce, so restored selection/scroll semantics are unchanged. The lightweight `MarkdownOutlineScrollGate` still owns deliberate outline-activity bursts; Split/Mind Map modes keep expensive outline tracking disabled.
- Split-mode scroll synchronization now deduplicates `boundsDidChange` and `didLiveScroll` by actual source-origin movement before computing source/target ranges. Live-scroll events still bypass the 50 ms opposite-pane echo suppression so direct user input can immediately reclaim scroll ownership.
- Read Preview was audited but not speculatively rewritten: heading locations use stable content coordinates, viewport-origin preference is already quantized to 24 pt, reading position persists only section-ID transitions, and the floating outline publishes only heading transitions/deliberate scroll bursts.
- Scroll regression: `DocumentEditorPositionStoreTests` + `MarkdownScrollOutlineTests` pass 22/22; `WorkspaceChromeTests` pass 19/19. Product build PASS after editor changes and final incremental product build PASS after Split dedupe.
- Mind Map observation isolation removed the canvas's direct `@EnvironmentObject NotesModel` subscription. The canvas now receives only the selected document URL, an async semantic-snapshot provider, and the existing source-validation closure; search/index/message/root-model publications no longer directly invalidate the Mind Map canvas.
- Mind Map projection safety remains unchanged: the task key still uses document URL + revision, semantic projection still comes from the shared `MarkdownSemanticSnapshot`, and completion revalidates document/source identity before publishing projection state.
- `WindowCloseGuard` no longer uses `@ObservedObject NotesModel`. It keeps a live class reference for the window delegate and reads `confirmClosingNote()` only when close is requested, avoiding an otherwise unnecessary NSViewRepresentable subscription to every root model publication.
- Observation-isolation validation: product build PASS 42.38s; `MindMapDragTargetSafetyTests` 33/33 PASS, 0 failures; scoped Swift parse/diff checks PASS.
- External rename follow-up no longer enumerates the selected note's sibling directory on MainActor. `followExternallyRenamedCleanNote()` performs directory enumeration plus inode/device matching in a utility detached worker.
- The rename worker is cancellation-aware and stops when a second matching inode makes the result ambiguous. After it returns, MainActor revalidates selected identity, clean state, saved stamp and continued absence of the old path before publishing `WorkspacePathMutation`.
- Existing real FSEvents integration `testExternalRenameFollowsCleanOpenNoteAndRebasesNavigation` passes after the off-main scan (1/1), preserving open-note, Recent/Favorite and navigation rebasing. Final product build PASS.
- High-frequency Markdown draft publication is now isolated in `WorkspaceDocumentContentState`. `NotesModel.draft` remains the single public mutation API and save/semantic authority, but it is no longer `@Published` on the root `NotesModel`.
- The document-content state publishes `draft`, `revision`, `isDirty` and `autoSavePending` through the document-local observation boundary. The primary editor and Mind Map use an explicit Binding through `NotesModel.draft`, so all existing autosave, revision and semantic invalidation side effects remain centralized in the model setter.
- `DocumentContentInvalidationHost` now scopes per-keystroke SwiftUI invalidation to the document detail surface. Sidebar, file tree, root Chrome and unrelated workspace presentation no longer subscribe to each draft character through `NotesModel.objectWillChange`.
- Outline semantic warmup and Relationships/outgoing-link warmup were moved under the same document-content invalidation boundary. Their task IDs still track document identity/revision/index revision, so removing root draft publication does not make semantic caches stale.
- Dirty→saved PDF-backlink refresh now observes `WorkspaceDocumentContentState.isDirty` locally rather than relying on a root `NotesModel.isDirty` transition that could be skipped once draft publication is isolated.
- `autoSavePending` and `baseline` are now also non-root-published. Their UI/state effects flow through `WorkspaceDocumentContentState`; the root toolbar's save-progress slot is wrapped in `DocumentContentInvalidationHost`, while the Study/Markdown save indicators already live inside the document detail host. As a result, the first keystroke, subsequent keystrokes and dirty→saved autosave transitions no longer publish `NotesModel.objectWillChange` solely because of draft/save-cycle state.
- `DocumentContentObservationIsolationTests`: 2/2 PASS. Coverage verifies root publication isolation, document revision propagation, real opened-note dirty state, first-keystroke root publication = 0, subsequent-keystroke root publication = 0, local autosave-spinner state, disk persistence and dirty→clean transition.
- Compatibility regression before save-cycle isolation: `ExplicitSaveAsyncTests` 2/2 PASS and `SearchObservationIsolationTests` 1/1 PASS in the combined focused run (4/4 total, 0 failures; test target build 106.52s). Final save-cycle regression: `DocumentContentObservationIsolationTests` 2/2 + `ExplicitSaveAsyncTests` 2/2 = 4/4 PASS, 0 failures (test build 77.95s). Final product build PASS (incremental 0.26s).
- The focused build also exposed a pre-existing async image-import Swift type-inference omission. Adding the explicit `() -> StoredWorkspaceImageAttachment?` return type to that detached task restored compilation without changing image-import behavior.
- Relationship/backlink presentation is now isolated in `WorkspaceRelationshipPresentationState`: backlinks, backlink loading/skipped-cloud progress, related-note results/loading/error no longer publish through the root `NotesModel`. `NotesModel` retains scan/index/search authority and exposes compatibility computed façades so existing navigation and regression APIs remain unchanged.
- `InspectorPanelView` observes relationship state directly. Its existing `NotesModel` environment dependency remains for document/navigation actions, but relationship scan completion no longer requires a root-model invalidation to refresh the Inspector.
- PDF relationship consumers were given explicit local invalidation boundaries: the PDF Study toolbar linked-note control, document detail/Study note surfaces and the Quick Open/PDF-capture sheet observe `WorkspaceRelationshipPresentationState` locally. PDF citation overlays subscribe directly to `relationshipState.$backlinks` instead of relying on root `.onChange(of: model.backlinks)`.
- Relationship observation regression asserts changes to backlink/related progress and error state produce zero root `NotesModel.objectWillChange` publications while the compatibility getters immediately reflect the new values.
- Relationship behavior regression remains intact: `RelationshipGraphJourneyTests` 2/2 PASS, `WorkspaceBacklinksAvailabilityTests` 1/1 PASS, `RelationshipObservationIsolationTests` 1/1 PASS; focused total 4/4 PASS, 0 failures (test build 104.72s). Final product build PASS (incremental 0.54s); scoped diff/Swift parse PASS.
- Mind Map import I/O audit found XMind, MindNode and OPML imports reading/unpacking/parsing the selected source on MainActor after the native open panel returned. These potentially large source operations now run in a detached user-initiated worker while the security-scoped resource remains valid for the full asynchronous operation.
- Only one structured Mind Map import is allowed at a time. The import captures its workspace root and destination before background work begins, then revalidates the current root on MainActor before publishing any imported document state so a workspace switch cannot publish an old-vault import into the new vault.
- Added `WorkspaceImportedNoteWriter` as a disk-only structured-import transaction. XMind/MindNode/OPML Markdown creation, PNG/PDF attachment writes and marker replacement now run off MainActor with the same O_EXCL no-overwrite rule and rollback-on-failure behavior. Ordinary `NotesModel.newNote()` remains unchanged.
- Added `NotesModel.newImportedNoteAsync`: MainActor owns path/name/workspace validation and final index/tree/navigation publication; the detached writer owns only note/attachment disk I/O. On success the complete workspace index is patched with the note plus imported attachments before the note is loaded.
- Structured-import regression verifies attachment bytes, Markdown marker replacement, document activation and O_EXCL destination protection. `ImportedNoteAsyncTests` 2/2 PASS.
- Existing import semantics remain intact after both parse and write-path offloading: `MindMapInterchangeTests` 14/14 PASS, `MindNodePackageTests` 33 executed PASS + 4 external-sample skips, `XMindPackageTests` 16 executed PASS + 1 external-corpus skip. Final combined run: 70 tests, 5 skipped, 0 failures; test build 46.76s.
- Product build checkpoints: PASS 25.11s after off-main source parse and PASS 36.45s after the async imported-note writer. Scoped diff/Swift parse PASS.
- Async rename/copy/move paths now await `saveAsync()` when an unrelated/open source document must be persisted before the filesystem mutation. These already-async operations no longer call the synchronous compatibility save path before their index/link-relocation work.
- File-operation regression remains intact: `ExplicitSaveAsyncTests` 2/2 PASS and `RelationshipGraphJourneyTests` 2/2 PASS (focused total 4/4, 0 failures; test build 10.34s). Final product build PASS (incremental 0.46s).
- P0-5 closure audit found the remaining root `@Published` fields are low-frequency workspace/document/path/navigation state rather than per-keystroke/search/relationship presentation. The remaining synchronous `save()` contract is retained for synchronous `confirmLeavingNote()` / modal navigation compatibility and a small set of atomic legacy operations; production explicit save and already-async filesystem workflows use `saveAsync()`.
- Remaining synchronous file reads/writes are similarly bounded to low-frequency explicit compatibility/rollback/export paths. High-frequency typing, scrolling, search, relationship updates, external rename reconciliation, image import and structured Mind Map import no longer depend on those synchronous paths.
- Relationship observation was refined after the closure audit: `WorkspaceRelationshipPresentationState` remains the sole presentation publisher for backlinks / related-note results / loading state, while UI observation is limited to actual consumers. `InspectorPanelView` observes the state directly; PDF linked-note toolbar, PDF Capture relationship targets and Study-note linked-note header each use a local `RelationshipStateInvalidationHost`; PDF overlays subscribe directly to `relationshipState.$backlinks`.
- Removed two over-broad relationship subscriptions: the complete document detail no longer observes relationship state, and ordinary Quick Open / Mind Map link picker no longer re-render when backlinks or related results change. Only the PDF Capture subtree inside the shared Quick Open sheet observes relationship presentation.
- Scoped relationship changes passed `git diff --check` and `swiftc -parse` during each mutation step. Runtime `RelationshipObservationIsolationTests` could not be admitted in this follow-up because Forge returned `HOST_RESOURCE_PRESSURE: cpu_overloaded` twice; heavy verification stopped after the second refusal per governance. Do not treat this follow-up as a new runtime PASS until host headroom permits a later run.
- P0-5 is therefore closed at the architecture level. Further performance changes should require Instruments or current-build real-app evidence instead of further speculative decomposition of low-frequency state.

Engineering budgets guide investigation rather than acting as unverified current claims:

- ordinary interaction feedback: target <100 ms;
- ordinary document first content: target <200 ms;
- first search results: target <300 ms;
- Markdown and Mind Map scrolling/pan/zoom: stable frame delivery appropriate to the display.

Audit:

- broad SwiftUI invalidation and unstable view identity;
- main-thread file I/O;
- duplicate Markdown parsing;
- full-map layout/connector repaint;
- mode-driven view/session reconstruction;
- unnecessary observation propagation.

Use Instruments and real-app observation before large performance rewrites.

## P1

### Implementation progress — Diagram render/export authority

- Diagram display/export audit found three visual authorities: Mermaid display CSS in `LeafspanRichRenderHTML`, standalone SVG export CSS in `LeafspanDiagramExport`, and a duplicated private SVG serializer/style block in macOS `LeafspanRichWebBlockController`.
- Added shared `LeafspanDiagramStyle` in `integrations/leafspan-shared`. The same style generator now feeds live Mermaid HTML (scoped to `#root`) and standalone SVG export (unscoped), so node radius, strokes, edge opacity, labels, clusters, fonts and text colors no longer drift between display and SVG.
- Text rendering is now explicit in the shared style authority: Apple/system fallback font family, 13 px size, medium weight, letter spacing and theme ink fill/color. Standalone SVG therefore does not depend on the viewer's default text styling, closing the previous “exported image/SVG differs or loses text” class of failure.
- macOS removed its private `selfContainedSVGData`/export-only CSS implementation. It now reads the already-rendered SVG plus computed body background/text color from the live WebView and delegates standalone serialization to shared `LeafspanDiagramExport`.
- PNG continues to snapshot WebKit's already-painted diagram, preserving the exact glyph shaping/colors/lines visible in Leafspan.
- Added PDF export to both embedded and expanded diagram menus. PNG and PDF share one `diagramContentRect` computed from the live SVG bounds plus the same 8 pt padding; PDF uses WebKit `createPDF` on that exact crop, avoiding format-specific geometry drift.
- SVG, PNG and PDF therefore all originate from the same live Mermaid render: SVG = current DOM + shared visual spec; PNG/PDF = current WebKit paint + shared bounds.
- `MarkdownRichBlockTests` now asserts display HTML and SVG export share `LeafspanDiagramStyle`, exported SVG preserves background/text, and rich-block/math behavior remains intact. Final focused regression 5/5 PASS; test build 23.45s. Product build PASS 21.22s after PDF addition and final incremental PASS 0.25s. Scoped diff/Swift parse PASS.
- Current-build GUI export inspection remains pending because the canonical running `~/Applications/Leafspan.app` (PID 94426) cannot be force-quit or overwritten under repository policy.
- Mind Map toolbar entry now behaves as an idempotent mode selector instead of a toggle. Clicking the already-active Mind Map toolbar icon no longer exits the map and restores the previous Markdown mode (for example Edit); leaving Mind Map remains owned by the explicit Read/Edit mode controls or explicit navigation actions. Menu/keyboard command toggle semantics remain unchanged.
- Static audit confirmed the interactive connector pipeline keeps the previous layout/connector surface while semantic projection/layout refreshes; rebuilds replace the snapshot only after the detached layout result is ready. No speculative connector rewrite was added without current-build GUI evidence.
- Validation for the toolbar interaction fix: scoped diff/Swift parse PASS; Product Build PASS 55.90s. Current-build installed GUI verification remains pending because the canonical app is still running and may not be overwritten.
- Chinese/English source audit now covers all literal localization call sites. A static sweep found 735 literal language.text / AppLanguage.current.text uses and one missing Simplified Chinese key (The file index is not ready. Try again.); that key was added as 文件索引尚未准备好，请重试。. Re-running the audit reports 735 literal uses, 590 zh-Hans keys and 0 missing literal keys.
- Hard-coded SwiftUI string audit found only intentionally non-localized data/notation such as page numbers, percentages, heading levels, keyboard shortcuts, PDF, Leafspan and dynamic file paths. Auxiliary help/accessibility/placeholder/alert audits likewise found no untranslated literal UI copy beyond dynamic paths. Product Build PASS 37.97s after the localization fix. Current-build bilingual GUI inspection remains pending until the canonical app can be safely replaced.
- Shared macOS/iPadOS Markdown authority was tightened by moving ATX heading grammar/heading projection ownership to LeafspanMarkdownParser in leafspan-shared. The shared parser now accepts optional precomputed code-line flags so macOS semantic snapshots keep the P0-4 single-scan optimization.
- macOS MarkdownHeadingScanner and MarkdownOutline.headings are now compatibility adapters over the shared parser; their public/local call shape remains unchanged while heading level/title/UTF-16 offset/section-ID semantics can no longer drift from the shared core. leafspan-shared Build PASS 4.13s; macOS MarkdownOutlineTests 13/13 PASS (warm-cache test build 23.96s). The first cold focused run reached 72/78 before the 120s process limit with no diagnostics; a separate Product Build attempt was rejected before execution by HOST_RESOURCE_PRESSURE, so no additional Product Build PASS is claimed for this shared-parser slice.
- Shared-core audit confirms leafspan-shared stays platform-neutral (no AppKit/UIKit/SwiftUI imports) and is already consumed by both macOS and the existing iPad target for document state, editing, Mind Map transactions/geometry, search, navigation, design metrics and rich-block rendering. iPad currently has no Outline UI, so no artificial iPad-only consumer was added merely to increase shared-code usage.
- Cross-platform validation after the shared heading change: the existing iPad Xcode target builds successfully for a generic iOS Simulator with code signing disabled. No app was installed or launched. Mind Map audit also confirms both macOS and iPad already use shared LeafspanMindMapTreeLayout / LeafspanMindMapViewportGeometry; macOS MindMapSpatialLayout mainly owns platform visual sizing, connector bundling and spatial indexing, so those renderer-specific pieces remain platform-side.
- Added the first Command Palette slice on macOS. Cmd-Shift-P opens a lightweight action search surface distinct from Cmd-P file Quick Open. The palette owns only searchable command IDs/title/icon/shortcut/keywords; execution routes back through NotesWindow and existing document/mode/search/save state machines rather than duplicating business logic.
- Initial palette commands cover New Note, New Folder, New Mind Map, Quick Open, Search Workspace, Find in Current File, Save Markdown, Read, Edit, Mind Map, Outline/Node Details, Relationships and Reveal Current File. Availability is derived from the same active-document/inspector conditions used by existing controls; Outline/Node Details is hidden when there is no real inspector content.
- Palette supports mouse hover selection, Up/Down, Return, Escape, localized search and bilingual keywords. Cmd-Shift-P was verified not to conflict with existing shortcuts. Localization coverage after the palette additions remains complete: 749 literal localization uses, 599 zh-Hans keys, 0 missing literal keys.
- Command Palette validation: scoped diff/Swift parse PASS; Product Build PASS 46.15s for the initial slice and PASS 40.59s after availability refinement. Current-build visual inspection remains pending until the canonical installed app can be safely replaced.
- Command Palette second slice adds Back/Forward, Global Search, Settings and Show/Hide Markdown Toolbar. Back/Forward use the existing DocumentNavigationHistory authority and only appear when navigation is available; Global Search calls the existing GlobalSearchController; Settings uses SwiftUI's native openSettings action; toolbar visibility toggles the existing LeafspanShowMarkdownToolbar AppStorage. Product Build PASS 25.16s. Localization verifier remains PASS with 599 zh-Hans keys and all literal lookups covered. A duplicate Show/Hide Markdown Toolbar dictionary entry introduced during this slice was caught by explicit duplicate-key audit and removed before build; final duplicate localization key count is 0.
- Command Palette final scope adds Add Workspace and Split mode. Add Workspace reuses the existing workspace chooser and Cmd-O authority. Split reuses the existing ReadingMode state machine and Cmd-2 shortcut, and is omitted while PDF Study is active because the product intentionally disallows a third pane there. Scoped diff/Swift parse PASS; duplicate localization key audit remains 0; Product Build PASS 41.68s. Command Palette source implementation is now considered complete; installed-build visual/interaction acceptance remains pending.
- Bug Bash SEARCH-12 source hardening: shared search target resolution now treats the result snippet as the primary disambiguator before the broad query inside the same heading scope, so repeated query text can land on the intended occurrence. If neither heading provenance, snippet nor query survives in the current document, target resolution now returns nil instead of falling back to the first section; a still-valid heading path remains a safe coarse fallback. Added two pure regressions for repeated-query disambiguation and stale-result no-jump behavior. GlobalSearchFeatureTests 48/48 PASS; Product Build PASS 0.75s. GUI-only highlight/next/previous acceptance remains part of #44 and is not claimed here.
- Bug Bash MD-13 production-path evidence was extended after the async save refactor. The existing external move/delete journey now validates both legacy synchronous save and production saveAsync: neither path recreates a stale source path, externally moved content remains untouched, the dirty draft stays resident, and Save Draft Copy still recovers the draft inside the workspace. WorkspaceExternalDeletionTests 1/1 PASS (warm test build 4.56s). No production save logic changed because saveAsync already routes through the same fail-closed workspace/stamp guard.
- Portable Bug Bash performance evidence on the current source (fixture-only, not installed-app P95): a 1,000-top-level-folder workspace with one nested Markdown file per folder completed the initial shallow root refresh in 0.044627458s while leaving descendants unloaded and the global full index cold; test 1/1 PASS. A separate 1,000-file CJK filename/pinyin workspace search completed cold in 0.495616166s and warm in 0.093604041s, returned the expected 50 filename hits and read 0 Markdown bodies; test 1/1 PASS. These values are recorded only as repeatable portable evidence for PERF-02/PERF-05 architecture behavior and must not be reported as GUI launch/search P50/P95.
- Bug Bash PERF-08 controlled-failure portable evidence on current HEAD 71abc33718df2fcf3fed2721224c0642120e0d02: PDFReaderOpeningTests 4/4 PASS including corrupt-PDF -> repaired-file retry; ExplicitSaveAsyncTests + WorkspaceBookmarkRecoveryTests + WorkspaceExternalConflictRecoveryTests 5/5 PASS covering successful async save, external conflict preservation, unavailable-workspace fail-closed and recoverable dual versions; dataless EmbeddedPKSLibrary cases 3/3 PASS confirming placeholder/root/subdirectory deferral does not read/purge/finalize stale indexes. Current Product Build PASS 50.26s. SearchConcurrencyTests initially timed out twice during main-target compilation before test execution. After the current-head test bundle was subsequently built by other focused suites, the suite was executed with --skip-build and passed 5/5, covering workspace-change cancellation, query clear cancellation, superseded-query stale callback rejection, provider fallback and early local-result publication. Portable/source PERF-08 is therefore green; real iCloud File Provider interruption/retry and installed-GUI recovery presentation remain dedicated acceptance gates.
- Bug Bash FILE-09 source/persistence subset is green on the current worktree: DocumentSessionPersistenceTests 2/2 plus four restore/draft tests 4/4 = 6/6 PASS. Coverage includes secondary-session flush, removed-secondary fail-closed, anonymous-draft abnormal-exit restore, retryable automatic-restore failure, stale last-opened path cleanup and same-workspace existence validation. Native App quit/relaunch/window restoration remains GUI acceptance.
- Bug Bash JNY-01 source/integration isolation now covers same-relative-path notes across two Vaults: dirty-note authority stays with the original Vault, search terms never cross roots, Recent reloads per root, and returning to the first Vault restores its own Recent/search authority. VaultSwitchDirtyNoteSafetyTests 2/2 PASS. Native GUI workspace-switch presentation remains pending.
- Bug Bash JNY-06 file-drop safety is green: MarkdownFileDropSafetyTests 4/4 PASS for dirty-draft insertion, stale-target rejection, navigation race rejection and Finder cancel→retry without moving the source file. MAP-12/JNY-04 Markdown-owned citation journeys also pass 4/4 across native PDF drop, Mind Map reparent, save/reopen and exact PDF anchor return. GUI pointer/visual acceptance remains pending.
- Previously blocked validation debt is now clear under recovered host headroom: MindMapDragTargetSafetyTests 33/33 PASS and RelationshipObservationIsolationTests 1/1 PASS (34/34 total, 0 failures; warm test build 0.37s). This runtime evidence covers the local Mind Map drop-target refactor and relationship presentation isolation that had earlier been static-only due HOST_RESOURCE_PRESSURE.
- Mind Map drag-hover state was moved from the canvas-level dropTargetID into a node-local MindMapNodeDropTargetModifier. Native node-drag and external PDF/file drop cues now mutate only the hovered node's local state. The committed drop still owns the same payload/session/revision validation and Markdown move/link mutation, but pointer movement across candidate nodes no longer invalidates the parent MindMapCanvas, connector surface and all node cards. The former global dropTargetID rebase/clear/highlight authority was removed. Scoped diff/Swift parse PASS; Product Build PASS 52.31s. Installed-GUI drag performance and connector continuity remain to be inspected on the current build once the canonical running app can be safely replaced.

- Mind Map real-GUI interaction/performance closure.
- Diagram/chart export authority should continue from real implemented renderers. Current code has Mermaid/diagram rendering but no separate chart renderer/specification; do not invent a parallel chart subsystem unless a concrete chart feature requires it.
- Complete Chinese/English localization: source-level literal coverage is closed; current-build bilingual GUI inspection remains.
- Shared macOS/iPadOS core for document, Markdown, search, Mind Map model/layout, diagram spec and design tokens; platform-specific navigation/window interaction. Continue extracting only proven duplicate pure logic.
- Command Palette and keyboard-first common actions: first macOS slice is implemented and source/build validated; current-build visual acceptance remains.
- Release regression and commercialization closure: current-source local preflight verifies version/bundle/product-ID/fixture type, App Store entitlements syntax, localization coverage, selected app icon, package-script syntax and ProAccess 4/4. Exact-frozen-HEAD signed packaging, installed-GUI acceptance, StoreKit host/Sandbox journeys, current ASC build association, App Review details and IAP review screenshot remain #36 gates; no upload/submission/publication is authorized.

## P2

Issue #42 cross-format diagram/draw.io expansion remains deferred and does not block V1.

## Delivery order

1. Establish this document and #37 execution authority.
2. Protect current dirty work; never reset/stash/overwrite unowned changes.
3. Add Design System foundation on non-conflicting paths.
4. Migrate stable clean consumers first.
5. After current chrome/editor dirty work is reconciled, migrate the high-value shared chrome/components.
6. Then execute App Shell/state and performance batches.
7. For each batch: implementation → focused verification/build → native preview/manual inspection for UI → issue evidence.
8. #36 remains the release gate. This plan does not authorize upload/submission/publication.

## Current execution note

At plan start, canonical Mac `main` was at `dd02a898333e68a4461ae1d1a1ec317c3cf6ac50`, matching `origin/main`. The working tree already contained in-progress changes across Chrome, Markdown, Mind Map, scrollbar and localization work. The first implementation slice therefore deliberately uses new Design System files plus clean consumers and does not touch those dirty paths.
