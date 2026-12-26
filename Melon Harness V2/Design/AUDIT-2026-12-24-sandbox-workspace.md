# Аудит Melon Harness V2 — песочница и рабочая область по умолчанию

Дата: 2026-12-24. Проверялись исходники `MelonHarnessV2/` (все файлы Swift), `Support/Info.plist`,
`Support/MelonHarnessV2.entitlements`, `project.yml`, `Scripts/build.sh`, `Scripts/install.sh`, README,
матрица совместимости и self-test (424 проверки, `Design/selftest-headless.log`). Код не менялся:
это отчёт по результатам чтения исходников, лога self-test и отдельной проверки алгоритма `resolve`
(мини-скрипт на Swift, результаты в разделе 3.1).

## Коротко

- **Песочницы macOS у приложения нет.** App Sandbox выключен (`com.apple.security.app-sandbox=false`),
  hardened runtime выключен, подпись ad-hoc. Единственное «ограничение» — проверки в
  `ToolExecutor`, и они действуют только на файловые инструменты, `workdir` и путь к файлам в
  `present`. `bash`/`pwsh` выполняются от пользователя без песочницы и могут читать/писать что угодно
  и ходить в сеть. В `.workspaceWrite` это не граница безопасности, а «поводок» для аккуратной модели;
  UI (`AccessMode.detail`) и README про отсутствие песочницы у bash пишут честно, но README/матрица
  совместимости всё же называют режимы «ограничением» и перечисляют не все мутирующие инструменты.
- **Рабочая область по умолчанию в целом работает:** чат без проекта получает виртуальный проект
  `defaultWorkspaceID` с папкой `~/Documents/Melon Harness`, агенту доступны файлы, терминал, Run,
  `present`, панели «Файлы»/«Терминал»/«Изменения», ссылки на документы, `list_workspace` /
  `list_session(workspace_id: "default")` / `list_agents` и расписания. Это покрыто 15+ проверками
  self-test.
- **Но есть реальные дефекты:**
  1. `ToolExecutor.resolve` теряет промежуточные несуществующие папки: `write("a/b/file.txt")`
     создаёт `file.txt` в корне (подтверждено скриптом). Это ломает создание вложенных файлов и
     `workdir` с двумя отсутствующими сегментами.
  2. `worktree_list/create/remove` и `workspace_dependencies` в чате рабочей области по умолчанию
     падают с «Не выбран проект», хотя `list_workspace` рекламирует `default`; к тому же эти
     хостовые инструменты берут **глобально выбранный** проект, а не рабочую область вызывающего
     чата — фоновый чат может работать не с той папкой.
  3. Папка `~/Documents/Melon Harness` создаётся через `try?` с молчаливым провалом (TCC-запрос
     к Documents у неподписанного ad-hoc приложения, отказ пользователя, удалённая папка) — агент
     потом получает «Папка проекта больше не существует» без объяснения, что это рабочая область.
  4. В «Только чтение» проходят изменяющие состояние хостовые инструменты: `plugin_manager`
     (`set_plugin`, `install_bundle`, `remove_bundle`, `set_version_exemption`), `team_tasks`
     (`create/update/claim`), `todo_write`.
  5. `present` игнорирует `.fullAccess`: файл вне рабочей папки отклоняется, хотя файловые
     инструменты в этом режиме его видят.
  6. `GitService.isRepository` ищет `.git` у предков до 12 уровней: если `~/Documents` или `~` —
     git-репозиторий, «Изменения» для рабочей области по умолчанию покажут чужой репозиторий.
  7. `schedule_create(project_id: "default")` не принимает id из `list_workspace`, а вызов без
     `project_id` из чата проекта создаёт расписание для рабочей области по умолчанию.

## 1. Что за песочница в этой сборке

