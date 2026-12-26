'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { spawn } = require('child_process');
const children = require('./children');

function uuid() {
  return crypto.randomUUID ? crypto.randomUUID() : crypto.randomBytes(16).toString('hex');
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function clamp(value, min, max) {
  return Math.min(max, Math.max(min, value));
}

function truncate(text, limit = 2000) {
  const s = String(text ?? '');
  if (s.length <= limit) return s;
  return s.slice(0, Math.max(0, limit - 1)) + '…';
}

function cleanOneLine(text) {
  return String(text ?? '').replace(/\s+/g, ' ').trim();
}

function ensureDir(dir, mode = 0o700) {
  fs.mkdirSync(dir, { recursive: true, mode });
}

function runProcess(executable, args, options = {}) {
  return new Promise((resolve) => {
    const detached = process.platform !== 'win32' && options.detached !== false;
    const child = spawn(executable, args, {
      cwd: options.cwd,
      env: options.env || process.env,
      stdio: ['ignore', 'pipe', 'pipe'],
      detached
    });
    let stdout = '';
    let stderr = '';
    let done = false;
    let timedOut = false;
    let error = null;
    const limit = Number(options.maxBuffer) || 4 * 1024 * 1024;
    if (child.pid) children.register(child.pid, { command: executable, label: executable + ' ' + (args || []).slice(0, 3).join(' ') });
    const killChild = (signal) => {
      try {
        if (detached && child.pid) process.kill(-child.pid, signal);
        else child.kill(signal);
      } catch {
        try { child.kill(signal); } catch {}
      }
    };
    const finish = (status) => {
      if (done) return;
      done = true;
      if (timer) clearTimeout(timer);
      if (child.pid) children.unregister(child.pid);
      if (options.signal) { try { options.signal.removeEventListener('abort', onAbort); } catch {} }
      resolve({ status: status == null ? -1 : status, stdout, stderr, timedOut, error });
    };
    const onAbort = () => { killChild('SIGTERM'); setTimeout(() => { try { if (child.pid) killChild('SIGKILL'); } catch {} }, 1000).unref?.(); };
    let timer = null;
    timer = options.timeout ? setTimeout(() => { timedOut = true; onAbort(); }, Number(options.timeout)) : null;
    if (options.signal) {
      if (options.signal.aborted) { finish(-1); return; }
      options.signal.addEventListener('abort', onAbort, { once: true });
    }
    child.stdout.on('data', (chunk) => { if (stdout.length < limit) stdout += chunk.toString('utf8'); });
    child.stderr.on('data', (chunk) => { if (stderr.length < limit) stderr += chunk.toString('utf8'); });
    child.on('error', (err) => { error = err; finish(-1); });
    child.on('close', (code) => finish(code == null ? -1 : code));
  });
}

function readJSON(file, fallback) {
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch {
    return fallback;
  }
}

function writeText(file, data, mode = 0o600) {
  ensureDir(path.dirname(file));
  const tmp = file + '.' + process.pid + '.' + Date.now() + '.tmp';
  fs.writeFileSync(tmp, data, { encoding: 'utf8', mode });
  try {
    fs.renameSync(tmp, file);
  } catch (err) {
    try { fs.unlinkSync(tmp); } catch {}
    throw err;
  }
  try { fs.chmodSync(file, mode); } catch {}
}

function writeJSON(file, value, mode = 0o600) {
  writeText(file, JSON.stringify(value, null, 2) + '\n', mode);
}

function expandTilde(input) {
  const raw = String(input ?? '');
  if (raw === '~') return os.homedir();
  if (raw.startsWith('~/')) return path.join(os.homedir(), raw.slice(2));
  return raw;
}

function realForExisting(p) {
  let current = path.resolve(p);
  const tail = [];
  while (!fs.existsSync(current)) {
    const parent = path.dirname(current);
    if (parent === current) break;
    tail.unshift(path.basename(current));
    current = parent;
  }
  let real = current;
  try { real = fs.realpathSync(current); } catch {}
  return tail.length ? path.join(real, ...tail) : real;
}

/**
 * Resolves a user path relative to the workspace root and rejects escapes
 * (`../`, absolute paths outside in workspace-write mode, symlinks outside).
 */
function resolveInside(root, input, allowOutside = false) {
  const raw = String(input ?? '').trim();
  if (!raw) throw new Error('Пустой путь.');
  const expanded = expandTilde(raw);
  const rootPath = root ? path.resolve(root) : process.cwd();
  const rootReal = realForExisting(rootPath);
  const candidate = path.isAbsolute(expanded) ? path.resolve(expanded) : path.resolve(rootReal, expanded);
  const normalized = realForExisting(candidate);
  if (allowOutside) return normalized;
  const rel = path.relative(rootReal, normalized);
  if (rel === '' || (!rel.startsWith('..') && !path.isAbsolute(rel))) return normalized;
  throw new Error(`Путь вне рабочей папки: ${raw}`);
}

function relativeToRoot(root, file) {
  try {
    return path.relative(path.resolve(root), path.resolve(file)) || path.basename(file);
  } catch {
    return file;
  }
}

function formatError(error) {
  if (error == null) return 'Неизвестная ошибка';
  if (typeof error === 'string') return error;
  if (error.message) return error.message;
  try { return JSON.stringify(error); } catch { return String(error); }
}

function normalizeBaseURL(raw) {
  let value = String(raw || '').trim();
  if (!value) throw new Error('Пустой Base URL. Пример: https://api.melon.su/v1');
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(value) && !/^https?:\/\//i.test(value)) {
    throw new Error('Base URL должен начинаться с https:// или http://');
  }
  if (!/^https?:\/\//i.test(value)) value = 'https://' + value;
  let url;
  try { url = new URL(value); } catch { throw new Error('Некорректный Base URL: ' + raw); }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') {
    throw new Error('Base URL должен начинаться с https:// или http://');
  }
  value = value.replace(/\/+$/, '');
  return value;
}

