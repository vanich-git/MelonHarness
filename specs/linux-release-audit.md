# SpecLoop record: Linux release audit and rc6 release (Melon Harness Linux)

- Task slug: `linux-release-audit`
- Mode: default (single-file record; self-review only, no independent reviewer context)
- Baseline revision: no git repository in `/Volumes/Z Slim/Melon Harness` or `Linux version`; baseline is working tree as of 2026-12-25 before repairs.
- Baseline project fingerprint: `171c8189610e9d6fdb6692c3be125d1a0cfdfefe77b48f24871112592916c962` (initial audit baseline).
- Current project fingerprint: `6ce099cc51057156adf33d522e9a09d8c05cfb8b8ef2ced4ad85d247e1041f35` (sha256 over path+sha256 of 41 files: `package.json`, `README.md`, `scripts/*`, `src/main/*.js`, `src/renderer/*.js`, `src/renderer/*.html`, `src/renderer/*.css`, `src/renderer/vendor/*.js`, `tests/*.test.js`, `tests/fixtures/*.js`).
- Spec fingerprint: `1ecd6d83bfec6007f3b839a03e5faeb0837a9ce327f7f496d05a139411a7ee27` (sha256 of the SPEC section below, excluding this header line).
- Cumulative repair count: 2 (repair 1: initial smoke nondeterminism/fixture; repair 2: follow-up parity/usability/release repair pass F-02..F-12).
- Phase: COMPLETE — release `0.3.0-rc6` published and verified live.
- Reviewer isolation: self-review (same agent that built the changes); not an independent reviewer context.
- Final verdict: **SPECLOOP PASS**.

## SPEC

### Objective

Audit and repair the Linux desktop app in `/Volumes/Z Slim/Melon Harness/Linux version`, deliver full parity with macOS Melon Harness V2 / DeepSeek Harness 0.3.0-rc5 («Должен быть паритет всего!»), rerun the complete gate, and ship a working Linux release. Follow-up request after the previous BLOCKED report: «Продолжай все исправлять полностью! Используй скилл specloop! Мне нужно рабочее приложение на Линукс!» — this authorized completing the exact next action named in the prior record: bumping to a new version, rebuilding, uploading to melon.su and verifying the live manifest.

### Current behavior (baseline / prior state)

- Initial baseline: 32 unit tests; multiple audit defects (overlay closing, navigation isolation, webview hardening, thread/project consistency, pending question cleanup, config/provider validation, MCP/updater/tool sandbox issues, crash recovery, image attachments, git fallback, docs mismatch). Previously published rc5 artifacts were stale.
- Before this follow-up: 68 tests passed, 28 smoke checks passed, local rc5 artifacts rebuilt but server still served old rc5; missing or broken parity surfaces remained (no slash commands `/side`, `/goal`, `/office`; no goal bar or plan approval bar; queue header lacked actions and edit used a modal; no project Run panel/process manager; stop did not kill running bash or clear pending question UI; stopped chat queue lingered; subagent model selection changed the active chat model and was not persisted independently; global reasoning effort absent from model picker; MCP OAuth could not be cleared; SSE tail without newline dropped; `session_send_message` rejected the `text` alias; bundle/marketplace fetch had no timeout; no diagnostics/backup/restore or import-chat menu; duplicate summary in system prompt).

### Scope

In scope:
- Complete `Linux version` source: `src/main/*.js` including `run.js` and `maintenance.js`; `src/renderer/app.js`, `parity.js`, `index.html`, `styles.css`, `vendor/qrcode.js`; `scripts/*`; `package.json`; `README.md`; all tests/fixtures.
- Full parity: 88 canonical DSH tools + 37 hidden legacy aliases, 17 plugins, all macOS feature surfaces, run/stop/queue/goal/plan parity, diagnostics/backups, menus.
- Build all 3 architectures × 3 formats (`tar.gz`, `AppImage`, `deb`), publish rc6 to `https://melon.su/apps/melon-harness/linux/`, verify checksums and live updater.
- Verification: unit tests, JS/bash syntax, renderer DOM tests (jsdom scratch harness), Electron smoke tests on production x64 tar.gz and AppImage, artifact manifest/checksums, parity cross-check against macOS design baseline, secret scan, `npm audit`.

