'use strict';

const fs = require('fs');
const path = require('path');
const { APP_VERSION } = require('./store');
const { compareVersions } = require('./updater');
const { formatError, writeJSON, readJSON } = require('./util');

const CORE_MANIFEST_VERSION = '2.1.0';
const CORE_MANIFEST_PUBLISHED_AT = '2026-12-21';
const CORE_MANIFEST_MIN_APP_VERSION = '0.3.0-rc5';
const MAX_MANIFEST_BYTES = 1_000_000;
const MANIFEST_TIMEOUT_MS = 20000;

function normalizeVersion(raw) {
  let text = String(raw ?? '').trim();
  if (text.startsWith('v') || text.startsWith('V')) text = text.slice(1);
  return text;
}

function validVersion(raw) {
  const text = normalizeVersion(raw);
  if (!text) return false;
  const withoutBuild = text.split('+')[0];
  const pieces = withoutBuild.split('-');
  const core = pieces[0].split('.');
  if (!core.length || core.length > 4) return false;
  if (!core.every((piece) => /^\d+$/.test(piece) && piece.length <= 20 && BigInt(piece) <= 18446744073709551615n)) return false;
  if (pieces.length > 1) {
    const pre = pieces.slice(1).join('-');
    if (!pre) return false;
    if (!/^[0-9A-Za-z.-]+$/.test(pre)) return false;
  }
  return true;
}

function clone(value) {
  return JSON.parse(JSON.stringify(value));
}

function normalizePluginDefinition(raw, strict = true) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    if (strict) throw new Error('В манифесте ядра есть некорректное описание плагина.');
    return null;
  }
  const id = typeof raw.id === 'string' ? raw.id.trim() : '';
  const title = typeof raw.title === 'string' ? raw.title.trim() : '';
  if (strict && (!id || !title)) {
    throw new Error('В манифесте ядра есть плагин без id или названия.');
  }
  if (!id) return null;
  const tools = Array.isArray(raw.tools) ? raw.tools.filter((name) => typeof name === 'string' && name.trim()).map((name) => name.trim()) : [];
  return {
    id,
    title: title || id,
    icon: typeof raw.icon === 'string' ? raw.icon : '',
    caption: typeof raw.caption === 'string' ? raw.caption : '',
    tools,
    required: raw.required === true
  };
}

function bundledManifest(plugins = [], appVersion = APP_VERSION) {
  return {
    schema: 1,
    version: CORE_MANIFEST_VERSION,
    notes: 'V2: файлы, терминал, веб, браузер, IM-чаты, MCP, PTC run_code, задачи, навыки, субагенты, результаты, плагины и остальные инструменты DeepSeek Harness 0.3.0-rc5; инструменты фильтруются манифестом ядра и переключателями плагинов.',
    publishedAt: CORE_MANIFEST_PUBLISHED_AT,
    minAppVersion: CORE_MANIFEST_MIN_APP_VERSION,
    appVersion,
    plugins: (plugins || []).map((plugin) => ({
      id: String(plugin.id),
      title: String(plugin.title || plugin.id),
      icon: String(plugin.icon || ''),
      caption: String(plugin.caption || ''),
      tools: Array.isArray(plugin.tools) ? plugin.tools.map(String) : [],
      required: !!plugin.required
    }))
  };
}

