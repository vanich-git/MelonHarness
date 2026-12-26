'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const {
  CoreUpdateService, bundledManifest, validateCoreManifest, mergeManifest,
  validVersion, CORE_MANIFEST_VERSION
} = require('../src/main/core');
const { PLUGIN_DEFINITIONS, CANONICAL_TOOL_NAMES, ToolRegistry } = require('../src/main/tools');
const { APP_VERSION } = require('../src/main/store');
const { AppController } = require('../src/main/app-controller');

function startServer(handler) {
  return new Promise((resolve) => {
    const server = http.createServer(handler);
    server.listen(0, '127.0.0.1', () => resolve({ server, port: server.address().port }));
  });
}

function tempDir(prefix) {
  return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

function coreResponse(manifest) {
  return (req, res) => {
    if (req.url === '/core.json') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(manifest));
      return;
    }
    res.writeHead(404, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: 'not found' }));
  };
}

test('core manifest: bundled registry, validation and merge semantics', () => {
  const bundled = bundledManifest(PLUGIN_DEFINITIONS, APP_VERSION);
  assert.equal(bundled.schema, 1);
  assert.equal(CORE_MANIFEST_VERSION, '2.1.0');
  assert.equal(bundled.version, '2.1.0');
  assert.equal(bundled.appVersion, APP_VERSION);
  assert.equal(bundled.minAppVersion, '0.3.0-rc5');
  assert.equal(bundled.plugins.length, PLUGIN_DEFINITIONS.length);
  for (const name of CANONICAL_TOOL_NAMES) {
    assert.ok(bundled.plugins.some((plugin) => plugin.tools.includes(name)), `bundled core lists ${name}`);
  }

  assert.equal(validVersion('2.1.0'), true);
  assert.equal(validVersion('0.3.0-rc5'), true);
  assert.equal(validVersion('v2.2.0-rc.1+build'), true);
  assert.equal(validVersion('2.x'), false);
  assert.equal(validVersion(''), false);

  const minimal = validateCoreManifest({
    schema: 1,
    version: '2.2.0',
    notes: 'Обновление',
    plugins: [{
      id: 'workspace',
      title: 'Файлы+',
      icon: 'folder',
      caption: 'Новая подпись',
      tools: ['glob', 'grep'],
      required: false
    }]
  });
  assert.equal(minimal.version, '2.2.0');
  assert.deepEqual(minimal.plugins[0].tools, ['glob', 'grep']);
  assert.throws(() => validateCoreManifest({ schema: 2, version: '2.2.0' }), /Неизвестная схема/);
  assert.throws(() => validateCoreManifest({ schema: 1, version: '2.x' }), /Некорректная версия/);
  assert.throws(() => validateCoreManifest({ schema: 1, version: '2.2.0', minAppVersion: 'bad' }), /минимальная версия/);
  assert.throws(() => validateCoreManifest({ schema: 1, version: '2.2.0', downloadURL: 'https://melon.su/core.zip' }), /SHA-256/);
  assert.throws(() => validateCoreManifest({ schema: 1, version: '2.2.0', plugins: [{ id: 'workspace' }] }), /без id или названия/);
  const withDownload = validateCoreManifest({
    schema: 1, version: '2.2.0',
    downloadURL: 'https://melon.su/apps/melon-harness/MelonHarness-2.2.0.dmg',
    downloadSHA256: 'A'.repeat(64), downloadSize: 1234
  });
  assert.equal(withDownload.downloadSHA256, 'a'.repeat(64));
  assert.equal(withDownload.downloadSize, 1234);

  const merged = mergeManifest({
    schema: 1,
    version: '2.2.0',
    notes: 'Тестовое ядро',
    plugins: [
      { id: 'workspace', title: 'Файлы (ядро 2.2)', icon: '', caption: 'Из core.json', tools: ['glob', 'extra_tool'], required: false },
      { id: 'browser', title: '', icon: '', caption: '', tools: [], required: true },
      { id: 'unknown-plugin', title: 'Чужая', tools: ['x'], required: false }
    ]
  }, bundled);
  assert.equal(merged.version, '2.2.0');
  assert.equal(merged.plugins.length, PLUGIN_DEFINITIONS.length);
  const workspace = merged.plugins.find((plugin) => plugin.id === 'workspace');
  assert.equal(workspace.title, 'Файлы (ядро 2.2)');
  assert.equal(workspace.caption, 'Из core.json');
  assert.equal(workspace.icon, bundled.plugins.find((plugin) => plugin.id === 'workspace').icon);
  assert.deepEqual(workspace.tools, bundled.plugins.find((plugin) => plugin.id === 'workspace').tools.concat('extra_tool'));
  assert.equal(merged.plugins.find((plugin) => plugin.id === 'browser').required, true);
  assert.equal(merged.plugins.some((plugin) => plugin.id === 'unknown-plugin'), false);
});

