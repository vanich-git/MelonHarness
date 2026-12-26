# Аудит Melon Harness V2 — доступ агента (AccessMode)

Дата: 2026-12-24. Проверялись исходники `MelonHarnessV2/`: `App/AppModel+Agent.swift`,
`App/AppModel+HostTools.swift`, `App/AppModel.swift`, `App/AppModel+SelfTest.swift`,
`Services/ToolExecutor.swift`, `Services/ToolSchemas.swift`, `Services/RunCode.swift`,
`Services/BrowserAutomation.swift`, `Services/MCPService.swift`, `Services/SkillRegistry.swift`,
`Views/AccessModePopover.swift`, `Views/GlassComposer.swift`, `Models/Models.swift`,
а также `Design/selftest-headless.log` (479 проверок, `SELF-TEST PASSED`). Код не менялся:
это отчёт по результатам чтения исходников и уже существующих проверок.

## Коротко

- **Ограничение доступа работает на уровне файловых инструментов, терминала и `present`:**
  в `readOnly`/`workspaceWrite` путь проверяется в `ToolExecutor.resolve` (с разрешением
  симлинков и сохранением всех недостающих сегментов), `bash`/`pwsh` не выпускают `workdir`
  за корень, в `fullAccess` путь возвращается без проверки. `readOnly` скрывает и блокирует
  24 мутирующих инструмента (включая старые алиасы), `run_code` уважает и режим, и список
  доступных инструментов, субагент наследует режим и отфильтрованные схемы.
- **Но есть дефекты, которые ломают согласованность режима и текста для модели:**
  1. **[P1] Системный промпт не фильтрует список инструментов** по режиму доступа и по
     ожиданию плана: в «Только чтение» и в Plan Mode модель читает в промпте «режим только
     чтение / инструменты записи скрыты», а строкой ниже — `write`, `edit`, `bash`,
     `im_send`, `browser_click`, `mcp_call`, `schedule_create` и т. д. Схемы эти инструменты
     скрывают, поэтому промпт противоречит и контексту, и function calling.
  2. **[P1] Plan Mode привязан к `activeThread`**, а не к чату, для которого идёт раунд:
     `toolSchemas` смотрит `activeThread?.planApproved` (`AppModel+Agent.swift:1275`).
     Фоновый чат после переключения вкладки получает неверный набор схем; субагент — тоже.
     Сам `ToolExecutor` Plan Mode не проверяет: скрыты только схемы.
  3. **[P1] Хостовые проверки читают живой `config.accessMode`**, а не режим, с которым
     создан `ToolExecutor`: `handlePresent`, `handlePluginManager`, `handleTeamTasks`.
     При смене режима посреди раунда файловые и хостовые инструменты расходятся.
  4. **[P2] В `readOnly` остаются инструменты с побочными эффектами:** `browser_screenshot`
     пишет PNG в store, `mcp_list`/`mcp_resources`/`mcp_read_resource` и `lsp_*` запускают
     процессы, `skill` читает `~/.agents/skills` и другие домашние каталоги, `subagent`
     тратит API-квоту, `todo_write`/`present` меняют состояние чата.
  5. **[P2] Текст поповера неверен:** «Влияет на то, какие инструменты видит модель в этом
     чате» (`AccessModePopover.swift:31`) — режим хранится в `AppConfig` и общий для всех
     чатов и субагентов; у выбранной строки нет `.accessibilityAddTraits(.isSelected)`.
  6. **[P2] Промпт субагента не сообщает режим доступа** (`AppModel+HostTools.swift:1024`):
     ограничения работают, но модель-субагент может пытаться вызвать `write`/`edit` в
     «Только чтение» и получать ошибку.
  7. **[P2] Self-test покрывает не все мутирующие инструменты и не проверяет промпт:**
     нет проверок `pwsh`, `mcp_call`, `schedule_create/delete`, `im_sync`,
     `worktree_create/remove`, `workspace_dependencies`, `job_kill`, алиасов
     `write_file`/`edit_file`/`run_command`, фильтрации `systemPrompt`, промпта субагента и
     Plan Mode для фонового чата.

## 1. Как устроен доступ агента

