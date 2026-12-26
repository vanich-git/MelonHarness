'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const { spawn } = require('child_process');
const children = require('./children');
const { formatError, truncate, cleanOneLine, expandTilde } = require('./util');
const { APP_VERSION } = require('./store');

const oauthTokenCache = new Map();

async function resolveOAuthToken(server, timeoutMs = 20000) {
  if (server.token) return server.token;
  const oauth = server.oauth;
  if (!oauth || typeof oauth !== 'object') return null;
  const tokenURL = String(oauth.token_url || oauth.tokenURL || oauth.url || '').trim();
  const clientID = String(oauth.client_id || oauth.clientID || '').trim();
  const clientSecret = String(oauth.client_secret || oauth.clientSecret || '');
  if (!tokenURL || !clientID) throw new Error(`MCP «${server.id}»: некорректный oauth конфиг.`);
  let parsed;
  try { parsed = new URL(tokenURL); } catch { throw new Error(`MCP «${server.id}»: некорректный oauth.token_url.`); }
  if (!['https:', 'http:'].includes(parsed.protocol)) throw new Error(`MCP «${server.id}»: oauth.token_url должен быть http(s).`);
  const key = tokenURL + '|' + clientID;
  const cached = oauthTokenCache.get(key);
  if (cached && cached.expiresAt > Date.now()) return cached.token;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const params = new URLSearchParams({ grant_type: 'client_credentials', client_id: clientID, client_secret: clientSecret });
    if (oauth.scope) params.set('scope', String(oauth.scope));
    const response = await fetch(tokenURL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
      body: params.toString(),
      signal: controller.signal
    });
    const text = await response.text();
    if (!response.ok) throw new Error(`MCP «${server.id}»: OAuth-сервер вернул HTTP ${response.status}: ${truncate(text, 300)}`);
    let data;
    try { data = JSON.parse(text); } catch { throw new Error(`MCP «${server.id}»: OAuth-ответ не JSON.`); }
    const token = data && data.access_token;
    if (!token) throw new Error(`MCP «${server.id}»: OAuth-ответ без access_token.`);
    const expiresIn = Number(data.expires_in) || 300;
    const ttl = Math.max(5, Math.min(expiresIn, 86400));
    oauthTokenCache.set(key, { token: String(token), expiresAt: Date.now() + Math.max(5, ttl - Math.min(30, ttl / 4)) * 1000 });
    return String(token);
  } catch (error) {
    if (error && error.name === 'AbortError') throw new Error(`MCP «${server.id}»: OAuth-сервер не ответил вовремя.`);
    throw error;
  } finally {
    clearTimeout(timer);
  }
}

const CONNECTOR_PRESETS = [
  {
    id: 'filesystem',
    title: 'Filesystem',
    subtitle: 'Файлы рабочей папки проекта',
    command: 'npx',
    arguments: ['-y', '@modelcontextprotocol/server-filesystem', '{WORKSPACE}'],
    url: null
  },
  {
    id: 'context7',
    title: 'Context7',
    subtitle: 'Документация библиотек и API',
    command: '',
    arguments: [],
    url: 'https://mcp.context7.com/mcp'
  },
  {
    id: 'sequential-thinking',
    title: 'Sequential Thinking',
    subtitle: 'Пошаговое рассуждение для сложных задач',
    command: 'npx',
    arguments: ['-y', '@modelcontextprotocol/server-sequential-thinking'],
    url: null
  },
  {
    id: 'memory',
    title: 'Memory',
    subtitle: 'Постоянная память агента в графе знаний',
    command: 'npx',
    arguments: ['-y', '@modelcontextprotocol/server-memory'],
    url: null
  },
  {
    id: 'playwright',
    title: 'Playwright',
    subtitle: 'Автоматизация браузера через Playwright MCP',
    command: 'npx',
    arguments: ['-y', '@playwright/mcp@latest'],
    url: null
  }
];

function connectorServer(preset, workspacePath) {
  const args = preset.arguments.map((item) => item === '{WORKSPACE}' ? workspacePath : item);
  return {
    id: preset.id,
    name: preset.title,
    command: preset.command,
    arguments: args,
    environment: null,
    cwd: '',
    enabled: true,
    url: preset.url || '',
    token: ''
  };
}

function codexConfigPath() {
  return path.join(os.homedir(), '.codex', 'config.toml');
}

function claudeConfigPath() {
  return path.join(os.homedir(), '.claude.json');
}

function unquoteBare(raw) {
  const trimmed = String(raw || '').trim();
  if (trimmed.length >= 2 && trimmed.startsWith('"') && trimmed.endsWith('"')) return trimmed.slice(1, -1);
  if (trimmed.length >= 2 && trimmed.startsWith("'") && trimmed.endsWith("'")) return trimmed.slice(1, -1);
  return trimmed;
}

