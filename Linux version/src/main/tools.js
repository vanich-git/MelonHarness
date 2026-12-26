'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const vm = require('vm');
const crypto = require('crypto');
const { spawn } = require('child_process');
const children = require('./children');
const { Worker } = require('worker_threads');
const {
  uuid, truncate, cleanOneLine, formatError, resolveInside, relativeToRoot,
  expandTilde, isImagePath, fileExtension, htmlToText, stripAnsi, bytes, sleep, runProcess
} = require('./util');
const { CONNECTOR_PRESETS, connectorServer } = require('./mcp');
const { APP_VERSION } = require('./store');

const PLUGIN_DEFINITIONS = [
  { id: 'workspace', title: 'Файлы', icon: 'folder', caption: 'Дерево проекта, поиск, чтение и правка файлов, документы', tools: ['glob', 'grep', 'read', 'read_image', 'write', 'edit', 'apply_patch', 'str_replace_editor', 'document_convert', 'document_recalculate', 'document_render'] },
  { id: 'terminal', title: 'Терминал', icon: 'terminal', caption: 'Bash, фоновые задачи и постоянный терминал', tools: ['bash', 'pwsh', 'job_list', 'job_output', 'job_kill', 'terminal_open', 'terminal_read', 'terminal_send', 'terminal_signal', 'terminal_list', 'terminal_close', 'user_terminal_list', 'user_terminal_read'] },
  { id: 'web', title: 'Веб', icon: 'globe', caption: 'Поиск в интернете и чтение публичных страниц', tools: ['web_fetch', 'web_search'] },
  { id: 'browser', title: 'Браузер', icon: 'compass', caption: 'Встроенный браузер и автоматизация Stagehand', tools: ['stagehand_act', 'stagehand_extract', 'stagehand_navigate', 'stagehand_observe', 'stagehand_screenshot', 'stagehand_tabs'] },
  { id: 'changes', title: 'Изменения', icon: 'diff', caption: 'git status, diff и worktree', tools: ['enter_worktree', 'exit_worktree'] },
  { id: 'melonAPI', title: 'Melon API', icon: 'sparkles', caption: 'Модели, стриминг, function calling, сессии и хосты', required: true, tools: ['list_session', 'list_workspace', 'session_send_message', 'session_event_read', 'session_event_search', 'session_event_trace', 'session_search', 'session_trace', 'list_host', 'change_host', 'load_workspace_dependencies'] },
  { id: 'todo', title: 'Задачи', icon: 'checklist', caption: 'Список задач, цели и расписания', tools: ['todo_write', 'schedule_create', 'schedule_edit', 'schedule_list', 'schedule_view', 'create_goal', 'get_goal', 'update_goal'] },
  { id: 'interaction', title: 'Диалог', icon: 'questionmark', caption: 'Вопросы пользователю и утверждение плана', tools: ['ask_user_question', 'exit_plan_mode'] },
  { id: 'skills', title: 'Навыки', icon: 'book', caption: 'Каталог навыков и загрузка инструкций', tools: ['skill'] },
  { id: 'subagents', title: 'Субагенты', icon: 'people', caption: 'Делегирование задач, агенты и общая доска team tasks', tools: ['subagent', 'subagent_fork', 'list_subagent_models', 'list_agents', 'send_message', 'wait_agent', 'interrupt_agent', 'subagent_oar', 'ralph', 'workflow', 'team_task_create', 'team_task_get', 'team_task_list', 'team_task_update'] },
  { id: 'deliverables', title: 'Результаты', icon: 'shippingbox', caption: 'Файлы-результаты под ответом', tools: ['present'] },
  { id: 'pluginManager', title: 'Плагины', icon: 'puzzle', caption: 'Управление плагинами, бандлами и маркетплейсом', required: true, tools: ['plugin_manager', 'plugin_market', 'cordis_inspect'] },
  { id: 'im', title: 'IM-чаты', icon: 'message', caption: 'Локальный IM-мост, медиа и транспорт Telegram', tools: ['im_history', 'im_members', 'im_read', 'im_read_file', 'im_read_image', 'im_reply', 'im_send', 'im_send_file'] },
  { id: 'mcp', title: 'MCP', icon: 'network', caption: 'MCP-серверы, инструменты и ресурсы', tools: ['list_mcp_resource_templates', 'list_mcp_resources', 'read_mcp_resource'] },
  { id: 'ptc', title: 'PTC', icon: 'braces', caption: 'JavaScript с вызовом инструментов', tools: ['run_code'] },
  { id: 'lsp', title: 'LSP', icon: 'code', caption: 'Навигация и диагностика через LSP-серверы из lsp.json', tools: ['lsp'] },
  { id: 'computerUse', title: 'Computer Use', icon: 'cursor', caption: 'Окна, скриншоты и ввод на рабочем столе', tools: ['cua_run_code'] }
];

const CANONICAL_TOOL_NAMES = [
  'im_history', 'im_members', 'im_read', 'im_read_file', 'im_read_image',
  'im_reply', 'im_send', 'im_send_file', 'session_send_message',
  'plugin_manager', 'plugin_market', 'list_mcp_resource_templates',
  'list_mcp_resources', 'read_mcp_resource', 'stagehand_act',
  'stagehand_extract', 'stagehand_navigate', 'stagehand_observe',
  'stagehand_screenshot', 'stagehand_tabs', 'ask_user_question', 'run_code',
  'exit_plan_mode', 'bash', 'document_convert', 'document_recalculate',
  'document_render', 'present', 'pwsh', 'cordis_inspect', 'str_replace_editor',
  'apply_patch', 'edit', 'read', 'read_image', 'write', 'glob', 'grep',
  'change_host', 'list_host', 'terminal_close', 'terminal_list',
  'terminal_open', 'terminal_read', 'terminal_send', 'terminal_signal',
  'user_terminal_list', 'user_terminal_read', 'create_goal', 'get_goal',
  'update_goal', 'schedule_create', 'schedule_edit', 'schedule_list',
  'schedule_view', 'lsp', 'ralph', 'skill', 'list_session', 'list_workspace',
  'session_event_read', 'session_event_search', 'session_event_trace',
  'session_search', 'session_trace', 'subagent_oar', 'list_subagent_models',
  'subagent', 'interrupt_agent', 'list_agents', 'send_message', 'wait_agent',
  'job_kill', 'job_list', 'job_output', 'team_task_create', 'team_task_get',
  'team_task_list', 'team_task_update', 'todo_write', 'enter_worktree',
  'exit_worktree', 'workflow', 'load_workspace_dependencies', 'web_fetch',
  'web_search', 'cua_run_code', 'subagent_fork'
];

const LEGACY_TOOL_NAMES = [
  'browser_click', 'browser_open', 'browser_press', 'browser_screenshot',
  'browser_scroll', 'browser_snapshot', 'browser_type', 'browser_wait',
  'edit_file', 'fetch_url', 'im_create', 'im_delete', 'im_list',
  'im_mark_read', 'im_sync', 'list_files', 'lsp_completion', 'lsp_definition',
  'lsp_diagnostics', 'lsp_hover', 'lsp_symbols', 'mcp_call', 'mcp_list',
  'mcp_read_resource', 'mcp_resources', 'office_read', 'read_file',
  'run_command', 'schedule_delete', 'search_files', 'show_in_browser',
  'team_tasks', 'workspace_dependencies', 'worktree_create', 'worktree_list',
  'worktree_remove', 'write_file'
];

const PLUGIN_BY_ID = Object.fromEntries(PLUGIN_DEFINITIONS.map((plugin) => [plugin.id, plugin]));

const toolDefs = [];
const aliasMap = new Map();

function define(def) {
  def.aliases = def.aliases || [];
  def.plugin = def.plugin || 'melonAPI';
  def.hidden = !!def.hidden;
  def.mutating = !!def.mutating;
  def.requiresProject = !!def.requiresProject;
  def.async = def.async !== false && def.handler && def.handler.constructor && def.handler.constructor.name === 'AsyncFunction';
  toolDefs.push(def);
  for (const alias of def.aliases) aliasMap.set(alias, def.name);
}

function schema(name, description, properties = {}, required = []) {
  return {
    type: 'function',
    function: {
      name,
      description,
      parameters: { type: 'object', properties, required }
    }
  };
}

function ok(content, summary = '') {
  return { content: String(content ?? ''), isError: false, summary };
}

function fail(content, summary = '') {
  return { content: String(content ?? ''), isError: true, summary };
}

function requireString(args, key, message) {
  const value = args && args[key];
  if (typeof value !== 'string' || !value.trim()) throw new Error(message || `Не указан ${key}.`);
  return value.trim();
}

function intArg(args, key, fallback = 0) {
  const value = args ? args[key] : undefined;
  if (typeof value === 'number' && Number.isFinite(value)) return Math.trunc(value);
  if (typeof value === 'string' && /^-?\d+$/.test(value.trim())) return parseInt(value.trim(), 10);
  return fallback;
}

function boolArg(args, key, fallback = false) {
  const value = args ? args[key] : undefined;
  if (typeof value === 'boolean') return value;
  if (typeof value === 'number') return value !== 0;
  if (typeof value === 'string') {
    if (['true', '1', 'yes', 'on'].includes(value.toLowerCase())) return true;
    if (['false', '0', 'no', 'off'].includes(value.toLowerCase())) return false;
  }
  return fallback;
}

function workspacePath(ctx) {
  return ctx.workspaceRoot || process.cwd();
}

function allowOutside(ctx) {
  return ctx.accessMode === 'fullAccess';
}

function resolve(ctx, input) {
  return resolveInside(workspacePath(ctx), input, allowOutside(ctx));
}

function displayPath(ctx, file) {
  return relativeToRoot(workspacePath(ctx), file);
}

function pathExists(file) {
  try { return fs.statSync(file); } catch { return null; }
}

function findBinary(name, extraPaths = []) {
  const dirs = [];
  for (const segment of String(process.env.PATH || '').split(path.delimiter)) {
    if (segment) dirs.push(segment);
  }
  for (const dir of extraPaths) {
    if (dir && !dirs.includes(dir)) dirs.push(dir);
  }
  for (const dir of dirs) {
    const full = path.join(dir, name);
    try {
      const stat = fs.statSync(full);
      if (!stat.isFile()) continue;
      fs.accessSync(full, fs.constants.X_OK);
      return full;
    } catch {}
  }
  return '';
}

/** Converts a glob pattern (`**`, `*`, `?`, `{a,b}`) to a RegExp. */
function globToRegExp(pattern) {
  let p = String(pattern || '').replace(/\\/g, '/');
  let out = '^';
  let i = 0;
  while (i < p.length) {
    const ch = p[i];
    if (ch === '*') {
      if (p[i + 1] === '*') {
        if (p[i + 2] === '/') { out += '(?:.*/)?'; i += 3; }
        else { out += '.*'; i += 2; }
      } else { out += '[^/]*'; i++; }
    } else if (ch === '?') { out += '[^/]'; i++; }
    else if (ch === '{') {
      const close = p.indexOf('}', i);
      if (close !== -1) {
        const options = p.slice(i + 1, close).split(',').map((part) => part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
        out += '(?:' + options.join('|') + ')';
        i = close + 1;
      } else { out += '\\{'; i++; }
    } else {
      out += ch.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
      i++;
    }
  }
  out += '$';
  return new RegExp(out);
}

function walkFiles(root, options = {}, callback) {
  const maxFiles = options.maxFiles || 20000;
  const skipDirs = new Set(options.skipDirs || ['.git', 'node_modules', '.build', 'dist', '.swiftpm']);
  let count = 0;
  const stack = [root];
  while (stack.length) {
    const dir = stack.pop();
    let entries;
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { continue; }
    for (const entry of entries) {
      if (entry.name.startsWith('.DS_Store')) continue;
      const full = path.join(dir, entry.name);
      let stat;
      try { stat = fs.lstatSync(full); } catch { continue; }
      if (stat.isSymbolicLink()) continue;
      if (stat.isDirectory()) {
        if (skipDirs.has(entry.name)) continue;
        stack.push(full);
      } else if (stat.isFile()) {
        count++;
        if (callback(full, stat) === false) return;
        if (count >= maxFiles) return;
      }
    }
  }
}

function throwIfAborted(ctx) {
  if (ctx && ctx.signal && ctx.signal.aborted) {
    const error = new Error('Запрос отменён пользователем.');
    error.name = 'AbortError';
    throw error;
  }
}

async function walkFilesAsync(root, options = {}, callback, ctx = null) {
  const maxFiles = options.maxFiles || 20000;
  const skipDirs = new Set(options.skipDirs || ['.git', 'node_modules', '.build', 'dist', '.swiftpm']);
  let count = 0;
  const stack = [root];
  while (stack.length) {
    throwIfAborted(ctx);
    const dir = stack.pop();
    let entries;
    try { entries = await fs.promises.readdir(dir, { withFileTypes: true }); } catch { continue; }
    for (const entry of entries) {
      throwIfAborted(ctx);
      if (entry.name.startsWith('.DS_Store')) continue;
      const full = path.join(dir, entry.name);
      let stat;
      try { stat = await fs.promises.lstat(full); } catch { continue; }
      if (stat.isSymbolicLink()) continue;
      if (stat.isDirectory()) {
        if (skipDirs.has(entry.name)) continue;
        stack.push(full);
      } else if (stat.isFile()) {
        count++;
        if (await callback(full, stat) === false) return;
        if (count >= maxFiles) return;
      }
    }
  }
}

function spawnAsyncCollect(executable, args, options = {}) {
  return runProcess(executable, args, {
    cwd: options.cwd,
    env: options.env,
    signal: options.signal,
    timeout: options.timeout,
    maxBuffer: options.maxBuffer || 32 * 1024 * 1024
  });
}

// MARK: - File tools

define({
  name: 'glob',
  aliases: ['list_files'],
  plugin: 'workspace',
  requiresProject: true,
  description: 'Find files, not directories, whose paths match a glob pattern. Returns up to 100 paths in modification-time order.',
  schema: schema('glob', 'Find files whose paths match a glob pattern. Returns up to 100 paths in modification-time order.', {
    pattern: { type: 'string', description: 'Glob pattern, e.g. "**/*.swift" or "src/**/*.ts".' },
    path: { type: 'string', description: 'Optional subdirectory to search.' }
  }, ['pattern']),
  async handler(args, ctx) {
    const pattern = requireString(args, 'pattern', 'Не указан pattern.');
    const base = args.path ? resolve(ctx, args.path) : resolveInside(workspacePath(ctx), '.', allowOutside(ctx));
    const stat = pathExists(base);
    if (!stat || !stat.isDirectory()) throw new Error('Папка не найдена: ' + (args.path || '.'));
    const regex = globToRegExp(pattern);
    const matches = [];
    await walkFilesAsync(base, { maxFiles: 12000 }, (file, st) => {
      const rel = path.relative(base, file).split(path.sep).join('/');
      const check = pattern.includes('/') ? rel : path.basename(file);
      if (regex.test(check) || regex.test(rel)) matches.push({ file, mtime: st.mtimeMs });
    }, ctx);
    matches.sort((a, b) => b.mtime - a.mtime);
    if (!matches.length) return ok('Файлы не найдены.');
    const shown = matches.slice(0, 100).map((m) => path.relative(workspacePath(ctx), m.file).split(path.sep).join('/'));
    return ok(shown.join('\n') + (matches.length > 100 ? `\n… ещё ${matches.length - 100}` : ''));
  }
});

define({
  name: 'grep',
  aliases: ['search_files'],
  plugin: 'workspace',
  requiresProject: true,
  description: 'Search file contents with a regular expression and return matching file paths and lines.',
  schema: schema('grep', 'Search file contents with a regular expression. Returns matching file paths and lines.', {
    pattern: { type: 'string', description: 'Regular expression (or plain text) to search.' },
    path: { type: 'string', description: 'Subdirectory or file to search.' },
    include: { type: 'string', description: 'Optional glob for file names, e.g. "*.ts".' }
  }, ['pattern']),
  async handler(args, ctx) {
    const pattern = requireString(args, 'pattern', 'Не указан pattern.');
    let regex;
    try { regex = new RegExp(pattern, 'i'); } catch { regex = new RegExp(pattern.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'i'); }
    const include = args.include ? globToRegExp(args.include) : null;
    const base = args.path ? resolve(ctx, args.path) : resolveInside(workspacePath(ctx), '.', allowOutside(ctx));
    const baseStat = pathExists(base);
    if (!baseStat) throw new Error('Путь не найден: ' + (args.path || '.'));
    const files = [];
    if (baseStat.isFile()) files.push(base);
    else await walkFilesAsync(base, { maxFiles: 12000 }, (file, st) => {
      if (st.size > 2_000_000) return;
      if (include && !include.test(path.basename(file))) return;
      files.push(file);
    }, ctx);
    const lines = [];
    let matchedFiles = 0;
    for (const file of files) {
      throwIfAborted(ctx);
      let text;
      try {
        const buf = await fs.promises.readFile(file);
        if (buf.includes(0)) continue;
        text = buf.toString('utf8');
      } catch { continue; }
      const fileLines = text.split(/\r?\n/);
      let fileMatched = false;
      for (let i = 0; i < fileLines.length; i++) {
        if (regex.test(fileLines[i])) {
          if (!fileMatched) { matchedFiles++; fileMatched = true; }
          lines.push(`${displayPath(ctx, file)}:${i + 1}: ${truncate(fileLines[i].trim(), 240)}`);
          if (lines.length >= 200) break;
        }
      }
      if (lines.length >= 200) break;
    }
    if (!lines.length) return ok('Совпадений не найдено.');
    return ok(`Найдено совпадений: ${lines.length} в ${matchedFiles} файлах\n` + lines.join('\n'));
  }
});

define({
  name: 'read',
  aliases: ['read_file'],
  plugin: 'workspace',
  requiresProject: true,
  description: 'Read a text file, optionally a slice of lines.',
  schema: schema('read', 'Read a text file (optionally a slice of lines). Returns lines with line numbers.', {
    file_path: { type: 'string', description: 'Path to the file relative to the workspace.' },
    offset: { type: 'integer', description: '1-based line number to start from.' },
    limit: { type: 'integer', description: 'Maximum number of lines (default 2000).' }
  }, ['file_path']),
  handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    const stat = pathExists(file);
    if (!stat) throw new Error('Файл не найден: ' + args.file_path);
    if (stat.isDirectory()) throw new Error('Это папка, а не файл: ' + args.file_path);
    const text = fs.readFileSync(file, 'utf8');
    const lines = text.split(/\r?\n/);
    const offset = Math.max(1, intArg(args, 'offset', 1));
    const limit = Math.min(4000, Math.max(1, intArg(args, 'limit', 2000)));
    const slice = lines.slice(offset - 1, offset - 1 + limit);
    const numbered = slice.map((line, i) => `${offset + i}: ${line}`).join('\n');
    const header = `Файл: ${displayPath(ctx, file)} · строк: ${lines.length}\n`;
    return ok(header + truncate(numbered, 28000));
  }
});

define({
  name: 'read_image',
  plugin: 'workspace',
  requiresProject: true,
  description: 'Inspect an image file: format, size and dimensions.',
  schema: schema('read_image', 'Inspect an image file: format, size and dimensions.', {
    file_path: { type: 'string', description: 'Path to the image.' }
  }, ['file_path']),
  handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    const stat = pathExists(file);
    if (!stat || !stat.isFile()) throw new Error('Файл не найден: ' + args.file_path);
    const ext = fileExtension(file);
    const buf = fs.readFileSync(file);
    let width = 0;
    let height = 0;
    if (ext === 'png' && buf.length > 24) {
      width = buf.readUInt32BE(16); height = buf.readUInt32BE(20);
    } else if ((ext === 'jpg' || ext === 'jpeg') && buf.length > 4) {
      let i = 2;
      while (i + 9 < buf.length) {
        if (buf[i] !== 0xff) { i++; continue; }
        const marker = buf[i + 1];
        const len = buf.readUInt16BE(i + 2);
        if (marker >= 0xc0 && marker <= 0xc3) {
          height = buf.readUInt16BE(i + 5); width = buf.readUInt16BE(i + 7); break;
        }
        i += 2 + len;
      }
    } else if (ext === 'gif' && buf.length > 10) {
      width = buf.readUInt16LE(6); height = buf.readUInt16LE(8);
    } else if (ext === 'bmp' && buf.length > 26) {
      width = buf.readInt32LE(18); height = Math.abs(buf.readInt32LE(22));
    } else if (ext === 'webp' && buf.length > 30) {
      if (buf.slice(12, 16).toString() === 'VP8X') {
        width = 1 + buf.readUIntLE(24, 3); height = 1 + buf.readUIntLE(27, 3);
      }
    }
    const dims = width && height ? `${width}×${height}` : 'размеры не определены';
    return ok(`Изображение: ${displayPath(ctx, file)}\nФормат: ${ext.toUpperCase()}\nРазмер: ${bytes(stat.size)}\nРазмеры: ${dims}`);
  }
});

define({
  name: 'write',
  aliases: ['write_file'],
  plugin: 'workspace',
  mutating: true,
  requiresProject: true,
  description: 'Create or overwrite a file with text content.',
  schema: schema('write', 'Create or overwrite a file.', {
    file_path: { type: 'string', description: 'Path to the file.' },
    content: { type: 'string', description: 'Text content to write.' }
  }, ['file_path', 'content']),
  handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    const content = args.content == null ? '' : String(args.content);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content, 'utf8');
    return ok(`Файл записан: ${displayPath(ctx, file)} (${content.length} символов)`);
  }
});

define({
  name: 'edit',
  aliases: ['edit_file'],
  plugin: 'workspace',
  mutating: true,
  requiresProject: true,
  description: 'Replace an exact text fragment in a file.',
  schema: schema('edit', 'Replace an exact text fragment in a file.', {
    file_path: { type: 'string', description: 'Path to the file.' },
    old_string: { type: 'string', description: 'Exact text to replace.' },
    new_string: { type: 'string', description: 'Replacement text.' },
    replace_all: { type: 'boolean', description: 'Replace every occurrence.' }
  }, ['file_path', 'old_string', 'new_string']),
  handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    const oldString = String(args.old_string ?? '');
    const newString = String(args.new_string ?? '');
    if (!oldString) throw new Error('Не указан old_string.');
    const text = fs.readFileSync(file, 'utf8');
    const parts = text.split(oldString);
    if (parts.length === 1) throw new Error('Фрагмент не найден в файле.');
    const replaceAll = boolArg(args, 'replace_all', false);
    if (!replaceAll && parts.length > 2) throw new Error('Фрагмент встречается несколько раз; укажите replace_all: true или более длинный контекст.');
    const next = replaceAll ? parts.join(newString) : text.replace(oldString, () => newString);
    fs.writeFileSync(file, next, 'utf8');
    const count = replaceAll ? parts.length - 1 : 1;
    return ok(`Заменено вхождений: ${count} · ${displayPath(ctx, file)}`);
  }
});

define({
  name: 'apply_patch',
  plugin: 'workspace',
  mutating: true,
  requiresProject: true,
  description: 'Apply a Codex-style patch with Add File, Update File, Delete File, Move to and hunks.',
  schema: schema('apply_patch', 'Apply a patch with *** Begin Patch, Add/Update/Delete/Move File and hunks.', {
    input: { type: 'string', description: 'Patch text starting with *** Begin Patch.' }
  }, ['input']),
  handler(args, ctx) {
    const input = requireString(args, 'input', 'Не указан input (патч).');
    const lines = input.replace(/\r\n/g, '\n').split('\n');
    let i = 0;
    while (i < lines.length && !lines[i].startsWith('*** Begin Patch')) i++;
    if (i >= lines.length) throw new Error('Патч должен начинаться с *** Begin Patch.');
    i++;
    const results = [];
    let current = null;
    const flushUpdate = () => {
      if (!current) return;
      const file = resolve(ctx, current.path);
      let text = '';
      const stat = pathExists(file);
      if (stat && stat.isFile()) text = fs.readFileSync(file, 'utf8');
      else if (current.type === 'update') throw new Error('Файл не найден для обновления: ' + current.path);
      if (current.type === 'delete') {
        if (stat) fs.unlinkSync(file);
        results.push('Удалён: ' + current.path);
        current = null;
        return;
      }
      if (current.type === 'add') {
        const content = current.hunkLines.filter((l) => l.startsWith('+')).map((l) => l.slice(1)).join('\n');
        fs.mkdirSync(path.dirname(file), { recursive: true });
        fs.writeFileSync(file, content + (content.endsWith('\n') ? '' : '\n'), 'utf8');
        results.push('Добавлен: ' + current.path);
        current = null;
        return;
      }
      if (current.type === 'update') {
        const oldLines = text.split('\n');
        const newLines = [];
        let cursor = 0;
        let k = 0;
        const hunks = current.hunks;
        for (const hunk of hunks) {
          const hunkOld = [];
          const hunkNew = [];
          for (const line of hunk) {
            if (line.startsWith('+')) hunkNew.push(line.slice(1));
            else if (line.startsWith('-')) hunkOld.push(line.slice(1));
            else if (line.startsWith(' ')) { hunkOld.push(line.slice(1)); hunkNew.push(line.slice(1)); }
            else if (line === '') { hunkOld.push(''); hunkNew.push(''); }
          }
          // Find hunkOld in oldLines starting at cursor
          let found = -1;
          for (let start = cursor; start <= oldLines.length - hunkOld.length; start++) {
            let same = true;
            for (let t = 0; t < hunkOld.length; t++) {
              if (oldLines[start + t] !== hunkOld[t]) { same = false; break; }
            }
            if (same) { found = start; break; }
          }
          if (found === -1) {
            // Fallback: try matching only context/removed ignoring whitespace? fail clear
            throw new Error(`Не найден контекст патча для ${current.path}.`);
          }
          newLines.push(...oldLines.slice(k, found), ...hunkNew);
          cursor = found + hunkOld.length;
          k = cursor;
        }
        newLines.push(...oldLines.slice(k));
        let resultText = newLines.join('\n');
        if (current.moveTo) {
          const dest = resolve(ctx, current.moveTo);
          fs.mkdirSync(path.dirname(dest), { recursive: true });
          fs.writeFileSync(dest, resultText, 'utf8');
          fs.unlinkSync(file);
          results.push(`Обновлён и перемещён: ${current.path} → ${current.moveTo}`);
        } else {
          fs.writeFileSync(file, resultText, 'utf8');
          results.push('Обновлён: ' + current.path);
        }
        current = null;
      }
    };
    let hunk = null;
    for (; i < lines.length; i++) {
      const line = lines[i];
      if (line.startsWith('*** Begin Patch')) continue;
      if (line.startsWith('*** End Patch')) break;
      const header = line.match(/^\*\*\* (Add File|Update File|Delete File):\s*(.+)$/);
      if (header) {
        if (current) {
          if (current.type === 'update' && hunk) current.hunks.push(hunk);
          flushUpdate();
        }
        hunk = null;
        const type = header[1].startsWith('Add') ? 'add' : (header[1].startsWith('Delete') ? 'delete' : 'update');
        current = { type, path: header[2].trim(), moveTo: null, hunkLines: [], hunks: [] };
        hunk = null;
        continue;
      }
      if (!current) continue;
      const move = line.match(/^\*\*\* Move to:\s*(.+)$/);
      if (move) { current.moveTo = move[1].trim(); continue; }
      if (line.startsWith('@@')) {
        if (hunk) current.hunks.push(hunk);
        hunk = [];
        continue;
      }
      if (current.type === 'add') {
        if (line.startsWith('+')) current.hunkLines.push(line);
        else if (line === '') current.hunkLines.push('');
        continue;
      }
      if (current.type === 'update') {
        if (!hunk) hunk = [];
        if (line.startsWith('+') || line.startsWith('-') || line.startsWith(' ')) hunk.push(line);
      }
    }
    if (current && current.type === 'update') {
      if (hunk) current.hunks.push(hunk);
      flushUpdate();
    } else if (current) {
      if (current.type === 'delete') flushUpdate();
      else if (current.type === 'add') flushUpdate();
    }
    return ok(results.join('\n') || 'Патч применён.');
  }
});

