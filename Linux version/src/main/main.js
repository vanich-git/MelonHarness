'use strict';

const path = require('path');
const fs = require('fs');
const os = require('os');
const { app, BrowserWindow, ipcMain, dialog, shell, Notification, Menu, nativeTheme, Tray, screen } = require('electron');
const { AppController } = require('./app-controller');
const { APP_VERSION } = require('./store');
const { formatError, resolveInside } = require('./util');
const { parseDeepSeekExport } = require('./deepseek-import');
const logger = require('./logger');
const { normalizeBounds, loadWindowState, saveWindowState } = require('./window-state');

app.setName('Melon Harness');
if (process.platform === 'linux' && typeof process.getuid === 'function' && process.getuid() === 0) {
  app.commandLine.appendSwitch('no-sandbox');
}

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
}

let mainWindow = null;
let controller = null;
let quitting = false;
let tray = null;
let windowSaveTimer = null;
let unresponsiveDialogOpen = false;
logger.installGlobalHandlers();
let smokeTempRoot = null;
const smokeExternalURLs = [];
const SMOKE = process.argv.includes('--smoke-test');

function isExternalHTTPURL(raw) {
  return /^https?:\/\//i.test(String(raw || ''));
}

function isInternalAppURL(raw) {
  try {
    const target = new URL(String(raw || ''));
    if (target.protocol !== 'file:') return false;
    const rendererDir = path.resolve(__dirname, '..', 'renderer') + path.sep;
    const filePath = path.resolve(decodeURIComponent(target.pathname));
    return filePath.startsWith(rendererDir);
  } catch {
    return false;
  }
}

function handleExternalNavigation(contents) {
  contents.setWindowOpenHandler(({ url }) => {
    if (isExternalHTTPURL(url)) shell.openExternal(url).catch(() => {});
    return { action: 'deny' };
  });
  contents.on('will-navigate', (event, url) => {
    if (isInternalAppURL(url)) return;
    event.preventDefault();
    if (isExternalHTTPURL(url)) shell.openExternal(url).catch(() => {});
  });
}

function iconPath() {
  return path.join(__dirname, '..', '..', 'assets', 'icon.png');
}

function showMainWindow() {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  if (mainWindow.isMinimized()) mainWindow.restore();
  mainWindow.show();
  mainWindow.focus();
}

function ensureTray() {
  if (tray) return;
  try {
    tray = new Tray(iconPath());
    tray.setToolTip('Melon Harness');
    tray.setContextMenu(Menu.buildFromTemplate([
      { label: 'Открыть Melon Harness', click: showMainWindow },
      { type: 'separator' },
      { label: 'Выход', click: () => { quitting = true; app.quit(); } }
    ]));
    tray.on('click', showMainWindow);
  } catch (error) {
    logger.log('warn', 'Не удалось создать значок в трее', { error: formatError(error) });
  }
}

function destroyTray() {
  try { if (tray) tray.destroy(); } catch {}
  tray = null;
}

function windowStateFile() {
  return controller ? path.join(controller.store.home, 'window.json') : null;
}

function currentWindowState() {
  if (!mainWindow || mainWindow.isDestroyed()) return null;
  try {
    return { bounds: mainWindow.getNormalBounds(), isMaximized: mainWindow.isMaximized() };
  } catch {
    return null;
  }
}

function saveWindowStateNow() {
  const file = windowStateFile();
  const state = currentWindowState();
  if (!file || !state) return;
  try { saveWindowState(file, state); } catch (error) { logger.log('warn', 'Не удалось сохранить размер окна', { error: formatError(error) }); }
}

function scheduleWindowStateSave() {
  if (windowSaveTimer) clearTimeout(windowSaveTimer);
  windowSaveTimer = setTimeout(() => {
    windowSaveTimer = null;
    saveWindowStateNow();
  }, 400);
  windowSaveTimer.unref?.();
}

function applyUiScale() {
  if (!mainWindow || mainWindow.isDestroyed() || !controller) return;
  const scale = Math.min(130, Math.max(90, Number(controller.state.config.uiScale) || 100));
  try { mainWindow.webContents.setZoomFactor(scale / 100); } catch {}
}

function emitToRenderer(channel, payload) {
  if (!mainWindow || mainWindow.isDestroyed()) return;
  try { mainWindow.webContents.send(channel, payload); } catch {}
}

function notify(title, body) {
  try {
    if (!Notification.isSupported()) return;
    if (mainWindow && !mainWindow.isDestroyed() && mainWindow.isFocused()) return;
    const notification = new Notification({ title, body: String(body || ''), icon: iconPath() });
    notification.on('click', () => {
      if (mainWindow && !mainWindow.isDestroyed()) {
        if (mainWindow.isMinimized()) mainWindow.restore();
        mainWindow.show();
        mainWindow.focus();
      }
    });
    notification.show();
  } catch {}
}

