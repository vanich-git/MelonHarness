# SpecLoop record: stability, performance and UX parity (macOS + Linux)

- Task slug: `stability-ux-parity`
- Date: 2026-12-25
- Mode: default (single-file record; self-review only — no independent reviewer context is available).
- Baseline: working tree of `/Volumes/Z Slim/Melon Harness` (macOS V2 and `Linux version`); neither tree is a git repository; no commits are made.
- Phase: SPEC → BUILD → REVIEW complete; LOOP recorded; verdict PASS (self-review).

## SPEC

### Objective

Fix the stability, responsiveness, accessibility and agent-reliability findings reported for both Melon Harness apps (macOS SwiftUI V2 and Linux Electron/JS) without weakening existing features, the DSH tool contract (88 canonical tools, 37 legacy aliases, 17 plugins, live core manifest), or the release/updater contracts. The user asked: «Исправляй все пункты, которые ты нашел! Полностью! Используй скилл specloop!» — both macOS and Linux are in scope.

### Current behavior (findings to close)

- Linux: `harness.json` has atomic single-file writes but no rotated backup or automatic fallback; corrupt JSON silently loads an empty state. `Store.save()` writes synchronously on every call.
- Linux: image attachments are stored as base64 `dataUrl` inside `harness.json` and copied into every public state snapshot.
- Linux: `publicState()` re-serialises the whole state; `state:changed` re-renders everything; streaming replaces the entire message HTML per animation frame; chat scroll position is not preserved when reading history.
- Linux: `grep`/`glob` and several document/Computer Use/worktree/git/bundle helpers use synchronous FS or `spawnSync`, blocking the Electron main process; tools do not expose a consistent abort path.
- Linux: `streamChat` has retries for HTTP errors but no inactivity timeout, and a broken stream has no Continue action; error cards only offer Retry.
- Linux UI: no command palette, no first-run guide, no storage/network/backup explanation, no visible read-only mode badge, no confirmation on file delete, no risk badge for destructive commands, tiny 8.5–9.5 px labels, no global `:focus-visible` or reduced-motion rules, heavy backdrop blur.
- Linux updater: only `APPIMAGE` self-replacement is installed automatically; directory/universal `.run`/tar.gz installs only download the artifact.
- macOS: URLSession request timeout is 600 s and there is no explicit partial-attempt Continue action; error card has Retry only.
- macOS: `Store` keeps `harness.corrupt-*.json` but no rotating backups and no automatic fallback/recovery notice; backup contains secrets without an explicit warning.
- macOS: no command palette; several animations ignore Reduce Motion; some icon/accessibility labeling and small fonts need tightening.
- macOS: heavy tools run synchronously on the caller (MainActor) actor during tool execution; cannot be moved wholesale without risking Swift 6 concurrency regressions, so move the heaviest pure operations (file search/read/JSON encode-decode) off the main actor where safe.
- Both: release docs/scripts support Developer ID + notarization, but ad-hoc is still the default and diagnostics do not report the signing mode; backup archives contain keys and need a warning.

### Scope

In scope:
- Linux: `src/main/{store,util,llm,app-controller,tools,main,updater,maintenance,bundles}.js`, `src/renderer/{app.js,parity.js,styles.css,index.html}`, `src/main/preload.js`, `scripts/make-linux-manifest.js`, `scripts/universal-installer.template.sh`, tests, README.
- macOS: `MelonHarnessV2/{Services/Store.swift,Services/MelonClient.swift,App/AppModel+Agent.swift,App/AppModel+Maintenance.swift,App/AppModel.swift,App/V2App.swift,Views/GlassRootView.swift,Views/GlassChatView.swift,Views/GlassComposer.swift,Support/GlassTheme.swift, new CommandPalette view}`, `Scripts/release.sh`/docs, self-test, README.
- Both: tests and evidence for each requirement.

Out of scope:
- Publishing commits/remotes, notarizing with real Apple credentials (none in environment), rebuilding/publishing Linux release artifacts (existing rc6 artifacts remain valid until next release), third-party dependency upgrades, redesigning the whole UI, changing the DSH contract.

### Assumptions

