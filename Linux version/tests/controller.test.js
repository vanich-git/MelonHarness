'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const http = require('http');
const { AppController } = require('../src/main/app-controller');
const { resolveSelection } = require('../src/main/llm');

function startServer(handler) {
  return new Promise((resolve) => {
    const server = http.createServer(handler);
    server.listen(0, '127.0.0.1', () => resolve({ server, port: server.address().port }));
  });
}

test('controller manages threads, providers, plugins and MCP without Electron', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    const state = controller.publicState();
    assert.equal(state.runtime.appVersion, require('../package.json').version);
    assert.equal(state.runtime.workspacePath, workspace);
    assert.ok(state.runtime.mcpPresets.length >= 5);
    assert.equal(state.runtime.plugins.length, 17);
    const thread = controller.createThread({ projectID: null });
    assert.equal(thread.projectID, null);
    controller.renameThread(thread.id, 'Renamed');
    assert.equal(controller.activeThread().title, 'Renamed');
    const copy = controller.forkThread(thread.id);
    assert.notEqual(copy.id, thread.id);
    assert.match(copy.title, /копия/);
    controller.toggleChatMode(thread.id);
    assert.equal(controller.state.threads.find((t) => t.id === thread.id).chatMode, true);
    controller.toggleUnread(thread.id);
    assert.equal(controller.state.threads.find((t) => t.id === thread.id).markedUnread, true);
    controller.toggleUnread(thread.id);
    assert.equal(controller.state.threads.find((t) => t.id === thread.id).markedUnread, false);
    controller.deleteThread(copy.id);

    const provider = controller.saveProvider({ name: 'Local', baseURL: 'http://127.0.0.1:11434/v1', apiKey: '', models: ['llama3'], selectedModel: 'llama3' });
    assert.equal(controller.state.config.providers.length, 1);
    const selection = controller.selectModel({ modelID: 'llama3', providerID: provider.id });
    assert.equal(selection.providerID, provider.id);
    assert.equal(selection.model, 'llama3');
    controller.selectModel({ modelID: 'deepseek-v4.1-flash-1214', providerID: null });
    assert.equal(controller.state.config.selectedProviderID, null);
    controller.deleteProvider(provider.id);
    assert.equal(controller.state.config.providers.length, 0);

    assert.equal(controller.togglePlugin('browser', false), false);
    assert.equal(controller.state.config.disabledPlugins.includes('browser'), true);
    assert.equal(controller.togglePlugin('browser', true), true);

    controller.saveMcpServer({ id: 'mock', command: process.execPath, arguments: ['-v'], enabled: true });
    assert.equal(controller.mcp.servers().length, 1);
    controller.deleteMcpServer('mock');
    assert.equal(controller.mcp.servers().length, 0);

    const project = controller.addProject(workspace);
    assert.equal(project.path, workspace);
    assert.equal(controller.state.projects.length, 1);
    controller.removeProject(project.id);
    assert.equal(controller.state.projects.length, 0);
  } finally {
    controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('controller runs a full streaming agent round with a tool call', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-agent-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-agent-ws-'));
  let callCount = 0;
  const requests = [];
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      if (req.url === '/v1/chat/completions') {
        const parsed = JSON.parse(body || '{}');
        requests.push(parsed);
        callCount++;
        res.writeHead(200, { 'Content-Type': 'text/event-stream' });
        if (callCount === 1) {
          res.write('data: {"choices":[{"delta":{"reasoning_content":"plan "}}]}\n\n');
          res.write('data: {"choices":[{"delta":{"content":"Читаю "}}]}\n\n');
          res.write('data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_w","type":"function","function":{"name":"write","arguments":"{\\"file_path\\":\\"hello.txt\\",\\"content\\":\\"hi\\"}"}}]}}]}\n\n');
          res.write('data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":5,"completion_tokens":2,"total_tokens":7}}\n\n');
        } else {
          res.write('data: {"choices":[{"delta":{"content":"Готово"}}]}\n\n');
          res.write('data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":8,"completion_tokens":1,"total_tokens":9}}\n\n');
        }
        res.write('data: [DONE]\n\n');
        res.end();
        return;
      }
      res.writeHead(404);
      res.end('not found');
    });
  });
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    controller.updateConfig({ baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', selectedModel: 'mock-model', toolsEnabled: true });
    const thread = controller.createThread({ projectID: null });
    await controller.sendMessage({ threadID: thread.id, text: 'Создай hello.txt' });
    const deadline = Date.now() + 8000;
    while ((controller.runningAgents.size > 0 || thread.messages.length < 3) && Date.now() < deadline) {
      await new Promise((resolve) => setTimeout(resolve, 30));
    }
    const latest = controller.state.threads.find((t) => t.id === thread.id);
    assert.equal(latest.messages.length, 3);
    assert.equal(latest.messages[0].role, 'user');
    assert.equal(latest.messages[1].role, 'assistant');
    assert.equal(latest.messages[1].toolCalls.length, 1);
    assert.equal(latest.messages[1].toolCalls[0].name, 'write');
    assert.equal(latest.messages[1].toolCalls[0].isError, false);
    assert.equal(fs.readFileSync(path.join(workspace, 'hello.txt'), 'utf8'), 'hi');
    assert.equal(latest.messages[2].role, 'assistant');
    assert.equal(latest.messages[2].text, 'Готово');
    assert.equal(latest.messages[2].isError, false);
    assert.equal(latest.messages[2].usage.total, 9);
    assert.ok(requests.length >= 2);
    assert.equal(requests[1].messages.some((m) => m.role === 'tool' && m.content.includes('hello.txt')), true);
    assert.equal(requests[0].tools.some((t) => t.function.name === 'write'), true);
  } finally {
    await controller.cleanup();
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('controller keeps selected thread and project consistent', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-sel-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-sel-ws-'));
  const projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-sel-proj-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    const project = controller.addProject(projectDir);
    assert.equal(controller.state.selectedProjectID, project.id);
    const defaultThread = controller.createThread({ projectID: null });
    assert.equal(defaultThread.projectID, null);
    assert.equal(controller.state.selectedProjectID, null);
    const projectThread = controller.createThread({ projectID: project.id });
    assert.equal(projectThread.projectID, project.id);
    assert.equal(controller.state.selectedProjectID, project.id);
    const anotherDefault = controller.createThread({ projectID: null });
    assert.equal(anotherDefault.projectID, null);
    assert.equal(controller.state.selectedProjectID, null);
    controller.selectThread(projectThread.id);
    assert.equal(controller.state.selectedProjectID, project.id);
    controller.selectThread(defaultThread.id);
    assert.equal(controller.state.selectedProjectID, null);
    const fork = controller.forkThread(projectThread.id);
    assert.equal(fork.projectID, project.id);
    assert.equal(controller.state.selectedProjectID, project.id);
    controller.updateThread(projectThread.id, { id: 'hacked', title: '  New title  ' });
    assert.equal(controller.state.threads.find((t) => t.id === projectThread.id).id, projectThread.id);
    assert.equal(controller.state.threads.find((t) => t.id === projectThread.id).title, 'New title');
    assert.throws(() => controller.updateThread(projectThread.id, { projectID: 'missing' }), /Проект не найден/);
    controller.deleteThread(controller.state.selectedThreadID);
    assert.equal(controller.state.selectedThreadID, anotherDefault.id);
    assert.equal(controller.state.selectedProjectID, null);
    controller.deleteThread(anotherDefault.id);
    assert.equal(controller.state.selectedThreadID, projectThread.id);
    assert.equal(controller.state.selectedProjectID, project.id);
  } finally {
    controller.cleanup();
    for (const dir of [home, workspace, projectDir]) fs.rmSync(dir, { recursive: true, force: true });
  }
});

