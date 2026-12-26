'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const { readJSON, writeJSON, writeText, ensureDir, uuid, normalizeBaseURL } = require('./util');
const { pathToFileURL } = require('url');
const { SecretStore } = require('./secrets');

const APP_VERSION = require('../../package.json').version;

const DEFAULT_MODELS = [
  { id: 'deepseek-v4.1-flash-1214', title: 'DeepSeek v4.1 Flash 1214', owned_by: 'melon' },
  { id: 'deepseek-v4.1-flash', title: 'DeepSeek v4.1 Flash', owned_by: 'melon' },
  { id: 'deepseek-reasoner', title: 'DeepSeek Reasoner', owned_by: 'melon' }
];

function defaultConfig() {
  return {
    baseURL: 'https://api.melon.su/v1',
    apiKey: '',
    selectedModel: 'deepseek-v4.1-flash-1214',
    selectedProviderID: null,
    providers: [],
    accessMode: 'workspaceWrite',
    toolsEnabled: true,
    planMode: false,
    language: 'ru',
    notificationsEnabled: true,
    autoResume: false,
    browserProxy: '',
    maxTokens: 0,
    subagentModel: '',
    subagentProviderID: null,
    reasoningEffort: '',
    defaultRunCommand: '',
    imagesInModel: true,
    contextWindow: 128000,
    maxToolSteps: 32,
    uiScale: 100,
    minimizeToTray: false,
    llmCompact: false,
    promptCache: true,
    modelOptions: {},
    disabledPlugins: [],
    disabledBundles: [],
    pluginMarketIndexes: ['https://melon.su/apps/melon-harness/plugins.json']
  };
}

function defaultState() {
  return {
    version: 1,
    appVersion: APP_VERSION,
    config: defaultConfig(),
    account: null,
    projects: [],
    selectedProjectID: null,
    threads: [],
    selectedThreadID: null,
    subagentRuns: [],
    terminalTabs: [],
    ui: {
      activePane: 'chat',
      rightPanel: null,
      historyVisible: true
    }
  };
}

function normalizeMessage(message) {
  return {
    id: message.id || uuid(),
    role: message.role === 'user' ? 'user' : 'assistant',
    text: typeof message.text === 'string' ? message.text : '',
    reasoning: typeof message.reasoning === 'string' ? message.reasoning : '',
    toolCalls: Array.isArray(message.toolCalls) ? message.toolCalls : [],
    createdAt: message.createdAt || new Date().toISOString(),
    finishedAt: message.finishedAt || null,
    isError: !!message.isError,
    errorNotice: message.errorNotice || null,
    usage: message.usage || null,
    attachments: Array.isArray(message.attachments) ? message.attachments.map(normalizeAttachmentRecord).filter(Boolean) : [],
    round: Number(message.round) || 0
  };
}