function parseTomlString(raw) {
  const text = String(raw || '').trim();
  if (!text) return null;
  if (text.startsWith('"')) {
    let escaped = false;
    for (let i = 1; i < text.length; i++) {
      const ch = text[i];
      if (ch === '"' && !escaped) {
        const literal = text.slice(0, i + 1);
        try { return JSON.parse(literal); } catch { return text.slice(1, i); }
      }
      if (ch === '\\' && !escaped) escaped = true;
      else escaped = false;
    }
    return null;
  }
  if (text.startsWith("'")) {
    const close = text.indexOf("'", 1);
    return close === -1 ? null : text.slice(1, close);
  }
  const hash = text.indexOf('#');
  return (hash === -1 ? text : text.slice(0, hash)).trim();
}

function splitTopLevel(text, separator) {
  const result = [];
  let current = '';
  let quote = null;
  let escaped = false;
  let depth = 0;
  for (const ch of String(text)) {
    if (quote) {
      current += ch;
      if (escaped) escaped = false;
      else if (ch === '\\' && quote === '"') escaped = true;
      else if (ch === quote) quote = null;
      continue;
    }
    if (ch === '"' || ch === "'") { quote = ch; current += ch; continue; }
    if (ch === '[' || ch === '{') { depth++; current += ch; continue; }
    if (ch === ']' || ch === '}') { depth = Math.max(0, depth - 1); current += ch; continue; }
    if (ch === separator && depth === 0) { result.push(current); current = ''; continue; }
    current += ch;
  }
  if (current.trim()) result.push(current);
  return result;
}

function parseTomlArray(raw) {
  const open = raw.indexOf('[');
  const close = raw.lastIndexOf(']');
  if (open === -1 || close <= open) return [];
  return splitTopLevel(raw.slice(open + 1, close), ',').map(parseTomlString).filter((v) => v != null);
}

function parseTomlInlineTable(raw) {
  const open = raw.indexOf('{');
  const close = raw.lastIndexOf('}');
  if (open === -1 || close <= open) return {};
  const result = {};
  for (const part of splitTopLevel(raw.slice(open + 1, close), ',')) {
    const eq = part.indexOf('=');
    if (eq === -1) continue;
    const key = unquoteBare(part.slice(0, eq));
    const value = parseTomlString(part.slice(eq + 1));
    if (key && value != null) result[key] = value;
  }
  return result;
}

function balance(text, open, close) {
  let depth = 0;
  let quote = null;
  let escaped = false;
  for (const ch of text) {
    if (quote) {
      if (escaped) escaped = false;
      else if (ch === '\\' && quote === '"') escaped = true;
      else if (ch === quote) quote = null;
      continue;
    }
    if (ch === '"' || ch === "'") { quote = ch; continue; }
    if (ch === open) depth++;
    else if (ch === close) depth--;
  }
  return depth;
}

function sanitizeId(raw) {
  let out = '';
  let lastDash = false;
  for (const ch of String(raw || '').trim().toLowerCase()) {
    if (/[a-z0-9._-]/.test(ch)) { out += ch; lastDash = false; }
    else if (!lastDash) { out += '-'; lastDash = true; }
  }
  out = out.replace(/^[-.]+|[-.]+$/g, '');
  return out || 'mcp';
}

