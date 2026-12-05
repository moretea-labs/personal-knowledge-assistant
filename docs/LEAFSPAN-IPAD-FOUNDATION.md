# Leafspan iPad Foundation

## Product authority

Leafspan has one product model and one feature authority. macOS and iPadOS are platform hosts, not separate products.

A feature belongs in shared code by default. Platform code is limited to:
- window and scene presentation;
- file permission and security-scoped access;
- AppKit or UIKit integration;
- touch, pointer, keyboard and menu adaptation;
- platform-specific system services.

## Code boundaries

- integrations/leafspan-shared: cross-platform domain and presentation primitives.
- integrations/pks-notes-macos: existing macOS host.
- integrations/pks-notes-ipad: thin iPadOS host.

Do not fork Markdown, search, PDF anchors, mind-map, knowledge graph, workspace, localization or design semantics into iPad-specific copies.

## Responsive layout

Do not branch on iPad model names. Resolve available width into:
- compact: one primary working surface;
- balanced: navigation plus workspace;
- expanded: navigation, content list and workspace;
- inspector beside content only when useful working width remains.

LeafspanAdaptiveLayout is the shared authority for these breakpoints.

## Interaction

- Minimum touch target: 44 pt.
- Touch is primary; pointer and hardware keyboard enhance rather than replace touch.
- Hover is never required to discover or invoke an action.
- Context actions remain available through long press, pointer and keyboard.
- Low-frequency commands belong in overflow menus instead of permanent toolbar chrome.
- Stage Manager, Split View and rotation are width-driven layout states.

## Design

Use the same semantic design system as macOS. iPad may adapt density and presentation, but must not define a second color, typography, spacing or corner-radius language.

Prefer hierarchy, spacing, material and color over decorative borders, extra cards or heavy shadows.

## Files

The selected folder remains the user's source of truth. iPad obtains access through the Files picker and a security-scoped URL, then passes that URL into shared workspace logic.

Feature code must not know whether permission came from AppKit or UIKit.

## Localization

English and Simplified Chinese ship together. Platform hosts use the same semantic copy concepts. New features must not introduce a platform-only localization model.

## Shared Markdown foundation

The first Markdown extraction is now part of the shared authority:
- document draft, baseline, dirty state and revision live in `LeafspanMarkdownDocumentState`;
- UTF-8 load/save lives in `LeafspanMarkdownFileIO`;
- Markdown edit commands and minimal replacements live in shared code, while the macOS native editor remains only an AppKit surface;
- fenced/indented code-line classification lives in `LeafspanMarkdownBlockClassifier` so editor, outline, preview and later mind-map extraction do not maintain competing Markdown semantics;
- heading/presentation primitives live in `LeafspanMarkdownParser` and `LeafspanMarkdownPresentation`;
- the iPad host consumes the shared document state and file I/O for real edit/dirty/save behavior.

The existing macOS rich renderer remains the feature reference during migration. iPad must not grow a separate rich-rendering engine; rich rendering is extracted only when the existing renderer can move behind a shared presentation boundary without regressing macOS behavior.

## Shared search and retrieval foundation

Workspace search now has one cross-platform authority in `LeafspanShared`:
- `LeafspanSearchHit` is the shared result contract for local and provider-backed retrieval;
- `LeafspanSearchIndex` owns folding, NaturalLanguage tokenization, transliteration/pinyin keys and the ASCII fast path;
- `LeafspanWorkspaceSearch` owns path/body matching, typo tolerance, pinyin matching, ranking, snippets, result limits and local/remote merge semantics;
- search file reads retain bounded byte/file/result limits and symlink containment checks instead of introducing a database or a second document index;
- search grouping, literal highlighting and Markdown section targeting are shared presentation primitives.

The macOS host now adapts its existing Quick Open entries into the shared engine, so the migration does not fork or rewrite established ranking behavior. The iPad host builds the same transient search entries from the shared workspace tree and runs the same engine with a short UI debounce. Search results open the canonical workspace document directly.