- macOS source can be built and self-tested locally with Xcode; if xcodebuild is unavailable the check is recorded as blocked, not silently passed.
- Linux tests remain dependency-free (`node --test tests/*.test.js`); Electron smoke is not available on this Mac but source + tests + packaged-artifact checks are required.
- Existing tests remain valid or are extended; no contract tests are weakened.
- Notarization credentials are external; the requirement is that the release script supports/validates Developer ID + notarization and diagnostics report signing status, not that this Mac's build is notarized.

### Requirements and acceptance criteria

- S-01 Linux durable store: writes keep 3 rotating backups (`harness.json.bak`, `.bak.2`, `.bak.3`); on corrupt/missing main, load falls back to the newest valid backup, preserves the corrupt file as `harness.corrupt-<ts>.json`, and exposes a recovery notice; saves are coalesced (debounced) with an explicit `flush()` used on quit/tests.
- S-02 Linux attachments: new image attachments are stored in `media/attachments/` with path + `file://` URL + mime/size; `harness.json` message/draft attachments contain no base64 `dataUrl`; legacy `dataUrl` still renders/sends; OpenAI payload loads image bytes from disk; UI shows image preview and size.
- S-03 Linux renderer performance: streaming deltas are flushed at most ~30 fps and replace only the target message row; `state:changed` is coalesced via `requestAnimationFrame`; `renderChat` preserves scroll position when the reader is away from the bottom and shows a "to bottom" control; long-chat DOM includes `content-visibility` containment.
- S-04 Linux async tools: `grep` and `glob` use async FS with cooperative cancellation (`ctx.signal`), document conversion/recalculate/render, CUA actions, worktree helpers and git status/diff/bundle clone no longer use `spawnSync` on the main process; aborting stops child processes.
- S-05 Linux stream resilience: `streamChat` enforces connect/idle timeouts (configurable), keeps partial assistant text/reasoning, and the error card offers Retry (`chat:retry`) and Continue (`chat:continue`) plus "Copy diagnostics"; continue preserves partial answer and asks the model to resume; partial output is saved before emitting the error.
- S-06 Linux UX trust/a11y: error cards with retry/continue/copy diagnostics; visible read-only badge; delete-file confirmation; risk badge on destructive bash commands; Settings "Data & network" section (paths, endpoints, backup warning); command palette (Ctrl/Cmd+K); first-run onboarding sheet (dismissible, non-blocking, hidden in smoke tests); global focus-visible, Esc/focus trap for overlays, reduced-motion, readable minimum 11 px labels, stronger secondary/tertiary contrast, lighter blur.
- S-07 Linux updater: non-AppImage directory installs are updated from the manifest's `tar.gz` asset (optional `tarGz` manifest field), verified by size/SHA-256 and installed via a safe swap script; AppImage path unchanged; manifest builder includes `tarGz` when present.
- S-08 macOS stream resilience: URLSession request/idle timeout reduced to a safe value (<=120 s), partial text/reasoning/tool output preserved on error, error text distinguishes timeout/disconnect, and error card offers Continue in addition to Retry and copy.
- S-09 macOS durable store: writes keep rotating backups (`harness.bak.1..3`), load falls back to newest valid backup on corrupt main, preserves corrupt file, records a recovery notice surfaced as a toast on launch; diagnostics reports signing/notarization status.
- S-10 macOS command palette: Cmd+K opens a searchable palette over core actions (new chat, open project, settings, model picker, panels, compact, diagnostics, backup), closes with Esc, respects Reduce Motion.
- S-11 macOS accessibility/visual: Reduce Motion honored for remaining animated transitions, key icon-only buttons have accessibility labels/help, small text minimum improved where safe, backup UI explicitly warns that the archive contains keys/tokens.
- S-12 macOS heavy work off caller actor: pure file search/read/image metadata operations and JSON encode/decode of large backups in ToolExecutor/Maintenance are executed in detached tasks where safe; no data races or self-test regressions.
- S-13 Shared safety: destructive actions confirmation/risk indication on both platforms (file delete + destructive bash badge, high-impact actions show warning); backup/settings explain local key storage and network endpoints.
- S-14 Tests/docs: Linux tests extended (store backup/debounce, attachments, stream timeout/partial/continue, async grep/cancel, updater tar.gz, command palette onboarding smoke via DOM if feasible, settings/read-only); macOS self-test checks extended for Store backups, recovery and Continue/error actions; READMEs updated; all required gates pass.
- S-15 Contract preserved: Linux 88 canonical/37 aliases/17 plugins, core manifest layer, existing tests; macOS self-test remains green; no regression in existing tool/plugin contract.

