# SPEC — f29-subsystems

## SPEC

- **Objective:** продолжить F29 из `specs/audit-fixes.md` — реализовать первый проверяемый срез крупных подсистем DeepSeek Harness в `MelonHarnessV2`, не ломая уже закрытые F01–F28 и не трогая V1.
- **Root:** `/Volumes/Z Slim/Melon Harness/Melon Harness V2`.
- **Baseline:** F01–F28 PASS (build PASS, headless self-test 189/189, browser self-test 19/19, `Design/selftest-headless.log`); F29 BLOCKED; установлено `/Applications/Melon Harness.app`.
- **Constraints:** только V2; API-ключ не печатать; build/install — с `DERIVED_DATA=/tmp/melon-harness-v2-build` и `SWIFT_FLAGS`; GUI/установка — `unconfined`, mock — `network: true`; без новых зависимостей (только системные фреймворки: JavaScriptCore, Foundation); не коммитить; V1 не трогать.
- **Assumptions:** MCP-клиент v1 — stdio-серверы (JSON-RPC 2.0, newline-delimited) с конфигом `mcp.json` в папке данных; HTTP/SSE-транспорт MCP и OAuth — вне среза. `run_code` — JavaScript в JavaScriptCore без доступа к файлам, кроме `callTool`; без жёсткого таймаута, но с лимитом вызовов инструментов. Расписания v1 — интервальные (`every_minutes`), запускаются, только пока приложение открыто. `office_read` поддерживает `.docx`, `.xlsx`, `.pptx` (ZIP + XML через `/usr/bin/unzip`); PDF и старые `.doc/.xls` — вне среза. `pwsh` работает, если `pwsh` есть в PATH, иначе даёт понятную ошибку.

### Requirements (stable IDs)

| ID | Requirement / acceptance criteria |
| --- | --- |
| F29.1 | **MCP-клиент и ресурсы.** В папке данных `mcp.json` формата `{"servers":[{"id","command","args"/"arguments","env","cwd","enabled","name"}]}`. Плагин `mcp` даёт инструменты `mcp_list`, `mcp_call`, `mcp_resources`, `mcp_read_resource`. stdio JSON-RPC 2.0: `initialize` → `notifications/initialized`, `tools/list`, `tools/call` (текстовые `content`, `isError`), `resources/list`, `resources/read` (текст/`blob`). Понятные ошибки (сервер не найден/упал/таймаут/JSON-RPC error). Self-test с mock stdio-сервером: список серверов и инструментов, вызов `echo`/`add`, `isError`-результат, список и чтение ресурса, ошибка неизвестного сервера. `Scripts/mock_mcp_server.py` для ручной проверки. |
| F29.2 | **PTC `run_code`.** Плагин `ptc`, инструмент `run_code(code, description?)`: JavaScript в JavaScriptCore; `console.log` собирает вывод; последнее выражение возвращается; `callTool(name, args)` вызывает инструмент приложения через `ToolExecutor` и возвращает `{content, isError}`; до 25 вызовов за запуск; вложенный `run_code` запрещён; режим доступа и фильтр включённых плагинов применяются к вложенным вызовам; ошибки JS/инструментов возвращаются понятно. Self-test: арифметика, `console.log`, запись и чтение файла через `callTool`, `isError` инструмента, ошибка вложенного `run_code`. |
| F29.3 | **Общие team tasks.** `team_tasks.json` в папке данных; инструмент `team_tasks` (в плагине `subagents`) с `action`: `list` (фильтр `status`, `limit`), `create` (`title`, `description?`, `owner?`), `update` (`id`, поля), `claim` (`id`, `owner`); статусы `pending`/`in_progress`/`completed`; ошибки для пустого title/неизвестного id/статуса. Self-test: создание, список, claim, update, сохранение на диске, ошибка неизвестного id. |
| F29.4 | **Расписания.** `schedules.json` в папке данных; инструменты `schedule_list`, `schedule_create(title, prompt, every_minutes, project_id?)`, `schedule_delete(id)` (в плагине `todo`). `every_minutes` ≥ 1; `next_run_at = now + every_minutes`; хранение `last_run_at`. В приложении таймер (пока оно открыто) при простое агента запускает просроченный промпт в новом чате выбранной области (проект или рабочая область по умолчанию), затем сдвигает `last_run_at`/`next_run_at`. Self-test: CRUD и расчёт `nextRunAt`/`isDue`; таймер — проверка кода. |
| F29.5 | **`pwsh`.** В плагине `terminal` инструмент `pwsh(command, workdir?, timeoutMs?)`: запускает `pwsh -NoLogo -NoProfile -Command` в проекте/workdir; если `pwsh` не установлен — понятная ошибка «pwsh не установлен…»; учитывает таймаут и код выхода. Self-test: команда с `pwsh` или понятная ошибка отсутствия; `pwsh` в `requiresProject` и в `mutatingTools`. |
| F29.6 | **Офисные документы.** В плагине `workspace` инструмент `office_read(file_path)`: `.docx` (абзацы `w:p`/`w:t`), `.pptx` (слайды и `a:t`), `.xlsx` (листы, shared strings, значения ячеек). Файл только внутри рабочей папки (с учётом режима доступа), лимит размера 100 МБ и вывода 28 тыс. символов, понятные ошибки для неподдерживаемых форматов и битых архивов. Self-test на фикстурах, собранных через `/usr/bin/zip`. |
| F29.7 | **Поверхность, ядро и документация.** Плагины `mcp` и `ptc` добавлены в `PluginID` (всего 15), канонические имена (всего 50), схемы/подсказки/иконки/описания, `requiresProject`, `mutatingTools`, `pluginMap`; ядро и матрица совместимости покрывают все новые инструменты (`HarnessCompatibility.missingCanonicalTools.isEmpty`), группы MCP/PTC/офис/расписания/team tasks обновлены; README и `specs/audit-fixes.md` отражают новое состояние и честный остаток F29 (маркетплейс, LSP/Cordis, параллельные запуски, реальный транспорт IM, вложения в композер, уведомления, локализация). Self-test: манифест/схемы/плагины/матрица сходятся. |

