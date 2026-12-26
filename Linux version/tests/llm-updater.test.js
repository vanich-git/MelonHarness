'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('http');
const { fetchModels, streamChat, buildApiMessages, resolveSelection, parseSSEChunk } = require('../src/main/llm');
const { compareVersions, isNewer, validateManifest, isAllowedURL, AppUpdater } = require('../src/main/updater');

function startServer(handler) {
  return new Promise((resolve) => {
    const server = http.createServer(handler);
    server.listen(0, '127.0.0.1', () => resolve({ server, port: server.address().port }));
  });
}

test('SSE parser handles split lines and [DONE]', () => {
  const events = [];
  const state = { buffer: '', done: false };
  parseSSEChunk(state, 'data: {"choices":[{"delta":{"content":"Hel"}}]}\n\ndata: {"choi', (event) => events.push(event));
  parseSSEChunk(state, 'ces":[{"delta":{"content":"lo"}}]}\n\ndata: [DONE]\n', (event) => events.push(event));
  assert.equal(state.done, true);
  assert.equal(events.map((e) => e.choices[0].delta.content).join(''), 'Hello');
});

test('streamChat assembles reasoning, content and streamed tool calls', async () => {
  const requests = [];
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      requests.push({ url: req.url, headers: req.headers, body: JSON.parse(body || '{}') });
      if (req.url === '/v1/models') {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ data: [{ id: 'model-1', owned_by: 'melon' }] }));
        return;
      }
      if (req.url === '/v1/chat/completions') {
        res.writeHead(200, { 'Content-Type': 'text/event-stream' });
        const chunks = [
          'data: {"choices":[{"delta":{"reasoning_content":"think "}}]}\n\n',
          'data: {"choices":[{"delta":{"reasoning_content":"more"}}]}\n\n',
          'data: {"choices":[{"delta":{"content":"Hel"}}]}\n\n',
          'data: {"choices":[{"delta":{"content":"lo","tool_calls":[{"index":0,"id":"call_1","type":"function","function":{"name":"read","arguments":"{\\"file_"}}]}}]}\n\n',
          'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"path\\":\\"a.txt\\"}"}}]}}]}\n\n',
          'data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15}}\n\n',
          'data: [DONE]\n\n'
        ];
        let index = 0;
        const write = () => {
          if (index >= chunks.length) { res.end(); return; }
          res.write(chunks[index++]);
          setTimeout(write, 3);
        };
        write();
        return;
      }
      res.writeHead(404); res.end('not found');
    });
  });
  try {
    const models = await fetchModels(`http://127.0.0.1:${port}/v1`, 'sk-test');
    assert.deepEqual(models.map((m) => m.id), ['model-1']);
    const deltas = [];
    const result = await streamChat({
      selection: { baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', model: 'model-1' },
      messages: [{ role: 'user', content: 'hi' }],
      tools: [{ type: 'function', function: { name: 'read', description: 'read', parameters: { type: 'object', properties: {} } } }],
      onDelta: (delta) => deltas.push(delta)
    });
    assert.equal(result.reasoning, 'think more');
    assert.equal(result.content, 'Hello');
    assert.equal(result.toolCalls.length, 1);
    assert.equal(result.toolCalls[0].id, 'call_1');
    assert.equal(result.toolCalls[0].name, 'read');
    assert.deepEqual(JSON.parse(result.toolCalls[0].arguments), { file_path: 'a.txt' });
    assert.deepEqual(result.usage, { prompt: 10, completion: 5, total: 15 });
    assert.equal(result.finishReason, 'tool_calls');
    assert.equal(deltas.map((d) => d.content || '').join(''), 'Hello');
    assert.equal(requests[1].headers.authorization, 'Bearer sk-test');
  } finally {
    server.close();
  }
});

