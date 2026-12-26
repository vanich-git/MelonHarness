'use strict';

const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
const crypto = require('crypto');
const { formatError, readJSON, writeJSON, uuid, truncate, runProcess } = require('./util');
const { APP_VERSION } = require('./store');

const BUNDLE_ID_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/;

function readZipEntries(buffer) {
  const entries = [];
  let eocd = -1;
  for (let i = buffer.length - 22; i >= Math.max(0, buffer.length - 65558); i--) {
    if (buffer.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error('ZIP: не найден центральный каталог.');
  const total = buffer.readUInt16LE(eocd + 10);
  const centralOffset = buffer.readUInt32LE(eocd + 16);
  let offset = centralOffset;
  for (let i = 0; i < total; i++) {
    if (offset + 46 > buffer.length || buffer.readUInt32LE(offset) !== 0x02014b50) break;
    const method = buffer.readUInt16LE(offset + 10);
    const compressedSize = buffer.readUInt32LE(offset + 20);
    const uncompressedSize = buffer.readUInt32LE(offset + 24);
    const nameLength = buffer.readUInt16LE(offset + 28);
    const extraLength = buffer.readUInt16LE(offset + 30);
    const commentLength = buffer.readUInt16LE(offset + 32);
    const localOffset = buffer.readUInt32LE(offset + 42);
    const name = buffer.slice(offset + 46, offset + 46 + nameLength).toString('utf8');
    offset += 46 + nameLength + extraLength + commentLength;
    entries.push({ name, method, compressedSize, uncompressedSize, localOffset });
  }
  return entries;
}

function extractZipBuffer(buffer, destination, limits = {}) {
  const maxEntries = limits.maxEntries || 5000;
  const maxBytes = limits.maxBytes || 100 * 1024 * 1024;
  const entries = readZipEntries(buffer);
  if (entries.length > maxEntries) throw new Error('ZIP: слишком много файлов.');
  let total = 0;
  const root = path.resolve(destination);
  for (const entry of entries) {
    const rawName = entry.name.replace(/\\/g, '/');
    if (rawName.endsWith('/')) continue;
    const normalized = path.posix.normalize(rawName).replace(/^\/+/, '');
    if (!normalized || normalized === '.' || normalized.startsWith('..') || normalized.includes('/../')) {
      throw new Error('ZIP: недопустимый путь ' + entry.name);
    }
    const local = entry.localOffset;
    if (local + 30 > buffer.length || buffer.readUInt32LE(local) !== 0x04034b50) throw new Error('ZIP: повреждён локальный заголовок.');
    const nameLength = buffer.readUInt16LE(local + 26);
    const extraLength = buffer.readUInt16LE(local + 28);
    const dataStart = local + 30 + nameLength + extraLength;
    const compressed = buffer.slice(dataStart, dataStart + entry.compressedSize);
    let data;
    if (entry.method === 0) data = compressed;
    else if (entry.method === 8) {
      const remaining = Math.max(1, maxBytes - total);
      try {
        data = zlib.inflateRawSync(compressed, { maxOutputLength: remaining });
      } catch (error) {
        if (error && /maxOutputLength|buffer|larger/i.test(String(error.message || ''))) throw new Error('ZIP: слишком большой распакованный размер.');
        throw error;
      }
    }
    else throw new Error('ZIP: неподдерживаемый метод сжатия ' + entry.method);
    if (entry.uncompressedSize && data.length !== entry.uncompressedSize) {
      throw new Error('ZIP: размер файла не совпал для ' + entry.name);
    }
    total += data.length;
    if (total > maxBytes) throw new Error('ZIP: слишком большой распакованный размер.');
    const target = path.resolve(root, normalized);
    const rel = path.relative(root, target);
    if (rel.startsWith('..') || path.isAbsolute(rel)) throw new Error('ZIP: путь вне папки распаковки.');
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, data, { mode: 0o644 });
  }
}

function createZipBuffer(files) {
  // Minimal stored-only ZIP writer used by tests and local bundle packaging.
  const chunks = [];
  const central = [];
  let offset = 0;
  for (const [name, content] of Object.entries(files)) {
    const nameBuf = Buffer.from(name.replace(/\\/g, '/'), 'utf8');
    const data = Buffer.isBuffer(content) ? content : Buffer.from(String(content), 'utf8');
    const crc = zlib.crc32(data) >>> 0;
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6);
    local.writeUInt16LE(0, 8);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(data.length, 18);
    local.writeUInt32LE(data.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    chunks.push(local, nameBuf, data);
    const cd = Buffer.alloc(46);
    cd.writeUInt32LE(0x02014b50, 0);
    cd.writeUInt16LE(20, 4);
    cd.writeUInt16LE(20, 6);
    cd.writeUInt16LE(0x0800, 8);
    cd.writeUInt16LE(0, 10);
    cd.writeUInt32LE(crc, 16);
    cd.writeUInt32LE(data.length, 20);
    cd.writeUInt32LE(data.length, 24);
    cd.writeUInt16LE(nameBuf.length, 28);
    cd.writeUInt32LE(offset, 42);
    central.push(cd, nameBuf);
    offset += local.length + nameBuf.length + data.length;
  }
  const centralBuf = Buffer.concat(central);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(Object.keys(files).length, 8);
  eocd.writeUInt16LE(Object.keys(files).length, 10);
  eocd.writeUInt32LE(centralBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);
  return Buffer.concat([...chunks, centralBuf, eocd]);
}

function normalizeBundleManifest(raw) {
  if (!raw || typeof raw !== 'object') throw new Error('bundle.json: пустой или повреждённый.');
  const id = String(raw.id || '').trim();
  if (!BUNDLE_ID_RE.test(id) || id === 'melon-core') {
    throw new Error('bundle.json: некорректный id (латиница, цифры, . _ -, не melon-core).');
  }
  const title = String(raw.title || id).trim();
  const version = String(raw.version || '1.0.0').trim();
  const mcpServers = [];
  const source = raw.mcpServers;
  if (Array.isArray(source)) {
    for (const item of source) {
      if (!item || typeof item !== 'object') continue;
      const entry = { ...item };
      entry.id = String(entry.id || entry.name || '').trim();
      if (entry.id) mcpServers.push(entry);
    }
  } else if (source && typeof source === 'object') {
    for (const [key, item] of Object.entries(source)) {
      if (!item || typeof item !== 'object') continue;
      mcpServers.push({ ...item, id: String(item.id || key).trim() });
    }
  }
  if (!mcpServers.length) throw new Error('bundle.json: mcpServers должен содержать хотя бы один сервер.');
  for (const server of mcpServers) {
    if (!server.command && !server.url) throw new Error(`bundle.json: сервер «${server.id}» без command или url.`);
  }
  return {
    id,
    title: truncate(title, 120),
    description: String(raw.description || '').trim().slice(0, 500),
    version: String(version).slice(0, 40),
    schema: raw.schema || 1,
    mcpServers
  };
}

class BundleService {
  constructor(store) {
    this.store = store;
  }

  bundlesDir() {
    fs.mkdirSync(this.store.bundlesDir, { recursive: true, mode: 0o700 });
    return this.store.bundlesDir;
  }

  list() {
    const dir = this.bundlesDir();
    const result = [{ id: 'melon-core', title: 'Melon Core', version: APP_VERSION, builtin: true, valid: true, mcpServers: [], path: dir }];
    let names = [];
    try { names = fs.readdirSync(dir).filter((n) => !n.startsWith('.')); } catch {}
    for (const name of names.sort()) {
      const folder = path.join(dir, name);
      let stat;
      try { stat = fs.statSync(folder); } catch { continue; }
      if (!stat.isDirectory()) continue;
      const raw = readJSON(path.join(folder, 'bundle.json'), null);
      try {
        const manifest = normalizeBundleManifest(raw);
        result.push({ ...manifest, builtin: false, valid: true, path: folder });
      } catch (error) {
        result.push({ id: name, title: name, version: '?', builtin: false, valid: false, error: formatError(error), mcpServers: [], path: folder });
      }
    }
    return result;
  }

  bundleServers() {
    const disabled = new Set((this.store.state && this.store.state.config && this.store.state.config.disabledBundles) || []);
    const servers = [];
    for (const bundle of this.list()) {
      if (bundle.builtin || !bundle.valid || disabled.has(bundle.id)) continue;
      for (const raw of bundle.mcpServers) {
        const entry = { ...raw };
        const baseID = String(entry.id || 'server');
        entry.id = `${bundle.id}/${baseID}`;
        entry.name = entry.name || `${bundle.title} · ${baseID}`;
        entry.bundleID = bundle.id;
        entry.readOnly = true;
        if (entry.args && !entry.arguments) entry.arguments = entry.args;
        if (entry.env && !entry.environment) entry.environment = entry.env;
        if (entry.command == null) entry.command = '';
        if (entry.url == null) entry.url = '';
        if (entry.arguments && !Array.isArray(entry.arguments)) entry.arguments = null;
        if (entry.enabled === undefined) entry.enabled = true;
        servers.push(entry);
      }
    }
    return servers;
  }

  installFromDirectory(sourceDir, manifestOverride) {
    const stat = fs.statSync(sourceDir);
    if (!stat.isDirectory()) throw new Error('Источник бандла не является папкой.');
    const rawManifest = manifestOverride || readJSON(path.join(sourceDir, 'bundle.json'), null);
    const manifest = normalizeBundleManifest(rawManifest);
    const dir = this.bundlesDir();
    const target = path.join(dir, manifest.id);
    const temp = path.join(dir, '.tmp-' + manifest.id + '-' + uuid().slice(0, 8));
    const backup = path.join(dir, '.old-' + manifest.id + '-' + uuid().slice(0, 8));
    try {
      fs.cpSync(sourceDir, temp, {
        recursive: true,
        dereference: true,
        filter: (src) => {
          const base = path.basename(src);
          return base !== 'node_modules' && base !== '.git' && !base.startsWith('._') && base !== '.DS_Store';
        }
      });
      fs.writeFileSync(path.join(temp, 'bundle.json'), JSON.stringify(manifest, null, 2) + '\n', { mode: 0o600 });
      if (fs.existsSync(target)) fs.renameSync(target, backup);
      try {
        fs.renameSync(temp, target);
      } catch (error) {
        if (fs.existsSync(backup) && !fs.existsSync(target)) fs.renameSync(backup, target);
        throw error;
      }
      try { fs.rmSync(backup, { recursive: true, force: true }); } catch {}
    } catch (error) {
      try { fs.rmSync(temp, { recursive: true, force: true }); } catch {}
      throw error;
    }
    return `Бандл «${manifest.title}» (${manifest.id}) v${manifest.version} установлен · MCP-серверов: ${manifest.mcpServers.length} · путь: ${target}`;
  }

  async install({ source, path: localPath, url, git, sha256 } = {}) {
    const kind = String(source || '').trim();
    if (kind && /\.zip$/i.test(kind) && fs.existsSync(kind)) return this.installFromPath(kind, sha256);
    if (kind && fs.existsSync(kind)) return this.installFromDirectory(kind);
    if (localPath && fs.existsSync(localPath)) return this.installFromPath(localPath, sha256);
    if (git || (kind && (/^git\+https?:/i.test(kind) || /^https?:\/\/.*\.git$/i.test(kind) || /^https:\/\/github\.com\/[^/]+\/[^/]+\/?$/i.test(kind)))) {
      return this.installFromGit(git || kind);
    }
    if (url || (kind && /^https?:\/\//i.test(kind))) return this.installFromURL(url || kind, sha256);
    throw new Error('install_bundle: укажите папку, zip, git URL или https-ссылку на zip.');
  }

  installFromPath(target, sha256) {
    const stat = fs.statSync(target);
    if (stat.isDirectory()) return this.installFromDirectory(target);
    if (!/\.zip$/i.test(target)) throw new Error('install_bundle: файл должен быть .zip или папкой.');
    const buffer = fs.readFileSync(target);
    if (sha256 && crypto.createHash('sha256').update(buffer).digest('hex').toLowerCase() !== String(sha256).toLowerCase()) {
      throw new Error('install_bundle: SHA-256 архива не совпал.');
    }
    return this.installFromZipBuffer(buffer);
  }

  installFromZipBuffer(buffer) {
    const dir = this.bundlesDir();
    const temp = path.join(dir, '.tmp-zip-' + uuid().slice(0, 8));
    try {
      fs.mkdirSync(temp, { recursive: true, mode: 0o700 });
      extractZipBuffer(buffer, temp);
      let root = temp;
      if (!fs.existsSync(path.join(root, 'bundle.json'))) {
        const entries = fs.readdirSync(temp, { withFileTypes: true }).filter((e) => !e.name.startsWith('.') && e.name !== '__MACOSX');
        if (entries.length === 1 && entries[0].isDirectory()) root = path.join(temp, entries[0].name);
      }
      if (!fs.existsSync(path.join(root, 'bundle.json'))) throw new Error('В архиве нет bundle.json.');
      const message = this.installFromDirectory(root);
      return message;
    } finally {
      try { fs.rmSync(temp, { recursive: true, force: true }); } catch {}
    }
  }

  async installFromURL(rawURL, sha256) {
    let parsed;
    try { parsed = new URL(rawURL); } catch { throw new Error('install_bundle: некорректный URL.'); }
    if (parsed.protocol !== 'https:') throw new Error('install_bundle: URL должен быть https.');
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 30000);
    let response;
    let buffer;
    try {
      response = await fetch(parsed.href, { headers: { 'User-Agent': `MelonHarness-Linux/${APP_VERSION}` }, redirect: 'follow', signal: controller.signal });
      if (!response.ok) throw new Error('install_bundle: HTTP ' + response.status);
      if (response.url) {
        const finalURL = new URL(response.url);
        if (finalURL.protocol !== 'https:') throw new Error('install_bundle: редирект ушёл с HTTPS.');
      }
      buffer = Buffer.from(await response.arrayBuffer());
    } catch (error) {
      if (error && error.name === 'AbortError') throw new Error('install_bundle: сервер не ответил вовремя.');
      throw error;
    } finally {
      clearTimeout(timer);
    }
    if (buffer.length > 30 * 1024 * 1024) throw new Error('install_bundle: архив больше 30 МБ.');
    if (sha256 && crypto.createHash('sha256').update(buffer).digest('hex').toLowerCase() !== String(sha256).toLowerCase()) {
      throw new Error('install_bundle: SHA-256 архива не совпал.');
    }
    return this.installFromZipBuffer(buffer);
  }

  async installFromGit(rawURL) {
    let url = String(rawURL || '').trim();
    if (/^git\+https:\/\//i.test(url)) url = url.replace(/^git\+/i, '');
    if (/^https:\/\/github\.com\/[^/]+\/[^/]+\/?$/i.test(url) && !url.endsWith('.git')) url = url.replace(/\/+$/, '') + '.git';
    if (!/^https:\/\//i.test(url)) throw new Error('install_bundle: Git URL должен быть https:// (без интерактивной авторизации).');
    const dir = this.bundlesDir();
    const temp = path.join(dir, '.tmp-git-' + uuid().slice(0, 8));
    try {
      const git = ['/usr/bin/git', '/usr/local/bin/git', '/bin/git'].find((p) => fs.existsSync(p)) || 'git';
      const result = await runProcess(git, ['clone', '--depth', '1', '--single-branch', url, temp], {
        timeout: 60000,
        env: { ...process.env, GIT_TERMINAL_PROMPT: '0' }
      });
      if (result.error) throw new Error('git clone: ' + formatError(result.error));
      if (result.status !== 0) throw new Error('git clone: ' + truncate(String(result.stderr || result.stdout || 'ошибка'), 400));
      return this.installFromDirectory(temp);
    } finally {
      try { fs.rmSync(temp, { recursive: true, force: true }); } catch {}
    }
  }

  remove(idRaw) {
    const id = String(idRaw || '').trim();
    if (!BUNDLE_ID_RE.test(id)) throw new Error('remove_bundle: некорректный id.');
    if (id === 'melon-core') throw new Error('Бандл melon-core встроенный и не удаляется.');
    const dir = this.bundlesDir();
    const target = path.join(dir, id);
    const rel = path.relative(path.resolve(dir), path.resolve(target));
    if (rel.startsWith('..') || path.isAbsolute(rel)) throw new Error('remove_bundle: путь вне папки бандлов.');
    if (!fs.existsSync(target)) throw new Error(`Бандл «${id}» не найден.`);
    fs.rmSync(target, { recursive: true, force: true });
    return `Бандл «${id}» удалён.`;
  }

  exemptionFile() {
    return path.join(this.store.home, 'version_exemptions.json');
  }

  exemptions() {
    const data = readJSON(this.exemptionFile(), { versions: [] });
    return Array.isArray(data && data.versions) ? data.versions.map(String) : [];
  }

  setExemption(version, exempt) {
    const clean = String(version || '').trim();
    if (!clean) throw new Error('Не указана версия.');
    const set = new Set(this.exemptions());
    if (exempt) set.add(clean); else set.delete(clean);
    const versions = [...set].sort();
    writeJSON(this.exemptionFile(), { versions }, 0o600);
    return versions;
  }

  async marketplace(url) {
    let parsed;
    try { parsed = new URL(String(url || '')); } catch { throw new Error('Некорректный URL маркетплейса.'); }
    if (!/^https?:$/.test(parsed.protocol)) throw new Error('Маркетплейс: только http(s).');
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 20000);
    let response;
    let text;
    try {
      response = await fetch(parsed.href, { headers: { 'User-Agent': `MelonHarness-Linux/${APP_VERSION}` }, redirect: 'follow', signal: controller.signal });
      if (!response.ok) throw new Error('Маркетплейс: HTTP ' + response.status);
      text = await response.text();
    } catch (error) {
      if (error && error.name === 'AbortError') throw new Error('Маркетплейс не ответил вовремя.');
      throw error;
    } finally {
      clearTimeout(timer);
    }
    if (text.length > 5 * 1024 * 1024) throw new Error('Маркетплейс: ответ слишком большой.');
    let data;
    try { data = JSON.parse(text); } catch { throw new Error('Маркетплейс вернул не JSON.'); }
    const bundles = Array.isArray(data) ? data : (Array.isArray(data.bundles) ? data.bundles : (Array.isArray(data.plugins) ? data.plugins : []));
    return bundles;
  }
}

module.exports = {
  BundleService, normalizeBundleManifest, readZipEntries, extractZipBuffer, createZipBuffer, BUNDLE_ID_RE
};
