'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');
const {
  uuid, truncate, cleanOneLine, formatError, ensureDir, readJSON, writeJSON,
  resolveInside, relativeToRoot, isImagePath, fileExtension, bytes, shortDate, stripAnsi,
  normalizeBaseURL, runProcess
} = require('./util');
const { Store, APP_VERSION, DEFAULT_MODELS } = require('./store');
const { AppUpdater } = require('./updater');
const { AccountService } = require('./account');
const { McpService, CONNECTOR_PRESETS, connectorServer } = require('./mcp');
const { ToolRegistry, JobManager, PLUGIN_DEFINITIONS } = require('./tools');
const { CoreUpdateService } = require('./core');
const { TerminalManager } = require('./terminal');
const { BrowserAutomation } = require('./browser');
const { LspService } = require('./lsp');
const { BundleService } = require('./bundles');
const { RemoteConnectionService } = require('./remote');
const { resolveSelection, fetchModels, streamChat, buildApiMessages, extractiveSummaryMessages } = require('./llm');
const { RunManager, suggestRunCommand } = require('./run');
const { diagnosticsText, createBackup, restoreBackup } = require('./maintenance');
const logger = require('./logger');
const children = require('./children');
const { batchToolCalls, runWithConcurrency, isParallelSafeTool } = require('./agent-batch');

const MAX_ROUNDS = 32;

class AppController {
  constructor(options = {}) {
    this.options = options;
    this.store = new Store({ home: options.home });
    logger.configure(this.store.home);
    children.configure(this.store.home);
    try {
      const cleaned = children.cleanupStale(this.store.home);
      if (cleaned) logger.log('info', 'Убраны оставшиеся дочерние процессы прошлого запуска', { cleaned });
    } catch {}
    this.store.load();
    this.runtimeCache = { skills: null, bundles: null, corePlugins: null };
    this.agentMetrics = { steps: [], requests: 0, retries: 0, timeouts: 0 };
    this.modelsCacheTtl = 5 * 60 * 1000;
    logger.log('info', 'Запуск Melon Harness', { version: APP_VERSION, platform: process.platform });
    this.account = new AccountService(this.store);
    this.account.restore();
    this.mcp = new McpService(this.store);
    this.lsp = new LspService(this.store);
    this.core = new CoreUpdateService({ directory: this.store.home, appVersion: APP_VERSION, plugins: PLUGIN_DEFINITIONS });
    this.registry = new ToolRegistry({ store: this.store, mcp: this.mcp, core: this.core });
    this.updater = new AppUpdater({ currentVersion: APP_VERSION });
    this.modelsCache = new Map();
    this.runningAgents = new Map();
    this.pendingQuestions = new Map();
    this.agents = new Map();
    this.window = null;
    this.notifier = options.notifier || (() => {});
    this.emitEvent = options.emit || (() => {});

    this.updater.onPhase = (phase) => this.emit('update:phase', phase);
    this.jobs = new JobManager({
      onUpdate: () => {
        this.emit('jobs:changed', this.jobs.list());
      }
    });
    this.terminals = new TerminalManager({
      onOutput: (data) => this.emit('terminal:output', data),
      onUpdate: (info) => this.emit('terminal:update', info)
    });
    this.browser = new BrowserAutomation({
      screenshotDir: path.join(this.store.mediaDir, 'browser'),
      onShow: (url) => this.emit('browser:show', { url }),
      getProxy: () => this.state.config.browserProxy || ''
    });
    this.run = new RunManager({
      onOutput: (chunk) => this.emit('run:output', { chunk }),
      onState: (status) => this.emit('run:state', status),
      onURL: (url) => this.emit('browser:show', { url })
    });
    this.remote = new RemoteConnectionService(this.store, {
      statusProvider: () => {
        const thread = this.activeThread();
        const selection = resolveSelection(this.state, thread);
        return {
          thread: thread ? thread.title : 'Новый чат',
          model: selection.model || '',
          project: (() => {
            const project = thread && thread.projectID ? this.state.projects.find((p) => p.id === thread.projectID) : null;
            return project ? project.name : 'Рабочая область';
          })(),
          messages: String(thread ? (thread.messages || []).length : 0),
          agent: this.runningAgents.size ? 'running' : 'idle'
        };
      },
      onMessage: (text) => {
        const thread = this.activeThread();
        this.sendMessage({ threadID: thread ? thread.id : null, text }).catch(() => {});
      },
      onPair: (name) => {
        this.emit('state:changed', this.publicState());
        this.notifier('Melon Harness', 'Подключено устройство: ' + name);
      }
    });
    ensureDir(this.store.mediaDir);
    this.ensureDefaultWorkspace();
    this.scheduleTimer = setInterval(() => this.runDueSchedules().catch(() => {}), 30000);
    this.scheduleTimer.unref?.();
  }

  get state() {
    return this.store.state;
  }

  emit(channel, payload) {
    this.emitEvent(channel, payload);
  }

  emitState() {
    this.emit('state:changed', this.publicState());
  }

  recordAgentStep(tool, durationMs, resultBytes, isError) {
    const steps = this.agentMetrics.steps;
    steps.push({ at: new Date().toISOString(), tool: String(tool || ''), durationMs: Number(durationMs) || 0, resultBytes: Number(resultBytes) || 0, isError: !!isError });
    if (steps.length > 25) steps.splice(0, steps.length - 25);
  }

  agentDiagnostics() {
    const metrics = this.agentMetrics;
    const lines = [
      `Запросов к модели: ${metrics.requests} · ретраев: ${metrics.retries} · таймаутов: ${metrics.timeouts}`,
      'Последние шаги агента:'
    ];
    if (!metrics.steps.length) lines.push('- шагов агента ещё не было');
    for (const step of metrics.steps.slice(-12)) {
      lines.push(`- ${step.at.slice(11, 19)} ${step.tool} · ${step.durationMs} мс · ${step.resultBytes} Б${step.isError ? ' · ошибка' : ''}`);
    }
    return lines;
  }

  async executeOneToolCall(call, ctx) {
    const started = Date.now();
    let parsedArgs = {};
    let argError = null;
    try {
      parsedArgs = call.arguments && call.arguments.trim() ? JSON.parse(call.arguments) : {};
    } catch (error) {
      argError = 'Некорректный JSON аргументов: ' + formatError(error);
    }
    let toolResult;
    if (argError) {
      toolResult = { content: argError, isError: true };
    } else {
      try {
        toolResult = await this.registry.execute(call.name, parsedArgs, ctx);
      } catch (error) {
        toolResult = { content: 'Ошибка: ' + formatError(error), isError: true };
      }
    }
    return { toolResult, durationMs: Date.now() - started };
  }

  applyToolCallResult(call, toolResult, durationMs) {
    const rawContent = String(toolResult && toolResult.content != null ? toolResult.content : '');
    const stored = this.store.saveToolOutput(call.id, rawContent);
    call.result = stored.content;
    call.isError = !!(toolResult && toolResult.isError);
    call.durationMs = durationMs;
    if (stored.truncated) {
      call.outputPath = stored.path;
      call.truncated = true;
      call.fullOutputSize = stored.size;
    }
    this.recordAgentStep(call.name, durationMs, stored.size, call.isError);
  }

  setWindow(window) {
    this.window = window;
  }

  defaultWorkspacePath() {
    if (this.options && this.options.defaultWorkspace) return this.options.defaultWorkspace;
    if (process.env.MELON_HARNESS_WORKSPACE) return process.env.MELON_HARNESS_WORKSPACE;
    return path.join(os.homedir(), 'Melon Harness');
  }

  ensureDefaultWorkspace() {
    const dir = this.defaultWorkspacePath();
    try { ensureDir(dir, 0o755); } catch {}
    return dir;
  }

  activeThread() {
    const id = this.state.selectedThreadID;
    return id ? this.state.threads.find((t) => t.id === id) || null : null;
  }

  selectedProject() {
    const id = this.state.selectedProjectID;
    return id ? this.state.projects.find((p) => p.id === id) || null : null;
  }

  workspaceForThread(thread) {
    if (thread && thread.worktreePath && fs.existsSync(thread.worktreePath)) return thread.worktreePath;
    if (thread && thread.projectID) {
      const project = this.state.projects.find((p) => p.id === thread.projectID);
      if (project && project.path && fs.existsSync(project.path)) return project.path;
    }
    if (!thread || !thread.projectID) {
      const selected = this.selectedProject();
      if (!this.state.selectedThreadID && selected && selected.path) return selected.path;
    }
    return this.ensureDefaultWorkspace();
  }

  activeWorkspacePath() {
    return this.workspaceForThread(this.activeThread());
  }

  accountSummary() {
    const session = this.account.currentSession();
    if (!session) return { signedIn: false, user: null, bonus: null, apiKey: this.state.config.apiKey || '' };
    return {
      signedIn: true,
      user: session.user || null,
      bonus: session.bonus || null,
      apiKey: this.state.config.apiKey || session.apiKey || ''
    };
  }

  cacheFresh(entry) {
    return !!(entry && Array.isArray(entry.models) && entry.models.length && (Date.now() - Number(entry.updatedAt || 0)) < this.modelsCacheTtl);
  }

  currentModels(providerID = undefined) {
    const override = providerID === undefined ? {} : { providerID };
    const selection = resolveSelection(this.state, this.activeThread(), override);
    const key = selection.providerID || selection.baseURL;
    const cached = this.modelsCache.get(key);
    if (this.cacheFresh(cached)) return cached.models;
    if (cached) this.modelsCache.delete(key);
    if (!selection.providerID) return DEFAULT_MODELS;
    const provider = (this.state.config.providers || []).find((p) => p.id === selection.providerID);
    if (provider && Array.isArray(provider.models) && provider.models.length) {
      return provider.models.map((id) => ({ id, title: id, owned_by: provider.name || '' }));
    }
    return DEFAULT_MODELS;
  }

  invalidateRuntimeCache(kind = null) {
    if (!this.runtimeCache) return;
    if (!kind) this.runtimeCache = { skills: null, bundles: null, corePlugins: null };
    else this.runtimeCache[kind] = null;
  }

  cachedBundles() {
    if (!this.runtimeCache.bundles) {
      this.runtimeCache.bundles = new BundleService(this.store).list();
    }
    return this.runtimeCache.bundles;
  }

  cachedCorePlugins() {
    if (!this.runtimeCache.corePlugins) {
      this.runtimeCache.corePlugins = this.core.plugins().map((p) => ({ ...p, tools: p.tools || [] }));
    }
    return this.runtimeCache.corePlugins;
  }

  listSkills() {
    if (this.runtimeCache.skills) return this.runtimeCache.skills;
    const roots = [];
    const workspace = this.activeWorkspacePath();
    roots.push(path.join(workspace, 'skills'), path.join(workspace, '.agents', 'skills'), path.join(workspace, '.claude', 'skills'), path.join(workspace, '.codex', 'skills'));
    roots.push(this.store.skillsDir, path.join(os.homedir(), '.claude', 'skills'), path.join(os.homedir(), '.agents', 'skills'), path.join(os.homedir(), '.codex', 'skills'));
    const seen = new Set();
    const skills = [];
    for (const root of roots) {
      if (!fs.existsSync(root)) continue;
      let entries;
      try { entries = fs.readdirSync(root, { withFileTypes: true }); } catch { continue; }
      for (const entry of entries) {
        if (!entry.isDirectory()) continue;
        const folder = path.join(root, entry.name);
        const skillFile = path.join(folder, 'SKILL.md');
        if (!fs.existsSync(skillFile)) continue;
        const key = entry.name.toLowerCase();
        if (seen.has(key)) continue;
        seen.add(key);
        let description = '';
        try {
          const text = fs.readFileSync(skillFile, 'utf8');
          const match = text.match(/^description:\s*(.+)$/mi);
          description = match ? cleanOneLine(match[1]) : cleanOneLine(text.split('\n').find((l) => l.trim() && !l.startsWith('#')) || '');
        } catch {}
        skills.push({ name: entry.name, description: truncate(description, 180), path: folder });
      }
    }
    const sorted = skills.sort((a, b) => a.name.localeCompare(b.name));
    this.runtimeCache.skills = sorted;
    return sorted;
  }

  publicState() {
    // Shallow snapshot: Electron IPC already deep-clones the payload; the
    // expensive part was re-scanning skills/bundles on every event.
    const state = { ...this.state, config: { ...this.state.config } };
    const bundles = this.cachedBundles();
    const corePlugins = this.cachedCorePlugins();
    return {
      ...state,
      account: this.accountSummary(),
      runtime: {
        appVersion: APP_VERSION,
        platform: process.platform,
        arch: process.arch,
        workspacePath: this.activeWorkspacePath(),
        defaultWorkspacePath: this.ensureDefaultWorkspace(),
        dataPath: this.store.home,
        attachmentsPath: this.store.attachmentDir,
        backupPaths: this.store.backupFiles.map((file) => path.basename(file)),
        recoveryNotice: this.store.recoveryNotice || null,
        models: this.currentModels(),
        core: this.core.status(),
        update: this.updater.phase,
        hasAvailableUpdate: this.updater.hasAvailableUpdate,
        availableUpdateVersion: this.updater.availableVersion,
        runningThreadIDs: [...this.runningAgents.keys()],
        pausedThreadIDs: [...this.runningAgents.entries()].filter(([, entry]) => entry.paused).map(([id]) => id),
        jobs: this.jobs.list(),
        terminals: this.terminals.list(),
        mcpPresets: CONNECTOR_PRESETS,
        plugins: corePlugins.map((p) => ({
          ...p,
          enabled: p.required || !(this.state.config.disabledPlugins || []).includes(p.id),
          tools: p.tools || []
        })),
        skills: this.listSkills(),
        mcpServers: this.mcp.servers(),
        lspServers: this.lsp.servers(),
        bundles: bundles.map((b) => ({ ...b, enabled: b.builtin || !(this.state.config.disabledBundles || []).includes(b.id) })),
        schedules: this.store.readSchedules(),
        teamTasks: this.store.readTeam(),
        remote: this.remote.status(),
        run: this.runStatus(),
        smokeTest: !!this.smokeMode,
        contextInfo: this.activeThread() ? this.contextInfo(this.activeThread()) : null
      }
    };
  }

