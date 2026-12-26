'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const {
  ToolRegistry, JobManager, PLUGIN_DEFINITIONS, toolDefs, CANONICAL_TOOL_NAMES, LEGACY_TOOL_NAMES
} = require('../src/main/tools');
const { Store } = require('../src/main/store');
const { McpService } = require('../src/main/mcp');
const { LspService } = require('../src/main/lsp');
const { BundleService, createZipBuffer, extractZipBuffer } = require('../src/main/bundles');
const { RemoteConnectionService } = require('../src/main/remote');
const { AppController } = require('../src/main/app-controller');
const { buildApiMessages, resolveSelection, streamChat } = require('../src/main/llm');
const { parseDeepSeekExport } = require('../src/main/deepseek-import');

function startServer(handler) {
  return new Promise((resolve) => {
    const server = http.createServer(handler);
    server.listen(0, '127.0.0.1', () => resolve({ server, port: server.address().port }));
  });
}

function setupContext() {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-parity-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-parity-ws-'));
  const store = new Store({ home });
  const state = store.load();
  const mcp = new McpService(store);
  const lsp = new LspService(store);
  const registry = new ToolRegistry({ store, mcp });
  const jobs = new JobManager();
  const thread = { id: 'thread-parity', title: 'Parity', messages: [], todos: [], goal: null, goalDone: false, planApproved: false };
  state.threads.push(thread);
  state.selectedThreadID = thread.id;
  const context = (extra = {}) => ({
    state, store, mcp, lsp, jobs, thread, workspaceRoot: workspace, defaultWorkspacePath: workspace,
    accessMode: 'workspaceWrite', planModePending: false, save: () => store.save(),
    askUserQuestion: async () => ({ answers: {}, skipped: true }),
    sendToThread: async () => {},
    terminals: { list: () => [], open: () => ({ id: 't1', title: 'Terminal', cwd: workspace, info: () => ({ id: 't1', running: true }) }), read: () => '', write: () => {}, signal: () => 'ok', close: () => true },
    ...extra
  });
  return {
    home, workspace, store, state, mcp, lsp, registry, jobs, thread, context,
    cleanup() {
      try { mcp.closeAll(); } catch {}
      try { lsp.closeAll(); } catch {}
      jobs.terminateAll();
      fs.rmSync(home, { recursive: true, force: true });
      fs.rmSync(workspace, { recursive: true, force: true });
    }
  };
}

test('tool contract matches DeepSeek Harness 0.3.0-rc5 (88 canonical, 37 legacy aliases)', () => {
  assert.equal(CANONICAL_TOOL_NAMES.length, 88);
  assert.equal(LEGACY_TOOL_NAMES.length, 37);
  const registry = new ToolRegistry();
  const state = { config: { toolsEnabled: true, accessMode: 'workspaceWrite', disabledPlugins: [] }, threads: [], projects: [] };
  const schemas = registry.schemas({ state, thread: { id: 't', chatMode: false }, accessMode: 'workspaceWrite', planModePending: false, hasProject: true });
  const names = schemas.map((s) => s.function.name);
  assert.equal(names.length, 88);
  assert.equal(new Set(names).size, 88);
  assert.deepEqual([...names].sort(), [...CANONICAL_TOOL_NAMES].sort());
  for (const legacy of LEGACY_TOOL_NAMES) {
    assert.ok(names.includes(legacy) === false, `${legacy} must not be model-facing`);
    const def = registry.definition(legacy);
    assert.ok(def, `legacy ${legacy} must resolve`);
  }
  for (const plugin of PLUGIN_DEFINITIONS) {
    for (const tool of plugin.tools) {
      assert.ok(CANONICAL_TOOL_NAMES.includes(tool), `plugin ${plugin.id} lists unknown tool ${tool}`);
      assert.ok(toolDefs.some((d) => d.name === tool && d.plugin === plugin.id && !d.hidden), `tool ${tool} missing definition for plugin ${plugin.id}`);
    }
  }
  for (const name of CANONICAL_TOOL_NAMES) {
    const def = toolDefs.find((d) => d.name === name && !d.hidden);
    assert.ok(def, `canonical ${name} missing`);
    assert.ok(PLUGIN_DEFINITIONS.some((p) => p.id === def.plugin && p.tools.includes(name)), `canonical ${name} missing from plugin manifest`);
  }
});