function parseCodexTOML(text) {
  const builders = new Map();
  const order = [];
  let currentID = null;
  let envMode = false;
  const lines = String(text || '').split(/\r?\n/);
  let index = 0;
  while (index < lines.length) {
    const line = lines[index].trim();
    index++;
    if (!line || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      const close = line.indexOf(']');
      if (close !== -1) {
        const inside = line.slice(1, close);
        const parts = inside.split('.').map(unquoteBare);
        if (parts.length >= 2 && parts[0] === 'mcp_servers') {
          const id = parts[1];
          if (!builders.has(id)) {
            builders.set(id, { id, name: null, command: '', arguments: [], environment: {}, url: null, enabled: true });
            order.push(id);
          }
          currentID = id;
          envMode = parts.length >= 3 && parts[2] === 'env';
        } else {
          currentID = null;
          envMode = false;
        }
      }
      continue;
    }
    if (!currentID || !builders.has(currentID)) continue;
    const eq = line.indexOf('=');
    if (eq === -1) continue;
    const key = unquoteBare(line.slice(0, eq));
    let value = line.slice(eq + 1).trim();
    while ((balance(value, '[', ']') > 0 || balance(value, '{', '}') > 0) && index < lines.length) {
      value += '\n' + lines[index];
      index++;
    }
    const builder = builders.get(currentID);
    if (envMode) {
      const parsed = parseTomlString(value);
      if (parsed != null) builder.environment[key] = parsed;
      continue;
    }
    switch (key) {
      case 'command': builder.command = parseTomlString(value) || ''; break;
      case 'args': builder.arguments = parseTomlArray(value); break;
      case 'env': Object.assign(builder.environment, parseTomlInlineTable(value)); break;
      case 'url': builder.url = parseTomlString(value); break;
      case 'name': builder.name = parseTomlString(value); break;
      case 'enabled': builder.enabled = !['false', '0', 'no'].includes(value.toLowerCase()); break;
      default: break;
    }
    builders.set(currentID, builder);
  }
  const result = [];
  const used = new Set();
  for (const id of order) {
    const b = builders.get(id);
    if (!b) continue;
    const command = b.command.trim();
    const url = (b.url || '').trim();
    if (!command && !url) continue;
    let finalId = sanitizeId(id);
    let n = 2;
    while (used.has(finalId)) finalId = `${sanitizeId(id)}-${n++}`;
    used.add(finalId);
    result.push({
      id: finalId,
      name: b.name || id,
      command,
      arguments: b.arguments.length ? b.arguments : null,
      environment: Object.keys(b.environment).length ? b.environment : null,
      cwd: '',
      enabled: b.enabled,
      url: url || null,
      token: ''
    });
  }
  return result;
}

function parseClaudeJSON(data) {
  const root = typeof data === 'string' ? JSON.parse(data) : data;
  if (!root || typeof root !== 'object') return [];
  const maps = [];
  if (root.mcpServers && typeof root.mcpServers === 'object') maps.push(root.mcpServers);
  if (root.projects && typeof root.projects === 'object') {
    for (const key of Object.keys(root.projects).sort()) {
      const project = root.projects[key];
      if (project && project.mcpServers && typeof project.mcpServers === 'object') maps.push(project.mcpServers);
    }
  }
  const result = [];
  const used = new Set();
  for (const map of maps) {
    for (const rawID of Object.keys(map).sort()) {
      const entry = map[rawID];
      if (!entry || typeof entry !== 'object') continue;
      const command = String(entry.command || '').trim();
      const url = String(entry.url || '').trim();
      if (!command && !url) continue;
      let id = sanitizeId(rawID);
      let n = 2;
      const baseId = id;
      while (used.has(id)) id = `${baseId}-${n++}`;
      used.add(id);
      const environment = {};
      if (entry.env && typeof entry.env === 'object') {
        for (const [k, v] of Object.entries(entry.env)) {
          if (v != null) environment[k] = String(v);
        }
      }
      let token = '';
      if (entry.headers && typeof entry.headers === 'object') {
        for (const [k, v] of Object.entries(entry.headers)) {
          if (k.toLowerCase() === 'authorization' && typeof v === 'string') {
            token = v.replace(/^Bearer\s+/i, '').trim();
          }
        }
      }
      result.push({
        id,
        name: rawID,
        command,
        arguments: Array.isArray(entry.args) && entry.args.length ? entry.args.map(String) : null,
        environment: Object.keys(environment).length ? environment : null,
        cwd: '',
        enabled: true,
        url: url || null,
        token
      });
    }
  }
  return result;
}

function formatToolsFormat(tools, serverID) {
  if (!Array.isArray(tools) || !tools.length) return `MCP «${serverID}»: инструментов нет.`;
  const lines = [`MCP-сервер «${serverID}» · инструментов: ${tools.length}`];
  for (const tool of tools) {
    const name = tool.name || '?';
    const description = cleanOneLine(tool.description || '');
    const input = tool.inputSchema && typeof tool.inputSchema === 'object' ? tool.inputSchema : {};
    const props = input.properties && typeof input.properties === 'object'
      ? Object.keys(input.properties).sort().join(', ')
      : '';
    lines.push(`- ${name}${description ? ' — ' + truncate(description, 140) : ''}${props ? ' · аргументы: ' + props : ''}`);
  }
  return lines.join('\n');
}

function formatResourcesFormat(resources, serverID) {
  if (!Array.isArray(resources) || !resources.length) return `MCP «${serverID}»: ресурсов нет.`;
  const lines = [`MCP-сервер «${serverID}» · ресурсов: ${resources.length}`];
  for (const resource of resources) {
    const uri = resource.uri || resource.uriTemplate || '?';
    const name = resource.name || '';
    const mime = resource.mimeType ? ` · ${resource.mimeType}` : '';
    const desc = resource.description ? ' — ' + truncate(cleanOneLine(resource.description), 140) : '';
    lines.push(`- ${uri}${name ? ` · ${name}` : ''}${mime}${desc}`);
  }
  return lines.join('\n');
}