  contextInfo(thread) {
    const selection = resolveSelection(this.state, thread);
    const messages = thread.messages || [];
    const start = Math.min(Math.max(0, Number(thread.compactedCount) || 0), messages.length);
    let chars = 0;
    for (const message of messages.slice(start)) {
      chars += String(message.text || '').length;
      for (const call of message.toolCalls || []) chars += String(call.arguments || '').length + String(call.result || '').length;
    }
    const window = Math.max(1000, Number(selection.contextWindow) || 128000);
    const estimated = Math.round(chars / 3);
    return {
      estimatedTokens: estimated,
      contextWindow: window,
      percent: Math.min(100, Math.round((estimated / window) * 100)),
      threshold: 80,
      compactedCount: start,
      canCompact: messages.some((m, index) => index >= start && m.role === 'user') && (messages.findLastIndex ? messages.findLastIndex((m) => m.role === 'user') : messages.length - 1) > start
    };
  }

  // MARK: - Settings and providers

  updateConfig(patch) {
    const input = patch && typeof patch === 'object' ? patch : {};
    const previous = this.state.config;
    const next = { ...previous };
    const changed = (key) => Object.prototype.hasOwnProperty.call(input, key);
    let connectionChanged = false;
    if (changed('baseURL')) {
      const baseURL = normalizeBaseURL(input.baseURL);
      if (baseURL !== previous.baseURL) connectionChanged = true;
      next.baseURL = baseURL;
    }
    if (changed('apiKey')) {
      const apiKey = String(input.apiKey ?? '').trim();
      if (apiKey !== (previous.apiKey || '')) connectionChanged = true;
      next.apiKey = apiKey;
    }
    if (changed('selectedModel')) {
      const model = String(input.selectedModel || '').trim();
      if (model) next.selectedModel = model;
    }
    if (changed('selectedProviderID')) {
      const providerID = input.selectedProviderID ? String(input.selectedProviderID) : null;
      if (providerID !== previous.selectedProviderID) connectionChanged = true;
      next.selectedProviderID = providerID;
    }
    if (changed('accessMode')) {
      if (!['readOnly', 'workspaceWrite', 'fullAccess'].includes(input.accessMode)) {
        throw new Error('Недопустимый режим доступа: ' + String(input.accessMode));
      }
      next.accessMode = input.accessMode;
    }
    let planModeTurnedOn = false;
    for (const key of ['toolsEnabled', 'planMode', 'notificationsEnabled', 'autoResume']) {
      if (changed(key)) {
        next[key] = !!input[key];
        if (key === 'planMode' && next.planMode && !previous.planMode) planModeTurnedOn = true;
      }
    }
    if (changed('maxTokens')) {
      const maxTokens = Number(input.maxTokens);
      if (!Number.isFinite(maxTokens) || maxTokens < 0) throw new Error('Некорректный лимит токенов.');
      next.maxTokens = Math.trunc(maxTokens);
    }
    if (changed('language')) next.language = String(input.language || 'ru').trim().slice(0, 20) || 'ru';
    if (changed('browserProxy')) next.browserProxy = String(input.browserProxy || '').trim();
    if (changed('subagentModel')) next.subagentModel = String(input.subagentModel || '').trim();
    if (changed('subagentProviderID')) {
      const providerID = input.subagentProviderID ? String(input.subagentProviderID) : null;
      if (providerID && !(next.providers || []).some((p) => p && p.id === providerID)) {
        throw new Error('Провайдер для субагентов не найден: ' + providerID);
      }
      next.subagentProviderID = providerID;
      if (!providerID && !changed('subagentModel')) next.subagentModel = '';
    }
    if (changed('reasoningEffort')) {
      const effort = String(input.reasoningEffort || '').trim().toLowerCase();
      if (!['', 'low', 'medium', 'high'].includes(effort)) throw new Error('Некорректный уровень рассуждений: ' + effort);
      next.reasoningEffort = effort;
    }
    if (changed('defaultRunCommand')) next.defaultRunCommand = String(input.defaultRunCommand || '').trim().slice(0, 500);
    if (changed('imagesInModel')) next.imagesInModel = !!input.imagesInModel;
    if (changed('contextWindow')) {
      const contextWindow = Number(input.contextWindow);
      if (!Number.isFinite(contextWindow) || contextWindow < 1000 || contextWindow > 2000000) {
        throw new Error('Некорректный размер контекстного окна.');
      }
      next.contextWindow = Math.trunc(contextWindow);
    }
    if (changed('maxToolSteps')) {
      const maxToolSteps = Number(input.maxToolSteps);
      if (!Number.isFinite(maxToolSteps) || maxToolSteps < 1 || maxToolSteps > 64) {
        throw new Error('Лимит шагов агента должен быть от 1 до 64.');
      }
      next.maxToolSteps = Math.trunc(maxToolSteps);
    }
    if (changed('uiScale')) {
      const uiScale = Number(input.uiScale);
      if (!Number.isFinite(uiScale) || uiScale < 90 || uiScale > 130) {
        throw new Error('Масштаб интерфейса должен быть от 90 до 130%.');
      }
      next.uiScale = Math.round(uiScale);
    }
    if (changed('minimizeToTray')) next.minimizeToTray = !!input.minimizeToTray;
    if (changed('llmCompact')) next.llmCompact = !!input.llmCompact;
    if (changed('promptCache')) next.promptCache = !!input.promptCache;
    if (changed('modelOptions')) {
      const raw = input.modelOptions && typeof input.modelOptions === 'object' && !Array.isArray(input.modelOptions) ? input.modelOptions : {};
      const options = {};
      for (const [key, value] of Object.entries(raw)) {
        if (!value || typeof value !== 'object') continue;
        const entry = {};
        if (value.contextWindow != null && Number(value.contextWindow) > 0) entry.contextWindow = Math.trunc(Number(value.contextWindow));
        if (value.maxOutputTokens != null && Number(value.maxOutputTokens) > 0) entry.maxOutputTokens = Math.trunc(Number(value.maxOutputTokens));
        if (value.reasoningEffort != null) {
          const effort = String(value.reasoningEffort).trim();
          if (effort) entry.reasoningEffort = effort.slice(0, 20);
        }
        options[String(key)] = entry;
      }
      next.modelOptions = options;
    }
    if (changed('disabledPlugins')) {
      next.disabledPlugins = Array.isArray(input.disabledPlugins)
        ? input.disabledPlugins.map(String).filter(Boolean)
        : [];
    }
    if (changed('disabledBundles')) {
      next.disabledBundles = Array.isArray(input.disabledBundles)
        ? input.disabledBundles.map(String).filter(Boolean)
        : [];
    }
    if (changed('pluginMarketIndexes')) {
      next.pluginMarketIndexes = Array.isArray(input.pluginMarketIndexes)
        ? input.pluginMarketIndexes.map((item) => String(item || '').trim()).filter(Boolean)
        : [];
    }
    this.state.config = next;
    if (planModeTurnedOn) {
      const active = this.activeThread();
      if (active) {
        active.planApproved = false;
        active.updatedAt = new Date().toISOString();
      }
    }
    if (connectionChanged) this.modelsCache.clear();
    this.invalidateRuntimeCache('corePlugins');
    this.store.save();
    this.emitState();
    return this.state.config;
  }

  saveProvider(provider) {
    const raw = provider || {};
    const existing = (this.state.config.providers || []).find((p) => p.id === raw.id);
    const baseURL = normalizeBaseURL(raw.baseURL ?? existing?.baseURL ?? '');
    const rawModelOptions = raw.modelOptions && typeof raw.modelOptions === 'object' && !Array.isArray(raw.modelOptions) ? raw.modelOptions : {};
    const modelOptions = {};
    for (const [modelID, value] of Object.entries(rawModelOptions)) {
      if (!value || typeof value !== 'object') continue;
      const entry = {};
      if (value.contextWindow != null && Number(value.contextWindow) > 0) entry.contextWindow = Math.trunc(Number(value.contextWindow));
      if (value.maxOutputTokens != null && Number(value.maxOutputTokens) > 0) entry.maxOutputTokens = Math.trunc(Number(value.maxOutputTokens));
      if (value.reasoningEffort != null) {
        const effort = String(value.reasoningEffort).trim();
        if (effort) entry.reasoningEffort = effort.slice(0, 20);
      }
      modelOptions[String(modelID)] = entry;
    }
    const normalized = {
      id: String(raw.id || existing?.id || uuid()).trim() || uuid(),
      name: String(raw.name || existing?.name || 'Провайдер').trim() || 'Провайдер',
      baseURL,
      apiKey: String(raw.apiKey != null ? raw.apiKey : (existing?.apiKey || '')),
      models: Array.isArray(raw.models) ? raw.models.map(String).map((m) => m.trim()).filter(Boolean) : (existing?.models || []),
      selectedModel: String(raw.selectedModel || existing?.selectedModel || ''),
      modelOptions,
      enabled: raw.enabled !== false
    };
    const providers = [...(this.state.config.providers || [])];
    const index = providers.findIndex((p) => p.id === normalized.id);
    if (index >= 0) providers[index] = normalized;
    else providers.push(normalized);
    this.state.config.providers = providers;
    this.modelsCache.clear();
    this.store.save();
    this.emitState();
    return normalized;
  }

  deleteProvider(id) {
    this.state.config.providers = (this.state.config.providers || []).filter((p) => p.id !== id);
    if (this.state.config.selectedProviderID === id) {
      this.state.config.selectedProviderID = null;
      this.state.config.selectedModel = DEFAULT_MODELS[0].id;
    }
    for (const thread of this.state.threads) {
      if (thread.providerID === id) {
        thread.providerID = null;
        thread.modelID = this.state.config.selectedModel;
      }
    }
    if (this.state.config.subagentProviderID === id) {
      this.state.config.subagentProviderID = null;
      this.state.config.subagentModel = '';
    }
    this.modelsCache.clear();
    this.store.save();
    this.emitState();
  }

  selectModel({ modelID, providerID } = {}) {
    let provider = null;
    if (providerID) {
      provider = (this.state.config.providers || []).find((p) => p.id === providerID && p.enabled !== false);
      if (!provider) throw new Error('Провайдер не найден или выключен.');
    }
    const fallbackModel = provider
      ? (provider.selectedModel || (Array.isArray(provider.models) ? provider.models[0] : '') || this.state.config.selectedModel)
      : this.state.config.selectedModel;
    const selectedModel = String(modelID || fallbackModel || '').trim();
    if (!selectedModel) throw new Error('Не выбрана модель.');
    if (provider) {
      provider.selectedModel = selectedModel;
      this.state.config.selectedProviderID = provider.id;
      this.state.config.selectedModel = selectedModel;
    } else {
      this.state.config.selectedProviderID = null;
      this.state.config.selectedModel = selectedModel;
    }
    const thread = this.activeThread();
    if (thread) {
      thread.modelID = selectedModel;
      thread.providerID = provider ? provider.id : null;
      thread.updatedAt = new Date().toISOString();
    }
    this.modelsCache.delete(provider ? provider.id : this.state.config.baseURL);
    this.store.save();
    this.emitState();
    return resolveSelection(this.state, this.activeThread());
  }

  async listModels({ providerID, force = false, baseURL: overrideBaseURL, apiKey: overrideApiKey } = {}) {
    let selection;
    if (overrideBaseURL) {
      selection = { providerID: providerID || null, providerName: '', baseURL: overrideBaseURL, apiKey: overrideApiKey || '', model: '' };
    } else {
      const override = providerID === undefined ? {} : { providerID };
      selection = resolveSelection(this.state, this.activeThread(), override);
    }
    const key = selection.providerID || selection.baseURL;
    const cached = this.modelsCache.get(key);
    if (!force && !overrideBaseURL && this.cacheFresh(cached)) return { models: cached.models, source: 'cache' };
    if (!force && cached && !this.cacheFresh(cached)) this.modelsCache.delete(key);
    if (!selection.apiKey && selection.baseURL.includes('melon.su')) {
      return { models: providerID === undefined ? this.currentModels() : this.currentModels(providerID), source: 'default' };
    }
    try {
      const models = await fetchModels(selection.baseURL, selection.apiKey);
      if (!overrideBaseURL) this.modelsCache.set(key, { models, updatedAt: Date.now() });
      if (selection.providerID) {
        const provider = (this.state.config.providers || []).find((p) => p.id === selection.providerID);
        if (provider) {
          provider.models = models.map((m) => m.id);
          if (!provider.selectedModel) provider.selectedModel = provider.models[0] || '';
          this.store.save();
        }
      }
      if (!overrideBaseURL) this.emitState();
      return { models, source: 'remote' };
    } catch (error) {
      return { models: overrideBaseURL ? [] : (providerID === undefined ? this.currentModels() : this.currentModels(providerID)), source: 'error', error: formatError(error) };
    }
  }