### Check plan

1. Linux: `npm test` (all tests, extended), `node --check` on JS, `bash -n` on scripts.
2. Linux: targeted scripts verifying attachment JSON has no base64, backup rotation/recovery, stream timeout/continue, updater tar.gz planning, command palette/overlay DOM through node/jsdom only if available; otherwise unit-level renderer helper tests.
3. macOS: `xcodebuild` via `Scripts/build.sh` (or `Scripts/ci.sh` self-test with mock server) — required if Xcode works; record exact result. If the toolchain fails for environmental reasons, record it explicitly and do not claim PASS on unrun gate.
4. Review: inspect actual diffs, map S-01..S-15 to evidence, update record with PASS/FAIL, repair within bounds, final verdict starts with `SPECLOOP PASS` or `SPECLOOP BLOCKED`.



## EVIDENCE

### Project state and fingerprints

- Mode: default (single-record, self-review).
- Repository state: `/Volumes/Z Slim/Melon Harness`, `Linux version`, and `Melon Harness V2` are plain folders (no git repository, no revision). No commits, branches, pushes, releases or deployments were made.
- Baseline: working tree at the start of this loop; all changes are uncommitted filesystem edits in `Linux version/`, `Melon Harness V2/` and this record.
- Scope respected: Linux version remains `0.3.0-rc6`; existing `Linux version/dist` release artifacts were not rebuilt or uploaded. macOS release directory was not regenerated; local `dist/Melon Harness.app` and DMG were rebuilt for verification.

### Changes by area

- Linux store/attachments: `src/main/store.js` (three rotating `harness.json.bak[.2|.3]` copies, corrupt file preservation `harness.corrupt-<ts>.json`, fallback + `recoveryNotice`, 200 ms debounced save with `flush()`/`dispose()`, `media/attachments/` file storage, legacy `dataUrl` migration, exported `normalizeAttachmentRecord`); `src/main/app-controller.js` (flush/dispose on cleanup, attachment file persistence on send/draft, runtime paths/backups/recovery notice, `continueLastTurn()` + continuation prompt in `runAgent`, partial answer persistence/flush before `chat:error`, async git init/status/diff via `runProcess`); `src/main/util.js` (`runProcess`).
- Linux stream/tools: `src/main/llm.js` (connect 90 s / idle 60 s stream timeouts, abort-linked controller, `error.partial`, file-backed image payloads); `src/main/tools.js` (async `glob`/`grep` with abort checks, async Office/PDF/OCR and document convert/recalculate/render using `spawnAsyncCollect`, async worktree git, Computer Use moved into an eval worker with synchronous `cua.*` API preserved, main-process `spawnSync` removed); `src/main/bundles.js` (async git clone); `src/main/updater.js` + `scripts/make-linux-manifest.js` (optional `tarGz`, directory update download/verify/extract/swap script); `src/main/maintenance.js` (diagnostics data/attachments/backups/network/core lines); `src/main/main.js`, `src/main/preload.js` (`chat:continue`, command palette menu/IPC).
- Linux renderer: `src/renderer/app.js` (30 fps delta throttling patching only the target assistant card, rAF-coalesced state rendering, scroll preservation + “Вниз”, attachment previews/size, read-only styling, destructive-command risk badge, error-card Continue/Retry/Diagnostics/Settings, delete confirmation, command palette + Ctrl/Cmd+K, onboarding visibility/smoke guard, focus trap, startup recovery toast); `src/renderer/parity.js` (scroll-preserving chat render, read-only topbar badge, single “Данные и сеть” settings section with backup/TLS warnings and non-duplicated actions, palette/onboarding overlays, command dispatch); `src/renderer/styles.css` (focus-visible, reduced motion/transparency, minimum 11 px font sizes, stronger secondary/tertiary contrast, lighter blur, content-visibility, new components); `src/renderer/index.html` (`file:` images, phase/context hosts).
- macOS: `Services/Store.swift` (rotating `harness.bak.1..3.json`, corrupt preservation, fallback + recovery notice); `Services/MelonClient.swift` (90 s request timeout); `App/AppModel.swift`, `AppModel+Agent.swift`, `AppModel+Maintenance.swift` (startup notice, `continueLastTurn` + continuation prompt, partial-answer hint, timeout/network error texts, diagnostics data/backups/network/signing+notarization, diagnostics copy, backup secret warning); `App/AppModel+AuditChecks.swift`, `AppModel+SelfTest.swift`, `Scripts/mock_melon_server.py` (new self-test checks and stream-error/continue scenario); `App/V2App.swift`, `Views/GlassRootView.swift`, `GlassChatView.swift`, `GlassComposer.swift`, `SettingsGlassView.swift`, `GlassCommandPalette.swift` (⌘K palette, error actions, risk badge, read-only/settings warnings, startup toast); `Support/GlassTheme.swift` and Views (`accessibilityReduceMotion` on all explicit animations/transitions, minimum 10 pt glass text); `Services/ToolExecutor.swift` (file tools detached outside MainActor, PDF/Office on MainActor); `README.md`; `Design/selftest-headless.log`.
- Linux tests/docs: `tests/store.test.js`, `tests/llm-updater.test.js`, `tests/controller.test.js`, `tests/tools.test.js`, `tests/maintenance.test.js`, new `tests/ux.test.js`, `README.md`.

