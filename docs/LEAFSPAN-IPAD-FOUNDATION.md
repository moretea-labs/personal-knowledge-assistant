# Leafspan iPad Architecture & Design Spec

## Product Authority

Leafspan shares one product model across macOS and iPadOS:
- `integrations/leafspan-shared`: cross-platform domain, workspace scanning, Markdown state & parser, search/retrieval, PDF navigation/anchors, Mind Map projection/editing, and Ink package persistence (`LeafspanInkPackageStore`).
- `integrations/pks-notes-ipad`: thin iPadOS host owning SwiftUI/UIKit presentation, PencilKit adapters, security-scoped file access, keyboard commands, and iPad-native touch chrome.

The selected folder in Files / iCloud Drive remains the single source of truth. No parallel content database is introduced.

## Visual Language & Chrome Discipline

Leafspan iPad adopts a **Quiet Editorial Studio** design language unified with macOS:
- **10 Reading Themes (`IPadThemePreset`)**: `Paper` (default), `Warm`, `System`, `Midnight`, `Graphite`, `Nord`, `Catppuccin`, `Tokyo Night`, `Obsidian`, `Solarized` — with adaptive Light/Dark pairs and `Sans / Serif / Rounded` + `Compact / Comfortable / Large` typography settings via the `Aa` appearance popover.
- **Restrained Top-Bar Chrome**:
  - Sidebar top bar: strictly `+` (Unified New Menu: Text Note `⌘N`, Handwritten Note, Mind Map, Import File…) and `···` (Quick Open `⌘K`, Refresh, Switch Workspace…), paired with an inline search bar and a clean 3-segment `All | Recent | Favorites` scope bar.
  - Document top bar: Leading Focus toggle; Centered 3-tab mode capsule (`Read | Edit | Mind Map`) for Markdown; Trailing `Aa` appearance popover and `···` document overflow menu (Companion split, Document Info & Backlinks, Share) plus contextual Outline popover when headings exist.
- **Floating Frosted-Glass Chrome (`IPadFloatingGlassPill`)**: Used strictly for genuine floating controls over content canvases (PDF bottom pagination/citation/Dark Comfort pill, Markdown edit quick-insert bar, Mind Map zoom/edit docks, and Handwritten Note Pencil tool & page docks).

## Core Surfaces

- **Editorial Markdown (`IPadEditorialMarkdownReader`)**: Block-level rendering (H1–H4 hierarchy with outline jump anchors, lexical syntax-highlighted code cards with 1-tap copy, Callouts, tables, interactive task checkboxes, `[[WikiLink]]` navigation, and Mermaid/LaTeX rich blocks). Side-by-side Split Edit/Preview is available via `⌘\`.
- **PDF & Companion Split (`IPadCompanionHost` + `IPadDocumentHost`)**: Capability-driven generic Primary + Companion split with draggable divider (`0.30...0.72`, persisted ratio, double-tap 50/50 reset), PDF Dark Comfort filter, and bidirectional PDF ↔ Markdown page references.
- **Mind Map Studio**: Markdown-projected interactive canvas with dot-grid backdrop, branch-colored Bezier curves, touch pan/pinch-zoom, drag-to-reparent, and native Undo/Redo.
- **Handwritten Note Studio (`.leafnote`)**: First-class `.handwritten` package backed by `LeafspanInkPackageStore` and `IPadPencilKitInkCanvas`, supporting multi-page notebooks, paper templates (Dot Grid / Lined / Grid / Blank), Pencil/Highlighter/Eraser/Lasso tools, optional finger drawing, debounced autosave, and PNG export.

## Session Persistence & Platform Commands

- `IPadWorkspaceFoundationState` persists recoverable per-workspace context (Primary/Companion documents, Markdown presentation mode, PDF page) using **workspace-relative locators** and degrades safely when files are renamed, moved, or deleted.
- Keyboard commands route through SwiftUI focused values (`IPadPlatformServices`): `⌘N` New Note, `⌘O` Open Workspace, `⌘K` Quick Open, `⌘S` Save, `⌘↩` Edit/Read, `⌘\` Split/Read, `⌘⌥M` Mind Map/Read.
