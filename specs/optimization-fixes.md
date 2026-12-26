# SpecLoop record: optimization fixes (macOS + Linux)

- Task slug: `optimization-fixes`
- Date: 2026-12-25
- Mode: default (single-file record; self-review only — no independent reviewer context is available).
- Baseline: working tree of `/Volumes/Z Slim/Melon Harness` (macOS `Melon Harness V2`, Linux `Linux version`); neither tree is a git repository; no commits are made.
- Phase: SPEC written before BUILD.
- Source findings: `specs/optimization-report.md` (all P0/P1/P2 items in sections 1–4 and implementation plan stages 0–4).
- Baseline checks: Linux 96/96 tests; macOS self-test 627/627, browser self-test pass, `Scripts/ci.sh` pass (unconfined).

## SPEC

### Objective

Implement the optimization report in both Melon Harness apps without weakening existing contracts (88 canonical tools, 37 legacy aliases, 17 plugins, live core manifest), Linux `0.3.0-rc6` release artifacts (not rebuilt/published here), or existing checks. Deliver a stable, responsive app for daily work: no main-thread stalls, bounded render/persist work, pooled agent processes, parallel safe reads, observable failures and safer updates/secrets.

### Requirements and acceptance criteria

- O-01 macOS document/office off main actor: `DocumentTools` must not busy-wait or read pipes after exit; use async capture with concurrent pipe draining, timeout and tree termination (`ShellRunner.capture` or equivalent). `ToolExecutor.documentTool` becomes async; `office_read` extracts docx/xlsx/pptx (pure Foundation/XML) off main; PDFKit and Vision stay on main. No >64 KB pipe deadlock; window stays responsive during LibreOffice/unzip work.
- O-02 Linux renderer efficiency/state preservation: `renderAll`/`state:changed` must not rebuild unchanged sidebar/chat/topbar/composer/overlays; preserve sidebar scroll, search focus, and unsaved Settings form values across background state updates; keep chat scroll position and focus (`renderChatParity` windowing preserved); add render-signature/dirty-section utilities with tests and DOM smoke.
- O-03 Linux main state cost: `publicState()` must cache filesystem-heavy runtime lists (`skills`, `bundles`, `models`, plugin metadata, schedules/team reads where safe) with invalidation on actions/workspace/config/MCP changes; avoid repeated synchronous directory scans on every event; tests prove cache reuse and invalidation.
- O-04 macOS streaming/sidebar isolation: separate live stream buffer (`StreamingHub` ObservableObject) consumed only by the active chat message; apply stream deltas to `threads` at a throttled cadence (≈100–200 ms) and at round/tool boundaries, not on every token; cache sorted project/thread/archive/search lists instead of recomputing in sidebar body on every publish. Self-test remains green; add focused check that hub receives live text and threads flush is bounded.
- O-05 macOS animations: lower `TimelineView(.animation)` cadence to ≤10–12 Hz, pause when app/window is inactive, honor Reduce Motion in `PulsingDots`, `ThreadThinkingShimmer`, reasoning header and thought footer; no continuous 16–30 Hz redraws while idle/inactive.
- O-06 macOS editor: `CodeEditorView` debounces highlighting and skips or bounds highlighting for very large files (>1 MB) so typing stays responsive; existing editing behavior preserved.
- O-07 Persistence cost: macOS `Store.write` uses compact JSON (no `.prettyPrinted`), removes full JSON decode validation from `rotateBackups` (cheap non-empty/object prefix check), skips writes when the encoded payload is unchanged; Linux `Store.flush` skips serializing/writing/rotating when the JSON snapshot is unchanged and coalesces redundant saves. Rotation/backup/recovery semantics and existing tests remain valid.
- O-08 Parallel read-only tool calls: both agent loops batch consecutive read-only calls (limit 3–4) while preserving result order and keeping mutating/UI/interactive tools sequential; abort/cancel stops remaining work. Both expose a testable batch helper with concurrency/order tests; Linux and macOS self-test/tests cover it.
- O-09 MCP/LSP session pools: Linux and macOS reuse MCP (stdio/HTTP) and LSP stdio sessions keyed by `(server.id, cwd, config)` with idle TTL 3–5 min, health/restart after crash, invalidation on config/project changes and `closeAll()` on quit; pooled child processes are terminated cleanly and do not hang tests. Tests verify reuse (single server start), TTL/invalidation and cleanup.
- O-10 Linux `run_code` worker + model cache TTL: `run_code` executes vm in a worker thread while preserving synchronous `callTool` semantics via shared-memory RPC with the main process; main event loop stays responsive and cancellation terminates the worker. Linux `modelsCache` expires after a TTL (5 min) and resets on provider/config changes.
- O-11 Agent context/cost/observability (both): tool outputs stored in state are capped (48 KB) with full output saved to `media/tool-outputs/<id>.txt` and an “Открыть полный вывод” affordance; optional LLM compaction (`llmCompact` off by default) with extractive fallback and count shown; deterministic request/tool-schema serialization for prompt caching; total model request timeout (15 min cap) in addition to idle timeout; Linux configurable `maxToolSteps`; diagnostics include last agent steps (time, tool, duration, result size), retry/timeout counters, core version and `harness.json` size; error cards offer “Открыть журнал”.
- O-12 Logging/child processes/renderer recovery: both apps write rotating file logs (5 MB × 3; Linux `logs/`, macOS `~/Library/Logs/Melon Harness/`), capture uncaught exceptions/unhandled rejections, include log tail/path in diagnostics, and expose “Открыть журнал”. Linux registers spawned child process groups/PIDs (`children.json`), kills them on quit/`process.on('exit')`, and cleans stale known children on next start; handles `render-process-gone` (reload with persisted state) and `unresponsive` (busy notice). macOS closes MCP/LSP pools/PTYs on shutdown.
- O-13 Security/updates/secrets: Linux manifest supports Ed25519 detached signature with embedded public key, optional signature verification when present and rejection of invalid signatures; `make-linux-manifest.js` signs with `MELON_MANIFEST_PRIVATE_KEY` and emits `signature`; tests cover valid/tampered signature and unsigned compatibility. macOS project/build enables Hardened Runtime for builds and release script/docs cover Developer ID + notarization validation; diagnostics signing/notarization remains accurate. Optional backup encryption with password (AES-256-GCM + scrypt/PBKDF2) on both with plain ZIP compatibility and tests. Secret storage uses macOS Keychain (`KeychainStore`) / Linux `secret-tool` (libsecret) when available with transparent fallback to 0600 JSON; no secret is duplicated in backups without the existing warning.
- O-14 Linux UX fixes: `voice-toggle` microphone button works (Web Speech API, protocol feedback, hides/disabled/toast when unsupported); window bounds/position/maximized saved in `window.json` (validated against displays) and restored/centered; Files editor gets line numbers, lightweight syntax highlighting, in-file search (Ctrl+F), and Ctrl+S save; sidebar search matches message text with snippets/highlighting (limit 200), project/date filters, and Ctrl/Cmd+F in-chat find bar with next/prev; markdown code blocks get syntax highlighting + Copy button and inline code is protected before bold/italic; accessibility: sidebar rows/menu items are keyboard-focusable roles with Enter/Space, arrow navigation, `aria-current`, `aria-live` for status/toasts; show menu bar or explicit Settings control, add Ctrl/Cmd+, / Ctrl/Cmd+N / Ctrl/Cmd+Shift+O and a hotkey cheat sheet in the command palette; UI scale setting 90–130% persisted/applied, minimum label size 12 px, reduce backdrop filters to ≤3; optional minimize-to-tray setting; first-run onboarding and last project/chat selection verified.
- O-15 macOS UX fixes: onboarding sheet (connection, model, project, hotkeys) shown when `config.onboarded == false` and hidden in self-test; explicit “Тёмная тема” note in settings; respect Reduce Transparency for glass panels/materials (`accessibilityReduceTransparency` → opaque surfaces); Reduced-motion timeline checks; hotkey cheat sheet entry in command palette; key icon-only buttons in sidebar/topbar/right bar have accessibility labels/help; file links/attachments offer “Открыть в редакторе”/“Показать в Finder”; log open action.
- O-16 Tests and docs: Linux tests extended for all new modules/behaviors (target ≥100 tests) and DOM smoke; macOS self-test extended (target ≥635 checks) for new behaviors; READMEs updated; required gates pass: Linux `npm test`, `node --check`, `bash -n`; macOS `Scripts/ci.sh` (unconfined) with self-test and browser self-test; no new npm dependencies.