test('CoreUpdateService compares bundled core, validates update URL and persists core-state.json', async () => {
  const directory = tempDir('melon-core-state-');
  try {
    const service = new CoreUpdateService({ directory, appVersion: APP_VERSION, plugins: PLUGIN_DEFINITIONS });
    assert.equal(service.installedVersion, '2.1.0');
    assert.equal(service.status().bundledVersion, '2.1.0');
    assert.equal(service.updateURL, '');
    assert.equal(service.isToolListed('glob'), true);
    assert.equal(service.isToolListed('not_a_tool'), false);
    assert.equal(service.exportedManifest().version, '2.1.0');
    assert.equal(service.exportedManifest().downloadURL, undefined);
    assert.equal(fs.existsSync(path.join(directory, 'core-state.json')), true);

    assert.equal(service.setUpdateURL('ftp://melon.su/core.json'), false);
    assert.equal(service.statusKind, 'error');
    assert.match(service.statusMessage, /Некорректный URL/);
    assert.equal(service.setUpdateURL('https://melon.su/apps/melon-harness/core.json'), true);
    assert.equal(service.setUpdateURL(''), true);
    assert.match(service.statusMessage, /URL очищен/);

    assert.equal(await service.checkForUpdates(), true);
    assert.equal(service.statusKind, 'success');
    assert.match(service.statusMessage, /Ядро актуально · 2\.1\.0/);
    assert.equal(service.available, null);
    assert.ok(service.lastCheck);

    const reloaded = new CoreUpdateService({ directory, appVersion: APP_VERSION, plugins: PLUGIN_DEFINITIONS });
    assert.equal(reloaded.installedVersion, '2.1.0');

    // A disk manifest older than the bundled core is replaced by the app build.
    const stateFile = path.join(directory, 'core-state.json');
    const stored = JSON.parse(fs.readFileSync(stateFile, 'utf8'));
    stored.installed.version = '2.0.0';
    stored.installed.plugins.find((plugin) => plugin.id === 'workspace').title = 'Старое ядро';
    stored.updateURL = 'https://example.test/core.json';
    fs.writeFileSync(stateFile, JSON.stringify(stored));
    const upgraded = new CoreUpdateService({ directory, appVersion: APP_VERSION, plugins: PLUGIN_DEFINITIONS });
    assert.equal(upgraded.installedVersion, '2.1.0');
    assert.equal(upgraded.plugin('workspace').title, bundledManifest(PLUGIN_DEFINITIONS, APP_VERSION).plugins.find((plugin) => plugin.id === 'workspace').title);
    assert.equal(upgraded.updateURL, 'https://example.test/core.json');
    assert.match(upgraded.statusMessage, /Ядро обновлено из приложения/);
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
});

test('CoreUpdateService fetches core.json, merges metadata and persists the installed core', async () => {
  const directory = tempDir('melon-core-remote-');
  const remoteManifest = {
    schema: 1,
    version: '2.2.0',
    notes: 'Ядро 2.2',
    publishedAt: '2026-12-25',
    minAppVersion: '0.3.0-rc5',
    plugins: [{
      id: 'workspace',
      title: 'Файлы (ядро 2.2)',
      icon: 'folder',
      caption: 'Обновлённая подпись из core.json',
      tools: ['glob', 'grep', 'new_core_tool']
    }]
  };
  const tooNewManifest = {
    schema: 1,
    version: '2.3.0',
    minAppVersion: '9.0.0',
    plugins: [{ id: 'web', title: 'Веб 2.3', tools: ['web_fetch'] }]
  };
  const downloadManifest = {
    schema: 1,
    version: '2.4.0',
    downloadURL: 'https://melon.su/apps/melon-harness/MelonHarness-2.4.0.dmg',
    downloadSHA256: 'b'.repeat(64),
    plugins: [{ id: 'web', title: 'Веб 2.4', tools: ['web_fetch'] }]
  };
  let mode = 'core';
  const { server, port } = await startServer((req, res) => {
    const body = mode === 'tooNew' ? tooNewManifest : mode === 'download' ? downloadManifest : remoteManifest;
    if (req.url === '/core.json') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(body));
      return;
    }
    res.writeHead(500, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: 'server error' }));
  });
  try {
    const service = new CoreUpdateService({ directory, appVersion: APP_VERSION, plugins: PLUGIN_DEFINITIONS });
    assert.equal(service.setUpdateURL(`http://127.0.0.1:${port}/core.json`), true);
    assert.equal(await service.checkForUpdates(), true);
    assert.equal(service.available.version, '2.2.0');
    assert.equal(service.statusKind, 'info');
    assert.match(service.statusMessage, /Доступно обновление ядра 2\.2\.0/);
    assert.equal(await service.applyAvailable(), true);
    assert.equal(service.installedVersion, '2.2.0');
    assert.equal(service.statusKind, 'success');
    assert.equal(service.plugin('workspace').title, 'Файлы (ядро 2.2)');
    assert.equal(service.plugin('workspace').caption, 'Обновлённая подпись из core.json');
    assert.ok(service.plugin('workspace').tools.includes('new_core_tool'));
    for (const name of CANONICAL_TOOL_NAMES) assert.equal(service.isToolListed(name), true, `${name} survives metadata update`);

    const reloaded = new CoreUpdateService({ directory, appVersion: APP_VERSION, plugins: PLUGIN_DEFINITIONS });
    assert.equal(reloaded.installedVersion, '2.2.0');
    assert.equal(reloaded.plugin('workspace').title, 'Файлы (ядро 2.2)');

    // Same or older remote version is reported as up to date.
    assert.equal(await service.checkForUpdates(), true);
    assert.equal(service.available, null);
    assert.match(service.statusMessage, /Обновлений нет · ядро 2\.2\.0/);

    // Newer manifest requiring a newer app cannot be applied.
    mode = 'tooNew';
    assert.equal(await service.checkForUpdates(), true);
    assert.equal(service.available.version, '2.3.0');
    assert.equal(await service.applyAvailable(), false);
    assert.equal(service.installedVersion, '2.2.0');
    assert.equal(service.statusKind, 'error');
    assert.match(service.statusMessage, /нужно приложение 9\.0\.0\+/);

    // A downloadURL in core.json is for app bundles and is not applied as metadata on Linux.
    mode = 'download';
    assert.equal(await service.checkForUpdates(), true);
    assert.equal(service.available.version, '2.4.0');
    assert.equal(await service.applyAvailable(), false);
    assert.equal(service.installedVersion, '2.2.0');
    assert.match(service.statusMessage, /Обновления/);

    // Network failure is reported without changing the installed core.
    service.setUpdateURL(`http://127.0.0.1:${port}/missing.json`);
    assert.equal(await service.checkForUpdates(), false);
    assert.equal(service.statusKind, 'error');
    assert.match(service.statusMessage, /HTTP 500/);
    assert.equal(service.installedVersion, '2.2.0');

    // The model-facing cache is built from the updated catalog.
    const registry = new ToolRegistry({ core: service });
    const state = { config: { toolsEnabled: true, accessMode: 'workspaceWrite', disabledPlugins: [] } };
    const schemas = registry.schemas({ state, thread: { id: 't', chatMode: false }, hasProject: true });
    assert.equal(schemas.length, CANONICAL_TOOL_NAMES.length);
    assert.equal(schemas.some((item) => item.function.name === 'extra_tool'), false);
  } finally {
    server.close();
    fs.rmSync(directory, { recursive: true, force: true });
  }
});