function validateCoreManifest(raw) {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    throw new Error('Манифест ядра пуст или не является объектом.');
  }
  const schema = raw.schema == null ? 1 : raw.schema;
  if (!Number.isInteger(schema) || schema !== 1) {
    throw new Error(`Неизвестная схема ядра: ${schema}. Поддерживается schema 1.`);
  }
  if (typeof raw.version !== 'string' || !validVersion(raw.version)) {
    throw new Error(`Некорректная версия ядра: ${raw.version}.`);
  }
  if (raw.notes != null && typeof raw.notes !== 'string') throw new Error('Поле notes в манифесте ядра должно быть строкой.');
  if (raw.publishedAt != null && typeof raw.publishedAt !== 'string') throw new Error('Поле publishedAt в манифесте ядра должно быть строкой.');
  if (raw.appVersion != null && typeof raw.appVersion !== 'string') throw new Error('Поле appVersion в манифесте ядра должно быть строкой.');
  if (raw.minAppVersion != null) {
    if (typeof raw.minAppVersion !== 'string' || !validVersion(raw.minAppVersion)) {
      throw new Error(`Некорректная минимальная версия приложения: ${raw.minAppVersion}.`);
    }
  }
  if (raw.downloadURL != null) {
    if (typeof raw.downloadURL !== 'string') throw new Error('Поле downloadURL в манифесте ядра должно быть строкой.');
    const download = raw.downloadURL.trim();
    if (download) {
      let parsed;
      try { parsed = new URL(download); } catch { throw new Error('downloadURL должен быть http(s)-адресом.'); }
      if (!['http:', 'https:'].includes(parsed.protocol)) throw new Error('downloadURL должен быть http(s)-адресом.');
    }
  }
  if (raw.downloadSHA256 != null && typeof raw.downloadSHA256 !== 'string') {
    throw new Error('Поле downloadSHA256 в манифесте ядра должно быть строкой.');
  }
  if (typeof raw.downloadURL === 'string' && raw.downloadURL.trim()) {
    const hash = String(raw.downloadSHA256 || '').trim().toLowerCase();
    if (!/^[0-9a-f]{64}$/.test(hash)) throw new Error('Для downloadURL нужен SHA-256 в downloadSHA256.');
  }
  if (raw.downloadSize != null && (!Number.isFinite(Number(raw.downloadSize)) || Number(raw.downloadSize) < 0)) {
    throw new Error('Поле downloadSize в манифесте ядра некорректно.');
  }
  let plugins;
  if (raw.plugins != null) {
    if (!Array.isArray(raw.plugins)) throw new Error('Поле plugins в манифесте ядра должно быть массивом.');
    plugins = raw.plugins.map((plugin) => normalizePluginDefinition(plugin, true));
  }
  const manifest = {
    schema: 1,
    version: String(raw.version).trim(),
    notes: raw.notes == null ? '' : raw.notes
  };
  if (raw.publishedAt != null) manifest.publishedAt = raw.publishedAt;
  if (raw.minAppVersion != null) manifest.minAppVersion = raw.minAppVersion;
  if (raw.appVersion != null) manifest.appVersion = raw.appVersion;
  if (typeof raw.downloadURL === 'string' && raw.downloadURL.trim()) manifest.downloadURL = raw.downloadURL.trim();
  if (typeof raw.downloadSHA256 === 'string' && raw.downloadSHA256.trim()) manifest.downloadSHA256 = raw.downloadSHA256.trim().toLowerCase();
  if (raw.downloadSize != null) manifest.downloadSize = Math.trunc(Number(raw.downloadSize));
  if (plugins) manifest.plugins = plugins;
  return manifest;
}

/**
 * Merges incoming core metadata over the current manifest, preserving every
 * bundled plugin and tool the incoming manifest does not mention. A metadata
 * update can relabel plugins and add tools, but it cannot remove bundled tools.
 */
function mergeManifest(incoming, base) {
  const source = base && Array.isArray(base.plugins) ? base.plugins : [];
  const definitions = new Map();
  for (const plugin of source) definitions.set(plugin.id, { ...plugin, tools: [...(plugin.tools || [])] });
  if (incoming && Array.isArray(incoming.plugins) && incoming.plugins.length) {
    for (const definition of incoming.plugins) {
      const current = definitions.get(definition.id);
      if (!current) continue; // Unknown plugin ids only make sense after an app update brings the code.
      definitions.set(definition.id, {
        id: definition.id,
        title: definition.title ? definition.title : current.title,
        icon: definition.icon ? definition.icon : current.icon,
        caption: definition.caption ? definition.caption : current.caption,
        tools: current.tools.concat((definition.tools || []).filter((name) => !current.tools.includes(name))),
        required: !!definition.required || !!current.required
      });
    }
  }
  const result = { ...(incoming || {}) };
  result.plugins = source.map((plugin) => definitions.get(plugin.id)).filter(Boolean);
  return result;
}

