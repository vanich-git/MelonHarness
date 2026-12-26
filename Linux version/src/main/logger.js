'use strict';

const fs = require('fs');
const path = require('path');

let logDir = null;
let logFile = null;
let installed = false;
const MAX_BYTES = 5 * 1024 * 1024;
const MAX_FILES = 3;

function configure(home) {
  if (!home) return;
  logDir = path.join(home, 'logs');
  logFile = path.join(logDir, 'melon-harness.log');
  try {
    fs.mkdirSync(logDir, { recursive: true, mode: 0o700 });
    try { fs.chmodSync(logDir, 0o700); } catch {}
  } catch {}
}

function rotateIfNeeded() {
  try {
    const stat = fs.statSync(logFile);
    if (stat.size < MAX_BYTES) return;
    for (let index = MAX_FILES; index >= 1; index--) {
      const src = index === 1 ? logFile : `${logFile}.${index - 1}`;
      const dst = `${logFile}.${index}`;
      if (!fs.existsSync(src)) continue;
      try { fs.rmSync(dst, { force: true }); } catch {}
      try { fs.renameSync(src, dst); } catch {}
    }
  } catch {}
}

function log(level, message, meta = null) {
  if (!logFile) return;
  try {
    rotateIfNeeded();
    let extra = '';
    if (meta != null) {
      try { extra = ' ' + (typeof meta === 'string' ? meta : JSON.stringify(meta)); } catch { extra = ' ' + String(meta); }
    }
    const line = `${new Date().toISOString()} [${String(level || 'info').toUpperCase()}] ${String(message ?? '')}${extra}\n`;
    fs.appendFileSync(logFile, line, { encoding: 'utf8', mode: 0o600 });
  } catch {}
}

function tail(maxLines = 40) {
  if (!logFile || !fs.existsSync(logFile)) return '(журнал пуст)';
  try {
    const lines = fs.readFileSync(logFile, 'utf8').split(/\r?\n/).filter(Boolean);
    return lines.slice(-Math.max(1, maxLines)).join('\n') || '(журнал пуст)';
  } catch {
    return '(журнал недоступен)';
  }
}

function logPath() {
  return logFile;
}

function installGlobalHandlers() {
  if (installed) return;
  installed = true;
  process.on('uncaughtException', (error) => {
    log('error', 'uncaughtException: ' + (error && error.stack || error));
  });
  process.on('unhandledRejection', (reason) => {
    log('error', 'unhandledRejection: ' + (reason && reason.stack || reason));
  });
}

module.exports = { configure, log, tail, logPath, installGlobalHandlers, MAX_BYTES, MAX_FILES };