function normalizeThread(thread) {
  const messages = Array.isArray(thread.messages) ? thread.messages.map(normalizeMessage) : [];
  for (const message of messages) {
    if (message.role === 'assistant' && !message.finishedAt) {
      message.finishedAt = new Date().toISOString();
      message.isError = true;
      message.errorNotice = message.errorNotice || 'Запрос был прерван (приложение было закрыто).';
    }
  }
  return {
    id: thread.id || uuid(),
    title: typeof thread.title === 'string' && thread.title.trim() ? thread.title : 'Новый чат',
    projectID: thread.projectID || null,
    modelID: thread.modelID || null,
    providerID: thread.providerID || null,
    messages,
    createdAt: thread.createdAt || new Date().toISOString(),
    updatedAt: thread.updatedAt || thread.createdAt || new Date().toISOString(),
    lastReadAt: thread.lastReadAt || null,
    archived: !!thread.archived,
    muted: !!thread.muted,
    markedUnread: !!thread.markedUnread,
    todos: Array.isArray(thread.todos) ? thread.todos : [],
    goal: typeof thread.goal === 'string' ? thread.goal : null,
    goalDone: !!thread.goalDone,
    goalId: thread.goalId || null,
    goalRevision: Number(thread.goalRevision) || 1,
    goalBlocked: thread.goalBlocked || null,
    goalPaused: !!thread.goalPaused,
    maxGoalRounds: Number(thread.maxGoalRounds) || null,
    planApproved: thread.planApproved !== false ? !!thread.planApproved : false,
    chatMode: !!thread.chatMode,
    sideParentID: thread.sideParentID || null,
    worktreePath: thread.worktreePath || null,
    worktreeRoot: thread.worktreeRoot || null,
    compactedCount: Number(thread.compactedCount) || 0,
    summary: typeof thread.summary === 'string' ? thread.summary : null,
    presentedFiles: Array.isArray(thread.presentedFiles) ? thread.presentedFiles : [],
    draftAttachments: Array.isArray(thread.draftAttachments) ? thread.draftAttachments.map(normalizeAttachmentRecord).filter(Boolean) : [],
    queue: Array.isArray(thread.queue) ? thread.queue.filter((item) => item && typeof item.text === 'string').map((item) => ({
      id: item.id || uuid(),
      text: item.text,
      attachments: Array.isArray(item.attachments) ? item.attachments.map(normalizeAttachmentRecord).filter(Boolean) : [],
      createdAt: item.createdAt || new Date().toISOString()
    })) : [],
    draft: typeof thread.draft === 'string' ? thread.draft : ''
  };
}

function normalizeSubagentRun(run) {
  return {
    id: run.id || uuid(),
    parentThreadID: run.parentThreadID || null,
    name: typeof run.name === 'string' ? run.name : '',
    description: typeof run.description === 'string' ? run.description : '',
    prompt: typeof run.prompt === 'string' ? run.prompt : '',
    modelID: run.modelID || null,
    providerID: run.providerID || null,
    status: ['running', 'completed', 'failed', 'cancelled'].includes(run.status) ? run.status : 'completed',
    messages: Array.isArray(run.messages) ? run.messages.map(normalizeMessage) : [],
    startedAt: run.startedAt || new Date().toISOString(),
    finishedAt: run.finishedAt || null,
    usage: run.usage || null,
    errorNotice: run.errorNotice || null
  };
}

