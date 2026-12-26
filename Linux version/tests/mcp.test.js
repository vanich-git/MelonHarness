'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { Store } = require('../src/main/store');
const {
  McpService, parseCodexTOML, parseClaudeJSON,   formatToolsFormat, formatResourceTemplatesFormat, formatPromptsFormat, connectorServer, CONNECTOR_PRESETS
} = require('../src/main/mcp');

test('Codex TOML parser reads stdio, HTTP and env sections', () => {
  const sample = `
[mcp_servers.fs]
command = "npx"
args = ["-y", "@modelcontextprotocol/server-filesystem", "/tmp/work"]
env = { "TOKEN" = "abc", "MODE" = "ro" }

[mcp_servers.fs.env]
EXTRA = "yes"

[mcp_servers.remote]
url = "https://example.com/mcp"
`;
  const parsed = parseCodexTOML(sample);
  assert.equal(parsed.length, 2);
  assert.equal(parsed[0].id, 'fs');
  assert.equal(parsed[0].command, 'npx');
  assert.deepEqual(parsed[0].arguments, ['-y', '@modelcontextprotocol/server-filesystem', '/tmp/work']);
  assert.equal(parsed[0].environment.TOKEN, 'abc');
  assert.equal(parsed[0].environment.EXTRA, 'yes');
  assert.equal(parsed[1].id, 'remote');
  assert.equal(parsed[1].url, 'https://example.com/mcp');
});

test('Claude JSON parser reads root and project servers', () => {
  const sample = JSON.stringify({
    mcpServers: {
      fs: { command: 'npx', args: ['-y', 'server'], env: { A: '1' } },
      remote: { url: 'https://example.com/mcp', headers: { Authorization: 'Bearer tok' } }
    },
    projects: {
      '/work': { mcpServers: { 'project-mcp': { command: 'node', args: ['srv.js'] } } }
    }
  });
  const parsed = parseClaudeJSON(sample);
  assert.equal(parsed.length, 3);
  const remote = parsed.find((s) => s.id === 'remote');
  assert.equal(remote.token, 'tok');
  const project = parsed.find((s) => s.id === 'project-mcp');
  assert.equal(project.command, 'node');
  assert.deepEqual(project.arguments, ['srv.js']);
});

test('MCP formatters include tool arguments and resource templates', () => {
  const tools = formatToolsFormat([{ name: 'echo', description: 'Echo', inputSchema: { properties: { text: { type: 'string' }, count: { type: 'number' } } } }], 'srv');
  assert.match(tools, /инструментов: 1/);
  assert.match(tools, /echo/);
  assert.match(tools, /аргументы: count, text/);
  const templates = formatResourceTemplatesFormat([{ uriTemplate: 'file:///{path}', name: 'Files', description: 'Template' }], 'srv');
  assert.match(templates, /шаблонов ресурсов: 1/);
  assert.match(templates, /file:\/\/\/\{path\}/);
  const prompts = formatPromptsFormat([{ name: 'p', description: 'Prompt', arguments: [{ name: 'topic' }] }], 'srv');
  assert.match(prompts, /p/);
  assert.match(prompts, /topic/);
});

test('connector presets produce valid server configs', () => {
  const preset = CONNECTOR_PRESETS.find((p) => p.id === 'filesystem');
  const server = connectorServer(preset, '/tmp/project');
  assert.equal(server.command, 'npx');
  assert.equal(server.arguments[server.arguments.length - 1], '/tmp/project');
  const httpPreset = CONNECTOR_PRESETS.find((p) => p.id === 'context7');
  assert.equal(connectorServer(httpPreset, '/tmp').url, 'https://mcp.context7.com/mcp');
});

