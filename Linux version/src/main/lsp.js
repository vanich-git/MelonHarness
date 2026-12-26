'use strict';

const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');
const children = require('./children');
const { readJSON, expandTilde, formatError, truncate, fileExtension } = require('./util');

function normalizeExtension(value) {
  return String(value || '').trim().toLowerCase().replace(/^\./, '');
}

function normalizeServer(raw) {
  const id = String(raw && raw.id || '').trim();
  if (!id) throw new Error('LSP: у сервера не указан id.');
  const command = String(raw && raw.command || '').trim();
  if (!command) throw new Error(`LSP «${id}»: не указана command.`);
  const args = raw.arguments != null ? raw.arguments : (raw.args != null ? raw.args : []);
  if (!Array.isArray(args)) throw new Error(`LSP «${id}»: arguments должны быть массивом.`);
  const env = raw.environment != null ? raw.environment : (raw.env != null ? raw.env : null);
  if (env != null && (typeof env !== 'object' || Array.isArray(env))) throw new Error(`LSP «${id}»: environment должен быть объектом.`);
  const extensions = Array.isArray(raw.extensions) ? raw.extensions.map(normalizeExtension).filter(Boolean) : [];
  return {
    id,
    extensions,
    command,
    arguments: args.map(String),
    environment: env ? Object.fromEntries(Object.entries(env).map(([k, v]) => [String(k), String(v)])) : null,
    cwd: String(raw.cwd || '').trim()
  };
}

function parseLspConfig(raw) {
  if (!raw || typeof raw !== 'object') return [];
  const list = Array.isArray(raw.servers) ? raw.servers : (Array.isArray(raw) ? raw : []);
  const seen = new Set();
  const servers = [];
  for (const entry of list) {
    const server = normalizeServer(entry);
    if (seen.has(server.id)) continue;
    seen.add(server.id);
    servers.push(server);
  }
  return servers;
}

function pathToFileURL(file) {
  const resolved = path.resolve(file).split(path.sep).map((part) => encodeURIComponent(part)).join('/');
  return 'file://' + (resolved.startsWith('/') ? resolved : '/' + resolved);
}

class LspSession {
  constructor(server, root, timeoutMs = 10000) {
    this.server = server;
    this.root = path.resolve(root || process.cwd());
    this.timeout = Math.min(30000, Math.max(500, Number(timeoutMs) || 10000));
    this.proc = null;
    this.nextId = 1;
    this.buffer = Buffer.alloc(0);
    this.pending = new Map();
    this.notifications = [];
    this.closed = false;
    this.stderr = '';
    this.waiters = [];
    this.documents = new Map();
  }

  async open() {
    const cwd = this.server.cwd ? expandTilde(this.server.cwd) : this.root;
    try {
      this.proc = spawn(this.server.command, this.server.arguments, {
        cwd: fs.existsSync(cwd) ? cwd : this.root,
        env: { ...process.env, ...(this.server.environment || {}) },
        stdio: ['pipe', 'pipe', 'pipe']
      });
    } catch (error) {
      throw new Error(`LSP «${this.server.id}» не запустился (${this.server.command}): ${formatError(error)}`);
    }
    if (this.proc && this.proc.pid) children.register(this.proc.pid, { command: this.server.command, label: 'lsp: ' + this.server.command });
    this.proc.stdout.on('data', (chunk) => this.onData(chunk));
    this.proc.stderr.on('data', (chunk) => {
      if (this.stderr.length < 4000) this.stderr += chunk.toString('utf8');
    });
    this.proc.on('error', (error) => this.failAll(new Error(`LSP «${this.server.id}» не запустился (${this.server.command}): ${formatError(error)}`)));
    this.proc.on('exit', (code, signal) => {
      if (this.proc && this.proc.pid) children.unregister(this.proc.pid);
      if (!this.closed) {
        const detail = truncate(this.stderr.trim() || `code ${code}${signal ? ', ' + signal : ''}`, 300);
        this.failAll(new Error(`LSP «${this.server.id}» завершился: ${detail}`));
      }
    });
    try {
      await this.request('initialize', {
        processId: process.pid,
        rootUri: pathToFileURL(this.root),
        workspaceFolders: [{ uri: pathToFileURL(this.root), name: path.basename(this.root) }],
        capabilities: {
          textDocument: {
            synchronization: { didOpen: true },
            hover: { contentFormat: ['markdown', 'plaintext'] },
            definition: {},
            references: {},
            implementation: {},
            documentSymbol: {},
            completion: {}
          }
        }
      });
      this.notify('initialized', {});
    } catch (error) {
      this.close();
      throw error;
    }
  }

