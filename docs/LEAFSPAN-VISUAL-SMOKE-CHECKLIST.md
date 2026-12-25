# Leafspan 3-Tier Check Policy & 2-Doc Visual Smoke Checklist

Purpose: keep daily iteration fast and honest while catching real GUI, rendering, and cross-mode parity bugs that headless unit tests miss.

## 3-Tier Execution Policy (`BOT-02`)

1. **Commit Fast Gates (every change)**
   - Run static checks:
     - `python3 scripts/check_perf_hygiene.py`
     - `python3 scripts/check_leafspan_architecture_ratchet.py`
     - `python3 scripts/check_leafspan_loop_contract.py`
     - `python3 scripts/check_ipad_localization.py`
   - Build only the touched module (e.g., `swift build` in `integrations/leafspan-shared`).

2. **UI / Rendering Visual Smoke (triggered only when UI, editor, preview, or diagram code changes)**
   - Rebuild & install `/Users/greyson/Applications/Leafspan.app` using full Xcode.
   - Run the **2-Doc Visual Smoke Checklist** below against the two fixture documents.

3. **Unattended Nightly Full Regression**
   - `scripts/run_leafspan_nightly_regression.py` runs full unit tests, iPad Simulator UI tests, and headless perf budgets.
   - Any stage that does **not** launch macOS `Leafspan.app` is explicitly labeled in `report.md` under `Uncovered (Requires Real GUI / Visual Smoke)`.

---

## 2-Doc macOS Visual Smoke Checklist (`BOT-04`)

### Doc A: `06-富媒体排版展示厅.md` / `06-Rich Formatting Showcase.md`
- [ ] **YAML Frontmatter & Callouts**: All 5 GFM callouts render with distinct color and icon; no raw syntax bleed.
- [ ] **Math & Code**: Inline math and piecewise `cases` block render cleanly; 3 languages (`swift`, `sql`, `typescript`) highlight properly with top-right copy buttons.
- [ ] **Wide Table & Nested Checklists**: Horizontal scroll works inside the table without clipping document width; checkboxes toggle in-place in Live Editor.
- [ ] **Embedded `.leafnote` Card**: Preview card displays without placeholder errors.
- [ ] **Link Types & Hover (Section 7)**:
  - External web URL (`https://moretea-lab.tech`): solid underline, pointing-hand cursor, hover pill shows **Open in browser / 在浏览器中打开**.
  - Internal doc link (`[[01-...]]`): dashed underline + pill tint, hover pill shows **Open in Leafspan / 在 Leafspan 中打开**.
  - Same-doc anchor (`#5-...`): dotted underline, hover pill shows **Jump within this document / 跳转到当前文档章节**, click scrolls to Section 5.
  - Note: confirm Read Preview status against `GAP-01` (currently uniform color until custom renderer lands).

### Doc B: `09-源码索引与自检题.md` (Wide Mermaid & Long Scroll Fixture)
- [ ] **Progressive Loading & Scroll**: Switching into the long doc renders text immediately without blocking; scrolling while rich blocks hydrate shows zero severe hitching or jump-to-top resets.
- [ ] **Fullscreen Mermaid Infinite Canvas**:
  - Click expand on a wide diagram (e.g., `JobOperator.start()` → `TaskExecutorJobOperator` → `Job.execute()`): diagram opens **centered and auto-fitted** inside the viewport (not clipped on the right edge).
  - Drag anywhere on canvas to pan smoothly (`grab` → `grabbing`).
  - Pinch or `Ctrl`/`Cmd` + wheel zooms around cursor; double-click re-centers and fits.
  - Top-right floating buttons work with shortcuts: `-` (Zoom Out), `0` (Fit to Window), `=` (Zoom In), `Esc` (Close).
- [ ] **Export Geometry Parity**: While panned/zoomed inside fullscreen canvas, PNG/PDF export crops to the actual SVG bounds without offset.
