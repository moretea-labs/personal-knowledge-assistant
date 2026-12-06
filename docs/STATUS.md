# Implementation Status — 2026-08-11

## What is implemented and tested

- Local and Obsidian-compatible source indexing
- Managed canonical knowledge store
- Incremental content-hash indexing
- SQLite catalog, FTS5 and materialized structured data
- Hybrid search with exact FTS fast path
- Bounded document reads and exact URI/source provenance
- Create/update/undo with mutation log
- Correct deletion/reindex of derived state after undo
- Health extraction, timeline, source provenance and user correction persistence
- Book/movie structured records and memory profiles
- Entity extraction for Obsidian wikilinks/tags
- Duplicate detection, unclassified queue and move proposals
- Notion source/sync/write client implementation
- OpenAI-compatible remote embedding provider plus offline hash fallback
- File watching + periodic reconciliation + sync mutex
- API-only local HTTP service for Leafspan, CLI
- macOS LaunchAgent install script
- Forge Unix-socket provider and bounded 5-action tool surface

## Automated acceptance

Synthetic tests cover the original seven acceptance areas plus PDF catalog lookup, verified aliases, and incremental tag refresh. Validate with `npm run build && npm test`:

1. index/search/health provenance and report-date authority;
2. managed canonical write and complete undo cleanup;
3. offline Chinese fuzzy retrieval fallback;
4. user health correction survives reindex;
5. OpenAI-compatible remote embedding protocol;
6. Forge Unix-socket manifest/health/search/mutate/analyze flow;
7. Forge registration/provider identity and bounded action surface.

## Benchmark baseline

Sandbox Node v22.16.0, synthetic 1,000 Markdown documents:

- first index: ~1.99 s
- unchanged incremental rescan: ~52 ms
- exact FTS query: ~1.41 ms
- hash-semantic query: ~18.64 ms

These are local synthetic measurements, not a production SLA.

## Implemented but not live-credential verified

- Notion real-workspace synchronization/write: implementation exists; no user token was supplied to the sandbox.
- Remote production embedding endpoint: protocol tested against a local compatible server; no real provider credential was supplied.
- PDF/DOCX/XLSX/PPTX corpus quality: parser paths exist, but no representative private corpus has been acceptance-tested yet.

## Sandbox compromises to remove before production hardening

- npm dependency downloads timed out in the sandbox. Source is TypeScript but uses `// @ts-nocheck`, `strict:false`, and no local `@types/node`; restore strict typing when normal package installation is available.
- Runtime uses Node's built-in `node:sqlite` to keep the sandbox zero-dependency. Keep the DB adapter boundary so a bundled/stable SQLite binding can replace it if desired.
- Hash-ngram vectors are only an offline fuzzy fallback. Real semantic retrieval should use a configured embedding model.
- Vector cosine ranking currently scans at most 5,000 compatible chunks in JS; replace with a vector extension/index once real corpus benchmarks justify it.
- Office parsers are intentionally lightweight; production should use hardened parsers and fixtures for complex tables/relationships.

## Forge live-install status

As of 2026-10-21, Forge reported the live `personal_knowledge` provider healthy on the user's Mac (installed v0.2.1), with 2,110 documents and 3,228 chunks. Source-level improvements in this repository require local provider deployment/restart and separate live retrieval verification; build/tests alone do not constitute a live rollout.

The Forge controller now exposes a registered external provider and typed `knowledge_search`/`knowledge_admin` actions. Update the provider using its authorized lifecycle, not by writing Forge controller state directly.

Some `knowledge_admin` actions still serialize on the broad `repo-state:write` resource; use sequential admin actions until resource scopes are corrected through Forge's authoritative provider contract.

## 2026-10-21 — PDF file discovery P0

- Verified live PKS Documents catalog: 961 local documents, 334 with indexable content and 627 `deferred` cloud placeholders (65.2%). These counts reflect a point-in-time audit, not a claim that remote content was downloaded.
- Root cause: `auto` returned unrelated low-score `semantic_hash` hits for “韦氏小绿书”, despite searching for a file location; no verified alias record existed.
- Implemented: locator-specific catalog ranking, explicit alias-correction API, deterministic English-learning PDF tags, `metadata_only` state for PDFs with no extracted text, index-status counts, PDF indexed-chunk reads, and regression tests.
- Limitation: a book with an unknown filename and no verified alias cannot be reliably located by its nickname; iCloud source bytes must become accessible before native text extraction or OCR can index the body.
- Acceptance: run `npm run build && npm test` against the committed implementation; live daemon rollout requires deploying/restarting the provider and checking its reported version.

