'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { Store } = require('../src/main/store');
const { McpService } = require('../src/main/mcp');
const { ToolRegistry, JobManager } = require('../src/main/tools');

function setup() {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-tools-home-'));
  const workspace = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-tools-ws-'));
  const store = new Store({ home });
  const state = store.load();
  const mcp = new McpService(store);
  const registry = new ToolRegistry({ store, mcp });
  const jobs = new JobManager();
  const thread = { id: 'thread-1', title: 'Test', messages: [], todos: [], goal: null, goalDone: false };
  state.threads.push(thread);
  state.selectedThreadID = thread.id;
  const context = (extra = {}) => ({
    state,
    store,
    mcp,
    jobs,
    thread,
    workspaceRoot: workspace,
    accessMode: 'workspaceWrite',
    planModePending: false,
    save: () => store.save(),
    terminals: extra.terminals || {
      list: () => [], open: () => ({ id: 't1', title: 'Terminal', cwd: workspace }), read: () => '', write: () => {}, signal: () => 'ok', close: () => true
    },
    browser: extra.browser,
    ...extra
  });
  return {
    home, workspace, store, state, mcp, registry, jobs, thread, context,
    cleanup() {
      try { mcp.closeAll(); } catch {}
      jobs.terminateAll();
      fs.rmSync(home, { recursive: true, force: true });
      fs.rmSync(workspace, { recursive: true, force: true });
    }
  };
}

test('file tools: write, read, edit, glob, grep and path safety', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    let result = await env.registry.execute('write', { file_path: 'src/app.txt', content: 'hello world\n' }, ctx);
    assert.equal(result.isError, false);
    result = await env.registry.execute('read', { file_path: 'src/app.txt' }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /1: hello world/);
    result = await env.registry.execute('edit', { file_path: 'src/app.txt', old_string: 'world', new_string: 'melons' }, ctx);
    assert.equal(result.isError, false);
    assert.equal(fs.readFileSync(path.join(env.workspace, 'src/app.txt'), 'utf8'), 'hello melons\n');
    result = await env.registry.execute('glob', { pattern: '**/*.txt' }, ctx);
    assert.match(result.content, /src\/app\.txt/);
    result = await env.registry.execute('grep', { pattern: 'melons' }, ctx);
    assert.match(result.content, /src\/app\.txt:1: hello melons/);
    fs.writeFileSync(path.join(env.workspace, '..', 'outside-melon.txt'), 'outside\n');
    result = await env.registry.execute('read', { file_path: '../outside-melon.txt' }, ctx);
    assert.equal(result.isError, true);
    assert.match(result.content, /вне рабочей папки/);
    result = await env.registry.execute('read', { file_path: '../outside-melon.txt' }, { ...ctx, accessMode: 'fullAccess' });
    assert.equal(result.isError, false);
    assert.match(result.content, /outside/);
    result = await env.registry.execute('edit_file', { file_path: 'src/app.txt', old_string: 'melons', new_string: 'again' }, ctx);
    assert.equal(result.isError, false);
    assert.match(fs.readFileSync(path.join(env.workspace, 'src/app.txt'), 'utf8'), /again/);
  } finally {
    env.cleanup();
  }
});

