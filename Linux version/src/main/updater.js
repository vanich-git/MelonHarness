'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const { spawn } = require('child_process');
const { once } = require('events');
const { formatError, ensureDir, runProcess } = require('./util');

const GITHUB_REPO = 'vanich-git/MelonHarness';
const DEFAULT_MANIFEST_URL = 'https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-linux.json';
const ALLOWED_HOSTS = [
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
  'github-releases.githubusercontent.com'
];
// Ed25519 public key for Linux manifest signatures (private key stays with
// the release operator; see scripts/linux-manifest-signing-key.pem).
const MANIFEST_PUBLIC_KEY_B64 = 'MCowBQYDK2VwAyEAElYdwENZbUONg9CjXE/00RmWgBEKCQ0heacomVY/PR8=';

function versionParts(text) {
  const raw = String(text || '').trim().replace(/^[vV]/, '').split('+')[0];
  const [core, ...rest] = raw.split('-');
  const pre = rest.join('-');
  const numbers = core.split('.').map((piece) => {
    const n = parseInt(piece, 10);
    return Number.isFinite(n) ? n : 0;
  });
  while (numbers.length < 3) numbers.push(0);
  return { numbers, pre };
}

function preTokens(pre) {
  const uniqueTokens = [];
  for (const identifier of String(pre || '').split('.')) {
    for (const piece of identifier.match(/\d+|[^\d]+/g) || []) uniqueTokens.push(piece);
  }
  return uniqueTokens;
}

/** Returns 1 if left is newer than right, -1 if older, 0 if equal. */
function compareVersions(left, right) {
  const a = versionParts(left);
  const b = versionParts(right);
  for (let i = 0; i < Math.max(a.numbers.length, b.numbers.length); i++) {
    const x = a.numbers[i] || 0;
    const y = b.numbers[i] || 0;
    if (x !== y) return x > y ? 1 : -1;
  }
  if (a.pre === b.pre) return 0;
  if (!a.pre) return 1;
  if (!b.pre) return -1;
  const at = preTokens(a.pre);
  const bt = preTokens(b.pre);
  for (let i = 0; i < Math.max(at.length, bt.length); i++) {
    if (i >= at.length) return -1;
    if (i >= bt.length) return 1;
    const x = at[i];
    const y = bt[i];
    const xNum = /^\d+$/.test(x);
    const yNum = /^\d+$/.test(y);
    if (xNum && yNum) {
      const nx = parseInt(x, 10);
      const ny = parseInt(y, 10);
      if (nx !== ny) return nx > ny ? 1 : -1;
    } else if (x !== y) {
      return x > y ? 1 : -1;
    }
  }
  return 0;
}

function isNewer(candidate, current) {
  return compareVersions(candidate, current) > 0;
}

function platformArch(arch = process.arch) {
  const map = { x64: 'x64', arm64: 'arm64', arm: 'armv7l', ia32: 'ia32' };
  return map[arch] || arch;
}

function isAllowedURL(raw, hosts = ALLOWED_HOSTS) {
  const allowed = Array.isArray(hosts) && hosts.length ? hosts : ALLOWED_HOSTS;
  try {
    const url = new URL(raw);
    if (url.protocol !== 'https:') return false;
    return allowed.some((host) => url.hostname === host || url.hostname.endsWith('.' + host));
  } catch {
    return false;
  }
}

function stableStringify(value) {
  if (value === null || typeof value !== 'object') return JSON.stringify(value);
  if (Array.isArray(value)) return '[' + value.map((item) => stableStringify(item)).join(',') + ']';
  const keys = Object.keys(value).filter((key) => value[key] !== undefined).sort();
  return '{' + keys.map((key) => JSON.stringify(key) + ':' + stableStringify(value[key])).join(',') + '}';
}

function canonicalManifest(manifest) {
  const copy = { ...manifest };
  delete copy.signature;
  return Buffer.from(stableStringify(copy), 'utf8');
}

