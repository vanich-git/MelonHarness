'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');

const rendererDir = path.join(__dirname, '..', 'src', 'renderer');
const app = fs.readFileSync(path.join(rendererDir, 'app.js'), 'utf8');
const parity = fs.readFileSync(path.join(rendererDir, 'parity.js'), 'utf8');
const styles = fs.readFileSync(path.join(rendererDir, 'styles.css'), 'utf8');
const html = fs.readFileSync(path.join(rendererDir, 'index.html'), 'utf8');
const preload = fs.readFileSync(path.join(__dirname, '..', 'src', 'main', 'preload.js'), 'utf8');
const main = fs.readFileSync(path.join(__dirname, '..', 'src', 'main', 'main.js'), 'utf8');

test('renderer exposes trust controls: error actions, read-only badge, delete confirm, risk badge', () => {
  assert.match(app, /data-action="continue-turn"/);
  assert.match(app, /data-action="retry-turn"/);
  assert.match(app, /data-action="copy-diagnostics"/);
  assert.match(app, /Разрушительная команда/);
  assert.match(app, /риск<\/span>/);
  assert.match(app, /Только чтение/);
  assert.match(app, /readonly-badge/);
  const deleteStart = app.indexOf("case 'file-delete'");
  assert.ok(deleteStart > 0, 'file-delete handler exists');
  const deleteBlock = app.slice(deleteStart, deleteStart + 900);
  assert.match(deleteBlock, /showConfirmModal/);
  assert.match(deleteBlock, /Удалить файл\?/);
  assert.match(deleteBlock, /danger: true/);
});

test('renderer includes settings data/network section, command palette and onboarding', () => {
  assert.match(parity, /Данные и сеть/);
  assert.match(parity, /Резервная копия содержит/);
  assert.match(parity, /Удалённое подключение работает по локальной сети без TLS/);
  assert.match(app, /PALETTE_COMMANDS/);
  assert.match(app, /Командная палитра/);
  assert.match(app, /event\.key\.toLowerCase\(\) === 'k'/);
  assert.match(app, /Добро пожаловать в Melon Harness/);
  assert.match(app, /runtime\.smokeTest/);
  assert.match(app, /melonHarness\.onboardingDone/);
  assert.match(main, /Командная палитра/);
  assert.match(main, /command-palette/);
  assert.match(preload, /app:command/);
  assert.match(main, /chat:continue/);
  assert.match(preload, /chat:continue/);
});

