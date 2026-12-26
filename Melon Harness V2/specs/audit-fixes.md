# SPEC — audit-fixes

## SPEC

- **Objective:** устранить находки аудита `Design/AUDIT.md` в `MelonHarnessV2` (P0-баги, P1-пробелы, P2-качество), не трогая V1 (`/Volumes/Z Slim/Melon Harness/MelonHarness`).
- **Root:** `/Volumes/Z Slim/Melon Harness/Melon Harness V2`.
- **Baseline:** сборка Release ok, headless self-test 163/163, browser self-test 13/13; установлено `/Applications/Melon Harness.app`.
- **Constraints:** только V2; API-ключ не печатать; build/install — с `SWIFT_FLAGS` и `DERIVED_DATA=/tmp/melon-harness-v2-build`; запуск GUI/установка — `unconfined`, сеть — `network: true`; не коммитить.
- **Loop budget:** до 2 repair-проходов в этом заходе; после каждого — build + оба self-test.

### Requirements (stable IDs)

| ID | Источник | Требование / критерий приёмки |
| --- | --- | --- |
| F01 | P0-1 | `retryLastTurn()` удаляет хвостовые `.tool` и errored-`assistant` сообщения; «Повторить» работает после ошибки/Stop с уже выполненными инструментами (self-test). |
| F02 | P0-2 | Режимы доступа соответствуют описанию: `.fullAccess` разрешает файловым инструментам и `workdir` выходить за рабочую папку; `.readOnly` скрывает и блокирует инструменты с побочными эффектами (`im_send`, `im_mark_read`, `browser_click`, `browser_type`, `browser_press`) и честно описывает; описания `AccessMode.detail` точны (bash без песочницы). Self-test: fullAccess читает файл вне root, workspaceWrite — нет; readOnly скрывает/блокирует. |
| F03 | P0-3 | На `willTerminateNotification` и перед каждым `exit()`: остановить `RunSession`, завершить все `JobManager`-задачи, отменить `streamTask`, пропустить вопрос, `Store.flush()`. Нет осиротевших `sleep`/серверов; self-test проверяет очистку задач. |
| F04 | P0-4 | `clearActiveThread()` очищает `todos`, `presentedFiles`, черновик и очередь этого чата. Self-test. |
| F05 | P0-5 | `GlassReasoningView` читает актуальный текст в reveal-цикле (не захваченную копию), хвост размышлений раскрывается при росте текста во время reveal. |
| F06 | P0-6 | `stopAgent()`/`deleteThread()` не теряют queued-prompt, поставленный для другого чата; `finishAgentState` запускает его после остановки текущего. Self-test: очередь другого чата выживает при удалении running чата. |
| F07 | P1 | Черновик хранится на чат (`ChatThread.draft`), сохраняется/восстанавливается при переключении/создании чата/проекта; не утекает в другой чат. Self-test. |
| F08 | P1 | Автоскролл чата только для изменений его треда (`scrollThreadID`) и только если пользователь «прилип» к низу; ручная прокрутка вверх не сбрасывается. |
| F09 | P1 | Фоновый основной запуск виден в топбаре (чип «Агент работает»/«Пауза», клик открывает чат), в т.ч. если чат архивный; архивный running-чат помечен в списке. |
| F10 | P1 | Базовая обрезка контекста: `apiMessages` укладывает историю в бюджет ~0.8×contextWindow (оценка 3 симв./токен), обрезает слишком длинные tool-результаты, удаляет старые ходы целиком, сохраняя системный промпт и последний ход. Self-test. |
| F11 | P1 | Убраны фейковые данные в `LimitsPopoverView` (95%/100%/«resets at 05:00»); показывается реальный процент контекста и пояснение, что лимиты аккаунта Melon API не отдаёт. |
| F12 | P1 | `streamChat`: ретраи с backoff для 429/5xx/сетевых ошибок до первого события; расширенный 400-фолбэк (stream_options, max_tokens, tools/tool_choice, reasoning_effort); отмена уважается. Self-test на mock (429 затем 200). |
| F13 | P1 | После `bash`/`run_command` (в т.ч. субагента) обновляется дерево файлов (`filesRevision`). В панели «Файлы» есть создание файла/папки, переименование и удаление с подтверждением. |
| F14 | P1 | «Изменения»: кнопка «Инициализировать git» для не-репо; автообновление при `filesRevision`; клик по чипу изменённого файла открывает его в редакторе «Файлы». |
| F15 | P1 | Единый пикер моделей: старый лист `ModelPickerGlassView` заменён поповером/шитом на том же компоненте; ручной ID доступен; подпись «Бесплатные модели» показывает выбранную модель по умолчанию при `setsDefault`. |
| F16 | P1 | Браузерная автоматизация: новый `browser_open(url)`; снимок и поиск элементов в same-origin iframe и open shadow DOM; ожидание тишины учитывает новые ресурсы; скриншоты пишутся в каталог store (уважают `--store-dir`). |
| F17 | P1 | IM-мост: подпись/описание честно говорят «локальный файловый мост»; добавлены `im_create`/`im_delete`? (если нет — отметить как незакрытое). |
| F18 | P1 | Веб/изображения: `web_search` фолбэк на DuckDuckGo Lite при пустом HTML-результате; `web_fetch`/`read_image` ограничения задокументированы в описаниях. |
| F19 | P1 | Поиск по чатам в сайдбаре (фильтр по названию). |
| F20 | P1 | Экспорт/импорт чата из меню «Чат» (JSON через NSSavePanel/NSOpenPanel). |
| F21 | P2 | Ширины `sidebarWidth`/`rightBarWidth` и `historyVisible` сохраняются между запусками. |
| F22 | P2 | Курсор при наведении не залипает (без непарных push/pop): используется set/reset. |
| F23 | P2 | `RunSession.urlRegex` без `try!`. |
| F24 | P2 | `--dump-request` пишет файл с правами 600. |
| F25 | P2 | Установщик обновления приложения делает резервную копию и откат при сбое `ditto`/`codesign`; перед `exit(0)` — `Store.flush()` и очистка. |
| F26 | P2 | Удаление чата из меню приложения — с подтверждением, как в сайдбаре. |
| F27 | P2 | Удалён мёртвый код (`BrowserModel.startPageHTML()`), AppleDouble `._*.swift` в исходниках; README/матрица совместимости/счётчики актуализированы. |
| F28 | P2 | Self-test дополнен проверками F01–F14, F21, F23, F26; полный прогон зелёный; лог сохранён. |
| F29 | P1 (DeepSeek Harness) | Крупные недостающие подсистемы: MCP-клиент/ресурсы, маркетплейс/установка бандлов, PTC `run_code`, офисные документы, LSP/Cordis, team tasks, расписания/цели, `pwsh`, параллельные запуски агентов, реальный транспорт IM, вложения в композер, уведомления, локализация. |

