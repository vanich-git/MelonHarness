#!/usr/bin/env python3
"""Generate Swift tool schemas from DeepSeek Harness docs/tool-catalog.md.

Only tools that are not already defined manually in
MelonHarnessV2/Services/ToolSchemas.swift are emitted into
MelonHarnessV2/Services/DSHToolSchemas.swift.

Usage:
  python3 Scripts/gen_dsh_tool_schemas.py [TAG]
  python3 Scripts/gen_dsh_tool_schemas.py --catalog-file /tmp/dsh-tool-catalog.md
"""
from __future__ import annotations

import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "deepseek-ai/deepseek-harness"
DEFAULT_TAG = "dsh-v0.3.0-rc.5"


def swift_string(value: str) -> str:
    out = ['"']
    for ch in value:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        elif ord(ch) < 32:
            out.append("\\u{%X}" % ord(ch))
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def swift_literal(value, indent: int = 0) -> str:
    pad = " " * indent
    inner_pad = " " * (indent + 4)
    if isinstance(value, dict):
        if not value:
            return "[:]"
        lines = ["["]
        for key, item in value.items():
            lines.append(f"{inner_pad}{swift_string(str(key))}: {swift_literal(item, indent + 4)},")
        lines.append(f"{pad}]")
        return "\n".join(lines)
    if isinstance(value, list):
        if not value:
            return "[]"
        lines = ["["]
        for item in value:
            lines.append(f"{inner_pad}{swift_literal(item, indent + 4)},")
        lines.append(f"{pad}]")
        return "\n".join(lines)
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if value is None:
        return "NSNull()"
    return swift_string(str(value))


def parse_catalog(text: str) -> dict[str, tuple[str, dict]]:
    pattern = re.compile(r"^### `([^`]+)`\n\n(.*?)\n\n```json\n(.*?)\n```", re.S | re.M)
    sections: dict[str, tuple[str, dict]] = {}
    for match in pattern.finditer(text):
        name = match.group(1)
        description = " ".join(match.group(2).split())
        try:
            schema = json.loads(match.group(3))
        except json.JSONDecodeError:
            continue
        sections.setdefault(name, (description, schema))
    return sections


def manual_schema_names() -> set[str]:
    source = (ROOT / "MelonHarnessV2" / "Services" / "ToolSchemas.swift").read_text(encoding="utf-8")
    return set(re.findall(r'function\(\s*name: "([a-z0-9_]+)"', source))


def fetch_catalog(tag: str) -> str:
    url = f"https://raw.githubusercontent.com/{REPO}/{tag}/docs/tool-catalog.md"
    request = urllib.request.Request(url, headers={"User-Agent": "MelonHarness-DSH-SchemaGen"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return response.read().decode("utf-8")


def generate(tag: str, catalog_text: str) -> str:
    sections = parse_catalog(catalog_text)
    manual = manual_schema_names()
    lines = [
        "import Foundation",
        "",
        f"/// Generated from DeepSeek Harness `{tag}` docs/tool-catalog.md.",
        "/// Do not edit by hand; regenerate with:",
        f"///   python3 Scripts/gen_dsh_tool_schemas.py {tag}",
        "enum DSHToolSchemas {",
        f'    static let reference = "{tag}"',
        "",
        "    static let schemas: [[String: Any]] = [",
    ]
    for name, (description, schema) in sections.items():
        if name in manual:
            continue
        properties = schema.get("properties") or {}
        required = schema.get("required") or []
        lines.append("        function(")
        lines.append(f"            name: {swift_string(name)},")
        lines.append(f"            description: {swift_string(description)},")
        lines.append(f"            properties: {swift_literal(properties, 12)},")
        lines.append(f"            required: {swift_literal(required, 12)}")
        lines.append("        ),")
    lines.append("    ]")
    lines.append("")
    lines.append("    private static func function(")
    lines.append("        name: String,")
    lines.append("        description: String,")
    lines.append("        properties: [String: Any],")
    lines.append("        required: [String]")
    lines.append("    ) -> [String: Any] {")
    lines.append("        [")
    lines.append('            "type": "function",')
    lines.append('            "function": [')
    lines.append('                "name": name,')
    lines.append('                "description": description,')
    lines.append('                "parameters": [')
    lines.append('                    "type": "object",')
    lines.append('                    "properties": properties,')
    lines.append('                    "required": required')
    lines.append("                ]")
    lines.append("            ]")
    lines.append("        ]")
    lines.append("    }")
    lines.append("}")
    return "\n".join(lines) + "\n"


def main() -> int:
    args = sys.argv[1:]
    tag = DEFAULT_TAG
    catalog_file = None
    i = 0
    while i < len(args):
        if args[i] == "--catalog-file" and i + 1 < len(args):
            catalog_file = args[i + 1]
            i += 2
        else:
            tag = args[i]
            i += 1
    catalog = Path(catalog_file).read_text(encoding="utf-8") if catalog_file else fetch_catalog(tag)
    output = generate(tag, catalog)
    destination = ROOT / "MelonHarnessV2" / "Services" / "DSHToolSchemas.swift"
    destination.write_text(output, encoding="utf-8")
    print(f"wrote {destination} ({len(output)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
