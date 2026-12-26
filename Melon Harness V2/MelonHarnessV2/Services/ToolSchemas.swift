import Foundation

/// Model-facing tools follow the names and JSON shapes of DeepSeek Harness.
/// Legacy V2 names (list_files, read_file, run_command, ...) remain executable
/// aliases so older chats and V1-style tests keep working.
enum HarnessTools {
    static let hostTools: Set<String> = [
        "todo_write", "ask_user_question", "present", "plugin_manager",
        "subagent", "list_subagent_models", "list_session", "list_workspace",
        "list_agents", "im_list", "im_read", "im_send", "im_mark_read",
        "im_create", "im_delete", "im_history", "im_members", "im_read_file",
        "im_read_image", "im_reply", "im_send_file",
        "mcp_list", "mcp_call", "mcp_resources", "mcp_read_resource",
        "list_mcp_resource_templates", "list_mcp_resources", "read_mcp_resource",
        "team_tasks", "team_task_create", "team_task_get", "team_task_list", "team_task_update",
        "schedule_list", "schedule_create", "schedule_delete", "schedule_edit", "schedule_view",
        "im_sync", "worktree_list", "worktree_create", "worktree_remove",
        "enter_worktree", "exit_worktree", "workspace_dependencies", "load_workspace_dependencies",
        "session_send_message", "session_event_read", "session_event_search",
        "session_event_trace", "session_search", "session_trace",
        "plugin_market", "cordis_inspect", "exit_plan_mode",
        "change_host", "list_host", "terminal_close", "terminal_list",
        "terminal_open", "terminal_read", "terminal_send", "terminal_signal",
        "user_terminal_list", "user_terminal_read",
        "create_goal", "get_goal", "update_goal",
        "interrupt_agent", "send_message", "wait_agent", "subagent_oar", "ralph", "workflow",
        "cua_run_code", "subagent_fork"
    ]

    static let requiresProject: Set<String> = [
        "glob", "grep", "read", "read_image", "write", "edit", "apply_patch",
        "str_replace_editor", "bash", "pwsh", "job_list", "job_output", "job_kill",
        "document_convert", "document_recalculate", "document_render",
        "lsp", "enter_worktree", "exit_worktree",
        "office_read", "lsp_diagnostics", "lsp_hover", "lsp_definition",
        "lsp_symbols", "lsp_completion",
        "list_files", "read_file", "search_files", "write_file", "edit_file",
        "run_command"
    ]

    static let canonicalNames: [String] = [
        "im_history", "im_members", "im_read", "im_read_file", "im_read_image",
        "im_reply", "im_send", "im_send_file", "session_send_message",
        "plugin_manager", "plugin_market", "list_mcp_resource_templates",
        "list_mcp_resources", "read_mcp_resource", "stagehand_act",
        "stagehand_extract", "stagehand_navigate", "stagehand_observe",
        "stagehand_screenshot", "stagehand_tabs", "ask_user_question", "run_code",
        "exit_plan_mode", "bash", "document_convert", "document_recalculate",
        "document_render", "present", "pwsh", "cordis_inspect", "str_replace_editor",
        "apply_patch", "edit", "read", "read_image", "write", "glob", "grep",
        "change_host", "list_host", "terminal_close", "terminal_list",
        "terminal_open", "terminal_read", "terminal_send", "terminal_signal",
        "user_terminal_list", "user_terminal_read", "create_goal", "get_goal",
        "update_goal", "schedule_create", "schedule_edit", "schedule_list",
        "schedule_view", "lsp", "ralph", "skill", "list_session", "list_workspace",
        "session_event_read", "session_event_search", "session_event_trace",
        "session_search", "session_trace", "subagent_oar", "list_subagent_models",
        "subagent", "interrupt_agent", "list_agents", "send_message", "wait_agent",
        "job_kill", "job_list", "job_output", "team_task_create", "team_task_get",
        "team_task_list", "team_task_update", "todo_write", "enter_worktree",
        "exit_worktree", "workflow", "load_workspace_dependencies", "web_fetch",
        "web_search", "cua_run_code", "subagent_fork"
    ]

    static let legacyNames: Set<String> = [
        "browser_click", "browser_open", "browser_press", "browser_screenshot",
        "browser_scroll", "browser_snapshot", "browser_type", "browser_wait",
        "edit_file", "fetch_url", "im_create", "im_delete", "im_list",
        "im_mark_read", "im_sync", "list_files", "lsp_completion", "lsp_definition",
        "lsp_diagnostics", "lsp_hover", "lsp_symbols", "mcp_call", "mcp_list",
        "mcp_read_resource", "mcp_resources", "office_read", "read_file",
        "run_command", "schedule_delete", "search_files", "show_in_browser",
        "team_tasks", "workspace_dependencies", "worktree_create", "worktree_list",
        "worktree_remove", "write_file"
    ]