| Механизм | Состояние | Где |
|---|---|---|
| App Sandbox | **выключен** (`com.apple.security.app-sandbox = false`) | `Support/MelonHarnessV2.entitlements` |
| `com.apple.security.network.client` | включён, но без App Sandbox инертен | там же |
| Hardened runtime | **выключен** (`ENABLE_HARDENED_RUNTIME: NO`) | `project.yml:17` |
| Подпись | ad-hoc (`CODE_SIGN_IDENTITY: "-"`, `codesign --force --deep --sign -`) | `project.yml:15`, `Scripts/build.sh:32-35`, `Scripts/install.sh:30-33` |
| TCC-описания для Documents | нет `NSDocumentsFolderUsageDescription` | `Support/Info.plist` |
| Сетевые ограничения | нет: `NSAllowsArbitraryLoads` | `Support/Info.plist` |

Итого: приложение — обычный неподписанный (ad-hoc) процесс с правами пользователя. Оно может
читать/писать любые файлы пользователя (с TCC-запросом для Documents/Desktop/Downloads), сеть и
запускать процессы. «Песочница» в Melon Harness — это только `ToolExecutor`:

- `ToolExecutor.execute` (`Services/ToolExecutor.swift:60-62`) проверяет
  `HarnessTools.isAllowed(name:accessMode:)` **до** любого инструмента, включая хостовые
  (`ToolSchemas.swift:124-137`).
- `projectRoot()` (`ToolExecutor.swift:175-185`) каждый раз проверяет, что корень существует и это
  папка; иначе ошибка «Проект не выбран…» (когда `root == nil`) или «Папка проекта больше не
  существует: …».
- `resolve()` (`ToolExecutor.swift:187-220`) разворачивает `~`, считает относительные пути от
  корня, разрешает симлинки существующих путей и для `.workspaceWrite`/`.readOnly` требует, чтобы
  итог лежал внутри корня (сравнение с завершающим `/`, `ToolExecutor.swift:212-219`); в
  `.fullAccess` путь возвращается без проверки.
- `bash` и `pwsh` (`ToolExecutor.swift:1088-1182`) проверяют только `workdir` через `resolve` и что
  это существующая папка; сама команда уходит в `/bin/zsh -lc` (`ShellRunner.shell`) или
  `pwsh -Command` от пользователя, с полным доступом к ФС и сети. В `.workspaceWrite` `bash`
  разрешён, значит конфинмент файловых инструментов обходится одной командой `cd ..` —
  это не уязвимость, а свойство модели (и оно описано в UI), но важно не считать режим защитой
  от prompt injection.
- `.readOnly` скрывает и блокирует `mutatingTools` (`ToolSchemas.swift:124-131`): `write`,
  `write_file`, `edit`, `edit_file`, `apply_patch`, `str_replace_editor`, `bash`, `run_command`,
  `job_kill`, `im_send`, `im_mark_read`, `im_create`, `im_delete`, `browser_click`, `browser_type`,
  `browser_press`, `mcp_call`, `pwsh`, `schedule_create`, `schedule_delete`, `im_sync`,
  `worktree_create`, `worktree_remove`, `workspace_dependencies`. Оболочка в этом режиме напрямую
  недоступна, поэтому граница для ФС здесь заметно жёстче.
- `run_code` (`ToolExecutor.swift:1190-1200`, `Services/RunCode.swift:233-295`) исполняет JS в
  `RunCodeWorkerProcess` без файлового доступа и сети; вложенный `callTool` проверяет
  `allowedNames` и идёт через `executor.execute`, так что `readOnly` и выключенные плагины
  соблюдаются (покрыто проверками self-test).
- Субагенты (`App/AppModel+HostTools.swift:1166-1183`) получают тот же корень `workspace(for:)` и
  ту же `config.accessMode`; хостовые инструменты субагентам не выдаются
  (`subagentToolSchemas`, `HostTools.swift:949-955`).

## 2. Что работает правильно

Проверено чтением кода и подтверждено self-test (424/424, `Design/selftest-headless.log`):

