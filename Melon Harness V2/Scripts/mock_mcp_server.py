#!/usr/bin/env python3
"""Minimal stdio MCP server for manual checks and local experiments.

Speaks newline-delimited JSON-RPC 2.0 on stdin/stdout:
  initialize, notifications/initialized,
  tools/list, tools/call (echo, add, fail),
  resources/list, resources/read (mock://hello, mock://data.json).

Configure it in mcp.json (app data folder):
  {"servers":[{"id":"mock","command":"python3","args":["<path>/Scripts/mock_mcp_server.py"]}]}
"""
import json
import sys


def respond(payload):
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def handle(message):
    method = message.get("method")
    req_id = message.get("id")
    params = message.get("params") or {}
    if req_id is None:
        return None
    if method == "initialize":
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": "2024-11-05",
                "capabilities": {"tools": {}, "resources": {}},
                "serverInfo": {"name": "mock-mcp", "version": "1.0.0"},
            },
        }
    if method == "tools/list":
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "tools": [
                    {
                        "name": "echo",
                        "description": "Echo the given text back.",
                        "inputSchema": {
                            "type": "object",
                            "properties": {"text": {"type": "string"}},
                            "required": ["text"],
                        },
                    },
                    {
                        "name": "add",
                        "description": "Add two numbers.",
                        "inputSchema": {
                            "type": "object",
                            "properties": {
                                "a": {"type": "number"},
                                "b": {"type": "number"},
                            },
                            "required": ["a", "b"],
                        },
                    },
                    {
                        "name": "fail",
                        "description": "Return a tool-level error result.",
                        "inputSchema": {"type": "object", "properties": {}},
                    },
                ]
            },
        }
    if method == "tools/call":
        name = params.get("name")
        arguments = params.get("arguments") or {}
        if name == "echo":
            text = str(arguments.get("text", ""))
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"content": [{"type": "text", "text": "echo: " + text}], "isError": False},
            }
        if name == "add":
            try:
                total = float(arguments.get("a", 0)) + float(arguments.get("b", 0))
                text = "sum: " + (str(int(total)) if total == int(total) else str(total))
            except (TypeError, ValueError):
                text = "bad numbers"
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"content": [{"type": "text", "text": text}], "isError": False},
            }
        if name == "fail":
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"content": [{"type": "text", "text": "mock failure"}], "isError": True},
            }
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32602, "message": "unknown tool: " + str(name)},
        }
    if method == "resources/list":
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "resources": [
                    {
                        "uri": "mock://hello",
                        "name": "Hello resource",
                        "mimeType": "text/plain",
                        "description": "Plain text from the mock MCP server.",
                    },
                    {
                        "uri": "mock://data.json",
                        "name": "Data resource",
                        "mimeType": "application/json",
                    },
                ]
            },
        }
    if method == "resources/read":
        uri = params.get("uri")
        if uri == "mock://hello":
            text = "hello from mock MCP\n"
        elif uri == "mock://data.json":
            text = '{"melon": true, "source": "mock-mcp"}'
        else:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32602, "message": "unknown resource: " + str(uri)},
            }
        mime = "application/json" if uri.endswith(".json") else "text/plain"
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {"contents": [{"uri": uri, "mimeType": mime, "text": text}]},
        }
    return {
        "jsonrpc": "2.0",
        "id": req_id,
        "error": {"code": -32601, "message": "method not found: " + str(method)},
    }


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except json.JSONDecodeError:
            continue
        reply = handle(message)
        if reply is not None:
            respond(reply)


if __name__ == "__main__":
    main()