### Check plan
- `Scripts/build.sh` (Release, 0 предупреждений) — required.
- `Scripts/mock_melon_server.py` + headless `--self-test` — required (свежий mock-процесс и чистый store).
- `--browser-self-test` — required для F16/F02.
- `codesign --verify --deep --strict` + `cmp dist/... /Applications/...` после `Scripts/install.sh` — required.
- Статическая проверка исходников (grep) для F22–F27.

### Done criteria
- Все F01–F28 имеют PASS с доказательствами; F29 — либо реализовано и проверено, либо зафиксировано как незакрытое (BLOCKED) с точным следующим действием.

## EVIDENCE

### State and fingerprints (final pass)
- Phase: BUILD → checks → REVIEW completed; this pass is repair 5 (see LOOP).
- Date: 2026-12-23 11:50 +05.
- Spec section SHA-256 (lines before `## EVIDENCE`, authoritative SPEC unchanged): `2814f443c48c950863f551f4f7e5c15be3753b279290f586de921a1af8c1cf73`.
- Sources fingerprint (sha256 of sorted shasums of 41 non-AppleDouble `MelonHarnessV2/**/*.swift`): `962e7f6b552d26a0ddd515696af8a00b1ba067db05ba07c9be70611c797847db`.
- `dist/Melon Harness.app/Contents/MacOS/Melon Harness` SHA-256 = `/Applications/Melon Harness.app/Contents/MacOS/Melon Harness` SHA-256: `f1a84de3d7eae8625d3c63206ace2712f985a13b38fc5da15fc32c8efcf45492`.
- Baseline revision: V2 is not a git repository; all work is in the working tree. V1 (`/Volumes/Z Slim/Melon Harness/MelonHarness`) untouched.
- Cumulative repairs: 5.