- Чат без проекта (`newChat()` → `newDefaultWorkspaceChat()`, `AppModel.swift:819-833`) получает
  `selectedProjectID = nil`; `workspace(for:)` (`AppModel.swift:265-270`) возвращает виртуальный
  проект `Рабочая область` с `id = defaultWorkspaceID` и путём `~/Documents/Melon Harness`.
- Агентский цикл берёт рабочую область из потока (`runAgentLoop`, `AppModel+Agent.swift:148`) и
  создаёт `ToolExecutor(root: project.url, accessMode: config.accessMode, …)` с `allowedNames`
  (`AppModel+Agent.swift:407-430`). Для чата без проекта корень — папка рабочей области.
- Системный промпт (`AppModel+Agent.swift:1083-1091`) объясняет, что это полноценная рабочая
  папка, даёт путь, содержимое и инструкции; отдельной ветки «проект не выбран» нет.
- Все файловые инструменты (`read`, `write`, `edit`, `apply_patch`, `str_replace_editor`, `glob`,
  `grep`, `read_image`, `office_read`, `lsp_*`) идут через `projectRoot()` + `resolve()`, поэтому
  в `.workspaceWrite`/`.readOnly` не выходят за корень (кроме дефекта 3.1 для несуществующих
  вложенных путей); `.fullAccess` действительно читает и пишет вне папки — self-test проверяет
  оба режима (`AppModel+SelfTest.swift:1352-1388`).
- `readOnly` блокирует изменяющие файловые и сетевые инструменты в исполнителе и скрывает их из
  схем — self-test `AppModel+SelfTest.swift:1354-1365`.
- Терминал: вкладки и «Старт» открывают `model.workspace(for: model.activeThread).url`
  (`Views/GlassPanels.swift:595,606`), т.е. папку рабочей области по умолчанию.
- Run: `runButtonPressed`/`startRun` берут `activeWorkspace` (`AppModel.swift:1784-1817`), команда
  для рабочей области хранится в `config.defaultRunCommand` (`AppModel.swift:1822-1828`).
- Панели «Файлы», «Изменения», «Настройки проекта» и терминал используют `activeProject`
  (всегда есть за счёт `defaultWorkspaceProject`, `AppModel.swift:506-508`) или
  `workspace(for:)`; в настройках рабочая область подписана «Рабочая область», без кнопки
  «Убрать проект» (`Views/RightBarViews.swift:176-178,347-355`).
- Ссылки на файлы: `resolveDocumentURL` ищет в выбранном проекте, рабочей области активного чата,
  `defaultWorkspaceURL` и папке данных (`App/AppModel+Documents.swift:11-37`); `present` и
  `presentedFileURL` считают корень от `workspace(for: thread)` (`HostTools.swift:601-654`).
- Список чатов/проектов: `list_workspace` показывает `- default · «Рабочая область» · <путь>`
  (`HostTools.swift:885-905`), `list_session` принимает `workspace_id: "default"`, `workspace`,
  «Рабочая область» и UUID рабочей области (`HostTools.swift:849-861`), `list_agents` берёт
  рабочую область из потока (`HostTools.swift:908-919`).
- Расписания без проекта запускаются в рабочей области (`AppModel.swift:1409-1426`), субагенты
  работают в рабочей области потока (`HostTools.swift:1162-1167`).
- Self-test покрывает рабочую область: виртуальный проект, создание папки, промпт, наличие
  `read`/`write`/`bash`/`present`, запись и `bash pwd`, `present` и `presentedFileURL`, команду
  запуска, `list_agents`/`list_workspace`/`list_session` (`AppModel+SelfTest.swift:1401-1455`), а
  также убирает за собой `melonselftest-default.txt` и `selftest-default-agent.txt`
  (`AppModel+SelfTest.swift:1863-1864`).

## 3. Найденные проблемы

