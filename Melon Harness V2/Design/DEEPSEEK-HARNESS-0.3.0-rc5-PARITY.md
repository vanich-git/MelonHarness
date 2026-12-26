# Паритет с DeepSeek Harness 0.3.0-rc5

Дата: 2026-12-25
Эталон: `deepseek-ai/deepseek-harness` → `dsh-v0.3.0-rc.5`
(релиз 2026-12-23, release notes `rc.1`–`rc.5`).
Версия Melon Harness: **0.3.0-rc5**.
Снимок каталога: `Design/dsh-tool-catalog.md` (SHA-256
`f54d58a84739…`, 86 заголовков), базовая линия —
`Design/dsh-baseline.json`.

## Главный вывод

**Модельный контракт инструментов и крупные новинки 0.3.0-rc5
перенесены.** Канонический контур Melon Harness содержит **88 имён**:
86 имён из `docs/tool-catalog.md` и 2 динамических инструмента DSH
(`cua_run_code`, `subagent_fork`). Расхождений с каталогом нет:

```bash
python3 Scripts/dsh_upstream.py tools --catalog-file Design/dsh-tool-catalog.md
# DSH catalog tools: 86 · dynamic: 2 · total: 88
# Melon Harness canonical tools: 88 · dynamic covered: cua_run_code, subagent_fork
# Common catalog: 86 · DSH-only: 0 · Melon-only: 0
```

Старые имена (37 штук: `write_file`, `read_file`, `run_command`,
`browser_*`, `mcp_*`, `lsp_diagnostics` …) остаются исполняемыми
legacy-алиасами. Схемы: 30 общих ручных + 56 сгенерированных из каталога
DSH (`DSHToolSchemas.swift`) + 2 динамических (`DSHExtraSchemas.swift`).
Каждый инструмент перечислен в `CoreManifest.bundled()`, привязан к
плагину и покрыт матрицей `HarnessCompatibility`.

## Что сделано по 0.3.0-rc5

| Область DSH 0.3.0-rc5 | Реализация в Melon Harness | Статус |
| --- | --- | --- |
| Контракт инструментов: `document_*`, `stagehand_*`, `lsp`, `terminal_*`, `user_terminal_*`, `session_*`, `team_task_*`, `enter/exit_worktree`, `plugin_market`, `cordis_inspect`, `exit_plan_mode`, `create/get/update_goal`, `schedule_view/edit`, `im_*` (history, members, read_file/image, reply, send_file), MCP resource templates, `ralph`, `workflow`, `load_workspace_dependencies`, `subagent_oar`, `interrupt_agent`, `send_message`, `wait_agent`, `cua_run_code`, `subagent_fork` | `ToolSchemas.swift`, `DSHToolSchemas.swift`, `DSHExtraSchemas.swift`, `ToolExecutor.swift`, `AppModel+HostTools.swift` | **Готово** (см. ограничения ниже) |
| Computer Use (CUA) | `ComputerUseService.swift`: список приложений/окон (CGWindowList), скриншоты (`screencapture`), активация/запуск, клики, прокрутка, ввод текста и клавиш (CGEvent), JS-объект `cua` в `cua_run_code` (JavaScriptCore), статус разрешений Accessibility/Screen Recording; плагин «Computer Use» | **Готово, базовый объём** |
| Коннекторы MCP и импорт | `SettingsMCPTab`: панель «Коннекторы» (Filesystem, Context7, Sequential Thinking, Memory, Playwright) и импорт из Codex (`~/.codex/config.toml`) и Claude (`~/.claude.json`); парсеры и дедупликация в `MCPConfigImport.swift`, `AppModel+MCPSettings.swift` | **Готово (базовый каталог; облачные коннекторы — вручную как MCP)** |
| Code review и PR | Вкладка правого сайдбара «Code Review»: изменённые файлы, копирование diff, заметки ревью (`melonHarness.codeReviewNotes`), ссылка на pull requests GitHub из `.git/config` | **Готово** |
| Web remote connection | `RemoteConnectionService.swift`: локальный NWListener HTTP-сервер, `/`, `/api/status`, `/api/message`, `/api/pair`, токен и отдельные токены устройств (`remote-devices.json`, 0600), QR-код и управление в «Настройки → Общие» | **Готово, локальная сеть** |
| Session panel | Вкладка «Session» в правом сайдбаре (сведения о сессии, субагенты, фоновые задачи, боковые чаты, действия) + кнопка в топбаре | **Готово** |
| Read/unread | Явная отметка непрочитанным (`markedUnread`, бейдж, пункт контекстного меню и меню «Чат» ⌥⌘U), снятие при открытии/ответе | **Готово** |
| Импорт DeepSeek и Chat mode | Импорт JSON-экспортов DeepSeek (conversations, mapping, вложенные `content.parts`) в меню и «+» композера; Chat mode отключает инструменты в схемах и системном промпте (⌥⌘C, пункт меню) | **Готово** |
| Голосовой ввод и озвучка | `SpeechService.swift`: `SFSpeechRecognizer` (ru-RU) + AVAudioEngine, вставка транскрипта в черновик; TTS `AVSpeechSynthesizer`, кнопка озвучки у ответа и ⌥⌘S | **Готово** (нужны разрешения macOS) |
| Timeline | Вкладка «Timeline»: задачи, субагенты, team tasks, расписания, сообщения и боковые чаты по времени | **Готово** |
| Side conversations | `/side` и пункт «Боковой чат»: отдельный чат-ветка с вкладкой в правом сайдбаре и собственным композером | **Готово** |
| Автопродолжение сессий | Переключатель «Автопродолжение» в «Настройки → Общие → Агент»; при запуске продолжает прерванный чат | **Готово** |
| Git-маркетплейс плагинов | `BundleService` клонирует `git+https://…`, `…git` и `https://github.com/owner/repo` (`git clone --depth 1`); в «Настройки → Плагины» — установка папки/ZIP, Git URL, список и удаление бандлов | **Готово** |
| Document tools | `DocumentTools.swift`: конвертация текст/CSV/PDF (нативный CoreText для текста → PDF, LibreOffice при наличии), пересчёт книг, рендер страниц PDF в PNG | **Готово** |
| PTY-инструменты | `terminal_open/read/send/signal/list/close`, `user_terminal_list/read` поверх существующего PTY-панели; `sendRaw`/`sendSignal` в `PTYSession` | **Готово** |
| Прочее | Цели (create/get/update_goal), расписания view/edit, поиск и трассировка сессий, team_task_*, worktree enter/exit, `plugin_market` (индексы из `melonHarness.pluginMarket.indexes`), `cordis_inspect`, `exit_plan_mode`, `ralph`, `workflow` | **Готово** |