class CoreUpdateService {
  constructor(options = {}) {
    this.directory = options.directory;
    if (!this.directory) throw new Error('CoreUpdateService: не указана папка данных.');
    this.stateURL = path.join(this.directory, 'core-state.json');
    this.logURL = path.join(this.directory, 'core-update.log');
    this.appVersion = options.appVersion || APP_VERSION;
    this.fetchImpl = options.fetchImpl || globalThis.fetch;
    this.pluginsSource = options.plugins || [];
    this.bundled = bundledManifest(this.pluginsSource, this.appVersion);
    this.available = null;
    this.isChecking = false;
    this.isApplying = false;
    this.lastCheck = null;
    this.updateURL = '';
    this.statusMessage = 'Ядро готово';
    this.statusKind = 'info';

    const disk = readJSON(this.stateURL, {});
    let installed = null;
    if (disk && disk.installed) {
      try { installed = validateCoreManifest(disk.installed); } catch { installed = null; }
    }
    let chosen = installed || this.bundled;
    if (compareVersions(this.bundled.version, chosen.version) > 0) {
      chosen = this.bundled;
      this.statusMessage = `Ядро обновлено из приложения · ${this.bundled.version}`;
      this.statusKind = 'success';
    } else {
      this.statusMessage = `Ядро ${chosen.version}`;
      this.statusKind = 'info';
    }
    this.manifest = mergeManifest(chosen, this.bundled);
    this.installedVersion = this.manifest.version;
    if (disk && typeof disk.updateURL === 'string') this.updateURL = disk.updateURL;
    if (disk && typeof disk.lastCheck === 'string') this.lastCheck = disk.lastCheck;
    this.save();
  }

  corePlugins() {
    return this.manifest.plugins || this.bundled.plugins || [];
  }

  plugins() {
    return clone(this.corePlugins());
  }

  plugin(id) {
    return this.corePlugins().find((plugin) => plugin.id === id) || null;
  }

  isToolListed(name) {
    const plugins = this.manifest.plugins;
    if (!plugins) return true;
    return plugins.some((plugin) => Array.isArray(plugin.tools) && plugin.tools.includes(name));
  }

  setUpdateURL(raw) {
    const trimmed = String(raw ?? '').trim();
    if (trimmed) {
      let url;
      try { url = new URL(trimmed); } catch { url = null; }
      if (!url || !['http:', 'https:'].includes(url.protocol) || !url.hostname) {
        this.statusKind = 'error';
        this.statusMessage = 'Некорректный URL манифеста обновлений.';
        this.save();
        return false;
      }
    }
    this.updateURL = trimmed;
    this.save();
    this.statusKind = 'info';
    this.statusMessage = trimmed ? 'URL манифеста сохранён.' : 'URL очищен. Проверка использует встроенное ядро.';
    return true;
  }