function signManifest(manifest, privateKeyPem) {
  const privateKey = crypto.createPrivateKey(privateKeyPem);
  const signature = crypto.sign(null, canonicalManifest(manifest), privateKey);
  return {
    ...manifest,
    signature: { algorithm: 'ed25519', keyId: 'melon-harness-1', value: signature.toString('base64') }
  };
}

function verifyManifestSignature(manifest, publicKeyB64 = MANIFEST_PUBLIC_KEY_B64) {
  const signature = manifest && manifest.signature;
  if (!signature) return false;
  if (typeof signature !== 'object' || signature.algorithm !== 'ed25519' || typeof signature.value !== 'string') {
    throw new Error('Манифест: некорректная подпись.');
  }
  let publicKey;
  let raw;
  try {
    publicKey = crypto.createPublicKey({ key: Buffer.from(publicKeyB64, 'base64'), format: 'der', type: 'spki' });
    raw = Buffer.from(signature.value, 'base64');
  } catch {
    throw new Error('Манифест: подпись не читается.');
  }
  return crypto.verify(null, canonicalManifest(manifest), publicKey, raw);
}

function validateAsset(asset, label = 'asset', hosts = ALLOWED_HOSTS) {
  if (!asset || typeof asset !== 'object') throw new Error(`Манифест: нет ${label}.`);
  if (!isAllowedURL(asset.url, hosts)) throw new Error(`Манифест: ${label}.url должен быть HTTPS на github.com или CDN GitHub Releases.`);
  if (!/^[0-9a-f]{64}$/i.test(String(asset.sha256 || ''))) throw new Error(`Манифест: ${label}.sha256 должен быть SHA-256.`);
  if (!Number.isFinite(Number(asset.size)) || Number(asset.size) <= 0) throw new Error(`Манифест: ${label}.size некорректен.`);
  return {
    url: asset.url,
    sha256: String(asset.sha256).toLowerCase(),
    size: Number(asset.size),
    format: asset.format || (asset.url.endsWith('.AppImage') ? 'AppImage' : 'tar.gz')
  };
}

function validateManifest(manifest, hosts = ALLOWED_HOSTS, publicKeyB64 = MANIFEST_PUBLIC_KEY_B64) {
  if (!manifest || typeof manifest !== 'object') throw new Error('Манифест обновления пуст.');
  if (!manifest.version || !/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/.test(String(manifest.version))) {
    throw new Error('Манифест: некорректная версия.');
  }
  if (manifest.schema != null && Number(manifest.schema) !== 1) throw new Error('Манифест: неподдерживаемая схема.');
  const note = String(manifest.notes || '');
  let result;
  if (manifest.assets && typeof manifest.assets === 'object') {
    result = {
      schema: 1,
      version: manifest.version,
      notes: note,
      publishedAt: manifest.publishedAt || null,
      assets: {}
    };
    for (const [arch, asset] of Object.entries(manifest.assets)) {
      const validated = validateAsset(asset, `assets.${arch}`, hosts);
      if (asset && asset.tarGz && typeof asset.tarGz === 'object') {
        validated.tarGz = validateAsset(asset.tarGz, `assets.${arch}.tarGz`, hosts);
        validated.tarGz.format = 'tar.gz';
      }
      result.assets[arch] = validated;
    }
    if (!Object.keys(result.assets).length) throw new Error('Манифест: нет файлов сборок.');
  } else {
    const asset = validateAsset(manifest, 'download', hosts);
    result = {
      schema: 1,
      version: manifest.version,
      notes: note,
      publishedAt: manifest.publishedAt || null,
      assets: { [platformArch()]: asset }
    };
  }
  if (manifest.signature != null) {
    if (!verifyManifestSignature(manifest, publicKeyB64)) throw new Error('Манифест: подпись Ed25519 недействительна.');
    result.signed = true;
    result.signedKeyId = manifest.signature.keyId || 'melon-harness-1';
  } else {
    result.signed = false;
  }
  return result;
}