Provider transport remains a host integration boundary: external PKS/provider processes can supply `LeafspanSearchHit` values, while ranking/merging/presentation contracts stay shared. iPad must not add a second provider protocol merely to obtain feature parity.

## Shared PDF navigation and source anchors

PDF rendering remains a thin platform surface (`PDFView`/PDFKit), while navigation and source-reference semantics are shared in `LeafspanShared`:
- `LeafspanPDFSourceAnchor` owns normalized page rectangles, text fingerprints, bounded fragment encoding and strict fragment parsing;
- `LeafspanPDFPageReference` owns page extraction, anchored-reference parsing, workspace-relative Markdown link generation and quote snippets;
- `LeafspanPDFNavigationTarget` is the shared page/anchor target used to move between document links and reader state;
- `LeafspanMarkdownAnchorRequest` is the shared reverse-navigation request contract for Markdown source targets.

The shared formatter keeps workspace containment and symlink rejection intact before creating a Markdown reference. macOS now aliases its established PDF reader/citation flow to the shared contracts instead of defining them inside `PDFReaderView`. iPad uses the same reference formatter and tracks the live PDFKit page, so copied page references are compatible with the Mac reader and future Markdown-link navigation. Precise text-selection rectangles are produced by each platform's PDFKit adapter, but their validation, fingerprinting, serialization and reverse parsing must stay shared.

## Shared mind-map engine foundation

Mind maps remain a projection of Markdown rather than a second document store. The cross-platform authority now lives in `LeafspanShared`:
- `LeafspanMindMapNode` keeps the canonical Markdown line index, depth, title and session-local attached-body fingerprint;
- `LeafspanMindMapProjection` owns Markdown heading/list projection, parent/child derivation, collapsed-branch filtering, branch order, caret-to-node mapping and transient node-ID rebasing after Markdown edits;
- `LeafspanMindMapTreeLayout` owns hierarchy placement once a platform supplies measured node sizes;
- `LeafspanMindMapViewportGeometry` owns fit, center, pan/zoom anchor preservation and coordinate conversion;
- `LeafspanMindMapRenderingPolicy` owns the overview-vs-interactive threshold.

macOS now delegates its established node projection, collapse filtering, branch indices, hierarchy placement and viewport math to these shared contracts. AppKit stays responsible for font measurement and wheel capture; existing Mac rendering and editing behavior remains the surface implementation.

iPad Markdown documents can switch into a native Mind Map surface that consumes the same projection/layout/viewport engine. UIKit supplies text measurement and SwiftUI supplies touch rendering, drag-to-pan and pinch-to-zoom. Branch collapse is presentation state only and never rewrites or forks the Markdown hierarchy.

External MindNode/XMind/OPML import remains a format-adapter boundary. Do not treat those packages as a second persisted mind-map model, and do not add iPad-only hierarchy semantics for them.

## Shared mind-map editing state machine

Structural mind-map edits are now cross-platform domain behavior in `LeafspanShared`, not platform UI behavior. `LeafspanMindMapEditing` is the single writer for:
- creating a map;
- adding child and sibling nodes;
- renaming nodes;
- safe leaf deletion and confirmed subtree deletion;
- promote/demote operations;
- sibling reordering;
- subtree reparenting before/after/as-child;
- action availability derived from the current Markdown structure.

These operations always return updated Markdown (and a transient line-index outcome where selection needs to follow a moved/inserted node). They do not persist a second hierarchy or node database.

macOS keeps its existing `MindMapOutline` call surface for compatibility, but its public structural editing APIs delegate to `LeafspanMindMapEditing`. Its node drag-and-drop now also uses `LeafspanMindMapDropPlacementResolver`, so the before/child/after target-zone rule is shared with iPad. Platform-specific presentation, keyboard dispatch and text editing remain in the Mac host. The current Mac Mind Map canvas does not own a separate UndoManager; native AppKit text editing still owns its normal editor undo stack.

