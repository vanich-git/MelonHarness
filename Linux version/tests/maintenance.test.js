'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { AppController } = require('../src/main/app-controller');
const { createZipBuffer } = require('../src/main/bundles');

test('diagnostics omit secrets and settings backup/restore round-trips through the controller', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-maint-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-maint-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    controller.updateConfig({ apiKey: 'sk-super-secret', baseURL: 'https://api.melon.su/v1' });
    const project = controller.addProject(workspace);
    const thread = controller.createThread({ projectID: project.id });
    controller.renameThread(thread.id, 'До копии');
    controller.saveMcpServer({ id: 'local', command: 'node', arguments: ['-v'], enabled: true });
    const diagnostics = controller.diagnosticsText();
    assert.match(diagnostics, /Melon Harness · диагностика/);
    assert.match(diagnostics, /API-ключ: задан \(скрыт\)/);
    assert.doesNotMatch(diagnostics, /sk-super-secret/);
    assert.match(diagnostics, /Linux/);
    assert.match(diagnostics, /Данные приложения: /);
    assert.match(diagnostics, /Вложения: .*media\/attachments/);
    assert.match(diagnostics, /Резервные копии настроек: harness\.json\.bak, harness\.json\.bak\.2, harness\.json\.bak\.3/);
    assert.match(diagnostics, /Сеть: модель .*GitHub Releases \(обновления\) · melon\.su \(аккаунт, каталог плагинов\)/);
    assert.match(diagnostics, /Ядро: 2\.1\.0/);

    const backup = controller.createBackup();
    assert.ok(Buffer.isBuffer(backup) && backup.length > 0);
    controller.renameThread(thread.id, 'После копии');
    controller.updateConfig({ apiKey: 'changed-key' });
    controller.deleteMcpServer('local');
    const restored = controller.restoreBackup(backup);
    assert.ok(restored >= 2);
    assert.equal(controller.state.config.apiKey, 'sk-super-secret');
    assert.equal(controller.state.threads.find((t) => t.id === thread.id).title, 'До копии');
    assert.equal(controller.mcp.servers().some((s) => s.id === 'local'), true);
    assert.throws(() => controller.restoreBackup(Buffer.from('not a zip archive')), /ZIP|Архив|пуст/i);
    assert.throws(() => controller.restoreBackup(createZipBuffer({ 'harness.json': '{broken' })), /повреждён/);
  } finally {
    controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});