### Required checks (current state)

| Check | Command | Result |
| --- | --- | --- |
| Linux unit/integration tests | `cd "Linux version" && npm test` | PASS — `tests 96`, `pass 96`, `fail 0` |
| Linux JS syntax | `node --check` on `src/main/*.js src/renderer/*.js scripts/*.js tests/*.js tests/fixtures/*.js` | PASS — 0 failures |
| Linux shell syntax | `bash -n scripts/*.sh` | PASS — 0 failures |
| macOS CI (build + DMG + self-test + browser self-test) | `cd "Melon Harness V2" && ./Scripts/ci.sh` (unconfined) | PASS — `** BUILD SUCCEEDED **`, `Архитектуры: x86_64 arm64`, `DMG: .../dist/MelonHarness-0.3.0-rc5.dmg`, `SELF-TEST PASSED`, `BROWSER SELF-TEST PASSED`, `CI passed` |
| macOS build details | `codesign --verify --deep --strict`; `lipo -archs`; `codesign -dv` | PASS — universal `x86_64 arm64`, `Signature=adhoc`, verified |
| macOS self-test | `--self-test --self-test-base-url http://127.0.0.1:18771/v1 --project-path /tmp/melon-ci-project --store-dir /tmp/melon-ci-store` | PASS — `Проверок: 627 · провалов: 0`, `EXIT=0`; log saved to `Melon Harness V2/Design/selftest-headless.log` |
| Python mock syntax | `python3 -c "compile(open('Scripts/mock_melon_server.py')...)"` | PASS — `PY_OK` |

Not run / limitations recorded explicitly:
- Linux Electron GUI smoke test is not runnable on this macOS host (no Linux display/Electron runtime); renderer behavior is covered by node tests plus a Node `vm` DOM smoke harness (command palette, onboarding, read-only badge, settings section, error actions, risk badge, attachment preview), and static checks for styles/keyboard handling. Existing rc6 packaged artifacts were not rebuilt.
- `jsdom` is not installed; no new dependency was added. The DOM smoke uses a small in-test `vm` + stub-DOM harness instead.
- macOS `ci.sh` was run with `unconfined: true` because sandbox blocks `hdiutil` DMG creation and AppKit/PDFKit registration in headless self-tests (earlier confined run failed with `hdiutil: create failed` and PDFKit abort); with unconfined it passed end to end. Browser self-test was run by `ci.sh` and passed.

## REVIEW

Reviewer isolation: **self-review** (no independent reviewer context available). Every finding below was checked against files on disk and fresh check output.

