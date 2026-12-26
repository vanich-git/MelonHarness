'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const logger = require('./logger');
const { APP_VERSION, normalizeState } = require('./store');
const { createZipBuffer, extractZipBuffer } = require('./bundles');
const { formatError } = require('./util');

const BACKUP_FILES = [
  'harness.json', 'account.json', 'mcp.json', 'schedules.json',
  'team_tasks.json', 'im.json', 'im_transport.json', 'lsp.json', 'core-state.json', 'secrets.json'
];
const BACKUP_DIRS = ['bundles', 'skills'];
const MAX_BACKUP_BYTES = 50 * 1024 * 1024;

function diagnosticsText(controller) {
  const state = controller.state || {};
  const config = state.config || {};
  const runtime = controller.publicState ? controller.publicState().runtime : {};
  const account = state.account || null;
  const plugins = runtime.plugins || [];
  const enabled = plugins.filter((p) => p.required || !(config.disabledPlugins || []).includes(p.id)).length;
  const lines = [
    'Melon Harness · диагностика',
    'Дата: ' + new Date().toISOString(),
    'Приложение: ' + APP_VERSION,
    'Платформа: Linux ' + process.arch + ' · ' + os.release(),
    'Electron: ' + (process.versions.electron || '—') + ' · Node: ' + process.versions.node,
    'Base URL: ' + (config.baseURL || '') + ' · API-ключ: ' + (config.apiKey ? 'задан (скрыт)' : 'не задан'),
    'Модель: ' + (config.selectedModel || '') + ' · провайдеров: ' + ((config.providers || []).length),
    'Аккаунт: ' + (account && account.user ? (account.user.email || account.user.username || 'вошёл') : 'вход не выполнен'),
    'Плагины включены: ' + enabled + ' из ' + plugins.length,
    'Чаты: ' + (state.threads || []).length + ' · проекты: ' + (state.projects || []).length + ' · субагенты: ' + (state.subagentRuns || []).length,
    'Терминал: сессий ' + ((runtime.terminals || []).length) + ' · Run: ' + (runtime.run && runtime.run.running ? 'выполняется' : 'остановлен'),
    'MCP-серверов: ' + ((runtime.mcpServers || []).length) + ' · LSP-серверов: ' + ((runtime.lspServers || []).length) + ' · бандлов: ' + ((runtime.bundles || []).length),
    'Уведомления: ' + (config.notificationsEnabled !== false ? 'включены' : 'выключены') + ' · язык: ' + (config.language || 'ru'),
    'Рабочая область: ' + (runtime.workspacePath || ''),
    'Данные приложения: ' + (controller.store ? controller.store.home : ''),
    'Вложения: ' + (controller.store ? controller.store.attachmentDir : ''),
    'Резервные копии настроек: ' + ((runtime.backupPaths || []).join(', ') || '—'),
    'Сеть: модель ' + (config.baseURL || '') + ' · GitHub Releases (обновления) · melon.su (аккаунт, каталог плагинов)',
    'Ядро: ' + ((runtime.core && runtime.core.installedVersion) ? runtime.core.installedVersion : '2.1.0') + ' · плагинов ' + plugins.length,
    'Секреты: ' + (controller.store && controller.store.secretBackendName ? controller.store.secretBackendName() : 'неизвестно'),
    'Журнал: ' + (logger.logPath() || '—'),
    'Размер harness.json: ' + (() => {
      try {
        const stat = fs.statSync(controller.store.file);
        return stat.size + ' Б';
      } catch { return 'файла ещё нет'; }
    })()
  ];
  if (controller.agentDiagnostics) lines.push(...controller.agentDiagnostics());
  lines.push('Журнал (последние строки):');
  lines.push(logger.tail(15));
  return lines.join('\n');
}

function collectBackupFiles(home) {
  const files = {};
  let total = 0;
  const addFile = (name, full) => {
    let stat;
    try { stat = fs.statSync(full); } catch { return; }
    if (!stat.isFile()) return;
    if (total + stat.size > MAX_BACKUP_BYTES) throw new Error('Настройки слишком большие для резервной копии (максимум 50 МБ).');
    const data = fs.readFileSync(full);
    total += data.length;
    files[name] = data;
  };
  for (const name of BACKUP_FILES) addFile(name, path.join(home, name));
  const walk = (dir, prefix) => {
    let entries = [];
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
    for (const entry of entries) {
      if (!entry || entry.name.startsWith('.') || entry.name === '._' || entry.name === '.DS_Store') continue;
      const full = path.join(dir, entry.name);
      const rel = prefix + '/' + entry.name;
      if (entry.isDirectory()) walk(full, rel);
      else if (entry.isFile()) addFile(rel, full);
    }
  };
  for (const dir of BACKUP_DIRS) {
    const full = path.join(home, dir);
    let stat;
    try { stat = fs.statSync(full); } catch { continue; }
    if (stat.isDirectory()) walk(full, dir);
  }
  return files;
}