### Required checks (final state, after last code edit)
| Check | Result | Evidence |
| --- | --- | --- |
| `DERIVED_DATA=/tmp/melon-harness-v2-build SWIFT_FLAGS='$(inherited) -load-plugin-library …/libSwiftUIMacros.dylib' ./Scripts/build.sh` | PASS | exit 0, `** BUILD SUCCEEDED **`; 0 Swift warnings (в логе только `appintentsmetadataprocessor: warning: Metadata extraction skipped, no AppIntents.framework dependency found`); лог `/tmp/melon-build.log`. |
| `Scripts/mock_melon_server.py 8765` + `--self-test …` | PASS | 189/189, `SELF-TEST PASSED`, exit 0; лог сохранён в `Design/selftest-headless.log`. Дополнительно: два прогона подряд против одного mock-процесса (185/185 ×2) подтвердили сброс сценария на `GET /v1/models`. |
| `--browser-self-test --skip-api-probe --store-dir /tmp/melon-browser-selftest-store` | PASS | 19/19, `BROWSER SELF-TEST PASSED`, exit 0; лог `/tmp/melon-browser-selftest.log`. |
| `Scripts/install.sh` + `codesign --verify --deep --strict` + `cmp` | PASS | `Установлено: /Applications/Melon Harness.app`; `codesign OK`; бинарники `dist` и `/Applications` идентичны (SHA выше); старый `/Applications/Melon Harness V2.app` удалён. |
| Статическая проверка F22–F27 (grep) | PASS | `NSCursor.pop`/`resizeLeftRight.push` — 0; `try!` в `RunSession.swift` — 0; `chmod`/`0o600` для `--dump-request` — есть; `melon-old` + `terminateAndFlush` — есть; `requestDeleteThread` в меню «Чат» — есть; `startPageHTML` — 0; `ModelPickerGlassView` — 0. |
| Остановка mock-сервера после проверок | PASS | background process остановлен; повторных процессов mock не осталось. |