    /// Short usage hints for the system prompt. They are combined with the
    /// manifest's plugin titles and tool lists, so a core metadata update
    /// changes what the model is told without rebuilding the app.
    static let usageHints: [String: String] = [
        "glob": "glob(pattern, path?) — найти файлы по маске",
        "grep": "grep(pattern, path?, include?) — поиск по содержимому",
        "read": "read(file_path, offset?, limit?) — прочитать строки файла",
        "read_image": "read_image(file_path) — формат и размеры изображения",
        "office_read": "office_read(file_path) — текст docx/xlsx/pptx",
        "pwsh": "pwsh(command, workdir?, timeoutMs?) — PowerShell-команда (нужен pwsh)",
        "write": "write(file_path, content) — создать или перезаписать файл",
        "edit": "edit(file_path, old_string, new_string, replace_all?) — точечная замена",
        "apply_patch": "apply_patch(input) — патч *** Add/Update/Delete/Move File",
        "str_replace_editor": "str_replace_editor(command, path, …) — view/create/str_replace/insert",
        "bash": "bash(command, workdir?, timeoutMs?, run_in_background?, description?) — zsh-команда",
        "job_list": "job_list — список фоновых задач",
        "job_output": "job_output(job_id, wait?, timeout_ms?) — вывод задачи",
        "job_kill": "job_kill(job_id, reason?) — остановить задачу",
        "web_fetch": "web_fetch(url) — страница как текст",
        "web_search": "web_search(queries) — DuckDuckGo, 1–10 запросов",
        "show_in_browser": "show_in_browser(url) — открыть URL в панели «Браузер»",
        "browser_open": "browser_open(url, timeout_ms?) — открыть URL во встроенном браузере и дождаться загрузки",
        "browser_snapshot": "browser_snapshot — снимок страницы: URL, текст и элементы с ref (включая iframe и open shadow DOM)",
        "browser_click": "browser_click(ref|selector|x, y) — клик по элементу встроенного браузера",
        "browser_type": "browser_type(ref|selector, text, submit?) — ввод текста в поле страницы",
        "browser_press": "browser_press(key, ref?, selector?) — нажатие клавиши (Enter, Tab, Escape…)",
        "browser_scroll": "browser_scroll(direction?, ref?, selector?, deltaY?) — прокрутка страницы",
        "browser_screenshot": "browser_screenshot — PNG-снимок встроенного браузера",
        "browser_wait": "browser_wait(target?, selector?, timeout_ms?) — дождаться загрузки, текста или элемента",
        "todo_write": "todo_write(todos) — полный список задач чата",
        "ask_user_question": "ask_user_question(questions) — вопрос пользователю",
        "skill": "skill(name, file?) — загрузить SKILL.md или файл навыка",
        "plugin_manager": "plugin_manager(action, …) — плагины, бандлы и совместимость",
        "present": "present(files) — показать 1–4 файла-результата",
        "subagent": "subagent(description, prompt, name?) — делегировать задачу субагенту",
        "list_subagent_models": "list_subagent_models — модели для субагента",
        "list_session": "list_session — локальные чаты",
        "list_workspace": "list_workspace — проекты",
        "list_agents": "list_agents — дерево агентов и фоновых задач",
        "im_list": "im_list — список IM-чатов из im.json",
        "im_read": "im_read(chat_id, limit?) — прочитать сообщения IM-чата",
        "im_send": "im_send(chat_id, text) — отправить сообщение в IM-чат (локальный мост)",
        "im_mark_read": "im_mark_read(chat_id) — отметить IM-чат прочитанным",
        "im_create": "im_create(title) — создать IM-чат в локальном мосту im.json",
        "im_delete": "im_delete(chat_id) — удалить IM-чат из локального моста im.json",
        "mcp_list": "mcp_list(server?) — MCP-серверы из mcp.json и их инструменты",
        "mcp_call": "mcp_call(server, tool, arguments?) — вызвать инструмент MCP-сервера",
        "mcp_resources": "mcp_resources(server) — ресурсы MCP-сервера",
        "mcp_read_resource": "mcp_read_resource(server, uri) — прочитать ресурс MCP",
        "run_code": "run_code(code, description?) — JavaScript (JavaScriptCore) с callTool(name, args) и console.log",
        "team_tasks": "team_tasks(action, …) — общая доска задач (list/create/update/claim)",
        "schedule_list": "schedule_list — интервальные расписания",
        "schedule_create": "schedule_create(title, prompt, every_minutes, project_id?) — создать расписание",
        "schedule_delete": "schedule_delete(id) — удалить расписание",
        "im_sync": "im_sync(limit?) — забрать входящие Telegram в im.json",
        "worktree_list": "worktree_list(project_id?) — список git worktree проекта",
        "worktree_create": "worktree_create(name, branch?, base?, project_id?) — создать git worktree",
        "worktree_remove": "worktree_remove(name, project_id?) — удалить git worktree",
        "workspace_dependencies": "workspace_dependencies(project_id?, add?, remove?) — папки-зависимости проекта",
        "lsp_diagnostics": "lsp_diagnostics(file_path, server?, timeout_ms?) — диагностика LSP для файла",
        "lsp_hover": "lsp_hover(file_path, line, character, server?, timeout_ms?) — подсказка LSP в позиции",
        "lsp_definition": "lsp_definition(file_path, line, character, server?, timeout_ms?) — переход к определению LSP",
        "lsp_symbols": "lsp_symbols(file_path, server?, timeout_ms?) — символы файла из LSP",
        "lsp_completion": "lsp_completion(file_path, line, character, server?, timeout_ms?) — автодополнение LSP в позиции"
    ]

    static func promptLine(for name: String) -> String {
        usageHints[name] ?? name
    }

    static let names: Set<String> = Set(canonicalNames).union(legacyNames)

    /// Tools that change state or cause side effects; hidden and blocked in
    /// read-only mode.
    static let mutatingTools: Set<String> = [
        "write", "write_file", "edit", "edit_file", "apply_patch",
        "str_replace_editor", "bash", "run_command", "job_kill",
        "im_send", "im_mark_read", "im_create", "im_delete", "im_reply", "im_send_file",
        "browser_click", "browser_type", "browser_press",
        "stagehand_act", "stagehand_navigate",
        "mcp_call", "pwsh", "schedule_create", "schedule_delete", "schedule_edit",
        "im_sync", "worktree_create", "worktree_remove", "workspace_dependencies",
        "document_convert", "document_recalculate", "document_render",
        "session_send_message", "plugin_market", "exit_plan_mode",
        "create_goal", "update_goal", "terminal_open", "terminal_send",
        "terminal_signal", "terminal_close", "team_task_create", "team_task_update",
        "enter_worktree", "exit_worktree", "send_message", "interrupt_agent",
        "ralph", "workflow", "subagent_oar", "cua_run_code"
    ]

    static func isAllowed(name: String, accessMode: AccessMode) -> Bool {
        switch accessMode {
        case .readOnly: return !mutatingTools.contains(name)
        case .workspaceWrite, .fullAccess: return true
        }
    }

    static func plugin(for name: String) -> PluginID? {
        if let plugin = pluginMap[name] { return plugin }
        for plugin in PluginID.allCases where plugin.tools.contains(name) {
            return plugin
        }
        return nil
    }

    private static let pluginMap: [String: PluginID] = [
        "glob": .workspace, "grep": .workspace, "read": .workspace, "read_image": .workspace,
        "write": .workspace, "edit": .workspace, "apply_patch": .workspace, "str_replace_editor": .workspace,
        "document_convert": .workspace, "document_recalculate": .workspace, "document_render": .workspace, "office_read": .workspace,
        "list_files": .workspace, "read_file": .workspace, "search_files": .workspace, "write_file": .workspace,
        "edit_file": .workspace,
        "bash": .terminal, "pwsh": .terminal, "job_list": .terminal, "job_output": .terminal,
        "job_kill": .terminal, "run_command": .terminal, "terminal_open": .terminal, "terminal_read": .terminal,
        "terminal_send": .terminal, "terminal_signal": .terminal, "terminal_list": .terminal, "terminal_close": .terminal,
        "user_terminal_list": .terminal, "user_terminal_read": .terminal,
        "web_fetch": .web, "web_search": .web, "fetch_url": .web,
        "show_in_browser": .browser, "browser_open": .browser, "browser_snapshot": .browser, "browser_click": .browser,
        "browser_type": .browser, "browser_press": .browser, "browser_scroll": .browser, "browser_screenshot": .browser,
        "browser_wait": .browser, "stagehand_act": .browser, "stagehand_extract": .browser, "stagehand_navigate": .browser,
        "stagehand_observe": .browser, "stagehand_screenshot": .browser, "stagehand_tabs": .browser,
        "worktree_list": .changes, "worktree_create": .changes, "worktree_remove": .changes, "enter_worktree": .changes,
        "exit_worktree": .changes,
        "todo_write": .todo, "schedule_list": .todo, "schedule_create": .todo, "schedule_delete": .todo,
        "schedule_edit": .todo, "schedule_view": .todo, "create_goal": .todo, "get_goal": .todo,
        "update_goal": .todo,
        "ask_user_question": .interaction, "exit_plan_mode": .interaction,
        "skill": .skills,
        "subagent": .subagents, "list_subagent_models": .subagents, "list_agents": .subagents, "team_tasks": .subagents,
        "team_task_create": .subagents, "team_task_get": .subagents, "team_task_list": .subagents, "team_task_update": .subagents,
        "send_message": .subagents, "wait_agent": .subagents, "interrupt_agent": .subagents, "subagent_oar": .subagents,
        "ralph": .subagents, "workflow": .subagents,
        "present": .deliverables,
        "plugin_manager": .pluginManager, "plugin_market": .pluginManager, "cordis_inspect": .pluginManager,
        "im_list": .im, "im_read": .im, "im_send": .im, "im_mark_read": .im,
        "im_create": .im, "im_delete": .im, "im_sync": .im, "im_history": .im,
        "im_members": .im, "im_read_file": .im, "im_read_image": .im, "im_reply": .im,
        "im_send_file": .im,
        "mcp_list": .mcp, "mcp_call": .mcp, "mcp_resources": .mcp, "mcp_read_resource": .mcp,
        "list_mcp_resource_templates": .mcp, "list_mcp_resources": .mcp, "read_mcp_resource": .mcp,
        "run_code": .ptc,
        "lsp_diagnostics": .lsp, "lsp_hover": .lsp, "lsp_definition": .lsp, "lsp_symbols": .lsp,
        "lsp_completion": .lsp, "lsp": .lsp,
        "list_session": .melonAPI, "list_workspace": .melonAPI, "workspace_dependencies": .melonAPI, "load_workspace_dependencies": .melonAPI,
        "session_send_message": .melonAPI, "session_event_read": .melonAPI, "session_event_search": .melonAPI, "session_event_trace": .melonAPI,
        "session_search": .melonAPI, "session_trace": .melonAPI, "list_host": .melonAPI, "change_host": .melonAPI,
        "cua_run_code": .computerUse, "subagent_fork": .subagents
    ]