| Слой | Что делает | Где |
|---|---|---|
| Хранение | `AppConfig.accessMode`, по умолчанию `.workspaceWrite`, кодируется в `harness.json` | `Models/Models.swift:17,41,58,81` |
| Выбор в UI | Поповер в композере вызывает `setAccessMode`, тот пишет `config` и сохраняет | `Views/AccessModePopover.swift:24-29`, `App/AppModel.swift:1505-1509` |
| Классификация | `mutatingTools` (24 имени: канонические + алиасы) и `isAllowed(name:accessMode:)` | `Services/ToolSchemas.swift:123-137` |
| Схемы для модели | `toolSchemas` отбрасывает неразрешённые режимом, не заявленные ядром, выключенные плагины, `requiresProject`, а в Plan Mode — мутирующие до утверждения | `App/AppModel+Agent.swift:1268-1282` |
| Исполнение | `ToolExecutor.execute` проверяет `isAllowed` до любого инструмента, включая хостовые | `Services/ToolExecutor.swift:60-68` |
| Пути | `resolve` разворачивает `~`, разрешает симлинки существующей части, сохраняет все отсутствующие сегменты; в `readOnly`/`workspaceWrite` требует путь внутри корня, в `fullAccess` не проверяет | `Services/ToolExecutor.swift:187-225` |
| Терминал | `bash`/`pwsh` проверяют `workdir` через `resolve` и что это папка; сама команда идёт от пользователя без песочницы | `Services/ToolExecutor.swift:1093-1157` |
| `run_code` | Вложенный `callTool` проверяет `allowedNames` и идёт через `executor.execute` (режим учитывается) | `Services/RunCode.swift:259-267`, `ToolExecutor.swift:1204` |
| Субагент | Наследует `accessMode`, получает отфильтрованные схемы без хостовых инструментов | `App/AppModel+HostTools.swift:965-971,1182-1199` |
| `present` | Проверяет файлы внутри рабочей папки; вне её — только при `.fullAccess` | `App/AppModel+HostTools.swift:612-654` |

## 2. Что работает корректно

- **Режим по умолчанию и сохранение:** `workspaceWrite` по умолчанию, `accessMode` входит в
  `CodingKeys` и декодируется с fallback (`Models.swift:17,41,58,81`).
- **Жёсткий гейт исполнения:** `ToolExecutor.execute` блокирует мутирующий инструмент ещё до
  парсинга аргументов, с понятной ошибкой «режим доступа … не разрешает инструмент …»
  (`ToolExecutor.swift:60-68`). Это работает и для вызовов из `run_code`, и для прямых
  вызовов в self-test (`AppModel+SelfTest.swift:1449-1457,778-780`).
- **Классификация мутирующих инструментов:** в `mutatingTools` входят все операции, меняющие
  файлы, процессы, IM, браузер, MCP-вызовы, расписания, worktree и зависимости, включая
  legacy-алиасы `write_file`, `edit_file`, `run_command` (`ToolSchemas.swift:123-130`).
- **Конфинмент путей:** `resolve` корректно обрабатывает `~`, относительные и абсолютные пути,
  симлинки (существующий путь разрешается, у несуществующего — ближайший существующий
  родитель), вложенные отсутствующие папки (`a/b/new.txt`) сохраняются; сравнение с корнем
  идёт с завершающим `/`, так что `/work/app2` не считается лежащим внутри `/work/app`
  (`ToolExecutor.swift:187-225`). В `workspaceWrite`/`readOnly` чтение, запись, патчи,
  `glob`/`grep` (симлинки в обходе пропускаются, `ToolExecutor.swift:419-423`), `lsp_*` и
  `workdir` терминала остаются внутри рабочей папки; в `fullAccess` ограничение снимается
  (`ToolExecutor.swift:219`).
- **Ошибки корня:** `projectRoot()` проверяет, что корень существует и является папкой, и
  объясняет, что делать (`ToolExecutor.swift:175-185`).
- **Терминал:** `runBash` и `runPwsh` проверяют `workdir` через `resolve`, существование и
  тип «папка» (`ToolExecutor.swift:1093-1102,1140-1149`). Отсутствие песочницы у shell
  честно описано в `AccessMode.detail` и README.
