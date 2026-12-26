# SPEC: полное исправление аудита Melon Harness V2 (2026-12-23)

Задача: «Исправь все, что ты нашел в аудите полностью» (`Design/AUDIT-2026-12-23.md`), по циклу specloop.

## Область и инварианты
- Проект: `/Volumes/Z Slim/Melon Harness/Melon Harness V2` (не git-репозиторий). V1 не трогаем.
- Никаких новых зависимостей: только системные фреймворки (SwiftUI, AppKit, WebKit, QuickLook,
  Security, Vision, Combine).
- Сборка: `DERIVED_DATA=/tmp/melon-harness-v2-build SWIFT_FLAGS=… ./Scripts/build.sh` — 0 ошибок,
  0 предупреждений Swift.
- Проверки: headless self-test против `Scripts/mock_melon_server.py` (все проверки проходят) и
  браузерный self-test. Установка: `./Scripts/install.sh` + `codesign --verify --deep --strict`.
- Живой сервер и живые учётные данные (письмо с кодом, Telegram) — внешние условия: живые проверки
  помечены как необязательные (optional), их отсутствие не блокирует PASS по коду и self-test.

## Требования (R1–R20 — по пунктам аудита)

- **R1 (P0-1) Сжатие контекста со сводкой.** `ChatThread.summary`; `compactActiveThread()` строит
  экстрактивную сводку старых ходов (запросы, ответы, затронутые файлы) и сохраняет её; `apiMessages`
  добавляет сохранённую сводку в системный промпт; при превышении 80% окна авто-сводка строится на
  лету и подмешивается в системный промпт; старые ходы по-прежнему отбрасываются `fitContext`.
  Критерий: self-test — после «Компакт» сводка содержит старый запрос/ответ и файл, промпт запроса
  содержит сводку; авто-сводка появляется для большой истории.
- **R2 (P0-2) Картинки в модель.** `ModelInfo.supportsVision` (эвристика по id/названию);
  `AppConfig.sendImagesToModel = true`; в `apiMessages` для vision-моделей вложения-изображения
  уходят частями `image_url` (data URL, до 4 изображений, до 8 МБ каждое), для остальных моделей —
  к метаданным добавляется локальный OCR (Vision, `OfficeDocuments.extractText`). Критерий:
  self-test — vision-модель получает массив частей с `image_url`, текстовая — OCR-текст.
- **R3 (P0-3) Вход: Keychain и passkey.** Refresh-токен дублируется в Keychain
  (`KeychainStore`, service `su.melon.harness.v2.account`); при восстановлении сессии берётся из
  `account.json` или из Keychain; выход удаляет запись. Для passkey-аккаунтов на экране входа есть
  кнопка «Открыть melon.su». Критерий: self-test — Keychain set/get/remove; сессия восстанавливается
  без refresh-cookie в файле (из Keychain).
- **R4 (P0-4) Терминал: несколько PTY-сессий.** `PTYTerminal` хранит сессии (id, заголовок, папка,
  вывод, процесс), активная сессия видна прежнему API; вкладки-чипы в панели «Терминал» с «+» и
  закрытием; список сессий сохраняется в `harness.json` (`StoredState.terminalSessions`) и
  восстанавливается при запуске (оболочки стартуют по требованию). Критерий: self-test — две
  сессии независимы по выводу/папке, закрытие и переключение работают.
- **R5 (P0-5) Поиск по сообщениям.** Поиск в сайдбаре ищет и по тексту сообщений; секция
  «СООБЩЕНИЯ» показывает сниппеты найденных сообщений; клик открывает чат и прокручивает к
  сообщению. Критерий: self-test — `searchResults(for:)` находит сообщение по тексту и возвращает
  чат/сообщение/сниппет.