  async testConnection() {
    const selection = resolveSelection(this.state, this.activeThread());
    try {
      if (!selection.apiKey && selection.baseURL.includes('melon.su')) {
        throw new Error('Добавьте API-ключ Melon API или войдите в аккаунт.');
      }
      const models = await fetchModels(selection.baseURL, selection.apiKey);
      this.modelsCache.set(selection.providerID || selection.baseURL, { models, updatedAt: Date.now() });
      return { ok: true, count: models.length, message: `API на связи · ${models.length} моделей` };
    } catch (error) {
      return { ok: false, message: formatError(error) };
    }
  }

  // MARK: - Threads

  createThread({ projectID, title = 'Новый чат', draft = '', select = true } = {}) {
    const now = new Date().toISOString();
    let pid = projectID === undefined ? (this.state.selectedProjectID || null) : projectID;
    if (pid && !this.state.projects.some((p) => p.id === pid)) pid = null;
    const thread = {
      id: uuid(),
      title,
      projectID: pid || null,
      modelID: this.state.config.selectedModel || null,
      providerID: this.state.config.selectedProviderID || null,
      messages: [],
      createdAt: now,
      updatedAt: now,
      lastReadAt: now,
      archived: false,
      muted: false,
      markedUnread: false,
      todos: [],
      goal: null,
      goalDone: false,
      planApproved: false,
      chatMode: false,
      sideParentID: null,
      worktreePath: null,
      draft
    };
    this.state.threads.unshift(thread);
    if (select) {
      this.state.selectedThreadID = thread.id;
      this.state.selectedProjectID = pid || null;
    }
    this.store.save();
    this.emitState();
    return thread;
  }

  selectThread(id) {
    const thread = this.state.threads.find((t) => t.id === id);
    if (!thread) return null;
    const previousProjectID = this.state.selectedProjectID || null;
    const nextProjectID = thread.projectID || null;
    this.state.selectedThreadID = id;
    this.state.selectedProjectID = nextProjectID;
    if (previousProjectID !== nextProjectID) {
      this.invalidateRuntimeCache('skills');
      try { this.mcp.closeAll(); } catch {}
      try { this.lsp.closeAll(); } catch {}
    }
    thread.lastReadAt = new Date().toISOString();
    thread.markedUnread = false;
    this.store.save();
    this.emitState();
    return thread;
  }

  updateThread(id, patch) {
    const thread = this.state.threads.find((t) => t.id === id);
    if (!thread) throw new Error('Чат не найден.');
    const input = patch && typeof patch === 'object' ? patch : {};
    const has = (key) => Object.prototype.hasOwnProperty.call(input, key);
    if (has('title')) {
      const title = truncate(String(input.title || '').trim(), 100);
      if (title) thread.title = title;
    }
    for (const key of ['archived', 'muted', 'markedUnread', 'goalDone', 'planApproved', 'chatMode']) {
      if (has(key)) thread[key] = !!input[key];
    }
    if (has('goal')) thread.goal = input.goal == null ? null : String(input.goal);
    if (has('draft')) thread.draft = String(input.draft ?? '');
    if (has('sideParentID')) thread.sideParentID = input.sideParentID ? String(input.sideParentID) : null;
    if (has('presentedFiles')) {
      thread.presentedFiles = Array.isArray(input.presentedFiles) ? input.presentedFiles.map((p) => String(p)).filter(Boolean).slice(0, 200) : [];
    }
    if (has('worktreePath')) thread.worktreePath = input.worktreePath ? String(input.worktreePath) : null;
    if (has('projectID')) {
      const projectID = input.projectID ? String(input.projectID) : null;
      if (projectID && !this.state.projects.some((p) => p.id === projectID)) {
        throw new Error('Проект не найден: ' + projectID);
      }
      thread.projectID = projectID;
      if (this.state.selectedThreadID === thread.id) {
        if ((this.state.selectedProjectID || null) !== projectID) {
          this.state.selectedProjectID = projectID;
          this.invalidateRuntimeCache('skills');
          try { this.mcp.closeAll(); } catch {}
          try { this.lsp.closeAll(); } catch {}
        }
      }
    }
    thread.updatedAt = new Date().toISOString();
    this.store.save();
    this.emitState();
    return thread;
  }

  renameThread(id, title) {
    const clean = String(title || '').trim();
    if (!clean) throw new Error('Пустое название чата.');
    return this.updateThread(id, { title: truncate(clean, 100) });
  }

  deleteThread(id) {
    if (this.runningAgents.has(id)) {
      const running = this.runningAgents.get(id);
      try { running.abortController.abort(); } catch {}
      for (const [questionID, pending] of [...this.pendingQuestions.entries()]) {
        if (pending.threadID === id) {
          this.pendingQuestions.delete(questionID);
          try { pending.resolve({ answers: {}, skipped: true }); } catch {}
          this.emit('question:answered', { id: questionID });
        }
      }
    }
    this.cancelSubagentsForThread(id, 'Чат удалён.');
    this.state.threads = this.state.threads.filter((t) => t.id !== id);
    if (this.state.selectedThreadID === id) {
      const next = this.state.threads[0] || null;
      this.state.selectedThreadID = next ? next.id : null;
      if (next) this.state.selectedProjectID = next.projectID || null;
    }
    this.store.save();
    this.emitState();
  }

  archiveThread(id, archived = true) {
    return this.updateThread(id, { archived: !!archived });
  }

  clearThread(id) {
    const thread = this.state.threads.find((t) => t.id === id);
    if (!thread) return;
    thread.messages = [];
    thread.todos = [];
    thread.presentedFiles = [];
    thread.queue = [];
    thread.draft = '';
    thread.draftAttachments = [];
    thread.goal = null;
    thread.goalDone = false;
    thread.planApproved = false;
    thread.summary = null;
    thread.compactedCount = 0;
    thread.updatedAt = new Date().toISOString();
    this.store.save();
    this.emitState();
  }

  forkThread(id) {
    const source = this.state.threads.find((t) => t.id === id);
    if (!source) throw new Error('Чат не найден.');
    const copy = JSON.parse(JSON.stringify(source));
    copy.id = uuid();
    copy.title = truncate(source.title + ' · копия', 100);
    copy.createdAt = new Date().toISOString();
    copy.updatedAt = copy.createdAt;
    copy.lastReadAt = copy.createdAt;
    copy.markedUnread = false;
    copy.archived = false;
    for (const message of copy.messages || []) message.id = uuid();
    this.state.threads.unshift(copy);
    this.state.selectedThreadID = copy.id;
    this.state.selectedProjectID = copy.projectID || null;
    this.store.save();
    this.emitState();
    return copy;
  }

  startSideConversation(parentID = null) {
    const parent = parentID ? this.state.threads.find((t) => t.id === parentID) : this.activeThread();
    const baseTitle = parent ? parent.title : 'Чат';
    const now = new Date().toISOString();
    const side = {
      id: uuid(),
      title: 'Боковой: ' + truncate(baseTitle, 48),
      projectID: parent ? parent.projectID || null : this.state.selectedProjectID,
      modelID: parent ? parent.modelID : (this.state.config.selectedModel || null),
      providerID: parent ? parent.providerID : (this.state.config.selectedProviderID || null),
      messages: parent ? JSON.parse(JSON.stringify(parent.messages || [])) : [],
      createdAt: now,
      updatedAt: now,
      lastReadAt: now,
      archived: false,
      muted: false,
      markedUnread: false,
      todos: parent ? JSON.parse(JSON.stringify(parent.todos || [])) : [],
      goal: null,
      goalDone: false,
      planApproved: false,
      chatMode: false,
      sideParentID: parent ? parent.id : null,
      worktreePath: parent ? parent.worktreePath || null : null,
      worktreeRoot: parent ? parent.worktreeRoot || null : null,
      compactedCount: 0,
      summary: null,
      presentedFiles: [],
      queue: [],
      draft: ''
    };
    for (const message of side.messages) message.id = uuid();
    this.state.threads.unshift(side);
    this.state.selectedThreadID = side.id;
    this.state.selectedProjectID = side.projectID || null;
    this.store.save();
    this.emitState();
    return side;
  }

  listBundles() {
    return this.cachedBundles();
  }

  async installBundle(args) {
    const message = await new BundleService(this.store).install(args || {});
    this.invalidateRuntimeCache('bundles');
    try { this.mcp.closeAll(); } catch {}
    this.mcp && this.emitState();
    return message;
  }

  removeBundle(id) {
    const message = new BundleService(this.store).remove(id);
    this.invalidateRuntimeCache('bundles');
    try { this.mcp.closeAll(); } catch {}
    this.emitState();
    return message;
  }

  toggleBundle(id, enabled) {
    const disabled = new Set(this.state.config.disabledBundles || []);
    const enable = enabled === undefined ? disabled.has(id) : !!enabled;
    if (enable) disabled.delete(id); else disabled.add(id);
    this.state.config.disabledBundles = [...disabled];
    this.store.save();
    this.emitState();
    return !disabled.has(id);
  }

  installSkillFromPath(sourcePath) {
    const { extractZipBuffer, createZipBuffer } = require('./bundles');
    const clean = String(sourcePath || '').trim();
    if (!clean || !fs.existsSync(clean)) throw new Error('Источник навыка не найден.');
    const stat = fs.statSync(clean);
    let tempDir = '';
    let root = clean;
    try {
      if (!stat.isDirectory()) {
        if (!/\.zip$/i.test(clean)) throw new Error('Навык должен быть папкой или .zip с SKILL.md.');
        tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-skill-'));
        extractZipBuffer(fs.readFileSync(clean), tempDir);
        if (!fs.existsSync(path.join(tempDir, 'SKILL.md'))) {
          const entries = fs.readdirSync(tempDir, { withFileTypes: true }).filter((e) => !e.name.startsWith('.') && e.name !== '__MACOSX');
          if (entries.length === 1 && entries[0].isDirectory()) root = path.join(tempDir, entries[0].name);
          else root = tempDir;
        } else root = tempDir;
      }
      if (!fs.existsSync(path.join(root, 'SKILL.md'))) throw new Error('В навыке нет файла SKILL.md.');
      const name = path.basename(path.resolve(root)) || 'skill';
      const safeName = name.replace(/[^A-Za-z0-9._-]/g, '-').replace(/^\.+$/, '') || 'skill';
      const target = path.join(this.store.skillsDir, safeName);
      fs.mkdirSync(this.store.skillsDir, { recursive: true, mode: 0o700 });
      fs.rmSync(target, { recursive: true, force: true });
      fs.cpSync(root, target, { recursive: true, dereference: true, filter: (src) => !path.basename(src).startsWith('._') && path.basename(src) !== '.DS_Store' });
      this.invalidateRuntimeCache('skills');
      this.emitState();
      return { name: safeName, path: target };
    } finally {
      if (tempDir) { try { fs.rmSync(tempDir, { recursive: true, force: true }); } catch {} }
    }
  }

  toggleUnread(id) {
    const thread = this.state.threads.find((t) => t.id === id);
    if (!thread) return;
    thread.markedUnread = !thread.markedUnread;
    if (!thread.markedUnread) thread.lastReadAt = new Date().toISOString();
    this.store.save();
    this.emitState();
  }

  toggleChatMode(id) {
    const thread = this.state.threads.find((t) => t.id === id) || this.activeThread();
    if (!thread) throw new Error('Нет активного чата.');
    thread.chatMode = !thread.chatMode;
    thread.updatedAt = new Date().toISOString();
    this.store.save();
    this.emitState();
    return thread;
  }

  setDraft(id, draft, attachments) {
    const thread = this.state.threads.find((t) => t.id === id);
    if (!thread) return false;
    thread.draft = String(draft ?? '');
    if (Array.isArray(attachments)) {
      thread.draftAttachments = attachments
        .map((a) => this.store.saveAttachment(a))
        .filter(Boolean)
        .slice(0, 6);
    }
    this.store.save();
    return true;
  }

  togglePlugin(id, enabled) {
    const plugin = this.core.plugin(id);
    if (!plugin) throw new Error('Плагин не найден: ' + id);
    if (plugin.required) return true;
    const disabled = new Set(this.state.config.disabledPlugins || []);
    if (enabled === undefined) {
      if (disabled.has(plugin.id)) disabled.delete(plugin.id); else disabled.add(plugin.id);
    } else if (enabled) disabled.delete(plugin.id);
    else disabled.add(plugin.id);
    this.state.config.disabledPlugins = [...disabled];
    this.invalidateRuntimeCache('corePlugins');
    this.store.save();
    this.emitState();
    return !disabled.has(plugin.id);
  }

  async resumeInterruptedIfEnabled() {
    if (!this.state.config.autoResume) return;
    if (this.runningAgents.size) return;
    const candidate = this.state.threads.find((thread) => {
      if (thread.archived) return false;
      const last = thread.messages[thread.messages.length - 1];
      if (!last) return false;
      if (last.role === 'user') return true;
      return last.role === 'assistant' && last.isError && /прерван|остановлен/i.test(last.errorNotice || '');
    });
    if (!candidate) return;
    this.state.selectedThreadID = candidate.id;
    this.state.selectedProjectID = candidate.projectID || null;
    this.retryLastTurn(candidate.id);
  }