The 2026-10-21 changes advance the source package to v0.2.2. The official Forge external-provider registration must be updated with version/revision guarding and then probed separately; a source-only build does not update an installed v0.2.1 package.


## 2026-11-06 — PKS search reliability and query performance

- Source v0.2.2 work is consolidated in the existing Issue #1 Work branch. The original dirty Mac checkout and active v0.2.1 provider remain untouched until a separately verified rollout.
- Live catalog used for the read-only benchmark: **2,743 documents / 6,566 chunks**, compatible hash provider `hash-ngram-v1-256`. Existing standalone HTTP service uses the older installed build.
- Before optimisation, repeated live HTTP queries measured roughly **7–13 ms** for well-covered literal terms and **74–80 ms** for queries entering hash-semantic retrieval. In a separate read-only source-engine benchmark on the same SQLite database, repeated explicit semantic searches were ~120–135 ms before and ~10–13 ms after vector candidate reuse. Host load, query mode and cold starts affect timing; these are measurements, not a latency SLA.
- Added **one bounded, ephemeral semantic candidate view** (up to 12 MiB of vector payload) invalidated by SQLite `total_changes()` (same writer) and `PRAGMA data_version` (other writers). SQLite remains the only index authority; no on-disk cache or duplicate corpus.
- A single-term query with sufficient literal FTS matches no longer scans 5,000 vectors; lower-recall and explicit `mode=semantic` searches retain semantic candidate ranking.
- Ordinary `最近` / `最新` terms no longer enter health-only structured retrieval and return empty results. Only recognized observation terms use that structured path automatically.
- Synthetic regression tests cover locator and verified-alias truth, cloud-deferred and metadata-only PDFs, source filtering, local/external database change invalidation, literal fast path and ordinary recency queries. **15/15 Node tests pass**.
- Repeatable read-only query latency check: `PKS_BENCH_DB=/path/to/knowledge.db npm run benchmark:search`. The benchmark prints no private source content or locations. Do not confuse this source test with deployment to the active Mac daemon or Forge's installed package.

## 2026-12-06 — Release-readiness re-verification (real, re-executed evidence)

This entry replaces the stale "15/15 Node tests pass" claim above as the current acceptance baseline. That older number was from an earlier, smaller test file; it is historical and should not be read as today's suite size.

- **Re-ran `npm ci && npm run build && npm test` directly against `origin/main` HEAD** (verified in an isolated worktree, independent of any local uncommitted changes): build succeeded (`tsc -p tsconfig.json` exit 0); test run reported **45 passed / 0 failed / 1 skipped out of 46 tests**, `duration_ms ≈ 6334–6360`. The 1 skip is `PKSService defaults to native search and matches the explicit TypeScript diagnostic baseline`, which is gated on the native Rust addon (`npm run build:native`) not being built in that run — it is a conditional skip, not a failure.
- **Live installed Forge `personal_knowledge` provider re-checked via `knowledge_admin` status**: version `0.2.2` (matches current source `package.json`), `lifecycleState: enabled`, `health.state: ready`, `searchEngine: native` (the native addon is already built and in active use on the daily-driver installation, separately from the sandbox/CI build above). Live catalog: **7,547 documents / 220,543 chunks**, index status split `indexed: 2,464`, `metadata_only: 4,343`, `deferred: 740`. This is materially larger than the 2,743/6,566 snapshot recorded in the 2026-11-06 entry above — the live index has grown substantially since then.
- **Source/branch coherence check**: `src/`, `tests/`, `package.json`, and this `docs/` tree are byte-identical between the main development checkout's `main` branch and `origin/main` (no drift). That checkout's `main` branch does carry 53 locally unpushed commits, but `git diff --stat origin/main..HEAD` confirms all of them are scoped to `integrations/leafspan-shared/` and `integrations/pks-notes-ipad/` (the Leafspan iPad/Swift client, also tracked in a separate `ipad/ui-shell-20261205` worktree) — **zero overlap with the PKS backend engine** covered by this status file. That iPad work was left untouched.
- **Toolchain check**: `cargo`/`rustc` (Homebrew, cargo 1.97.1) are present on the build host, so `npm run build:native` is technically runnable here; it was not run as part of this pass since the live provider already has a native build in production use and rebuilding it was out of scope for a backend-only status re-verification.