Out of scope:
- macOS project source changes, code signing/repositories, independent side-by-side UI test against a running macOS build, native runtime smoke on arm64/armv7l hardware.

### Assumptions

- Linux app is an independent Electron/JavaScript implementation, not a Swift fork; platform-specific differences documented in README are honest differences.
- User's follow-up request authorizes the rc6 version bump and publication of repaired Linux artifacts; old rc5 server files remain for rollback, `latest.json` points to rc6.
- Optional Linux tools (LibreOffice, poppler, tesseract, X11 utilities, git, `script`, `pwsh`, `unzip`) remain optional and documented.
- Existing Electron 42 / electron-builder 26 setup and `asar: false` stay unchanged.

### Requirements and acceptance criteria

Stable IDs; each must be verified by a check or test before PASS.

- R-01 Renderer overlays: clicks inside settings/model picker/modal do not close; backdrop/close/Escape does.
- R-02 External links and navigation isolation: http(s) links open in system browser; main window cannot navigate away; `setWindowOpenHandler` denies.
- R-03 Webview hardening: `will-attach-webview` strips preload, disables node integration, validates src, sandbox/contextIsolation.
- R-04 Single instance and quit lifecycle: second instance does not create windows/controllers; `before-quit` awaits `cleanup()` once.
- R-05 Thread/project consistency: thread create/select/fork/delete keeps `selectedProjectID` and topbar workspace aligned.
- R-06 Agent stop/cleanup: `stopAgent` rejects pending questions, aborts agent, aborts subagents; cleanup terminates jobs/terminals/run/browser/remote.
- R-07 Config/provider/model validation: Base URL normalization, provider validation, cache invalidation, model selection fallback.
- R-08 MCP: homedir paths, initialized notification, bounded buffers, env validation, OAuth cache/headers, bundle servers, prompts, explicit OAuth clear.
- R-09 Updater: exact-arch asset, host validation, timeout, backpressure/temp cleanup, size+SHA-256, safe AppImage installer.
- R-10 Tools: sync access enforcement, background timeout/SIGKILL escalation, document pages, im history filters, run_code limits, dead code removed.
- R-11 Store crash recovery: unfinished assistant/subagent runs finalized as interrupted; corrupt config normalized.
- R-12 Image attachments: `image_url` data URLs sent when toggle on; text/file notes included.
- R-13 Git panel: PATH git lookup, clean missing-git/non-git handling, worktree `.git`, git init, PR URL.
- R-14 Settings/account UX: read-only account key/copy, MCP env validation, provider model options, remote QR/devices, language/context/proxy/subagent model.
- R-15 Docs/build consistency: README and build script agree on supported architectures, optional deps, limitations, current test/smoke counts; ia32 rejected; version centralized.
- R-16 Security/no secrets: no real credentials/private keys in tree; preload IPC allowlists; escaping; CSP; webview/navigation isolation; remote tokens 0600.
- R-17 Regression coverage: tests cover controller/updater/MCP/tools/llm/store/git features; all pass.
- R-18 Release gate: `npm test`, syntax, x64 tar.gz + AppImage smoke 31 checks, 3-arch manifest/checksums, live manifest read-only check, secret scan, docs consistent.
- R-19 Verdict honesty: PASS only when all required checks pass and no blocker remains; blockers recorded with exact next action.
- R-20 Tool/plugin parity: 88 canonical tools exactly match macOS baselines (86 catalog + `cua_run_code`, `subagent_fork`); 37 legacy aliases hidden but resolvable; 17 plugin ids match macOS `PluginID`; required plugins; browser canonical `stagehand_*` with hidden `browser_*`.
- R-21 Subsystem parity: LSP stdio, bundles/marketplace/skills, remote HTTP/QR/pairing, DeepSeek import, subagent loops/control, workflow engine, queue, context compaction, IM media/Telegram, worktrees/team tasks/schedules/goals/session query/host tools/deps, documents/presented, git init/PR.
- R-22 Renderer parity: topbar chips, 5 settings tabs, providers/plugins/MCP/files/changes/terminal/document/review/session/timeline/subagent panels, chat chunks/query nav, limits popover, login overlay, queue card, presented chips, markdown file links, drag-drop/paste, voice, menu commands, update toast, unread badges.
- R-23 Parity regression coverage: `tests/parity.test.js` and existing tests cover contract and subsystems.
- R-24 Stop correctness: foreground `bash`/`pwsh` honors abort signal and kills process group; pending question emits `question:answered` and UI card clears; stopped chat's queue is cleared; incomplete tool calls marked stopped; running subagents cancelled; queue resumes after normal completion.
- R-25 Slash commands: `/side [prompt]` creates side chat (and sends prompt), `/goal [text]` sets/shows goal, `/office <task>` transforms into Office prompt; command draft is cleared from the source chat before creating side chat.
- R-26 Goal/plan UI: goal bar with complete/remove actions; plan approval bar shown when Plan Mode is pending and chat has messages; approve action sets `planApproved` and continues execution.
- R-27 Queue UI: header always shows return-to-composer and remove actions; expanded rows have per-item actions with numbering; edit returns text and attachments to composer and removes the queue item.
- R-28 Project Run: Run/Stop panel in terminal panel; suggestion detection for package managers/Cargo/Go/Compose/Python/Swift/static; streams output; truncates/cleans ANSI/CR; detects local URL, emits state, opens browser panel; stop kills process tree; command saved per project or default workspace; starting a new run replaces old run cleanly.
- R-29 Subagent/reasoning settings: subagent provider/model saved independently without changing active chat model/provider; provider deletion clears subagent selection; global `reasoningEffort` validated, sent to API and exposed in model picker; Plan Mode toggle resets active thread approval.
- R-30 Reliability fixes: MCP OAuth explicitly cleared when `oauth: null`; bundle/marketplace fetches have timeouts and ZIP decompression output limit; SSE final line without newline flushed; `session_send_message` accepts `text` alias; no duplicate thread summary in system prompt; queue/blank body handling remains safe.
- R-31 Diagnostics/backup/menu parity: diagnostics text without secrets; backup ZIP of settings/account/MCP/schedules/tasks/IM/LSP/bundles/skills; restore validates harness.json before replacing data and reloads state; menu items for import chat, clear/archive chat, voice/speak, Melon API diagnostics/backup/restore/docs/model picker; settings System buttons.
- R-32 Release rc6: `package.json` version `0.3.0-rc6`, README examples updated, 3-arch 9-package build with manifest/checksums, all packages+sha+latest.json uploaded to `/var/www/melon/apps/melon-harness/linux/`, server checksums verified, live manifest matches local hashes/sizes, `AppUpdater` reports rc6 available for rc5 and uptodate for rc6.
- R-33 Final gate: `npm test` 77/77; syntax/bash OK; jsdom renderer suites 27+20+36=83/83 with 0 jsdom errors; production x64 tar.gz and AppImage smoke 31/31 each; checksums 9/9; secret scan clean; `npm audit --omit=dev` 0; dev-only transitive audit noted; local dist populated; temp server files/Docker image and local node_modules symlink removed.