### Check plan
- `Scripts/build.sh` Release с `DERIVED_DATA` и `SWIFT_FLAGS` — required, 0 Swift-предупреждений.
- `Scripts/mock_melon_server.py` + headless `--self-test` — required (новые проверки F29.1–F29.6 + прежние 189).
- `--browser-self-test` — required (регрессия F16/F02).
- `Scripts/install.sh` + `codesign --verify --deep --strict` + `cmp` — required.
- Статическая проверка: `HarnessCompatibility.missingCanonicalTools.isEmpty`, схема = канонические имена, каждый инструмент привязан к плагину (это же проверяет self-test).

### Done criteria
- F29.1–F29.7 имеют PASS с доказательствами; build/self-test/browser/install зелёные; новые инструменты доступны в схемах и матрице; F29 в `audit-fixes.md` переведён в «частично» с точным списком оставшегося и следующим действием.

## EVIDENCE

### State and fingerprints (final pass)
- Phase: BUILD → проверки → REVIEW завершены; repair-проходов в этом SPEC: **3** (см. LOOP).
- Date: 2026-12-23 12:17 +05.
- Spec section SHA-256 (строки до `## EVIDENCE`): `23b3a4520b0dff4e9b8e913c20a429932cd5bc34a30779ed77edcc3cec30177c`.
- Sources fingerprint (46 `MelonHarnessV2/**/*.swift` без AppleDouble): `b561228132e265d77511d2f41333e4fad6e07fe95055d1c44ab71a21a2d61ab1`.
- `dist/Melon Harness.app/Contents/MacOS/Melon Harness` SHA-256 = `/Applications/Melon Harness.app/Contents/MacOS/Melon Harness` SHA-256: `50fedff59f5bc30b83b2b47962768a9325fd5e2408934b5592ce44e0ec29ab1b`.
- Baseline: F01–F28 PASS (189/189, browser 19/19), F29 BLOCKED. V2 не git-репозиторий; V1 не изменялся.

### Required checks (final state)
| Check | Result | Evidence |
| --- | --- | --- |
| `./Scripts/build.sh` Release (`DERIVED_DATA=/tmp/melon-harness-v2-build`, `SWIFT_FLAGS`) | PASS | exit 0, `** BUILD SUCCEEDED **`, 0 Swift-предупреждений (только сообщение appintentsmetadataprocessor); `/tmp/melon-build.log`. |
| `Scripts/mock_melon_server.py` + headless `--self-test` | PASS | **228/228**, `SELF-TEST PASSED`; финальный прогон и повторный прогон против того же mock-процесса — оба 228/228; лог `Design/selftest-headless.log`. |
| `--browser-self-test --skip-api-probe` | PASS | **19/19**, регрессия F16/F02 не сломана; `/tmp/melon-browser-selftest.log`. |
| `Scripts/install.sh` + `codesign --verify --deep --strict` + `cmp` | PASS | `Установлено: /Applications/Melon Harness.app`; `codesign OK`; бинарники идентичны (SHA выше). |
| Согласованность поверхности | PASS | схем 50 = `canonicalNames` 50; self-test «Манифест ядра перечисляет все 50 канонических инструментов», «Схемы function calling совпадают…», «У каждого канонического инструмента есть плагин», «Матрица совместимости покрывает все канонические инструменты», «По умолчанию включены все 15 плагинов». |
| Остановка mock-сервера | PASS | background process остановлен после проверок. |