### Scope

In scope: `Linux version/src/main/*.js`, `src/renderer/*`, `scripts/*`, `tests/*`, `README.md`; `Melon Harness V2/MelonHarnessV2/{App,Services,Models,Support,Views}`, `Scripts/*`, `project.yml`, `README.md`, self-test/mock server; docs/records in `specs/`.

Out of scope: publishing/committing/pushing, uploading Linux artifacts or bumping `0.3.0-rc6`, real Apple notarization with unavailable credentials (script support + hardened runtime only), new third-party dependencies, full visual redesign/light palette (explicit dark theme label + Reduce Transparency instead), real external LLM calls in tests (mock/local).

### Assumptions

- macOS build/test runs with `unconfined: true` because sandbox blocks hdiutil and AppKit/PDFKit headless startup.
- Linux Electron GUI smoke is not runnable on this Mac; Node tests, VM DOM smoke and static checks cover renderer behavior, as in the previous loop.
- Existing tests may be adapted only for intentional contract additions (e.g. pool lifecycle, compact JSON, new defaults) while preserving or increasing their assertions.

### Check plan

1. Linux: `npm test` (extended), `node --check` all JS, `bash -n` scripts.
2. macOS: `./Scripts/ci.sh` (unconfined) — build, DMG, headless self-test, browser self-test; `codesign --verify` and `lipo -archs`.
3. REVIEW: map O-01..O-16 to files/tests/check results, record PASS/FAIL, repair until all pass; final response starts with `SPECLOOP PASS` or `SPECLOOP BLOCKED`.