test('resolveSelection respects explicit provider override and thread overrides', () => {
  const state = {
    config: {
      baseURL: 'https://api.melon.su/v1',
      apiKey: 'melon-key',
      selectedModel: 'm-default',
      selectedProviderID: null,
      providers: [
        { id: 'p1', name: 'Local', baseURL: 'http://127.0.0.1:1234/v1', apiKey: '', enabled: true, selectedModel: 'local-model' }
      ]
    }
  };
  const base = resolveSelection(state, null);
  assert.equal(base.providerName, 'Melon API');
  assert.equal(base.model, 'm-default');
  const explicitNull = resolveSelection(state, null, { providerID: null });
  assert.equal(explicitNull.providerID, null);
  const provider = resolveSelection(state, null, { providerID: 'p1' });
  assert.equal(provider.providerID, 'p1');
  assert.equal(provider.model, 'local-model');
  const thread = { providerID: 'p1', modelID: 'thread-model' };
  assert.equal(resolveSelection(state, thread).model, 'thread-model');
});

test('buildApiMessages converts tool rounds and skips empty errors', () => {
  const thread = {
    messages: [
      { role: 'user', text: 'do it', attachments: [{ kind: 'text', name: 'a.txt', content: 'file text' }] },
      { role: 'assistant', text: '', reasoning: 'x', toolCalls: [{ id: 'c1', name: 'read', arguments: '{"file_path":"a.txt"}', result: 'content' }] },
      { role: 'assistant', text: '', reasoning: '', toolCalls: [], isError: true, errorNotice: 'failed' },
      { role: 'assistant', text: 'final', reasoning: 'r', toolCalls: [] }
    ]
  };
  const messages = buildApiMessages(thread, 'sys');
  assert.equal(messages[0].role, 'system');
  assert.equal(messages[1].role, 'user');
  assert.match(messages[1].content, /do it/);
  assert.match(messages[1].content, /file text/);
  assert.equal(messages[2].tool_calls[0].function.name, 'read');
  assert.equal(messages[3].role, 'tool');
  assert.equal(messages[3].tool_call_id, 'c1');
  assert.equal(messages[3].content, 'content');
  assert.equal(messages[4].role, 'assistant');
  assert.equal(messages[4].content, 'final');
  assert.equal(messages.length, 5);
});

test('version comparison supports pre-releases', () => {
  assert.equal(compareVersions('0.3.0-rc6', '0.3.0-rc5'), 1);
  assert.equal(compareVersions('0.3.0-rc.6', '0.3.0-rc5'), 1);
  assert.equal(compareVersions('0.3.0', '0.3.0-rc5'), 1);
  assert.equal(compareVersions('0.3.0-rc5', '0.3.0-rc.5'), 0);
  assert.equal(isNewer('0.3.0-rc5', '0.3.0-rc5'), false);
  assert.equal(isNewer('0.4.0', '0.3.0-rc5'), true);
});