function normalizeState(raw) {
  const state = defaultState();
  if (!raw || typeof raw !== 'object') return state;
  state.config = { ...defaultConfig(), ...(raw.config && typeof raw.config === 'object' ? raw.config : {}) };
  try { state.config.baseURL = normalizeBaseURL(state.config.baseURL); } catch { state.config.baseURL = defaultConfig().baseURL; }
  if (!Array.isArray(state.config.providers)) state.config.providers = [];
  if (!Array.isArray(state.config.disabledPlugins)) state.config.disabledPlugins = [];
  if (!Array.isArray(state.config.disabledBundles)) state.config.disabledBundles = [];
  if (!Array.isArray(state.config.pluginMarketIndexes)) state.config.pluginMarketIndexes = [];
  if (!state.config.modelOptions || typeof state.config.modelOptions !== 'object' || Array.isArray(state.config.modelOptions)) state.config.modelOptions = {};
  if (typeof state.config.imagesInModel !== 'boolean') state.config.imagesInModel = true;
  if (!['', 'low', 'medium', 'high'].includes(String(state.config.reasoningEffort || ''))) state.config.reasoningEffort = '';
  if (typeof state.config.defaultRunCommand !== 'string') state.config.defaultRunCommand = '';
  if (typeof state.config.subagentModel !== 'string') state.config.subagentModel = '';
  if (!state.config.subagentProviderID || !state.config.providers.some((p) => p && p.id === state.config.subagentProviderID)) state.config.subagentProviderID = null;
  const contextWindow = Number(state.config.contextWindow);
  state.config.contextWindow = Number.isFinite(contextWindow) && contextWindow >= 1000 ? Math.trunc(contextWindow) : 128000;
  const maxToolSteps = Number(state.config.maxToolSteps);
  state.config.maxToolSteps = Number.isFinite(maxToolSteps) ? Math.min(64, Math.max(1, Math.trunc(maxToolSteps))) : 32;
  const uiScale = Number(state.config.uiScale);
  state.config.uiScale = Number.isFinite(uiScale) ? Math.min(130, Math.max(90, Math.round(uiScale))) : 100;
  state.config.minimizeToTray = !!state.config.minimizeToTray;
  state.config.llmCompact = !!state.config.llmCompact;
  state.config.promptCache = state.config.promptCache !== false;
  if (!['readOnly', 'workspaceWrite', 'fullAccess'].includes(state.config.accessMode)) state.config.accessMode = 'workspaceWrite';
  const maxTokens = Number(state.config.maxTokens);
  state.config.maxTokens = Number.isFinite(maxTokens) && maxTokens > 0 ? Math.trunc(maxTokens) : 0;
  state.account = raw.account && typeof raw.account === 'object' ? raw.account : null;
  state.projects = Array.isArray(raw.projects) ? raw.projects.filter(Boolean).map((p) => ({
    id: p.id || uuid(),
    name: p.name || path.basename(p.path || 'Проект'),
    path: p.path || '',
    runCommand: p.runCommand || '',
    dependencies: Array.isArray(p.dependencies) ? p.dependencies : []
  })) : [];
  state.selectedProjectID = raw.selectedProjectID || null;
  state.threads = Array.isArray(raw.threads) ? raw.threads.filter(Boolean).map(normalizeThread) : [];
  state.selectedThreadID = raw.selectedThreadID || null;
  state.subagentRuns = Array.isArray(raw.subagentRuns) ? raw.subagentRuns.filter(Boolean).map(normalizeSubagentRun) : [];
  // Interrupted subagent runs from a crash become failed instead of running forever.
  for (const run of state.subagentRuns) {
    if (run.status === 'running') {
      run.status = 'failed';
      run.finishedAt = run.finishedAt || new Date().toISOString();
      run.errorNotice = run.errorNotice || 'Запрос был прерван (приложение было закрыто).';
    }
  }
  state.terminalTabs = Array.isArray(raw.terminalTabs) ? raw.terminalTabs : [];
  state.ui = { ...defaultState().ui, ...(raw.ui && typeof raw.ui === 'object' ? raw.ui : {}) };
  if (state.selectedThreadID && !state.threads.some((t) => t.id === state.selectedThreadID)) state.selectedThreadID = null;
  if (state.selectedProjectID && !state.projects.some((p) => p.id === state.selectedProjectID)) state.selectedProjectID = null;
  return state;
}

function normalizeAttachmentRecord(attachment) {
  if (!attachment || typeof attachment !== 'object' || typeof attachment.name !== 'string') return null;
  return {
    id: typeof attachment.id === 'string' && attachment.id ? attachment.id : uuid(),
    name: attachment.name,
    kind: attachment.kind === 'image' ? 'image' : (attachment.kind === 'text' ? 'text' : 'file'),
    size: Number(attachment.size) || 0,
    content: typeof attachment.content === 'string' ? attachment.content : '',
    dataUrl: typeof attachment.dataUrl === 'string' ? attachment.dataUrl : '',
    path: typeof attachment.path === 'string' ? attachment.path : '',
    url: typeof attachment.url === 'string' ? attachment.url : '',
    mime: typeof attachment.mime === 'string' ? attachment.mime : ''
  };
}