function formatResourceTemplatesFormat(templates, serverID) {
  if (!Array.isArray(templates) || !templates.length) return `MCP «${serverID}»: шаблонов ресурсов нет.`;
  const lines = [`MCP-сервер «${serverID}» · шаблонов ресурсов: ${templates.length}`];
  for (const template of templates) {
    const uri = template.uriTemplate || template.uri || '?';
    const name = template.name || '';
    const desc = template.description ? ' — ' + truncate(cleanOneLine(template.description), 140) : '';
    lines.push(`- ${uri}${name ? ` · ${name}` : ''}${desc}`);
  }
  return lines.join('\n');
}

function formatPromptsFormat(prompts, serverID) {
  if (!Array.isArray(prompts) || !prompts.length) return `MCP «${serverID}»: промптов нет.`;
  const lines = [`MCP-сервер «${serverID}» · промптов: ${prompts.length}`];
  for (const prompt of prompts) {
    const name = prompt.name || '?';
    const args = Array.isArray(prompt.arguments) ? prompt.arguments.map((a) => a.name).filter(Boolean).join(', ') : '';
    lines.push(`- ${name}${prompt.description ? ' — ' + truncate(cleanOneLine(prompt.description), 140) : ''}${args ? ' · аргументы: ' + args : ''}`);
  }
  return lines.join('\n');
}

function formatContentResult(result, context) {
  if (!result || typeof result !== 'object') return { content: String(result ?? ''), isError: false };
  if (result.isError) {
    const text = (Array.isArray(result.content) ? result.content : [])
      .map((item) => item && (item.text || item.data || '')).filter(Boolean).join('\n');
    return { content: text || 'Ошибка MCP-инструмента.', isError: true };
  }
  const parts = [];
  for (const item of Array.isArray(result.content) ? result.content : []) {
    if (!item) continue;
    if (item.type === 'text' && item.text) parts.push(item.text);
    else if (item.type === 'resource' && item.resource) {
      parts.push(`[resource ${item.resource.uri || ''}]\n${item.resource.text || item.resource.blob || ''}`);
    } else if (item.type === 'image') {
      parts.push(`[image ${item.mimeType || 'image'}]`);
    } else if (item.type === 'resource_link') {
      parts.push(`[resource ${item.uri || ''} ${item.name || ''}]`);
    }
  }
  if (!parts.length && result.structuredContent) parts.push(JSON.stringify(result.structuredContent));
  return { content: truncate(parts.join('\n') || '(пусто)', 28000), isError: false, summary: context || '' };
}

function rpcErrorText(error) {
  if (!error) return 'неизвестная ошибка MCP';
  if (typeof error === 'string') return error;
  return error.message || JSON.stringify(error);
}

class StdioSession {
  constructor(server, timeoutMs) {
    this.server = server;
    this.timeout = timeoutMs;
    this.proc = null;
    this.nextId = 1;
    this.pending = new Map();
    this.buffer = '';
    this.closed = false;
  }

  async open() {
    const cwd = this.server.cwd ? expandTilde(this.server.cwd) : process.cwd();
    const env = { ...process.env, ...(this.server.environment || {}) };
    const command = this.server.command;
    if (!command) throw new Error('MCP: пустая команда сервера.');
    try {
      this.proc = spawn(command, Array.isArray(this.server.arguments) ? this.server.arguments : [], {
        cwd: fs.existsSync(cwd) ? cwd : process.cwd(),
        env,
        stdio: ['pipe', 'pipe', 'pipe']
      });
    } catch (error) {
      throw new Error('MCP: не удалось запустить «' + command + '»: ' + formatError(error));
    }
    if (this.proc && this.proc.pid) children.register(this.proc.pid, { command, label: 'mcp: ' + command });
    this.proc.stdout.setEncoding('utf8');
    this.proc.stdout.on('data', (chunk) => this.onData(chunk));
    this.proc.stderr.setEncoding('utf8');
    this.proc.stderr.on('data', () => {});
    this.proc.on('error', (error) => this.failAll(new Error('MCP: ' + formatError(error))));
    this.proc.on('exit', (code, signal) => {
      if (this.proc && this.proc.pid) children.unregister(this.proc.pid);
      if (!this.closed) this.failAll(new Error(`MCP-сервер завершился (code ${code}${signal ? ', signal ' + signal : ''}).`));
    });
    await this.request('initialize', {
      protocolVersion: '2024-11-05',
      capabilities: {},
      clientInfo: { name: 'Melon Harness', version: APP_VERSION }
    });
    this.notify('notifications/initialized', {});
  }

