'use strict';

const http = require('http');
const os = require('os');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { readJSON, writeJSON, formatError, truncate } = require('./util');
const { APP_VERSION } = require('./store');

function localAddress() {
  const nets = os.networkInterfaces();
  for (const name of Object.keys(nets)) {
    for (const iface of nets[name] || []) {
      if (iface && iface.family === 'IPv4' && !iface.internal) return iface.address;
    }
  }
  return '127.0.0.1';
}

function newToken(hexLength = 16) {
  return crypto.randomBytes(16).toString('hex').slice(0, hexLength);
}

class RemoteConnectionService {
  constructor(store, options = {}) {
    this.store = store;
    this.file = path.join(store.home, 'remote.json');
    this.onMessage = options.onMessage || (() => {});
    this.onPair = options.onPair || (() => {});
    this.statusProvider = options.statusProvider || (() => ({}));
    this.server = null;
    this.port = null;
    this.error = null;
    this.lastActivity = null;
    this.data = readJSON(this.file, null);
    if (!this.data || typeof this.data !== 'object') this.data = {};
    if (!this.data.token) this.data.token = newToken(16);
    if (!Array.isArray(this.data.devices)) this.data.devices = [];
    this.save();
  }

  save() {
    try { writeJSON(this.file, this.data, 0o600); } catch {}
  }

  status() {
    const host = localAddress();
    const address = this.port ? `http://${host}:${this.port}` : null;
    return {
      running: !!this.server && !!this.listening,
      port: this.port,
      address,
      token: this.data.token,
      pairURL: address ? `${address}/?token=${this.data.token}` : null,
      devices: this.data.devices.map((d) => ({ id: d.id, name: d.name, createdAt: d.createdAt, lastSeenAt: d.lastSeenAt || null })),
      error: this.error,
      lastActivity: this.lastActivity
    };
  }

  regenerateToken() {
    this.data.token = newToken(16);
    this.save();
    return this.status();
  }

  pairDevice(rawName) {
    const name = truncate(String(rawName || '').trim() || 'Устройство', 60);
    const device = { id: crypto.randomUUID ? crypto.randomUUID() : newToken(16), name, token: newToken(20), createdAt: new Date().toISOString(), lastSeenAt: null };
    this.data.devices.push(device);
    this.save();
    return device;
  }

  revokeDevice(id) {
    this.data.devices = this.data.devices.filter((d) => d.id !== id);
    this.save();
    return this.status();
  }

  start(port = 0) {
    if (this.server) return Promise.resolve(this.status());
    this.error = null;
    this.listening = false;
    return new Promise((resolve) => {
      const server = http.createServer((req, res) => this.handle(req, res));
      this.server = server;
      let settled = false;
      const finish = () => {
        if (settled) return;
        settled = true;
        resolve(this.status());
      };
      server.on('error', (error) => {
        this.error = 'Сервер не запустился: ' + formatError(error);
        this.server = null;
        this.port = null;
        this.listening = false;
        finish();
      });
      server.on('listening', () => {
        const address = server.address();
        this.port = address && address.port ? address.port : null;
        this.listening = true;
        this.error = null;
        finish();
      });
      try {
        server.listen(Number(port) || 0, '0.0.0.0');
      } catch (error) {
        this.error = 'Не удалось открыть порт: ' + formatError(error);
        this.server = null;
        this.port = null;
        this.listening = false;
        finish();
      }
    });
  }

  stop() {
    if (this.server) {
      try { this.server.close(); } catch {}
    }
    this.server = null;
    this.listening = false;
    this.port = null;
    return this.status();
  }

  toggle() {
    return this.server ? Promise.resolve(this.stop()) : this.start();
  }

  authorized(token) {
    if (!token) return false;
    const valid = [this.data.token, ...this.data.devices.map((d) => d.token)];
    return valid.some((item) => item && item === token);
  }

  send(res, status, contentType, body) {
    const buffer = Buffer.isBuffer(body) ? body : Buffer.from(String(body), 'utf8');
    res.writeHead(status, {
      'Content-Type': contentType,
      'Content-Length': buffer.length,
      'Cache-Control': 'no-store',
      Connection: 'close'
    });
    res.end(buffer);
  }