define({
  name: 'str_replace_editor',
  plugin: 'workspace',
  mutating: true,
  requiresProject: true,
  description: 'Line-oriented file editor: view, create, str_replace, insert.',
  schema: schema('str_replace_editor', 'View, create, replace or insert text in a file.', {
    command: { type: 'string', enum: ['view', 'create', 'str_replace', 'insert'], description: 'Operation.' },
    path: { type: 'string', description: 'File path.' },
    file_text: { type: 'string', description: 'Content for create.' },
    old_str: { type: 'string', description: 'Text to replace for str_replace.' },
    new_str: { type: 'string', description: 'New text for str_replace/insert.' },
    insert_line: { type: 'integer', description: '1-based line number after which to insert.' },
    view_range: { type: 'array', items: { type: 'integer' }, description: '[start, end] 1-based lines for view.' }
  }, ['command', 'path']),
  handler(args, ctx) {
    const command = requireString(args, 'command', 'Не указан command.').toLowerCase();
    const file = resolve(ctx, requireString(args, 'path', 'Не указан path.'));
    if (command === 'view') {
      if (!fs.existsSync(file)) throw new Error('Файл не найден: ' + args.path);
      const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/);
      const range = Array.isArray(args.view_range) && args.view_range.length === 2 ? args.view_range : [1, lines.length];
      const start = Math.max(1, Number(range[0]) || 1);
      const end = Math.min(lines.length, Number(range[1]) < 0 ? lines.length : (Number(range[1]) || lines.length));
      const out = [];
      for (let n = start; n <= end; n++) out.push(`${n}: ${lines[n - 1]}`);
      return ok(out.join('\n'));
    }
    if (command === 'create') {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, String(args.file_text ?? ''), 'utf8');
      return ok('Файл создан: ' + displayPath(ctx, file));
    }
    if (command === 'str_replace') {
      const oldStr = String(args.old_str ?? '');
      if (!oldStr) throw new Error('Не указан old_str.');
      const text = fs.readFileSync(file, 'utf8');
      if (!text.includes(oldStr)) throw new Error('Строка old_str не найдена.');
      const next = text.replace(oldStr, () => String(args.new_str ?? ''));
      fs.writeFileSync(file, next, 'utf8');
      return ok('Заменено в ' + displayPath(ctx, file));
    }
    if (command === 'insert') {
      const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/);
      const lineNo = Math.max(0, Math.min(lines.length, intArg(args, 'insert_line', 0)));
      const insert = String(args.new_str ?? '').split(/\r?\n/);
      lines.splice(lineNo, 0, ...insert);
      fs.writeFileSync(file, lines.join('\n'), 'utf8');
      return ok(`Вставлено после строки ${lineNo}: ${displayPath(ctx, file)}`);
    }
    throw new Error('Неизвестная команда str_replace_editor: ' + command);
  }
});

// MARK: - Office documents

function stripXmlText(xml) {
  return String(xml || '')
    .replace(/<w:p[ >]/g, '\n<w:p ')
    .replace(/<w:br[^>]*>/g, '\n')
    .replace(/<a:br[^>]*>/g, '\n')
    .replace(/<a:p[ >]/g, '\n<a:p ')
    .replace(/<[^>]+>/g, '')
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&')
    .replace(/&quot;/g, '"').replace(/&apos;/g, "'")
    .replace(/[ \t]+/g, ' ')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

async function extractOfficeText(file, ext, ctx = null) {
  const signal = ctx && ctx.signal;
  const list = await spawnAsyncCollect('unzip', ['-Z1', file], { timeout: 60000, signal });
  if (list.status !== 0) throw new Error('Не удалось открыть архив ' + path.basename(file) + ': ' + truncate(String(list.stderr || ''), 300));
  const entries = String(list.stdout || '').split(/\r?\n/).filter(Boolean);
  const readEntry = async (name) => {
    const res = await spawnAsyncCollect('unzip', ['-p', file, name], { timeout: 60000, signal });
    return res.status === 0 ? String(res.stdout || '') : '';
  };
  if (ext === 'docx') {
    if (!entries.includes('word/document.xml')) throw new Error('В .docx нет word/document.xml.');
    return 'Документ DOCX: ' + path.basename(file) + '\n\n' + stripXmlText(await readEntry('word/document.xml'));
  }
  if (ext === 'pptx') {
    const slides = entries.filter((e) => /^ppt\/slides\/slide\d+\.xml$/.test(e)).sort((a, b) => {
      const na = parseInt(a.match(/slide(\d+)\.xml/)[1], 10);
      const nb = parseInt(b.match(/slide(\d+)\.xml/)[1], 10);
      return na - nb;
    });
    if (!slides.length) throw new Error('В .pptx нет слайдов.');
    const blocks = [];
    for (let index = 0; index < slides.length; index++) {
      blocks.push(`Слайд ${index + 1}:\n` + stripXmlText(await readEntry(slides[index])));
    }
    return 'Презентация PPTX: ' + path.basename(file) + '\n\n' + blocks.join('\n\n');
  }
  if (ext === 'xlsx') {
    const sharedXml = await readEntry('xl/sharedStrings.xml');
    const shared = [];
    for (const m of sharedXml.matchAll(/<si>([\s\S]*?)<\/si>/g)) shared.push(stripXmlText(m[1]));
    const sheets = entries.filter((e) => /^xl\/worksheets\/sheet\d+\.xml$/.test(e)).sort();
    if (!sheets.length) throw new Error('В .xlsx нет листов.');
    const blocks = [];
    for (let index = 0; index < sheets.length; index++) {
      const xml = await readEntry(sheets[index]);
      const rows = [];
      for (const rowMatch of xml.matchAll(/<row[^>]*>([\s\S]*?)<\/row>/g)) {
        const cells = [];
        for (const cellMatch of rowMatch[1].matchAll(/<c([^>]*)>([\s\S]*?)<\/c>/g)) {
          const attrs = cellMatch[1] || '';
          const body = cellMatch[2] || '';
          const t = (attrs.match(/\bt="([^"]+)"/) || [])[1];
          const v = (body.match(/<v>([\s\S]*?)<\/v>/) || [])[1];
          if (t === 's' && v != null) cells.push(shared[parseInt(v, 10)] || '');
          else if (t === 'inlineStr') cells.push(stripXmlText((body.match(/<is>([\s\S]*?)<\/is>/) || [])[1] || ''));
          else cells.push(v != null ? String(v) : '');
        }
        if (cells.some((c) => c !== '')) rows.push(cells.join(' | '));
      }
      blocks.push(`Лист ${index + 1}:\n` + rows.join('\n'));
    }
    return 'Таблица XLSX: ' + path.basename(file) + '\n\n' + blocks.join('\n\n');
  }
  throw new Error('Поддерживаются .docx, .xlsx и .pptx.');
}

async function readPdfText(file, ctx = null) {
  const bin = findBinary('pdftotext', ['/usr/bin', '/usr/local/bin', '/opt/homebrew/bin']);
  if (!bin) throw new Error('Для чтения PDF установите pdftotext (poppler-utils, пакет poppler-utils).');
  const res = await spawnAsyncCollect(bin, ['-layout', file, '-'], { timeout: 120000, signal: ctx && ctx.signal });
  if (res.status !== 0) throw new Error('pdftotext: ' + truncate(String(res.stderr || ''), 300));
  return String(res.stdout || '');
}

async function ocrImage(file, ctx = null) {
  const bin = findBinary('tesseract', ['/usr/bin', '/usr/local/bin', '/opt/homebrew/bin']);
  if (!bin) return '';
  const res = await spawnAsyncCollect(bin, [file, 'stdout', '-l', 'rus+eng'], { timeout: 120000, signal: ctx && ctx.signal });
  if (res.status !== 0) return '';
  return String(res.stdout || '').trim();
}

function libreOfficePath() {
  return findBinary('soffice', ['/usr/bin', '/usr/local/bin', '/opt/libreoffice/program', '/Applications/LibreOffice.app/Contents/MacOS'])
    || findBinary('libreoffice', ['/usr/bin', '/usr/local/bin'])
    || null;
}

function simpleTextPDF(text) {
  const lines = String(text || '').replace(/\r\n/g, '\n').split('\n');
  const esc = (s) => s.replace(/[^\x20-\x7E]/g, '?').replace(/\\/g, '\\\\').replace(/\(/g, '\\(').replace(/\)/g, '\\)');
  const perPage = 52;
  const pages = [];
  for (let i = 0; i < Math.max(1, lines.length); i += perPage) {
    const chunk = lines.slice(i, i + perPage);
    let stream = 'BT\n/F1 11 Tf\n40 802 Td\n14 TL\n';
    for (const line of chunk) stream += `(${esc(line)}) Tj\nT*\n`;
    stream += 'ET\n';
    pages.push(stream);
  }
  const objects = [];
  const pageIds = [];
  // 1 Catalog, 2 Pages, 3 Font, then pages and contents
  let nextId = 4;
  const pageObjects = [];
  for (let p = 0; p < pages.length; p++) {
    const pageId = nextId++;
    const contentId = nextId++;
    pageIds.push(pageId);
    pageObjects.push({ pageId, contentId, stream: pages[p] });
  }
  const chunks = [];
  chunks.push('%PDF-1.4\n');
  const offsets = [0];
  const addObj = (id, body) => {
    offsets[id] = chunks.join('').length;
    chunks.push(`${id} 0 obj\n${body}\nendobj\n`);
  };
  addObj(1, '<< /Type /Catalog /Pages 2 0 R >>');
  addObj(2, `<< /Type /Pages /Kids [${pageIds.map((id) => `${id} 0 R`).join(' ')}] /Count ${pageIds.length} >>`);
  addObj(3, '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  for (const page of pageObjects) {
    addObj(page.pageId, `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents ${page.contentId} 0 R >>`);
    addObj(page.contentId, `<< /Length ${Buffer.byteLength(page.stream, 'utf8')} >>\nstream\n${page.stream}endstream`);
  }
  const xrefOffset = chunks.join('').length;
  let xref = `xref\n0 ${nextId}\n0000000000 65535 f \n`;
  for (let i = 1; i < nextId; i++) xref += String(offsets[i] || 0).padStart(10, '0') + ' 00000 n \n';
  chunks.push(xref);
  chunks.push(`trailer\n<< /Size ${nextId} /Root 1 0 R >>\nstartxref\n${xrefOffset}\n%%EOF\n`);
  return Buffer.from(chunks.join(''), 'utf8');
}

define({
  name: 'office_read',
  hidden: true,
  plugin: 'workspace',
  requiresProject: true,
  description: 'Read text from .docx, .xlsx, .pptx, .pdf or images (OCR via tesseract if installed).',
  schema: schema('office_read', 'Read text from Office documents, PDF or images.', {
    file_path: { type: 'string', description: 'Path to the document.' }
  }, ['file_path']),
  async handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    const stat = pathExists(file);
    if (!stat || !stat.isFile()) throw new Error('Файл не найден: ' + args.file_path);
    const ext = fileExtension(file);
    if (ext === 'pdf') {
      const text = await readPdfText(file, ctx);
      return ok('Документ PDF: ' + path.basename(file) + '\n\n' + truncate(text || '(текст не найден)', 28000));
    }
    if (isImagePath(file)) {
      const text = await ocrImage(file, ctx);
      return ok(`Изображение ${ext.toUpperCase()}: ${path.basename(file)}\n\n` + (text ? truncate(text, 28000) : '(текст не распознан — установите tesseract для OCR)'));
    }
    if (!['docx', 'xlsx', 'pptx'].includes(ext)) throw new Error('Поддерживаются только .docx, .xlsx, .pptx, .pdf и изображения.');
    return ok(truncate(await extractOfficeText(file, ext, ctx), 28000));
  }
});

define({
  name: 'document_convert',
  plugin: 'workspace',
  mutating: true,
  requiresProject: true,
  description: 'Convert a document to another format (txt, md, pdf, docx, xlsx, csv and others via LibreOffice).',
  schema: schema('document_convert', 'Convert a document to another format.', {
    input: { type: 'string', description: 'Path to the source document.' },
    format: { type: 'string', description: 'Target format: txt, md, pdf, docx, odt, xlsx, ods, csv, pptx, odp.' },
    sheet: { type: 'string', description: 'Optional sheet name.' }
  }, ['input', 'format']),
  async handler(args, ctx) {
    const input = resolve(ctx, requireString(args, 'input', 'Не указан input.'));
    const stat = pathExists(input);
    if (!stat || !stat.isFile()) throw new Error('Файл не найден: ' + args.input);
    const format = requireString(args, 'format', 'Не указан format.').toLowerCase();
    const ext = fileExtension(input);
    const dir = path.join(os.tmpdir(), 'MelonHarness-Documents', uuid());
    fs.mkdirSync(dir, { recursive: true });
    if (ext === format) {
      const dest = path.join(dir, path.basename(input));
      fs.copyFileSync(input, dest);
      return ok(`Файл уже в формате ${format}: ${dest}`);
    }
    const textFormats = ['txt', 'md', 'markdown'];
    if (textFormats.includes(format)) {
      const text = ['docx', 'xlsx', 'pptx'].includes(ext) ? await extractOfficeText(input, ext, ctx)
        : (ext === 'pdf' ? await readPdfText(input, ctx) : fs.readFileSync(input, 'utf8'));
      const outExt = format === 'markdown' ? 'md' : format;
      const dest = path.join(dir, path.basename(input, path.extname(input)) + '.' + outExt);
      fs.writeFileSync(dest, text, 'utf8');
      return ok(`Документ преобразован в ${outExt}: ${dest}`);
    }
    const soffice = libreOfficePath();
    if (soffice) {
      const expected = path.join(dir, path.basename(input, path.extname(input)) + '.' + format);
      const res = await spawnAsyncCollect(soffice, ['--headless', '--convert-to', format, '--outdir', dir, input], { timeout: 180000, signal: ctx.signal });
      if (res.status === 0 && fs.existsSync(expected)) return ok(`Документ преобразован в ${format}: ${expected}`);
      const files = fs.readdirSync(dir);
      if (files.length) return ok(`Документ преобразован в ${format}: ${path.join(dir, files[0])}`);
      throw new Error('LibreOffice не смог преобразовать файл.');
    }
    if (format === 'pdf' && ['txt', 'md', 'markdown', 'html', 'htm'].includes(ext)) {
      const raw = fs.readFileSync(input, 'utf8');
      const text = ['html', 'htm'].includes(ext) ? htmlToText(raw) : raw;
      const dest = path.join(dir, path.basename(input, path.extname(input)) + '.pdf');
      fs.writeFileSync(dest, simpleTextPDF(text));
      return ok(`Текст преобразован в PDF: ${dest}`);
    }
    throw new Error(`Для преобразования ${ext || 'файла'} → ${format} установите LibreOffice (soffice).`);
  }
});

define({
  name: 'document_recalculate',
  plugin: 'workspace',
  mutating: true,
  requiresProject: true,
  description: 'Recalculate an xlsx/ods workbook (requires LibreOffice; otherwise copies the file).',
  schema: schema('document_recalculate', 'Recalculate a spreadsheet workbook.', {
    input: { type: 'string', description: 'Path to the workbook.' },
    format: { type: 'string', description: 'xlsx or ods.' }
  }, ['input', 'format']),
  async handler(args, ctx) {
    const input = resolve(ctx, requireString(args, 'input', 'Не указан input.'));
    const format = requireString(args, 'format', 'Не указан format.').toLowerCase();
    if (!['xlsx', 'ods'].includes(format)) throw new Error('Поддерживаются форматы xlsx и ods.');
    if (!fs.existsSync(input)) throw new Error('Файл не найден: ' + args.input);
    const ext = fileExtension(input);
    const dir = path.join(os.tmpdir(), 'MelonHarness-Documents', uuid());
    fs.mkdirSync(dir, { recursive: true });
    const soffice = libreOfficePath();
    if (soffice) {
      const res = await spawnAsyncCollect(soffice, ['--headless', '--convert-to', format, '--outdir', dir, input], { timeout: 180000, signal: ctx.signal });
      const expected = path.join(dir, path.basename(input, path.extname(input)) + '.' + format);
      if (res.status === 0 && fs.existsSync(expected)) return ok(`Книга пересчитана и сохранена (${format}): ${expected}`);
      const files = fs.readdirSync(dir);
      if (files.length) return ok(`Книга пересчитана и сохранена (${format}): ${path.join(dir, files[0])}`);
    }
    if (ext !== format) throw new Error(`Для пересчёта ${ext.toUpperCase()} → ${format} нужен LibreOffice (soffice).`);
    const dest = path.join(dir, path.basename(input));
    fs.copyFileSync(input, dest);
    return ok(`Книга скопирована без пересчёта (LibreOffice не установлен): ${dest}`);
  }
});

define({
  name: 'document_render',
  plugin: 'workspace',
  mutating: true,
  requiresProject: true,
  description: 'Render pages of a PDF or Office document into PNG files.',
  schema: schema('document_render', 'Render pages of a PDF or Office document to PNG.', {
    input: { type: 'string', description: 'Path to the document.' },
    pages: { type: 'array', items: { type: 'integer' }, description: '1-based page numbers; empty for all pages.' },
    dpi: { type: 'integer', description: 'Resolution, default 144.' }
  }, ['input']),
  async handler(args, ctx) {
    const input = resolve(ctx, requireString(args, 'input', 'Не указан input.'));
    if (!fs.existsSync(input)) throw new Error('Файл не найден: ' + args.input);
    let pages = [];
    if (args.pages != null) {
      if (!Array.isArray(args.pages)) throw new Error('pages должен быть массивом номеров страниц.');
      pages = args.pages.map((value) => Number(value));
      if (pages.some((page) => !Number.isInteger(page) || page < 1)) {
        throw new Error('pages: номера страниц должны быть целыми числами от 1.');
      }
      pages = [...new Set(pages)].sort((a, b) => a - b);
    }
    const ext = fileExtension(input);
    const dir = path.join(os.tmpdir(), 'MelonHarness-Documents', uuid());
    fs.mkdirSync(dir, { recursive: true });
    const dpi = Math.min(600, Math.max(24, intArg(args, 'dpi', 144)));
    let pdf = input;
    if (['docx', 'doc', 'xlsx', 'ods', 'pptx', 'odp', 'odt'].includes(ext)) {
      const soffice = libreOfficePath();
      if (!soffice) throw new Error('Для рендера офисных документов установите LibreOffice.');
      const res = await spawnAsyncCollect(soffice, ['--headless', '--convert-to', 'pdf', '--outdir', dir, input], { timeout: 180000, signal: ctx.signal });
      pdf = path.join(dir, path.basename(input, path.extname(input)) + '.pdf');
      if (res.status !== 0 || !fs.existsSync(pdf)) throw new Error('LibreOffice не смог преобразовать документ в PDF.');
    }
    if (ext === 'pdf' || pdf !== input) {
      const bin = findBinary('pdftoppm', ['/usr/bin', '/usr/local/bin', '/opt/homebrew/bin']);
      if (!bin) throw new Error('Для рендера PDF установите pdftoppm (poppler-utils).');
      const prefix = path.join(dir, path.basename(input, path.extname(input)));
      const files = [];
      if (!pages.length) {
        const res = await spawnAsyncCollect(bin, ['-png', '-r', String(dpi), pdf, prefix], { timeout: 180000, signal: ctx.signal });
        if (res.status !== 0) throw new Error('pdftoppm: ' + truncate(String(res.stderr || ''), 300));
        const rendered = fs.readdirSync(dir).filter((f) => f.endsWith('.png')).sort().map((f) => path.join(dir, f));
        files.push(...rendered);
      } else {
        for (const page of pages) {
          const pagePrefix = path.join(dir, `${path.basename(input, path.extname(input))}-page-${page}`);
          const res = await spawnAsyncCollect(bin, ['-png', '-r', String(dpi), '-f', String(page), '-l', String(page), '-singlefile', pdf, pagePrefix], { timeout: 180000, signal: ctx.signal });
          if (res.status !== 0) throw new Error(`pdftoppm (стр. ${page}): ` + truncate(String(res.stderr || ''), 300));
          const file = pagePrefix + '.png';
          if (!fs.existsSync(file)) throw new Error(`Страница ${page} не отрисована (возможно, её нет в документе).`);
          files.push(file);
        }
      }
      if (!files.length) throw new Error('PDF не отрисован.');
      return ok(`Отрисовано страниц: ${files.length}\n` + files.join('\n'));
    }
    if (isImagePath(input)) {
      const dest = path.join(dir, path.basename(input));
      fs.copyFileSync(input, dest);
      return ok('Изображение готово к просмотру: ' + dest);
    }
    throw new Error('Неподдерживаемый тип для document_render: .' + ext);
  }
});

// MARK: - Background jobs and shell

class JobManager {
  constructor({ onUpdate } = {}) {
    this.jobs = new Map();
    this.nextId = 1;
    this.onUpdate = onUpdate || (() => {});
  }

  start(command, cwd, options = {}) {
    const id = 'job-' + this.nextId++;
    const child = spawn('/bin/bash', ['-c', command], {
      cwd,
      env: process.env,
      detached: true,
      stdio: ['ignore', 'pipe', 'pipe']
    });
    if (child.pid) children.register(child.pid, { command: 'bash', label: 'bash -c ' + command.slice(0, 60) });
    const job = {
      id,
      command,
      title: options.description || command.slice(0, 80),
      cwd,
      status: 'running',
      exitCode: null,
      startedAt: new Date().toISOString(),
      finishedAt: null,
      output: '',
      child,
      exited: false,
      timeoutMs: options.timeoutMs || 0
    };
    const append = (chunk) => {
      job.output += chunk.toString('utf8');
      if (job.output.length > 300000) job.output = job.output.slice(-200000);
      this.onUpdate({ id, status: job.status, output: job.output.slice(-3000) });
    };
    child.stdout.on('data', append);
    child.stderr.on('data', append);
    child.on('error', (error) => {
      job.exited = true;
      if (child.pid) children.unregister(child.pid);
      if (job.timer) clearTimeout(job.timer);
      job.output += `\nОшибка запуска: ${formatError(error)}\n`;
      job.status = 'failed';
      job.finishedAt = new Date().toISOString();
      this.onUpdate({ id, status: job.status, output: job.output.slice(-3000) });
    });
    child.on('exit', (code, signal) => {
      job.exited = true;
      if (child.pid) children.unregister(child.pid);
      if (job.timer) clearTimeout(job.timer);
      if (job.status === 'running') {
        job.status = code === 0 ? 'completed' : (signal ? 'killed' : 'failed');
      }
      job.exitCode = code;
      job.finishedAt = new Date().toISOString();
      this.onUpdate({ id, status: job.status, exitCode: code, output: job.output.slice(-3000) });
    });
    if (job.timeoutMs > 0) {
      job.timer = setTimeout(() => {
        if (job.status === 'running') this.kill(id, 'timeout');
      }, job.timeoutMs);
    }
    this.jobs.set(id, job);
    this.onUpdate({ id, status: job.status, output: '' });
    return job;
  }

  list() {
    return [...this.jobs.values()].map((job) => ({
      id: job.id, title: job.title, status: job.status, exitCode: job.exitCode,
      startedAt: job.startedAt, finishedAt: job.finishedAt, command: job.command
    }));
  }

  get(id) {
    return this.jobs.get(id) || null;
  }

  async output(id, { wait = false, timeoutMs = 30000 } = {}) {
    const job = this.jobs.get(id);
    if (!job) throw new Error('Фоновая задача не найдена: ' + id);
    if (wait && job.status === 'running') {
      const deadline = Date.now() + Math.min(60000, Math.max(100, timeoutMs));
      while (job.status === 'running' && Date.now() < deadline) await sleep(100);
    }
    return { id: job.id, status: job.status, exitCode: job.exitCode, output: job.output };
  }

  kill(id, reason = '') {
    const job = this.jobs.get(id);
    if (!job) throw new Error('Фоновая задача не найдена: ' + id);
    if (job.status === 'running' && job.child && job.child.pid) {
      const pid = job.child.pid;
      try { process.kill(-pid, 'SIGTERM'); } catch {}
      const killTimer = setTimeout(() => {
        if (!job.exited && job.status === 'killed') {
          try { process.kill(-pid, 'SIGKILL'); } catch {}
        }
      }, 1000);
      killTimer.unref?.();
      job.killTimer = killTimer;
      if (job.timer) clearTimeout(job.timer);
      job.status = 'killed';
      job.finishedAt = new Date().toISOString();
      this.onUpdate({ id, status: job.status, reason });
    }
    return job;
  }

  terminateAll() {
    for (const job of this.jobs.values()) {
      if (job.status === 'running') {
        try { if (job.child && job.child.pid) process.kill(-job.child.pid, 'SIGKILL'); } catch {}
      }
      if (job.timer) clearTimeout(job.timer);
      if (job.killTimer) clearTimeout(job.killTimer);
    }
  }
}

function resolveWorkdir(ctx, raw) {
  if (!raw) return resolveInside(workspacePath(ctx), '.', allowOutside(ctx));
  const dir = resolve(ctx, raw);
  const stat = pathExists(dir);
  if (!stat || !stat.isDirectory()) throw new Error('Рабочая папка не найдена: ' + raw);
  return dir;
}

function spawnShell(executable, command, cwd, timeoutMs, extraEnv = {}, signal = null) {
  return new Promise((resolvePromise) => {
    const child = spawn(executable, ['-c', command], {
      cwd,
      env: { ...process.env, ...extraEnv },
      detached: true,
      stdio: ['ignore', 'pipe', 'pipe']
    });
    let output = '';
    let done = false;
    let cancelled = false;
    const killTree = (name) => {
      try { process.kill(-child.pid, name); } catch { try { child.kill(name); } catch {} }
    };
    const timer = timeoutMs > 0 ? setTimeout(() => {
      if (done) return;
      killTree('SIGKILL');
      finish(-1, true, false);
    }, timeoutMs) : null;
    const onAbort = () => {
      if (done) return;
      cancelled = true;
      killTree('SIGKILL');
      finish(-1, false, true);
    };
    if (signal) {
      if (signal.aborted) onAbort();
      else signal.addEventListener('abort', onAbort, { once: true });
    }
    if (child.pid) children.register(child.pid, { command: 'bash', label: 'bash -c ' + command.slice(0, 60) });
    const append = (chunk) => {
      output += chunk.toString('utf8');
      if (output.length > 400000) output = output.slice(-300000);
    };
    child.stdout.on('data', append);
    child.stderr.on('data', append);
    child.on('error', (error) => {
      append('\n' + formatError(error) + '\n');
      finish(127, false, false);
    });
    child.on('exit', (code) => finish(code == null ? -1 : code, false, cancelled));
    function finish(code, timedOut, wasCancelled) {
      if (done) return;
      done = true;
      if (child.pid) children.unregister(child.pid);
      if (timer) clearTimeout(timer);
      if (signal) { try { signal.removeEventListener('abort', onAbort); } catch {} }
      resolvePromise({ code, output, timedOut, cancelled: !!wasCancelled });
    }
  });
}