    private static let manualSchemas: [[String: Any]] = [
        function(
            name: "glob",
            description: "Find files, not directories, whose paths match a glob pattern. Returns up to 100 paths in modification-time order.",
            properties: [
                "pattern": ["type": "string", "description": "Glob pattern to match file paths against, e.g. \"**/*.swift\" or \"src/**/*.ts\". A pattern without \"/\" matches the file name at any depth."],
                "path": ["type": "string", "description": "Directory to search in, relative to the project root. Defaults to the project root."]
            ],
            required: ["pattern"]
        ),
        function(
            name: "grep",
            description: "Search project file contents with a regular expression. Returns matching lines grouped by file, up to 250 matches.",
            properties: [
                "pattern": ["type": "string", "description": "Regular expression (ICU syntax) to search for."],
                "path": ["type": "string", "description": "File or directory to search, relative to the project root. Defaults to the project root."],
                "include": ["type": "string", "description": "A glob filter for which files to search, e.g. \"*.swift\" or \"*.{js,ts}\"."]
            ],
            required: ["pattern"]
        ),
        function(
            name: "read",
            description: "Read a UTF-8 text file inside the project and return line-numbered content. Read a file before editing it.",
            properties: [
                "file_path": ["type": "string", "description": "Path to the file, relative to the project root."],
                "offset": ["type": "number", "description": "1-based first line to return. Defaults to 1."],
                "limit": ["type": "number", "description": "Maximum number of lines to return, up to 2000. Defaults to 600."]
            ],
            required: ["file_path"]
        ),
        function(
            name: "read_image",
            description: "Read a PNG, JPEG, WebP or GIF file and return its metadata. This native app does not attach images to the text model, so the result includes the path and dimensions for the user preview.",
            properties: [
                "file_path": ["type": "string", "description": "Path to the image file, relative to the project root."]
            ],
            required: ["file_path"]
        ),
        function(
            name: "write",
            description: "Create or fully replace a UTF-8 text file. Parent folders are created automatically. Prefer edit for small changes to existing files.",
            properties: [
                "file_path": ["type": "string", "description": "Path to write, relative to the project root."],
                "content": ["type": "string", "description": "Full UTF-8 text content to write."]
            ],
            required: ["file_path", "content"]
        ),
        function(
            name: "edit",
            description: "Edit an existing UTF-8 text file by replacing literal text. old_string must match exactly; make it unique or set replace_all.",
            properties: [
                "file_path": ["type": "string", "description": "Path to edit, relative to the project root."],
                "old_string": ["type": "string", "description": "Literal text to replace."],
                "new_string": ["type": "string", "description": "Literal replacement text. Use an empty string to delete the match."],
                "replace_all": ["type": "boolean", "description": "Replace all matches. Defaults to false; when false, old_string must appear exactly once."]
            ],
            required: ["file_path", "old_string", "new_string"]
        ),
        function(
            name: "apply_patch",
            description: "Create, update, delete or move UTF-8 text files with one patch. Prefer it when a change spans several files or separated regions.",
            properties: [
                "input": ["type": "string", "description": "Patch text: start with *** Begin Patch and end with *** End Patch. Use *** Add File: path with + lines; *** Update File: path, optionally followed by *** Move to: path, with @@ or @@ context and space-prefixed context, + added or - removed lines; *** Delete File: path. Paths are relative to the project root."]
            ],
            required: ["input"]
        ),
        function(
            name: "str_replace_editor",
            description: "View, create, replace literal text or insert a line in a file. Paths are relative to the project root.",
            properties: [
                "command": ["type": "string", "description": "Operation to run.", "enum": ["view", "create", "str_replace", "insert"]],
                "path": ["type": "string", "description": "File or directory path, relative to the project root."],
                "file_text": ["type": "string", "description": "Content for create."],
                "insert_line": ["type": "integer", "description": "Insert new_str after this 1-based line."],
                "new_str": ["type": "string", "description": "Replacement or inserted text."],
                "old_str": ["type": "string", "description": "Literal text to replace for str_replace."],
                "view_range": ["type": "array", "items": ["type": "integer"], "description": "Optional [start, end] 1-based lines for view; end -1 means to end of file."]
            ],
            required: ["command", "path"]
        ),
        function(
            name: "bash",
            description: "Run a bash command with zsh in the project (or workdir). Fresh shell per call. Use run_in_background for long-running commands and collect them with job_output or stop them with job_kill. Output is truncated to its tail.",
            properties: [
                "description": ["type": "string", "description": "Clear, concise description of what this command does in 5–10 active words."],
                "command": ["type": "string", "description": "The command to execute."],
                "timeoutMs": ["type": "number", "description": "Timeout in milliseconds. Defaults to 60000; foreground commands are capped at 600000."],
                "workdir": ["type": "string", "description": "Working directory for this command, relative to the project root. Defaults to the project root."],
                "run_in_background": ["type": "boolean", "description": "Run in the background and return a job id immediately. Defaults to false."]
            ],
            required: ["command"]
        ),
        function(
            name: "job_list",
            description: "List background bash jobs with their ids, commands, statuses and exit codes.",
            properties: [:],
            required: []
        ),
        function(
            name: "job_output",
            description: "Read a background bash job's output since the previous read, or wait for it to finish.",
            properties: [
                "job_id": ["type": "string", "description": "Job id returned by bash run_in_background."],
                "wait": ["type": "boolean", "description": "Wait until the job finishes or timeout_ms expires. Defaults to false."],
                "timeout_ms": ["type": "number", "description": "Maximum wait in milliseconds. Defaults to 30000."]
            ],
            required: ["job_id"]
        ),
        function(
            name: "job_kill",
            description: "Request cancellation of a running background bash job.",
            properties: [
                "job_id": ["type": "string", "description": "Job id returned by bash run_in_background."],
                "reason": ["type": "string", "description": "Optional short reason."]
            ],
            required: ["job_id"]
        ),
        function(
            name: "web_fetch",
            description: "Fetch an HTTP(S) URL and return its content decoded to text. JavaScript is not executed; HTML is converted to plain text.",
            properties: [
                "url": ["type": "string", "description": "The HTTP(S) URL to fetch."]
            ],
            required: ["url"]
        ),
        function(
            name: "web_search",
            description: "Search the web for current information. Returns DuckDuckGo result titles, URLs and snippets for 1–10 queries; it does not synthesize an answer.",
            properties: [
                "queries": ["type": "array", "items": ["type": "string"], "description": "1–10 search queries; their results are merged in order."]
            ],
            required: ["queries"]
        ),
        function(
            name: "show_in_browser",
            description: "Open an HTTP(S) URL in Melon Harness's built-in browser panel. Does not return page contents; use web_fetch to read a page or browser_snapshot to inspect the rendered page.",
            properties: [
                "url": ["type": "string", "description": "The HTTP(S) URL to show."]
            ],
            required: ["url"]
        ),
        function(
            name: "browser_open",
            description: "Open an HTTP(S) URL in the built-in browser and wait for it to load (resource-aware quiet check). Use it before browser_snapshot; show_in_browser only reveals the browser panel for the user.",
            properties: [
                "url": ["type": "string", "description": "The HTTP(S) URL to open, e.g. localhost:3000 or example.com."],
                "timeout_ms": ["type": "number", "description": "Maximum load wait in milliseconds. Defaults to 15000; capped at 30000."]
            ],
            required: ["url"]
        ),
        function(
            name: "browser_snapshot",
            description: "Take a Stagehand-style snapshot of the built-in browser page: current URL and title, scroll position, visible interactive elements with refs from the top document, same-origin iframes and open shadow roots, and the visible page text. Call it after browser_open, browser_click, browser_type or browser_press to see the new state.",
            properties: [:],
            required: []
        ),
        function(
            name: "browser_click",
            description: "Click an element in the built-in browser page by a ref from browser_snapshot, a CSS selector, or viewport coordinates. Use browser_snapshot afterwards to verify the result.",
            properties: [
                "ref": ["type": "string", "description": "Element ref from browser_snapshot, e.g. \"e3\"."],
                "selector": ["type": "string", "description": "CSS selector of the element, used when ref is not given."],
                "x": ["type": "number", "description": "Viewport x coordinate, with y, when neither ref nor selector is given."],
                "y": ["type": "number", "description": "Viewport y coordinate, with x."]
            ],
            required: []
        ),
        function(
            name: "browser_type",
            description: "Type text into an input, textarea, select or contenteditable element in the built-in browser page, replacing its value and firing input/change events. Optionally submit the form.",
            properties: [
                "ref": ["type": "string", "description": "Element ref from browser_snapshot, e.g. \"e4\"."],
                "selector": ["type": "string", "description": "CSS selector of the field, used when ref is not given."],
                "text": ["type": "string", "description": "Text to enter into the field."],
                "submit": ["type": "boolean", "description": "Submit the field's form afterwards. Defaults to false."]
            ],
            required: ["text"]
        ),
        function(
            name: "browser_press",
            description: "Press a keyboard key in the built-in browser page, such as Enter, Tab, Escape, ArrowDown, Backspace or a single character. Enter in a form field submits its form when possible.",
            properties: [
                "key": ["type": "string", "description": "Key name or character to press."],
                "ref": ["type": "string", "description": "Optional element ref to focus before pressing."],
                "selector": ["type": "string", "description": "Optional CSS selector to focus before pressing."]
            ],
            required: ["key"]
        ),
        function(
            name: "browser_scroll",
            description: "Scroll the built-in browser page down or up by most of a viewport, to the top or bottom, or bring an element into view.",
            properties: [
                "direction": ["type": "string", "description": "down, up, top or bottom.", "enum": ["down", "up", "top", "bottom"]],
                "deltaY": ["type": "number", "description": "Exact vertical scroll delta in CSS pixels; overrides direction."],
                "ref": ["type": "string", "description": "Optional element ref to scroll into view."],
                "selector": ["type": "string", "description": "Optional CSS selector to scroll into view."]
            ],
            required: []
        ),
        function(
            name: "browser_screenshot",
            description: "Save a PNG screenshot of the built-in browser viewport to the app's browser folder and return its path and size.",
            properties: [:],
            required: []
        ),
        function(
            name: "browser_wait",
            description: "Wait for the built-in browser page to finish loading (no target or selector), for text to appear in the page body, or for a CSS selector to appear.",
            properties: [
                "target": ["type": "string", "description": "Text to wait for in the visible page body."],
                "selector": ["type": "string", "description": "CSS selector to wait for."],
                "timeout_ms": ["type": "number", "description": "Maximum wait in milliseconds. Defaults to 5000; capped at 30000."]
            ],
            required: []
        ),
        function(
            name: "todo_write",
            description: "Record and update a task list for this chat to plan multi-step work and show progress in the UI. Send the complete list each time; it replaces the previous list.",
            properties: [
                "todos": [
                    "type": "array",
                    "description": "The complete task list, replacing the previous list.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "content": ["type": "string", "description": "Short imperative description of the task."],
                            "status": ["type": "string", "description": "pending (not started), in_progress (now) or completed (done).", "enum": ["pending", "in_progress", "completed"]]
                        ],
                        "required": ["content", "status"]
                    ]
                ]
            ],
            required: ["todos"]
        ),
        function(
            name: "ask_user_question",
            description: "Ask the user a concise question when you need confirmation, a choice or missing information before proceeding. The user may skip; treat skipped answers as no answer.",
            properties: [
                "questions": [
                    "type": "array",
                    "description": "Questions to ask the user before continuing.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "id": ["type": "string", "description": "Stable id for this question; echoed in the answer."],
                            "question": ["type": "string", "description": "The specific question to ask the user."],
                            "header": ["type": "string", "description": "Optional short heading, such as \"Подтвердить\" or \"Выбор\"."],
                            "options": [
                                "type": "array",
                                "description": "Optional choices to show the user. Put a recommended option first and append \"(Рекомендуется)\" to its label.",
                                "items": [
                                    "type": "object",
                                    "properties": [
                                        "label": ["type": "string", "description": "Short user-facing option label."],
                                        "description": ["type": "string", "description": "One sentence explaining the tradeoff or impact."]
                                    ],
                                    "required": ["label"]
                                ]
                            ],
                            "multi_select": ["type": "boolean", "description": "Whether the user may select multiple options. Defaults to false."]
                        ],
                        "required": ["id", "question"]
                    ]
                ]
            ],
            required: ["questions"]
        ),
        function(
            name: "skill",
            description: "Load the full instructions for a skill from the session's skill catalog. Call it before acting on a task that names or clearly matches a skill.",
            properties: [
                "name": ["type": "string", "description": "The exact skill name from the available skills list."]
            ],
            required: ["name"]
        ),
        function(
            name: "plugin_manager",
            description: "List plugins or bundles in this profile, enable or disable plugins, apply or remove a bundle, or control core metadata. Changes affect every chat in this profile.",
            properties: [
                "action": ["type": "string", "description": "Management operation.", "enum": ["list_plugins", "list_bundles", "set_plugin", "set_bundle", "install_bundle", "remove_bundle", "list_version_exemptions", "set_version_exemption"]],
                "target": ["type": "string", "description": "Plugin id, bundle package name or installation spec, according to action."],
                "enabled": ["type": "boolean", "description": "Required for set operations; defaults to true for installation."],
                "runtimeVersion": ["type": "string", "description": "For set_version_exemption: exact app version accepted by the core."],
                "acceptRisk": ["type": "boolean", "description": "For set_version_exemption: true to accept compatibility risk."],
                "approvedBuilds": ["type": "array", "items": ["type": "string"], "description": "For install_bundle: build names explicitly approved by the user."],
                "offset": ["type": "number", "description": "Zero-based list offset. Defaults to 0."],
                "limit": ["type": "number", "description": "List page size, 1–100. Defaults to 25."]
            ],
            required: ["action"]
        ),
        function(
            name: "present",
            description: "Declare existing files as final deliverables for the user. Call once the files are final; the user sees file pills in the chat and can reveal them in Finder. Files must be inside the working folder, or anywhere in Full Access mode.",
            properties: [
                "files": [
                    "type": "array",
                    "description": "Usually the 1–2 most important deliverables; at most 4.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "path": ["type": "string", "description": "Path of an existing regular file, relative to the working folder (or absolute in Full Access mode)."],
                            "description": ["type": "string", "description": "Brief description for the user."]
                        ],
                        "required": ["path"]
                    ]
                ]
            ],
            required: ["files"]
        ),
        function(
            name: "subagent",
            description: "Delegate self-contained tasks to subagents with their own context and project tools. Either pass description+prompt for one task, or tasks (1–4 objects with description and prompt) to run up to four subagents in parallel; each has its own chat in the right sidebar and a chip next to the chat title. Returns the final answer(s).",
            properties: [
                "description": ["type": "string", "description": "A short (3–5 word) description of the delegated task, in the user's language."],
                "name": ["type": "string", "description": "Optional short name for the subagent."],
                "prompt": ["type": "string", "description": "The complete, self-contained task. Include all context the subagent needs."],
                "tasks": [
                    "type": "array",
                    "description": "Parallel mode: 1–4 tasks, each {description, prompt, name?}. Do not combine with description/prompt.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "description": ["type": "string", "description": "Short description of the delegated task."],
                            "prompt": ["type": "string", "description": "The complete, self-contained task."],
                            "name": ["type": "string", "description": "Optional short name."]
                        ],
                        "required": ["description", "prompt"]
                    ]
                ]
            ],
            required: []
        ),
        function(
            name: "list_subagent_models",
            description: "List the model ids available in the current Melon API catalog for inspecting model choices. Subagents use the current default model.",
            properties: [:],
            required: []
        ),
        function(
            name: "list_session",
            description: "List local Melon Harness chats with their ids, titles, project and update times. Active chats are listed by default; pass archived: true for the archive.",
            properties: [
                "workspace_id": ["type": "string", "description": "Project id to filter chats by."],
                "archived": ["type": "boolean", "description": "true lists archived chats; false lists active chats only; omit to list active chats."],
                "limit": ["type": "integer", "description": "Maximum entries, 1–100. Defaults to 20."],
                "offset": ["type": "integer", "description": "Entries to skip. Defaults to 0."]
            ],
            required: []
        ),
        function(
            name: "list_workspace",
            description: "List projects opened in Melon Harness with their ids, titles, paths and times.",
            properties: [
                "limit": ["type": "integer", "description": "Maximum entries, 1–100. Defaults to 20."],
                "offset": ["type": "integer", "description": "Entries to skip. Defaults to 0."]
            ],
            required: []
        ),
        function(
            name: "list_agents",
            description: "Inspect the agent tree of this chat: the main agent, its subagent runs and background bash jobs from this session.",
            properties: [:],
            required: []
        ),
        function(
            name: "im_list",
            description: "List IM chats from the local Melon Harness IM bridge (im.json in the app data folder) with ids, titles, unread counts and last message previews. This is a local file bridge, not a connection to an external IM service.",
            properties: [:],
            required: []
        ),
        function(
            name: "im_read",
            description: "Read messages of an IM chat from the local IM bridge. Returns the latest messages with senders and times; use im_mark_read to clear the unread counter.",
            properties: [
                "chat_id": ["type": "string", "description": "Chat id or title from im_list."],
                "limit": ["type": "number", "description": "How many latest messages to read, 1–200. Defaults to 50."]
            ],
            required: ["chat_id"]
        ),
        function(
            name: "im_send",
            description: "Send a message to an IM chat: appends it to the outgoing messages in the local IM bridge file (im.json) and updates the chat's timestamp.",
            properties: [
                "chat_id": ["type": "string", "description": "Chat id or title from im_list."],
                "text": ["type": "string", "description": "Message text to send."]
            ],
            required: ["chat_id", "text"]
        ),
        function(
            name: "im_mark_read",
            description: "Mark an IM chat as read in the local IM bridge: clears its unread counter and unread flags on its messages.",
            properties: [
                "chat_id": ["type": "string", "description": "Chat id or title from im_list."]
            ],
            required: ["chat_id"]
        ),
        function(
            name: "im_create",
            description: "Create a new IM chat in the local IM bridge file (im.json) with an empty message list and return its id.",
            properties: [
                "title": ["type": "string", "description": "Chat title."]
            ],
            required: ["title"]
        ),
        function(
            name: "im_delete",
            description: "Delete an IM chat from the local IM bridge file (im.json).",
            properties: [
                "chat_id": ["type": "string", "description": "Chat id or title from im_list."]
            ],
            required: ["chat_id"]
        ),
        function(
            name: "office_read",
            description: "Read the text of an Office Open XML document (.docx, .xlsx, .pptx) inside the project: Word paragraphs, Excel sheets with shared strings and cell values, PowerPoint slides. Returns plain text only; embedded files and images are not extracted.",
            properties: [
                "file_path": ["type": "string", "description": "Path to the .docx, .xlsx or .pptx file, relative to the project root."]
            ],
            required: ["file_path"]
        ),
        function(
            name: "pwsh",
            description: "Run a PowerShell command with pwsh in the project (or workdir). Requires pwsh installed on this Mac; returns a clear error if it is not found. Fresh process per call; output is truncated to its tail.",
            properties: [
                "description": ["type": "string", "description": "Clear, concise description of what this command does in 5–10 active words."],
                "command": ["type": "string", "description": "The PowerShell command to execute."],
                "timeoutMs": ["type": "number", "description": "Timeout in milliseconds. Defaults to 60000; capped at 600000."],
                "workdir": ["type": "string", "description": "Working directory for this command, relative to the project root. Defaults to the project root."]
            ],
            required: ["command"]
        ),
        function(
            name: "run_code",
            description: "Programmatic tool calling (PTC): run a JavaScript snippet in JavaScriptCore on this Mac. Use console.log(...) for output; the last expression or top-level return value is returned. Call other app tools with callTool(name, args), which returns {content, isError} and accepts a JSON object or string. Up to 25 tool calls per run; nested run_code is not allowed. No file system or network access except through callTool.",
            properties: [
                "code": ["type": "string", "description": "JavaScript to execute. Example: const r = callTool('read', {file_path: 'a.txt'}); console.log(r.content);"],
                "description": ["type": "string", "description": "Optional short description for the activity row."]
            ],
            required: ["code"]
        ),
        function(
            name: "mcp_list",
            description: "List MCP servers configured in mcp.json (app data folder) and, for each enabled stdio server, its MCP tools with descriptions and argument names. Starts the server briefly to query tools/list.",
            properties: [
                "server": ["type": "string", "description": "Optional server id to inspect only that server."],
                "timeout_ms": ["type": "number", "description": "Per-server timeout in milliseconds, 1000–30000. Defaults to 10000."]
            ],
            required: []
        ),
        function(
            name: "mcp_call",
            description: "Call a tool on a stdio MCP server from mcp.json. Arguments must be a JSON object matching the tool's inputSchema (see mcp_list). Returns the tool's text content; a tool-level error is reported as an error result.",
            properties: [
                "server": ["type": "string", "description": "Server id or name from mcp.json."],
                "tool": ["type": "string", "description": "MCP tool name from mcp_list."],
                "arguments": ["type": "object", "description": "Arguments object for the MCP tool (see mcp_list). Defaults to {}."],
                "timeout_ms": ["type": "number", "description": "Timeout in milliseconds, 1000–30000. Defaults to 15000."]
            ],
            required: ["server", "tool"]
        ),
        function(
            name: "mcp_resources",
            description: "List MCP resources exposed by a stdio server from mcp.json (resources/list): URIs, names, MIME types and descriptions. Read one with mcp_read_resource.",
            properties: [
                "server": ["type": "string", "description": "Server id or name from mcp.json."],
                "timeout_ms": ["type": "number", "description": "Timeout in milliseconds, 1000–30000. Defaults to 10000."]
            ],
            required: ["server"]
        ),
        function(
            name: "mcp_read_resource",
            description: "Read one MCP resource by URI from a stdio server in mcp.json (resources/read). Returns text content; base64 blobs are decoded when they are text or JSON, otherwise their size is reported.",
            properties: [
                "server": ["type": "string", "description": "Server id or name from mcp.json."],
                "uri": ["type": "string", "description": "Resource URI from mcp_resources."],
                "timeout_ms": ["type": "number", "description": "Timeout in milliseconds, 1000–30000. Defaults to 15000."]
            ],
            required: ["server", "uri"]
        ),
        function(
            name: "team_tasks",
            description: "Shared task board across chats and subagents (team_tasks.json in the app data folder). Actions: list (optional status filter), create (title, description?, owner?), update (id, title?/description?/owner?/status?), claim (id, owner). Statuses: pending, in_progress, completed.",
            properties: [
                "action": ["type": "string", "description": "Operation to run.", "enum": ["list", "create", "update", "claim"]],
                "id": ["type": "string", "description": "Task id for update or claim."],
                "title": ["type": "string", "description": "Task title for create/update."],
                "description": ["type": "string", "description": "Optional task details for create/update."],
                "owner": ["type": "string", "description": "Owner for create/update/claim; pass an empty string in update to clear it."],
                "status": ["type": "string", "description": "Status for list filter or update.", "enum": ["pending", "in_progress", "completed"]],
                "limit": ["type": "integer", "description": "Maximum tasks for list, 1–200. Defaults to 50."]
            ],
            required: ["action"]
        ),
        function(
            name: "schedule_list",
            description: "List interval schedules from schedules.json: id, title, every_minutes, project or default workspace, enabled state, last_run_at and next_run_at. Schedules fire a new chat with their prompt while Melon Harness is open and the agent is idle.",
            properties: [:],
            required: []
        ),
        function(
            name: "schedule_create",
            description: "Create an interval schedule: every every_minutes a new chat in the given project (or the default workspace) sends prompt while Melon Harness is open and no agent is running. Returns the schedule id; manage it with schedule_list and schedule_delete.",
            properties: [
                "title": ["type": "string", "description": "Short schedule title."],
                "prompt": ["type": "string", "description": "Prompt to send on every fire."],
                "every_minutes": ["type": "integer", "description": "Interval in minutes, 1–10080."],
                "project_id": ["type": "string", "description": "Optional project id from list_workspace; \"default\"/\"workspace\" means the default workspace. Omit to use the current chat's workspace."]
            ],
            required: ["title", "prompt", "every_minutes"]
        ),
        function(
            name: "schedule_delete",
            description: "Delete a schedule from schedules.json by id. The chat a schedule already started is kept.",
            properties: [
                "id": ["type": "string", "description": "Schedule id from schedule_list."]
            ],
            required: ["id"]
        ),
        function(
            name: "im_sync",
            description: "Pull new incoming messages from the configured real IM transport into the local im.json bridge. v1 supports Telegram Bot API (im_transport.json with type=telegram and token); updates are deduplicated by update_id and message id. Does not print the token.",
            properties: [
                "limit": ["type": "integer", "description": "Maximum updates to request, 1–100. Defaults to 50."]
            ],
            required: []
        ),
        function(
            name: "worktree_list",
            description: "List git worktrees of a project (git worktree list --porcelain): paths and checked-out branches.",
            properties: [
                "project_id": ["type": "string", "description": "Project id from list_workspace; defaults to the current workspace."]
            ],
            required: []
        ),
        function(
            name: "worktree_create",
            description: "Create a git worktree outside the repository under the app data folder (worktrees/<project>/<name>) on a new branch, for an isolated task. Requires a git project; fails with a clear git error when the branch or base is invalid.",
            properties: [
                "name": ["type": "string", "description": "Worktree name: letters, digits, dot, dash or underscore."],
                "branch": ["type": "string", "description": "New branch name; defaults to melon/<name>."],
                "base": ["type": "string", "description": "Optional commit/branch to start from; defaults to HEAD."],
                "project_id": ["type": "string", "description": "Project id from list_workspace; defaults to the current workspace."]
            ],
            required: ["name"]
        ),
        function(
            name: "worktree_remove",
            description: "Remove a worktree created by worktree_create (git worktree remove). Refuses cleanly when the worktree has uncommitted changes.",
            properties: [
                "name": ["type": "string", "description": "Worktree name from worktree_list."],
                "project_id": ["type": "string", "description": "Project id from list_workspace; defaults to the current workspace."]
            ],
            required: ["name"]
        ),
        function(
            name: "workspace_dependencies",
            description: "Manage extra folders that belong to a project workspace (Project.dependencies in harness.json). Without add/remove lists them; add registers an existing folder; remove deletes one. Dependencies are shown in list_workspace and in the system prompt. The default workspace has no dependencies (its folder is already the whole workspace).",
            properties: [
                "project_id": ["type": "string", "description": "Project id from list_workspace; defaults to the current chat's workspace (workspace dependencies belong to projects)."],
                "add": ["type": "string", "description": "Existing folder path to add as a workspace dependency."],
                "remove": ["type": "string", "description": "Folder path to remove from workspace dependencies."]
            ],
            required: []
        ),
        function(
            name: "lsp_diagnostics",
            description: "Ask a configured LSP server (lsp.json in the app data folder) for diagnostics of a project file: starts the server over stdio, initializes, opens the document and waits for textDocument/publishDiagnostics. Returns errors and warnings with line:column. The server is stopped afterwards.",
            properties: [
                "file_path": ["type": "string", "description": "Path to the file, relative to the project root."],
                "server": ["type": "string", "description": "Optional LSP server id from lsp.json; defaults to the server that lists the file extension."],
                "timeout_ms": ["type": "number", "description": "Timeout in milliseconds, 500–30000. Defaults to 10000."]
            ],
            required: ["file_path"]
        ),
        function(
            name: "lsp_hover",
            description: "Ask a configured LSP server (lsp.json) for hover information at a 1-based line and character of a project file. Returns the hover text; the server is stopped afterwards.",
            properties: [
                "file_path": ["type": "string", "description": "Path to the file, relative to the project root."],
                "line": ["type": "integer", "description": "1-based line number."],
                "character": ["type": "integer", "description": "1-based character (column) number."],
                "server": ["type": "string", "description": "Optional LSP server id from lsp.json."],
                "timeout_ms": ["type": "number", "description": "Timeout in milliseconds, 500–30000. Defaults to 10000."]
            ],
            required: ["file_path", "line", "character"]
        ),
        function(
            name: "lsp_definition",
            description: "Ask a configured LSP server (lsp.json) for the definition of the symbol at a 1-based line and character of a project file (textDocument/definition). Returns target file and line:column; the server is stopped afterwards.",
            properties: [
                "file_path": ["type": "string", "description": "Path to the file, relative to the project root."],
                "line": ["type": "integer", "description": "1-based line number."],
                "character": ["type": "integer", "description": "1-based character (column) number."],
                "server": ["type": "string", "description": "Optional LSP server id from lsp.json."],
                "timeout_ms": ["type": "number", "description": "Timeout in milliseconds, 500–30000. Defaults to 10000."]
            ],
            required: ["file_path", "line", "character"]
        ),
        function(
            name: "lsp_symbols",
            description: "Ask a configured LSP server (lsp.json) for the document symbols of a project file (textDocument/documentSymbol). Returns symbol names with kind and line:column; the server is stopped afterwards.",
            properties: [
                "file_path": ["type": "string", "description": "Path to the file, relative to the project root."],
                "server": ["type": "string", "description": "Optional LSP server id from lsp.json."],
                "timeout_ms": ["type": "number", "description": "Timeout in milliseconds, 500–30000. Defaults to 10000."]
            ],
            required: ["file_path"]
        ),
        function(
            name: "lsp_completion",
            description: "Ask a configured LSP server (lsp.json) for completion suggestions at a 1-based line and character of a project file (textDocument/completion). Returns labeled items with kind and detail; the server is stopped afterwards.",
            properties: [
                "file_path": ["type": "string", "description": "Path to the file, relative to the project root."],
                "line": ["type": "integer", "description": "1-based line number."],
                "character": ["type": "integer", "description": "1-based character (column) number."],
                "server": ["type": "string", "description": "Optional LSP server id from lsp.json."],
                "timeout_ms": ["type": "number", "description": "Timeout in milliseconds, 500–30000. Defaults to 10000."]
            ],
            required: ["file_path", "line", "character"]
        )
    ]

    static let schemas: [[String: Any]] = {
        let allowed = Set(canonicalNames)
        return (manualSchemas + DSHToolSchemas.schemas + DSHExtraSchemas.schemas).filter { item in
            guard let fn = item["function"] as? [String: Any],
                  let name = fn["name"] as? String else { return false }
            return allowed.contains(name)
        }
    }()

    private static func function(
        name: String,
        description: String,
        properties: [String: Any],
        required: [String]
    ) -> [String: Any] {
        [
            "type": "function",
            "function": [
                "name": name,
                "description": description,
                "parameters": [
                    "type": "object",
                    "properties": properties,
                    "required": required
                ]
            ]
        ]
    }

    static func icon(for name: String) -> String {
        switch name {
        case "glob", "list_files": return "folder"
        case "grep", "search_files": return "magnifyingglass"
        case "read", "read_file", "read_image": return "doc.text"
        case "office_read": return "doc.richtext"
        case "write", "write_file": return "square.and.pencil"
        case "edit", "edit_file": return "pencil"
        case "apply_patch", "str_replace_editor": return "pencil.and.outline"
        case "bash", "pwsh", "run_command", "job_list", "job_output", "job_kill": return "terminal"
        case "run_code": return "curlybraces"
        case "mcp_list": return "network"
        case "mcp_call": return "arrow.up.right.square"
        case "mcp_resources": return "tray.full"
        case "mcp_read_resource": return "doc.text.magnifyingglass"
        case "team_tasks": return "person.3"
        case "schedule_list": return "calendar"
        case "schedule_create": return "calendar.badge.plus"
        case "schedule_delete": return "calendar.badge.minus"
        case "im_sync": return "arrow.triangle.2.circlepath"
        case "worktree_list": return "list.bullet.rectangle"
        case "worktree_create": return "plus.square.on.square"
        case "worktree_remove": return "minus.square"
        case "workspace_dependencies": return "folder.badge.gearshape"
        case "lsp_diagnostics": return "exclamationmark.bubble"
        case "lsp_hover": return "text.bubble"
        case "lsp_definition": return "arrow.turn.down.right"
        case "lsp_symbols": return "list.bullet.indent"
        case "lsp_completion": return "text.badge.plus"
        case "web_fetch", "fetch_url", "web_search": return "globe"
        case "show_in_browser": return "safari"
        case "browser_open": return "arrow.up.right.square"
        case "browser_snapshot": return "eye"
        case "browser_click": return "hand.tap"
        case "browser_type", "browser_press": return "keyboard"
        case "browser_scroll": return "arrow.up.arrow.down"
        case "browser_screenshot": return "camera"
        case "browser_wait": return "hourglass"
        case "im_list", "im_read": return "bubble.left.and.bubble.right"
        case "im_send": return "paperplane"
        case "im_mark_read": return "envelope.open"
        case "im_create": return "plus.bubble"
        case "im_delete": return "trash"
        case "todo_write": return "checklist"
        case "ask_user_question": return "questionmark.bubble"
        case "skill": return "book.closed"
        case "plugin_manager": return "puzzlepiece.extension"
        case "present": return "shippingbox"
        case "subagent", "list_subagent_models", "list_agents": return "person.2"
        case "list_session", "list_workspace": return "rectangle.stack"
        default: return "wrench.and.screwdriver"
        }
    }

    static func describe(name: String, argumentsJSON: String) -> String {
        let args = parseArguments(argumentsJSON)
        switch name {
        case "glob":
            return "Поиск файлов · " + (args["pattern"] as? String ?? "")
        case "grep", "search_files":
            return "Поиск по коду · " + Formatting.truncated(args["pattern"] as? String ?? "", limit: 34)
        case "read", "read_file", "read_image":
            return "Чтение · " + (args["file_path"] as? String ?? args["path"] as? String ?? "файл")
        case "office_read":
            return "Документ · " + (args["file_path"] as? String ?? "файл")
        case "write", "write_file":
            return "Запись · " + (args["file_path"] as? String ?? args["path"] as? String ?? "файл")
        case "edit", "edit_file":
            return "Правка · " + (args["file_path"] as? String ?? args["path"] as? String ?? "файл")
        case "apply_patch":
            return "Patch · " + patchSummary(args["input"] as? String ?? "")
        case "str_replace_editor":
            let command = args["command"] as? String ?? "view"
            return "Редактор · \(command) · " + Formatting.truncated(args["path"] as? String ?? "файл", limit: 34)
        case "bash", "run_command":
            if let description = args["description"] as? String, !description.isEmpty {
                return "Bash · " + Formatting.truncated(description, limit: 48)
            }
            let command = args["command"] as? String ?? ""
            return "Bash · " + Formatting.truncated(Formatting.cleanOneLine(command), limit: 48)
        case "pwsh":
            if let description = args["description"] as? String, !description.isEmpty {
                return "PowerShell · " + Formatting.truncated(description, limit: 48)
            }
            let command = args["command"] as? String ?? ""
            return "PowerShell · " + Formatting.truncated(Formatting.cleanOneLine(command), limit: 48)
        case "run_code":
            if let description = args["description"] as? String, !description.isEmpty {
                return "PTC · " + Formatting.truncated(description, limit: 44)
            }
            let lines = (args["code"] as? String ?? "").split(separator: "\n")
            let firstLine = lines.first.map(String.init) ?? ""
            return "PTC · " + Formatting.truncated(Formatting.cleanOneLine(firstLine), limit: 44)
        case "job_list":
            return "Фоновые задачи"
        case "job_output", "job_kill":
            return (name == "job_kill" ? "Остановка задачи · " : "Вывод задачи · ") + (args["job_id"] as? String ?? "")
        case "web_fetch", "fetch_url":
            return "Веб-запрос · " + urlSummary(args["url"] as? String ?? "")
        case "web_search":
            let queries = args["queries"] as? [String] ?? []
            return "Поиск в интернете · " + Formatting.truncated(queries.first ?? "запрос", limit: 40)
        case "show_in_browser":
            return "Браузер · " + urlSummary(args["url"] as? String ?? "")
        case "browser_open":
            return "Открыть в браузере · " + urlSummary(args["url"] as? String ?? "")
        case "browser_snapshot":
            return "Снимок страницы"
        case "browser_click":
            if let ref = args["ref"] as? String, !ref.isEmpty { return "Клик · " + ref }
            if let selector = args["selector"] as? String, !selector.isEmpty { return "Клик · " + Formatting.truncated(selector, limit: 36) }
            if let x = args["x"] as? NSNumber, let y = args["y"] as? NSNumber {
                return "Клик · \(x.intValue), \(y.intValue)"
            }
            return "Клик по странице"
        case "browser_type":
            let field = args["ref"] as? String ?? args["selector"] as? String ?? "поле"
            return "Ввод · " + Formatting.truncated(field, limit: 30)
        case "browser_press":
            return "Клавиша · " + Formatting.truncated(args["key"] as? String ?? "", limit: 32)
        case "browser_scroll":
            return "Прокрутка · " + (args["direction"] as? String ?? "вниз")
        case "browser_screenshot":
            return "Скриншот браузера"
        case "browser_wait":
            if let target = args["target"] as? String, !target.isEmpty {
                return "Ожидание · " + Formatting.truncated(target, limit: 32)
            }
            if let selector = args["selector"] as? String, !selector.isEmpty {
                return "Ожидание · " + Formatting.truncated(selector, limit: 32)
            }
            return "Ожидание загрузки"
        case "im_list":
            return "IM-чаты"
        case "im_read":
            return "IM · чтение · " + Formatting.truncated(args["chat_id"] as? String ?? "", limit: 32)
        case "im_send":
            return "IM · отправка · " + Formatting.truncated(args["chat_id"] as? String ?? "", limit: 32)
        case "im_mark_read":
            return "IM · прочитано · " + Formatting.truncated(args["chat_id"] as? String ?? "", limit: 32)
        case "im_create":
            return "IM · новый чат · " + Formatting.truncated(args["title"] as? String ?? "", limit: 32)
        case "im_delete":
            return "IM · удалить чат · " + Formatting.truncated(args["chat_id"] as? String ?? "", limit: 32)
        case "mcp_list":
            if let server = args["server"] as? String, !server.isEmpty {
                return "MCP · " + Formatting.truncated(server, limit: 32)
            }
            return "MCP-серверы"
        case "mcp_call":
            return "MCP · " + Formatting.truncated((args["server"] as? String ?? "?") + " / " + (args["tool"] as? String ?? "?"), limit: 44)
        case "mcp_resources":
            return "MCP-ресурсы · " + Formatting.truncated(args["server"] as? String ?? "", limit: 32)
        case "mcp_read_resource":
            return "MCP-ресурс · " + Formatting.truncated(args["uri"] as? String ?? "", limit: 40)
        case "team_tasks":
            return "Team tasks · " + (args["action"] as? String ?? "")
        case "schedule_list":
            return "Расписания"
        case "schedule_create":
            return "Новое расписание · " + Formatting.truncated(args["title"] as? String ?? "", limit: 36)
        case "schedule_delete":
            return "Удалить расписание · " + Formatting.truncated(args["id"] as? String ?? "", limit: 24)
        case "im_sync":
            return "IM-синхронизация Telegram"
        case "worktree_list":
            return "Worktrees"
        case "worktree_create":
            return "Новый worktree · " + Formatting.truncated(args["name"] as? String ?? "", limit: 32)
        case "worktree_remove":
            return "Удалить worktree · " + Formatting.truncated(args["name"] as? String ?? "", limit: 32)
        case "workspace_dependencies":
            if let add = args["add"] as? String, !add.isEmpty { return "Зависимость + " + Formatting.truncated(add, limit: 34) }
            if let remove = args["remove"] as? String, !remove.isEmpty { return "Зависимость − " + Formatting.truncated(remove, limit: 34) }
            return "Зависимости рабочей области"
        case "lsp_diagnostics":
            return "LSP-диагностика · " + (args["file_path"] as? String ?? "файл")
        case "lsp_hover":
            return "LSP hover · " + (args["file_path"] as? String ?? "файл")
        case "lsp_definition":
            return "LSP definition · " + (args["file_path"] as? String ?? "файл")
        case "lsp_symbols":
            return "LSP-символы · " + (args["file_path"] as? String ?? "файл")
        case "lsp_completion":
            return "LSP автодополнение · " + (args["file_path"] as? String ?? "файл")
        case "todo_write":
            let todos = args["todos"] as? [[String: Any]] ?? []
            let done = todos.filter { ($0["status"] as? String) == "completed" }.count
            return "Задачи · \(done)/\(todos.count) выполнено"
        case "ask_user_question":
            let questions = args["questions"] as? [[String: Any]] ?? []
            return "Вопрос пользователю · " + Formatting.truncated(questions.first?["question"] as? String ?? "", limit: 40)
        case "skill":
            return "Навык · " + (args["name"] as? String ?? "")
        case "plugin_manager":
            return "Плагины · " + (args["action"] as? String ?? "")
        case "present":
            let files = args["files"] as? [[String: Any]] ?? []
            return "Результаты · " + (files.first?["path"] as? String ?? "файлы")
        case "subagent":
            return "Субагент · " + Formatting.truncated(args["description"] as? String ?? "", limit: 42)
        case "list_subagent_models":
            return "Модели субагентов"
        case "list_session":
            return "Локальные чаты"
        case "list_workspace":
            return "Проекты"
        case "list_agents":
            return "Агенты"
        case "list_files":
            return "Просмотр файлов · " + (args["path"] as? String ?? ".")
        default:
            return name
        }
    }

    private static func urlSummary(_ raw: String) -> String {
        if let url = URL(string: raw), let host = url.host {
            return host + (url.path == "/" || url.path.isEmpty ? "" : url.path)
        }
        return raw
    }

    private static func patchSummary(_ input: String) -> String {
        let lines = input.split(separator: "\n", omittingEmptySubsequences: true)
        let fileLine = lines.first { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.hasPrefix("*** Add File:") || text.hasPrefix("*** Update File:") || text.hasPrefix("*** Delete File:")
        }
        guard let fileLine else { return "изменения" }
        let parts = fileLine.components(separatedBy: ":")
        return Formatting.truncated(parts.dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces), limit: 48)
    }

    static func parseArguments(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }
}