function createWindow() {
  const stateFile = windowStateFile();
  const saved = stateFile ? loadWindowState(stateFile) : null;
  const bounds = normalizeBounds(saved ? saved.bounds : null, screen.getAllDisplays(), { width: 1320, height: 860, minWidth: 980, minHeight: 640 });
  mainWindow = new BrowserWindow({
    ...bounds,
    minWidth: 980,
    minHeight: 640,
    title: 'Melon Harness',
    backgroundColor: '#121212',
    icon: iconPath(),
    autoHideMenuBar: false,
    show: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      webviewTag: true,
      sandbox: true
    }
  });
  mainWindow.once('ready-to-show', () => {
    if (saved && saved.isMaximized) mainWindow.maximize();
    mainWindow.show();
    applyUiScale();
  });
  mainWindow.on('resize', scheduleWindowStateSave);
  mainWindow.on('move', scheduleWindowStateSave);
  mainWindow.on('maximize', scheduleWindowStateSave);
  mainWindow.on('unmaximize', scheduleWindowStateSave);
  mainWindow.on('close', (event) => {
    saveWindowStateNow();
    if (quitting || SMOKE) return;
    if (controller && controller.state.config.minimizeToTray) {
      event.preventDefault();
      mainWindow.hide();
      ensureTray();
    }
  });
  mainWindow.on('unresponsive', () => {
    logger.log('warn', 'Окно перестало отвечать');
    if (unresponsiveDialogOpen) return;
    unresponsiveDialogOpen = true;
    dialog.showMessageBox(mainWindow, {
      type: 'warning',
      buttons: ['Подождать', 'Перезагрузить интерфейс'],
      defaultId: 0,
      cancelId: 0,
      title: 'Melon Harness',
      message: 'Приложение занято',
      detail: 'Окно перестало отвечать. Можно подождать или перезагрузить интерфейс — состояние чатов сохранено.'
    }).then((choice) => {
      unresponsiveDialogOpen = false;
      if (choice.response === 1 && mainWindow && !mainWindow.isDestroyed()) {
        try { controller.store.flush(); } catch {}
        mainWindow.reload();
      }
    }).catch(() => { unresponsiveDialogOpen = false; });
  });
  mainWindow.on('closed', () => {
    mainWindow = null;
  });
  mainWindow.webContents.on('render-process-gone', (_event, details) => {
    logger.log('error', 'Процесс интерфейса завершился', details);
    try { if (controller) controller.store.flush(); } catch {}
    if (quitting || SMOKE) return;
    setTimeout(() => {
      if (mainWindow && !mainWindow.isDestroyed()) mainWindow.reload();
    }, 400);
  });
  handleExternalNavigation(mainWindow.webContents);
  mainWindow.webContents.on('will-attach-webview', (event, webPreferences, params) => {
    delete webPreferences.preload;
    webPreferences.nodeIntegration = false;
    webPreferences.nodeIntegrationInSubFrames = false;
    webPreferences.contextIsolation = true;
    webPreferences.webSecurity = true;
    webPreferences.sandbox = true;
    const src = String((params && params.src) || '').trim();
    if (src && !isExternalHTTPURL(src) && src !== 'about:blank') {
      if (params) params.src = 'about:blank';
      else event.preventDefault();
    }
  });
  mainWindow.loadFile(path.join(__dirname, '..', 'renderer', 'index.html'));
  if (process.argv.includes('--devtools')) {
    mainWindow.webContents.openDevTools({ mode: 'detach' });
  }
  mainWindow.webContents.once('did-finish-load', () => {
    if (SMOKE) runSmokeTest().catch((error) => {
      console.error('SMOKE_TEST_FAILED', error && error.stack || error);
      app.exit(1);
    });
  });
}