### Edge/failure behavior

- Invalid Base URL/provider URL -> user-visible error, state unchanged.
- Missing MCP env KEY=VALUE -> toast error, no partial save.
- Missing git -> `{isGit:true,...}` error message; non-git -> `{isGit:false,...}`.
- Updater size/SHA mismatch -> temp dir removed, phase failed.
- Webview non-http(s) src -> blank/blocked, no preload; external navigation prevented.
- Interrupted assistant/subagent on load -> error card with «прерван».
- `document_render` pages validation; invalid pages -> error.
- Run: missing command/folder -> clear error; non-zero exit shown in output; process ignoring SIGTERM SIGKILLed after 1.2 s.
- Backup invalid ZIP/harness -> error before touching live data.
- Stop during ask_user_question or bash -> prompt resolves skipped and UI clears; bash killed promptly; no extra model call.
- SSE without trailing newline -> final event still parsed.

### Check plan

Required checks (all must pass for PASS):
1. `npm test` (expect 77 tests, all pass); `node --check` all JS; `bash -n` scripts.
2. Renderer DOM verification (jsdom scratch harness outside project): render suite (27), action suite (20), new-features suite (36); 0 errors.
3. Electron smoke: rebuilt rc6 x64 `.tar.gz` and `.AppImage` from production path under Ubuntu 24.04/Xvfb; both print `SMOKE_TEST_PASSED 31`.
4. Artifact gate: 9 packages rc6, 9 `.sha256` verify, `latest.json` schema/URLs/hashes/sizes, no `._*` in tar, package.json version rc6 inside tar, deb control fields.
5. Parity cross-check against macOS design baseline (88/37/17 exact).
6. Release/live gate: all 18 rc6 files present on server with `sha256sum -c` 9/9 OK; `latest.json` uploaded last; live manifest equals local; `AppUpdater` rc5 -> available rc6, rc6 -> uptodate.
7. Secret scan clean; no node_modules symlink left; server temp/Docker image cleaned.
8. `npm audit` best-effort (prod 0; dev transitive count recorded).