- **R6 (P1-6) Настоящий Plan Mode.** `ChatThread.planApproved`; пока план не утверждён, схемы
  инструментов фильтруются как «только чтение» (мутирующие инструменты скрыты), в промпте сказано
  ждать утверждения; панель «План» над композером с кнопкой «Утвердить план» (ставит флаг и
  запускает выполнение); выключение режима плана сбрасывает флаг. Критерий: self-test — в режиме
  плана `toolSchemas` без `write`/`bash`, после `approveActivePlan()` — снова с ними.
- **R7 (P1-7) Цели (`/goal`).** `ChatThread.goal/goalDone`; `/goal <текст>` в композере задаёт цель
  (и запускает остаток как запрос), `/goal` без текста — показывает; в системный промпт добавляется
  активная цель; панель цели над композером с «Выполнено» и «Убрать». Критерий: self-test —
  `setGoal`/`completeGoal`/`clearGoal`, цель попадает в системный промпт, `/goal` разбирается.
- **R8 (P1-8) Субагенты: модель, персист, лимит.** `AppConfig.subagentModel` (+ аргумент `model` у
  `subagent`); `subagentModelID(requested:)`; `subagentRuns` сохраняются в `harness.json`
  (`StoredState.subagentRuns`); пакетный запуск `subagent(tasks:)` идёт волнами по 4. Критерий:
  self-test — выбор модели субагента, сохранение/загрузка прогонов, ограничение волны.
- **R9 (P1-9) Установка навыков.** `SkillRegistry.install(from:into:)` (папка или ZIP с `SKILL.md`),
  список навыков и кнопка «Установить навык…» в панели «Плагины» (установка в `~/.agents/skills`).
  Критерий: self-test — установка из папки и из ZIP в отдельный корень, повторная установка.
- **R10 (P1-10) Локализация.** Новые строки интерфейса идут через `L10n.t`/`Localizable.strings`,
  английский словарь пополнен; длинные сообщения инструментов остаются русскими (как зафиксировано в
  README). Критерий: self-test — английские строки новых элементов возвращаются `L10n.t`.
- **R11 (P2-11) Drag & drop.** Перетаскивание файлов/папок в композер прикрепляет их как вложения
  (`onDrop` с `fileURL`), с подсветкой при перетаскивании. Критерий: self-test — разбор провайдеров
  вынесен в `composerDropPaths(from:)` и проверен на временном файле.
- **R12 (P2-12) Уведомления.** Звук по умолчанию, бейдж в доке с числом фоновых завершений и
  сброс при активации, `ChatThread.muted` (пункт «Уведомления по чату» в меню чата).
  Критерий: self-test — `notificationsEnabled(for:)` учитывает mute, счётчик бейджа начисляется и
  очищается.
- **R13 (P2-13) Редактор.** `NSTextView`-редактор `CodeEditorView` с подсветкой синтаксиса и
  системной панелью поиска/замены (⌘F), вкладки открытых файлов в «Файлах», бинарный порог 4 МБ.
  Критерий: сборка; self-test — `SyntaxHighlighter.colorize` выделяет комментарии/строки/ключевые
  слова, лимит размера файла.
- **R14 (P2-14) MCP.** `prompts/list` в `mcp_list` (stdio и HTTP), автоперезапуск stdio-сервера при
  вызове после падения (повтор один раз, ошибки валидации не повторяются). Критерий: self-test —
  `mcp_list` stdio содержит `mock-prompt`, HTTP — `http-prompt`; упавший на `tools/call` stdio-скрипт
  перезапускается и возвращает `restarted: ok`. Браузерный OAuth остаётся вне области (запись в отчёте).
- **R15 (P2-15) LSP.** Новые инструменты `lsp_definition`, `lsp_symbols`, `lsp_completion` (клиент,
  схемы, матрица совместимости, mock LSP в self-test). Критерий: self-test — три инструмента
  отвечают на mock LSP, число канонических инструментов 60.