define({
  name: 'bash',
  aliases: ['run_command'],
  plugin: 'terminal',
  mutating: true,
  requiresProject: true,
  description: 'Run a shell command with bash in the project (or workdir). Output is truncated to its tail.',
  schema: schema('bash', 'Run a shell command in the project directory.', {
    description: { type: 'string', description: 'Short description of the command.' },
    command: { type: 'string', description: 'Command to execute.' },
    timeoutMs: { type: 'number', description: 'Timeout in ms, default 60000, max 600000.' },
    workdir: { type: 'string', description: 'Working directory relative to workspace.' },
    run_in_background: { type: 'boolean', description: 'Run in background and return a job id.' }
  }, ['command']),
  async handler(args, ctx) {
    const command = requireString(args, 'command', 'Не указан command.');
    const cwd = resolveWorkdir(ctx, args.workdir);
    const rawTimeout = args.timeoutMs != null ? args.timeoutMs : args.timeout_ms;
    const timeout = Math.min(600000, Math.max(1000, Number(rawTimeout || 60000)));
    if (boolArg(args, 'run_in_background', false)) {
      const jobTimeout = rawTimeout != null && Number(rawTimeout) > 0 ? timeout : 0;
      const job = ctx.jobs.start(command, cwd, { description: args.description || command.slice(0, 80), timeoutMs: jobTimeout });
      return ok(`Фоновая задача запущена: ${job.id} · ${job.title}`);
    }
    const result = await spawnShell('/bin/bash', command, cwd, timeout, {}, ctx.signal || null);
    const output = stripAnsi(result.output);
    if (result.cancelled) {
      return ok('Команда остановлена пользователем.' + (output ? '\n' + truncate(output, 28000) : ''));
    }
    const header = result.timedOut
      ? `Команда остановлена по таймауту ${timeout} мс.`
      : `Код выхода: ${result.code}`;
    return ok(header + (output ? '\n' + truncate(output, 28000) : '\n(вывод пуст)'));
  }
});

define({
  name: 'pwsh',
  plugin: 'terminal',
  mutating: true,
  requiresProject: true,
  description: 'Run a PowerShell command if pwsh is installed.',
  schema: schema('pwsh', 'Run a PowerShell command.', {
    command: { type: 'string', description: 'PowerShell command.' },
    workdir: { type: 'string', description: 'Working directory.' },
    timeoutMs: { type: 'number', description: 'Timeout in ms.' }
  }, ['command']),
  async handler(args, ctx) {
    const command = requireString(args, 'command', 'Не указан command.');
    const pwsh = findBinary('pwsh', ['/usr/bin', '/usr/local/bin', '/opt/microsoft/powershell/7', '/snap/bin']);
    if (!pwsh) throw new Error('pwsh не установлен в системе (PowerShell 7). Установите его или используйте bash.');
    const cwd = resolveWorkdir(ctx, args.workdir);
    const timeout = Math.min(600000, Math.max(1000, Number(args.timeoutMs || 60000)));
    const result = await spawnShell(pwsh, command, cwd, timeout, {}, ctx.signal || null);
    if (result.cancelled) return ok('Команда остановлена пользователем.\n' + truncate(stripAnsi(result.output), 28000));
    return ok((result.timedOut ? `Таймаут ${timeout} мс.` : `Код выхода: ${result.code}`) + '\n' + truncate(stripAnsi(result.output), 28000));
  }
});

define({
  name: 'job_list',
  plugin: 'terminal',
  description: 'List background bash jobs.',
  schema: schema('job_list', 'List background bash jobs.', {}, []),
  handler(args, ctx) {
    const jobs = ctx.jobs ? ctx.jobs.list() : [];
    if (!jobs.length) return ok('Фоновых задач нет.');
    return ok(`Фоновые задачи (${jobs.length}):\n` + jobs.map((j) => `- ${j.id} · ${j.status}${j.exitCode != null ? ' · exit ' + j.exitCode : ''} · «${j.title}»`).join('\n'));
  }
});

define({
  name: 'job_output',
  plugin: 'terminal',
  description: 'Read output of a background job, optionally waiting for completion.',
  schema: schema('job_output', 'Read output of a background job.', {
    job_id: { type: 'string', description: 'Job id.' },
    wait: { type: 'boolean', description: 'Wait until the job finishes.' },
    timeout_ms: { type: 'number', description: 'Max wait in ms.' }
  }, ['job_id']),
  async handler(args, ctx) {
    const id = requireString(args, 'job_id', 'Не указан job_id.');
    const result = await ctx.jobs.output(id, { wait: boolArg(args, 'wait', false), timeoutMs: Number(args.timeout_ms || args.timeoutMs || 30000) });
    return ok(`Задача ${result.id} · ${result.status}${result.exitCode != null ? ' · код ' + result.exitCode : ''}\n` + truncate(stripAnsi(result.output), 28000));
  }
});

define({
  name: 'job_kill',
  plugin: 'terminal',
  mutating: true,
  description: 'Stop a background job.',
  schema: schema('job_kill', 'Stop a background job.', {
    job_id: { type: 'string', description: 'Job id.' },
    reason: { type: 'string', description: 'Optional reason.' }
  }, ['job_id']),
  handler(args, ctx) {
    const id = requireString(args, 'job_id', 'Не указан job_id.');
    ctx.jobs.kill(id, args.reason || '');
    return ok(`Задача ${id} остановлена.`);
  }
});

define({
  name: 'terminal_open',
  plugin: 'terminal',
  mutating: true,
  requiresProject: true,
  description: 'Open an interactive terminal session in the workspace.',
  schema: schema('terminal_open', 'Open an interactive terminal session in the workspace.', {
    type: { type: 'string', description: 'Terminal type: shell, bash, zsh, sh, pwsh.' },
    cwd: { type: 'string', description: 'Working directory relative to workspace.' },
    name: { type: 'string', description: 'Optional session title.' },
    title: { type: 'string', description: 'Optional session title.' }
  }, []),
  handler(args, ctx) {
    const type = String(args.type || 'shell').toLowerCase();
    if (!['shell', 'bash', 'zsh', 'sh', 'terminal', 'pwsh', 'powershell'].includes(type)) {
      throw new Error(`Неизвестный тип терминала «${type}». Доступно: shell, bash, zsh, pwsh.`);
    }
    const cwd = args.cwd ? resolveWorkdir(ctx, args.cwd) : resolveInside(workspacePath(ctx), '.', allowOutside(ctx));
    const session = ctx.terminals.open(cwd, args.name || args.title);
    return ok(`Терминал открыт: ${session.id} · ${session.title} · ${session.cwd}`);
  }
});

define({
  name: 'terminal_list',
  plugin: 'terminal',
  description: 'List interactive terminal sessions.',
  schema: schema('terminal_list', 'List terminal sessions.', {}, []),
  handler(args, ctx) {
    const list = ctx.terminals.list();
    if (!list.length) return ok('Терминалов нет. Откройте: terminal_open(type: "shell").');
    return ok(`Терминалы (${list.length}):\n` + list.map((t) => `- ${t.id} · ${t.title} · ${t.running ? 'работает' : 'остановлен'} · ${t.cwd}`).join('\n'));
  }
});

define({
  name: 'terminal_read',
  plugin: 'terminal',
  description: 'Read output of an interactive terminal.',
  schema: schema('terminal_read', 'Read output of a terminal session.', {
    id: { type: 'string', description: 'Session id (default: active terminal).' },
    sessionId: { type: 'string', description: 'Terminal session id.' },
    session_id: { type: 'string', description: 'Session id.' },
    offset: { type: 'number', description: 'Line offset from the end (default 0).' },
    count: { type: 'number', description: 'Requested line count (default 500).' },
    lines: { type: 'number', description: 'Newest lines to read.' }
  }, []),
  handler(args, ctx) {
    return readTerminalOutput(args, ctx);
  }
});

define({
  name: 'user_terminal_read',
  plugin: 'terminal',
  description: 'Read output of a user terminal tab.',
  schema: schema('user_terminal_read', 'Read output of a user terminal session.', {
    id: { type: 'string', description: 'Terminal id from user_terminal_list.' },
    sessionId: { type: 'string' },
    lines: { type: 'integer', description: 'Newest lines to read (default 500).' }
  }, ['id']),
  handler(args, ctx) {
    return readTerminalOutput(args, ctx);
  }
});

function findTerminalSession(args, ctx) {
  const raw = String(args.sessionId || args.id || args.terminal_id || args.session_id || '').trim();
  const list = ctx.terminals.list();
  if (!raw) {
    if (!list.length) return null;
    return list[list.length - 1];
  }
  const found = list.find((t) => t.id === raw)
    || list.find((t) => t.id.toLowerCase().startsWith(raw.toLowerCase()))
    || list.find((t) => String(t.title || '').toLowerCase() === raw.toLowerCase());
  if (found) return found;
  if (/^\d+$/.test(raw)) {
    const index = parseInt(raw, 10);
    if (index >= 1 && index <= list.length) return list[index - 1];
  }
  return null;
}

function readTerminalOutput(args, ctx) {
  const raw = String(args.sessionId || args.id || args.terminal_id || args.session_id || '').trim();
  const session = findTerminalSession(args, ctx);
  if (!session) {
    if (!raw) {
      const opened = ctx.terminals.open(resolveInside(workspacePath(ctx), '.', allowOutside(ctx)));
      return ok(`Терминал создан: ${opened.id}\n`);
    }
    throw new Error('Терминал не найден. Список: terminal_list.');
  }
  let output = stripAnsi(ctx.terminals.read(session.id));
  const linesRequested = args.lines != null ? intArg(args, 'lines', 500) : intArg(args, 'count', 0);
  const offset = intArg(args, 'offset', 0);
  if (offset > 0 || linesRequested > 0) {
    const arr = output.split('\n');
    const end = Math.max(0, arr.length - Math.max(0, offset));
    const start = Math.max(0, end - (linesRequested > 0 ? linesRequested : arr.length));
    output = arr.slice(start, end).join('\n');
  }
  return ok(truncate(output, 28000));
}

define({
  name: 'terminal_send',
  plugin: 'terminal',
  mutating: true,
  description: 'Send text/command to an interactive terminal.',
  schema: schema('terminal_send', 'Send text to a terminal session.', {
    id: { type: 'string', description: 'Session id.' },
    sessionId: { type: 'string', description: 'Terminal session id.' },
    text: { type: 'string', description: 'Text to send.' },
    newline: { type: 'boolean', description: 'Append a newline (default true).' },
    submit: { type: 'boolean', description: 'Submit Enter after text (default true).' },
    run_in_background: { type: 'boolean' }
  }, ['text']),
  handler(args, ctx) {
    const text = requireString(args, 'text', 'Не указан text.');
    const session = findTerminalSession(args, ctx);
    if (!session) throw new Error('Нет открытых терминалов. Вызовите terminal_open.');
    const submit = args.submit != null ? boolArg(args, 'submit', true) : boolArg(args, 'newline', true);
    ctx.terminals.write(session.id, text, submit);
    return ok(`Отправлено в терминал ${session.id}.`);
  }
});

define({
  name: 'terminal_signal',
  plugin: 'terminal',
  mutating: true,
  description: 'Send a signal to an interactive terminal (INT, TERM, KILL).',
  schema: schema('terminal_signal', 'Send a signal to a terminal.', {
    id: { type: 'string', description: 'Session id.' },
    sessionId: { type: 'string', description: 'Terminal session id.' },
    signal: { type: 'string', description: 'SIGINT, SIGTERM, SIGKILL, SIGTSTP or SIGHUP.' }
  }, ['signal']),
  handler(args, ctx) {
    const session = findTerminalSession(args, ctx);
    if (!session) throw new Error('Нет открытых терминалов.');
    return ok(ctx.terminals.signal(session.id, args.signal));
  }
});

define({
  name: 'terminal_close',
  plugin: 'terminal',
  mutating: true,
  description: 'Close an interactive terminal.',
  schema: schema('terminal_close', 'Close a terminal session.', {
    id: { type: 'string', description: 'Session id.' },
    sessionId: { type: 'string', description: 'Terminal session id.' }
  }, []),
  handler(args, ctx) {
    const session = findTerminalSession(args, ctx);
    if (!session) throw new Error('Терминал не найден.');
    ctx.terminals.close(session.id);
    return ok('Терминал закрыт: ' + session.id);
  }
});

define({
  name: 'user_terminal_list',
  plugin: 'terminal',
  description: 'List user terminal tabs.',
  schema: schema('user_terminal_list', 'List terminal tabs.', {}, []),
  handler(args, ctx) {
    const list = ctx.terminals.list();
    return ok(list.length ? list.map((t) => `- ${t.id} · ${t.title} · ${t.running ? 'работает' : 'остановлен'}`).join('\n') : 'Терминалов нет.');
  }
});

// MARK: - Web and browser

async function readLimitedText(response, maxBytes = 8 * 1024 * 1024) {
  if (!response.body) return '';
  const reader = response.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      total += value.byteLength;
      if (total > maxBytes) {
        try { await reader.cancel(); } catch {}
        throw new Error(`Ответ больше ${Math.round(maxBytes / 1024 / 1024)} МБ.`);
      }
      chunks.push(Buffer.from(value));
    }
  } finally {
    try { reader.releaseLock(); } catch {}
  }
  return Buffer.concat(chunks).toString('utf8');
}

async function fetchText(url, timeoutMs = 20000) {
  let target;
  try { target = new URL(String(url || '').trim()); } catch { throw new Error('Некорректный URL: ' + url); }
  if (target.protocol !== 'http:' && target.protocol !== 'https:') throw new Error('Поддерживаются только http(s)-ссылки.');
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetch(target.href, {
      signal: controller.signal,
      redirect: 'follow',
      headers: { 'User-Agent': `MelonHarness/${APP_VERSION} (Linux; +https://melon.su)`, Accept: 'text/html,application/xhtml+xml,application/json,text/plain,*/*' }
    });
    const text = await readLimitedText(response);
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return { url: response.url || target.href, contentType: (response.headers.get('content-type') || '').toLowerCase(), text };
  } catch (error) {
    if (error && error.name === 'AbortError') throw new Error('Сайт не ответил за ' + Math.round(timeoutMs / 1000) + ' с.');
    throw error;
  } finally {
    clearTimeout(timer);
  }
}

function decodeHtmlEntities(text) {
  return String(text || '')
    .replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'")
    .replace(/&#x([0-9a-f]+);/gi, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
    .replace(/&#(\d+);/g, (_, dec) => String.fromCodePoint(parseInt(dec, 10)));
}

function parseDuckDuckGo(html) {
  const results = [];
  const linkRe = /<a[^>]+class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/gi;
  const snippetRe = /<a[^>]+class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)<\/a>/gi;
  const snippets = [];
  let sm;
  while ((sm = snippetRe.exec(html))) snippets.push(cleanOneLine(decodeHtmlEntities(sm[1].replace(/<[^>]+>/g, ' '))));
  let match;
  let index = 0;
  while ((match = linkRe.exec(html)) && results.length < 10) {
    let href = decodeHtmlEntities(match[1]);
    const uddg = href.match(/[?&]uddg=([^&]+)/);
    if (uddg) { try { href = decodeURIComponent(uddg[1]); } catch {} }
    const title = cleanOneLine(decodeHtmlEntities(match[2].replace(/<[^>]+>/g, ' ')));
    results.push({ title, url: href, snippet: snippets[index] || '' });
    index++;
  }
  if (!results.length) {
    const liteRe = /<a[^>]+class="result-link"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/gi;
    let lm;
    let li = 0;
    while ((lm = liteRe.exec(html)) && results.length < 10) {
      let href = decodeHtmlEntities(lm[1]);
      const uddg = href.match(/[?&]uddg=([^&]+)/);
      if (uddg) { try { href = decodeURIComponent(uddg[1]); } catch {} }
      results.push({ title: cleanOneLine(decodeHtmlEntities(lm[2].replace(/<[^>]+>/g, ' '))), url: href, snippet: '' });
      li++;
    }
  }
  return results;
}

define({
  name: 'web_fetch',
  aliases: ['fetch_url'],
  plugin: 'web',
  description: 'Fetch an HTTP(S) URL and return its content as plain text (JavaScript is not executed).',
  schema: schema('web_fetch', 'Fetch an HTTP(S) URL as text.', {
    url: { type: 'string', description: 'URL to fetch.' }
  }, ['url']),
  async handler(args, ctx) {
    let raw = requireString(args, 'url', 'Не указан url.');
    if (/^[a-z][a-z0-9+.-]*:\/\//i.test(raw)) {
      if (!/^https?:\/\//i.test(raw)) throw new Error('Поддерживаются только http(s)-ссылки.');
    } else if (/^(localhost|127\.0\.0\.1|\[::1\])(?::\d+)?(?:\/|$)/i.test(raw)) {
      raw = 'http://' + raw;
    } else {
      raw = 'https://' + raw;
    }
    const result = await fetchText(raw);
    const text = result.contentType.includes('html') ? htmlToText(result.text) : result.text;
    return ok(truncate(text || '(пусто)', 28000));
  }
});

define({
  name: 'web_search',
  plugin: 'web',
  description: 'Search the web via DuckDuckGo HTML and return titles, URLs and snippets.',
  schema: schema('web_search', 'Search the web via DuckDuckGo.', {
    queries: { type: 'array', items: { type: 'string' }, description: '1–10 search queries.' }
  }, ['queries']),
  async handler(args, ctx) {
    let queries = Array.isArray(args.queries) ? args.queries : (args.query ? [args.query] : []);
    queries = queries.map(String).map((q) => q.trim()).filter(Boolean).slice(0, 10);
    if (!queries.length) throw new Error('Не указан queries (1–10 запросов).');
    const blocks = [];
    for (const query of queries) {
      let html = '';
      try {
        const res = await fetchText('https://html.duckduckgo.com/html/?q=' + encodeURIComponent(query), 20000);
        html = res.text;
      } catch {
        try {
          const res = await fetchText('https://lite.duckduckgo.com/lite/?q=' + encodeURIComponent(query), 20000);
          html = res.text;
        } catch (error) {
          blocks.push(`Запрос «${query}»: ошибка поиска — ${formatError(error)}`);
          continue;
        }
      }
      const results = parseDuckDuckGo(html);
      if (!results.length) { blocks.push(`Запрос «${query}»: результатов нет.`); continue; }
      blocks.push(`Запрос «${query}»:\n` + results.map((r, i) => `${i + 1}. ${r.title}\n   ${r.url}${r.snippet ? '\n   ' + r.snippet : ''}`).join('\n'));
    }
    return ok(truncate(blocks.join('\n\n'), 28000));
  }
});

define({
  name: 'show_in_browser',
  hidden: true,
  plugin: 'browser',
  mutating: true,
  description: 'Open a URL in the built-in Browser panel.',
  schema: schema('show_in_browser', 'Open a URL in the built-in browser panel.', {
    url: { type: 'string', description: 'URL to show.' }
  }, ['url']),
  handler(args, ctx) {
    const url = requireString(args, 'url', 'Не указан url.');
    if (ctx.showInBrowser) ctx.showInBrowser(url);
    return ok('Открыто в панели «Браузер»: ' + url);
  }
});

const browserToolDefs = [
  { name: 'stagehand_navigate', legacy: 'browser_open', mutating: true, description: 'Open a URL in the automation browser and wait for load.', props: { url: { type: 'string' }, timeout_ms: { type: 'number' } }, required: ['url'], run: 'stagehand_navigate' },
  { name: 'stagehand_observe', legacy: 'browser_snapshot', mutating: false, description: 'Snapshot the current browser page with interactive element refs and text.', props: {}, required: [], run: 'stagehand_observe' },
  { name: 'stagehand_screenshot', legacy: 'browser_screenshot', mutating: false, description: 'Capture a PNG screenshot of the browser page.', props: { path: { type: 'string' } }, required: [], run: 'stagehand_screenshot' },
  { name: 'stagehand_act', legacy: null, mutating: true, description: 'Perform a simple browser action from a natural-language instruction or click/type arguments.', props: { instruction: { type: 'string' }, selector: { type: 'string' }, ref: { type: 'string' }, text: { type: 'string' }, submit: { type: 'boolean' }, x: { type: 'number' }, y: { type: 'number' } }, required: ['instruction'], run: 'stagehand_act' },
  { name: 'stagehand_extract', legacy: null, mutating: false, description: 'Extract visible text from the browser page.', props: {}, required: [], run: 'stagehand_extract' },
  { name: 'stagehand_tabs', legacy: null, mutating: false, description: 'Report the current browser tab.', props: {}, required: [], run: 'stagehand_tabs' }
];

async function runBrowserAction(name, args, ctx) {
  if (!ctx.browser) throw new Error('Браузер недоступен: приложение запущено без BrowserAutomation.');
  let toolArgs = args || {};
  if ((name === 'browser_screenshot' || name === 'stagehand_screenshot') && toolArgs.path) {
    if ((ctx.accessMode || (ctx.state && ctx.state.config && ctx.state.config.accessMode) || 'workspaceWrite') === 'readOnly') {
      throw new Error('Режим «Только чтение» не разрешает сохранять скриншот в файл.');
    }
    toolArgs = { ...toolArgs, path: resolve(ctx, String(toolArgs.path)) };
  }
  const result = await ctx.browser.run(name, toolArgs, ctx);
  if (!result) throw new Error('Неизвестный браузерный инструмент: ' + name);
  return result;
}

for (const item of browserToolDefs) {
  define({
    name: item.name,
    plugin: 'browser',
    mutating: item.mutating,
    description: item.description,
    schema: schema(item.name, item.description, item.props, item.required),
    async handler(args, ctx) {
      return await runBrowserAction(item.run, args, ctx);
    }
  });
  if (item.legacy) {
    define({
      name: item.legacy,
      hidden: true,
      plugin: 'browser',
      mutating: item.mutating,
      description: item.description,
      schema: schema(item.legacy, item.description, item.props, item.required),
      async handler(args, ctx) {
        return await runBrowserAction(item.legacy, args, ctx);
      }
    });
  }
}

for (const legacy of ['browser_click', 'browser_type', 'browser_press', 'browser_scroll', 'browser_wait']) {
  const props = legacy === 'browser_click' ? { ref: { type: 'string' }, selector: { type: 'string' }, x: { type: 'number' }, y: { type: 'number' } }
    : legacy === 'browser_type' ? { ref: { type: 'string' }, selector: { type: 'string' }, text: { type: 'string' }, submit: { type: 'boolean' } }
      : legacy === 'browser_press' ? { key: { type: 'string' } }
        : legacy === 'browser_scroll' ? { direction: { type: 'string' }, deltaY: { type: 'number' } }
          : { target: { type: 'string' }, selector: { type: 'string' }, timeout_ms: { type: 'number' } };
  const required = legacy === 'browser_type' ? ['text'] : (legacy === 'browser_press' ? ['key'] : []);
  define({
    name: legacy,
    hidden: true,
    plugin: 'browser',
    mutating: ['browser_click', 'browser_type', 'browser_press'].includes(legacy),
    description: 'Legacy browser automation alias (' + legacy + ').',
    schema: schema(legacy, 'Legacy browser automation alias.', props, required),
    async handler(args, ctx) {
      return await runBrowserAction(legacy, args, ctx);
    }
  });
}

// MARK: - Interaction, todo, deliverables and skills

define({
  name: 'todo_write',
  plugin: 'todo',
  description: 'Replace the session task list shown above the composer.',
  schema: schema('todo_write', 'Set the session todo list.', {
    todos: {
      type: 'array',
      description: 'Full todo list: content and status (pending, in_progress, completed).',
      items: { type: 'object', properties: { content: { type: 'string' }, status: { type: 'string' } }, required: ['content', 'status'] }
    }
  }, ['todos']),
  handler(args, ctx) {
    const raw = Array.isArray(args.todos) ? args.todos : [];
    const todos = raw.map((item) => ({
      id: item.id || uuid(),
      content: cleanOneLine(item.content || ''),
      status: ['pending', 'in_progress', 'completed'].includes(item.status) ? item.status : 'pending'
    })).filter((t) => t.content);
    if (ctx.thread) {
      ctx.thread.todos = todos;
      if (ctx.save) ctx.save();
      if (ctx.onEvent) ctx.onEvent({ type: 'threads:changed' });
    }
    const active = todos.filter((t) => t.status === 'in_progress').length;
    const done = todos.filter((t) => t.status === 'completed').length;
    return ok(`Список задач обновлён: всего ${todos.length}, выполнено ${done}, в работе ${active}.`);
  }
});

define({
  name: 'present',
  plugin: 'deliverables',
  description: 'Present result files to the user.',
  schema: schema('present', 'Present 1–4 result files to the user.', {
    files: { type: 'array', items: { type: 'string' }, description: 'File paths.' }
  }, ['files']),
  handler(args, ctx) {
    const files = (Array.isArray(args.files) ? args.files : []).slice(0, 4);
    if (!files.length) throw new Error('Не указаны files.');
    const lines = [];
    const shown = [];
    for (const raw of files) {
      const file = resolve(ctx, String(raw));
      if (!fs.existsSync(file)) throw new Error('Файл не найден: ' + raw);
      const rel = displayPath(ctx, file);
      lines.push(rel);
      shown.push(rel);
    }
    if (ctx.thread) {
      ctx.thread.presentedFiles = shown;
      if (ctx.save) ctx.save();
      if (ctx.onEvent) ctx.onEvent({ type: 'threads:changed' });
    }
    return ok('Показаны файлы:\n' + lines.map((f) => '- ' + f).join('\n'));
  }
});

define({
  name: 'ask_user_question',
  plugin: 'interaction',
  description: 'Ask the user a question with optional choices and wait for the answer.',
  schema: schema('ask_user_question', 'Ask the user one or more questions.', {
    questions: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          header: { type: 'string' },
          question: { type: 'string' },
          options: { type: 'array', items: { type: 'object', properties: { label: { type: 'string' }, description: { type: 'string' } } } },
          multi_select: { type: 'boolean' }
        },
        required: ['question']
      }
    }
  }, ['questions']),
  async handler(args, ctx) {
    const questions = Array.isArray(args.questions) ? args.questions : [];
    if (!questions.length) throw new Error('Не указаны questions.');
    if (!ctx.askUserQuestion) throw new Error('Вопрос пользователю доступен только в интерактивном приложении.');
    const result = await ctx.askUserQuestion(questions);
    const skipped = !!(result && result.skipped);
    const answers = result && result.answers && typeof result.answers === 'object' ? result.answers : (result || {});
    if (skipped) return ok('Пользователь пропустил вопрос (skipped).');
    const lines = [];
    for (const q of questions) {
      const id = q.id || q.question;
      const answer = answers[id] != null ? answers[id] : '—';
      lines.push(`${q.question}\nОтвет: ${Array.isArray(answer) ? answer.join(', ') : answer}`);
    }
    return ok(lines.join('\n\n'));
  }
});