  onData(chunk) {
    this.buffer += chunk;
    if (this.buffer.length > 8 * 1024 * 1024) {
      this.buffer = '';
      this.failAll(new Error('MCP: слишком большой ответ сервера.'));
      return;
    }
    let newline;
    while ((newline = this.buffer.indexOf('\n')) !== -1) {
      const line = this.buffer.slice(0, newline).trim();
      this.buffer = this.buffer.slice(newline + 1);
      if (!line) continue;
      let message;
      try { message = JSON.parse(line); } catch { continue; }
      this.handleMessage(message);
    }
  }

  handleMessage(message) {
    if (!message || typeof message !== 'object') return;
    if (message.id != null && this.pending.has(message.id)) {
      const { resolve, reject, timer } = this.pending.get(message.id);
      this.pending.delete(message.id);
      clearTimeout(timer);
      if (message.error) reject(new Error(rpcErrorText(message.error)));
      else resolve(message.result || {});
    }
  }

  failAll(error) {
    for (const [id, entry] of this.pending) {
      clearTimeout(entry.timer);
      entry.reject(error);
      this.pending.delete(id);
    }
  }

  request(method, params, timeout = this.timeout) {
    return new Promise((resolve, reject) => {
      if (!this.proc || !this.proc.stdin.writable) {
        reject(new Error('MCP-сервер не запущен.'));
        return;
      }
      const id = this.nextId++;
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`MCP: таймаут ${method} (${Math.round(timeout / 1000)} с).`));
      }, timeout);
      this.pending.set(id, { resolve, reject, timer });
      try {
        this.proc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params: params || {} }) + '\n');
      } catch (error) {
        clearTimeout(timer);
        this.pending.delete(id);
        reject(error);
      }
    });
  }

  notify(method, params) {
    try {
      if (this.proc && this.proc.stdin.writable) {
        this.proc.stdin.write(JSON.stringify({ jsonrpc: '2.0', method, params: params || {} }) + '\n');
      }
    } catch {}
  }

  async listTools() {
    const result = await this.request('tools/list', {});
    return Array.isArray(result.tools) ? result.tools : [];
  }

  async listResources() {
    const result = await this.request('resources/list', {});
    return Array.isArray(result.resources) ? result.resources : [];
  }

  async listResourceTemplates() {
    const result = await this.request('resources/templates/list', {});
    return Array.isArray(result.resourceTemplates) ? result.resourceTemplates : [];
  }

  async listPrompts() {
    const result = await this.request('prompts/list', {});
    return Array.isArray(result.prompts) ? result.prompts : [];
  }

  async readResource(uri) {
    const result = await this.request('resources/read', { uri });
    const contents = Array.isArray(result.contents) ? result.contents : [];
    return contents.map((item) => item.text != null ? item.text : (item.blob != null ? `[blob ${item.mimeType || ''}]` : '')).join('\n');
  }

  async callTool(name, args) {
    const result = await this.request('tools/call', { name, arguments: args || {} });
    return formatContentResult(result, name);
  }

  close() {
    this.closed = true;
    this.failAll(new Error('MCP-сессия закрыта.'));
    if (this.proc) {
      if (this.proc.pid) children.unregister(this.proc.pid);
      try { this.proc.stdin.end(); } catch {}
      try { this.proc.kill('SIGTERM'); } catch {}
      const proc = this.proc;
      setTimeout(() => { try { if (!proc.killed) proc.kill('SIGKILL'); } catch {} }, 1500).unref?.();
      this.proc = null;
    }
  }
}

async function readBoundedText(response, maxBytes = 10 * 1024 * 1024) {
  if (!response.body) return '';
  const reader = response.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      total += value.byteLength;
      if (total > maxBytes) {
        try { await reader.cancel(); } catch {}
        throw new Error('MCP HTTP: ответ сервера слишком большой.');
      }
      chunks.push(Buffer.from(value));
    }
  } finally {
    try { reader.releaseLock(); } catch {}
  }
  return Buffer.concat(chunks).toString('utf8');
}

class HttpSession {
  constructor(server, timeoutMs) {
    this.server = server;
    this.timeout = timeoutMs;
    this.nextId = 1;
    this.sessionID = null;
  }

  async open() {
    // initialize on first request so headers can be negotiated lazily
  }

