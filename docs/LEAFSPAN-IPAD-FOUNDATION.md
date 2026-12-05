# Leafspan iPad Foundation Architecture

> Current-state specification for `integrations/pks-notes-ipad` and its shared core `integrations/leafspan-shared`.

## 1. Two-Level iPad-Native Information Architecture

Leafspan iPad follows a two-level **Library Hub → Full-Screen Studio** model (inspired by PDF Expert and Goodnotes):

- **Level 1 — Library & Function Hub (`IPadLibraryHubView`)**:
  - Left category rail (`All Files`, `Recent`, `Favorites`, `Notes`, `Handwritten`, `PDFs`, `Mind Maps`), workspace switcher, Quick Open (`⌘K`), refresh, and `Aa` appearance control.
  - Main shelf with Grid / List toggle, Name / Modified / Type sorting, folder drill-down with interactive breadcrumbs, search pill, and `+ New` menu.
  - Asynchronous, memory-bounded `IPadShelfThumbnailCache` renders real Page-1 PDF covers, `.leafnote` ink + vector flowchart thumbnails, downsampled image previews, and head-only (768B) Markdown excerpts.
- **Level 2 — Full-Screen Document Studio (`IPadDocumentHost`)**:
  - Owns 100% of the iPad screen for distraction-free reading, Markdown editing, PDF study, Apple Pencil handwriting, and Mind Maps.
  - Leading `< Library` (`⌘[`) back button; automatic ultra-quiet open-tabs strip appears only when 2+ documents are open (up to 8 active tabs).
  - Generic resizable Companion split (`IPadCompanionHost`) for side-by-side reference or MD + Sketch co-editing.

## 2. Unified `.leafnote` Package (Handwritten + Infinite Canvas + Vector Flowcharts)

Defined in `LeafspanShared/InkModel.swift` and persisted via `LeafspanInkPackageStore`:

- **Canvas Modes**:
  - **Paged Notebook (`.paged`)**: Exact paper aspect ratios (`A4`, `A3`, `B5`, `16:9`) in Portrait or Landscape with Blank, Lined, Grid, and Dot Grid templates, multi-page management, and PNG/PDF export.
  - **Infinite Canvas (`.infinite`)**: `4800 × 3600` virtual zoomable/pannable studio board (`0.25x–5x`) with one-tap viewport centering.
- **Vector Flowchart Layer**: Backward-compatible `nodes` (`rectangle`, `rounded`, `diamond`, `sticky`) and `connectors` (curved arrow links) coexist seamlessly with PencilKit ink in `document.json`.

## 3. Standard-Compatible Markdown ↔ `.leafnote` Linking

- Standard Markdown / Obsidian syntax (`![[Sketch.leafnote]]`, `![[Sketch.leafnote#page-2|Caption]]`, `![Caption](./Sketch.leafnote)`) keeps `.md` files 100% portable across external editors.
- Inside Leafspan, `IPadEditorialMarkdownReader` renders inline interactive preview cards with live-refreshing thumbnails and one-tap **Open** / **Split Edit** actions.
- The Markdown editor quick-insert bar includes a one-tap **Insert Sketch** button that creates a companion `.leafnote`, inserts the standard link, and opens it side-by-side.

## 4. Performance & File-Access Guarantees

- **Direct-first reading with iCloud fallback (`IPadCoordinatedFileReader`)**: Local files read directly in `<1ms`; `NSFileCoordinator` and `startDownloadingUbiquitousItem` are invoked only for evicted cloud placeholders.
- **Two-phase progressive workspace scanning**: Top-level directory renders immediately; recursive traversal (capped at depth 8, skipping build/vendor directories) and pinyin search indexing run off `@MainActor`.
- **Zero per-frame theme allocations**: `IPadThemePreset` statically caches all 10 theme palettes; `IPadEditorialMarkdownReader` uses a flattened `LazyVStack` item array.