async function runSmokeTest() {
  const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
  let results = null;
  for (let i = 0; i < 80; i++) {
    const ready = await mainWindow.webContents.executeJavaScript('!!window.__melonReady').catch(() => false);
    if (ready) break;
    await sleep(100);
  }
  results = await mainWindow.webContents.executeJavaScript(`(async () => {
    const wait = (fn, ms = 4000) => new Promise((resolve) => {
      const start = Date.now();
      const timer = setInterval(() => {
        let ok = false;
        try { ok = !!fn(); } catch {}
        if (ok || Date.now() - start > ms) { clearInterval(timer); resolve(ok); }
      }, 50);
    });
    const results = [];
    const check = (name, cond) => results.push({ name, ok: !!cond });
    await wait(() => !!window.__melonReady, 8000);
    check('renderer ready', !!window.__melonReady);
    check('rail buttons', document.querySelectorAll('#rail .p2-rail-primary, #rail .p2-rail-grouped, #rail .p2-rail-btn').length >= 7);
    check('sidebar profile header', !!document.querySelector('#sidebar .p2-profile'));
    check('composer exists', !!document.getElementById('composerInput'));
    check('hero empty state', !!document.querySelector('.p2-hero'));
    check('login overlay hidden in smoke mode', !document.querySelector('.p2-login-card'));
    const savedSmoke = state.runtime.smokeTest;
    const savedKey = state.data.config.apiKey;
    let loginOK = false;
    try {
      state.runtime.smokeTest = false;
      state.data.config.apiKey = '';
      ui.loginDismissed = false;
      renderOverlays();
      loginOK = !!document.querySelector('.p2-login-card');
    } catch { loginOK = false; } finally {
      ui.loginDismissed = true;
      state.runtime.smokeTest = savedSmoke;
      state.data.config.apiKey = savedKey;
      renderOverlays();
    }
    check('login overlay opens without account or key', loginOK);
    await wait(() => (document.getElementById('topbar')?.textContent || '').includes('Субагенты') && (document.getElementById('topbar')?.textContent || '').includes('Фоновые задачи'), 3000);
    check('topbar parity chips', (document.getElementById('topbar')?.textContent || '').includes('Субагенты') && (document.getElementById('topbar')?.textContent || '').includes('Фоновые задачи'));
    document.querySelector('[data-action="open-settings"]')?.click();
    await new Promise((r) => setTimeout(r, 120));
    check('settings modal opens', !!document.querySelector('.settings-modal'));
    check('settings has 5 tabs', document.querySelectorAll('.p2-set-tab').length === 5);
    check('general settings parity renders remote section', (document.querySelector('.settings-scroll')?.textContent || '').includes('Удалённое подключение'));
    document.querySelector('.settings-head h2')?.click();
    await new Promise((r) => setTimeout(r, 80));
    check('clicking inside settings keeps it open', !!document.querySelector('.settings-modal'));
    document.querySelector('[data-action="settings-tab"][data-tab="plugins"]')?.click();
    await new Promise((r) => setTimeout(r, 100));
    check('plugins tab renders bundles and skills', (document.querySelector('.settings-scroll')?.textContent || '').includes('Бандлы') && (document.querySelector('.settings-scroll')?.textContent || '').includes('Навыки'));
    document.querySelector('[data-action="settings-tab"][data-tab="mcp"]')?.click();
    await new Promise((r) => setTimeout(r, 100));
    check('MCP tab renders connectors', (document.querySelector('.settings-scroll')?.textContent || '').includes('Коннекторы'));
    document.querySelector('[data-action="close-settings"]')?.click();
    await new Promise((r) => setTimeout(r, 100));
    check('settings closes', !document.querySelector('.settings-modal'));
    const markdown = document.createElement('div');
    markdown.className = 'markdown';
    markdown.innerHTML = '<a href="https://example.com/" data-external="https://example.com/">link</a>';
    document.getElementById('content').appendChild(markdown);
    markdown.querySelector('a')?.click();
    await new Promise((r) => setTimeout(r, 80));
    markdown.remove();
    check('external link does not navigate main window', location.protocol === 'file:');
    document.querySelector('[data-action="limits-open"]')?.click();
    await new Promise((r) => setTimeout(r, 80));
    check('limits popover opens', !!document.querySelector('.p2-limits-popover'));
    document.querySelector('[data-overlay="limits"]')?.click();
    await new Promise((r) => setTimeout(r, 80));
    check('limits popover closes', !document.querySelector('.p2-limits-popover'));
    const docLink = document.createElement('div');
    docLink.className = 'markdown';
    docLink.innerHTML = '<a href="#" data-action="open-doc" data-path="sample.txt">sample.txt</a>';
    document.getElementById('content').appendChild(docLink);
    docLink.querySelector('a')?.click();
    await wait(() => !!document.querySelector('.doc-view'), 4000);
    check('internal file link opens document panel', !!document.querySelector('.doc-view'));
    docLink.remove();
    document.querySelector('[data-action="close-right-panel"]')?.click();
    await new Promise((r) => setTimeout(r, 80));
    document.querySelector('[data-action="open-session"]')?.click();
    await new Promise((r) => setTimeout(r, 100));
    check('session panel opens', (document.querySelector('#rightPanel')?.textContent || '').includes('Панель сессии'));
    document.querySelector('[data-action="close-right-panel"]')?.click();
    await new Promise((r) => setTimeout(r, 80));
    document.querySelector('[data-action="model-picker-open"]')?.click();
    await new Promise((r) => setTimeout(r, 220));
    check('model picker opens', !!document.querySelector('.model-picker'));
    document.querySelector('[data-overlay="model-picker"]')?.click();
    await new Promise((r) => setTimeout(r, 100));
    document.querySelector('[data-action="open-panel"][data-panel="workspace"]')?.click();
    await wait(() => document.querySelectorAll('.p2-file-row').length > 0, 4000);
    check('files panel lists workspace', (document.querySelector('#rightPanel')?.textContent || '').includes('sample.txt'));
    document.querySelector('[data-action="close-right-panel"]')?.click();
    await new Promise((r) => setTimeout(r, 100));
    document.querySelector('[data-action="open-panel"][data-panel="terminal"]')?.click();
    await wait(() => !!document.getElementById('terminalInput'), 4000);
    check('terminal panel opens', !!document.getElementById('terminalInput'));
    check('live terminal section renders', (document.querySelector('#rightPanel')?.textContent || '').includes('Живой терминал'));
    const termInput = document.getElementById('terminalInput');
    if (termInput) {
      termInput.value = 'echo smoke-terminal-$((6*7))';
      document.querySelector('[data-action="terminal-send"]')?.click();
      await wait(() => (document.getElementById('terminalOutput')?.textContent || '').includes('smoke-terminal-42'), 5000);
      check('terminal executes command', (document.getElementById('terminalOutput')?.textContent || '').includes('smoke-terminal-42'));
    }
    document.querySelector('[data-action="close-right-panel"]')?.click();
    await new Promise((r) => setTimeout(r, 100));
    document.querySelector('[data-action="new-chat"]')?.click();
    await wait(() => !!document.querySelector('.p2-thread-row.selected'), 3000);
    check('new chat created', !!document.querySelector('.p2-thread-row.selected'));
    try {
      const smokeThread = state.data.threads.find((t) => t.id === state.data.selectedThreadID);
      if (smokeThread) {
        const originalQueue = smokeThread.queue || [];
        smokeThread.queue = [{ id: 'smoke-queue', text: 'queue smoke text', attachments: [], createdAt: new Date().toISOString() }];
        renderComposer();
        check('queue card renders', (document.getElementById('queueCard')?.textContent || '').includes('В ОЧЕРЕДИ'));
        check('queue header actions', !!document.querySelector('#queueCard [data-action="queue-edit"]') && !!document.querySelector('#queueCard [data-action="queue-remove"]'));
        smokeThread.queue = originalQueue;
        const originalGoal = smokeThread.goal;
        smokeThread.goal = 'Smoke goal';
        renderComposer();
        check('goal bar renders', (document.getElementById('goalBar')?.textContent || '').includes('Smoke goal'));
        smokeThread.goal = originalGoal;
        renderComposer();
      } else { check('queue card renders', false); check('queue header actions', false); check('goal bar renders', false); }
    } catch { check('queue card renders', false); check('queue header actions', false); check('goal bar renders', false); }
    const input = document.getElementById('composerInput');
    if (input) {
      input.value = 'Пробный текст';
      input.dispatchEvent(new Event('input', { bubbles: true }));
    }
    check('composer send enabled after input', !document.getElementById('sendButton')?.disabled);
    await new Promise((r) => setTimeout(r, 350));
    return results;
  })()`);
  results = Array.isArray(results) ? results : [];
  results.push({ name: 'external link handled by system opener', ok: smokeExternalURLs.includes('https://example.com/') });
  const failed = results.filter((r) => !r.ok);
  for (const item of results || []) console.log((item.ok ? '  ✓ ' : '  ✗ ') + item.name);
  const shotPath = process.env.MELON_SMOKE_SCREENSHOT;
  if (shotPath) {
    try {
      const image = await mainWindow.webContents.capturePage();
      fs.writeFileSync(shotPath, image.toPNG());
      console.log('Screenshot:', shotPath);
    } catch (error) {
      console.error('Screenshot failed:', error.message);
    }
  }
  if (failed.length) {
    console.error('SMOKE_TEST_FAILED', failed.length);
    try { await controller.cleanup(); } catch {}
    cleanupSmokeTemp();
    app.exit(1);
    return;
  }
  console.log('SMOKE_TEST_PASSED', results.length);
  try { await controller.cleanup(); } catch {}
  cleanupSmokeTemp();
  app.exit(0);
}