  // MARK: - Projects

  async addProjectDialog() {
    const { dialog } = require('electron');
    const result = await dialog.showOpenDialog(this.window, {
      title: 'Открыть проект',
      properties: ['openDirectory', 'createDirectory']
    });
    if (result.canceled || !result.filePaths || !result.filePaths[0]) return null;
    return this.addProject(result.filePaths[0]);
  }

  addProject(dir) {
    const resolved = path.resolve(dir);
    if (!fs.existsSync(resolved) || !fs.statSync(resolved).isDirectory()) throw new Error('Папка проекта не найдена: ' + resolved);
    let project = this.state.projects.find((p) => path.resolve(p.path) === resolved);
    if (!project) {
      project = {
        id: uuid(),
        name: path.basename(resolved) || resolved,
        path: resolved,
        runCommand: '',
        dependencies: []
      };
      this.state.projects.push(project);
    }
    this.state.selectedProjectID = project.id;
    this.invalidateRuntimeCache('skills');
    try { this.mcp.closeAll(); } catch {}
    try { this.lsp.closeAll(); } catch {}
    this.store.save();
    this.emitState();
    return project;
  }

  selectProject(id) {
    this.state.selectedProjectID = id || null;
    this.invalidateRuntimeCache('skills');
    try { this.mcp.closeAll(); } catch {}
    try { this.lsp.closeAll(); } catch {}
    this.store.save();
    this.emitState();
  }

  removeProject(id) {
    this.invalidateRuntimeCache('skills');
    this.state.projects = this.state.projects.filter((p) => p.id !== id);
    if (this.state.selectedProjectID === id) this.state.selectedProjectID = null;
    for (const thread of this.state.threads) if (thread.projectID === id) thread.projectID = null;
    try { this.mcp.closeAll(); } catch {}
    try { this.lsp.closeAll(); } catch {}
    this.store.save();
    this.emitState();
  }

  // MARK: - Chat and agent loop

  async sendMessage({ threadID = null, text = '', attachments = [] } = {}) {
    const clean = String(text || '');
    const files = (Array.isArray(attachments) ? attachments : [])
      .map((a) => this.store.saveAttachment(a))
      .filter(Boolean)
      .slice(0, 6);
    if (!clean.trim() && !files.length) throw new Error('Пустое сообщение.');
    let thread = threadID ? this.state.threads.find((t) => t.id === threadID) : this.activeThread();
    if (!thread) thread = this.createThread({ projectID: this.state.selectedProjectID, title: truncate(clean.trim() || files[0]?.name || 'Новый чат', 60) });
    if (this.runningAgents.has(thread.id)) {
      thread.queue = Array.isArray(thread.queue) ? thread.queue : [];
      thread.queue.push({ id: uuid(), text: clean, attachments: files, createdAt: new Date().toISOString() });
      thread.updatedAt = new Date().toISOString();
      this.store.save();
      this.emitState();
      return { queued: true, threadID: thread.id };
    }
    const userMessage = {
      id: uuid(), role: 'user', text: clean, attachments: files, reasoning: '', toolCalls: [],
      createdAt: new Date().toISOString(), finishedAt: null, isError: false, errorNotice: null, usage: null, round: 0
    };
    thread.messages.push(userMessage);
    if (thread.title === 'Новый чат' || /^Новый чат/.test(thread.title) || !thread.title) {
      thread.title = truncate(clean.trim() || files[0]?.name || 'Новый чат', 60);
    }
    thread.updatedAt = new Date().toISOString();
    thread.draft = '';
    thread.draftAttachments = [];
    thread.markedUnread = false;
    this.store.save();
    this.emitState();
    this.runAgent(thread.id).catch(() => {});
    return { queued: false, threadID: thread.id };
  }

  async sendMessageToThread(threadID, text) {
    return this.sendMessage({ threadID, text });
  }

  updateQueuedMessage(threadID, itemID, text) {
    const thread = this.state.threads.find((t) => t.id === threadID);
    if (!thread) return false;
    const item = (thread.queue || []).find((q) => q.id === itemID);
    if (!item) return false;
    const clean = String(text || '').trim();
    if (!clean) throw new Error('Пустое сообщение в очереди.');
    item.text = clean;
    this.store.save();
    this.emitState();
    return true;
  }

  removeQueuedMessage(threadID, itemID) {
    const thread = this.state.threads.find((t) => t.id === threadID);
    if (!thread) return false;
    const before = (thread.queue || []).length;
    thread.queue = (thread.queue || []).filter((q) => q.id !== itemID);
    if (thread.queue.length === before) return false;
    this.store.save();
    this.emitState();
    return true;
  }

  jobSnapshot(jobID) {
    const job = this.jobs.get(String(jobID || ''));
    if (!job) return null;
    return {
      id: job.id,
      title: job.title,
      status: job.status,
      exitCode: job.exitCode,
      command: job.command,
      cwd: job.cwd,
      startedAt: job.startedAt,
      finishedAt: job.finishedAt,
      output: job.output || ''
    };
  }

  killBackgroundJob(jobID) {
    try {
      this.jobs.kill(String(jobID || ''));
      this.emit('jobs:changed', this.jobs.list());
      this.emitState();
      return true;
    } catch { return false; }
  }

  clearFinishedJobs() {
    for (const [id, job] of [...this.jobs.jobs.entries()]) {
      if (job.status !== 'running') this.jobs.jobs.delete(id);
    }
    this.emit('jobs:changed', this.jobs.list());
    this.emitState();
    return true;
  }

  pauseAgent(threadID = null) {
    const id = threadID || this.state.selectedThreadID;
    const running = id ? this.runningAgents.get(id) : null;
    if (!running || running.paused) return false;
    running.paused = true;
    running.pausedAt = Date.now();
    this.emit('chat:running', { threadID: id, running: true, paused: true });
    this.emitState();
    return true;
  }

  resumeAgent(threadID = null) {
    const id = threadID || this.state.selectedThreadID;
    const running = id ? this.runningAgents.get(id) : null;
    if (!running || !running.paused) return false;
    running.paused = false;
    running.pausedAt = null;
    const waiters = running.pauseWaiters ? running.pauseWaiters.splice(0) : [];
    for (const resolve of waiters) { try { resolve(); } catch {} }
    this.emit('chat:running', { threadID: id, running: true, paused: false });
    this.emitState();
    return true;
  }

  isAgentPaused(threadID = null) {
    const id = threadID || this.state.selectedThreadID;
    const running = id ? this.runningAgents.get(id) : null;
    return !!(running && running.paused);
  }

  waitWhilePaused(threadID, signal) {
    const running = this.runningAgents.get(threadID);
    if (!running || !running.paused) {
      if (signal && signal.aborted) {
        const error = new Error('Запрос отменён пользователем.');
        error.name = 'AbortError';
        return Promise.reject(error);
      }
      return Promise.resolve();
    }
    return new Promise((resolve, reject) => {
      running.pauseWaiters = running.pauseWaiters || [];
      const onAbort = () => {
        const error = new Error('Запрос отменён пользователем.');
        error.name = 'AbortError';
        reject(error);
      };
      if (signal) {
        if (signal.aborted) { onAbort(); return; }
        signal.addEventListener('abort', onAbort, { once: true });
      }
      running.pauseWaiters.push(() => {
        if (signal) signal.removeEventListener('abort', onAbort);
        if (signal && signal.aborted) { onAbort(); return; }
        resolve();
      });
    });
  }

  stopAgent(threadID = null) {
    const id = threadID || this.state.selectedThreadID;
    const running = id ? this.runningAgents.get(id) : null;
    let stopped = false;
    if (running) {
      running.paused = false;
      running.abortController.abort();
      const target = id ? this.state.threads.find((t) => t.id === id) : null;
      if (target && Array.isArray(target.queue) && target.queue.length) {
        target.queue = [];
      }
      stopped = true;
    }
    for (const run of this.state.subagentRuns || []) {
      if (run.status === 'running' && (!id || run.parentThreadID === id)) {
        const entry = this.agents.get(run.id);
        if (entry && entry.abortController) entry.abortController.abort();
        run.status = 'cancelled';
        run.finishedAt = new Date().toISOString();
        run.errorNotice = 'Остановлено пользователем.';
        stopped = true;
      }
    }
    for (const [questionID, pending] of [...this.pendingQuestions.entries()]) {
      if (!id || pending.threadID === id) {
        this.pendingQuestions.delete(questionID);
        try { pending.resolve({ answers: {}, skipped: true }); } catch {}
        this.emit('question:answered', { id: questionID });
        stopped = true;
      }
    }
    if (stopped) {
      this.store.save();
      this.emitState();
      this.emit('agents:changed', this.listAgents());
    }
    return stopped;
  }

  retryLastTurn(threadID = null) {
    const id = threadID || this.state.selectedThreadID;
    const thread = id ? this.state.threads.find((t) => t.id === id) : null;
    if (!thread || this.runningAgents.has(thread.id)) return false;
    while (thread.messages.length && thread.messages[thread.messages.length - 1].role === 'assistant'
      && (thread.messages[thread.messages.length - 1].isError || !thread.messages[thread.messages.length - 1].usage || (thread.messages[thread.messages.length - 1].toolCalls || []).some((c) => !c.result))) {
      thread.messages.pop();
    }
    const last = thread.messages[thread.messages.length - 1];
    if (!last || last.role !== 'user') return false;
    this.store.save();
    this.emitState();
    this.runAgent(thread.id).catch(() => {});
    return true;
  }

  continueLastTurn(threadID = null) {
    const id = threadID || this.state.selectedThreadID;
    const thread = id ? this.state.threads.find((t) => t.id === id) : null;
    if (!thread || this.runningAgents.has(thread.id)) return false;
    const last = thread.messages[thread.messages.length - 1];
    if (!last || last.role !== 'assistant' || !last.isError || !(last.text || last.reasoning)) return false;
    let partialID = last.id;
    // Continue in place: keep the partial answer visible and ask the model to
    // pick up where it stopped, without resending the whole user turn.
    last.isError = false;
    last.errorNotice = null;
    last.finishedAt = last.finishedAt || new Date().toISOString();
    last.continuedFrom = partialID;
    thread.updatedAt = new Date().toISOString();
    this.store.save();
    this.emitState();
    this.runAgent(thread.id, { continuation: true, continuationMessageID: partialID }).catch(() => {});
    return true;
  }

  async compactThread(threadID = null, options = {}) {
    const id = threadID || this.state.selectedThreadID;
    const thread = id ? this.state.threads.find((t) => t.id === id) : null;
    if (!thread) return { compacted: false, message: 'Чат не найден.' };
    const messages = thread.messages || [];
    const start = Math.min(Math.max(0, Number(thread.compactedCount) || 0), messages.length);
    let lastUser = -1;
    for (let i = messages.length - 1; i >= start; i--) {
      if (messages[i].role === 'user') { lastUser = i; break; }
    }
    if (lastUser < 0) return { compacted: false, message: 'В этом чате ещё нечего сжимать.' };
    if (lastUser <= start) return { compacted: false, message: 'Контекст уже сжат до последнего хода.' };
    let summary = extractiveSummaryMessages(messages.slice(start, lastUser));
    let usedModel = false;
    if (this.state.config.llmCompact) {
      const selection = resolveSelection(this.state, thread);
      if (selection.model && (selection.apiKey || !/melon\.su$/i.test(selection.baseURL))) {
        const transcript = messages.slice(start, lastUser)
          .map((message) => `${message.role}: ${String(message.text || '').slice(0, 4000)}`)
          .join('\n\n')
          .slice(0, 60000);
        try {
          const result = await streamChat({
            selection: { ...selection, reasoningEffort: '', maxOutputTokens: 800 },
            messages: [
              { role: 'system', content: 'Сожми переписку в краткую сводку на языке пользователя: принятые решения, изменённые файлы, открытые вопросы. Не выдумывай факты.' },
              { role: 'user', content: transcript }
            ],
            signal: options.signal,
            maxTokens: 800
          });
          const text = String(result.content || '').trim();
          if (text) {
            summary = text.slice(0, 3500);
            usedModel = true;
          }
        } catch (error) {
          logger.log('warn', 'LLM-сжатие контекста не удалось', { error: formatError(error) });
        }
      }
    }
    if (summary) {
      const existing = String(thread.summary || '').trim();
      thread.summary = truncate(existing ? existing + '\n' + summary : summary, usedModel ? 6000 : 3000);
    }
    thread.compactedCount = lastUser;
    thread.updatedAt = new Date().toISOString();
    this.store.save();
    this.emitState();
    return { compacted: true, summary: thread.summary, compactedCount: lastUser, usedModel, compactedMessages: lastUser - start };
  }