test('DeepSeek chat export parser supports conversations and mapping payloads', () => {
  const conversations = parseDeepSeekExport(JSON.stringify([
    { title: 'Импорт DeepSeek', messages: [{ role: 'user', content: 'Привет' }, { role: 'assistant', content: 'Здравствуйте' }] }
  ]), { projectID: null });
  assert.equal(conversations.length, 1);
  assert.equal(conversations[0].title, 'Импорт DeepSeek');
  assert.deepEqual(conversations[0].messages.map((m) => m.text), ['Привет', 'Здравствуйте']);
  const mapping = parseDeepSeekExport(JSON.stringify({
    title: 'Ветка',
    mapping: {
      a: { message: { id: 'a', author: { role: 'user' }, content: { parts: [{ text: 'Вопрос' }] }, create_time: 1 } },
      b: { message: { id: 'b', author: { role: 'assistant' }, content: { parts: [{ text: 'Ответ' }] }, create_time: 2 } }
    }
  }), { projectID: null });
  assert.equal(mapping.length, 1);
  assert.deepEqual(mapping[0].messages.map((m) => m.text), ['Вопрос', 'Ответ']);
  assert.equal(parseDeepSeekExport(JSON.stringify({ title: 'Empty', messages: [{}] })).length, 0);
});

test('session query tools, host tools and workspace dependencies work', async () => {
  const env = setupContext();
  try {
    const ctx = env.context();
    env.thread.messages = [
      { id: 'm1', role: 'user', text: 'Найди ошибку в файле', createdAt: new Date().toISOString(), toolCalls: [] },
      { id: 'm2', role: 'assistant', text: 'Сейчас проверю', createdAt: new Date().toISOString(), toolCalls: [{ id: 'c1', name: 'grep', arguments: '{"pattern":"error"}', result: 'ok' }] },
      { id: 'm3', role: 'assistant', text: 'Готово: ошибка исправлена', createdAt: new Date().toISOString(), toolCalls: [] }
    ];
    let result = await env.registry.execute('session_event_read', { seq: 2, before: 1, after: 1 }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /Сейчас проверю/);
    assert.match(result.content, /Найди ошибку/);
    result = await env.registry.execute('session_event_search', { query: 'ошибк', seq_from: 1, seq_to: 2 }, ctx);
    assert.match(result.content, /#1/);
    assert.doesNotMatch(result.content, /#3/);
    result = await env.registry.execute('session_event_trace', { seq: 2 }, ctx);
    assert.match(result.content, /grep/);
    result = await env.registry.execute('session_search', { query: 'исправлена' }, ctx);
    assert.match(result.content, /thread-parity/);
    result = await env.registry.execute('session_trace', {}, ctx);
    assert.match(result.content, /корневая/);
    result = await env.registry.execute('list_host', {}, ctx);
    assert.match(result.content, /local/);
    result = await env.registry.execute('change_host', { host: 'local' }, ctx);
    assert.match(result.content, /Linux/);
    result = await env.registry.execute('change_host', { host: 'remote-x' }, ctx);
    assert.equal(result.isError, true);

    const depDir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-dep-'));
    const project = { id: 'p1', name: 'Demo', path: env.workspace, dependencies: [] };
    env.state.projects.push(project);
    env.thread.projectID = project.id;
    result = await env.registry.execute('workspace_dependencies', { add: depDir }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, new RegExp(depDir.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')));
    assert.deepEqual(project.dependencies, [depDir]);
    result = await env.registry.execute('load_workspace_dependencies', {}, ctx);
    assert.match(result.content, /дополнительные папки/);
    result = await env.registry.execute('workspace_dependencies', { remove: depDir }, ctx);
    assert.equal(result.isError, false);
    assert.deepEqual(project.dependencies, []);
    fs.rmSync(depDir, { recursive: true, force: true });
  } finally {
    env.cleanup();
  }
});

test('LSP tools and legacy aliases query a mock stdio language server', async () => {
  const env = setupContext();
  try {
    const fixture = path.join(__dirname, 'fixtures', 'mock-lsp-server.js');
    fs.writeFileSync(path.join(env.workspace, 'app.js'), 'function mockFn() {\n  return 1;\n}\n');
    fs.writeFileSync(env.store.lspFile, JSON.stringify({
      servers: [{ id: 'mock', extensions: ['js'], command: process.execPath, arguments: [fixture] }]
    }));
    const ctx = env.context();
    let result = await env.registry.execute('lsp_diagnostics', { file_path: 'app.js' }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /mock diagnostic/);
    result = await env.registry.execute('lsp_hover', { file_path: 'app.js', line: 1, character: 3 }, ctx);
    assert.match(result.content, /Mock hover info/);
    result = await env.registry.execute('lsp_definition', { file_path: 'app.js', line: 1, character: 3 }, ctx);
    assert.match(result.content, /\/tmp\/mock\.js:4:5/);
    result = await env.registry.execute('lsp_symbols', { file_path: 'app.js' }, ctx);
    assert.match(result.content, /mockFn/);
    result = await env.registry.execute('lsp_completion', { file_path: 'app.js', line: 1, character: 3 }, ctx);
    assert.match(result.content, /mockCompletion/);
    result = await env.registry.execute('lsp', { operation: 'goToDefinition', file_path: 'app.js', line: 1, character: 3 }, ctx);
    assert.match(result.content, /\/tmp\/mock\.js:4:5/);
    result = await env.registry.execute('lsp', { operation: 'findReferences', file_path: 'app.js', line: 1, character: 3 }, ctx);
    assert.match(result.content, /\/tmp\/mock\.js:2:3/);
    result = await env.registry.execute('lsp', { operation: 'hover', file_path: 'app.js', line: 1, character: 3 }, ctx);
    assert.match(result.content, /Mock hover info/);
    result = await env.registry.execute('lsp_diagnostics', { file_path: 'unknown.txt' }, ctx);
    assert.equal(result.isError, true);
  } finally {
    env.cleanup();
  }
});

test('bundles install from folder/zip, expose MCP servers and protect melon-core', async () => {
  const env = setupContext();
  try {
    const bundleService = new BundleService(env.store);
    const source = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-bundle-src-'));
    fs.writeFileSync(path.join(source, 'bundle.json'), JSON.stringify({
      id: 'android-tools', title: 'Android Tools', version: '1.2.3', description: 'Test',
      mcpServers: [{ id: 'mock', command: process.execPath, arguments: [path.join(__dirname, 'fixtures', 'mock-mcp-server.js')] }]
    }));
    fs.writeFileSync(path.join(source, 'README.md'), 'bundle');
    const message = await bundleService.install({ source });
    assert.match(message, /android-tools/);
    const listed = bundleService.list();
    assert.equal(listed.some((b) => b.id === 'android-tools' && b.valid), true);
    assert.equal(env.mcp.servers().some((s) => s.id === 'android-tools/mock' && s.readOnly), true);
    const result = await env.mcp.perform(env.mcp.serverFor('android-tools/mock'), { type: 'tools' }, 8000, env.workspace);
    assert.match(result.content, /echo/);

    const zipBuffer = createZipBuffer({
      'zipped/bundle.json': JSON.stringify({ id: 'zipped', title: 'Zipped', version: '1.0.0', mcpServers: [{ id: 'srv', command: 'node', arguments: ['x.js'] }] }),
      'zipped/readme.txt': 'ok'
    });
    const zipPath = path.join(env.home, 'zipped.zip');
    fs.writeFileSync(zipPath, zipBuffer);
    await bundleService.install({ path: zipPath });
    assert.equal(bundleService.list().some((b) => b.id === 'zipped' && b.valid), true);
    assert.throws(() => extractZipBuffer(createZipBuffer({ '../evil.txt': 'x' }), fs.mkdtempSync(path.join(os.tmpdir(), 'melon-zip-'))), /недопустимый путь/);
    assert.throws(() => bundleService.remove('melon-core'), /встроенный/);
    assert.throws(() => bundleService.remove('../x'), /id/);
    bundleService.remove('zipped');
    assert.equal(bundleService.list().some((b) => b.id === 'zipped'), false);

    const versions = bundleService.setExemption('1.0.0', true);
    assert.deepEqual(versions, ['1.0.0']);
    const { server, port } = await startServer((req, res) => {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ bundles: [{ id: 'remote-bundle', title: 'Remote', version: '2.0.0', downloadURL: 'https://melon.su/b.zip' }] }));
    });
    try {
      const market = await bundleService.marketplace(`http://127.0.0.1:${port}/plugins.json`);
      assert.equal(market[0].id, 'remote-bundle');
      const toolResult = await env.registry.execute('plugin_manager', { action: 'list_marketplace', url: `http://127.0.0.1:${port}/plugins.json` }, env.context());
      assert.match(toolResult.content, /remote-bundle/);
    } finally {
      server.close();
      fs.rmSync(source, { recursive: true, force: true });
    }
    bundleService.remove('android-tools');
  } finally {
    env.cleanup();
  }
});

test('MCP HTTP OAuth client_credentials adds Bearer token and preserve config on edit', async () => {
  const tokenRequests = [];
  const mcpAuth = [];
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      if (req.url === '/token') {
        tokenRequests.push(body);
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ access_token: 'oauth-token', expires_in: 300 }));
        return;
      }
      if (req.url === '/mcp') {
        mcpAuth.push(req.headers.authorization || '');
        const message = JSON.parse(body || '{}');
        res.setHeader('Content-Type', 'application/json');
        if (message.method === 'initialize') {
          res.end(JSON.stringify({ jsonrpc: '2.0', id: message.id, result: { capabilities: {} } }));
        } else if (message.method === 'notifications/initialized') {
          res.statusCode = 202; res.end('');
        } else if (message.method === 'tools/list') {
          res.end(JSON.stringify({ jsonrpc: '2.0', id: message.id, result: { tools: [{ name: 'oauth_tool' }] } }));
        } else {
          res.end(JSON.stringify({ jsonrpc: '2.0', id: message.id, result: {} }));
        }
        return;
      }
      res.statusCode = 404; res.end('not found');
    });
  });
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-mcp-oauth-'));
  try {
    const store = new Store({ home });
    store.load();
    const mcp = new McpService(store);
    const saved = mcp.saveServer({
      id: 'oauth-srv', name: 'OAuth', url: `http://127.0.0.1:${port}/mcp`, enabled: true,
      oauth: { token_url: `http://127.0.0.1:${port}/token`, client_id: 'cid', client_secret: 'secret', scope: 'read' }
    });
    assert.equal(saved.oauth.client_id, 'cid');
    const result = await mcp.perform(saved, { type: 'tools' }, 5000, home);
    assert.match(result.content, /oauth_tool/);
    assert.equal(tokenRequests.length, 1);
    assert.match(tokenRequests[0], /grant_type=client_credentials/);
    assert.equal(mcpAuth.every((value) => value === 'Bearer oauth-token'), true);
    const edited = mcp.saveServer({ id: 'oauth-srv', name: 'OAuth 2', url: `http://127.0.0.1:${port}/mcp`, enabled: true });
    assert.equal(edited.oauth.token_url, `http://127.0.0.1:${port}/token`);
    const cleared = mcp.saveServer({ id: 'oauth-srv', name: 'OAuth 3', url: `http://127.0.0.1:${port}/mcp`, enabled: true, oauth: null });
    assert.equal(cleared.oauth, null);
  } finally {
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('remote connection server serves status, pairing and message endpoints', async () => {
  const store = new Store({ home: fs.mkdtempSync(path.join(os.tmpdir(), 'melon-remote-')) });
  store.load();
  const messages = [];
  const remote = new RemoteConnectionService(store, {
    onMessage: (text) => messages.push(text),
    statusProvider: () => ({ thread: 'Test', model: 'mock' })
  });
  try {
    let status = await remote.start();
    assert.equal(status.running, true);
    assert.ok(status.port > 0);
    const base = `http://127.0.0.1:${status.port}`;
    const landing = await fetch(base + '/');
    assert.equal(landing.status, 200);
    assert.match(await landing.text(), /Melon Harness/);
    let response = await fetch(base + '/api/status');
    assert.equal(response.status, 401);
    response = await fetch(base + '/api/status', { headers: { 'X-Melon-Token': status.token } });
    assert.equal(response.status, 200);
    const data = await response.json();
    assert.equal(data.app, 'Melon Harness');
    assert.equal(data.thread, 'Test');
    response = await fetch(base + '/api/message', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Melon-Token': status.token }, body: JSON.stringify({ text: 'Привет с телефона' }) });
    assert.equal(response.status, 200);
    assert.deepEqual(messages, ['Привет с телефона']);
    response = await fetch(base + '/api/pair', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Melon-Token': status.token }, body: JSON.stringify({ name: 'iPhone' }) });
    const paired = await response.json();
    assert.equal(paired.ok, true);
    assert.ok(paired.token);
    response = await fetch(base + '/api/status', { headers: { 'X-Melon-Token': paired.token } });
    assert.equal(response.status, 200);
    remote.revokeDevice(paired.deviceId);
    response = await fetch(base + '/api/status', { headers: { 'X-Melon-Token': paired.token } });
    assert.equal(response.status, 401);
    remote.stop();
    assert.equal(remote.status().running, false);
  } finally {
    remote.close();
    fs.rmSync(store.home, { recursive: true, force: true });
  }
});

test('IM media tools and Telegram transport sync/send against a mock API', async () => {
  const env = setupContext();
  try {
    const ctx = env.context();
    fs.writeFileSync(path.join(env.workspace, 'doc.txt'), 'медиа-файл');
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII=', 'base64');
    fs.writeFileSync(path.join(env.workspace, 'pic.png'), png);
    await env.registry.execute('im_send', { chat_id: 'melon', text: 'local-message' }, ctx);
    let result = await env.registry.execute('im_send_file', { chat_id: 'melon', path: 'doc.txt' }, ctx);
    assert.equal(result.isError, false);
    const mediaID = (result.content.match(/media id: ([0-9.]+)/) || [])[1];
    assert.ok(mediaID);
    result = await env.registry.execute('im_read_file', { chat_id: 'melon', id: mediaID }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /im-media/);
    const savedPath = path.join(env.workspace, 'im-media');
    assert.equal(fs.readdirSync(savedPath).some((name) => name.endsWith('doc.txt')), true);
    result = await env.registry.execute('im_send_file', { chat_id: 'melon', path: 'pic.png' }, ctx);
    const imageID = (result.content.match(/media id: ([0-9.]+)/) || [])[1];
    result = await env.registry.execute('im_read_image', { chat_id: 'melon', id: imageID }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /Изображение/);
    result = await env.registry.execute('im_read_file', { chat_id: 'melon', id: '999.9' }, ctx);
    assert.equal(result.isError, true);

    const sentMessages = [];
    const { server, port } = await startServer((req, res) => {
      let body = '';
      req.on('data', (chunk) => { body += chunk; });
      req.on('end', () => {
        res.setHeader('Content-Type', 'application/json');
        if (req.url.includes('/getUpdates')) {
          res.end(JSON.stringify({ ok: true, result: [{
            update_id: 101,
            message: { message_id: 55, chat: { id: 777, title: 'Telegram Test' }, from: { username: 'tester' }, text: 'Привет из Telegram', date: 1700000000 }
          }] }));
        } else if (req.url.includes('/sendMessage')) {
          sentMessages.push(JSON.parse(body || '{}'));
          res.end(JSON.stringify({ ok: true, result: { message_id: 77 } }));
        } else {
          res.end(JSON.stringify({ ok: true, result: {} }));
        }
      });
    });
    try {
      fs.writeFileSync(env.store.imTransportFile, JSON.stringify({ type: 'telegram', token: 'secret-token', api_base: `http://127.0.0.1:${port}` }), { mode: 0o600 });
      result = await env.registry.execute('im_sync', {}, ctx);
      assert.equal(result.isError, false);
      assert.match(result.content, /новых сообщений 1/);
      result = await env.registry.execute('im_sync', {}, ctx);
      assert.match(result.content, /новых сообщений 0/);
      result = await env.registry.execute('im_read', { chat_id: 'telegram-777' }, ctx);
      assert.match(result.content, /Привет из Telegram/);
      result = await env.registry.execute('im_send', { chat_id: 'telegram-777', text: 'Ответ в Telegram' }, ctx);
      assert.equal(result.isError, false);
      assert.match(result.content, /message_id 77/);
      assert.doesNotMatch(result.content, /secret-token/);
      assert.equal(sentMessages[0].chat_id, '777');
      assert.equal(sentMessages[0].text, 'Ответ в Telegram');
    } finally {
      server.close();
    }
  } finally {
    env.cleanup();
  }
});

test('workflow engine runs agent/pipeline/parallel hooks with schema validation', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-wf-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-wf-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    controller.runSubagent = async (task) => {
      if (String(task.prompt).includes('json')) return { content: '```json\n{"ok":true}\n```', isError: false };
      return { content: 'done:' + task.prompt, isError: false };
    };
    const thread = controller.createThread({ projectID: null });
    const result = await controller.runWorkflow(thread, {
      script: `
        phase('audit');
        const one = await agent('one');
        const mapped = await pipeline([1, 2], (x) => x * 2);
        const par = await parallel([async () => 'x', async () => { throw new Error('bad'); }]);
        const structured = await agent('json', { schema: { type: 'object', properties: { ok: { type: 'boolean' } }, required: ['ok'] } });
        log('finished');
        return { one, mapped, par, structured, args };
      `,
      meta: { name: 'test-flow', description: 'test' },
      args: { files: ['a.js'] }
    });
    assert.equal(result.isError, false);
    assert.match(result.content, /Журнал:/);
    assert.match(result.content, /"files": \[/);
    const jsonText = result.content.slice(result.content.indexOf('Результат: ') + 'Результат: '.length);
    const parsed = JSON.parse(jsonText.slice(0, jsonText.lastIndexOf('\nWorkflow')));
    assert.equal(parsed.one, 'done:one');
    assert.deepEqual(parsed.mapped, [2, 4]);
    assert.deepEqual(parsed.par, ['x', null]);
    assert.deepEqual(parsed.structured, { ok: true });
    assert.deepEqual(parsed.args, { files: ['a.js'] });

    const badSchema = await controller.runWorkflow(thread, {
      script: `return await agent('json', { schema: { type: 'string' } });`,
      meta: { name: 'bad', description: 'bad' }
    });
    assert.equal(badSchema.isError, true);
    assert.match(badSchema.content, /JSON Schema/);
    const failure = await controller.runWorkflow(thread, { script: `throw new Error('boom');`, meta: { name: 'err', description: 'err' } });
    assert.equal(failure.isError, true);
    assert.match(failure.content, /boom/);
  } finally {
    controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('subagent runs a full tool loop and is persisted in state', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-sub-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-sub-ws-'));
  let callCount = 0;
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      if (req.url !== '/v1/chat/completions') { res.statusCode = 404; res.end('no'); return; }
      callCount++;
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      if (callCount === 1) {
        res.write('data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_s","type":"function","function":{"name":"write","arguments":"{\\"file_path\\":\\"sub.txt\\",\\"content\\":\\"from subagent\\"}"}}]}}]}\n\n');
      } else {
        res.write('data: {"choices":[{"delta":{"content":"Субагент готов"}}]}\n\n');
      }
      res.write('data: [DONE]\n\n');
      res.end();
    });
  });
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    controller.updateConfig({ baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', selectedModel: 'mock-model' });
    const thread = controller.createThread({ projectID: null });
    const result = await controller.runSubagent({ description: 'Write file', prompt: 'Создай sub.txt', name: 'writer' }, thread);
    assert.equal(result.isError, false);
    assert.match(result.content, /Субагент готов/);
    assert.equal(fs.readFileSync(path.join(workspace, 'sub.txt'), 'utf8'), 'from subagent');
    assert.equal(controller.state.subagentRuns.length, 1);
    const run = controller.state.subagentRuns[0];
    assert.equal(run.status, 'completed');
    assert.equal(run.name, 'writer');
    assert.equal(run.messages.some((m) => m.role === 'assistant' && (m.toolCalls || []).some((c) => c.name === 'write' && !c.isError)), true);
    const agents = controller.listAgents();
    assert.equal(agents.some((a) => a.name === 'writer' && a.status === 'inactive'), true);
    const wait = await controller.waitSubagents(thread, 200);
    assert.match(wait, /timedOut: false/);
    controller.store.flush();
    const persisted = JSON.parse(fs.readFileSync(path.join(home, 'harness.json'), 'utf8'));
    assert.equal(persisted.subagentRuns.length, 1);
  } finally {
    await controller.cleanup();
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('queue, compact, context trimming and provider model options work together', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-ctx-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-ctx-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    const thread = controller.createThread({ projectID: null });
    controller.runningAgents.set(thread.id, { abortController: new AbortController(), startedAt: Date.now() });
    const queued = await controller.sendMessage({ threadID: thread.id, text: 'в очереди' });
    assert.equal(queued.queued, true);
    assert.equal(thread.queue.length, 1);
    const itemID = thread.queue[0].id;
    controller.updateQueuedMessage(thread.id, itemID, 'очередь обновлена');
    assert.equal(thread.queue[0].text, 'очередь обновлена');
    controller.removeQueuedMessage(thread.id, itemID);
    assert.equal(thread.queue.length, 0);
    controller.runningAgents.delete(thread.id);

    thread.messages = [
      { id: 'u1', role: 'user', text: 'Первый запрос про файл a.txt', createdAt: new Date().toISOString(), toolCalls: [] },
      { id: 'a1', role: 'assistant', text: '', createdAt: new Date().toISOString(), toolCalls: [{ id: 'c1', name: 'read', arguments: '{"file_path":"a.txt"}', result: 'x'.repeat(50000) }] },
      { id: 'a2', role: 'assistant', text: 'Первый ответ', createdAt: new Date().toISOString(), toolCalls: [] },
      { id: 'u2', role: 'user', text: 'Последний вопрос', createdAt: new Date().toISOString(), toolCalls: [] }
    ];
    const info = controller.contextInfo(thread);
    assert.ok(info.estimatedTokens > 0);
    assert.equal(info.compactable !== undefined || info.canCompact !== undefined, true);
    const compacted = await controller.compactThread(thread.id);
    assert.equal(compacted.compacted, true);
    assert.equal(thread.compactedCount, 3);
    assert.match(thread.summary, /Первый запрос/);
    const messages = buildApiMessages(thread, 'system', [], { contextWindow: 128000, model: 'mock' });
    assert.equal(messages[0].role, 'system');
    assert.match(messages[0].content, /Сводка предыдущих ходов/);
    assert.equal(messages.some((m) => m.role === 'user' && m.content.includes('Последний вопрос')), true);
    assert.equal(messages.some((m) => m.role === 'user' && m.content.includes('Первый запрос')), false);

    const bigThread = {
      messages: Array.from({ length: 30 }, (_, index) => ({
        role: index % 2 === 0 ? 'user' : 'assistant',
        text: (index % 2 === 0 ? 'Запрос ' : 'Ответ ') + String(index) + ' ' + 'x'.repeat(2000),
        toolCalls: index % 2 === 1 ? [{ id: 't' + index, name: 'read', arguments: '{}', result: 'y'.repeat(20000) }] : []
      }))
    };
    bigThread.messages.push({ role: 'user', text: 'Финальный вопрос', toolCalls: [] });
    const trimmed = buildApiMessages(bigThread, 'system prompt', [], { contextWindow: 4000, threshold: 0.8, model: 'mock' });
    assert.equal(trimmed[0].role, 'system');
    assert.equal(trimmed[trimmed.length - 1].content, 'Финальный вопрос');
    const total = trimmed.reduce((sum, m) => sum + (typeof m.content === 'string' ? m.content.length : 0), 0);
    assert.ok(total < 30000, 'trimmed context should stay bounded, got ' + total);
    for (const m of trimmed) if (m.role === 'tool') assert.ok(m.content.length <= 12001);

    const provider = controller.saveProvider({
      name: 'Effort', baseURL: 'https://example.com/v1', models: ['m1'],
      modelOptions: { m1: { contextWindow: 64000, maxOutputTokens: 2048, reasoningEffort: 'high' } }
    });
    const savedProvider = controller.state.config.providers.find((p) => p.id === provider.id);
    assert.equal(savedProvider.modelOptions.m1.reasoningEffort, 'high');
    const selection = resolveSelection(controller.state, null, { providerID: provider.id, modelID: 'm1' });
    assert.equal(selection.contextWindow, 64000);
    assert.equal(selection.maxOutputTokens, 2048);
    assert.equal(selection.reasoningEffort, 'high');
  } finally {
    await controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('streamChat retries 400 without stream_options and sends reasoning_effort/max tokens', async () => {
  const requests = [];
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      const parsed = JSON.parse(body || '{}');
      requests.push(parsed);
      if (requests.length === 1) {
        res.writeHead(400, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ error: { message: 'stream_options unsupported' } }));
        return;
      }
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      res.write('data: {"choices":[{"delta":{"content":"ok"}}]}\n\n');
      res.write('data: [DONE]\n\n');
      res.end();
    });
  });
  try {
    const result = await streamChat({
      selection: { baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk', model: 'm', maxOutputTokens: 1234, reasoningEffort: 'high' },
      messages: [{ role: 'user', content: 'hi' }]
    });
    assert.equal(result.content, 'ok');
    assert.equal(requests.length, 2);
    assert.ok(requests[0].stream_options);
    assert.equal('stream_options' in requests[1], false);
    assert.equal(requests[0].max_tokens, 1234);
    assert.equal(requests[0].reasoning_effort, 'high');
  } finally {
    server.close();
  }
});