test('renderer styles and streaming path meet performance and accessibility rules', () => {
  assert.match(styles, /:focus-visible/);
  assert.match(styles, /prefers-reduced-motion: reduce/);
  assert.match(styles, /prefers-reduced-transparency: reduce/);
  assert.match(styles, /content-visibility: auto/);
  assert.match(styles, /scroll-bottom/);
  assert.match(styles, /command-palette/);
  assert.ok((styles.match(/backdrop-filter: blur\(/g) || []).length <= 3, 'backdrop filters reduced to <= 3');
  assert.ok(!/backdrop-filter: blur\((?:1[7-9]|[2-9]\d)px\)/.test(styles), 'heavy blur values were removed');
  const cssFontSizes = [...styles.matchAll(/font-size:\s*([0-9.]+)px/g)].map((m) => Number(m[1]));
  const inlineFontSizes = [...(app + parity).matchAll(/font-size:\s*([0-9.]+)px/g)].map((m) => Number(m[1]));
  assert.ok(cssFontSizes.length >= 100 && Math.min(...cssFontSizes) >= 10, 'stylesheet typography never drops below 10px');
  assert.ok(inlineFontSizes.length >= 20 && Math.min(...inlineFontSizes) >= 10, 'inline typography never drops below 10px');
  assert.match(styles, /--background: #212121/);
  assert.match(styles, /--surface: #282828/);
  assert.match(styles, /--panel-radius: 14px/);
  assert.match(styles, /--rail-width: 35px/);
  assert.match(styles, /--sidebar-width: 238px/);
  assert.match(styles, /--right-width: 380px/);
  assert.match(styles, /\.frosted-glass/);
  assert.match(html, /img-src[^"]*file:/);
  assert.match(html, /id="agentPhase"/);
  assert.match(html, /id="contextWarning"/);
  assert.match(app, /requestAnimationFrame/);
  assert.match(app, /updateStreamingMessage/);
  assert.match(app, /content\.scrollTop = previousTop/);
  assert.match(parity, /previousScroll/);
});

function loadRenderer() {
  const vm = require('vm');
  const fs = require('fs');
  const path = require('path');
  const rendererDir = path.join(__dirname, '..', 'src', 'renderer');
  const stubEl = () => ({
    innerHTML: '',
    textContent: '',
    value: '',
    hidden: false,
    style: {},
    dataset: {},
    classList: (() => { const set = new Set(); return { add(...c) { c.forEach((x) => set.add(x)); }, remove(...c) { c.forEach((x) => set.delete(x)); }, toggle(c, force) { const on = force === undefined ? !set.has(c) : !!force; if (on) set.add(c); else set.delete(c); return on; }, contains(c) { return set.has(c); } }; })(),
    addEventListener() {},
    removeEventListener() {},
    querySelector() { return null; },
    querySelectorAll() { return []; },
    appendChild() {},
    focus() {},
    select() {},
    scrollIntoView() {},
    scrollTo() {},
    getBoundingClientRect() { return { top: 0, left: 0, width: 100, height: 100 }; },
    offsetParent: null,
    getClientRects() { return []; },
    click() {},
    setAttribute() {},
    closest() { return null; },
    contains() { return false; }
  });
  const elements = new Map();
  const document = {
    getElementById(id) {
      if (!elements.has(id)) elements.set(id, stubEl());
      return elements.get(id);
    },
    querySelector() { return null; },
    querySelectorAll() { return []; },
    addEventListener() {},
    createElement() { return stubEl(); },
    activeElement: null,
    body: stubEl(),
    documentElement: stubEl()
  };
  const storage = new Map();
  const context = {
    window: null,
    document,
    localStorage: {
      getItem(key) { return storage.has(key) ? storage.get(key) : null; },
      setItem(key, value) { storage.set(key, String(value)); },
      removeItem(key) { storage.delete(key); }
    },
    console,
    setTimeout,
    clearTimeout,
    setInterval: (fn, ms) => { const t = setInterval(fn, ms); if (t && t.unref) t.unref(); return t; },
    clearInterval,
    requestAnimationFrame: (fn) => setTimeout(fn, 0),
    cancelAnimationFrame() {},
    performance: { now: () => Date.now() },
    CSS: { escape: (value) => String(value).replace(/[^a-zA-Z0-9_-]/g, '\\$&') },
    navigator: { clipboard: { writeText: async () => {} } },
    Intl, Date, Math, JSON, URL, Map, Set, Promise, Number, String, Array,
    Object, Boolean, RegExp, Error, TypeError, parseFloat, parseInt, isNaN,
    encodeURIComponent, decodeURIComponent
  };
  context.window = context;
  context.globalThis = context;
  context.self = context;
  context.melon = { on() {}, invoke() { return new Promise(() => {}); } };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(path.join(rendererDir, 'app.js'), 'utf8'), context, { filename: 'app.js' });
  vm.runInContext(fs.readFileSync(path.join(rendererDir, 'parity.js'), 'utf8'), context, { filename: 'parity.js' });
  return {
    context,
    elements,
    run: (code) => vm.runInContext(code, context)
  };
}

test('renderer DOM smoke: command palette, onboarding, read-only badge, error actions and settings', async () => {
  const app = loadRenderer();
  const { run, elements } = app;
  run(`
    state.data = {
      config: { accessMode: 'readOnly', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm' },
      threads: [],
      projects: [],
      account: { signedIn: true }
    };
    state.runtime = {
      smokeTest: false,
      dataPath: '/home/user/.config/melon-harness',
      attachmentsPath: '/home/user/.config/melon-harness/media/attachments',
      backupPaths: ['harness.json.bak', 'harness.json.bak.2', 'harness.json.bak.3'],
      plugins: [], bundles: [], skills: [], models: [], jobs: [], mcpServers: [], lspServers: [], terminalTabs: []
    };
    ui.onboardingDismissed = false;
    ui.settingsOpen = false;
    ui.modelPickerOpen = false;
    ui.commandPaletteOpen = false;
    ui.modal = null;
  `);
  assert.equal(run('shouldShowOnboarding()'), true);
  assert.match(run('renderOnboardingHTML()'), /Добро пожаловать в Melon Harness[\s\S]*Начать работу/);
  run('state.runtime.smokeTest = true');
  assert.equal(run('shouldShowOnboarding()'), false);
  run('state.runtime.smokeTest = false; ui.settingsOpen = true');
  assert.equal(run('shouldShowOnboarding()'), false);
  run('ui.settingsOpen = false; ui.onboardingDismissed = true');
  assert.equal(run('shouldShowOnboarding()'), false);

  run('openCommandPalette()');
  assert.equal(run('ui.commandPaletteOpen'), true);
  const paletteHTML = run('renderCommandPaletteHTML()');
  assert.match(paletteHTML, /role="dialog"/);
  assert.match(paletteHTML, /id="commandInput"/);
  assert.match(paletteHTML, /data-command="new-chat"/);
  run('ui.commandQuery = "диагност"');
  assert.equal(run('commandPaletteItems().map((item) => item.id).join(",")'), 'export-diagnostics,copy-diagnostics,open-log');
  run('ui.commandQuery = ""; ui.commandPaletteOpen = false');

  run('renderTopbarParity()');
  assert.match(elements.get('topbar').innerHTML, /Только чтение/);
  const general = run('renderGeneralTabParity()');
  assert.match(general, /Данные и сеть/);
  assert.match(general, /Резервная копия содержит/);
  assert.equal((general.match(/data-action="export-diagnostics"/g) || []).length, 1);
  assert.equal((general.match(/data-action="backup-settings"/g) || []).length, 1);
  assert.equal((general.match(/data-action="restore-backup"/g) || []).length, 1);

  const errorCard = run(`renderMessageHTML({
    id: 'm1', role: 'assistant', text: 'Частичный ответ', reasoning: 'мысль',
    isError: true, errorNotice: 'Сбой. Частичный ответ сохранён', toolCalls: []
  }, { id: 't1', title: 'Чат' })`);
  assert.match(errorCard, /data-action="continue-turn"/);
  assert.match(errorCard, /data-action="retry-turn"/);
  assert.match(errorCard, /data-action="copy-diagnostics"/);
  assert.match(errorCard, /Частичный ответ/);

  const riskyCard = run(`renderToolCallHTML({ id: 'c1', name: 'bash', arguments: '{"command":"rm -rf build"}', result: 'ok', isError: false })`);
  assert.match(riskyCard, /риск/);
  assert.match(riskyCard, /class="p2-tool"/);

  const attachmentMessage = run(`renderMessageHTML({
    id: 'm3', role: 'user', text: 'смотри', attachments: [{
      id: 'a1', name: 'pixel.png', kind: 'image', size: 2048,
      path: '/tmp/pixel.png', url: 'file:///tmp/pixel.png', mime: 'image/png', dataUrl: ''
    }]
  }, { id: 't1', title: 'Чат' })`);
  assert.match(attachmentMessage, /class="attach-thumb"/);
  assert.match(attachmentMessage, /file:\/\/\/tmp\/pixel\.png/);
  assert.match(attachmentMessage, /2\.0 КБ/);
});

test('renderer optimization UI: code highlighting, message search filters, settings and hotkeys', () => {
  const harness = loadRenderer();
  const { run, elements } = harness;

  assert.equal(
    run('renderInlineMarkdown("`**код**` и **жирный**")'),
    '<code>**код**</code> и <strong>жирный</strong>'
  );
  const highlighted = run('highlightCode("const x = 42; // hi", "js")');
  assert.match(highlighted, /tok-key/);
  assert.match(highlighted, /tok-number/);
  assert.match(highlighted, /tok-comment/);
  assert.match(run('highlightCode("<b>", "plain")'), /&lt;b&gt;/);

  const markdown = run('renderMarkdown("```js\\nconst x = 1;\\n```")');
  assert.match(markdown, /class="code-block"/);
  assert.match(markdown, /data-action="copy-code"/);
  assert.match(markdown, /tok-key/);

  run(`
    state.data = {
      config: { accessMode: 'write', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: 'k' },
      threads: [
        { id: 't-new', title: 'Свежий чат', projectID: 'p1', updatedAt: new Date().toISOString(), messages: [
          { role: 'user', text: 'нужно найти иголку в тексте', attachments: [] },
          { role: 'assistant', text: 'ответ про иголку', attachments: [] }
        ] },
        { id: 't-old', title: 'Старый чат', projectID: null, updatedAt: '2020-01-01T00:00:00.000Z', messages: [] }
      ],
      projects: [{ id: 'p1', name: 'Проект', path: '/home/user/project' }],
      selectedThreadID: 't-new',
      account: { signedIn: false }
    };
    state.runtime = {
      smokeTest: false, dataPath: '/tmp', attachmentsPath: '/tmp/a', backupPaths: ['harness.json.bak'],
      plugins: [], bundles: [], skills: [], models: [], jobs: [], mcpServers: [], lspServers: [], terminalTabs: []
    };
    ui.search = 'иголк';
    ui.searchProject = '';
    ui.searchDate = 'all';
    ui.archiveOpen = false;
  `);
  run('renderSidebar()');
  const sidebar = elements.get('sidebar').innerHTML;
  assert.match(sidebar, /<mark class="search-hit">иголк<\/mark>/);
  assert.match(sidebar, /Найдено: /);
  assert.match(sidebar, /row-title">Свежий чат/);
  assert.doesNotMatch(sidebar, /Старый чат/);
  assert.match(sidebar, /role="button" tabindex="0" aria-current="true"/);
  assert.match(sidebar, /id="sidebarProjectFilter"/);
  assert.match(sidebar, /id="sidebarDateFilter"/);

  run('ui.search = ""; ui.searchDate = "7d"; renderSidebar()');
  const recent = elements.get('sidebar').innerHTML;
  assert.match(recent, /Свежий чат/);
  assert.doesNotMatch(recent, /Старый чат/);

  run('ui.searchDate = "all"; ui.searchProject = "missing"; renderSidebar()');
  assert.doesNotMatch(elements.get('sidebar').innerHTML, /Свежий чат/);
  run('ui.searchProject = ""');

  const general = run('renderGeneralTabParity()');
  assert.match(general, /Производительность и интерфейс/);
  assert.match(general, /data-action="save-ui-scale"/);
  assert.match(general, /data-action="save-max-steps"/);
  assert.match(general, /id="generalMaxSteps"/);
  assert.match(general, /data-key="minimizeToTray"/);
  assert.match(general, /data-key="llmCompact"/);
  assert.match(general, /data-key="promptCache"/);
  assert.match(general, /Тёмная тема:/);

  run('ui.commandPaletteOpen = true; ui.commandQuery = "горяч"');
  assert.equal(run('commandPaletteItems().map((item) => item.id).join(",")'), 'hotkeys');
  run('ui.commandQuery = ""; ui.commandPaletteOpen = false');

  const errorCard = run(`renderMessageHTML({
    id: 'm1', role: 'assistant', text: '', isError: true, errorNotice: 'Сбой', toolCalls: []
  }, { id: 't1', title: 'Чат' })`);
  assert.match(errorCard, /data-action="open-logs"/);

  const fullOutput = run(`renderToolCallHTML({ id: 'c1', name: 'read', arguments: '{}', result: 'x', isError: false, outputPath: '/tmp/out.txt', truncated: true, fullOutputSize: 60000 })`);
  assert.match(fullOutput, /data-action="open-full-output"/);
  assert.match(fullOutput, /Открыть полный вывод/);

  assert.match(parity, /data-action="doc-reveal"/);
  assert.match(parity, /renderChatParity/);
  assert.match(parity, /chatFindInput/);
  assert.match(parity, /fileFindInput/);
  assert.match(parity, /id="fileEditorGutter"/);
  assert.match(parity, /id="fileEditorHighlight"/);
  assert.match(parity, /function startVoiceInput/);
  assert.match(parity, /function openFileFind/);
  assert.match(parity, /refreshFileEditorHighlight/);
  assert.match(app, /sectionChanged\('sidebar'/);
  assert.match(app, /renderedSignatures/);
  assert.match(preload, /system:open-logs/);
  assert.match(main, /window\.json/);
  assert.match(main, /setZoomFactor/);
  assert.match(main, /render-process-gone/);
  assert.match(main, /unresponsive/);
  assert.match(main, /minimizeToTray/);
  assert.match(styles, /\.search-hit/);
  assert.match(styles, /\.tok-key/);
  assert.match(styles, /\.editor-gutter/);
  assert.match(styles, /\.chat-find/);
  assert.match(styles, /\.file-editor-highlight/);
});


test('Linux UI parity v2: GlassTheme tokens, GlassLayout geometry and FrostedGlass-only material', () => {
  const tokens = [
    '--background: #212121', '--surface: #282828', '--chat-surface: #121212',
    '--composer-surface: #2e2e2e', '--user-bubble: #2c2c2e', '--selected-row: #444444',
    '--tile: #3d3d3d', '--control: #525252', '--text: #e5e5e5', '--heading: #d4d4d4',
    '--secondary: #bbbbbb', '--tertiary: #a2a2a2', '--faint: #898989',
    '--accent: #ffda6c', '--accent-hover: #ffe395', '--selection-edge: #f1d895',
    '--accent-ink: #211c11', '--green: #8be5ae', '--red: #ff7976', '--badge-red: #ff4244',
    '--blue: #7fb8ff', '--link: #9eb9fa', '--border: rgba(255, 255, 255, 0.09)',
    '--border-strong: rgba(255, 255, 255, 0.17)', '--hairline: rgba(255, 255, 255, 0.065)',
    '--hairline-strong: rgba(255, 255, 255, 0.12)'
  ];
  for (const token of tokens) assert.ok(styles.includes(token), `token ${token} matches macOS GlassTheme`);
  const metrics = [
    '--gutter: 4px', '--rail-width: 35px', '--panel-radius: 14px', '--composer-radius: 16px',
    '--topbar-height: 34px', '--panel-top: 42px', '--sidebar-width: 238px', '--right-width: 380px'
  ];
  for (const metric of metrics) assert.ok(styles.includes(metric), `metric ${metric} matches macOS GlassLayout`);
  const blurs = styles.match(/backdrop-filter:\s*blur\(/g) || [];
  assert.equal(blurs.length, 1, 'FrostedGlass is the single backdrop-filter rule');
  assert.match(styles, /\.frosted-glass,[\s\S]*?backdrop-filter: blur\(16px\) saturate\(160%\)/);
  assert.match(styles, /prefers-reduced-transparency: reduce[\s\S]*?backdrop-filter: none/);
  assert.match(styles, /\.p2-popover,\s*\.p2-limits-popover,\s*\.p2-login-card/);
  assert.doesNotMatch(styles, /ultraThinMaterial|NSVisualEffectView|glassEffect/);
  assert.doesNotMatch(html, /ultraThinMaterial|NSVisualEffectView|glassEffect/);
});

test('Linux UI parity v2: shell, rail, topbar popovers and sidebar match macOS structure', () => {
  const { run, elements } = loadRenderer();
  run(`
    state.data = {
      config: { accessMode: 'readOnly', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: 'k' },
      threads: [
        { id: 't1', title: 'Проверка паритета', projectID: 'p1', updatedAt: new Date().toISOString(), messages: [{ id: 'm1', role: 'assistant', text: 'Текст про проверку паритета', createdAt: new Date().toISOString() }] },
        { id: 't2', title: 'Архивный чат', projectID: null, archived: true, updatedAt: '2024-01-01T00:00:00Z', messages: [] }
      ],
      projects: [{ id: 'p1', name: 'Melon Harness V2', path: '/home/user/project', lastOpenedAt: new Date().toISOString() }],
      selectedThreadID: 't1', selectedProjectID: 'p1',
      account: { signedIn: true, user: { displayName: 'Иван' }, bonus: { unlimited: false, limit: 100, remaining: 25 } },
      subagentRuns: [{ id: 'r1', parentThreadID: 't1', name: 'scout', description: 'Разведка кода', status: 'running', startedAt: new Date().toISOString(), messages: [], usage: { total: 1200 } }],
      jobs: []
    };
    state.runtime = {
      smokeTest: true, plugins: [], bundles: [], skills: [], models: [], jobs: [{ id: 'job-1', title: 'dev server', command: 'npm run dev', status: 'running', startedAt: new Date().toISOString() }],
      mcpServers: [], lspServers: [], terminalTabs: [], workspacePath: '/home/user/project', defaultWorkspacePath: '/home/user/workspace'
    };
    ui.search = ''; ui.searchProject = ''; ui.searchDate = 'all'; ui.sidebarVisible = true; ui.rightPanel = null; ui.rightTabs = []; ui.rightTabID = null; ui.rightBarVisible = false; ui.mainPane = 'chat';
    ui.subagentsOpen = false; ui.jobsOpen = false; ui.projectSwitcherOpen = false;
  `);
  run('renderRail()');
  const rail = elements.get('rail').innerHTML;
  assert.match(rail, /class="p2-rail-primary" data-action="new-chat"/);
  assert.match(rail, /class="p2-rail-group"/);
  assert.match(rail, /data-panel="changes"[^>]*title="Изменения \(⌘4\)"/);
  assert.match(rail, /data-action="open-settings"/);
  run('renderTopbarParity()');
  const topbar = elements.get('topbar').innerHTML;
  assert.match(topbar, /data-action="toggle-sidebar"/);
  assert.match(topbar, /id="topbarBreadcrumb" class="p2-breadcrumb" data-action="project-switcher-toggle"/);
  assert.match(topbar, /p2-breadcrumb-project">Melon Harness V2</);
  assert.match(topbar, /p2-breadcrumb-thread">Проверка паритета</);
  assert.match(topbar, /readonly-badge[^>]*>[\s\S]*?Только чтение/);
  assert.match(topbar, /id="subagentsCounter"[^>]*>.*Субагенты 1/);
  assert.match(topbar, /id="jobsCounter"[^>]*>.*Фоновые задачи: 1/);
  assert.match(topbar, /data-action="open-session"[^>]*title="Панель сессии"/);
  assert.match(topbar, /data-action="open-project-details"/);
  assert.match(topbar, /data-action="toggle-right-panel"/);

  run('ui.projectSwitcherOpen = true');
  const switcher = run('p2ProjectSwitcherHTML()');
  assert.match(switcher, /width:286px/);
  assert.match(switcher, /p2-ps-label">ПРОЕКТ</);
  assert.match(switcher, /p2-ps-name">Melon Harness V2</);
  assert.match(switcher, /p2-ps-name">Рабочая область</);
  assert.match(switcher, /Открыть папку…/);
  assert.match(switcher, /Убрать «Melon Harness V2» из списка/);
  run('ui.projectSwitcherOpen = false; ui.subagentsOpen = true');
  const subagents = run('p2SubagentsPopoverHTML()');
  assert.match(subagents, /width:400px/);
  assert.match(subagents, /p2-sub-title">Разведка кода</);
  assert.match(subagents, /1\.2K ток/);
  assert.match(subagents, /data-action="p2-subagent-open" data-id="r1"/);
  run('state.data.subagentRuns = []');
  assert.match(run('p2SubagentsPopoverHTML()'), /Субагентов пока нет[\s\S]*ширина|width:340px/);
  run('ui.subagentsOpen = false; ui.jobsOpen = true');
  const jobs = run('p2JobsPopoverHTML()');
  assert.match(jobs, /width:580px/);
  assert.match(jobs, /Выполняется 1/);
  assert.match(jobs, /p2-job-cmd[^>]*>npm run dev</);
  assert.match(jobs, /data-action="p2-job-toggle" data-id="job-1"/);
  assert.match(jobs, /data-action="p2-job-kill"|p2-job-toggle/);

  run('ui.jobsOpen = false; renderSidebar()');
  const sidebar = elements.get('sidebar').innerHTML;
  assert.match(sidebar, /class="p2-profile"/);
  assert.match(sidebar, /class="p2-profile-slice"/);
  assert.match(sidebar, /class="p2-profile-limit"[^>]*>25%/);
  assert.match(sidebar, /class="p2-profile-name"[^>]*>Иван</);
  assert.match(sidebar, /placeholder="Поиск чатов и проектов"/);
  assert.match(sidebar, /id="sidebarProjectFilter"/);
  assert.match(sidebar, /id="sidebarDateFilter"/);
  assert.match(sidebar, /ПРОЕКТЫ[\s\S]*class="p2-project-tile"/);
  assert.match(sidebar, /class="p2-project-row selected"[^>]*data-project-menu="p1"/);
  assert.match(sidebar, /data-action="project-new-chat" data-id="p1"/);
  assert.doesNotMatch(sidebar, /data-action="project-remove"/, 'project removal lives in the context menu like macOS');
  assert.match(sidebar, /АРХИВ[\s\S]*Архивный чат/);
  assert.match(sidebar, /data-action="thread-select" data-id="t1"[^>]*data-thread-menu="t1"/);
  assert.match(sidebar, /class="p2-row-time"/);
  assert.match(sidebar, /class="p2-archive|p2-thread-row archived/);
  run('ui.search = "паритет"; renderSidebar()');
  const searched = elements.get('sidebar').innerHTML;
  assert.match(searched, /mark class="search-hit"/);
  assert.match(searched, /p2-row-title">[\s\S]*?Проверка/);
  assert.match(searched, /p2-result-snippet">Найдено: [\s\S]*?паритет/);
  assert.match(searched, /СООБЩЕНИЯ/);
  run('ui.search = ""');
});

test('Linux UI parity v2: hero, transcript rows, tool cards, reasoning header and error card', () => {
  const { run } = loadRenderer();
  run(`
    state.data = {
      config: { accessMode: 'workspaceWrite', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: '' },
      threads: [], projects: [], account: { signedIn: true }, selectedThreadID: null
    };
    state.runtime = { smokeTest: true, plugins: [], bundles: [], skills: [], models: [], jobs: [], mcpServers: [], lspServers: [], terminalTabs: [] };
    ui.attachments = [];
  `);
  const hero = run('p2RenderHero()');
  assert.match(hero, /class="p2-hero"/);
  assert.match(hero, /p2-hero-logo[^>]*src="\.\.\/\.\.\/assets\/melon\.svg"/);
  assert.match(hero, /p2-hero-brand">Melon Harness</);
  assert.match(hero, /p2-hero-title">Что будем делать\?</);
  assert.match(hero, /Опишите задачу — агент изучит проект, внесёт правки и проверит результат\./);
  assert.match(hero, /data-action="hero-connect"[\s\S]*?Подключить Melon API/);
  assert.match(hero, /data-action="project-add"[\s\S]*?Открыть папку проекта/);
  for (const label of ['Изучи проект', 'Найди баг', 'Напиши тесты', 'Собери проект']) {
    assert.match(hero, new RegExp(`class="p2-prompt-pill"[^>]*>[\\s\\S]*?${label}`));
  }
  assert.match(styles, /\.p2-hero-title \{[^}]*font-size: 29px/);
  assert.match(styles, /\.p2-hero-sub \{[^}]*max-width: 390px/);

  const userCard = run(`renderMessageHTML({
    id: 'u1', role: 'user', text: 'Привет', attachments: [{ id: 'a1', name: 'pixel.png', kind: 'image', size: 2048, path: '/tmp/p.png', url: 'file:///tmp/p.png' }], createdAt: new Date().toISOString()
  }, { id: 't1', title: 'Чат', messages: [] })`);
  assert.match(userCard, /class="message-row user" data-message-id="u1"/);
  assert.match(userCard, /class="p2-user-bubble"/);
  assert.match(userCard, /class="p2-user-attach"/);
  assert.match(userCard, /class="attach-thumb"[^>]*file:\/\/\/tmp\/p\.png/);
  assert.match(userCard, /2\.0 КБ/);
  assert.match(userCard, /class="p2-user-meta"/);
  assert.match(userCard, /data-action="copy-message"/);

  const assistant = run(`renderMessageHTML({
    id: 'a1', role: 'assistant', text: 'Готово', reasoning: 'План', createdAt: new Date().toISOString(), finishedAt: new Date().toISOString(),
    usage: { total: 1234 },
    toolCalls: [{ id: 'c1', name: 'bash', arguments: '{"command":"rm -rf build"}', result: 'ok', isError: false, outputPath: '/tmp/out.txt' }]
  }, { id: 't1', title: 'Чат', messages: [] })`);
  assert.match(assistant, /class="message-row assistant" data-message-id="a1"/);
  assert.doesNotMatch(assistant, /assistant-card/);
  assert.match(assistant, /<button class="p2-reasoning" data-action="open-thoughts" data-id="a1"/);
  assert.doesNotMatch(assistant, /<details class="reasoning-box"/, 'reasoning opens the right-sidebar panel like macOS');
  assert.doesNotMatch(assistant, /class="p2-tool"/, 'tool activity lives in the Размышления panel, not inline like macOS');
  const toolCard = run(`renderToolCallHTML({ id: 'c1', name: 'bash', arguments: '{"command":"rm -rf build"}', result: 'ok', isError: false, outputPath: '/tmp/out.txt' })`);
  assert.match(toolCard, /class="p2-tool"/);
  assert.match(toolCard, /p2-tool-name">Bash · rm -rf build</);
  assert.match(toolCard, /p2-tool-risk[\s\S]*?риск/);
  assert.match(toolCard, /p2-tool-result-head/);
  assert.match(toolCard, /data-action="open-full-output" data-path="\/tmp\/out\.txt"/);
  const collapsedTool = run(`renderToolCallHTML({ id: 'c2', name: 'read', arguments: '{"file_path":"a.txt"}', result: 'x', isError: false })`);
  assert.match(collapsedTool, /class="p2-tool-body" hidden/, 'collapsed tool body stays in the DOM for expansion');
  assert.match(assistant, /class="p2-msg-footer"[\s\S]*?data-action="speak-message"[\s\S]*?1234 токенов/);


  const errorCard = run(`renderMessageHTML({
    id: 'e1', role: 'assistant', text: 'Частичный ответ', reasoning: 'мысль', isError: true, errorNotice: '429: общий лимит исчерпан', toolCalls: []
  }, { id: 't1', title: 'Чат', messages: [] })`);
  assert.match(errorCard, /class="p2-error-card"/);
  assert.match(errorCard, /p2-error-title">Ошибка запроса|p2-error-title">Соединение прервано/);
  assert.match(errorCard, /data-action="continue-turn"/);
  assert.match(errorCard, /data-action="retry-turn"/);
  assert.match(errorCard, /data-action="limits-checkin"[\s\S]*?Чек Ин/);
  assert.match(errorCard, /data-action="copy-diagnostics"/);
  assert.match(errorCard, /data-action="open-logs"/);
  assert.match(errorCard, /data-action="p2-copy"/);
});

test('Linux UI parity v2: bars above composer, question card and composer controls', () => {
  const { run, elements } = loadRenderer();
  run(`
    state.data = {
      config: { accessMode: 'workspaceWrite', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: '' },
      threads: [{
        id: 't1', title: 'Чат', projectID: null, updatedAt: new Date().toISOString(),
        messages: [{ id: 'u1', role: 'user', text: 'Запрос', createdAt: new Date().toISOString() }],
        todos: [{ content: 'Сделать', status: 'in_progress' }, { content: 'Готово', status: 'completed' }],
        presentedFiles: ['/tmp/report.md'], queue: [{ id: 'q1', text: 'Следующее сообщение' }],
        goal: 'Цель чата', goalDone: false, diffAdded: 3, diffRemoved: 1
      }],
      projects: [], selectedThreadID: 't1', account: { signedIn: true }
    };
    state.runtime = { smokeTest: true, plugins: [], bundles: [], skills: [], models: [], jobs: [], mcpServers: [], lspServers: [], terminalTabs: [],
      runningThreadIDs: [], pausedThreadIDs: [], contextInfo: { percent: 85, estimatedTokens: 8500, contextWindow: 10000 } };
    ui.rightPanel = null; ui.mainPane = 'chat'; ui.question = null; ui.attachments = [];
    ui.composerDraft = '';
  `);
  run('renderContextExtras()');
  const changes = elements.get('changesPillHost').innerHTML;
  assert.match(changes, /class="p2-changes-pill"[^>]*data-panel="changes"/);
  assert.match(changes, /\+3[\s\S]*?−1[\s\S]*?строк изменено/);
  const todo = elements.get('todoStrip').innerHTML;
  assert.match(todo, /class="p2-bar p2-todo-bar/);
  assert.match(todo, /p2-bar-title">Задачи</);
  assert.match(todo, /Выполнено 1 из 2 · осталось 1|Выполнено 1 из 2 · в работе 1/);
  assert.match(todo, /data-action="p2-todo-toggle"/);
  assert.match(todo, /p2-todo-progress-fill/);
  const presented = elements.get('presentedRow').innerHTML;
  assert.match(presented, /p2-presented-bar/);
  assert.match(presented, /Результаты[\s\S]*?1 файл · откроется в просмотрщике/);
  assert.match(presented, /data-action="presented-clear"/);
  assert.match(presented, /p2-presented-pill" data-action="open-doc" data-path="\/tmp\/report\.md"/);
  const queue = elements.get('queueCard').innerHTML;
  assert.match(queue, /p2-queue-bar/);
  assert.match(queue, /В ОЧЕРЕДИ/);
  assert.match(queue, /data-action="queue-edit" data-id="q1"/);
  assert.match(queue, /data-action="queue-remove" data-id="q1"/);
  assert.match(elements.get('goalBar').innerHTML, /ЦЕЛЬ[\s\S]*?Цель чата[\s\S]*?data-action="goal-complete"/);
  run('state.data.config.planMode = true; renderContextExtras()');
  const plan = elements.get('planApprovalBar').innerHTML;
  assert.match(plan, /p2-bar-title">Режим плана</);
  assert.match(plan, /Пока план не утверждён, инструменты записи скрыты/);
  assert.match(plan, /data-action="plan-approve"[\s\S]*?Утвердить план/);
  run('state.data.config.planMode = false; state.runtime.runningThreadIDs = ["t1"]; state.runtime.pausedThreadIDs = ["t1"]; renderAll()');
  assert.match(elements.get('pausedBar').innerHTML, /Агент на паузе[\s\S]*?data-action="agent-pause-toggle"[\s\S]*?Продолжить[\s\S]*?data-action="stop-agent"[\s\S]*?Остановить/);

  run(`ui.question = { id: 'q1', questions: [{ id: 'x1', header: 'Выбор', question: 'Что делать?', options: [{ label: 'A', description: 'Первый' }, { label: 'B' }] }] }`);
  run('renderQuestionCard()');
  const question = elements.get('questionCard').innerHTML;
  assert.match(question, /p2-question-card/);
  assert.match(question, /Вопрос от Melon/);
  assert.match(question, /Ответ нужен агенту, чтобы продолжить/);
  assert.match(question, /1 вопрос/);
  assert.match(question, /p2-q-header">ВЫБОР/);
  assert.match(question, /data-action="question-option" data-qid="x1" data-value="A"/);
  assert.match(question, /data-qid="x1".*p2-q-input|data-question-input="x1"/);
  assert.match(question, /Выберите вариант или впишите свой ответ/);
  assert.match(question, /data-action="question-skip"[\s\S]*?Пропустить/);
  assert.match(question, /data-action="question-submit" disabled/);
  run(`ui.question = null; ui.composerDraft = ''; ui.questionSelections = {}; ui.questionCustom = {}; state.runtime.runningThreadIDs = []; state.runtime.pausedThreadIDs = [];`);

  run('renderComposer()');
  assert.match(elements.get('composerInput').placeholder, /Продолжите задачу или задайте вопрос…/);
  run('const keepThreads = state.data.threads; state.data.threads = [{ id: "empty", title: "Новый чат", projectID: null, updatedAt: new Date().toISOString(), messages: [] }]; state.data.selectedThreadID = "empty"; renderComposer()');
  assert.match(elements.get('composerInput').placeholder, /Что сделать в рабочей области\?/);
  run('state.data.threads = keepThreads; state.data.selectedThreadID = "t1"; renderComposer()');
  assert.match(elements.get('modelButton').innerHTML, /p2-model-glyph/);
  assert.match(elements.get('accessButton').innerHTML, /Запись в рабочей области/);
  assert.match(elements.get('connectBanner').innerHTML, /Melon API не подключён — новые сообщения не отправятся[\s\S]*?Настроить/);
  assert.match(elements.get('contextWarning').innerHTML, /Контекст заполнен на 85%/);
  assert.match(elements.get('contextWarning').innerHTML, /data-action="limits-compact"[\s\S]*?Сжать[\s\S]*?data-action="limits-open"[\s\S]*?Подробнее/);
  run('state.data.threads.find((t) => t.id === "t1").queue = []; state.runtime.runningThreadIDs = ["t1"]; renderComposer()');
  assert.equal(run('document.getElementById("pauseButton").hidden'), false);
  assert.equal(run('document.getElementById("sendButton").classList.contains("stop")'), true);
  run('state.runtime.runningThreadIDs = []; renderComposer()');
  assert.equal(run('document.getElementById("pauseButton").hidden'), true);
  assert.equal(run('document.getElementById("sendButton").classList.contains("stop")'), false);
  assert.match(html, /id="pauseButton" class="pause-button" data-action="agent-pause-toggle"/);
});

test('Linux UI parity v2: overlays — model picker, limits, access, plus, login, onboarding, palette', () => {
  const { run } = loadRenderer();
  run(`
    state.data = {
      config: { accessMode: 'workspaceWrite', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: 'k', reasoningEffort: '' },
      threads: [], projects: [], account: { signedIn: false }, selectedThreadID: null
    };
    state.runtime = { smokeTest: false, plugins: [], bundles: [], skills: [], models: [], jobs: [], mcpServers: [], lspServers: [], terminalTabs: [], accountAuth: null, remote: {}, update: {} };
    ui.settingsTab = 'general'; ui.onboardingDismissed = false; ui.settingsOpen = false; ui.loginDismissed = false;
    ui.accountAuth = { loading: false, email: '', challengeID: null, step: null, flowToken: null, message: null, error: null };
    ui.modelPickerProvider = null; ui.modelPickerOpen = false; ui.plusOpen = false; ui.accessOpen = false; ui.limitsOpen = false;
    ui.loginAgreed = false; ui.limitsPage = 'limits';
  `);
  const picker = run('renderModelPickerHTML()');
  assert.match(picker, /class="model-picker p2-picker"/);
  assert.match(picker, /p2-picker-free-title">Бесплатные модели</);
  assert.match(picker, /p2-picker-empty">Пользовательские провайдеры не добавлены</);
  assert.match(picker, /data-action="model-picker-page" data-page="melon"/);
  run(`state.data.config.providers = [{ id: 'p1', name: 'DeepSeek', baseURL: 'https://api.deepseek.com/v1', models: ['deepseek-chat'] }]; ui.modelPickerProvider = 'p1'; state.runtime.models = [{ id: 'free-1', title: 'Free One', isThirsty: true }]; ui.modelPickerProviders = { p1: [{ id: 'deepseek-chat', title: 'DeepSeek Chat' }] }`);
  const providerPage = run('renderModelPickerHTML()');
  assert.match(providerPage, /data-action="model-picker-back"/);
  assert.match(providerPage, /data-action="pick-provider-load" data-id="p1"/);
  assert.match(providerPage, /p2-picker-model-title">DeepSeek Chat</);
  assert.match(providerPage, /REASONING EFFORT/);
  assert.match(providerPage, /p2-effort-btn[^>]*>Low</);
  run(`ui.modelPickerProvider = 'melon';`);
  const melonPage = run('renderModelPickerHTML()');
  assert.match(melonPage, /id="pickerManualModel"/);
  assert.match(melonPage, /data-action="model-picker-manual"[\s\S]*?Выбрать/);
  assert.match(melonPage, /THIRSTY MODELS/);
  assert.match(melonPage, /p2-picker-model-title">Free One</);
  assert.ok(styles.includes('.p2-picker-head') && styles.includes('height: 50px'));
  assert.ok(styles.includes('.p2-picker-free') && styles.includes('min-height: 56px'));
  assert.ok(styles.includes('.p2-picker-model') && styles.includes('height: 32px'));
  run('ui.modelPickerProvider = null; ui.modelPickerProviders = {}');

  run('ui.limitsOpen = true; state.data.account = { signedIn: true, bonus: { unlimited: false, limit: 1000, remaining: 250, checkedIn: true, resetsAt: new Date(Date.now() + 3600000).toISOString() } }; state.runtime.contextInfo = { estimatedTokens: 32000, contextWindow: 128000, percent: 25 }');
  const limits = run('renderLimitsHTML()');
  assert.match(limits, /class="limits-card p2-limits-popover"/);
  assert.match(limits, /width:360px/);
  assert.match(limits, /Режим плана/);
  assert.match(limits, /data-action="limits-plan-toggle"/);
  assert.match(limits, /Бонусные модели/);
  assert.match(limits, /p2-limits-pct[^>]*>25%/);
  assert.match(limits, /Осталось 250 из 1K токенов/);
  assert.match(limits, /data-action="limits-checkin"/);
  assert.match(limits, /p2-limits-context-row" data-action="p2-limits-page" data-page="context"/);
  assert.doesNotMatch(limits, /limits-close/, 'macOS limits popover has no modal close button');
  run('ui.limitsPage = "context"');
  const context = run('renderLimitsHTML()');
  assert.match(context, /p2-context-ring/);
  assert.match(context, /25%/);
  assert.match(context, /Сколько этого чата видит модель одновременно\./);
  assert.match(context, /32K \/ 128K токенов/);
  assert.match(context, /data-action="limits-compact"[\s\S]*?Компакт/);
  assert.ok(styles.includes('.p2-context-ring') && styles.includes('width: 62px'));

  run('ui.accessOpen = true; ui.p2Anchors.access = { left: 100, top: 740, right: 132, bottom: 770, width: 32, height: 30 }');
  const access = run('renderAccessMenuHTML()');
  assert.match(access, /class="floating-menu p2-menu p2-access-menu" style="left:8px;bottom:72px;width:264px;"/);
  assert.match(access, /p2-caret p2-caret-bottom" style="left:102px"/);
  assert.match(access, /ДОСТУП АГЕНТА/);
  assert.equal((access.match(/data-action="access-set"/g) || []).length, 3, 'access chooser has exactly three rights');
  assert.match(access, /data-action="access-set" data-mode="readOnly"/);
  assert.match(access, /Только чтение/);
  assert.ok(access.includes('assets/sf/eye.png') && access.includes('assets/sf/square.and.pencil.png') && access.includes('assets/sf/lock.open.png'));
  assert.doesNotMatch(access, /p2-access-detail|Действует для всех чатов и субагентов/, 'access chooser has no extra descriptive text');

  run('ui.plusOpen = true; ui.p2Anchors.plus = { left: 80, top: 742, right: 102, bottom: 766, width: 22, height: 24 }; state.data.threads = [{ id: "t1", title: "Чат", messages: [{ id: "m1", role: "user", text: "x" }], queue: [] }]; state.data.selectedThreadID = "t1"');
  const plus = run('renderPlusMenuParity()');
  assert.match(plus, /width:300px/);
  assert.match(plus, /p2-caret p2-caret-bottom/);
  for (const item of ['Фото', 'Файл', 'Голосовой ввод', 'Режим чата', 'Боковой чат', 'Импорт DeepSeek…', 'Открыть проект…', 'Новый чат', 'Проверить Melon API', 'Настройки Melon API…', 'Очистить диалог']) {
    assert.ok(plus.includes(item), `plus menu item ${item}`);
  }
  assert.match(plus, /p2-menu-row danger[\s\S]*?Очистить диалог/);
  run('state.data.threads = []; state.data.selectedThreadID = null');
  assert.doesNotMatch(run('renderPlusMenuParity()'), /Очистить диалог/);

  const login = run('renderLoginHTML()');
  assert.match(login, /class="p2-login-card" data-modal="login"/);
  assert.match(login, /p2-login-melon[\s\S]*?<h2>Melon Harness<\/h2>[\s\S]*?Вход в аккаунт/);
  assert.match(login, /id="accountEmail"/);
  assert.match(login, /data-action="p2-login-consent"[\s\S]*?Я согласен с условиями и политикой конфиденциальности melon\.su/);
  assert.match(login, /data-action="account-send-code"/);
  assert.match(login, /Регистрация на melon\.su/);
  assert.match(login, /Сессия хранится только на этом Mac/);
  assert.match(login, /data-action="login-use-key"[\s\S]*?data-action="login-skip"/);
  run(`ui.accountAuth = { loading: false, email: 'me@melon.su', challengeID: 'c1', step: null, flowToken: null, message: '', error: '' }`);
  const codeStep = run('renderLoginHTML()');
  assert.match(codeStep, /id="accountCode"/);
  assert.match(codeStep, /data-action="login-change-email"[\s\S]*?Изменить/);
  assert.match(codeStep, /data-action="account-send-code"[\s\S]*?Отправить код ещё раз/);
  run(`ui.accountAuth.step = '2fa'; ui.accountAuth.flowToken = 'f1'`);
  const twofa = run('renderLoginHTML()');
  assert.match(twofa, /Двухфакторная защита/);
  assert.match(twofa, /id="account2faCode"/);
  assert.match(twofa, /Введите шестизначный код из приложения-аутентификатора\./);
  assert.match(twofa, /data-action="p2-login-cancel-2fa"[\s\S]*?Отмена/);

  const onboarding = run('renderOnboardingHTML()');
  assert.match(onboarding, /class="p2-onb-card-shell"/);
  assert.match(onboarding, /Добро пожаловать в Melon Harness/);
  assert.match(onboarding, /Четыре шага до первого чата/);
  for (const title of ['1 · Подключение', '2 · Модель', '3 · Проект', '4 · Горячие клавиши']) assert.ok(onboarding.includes(title));
  assert.match(onboarding, /id="onboardingApiKey"/);
  assert.match(onboarding, /data-action="onboarding-open-model"[\s\S]*?Выбрать/);
  assert.match(onboarding, /data-action="onboarding-open-project"[\s\S]*?Открыть проект…/);
  assert.match(onboarding, /Ctrl\+K/);
  assert.match(onboarding, /data-action="onboarding-done"[\s\S]*?Начать работу/);

  assert.equal(run('commandPaletteItems().length'), 20);
  const ids = run('commandPaletteItems().map((item) => item.id)');
  for (const id of ['new-chat', 'open-project', 'open-settings', 'open-model-picker', 'compact-context', 'continue-response', 'retry-response', 'toggle-sidebar', 'toggle-right-panel', 'export-diagnostics', 'copy-diagnostics', 'open-log', 'hotkeys', 'backup-settings', 'restore-backup', 'check-updates']) {
    assert.ok(ids.includes(id), `palette command ${id}`);
  }
  run('ui.commandPaletteOpen = true; ui.commandQuery = ""');
  const palette = run('renderCommandPaletteHTML()');
  assert.match(palette, /class="command-palette p2-palette"/);
  assert.match(palette, /id="commandInput"/);
  assert.match(palette, /p2-palette-list/);
  assert.match(palette, /data-command="continue-response"/);
  assert.match(palette, /↑↓ выбрать · Enter выполнить · Esc закрыть/);
});

test('Linux UI parity v2: settings modal, tabs and field structure', () => {
  const { run } = loadRenderer();
  run(`
    state.data = {
      config: { accessMode: 'workspaceWrite', providers: [{ id: 'p1', name: 'DeepSeek', baseURL: 'https://api.deepseek.com/v1', models: ['deepseek-chat'] }], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: 'k', reasoningEffort: '' },
      threads: [], projects: [], selectedProjectID: null, selectedThreadID: null,
      account: { signedIn: true, user: { email: 'me@melon.su', displayName: 'Иван' }, bonus: { unlimited: false, limit: 1000, remaining: 250, checkedIn: false, rankName: 'Melon', resetsAt: new Date().toISOString(), referralURL: 'https://melon.su/r/1', telegramReferralURL: 'https://t.me/ref' } }
    };
    state.runtime = { smokeTest: false, plugins: [{ id: 'core', title: 'Melon API', caption: 'Ядро', tools: ['bash'], required: true, enabled: true }, { id: 'workspace', title: 'Рабочая область', caption: 'Файлы', tools: ['read'], enabled: true }], bundles: [{ id: 'b1', title: 'Bundle', version: '1.0.0', valid: true, enabled: true, mcpServers: [] }], skills: [], models: [], jobs: [], mcpServers: [], mcpPresets: [{ id: 'files', title: 'Files', subtitle: 'files', command: 'npx', arguments: ['-y', 'files'] }], lspServers: [], terminalTabs: [], accountAuth: null, remote: { running: false, devices: [] }, update: {}, appVersion: '0.3.0-rc7', dataPath: '/home/u/.config/melon-harness', attachmentsPath: '/home/u/.config/melon-harness/media/attachments', backupPaths: ['harness.json.bak'], defaultWorkspacePath: '/home/u/workspace', platform: 'linux', arch: 'x64' };
    ui.settingsTab = 'general'; ui.providerEditor = null; ui.mcpEditor = null;
  `);
  const shell = run('renderSettingsHTMLParity()');
  assert.match(shell, /class="settings-modal p2-settings-modal" data-modal="settings" role="dialog" aria-modal="true" aria-label="Настройки"/);
  assert.match(shell, /p2-set-head[\s\S]*?<h2>Настройки<\/h2>[\s\S]*?data-action="close-settings"/);
  assert.match(shell, /class="settings-body p2-set-body"/);
  assert.match(shell, /class="settings-side p2-set-side"/);
  assert.match(shell, /class="p2-set-tab active" data-action="settings-tab" data-tab="general"/);
  assert.match(shell, /Melon Harness · 0\.3\.0-rc7/);
  assert.match(shell, /p2-set-tabhead-title">Общие</);
  for (const tab of ['Аккаунт', 'Общие', 'Провайдеры', 'Плагины', 'MCP']) assert.match(shell, new RegExp(`p2-set-tab-label">${tab}<`));

  const general = run('p2GeneralTabV2()');
  for (const section of ['Подключение', 'Модель', 'Интерфейс', 'Агент', 'Удалённое подключение', 'Обновления', 'Данные и сеть']) {
    assert.ok(general.includes(`p2-set-sec-title">${section}<`), `general section ${section}`);
  }
  assert.match(general, /id="generalApiKey"/);
  assert.match(general, /data-action="p2-toggle-key"/);
  assert.match(general, /data-action="save-connection"[\s\S]*?Сохранить и проверить/);
  assert.match(general, /id="generalBaseURL"/);
  assert.match(general, /id="generalSubagentModel"/);
  assert.match(general, /data-action="p2-general-advanced"/);
  assert.match(general, /id="generalContextWindow"/);
  assert.match(general, /id="generalMaxSteps"/);
  assert.match(general, /id="generalBrowserProxy"/);
  assert.match(general, /data-key="minimizeToTray"/);
  assert.match(general, /data-key="llmCompact"/);
  assert.match(general, /data-key="promptCache"/);
  assert.match(general, /id="generalUiScale"/);
  assert.match(general, /data-action="save-ui-scale"/);
  assert.match(general, /data-action="save-max-steps"/);
  assert.match(general, /Тёмная тема:/);
  assert.match(general, /Резервная копия содержит/);
  assert.equal((general.match(/data-action="export-diagnostics"/g) || []).length, 1);
  assert.equal((general.match(/data-action="backup-settings"/g) || []).length, 1);
  assert.equal((general.match(/data-action="restore-backup"/g) || []).length, 1);
  assert.match(general, /data-action="remote-start"[\s\S]*?Запустить/);
  assert.match(general, /id="remotePairName"/);

  const account = run('p2AccountTabV2()');
  assert.match(account, /Бонусные модели/);
  assert.match(account, /Осталось сегодня/);
  assert.match(account, /250 из 1K токенов/);
  assert.match(account, /Ранг[\s\S]*?Melon/);
  assert.match(account, /Пригласить друзей[\s\S]*?Реферальная ссылка[\s\S]*?Telegram/);
  assert.match(account, /data-action="account-checkin"[\s\S]*?Чек ин/);
  assert.match(account, /data-action="account-signout"[\s\S]*?Выйти из аккаунта/);
  assert.match(account, /Получить ключ[\s\S]*?Личный кабинет/);
  run('state.data.account = { signedIn: false }');
  const signIn = run('p2AccountTabV2()');
  assert.match(signIn, /Войдите по почте — ключ и бонусные модели подтянутся автоматически\./);
  assert.match(signIn, /data-action="p2-show-login"[\s\S]*?Войти по почте/);
  run('state.data.account = { signedIn: true, user: { email: "me@melon.su" } }');

  const providers = run('p2ProvidersTabV2()');
  assert.match(providers, /Melon API[\s\S]*?Настроить/);
  assert.match(providers, /Свои провайдеры/);
  assert.match(providers, /DeepSeek[\s\S]*?deepseek\.com[\s\S]*?data-action="provider-edit" data-id="p1"/);
  assert.match(providers, /data-action="provider-add"[\s\S]*?Добавить провайдера/);
  run(`ui.providerEditor = { id: 'p1', name: 'DeepSeek', baseURL: 'https://api.deepseek.com/v1', apiKey: 'k', modelsText: 'deepseek-chat', enabled: true }`);
  const providerEditor = run('p2ProvidersTabV2()');
  assert.match(providerEditor, /id="providerName"/);
  assert.match(providerEditor, /id="providerBaseURL"/);
  assert.match(providerEditor, /id="providerModels"/);
  assert.match(providerEditor, /data-model-opt="reasoningEffort" data-model="deepseek-chat"/);
  run('ui.providerEditor = null');

  const plugins = run('p2PluginsTabV2()');
  assert.match(plugins, /Возможности[\s\S]*?Melon API[\s\S]*?базовый/);
  assert.match(plugins, /data-action="plugin-toggle" data-id="workspace"/);
  assert.match(plugins, /Навыки[\s\S]*?data-action="skill-install-folder"/);
  assert.match(plugins, /Бандлы MCP[\s\S]*?data-action="bundle-install-folder"[\s\S]*?id="bundleURL"/);
  assert.match(plugins, /data-action="bundle-remove" data-id="b1"/);

  const mcp = run('p2McpTabV2()');
  assert.match(mcp, /Коннекторы[\s\S]*?Files[\s\S]*?data-action="mcp-add-preset" data-id="files"/);
  assert.match(mcp, /Импорт конфигураций[\s\S]*?data-action="mcp-import-codex"[\s\S]*?data-action="mcp-import-claude"/);
  assert.match(mcp, /data-action="mcp-add"/);
  run(`ui.mcpEditor = { id: 's1', originalId: null, name: 'Server', url: '', command: 'npx', argumentsText: '-y srv', environmentText: '', cwd: '', token: '', enabled: true }`);
  const mcpEditor = run('p2McpTabV2()');
  assert.match(mcpEditor, /id="mcpId"[\s\S]*?id="mcpName"[\s\S]*?id="mcpUrl"[\s\S]*?id="mcpArgs"[\s\S]*?id="mcpEnv"[\s\S]*?id="mcpOauthTokenURL"/);
  assert.match(mcpEditor, /data-action="mcp-save"[\s\S]*?Сохранить/);
});

test('Linux UI parity v2: right tabs, panels, thought process and job output', () => {
  const { run, elements } = loadRenderer();
  run(`
    state.data = {
      config: { accessMode: 'workspaceWrite', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: 'k' },
      threads: [
        { id: 't1', title: 'Чат', projectID: null, updatedAt: new Date().toISOString(), messages: [
          { id: 'a1', role: 'assistant', text: 'Ответ', reasoning: 'Думаю', createdAt: new Date().toISOString(), finishedAt: new Date().toISOString(),
            toolCalls: [{ id: 'c1', name: 'read', arguments: '{"file_path":"x.txt"}', result: 'data', isError: false }] }
        ], presentedFiles: ['/tmp/r.md'], todos: [] }
      ],
      projects: [{ id: 'p1', name: 'Melon Harness V2', path: '/home/user/project' }],
      selectedThreadID: 't1', selectedProjectID: 'p1', account: { signedIn: true },
      subagentRuns: [{ id: 'r1', parentThreadID: 't1', name: 'scout', description: 'Разведка', status: 'running', startedAt: new Date().toISOString(), messages: [] }]
    };
    state.runtime = { smokeTest: true, plugins: [], bundles: [], skills: [{ name: 'skill-a', description: 'd' }], models: [], jobs: [{ id: 'job-1', title: 'dev', command: 'npm run dev', status: 'running', startedAt: new Date().toISOString() }],
      mcpServers: [], lspServers: [], terminalTabs: [], workspacePath: '/home/user/project', defaultWorkspacePath: '/home/user/workspace', runningThreadIDs: [], pausedThreadIDs: [] };
    ui.rightTabs = []; ui.rightTabID = null; ui.rightPanel = null; ui.rightBarVisible = true; ui.mainPane = 'chat';
    ui.files = { path: '', entries: [{ name: 'README.md', path: 'README.md', isDir: false, size: 12 }] };
    ui.changes = { isGit: true, workspace: '/home/user/project', files: [{ file: 'a.js', code: 'M' }], diff: '+line\\n-line' };
    ui.changesLoading = false; ui.terminal = { id: null, output: '' };
    ui.document = { path: 'src/a.js', line: 2, data: { kind: 'text', content: 'one\\ntwo\\nthree' } }; ui.documentLoading = false;
    ui.browserURL = 'https://melon.su'; ui.jobOutputs = { 'job-1': { id: 'job-1', title: 'dev', status: 'completed', command: 'npm run dev', cwd: '/home/user/project', startedAt: new Date().toISOString(), output: 'ready' } };
    ui.p2ThoughtExpanded = {};
  `);
  run('p2EnsureTab("files"); p2EnsureTab("browser"); p2EnsureTab("artifacts"); p2EnsureTab("session"); p2EnsureTab("timeline"); p2EnsureTab("codeReview"); p2EnsureTab("thoughtProcess", "a1", "Размышления"); p2EnsureTab("subagentChat", "r1", "Разведка"); p2EnsureTab("job", "job-1", "job-1 · dev"); p2EnsureTab("sideChat", "t1", "Боковой чат"); p2EnsureTab("project", null, "Настройки проекта"); p2EnsureTab("document", "src/a.js#L2", "Документ");');
  const tabs = run('p2TabList().length');
  assert.equal(tabs, 12);
  run('ui.rightPanel = "files"; ui.rightTabID = p2TabList()[0].id; renderRightPanel(true)');
  const panel = elements.get('rightPanel').innerHTML;
  assert.match(panel, /class="p2-tabbar"/);
  assert.match(panel, /p2-tab-chip selected[\s\S]*?data-action="p2-tab-select"/);
  assert.match(panel, /data-action="p2-tab-close"/);
  assert.match(panel, /data-action="p2-tab-menu"[^>]*title="Новый таб/);
  assert.match(panel, /class="p2-files"[\s\S]*?p2-panel-head-title">Файлы</);
  assert.match(panel, /data-action="p2-files-menu"[\s\S]*?data-action="file-refresh"/);
  assert.match(panel, /class="p2-file-row"/);
  const emptyRight = (() => { run('ui.rightTabs = []; ui.rightTabID = null; ui.rightPanel = null; ui.rightBarVisible = true; renderRightPanel(true)'); return elements.get('rightPanel').innerHTML; })();
  assert.match(emptyRight, /Нет открытых табов[\s\S]*?Нажмите \+, чтобы открыть браузер, терминал, файлы, артефакты или настройки проекта\./);
  run('ui.rightTabs = []; ui.rightTabID = null; ui.rightPanel = "browser"; p2EnsureTab("browser"); renderRightPanel(true)');
  assert.match(elements.get('rightPanel').innerHTML, /p2-address-bar[\s\S]*?id="browserURLInput"[\s\S]*?data-action="browser-reload"[\s\S]*?data-action="browser-go"/);
  run('ui.rightPanel = "terminal"; p2EnsureTab("terminal"); renderRightPanel(true)');
  const terminal = elements.get('rightPanel').innerHTML;
  assert.match(terminal, /id="terminalInput"/);
  assert.match(terminal, /Живой терминал · zsh \(PTY\)/);
  assert.match(terminal, /data-action="p2-run-popover"/);
  assert.match(terminal, /data-action="terminal-new"/);
  run('ui.rightPanel = "changes"; ui.mainPane = "changes"; renderAll()');
  const changes = elements.get('content').innerHTML;
  assert.match(changes, /class="p2-changes-pane"[\s\S]*?p2-changes-title">Изменения/);
  assert.match(changes, /1 файл · рабочее дерево/);
  assert.match(changes, /p2-change-chip[^>]*data-action="change-open-file" data-path="a\.js"/);
  assert.match(changes, /p2-diff-line/);
  run('ui.mainPane = "chat"');
  run('p2EnsureTab("artifacts"); renderRightPanel(true)');
  assert.match(elements.get('rightPanel').innerHTML, /Артефакты[\s\S]*?Файлы-результаты агента \(present\)[\s\S]*?p2-artifact-row/);
  run('p2EnsureTab("project"); renderRightPanel(true)');
  const project = elements.get('rightPanel').innerHTML;
  assert.match(project, /p2-proj-header[\s\S]*?Закрыть настройки проекта[\s\S]*?Настройки проекта/);
  assert.match(project, /p2-proj-tile[\s\S]*?Melon Harness V2/);
  assert.match(project, /Melon API[\s\S]*?Модель по умолчанию[\s\S]*?Навыки[\s\S]*?1 в проекте[\s\S]*?Плагины[\s\S]*?Артефакты/);
  assert.match(project, /Открыть папку в Finder[\s\S]*?Убрать проект из списка/);
  run('p2EnsureTab("session"); renderRightPanel(true)');
  const session = elements.get('rightPanel').innerHTML;
  for (const sec of ['Сессия', 'Субагенты', 'Фоновые задачи', 'Боковые чаты', 'Действия']) assert.ok(session.includes(`p2-ss-title">${sec}<`), `session section ${sec}`);
  assert.match(session, /Панель сессии/);
  run('p2EnsureTab("timeline"); renderRightPanel(true)');
  assert.match(elements.get('rightPanel').innerHTML, /Timeline[\s\S]*?p2-timeline-row/);
  run('p2EnsureTab("codeReview"); renderRightPanel(true)');
  const review = elements.get('rightPanel').innerHTML;
  for (const sec of ['Изменения', 'Diff', 'Заметки ревью']) assert.ok(review.includes(`p2-ss-title">${sec}<`), `review section ${sec}`);
  assert.match(review, /id="codeReviewNotes"/);
  run('p2EnsureTab("document", "src/a.js#L2", "Документ"); renderRightPanel(true)');
  const doc = elements.get('rightPanel').innerHTML;
  assert.match(doc, /p2-doc-line highlight" data-line="2"[\s\S]*?p2-doc-num[^>]*>2<[\s\S]*?two/);
  assert.match(doc, /data-action="p2-doc-editor"[\s\S]*?data-action="doc-reveal"[\s\S]*?data-action="doc-open-external"/);
  assert.match(doc, /строка 2/);
  run('p2EnsureTab("thoughtProcess", "a1", "Размышления"); renderRightPanel(true)');
  const thought = elements.get('rightPanel').innerHTML;
  assert.match(thought, /p2-thought-title">Размышления</);
  assert.match(thought, /p2-thought-row[\s\S]*?Думаю[\s\S]*?p2-thought-row[\s\S]*?Чтение · x\.txt[\s\S]*?p2-thought-row[\s\S]*?Финальный ответ/);
  run('ui.p2ThoughtExpanded = { final: true }; renderRightPanel(true)');
  assert.match(elements.get('rightPanel').innerHTML, /p2-thought-box answer[\s\S]*?Финальный ответ[\s\S]*?data-action="p2-copy"/);
  run('ui.p2ThoughtExpanded = { t0: true }; renderRightPanel(true)');
  assert.match(elements.get('rightPanel').innerHTML, /АРГУМЕНТЫ[\s\S]*?file_path[\s\S]*?РЕЗУЛЬТАТ[\s\S]*?data-action="p2-copy"/);
  run('p2EnsureTab("subagentChat", "r1", "Разведка"); renderRightPanel(true)');
  const sub = elements.get('rightPanel').innerHTML;
  assert.match(sub, /Субагент ·[\s\S]*?выполняется[\s\S]*?id="subagentInput"[\s\S]*?data-action="subagent-send" data-id="r1"/);
  assert.match(sub, /data-action="subagent-interrupt" data-id="r1"/);
  run('p2EnsureTab("job", "job-1", "job-1 · dev"); renderRightPanel(true)');
  const job = elements.get('rightPanel').innerHTML;
  assert.match(job, /p2-job-cmdstrip[\s\S]*?npm run dev[\s\S]*?p2-job-panel-output">ready</);
  run('p2EnsureTab("sideChat", "t1", "Боковой чат"); renderRightPanel(true)');
  const side = elements.get('rightPanel').innerHTML;
  assert.match(side, /p2-side-scroll[\s\S]*?id="sideChatInput"[\s\S]*?data-action="p2-side-send" data-id="t1"/);
});

test('Linux UI parity v2: index shell wiring and smoke hooks', () => {
  const order = ['changesPillHost', 'todoStrip', 'presentedRow', 'queueCard', 'planApprovalBar', 'goalBar', 'questionCard', 'pausedBar', 'connectBanner', 'id="composer"'];
  let prev = -1;
  for (const id of order) {
    const at = html.indexOf(id);
    assert.ok(at > prev, `${id} appears in macOS order above the composer`);
    prev = at;
  }
  assert.match(html, /id="topbar" class="topbar"><\/header>\s*<nav id="rail"/);
  assert.match(html, /id="p2PopoverHost"/);
  assert.match(main, /p2-rail-primary/);
  assert.match(main, /p2-profile/);
  assert.match(main, /p2-hero/);
  assert.match(main, /p2-limits-popover/);
  assert.match(main, /p2-live|Живой терминал/);
  assert.match(main, /p2-thread-row\.selected/);
  assert.match(preload, /'chat:pause', 'chat:resume'/);
  assert.match(preload, /'jobs:snapshot', 'jobs:kill', 'jobs:clear-finished'/);
  assert.match(main, /handle\('chat:pause'/);
  assert.match(main, /handle\('jobs:snapshot'/);
  assert.match(parity, /state\.runtime\.pausedThreadIDs/);
});

test('Linux UI parity v3: popovers anchor to their trigger with a macOS pointing caret', () => {
  const { run } = loadRenderer();
  run(`
    state.data = {
      config: { accessMode: 'workspaceWrite', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: 'k', reasoningEffort: '' },
      threads: [], projects: [], account: { signedIn: false }, selectedThreadID: null
    };
    state.runtime = { smokeTest: false, plugins: [], bundles: [], skills: [], models: [], jobs: [], mcpServers: [], lspServers: [], terminalTabs: [], accountAuth: null, remote: {}, update: {} };
    ui.modelPickerProvider = null; ui.modelPickerOpen = false; ui.limitsOpen = false; ui.limitsPage = 'limits';
    ui.projectSwitcherOpen = false; ui.subagentsOpen = false; ui.jobsOpen = false; ui.tabMenuOpen = false;
    ui.p2Anchors = {};
  `);

  run('ui.modelPickerOpen = true; ui.p2Anchors.modelPicker = { left: 900, top: 744, right: 1030, bottom: 772, width: 130, height: 28 }');
  const picker = run('renderModelPickerHTML()');
  assert.match(picker, /class="p2-anchor-wrap" style="left:785px;bottom:68px;width:360px;"/);
  assert.match(picker, /p2-caret p2-caret-bottom" style="left:174px"/);
  assert.match(picker, /<div class="overlay-backdrop p2-picker-backdrop" data-overlay="model-picker"><\/div>/);
  assert.match(picker, /class="model-picker p2-picker" data-modal="model-picker"/);
  run('delete ui.p2Anchors.modelPicker');
  const pickerFallback = run('renderModelPickerHTML()');
  assert.doesNotMatch(pickerFallback, /p2-anchor-wrap|p2-caret/, 'picker without a trigger falls back to the centered macOS sheet');
  assert.match(pickerFallback, /class="overlay-backdrop p2-picker-backdrop" data-overlay="model-picker"><div class="model-picker p2-picker"/);

  run('ui.limitsOpen = true; ui.p2Anchors.limits = { left: 1100, top: 744, right: 1130, bottom: 774, width: 30, height: 30 }');
  const limits = run('renderLimitsHTML()');
  assert.match(limits, /class="limits-card p2-limits-popover" data-modal="limits" role="dialog" aria-label="Лимиты и контекст" style="left:912px;bottom:68px;width:360px;"/);
  assert.match(limits, /p2-caret p2-caret-bottom" style="left:197px"/);
  assert.match(limits, /<div class="overlay-backdrop p2-pop-backdrop" data-overlay="limits"><\/div>/);
  run('ui.limitsPage = "context"');
  const context = run('renderLimitsHTML()');
  assert.match(context, /p2-caret p2-caret-bottom/, 'limits context page keeps the same anchor and caret');

  run('ui.projectSwitcherOpen = true; ui.p2Anchors.projectSwitcher = { left: 100, top: 10, right: 300, bottom: 34, width: 200, height: 24 }');
  const switcher = run('p2ProjectSwitcherHTML()');
  assert.match(switcher, /class="p2-anchor-wrap" style="left:57px;top:46px;width:286px;"/);
  assert.match(switcher, /p2-caret p2-caret-top" style="left:137px"/);
  assert.match(switcher, /class="p2-popover p2-project-switcher"/);

  run('ui.jobsOpen = true; ui.p2Anchors.jobs = { left: 700, top: 10, right: 780, bottom: 34, width: 80, height: 24 }');
  const jobs = run('p2JobsPopoverHTML()');
  assert.match(jobs, /class="p2-anchor-wrap" style="left:450px;top:46px;width:580px;"/);
  assert.match(jobs, /p2-caret p2-caret-top" style="left:284px"/);

  const styleChecks = [
    ['.p2-anchor-wrap {', 'position: fixed'],
    ['.p2-caret {', 'width: 12px'],
    ['.p2-caret-top { top: -6px; }', ''],
    ['.p2-caret-bottom { bottom: -6px; }', ''],
    ['.p2-anchor-wrap .p2-popover {', 'width: 100%'],
    ['.p2-anchor-wrap .p2-picker {', 'width: 100%']
  ];
  for (const [needle, extra] of styleChecks) {
    assert.ok(styles.includes(needle), `stylesheet has ${needle}`);
    if (extra) assert.ok(styles.includes(extra), `stylesheet has ${extra}`);
  }
});

test('Linux UI parity v3: icons are the macOS SF Symbols exported as masks', () => {
  const { run, elements } = loadRenderer();
  const sfMap = JSON.parse(run('JSON.stringify(SF_ICON_MAP)'));
  assert.ok(Object.keys(sfMap).length >= 120, 'icon map covers all renderer icon keys');
  const expected = {
    limits: 'cylinder.split.1x2', newChat: 'square.and.pencil', eye: 'eye', lockOpen: 'lock.open',
    folderFill: 'folder.fill', terminal: 'terminal.fill', changes: 'plus.forwardslash.minus',
    chat: 'bubble.left.and.bubble.right.fill', people: 'person.2', stack: 'square.stack.3d.up',
    list: 'list.bullet', gearFill: 'gearshape.2.fill', sessionFill: 'rectangle.3.group.fill',
    chartFill: 'chart.bar.doc.horizontal.fill', sealFill: 'checkmark.seal.fill',
    sideChatFill: 'bubble.left.and.bubble.right.fill', account: 'person.crop.circle',
    providers: 'server.rack', plugins: 'puzzlepiece.extension', network: 'network',
    settingsFill: 'gearshape.fill', settings: 'gearshape', question: 'questionmark.bubble.fill',
    alert: 'exclamationmark.triangle.fill', photoOnRectangle: 'photo.on.rectangle',
    chatMode: 'bubble.left.and.bubble.right', sideChatSplit: 'rectangle.split.2x1',
    bolt: 'bolt.horizontal.circle', docTextFill: 'doc.text.fill', infoFill: 'info.circle.fill',
    peopleFill: 'person.2.fill', rightEmpty: 'square.on.square', send: 'arrow.up',
    stop: 'stop.fill', pause: 'pause.fill', play: 'play.fill', check: 'checkmark', x: 'xmark'
  };
  for (const [key, symbol] of Object.entries(expected)) assert.equal(sfMap[key], symbol, `icon ${key} matches macOS ${symbol}`);

  const sfDir = path.join(__dirname, '..', 'assets', 'sf');
  const symbols = [...new Set(Object.values(sfMap))];
  assert.ok(fs.existsSync(sfDir), 'assets/sf exists');
  for (const symbol of symbols) {
    const file = path.join(sfDir, `${symbol}.png`);
    assert.ok(fs.existsSync(file), `SF mask ${symbol}.png exists`);
    const bytes = fs.readFileSync(file);
    assert.ok(bytes.length > 200, `SF mask ${symbol}.png is not empty`);
    assert.equal(bytes.subarray(0, 8).toString('hex'), '89504e470d0a1a0a', `${symbol}.png is a PNG`);
  }
  const extra = fs.readdirSync(sfDir).filter((f) => f.endsWith('.png') && !symbols.includes(f.replace(/\.png$/, '')));
  assert.deepEqual(extra, [], 'no unused/stale SF masks');

  const ratios = JSON.parse(run('JSON.stringify(SF_ICON_RATIO)'));
  for (const symbol of symbols) {
    assert.ok(Array.isArray(ratios[symbol]) && ratios[symbol].length === 2, `ratio ${symbol} exists`);
    assert.ok(ratios[symbol][0] > 0.15 && ratios[symbol][0] < 2 && ratios[symbol][1] > 0.15 && ratios[symbol][1] < 2, `ratio ${symbol} plausible`);
    const bytes = fs.readFileSync(path.join(sfDir, `${symbol}.png`));
    const pngW = bytes.readUInt32BE(16);
    const pngH = bytes.readUInt32BE(20);
    const aspect = pngW / pngH;
    const expectedAspect = ratios[symbol][0] / ratios[symbol][1];
    assert.ok(Math.abs(aspect - expectedAspect) / expectedAspect < 0.03, `${symbol}.png is cropped to its natural aspect (${aspect.toFixed(3)} vs ${expectedAspect.toFixed(3)})`);
  }
  const markup = run('icon("limits", 12)');
  const limitsRatio = ratios[sfMap.limits];
  const expW = Math.round(12 * limitsRatio[0] * 100) / 100;
  const expH = Math.round(12 * limitsRatio[1] * 100) / 100;
  assert.match(markup, /class="sf-icon"/);
  assert.ok(markup.includes(`width:${expW}px;height:${expH}px;--sf:url('../../assets/sf/cylinder.split.1x2.png')`), 'icon box follows natural macОS ink size');
  assert.doesNotMatch(markup, /<svg/, 'icons render from SF masks rather than hand-drawn SVG paths');
  assert.match(run('icon("__unknown__", 10)'), /assets\/sf\/sparkles\.png/);
  const sidebarIcon = run('icon("sidebarLeft", 13)');
  assert.ok(Number(sidebarIcon.match(/width:([0-9.]+)px/)[1]) > 15, '13pt sidebar symbol is as wide as macOS ink (~16px), not squeezed into a 13px square');
  assert.ok(Number(sidebarIcon.match(/height:([0-9.]+)px/)[1]) > 10.5, '13pt sidebar symbol is as tall as macOS ink');

  run(`
    state.data = { config: {}, threads: [], projects: [], account: {} };
    state.runtime = { runningThreadIDs: [], pausedThreadIDs: [], jobs: [], plugins: [] };
    ui.mainPane = 'chat'; ui.rightPanel = null;
    renderRail();
  `);
  const rail = elements.get('rail').innerHTML;
  assert.ok(rail.includes("assets/sf/square.and.pencil.png"), 'rail new chat uses macOS square.and.pencil');
  assert.ok(rail.includes("assets/sf/folder.fill.png"), 'rail files pane uses macOS folder.fill');
  assert.ok(rail.includes("assets/sf/terminal.fill.png"), 'rail terminal pane uses macOS terminal.fill');
  assert.ok(rail.includes("assets/sf/bubble.left.and.bubble.right.fill.png"), 'rail chat pane uses macOS bubble.left.and.bubble.right.fill');
  assert.ok(rail.includes("assets/sf/gearshape.png"), 'rail settings uses macOS gearshape');

  assert.match(styles, /\.sf-icon \{[\s\S]*?background-color: currentColor;[\s\S]*?-webkit-mask: var\(--sf\) center \/ contain no-repeat;[\s\S]*?mask: var\(--sf\) center \/ contain no-repeat;/);
});

test('Linux UI parity v4: topbar right buttons work and stay neutral glass when active', async () => {
  const { run, elements } = loadRenderer();
  run(`
    state.data = {
      config: { accessMode: 'workspaceWrite', providers: [], baseURL: 'https://api.melon.su/v1', selectedModel: 'm', apiKey: 'k' },
      threads: [{ id: 't1', title: 'Чат', projectID: 'p1', messages: [], updatedAt: new Date().toISOString() }],
      projects: [{ id: 'p1', name: 'Melon Harness V2', path: '/home/user/project' }],
      selectedThreadID: 't1', selectedProjectID: 'p1', account: { signedIn: true }, subagentRuns: []
    };
    state.runtime = { smokeTest: true, plugins: [], bundles: [], skills: [], models: [], jobs: [], mcpServers: [], lspServers: [], terminalTabs: [] };
    ui.rightTabs = []; ui.rightTabID = null; ui.rightPanel = null; ui.rightBarVisible = false; ui.mainPane = 'chat';
    ui.p2Anchors = {};
  `);
  await run('window.parityAction("open-project-details", { dataset: {}, closest: () => null }, {})');
  assert.equal(run('ui.rightBarVisible'), true);
  assert.equal(run('ui.rightPanel'), 'project');
  assert.equal(run('ui.rightTabs.some((t) => t.kind === "project")'), true);
  run('renderTopbarParity()');
  let top = elements.get('topbar').innerHTML;
  assert.match(top, /<button class="p2-round nav active"[^>]*data-action="open-project-details"/);
  assert.match(top, /<button class="p2-round nav active"[^>]*data-action="toggle-right-panel"/);
  assert.match(top, /<button class="p2-round nav"[^>]*data-action="open-session"/);

  await run('window.parityAction("open-session", { dataset: {}, closest: () => null }, {})');
  assert.equal(run('ui.rightBarVisible'), true);
  assert.equal(run('ui.rightPanel'), 'session');
  assert.equal(run('ui.rightTabs.some((t) => t.kind === "session")'), true);
  run('renderTopbarParity()');
  top = elements.get('topbar').innerHTML;
  assert.match(top, /<button class="p2-round nav active"[^>]*data-action="open-session"/);
  assert.match(top, /<button class="p2-round nav"[^>]*data-action="open-project-details"/);

  await run('handleAction("toggle-right-panel", { dataset: {} }, {})');
  assert.equal(run('ui.rightBarVisible'), false);
  run('renderTopbarParity()');
  top = elements.get('topbar').innerHTML;
  assert.match(top, /<button class="p2-round nav"[^>]*data-action="open-session"/);
  assert.match(top, /<button class="p2-round nav"[^>]*data-action="toggle-right-panel"/);

  await run('handleAction("toggle-right-panel", { dataset: {} }, {})');
  assert.equal(run('ui.rightBarVisible'), true);
  assert.equal(run('ui.rightPanel'), 'session');
  assert.ok(styles.includes('.p2-round.nav.active { color: var(--accent); background: rgba(255, 255, 255, 0.055); border-color: var(--border-strong); }'), 'active topbar button keeps neutral glass, only icon turns accent');
});