  buildSystemPrompt(thread, selection) {
    const workspace = this.workspaceForThread(thread);
    const config = this.state.config;
    const mode = config.accessMode || 'workspaceWrite';
    const modeText = mode === 'readOnly' ? 'Только чтение' : (mode === 'fullAccess' ? 'Полный доступ' : 'Запись в рабочей области');
    const modeDetail = mode === 'readOnly'
      ? 'Инструменты с побочными эффектами скрыты и заблокированы; чтение, веб и браузер доступны.'
      : (mode === 'fullAccess'
        ? 'Файловые инструменты, workdir и present работают и вне рабочей папки; bash без песочницы.'
        : 'Файловые инструменты и workdir ограничены рабочей папкой; bash и pwsh выполняются без песочницы.');
    const project = thread && thread.projectID ? (this.state.projects || []).find((p) => p.id === thread.projectID) : null;
    const lines = [
      'Ты — Melon Harness, локальный ИИ-агент для разработки. Отвечай на языке пользователя кратко и по делу.',
      `Платформа: Linux (${process.arch}), версия приложения ${APP_VERSION}.`,
      `Режим доступа: «${modeText}». ${modeDetail}`,
      `Рабочая папка: ${workspace}`,
      `Текущая модель: ${selection.providerName} · ${selection.model}.`,
      `Дата и время: ${new Date().toLocaleString('ru-RU')}.`
    ];
    if (project) {
      lines.push(`Открытый проект: «${project.name}».`);
      if (Array.isArray(project.dependencies) && project.dependencies.length) {
        lines.push('Зависимости рабочей области (дополнительные папки проекта):\n' + project.dependencies.map((d) => '- ' + d).join('\n'));
      }
    } else {
      lines.push('Рабочая область по умолчанию (чат без проекта): это полноценная рабочая папка — файловые инструменты, терминал и present доступны в ней без привязки к проекту.');
    }
    try {
      const entries = fs.readdirSync(workspace, { withFileTypes: true })
        .filter((e) => !e.name.startsWith('.') && !['node_modules', 'dist', '.build'].includes(e.name))
        .slice(0, 40)
        .map((e) => (e.isDirectory() ? e.name + '/' : e.name));
      if (entries.length) lines.push('Содержимое корня (без тяжёлых папок):\n' + entries.join(', '));
    } catch {}
    if (config.planMode) {
      if (thread.planApproved) lines.push('Plan Mode: план утверждён пользователем — инструменты записи доступны.');
      else lines.push('Plan Mode включён: сначала составь короткий план и вызови exit_plan_mode для утверждения пользователем; инструменты записи недоступны до утверждения.');
    }
    if (thread.chatMode) {
      lines.push('Режим чата: инструменты отключены для этого чата. Отвечай только текстом, не вызывай инструменты.');
    } else if (config.toolsEnabled === false) {
      lines.push('Все инструменты выключены пользователем в настройках. Отвечай только текстом.');
    }
    if (thread.goal) lines.push(`Цель чата${thread.goalDone ? ' (выполнена)' : ''}: ${thread.goal}`);
    if (Array.isArray(thread.todos) && thread.todos.length) {
      lines.push('Список задач чата:\n' + thread.todos.map((t) => `- [${t.status}] ${t.content}`).join('\n'));
    }
    const toolLines = [];
    if (!thread.chatMode && config.toolsEnabled !== false) {
      for (const plugin of this.core.plugins()) {
        if (!(plugin.required || !(config.disabledPlugins || []).includes(plugin.id))) continue;
        const available = (plugin.tools || []).filter((name) => {
          const def = this.registry.definition(name);
          if (!def || !this.core.isToolListed(name)) return false;
          if (mode === 'readOnly' && def.mutating) return false;
          if (config.planMode && !thread.planApproved && def.mutating && def.name !== 'exit_plan_mode') return false;
          return true;
        });
        if (!(plugin.tools || []).length) continue;
        toolLines.push(`- ${plugin.title}: ${available.length ? available.join(', ') : 'инструменты недоступны в текущем режиме'}`);
      }
    }
    if (toolLines.length) lines.push('Инструменты (канонические имена; только доступные в текущем режиме):\n' + toolLines.join('\n'));
    const skills = this.listSkills();
    if (skills.length) {
      lines.push('Доступные навыки (загружай через skill(name), если задача совпадает с описанием):\n' + skills.slice(0, 60).map((s) => `- ${s.name}: ${s.description || 'без описания'}`).join('\n'));
    }
    lines.push('Правила работы: читай файлы перед изменением; используй инструменты вместо догадок; после правок проверяй результат; не выдумывай пути и факты; не выводи ключи и токены; для вопросов пользователю используй ask_user_question; для промежуточных планов используй todo_write; если инструмента нет в списке — не вызывай его.');
    for (const instructionFile of ['AGENTS.md', 'CLAUDE.md', '.melon/instructions.md']) {
      try {
        const file = path.join(workspace, instructionFile);
        if (fs.existsSync(file) && fs.statSync(file).isFile()) {
          const text = fs.readFileSync(file, 'utf8').trim();
          if (text) lines.push(`Инструкции проекта (${instructionFile}):\n${truncate(text, 5000)}`);
          break;
        }
      } catch {}
    }
    return lines.join('\n');
  }

  toolContext(thread, extra = {}) {
    const config = this.state.config;
    const workspaceRoot = this.workspaceForThread(thread);
    return {
      state: this.state,
      store: this.store,
      mcp: this.mcp,
      lsp: this.lsp,
      core: this.core,
      jobs: this.jobs,
      terminals: this.terminals,
      browser: this.browser,
      thread,
      workspaceRoot,
      defaultWorkspacePath: this.defaultWorkspacePath(),
      accessMode: config.accessMode || 'workspaceWrite',
      planModePending: !!config.planMode && !(thread && thread.planApproved),
      save: () => this.store.save(),
      onEvent: (event) => this.handleToolEvent(event),
      showInBrowser: (url) => this.emit('browser:show', { url }),
      askUserQuestion: (questions) => this.askUserQuestion(thread.id, questions),
      runSubagent: (task) => this.runSubagent(task, thread),
      runWorkflow: (params) => this.runWorkflow(thread, params),
      listAgents: () => this.listAgents(),
      getAgents: () => this.listAgents(),
      interruptSubagent: (agent) => this.interruptSubagent(agent),
      sendSubagentMessage: (agent, message) => this.sendSubagentMessage(agent, message),
      waitSubagents: (timeout) => this.waitSubagents(thread, timeout),
      sendToThread: (id, text) => this.sendMessage({ threadID: id, text }),
      ...extra
    };
  }

  handleToolEvent(event) {
    if (!event) return;
    if (event.type === 'state:changed') this.emitState();
    if (event.type === 'threads:changed') this.emitState();
  }