### Done criteria

All R-01..R-33 requirements PASS on the current tree; all required checks pass; release rc6 is live and verified; no unresolved finding or blocker remains.

## EVIDENCE

- Unit gate: `npm test` / `node --test tests/*.test.js` -> **77 tests, 77 pass, 0 fail** (tests added: `tests/run.test.js` 3 tests, `tests/maintenance.test.js` 1 test, controller +3, parity +2; controller version assertion now reads `package.json`).
- Syntax gate: `node --check` over all `src/main/*.js`, `src/renderer/*.js`, `scripts/*.js`, `tests/*.js`, `tests/fixtures/*.js` -> **SYNTAX_OK**; `bash -n scripts/*.sh` -> OK.
- Renderer verification (jsdom 26 scratch harness in `/tmp/melon-jsdom`, not a project dependency):
  - render suite: 27/27 (panels files/browser/changes/terminal/document/codeReview/session/timeline/subagent; 5 settings tabs; overlays; provider/MCP editors; question/composer/theme states) — 0 jsdom errors.
  - action suite: 20/20 (provider/mcp single save, limits, queue, new chat, composer send, login card/skip, menu command, plugin toggle, files editor save) — 0 jsdom errors.
  - new-features suite: 36/36 (`/goal` + bar complete/clear, `/side`, `/office`, queue header/edit-to-composer/attachments/remove, Run start/output/URL/browser open/reopen terminal/stop, plan approval bar + continuation, model picker global reasoning effort + selection, subagent provider/model independent save, system diagnostics/backup/restore buttons, menu open-url/import-chat/model-picker/test-connection) — 0 jsdom errors.
- Electron smoke gate (Ubuntu 24.04 Docker, Xvfb, `--no-sandbox --disable-gpu --smoke-test`, isolated temp home/workspace fixture) on **production** files after final upload:
  - `MelonHarness-0.3.0-rc6-linux-x64.tar.gz` -> **SMOKE_TEST_PASSED 31**, EXIT=0.
  - `MelonHarness-0.3.0-rc6-linux-x64.AppImage` (`APPIMAGE_EXTRACT_AND_RUN=1`) -> **SMOKE_TEST_PASSED 31**, EXIT=0.
  - All checks passed including new `run panel renders in terminal panel`, `queue header actions`, `goal bar renders`; no failures.