### 3.1. P1 — `resolve()` теряет промежуточные несуществующие папки

`Services/ToolExecutor.swift:202-211`: если путь не существует, код поднимается до ближайшего
существующего родителя и приклеивает **только `lastPathComponent`**. Все промежуточные
компоненты пропадают.

Проверка (тот же алгоритм, `swift check.swift`, корень `/tmp/melon-audit-resolve/root`):

```
new.txt           -> root/new.txt            (ок)
a/b/new.txt       -> root/new.txt            (должно root/a/b/new.txt)
sub/new.txt       -> root/sub/new.txt        (ок)
sub/deep/new.txt  -> root/sub/new.txt        (должно root/sub/deep/new.txt)
sub/../x/y.txt    -> root/y.txt              (должно root/x/y.txt)
../outside/z.txt  -> <parent>/z.txt          (потом отклоняется проверкой конфинмента)
```

Последствия:
- `write`/`write_file`, `apply_patch`, `str_replace_editor create` молча создают файл не там:
  `write("a/b/file.txt")` пишет `root/file.txt` и отвечает «Файл создан: file.txt» — модель думает,
  что создала вложенный файл. `writeText` при этом создаёт папку только у фактического пути
  (`ToolExecutor.swift:289-292`).
- `bash`/`pwsh` с `workdir` из двух отсутствующих сегментов: `resolve` может вернуть **другую
  существующую папку** (`workdir: "a/b"` при существующей `root/b` и отсутствующей `root/a`
  выполнится в `root/b` вместо ошибки «Рабочая папка не найдена»).
- Ошибки «Файл не найден: …» и `relativePath` для отсутствующих вложенных файлов показывают не тот
  путь.

Исправление: после нахождения существующего родителя добавлять к нему весь остаток пути, а не
последний компонент, например вычислить `tail = standardized.path` относительно `parent.path`
(`String(standardized.path.dropFirst(parent.path.count + 1))`) и сделать
`resolvedParent.appendingPathComponent(tail)`. Добавить self-test: `write("a/b/file.txt")` →
файл лежит в `a/b`; `bash(workdir: "a/b")` при отсутствии `a` → понятная ошибка; `read` нового
вложенного файла.

### 3.2. P1 — хостовые инструменты рабочей области по умолчанию

`App/AppModel+HostTools.swift:1601-1606`:

```swift
private func projectForHostTool(_ args: [String: Any], threadID: UUID) -> Project? {
    if let raw = ... project_id ... {
        return projects.first(where: { id == raw || name == raw })
    }
    return selectedProject
}
```

- `projects` не содержит виртуальный проект рабочей области, поэтому `project_id: "default"`
  (значение из `list_workspace`) не находится: «Проект «default» не найден. Список: list_workspace.»
- Без `project_id` в чате рабочей области `selectedProject == nil` → `worktree_list`,
  `worktree_create`, `worktree_remove` падают с «Не выбран проект. Откройте проект или передайте
  project_id из list_workspace.», а `workspace_dependencies` — с «Зависимости рабочей области
  хранятся у проекта…».
- Даже если подставить виртуальный проект, `handleWorkspaceDependencies`
  (`HostTools.swift:1644-1646`) ищет `projects.firstIndex(where: { $0.id == project.id })` — для
  рабочей области индекса нет.
- `threadID` в функции не используется: в фоновом чате (другой поток, пока пользователь смотрит
  проект) `worktree_*`/`workspace_dependencies` без `project_id` применятся к **выбранному в
  сайдбаре** проекту, а не к рабочей области вызывающего чата. Для чата проекта B, запущенного
  в фоне при выбранном проекте A, worktree создастся в репозитории A.
- `WorktreeService.list/create/remove` (`Services/WorktreeService.swift:42-120`) проверяют
  `git rev-parse --is-inside-work-tree`, так что для `~/Documents/Melon Harness` без git ошибка
  была бы «не git-репозиторий» — это нормально, но сообщение «Не выбран проект» вводит в
  заблуждение.