test('file tools: apply_patch add/update/move/delete and str_replace_editor', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    let result = await env.registry.execute('apply_patch', { input: '*** Begin Patch\n*** Add File: patch.txt\n+one\n+two\n*** End Patch' }, ctx);
    assert.equal(result.isError, false);
    assert.equal(fs.readFileSync(path.join(env.workspace, 'patch.txt'), 'utf8'), 'one\ntwo\n');
    result = await env.registry.execute('apply_patch', { input: '*** Begin Patch\n*** Update File: patch.txt\n@@\n one\n-two\n+TWO\n*** End Patch' }, ctx);
    assert.equal(result.isError, false);
    assert.equal(fs.readFileSync(path.join(env.workspace, 'patch.txt'), 'utf8'), 'one\nTWO\n');
    result = await env.registry.execute('apply_patch', { input: '*** Begin Patch\n*** Update File: patch.txt\n*** Move to: moved.txt\n@@\n one\n TWO\n*** End Patch' }, ctx);
    assert.equal(result.isError, false);
    assert.equal(fs.existsSync(path.join(env.workspace, 'patch.txt')), false);
    assert.equal(fs.existsSync(path.join(env.workspace, 'moved.txt')), true);
    result = await env.registry.execute('apply_patch', { input: '*** Begin Patch\n*** Delete File: moved.txt\n*** End Patch' }, ctx);
    assert.equal(result.isError, false);
    assert.equal(fs.existsSync(path.join(env.workspace, 'moved.txt')), false);
    result = await env.registry.execute('str_replace_editor', { command: 'create', path: 'editor.txt', file_text: 'a\nb\n' }, ctx);
    assert.equal(result.isError, false);
    result = await env.registry.execute('str_replace_editor', { command: 'insert', path: 'editor.txt', insert_line: 1, new_str: 'inserted' }, ctx);
    assert.equal(result.isError, false);
    result = await env.registry.execute('str_replace_editor', { command: 'str_replace', path: 'editor.txt', old_str: 'b', new_str: 'B' }, ctx);
    assert.equal(result.isError, false);
    assert.equal(fs.readFileSync(path.join(env.workspace, 'editor.txt'), 'utf8'), 'a\ninserted\nB\n');
  } finally {
    env.cleanup();
  }
});

test('read_image, present, todo_write, skill and read-only filtering', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII=', 'base64');
    fs.writeFileSync(path.join(env.workspace, 'dot.png'), png);
    let result = await env.registry.execute('read_image', { file_path: 'dot.png' }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /1×1/);
    result = await env.registry.execute('todo_write', { todos: [{ content: 'First', status: 'completed' }, { content: 'Second', status: 'in_progress' }] }, ctx);
    assert.equal(result.isError, false);
    assert.equal(env.thread.todos.length, 2);
    assert.equal(env.thread.todos[1].status, 'in_progress');
    fs.writeFileSync(path.join(env.workspace, 'result.txt'), 'done');
    result = await env.registry.execute('present', { files: ['result.txt'] }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /result\.txt/);
    fs.mkdirSync(path.join(env.workspace, 'skills', 'demo'), { recursive: true });
    fs.writeFileSync(path.join(env.workspace, 'skills', 'demo', 'SKILL.md'), '---\nname: demo\ndescription: Demo skill\n---\nDo the thing.\n');
    result = await env.registry.execute('skill', { name: 'demo' }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /Do the thing/);

    const schemasReadOnly = env.registry.schemas({ state: env.state, thread: env.thread, accessMode: 'readOnly', hasProject: true }).map((s) => s.function.name);
    assert.equal(schemasReadOnly.includes('read'), true);
    assert.equal(schemasReadOnly.includes('write'), false);
    const schemasChat = env.registry.schemas({ state: env.state, thread: { ...env.thread, chatMode: true }, accessMode: 'workspaceWrite', hasProject: true });
    assert.deepEqual(schemasChat, []);
    const schemasPlan = env.registry.schemas({ state: env.state, thread: env.thread, accessMode: 'workspaceWrite', planModePending: true, hasProject: true }).map((s) => s.function.name);
    assert.equal(schemasPlan.includes('write'), false);
    assert.equal(schemasPlan.includes('exit_plan_mode'), true);
    result = await env.registry.execute('write', { file_path: 'blocked.txt', content: 'x' }, { ...ctx, accessMode: 'readOnly' });
    assert.equal(result.isError, true);
    assert.match(result.content, /Только чтение/);
  } finally {
    env.cleanup();
  }
});

test('bash, background jobs and job_output/job_kill', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    let result = await env.registry.execute('bash', { command: 'echo melon-$((2+3))' }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /melon-5/);
    result = await env.registry.execute('bash', { command: 'printf bg-done', run_in_background: true }, ctx);
    assert.match(result.content, /job-1/);
    result = await env.registry.execute('job_output', { job_id: 'job-1', wait: true, timeout_ms: 5000 }, ctx);
    assert.match(result.content, /bg-done/);
    result = await env.registry.execute('job_list', {}, ctx);
    assert.match(result.content, /job-1/);
    result = await env.registry.execute('bash', { command: 'sleep 5', run_in_background: true }, ctx);
    assert.match(result.content, /job-2/);
    result = await env.registry.execute('job_kill', { job_id: 'job-2' }, ctx);
    assert.equal(result.isError, false);
    await new Promise((resolve) => setTimeout(resolve, 150));
    result = await env.registry.execute('job_output', { job_id: 'job-2' }, ctx);
    assert.match(result.content, /killed/);
  } finally {
    env.cleanup();
  }
});