- **R16 (P2-16) Браузер.** Постоянное хранилище `WKWebsiteDataStore.default()` (логины/cookies
  сохраняются), скачивание файлов в `~/Downloads` через `WKDownloadDelegate`. Прокси браузера:
  `AppConfig.browserProxy` (`host:port` или `socks5://host:port`) → `WKWebsiteDataStore.default().proxyConfigurations`
  при создании WKWebView, поле в настройках. Критерий: сборка; self-test — имя файла загрузки
  уникализируется (`BrowserModel.downloadDestination(for:)`), разбор прокси (`BrowserModel.proxyConfigurations`).
- **R17 (P2-17) Профили провайдеров.** `ProviderProfile`, `AppConfig.providers`, панель «Профили
  API» в настройках (сохранить текущий, применить, удалить). Критерий: self-test — сохранение,
  применение (меняет baseURL/apiKey) и удаление профиля.
- **R18 (P2-18) Диагностика и резервные копии.** `diagnosticsText()` (без ключей),
  `exportDiagnostics()`, `backupSettings()`, `restoreBackup()` (zip через `ditto`), пункты меню.
  Критерий: self-test — текст диагностики содержит версии и не содержит ключ; архив создаётся и
  содержит `harness.json`.
- **R19 (P2-19) CTA «Чек Ин» при лимите.** В карточке ошибки при 402/quota/limit — кнопка «Чек
  Ин» (`isQuotaError`). Критерий: self-test — `isQuotaError("HTTP 402: Insufficient quota") == true`.
- **R20 (P2-20) CI и UI-проверка.** `Scripts/ci.sh` (mock → build → self-test → stop),
  `.github/workflows/ci.yml`, `Scripts/ui-smoke.sh` (запуск собранного приложения в demo-режиме с
  проверкой, что процесс жив). Критерий: `Scripts/ci.sh` проходит локально.

## Вне области / внешние условия
- Живой вход по почте, живой `check-in`/`token/bonus` и живые уведомления требуют реальных
  учётных данных — проверяются вручную; код и mock-проверки обязательны.
- MCP браузерный OAuth — остаётся вне области; прокси браузера реализован (R16-доп).

## План проверок
- Required: сборка Release (0 предупреждений), headless self-test (mock), браузерный self-test,
  установка и `codesign --verify --deep --strict`.
- Optional: живой `curl` к `api.melon.su` (статус/Origin), ручной вход по коду из письма.
- Done: все R1–R20 имеют PASS по коду и self-test; внешние пункты отмечены как optional.

---

## EVIDENCE (2026-12-23, эта итерация)

- Сборка Release: `BUILD SUCCEEDED`, 0 предупреждений Swift (только `appintentsmetadataprocessor`).
- `Scripts/ci.sh` (mock → build → headless self-test → browser self-test): `SELF-TEST PASSED`
  (392 проверки), `BROWSER SELF-TEST PASSED` (19 проверок), `CI passed`.
- Установка: `./Scripts/install.sh`, `codesign --verify --deep --strict` — ok, бинарник совпадает с
  `dist`. Логи: `Design/selftest-headless.log`.
- Новые проверки в self-test (`AppModel+AuditChecks.swift`, 52 проверки): R1 (сводка ручная и авто),
  R2 (image_url для vision, OCR для текстовых), R3 (Keychain), R4 (две PTY-вкладки в разных папках,
  переключение, закрытие, восстановление), R5 (поиск по сообщениям и переход), R6 (скрытие
  мутирующих инструментов, утверждение плана), R7 (цель в промпте, завершение, удаление), R8 (модель
  субагента, сохранение прогонов), R9 (установка навыка из папки и ZIP), R10 (английские строки),
  R11 (drag & drop файла), R12 (mute чата, бейдж дока), R13 (подсветка синтаксиса), R16 (уникальное
  имя загрузки), R17 (профиль: сохранение, применение, удаление), R18 (диагностика без ключа,
  архив с harness.json), R19 (распознавание ошибки лимита).