  async requestHeaders() {
    const headers = {
      'Content-Type': 'application/json',
      Accept: 'application/json, text/event-stream',
      'MCP-Protocol-Version': '2024-11-05'
    };
    const token = await resolveOAuthToken(this.server, this.timeout);
    if (token) headers.Authorization = 'Bearer ' + token;
    if (this.sessionID) headers['Mcp-Session-Id'] = this.sessionID;
    return headers;
  }

  async send(payload, expectResponse) {
    const url = this.server.url;
    if (!url) throw new Error('MCP: пустой URL HTTP-сервера.');
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeout);
    try {
      const response = await fetch(url, {
        method: 'POST',
        headers: await this.requestHeaders(),
        body: JSON.stringify(payload),
        signal: controller.signal
      });
      const sid = response.headers.get('mcp-session-id');
      if (sid) this.sessionID = sid;
      const text = await readBoundedText(response);
      if (!response.ok) throw new Error(`MCP HTTP ${response.status}: ${truncate(text, 300)}`);
      if (!expectResponse) return null;
      const contentType = (response.headers.get('content-type') || '').toLowerCase();
      let message = null;
      if (contentType.includes('text/event-stream')) {
        for (const line of text.split(/\r?\n/)) {
          if (!line.startsWith('data:')) continue;
          const payloadLine = line.slice(5).trim();
          if (!payloadLine) continue;
          try {
            const event = JSON.parse(payloadLine);
            if (event.id === payload.id) { message = event; break; }
          } catch {}
        }
      } else {
        try { message = JSON.parse(text); } catch { throw new Error('MCP HTTP: ответ не JSON.'); }
      }
      return message;
    } catch (error) {
      if (error && error.name === 'AbortError') throw new Error('MCP HTTP: таймаут запроса.');
      throw error;
    } finally {
      clearTimeout(timer);
    }
  }

  async request(method, params) {
    const body = { jsonrpc: '2.0', id: this.nextId++, method, params: params || {} };
    const message = await this.send(body, true);
    if (!message) throw new Error('MCP HTTP: пустой ответ.');
    if (message.error) throw new Error(rpcErrorText(message.error));
    return message.result || {};
  }

  async notify(method, params) {
    await this.send({ jsonrpc: '2.0', method, params: params || {} }, false);
  }

  async listTools() { const r = await this.request('tools/list', {}); return Array.isArray(r.tools) ? r.tools : []; }
  async listResources() { const r = await this.request('resources/list', {}); return Array.isArray(r.resources) ? r.resources : []; }
  async listResourceTemplates() { const r = await this.request('resources/templates/list', {}); return Array.isArray(r.resourceTemplates) ? r.resourceTemplates : []; }
  async listPrompts() { const r = await this.request('prompts/list', {}); return Array.isArray(r.prompts) ? r.prompts : []; }
  async readResource(uri) {
    const r = await this.request('resources/read', { uri });
    return (Array.isArray(r.contents) ? r.contents : []).map((item) => item.text != null ? item.text : (item.blob != null ? `[blob ${item.mimeType || ''}]` : '')).join('\n');
  }
  async callTool(name, args) {
    const r = await this.request('tools/call', { name, arguments: args || {} });
    return formatContentResult(r, name);
  }
  close() {}
}

class McpService {
  constructor(store) {
    this.store = store;
    this.pool = new Map();
    this.sessionTTL = 180000;
  }

  poolKey(server, defaultCWD) {
    const cwd = server.cwd || defaultCWD || '';
    return JSON.stringify([
      server.id, server.url || '', server.command || '', server.arguments || [],
      server.environment || null, cwd, server.token || '', server.oauth || null
    ]);
  }

  dropEntry(key) {
    const entry = this.pool.get(key);
    if (!entry) return;
    this.pool.delete(key);
    if (entry.timer) clearTimeout(entry.timer);
    try { entry.session.close(); } catch {}
  }

  armIdle(key, entry) {
    if (entry.timer) clearTimeout(entry.timer);
    entry.timer = setTimeout(() => {
      const current = this.pool.get(key);
      if (current === entry) this.dropEntry(key);
    }, this.sessionTTL);
    entry.timer.unref?.();
  }

  invalidate(serverID = null) {
    for (const [key, entry] of [...this.pool.entries()]) {
      if (serverID == null || entry.serverID === serverID) this.dropEntry(key);
    }
  }

  closeAll() {
    this.invalidate(null);
  }