function cleanupSmokeTemp() {
  if (!smokeTempRoot) return;
  try { fs.rmSync(smokeTempRoot, { recursive: true, force: true }); } catch {}
  smokeTempRoot = null;
}

function handle(channel, fn) {
  ipcMain.handle(channel, async (_event, ...args) => {
    try {
      const value = await fn(...args);
      return { ok: true, value };
    } catch (error) {
      return { ok: false, error: formatError(error) };
    }
  });
}

function registerIPC() {
  handle('app:info', () => ({
    version: APP_VERSION,
    platform: process.platform,
    arch: process.arch,
    home: controller.store.home,
    workspacePath: controller.activeWorkspacePath(),
    electron: process.versions.electron,
    chrome: process.versions.chrome,
    node: process.versions.node
  }));

  handle('state:get', () => controller.publicState());
  handle('config:update', (patch) => {
    const cfg = controller.updateConfig(patch);
    applyUiScale();
    return cfg;
  });

  handle('provider:save', (provider) => controller.saveProvider(provider));
  handle('provider:delete', (id) => controller.deleteProvider(id));
  handle('model:select', (payload) => controller.selectModel(payload || {}));
  handle('models:list', (payload) => controller.listModels(payload || {}));
  handle('connection:test', () => controller.testConnection());

  handle('thread:new', (projectID = null) => controller.createThread({ projectID }));
  handle('thread:side', (parentID = null) => controller.startSideConversation(parentID));
  handle('thread:select', (id) => controller.selectThread(id));
  handle('thread:rename', ({ id, title }) => controller.renameThread(id, title));
  handle('thread:delete', (id) => controller.deleteThread(id));
  handle('thread:archive', ({ id, archived }) => controller.archiveThread(id, archived));
  handle('thread:clear', (id) => controller.clearThread(id));
  handle('thread:compact', (id) => controller.compactThread(id));
  handle('thread:context', (id) => {
    const thread = id ? controller.state.threads.find((t) => t.id === id) : controller.activeThread();
    return thread ? controller.contextInfo(thread) : null;
  });
  handle('chat:queue-update', ({ threadID, id, text }) => controller.updateQueuedMessage(threadID, id, text));
  handle('chat:queue-remove', ({ threadID, id }) => controller.removeQueuedMessage(threadID, id));
  handle('thread:fork', (id) => controller.forkThread(id));
  handle('thread:toggle-unread', (id) => controller.toggleUnread(id));
  handle('thread:toggle-chat-mode', (id) => controller.toggleChatMode(id));
  handle('thread:set-draft', ({ id, draft, attachments }) => controller.setDraft(id, draft, attachments));
  handle('thread:update', ({ id, patch }) => controller.updateThread(id, patch));

  handle('project:add-dialog', () => controller.addProjectDialog());
  handle('project:select', (id) => controller.selectProject(id));
  handle('project:remove', (id) => controller.removeProject(id));

  handle('chat:send', (payload) => controller.sendMessage(payload || {}));
  handle('chat:stop', (threadID) => controller.stopAgent(threadID || null));
  handle('chat:pause', (threadID) => controller.pauseAgent(threadID || null));
  handle('chat:resume', (threadID) => controller.resumeAgent(threadID || null));
  handle('jobs:snapshot', (id) => controller.jobSnapshot(id));
  handle('jobs:kill', (id) => controller.killBackgroundJob(id));
  handle('jobs:clear-finished', () => controller.clearFinishedJobs());
  handle('chat:retry', (threadID) => controller.retryLastTurn(threadID || null));
  handle('chat:continue', (threadID) => controller.continueLastTurn(threadID || null));
  handle('question:answer', (payload) => controller.answerQuestion(payload || {}));
  handle('subagent:send', ({ agent, message }) => controller.sendSubagentMessage(agent, message));
  handle('subagent:interrupt', ({ agent }) => controller.interruptSubagent(agent));

  handle('file:list', (relative = '') => controller.listDirectory(relative));
  handle('file:read', (relative) => controller.readFile(relative));
  handle('file:write', ({ path: relative, content }) => controller.writeFile(relative, content));
  handle('file:create', ({ path: relative, isDir }) => controller.createEntry(relative, !!isDir));
  handle('file:delete', (relative) => controller.deleteEntry(relative));
  handle('file:rename', ({ path: relative, name }) => controller.renameEntry(relative, name));
  handle('git:changes', () => controller.gitChanges());
  handle('git:init', () => controller.gitInit());
  handle('remote:status', () => controller.remote.status());
  handle('remote:start', async () => { const status = await controller.remote.start(); controller.emitState(); return status; });
  handle('remote:stop', () => { const status = controller.remote.stop(); controller.emitState(); return status; });
  handle('remote:toggle', async () => { const status = await controller.remote.toggle(); controller.emitState(); return status; });
  handle('remote:regenerate', () => { const status = controller.remote.regenerateToken(); controller.emitState(); return status; });
  handle('remote:pair', ({ name }) => controller.remote.pairDevice(name));
  handle('remote:revoke', (id) => { const status = controller.remote.revokeDevice(id); controller.emitState(); return status; });
  handle('bundle:list', () => controller.listBundles());
  handle('bundle:remove', (id) => controller.removeBundle(id));
  handle('bundle:toggle', ({ id, enabled }) => controller.toggleBundle(id, enabled));
  handle('bundle:install-url', (payload) => controller.installBundle({ url: payload && payload.url, git: payload && payload.git, source: payload && payload.source, sha256: payload && payload.sha256 }));
  handle('bundle:install-folder', async () => {
    const result = await dialog.showOpenDialog(mainWindow, { title: 'Установить бандл из папки', properties: ['openDirectory'] });
    if (result.canceled || !result.filePaths || !result.filePaths[0]) return null;
    return controller.installBundle({ source: result.filePaths[0] });
  });
  handle('bundle:install-zip', async () => {
    const result = await dialog.showOpenDialog(mainWindow, { title: 'Установить бандл из ZIP', properties: ['openFile'], filters: [{ name: 'ZIP', extensions: ['zip'] }] });
    if (result.canceled || !result.filePaths || !result.filePaths[0]) return null;
    return controller.installBundle({ path: result.filePaths[0] });
  });
  handle('skill:install-folder', async () => {
    const result = await dialog.showOpenDialog(mainWindow, { title: 'Установить навык из папки', properties: ['openDirectory'] });
    if (result.canceled || !result.filePaths || !result.filePaths[0]) return null;
    return controller.installSkillFromPath(result.filePaths[0]);
  });
  handle('skill:install-zip', async () => {
    const result = await dialog.showOpenDialog(mainWindow, { title: 'Установить навык из ZIP', properties: ['openFile'], filters: [{ name: 'ZIP', extensions: ['zip'] }] });
    if (result.canceled || !result.filePaths || !result.filePaths[0]) return null;
    return controller.installSkillFromPath(result.filePaths[0]);
  });

  handle('terminal:list', () => controller.terminals.list());
  handle('terminal:open', ({ cwd = '', title = '' } = {}) => {
    const base = controller.activeWorkspacePath();
    const dir = cwd ? resolveInside(base, cwd, controller.state.config.accessMode === 'fullAccess') : base;
    const session = controller.terminals.open(dir, title);
    return session.info();
  });
  handle('terminal:write', ({ id, text, newline = true }) => controller.terminals.write(id, String(text ?? ''), newline));
  handle('terminal:read', (id) => controller.terminals.read(id));
  handle('terminal:signal', ({ id, signal }) => controller.terminals.signal(id, signal));
  handle('terminal:close', (id) => controller.terminals.close(id));

  handle('mcp:list', () => controller.mcp.servers());
  handle('mcp:save', (server) => controller.saveMcpServer(server));
  handle('mcp:delete', (id) => controller.deleteMcpServer(id));
  handle('mcp:presets', () => controller.publicState().runtime.mcpPresets);
  handle('mcp:add-preset', (id) => controller.addMcpPreset(id));
  handle('mcp:import-codex', () => controller.importMcpFromCodex());
  handle('mcp:import-claude', () => controller.importMcpFromClaude());

  handle('plugin:toggle', ({ id, enabled }) => controller.togglePlugin(id, enabled));

  handle('run:status', () => controller.runStatus());
  handle('run:start', (payload) => controller.runStart(payload || {}));
  handle('run:stop', () => controller.runStop());
  handle('run:set-command', (command) => controller.setRunCommand(command));

  handle('system:diagnostics', () => controller.diagnosticsText());
  handle('system:export-diagnostics', async () => {
    const result = await dialog.showSaveDialog(mainWindow, {
      title: 'Экспорт диагностики',
      defaultPath: 'melon-diagnostics.txt',
      filters: [{ name: 'Text', extensions: ['txt'] }]
    });
    if (result.canceled || !result.filePath) return null;
    fs.writeFileSync(result.filePath, controller.diagnosticsText() + '\n', 'utf8');
    return result.filePath;
  });
  handle('system:backup', async (password = '') => {
    const result = await dialog.showSaveDialog(mainWindow, {
      title: 'Резервная копия настроек',
      defaultPath: password ? 'melon-harness-backup.enc' : 'melon-harness-backup.zip',
      filters: [{ name: password ? 'Зашифрованный архив' : 'ZIP', extensions: password ? ['enc'] : ['zip'] }]
    });
    if (result.canceled || !result.filePath) return null;
    const buffer = controller.createBackup(String(password || ''));
    fs.writeFileSync(result.filePath, buffer, { mode: 0o600 });
    return result.filePath;
  });
  handle('system:restore', async (password = '') => {
    const result = await dialog.showOpenDialog(mainWindow, {
      title: 'Восстановить из резервной копии',
      properties: ['openFile'],
      filters: [{ name: 'Архив настроек', extensions: ['zip', 'enc'] }]
    });
    if (result.canceled || !result.filePaths || !result.filePaths[0]) return null;
    const buffer = fs.readFileSync(result.filePaths[0]);
    const restored = controller.restoreBackup(buffer, String(password || ''));
    return { restored, path: result.filePaths[0] };
  });
  handle('system:open-logs', async () => {
    const file = logger.logPath();
    if (file && fs.existsSync(file)) {
      shell.showItemInFolder(file);
      return file;
    }
    return null;
  });

  handle('account:status', () => controller.accountSummary());
  handle('account:start-otp', ({ email }) => controller.accountStartOTP(email));
  handle('account:verify-otp', ({ challengeID, code }) => controller.accountVerifyOTP(challengeID, code));
  handle('account:verify-2fa', ({ flowToken, code }) => controller.accountVerifyTwoFactor(flowToken, code));
  handle('account:refresh', () => controller.accountRefresh());
  handle('account:checkin', () => controller.accountCheckIn());
  handle('account:signout', () => controller.accountSignOut());

  handle('update:check', (manual = true) => controller.checkUpdates(!!manual));
  handle('update:install', () => controller.installUpdate());
  handle('core:set-url', (url) => controller.setCoreUpdateURL(url));
  handle('core:check', () => controller.checkCoreUpdates());
  handle('core:apply', () => controller.applyCoreUpdate());

  handle('shell:open-path', async (target) => {
    if (!target) throw new Error('Не указан путь.');
    const result = await shell.openPath(String(target));
    if (result) throw new Error(result);
    return true;
  });
  handle('shell:open-external', async (url) => {
    if (!isExternalHTTPURL(url)) throw new Error('Разрешены только http(s)-ссылки.');
    if (SMOKE) {
      smokeExternalURLs.push(String(url));
      return true;
    }
    await shell.openExternal(String(url));
    return true;
  });
  handle('shell:show-item', (target) => {
    if (target) shell.showItemInFolder(String(target));
    return true;
  });

  handle('thread:export', async (id) => {
    const thread = id ? controller.state.threads.find((t) => t.id === id) : controller.activeThread();
    if (!thread) throw new Error('Чат не найден.');
    const result = await dialog.showSaveDialog(mainWindow, {
      title: 'Экспортировать чат',
      defaultPath: `${(thread.title || 'chat').replace(/[^\w.-]+/g, '-').slice(0, 60)}.json`,
      filters: [{ name: 'JSON', extensions: ['json'] }]
    });
    if (result.canceled || !result.filePath) return null;
    fs.writeFileSync(result.filePath, JSON.stringify(thread, null, 2) + '\n', 'utf8');
    return result.filePath;
  });

  handle('thread:import-deepseek', async () => {
    const result = await dialog.showOpenDialog(mainWindow, {
      title: 'Импортировать диалоги DeepSeek',
      properties: ['openFile'],
      filters: [{ name: 'JSON', extensions: ['json'] }]
    });
    if (result.canceled || !result.filePaths || !result.filePaths[0]) return { count: 0, canceled: true };
    const raw = fs.readFileSync(result.filePaths[0], 'utf8');
    const projectID = controller.activeThread() ? (controller.activeThread().projectID || null) : controller.state.selectedProjectID;
    const imported = parseDeepSeekExport(raw, { projectID });
    if (!imported.length) throw new Error('В файле не найдено диалогов DeepSeek.');
    controller.state.threads.unshift(...imported);
    controller.state.selectedThreadID = imported[0].id;
    controller.state.selectedProjectID = imported[0].projectID || null;
    controller.store.save();
    controller.emitState();
    return { count: imported.length };
  });

  handle('thread:import', async () => {
    const result = await dialog.showOpenDialog(mainWindow, {
      title: 'Импортировать чат',
      properties: ['openFile'],
      filters: [{ name: 'JSON', extensions: ['json'] }]
    });
    if (result.canceled || !result.filePaths || !result.filePaths[0]) return null;
    const raw = JSON.parse(fs.readFileSync(result.filePaths[0], 'utf8'));
    if (!raw || typeof raw !== 'object' || !Array.isArray(raw.messages)) throw new Error('Файл не похож на экспорт чата.');
    const { normalizeThread } = require('./store');
    const { uuid } = require('./util');
    const thread = normalizeThread(raw);
    thread.id = uuid();
    thread.title = (raw.title || 'Импортированный чат') + ' (импорт)';
    thread.createdAt = raw.createdAt || new Date().toISOString();
    thread.updatedAt = new Date().toISOString();
    thread.archived = false;
    thread.projectID = raw.projectID && controller.state.projects.some((p) => p.id === raw.projectID) ? raw.projectID : null;
    controller.state.threads.unshift(thread);
    controller.state.selectedThreadID = thread.id;
    controller.state.selectedProjectID = thread.projectID;
    controller.store.save();
    controller.emitState();
    return thread.id;
  });
}

