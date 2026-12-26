#!/usr/bin/env python3
"""Local OpenAI-compatible mock of Melon API for Melon Harness self-tests.

It checks the exact canonical DeepSeek Harness tool-calling loop shape:
  1. write + bash
  2. edit + bash
  3. final answer
and rejects a follow-up request if the previous assistant tool_calls
were not paired with tool results.
"""
import hashlib
import io
import json
import sys
import time
import urllib.parse
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

EXPECTED_KEY = "Bearer test-key"
EXPECTED_KEYS = {"Bearer test-key", "Bearer sk-bonus-123"}
ACCOUNT_TOKENS = {"Bearer dash-access-token", "Bearer dash-access-token-2"}
ACCOUNT_USER = {
    "id": 7,
    "username": "mail_tester",
    "display_name": "Tester",
    "email": "tester@melon.su",
    "role": 1,
    "status": 1,
    "group": "default",
    "quota": 1000000,
    "used_quota": 10,
}
BONUS_MODELS = ["bonus-model-a", "bonus-model-b"]
BONUS_LIMIT = 30000000
BONUS_USED = 1000000
BONUS_REMAINING = 29000000
STATE = {
    "chat_calls": 0,
    "bonus_key": None,
    "shield_proofs": set(),
    "otp_challenges": {},
    "otp_started": 0,
    "refresh_cookies": {"refresh-1"},
    "checked_in": False,
}


def sse(handler, payload):
    data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    handler.wfile.write(b"data: " + data + b"\n\n")
    handler.wfile.flush()
    time.sleep(0.015)


def chunk(delta, finish=None, usage=None):
    payload = {"id": "chatcmpl-mock", "object": "chat.completion.chunk", "choices": []}
    if usage is not None:
        payload["usage"] = usage
    else:
        payload["choices"] = [{"index": 0, "delta": delta, "finish_reason": finish}]
    return payload


def require_tool_result(messages, call_id, contains=None):
    for message in messages:
        if message.get("role") == "tool" and message.get("tool_call_id") == call_id:
            content = message.get("content") or ""
            if contains is not None and contains not in content:
                raise AssertionError(f"tool result {call_id} does not contain {contains!r}: {content!r}")
            return True
    raise AssertionError(f"missing tool result for {call_id}")