### Per-requirement outcomes
| ID | Outcome | Evidence / closing verification |
| --- | --- | --- |
| F29.1 | PASS | `Services/MCPService.swift`: `mcp.json` (`servers`, принимает `args`/`arguments`, `env`/`environment`, `cwd`, `enabled`), stdio JSON-RPC 2.0 newline-delimited (`initialize` → `notifications/initialized`, `tools/list`, `tools/call`, `resources/list`, `resources/read`), таймаут с watchdog-процессом, понятные ошибки и stderr/код выхода; процессы закрываются в `defer`. Инструменты `mcp_list`, `mcp_call`, `mcp_resources`, `mcp_read_resource` (плагин `mcp`), обработчики в `AppModel+HostTools.swift` вне главного потока. Self-test (228/228): «mcp_list показывает сервер и его инструменты», «mcp_call вызывает инструмент MCP-сервера», «mcp_call передаёт аргументы и получает результат», «mcp_call возвращает isError инструмента MCP», «mcp_call сообщает о неизвестном сервере», «mcp_resources показывает ресурсы сервера», «mcp_read_resource читает ресурс MCP-сервера». `Scripts/mock_mcp_server.py` добавлен для ручной проверки (проверен `ast.parse`; в self-test использован встроенный mock-сервер). Не проверялось вживую: реальные сторонние MCP-серверы, HTTP/SSE-транспорт и OAuth (вне среза v1), таймаут-ветка отдельным кейсом. |
| F29.2 | PASS | `Services/RunCode.swift` (`RunCodeEngine`, `RunCodeBridge`) + `ToolExecutor.runCodeTool`: JavaScriptCore, `console.log`, результат последнего выражения или top-level `return` (повтор как function body только при syntax error про `return`), `callTool(name, args)` → `{content, isError}` через `ToolExecutor`, лимит 25 вызовов, запрет вложенного `run_code`, проверка `allowedNames` и режима доступа вложенным `execute`. Self-test: «run_code выполняет JavaScript и возвращает результат», «…собирает console.log», «…поддерживает top-level return», «…вызывает инструменты через callTool», «…возвращает isError инструмента», «…уважает фильтр доступных инструментов», «…уважает режим «Только чтение»», «…запрещает вложенный вызов», «…сообщает об ошибке JavaScript». Жёсткий таймаут выполнения JS не реализован (задокументировано в описании инструмента и README). |
| F29.3 | PASS | `Services/TeamTaskService.swift` (`team_tasks.json`, права 600, statuses `pending`/`in_progress`/`completed`) + `team_tasks` в плагине `subagents`, обработчик в `AppModel+HostTools.swift`. Self-test: «team_tasks создаёт общую задачу», «…создаёт вторую задачу», «…показывает общие задачи», «…claim назначает исполнителя», «…update меняет статус», «…фильтрует по статусу», «…проверяет статус», «…сообщает о неизвестной задаче», «…сохраняет доску в team_tasks.json с правами 600». |
| F29.4 | PASS | `Services/ScheduleService.swift` (`schedules.json`, 1–10080 мин, `nextRunAt`, `due(now:)`, `markRun`), инструменты `schedule_list`/`schedule_create`/`schedule_delete` в плагине `todo`; `AppModel.startScheduleTimer()` (20 с, common run loop) и `runDueSchedules()` (только при простое агента и наличии ключа, новый чат в проекте или рабочей области, затем сдвиг). Self-test: «schedule_create создаёт расписание», «schedule_list показывает расписание», «Расписание считает следующее срабатывание через интервал», «Расписание определяет просроченный запуск», «Отметка запуска сдвигает следующее срабатывание», «schedule_create проверяет интервал», «schedule_delete удаляет расписание», «schedule_delete сообщает о неизвестном расписании». Автозапуск по таймеру в self-test не выполнялся (проверен чтением кода); целей (goal) и cron нет. |
| F29.5 | PASS | `ToolExecutor.runPwsh` + `ShellRunner.capture`: `pwsh -NoLogo -NoProfile -Command`, workdir, таймаут, понятная ошибка «pwsh не установлен…»; `pwsh` в плагине `terminal`, в `requiresProject` и `mutatingTools`. Self-test: «pwsh сообщает, что PowerShell не установлен» (на этой машине `pwsh` отсутствует; успешная ветка не проверена вживую). |
| F29.6 | PASS | `Services/OfficeDocuments.swift` + `ToolExecutor.officeRead`: `.docx` (`w:p`/`w:t`), `.xlsx` (shared strings, inline strings, значения ячеек, имена листов), `.pptx` (слайды и `a:t`); системный `/usr/bin/unzip`, лимиты 100 МБ / 28 тыс. символов, ошибки формата/архива; `office_read` в плагине `workspace` и в `requiresProject`. Self-test: «Офисные фикстуры собраны через zip», «office_read читает .docx», «…читает .xlsx», «…читает .pptx», «…отклоняет неподдерживаемый формат». PDF и встроенные изображения вне среза. |
| F29.7 | PASS | `Models.swift`: `PluginID.mcp`/`.ptc` (15 плагинов), состав плагинов workspace/terminal/todo/subagents, заметки ядра; `ToolSchemas.swift`: 50 канонических имён, схемы, подсказки, иконки, описания, `requiresProject`, `mutatingTools`, `pluginMap`; `HarnessCompatibility.swift`: группы `mcp`, `ptc`, `office`, обновлённые `terminal`/`planning`/`subagents`/`session`/`missing`; README актуализирован (50 инструментов, 15 плагинов, 228/228, новые разделы MCP/PTC/office/расписания/team tasks/pwsh, честный остаток F29); self-test манифеста/схем/плагинов/матрицы зелёный. |