function sendCommand(command, payload = {}) {
  emitToRenderer('app:command', { command, ...payload });
}

function buildMenu() {
  const template = [
    {
      label: 'Melon Harness',
      submenu: [
        { label: 'О приложении', click: () => emitToRenderer('app:about', {}) },
        { label: 'Проверить обновления…', click: () => sendCommand('check-updates') },
        { type: 'separator' },
        { label: 'Настройки…', accelerator: 'CmdOrCtrl+,', click: () => sendCommand('open-settings') },
        { type: 'separator' },
        { label: 'Выход', accelerator: 'CmdOrCtrl+Q', role: 'quit' }
      ]
    },
    {
      label: 'Файл',
      submenu: [
        { label: 'Новый чат', accelerator: 'CmdOrCtrl+N', click: () => sendCommand('new-chat') },
        { label: 'Открыть проект…', accelerator: 'Shift+CmdOrCtrl+O', click: () => sendCommand('open-project') },
        { type: 'separator' },
        { label: 'Импорт диалогов DeepSeek…', click: () => sendCommand('import-deepseek') },
        { label: 'Экспортировать чат…', click: () => sendCommand('export-chat') },
        { label: 'Импортировать чат…', click: () => sendCommand('import-chat') },
        { type: 'separator' },
        { label: 'Закрыть окно', role: 'close' }
      ]
    },
    {
      label: 'Чат',
      submenu: [
        { label: 'Отправить сообщение', accelerator: 'CmdOrCtrl+Return', click: () => sendCommand('send-message') },
        { label: 'Остановить агента', accelerator: 'CmdOrCtrl+.', click: () => sendCommand('stop-agent') },
        { type: 'separator' },
        { label: 'Отметить непрочитанным', accelerator: 'Alt+CmdOrCtrl+U', click: () => sendCommand('toggle-unread') },
        { label: 'Режим чата', accelerator: 'Alt+CmdOrCtrl+C', click: () => sendCommand('toggle-chat-mode') },
        { label: 'Голосовой ввод', click: () => sendCommand('voice-input') },
        { label: 'Озвучить ответ', accelerator: 'Alt+CmdOrCtrl+S', click: () => sendCommand('speak-last') },
        { label: 'Остановить озвучку', click: () => sendCommand('stop-speaking') },
        { type: 'separator' },
        { label: 'Командная палитра…', accelerator: 'CmdOrCtrl+K', click: () => sendCommand('command-palette') },
        { type: 'separator' },
        { label: 'Боковой чат', accelerator: 'Alt+CmdOrCtrl+N', click: () => sendCommand('side-chat') },
        { label: 'Сжать контекст', click: () => sendCommand('compact-context') },
        { label: 'Очистить диалог', click: () => sendCommand('clear-dialog') },
        { label: 'Архивировать чат', click: () => sendCommand('archive-chat') },
        { type: 'separator' },
        { label: 'Удалить чат…', click: () => sendCommand('delete-chat') }
      ]
    },
    {
      label: 'Melon API',
      submenu: [
        { label: 'Открыть настройки', click: () => sendCommand('open-settings') },
        { label: 'Проверить подключение', click: () => sendCommand('test-connection') },
        { type: 'separator' },
        { label: 'Экспорт диагностики…', click: () => sendCommand('export-diagnostics') },
        { label: 'Резервная копия настроек…', click: () => sendCommand('backup-settings') },
        { label: 'Восстановить из копии…', click: () => sendCommand('restore-backup') },
        { type: 'separator' },
        { label: 'Документация Melon API', click: () => sendCommand('open-url', { url: 'https://melon.su/docs' }) },
        { label: 'Каталог моделей', click: () => sendCommand('open-url', { url: 'https://melon.su/catalog' }) },
        { label: 'Личный кабинет', click: () => sendCommand('open-url', { url: 'https://melon.su/dashboard' }) },
        { type: 'separator' },
        { label: 'Выбрать модель…', click: () => sendCommand('open-model-picker') }
      ]
    },
    {
      label: 'Правка',
      submenu: [
        { label: 'Отменить', accelerator: 'CmdOrCtrl+Z', role: 'undo' },
        { label: 'Повторить', accelerator: 'Shift+CmdOrCtrl+Z', role: 'redo' },
        { type: 'separator' },
        { label: 'Вырезать', accelerator: 'CmdOrCtrl+X', role: 'cut' },
        { label: 'Копировать', accelerator: 'CmdOrCtrl+C', role: 'copy' },
        { label: 'Вставить', accelerator: 'CmdOrCtrl+V', role: 'paste' },
        { label: 'Выделить всё', accelerator: 'CmdOrCtrl+A', role: 'selectAll' }
      ]
    },
    {
      label: 'Вид',
      submenu: [
        { label: 'История', accelerator: 'CmdOrCtrl+0', click: () => sendCommand('toggle-sidebar') },
        { label: 'Чат', accelerator: 'CmdOrCtrl+1', click: () => sendCommand('panel', { panel: 'chat' }) },
        { label: 'Файлы', accelerator: 'CmdOrCtrl+2', click: () => sendCommand('panel', { panel: 'files' }) },
        { label: 'Браузер', accelerator: 'CmdOrCtrl+3', click: () => sendCommand('panel', { panel: 'browser' }) },
        { label: 'Изменения', accelerator: 'CmdOrCtrl+4', click: () => sendCommand('panel', { panel: 'changes' }) },
        { label: 'Терминал', accelerator: 'CmdOrCtrl+5', click: () => sendCommand('panel', { panel: 'terminal' }) },
        { type: 'separator' },
        { label: 'Перезагрузить', accelerator: 'CmdOrCtrl+R', role: 'reload' },
        { label: 'Инструменты разработчика', accelerator: 'CmdOrCtrl+Shift+I', role: 'toggleDevTools' },
        { type: 'separator' },
        { label: 'Увеличить', role: 'zoomIn' },
        { label: 'Уменьшить', role: 'zoomOut' },
        { label: 'Сбросить масштаб', role: 'resetZoom' },
        { label: 'На весь экран', role: 'togglefullscreen' }
      ]
    },
    {
      label: 'Окно',
      submenu: [
        { label: 'Свернуть', role: 'minimize' },
        { label: 'Закрыть', role: 'close' }
      ]
    }
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
  if (mainWindow) mainWindow.setMenuBarVisibility(true);
}

app.on('second-instance', () => {
  if (mainWindow) {
    if (mainWindow.isMinimized()) mainWindow.restore();
    mainWindow.show();
    mainWindow.focus();
  }
});

app.on('web-contents-created', (_event, contents) => {
  if (contents.getType() !== 'webview') return;
  contents.setWindowOpenHandler(({ url }) => {
    if (isExternalHTTPURL(url)) shell.openExternal(url).catch(() => {});
    return { action: 'deny' };
  });
  contents.on('will-navigate', (event, url) => {
    if (isExternalHTTPURL(url) || url === 'about:blank') return;
    event.preventDefault();
  });
});

if (gotLock) {
  app.whenReady().then(() => {
    nativeTheme.themeSource = 'dark';
    const controllerOptions = { emit: emitToRenderer, notifier: notify };
    if (SMOKE) {
      smokeTempRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'melon-harness-smoke-'));
      const smokeHome = path.join(smokeTempRoot, 'home');
      const smokeWorkspace = path.join(smokeTempRoot, 'workspace');
      fs.mkdirSync(smokeHome, { recursive: true });
      fs.mkdirSync(smokeWorkspace, { recursive: true });
      fs.writeFileSync(path.join(smokeWorkspace, 'sample.txt'), 'smoke fixture\n', 'utf8');
      controllerOptions.home = smokeHome;
      controllerOptions.defaultWorkspace = smokeWorkspace;
    }
    controller = new AppController(controllerOptions);
    controller.smokeMode = SMOKE;
    registerIPC();
    createWindow();
    buildMenu();
    controller.setWindow(mainWindow);
    if (!SMOKE) {
      setTimeout(() => {
        if (!controller) return;
        controller.resumeInterruptedIfEnabled().catch(() => {});
        controller.updater.check(false).then(() => {
          if (controller) controller.emitState();
        }).catch(() => {});
      }, 3500);
      const updateTimer = setInterval(() => {
        if (!controller) return;
        controller.updater.check(false).then(() => {
          if (controller) controller.emitState();
        }).catch(() => {});
      }, 60 * 60 * 1000);
      updateTimer.unref?.();
    }
    app.on('activate', () => {
      if (BrowserWindow.getAllWindows().length === 0) createWindow();
    });
  });
}

app.on('window-all-closed', () => {
  app.quit();
});

app.on('before-quit', (event) => {
  if (quitting || !controller) return;
  quitting = true;
  saveWindowStateNow();
  logger.log('info', 'Завершение приложения');
  event.preventDefault();
  Promise.resolve()
    .then(() => controller.cleanup())
    .catch(() => {})
    .finally(() => {
      destroyTray();
      app.quit();
    });
});

app.on('will-quit', () => {
  destroyTray();
});