class Store {
  constructor(options = {}) {
    this.appVersion = APP_VERSION;
    const xdg = process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config');
    this.home = options.home || process.env.MELON_HARNESS_HOME || path.join(xdg, 'melon-harness');
    this.file = path.join(this.home, 'harness.json');
    this.backupFiles = [
      this.file + '.bak',
      this.file + '.bak.2',
      this.file + '.bak.3'
    ];
    this.mcpFile = path.join(this.home, 'mcp.json');
    this._schedulesCache = null;
    this._teamCache = null;
    this.imFile = path.join(this.home, 'im.json');
    this.imTransportFile = path.join(this.home, 'im_transport.json');
    this.lspFile = path.join(this.home, 'lsp.json');
    this.teamFile = path.join(this.home, 'team_tasks.json');
    this.schedulesFile = path.join(this.home, 'schedules.json');
    this.accountFile = path.join(this.home, 'account.json');
    this.bundlesDir = path.join(this.home, 'bundles');
    this.skillsDir = path.join(this.home, 'skills');
    this.mediaDir = path.join(this.home, 'media');
    this.attachmentDir = path.join(this.mediaDir, 'attachments');
    this.toolOutputDir = path.join(this.mediaDir, 'tool-outputs');
    ensureDir(this.home);
    ensureDir(this.attachmentDir);
    ensureDir(this.toolOutputDir);
    try { fs.chmodSync(this.home, 0o700); } catch {}
    try { fs.chmodSync(this.mediaDir, 0o700); } catch {}
    try { fs.chmodSync(this.attachmentDir, 0o700); } catch {}
    try { fs.chmodSync(this.toolOutputDir, 0o700); } catch {}
    this.state = null;
    this.recoveryNotice = null;
    this.lastSerialized = null;
    this.secretStore = new SecretStore(this.home);
    this.saveDelayMs = Number.isFinite(Number(options.saveDelayMs)) ? Math.max(0, Number(options.saveDelayMs)) : 200;
    this._saveTimer = null;
    this._dirty = false;
  }

  readStateFile(file) {
    let raw;
    try {
      raw = fs.readFileSync(file, 'utf8');
    } catch (error) {
      return { ok: false, missing: error && error.code === 'ENOENT', error };
    }
    try {
      const value = JSON.parse(raw);
      if (!value || typeof value !== 'object' || Array.isArray(value)) return { ok: false, error: new Error('ожидался JSON-объект') };
      return { ok: true, value };
    } catch (error) {
      return { ok: false, error };
    }
  }