  async acquireSession(server, timeout, defaultCWD) {
    const key = this.poolKey(server, defaultCWD);
    const existing = this.pool.get(key);
    if (existing && !existing.session.closed) {
      existing.lastUsed = Date.now();
      existing.session.timeout = timeout;
      this.armIdle(key, existing);
      return { session: existing.session, key };
    }
    if (existing) this.dropEntry(key);
    const session = server.url
      ? new HttpSession(server, timeout)
      : new StdioSession({ ...server, cwd: server.cwd || defaultCWD }, timeout);
    const entry = { session, key, serverID: server.id, lastUsed: Date.now(), timer: null };
    this.pool.set(key, entry);
    try {
      await session.open();
      if (server.url) {
        try {
          await session.request('initialize', {
            protocolVersion: '2024-11-05',
            capabilities: {},
            clientInfo: { name: 'Melon Harness', version: APP_VERSION }
          });
          await session.notify('notifications/initialized', {});
        } catch {}
      }
      this.armIdle(key, entry);
      return { session, key };
    } catch (error) {
      this.dropEntry(key);
      throw error;
    }
  }

  servers() {
    const local = this.store.readMCP();
    let bundled = [];
    try {
      const { BundleService } = require('./bundles');
      bundled = new BundleService(this.store).bundleServers();
    } catch {}
    const localIDs = new Set(local.map((s) => s.id));
    return [...local, ...bundled.filter((s) => s && s.id && !localIDs.has(s.id))];
  }

  validateServer(server) {
    const id = String(server.id || '').trim();
    if (!id) throw new Error('Укажите ID MCP-сервера.');
    const url = String(server.url || '').trim();
    const command = String(server.command || '').trim();
    if (!url && !command) throw new Error(`MCP «${id}»: укажите команду для stdio или URL для HTTP.`);
    if (url) {
      let parsed;
      try { parsed = new URL(url); } catch { throw new Error(`MCP «${id}»: некорректный URL.`); }
      if (!['http:', 'https:'].includes(parsed.protocol) || !parsed.host) throw new Error(`MCP «${id}»: некорректный URL.`);
    }
    if (server.oauth != null) {
      if (typeof server.oauth !== 'object' || Array.isArray(server.oauth)) throw new Error(`MCP «${id}»: oauth должен быть объектом.`);
      const tokenURL = String(server.oauth.token_url || '').trim();
      if (!tokenURL) throw new Error(`MCP «${id}»: oauth.token_url обязателен.`);
      let parsed;
      try { parsed = new URL(tokenURL); } catch { throw new Error(`MCP «${id}»: некорректный oauth.token_url.`); }
      if (!['http:', 'https:'].includes(parsed.protocol) || !parsed.host) throw new Error(`MCP «${id}»: некорректный oauth.token_url.`);
      if (!String(server.oauth.client_id || '').trim()) throw new Error(`MCP «${id}»: oauth.client_id обязателен.`);
    }
  }