### Остаток F29 (вне этого SPEC)
Маркетплейс/установка плагинов-бандлов; LSP и Cordis inspection; worktree/workspace-зависимости; параллельные запуски агентов; реальный транспорт IM (Telegram/Slack и т. п.); вложения в композер; уведомления; локализация; постоянные терминалы/PTY. Дополнительно по текущим срезам: MCP HTTP/SSE и OAuth, жёсткий таймаут JS в `run_code`, цели/Plan mode для расписаний, PDF/изображения в `office_read`.

## REVIEW

- Scope: F29.1–F29.7 из этого SPEC; регрессия F01–F28 подтверждена полным self-test (228/228) и browser self-test (19/19).
- Reviewer isolation: **self-review** — независимый контекст ревьюера в этом чате недоступен; строгий PASS по skill не заявляется.
- Gate result: F29.1–F29.7 — PASS; обязательные проверки на финальном состоянии зелёные; F29 в целом — PARTIAL (остаток F29b выше), поэтому итог `SPECLOOP BLOCKED` для полного F29.
- Ограничения честности:
  - Автозапуск расписаний по таймеру, `runDueSchedules`, а также ветка `pwsh` с установленным PowerShell проверены чтением кода, не self-test (pwsh на машине нет).
  - MCP проверен только на локальном mock stdio-сервере; реальные серверы, HTTP/SSE и OAuth не проверялись.
  - `run_code` без жёсткого таймаута; проверялись арифметика, `console.log`, `return`, `callTool`, фильтр, readOnly, вложенный запрет и ошибка JS.
  - Офисные документы проверены на минимальных фикстурах; сложные docx/xlsx (таблицы, формулы, rich text) не проверялись; PDF и изображения не извлекаются.
  - UI-панелей для MCP/расписаний/team tasks нет — только инструменты и JSON-файлы; README и матрица это описывают.

## LOOP

- Cumulative repairs по этому SPEC: **3**.
  1. Первая сборка дала 4 Swift-предупреждения (`var header` → `let`, `NSLock` в async-контексте в `RunCodeBridge`, неиспользуемый `exception`) → исправлено, сборка с 0 предупреждений.
  2. Self-test 225/226: «run_code сообщает об ошибке JavaScript» падал — исключение `context.exception` сбрасывалось до проверки; теперь исходное сообщение сохраняется, обёртка function body применяется только к syntax error про `return` → 226/226.
  3. После ревью добавлены self-test-проверки `run_code` на фильтр `allowedNames` и режим «Только чтение» (и обновлены счётчики README) → 228/228, повтор 228/228, browser 19/19, install PASS.
- Per-requirement attempts: F29.2 — 2 (реализация → фикс отчёта об ошибке + покрытие фильтра/режима), остальные F29.1/F29.3–F29.7 — 1.
- Stop reason: срез F29.1–F29.7 закрыт и проверен; полный F29 требует отдельных крупных подсистем (F29b), это материальный объём, а не дефект.
- Next action (выполнено): остаток F29 реализован в `specs/f29b-subsystems.md` (F29.8–F29.21 PASS; итог F29 — PASS, build PASS, headless **287/287**, browser **19/19**, install/codesign/cmp PASS).
- Artifacts: `Design/selftest-headless.log` (228/228), `/tmp/melon-build.log`, `/tmp/melon-browser-selftest.log` (19/19), `/Applications/Melon Harness.app` (установлен), `dist/Melon Harness.app`, `Scripts/mock_mcp_server.py`.