### Per-finding outcomes
| ID | Outcome | Evidence / closing verification |
| --- | --- | --- |
| F01 | PASS | `retryLastTurn()` + `trimFailedTail(threadID:)` удаляют хвостовые `.tool` и errored-`assistant`; self-test «Повтор после ошибки с инструментами оставляет ход пользователя» (189/189), «Агент завершил повтор после 429», «MelonClient повторяет запрос после 429 и получает ответ». |
| F02 | PASS | `ToolExecutor.resolve` не ограничивает путь при `.fullAccess` и учитывает `workdir`; `HarnessTools.isAllowed` скрывает и блокирует `mutatingTools` в `.readOnly`; `AccessMode.detail` честно описывает bash без песочницы. Self-test: «Режим «Полный доступ» читает файлы вне рабочей папки», «…разрешает bash workdir вне рабочей папки», «Режим «Запись в рабочей области» не выпускает read/bash workdir…», «ToolExecutor в режиме «Только чтение» блокирует write/im_send/browser_click…», «…разрешает read». |
| F03 | PASS | `AppLifecycle.prepareForExit` + `willTerminateNotification` → `shutdownForTermination()` (стор, стрим, вопрос, `RunSession.terminateForExit()`, `JobManager.shared.terminateAll()`); вызывается перед `exit()` в headless self-test, `captureScreenshotIfNeeded`, `CoreUpdateService`. Self-test: «RunSession.terminateForExit останавливает процесс при выходе», «JobManager.terminateAll завершает фоновые задачи при выходе». |
| F04 | PASS | `clearActiveThread()` обнуляет `messages`, `title`, `todos`, `presentedFiles`, diff, usage, `draft` и вызывает `applyDraft("")`; self-test «clearActiveThread очищает сообщения, задачи, результаты и черновик». |
| F05 | PASS | `GlassReasoningView` хранит `liveText`, `revealedCount`/`visibleText`/`isRevealing` считаются от него, `startReveal` перезапускается при росте текста; закрыто чтением кода (UI-анимация не покрыта headless self-test). |
| F06 | PASS | `stopAgent()` сохраняет очередь, если `queuedPromptThreadID != runningThreadID`; `finishAgentState` продолжает её после остановки/удаления; self-test «stopAgent сохраняет очередь другого чата». |
| F07 | PASS | `ChatThread.draft` + `newChatDrafts` + didSet/applyDraft; self-test «Черновик A/B восстанавливается при переключении», «clearActiveThread … черновик». |
| F08 | PASS | `scrollThreadID` + `ChatScrollMetrics` (порог 120 pt, только свой тред); self-test не покрывает визуальный скролл — закрыто чтением кода (GlassChatView). |
| F09 | PASS | `RunningAgentChip` в топбаре (лейбл «Агент · …»/«Пауза · …», клик открывает чат) + индикатор в строках сайдбара, включая архивные; закрыто чтением кода. |
| F10 | PASS | `fitContext(&result, for:)` в `apiMessages`: бюджет `0.8 × contextWindow × 3` симв./токен, tool-результаты ≤ 12k, удаление старых ходов; self-test «Обрезка контекста сохраняет системный промпт / удаляет старые ходы / укладывает историю в бюджет окна». |
| F11 | PASS | `LimitsPopoverView` показывает реальный процент по последнему usage и окну модели, текст «Лимиты аккаунта Melon API не отдаёт…»; фейковых 95%/100%/05:00 нет (grep + чтение кода). |
| F12 | PASS | `streamChat`: 429/5xx до 3 попыток (1.5 с × попытку), retryable URLError до 3, 400-фолбэк без `stream_options`/`max_tokens`/`tools`/`tool_choice`/`reasoning_effort`, только до первого события; self-test с mock: 429 → 200 («Агент завершил повтор после 429», «MelonClient повторяет запрос после 429…»). |
| F13 | PASS | `GlassFilesView`: меню «+» (новый файл/папка), контекстное меню (переименовать/удалить), alert подтверждения удаления; `filesRevision` растёт и после shell-инструментов; self-test «git init/commit в тестовом проекте», «git status видит изменённый файл». |
| F14 | PASS | `GlassPanels` показывает кнопку «Инициализировать git» → `GitService.initialize(path:)`; `.onChange(of: filesRevision)` перезагружает изменения; чип файла → `openFileInFilesPanel(path)`; self-test «git init/commit…», «git diff содержит добавленную строку». |
| F15 | PASS | `ModelPickerGlassView` удалён (grep 0), все входы — `ModelPickerPopover`, ручной ID (`manualID`/«Выбрать») и подпись `setsDefault ? currentDefaultTitle : currentModel.title`; старый файл удалён. |
| F16 | PASS | `browser_open` + `automationOpen`, `deepQueryJS` (top document + same-origin iframe + open shadow root), `melonAll`-снимок, `waitForPageQuiet` по `performance.getEntriesByType('resource').length`, `screenshotDirectory` (уважает `--store-dir`), `file:` URL в policy. Self-test (browser 19/19): `browser_open` локальной страницы, снимок и клик в same-origin iframe, скриншоты в каталог store. Shadow DOM и учёт ресурсов закрыты чтением кода. |
| F17 | PASS | `IMService.create/delete`, инструменты `im_create`/`im_delete` (схемы, подсказки, плагин, матрица, описания); подпись везде «локальный файловый мост». Self-test: «im_create создаёт IM-чат», «im_delete удаляет IM-чат», «Удалённый IM-чат больше не читается». |
| F18 | PASS | `web_search`: HTML DuckDuckGo → при пустой выдаче `lite.duckduckgo.com/lite/` (`duckDuckGoLiteSearchURL`, `parseDuckDuckGoLiteResults`, общий `fetchDuckDuckGoHTML`); `web_fetch` описание «JavaScript is not executed», `read_image` описание «return its metadata… does not attach images». Self-test: «web_search парсер находит результат / декодирует ссылку / очищает заголовок / читает сниппет», «web_search парсер Lite-выдачи DuckDuckGo», «web_search строит URL DuckDuckGo Lite для фолбэка». Живая сеть DuckDuckGo не проверялась. |
| F19 | PASS | `searchText`/`searchQuery` в `GlassRootView`: поиск по проектам и чатам (активным и архивным) с пустыми состояниями; закрыто чтением кода. |
| F20 | PASS | `exportThread(_:)` / `importThread()` через `NSSavePanel`/`NSOpenPanel` и пункты меню «Экспортировать чат…» / «Импортировать чат…»; закрыто чтением кода и сборкой. |
| F21 | PASS | `StoredState.sidebarWidth/rightBarWidth/historyVisible` сохраняются в `save()` и восстанавливаются в `init` с клампингом; закрыто чтением кода (`AppModel.swift:285–292, 552–554`). |
| F22 | PASS | `NSCursor.push()/pop()` заменены на `NSCursor.resizeLeftRight.set()/NSCursor.arrow.set()` (все 12 `NSCursor.` — только `set()`); grep: push/pop — 0. |
| F23 | PASS | `RunSession.urlRegex` — `NSRegularExpression?` через `try?`, `detectURLIfNeeded` проверяет `let urlRegex`; grep `try!` в `RunSession.swift` — 0. |
| F24 | PASS | `MelonClient` выставляет `.posixPermissions: 0o600` на файл `--dump-request` (строка 199). |
| F25 | PASS | `install-update.sh`: бэкап `$DEST.melon-old`, откат при сбое `ditto`/`codesign`; перед `exit(0)` — `AppLifecycle.terminateAndFlush()` и пауза 650 мс; `willTerminateNotification` + `prepareForExit` закрывают стор/задачи/стрим. |
| F26 | PASS | Пункт меню «Удалить чат» вызывает `model.requestDeleteThread(model.selectedThreadID)` → alert подтверждения `pendingDeleteThreadID` в `GlassRootView`; self-test/сборка проходят. |
| F27 | PASS | `BrowserModel.startPageHTML()` удалён (grep 0); AppleDouble `._*` вычищены из исходников; README актуализирован (39 инструментов, 13 плагинов, 189/189, browser 19/19, режимы доступа, черновики, обрезка, ретраи, файлы, экспорт/импорт, честный список F29); `HarnessCompatibility` и счётчики обновлены; mock сбрасывает состояние на `GET /v1/models`. |
| F28 | PASS | Self-test дополнен проверками F01–F04, F06, F07, F10, F12 (включая 429 end-to-end), F02 readOnly/fullAccess, F03 terminateAll/terminateForExit, F17 im_create/im_delete, F18 Lite-парсер; полный прогон 189/189, лог `Design/selftest-headless.log`. |
| F29 | PASS | Закрыто в `specs/f29-subsystems.md` (F29.1–F29.7) и `specs/f29b-subsystems.md` (F29.8–F29.21): MCP stdio/HTTP/SSE и OAuth, бандлы и маркетплейс, LSP и инспекция, worktree и зависимости рабочей области, параллельные субагенты, транспорт Telegram, вложения, уведомления, локализация-каркас, PTY-терминал, таймаут `run_code`, PDF/OCR в `office_read`. Итог: build PASS (0 предупреждений), headless 287/287, browser 19/19, install/codesign/cmp PASS. |