test('controller validates config, providers and model selection', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-cfg-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-cfg-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    assert.throws(() => controller.updateConfig({ baseURL: 'ftp://example.com' }), /https/);
    assert.throws(() => controller.updateConfig({ accessMode: 'root' }), /режим/i);
    assert.throws(() => controller.updateConfig({ maxTokens: -5 }), /токенов/);
    const cfg = controller.updateConfig({ baseURL: 'http://127.0.0.1:9/v1/', apiKey: '  sk-test  ' });
    assert.equal(cfg.baseURL, 'http://127.0.0.1:9/v1');
    assert.equal(cfg.apiKey, 'sk-test');
    controller.modelsCache.set('http://127.0.0.1:9/v1', { models: [{ id: 'cached' }] });
    controller.updateConfig({ apiKey: 'sk-next' });
    assert.equal(controller.modelsCache.size, 0);
    assert.throws(() => controller.saveProvider({ name: 'Bad', baseURL: 'ftp://host/v1' }), /https/);
    const provider = controller.saveProvider({
      name: 'Local',
      baseURL: 'http://127.0.0.1:11434/v1',
      models: [' m1 ', ''],
      selectedModel: 'm1'
    });
    assert.deepEqual(provider.models, ['m1']);
    assert.throws(() => controller.selectModel({ providerID: 'missing', modelID: 'x' }), /Провайдер/);
    controller.createThread({ projectID: null });
    const selection = controller.selectModel({ providerID: provider.id, modelID: 'm2' });
    assert.equal(selection.providerID, provider.id);
    assert.equal(selection.model, 'm2');
    assert.equal(controller.state.config.selectedProviderID, provider.id);
    assert.equal(controller.state.config.selectedModel, 'm2');
    const nextThread = controller.createThread({ projectID: null });
    assert.equal(nextThread.providerID, provider.id);
    assert.equal(nextThread.modelID, 'm2');
    controller.selectModel({ providerID: null, modelID: 'deepseek-reasoner' });
    assert.equal(controller.state.config.selectedProviderID, null);
    assert.equal(controller.state.config.selectedModel, 'deepseek-reasoner');
    assert.equal(controller.activeThread().providerID, null);
    const disabled = controller.saveProvider({ id: provider.id, enabled: false });
    assert.equal(disabled.enabled, false);
    assert.throws(() => controller.selectModel({ providerID: provider.id, modelID: 'm2' }), /Провайдер/);
    controller.deleteProvider(provider.id);
    assert.equal(controller.state.config.providers.length, 0);
  } finally {
    controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('stopAgent rejects pending questions and cleanup clears remaining ones', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-stop-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-stop-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    const thread = controller.createThread({ projectID: null });
    const first = controller.askUserQuestion(thread.id, [{ id: 'q1', question: 'First?' }]);
    const second = controller.askUserQuestion(thread.id, [{ id: 'q2', question: 'Second?' }]);
    assert.equal(controller.stopAgent(thread.id), true);
    const [firstResult, secondResult] = await Promise.all([first, second]);
    assert.equal(firstResult.skipped, true);
    assert.equal(secondResult.skipped, true);
    assert.equal(controller.pendingQuestions.size, 0);
    const third = controller.askUserQuestion(thread.id, [{ id: 'q3', question: 'Third?' }]);
    await controller.cleanup();
    const thirdResult = await third;
    assert.equal(thirdResult.skipped, true);
  } finally {
    await controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('gitChanges uses PATH git and reports missing git without crashing', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-git-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-git-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  const previousGit = process.env.MELON_GIT;
  try {
    assert.equal((await controller.gitChanges()).isGit, false);
    const originalExists = fs.existsSync;
    const gitMarker = path.join(workspace, '.git');
    fs.existsSync = (candidate) => (path.resolve(String(candidate)) === gitMarker ? true : originalExists(candidate));
    try {
      process.env.MELON_GIT = path.join(workspace, 'missing-git-binary');
      const missing = await controller.gitChanges();
      assert.equal(missing.isGit, true);
      assert.match(missing.error, /Git недоступен/);
    } finally {
      fs.existsSync = originalExists;
    }
  } finally {
    if (previousGit === undefined) delete process.env.MELON_GIT;
    else process.env.MELON_GIT = previousGit;
    controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('plan mode reset, subagent model selection and provider cleanup stay consistent', () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-sub-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-sub-ws-'));
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    controller.updateConfig({ planMode: false });
    const thread = controller.createThread({ projectID: null });
    controller.updateThread(thread.id, { planApproved: true });
    controller.updateConfig({ planMode: true });
    assert.equal(controller.activeThread().planApproved, false);

    const provider = controller.saveProvider({ name: 'Local', baseURL: 'https://local.example/v1', apiKey: 'k', models: ['m1', 'm2'], selectedModel: 'm1' });
    controller.updateConfig({ subagentProviderID: provider.id, subagentModel: 'm2' });
    assert.equal(controller.state.config.selectedProviderID, null);
    assert.equal(controller.activeThread().providerID, null);
    const selection = controller.resolveSubagentSelection({}, controller.activeThread());
    assert.equal(selection.providerID, provider.id);
    assert.equal(selection.model, 'm2');

    controller.updateConfig({ subagentProviderID: null, subagentModel: 'deepseek-reasoner' });
    const melonSelection = controller.resolveSubagentSelection({}, controller.activeThread());
    assert.equal(melonSelection.providerID, null);
    assert.equal(melonSelection.model, 'deepseek-reasoner');

    controller.updateConfig({ subagentProviderID: provider.id, subagentModel: 'm2', reasoningEffort: 'high' });
    assert.equal(controller.state.config.reasoningEffort, 'high');
    assert.equal(resolveSelection(controller.state, controller.activeThread()).reasoningEffort, 'high');
    assert.throws(() => controller.updateConfig({ reasoningEffort: 'extreme' }), /уровень рассуждений/);
    assert.throws(() => controller.updateConfig({ subagentProviderID: 'missing-provider' }), /не найден/);

    controller.deleteProvider(provider.id);
    assert.equal(controller.state.config.subagentProviderID, null);
    assert.equal(controller.state.config.subagentModel, '');
  } finally {
    controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('stopAgent drops the stopped chat queue and releases pending questions', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-stop-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-stop-ws-'));
  const events = [];
  const controller = new AppController({ home, defaultWorkspace: workspace, emit: (channel, payload) => events.push({ channel, payload }) });
  try {
    const thread = controller.createThread({ projectID: null });
    thread.queue = [{ id: 'q1', text: 'later', attachments: [], createdAt: new Date().toISOString() }];
    const agent = new AbortController();
    controller.runningAgents.set(thread.id, { abortController: agent, startedAt: Date.now() });
    const pending = controller.askUserQuestion(thread.id, [{ id: 'q', question: 'Continue?' }]);
    assert.equal(controller.stopAgent(thread.id), true);
    assert.equal(agent.signal.aborted, true);
    assert.equal(controller.state.threads.find((t) => t.id === thread.id).queue.length, 0);
    const answer = await pending;
    assert.deepEqual(answer, { answers: {}, skipped: true });
    assert.ok(events.some((e) => e.channel === 'question:answered'));
    controller.runningAgents.delete(thread.id);
  } finally {
    await controller.cleanup();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('stopAgent aborts a running bash tool without waiting for the command timeout', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-abort-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-abort-ws-'));
  let requests = 0;
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      if (req.url !== '/v1/chat/completions') { res.writeHead(404); res.end('not found'); return; }
      requests++;
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      res.write('data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_sleep","type":"function","function":{"name":"bash","arguments":"{\\"command\\":\\"sleep 10\\"}"}}]}}]}\n\n');
      res.write('data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}\n\n');
      res.write('data: [DONE]\n\n');
      res.end();
    });
  });
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    controller.updateConfig({ baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', selectedModel: 'mock-model', toolsEnabled: true });
    const thread = controller.createThread({ projectID: null });
    await controller.sendMessage({ threadID: thread.id, text: 'run sleep' });
    const waitFor = async (fn, timeout = 5000) => {
      const deadline = Date.now() + timeout;
      while (!fn() && Date.now() < deadline) await new Promise((r) => setTimeout(r, 30));
      return fn();
    };
    assert.equal(await waitFor(() => requests >= 1 && controller.runningAgents.has(thread.id)), true);
    await new Promise((r) => setTimeout(r, 250));
    const started = Date.now();
    controller.stopAgent(thread.id);
    assert.equal(await waitFor(() => !controller.runningAgents.has(thread.id), 4000), true);
    assert.ok(Date.now() - started < 4000, 'bash command should be killed promptly');
    const latest = controller.state.threads.find((t) => t.id === thread.id);
    const toolCall = latest.messages.flatMap((m) => m.toolCalls || []).find((c) => c.id === 'call_sleep');
    assert.ok(toolCall);
    assert.match(toolCall.result, /остановлена пользователем/i);
    assert.equal(requests, 1);
  } finally {
    await controller.cleanup();
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});



test('continueLastTurn keeps the partial answer and asks the model to resume', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-continue-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-continue-ws-'));
  const requests = [];
  let callCount = 0;
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      if (req.url !== '/v1/chat/completions') { res.writeHead(404); res.end('not found'); return; }
      requests.push(JSON.parse(body || '{}'));
      callCount++;
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      if (callCount === 1) {
        res.write('data: {"choices":[{"delta":{"reasoning_content":"думаю "}}]}\n\n');
        res.write('data: {"choices":[{"delta":{"content":"Частичный ответ"}}]}\n\n');
        res.write('data: {"error":{"message":"Обрыв потока"}}\n\n');
        res.end();
        return;
      }
      res.write('data: {"choices":[{"delta":{"content":" — продолжение"}}]}\n\n');
      res.write('data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n');
      res.write('data: [DONE]\n\n');
      res.end();
    });
  });
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    controller.updateConfig({ baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', selectedModel: 'mock-model', toolsEnabled: true });
    const thread = controller.createThread({ projectID: null });
    const waitFor = async (fn, timeout = 5000) => {
      const deadline = Date.now() + timeout;
      while (!fn() && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 25));
      return fn();
    };
    await controller.sendMessage({ threadID: thread.id, text: 'Начни' });
    assert.equal(await waitFor(() => {
      if (controller.runningAgents.has(thread.id)) return false;
      const current = controller.state.threads.find((t) => t.id === thread.id);
      return current && current.messages.some((m) => m.role === 'assistant' && m.isError);
    }), true);
    const failedThread = controller.state.threads.find((t) => t.id === thread.id);
    const partial = failedThread.messages[failedThread.messages.length - 1];
    assert.equal(partial.role, 'assistant');
    assert.equal(partial.isError, true);
    assert.equal(partial.text, 'Частичный ответ');
    assert.equal(partial.reasoning, 'думаю ');
    assert.match(partial.errorNotice, /Обрыв потока/);
    assert.match(partial.errorNotice, /Частичный ответ сохранён/);

    assert.equal(controller.continueLastTurn(thread.id), true);
    assert.equal(await waitFor(() => {
      if (requests.length < 2 || controller.runningAgents.has(thread.id)) return false;
      const current = controller.state.threads.find((t) => t.id === thread.id);
      return current.messages.some((m) => m.role === 'assistant' && !m.isError && m.text.includes('продолжение'));
    }), true);

    const updated = controller.state.threads.find((t) => t.id === thread.id);
    const prior = updated.messages.find((m) => m.id === partial.id);
    assert.equal(prior.isError, false);
    assert.equal(prior.text, 'Частичный ответ');
    assert.equal(prior.reasoning, 'думаю ');
    assert.ok(prior.finishedAt);
    const last = updated.messages[updated.messages.length - 1];
    assert.equal(last.text, ' — продолжение');
    assert.equal(last.isError, false);

    const second = requests[1];
    const contents = second.messages.map((m) => typeof m.content === 'string' ? m.content : JSON.stringify(m.content));
    assert.ok(contents.some((text) => /Продолжи ответ с того места/.test(text)));
    assert.ok(contents.some((text) => text === 'Частичный ответ'));
    assert.equal(second.messages[second.messages.length - 1].role, 'user');
    assert.match(second.messages[second.messages.length - 1].content, /Продолжи ответ/);

    controller.store.flush();
    const reloaded = new (require('../src/main/store').Store)({ home }).load();
    const reloadedPrior = reloaded.threads.find((t) => t.id === thread.id).messages.find((m) => m.id === partial.id);
    assert.equal(reloadedPrior.isError, false);
  } finally {
    await controller.cleanup();
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});