- **Схемы:** `toolSchemas` фильтрует по `toolsEnabled`, `CoreRegistry.isToolListed`,
  `isAllowed`, `requiresProject`, включённости плагина (`Agent.swift:1268-1282`); в
  `readOnly` схемы `write`/`edit`/`bash`/`im_send`/`im_mark_read`/`im_create`/
  `browser_click`/`browser_type`/`browser_press` скрыты, `read`/`web_fetch`/
  `browser_snapshot`/`im_read` остаются (проверено self-test, `SelfTest.swift:1444-1448`).
- **Хостовые действия, зависящие от action:** `team_tasks` (`create/update/claim`) и
  `plugin_manager` (`set_plugin`, `set_bundle`, `install_bundle`, `remove_bundle`,
  `set_version_exemption`) блокируются в `readOnly` на исполнении
  (`HostTools.swift:255-257,675-678`) и проверены self-test (`SelfTest.swift:1458-1461`).
- **`present` и `fullAccess`:** файл вне рабочей папки показывается только в «Полном доступе»,
  в «Записи в рабочей области» отклоняется с подсказкой включить полный доступ
  (`HostTools.swift:637-639`), проверено self-test (`SelfTest.swift:1480-1484`).
- **`run_code`:** вложенный вызов проверяет `allowedNames` и режим, вложенный `run_code`
  запрещён (`RunCode.swift:259-267`), self-test подтверждает блокировку `write` в `readOnly`
  (`SelfTest.swift:778-780`).
- **Субагент:** получает `accessMode: config.accessMode`, схемы без хостовых инструментов
  (`HostTools.swift:965-971,1182-1199`); хостовые инструменты субагенту недоступны и из-за
  отсутствия `host`-обработчика.
- **Plan Mode:** до утверждения плана мутирующие инструменты скрываются из схем, после
  утверждения возвращаются (`Agent.swift:1275`, проверено `AuditChecks.swift:217-233`).
- **Self-test:** 479 проверок проходят (`Design/selftest-headless.log`), включая режимы
  доступа, `run_code`, `present` и субагентов.

## 3. Найденные дефекты

### 3.1. [P1] Системный промпт перечисляет инструменты без фильтра по режиму и Plan Mode

**Где:** `App/AppModel+Agent.swift:1192-1209` (формирование `toolLines`), контекст режима —
`Agent.swift:1153-1160`.

**Что не так:** `systemPrompt` пишет в контекст «Режим доступа: «Только чтение». … Не меняет
файлы, не запускает команды, не отправляет IM-сообщения…» (`1160`) и в Plan Mode — «Инструменты
записи скрыты до кнопки «Утвердить план»» (`1157`), но блок «Инструменты DeepSeek Harness»
строится по всем включённым плагинам и всем их инструментам без проверки
`HarnessTools.isAllowed(name:accessMode:)` и без учёта Plan Mode (`1192-1204`). В результате в
«Только чтение» промпт перечисляет `write`, `edit`, `apply_patch`, `str_replace_editor`,
`bash`, `pwsh`, `job_kill`, `im_send`, `im_mark_read`, `im_create`, `im_delete`, `browser_click`,
`browser_type`, `browser_press`, `mcp_call`, `schedule_create`, `schedule_delete`, `im_sync`,
`worktree_create`, `worktree_remove`, `workspace_dependencies` — при том что их нет в
`tools`, а вызов вернёт ошибку. В Plan Mode до утверждения то же самое с инструментами записи.

**Влияние:** модель видит противоречивые инструкции, может выбирать скрытый инструмент (в
зависимости от провайдера это либо ошибка API «tool not in tools», либо вызов, который
отклонит `ToolExecutor`), тратит шаги и токены; в Plan Mode может пытаться писать вместо
составления плана.

**Исправление:** в `systemPrompt(project:thread:)` фильтровать список инструментов тем же
предикатом, что и `toolSchemas` (вынести общий `isToolAvailable(name:thread:hasProject:)`),
и либо не показывать недоступные, либо явно писать «недоступно в текущем режиме». В контексте
Plan Mode использовать `thread.planApproved`, а не глобальное состояние.

### 3.2. [P1] Plan Mode привязан к `activeThread`, а не к потоку раунда; исполнитель Plan Mode не проверяет

