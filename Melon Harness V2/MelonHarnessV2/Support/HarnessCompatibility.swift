import SwiftUI

/// Honest map of what the native Melon Harness implements from the
/// DeepSeek Harness surface and what is still missing. The Plugins panel
/// shows this matrix next to the core version.
enum CompatibilityStatus: String {
    case full
    case partial
    case missing

    var title: String {
        switch self {
        case .full: return "Готово"
        case .partial: return "Частично"
        case .missing: return "Нет"
        }
    }

    var icon: String {
        switch self {
        case .full: return "checkmark"
        case .partial: return "circle.lefthalf.filled"
        case .missing: return "minus"
        }
    }

    var color: Color {
        switch self {
        case .full: return GlassTheme.green
        case .partial: return GlassTheme.accent
        case .missing: return GlassTheme.tertiary
        }
    }
}

struct CompatibilityGroup: Identifiable {
    let id: String
    let title: String
    let icon: String
    let status: CompatibilityStatus
    let note: String
    let tools: [String]
}

enum HarnessCompatibility {
    static let groups: [CompatibilityGroup] = [
        CompatibilityGroup(
            id: "workspace",
            title: "Файлы, поиск и патчи",
            icon: "folder.fill",
            status: .full,
            note: "Полный набор рабочего пространства: glob, grep, чтение, метаданные изображений, запись, точечная правка, Codex-патч Add/Update/Delete/Move и редактор строк.",
            tools: ["glob", "grep", "read", "read_image", "write", "edit", "apply_patch", "str_replace_editor"]
        ),
        CompatibilityGroup(
            id: "terminal",
            title: "Bash и фоновые задачи",
            icon: "terminal.fill",
            status: .partial,
            note: "Фореграунд и фоновый bash с workdir, таймаутами, job_list/job_output/job_kill, а также pwsh (PowerShell), если он установлен в системе: без установленного pwsh инструмент даёт понятную ошибку. Фоновые задачи видны чипом в верхней панели и открываются с живым выводом в правом сайдбаре. Интерактивный zsh в PTY — в группе «Постоянный терминал (PTY)».",
            tools: ["bash", "pwsh", "job_list", "job_output", "job_kill"]
        ),
        CompatibilityGroup(
            id: "web",
            title: "Веб",
            icon: "globe",
            status: .full,
            note: "web_fetch читает HTTP(S) как текст без JavaScript; web_search ищет через HTML DuckDuckGo и возвращает заголовки, ссылки и сниппеты.",
            tools: ["web_fetch", "web_search"]
        ),
        CompatibilityGroup(
            id: "browser",
            title: "Браузер",
            icon: "safari",
            status: .full,
            note: "show_in_browser открывает URL во встроенном WKWebView, browser_open загружает URL и ждёт тишины (включая новые ресурсы), а автоматизация Stagehand работает с той же страницей: browser_snapshot и поиск элементов в top document, same-origin iframe и open shadow DOM, browser_click, browser_type, browser_press, browser_scroll, browser_screenshot (в каталог store) и browser_wait.",
            tools: [
                "show_in_browser", "browser_open", "browser_snapshot", "browser_click",
                "browser_type", "browser_press", "browser_scroll", "browser_screenshot",
                "browser_wait"
            ]
        ),
        CompatibilityGroup(
            id: "im",
            title: "IM-чаты",
            icon: "bubble.left.and.bubble.right",
            status: .full,
            note: "Локальный IM-мост в im.json: im_list, im_read, im_send, im_mark_read, im_create, im_delete. Опционально подключается реальный транспорт Telegram (im_transport.json: type=telegram, token, api_base): im_sync забирает getUpdates в im.json с дедупликацией, im_send для чатов с transport=telegram отправляет sendMessage. Без im_transport.json мост остаётся локальным; токен не печатается.",
            tools: ["im_list", "im_read", "im_send", "im_mark_read", "im_create", "im_delete", "im_sync"]
        ),
        CompatibilityGroup(
            id: "session",
            title: "Сессии и проекты",
            icon: "rectangle.stack",
            status: .partial,
            note: "list_session (активные и архивные чаты), list_workspace и list_agents показывают локальные чаты, проекты, рабочую область по умолчанию, субагентов и фоновые задачи. workspace_dependencies хранит дополнительные папки проекта (Project.dependencies), они видны в list_workspace и системном промпте (у рабочей области по умолчанию зависимостей нет). Чаты можно переименовывать, копировать, архивировать, удалять (с подтверждением) и экспортировать/импортировать из меню «Чат»; в сайдбаре есть поиск. Цель чата задаётся командой /goal; интервальные расписания — в группе «Задачи, планирование и расписания».",
            tools: ["list_session", "list_workspace", "list_agents", "workspace_dependencies"]
        ),
        CompatibilityGroup(
            id: "interaction",
            title: "Вопросы пользователю",
            icon: "questionmark.bubble",
            status: .full,
            note: "ask_user_question открывает карточку над композером с вариантами, мультивыбором, своим ответом и пропуском; ответ возвращается как tool result.",
            tools: ["ask_user_question"]
        ),
        CompatibilityGroup(
            id: "planning",
            title: "Задачи, планирование и расписания",
            icon: "checklist",
            status: .partial,
            note: "todo_write ведёт список задач чата и показывает прогресс над композером; schedule_list/schedule_create/schedule_delete хранят интервальные расписания в schedules.json и запускают промпт в новом чате (в проекте или рабочей области по умолчанию; project_id принимает id, имя или default/workspace, а без него берётся рабочая область текущего чата), пока приложение открыто и агент свободен. Plan Mode и цель /goal доступны в чате (Plan Mode — переключателем в поповере лимитов).",
            tools: ["todo_write", "schedule_list", "schedule_create", "schedule_delete"]
        ),
        CompatibilityGroup(
            id: "skills",
            title: "Навыки",
            icon: "book.closed",
            status: .partial,
            note: "skill читает SKILL.md и файлы навыка из skills/, .agents/skills, .claude/skills и .codex/skills проекта и домашней папки. Маркетплейс навыков не перенесён.",
            tools: ["skill"]
        ),
        CompatibilityGroup(
            id: "subagents",
            title: "Субагенты",
            icon: "person.2",
            status: .partial,
            note: "subagent запускает вложенный агент с отдельным стримящимся чатом (размышления, инструменты, результат): чат виден чипом после названия чата в верхней панели и открывается в правом сайдбаре. subagent(tasks: [...]) запускает до 4 субагентов параллельно, у каждого свой чат; list_subagent_models показывает модели, list_agents — активных субагентов и фоновые задачи. team_tasks ведёт общую доску задач в team_tasks.json (list/create/update/claim), которую видят все чаты и субагенты. В чате субагента можно отправить follow-up, модель субагентов выбирается в настройках. Параллельных основных чатов (не субагентов) нет.",
            tools: ["subagent", "list_subagent_models", "list_agents", "team_tasks"]
        ),
        CompatibilityGroup(
            id: "deliverables",
            title: "Результаты",
            icon: "shippingbox",
            status: .full,
            note: "present проверяет файлы внутри рабочей папки (в «Полном доступе» — любой файл) и показывает их пилюлями под чатом с открытием в Finder.",
            tools: ["present"]
        ),
        CompatibilityGroup(
            id: "plugins",
            title: "Плагины и бандлы",
            icon: "puzzlepiece.extension",
            status: .partial,
            note: "plugin_manager переключает встроенные плагины, показывает встроенный бандл, ставит и удаляет бандлы-плагины (локальная папка/.zip или https-zip из маркетплейса, bundle.json с MCP-серверами), читает каталог маркетплейса (list_marketplace) и делает инспекцию рантайма (inspect). Исключения версий пока информационные.",
            tools: ["plugin_manager"]
        ),
        CompatibilityGroup(
            id: "access",
            title: "Режимы доступа",
            icon: "lock.open",
            status: .full,
            note: "Режим хранится в AppConfig и действует для всех чатов и субагентов. «Только чтение» скрывает write/edit/apply_patch/str_replace_editor/bash/run_command/pwsh/job_kill/im_send/im_mark_read/im_create/im_delete/im_sync/browser_click/browser_type/browser_press/mcp_call/schedule_create/schedule_delete/worktree_create/worktree_remove/workspace_dependencies из function calling, из списка инструментов системного промпта и блокирует их в ToolExecutor; в plugin_manager и team_tasks разрешены только чтение и list, изменяющие действия отклоняются. Снимки браузера пишутся в browser/ store, mcp_list/mcp_resources/mcp_read_resource и lsp_* запускают серверы, skill читает пользовательские каталоги навыков, subagent работает только на чтение. «Запись в рабочей области» ограничивает файловые инструменты и workdir рабочей папкой (bash выполняется без песочницы); «Полный доступ» разрешает файлы и workdir вне неё. Режим и Plan Mode фиксируются на раунд и передаются в схемы, промпт, ToolExecutor и хостовые проверки; Plan Mode привязан к thread.planApproved и блокирует мутирующие вызовы на исполнении, включая изменяющие действия plugin_manager и team_tasks. Переключатель — слева в композере рядом с +.",
            tools: []
        ),
        CompatibilityGroup(
            id: "mcp",
            title: "MCP-клиент и ресурсы",
            icon: "network",
            status: .full,
            note: "MCP-клиент: stdio (JSON-RPC 2.0 newline-delimited) и Streamable HTTP (POST, ответ JSON или SSE). Серверы из mcp.json (command или url) и установленных бандлов. Авторизация: статический token (Bearer) или OAuth client_credentials (token_url/client_id/client_secret, токен кешируется). mcp_list показывает инструменты и промпты, mcp_call, mcp_resources, mcp_read_resource; упавший stdio-сервер перезапускается и повторяет вызов один раз; процессы серверов не остаются после вызова.",
            tools: ["mcp_list", "mcp_call", "mcp_resources", "mcp_read_resource"]
        ),
        CompatibilityGroup(
            id: "ptc",
            title: "PTC run_code",
            icon: "curlybraces",
            status: .full,
            note: "run_code выполняет JavaScript в JavaScriptCore: console.log собирает вывод, последнее выражение или top-level return возвращается, callTool(name, args) вызывает инструменты приложения через ToolExecutor и возвращает {content, isError}. До 25 вызовов за запуск, вложенный run_code запрещён, учитываются режим доступа и выключенные плагины; файлового доступа и сети, кроме callTool, нет.",
            tools: ["run_code"]
        ),
        CompatibilityGroup(
            id: "office",
            title: "Офисные документы",
            icon: "doc.richtext",
            status: .full,
            note: "office_read читает текст .docx (абзацы Word), .xlsx (листы, shared strings и значения ячеек) и .pptx (слайды) внутри рабочей папки через системный unzip и разбор XML. Файлы до 100 МБ, вывод до 28 тыс. символов; встроенные изображения и PDF пока не извлекаются.",
            tools: ["office_read"]
        ),
        CompatibilityGroup(
            id: "marketplace",
            title: "Маркетплейс и бандлы",
            icon: "shippingbox",
            status: .full,
            note: "Бандл — папка или .zip с bundle.json (schema 1: id, title, version, mcpServers). plugin_manager install_bundle ставит локальный путь или https-zip (опционально sha256), list_marketplace читает каталог {bundles:[{id,title,version,downloadURL}]}, remove_bundle удаляет бандл; серверы бандла доступны в mcp_list как <bundle>/<server>.",
            tools: ["plugin_manager"]
        ),
        CompatibilityGroup(
            id: "worktrees",
            title: "Worktree и изменения",
            icon: "arrow.triangle.branch",
            status: .full,
            note: "git worktree вне репозитория (worktrees/<project>/<name>): worktree_list, worktree_create(name, branch?, base?), worktree_remove(name); грязный worktree не удаляется молча. Без project_id инструмент работает в рабочей области вызывающего чата (у рабочей области по умолчанию нет своего .git). Панель «Изменения» показывает git status/diff только когда .git есть в самой рабочей папке.",
            tools: ["worktree_list", "worktree_create", "worktree_remove"]
        ),
        CompatibilityGroup(
            id: "lsp",
            title: "LSP и инспекция",
            icon: "chevron.left.forwardslash.chevron.right",
            status: .full,
            note: "LSP-клиент по stdio из lsp.json (Content-Length фрейминг): lsp_diagnostics (initialize → didOpen → publishDiagnostics), lsp_hover, lsp_definition, lsp_symbols и lsp_completion. Cordis-style инспекция рантайма — plugin_manager inspect (плагины, MCP, бандлы, расписания, задачи, агент, PTY; API-ключ не раскрывается).",
            tools: ["lsp_diagnostics", "lsp_hover", "lsp_definition", "lsp_symbols", "lsp_completion", "lsp", "plugin_manager"]
        ),
        CompatibilityGroup(
            id: "parallel",
            title: "Параллельные субагенты",
            icon: "person.3",
            status: .full,
            note: "subagent(tasks: [1–4]) запускает субагентов одновременно, у каждого свой чат в правом сайдбаре и чип; ответ объединяет итоги в исходном порядке. Основные чаты по-прежнему выполняются по одному (очередь).",
            tools: ["subagent"]
        ),
        CompatibilityGroup(
            id: "attachments",
            title: "Вложения в композер",
            icon: "paperclip",
            status: .full,
            note: "Кнопка-скрепка и чипы вложений в композере: текст файлов (до 3 файлов по 20 тыс. символов) встраивается в сообщение пользователя, изображения и остальные файлы передаются метаданными; вложения сохраняются в истории чата и очищаются после отправки.",
            tools: []
        ),
        CompatibilityGroup(
            id: "notifications",
            title: "Уведомления",
            icon: "bell",
            status: .full,
            note: "UserNotifications: баннер о завершении или ошибке агента, когда приложение неактивно; переключатель — в «Настройки → Общие → Интерфейс», по умолчанию включено. В self-test уведомления не отправляются.",
            tools: []
        ),
        CompatibilityGroup(
            id: "localization",
            title: "Локализация",
            icon: "globe.badge.chevron.backward",
            status: .partial,
            note: "Переключатель языка ru/en в «Настройки → Общие → Интерфейс» (применяется после перезапуска): en.lproj/Localizable.strings переводит каркас SwiftUI (панели, меню, сайдбар, композер, настройки) и L10n.t для программных строк. Длинные русские подсказки и сообщения инструментов пока не переведены.",
            tools: []
        ),
        CompatibilityGroup(
            id: "pty",
            title: "Постоянный терминал (PTY)",
            icon: "terminal",
            status: .full,
            note: "Живой zsh в PTY (через /usr/bin/script) в панели «Терминал»: вывод со снятием ANSI, поле ввода, Ctrl-C, «Старт»/«Стоп», несколько PTY-вкладок; процессы завершаются при выходе.",
            tools: []
        ),
        CompatibilityGroup(
            id: "upstream-tools",
            title: "Инструменты DeepSeek Harness 0.3.0-rc5",
            icon: "wrench.and.screwdriver",
            status: .full,
            note: "Канонический контур инструментов приведён к каталогу DeepSeek Harness 0.3.0-rc5: 86 имён каталога и 2 динамических инструмента (cua_run_code, subagent_fork), всего 88. Перенесены IM, MCP-ресурсы и шаблоны, Stagehand, document_*, cordis_inspect, терминальные инструменты, цели, расписания edit/view, session query, управление субагентами, team_task_*, enter/exit_worktree, workflow, ralph, load_workspace_dependencies, plugin_market. Старые имена остаются legacy-алиасами.",
            tools: [
                "cua_run_code", "subagent_fork",
                "im_history", "im_members", "im_read_file", "im_read_image", "im_reply", "im_send_file",
                "session_send_message", "plugin_market", "list_mcp_resource_templates", "list_mcp_resources",
                "read_mcp_resource", "stagehand_act", "stagehand_extract", "stagehand_navigate",
                "stagehand_observe", "stagehand_screenshot", "stagehand_tabs", "exit_plan_mode",
                "document_convert", "document_recalculate", "document_render", "cordis_inspect",
                "change_host", "list_host", "terminal_close", "terminal_list", "terminal_open",
                "terminal_read", "terminal_send", "terminal_signal", "user_terminal_list",
                "user_terminal_read", "create_goal", "get_goal", "update_goal", "schedule_edit",
                "schedule_view", "ralph", "session_event_read", "session_event_search",
                "session_event_trace", "session_search", "session_trace", "subagent_oar",
                "interrupt_agent", "send_message", "wait_agent", "team_task_create", "team_task_get",
                "team_task_list", "team_task_update", "enter_worktree", "exit_worktree", "workflow",
                "load_workspace_dependencies"
            ]
        ),
        CompatibilityGroup(
            id: "dsh030",
            title: "DeepSeek Harness 0.3.0-rc5",
            icon: "arrow.triangle.2.circlepath",
            status: .partial,
            note: "Крупные подсистемы 0.3.0-rc5 перенесены: Computer Use (нативные окна, скриншоты, клики, клавиатура и cua_run_code), коннекторы MCP и импорт из Codex/Claude, панель Code Review с заметками и ссылкой на PR, локальное удалённое подключение с QR и токенами устройств, Session panel, отметки прочитано/непрочитано, импорт диалогов DeepSeek, Chat mode, голосовой ввод и озвучка, Timeline, боковые чаты, автопродолжение сессий и установка бандлов из Git. Контракт инструментов приведён к 88 каноническим именам DeepSeek Harness 0.3.0-rc5.",
            tools: []
        ),
        CompatibilityGroup(
            id: "missing",
            title: "Ограничения переноса",
            icon: "hourglass",
            status: .missing,
            note: "Возможности 0.3.0-rc5 перенесены, но часть реализована в упрощённом нативном объёме: Computer Use работает через CGEvent/screencapture и не строит полное дерево Accessibility; workflow разбирает шаги agent(\"…\") без полноценного JavaScript-движка; Stagehand tabs работает с одной встроенной страницей; удалённое подключение рассчитано на локальную сеть без TLS; голосовому вводу нужны разрешения «Микрофон» и «Распознавание речи». Подробности — в Design/DEEPSEEK-HARNESS-0.3.0-rc5-PARITY.md.",
            tools: []
        )
    ]

    static var coveredTools: [String] {
        groups.flatMap(\.tools)
    }

    static var missingCanonicalTools: [String] {
        let covered = Set(coveredTools)
        return HarnessTools.canonicalNames.filter { !covered.contains($0) }
    }
}