- Файлы: `AppModel+Documents.swift`, `AppModel+Maintenance.swift`, `AppModel+AuditChecks.swift`,
  `Services/KeychainStore.swift`, `Views/CodeEditorView.swift`, `Views/DocumentPreviewViews.swift`,
  `Services/PTYTerminal.swift` (многосессионный), `Scripts/ci.sh`, `Scripts/ui-smoke.sh`,
  `.github/workflows/ci.yml`; правки в `Models.swift`, `AppModel.swift`, `AppModel+Agent.swift`,
  `AppModel+HostTools.swift`, `MelonAccountService.swift`, `SkillRegistry.swift`, `BrowserModel.swift`,
  `NotificationService.swift`, `L10n.swift` и видах (`GlassRootView`, `GlassChatView`,
  `GlassComposer`, `GlassFilesView`, `GlassPanels`, `GlassPluginsAndSettings`, `LoginGlassView`,
  `V2App`).

## EVIDENCE (раунд BLOCKED-пунктов, 2026-12-23)

- Спека раунда: `specs/audit-fixes-blocked.md` (R14, R15, R16-доп, R20-доп).
- Сборка Release: `BUILD SUCCEEDED`, 0 ошибок и 0 предупреждений Swift.
- `Scripts/ci.sh` (mock → build → headless self-test → browser self-test): `SELF-TEST PASSED`
  (408/408, +7 к прошлому прогону 401: `mock-prompt` stdio, `http-prompt` HTTP, `restarted: ok`
  перезапуска stdio, `lsp_definition`/`lsp_symbols`/`lsp_completion`, разбор `browserProxy`),
  `BROWSER SELF-TEST PASSED` (19/19), `CI passed`.
- `Scripts/ui-smoke.sh` локально: `UI smoke passed: app is running` (экран запускается в demo-режиме
  и живёт 6 с).
- Установка: `./Scripts/install.sh`, `codesign --verify --deep --strict` — ok, бинарник совпадает с
  `dist`. Лог: `Design/selftest-headless.log`.
- Изменения: `Services/MCPService.swift` (`MCPOperation.prompts`, `listPrompts` в обеих сессиях,
  `MCPFormat.prompts`, валидация до сессии, перезапуск stdio и повтор один раз),
  `AppModel+HostTools.swift` (`mcp_list` добавляет промпты), `Scripts/mock_melon_server.py`
  (`prompts/list` → `http-prompt`), `Services/LSPService.swift` (`requestRaw`, `definitions`,
  `documentSymbols`, `completions`, форматирование `definition`/`symbols`/`completion`, `symbolKindName`),
  `Services/ToolExecutor.swift` (три обработчика), `Services/ToolSchemas.swift` (canonicalNames 60,
  requiresProject, usageHints, pluginMap, схемы, иконки, describe), `Models/Models.swift`
  (`PluginID.lsp` 5 инструментов, `AppConfig.browserProxy`), `Support/HarnessCompatibility.swift`,
  `Services/BrowserModel.swift` (`proxyConfigurations`, применение к `WKWebsiteDataStore.default()`),
  `AppModel.swift` (передача `browserProxy`), `Views/GlassPluginsAndSettings.swift` (поле «Прокси
  браузера»), `AppModel+SelfTest.swift` (mock stdio/HTTP prompts, flaky stdio, mock LSP, проверки,
  разбор прокси), `README.md` (60 инструментов, 408 проверок, описания MCP/LSP/прокси).

## REVIEW

- R1 PASS: `compactActiveThread` пишет экстрактивную сводку в `ChatThread.summary`, `systemPrompt`
  добавляет её в контекст, `apiMessages` строит авто-сводку при >80% окна.
- R2 PASS: `ModelInfo.supportsVision` + `sendImagesToModel` → `image_url` (data URL) для vision,
  OCR (`OfficeDocuments.extractText`) для остальных.
- R3 PASS по коду/self-test (Keychain дублирует refresh-токен, passkey-аккаунт получает кнопку
  «Открыть melon.su»); живой вход по письму и живой чек-ин — optional, требуют реальных данных.
