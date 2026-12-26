'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const crypto = require('crypto');
const { spawn } = require('child_process');

const { Store } = require('../src/main/store');
const { SecretStore } = require('../src/main/secrets');
const { AppController } = require('../src/main/app-controller');
const { streamChat, stableStringify } = require('../src/main/llm');
const { signManifest, verifyManifestSignature, validateManifest, canonicalManifest } = require('../src/main/updater');
const { normalizeBounds, loadWindowState, saveWindowState } = require('../src/main/window-state');
const { batchToolCalls, runWithConcurrency, isParallelSafeTool, PARALLEL_SAFE_TOOLS } = require('../src/main/agent-batch');
const logger = require('../src/main/logger');
const children = require('../src/main/children');
const maintenance = require('../src/main/maintenance');
const { ToolRegistry, JobManager } = require('../src/main/tools');
const { McpService } = require('../src/main/mcp');
const { LspService } = require('../src/main/lsp');

function startServer(handler) {
  return new Promise((resolve) => {
    const server = http.createServer(handler);
    server.listen(0, '127.0.0.1', () => resolve({ server, port: server.address().port }));
  });
}

function tempDir(prefix) {
  return fs.mkdtempSync(path.join(os.tmpdir(), prefix));
}

const signingPair = crypto.generateKeyPairSync('ed25519');
const signingKeyPem = signingPair.privateKey.export({ type: 'pkcs8', format: 'pem' });
const signingPublicKeyB64 = signingPair.publicKey.export({ type: 'spki', format: 'der' }).toString('base64');