const BACKUP_MAGIC = Buffer.from('MELONBK1');
const BACKUP_SALT_BYTES = 16;
const BACKUP_IV_BYTES = 12;
const BACKUP_TAG_BYTES = 16;

function isEncryptedBackup(buffer) {
  return Buffer.isBuffer(buffer) && buffer.length >= BACKUP_MAGIC.length && buffer.subarray(0, BACKUP_MAGIC.length).equals(BACKUP_MAGIC);
}

function encryptBackup(zip, password) {
  const salt = crypto.randomBytes(BACKUP_SALT_BYTES);
  const iv = crypto.randomBytes(BACKUP_IV_BYTES);
  const key = crypto.scryptSync(String(password), salt, 32, { N: 16384, r: 8, p: 1 });
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
  const encrypted = Buffer.concat([cipher.update(zip), cipher.final()]);
  const tag = cipher.getAuthTag();
  return Buffer.concat([BACKUP_MAGIC, salt, iv, tag, encrypted]);
}

function decryptBackup(buffer, password) {
  const header = BACKUP_MAGIC.length + BACKUP_SALT_BYTES + BACKUP_IV_BYTES + BACKUP_TAG_BYTES;
  if (!isEncryptedBackup(buffer) || buffer.length < header) throw new Error('Архив повреждён.');
  if (!password) throw new Error('Архив зашифрован паролем — укажите пароль.');
  const salt = buffer.subarray(BACKUP_MAGIC.length, BACKUP_MAGIC.length + BACKUP_SALT_BYTES);
  const iv = buffer.subarray(BACKUP_MAGIC.length + BACKUP_SALT_BYTES, BACKUP_MAGIC.length + BACKUP_SALT_BYTES + BACKUP_IV_BYTES);
  const tag = buffer.subarray(BACKUP_MAGIC.length + BACKUP_SALT_BYTES + BACKUP_IV_BYTES, header);
  const body = buffer.subarray(header);
  try {
    const key = crypto.scryptSync(String(password), salt, 32, { N: 16384, r: 8, p: 1 });
    const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
    decipher.setAuthTag(tag);
    return Buffer.concat([decipher.update(body), decipher.final()]);
  } catch {
    throw new Error('Неверный пароль или повреждённый архив.');
  }
}

function createBackup(store, password = '') {
  const files = collectBackupFiles(store.home);
  if (!Object.keys(files).length) throw new Error('Нечего сохранять: файлов настроек ещё нет.');
  const zip = createZipBuffer(files);
  return password ? encryptBackup(zip, password) : zip;
}

function restoreBackup(store, buffer, password = '') {
  if (!buffer || !buffer.length) throw new Error('Архив пустой.');
  if (isEncryptedBackup(buffer)) buffer = decryptBackup(buffer, password);
  const staging = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-restore-'));
  try {
    extractZipBuffer(buffer, staging, { maxEntries: 5000, maxBytes: MAX_BACKUP_BYTES });
    const harnessPath = path.join(staging, 'harness.json');
    if (fs.existsSync(harnessPath)) {
      try {
        const parsed = JSON.parse(fs.readFileSync(harnessPath, 'utf8'));
        normalizeState(parsed);
      } catch (error) {
        throw new Error('Архив повреждён: harness.json не читается (' + formatError(error) + ').');
      }
    }
    let restored = 0;
    for (const name of BACKUP_FILES) {
      const source = path.join(staging, name);
      if (!fs.existsSync(source) || !fs.statSync(source).isFile()) continue;
      const dest = path.join(store.home, name);
      try {
        fs.mkdirSync(path.dirname(dest), { recursive: true });
        fs.copyFileSync(source, dest);
        fs.chmodSync(dest, 0o600);
        restored++;
      } catch {}
    }
    for (const dir of BACKUP_DIRS) {
      const source = path.join(staging, dir);
      if (!fs.existsSync(source) || !fs.statSync(source).isDirectory()) continue;
      const dest = path.join(store.home, dir);
      try {
        fs.rmSync(dest, { recursive: true, force: true });
        fs.cpSync(source, dest, { recursive: true });
        restored++;
      } catch {}
    }
    if (!restored) throw new Error('В архиве нет файлов Melon Harness.');
    try { if (store.secretStore && store.secretStore.reload) store.secretStore.reload(); } catch {}
    return restored;
  } finally {
    try { fs.rmSync(staging, { recursive: true, force: true }); } catch {}
  }
}

module.exports = { diagnosticsText, createBackup, restoreBackup, encryptBackup, decryptBackup, isEncryptedBackup, BACKUP_FILES, BACKUP_DIRS };