function isImagePath(file) {
  return ['.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.tiff', '.tif', '.heic', '.svg'].includes(path.extname(file).toLowerCase());
}

function fileExtension(file) {
  return path.extname(file).toLowerCase().replace(/^\./, '');
}

function shortDate(iso) {
  const date = iso ? new Date(iso) : new Date();
  if (Number.isNaN(date.getTime())) return '';
  const diff = Date.now() - date.getTime();
  if (diff < 60000) return 'сейчас';
  if (diff < 3600000) return `${Math.floor(diff / 60000)} мин`;
  if (diff < 86400000) return `${Math.floor(diff / 3600000)} ч`;
  return date.toLocaleDateString('ru-RU', { day: 'numeric', month: 'short' });
}

function bytes(value) {
  const n = Number(value) || 0;
  if (n < 1024) return `${n} Б`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} КБ`;
  if (n < 1024 * 1024 * 1024) return `${(n / 1024 / 1024).toFixed(1)} МБ`;
  return `${(n / 1024 / 1024 / 1024).toFixed(2)} ГБ`;
}

function stripAnsi(text) {
  return String(text ?? '')
    .replace(/\u001B\[[0-9;?]*[ -/]*[@-~]/g, '')
    .replace(/\u001B\][^\u0007\u001B]*(?:\u0007|\u001B\\)/g, '')
    .replace(/\r\n/g, '\n')
    .replace(/\r/g, '');
}

function htmlToText(html) {
  return String(html ?? '')
    .replace(/<script[\s\S]*?<\/script>/gi, ' ')
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<noscript[\s\S]*?<\/noscript>/gi, ' ')
    .replace(/<!--[\s\S]*?-->/g, ' ')
    .replace(/<\/(p|div|li|tr|h[1-6]|section|article|header|footer|table)>/gi, '\n')
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;|&apos;/gi, "'")
    .replace(/[ \t]+/g, ' ')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

function safeJSONParse(text, fallback = null) {
  try { return JSON.parse(text); } catch { return fallback; }
}

module.exports = {
  uuid, sleep, clamp, truncate, cleanOneLine, ensureDir, readJSON, writeJSON, writeText,
  expandTilde, resolveInside, realForExisting, relativeToRoot, formatError,
  normalizeBaseURL, isImagePath, fileExtension, shortDate, bytes, stripAnsi,
  htmlToText, safeJSONParse, runProcess
};