test('AppController applies remote core metadata to plugins and registry filtering honours the manifest', async () => {
  const home = tempDir('melon-core-controller-home-');
  const workspace = tempDir('melon-core-controller-ws-');
  const remoteManifest = {
    schema: 1,
    version: '2.2.0',
    notes: 'Обновление ядра',
    plugins: [{
      id: 'workspace',
      title: 'Файлы+',
      icon: 'folder',
      caption: 'Подпись из ядра',
      tools: ['glob', 'grep', 'read', 'write', 'edit', 'apply_patch', 'str_replace_editor']
    }]
  };
  const { server, port } = await startServer(coreResponse(remoteManifest));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    assert.equal(controller.publicState().runtime.core.installedVersion, '2.1.0');
    assert.equal(controller.publicState().runtime.plugins.find((plugin) => plugin.id === 'workspace').title, 'Файлы');
    const saved = controller.setCoreUpdateURL(`http://127.0.0.1:${port}/core.json`);
    assert.equal(saved.ok, true);
    const checked = await controller.checkCoreUpdates();
    assert.equal(checked.completed, true);
    assert.equal(checked.available.version, '2.2.0');
    const applied = await controller.applyCoreUpdate();
    assert.equal(applied.applied, true);
    assert.equal(applied.installedVersion, '2.2.0');
    const state = controller.publicState();
    assert.equal(state.runtime.core.installedVersion, '2.2.0');
    const workspacePlugin = state.runtime.plugins.find((plugin) => plugin.id === 'workspace');
    assert.equal(workspacePlugin.title, 'Файлы+');
    assert.equal(workspacePlugin.caption, 'Подпись из ядра');
    const thread = controller.createThread({ projectID: null });
    const ctx = controller.toolContext(thread);
    assert.equal(ctx.core.installedVersion, '2.2.0');
    const pluginList = await controller.registry.execute('plugin_manager', { action: 'list_plugins' }, ctx);
    assert.match(pluginList.content, /«Файлы\+»/);
    const before = controller.registry.schemas({ state: controller.state, thread, hasProject: true }).map((schema) => schema.function.name);
    assert.equal(before.length, CANONICAL_TOOL_NAMES.length);
  } finally {
    await controller.cleanup();
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }

  const state = { config: { toolsEnabled: true, accessMode: 'workspaceWrite', disabledPlugins: [] }, threads: [], projects: [] };
  const fakeCore = {
    plugins: () => PLUGIN_DEFINITIONS,
    plugin: (id) => PLUGIN_DEFINITIONS.find((plugin) => plugin.id === id) || null,
    isToolListed: (name) => name === 'read'
  };
  const registry = new ToolRegistry({ core: fakeCore });
  const schemas = registry.schemas({ state, thread: { id: 't', chatMode: false }, hasProject: true });
  assert.deepEqual(schemas.map((schema) => schema.function.name), ['read']);
  const blocked = await registry.execute('bash', { command: 'echo hi' }, { state, workspaceRoot: workspace });
  assert.equal(blocked.isError, true);
  assert.match(blocked.content, /манифестом ядра/);
});