## EVIDENCE

### Required checks (final)

- Linux (`/Volumes/Z Slim/Melon Harness/Linux version`):
  - `node --check` for every `src/main/*.js`, `src/renderer/*.js`, `scripts/*.js` — **PASS** (all files).
  - `bash -n` for every `scripts/*.sh` — **PASS**.
  - `npm test` — **110/110 pass, 0 fail** (was 96/96 before this task; new tests in `tests/optimization.test.js`, extended `tests/ux.test.js`).
- macOS (`/Volumes/Z Slim/Melon Harness/Melon Harness V2`):
  - `./Scripts/ci.sh` (unconfined) — **PASS**: Release build universal (`x86_64 arm64`), DMG built, headless self-test `Проверок: 661 · провалов: 0`, browser self-test `19/19` (`BROWSER SELF-TEST PASSED`), `CI passed`.
  - `codesign --verify --deep --strict "dist/Melon Harness.app"` — **PASS**; `codesign -dv` shows `flags=0x10002(adhoc,runtime)`, `Signature=adhoc` (Hardened Runtime enabled).
  - `lipo -archs` — `x86_64 arm64`.
- Contract preserved: Linux 88 canonical tools / 37 aliases / 17 plugins tests pass; macOS self-test checks for 88/37/core manifest/plugins pass; no new npm or third-party dependencies; Linux `0.3.0-rc6` release artifacts were not rebuilt or published; no commits/pushes.

### Implementation evidence by requirement

