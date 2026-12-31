# Leafspan UI/UX & Theme Craft Optimization Plan

Date: 2026-12-30
Owner: Autonomous Product Progression (`product-builder` / `product-dev`) + User Review
Scope: macOS (`integrations/pks-notes-macos`), iPadOS (`integrations/pks-notes-ipad`), Shared Theme Spec (`integrations/leafspan-shared`)

## Goal

Elevate Leafspan from a clean engineering-oriented note tool to a **promotion-ready flagship macOS & iPadOS knowledge studio** whose default screens and built-in themes immediately stand out in App Store screenshots, V2EX showcases, and short-form videos.

---

## Track A: Typora-Caliber Built-In Themes & Theme Gallery (P0)

### Current Gap
- `NotesTheme.swift` already defines 11 presets (`leafspan`, `system`, `paper`, `warm`, `midnight`, `graphite`, `nord`, `catppuccin`, `tokyoNight`, `obsidian`, `solarized`) and `CommunityTheme.swift` defines `.leafspan-theme` v2 JSON packages.
- However, current built-in themes mainly swap 4 base colors (`canvas`, `ink`, `codeBackground`, `link`) and basic `Font.Design`, leaving headings, blockquotes, tables, inline code, list markers, and sidebar chrome feeling too uniform and generic.

### Target Architecture & Deliverables

1. **Rich Editorial Theme Tokens** (`NotesTheme.swift`, `IPadTheme.swift`, backward-compatible extension to `LeafspanCommunityTheme`)
   - Add semantic surface & ornament tokens with clean defaults so existing v2 `.leafspan-theme` files remain 100% valid:
     - `headingColor`, `mutedInk`, `headingStyle` (`.clean`, `.underlinedH1H2`, `.accentBarH2`, `.editorialSerif`)
     - `blockquoteBackground`, `blockquoteBorderColor`
     - `tableHeaderBackground`, `tableBorderColor`, `tableStripeBackground`
     - `inlineCodeTint`, `inlineCodeBorder`
     - `listMarkerColor`, `linkUnderlinePolicy` (`.hoverOnly`, `.subtle`, `.always`)
     - `sidebarSurface`, `sidebarSelectionFill`, `activePillFill`

2. **Curated Signature Built-In Themes (Light + Dark Tuned, macOS + iPadOS Parity)**
   Focus on making 6–8 flagship themes unmistakably distinct and screenshot-worthy:
   - **Leafspan Studio (Default)**: Warm ivory paper (`#F7F3EE` / `#1F1B18`), terracotta-walnut accent (`#A65E33` / `#E8B18C`), serif headings + crisp sans body, soft warm-tinted blockquotes, hover-only link underlines, harmonized warm chrome.
   - **Newsprint (Editorial)**: Archival off-white paper, classic serif reading rhythm, hairline H1/H2 rules, italic pull-quotes, quiet charcoal ink.
   - **Lapis (Study & Tech)**: Porcelain white canvas, deep indigo-blue H2 accent bar / heading color, refined code & callout tinting—tailored for Chinese/English technical study notes (inspired by Typora Lapis).
   - **Matcha / Forest Study**: Low-glare botanical sage & warm parchment palette designed for long PDF + Markdown reading sessions.
   - **Vue / Mint Clean**: Bright modern documentation feel with emerald accents, sharp code cards, and airy tables.
   - **Nord Frost / Catppuccin / Tokyo Night (Upgraded)**: Upgrade existing developer themes from flat 4-color swaps to full sidebar/toolbar/blockquote/table/code-card harmony.

3. **Typora-Parity Theme Engine & `.leafspan-theme` v3 Spec (Backward-Compatible with v2)**
   Leafspan renders natively with SwiftUI + `MarkdownUI` + AppKit `NSTextView` (not Electron/WebView), so arbitrary CSS selectors/animations/`@font-face` rules cannot run directly without sacrificing native performance and Apple Pencil parity. Instead, deliver full Typora-caliber typographic control through a clean four-stage native architecture:

   - **Stage A1 — Unhardcode Default Live Editor (`LiveMarkdownTextStyler.swift`) [P0]**
     - Remove hardcoded heading scales (`1.65 / 1.38 / 1.20 / 1.10 / 1.03`), hardcoded heading vertical margins (`10 / 8 / 6`), and uniform heading font family/color in `MacLiveMarkdownStyler`.
     - Drive Live Editor directly from `NotesTheme` / `LeafspanCommunityTheme`: `heading1/2/3` ratios, `headingSpacing`, `headingDesign`, `headingColor`, `heading2RuleStyle` (`.none`, `.underlined`, `.accentBar`), `blockquoteBackground`, `blockquoteBorderColor`, `letterSpacing` (`kern`), and calm internal-link styling.
     - Keep `LiveMarkdownNSTextView` rendering crisp without layout jitter on selection reveal.

   - **Stage A2 — Extend `.leafspan-theme` v3 Schema (`CommunityTheme.swift` + `leafspan-theme.schema.json`) [P0]**
     - Keep existing v2 `.leafspan-theme` files 100% readable via optional fields with sane defaults:
       - **Typography (extended)**: `headingFontName?`, `bodyFontName?`, `codeFontName?` (optional local font family names with graceful fallback to system `fontDesign`), `headingLetterSpacing?` (`kern`, e.g., `-0.02...0.12 em`), `bodyLetterSpacing?`, `heading1Alignment?` (`leading` / `center`), `headingWeights?` (`h1`, `h2`, `h3` independent weights), `heading4/5/6?` ratios.
       - **Headings & Ornaments**: `headingColor?` (`ColorPair`), `heading1RuleStyle?` (`none` / `underlined`), `heading2RuleStyle?` (`none` / `underlined` / `accentBar`), `headingRuleColor?` (`ColorPair`).
       - **Block Surfaces**: `blockquoteBackground?`, `blockquoteBorderColor?`, `blockquoteCornerRadius?`, `inlineCodeColor?`, `inlineCodeBorder?`, `tableHeaderBackground?`, `tableStripeBackground?`, `tableBorderColor?`, `horizontalRuleColor?`, `listMarkerColor?`, `linkUnderlinePolicy?` (`none` / `hoverOnly` / `subtle` / `always`).
     - Update WCAG validation rules so every optional text/surface color pair remains readable in both Light & Dark modes.

   - **Stage A3 — Full iPadOS Theme Parity (`IPadTheme.swift`) [P1]**
     - Stop ignoring typography/block tokens on iPadOS: replace hardcoded `headingFont(level:)` offsets (`+12 / +6.5 / +3 / +1`) with the active theme's `heading1/2/3` ratios, `headingWeight`, `headingDesign` / optional font names, `headingColor`, `heading2RuleStyle`, `lineSpacing`, `paragraphSpacing`, `headingSpacing`, and `blockquoteBackground`.
     - Add the 3 new flagship built-in presets (`Lapis`, `Newsprint`, `Matcha`) to `IPadThemePreset` to match macOS.

   - **Stage A4 — Typora `.css` → `.leafspan-theme` Converter / Importer [P2]**
     - Parse standard Typora CSS custom properties (`:root { --bg-color, --text-color, --primary-color, --code-bg, --side-bar-bg-color, --active-file-bg-color, ... }`) and core selectors (`body`, `h1`, `h2`, `h3`, `blockquote`, `a`, `code`, `pre`, `table th`, `hr`).
     - Extract font family fallbacks, heading sizes/margins/borders, quote background/border, and link colors into a validated `.leafspan-theme` v3 JSON package with an import preview report showing which rules mapped and which CSS-only rules were skipped.