  askUserQuestion(threadID, questions, timeoutMs = 300000) {
    const id = uuid();
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pendingQuestions.delete(id);
        this.emit('question:answered', { id });
        resolve({ answers: {}, skipped: true });
      }, Math.max(1000, Number(timeoutMs) || 300000));
      this.pendingQuestions.set(id, {
        threadID,
        resolve: (payload) => {
          clearTimeout(timer);
          if (payload && typeof payload === 'object' && (payload.answers != null || payload.skipped != null)) {
            resolve({ answers: payload.answers && typeof payload.answers === 'object' ? payload.answers : {}, skipped: !!payload.skipped });
          } else {
            resolve({ answers: payload && typeof payload === 'object' ? payload : {}, skipped: false });
          }
        },
        reject: (error) => { clearTimeout(timer); reject(error); }
      });
      this.emit('question:ask', { id, threadID, questions });
    });
  }

  answerQuestion({ id, answers, skipped = false }) {
    const pending = this.pendingQuestions.get(id);
    if (!pending) return false;
    this.pendingQuestions.delete(id);
    pending.resolve({ answers: answers || {}, skipped: !!skipped });
    this.emit('question:answered', { id });
    return true;
  }

  cancelSubagentsForThread(threadID, notice = 'Остановлено.') {
    let cancelled = false;
    for (const run of this.state.subagentRuns || []) {
      if (run.status === 'running' && run.parentThreadID === threadID) {
        const entry = this.agents.get(run.id);
        if (entry && entry.abortController) {
          try { entry.abortController.abort(); } catch {}
        }
        run.status = 'cancelled';
        run.finishedAt = new Date().toISOString();
        run.errorNotice = notice;
        cancelled = true;
      }
    }
    if (cancelled) this.emit('agents:changed', this.listAgents());
    return cancelled;
  }

  findSubagentRun(raw) {
    const value = String(raw || '').trim().toLowerCase();
    if (!value) return null;
    const runs = this.state.subagentRuns || [];
    return runs.find((r) => r.id.toLowerCase() === value)
      || runs.find((r) => r.id.toLowerCase().startsWith(value))
      || runs.slice().reverse().find((r) => String(r.name || '').toLowerCase() === value || String(r.description || '').toLowerCase() === value)
      || null;
  }

  listAgents() {
    return (this.state.subagentRuns || []).map((run) => ({
      id: run.id,
      path: run.name || run.id.slice(0, 8),
      name: run.name || (run.description || 'агент').slice(0, 32),
      title: run.name || run.description || 'Субагент',
      description: run.description || '',
      status: run.status === 'running' ? 'running' : 'inactive',
      parentThreadID: run.parentThreadID,
      modelID: run.modelID,
      errorNotice: run.errorNotice || null
    }));
  }

  async interruptSubagent(raw) {
    const run = this.findSubagentRun(raw);
    if (!run) throw new Error(`Агент «${raw}» не найден.`);
    const entry = this.agents.get(run.id);
    if (entry && entry.abortController) entry.abortController.abort();
    if (run.status === 'running') {
      run.status = 'cancelled';
      run.finishedAt = new Date().toISOString();
      run.errorNotice = 'Остановлено пользователем.';
      this.store.save();
      this.emitState();
    }
    return `Агенту «${run.name || run.description || run.id}» отправлена просьба остановиться.`;
  }

  resolveSubagentSelection(task, parentThread) {
    const config = this.state.config;
    const wanted = String(task && task.model || config.subagentModel || '').trim();
    if (!wanted) return resolveSelection(this.state, parentThread);
    const configuredProviderID = String(config.subagentProviderID || '').trim();
    if (configuredProviderID) {
      const provider = (config.providers || []).find((p) => p && p.id === configuredProviderID && p.enabled !== false);
      if (provider) {
        return resolveSelection(this.state, parentThread, { providerID: provider.id, modelID: wanted });
      }
    }
    for (const provider of config.providers || []) {
      if (provider && provider.enabled !== false && (provider.models || []).includes(wanted)) {
        return resolveSelection(this.state, parentThread, { providerID: provider.id, modelID: wanted });
      }
    }
    return { ...resolveSelection(this.state, parentThread, { providerID: null }), model: wanted };
  }

  subagentSystemPrompt(parentThread, selection) {
    const config = this.state.config;
    const workspace = this.workspaceForThread(parentThread);
    const mode = config.accessMode || 'workspaceWrite';
    const lines = [
      'Ты — субагент Melon Harness. Выполни порученную задачу самостоятельно и верни короткий итог: что сделано, что проверено, какие файлы затронуты и что осталось. Работай в той же рабочей папке, не задавай вопросов пользователю, не вызывай subagent внутри субагента и не делай коммиты без просьбы. Используй только доступные инструменты включённых плагинов. Твой чат виден в правом сайдбаре родительского приложения. Отвечай на языке пользователя.',
      `Режим доступа: «${mode}».`,
      `Рабочая папка: ${workspace}.`,
      `Модель: ${selection.providerName} · ${selection.model}.`
    ];
    if (config.planMode) {
      lines.push(parentThread && parentThread.planApproved
        ? 'Plan Mode: план утверждён родителем — инструменты записи доступны.'
        : 'Plan Mode: план ещё не утверждён — инструменты записи недоступны до утверждения.');
    }
    return lines.join('\n');
  }

  async runSubagentLoop(run, parentThread) {
    const config = this.state.config;
    const abortController = new AbortController();
    this.agents.set(run.id, { id: run.id, name: run.name, status: 'running', abortController, parentThreadID: run.parentThreadID });
    run.status = 'running';
    run.finishedAt = null;
    run.errorNotice = null;
    this.emit('agents:changed', this.listAgents());
    const exclusions = new Set(['subagent', 'subagent_fork', 'subagent_oar', 'ask_user_question', 'interrupt_agent', 'send_message', 'wait_agent', 'ralph', 'workflow']);
    try {
      if (config.toolsEnabled === false) throw new Error('Инструменты отключены в настройках — субагент не может работать с проектом.');
      const selection = this.resolveSubagentSelection({ model: run.modelID }, parentThread);
      if (run.providerID) selection.providerID = run.providerID;
      run.modelID = selection.model;
      for (let round = 0; round < 8; round++) {
        if (abortController.signal.aborted) throw Object.assign(new Error('Субагент остановлен пользователем.'), { name: 'AbortError' });
        const roundIndex = Math.max(0, ...run.messages.filter((m) => m.role === 'assistant').map((m) => Number(m.round) || 0)) + 1;
        const assistant = {
          id: uuid(), role: 'assistant', text: '', reasoning: '', toolCalls: [],
          createdAt: new Date().toISOString(), finishedAt: null, isError: false, errorNotice: null, usage: null, attachments: [], round: roundIndex
        };
        run.messages.push(assistant);
        this.store.save();
        this.emitState();
        const ctx = this.toolContext(parentThread, { isSubagent: true, signal: abortController.signal });
        const schemas = this.registry.schemas({
          state: this.state, thread: parentThread,
          accessMode: config.accessMode || 'workspaceWrite',
          planModePending: !!config.planMode && !(parentThread && parentThread.planApproved),
          hasProject: true
        }).filter((schema) => schema && schema.function && !exclusions.has(schema.function.name));
        const systemPrompt = this.subagentSystemPrompt(parentThread, selection);
        const apiMessages = buildApiMessages({ messages: run.messages, compactedCount: 0 }, systemPrompt, [], {
          acceptImages: config.imagesInModel !== false,
          contextWindow: selection.contextWindow,
          threshold: 0.8,
          model: selection.model
        });
        const result = await streamChat({
          selection,
          messages: apiMessages,
          tools: schemas,
          signal: abortController.signal,
          maxTokens: Number(config.maxTokens) || 0,
          onDelta: (delta) => {
            if (delta.content) assistant.text += delta.content;
            if (delta.reasoning) assistant.reasoning += delta.reasoning;
            this.emit('subagent:delta', { id: run.id, parentThreadID: run.parentThreadID, messageID: assistant.id, ...delta });
          }
        });
        assistant.text = result.content;
        assistant.reasoning = result.reasoning;
        assistant.usage = result.usage;
        assistant.finishedAt = new Date().toISOString();
        if (Array.isArray(result.toolCalls) && result.toolCalls.length) {
          assistant.toolCalls = result.toolCalls.map((call) => ({ id: call.id, name: call.name, arguments: call.arguments || '{}', result: '', isError: false }));
        }
        this.store.save();
        this.emitState();
        if (!assistant.toolCalls.length) {
          run.status = 'completed';
          run.finishedAt = new Date().toISOString();
          this.store.save();
          this.emitState();
          this.emit('agents:changed', this.listAgents());
          return { content: assistant.text.trim() || '(субагент не вернул текст)', isError: false };
        }
        for (const call of assistant.toolCalls) {
          if (abortController.signal.aborted) throw Object.assign(new Error('Субагент остановлен пользователем.'), { name: 'AbortError' });
          let args = {};
          let argError = null;
          try { args = call.arguments && call.arguments.trim() ? JSON.parse(call.arguments) : {}; }
          catch (error) { argError = 'Некорректный JSON аргументов: ' + formatError(error); }
          const toolResult = argError ? { content: argError, isError: true } : await this.registry.execute(call.name, args, ctx);
          call.result = toolResult.content;
          call.isError = !!toolResult.isError;
          this.store.save();
          this.emitState();
        }
        if (round === 7) {
          assistant.errorNotice = 'Достигнут лимит 8 раундов субагента';
          assistant.isError = true;
        }
      }
      run.status = 'completed';
      run.finishedAt = new Date().toISOString();
      const last = [...run.messages].reverse().find((m) => m.role === 'assistant' && m.text);
      return { content: (last && last.text.trim()) || '(субагент завершил работу)', isError: false };
    } catch (error) {
      const aborted = error && error.name === 'AbortError';
      run.status = aborted ? 'cancelled' : 'failed';
      run.finishedAt = new Date().toISOString();
      run.errorNotice = formatError(error);
      const last = run.messages[run.messages.length - 1];
      if (last && last.role === 'assistant' && !last.finishedAt) {
        last.isError = true;
        last.errorNotice = run.errorNotice;
        last.finishedAt = run.finishedAt;
      }
      this.store.save();
      this.emitState();
      this.emit('agents:changed', this.listAgents());
      return { content: 'Ошибка субагента: ' + run.errorNotice, isError: true };
    } finally {
      this.agents.delete(run.id);
    }
  }

  async runSubagent(task, parentThread) {
    const id = uuid();
    const existingNames = new Set((this.state.subagentRuns || []).map((r) => String(r.name || '').toLowerCase()));
    let name = String(task.name || '').trim();
    if (!name) {
      let n = 1;
      while (existingNames.has('agent-' + n)) n++;
      name = 'agent-' + n;
    }
    const description = String(task.description || 'Субагент').trim();
    const prompt = String(task.prompt || '').trim();
    if (!prompt) return { content: 'Не указан prompt субагента.', isError: true };
    const selection = this.resolveSubagentSelection(task, parentThread);
    const workspace = this.workspaceForThread(parentThread);
    const project = parentThread && parentThread.projectID ? (this.state.projects || []).find((p) => p.id === parentThread.projectID) : null;
    const initialText = `Имя субагента: ${name}.\nЗадача: ${description}\n${project ? 'Проект' : 'Рабочая область по умолчанию'}: «${project ? project.name : 'Рабочая область'}» · рабочая папка: ${workspace}\n\n${prompt}`;
    const run = {
      id,
      parentThreadID: parentThread ? parentThread.id : null,
      name,
      description,
      prompt,
      modelID: selection.model,
      providerID: selection.providerID,
      status: 'running',
      messages: [{
        id: uuid(), role: 'user', text: initialText, attachments: [], reasoning: '', toolCalls: [],
        createdAt: new Date().toISOString(), finishedAt: null, isError: false, errorNotice: null, usage: null, round: 0
      }],
      startedAt: new Date().toISOString(),
      finishedAt: null,
      usage: null,
      errorNotice: null
    };
    if (!Array.isArray(this.state.subagentRuns)) this.state.subagentRuns = [];
    this.state.subagentRuns.push(run);
    this.store.save();
    this.emit('agents:changed', this.listAgents());
    return await this.runSubagentLoop(run, parentThread);
  }

  async sendSubagentMessage(rawAgent, message) {
    const run = this.findSubagentRun(rawAgent);
    if (!run) throw new Error(`Агент «${rawAgent}» не найден.`);
    const text = String(message || '').trim();
    if (!text) throw new Error('Пустое сообщение агенту.');
    run.messages.push({
      id: uuid(), role: 'user', text, attachments: [], reasoning: '', toolCalls: [],
      createdAt: new Date().toISOString(), finishedAt: null, isError: false, errorNotice: null, usage: null, round: 0
    });
    if (run.status === 'running') {
      this.store.save();
      this.emitState();
      return `Сообщение доставлено работающему агенту «${run.name || run.description}» на следующий шаг.`;
    }
    const parentThread = (this.state.threads || []).find((t) => t.id === run.parentThreadID) || this.activeThread();
    this.runSubagentLoop(run, parentThread).catch(() => {});
    return `Сообщение доставлено агенту «${run.name || run.description}» — начат новый ход.`;
  }

  async waitSubagents(parentThread, timeoutMs = 30000) {
    const parentID = parentThread ? parentThread.id : null;
    const deadline = Date.now() + Math.min(300000, Math.max(100, timeoutMs));
    while (Date.now() < deadline) {
      const running = (this.state.subagentRuns || []).filter((r) => r.parentThreadID === parentID && r.status === 'running');
      if (!running.length) {
        const recent = (this.state.subagentRuns || []).filter((r) => r.parentThreadID === parentID).slice(-8);
        const summary = recent.map((r) => `${r.name || r.description}: ${r.status}`).join(', ');
        return 'timedOut: false\nАктивных агентов нет.' + (summary ? ' Последние: ' + summary : '');
      }
      await new Promise((resolve) => setTimeout(resolve, 200));
    }
    const running = (this.state.subagentRuns || []).filter((r) => r.parentThreadID === parentID && r.status === 'running');
    return 'timedOut: true\nВыполняются: ' + (running.length ? running.map((r) => r.name || r.description).join(', ') : 'нет');
  }

  validateWorkflowSchema(value, schema, pathName = 'result') {
    if (!schema || typeof schema !== 'object') return true;
    if (Array.isArray(schema.oneOf)) return schema.oneOf.some((option) => this.validateWorkflowSchema(value, option, pathName));
    if (Object.prototype.hasOwnProperty.call(schema, 'const') && value !== schema.const) throw new Error(`${pathName}: ожидается ${JSON.stringify(schema.const)}`);
    if (Array.isArray(schema.enum) && !schema.enum.includes(value)) throw new Error(`${pathName}: значение не из enum`);
    if (schema.type) {
      const types = Array.isArray(schema.type) ? schema.type : [schema.type];
      const okType = types.some((type) => {
        if (type === 'null') return value === null;
        if (type === 'array') return Array.isArray(value);
        if (type === 'object') return value && typeof value === 'object' && !Array.isArray(value);
        if (type === 'integer') return Number.isInteger(value);
        if (type === 'number') return typeof value === 'number' && Number.isFinite(value);
        return typeof value === type;
      });
      if (!okType) throw new Error(`${pathName}: неверный тип, ожидается ${types.join('/')}`);
    }
    if (schema.type === 'object' && value && typeof value === 'object') {
      for (const req of schema.required || []) {
        if (!Object.prototype.hasOwnProperty.call(value, req)) throw new Error(`${pathName}.${req}: обязательное поле`);
      }
      if (schema.additionalProperties === false && schema.properties) {
        for (const key of Object.keys(value)) {
          if (!Object.prototype.hasOwnProperty.call(schema.properties, key)) throw new Error(`${pathName}.${key}: лишнее поле`);
        }
      }
      if (schema.properties) {
        for (const [key, sub] of Object.entries(schema.properties)) {
          if (Object.prototype.hasOwnProperty.call(value, key)) this.validateWorkflowSchema(value[key], sub, `${pathName}.${key}`);
        }
      }
    }
    if (schema.type === 'array' && Array.isArray(value) && schema.items) {
      value.forEach((item, index) => this.validateWorkflowSchema(item, schema.items, `${pathName}[${index}]`));
    }
    return true;
  }

  async runWorkflow(parentThread, { script, meta = {}, args = {} } = {}) {
    const workflowName = String(meta.name || 'workflow');
    const logs = [];
    let phaseTitle = '';
    let agentCalls = 0;
    const started = Date.now();
    const parentID = parentThread ? parentThread.id : null;
    const vm = require('vm');
    const maxAgents = 32;
    const agentHook = async (prompt, opts = {}) => {
      if (typeof prompt !== 'string' || !prompt.trim()) throw new Error('workflow.agent(prompt): prompt должен быть непустой строкой.');
      if (++agentCalls > maxAgents) throw new Error(`workflow: превышен лимит ${maxAgents} вызовов agent().`);
      if (opts && typeof opts === 'object' && opts.schema && (typeof opts.schema !== 'object' || Array.isArray(opts.schema) || opts.schema.type !== 'object')) {
        throw new Error('workflow.agent: opts.schema должен быть JSON Schema с type: "object".');
      }
      const result = await this.runSubagent({
        description: opts.label || `${workflowName} · шаг ${agentCalls}`,
        prompt,
        model: opts.model,
        phase: phaseTitle || undefined
      }, parentThread);
      if (result.isError) return null;
      if (!opts || !opts.schema) return result.content;
      const text = String(result.content || '');
      const fence = text.match(/```(?:json)?\s*([\s\S]*?)```/i);
      let parsed;
      try { parsed = JSON.parse(fence ? fence[1] : text); } catch { throw new Error('workflow.agent: ответ субагента не JSON для opts.schema.'); }
      this.validateWorkflowSchema(parsed, opts.schema);
      return parsed;
    };
    const sandbox = {
      args,
      agent: agentHook,
      phase: (title) => { phaseTitle = String(title || ''); logs.push('Фаза: ' + phaseTitle); },
      log: (message) => { if (logs.length < 500) logs.push(String(message)); },
      pipeline: async (items, ...stages) => {
        if (!Array.isArray(items)) throw new Error('workflow.pipeline: items должен быть массивом.');
        if (items.length > 64) throw new Error('workflow.pipeline: максимум 64 элемента.');
        return await Promise.all(items.map(async (item, index) => {
          let prev = item;
          for (const stage of stages) {
            if (typeof stage !== 'function') throw new Error('workflow.pipeline: стадия должна быть функцией.');
            try { prev = await stage(prev, item, index); }
            catch { return null; }
          }
          return prev;
        }));
      },
      parallel: async (thunks) => {
        if (!Array.isArray(thunks)) throw new Error('workflow.parallel: thunks должен быть массивом.');
        if (thunks.length > 32) throw new Error('workflow.parallel: максимум 32 задачи.');
        return await Promise.all(thunks.map(async (thunk) => {
          if (typeof thunk !== 'function') throw new Error('workflow.parallel: элемент должен быть функцией.');
          try { return await thunk(); } catch { return null; }
        }));
      },
      console: { log: (...items) => { if (logs.length < 500) logs.push(items.map((x) => typeof x === 'string' ? x : JSON.stringify(x)).join(' ')); } },
      JSON, Math, Date, String, Number, Boolean, Array, Object, RegExp, Error
    };
    sandbox.console.info = sandbox.console.log;
    sandbox.console.warn = sandbox.console.log;
    sandbox.console.error = sandbox.console.log;
    let resultValue;
    let failure = null;
    try {
      const runner = vm.runInNewContext(`(async () => {\n${script}\n})()`, sandbox, { timeout: 5000 });
      resultValue = await Promise.race([
        runner,
        new Promise((_, reject) => setTimeout(() => reject(new Error('workflow: превышен таймаут 10 минут.')), 600000).unref?.())
      ]);
    } catch (error) {
      failure = formatError(error);
    }
    const lines = [];
    if (logs.length) lines.push('Журнал:\n' + logs.join('\n'));
    if (failure) lines.push('Ошибка: ' + failure);
    let resultText = '';
    if (resultValue !== undefined && resultValue !== null) {
      if (typeof resultValue === 'string') resultText = resultValue;
      else { try { resultText = JSON.stringify(resultValue, null, 2); } catch { resultText = String(resultValue); } }
    }
    lines.push('Результат: ' + (resultText ? truncate(resultText, 12000) : '(пусто)'));
    lines.push(`Workflow «${workflowName}» · вызовов agent(): ${agentCalls} · ${Math.round((Date.now() - started) / 1000)} с`);
    return failure ? { content: lines.join('\n'), isError: true } : { content: lines.join('\n'), isError: false };
  }

  async runAgent(threadID, options = {}) {
    if (this.runningAgents.has(threadID)) return;
    const thread = this.state.threads.find((t) => t.id === threadID);
    if (!thread) return;
    const abortController = new AbortController();
    this.runningAgents.set(threadID, { abortController, startedAt: Date.now(), paused: false, pauseWaiters: [] });
    this.emit('chat:running', { threadID, running: true });
    let finishedByAbort = false;
    let roundIndex = Math.max(0, ...thread.messages.filter((m) => m.role === 'assistant').map((m) => Number(m.round) || 0));
    let continuationPending = !!options.continuation;
    const maxSteps = Math.min(64, Math.max(1, Number(this.state.config.maxToolSteps) || 32));
    try {
      for (let step = 0; step < maxSteps; step++) {
        if (abortController.signal.aborted) { finishedByAbort = true; break; }
        const running = this.runningAgents.get(threadID);
        if (running) { running.step = step + 1; running.maxSteps = maxSteps; }
        this.emit('chat:progress', { threadID, step: step + 1, maxSteps });
        const selection = resolveSelection(this.state, thread);
        if (!selection.model) throw new Error('Не выбрана модель. Откройте выбор модели в правом верхнем углу.');
        if (!selection.apiKey && /melon\.su$/i.test(new URL(selection.baseURL).hostname)) {
          throw new Error('Войдите в аккаунт Melon API или добавьте API-ключ в «Настройки → Общие».');
        }
        const config = this.state.config;
        if (step === 0 && config.llmCompact) {
          const info = this.contextInfo(thread);
          if (info.percent >= info.threshold && info.canCompact) {
            try {
              const compacted = await this.compactThread(thread.id, { auto: true, signal: abortController.signal });
              if (compacted && compacted.compacted) {
                this.emit('chat:notice', { threadID: thread.id, message: `Контекст сжат автоматически (${compacted.compactedMessages || 0} сообщений)` });
              }
            } catch (error) {
              logger.log('warn', 'Автосжатие контекста не удалось', { error: formatError(error) });
            }
          }
        }
        const ctx = this.toolContext(thread, { signal: abortController.signal });
        const tools = this.registry.schemas({
          state: this.state,
          thread,
          accessMode: config.accessMode || 'workspaceWrite',
          planModePending: !!config.planMode && !thread.planApproved,
          hasProject: true
        });
        const systemPrompt = this.buildSystemPrompt(thread, selection);
        const continuationMessages = continuationPending
          ? [{ role: 'user', content: 'Продолжи ответ с того места, где он оборвался. Не повторяй уже написанное и заверши мысль.' }]
          : [];
        continuationPending = false;
        const apiMessages = buildApiMessages(thread, systemPrompt, continuationMessages, {
          acceptImages: config.imagesInModel !== false,
          contextWindow: selection.contextWindow,
          threshold: 0.8,
          model: selection.model
        });

        roundIndex++;
        const assistant = {
          id: uuid(),
          role: 'assistant',
          text: '',
          reasoning: '',
          toolCalls: [],
          createdAt: new Date().toISOString(),
          finishedAt: null,
          isError: false,
          errorNotice: null,
          usage: null,
          attachments: [],
          round: roundIndex
        };
        thread.messages.push(assistant);
        thread.updatedAt = assistant.createdAt;
        this.emitState();
        this.emit('chat:round', { threadID, messageID: assistant.id, round: roundIndex });

        let result;
        try {
          this.agentMetrics.requests++;
          await this.waitWhilePaused(threadID, abortController.signal);
          result = await streamChat({
            selection,
            messages: apiMessages,
            tools,
            signal: abortController.signal,
            gate: () => this.waitWhilePaused(threadID, abortController.signal),
            maxTokens: Number(config.maxTokens) || 0,
            onRetry: () => { this.agentMetrics.retries++; },
            onDelta: (delta) => {
              if (delta.content) assistant.text += delta.content;
              if (delta.reasoning) assistant.reasoning += delta.reasoning;
              this.emit('chat:delta', { threadID, messageID: assistant.id, ...delta });
            }
          });
        } catch (error) {
          if (error && (error.name === 'StreamTimeoutError' || error.code === 'STREAM_TIMEOUT' || error.code === 'STREAM_TOTAL_TIMEOUT')) {
            this.agentMetrics.timeouts++;
          }
          if (error && error.name === 'AbortError') {
            finishedByAbort = true;
            if (!assistant.text && !assistant.reasoning) {
              assistant.isError = true;
              assistant.errorNotice = 'Запрос остановлен пользователем';
              assistant.finishedAt = new Date().toISOString();
            } else {
              assistant.finishedAt = new Date().toISOString();
            }
            this.markIncompleteToolCalls(assistant, 'Запрос остановлен пользователем');
            this.store.save();
            this.emitState();
            break;
          }
          throw error;
        }
        assistant.text = result.content;
        assistant.reasoning = result.reasoning;
        assistant.usage = result.usage;
        if (Array.isArray(result.toolCalls) && result.toolCalls.length) {
          assistant.toolCalls = result.toolCalls.map((call) => ({
            id: call.id,
            name: call.name,
            arguments: call.arguments || '{}',
            result: '',
            isError: false
          }));
        }
        assistant.finishedAt = new Date().toISOString();
        this.store.save();
        this.emitState();

        if (!assistant.toolCalls.length) {
          break;
        }

        const batches = batchToolCalls(assistant.toolCalls, isParallelSafeTool, 3);
        for (const batch of batches) {
          if (abortController.signal.aborted) { finishedByAbort = true; break; }
          await this.waitWhilePaused(threadID, abortController.signal);
          if (batch.length > 1) {
            const executions = await runWithConcurrency(batch, 3, (call) => this.executeOneToolCall(call, ctx));
            for (let index = 0; index < batch.length; index++) {
              const call = batch[index];
              const execution = executions[index];
              this.applyToolCallResult(call, execution.toolResult, execution.durationMs);
              assistant.updatedAt = new Date().toISOString();
              this.emit('chat:tool', { threadID, messageID: assistant.id, toolCall: call });
              this.store.save();
              this.emitState();
            }
          } else {
            const call = batch[0];
            const execution = await this.executeOneToolCall(call, ctx);
            this.applyToolCallResult(call, execution.toolResult, execution.durationMs);
            assistant.updatedAt = new Date().toISOString();
            this.emit('chat:tool', { threadID, messageID: assistant.id, toolCall: call });
            this.store.save();
            this.emitState();
          }
          if (abortController.signal.aborted) { finishedByAbort = true; break; }
        }
        if (finishedByAbort) {
          this.markIncompleteToolCalls(assistant, 'Запрос остановлен пользователем');
          this.store.save();
          this.emitState();
          break;
        }
        if (step === maxSteps - 1) {
          thread.messages.push({
            id: uuid(), role: 'assistant', text: '', reasoning: '', toolCalls: [],
            createdAt: new Date().toISOString(), finishedAt: new Date().toISOString(),
            isError: true, errorNotice: `Достигнут лимит ${maxSteps} раундов инструментов`, usage: null, attachments: [], round: roundIndex + 1
          });
          this.emitState();
        }
      }
    } catch (error) {
      const last = thread.messages[thread.messages.length - 1];
      const partial = error && error.partial ? error.partial : null;
      let message = formatError(error);
      if (partial) {
        if (last && last.role === 'assistant' && !last.finishedAt) {
          if (partial.content) last.text = partial.content;
          if (partial.reasoning) last.reasoning = partial.reasoning;
          if (partial.usage) last.usage = partial.usage;
        }
        if (!message.includes('Частичный ответ')) message += ' Частичный ответ сохранён — можно нажать «Продолжить» или «Повторить».';
      }
      if (last && last.role === 'assistant' && !last.finishedAt) {
        last.isError = true;
        last.errorNotice = message;
        last.finishedAt = new Date().toISOString();
        this.markIncompleteToolCalls(last, message);
      } else if (!(last && last.role === 'assistant' && last.isError && last.errorNotice === message)) {
        thread.messages.push({
          id: uuid(), role: 'assistant', text: '', reasoning: '', toolCalls: [],
          createdAt: new Date().toISOString(), finishedAt: new Date().toISOString(),
          isError: true, errorNotice: message, usage: null, attachments: [], round: roundIndex + 1
        });
      }
      this.store.save();
      this.store.flush();
      logger.log('warn', 'Ошибка агента', { threadID, message });
      this.emit('chat:error', { threadID, message });
    } finally {
      const finishedRunning = this.runningAgents.get(threadID);
      if (finishedRunning) finishedRunning.paused = false;
      this.runningAgents.delete(threadID);
      this.cancelSubagentsForThread(threadID, 'Родительский агент завершил работу.');
      thread.updatedAt = new Date().toISOString();
      if (Array.isArray(thread.todos)) {
        for (const todo of thread.todos) {
          if (todo.status === 'in_progress') todo.status = 'pending';
        }
      }
      if (!finishedByAbort && this.state.selectedThreadID === threadID) {
        const lastAssistant = [...thread.messages].reverse().find((m) => m.role === 'assistant');
        if (lastAssistant && !lastAssistant.isError) thread.lastReadAt = new Date().toISOString();
      }
      this.store.save();
      this.emit('chat:running', { threadID, running: false });
      this.emitState();
      const last = thread.messages[thread.messages.length - 1];
      if (last && last.role === 'assistant' && this.state.config.notificationsEnabled !== false && !finishedByAbort && !thread.muted) {
        this.notifier('Melon Harness', last.isError ? (last.errorNotice || 'Ошибка агента') : 'Агент завершил ответ');
      }
      if (Array.isArray(thread.queue) && thread.queue.length && !finishedByAbort && !this.runningAgents.has(threadID)) {
        setTimeout(() => { this.processQueuedMessage(threadID); }, 80);
      }
    }
  }

  markIncompleteToolCalls(assistant, notice) {
    for (const call of assistant.toolCalls || []) {
      if (call.result == null || call.result === '') {
        call.result = notice || 'Запрос прерван';
        call.isError = true;
      }
    }
  }

  processQueuedMessage(threadID) {
    if (this.runningAgents.has(threadID)) return;
    const thread = this.state.threads.find((t) => t.id === threadID);
    if (!thread || !Array.isArray(thread.queue) || !thread.queue.length) return;
    const item = thread.queue.shift();
    this.store.save();
    this.sendMessage({ threadID, text: item.text, attachments: item.attachments || [] }).catch((error) => {
      this.emit('chat:error', { threadID, message: formatError(error) });
    });
  }

  // MARK: - Account

  accountBaseURL() {
    return this.state.config.baseURL || 'https://api.melon.su/v1';
  }

  async accountStartOTP(email) {
    return await this.account.startEmailOTP(email, this.accountBaseURL());
  }

  async accountVerifyOTP(challengeID, code) {
    const result = await this.account.verifyEmailOTP(challengeID, code, this.accountBaseURL());
    if (result.outcome === 'signedIn') await this.finishAccountSignIn();
    return result.outcome === 'signedIn' ? { outcome: 'signedIn', account: this.accountSummary() } : result;
  }

  async accountVerifyTwoFactor(flowToken, code) {
    const result = await this.account.verifyTwoFactor(flowToken, code, this.accountBaseURL());
    await this.finishAccountSignIn();
    return { outcome: 'signedIn', account: this.accountSummary() };
  }

  async finishAccountSignIn() {
    try { await this.account.fetchAccount(this.accountBaseURL()); } catch {}
    try {
      const key = await this.account.ensureAPIKey(this.accountBaseURL());
      if (key) this.state.config.apiKey = key;
    } catch {}
    this.store.save();
    this.emitState();
  }

  async accountRefresh() {
    await this.account.fetchAccount(this.accountBaseURL());
    if (!this.state.config.apiKey) {
      try {
        const key = await this.account.ensureAPIKey(this.accountBaseURL());
        if (key) this.state.config.apiKey = key;
      } catch {}
    }
    this.store.save();
    this.emitState();
    return this.accountSummary();
  }

  async accountCheckIn() {
    const bonus = await this.account.checkInBonus(this.accountBaseURL());
    this.store.save();
    this.emitState();
    return bonus;
  }

  async accountSignOut() {
    await this.account.signOut(this.accountBaseURL());
    this.state.config.apiKey = '';
    this.store.save();
    this.emitState();
    return this.accountSummary();
  }

  // MARK: - Updates

  setCoreUpdateURL(url) {
    const ok = this.core.setUpdateURL(url);
    this.emitState();
    return { ok, ...this.core.status() };
  }

  async checkCoreUpdates() {
    const completed = await this.core.checkForUpdates();
    this.emitState();
    return { completed, ...this.core.status() };
  }

  async applyCoreUpdate() {
    const applied = await this.core.applyAvailable();
    this.invalidateRuntimeCache();
    this.emitState();
    return { applied, ...this.core.status() };
  }

  async checkUpdates(manual = false) {
    const available = await this.updater.check(manual);
    this.emitState();
    return { available, version: this.updater.availableVersion, phase: this.updater.phase };
  }

  async installUpdate() {
    const result = await this.updater.downloadAndInstall();
    this.emitState();
    if (result.relaunch) {
      setTimeout(() => {
        try { require('electron').app.quit(); } catch {}
      }, 600);
    }
    return result;
  }

  // MARK: - Files, changes, terminal

  async listDirectory(relative = '') {
    const workspace = this.activeWorkspacePath();
    const target = relative ? resolveInside(workspace, relative, this.state.config.accessMode === 'fullAccess') : workspace;
    const stat = fs.existsSync(target) ? fs.statSync(target) : null;
    if (!stat || !stat.isDirectory()) throw new Error('Папка не найдена: ' + (relative || '.'));
    const entries = fs.readdirSync(target, { withFileTypes: true })
      .filter((e) => e.name !== '.DS_Store' && e.name !== '._.DS_Store')
      .map((e) => {
        const full = path.join(target, e.name);
        let size = 0;
        let mtime = 0;
        try { const st = fs.statSync(full); size = st.size; mtime = st.mtimeMs; } catch {}
        return {
          name: e.name,
          path: relative ? path.posix.join(relative.split(path.sep).join('/'), e.name) : e.name,
          isDir: e.isDirectory(),
          size,
          mtime
        };
      })
      .sort((a, b) => (a.isDir === b.isDir ? a.name.localeCompare(b.name) : (a.isDir ? -1 : 1)));
    return { path: relative || '', workspace, entries };
  }

  async readFile(relative) {
    const workspace = this.activeWorkspacePath();
    const target = resolveInside(workspace, relative, this.state.config.accessMode === 'fullAccess');
    const stat = fs.existsSync(target) ? fs.statSync(target) : null;
    if (!stat || !stat.isFile()) throw new Error('Файл не найден: ' + relative);
    const ext = fileExtension(target);
    if (isImagePath(target)) {
      const data = fs.readFileSync(target);
      const mime = { png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif', webp: 'image/webp', bmp: 'image/bmp', svg: 'image/svg+xml' }[ext] || 'application/octet-stream';
      return { kind: 'image', path: relative, dataUrl: `data:${mime};base64,${data.toString('base64')}`, size: stat.size };
    }
    const buf = fs.readFileSync(target);
    if (buf.includes(0)) return { kind: 'binary', path: relative, size: stat.size, note: 'Бинарный файл' };
    const text = buf.slice(0, 4_000_000).toString('utf8');
    return { kind: 'text', path: relative, content: text, size: stat.size, truncated: buf.length > 4_000_000 };
  }

  async writeFile(relative, content) {
    const workspace = this.activeWorkspacePath();
    if (this.state.config.accessMode === 'readOnly') throw new Error('Режим «Только чтение» не разрешает запись.');
    const target = resolveInside(workspace, relative, this.state.config.accessMode === 'fullAccess');
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, String(content ?? ''), 'utf8');
    return { path: relative, size: Buffer.byteLength(String(content ?? ''), 'utf8') };
  }

  async createEntry(relative, isDir = false) {
    const workspace = this.activeWorkspacePath();
    const target = resolveInside(workspace, relative, this.state.config.accessMode === 'fullAccess');
    if (fs.existsSync(target)) throw new Error('Уже существует: ' + relative);
    if (isDir) fs.mkdirSync(target, { recursive: true });
    else { fs.mkdirSync(path.dirname(target), { recursive: true }); fs.writeFileSync(target, '', 'utf8'); }
    return { path: relative, isDir };
  }

  async deleteEntry(relative) {
    const workspace = this.activeWorkspacePath();
    const target = resolveInside(workspace, relative, this.state.config.accessMode === 'fullAccess');
    if (!fs.existsSync(target)) throw new Error('Не найдено: ' + relative);
    fs.rmSync(target, { recursive: true, force: true });
    return { path: relative };
  }

  async renameEntry(relative, newName) {
    const workspace = this.activeWorkspacePath();
    if (this.state.config.accessMode === 'readOnly') throw new Error('Режим «Только чтение» не разрешает переименование.');
    const clean = String(newName || '').trim();
    if (!clean || clean === '.' || clean === '..' || clean.includes('/') || clean.includes('\\')) {
      throw new Error('Некорректное имя файла или папки.');
    }
    const source = resolveInside(workspace, relative, this.state.config.accessMode === 'fullAccess');
    if (!fs.existsSync(source)) throw new Error('Не найдено: ' + relative);
    const parent = path.dirname(source);
    const target = path.join(parent, clean);
    const rootReal = fs.realpathSync(workspace);
    const relTarget = path.relative(rootReal, target);
    if (relTarget.startsWith('..') || path.isAbsolute(relTarget)) throw new Error('Путь вне рабочей папки.');
    if (target !== source && fs.existsSync(target)) throw new Error('Уже существует: ' + clean);
    fs.renameSync(source, target);
    return { path: path.relative(rootReal, target).split(path.sep).join('/') };
  }

  async gitInit() {
    const workspace = this.activeWorkspacePath();
    if (fs.existsSync(path.join(workspace, '.git'))) return { initialized: false, already: true, workspace };
    if (this.state.config.accessMode === 'readOnly') throw new Error('Режим «Только чтение» не разрешает инициализировать git.');
    const git = process.env.MELON_GIT || 'git';
    const result = await runProcess(git, ['init'], { cwd: workspace, timeout: 30000 });
    if (result.error) throw new Error('Git недоступен: ' + formatError(result.error));
    if (result.status !== 0) throw new Error((result.stderr || 'git init завершился с ошибкой').trim());
    return { initialized: true, already: false, workspace };
  }

  async gitChanges() {
    const workspace = this.activeWorkspacePath();
    if (!fs.existsSync(path.join(workspace, '.git'))) return { isGit: false, workspace, branch: '', files: [] };
    const git = process.env.MELON_GIT || 'git';
    const status = await runProcess(git, ['-C', workspace, 'status', '--porcelain=v1', '-b'], { timeout: 30000 });
    if (status.error) return { isGit: true, workspace, error: 'Git недоступен: ' + formatError(status.error), files: [] };
    if (status.status !== 0) return { isGit: true, workspace, error: (status.stderr || 'git status завершился с ошибкой').trim(), files: [] };
    const remoteResult = await runProcess(git, ['-C', workspace, 'config', '--get', 'remote.origin.url'], { timeout: 10000 });
    let prURL = null;
    const remoteURL = String(remoteResult.stdout || '').trim();
    if (remoteURL) {
      const match = remoteURL.match(/github\.com[:/]([^/]+)\/([^/]+?)(?:\.git)?$/i);
      if (match) prURL = `https://github.com/${match[1]}/${match[2]}/pulls`;
    }
    const lines = String(status.stdout || '').split(/\r?\n/).filter(Boolean);
    let branch = '';
    const files = [];
    for (let i = 0; i < lines.length; i++) {
      if (lines[i].startsWith('## ')) { branch = lines[i].slice(3).trim(); continue; }
      const code = lines[i].slice(0, 2);
      const file = lines[i].slice(3).trim();
      files.push({ code, file });
    }
    const diff = await runProcess(git, ['-C', workspace, 'diff', '--no-color'], { timeout: 30000, maxBuffer: 4 * 1024 * 1024 });
    let diffText = String(diff.stdout || '');
    if (!diffText.trim()) {
      const staged = await runProcess(git, ['-C', workspace, 'diff', '--cached', '--no-color'], { timeout: 30000, maxBuffer: 4 * 1024 * 1024 });
      diffText = String(staged.stdout || '');
    }
    return { isGit: true, workspace, branch, files, diff: truncate(diffText, 80000), prURL };
  }

  // MARK: - Schedules

  async runDueSchedules() {
    if (this.runningAgents.size > 0) return;
    const items = this.store.readSchedules();
    let changed = false;
    for (const item of items) {
      if (!item.enabled) continue;
      const due = item.nextRunAt ? new Date(item.nextRunAt).getTime() : 0;
      if (!due || due > Date.now()) continue;
      item.lastRunAt = new Date().toISOString();
      item.nextRunAt = new Date(Date.now() + Math.max(1, item.everyMinutes) * 60000).toISOString();
      changed = true;
      const thread = this.createThread({ projectID: item.projectID || null, title: truncate(item.title || 'Расписание', 60), select: false });
      this.sendMessage({ threadID: thread.id, text: item.prompt || item.title || 'Расписание' }).catch(() => {});
      break;
    }
    if (changed) this.store.saveSchedules(items);
  }

  // MARK: - MCP and plugins

  saveMcpServer(server) {
    const saved = this.mcp.saveServer(server);
    this.emitState();
    return saved;
  }

  deleteMcpServer(id) {
    this.mcp.deleteServer(id);
    this.emitState();
  }

  addMcpPreset(presetID) {
    const preset = CONNECTOR_PRESETS.find((p) => p.id === presetID);
    if (!preset) throw new Error('Коннектор не найден: ' + presetID);
    const server = connectorServer(preset, this.activeWorkspacePath());
    const existing = this.mcp.servers().some((s) => s.id === server.id);
    if (existing) throw new Error('Коннектор уже добавлен: ' + preset.title);
    return this.saveMcpServer(server);
  }

  importMcpFromCodex() {
    const summary = this.mcp.importCodex();
    this.emitState();
    return summary;
  }

  importMcpFromClaude() {
    const summary = this.mcp.importClaude();
    this.emitState();
    return summary;
  }

  // MARK: - Browser/notification/quit helpers

  notify(title, body) {
    this.notifier(title, body);
  }

  async cleanup() {
    if (this.scheduleTimer) clearInterval(this.scheduleTimer);
    for (const running of this.runningAgents.values()) {
      try { running.abortController.abort(); } catch {}
    }
    for (const entry of this.agents.values()) {
      try { entry.abortController && entry.abortController.abort(); } catch {}
    }
    for (const run of this.state.subagentRuns || []) {
      if (run.status === 'running') {
        run.status = 'cancelled';
        run.finishedAt = new Date().toISOString();
        run.errorNotice = 'Приложение закрывается.';
      }
    }
    this.agents.clear();
    for (const [questionID, pending] of [...this.pendingQuestions.entries()]) {
      this.pendingQuestions.delete(questionID);
      try { pending.resolve({ answers: {}, skipped: true }); } catch {}
      this.emit('question:answered', { id: questionID });
    }
    this.jobs.terminateAll();
    this.terminals.closeAll();
    this.run.close();
    this.browser.close();
    this.remote.close();
    try { this.mcp.closeAll(); } catch {}
    try { this.lsp.closeAll(); } catch {}
    try { await children.killAll(200); } catch {}
    this.store.flush();
    this.store.dispose();
    logger.log('info', 'Приложение остановлено');
  }

  // MARK: - Run, diagnostics and backups

  runContext() {
    const thread = this.activeThread();
    const workspace = this.activeWorkspacePath();
    const project = thread && thread.projectID
      ? (this.state.projects || []).find((p) => p.id === thread.projectID) || null
      : null;
    const savedCommand = project ? (project.runCommand || '') : (this.state.config.defaultRunCommand || '');
    const suggestion = suggestRunCommand(workspace);
    return { workspace, project, savedCommand, suggestion };
  }

  runStatus() {
    const status = this.run.status();
    const context = this.runContext();
    return { ...status, command: status.command || context.savedCommand, suggestion: context.suggestion, savedCommand: context.savedCommand, projectName: status.projectName || (context.project ? context.project.name : 'Рабочая область'), workspace: context.workspace };
  }

  async runStart(options = {}) {
    const context = this.runContext();
    const rawCommand = String(options && options.command != null ? options.command : (context.savedCommand || context.suggestion || '')).trim();
    if (!rawCommand) throw new Error('Укажите команду запуска в панели «Терминал».');
    if (rawCommand !== context.savedCommand) this.setRunCommand(rawCommand);
    const status = this.run.start(rawCommand, context.workspace, { projectName: context.project ? context.project.name : 'Рабочая область' });
    this.emitState();
    return this.runStatus();
  }

  runStop() {
    const status = this.run.stop();
    this.emitState();
    return { ...this.runStatus(), ...status };
  }

  setRunCommand(command) {
    const clean = String(command || '').trim().slice(0, 500);
    const context = this.runContext();
    if (context.project) {
      context.project.runCommand = clean;
    } else {
      this.state.config.defaultRunCommand = clean;
    }
    this.store.save();
    this.emitState();
    return clean;
  }

  diagnosticsText() {
    return diagnosticsText(this);
  }

  createBackup(password = '') {
    this.store.flush();
    return createBackup(this.store, password);
  }

  restoreBackup(buffer, password = '') {
    this.store.dispose();
    const count = restoreBackup(this.store, buffer, password);
    this.reloadState();
    return count;
  }

  reloadState() {
    for (const running of this.runningAgents.values()) {
      try { running.abortController.abort(); } catch {}
    }
    this.runningAgents.clear();
    for (const [questionID, pending] of [...this.pendingQuestions.entries()]) {
      this.pendingQuestions.delete(questionID);
      try { pending.resolve({ answers: {}, skipped: true }); } catch {}
      this.emit('question:answered', { id: questionID });
    }
    this.agents.clear();
    this.modelsCache.clear();
    this.store.dispose();
    this.store.load();
    this.account.restore();
    this.emitState();
    return this.publicState();
  }
}

module.exports = { AppController };