**Где:** `App/AppModel+Agent.swift:296` (схемы для раунда), `Agent.swift:496` (`allowedNames`),
`Agent.swift:1275` (`activeThread?.planApproved != true`), `HostTools.swift:1182`
(`subagentToolSchemas` → `toolSchemas`), `ToolExecutor.swift:60-68` (проверка только
`isAllowed`).

**Что не так:** `runModelRound` получает `threadID` и `liveThread`, но `toolSchemas(hasProject:)`
не принимает поток и смотрит `activeThread?.planApproved`. Если пользователь переключил вкладку
во время ответа модели (или субагент работает при открытом другом чате), набор схем
определяется чужим `planApproved`. В closure исполнителя (`Agent.swift:496`) используется тот
же глобальный `activeThread`. Кроме того, `ToolExecutor` не знает о Plan Mode: если модель всё
же пришлёт вызов мутирующего инструмента до утверждения плана (например, провайдер не
ограничивает вызовы списком `tools`), он выполнится.

**Влияние:** фоновый чат может потерять `write`/`bash` или, наоборот, получить их до
утверждения плана; субагент зависит от того, какой чат сейчас открыт в UI; при нестрогом
провайдере Plan Mode не является гарантией.

**Исправление:** добавить параметр потока/`planApproved` в `toolSchemas` и использовать
`liveThread.planApproved` в `runModelRound`; для субагента явно решить, наследует ли он
ожидание плана родителя (и не зависеть от `activeThread`). Схемы для раунда считать один раз
и передавать их же в `allowedNames`, а в `ToolExecutor` добавить опцию запрета мутирующих
вызовов (или фильтровать `records` перед исполнением), чтобы Plan Mode проверялся и на
исполнении.

### 3.3. [P1] Хостовые проверки читают живой `config.accessMode`, а не режим исполнителя

**Где:** `App/AppModel+HostTools.swift:255` (`handleTeamTasks`), `:637` (`handlePresent`),
`:675` (`handlePluginManager`); `App/AppModel+Agent.swift:478-489` (создание `ToolExecutor`
и host-closure); `App/AppModel+HostTools.swift:73` (`handleHostTool` не принимает режим);
`HostTools.swift:1183-1199` (субагентский executor).

**Что не так:** `ToolExecutor` фиксирует `accessMode` при создании (`Agent.swift:480`,
`HostTools.swift:1185`), а хостовые обработчики читают `config.accessMode` в момент вызова.
Если пользователь переключил режим в композере посреди раунда (или инструмент вызван из
executor’а с другим режимом), файловые инструменты работают в старом режиме, а `present`,
`plugin_manager`, `team_tasks` — в новом. Например, раунд начат в `workspaceWrite`, пользователь
переключил на `readOnly`: `write` ещё может выполниться (executor со старым снимком), а
`plugin_manager(set_plugin)` уже будет заблокирован. Обратный случай: `present` вне папки в
`readOnly`-раунде пройдёт после переключения на `fullAccess`, хотя файловые инструменты
этого раунда всё ещё ограничены.

**Влияние:** несогласованное поведение и обход ожидаемого ограничения в гонке; архитектурно
хостовые инструменты не подчиняются тому же снимку режима, что и файловые.

**Исправление:** зафиксировать `let accessMode = config.accessMode` один раз на раунд (и на
субагента), передавать его в `toolSchemas`, `systemPrompt`, `ToolExecutor` и в
`handleHostTool(name:arguments:threadID:accessMode:)`; в `handlePresent`, `handleTeamTasks`,
`handlePluginManager` проверять переданный режим (с fallback на `config.accessMode` для
прямых вызовов из self-test).

### 3.4. [P2] В «Только чтение» остаются инструменты с побочными эффектами

**Где:** `ToolSchemas.swift:123-137`; `BrowserAutomation.swift:546-581`;
`AppModel+HostTools.swift:115-123,160-250`; `Services/MCPService.swift:248-280`;
`ToolExecutor.swift:1207-1282,1571-1590`; `Services/SkillRegistry.swift:22-35`.