### Confirmed still-open release blockers (not resolved by this pass)

These are carried forward from the "Implemented but not live-credential verified" and "Sandbox compromises" sections above, re-confirmed as still accurate on 2026-12-06:

1. **No real Notion workspace credential or real production embedding endpoint was exercised.** Both code paths are covered by protocol-level tests against mocks/local compatible servers only. A real Notion token and a real embedding API key/endpoint are required before those two features can be marked release-verified, not just implemented.
2. **`tsconfig.json` still has `strict: false`, and 26 files under `src/` still carry `// @ts-nocheck`.** Restoring strict typing is a non-trivial, multi-file change with real risk of behavior-affecting type errors; it was not attempted in this pass and should be scoped as its own reviewed change, not folded into a release-readiness sweep.
3. **No representative private PDF/DOCX/PPTX/XLSX corpus has been used for acceptance testing** of the office-document parsers beyond the existing synthetic fixtures.
4. **Vector/semantic candidate scanning is still bounded to an in-process JS scan** (ephemeral semantic candidate view, up to ~12 MiB); this has not been re-benchmarked against the current live 220k-chunk catalog size, only against the smaller 2,743-document/6,566-chunk snapshot measured in 2026-11-06.
5. **53 unpushed local commits on the development `main` checkout (Leafspan iPad/Swift UI work) remain un-reconciled with `origin/main`.** This does not block the PKS backend package release by itself (confirmed zero file overlap), but it means the main development working tree is not a clean 1:1 mirror of `origin/main`; anyone resuming work there should re-run `git status --short` and avoid assuming the tree is clean.

### Net assessment

The PKS backend engine's own acceptance surface (build + automated tests + live Forge provider health) is in a genuinely good, verified state as of 2026-12-06: build is clean, 45/46 tests pass with the one skip being an expected conditional, and the real production installation is healthy and actively serving a large live index. The backend is **closer to release-ready than STATUS.md's August/November entries suggested**, but it is not yet fully release-clear: items 1–2 above (real external credentials, strict-typing debt) are the main remaining known gaps before calling v0.2.2 release-complete, and neither was fabricated as "done" here.


## 2026-12-06 — Real-scale (220k-chunk) search benchmark and a genuine warm-query fix

- Ran the committed read-only benchmark (`PKS_BENCH_DB=/Users/greyson/.pks/knowledge.db npm run benchmark:search`) directly against the **live production** catalog: **7,547 documents / 220,543 chunks** (this is the actual Forge-managed `personal_knowledge` provider database, not a synthetic fixture).
- Found a real regression at this scale, invisible in the old 1,000-document synthetic benchmark: short Chinese-term queries that fall through to the Han-script literal-substring fallback in `SearchEngine.fts()` (`instr(c.text,?)>0` over all chunks) had **no cache**, unlike `semantic()` and `catalogRows()` which already use a revision-invalidated bounded cache. Every call — including repeated identical ("warm") queries — re-ran a full `chunks.text` scan.
  - Before fix, measured on the live 220k-chunk database: `英语学习` (auto mode) warm-median **393 ms**; `和弦切换` (auto mode, 0 results) warm-median **436.4 ms**. The same term under explicit `mode=semantic` was fast on repeat (0.9 ms) because that path already had a cache — confirming the literal fallback was the uncached outlier.
- Fix: added a third bounded, revision-invalidated cache (`literalCache`) to `SearchEngine`, following the exact same pattern already used by `semanticCache`/`catalogCache` (keyed by query+where-clause+limit, invalidated by SQLite `total_changes()` + `PRAGMA data_version`). No new dependency, no schema change, no change to ranking/result content — purely a repeat-query cache.
  - After fix, same live database: `英语学习` (auto) warm-median **1.3 ms** (was 393 ms); `和弦切换` (auto) warm-median **0.6 ms** (was 436.4 ms). Cold/first-call latency for a novel query is unchanged (~400–650 ms), which is expected since this is a cache for repeats, not a new index.
- Verified `npm run build && npm test` still passes **45/46** (1 skipped, same baseline as before this change; the dedicated "Chinese substring FTS fallback" test still passes unchanged).
- This does **not** address first-call latency for a never-seen short Chinese query at this corpus size — that would need a real index-level fix (e.g. an n-gram/trigram FTS tokenizer rebuild) and was judged too risky to attempt against the live production SQLite file in this session; recorded as a separate, still-open follow-up, not solved here.
- Still real, unresolved release blockers (unchanged from 2026-12-06 earlier entry): no real Notion/embedding production credentials to verify against; TypeScript `strict` remains off (`tsconfig.json`) with existing `@ts-nocheck` files; no real office-document corpus acceptance; and the 1,000-doc synthetic benchmark figures above this section describe a scale the live system has since outgrown by ~35x (chunks) — read the 2026-12-06 entries here as the current source of truth for retrieval-latency behavior, not the 2026-11-06 entry.