- **O-01 macOS documents/office:** `DocumentTools.swift` rewritten to async `ShellRunner.capture` with timeout/termination; PDFKit rendering on `@MainActor`; `OfficeDocuments.swift` drains stderr concurrently; `ToolExecutor.swift` runs `office_read` docx/xlsx/pptx in detached tasks and document/PDF/image tools without blocking the main actor. Self-test office/PDF/OCR checks pass.
- **O-02 Linux renderer efficiency/state:** `src/renderer/app.js` has `renderedSignatures`/`sectionChanged` section caches, sidebar scroll/focus/selection preservation, message search (`threadMessageMatches`, `highlightText`), highlight code and copy-code; `src/renderer/parity.js` has overlay DOM field/focus/scroll preservation and unchanged-HTML skip, chat find bar (`renderChatParity`/`openChatFind`/`chatFindStep`), file editor gutter/highlight/in-file search; selectors/settings values preserved. Tests: `tests/ux.test.js` new DOM/static test, `renderer styles and streaming path` and existing parity tests pass.
- **O-03 Linux main state cost:** `AppController.publicState()` uses `runtimeCache` for bundles/plugins/skills and 5 min `modelsCache` TTL with invalidation on config/provider/project/thread/plugin changes; `Store.readSchedules`/`readTeam` cache by file stamp and invalidate on save. Tests in `tests/optimization.test.js` prove reuse (`strictEqual`/cache hits, single `/models` fetch), invalidation on project/plugin changes and schedules save, plus model cache expiry after TTL.
- **O-04 macOS streaming/sidebar isolation:** `StreamingHub.swift` isolates live tokens; `AppModel+Agent.swift` begins/appends/finishes hub, flushes `threads` at `AppModel.streamFlushIntervalNanoseconds = 200 ms` and round end; sidebar projections/search cached in `AppModel+SidebarCache.swift`. Self-test checks hub live text/reasoning, applying to a copy without threads, cleanup and flush interval ≤ 200 ms.
- **O-05 macOS animations:** `TimelineView(.animation(minimumInterval: 1.0/10.0))` in `PulsingDots`, `ThreadThinkingShimmer`, `GlassReasoningView` and `ThoughtLiveFooter` (10 Hz), paused on `!AppActivity.shared.isActive`, Reduce Motion uses periodic 1 s or hides shimmer. Code review + build/self-test.
- **O-06 macOS editor:** `CodeEditorView.swift` skips highlighting above 400,000 characters and adapts debounce (0.40 s > 120k chars, else 0.22 s); editing behavior preserved through build/self-test.
- **O-07 persistence cost:** macOS `Store.write` uses compact `.sortedKeys` JSON, skips unchanged writes, `rotateBackups` cheap `{` prefix check; Linux `Store.flush` skips unchanged serialized state and uses atomic `writeText`. macOS self-test checks compact JSON and no backup rotation on unchanged save; Linux store/parity tests pass.
- **O-08 parallel read-only calls:** Linux `src/main/agent-batch.js` (`batchToolCalls`, `runWithConcurrency`, `PARALLEL_SAFE_TOOLS`) wired into `runAgent`; macOS `ToolBatchRunner.swift` wired into agent loop. Linux tests check grouping, sequential mutating calls, concurrency limit and order preservation; macOS self-test checks the same and controller/agent tests pass.
- **O-09 MCP/LSP pools:** Linux `mcp.js`/`lsp.js` pool stdio/HTTP sessions with TTL 180 s, reuse, crash retry and `closeAll` wired on project/quit; new Linux test verifies single session reuse, TTL expiry/closed session, config-save invalidation and `closeAll`, plus `children` cleanup. macOS `MCPService.swift`/`LSPService.swift` have TTL 180 s pools, reuse, retry, invalidation and `closeAll` on project/shutdown; self-test verifies MCP and LSP reuse identity, single pooled session, closeAll, plus existing stdio/HTTP/OAuth/LSP checks. macOS `KeychainStore`/`SecretStore` MCP token redaction covered by self-test.
- **O-10 Linux worker/run_code + model TTL:** `tools.js` runs `run_code` in a worker thread with SharedArrayBuffer RPC preserving synchronous `callTool` and abort/timeout termination; `AppController.modelsCacheTtl` 5 min + invalidation; tests verify main-loop responsiveness, cancellation and model cache TTL.
- **O-11 agent context/cost/observability:** Linux/macOS cap stored tool output at 48,000 chars, save full output to `media/tool-outputs/<id>.txt` 0600 with `outputPath`, UI buttons «Открыть полный вывод» (`ThoughtProcessView.swift`, `GlassToolCard`, Linux app.js); optional `llmCompact` off by default with extractive fallback and count (`compactThreadWithModel`, Linux `compactThread` async option), deterministic/stable serialization (`stableStringify` Linux, `.sortedKeys` macOS), total model timeout 15 min (`llm.js`, `MelonClient` resource timeout 900 s + timeout counters), Linux `maxToolSteps` 1–64 configurable (default 32), macOS model step config, diagnostics include last agent steps, retry/timeout counters, core version, secret backend, `harness.json` size, log path/tail, error cards offer «Журнал». Tests: Linux optimization tests for output cap/save, diagnostics, step limits/progress/parallel order, total timeout; macOS self-test checks output store, diagnostics fields, default `llmCompact == false`, compaction history, counters.
- **O-12 logging/children/recovery:** Linux `logger.js` (5 MB × 3, `logs/`, uncaught handlers) and `children.js` (`children.json`, group kill, `killAll`, stale cleanup) tested; `window-state.js`, `render-process-gone` reload, `unresponsive` dialog, log button; macOS `LogService.swift` (5 MB × 3 in `~/Library/Logs/Melon Harness/`, `NSSetUncaughtExceptionHandler`, log tail/path, «Открыть журнал»), pools/PTY/run/jobs closed on shutdown. Self-test checks log write/tail/path/rotation constants; Linux logger/children tests pass.
- **O-13 security/updates/secrets:** Linux manifest Ed25519 (`updater.js`, public key embedded, `signManifest`, `verifyManifestSignature`, `validateManifest` rejects invalid/signed-tampered, accepts unsigned; `make-linux-manifest.js` signs with key file/env); tests cover valid/tampered/bad/unsigned; private key `scripts/linux-manifest-signing-key.pem` mode 600 not packaged/published. Backup encryption both: Linux `MELONBK1` AES-256-GCM+scrypt (`maintenance.js`) tests; macOS `MELONBK2` AES-256-GCM+PBKDF2-HMAC-SHA256 (`BackupCrypto.swift`) self-test roundtrip/wrong password/encrypted archive; plain ZIP compatibility retained. Secrets: Linux `SecretStore` (secret-tool probe simplified, fallback 0600 `secrets.json`, redaction/hydration of harness/mcp) tests; macOS `SecretStore` (Keychain mirror async + 0600 `secrets.json` fallback, prompt-safe non-blocking startup after ad-hoc updates, harness/mcp redaction) and `KeychainStore` generalized; backup includes secrets.json and UI warning updated; self-test verifies redaction/hydration and 0600 mirror and harness.json omits API key. Hardened Runtime enabled in `project.yml` and ad-hoc `build.sh` (`--options runtime`); `release.sh` already validates Developer ID authority, notarization and stapler for app/DMG.
- **O-14 Linux UX:** voice toggle via Web Speech API with unsupported toast/disabled style/aria; window state in `window.json` clamped to displays; file editor line numbers, highlight, Ctrl+F, Ctrl+S; sidebar message search snippets/highlight limit 200, project/date filters, in-chat Ctrl/Cmd+F find bar; markdown code block highlight + copy, inline code protected before emphasis; keyboard-focusable rows/menu, Enter/Space, arrow navigation, `aria-current`, live regions; menu bar visible, hotkeys Ctrl/Cmd+K/N/,/Shift+O/F/S/Enter and cheat sheet; ui scale 90–130% persisted/applied (`setZoomFactor`), min label 12 px, ≤3 backdrop filters, minimize-to-tray; first-run onboarding and last project/thread selection preserved. Tests: Linux `ux.test.js` DOM/static optimization test, `main.js`/preload checks, existing tests.
- **O-15 macOS UX:** `OnboardingGlassView.swift` (connection/model/project/hotkeys) shown only when `!config.onboarded` and hidden in self-test/demo; `completeOnboarding` persisted; hotkey cheat sheet sheet + palette entries (`hotkeys`, `open-log`); explicit dark-theme note and Reduce Transparency adaptive material (`GlassAdaptiveMaterial`, `GlassPanelBackground`/pills/badges/hint, `NavigationGlass`); `GlassIconButton` accessibility labels + RightBar tab labels; attachment/document actions «Открыть в редакторе»/«Показать в Finder» (`openInFilesEditor`, context menus, DocumentPreview header); log open action in error card/settings/palette. Self-test checks onboarding show/complete flags; build/self-test pass.
- **O-16 tests/docs:** Linux README updated (110/110, optimization section, platform notes); macOS README updated (661/661 self-test, optimization section, Keychain/fallback, hardened runtime, storage/backup); spec record updated; required gates all pass.