test('file rename and image-mode toggle helpers behave safely', async () => {
  const env = setupContext();
  try {
    const ctx = env.context();
    fs.writeFileSync(path.join(env.workspace, 'old.txt'), 'data');
    const controller = new AppController({ home: env.home, defaultWorkspace: env.workspace });
    try {
      const renamed = await controller.renameEntry('old.txt', 'new.txt');
      assert.equal(renamed.path, 'new.txt');
      assert.equal(fs.existsSync(path.join(env.workspace, 'new.txt')), true);
      await assert.rejects(() => controller.renameEntry('new.txt', '../escape.txt'), /Некорректное имя/);
    } finally {
      controller.cleanup();
    }
    const message = { role: 'user', text: 'Смотри', attachments: [{ kind: 'image', name: 'a.png', dataUrl: 'data:image/png;base64,AAAA' }] };
    const withImage = buildApiMessages({ messages: [message] }, 'sys', [], { acceptImages: true });
    assert.ok(Array.isArray(withImage[1].content));
    const withoutImage = buildApiMessages({ messages: [message] }, 'sys', [], { acceptImages: false });
    assert.equal(typeof withoutImage[1].content, 'string');
    assert.match(withoutImage[1].content, /отправка изображений модели выключена/);
  } finally {
    env.cleanup();
  }
});