| Инструмент | Побочный эффект | Где | Оценка |
|---|---|---|---|
| `browser_screenshot` | Создаёт PNG в `~/Library/Application Support/Melon Harness V2/browser/` | `BrowserAutomation.swift:567-575` | Заявлено в `AccessMode.detail` («снимки браузера») — можно оставить, но стоит явно указать запись в store |
| `browser_open`, `browser_wait`, `browser_scroll`, `show_in_browser` | Навигация/состояние встроенного браузера, сеть | `ToolExecutor.swift:136-140`, `BrowserAutomation.swift:15-28` | Не мутирует ФС, считается чтением; ок |
| `mcp_list`, `mcp_resources`, `mcp_read_resource` | Запускают stdio MCP-сервер (`Process` в `MCPService.swift:248-280`), могут ходить в сеть (HTTP MCP) и читать чужие ресурсы | `HostTools.swift:115-122,160-249` | Стоит описать в `detail`/README или считать запуск процессом; `mcp_call` заблокирован |
| `lsp_diagnostics/hover/definition/symbols/completion` | Запускают LSP-сервер из `lsp.json` (`LSPService.server`) и могут писать кэш сервера | `ToolExecutor.swift:1207-1282` | Процесс-побочка; для файлов путь проверяется `resolve` |
| `subagent` | Запускает вложенного агента: тратит API-квоту, наследует `readOnly` и не имеет хостовых инструментов | `HostTools.swift:965-971,1182-1199` | Инструменты ограничены, но это не «бесплатное чтение»; упомянуть в `detail` |
| `skill` | Читает `~/.agents/skills`, `~/.claude/skills` и др. вне рабочей папки | `SkillRegistry.swift:22-35`, `ToolExecutor.swift:1571-1590` | Только чтение, утечки записи нет; но выходит за пределы рабочей папки в любом режиме |
| `todo_write`, `present`, `ask_user_question` | Меняют состояние чата/UI, ждут пользователя | `HostTools.swift:75-80` | Осознанные интерактивные инструменты; в `readOnly` остаются |
| `web_fetch`, `web_search` | Сеть | `ToolExecutor.swift:132-135` | Чтение; ок |
| `list_session`, `list_workspace`, `list_agents`, `im_list`, `im_read` | Читают данные приложения/IM вне рабочей папки | `HostTools.swift:83-104` | Только чтение |

Это не дыра безопасности (App Sandbox выключен, `bash`/`pwsh` в `readOnly` заблокированы), но
описание режима и матрица совместимости не перечисляют запуск MCP/LSP-процессов и запись
скриншота в store. Нужно либо дополнить `AccessMode.detail` и README, либо явно
классифицировать эти инструменты (например, оставить как есть, но написать «запускает
MCP/LSP-серверы»).

### 3.5. [P2] Текст поповера и доступность выбранной строки

**Где:** `Views/AccessModePopover.swift:31`, `:57-120`.

**Что не так:** подпись «Влияет на то, какие инструменты видит модель в этом чате» говорит о
локальности для чата, хотя `config.accessMode` — глобальная настройка приложения и влияет на
все чаты и субагентов (`Models.swift:17`, `AppModel.swift:1505-1509`). В строке выбора
визуальная галочка есть, но нет трейта доступности (`accessibilityAddTraits(.isSelected)`),
поэтому VoiceOver не сообщает, какой режим выбран.

**Исправление:** заменить текст на честный, например «Действует для всех чатов и субагентов:
какие инструменты видит модель и может ли она выходить за рабочую папку»; добавить
`.accessibilityAddTraits(selected ? .isSelected : [])` (или `.accessibilityValue("выбрано")`).

### 3.6. [P2] Промпт субагента не сообщает режим доступа

**Где:** `App/AppModel+HostTools.swift:1024-1028`, `:1181-1199`.

**Что не так:** `subagentSystemPrompt()` — статический текст без режима, рабочей папки и
Plan Mode. Ограничения при этом действуют: `schemas` отфильтрованы `subagentToolSchemas`
(без хостовых), `executor` создан с `config.accessMode`. Но субагент не знает, что в
«Только чтение» ему недоступны `write`/`edit`/`bash`, и может пытаться их вызвать (схем их
нет, но модель может сгаллюцинировать имя), а в `workspaceWrite` не знает о запрете выхода
за рабочую папку.