- Artifact gate (`/tmp/melon-linux-out-rc6-final` == `Linux version/dist`):
  - 9 packages for `0.3.0-rc6` (x64/arm64/armv7l × tar.gz/AppImage/deb); all 9 `.sha256` files verified locally (9/9 OK).
  - `latest.json`: schema 1, version `0.3.0-rc6`, publishedAt `2026-12-25T12:02:08Z`; assets:
    - x64 AppImage `55e0676eee9e0fcc30c7fa71eef8ef21b991281e6bcb8e8da4f92646a6cc09a9` size 128382003
    - arm64 AppImage `e31aa48171425bb4e8e39104712d516a7ed20dffce75c09adede8f289af575a9` size 129789793
    - armv7l AppImage `25d12bae4f7417a9ee2126983469caf51754a778f64a51d526ff44c1e4eae969` size 125799917
  - x64 tar contains `resources/app/package.json` with `"version": "0.3.0-rc6"`, `src/main/run.js`, `src/main/maintenance.js`; no `._*` entries.
  - deb control: Package `melon-harness-linux`, Version `0.3.0~rc6`, Maintainer `Melon <support@melon.su>`, Homepage `https://melon.su/apps/melon-harness`.
- Release/live gate:
  - Server `/var/www/melon/apps/melon-harness/linux/`: 18 rc6 files (9 packages + 9 `.sha256`); `sha256sum -c` -> **9/9 OK**; `latest.json` uploaded last (mode 644).
  - Live `https://melon.su/apps/melon-harness/linux/latest.json`: HTTP 200, version `0.3.0-rc6`, publishedAt `2026-12-25T12:02:08Z`; all 3 asset URLs/hashes/sizes match local `latest.json` and local files (`LIVE_MANIFEST_MATCH true`).
  - `AppUpdater` for `0.3.0-rc5` -> `available: true`, phase `available` version `0.3.0-rc6`, `hasUpdate: true`.
  - `AppUpdater` for `0.3.0-rc6` -> `available: false`, phase `uptodate` version `0.3.0-rc6`, `hasUpdate: false`.
  - Server temp `/root/melon-audit` and Docker image `melon-linux-smoke-audit` removed after tests; old rc5 files remain in production directory for rollback.
- Parity contract cross-check: Linux `CANONICAL_TOOL_NAMES` = 88 == macOS baseline `catalogToolsList` (86) + `dynamicTools` (`cua_run_code`, `subagent_fork`) -> exact match; legacy aliases 37; plugins 17 match macOS `PluginID`; all 118 macOS compatibility tool references resolve.
- Security/audit: secret scan of project tree (excluding dist/package-lock) -> **CLEAN** (no real keys; test fixture `sk-super-secret` is test-only); only Node builtin external require found (`string_decoder`); `npm audit --omit=dev` -> 0 vulnerabilities; full `npm audit` -> 10 dev transitive (6 moderate, 4 high via electron-builder/tar/node-gyp), no runtime dependencies.
- Tree hygiene: `Linux version/dist` contains final rc6 artifacts; local `node_modules` symlink removed; final project fingerprint `6ce099cc51057156adf33d522e9a09d8c05cfb8b8ef2ced4ad85d247e1041f35` (41 files).
- Current implementation files added/changed in repair 2: `src/main/run.js`, `src/main/maintenance.js`, `src/main/app-controller.js`, `src/main/llm.js`, `src/main/tools.js`, `src/main/mcp.js`, `src/main/bundles.js`, `src/main/store.js`, `src/main/main.js`, `src/main/preload.js`, `src/renderer/app.js`, `src/renderer/parity.js`, `src/renderer/index.html`, `src/renderer/styles.css`, `package.json` (rc6), `README.md`, tests (`run`, `maintenance`, `controller`, `parity`).

## REVIEW

Reviewer isolation: **self-review** (same agent; no independent reviewer context available). All statuses verified by commands on the current tree.

