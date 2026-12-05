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

- Mind Map real-GUI interaction/performance closure.
- Single chart specification feeding on-screen and PNG/PDF/SVG export to eliminate display/export drift.
- Complete Chinese/English localization.
- Shared macOS/iPadOS core for document, Markdown, search, Mind Map model/layout, chart spec and design tokens; platform-specific navigation/window interaction.
- Command Palette and keyboard-first common actions.
- Release regression and commercialization closure.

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