4. **Visual Theme Gallery Picker [P1]**
   - Upgrade theme cards in `NotesAppearanceSettings.swift` and `IPadAppearancePopover` to show authentic mini-previews reflecting each theme's real heading style (serif/sans, underline/accent bar), quote tint, code chip, and palette swatches.
   - Keep 1-click `.leafspan-theme` import/export, Typora `.css` import, and starter template export directly accessible.

---

## Track B: macOS Workspace UI/UX De-Cluttering & Editorial Reading Polish (P0/P1)

Grounded in the 2026-12-30 live macOS workspace screenshot audit:

### Slice B1: Editor & Reading Canvas Editorial Polish (P0)
- **Link & list visual noise reduction**: Replace heavy permanent underlines on internal/wikilink lists with theme-harmonized accent color + hover-only underline (or ultra-light tinted pill), and harmonize ordered/unordered list markers with the active theme instead of harsh default system blue.
- **Blockquote callout polish**: Pair the left rule with a subtle theme-tinted background surface and soft corner radius.
- **Clean right margin**: Make the floating `⋮` margin handle hover-revealed or tucked into the toolbar so idle reading surfaces stay calm.

### Slice B2: Top Bar & Navigation Polish (P0)
- **Hide `.md` suffix by default** in the window title bar and note list display (retain full filename on rename/inspector/disk).
- **Breadcrumb & toolbar balance**: Prevent awkward mid-character breadcrumb clipping (`技...05-Spring Batch`), group right-side action icons logically, and show clear active-state pill backgrounds for toggles (Split View, Outline, PDF Linked Mode, iCloud sync status).

### Slice B3: Sidebar & Left Icon Rail De-Cluttering (P1)
- **Eliminate orphan wrapped filter pill**: Keep the type filter bar (`全部 / 笔记 / PDF / 手写笔记 / 图片 / 思维导图`) on a single clean row (compact horizontal scroll or dropdown/segmented control) with zero orphan second-row pills.
- **Collapsible / compact Drafts (`草稿`) section**: Allow collapsing Drafts (and avoid permanently pushing the main folder tree halfway down the sidebar).
- **Unify leftmost icon rail chrome**: Align top rail icons and bottom utility icons (`Search`, `?`, `Settings`) into one coherent visual language instead of mixing a flat top rail with a floating bottom capsule.
- **Clarify Search entry points**: Clearly distinguish workspace filter (`⌘F`) from global Spotlight/cross-app search so two magnifying glass controls do not feel redundant.
- **Folder tree scannability**: Add subtle custom icon/color accents or lightweight item indicators so key folders (`Daily Notes`, Mind Maps, Archives) are scannable at a glance.

### Slice B4: Signature Workflow Visibility for Promotion (P1)
- Make Leafspan's core differentiators—**PDF Dark Mode + Markdown bidirectional jump**, **Markdown ↔ Mind Map one-click view**, and **Excalidraw-style Whiteboard (`.leafnote`)**—immediately legible in the active workspace chrome and harmonized with every built-in theme.

---

## Verification Gate (Mandatory Per Slice)

- Launch real `Leafspan.app` (or iPad Simulator when touching iPadOS) and capture before/after screenshots across at least 3 built-in themes (e.g., `Leafspan`, `Lapis`, `Newsprint`, `Matcha`, `Tokyo Night` / Dark Mode).
- Verify zero clipped controls, zero orphan wrapped pills, WCAG contrast compliance (`>= 4.5:1` body ink), and intact click/hover targets.
- Keep commits scoped to small vertical slices and follow the 24GB M4 build/Simulator throttling policy in `AGENTS.md`.