Исправление: резолвить рабочую область по потоку: `let workspace = workspace(for: threadID)` и
поддерживать алиасы `default`/`workspace`/имя/`defaultWorkspaceID`; для `worktree_*` в рабочей
области отдавать понятное «Рабочая область по умолчанию — не git-репозиторий» или работать через
`workspace(for:)` (WorktreeService принимает `Project`, виртуальный проект ему подойдёт, если папка
— git-репозиторий); для `workspace_dependencies` либо хранить зависимости рабочей области в
конфиге, либо честно отвечать, что они есть только у проектов (и поправить `ToolSchemas.swift`
и `list_workspace`). Заодно перевести остальные хостовые вызовы с глобального `selectedProject`
на `workspace(for:)` там, где есть `threadID`.

### 3.3. P1 — рабочая область в `~/Documents` создаётся молча и без запасного пути

- `AppModel.ensureDefaultWorkspace()` (`AppModel.swift:226-233`) делает
  `try? FileManager.default.createDirectory(...)` и **всегда возвращает URL**, даже если папка не
  создалась. `defaultWorkspaceProject` (`AppModel.swift:242-252`) вызывает его при каждом
  обращении, включая отрисовку UI (`defaultWorkspaceDisplayPath` в строках сайдбара и меню
  проектов, `list_workspace`).
- Приложение не в App Sandbox и подписано ad-hoc: первый доступ к `~/Documents` вызовет
  системный TCC-запрос (в `Info.plist` нет `NSDocumentsFolderUsageDescription`, будет общий
  текст). Отказ пользователя, запрет в «Конфиденциальность → Файлы и папки», удаление папки или
  изменение подписи при переустановке (cdhash меняется) приводят к тому, что `createDirectory`
  тихо падает.
- Дальше `ToolExecutor.projectRoot()` (`ToolExecutor.swift:175-185`) вернёт «Папка проекта больше
  не существует: /Users/…/Documents/Melon Harness» — без подсказки, что это рабочая область по
  умолчанию и что делать; терминал (`PTYSession.start`) покажет «Не удалось запустить терминал»,
  Run — ошибку запуска, `present` — «Файл не найден».
- Панель «Изменения» для рабочей области предлагает «Инициализировать git» и создаёт репозиторий
  прямо в `~/Documents/Melon Harness` (`Views/GlassPanels.swift:203-224`) — работает, но стоит
  понимать, что это папка пользователя в Documents.

Исправление: сделать `ensureDefaultWorkspace()` возвращающей `Result`/опциональную и сохранять
последнюю ошибку (показывать в пустом состоянии рабочей области и в ответе `list_workspace`), при
ошибке в Documents — фолбэк на `~/Library/Application Support/Melon Harness/Workspace` (и
использовать его везде через одну функцию); в `projectRoot()` для корня по умолчанию писать
«Рабочая область по умолчанию недоступна: <путь>. …»; добавить `NSDocumentsFolderUsageDescription`
в `Info.plist`; описать TCC-запрос в README.

### 3.4. P2 — «Только чтение» пропускает изменяющие хостовые инструменты

`mutatingTools` (`Services/ToolSchemas.swift:124-131`) не содержит `plugin_manager`, `team_tasks`,
`todo_write`, `ask_user_question`, `present`, `subagent`, `im_list`/`schedule_list`/`list_*`.
При этом:

- `plugin_manager` (`HostTools.swift:659-766`) в режиме «Только чтение» может `set_plugin`,
  `set_bundle`, `install_bundle` (скачивает zip по URL и пишет в `bundles/`), `remove_bundle`,
  `set_version_exemption` — меняет настройки и файлы в папке данных.
- `team_tasks` (`HostTools.swift:253-289`) может `create`, `update`, `claim` — пишет
  `team_tasks.json`.