function sha256File(file) {
  return new Promise((resolve, reject) => {
    const hash = crypto.createHash('sha256');
    const stream = fs.createReadStream(file);
    stream.on('error', reject);
    stream.on('data', (chunk) => hash.update(chunk));
    stream.on('end', () => resolve(hash.digest('hex')));
  });
}

async function downloadFile(url, destination, { onProgress, signal } = {}) {
  const response = await fetch(url, { signal, redirect: 'follow', headers: { 'User-Agent': 'MelonHarness-Linux-Updater (+https://github.com/vanich-git/MelonHarness)' } });
  if (!response.ok) throw new Error(`HTTP ${response.status} при загрузке обновления.`);
  if (response.url && !isAllowedURL(response.url)) throw new Error('Редирект обновления ушёл с разрешённого хоста GitHub Releases.');
  if (!response.body) throw new Error('Пустой ответ загрузки.');
  const total = Number(response.headers.get('content-length')) || 0;
  ensureDir(path.dirname(destination));
  const out = fs.createWriteStream(destination, { mode: 0o755 });
  let writeError = null;
  out.on('error', (error) => { writeError = error; });
  let received = 0;
  let lastTick = Date.now();
  try {
    for await (const chunk of response.body) {
      if (writeError) throw writeError;
      const buffer = Buffer.from(chunk);
      received += buffer.length;
      if (!out.write(buffer)) await once(out, 'drain');
      if (onProgress && Date.now() - lastTick > 120) {
        lastTick = Date.now();
        onProgress({ received, total });
      }
    }
    if (writeError) throw writeError;
    await new Promise((resolve, reject) => {
      out.end(() => resolve());
      out.once('error', reject);
    });
  } catch (error) {
    try { out.destroy(); } catch {}
    try { fs.unlinkSync(destination); } catch {}
    throw error;
  }
  if (onProgress) onProgress({ received, total: total || received });
  return { size: received };
}

function cleanupOldUpdateDirs(baseDir = os.tmpdir(), maxAgeMs = 24 * 60 * 60 * 1000, keepDir = '') {
  let entries;
  try { entries = fs.readdirSync(baseDir, { withFileTypes: true }); } catch { return 0; }
  let removed = 0;
  const cutoff = Date.now() - Math.max(0, Number(maxAgeMs) || 0);
  for (const entry of entries) {
    if (!entry.isDirectory() || !entry.name.startsWith('melon-harness-update-')) continue;
    const full = path.join(baseDir, entry.name);
    if (keepDir && path.resolve(full) === path.resolve(keepDir)) continue;
    try {
      if (fs.statSync(full).mtimeMs > cutoff) continue;
      fs.rmSync(full, { recursive: true, force: true });
      removed++;
    } catch {}
  }
  return removed;
}

function appImageInstallScript() {
  return '#!/bin/sh\nsleep 1\nmv "$1" "$2"\nchmod +x "$2"\n"$2" >/dev/null 2>&1 &\n';
}

function directoryInstallDir() {
  const candidates = [];
  if (process.env.MELON_HARNESS_INSTALL_DIR) candidates.push(path.resolve(process.env.MELON_HARNESS_INSTALL_DIR));
  try {
    if (process.resourcesPath) {
      const appDir = path.dirname(process.resourcesPath);
      candidates.push(appDir);
    }
  } catch {}
  try { candidates.push(path.dirname(process.execPath)); } catch {}
  const xdg = process.env.XDG_DATA_HOME || path.join(os.homedir(), '.local', 'share');
  candidates.push(path.join(xdg, 'melon-harness'));
  candidates.push('/opt/melon-harness');
  for (const dir of candidates) {
    try {
      if (!dir || !fs.existsSync(dir)) continue;
      if (fs.existsSync(path.join(dir, '.melon-install')) || fs.existsSync(path.join(dir, 'resources', 'app'))) return dir;
    } catch {}
  }
  return null;
}