define({
  name: 'exit_plan_mode',
  plugin: 'interaction',
  mutating: true,
  description: 'Ask the user to approve the current plan and exit Plan Mode.',
  schema: schema('exit_plan_mode', 'Ask the user to approve the plan.', {
    plan: { type: 'string', description: 'Complete plan as markdown.' }
  }, ['plan']),
  async handler(args, ctx) {
    const plan = String(args.plan || (ctx.thread && ctx.thread.planText) || '').trim();
    if (!plan) throw new Error('Не указан plan (markdown-план).');
    if (!ctx.askUserQuestion) throw new Error('Подтверждение плана доступно только в интерактивном приложении.');
    if (!ctx.state.config.planMode || (ctx.thread && ctx.thread.planApproved)) {
      return ok('Plan Mode не активен — план принят к сведению: ' + truncate(cleanOneLine(plan), 200));
    }
    const result = await ctx.askUserQuestion([{
      id: 'plan_approval',
      header: 'Plan Mode',
      question: `Утвердить план?\n\n${truncate(plan, 3500)}`,
      options: [{ label: 'Утвердить план', description: 'Начать выполнение с инструментами записи.' }, { label: 'Продолжить планирование', description: 'Оставить Plan Mode и вернуться к плану.' }],
      multi_select: false
    }]);
    if (result && result.skipped) {
      return ok('Пользователь отложил утверждение плана — продолжай планирование без вызовов записи.');
    }
    const answers = result && result.answers ? result.answers : (result || {});
    const decision = String(answers.plan_approval || Object.values(answers)[0] || '').toLowerCase();
    const approved = decision.includes('утверд') || decision.includes('approve') || decision.includes('начать');
    if (ctx.thread) {
      ctx.thread.planApproved = approved;
      ctx.thread.updatedAt = new Date().toISOString();
      if (ctx.save) ctx.save();
      if (ctx.onEvent) ctx.onEvent({ type: 'threads:changed' });
    }
    return approved ? ok('План утверждён пользователем. Plan Mode завершён — инструменты записи доступны с следующего шага.') : ok('Пользователь оставил план на доработку. При необходимости обнови план и вызови exit_plan_mode снова.');
  }
});

function skillRoots(ctx) {
  const roots = [];
  if (ctx.workspaceRoot) roots.push(path.join(ctx.workspaceRoot, 'skills'), path.join(ctx.workspaceRoot, '.agents', 'skills'), path.join(ctx.workspaceRoot, '.claude', 'skills'), path.join(ctx.workspaceRoot, '.codex', 'skills'));
  const store = ctx.store;
  if (store && store.skillsDir) roots.push(store.skillsDir);
  roots.push(path.join(os.homedir(), '.claude', 'skills'), path.join(os.homedir(), '.agents', 'skills'), path.join(os.homedir(), '.codex', 'skills'));
  return roots;
}

define({
  name: 'skill',
  plugin: 'skills',
  description: 'Load a skill instruction file (SKILL.md) by name.',
  schema: schema('skill', 'Load a skill by name.', {
    name: { type: 'string', description: 'Skill folder name.' },
    file: { type: 'string', description: 'Optional file inside the skill folder.' }
  }, ['name']),
  handler(args, ctx) {
    const name = requireString(args, 'name', 'Не указан name навыка.');
    const fileArg = args.file ? String(args.file).replace(/^\/+/, '') : 'SKILL.md';
    for (const root of skillRoots(ctx)) {
      const folder = path.join(root, name);
      if (!fs.existsSync(folder)) continue;
      const target = path.resolve(folder, fileArg);
      const rel = path.relative(folder, target);
      if (rel.startsWith('..') || path.isAbsolute(rel)) throw new Error('Файл навыка вне папки навыка.');
      if (!fs.existsSync(target)) throw new Error(`Файл не найден в навыке «${name}»: ${fileArg}`);
      return ok(truncate(fs.readFileSync(target, 'utf8'), 28000));
    }
    throw new Error(`Навык «${name}» не найден. Каталоги: ${skillRoots(ctx).join(', ')}`);
  }
});

// MARK: - MCP

function mcpTimeout(args) {
  return Number(args.timeout_ms || args.timeoutMs || 20000);
}

function mcpArgObject(args) {
  if (args.arguments != null) {
    if (typeof args.arguments === 'string') {
      try { return JSON.parse(args.arguments); } catch { throw new Error('arguments должен быть JSON-объектом.'); }
    }
    if (typeof args.arguments === 'object') return args.arguments;
  }
  if (args.arguments_json) {
    try { return JSON.parse(String(args.arguments_json)); } catch { throw new Error('arguments_json должен быть JSON-объектом.'); }
  }
  return {};
}

define({
  name: 'mcp_list',
  hidden: true,
  plugin: 'mcp',
  description: 'List MCP servers or tools of an MCP server.',
  schema: schema('mcp_list', 'List MCP servers and their tools.', {
    server: { type: 'string', description: 'Optional server id.' },
    timeout_ms: { type: 'number' }
  }, []),
  async handler(args, ctx) {
    const servers = ctx.mcp.servers();
    if (args.server) {
      const server = ctx.mcp.serverFor(args.server);
      const tools = await ctx.mcp.perform(server, { type: 'tools' }, mcpTimeout(args), workspacePath(ctx));
      let content = tools.content;
      try {
        const prompts = await ctx.mcp.perform(server, { type: 'prompts' }, mcpTimeout(args), workspacePath(ctx));
        if (prompts.content && !prompts.content.includes('промптов нет')) content += '\n\n' + prompts.content;
      } catch {}
      return { ...tools, content };
    }
    if (!servers.length) return ok('MCP-серверы не настроены. Добавьте их в «Настройки → MCP».');
    const blocks = [];
    for (const server of servers) {
      if (!server.enabled) { blocks.push(`MCP «${server.id}» выключен.`); continue; }
      try {
        const result = await ctx.mcp.perform(server, { type: 'tools' }, mcpTimeout(args), workspacePath(ctx));
        let block = result.content;
        try {
          const prompts = await ctx.mcp.perform(server, { type: 'prompts' }, mcpTimeout(args), workspacePath(ctx));
          if (prompts.content && !prompts.content.includes('промптов нет')) block += '\n' + prompts.content;
        } catch {}
        blocks.push(`- ${server.id}${server.bundleID ? ' · бандл ' + server.bundleID : ''}\n${block}`);
      } catch (error) {
        blocks.push(`MCP «${server.id}»: ошибка — ${formatError(error)}`);
      }
    }
    return ok(truncate(blocks.join('\n\n'), 28000));
  }
});

define({
  name: 'mcp_call',
  hidden: true,
  plugin: 'mcp',
  mutating: true,
  description: 'Call a tool of an MCP server.',
  schema: schema('mcp_call', 'Call a tool on an MCP server.', {
    server: { type: 'string' },
    tool: { type: 'string' },
    arguments: { type: 'object' },
    timeout_ms: { type: 'number' }
  }, ['server', 'tool']),
  async handler(args, ctx) {
    const server = ctx.mcp.serverFor(requireString(args, 'server', 'Не указан server.'));
    const tool = requireString(args, 'tool', 'Не указан tool.');
    return await ctx.mcp.perform(server, { type: 'call', tool, arguments: mcpArgObject(args) }, mcpTimeout(args), workspacePath(ctx));
  }
});

define({
  name: 'list_mcp_resources',
  aliases: ['mcp_resources'],
  plugin: 'mcp',
  description: 'List resources of an MCP server.',
  schema: schema('list_mcp_resources', 'List MCP resources.', {
    server: { type: 'string' }
  }, ['server']),
  async handler(args, ctx) {
    const server = ctx.mcp.serverFor(requireString(args, 'server', 'Не указан server.'));
    return await ctx.mcp.perform(server, { type: 'resources' }, mcpTimeout(args), workspacePath(ctx));
  }
});

define({
  name: 'list_mcp_resource_templates',
  plugin: 'mcp',
  description: 'List resource templates of an MCP server.',
  schema: schema('list_mcp_resource_templates', 'List MCP resource templates.', {
    server: { type: 'string' }
  }, ['server']),
  async handler(args, ctx) {
    const server = ctx.mcp.serverFor(requireString(args, 'server', 'Не указан server.'));
    return await ctx.mcp.perform(server, { type: 'resourceTemplates' }, mcpTimeout(args), workspacePath(ctx));
  }
});

define({
  name: 'read_mcp_resource',
  aliases: ['mcp_read_resource'],
  plugin: 'mcp',
  description: 'Read a resource from an MCP server.',
  schema: schema('read_mcp_resource', 'Read an MCP resource.', {
    server: { type: 'string' },
    uri: { type: 'string' }
  }, ['server', 'uri']),
  async handler(args, ctx) {
    const server = ctx.mcp.serverFor(requireString(args, 'server', 'Не указан server.'));
    const uri = requireString(args, 'uri', 'Не указан uri.');
    return await ctx.mcp.perform(server, { type: 'readResource', uri }, mcpTimeout(args), workspacePath(ctx));
  }
});

// MARK: - Plugins, agents and sessions

define({
  name: 'plugin_manager',
  plugin: 'pluginManager',
  description: 'List plugins, enable/disable a plugin, list MCP bundles or inspect runtime.',
  schema: schema('plugin_manager', 'Manage plugins, bundles, marketplace and inspect runtime.', {
    action: { type: 'string', description: 'list_plugins, set_plugin, list_bundles, set_bundle, install_bundle, remove_bundle, list_marketplace, list_version_exemptions, set_version_exemption, inspect' },
    target: { type: 'string' },
    enabled: { type: 'boolean' },
    url: { type: 'string' },
    source: { type: 'string' },
    path: { type: 'string' },
    git: { type: 'string' },
    sha256: { type: 'string' },
    version: { type: 'string' },
    exempt: { type: 'boolean' }
  }, ['action']),
  async handler(args, ctx) {
    const action = String(args.action || '').trim().toLowerCase();
    const state = ctx.state;
    const config = state.config;
    const { BundleService } = require('./bundles');
    const bundles = new BundleService(ctx.store);
    const readOnly = (ctx.accessMode || config.accessMode || 'workspaceWrite') === 'readOnly';
    if (action === 'list_plugins') {
      const plugins = ctx.core ? ctx.core.plugins() : PLUGIN_DEFINITIONS;
      const lines = ['Плагины Melon Harness:'];
      for (const plugin of plugins) {
        const tools = plugin.tools || [];
        const enabled = plugin.required || !config.disabledPlugins.includes(plugin.id);
        lines.push(`- ${plugin.id} · «${plugin.title}» · ${enabled ? 'включён' : 'выключен'} · инструментов: ${tools.length}${tools.length ? ' (' + tools.join(', ') + ')' : ''}`);
      }
      return ok(lines.join('\n'));
    }
    if (action === 'set_plugin') {
      if (ctx.planModePending) throw new Error('Plan Mode: план ещё не утверждён — нельзя менять плагины.');
      if (readOnly) throw new Error('Режим «Только чтение» не разрешает менять плагины.');
      const target = String(args.target || '').trim();
      const plugins = ctx.core ? ctx.core.plugins() : PLUGIN_DEFINITIONS;
      const plugin = plugins.find((p) => p.id === target || p.title.toLowerCase() === target.toLowerCase());
      if (!plugin) throw new Error('Плагин не найден: ' + target);
      if (plugin.required) return ok(`Плагин «${plugin.title}» базовый и не отключается.`);
      const enabled = boolArg(args, 'enabled', !config.disabledPlugins.includes(plugin.id));
      config.disabledPlugins = config.disabledPlugins.filter((id) => id !== plugin.id);
      if (!enabled) config.disabledPlugins.push(plugin.id);
      if (ctx.save) ctx.save();
      if (ctx.onEvent) ctx.onEvent({ type: 'state:changed' });
      return ok(`Плагин «${plugin.title}» ${enabled ? 'включён' : 'выключен'}.`);
    }
    if (action === 'list_bundles') {
      const installed = bundles.list();
      const lines = [`Установленные бандлы: ${installed.length}`];
      for (const item of installed) {
        if (!item.valid) { lines.push(`- ${item.id} · повреждён bundle.json: ${item.error}`); continue; }
        lines.push(`- ${item.id} · «${item.title}» · v${item.version}${item.builtin ? ' · встроенный' : ''} · MCP-серверов: ${(item.mcpServers || []).length}`);
      }
      return ok(lines.join('\n'));
    }
    if (action === 'set_bundle') {
      if (ctx.planModePending) throw new Error('Plan Mode: план ещё не утверждён — нельзя менять бандлы.');
      if (readOnly) throw new Error('Режим «Только чтение» не разрешает менять бандлы.');
      const id = String(args.target || args.id || '').trim();
      if (!id) throw new Error('Не указан target бандла.');
      if (!bundles.list().some((b) => b.id === id)) throw new Error(`Бандл «${id}» не найден.`);
      const disabled = new Set(config.disabledBundles || []);
      const enabled = boolArg(args, 'enabled', !disabled.has(id));
      if (enabled) disabled.delete(id); else disabled.add(id);
      config.disabledBundles = [...disabled];
      if (ctx.save) ctx.save();
      if (ctx.onEvent) ctx.onEvent({ type: 'state:changed' });
      return ok(`Бандл «${id}» ${enabled ? 'включён' : 'выключен'}.`);
    }
    if (action === 'install_bundle') {
      if (ctx.planModePending) throw new Error('Plan Mode: план ещё не утверждён — нельзя устанавливать бандлы.');
      if (readOnly) throw new Error('Режим «Только чтение» не разрешает устанавливать бандлы.');
      const message = await bundles.install(args);
      if (ctx.onEvent) ctx.onEvent({ type: 'state:changed' });
      return ok(message);
    }
    if (action === 'remove_bundle') {
      if (ctx.planModePending) throw new Error('Plan Mode: план ещё не утверждён — нельзя удалять бандлы.');
      if (readOnly) throw new Error('Режим «Только чтение» не разрешает удалять бандлы.');
      const id = String(args.target || args.id || '').trim();
      const message = bundles.remove(id);
      if (ctx.onEvent) ctx.onEvent({ type: 'state:changed' });
      return ok(message);
    }
    if (action === 'list_marketplace') {
      const url = String(args.url || args.target || (config.pluginMarketIndexes || [])[0] || '').trim();
      if (!url) throw new Error('Не задан URL маркетплейса.');
      const entries = await bundles.marketplace(url);
      if (!entries.length) return ok('В маркетплейсе нет бандлов.');
      const query = String(args.query || '').toLowerCase();
      const filtered = entries.filter((item) => !query || JSON.stringify(item).toLowerCase().includes(query));
      const lines = filtered.slice(0, 60).map((item) => `- ${item.id || item.name || '?'} · «${item.title || item.name || ''}» · v${item.version || '?'}${item.downloadURL || item.url ? ' · ' + (item.downloadURL || item.url) : ''}${item.sha256 ? ' · sha256 ' + item.sha256 : ''}`);
      return ok(`Маркетплейс · ${url} · записей: ${filtered.length}\n` + lines.join('\n'));
    }
    if (action === 'list_version_exemptions') {
      const versions = bundles.exemptions();
      return ok(versions.length ? 'Исключения версий бандлов:\n' + versions.map((v) => '- ' + v).join('\n') : 'Исключений версий бандлов нет.');
    }
    if (action === 'set_version_exemption') {
      if (ctx.planModePending) throw new Error('Plan Mode: план ещё не утверждён — нельзя менять исключения версий.');
      if (readOnly) throw new Error('Режим «Только чтение» не разрешает менять исключения версий.');
      const version = String(args.version || args.target || '').trim();
      const versions = bundles.setExemption(version, boolArg(args, 'exempt', true));
      return ok(`Исключения версий: ${versions.length ? versions.join(', ') : 'нет'}.`);
    }
    if (action === 'inspect') {
      const servers = ctx.mcp ? ctx.mcp.servers() : [];
      const lsp = ctx.lsp ? ctx.lsp.servers() : [];
      const plugins = ctx.core ? ctx.core.plugins() : PLUGIN_DEFINITIONS;
      return ok([
        'Инспекция Melon Harness (Linux)',
        `- версия: ${APP_VERSION}`,
        `- плагинов: ${plugins.length} · включено: ${plugins.filter((p) => p.required || !config.disabledPlugins.includes(p.id)).length}`,
        `- канонических инструментов: ${CANONICAL_TOOL_NAMES.length} · legacy-алиасов: ${LEGACY_TOOL_NAMES.length}`,
        `- MCP-серверов: ${servers.length} · LSP-серверов: ${lsp.length} · бандлов: ${bundles.list().length - 1}`,
        `- чатов: ${state.threads.length} · проектов: ${state.projects.length}`,
        `- фоновых задач: ${ctx.jobs ? ctx.jobs.list().length : 0} · терминалов: ${ctx.terminals ? ctx.terminals.list().length : 0}`,
        `- расписаний: ${ctx.store.readSchedules().length} · team tasks: ${ctx.store.readTeam().length}`,
        `- язык: ${config.language || 'ru'} · API-ключ: ${config.apiKey ? 'задан' : 'не задан'}`
      ].join('\n'));
    }
    throw new Error('Неизвестное действие plugin_manager: ' + action);
  }
});

define({
  name: 'subagent',
  plugin: 'subagents',
  description: 'Delegate a self-contained task to a subagent and return its result.',
  schema: schema('subagent', 'Delegate a task to a child agent.', {
    description: { type: 'string' },
    prompt: { type: 'string' },
    name: { type: 'string' },
    model: { type: 'string' },
    tasks: { type: 'array', items: { type: 'object', properties: { description: { type: 'string' }, prompt: { type: 'string' }, name: { type: 'string' }, model: { type: 'string' } } } }
  }, []),
  async handler(args, ctx) {
    if (!ctx.runSubagent) throw new Error('Субагенты доступны только внутри интерактивного приложения.');
    const tasks = Array.isArray(args.tasks) ? args.tasks.slice(0, 32) : [];
    if (tasks.length) {
      if (tasks.some((task) => !task || !String(task.prompt || '').trim())) {
        return { content: 'У каждой задачи в tasks должен быть непустой prompt.', isError: true };
      }
      const results = [];
      let waves = 0;
      for (let start = 0; start < tasks.length; start += 4) {
        waves++;
        const wave = tasks.slice(start, start + 4);
        const waveResults = await Promise.all(wave.map((task) => ctx.runSubagent({
          description: String(task.description || String(task.prompt).slice(0, 60)),
          prompt: String(task.prompt),
          name: task.name,
          model: task.model
        })));
        results.push(...waveResults);
      }
      const failed = results.filter((r) => r.isError).length;
      const lines = [`Параллельные субагенты: ${tasks.length} · волн: ${waves}`];
      results.forEach((result, index) => {
        const task = tasks[index];
        lines.push(`## ${index + 1}. ${String(task.description || 'Задача ' + (index + 1))}${result.isError ? ' (ошибка)' : ''}\n${result.content || ''}`);
      });
      return { content: truncate(lines.join('\n\n'), 28000), isError: failed === results.length };
    }
    const prompt = requireString(args, 'prompt', 'Не указан prompt.');
    const description = String(args.description || prompt.slice(0, 60));
    return await ctx.runSubagent({ description, prompt, name: args.name, model: args.model });
  }
});

define({
  name: 'subagent_fork',
  plugin: 'subagents',
  description: 'Delegate a task to a child agent with a fresh child session.',
  schema: schema('subagent_fork', 'Delegate a task to a child agent; the fork gets a fresh child session and returns its result.', {
    description: { type: 'string' },
    prompt: { type: 'string' },
    name: { type: 'string' },
    model: { type: 'string' }
  }, ['description', 'prompt']),
  async handler(args, ctx) {
    const prompt = requireString(args, 'prompt', 'Не указан prompt.');
    if (!ctx.runSubagent) throw new Error('Субагенты доступны только внутри интерактивного приложения.');
    return await ctx.runSubagent({ description: String(args.description || prompt.slice(0, 60)), prompt, name: args.name, model: args.model, fork: true });
  }
});

define({
  name: 'subagent_oar',
  plugin: 'subagents',
  description: 'Delegate a self-contained task to a configured external agent runtime.',
  schema: schema('subagent_oar', 'Delegate a task to an external agent runtime (codex/claude).', {
    runtime: { type: 'string', enum: ['codex', 'claude'] },
    description: { type: 'string' },
    name: { type: 'string' },
    prompt: { type: 'string' }
  }, ['runtime', 'description', 'prompt']),
  async handler(args, ctx) {
    const runtime = String(args.runtime || 'codex').toLowerCase();
    if (!['codex', 'claude'].includes(runtime)) throw new Error('subagent_oar: runtime должен быть codex или claude.');
    const prompt = requireString(args, 'prompt', 'Не указан prompt.');
    if (!ctx.runSubagent) throw new Error('Субагенты доступны только внутри интерактивного приложения.');
    return await ctx.runSubagent({
      description: String(args.description || 'Внешний агент ' + runtime),
      prompt: `[runtime: ${runtime}]\n${prompt}`,
      name: args.name,
      runtime
    });
  }
});

define({
  name: 'interrupt_agent',
  plugin: 'subagents',
  mutating: true,
  description: 'Ask a subagent to stop its current work.',
  schema: schema('interrupt_agent', 'Ask a subagent to stop.', { agent: { type: 'string' } }, ['agent']),
  handler(args, ctx) {
    const agent = requireString(args, 'agent', 'Не указан agent.');
    if (!ctx.interruptSubagent) throw new Error('Управление субагентами доступно только в приложении.');
    return ok(ctx.interruptSubagent(agent));
  }
});

define({
  name: 'send_message',
  plugin: 'subagents',
  mutating: true,
  description: 'Send a message to an agent (running or idle).',
  schema: schema('send_message', 'Send a message to an agent.', {
    agent: { type: 'string' }, message: { type: 'string' }
  }, ['agent', 'message']),
  async handler(args, ctx) {
    const agent = requireString(args, 'agent', 'Не указан agent.');
    const message = requireString(args, 'message', 'Не указан message.');
    if (!ctx.sendSubagentMessage) throw new Error('Управление субагентами доступно только в приложении.');
    return ok(await ctx.sendSubagentMessage(agent, message));
  }
});

define({
  name: 'wait_agent',
  plugin: 'subagents',
  description: 'Wait for subagent completion or input.',
  schema: schema('wait_agent', 'Wait for subagents of the current chat.', {
    timeout_ms: { type: 'integer' }
  }, []),
  async handler(args, ctx) {
    if (!ctx.waitSubagents) throw new Error('Ожидание субагентов доступно только в приложении.');
    const timeout = Math.min(300000, Math.max(100, intArg(args, 'timeout_ms', 30000)));
    return ok(await ctx.waitSubagents(timeout));
  }
});

define({
  name: 'ralph',
  plugin: 'subagents',
  mutating: true,
  description: 'Run a foreground fresh-agent Ralph loop toward one immutable objective.',
  schema: schema('ralph', 'Run a fresh-agent loop.', {
    objective: { type: 'string' }, maxRounds: { type: 'number' }
  }, ['objective']),
  async handler(args, ctx) {
    const objective = requireString(args, 'objective', 'Не указан objective.');
    const maxRounds = Math.min(8, Math.max(1, intArg(args, 'maxRounds', 3)));
    if (!ctx.runSubagent) throw new Error('Субагенты доступны только внутри интерактивного приложения.');
    const blocks = [];
    for (let round = 1; round <= maxRounds; round++) {
      const result = await ctx.runSubagent({
        description: `Ralph ${round}/${maxRounds}`,
        prompt: `Раунд ${round} из ${maxRounds}. Цель (неизменяемая): ${objective}. Работай самостоятельно, проверь результат и верни краткий отчёт.`
      });
      blocks.push(`Раунд ${round}: ${truncate(result.content || '', 4000)}`);
      if (result.isError) break;
    }
    return ok(`Ralph loop завершён (${maxRounds} раундов максимум):\n\n` + blocks.join('\n\n'));
  }
});

define({
  name: 'workflow',
  plugin: 'subagents',
  mutating: true,
  description: 'Run a JavaScript workflow script that orchestrates subagents.',
  schema: schema('workflow', 'Run a JavaScript workflow script with agent(), pipeline(), parallel(), phase(), log() and args.', {
    script: { type: 'string' },
    meta: { type: 'object', properties: { name: { type: 'string' }, description: { type: 'string' }, whenToUse: { type: 'string' }, phases: { type: 'array', items: { type: 'object' } } }, required: ['name', 'description'] },
    args: { type: 'object' },
    run_in_background: { type: 'boolean' }
  }, ['script', 'meta']),
  async handler(args, ctx) {
    if (!ctx.runSubagent) throw new Error('Субагенты доступны только внутри интерактивного приложения.');
    const script = String(args.script || '');
    const meta = args.meta && typeof args.meta === 'object' ? args.meta : {};
    if (!script.trim()) throw new Error('workflow: пустой script.');
    const runWorkflow = ctx.runWorkflow || null;
    if (runWorkflow) return await ctx.runWorkflow({ script, meta, args: args.args || {} });
    return await runLegacyWorkflow(script, meta, ctx);
  }
});