- `todo_write` меняет `ChatThread.todos`, `ask_user_question`/`present` меняют состояние чата
  (это ожидаемо и безвредно).
- `mcp_list`/`mcp_resources`/`mcp_read_resource` разрешены и запускают stdio-серверы из `mcp.json`
  (произвольные команды) — побочный эффект в виде процессов; `mcp_call` заблокирован.

Описание режима (`Models.swift:153-156`) и README (`README.md:59-63`) перечисляют только
часть `mutatingTools`: в README не названы `pwsh`, `schedule_create`, `schedule_delete`, `im_sync`,
`worktree_create`, `worktree_remove`, `workspace_dependencies`, `mcp_call`; матрица
совместимости (`HarnessCompatibility.swift:152`) — тем более. Это расходится с поведением
`ToolExecutor`.

Исправление: либо добавить проверки в обработчики (`guard config.accessMode != .readOnly` для
мутирующих действий `plugin_manager`/`team_tasks`), либо считать это осознанным исключением и
честно перечислить в README/матрице/`AccessMode.detail`; синхронизировать списки и добавить
self-test на `readOnly` + `plugin_manager set_plugin`/`team_tasks create`.

### 3.5. P2 — `present` не учитывает `.fullAccess`

`HostTools.swift:601-644`: путь всегда проверяется на префикс рабочей папки
(`resolved.path.hasPrefix(rootPath)`, `rootPath` с завершающим `/` — сама проверка корректна, без
ложных срабатываний на соседние папки). В `.fullAccess` файловые инструменты могут читать и
писать вне рабочей папки, а `present` файл вне неё отклоняет сообщением «выходит за пределы
рабочей папки», и `thread.presentedFiles` хранит только относительные пути, которые
`presentedFileURL` (`HostTools.swift:650-654`) снова склеивает с корнем. Это ломает сценарий
«Полный доступ»: агент подготовил результат в `/tmp/...` и не может его показать.

Исправление: в `.fullAccess` принимать абсолютные пути вне корня (хранить их как абсолютные и
учитывать это в `presentedFileURL`), либо явно документировать, что `present` всегда ограничен
рабочей папкой. В матрице совместимости (`HarnessCompatibility.swift:136`) и README
(`README.md:51`) сейчас написано «проверяет файлы внутри проекта» — для рабочей области по
умолчанию это неверная формулировка, правильнее «внутри рабочей папки».

### 3.6. P2 — `GitService.isRepository` принимает репозиторий-предка

`Services/FileTree.swift:98-108`: функция идёт вверх на 12 уровней и возвращает `true`, если
`.git` найден у любого предка. Используется в `ChangesModel.snapshot` (`Services/ChangesModel.swift:40-48`)
и `FileTree.diffStat` (`FileTree.swift:110-111`). Если `~/Documents` или домашняя папка — git-репозиторий
(частый случай для dotfiles), панель «Изменения» рабочей области по умолчанию покажет изменения
этого родительского репозитория (ограниченные `-- .`), а не «Не git-репозиторий»; для проекта,
лежащего внутри монорепозитория, будет та же картина. `GitSnapshot.isInsideProjectRepo`
(`ChangesModel.swift:32`) объявлено, но нигде не выставляется в `false` — мёртвое поле.

Исправление: проверять `.git` именно в папке рабочей области (или сравнивать
`git -C path rev-parse --show-toplevel` с `path`), а для вложенных репозиториев показывать
подсказку «папка внутри репозитория X»; либо использовать `isInsideProjectRepo`. Тест: временный
репозиторий с подпапкой → для подпапки `isRepository == false` (или флаг «внутри repo»).

### 3.7. P2 — `schedule_create` и id рабочей области