**Исправление:** параметризовать `subagentSystemPrompt(accessMode:workspace:)` и добавить в
контекст строку «Режим доступа: …» с `detail` и путём рабочей папки; для Plan Mode явно
передать состояние утверждения (см. 3.2).

### 3.7. [P2] Пробелы в self-test

**Где:** `App/AppModel+SelfTest.swift:1444-1491`; `:775-780`.

Сейчас проверяются только `write`, `edit`, `bash`, `im_send`, `browser_click`,
`team_tasks`, `plugin_manager`, `present`, `read`, `bash workdir`, `run_code`. Нет проверок:

- остальных мутирующих: `pwsh`, `mcp_call`, `schedule_create`, `schedule_delete`, `im_sync`,
  `im_mark_read`, `im_create`, `im_delete`, `browser_type`, `browser_press`, `job_kill`,
  `worktree_create`, `worktree_remove`, `workspace_dependencies`;
- legacy-алиасов `write_file`, `edit_file`, `run_command` в `readOnly`;
- того, что `systemPrompt` не перечисляет недоступные инструменты и не противоречит режиму;
- промпта субагента и наследования им режима;
- Plan Mode для фонового (не активного) чата и для субагента;
- согласованности `ToolExecutor.accessMode` и хостовых обработчиков (`present`,
  `plugin_manager`, `team_tasks`) при смене режима;
- побочных инструментов `readOnly` (`mcp_list`, `lsp_*`, `browser_screenshot`) — хотя бы на
  уровне «не блокируются и не меняют файлы рабочей папки».

После исправлений 3.1–3.3 эти проверки стоит добавить, чтобы дефекты не вернулись.

## 4. План исправлений

### P1 (согласованность режима)

1. **Единый предикат доступности инструмента** в `AppModel+Agent.swift`:
   `isToolAvailable(name:thread:hasProject:)` = `isAllowed` + (Plan Mode: не мутирующий или
   `thread.planApproved == true`) + ядро + плагин + `requiresProject`. Использовать его и в
   `toolSchemas`, и в `systemPrompt` для `toolLines` (недоступные либо скрывать, либо
   помечать «недоступно в текущем режиме»).
2. **Поток в `toolSchemas`:** `toolSchemas(hasProject:thread:)`; в `runModelRound` передавать
   `liveThread`; в субагенте — родительский поток/его `planApproved` (или явное решение не
   наследовать ожидание плана). Один раз считать схемы на раунд и использовать их для
   `allowedNames`.
3. **Снимок режима на раунд:** `let accessMode = config.accessMode` до формирования
   `systemPrompt`/схем/executor; передать `accessMode` в `handleHostTool` и проверять его в
   `handlePresent`, `handleTeamTasks`, `handlePluginManager` (с дефолтом
   `config.accessMode` для прямых вызовов).
4. **Plan Mode на исполнении:** в `ToolExecutor` добавить флаг запрета мутирующих вызовов
   (или фильтровать `records` перед `execute`), чтобы скрытие схем не было единственной
   защитой.

### P2 (честность и покрытие)

5. Исправить текст и доступность в `AccessModePopover.swift`.
6. Добавить режим доступа и путь рабочей папки в `subagentSystemPrompt`.
7. Дополнить `AccessMode.detail`, README и матрицу совместимости: MCP/LSP-процессы,
   `browser_screenshot` в store, `skill` читает пользовательские каталоги, `subagent`
   расходует квоту; при необходимости — классифицировать эти инструменты в
   `mutatingTools`/отдельном списке.
8. Расширить `AppModel+SelfTest.swift` проверками из 3.7 и обновить счётчик/README/лог.

## 5. Состояние сборки и проверок

- Код текущим аудитом не изменялся, сборка не пересобиралась.
- `Design/selftest-headless.log`: 479 проверок, `SELF-TEST PASSED` (включая текущие проверки
  режимов доступа, `run_code`, `present`, субагентов и композера).
- После внесения исправлений P1/P2 потребуется: сборка `Scripts/build.sh`, `Scripts/ci.sh`
  (ожидаемо 479+ проверок, browser 19), `Scripts/ui-smoke.sh`, установка в `/Applications` и
  перезапуск приложения через ⌘Q.