  onData(chunk) {
    this.buffer = Buffer.concat([this.buffer, Buffer.from(chunk)]);
    while (true) {
      const headerEnd = this.buffer.indexOf('\r\n\r\n');
      if (headerEnd === -1) break;
      const header = this.buffer.slice(0, headerEnd).toString('utf8');
      const match = header.match(/content-length:\s*(\d+)/i);
      if (!match) {
        this.buffer = this.buffer.slice(headerEnd + 4);
        continue;
      }
      const length = parseInt(match[1], 10);
      const start = headerEnd + 4;
      if (this.buffer.length < start + length) break;
      const body = this.buffer.slice(start, start + length).toString('utf8');
      this.buffer = this.buffer.slice(start + length);
      let message;
      try { message = JSON.parse(body); } catch { continue; }
      this.handleMessage(message);
    }
  }

  handleMessage(message) {
    if (!message || typeof message !== 'object') return;
    if (message.id != null && this.pending.has(message.id)) {
      const entry = this.pending.get(message.id);
      this.pending.delete(message.id);
      clearTimeout(entry.timer);
      if (message.error) entry.reject(new Error(message.error.message || JSON.stringify(message.error)));
      else entry.resolve(message.result == null ? null : message.result);
      return;
    }
    if (message.method && message.id == null) {
      this.notifications.push(message);
      const waiters = this.waiters.splice(0);
      for (const waiter of waiters) waiter();
    }
  }

  failAll(error) {
    for (const [id, entry] of this.pending) {
      clearTimeout(entry.timer);
      entry.reject(error);
      this.pending.delete(id);
    }
    const waiters = this.waiters.splice(0);
    for (const waiter of waiters) waiter();
  }

  writeMessage(message) {
    if (!this.proc || !this.proc.stdin.writable || this.closed) throw new Error(`LSP «${this.server.id}» не запущен.`);
    const body = Buffer.from(JSON.stringify(message), 'utf8');
    this.proc.stdin.write(`Content-Length: ${body.length}\r\n\r\n`);
    this.proc.stdin.write(body);
  }