## REVIEW (self-review; reviewer isolation: self-review only, no independent reviewer context available)

| ID | Status | Evidence |
| --- | --- | --- |
| O-01 | PASS | Async DocumentTools/OfficeDocuments/ToolExecutor; macOS build + office/PDF/OCR self-tests pass |
| O-02 | PASS | Section signatures/state preservation/chat find/editor highlight/search; Linux DOM/static tests pass |
| O-03 | PASS | Runtime/model/schedule caches + invalidation tests (Linux) |
| O-04 | PASS | StreamingHub + 200 ms flush constant + sidebar caches + self-test checks (macOS) |
| O-05 | PASS | 10 Hz/paused/reduce-motion timelines reviewed; build/self-tests pass |
| O-06 | PASS | CodeEditorView debounce/large-file skip; build/self-tests pass |
| O-07 | PASS | Compact/unchanged-skip persistence Linux + macOS tests/self-test |
| O-08 | PASS | Parallel read-only batching + concurrency/order tests both platforms |
| O-09 | PASS | MCP/LSP pools TTL/reuse/invalidation/closeAll tests Linux + self-test macOS |
| O-10 | PASS | run_code worker responsiveness/abort test + models TTL test (Linux) |
| O-11 | PASS | Output cap/full file/UI affordance, LLM compact optional + fallback, serialization, timeouts, max steps, diagnostics, log button; tests/self-test |
| O-12 | PASS | Rotating logs, uncaught handlers, child registry/kill, window state, renderer recovery; Linux tests + macOS self-test/build |
| O-13 | PASS | Ed25519 manifest tests, backup encryption tests both, Keychain/secret-tool secrets + fallback, hardened runtime codesign flag verified |
| O-14 | PASS | Renderer DOM/static tests + Linux code review of UX features (Electron GUI not runnable on this Mac host by assumption) |
| O-15 | PASS | Onboarding/hotkeys/theme/Reduce Transparency/accessibility/editor+reveal actions implemented; build/self-test pass |
| O-16 | PASS | Tests 110/110 Linux, 661/661 macOS + browser 19/19, READMEs updated, required gates green |

Unverified by design/assumption: real Electron GUI smoke on Linux (not runnable on macOS host; covered by Node/VM DOM/static tests and previous loop's Linux smoke baseline), real Apple notarization with Developer credentials (script support + hardened runtime verified; no credentials available), live external LLM calls (mock/local only). No commits/pushes/deployment were performed.

## LOOP

- Phase: SPEC → BUILD → REVIEW → REPAIR completed.
- Repairs: **3**
  1. Linux: fixed `SecretStore.backend()` probe, non-streaming total-timeout classification in `llm.js`, missing runtime-cache invalidation on project/thread workspace changes, and Linux optimization test expectations; added schedules/team cache.
  2. macOS compile: added explicit `PoolEntry` initializers (`MCPService`, `LSPService`), fixed `poolKey(server, defaultCWD:)` label, resolved self-test `bigOutput` redeclaration.
  3. macOS runtime: fixed self-test hang from legacy Keychain read after ad-hoc re-sign (prompt-safe `KeychainStore.get` + asynchronous Keychain mirror + 0600 `secrets.json` fallback), made pool self-test fixtures self-contained; final run 661/661 and browser 19/19.
- Final verdict: **SPECLOOP PASS** (all O-01..O-16 verified; no blocking findings within scope/assumptions).