`LeafspanMindMapEditTransaction` is the platform-neutral undo boundary. It records only before/after Markdown, before/after selection and a semantic action. Reversal swaps those values; it never stores a second node tree. Platforms may bind that transaction to their native undo system without moving UndoManager into Shared.

On iPad, the Mind Map surface writes through the existing `LeafspanMarkdownDocumentState` binding, so dirty/save semantics remain identical to Markdown editing. Every structural action—buttons and direct drag/reparent—creates the same Shared transaction and registers it with the document view's native UndoManager. Undo/redo remains available while switching between Mind Map, reading and Markdown editing for the same document; changing or leaving the document clears that document-scoped target.

Editing controls appear only after node selection: child, sibling and rename are primary selected-node actions; move, promote/demote and destructive actions are grouped in the overflow menu. Branch deletion requires explicit confirmation. Direct node dragging uses the same three target zones as macOS: upper edge inserts before, center reparents as a child, lower edge inserts after; incompatible list/heading structure falls back to child placement. Selection and collapsed-node state are rebased through `LeafspanMindMapProjection.lineIndexMap` after every structural mutation and restored from transaction selection on undo/redo.

Action availability is cached when selection or Markdown changes rather than recomputed during pan/pinch frames. The touch rendering hot path therefore reads state only and does not repeatedly parse Markdown.

## Shared rich blocks, diagrams and export

Rich Markdown blocks are now a Shared concern rather than a Mac-only renderer detail.

`LeafspanRichBlockKind` is the single language classifier for Mermaid and display-math fences. `LeafspanMarkdownRichBlockParser` splits a Markdown document into native Markdown segments and rich blocks without converting the entire document into WebKit content. Unknown fenced code remains ordinary Markdown.

`LeafspanRichRenderHTML` owns the offline Mermaid/KaTeX HTML contract, render palette and embedded-versus-interactive behavior. The Mermaid configuration is shared across platforms, including step connectors, restrained node/border styling, transparent edge labels and `htmlLabels: false` so exported SVG keeps native text rather than losing labels through HTML foreign objects.

The Mermaid/KaTeX JavaScript, stylesheet and fonts live once in the `LeafspanShared` resource bundle. Platform targets must not keep separate copies or separate renderer configuration.

Platform hosts own only WebKit presentation and platform actions:
- macOS and iPad both load the same Shared HTML and offline resource bundle;
- iPad keeps normal Markdown in native SwiftUI and mounts WebKit only for rich blocks;
- an expanded diagram replaces only the document content region, not the entire application window;
- clipboard/share/save UI remains platform-specific.

PNG export snapshots the SVG bounds from the already-painted WebKit view. It intentionally does not ask another graphics engine to redraw Mermaid, so exported text, glyph shaping, line styles and colors match the visible diagram. SVG export reads the already-rendered SVG and uses `LeafspanDiagramExport` to add a self-contained background/style wrapper while preserving native SVG text.

The compact diagram action surface uses an ellipsis menu without a second dropdown affordance. Source/diagram switching, copy-as-code, rendered-image copy and PNG/SVG export are contextual actions; zoom, fit and actual-size controls belong to the expanded content-area view.

## Notebook-first iPad navigation

The iPad host uses a notebook-first information architecture rather than reproducing the macOS file-management chrome. This navigation is intentionally platform-specific and therefore remains in the iPad target instead of expanding Shared navigation state.

The workspace column exposes five views:
- **Recent**: openable documents ordered by actual open activity.
- **All Notes**: Markdown notes across the active workspace.
- **Favorites**: explicitly pinned openable documents.
- **Search**: the existing Shared search/retrieval engine with iPad presentation.
- **Workspace**: the full directory tree for structural browsing.