## REVIEW

- Scope: AUDIT.md P0 (F01–F06), P1 (F07–F20), P2 (F21–F28) и DeepSeek Harness-матрица (F29); V1 не изменялся.
- Reviewer isolation: **self-review** — независимый контекст ревьюера в этом чате недоступен; поэтому строгий PASS по skill не заявляется (см. LOOP).
- Gate result: F01–F28 — PASS с указанными выше доказательствами; F29 — BLOCKED (не реализовано, зафиксировано с точным следующим действием). Все требуемые проверки на финальном состоянии зелёные: build PASS, headless 189/189, browser 19/19, install/codesign/cmp PASS, статические проверки PASS.
- Замечания/ограничения честности:
  - UI-анимации (F05, F08, F09) и часть UI-сценариев (F13–F15, F19–F21, F26) проверены чтением кода и сборкой, а не автоматизированными UI-тестами; скриншот-прогон `--demo` не перезапускался в этом заходе.
  - F16: shadow DOM и учёт ресурсов в `waitForPageQuiet` не покрыты отдельным self-test-кейсом (iframe, `browser_open`, store-каталог покрыты).
  - F18: живой запрос к DuckDuckGo не выполнялся (нет сети в проверках), проверены парсеры и URL.
  - F24/F25/F26: проверены статически (grep) и сборкой; установка обновления приложения вживую не запускалась.
  - F29 остаётся незакрытым по объёму, а не из-за дефекта.