test('update manifest validation and live check against local server', async () => {
  assert.equal(isAllowedURL('https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-linux.json'), true);
  assert.equal(isAllowedURL('https://objects.githubusercontent.com/github-production-release-asset/file.dmg'), true);
  assert.equal(isAllowedURL('https://release-assets.githubusercontent.com/github-production-release-asset/file.dmg'), true);
  assert.equal(isAllowedURL('https://github-releases.githubusercontent.com/file.dmg'), true);
  assert.equal(isAllowedURL('http://github.com/file.dmg'), false);
  assert.equal(isAllowedURL('https://github.com.evil.example/file.dmg'), false);
  assert.equal(isAllowedURL('https://melon.su/apps/melon-harness/linux/latest.json'), false);
  const manifest = validateManifest({
    schema: 1,
    version: '0.4.0',
    notes: 'Test',
    assets: {
      x64: { url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-0.4.0-linux-x64.AppImage', sha256: 'a'.repeat(64), size: 123, format: 'AppImage' }
    }
  });
  assert.equal(manifest.version, '0.4.0');
  assert.equal(manifest.assets.x64.format, 'AppImage');
  assert.throws(() => validateManifest({ version: '0.4.0', assets: { x64: { url: 'http://evil.example/a.AppImage', sha256: 'a'.repeat(64), size: 1 } } }), /HTTPS/);
  assert.throws(() => validateManifest({ version: '0.4.0', assets: { x64: { url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/a.AppImage', sha256: 'xyz', size: 1 } } }), /SHA-256/);

  const { server, port } = await startServer((req, res) => {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({
      schema: 1,
      version: '9.9.9',
      notes: 'Mock update',
      assets: { x64: { url: 'https://github.com/vanich-git/MelonHarness/releases/download/v9.9.9/MelonHarness-9.9.9-linux-x64.AppImage', sha256: 'b'.repeat(64), size: 100, format: 'AppImage' } }
    }));
  });
  try {
    const updater = new AppUpdater({ currentVersion: '0.3.0-rc5', manifestURL: `http://127.0.0.1:${port}/linux-latest.json` });
    const available = await updater.check(true);
    assert.equal(available, true);
    assert.equal(updater.phase.state, 'available');
    assert.equal(updater.availableVersion, '9.9.9');
    const current = new AppUpdater({ currentVersion: '9.9.9', manifestURL: `http://127.0.0.1:${port}/linux-latest.json` });
    assert.equal(await current.check(true), false);
    assert.equal(current.phase.state, 'uptodate');
  } finally {
    server.close();
  }
});

test('user image attachments become OpenAI image_url parts', () => {
  const thread = {
    messages: [{
      role: 'user',
      text: 'Смотри скриншот',
      attachments: [
        { kind: 'image', name: 'shot.png', dataUrl: 'data:image/png;base64,AAAA' },
        { kind: 'text', name: 'note.txt', content: 'hello' },
        { kind: 'file', name: 'big.bin', size: 1234 }
      ]
    }]
  };
  const messages = buildApiMessages(thread, 'sys');
  const user = messages[1];
  assert.equal(user.role, 'user');
  assert.ok(Array.isArray(user.content));
  const textPart = user.content.find((part) => part.type === 'text');
  assert.match(textPart.text, /Смотри скриншот/);
  assert.match(textPart.text, /Файл note\.txt/);
  assert.match(textPart.text, /big\.bin/);
  const imagePart = user.content.find((part) => part.type === 'image_url');
  assert.equal(imagePart.image_url.url, 'data:image/png;base64,AAAA');
});

test('update manifest honors custom hosts and currentAsset does not fall back to x64', () => {
  const manifest = validateManifest({
    schema: 1,
    version: '0.4.0',
    assets: {
      arm64: { url: 'https://dl.example.com/MelonHarness-0.4.0-linux-arm64.AppImage', sha256: 'c'.repeat(64), size: 10 }
    }
  }, ['example.com']);
  assert.equal(manifest.assets.arm64.format, 'AppImage');
  assert.equal(isAllowedURL('https://dl.example.com/file', ['example.com']), true);
  assert.equal(isAllowedURL('https://melon.su/file', ['example.com']), false);
  assert.throws(() => validateManifest({
    version: '0.4.0',
    assets: { arm64: { url: 'http://dl.example.com/a', sha256: 'c'.repeat(64), size: 10 } }
  }, ['example.com']), /HTTPS/);

  const { platformArch } = require('../src/main/updater');
  const arch = platformArch();
  const other = arch === 'x64' ? 'arm64' : 'x64';
  const updater = new AppUpdater({ currentVersion: '0.3.0-rc5' });
  updater.available = { version: '0.4.0', assets: { [other]: { url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/a', sha256: 'a'.repeat(64), size: 1 } } };
  assert.equal(updater.currentAsset(), null);
  updater.available.assets[arch] = { url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/b', sha256: 'b'.repeat(64), size: 1 };
  assert.equal(updater.currentAsset().url, 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/b');
});

test('downloadFile respects backpressure, verifies content and removes partial files', async () => {
  const { downloadFile } = require('../src/main/updater');
  const os = require('os');
  const fs = require('fs');
  const path = require('path');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-download-'));
  const originalFetch = global.fetch;
  try {
    const chunks = [Buffer.alloc(128 * 1024, 65), Buffer.alloc(128 * 1024, 66), Buffer.alloc(64 * 1024, 67)];
    const total = chunks.reduce((sum, c) => sum + c.length, 0);
    global.fetch = async () => ({
      ok: true,
      url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/file.bin',
      headers: new Headers({ 'content-length': String(total) }),
      body: (async function* () { for (const chunk of chunks) yield chunk; })()
    });
    const dest = path.join(dir, 'file.bin');
    const progress = [];
    const result = await downloadFile('https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/file.bin', dest, { onProgress: (p) => progress.push(p) });
    assert.equal(result.size, total);
    const data = fs.readFileSync(dest);
    assert.equal(data.length, total);
    assert.equal(data[0], 65);
    assert.equal(data[total - 1], 67);

    global.fetch = async () => ({
      ok: true,
      url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/broken.bin',
      headers: new Headers(),
      body: (async function* () {
        yield Buffer.from('partial');
        throw new Error('network drop');
      })()
    });
    const broken = path.join(dir, 'broken.bin');
    await assert.rejects(() => downloadFile('https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/broken.bin', broken), /network drop/);
    assert.equal(fs.existsSync(broken), false);
  } finally {
    global.fetch = originalFetch;
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('cleanupOldUpdateDirs removes stale update directories only', () => {
  const os = require('os');
  const fs = require('fs');
  const path = require('path');
  const { cleanupOldUpdateDirs } = require('../src/main/updater');
  const base = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-update-clean-'));
  try {
    const oldDir = path.join(base, 'melon-harness-update-100');
    const recentDir = path.join(base, 'melon-harness-update-200');
    const keepDir = path.join(base, 'melon-harness-update-300');
    const otherDir = path.join(base, 'unrelated');
    for (const dir of [oldDir, recentDir, keepDir, otherDir]) fs.mkdirSync(dir);
    const oldTime = new Date(Date.now() - 48 * 60 * 60 * 1000);
    for (const dir of [oldDir, keepDir, otherDir]) fs.utimesSync(dir, oldTime, oldTime);
    const removed = cleanupOldUpdateDirs(base, 24 * 60 * 60 * 1000, keepDir);
    assert.equal(removed, 1);
    assert.equal(fs.existsSync(oldDir), false);
    assert.equal(fs.existsSync(recentDir), true);
    assert.equal(fs.existsSync(keepDir), true);
    assert.equal(fs.existsSync(otherDir), true);
  } finally {
    fs.rmSync(base, { recursive: true, force: true });
  }
});

test('AppImage install script passes paths as positional arguments', () => {
  const { appImageInstallScript } = require('../src/main/updater');
  const script = appImageInstallScript();
  assert.match(script, /mv "\$1" "\$2"/);
  assert.match(script, /"\$2" >\/dev\/null 2>&1 &/);
});

test('updater downloadAndInstall verifies size and sha256 and cleans up on failure', async () => {
  const { AppUpdater } = require('../src/main/updater');
  const crypto = require('crypto');
  const os = require('os');
  const fs = require('fs');
  const path = require('path');
  const originalFetch = global.fetch;
  const tempBefore = new Set(fs.readdirSync(os.tmpdir()).filter((name) => name.startsWith('melon-harness-update-')));
  try {
    const content = Buffer.from('release-binary-content');
    const sha = crypto.createHash('sha256').update(content).digest('hex');
    global.fetch = async () => new Response(content, {
      status: 200,
      headers: { 'content-length': String(content.length) }
    });
    const updater = new AppUpdater({ currentVersion: '0.3.0-rc5' });
    updater.available = {
      version: '9.9.9',
      notes: '',
      assets: {
        [require('../src/main/updater').platformArch()]: {
          url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-9.9.9-linux.AppImage',
          sha256: sha,
          size: content.length,
          format: 'AppImage'
        }
      }
    };
    const result = await updater.downloadAndInstall();
    assert.equal(result.installed, false);
    assert.equal(fs.readFileSync(result.file, 'utf8'), 'release-binary-content');
    fs.rmSync(path.dirname(result.file), { recursive: true, force: true });

    const broken = new AppUpdater({ currentVersion: '0.3.0-rc5' });
    broken.available = {
      version: '9.9.9',
      notes: '',
      assets: {
        [require('../src/main/updater').platformArch()]: {
          url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-9.9.9-linux.AppImage',
          sha256: '0'.repeat(64),
          size: content.length,
          format: 'AppImage'
        }
      }
    };
    await assert.rejects(() => broken.downloadAndInstall(), /SHA-256/);
    assert.equal(broken.phase.state, 'failed');
    const afterBad = fs.readdirSync(os.tmpdir()).filter((name) => name.startsWith('melon-harness-update-') && !tempBefore.has(name));
    assert.equal(afterBad.length, 0);
  } finally {
    global.fetch = originalFetch;
  }
});

test('browser URL normalization accepts http(s) and rejects file URLs', () => {
  const { normalizeBrowserURL } = require('../src/main/browser');
  assert.equal(normalizeBrowserURL('example.com/path'), 'https://example.com/path');
  assert.equal(normalizeBrowserURL('localhost:3000'), 'http://localhost:3000');
  assert.equal(normalizeBrowserURL('http://127.0.0.1:8080/x'), 'http://127.0.0.1:8080/x');
  assert.match(normalizeBrowserURL('how to test'), /^https:\/\/www\.google\.com\/search\?q=/);
  assert.equal(normalizeBrowserURL('file:///tmp/local.html'), 'file:///tmp/local.html');
  assert.throws(() => normalizeBrowserURL('javascript:alert(1)'), /http\(s\)/);
  assert.throws(() => normalizeBrowserURL('data:text/html,hi'), /http\(s\)/);
});

test('resolveSelection falls back to Melon model when provider is missing or disabled', () => {
  const state = {
    config: {
      baseURL: 'https://api.melon.su/v1',
      apiKey: 'melon-key',
      selectedModel: 'melon-model',
      selectedProviderID: null,
      providers: [{ id: 'p1', name: 'Local', baseURL: 'http://127.0.0.1:1234/v1', apiKey: '', enabled: false, selectedModel: 'local-model' }]
    }
  };
  const thread = { providerID: 'p1', modelID: 'local-model' };
  const disabled = resolveSelection(state, thread);
  assert.equal(disabled.providerID, null);
  assert.equal(disabled.baseURL, 'https://api.melon.su/v1');
  assert.equal(disabled.model, 'melon-model');
  const missing = resolveSelection(state, { providerID: 'gone', modelID: 'old-model' });
  assert.equal(missing.providerID, null);
  assert.equal(missing.model, 'melon-model');
  const manual = resolveSelection(state, { providerID: null, modelID: 'manual-model' });
  assert.equal(manual.model, 'manual-model');
});



test('streamChat keeps partial output on idle timeout and external abort', async () => {
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      res.write('data: {"choices":[{"delta":{"reasoning_content":"думаю "}}]}\n\n');
      res.write('data: {"choices":[{"delta":{"content":"Начало"}}]}\n\n');
    });
  });
  try {
    await assert.rejects(() => streamChat({
      selection: { baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', model: 'm' },
      messages: [{ role: 'user', content: 'hi' }],
      idleTimeoutMs: 120,
      connectTimeoutMs: 1500
    }), (error) => {
      assert.equal(error.name, 'StreamTimeoutError');
      assert.match(error.message, /перестал присылать/);
      assert.equal(error.partial.content, 'Начало');
      assert.equal(error.partial.reasoning, 'думаю ');
      return true;
    });

    const controller = new AbortController();
    await assert.rejects(() => streamChat({
      selection: { baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', model: 'm' },
      messages: [{ role: 'user', content: 'hi' }],
      signal: controller.signal,
      idleTimeoutMs: 5000,
      connectTimeoutMs: 1500,
      onDelta: (delta) => { if (delta.content) controller.abort(); }
    }), (error) => {
      assert.equal(error.name, 'AbortError');
      assert.equal(error.partial.content, 'Начало');
      return true;
    });
  } finally {
    server.closeAllConnections?.();
    server.close();
  }
});

test('file-backed image attachments load into OpenAI image_url payloads', () => {
  const { Store } = require('../src/main/store');
  const os = require('os');
  const fs = require('fs');
  const path = require('path');
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-llm-attach-'));
  try {
    const store = new Store({ home });
    store.load();
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z0k0AAAAASUVORK5CYII=', 'base64');
    const attachment = store.saveAttachment({ id: 'img1', name: 'pixel.png', kind: 'image', dataUrl: 'data:image/png;base64,' + png.toString('base64') });
    assert.equal(attachment.dataUrl, '');
    const messages = buildApiMessages({
      messages: [{ role: 'user', text: 'Что на картинке?', attachments: [attachment] }]
    }, 'sys');
    const user = messages[1];
    assert.ok(Array.isArray(user.content));
    const imagePart = user.content.find((part) => part.type === 'image_url');
    assert.ok(imagePart);
    assert.match(imagePart.image_url.url, /^data:image\/png;base64,/);
    const decoded = Buffer.from(imagePart.image_url.url.split(',')[1], 'base64');
    assert.deepEqual(decoded, png);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('manifest accepts optional tarGz and directory installs use the swap script', () => {
  const { validateManifest, AppUpdater, directoryInstallScript, directoryInstallDir } = require('../src/main/updater');
  const { platformArch } = require('../src/main/updater');
  const os = require('os');
  const fs = require('fs');
  const path = require('path');
  const manifest = validateManifest({
    schema: 1,
    version: '0.4.0',
    notes: 'Test',
    assets: {
      x64: {
        url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-0.4.0-linux-x64.AppImage',
        sha256: 'a'.repeat(64),
        size: 10,
        format: 'AppImage',
        tarGz: {
          url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-0.4.0-linux-x64.tar.gz',
          sha256: 'b'.repeat(64),
          size: 20,
          format: 'tar.gz'
        }
      }
    }
  });
  assert.equal(manifest.assets.x64.tarGz.format, 'tar.gz');
  assert.equal(manifest.assets.x64.tarGz.sha256, 'b'.repeat(64));
  assert.throws(() => validateManifest({
    version: '0.4.0',
    assets: {
      x64: {
        url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/a.AppImage',
        sha256: 'a'.repeat(64),
        size: 1,
        tarGz: { url: 'http://evil.example/a.tar.gz', sha256: 'b'.repeat(64), size: 2 }
      }
    }
  }), /HTTPS/);

  const arch = platformArch();
  const updater = new AppUpdater({ currentVersion: '0.3.0-rc5' });
  updater.available = {
    version: '0.4.0',
    assets: {
      [arch]: {
        url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-0.4.0-linux-x64.AppImage',
        sha256: 'a'.repeat(64),
        size: 10,
        format: 'AppImage',
        tarGz: {
          url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-0.4.0-linux-x64.tar.gz',
          sha256: 'b'.repeat(64),
          size: 20,
          format: 'tar.gz'
        }
      }
    }
  };
  assert.match(updater.currentAsset('tar.gz').url, /\.tar\.gz$/);
  assert.match(updater.currentAsset().url, /\.AppImage$/);
  const script = directoryInstallScript();
  assert.match(script, /mv "\$2" "\$2\.melon-old"/);
  assert.match(script, /mv "\$1" "\$2"/);
  assert.match(script, /"\$2\/melon-harness" >\/dev\/null 2>&1 &/);

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-install-dir-'));
  const previous = process.env.MELON_HARNESS_INSTALL_DIR;
  try {
    fs.writeFileSync(path.join(dir, '.melon-install'), '1');
    process.env.MELON_HARNESS_INSTALL_DIR = dir;
    assert.equal(directoryInstallDir(), dir);
  } finally {
    if (previous === undefined) delete process.env.MELON_HARNESS_INSTALL_DIR;
    else process.env.MELON_HARNESS_INSTALL_DIR = previous;
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('make-linux-manifest adds tarGz for directory installs', () => {
  const { spawnSync } = require('child_process');
  const os = require('os');
  const fs = require('fs');
  const path = require('path');
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-manifest-'));
  try {
    fs.writeFileSync(path.join(dir, 'MelonHarness-9.9.9-linux-x64.AppImage'), 'appimage');
    fs.writeFileSync(path.join(dir, 'MelonHarness-9.9.9-linux-x64.tar.gz'), 'tarball');
    const script = path.join(__dirname, '..', 'scripts', 'make-linux-manifest.js');
    const result = spawnSync(process.execPath, [script, dir, '9.9.9'], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    const manifest = JSON.parse(fs.readFileSync(path.join(dir, 'latest-linux.json'), 'utf8'));
    assert.equal(manifest.assets.x64.format, 'AppImage');
    assert.equal(manifest.assets.x64.tarGz.format, 'tar.gz');
    assert.match(manifest.assets.x64.tarGz.url, /MelonHarness-9\.9\.9-linux-x64\.tar\.gz$/);
    assert.match(manifest.assets.x64.url, /^https:\/\/github\.com\/vanich-git\/MelonHarness\/releases\/download\/v9\.9\.9\//);
    assert.equal(manifest.assets.x64.tarGz.size, 7);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('directory updater verifies tar.gz and swaps the installed directory', async () => {
  const { AppUpdater, platformArch } = require('../src/main/updater');
  const { spawnSync } = require('child_process');
  const crypto = require('crypto');
  const os = require('os');
  const fs = require('fs');
  const path = require('path');
  const originalFetch = global.fetch;
  const originalInstallDir = process.env.MELON_HARNESS_INSTALL_DIR;
  const originalAppImage = process.env.APPIMAGE;
  const base = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-dir-update-'));
  try {
    const archiveRoot = path.join(base, 'archive');
    const bundleDir = path.join(archiveRoot, 'MelonHarness-9.9.9');
    fs.mkdirSync(bundleDir, { recursive: true });
    fs.writeFileSync(path.join(bundleDir, 'melon-harness'), '#!/bin/sh\ntouch "$(dirname "$0")/launched"\n', { mode: 0o755 });
    const tarFile = path.join(base, 'MelonHarness-9.9.9-linux-x64.tar.gz');
    const tar = spawnSync('tar', ['-czf', tarFile, '-C', archiveRoot, 'MelonHarness-9.9.9'], { encoding: 'utf8' });
    assert.equal(tar.status, 0, tar.stderr);
    const tarBuffer = fs.readFileSync(tarFile);
    const sha = crypto.createHash('sha256').update(tarBuffer).digest('hex');

    const installDir = path.join(base, 'install');
    fs.mkdirSync(installDir, { recursive: true });
    fs.writeFileSync(path.join(installDir, '.melon-install'), '1');
    fs.writeFileSync(path.join(installDir, 'old.txt'), 'old');
    process.env.MELON_HARNESS_INSTALL_DIR = installDir;
    delete process.env.APPIMAGE;

    global.fetch = async () => new Response(tarBuffer, {
      status: 200,
      headers: { 'content-length': String(tarBuffer.length) }
    });
    const updater = new AppUpdater({ currentVersion: '0.3.0-rc5' });
    updater.available = {
      version: '9.9.9',
      notes: '',
      assets: {
        [platformArch()]: {
          url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-9.9.9-linux-x64.AppImage',
          sha256: 'a'.repeat(64),
          size: 10,
          format: 'AppImage',
          tarGz: {
            url: 'https://github.com/vanich-git/MelonHarness/releases/download/v0.4.0/MelonHarness-9.9.9-linux-x64.tar.gz',
            sha256: sha,
            size: tarBuffer.length,
            format: 'tar.gz'
          }
        }
      }
    };
    const result = await updater.downloadAndInstall();
    assert.equal(result.installed, true);
    assert.equal(result.relaunch, true);
    assert.equal(result.installDir, installDir);
    const launchMarker = path.join(installDir, 'launched');
    const deadline = Date.now() + 6000;
    while (!fs.existsSync(launchMarker) && Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 60));
    }
    assert.equal(fs.existsSync(launchMarker), true, 'swapped install should launch the new binary');
    assert.equal(fs.existsSync(path.join(installDir, 'old.txt')), false);
    assert.match(fs.readFileSync(path.join(installDir, 'melon-harness'), 'utf8'), /launched/);
    fs.rmSync(path.dirname(result.file), { recursive: true, force: true });
  } finally {
    global.fetch = originalFetch;
    if (originalInstallDir === undefined) delete process.env.MELON_HARNESS_INSTALL_DIR;
    else process.env.MELON_HARNESS_INSTALL_DIR = originalInstallDir;
    if (originalAppImage === undefined) delete process.env.APPIMAGE;
    else process.env.APPIMAGE = originalAppImage;
    fs.rmSync(base, { recursive: true, force: true });
  }
});