  saveAttachment(attachment) {
    const clean = normalizeAttachmentRecord(attachment);
    if (!clean) return null;
    if (clean.kind !== 'image' || (!clean.dataUrl && !clean.path)) return { ...clean, dataUrl: '' };
    if (clean.dataUrl) {
      const match = /^data:([^;,]+)?((?:;[^,]*)*),([\s\S]*)$/.exec(clean.dataUrl);
      if (match) {
        const mime = (match[1] || clean.mime || 'image/png').trim();
        let buffer;
        if (/;base64/i.test(match[2] || '')) buffer = Buffer.from(match[3], 'base64');
        else { try { buffer = Buffer.from(decodeURIComponent(match[3]), 'utf8'); } catch { buffer = null; } }
        if (buffer && buffer.length) {
          const extFromMime = ({ 'image/png': 'png', 'image/jpeg': 'jpg', 'image/jpg': 'jpg', 'image/gif': 'gif', 'image/webp': 'webp', 'image/bmp': 'bmp', 'image/svg+xml': 'svg', 'image/tiff': 'tiff' })[mime.toLowerCase()] || '';
          const extFromName = (path.extname(clean.name || '').slice(1) || '').toLowerCase().replace(/[^a-z0-9]/g, '');
          const ext = extFromName || extFromMime || 'png';
          const safeID = String(clean.id || uuid()).replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 80);
          const target = path.join(this.attachmentDir, `${safeID}.${ext}`);
          try {
            fs.writeFileSync(target, buffer, { mode: 0o600 });
            try { fs.chmodSync(target, 0o600); } catch {}
            return {
              ...clean,
              dataUrl: '',
              mime,
              size: buffer.length,
              path: target,
              url: pathToFileURL(target).href
            };
          } catch {}
        }
      }
    }
    return { ...clean, dataUrl: '' };
  }

  migrateInlineAttachments() {
    if (!this.state) return false;
    let changed = false;
    const migrateList = (list) => {
      if (!Array.isArray(list)) return;
      for (let i = 0; i < list.length; i++) {
        const item = list[i];
        if (!item || typeof item !== 'object') continue;
        if (typeof item.dataUrl === 'string' && item.dataUrl && item.kind === 'image') {
          list[i] = this.saveAttachment(item);
          changed = true;
        }
      }
    };
    for (const thread of this.state.threads || []) {
      for (const message of thread.messages || []) migrateList(message.attachments);
      migrateList(thread.draftAttachments);
      for (const item of thread.queue || []) migrateList(item.attachments);
    }
    for (const run of this.state.subagentRuns || []) {
      for (const message of run.messages || []) migrateList(message.attachments);
    }
    return changed;
  }

  hydrateSecrets(state) {
    try {
      if (!state.config.apiKey) {
        const stored = this.secretStore.get('config.apiKey');
        if (stored) state.config.apiKey = stored;
      } else {
        this.secretStore.set('config.apiKey', state.config.apiKey);
      }
      for (const provider of state.config.providers || []) {
        if (!provider || !provider.id) continue;
        const key = `provider.${provider.id}.apiKey`;
        if (!provider.apiKey) {
          const stored = this.secretStore.get(key);
          if (stored) provider.apiKey = stored;
        } else {
          this.secretStore.set(key, provider.apiKey);
        }
      }
    } catch {}
  }

  persistSecrets(state) {
    try {
      this.secretStore.set('config.apiKey', state.config.apiKey || '');
      const providerIDs = new Set();
      for (const provider of state.config.providers || []) {
        if (!provider || !provider.id) continue;
        providerIDs.add(provider.id);
        this.secretStore.set(`provider.${provider.id}.apiKey`, provider.apiKey || '');
      }
      for (const key of this.secretStore.keys('provider.')) {
        const id = key.slice('provider.'.length, -'.apiKey'.length);
        if (!providerIDs.has(id)) this.secretStore.set(key, '');
      }
    } catch {}
  }

  redactedState(state) {
    return {
      ...state,
      config: {
        ...state.config,
        apiKey: '',
        providers: (state.config.providers || []).map((provider) => ({ ...provider, apiKey: '' }))
      }
    };
  }

  /// Stores long tool outputs in media/tool-outputs and returns a bounded
  /// preview for harness.json. Keeps the newest 200 output files.
  saveToolOutput(id, content, maxChars = 48000) {
    const text = String(content ?? '');
    if (text.length <= maxChars) return { content: text, path: '', url: '', size: text.length, truncated: false };
    const safeID = String(id || uuid()).replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 80) || uuid();
    const target = path.join(this.toolOutputDir, `${safeID}.txt`);
    try {
      ensureDir(this.toolOutputDir);
      fs.writeFileSync(target, text, { encoding: 'utf8', mode: 0o600 });
      try { fs.chmodSync(target, 0o600); } catch {}
      try {
        const files = fs.readdirSync(this.toolOutputDir)
          .map((name) => ({ name, full: path.join(this.toolOutputDir, name), mtime: fs.statSync(path.join(this.toolOutputDir, name)).mtimeMs }))
          .sort((a, b) => b.mtime - a.mtime);
        for (const stale of files.slice(200)) { try { fs.rmSync(stale.full, { force: true }); } catch {} }
      } catch {}
      const headCount = 32000;
      const tailCount = Math.max(0, maxChars - headCount - 500);
      const preview = text.slice(0, headCount)
        + `\n… [вывод сокращён: показано ${headCount + tailCount} из ${text.length} символов] …\n`
        + (tailCount > 0 ? text.slice(-tailCount) : '');
      return { content: preview, path: target, url: pathToFileURL(target).href, size: text.length, truncated: true };
    } catch {
      return { content: text.slice(0, maxChars) + '…', path: '', url: '', size: text.length, truncated: true };
    }
  }

  load() {
    this.secretStore.reload();
    this.recoveryNotice = null;
    const main = this.readStateFile(this.file);
    if (main.ok) {
      this.state = normalizeState(main.value);
      this.hydrateSecrets(this.state);
      if (this.migrateInlineAttachments()) this.save({ immediate: true });
      return this.state;
    }
    let corruptName = null;
    if (!main.missing && fs.existsSync(this.file)) {
      corruptName = `harness.corrupt-${Date.now()}.json`;
      try {
        fs.copyFileSync(this.file, path.join(this.home, corruptName));
        fs.chmodSync(path.join(this.home, corruptName), 0o600);
      } catch {}
    }
    for (const backup of this.backupFiles) {
      const candidate = this.readStateFile(backup);
      if (!candidate.ok) continue;
      this.state = normalizeState(candidate.value);
      this.hydrateSecrets(this.state);
      this.recoveryNotice = `Файл настроек был повреждён. Восстановлена резервная копия ${path.basename(backup)}` +
        (corruptName ? `, повреждённый файл сохранён как ${corruptName}.` : '.');
      if (this.migrateInlineAttachments()) this.save({ immediate: true });
      return this.state;
    }
    this.state = normalizeState(null);
    if (!main.missing) {
      this.recoveryNotice = 'Файл настроек был повреждён и не читается; резервных копий не найдено. ' +
        (corruptName ? `Повреждённый файл сохранён как ${corruptName}.` : 'Создано пустое состояние.');
    }
    return this.state;
  }

  rotateBackups() {
    if (!fs.existsSync(this.file)) return;
    try {
      const value = JSON.parse(fs.readFileSync(this.file, 'utf8'));
      if (!value || typeof value !== 'object' || Array.isArray(value)) return;
    } catch {
      return;
    }
    const pairs = [
      [this.backupFiles[1], this.backupFiles[2]],
      [this.backupFiles[0], this.backupFiles[1]],
      [this.file, this.backupFiles[0]]
    ];
    for (const [source, target] of pairs) {
      try {
        if (!fs.existsSync(source)) continue;
        fs.copyFileSync(source, target);
        try { fs.chmodSync(target, 0o600); } catch {}
      } catch {}
    }
  }

  save(options = {}) {
    if (!this.state) return;
    this._dirty = true;
    if (options && options.immediate) {
      this.flush();
      return;
    }
    if (this._saveTimer) return;
    this._saveTimer = setTimeout(() => {
      this._saveTimer = null;
      this.flush();
    }, this.saveDelayMs);
    this._saveTimer.unref?.();
  }

  flush() {
    if (this._saveTimer) { clearTimeout(this._saveTimer); this._saveTimer = null; }
    if (!this.state) return;
    this._dirty = false;
    this.persistSecrets(this.state);
    const serialized = JSON.stringify(this.redactedState(this.state), null, 2) + '\n';
    if (serialized === this.lastSerialized && fs.existsSync(this.file)) return;
    this.rotateBackups();
    writeText(this.file, serialized, 0o600);
    this.lastSerialized = serialized;
  }

  dispose() {
    if (this._saveTimer) { clearTimeout(this._saveTimer); this._saveTimer = null; }
  }

  readMCP() {
    const raw = readJSON(this.mcpFile, null);
    let servers = [];
    if (raw && Array.isArray(raw.servers)) {
      servers = raw.servers;
    } else if (raw && Array.isArray(raw.mcpServers)) {
      servers = Object.entries(raw.mcpServers).map(([id, value]) => ({ id, ...(value || {}) }));
    }
    return servers.map((server) => {
      const id = String(server.id || '');
      const oauth = server.oauth && typeof server.oauth === 'object' ? { ...server.oauth } : null;
      let token = String(server.token || '');
      if (!token && id) token = this.secretStore.get(`mcp.${id}.token`) || '';
      else if (token && id) this.secretStore.set(`mcp.${id}.token`, token);
      if (oauth) {
        let secret = String(oauth.client_secret || '');
        if (!secret && id) secret = this.secretStore.get(`mcp.${id}.oauth.client_secret`) || '';
        else if (secret && id) this.secretStore.set(`mcp.${id}.oauth.client_secret`, secret);
        oauth.client_secret = secret;
      }
      return {
        id,
        name: server.name || '',
        command: server.command || '',
        arguments: Array.isArray(server.arguments) ? server.arguments : (Array.isArray(server.args) ? server.args : []),
        environment: server.environment || server.env || null,
        cwd: server.cwd || '',
        enabled: server.enabled !== false,
        url: server.url || '',
        token,
        oauth
      };
    }).filter((server) => server.id);
  }

  saveMCP(servers) {
    const ids = new Set();
    const redacted = (servers || []).map((server) => {
      const copy = { ...server };
      if (copy.id) {
        ids.add(copy.id);
        this.secretStore.set(`mcp.${copy.id}.token`, copy.token || '');
        copy.token = '';
      }
      if (copy.oauth && typeof copy.oauth === 'object') {
        copy.oauth = { ...copy.oauth };
        if (copy.id) this.secretStore.set(`mcp.${copy.id}.oauth.client_secret`, copy.oauth.client_secret || '');
        copy.oauth.client_secret = '';
      }
      return copy;
    });
    for (const key of this.secretStore.keys('mcp.')) {
      const match = key.match(/^mcp\.([^.]+)\./);
      if (match && !ids.has(match[1])) this.secretStore.set(key, '');
    }
    writeJSON(this.mcpFile, { servers: redacted }, 0o600);
  }

  secretBackendName() {
    return this.secretStore.backend() ? 'libsecret (secret-tool)' : 'secrets.json (0600, резервный)';
  }

  fileStamp(file) {
    try {
      const stat = fs.statSync(file);
      return `${stat.mtimeMs}:${stat.size}`;
    } catch {
      return 'missing';
    }
  }

  readSchedules() {
    const stamp = this.fileStamp(this.schedulesFile);
    if (this._schedulesCache && this._schedulesCache.stamp === stamp) return this._schedulesCache.value;
    const raw = readJSON(this.schedulesFile, null);
    const value = raw && Array.isArray(raw.schedules) ? raw.schedules : [];
    this._schedulesCache = { stamp, value };
    return value;
  }

  saveSchedules(schedules) {
    writeJSON(this.schedulesFile, { schedules }, 0o600);
    this._schedulesCache = null;
  }

  readTeam() {
    const stamp = this.fileStamp(this.teamFile);
    if (this._teamCache && this._teamCache.stamp === stamp) return this._teamCache.value;
    const raw = readJSON(this.teamFile, null);
    const value = Array.isArray(raw) ? raw : (raw && Array.isArray(raw.tasks) ? raw.tasks : []);
    this._teamCache = { stamp, value };
    return value;
  }

  saveTeam(tasks) {
    writeJSON(this.teamFile, { tasks }, 0o600);
    this._teamCache = null;
  }

  loadAccount() {
    const data = readJSON(this.accountFile, null);
    if (data && typeof data === 'object') {
      this.state.account = data;
      return data;
    }
    return null;
  }

  saveAccount(session) {
    this.state.account = session;
    if (session) writeJSON(this.accountFile, session, 0o600);
    else {
      try { fs.unlinkSync(this.accountFile); } catch {}
    }
  }
}

module.exports = { Store, APP_VERSION, DEFAULT_MODELS, defaultConfig, defaultState, normalizeState, normalizeThread, normalizeMessage, normalizeSubagentRun, normalizeAttachmentRecord };