test('run_code and cua_run_code execute sandboxed JavaScript', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    let result = await env.registry.execute('run_code', {
      code: "console.log('from-ptc'); var r = callTool('write', {file_path:'ptc.txt', content:'via run_code'}); r.isError ? 'bad' : 'ok'"
    }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /from-ptc/);
    assert.match(result.content, /Результат: ok/);
    assert.equal(fs.readFileSync(path.join(env.workspace, 'ptc.txt'), 'utf8'), 'via run_code');
    result = await env.registry.execute('run_code', { code: 'return 6 * 7' }, ctx);
    assert.match(result.content, /Результат: 42/);
    result = await env.registry.execute('cua_run_code', { code: "cua.permissions()" }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /display=/);
  } finally {
    env.cleanup();
  }
});

test('documents: convert text to md and PDF, reject unsupported office_read', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    fs.writeFileSync(path.join(env.workspace, 'note.txt'), 'Hello\nWorld\n');
    let result = await env.registry.execute('document_convert', { input: 'note.txt', format: 'md' }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /преобразован в md/);
    result = await env.registry.execute('document_convert', { input: 'note.txt', format: 'pdf' }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /преобразован|Текст преобразован/);
    const match = result.content.match(/: (\/.+)$/);
    if (match && fs.existsSync(match[1])) {
      const data = fs.readFileSync(match[1]);
      assert.equal(data.slice(0, 5).toString(), '%PDF-');
    }
    result = await env.registry.execute('office_read', { file_path: 'note.txt' }, ctx);
    assert.equal(result.isError, true);
    result = await env.registry.execute('document_recalculate', { input: 'note.txt', format: 'docx' }, ctx);
    assert.equal(result.isError, true);
    assert.match(result.content, /xlsx и ods/);
  } finally {
    env.cleanup();
  }
});

test('team tasks, schedules, goals, IM bridge and plugin manager', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    let result = await env.registry.execute('team_tasks', { action: 'create', title: 'Build', description: 'Run build' }, ctx);
    assert.equal(result.isError, false);
    const taskID = (result.content.match(/task-[a-z0-9]+/) || [])[0];
    assert.ok(taskID);
    result = await env.registry.execute('team_task_list', {}, ctx);
    assert.match(result.content, /Build/);
    result = await env.registry.execute('team_task_update', { task_id: taskID, action: 'claim', owner: 'agent-b' }, ctx);
    assert.match(result.content, /agent-b/);
    result = await env.registry.execute('team_task_get', { task_id: taskID }, ctx);
    assert.match(result.content, /in_progress/);
    result = await env.registry.execute('team_task_update', { task_id: taskID, action: 'delete' }, ctx);
    assert.match(result.content, /удалена/);

    result = await env.registry.execute('schedule_create', { title: 'Ping', prompt: 'Ping prompt', every_minutes: 15 }, ctx);
    assert.equal(result.isError, false);
    const schedID = (result.content.match(/sched-[a-z0-9]+/) || [])[0];
    assert.ok(schedID);
    result = await env.registry.execute('schedule_view', { id: schedID }, ctx);
    assert.match(result.content, /Ping/);
    result = await env.registry.execute('schedule_edit', { id: schedID, action: 'pause' }, ctx);
    assert.match(result.content, /выключено/);
    result = await env.registry.execute('schedule_delete', { id: schedID }, ctx);
    assert.match(result.content, /удалено/);

    result = await env.registry.execute('create_goal', { objective: 'Finish Linux port' }, ctx);
    assert.equal(result.isError, false);
    assert.equal(env.thread.goal, 'Finish Linux port');
    result = await env.registry.execute('get_goal', {}, ctx);
    assert.match(result.content, /Finish Linux port/);
    result = await env.registry.execute('update_goal', { action: 'complete' }, ctx);
    assert.equal(env.thread.goalDone, true);

    result = await env.registry.execute('im_list', {}, ctx);
    assert.match(result.content, /melon/);
    result = await env.registry.execute('im_send', { chat_id: 'melon', text: 'Hello IM' }, ctx);
    assert.equal(result.isError, false);
    result = await env.registry.execute('im_read', { chat_id: 'melon' }, ctx);
    assert.match(result.content, /Hello IM/);
    result = await env.registry.execute('im_mark_read', { chat_id: 'melon' }, ctx);
    assert.match(result.content, /прочитанным/);

    result = await env.registry.execute('plugin_manager', { action: 'list_plugins' }, ctx);
    assert.match(result.content, /workspace/);
    result = await env.registry.execute('plugin_manager', { action: 'inspect' }, ctx);
    assert.match(result.content, /Melon Harness/);
    result = await env.registry.execute('plugin_manager', { action: 'set_plugin', target: 'web', enabled: false }, ctx);
    assert.equal(result.isError, false);
    assert.equal(env.state.config.disabledPlugins.includes('web'), true);
    const webSchemas = env.registry.schemas({ state: env.state, thread: env.thread, hasProject: true }).map((s) => s.function.name);
    assert.equal(webSchemas.includes('web_fetch'), false);
  } finally {
    env.cleanup();
  }
});