  request(method, params, timeout = this.timeout) {
    return new Promise((resolve, reject) => {
      if (!this.proc || this.closed) { reject(new Error(`LSP «${this.server.id}» не запущен.`)); return; }
      const id = this.nextId++;
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`LSP «${this.server.id}»: таймаут ${method} (${Math.round(timeout / 1000)} с).`));
      }, timeout);
      this.pending.set(id, { resolve, reject, timer });
      try {
        this.writeMessage({ jsonrpc: '2.0', id, method, params: params || {} });
      } catch (error) {
        clearTimeout(timer);
        this.pending.delete(id);
        reject(error);
      }
    });
  }

  notify(method, params) {
    try { this.writeMessage({ jsonrpc: '2.0', method, params: params || {} }); } catch {}
  }

  didOpen(file, text) {
    const uri = pathToFileURL(file);
    const languageId = fileExtension(file) || 'plaintext';
    // Drop stale diagnostics of this document before updating its text.
    this.notifications = this.notifications.filter((note) => !(
      note.method === 'textDocument/publishDiagnostics'
      && note.params && note.params.uri === uri
    ));
    const previous = this.documents.get(uri);
    if (previous) {
      const version = previous + 1;
      this.documents.set(uri, version);
      this.notify('textDocument/didChange', {
        textDocument: { uri, version },
        contentChanges: [{ text }]
      });
    } else {
      this.documents.set(uri, 1);
      this.notify('textDocument/didOpen', { textDocument: { uri, languageId, version: 1, text } });
    }
    return uri;
  }

  waitForNotification(predicate, timeout) {
    const existing = this.notifications.findIndex(predicate);
    if (existing >= 0) return Promise.resolve(this.notifications.splice(existing, 1)[0]);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const index = this.waiters.indexOf(check);
        if (index >= 0) this.waiters.splice(index, 1);
        reject(new Error(`LSP «${this.server.id}» не прислал ответ вовремя.`));
      }, timeout);
      const check = () => {
        const index = this.notifications.findIndex(predicate);
        if (index < 0) return;
        clearTimeout(timer);
        resolve(this.notifications.splice(index, 1)[0]);
      };
      this.waiters.push(check);
    });
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    this.failAll(new Error(`LSP «${this.server.id}» закрыт.`));
    if (this.proc) {
      if (this.proc.pid) children.unregister(this.proc.pid);
      try { this.proc.stdin.end(); } catch {}
      try { this.proc.kill('SIGTERM'); } catch {}
      const proc = this.proc;
      setTimeout(() => { try { if (!proc.killed) proc.kill('SIGKILL'); } catch {} }, 1200).unref?.();
      this.proc = null;
    }
  }
}

function formatPosition(item) {
  const uri = item.uri || item.targetUri || '';
  const range = item.range || item.targetRange || item.targetSelectionRange || {};
  const start = range.start || {};
  return `${uri.replace(/^file:\/\//, '')}:${Number(start.line || 0) + 1}:${Number(start.character || 0) + 1}`;
}

function hoverText(contents) {
  if (!contents) return '';
  if (typeof contents === 'string') return contents;
  if (Array.isArray(contents)) {
    return contents.map((item) => hoverText(item)).filter(Boolean).join('\n');
  }
  if (typeof contents === 'object') {
    if (typeof contents.value === 'string') return contents.value;
    if (typeof contents.language === 'string') return '[' + contents.language + ']';
  }
  return '';
}

class LspService {
  constructor(store) {
    this.store = store;
    this.pool = new Map();
    this.sessionTTL = 180000;
  }

