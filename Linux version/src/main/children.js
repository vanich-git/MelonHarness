'use strict';

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

let registryFile = null;
const active = new Map();

function configure(home) {
  if (!home) return;
  registryFile = path.join(home, 'children.json');
}

function persist() {
  if (!registryFile) return;
  try {
    fs.mkdirSync(path.dirname(registryFile), { recursive: true, mode: 0o700 });
    fs.writeFileSync(registryFile, JSON.stringify([...active.values()], null, 2) + '\n', { encoding: 'utf8', mode: 0o600 });
  } catch {}
}

function register(pid, meta = {}) {
  if (!pid) return;
  active.set(pid, {
    pid,
    command: String(meta.command || ''),
    label: String(meta.label || meta.command || ''),
    startedAt: Date.now()
  });
  persist();
}

function unregister(pid) {
  if (!pid || !active.has(pid)) return;
  active.delete(pid);
  persist();
}

function isAlive(pid) {
  try { process.kill(pid, 0); return true; } catch { return false; }
}

function commandForPid(pid) {
  try {
    if (process.platform === 'linux') {
      return fs.readFileSync(`/proc/${pid}/cmdline`, 'utf8').replace(/\0/g, ' ').trim();
    }
  } catch {}
  try {
    const res = spawnSync('ps', ['-p', String(pid), '-o', 'command='], { encoding: 'utf8', timeout: 2000 });
    return String(res.stdout || '').trim();
  } catch { return ''; }
}

function killPid(pid, signal = 'SIGTERM') {
  if (!pid) return;
  try { process.kill(-pid, signal); return; } catch {}
  try { process.kill(pid, signal); } catch {}
}

function killAllSync() {
  for (const pid of [...active.keys()]) killPid(pid, 'SIGKILL');
  active.clear();
  persist();
}

async function killAll(graceMs = 250) {
  const pids = [...active.keys()];
  if (!pids.length) { persist(); return 0; }
  for (const pid of pids) killPid(pid, 'SIGTERM');
  if (graceMs > 0) await new Promise((resolve) => setTimeout(resolve, graceMs));
  for (const pid of pids) {
    if (isAlive(pid)) killPid(pid, 'SIGKILL');
  }
  active.clear();
  persist();
  return pids.length;
}

function cleanupStale(home) {
  const file = registryFile || (home ? path.join(home, 'children.json') : '');
  if (!file || !fs.existsSync(file)) return 0;
  let entries = [];
  try { entries = JSON.parse(fs.readFileSync(file, 'utf8')); } catch { entries = []; }
  let killed = 0;
  for (const entry of Array.isArray(entries) ? entries : []) {
    const pid = Number(entry && entry.pid);
    if (!Number.isInteger(pid) || pid <= 0) continue;
    if (!isAlive(pid)) continue;
    const cmd = commandForPid(pid);
    const expected = String(entry.command || entry.label || '').split(/\s+/)[0];
    if (expected && cmd && !cmd.includes(expected)) continue;
    killPid(pid, 'SIGKILL');
    killed++;
  }
  try { fs.rmSync(file, { force: true }); } catch {}
  return killed;
}

function activeCount() {
  return active.size;
}

module.exports = { configure, register, unregister, killAll, killAllSync, cleanupStale, isAlive, activeCount, registryPath: () => registryFile };