test('session_send_message accepts the text alias and cordis_inspect reports runtime state', async () => {
  const env = setupContext();
  try {
    const sent = [];
    const ctx = env.context({ sendToThread: async (threadID, text) => { sent.push({ threadID, text }); } });
    const result = await env.registry.execute('session_send_message', { session_id: env.thread.id, text: 'Привет из text' }, ctx);
    assert.equal(result.isError, false);
    assert.deepEqual(sent, [{ threadID: env.thread.id, text: 'Привет из text' }]);
    const missing = await env.registry.execute('session_send_message', { session_id: env.thread.id }, ctx);
    assert.equal(missing.isError, true);
    const inspect = await env.registry.execute('cordis_inspect', {}, ctx);
    assert.equal(inspect.isError, false);
    assert.match(inspect.content, /Инспекция Melon Harness/);
    assert.match(inspect.content, /канонических инструментов: 88/);
  } finally {
    env.cleanup();
  }
});

test('streamChat flushes a final SSE data line without a trailing newline', async () => {
  const { server, port } = await startServer((req, res) => {
    req.resume();
    req.on('end', () => {
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      res.end('data: {"choices":[{"delta":{"content":"Без перевода"}}]}');
    });
  });
  try {
    const selection = {
      providerID: null, providerName: 'Melon API', baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test',
      model: 'mock-model', contextWindow: 128000, maxOutputTokens: 0, reasoningEffort: ''
    };
    const result = await streamChat({ selection, messages: [{ role: 'user', content: 'hi' }], tools: [], signal: new AbortController().signal });
    assert.equal(result.content, 'Без перевода');
    assert.equal(result.toolCalls.length, 0);
  } finally {
    server.close();
  }
});