`HostTools.swift:319-339`: `project_id` ищется только в `projects`, поэтому значение `default` из
`list_workspace` не принимается («Проект «default» не найден»). Без `project_id` расписание всегда
создаётся для рабочей области по умолчанию (`projectID = nil`), даже если вызов сделан из чата
проекта — это соответствует описанию схемы (`ToolSchemas.swift:684-690`), но неочевидно.
`runDueSchedules` при этом корректно открывает чат проекта или рабочей области
(`AppModel.swift:1409-1426`).

Исправление: принимать алиасы `default`/`workspace`/имя/UUID рабочей области как `nil`; при
желании — по умолчанию брать `workspace(for: threadID)` для вызова из проекта (но это меняет
контракт схемы — лучше только алиасы и явное описание).

### 3.8. P3 — восстановленные терминалы с исчезнувшей папкой

`PTYTerminal.restore` (`Services/PTYTerminal.swift:204-220`) восстанавливает вкладки с сохранённым
путём без проверки; `PTYSession.start` (`PTYTerminal.swift:37-87`) ставит
`process.currentDirectoryURL = directory` и при отсутствии папки получает ошибку `Process.run()`
и пишет в вывод «Не удалось запустить терминал: …». Для рабочей области это возможно, если
пользователь удалил `~/Documents/Melon Harness`; новые сессии лечатся
`ensureDefaultWorkspace()` в `workspace(for:)`, восстановленные — нет. Плюс `start(in:)`
переиспользует активную вкладку и молча меняет ей папку при переключении рабочей области.

Исправление: перед `process.run()` проверять существование каталога; для восстановленных вкладок
рабочей области пересоздавать папку, для остальных — показывать понятное сообщение и/или
открывать домашнюю папку.

### 3.9. P3 — мелкие несогласованности и мёртвый код

- `Views/GlassPanels.swift:193`: `if model.activeProject == nil` — ветка недостижима, потому что
  `activeProject` (`AppModel.swift:506-508`) возвращает `defaultWorkspaceProject` при `nil`.
  Безвредно, но вводит в заблуждение.
- `HarnessTools.requiresProject` (`ToolSchemas.swift:18-26`) содержит `present`, хотя рабочая
  область по умолчанию тоже рабочая папка; реальные вызовы всегда передают `hasProject: true`
  (`AppModel+Agent.swift:239,425`, `HostTools.swift:1165`), так что фильтр сейчас работает
  только в self-test. Либо переименовать/убрать `present` из списка, либо передавать
  фактическое значение.
- `Views/DocumentPreviewViews.swift:96`: подзаголовок документа сокращает путь только по
  `selectedProject`, для рабочей области показывает `~/Documents/Melon Harness/...` — не баг,
  но можно использовать `activeProject`.
- `AppModel+Maintenance.swift:215`: `reloadAfterRestore` восстанавливает `selectedProjectID`
  без проверки, что проект есть в `projects`, в отличие от `init` (`AppModel.swift:314-325`).
  При битом бэкапе возможен `selectedProjectID` на несуществующий проект: `activeProject`
  станет рабочей областью, а сайдбар отфильтрует чаты по несуществующему id.
- `AppModel+Agent.swift:425`: `allowedNames` строится из `toolSchemas(hasProject: true)`, который
  читает `activeThread?.planApproved` — это выбранный в UI чат, а не чат, для которого идёт
  раунд. Для фонового чата в Plan Mode набор инструментов может быть посчитан по другому чату.
  `config.accessMode` при этом проверяется в `ToolExecutor` уже для конкретного вызова.
- `Scripts/install.sh:12`: `pgrep -x "Melon Harness V2"` — мёртвая проверка, продукт называется
  `Melon Harness` (следующая проверка на строке 16 рабочая). Безвредно.
- README (`README.md:132`) описывает рабочую область, но не упоминает TCC-запрос к Documents,
  ad-hoc подпись и отсутствие App Sandbox/hardened runtime; `entitlements` с
  `com.apple.security.network.client` при выключенном App Sandbox может создать ложное
  впечатление, что песочница есть.