test('McpService talks to a stdio MCP server, calls tools and reads resources', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-mcp-'));
  try {
    const store = new Store({ home });
    store.load();
    const mcp = new McpService(store);
    const fixture = path.join(__dirname, 'fixtures', 'mock-mcp-server.js');
    const server = mcp.saveServer({
      id: 'mock',
      name: 'Mock MCP',
      command: process.execPath,
      arguments: [fixture],
      enabled: true
    });
    assert.equal(server.id, 'mock');
    const listed = await mcp.perform(mcp.serverFor('mock'), { type: 'tools' }, 8000, home);
    assert.equal(listed.isError, false);
    assert.match(listed.content, /echo/);
    assert.match(listed.content, /fail/);
    const call = await mcp.perform(mcp.serverFor('mock'), { type: 'call', tool: 'echo', arguments: { text: 'hi' } }, 8000, home);
    assert.equal(call.isError, false);
    assert.equal(call.content, 'echo:hi');
    const failed = await mcp.perform(mcp.serverFor('mock'), { type: 'call', tool: 'fail', arguments: {} }, 8000, home);
    assert.equal(failed.isError, true);
    assert.match(failed.content, /mock failure/);
    const templates = await mcp.perform(mcp.serverFor('mock'), { type: 'resourceTemplates' }, 8000, home);
    assert.match(templates.content, /mock:\/\/\{id\}/);
    const resources = await mcp.perform(mcp.serverFor('mock'), { type: 'resources' }, 8000, home);
    assert.match(resources.content, /mock:\/\/one/);
    const read = await mcp.perform(mcp.serverFor('mock'), { type: 'readResource', uri: 'mock://one' }, 8000, home);
    assert.match(read.content, /resource-body/);
    const prompts = await mcp.perform(mcp.serverFor('mock'), { type: 'prompts' }, 8000, home);
    assert.match(prompts.content, /mock-prompt/);
    mcp.closeAll();
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('MCP import skips existing ids', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-mcp-import-'));
  try {
    const store = new Store({ home });
    store.load();
    const mcp = new McpService(store);
    const codexFile = path.join(home, 'config.toml');
    fs.writeFileSync(codexFile, '[mcp_servers.fs]\ncommand = "npx"\nargs = ["-y", "fs"]\n');
    const first = mcp.importCodex(codexFile);
    assert.equal(first.added, 1);
    const second = mcp.importCodex(codexFile);
    assert.equal(second.added, 0);
    assert.equal(second.skipped, 1);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('MCP config paths fall back to os.homedir when HOME is unset', () => {
  const { codexConfigPath, claudeConfigPath } = require('../src/main/mcp');
  const previous = process.env.HOME;
  try {
    delete process.env.HOME;
    const home = os.homedir();
    assert.equal(codexConfigPath(), path.join(home, '.codex', 'config.toml'));
    assert.equal(claudeConfigPath(), path.join(home, '.claude.json'));
    assert.notEqual(codexConfigPath(), path.join('', '.codex', 'config.toml'));
  } finally {
    if (previous === undefined) delete process.env.HOME;
    else process.env.HOME = previous;
  }
});

test('MCP server env keys are validated and normalized', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-mcp-env-'));
  try {
    const store = new Store({ home });
    store.load();
    const mcp = new McpService(store);
    assert.throws(() => mcp.saveServer({
      id: 'bad-env', command: 'node', arguments: ['srv.js'], environment: { '1BAD': 'x' }
    }), /имя переменной/);
    const saved = mcp.saveServer({
      id: 'good-env', command: 'node', arguments: ['srv.js'], environment: { TOKEN: 123, MODE: 'ro' }
    });
    assert.deepEqual(saved.environment, { TOKEN: '123', MODE: 'ro' });
    assert.equal(mcp.servers().length, 1);
  } finally {
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('MCP HTTP session sends initialize, initialized notification and session id', async () => {
  const http = require('http');
  const requests = [];
  const server = http.createServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      const message = JSON.parse(body || '{}');
      requests.push({ method: message.method, id: message.id, session: req.headers['mcp-session-id'], body: message });
      res.setHeader('Content-Type', 'application/json');
      if (message.method === 'initialize') {
        res.setHeader('Mcp-Session-Id', 'sess-1');
        res.end(JSON.stringify({ jsonrpc: '2.0', id: message.id, result: { protocolVersion: '2024-11-05', capabilities: {} } }));
      } else if (message.method === 'notifications/initialized') {
        res.statusCode = 202;
        res.end('');
      } else if (message.method === 'tools/list') {
        res.end(JSON.stringify({ jsonrpc: '2.0', id: message.id, result: { tools: [{ name: 'ping', description: 'Ping', inputSchema: { properties: {} } }] } }));
      } else {
        res.statusCode = 404;
        res.end(JSON.stringify({ jsonrpc: '2.0', id: message.id, error: { message: 'unknown' } }));
      }
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-mcp-http-'));
  try {
    const store = new Store({ home });
    store.load();
    const mcp = new McpService(store);
    const serverConfig = mcp.saveServer({
      id: 'http-mock',
      name: 'HTTP Mock',
      url: `http://127.0.0.1:${server.address().port}/mcp`,
      enabled: true
    });
    const listed = await mcp.perform(serverConfig, { type: 'tools' }, 5000, home);
    assert.equal(listed.isError, false);
    assert.match(listed.content, /ping/);
    assert.deepEqual(requests.map((r) => r.method), ['initialize', 'notifications/initialized', 'tools/list']);
    assert.equal(requests[1].id, undefined);
    assert.equal(requests[1].session, 'sess-1');
    assert.equal(requests[2].session, 'sess-1');
  } finally {
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
  }
});

test('StdioSession rejects oversized buffered line', async () => {
  const { StdioSession } = require('../src/main/mcp');
  const session = new StdioSession({ command: 'x' }, 1000);
  const pending = new Promise((resolve, reject) => {
    const timer = setTimeout(() => {}, 50);
    session.pending.set(1, { resolve, reject, timer });
  });
  session.onData('x'.repeat(8 * 1024 * 1024 + 1));
  await assert.rejects(pending, /слишком большой/);
  assert.equal(session.buffer, '');
});