test('controller exposes recovery metadata and stores attachments as files', async () => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-recover-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-controller-recover-ws-'));
  fs.writeFileSync(path.join(home, 'harness.json.bak'), JSON.stringify({
    version: 1,
    config: { selectedModel: 'recovered-model' },
    threads: [],
    projects: []
  }), 'utf8');
  fs.writeFileSync(path.join(home, 'harness.json'), '{broken', 'utf8');
  let requests = 0;
  const { server, port } = await startServer((req, res) => {
    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      if (req.url !== '/v1/chat/completions') { res.writeHead(404); res.end('not found'); return; }
      requests++;
      res.writeHead(200, { 'Content-Type': 'text/event-stream' });
      res.write('data: {"choices":[{"delta":{"content":"Ок"}}]}\n\n');
      res.write('data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n');
      res.write('data: [DONE]\n\n');
      res.end();
    });
  });
  const controller = new AppController({ home, defaultWorkspace: workspace });
  try {
    const pub = controller.publicState();
    assert.equal(pub.config.selectedModel, 'recovered-model');
    assert.match(pub.runtime.recoveryNotice, /Восстановлена резервная копия harness\.json\.bak/);
    assert.deepEqual(pub.runtime.backupPaths, ['harness.json.bak', 'harness.json.bak.2', 'harness.json.bak.3']);
    assert.equal(pub.runtime.dataPath, home);
    assert.equal(pub.runtime.attachmentsPath, path.join(home, 'media', 'attachments'));

    controller.updateConfig({ baseURL: `http://127.0.0.1:${port}/v1`, apiKey: 'sk-test', selectedModel: 'mock-model', toolsEnabled: true });
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z0k0AAAAASUVORK5CYII=', 'base64');
    const thread = controller.createThread({ projectID: null });
    controller.setDraft(thread.id, 'черновик', [{ id: 'draft1', name: 'draft.png', kind: 'image', dataUrl: 'data:image/png;base64,' + png.toString('base64') }]);
    const withDraft = controller.state.threads.find((t) => t.id === thread.id);
    assert.equal(withDraft.draftAttachments[0].dataUrl, '');
    assert.ok(fs.existsSync(withDraft.draftAttachments[0].path));

    await controller.sendMessage({
      threadID: thread.id,
      text: 'Посмотри картинку',
      attachments: [{ id: 'img1', name: 'pixel.png', kind: 'image', dataUrl: 'data:image/png;base64,' + png.toString('base64') }]
    });
    const waitFor = async (fn, timeout = 4000) => {
      const deadline = Date.now() + timeout;
      while (!fn() && Date.now() < deadline) await new Promise((resolve) => setTimeout(resolve, 25));
      return fn();
    };
    assert.equal(await waitFor(() => requests >= 1 && !controller.runningAgents.has(thread.id)), true);
    const current = controller.publicState().threads.find((t) => t.id === thread.id);
    const userMessage = current.messages.find((m) => m.role === 'user');
    const attachment = userMessage.attachments[0];
    assert.equal(attachment.dataUrl, '');
    assert.equal(attachment.mime, 'image/png');
    assert.equal(attachment.size, png.length);
    assert.ok(attachment.path.startsWith(controller.store.attachmentDir));
    assert.match(attachment.url, /^file:\/\//);
    assert.deepEqual(fs.readFileSync(attachment.path), png);
    controller.store.flush();
    assert.equal(fs.readFileSync(controller.store.file, 'utf8').includes('base64'), false);
    const last = current.messages[current.messages.length - 1];
    assert.equal(last.role, 'assistant');
    assert.equal(last.text, 'Ок');
  } finally {
    await controller.cleanup();
    server.close();
    fs.rmSync(home, { recursive: true, force: true });
    fs.rmSync(workspace, { recursive: true, force: true });
  }
});