- R-01 PASS — overlay handling; smoke settings/limits checks; render/action suites.
- R-02 PASS — external-link interception + navigation isolation; smoke external link checks.
- R-03 PASS — `will-attach-webview` hardening; static review + smoke.
- R-04 PASS — single-instance guard, async `before-quit` cleanup; controller cleanup now also closes Run.
- R-05 PASS — controller project/thread consistency; controller tests.
- R-06 PASS — stopAgent clears pending questions with `question:answered`, drops stopped queue, aborts subagents; cleanup closes run/jobs/terminals/browser/remote; controller tests.
- R-07 PASS — validation/normalization/cache/fallback; controller tests.
- R-08 PASS — MCP paths/init/buffers/env/OAuth/bundle servers/prompts/explicit OAuth clear; `mcp.test.js` + parity tests.
- R-09 PASS — updater architecture/hosts/timeout/stream/SHA/size/AppImage script; `llm-updater.test.js` + live rc5->rc6 check.
- R-10 PASS — tools sandbox/timeouts/pages/history/run_code; `tools.test.js`.
- R-11 PASS — interrupted message/subagent normalization; `store.test.js`.
- R-12 PASS — image_url payload + text attachments; `llm-updater.test.js`.
- R-13 PASS — git PATH fallback/missing/non-git/PR URL; tests.
- R-14 PASS — settings parity, provider model options, remote QR/devices; `parity.test.js` + smoke + jsdom.
- R-15 PASS — README/build/version consistent (77 tests, 31 smoke, rc6); static check.
- R-16 PASS — secret scan clean, preload allowlist verified (all used invoke/event channels registered & allowed), CSP, escaping, isolation.
- R-17 PASS — 77/77 tests pass including new regressions.
- R-18 PASS — full gate completed on current tree (77 tests, syntax, 83 jsdom checks, 31/31 smoke both x64 formats, 9/9 checksums, live manifest, secret scan).
- R-19 PASS — previous BLOCKED report named exact next action; this pass completed it and verified live.
- R-20 PASS — 88 canonical exact baseline match, 37 legacy hidden/resolvable, 17 plugins exact, required plugins, browser canonical/alias mapping.
- R-21 PASS — all parity subsystems implemented and covered by tests; platform differences documented.
- R-22 PASS — renderer parity implemented; render/action/new-features jsdom suites + Electron smoke verify new and existing UI.
- R-23 PASS — `tests/parity.test.js` + fixtures + new run/maintenance/controller tests pass.
- R-24 PASS — `spawnShell` abort kills process group; stopAgent clears queue/emits question event/marks incomplete calls/cancels subagents; new controller tests (`stopAgent drops …`, `stopAgent aborts a running bash tool …` 325 ms instead of 10 s timeout) pass.
- R-25 PASS — `/side`, `/goal`, `/office` implemented in `sendComposer`; `/side` clears saved draft with carried attachments before creating side chat; jsdom new-features checks pass (`/side` creates side chat, `/goal` sets goal + sends prompt, `/office` transforms).
- R-26 PASS — `renderGoalBar`/`renderPlanApprovalBar` rendered in composer stack with actions; jsdom checks goal complete/clear and plan approve continuation; smoke `goal bar renders` passes.
- R-27 PASS — `renderQueueCard` header always has edit/remove, expanded rows numbered; edit returns text+attachments and removes item; jsdom checks and smoke `queue header actions` pass.
- R-28 PASS — `RunManager` + `suggestRunCommand` + terminal panel Run section + `run:*` IPC/events; unit tests cover URL detection/sanitize/validation/start/stop; jsdom covers start/output/browser open/terminal reopen/stop; `RunManager` start replaces prior process with SIGKILL; smoke `run panel renders` passes.
- R-29 PASS — config `subagentProviderID`/`subagentModel` independent of active chat; `deleteProvider` clears subagent selection; `reasoningEffort` validated and used by `resolveSelection`/`streamChat` and model picker; planMode enable resets active planApproved; controller + jsdom tests pass.
- R-30 PASS — MCP explicit null clears OAuth (test added); bundle/marketplace AbortController timeouts + zlib `maxOutputLength`; SSE tail flush (test added); `session_send_message` text alias (test added); duplicate summary removed from `buildSystemPrompt`; tests pass.
- R-31 PASS — `maintenance.js` diagnostics/backup/restore; controller methods + menu items + settings buttons; maintenance test round-trips backup, rejects invalid archive/harness, diagnostics omit secret; jsdom system/menu checks pass.
- R-32 PASS — rc6 version bumped; 3-arch build + manifest; all rc6 packages/checksums uploaded; server checksums 9/9; live manifest matches; AppUpdater transitions verified.
- R-33 PASS — final gate: 77/77 tests, syntax/bash OK, 83/83 jsdom checks, 31/31 smoke on both production x64 formats, 9/9 checksums, live manifest, secret scan clean, npm audit prod 0, cleanup done, dist populated.