test('pause gate holds streamed deltas until resume; abort wakes paused reader', async () => {
  let releaseGate = null;
  let gateCalls = 0;
  const { server, port } = await startServer((req, res) => {
    res.writeHead(200, { 'Content-Type': 'text/event-stream' });
    res.write('data: {"choices":[{"delta":{"content":"part1"}}]}\n\n');
    setTimeout(() => {
      res.write('data: {"choices":[{"delta":{"content":"part2"},"finish_reason":"stop"}]}\n\n');
      res.write('data: [DONE]\n\n');
      res.end();
    }, 30);
  });
  try {
    const gate = () => {
      gateCalls++;
      if (gateCalls === 1) return Promise.resolve();
      if (!releaseGate) releaseGate = null;
      return new Promise((resolve) => { releaseGate = resolve; });
    };
    const deltas = [];
    const promise = streamChat({
      selection: { baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'k', model: 'm' },
      messages: [{ role: 'user', content: 'hi' }],
      signal: new AbortController().signal,
      gate,
      onDelta: (d) => { if (d.content) deltas.push(d.content); }
    });
    await new Promise((r) => setTimeout(r, 120));
    assert.deepEqual(deltas, ['part1'], 'second chunk is held while paused');
    assert.equal(typeof releaseGate, 'function');
    releaseGate();
    const result = await promise;
    assert.equal(result.content, 'part1part2');
  } finally {
    server.close();
  }
});