test('secrets: harness.json and mcp.json redact keys, hydrate on load, secrets.json is 0600', () => {
  const home = tempDir('melon-secret-home-');
  try {
    const store = new Store({ home });
    store.load();
    store.state.config.apiKey = 'sk-top-secret';
    store.state.config.providers.push({ id: 'p1', name: 'Local', baseURL: 'http://127.0.0.1:1/v1', apiKey: 'sk-provider-secret', models: [] });
    store.flush();
    const rawHarness = fs.readFileSync(path.join(home, 'harness.json'), 'utf8');
    assert.doesNotMatch(rawHarness, /sk-top-secret/);
    assert.doesNotMatch(rawHarness, /sk-provider-secret/);
    const secretsFile = path.join(home, 'secrets.json');
    assert.equal(fs.existsSync(secretsFile), true);
    assert.equal(fs.statSync(secretsFile).mode & 0o777, 0o600);
    const rawSecrets = fs.readFileSync(secretsFile, 'utf8');
    assert.match(rawSecrets, /sk-top-secret/);

    const reloaded = new Store({ home });
    const state = reloaded.load();
    assert.equal(state.config.apiKey, 'sk-top-secret');
    assert.equal(state.config.providers.find((p) => p.id === 'p1').apiKey, 'sk-provider-secret');

    store.saveMCP([{ id: 'srv', command: 'node', arguments: [], token: 'mcp-token-value', oauth: { client_id: 'c', client_secret: 'oauth-secret' } }]);
    const rawMcp = fs.readFileSync(path.join(home, 'mcp.json'), 'utf8');
    assert.doesNotMatch(rawMcp, /mcp-token-value/);
    assert.doesNotMatch(rawMcp, /oauth-secret/);
    const servers = store.readMCP();
    assert.equal(servers[0].token, 'mcp-token-value');
    assert.equal(servers[0].oauth.client_secret, 'oauth-secret');

    const direct = new SecretStore(home);
    direct.set('probe.key', 'v');
    assert.equal(direct.get('probe.key'), 'v');
    assert.equal(direct.keys('probe.').includes('probe.key'), true);
    direct.deletePrefix('probe.');
    assert.equal(direct.get('probe.key'), '');
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('tool outputs over 48k are capped and saved to media/tool-outputs', () => {
  const home = tempDir('melon-toolout-home-');
  try {
    const store = new Store({ home });
    store.load();
    const big = 'x'.repeat(60000);
    const saved = store.saveToolOutput('call_big', big);
    assert.equal(saved.truncated, true);
    assert.ok(saved.content.length <= 48000);
    assert.match(saved.content, /вывод сокращён/);
    assert.equal(fs.existsSync(saved.path), true);
    assert.equal(fs.readFileSync(saved.path, 'utf8').length, 60000);
    assert.equal(fs.statSync(saved.path).mode & 0o777, 0o600);
    assert.match(saved.path, /media[\\/]tool-outputs[\\/]call_big\.txt$/);

    const small = store.saveToolOutput('call_small', 'short');
    assert.equal(small.truncated, false);
    assert.equal(small.content, 'short');
    assert.equal(small.path, '');
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('backup encryption: AES-GCM round-trip, wrong password and plain ZIP compatibility', () => {
  const home = tempDir('melon-bk-home-');
  try {
    const store = new Store({ home });
    store.load();
    store.state.config.apiKey = 'sk-backup';
    store.state.config.baseURL = 'https://api.melon.su/v1';
    store.flush();
    const plain = maintenance.createBackup(store);
    assert.equal(maintenance.isEncryptedBackup(plain), false);
    assert.equal(Buffer.isBuffer(plain) && plain.length > 0, true);

    const encrypted = maintenance.createBackup(store, 'пароль-123');
    assert.equal(maintenance.isEncryptedBackup(encrypted), true);
    assert.equal(encrypted.subarray(0, 8).toString('utf8'), 'MELONBK1');
    assert.equal(encrypted.includes(Buffer.from('harness.json')), false);

    assert.throws(() => maintenance.restoreBackup(store, encrypted, 'wrong'), /Неверный пароль|повреждён/);
    assert.throws(() => maintenance.restoreBackup(store, encrypted, ''), /паролем/);

    store.state.config.apiKey = 'changed';
    store.flush();
    const restored = maintenance.restoreBackup(store, encrypted, 'пароль-123');
    assert.ok(restored >= 1);
    assert.equal(store.secretStore.get('config.apiKey'), 'sk-backup');
    const rebuilt = new Store({ home });
    rebuilt.load();
    assert.equal(rebuilt.state.config.apiKey, 'sk-backup');

    const plainRestored = maintenance.restoreBackup(store, plain, '');
    assert.ok(plainRestored >= 1);

    const dir = tempDir('melon-bk-controller-');
    const ws = tempDir('melon-bk-ws-');
    const controller = new AppController({ home: dir, defaultWorkspace: ws });
    try {
      controller.updateConfig({ apiKey: 'sk-ctl', baseURL: 'https://api.melon.su/v1' });
      const backup = controller.createBackup('pw');
      assert.equal(maintenance.isEncryptedBackup(backup), true);
      assert.throws(() => controller.restoreBackup(backup, 'bad'), /Неверный пароль/);
      controller.updateConfig({ apiKey: 'sk-new' });
      assert.ok(controller.restoreBackup(backup, 'pw') >= 1);
      assert.equal(controller.state.config.apiKey, 'sk-ctl');
    } finally {
      controller.cleanup();
      fs.rmSync(dir, { recursive: true, force: true });
      fs.rmSync(ws, { recursive: true, force: true });
    }
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('manifest Ed25519 signature: signed valid, tampered rejected, unsigned accepted', () => {
  const base = {
    schema: 1,
    version: '0.3.0',
    notes: 'test',
    assets: {
      x64: {
        url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.3.0/MelonHarness-0.3.0-linux-x64.AppImage',
        sha256: 'a'.repeat(64),
        size: 10
      }
    }
  };
  const signed = signManifest(base, signingKeyPem);
  assert.equal(signed.signature.algorithm, 'ed25519');
  assert.equal(verifyManifestSignature(signed, signingPublicKeyB64), true);
  const validated = validateManifest(signed, undefined, signingPublicKeyB64);
  assert.equal(validated.signed, true);
  assert.equal(validated.version, '0.3.0');

  const tampered = { ...signed, notes: 'tampered' };
  assert.equal(verifyManifestSignature(tampered, signingPublicKeyB64), false);
  assert.throws(() => validateManifest(tampered, undefined, signingPublicKeyB64), /подпись Ed25519 недействительна/);

  const badSig = { ...signed, signature: { ...signed.signature, value: Buffer.from('bad').toString('base64') } };
  assert.throws(() => validateManifest(badSig, undefined, signingPublicKeyB64), /недействительна/);
  assert.throws(() => validateManifest({ ...signed, signature: { algorithm: 'rsa', value: 'x' } }, undefined, signingPublicKeyB64), /некорректная подпись/);

  const unsigned = validateManifest(base);
  assert.equal(unsigned.signed, false);

  const pair = crypto.generateKeyPairSync('ed25519');
  const otherSigned = signManifest(base, pair.privateKey.export({ type: 'pkcs8', format: 'pem' }));
  assert.equal(verifyManifestSignature(otherSigned, signingPublicKeyB64), false);

  assert.equal(stableStringify({ b: 1, a: { d: 2, c: 3 } }), '{"a":{"c":3,"d":2},"b":1}');
  assert.deepEqual(
    canonicalManifest(signed).toString('utf8'),
    stableStringify({ ...base })
  );
});

test('window state validates bounds against displays and persists', () => {
  const displays = [{ workArea: { x: 0, y: 0, width: 1440, height: 900 } }];
  const clamped = normalizeBounds({ x: 99999, y: -5000, width: 100, height: 50 }, displays);
  assert.equal(clamped.width, 980);
  assert.equal(clamped.height, 640);
  assert.ok(clamped.x >= 0 && clamped.x + clamped.width <= 1440);
  assert.ok(clamped.y >= 0 && clamped.y + clamped.height <= 900);

  const offscreen = normalizeBounds({ x: 4000, y: 3000, width: 1200, height: 800 }, displays);
  assert.equal(offscreen.x, 120);
  assert.equal(offscreen.y, 50);

  const noDisplays = normalizeBounds({ width: 1320, height: 860 }, []);
  assert.equal(noDisplays.x, 300);
  assert.equal(noDisplays.y, 110);
  const dir = tempDir('melon-window-');
  try {
    const file = path.join(dir, 'window.json');
    saveWindowState(file, { bounds: { x: 10.4, y: 20.6, width: 1000, height: 700 }, isMaximized: true });
    const saved = loadWindowState(file);
    assert.equal(saved.bounds.x, 10);
    assert.equal(saved.bounds.y, 21);
    assert.equal(saved.isMaximized, true);
    assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('logger rotates 5 MB logs and returns a tail', () => {
  const home = tempDir('melon-log-');
  try {
    logger.configure(home);
    assert.match(logger.logPath(), /logs[\\/]melon-harness\.log$/);
    logger.log('info', 'hello', { a: 1 });
    assert.match(logger.tail(10), /\[INFO\] hello/);
    fs.writeFileSync(logger.logPath(), 'z'.repeat(logger.MAX_BYTES));
    logger.log('warn', 'after rotate');
    assert.equal(fs.existsSync(logger.logPath() + '.1'), true);
    assert.ok(fs.statSync(logger.logPath()).size < logger.MAX_BYTES);
    assert.match(logger.tail(5), /after rotate/);
    logger.log('error', 'line1');
    logger.log('error', 'line2');
    assert.match(logger.tail(1), /line2/);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('children registry registers, unregisters and cleans stale processes', async () => {
  const home = tempDir('melon-child-');
  const marker = `sleep ${20 + (process.pid % 20)}`;
  const child = spawn('/bin/sh', ['-c', marker], { stdio: 'ignore' });
  try {
    children.configure(home);
    children.register(child.pid, { command: marker });
    assert.equal(children.activeCount(), 1);
    const registry = children.registryPath();
    const data = JSON.parse(fs.readFileSync(registry, 'utf8'));
    assert.equal(data[0].pid, child.pid);

    const killed = children.cleanupStale(home);
    assert.equal(killed, 1);
    await new Promise((resolve) => setTimeout(resolve, 150));
    assert.equal(children.isAlive(child.pid), false);
    assert.equal(fs.existsSync(registry), false);

    children.register(child.pid, { command: marker });
    children.unregister(child.pid);
    assert.equal(children.activeCount(), 0);
  } finally {
    try { child.kill('SIGKILL'); } catch {}
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('agent batch groups read-only calls, bounds concurrency and preserves order', async () => {
  assert.equal(isParallelSafeTool('read_file'), true);
  assert.equal(isParallelSafeTool('write'), false);
  assert.ok(PARALLEL_SAFE_TOOLS.has('grep'));
  const calls = [
    { id: 'a', name: 'read' }, { id: 'b', name: 'grep' }, { id: 'c', name: 'glob' }, { id: 'd', name: 'read' },
    { id: 'w', name: 'write' }, { id: 'e', name: 'read' }
  ];
  const batches = batchToolCalls(calls, isParallelSafeTool, 3);
  assert.deepEqual(batches.map((batch) => batch.map((c) => c.id)), [['a', 'b', 'c'], ['d'], ['w'], ['e']]);
  const batches2 = batchToolCalls([{ id: '1', name: 'read' }, { id: '2', name: 'read' }, { id: 'w', name: 'bash' }, { id: '3', name: 'read' }], isParallelSafeTool, 3);
  assert.deepEqual(batches2.map((batch) => batch.map((c) => c.id)), [['1', '2'], ['w'], ['3']]);

  let active = 0;
  let peak = 0;
  const order = [];
  const started = Date.now();
  const results = await runWithConcurrency([1, 2, 3, 4, 5], 2, async (item) => {
    active++;
    peak = Math.max(peak, active);
    await new Promise((resolve) => setTimeout(resolve, 25));
    order.push(item);
    active--;
    return item * 10;
  });
  assert.equal(peak <= 2, true);
  assert.deepEqual(results, [10, 20, 30, 40, 50]);
  assert.equal(order.length, 5);
  assert.ok(Date.now() - started >= 60);
  assert.deepEqual(await runWithConcurrency([], 3, async (x) => x), []);
});

test('streamChat total timeout, retry callback and stable request body', async () => {
  let hits = 0;
  const { server, port } = await startServer((req, res) => {
    hits++;
    if (hits === 1) {
      res.writeHead(500, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: { message: 'fail' } }));
      return;
    }
    res.writeHead(200, { 'Content-Type': 'text/event-stream' });
    res.write('data: {"choices":[{"delta":{"content":"ok"}}]}\n\n');
    res.write('data: [DONE]\n\n');
    res.end();
  });
  try {
    const retries = [];
    const result = await streamChat({
      selection: { baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk', model: 'm' },
      messages: [{ role: 'user', content: 'hi' }],
      totalTimeoutMs: 5000,
      onRetry: (info) => retries.push(info)
    });
    assert.equal(result.content, 'ok');
    assert.equal(retries.length, 1);
    assert.equal(retries[0].stage, 'http');
    assert.equal(retries[0].status, 500);
  } finally {
    server.close();
  }

  const hanging = await startServer((req, res) => {
    res.writeHead(200, { 'Content-Type': 'text/event-stream' });
    res.write('data: {"choices":[{"delta":{"content":"part"}}]}\n\n');
  });
  try {
    await assert.rejects(() => streamChat({
      selection: { baseURL: `http://127.0.0.1:${hanging.port}/v1`, apiKey: 'sk', model: 'm' },
      messages: [{ role: 'user', content: 'hi' }],
      idleTimeoutMs: 5000,
      connectTimeoutMs: 2000,
      totalTimeoutMs: 120
    }), (error) => {
      assert.equal(error.name, 'StreamTimeoutError');
      assert.equal(error.code, 'STREAM_TOTAL_TIMEOUT');
      assert.equal(error.partial.content, 'part');
      assert.match(error.message, /общий лимит/);
      return true;
    });

    const nonStream = http.createServer((req, res) => {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.write('{"choices":[');
    });
    await new Promise((resolve) => nonStream.listen(0, '127.0.0.1', resolve));
    try {
      await assert.rejects(() => streamChat({
        selection: { baseURL: `http://127.0.0.1:${nonStream.address().port}/v1`, apiKey: 'sk', model: 'm' },
        messages: [{ role: 'user', content: 'hi' }],
        idleTimeoutMs: 5000,
        connectTimeoutMs: 2000,
        totalTimeoutMs: 120
      }), (error) => {
        assert.equal(error.code, 'STREAM_TOTAL_TIMEOUT');
        return true;
      });
    } finally {
      nonStream.closeAllConnections?.();
      nonStream.close();
    }
  } finally {
    hanging.server.closeAllConnections?.();
    hanging.server.close();
  }
});

test('controller: maxToolSteps, runtime/models caches, diagnostics and parallel tool order', async () => {
  const home = tempDir('melon-opt-home-');
  const workspace = tempDir('melon-opt-ws-');
  fs.writeFileSync(path.join(workspace, 'a.txt'), 'AAA');
  fs.writeFileSync(path.join(workspace, 'b.txt'), 'BBB');
  fs.writeFileSync(path.join(workspace, 'c.txt'), 'CCC');
  let modelHits = 0;
  let chatHits = 0;
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      if (req.url === '/v1/models') {
        modelHits++;
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ data: [{ id: 'mock-a' }, { id: 'mock-b' }] }));
        return;
      }
      if (req.url === '/v1/chat/completions') {
        chatHits++;
        const parsed = JSON.parse(body || '{}');
        res.writeHead(200, { 'Content-Type': 'text/event-stream' });
        if (chatHits === 1) {
          const names = ['read', 'read', 'read'];
          const files = ['a.txt', 'b.txt', 'c.txt'];
          for (let i = 0; i < 3; i++) {
            const args = JSON.stringify({ file_path: files[i] });
            res.write(`data: {"choices":[{"delta":{"tool_calls":[{"index":${i},"id":"call_${i}","type":"function","function":{"name":"${names[i]}","arguments":${JSON.stringify(args)}}}]}}]}\n\n`);
          }
          res.write('data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}\n\n');
        } else {
          res.write(`data: {"choices":[{"delta":{"content":"done-${Array.isArray(parsed.messages) ? parsed.messages.length : 0}"}}]}\n\n`);
          res.write('data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n');
        }
        res.write('data: [DONE]\n\n');
        res.end();
        return;
      }
      res.writeHead(404);
      res.end();
    });
  });
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    assert.equal(controller.state.config.maxToolSteps, 32);
    assert.throws(() => controller.updateConfig({ maxToolSteps: 0 }), /от 1 до 64/);
    assert.throws(() => controller.updateConfig({ maxToolSteps: 65 }), /от 1 до 64/);
    assert.equal(controller.updateConfig({ maxToolSteps: 2 }).maxToolSteps, 2);
    assert.throws(() => controller.updateConfig({ uiScale: 200 }), /от 90 до 130/);
    assert.equal(controller.updateConfig({ uiScale: 110 }).uiScale, 110);

    const firstState = controller.publicState();
    const secondState = controller.publicState();
    assert.equal(controller.cachedBundles(), controller.cachedBundles());
    assert.equal(controller.cachedCorePlugins(), controller.cachedCorePlugins());
    assert.equal(controller.listSkills(), controller.listSkills());
    assert.equal(firstState.runtime.skills, secondState.runtime.skills);
    assert.deepEqual(firstState.runtime.bundles, secondState.runtime.bundles);
    assert.deepEqual(firstState.runtime.plugins, secondState.runtime.plugins);
    const beforeSkills = controller.runtimeCache.skills;
    const project = controller.addProject(workspace);
    assert.equal(project.path, workspace);
    assert.notEqual(controller.runtimeCache.skills, beforeSkills, 'skills cache invalidated on project change');
    const beforePlugins = controller.runtimeCache.corePlugins;
    controller.togglePlugin('browser', false);
    assert.notEqual(controller.runtimeCache.corePlugins, beforePlugins, 'plugin cache invalidated on toggle');
    controller.togglePlugin('browser', true);
    controller.store.saveSchedules([{ id: 's1', title: 'test', prompt: 'p', nextRunAt: new Date().toISOString() }]);
    const schedulesFirst = controller.store.readSchedules();
    assert.equal(controller.store.readSchedules(), schedulesFirst, 'schedules reused while file is unchanged');
    controller.store.saveSchedules([]);
    assert.notEqual(controller.store.readSchedules(), schedulesFirst, 'schedules cache invalidated on save');
    assert.deepEqual(controller.store.readTeam(), []);

    controller.updateConfig({ baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', selectedModel: 'mock-a', toolsEnabled: true });
    const firstModels = await controller.listModels();
    assert.equal(firstModels.source, 'remote');
    assert.equal(modelHits, 1);
    const cachedModels = await controller.listModels();
    assert.equal(cachedModels.source, 'cache');
    assert.equal(modelHits, 1);
    const key = controller.state.config.baseURL;
    const entry = controller.modelsCache.get(key);
    assert.ok(entry);
    entry.updatedAt = Date.now() - controller.modelsCacheTtl - 1;
    const refreshed = await controller.listModels();
    assert.equal(refreshed.source, 'remote');
    assert.equal(modelHits, 2);

    controller.updateConfig({ maxToolSteps: 32 });
    const thread = controller.createThread({ projectID: null });
    await controller.sendMessage({ threadID: thread.id, text: 'Прочитай три файла' });
    const deadline = Date.now() + 8000;
    while ((controller.runningAgents.size > 0 || thread.messages.length < 3) && Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 25));
    }
    const latest = controller.state.threads.find((t) => t.id === thread.id);
    const toolMessage = latest.messages.find((m) => m.role === 'assistant' && m.toolCalls.length === 3);
    assert.ok(toolMessage, 'assistant message with three tool calls');
    assert.deepEqual(toolMessage.toolCalls.map((c) => c.name), ['read', 'read', 'read']);
    assert.match(toolMessage.toolCalls[0].result, /AAA/);
    assert.match(toolMessage.toolCalls[1].result, /BBB/);
    assert.match(toolMessage.toolCalls[2].result, /CCC/);
    assert.equal(toolMessage.toolCalls.every((c) => c.isError === false), true);
    const final = latest.messages[latest.messages.length - 1];
    assert.equal(final.role, 'assistant');
    assert.match(final.text, /done-/);

    const diagnostics = controller.diagnosticsText();
    assert.match(diagnostics, /Запросов к модели:/);
    assert.match(diagnostics, /Последние шаги агента:/);
    assert.match(diagnostics, /read · \d+ мс/);
    assert.match(diagnostics, /Секреты:/);
    assert.match(diagnostics, /Журнал: /);
    assert.match(diagnostics, /Размер harness\.json: /);

    const bigCall = { id: 'call_cap', name: 'read', result: '' };
    controller.applyToolCallResult(bigCall, { content: 'y'.repeat(52000), isError: false }, 12);
    assert.equal(bigCall.truncated, true);
    assert.ok(bigCall.result.length <= 48000);
    assert.equal(fs.existsSync(bigCall.outputPath), true);
  } finally {
    await controller.cleanup();
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('controller maxToolSteps stops a tool loop and emits progress events', async () => {
  const home = tempDir('melon-opt-steps-home-');
  const workspace = tempDir('melon-opt-steps-ws-');
  const progress = [];
  let hits = 0;
  const { server, port } = await startServer((req, res) => {
    req.resume();
    req.on('end', () => {
      hits++;
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      const args = JSON.stringify({ file_path: 'loop.txt' });
      res.write(`data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_${hits}","type":"function","function":{"name":"glob","arguments":${JSON.stringify(args)}}}]}}]}\n\n`);
      res.write('data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}\n\n');
      res.write('data: [DONE]\n\n');
      res.end();
    });
  });
  const controller = new AppController({
    home,
    defaultWorkspace: workspace,
    emit: (channel, payload) => { if (channel === 'chat:progress') progress.push(payload); }
  });
  try {
    controller.updateConfig({ baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', selectedModel: 'mock', maxToolSteps: 2, toolsEnabled: true });
    const thread = controller.createThread({ projectID: null });
    await controller.sendMessage({ threadID: thread.id, text: 'loop' });
    const deadline = Date.now() + 8000;
    while (controller.runningAgents.size > 0 && Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 25));
    }
    assert.equal(hits, 2);
    assert.deepEqual(progress.map((p) => p.step), [1, 2]);
    const latest = controller.state.threads.find((t) => t.id === thread.id);
    const last = latest.messages[latest.messages.length - 1];
    assert.equal(last.isError, true);
    assert.match(last.errorNotice, /лимит 2 раундов/);
    assert.match(controller.agentDiagnostics().join('\n'), /glob/);
  } finally {
    await controller.cleanup();
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('run_code worker keeps the main event loop responsive and cancellation terminates it', async () => {
  const home = tempDir('melon-opt-rc-home-');
  const workspace = tempDir('melon-opt-rc-ws-');
  const store = new Store({ home });
  const state = store.load();
  const registry = new ToolRegistry({ store, mcp: { servers: () => [], callTool: async () => ({ content: '', isError: false }) } });
  const jobs = new JobManager();
  const thread = { id: 't', title: 'T', messages: [], todos: [], goal: null, goalDone: false };
  state.threads.push(thread);
  state.selectedThreadID = thread.id;
  const ctx = { state, store, mcp: {}, jobs, thread, workspaceRoot: workspace, accessMode: 'workspaceWrite', planModePending: false, save: () => {} };
  try {
    let ticked = false;
    const timer = setTimeout(() => { ticked = true; }, 30);
    const result = await registry.execute('run_code', {
      code: '(() => { const end = Date.now() + 250; while (Date.now() < end) {} return "done"; })()',
      timeoutMs: 2000
    }, ctx);
    clearTimeout(timer);
    assert.equal(ticked, true, 'main loop stays responsive while run_code runs');
    assert.match(result.content, /Результат: done/);

    const abort = new AbortController();
    const started = Date.now();
    const pending = registry.execute('run_code', {
      code: '(() => { const end = Date.now() + 5000; while (Date.now() < end) {} return "late"; })()',
      timeoutMs: 8000
    }, { ...ctx, signal: abort.signal });
    setTimeout(() => abort.abort(), 60);
    const aborted = await pending;
    assert.equal(aborted.isError, true);
    assert.match(aborted.content, /отменён/i);
    assert.ok(Date.now() - started < 2500);
  } finally {
    jobs.terminateAll();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});


test('MCP and LSP sessions are pooled, expire after TTL, invalidate on config and closeAll', async () => {
  const home = tempDir('melon-pool-home-');
  const workspace = tempDir('melon-pool-ws-');
  try {
    const store = new Store({ home });
    store.load();
    const mcp = new McpService(store);
    const mcpFixture = path.join(__dirname, 'fixtures', 'mock-mcp-server.js');
    mcp.saveServer({ id: 'mock', command: process.execPath, arguments: [mcpFixture], enabled: true });
    const mcpServer = mcp.serverFor('mock');
    const first = await mcp.perform(mcpServer, { type: 'call', tool: 'echo', arguments: { text: 'a' } }, 8000, workspace);
    assert.equal(first.isError, false);
    assert.equal(mcp.pool.size, 1);
    const firstEntry = [...mcp.pool.values()][0];
    const firstSession = firstEntry.session;
    const firstPid = firstSession.proc ? firstSession.proc.pid : null;
    const second = await mcp.perform(mcpServer, { type: 'call', tool: 'echo', arguments: { text: 'b' } }, 8000, workspace);
    assert.equal(second.content, 'echo:b');
    assert.equal(mcp.pool.size, 1);
    assert.equal([...mcp.pool.values()][0].session, firstSession, 'MCP stdio session reused');
    assert.equal(firstSession.proc ? firstSession.proc.pid : null, firstPid);

    mcp.saveServer({ id: 'mock', command: process.execPath, arguments: [mcpFixture], enabled: true });
    assert.equal(mcp.pool.size, 0, 'MCP config save invalidates pooled sessions');
    const third = await mcp.perform(mcpServer, { type: 'call', tool: 'echo', arguments: { text: 'c' } }, 8000, workspace);
    assert.equal(third.isError, false);
    assert.equal(mcp.pool.size, 1);

    mcp.sessionTTL = 40;
    const ttlKey = [...mcp.pool.keys()][0];
    const ttlEntry = mcp.pool.get(ttlKey);
    mcp.armIdle(ttlKey, ttlEntry);
    await new Promise((resolve) => setTimeout(resolve, 140));
    assert.equal(mcp.pool.size, 0, 'MCP idle TTL drops the session');
    assert.equal(ttlEntry.session.closed, true);
    mcp.closeAll();

    const lsp = new LspService(store);
    const lspFixture = path.join(__dirname, 'fixtures', 'mock-lsp-server.js');
    const lspFile = path.join(workspace, 'app.js');
    fs.writeFileSync(lspFile, 'function mockFn() {\n  return 1;\n}\n');
    fs.writeFileSync(store.lspFile, JSON.stringify({
      servers: [{ id: 'mock', extensions: ['js'], command: process.execPath, arguments: [lspFixture] }]
    }));
    const hover1 = await lsp.hover(lspFile, 1, 3, { root: workspace });
    assert.match(hover1, /Mock hover info/);
    assert.equal(lsp.pool.size, 1);
    const lspSession = [...lsp.pool.values()][0].session;
    const hover2 = await lsp.hover(lspFile, 1, 3, { root: workspace });
    assert.match(hover2, /Mock hover info/);
    assert.equal(lsp.pool.size, 1);
    assert.equal([...lsp.pool.values()][0].session, lspSession, 'LSP stdio session reused');
    lsp.closeAll();
    assert.equal(lsp.pool.size, 0);
    assert.equal(lspSession.closed, true);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});