Findings / blockers: none open. Residual notes (not failures):
- U-01 Reviewer is self, not independent; parity verified against macOS design baseline/code contract, tests and smoke, not by interactive side-by-side against a running macOS app.
- U-02 Runtime smoke covers x64 (the host architecture); arm64 and armv7l packages were built, checksummed and included in the manifest but not executed on native ARM hardware in this environment.
- U-03 Platform-specific differences remain inherent and documented in README (X11-only CUA, Web Speech availability, text-only editor, synchronous `run_code`, foreground `workflow`, cloud connectors as MCP).

## LOOP

- Repair count: **2** cumulative.
- Repair 1 (closed in prior round): F-01 smoke nondeterminism — isolated smoke home/workspace + `sample.txt` fixture, login restore in `finally`, wait for topbar, parity re-render race fix; verified 28/28 on rc5 x64 tar.gz and AppImage.
- Repair 2 (this round, F-02..F-12 closed together): after user follow-up «Продолжай все исправлять полностью! Мне нужно рабочее приложение на Линукс!», performed deep follow-up audit and fixed:
  - F-02 missing slash commands `/side`, `/goal`, `/office` -> implemented, `/side` draft leak fixed, jsdom-verified.
  - F-03 queue header lacked actions / edit used modal -> header + expanded rows actions, edit returns message+attachments to composer and removes item, jsdom-verified.
  - F-04 missing project Run panel/session -> `run.js` RunManager + suggestions + IPC/events + terminal panel UI + tests + smoke.
  - F-05 missing goal and plan approval bars -> bars/actions/planMode reset + tests/smoke.
  - F-06 stop did not kill bash, clear pending question UI, or drop stopped queue; incomplete tool calls not marked; subagents not cancelled on parent finish -> fixed in controller/tools/run; regression tests (including 10s sleep aborted in ~325ms) pass.
  - F-07 subagent model selection changed active chat model and was not persisted independently; global reasoning effort missing -> config fields/updateConfig/resolver/model picker fixes; tests pass.
  - F-08 MCP OAuth could not be cleared -> explicit null clear while preserving when field omitted; test passes.
  - F-09 SSE final line without newline dropped; bundle/marketplace fetch had no timeout -> flush + AbortController + zip maxOutputLength; tests pass.
  - F-10 `session_send_message` rejected `text` alias; duplicate summary in system prompt -> fixed; tests pass.
  - F-11 missing diagnostics/backup/restore and menu parity -> `maintenance.js`, IPC, menus, settings buttons, tests/jsdom.
  - F-12 stale rc5 server/version blocker -> bumped `0.3.0-rc6`, rebuilt 3-arch package set, ran production x64 smoke 31/31 both formats, uploaded all 18 files + latest.json, server checksums 9/9, live manifest and AppUpdater rc5->rc6 verified, cleaned temp server/Docker/symlink. Closed.
- Stop condition: all requirements R-01..R-33 PASS, all required checks pass on current tree, rc6 live and verified, no open blocker -> **SPECLOOP PASS**.
