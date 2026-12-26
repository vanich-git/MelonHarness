'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { Store, APP_VERSION } = require('../src/main/store');

test('store creates private files and persists state', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-store-'));
  try {
    const store = new Store({ home });
    const state = store.load();
    assert.equal(state.appVersion, APP_VERSION);
    assert.equal(state.config.baseURL, 'https://api.melon.su/v1');
    state.config.selectedModel = 'custom-model';
    state.projects.push({ id: 'p1', name: 'Demo', path: home });
    const thread = { id: 't1', title: 'Чат', messages: [{ role: 'user', text: 'hi' }] };
    state.threads.push(thread);
    store.save();
    store.flush();
    assert.equal(store.file, path.join(home, 'harness.json'));
    const mode = fs.statSync(store.file).mode & 0o777;
    assert.equal(mode, 0o600);
    const reloaded = new Store({ home });
    const next = reloaded.load();
    assert.equal(next.config.selectedModel, 'custom-model');
    assert.equal(next.projects.length, 1);
    assert.equal(next.threads[0].messages[0].role, 'user');
    assert.equal(next.threads[0].messages[0].id.length, 36);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('store reads and writes mcp servers in the expected shape', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-store-mcp-'));
  try {
    const store = new Store({ home });
    store.load();
    store.saveMCP([{ id: 'fs', command: 'npx', arguments: ['-y', 'server'], enabled: true }]);
    const raw = JSON.parse(fs.readFileSync(store.mcpFile, 'utf8'));
    assert.equal(raw.servers[0].id, 'fs');
    const servers = store.readMCP();
    assert.equal(servers[0].arguments[0], '-y');
    assert.equal(servers[0].enabled, true);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('store finalizes interrupted assistant messages on load', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-store-interrupted-'));
  try {
    const store = new Store({ home });
    store.load();
    store.state.threads.push({
      id: 't-interrupted',
      title: 'Crash recovery',
      messages: [
        { id: 'm1', role: 'user', text: 'do it' },
        { id: 'm2', role: 'assistant', text: 'partial', createdAt: new Date().toISOString(), finishedAt: null }
      ]
    });
    store.save();
    store.flush();
    const reloaded = new Store({ home });
    const state = reloaded.load();
    const message = state.threads[0].messages[1];
    assert.equal(message.role, 'assistant');
    assert.equal(message.isError, true);
    assert.ok(message.finishedAt);
    assert.match(message.errorNotice, /прерван/i);
    assert.equal(message.text, 'partial');
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('store normalizes corrupt config values', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-store-config-'));
  try {
    const store = new Store({ home });
    store.load();
    store.state.config.baseURL = 'ftp://broken';
    store.state.config.accessMode = 'wild';
    store.state.config.maxTokens = -10;
    store.save();
    store.flush();
    const reloaded = new Store({ home });
    const state = reloaded.load();
    assert.equal(state.config.baseURL, 'https://api.melon.su/v1');
    assert.equal(state.config.accessMode, 'workspaceWrite');
    assert.equal(state.config.maxTokens, 0);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});



test('store keeps three rotating backups, debounces writes and recovers from corrupt JSON', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-store-rotate-'));
  const emptyHome = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-store-empty-'));
  try {
    const store = new Store({ home, saveDelayMs: 40 });
    store.load();
    for (const model of ['m1', 'm2', 'm3', 'm4']) {
      store.state.config.selectedModel = model;
      store.save();
      store.flush();
    }
    assert.deepEqual(
      store.backupFiles.map((file) => JSON.parse(fs.readFileSync(file, 'utf8')).config.selectedModel),
      ['m3', 'm2', 'm1']
    );

    store.state.config.selectedModel = 'debounced';
    store.save();
    store.save();
    assert.equal(JSON.parse(fs.readFileSync(store.file, 'utf8')).config.selectedModel, 'm4');
    await new Promise((resolve) => setTimeout(resolve, 120));
    assert.equal(JSON.parse(fs.readFileSync(store.file, 'utf8')).config.selectedModel, 'debounced');
    assert.deepEqual(
      store.backupFiles.map((file) => JSON.parse(fs.readFileSync(file, 'utf8')).config.selectedModel),
      ['m4', 'm3', 'm2']
    );

    fs.writeFileSync(store.file, '{"config": broken', 'utf8');
    const recovered = new Store({ home });
    const state = recovered.load();
    assert.equal(state.config.selectedModel, 'm4');
    assert.match(recovered.recoveryNotice, /Восстановлена резервная копия harness\.json\.bak/);
    const corrupt = fs.readdirSync(home).filter((name) => name.startsWith('harness.corrupt-'));
    assert.equal(corrupt.length, 1);
    assert.equal(fs.readFileSync(path.join(home, corrupt[0]), 'utf8'), '{"config": broken');

    fs.writeFileSync(path.join(emptyHome, 'harness.json'), '{oops');
    const blank = new Store({ home: emptyHome });
    const emptyState = blank.load();
    assert.equal(emptyState.threads.length, 0);
    assert.match(blank.recoveryNotice, /повреждён/);
    assert.equal(fs.readdirSync(emptyHome).some((name) => name.startsWith('harness.corrupt-')), true);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(emptyHome, { recursive: true, force: true });
  }
});

test('store saves image attachments as files, strips base64 and migrates legacy dataUrl', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-store-attach-'));
  const legacyHome = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-store-legacy-'));
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z0k0AAAAASUVORK5CYII=', 'base64');
  try {
    const store = new Store({ home });
    store.load();
    const saved = store.saveAttachment({ id: 'a1', name: 'pixel.png', kind: 'image', dataUrl: 'data:image/png;base64,' + png.toString('base64') });
    assert.equal(saved.dataUrl, '');
    assert.equal(saved.mime, 'image/png');
    assert.equal(saved.size, png.length);
    assert.equal(saved.path, path.join(store.attachmentDir, 'a1.png'));
    assert.ok(saved.url.startsWith('file://'));
    assert.deepEqual(fs.readFileSync(saved.path), png);
    assert.equal(fs.statSync(saved.path).mode & 0o777, 0o600);

    store.state.threads.push({
      id: 't-att', title: 'Attachments',
      messages: [{ id: 'm-att', role: 'user', text: 'смотри', attachments: [saved] }],
      draftAttachments: [saved]
    });
    store.save();
    store.flush();
    const raw = fs.readFileSync(store.file, 'utf8');
    assert.equal(raw.includes('base64'), false);
    const disk = JSON.parse(raw);
    assert.equal(disk.threads[0].messages[0].attachments[0].url, saved.url);
    assert.equal(disk.threads[0].draftAttachments[0].path, saved.path);

    const legacy = {
      version: 1,
      config: {},
      threads: [{
        id: 't-legacy',
        title: 'Legacy',
        messages: [{
          id: 'm-legacy', role: 'user', text: 'старое вложение',
          attachments: [{ id: 'legacy1', name: 'old.png', kind: 'image', dataUrl: 'data:image/png;base64,' + png.toString('base64') }]
        }]
      }]
    };
    fs.writeFileSync(path.join(legacyHome, 'harness.json'), JSON.stringify(legacy), 'utf8');
    const migrated = new Store({ home: legacyHome });
    const state = migrated.load();
    const rec = state.threads[0].messages[0].attachments[0];
    assert.equal(rec.dataUrl, '');
    assert.equal(rec.path, path.join(migrated.attachmentDir, 'legacy1.png'));
    assert.deepEqual(fs.readFileSync(rec.path), png);
    assert.equal(fs.readFileSync(migrated.file, 'utf8').includes('base64'), false);
    assert.equal(migrated.recoveryNotice, null);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(legacyHome, { recursive: true, force: true });
  }
});