test('run_code enforces access mode, plan mode and plugin checks for nested tools', async () => {
  const env = setup();
  try {
    const readOnlyCtx = env.context({ accessMode: 'readOnly' });
    let result = await env.registry.execute('run_code', {
      code: "var r = callTool('write', {file_path:'ro.txt', content:'x'}); r.isError + ':' + r.content"
    }, readOnlyCtx);
    assert.equal(result.isError, false);
    assert.match(result.content, /Результат: true:.*Только чтение/);
    assert.equal(fs.existsSync(path.join(env.workspace, 'ro.txt')), false);
    const readOnlySchemas = env.registry.schemas({ state: env.state, thread: env.thread, accessMode: 'readOnly', hasProject: true }).map((s) => s.function.name);
    assert.equal(readOnlySchemas.includes('run_code'), true);

    const ctx = env.context();
    result = await env.registry.execute('run_code', {
      code: "var r = callTool('write', {file_path:'rw.txt', content:'ok'}); r.isError"
    }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /Результат: false/);
    assert.equal(fs.readFileSync(path.join(env.workspace, 'rw.txt'), 'utf8'), 'ok');

    const planCtx = env.context({ planModePending: true });
    result = await env.registry.execute('run_code', {
      code: "var w = callTool('write', {file_path:'plan.txt', content:'x'}); var r = callTool('read', {file_path:'rw.txt'}); w.isError + ':' + r.isError"
    }, planCtx);
    assert.equal(result.isError, false);
    assert.match(result.content, /Результат: true:false/);
    assert.equal(fs.existsSync(path.join(env.workspace, 'plan.txt')), false);

    result = await env.registry.execute('run_code', {
      code: "var r = callTool('bash', {command:'echo async > async-marker.txt'}); r.content"
    }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /асинхронный/);
    await new Promise((resolve) => setTimeout(resolve, 120));
    assert.equal(fs.existsSync(path.join(env.workspace, 'async-marker.txt')), false);

    env.state.config.disabledPlugins.push('terminal');
    result = await env.registry.execute('run_code', {
      code: "var r = callTool('bash', {command:'echo hi'}); r.isError + ':' + r.content"
    }, ctx);
    assert.match(result.content, /true:Плагин «terminal» выключен/);
    env.state.config.disabledPlugins = [];

    env.state.config.toolsEnabled = false;
    const blocked = env.registry.executeSync('write', { file_path: 'sync.txt', content: 'x' }, ctx);
    assert.equal(blocked.isError, true);
    assert.match(blocked.content, /выключены/);
    env.state.config.toolsEnabled = true;
    const allowed = env.registry.executeSync('write', { file_path: 'sync.txt', content: 'x' }, ctx);
    assert.equal(allowed.isError, false);
  } finally {
    env.cleanup();
  }
});