## 4. Проверено и не проверено

Проверено: чтение всех перечисленных файлов; лог self-test 424/424; отдельный Swift-скрипт для
алгоритма `resolve` (раздел 3.1). Сборка и self-test для этого аудита не запускались, код не
менялся.

Не проверялось вживую: поведение TCC-запроса при первом доступе к `~/Documents` и после
переустановки ad-hoc сборки (нужен реальный запуск с чистым TCC), реальный выход `bash` за
пределы рабочей области (следует из `ShellRunner.shell`, не воспроизводился), поведение
`plugin_manager install_bundle`/`mcp_list` под `readOnly` (следует из кода).

## 5. Порядок исправлений

1. `ToolExecutor.resolve` — сохранять хвост пути; self-test на вложенное создание и `workdir`
   (3.1).
2. `projectForHostTool` и `handleWorkspaceDependencies` — рабочая область по потоку, алиасы
   `default`, понятные ошибки для `worktree_*`/зависимостей (3.2).
3. `ensureDefaultWorkspace` — результат/ошибка, фолбэк, `NSDocumentsFolderUsageDescription`,
   текст ошибки `projectRoot` для рабочей области (3.3).
4. `readOnly`: закрыть мутирующие действия `plugin_manager`/`team_tasks` или задокументировать;
   синхронизировать README/матрицу/`AccessMode.detail` (3.4).
5. `present` в `.fullAccess`; формулировка «рабочая папка» в README/матрице (3.5).
6. `GitService.isRepository` — только собственный `.git` (или флаг «внутри repo») (3.6).
7. `schedule_create` — алиасы рабочей области (3.7); терминал — проверка каталога (3.8);
   мелочи из 3.9 и README про отсутствие OS-песочницы (3.9).


## Статус: исправлено (2026-12-24)

- Песочница/разрешения: рабочая область перенесена из `~/Documents/Melon Harness` в
  `~/Melon Harness` (вне TCC-папки «Документы»), `ensureDefaultWorkspace()` больше не глотает
  ошибку (`defaultWorkspaceError`, тост и текст на приветственном экране), в `Info.plist` добавлено
  `NSDocumentsFolderUsageDescription`, а `Scripts/build.sh` и `Scripts/install.sh` подписывают
  приложение сертификатом Apple Development из связки ключей (стабильная designated requirement
  вместо меняющегося cdhash; `MELON_SIGN_IDENTITY` для переопределения, иначе ad-hoc). Сохранённые
  вкладки терминала из старой папки переназначаются на новую, `PTYSession.start` пересоздаёт
  отсутствующую папку или открывает домашнюю с пояснением.
- 3.1: `ToolExecutor.resolve` сохраняет все отсутствующие компоненты пути; добавлены проверки
  вложенной записи и `workdir`.
- 3.2: `projectForHostTool` берёт рабочую область вызывающего чата, принимает `default`/`workspace`,
  `worktree_*` и `workspace_dependencies` в рабочей области отвечают по существу.
- 3.4: в «Только чтение» изменяющие действия `plugin_manager` и `team_tasks` отклоняются.
- 3.5: `present` в «Полном доступе» принимает файлы вне рабочей папки.
- 3.6: `GitService.isRepository` (и `WorktreeService.isRepo`) требуют собственный `.git`;
  мёртвое поле `isInsideProjectRepo` удалено.
- 3.7: `schedule_create` принимает `default` и по умолчанию привязывает расписание к рабочей
  области текущего чата.
- 3.9: убрана мёртвая ветка «Нет рабочей папки» в «Изменениях», `present` убран из
  `requiresProject`, удалён мёртвый `pgrep` в `install.sh`.
- Self-test: 438 из 438 (добавлены проверки всех исправлений), браузерный 19 из 19, ui-smoke
  пройден, приложение установлено в `/Applications` с подписью Apple Development.
