'use strict';

const fs = require('fs');
const path = require('path');
const children = require('./children');
const { spawn } = require('child_process');
const { formatError, stripAnsi } = require('./util');

const MAX_OUTPUT = 220000;
const LOCAL_URL_RE = /https?:\/\/(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1?\])(?::\d+)?(?:\/[^\s"'<>]*)?/i;

function packageManager(root) {
  if (fs.existsSync(path.join(root, 'pnpm-lock.yaml'))) return 'pnpm';
  if (fs.existsSync(path.join(root, 'yarn.lock'))) return 'yarn';
  if (fs.existsSync(path.join(root, 'bun.lockb')) || fs.existsSync(path.join(root, 'bun.lock'))) return 'bun';
  return 'npm';
}

function suggestRunCommand(workspace) {
  const root = path.resolve(String(workspace || ''));
  const exists = (name) => fs.existsSync(path.join(root, name));
  if (exists('package.json')) {
    try {
      const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
      const scripts = pkg && typeof pkg === 'object' && pkg.scripts && typeof pkg.scripts === 'object' ? pkg.scripts : {};
      for (const script of ['dev', 'start', 'serve', 'develop']) {
        if (scripts[script] == null) continue;
        const manager = packageManager(root);
        if (manager === 'pnpm') return `pnpm ${script}`;
        if (manager === 'yarn') return `yarn ${script}`;
        if (manager === 'bun') return `bun run ${script}`;
        return `npm run ${script}`;
      }
    } catch {}
  }
  if (exists('Package.swift')) return 'swift run';
  if (exists('Cargo.toml')) return 'cargo run';
  if (exists('go.mod')) return 'go run .';
  if (exists('docker-compose.yml') || exists('docker-compose.yaml') || exists('compose.yml') || exists('compose.yaml')) return 'docker compose up';
  if (exists('manage.py')) return 'python3 manage.py runserver';
  if (exists('index.html')) return 'python3 -m http.server 8080';
  if (exists('main.py')) return 'python3 main.py';
  return '';
}

function sanitizeRunOutput(raw) {
  let text = String(raw ?? '').replace(/\r\n/g, '\n');
  if (text.includes('\r')) {
    text = text.split('\n').map((line) => (line.includes('\r') ? line.split('\r').pop() : line)).join('\n');
  }
  return stripAnsi(text);
}

function detectLocalURL(output) {
  const window = String(output || '').slice(-32000);
  const match = window.match(LOCAL_URL_RE);
  if (!match) return null;
  let url = match[0];
  while (url && '.,;:)]}"\''.includes(url[url.length - 1])) url = url.slice(0, -1);
  url = url
    .replace('//0.0.0.0', '//localhost')
    .replace('[::]', 'localhost')
    .replace('[::1]', 'localhost');
  return url || null;
}

class RunManager {
  constructor({ onOutput, onState, onURL } = {}) {
    this.onOutput = onOutput || (() => {});
    this.onState = onState || (() => {});
    this.onURL = onURL || (() => {});
    this.proc = null;
    this.running = false;
    this.command = '';
    this.cwd = '';
    this.projectName = '';
    this.output = '';
    this.exitCode = null;
    this.startedAt = null;
    this.detectedURL = null;
    this.generation = 0;
    this.killTimer = null;
    this.stopping = false;
  }

  status() {
    return {
      running: this.running,
      command: this.command,
      cwd: this.cwd,
      projectName: this.projectName,
      output: this.output,
      exitCode: this.exitCode,
      startedAt: this.startedAt,
      detectedURL: this.detectedURL
    };
  }

  emitState() {
    this.onState(this.status());
  }

  append(chunk) {
    const clean = sanitizeRunOutput(chunk);
    if (!clean) return;
    this.output += clean;
    if (this.output.length > MAX_OUTPUT) {
      this.output = '… [начало вывода скрыто]\n' + this.output.slice(-(MAX_OUTPUT - 40000));
    }
    this.onOutput(clean);
    if (!this.detectedURL) {
      const url = detectLocalURL(this.output);
      if (url) {
        this.detectedURL = url;
        this.emitState();
        this.onURL(url);
      }
    }
  }

  start(rawCommand, cwd, meta = {}) {
    const command = String(rawCommand || '').trim();
    if (!command) throw new Error('Не указана команда запуска.');
    const dir = path.resolve(String(cwd || ''));
    if (!fs.existsSync(dir) || !fs.statSync(dir).isDirectory()) throw new Error('Папка проекта не найдена: ' + dir);
    if (this.proc) {
      const previous = this.proc;
      this.generation++;
      if (this.killTimer) { clearTimeout(this.killTimer); this.killTimer = null; }
      try { if (previous.pid) process.kill(-previous.pid, 'SIGKILL'); else previous.kill('SIGKILL'); } catch { try { previous.kill('SIGKILL'); } catch {} }
      this.proc = null;
    }
    this.generation++;
    const token = this.generation;
    this.command = command;
    this.cwd = dir;
    this.projectName = String(meta.projectName || '');
    this.output = '';
    this.exitCode = null;
    this.startedAt = new Date().toISOString();
    this.detectedURL = null;
    this.stopping = false;
    this.running = true;
    let child;
    try {
      child = spawn('/bin/bash', ['-lc', command], {
        cwd: dir,
        env: {
          ...process.env,
          TERM: 'xterm-256color',
          FORCE_COLOR: '1',
          PYTHONUNBUFFERED: '1'
        },
        stdio: ['ignore', 'pipe', 'pipe'],
        detached: true
      });
    } catch (error) {
      this.running = false;
      this.exitCode = -1;
      this.output = 'Не удалось запустить команду: ' + formatError(error) + '\n';
      this.onOutput(this.output);
      this.emitState();
      return this.status();
    }
    this.proc = child;
    if (child.pid) children.register(child.pid, { command: 'bash', label: 'run: ' + command.slice(0, 60) });
    child.stdout.on('data', (chunk) => { if (this.generation === token) this.append(chunk.toString('utf8')); });
    child.stderr.on('data', (chunk) => { if (this.generation === token) this.append(chunk.toString('utf8')); });
    child.on('error', (error) => {
      if (this.generation !== token) return;
      this.append('\nНе удалось запустить команду: ' + formatError(error) + '\n');
      this.finish(-1, token);
    });
    child.on('exit', (code) => {
      if (this.generation !== token) return;
      this.finish(code == null ? -1 : code, token);
    });
    this.emitState();
    return this.status();
  }

  finish(code, token) {
    if (this.generation !== token || !this.running) return;
    this.running = false;
    this.exitCode = code;
    if (this.proc && this.proc.pid) children.unregister(this.proc.pid);
    this.proc = null;
    if (this.killTimer) { clearTimeout(this.killTimer); this.killTimer = null; }
    this.append(`\n[процесс завершён · код ${code}]\n`);
    this.emitState();
  }

  stop() {
    if (!this.proc || !this.running) return this.status();
    if (!this.stopping) {
      this.stopping = true;
      this.append('\n… остановка процесса…\n');
    }
    const child = this.proc;
    const signal = (name) => {
      try { if (child.pid) process.kill(-child.pid, name); else child.kill(name); }
      catch { try { child.kill(name); } catch {} }
    };
    signal('SIGTERM');
    if (this.killTimer) clearTimeout(this.killTimer);
    this.killTimer = setTimeout(() => {
      this.killTimer = null;
      if (this.proc === child && this.running) {
        signal('SIGKILL');
        this.finish(-1, this.generation);
      }
    }, 1200);
    this.killTimer.unref?.();
    return this.status();
  }

  close() {
    this.generation++;
    if (this.killTimer) { clearTimeout(this.killTimer); this.killTimer = null; }
    const child = this.proc;
    if (child && child.pid) {
      try { process.kill(-child.pid, 'SIGKILL'); } catch { try { child.kill('SIGKILL'); } catch {} }
    }
    this.proc = null;
    this.running = false;
    this.stopping = false;
  }
}

module.exports = { RunManager, suggestRunCommand, sanitizeRunOutput, detectLocalURL, LOCAL_URL_RE };