async function runLegacyWorkflow(script, meta, ctx) {
  const workflowName = String(meta.name || 'workflow');
  const prompts = [];
  const regex = /agent\s*\(\s*["']([^"']{1,4000})["']/g;
  let match;
  while ((match = regex.exec(script))) prompts.push(match[1]);
  if (!prompts.length) return ok(`Workflow «${workflowName}»: в script не найдено простых вызовов agent("…").`);
  const blocks = [];
  for (const [index, prompt] of prompts.slice(0, 16).entries()) {
    const result = await ctx.runSubagent({ description: `${workflowName} · шаг ${index + 1}`, prompt });
    blocks.push(`Шаг ${index + 1}: ${truncate(result.content || '', 3000)}`);
  }
  return ok(`Workflow «${workflowName}» выполнен: шагов ${blocks.length}\n\n` + blocks.join('\n\n'));
}

define({
  name: 'list_subagent_models',
  plugin: 'subagents',
  description: 'Inspect routes available for explicit subagent model selection.',
  schema: schema('list_subagent_models', 'List subagent models.', {
    provider: { type: 'string' }, model: { type: 'string' }
  }, []),
  handler(args, ctx) {
    const config = ctx.state.config;
    const providerFilter = String(args.provider || '').trim().toLowerCase();
    if (args.model && !args.provider) throw new Error('list_subagent_models: model требует provider.');
    const rows = [];
    if (!providerFilter || providerFilter === 'melon' || providerFilter === 'melon api' || providerFilter === 'melonapi') {
      const melon = (config.selectedModel ? [config.selectedModel] : []).concat((ctx.state.runtime && ctx.state.runtime.models) || []);
      for (const model of melon) {
        const id = typeof model === 'string' ? model : model.id;
        if (!id) continue;
        if (args.model && id !== String(args.model)) continue;
        if (!rows.some((r) => r.provider === 'Melon API' && r.model === id)) rows.push({ provider: 'Melon API', id: 'melon', model: id });
      }
    }
    for (const provider of config.providers || []) {
      if (providerFilter && provider.id.toLowerCase() !== providerFilter && (provider.name || '').toLowerCase() !== providerFilter) continue;
      for (const id of provider.models || []) {
        if (args.model && id !== String(args.model)) continue;
        rows.push({ provider: provider.name || provider.id, id: provider.id, model: id });
      }
    }
    if (!rows.length) return ok(providerFilter ? `Провайдер «${args.provider}» не найден или у него нет моделей.` : 'Модели для субагентов не найдены; будет использована модель чата.');
    return ok('Модели для субагентов:\n' + rows.map((r) => `- ${r.provider} (${r.id}): ${r.model}`).join('\n') + (config.subagentModel ? `\nВыбрана: ${config.subagentModel}` : '\nВыбрана: как у чата'));
  }
});

define({
  name: 'list_agents',
  plugin: 'subagents',
  description: 'List the agent tree, subagents and background jobs.',
  schema: schema('list_agents', 'List agents and background jobs.', {}, []),
  handler(args, ctx) {
    const jobs = ctx.jobs ? ctx.jobs.list() : [];
    const agents = ctx.listAgents ? ctx.listAgents() : (ctx.getAgents ? ctx.getAgents() : []);
    const lines = ['Дерево агентов:', '- lead · корневой агент · активен'];
    for (const agent of agents) lines.push(`- ${agent.path || agent.name || agent.id} · ${agent.status || 'inactive'}${agent.description ? ' · ' + agent.description : ''}`);
    lines.push(`Фоновые задачи: ${jobs.length}`);
    for (const job of jobs) lines.push(`- ${job.id}: ${job.status} · ${job.title}`);
    return ok(lines.join('\n'));
  }
});

define({
  name: 'list_session',
  plugin: 'melonAPI',
  description: 'List local chats.',
  schema: schema('list_session', 'List local chats.', {
    archived: { type: 'boolean' }, limit: { type: 'integer' }, query: { type: 'string' }
  }, []),
  handler(args, ctx) {
    const threads = ctx.state.threads || [];
    const includeArchived = boolArg(args, 'archived', false);
    const query = String(args.query || '').trim().toLowerCase();
    const limit = Math.max(1, Math.min(200, intArg(args, 'limit', 60)));
    let filtered = threads.filter((t) => includeArchived ? true : !t.archived);
    if (boolArg(args, 'archived', false) && args.archived === true) filtered = threads.filter((t) => t.archived);
    if (query) filtered = filtered.filter((t) => String(t.title || '').toLowerCase().includes(query) || (t.messages || []).some((m) => String(m.text || '').toLowerCase().includes(query)));
    if (!filtered.length) return ok('Чатов пока нет.');
    const lines = [`Чаты (${filtered.length}):`];
    for (const thread of filtered.slice().sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt))).slice(0, limit)) {
      lines.push(`- ${thread.id} · «${thread.title}»${thread.archived ? ' · архив' : ''}${thread.sideParentID ? ' · side' : ''} · сообщений: ${(thread.messages || []).length}`);
    }
    return ok(lines.join('\n'));
  }
});

define({
  name: 'list_workspace',
  plugin: 'melonAPI',
  description: 'List local projects, dependencies and the default workspace.',
  schema: schema('list_workspace', 'List projects and workspaces.', { project_id: { type: 'string' } }, []),
  handler(args, ctx) {
    const lines = [`Рабочая область по умолчанию: ${workspacePath(ctx)}`];
    for (const project of ctx.state.projects || []) {
      const deps = Array.isArray(project.dependencies) && project.dependencies.length ? ` · зависимости: ${project.dependencies.join(', ')}` : '';
      lines.push(`- ${project.name} · id ${project.id} · ${project.path}${project.path === workspacePath(ctx) ? ' · текущий' : ''}${deps}`);
    }
    return ok(lines.join('\n'));
  }
});

function findThreadForSession(ctx, raw) {
  const value = String(raw || '').trim();
  if (!value) return null;
  const threads = ctx.state.threads || [];
  const lower = value.toLowerCase();
  return threads.find((t) => t.id === value)
    || threads.find((t) => t.id.toLowerCase().startsWith(lower))
    || threads.find((t) => String(t.title || '').toLowerCase() === lower)
    || null;
}

define({
  name: 'session_send_message',
  plugin: 'melonAPI',
  mutating: true,
  description: 'Send a message to another local chat.',
  schema: schema('session_send_message', 'Send a message to another local chat.', {
    session_id: { type: 'string' },
    message: { type: 'string' },
    text: { type: 'string' }
  }, ['session_id']),
  async handler(args, ctx) {
    const id = requireString(args, 'session_id', 'Не указан session_id.');
    const rawMessage = args.message != null ? args.message : args.text;
    if (typeof rawMessage !== 'string' || !rawMessage.trim()) throw new Error('Не указан message.');
    const message = rawMessage.trim();
    const target = findThreadForSession(ctx, id);
    if (!target) throw new Error(`Сессия «${id}» не найдена. Список: list_session.`);
    if (!ctx.sendToThread) throw new Error('Отправка в другой чат недоступна.');
    await ctx.sendToThread(target.id, message);
    return ok(`Сообщение доставлено в сессию «${target.title}» (${target.id}).`);
  }
});

define({
  name: 'session_event_read',
  plugin: 'melonAPI',
  description: 'Read one full event and optional neighboring summaries from a local session.',
  schema: schema('session_event_read', 'Read one session event.', {
    session_id: { type: 'string' }, seq: { type: 'integer' }, before: { type: 'integer' }, after: { type: 'integer' }
  }, ['seq']),
  handler(args, ctx) {
    const seq = intArg(args, 'seq', 0);
    if (seq < 1) throw new Error('Не указан seq ≥ 1.');
    const thread = findThreadForSession(ctx, args.session_id) || (ctx.thread || null);
    if (!thread) throw new Error('Сессия не найдена.');
    const messages = thread.messages || [];
    if (seq > messages.length) throw new Error(`Событие #${seq} вне диапазона (в сессии ${messages.length} сообщений).`);
    const message = messages[seq - 1];
    const lines = [`Сессия «${thread.title}» (${thread.id}) · событие #${seq} · роль: ${message.role}`];
    const beforeCount = Math.max(0, intArg(args, 'before', 0));
    const afterCount = Math.max(0, intArg(args, 'after', 0));
    for (let index = Math.max(0, seq - 1 - beforeCount); index < seq - 1; index++) {
      lines.push(`  до #${index + 1}: ${messages[index].role} · ${truncate(cleanOneLine(messages[index].text || ''), 120)}`);
    }
    lines.push(truncate(message.text || '(без текста)', 8000));
    if (Array.isArray(message.toolCalls) && message.toolCalls.length) {
      lines.push('Инструменты: ' + message.toolCalls.map((c) => `${c.name}(${truncate(c.arguments || '', 120)})`).join('; '));
    }
    for (let index = seq; index < Math.min(messages.length, seq + afterCount); index++) {
      lines.push(`  после #${index + 1}: ${messages[index].role} · ${truncate(cleanOneLine(messages[index].text || ''), 120)}`);
    }
    return ok(lines.join('\n'));
  }
});

define({
  name: 'session_event_search',
  plugin: 'melonAPI',
  description: 'Search events in one local session.',
  schema: schema('session_event_search', 'Search events in a session.', {
    session_id: { type: 'string' }, query: { type: 'string' }, seq_from: { type: 'integer' }, seq_to: { type: 'integer' },
    time_from: { type: 'string' }, time_to: { type: 'string' }, event_types: { type: 'array', items: { type: 'string' } }, surfaces: { type: 'array', items: { type: 'string' } }
  }, ['query']),
  handler(args, ctx) {
    const query = requireString(args, 'query', 'Не указан query.');
    const thread = findThreadForSession(ctx, args.session_id) || (ctx.thread || null);
    if (!thread) throw new Error('Сессия не найдена.');
    const seqFrom = args.seq_from != null ? intArg(args, 'seq_from', 1) : 1;
    const seqTo = args.seq_to != null ? intArg(args, 'seq_to', Number.MAX_SAFE_INTEGER) : Number.MAX_SAFE_INTEGER;
    const timeFrom = args.time_from ? new Date(String(args.time_from)).getTime() : null;
    const timeTo = args.time_to ? new Date(String(args.time_to)).getTime() : null;
    const eventTypes = Array.isArray(args.event_types) && args.event_types.length ? new Set(args.event_types.map(String)) : null;
    const lowerQuery = query.toLowerCase();
    const matches = [];
    for (const [index, message] of (thread.messages || []).entries()) {
      const seq = index + 1;
      if (seq < seqFrom || seq > seqTo) continue;
      if (eventTypes && !eventTypes.has(message.role)) continue;
      const time = new Date(message.createdAt || 0).getTime();
      if (timeFrom != null && !Number.isNaN(timeFrom) && time < timeFrom) continue;
      if (timeTo != null && !Number.isNaN(timeTo) && time > timeTo) continue;
      const toolHit = (message.toolCalls || []).some((c) => String(c.name || '').toLowerCase().includes(lowerQuery) || String(c.arguments || '').toLowerCase().includes(lowerQuery));
      const textHit = String(message.text || '').toLowerCase().includes(lowerQuery);
      if (textHit || toolHit) matches.push({ seq, message });
    }
    if (!matches.length) return ok(`В сессии «${thread.title}» совпадений по «${query}» нет.`);
    const lines = [`Совпадения в «${thread.title}»: ${matches.length}`];
    for (const item of matches.slice(0, 30)) lines.push(`#${item.seq} [${item.message.role}] ` + truncate(cleanOneLine(item.message.text || ''), 300));
    return ok(lines.join('\n'));
  }
});

define({
  name: 'session_event_trace',
  plugin: 'melonAPI',
  description: 'Read relationships and tool calls of one event in a session.',
  schema: schema('session_event_trace', 'Trace one session event.', { session_id: { type: 'string' }, seq: { type: 'integer' } }, ['seq']),
  handler(args, ctx) {
    const seq = intArg(args, 'seq', 0);
    if (seq < 1) throw new Error('Не указан seq ≥ 1.');
    const thread = findThreadForSession(ctx, args.session_id) || (ctx.thread || null);
    if (!thread) throw new Error('Сессия не найдена.');
    const messages = thread.messages || [];
    if (seq > messages.length) throw new Error('Событие не найдено.');
    const message = messages[seq - 1];
    const lines = [`Трассировка события #${seq} сессии «${thread.title}»:`, `- роль: ${message.role} · время: ${message.createdAt || '—'}`];
    for (const call of message.toolCalls || []) {
      lines.push(`- вызов ${call.id || '?'}: ${call.name} · ошибка: ${call.isError ? 'да' : 'нет'} · результат: ${call.result == null || call.result === '' ? 'нет' : 'есть'}`);
    }
    return ok(lines.join('\n'));
  }
});

define({
  name: 'session_search',
  plugin: 'melonAPI',
  description: 'Search prior sessions and return the strongest matching event from each.',
  schema: schema('session_search', 'Search prior sessions.', {
    query: { type: 'string' }, session_ids: { type: 'array', items: { type: 'string' } },
    created_at_from: { type: 'string' }, created_at_to: { type: 'string' },
    parent_session_ids: { type: 'array', items: { type: 'string' } }, include_root_sessions: { type: 'boolean' },
    availability: { type: 'array', items: { type: 'string' } }, event_seq_from: { type: 'integer' }, event_seq_to: { type: 'integer' },
    event_time_from: { type: 'string' }, event_time_to: { type: 'string' }, event_types: { type: 'array', items: { type: 'string' } },
    event_surfaces: { type: 'array', items: { type: 'string' } }
  }, ['query']),
  handler(args, ctx) {
    const query = requireString(args, 'query', 'Не указан query.');
    const lower = query.toLowerCase();
    const ids = Array.isArray(args.session_ids) && args.session_ids.length ? args.session_ids.map((id) => String(id).toLowerCase()) : null;
    const parents = Array.isArray(args.parent_session_ids) && args.parent_session_ids.length ? new Set(args.parent_session_ids.map(String)) : null;
    const createdFrom = args.created_at_from ? new Date(String(args.created_at_from)).getTime() : null;
    const createdTo = args.created_at_to ? new Date(String(args.created_at_to)).getTime() : null;
    const results = [];
    for (const thread of ctx.state.threads || []) {
      if (ids) {
        if (!ids.some((id) => thread.id.toLowerCase() === id || (id.length >= 4 && thread.id.toLowerCase().startsWith(id)))) continue;
      } else if (thread.archived) continue;
      if (parents) {
        if (thread.sideParentID && !parents.has(thread.sideParentID)) continue;
        if (!thread.sideParentID && args.include_root_sessions === false) continue;
      }
      const created = new Date(thread.createdAt || 0).getTime();
      if (createdFrom != null && !Number.isNaN(createdFrom) && created < createdFrom) continue;
      if (createdTo != null && !Number.isNaN(createdTo) && created > createdTo) continue;
      const match = (thread.messages || []).find((m) => String(m.text || '').toLowerCase().includes(lower)
        || (m.toolCalls || []).some((c) => String(c.arguments || '').toLowerCase().includes(lower) || String(c.name || '').toLowerCase().includes(lower)));
      if (match) results.push(`- ${thread.id} · «${truncate(thread.title, 60)}» · ${match.role}: ${truncate(cleanOneLine(match.text || ''), 220)}`);
    }
    if (!results.length) return ok(`Совпадений по «${query}» в сессиях нет.`);
    return ok(`Найдено сессий: ${results.length}\n` + results.slice(0, 20).join('\n'));
  }
});

define({
  name: 'session_trace',
  plugin: 'melonAPI',
  description: 'Read the session lineage around one session.',
  schema: schema('session_trace', 'Read session lineage.', { session_id: { type: 'string' } }, []),
  handler(args, ctx) {
    const thread = findThreadForSession(ctx, args.session_id) || (ctx.thread || null);
    if (!thread) throw new Error('Сессия не найдена.');
    const lines = [`Сессия «${thread.title}» (${thread.id})`];
    const project = thread.projectID ? (ctx.state.projects || []).find((p) => p.id === thread.projectID) : null;
    lines.push(`- проект/область: ${project ? project.name : 'рабочая область по умолчанию'} · ${workspacePath(ctx)}`);
    if (thread.sideParentID) {
      const parent = (ctx.state.threads || []).find((t) => t.id === thread.sideParentID);
      lines.push(`- родительская сессия (side): ${thread.sideParentID}${parent ? ' «' + parent.title + '»' : ''}`);
    } else lines.push('- родительская сессия: нет (корневая)');
    const children = (ctx.state.threads || []).filter((t) => t.sideParentID === thread.id);
    lines.push('- дочерние side-сессии: ' + (children.length ? children.map((t) => t.title).join(', ') : 'нет'));
    const subs = (ctx.getAgents ? ctx.getAgents() : []).filter((a) => !a.parentThreadID || a.parentThreadID === thread.id);
    lines.push('- субагенты: ' + (subs.length ? subs.map((a) => `${a.name || a.id} [${a.status}]`).join(', ') : 'нет'));
    return ok(lines.join('\n'));
  }
});

define({
  name: 'list_host',
  plugin: 'melonAPI',
  description: 'List configured execution hosts.',
  schema: schema('list_host', 'List configured hosts.', {}, []),
  handler() {
    return ok('Доступные хосты:\n- local · этот Linux-компьютер · текущая рабочая папка');
  }
});

define({
  name: 'change_host',
  plugin: 'melonAPI',
  description: 'Select the host for following tool calls.',
  schema: schema('change_host', 'Select the host for following tool calls.', {
    host: { type: 'string' }, cwd: { type: 'string' }
  }, ['host']),
  handler(args) {
    const host = String(args.host || 'local').toLowerCase();
    if (!['local', 'this', 'linux'].includes(host)) {
      throw new Error(`Хост «${host}» не настроен. Доступен только local (этот Linux-компьютер).`);
    }
    return ok('Выбран хост local (этот Linux-компьютер).' + (args.cwd ? ` cwd: ${args.cwd}` : ''));
  }
});

// MARK: - LSP tools

function lspContext(ctx) {
  if (!ctx.lsp) throw new Error('LSP-сервис недоступен.');
  return ctx.lsp;
}

function formatLspLocations(items) {
  if (!items || !items.length) return 'Определение не найдено.';
  return items.map((item) => {
    const uri = item.uri || item.targetUri || '';
    const range = item.range || item.targetSelectionRange || item.targetRange || {};
    const start = range.start || {};
    return `- ${String(uri).replace(/^file:\/\//, '')}:${Number(start.line || 0) + 1}:${Number(start.character || 0) + 1}`;
  }).join('\n');
}

define({
  name: 'lsp',
  plugin: 'lsp',
  requiresProject: true,
  description: 'Query a configured language server (lsp.json) for goToDefinition, findReferences, goToImplementation or hover.',
  schema: schema('lsp', 'Query a language server.', {
    operation: { type: 'string', enum: ['goToDefinition', 'findReferences', 'goToImplementation', 'hover'] },
    file_path: { type: 'string' },
    line: { type: 'number' },
    character: { type: 'number' },
    server: { type: 'string' },
    timeout_ms: { type: 'number' }
  }, ['operation', 'file_path', 'line', 'character']),
  async handler(args, ctx) {
    const operation = requireString(args, 'operation', 'Не указана operation.');
    if (!['goToDefinition', 'findReferences', 'goToImplementation', 'hover'].includes(operation)) {
      throw new Error('lsp: operation должна быть goToDefinition, findReferences, goToImplementation или hover.');
    }
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    if (!fs.existsSync(file)) throw new Error('Файл не найден: ' + args.file_path);
    const line = intArg(args, 'line', 0);
    const character = intArg(args, 'character', 0);
    if (line < 1 || character < 1) throw new Error('lsp: line и character должны быть ≥ 1.');
    const service = lspContext(ctx);
    const result = await service.navigation(operation, file, line, character, {
      server: args.server, timeoutMs: args.timeout_ms || args.timeoutMs, root: workspacePath(ctx)
    });
    if (operation === 'hover') return ok(result || 'Подсказка не найдена.');
    return ok(formatLspLocations(result));
  }
});

define({
  name: 'lsp_diagnostics',
  hidden: true,
  plugin: 'lsp',
  requiresProject: true,
  description: 'Get LSP diagnostics for a file.',
  schema: schema('lsp_diagnostics', 'Get LSP diagnostics.', { file_path: { type: 'string' }, server: { type: 'string' }, timeout_ms: { type: 'number' } }, ['file_path']),
  async handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    if (!fs.existsSync(file)) throw new Error('Файл не найден: ' + args.file_path);
    const diagnostics = await lspContext(ctx).diagnostics(file, { server: args.server, timeoutMs: args.timeout_ms || args.timeoutMs, root: workspacePath(ctx) });
    if (!diagnostics.length) return ok('Диагностика LSP: ошибок нет.');
    const lines = [`Диагностика LSP: ${diagnostics.length}`];
    for (const item of diagnostics.slice(0, 100)) {
      const range = item.range || {};
      const start = range.start || {};
      const severity = { 1: 'error', 2: 'warning', 3: 'info', 4: 'hint' }[item.severity] || 'info';
      lines.push(`- ${severity} ${Number(start.line || 0) + 1}:${Number(start.character || 0) + 1} ${item.message || ''}`);
    }
    return ok(lines.join('\n'));
  }
});

define({
  name: 'lsp_hover',
  hidden: true,
  plugin: 'lsp',
  requiresProject: true,
  description: 'Get LSP hover at a position.',
  schema: schema('lsp_hover', 'Get LSP hover.', { file_path: { type: 'string' }, line: { type: 'integer' }, character: { type: 'integer' }, server: { type: 'string' }, timeout_ms: { type: 'number' } }, ['file_path', 'line', 'character']),
  async handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    if (!fs.existsSync(file)) throw new Error('Файл не найден: ' + args.file_path);
    const line = intArg(args, 'line', 0); const character = intArg(args, 'character', 0);
    if (line < 1 || character < 1) throw new Error('lsp_hover: line и character должны быть ≥ 1.');
    const text = await lspContext(ctx).hover(file, line, character, { server: args.server, timeoutMs: args.timeout_ms || args.timeoutMs, root: workspacePath(ctx) });
    return ok(text || 'Подсказка не найдена.');
  }
});

define({
  name: 'lsp_definition',
  hidden: true,
  plugin: 'lsp',
  requiresProject: true,
  description: 'Get LSP definition at a position.',
  schema: schema('lsp_definition', 'Get LSP definition.', { file_path: { type: 'string' }, line: { type: 'integer' }, character: { type: 'integer' }, server: { type: 'string' }, timeout_ms: { type: 'number' } }, ['file_path', 'line', 'character']),
  async handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    if (!fs.existsSync(file)) throw new Error('Файл не найден: ' + args.file_path);
    const line = intArg(args, 'line', 0); const character = intArg(args, 'character', 0);
    if (line < 1 || character < 1) throw new Error('lsp_definition: line и character должны быть ≥ 1.');
    const items = await lspContext(ctx).definition(file, line, character, { server: args.server, timeoutMs: args.timeout_ms || args.timeoutMs, root: workspacePath(ctx) });
    return ok(formatLspLocations(items));
  }
});

define({
  name: 'lsp_symbols',
  hidden: true,
  plugin: 'lsp',
  requiresProject: true,
  description: 'Get document symbols from LSP.',
  schema: schema('lsp_symbols', 'Get LSP document symbols.', { file_path: { type: 'string' }, server: { type: 'string' }, timeout_ms: { type: 'number' } }, ['file_path']),
  async handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    if (!fs.existsSync(file)) throw new Error('Файл не найден: ' + args.file_path);
    const items = await lspContext(ctx).symbols(file, { server: args.server, timeoutMs: args.timeout_ms || args.timeoutMs, root: workspacePath(ctx) });
    if (!items.length) return ok('Символы не найдены.');
    return ok(items.slice(0, 200).map((sym) => {
      const range = sym.selectionRange || sym.location && sym.location.range || sym.range || {};
      const start = range.start || {};
      return `- ${sym.name || '?'} · kind ${sym.kind || '?'} · ${Number(start.line || 0) + 1}:${Number(start.character || 0) + 1}`;
    }).join('\n'));
  }
});

define({
  name: 'lsp_completion',
  hidden: true,
  plugin: 'lsp',
  requiresProject: true,
  description: 'Get LSP completion suggestions.',
  schema: schema('lsp_completion', 'Get LSP completion.', { file_path: { type: 'string' }, line: { type: 'integer' }, character: { type: 'integer' }, server: { type: 'string' }, timeout_ms: { type: 'number' } }, ['file_path', 'line', 'character']),
  async handler(args, ctx) {
    const file = resolve(ctx, requireString(args, 'file_path', 'Не указан file_path.'));
    if (!fs.existsSync(file)) throw new Error('Файл не найден: ' + args.file_path);
    const line = intArg(args, 'line', 0); const character = intArg(args, 'character', 0);
    if (line < 1 || character < 1) throw new Error('lsp_completion: line и character должны быть ≥ 1.');
    const items = await lspContext(ctx).completion(file, line, character, { server: args.server, timeoutMs: args.timeout_ms || args.timeoutMs, root: workspacePath(ctx) });
    if (!items.length) return ok('Варианты автодополнения не найдены.');
    return ok(items.slice(0, 50).map((item) => `- ${item.label || item.textEdit && item.textEdit.newText || '?'}${item.kind ? ' · kind ' + item.kind : ''}${item.detail ? ' · ' + truncate(String(item.detail), 120) : ''}`).join('\n'));
  }
});

// MARK: - Workspace dependencies

define({
  name: 'load_workspace_dependencies',
  plugin: 'melonAPI',
  description: 'Get workspace dependency paths and available Python/Node runtimes.',
  schema: schema('load_workspace_dependencies', 'Get workspace dependency paths and runtimes.', {}, []),
  handler(args, ctx) {
    const lines = ['Зависимости рабочей области:'];
    const project = ctx.thread && ctx.thread.projectID ? (ctx.state.projects || []).find((p) => p.id === ctx.thread.projectID) : null;
    lines.push(`- рабочая папка: ${workspacePath(ctx)}`);
    if (project) {
      const deps = Array.isArray(project.dependencies) ? project.dependencies : [];
      lines.push('- проект: ' + project.name);
      lines.push('- дополнительные папки: ' + (deps.length ? deps.join(', ') : 'нет'));
    } else {
      lines.push('- проект: рабочая область по умолчанию');
    }
    const python = findBinary('python3', ['/usr/bin', '/usr/local/bin']);
    const node = findBinary('node', ['/usr/bin', '/usr/local/bin', '/opt/homebrew/bin']);
    lines.push('- Python: ' + (python || 'не найден'));
    lines.push('- Node.js: ' + (node || 'не найден'));
    lines.push('- встроенных Python-библиотек (numpy/pandas/python-docx/openpyxl) приложение не поставляет; используйте системный Python или LibreOffice.');
    return ok(lines.join('\n'));
  }
});

define({
  name: 'workspace_dependencies',
  hidden: true,
  plugin: 'melonAPI',
  mutating: true,
  description: 'List/add/remove additional workspace dependency folders for a project.',
  schema: schema('workspace_dependencies', 'Manage workspace dependency folders.', {
    project_id: { type: 'string' }, add: { type: 'string' }, remove: { type: 'string' }
  }, []),
  handler(args, ctx) {
    if ((ctx.accessMode || ctx.state.config.accessMode || 'workspaceWrite') === 'readOnly') throw new Error('Режим «Только чтение» не разрешает менять зависимости.');
    if (ctx.planModePending) throw new Error('Plan Mode: план ещё не утверждён — нельзя менять зависимости.');
    let project = null;
    if (args.project_id) {
      const raw = String(args.project_id).trim().toLowerCase();
      if (raw === 'default' || raw === 'workspace' || raw === 'рабочая область') {
        return ok(`Зависимости рабочей области по умолчанию: нет. Рабочая папка: ${workspacePath(ctx)}`);
      }
      project = (ctx.state.projects || []).find((p) => p.id.toLowerCase() === raw || String(p.name || '').toLowerCase() === raw);
    } else if (ctx.thread && ctx.thread.projectID) {
      project = (ctx.state.projects || []).find((p) => p.id === ctx.thread.projectID);
    }
    if (!project) throw new Error('Проект не выбран. Передайте project_id из list_workspace.');
    let deps = Array.isArray(project.dependencies) ? [...project.dependencies] : [];
    if (args.add) {
      const resolved = path.resolve(expandTilde(String(args.add)));
      if (!fs.existsSync(resolved) || !fs.statSync(resolved).isDirectory()) throw new Error('Папка зависимости не найдена: ' + args.add);
      if (!deps.includes(resolved)) deps.push(resolved);
      project.dependencies = deps;
      if (ctx.save) ctx.save();
    } else if (args.remove) {
      const resolved = path.resolve(expandTilde(String(args.remove)));
      if (!deps.includes(resolved)) throw new Error('Зависимость не найдена у проекта «' + project.name + '»: ' + args.remove);
      deps = deps.filter((d) => d !== resolved);
      project.dependencies = deps;
      if (ctx.save) ctx.save();
    }
    if (!deps.length) return ok(`Зависимости рабочей области «${project.name}»: нет.`);
    return ok(`Зависимости рабочей области «${project.name}» (${deps.length}):\n` + deps.map((d) => `- ${d}${fs.existsSync(d) ? '' : ' · (папка не найдена)'}`).join('\n'));
  }
});

