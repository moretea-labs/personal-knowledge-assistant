# Leafspan iPad Feature Lifecycle Checklist & Architecture Plan

> Systematic verification contract for `integrations/pks-notes-ipad` and `integrations/leafspan-shared`.
> Every write-capable feature must close the full loop:
> **Create -> Read/List -> Update/Edit -> Undo/Redo -> Delete/Cleanup -> Persist/Flush -> Cross-Surface Sync**.

## 1. Cross-Cutting Lifecycle Rules (Applies to Every Module)

1. **Single Source of Truth & Derived-State Sync**:
   - File mutations (`create`, `rename`, `move`, `duplicate`, `delete`) must update `documents`, `openTabs`, `selectedDocument`, `favoriteLocators`, `recentPaths`, `IPadWorkspaceFoundationState` sessions/companion bindings, PDF study-note links, `IPadShelfThumbnailCache`, and the search index together.
2. **Symmetric CRUD & Undo/Redo**:
   - Every creation/addition must have an accessible edit/modify path, delete/remove path, and Undo/Redo recovery where editing occurs.
3. **Persistence Safety**:
   - Debounced saves must flush on page switch, document switch (`onDisappear`), and app backgrounding (`scenePhase == .background`).
   - Disk write errors must surface user-visible feedback instead of silent failure.
4. **Excalidraw-Style Visual Consistency**:
   - Handwritten flowchart nodes, connectors, hachure fills, arrowheads, and handwritten fonts must render identically across live canvas, PNG/PDF export, page thumbnails, and Library Hub covers.

---

## 2. Module-by-Module Checklist

### A. Workspace & File Management (`IPadWorkspaceCoordinator`, `IPadLibraryHubView`, `LeafspanIPadRootView`, `IPadDocumentHost`)
- [x] Create Note / Handwritten Note / Mind Map / Folder / Import File in root or current subfolder
- [x] Reset transient creation parent directory (`newFolderParentURL`) after create/cancel so keyboard shortcuts (`⌘N`, `⌘⇧H`) do not leak stale folder targets
- [x] Default title fallback for `createNewMindMap` (consistent with Note / Folder / Handwritten)
- [x] `renameDocument`: preserve file extension even when the new name contains dots (e.g. `Notes v1.2` keeps `.pdf` / `.leafnote`)
- [x] `renameDocument` / `moveDocument` / `deleteDocument`:
  - [x] Migrate/prune `favoriteLocators` (including descendants when renaming/moving/deleting a folder)
  - [x] Migrate/prune `recentPaths` (including descendants)
  - [x] Migrate/prune `IPadWorkspaceFoundationState` sessions, `primaryDocumentID`, and `companionDocumentID`
  - [x] Migrate/prune PDF study-note preferences (`leafspan.ipad.study-note.<path>`)
  - [x] Update or close affected `openTabs` (including files inside a renamed/moved/deleted folder)
  - [x] Invalidate old & new `IPadShelfThumbnailCache` entries
- [x] Folder actions: Move folder (with cycle guard) and clear item-count warning when deleting non-empty folders
- [x] `ExternalMindMapImportView.importAsMarkdown`: register created file synchronously via `applyLocalInsert` before selecting
- [x] Internal Markdown links to `file.pdf#page=N`: parse `LeafspanPDFNavigationTarget` and open PDF directly at target page

### B. PDF Reading, Annotations & Ink (`PDFFilePreview`, `PDFKitReader`)
- [x] **Highlight / Underline / StrikeOut**:
  - [x] Add from text selection with 4 colors; remember last used markup style & color for 1-tap primary button
  - [x] Tap existing markup on page -> visual highlight ring + contextual bar (recolor, edit comment/note, quote to note, copy, remove)
  - [x] Recolor and note edits push onto Undo/Redo stack
- [x] **PDF Sticky Text Note Annotations (`PDFAnnotationSubtype.text`)**:
  - [x] Add note annotation at current page center / tap location with editable text
  - [x] Tap existing note annotation -> view/edit text, change color, delete
- [x] **PDF Ink Freehand Markup (`PKCanvasView` -> `PDFAnnotationSubtype.ink`)**:
  - [x] Smooth quadratic Bezier stroke conversion (instead of jagged linear segments)
  - [x] Pen / Marker / Eraser tools (Eraser removes tapped/intersected Ink annotations with Undo/Redo)
  - [x] Apple Pencil Only toggle (`Pencil Only` vs `Finger + Pencil`) so fingers can scroll/zoom PDF without leaving Ink mode
  - [x] Tap existing Ink annotation in browse mode -> dedicated Ink bar (recolor, stroke width, remove — no highlight alpha corruption)