## Честные ограничения

- **Computer Use**: реализованы нативные примитивы (окна, скриншоты,
  клики, ввод, клавиши, запуск приложений), но нет полного дерева
  Accessibility и распознавания содержимого экрана; для ввода нужно
  выдать разрешение Accessibility, для скриншотов — Screen Recording.
- **workflow**: выполняет последовательные шаги, извлечённые из вызовов
  `agent("…")`, без полноценного JavaScript-рантайма DSH.
- **Stagehand tabs**: работает с одной встроенной страницей WKWebView;
  список вкладок — один активный документ.
- **Удалённое подключение**: локальная сеть без TLS; токен и устройства
  хранятся локально, сервер запускается вручную.
- **Голосовой ввод**: требует разрешений «Микрофон» и «Распознавание
  речи»; распознавание зависит от системного сервиса Apple.
- **Коннекторы**: встроенный каталог содержит базовые MCP-коннекторы
  (Filesystem, Context7, Sequential Thinking, Memory, Playwright) и импорт
  из Codex/Claude; облачные официальные коннекторы DSH с входом по
  аккаунту (Linear, Notion, Tencent Docs, Feishu, WeCom, Tencent Meeting,
  DingTalk) подключаются как обычные MCP-серверы (URL/команда/токен) —
  отдельных OAuth-мастеров для них нет.
- **Бандлы из Git**: клонируется только HTTPS без интерактивной
  авторизации (`GIT_TERMINAL_PROMPT=0`).
- UI-элементы новых функций проверены сборкой и self-test на уровне
  моделей/сервисов; отдельные скриншоты новых панелей не снимались.

## Проверка

- `Scripts/dsh_upstream.py tools --catalog-file Design/dsh-tool-catalog.md` —
  86 + 2 = 88, DSH-only 0, Melon-only 0.
- Headless self-test против mock Melon API: **615 из 615** проверок
  (включая 88 канонических имён, 37 legacy-алиасов, 56+2 схем,
  `document_convert`, `MCPFormat.resourceTemplates`, парсеры Codex/Claude,
  IM `history`/`readMessage`/`members`/`reply`/`sendFile`/`readMedia`,
  TeamTaskService `get`/`delete`, ScheduleService `view`/`update`,
  read/unread, Chat mode, боковой чат, импорт DeepSeek (conversations и
  mapping), очистку markdown для TTS, `cua_run_code`, автопродолжение и
  PTY `sendRaw`/`sendSignal`). Лог — `Design/selftest-headless.log`.
- Browser self-test: **19 из 19**.
- Сборка: универсальная `x86_64 arm64`, ad-hoc подпись,
  `codesign --verify --deep --strict` проходит.
- Самопроверка идёт против mock; CUA, голос и удалённое подключение с
  реальными разрешениями/устройствами в автоматике не проверялись.

## Система переноса будущих релизов DSH

Уникальный контур обновления описан в
[`PORTING-DEEPSEEK-HARNESS.md`](PORTING-DEEPSEEK-HARNESS.md) и состоит из:

1. `Scripts/dsh_upstream.py sync [TAG]` — одна команда: скачивает каталог
   нового релиза, сохраняет снимок, перегенерирует схемы, обновляет
   версию в `Info.plist`, пишет `Design/dsh-baseline.json` и печатает
   diff имён с чек-листом переноса;
2. `Scripts/gen_dsh_tool_schemas.py` — генератор Swift-схем из
   `docs/tool-catalog.md`;
3. `Design/dsh-tool-catalog.md` и `Design/dsh-baseline.json` — офлайн
   эталон контракта и история версий;
4. жёсткие проверки self-test (88 имён, схемы, покрытие матрицы,
   legacy-алиасы), которые ломают сборку при дрейфе контракта.
