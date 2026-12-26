import Foundation

/// Additional DSH 0.3.0 dynamic tools outside `docs/tool-catalog.md`
/// (standard runtimes expose these alongside the 86 catalog tools).
enum DSHExtraSchemas {
    static let schemas: [[String: Any]] = [
        function(
            name: "cua_run_code",
            description: "Run a JavaScript program to observe and operate the local macOS desktop. The global `cua` object provides apps(), windows(), screenshot(windowId, path), click(x, y, button), type(text), key(name), activate(pid), launch(app), scroll(dy, dx), move(x, y), permissions() and console.log. Requires macOS Accessibility and Screen Recording permissions for input and screenshots.",
            properties: [
                "code": ["type": "string", "description": "JavaScript to execute; end with a return value or expression to return."],
                "description": ["type": "string", "description": "Optional short description for the activity row."],
                "timeoutMs": ["type": "number", "description": "Timeout in milliseconds, 100–60000. Defaults to 15000."]
            ],
            required: ["code"]
        ),
        function(
            name: "subagent_fork",
            description: "Delegate a task to a child agent that works in its own context; the fork gets a fresh child session and returns its result. Same arguments as subagent.",
            properties: [
                "description": ["type": "string", "description": "Short description of the delegated task."],
                "prompt": ["type": "string", "description": "Self-contained task for the child agent."],
                "name": ["type": "string", "description": "Optional short name for the child."],
                "model": ["type": "string", "description": "Optional model id override."]
            ],
            required: ["description", "prompt"]
        )
    ]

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
}