  saveServer(server) {
    const raw = server && typeof server === 'object' ? server : {};
    const id = String(raw.id || '').trim();
    let environment = null;
    if (raw.environment && typeof raw.environment === 'object' && !Array.isArray(raw.environment)) {
      const entries = Object.entries(raw.environment);
      const clean = {};
      for (const [key, value] of entries) {
        const name = String(key).trim();
        if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(name)) {
          throw new Error(`MCP «${id || '?'}»: некорректное имя переменной окружения: ${name || '(пусто)'}`);
        }
        clean[name] = value == null ? '' : String(value);
      }
      if (Object.keys(clean).length) environment = clean;
    }
    const normalized = {
      id,
      name: String(raw.name || '').trim(),
      command: String(raw.command || '').trim(),
      arguments: Array.isArray(raw.arguments) && raw.arguments.length ? raw.arguments.map(String) : null,
      environment,
      cwd: String(raw.cwd || '').trim(),
      enabled: raw.enabled !== false,
      url: String(raw.url || '').trim(),
      token: String(raw.token || '').trim(),
      oauth: raw.oauth && typeof raw.oauth === 'object' && !Array.isArray(raw.oauth) ? {
        token_url: String(raw.oauth.token_url || raw.oauth.tokenURL || '').trim(),
        client_id: String(raw.oauth.client_id || raw.oauth.clientID || '').trim(),
        client_secret: String(raw.oauth.client_secret || raw.oauth.clientSecret || ''),
        scope: String(raw.oauth.scope || '').trim() || null
      } : null
    };
    this.validateServer(normalized);
    const servers = this.store.readMCP();
    const index = servers.findIndex((s) => s.id === normalized.id);
    if (index >= 0) {
      const oauthProvided = raw && Object.prototype.hasOwnProperty.call(raw, 'oauth');
      if (!oauthProvided && !normalized.oauth && servers[index].oauth) normalized.oauth = servers[index].oauth;
      servers[index] = normalized;
    }
    else servers.push(normalized);
    this.store.saveMCP(servers);
    this.invalidate(normalized.id);
    return normalized;
  }

  deleteServer(id) {
    const servers = this.store.readMCP().filter((s) => s.id !== id);
    this.store.saveMCP(servers);
    this.invalidate(id);
  }

  serverFor(raw) {
    const target = String(raw || '').trim();
    if (!target) throw new Error('Не указан server. Используйте mcp_list, чтобы увидеть серверы.');
    const all = this.servers();
    const found = all.find((s) => s.id === target)
      || all.find((s) => s.id.toLowerCase() === target.toLowerCase())
      || all.find((s) => (s.name || '').toLowerCase() === target.toLowerCase())
      || all.find((s) => (s.name || s.id).toLowerCase() === target.toLowerCase());
    if (!found) {
      const available = all.map((s) => s.id).join(', ');
      throw new Error(`MCP-сервер «${target}» не найден.` + (available ? ' Доступные: ' + available + '.' : ' mcp.json пуст.'));
    }
    return found;
  }

  async perform(server, operation, timeoutMs = 20000, defaultCWD = process.cwd()) {
    if (!server.enabled) throw new Error(`MCP-сервер «${server.id}» выключен (enabled: false).`);
    const timeout = Math.min(30000, Math.max(1000, Number(timeoutMs) || 20000));
    const runOnce = async () => {
      const { session, key } = await this.acquireSession(server, timeout, defaultCWD);
      try {
        switch (operation.type) {
          case 'tools': return { content: formatToolsFormat(await session.listTools(), server.id), isError: false };
          case 'call': {
            if (!String(operation.tool || '').trim()) throw new Error(`Не указан tool для mcp_call.`);
            const args = operation.arguments && typeof operation.arguments === 'object' ? operation.arguments : {};
            return await session.callTool(operation.tool.trim(), args);
          }
          case 'resources': return { content: formatResourcesFormat(await session.listResources(), server.id), isError: false };
          case 'resourceTemplates': return { content: formatResourceTemplatesFormat(await session.listResourceTemplates(), server.id), isError: false };
          case 'prompts': return { content: formatPromptsFormat(await session.listPrompts(), server.id), isError: false };
          case 'readResource': {
            if (!String(operation.uri || '').trim()) throw new Error('Не указан uri для mcp_read_resource.');
            return { content: truncate(await session.readResource(operation.uri.trim()), 28000), isError: false };
          }
          default: throw new Error('Неизвестная операция MCP.');
        }
      } catch (error) {
        const entry = this.pool.get(key);
        if (entry && entry.session === session) this.dropEntry(key);
        throw error;
      }
    };
    try {
      return await runOnce();
    } catch (error) {
      // Validation/config errors never start a session; a crashed stdio session
      // is re-created once (HTTP sessions keep no process state).
      if (server.url || /не указан|неизвестная операция/i.test(formatError(error))) throw error;
      return await runOnce();
    }
  }

  importServers(candidates) {
    const existing = this.servers();
    const existingIDs = new Set(existing.map((s) => s.id));
    const summary = { added: 0, skipped: 0, errors: [] };
    for (const candidate of candidates) {
      if (existingIDs.has(candidate.id)) { summary.skipped++; continue; }
      try {
        this.saveServer(candidate);
        existingIDs.add(candidate.id);
        summary.added++;
      } catch (error) {
        summary.errors.push(`${candidate.id}: ${formatError(error)}`);
      }
    }
    summary.message = `Импортировано MCP-серверов: ${summary.added}`
      + (summary.skipped ? ` · уже были: ${summary.skipped}` : '')
      + (summary.errors.length ? ` · ошибок: ${summary.errors.length}` : '');
    return summary;
  }

  importCodex(file = codexConfigPath()) {
    const expanded = expandTilde(file);
    if (!fs.existsSync(expanded)) throw new Error('Файл конфигурации Codex не найден: ' + expanded);
    return this.importServers(parseCodexTOML(fs.readFileSync(expanded, 'utf8')));
  }

  importClaude(file = claudeConfigPath()) {
    const expanded = expandTilde(file);
    if (!fs.existsSync(expanded)) throw new Error('Файл конфигурации Claude не найден: ' + expanded);
    return this.importServers(parseClaudeJSON(fs.readFileSync(expanded, 'utf8')));
  }
}

module.exports = {
  McpService, CONNECTOR_PRESETS, connectorServer, parseCodexTOML, parseClaudeJSON,
  formatToolsFormat, formatResourcesFormat, formatResourceTemplatesFormat,
  formatPromptsFormat, formatContentResult, codexConfigPath, claudeConfigPath,
  StdioSession, HttpSession
};
