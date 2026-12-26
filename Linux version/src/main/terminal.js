'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const children = require('./children');
const { spawn } = require('child_process');
const { StringDecoder } = require('string_decoder');
const { uuid, stripAnsi, formatError, truncate } = require('./util');

function signalProcessGroup(session, signal) {
  if (!session || !session.proc) return;
  const proc = session.proc;
  try {
    if (proc.pid) process.kill(-proc.pid, signal);
    else proc.kill(signal);
  } catch {
    try { proc.kill(signal); } catch {}
  }
}

class TerminalSession {
  constructor({ id, title, cwd }) {
    this.id = id || uuid();
    this.title = title || 'Терминал';
    this.cwd = cwd;
    this.output = '';
    this.createdAt = new Date().toISOString();
    this.proc = null;
    this.exited = false;
    this.exitCode = null;
  }

  info() {
    return {
      id: this.id,
      title: this.title,
      cwd: this.cwd,
      running: !!this.proc && !this.exited,
      createdAt: this.createdAt
    };
  }
}

class TerminalManager {
  constructor({ onOutput, onUpdate } = {}) {
    this.sessions = new Map();
    this.onOutput = onOutput || (() => {});
    this.onUpdate = onUpdate || (() => {});
  }

  list() {
    return [...this.sessions.values()].map((s) => s.info());
  }

  get(id) {
    return this.sessions.get(id) || null;
  }

  open(cwd, title) {
    const dir = cwd && fs.existsSync(cwd) ? cwd : os.homedir();
    const session = new TerminalSession({ title: title || `Терминал ${this.sessions.size + 1}`, cwd: dir });
    let proc;
    if (process.platform === 'linux') {
      proc = spawn('script', ['-q', '-f', '-e', '-c', '/bin/bash --noprofile --norc', '/dev/null'], {
        cwd: dir,
        env: { ...process.env, TERM: 'xterm-256color', PS1: '' },
        stdio: ['pipe', 'pipe', 'pipe'],
        detached: true
      });
    } else {
      proc = spawn('script', ['-q', '/dev/null', '/bin/bash', '--noprofile', '--norc'], {
        cwd: dir,
        env: { ...process.env, TERM: 'xterm-256color', PS1: '' },
        stdio: ['pipe', 'pipe', 'pipe'],
        detached: true
      });
    }
    session.proc = proc;
    if (proc && proc.pid) children.register(proc.pid, { command: 'script', label: 'pty: ' + dir });
    const onData = (chunk) => {
      const text = stripAnsi(String(chunk || ''));
      if (!text) return;
      session.output += text;
      if (session.output.length > 400000) session.output = session.output.slice(-300000);
      this.onOutput({ id: session.id, chunk: text });
    };
    const stdoutDecoder = new StringDecoder('utf8');
    const stderrDecoder = new StringDecoder('utf8');
    proc.stdin.on('error', () => {});
    proc.stdout.on('data', (chunk) => onData(stdoutDecoder.write(chunk)));
    proc.stderr.on('data', (chunk) => onData(stderrDecoder.write(chunk)));
    proc.on('exit', (code) => {
      if (proc.pid) children.unregister(proc.pid);
      onData(stdoutDecoder.end());
      onData(stderrDecoder.end());
      session.exited = true;
      session.exitCode = code;
      if (this.sessions.get(session.id) === session) this.onUpdate(session.info());
    });
    proc.on('error', (error) => {
      session.exited = true;
      session.exitCode = -1;
      const line = `\nОшибка терминала: ${formatError(error)}\n`;
      session.output += line;
      this.onOutput({ id: session.id, chunk: line });
      if (this.sessions.get(session.id) === session) this.onUpdate(session.info());
    });
    this.sessions.set(session.id, session);
    this.onUpdate(session.info());
    return session;
  }

  write(id, text, appendNewline = true) {
    const session = this.sessions.get(id);
    if (!session || !session.proc || session.exited) throw new Error('Терминал не запущен.');
    const payload = appendNewline && !text.endsWith('\n') ? text + '\n' : text;
    session.proc.stdin.write(payload);
    return session.info();
  }

  sendRaw(id, text) {
    return this.write(id, text, false);
  }

  signal(id, name) {
    const session = this.sessions.get(id);
    if (!session || !session.proc || session.exited) throw new Error('Терминал не запущен.');
    const upper = String(name || '').trim().toUpperCase();
    if (upper === 'INT' || upper === 'SIGINT') {
      try { session.proc.stdin.write('\x03'); } catch {}
      return 'Сигнал SIGINT отправлен.';
    }
    if (upper === 'TERM' || upper === 'SIGTERM') {
      signalProcessGroup(session, 'SIGTERM');
      return 'Сигнал SIGTERM отправлен.';
    }
    if (upper === 'KILL' || upper === 'SIGKILL') {
      signalProcessGroup(session, 'SIGKILL');
      return 'Сигнал SIGKILL отправлен.';
    }
    throw new Error('Поддерживаются сигналы INT, TERM, KILL.');
  }

  read(id) {
    const session = this.sessions.get(id);
    if (!session) throw new Error('Терминал не найден: ' + id);
    return stripAnsi(session.output);
  }

  close(id) {
    const session = this.sessions.get(id);
    if (!session) return false;
    this.sessions.delete(id);
    if (session.proc && !session.exited) {
      signalProcessGroup(session, 'SIGHUP');
      const timer = setTimeout(() => {
        if (!session.exited) signalProcessGroup(session, 'SIGKILL');
      }, 1000);
      timer.unref?.();
    }
    this.onUpdate({ id, closed: true });
    return true;
  }

  closeAll() {
    for (const id of [...this.sessions.keys()]) this.close(id);
  }
}

module.exports = { TerminalManager };