| ID | Verdict | Evidence / notes |
| --- | --- | --- |
| S-01 | PASS | `Store` rotates `.bak`, `.bak.2`, `.bak.3`, preserves corrupt main and falls back with `recoveryNotice`, debounce + `flush()`/`dispose()` on quit/cleanup. Verified by `store keeps three rotating backups, debounces writes and recovers from corrupt JSON`, controller recovery-metadata test, and macOS `S-09` rotation/recovery self-test checks. |
| S-02 | PASS | `saveAttachment()` stores files under `media/attachments/` with path/URL/mime/size and empty `dataUrl`; legacy `dataUrl` migrates on load and still renders/sends; `attachmentImageDataURL()` reloads bytes from disk. Verified by store attachment/migration test, file-backed OpenAI payload test, controller send/draft attachment test, and renderer DOM smoke (`attach-thumb`, `file://` URL, `2.0 КБ`). |
| S-03 | PASS | `chat:delta` throttled to 33 ms, `updateStreamingMessage()` patches only `.assistant-card` and restores previous scroll; `state:changed` coalesced through `requestAnimationFrame`; `renderChatParity()` preserves scroll and renders `.scroll-bottom`; `.message-row` has `content-visibility: auto`. Verified by `tests/ux.test.js` static checks and code inspection (`app.js`, `parity.js`, `styles.css`). |
| S-04 | PASS | `grep`/`glob` async with `ctx.signal`; Office/PDF/OCR + document convert/recalculate/render use async child processes; CUA runs in an eval worker while preserving synchronous `cua.*` API; git/worktree/bundles use `runProcess`/async; main-process `spawnSync` removed (only inside worker). Tests verify abort error for grep/glob/cua, main event loop tick during a 250 ms CUA script, and prompt abort of a 5 s CUA script (<2.5 s). Note: `cua_run_code` is now async like document tools, so nested calls from `run_code` report the existing “async tool” message; direct calls are unchanged. |
| S-05 | PASS | Configurable connect/idle timeouts, abort-linked controller, `error.partial` on timeout/abort/stream error; controller preserves text/reasoning, flushes before `chat:error`, offers Retry/Continue/Diagnostics in renderer, and `continueLastTurn()` sends a continuation prompt while keeping the partial message. Verified by stream timeout/abort test, controller continue test (checks request contains prompt + partial answer and persists cleanly after reload), DOM error-card test, and `chat:continue` IPC/preload/main checks. |
| S-06 | PASS | Error-card actions, read-only topbar badge + composer styling, delete confirmation with danger modal, destructive bash/pwsh risk badge, “Данные и сеть” section (paths, endpoints, backup-key warning, TLS warning), Ctrl/Cmd+K command palette with filtering, dismissible first-run onboarding hidden in smoke tests, global `:focus-visible`, Esc/focus trap, reduced motion/transparency, minimum 11 px text (all <11 px CSS sizes raised), higher secondary/tertiary contrast, reduced blur. Verified by DOM smoke (palette filter/dialog, onboarding show/hide conditions, read-only badge, single set of settings actions, risk badge, error buttons), static UX tests, and DOM smoke onboarding now also shows after sign-in when no threads exist. |
| S-07 | PASS | Manifest validation accepts optional `tarGz`; `make-linux-manifest.js` emits `tarGz`; directory updater selects tar.gz, verifies size/SHA-256, extracts, checks `melon-harness`, and swaps via positional swap script; AppImage path retained. Verified by manifest validation, manifest builder test, directory detection/script test, and integration test that downloads a real local tar.gz and confirms the new binary launches (`launched` marker). |
| S-08 | PASS | Request timeout reduced to 90 s; timeout/network errors produce distinct Russian messages; partial text/reasoning/tool calls are preserved and error card offers Continue/Retry/Diagnostics. Self-test performs a real mock stream error, verifies partial answer + hint, invokes Continue, verifies mock receives partial assistant text and continuation prompt, and final answer contains `CONTINUE-OK-MARKER`; errorAssistantText timeout/network checks pass. |
| S-09 | PASS | macOS Store keeps `harness.bak.1..3.json`, preserves corrupt file, recovers newest valid backup, exposes notice surfaced via `startupNotice` toast; diagnostics include data dir, backups, network and signing/notarization status. Verified by 4 new self-test checks (including corrupt recovery + notice + corrupt file) and diagnostics checks; `codesign` ad-hoc/non-adhoc branch reports notarization validation for signed bundles. |
| S-10 | PASS | ⌘K menu command sets `showCommandPalette`; `GlassCommandPalette` provides filterable core actions (new chat, project, settings, model, compact, continue/retry, history, right bar/panels, diagnostics export/copy, backup/restore, updates), Esc/↑↓/Enter handling, focus on appear, accessibility labels, Reduce Motion animation guard. Verified by build and code review; no automated UI click test (headless self-test environment). |
| S-11 | PASS | All explicit `.animation(...)`/`withAnimation(...)` in Views/App/Support are guarded by Reduce Motion (model transitions use `reduceMotionEnabled`; ButtonStyle animations receive the environment flag from their view; remaining `TimelineView` shimmers are decorative). Key icon-only controls have labels/help; `.glass`/`.glassMono` sizes below 10 pt raised to 10 pt; backup warning text present in Settings and backup toast. Verified by grep audit, build, and self-test. |
| S-12 | PASS | `ToolExecutor` runs glob/grep/read/read_image/write/edit/apply_patch/str_replace_editor/skill in `Task.detached`; Store encodes/writes state on a background utility queue; PDF/Office stay `@MainActor` to avoid PDFKit crash (previous detached attempt crashed; self-test verifies). Backup/restore ZIP flows still use synchronous `ditto` in modal actions (user-initiated, outside tool loop) — noted as residual design boundary, not a regression. No data races observed; all self-tests pass. |
| S-13 | PASS | Both platforms confirm file deletion (Linux danger modal; macOS destructive alert), mark destructive bash commands with a risk badge, and explain local keys/backups/network endpoints in settings; Linux delete and risk badge verified in DOM smoke; macOS alert/badge/warnings verified in code and build. |
| S-14 | PASS | Linux tests increased from 82 to 96 (store backup/debounce/recovery, attachments + migration, stream timeout/partial, controller continue, recovery metadata, async cancellation/CUA worker/abort, manifest tarGz, directory updater integration, diagnostics fields, renderer static + DOM smoke). macOS self-test increased from 615 to 627 and passes 627/627. Both READMEs updated with features, test counts, and commands. Full `ci.sh` passed on current state. |
| S-15 | PASS | Linux tool contract test still passes 88 canonical / 37 legacy aliases / 17 plugins; core manifest tests pass; macOS self-test 627/627 including 88/37 contract checks; no tool/plugin schema renames or removals. Linux version stays `0.3.0-rc6`; no release artifacts were rebuilt or published. |