  async readRemoteManifest(urlString) {
    if (typeof this.fetchImpl !== 'function') throw new Error('Сетевая загрузка недоступна.');
    let url;
    try { url = new URL(urlString); } catch { throw new Error('Некорректный URL манифеста обновлений.'); }
    if (!['http:', 'https:'].includes(url.protocol) || !url.hostname) {
      throw new Error('Некорректный URL манифеста обновлений.');
    }
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), MANIFEST_TIMEOUT_MS);
    try {
      const response = await this.fetchImpl(urlString, {
        method: 'GET',
        headers: {
          Accept: 'application/json',
          'User-Agent': `MelonHarness/${this.appVersion}`
        },
        cache: 'no-store',
        redirect: 'follow',
        signal: controller.signal
      });
      if (!response || !response.ok) {
        const status = response ? response.status : 0;
        throw new Error(`Манифест обновлений вернул HTTP ${status}.`);
      }
      const text = await response.text();
      if (Buffer.byteLength(text, 'utf8') > MAX_MANIFEST_BYTES) {
        throw new Error('Манифест обновлений больше 1 МБ.');
      }
      let raw;
      try { raw = JSON.parse(text); } catch (error) { throw new Error('Манифест обновлений не является корректным JSON: ' + formatError(error)); }
      return validateCoreManifest(raw);
    } catch (error) {
      if (error && error.name === 'AbortError') throw new Error('Сервер обновлений не ответил вовремя.');
      throw error;
    } finally {
      clearTimeout(timer);
    }
  }

  async checkForUpdates() {
    if (this.isChecking || this.isApplying) return false;
    this.isChecking = true;
    this.statusKind = 'info';
    this.statusMessage = 'Проверяю обновления ядра…';
    try {
      const urlString = this.updateURL.trim();
      if (!urlString) {
        if (compareVersions(this.bundled.version, this.installedVersion) > 0) {
          this.applyMetadata(this.bundled);
          this.statusKind = 'success';
          this.statusMessage = `Ядро обновлено из приложения · ${this.bundled.version}`;
        } else {
          const same = compareVersions(this.bundled.version, this.installedVersion) === 0;
          this.statusKind = same ? 'success' : 'info';
          this.statusMessage = same
            ? `Ядро актуально · ${this.installedVersion}`
            : `Установлено ядро ${this.installedVersion}; встроенное — ${this.bundled.version}. Укажите URL для удалённых обновлений.`;
        }
        return true;
      }

      try {
        const remote = await this.readRemoteManifest(urlString);
        const comparison = compareVersions(remote.version, this.installedVersion);
        if (comparison > 0) {
          this.available = remote;
          if (remote.downloadURL && remote.downloadURL.trim()) {
            this.statusKind = 'info';
            this.statusMessage = `Доступно обновление ${remote.version} · нажмите «Скачать и установить».`;
          } else if (remote.minAppVersion && compareVersions(this.appVersion, remote.minAppVersion) < 0) {
            this.statusKind = 'info';
            this.statusMessage = `Доступно ядро ${remote.version}, но нужно приложение ${remote.minAppVersion}+.`;
          } else {
            this.statusKind = 'info';
            this.statusMessage = `Доступно обновление ядра ${remote.version}.`;
          }
        } else {
          this.available = null;
          this.statusKind = 'success';
          this.statusMessage = `Обновлений нет · ядро ${this.installedVersion}.`;
        }
        return true;
      } catch (error) {
        this.statusKind = 'error';
        this.statusMessage = `Не удалось проверить обновления: ${formatError(error)}`;
        return false;
      }
    } finally {
      this.isChecking = false;
      this.lastCheck = new Date().toISOString();
      this.save();
    }
  }

  async applyAvailable() {
    if (this.isApplying) return false;
    const candidate = this.available;
    if (!candidate) {
      this.statusKind = 'info';
      this.statusMessage = 'Сначала проверьте обновления.';
      return false;
    }
    const download = candidate.downloadURL ? candidate.downloadURL.trim() : '';
    if (download) {
      this.statusKind = 'error';
      this.statusMessage = 'Обновление приложения из манифеста ядра в Linux выполняется через «Настройки → Общие → Обновления».';
      return false;
    }
    if (candidate.minAppVersion && compareVersions(this.appVersion, candidate.minAppVersion) < 0) {
      this.statusKind = 'error';
      this.statusMessage = `Для ядра ${candidate.version} нужно приложение ${candidate.minAppVersion}+.`;
      return false;
    }
    this.isApplying = true;
    try {
      this.applyMetadata(candidate);
      this.statusKind = 'success';
      this.statusMessage = `Ядро обновлено до ${candidate.version}. Плагины и инструменты обновлены.`;
      return true;
    } catch (error) {
      this.statusKind = 'error';
      this.statusMessage = `Не удалось применить обновление ядра: ${formatError(error)}`;
      return false;
    } finally {
      this.isApplying = false;
      this.save();
    }
  }

  applyMetadata(incoming) {
    const merged = mergeManifest(incoming, this.manifest);
    this.manifest = merged;
    this.installedVersion = merged.version;
    this.available = null;
    this.save();
  }

  exportedManifest() {
    const sample = clone(this.manifest);
    delete sample.downloadURL;
    delete sample.downloadSHA256;
    delete sample.downloadSize;
    return sample;
  }

  status() {
    return {
      schema: this.manifest.schema,
      installedVersion: this.installedVersion,
      bundledVersion: this.bundled.version,
      appVersion: this.appVersion,
      updateURL: this.updateURL,
      available: this.available ? {
        version: this.available.version,
        notes: this.available.notes || '',
        publishedAt: this.available.publishedAt || null,
        minAppVersion: this.available.minAppVersion || null
      } : null,
      statusMessage: this.statusMessage,
      statusKind: this.statusKind,
      isChecking: this.isChecking,
      isApplying: this.isApplying,
      lastCheck: this.lastCheck
    };
  }

  save() {
    try {
      writeJSON(this.stateURL, {
        installed: this.manifest,
        updateURL: this.updateURL,
        lastCheck: this.lastCheck
      }, 0o600);
    } catch (error) {
      try { console.error('Melon Harness: не удалось сохранить core-state:', error); } catch {}
    }
  }
}

CoreUpdateService.validVersion = validVersion;
CoreUpdateService.compareVersions = compareVersions;
CoreUpdateService.bundledManifest = bundledManifest;
CoreUpdateService.validateManifest = validateCoreManifest;
CoreUpdateService.mergeManifest = mergeManifest;

module.exports = {
  CoreUpdateService,
  CORE_MANIFEST_VERSION,
  CORE_MANIFEST_PUBLISHED_AT,
  CORE_MANIFEST_MIN_APP_VERSION,
  bundledManifest,
  validateCoreManifest,
  mergeManifest,
  validVersion,
  compareVersions
};