- R4 PASS: `PTYTerminal`/`PTYSession` — отдельные zsh в своих папках, вкладки с «+»/закрытием,
  сессии сохраняются в `harness.json` и восстанавливаются без запуска оболочек.
- R5 PASS: поиск по тексту сообщений, секция «СООБЩЕНИЯ», клик открывает чат и прокручивает к
  сообщению.
- R6 PASS: при неутверждённом плане `toolSchemas` скрывает мутирующие инструменты, панель «Режим
  плана» с «Утвердить план».
- R7 PASS: `/goal` в композере, панель цели, «Готово»/«Убрать», цель в системном промпте.
- R8 PASS: `subagentModel`/аргумент `model`, сохранение `subagentRuns`, волны по 4.
- R9 PASS: установка навыка из папки/ZIP в `~/.agents/skills`, список и кнопка в «Плагинах».
- R10 PASS (частично по объёму): новые строки идут через `L10n.t`, английский словарь пополнен;
  длинные сообщения инструментов остаются русскими (зафиксировано в README).
- R11 PASS: drag & drop файлов в композер с подсветкой.
- R12 PASS: звук уведомления, бейдж в доке со сбросом при активации, mute по чату в меню чата.
- R13 PASS: `CodeEditorView` (NSTextView, подсветка, системная панель поиска ⌘F), вкладки файлов,
  лимит 4 МБ.
- R14 PASS (раунд BLOCKED-пунктов): `MCPOperation.prompts`, `MCPClientSession.listPrompts()`,
  `MCPFormat.prompts`, `mcp_list` добавляет промпты (stdio → `mock-prompt`, HTTP → `http-prompt`),
  `MCPService.perform` проверяет tool/uri до сессии и один раз перезапускает упавший stdio-сервер
  (`restarted: ok`); браузерный OAuth — вне области.
- R15 PASS (раунд BLOCKED-пунктов): `LSPService.requestRaw`/`definitions`/`documentSymbols`/
  `completions` + форматирование, инструменты `lsp_definition`, `lsp_symbols`, `lsp_completion` в
  `ToolExecutor` и `HarnessTools` (60 канонических, схемы, иконки, описания), `PluginID.lsp`,
  `HarnessCompatibility`, mock LSP в self-test; README обновлён (60).
- R16 PASS по коду/self-test: постоянное `WKWebsiteDataStore.default()` (логины/cookies), загрузки в
  `~/Downloads` через `WKDownloadDelegate` с уникальными именами; прокси браузера — `browserProxy` в
  настройках → `proxyConfigurations` (self-test разбора).
- R17 PASS: профили провайдеров в настройках.
- R18 PASS: диагностика без ключей, резервная копия/восстановление (zip через `ditto`), пункты меню.
- R19 PASS: CTA «Чек Ин» в карточке ошибки лимита.
- R20 PASS: `Scripts/ci.sh` проходит локально; `.github/workflows/ci.yml` и `Scripts/ui-smoke.sh`
  добавлены; `Scripts/ui-smoke.sh` локально пройден (приложение живёт 6 с).

## LOOP

- Итераций: 2. Раундов ремонта: 5 всего (итерация 1: ошибки компиляции проверок аудита и
  `projectURL`, дубль делегата/Progress в `BrowserModel`, путь store в `ci.sh`; итерация 2: промах
  якоря при патче `MCPService.perform`, встроенный stdio mock в self-test не отвечал на
  `prompts/list`).
- Проверки: required gate пройден на текущем состоянии (сборка без предупреждений, 408/408
  headless, 19/19 browser, `ci.sh`, `ui-smoke.sh`, установка и подпись).
- Ревью: само-ревью (независимый ревьюер в этом чате недоступен).
- Итог: R1–R20 — PASS. Вне области: MCP браузерный OAuth, живые проверки учётных данных,
  UI-тесты XCTest.