  poolKey(server, root) {
    return JSON.stringify([
      server.id, server.command, server.arguments || [], server.environment || null,
      server.cwd || '', path.resolve(root || process.cwd())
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

  async acquireSession(server, root, timeout) {
    const key = this.poolKey(server, root);
    const existing = this.pool.get(key);
    if (existing && !existing.session.closed) {
      existing.session.timeout = timeout;
      this.armIdle(key, existing);
      return { session: existing.session, key };
    }
    if (existing) this.dropEntry(key);
    const session = new LspSession(server, root, timeout);
    const entry = { session, key, serverID: server.id, timer: null };
    this.pool.set(key, entry);
    try {
      await session.open();
      this.armIdle(key, entry);
      return { session, key };
    } catch (error) {
      this.dropEntry(key);
      throw error;
    }
  }

  servers() {
    return parseLspConfig(readJSON(this.store.lspFile, { servers: [] }));
  }

  serverForFile(filePath, requestedId) {
    const servers = this.servers();
    if (requestedId) {
      const found = servers.find((s) => s.id.toLowerCase() === String(requestedId).toLowerCase());
      if (!found) throw new Error(`LSP-сервер «${requestedId}» не найден в lsp.json.`);
      return found;
    }
    const ext = fileExtension(filePath);
    const matched = servers.find((s) => s.extensions.includes(ext));
    if (matched) return matched;
    if (servers.length === 1 && !servers[0].extensions.length) return servers[0];
    throw new Error(`Для файла .${ext || '?'} не настроен LSP-сервер в lsp.json.`);
  }

  async withSession(filePath, options, fn) {
    const server = this.serverForFile(filePath, options.server);
    const root = options.root || process.cwd();
    const timeout = Math.min(30000, Math.max(500, Number(options.timeoutMs) || 10000));
    const runOnce = async () => {
      const { session, key } = await this.acquireSession(server, root, timeout);
      try {
        const text = fs.readFileSync(filePath, 'utf8');
        const uri = session.didOpen(filePath, text);
        this.armIdle(key, this.pool.get(key));
        return await fn(session, uri, timeout);
      } catch (error) {
        const entry = this.pool.get(key);
        if (entry && entry.session === session) this.dropEntry(key);
        throw error;
      }
    };
    try {
      return await runOnce();
    } catch (error) {
      // A dead language server is restarted once; validation errors are not
      // retried because they are thrown before acquireSession.
      if (/не настроен|не найден|не указана|должны быть|должен быть/i.test(formatError(error))) throw error;
      return await runOnce();
    }
  }

  async diagnostics(filePath, options = {}) {
    return this.withSession(filePath, options, async (session, uri, timeout) => {
      try {
        const notification = await session.waitForNotification(
          (msg) => msg.method === 'textDocument/publishDiagnostics' && msg.params && msg.params.uri === uri,
          Math.min(timeout, 8000)
        );
        return Array.isArray(notification.params.diagnostics) ? notification.params.diagnostics : [];
      } catch {
        return [];
      }
    });
  }

  async hover(filePath, line, character, options = {}) {
    return this.withSession(filePath, options, async (session, uri) => {
      const result = await session.request('textDocument/hover', {
        textDocument: { uri },
        position: { line: Math.max(0, Number(line) - 1), character: Math.max(0, Number(character) - 1) }
      });
      return hoverText(result && result.contents);
    });
  }

  async definition(filePath, line, character, options = {}) {
    return this.withSession(filePath, options, async (session, uri) => {
      const result = await session.request('textDocument/definition', {
        textDocument: { uri },
        position: { line: Math.max(0, Number(line) - 1), character: Math.max(0, Number(character) - 1) }
      });
      const items = Array.isArray(result) ? result : (result ? [result] : []);
      return items.filter((item) => item && typeof item === 'object');
    });
  }

  async symbols(filePath, options = {}) {
    return this.withSession(filePath, options, async (session, uri) => {
      const result = await session.request('textDocument/documentSymbol', { textDocument: { uri } });
      return Array.isArray(result) ? result : [];
    });
  }

  async completion(filePath, line, character, options = {}) {
    return this.withSession(filePath, options, async (session, uri) => {
      const result = await session.request('textDocument/completion', {
        textDocument: { uri },
        position: { line: Math.max(0, Number(line) - 1), character: Math.max(0, Number(character) - 1) }
      });
      if (Array.isArray(result)) return result;
      if (result && Array.isArray(result.items)) return result.items;
      return [];
    });
  }

  async navigation(operation, filePath, line, character, options = {}) {
    return this.withSession(filePath, options, async (session, uri, timeout) => {
      const position = { line: Math.max(0, Number(line) - 1), character: Math.max(0, Number(character) - 1) };
      if (operation === 'hover') {
        const result = await session.request('textDocument/hover', { textDocument: { uri }, position });
        return hoverText(result && result.contents);
      }
      const method = operation === 'findReferences'
        ? 'textDocument/references'
        : (operation === 'goToImplementation' ? 'textDocument/implementation' : 'textDocument/definition');
      const params = { textDocument: { uri }, position };
      if (operation === 'findReferences') params.context = { includeDeclaration: true };
      const result = await session.request(method, params, timeout);
      const items = Array.isArray(result) ? result : (result ? [result] : []);
      return items.filter((item) => item && typeof item === 'object');
    });
  }
}

module.exports = { LspService, LspSession, parseLspConfig, normalizeServer, pathToFileURL };