test('background jobs honor timeoutMs and SIGKILL after ignored SIGTERM', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    let result = await env.registry.execute('bash', { command: 'sleep 10', run_in_background: true, timeout_ms: 1000 }, ctx);
    assert.equal(result.isError, false);
    const firstId = (result.content.match(/job-\d+/) || [])[0];
    assert.ok(firstId);
    result = await env.registry.execute('job_output', { job_id: firstId, wait: true, timeout_ms: 3000 }, ctx);
    assert.match(result.content, /killed/);
    const deadline = Date.now() + 2000;
    while (!env.jobs.get(firstId).exited && Date.now() < deadline) await new Promise((r) => setTimeout(r, 40));
    assert.equal(env.jobs.get(firstId).exited, true);

    result = await env.registry.execute('bash', { command: "trap '' TERM; sleep 10", run_in_background: true }, ctx);
    const secondId = (result.content.match(/job-\d+/) || [])[0];
    assert.ok(secondId);
    await env.registry.execute('job_kill', { job_id: secondId }, ctx);
    const killDeadline = Date.now() + 2500;
    while (!env.jobs.get(secondId).exited && Date.now() < killDeadline) await new Promise((r) => setTimeout(r, 40));
    assert.equal(env.jobs.get(secondId).exited, true);
  } finally {
    env.cleanup();
  }
});

test('im_history honors before, after and limit filters', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    await env.registry.execute('im_send', { chat_id: 'melon', text: 'first-message' }, ctx);
    await env.registry.execute('im_send', { chat_id: 'melon', text: 'second-message' }, ctx);
    await env.registry.execute('im_send', { chat_id: 'melon', text: 'third-message' }, ctx);
    let result = await env.registry.execute('im_history', { chat_id: 'melon', after: 1, before: 4 }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /first-message/);
    assert.match(result.content, /second-message/);
    assert.doesNotMatch(result.content, /third-message/);
    result = await env.registry.execute('im_history', { chat_id: 'melon', limit: 1 }, ctx);
    assert.match(result.content, /third-message/);
    assert.doesNotMatch(result.content, /second-message/);
    result = await env.registry.execute('im_history', { chat_id: 'melon', after: -1 }, ctx);
    assert.equal(result.isError, true);
    assert.match(result.content, /after/);
  } finally {
    env.cleanup();
  }
});

test('document_render validates and honors pages with pdftoppm from PATH', async () => {
  const env = setup();
  const binDir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-fake-bin-'));
  const previousPath = process.env.PATH;
  try {
    const ctx = env.context();
    const fake = path.join(binDir, 'pdftoppm');
    fs.writeFileSync(fake, `#!/bin/sh
single=0
prefix=""
for arg in "$@"; do
  if [ "$arg" = "-singlefile" ]; then single=1; fi
  prefix="$arg"
done
if [ "$single" = "1" ]; then
  printf 'PNG' > "\${prefix}.png"
else
  printf 'PNG' > "\${prefix}-1.png"
  printf 'PNG' > "\${prefix}-2.png"
fi
`, { mode: 0o755 });
    process.env.PATH = binDir + path.delimiter + (previousPath || '');
    fs.writeFileSync(path.join(env.workspace, 'doc.pdf'), '%PDF-1.4\n');
    let result = await env.registry.execute('document_render', { input: 'doc.pdf', pages: [4, 2, 2] }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /Отрисовано страниц: 2/);
    assert.match(result.content, /-page-2\.png/);
    assert.match(result.content, /-page-4\.png/);
    assert.doesNotMatch(result.content, /-page-1\.png/);
    result = await env.registry.execute('document_render', { input: 'doc.pdf' }, ctx);
    assert.equal(result.isError, false);
    assert.match(result.content, /Отрисовано страниц: 2/);
    result = await env.registry.execute('document_render', { input: 'doc.pdf', pages: [0] }, ctx);
    assert.equal(result.isError, true);
    assert.match(result.content, /номера страниц/);
    result = await env.registry.execute('document_render', { input: 'doc.pdf', pages: '2' }, ctx);
    assert.equal(result.isError, true);
    assert.match(result.content, /массивом/);
  } finally {
    process.env.PATH = previousPath;
    env.cleanup();
    fs.rmSync(binDir, { recursive: true, force: true });
  }
});