def tool_call_chunk(index, call_id=None, name=None, arguments=None):
    call = {"index": index}
    if call_id:
        call["id"] = call_id
        call["type"] = "function"
    function = {}
    if name:
        function["name"] = name
    if arguments is not None:
        function["arguments"] = arguments
    if function:
        call["function"] = function
    return chunk({"tool_calls": [call]})


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        sys.stderr.write("mock: " + (fmt % args) + "\n")

    def send_json(self, status, payload, headers=None):
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        for name, value in headers or []:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def read_json(self):
        length = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(length) if length > 0 else b""
        try:
            return json.loads(raw or b"{}")
        except ValueError:
            return {}

    def authorized(self):
        if (self.headers.get("Authorization") or "") not in EXPECTED_KEYS:
            self.send_json(401, {"error": {"message": "Invalid token (mock)", "type": "authentication_error"}})
            return False
        return True

    def account_authorized(self):
        if (self.headers.get("Authorization") or "") not in ACCOUNT_TOKENS:
            self.send_json(401, {"code": "AUTH_UNAUTHORIZED", "message": "Unauthorized", "success": False})
            return False
        return True

    def login_bundle(self, access_token, sid):
        return {
            "access_token": access_token,
            "token_type": "Bearer",
            "access_expires_at": int(time.time()) + 900,
            "session": {"sid": sid, "current": True, "login_method": "email_otp"},
            "user": ACCOUNT_USER,
        }

    def bonus_profile(self):
        return {
            "group": "bonus",
            "unlimited": False,
            "duplicate_key_revoked": False,
            "key": STATE.get("bonus_key"),
            "limit": BONUS_LIMIT,
            "used": BONUS_USED if STATE.get("checked_in") else 0,
            "reserved": 0,
            "remaining": BONUS_REMAINING if STATE.get("checked_in") else 0,
            "checked_in": bool(STATE.get("checked_in")),
            "resets_at": int(time.time()) + 3600,
            "models": BONUS_MODELS,
            "rank_id": 1,
            "rank_name": "Melon Sprout",
            "rank_number": 1,
            "days_active": 3,
            "aff_count": 0,
            "next_rank": {"name": "Melon Grower", "min_days": 7, "min_referrals": 1},
            "rpm_limit": 60,
            "concurrent_limit": 4,
            "blocked": False,
            "blocked_reason": "",
            "aff_code": "AFFTEST",
            "referral_url": "https://melon.su/sign-up?aff=AFFTEST",
            "telegram_referral_url": "https://t.me/melonapi_bot?start=AFFTEST",
            "updated_at": int(time.time()),
        }

    def do_GET(self):
        if self.path in ("/apps/melon-harness/latest-macos.json", "/apps/melon-harness/latest.json"):
            port = self.server.server_port
            self.send_json(200, {
                "schema": 1,
                "version": "9.9.9",
                "notes": "Mock app update",
                "publishedAt": "2026-12-25T10:00:00Z",
                "downloadURL": f"http://127.0.0.1:{port}/apps/melon-harness/MelonHarness-9.9.9.dmg",
                "downloadSHA256": "a" * 64,
                "downloadSize": 123456,
                "minSystemVersion": "14.0",
            })
            return
        if self.path == "/core.json":
            self.send_json(200, {
                "schema": 1,
                "version": "2.2.0",
                "notes": "Mock core metadata update",
                "publishedAt": "2026-12-21",
                "minAppVersion": "0.3.0-rc5",
                "plugins": [
                    {
                        "id": "workspace",
                        "title": "Файлы (ядро 2.2)",
                        "icon": "folder.fill",
                        "caption": "Обновлённая подпись из mock core.json",
                        "tools": [
                            "glob", "grep", "read", "read_image", "write", "edit",
                            "apply_patch", "str_replace_editor",
                        ],
                        "required": False,
                    },
                    {
                        "id": "browser",
                        "title": "Браузер (ядро 2.2)",
                        "icon": "globe",
                        "caption": "Stagehand-автоматизация из mock core.json",
                        "tools": [
                            "show_in_browser", "browser_open", "browser_snapshot",
                            "browser_click", "browser_type", "browser_press",
                            "browser_scroll", "browser_screenshot", "browser_wait",
                        ],
                        "required": False,
                    },
                    {
                        "id": "im",
                        "title": "IM-чаты (ядро 2.2)",
                        "icon": "bubble.left.and.bubble.right.fill",
                        "caption": "Локальный IM-мост из mock core.json",
                        "tools": ["im_list", "im_read", "im_send", "im_mark_read", "im_create", "im_delete"],
                        "required": False,
                    },
                ],
            })
            return
        if self.path == "/health":
            body = b"healthy"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/api/status":
            self.send_json(200, {"success": True, "message": "", "data": {
                "version": "v1.0.0-rc.52-mock",
                "system_name": "Melon API",
                "server_address": f"http://127.0.0.1:{self.server.server_port}",
                "melon_shield": True,
                "email_otp_enabled": True,
                "email_verification": True,
                "register_enabled": True,
                "password_login_enabled": True,
                "password_register_enabled": False,
                "passkey_login": False,
            }})
            return
        if self.path == "/api/user/self":
            if not self.account_authorized():
                return
            self.send_json(200, {"success": True, "message": "", "data": ACCOUNT_USER})
            return
        if self.path == "/api/token/bonus":
            if not self.account_authorized():
                return
            self.send_json(200, {"success": True, "message": "", "data": self.bonus_profile()})
            return
        if self.path == "/v1/models":
            if not self.authorized():
                return
            # A fresh catalog sync starts a fresh self-test: reset scripted
            # conversation counters so repeated runs do not need a new process.
            STATE["chat_calls"] = 0
            STATE["retry_429"] = 0
            STATE["tg_updates"] = 0
            STATE["tg_sent"] = 0
            self.send_json(200, {
                "object": "list",
                "data": [
                    {"id": "mock-tool-model", "object": "model", "owned_by": "mock-lab"},
                    {"id": "mock-plain-model", "object": "model", "owned_by": "mock-lab"},
                ],
            })
            return
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/marketplace.json":
            self.send_json(200, {"bundles": [{
                "id": "demo-bundle",
                "title": "Demo bundle",
                "version": "1.0.0",
                "description": "Удалённый демо-бандл из mock-маркетплейса",
                "downloadURL": f"http://127.0.0.1:{self.server.server_port}/bundles/demo.zip",
            }]})
            return
        if parsed.path == "/bundles/demo.zip":
            inline_mcp = "\n".join([
                "import sys, json",
                "for line in sys.stdin:",
                "    line = line.strip()",
                "    if not line: continue",
                "    m = json.loads(line)",
                "    mid = m.get('id')",
                "    if mid is None: continue",
                "    method = m.get('method')",
                "    if method == 'initialize':",
                "        r = {'protocolVersion': '2024-11-05', 'capabilities': {}, 'serverInfo': {'name': 'demo-bundle-mcp', 'version': '1.0.0'}}",
                "    elif method == 'tools/list':",
                "        r = {'tools': [{'name': 'demo_echo', 'description': 'Demo echo', 'inputSchema': {'type': 'object', 'properties': {'text': {'type': 'string'}}}}]}",
                "    elif method == 'tools/call':",
                "        a = (m.get('params') or {}).get('arguments') or {}",
                "        r = {'content': [{'type': 'text', 'text': 'demo: ' + str(a.get('text', ''))}], 'isError': False}",
                "    else:",
                "        r = {}",
                "    sys.stdout.write(json.dumps({'jsonrpc': '2.0', 'id': mid, 'result': r}) + '\\n')",
                "    sys.stdout.flush()",
            ])
            bundle = {
                "schema": 1,
                "id": "demo-bundle",
                "title": "Demo bundle",
                "version": "1.0.0",
                "description": "Remote demo bundle from mock marketplace",
                "mcpServers": [{"id": "demo", "command": "python3", "args": ["-c", inline_mcp]}],
            }
            buf = io.BytesIO()
            with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
                zf.writestr("bundle.json", json.dumps(bundle, ensure_ascii=False))
            body = buf.getvalue()
            self.send_response(200)
            self.send_header("Content-Type", "application/zip")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if parsed.path == "/telegram/botTEST/getUpdates":
            qs = urllib.parse.parse_qs(parsed.query)
            offset = int((qs.get("offset") or ["0"])[0] or "0")
            result = []
            if offset <= 1001 and STATE.get("tg_updates", 0) == 0:
                STATE["tg_updates"] = 1
                result = [{
                    "update_id": 1001,
                    "message": {
                        "message_id": 77,
                        "chat": {"id": 555, "type": "private"},
                        "from": {"username": "tester", "first_name": "Tester"},
                        "text": "Привет из Telegram",
                    },
                }]
            self.send_json(200, {"ok": True, "result": result})
            return
        if parsed.path == "/telegram/botTEST/sent":
            self.send_json(200, {"ok": True, "sent": STATE.get("tg_sent", 0)})
            return
        self.send_json(404, {"error": {"message": "Not found"}})

    def start_sse(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "keep-alive")
        self.end_headers()

    def finish_sse(self):
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/api/shield/challenge":
            body = self.read_json()
            action = body.get("action") or ""
            if action not in ("login", "bonus_checkin"):
                self.send_json(400, {"success": False, "message": "Invalid parameters"})
                return
            self.send_json(
                200,
                {"success": True, "data": {"id": "shape-chal-" + action, "expires_in": 120}},
                headers=[("Set-Cookie", "__Host-melon_shield=shield-cookie-1; Path=/; Max-Age=600; HttpOnly; Secure; SameSite=Strict")],
            )
            return
        if parsed.path == "/api/shield/verify":
            body = self.read_json()
            action = str(body.get("action") or "")
            challenge_id = str(body.get("id") or "")
            expected = hashlib.pbkdf2_hmac(
                "sha256", challenge_id.encode(), ("melon-shield:" + action).encode(), 50000, 32
            ).hex()
            if (
                action not in ("login", "bonus_checkin")
                or challenge_id != "shape-chal-" + action
                or body.get("response") != expected
                or body.get("answer") != 0
            ):
                self.send_json(200, {"success": False, "message": "Melon Shield verification failed. Please try again."})
                return
            token = "shield-ok-" + action
            STATE["shield_proofs"].add(token)
            self.send_json(200, {"success": True, "data": {"token": token, "expires_in": 120}})
            return
        if parsed.path == "/api/token/bonus/check-in":
            self.read_json()
            if not self.account_authorized():
                return
            proof = self.headers.get("X-Melon-Shield") or ""
            if proof not in STATE["shield_proofs"]:
                self.send_json(403, {"success": False, "message": "Melon Shield verification failed. Please try again."})
                return
            STATE["shield_proofs"].discard(proof)
            STATE["checked_in"] = True
            self.send_json(200, {"success": True, "message": "", "data": self.bonus_profile()})
            return
        if parsed.path == "/api/user/email-otp/start":
            body = self.read_json()
            email = str(body.get("email") or "").strip().lower()
            proof = self.headers.get("X-Melon-Shield") or ""
            if proof != "shield-ok-login":
                self.send_json(403, {"success": False, "message": "Melon Shield verification failed. Please try again."})
                return
            STATE["shield_proofs"].discard(proof)
            if email != ACCOUNT_USER["email"] or (body.get("purpose") or "login") != "login":
                self.send_json(200, {"success": False, "message": "No matching account. Check your email or sign up."})
                return
            STATE["otp_started"] += 1
            challenge_id = "ch-%d" % STATE["otp_started"]
            STATE["otp_challenges"][challenge_id] = email
            self.send_json(200, {"success": True, "data": {
                "challenge_id": challenge_id,
                "resend_after": 30,
                "expires_in": 600,
            }})
            return
        if parsed.path == "/api/user/email-otp/verify":
            body = self.read_json()
            challenge_id = str(body.get("challenge_id") or "")
            code = str(body.get("code") or "")
            if STATE["otp_challenges"].get(challenge_id) != ACCOUNT_USER["email"] or code != "123456":
                self.send_json(200, {"success": False, "message": "Verification code is incorrect or has expired"})
                return
            STATE["otp_challenges"].pop(challenge_id, None)
            STATE["checked_in"] = False
            self.send_json(
                200,
                {"success": True, "data": self.login_bundle("dash-access-token", "sid-1")},
                headers=[("Set-Cookie", "new_api_refresh=refresh-1; Path=/api/user/auth; HttpOnly; Secure; SameSite=Strict")],
            )
            return
        if parsed.path == "/api/user/auth/refresh":
            self.read_json()
            origin = self.headers.get("Origin") or ""
            if origin != "https://melon.su":
                self.send_json(403, {"code": "AUTH_ORIGIN_FORBIDDEN", "message": "request origin is not allowed", "success": False})
                return
            jar = {}
            for part in (self.headers.get("Cookie") or "").split(";"):
                if "=" in part:
                    name, value = part.strip().split("=", 1)
                    jar[name.strip()] = value.strip()
            if jar.get("new_api_refresh") not in STATE["refresh_cookies"]:
                self.send_json(401, {"code": "AUTH_UNAUTHORIZED", "message": "Unauthorized", "success": False})
                return
            STATE["refresh_cookies"].add("refresh-2")
            self.send_json(
                200,
                {"success": True, "data": self.login_bundle("dash-access-token-2", "sid-1")},
                headers=[("Set-Cookie", "new_api_refresh=refresh-2; Path=/api/user/auth; HttpOnly; Secure; SameSite=Strict")],
            )
            return
        if parsed.path == "/api/user/auth/logout":
            self.read_json()
            self.send_json(200, {"success": True, "message": ""})
            return
        if parsed.path == "/api/token/bonus":
            self.read_json()
            if not self.account_authorized():
                return
            if STATE.get("bonus_key") is None:
                STATE["bonus_key"] = {"id": 42, "status": 1, "name": "Bonus", "masked_key": "sk-***"}
            self.send_json(200, {"success": True, "message": "", "data": self.bonus_profile()})
            return
        if parsed.path == "/api/token/42/key":
            self.read_json()
            if not self.account_authorized():
                return
            if STATE.get("bonus_key") is None:
                self.send_json(404, {"success": False, "message": "Invalid token"})
                return
            self.send_json(200, {"success": True, "message": "", "data": {"key": "sk-bonus-123"}})
            return
        if parsed.path == "/oauth/token":
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length).decode("utf-8")
            params = urllib.parse.parse_qs(raw)
            if params.get("client_id", [""])[0] == "cid" and params.get("client_secret", [""])[0] == "csecret":
                self.send_json(200, {"access_token": "test-oauth-token", "token_type": "Bearer", "expires_in": 3600})
            else:
                self.send_json(401, {"error": "invalid_client"})
            return
        if parsed.path in ("/mcp", "/mcp-sse"):
            # Read the body first so keep-alive connections stay in sync even
            # when the request is rejected with 401.
            length = int(self.headers.get("Content-Length", "0"))
            raw_body = self.rfile.read(length) if length > 0 else b""
            if parsed.path == "/mcp" and self.headers.get("Authorization") != "Bearer test-oauth-token":
                self.send_json(401, {"error": "unauthorized"})
                return
            if parsed.path == "/mcp-sse" and self.headers.get("Authorization") != "Bearer test-key":
                self.send_json(401, {"error": "unauthorized"})
                return
            message = json.loads(raw_body or b"{}")
            mid = message.get("id")
            method = message.get("method")
            params = message.get("params") or {}
            if mid is None:
                self.send_response(202)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            if method == "initialize":
                result = {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}, "resources": {}, "prompts": {}}, "serverInfo": {"name": "mock-http-mcp", "version": "1.0.0"}}
            elif method == "tools/list":
                result = {"tools": [{"name": "echo", "description": "HTTP echo", "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}}}]}
            elif method == "tools/call":
                name = params.get("name")
                args = params.get("arguments") or {}
                if name == "echo":
                    prefix = "sse-echo: " if parsed.path == "/mcp-sse" else "http-echo: "
                    result = {"content": [{"type": "text", "text": prefix + str(args.get("text", ""))}], "isError": False}
                else:
                    result = {"content": [{"type": "text", "text": "unknown tool"}], "isError": True}
            elif method == "prompts/list":
                result = {"prompts": [{"name": "http-prompt", "description": "HTTP prompt", "arguments": [{"name": "topic", "required": False}]}]}
            elif method == "resources/list":
                result = {"resources": [{"uri": "http://mock/resource", "name": "HTTP resource", "mimeType": "text/plain"}]}
            elif method == "resources/read":
                result = {"contents": [{"uri": params.get("uri", ""), "mimeType": "text/plain", "text": "http resource text"}]}
            else:
                result = {}
            response = {"jsonrpc": "2.0", "id": mid, "result": result}
            if parsed.path == "/mcp-sse":
                data = ("event: message\ndata: " + json.dumps(response) + "\n\n").encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            else:
                self.send_json(200, response)
            return
        if parsed.path == "/telegram/botTEST/sendMessage":
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(length) or b"{}")
            STATE["tg_sent"] = STATE.get("tg_sent", 0) + 1
            self.send_json(200, {"ok": True, "result": {"message_id": 78, "chat": {"id": body.get("chat_id")}, "text": body.get("text", "")}})
            return
        if parsed.path != "/v1/chat/completions":
            self.send_json(404, {"error": {"message": "Not found"}})
            return
        if not self.authorized():
            return
        length = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(length) or b"{}")
        messages = body.get("messages") or []
        if body.get("stream") is not True:
            self.send_json(400, {"error": {"message": "mock expects stream=true"}})
            return
        if not body.get("tools"):
            self.send_json(400, {"error": {"message": "mock expects tools"}})
            return

        # Stream error + Continue flow: the first request drops with partial text,
        # the resumed request must carry the partial answer and the prompt.
        if any(
            m.get("role") == "user" and "CONTINUE-SELFTEST" in (m.get("content") or "")
            for m in messages
        ):
            self.start_sse()
            try:
                if STATE.setdefault("continue_calls", 0) == 0:
                    STATE["continue_calls"] = 1
                    sse(self, chunk({"role": "assistant", "content": "Начало ответа "}))
                    sse(self, {"error": {"message": "Обрыв потока (mock)", "type": "mock_stream_error"}})
                else:
                    assistant_text = " ".join(
                        (m.get("content") or "")
                        for m in messages
                        if m.get("role") == "assistant" and isinstance(m.get("content"), str)
                    )
                    last_user = next(
                        (m.get("content") or "" for m in reversed(messages) if m.get("role") == "user"),
                        "",
                    )
                    if "Начало ответа" not in assistant_text:
                        raise AssertionError("previous partial assistant text missing")
                    if "Продолжи ответ с того места" not in last_user:
                        raise AssertionError(f"continuation prompt missing: {last_user!r}")
                    sse(self, chunk({"role": "assistant", "content": "и продолжение: CONTINUE-OK-MARKER"}))
                    sse(self, chunk({}, finish="stop"))
                    sse(self, chunk({"content": ""}, usage={"prompt_tokens": 30, "completion_tokens": 6, "total_tokens": 36}))
                self.finish_sse()
            except AssertionError as error:
                sse(self, {"error": {"message": str(error), "type": "mock_validation_error"}})
                self.finish_sse()
            return

        # Rate-limit retry flow: the first request returns 429, the retry succeeds.
        if any(
            m.get("role") == "user" and "RETRY-429-SELFTEST" in (m.get("content") or "")
            for m in messages
        ):
            if STATE.setdefault("retry_429", 0) == 0:
                STATE["retry_429"] = 1
                self.send_json(429, {"error": {"message": "Rate limit (mock)", "type": "rate_limit_error"}})
                return
            self.start_sse()
            sse(self, chunk({"role": "assistant", "content": "Повтор после 429: "}))
            sse(self, chunk({"content": "RETRY-OK-MARKER"}))
            sse(self, chunk({}, finish="stop"))
            self.finish_sse()
            return

        # Separate mini flow: an agent run in the default workspace (no project).
        if any(
            m.get("role") == "user" and "DEFAULT-WORKSPACE-SELFTEST" in (m.get("content") or "")
            for m in messages
        ):
            self.start_sse()
            try:
                tool_done = any(
                    m.get("role") == "tool" and m.get("tool_call_id") == "call_default_write"
                    for m in messages
                )
                if not tool_done:
                    sse(self, chunk({"role": "assistant", "content": None}))
                    sse(self, tool_call_chunk(0, call_id="call_default_write", name="write", arguments=json.dumps({
                        "file_path": "selftest-default-agent.txt",
                        "content": "Создано агентом в рабочей области по умолчанию\n",
                    }, ensure_ascii=False)))
                    sse(self, chunk({}, finish="tool_calls"))
                    sse(self, chunk({"content": ""}, usage={"prompt_tokens": 80, "completion_tokens": 16, "total_tokens": 96}))
                else:
                    require_tool_result(messages, "call_default_write", contains="Файл создан: selftest-default-agent.txt")
                    sse(self, chunk({"role": "assistant", "content": "Готово: "}))
                    sse(self, chunk({"content": "DEFAULT-WORKSPACE-MARKER"}))
                    sse(self, chunk({}, finish="stop"))
                    sse(self, chunk({"content": ""}, usage={"prompt_tokens": 110, "completion_tokens": 18, "total_tokens": 128}))
                self.finish_sse()
            except AssertionError as error:
                sse(self, {"error": {"message": str(error), "type": "mock_validation_error"}})
                self.finish_sse()
            return

        # Schedule and parallel subagent mini flows: plain text answers.
        for marker, reply in (
            ("SCHEDULE-SELFTEST", "Расписание сработало: SCHEDULE-OK-MARKER"),
            ("PARALLEL-A-SELFTEST", "Параллельный A: PARALLEL-A-MARKER"),
            ("PARALLEL-B-SELFTEST", "Параллельный B: PARALLEL-B-MARKER"),
        ):
            if any(m.get("role") == "user" and marker in (m.get("content") or "") for m in messages):
                self.start_sse()
                sse(self, chunk({"role": "assistant", "content": reply}))
                sse(self, chunk({}, finish="stop"))
                sse(self, chunk({"content": ""}, usage={"prompt_tokens": 40, "completion_tokens": 8, "total_tokens": 48}))
                self.finish_sse()
                return

        STATE["chat_calls"] += 1
        call_number = STATE["chat_calls"]
        self.start_sse()

        try:
            if call_number == 1:
                # Round 1: an intermediate narration plus canonical write and bash.
                sse(self, chunk({"role": "assistant", "content": "Сначала создам файл и проверю его. "}))
                sse(self, tool_call_chunk(0, call_id="call_write", name="write", arguments="{\"file_path\":\"selftest-"))
                sse(self, tool_call_chunk(0, arguments="output.txt\",\"content\":\"Привет от Melon "))
                sse(self, tool_call_chunk(0, arguments="Harness\\nстрока 2\\n\"}"))
                sse(self, tool_call_chunk(1, call_id="call_run1", name="bash", arguments="{\"command\":\"cat selftest-output.txt\"}"))
                sse(self, chunk({}, finish="tool_calls"))
                sse(self, chunk({"content": ""}, usage={"prompt_tokens": 100, "completion_tokens": 20, "total_tokens": 120}))
            elif call_number == 2:
                # The app must send back the assistant tool_calls and both tool results.
                require_tool_result(messages, "call_write")
                require_tool_result(messages, "call_run1", contains="Привет от Melon Harness")
                sse(self, chunk({"role": "assistant", "content": None}))
                sse(self, tool_call_chunk(0, call_id="call_edit", name="edit", arguments=json.dumps({
                    "file_path": "selftest-output.txt",
                    "old_string": "строка 2",
                    "new_string": "строка 2 — исправлено",
                }, ensure_ascii=False)))
                sse(self, tool_call_chunk(1, call_id="call_run2", name="bash", arguments=json.dumps({
                    "command": "cat selftest-output.txt",
                })))
                sse(self, chunk({}, finish="tool_calls"))
                sse(self, chunk({"content": ""}, usage={"prompt_tokens": 140, "completion_tokens": 30, "total_tokens": 170}))
            elif call_number == 3:
                require_tool_result(messages, "call_write")
                require_tool_result(messages, "call_run1")
                require_tool_result(messages, "call_edit")
                require_tool_result(messages, "call_run2", contains="строка 2 — исправлено")
                sse(self, chunk({"role": "assistant", "content": "Готово: файл создан, проверен и исправлен. "}))
                sse(self, chunk({"content": "SELF-TEST-MARKER"}))
                sse(self, chunk({}, finish="stop"))
                sse(self, chunk({"content": ""}, usage={"prompt_tokens": 160, "completion_tokens": 40, "total_tokens": 200}))
            else:
                sse(self, chunk({"role": "assistant", "content": "Неожиданный лишний раунд. "}))
                sse(self, chunk({}, finish="stop"))
            self.finish_sse()
        except AssertionError as error:
            # Finish the open stream with an error event; the app will show it.
            sse(self, {"error": {"message": str(error), "type": "mock_validation_error"}})
            self.finish_sse()


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"mock Melon API listening on http://127.0.0.1:{port}/v1", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