## 2026-12-06 — Live production engine fix: the TS benchmark fix above does not affect the running daemon

- **Critical correction to the earlier entry in this file dated 2026-12-06**: that fix (literalCache in `src/core/search.ts`) is real and tested, but the TypeScript `SearchEngine` class it patches is **not the search engine the live daemon uses**. `PKSService` defaults to `PKS_SEARCH_ENGINE=native`, which uses `NativeSearchEngine` → the Rust addon in `native/pks-core`. Confirmed live via `/api/status`: `"searchEngine": "native"`. The `npm run benchmark:search` script also only ever exercises the TypeScript engine (it imports `SearchEngine` directly), so it cannot measure what the live service actually runs.
- Built a throwaway verification addon and called `openHandle`/`searchHandleAsync` directly against the live production `knowledge.db` (read-only) to measure the real native engine.
- Found the **same uncached full-scan pattern** in the native engine's `fts()` Han-script literal-substring fallback (`instr(c.text,?)>0`), and a **second, separate uncached full scan**: `metadata()` — run unconditionally on every single `auto`-mode search — re-read the entire `documents` table (7,500+ rows) plus the `corrections`/aliases table on every call, with no cache at all (the TypeScript engine's equivalent `catalogRows()` already had one; the native engine did not).
- Fix (commit 9eca889): added `literal_cache` and `catalog_cache` to `PksHandle`, following the exact same `RefCell` + `(total_changes(), data_version)` revision-invalidation pattern already used by the existing `semantic_cache`. Verified via `cargo test --release` (13 tests pass, 1 pre-existing manual-only benchmark ignored) and the full `npm run build && npm test` (45/46, same baseline).
- **Verified real improvement for Latin-script repeat queries** against the live DB: `Kafka`/`Markdown` dropped from ~60–80ms cold to ~25–40ms warm.
- **Honest finding, not solved here**: repeat Chinese-term queries (英语学习, 和弦切换) stayed slow (~1000–1150ms) even warm, including after this fix. Root cause: `PRAGMA data_version` on the live `knowledge.db` increments roughly **every ~300ms** from the running daemon's own background activity (confirmed by direct repeated `PRAGMA data_version` reads a fixed 300ms apart: values incremented on every single check). This invalidates **every** revision-keyed cache — `semantic_cache` included, which predates this session — on almost every call under live conditions. This is a deeper, pre-existing architectural property, not introduced by this session's changes, and redesigning it (either reducing live write churn at its source, or moving to a TTL/staleness-tolerant cache instead of exact-revision invalidation) is a bigger decision this session did not make unilaterally. **This remains a real, open release blocker for CJK query latency at this corpus scale**, separate from and deeper than the cache-miss bug that was fixed.
- Also fixed, while using the documented installer to deploy this change: `scripts/install-macos.sh`'s isolated `build_root` never contained a `tests/` directory, but `npm run build` unconditionally runs `cp tests/fixtures/*.json dist/tests/fixtures/` — so **the documented installer's build step failed every time it was actually run**, independent of anything in this session (this explains why the live daemon was still running a stale Nov 24 build before this fix: the installer could not have succeeded since at least that date without this companion fix). Added the missing `tests/fixtures` copy to `build_root` setup. Also discovered and worked around a real-world timing edge case in the installer's own port-release wait (bootout immediately followed by a 3-second port check): on the first attempt in this session it reported "Port 3217 is still in use" and its own self-healing re-bootstrap did not bring the daemon back up, leaving the service briefly down; recovered manually via `launchctl bootstrap`+`kickstart`, then the installer succeeded cleanly on retry. Not fixed in this session (would need the installer's bootout/port-wait logic hardened); recorded as a separate follow-up.
- Deployed via the (now-fixed) `scripts/install-macos.sh` to the live LaunchAgent (`~/.local/share/personal-knowledge-system`), verified post-deploy: `/api/status` healthy, `searchEngine: "native"`, deployed `dist/native/pks.node` freshly rebuilt from this commit.