- [x] **Undo / Redo & Highlights Inspector**:
  - [x] Full `pdfUndoStack` + `pdfRedoStack` covering add, remove, recolor, note text edit, ink edit, and clear page ink (`⌘Z` / `⇧⌘Z`)
  - [x] Highlights/Annotations popover shows type badge (Highlight / Underline / StrikeOut / Note), note comment, jump-to-page, quote-to-note, delete, and Copy All
- [x] **Persistence & Study Note Sync**:
  - [x] Debounced write + flush on `onDisappear` and `scenePhase == .background`
  - [x] Surface write errors visibly to user; refresh `IPadPDFDocumentMemoryCache` cleanly
  - [x] Quote-to-Note supports quick-creating/choosing a Study Note if none is linked yet

### C. Handwritten Notes & Excalidraw-Style Flowchart (`IPadHandwrittenNoteView`, `IPadCanvasDiagramOverlay`, `SketchGeometry`, `InkModel`)
- [x] **Excalidraw Visual Style & Fonts (`LeafspanShared`)**:
  - [x] RoughJS-inspired dual-pass Bezier bowing + subtle corner overshoot for rectangle, rounded, diamond, ellipse, sticky, and connectors
  - [x] Hand-drawn arrowheads (`arrowheadStrokes`)
  - [x] Excalidraw fill styles: `hachure` (diagonal hand-drawn hatch lines), `crossHatch`, and `solid`
  - [x] Roughness tiers (`architect` / `artist` / `cartoonist`) and classic Excalidraw stroke/fill palette
  - [x] Font family support: `handwritten` (hand-drawn Latin + CJK Kaiti cascade), `sans`, `code` across live canvas, PNG/PDF export, and thumbnails
- [x] **Flowchart CRUD & Direct Manipulation**:
  - [x] Create shape from menu or double-tap empty canvas in Shape Select mode
  - [x] Tap node -> floating bar (edit text, palette swatches, fill style, font style, connect arrows, duplicate, delete)
  - [x] Tap connector path/midpoint directly (even without a label) to edit style, label, font, reverse, or delete
  - [x] Resize handle, snap alignment guides, auto-arrange, align center column, copy as Mermaid
- [x] **Multi-Page, Undo/Redo & Persistence Integrity**:
  - [x] Fix `performUnifiedUndo` / `Redo` async flag race with `PKCanvasView`
  - [x] `duplicatePage` preserves connector labels and all node/connector Excalidraw style properties
  - [x] `deletePage` confirms when page has content and clears stale selection/undo history
  - [x] `IPadHandwrittenPageThumb` cache key reflects full page state (ink + node titles/positions/styles + connectors)
  - [x] Persist errors surface visibly; flush on page switch, disappear, and backgrounding

### D. Shared Kernel Architecture (`LeafspanShared` — iPad & macOS 共用内核)
- [x] **`CanvasDiagramCore.swift`**: Unified `LeafspanDiagramPalette`, `LeafspanDiagramLayoutEngine` (`edgeAnchor`, `autoArrangeVertically`, `alignCenterX`, `recenterNodes`), `LeafspanDiagramExporter.mermaid(...)`, and `LeafspanDiagramMutator` (`addNode`, `duplicateNode`, `addConnectedStep`, `connectNodes`, `deleteNode`, `disconnectNode`, `reverseConnector`, `duplicatePage`, `deletePage`)
- [x] **`SketchRendererCore.swift`**: Cross-platform (`CoreGraphics` + `CoreText` + `SwiftUI`) `LeafspanSketchFont` (Latin + CJK handwritten cascade, sans, code, `CTFramesetter` measurement), `LeafspanSketchOutlineShape`, `LeafspanSketchHachureShape`, `LeafspanDiamondShape`, `LeafspanDiagramPalette.color(fromHex:)`, and `LeafspanSketchCGContextRenderer.drawDiagram(...)`
- [x] **`WorkspacePathUtilities.swift`**: Unified `LeafspanWorkspacePathUtilities` (descendant checks, cascade URL/path/locator rebasing, extension-safe `sanitizedRenameFilename`, unique create/duplicate URL generation), `LeafspanBacklinkScanner`, and `LeafspanHandwrittenStarterTemplate`
- [x] **Platform Adoption**: Both `pks-notes-ipad` (`IPadHandwrittenNoteView`, `IPadCanvasDiagramOverlay`, `IPadShelfThumbnailCache`, `IPadWorkspaceCoordinator`) and `pks-notes-macos` (`LeafnoteCanvasView`) consume `LeafspanShared` without duplicate local layout, export, sketch rendering, or path logic