Open findings at end of REVIEW: none.

## LOOP

- BUILD iterations before first recorded REVIEW: multiple (implementation followed by Linux `npm test` / `node --check` / `bash -n`, macOS xcodebuild + self-test cycles). Build-time fixes included: restoring the missing Linux continuation prompt in `runAgent`, keeping the partial message final timestamp so reload does not mark it interrupted, removing duplicate Linux settings action buttons, enabling first-run onboarding after sign-in when no threads exist, replacing `spawnSync` in CUA with a worker and adding main-loop/abort tests, and fixing the macOS backup-recovery self-test expectation (newest backup is the previous main `p3`).
- REPAIR rounds after REVIEW: 0 (all S-01..S-15 passed on the first complete REVIEW; all gates rerun on the final state after the last source edit).
- Cumulative repair count: 0.
- Per-finding attempts/outcomes: all 15 requirements PASS on attempt 1 of the recorded REVIEW; no unresolved or blocked findings.
- Gate freshness: Linux `npm test` 96/96 and syntax checks rerun after the last Linux edit (`app-controller.js`, `app.js`, tests, `styles.css`); macOS `Scripts/ci.sh` rerun after the last macOS edit (Reduce Motion button-style propagation, 10 pt minimum, README) and passed end to end (`CI passed`, self-test 627/627, browser self-test passed).
- Final verdict: **SPECLOOP PASS**