// MARK: - PTC run_code and Computer Use

function runCodeWorkerMain() {
  const { parentPort, workerData } = require('worker_threads');
  const vm = require('vm');
  const control = new Int32Array(workerData.control);
  const requestBuf = new Uint8Array(workerData.requests);
  const responseBuf = new Uint8Array(workerData.responses);
  const formatError = (error) => {
    if (error == null) return 'Неизвестная ошибка';
    if (typeof error === 'string') return error;
    if (error.message) return error.message;
    try { return JSON.stringify(error); } catch { return String(error); }
  };
  const truncateLocal = (text, limit) => {
    const value = String(text == null ? '' : text);
    return value.length > limit ? value.slice(0, Math.max(0, limit - 1)) + '…' : value;
  };
  const logs = [];
  let callCount = 0;
  const sandboxConsole = {
    log: (...items) => {
      if (logs.length < 300) logs.push(truncateLocal(items.map((x) => typeof x === 'string' ? x : JSON.stringify(x)).join(' '), 4000));
    }
  };
  sandboxConsole.info = sandboxConsole.log;
  sandboxConsole.warn = sandboxConsole.log;
  sandboxConsole.error = sandboxConsole.log;
  const callTool = (name, callArgs) => {
    try {
      const inner = String(name || '').trim();
      if (inner === 'run_code') return { content: 'Вложенный вызов run_code запрещён.', isError: true };
      if (++callCount > 25) return { content: 'run_code: превышен лимит 25 вызовов callTool за запуск.', isError: true };
      const request = Buffer.from(JSON.stringify({ name: inner, args: callArgs || {} }), 'utf8');
      if (request.length > requestBuf.length) return { content: 'run_code: слишком большие аргументы вызова.', isError: true };
      requestBuf.set(request.subarray(0, requestBuf.length));
      Atomics.store(control, 2, request.length);
      Atomics.store(control, 0, 1);
      parentPort.postMessage({ type: 'call' });
      while (Atomics.load(control, 0) === 1) {
        Atomics.wait(control, 0, 1, 1000);
      }
      if (Atomics.load(control, 0) !== 2) return { content: 'Вызов инструмента отменён.', isError: true };
      const length = Atomics.load(control, 1);
      const raw = Buffer.from(responseBuf.buffer, responseBuf.byteOffset, length).toString('utf8');
      const parsed = JSON.parse(raw);
      return { content: parsed.content, isError: !!parsed.isError };
    } catch (error) {
      return { content: 'Ошибка: ' + formatError(error), isError: true };
    }
  };
  const sandbox = { console: sandboxConsole, callTool, JSON, Math, Date, String, Number, Boolean, Array, Object, RegExp, Error };
  let result;
  let failure = null;
  try {
    result = vm.runInNewContext(workerData.code, sandbox, { timeout: workerData.timeout });
  } catch (error) {
    if (/Illegal return|return/i.test(formatError(error)) && workerData.code.includes('return')) {
      try {
        result = vm.runInNewContext('(function(){\n' + workerData.code + '\n})()', sandbox, { timeout: workerData.timeout });
      } catch (second) {
        failure = formatError(second);
      }
    } else {
      failure = formatError(error);
    }
  }
  let text = '';
  if (result !== undefined && result !== null) {
    if (typeof result === 'string') text = result;
    else {
      try { text = JSON.stringify(result); } catch { text = String(result); }
    }
  }
  parentPort.postMessage({
    logs,
    failure,
    text: truncateLocal(text, 8000)
  });
}

function runCodeWorker(payload, ctx) {
  return new Promise((resolve, reject) => {
    if (ctx && ctx.signal && ctx.signal.aborted) {
      const error = new Error('Запрос отменён пользователем.');
      error.name = 'AbortError';
      reject(error);
      return;
    }
    const controlBuffer = new SharedArrayBuffer(4 * 4);
    const control = new Int32Array(controlBuffer);
    const requestBuffer = new SharedArrayBuffer(8 * 1024 * 1024);
    const responseBuffer = new SharedArrayBuffer(8 * 1024 * 1024);
    const worker = new Worker(`(${runCodeWorkerMain.toString()})();`, {
      eval: true,
      workerData: {
        code: payload.code,
        timeout: payload.timeout,
        control: controlBuffer,
        requests: requestBuffer,
        responses: responseBuffer
      }
    });
    let settled = false;
    let timer = null;
    const cleanup = () => {
      if (timer) { clearTimeout(timer); timer = null; }
      if (ctx && ctx.signal) { try { ctx.signal.removeEventListener('abort', onAbort); } catch {} }
    };
    const settle = (fn, value) => {
      if (settled) return;
      settled = true;
      cleanup();
      fn(value);
    };
    const onAbort = () => {
      try { worker.terminate(); } catch {}
      const error = new Error('Запрос отменён пользователем.');
      error.name = 'AbortError';
      settle(reject, error);
    };
    if (ctx && ctx.signal) ctx.signal.addEventListener('abort', onAbort, { once: true });
    timer = setTimeout(() => {
      try { worker.terminate(); } catch {}
      settle(reject, new Error('run_code не завершился вовремя.'));
    }, payload.timeout + 15000);
    timer.unref?.();
    worker.on('message', (message) => {
      if (message && message.type === 'call') {
        let response;
        try {
          const length = Atomics.load(control, 2);
          const request = JSON.parse(Buffer.from(requestBuffer, 0, length).toString('utf8'));
          let result;
          if (typeof ctx.callToolSync === 'function') result = ctx.callToolSync(request.name, request.args || {});
          else result = { content: 'Вложенные вызовы инструментов недоступны в этом контексте.', isError: true };
          response = {
            content: String(result && result.content != null ? result.content : ''),
            isError: !!(result && result.isError)
          };
        } catch (error) {
          response = { content: 'Ошибка: ' + formatError(error), isError: true };
        }
        let bytes = Buffer.from(JSON.stringify(response), 'utf8');
        if (bytes.length > responseBuffer.byteLength) {
          const head = String(response.content || '').slice(0, Math.max(1000, Math.floor(responseBuffer.byteLength / 2)));
          bytes = Buffer.from(JSON.stringify({ content: head + '\n… [результат сокращён для run_code] …', isError: response.isError }), 'utf8');
        }
        if (bytes.length > responseBuffer.byteLength) {
          bytes = Buffer.from(JSON.stringify({ content: 'Результат инструмента слишком большой для run_code.', isError: true }), 'utf8');
        }
        new Uint8Array(responseBuffer).set(bytes);
        Atomics.store(control, 1, bytes.length);
        Atomics.store(control, 0, 2);
        Atomics.notify(control, 0);
        return;
      }
      try { worker.terminate(); } catch {}
      settle(resolve, message || { logs: [], failure: 'Пустой ответ worker-потока.', text: '' });
    });
    worker.once('error', (error) => settle(reject, error));
    worker.once('exit', (code) => {
      if (!settled) settle(reject, new Error('run_code завершился без результата (код ' + code + ').'));
    });
  });
}

define({
  name: 'run_code',
  plugin: 'ptc',
  mutating: false,
  description: 'Run JavaScript in a vm context (not a security sandbox) with console.log and callTool(name, args).',
  schema: schema('run_code', 'Run JavaScript with callTool access to tools.', {
    code: { type: 'string' },
    description: { type: 'string' },
    timeout_ms: { type: 'number' }
  }, ['code']),
  async handler(args, ctx) {
    const code = requireString(args, 'code', 'Не указан code.');
    const timeout = Math.min(30000, Math.max(100, Number(args.timeout_ms || args.timeoutMs || 10000)));
    const outcome = await runCodeWorker({ code, timeout }, ctx);
    const lines = [];
    if (Array.isArray(outcome.logs) && outcome.logs.length) lines.push('console:\n' + outcome.logs.join('\n'));
    if (outcome.failure) lines.push('Ошибка: ' + outcome.failure);
    lines.push('Результат: ' + (outcome.text ? truncate(outcome.text, 8000) : '(пусто)'));
    return outcome.failure ? fail(lines.join('\n')) : ok(lines.join('\n'));
  }
});

