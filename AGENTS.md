# AGENTS.md — Leafspan (personal-knowledge-system)

## Requirement & Progress Authority (2026-12-14)

- **Forge-native Requirements are the sole requirement and progress authority for Leafspan.**
- Do **not** create, update, reopen, or scan GitHub Issues/Projects as a requirement or progress ledger. GitHub is strictly for source code, PRs, CI, and optional read-only historical references.
- Record meaningful objectives, constraints, blockers, and verified acceptance evidence on the owning Forge Requirement via Forge project semantics (`controller.project_semantics`).
- Protect existing dirty work and active checkouts; never reset, stash, or discard unrelated changes without explicit user authorization.

## Post-implementation verification & 24GB M4 resource discipline (2026-12-18)

- **User-journey acceptance checklist before coding**: Every feature or bug fix must define 3–5 concrete user-path checks before editing (entry route → core interaction → back/edit/permission/error edge cases → EN/ZH copy).
- **Never declare done on compile + static checks alone**: Any UI or interaction change MUST launch in Simulator, navigate directly to the changed screen, inspect screenshots for overlap, clipping, spacing, hit targets, and entry/back navigation, and then immediately shut down the Simulator (`cleanupPolicy: shutdown_on_success` / `xcrun simctl shutdown all`) to reclaim 2–4 GB RAM.
- **0-Simulator host-side unit tests first + 1 bug = 1 regression test**: Keep pure state machines, timing/DSP logic, parsers, and mappings covered by fast host-side regression tests (<5s, zero Simulator). Every user-reported logic bug fix must add a regression test preventing recurrence.
- **24GB M4 resource throttling**:
  - Cap local builds to `-jobs 4` with `OTHER_SWIFT_FLAGS='$(inherited) -j 1'` and `COMPILATION_CACHE_ENABLE_CACHING=NO`, reusing one stable DerivedData path.
  - Allow at most **1** active `xcodebuild` / **1** booted Simulator host-wide at any time.
  - Daytime verification runs only fast host-side checks + targeted target-screen screenshot or `--only-testing` (<=1–2 min); defer full regression suites to the serialized overnight runner.
- **Small vertical slices & honest reporting**: Avoid >1,000-line mega-commits that mix engine, UI, navigation, and l10n changes. Always distinguish compile/static checks from actual runtime/screenshot verification in delivery summaries.

## Autonomous UI/UX & Theme Craft Mandate (2026-12-30)

- **UI/UX & product design polish is explicitly authorized and prioritized** for autonomous progression workflows (`product-builder`, `product-dev`). Do **not** confine autonomous turns to defensive micro-fixes (e.g., isolated accessibility hit-shape or edge-case export tweaks) when higher-impact visual, layout, or interaction polish work is queued.
- **Flagship visual bar**: Treat Leafspan's macOS and iPadOS interfaces as promotion-ready flagship apps (Craft / Bear / Typora caliber). Prioritize:
  1. **Expressive Built-In Themes & Theme Gallery** (`NotesTheme.swift`, `IPadTheme.swift`, `CommunityTheme.swift`): evolve themes beyond 4 base colors into distinct editorial/developer aesthetics (heading ornamentation, tinted callouts/blockquotes, refined link & list harmony, table/code-card polish, whole-chrome sidebar harmony, and visual theme preview cards).
  2. **Workspace De-Cluttering & Hierarchy**: keep filter controls single-row with zero orphan wrapped pills, keep Drafts compact/collapsible, hide raw `.md` extensions in display titles, unify icon rail chrome, clarify local filter vs. global search, and ensure active toolbar toggles show clear state.
  3. **Reading Canvas Editorial Craft**: avoid harsh default-blue underlined link walls; use theme-harmonized accent links with hover underlines or refined soft pills, tinted blockquotes, and uncluttered margins.
- **Reference plan**: Track active slices and acceptance criteria in `docs/LEAFSPAN-UI-THEME-POLISH-PLAN.md` and the owning Forge Requirements. Every UI/theme slice MUST be verified via real app screenshots (light + dark) before marking done.