test('controller pause/resume, presented files and job snapshot helpers support Linux parity panels', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-pause-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-pause-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    const thread = controller.createThread({ projectID: null });
    const abortController = new AbortController();
    controller.runningAgents.set(thread.id, { abortController, startedAt: Date.now(), paused: false, pauseWaiters: [] });
    assert.equal(controller.pauseAgent(thread.id), true);
    assert.equal(controller.pauseAgent(thread.id), false, 'already paused');
    assert.deepEqual(controller.publicState().runtime.pausedThreadIDs, [thread.id]);
    assert.equal(controller.isAgentPaused(thread.id), true);
    let resumed = false;
    const waiting = controller.waitWhilePaused(thread.id, abortController.signal).then(() => { resumed = true; });
    await new Promise((r) => setTimeout(r, 10));
    assert.equal(resumed, false, 'waitWhilePaused blocks while paused');
    assert.equal(controller.resumeAgent(thread.id), true);
    await waiting;
    assert.equal(resumed, true);
    assert.deepEqual(controller.publicState().runtime.pausedThreadIDs, []);
    controller.runningAgents.delete(thread.id);

    controller.updateThread(thread.id, { presentedFiles: ['/tmp/result.md', '', 42] });
    assert.deepEqual(controller.state.threads.find((t) => t.id === thread.id).presentedFiles, ['/tmp/result.md', '42']);

    const slow = controller.jobs.start('sleep 5', workspace);
    const quick = controller.jobs.start('echo parity-job-output', workspace);
    await new Promise((r) => setTimeout(r, 250));
    const snapshot = controller.jobSnapshot(quick.id);
    assert.equal(snapshot.id, quick.id);
    assert.match(snapshot.output, /parity-job-output/);
    assert.equal(snapshot.command, 'echo parity-job-output');
    assert.equal(controller.jobSnapshot('missing-job'), null);
    assert.equal(controller.killBackgroundJob(slow.id), true);
    await new Promise((r) => setTimeout(r, 60));
    controller.clearFinishedJobs();
    const remaining = controller.publicState().runtime.jobs.map((j) => j.id);
    assert.ok(!remaining.includes(quick.id), 'finished jobs are cleared');
    assert.ok(!remaining.includes(slow.id), 'killed job is cleared once finished');
  } finally {
    try { controller.jobs.terminateAll(); } catch {}
    await controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('preload exposes pause and job snapshot channels', () => {
  const preload = fs.readFileSync(path.join(__dirname, '..', 'src', 'main', 'preload.js'), 'utf8');
  for (const channel of ['chat:pause', 'chat:resume', 'jobs:snapshot', 'jobs:kill', 'jobs:clear-finished']) {
    assert.ok(preload.includes(`'${channel}'`), `preload channel ${channel}`);
  }
});