  handle(req, res) {
    let chunks = [];
    let size = 0;
    let tooLarge = false;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > 262144) { tooLarge = true; return; }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (tooLarge) { this.send(res, 413, 'text/plain; charset=utf-8', 'Payload Too Large'); return; }
      const body = Buffer.concat(chunks).toString('utf8');
      let parsedURL;
      try { parsedURL = new URL(req.url || '/', 'http://localhost'); } catch { this.send(res, 400, 'text/plain; charset=utf-8', 'Bad Request'); return; }
      const pathname = parsedURL.pathname;
      const query = parsedURL.searchParams;
      const headerToken = (req.headers['x-melon-token'] || '').toString() || (req.headers.authorization || '').toString().replace(/^Bearer\s+/i, '');
      const provided = query.get('token') || headerToken;
      const authorized = this.authorized(provided);
      this.lastActivity = `${req.method} ${pathname}`;
      if (pathname === '/' && req.method === 'GET') {
        this.send(res, 200, 'text/html; charset=utf-8', landingPage(this.statusProvider() || {}, this.status()));
        return;
      }
      if (!authorized) {
        this.send(res, 401, 'application/json; charset=utf-8', JSON.stringify({ ok: false, error: 'unauthorized' }));
        return;
      }
      const device = this.data.devices.find((d) => d.token === provided);
      if (device) { device.lastSeenAt = new Date().toISOString(); this.save(); }
      if (pathname === '/api/status' && req.method === 'GET') {
        const status = { ...(this.statusProvider() || {}), app: 'Melon Harness', version: APP_VERSION, remote: 'local' };
        this.send(res, 200, 'application/json; charset=utf-8', JSON.stringify(status));
        return;
      }
      if (pathname === '/api/message' && req.method === 'POST') {
        let text = '';
        try {
          const object = JSON.parse(body || '{}');
          if (object && typeof object.text === 'string') text = object.text;
        } catch {}
        if (!text && query.get('text')) text = query.get('text');
        if (!text && body && body.includes('text=')) {
          try { text = new URLSearchParams(body).get('text') || ''; } catch {}
        }
        const trimmed = text.trim();
        if (!trimmed) {
          this.send(res, 400, 'application/json; charset=utf-8', JSON.stringify({ ok: false, error: 'empty text' }));
          return;
        }
        try {
          this.onMessage(trimmed);
          this.send(res, 200, 'application/json; charset=utf-8', JSON.stringify({ ok: true }));
        } catch (error) {
          this.send(res, 503, 'application/json; charset=utf-8', JSON.stringify({ ok: false, error: formatError(error) }));
        }
        return;
      }
      if (pathname === '/api/pair' && req.method === 'POST') {
        let name = 'Устройство';
        try {
          const object = JSON.parse(body || '{}');
          if (object && typeof object.name === 'string' && object.name.trim()) name = object.name.trim();
        } catch {}
        const paired = this.pairDevice(name);
        try { this.onPair(paired.name); } catch {}
        this.send(res, 200, 'application/json; charset=utf-8', JSON.stringify({ ok: true, deviceId: paired.id, token: paired.token, name: paired.name }));
        return;
      }
      this.send(res, 404, 'text/plain; charset=utf-8', 'Not Found');
    });
  }

  close() {
    this.stop();
  }
}

function escapeHTML(text) {
  return String(text ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

function landingPage(status, remote) {
  return `<!doctype html><html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Melon Harness · Remote</title>
<style>
body{font-family:system-ui,-apple-system,sans-serif;background:#212121;color:#e5e5e5;margin:0;padding:24px}
.card{max-width:560px;margin:0 auto;background:#282828;border:1px solid #3a3a3a;border-radius:18px;padding:20px}
h1{font-size:20px;margin:0 0 4px} .muted{color:#a2a2a2;font-size:13px}
textarea{width:100%;min-height:96px;box-sizing:border-box;margin-top:14px;padding:10px;border-radius:12px;border:1px solid #4a4a4a;background:#1d1d1d;color:#e5e5e5;font:14px inherit}
button{margin-top:10px;padding:8px 16px;border-radius:999px;border:0;background:#ffda6c;color:#211c11;font-weight:600;cursor:pointer}
.pill{display:inline-block;margin-top:8px;padding:3px 9px;border-radius:999px;border:1px solid #4a4a4a;font-size:12px;color:#bbbbbb}
#out{margin-top:10px;font-size:13px;color:#8be5ae}
</style></head><body><div class="card">
<h1>Melon Harness</h1><div class="muted">Версия ${escapeHTML(APP_VERSION)} · удалённое подключение</div>
<div class="pill">Чат: ${escapeHTML(status.thread || 'Новый чат')}${status.model ? ' · модель: ' + escapeHTML(status.model) : ''}</div>
<p class="muted">Отправьте сообщение в открытый чат на этом компьютере.</p>
<textarea id="text" placeholder="Сообщение агенту…"></textarea><br>
<button onclick="sendMsg()">Отправить</button><div id="out"></div></div>
<script>
const token = new URLSearchParams(location.search).get('token') || '';
async function sendMsg(){
  const text = document.getElementById('text').value.trim();
  if(!text) return;
  const r = await fetch('/api/message',{method:'POST',headers:{'Content-Type':'application/json','X-Melon-Token':token},body:JSON.stringify({text})});
  const j = await r.json().catch(()=>({}));
  document.getElementById('out').textContent = j.ok ? 'Отправлено' : ('Ошибка: ' + (j.error || r.status));
  if(j.ok) document.getElementById('text').value = '';
}
</script></body></html>`;
}

module.exports = { RemoteConnectionService, localAddress, landingPage };