function directoryInstallScript() {
  return '#!/bin/sh\nsleep 1\nrm -rf "$2.melon-old"\nmv "$2" "$2.melon-old" || exit 1\nmv "$1" "$2" || { mv "$2.melon-old" "$2"; exit 1; }\nchmod +x "$2/melon-harness" 2>/dev/null || true\nrm -rf "$2.melon-old"\n"$2/melon-harness" >/dev/null 2>&1 &\n';
}

class AppUpdater {
  constructor({ currentVersion, manifestURL = DEFAULT_MANIFEST_URL, userAgent = '' } = {}) {
    this.currentVersion = currentVersion || '0.0.0';
    this.manifestURL = manifestURL;
    this.userAgent = userAgent || `MelonHarness-Linux/${this.currentVersion} (+https://github.com/vanich-git/MelonHarness)`;
    this.available = null;
    this.phase = { state: 'idle' };
    this.onPhase = null;
  }

  setPhase(phase) {
    this.phase = phase;
    if (this.onPhase) this.onPhase(phase);
  }

  get hasAvailableUpdate() {
    return this.phase.state === 'available' || (!!this.available && isNewer(this.available.version, this.currentVersion));
  }

  get availableVersion() {
    return this.available ? this.available.version : null;
  }

  async check(manual = false) {
    if (!manual && this.phase.state === 'checking') return false;
    this.setPhase({ state: 'checking' });
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 15000);
    try {
      const response = await fetch(this.manifestURL, {
        signal: controller.signal,
        headers: { 'User-Agent': this.userAgent, Accept: 'application/json' }
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const raw = await response.json();
      const manifest = validateManifest(raw);
      if (isNewer(manifest.version, this.currentVersion)) {
        this.available = manifest;
        this.setPhase({ state: 'available', version: manifest.version, notes: manifest.notes });
        return true;
      }
      this.available = null;
      this.setPhase({ state: 'uptodate', version: this.currentVersion });
      return false;
    } catch (error) {
      if (error && error.name === 'AbortError') error = new Error('Сервер обновлений не ответил вовремя.');
      if (!manual && !this.available) {
        this.setPhase({ state: 'idle' });
        return false;
      }
      this.setPhase({ state: 'failed', message: formatError(error) });
      return false;
    } finally {
      clearTimeout(timer);
    }
  }

  currentAsset(format = '') {
    if (!this.available) return null;
    const arch = platformArch();
    const asset = this.available.assets[arch] || null;
    if (!asset) return null;
    if (format === 'tar.gz') return asset.tarGz || (asset.format === 'tar.gz' ? asset : null);
    return asset;
  }

  /** Downloads and verifies the Linux artifact; AppImage and directory installs self-replace. */
  async downloadAndInstall() {
    const manifest = this.available;
    if (!manifest) throw new Error('Нет доступного обновления. Сначала проверьте обновления.');
    const appImage = process.env.APPIMAGE && fs.existsSync(process.env.APPIMAGE) ? path.resolve(process.env.APPIMAGE) : null;
    const directory = appImage ? null : directoryInstallDir();
    const asset = directory ? this.currentAsset('tar.gz') : this.currentAsset('AppImage');
    if (!asset) {
      const fallback = this.currentAsset();
      if (!fallback) throw new Error('В манифесте нет сборки для архитектуры ' + platformArch() + '.');
      if (directory) throw new Error('Для установленной копии нет tar.gz-обновления в манифесте.');
    }
    const chosen = asset || this.currentAsset();
    cleanupOldUpdateDirs();
    const dir = path.join(os.tmpdir(), 'melon-harness-update-' + Date.now());
    ensureDir(dir, 0o700);
    const filename = path.basename(new URL(chosen.url).pathname) || 'MelonHarness-Linux';
    const file = path.join(dir, filename);
    this.setPhase({ state: 'working', text: 'Скачиваю обновление…', progress: { received: 0, total: chosen.size } });
    try {
      await downloadFile(chosen.url, file, {
        onProgress: (progress) => this.setPhase({ state: 'working', text: 'Скачиваю обновление…', progress })
      });
      const stat = fs.statSync(file);
      if (stat.size !== Number(chosen.size)) {
        throw new Error(`Размер файла не совпал: ожидался ${chosen.size}, получен ${stat.size}.`);
      }
      this.setPhase({ state: 'working', text: 'Проверяю SHA-256…', progress: null });
      const actual = await sha256File(file);
      if (actual.toLowerCase() !== chosen.sha256) {
        throw new Error(`SHA-256 не совпал: ожидался ${chosen.sha256}, получен ${actual}.`);
      }
      if (appImage && /AppImage/i.test(chosen.format + ' ' + filename)) {
        const target = appImage;
        const incoming = target + '.melon-new';
        fs.copyFileSync(file, incoming);
        fs.chmodSync(incoming, 0o755);
        const script = path.join(dir, 'install.sh');
        fs.writeFileSync(script, appImageInstallScript(), { mode: 0o755 });
        spawn('/bin/sh', [script, incoming, target], { detached: true, stdio: 'ignore' }).unref();
        this.setPhase({ state: 'working', text: 'Устанавливаю обновление и перезапускаю…', progress: null });
        return { installed: true, relaunch: true, file };
      }
      if (directory && /tar\.gz/i.test(chosen.format + ' ' + filename)) {
        this.setPhase({ state: 'working', text: 'Распаковываю обновление…', progress: null });
        const extractDir = path.join(dir, 'extract');
        ensureDir(extractDir, 0o700);
        const unpack = await runProcess('tar', ['-xzf', file, '-C', extractDir], { timeout: 180000 });
        if (unpack.error || unpack.status !== 0) throw new Error('Не удалось распаковать tar.gz: ' + formatError(unpack.error || unpack.stderr || 'ошибка tar'));
        const entries = fs.readdirSync(extractDir, { withFileTypes: true }).filter((e) => e.isDirectory());
        const extracted = entries.length === 1 ? path.join(extractDir, entries[0].name) : extractDir;
        if (!fs.existsSync(path.join(extracted, 'melon-harness'))) throw new Error('В архиве обновления нет исполняемого файла melon-harness.');
        const incoming = directory + '.melon-new';
        fs.rmSync(incoming, { recursive: true, force: true });
        fs.cpSync(extracted, incoming, { recursive: true });
        fs.chmodSync(path.join(incoming, 'melon-harness'), 0o755);
        const script = path.join(dir, 'install.sh');
        fs.writeFileSync(script, directoryInstallScript(), { mode: 0o755 });
        spawn('/bin/sh', [script, incoming, directory], { detached: true, stdio: 'ignore' }).unref();
        this.setPhase({ state: 'working', text: 'Устанавливаю обновление и перезапускаю…', progress: null });
        return { installed: true, relaunch: true, file, installDir: directory };
      }
      this.setPhase({ state: 'working', text: 'Обновление скачано', progress: null });
      return { installed: false, relaunch: false, file };
    } catch (error) {
      try { fs.rmSync(dir, { recursive: true, force: true }); } catch {}
      this.setPhase({ state: 'failed', message: formatError(error) });
      throw error;
    }
  }
}

module.exports = {
  AppUpdater, compareVersions, isNewer, validateManifest, validateAsset,
  isAllowedURL, platformArch, downloadFile, sha256File, cleanupOldUpdateDirs,
  appImageInstallScript, directoryInstallScript, directoryInstallDir, DEFAULT_MANIFEST_URL, ALLOWED_HOSTS, GITHUB_REPO,
  stableStringify, canonicalManifest, signManifest, verifyManifestSignature, MANIFEST_PUBLIC_KEY_B64
};