Recent and Favorites are persisted per workspace. The current implementation uses the standardized local document path as a workspace-local locator, not as a rename/move-stable document identity. Workspace refresh prunes entries whose documents no longer exist. A newly restored workspace opens Recent when history exists; otherwise it starts at All Notes so the first useful screen is never an empty history view. If cross-move stable identity becomes a product requirement, it needs an explicit workspace metadata design rather than a hidden parallel content database.

Document opening is centralized through \`IPadWorkspaceCoordinator.openDocument\`. File-tree selection, search hits, collection rows, PDF links and the title switcher all route through the same path so Recent history is derived from real navigation rather than a parallel tracking mechanism.

In single-document mode the navigation title is also a lightweight Document Switcher backed by recent documents. Split mode does not add another switcher: Primary and Companion keep their own pane titles, preserving clear context and avoiding desktop-style permanent tab chrome.

## Workspace session persistence

The Foundation V2 session store is UI recovery state, not a second document database. It is scoped by workspace and stores only recoverable interaction context:

- Primary and Companion document locators relative to the active workspace;
- per-document presentation mode, such as Markdown Read / Edit / Mind Map;
- PDF page position.

The persistence layer deliberately does **not** store undo stacks, transient selection, focused object IDs, or active Pencil strokes. A missing, renamed or moved document simply invalidates the matching locator and the session degrades to the remaining valid context.

Markdown scroll position and Mind Map viewport are not persisted yet because their current content surfaces do not expose a stable host-level viewport contract. They should join the same Document Session model when that contract exists, rather than adding view-specific UserDefaults keys.

## Unified new-document entry

The iPad workspace exposes one global New menu in the workspace chrome rather than adding creation buttons to every document surface. The first supported actions are:
- **Text Note**: asks for a name, creates a collision-safe Markdown file and opens it directly in Edit mode.
- **Mind Map**: asks for a name, creates a Markdown-backed map using the Shared Mind Map editing semantics and opens it in Mind Map mode.
- **Import**: uses the native document picker, validates that the selected file is a Leafspan-openable Markdown/PDF/image/Mind Map source, copies it into the workspace without overwriting an existing item, refreshes the workspace and opens the imported document.

New files and imports are placed beside the currently open document when that directory is inside the active workspace; otherwise they are placed at the workspace root. This keeps the operation low-cost without introducing a second folder-selection flow.

Text and Mind Map creation intentionally require one naming step on iPad today. The iPad host does not yet have the macOS anonymous-draft store, so silently generating persistent \`Untitled N.md\` files would create avoidable workspace clutter. Command-N routes to the same Text Note request path rather than implementing a separate keyboard-only flow.

Handwritten Note is deliberately not present in this menu yet. It joins the same global entry only after the Ink Host and persistence contract from P3/P4 exist.

## Ink Foundation

P3 establishes a reusable Ink substrate before any user-visible handwritten note UI is enabled. The boundary is deliberately split:

- Shared owns page/layer identifiers, normalized document coordinates, tool state, opaque payload format identifiers, storage and preview/export contracts.
- The iPad host owns PencilKit and UIKit adapters. Shared never imports PencilKit.
- Pencil input defaults to drawing while finger input remains navigation-first; this policy is explicit and can vary by document mode later.
- Ink layers are stored as opaque payloads behind a file-based package store with a small JSON manifest. This is document persistence, not a parallel content database.
- The package store does not yet define a public Leafspan handwritten-note extension or add a new `DocumentKind`; that happens only when the Handwritten Note UX is ready to become a real workspace document type.
- Preview/export is a separate renderer contract. The current iPad adapter can render PencilKit payloads to PNG/PDF for thumbnails, sharing and future Mac read-only preview.
- Undo/redo stays platform-native through the active PencilKit canvas and is not serialized into the package.

Normalized coordinates are defined in document/page space rather than screen pixels. Rotation, window resizing and PDF zoom must map through the page coordinate space so strokes never depend on the current device viewport.

P3 foundation compiling successfully does not mean handwriting UX is complete. Handwritten Note creation remains hidden until P4 provides page management, autosave/reopen, tool palette and real-device Pencil interaction.

## Platform host boundary and commands

The iPad host now owns platform-only interaction explicitly through `IPadPlatformServices`. Workspace picking, pasteboard writes, share-sheet presentation and UIKit presentation objects must stay in the iPad target; Shared models and engines must not call those APIs.

Application commands are routed with SwiftUI focused values instead of process-wide notifications. The active Markdown document exposes save, edit/read and mind-map/read actions through `IPadDocumentCommandActions`; `LeafspanIPadCommands` consumes those actions at the scene level. This keeps command availability tied to the active document state and prevents hidden global event coupling.

The iPad command surface is intentionally small:
- Command-O opens a workspace.
- Command-S saves only when the active Markdown document is dirty.
- Command-Return toggles edit/read mode.
- Command-Option-M toggles mind-map/read mode.

`IPadDocumentHost` is the document-level chrome and composition authority. Concrete document surfaces publish focused action contracts upward rather than declaring competing top-level toolbars:
- Markdown publishes save/edit/read/mind-map actions while the Host owns mode and save presentation.
- PDF publishes page navigation, study-note and page-reference actions while the Host owns their top-level presentation.
- Primary and Companion documents are both rendered through the same Document Host surface path. `IPadCompanionHost` only decides wide split versus narrow Primary/Companion switching.
- Document-level controls follow `focusedPane`; tapping either wide pane or choosing the narrow segmented pane changes which document the top toolbar operates on.
- Generic Companion selection is capability-driven. PDF keeps Study Note creation/selection as a domain shortcut, but no longer owns a private split layout.
- PDF page references and Markdown-to-PDF links route across the Host so the existing study backlink loop survives generic composition.
- Mind Map node editing, rich-block controls and future Pencil object tools remain contextual controls inside the content surface.

The iPad host does not mirror the complete macOS menu tree. Platform commands should be added only when they serve an existing core task on iPad. Toolbar actions and keyboard commands must call the same local document functions rather than duplicate state transitions.

Clipboard and sharing follow the same rule. PDF page references, rich-block source text and rendered images all route through `IPadPlatformServices`. Diagram export produces a URL, then delegates presentation to the root share sheet. Child views no longer instantiate their own activity controllers or write directly to the global pasteboard.

`NotificationCenter` remains valid inside platform adapters for native framework notifications such as PDFKit page changes, but it must not be used as an application command bus.

## Development workflow: one trunk, thin platform branches

`main` is the integration authority for Leafspan. Shared document semantics, search, Markdown, PDF anchors, Mind Map behavior, rich rendering and cross-platform state must land on `main` and compile for both macOS and iPadOS.

The macOS and iPad apps are platform hosts over the same `integrations/leafspan-shared` package. A platform worktree may use a short-lived branch for UI work, but that branch must start from the latest `main` and must not become the only home for shared product logic.

Rules:

- Shared behavior changes belong in `leafspan-shared`, not only in a platform branch.
- iPad branches are for iPad-specific shell, navigation, gestures and UIKit/SwiftUI presentation.
- macOS branches are for AppKit/window/menu/platform presentation.
- A platform branch should merge back frequently; it must not maintain a parallel copy of core state or parsers.
- Before a shared-core merge lands, both the macOS package and iPad simulator target must build against that exact shared revision.
- Worktrees are isolation tools, not separate product timelines.

The recommended iPad loop is therefore: update from latest `main` → create/reset a short-lived iPad UI branch → preview and adjust the iPad shell → merge back → repeat. New shared requirements discovered while building the shell are implemented in Shared and returned to `main`, then immediately consumed by both hosts.

## Migration order

1. Workspace and document model.
2. Markdown read/edit state.
3. Search and retrieval.
4. PDF reader and source anchors.
5. Mind-map engine and input gestures.
6. Charts and export.
7. Remaining platform-only commands.

A duplicated feature implementation is not accepted when the existing feature can instead be extracted behind shared state, protocol or model.