// Computer Use runs in a worker thread: cua helpers keep a synchronous API
// (spawnSync for xdotool/wmctrl), but the Electron main process stays free.
function cuaWorkerMain() {
  const { parentPort, workerData } = require('worker_threads');
  const { spawnSync } = require('child_process');
  const fs = require('fs');
  const path = require('path');
  const vm = require('vm');
  const env = workerData.env || {};
  const formatError = (error) => {
    if (error == null) return 'Неизвестная ошибка';
    if (typeof error === 'string') return error;
    if (error.message) return error.message;
    try { return JSON.stringify(error); } catch { return String(error); }
  };
  const truncateLocal = (text, limit) => {
    const value = String(text == null ? '' : text);
    return value.length > limit ? value.slice(0, Math.max(0, limit - 1)) + '…' : value;
  };
  const findBinary = (name, extraPaths) => {
    const dirs = [];
    for (const segment of String(env.PATH || '').split(path.delimiter)) {
      if (segment) dirs.push(segment);
    }
    for (const dir of extraPaths || []) {
      if (dir && !dirs.includes(dir)) dirs.push(dir);
    }
    for (const dir of dirs) {
      const full = path.join(dir, name);
      try {
        const stat = fs.statSync(full);
        if (!stat.isFile()) continue;
        fs.accessSync(full, fs.constants.X_OK);
        return full;
      } catch {}
    }
    return '';
  };
  const xdotoolAvailable = () => !!findBinary('xdotool', ['/usr/bin', '/usr/local/bin']);
  const logs = [];
  const run = (cmd, cmdArgs) => spawnSync('sh', ['-c', cmd + ' ' + cmdArgs.map((a) => `'${String(a).replace(/'/g, `'\\''`)}'`).join(' ')], { encoding: 'utf8', timeout: 15000, env });
  const cua = {
    windows() {
      const res = run('wmctrl', ['-l']);
      if (res.status !== 0) return [];
      return String(res.stdout || '').split(/\r?\n/).filter(Boolean).map((line) => {
        const parts = line.trim().split(/\s+/);
        return { id: parts[0] || '', desktop: parts[1] || '', host: parts[2] || '', title: parts.slice(3).join(' ') };
      });
    },
    apps() {
      const res = run('wmctrl', ['-l']);
      if (res.status !== 0) return [];
      const names = new Set();
      for (const line of String(res.stdout || '').split(/\r?\n/)) {
        const parts = line.trim().split(/\s+/);
        if (parts.length >= 4) names.add(parts[2]);
      }
      return [...names].map((name) => ({ name }));
    },
    screenshot(windowId, savePath) {
      const screenshotAvailable = !!['scrot', 'import', 'gnome-screenshot'].map((name) => findBinary(name, ['/usr/bin', '/usr/local/bin'])).find(Boolean);
      if (!screenshotAvailable) {
        return 'Скриншот: установите scrot, imagemagick или gnome-screenshot.';
      }
      const dir = workerData.cuaDir;
      fs.mkdirSync(dir, { recursive: true });
      const target = savePath || path.join(dir, `cua-${Date.now()}.png`);
      const commands = [
        ['scrot -o', [target]],
        ['import -window root', [target]],
        ['gnome-screenshot -f', [target]]
      ];
      for (const [cmd, argsList] of commands) {
        const res = run(cmd, argsList);
        if (res.status === 0 && fs.existsSync(target)) return target;
      }
      return 'Снимок не создан (нужен X11 и один из scrot/import/gnome-screenshot).';
    },
    click(x, y, button) {
      if (!xdotoolAvailable()) return 'xdotool не установлен.';
      const b = button === 'right' ? '3' : (button === 'middle' ? '2' : '1');
      const res = run('xdotool', ['mousemove', '--sync', String(x), String(y), 'click', b]);
      return res.status === 0 ? `Клик ${button || 'left'} ${x},${y}.` : 'xdotool: ' + truncateLocal(res.stderr || 'ошибка', 200);
    },
    move(x, y) {
      if (!xdotoolAvailable()) return 'xdotool не установлен.';
      const res = run('xdotool', ['mousemove', '--sync', String(x), String(y)]);
      return res.status === 0 ? `Курсор перемещён в ${x},${y}.` : 'xdotool: ' + truncateLocal(res.stderr || 'ошибка', 200);
    },
    type(text) {
      if (!xdotoolAvailable()) return 'xdotool не установлен.';
      const res = run('xdotool', ['type', '--delay', '12', String(text)]);
      return res.status === 0 ? `Введено символов: ${String(text).length}.` : 'xdotool: ' + truncateLocal(res.stderr || 'ошибка', 200);
    },
    key(name, modifiers) {
      if (!xdotoolAvailable()) return 'xdotool не установлен.';
      const mods = (Array.isArray(modifiers) ? modifiers : []).map((m) => String(m).toLowerCase()).map((m) => m === 'cmd' || m === 'command' ? 'super' : m === 'alt' ? 'alt' : m === 'ctrl' ? 'ctrl' : m === 'shift' ? 'shift' : m);
      const combo = [...mods, String(name)].join('+');
      const res = run('xdotool', ['key', combo]);
      return res.status === 0 ? `Клавиша ${combo} нажата.` : 'xdotool: ' + truncateLocal(res.stderr || 'ошибка', 200);
    },
    scroll(dy, dx) {
      if (!xdotoolAvailable()) return 'xdotool не установлен.';
      const button = Number(dy) < 0 ? '4' : '5';
      const count = Math.max(1, Math.min(20, Math.round(Math.abs(Number(dy) || 0) / 100) || 1));
      const res = run('xdotool', ['click', '--repeat', String(count), button]);
      return res.status === 0 ? `Прокрутка dy=${dy}, dx=${dx || 0}.` : 'xdotool: ' + truncateLocal(res.stderr || 'ошибка', 200);
    },
    activate(target) {
      const value = String(target == null ? '' : target).trim();
      if (!value) return 'Не указан pid, окно или заголовок.';
      if (/^0x[0-9a-f]+$|^\d+$/.test(value) && value.startsWith('0x')) {
        const res = run('wmctrl', ['-ia', value]);
        return res.status === 0 ? `Окно ${value} активировано.` : 'wmctrl: ' + truncateLocal(res.stderr || 'ошибка', 200);
      }
      if (/^\d+$/.test(value)) {
        const res = run('xdotool', ['search', '--pid', value, 'windowactivate']);
        return res.status === 0 ? `Окно процесса ${value} активировано.` : 'xdotool: ' + truncateLocal(res.stderr || 'ошибка', 200);
      }
      const res = run('xdotool', ['search', '--name', value, 'windowactivate']);
      return res.status === 0 ? `Окно «${value}» активировано.` : 'xdotool: ' + truncateLocal(res.stderr || 'ошибка', 200);
    },
    launch(app) {
      const value = String(app == null ? '' : app).trim();
      if (!value) return 'Не указано приложение.';
      try {
        const { spawn: spawnDetached } = require('child_process');
        const child = spawnDetached('sh', ['-c', 'nohup "$1" >/dev/null 2>&1 &', 'sh', value], { detached: true, stdio: 'ignore', env });
        child.unref();
        return `Запуск: ${value}`;
      } catch (error) {
        return 'Не удалось запустить: ' + formatError(error);
      }
    },
    permissions() {
      return 'display=' + (env.DISPLAY || '—') + ', xdotool=' + (xdotoolAvailable() ? 'ok' : 'missing') + ', wayland=' + (env.WAYLAND_DISPLAY ? 'yes' : 'no');
    }
  };
  const sandbox = {
    cua,
    console: {
      log: (...items) => { if (logs.length < 200) logs.push(items.map((x) => typeof x === 'string' ? x : JSON.stringify(x)).join(' ')); }
    },
    JSON, Math, Date, String, Number, Boolean, Array, Object
  };
  let result;
  let failure = null;
  try {
    result = vm.runInNewContext(workerData.code, sandbox, { timeout: workerData.timeoutMs });
  } catch (error) {
    failure = formatError(error);
  }
  let text = '';
  if (result !== undefined && result !== null) {
    if (typeof result === 'string') text = result;
    else { try { text = JSON.stringify(result); } catch { text = String(result); } }
  }
  parentPort.postMessage({
    logs,
    failure,
    text: truncateLocal(text, 8000),
    permissions: cua.permissions()
  });
}

function runCuaWorker(payload, signal) {
  return new Promise((resolve, reject) => {
    if (signal && signal.aborted) {
      const error = new Error('Запрос отменён пользователем.');
      error.name = 'AbortError';
      reject(error);
      return;
    }
    const worker = new Worker(`(${cuaWorkerMain.toString()})();`, { eval: true, workerData: payload });
    let settled = false;
    let timer = null;
    const cleanup = () => {
      if (timer) { clearTimeout(timer); timer = null; }
      if (signal) signal.removeEventListener('abort', onAbort);
    };
    const settle = (fn, value) => {
      if (settled) return;
      settled = true;
      cleanup();
      fn(value);
    };
    const onAbort = () => {
      try { worker.terminate(); } catch {}
      const error = new Error('Запрос отменён пользователем.');
      error.name = 'AbortError';
      settle(reject, error);
    };
    if (signal) signal.addEventListener('abort', onAbort, { once: true });
    timer = setTimeout(() => {
      try { worker.terminate(); } catch {}
      settle(reject, new Error('Computer Use не завершился вовремя.'));
    }, payload.timeoutMs + 5000);
    timer.unref?.();
    worker.once('message', (message) => {
      try { worker.terminate(); } catch {}
      settle(resolve, message);
    });
    worker.once('error', (error) => settle(reject, error));
    worker.once('exit', (code) => {
      if (!settled) settle(reject, new Error('Computer Use завершился без результата (код ' + code + ').'));
    });
  });
}

define({
  name: 'cua_run_code',
  plugin: 'computerUse',
  description: 'Computer Use: run JavaScript with a global cua object (windows, screenshot, click, type, key, scroll, move) using X11 tools on Linux.',
  schema: schema('cua_run_code', 'Run Computer Use JavaScript with cua.* helpers.', {
    code: { type: 'string' },
    description: { type: 'string' },
    timeoutMs: { type: 'number' }
  }, ['code']),
  async handler(args, ctx) {
    const code = requireString(args, 'code', 'Не указан code (JavaScript для Computer Use).');
    const timeoutMs = Math.min(60000, Math.max(100, Number(args.timeoutMs) || 15000));
    const cuaDir = ctx.store ? path.join(ctx.store.mediaDir, 'cua') : path.join(os.tmpdir(), 'MelonHarness-CUA');
    const message = await runCuaWorker({
      code,
      timeoutMs,
      cuaDir,
      env: { ...process.env, DISPLAY: process.env.DISPLAY || ':0' }
    }, ctx.signal);
    const lines = [];
    if (Array.isArray(message.logs) && message.logs.length) lines.push('console:\n' + message.logs.join('\n'));
    if (message.failure) lines.push('Ошибка: ' + message.failure);
    lines.push('Результат: ' + (message.text ? truncate(message.text, 8000) : '(пусто)'));
    lines.push('Права: ' + message.permissions);
    return ok(lines.join('\n'));
  }
});

// MARK: - Team tasks, schedules, goals

function loadTeamTasks(ctx) {
  return ctx.store.readTeam().map((task) => ({
    id: task.id || 'task-' + uuid().slice(0, 6),
    title: task.title || task.subject || '',
    detail: task.detail || task.description || '',
    status: task.status || 'pending',
    owner: task.owner || '',
    blockedBy: Array.isArray(task.blockedBy) ? task.blockedBy : [],
    writeScopes: Array.isArray(task.writeScopes) ? task.writeScopes : [],
    revision: Number(task.revision) || 1,
    createdAt: task.createdAt || new Date().toISOString(),
    updatedAt: task.updatedAt || new Date().toISOString()
  }));
}

function saveTeamTasks(ctx, tasks) {
  ctx.store.saveTeam(tasks);
  if (ctx.onEvent) ctx.onEvent({ type: 'threads:changed' });
}

function formatTeamTask(task) {
  return `- ${task.id} · ${task.status} · исполнитель: ${task.owner || '—'} · «${task.title}»` + (task.revision ? ` · rev ${task.revision}` : '') + (task.blockedBy && task.blockedBy.length ? ` · blocked_by: ${task.blockedBy.join(', ')}` : '') + (task.writeScopes && task.writeScopes.length ? ` · scopes: ${task.writeScopes.join(', ')}` : '') + (task.detail ? '\n  ' + truncate(task.detail, 300) : '');
}

define({
  name: 'team_tasks',
  hidden: true,
  plugin: 'subagents',
  mutating: false,
  description: 'Shared team task board: list, create, update, claim.',
  schema: schema('team_tasks', 'Manage the shared team task board.', {
    action: { type: 'string', description: 'list, create, update, claim' },
    id: { type: 'string' },
    title: { type: 'string' },
    description: { type: 'string' },
    owner: { type: 'string' },
    status: { type: 'string' }
  }, ['action']),
  handler(args, ctx) {
    const action = String(args.action || '').toLowerCase();
    if (['create', 'update', 'claim'].includes(action)) {
      if ((ctx.accessMode || ctx.state.config.accessMode || 'workspaceWrite') === 'readOnly') {
        throw new Error('Режим «Только чтение» не разрешает менять общие задачи (create/update/claim).');
      }
      if (ctx.planModePending) throw new Error('Plan Mode: план ещё не утверждён — нельзя менять общие задачи.');
    }
    const tasks = loadTeamTasks(ctx);
    if (action === 'list') {
      const filtered = args.status ? tasks.filter((t) => t.status === String(args.status).toLowerCase()) : tasks;
      return ok(filtered.length ? filtered.map(formatTeamTask).join('\n') : 'Общие задачи: подходящих задач нет.');
    }
    if (action === 'create') {
      const title = String(args.title || args.subject || '').trim();
      if (!title) throw new Error('Не указан title задачи.');
      const task = {
        id: 'task-' + uuid().slice(0, 6).toLowerCase(),
        title: truncate(title, 200),
        detail: String(args.description || args.detail || '').trim(),
        status: ['pending', 'in_progress', 'completed'].includes(args.status) ? args.status : 'pending',
        owner: String(args.owner || '').trim(),
        createdAt: new Date().toISOString(),
        updatedAt: new Date().toISOString()
      };
      tasks.push(task);
      saveTeamTasks(ctx, tasks);
      return ok(`Создана задача ${task.id} · ${task.status} · «${task.title}»`);
    }
    const id = String(args.id || '').trim();
    const index = tasks.findIndex((t) => t.id === id);
    if (index === -1) throw new Error(`Задача «${id || '?'}» не найдена.`);
    const task = { ...tasks[index], updatedAt: new Date().toISOString() };
    if (action === 'claim') {
      task.owner = String(args.owner || 'agent').trim();
      task.status = 'in_progress';
    } else if (action === 'update') {
      if (args.title) task.title = String(args.title).trim();
      if (args.description) task.detail = String(args.description).trim();
      if (args.owner != null) task.owner = String(args.owner).trim();
      if (args.status) {
        if (!['pending', 'in_progress', 'completed'].includes(args.status)) throw new Error('Неизвестный статус «' + args.status + '».');
        task.status = args.status;
      }
    } else {
      throw new Error('Неизвестное действие team_tasks: ' + action);
    }
    tasks[index] = task;
    saveTeamTasks(ctx, tasks);
    return ok(formatTeamTask(task));
  }
});

define({
  name: 'team_task_create',
  plugin: 'subagents',
  mutating: true,
  description: 'Create a task on the shared board.',
  schema: schema('team_task_create', 'Create a team task.', {
    subject: { type: 'string' }, description: { type: 'string' },
    blocked_by: { type: 'array', items: { type: 'string' } },
    write_scopes: { type: 'array', items: { type: 'string' } },
    owner: { type: 'string' }
  }, ['subject', 'description']),
  handler(args, ctx) {
    const title = String(args.subject || '').trim();
    if (!title) throw new Error('Не указан subject задачи.');
    const tasks = loadTeamTasks(ctx);
    const task = {
      id: 'task-' + uuid().slice(0, 6).toLowerCase(),
      title: truncate(title, 200),
      detail: String(args.description || '').trim(),
      status: 'pending',
      owner: String(args.owner || '').trim(),
      blockedBy: Array.isArray(args.blocked_by) ? args.blocked_by.map(String) : [],
      writeScopes: Array.isArray(args.write_scopes) ? args.write_scopes.map(String) : [],
      revision: 1,
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString()
    };
    tasks.push(task);
    saveTeamTasks(ctx, tasks);
    return ok(formatTeamTask(task) + ` · revision ${task.revision}`);
  }
});

define({
  name: 'team_task_get',
  plugin: 'subagents',
  description: 'Get a task from the shared board by id.',
  schema: schema('team_task_get', 'Get a team task.', { task_id: { type: 'string' } }, ['task_id']),
  handler(args, ctx) {
    const id = requireString(args, 'task_id', 'Не указан task_id.');
    const task = loadTeamTasks(ctx).find((t) => t.id === id);
    if (!task) throw new Error(`Задача «${id}» не найдена.`);
    return ok(formatTeamTask(task));
  }
});

define({
  name: 'team_task_list',
  plugin: 'subagents',
  description: 'List tasks from the shared board.',
  schema: schema('team_task_list', 'List team tasks.', {
    status: { type: 'string' }, owner: { type: 'string' }, limit: { type: 'integer' }
  }, []),
  handler(args, ctx) {
    let tasks = loadTeamTasks(ctx);
    if (args.status) tasks = tasks.filter((t) => t.status === String(args.status).toLowerCase());
    if (args.owner) tasks = tasks.filter((t) => t.owner.toLowerCase() === String(args.owner).toLowerCase());
    const limit = Math.max(1, Math.min(200, intArg(args, 'limit', 50)));
    const shown = tasks.slice(0, limit);
    return ok(shown.length ? `Общие задачи (${shown.length} из ${tasks.length}):\n` + shown.map(formatTeamTask).join('\n') : 'Общие задачи: подходящих задач нет.');
  }
});

define({
  name: 'team_task_update',
  plugin: 'subagents',
  mutating: true,
  description: 'Update, claim, complete, reopen or delete a team task.',
  schema: schema('team_task_update', 'Update a team task.', {
    task_id: { type: 'string' }, expected_revision: { type: 'integer' }, action: { type: 'string', enum: ['claim', 'release', 'edit', 'set_dependencies', 'complete', 'reopen', 'reassign', 'delete'] },
    owner: { type: 'string' }, title: { type: 'string' }, subject: { type: 'string' }, description: { type: 'string' }, status: { type: 'string' },
    blocked_by: { type: 'array', items: { type: 'string' } }, write_scopes: { type: 'array', items: { type: 'string' } }
  }, ['task_id', 'action']),
  handler(args, ctx) {
    const id = requireString(args, 'task_id', 'Не указан task_id.');
    const action = requireString(args, 'action', 'Не указан action.').toLowerCase();
    const tasks = loadTeamTasks(ctx);
    const index = tasks.findIndex((t) => t.id === id);
    if (index === -1) throw new Error(`Задача «${id}» не найдена.`);
    if (args.expected_revision != null && Number(args.expected_revision) !== (Number(tasks[index].revision) || 1)) {
      throw new Error(`team_conflict: ревизия задачи ${id} = ${tasks[index].revision}, ожидалась ${args.expected_revision}.`);
    }
    if (action === 'delete') {
      tasks.splice(index, 1);
      saveTeamTasks(ctx, tasks);
      return ok(`Задача ${id} удалена.`);
    }
    const task = { ...tasks[index], updatedAt: new Date().toISOString() };
    if (action === 'claim') { task.owner = String(args.owner || 'agent'); task.status = 'in_progress'; }
    else if (action === 'complete') task.status = 'completed';
    else if (action === 'reopen') { task.status = 'pending'; }
    else if (action === 'release') { task.owner = ''; task.status = 'pending'; }
    else if (action === 'reassign') { task.owner = String(args.owner || ''); }
    else if (action === 'set_dependencies') { task.blockedBy = Array.isArray(args.blocked_by) ? args.blocked_by.map(String) : []; }
    else if (action === 'update' || action === 'edit') {
      if (args.title || args.subject) task.title = String(args.title || args.subject).trim();
      if (args.description != null) task.detail = String(args.description).trim();
      if (args.owner != null) task.owner = String(args.owner).trim();
      if (args.blocked_by != null && Array.isArray(args.blocked_by)) task.blockedBy = args.blocked_by.map(String);
      if (args.write_scopes != null && Array.isArray(args.write_scopes)) task.writeScopes = args.write_scopes.map(String);
      if (args.status) task.status = ['pending', 'in_progress', 'completed'].includes(args.status) ? args.status : task.status;
    } else throw new Error('Неизвестное действие team_task_update: ' + action);
    task.revision = (Number(task.revision) || 1) + 1;
    tasks[index] = task;
    saveTeamTasks(ctx, tasks);
    return ok(formatTeamTask(task) + ` · revision ${task.revision}`);
  }
});

function formatSchedule(item) {
  return `- ${item.id} · «${item.title}» · каждые ${item.everyMinutes} мин · ${item.enabled ? 'включено' : 'выключено'} · следующее: ${item.nextRunAt}\n  промпт: ${truncate(item.prompt, 300)}`;
}

define({
  name: 'schedule_list',
  plugin: 'todo',
  description: 'List interval schedules.',
  schema: schema('schedule_list', 'List interval schedules.', {}, []),
  handler(args, ctx) {
    const items = ctx.store.readSchedules();
    return ok(items.length ? items.map(formatSchedule).join('\n') : 'Расписаний нет.');
  }
});

define({
  name: 'schedule_create',
  plugin: 'todo',
  mutating: true,
  description: 'Create an interval schedule that sends a prompt to a new chat.',
  schema: schema('schedule_create', 'Create an interval schedule.', {
    title: { type: 'string' }, prompt: { type: 'string' }, every_minutes: { type: 'integer' },
    rrule: { type: 'string' }, target: { type: 'string', enum: ['this_session', 'new_once', 'new'] },
    project_id: { type: 'string' }, enabled: { type: 'boolean' }
  }, ['title', 'prompt']),
  handler(args, ctx) {
    const title = requireString(args, 'title', 'Не указан title расписания.');
    const prompt = requireString(args, 'prompt', 'Не указан prompt расписания.');
    let every = null;
    if (args.every_minutes != null || args.everyMinutes != null) {
      every = clampMinutes(intArg(args, 'every_minutes', intArg(args, 'everyMinutes', 60)));
    } else if (args.rrule) {
      const upper = String(args.rrule).toUpperCase();
      const intervalMatch = upper.match(/INTERVAL=(\d+)/);
      const interval = intervalMatch ? Math.max(1, parseInt(intervalMatch[1], 10)) : 1;
      if (upper.includes('FREQ=MINUTELY')) every = interval;
      else if (upper.includes('FREQ=HOURLY')) every = interval * 60;
      else if (upper.includes('FREQ=WEEKLY')) every = interval * 10080;
      else if (upper.includes('FREQ=MONTHLY')) every = Math.min(10080, interval * 43200);
      else every = interval * 1440;
      every = clampMinutes(every);
    } else {
      throw new Error('Не указано every_minutes или rrule (1–10080 минут).');
    }
    const now = new Date();
    let projectID = null;
    const rawProject = args.project_id != null ? String(args.project_id).trim() : '';
    if (rawProject) {
      const lowerProject = rawProject.toLowerCase();
      if (!['default', 'workspace', 'рабочая область', 'рабочая область по умолчанию'].includes(lowerProject)) {
        const found = (ctx.state.projects || []).find((p) => p.id.toLowerCase() === lowerProject || String(p.name || '').toLowerCase() === lowerProject);
        if (!found) throw new Error(`Проект «${rawProject}» не найден. Список: list_workspace.`);
        projectID = found.id;
      }
    } else if (ctx.thread && ctx.thread.projectID) {
      projectID = ctx.thread.projectID;
    }
    const item = {
      id: 'sched-' + uuid().slice(0, 8).toLowerCase(),
      title, prompt, everyMinutes: every,
      rrule: args.rrule ? String(args.rrule) : null,
      target: args.target ? String(args.target) : 'new',
      projectID,
      enabled: boolArg(args, 'enabled', true),
      createdAt: now.toISOString(),
      lastRunAt: null,
      nextRunAt: new Date(now.getTime() + every * 60000).toISOString()
    };
    const items = ctx.store.readSchedules();
    items.push(item);
    ctx.store.saveSchedules(items);
    return ok(`Расписание создано: ${item.id} · «${title}» · каждые ${every} мин\n${formatSchedule(item)}`);
  }
});

function clampMinutes(value) {
  const n = Number(value) || 60;
  return Math.min(10080, Math.max(1, Math.trunc(n)));
}

define({
  name: 'schedule_delete',
  hidden: true,
  plugin: 'todo',
  mutating: true,
  description: 'Delete a schedule.',
  schema: schema('schedule_delete', 'Delete a schedule.', { id: { type: 'string' } }, ['id']),
  handler(args, ctx) {
    const id = requireString(args, 'id', 'Не указан id расписания.');
    const items = ctx.store.readSchedules();
    const index = items.findIndex((item) => item.id === id);
    if (index === -1) throw new Error(`Расписание «${id}» не найдено.`);
    const removed = items.splice(index, 1)[0];
    ctx.store.saveSchedules(items);
    return ok(`Расписание ${removed.id} «${removed.title}» удалено.`);
  }
});

define({
  name: 'schedule_view',
  plugin: 'todo',
  description: 'View a schedule.',
  schema: schema('schedule_view', 'View a schedule by id.', { id: { type: 'string' } }, ['id']),
  handler(args, ctx) {
    const id = requireString(args, 'id', 'Не указан id расписания.');
    const item = ctx.store.readSchedules().find((s) => s.id === id);
    if (!item) throw new Error(`Расписание «${id}» не найдено.`);
    return ok(formatSchedule(item));
  }
});

define({
  name: 'schedule_edit',
  plugin: 'todo',
  mutating: true,
  description: 'Update, pause, resume or delete a schedule.',
  schema: schema('schedule_edit', 'Edit a schedule.', {
    id: { type: 'string' }, action: { type: 'string' }, title: { type: 'string' },
    prompt: { type: 'string' }, every_minutes: { type: 'integer' }, rrule: { type: 'string' }, enabled: { type: 'boolean' }
  }, ['id']),
  handler(args, ctx) {
    const id = requireString(args, 'id', 'Не указан id расписания.');
    const items = ctx.store.readSchedules();
    const index = items.findIndex((s) => s.id === id);
    if (index === -1) throw new Error(`Расписание «${id}» не найдено.`);
    const action = String(args.action || '').toLowerCase();
    if (action === 'delete') {
      items.splice(index, 1);
      ctx.store.saveSchedules(items);
      return ok(`Расписание ${id} удалено.`);
    }
    const item = { ...items[index] };
    if (args.title) item.title = String(args.title).trim();
    if (args.prompt) item.prompt = String(args.prompt).trim();
    let every = intArg(args, 'every_minutes', 0);
    if (!every && args.rrule) {
      const upper = String(args.rrule).toUpperCase();
      const match = upper.match(/INTERVAL=(\d+)/);
      if (match) every = parseInt(match[1], 10) * (upper.includes('HOURLY') ? 60 : 1);
    }
    if (every > 0) { item.everyMinutes = clampMinutes(every); item.nextRunAt = new Date(Date.now() + item.everyMinutes * 60000).toISOString(); }
    if (action === 'pause') item.enabled = false;
    else if (action === 'resume') item.enabled = true;
    else if (args.enabled != null) item.enabled = boolArg(args, 'enabled', item.enabled);
    items[index] = item;
    ctx.store.saveSchedules(items);
    return ok(formatSchedule(item));
  }
});

define({
  name: 'create_goal',
  plugin: 'todo',
  mutating: true,
  description: 'Create a persisted goal for the current chat.',
  schema: schema('create_goal', 'Set a goal for the current chat.', {
    objective: { type: 'string' }, max_goal_rounds: { type: 'number' }
  }, ['objective']),
  handler(args, ctx) {
    const goal = String(args.objective || args.text || args.goal || '').trim();
    if (!goal) throw new Error('Не указана цель.');
    if (ctx.thread) {
      ctx.thread.goal = goal;
      ctx.thread.goalDone = false;
      ctx.thread.goalId = ctx.thread.goalId || ('goal-' + uuid().slice(0, 8));
      ctx.thread.goalRevision = (Number(ctx.thread.goalRevision) || 0) + 1;
      if (Number(args.max_goal_rounds) > 0) ctx.thread.maxGoalRounds = Math.trunc(Number(args.max_goal_rounds));
      if (ctx.save) ctx.save();
      if (ctx.onEvent) ctx.onEvent({ type: 'threads:changed' });
    }
    return ok(`Цель создана: ${goal} · id ${ctx.thread ? ctx.thread.goalId : '—'} · ревизия ${ctx.thread ? ctx.thread.goalRevision : 1}`);
  }
});

define({
  name: 'get_goal',
  plugin: 'todo',
  description: 'Read the current chat goal.',
  schema: schema('get_goal', 'Get the current goal.', {}, []),
  handler(args, ctx) {
    if (!ctx.thread || !ctx.thread.goal) return ok('Цель не задана.');
    return ok(`Цель${ctx.thread.goalDone ? ' (выполнена)' : ''}: ${ctx.thread.goal}\nid: ${ctx.thread.goalId || '—'} · revision: ${Number(ctx.thread.goalRevision) || 1}`);
  }
});

define({
  name: 'update_goal',
  plugin: 'todo',
  mutating: true,
  description: 'Update the current goal.',
  schema: schema('update_goal', 'Update the current goal.', {
    goal_id: { type: 'string' }, revision: { type: 'number' }, action: { type: 'string', enum: ['edit', 'pause', 'resume', 'complete', 'blocked'] },
    objective: { type: 'string' }, max_goal_rounds: { type: 'number' }, blocked_reason: { type: 'string' }
  }, ['action']),
  handler(args, ctx) {
    if (!ctx.thread) throw new Error('Нет активного чата.');
    if (!ctx.thread.goal) throw new Error('Цель не задана. Создайте её через create_goal.');
    if (args.goal_id && ctx.thread.goalId && args.goal_id !== ctx.thread.goalId) throw new Error('Неизвестный goal_id.');
    if (args.revision != null && Number(args.revision) !== (Number(ctx.thread.goalRevision) || 1)) throw new Error('Ревизия цели устарела: сначала вызовите get_goal.');
    const action = String(args.action || '').toLowerCase();
    if (action === 'complete' || action === 'done') { ctx.thread.goalDone = true; ctx.thread.goalBlocked = null; }
    else if (action === 'reopen' || action === 'clear' || action === 'resume') { ctx.thread.goalDone = false; ctx.thread.goalBlocked = null; }
    else if (action === 'pause') { ctx.thread.goalPaused = true; }
    else if (action === 'blocked') {
      ctx.thread.goalBlocked = String(args.blocked_reason || 'Причина не указана').trim();
      ctx.thread.goalDone = false;
    } else if ((action === 'edit' || action === 'update') && args.objective) {
      ctx.thread.goal = String(args.objective).trim();
      ctx.thread.goalDone = false;
      if (Number(args.max_goal_rounds) > 0) ctx.thread.maxGoalRounds = Math.trunc(Number(args.max_goal_rounds));
    } else if (!['update'].includes(action)) throw new Error('Неизвестное действие update_goal: ' + action);
    ctx.thread.goalRevision = (Number(ctx.thread.goalRevision) || 1) + 1;
    if (ctx.save) ctx.save();
    if (ctx.onEvent) ctx.onEvent({ type: 'threads:changed' });
    return ok(`Цель обновлена (${action}) · revision ${ctx.thread.goalRevision}.` + (ctx.thread.goalBlocked ? ' Блокер: ' + ctx.thread.goalBlocked : ''));
  }
});

// MARK: - Local IM bridge

function loadIM(ctx) {
  if (!ctx.store) throw new Error('IM-мост недоступен.');
  let root = null;
  try { root = JSON.parse(fs.readFileSync(ctx.store.imFile, 'utf8')); } catch {}
  if (!root || !Array.isArray(root.chats)) {
    root = {
      chats: [{
        id: 'melon',
        title: 'Melon',
        unread: 1,
        updated_at: new Date().toISOString(),
        messages: [{
          id: 'welcome',
          from: 'Melon',
          text: 'Локальный IM-мост Melon Harness. Чаты и сообщения хранятся в im.json в папке данных приложения.',
          at: new Date().toISOString(),
          unread: true
        }]
      }]
    };
    ctx.store.saveIM ? ctx.store.saveIM(root) : fs.writeFileSync(ctx.store.imFile, JSON.stringify(root, null, 2) + '\n', { mode: 0o600 });
  }
  return root;
}

function saveIM(ctx, root) {
  fs.mkdirSync(path.dirname(ctx.store.imFile), { recursive: true });
  fs.writeFileSync(ctx.store.imFile, JSON.stringify(root, null, 2) + '\n', { mode: 0o600 });
  try { fs.chmodSync(ctx.store.imFile, 0o600); } catch {}
}

function imTransportPath(ctx) {
  return ctx.store.imTransportFile || path.join(ctx.store.home, 'im_transport.json');
}

function imTransportStatePath(ctx) {
  return path.join(ctx.store.home, 'im_transport_state.json');
}

function loadIMTransport(ctx, required = true) {
  const file = imTransportPath(ctx);
  if (!fs.existsSync(file)) {
    if (!required) return null;
    throw new Error(`IM-транспорт не настроен: создайте ${file} вида {"type":"telegram","token":"<token>"}.`);
  }
  let raw;
  try { raw = JSON.parse(fs.readFileSync(file, 'utf8')); } catch { throw new Error('im_transport.json повреждён или не JSON-объект.'); }
  if (!raw || typeof raw !== 'object') throw new Error('im_transport.json повреждён или не JSON-объект.');
  const type = String(raw.type || 'telegram').toLowerCase();
  if (type !== 'telegram') throw new Error(`Неизвестный тип IM-транспорта «${type}». Поддерживается: telegram.`);
  const token = String(raw.token || '').trim();
  if (!token) throw new Error('В im_transport.json не указан token.');
  let apiBase = String(raw.api_base || raw.apiBase || 'https://api.telegram.org').trim().replace(/\/+$/, '');
  try { new URL(apiBase); } catch { throw new Error('В im_transport.json некорректный api_base.'); }
  return { type, token, apiBase };
}

async function telegramRequest(config, method, payload = null, timeoutMs = 25000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetch(`${config.apiBase}/bot${config.token}/${method}`, {
      method: payload ? 'POST' : 'GET',
      headers: payload ? { 'Content-Type': 'application/json' } : undefined,
      body: payload ? JSON.stringify(payload) : undefined,
      signal: controller.signal
    });
    const text = await response.text();
    let data = null;
    try { data = JSON.parse(text); } catch {}
    if (!response.ok) throw new Error(`Telegram HTTP ${response.status}`);
    if (!data || data.ok !== true) throw new Error('Telegram отклонил запрос: ' + truncate(String(data && data.description || 'ok=false'), 200));
    return data;
  } catch (error) {
    if (error && error.name === 'AbortError') throw new Error(`Telegram не ответил за ${Math.round(timeoutMs / 1000)} с.`);
    const message = formatError(error).split(config.token).join('<token>');
    throw new Error('Ошибка транспорта Telegram: ' + message);
  } finally {
    clearTimeout(timer);
  }
}

async function telegramRequestForm(config, method, form, timeoutMs = 40000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetch(`${config.apiBase}/bot${config.token}/${method}`, {
      method: 'POST',
      body: form,
      signal: controller.signal
    });
    const data = await response.json().catch(() => null);
    if (!response.ok || !data || data.ok !== true) {
      throw new Error('Telegram отклонил запрос: ' + truncate(String(data && data.description || `HTTP ${response.status}`), 200));
    }
    return data;
  } catch (error) {
    const message = formatError(error).split(config.token).join('<token>');
    throw new Error('Ошибка транспорта Telegram: ' + message);
  } finally {
    clearTimeout(timer);
  }
}

function upsertTelegramIncoming(ctx, root, externalID, title, text, messageID, at) {
  const external = String(externalID || '').trim();
  if (!external) return false;
  let chat = root.chats.find((c) => String(c.transport || '').toLowerCase() === 'telegram' && String(c.external_id || '') === external);
  if (!chat) {
    chat = {
      id: 'telegram-' + external.replace(/[^A-Za-z0-9_-]/g, '_'),
      title: title || 'Telegram ' + external,
      transport: 'telegram',
      external_id: external,
      unread: 0,
      updated_at: at,
      messages: []
    };
    root.chats.push(chat);
  }
  chat.messages = Array.isArray(chat.messages) ? chat.messages : [];
  const id = 'tg-' + external + '-' + messageID;
  if (chat.messages.some((m) => m.id === id || (m.external_message_id && String(m.external_message_id) === String(messageID)))) return false;
  chat.messages.push({
    id,
    from: title || 'Telegram',
    text: String(text || ''),
    at,
    unread: true,
    external_message_id: String(messageID)
  });
  chat.unread = Number(chat.unread || 0) + 1;
  chat.updated_at = at;
  return true;
}

async function syncTelegramIM(ctx, limit) {
  const config = loadIMTransport(ctx);
  const stateFile = imTransportStatePath(ctx);
  let lastUpdateID = 0;
  try {
    const state = JSON.parse(fs.readFileSync(stateFile, 'utf8'));
    if (state && Number.isFinite(Number(state.last_update_id))) lastUpdateID = Number(state.last_update_id);
  } catch {}
  const root = loadIM(ctx);
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 25000);
  let data;
  try {
    const url = `${config.apiBase}/bot${config.token}/getUpdates?offset=${lastUpdateID + 1}&timeout=0&limit=${Math.max(1, Math.min(100, limit))}`;
    const response = await fetch(url, { signal: controller.signal });
    if (!response.ok) throw new Error('Telegram HTTP ' + response.status);
    data = await response.json();
  } catch (error) {
    if (error && error.name === 'AbortError') throw new Error('Telegram не ответил вовремя.');
    throw new Error('Ошибка транспорта Telegram: ' + formatError(error).split(config.token).join('<token>'));
  } finally {
    clearTimeout(timer);
  }
  if (!data || data.ok !== true) throw new Error('Telegram отклонил запрос: ' + truncate(String(data && data.description || 'ok=false'), 200));
  const updates = Array.isArray(data.result) ? data.result : [];
  let added = 0;
  let skipped = 0;
  let newest = lastUpdateID;
  for (const update of updates) {
    if (Number.isFinite(Number(update.update_id)) && Number(update.update_id) > newest) newest = Number(update.update_id);
    const message = update.message || update.channel_post || null;
    if (!message) { skipped++; continue; }
    const chat = message.chat || {};
    const from = message.from || {};
    const external = chat.id != null ? String(chat.id) : '';
    const title = chat.title || from.username || from.first_name || ('Telegram ' + external);
    const text = message.text || message.caption || '';
    const messageID = message.message_id != null ? String(message.message_id) : uuid().slice(0, 8);
    if (!text || !external) { skipped++; continue; }
    const at = message.date ? new Date(Number(message.date) * 1000).toISOString() : new Date().toISOString();
    if (upsertTelegramIncoming(ctx, root, external, title, text, messageID, at)) added++;
    else skipped++;
  }
  saveIM(ctx, root);
  if (newest > lastUpdateID || !fs.existsSync(stateFile)) {
    try {
      fs.mkdirSync(path.dirname(stateFile), { recursive: true });
      fs.writeFileSync(stateFile, JSON.stringify({ last_update_id: newest }, null, 2) + '\n', { mode: 0o600 });
      try { fs.chmodSync(stateFile, 0o600); } catch {}
    } catch {}
  }
  return `IM-синхронизация Telegram: новых сообщений ${added}, пропущено ${skipped}, обновлений ${updates.length}.`;
}

function findIMChat(root, raw, ctx) {
  const target = String(raw || '').trim().toLowerCase();
  const chat = root.chats.find((c) => String(c.id || '').toLowerCase() === target)
    || root.chats.find((c) => String(c.title || '').toLowerCase() === target);
  if (!chat) throw new Error(`IM-чат «${raw || ''}» не найден.`);
  return chat;
}

define({
  name: 'im_list',
  hidden: true,
  plugin: 'im',
  description: 'List local IM chats.',
  schema: schema('im_list', 'List local IM chats.', {}, []),
  handler(args, ctx) {
    const root = loadIM(ctx);
    const lines = [`IM-чаты (${root.chats.length}):`];
    for (const chat of root.chats) {
      const messages = Array.isArray(chat.messages) ? chat.messages : [];
      const last = messages[messages.length - 1];
      const unread = Number(chat.unread) || messages.filter((m) => m.unread).length;
      lines.push(`- ${chat.id || chat.title} · «${chat.title || chat.id}» · непрочитанных: ${unread}` + (last ? ` · последнее: ${last.from || '?'}: ${truncate(last.text || '', 80)}` : ''));
    }
    return ok(lines.join('\n'));
  }
});

define({
  name: 'im_read',
  plugin: 'im',
  description: 'Read messages of an IM chat.',
  schema: schema('im_read', 'Read messages of an IM chat.', {
    chat_id: { type: 'string' }, chat: { type: 'string' }, limit: { type: 'integer' }
  }, []),
  handler(args, ctx) {
    const root = loadIM(ctx);
    const chat = findIMChat(root, args.chat_id || args.chat || 'melon', ctx);
    const messages = Array.isArray(chat.messages) ? chat.messages : [];
    const limit = Math.max(1, Math.min(200, intArg(args, 'limit', 50)));
    const shown = messages.slice(-limit);
    const unread = Number(chat.unread) || messages.filter((m) => m.unread).length;
    const lines = [`Чат «${chat.title || chat.id}» (${chat.id}) · сообщений: ${messages.length} · непрочитанных: ${unread}`];
    if (!shown.length) lines.push('(сообщений нет)');
    for (const message of shown) {
      lines.push(`[${message.at || '—'}] ${message.from || '?'}: ${truncate(message.text || '', 4000)}${message.unread ? ' · непрочитано' : ''}`);
    }
    return ok(lines.join('\n'));
  }
});

define({
  name: 'im_send',
  plugin: 'im',
  mutating: true,
  description: 'Send a markdown message to an IM chat (local bridge or Telegram transport).',
  schema: schema('im_send', 'Send an IM message.', {
    chat_id: { type: 'string' }, chat: { type: 'string' }, text: { type: 'string' }, thread: { type: 'string' }
  }, ['text']),
  async handler(args, ctx) {
    const text = requireString(args, 'text', 'Пустой текст сообщения.');
    const root = loadIM(ctx);
    const chat = findIMChat(root, args.chat_id || args.chat || 'melon', ctx);
    chat.messages = Array.isArray(chat.messages) ? chat.messages : [];
    const message = { id: 'out-' + uuid().slice(0, 8), from: 'Melon Harness', text, at: new Date().toISOString(), unread: false };
    chat.messages.push(message);
    chat.updated_at = message.at;
    saveIM(ctx, root);
    let remote = '';
    if (String(chat.transport || '').toLowerCase() === 'telegram' && chat.external_id) {
      const config = loadIMTransport(ctx);
      const payload = { chat_id: String(chat.external_id), text };
      if (args.thread) payload.message_thread_id = args.thread;
      const data = await telegramRequest(config, 'sendMessage', payload);
      remote = `Сообщение отправлено в Telegram (chat ${chat.external_id}, message_id ${data.result && data.result.message_id != null ? data.result.message_id : '?'}). `;
    }
    return ok(`${remote}Сообщение отправлено в чат «${chat.title || chat.id}» (${chat.id}) · id: ${message.id}`);
  }
});

define({
  name: 'im_send_file',
  plugin: 'im',
  mutating: true,
  description: 'Publish one local file into an IM chat as a file or image message.',
  schema: schema('im_send_file', 'Send a local file to an IM chat.', {
    chat: { type: 'string' }, chat_id: { type: 'string' }, path: { type: 'string' }, quote: { type: 'string' }
  }, ['path']),
  async handler(args, ctx) {
    const relative = requireString(args, 'path', 'Не указан path файла.');
    const file = resolve(ctx, relative);
    if (!fs.existsSync(file) || !fs.statSync(file).isFile()) throw new Error('Файл не найден: ' + relative);
    const root = loadIM(ctx);
    const chat = findIMChat(root, args.chat_id || args.chat || 'melon', ctx);
    chat.messages = Array.isArray(chat.messages) ? chat.messages : [];
    const safeName = path.basename(file).replace(/[\r\n"\\/]/g, '_');
    const seq = chat.messages.length + 1;
    const mediaSeq = (Number(chat._mediaSeq) || 0) + 1;
    chat._mediaSeq = mediaSeq;
    const mediaID = `${seq}.${mediaSeq}`;
    const ext = fileExtension(file);
    const kind = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'].includes(ext) ? 'image' : (['mp4', 'webm', 'mov'].includes(ext) ? 'video' : (['mp3', 'ogg', 'wav', 'm4a'].includes(ext) ? 'audio' : 'file'));
    const size = fs.statSync(file).size;
    const message = {
      id: 'out-' + uuid().slice(0, 8),
      from: 'Melon Harness',
      text: `[${kind === 'image' ? '图片' : '文件'} #${mediaID} ${safeName}]`,
      at: new Date().toISOString(),
      unread: false,
      ...(args.quote ? { reply_to: String(args.quote) } : {}),
      media: [{ id: mediaID, kind, name: safeName, size, path: file }]
    };
    chat.messages.push(message);
    chat.updated_at = message.at;
    saveIM(ctx, root);
    let remote = '';
    if (String(chat.transport || '').toLowerCase() === 'telegram' && chat.external_id) {
      const config = loadIMTransport(ctx);
      const form = new FormData();
      form.append('chat_id', String(chat.external_id));
      if (args.quote) form.append('reply_to_message_id', String(args.quote).replace(/^#/, ''));
      const buffer = fs.readFileSync(file);
      const blob = new Blob([buffer], { type: kind === 'image' ? 'image/' + (ext === 'jpg' ? 'jpeg' : ext) : 'application/octet-stream' });
      const field = kind === 'image' ? 'photo' : 'document';
      form.append(field, blob, safeName);
      if (kind !== 'image') form.append('caption', safeName);
      const data = await telegramRequestForm(config, kind === 'image' ? 'sendPhoto' : 'sendDocument', form);
      remote = `Файл отправлен в Telegram (message_id ${data.result && data.result.message_id != null ? data.result.message_id : '?'}). `;
    }
    return ok(`${remote}Файл «${safeName}» отправлен в чат «${chat.title || chat.id}» (${chat.id}) · media id: ${mediaID} · ${size} байт`);
  }
});

function findIMMedia(root, chat, mediaID) {
  for (const message of chat.messages || []) {
    for (const media of message.media || []) {
      if (String(media.id) === String(mediaID)) return { message, media };
    }
  }
  throw new Error(`Медиа «${mediaID}» не найдено в чате «${chat.title || chat.id}».`);
}

async function readIMMedia(args, ctx, isImage) {
  const id = requireString(args, 'id', 'Не указан id медиа (например, 12.1).');
  const root = loadIM(ctx);
  const chat = findIMChat(root, args.chat_id || args.chat || 'melon', ctx);
  const { media } = findIMMedia(root, chat, id);
  if (isImage && media.kind && media.kind !== 'image') throw new Error(`Медиа #${id} не является изображением (${media.kind}).`);
  let buffer = null;
  if (media.path && fs.existsSync(media.path)) buffer = fs.readFileSync(media.path);
  else if (media.dataBase64) buffer = Buffer.from(String(media.dataBase64), 'base64');
  else if (media.data && Buffer.isBuffer(media.data)) buffer = media.data;
  if (!buffer) throw new Error(`Файл медиа #${id} недоступен локально (${media.name || 'без имени'}).`);
  const safeName = String(media.name || `media-${id}`).replace(/[^\w.-]+/g, '_').slice(0, 120) || 'media';
  const dir = path.join(workspacePath(ctx), 'im-media');
  fs.mkdirSync(dir, { recursive: true });
  const target = path.join(dir, `${String(id).replace(/[^\w.-]+/g, '_')}-${safeName}`);
  fs.writeFileSync(target, buffer);
  const rel = displayPath(ctx, target);
  return ok(`${isImage ? 'Изображение' : 'Файл'} #${id} сохранён: ${rel} · ${buffer.length} байт` + (isImage ? ` · путь: ${target}` : ''));
}

define({
  name: 'im_read_file',
  plugin: 'im',
  description: 'Save the file of one media label into the workspace and return its path.',
  schema: schema('im_read_file', 'Save IM media file into workspace.', { chat: { type: 'string' }, chat_id: { type: 'string' }, id: { type: 'string' } }, ['id']),
  async handler(args, ctx) {
    return await readIMMedia(args, ctx, false);
  }
});

define({
  name: 'im_read_image',
  plugin: 'im',
  description: 'Read and save the image of one media label into the workspace.',
  schema: schema('im_read_image', 'Read IM media image.', { chat: { type: 'string' }, chat_id: { type: 'string' }, id: { type: 'string' } }, ['id']),
  async handler(args, ctx) {
    return await readIMMedia(args, ctx, true);
  }
});

define({
  name: 'im_sync',
  hidden: true,
  plugin: 'im',
  mutating: true,
  description: 'Pull incoming Telegram updates into im.json.',
  schema: schema('im_sync', 'Sync Telegram IM transport.', { limit: { type: 'integer' } }, []),
  async handler(args, ctx) {
    return ok(await syncTelegramIM(ctx, Math.max(1, Math.min(100, intArg(args, 'limit', 50)))));
  }
});

define({
  name: 'im_mark_read',
  hidden: true,
  plugin: 'im',
  mutating: true,
  description: 'Mark an IM chat as read.',
  schema: schema('im_mark_read', 'Mark an IM chat read.', { chat_id: { type: 'string' }, chat: { type: 'string' } }, []),
  handler(args, ctx) {
    const root = loadIM(ctx);
    const chat = findIMChat(root, args.chat_id || args.chat || 'melon', ctx);
    chat.unread = 0;
    for (const m of chat.messages || []) { m.unread = false; m.is_read = true; }
    saveIM(ctx, root);
    return ok(`Чат «${chat.title || chat.id}» отмечен прочитанным.`);
  }
});

define({
  name: 'im_create',
  hidden: true,
  plugin: 'im',
  mutating: true,
  description: 'Create a local IM chat.',
  schema: schema('im_create', 'Create an IM chat.', { title: { type: 'string' } }, ['title']),
  handler(args, ctx) {
    const title = requireString(args, 'title', 'Пустой заголовок чата.');
    const root = loadIM(ctx);
    const chat = { id: 'chat-' + uuid().slice(0, 6), title, unread: 0, updated_at: new Date().toISOString(), messages: [] };
    root.chats.push(chat);
    saveIM(ctx, root);
    return ok(`IM-чат «${title}» создан · id: ${chat.id}`);
  }
});

define({
  name: 'im_delete',
  hidden: true,
  plugin: 'im',
  mutating: true,
  description: 'Delete a local IM chat.',
  schema: schema('im_delete', 'Delete an IM chat.', { chat_id: { type: 'string' }, chat: { type: 'string' } }, []),
  handler(args, ctx) {
    const root = loadIM(ctx);
    const chat = findIMChat(root, args.chat_id || args.chat || '', ctx);
    if (chat.id === 'melon' && root.chats.length === 1) throw new Error('Нельзя удалить единственный чат.');
    root.chats = root.chats.filter((c) => c !== chat);
    saveIM(ctx, root);
    return ok(`IM-чат «${chat.title || chat.id}» удалён.`);
  }
});

define({
  name: 'im_history',
  plugin: 'im',
  description: 'Read an IM chat history with limits and optional 1-based message sequence bounds (before/after exclusive).',
  schema: schema('im_history', 'Read IM history; before/after are exclusive 1-based message numbers.', {
    chat: { type: 'string' }, chat_id: { type: 'string' }, limit: { type: 'integer' }, before: { type: 'integer' }, after: { type: 'integer' }
  }, []),
  handler(args, ctx) {
    const root = loadIM(ctx);
    const chat = findIMChat(root, args.chat_id || args.chat || 'melon', ctx);
    const all = Array.isArray(chat.messages) ? chat.messages : [];
    const parseBound = (key) => {
      if (args[key] == null) return null;
      const value = Number(args[key]);
      if (!Number.isInteger(value) || value < 0) throw new Error(`${key}: ожидается целое число ≥ 0.`);
      return value;
    };
    const before = parseBound('before');
    const after = parseBound('after');
    const limit = Math.max(1, Math.min(200, intArg(args, 'limit', 50)));
    let indexed = all.map((message, index) => ({ message, seq: index + 1 }));
    if (after != null) indexed = indexed.filter((item) => item.seq > after);
    if (before != null) indexed = indexed.filter((item) => item.seq < before);
    const shown = indexed.slice(-limit);
    const unread = Number(chat.unread) || all.filter((m) => m.unread).length;
    const lines = [`Чат «${chat.title || chat.id}» (${chat.id}) · сообщений: ${all.length} · непрочитанных: ${unread}`];
    if (!shown.length) lines.push('(сообщений нет)');
    for (const { message, seq } of shown) {
      lines.push(`#${seq} [${message.at || '—'}] ${message.from || '?'}: ${truncate(message.text || '', 4000)}${message.unread ? ' · непрочитано' : ''}`);
    }
    return ok(lines.join('\n'));
  }
});

define({
  name: 'im_members',
  plugin: 'im',
  description: 'List members of an IM chat.',
  schema: schema('im_members', 'List IM chat members.', { chat: { type: 'string' }, chat_id: { type: 'string' } }, []),
  handler(args, ctx) {
    const root = loadIM(ctx);
    const chat = findIMChat(root, args.chat_id || args.chat || 'melon', ctx);
    const names = [...new Set((chat.messages || []).map((m) => m.from).filter(Boolean))];
    return ok(names.length ? `Участники «${chat.title || chat.id}»:\n` + names.map((n) => '- ' + n).join('\n') : 'Участников не найдено.');
  }
});

define({
  name: 'im_reply',
  plugin: 'im',
  mutating: true,
  description: 'Reply to a message in an IM chat.',
  schema: schema('im_reply', 'Reply to an IM message.', {
    chat: { type: 'string' }, chat_id: { type: 'string' }, message: { type: 'string' }, text: { type: 'string' }
  }, ['message', 'text']),
  handler(args, ctx) {
    const root = loadIM(ctx);
    const chat = findIMChat(root, args.chat_id || args.chat || 'melon', ctx);
    const target = requireString(args, 'message', 'Не указан message для ответа.');
    const text = requireString(args, 'text', 'Не указан text ответа.');
    const messages = Array.isArray(chat.messages) ? chat.messages : [];
    const idx = messages.findIndex((m) => m.id === target || '#' + (messages.indexOf(m) + 1) === target);
    if (idx === -1) throw new Error('Сообщение «' + target + '» не найдено.');
    const out = { id: 'out-' + uuid().slice(0, 8), from: 'Melon Harness', text, at: new Date().toISOString(), unread: false, reply_to: messages[idx].id || target };
    messages.push(out);
    chat.messages = messages;
    chat.updated_at = out.at;
    saveIM(ctx, root);
    return ok(`Ответ отправлен в «${chat.title || chat.id}» (реплай на ${messages[idx].id || target}).`);
  }
});

// MARK: - Plugin market and inspection

define({
  name: 'plugin_market',
  plugin: 'pluginManager',
  description: 'Read configured plugin market indexes.',
  schema: schema('plugin_market', 'List plugin marketplaces or entries.', {
    action: { type: 'string' }, target: { type: 'string' }, query: { type: 'string' }
  }, ['action']),
  async handler(args, ctx) {
    const action = String(args.action || '').toLowerCase();
    const indexes = (ctx.state.config.pluginMarketIndexes || []).filter(Boolean);
    if (action === 'list_indexes' || action === 'list') {
      if (!args.target || action === 'list_indexes') {
        const target = args.target || indexes[0];
        if (target && action === 'list') {
          const { BundleService } = require('./bundles');
          const entries = await new BundleService(ctx.store).marketplace(target);
          if (!entries.length) return ok('В маркетплейсе нет записей.');
          return ok(`Маркетплейс · ${target} · записей: ${entries.length}\n` + entries.slice(0, 60).map((item) => `- ${item.id || item.name || '?'} · «${item.title || item.name || ''}» · v${item.version || '?'}`).join('\n'));
        }
        return ok('Индексы маркетплейса плагинов:\n' + (indexes.length ? indexes.map((i) => '- ' + i).join('\n') : '(не заданы)'));
      }
    }
    const target = args.target || args.url || indexes[0];
    if (!target) throw new Error('Не задан индекс маркетплейса. Добавьте URL в настройках.');
    const { BundleService } = require('./bundles');
    const entries = await new BundleService(ctx.store).marketplace(target);
    const query = String(args.query || '').toLowerCase();
    const filtered = entries.filter((item) => !query || JSON.stringify(item).toLowerCase().includes(query));
    if (!filtered.length) return ok('В маркетплейсе нет записей' + (query ? ` по запросу «${args.query}»` : '') + '.');
    const lines = filtered.slice(0, 60).map((item) => `- ${item.id || item.name || '?'} · «${item.title || item.name || ''}» · v${item.version || '?'}` + (item.description ? ' — ' + truncate(cleanOneLine(item.description), 100) : '') + (item.downloadURL || item.url ? ' · ' + (item.downloadURL || item.url) : ''));
    return ok(`Маркетплейс · ${target} · записей: ${filtered.length}\n` + lines.join('\n'));
  }
});

define({
  name: 'cordis_inspect',
  plugin: 'pluginManager',
  description: 'Inspect the current Melon Harness runtime.',
  schema: schema('cordis_inspect', 'Inspect runtime state.', {}, []),
  async handler(args, ctx) {
    return await toolByName('plugin_manager').handler({ action: 'inspect' }, ctx);
  }
});

function worktreeGit() {
  return findBinary('git', ['/usr/bin', '/usr/local/bin']) || 'git';
}

function worktreeValidateName(raw) {
  const name = String(raw || '').trim();
  if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,40}$/.test(name)) {
    throw new Error(`Некорректное имя worktree «${raw}»: буквы, цифры, точка, дефис или подчёркивание, до 41 символа.`);
  }
  return name;
}

function worktreeProject(args, ctx) {
  const raw = args && args.project_id != null ? String(args.project_id).trim() : '';
  const projects = ctx.state.projects || [];
  if (raw) {
    const lower = raw.toLowerCase();
    if (['default', 'workspace', 'рабочая область', 'рабочая область по умолчанию'].includes(lower)) {
      return { id: 'default', name: 'Рабочая область по умолчанию', path: ctx.defaultWorkspacePath || workspacePath(ctx) };
    }
    const found = projects.find((p) => p.id.toLowerCase() === lower || String(p.name || '').toLowerCase() === lower);
    if (!found) throw new Error(`Проект «${raw}» не найден. Список: list_workspace.`);
    return found;
  }
  if (ctx.thread && ctx.thread.projectID) {
    const found = projects.find((p) => p.id === ctx.thread.projectID);
    if (found) return found;
  }
  return { id: 'default', name: 'Рабочая область по умолчанию', path: ctx.defaultWorkspacePath || workspacePath(ctx) };
}

function worktreeBaseDir(ctx, project) {
  const safeID = String(project.id || 'default').replace(/[^A-Za-z0-9._-]/g, '_');
  return path.join(ctx.store.home, 'worktrees', safeID);
}

function worktreeIsRepo(dir) {
  return fs.existsSync(path.join(dir, '.git'));
}

async function worktreeGitRun(args, cwd, signal = null) {
  const res = await spawnAsyncCollect(worktreeGit(), args, {
    cwd,
    timeout: 30000,
    env: { ...process.env, GIT_TERMINAL_PROMPT: '0' },
    signal
  });
  const output = String(res.stdout || '') + String(res.stderr || '');
  if (res.error) return { status: -1, output: formatError(res.error) };
  return { status: res.status == null ? -1 : res.status, output: output.trim() };
}

define({
  name: 'enter_worktree',
  plugin: 'changes',
  mutating: true,
  requiresProject: true,
  description: 'Change this session working directory to a git worktree of the checkout; exit_worktree returns.',
  schema: schema('enter_worktree', 'Enter an isolated git worktree.', {
    name: { type: 'string' }, from: { type: 'string' }, branch: { type: 'string' }
  }, []),
  async handler(args, ctx) {
    const project = worktreeProject({}, ctx);
    const root = project.path;
    if (!worktreeIsRepo(root)) throw new Error(`Проект «${project.name}» — не git-репозиторий.`);
    const name = args.name ? worktreeValidateName(args.name) : ('wt-' + uuid().slice(0, 8));
    const baseDir = worktreeBaseDir(ctx, project);
    const dest = path.join(baseDir, name);
    let branch = String(args.branch || '').trim();
    if (!fs.existsSync(dest)) {
      branch = branch || ('melon/' + name);
      const from = String(args.from || '').trim();
      fs.mkdirSync(baseDir, { recursive: true, mode: 0o700 });
      const gitArgs = ['worktree', 'add', '-b', branch, dest];
      if (from) gitArgs.push(from);
      const res = await worktreeGitRun(gitArgs, root, ctx.signal);
      if (res.status !== 0) throw new Error('git worktree add: ' + truncate(res.output, 600));
    }
    if (ctx.thread) {
      ctx.thread.worktreePath = dest;
      ctx.thread.worktreeRoot = root;
      if (ctx.save) ctx.save();
    }
    return ok(`Чат переведён в worktree «${name}»${branch ? ' · ветка ' + branch : ''} · путь: ${dest}`);
  }
});

define({
  name: 'exit_worktree',
  plugin: 'changes',
  mutating: true,
  requiresProject: true,
  description: 'Return this session from the worktree to the original checkout.',
  schema: schema('exit_worktree', 'Exit the current worktree.', {}, []),
  handler(args, ctx) {
    if (!ctx.thread || !ctx.thread.worktreePath) return ok('Чат уже работает в исходной папке.');
    const left = ctx.thread.worktreePath;
    ctx.thread.worktreePath = null;
    ctx.thread.worktreeRoot = null;
    if (ctx.save) ctx.save();
    return ok('Чат возвращён в исходную папку. Worktree оставлен: ' + left);
  }
});

define({
  name: 'worktree_list',
  hidden: true,
  plugin: 'changes',
  description: 'List git worktrees of a project.',
  schema: schema('worktree_list', 'List worktrees.', { project_id: { type: 'string' } }, []),
  async handler(args, ctx) {
    const project = worktreeProject(args, ctx);
    if (!worktreeIsRepo(project.path)) throw new Error(`Проект «${project.name}» — не git-репозиторий.`);
    const res = await worktreeGitRun(['worktree', 'list', '--porcelain'], project.path, ctx.signal);
    if (res.status !== 0) throw new Error('git worktree list: ' + truncate(res.output, 600));
    const lines = [];
    let current = null;
    const flush = () => {
      if (!current) return;
      lines.push(`- ${current.path} · ветка ${current.detached ? 'detached' : (current.branch || '—')}`);
      current = null;
    };
    for (const line of res.output.split(/\r?\n/)) {
      if (line.startsWith('worktree ')) { flush(); current = { path: line.slice(9), branch: '', detached: false }; }
      else if (current && line.startsWith('branch ')) current.branch = line.slice(7).replace(/^refs\/heads\//, '');
      else if (current && line === 'detached') current.detached = true;
    }
    flush();
    if (!lines.length) return ok(`Worktrees проекта «${project.name}»: нет данных.`);
    return ok(`Worktrees проекта «${project.name}» (${project.path}):\n` + lines.join('\n'));
  }
});

define({
  name: 'worktree_create',
  hidden: true,
  plugin: 'changes',
  mutating: true,
  description: 'Create a git worktree for a project.',
  schema: schema('worktree_create', 'Create a worktree.', {
    name: { type: 'string' }, branch: { type: 'string' }, base: { type: 'string' }, project_id: { type: 'string' }
  }, ['name']),
  async handler(args, ctx) {
    const name = worktreeValidateName(args.name);
    const project = worktreeProject(args, ctx);
    if (!worktreeIsRepo(project.path)) throw new Error(`Проект «${project.name}» — не git-репозиторий.`);
    const baseDir = worktreeBaseDir(ctx, project);
    const target = path.join(baseDir, name);
    if (fs.existsSync(target)) throw new Error(`Worktree «${name}» уже существует: ${target}`);
    const branch = String(args.branch || '').trim() || ('melon/' + name);
    fs.mkdirSync(baseDir, { recursive: true, mode: 0o700 });
    const gitArgs = ['worktree', 'add', '-b', branch, target];
    if (args.base) gitArgs.push(String(args.base));
    const res = await worktreeGitRun(gitArgs, project.path, ctx.signal);
    if (res.status !== 0) throw new Error('git worktree add: ' + truncate(res.output, 700));
    return ok(`Worktree «${name}» создан · ветка ${branch} · путь: ${target}`);
  }
});

define({
  name: 'worktree_remove',
  hidden: true,
  plugin: 'changes',
  mutating: true,
  description: 'Remove a git worktree of a project (fails if dirty).',
  schema: schema('worktree_remove', 'Remove a worktree.', { name: { type: 'string' }, project_id: { type: 'string' } }, ['name']),
  async handler(args, ctx) {
    const name = worktreeValidateName(args.name);
    const project = worktreeProject(args, ctx);
    if (!worktreeIsRepo(project.path)) throw new Error(`Проект «${project.name}» — не git-репозиторий.`);
    const target = path.join(worktreeBaseDir(ctx, project), name);
    if (!fs.existsSync(target)) throw new Error(`Worktree «${name}» не найден. Список: worktree_list.`);
    const res = await worktreeGitRun(['worktree', 'remove', target], project.path, ctx.signal);
    if (res.status !== 0) throw new Error('git worktree remove не удался (возможно, есть незакоммиченные изменения): ' + truncate(res.output, 700));
    await worktreeGitRun(['worktree', 'prune'], project.path, ctx.signal);
    return ok(`Worktree «${name}» удалён: ${target}`);
  }
});

function toolByName(name) {
  const canonical = aliasMap.get(name) || name;
  return toolDefs.find((def) => def.name === canonical);
}

class ToolRegistry {
  constructor(services = {}) {
    this.services = services;
    this.defs = toolDefs;
    this.plugins = PLUGIN_DEFINITIONS;
    this.core = services.core || null;
  }

  resolveName(name) {
    const raw = String(name || '').trim();
    return aliasMap.get(raw) || raw;
  }

  definition(name) {
    const canonical = this.resolveName(name);
    return toolDefs.find((def) => def.name === canonical) || null;
  }

  coreListed(name) {
    return this.core ? this.core.isToolListed(name) : true;
  }

  pluginDefinition(pluginID) {
    if (this.core) {
      const definition = this.core.plugin(pluginID);
      if (definition) return definition;
    }
    return PLUGIN_BY_ID[pluginID] || null;
  }

  pluginEnabled(state, pluginID) {
    if (!pluginID) return true;
    const plugin = this.pluginDefinition(pluginID);
    if (plugin && plugin.required) return true;
    const config = state && state.config ? state.config : {};
    return !(config.disabledPlugins || []).includes(pluginID);
  }

  schemas({ state, thread, accessMode, planModePending, hasProject = true } = {}) {
    const config = state && state.config ? state.config : {};
    if (config.toolsEnabled === false) return [];
    if (thread && thread.chatMode) return [];
    const mode = accessMode || config.accessMode || 'workspaceWrite';
    const pendingPlan = planModePending != null ? planModePending : (!!config.planMode && !(thread && thread.planApproved));
    const out = [];
    const canonicalSet = new Set(CANONICAL_TOOL_NAMES);
    for (const def of toolDefs) {
      if (def.hidden || !canonicalSet.has(def.name)) continue;
      if (!this.coreListed(def.name)) continue;
      if (!this.pluginEnabled(state, def.plugin)) continue;
      if (!hasProject && def.requiresProject) continue;
      if (mode === 'readOnly' && def.mutating) continue;
      if (pendingPlan && def.mutating && def.name !== 'exit_plan_mode') continue;
      out.push(def.schema);
    }
    return out;
  }

  normalizeArgs(canonical, rawName, args) {
    const input = { ...(args || {}) };
    if (rawName === 'list_files' || (canonical === 'glob' && !input.pattern && input.path)) {
      input.pattern = input.pattern || '**/*';
    }
    if (rawName === 'search_files' && !input.pattern && input.query) input.pattern = input.query;
    if (rawName === 'run_command') {
      input.command = input.command || input.cmd;
      if (input.cwd && !input.workdir) input.workdir = input.cwd;
    }
    return input;
  }

  async execute(name, args, ctx) {
    const rawName = String(name || '').trim();
    const canonical = this.resolveName(rawName);
    const def = toolDefs.find((d) => d.name === canonical);
    if (!def) return fail(`Неизвестный инструмент: ${rawName}`);
    const state = ctx.state || {};
    const config = state.config || {};
    if (config.toolsEnabled === false) return fail('Инструменты выключены в настройках.');
    if (!this.coreListed(canonical)) return fail(`Инструмент «${canonical}» не описан текущим манифестом ядра.`);
    if (!this.pluginEnabled(state, def.plugin)) return fail(`Плагин «${def.plugin}» выключен. Включите его в «Настройки → Плагины».`);
    const mode = ctx.accessMode || config.accessMode || 'workspaceWrite';
    if (mode === 'readOnly' && def.mutating) return fail(`Режим «Только чтение» не разрешает изменяющий инструмент ${canonical}.`);
    const planPending = !!ctx.planModePending;
    if (planPending && def.mutating && canonical !== 'exit_plan_mode') {
      return fail(`Plan Mode: план ещё не утверждён — нельзя менять файлы и состояние (${canonical}) до кнопки «Утвердить план».`);
    }
    const normalizedArgs = this.normalizeArgs(canonical, rawName, args);
    ctx.callToolSync = (innerName, innerArgs) => this.executeSync(innerName, innerArgs || {}, ctx);
    try {
      const result = await def.handler(normalizedArgs, ctx);
      if (typeof result === 'string') return ok(result);
      if (!result || typeof result !== 'object') return ok(String(result ?? ''));
      return { content: String(result.content ?? ''), isError: !!result.isError, summary: result.summary || '' };
    } catch (error) {
      return fail('Ошибка: ' + formatError(error));
    }
  }

  executeSync(name, args, ctx) {
    const rawName = String(name || '').trim();
    const canonical = this.resolveName(rawName);
    const def = toolDefs.find((d) => d.name === canonical);
    if (!def) return fail(`Неизвестный инструмент: ${rawName}`);
    const state = ctx.state || {};
    const config = state.config || {};
    if (config.toolsEnabled === false) return fail('Инструменты выключены в настройках.');
    if (!this.coreListed(canonical)) return fail(`Инструмент «${canonical}» не описан текущим манифестом ядра.`);
    if (!this.pluginEnabled(state, def.plugin)) return fail(`Плагин «${def.plugin}» выключен. Включите его в «Настройки → Плагины».`);
    const mode = ctx.accessMode || config.accessMode || 'workspaceWrite';
    if (mode === 'readOnly' && def.mutating) return fail(`Режим «Только чтение» не разрешает изменяющий инструмент ${canonical}.`);
    const planPending = !!ctx.planModePending;
    if (planPending && def.mutating && canonical !== 'exit_plan_mode') {
      return fail(`Plan Mode: план ещё не утверждён — нельзя менять файлы и состояние (${canonical}) до кнопки «Утвердить план».`);
    }
    const depth = Number(ctx.__syncToolDepth) || 0;
    if (depth >= 8) return fail('Слишком глубокая вложенность вызовов инструментов (максимум 8).');
    if (def.async) return fail(`Инструмент ${canonical} асинхронный и недоступен внутри run_code; используйте его напрямую.`);
    const normalizedArgs = this.normalizeArgs(canonical, rawName, args);
    ctx.__syncToolDepth = depth + 1;
    try {
      const result = def.handler(normalizedArgs, ctx);
      if (result && typeof result.then === 'function') {
        result.catch(() => {});
        return fail(`Инструмент ${canonical} асинхронный и недоступен внутри run_code; используйте его напрямую.`);
      }
      if (typeof result === 'string') return ok(result);
      if (!result || typeof result !== 'object') return ok(String(result ?? ''));
      return { content: String(result.content ?? ''), isError: !!result.isError, summary: result.summary || '' };
    } catch (error) {
      return fail('Ошибка: ' + formatError(error));
    } finally {
      ctx.__syncToolDepth = depth;
    }
  }
}

module.exports = {
  ToolRegistry, JobManager, PLUGIN_DEFINITIONS, toolDefs, PLUGIN_INFO: PLUGIN_DEFINITIONS,
  CANONICAL_TOOL_NAMES, LEGACY_TOOL_NAMES
};
