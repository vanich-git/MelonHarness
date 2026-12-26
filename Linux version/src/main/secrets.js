'use strict';

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { ensureDir, readJSON } = require('./util');

/// Stores secrets in libsecret (`secret-tool`) when available and falls back
/// to a private 0600 `secrets.json` next to harness.json otherwise.
class SecretStore {
  constructor(home) {
    this.home = home;
    this.file = path.join(home, 'secrets.json');
    this.memory = new Map();
    this.secretTool = null;
    const fallback = readJSON(this.file, null);
    if (fallback && typeof fallback === 'object' && !Array.isArray(fallback)) {
      for (const [key, value] of Object.entries(fallback)) {
        if (typeof value === 'string') this.memory.set(key, value);
      }
    }
  }

  reload() {
    this.memory.clear();
    const fallback = readJSON(this.file, null);
    if (fallback && typeof fallback === 'object' && !Array.isArray(fallback)) {
      for (const [key, value] of Object.entries(fallback)) {
        if (typeof value === 'string') this.memory.set(key, value);
      }
    }
  }

  backend() {
    if (this.secretTool !== null) return this.secretTool;
    if (process.platform !== 'linux') {
      this.secretTool = false;
      return false;
    }
    try {
      // A lookup is the most reliable probe: exit 0/1 means the keyring is
      // reachable (found / not found), ENOENT means libsecret is absent.
      const lookup = spawnSync('secret-tool', ['lookup', 'service', 'melon-harness', 'key', '__probe__'], { encoding: 'utf8', timeout: 1500 });
      if (lookup.error) {
        this.secretTool = false;
      } else {
        const stderr = String(lookup.stderr || '');
        this.secretTool = lookup.status === 0 || (lookup.status === 1 && !/dbus|cannot autolaunch|no such file/i.test(stderr));
      }
    } catch {
      this.secretTool = false;
    }
    return this.secretTool;
  }

  persistFallback() {
    try {
      ensureDir(this.home);
      const data = {};
      for (const [key, value] of this.memory) data[key] = value;
      fs.writeFileSync(this.file, JSON.stringify(data, null, 2) + '\n', { encoding: 'utf8', mode: 0o600 });
      try { fs.chmodSync(this.file, 0o600); } catch {}
    } catch {}
  }

  get(key) {
    if (this.backend()) {
      const res = spawnSync('secret-tool', ['lookup', 'service', 'melon-harness', 'key', key], { encoding: 'utf8', timeout: 2500 });
      if (!res.error && res.status === 0) {
        const value = String(res.stdout || '').replace(/\n$/, '');
        this.memory.set(key, value);
        return value;
      }
      return this.memory.get(key) || '';
    }
    return this.memory.get(key) || '';
  }

  set(key, value) {
    const text = String(value == null ? '' : value);
    if (!text) {
      this.memory.delete(key);
      if (this.backend()) {
        try { spawnSync('secret-tool', ['clear', 'service', 'melon-harness', 'key', key], { timeout: 2500 }); } catch {}
      } else this.persistFallback();
      return;
    }
    this.memory.set(key, text);
    if (this.backend()) {
      const res = spawnSync('secret-tool', ['store', '--label', `Melon Harness: ${key}`, 'service', 'melon-harness', 'key', key], {
        input: text,
        encoding: 'utf8',
        timeout: 2500
      });
      if (res.error || res.status !== 0) this.persistFallback();
    } else {
      this.persistFallback();
    }
  }

  keys(prefix = '') {
    return [...this.memory.keys()].filter((key) => !prefix || key.startsWith(prefix));
  }

  deletePrefix(prefix) {
    for (const key of this.keys(prefix)) this.set(key, '');
  }
}

module.exports = { SecretStore };