test('web_fetch rejects non-http schemes and browser_screenshot respects workspace sandbox', async () => {
  const env = setup();
  try {
    const ctx = env.context();
    let result = await env.registry.execute('web_fetch', { url: 'ftp://example.com/file' }, ctx);
    assert.equal(result.isError, true);
    assert.match(result.content, /http\(s\)/);

    let capturedPath = '';
    const fakeBrowser = {
      run: async (name, args) => {
        capturedPath = args.path || '';
        return { content: 'ok', isError: false };
      }
    };
    const browserCtx = env.context({ browser: fakeBrowser });
    result = await env.registry.execute('browser_screenshot', { path: 'shot.png' }, { ...browserCtx, accessMode: 'readOnly' });
    assert.equal(result.isError, true);
    assert.match(result.content, /Только чтение/);
    result = await env.registry.execute('browser_screenshot', { path: '../escape.png' }, browserCtx);
    assert.equal(result.isError, true);
    assert.match(result.content, /вне рабочей папки/);
    result = await env.registry.execute('browser_screenshot', { path: 'shot.png' }, browserCtx);
    assert.equal(result.isError, false);
    assert.equal(capturedPath, path.join(fs.realpathSync(env.workspace), 'shot.png'));
  } finally {
    env.cleanup();
  }
});



test('async file tools honor cancellation and cua_run_code executes in a worker', async () => {
  const env = setup();
  try {
    const aborted = new AbortController();
    aborted.abort();
    let result = await env.registry.execute('grep', { pattern: 'needle' }, env.context({ signal: aborted.signal }));
    assert.equal(result.isError, true);
    assert.match(result.content, /отменён/i);
    result = await env.registry.execute('glob', { pattern: '**/*' }, env.context({ signal: aborted.signal }));
    assert.equal(result.isError, true);
    assert.match(result.content, /отменён/i);

    const definition = env.registry.definition('cua_run_code');
    assert.equal(definition.async, true);
    const cuaAbort = new AbortController();
    cuaAbort.abort();
    result = await env.registry.execute('cua_run_code', { code: 'cua.permissions()' }, env.context({ signal: cuaAbort.signal }));
    assert.equal(result.isError, true);
    assert.match(result.content, /отменён/i);

    result = await env.registry.execute('cua_run_code', { code: "cua.permissions() + ' x=' + (2 + 2)" }, env.context());
    assert.equal(result.isError, false);
    assert.match(result.content, /Результат: display=.*x=4/);

    // The main event loop stays free while Computer Use JavaScript runs.
    let ticked = false;
    const tickTimer = setTimeout(() => { ticked = true; }, 30);
    const startedBusy = Date.now();
    result = await env.registry.execute('cua_run_code', {
      code: '(() => { const end = Date.now() + 250; while (Date.now() < end) {} return "done"; })()',
      timeoutMs: 2000
    }, env.context());
    clearTimeout(tickTimer);
    assert.equal(ticked, true, 'main event loop stays responsive during cua_run_code');
    assert.match(result.content, /Результат: done/);
    assert.ok(Date.now() - startedBusy < 2000);

    const abortMid = new AbortController();
    const startedAbort = Date.now();
    const pendingCua = env.registry.execute('cua_run_code', {
      code: '(() => { const end = Date.now() + 5000; while (Date.now() < end) {} return "late"; })()',
      timeoutMs: 8000
    }, env.context({ signal: abortMid.signal }));
    setTimeout(() => abortMid.abort(), 60);
    const abortedResult = await pendingCua;
    assert.equal(abortedResult.isError, true);
    assert.match(abortedResult.content, /отменён/i);
    assert.ok(Date.now() - startedAbort < 2500, 'abort terminates the cua worker promptly');

    result = await env.registry.execute('office_read', { file_path: 'missing.pdf' }, env.context());
    assert.equal(result.isError, true);
  } finally {
    env.cleanup();
  }
});