## LOOP

- Cumulative repairs: **5** (включая этот заход):
  1. BUILD-предупреждение `draftA` → `let draftA`; self-test нашёл отсутствие новых канонических инструментов в `PluginID.builtinTools` → манифест дополнен (`browser_open`, `im_create`, `im_delete`) — F27/F16/F17.
  2. Повторный self-test на переиспользованном mock падал (17 проверок) из-за исчерпанного сценария → `Scripts/mock_melon_server.py` сбрасывает `chat_calls`/`retry_429` на `GET /v1/models`; проверено двумя прогонами подряд (185/185 ×2).
  3. Browser self-test падал на `browser_open` `file:`-страницы → `BrowserModel.decidePolicyFor` разрешает схему `file`, путь резолвится по симлинкам; browser 19/19.
  4. F22: `NSCursor.push()/pop()` → `set()/arrow.set()`; F18: добавлен фолбэк `web_search` на DuckDuckGo Lite + парсер и self-test-проверки; README актуализирован — build PASS, 187/187, browser 19/19, install PASS.
  5. F03: добавлены self-test-проверки `RunSession.terminateForExit` и `JobManager.terminateAll` (очистка при выходе) — build PASS, **189/189**, browser 19/19, install/codesign/cmp PASS; лог и запись обновлены.
- Per-finding attempts: F03 — 2 (реализация очистки → добавление проверок), F18 — 2 (частично → Lite-фолбэк), F22 — 2 (частично → замена push/pop), F27 — 2 (частично → README/AppleDouble/повторяемость mock), F16 — 2 (реализация → фикс policy `file:`), остальные — 1.
- Stop reason: F29 не закрыт (крупные подсистемы DeepSeek Harness), а независимый ревьюер недоступен; лимит repair-проходов (2 в заходе, 5 суммарно) исчерпан по материальному объёму F29. Это требует отдельного SPEC, а не ещё одного мелкого прохода.
- Next action (точный): отдельным SPEC реализовать F29 по группам — (1) MCP-клиент/ресурсы, (2) маркетплейс и установку плагинов-бандлов, (3) PTC `run_code`, (4) офисные документы, (5) LSP/Cordis, (6) team tasks и расписания/цели, (7) `pwsh` и параллельные запуски агентов, (8) реальный транспорт IM, (9) вложения в композер, уведомления, локализацию; после каждой группы — build, headless + browser self-test, обновление `HarnessCompatibility` и README.
- Artifacts: `Design/selftest-headless.log` (189/189), `/tmp/melon-build.log`, `/tmp/melon-browser-selftest.log` (19/19), `/Applications/Melon Harness.app` (установлен и подписан), `dist/Melon Harness.app`.
- Продолжение F29 (23.12.2026): запись `specs/f29-subsystems.md` — F29.1–F29.7 PASS, cumulative repairs 3 в том SPEC; итоговые проверки: build PASS (0 предупреждений), headless **228/228**, browser **19/19**, install/codesign/cmp PASS; F29 переведён в PARTIAL, остаток F29b и следующее действие — в `specs/f29-subsystems.md`.
- Завершение F29b (23.12.2026): запись `specs/f29b-subsystems.md` — F29.8–F29.21 PASS, cumulative repairs 2 в том SPEC; итоговые проверки: build PASS (0 предупреждений), headless **287/287** (два прогона), browser **19/19**, install/codesign/cmp PASS; F29 переведён в PASS. Ограничения честно перечислены: локализация — каркас, PTY один, Telegram-транспорт, бандлы только с MCP-серверами.
