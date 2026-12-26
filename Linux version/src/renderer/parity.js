'use strict';

/* Parity layer for Melon Harness Linux: queue, context popover, document
   links, code review/session/timeline/subagent panels, remote connection,
   bundles/skills installation, voice input and keyboard menu commands. */

Object.assign(ui, {
  limitsOpen: false,
  queueExpanded: false,
  document: null,
  documentLoading: false,
  subagentID: null,
  loginDismissed: false,
  voiceListening: false,
  recognition: null,
  remotePairName: '',
  bundleURL: '',
  terminalOutputs: {}
});

function requireState() {
  return state.data || null;
}

function activeThreadOrNull() {
  return typeof currentThread === 'function' ? currentThread() : null;
}

function isRunningThread(id) {
  return isAgentRunning(id);
}

function lastAssistantText(thread) {
  if (!thread) return '';
  const msgs = thread.messages || [];
  for (let i = msgs.length - 1; i >= 0; i--) {
    if (msgs[i].role === 'assistant' && msgs[i].text) return msgs[i].text;
  }
  return '';
}

function speakText(text) {
  if (!('speechSynthesis' in window)) { showToast('Синтез речи недоступен в системе', 'info'); return; }
  if (window.speechSynthesis.speaking) { window.speechSynthesis.cancel(); return; }
  const clean = String(text || '').replace(/```[\s\S]*?```/g, ' ').replace(/[#*`_>]/g, '').trim();
  if (!clean) return;
  const utterance = new SpeechSynthesisUtterance(clean);
  utterance.lang = 'ru-RU';
  window.speechSynthesis.speak(utterance);
}

function joinWorkspacePath(relative) {
  const base = (state.runtime && state.runtime.workspacePath) || '';
  if (!relative || relative.startsWith('/')) return relative || base;
  return base.replace(/\/+$/, '') + '/' + relative.replace(/^\.?\//, '');
}

function splitDocTarget(raw) {
  let target = String(raw || '').trim();
  let line = null;
  const hash = target.match(/^(.*?)#L(\d+)$/i);
  const colon = target.match(/^(.*?):(\d+)$/);
  if (hash) { target = hash[1]; line = Number(hash[2]); }
  else if (colon && !/^[a-z][a-z0-9+.-]*:\/\//i.test(target)) { target = colon[1]; line = Number(colon[2]); }
  return { path: target, line };
}

async function openDocument(rawPath, lineNumber = null) {
  const parsed = splitDocTarget(rawPath);
  const path = parsed.path;
  const line = lineNumber || parsed.line || null;
  if (!path) return;
  if (/^https?:\/\//i.test(path)) {
    call('shell:open-external', path).catch((error) => showToast(error.message, 'error'));
    return;
  }
  ui.documentLoading = true;
  ui.document = { path, line, data: null, error: '' };
  ui.rightPanel = 'document';
  renderAll();
  renderRightPanel(true);
  try {
    const data = await call('file:read', path);
    ui.document = { path, line, data, error: '' };
  } catch (error) {
    ui.document = { path, line, data: null, error: error.message };
  }
  ui.documentLoading = false;
  if (ui.rightPanel === 'document') { renderAll(); renderRightPanel(true); }
}

function renderDocumentPanel() {
  const doc = ui.document;
  const header = panelHeaderHTML('Документ', 'file');
  if (!doc) return header + '<div class="panel-body"><div class="panel-empty">Файл не выбран.</div></div>';
  const docName = String(doc.path || '').split('/').pop();
  const toolbar = `<div class="panel-toolbar" style="border-bottom:none;padding:14px 16px 10px">
    <span class="panel-icon-tile">${icon('file', 11.5)}</span>
    <div class="row-main" style="min-width:0"><div class="topbar-title" style="font-size:12.5px;font-weight:500">${esc(docName)}${doc.line ? ' · строка ' + esc(doc.line) : ''}</div><div class="file-path" style="font-size:10px;font-weight:400">${esc(doc.path)}</div></div>
    <button class="panel-tab round" data-action="doc-open-external" title="Открыть в редакторе по умолчанию" aria-label="Открыть в редакторе по умолчанию">${icon('external', 11)}</button>
    <button class="panel-tab round" data-action="doc-reveal" title="Показать в папке" aria-label="Показать в папке">${icon('folder', 11)}</button>
    <button class="panel-tab round" data-action="doc-copy-path" title="Копировать путь" aria-label="Копировать путь">${icon('copy', 11)}</button>
  </div><div class="panel-divider"></div>`;
  if (ui.documentLoading) return header + toolbar + `<div class="panel-body"><div class="panel-empty">${pulsingDotsHTML(30)}<span>Открываю…</span></div></div>`;
  if (doc.error) return header + toolbar + `<div class="panel-body"><div class="inline-error" style="padding:12px 16px">${esc(doc.error)}</div></div>`;
  const data = doc.data || {};
  let body = '';
  if (data.kind === 'image') {
    body = `<div class="panel-body" style="align-items:center;justify-content:center;overflow:auto"><img class="file-image" src="${escAttr(data.dataUrl)}" alt=""></div>`;
  } else if (data.kind === 'text') {
    const lines = String(data.content || '').split('\n');
    const html = lines.map((text, index) => `<span class="doc-line ${doc.line === index + 1 ? 'highlight' : ''}" data-line="${index + 1}">${String(index + 1).padStart(4, ' ')}  ${esc(text)}</span>`).join('\n');
    body = `<div class="panel-body"><div class="doc-view" id="docView">${html}</div></div>`;
  } else {
    body = `<div class="panel-body"><div class="panel-empty"><span class="panel-icon-tile" style="width:54px;height:54px">${icon('file', 20)}</span><strong>Предпросмотр недоступен</strong><span>Бинарный файл · ${esc(formatBytes(data.size || 0))}. Откройте во внешнем приложении.</span></div></div>`;
  }
  return header + toolbar + body;
}

function renderReviewPanel() {
  const changes = ui.changes;
  const header = panelHeaderHTML('Code Review', 'changes');
  if (!changes) return header + `<div class="panel-body"><div class="panel-empty">Нажмите обновить, чтобы загрузить изменения.</div></div>`;
  if (!changes.isGit) return header + `<div class="panel-body"><div class="panel-empty">В рабочей папке нет git-репозитория.</div></div>`;
  if (changes.error) return header + `<div class="panel-body"><div class="inline-error" style="padding:10px">${esc(changes.error)}</div></div>`;
  const files = (changes.files || []).map((f) => `<div class="change-file" data-action="change-open-file" data-path="${escAttr(f.file)}"><span class="code">${esc((f.code || '').trim() || '·')}</span><span>${esc(f.file)}</span></div>`).join('');
  const noteKey = 'melon-review-notes:' + (changes.workspace || '');
  let notes = '';
  try { notes = localStorage.getItem(noteKey) || ''; } catch {}
  const pr = changes.prURL ? `<a class="pill small-pill" href="${escAttr(changes.prURL)}" data-external="${escAttr(changes.prURL)}">${icon('external', 11)} Pull requests</a>` : '';
  return header + `<div class="panel-body"><div class="changes-body">
    <div class="settings-row"><div class="left"><div class="title">${esc(changes.branch || 'Git')}</div><div class="subtitle">${esc(changes.workspace)}</div></div><span class="badge">${(changes.files || []).length} файлов</span></div>
    <div class="field-row">${pr}<button class="pill small-pill" data-action="changes-refresh">${icon('refresh', 11)} Обновить</button><button class="pill small-pill" data-action="copy-diff">${icon('copy', 11)} Diff</button></div>
    ${files || '<div class="settings-note">Рабочее дерево чистое.</div>'}
    <div class="settings-field-label" style="margin-top:10px">Заметки ревью</div>
    <textarea class="field mono" id="codeReviewNotes" rows="6" placeholder="Заметки по изменениям…">${esc(notes)}</textarea>
  </div></div>`;
}

function renderSessionPanel() {
  const data = requireState();
  const thread = activeThreadOrNull();
  const runtime = state.runtime || {};
  const header = panelHeaderHTML('Сессия', 'people');
  if (!data) return header + '<div class="panel-body"></div>';
  const subagents = (data.subagentRuns || []).filter((r) => !thread || r.parentThreadID === thread.id);
  const jobs = runtime.jobs || [];
  const side = (data.threads || []).filter((t) => thread && t.sideParentID === thread.id && !t.archived);
  const info = runtime.contextInfo || {};
  const subRows = subagents.map((r) => `<div class="settings-row"><div class="left"><div class="title">${esc(r.name || r.description || 'Субагент')}</div><div class="subtitle">${esc(r.status)}${r.errorNotice ? ' · ' + esc(r.errorNotice) : ''}</div></div><button class="pill small-pill" data-action="session-open-subagent" data-id="${escAttr(r.id)}">Открыть</button></div>`).join('');
  const jobRows = jobs.map((j) => `<div class="settings-row"><div class="left"><div class="title">${esc(j.id)} · ${esc(j.title || '')}</div><div class="subtitle">${esc(j.status)}${j.exitCode != null ? ' · exit ' + esc(j.exitCode) : ''}</div></div></div>`).join('');
  const sideRows = side.map((t) => `<div class="settings-row"><div class="left"><div class="title">${esc(t.title)}</div><div class="subtitle">Боковой чат</div></div><button class="pill small-pill" data-action="thread-select" data-id="${escAttr(t.id)}">Открыть</button></div>`).join('');
  return header + `<div class="panel-body"><div class="changes-body">
    <div class="settings-section-head"><span class="settings-section-title">${esc(thread ? thread.title : 'Нет активного чата')}</span></div>
    <div class="settings-note">${thread ? `Сообщений: ${(thread.messages || []).length} · очередь: ${(thread.queue || []).length} · субагентов: ${subagents.length}` : ''}</div>
    <div class="limits-bar"><span style="width:${Number(info.percent) || 0}%"></span></div>
    <div class="settings-note">Контекст: ${Number(info.percent) || 0}% · ${Number(info.estimatedTokens) || 0} / ${Number(info.contextWindow) || 0} токенов</div>
    <div class="field-row" style="flex-wrap:wrap;margin-top:8px">
      <button class="pill small-pill" data-action="session-side-chat">${icon('plus', 11)} Боковой чат</button>
      <button class="pill small-pill" data-action="session-compact">${icon('check', 11)} Компакт</button>
      <button class="pill small-pill" data-action="session-export">${icon('import', 11)} Экспорт</button>
      <button class="pill small-pill warn" data-action="session-clear">${icon('trash', 11)} Очистить</button>
    </div>
    <div class="settings-section-head" style="margin-top:10px"><span class="settings-section-title">Субагенты</span><span class="badge">${subagents.length}</span></div>
    ${subRows || '<div class="settings-note">Субагентов пока нет.</div>'}
    <div class="settings-section-head" style="margin-top:10px"><span class="settings-section-title">Фоновые задачи</span><span class="badge">${jobs.length}</span></div>
    ${jobRows || '<div class="settings-note">Фоновых задач нет.</div>'}
    <div class="settings-section-head" style="margin-top:10px"><span class="settings-section-title">Боковые чаты</span><span class="badge">${side.length}</span></div>
    ${sideRows || '<div class="settings-note">Боковых чатов нет.</div>'}
  </div></div>`;
}

function renderProjectPanelParity() {
  const project = selectedProject();
  const data = requireState();
  const threads = (data.threads || []).filter((t) => !project || t.projectID === project.id);
  const header = panelHeaderHTML(project ? 'Настройки проекта' : 'Рабочая область', 'info');
  const path = project ? project.path : ((state.runtime && state.runtime.defaultWorkspacePath) || '~/Melon Harness');
  const name = project ? project.name : 'Рабочая область';
  return header + `<div class="panel-body">
    <div class="panel-toolbar" style="border-bottom:none;padding-top:14px">
      <span class="project-tile" style="width:34px;height:34px;border-radius:10px">${icon('folder', 15)}</span>
      <div class="row-main"><div class="topbar-title">${esc(name)}</div><div class="file-path">${esc(path)}</div></div>
    </div>
    <div class="changes-body" style="padding-top:0">
      <div class="settings-section">
        <div class="settings-section-head"><span class="settings-section-title">Проект</span></div>
        <div class="settings-panel">
          <div class="settings-row"><div class="left"><div class="title">Чатов проекта</div><div class="subtitle">Активные диалоги</div></div><span class="badge">${threads.length}</span></div>
          <div class="settings-divider"></div>
          <div class="settings-row"><div class="left"><div class="title">Рабочая папка</div><div class="subtitle mono">${esc(path)}</div></div><button class="pill small-pill" data-action="open-project" title="Открыть проект">${icon('folderPlus', 11)} Открыть</button></div>
        </div>
      </div>
    </div>
  </div>`;
}

function renderTimelinePanel() {
  const data = requireState();
  const header = panelHeaderHTML('Timeline', 'history');
  if (!data) return header + '<div class="panel-body"></div>';
  const events = [];
  const thread = activeThreadOrNull();
  for (const t of data.threads || []) {
    if (thread && t.sideParentID && t.id !== thread.id && t.sideParentID !== thread.id) continue;
    for (const m of t.messages || []) {
      if (m.role === 'user') events.push({ at: m.createdAt, text: `Вы: ${(m.text || '').slice(0, 120)}`, thread: t.title });
      else if (m.role === 'assistant' && m.text) events.push({ at: m.finishedAt || m.createdAt, text: `Агент: ${m.text.slice(0, 120)}`, thread: t.title });
    }
  }
  for (const r of data.subagentRuns || []) events.push({ at: r.finishedAt || r.startedAt, text: `Субагент «${r.name || r.description}» · ${r.status}` });
  for (const task of (state.runtime && state.runtime.teamTasks) || []) events.push({ at: task.updatedAt || task.createdAt, text: `Team task «${task.title}» · ${task.status}` });
  for (const sch of (state.runtime && state.runtime.schedules) || []) events.push({ at: sch.nextRunAt || sch.createdAt, text: `Расписание «${sch.title}» · каждые ${sch.everyMinutes} мин` });
  events.sort((a, b) => String(b.at || '').localeCompare(String(a.at || '')));
  const rows = events.slice(0, 200).map((e) => `<div class="timeline-row"><span class="timeline-time">${esc(formatTime(e.at))}</span><span>${esc(e.text)}</span></div>`).join('');
  return header + `<div class="panel-body"><div class="changes-body">${rows || '<div class="panel-empty">Событий пока нет.</div>'}</div></div>`;
}

function renderSubagentPanel() {
  const data = requireState();
  const header = panelHeaderHTML('Субагент', 'people');
  const run = data && (data.subagentRuns || []).find((r) => r.id === ui.subagentID);
  if (!run) return header + '<div class="panel-body"><div class="panel-empty">Субагент не выбран.</div></div>';
  const rows = (run.messages || []).filter((m) => m.role === 'user' || m.role === 'assistant').map((m) => {
    if (m.role === 'user') return `<div class="subagent-turn"><div class="settings-field-label">Пользователь</div><div style="white-space:pre-wrap">${esc(m.text || '')}</div></div>`;
    const tools = (m.toolCalls || []).map((c) => `<div class="settings-note">${icon('terminal', 11)} ${esc(c.name)} ${c.isError ? '· ошибка' : (c.result ? '· готово' : '· выполняется')}</div>`).join('');
    return `<div class="subagent-turn"><div class="settings-field-label">Субагент${m.isError ? ' · ошибка' : ''}</div><div class="markdown">${renderMarkdown(m.text || '')}</div>${tools}</div>`;
  }).join('');
  const running = run.status === 'running';
  return header + `<div class="panel-body"><div class="changes-body">
    <div class="settings-row"><div class="left"><div class="title">${esc(run.name || run.description || 'Субагент')}</div><div class="subtitle">${esc(run.status)} · ${esc(run.modelID || '')}</div></div>${running ? '<span class="badge ok">работает</span>' : `<span class="badge">${esc(run.status)}</span>`}</div>
    ${run.errorNotice ? `<div class="inline-error">${esc(run.errorNotice)}</div>` : ''}
    <div style="max-height:40vh;overflow:auto">${rows || '<div class="settings-note">Сообщений пока нет.</div>'}</div>
  </div></div>
  <div class="terminal-bar" style="padding:8px 10px">
    <input id="subagentInput" placeholder="Сообщение субагенту…" autocomplete="off">
    <button class="pill small-pill accent" data-action="subagent-send" data-id="${escAttr(run.id)}">${icon('send', 11)}</button>
    ${running ? `<button class="pill small-pill warn" data-action="subagent-interrupt" data-id="${escAttr(run.id)}">${icon('stop', 11)}</button>` : ''}
  </div>`;
}

function renderTerminalPanelParity() {
  const t = ui.terminal;
  const runtime = state.runtime || {};
  const terminals = runtime.terminals || [];
  const running = terminals.some((item) => item.id === t.id && item.running);
  const tabs = terminals.map((item) => `<button class="panel-tab ${item.id === t.id ? 'active' : ''}" data-action="terminal-switch" data-id="${escAttr(item.id)}" title="${escAttr(item.title || 'Терминал')}">${icon('terminal', 12)} ${esc((item.title || 'Терминал').slice(0, 12))}</button>`).join('');
  const run = runtime.run || { running: false, command: '', output: '', suggestion: '', detectedURL: null, workspace: '', projectName: '' };
  const runRunning = !!run.running;
  const runValue = run.savedCommand || (runRunning ? run.command : (run.command || '')) || '';
  const runPlaceholder = run.suggestion || 'npm run dev';
  const runOutput = run.output || (runRunning ? 'Запускаю процесс…' : 'Здесь появится вывод. Нажмите Run, чтобы запустить команду в рабочей папке.');
  return panelHeaderHTML('Терминал', 'terminal') + `
    <div class="run-panel">
      <div class="panel-toolbar">
        <span class="crumb">Запуск${run.projectName ? ' · ' + esc(run.projectName) : ''}</span>
        <span class="badge ${runRunning ? 'ok' : ''}">${runRunning ? 'выполняется' : 'остановлен'}</span>
      </div>
      <div class="terminal-bar run-bar">
        <input id="runCommandInput" value="${escAttr(runValue)}" placeholder="${escAttr(runPlaceholder)}" autocomplete="off" spellcheck="false">
        ${runRunning
          ? `<button class="pill small-pill warn" data-action="run-stop">${icon('stop', 11)} Стоп</button>`
          : `<button class="pill small-pill accent" data-action="run-start">${icon('play', 11)} Run</button>`}
      </div>
      <pre id="runOutput" class="terminal-output run-output">${esc(runOutput)}</pre>
      ${run.detectedURL ? `<div class="panel-toolbar"><span class="crumb">Адрес: ${esc(run.detectedURL)}</span><button class="pill small-pill" data-action="run-open-url" data-url="${escAttr(run.detectedURL)}">${icon('globe', 11)} Открыть</button></div>` : ''}
    </div>
    <div class="panel-toolbar">
      <span class="crumb">${esc(t.id ? 'Терминал ' + t.id.slice(0, 8) : 'Терминал не открыт')}</span>
      <span class="badge ${running ? 'ok' : ''}">${running ? 'работает' : 'остановлен'}</span>
      <button class="panel-tab" data-action="terminal-new" title="Новый терминал">${icon('plus', 13)}</button>
      <button class="panel-tab" data-action="terminal-close" title="Закрыть терминал">${icon('trash', 13)}</button>
    </div>
    <div class="panel-toolbar" style="gap:4px;overflow-x:auto">${tabs || '<span class="crumb">Нет терминалов</span>'}</div>
    <pre id="terminalOutput" class="terminal-output">${esc(t.output || '')}</pre>
    <div class="terminal-bar">
      <input id="terminalInput" placeholder="Команда…" autocomplete="off" spellcheck="false">
      <button class="pill small-pill" data-action="terminal-ctrl-c" title="Ctrl+C">${icon('stop', 11)}</button>
      <button class="pill small-pill accent" data-action="terminal-send">${icon('send', 11)}</button>
    </div>`;
}

function renderChangesPanelParity() {
  const changes = ui.changes;
  const header = panelHeaderHTML('Изменения', 'changes');
  if (ui.changesLoading) return header + `<div class="panel-body"><div class="panel-empty"><span class="spinner"></span> Проверяю git…</div></div>`;
  if (!changes) return header + `<div class="panel-body"><div class="panel-empty">Нажмите обновить, чтобы увидеть изменения в рабочей папке.</div></div>`;
  if (!changes.isGit) return header + `<div class="panel-body"><div class="panel-empty">В этой рабочей папке нет git-репозитория.<div style="margin-top:10px"><button class="pill small-pill accent" data-action="git-init">${icon('plus', 11)} Инициализировать git</button></div></div></div>`;
  if (changes.error) return header + `<div class="panel-body"><div class="inline-error" style="padding:10px">${esc(changes.error)}</div><div style="padding:10px"><button class="pill small-pill" data-action="changes-refresh">Повторить</button></div></div>`;
  const files = (changes.files || []).map((f) => `<div class="change-file" data-action="change-open-file" data-path="${escAttr(f.file)}"><span class="code">${esc(f.code.trim() || '·')}</span><span>${esc(f.file)}</span></div>`).join('');
  const diff = changes.diff ? `<pre class="diff-pre">${esc(changes.diff)}</pre>` : '';
  return header + `<div class="panel-toolbar">
      <span class="crumb">${esc(changes.branch || 'git status / diff')}</span>
      <button class="panel-tab" data-action="changes-refresh" title="Обновить">${icon('refresh', 13)}</button>
      <button class="pill small-pill" data-action="copy-diff" title="Копировать diff">${icon('copy', 11)} Diff</button>
    </div>
    <div class="panel-body"><div class="changes-body">
      <div class="settings-row"><div class="left"><div class="title">${esc(changes.branch || 'Git')}</div><div class="subtitle">${esc(changes.workspace)}</div></div><span class="badge">${(changes.files || []).length} файлов</span></div>
      ${files || '<div class="settings-note">Рабочее дерево чистое.</div>'}
      ${diff}
    </div></div>`;
}

function renderFilesPanelParity() {
  const files = ui.files;
  const header = panelHeaderHTML('Файлы', 'files');
  if (files.loading) return header + `<div class="panel-body"><div class="panel-empty"><span class="spinner"></span> Загрузка…</div></div>`;
  if (files.file) {
    const file = files.file;
    const fileName = String(file.path || '').split('/').pop();
    let body = '';
    if (file.kind === 'image') {
      body = `<div class="file-editor-wrap"><div class="file-editor-head"><button class="panel-tab round" style="width:32px;height:32px" data-action="file-back" title="Назад к файлам" aria-label="Назад к файлам">${icon('chevronLeft', 11)}</button><span class="panel-icon-tile">${icon('image', 11.5)}</span><div class="row-main" style="min-width:0"><div class="topbar-title" style="font-size:12.5px;font-weight:500">${esc(fileName)}</div><div class="file-path" style="font-size:10px;font-weight:400">${esc(file.path)}</div></div><span class="badge">${esc(formatBytes(file.size))}</span><button class="panel-tab round" data-action="file-rename" title="Переименовать" aria-label="Переименовать">${icon('pencil', 11)}</button></div><div class="panel-divider"></div><div style="flex:1;min-height:0;overflow:auto;display:flex"><img class="file-image" src="${escAttr(file.dataUrl)}" alt=""></div></div>`;
    } else if (file.kind === 'text') {
      const content = String(file.content || '');
      const lineCount = content.split('\n').length;
      const gutter = Array.from({ length: lineCount }, (_, index) => index + 1).join('\n');
      const highlighted = content.length > 120000 ? esc(content) : highlightCode(content, fileEditorLanguage(file.path));
      body = `<div class="file-editor-wrap">
        <div class="file-editor-head">
          <button class="panel-tab round" style="width:32px;height:32px" data-action="file-back" title="Назад к файлам" aria-label="Назад к файлам">${icon('chevronLeft', 11)}</button>
          <span class="panel-icon-tile">${icon('file', 11.5)}</span>
          <div class="row-main" style="min-width:0">
            <div class="topbar-title" style="font-size:12.5px;font-weight:500">${esc(fileName)}${file.truncated ? ' · первые 4 МБ' : ''}</div>
            <div class="file-path" style="font-size:10px;font-weight:400">${esc(file.path)}</div>
          </div>
          <button class="panel-tab round" data-action="file-search-toggle" title="Найти в файле (Ctrl+F)" aria-label="Найти в файле">${icon('search', 11)}</button>
          <button class="panel-tab round" data-action="file-rename" title="Переименовать" aria-label="Переименовать">${icon('pencil', 11)}</button>
          <button class="pill small-pill accent" data-action="file-save" title="Сохранить (Ctrl+S)">${icon('save', 11)} Сохранить</button>
          <button class="panel-tab round" data-action="file-delete" title="Удалить файл" aria-label="Удалить файл">${icon('trash', 11)}</button>
        </div>
        <div class="panel-divider"></div>
        <div class="file-editor-search" id="fileSearchBar" hidden>
          <input class="field" id="fileFindInput" placeholder="Найти в файле" aria-label="Поиск в файле" autocomplete="off">
          <span id="fileFindCount" class="settings-note" aria-live="polite"></span>
          <button class="mini-btn" data-action="file-find-prev" title="Предыдущее совпадение" aria-label="Предыдущее совпадение">↑</button>
          <button class="mini-btn" data-action="file-find-next" title="Следующее совпадение" aria-label="Следующее совпадение">↓</button>
        </div>
        <div class="file-editor-shell">
          <div class="editor-gutter" id="fileEditorGutter" aria-hidden="true">${gutter}</div>
          <div class="file-editor-code">
            <pre class="file-editor-highlight" id="fileEditorHighlight" aria-hidden="true">${highlighted}</pre>
            <textarea id="fileEditor" class="file-editor" spellcheck="false" aria-label="Редактор файла">${esc(content)}</textarea>
          </div>
        </div>
      </div>`;
    } else {
      body = `<div class="file-editor-wrap"><div class="file-editor-head"><button class="panel-tab round" style="width:32px;height:32px" data-action="file-back" title="Назад к файлам" aria-label="Назад к файлам">${icon('chevronLeft', 11)}</button><span class="panel-icon-tile">${icon('file', 11.5)}</span><div class="row-main" style="min-width:0"><div class="topbar-title" style="font-size:12.5px;font-weight:500">${esc(fileName)}</div><div class="file-path" style="font-size:10px;font-weight:400">${esc(file.path)}</div></div><button class="panel-tab round" data-action="file-rename" title="Переименовать" aria-label="Переименовать">${icon('pencil', 11)}</button></div><div class="panel-divider"></div><div class="file-preview-note"><span class="panel-icon-tile" style="width:54px;height:54px">${icon('file', 20)}</span><strong style="font-size:14px;color:var(--text)">Предпросмотр недоступен</strong><span>Бинарный файл · ${esc(formatBytes(file.size))}</span></div></div>`;
    }
    return header + `<div class="panel-body">${body}</div>`;
  }
  const pathLabel = files.path || '.';
  const rows = (files.entries || []).map((entry) => `
    <div class="file-row ${entry.isDir ? 'dir' : ''}" role="button" tabindex="0" aria-label="${escAttr(entry.name)}" data-action="file-click" data-path="${escAttr(entry.path)}" data-dir="${entry.isDir ? '1' : '0'}">
      <span class="file-ico">${icon(entry.isDir ? 'folder' : 'file', 13)}</span>
      <span class="file-name">${esc(entry.name)}</span>
      ${entry.isDir ? '' : `<span class="file-size">${esc(formatBytes(entry.size))}</span>`}
    </div>`).join('');
  const projectNameLabel = (activeThreadOrNull() && activeThreadOrNull().projectID && selectedProject() ? selectedProject().name : null) || 'Рабочая область';
  return header + `
    <div class="file-editor-head" style="padding-bottom:10px">
      ${files.path ? `<button class="panel-tab round" style="width:32px;height:32px" data-action="file-up" title="Наверх" aria-label="Наверх">${icon('chevronLeft', 11)}</button>` : `<span class="panel-icon-tile" style="width:32px;height:32px">${icon('folder', 13)}</span>`}
      <div class="row-main" style="min-width:0">
        <div class="topbar-title" style="font-size:13px;font-weight:500">Файлы</div>
        <div class="file-path" style="font-size:10px;font-weight:400">${esc(projectNameLabel)} · ${(files.entries || []).length} в корне${files.path ? ' · ' + esc(pathLabel) : ''}</div>
      </div>
      <button class="panel-tab round" style="width:32px;height:32px" data-action="file-new-file" title="Новый файл" aria-label="Новый файл">${icon('filePlus', 11)}</button>
      <button class="panel-tab round" style="width:32px;height:32px" data-action="file-new-folder" title="Новая папка" aria-label="Новая папка">${icon('folderPlus', 11)}</button>
      <button class="panel-tab round" style="width:32px;height:32px" data-action="file-refresh" title="Обновить дерево файлов" aria-label="Обновить дерево файлов">${icon('refresh', 11)}</button>
    </div>
    <div class="panel-divider"></div>
    <div class="panel-body">
      ${files.error ? `<div class="inline-error" style="padding:10px 16px">${esc(files.error)}</div>` : ''}
      <div class="file-list">${rows || `<div class="panel-empty"><strong>В рабочей папке пока нет файлов</strong><span>Попросите агента создать первый файл — дерево обновится здесь само.</span></div>`}</div>
    </div>`;
}

function parityPanelHeaderHTML(title, ico) {
  return window.__origPanelHeaderHTML(title, ico);
}

function clearChatFindMarks() {
  const content = document.getElementById('content');
  if (!content) return;
  for (const mark of [...content.querySelectorAll('mark.find-hit')]) {
    const parent = mark.parentNode;
    if (!parent) continue;
    parent.replaceChild(document.createTextNode(mark.textContent || ''), mark);
    if (parent.normalize) parent.normalize();
  }
}

function updateChatFindCount() {
  const el = document.getElementById('chatFindCount');
  if (!el) return;
  el.textContent = ui.chatFind.total ? `${Math.min(ui.chatFind.index + 1, ui.chatFind.total)}/${ui.chatFind.total}` : '0';
}

function refreshChatFind() {
  const content = document.getElementById('content');
  if (!content || typeof document.createTreeWalker !== 'function' || typeof NodeFilter === 'undefined') return;
  clearChatFindMarks();
  const query = String(ui.chatFind.query || '').trim();
  const marks = [];
  if (query) {
    const needle = query.toLowerCase();
    const walker = document.createTreeWalker(content, NodeFilter.SHOW_TEXT, null);
    const textNodes = [];
    let node;
    while ((node = walker.nextNode())) {
      if (!node.nodeValue || !node.parentElement) continue;
      if (node.parentElement.closest('button, .code-head, .chat-find, .query-nav')) continue;
      if (node.nodeValue.toLowerCase().includes(needle)) textNodes.push(node);
    }
    for (const textNode of textNodes) {
      const text = textNode.nodeValue;
      const lower = text.toLowerCase();
      const fragment = document.createDocumentFragment();
      let last = 0;
      let index = lower.indexOf(needle);
      while (index !== -1) {
        if (index > last) fragment.appendChild(document.createTextNode(text.slice(last, index)));
        const mark = document.createElement('mark');
        mark.className = 'find-hit';
        mark.textContent = text.slice(index, index + needle.length);
        fragment.appendChild(mark);
        marks.push(mark);
        last = index + needle.length;
        index = lower.indexOf(needle, last);
      }
      if (last < text.length) fragment.appendChild(document.createTextNode(text.slice(last)));
      if (textNode.parentNode) textNode.parentNode.replaceChild(fragment, textNode);
    }
  }
  ui.chatFind.total = marks.length;
  if (!marks.length) {
    ui.chatFind.index = 0;
    updateChatFindCount();
    return;
  }
  ui.chatFind.index = ((Number(ui.chatFind.index) || 0) % marks.length + marks.length) % marks.length;
  marks.forEach((mark, index) => mark.classList.toggle('current', index === ui.chatFind.index));
  updateChatFindCount();
  const current = marks[ui.chatFind.index];
  if (current && current.scrollIntoView) current.scrollIntoView({ block: 'center', behavior: 'smooth' });
}

function bindChatFindEvents() {
  const input = document.getElementById('chatFindInput');
  if (!input) return;
  input.addEventListener('input', () => {
    ui.chatFind.query = input.value;
    ui.chatFind.index = 0;
    refreshChatFind();
  });
  input.addEventListener('keydown', (event) => {
    if (event.key === 'Enter') {
      event.preventDefault();
      chatFindStep(event.shiftKey ? -1 : 1);
    } else if (event.key === 'Escape') {
      event.preventDefault();
      closeChatFind();
    }
  });
}

function openChatFind() {
  if (!activeThreadOrNull()) return;
  ui.chatFind.open = true;
  renderChatParity();
  setTimeout(() => {
    const input = document.getElementById('chatFindInput');
    if (input) { input.focus(); input.select(); }
  }, 10);
}

function closeChatFind() {
  ui.chatFind.open = false;
  ui.chatFind.query = '';
  ui.chatFind.index = 0;
  ui.chatFind.total = 0;
  renderChatParity();
}

function chatFindStep(delta) {
  if (!ui.chatFind.open) return;
  ui.chatFind.index = (Number(ui.chatFind.index) || 0) + (Number(delta) || 0);
  refreshChatFind();
}

function renderChatParity() {
  const content = document.getElementById('content');
  if (!content) return;
  const thread = activeThreadOrNull();
  const previousScroll = content.scrollTop;
  const previousThreadID = ui.chatScroll && ui.chatScroll.threadID;
  const wasNearBottom = content.scrollHeight - content.scrollTop - content.clientHeight < 180;
  if (!thread || !thread.messages || !thread.messages.length) { content.innerHTML = renderHero(); return; }
  const messages = thread.messages;
  const limit = Math.max(20, Number(ui.messageLimit) || 60);
  const start = Math.max(0, messages.length - limit);
  const shown = messages.slice(start);
  const rows = shown.map((m) => renderMessageHTML(m, thread)).join('');
  const loadMore = start > 0 ? `<div class="load-more-row"><button class="pill small-pill" data-action="load-more-messages">${icon('history', 11)} Загружаю предыдущие… ещё ${start}</button></div>` : '';
  const userMessages = messages.map((m, index) => ({ m, index })).filter((item) => item.m.role === 'user');
  const nav = userMessages.length > 1 ? `<div class="query-nav">${userMessages.map((item, i) => `<button class="query-mark" data-action="jump-message" data-index="${item.index}" data-id="${escAttr(item.m.id)}" style="width:${Math.min(22, Math.max(6, String(item.m.text || '').length))}px" title="${escAttr((item.m.text || '').slice(0, 120))}"></button>`).join('')}</div>` : '';
  const findBar = ui.chatFind.open ? `<div class="chat-find" role="search" aria-label="Поиск по чату">
      <input id="chatFindInput" class="field" value="${escAttr(ui.chatFind.query || '')}" placeholder="Найти в чате" aria-label="Найти в чате" autocomplete="off">
      <span id="chatFindCount" class="settings-note" aria-live="polite">0</span>
      <button class="mini-btn" data-action="find-prev" title="Предыдущее совпадение" aria-label="Предыдущее совпадение">↑</button>
      <button class="mini-btn" data-action="find-next" title="Следующее совпадение" aria-label="Следующее совпадение">↓</button>
      <button class="mini-btn" data-action="find-close" title="Закрыть поиск" aria-label="Закрыть поиск">✕</button>
    </div>` : '';
  content.innerHTML = `<div class="chat-wrap">${findBar}<div class="messages">${loadMore}${rows}</div>${nav}<button class="scroll-bottom" data-action="scroll-bottom" title="К последнему сообщению" hidden>${icon('chevronDown', 14)} Вниз</button></div>`;
  const sameThread = previousThreadID === thread.id;
  if (wasNearBottom || isAgentRunning(thread.id) && sameThread && wasNearBottom) content.scrollTop = content.scrollHeight;
  else if (sameThread) content.scrollTop = previousScroll;
  const away = content.scrollHeight - content.scrollTop - content.clientHeight > 220;
  const bottomButton = content.querySelector('.scroll-bottom');
  if (bottomButton) bottomButton.hidden = !away;
  ui.chatScroll = { threadID: thread.id, top: content.scrollTop };
  if (ui.chatFind.open) {
    bindChatFindEvents();
    refreshChatFind();
  }
}

function jumpToMessage(index, id) {
  const thread = activeThreadOrNull();
  if (!thread) return;
  const messages = thread.messages || [];
  const target = Number(index);
  ui.messageLimit = Math.max(Number(ui.messageLimit) || 60, messages.length - Math.min(target, messages.length - 1) + 10);
  renderChatParity();
  setTimeout(() => {
    const row = document.querySelector(`[data-message-id="${CSS.escape(id)}"]`);
    if (row) row.scrollIntoView({ block: 'center', behavior: 'smooth' });
  }, 30);
}

function renderTopbarParity() {
  const el = document.getElementById('topbar');
  if (!el) return;
  el.innerHTML = topbarHTML();
}

async function openRightPanelParity(kind) {
  if (!kind || kind === 'chat') {
    ui.rightPanel = null;
    renderAll();
    return;
  }
  if (ui.rightPanel === kind) {
    ui.rightPanel = null;
    renderAll();
    return;
  }
  ui.rightPanel = kind;
  renderAll();
  if (kind === 'files') await loadDirectory(ui.files.path || '');
  else if (kind === 'changes' || kind === 'codeReview') await loadChanges();
  else if (kind === 'terminal') await ensureTerminal();
  else if (kind === 'browser') {
    if (!ui.browserURL) ui.browserURL = 'https://melon.su';
    renderRightPanel(true);
  } else if (kind === 'document') {
    renderRightPanel(true);
  }
}

let rightPanelRenderedKey = '';

function rightPanelSignature() {
  const f = ui.files || {};
  const file = f.file || {};
  return JSON.stringify([
    ui.rightPanel || '', f.path || '', f.loading ? 1 : 0, f.error || '',
    (f.entries || []).map((entry) => [entry.name, entry.isDir ? 1 : 0, entry.size || 0]),
    file.path || '', file.kind || '', file.size || 0, file.truncated ? 1 : 0,
    String(file.content || '').length, String(file.dataUrl || '').length,
    ui.changes ? [ui.changes.error || '', ui.changes.loading ? 1 : 0, ui.changes.branch || '', (ui.changes.files || []).length, String(ui.changes.diff || '').length, ui.changes.workspace || ''] : null,
    ui.terminal && [ui.terminal.id || '', String(ui.terminal.output || '').length, ui.terminal.loading ? 1 : 0],
    ui.browserURL || '',
    ui.document && [ui.document.path || '', ui.document.loading ? 1 : 0, ui.document.error || '', ui.document.data ? [ui.document.data.kind || '', String(ui.document.data.content || '').length, String(ui.document.data.dataUrl || '').length] : null],
    ui.subagentID || '', ui.timelineID || '', ui.review ? JSON.stringify(ui.review).length : 0
  ]);
}

function renderRightPanelParity(force = false) {
  const el = document.getElementById('rightPanel');
  if (!el) return;
  if (!ui.rightPanel) {
    if (el.innerHTML) el.innerHTML = '';
    rightPanelRenderedKey = '';
    return;
  }
  if (ui.rightPanel === 'browser' && !force && document.getElementById('browserWebview')) return;
  const key = rightPanelSignature();
  if (!force && key === rightPanelRenderedKey) return;
  rightPanelRenderedKey = key;
  const active = document.activeElement;
  const activeId = active && el.contains(active) ? active.id : '';
  const activeSelection = activeId && active.selectionStart != null ? [active.selectionStart, active.selectionEnd] : null;
  const editor = document.getElementById('fileEditor');
  const editorScroll = editor ? { top: editor.scrollTop, left: editor.scrollLeft } : null;
  let html = '';
  if (ui.rightPanel === 'files') html = renderFilesPanelParity();
  else if (ui.rightPanel === 'browser') html = renderBrowserPanel();
  else if (ui.rightPanel === 'changes') html = renderChangesPanelParity();
  else if (ui.rightPanel === 'terminal') html = renderTerminalPanelParity();
  else if (ui.rightPanel === 'document') html = renderDocumentPanel();
  else if (ui.rightPanel === 'codeReview') html = renderReviewPanel();
  else if (ui.rightPanel === 'session') html = renderSessionPanel();
  else if (ui.rightPanel === 'timeline') html = renderTimelinePanel();
  else if (ui.rightPanel === 'subagent') html = renderSubagentPanel();
  else if (ui.rightPanel === 'project') html = renderProjectPanelParity();
  else html = '';
  el.innerHTML = html;
  bindPanelEvents();
  if (ui.rightPanel === 'files' && ui.files.file && ui.files.file.kind === 'text') bindFileEditorEvents();
  if (activeId) {
    const next = document.getElementById(activeId);
    if (next && next.focus) {
      next.focus();
      if (activeSelection && next.setSelectionRange) { try { next.setSelectionRange(activeSelection[0], activeSelection[1]); } catch {} }
    }
  }
  if (editorScroll) {
    const nextEditor = document.getElementById('fileEditor');
    if (nextEditor) { nextEditor.scrollTop = editorScroll.top; nextEditor.scrollLeft = editorScroll.left; syncFileEditorScroll(); }
  }
  if (ui.rightPanel === 'document' && ui.document && ui.document.line) {
    setTimeout(() => {
      const lineEl = document.querySelector('.doc-line.highlight');
      if (lineEl) lineEl.scrollIntoView({ block: 'center' });
    }, 20);
  }
}

// MARK: - File editor helpers (line numbers, highlighting, find)

function fileEditorLanguage(rawPath) {
  const ext = String(rawPath || '').split('.').pop().toLowerCase();
  return ({ js: 'js', jsx: 'js', ts: 'ts', tsx: 'ts', py: 'py', swift: 'swift', sh: 'sh', bash: 'sh', json: 'json', css: 'css', html: 'html', xml: 'html' })[ext] || ext;
}

function syncFileEditorScroll() {
  const editor = document.getElementById('fileEditor');
  const highlight = document.getElementById('fileEditorHighlight');
  const gutter = document.getElementById('fileEditorGutter');
  if (!editor) return;
  if (highlight) { highlight.scrollTop = editor.scrollTop; highlight.scrollLeft = editor.scrollLeft; }
  if (gutter) gutter.scrollTop = editor.scrollTop;
}

function updateFileEditorGutter() {
  const editor = document.getElementById('fileEditor');
  const gutter = document.getElementById('fileEditorGutter');
  if (!editor || !gutter) return;
  const lines = editor.value.split('\n').length;
  if (gutter.dataset.lines === String(lines)) return;
  gutter.dataset.lines = String(lines);
  gutter.textContent = Array.from({ length: lines }, (_, index) => index + 1).join('\n');
}

function refreshFileEditorHighlight() {
  const editor = document.getElementById('fileEditor');
  const highlight = document.getElementById('fileEditorHighlight');
  if (!editor || !highlight) return;
  const value = editor.value;
  highlight.innerHTML = value.length > 200000
    ? esc(value)
    : highlightCode(value, fileEditorLanguage(ui.files && ui.files.file ? ui.files.file.path : ''));
  updateFileEditorGutter();
  syncFileEditorScroll();
}

function bindFileEditorEvents() {
  const editor = document.getElementById('fileEditor');
  if (!editor) return;
  let highlightTimer = null;
  editor.addEventListener('input', () => {
    updateFileEditorGutter();
    clearTimeout(highlightTimer);
    highlightTimer = setTimeout(refreshFileEditorHighlight, 120);
    syncFileEditorScroll();
  });
  editor.addEventListener('scroll', syncFileEditorScroll);
  editor.addEventListener('keydown', (event) => {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'f') {
      event.preventDefault();
      openFileFind();
    }
  });
  const input = document.getElementById('fileFindInput');
  if (input) {
    input.addEventListener('input', () => {
      ui.fileFind.index = 0;
      fileFindStep(0);
    });
    input.addEventListener('keydown', (event) => {
      if (event.key === 'Enter') { event.preventDefault(); fileFindStep(event.shiftKey ? -1 : 1); }
      else if (event.key === 'Escape') { event.preventDefault(); closeFileFind(); }
    });
  }
  refreshFileEditorHighlight();
  syncFileEditorScroll();
}

function openFileFind() {
  const bar = document.getElementById('fileSearchBar');
  const editor = document.getElementById('fileEditor');
  if (!bar || !editor) return;
  bar.hidden = false;
  ui.fileFind.open = true;
  const input = document.getElementById('fileFindInput');
  if (input) { input.focus(); input.select(); }
}

function closeFileFind() {
  const bar = document.getElementById('fileSearchBar');
  if (bar) bar.hidden = true;
  ui.fileFind.open = false;
  const editor = document.getElementById('fileEditor');
  if (editor) editor.focus();
}

function fileFindStep(direction = 1) {
  const editor = document.getElementById('fileEditor');
  const input = document.getElementById('fileFindInput');
  const count = document.getElementById('fileFindCount');
  if (!editor) return;
  const query = String(input ? input.value : ui.fileFind.query || '');
  ui.fileFind.query = query;
  if (!query) { if (count) count.textContent = ''; ui.fileFind.total = 0; return; }
  const text = editor.value;
  const lower = text.toLowerCase();
  const needle = query.toLowerCase();
  const positions = [];
  let index = lower.indexOf(needle);
  while (index !== -1 && positions.length < 5000) {
    positions.push(index);
    index = lower.indexOf(needle, index + needle.length);
  }
  ui.fileFind.total = positions.length;
  if (!positions.length) { ui.fileFind.index = 0; if (count) count.textContent = '0'; return; }
  const current = Number.isInteger(ui.fileFind.index) && ui.fileFind.index >= 0 && ui.fileFind.index < positions.length ? ui.fileFind.index : 0;
  ui.fileFind.index = (current + (Number(direction) || 0) + positions.length) % positions.length;
  const start = positions[ui.fileFind.index];
  editor.focus();
  try { editor.setSelectionRange(start, start + query.length); } catch {}
  if (count) count.textContent = `${ui.fileFind.index + 1}/${positions.length}`;
  const line = text.slice(0, start).split('\n').length;
  const lineHeight = parseFloat(typeof getComputedStyle === 'function' ? getComputedStyle(editor).lineHeight : '18') || 18;
  editor.scrollTop = Math.max(0, line * lineHeight - editor.clientHeight / 2);
  syncFileEditorScroll();
}

function renderQueueCard() {
  const host = document.getElementById('queueCard');
  if (!host) return;
  const thread = activeThreadOrNull();
  const queue = (thread && thread.queue) || [];
  if (!queue.length) { host.innerHTML = ''; return; }
  const first = queue[0];
  const rowButtons = (id) => `<button class="mini-btn" data-action="queue-edit" data-id="${escAttr(id)}" title="Вернуть в поле ввода">${icon('pencil', 10)}</button><button class="mini-btn" data-action="queue-remove" data-id="${escAttr(id)}" title="Убрать из очереди">${icon('x', 10)}</button>`;
  const items = queue.map((item, index) => `<div class="queue-item">
      <span class="queue-index">${index + 1}</span>
      <span class="text">${esc(item.text || '')}</span>
      ${rowButtons(item.id)}
    </div>`).join('');
  host.innerHTML = `<div class="queue-card">
    <div class="queue-head">
      <span class="queue-head-main" data-action="queue-toggle" style="cursor:pointer;display:flex;align-items:center;gap:6px;flex:1;min-width:0">
        ${icon('clock', 11)}
        <span class="row-main" style="min-width:0">
          <span class="queue-title">В ОЧЕРЕДИ${queue.length > 1 ? ' · ' + queue.length : ''}</span>
          <span class="queue-preview">${esc(first.text || '').slice(0, 120)}</span>
        </span>
        ${icon(ui.queueExpanded ? 'chevronDown' : 'chevronRight', 11)}
      </span>
      ${rowButtons(first.id)}
    </div>
    ${ui.queueExpanded ? `<div class="queue-list">${items}</div>` : ''}
  </div>`;
}

function renderPresentedRow() {
  const host = document.getElementById('presentedRow');
  if (!host) return;
  const thread = activeThreadOrNull();
  const files = (thread && thread.presentedFiles) || [];
  if (!files.length) { host.innerHTML = ''; return; }
  host.innerHTML = files.map((file) => `<button class="pill small-pill" data-action="open-doc" data-path="${escAttr(file)}">${icon('shippingbox', 11)} ${esc(file)}</button>`).join(' ');
}

function renderGoalBar() {
  const host = document.getElementById('goalBar');
  if (!host) return;
  const thread = activeThreadOrNull();
  const goal = thread && thread.goal ? String(thread.goal) : '';
  if (!goal) { host.innerHTML = ''; return; }
  const done = !!thread.goalDone;
  host.innerHTML = `<div class="goal-bar ${done ? 'done' : ''}">
    ${icon('flag', 12)}
    <div class="goal-text">
      <div class="goal-title">${done ? 'ЦЕЛЬ ВЫПОЛНЕНА' : 'ЦЕЛЬ'}</div>
      <div class="goal-body">${esc(goal)}</div>
    </div>
    <span style="flex:1"></span>
    ${done ? '' : `<button class="pill small-pill" data-action="goal-complete">${icon('check', 11)} Готово</button>`}
    <button class="mini-btn" data-action="goal-clear" title="Убрать цель">${icon('x', 10)}</button>
  </div>`;
}

function renderPlanApprovalBar() {
  const host = document.getElementById('planApprovalBar');
  if (!host) return;
  const thread = activeThreadOrNull();
  const config = (state.data && state.data.config) || {};
  if (!config.planMode || !thread || thread.planApproved || !(thread.messages || []).length) { host.innerHTML = ''; return; }
  host.innerHTML = `<div class="goal-bar plan-bar">
    ${icon('checklist', 12)}
    <div class="goal-text">
      <div class="goal-title">РЕЖИМ ПЛАНА</div>
      <div class="goal-body">Пока план не утверждён, инструменты записи скрыты</div>
    </div>
    <span style="flex:1"></span>
    <button class="pill small-pill accent" data-action="plan-approve">${icon('check', 11)} Утвердить план</button>
  </div>`;
}

function renderContextExtras() {
  renderQueueCard();
  renderPresentedRow();
  renderGoalBar();
  renderPlanApprovalBar();
}

function limitInfo() {
  const data = requireState();
  const runtime = state.runtime || {};
  const account = (data && data.account) || {};
  const bonus = account.bonus || null;
  const info = runtime.contextInfo || { estimatedTokens: 0, contextWindow: (data && data.config.contextWindow) || 128000, percent: 0, canCompact: false };
  return { data, bonus, info };
}

function renderLimitsHTML() {
  const { data, bonus, info } = limitInfo();
  if (!data) return '';
  const config = data.config || {};
  const thread = activeThreadOrNull();
  const percent = Math.max(0, Math.min(100, Number(info.percent) || 0));
  const limitText = bonus ? (bonus.unlimited ? '∞' : formatTokens(bonus.limit)) : '—';
  const remainingText = bonus ? (bonus.unlimited ? '∞' : formatTokens(bonus.remaining)) : '—';
  const usedPercent = bonus && !bonus.unlimited && Number(bonus.limit) > 0 ? Math.max(0, Math.min(100, Math.round((Number(bonus.remaining) / Number(bonus.limit)) * 100))) : 100;
  return `<div class="overlay-backdrop" data-overlay="limits">
    <div class="limits-card" data-modal="limits">
      <div class="settings-row"><div class="left"><div class="title">Лимиты и контекст</div><div class="subtitle">${esc(thread ? thread.title : 'Новый чат')}</div></div><button class="panel-tab" data-action="limits-close">${icon('x', 12)}</button></div>
      <div class="settings-divider"></div>
      <div class="settings-row"><div class="left"><div class="title">Plan Mode</div><div class="subtitle">Сначала план, затем изменения</div></div>${toggleButton(!!config.planMode, 'limits-plan-toggle')}</div>
      <div class="settings-divider"></div>
      <div class="settings-field-label">Дневной лимит бонусных моделей</div>
      <div class="limits-bar"><span style="width:${usedPercent}%"></span></div>
      <div class="settings-note">${bonus ? `${esc(remainingText)} / ${esc(limitText)}${bonus.checkedIn ? ' · Чек Ин выполнен' : ' · Чек Ин не выполнен'}` : 'Войдите в аккаунт melon.su, чтобы видеть лимит и Чек Ин.'}</div>
      <div class="field-row" style="margin-top:8px"><button class="pill small-pill accent" data-action="limits-checkin">${icon('check', 11)} Чек Ин</button>${bonus && bonus.resetsAt ? `<span class="settings-note">Сброс: ${esc(new Date(bonus.resetsAt).toLocaleString('ru-RU'))}</span>` : ''}</div>
      <div class="settings-divider"></div>
      <div class="settings-field-label">Контекст</div>
      <div class="limits-bar"><span style="width:${percent}%"></span></div>
      <div class="settings-note">${Number(info.estimatedTokens) || 0} / ${Number(info.contextWindow) || 0} токенов · ${percent}% · сжатие при ~80%</div>
      <div class="field-row" style="margin-top:8px">
        <button class="pill small-pill accent" data-action="limits-compact" ${thread ? '' : 'disabled'}>${icon('check', 11)} Компакт</button>
        <button class="pill small-pill" data-action="limits-close">Закрыть</button>
      </div>
    </div>
  </div>`;
}

function shouldShowLogin() {
  const data = requireState();
  if (!data || !state.runtime) return false;
  if (state.runtime.smokeTest) return false;
  if (ui.loginDismissed) return false;
  if (data.account && data.account.signedIn) return false;
  if (data.config && data.config.apiKey && data.config.apiKey.trim()) return false;
  return true;
}

function renderLoginHTML() {
  const auth = ui.accountAuth;
  return `<div class="overlay-backdrop" data-overlay="login" style="z-index:60;background:var(--background)">
    <div class="login-card" data-modal="login">
      <div class="brand-row"><img class="brand-melon" src="../../assets/melon.svg" alt=""><h2>Melon Harness</h2><div class="login-sub">Вход в аккаунт</div></div>
      <div class="login-content">
        ${auth.challengeID ? `
          <div style="display:flex;align-items:center;gap:8px;font-size:11.5px;font-weight:500;color:var(--text)">
            <span style="color:var(--accent);display:inline-flex">${icon('envelope', 10.5)}</span>
            <span style="flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-family:var(--mono)">${esc(auth.email || '')}</span>
            <button class="pause-link" style="font-size:11px;font-weight:500;color:var(--secondary);background:none;border:none" data-action="login-change-email">Изменить</button>
          </div>
          <input class="field mono" id="accountCode" inputmode="numeric" maxlength="6" placeholder="000000" autocomplete="one-time-code" style="text-align:center;letter-spacing:3px;font-size:13px">
          <button class="login-wide-btn accent" data-action="account-verify-code" ${auth.loading ? 'disabled' : ''}>${auth.loading ? 'Проверяю код…' : 'Войти'}</button>
        ` : `
          <input class="field" id="accountEmail" type="email" value="${escAttr(auth.email || '')}" placeholder="you@example.com" autocomplete="email">
          <button class="login-wide-btn accent" data-action="account-send-code" ${auth.loading ? 'disabled' : ''}>${auth.loading ? 'Отправляю код…' : 'Войти'}</button>
          <div style="text-align:center;font-size:11.5px;color:var(--secondary)">Нет аккаунта? <button style="border:none;background:none;color:var(--accent);font-weight:500;font-size:11.5px" data-action="open-url" data-url="https://melon.su/sign-up">Регистрация на melon.su</button></div>
        `}
        ${auth.step === '2fa' && auth.flowToken ? `
          <div style="font-size:12px;font-weight:600;color:var(--text)">Двухфакторная защита</div>
          <input class="field mono" id="account2faCode" inputmode="numeric" maxlength="6" placeholder="000000" style="text-align:center;letter-spacing:3px">
          <button class="login-wide-btn accent" data-action="account-verify-2fa" ${auth.loading ? 'disabled' : ''}>Подтвердить</button>
        ` : ''}
        ${auth.message ? `<div class="inline-ok" style="text-align:center">${esc(auth.message)}</div>` : ''}
        ${auth.error ? `<div class="inline-error" style="text-align:center">${esc(auth.error)}</div>` : ''}
        <div class="login-foot">
          <button class="pill small-pill" data-action="login-use-key">Использовать API-ключ</button>
          <button class="pill small-pill" data-action="login-skip">Продолжить без входа</button>
        </div>
      </div>
    </div>
  </div>`;
}

function renderSettingsHTMLParity() {
  const tabs = [
    ['account', 'person', 'Аккаунт'],
    ['general', 'settings', 'Общие'],
    ['providers', 'network', 'Провайдеры'],
    ['plugins', 'puzzle', 'Плагины'],
    ['mcp', 'message', 'MCP']
  ];
  const nav = tabs.map(([id, ico, label]) => `<button class="settings-tab ${ui.settingsTab === id ? 'active' : ''}" data-action="settings-tab" data-tab="${id}">${icon(ico, 11.5)}<span>${label}</span></button>`).join('');
  return `
    <div class="overlay-backdrop" data-overlay="settings">
      <div class="settings-modal" data-modal="settings" role="dialog" aria-modal="true" aria-label="Настройки">
        <div class="settings-head">
          <div><h2>Настройки</h2></div>
          <span class="spacer"></span>
          <button class="panel-tab" data-action="close-settings" title="Закрыть настройки" aria-label="Закрыть настройки">${icon('x', 10.5)}</button>
        </div>
        <div class="settings-body">
          <div class="settings-side">
            ${nav}
            <div class="settings-side-foot">${icon('lock', 9)}<span>Melon Harness · ${esc((state.runtime && state.runtime.appVersion) || '0.3.0')}</span></div>
          </div>
          <div class="settings-main">
            <div class="settings-scroll">${settingsTabHeaderHTML(ui.settingsTab)}${renderSettingsTabParity(ui.settingsTab)}</div>
          </div>
        </div>
      </div>
    </div>`;
}

function captureOverlayFields(overlay) {
  const fields = {};
  for (const el of overlay.querySelectorAll('input[id], textarea[id], select[id]')) {
    fields[el.id] = {
      value: el.value,
      checked: !!el.checked,
      start: el.selectionStart,
      end: el.selectionEnd
    };
  }
  const active = document.activeElement;
  const activeId = active && overlay.contains(active) ? active.id : '';
  const scroller = overlay.querySelector('.settings-scroll');
  return {
    fields,
    activeId,
    selection: activeId && active && active.selectionStart != null ? [active.selectionStart, active.selectionEnd] : null,
    settingsScrollTop: scroller ? scroller.scrollTop : 0
  };
}

function restoreOverlayFields(overlay, captured) {
  if (!captured) return;
  for (const [id, field] of Object.entries(captured.fields)) {
    const el = overlay.querySelector(`#${CSS.escape(id)}`);
    if (!el) continue;
    if (el.type === 'checkbox') el.checked = field.checked;
    else if (field.value !== undefined) el.value = field.value;
  }
  const scroller = overlay.querySelector('.settings-scroll');
  if (scroller && captured.settingsScrollTop) scroller.scrollTop = captured.settingsScrollTop;
  if (captured.activeId) {
    const active = overlay.querySelector(`#${CSS.escape(captured.activeId)}`);
    if (active && active.focus) {
      active.focus();
      if (captured.selection && active.setSelectionRange) {
        try { active.setSelectionRange(captured.selection[0], captured.selection[1]); } catch {}
      }
    }
  }
}

function renderOverlaysParity() {
  const overlay = document.getElementById('overlay');
  if (!overlay) return;
  let html = '';
  if (ui.settingsOpen) html += renderSettingsHTMLParity();
  if (ui.modelPickerOpen) html += renderModelPickerHTML();
  if (ui.plusOpen) html += renderPlusMenuParity();
  if (ui.accessOpen) html += renderAccessMenuHTML();
  if (ui.contextMenu) html += renderContextMenuHTML();
  if (ui.modal) html += renderModalHTML();
  if (ui.limitsOpen) html += renderLimitsHTML();
  if (ui.commandPaletteOpen && typeof renderCommandPaletteHTML === 'function') html += renderCommandPaletteHTML();
  if (shouldShowLogin()) html += renderLoginHTML();
  if (typeof renderOnboardingHTML === 'function') html += renderOnboardingHTML();
  const unchanged = overlay.__lastOverlayHtml === html && overlay.childElementCount > 0;
  if (unchanged) {
    if (ui.modal && ui.modal.input && !overlay.contains(document.activeElement)) {
      const input = document.getElementById('modalInput');
      if (input) { input.focus(); input.select(); }
    }
    return;
  }
  const captured = captureOverlayFields(overlay);
  overlay.innerHTML = html;
  overlay.__lastOverlayHtml = html;
  restoreOverlayFields(overlay, captured);
  if (ui.modal && ui.modal.input && !captured.activeId) {
    setTimeout(() => {
      const input = document.getElementById('modalInput');
      if (input) { input.focus(); input.select(); }
    }, 10);
  }
  if (ui.settingsOpen || ui.modal || shouldShowLogin()) bindSettingsEvents();
}

function renderQR(text) {
  try {
    if (typeof qrcode !== 'function') return '';
    const qr = qrcode(0, 'M');
    qr.addData(String(text || ''));
    qr.make();
    return `<div class="remote-qr">${qr.createSvgTag(3, 2, '', '')}</div>`;
  } catch { return ''; }
}

function renderGeneralTabParity() {
  const data = state.data;
  const config = data.config;
  const runtime = state.runtime || {};
  const selection = activeModelSelection();
  const phase = ui.updatePhase || { state: 'idle' };
  let updateStatus = '';
  if (phase.state === 'checking') updateStatus = '<span class="inline-ok">Проверяю обновления…</span>';
  else if (phase.state === 'available') updateStatus = `<div class="settings-note" style="color:var(--accent)">Доступно обновление ${esc(phase.version || '')}${phase.notes ? '<br>' + esc(phase.notes) : ''}</div>`;
  else if (phase.state === 'uptodate') updateStatus = '<div class="inline-ok">Установлена последняя версия</div>';
  else if (phase.state === 'failed') updateStatus = `<div class="inline-error">Не удалось проверить обновления: ${esc(phase.message || '')}</div>`;
  else if (phase.state === 'working') updateStatus = `<div class="inline-ok">${esc(phase.text || 'Устанавливаю…')}</div>`;
  const hasUpdate = !!runtime.hasAvailableUpdate || phase.state === 'available';
  const remote = runtime.remote || { running: false, devices: [] };
  const models = runtime.models || [];
  const subagentChoices = [];
  subagentChoices.push(`<option value="" ${!config.subagentModel ? 'selected' : ''}>Как у чата</option>`);
  for (const m of models) {
    const id = typeof m === 'string' ? m : m.id;
    if (id) subagentChoices.push(`<option value="melon:${escAttr(id)}" ${!config.subagentProviderID && config.subagentModel === id ? 'selected' : ''}>Melon API · ${esc(titleForModel(m, id))}</option>`);
  }
  for (const p of config.providers || []) {
    for (const id of p.models || []) {
      subagentChoices.push(`<option value="provider:${escAttr(p.id)}:${escAttr(id)}" ${config.subagentProviderID === p.id && config.subagentModel === id ? 'selected' : ''}>${esc(p.name)} · ${esc(id)}</option>`);
    }
  }
  const remoteDevices = (remote.devices || []).map((d) => `<div class="settings-row"><div class="left"><div class="title">${esc(d.name)}</div><div class="subtitle">${esc(d.createdAt || '')}${d.lastSeenAt ? ' · последняя активность ' + esc(d.lastSeenAt) : ''}</div></div><button class="pill small-pill" data-action="remote-revoke" data-id="${escAttr(d.id)}">${icon('trash', 11)}</button></div>`).join('');
  return `
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Подключение</span></div>
      <div class="settings-field-label">API-ключ</div>
      <div class="field-row">
        <input class="field mono" id="generalApiKey" type="password" value="${escAttr(config.apiKey || '')}" placeholder="sk-…">
        <button class="pill small-pill" data-action="copy-general-key">${icon('copy', 11)}</button>
        ${config.apiKey ? `<button class="pill small-pill" data-action="delete-general-key">Удалить ключ</button>` : ''}
      </div>
      <div class="field-row" style="margin-top:2px">
        <button class="pill small-pill accent" data-action="save-connection">${icon('check', 11)} Сохранить и проверить</button>
      </div>
      ${ui.connectionMessage ? `<div class="${ui.connectionOK ? 'inline-ok' : 'inline-error'}">${esc(ui.connectionMessage)}</div>` : ''}
      <div class="settings-field-label" style="margin-top:6px">Base URL Melon API</div>
      <input class="field mono" id="generalBaseURL" value="${escAttr(config.baseURL || 'https://api.melon.su/v1')}" placeholder="https://api.melon.su/v1">
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Модель</span></div>
      <div class="settings-row">
        <div class="left"><div class="title">${esc(selection.providerName)} · ${esc(selection.modelTitle)}</div><div class="subtitle">Текущая модель чата</div></div>
        <button class="pill small-pill" data-action="model-picker-open">${icon('sparkles', 11)} Выбрать</button>
      </div>
      <div class="settings-divider"></div>
      <div class="settings-field-label">Модель субагентов</div>
      <div class="field-row">
        <select class="field" id="generalSubagentModel">${subagentChoices.join('') || '<option value="">Как у чата</option>'}</select>
        <button class="pill small-pill" data-action="save-subagent-model">Сохранить</button>
      </div>
      <div class="settings-divider"></div>
      <div class="settings-field-label">ID модели вручную</div>
      <div class="field-row">
        <input class="field mono" id="manualModel" value="${escAttr(config.selectedModel || '')}" placeholder="deepseek-v4.1-flash-1214">
        <button class="pill small-pill" data-action="use-manual-model">Использовать</button>
      </div>
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Агент и интерфейс</span></div>
      <div class="settings-row"><div class="left"><div class="title">Инструменты</div><div class="subtitle">Файлы, терминал, браузер, MCP и субагенты</div></div>${toggleButton(config.toolsEnabled !== false, 'toggle-config', 'data-key="toolsEnabled"')}</div>
      <div class="settings-divider"></div>
      <div class="settings-row"><div class="left"><div class="title">Автопродолжение</div><div class="subtitle">Продолжать прерванные сессии при запуске</div></div>${toggleButton(!!config.autoResume, 'toggle-config', 'data-key="autoResume"')}</div>
      <div class="settings-divider"></div>
      <div class="settings-row"><div class="left"><div class="title">Уведомления</div><div class="subtitle">Показывать баннер, когда агент завершил ответ</div></div>${toggleButton(config.notificationsEnabled !== false, 'toggle-config', 'data-key="notificationsEnabled"')}</div>
      <div class="settings-divider"></div>
      <div class="settings-row"><div class="left"><div class="title">Картинки в модель</div><div class="subtitle">Отправлять изображения как image_url vision-моделям</div></div>${toggleButton(config.imagesInModel !== false, 'toggle-config', 'data-key="imagesInModel"')}</div>
      <div class="settings-divider"></div>
      <div class="settings-row"><div class="left"><div class="title">Язык</div><div class="subtitle">Применяется к новым элементам интерфейса</div></div>
        <select class="field" id="generalLanguage" style="width:110px"><option value="ru" ${config.language !== 'en' ? 'selected' : ''}>Русский</option><option value="en" ${config.language === 'en' ? 'selected' : ''}>English</option></select>
        <button class="pill small-pill" data-action="save-language">OK</button>
      </div>
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Производительность и интерфейс</span></div>
      <div class="settings-row"><div class="left"><div class="title">LLM-сжатие контекста</div><div class="subtitle">При «Сжать» и ~80% окна использовать модель вместо экстрактивной сводки</div></div>${toggleButton(!!config.llmCompact, 'toggle-config', 'data-key="llmCompact"')}</div>
      <div class="settings-divider"></div>
      <div class="settings-row"><div class="left"><div class="title">Сворачивать в трей</div><div class="subtitle">Закрытие окна скрывает приложение, агент продолжает работу</div></div>${toggleButton(!!config.minimizeToTray, 'toggle-config', 'data-key="minimizeToTray"')}</div>
      <div class="settings-divider"></div>
      <div class="settings-row"><div class="left"><div class="title">Кэш промпта</div><div class="subtitle">Детерминированная сериализация system + tools для кэширования провайдером</div></div>${toggleButton(config.promptCache !== false, 'toggle-config', 'data-key="promptCache"')}</div>
      <div class="settings-divider"></div>
      <div class="settings-field-label">Масштаб интерфейса (90–130%)</div>
      <div class="field-row"><select class="field" id="generalUiScale" style="width:120px">${[90, 100, 110, 120, 130].map((v) => `<option value="${v}" ${Number(config.uiScale || 100) === v ? 'selected' : ''}>${v}%</option>`).join('')}</select><button class="pill small-pill" data-action="save-ui-scale">Применить</button></div>
      <div class="settings-field-label">Лимит шагов агента (1–64)</div>
      <div class="field-row"><input class="field mono" id="generalMaxSteps" value="${escAttr(config.maxToolSteps || 32)}"><button class="pill small-pill" data-action="save-max-steps">Сохранить</button></div>
      <div class="settings-note">Тема: тёмная (фиксированная). При включённом в системе «Уменьшении прозрачности» размытие отключается.</div>
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Дополнительно</span></div>
      <div class="settings-field-label">Контекстное окно (токенов)</div>
      <div class="field-row"><input class="field mono" id="generalContextWindow" value="${escAttr(config.contextWindow || 128000)}"><button class="pill small-pill" data-action="save-context-window">Сохранить</button></div>
      <div class="settings-field-label">Прокси браузера</div>
      <div class="field-row"><input class="field mono" id="generalBrowserProxy" value="${escAttr(config.browserProxy || '')}" placeholder="http://host:port"><button class="pill small-pill" data-action="save-browser-proxy">Сохранить</button></div>
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Удалённое подключение</span><span class="badge ${remote.running ? 'ok' : ''}">${remote.running ? 'запущено' : 'остановлено'}</span></div>
      <div class="settings-note">Локальный HTTP-сервер для отправки сообщений в открытый чат с телефона или другого устройства в локальной сети.</div>
      <div class="field-row" style="flex-wrap:wrap">
        <button class="pill small-pill ${remote.running ? 'warn' : 'accent'}" data-action="${remote.running ? 'remote-stop' : 'remote-start'}">${remote.running ? 'Остановить' : 'Запустить'}</button>
        <button class="pill small-pill" data-action="remote-regenerate">Новый токен</button>
      </div>
      ${remote.error ? `<div class="inline-error">${esc(remote.error)}</div>` : ''}
      ${remote.running ? `
        <div class="settings-note">Адрес: <span class="mono">${esc(remote.address || '')}</span> <button class="mini-btn" data-action="remote-copy-address">${icon('copy', 10)}</button></div>
        <div class="settings-note">Ссылка для подключения: <span class="mono" style="word-break:break-all">${esc(remote.pairURL || '')}</span> <button class="mini-btn" data-action="remote-copy-pair">${icon('copy', 10)}</button></div>
        ${remote.pairURL ? renderQR(remote.pairURL) : ''}
        <div class="field-row" style="margin-top:6px"><input class="field" id="remotePairName" placeholder="Имя устройства"><button class="pill small-pill" data-action="remote-pair">${icon('plus', 11)} Спарить</button></div>
        ${remoteDevices || '<div class="settings-note">Спаренных устройств пока нет.</div>'}
      ` : ''}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Обновления</span><span class="badge">${esc(runtime.appVersion || '0.3.0')}</span></div>
      <div class="settings-row">
        <div class="left"><div class="title">Melon Harness ${esc(runtime.appVersion || '0.3.0')}</div><div class="subtitle">Обновления загружаются из GitHub Releases</div></div>
        <button class="pill small-pill ${hasUpdate ? 'accent' : ''}" data-action="${hasUpdate ? 'install-update' : 'check-updates'}" ${phase.state === 'checking' || phase.state === 'working' ? 'disabled' : ''}>
          ${icon(hasUpdate ? 'download' : 'refresh', 11)} ${hasUpdate ? 'Обновить' : 'Проверить'}
        </button>
      </div>
      ${updateStatus}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Данные и сеть</span></div>
      <div class="settings-note">
        Данные приложения: <span class="mono">${esc(runtime.dataPath || (ui.appInfo && ui.appInfo.home) || '~/.config/melon-harness')}</span><br>
        Вложения: <span class="mono">${esc(runtime.attachmentsPath || '…/media/attachments')}</span><br>
        Резервные копии настроек: ${esc((runtime.backupPaths || ['harness.json.bak']).join(', '))}<br>
        Запросы к модели: <span class="mono">${esc(config.baseURL || 'https://api.melon.su/v1')}</span> (ваш ключ уходит только туда).<br>
        melon.su: вход в аккаунт и каталог плагинов. GitHub Releases: обновления. Телеметрии и аналитики в приложении нет.<br>
        ⚠ Резервная копия содержит <span class="mono">harness.json</span>, <span class="mono">account.json</span> и <span class="mono">mcp.json</span> — в них могут быть API-ключи и токены; не отправляйте архив посторонним.<br>
        Удалённое подключение работает по локальной сети без TLS — включайте только в доверенной сети.
      </div>
      <div class="field-row" style="flex-wrap:wrap;margin-top:6px">
        <button class="pill small-pill" data-action="export-diagnostics">${icon('file', 11)} Экспорт диагностики…</button>
        <button class="pill small-pill" data-action="backup-settings">${icon('save', 11)} Резервная копия…</button>
        <button class="pill small-pill" data-action="restore-backup">${icon('import', 11)} Восстановить…</button>
      </div>
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Система</span></div>
      <div class="settings-note">Платформа: ${esc(runtime.platform || processPlatform())} · ${esc(runtime.arch || '')}<br>Рабочая область: ${esc(runtime.defaultWorkspacePath || '~/Melon Harness')}<br>Ядро: ${esc((runtime.core && runtime.core.installedVersion) || '2.1.0')}</div>
    </div>`;
}

function titleForModel(m, fallback) {
  return typeof m === 'object' && m ? (m.title || m.id || fallback) : fallback;
}

function renderPluginsTabParity() {
  const runtime = state.runtime || {};
  const plugins = runtime.plugins || [];
  const rows = plugins.map((p) => {
    const required = !!p.required;
    return `
      <div class="plugin-row">
        <span class="plugin-icon">${icon(pluginIcon(p.icon), 13)}</span>
        <div class="plugin-text">
          <div class="plugin-name">${esc(p.title)} ${required ? '<span class="badge">базовый</span>' : ''}</div>
          <div class="plugin-desc">${esc(p.caption || '')}</div>
          <div class="plugin-tools">${esc((p.tools || []).slice(0, 10).join(', '))}${(p.tools || []).length > 10 ? ' …' : ''}</div>
        </div>
        ${toggleButton(p.enabled, 'plugin-toggle', `data-id="${escAttr(p.id)}"`, required)}
      </div>`;
  }).join('');
  const skills = runtime.skills || [];
  const bundles = (runtime.bundles || []).filter((b) => !b.builtin);
  const bundleRows = bundles.map((b) => `<div class="plugin-row">
      <span class="plugin-icon">${icon('shippingbox', 13)}</span>
      <div class="plugin-text"><div class="plugin-name">${esc(b.title || b.id)} <span class="badge">v${esc(b.version || '?')}</span>${b.enabled === false ? ' <span class="badge">выкл</span>' : ''}</div><div class="plugin-desc">${esc(b.valid ? (b.description || '') : b.error || 'повреждён')}</div><div class="plugin-tools">MCP: ${esc((b.mcpServers || []).map((s) => s.id).join(', ') || '—')}</div></div>
      ${toggleButton(b.enabled !== false, 'bundle-toggle', `data-id="${escAttr(b.id)}" data-enabled="${b.enabled !== false ? '1' : '0'}"`, !b.valid)}
      <button class="pill small-pill" data-action="bundle-remove" data-id="${escAttr(b.id)}">${icon('trash', 11)}</button>
    </div>`).join('');
  return `
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Возможности</span><span class="badge">${plugins.filter((p) => p.enabled).length} из ${plugins.length}</span></div>
      ${rows}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Бандлы</span><span class="badge">${bundles.length}</span></div>
      <div class="settings-note">Бандл — папка или ZIP с bundle.json и MCP-серверами. Серверы доступны в инструментах MCP.</div>
      <div class="field-row" style="flex-wrap:wrap">
        <button class="pill small-pill" data-action="bundle-install-folder">${icon('folderPlus', 11)} Из папки</button>
        <button class="pill small-pill" data-action="bundle-install-zip">${icon('import', 11)} Из ZIP</button>
      </div>
      <div class="field-row" style="margin-top:4px"><input class="field mono" id="bundleURL" value="${escAttr(ui.bundleURL || '')}" placeholder="https://github.com/owner/repo или https://…/bundle.zip"><button class="pill small-pill" data-action="bundle-install-url">Установить</button></div>
      ${bundleRows || '<div class="settings-note">Бандлы не установлены.</div>'}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Навыки</span><span class="badge">${skills.length}</span></div>
      <div class="field-row" style="flex-wrap:wrap">
        <button class="pill small-pill" data-action="skill-install-folder">${icon('folderPlus', 11)} Из папки</button>
        <button class="pill small-pill" data-action="skill-install-zip">${icon('import', 11)} Из ZIP</button>
      </div>
      ${skills.length ? skills.map((s) => `<div class="skill-row"><span class="plugin-icon">${icon('book', 12)}</span><div class="plugin-text"><div class="plugin-name">${esc(s.name)}</div><div class="plugin-desc">${esc(s.description || '')}</div></div></div>`).join('') : '<div class="settings-note">Навыков пока нет. Установите папку или ZIP с SKILL.md либо положите папку в skills/ проекта.</div>'}
    </div>`;
}

function renderProvidersTabParity() {
  const data = state.data;
  const providers = data.config.providers || [];
  const editor = ui.providerEditor;
  const rows = providers.map((p) => `
    <div class="provider-row">
      <span class="plugin-icon">${icon('network', 13)}</span>
      <div class="plugin-text">
        <div class="plugin-name">${esc(p.name)} ${p.enabled === false ? '<span class="badge">выкл</span>' : ''}</div>
        <div class="plugin-desc">${esc(p.baseURL)} · моделей: ${(p.models || []).length}</div>
      </div>
      <button class="pill small-pill" data-action="provider-edit" data-id="${escAttr(p.id)}">${icon('pencil', 11)}</button>
      <button class="pill small-pill" data-action="provider-delete" data-id="${escAttr(p.id)}">${icon('trash', 11)}</button>
    </div>`).join('');
  const existing = editor && editor.id ? providers.find((p) => p.id === editor.id) : null;
  const modelOptions = (existing && existing.modelOptions) || {};
  const modelLines = (editor && editor.modelsText || '').split(/[\n,]+/).map((s) => s.trim()).filter(Boolean);
  const modelOptionRows = modelLines.map((modelID) => {
    const opt = modelOptions[modelID] || {};
    return `<div class="settings-row" style="align-items:flex-start">
      <div class="left" style="min-width:0"><div class="title mono" style="font-family:var(--mono);font-size:12px;word-break:break-all">${esc(modelID)}</div></div>
      <div class="field-row" style="flex-wrap:wrap;justify-content:flex-end">
        <input class="field mono" style="width:88px" data-model-opt="contextWindow" data-model="${escAttr(modelID)}" value="${escAttr(opt.contextWindow || '')}" placeholder="вход">
        <input class="field mono" style="width:82px" data-model-opt="maxOutputTokens" data-model="${escAttr(modelID)}" value="${escAttr(opt.maxOutputTokens || '')}" placeholder="выход">
        <select class="field" data-model-opt="reasoningEffort" data-model="${escAttr(modelID)}" style="width:96px">
          <option value="" ${!opt.reasoningEffort ? 'selected' : ''}>effort</option>
          <option value="low" ${opt.reasoningEffort === 'low' ? 'selected' : ''}>Low</option>
          <option value="medium" ${opt.reasoningEffort === 'medium' ? 'selected' : ''}>Medium</option>
          <option value="high" ${opt.reasoningEffort === 'high' ? 'selected' : ''}>High</option>
        </select>
      </div>
    </div>`;
  }).join('');
  const editorHTML = editor ? `
    <div class="editor-card">
      <div class="editor-card-head">${icon('network', 13)} ${editor.id ? 'Изменить провайдера' : 'Новый провайдер'}<span class="spacer"></span><button class="panel-tab" data-action="provider-cancel">${icon('x', 12)}</button></div>
      <div><div class="settings-field-label">Название</div><input class="field" id="providerName" value="${escAttr(editor.name || '')}" placeholder="Например, OpenRouter"></div>
      <div><div class="settings-field-label">Base URL</div><input class="field mono" id="providerBaseURL" value="${escAttr(editor.baseURL || '')}" placeholder="https://openrouter.ai/api/v1"></div>
      <div><div class="settings-field-label">API-ключ</div><input class="field mono" id="providerApiKey" type="password" value="${escAttr(editor.apiKey || '')}" placeholder="sk-…"></div>
      <div>
        <div class="settings-field-label"><span>Модели (по одной в строке)</span><button class="icon-btn-mini" data-action="provider-fetch-models" title="Загрузить модели с сервера">${icon('refresh', 12)}</button></div>
        <textarea class="field mono" id="providerModels" rows="4" spellcheck="false">${esc(editor.modelsText || '')}</textarea>
        ${ui.providerFetch && ui.providerFetch.message ? `<div class="${ui.providerFetch.ok ? 'inline-ok' : 'inline-error'}">${esc(ui.providerFetch.message)}</div>` : ''}
        ${modelOptionRows ? `<div class="settings-note">Лимиты и reasoning effort для моделей (необязательно)</div>${modelOptionRows}` : ''}
      </div>
      <div class="settings-row"><div class="left"><div class="title">Включён</div></div>${toggleButton(editor.enabled !== false, 'provider-editor-toggle')}</div>
      <div class="field-row"><button class="pill small-pill accent" data-action="provider-save">${icon('check', 11)} Сохранить</button><button class="pill small-pill" data-action="provider-cancel">Отмена</button></div>
    </div>` : '';
  return `
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Пользовательские провайдеры</span><span class="spacer" style="flex:1"></span><button class="pill small-pill accent" data-action="provider-add">${icon('plus', 11)} Добавить</button></div>
      ${rows || '<div class="settings-note">Провайдеров пока нет. Добавьте любой OpenAI-совместимый шлюз: Base URL, ключ и модели.</div>'}
      ${editorHTML}
    </div>
    <div class="settings-note">Melon API всегда остаётся доступным: выбор модели провайдера не отключает ключ Melon API и другие шлюзы.</div>`;
}

function collectProviderModelOptions() {
  const options = {};
  for (const input of document.querySelectorAll('[data-model-opt]')) {
    const modelID = input.dataset.model;
    const key = input.dataset.modelOpt;
    options[modelID] = options[modelID] || {};
    const value = input.value.trim();
    if (key === 'reasoningEffort') { if (value) options[modelID].reasoningEffort = value; }
    else if (value) {
      const n = Number(value);
      if (Number.isFinite(n) && n > 0) options[modelID][key] = Math.trunc(n);
    }
  }
  return options;
}

function renderAllParity() {
  window.__origRenderAll();
  renderContextExtras();
}

function renderMcpTabParity() {
  const runtime = state.runtime || {};
  const servers = runtime.mcpServers || [];
  const presets = runtime.mcpPresets || ui.mcpPresets || [];
  const presetRows = presets.map((preset) => {
    const exists = servers.some((s) => s.id === preset.id);
    const cmd = preset.url || ([preset.command].concat(preset.arguments || []).join(' '));
    return `
      <div class="preset-row">
        <span class="plugin-icon">${icon(preset.url ? 'globe' : 'terminal', 12)}</span>
        <div class="plugin-text">
          <div class="plugin-name">${esc(preset.title)}</div>
          <div class="plugin-desc">${esc(preset.subtitle || '')}</div>
          <div class="plugin-tools">${esc(cmd)}</div>
        </div>
        ${exists ? '<span class="badge ok">Добавлен</span>' : `<button class="pill small-pill" data-action="mcp-add-preset" data-id="${escAttr(preset.id)}">${icon('plus', 11)} Добавить</button>`}
      </div>`;
  }).join('');
  const serverRows = servers.map((s) => `
    <div class="mcp-row">
      <span class="plugin-icon">${icon(s.url ? 'globe' : 'terminal', 12)}</span>
      <div class="plugin-text">
        <div class="plugin-name">${esc(s.name || s.id)} ${s.readOnly ? '<span class="badge">бандл</span>' : ''} ${s.enabled ? '' : '<span class="badge">выкл</span>'}</div>
        <div class="plugin-desc mono" style="font-family:var(--mono);font-size:12px">${esc(s.url || ([s.command].concat(s.arguments || []).join(' ')))}</div>
      </div>
      ${s.readOnly ? '' : `<button class="pill small-pill" data-action="mcp-edit" data-id="${escAttr(s.id)}">${icon('pencil', 11)}</button><button class="pill small-pill" data-action="mcp-delete" data-id="${escAttr(s.id)}">${icon('trash', 11)}</button>`}
    </div>`).join('');
  const editor = ui.mcpEditor;
  const existing = editor && editor.originalId ? servers.find((s) => s.id === editor.originalId) : null;
  const oauth = (existing && existing.oauth) || {};
  const editorHTML = editor ? `
    <div class="editor-card">
      <div class="editor-card-head">${icon('network', 13)} ${editor.originalId ? 'Изменить MCP-сервер' : 'Новый MCP-сервер'}<span class="spacer"></span><button class="panel-tab" data-action="mcp-cancel">${icon('x', 12)}</button></div>
      <div><div class="settings-field-label">ID</div><input class="field mono" id="mcpId" value="${escAttr(editor.id || '')}" placeholder="filesystem" ${editor.originalId ? 'disabled' : ''}></div>
      <div><div class="settings-field-label">Название</div><input class="field" id="mcpName" value="${escAttr(editor.name || '')}" placeholder="Filesystem MCP"></div>
      <div><div class="settings-field-label">URL (HTTP)</div><input class="field mono" id="mcpUrl" value="${escAttr(editor.url || '')}" placeholder="https://example.com/mcp"></div>
      <div><div class="settings-field-label">Команда (stdio)</div><input class="field mono" id="mcpCommand" value="${escAttr(editor.command || '')}" placeholder="npx"></div>
      <div><div class="settings-field-label">Аргументы (по одному в строке)</div><textarea class="field mono" id="mcpArgs" rows="3" spellcheck="false">${esc(editor.argumentsText || '')}</textarea></div>
      <div><div class="settings-field-label">Переменные окружения (KEY=VALUE)</div><textarea class="field mono" id="mcpEnv" rows="3" spellcheck="false">${esc(editor.environmentText || '')}</textarea></div>
      <div><div class="settings-field-label">Рабочая папка</div><input class="field mono" id="mcpCwd" value="${escAttr(editor.cwd || '')}" placeholder="~/projects/server"></div>
      <div><div class="settings-field-label">Токен Bearer</div><input class="field mono" id="mcpToken" type="password" value="${escAttr(editor.token || '')}"></div>
      <div class="settings-field-label">OAuth client_credentials (необязательно)</div>
      <input class="field mono" id="mcpOauthTokenURL" value="${escAttr(oauth.token_url || '')}" placeholder="https://auth.example.com/oauth/token">
      <div class="field-row" style="margin-top:4px"><input class="field mono" id="mcpOauthClientID" value="${escAttr(oauth.client_id || '')}" placeholder="client_id"><input class="field mono" id="mcpOauthClientSecret" type="password" value="${escAttr(oauth.client_secret || '')}" placeholder="client_secret"></div>
      <input class="field mono" id="mcpOauthScope" value="${escAttr(oauth.scope || '')}" placeholder="scope" style="margin-top:4px">
      <div class="settings-row"><div class="left"><div class="title">Включён</div></div>${toggleButton(editor.enabled !== false, 'mcp-editor-toggle')}</div>
      <div class="field-row"><button class="pill small-pill accent" data-action="mcp-save">${icon('check', 11)} Сохранить</button><button class="pill small-pill" data-action="mcp-cancel">Отмена</button></div>
    </div>` : '';
  return `
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Коннекторы</span><span class="badge">${presets.length} готовых</span></div>
      ${presetRows || '<div class="settings-note">Каталог коннекторов пуст.</div>'}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Импорт конфигураций</span><span class="badge">Codex · Claude</span></div>
      <div class="settings-note">Перенесите MCP-серверы из ~/.codex/config.toml и ~/.claude.json. Серверы с теми же ID пропускаются.</div>
      <div class="field-row" style="flex-wrap:wrap">
        <button class="pill small-pill" data-action="mcp-import-codex">${icon('import', 11)} Из Codex</button>
        <button class="pill small-pill" data-action="mcp-import-claude">${icon('import', 11)} Из Claude</button>
      </div>
      ${ui.mcpMessage ? `<div class="${ui.mcpError ? 'inline-error' : 'inline-ok'}">${esc(ui.mcpMessage)}</div>` : ''}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Серверы</span><span class="badge">${servers.length}</span><span class="spacer" style="flex:1"></span><button class="pill small-pill accent" data-action="mcp-add">${icon('plus', 11)} Добавить</button></div>
      ${serverRows || '<div class="settings-note">MCP-серверы не настроены. Добавьте коннектор или свой сервер.</div>'}
      ${editorHTML}
    </div>`;
}

async function saveMcpFromEditor() {
  const editor = ui.mcpEditor;
  if (!editor) return;
  const get = (id) => document.getElementById(id);
  const id = (get('mcpId') ? get('mcpId').value : editor.id || '').trim();
  const name = (get('mcpName') ? get('mcpName').value : editor.name || '').trim();
  const url = (get('mcpUrl') ? get('mcpUrl').value : editor.url || '').trim();
  const command = (get('mcpCommand') ? get('mcpCommand').value : editor.command || '').trim();
  const argumentsList = ((get('mcpArgs') ? get('mcpArgs').value : editor.argumentsText || '')).split(/\r?\n/).map((s) => s.trim()).filter(Boolean);
  const environment = {};
  const envText = get('mcpEnv') ? get('mcpEnv').value : editor.environmentText || '';
  for (const line of envText.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    const eq = trimmed.indexOf('=');
    const key = eq > 0 ? trimmed.slice(0, eq).trim() : '';
    if (!key || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) { showToast('Переменные окружения должны быть KEY=VALUE (латиница, цифры, _): ' + trimmed, 'error'); return; }
    environment[key] = trimmed.slice(eq + 1).trim();
  }
  const cwd = (get('mcpCwd') ? get('mcpCwd').value : editor.cwd || '').trim();
  const token = (get('mcpToken') ? get('mcpToken').value : editor.token || '').trim();
  const oauthTokenURL = (get('mcpOauthTokenURL') ? get('mcpOauthTokenURL').value : '').trim();
  const oauth = oauthTokenURL ? {
    token_url: oauthTokenURL,
    client_id: (get('mcpOauthClientID') ? get('mcpOauthClientID').value : '').trim(),
    client_secret: get('mcpOauthClientSecret') ? get('mcpOauthClientSecret').value : '',
    scope: (get('mcpOauthScope') ? get('mcpOauthScope').value : '').trim() || null
  } : null;
  const server = {
    id, name, url, command, arguments: argumentsList, environment: Object.keys(environment).length ? environment : null,
    cwd, token, oauth, enabled: editor.enabled !== false
  };
  if (editor.originalId && editor.originalId !== server.id) await call('mcp:delete', editor.originalId);
  await call('mcp:save', server);
  ui.mcpEditor = null;
  showToast(`MCP-сервер «${server.name || server.id}» сохранён`, 'success');
  renderAll();
  renderOverlays();
}

function renderSettingsTabParity(tab) {
  if (tab === 'account') return wrapSettingsPanels(renderAccountTab());
  if (tab === 'general') return wrapSettingsPanels(renderGeneralTabParity());
  if (tab === 'providers') return wrapSettingsPanels(renderProvidersTabParity());
  if (tab === 'plugins') return wrapSettingsPanels(renderPluginsTabParity());
  if (tab === 'mcp') return wrapSettingsPanels(renderMcpTabParity());
  return '';
}

function renderPlusMenuParity() {
  const pos = ui.plusPos || { left: 300, bottom: 150 };
  const thread = activeThreadOrNull();
  const chatMode = !!(thread && thread.chatMode);
  return `
    <div class="floating-menu" style="left:${Math.max(8, pos.left)}px; bottom:${Math.max(8, pos.bottom)}px; width:290px" data-menu="plus">
      <button class="menu-item" data-action="plus-parity" data-kind="photo"><span class="ico">${icon('image', 13)}</span><span class="text">Фото<span class="sub">Изображения из файлов</span></span></button>
      <button class="menu-item" data-action="plus-parity" data-kind="file"><span class="ico">${icon('file', 13)}</span><span class="text">Файл<span class="sub">Текст файла попадёт в сообщение</span></span></button>
      <button class="menu-item" data-action="voice-toggle"><span class="ico">${icon('mic', 13)}</span><span class="text">${ui.voiceListening ? 'Остановить голосовой ввод' : 'Голосовой ввод'}<span class="sub">Речь в черновик (ru-RU)</span></span></button>
      <button class="menu-item" data-action="toggle-chat-mode"><span class="ico">${icon('message', 13)}</span><span class="text">${chatMode ? 'Режим агента' : 'Режим чата'}<span class="sub">Без вызова инструментов</span></span></button>
      <button class="menu-item" data-action="side-chat"><span class="ico">${icon('panelSession', 13)}</span><span class="text">Боковой чат<span class="sub">Ответвление в правой панели</span></span></button>
      <button class="menu-item" data-action="plus-parity" data-kind="import-deepseek"><span class="ico">${icon('import', 13)}</span><span class="text">Импорт DeepSeek…<span class="sub">Диалоги из JSON-экспорта</span></span></button>
      <div class="menu-divider"></div>
      <button class="menu-item" data-action="plus-parity" data-kind="project"><span class="ico">${icon('folder', 13)}</span><span class="text">Открыть проект…</span></button>
      <button class="menu-item" data-action="plus-parity" data-kind="new-chat"><span class="ico">${icon('pencil', 13)}</span><span class="text">Новый чат</span></button>
      <div class="menu-divider"></div>
      <button class="menu-item" data-action="test-connection"><span class="ico">${icon('sparkles', 13)}</span><span class="text">Проверить Melon API</span></button>
      <button class="menu-item" data-action="open-settings"><span class="ico">${icon('key', 13)}</span><span class="text">Настройки Melon API…</span></button>
      <div class="menu-divider"></div>
      <button class="menu-item danger" data-action="plus-parity" data-kind="clear-dialog"><span class="ico">${icon('trash', 13)}</span><span class="text">Очистить диалог</span></button>
    </div>`;
}

function renderInlineMarkdownParity(text) {
  return renderInlineMarkdownWithLinks(text, true);
}

function renderComposerParityWrapper() {
  window.__origRenderComposer();
  renderContextExtras();
}

function applyStateParity(next) {
  if (!next) return;
  if (ui.subagentID && !(next.subagentRuns || []).some((r) => r.id === ui.subagentID)) ui.subagentID = null;
  if (ui.document && next.selectedThreadID && ui.document.path) {
    // keep document open when switching panels; it belongs to workspace
  }
  if (state.runtime && state.runtime.loginRequired === false) ui.loginDismissed = true;
}

async function executeCommand(command, payload = {}) {
  const thread = activeThreadOrNull();
  if (command === 'command-palette') { openCommandPalette(); return; }
  if (command === 'open-settings') { ui.settingsOpen = true; ui.settingsTab = 'general'; renderOverlays(); return; }
  if (command === 'new-chat') { await saveDraftNow(); await call('thread:new', null); ui.rightPanel = null; renderAll(); focusComposer(); return; }
  if (command === 'open-project') { const p = await call('project:add-dialog'); if (p) showToast(`Проект «${p.name}» открыт`, 'success'); return; }
  if (command === 'import-deepseek') { const res = await call('thread:import-deepseek'); if (res && res.count) showToast(`Импортировано чатов: ${res.count}`, 'success'); renderAll(); return; }
  if (command === 'import-chat') { const id = await call('thread:import'); if (id) { ui.rightPanel = null; renderAll(); showToast('Чат импортирован', 'success'); } return; }
  if (command === 'export-chat') { if (thread) { const saved = await call('thread:export', thread.id); if (saved) showToast('Чат экспортирован', 'success'); } return; }
  if (command === 'toggle-sidebar') { ui.sidebarVisible = !ui.sidebarVisible; renderAll(); return; }
  if (command === 'panel') { await openRightPanel(payload.panel === 'chat' ? null : payload.panel); return; }
  if (command === 'send-message') { await sendComposer(); return; }
  if (command === 'stop-agent') { if (thread) await call('chat:stop', thread.id); return; }
  if (command === 'toggle-unread') { if (thread) await call('thread:toggle-unread', thread.id); return; }
  if (command === 'toggle-chat-mode') { if (thread) await call('thread:toggle-chat-mode', thread.id); return; }
  if (command === 'voice-input') { startVoiceInput(); return; }
  if (command === 'speak-last') { speakText(lastAssistantText(thread)); return; }
  if (command === 'stop-speaking') { try { window.speechSynthesis.cancel(); } catch {} return; }
  if (command === 'side-chat') { await call('thread:side', thread ? thread.id : null); renderAll(); return; }
  if (command === 'compact-context') { if (thread) { const res = await call('thread:compact', thread.id); showToast(res && res.compacted ? 'Контекст сжат' : (res && res.message) || 'Нечего сжимать', res && res.compacted ? 'success' : 'info'); } return; }
  if (command === 'clear-dialog') { if (thread) showConfirmModal({ title: 'Очистить диалог?', message: 'Сообщения, задачи, цель и очередь этого чата будут удалены.', confirmLabel: 'Очистить', onConfirm: async () => { await call('thread:clear', thread.id); showToast('Диалог очищен', 'info'); } }); return; }
  if (command === 'archive-chat') { if (thread) { await call('thread:archive', { id: thread.id, archived: true }); showToast('Чат архивирован', 'info'); } return; }
  if (command === 'delete-chat') { if (thread) showConfirmModal({ title: 'Удалить чат?', message: `Чат «${thread.title}» будет удалён.`, confirmLabel: 'Удалить', onConfirm: async () => { await call('thread:delete', thread.id); showToast('Чат удалён', 'info'); } }); return; }
  if (command === 'test-connection') { try { const res = await call('connection:test'); showToast(res.message, res.ok ? 'success' : 'error'); } catch (error) { showToast(error.message, 'error'); } return; }
  if (command === 'export-diagnostics') { const saved = await call('system:export-diagnostics'); if (saved) showToast('Диагностика сохранена: ' + saved, 'success'); return; }
  if (command === 'backup-settings') {
    showPromptModal({
      title: 'Резервная копия настроек',
      message: 'Пароль для шифрования (необязательно). Пустой пароль — обычный ZIP. В копии есть ключи и токены.',
      input: true,
      placeholder: 'Пароль (необязательно)',
      confirmLabel: 'Сохранить',
      onSubmit: async (password) => {
        const saved = await call('system:backup', String(password || ''));
        if (saved) showToast('Резервная копия сохранена: ' + saved, 'success');
      }
    });
    return;
  }
  if (command === 'restore-backup') {
    showPromptModal({
      title: 'Восстановить из копии',
      message: 'Если архив зашифрован, введите пароль. Затем выберите файл.',
      input: true,
      placeholder: 'Пароль (если нужен)',
      confirmLabel: 'Выбрать файл',
      onSubmit: async (password) => {
        const res = await call('system:restore', String(password || ''));
        if (res) { ui.rightPanel = null; renderAll(); showToast('Настройки восстановлены', 'success'); }
      }
    });
    return;
  }
  if (command === 'hotkeys') {
    showPromptModal({
      title: 'Горячие клавиши',
      input: false,
      confirmLabel: 'Закрыть',
      message: 'Ctrl/Cmd+K — командная палитра\nCtrl/Cmd+N — новый чат\nCtrl/Cmd+, — настройки\nCtrl/Cmd+Shift+O — открыть проект\nCtrl/Cmd+F — поиск в чате (или в файле)\nCtrl/Cmd+S — сохранить файл\nCtrl/Cmd+Enter — отправить сообщение\nCtrl/Cmd+. — остановить агента\nCtrl/Cmd+0 — история\nCtrl/Cmd+1…5 — панели\nCtrl/Cmd+Z / Shift+Ctrl/Cmd+Z — отменить/повторить\nEsc — закрыть окно/палитру/поиск',
      onSubmit: () => {}
    });
    return;
  }
  if (command === 'open-url') { if (payload.url) await call('shell:open-external', payload.url); return; }
  if (command === 'open-model-picker') { ui.modelPickerOpen = true; ui.plusOpen = false; ui.accessOpen = false; renderOverlays(); if (typeof loadMelonModelsForPicker === 'function') loadMelonModelsForPicker(); return; }
  if (command === 'check-updates') { const res = await call('update:check', true); ui.updatePhase = res.phase || { state: 'idle' }; renderAll(); }
}

function startVoiceInput() {
  const Ctor = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (!Ctor) { showToast('Голосовой ввод недоступен в системе', 'info'); return; }
  if (ui.voiceListening && ui.recognition) {
    try { ui.recognition.stop(); } catch {}
    ui.voiceListening = false;
    renderComposer();
    return;
  }
  const recognition = new Ctor();
  recognition.lang = 'ru-RU';
  recognition.interimResults = false;
  recognition.continuous = false;
  recognition.onresult = (event) => {
    const text = Array.from(event.results || []).map((r) => r[0] && r[0].transcript || '').join(' ').trim();
    if (!text) return;
    const input = document.getElementById('composerInput');
    const base = (input ? input.value : ui.composerDraft).trim();
    ui.composerDraft = base ? base + ' ' + text : text;
    if (input) input.value = ui.composerDraft;
    else syncComposerValue();
    autoResizeComposer();
    updateSendButtonOnly();
    showToast('Голосовой ввод вставлен в черновик', 'success');
  };
  recognition.onerror = (event) => {
    ui.voiceListening = false;
    renderComposer();
    showToast('Голосовой ввод: ' + (event.error || 'ошибка'), 'error');
  };
  recognition.onend = () => {
    ui.voiceListening = false;
    if (ui.recognition === recognition) ui.recognition = null;
    renderComposer();
  };
  ui.recognition = recognition;
  ui.voiceListening = true;
  try { recognition.start(); renderComposer(); } catch (error) { ui.voiceListening = false; showToast(error.message || String(error), 'error'); renderComposer(); }
}

async function parityAction(action, target, event) {
  const thread = activeThreadOrNull();
  const data = requireState();
  switch (action) {
    case 'limits-open': ui.limitsOpen = true; renderOverlays(); break;
    case 'limits-close': ui.limitsOpen = false; renderOverlays(); break;
    case 'limits-plan-toggle': await call('config:update', { planMode: !(data.config.planMode) }); renderAll(); break;
    case 'limits-compact': {
      if (!thread) break;
      const res = await call('thread:compact', thread.id);
      showToast(res && res.compacted ? 'Контекст сжат: в запрос идут сводка и последний ход' : (res && res.message) || 'Нечего сжимать', res && res.compacted ? 'success' : 'info');
      renderAll(); renderOverlays();
      break;
    }
    case 'limits-checkin':
      try { await call('account:checkin'); showToast('Чек Ин выполнен', 'success'); } catch (error) { showToast(error.message, 'error'); }
      renderAll(); renderOverlays();
      break;
    case 'queue-toggle': ui.queueExpanded = !ui.queueExpanded; renderQueueCard(); break;
    case 'queue-remove': if (thread) { await call('chat:queue-remove', { threadID: thread.id, id: target.dataset.id }); renderAll(); } break;
    case 'queue-edit': {
      if (!thread) break;
      const item = (thread.queue || []).find((q) => q.id === target.dataset.id);
      if (!item) break;
      ui.composerDraft = item.text || '';
      ui.attachments = Array.isArray(item.attachments) ? item.attachments.map((a) => ({ ...a })) : [];
      const input = document.getElementById('composerInput');
      if (input) { input.value = ui.composerDraft; autoResizeComposer(); }
      await call('chat:queue-remove', { threadID: thread.id, id: item.id });
      renderAll();
      if (input) input.value = ui.composerDraft;
      focusComposer();
      scheduleDraftSave();
      showToast('Сообщение возвращено в поле ввода', 'info');
      break;
    }
    case 'goal-complete':
      if (thread) { await call('thread:update', { id: thread.id, patch: { goalDone: true } }); showToast('Цель выполнена', 'success'); renderAll(); }
      break;
    case 'goal-clear':
      if (thread) { await call('thread:update', { id: thread.id, patch: { goal: null, goalDone: false } }); renderAll(); }
      break;
    case 'plan-approve': {
      if (!thread) break;
      await call('thread:update', { id: thread.id, patch: { planApproved: true } });
      showToast('План утверждён — выполняю', 'success');
      if (!isAgentRunning(thread.id)) {
        ui.composerDraft = 'План утверждён — выполни его.';
        const input = document.getElementById('composerInput');
        if (input) input.value = ui.composerDraft;
        await sendComposer();
      } else renderAll();
      break;
    }
    case 'run-start': {
      const input = document.getElementById('runCommandInput');
      const command = input ? input.value.trim() : '';
      try {
        const previous = (state.runtime && state.runtime.run) || {};
        const status = await call('run:start', { command });
        if (state.runtime) {
          const merged = { ...previous, ...status };
          if ((previous.output || '').length > (status.output || '').length) merged.output = previous.output;
          if (previous.detectedURL && !merged.detectedURL) merged.detectedURL = previous.detectedURL;
          state.runtime.run = merged;
        }
        renderAll();
        if (ui.rightPanel === 'terminal') renderRightPanel(true);
      } catch (error) { showToast(error.message, 'error'); }
      break;
    }
    case 'run-stop':
      try {
        const previous = (state.runtime && state.runtime.run) || {};
        const status = await call('run:stop');
        if (state.runtime) {
          const merged = { ...previous, ...status };
          if ((previous.output || '').length > (status.output || '').length) merged.output = previous.output;
          if (previous.detectedURL && !merged.detectedURL) merged.detectedURL = previous.detectedURL;
          state.runtime.run = merged;
        }
        renderAll();
        if (ui.rightPanel === 'terminal') renderRightPanel(true);
      } catch (error) { showToast(error.message, 'error'); }
      break;
    case 'run-open-url': if (target.dataset.url) await call('shell:open-external', target.dataset.url); break;
    case 'bundle-toggle':
      try { await call('bundle:toggle', { id: target.dataset.id, enabled: target.dataset.enabled !== '1' }); renderAll(); renderOverlays(); } catch (error) { showToast(error.message, 'error'); }
      break;
    case 'export-diagnostics': await executeCommand('export-diagnostics'); break;
    case 'backup-settings': await executeCommand('backup-settings'); break;
    case 'restore-backup': await executeCommand('restore-backup'); break;
    case 'open-doc': await openDocument(target.dataset.path, target.dataset.line ? Number(target.dataset.line) : null); break;
    case 'doc-open-external': if (ui.document) await call('shell:open-path', joinWorkspacePath(ui.document.path)); break;
    case 'doc-reveal': if (ui.document) await call('shell:show-item', joinWorkspacePath(ui.document.path)); break;
    case 'doc-copy-path': if (ui.document) await copyText(ui.document.path, 'Путь скопирован'); break;
    case 'open-subagents': ui.rightPanel = 'session'; renderAll(); break;
    case 'open-session': ui.rightPanel = 'session'; renderAll(); break;
    case 'open-project-details': ui.rightPanel = 'project'; renderAll(); break;
    case 'session-open-subagent': ui.subagentID = target.dataset.id; ui.rightPanel = 'subagent'; renderAll(); break;
    case 'session-side-chat': await call('thread:side', thread ? thread.id : null); renderAll(); break;
    case 'session-compact': if (thread) { const res = await call('thread:compact', thread.id); showToast(res && res.compacted ? 'Контекст сжат' : (res && res.message) || 'Нечего сжимать', 'info'); renderAll(); } break;
    case 'session-clear': if (thread) showConfirmModal({ title: 'Очистить диалог?', message: 'Сообщения, задачи, цель и очередь этого чата будут удалены.', confirmLabel: 'Очистить', onConfirm: async () => { await call('thread:clear', thread.id); renderAll(); } }); break;
    case 'session-export': if (thread) { const saved = await call('thread:export', thread.id); if (saved) showToast('Чат экспортирован', 'success'); } break;
    case 'side-chat': await call('thread:side', thread ? thread.id : null); renderAll(); break;
    case 'subagent-send': {
      const input = document.getElementById('subagentInput');
      const text = input ? input.value.trim() : '';
      if (!text) break;
      await call('subagent:send', { agent: target.dataset.id, message: text });
      if (input) input.value = '';
      showToast('Сообщение доставлено субагенту', 'success');
      renderRightPanel(true);
      break;
    }
    case 'subagent-interrupt': await call('subagent:interrupt', { agent: target.dataset.id }); showToast('Субагенту отправлена просьба остановиться', 'info'); renderAll(); break;
    case 'file-rename': {
      const file = ui.files.file;
      if (!file) break;
      const current = String(file.path.split('/').pop() || '');
      showPromptModal({ title: 'Переименовать', value: current, confirmLabel: 'Переименовать', onSubmit: async (value) => {
        const name = String(value || '').trim();
        if (!name || name === current) return;
        const parent = file.path.split('/').slice(0, -1).join('/');
        const res = await call('file:rename', { path: file.path, name });
        ui.files.file = null;
        await loadDirectory(parent);
        renderRightPanel(true);
        showToast('Переименовано: ' + (res && res.path || name), 'success');
      } });
      break;
    }
    case 'git-init':
      try { await call('git:init'); showToast('Git-репозиторий создан', 'success'); await loadChanges(); renderRightPanel(true); } catch (error) { showToast(error.message, 'error'); }
      break;
    case 'change-open-file': {
      const path = target.dataset.path;
      if (!path) break;
      ui.rightPanel = 'files';
      renderAll();
      await openFile(path);
      break;
    }
    case 'open-pr-url': if (target.dataset.url) await call('shell:open-external', target.dataset.url); break;
    case 'terminal-switch': {
      const id = target.dataset.id;
      if (!id || (ui.terminal && ui.terminal.id === id)) break;
      const output = await call('terminal:read', id);
      ui.terminal = { id, output, loading: false };
      renderRightPanel(true);
      break;
    }
    case 'stop-agent': if (thread) await call('chat:stop', thread.id); break;
    case 'voice-toggle': startVoiceInput(); break;
    case 'open-project': await executeCommand('open-project'); break;
    case 'import-deepseek': await executeCommand('import-deepseek'); break;
    case 'export-chat': await executeCommand('export-chat'); break;
    case 'delete-general-key':
      await call('config:update', { apiKey: '' });
      ui.connectionMessage = 'API-ключ удалён'; ui.connectionOK = true;
      renderAll(); renderOverlays();
      break;
    case 'save-subagent-model': {
      const input = document.getElementById('generalSubagentModel');
      const value = input ? input.value : '';
      if (value.startsWith('provider:')) {
        const parts = value.split(':');
        await call('config:update', { subagentProviderID: parts[1], subagentModel: parts.slice(2).join(':') });
      } else if (value.startsWith('melon:')) {
        await call('config:update', { subagentProviderID: null, subagentModel: value.slice('melon:'.length) });
      } else {
        await call('config:update', { subagentProviderID: null, subagentModel: value });
      }
      showToast('Модель субагентов сохранена', 'success');
      renderAll(); renderOverlays();
      break;
    }
    case 'save-language': {
      const select = document.getElementById('generalLanguage');
      await call('config:update', { language: select ? select.value : 'ru' });
      showToast('Язык сохранён', 'success');
      break;
    }
    case 'save-context-window': {
      const input = document.getElementById('generalContextWindow');
      try { await call('config:update', { contextWindow: Number(input ? input.value : 0) }); showToast('Контекстное окно сохранено', 'success'); renderAll(); renderOverlays(); } catch (error) { showToast(error.message, 'error'); }
      break;
    }
    case 'save-browser-proxy': {
      const input = document.getElementById('generalBrowserProxy');
      await call('config:update', { browserProxy: input ? input.value.trim() : '' });
      showToast('Прокси сохранён', 'success');
      break;
    }
    case 'remote-start': {
      const status = await call('remote:start');
      if (status && status.running) showToast('Удалённое подключение запущено', 'success');
      else showToast((status && status.error) || 'Не удалось запустить удалённое подключение', 'error');
      renderAll(); renderOverlays();
      break;
    }
    case 'remote-stop': await call('remote:stop'); showToast('Удалённое подключение остановлено', 'info'); renderAll(); renderOverlays(); break;
    case 'remote-regenerate': await call('remote:regenerate'); showToast('Токен обновлён', 'success'); renderAll(); renderOverlays(); break;
    case 'remote-copy-address': if (state.runtime && state.runtime.remote) await copyText(state.runtime.remote.address || '', 'Адрес скопирован'); break;
    case 'remote-copy-pair': if (state.runtime && state.runtime.remote) await copyText(state.runtime.remote.pairURL || '', 'Ссылка скопирована'); break;
    case 'remote-pair': {
      const input = document.getElementById('remotePairName');
      const name = input ? input.value.trim() : '';
      try { await call('remote:pair', { name: name || 'Устройство' }); showToast('Устройство спарено', 'success'); renderAll(); renderOverlays(); } catch (error) { showToast(error.message, 'error'); }
      break;
    }
    case 'remote-revoke': await call('remote:revoke', target.dataset.id); showToast('Устройство отозвано', 'info'); renderAll(); renderOverlays(); break;
    case 'bundle-install-folder': try { const msg = await call('bundle:install-folder'); if (msg) { showToast(msg, 'success'); renderAll(); renderOverlays(); } } catch (error) { showToast(error.message, 'error'); } break;
    case 'bundle-install-zip': try { const msg = await call('bundle:install-zip'); if (msg) { showToast(msg, 'success'); renderAll(); renderOverlays(); } } catch (error) { showToast(error.message, 'error'); } break;
    case 'bundle-install-url': {
      const input = document.getElementById('bundleURL');
      const url = input ? input.value.trim() : '';
      if (!url) { showToast('Укажите URL бандла', 'error'); break; }
      try {
        const msg = await call('bundle:install-url', { url, git: /github\.com|\.git$/i.test(url) ? url : undefined, source: url });
        showToast(msg, 'success'); ui.bundleURL = ''; renderAll(); renderOverlays();
      } catch (error) { showToast(error.message, 'error'); }
      break;
    }
    case 'bundle-remove': try { await call('bundle:remove', target.dataset.id); showToast('Бандл удалён', 'info'); renderAll(); renderOverlays(); } catch (error) { showToast(error.message, 'error'); } break;
    case 'skill-install-folder': try { const s = await call('skill:install-folder'); if (s) { showToast('Навык установлен: ' + s.name, 'success'); renderAll(); renderOverlays(); } } catch (error) { showToast(error.message, 'error'); } break;
    case 'skill-install-zip': try { const s = await call('skill:install-zip'); if (s) { showToast('Навык установлен: ' + s.name, 'success'); renderAll(); renderOverlays(); } } catch (error) { showToast(error.message, 'error'); } break;
    case 'login-change-email': ui.accountAuth.challengeID = null; ui.accountAuth.step = 'email'; renderOverlays(); break;
    case 'login-use-key': ui.loginDismissed = true; ui.settingsOpen = true; ui.settingsTab = 'general'; renderOverlays(); renderAll(); break;
    case 'login-skip': ui.loginDismissed = true; renderOverlays(); renderAll(); break;
    case 'plus-parity': {
      const kind = target.dataset.kind;
      ui.plusOpen = false;
      renderOverlays();
      if (kind === 'photo') document.getElementById('attachImageInput').click();
      else if (kind === 'file') document.getElementById('attachFileInput').click();
      else if (kind === 'project') await executeCommand('open-project');
      else if (kind === 'import-deepseek') await executeCommand('import-deepseek');
      else if (kind === 'new-chat') await executeCommand('new-chat');
      else if (kind === 'melon-api') { ui.settingsOpen = true; ui.settingsTab = 'general'; renderOverlays(); }
      else if (kind === 'clear-dialog' && thread) {
        showConfirmModal({ title: 'Очистить диалог?', message: 'Сообщения, задачи и цель этого чата будут удалены.', confirmLabel: 'Очистить', onConfirm: async () => { await call('thread:clear', thread.id); showToast('Диалог очищен', 'info'); } });
      }
      break;
    }
    case 'provider-save-parity': break;
    case 'open-url': if (target.dataset.url) await call('shell:open-external', target.dataset.url); break;
    case 'copy-referral': await copyText(target.dataset.url || '', 'Ссылка скопирована'); break;
    case 'load-more-messages': ui.messageLimit = (Number(ui.messageLimit) || 60) + 60; renderChatParity(); break;
    case 'jump-message': jumpToMessage(target.dataset.index, target.dataset.id); break;
    case 'mcp-save-parity': break;
    default: return false;
  }
  return true;
}

const PARITY_ACTIONS = new Set([
  'limits-open', 'limits-close', 'limits-plan-toggle', 'limits-compact', 'limits-checkin',
  'queue-toggle', 'queue-remove', 'queue-edit', 'open-doc', 'doc-open-external', 'doc-reveal', 'doc-copy-path',
  'open-subagents', 'open-session', 'open-project-details', 'session-open-subagent', 'session-side-chat', 'session-compact', 'session-clear', 'session-export',
  'side-chat', 'subagent-send', 'subagent-interrupt', 'file-rename', 'git-init', 'change-open-file', 'open-pr-url',
  'terminal-switch', 'stop-agent', 'voice-toggle', 'open-project', 'import-deepseek', 'export-chat',
  'delete-general-key', 'save-subagent-model', 'save-language', 'save-context-window', 'save-browser-proxy',
  'remote-start', 'remote-stop', 'remote-regenerate', 'remote-copy-address', 'remote-copy-pair', 'remote-pair', 'remote-revoke',
  'bundle-install-folder', 'bundle-install-zip', 'bundle-install-url', 'bundle-remove', 'skill-install-folder', 'skill-install-zip',
  'login-use-key', 'login-skip', 'login-change-email', 'provider-save', 'plus-parity', 'open-url', 'mcp-save',
  'copy-referral', 'load-more-messages', 'jump-message',
  'goal-complete', 'goal-clear', 'plan-approve', 'run-start', 'run-stop', 'run-open-url',
  'bundle-toggle', 'export-diagnostics', 'backup-settings', 'restore-backup'
]);

document.addEventListener('click', async (event) => {
  const target = event.target.closest('[data-action]');
  if (!target) return;
  const action = target.dataset.action;
  if (!PARITY_ACTIONS.has(action)) return;
  event.preventDefault();
  event.stopPropagation();
  event.stopImmediatePropagation();
  if (action === 'provider-save') {
    try {
      const editor = ui.providerEditor;
      if (!editor) return;
      const name = (document.getElementById('providerName') || {}).value || '';
      const baseURL = (document.getElementById('providerBaseURL') || {}).value || '';
      const apiKey = (document.getElementById('providerApiKey') || {}).value || '';
      const models = ((document.getElementById('providerModels') || {}).value || '').split(/[\n,]+/).map((s) => s.trim()).filter(Boolean);
      const existing = editor.id ? (state.data.config.providers || []).find((p) => p.id === editor.id) : null;
      const saved = await call('provider:save', {
        id: editor.id || undefined,
        name: name.trim() || 'Провайдер',
        baseURL: baseURL.trim(),
        apiKey,
        models,
        modelOptions: collectProviderModelOptions(),
        selectedModel: (existing && existing.selectedModel) || models[0] || '',
        enabled: editor.enabled !== false
      });
      ui.providerEditor = null;
      ui.providerFetch = null;
      showToast(`Провайдер «${saved.name}» сохранён`, 'success');
      renderAll();
      renderOverlays();
    } catch (error) { showToast(error.message, 'error'); }
    return;
  }
  if (action === 'mcp-save') {
    try { await saveMcpFromEditor(); } catch (error) { showToast(error.message, 'error'); }
    return;
  }
  try {
    const handled = await parityAction(action, target, event);
    if (!handled) return;
  } catch (error) {
    showToast(error.message || String(error), 'error');
  }
}, true);

document.addEventListener('click', (event) => {
  const overlay = event.target;
  if (overlay && overlay.dataset && overlay.dataset.overlay === 'limits') {
    ui.limitsOpen = false;
    renderOverlays();
  }
  if (overlay && overlay.dataset && overlay.dataset.overlay === 'command-palette') {
    ui.commandPaletteOpen = false;
    renderOverlays();
  }
});

document.addEventListener('input', (event) => {
  const target = event.target;
  if (target && target.id === 'codeReviewNotes' && ui.changes) {
    try { localStorage.setItem('melon-review-notes:' + (ui.changes.workspace || ''), target.value); } catch {}
  }
  if (target && target.id === 'bundleURL') ui.bundleURL = target.value;
  if (target && target.id === 'providerModels' && ui.providerEditor) {
    ui.providerEditor.modelsText = target.value;
  }
});

document.addEventListener('keydown', (event) => {
  const target = event.target;
  if (target && target.id === 'subagentInput' && event.key === 'Enter') {
    event.preventDefault();
    const button = document.querySelector('[data-action="subagent-send"]');
    if (button) button.click();
  }
  if (target && target.id === 'codeReviewNotes' && (event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 's') {
    event.preventDefault();
    if (ui.changes) {
      try { localStorage.setItem('melon-review-notes:' + (ui.changes.workspace || ''), target.value); showToast('Заметки ревью сохранены', 'success'); } catch {}
    }
  }
});

// Override rendering entry points.
window.__origRenderSettingsTab = renderSettingsTab;
window.__origRenderChat = renderChat;
window.__origRenderTopbar = renderTopbar;
window.__origRenderAll = renderAll;
window.__origRenderComposer = renderComposer;
window.__origPanelHeaderHTML = panelHeaderHTML;
window.__origOpenRightPanel = openRightPanel;
window.__origRenderRightPanel = renderRightPanel;
window.__origRenderOverlays = renderOverlays;
window.__origRenderGeneralTab = renderGeneralTab;
window.__origRenderPluginsTab = renderPluginsTab;
window.__origRenderProvidersTab = renderProvidersTab;
window.__origRenderTerminalPanel = renderTerminalPanel;
window.__origRenderChangesPanel = renderChangesPanel;
window.__origApplyState = applyState;
window.__origRenderPlusMenuHTML = renderPlusMenuHTML;
window.__origRenderInlineMarkdown = renderInlineMarkdown;

window.renderTopbar = renderTopbarParity;
window.panelHeaderHTML = parityPanelHeaderHTML;
window.openRightPanel = openRightPanelParity;
window.renderRightPanel = renderRightPanelParity;
window.renderOverlays = renderOverlaysParity;
window.renderGeneralTab = renderGeneralTabParity;
window.renderPluginsTab = renderPluginsTabParity;
window.renderProvidersTab = renderProvidersTabParity;
window.renderTerminalPanel = renderTerminalPanelParity;
window.renderChangesPanel = renderChangesPanelParity;
window.renderFilesPanel = renderFilesPanelParity;
window.renderPlusMenuHTML = renderPlusMenuParity;
window.renderInlineMarkdown = renderInlineMarkdownParity;
window.renderSettingsTab = renderSettingsTabParity;
window.renderChat = renderChatParity;
window.renderAll = renderAllParity;
window.renderComposer = renderComposerParityWrapper;
window.applyState = function(next) { window.__origApplyState(next); applyStateParity(next); };

// Additional bridge events.
api.on('app:command', (payload) => {
  if (!payload || !payload.command) return;
  executeCommand(payload.command, payload).catch((error) => showToast(error.message || String(error), 'error'));
});
api.on('run:output', (payload) => {
  if (!payload || !payload.chunk) return;
  if (!state.runtime) state.runtime = {};
  const run = state.runtime.run || (state.runtime.run = { running: true, output: '' });
  run.output = (run.output || '') + payload.chunk;
  if (run.output.length > 220000) run.output = run.output.slice(-220000);
  if (ui.rightPanel === 'terminal') {
    const pre = document.getElementById('runOutput');
    if (pre) {
      pre.textContent = run.output;
      pre.scrollTop = pre.scrollHeight;
    }
  }
});
api.on('run:state', (status) => {
  if (!status) return;
  if (!state.runtime) state.runtime = {};
  state.runtime.run = { ...(state.runtime.run || {}), ...status };
  if (ui.rightPanel === 'terminal') renderRightPanel(true);
});

api.on('subagent:delta', (payload) => {
  const data = requireState();
  if (!data || !payload || !payload.id) return;
  const run = (data.subagentRuns || []).find((r) => r.id === payload.id);
  if (!run) return;
  const message = (run.messages || []).find((m) => m.id === payload.messageID);
  if (!message) return;
  if (payload.content) message.text = (message.text || '') + payload.content;
  if (payload.reasoning) message.reasoning = (message.reasoning || '') + payload.reasoning;
  if (ui.rightPanel === 'subagent' && ui.subagentID === payload.id) {
    if (!ui.subagentStreamTimer) {
      ui.subagentStreamTimer = setTimeout(() => {
        ui.subagentStreamTimer = null;
        renderRightPanel(true);
      }, 120);
    }
  }
});

// Drag & drop and clipboard image attachments for the composer.
(function bindComposerAttachments() {
  const area = document.getElementById('composerArea');
  if (area) {
    area.addEventListener('dragover', (event) => { event.preventDefault(); area.classList.add('drag-over'); });
    area.addEventListener('dragleave', () => area.classList.remove('drag-over'));
    area.addEventListener('drop', async (event) => {
      event.preventDefault();
      area.classList.remove('drag-over');
      const files = event.dataTransfer && event.dataTransfer.files;
      if (files && files.length && typeof attachFiles === 'function') await attachFiles(files, false);
    });
  }
  const input = document.getElementById('composerInput');
  if (input) {
    input.addEventListener('paste', async (event) => {
      const items = event.clipboardData && event.clipboardData.items ? Array.from(event.clipboardData.items) : [];
      const imageFiles = items.filter((item) => item.kind === 'file' && item.type.startsWith('image/')).map((item) => item.getAsFile()).filter(Boolean);
      if (imageFiles.length && typeof attachFiles === 'function') {
        event.preventDefault();
        await attachFiles(imageFiles, true);
      }
    });
  }
})();

let updateToastShown = false;
api.on('update:phase', (phase) => {
  if (phase && phase.state === 'available' && !updateToastShown) {
    updateToastShown = true;
    showToast(`Доступно обновление Melon Harness ${phase.version || ''}`, 'accent');
  }
});

// Re-render if init() already finished before this script overrode the renderers.
window.renderAll = renderAllParity;
if (window.__melonReady) renderAllParity();

/* ==========================================================================
   PARITY V2 — macOS Melon Harness V2 renderer parity layer
   (extends and overrides the round-1 parity layer above)
   ========================================================================== */

Object.assign(ICON_PATHS, {
  list: '<path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"/>',
  keyboard: '<rect x="2" y="6" width="20" height="12" rx="2"/><path d="M6 10h.01M10 10h.01M14 10h.01M18 10h.01M8 14h8"/>',
  ret: '<polyline points="20 6 9 17 4 12"/>',
  archivebox: '<rect x="3" y="4" width="18" height="5" rx="1"/><path d="M5 9v10a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V9M10 13h4"/>',
  bell: '<path d="M18 8a6 6 0 1 0-12 0c0 7-3 9-3 9h18s-3-2-3-9M13.7 21a2 2 0 0 1-3.4 0"/>',
  bellOff: '<path d="M3 3l18 18M18 8a6 6 0 0 0-9.3-5M6 8c0 7-3 9-3 9h13M13.7 21a2 2 0 0 1-3.4 0"/>',
  circle: '<circle cx="12" cy="12" r="9"/>',
  circleDot: '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="2.5" fill="currentColor" stroke="none"/>',
  circleDash: '<circle cx="12" cy="12" r="9" stroke-dasharray="3 3"/>',
  stack: '<path d="m12 2 10 5-10 5L2 7z"/><path d="m2 12 10 5 10-5M2 17l10 5 10-5"/>',
  hourglass: '<path d="M6 2h12M6 22h12M6 2v4a6 6 0 0 0 12 0V2M6 22v-4a6 6 0 0 1 12 0v4"/>',
  wifi: '<path d="M2 8a16 16 0 0 1 20 0M5 12a11 11 0 0 1 14 0M8 16a6 6 0 0 1 8 0M12 20h.01"/>',
  wifiOff: '<path d="M3 3l18 18M8.5 16.5a5 5 0 0 1 7 0M5 12.5a10 10 0 0 1 3.5-2.5M2 8.5a16 16 0 0 1 4.5-3M12 20h.01"/>',
  link: '<path d="M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1"/>',
  phone: '<rect x="6" y="2" width="12" height="20" rx="3"/><path d="M11 18h2"/>',
  chart: '<path d="M4 20V10M10 20V4M16 20v-7M20 20H2"/>',
  seal: '<path d="m12 3 2.4 2.1 3.1-.2.9 3 2.6 1.8-1.2 2.9 1.2 2.9-2.6 1.8-.9 3-3.1-.2L12 21l-2.4-2.1-3.1.2-.9-3L3 14.3l1.2-2.9L3 8.5l2.6-1.8.9-3 3.1.2z"/><polyline points="9 12 11 14 15 10"/>',
  arrowRight: '<path d="M5 12h14M13 6l6 6-6 6"/>',
  arrowDown: '<path d="M12 5v14M6 13l6 6 6-6"/>',
  arrowUp: '<path d="M12 19V5M6 11l6-6 6 6"/>',
  pause: '<rect x="7" y="5" width="3.5" height="14" rx="1" fill="currentColor" stroke="none"/><rect x="13.5" y="5" width="3.5" height="14" rx="1" fill="currentColor" stroke="none"/>',
  chevronUp: '<polyline points="6 15 12 9 18 15"/>',
  doc: '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><path d="M8 13h8M8 17h5"/>',
  sidebarRightFill: '<path d="M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2zm10 2v12h4V6z" fill="currentColor" stroke="none"/>',
  personFill: '<circle cx="12" cy="8" r="4" fill="currentColor" stroke="none"/><path d="M4 21a8 8 0 0 1 16 0z" fill="currentColor" stroke="none"/>',
  terminalFill: '<rect x="3" y="4" width="18" height="16" rx="2" fill="currentColor" stroke="none" opacity="0.16"/><polyline points="5 9 9 12 5 15"/><line x1="11" y1="15" x2="17" y2="15"/>'
});

const P2_ACCENT = 'var(--accent)';
const P2_GREEN = 'var(--green)';
const P2_RED = 'var(--red)';
const P2_BLUE = 'var(--blue)';
const P2_SECONDARY = 'var(--secondary)';
const P2_TERTIARY = 'var(--tertiary)';

function p2NormalizeRect(rect) {
  if (!rect) return null;
  const left = Number(rect.left);
  const top = Number(rect.top);
  const width = Number(rect.width);
  const height = Number(rect.height);
  if (![left, top, width, height].every(Number.isFinite) || width <= 0 || height <= 0) return null;
  const right = Number.isFinite(Number(rect.right)) ? Number(rect.right) : left + width;
  const bottom = Number.isFinite(Number(rect.bottom)) ? Number(rect.bottom) : top + height;
  return { left, top, right, bottom, width, height };
}

function p2CaptureAnchor(key, target) {
  if (!key) return null;
  let node = target;
  if (node && node.closest) node = node.closest('[data-action]') || node;
  let rect = null;
  try { rect = node && typeof node.getBoundingClientRect === 'function' ? node.getBoundingClientRect() : null; } catch {}
  if (!ui.p2Anchors || typeof ui.p2Anchors !== 'object') ui.p2Anchors = {};
  const normalized = p2NormalizeRect(rect);
  if (normalized) ui.p2Anchors[key] = normalized;
  else delete ui.p2Anchors[key];
  return normalized;
}

function p2AnchorByKey(key, elementId) {
  const stored = ui.p2Anchors && ui.p2Anchors[key];
  if (stored) {
    const normalized = p2NormalizeRect(stored);
    if (normalized) return normalized;
  }
  if (elementId) {
    try {
      const el = typeof document.getElementById === 'function' ? document.getElementById(elementId) : null;
      const normalized = p2NormalizeRect(el && el.getBoundingClientRect ? el.getBoundingClientRect() : null);
      if (normalized) return normalized;
    } catch {}
  }
  return null;
}

function p2PlacePopover(anchor, width, opts = {}) {
  if (!anchor) return null;
  const vw = Math.max(360, Number(window.innerWidth) || 1280);
  const vh = Math.max(360, Number(window.innerHeight) || 800);
  const margin = 8;
  const gap = opts.gap == null ? 12 : opts.gap;
  const w = Math.max(120, Math.min(Number(width) || 300, vw - margin * 2));
  const centerX = anchor.left + anchor.width / 2;
  const left = Math.max(margin, Math.min(vw - w - margin, centerX - w / 2));
  const edgePad = Math.min(20, w / 2);
  const arrowX = Math.max(edgePad, Math.min(w - edgePad, centerX - left));
  const prefer = opts.prefer || 'auto';
  const estHeight = Number(opts.height) || 320;
  let placement = prefer;
  if (prefer === 'auto') placement = (anchor.top + anchor.height / 2 > vh / 2) ? 'above' : 'below';
  const spaceAbove = anchor.top - gap - margin;
  const spaceBelow = vh - anchor.bottom - gap - margin;
  if (placement === 'above' && estHeight > spaceAbove && spaceBelow > spaceAbove) placement = 'below';
  else if (placement === 'below' && estHeight > spaceBelow && spaceAbove > spaceBelow) placement = 'above';
  const style = placement === 'above'
    ? `left:${Math.round(left)}px;bottom:${Math.round(vh - anchor.top + gap)}px;width:${Math.round(w)}px;`
    : `left:${Math.round(left)}px;top:${Math.round(anchor.bottom + gap)}px;width:${Math.round(w)}px;`;
  return { style, placement, arrowX: Math.round(arrowX), width: Math.round(w) };
}

function p2CaretHTML(placed) {
  if (!placed) return '';
  const edge = placed.placement === 'above' ? 'bottom' : 'top';
  return `<span class="p2-caret p2-caret-${edge}" style="left:${placed.arrowX - 6}px" aria-hidden="true"></span>`;
}

function p2Pulse(width = 34) {
  return `<span class="p2-pulse" style="width:${Math.max(8, Number(width) || 34)}px" aria-hidden="true"><i></i><i></i><i></i></span>`;
}

function p2RoundBtn(iconName, size, iconSize, attrs, title = '', extraClass = '') {
  return `<button class="p2-round ${extraClass}" style="width:${size}px;height:${size}px" ${attrs} title="${escAttr(title)}" aria-label="${escAttr(title || iconName)}">${icon(iconName, iconSize)}</button>`;
}

function p2IconBtn(iconName, size, iconSize, attrs, title = '', extraClass = '') {
  return `<button class="p2-round std ${extraClass}" style="width:${size}px;height:${size}px" ${attrs} title="${escAttr(title)}" aria-label="${escAttr(title || iconName)}">${icon(iconName, iconSize)}</button>`;
}

function p2Pill(title, iconName, kind = 'glass', compact = false, attrs = '', titleAttr = '') {
  return `<button class="p2-pill ${kind}${compact ? ' compact' : ''}" ${attrs}${titleAttr ? ` title="${escAttr(titleAttr)}"` : ''}>${iconName ? icon(iconName, compact ? 10.5 : 11.5) : ''}${title ? `<span>${esc(title)}</span>` : ''}</button>`;
}

function p2Badge(text, color = 'var(--secondary)', opts = {}) {
  const { iconName = '', dot = false, mono = false } = opts;
  return `<span class="p2-badge${mono ? ' mono' : ''}" style="color:${color}">${dot ? '<i class="p2-badge-dot" style="background:currentColor"></i>' : ''}${iconName ? icon(iconName, 9) : ''}<span>${esc(text)}</span></span>`;
}

function p2SBadge(text, color = 'var(--secondary)', opts = {}) {
  const { iconName = '', dot = false, mono = false } = opts;
  return `<span class="p2-sbadge${mono ? ' mono' : ''}" style="color:${color}">${dot ? '<i class="p2-badge-dot" style="background:currentColor"></i>' : ''}${iconName ? icon(iconName, 9) : ''}<span>${esc(text)}</span></span>`;
}

function p2Toggle(on, attrs, disabled = false) {
  return `<button class="p2-toggle${on ? ' on' : ''}" role="switch" aria-checked="${on ? 'true' : 'false'}" ${attrs}${disabled ? ' disabled' : ''} title="${on ? 'Включено' : 'Выключено'}"><span class="p2-toggle-knob"></span></button>`;
}

function p2CopyPill(value, help = 'Копировать') {
  return `<button class="p2-copypill" data-action="p2-copy" data-value="${escAttr(value)}" title="${escAttr(help)}" aria-label="${escAttr(help)}">${icon('copy', 11)}</button>`;
}

function p2Divider() { return '<div class="p2-div"></div>'; }

function p2Hint(iconName, title, message, actionTitle = '', attrs = '') {
  return `<div class="p2-hint">
    <span class="p2-hint-icon">${icon(iconName, 20)}</span>
    <div class="p2-hint-title">${esc(title)}</div>
    <div class="p2-hint-msg">${esc(message)}</div>
    ${actionTitle ? p2Pill(actionTitle, 'arrowRight', 'accent', false, attrs) : ''}
  </div>`;
}

/* ---------------------------- Right tabs model ---------------------------- */

const P2_TAB_KINDS = {
  files: ['files', 'Файлы'],
  browser: ['browser', 'Браузер'],
  terminal: ['terminal', 'Терминал'],
  artifacts: ['shippingbox', 'Артефакты'],
  changes: ['changes', 'Изменения'],
  document: ['docTextFill', 'Документ'],
  project: ['infoFill', 'Настройки проекта'],
  thoughtProcess: ['list', 'Размышления'],
  subagentChat: ['peopleFill', 'Субагент'],
  subagent: ['peopleFill', 'Субагент'],
  job: ['gearFill', 'Фоновая задача'],
  session: ['sessionFill', 'Панель сессии'],
  timeline: ['chartFill', 'Timeline'],
  codeReview: ['sealFill', 'Code Review'],
  sideChat: ['sideChatFill', 'Боковой чат']
};

const P2_PLUS_KINDS = ['browser', 'terminal', 'files', 'artifacts', 'changes', 'codeReview', 'session', 'timeline', 'project'];

function p2TabMeta(kind) {
  const meta = P2_TAB_KINDS[kind] || ['file', kind || 'Панель'];
  return { ico: meta[0], title: meta[1] };
}

function p2TabList() {
  if (!Array.isArray(ui.rightTabs)) ui.rightTabs = [];
  return ui.rightTabs;
}

function p2EnsureTab(kind, refID = null, title = null) {
  const tabs = p2TabList();
  let tab = tabs.find((t) => t.kind === kind && (t.refID || null) === (refID || null));
  if (!tab) {
    tab = {
      id: 'tab-' + Math.random().toString(36).slice(2, 10),
      kind,
      refID: refID || null,
      title: title || p2TabMeta(kind).title
    };
    tabs.push(tab);
  } else if (title) {
    tab.title = title;
  }
  ui.rightTabID = tab.id;
  ui.rightPanel = kind;
  return tab;
}

function p2ActiveTab() {
  const tabs = p2TabList();
  let tab = tabs.find((t) => t.id === ui.rightTabID) || null;
  if (!tab && ui.rightPanel) tab = tabs.find((t) => t.kind === ui.rightPanel) || p2EnsureTab(ui.rightPanel);
  if (tab) { ui.rightPanel = tab.kind; ui.rightTabID = tab.id; }
  return tab;
}

function p2ReconcileTabs() {
  const tabs = p2TabList();
  if (!ui.rightPanel) { ui.rightTabID = null; return; }
  let tab = tabs.find((t) => t.id === ui.rightTabID && t.kind === ui.rightPanel)
    || tabs.find((t) => t.kind === ui.rightPanel);
  if (!tab) tab = p2EnsureTab(ui.rightPanel);
  ui.rightTabID = tab.id;
}

function p2CloseTabByID(id) {
  const tabs = p2TabList();
  const index = tabs.findIndex((t) => t.id === id);
  if (index < 0) return;
  const tab = tabs[index];
  tabs.splice(index, 1);
  if (ui.rightTabID === id) {
    const next = tabs[index] || tabs[index - 1] || tabs[tabs.length - 1] || null;
    ui.rightTabID = next ? next.id : null;
    ui.rightPanel = next ? next.kind : null;
  }
  if (!tabs.length) { ui.rightPanel = null; ui.rightTabID = null; }
  if (['files', 'browser', 'terminal'].includes(tab.kind)) {
    const paneFor = { files: 'workspace', browser: 'browser', terminal: 'terminal' }[tab.kind];
    if (ui.mainPane === paneFor) ui.mainPane = 'chat';
  }
}

function p2MainPaneForKind(kind) {
  return { files: 'workspace', browser: 'browser', terminal: 'terminal' }[kind] || 'chat';
}

function p2IsPausedThread(id) {
  return !!id && ((state.runtime && state.runtime.pausedThreadIDs) || []).includes(id);
}

Object.assign(ICON_PATHS, {
  ellipsis: '<circle cx="12" cy="12" r="9"/><path d="M8 12h.01M12 12h.01M16 12h.01"/>',
  tray: '<path d="M4 4h16v16H4z"/><path d="M4 14h5l1 2h4l1-2h5"/>',
  mailOpen: '<path d="M3 8l9-6 9 6v12H3z"/><polyline points="3 8 12 14 21 8"/>',
  mailBadge: '<rect x="3" y="6" width="18" height="14" rx="2"/><path d="m3 8 9 6 9-6M18 3h4v4"/>'
});

function p2StatusLabel(status) {
  return ({
    running: 'выполняется', completed: 'завершён', failed: 'ошибка', cancelled: 'остановлен',
    queued: 'в очереди', killed: 'остановлена', timeout: 'таймаут'
  })[status] || status || '';
}

function p2CompactCount(count) {
  const n = Number(count) || 0;
  if (n >= 1000000) return (n / 1000000).toFixed(1) + 'M';
  if (n >= 1000) return (n / 1000).toFixed(1) + 'K';
  return String(n);
}

function p2ShortDuration(seconds) {
  const total = Math.floor(Math.max(0, Number(seconds) || 0));
  if (total < 60) return total + 's';
  if (total < 3600) return Math.floor(total / 60) + 'm ' + (total % 60) + 's';
  return Math.floor(total / 3600) + 'h ' + Math.floor((total % 3600) / 60) + 'm';
}

function p2JobDuration(job) {
  const start = new Date(job.startedAt || 0).getTime();
  const end = job.finishedAt ? new Date(job.finishedAt).getTime() : Date.now();
  return Math.max(0, Math.floor((end - start) / 1000));
}

/* ---------------------------- Rail ---------------------------- */

function p2RenderRail() {
  const el = document.getElementById('rail');
  if (!el) return;
  const runtime = state.runtime || {};
  const threads = (state.data && state.data.threads) || [];
  const unreadTotal = threads.reduce((sum, thread) => sum + threadUnreadCount(thread), 0);
  const mainPane = ui.mainPane || 'chat';
  const panes = [
    ['chat', 'chat', 'Чат (⌘1)'],
    ['workspace', 'files', 'Файлы проекта (⌘2)'],
    ['browser', 'browser', 'Браузер (⌘3)'],
    ['changes', 'changes', 'Изменения (⌘4)'],
    ['terminal', 'terminal', 'Терминал (⌘5)']
  ];
  el.innerHTML = `
    <button class="p2-rail-primary" data-action="new-chat" title="Новый чат (Ctrl+N)" aria-label="Новый чат">${icon('newChat', 12.5)}</button>
    <div class="p2-rail-group">
      ${panes.map(([pane, ico, title]) => `<button class="p2-rail-grouped${mainPane === pane ? ' active' : ''}" data-action="open-panel" data-panel="${pane}" title="${escAttr(title)}" aria-label="${escAttr(title)}">${icon(ico, 13)}${pane === 'chat' && unreadTotal ? `<span class="p2-rail-badge">${unreadTotal > 9 ? '9+' : unreadTotal}</span>` : ''}</button>`).join('')}
    </div>
    <div class="p2-rail-spacer"></div>
    ${runtime.hasAvailableUpdate ? `<button class="p2-rail-btn accent" data-action="install-update" title="Обновить Melon Harness до ${escAttr(runtime.availableUpdateVersion || 'новой версии')}" aria-label="Обновить Melon Harness">${icon('update', 12)}</button>` : ''}
    <button class="p2-rail-btn" data-action="open-settings" title="Настройки (Ctrl+,)" aria-label="Настройки">${icon('settings', 12)}</button>`;
}

/* ---------------------------- Sidebar ---------------------------- */

function p2RenderSidebar() {
  const el = document.getElementById('sidebar');
  if (!el) return;
  const data = state.data;
  if (!data) return;
  const previousScroll = el.querySelector('.sidebar-scroll');
  const scrollTop = previousScroll ? previousScroll.scrollTop : 0;
  const activeId = document.activeElement && document.activeElement.id;
  const activeSelection = activeId === 'sidebarSearch' && document.activeElement.setSelectionRange
    ? [document.activeElement.selectionStart, document.activeElement.selectionEnd]
    : null;
  const account = data.account || {};
  const user = account.user || {};
  const displayName = String(user.displayName || user.username || '').trim() || 'друг';
  const bonus = account.bonus || null;
  const limitLabel = !bonus ? '—' : (bonus.unlimited ? '∞' : (Number(bonus.limit) > 0 ? Math.max(0, Math.min(100, Math.round((Number(bonus.remaining) || 0) / Number(bonus.limit) * 100))) + '%' : '—'));
  const limitHelp = !bonus ? 'Нет данных о дневном лимите Free-моделей' : (bonus.unlimited ? 'Безлимитный доступ к Free-моделям' : 'Осталось ' + limitLabel + ' дневного лимита Free-моделей');
  const spentPercent = bonus && !bonus.unlimited && Number(bonus.limit) > 0 ? Math.max(0, Math.min(100, 100 - (Number(bonus.remaining) || 0) / Number(bonus.limit) * 100)) : 0;
  const query = String(ui.search || '').trim().toLowerCase();
  const rawQuery = String(ui.search || '').trim();
  const projects = data.projects || [];
  const projectById = new Map(projects.map((p) => [p.id, p]));
  const cutoff = ui.searchDate === '7d' ? Date.now() - 7 * 86400000 : (ui.searchDate === '30d' ? Date.now() - 30 * 86400000 : 0);
  const filtersActive = !!(ui.searchProject || (ui.searchDate && ui.searchDate !== 'all'));
  const matchesFilters = (thread) => {
    if (ui.searchProject && thread.projectID !== ui.searchProject) return false;
    if (cutoff && new Date(thread.updatedAt || 0).getTime() < cutoff) return false;
    return true;
  };
  const pnameOf = (thread) => (thread.projectID && projectById.get(thread.projectID) ? projectById.get(thread.projectID).name : '');
  const threadMatchesQuery = (thread, pname = '') => {
    if (!query) return true;
    if (String(thread.title || '').toLowerCase().includes(query)) return true;
    if (pname && pname.toLowerCase().includes(query)) return true;
    return threadMessageMatches(thread, query).count > 0;
  };
  const visibleThreads = (data.threads || []).filter((thread) => {
    if (!matchesFilters(thread)) return false;
    if (!query) return true;
    return threadMatchesQuery(thread, pnameOf(thread));
  });
  const activeThreads = visibleThreads.filter((t) => !t.archived).sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
  const archivedThreads = visibleThreads.filter((t) => t.archived).sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
  const selectedThread = data.selectedThreadID ? (data.threads || []).find((t) => t.id === data.selectedThreadID) : null;
  const effectiveSelectedProject = data.selectedProjectID || (selectedThread && selectedThread.projectID) || null;
  if (!ui.collapsedProjects || typeof ui.collapsedProjects !== 'object') ui.collapsedProjects = {};

  const statusDot = (thread) => {
    const running = isAgentRunning(thread.id);
    if (!running) return '';
    const paused = p2IsPausedThread(thread.id);
    return `<span class="p2-row-status" title="${paused ? 'Чат на паузе' : 'Агент работает в этом чате'}">${icon(paused ? 'pause' : 'ellipsis', 8.5)}</span>`;
  };
  const threadRow = (thread, nested = false, archived = false) => {
    const selected = data.selectedThreadID === thread.id;
    const pname = pnameOf(thread);
    const thinking = !pausedOnly(thread);
    const paused = p2IsPausedThread(thread.id) && isAgentRunning(thread.id);
    return `<div class="p2-thread-row${nested ? ' nested' : ''}${archived ? ' archived' : ''}${selected ? ' selected' : ''}${isAgentRunning(thread.id) && !paused ? ' shimmer' : ''}" role="button" tabindex="0" aria-current="${selected ? 'true' : 'false'}" data-action="thread-select" data-id="${escAttr(thread.id)}" data-thread-menu="${escAttr(thread.id)}" title="${escAttr(pname ? thread.title + ' · ' + pname : thread.title)}">
      ${archived ? `<span class="p2-row-lead">${icon('archivebox', 9.5)}</span>` : (nested ? `<span class="p2-row-lead">${icon('chatFill', 9)}</span>` : '')}
      <span class="p2-row-title">${highlightText(thread.title, query)}</span>
      ${pname && thread.projectID !== effectiveSelectedProject ? `<span class="p2-row-project">${esc(pname)}</span>` : ''}
      <span class="p2-row-space"></span>
      ${statusDot(thread)}
      <span class="p2-row-time">${esc(shortRelativeDate(thread.updatedAt))}</span>
    </div>`;
  };
  const pausedOnly = (thread) => !(isAgentRunning(thread.id) && !p2IsPausedThread(thread.id));

  const projectRows = projects.filter((p) => !query || String(p.name || '').toLowerCase().includes(query) || String(p.path || '').toLowerCase().includes(query) || (data.threads || []).some((t) => t.projectID === p.id && threadMatchesQuery(t, p.name))).map((p) => {
    const selected = effectiveSelectedProject === p.id;
    const collapsed = selected && !!ui.collapsedProjects[p.id];
    const projectThreads = (data.threads || [])
      .filter((t) => t.projectID === p.id && !t.archived && matchesFilters(t) && threadMatchesQuery(t, p.name))
      .sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
    const expanded = (selected && !collapsed) || (!!query && projectThreads.length > 0);
    return `<div class="p2-project-block">
      <div class="p2-project-row${selected ? ' selected' : ''}" role="button" tabindex="0" aria-current="${selected ? 'true' : 'false'}" data-action="project-select" data-id="${escAttr(p.id)}" data-project-menu="${escAttr(p.id)}" title="${escAttr(p.name + ' · ' + p.path)}">
        <span class="p2-project-tile">${icon('folderFill', 11.5)}</span>
        <span class="p2-project-name">${highlightText(p.name, query)}</span>
        <span class="p2-row-space"></span>
        <button class="p2-project-new" data-action="project-new-chat" data-id="${escAttr(p.id)}" title="Новый чат в проекте «${escAttr(p.name)}»" aria-label="Новый чат в проекте">${icon('newChat', 10.5)}</button>
        <span class="p2-project-chev">${icon(expanded ? 'chevronDown' : 'chevronRight', 8)}</span>
      </div>
      ${expanded && projectThreads.length ? `<div class="p2-thread-list nested">${projectThreads.map((t) => threadRow(t, true)).join('')}</div>` : ''}
    </div>`;
  }).join('');

  const defaultThreads = activeThreads.filter((t) => !t.projectID);
  const threadRows = defaultThreads.map((thread) => threadRow(thread)).join('');

  const messageResults = [];
  if (query) {
    for (const thread of visibleThreads) {
      const match = threadMessageMatches(thread, query);
      if (!match.count || !match.snippet) continue;
      messageResults.push({ thread, snippet: match.snippet, count: match.count });
      if (messageResults.length >= 20) break;
    }
  }
  const messageRows = messageResults.map(({ thread, snippet, count }) => `
    <button class="p2-result-card" data-action="thread-select" data-id="${escAttr(thread.id)}" title="${escAttr(snippet)}">
      <span class="p2-result-head">
        ${icon('textBubble', 9.5)}
        <span class="p2-result-title">${highlightText(thread.title, query)}</span>
        <span class="p2-result-date">${esc(shortRelativeDate(thread.updatedAt))}</span>
      </span>
      <span class="p2-result-snippet">Найдено: ${highlightText(snippet, query)}${count > 1 ? ` · ещё ${count - 1} совп.` : ''}</span>
    </button>`).join('');

  const archiveRows = archivedThreads.map((thread) => threadRow(thread, false, true)).join('');
  const projectOptions = projects.map((p) => `<option value="${escAttr(p.id)}" ${ui.searchProject === p.id ? 'selected' : ''}>${esc(p.name)}</option>`).join('');
  const sectionHead = (title, count, iconName, action, actionTitle) => `<div class="p2-section-head">
      <span class="p2-section-title">${esc(title)}</span>
      ${count > 0 ? `<span class="p2-section-count">${count}</span>` : ''}
      <span class="p2-row-space"></span>
      ${iconName ? p2IconBtn(iconName, 24, 9.5, `data-action="${action}"`, actionTitle, 'mini') : ''}
    </div>`;

  el.innerHTML = `
    <div class="p2-profile">
      <div class="p2-profile-top" title="${escAttr(limitHelp)}">
        <span class="p2-profile-slice"><img src="../../assets/melon.svg" alt=""><span class="p2-profile-spent" style="height:${spentPercent.toFixed(1)}%"></span></span>
        <span class="p2-profile-limit" aria-label="Дневной лимит Free-моделей" aria-valuetext="${escAttr(limitLabel)}">${esc(limitLabel)}</span>
      </div>
      <div class="p2-profile-names">
        <div class="p2-profile-greeting">${esc(dayGreeting())}</div>
        <div class="p2-profile-name" title="${escAttr(displayName)}">${esc(displayName)}</div>
      </div>
    </div>
    <div class="p2-div strong"></div>
    <div class="sidebar-scroll">
      <div class="p2-search">
        ${icon('search', 10)}
        <input id="sidebarSearch" value="${escAttr(ui.search)}" placeholder="Поиск чатов и проектов" autocomplete="off" aria-label="Поиск чатов и проектов">
        ${ui.search ? `<button class="p2-search-clear" data-action="sidebar-search-clear" title="Очистить поиск" aria-label="Очистить поиск">${icon('x', 10.5)}</button>` : ''}
      </div>
      <div class="p2-side-filters${filtersActive ? ' active' : ''}">
        <select id="sidebarProjectFilter" aria-label="Фильтр по проекту"><option value="">Все проекты</option>${projectOptions}</select>
        <select id="sidebarDateFilter" aria-label="Фильтр по дате">
          <option value="all" ${ui.searchDate === 'all' ? 'selected' : ''}>За всё время</option>
          <option value="7d" ${ui.searchDate === '7d' ? 'selected' : ''}>7 дней</option>
          <option value="30d" ${ui.searchDate === '30d' ? 'selected' : ''}>30 дней</option>
        </select>
      </div>
      <div class="p2-side-section">
        ${sectionHead('ПРОЕКТЫ', 0, 'folderPlus', 'project-add', 'Открыть папку проекта…')}
        ${projectRows || `<div class="p2-side-empty">${query ? `Проекты и чаты по запросу «${esc(rawQuery)}» не найдены.` : 'Откройте папку проекта — агент получит доступ к файлам, терминалу и изменениям.'}</div>`}
      </div>
      <div class="p2-side-section">
        ${sectionHead('ЧАТЫ', defaultThreads.length, 'newChat', 'new-chat', 'Новый чат (Ctrl+N)')}
        ${threadRows ? `<div class="p2-thread-list">${threadRows}</div>` : `<div class="p2-side-empty">${query ? `Чаты по запросу «${esc(rawQuery)}» не найдены.` : 'Пока нет чатов. Начните новый — он появится здесь и сохранится на этом Mac.'}</div>`}
      </div>
      ${messageRows ? `<div class="p2-side-section">
        ${sectionHead('СООБЩЕНИЯ', messageResults.length, 'search', 'noop', 'Поиск по тексту сообщений')}
        <div class="p2-result-list">${messageRows}</div>
      </div>` : ''}
      ${archivedThreads.length ? `<div class="p2-side-section">
        ${sectionHead('АРХИВ', archivedThreads.length, '', '', '')}
        <div class="p2-thread-list">${archiveRows}</div>
      </div>` : ''}
    </div>`;
  const scroller = el.querySelector('.sidebar-scroll');
  if (scroller) scroller.scrollTop = scrollTop;
  const search = document.getElementById('sidebarSearch');
  if (search) {
    search.addEventListener('input', () => {
      ui.search = search.value;
      renderSidebar();
      const next = document.getElementById('sidebarSearch');
      if (next) { next.focus(); next.setSelectionRange(next.value.length, next.value.length); }
    });
    if (activeId === 'sidebarSearch' && document.activeElement !== search) {
      search.focus();
      if (activeSelection) { try { search.setSelectionRange(activeSelection[0], activeSelection[1]); } catch {} }
    }
  }
  const projectFilter = document.getElementById('sidebarProjectFilter');
  if (projectFilter) projectFilter.addEventListener('change', () => { ui.searchProject = projectFilter.value; renderSidebar(); });
  const dateFilter = document.getElementById('sidebarDateFilter');
  if (dateFilter) dateFilter.addEventListener('change', () => { ui.searchDate = dateFilter.value; renderSidebar(); });
}

/* ---------------------------- Top bar + popovers ---------------------------- */

function p2ProjectInitials(project) {
  const words = String(project && project.name || '').trim().split(/\s+/).filter(Boolean);
  if (!words.length) return '?';
  return (words[0][0] + (words[1] ? words[1][0] : '')).toUpperCase();
}

function p2TopbarHTML() {
  const data = state.data;
  if (!data) return '';
  const thread = currentThread();
  const workspace = (state.runtime && state.runtime.workspacePath) || '';
  const threadProject = thread && thread.projectID ? (data.projects || []).find((p) => p.id === thread.projectID) : null;
  const project = thread ? threadProject : selectedProject();
  const agents = (data.subagentRuns || []).filter((r) => !thread || r.parentThreadID === thread.id);
  const jobs = (state.runtime && state.runtime.jobs) || [];
  const config = data.config || {};
  const readOnly = config.accessMode === 'readOnly';
  const rightVisible = !!(ui.rightBarVisible && (ui.rightPanel || p2TabList().length));
  const activeTab = rightVisible && ui.rightPanel ? p2ActiveTab() : null;
  const sessionActive = rightVisible && activeTab && activeTab.kind === 'session';
  const projectActive = rightVisible && activeTab && activeTab.kind === 'project';
  const projectName = project ? project.name : 'Рабочая область';
  const threadTitle = thread ? thread.title : 'Новый чат';
  const runningThread = (data.threads || []).find((t) => isAgentRunning(t.id) && t.id !== (data.selectedThreadID || null));
  const workspaceShort = String(workspace).replace(/^\/home\/[^/]+/, '~').replace(/^\/Users\/[^/]+/, '~');
  const projectTip = `${projectName} · ${workspaceShort}`;
  const sidebarHidden = ui.sidebarVisible === false;
  return `
    ${p2RoundBtn('sidebarLeft', 26, 13, 'data-action="toggle-sidebar"', sidebarHidden ? 'Показать проекты и чаты (Ctrl+0)' : 'Скрыть проекты и чаты (Ctrl+0)', 'nav')}
    <button id="topbarBreadcrumb" class="p2-breadcrumb" data-action="project-switcher-toggle" title="${escAttr(projectTip)} · нажмите, чтобы переключить">
      <span class="p2-breadcrumb-tile">${icon('folderFill', 10.5)}</span>
      <span class="p2-breadcrumb-project">${esc(projectName)}</span>
      <span class="p2-chev">${icon('chevronRight', 8.5)}</span>
      <span class="p2-breadcrumb-thread">${esc(threadTitle)}</span>
      <span class="p2-chev">${icon('chevronDown', 8)}</span>
    </button>
    ${readOnly ? `<span class="p2-badge warn readonly-badge" style="color:var(--accent)" title="Режим только чтения: агент не меняет файлы">${icon('eye', 9)}<span>Только чтение</span></span>` : ''}
    <button id="subagentsCounter" class="p2-counter${ui.subagentsOpen ? ' active' : ''}" data-action="subagents-toggle" title="Субагенты: ${agents.length} · нажмите, чтобы открыть список">${icon('people', 10.5)}<span>Субагенты ${agents.length}</span></button>
    <button id="jobsCounter" class="p2-counter${ui.jobsOpen ? ' active' : ''}" data-action="jobs-toggle" title="Фоновые задачи: ${jobs.length} · нажмите, чтобы открыть список">${icon('stack', 10.5)}<span>Фоновые задачи: ${jobs.length}</span></button>
    ${runningThread ? (() => {
      const paused = p2IsPausedThread(runningThread.id);
      return `<button class="p2-running-chip" data-action="thread-select" data-id="${escAttr(runningThread.id)}" title="Агент работает в фоне · «${escAttr(runningThread.title)}»${runningThread.archived ? ' · архив' : ''} · нажмите, чтобы открыть чат">${icon(paused ? 'pause' : 'ellipsis', 9.5)}<span>${paused ? 'Пауза · ' : 'Агент · '}${esc(String(runningThread.title || 'Агент').slice(0, 18))}</span></button>`;
    })() : ''}
    <span class="p2-topbar-space"></span>
    ${p2RoundBtn('panelSession', 26, 13, 'data-action="open-session"', 'Панель сессии', 'nav' + (sessionActive ? ' active' : ''))}
    ${p2RoundBtn('info', 26, 13, 'data-action="open-project-details"', project ? 'Настройки проекта' : 'Рабочая область', 'nav' + (projectActive ? ' active' : ''))}
    ${p2RoundBtn('sidebarRight', 26, 13, 'data-action="toggle-right-panel"', ui.rightBarVisible ? 'Скрыть правую панель (Ctrl+Alt+0)' : 'Показать правую панель (Ctrl+Alt+0)', 'nav' + (ui.rightBarVisible ? ' active' : ''))}`;
}

function p2RenderTopbar() {
  const el = document.getElementById('topbar');
  if (!el) return;
  p2ReconcileTabs();
  el.innerHTML = p2TopbarHTML();
}

function p2PopoverAnchoredHTML(key, anchorId, width, height, fallbackLeft, className, inner) {
  const anchor = p2AnchorByKey(key, anchorId);
  const placed = anchor ? p2PlacePopover(anchor, width, { prefer: 'below', height }) : null;
  const style = placed ? placed.style : `left:${fallbackLeft}px;top:40px;width:${Math.round(width)}px;`;
  return `<div class="p2-anchor-wrap" style="${style}">${p2CaretHTML(placed)}<div class="p2-popover ${className}">${inner}</div></div>`;
}

function p2ProjectSwitcherHTML() {
  if (!ui.projectSwitcherOpen) return '';
  const data = state.data;
  if (!data) return '';
  const projects = (data.projects || []).slice().sort((a, b) => String(b.lastOpenedAt || '').localeCompare(String(a.lastOpenedAt || '')));
  const selectedID = data.selectedProjectID || null;
  const rows = projects.map((p) => {
    const selected = selectedID === p.id;
    return `<div class="p2-ps-row${selected ? ' selected' : ''}" role="button" tabindex="0" aria-current="${selected}" data-action="p2-project-pick" data-id="${escAttr(p.id)}">
      <span class="p2-ps-tile accent">${esc(p2ProjectInitials(p))}</span>
      <span class="p2-ps-text"><span class="p2-ps-name">${esc(p.name)}</span><span class="p2-ps-path">${esc(p.path || '')}</span></span>
      <span class="p2-row-space"></span>
      ${selected ? `<span class="p2-ps-check">${icon('check', 10)}</span>` : ''}
    </div>`;
  }).join('');
  const workspaceSelected = selectedID === null;
  const workspaceRow = `<div class="p2-ps-row${workspaceSelected ? ' selected' : ''}" role="button" tabindex="0" aria-current="${workspaceSelected}" data-action="p2-project-pick" data-id="">
      <span class="p2-ps-tile">${icon('tray', 10.5)}</span>
      <span class="p2-ps-text"><span class="p2-ps-name">Рабочая область</span><span class="p2-ps-path">Без проекта · ${esc((state.runtime && state.runtime.defaultWorkspacePath) || '')}</span></span>
      <span class="p2-row-space"></span>
      ${workspaceSelected ? `<span class="p2-ps-check">${icon('check', 10)}</span>` : ''}
    </div>`;
  const active = selectedID ? projects.find((p) => p.id === selectedID) : null;
  return p2PopoverAnchoredHTML('projectSwitcher', 'topbarBreadcrumb', 286, 360, 54, 'p2-project-switcher', `
    <div class="p2-ps-label">ПРОЕКТ</div>
    ${projects.length ? rows : `<div class="p2-ps-empty">Откройте папку проекта, чтобы работать с её файлами и терминалом. Без проекта чаты работают в рабочей области по умолчанию.</div>`}
    ${workspaceRow}
    <div class="p2-div strong" style="margin:4px 0"></div>
    <div class="p2-ps-action" role="button" tabindex="0" data-action="project-add"><span class="p2-ps-action-ico">${icon('folderPlus', 11)}</span><span>Открыть папку…</span></div>
    ${active ? `<div class="p2-ps-action danger" role="button" tabindex="0" data-action="p2-project-remove" data-id="${escAttr(active.id)}"><span class="p2-ps-action-ico">${icon('x', 11)}</span><span>Убрать «${esc(active.name)}» из списка</span></div>` : ''}
  `);
}

function p2SubagentsPopoverHTML() {
  if (!ui.subagentsOpen) return '';
  const data = state.data;
  if (!data) return '';
  const thread = activeThreadOrNull();
  const runs = (data.subagentRuns || []).filter((r) => !thread || r.parentThreadID === thread.id);
  const inner = !runs.length
    ? `<div class="p2-pop-empty">
        <span class="p2-pop-empty-ico">${icon('people', 20)}</span>
        <div class="p2-pop-empty-title">Субагентов пока нет</div>
        <div class="p2-pop-empty-msg">Они появятся, когда агент вызовет subagent. Открыть чат субагента можно здесь же.</div>
      </div>`
    : `<div class="p2-pop-scroll"><div class="p2-sub-list">${runs.map((run) => {
        const color = run.status === 'running' ? P2_ACCENT : (run.status === 'failed' ? P2_RED : 'rgba(187,187,187,0.55)');
        const title = String(run.description || run.title || run.name || 'Субагент').trim();
        const subtitle = String(run.name || '').trim() || (run.status === 'running' ? 'выполняется…' : p2StatusLabel(run.status));
        const tokens = (run.usage && run.usage.total ? p2CompactCount(run.usage.total) : '0') + ' ток';
        const start = new Date(run.startedAt || 0).getTime();
        const end = run.finishedAt ? new Date(run.finishedAt).getTime() : Date.now();
        const duration = p2ShortDuration(Math.max(0, (end - start) / 1000));
        return `<div class="p2-sub-row" role="button" tabindex="0" data-action="p2-subagent-open" data-id="${escAttr(run.id)}" title="Открыть чат субагента «${escAttr(title)}» в правом сайдбаре">
          <span class="p2-sub-dot" style="background:${color}"></span>
          <span class="p2-sub-text"><span class="p2-sub-title">${esc(title)}</span><span class="p2-sub-sub">${esc(subtitle)}</span></span>
          <span class="p2-row-space"></span>
          <span class="p2-sub-meta"><span>${esc(tokens)}</span><span>${esc(duration)}</span></span>
          <span class="p2-chev">${icon('chevronRight', 10)}</span>
        </div>`;
      }).join('')}</div></div>`;
  const width = runs.length ? 400 : 340;
  return p2PopoverAnchoredHTML('subagents', 'subagentsCounter', width, 420, 420, 'p2-subagents', inner);
}

function p2JobsPopoverHTML() {
  if (!ui.jobsOpen) return '';
  const jobs = ((state.runtime && state.runtime.jobs) || []).slice().sort((l, r) => {
    const lr = l.status === 'running'; const rr = r.status === 'running';
    if (lr !== rr) return lr ? -1 : 1;
    return String(r.finishedAt || r.startedAt || '').localeCompare(String(l.finishedAt || l.startedAt || ''));
  });
  const running = jobs.filter((j) => j.status === 'running');
  const finished = jobs.filter((j) => j.status !== 'running');
  const jobRow = (job) => {
    const expanded = !!(ui.jobExpanded && ui.jobExpanded[job.id]);
    const isRunning = job.status === 'running';
    const failed = ['failed', 'timeout'].includes(job.status);
    const color = isRunning ? P2_ACCENT : (failed ? P2_RED : P2_GREEN);
    const stateText = isRunning ? 'выполняется' : (job.exitCode != null ? `exit code: ${job.exitCode}` : 'остановлена');
    const snap = ui.jobOutputs && ui.jobOutputs[job.id];
    const output = snap ? String(snap.output || '').trim() : '';
    let expandHTML = '';
    if (expanded) {
      const previewText = snap ? (output ? (output.length > 12000 ? output.slice(-12000) : output) : (isRunning ? 'Задача ещё выполняется — вывод появится позже.' : '(нет вывода)')) : 'Загружаю вывод…';
      expandHTML = `<div class="p2-job-expand">
        <pre class="p2-job-output">${esc(previewText)}</pre>
        <div class="p2-job-links">
          <button class="p2-link accent" data-action="p2-job-open" data-id="${escAttr(job.id)}">${icon('sidebarRight', 11.5)}<span>Открыть в правом сайдбаре</span></button>
          ${isRunning ? `<button class="p2-link danger" data-action="p2-job-kill" data-id="${escAttr(job.id)}">${icon('stop', 11.5)}<span>Остановить</span></button>` : ''}
        </div>
      </div>`;
    }
    return `<div class="p2-job${expanded ? ' expanded' : ''}">
      <div class="p2-job-row">
        <span class="p2-job-dot" style="background:${color}"></span>
        <span class="p2-job-kind">bash</span>
        <span class="p2-job-cmd" title="${escAttr(job.command || '')}">${esc(String(job.command || job.title || '').replace(/\s+/g, ' ').slice(0, 72))}</span>
        <span class="p2-row-space"></span>
        <span class="p2-job-state" style="${failed ? 'color:var(--red)' : ''}">${esc(stateText)}</span>
        <span class="p2-job-dur">${esc(p2ShortDuration(p2JobDuration(job)))}</span>
        <button class="p2-job-toggle" data-action="p2-job-toggle" data-id="${escAttr(job.id)}" title="${expanded ? 'Свернуть вывод' : 'Показать вывод'}" aria-label="${expanded ? 'Свернуть вывод' : 'Показать вывод'}">${icon(expanded ? 'chevronUp' : 'chevronDown', 9.5)}</button>
      </div>
      ${expandHTML}
    </div>`;
  };
  const inner = !jobs.length
    ? `<div class="p2-pop-empty">
        <span class="p2-pop-empty-ico">${icon('stack', 20)}</span>
        <div class="p2-pop-empty-title">Фоновых задач пока нет</div>
        <div class="p2-pop-empty-msg">Задачи появляются, когда агент запускает bash с run_in_background.</div>
      </div>`
    : `${running.length ? `<div class="p2-jobs-head running">${icon('chevronDown', 10)}<span>Выполняется ${running.length}</span></div>${running.map(jobRow).join('')}` : ''}
       ${finished.length ? `<div class="p2-jobs-head">${icon('chevronDown', 10)}<span>Закончено ${finished.length}</span><span class="p2-row-space"></span><button class="p2-jobs-clear" data-action="p2-jobs-clear">Очистить</button></div>${finished.map(jobRow).join('')}` : ''}`;
  return p2PopoverAnchoredHTML('jobs', 'jobsCounter', 580, 470, 540, 'p2-jobs', inner);
}

/* ---------------------------- Chat & transcript ---------------------------- */

function p2IsQuotaError(text) {
  return /(?:квот|лимит|бонус|check.?in|чек.?ин|429|quota|rate limit|too many requests)/i.test(String(text || ''));
}

function p2DescribeToolCall(name, argumentsJSON) {
  let args = {};
  try { args = argumentsJSON ? (typeof argumentsJSON === 'string' ? JSON.parse(argumentsJSON) : argumentsJSON) : {}; } catch { args = {}; }
  const s = (v) => (v == null ? '' : String(v));
  const clean = (v) => s(v).replace(/\s+/g, ' ').trim();
  const trunc = (v, n) => { const t = s(v); return t.length > n ? t.slice(0, n - 1) + '…' : t; };
  const urlSummary = (raw) => { try { const u = new URL(String(raw)); return u.host + (u.pathname && u.pathname !== '/' ? u.pathname.slice(0, 24) : ''); } catch { return trunc(raw, 34); } };
  switch (name) {
    case 'glob': return 'Поиск файлов · ' + s(args.pattern);
    case 'grep': case 'search_files': return 'Поиск по коду · ' + trunc(args.pattern, 34);
    case 'read': case 'read_file': case 'read_image': return 'Чтение · ' + (s(args.file_path) || s(args.path) || 'файл');
    case 'office_read': return 'Документ · ' + (s(args.file_path) || 'файл');
    case 'write': case 'write_file': return 'Запись · ' + (s(args.file_path) || s(args.path) || 'файл');
    case 'edit': case 'edit_file': return 'Правка · ' + (s(args.file_path) || s(args.path) || 'файл');
    case 'apply_patch': {
      const input = s(args.input);
      const files = [...input.matchAll(/\*\*\* (?:Add|Update|Delete|Move) File: (.+)/g)].map((m) => m[1].split('/').pop());
      return 'Patch · ' + (files.length ? files.join(', ') : 'изменения');
    }
    case 'str_replace_editor': return 'Редактор · ' + (s(args.command) || 'view') + ' · ' + trunc(args.path || 'файл', 34);
    case 'bash': case 'run_command':
      if (args.description) return 'Bash · ' + trunc(args.description, 48);
      return 'Bash · ' + trunc(clean(args.command), 48);
    case 'pwsh':
      if (args.description) return 'PowerShell · ' + trunc(args.description, 48);
      return 'PowerShell · ' + trunc(clean(args.command), 48);
    case 'run_code': {
      if (args.description) return 'PTC · ' + trunc(args.description, 44);
      const first = s(args.code).split('\n')[0] || '';
      return 'PTC · ' + trunc(clean(first), 44);
    }
    case 'job_list': return 'Фоновые задачи';
    case 'job_output': case 'job_kill': return (name === 'job_kill' ? 'Остановка задачи · ' : 'Вывод задачи · ') + s(args.job_id);
    case 'web_fetch': case 'fetch_url': return 'Веб-запрос · ' + urlSummary(args.url);
    case 'web_search': return 'Поиск в интернете · ' + trunc(Array.isArray(args.queries) ? args.queries[0] : args.query, 40);
    case 'show_in_browser': return 'Браузер · ' + urlSummary(args.url);
    case 'browser_open': return 'Открыть в браузере · ' + urlSummary(args.url);
    case 'browser_snapshot': return 'Снимок страницы';
    case 'browser_click': return 'Клик · ' + (s(args.ref) || trunc(args.selector, 36) || (args.x != null ? `${args.x}, ${args.y}` : 'по странице'));
    case 'browser_type': return 'Ввод · ' + trunc(args.ref || args.selector || 'поле', 30);
    case 'browser_press': return 'Клавиша · ' + trunc(args.key, 32);
    case 'browser_scroll': return 'Прокрутка · ' + (s(args.direction) || 'вниз');
    case 'browser_screenshot': return 'Скриншот браузера';
    case 'browser_wait': return 'Ожидание · ' + trunc(args.target || args.selector || 'загрузки', 32);
    case 'todo_write': {
      const todos = Array.isArray(args.todos) ? args.todos : [];
      const done = todos.filter((t) => t.status === 'completed').length;
      return `Задачи · ${done}/${todos.length} выполнено`;
    }
    case 'ask_user_question': {
      const qs = Array.isArray(args.questions) ? args.questions : [];
      return 'Вопрос пользователю · ' + trunc(qs[0] && qs[0].question, 40);
    }
    case 'present': return 'Результаты · ' + (Array.isArray(args.files) && args.files[0] ? s(args.files[0].path) : 'файлы');
    case 'subagent': return 'Субагент · ' + trunc(args.description, 42);
    case 'skill': return 'Навык · ' + s(args.name);
    case 'plugin_manager': return 'Плагины · ' + s(args.action);
    case 'mcp_list': return 'MCP · ' + trunc(args.server || 'серверы', 32);
    case 'mcp_call': return 'MCP · ' + trunc((args.server || '?') + ' / ' + (args.tool || '?'), 44);
    case 'team_tasks': return 'Team tasks · ' + s(args.action);
    case 'list_session': return 'Локальные чаты';
    case 'list_workspace': return 'Проекты';
    case 'list_agents': return 'Агенты';
    case 'list_files': return 'Просмотр файлов · ' + (s(args.path) || '.');
    default: return name || 'Инструмент';
  }
}

function p2IsRiskyCall(call) {
  if (call.name !== 'bash' && call.name !== 'pwsh') return false;
  try {
    const args = typeof call.arguments === 'string' ? JSON.parse(call.arguments || '{}') : (call.arguments || {});
    return /(?:^|[;&|\s])(rm|mv|dd|truncate|chmod|chown|kill|pkill|git\s+(?:reset|clean|checkout|rebase))(?=[\s;&|]|$)/i.test(String(args.command || ''));
  } catch { return false; }
}

function p2RenderToolCallHTML(call) {
  const running = call.result == null || call.result === '';
  const isError = !!call.isError;
  const color = isError ? 'var(--red)' : (running ? 'var(--accent)' : 'var(--green)');
  const expanded = isError || running;
  const duration = Number(call.durationMs);
  let statusText = running ? 'Выполняется…' : (isError ? 'Ошибка' : 'Готово');
  if (!running && Number.isFinite(duration) && duration > 0) {
    statusText += ' · ' + (duration < 1000 ? duration + ' мс' : (duration / 1000).toFixed(1) + ' с');
  }
  const result = call.result == null ? null : String(call.result);
  const shownResult = result == null ? '' : (result.length > 14000 ? result.slice(0, 14000) + '\n… вывод обрезан' : result);
  const argsText = p2DescribeToolCall(call.name, call.arguments);
  const risky = p2IsRiskyCall(call);
  return `<div class="p2-tool${expanded ? ' expanded' : ''}${isError ? ' error' : ''}" data-tool-id="${escAttr(call.id || '')}">
    <button class="p2-tool-head" data-action="p2-tool-toggle" aria-expanded="${expanded}">
      <span class="p2-tool-status" style="color:${color};border-color:${isError ? 'rgba(255,121,118,0.16)' : 'var(--hairline)'};background:${isError ? 'rgba(255,121,118,0.13)' : (running ? 'rgba(255,218,108,0.13)' : 'rgba(139,229,174,0.13)')}">${icon(toolIconName(call.name), 10.5)}</span>
      <span class="p2-tool-text">
        <span class="p2-tool-name">${esc(argsText)}</span>
        <span class="p2-tool-meta"><span style="color:${color}">${esc(statusText)}</span>${risky ? `<span class="p2-tool-risk" title="Разрушительная команда — проверьте результат">${icon('alert', 10)}<span>риск</span></span>` : ''}</span>
      </span>
      <span class="p2-row-space"></span>
      ${running ? p2Pulse(26) : `<span class="p2-tool-mark" style="color:${color}">${icon(isError ? 'x' : 'check', 10)}</span>`}
      <span class="p2-tool-chev${expanded ? ' open' : ''}">${icon('chevronDown', 8.5)}</span>
    </button>
    <div class="p2-tool-body"${expanded ? '' : ' hidden'}>
      ${result != null ? `
        <div class="p2-tool-result-head">
          <span class="p2-mono-label">Результат</span>
          <span class="p2-row-space"></span>
          ${call.outputPath ? p2Pill('Открыть полный вывод', 'doc', 'glass', true, `data-action="open-full-output" data-path="${escAttr(call.outputPath)}"`) : ''}
          ${p2CopyPill(result, 'Копировать результат')}
        </div>
        <pre class="p2-tool-result" style="${isError ? 'color:rgba(255,121,118,0.92)' : ''}">${esc(shownResult)}</pre>` : `
        <div class="p2-tool-running">${p2Pulse(28)}<span>Выполняется…</span></div>`}
    </div>
  </div>`;
}

function p2ReasoningHeaderHTML(message, thread) {
  const streaming = isAgentRunning(thread.id) && thread.messages && thread.messages[thread.messages.length - 1] && thread.messages[thread.messages.length - 1].id === message.id;
  const paused = p2IsPausedThread(thread.id);
  const hasReasoning = !!(message.reasoning && String(message.reasoning).trim());
  const hasTools = Array.isArray(message.toolCalls) && message.toolCalls.length > 0;
  const shows = hasReasoning || hasTools || (streaming && !message.text);
  if (!shows) return '';
  const started = new Date(message.createdAt || Date.now()).getTime();
  const ended = message.finishedAt ? new Date(message.finishedAt).getTime() : Date.now();
  const seconds = Math.max(0, Math.floor((ended - started) / 1000));
  const active = streaming && !paused;
  const phrase = paused ? 'Пауза' : (active ? REASONING_PHRASES[Math.floor(seconds / 4) % REASONING_PHRASES.length] : 'Размышления');
  const showTime = active || paused || !!message.finishedAt;
  return `<button class="p2-reasoning${active ? ' active' : ''}${paused ? ' paused' : ''}" data-action="open-thoughts" data-id="${escAttr(message.id || '')}" title="Открыть размышления в правой панели" aria-label="${active ? 'Размышления, идёт' : 'Размышления'}">
    <span class="p2-thinking">${thinkingGlyph(21)}</span>
    <span class="p2-reasoning-text">${esc(phrase)}</span>
    ${showTime ? `<span class="p2-reasoning-time">· ${reasoningClock(seconds)}</span>` : ''}
    <span class="p2-reasoning-chev">${icon('chevronRight', 8.5)}</span>
  </button>`;
}

function p2ErrorCardHTML(message, thread) {
  const notice = message.errorNotice || message.text || 'Ошибка запроса';
  let heading = 'Ошибка запроса';
  if (notice.startsWith('Приложение было закрыто')) heading = 'Запрос прерван';
  else if (/остановлен/i.test(notice) || notice === 'Пауза') heading = 'Остановлено';
  else if (notice.includes('таймаут') || notice.includes('перестал присылать') || /соединение|обрыв/i.test(notice)) heading = 'Соединение прервано';
  const hasPartial = !!(message.text || message.reasoning);
  return `<div class="p2-error-card">
    <div class="p2-error-title">${esc(heading)}</div>
    <div class="p2-error-text">${esc(notice)}</div>
    <div class="p2-error-actions">
      ${hasPartial ? p2Pill('Продолжить', 'play', 'accent', true, `data-action="continue-turn" data-thread="${escAttr(thread.id)}"`) : ''}
      ${p2Pill('Повторить', 'refresh', 'glass', true, `data-action="retry-turn" data-thread="${escAttr(thread.id)}"`)}
      ${p2IsQuotaError(notice) ? p2Pill('Чек Ин', 'check', 'accent', true, 'data-action="limits-checkin"') : ''}
      ${p2Pill('Диагностика', 'copy', 'glass', true, 'data-action="copy-diagnostics"')}
      ${p2Pill('Журнал', 'file', 'glass', true, 'data-action="open-logs"')}
      ${notice ? p2CopyPill(notice, 'Копировать ошибку') : ''}
    </div>
  </div>`;
}

function p2UserAttachmentChip(att) {
  const isImage = att.kind === 'image' && (att.url || att.dataUrl);
  const preview = isImage
    ? `<img class="attach-thumb" src="${escAttr(att.url || att.dataUrl)}" alt="">`
    : icon(att.kind === 'image' ? 'image' : (att.kind === 'text' ? 'doc' : 'paperclip'), 9.5);
  return `<span class="p2-user-attach">${preview}<span class="p2-user-attach-name">${esc(att.name || '')}${att.size ? ` · ${esc(formatBytes(att.size))}` : ''}</span></span>`;
}

function p2RenderMessageHTML(message, thread) {
  if (message.role === 'user') {
    const attachments = Array.isArray(message.attachments) ? message.attachments : [];
    const attach = attachments.length ? `<div class="p2-user-attaches">${attachments.map(p2UserAttachmentChip).join('')}</div>` : '';
    const copyValue = message.text || attachments.map((a) => a.path || '').filter(Boolean).join('\n');
    return `<div class="message-row user" data-message-id="${escAttr(message.id)}">
      <div class="p2-user-bubble">${attach}${message.text ? `<div class="p2-user-text">${esc(message.text)}</div>` : ''}</div>
      <div class="p2-user-meta">
        <span>${esc(formatTime(message.createdAt))}</span>
        <button class="p2-copypill" data-action="copy-message" data-id="${escAttr(message.id)}" title="Копировать сообщение" aria-label="Копировать сообщение">${icon('copy', 11)}</button>
      </div>
    </div>`;
  }
  const streaming = isAgentRunning(thread.id) && thread.messages && thread.messages[thread.messages.length - 1] && thread.messages[thread.messages.length - 1].id === message.id;
  const hasReasoning = !!(message.reasoning && String(message.reasoning).trim());
  const hasTools = Array.isArray(message.toolCalls) && message.toolCalls.length > 0;
  const pureError = message.isError && !hasReasoning && !hasTools && !!message.text && message.errorNotice == null;
  const body = [];
  const reasoning = p2ReasoningHeaderHTML(message, thread);
  if (reasoning) body.push(reasoning);
  if (message.text && !pureError) {
    body.push(`<div class="markdown p2-answer">${renderMarkdown(message.text)}${streaming ? '<span class="stream-caret"></span>' : ''}</div>`);
  }
  if (message.isError) body.push(p2ErrorCardHTML(message, thread));
  const usage = message.usage;
  if (!streaming && !message.isError && message.text) {
    body.push(`<div class="p2-msg-footer">
      <button class="p2-copypill" data-action="copy-message" data-id="${escAttr(message.id)}" title="Копировать" aria-label="Копировать">${icon('copy', 11)}</button>
      <button class="p2-speaker" data-action="speak-message" data-id="${escAttr(message.id)}" title="Озвучить ответ" aria-label="Озвучить ответ">${icon('speaker', 11)}</button>
      ${usage && usage.total ? `<span class="p2-msg-meta">${esc(String(usage.total))} токенов</span>` : ''}
      <span class="p2-msg-meta" title="Время сообщения (местное)">${esc(formatTime(message.createdAt))}</span>
    </div>`);
  }
  return `<div class="message-row assistant" data-message-id="${escAttr(message.id)}">${body.join('')}</div>`;
}

function p2ChatFindBarHTML() {
  if (!ui.chatFind || !ui.chatFind.open) return '';
  return `<div class="chat-find p2-chat-find" role="search" aria-label="Поиск по чату">
    <input id="chatFindInput" class="field" value="${escAttr(ui.chatFind.query || '')}" placeholder="Найти в чате" aria-label="Найти в чате" autocomplete="off">
    <span id="chatFindCount" class="p2-chat-find-count" aria-live="polite">0</span>
    <button class="p2-mini" data-action="find-prev" title="Предыдущее совпадение" aria-label="Предыдущее совпадение">↑</button>
    <button class="p2-mini" data-action="find-next" title="Следующее совпадение" aria-label="Следующее совпадение">↓</button>
    <button class="p2-mini" data-action="find-close" title="Закрыть поиск" aria-label="Закрыть поиск">✕</button>
  </div>`;
}

function p2RequestRailHTML(messages) {
  const userMessages = messages.map((m, index) => ({ m, index })).filter((item) => item.m.role === 'user');
  if (userMessages.length <= 1) return '';
  const requests = userMessages.map((item, i) => ({ index: item.index, id: item.m.id, number: i + 1, text: String(item.m.text || '').replace(/\s+/g, ' ').trim(), at: item.m.createdAt }));
  const activeIndex = requests.findIndex((r) => r.id === ui.p2ActiveRequestID);
  const active = activeIndex >= 0 ? activeIndex : requests.length - 1;
  const spacing = requests.length > 60 ? 1 : (requests.length > 36 ? 2 : 3);
  const ticks = requests.map((r, i) => {
    const isActive = i === active;
    const width = isActive ? 18 : Math.min(16, 8 + Math.max(0, Math.floor(r.text.length / 18)));
    return `<button class="p2-tick${isActive ? ' active' : ''}" data-action="jump-message" data-index="${r.index}" data-id="${escAttr(r.id)}" style="width:${width}px;height:${isActive ? 2.8 : 2}px" title="Запрос ${r.number} из ${requests.length}: ${escAttr(r.text.slice(0, 140))}" aria-label="Запрос ${r.number} из ${requests.length}: ${escAttr(r.text.slice(0, 140))}">
      <span class="p2-tick-preview">
        <span class="p2-tick-preview-head"><span class="p2-tick-preview-title">Запрос ${r.number} из ${requests.length}</span><span class="p2-tick-preview-time">${esc(formatTime(r.at))}</span></span>
        <span class="p2-tick-preview-text">${esc(r.text.slice(0, 260))}</span>
      </span>
    </button>`;
  }).join('');
  return `<div class="p2-reqrail" style="gap:${spacing}px">${ticks}</div>`;
}

function p2RenderChatParity() {
  const content = document.getElementById('content');
  if (!content) return;
  const main = document.getElementById('main');
  if (main) main.classList.toggle('main-changes', (ui.mainPane || 'chat') === 'changes');
  if (ui.mainPane === 'changes') {
    content.innerHTML = p2ChangesPaneHTML();
    return;
  }
  const thread = activeThreadOrNull();
  const previousScroll = content.scrollTop;
  const previousThreadID = ui.chatScroll && ui.chatScroll.threadID;
  const wasNearBottom = content.scrollHeight - content.scrollTop - content.clientHeight < 180;
  if (!thread || !thread.messages || !thread.messages.length) {
    content.innerHTML = `<div class="p2-hero-host">${p2RenderHero()}</div>`;
    return;
  }
  const messages = thread.messages;
  const limit = Math.max(20, Number(ui.messageLimit) || 60);
  const start = Math.max(0, messages.length - limit);
  const shown = messages.slice(start);
  const rows = shown.map((m) => p2RenderMessageHTML(m, thread)).join('');
  const older = start > 0 ? `<button class="p2-older" data-action="load-more-messages">${p2Pulse(24)}<span>Загружаю предыдущие… ещё ${start}</span></button>` : '';
  content.innerHTML = `<div class="p2-chat-wrap">${p2ChatFindBarHTML()}<div class="p2-transcript">${older}${rows}</div>${p2RequestRailHTML(messages)}<button class="p2-scroll-bottom" data-action="scroll-bottom" title="К последнему сообщению" hidden>${icon('chevronDown', 14)}<span>Вниз</span></button></div>`;
  const sameThread = previousThreadID === thread.id;
  if (wasNearBottom || (isAgentRunning(thread.id) && sameThread && wasNearBottom)) content.scrollTop = content.scrollHeight;
  else if (sameThread) content.scrollTop = previousScroll;
  const away = content.scrollHeight - content.scrollTop - content.clientHeight > 220;
  const bottomButton = content.querySelector('.p2-scroll-bottom');
  if (bottomButton) bottomButton.hidden = !away;
  ui.chatScroll = { threadID: thread.id, top: content.scrollTop };
  if (ui.chatFind && ui.chatFind.open) {
    bindChatFindEvents();
    refreshChatFind();
  }
}

/* ---------------------------- Hero ---------------------------- */

function p2RenderHero() {
  const data = state.data || {};
  const config = data.config || {};
  const projects = data.projects || [];
  const project = selectedProject();
  const hasKey = !!(config.apiKey && config.apiKey.trim());
  const showConnect = !hasKey;
  const showOpenProject = !project && !projects.length;
  const prompts = [
    ['grid', 'Изучи проект', 'Изучи структуру проекта и коротко опиши, как он устроен. Предложи следующий шаг.'],
    ['bug', 'Найди баг', 'Проверь проект на явные баги и проблемы. Найди самую важную и исправь её, затем проверь изменение.'],
    ['shield', 'Напиши тесты', 'Добавь тесты для ключевой логики проекта и запусти их. Если тесты уже есть — проверь, чего не хватает.'],
    ['hammer', 'Собери проект', 'Собери проект, исправь ошибки сборки и покажи результат.']
  ];
  const workspaceError = data.config && data.config.defaultWorkspaceError;
  return `<div class="p2-hero">
    <div class="p2-hero-spacer"></div>
    <img class="hero-logo p2-hero-logo" src="../../assets/melon.svg" alt="">
    <div class="hero-brand p2-hero-brand">Melon Harness</div>
    <h1 class="p2-hero-title">Что будем делать?</h1>
    <p class="p2-hero-sub">Опишите задачу — агент изучит проект, внесёт правки и проверит результат.</p>
    ${(showConnect || showOpenProject) ? `<div class="p2-hero-actions">
      ${showConnect ? p2Pill('Подключить Melon API', 'key', 'accent', false, 'data-action="hero-connect"') : ''}
      ${showOpenProject ? p2Pill('Открыть папку проекта', 'folder', 'glass', false, 'data-action="project-add"') : ''}
    </div>` : ''}
    <div class="quick-prompts p2-hero-prompts">
      ${prompts.map(([ico, label, text]) => `<button class="p2-prompt-pill" data-action="quick-prompt" data-text="${escAttr(text)}" title="${escAttr(text)}">${icon(ico, 11.5)}<span>${esc(label)}</span></button>`).join('')}
    </div>
    ${workspaceError ? `<div class="p2-hero-error">${esc(workspaceError)}</div>` : ''}
    <div class="p2-hero-spacer"></div>
  </div>`;
}

/* ---------------------------- Bars above composer ---------------------------- */

function p2ChangesPillHTML() {
  const thread = activeThreadOrNull();
  if (!thread || isAgentRunning(thread.id)) return '';
  const added = Number(thread.diffAdded) || 0;
  const removed = Number(thread.diffRemoved) || 0;
  if (added + removed <= 0) return '';
  return `<button class="p2-changes-pill" data-action="open-panel" data-panel="changes" title="Открыть изменения">
    <span class="p2-diff-add">+${added}</span>
    <span class="p2-diff-del">−${removed}</span>
    <span class="p2-changes-text">строк изменено</span>
    <span class="p2-row-space"></span>
    <span class="p2-chev">${icon('chevronRight', 8.5)}</span>
  </button>`;
}

function p2TodoBarHTML() {
  const thread = activeThreadOrNull();
  const todos = (thread && thread.todos) || [];
  if (!todos.length) return '';
  const norm = (s) => (s === 'inProgress' ? 'in_progress' : s);
  const done = todos.filter((t) => norm(t.status) === 'completed').length;
  const active = todos.filter((t) => norm(t.status) === 'in_progress').length;
  const running = isAgentRunning(thread.id) && !p2IsPausedThread(thread.id);
  const paused = isAgentRunning(thread.id) && p2IsPausedThread(thread.id);
  const remaining = Math.max(0, todos.length - done);
  let subtitle = done === todos.length ? `Выполнено ${done} из ${todos.length}` : `Выполнено ${done} из ${todos.length} · осталось ${remaining}`;
  if (running) {
    if (paused) subtitle = `Выполнено ${done} из ${todos.length} · пауза`;
    else if (active > 0) subtitle = `Выполнено ${done} из ${todos.length} · в работе ${active}`;
  }
  const progress = todos.length ? done / todos.length : 0;
  const width = progress <= 0 ? 0 : Math.max(4, 72 * progress);
  const expanded = !!ui.p2TodoExpanded;
  const rows = todos.map((item) => {
    const st = norm(item.status);
    const ico = st === 'completed' ? 'check' : (st === 'in_progress' ? 'circleDot' : 'circle');
    const color = st === 'pending' ? 'var(--tertiary)' : (st === 'in_progress' ? 'var(--accent)' : 'var(--green)');
    return `<div class="p2-todo-row" style="${st === 'in_progress' ? 'background:rgba(255,218,108,0.06)' : ''}">
      <span class="p2-todo-ico" style="color:${color}">${icon(ico, 10.5)}</span>
      <span class="p2-todo-text" style="${st === 'completed' ? 'color:var(--tertiary);text-decoration:line-through' : 'color:var(--secondary)'}">${esc(item.content || '')}</span>
    </div>`;
  }).join('');
  return `<div class="p2-bar p2-todo-bar${expanded ? ' expanded' : ''}">
    <button class="p2-bar-head" data-action="p2-todo-toggle" title="Список задач агента (todo_write)">
      <span class="p2-bar-ico accent">${icon('checklist', 11.5)}</span>
      <span class="p2-bar-text"><span class="p2-bar-title">Задачи</span><span class="p2-bar-sub">${esc(subtitle)}</span></span>
      <span class="p2-row-space"></span>
      <span class="p2-todo-progress"><span class="p2-todo-progress-fill" style="width:${width}px"></span></span>
      <span class="p2-tool-chev${expanded ? ' open' : ''}">${icon('chevronDown', 8.5)}</span>
    </button>
    ${expanded ? `<div class="p2-div strong"></div><div class="p2-todo-list">${rows}</div>` : ''}
  </div>`;
}

function p2PresentedBarHTML() {
  const thread = activeThreadOrNull();
  const files = (thread && thread.presentedFiles) || [];
  if (!files.length) return '';
  const iconFor = (name) => {
    const ext = String(name || '').split('.').pop().toLowerCase();
    if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'svg'].includes(ext)) return 'image';
    if (['md', 'txt', 'rtf'].includes(ext)) return 'doc';
    if (['json', 'jsonl', 'yml', 'yaml', 'toml'].includes(ext)) return 'braces';
    if (['sh', 'zsh', 'bash'].includes(ext)) return 'terminal';
    if (['html', 'htm'].includes(ext)) return 'globe';
    return 'file';
  };
  return `<div class="p2-bar p2-presented-bar">
    <div class="p2-bar-head static">
      <span class="p2-bar-ico green">${icon('shippingbox', 11.5)}</span>
      <span class="p2-bar-text"><span class="p2-bar-title">Результаты</span><span class="p2-bar-sub">${files.length === 1 ? '1 файл · откроется в просмотрщике' : `${files.length} файла · откроются в просмотрщике`}</span></span>
      <span class="p2-row-space"></span>
      ${p2IconBtn('x', 25, 8.5, 'data-action="presented-clear"', 'Скрыть результаты')}
    </div>
    <div class="p2-presented-pills">
      ${files.map((path) => {
        const name = String(path).split('/').pop();
        const shown = name.length > 28 ? name.slice(0, 27) + '…' : name;
        return `<button class="p2-presented-pill" data-action="open-doc" data-path="${escAttr(path)}" title="${escAttr(path + ' · нажмите, чтобы открыть')}">${icon(iconFor(name), 10.5)}<span>${esc(shown)}</span>${icon('chevronRight', 8)}</button>`;
      }).join('')}
    </div>
  </div>`;
}

function p2QueuePlural(count) {
  const mod10 = count % 10; const mod100 = count % 100;
  if (mod10 === 1 && mod100 !== 11) return `${count} сообщение`;
  if (mod10 >= 2 && mod10 <= 4 && !(mod100 >= 12 && mod100 <= 14)) return `${count} сообщения`;
  return `${count} сообщений`;
}

function p2RenderQueueCard() {
  const host = document.getElementById('queueCard');
  if (!host) return;
  const thread = activeThreadOrNull();
  const queue = (thread && thread.queue) || [];
  if (!queue.length) { host.innerHTML = ''; return; }
  const first = queue[0];
  const expanded = !!ui.queueExpanded;
  const rows = queue.map((item, index) => `<div class="p2-queue-row">
      <span class="p2-queue-index">${index + 1}</span>
      <span class="p2-queue-row-text">${esc(item.text || '')}</span>
      <span class="p2-row-space"></span>
      ${p2IconBtn('pencil', 25, 9.5, `data-action="queue-edit" data-id="${escAttr(item.id)}"`, 'Вернуть в поле ввода')}
      ${p2IconBtn('x', 25, 8.8, `data-action="queue-remove" data-id="${escAttr(item.id)}"`, 'Убрать из очереди')}
    </div>`).join('');
  host.innerHTML = `<div class="p2-bar p2-queue-bar">
    <div class="p2-bar-head" data-action="queue-toggle" title="${queue.length > 1 ? `Нажмите, чтобы показать всю очередь (${queue.length})` : 'Нажмите, чтобы раскрыть очередь'}">
      <span class="p2-queue-ico">${icon('return', 10.5)}</span>
      <span class="p2-bar-text">
        <span class="p2-queue-head-line"><span class="p2-mono-label">В ОЧЕРЕДИ</span>${queue.length > 1 ? `<span class="p2-queue-count">${esc(p2QueuePlural(queue.length))}</span>` : ''}</span>
        <span class="p2-bar-title p2-queue-preview">${esc(first.text || '')}</span>
      </span>
      <span class="p2-row-space"></span>
      <span class="p2-queue-chev">${icon(expanded ? 'chevronUp' : 'chevronDown', 9)}</span>
      ${p2IconBtn('pencil', 27, 10, `data-action="queue-edit" data-id="${escAttr(first.id)}"`, 'Вернуть в поле ввода')}
      ${p2IconBtn('x', 27, 9.5, `data-action="queue-remove" data-id="${escAttr(first.id)}"`, 'Убрать из очереди')}
    </div>
    ${expanded ? `<div class="p2-queue-div"></div><div class="p2-queue-list">${rows}</div>` : ''}
  </div>`;
}

function p2RenderPresentedRow() {
  const host = document.getElementById('presentedRow');
  if (!host) return;
  host.innerHTML = p2PresentedBarHTML();
}

function p2RenderGoalBar() {
  const host = document.getElementById('goalBar');
  if (!host) return;
  const thread = activeThreadOrNull();
  const goal = thread && thread.goal ? String(thread.goal) : '';
  if (!goal) { host.innerHTML = ''; return; }
  const done = !!thread.goalDone;
  host.innerHTML = `<div class="p2-bar p2-goal-bar">
    <span class="p2-goal-ico" style="color:${done ? 'var(--green)' : 'var(--accent)'}">${icon('flag', 11)}</span>
    <span class="p2-bar-text"><span class="p2-mono-label">${done ? 'ЦЕЛЬ ВЫПОЛНЕНА' : 'ЦЕЛЬ'}</span><span class="p2-goal-text">${esc(goal)}</span></span>
    <span class="p2-row-space"></span>
    ${done ? '' : p2Pill('Готово', 'check', 'glass', true, 'data-action="goal-complete"')}
    ${p2IconBtn('x', 24, 8.5, 'data-action="goal-clear"', 'Убрать цель')}
  </div>`;
}

function p2RenderPlanApprovalBar() {
  const host = document.getElementById('planApprovalBar');
  if (!host) return;
  const thread = activeThreadOrNull();
  const config = (state.data && state.data.config) || {};
  if (!config.planMode || !thread || thread.planApproved || !(thread.messages || []).length) { host.innerHTML = ''; return; }
  host.innerHTML = `<div class="p2-bar p2-plan-bar">
    <span class="p2-goal-ico" style="color:var(--accent)">${icon('checklist', 12)}</span>
    <span class="p2-bar-text"><span class="p2-bar-title">Режим плана</span><span class="p2-bar-sub">Пока план не утверждён, инструменты записи скрыты</span></span>
    <span class="p2-row-space"></span>
    ${p2Pill('Утвердить план', 'check', 'accent', true, 'data-action="plan-approve"')}
  </div>`;
}

function p2RenderPausedBar() {
  const host = document.getElementById('pausedBar');
  if (!host) return;
  const thread = activeThreadOrNull();
  if (!thread || !isAgentRunning(thread.id) || !p2IsPausedThread(thread.id)) { host.innerHTML = ''; return; }
  host.innerHTML = `<div class="p2-paused-bar">
    <span class="p2-paused-ico">${icon('pause', 10)}</span>
    <span class="p2-paused-text">Агент на паузе</span>
    <span class="p2-row-space"></span>
    ${p2Pill('Продолжить', 'play', 'accent', true, 'data-action="agent-pause-toggle"')}
    ${p2Pill('Остановить', 'stop', 'glass', true, 'data-action="stop-agent"')}
  </div>`;
}

function p2EnsureQuestionDraft() {
  if (!ui.question) return;
  if (ui.p2QuestionID !== ui.question.id) {
    ui.p2QuestionID = ui.question.id;
    ui.questionSelections = {};
    ui.questionCustom = {};
  }
  if (!ui.questionCustom || typeof ui.questionCustom !== 'object') ui.questionCustom = {};
}

function p2RenderQuestionCard() {
  const host = document.getElementById('questionCard');
  if (!host) return;
  if (!ui.question) { host.innerHTML = ''; return; }
  p2EnsureQuestionDraft();
  const questions = ui.question.questions || [];
  const qidOf = (q, index) => q.id || q.question || String(index);
  const optionOf = (opt) => (typeof opt === 'string' ? { label: opt, detail: '' } : { label: opt.label || opt.text || String(opt), detail: opt.description || opt.detail || '' });
  const answerOf = (q, qid) => {
    const sel = ui.questionSelections[qid];
    const chosen = Array.isArray(sel) ? sel : (sel ? [sel] : []);
    const custom = String((ui.questionCustom && ui.questionCustom[qid]) || '').trim();
    if (q.multi_select) {
      const labels = (q.options || []).map(optionOf).filter((o) => chosen.includes(o.label)).map((o) => o.label);
      if (custom) labels.push(custom);
      return labels.length ? labels : null;
    }
    if (chosen.length) return chosen[0];
    return custom || null;
  };
  const hasAny = questions.some((q, i) => !!answerOf(q, qidOf(q, i)));
  const cards = questions.map((q, index) => {
    const qid = qidOf(q, index);
    const sel = ui.questionSelections[qid];
    const chosen = Array.isArray(sel) ? sel : (sel ? [sel] : []);
    const custom = (ui.questionCustom && ui.questionCustom[qid]) || '';
    const options = (Array.isArray(q.options) ? q.options : []).map(optionOf);
    const optionHTML = options.length ? `<div class="p2-q-options">${options.map((opt) => {
      const isSelected = chosen.includes(opt.label);
      const selIco = q.multi_select ? (isSelected ? 'check' : 'square') : (isSelected ? 'circleDot' : 'circle');
      return `<button class="p2-q-option${isSelected ? ' selected' : ''}" data-action="question-option" data-qid="${escAttr(qid)}" data-value="${escAttr(opt.label)}" title="${escAttr(opt.detail || opt.label)}">
        <span class="p2-q-radio" style="color:${isSelected ? 'var(--accent)' : 'var(--tertiary)'}">${icon(selIco, 12)}</span>
        <span class="p2-q-option-text"><span class="p2-q-label">${esc(opt.label)}</span>${opt.detail ? `<span class="p2-q-detail">${esc(opt.detail)}</span>` : ''}</span>
      </button>`;
    }).join('')}</div>` : '';
    return `<div class="p2-q-card">
      ${q.header ? `<div class="p2-q-header">${esc(String(q.header).toUpperCase())}</div>` : ''}
      <div class="p2-q-question">${esc(q.question || '')}</div>
      ${optionHTML}
      <input class="p2-q-input" data-question-input="${escAttr(qid)}" value="${escAttr(custom)}" placeholder="${options.length ? 'Свой ответ (необязательно)' : 'Ваш ответ…'}" autocomplete="off">
    </div>`;
  }).join('');
  host.innerHTML = `<div class="p2-question-card">
    <div class="p2-question-head">
      <span class="p2-question-ico">${icon('question', 11.5)}</span>
      <span class="p2-bar-text"><span class="p2-q-title">Вопрос от Melon</span><span class="p2-q-sub">Ответ нужен агенту, чтобы продолжить</span></span>
      <span class="p2-row-space"></span>
      ${p2Badge(questions.length === 1 ? '1 вопрос' : `${questions.length} вопроса`, 'var(--accent)', { mono: true })}
    </div>
    <div class="p2-div strong"></div>
    <div class="p2-question-scroll">${cards}</div>
    <div class="p2-div strong"></div>
    <div class="p2-question-foot">
      <span class="p2-q-hint">${hasAny ? 'Ответы готовы к отправке' : 'Выберите вариант или впишите свой ответ'}</span>
      <span class="p2-row-space"></span>
      ${p2Pill('Пропустить', 'forward', 'glass', true, 'data-action="question-skip"', 'Не отвечать и дать агенту продолжить')}
      <button class="p2-pill accent compact" data-action="question-submit" ${hasAny ? '' : 'disabled'} title="Отправить ответ агенту"><span>Ответить</span>${icon('send', 10.5)}</button>
    </div>
  </div>`;
}

function p2RenderContextExtras() {
  const changesHost = document.getElementById('changesPillHost');
  if (changesHost) changesHost.innerHTML = p2ChangesPillHTML();
  const todoHost = document.getElementById('todoStrip');
  if (todoHost) todoHost.innerHTML = p2TodoBarHTML();
  p2RenderPresentedRow();
  p2RenderQueueCard();
  p2RenderPausedBar();
  p2RenderGoalBar();
  p2RenderPlanApprovalBar();
  p2RenderQuestionCard();
}

/* ---------------------------- Composer ---------------------------- */

function p2UpdateSendButtonOnly() {
  const btn = document.getElementById('sendButton');
  if (!btn) return;
  const thread = activeThreadOrNull();
  const runningThisChat = !!thread && isAgentRunning(thread.id);
  const paused = runningThisChat && p2IsPausedThread(thread.id);
  const hasText = String(ui.composerDraft || '').trim().length > 0;
  const hasAttachments = (ui.attachments || []).length > 0;
  const hasContent = hasText || hasAttachments;
  const showsStop = runningThisChat && !hasContent;
  const enabled = hasContent || showsStop;
  btn.classList.toggle('stop', showsStop);
  btn.classList.toggle('agent-paused', paused);
  btn.disabled = !enabled;
  if (showsStop) {
    btn.innerHTML = icon('stop', 10.5);
    btn.title = 'Остановить агента (Ctrl+.)';
    btn.setAttribute('aria-label', 'Остановить агента');
  } else {
    btn.innerHTML = icon('send', 12.5);
    btn.title = hasContent ? ((state.data && state.data.config && isAgentRunning()) ? 'Поставить в очередь (Enter)' : 'Отправить (Enter)') : 'Отправить (Enter)';
    btn.setAttribute('aria-label', hasContent
      ? (isAgentRunning() ? 'Поставить сообщение в очередь' : 'Отправить сообщение')
      : 'Отправить сообщение');
  }
}

function p2RenderComposer() {
  const data = state.data;
  if (!data) return;
  const thread = currentThread();
  const config = data.config || {};
  const selection = activeModelSelection();
  const running = thread ? isAgentRunning(thread.id) : false;
  const paused = running && p2IsPausedThread(thread.id);
  const threadProject = thread && thread.projectID ? (data.projects || []).find((p) => p.id === thread.projectID) : null;
  const project = thread ? threadProject : selectedProject();
  const plus = document.getElementById('plusButton');
  if (plus) {
    plus.innerHTML = icon('plus', 11);
    plus.classList.toggle('open', !!ui.plusOpen);
    plus.title = ui.plusOpen ? 'Закрыть меню действий' : 'Вложения и действия';
  }
  const modelBtn = document.getElementById('modelButton');
  if (modelBtn) {
    modelBtn.innerHTML = `<span class="p2-model-glyph">${p2ModelBrand(selection.providerName, selection.modelID, 13.5)}</span><span>${esc(selection.modelTitle || 'Модель')}</span><span class="p2-btn-chev">${icon(ui.modelPickerOpen ? 'chevronUp' : 'chevronDown', 7.5)}</span>`;
    modelBtn.title = 'Выбрать модель и reasoning effort';
  }
  const accessBtn = document.getElementById('accessButton');
  const modeLabels = {
    readOnly: ['Только чтение', 'eye'],
    workspaceWrite: ['Запись в рабочей области', 'newChat'],
    fullAccess: ['Полный доступ', 'lockOpen']
  };
  if (accessBtn) {
    const mode = config.accessMode || 'workspaceWrite';
    const labels = modeLabels[mode] || modeLabels.workspaceWrite;
    accessBtn.className = 'composer-text-btn' + (mode === 'readOnly' ? ' warn access-readonly' : '') + (ui.accessOpen ? ' open' : '');
    accessBtn.innerHTML = `${icon(labels[1], 9.5)}<span>${esc(labels[0])}</span><span class="p2-btn-chev">${icon(ui.accessOpen ? 'chevronUp' : 'chevronDown', 7.5)}</span>`;
    accessBtn.title = mode === 'readOnly'
      ? 'Режим доступа: только чтение — агент не меняет файлы'
      : 'Доступ агента: ' + labels[0];
    accessBtn.setAttribute('aria-label', 'Доступ агента: ' + labels[0]);
  }
  const limitsBtn = document.getElementById('limitsButton');
  if (limitsBtn) {
    limitsBtn.innerHTML = icon('limits', 12);
    limitsBtn.title = 'Лимиты, Чек Ин и контекст';
  }
  const input = document.getElementById('composerInput');
  if (input) {
    const projectName = project ? project.name : null;
    let placeholder;
    if (running) placeholder = paused ? 'Пауза — можно подготовить следующее сообщение' : 'Агент работает… Можно подготовить следующее сообщение';
    else if (isAgentRunning()) placeholder = 'Другой чат работает в фоне — сообщение встанет в очередь';
    else if (thread && thread.messages && thread.messages.length) placeholder = 'Продолжите задачу или задайте вопрос…';
    else if (projectName) placeholder = `Что сделать в проекте «${projectName}»?`;
    else placeholder = 'Что сделать в рабочей области?';
    input.placeholder = placeholder;
    if (document.activeElement !== input && input.value !== ui.composerDraft) input.value = ui.composerDraft || '';
  }
  p2UpdateSendButtonOnly();
  const pauseBtn = document.getElementById('pauseButton');
  if (pauseBtn) {
    pauseBtn.hidden = !running;
    pauseBtn.classList.toggle('paused', paused);
    pauseBtn.innerHTML = icon(paused ? 'play' : 'pause', 10);
    pauseBtn.title = paused ? 'Продолжить' : 'Пауза';
    pauseBtn.setAttribute('aria-label', paused ? 'Продолжить работу агента' : 'Поставить агента на паузу');
  }
  const attachRow = document.getElementById('attachmentRow');
  if (attachRow) {
    attachRow.innerHTML = (ui.attachments || []).map((a) => {
      const preview = a.kind === 'image' && (a.dataUrl || a.url)
        ? `<img class="attach-thumb" src="${escAttr(a.dataUrl || a.url)}" alt="">`
        : icon(a.kind === 'image' ? 'image' : (a.kind === 'text' ? 'doc' : 'paperclip'), 9.5);
      return `<span class="p2-composer-attach" title="${escAttr(a.name)}">${preview}<span class="p2-composer-attach-name">${esc(a.name)}</span><button class="p2-composer-attach-x" data-action="remove-attachment" data-id="${escAttr(a.id)}" title="Убрать вложение" aria-label="Убрать вложение ${escAttr(a.name)}">${icon('x', 7.5)}</button></span>`;
    }).join('');
  }
  const connectHost = document.getElementById('connectBanner');
  if (connectHost) {
    const noKey = !(config.apiKey && config.apiKey.trim());
    const show = noKey && thread && (thread.messages || []).length > 0;
    connectHost.innerHTML = show ? `<button class="p2-connect-banner" data-action="open-api-settings" aria-label="Настроить подключение Melon API">
      ${icon('key', 10.5)}
      <span class="p2-connect-text">Melon API не подключён — новые сообщения не отправятся</span>
      <span class="p2-row-space"></span>
      <span class="p2-connect-action">Настроить</span>
    </button>` : '';
  }
  syncAgentPhaseTimer(running);
  p2UpdateAgentPhase(running, paused);
  const warningEl = document.getElementById('contextWarning');
  if (warningEl) {
    const info = (state.runtime && state.runtime.contextInfo) || null;
    const percent = info ? Number(info.percent) || 0 : 0;
    const show = !!(info && percent >= 80 && thread && (thread.messages || []).length);
    warningEl.hidden = !show;
    warningEl.innerHTML = show
      ? `<span class="p2-context-msg">${icon('alert', 10)}<span>Контекст заполнен на ${percent}%</span></span><span class="p2-row-space"></span>${p2Pill('Сжать', 'collapse', 'glass', true, 'data-action="limits-compact"')}${p2Pill('Подробнее', 'info', 'glass', true, 'data-action="limits-open"')}`
      : '';
  }
  p2RenderContextExtras();
}

function p2UpdateAgentPhase(running, paused) {
  const el = document.getElementById('agentPhase');
  if (!el) return;
  const thread = activeThreadOrNull();
  const isThisRunning = !!thread && running && !paused && isAgentRunning(thread.id);
  const text = isThisRunning && typeof agentPhaseText === 'function' ? agentPhaseText() : '';
  el.hidden = !(isThisRunning && text);
  if (isThisRunning && text) {
    el.innerHTML = `${p2Pulse(22)}<span>${esc(text)}</span><span class="p2-row-space"></span>`;
  } else if (!el.hidden) {
    el.innerHTML = '';
  }
}

/* ---------------------------- Login ---------------------------- */

function p2LoginEmailValid(value) {
  const v = String(value || '').trim();
  if (v.length < 5 || !v.includes('@') || v.includes(' ')) return false;
  const parts = v.split('@');
  if (parts.length !== 2) return false;
  const domain = parts[1];
  return domain.includes('.') && !domain.startsWith('.') && !domain.endsWith('.');
}

function p2RenderLoginHTML() {
  const auth = ui.accountAuth || { loading: false, email: '', challengeID: null, step: null, flowToken: null };
  const busy = !!auth.loading;
  const agreed = ui.loginAgreed !== false ? !!ui.loginAgreed : false;
  const email = auth.email || '';
  const emailReady = p2LoginEmailValid(email) && agreed && !busy;
  const codeVal = ui.loginCode || '';
  const twoFA = ui.login2FA || '';
  let phase = '';
  if (auth.challengeID) {
    phase = `<div class="p2-login-code">
      <div class="p2-login-email-row">
        <span class="p2-login-env">${icon('envelope', 10.5)}</span>
        <span class="p2-login-email">${esc(email)}</span>
        <span class="p2-row-space"></span>
        <button class="p2-login-link" data-action="login-change-email" title="Указать другую почту">Изменить</button>
      </div>
      <input class="p2-login-input code" id="accountCode" inputmode="numeric" maxlength="6" value="${escAttr(codeVal)}" placeholder="000000" autocomplete="one-time-code" aria-label="Код из письма">
      <button class="p2-gate-btn accent" data-action="account-verify-code" ${busy || codeVal.length !== 6 ? 'disabled' : ''}>${busy ? 'Проверяю код…' : 'Войти'}</button>
      <div class="p2-login-resend">${busy ? '<span>Отправляю…</span>' : `<button class="p2-login-link accent" data-action="account-send-code">Отправить код ещё раз</button>`}</div>
    </div>`;
  } else {
    phase = `<input class="p2-login-input" id="accountEmail" type="email" value="${escAttr(email)}" placeholder="you@example.com" autocomplete="email" aria-label="Почта аккаунта melon.su">
      <button class="p2-login-consent" data-action="p2-login-consent" role="checkbox" aria-checked="${agreed ? 'true' : 'false'}" aria-label="Согласие с условиями">
        <span class="p2-checkbox${agreed ? ' on' : ''}">${agreed ? icon('check', 9.5) : ''}</span>
        <span class="p2-login-consent-text">Я согласен с условиями и политикой конфиденциальности melon.su</span>
      </button>
      <button class="p2-gate-btn accent" data-action="account-send-code" ${emailReady ? '' : 'disabled'}>${busy ? 'Отправляю код…' : 'Войти'}</button>
      <div class="p2-login-register">Нет аккаунта? <button class="p2-login-link accent" data-action="open-url" data-url="https://melon.su/sign-up">Регистрация на melon.su</button></div>`;
  }
  if (auth.step === '2fa' && auth.flowToken) {
    phase += `<div class="p2-login-2fa">
      <div class="p2-login-2fa-title">Двухфакторная защита</div>
      <input class="p2-login-input code" id="account2faCode" inputmode="numeric" maxlength="6" value="${escAttr(twoFA)}" placeholder="000000" aria-label="Код двухфакторной защиты">
      <div class="p2-login-hint">Введите шестизначный код из приложения-аутентификатора.</div>
      <button class="p2-gate-btn accent" data-action="account-verify-2fa" ${busy || twoFA.length !== 6 ? 'disabled' : ''}>${busy ? 'Проверяю…' : 'Подтвердить'}</button>
      <button class="p2-gate-btn glass" data-action="p2-login-cancel-2fa">Отмена</button>
    </div>`;
  }
  const errorRow = auth.error ? `<div class="p2-login-error">${icon('alert', 11)}<span>${esc(auth.error)}</span></div>` : '';
  const messageRow = auth.message && !auth.error ? `<div class="p2-login-message">${esc(auth.message)}</div>` : '';
  return `<div class="overlay-backdrop p2-login-backdrop" data-overlay="login">
    <div class="p2-login-card" data-modal="login">
      <div class="p2-login-brand">
        <img class="p2-login-melon" src="../../assets/melon.svg" alt="">
        <h2>Melon Harness</h2>
        <div class="p2-login-sub">Вход в аккаунт</div>
      </div>
      <div class="p2-login-content">
        ${phase}
        ${errorRow}
        ${messageRow}
        <div class="p2-login-linux">
          <button class="p2-login-link" data-action="login-use-key">Использовать API-ключ</button>
          <span class="p2-login-dot">·</span>
          <button class="p2-login-link" data-action="login-skip">Продолжить без входа</button>
        </div>
      </div>
      <div class="p2-login-foot">
        ${icon('lock', 9.5)}
        <span>Сессия хранится только на этом Mac. После входа подтягиваются бонусные модели, их дневной лимит токенов и ключ аккаунта.</span>
      </div>
    </div>
  </div>`;
}

/* ---------------------------- Onboarding ---------------------------- */

function p2RenderOnboardingHTML() {
  if (typeof shouldShowOnboarding === 'function' && !shouldShowOnboarding()) return '';
  const data = state.data || {};
  const config = data.config || {};
  const account = data.account || {};
  const runtime = state.runtime || {};
  const model = modelTitle(config.selectedModel || '');
  const workspaceName = 'Рабочая область';
  const workspacePath = runtime.defaultWorkspacePath || runtime.workspacePath || '';
  const shortcuts = [
    ['Ctrl+K', 'Командная палитра'],
    ['Ctrl+N', 'Новый чат'],
    ['Ctrl+,', 'Настройки'],
    ['Ctrl+Shift+O', 'Открыть проект'],
    ['Ctrl+Enter', 'Отправить сообщение']
  ];
  const card = (ico, title, body) => `<div class="p2-onb-card">
    <div class="p2-onb-head">${icon(ico, 11)}<span>${esc(title)}</span></div>
    ${body}
  </div>`;
  const connected = !!(account.signedIn || (config.apiKey && config.apiKey.trim()));
  return `<div class="overlay-backdrop p2-onb-backdrop" data-overlay="onboarding">
    <div class="p2-onb-card-shell" data-modal="onboarding" role="dialog" aria-modal="true" aria-label="Добро пожаловать в Melon Harness">
      <div class="p2-onb-top">
        <span class="p2-onb-spark">${icon('sparkles', 16)}</span>
        <div>
          <div class="p2-onb-title">Добро пожаловать в Melon Harness</div>
          <div class="p2-onb-sub">Четыре шага до первого чата — всё можно изменить позже в настройках.</div>
        </div>
      </div>
      ${card('key', '1 · Подключение', `
        <div class="p2-onb-text">Вставьте API-ключ Melon API или используйте вход по почте в «Настройках → Общие».</div>
        <div class="p2-onb-row">
          <input class="p2-onb-field mono" id="onboardingApiKey" type="password" value="${escAttr(config.apiKey || '')}" placeholder="sk-…" aria-label="API-ключ Melon API">
          <button class="p2-pill accent compact" data-action="p2-onb-save-key" ${(config.apiKey || '').trim() ? '' : 'disabled'}><span>${icon('check', 10.5)}</span><span>Сохранить</span></button>
        </div>
        ${connected ? `<div class="p2-onb-ok">Подключение работает${(runtime.models || []).length ? ` · моделей: ${(runtime.models || []).length}` : ''}</div>` : ''}
      `)}
      ${card('sparkles', '2 · Модель', `
        <div class="p2-onb-row">
          <div class="p2-onb-col"><div class="p2-onb-strong">${esc(model)}</div><div class="p2-onb-text">Текущая модель чата. Сменить можно в правом верхнем углу или в «Настройках → Общие».</div></div>
          <span class="p2-row-space"></span>
          ${p2Pill('Выбрать', 'sliders', 'glass', true, 'data-action="onboarding-open-model"')}
        </div>
      `)}
      ${card('folder', '3 · Проект', `
        <div class="p2-onb-row">
          <div class="p2-onb-col"><div class="p2-onb-strong">${esc(workspaceName)}</div><div class="p2-onb-path">${esc(workspacePath)}</div></div>
          <span class="p2-row-space"></span>
          ${p2Pill('Открыть проект…', 'folderPlus', 'glass', true, 'data-action="onboarding-open-project"')}
        </div>
      `)}
      ${card('keyboard', '4 · Горячие клавиши', `
        <div class="p2-onb-keys">
          ${shortcuts.map(([keys, title]) => `<div class="p2-onb-key-row"><span class="p2-onb-kbd">${esc(keys)}</span><span class="p2-onb-key-title">${esc(title)}</span></div>`).join('')}
        </div>
        <div class="p2-onb-note">Полный список — «Горячие клавиши» в командной палитре.</div>
      `)}
      <div class="p2-onb-foot">
        <span class="p2-row-space"></span>
        ${p2Pill('Начать работу', 'arrowRight', 'accent', false, 'data-action="onboarding-done"')}
      </div>
    </div>
  </div>`;
}

/* ---------------------------- Command palette ---------------------------- */

PALETTE_COMMANDS.length = 0;
PALETTE_COMMANDS.push(
  { id: 'new-chat', label: 'Новый чат', icon: 'plus', hint: 'Создать чат' },
  { id: 'open-project', label: 'Открыть проект…', icon: 'folder', hint: 'Выбрать папку на Mac' },
  { id: 'open-settings', label: 'Настройки', icon: 'settings', hint: 'Подключение, модель, плагины, MCP' },
  { id: 'open-model-picker', label: 'Выбрать модель', icon: 'sparkles', hint: 'Melon API и провайдеры' },
  { id: 'compact-context', label: 'Сжать контекст', icon: 'collapse', hint: 'Сводка старых ходов' },
  { id: 'continue-response', label: 'Продолжить ответ', icon: 'play', hint: 'После обрыва связи или ошибки' },
  { id: 'retry-response', label: 'Повторить запрос', icon: 'refresh', hint: 'Отправить последний ход заново' },
  { id: 'toggle-sidebar', label: 'Показать/скрыть историю', icon: 'sidebarLeft', hint: 'Боковая панель чатов' },
  { id: 'toggle-right-panel', label: 'Показать/скрыть правую панель', icon: 'sidebarRight', hint: 'Файлы, браузер, терминал' },
  { id: 'panel-files', label: 'Панель «Файлы»', icon: 'folder', hint: 'Правая панель' },
  { id: 'panel-browser', label: 'Панель «Браузер»', icon: 'globe', hint: 'Правая панель' },
  { id: 'panel-changes', label: 'Панель «Изменения»', icon: 'changes', hint: 'git diff' },
  { id: 'panel-terminal', label: 'Панель «Терминал»', icon: 'terminal', hint: 'Терминал и Run' },
  { id: 'export-diagnostics', label: 'Экспорт диагностики…', icon: 'doc', hint: 'Без секретов' },
  { id: 'copy-diagnostics', label: 'Скопировать диагностику', icon: 'copy', hint: 'В буфер обмена' },
  { id: 'open-log', label: 'Открыть журнал', icon: 'doc', hint: 'Ошибки и диагностика приложения' },
  { id: 'hotkeys', label: 'Горячие клавиши', icon: 'keyboard', hint: 'Шпаргалка по сочетаниям' },
  { id: 'backup-settings', label: 'Резервная копия…', icon: 'save', hint: 'ZIP настроек (можно с паролем)' },
  { id: 'restore-backup', label: 'Восстановить из копии…', icon: 'import', hint: 'Проверка архива' },
  { id: 'check-updates', label: 'Проверить обновления', icon: 'refresh', hint: 'GitHub Releases' }
);

function p2RenderCommandPaletteItems() {
  const items = commandPaletteItems();
  if (!items.length) return '<div class="p2-palette-empty">Ничего не найдено</div>';
  return items.map((item, index) => `<button class="command-item p2-palette-item${index === 0 ? ' selected' : ''}" data-action="command-run" data-command="${escAttr(item.id)}" aria-label="${escAttr(item.label + '. ' + item.hint)}">
    <span class="p2-palette-ico">${icon(item.icon, 11.5)}</span>
    <span class="p2-palette-text"><span class="p2-palette-title">${esc(item.label)}</span><span class="p2-palette-sub">${esc(item.hint)}</span></span>
    <span class="p2-row-space"></span>
    ${index === 0 ? `<span class="p2-palette-return">${icon('ret', 9.5)}</span>` : ''}
  </button>`).join('');
}

function p2RenderCommandPaletteHTML() {
  if (!ui.commandPaletteOpen) return '';
  return `<div class="overlay-backdrop command-backdrop p2-palette-backdrop" data-overlay="command-palette">
    <div class="command-palette p2-palette" role="dialog" aria-modal="true" aria-label="Командная палитра" data-modal="command-palette">
      <div class="p2-palette-head">${icon('search', 13)}<input id="commandInput" value="${escAttr(ui.commandQuery || '')}" placeholder="Команда или действие…" autocomplete="off" spellcheck="false" aria-label="Поиск команды"><kbd>Esc</kbd></div>
      <div class="command-list p2-palette-list" id="commandList">${p2RenderCommandPaletteItems()}</div>
      <div class="p2-palette-foot"><span>↑↓ выбрать · Enter выполнить · Esc закрыть</span></div>
    </div>
  </div>`;
}

/* ---------------------------- Model brand icons ---------------------------- */

function p2ModelBrand(provider, modelText = '', size = 16) {
  const prov = String(provider || '');
  const lower = String(modelText || '').toLowerCase();
  const map = {
    Anthropic: 'BrandClaude', OpenAI: 'BrandOpenAI', Google: 'BrandGemini', 'DeepSeek': 'BrandDeepSeek',
    'Z.ai': 'BrandZhipu', Moonshot: 'BrandKimi', Qwen: 'BrandQwen', Mistral: 'BrandMistral',
    Minimax: 'BrandMinimax', xAI: 'BrandXAI', Meta: 'BrandMeta'
  };
  let asset = map[prov] || null;
  if (!asset) {
    const rules = [
      ['BrandClaude', ['claude', 'fable', 'opus', 'sonnet', 'haiku']],
      ['BrandDeepSeek', ['deepseek']],
      ['BrandGemini', ['gemini', 'gemma']],
      ['BrandKimi', ['kimi', 'moonshot']],
      ['BrandQwen', ['qwen', 'qwq']],
      ['BrandZhipu', ['glm', 'zhipu', 'z-ai', 'zai']],
      ['BrandMinimax', ['minimax', 'mini-max', 'abab']],
      ['BrandXAI', ['grok']],
      ['BrandMistral', ['mistral', 'mixtral', 'devstral', 'codestral', 'magistral']],
      ['BrandMeta', ['llama']],
      ['BrandOpenAI', ['gpt', 'codex', 'chatgpt', 'o1-', 'o3-', 'o4-', 'o1 ', 'o3 ', 'o4 ']]
    ];
    for (const [name, needles] of rules) {
      if (needles.some((n) => lower.includes(n))) { asset = name; break; }
    }
  }
  if (asset) return `<img class="p2-brand" src="../../assets/brands/${asset}.svg" width="${size}" height="${size}" alt="" aria-hidden="true">`;
  return `<span class="p2-brand-fallback" style="width:${size}px;height:${size}px">${icon('cpu', Math.round(size * 0.84))}</span>`;
}

function p2ProviderName(providerID, fallback = '') {
  if (!providerID) return 'Melon API';
  const p = ((state.data && state.data.config && state.data.config.providers) || []).find((x) => x.id === providerID);
  return p ? p.name : (fallback || 'Провайдер');
}

function p2ModelInfo(providerID, modelID) {
  if (!providerID) {
    const models = ((state.runtime && state.runtime.models) || []).concat(ui.modelPickerMelon || []);
    const found = models.find((m) => (typeof m === 'string' ? m : m.id) === modelID);
    return { title: found && typeof found === 'object' ? (found.title || found.id || modelID) : (modelID || 'Модель'), id: modelID || '' };
  }
  const provider = ((state.data && state.data.config && state.data.config.providers) || []).find((p) => p.id === providerID);
  const id = modelID || (provider && provider.selectedModel) || '';
  return { title: id || 'Модель', id };
}

/* ---------------------------- Model picker ---------------------------- */

function p2ReasoningLabel(value) {
  return ({ low: 'Low', medium: 'Medium', high: 'High' })[value] || '';
}

function p2ModelPickerShell(body) {
  const card = `<div class="model-picker p2-picker" data-modal="model-picker" role="dialog" aria-label="Выбор модели">${body}</div>`;
  const placed = p2PlacePopover(p2AnchorByKey('modelPicker'), 360, { height: 480 });
  if (placed) {
    return `<div class="overlay-backdrop p2-picker-backdrop" data-overlay="model-picker"></div>
      <div class="p2-anchor-wrap" style="${placed.style}">${p2CaretHTML(placed)}${card}</div>`;
  }
  return `<div class="overlay-backdrop p2-picker-backdrop" data-overlay="model-picker">${card}</div>`;
}

function p2ModelPickerHTML() {
  const data = state.data;
  const config = data.config || {};
  const selection = activeModelSelection();
  const runtime = state.runtime || {};
  const providers = (config.providers || []).filter((p) => p.enabled !== false);
  const page = ui.modelPickerProvider || null;
  const isMelon = page === 'melon';
  const provider = page && !isMelon ? providers.find((p) => p.id === page) : null;
  const effort = config.reasoningEffort || '';
  const effortFooter = `<div class="p2-picker-effort">
    <div class="p2-picker-div"></div>
    <div class="p2-picker-label">REASONING EFFORT</div>
    <div class="p2-effort-row">
      <div class="p2-effort-seg">
        ${[['low', 'Low'], ['medium', 'Medium'], ['high', 'High']].map(([value, label]) => `<button class="p2-effort-btn${effort === value ? ' selected' : ''}" data-action="set-reasoning-effort" data-value="${value}">${label}</button>`).join('')}
      </div>
    </div>
    <div class="p2-picker-gap"></div>
  </div>`;
  if (!page) {
    const defaultTitle = (() => { const info = p2ModelInfo(null, config.selectedModel || ''); return info.title; })();
    const subtitle = selection.providerID == null && selection.modelID ? selection.modelTitle : `Модели Melon API · ${defaultTitle}`;
    const providerRows = providers.map((p) => {
      const enabledCount = (p.models || []).length;
      const selectedProvider = selection.providerID === p.id && !!selection.modelID;
      const sub = selectedProvider
        ? `${selection.modelTitle} · выбрано ${enabledCount}`
        : (enabledCount === 0 ? 'Модели не загружены' : `Моделей: ${enabledCount}`);
      return `<button class="p2-picker-provider" data-action="model-picker-page" data-page="${escAttr(p.id)}">
        <span class="p2-picker-text"><span class="p2-picker-name">${esc(p.name)}</span><span class="p2-picker-sub">${esc(sub)}</span></span>
        <span class="p2-row-space"></span>
        ${selectedProvider ? `<span class="p2-picker-check">${icon('check', 10.5)}</span>` : ''}
        <span class="p2-picker-chev">${icon('chevronRight', 9)}</span>
      </button>`;
    }).join('');
    return p2ModelPickerShell(`<div class="p2-picker-scroll">
          <div class="p2-picker-pad">
            <button class="p2-picker-free" data-action="model-picker-page" data-page="melon">
              <span class="p2-picker-text"><span class="p2-picker-free-title">Бесплатные модели</span><span class="p2-picker-free-sub">${esc(subtitle)}</span></span>
              <span class="p2-row-space"></span>
              <span class="p2-picker-chev">${icon('chevronRight', 9)}</span>
            </button>
            <div class="p2-picker-div pad" style="margin:4px 0"></div>
            ${providerRows || '<div class="p2-picker-empty">Пользовательские провайдеры не добавлены</div>'}
          </div>
        </div>`);
  }
  const rawModels = isMelon
    ? (ui.modelPickerLoading ? [] : ((runtime.models && runtime.models.length ? runtime.models : ui.modelPickerMelon) || config.models || []))
    : (ui.modelPickerProviders && ui.modelPickerProviders[page]
      ? ui.modelPickerProviders[page]
      : ((provider && provider.models) || []).map((id) => ({ id })));
  const providerName = isMelon ? 'Melon API' : (provider ? provider.name : 'Провайдер');
  const selectedProviderID = isMelon ? null : page;
  const toModel = (m) => (typeof m === 'string' ? { id: m, title: m } : { ...m, id: m.id, title: m.title || m.id, provider: m.owned_by || m.provider || '' });
  const allModels = rawModels.map(toModel);
  const chatModels = allModels.filter((m) => !/(embed|image|video|whisper|tts|speech|moderation|rerank)/i.test(String(m.id || '').toLowerCase()));
  const isThirsty = (m) => !!(m.isThirsty || m.thirsty);
  const freeModels = chatModels.filter((m) => !isThirsty(m));
  const thirstyModels = isMelon ? chatModels.filter(isThirsty) : [];
  const listForPage = isMelon ? freeModels : chatModels;
  const rowFor = (m) => {
    const isSelected = (selection.providerID || null) === (selectedProviderID || null) && selection.modelID === m.id;
    return `<button class="p2-picker-model${isSelected ? ' selected' : ''}" data-action="model-pick" data-provider="${escAttr(selectedProviderID || '')}" data-model="${escAttr(m.id)}" title="${escAttr(m.id)}">
      ${p2ModelBrand(isMelon ? 'Melon' : providerName, (m.provider || '') + ' ' + m.id, 16)}
      <span class="p2-picker-model-title">${esc(m.title)}</span>
      <span class="p2-row-space"></span>
      ${isSelected ? `<span class="p2-picker-model-check">${icon('check', 10.5)}</span>` : ''}
    </button>`;
  };
  const emptyText = isMelon ? 'Моделей пока нет' : 'Модели не загружены или не выбраны. Откройте «Настройки → Провайдеры» и нажмите «Загрузить модели».';
  return p2ModelPickerShell(`<div class="p2-picker-head">
        ${p2RoundBtn('chevronLeft', 30, 11, 'data-action="model-picker-back"', 'Назад')}
        <span class="p2-row-space"></span>
        <span class="p2-picker-title">${esc(providerName)}</span>
        <span class="p2-row-space"></span>
        ${isMelon
          ? p2RoundBtn('refresh', 30, 11, 'data-action="model-picker-refresh"', 'Обновить модели')
          : p2RoundBtn('refresh', 30, 11, `data-action="pick-provider-load" data-id="${escAttr(page)}"`, 'Загрузить модели')}
      </div>
      <div class="p2-picker-list">
        ${ui.modelPickerLoading ? `<div class="p2-picker-loading">${p2Pulse(28)}<span>Загружаю модели…</span></div>` : (listForPage.length ? listForPage.map(rowFor).join('') : `<div class="p2-picker-empty list">${esc(emptyText)}</div>`)}
        ${isMelon ? `<div class="p2-picker-manual">
          <input id="pickerManualModel" class="p2-picker-manual-input" value="${escAttr(ui.modelPickerManual || '')}" placeholder="ID модели вручную" aria-label="ID модели вручную" autocomplete="off" spellcheck="false">
          ${p2Pill('Выбрать', 'arrowRight', 'accent', true, 'data-action="model-picker-manual"')}
        </div>` : ''}
        ${isMelon && thirstyModels.length ? `<div class="p2-picker-div pad" style="margin:4px 0"></div><div class="p2-picker-label">THIRSTY MODELS</div>${thirstyModels.map(rowFor).join('')}` : ''}
      </div>
      ${effortFooter}`);
}

/* ---------------------------- Limits popover ---------------------------- */

function p2Countdown(ms) {
  const total = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  if (h > 0) return `${h} ч ${m} мин`;
  if (m > 0) return `${m} мин ${s} с`;
  return `${s} с`;
}

function p2ResetTime(ts) {
  try {
    return new Date(ts).toLocaleString('ru-RU', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
  } catch { return ''; }
}

function p2LimitsHTML() {
  const data = state.data || {};
  const runtime = state.runtime || {};
  const config = data.config || {};
  const bonus = (data.account && data.account.bonus) || null;
  const info = runtime.contextInfo || { estimatedTokens: 0, contextWindow: config.contextWindow || 128000, percent: 0 };
  const page = ui.limitsPage === 'context' ? 'context' : 'limits';
  const percent = Math.max(0, Math.min(100, Number(info.percent) || 0));
  const used = Number(info.estimatedTokens) || 0;
  const windowTokens = Number(info.contextWindow) || 128000;
  const compactAt = Math.round(windowTokens * 0.8);
  const fraction = bonus ? (bonus.unlimited ? 1 : (Number(bonus.limit) > 0 ? Math.min(1, Math.max(0, Number(bonus.remaining) / Number(bonus.limit))) : 0)) : 0;
  const title = !bonus ? '—' : (bonus.unlimited ? '∞' : (Number(bonus.limit) > 0 ? Math.round(fraction * 100) + '%' : '—'));
  const color = !bonus ? 'var(--secondary)' : (bonus.blocked ? 'var(--red)' : (!bonus.unlimited && Number(bonus.limit) > 0 ? (!bonus.checkedIn ? 'var(--secondary)' : (fraction < 0.15 ? 'var(--red)' : 'var(--accent)')) : 'var(--accent)'));
  const tokens = (n) => (typeof formatTokens === 'function' ? formatTokens(n) : String(n || 0));
  const caption = !bonus ? '' : (bonus.unlimited
    ? `Израсходовано сегодня ${tokens(Math.max(0, Number(bonus.used) || 0))} токенов · дневного лимита нет`
    : (Number(bonus.limit) > 0
      ? (!bonus.checkedIn
        ? `Чек Ин откроет лимит ${tokens(bonus.limit)} токенов на сегодня`
        : `Осталось ${tokens(Math.max(0, Number(bonus.remaining) || 0))} из ${tokens(bonus.limit)} токенов${Number(bonus.reserved) > 0 ? ` · в резерве ${tokens(bonus.reserved)}` : ''}`)
      : 'Дневной лимит токенов не выдан'));
  let limitsBlock;
  if (bonus) {
    limitsBlock = `<div class="p2-limits-block">
      <div class="p2-limits-block-head"><span class="p2-limits-label">Бонусные модели</span><span class="p2-limits-pct" style="color:${color}">${esc(title)}</span></div>
      <div class="p2-limit-bar"><span style="width:${Math.max(4, fraction * 100)}%;background:${color}"></span></div>
      <div class="p2-limits-caption">${esc(caption)}</div>
      ${bonus.blocked && bonus.blockedReason ? `<div class="p2-limits-red">Бонус приостановлен: ${esc(bonus.blockedReason)}</div>` : ''}
    </div>`;
  } else if (data.account && data.account.signedIn) {
    limitsBlock = `<div class="p2-limits-caption">Лимиты ещё не загружены.</div>`;
  } else {
    limitsBlock = `<div class="p2-limits-caption">Войдите в аккаунт melon.su, чтобы видеть лимиты бонусных моделей.</div>`;
  }
  const signedIn = !!(data.account && data.account.signedIn);
  const checkedIn = !!(bonus && bonus.checkedIn);
  const checkBusy = !!ui.checkInBusy;
  let resetCaption = '';
  if (bonus && bonus.resetsAt) {
    const remaining = new Date(bonus.resetsAt).getTime() - Date.now();
    const when = p2ResetTime(bonus.resetsAt);
    if (remaining > 0) {
      resetCaption = checkedIn
        ? `Сегодня отмечено · следующий чек-ин через ${p2Countdown(remaining)} · сброс ${when}`
        : `Сброс через ${p2Countdown(remaining)} · ${when} · следующий чек-ин после сброса`;
    } else {
      resetCaption = 'Лимит сброшен · нажмите «Чек Ин»';
    }
  }
  let body;
  if (page === 'limits') {
    body = `<div class="p2-limits-row"><span class="p2-limits-title">Режим плана</span><span class="p2-row-space"></span>${p2Toggle(!!config.planMode, 'data-action="limits-plan-toggle"')}</div>
      <div class="p2-pop-div"></div>
      ${limitsBlock}
      <div class="p2-pop-div"></div>
      <div class="p2-checkin-block">
        <button class="p2-wide-btn accent" data-action="limits-checkin" ${(signedIn && !checkBusy && !checkedIn) ? '' : 'disabled'}>${checkBusy ? 'Отмечаю…' : 'Чек Ин'}</button>
        ${ui.checkInError ? `<div class="p2-limits-red">${esc(ui.checkInError)}</div>` : ''}
        ${resetCaption ? `<div class="p2-limits-caption">${esc(resetCaption)}</div>` : ''}
      </div>
      <div class="p2-pop-div"></div>
      <button class="p2-limits-context-row" data-action="p2-limits-page" data-page="context" title="Информация о контексте и сжатие"><span class="p2-limits-title">Контекст</span><span class="p2-row-space"></span><span class="p2-chev">${icon('chevronRight', 9)}</span></button>`;
  } else {
    body = `<div class="p2-context-head">
        ${p2RoundBtn('chevronLeft', 28, 9.5, 'data-action="p2-limits-page" data-page="limits"', 'Назад к лимитам')}
        <span class="p2-context-title">Контекст</span>
        <span class="p2-row-space"></span>
      </div>
      <div class="p2-context-main">
        <div class="p2-context-ring" style="background:conic-gradient(var(--accent) ${percent}%, rgba(255,255,255,0.10) 0)"><span class="p2-context-ring-inner"><span class="p2-context-ring-text">${percent}%</span></span></div>
        <div class="p2-context-col">
          <div class="p2-context-line1">Сколько этого чата видит модель одновременно.</div>
          <div class="p2-context-line2">Когда окно заполняется, старые ходы обрезаются, остаётся последний.</div>
          <div class="p2-context-line3">${esc(tokens(used))} / ${esc(tokens(windowTokens))} токенов</div>
        </div>
      </div>
      <div class="p2-context-foot">
        <span class="p2-context-auto">Сжимается сам на ${esc(tokens(compactAt))}</span>
        <span class="p2-row-space"></span>
        <button class="p2-pill accent" data-action="limits-compact">Компакт</button>
      </div>`;
  }
  const placed = p2PlacePopover(p2AnchorByKey('limits'), 360, { height: page === 'context' ? 250 : 380 });
  const style = placed ? placed.style : 'right:24px;bottom:112px;width:360px;';
  return `<div class="overlay-backdrop p2-pop-backdrop" data-overlay="limits"></div>
    <div class="limits-card p2-limits-popover" data-modal="limits" role="dialog" aria-label="Лимиты и контекст" style="${style}">${p2CaretHTML(placed)}${body}</div>`;
}

/* ---------------------------- Access / plus menus ---------------------------- */

function p2AccessMenuHTML() {
  const mode = (state.data && state.data.config && state.data.config.accessMode) || 'workspaceWrite';
  const modes = [
    ['readOnly', 'Только чтение', 'eye'],
    ['workspaceWrite', 'Запись в рабочей области', 'newChat'],
    ['fullAccess', 'Полный доступ', 'lockOpen']
  ];
  const width = 264;
  const placed = p2PlacePopover(p2AnchorByKey('access'), width, { height: 170 });
  const style = placed ? placed.style : `left:24px;bottom:112px;width:${width}px;`;
  return `<div class="floating-menu p2-menu p2-access-menu" style="${style}" data-menu="access" data-overlay="access-menu">
    ${p2CaretHTML(placed)}
    <div class="p2-menu-label">ДОСТУП АГЕНТА</div>
    ${modes.map(([id, title, ico]) => `<button class="p2-access-row${mode === id ? ' selected' : ''}" data-action="access-set" data-mode="${id}">
      <span class="p2-access-ico">${icon(ico, 10.5)}</span>
      <span class="p2-access-title">${esc(title)}</span>
      ${mode === id ? `<span class="p2-access-check">${icon('check', 10)}</span>` : ''}
    </button>`).join('')}
  </div>`;
}

function p2RenderPlusMenuParity() {
  if (!ui.plusOpen) return '';
  const thread = activeThreadOrNull();
  const chatMode = !!(thread && thread.chatMode);
  const hasMessages = !!(thread && (thread.messages || []).length);
  const placed = p2PlacePopover(p2AnchorByKey('plus'), 300, { height: 430 });
  const style = placed ? placed.style : 'left:24px;bottom:112px;width:300px;';
  const row = (kind, ico, title, sub, destructive = false) => `<button class="p2-menu-row${destructive ? ' danger' : ''}" data-action="plus-parity" data-kind="${kind}">
    <span class="p2-menu-ico">${icon(ico, 11)}</span>
    <span class="p2-menu-text"><span class="p2-menu-title">${esc(title)}</span>${sub ? `<span class="p2-menu-sub">${esc(sub)}</span>` : ''}</span>
  </button>`;
  const div = '<div class="p2-menu-div"></div>';
  return `<div class="floating-menu p2-menu p2-plus-menu" style="${style}" data-menu="plus" data-overlay="plus-menu">
    ${p2CaretHTML(placed)}
    ${row('photo', 'photoOnRectangle', 'Фото', 'Изображения из файлов')}
    ${row('file', 'docPlain', 'Файл', 'Текст файла попадёт в сообщение')}
    ${row('voice', 'mic', 'Голосовой ввод', 'Речь в черновик (ru-RU)')}
    ${row('chat-mode', 'chatMode', chatMode ? 'Режим агента' : 'Режим чата', 'Без вызова инструментов')}
    ${row('side-chat', 'sideChatSplit', 'Боковой чат', 'Ответвление в правой панели')}
    ${row('import-deepseek', 'import', 'Импорт DeepSeek…', 'Диалоги из JSON-экспорта')}
    ${div}
    ${row('project', 'folder', 'Открыть проект…', '')}
    ${row('new-chat', 'newChat', 'Новый чат', '')}
    ${div}
    ${row('test-connection', 'bolt', 'Проверить Melon API', '')}
    ${row('melon-api', 'key', 'Настройки Melon API…', '')}
    ${hasMessages ? `${div}${row('clear-dialog', 'trash', 'Очистить диалог', '', true)}` : ''}
  </div>`;
}

function p2RenderModalHTML() {
  const modal = ui.modal;
  if (!modal) return '';
  return `<div class="modal-backdrop p2-modal-backdrop" data-overlay="modal">
    <div class="modal-card p2-modal-card" data-modal="prompt" role="dialog" aria-modal="true">
      <div class="p2-modal-title">${esc(modal.title || '')}</div>
      ${modal.message ? `<div class="p2-modal-message">${esc(modal.message)}</div>` : ''}
      ${modal.input ? `<input class="p2-modal-input${modal.mono ? ' mono' : ''}" id="modalInput" type="${escAttr(modal.type || 'text')}" value="${escAttr(modal.value || '')}" placeholder="${escAttr(modal.placeholder || '')}" autocomplete="off">` : ''}
      <div class="p2-modal-actions">
        <button class="p2-pill glass compact" data-action="modal-cancel">Отмена</button>
        <button class="p2-pill ${modal.danger ? 'danger' : 'accent'} compact" data-action="modal-confirm">${esc(modal.confirmLabel || 'Готово')}</button>
      </div>
    </div>
  </div>`;
}

function p2TabMenuHTML() {
  if (!ui.tabMenuOpen) return '';
  const items = P2_PLUS_KINDS.map((kind) => {
    const meta = p2TabMeta(kind);
    return `<button class="p2-menu-row" data-action="p2-tab-open" data-kind="${kind}"><span class="p2-menu-ico">${icon(meta.ico, 11)}</span><span class="p2-menu-text"><span class="p2-menu-title">${esc(meta.title)}</span></span></button>`;
  }).join('');
  let anchor = p2AnchorByKey('tabMenu');
  if (!anchor) {
    try {
      const btn = document.querySelector('.p2-tab-add');
      anchor = p2NormalizeRect(btn && btn.getBoundingClientRect ? btn.getBoundingClientRect() : null);
    } catch {}
  }
  const placed = anchor ? p2PlacePopover(anchor, 220, { prefer: 'below', height: 300 }) : null;
  const style = placed ? placed.style : 'right:8px;top:46px;width:220px;';
  return `<div class="floating-menu p2-menu p2-tab-menu" style="${style}" data-menu="tabs" data-overlay="tab-menu">${p2CaretHTML(placed)}${items}</div>`;
}

function p2RenderPopovers() {
  const host = document.getElementById('p2PopoverHost');
  if (!host) return;
  const html = [p2ProjectSwitcherHTML(), p2SubagentsPopoverHTML(), p2JobsPopoverHTML(), p2TabMenuHTML()].filter(Boolean).join('');
  if (host.__last !== html) {
    host.innerHTML = html;
    host.__last = html;
  }
}

/* ---------------------------- Right-sidebar panels ---------------------------- */

function p2SSection(title, content, trailing = '') {
  return `<div class="p2-ss">
    <div class="p2-ss-head"><span class="p2-ss-title">${esc(title)}</span><span class="p2-row-space"></span>${trailing}</div>
    <div class="p2-ss-panel">${content}</div>
  </div>`;
}

function p2SRow(title, subtitle = '', trailing = '', mono = false) {
  return `<div class="p2-sr">
    <div class="p2-sr-text"><div class="p2-sr-title">${esc(title)}</div>${subtitle ? `<div class="p2-sr-sub${mono ? ' mono' : ''}">${esc(subtitle)}</div>` : ''}</div>
    <span class="p2-row-space"></span>
    ${trailing}
  </div>`;
}

function p2PanelHeader(title, ico) {
  return `<div class="p2-panel-head">
    <span class="p2-panel-head-ico">${icon(ico, 11)}</span>
    <span class="p2-panel-head-title">${esc(title)}</span>
    <span class="p2-row-space"></span>
  </div>`;
}

function p2RightTabBarHTML() {
  p2ReconcileTabs();
  const tabs = p2TabList();
  const chips = tabs.map((t) => {
    const meta = p2TabMeta(t.kind);
    const selected = t.id === ui.rightTabID;
    return `<div class="p2-tab-chip${selected ? ' selected' : ''}">
      <button class="p2-tab-main" data-action="p2-tab-select" data-id="${escAttr(t.id)}" title="${escAttr(t.title)}">${icon(meta.ico, 10)}<span>${esc(t.title)}</span></button>
      <button class="p2-tab-x" data-action="p2-tab-close" data-id="${escAttr(t.id)}" title="Закрыть таб" aria-label="Закрыть таб ${escAttr(t.title)}">${icon('x', 7.5)}</button>
    </div>`;
  }).join('');
  return `<div class="p2-tabbar">
    <div class="p2-tab-scroll">${chips}</div>
    <button class="p2-tab-add" data-action="p2-tab-menu" title="Новый таб: браузер, терминал, файлы, артефакты…" aria-label="Новый таб">${icon('plus', 11)}</button>
  </div><div class="p2-div"></div>`;
}

function p2RightEmptyHTML() {
  return `<div class="p2-right-empty">
    <span class="p2-right-empty-ico">${icon('rightEmpty', 24)}</span>
    <div class="p2-right-empty-title">Нет открытых табов</div>
    <div class="p2-right-empty-msg">Нажмите +, чтобы открыть браузер, терминал, файлы, артефакты или настройки проекта.</div>
  </div>`;
}

/* ---------- Changes ---------- */

function p2ChangesContentHTML() {
  const changes = ui.changes;
  if (ui.changesLoading || !changes) {
    if (!ui.changesLoading && !changes) return p2Hint('changes', 'Изменения не загружены', 'Нажмите «Обновить», чтобы увидеть изменения в рабочей папке.', 'Обновить', 'data-action="changes-refresh"');
    return `<div class="p2-loading">${p2Pulse(34)}<span>Смотрю изменения…</span></div>`;
  }
  if (changes.error) {
    return `<div class="p2-state">
      <span class="p2-state-ico red">${icon('alert', 19)}</span>
      <div class="p2-state-title">Не удалось получить изменения</div>
      <div class="p2-state-msg">${esc(changes.error)}</div>
      ${p2Pill('Повторить', 'refresh', 'accent', true, 'data-action="changes-refresh"')}
    </div>`;
  }
  if (!changes.isGit) return p2Hint('changes', 'Не git-репозиторий', 'Изменения показываются через git diff. Инициализируйте git в рабочей папке, чтобы видеть правки агента и их diff.', 'Инициализировать git', 'data-action="git-init"');
  const entries = changes.files || [];
  const diffText = changes.diff || '';
  if (!entries.length && !diffText) return p2Hint('check', 'Рабочее дерево чисто', 'Незакоммиченных изменений нет. Когда агент поправит файлы, diff появится здесь.');
  const count = entries.length;
  const word = count === 1 ? 'файл' : (count >= 2 && count <= 4 ? 'файла' : 'файлов');
  const summary = count ? `${count} ${word} · рабочее дерево` : 'Нет изменённых файлов';
  const badgeColor = (badge) => ({ U: 'var(--green)', A: 'var(--green)', D: 'var(--red)', R: 'var(--blue)', C: 'var(--blue)', M: 'var(--accent)' })[badge] || 'var(--secondary)';
  const chips = entries.slice(0, 12).map((entry) => {
    const raw = String(entry.file || '');
    const badge = String(entry.code || 'M').trim().charAt(0).toUpperCase() || 'M';
    return `<button class="p2-change-chip" data-action="change-open-file" data-path="${escAttr(raw)}" title="Открыть ${escAttr(raw)} в панели «Файлы»">
      <span class="p2-change-badge" style="color:${badgeColor(badge)}">${esc(badge)}</span>
      <span class="p2-change-path">${esc(raw)}</span>
    </button>`;
  }).join('') + (entries.length > 12 ? p2Badge(`+${entries.length - 12}`, 'var(--tertiary)', { mono: true }) : '');
  let diffHTML = '';
  const allLines = diffText.split('\n');
  const displayed = allLines.length > 1400 ? allLines.slice(0, 1400) : allLines;
  const lineColor = (line) => {
    if (line.startsWith('+++') || line.startsWith('---')) return 'rgba(255,218,108,0.9)';
    if (line.startsWith('diff --git') || line.startsWith('index ') || line.startsWith('new file') || line.startsWith('deleted file') || line.startsWith('similarity ') || line.startsWith('rename ')) return 'var(--tertiary)';
    if (line.startsWith('@@')) return 'var(--blue)';
    if (line.startsWith('+')) return 'var(--green)';
    if (line.startsWith('-')) return 'var(--red)';
    return 'var(--secondary)';
  };
  const lineBg = (line) => {
    if (line.startsWith('+++') || line.startsWith('---')) return 'transparent';
    if (line.startsWith('@@')) return 'rgba(127,184,255,0.06)';
    if (line.startsWith('+')) return 'rgba(139,229,174,0.075)';
    if (line.startsWith('-')) return 'rgba(255,121,118,0.075)';
    return 'transparent';
  };
  if (diffText) {
    diffHTML = `<div class="p2-diff-view">
      ${displayed.map((line) => `<div class="p2-diff-line" style="color:${lineColor(line)};background:${lineBg(line)}">${esc(line || ' ')}</div>`).join('')}
      ${allLines.length > displayed.length ? `<div class="p2-diff-more">… показаны первые ${displayed.length} строк diff из ${allLines.length}</div>` : ''}
    </div>`;
  } else {
    diffHTML = p2Hint('doc', 'Текстовый diff пуст', 'В рабочем дереве есть изменения, но git не показывает для них текстовый diff — например, это бинарные или переименованные файлы.');
  }
  return `<div class="p2-changes">
    <div class="p2-changes-head">
      <span class="p2-circle-ico accent" style="width:34px;height:34px">${icon('changes', 12)}</span>
      <span class="p2-changes-head-text"><span class="p2-changes-title">Изменения</span><span class="p2-changes-sub">${esc(summary)}</span></span>
      <span class="p2-row-space"></span>
      ${ui.changesLoading ? p2Pulse(26) : ''}
      ${p2RoundBtn('refresh', 32, 11, 'data-action="changes-refresh"', 'Обновить изменения')}
    </div>
    ${entries.length ? `<div class="p2-change-chips">${chips}</div>` : ''}
    <div class="p2-div strong"></div>
    <div class="p2-changes-body">${diffHTML}</div>
  </div>`;
}

function p2ChangesPaneHTML() {
  return `<div class="p2-changes-pane">${p2ChangesContentHTML()}</div>`;
}

/* ---------- Files ---------- */

function p2FileIconFor(name) {
  const ext = String(name || '').split('.').pop().toLowerCase();
  if (['swift'].includes(ext)) return 'sparkles';
  if (['md', 'txt', 'rtf'].includes(ext)) return 'doc';
  if (['json', 'jsonl', 'yml', 'yaml', 'toml', 'xml', 'plist'].includes(ext)) return 'braces';
  if (['js', 'jsx', 'ts', 'tsx', 'mjs', 'cjs', 'py'].includes(ext)) return 'code';
  if (['html', 'htm'].includes(ext)) return 'globe';
  if (['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'svg', 'icns'].includes(ext)) return 'image';
  if (['sh', 'zsh', 'bash', 'fish'].includes(ext)) return 'terminal';
  return 'file';
}

function p2FilesPanelHTML() {
  const files = ui.files || {};
  const data = state.data || {};
  const runtime = state.runtime || {};
  const thread = activeThreadOrNull();
  const project = selectedProject();
  if (files.loading && !files.file) return `<div class="p2-loading">${p2Pulse(34)}<span>Загружаю файлы…</span></div>`;
  if (files.file) {
    const file = files.file;
    const name = String(file.path || '').split('/').pop();
    const dirty = !!ui.fileDirty;
    let body = '';
    if (file.kind === 'image') {
      body = `<div class="p2-file-image"><img src="${escAttr(file.dataUrl || '')}" alt=""></div>`;
    } else if (file.kind === 'text') {
      const content = String(file.content || '');
      const lineCount = content.split('\n').length;
      const gutter = Array.from({ length: lineCount }, (_, i) => i + 1).join('\n');
      const highlighted = content.length > 120000 ? esc(content) : highlightCode(content, fileEditorLanguage(file.path));
      body = `<div class="p2-editor-wrap">
        <div class="p2-editor" id="fileEditorBox">
          <pre id="fileEditorGutter" class="p2-editor-gutter" aria-hidden="true">${gutter}</pre>
          <div class="p2-editor-main">
            <pre id="fileEditorHighlight" class="p2-editor-highlight" aria-hidden="true">${highlighted}</pre>
            <textarea id="fileEditor" class="p2-editor-input" spellcheck="false" aria-label="Редактор файла">${esc(content)}</textarea>
          </div>
        </div>
        <div id="fileSearchBar" class="p2-file-find" hidden>
          <input id="fileFindInput" placeholder="Найти в файле" aria-label="Найти в файле" autocomplete="off">
          <span id="fileFindCount"></span>
          <button class="p2-mini" data-action="file-find-prev" title="Предыдущее">↑</button>
          <button class="p2-mini" data-action="file-find-next" title="Следующее">↓</button>
          <button class="p2-mini" data-action="file-search-toggle" title="Закрыть поиск">✕</button>
        </div>
      </div>`;
    } else {
      body = `<div class="p2-state">
        <span class="p2-state-ico accent">${icon(p2FileIconFor(name), 19)}</span>
        <div class="p2-state-title">Бинарный файл</div>
        <div class="p2-state-msg">Редактор показывает UTF-8 файлы до 4 МБ. Этот файл можно открыть в приложении по умолчанию.</div>
        <div class="p2-state-actions">${p2Pill('Открыть в приложении', 'external', 'accent', true, `data-action="p2-file-external"`)}${p2Pill('К файлам', 'chevronLeft', 'glass', true, 'data-action="file-back"')}</div>
      </div>`;
    }
    return `<div class="p2-files">
      <div class="p2-panel-head tall">
        ${p2RoundBtn('chevronLeft', 32, 11, 'data-action="file-back"', 'Назад к файлам')}
        <span class="p2-circle-ico accent" style="width:32px;height:32px">${icon('doc', 11.5)}</span>
        <span class="p2-panel-head-text"><span class="p2-panel-head-title small">${esc(name)}</span><span class="p2-panel-head-sub mono">${esc(file.path || '')}${file.truncated ? ' · показаны первые 4 МБ' : ''}</span></span>
        <span class="p2-row-space"></span>
        ${dirty ? p2Badge('Изменён', 'var(--accent)') : ''}
        ${file.kind === 'text' ? p2IconBtn('search', 30, 10.5, 'data-action="file-search-toggle"', 'Найти в файле') : ''}
        ${file.kind === 'text' ? `<button class="p2-pill ${dirty ? 'accent' : 'quiet'} compact p2-save-file" data-action="file-save" ${dirty ? '' : 'disabled'} title="Сохранить файл (Ctrl+S)">${icon(dirty ? 'save' : 'check', 10.5)}<span>${dirty ? 'Сохранить' : 'Сохранено'}</span></button>` : ''}
        ${p2IconBtn('trash', 30, 10.5, 'data-action="file-delete"', 'Удалить файл')}
      </div>
      <div class="p2-div strong"></div>
      ${body}
    </div>`;
  }
  if (!project && !(runtime.defaultWorkspacePath)) {
    return `<div class="p2-files">${p2Hint('folder', 'Нет рабочей папки', 'Выберите папку проекта — здесь появится дерево файлов, а агент сможет читать и править код.', 'Открыть проект…', 'data-action="project-add"')}</div>`;
  }
  const projectName = project ? project.name : 'Рабочая область';
  const entries = files.entries || [];
  const pathLabel = files.path || '';
  const rows = entries.map((entry) => `<div class="p2-file-row${entry.isDir ? ' dir' : ''}" role="button" tabindex="0" data-action="file-click" data-path="${escAttr(entry.path)}" data-dir="${entry.isDir ? '1' : '0'}" title="${escAttr(entry.isDir ? 'Открыть папку' : 'Открыть ' + entry.name)}">
    <span class="p2-file-chev">${entry.isDir ? icon('chevronRight', 8) : ''}</span>
    <span class="p2-file-ico" style="color:${entry.isDir ? 'var(--accent)' : 'var(--secondary)'}">${icon(entry.isDir ? 'folderFill' : p2FileIconFor(entry.name), 12)}</span>
    <span class="p2-file-name">${esc(entry.name)}</span>
    <span class="p2-row-space"></span>
    ${!entry.isDir ? `<span class="p2-file-size">${esc(formatBytes(entry.size))}</span>` : ''}
  </div>`).join('');
  const menu = ui.filesMenuOpen ? `<div class="p2-files-menu">
    <button class="p2-menu-row" data-action="file-new-file"><span class="p2-menu-ico">${icon('filePlus', 11)}</span><span class="p2-menu-text"><span class="p2-menu-title">Новый файл</span></span></button>
    <button class="p2-menu-row" data-action="file-new-folder"><span class="p2-menu-ico">${icon('folderPlus', 11)}</span><span class="p2-menu-text"><span class="p2-menu-title">Новая папка</span></span></button>
  </div>` : '';
  return `<div class="p2-files">
    <div class="p2-panel-head tall">
      ${pathLabel ? p2RoundBtn('chevronLeft', 32, 11, 'data-action="file-up"', 'Наверх') : `<span class="p2-circle-ico accent" style="width:34px;height:34px">${icon('folder', 12)}</span>`}
      <span class="p2-panel-head-text"><span class="p2-panel-head-title">Файлы</span><span class="p2-panel-head-sub">${esc(projectName)} · ${entries.length} в корне${pathLabel ? ' · ' + esc(pathLabel) : ''}</span></span>
      <span class="p2-row-space"></span>
      <span class="p2-files-add-wrap">${p2RoundBtn('plus', 32, 11, 'data-action="p2-files-menu"', 'Создать файл или папку в корне рабочей папки')}${menu}</span>
      ${p2RoundBtn('refresh', 32, 11, 'data-action="file-refresh"', 'Обновить дерево файлов')}
    </div>
    <div class="p2-div strong"></div>
    <div class="p2-files-body">
      ${files.error ? `<div class="p2-inline-error">${esc(files.error)}</div>` : ''}
      ${rows ? `<div class="p2-file-list">${rows}</div>` : p2Hint('folder', 'В рабочей папке пока нет файлов', 'Попросите агента создать первый файл — дерево обновится здесь само.')}
    </div>
  </div>`;
}

/* ---------- Browser ---------- */

function p2BrowserPanelHTML() {
  const url = ui.browserURL || 'https://melon.su';
  const isStart = url.replace(/\/$/, '') === 'https://melon.su';
  const title = isStart ? 'Браузер' : 'Страница';
  const subtitle = isStart ? 'Введите адрес или запустите проект' : url;
  const addressIcon = isStart ? 'sparkles' : (String(url).toLowerCase().startsWith('https://') ? 'lock' : 'globe');
  return `<div class="p2-browser">
    <div class="p2-browser-head">
      ${p2RoundBtn('chevronLeft', 32, 11, 'data-action="browser-back"', 'Назад')}
      ${p2RoundBtn('chevronRight', 32, 11, 'data-action="browser-forward"', 'Вперёд')}
      <span class="p2-panel-head-text"><span class="p2-panel-head-title small">${esc(title)}</span><span class="p2-panel-head-sub mono">${esc(subtitle)}</span></span>
      <span class="p2-row-space"></span>
      ${p2RoundBtn('external', 32, 11, 'data-action="browser-external"', 'Открыть в браузере по умолчанию')}
    </div>
    <div class="p2-webview-wrap"><webview id="browserWebview" src="${escAttr(url)}" allowpopups></webview></div>
    <div class="p2-address-wrap">
      <div class="p2-address-bar">
        <span class="p2-address-ico">${icon(addressIcon, 10.5)}</span>
        <input id="browserURLInput" value="${escAttr(url)}" placeholder="Введите адрес или localhost:3000" aria-label="Адрес страницы" autocomplete="off" spellcheck="false">
        <button class="p2-address-btn" data-action="browser-reload" title="Перезагрузить" aria-label="Перезагрузить">${icon('refresh', 10.5)}</button>
        <button class="p2-address-btn" data-action="browser-go" title="Перейти" aria-label="Перейти">${icon('chevronRight', 10.5)}</button>
      </div>
    </div>
  </div>`;
}

/* ---------- Terminal ---------- */

function p2RunStatusText(run) {
  if (run.running) return 'Выполняется';
  if (run.exitCode != null) return run.exitCode === 0 ? 'Завершено · код 0' : `Завершено · код ${run.exitCode}`;
  return 'Готов к запуску';
}

function p2RunPopoverHTML() {
  if (!ui.runPopoverOpen) return '';
  const runtime = state.runtime || {};
  const run = runtime.run || {};
  const project = selectedProject();
  const projectName = project ? project.name : 'Рабочая область';
  const command = ui.runCommandDraft != null ? ui.runCommandDraft : (run.savedCommand || run.command || run.suggestion || '');
  const suggestion = run.suggestion || '';
  return `<div class="p2-run-popover" role="dialog" aria-label="Команда запуска">
    <div class="p2-run-pop-head">
      <span class="p2-circle-ico accent" style="width:32px;height:32px">${icon('play', 10)}</span>
      <span class="p2-panel-head-text"><span class="p2-panel-head-title">Запуск</span><span class="p2-panel-head-sub">${esc(projectName)}</span></span>
      <span class="p2-row-space"></span>
      ${run.running ? p2Badge('Выполняется', 'var(--green)') : ''}
    </div>
    <div class="p2-run-pop-desc">Команда выполняется в рабочей папке через zsh. Локальный адрес из вывода откроется в браузере.</div>
    <div class="p2-run-pop-field">
      <div class="p2-run-pop-label">Команда запуска</div>
      <input id="runCommandInput" class="p2-run-input" value="${escAttr(command)}" placeholder="npm run dev" aria-label="Команда запуска" autocomplete="off" spellcheck="false">
    </div>
    ${suggestion && suggestion !== command ? `<button class="p2-run-suggest" data-action="p2-run-suggest" data-command="${escAttr(suggestion)}">${icon('sparkles', 9.5)}<span>Подставить: ${esc(suggestion)}</span></button>` : ''}
    <div class="p2-run-pop-actions">
      ${run.running ? p2Pill('Остановить', 'stop', 'glass', true, 'data-action="run-stop"') : ''}
      <span class="p2-row-space"></span>
      ${p2Pill('Запустить', 'play', 'accent', true, `data-action="run-start"${command.trim() ? '' : ' disabled'}`)}
    </div>
  </div>`;
}

function p2TerminalPanelHTML() {
  const runtime = state.runtime || {};
  const run = runtime.run || { running: false, command: '', output: '', suggestion: '', detectedURL: null, workspace: '', projectName: '' };
  const terminals = runtime.terminals || [];
  const t = ui.terminal || {};
  const tInfo = terminals.find((item) => item.id === t.id) || null;
  const running = !!(tInfo && tInfo.running);
  const statusColor = run.running ? 'var(--accent)' : (run.exitCode != null ? (run.exitCode === 0 ? 'var(--green)' : 'var(--red)') : 'var(--tertiary)');
  const headTitle = run.command ? `$ ${run.command}` : 'Терминал';
  const tabs = terminals.map((item) => `<div class="p2-pty-tab${item.id === t.id ? ' selected' : ''}">
    <button class="p2-pty-tab-main" data-action="terminal-switch" data-id="${escAttr(item.id)}" title="${escAttr(item.cwd || item.title || 'Терминал')}"><span class="p2-pty-dot${item.running ? ' on' : ''}"></span><span>${esc((item.title || 'Терминал').slice(0, 20))}</span></button>
    <button class="p2-pty-tab-x" data-action="p2-terminal-close-id" data-id="${escAttr(item.id)}" title="Закрыть терминал" aria-label="Закрыть терминал">${icon('x', 7.5)}</button>
  </div>`).join('');
  let outputArea;
  if (!run.output) {
    if (run.running) outputArea = `<div class="p2-loading grow">${p2Pulse(34)}<span>Запускаю процесс…</span></div>`;
    else outputArea = p2Hint('terminal', 'Здесь появится вывод', 'Нажмите Run, чтобы запустить команду в рабочей папке. Если в выводе появится локальный адрес, он откроется в браузере.', 'Настроить команду', 'data-action="p2-run-popover"');
  } else {
    const text = String(run.output);
    const shown = text.length > 50000 ? '… [начало вывода скрыто]\n' + text.slice(-50000) : text;
    outputArea = `<div class="p2-run-output-wrap"><pre id="runOutput" class="p2-run-output">${esc(shown)}</pre></div>`;
  }
  return `<div class="p2-terminal">
    <div class="p2-terminal-head">
      <span class="p2-circle-ico accent" style="width:34px;height:34px">${icon('terminal', 12)}</span>
      <span class="p2-panel-head-text"><span class="p2-panel-head-title${run.command ? ' mono small' : ''}">${esc(headTitle)}</span><span class="p2-panel-head-sub" style="color:${statusColor}">${esc(p2RunStatusText(run))}</span></span>
      <span class="p2-row-space"></span>
      ${run.running ? p2Pill('Стоп', 'stop', 'glass', true, 'data-action="run-stop"') : p2Pill('Run', 'play', 'accent', true, 'data-action="run-start"')}
      ${p2RoundBtn('sliders', 32, 11, 'data-action="p2-run-popover"', 'Команда запуска')}
    </div>
    <div class="p2-div strong"></div>
    ${ui.runPopoverOpen ? p2RunPopoverHTML() : ''}
    ${run.detectedURL ? `<div class="p2-run-url"><span>${icon('globe', 10.5)}<span>${esc(run.detectedURL)}</span></span>${p2Pill('Открыть', 'external', 'glass', true, `data-action="run-open-url" data-url="${escAttr(run.detectedURL)}"`)}</div>` : ''}
    <div class="p2-run-area">${outputArea}</div>
    <div class="p2-div strong"></div>
    <div class="p2-live-term">
      <div class="p2-live-head">
        <span class="p2-live-ico">${icon('terminal', 11)}</span>
        <span class="p2-live-title">Живой терминал · zsh (PTY)</span>
        <span class="p2-row-space"></span>
        ${p2IconBtn('plus', 26, 9.5, 'data-action="terminal-new"', 'Новый терминал в рабочей папке')}
        ${running
          ? `${p2Pill('Ctrl-C', 'stop', 'glass', true, 'data-action="terminal-ctrl-c"')}${p2Pill('Стоп', 'stop', 'glass', true, 'data-action="terminal-close"')}`
          : p2Pill('Старт', 'play', 'accent', true, 'data-action="terminal-new"')}
      </div>
      ${terminals.length > 1 ? `<div class="p2-pty-tabs">${tabs}</div>` : ''}
      <pre id="terminalOutput" class="p2-pty-output">${esc(t.output || (running ? 'Запуск оболочки…' : 'Нажмите «Старт», чтобы открыть постоянную оболочку zsh в рабочей папке.'))}</pre>
      <div class="p2-pty-input-row">
        <input id="terminalInput" placeholder="Команда в живой терминал…" aria-label="Команда в живой терминал" autocomplete="off" spellcheck="false">
        ${p2Pill('Отправить', 'ret', 'glass', true, 'data-action="terminal-send"')}
      </div>
    </div>
  </div>`;
}

/* ---------- Document preview ---------- */

function p2RenderDocumentPanel() {
  const doc = ui.document;
  if (!doc) return `<div class="p2-right-empty"><div class="p2-right-empty-title">Документ не выбран</div></div>`;
  const data = doc.data || {};
  const name = String(doc.path || '').split('/').pop() || 'Документ';
  const line = Number(doc.line) || null;
  const ext = name.split('.').pop().toLowerCase();
  const ico = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'svg'].includes(ext) ? 'image' : (ext === 'pdf' ? 'docFill' : (['docx', 'doc', 'rtf', 'odt', 'pages'].includes(ext) ? 'docTextFill' : 'docText'));
  const header = `<div class="p2-panel-head doc">
    <span class="p2-circle-ico accent" style="width:32px;height:32px">${icon(ico, 11.5)}</span>
    <span class="p2-panel-head-text"><span class="p2-panel-head-title small">${esc(name)}</span><span class="p2-panel-head-sub mono">${esc(doc.path || '')}</span></span>
    <span class="p2-row-space"></span>
    ${line ? p2Badge(`строка ${line}`, 'var(--accent)', { mono: true }) : ''}
    ${p2RoundBtn('pencil', 30, 10.5, 'data-action="p2-doc-editor"', 'Открыть в редакторе')}
    ${p2RoundBtn('folder', 30, 10.5, 'data-action="doc-reveal"', 'Показать в папке')}
    ${p2RoundBtn('external', 30, 10.5, 'data-action="doc-open-external"', 'Открыть в приложении по умолчанию')}
  </div><div class="p2-div strong"></div>`;
  if (ui.documentLoading) {
    return `<div class="p2-document">${header}<div class="p2-loading grow">${p2Pulse(28)}<span>Открываю…</span></div></div>`;
  }
  if (doc.error) {
    return `<div class="p2-document">${header}<div class="p2-state"><span class="p2-state-ico red">${icon('alert', 19)}</span><div class="p2-state-title">Не удалось открыть документ</div><div class="p2-state-msg">${esc(doc.error)}</div></div></div>`;
  }
  let body = '';
  if (data.kind === 'image' && data.dataUrl) {
    body = `<div class="p2-doc-image"><img src="${escAttr(data.dataUrl)}" alt=""></div>`;
  } else if (data.kind === 'text' || typeof data.content === 'string') {
    const content = String(data.content || '');
    if (ext === 'md' || ext === 'markdown') {
      body = `<div class="p2-doc-markdown markdown">${renderMarkdown(content)}</div>`;
    } else {
      const lines = content.split('\n');
      const shown = lines.length > 4000 ? lines.slice(0, 4000) : lines;
      const rows = shown.map((text, index) => {
        const n = index + 1;
        const isHit = line === n;
        return `<div class="p2-doc-line${isHit ? ' highlight' : ''}" data-line="${n}"><span class="p2-doc-num" style="${isHit ? 'color:var(--accent)' : ''}">${n}</span><span class="p2-doc-text">${esc(text || ' ')}</span></div>`;
      }).join('');
      body = `<div class="p2-doc-view" id="docView"><div class="p2-doc-textbox">${rows}${lines.length > shown.length ? `<div class="p2-doc-more">… ещё ${lines.length - shown.length} строк</div>` : ''}</div></div>`;
    }
  } else {
    body = `<div class="p2-state"><span class="p2-state-ico accent">${icon('docQuestionmark', 19)}</span><div class="p2-state-title">Бинарный файл</div><div class="p2-state-msg">Этот файл нельзя показать как текст — откройте его в приложении по умолчанию.</div></div>`;
  }
  return `<div class="p2-document">${header}${body}</div>`;
}

/* ---------- Session / Timeline / Code review ---------- */

function p2SessionPanelHTML() {
  const data = requireState();
  const thread = activeThreadOrNull();
  const runtime = state.runtime || {};
  if (!data) return '';
  const workspace = runtime.workspacePath || runtime.defaultWorkspacePath || '';
  const selection = activeModelSelection();
  const running = !!thread && isAgentRunning(thread.id);
  const runs = (data.subagentRuns || []).filter((r) => !thread || r.parentThreadID === thread.id);
  const jobs = runtime.jobs || [];
  const sides = (data.threads || []).filter((t) => thread && t.sideParentID === thread.id && !t.archived);
  const sessionRows = [
    p2SRow('Чат', thread ? thread.title : 'Новый чат'),
    p2SRow('Рабочая папка', workspace, '', true),
    p2SRow('Модель', selection.modelTitle),
    p2SRow('Сообщений', String(thread ? (thread.messages || []).length : 0)),
    p2SRow('Режим', thread && thread.chatMode ? 'Чат без инструментов' : (running ? 'Агент выполняется' : 'Агент готов')),
    thread && thread.goal ? p2SRow('Цель', thread.goal) : '',
    thread && thread.worktreePath ? p2SRow('Worktree', thread.worktreePath, '', true) : ''
  ].filter(Boolean).join(p2Divider());
  const subRows = runs.length ? runs.map((run, index) => `${index ? p2Divider() : ''}<div class="p2-sr"><div class="p2-sr-text"><div class="p2-sr-title">${esc(run.name || run.description || 'Субагент')}</div><div class="p2-sr-sub">${esc(p2StatusLabel(run.status))} · ${esc(shortRelativeDate(run.startedAt))}</div></div><span class="p2-row-space"></span>${p2Pill('Открыть', '', 'plain', true, `data-action="session-open-subagent" data-id="${escAttr(run.id)}"`)}</div>`).join('') : '<div class="p2-ss-note">Субагентов нет</div>';
  const jobRows = jobs.length ? jobs.map((job, index) => `${index ? p2Divider() : ''}<button class="p2-sr clickable" data-action="p2-job-open" data-id="${escAttr(job.id)}"><span class="p2-sr-text"><span class="p2-sr-title mono">${esc(job.id)}</span><span class="p2-sr-sub">${esc(p2StatusLabel(job.status))} · ${esc(String(job.command || job.title || '').replace(/\s+/g, ' ').slice(0, 70))}</span></span><span class="p2-row-space"></span><span class="p2-chev">${icon('chevronRight', 8.5)}</span></button>`).join('') : '<div class="p2-ss-note">Фоновых задач нет</div>';
  const sideRows = sides.length ? sides.map((side, index) => `${index ? p2Divider() : ''}<div class="p2-sr"><div class="p2-sr-text"><div class="p2-sr-title">${esc(side.title)}</div></div><span class="p2-row-space"></span>${p2Pill('Открыть', '', 'plain', true, `data-action="p2-sidechat-open" data-id="${escAttr(side.id)}"`)}</div>`).join('') : '<div class="p2-ss-note">Боковых чатов нет · /side создаёт ветку в правой панели</div>';
  const actions = `<div class="p2-ss-actions">
    ${running ? p2Pill('Остановить', 'stop', 'plain', true, 'data-action="stop-agent"') : ''}
    ${p2Pill('Timeline', 'chart', 'plain', true, 'data-action="p2-tab-open" data-kind="timeline"')}
    ${p2Pill('Code Review', 'seal', 'plain', true, 'data-action="p2-tab-open" data-kind="codeReview"')}
  </div>`;
  return `<div class="p2-panel">${p2PanelHeader('Панель сессии', 'panelSession')}
    <div class="p2-panel-scroll p2-ss-stack">
      ${p2SSection('Сессия', sessionRows)}
      ${p2SSection('Субагенты', subRows)}
      ${p2SSection('Фоновые задачи', jobRows)}
      ${p2SSection('Боковые чаты', sideRows)}
      ${p2SSection('Действия', actions)}
    </div>
  </div>`;
}

function p2TimelinePanelHTML() {
  const data = requireState();
  const thread = activeThreadOrNull();
  if (!data) return '';
  const items = [];
  if (thread) {
    for (const todo of thread.todos || []) {
      const st = todo.status === 'inProgress' ? 'in_progress' : todo.status;
      items.push({ date: thread.updatedAt, icon: st === 'completed' ? 'check' : (st === 'in_progress' ? 'circleDot' : 'circle'), title: todo.content, detail: `Задача · ${st}` });
    }
  }
  for (const run of (data.subagentRuns || []).filter((r) => !thread || r.parentThreadID === thread.id)) {
    items.push({ date: run.finishedAt || run.startedAt, icon: 'people', title: run.name || run.description || 'Субагент', detail: `Субагент · ${p2StatusLabel(run.status)}` });
  }
  for (const task of (state.runtime && state.runtime.teamTasks) || []) {
    items.push({ date: task.updatedAt || task.createdAt, icon: 'checklist', title: task.title, detail: `Team task · ${task.status}${task.owner ? ' · ' + task.owner : ''}` });
  }
  for (const sch of (state.runtime && state.runtime.schedules) || []) {
    items.push({ date: sch.nextRunAt || sch.createdAt, icon: 'clock', title: sch.title, detail: `Расписание · каждые ${sch.everyMinutes} мин` });
  }
  for (const message of ((thread && thread.messages) || []).slice(-30)) {
    items.push({ date: message.createdAt, icon: message.role === 'user' ? 'person' : (message.isError ? 'alert' : 'sparkles'), title: String(message.text || (message.toolCalls && message.toolCalls[0] && message.toolCalls[0].name) || 'Сообщение').replace(/\s+/g, ' ').slice(0, 100), detail: message.role === 'user' ? 'Запрос' : 'Агент' });
  }
  for (const side of (data.threads || []).filter((t) => thread && t.sideParentID === thread.id && !t.archived)) {
    items.push({ date: side.updatedAt, icon: 'message', title: side.title, detail: 'Боковой чат' });
  }
  items.sort((a, b) => String(b.date || '').localeCompare(String(a.date || '')));
  const body = !items.length
    ? `<div class="p2-state"><span class="p2-state-ico plain" style="background:none;border:none">${icon('chart', 24)}</span><div class="p2-state-title">Событий пока нет</div><div class="p2-state-msg">Здесь появляются задачи, субагенты, Team tasks, расписания, сообщения и боковые чаты.</div></div>`
    : `<div class="p2-panel-scroll"><div class="p2-timeline-list">${items.slice(0, 200).map((item) => `<div class="p2-timeline-row">
        <span class="p2-timeline-ico">${icon(item.icon, 11)}</span>
        <span class="p2-timeline-text"><span class="p2-timeline-title">${esc(item.title)}</span><span class="p2-timeline-sub">${esc(item.detail)} · ${esc(shortRelativeDate(item.date))}</span></span>
      </div>`).join('')}</div></div>`;
  return `<div class="p2-panel">${p2PanelHeader('Timeline', 'chart')}${body}</div>`;
}

function p2CodeReviewPanelHTML() {
  const changes = ui.changes;
  const entries = (changes && changes.files) || [];
  const diff = (changes && changes.diff) || '';
  const ws = (changes && changes.workspace) || '';
  const noteKey = 'melon-review-notes:' + ws;
  let notesText = '';
  try { notesText = localStorage.getItem(noteKey) || ''; } catch {}
  const entriesHTML = entries.length
    ? entries.slice(0, 80).map((entry, index) => `${index ? p2Divider() : ''}<div class="p2-review-file"><span class="p2-review-badge">${esc(String(entry.code || 'M').trim().charAt(0).toUpperCase())}</span><span class="p2-review-path">${esc(entry.file || '')}</span></div>`).join('')
    : '<div class="p2-ss-note">Незакоммиченных изменений нет или папка не git-репозиторий.</div>';
  const diffHTML = diff
    ? `<pre class="p2-review-diff">${esc(diff)}</pre><div class="p2-review-actions">${p2Pill('Копировать diff', 'copy', 'plain', true, 'data-action="copy-diff"')}</div>`
    : '<div class="p2-ss-note">Diff пуст</div>';
  return `<div class="p2-panel">${p2PanelHeader('Code Review', 'seal')}
    <div class="p2-panel-scroll p2-ss-stack">
      ${p2SSection('Изменения', `<div class="p2-review-head"><span class="p2-review-count">${entries.length} файл(ов)</span><span class="p2-row-space"></span>${p2Pill('Обновить', 'refresh', 'plain', true, 'data-action="changes-refresh"')}${changes && changes.prURL ? p2Pill('GitHub PR', 'external', 'plain', true, `data-action="open-pr-url" data-url="${escAttr(changes.prURL)}"`) : ''}</div>${entriesHTML}`)}
      ${p2SSection('Diff', diffHTML)}
      ${p2SSection('Заметки ревью', `<div class="p2-review-note-row"><textarea id="codeReviewNotes" class="p2-review-notes" rows="4" placeholder="Замечание по изменениям…">${esc(notesText)}</textarea></div><div class="p2-ss-note">Заметки сохраняются автоматически для этой рабочей папки.</div>`)}
    </div>
  </div>`;
}

/* ---------- Project details ---------- */

function p2ProjectPanelHTML() {
  const data = requireState();
  if (!data) return '';
  const project = selectedProject();
  const isDefault = !project;
  const title = isDefault ? 'Рабочая область' : 'Настройки проекта';
  const closeRow = `<div class="p2-proj-header">
    ${p2RoundBtn('x', 26, 9.5, 'data-action="close-right-panel"', 'Закрыть настройки проекта')}
    <span class="p2-row-space"></span>
    <span class="p2-proj-title">${esc(title)}</span>
    <span class="p2-row-space"></span>
    <span style="width:26px;height:26px"></span>
  </div><div class="p2-div strong"></div>`;
  if (!project) {
    return `<div class="p2-panel">${closeRow}<div class="p2-state">
      <span class="p2-state-ico plain" style="background:none;border:none">${icon('folder', 24)}</span>
      <div class="p2-state-title">Проект не выбран</div>
      <div class="p2-state-msg">Откройте папку проекта, чтобы увидеть настройки, навыки и артефакты.</div>
      ${p2Pill('Открыть проект…', 'folder', 'accent', true, 'data-action="project-add"')}
    </div></div>`;
  }
  const runtime = state.runtime || {};
  const selection = activeModelSelection();
  const thread = activeThreadOrNull();
  const presented = (thread && thread.presentedFiles) || [];
  const status = apiStatus();
  const skillsCount = (runtime.skills || []).length;
  const plugins = runtime.plugins || [];
  const enabledPlugins = plugins.filter((p) => p.enabled !== false).length;
  const detailRow = (ico, rowTitle, sub, tint, attrs) => `<button class="p2-detail-row" ${attrs} title="${escAttr(rowTitle)}">
    <span class="p2-detail-ico" style="color:${tint}">${icon(ico, 11)}</span>
    <span class="p2-detail-text"><span class="p2-detail-title">${esc(rowTitle)}</span><span class="p2-detail-sub">${esc(sub)}</span></span>
    <span class="p2-chev">${icon('chevronRight', 8.5)}</span>
  </button>`;
  const actionRow = (ico, rowTitle, tint, attrs) => `<button class="p2-action-row" ${attrs} title="${escAttr(rowTitle)}" style="color:${tint}">
    <span class="p2-action-row-ico">${icon(ico, 11.5)}</span><span class="p2-action-row-title">${esc(rowTitle)}</span><span class="p2-row-space"></span><span class="p2-chev">${icon('chevronRight', 8.5)}</span>
  </button>`;
  return `<div class="p2-panel">${closeRow}
    <div class="p2-panel-scroll"><div class="p2-proj-stack">
      <div class="p2-proj-hero">
        <span class="p2-proj-tile">${icon('folderFill', 28)}</span>
        <div class="p2-proj-name">${esc(project.name)}</div>
        <div class="p2-proj-path">${esc(project.path || '')}</div>
      </div>
      <div class="p2-proj-section">
        <div class="p2-ss-label">${isDefault ? 'РАБОЧАЯ ОБЛАСТЬ' : 'ПРОЕКТ'}</div>
        ${detailRow('keyFill', 'Melon API', status.text || 'API', 'var(--accent)', 'data-action="open-api-settings"')}
        ${detailRow('grid', 'Модель по умолчанию', selection.modelTitle, 'var(--blue)', 'data-action="model-picker-open"')}
        ${detailRow('book', 'Навыки', `${skillsCount} в проекте`, 'var(--green)', 'data-action="p2-skills-note"')}
        ${detailRow('puzzle', 'Плагины', `Включено ${enabledPlugins} из ${plugins.length}`, 'var(--accent)', 'data-action="p2-open-plugins"')}
        ${detailRow('shippingbox', 'Артефакты', presented.length ? `${presented.length} файл(а) результатов` : 'Пока пусто', 'var(--blue)', 'data-action="p2-tab-open" data-kind="artifacts"')}
      </div>
      <div class="p2-proj-section">
        <div class="p2-ss-label">ДЕЙСТВИЯ</div>
        ${actionRow('folder', 'Открыть папку в Finder', 'var(--text)', `data-action="p2-project-open-folder"`)}
        ${!isDefault ? actionRow('trash', 'Убрать проект из списка', 'var(--red)', `data-action="p2-project-remove" data-id="${escAttr(project.id)}"`) : ''}
      </div>
    </div></div>
  </div>`;
}

/* ---------- Artifacts ---------- */

function p2ArtifactsPanelHTML() {
  const thread = activeThreadOrNull();
  const files = (thread && thread.presentedFiles) || [];
  const rows = files.map((path) => {
    const name = String(path).split('/').pop();
    return `<button class="p2-artifact-row" data-action="open-doc" data-path="${escAttr(path)}" title="${escAttr(path + ' · нажмите, чтобы открыть')}">
      <span class="p2-artifact-ico">${icon('docFill', 11.5)}</span>
      <span class="p2-artifact-text"><span class="p2-artifact-name">${esc(name)}</span><span class="p2-artifact-path mono">${esc(path)}</span></span>
      <span class="p2-row-space"></span>
      <span class="p2-chev">${icon('chevronRight', 8.5)}</span>
    </button>`;
  }).join('');
  return `<div class="p2-panel">
    <div class="p2-artifacts-head">
      <span class="p2-artifacts-ico">${icon('shippingbox', 11.5)}</span>
      <span class="p2-panel-head-text"><span class="p2-panel-head-title" style="font-size:13px">Артефакты</span><span class="p2-panel-head-sub">Файлы-результаты агента (present)</span></span>
      <span class="p2-row-space"></span>
      ${files.length ? p2Badge(String(files.length), 'var(--blue)', { mono: true }) : ''}
    </div>
    <div class="p2-div strong"></div>
    ${files.length ? `<div class="p2-panel-scroll"><div class="p2-artifact-list">${rows}</div></div>`
      : `<div class="p2-state"><span class="p2-state-ico plain" style="background:none;border:none">${icon('shippingboxPlain', 24)}</span><div class="p2-state-title">Пока нет артефактов</div><div class="p2-state-msg">Когда агент покажет файлы инструментом present, они появятся здесь и откроются в просмотрщике.</div></div>`}
  </div>`;
}

/* ---------- Thought process ---------- */

function p2ThoughtItems(message) {
  const items = [];
  const reasoning = String(message.reasoning || '').trim();
  if (reasoning) {
    const paras = reasoning.split(/\n{2,}/).map((s) => s.trim()).filter(Boolean);
    paras.forEach((text, index) => items.push({ id: `r${index}`, kind: 'reasoning', text }));
  }
  (message.toolCalls || []).forEach((call, index) => items.push({ id: `t${index}`, kind: 'tool', call }));
  if (message.text && !message.isError) items.push({ id: 'final', kind: 'answer', text: String(message.text), intermediate: false });
  if (message.isError) items.push({ id: 'err', kind: 'error', text: message.errorNotice || message.text || 'Ошибка' });
  return items;
}

function p2ThoughtPanelHTML(tab) {
  const id = tab && tab.refID;
  const data = state.data || {};
  let message = null;
  let run = null;
  for (const thread of data.threads || []) {
    const found = (thread.messages || []).find((m) => m.id === id);
    if (found) { message = found; break; }
  }
  if (!message) {
    for (const r of data.subagentRuns || []) {
      const found = (r.messages || []).find((m) => m.id === id);
      if (found) { message = found; run = r; break; }
    }
  }
  const header = `<div class="p2-thought-head">
    ${p2RoundBtn('x', 30, 10.5, 'data-action="close-right-panel"', 'Закрыть размышления')}
    <span class="p2-row-space"></span>
    <span class="p2-thought-title">Размышления</span>
    <span class="p2-row-space"></span>
    <span style="width:30px;height:30px"></span>
  </div><div class="p2-div strong"></div>`;
  if (!message) {
    return `<div class="p2-panel">${header}<div class="p2-state">
      <span class="p2-state-ico plain" style="background:none;border:none">${icon('list', 24)}</span>
      <div class="p2-state-title">Размышления недоступны</div>
      <div class="p2-state-msg">Сообщение было удалено или чат очищен. Нажмите на «Размышления» в другом ответе.</div>
    </div></div>`;
  }
  const parentThread = (data.threads || []).find((t) => (t.messages || []).some((m) => m.id === message.id)) || null;
  const streaming = run ? run.status === 'running' && message.id === (run.messages || []).filter((m) => m.role === 'assistant').slice(-1)[0]?.id : (!!parentThread && isAgentRunning(parentThread.id) && (parentThread.messages || []).slice(-1)[0]?.id === message.id);
  const items = p2ThoughtItems(message);
  if (!items.length) {
    return `<div class="p2-panel">${header}<div class="p2-thought-empty">${p2Pulse(24)}<span>Модель обдумывает запрос…</span><span class="p2-thought-skel" style="width:160px"></span><span class="p2-thought-skel" style="width:210px"></span><span class="p2-thought-skel" style="width:120px"></span></div></div>`;
  }
  const expandedMap = ui.p2ThoughtExpanded || {};
  const lastItem = items[items.length - 1];
  const activeID = streaming && !message.finishedAt ? ((items.slice().reverse().find((it) => it.kind === 'tool' && (it.call.result == null || it.call.result === '')) || {}).id || (lastItem && lastItem.kind !== 'tool' ? lastItem.id : null)) : null;
  const formatArgs = (raw) => {
    const trimmed = String(raw || '').trim();
    if (!trimmed || trimmed === '{}') return '';
    try { return JSON.stringify(JSON.parse(trimmed), null, 2).slice(0, 5000); } catch { return trimmed.slice(0, 5000); }
  };
  const rows = items.map((item) => {
    const expanded = !!expandedMap[item.id];
    const isTool = item.kind === 'tool';
    const call = isTool ? item.call : null;
    const isError = item.kind === 'error' || (call && call.isError && call.result != null);
    const runningTool = isTool && (call.result == null || call.result === '');
    const active = item.id === activeID;
    let status;
    if (isTool) {
      if (runningTool) status = p2Pulse(20);
      else if (call.isError) status = `<span style="color:var(--red)">${icon('x', 10.5)}</span>`;
      else status = `<span style="color:var(--secondary)">${icon('check', 10.5)}</span>`;
    } else if (item.kind === 'error') {
      status = `<span style="color:var(--red)">${icon('x', 10.5)}</span>`;
    } else if (active) {
      status = p2Pulse(20);
    } else {
      status = `<span style="color:var(--secondary)">${icon('check', 10.5)}</span>`;
    }
    let title;
    if (item.kind === 'reasoning') title = item.text.replace(/\s+/g, ' ').slice(0, 110) || 'Размышление';
    else if (item.kind === 'answer') title = 'Финальный ответ';
    else if (item.kind === 'tool') title = p2DescribeToolCall(call.name, call.arguments);
    else title = 'Ошибка';
    let detail = '';
    if (expanded) {
      if (item.kind === 'reasoning') {
        detail = `<div class="p2-thought-detail"><div class="p2-thought-box">${esc(item.text)}</div></div>`;
      } else if (item.kind === 'answer') {
        detail = `<div class="p2-thought-detail"><div class="p2-thought-box answer"><div class="p2-thought-answer-head"><span class="p2-mono-label">Финальный ответ</span><span class="p2-row-space"></span>${p2CopyPill(item.text, 'Копировать ответ')}</div><div class="markdown">${renderMarkdown(item.text)}</div></div></div>`;
      } else if (item.kind === 'tool') {
        const argsText = formatArgs(call.arguments);
        const result = call.result == null ? null : String(call.result);
        const shownResult = result == null ? '' : (result.length > 9000 ? result.slice(0, 9000) + '\n… вывод обрезан' : result);
        detail = `<div class="p2-thought-detail"><div class="p2-thought-box">
          ${argsText ? `<div class="p2-thought-box-head"><span class="p2-mono-label">АРГУМЕНТЫ</span><span class="p2-row-space"></span>${p2CopyPill(String(call.arguments || ''), 'Копировать аргументы')}</div><pre class="p2-thought-pre">${esc(argsText)}</pre>` : ''}
          ${result != null ? `<div class="p2-thought-box-head"><span class="p2-mono-label" style="${call.isError ? 'color:rgba(255,121,118,0.9)' : ''}">${call.isError ? 'ОШИБКА' : 'РЕЗУЛЬТАТ'}</span><span class="p2-row-space"></span>${call.outputPath ? p2Pill('Открыть полный вывод', 'doc', 'glass', true, `data-action="open-full-output" data-path="${escAttr(call.outputPath)}"`) : ''}${result !== '' ? p2CopyPill(result, 'Копировать результат') : ''}</div><pre class="p2-thought-pre" style="${call.isError ? 'color:rgba(255,121,118,0.9)' : ''}">${esc(shownResult || '(пусто)')}</pre>` : `<div class="p2-tool-running">${p2Pulse(24)}<span>Выполняется…</span></div>`}
        </div></div>`;
      } else if (item.kind === 'error') {
        detail = `<div class="p2-thought-detail"><div class="p2-thought-box"><div class="p2-thought-error">${esc(item.text)}</div></div></div>`;
      }
    }
    return `<div class="p2-thought-item">
      <button class="p2-thought-row" data-action="p2-thought-toggle" data-key="${escAttr(item.id)}">
        <span class="p2-thought-status">${status}</span>
        <span class="p2-thought-row-title" style="${isError ? 'color:rgba(255,121,118,0.92)' : (active ? 'color:var(--text)' : 'color:var(--secondary)')}">${esc(title)}</span>
        <span class="p2-thought-chev${expanded ? ' open' : ''}">${icon('chevronRight', 8.5)}</span>
      </button>
      ${detail}
      ${isTool && expanded && call && call.result == null ? '' : ''}
    </div>`;
  }).join(`<div class="p2-thought-sep"></div>`);
  const liveFooter = streaming ? `<div class="p2-thought-live">${thinkingGlyph(20)}<span class="p2-thought-live-text">Размышляет</span><span class="p2-thought-live-time">· ${reasoningClock(Math.max(0, Math.floor((Date.now() - new Date(message.createdAt || Date.now()).getTime()) / 1000)))}</span></div>` : '';
  return `<div class="p2-panel">${header}<div class="p2-panel-scroll"><div class="p2-thought-list">${rows}${liveFooter}</div></div></div>`;
}

/* ---------- Subagent chat ---------- */

function p2SubagentPanelHTML(tab) {
  const data = requireState();
  const id = (tab && tab.refID) || ui.subagentID;
  const run = data && (data.subagentRuns || []).find((r) => r.id === id);
  if (!run) {
    return `<div class="p2-panel"><div class="p2-state">
      <span class="p2-state-ico plain" style="background:none;border:none">${icon('people', 24)}</span>
      <div class="p2-state-title">Субагент не найден</div>
      <div class="p2-state-msg">Чат субагента живёт, пока открыто приложение. Запустите subagent снова, чтобы открыть новый чат.</div>
    </div></div>`;
  }
  const tint = run.status === 'running' ? 'var(--accent)' : (run.status === 'completed' ? 'var(--green)' : (run.status === 'failed' ? 'var(--red)' : 'var(--tertiary)'));
  const modelInfo = p2ModelInfo(run.providerID || run.modelProviderID || null, run.modelID || '');
  const headIco = run.status === 'running' ? 'ellipsis' : (run.status === 'failed' ? 'alert' : 'check');
  const pseudoThread = { id: run.id, title: run.title || run.name || 'Субагент', messages: run.messages || [] };
  const messages = run.messages || [];
  const hasAssistant = messages.some((m) => m.role === 'assistant');
  const rows = messages.filter((m) => m.role === 'user' || m.role === 'assistant').map((m) => p2RenderMessageHTML(m, pseudoThread)).join('');
  const placeholder = (!hasAssistant && run.status === 'running') ? `<div class="p2-sub-placeholder"><img src="../../assets/melon.svg" alt=""><span>Субагент готовит ответ…</span></div>` : '';
  const notice = run.errorNotice ? `<div class="p2-sub-notice${run.status === 'cancelled' ? ' stopped' : ''}">
    <div class="p2-sub-notice-title">${run.status === 'cancelled' ? 'Субагент остановлен' : 'Ошибка субагента'}</div>
    <div class="p2-sub-notice-text">${esc(run.errorNotice)}</div>
  </div>` : '';
  const isRunning = run.status === 'running';
  return `<div class="p2-panel p2-subagent">
    <div class="p2-sub-head">
      <span class="p2-circle-ico" style="width:32px;height:32px;color:${tint};background:${tint === 'var(--green)' ? 'rgba(139,229,174,0.12)' : (tint === 'var(--red)' ? 'rgba(255,121,118,0.12)' : (tint === 'var(--accent)' ? 'rgba(255,218,108,0.12)' : 'rgba(255,255,255,0.06)'))};border-color:var(--hairline)">${icon(headIco, 12)}</span>
      <span class="p2-panel-head-text"><span class="p2-panel-head-title" style="font-size:13px">${esc(run.title || run.name || 'Субагент')}</span><span class="p2-panel-head-sub">Субагент · ${esc(modelInfo.title)} · ${esc(p2StatusLabel(run.status))}</span></span>
      <span class="p2-row-space"></span>
    </div>
    <div class="p2-div strong"></div>
    <div class="p2-sub-transcript">${placeholder}${rows}${notice}</div>
    <div class="p2-div strong"></div>
    <div class="p2-sub-composer">
      <input id="subagentInput" class="p2-sub-input" placeholder="${isRunning ? 'Субагент работает… Можно подготовить следующее сообщение' : 'Продолжите задачу или задайте вопрос…'}" aria-label="Сообщение субагенту" autocomplete="off">
      <div class="p2-sub-composer-row">
        <span class="p2-sub-composer-label">${isRunning ? 'Субагент работает…' : 'Задача субагенту'}</span>
        <span class="p2-row-space"></span>
        ${isRunning ? p2Pill('Стоп', 'stop', 'glass', true, `data-action="subagent-interrupt" data-id="${escAttr(run.id)}"`) : ''}
        <button class="p2-sub-send" data-action="subagent-send" data-id="${escAttr(run.id)}" title="${isRunning ? 'Субагент ещё работает' : 'Отправить задачу субагенту'}" aria-label="Отправить задачу субагенту">${icon('send', 11.5)}</button>
      </div>
    </div>
  </div>`;
}

/* ---------- Job output ---------- */

function p2JobStateTitle(job) {
  if (job.status === 'running') return 'выполняется';
  if (job.status === 'completed') return 'завершена';
  if (job.status === 'failed' || job.status === 'timeout') return 'ошибка';
  return 'остановлена';
}

function p2JobPanelHTML(tab) {
  const runtime = state.runtime || {};
  const id = tab && tab.refID;
  const job = (runtime.jobs || []).find((j) => j.id === id);
  const snap = ui.jobOutputs && ui.jobOutputs[id];
  if (!job && !snap) {
    return `<div class="p2-panel"><div class="p2-state">
      <span class="p2-state-ico plain" style="background:none;border:none">${icon('terminal', 24)}</span>
      <div class="p2-state-title">Задача не найдена</div>
      <div class="p2-state-msg">Фоновые задачи живут, пока открыто приложение. Запустите команду через bash с run_in_background.</div>
    </div></div>`;
  }
  const info = snap || job;
  const isRunning = info.status === 'running';
  const failed = ['failed', 'timeout'].includes(info.status);
  const tint = isRunning ? 'var(--accent)' : (failed ? 'var(--red)' : 'var(--green)');
  const output = snap ? String(snap.output || '') : '';
  const title = info.title || id || 'Фоновая задача';
  const header = `<div class="p2-job-head">
    <span class="p2-circle-ico" style="width:32px;height:32px;color:${tint};background:${isRunning ? 'rgba(255,218,108,0.12)' : (failed ? 'rgba(255,121,118,0.12)' : 'rgba(139,229,174,0.12)')};border-color:var(--hairline)">${icon('terminal', 11.5)}</span>
    <span class="p2-panel-head-text"><span class="p2-panel-head-title small">${esc(title)}</span><span class="p2-panel-head-sub">${esc(info.id || id)} · ${esc(p2JobStateTitle(info))} · запущена ${esc(shortRelativeDate(info.startedAt))}</span></span>
    <span class="p2-row-space"></span>
    ${output ? p2CopyPill(output, 'Копировать вывод задачи') : ''}
    ${isRunning ? p2RoundBtn('stop', 27, 9.5, `data-action="p2-job-kill" data-id="${escAttr(id)}"`, 'Остановить фоновую задачу') : ''}
  </div>
  <div class="p2-job-cmdstrip"><span class="p2-job-cmd">${esc(String(info.command || '').replace(/\s+/g, ' ').slice(0, 160))}</span><span class="p2-row-space"></span><span class="p2-job-cwd" title="${escAttr(info.cwd || '')}">${esc(String(info.cwd || '').slice(0, 36))}</span></div>
  <div class="p2-div strong"></div>`;
  let body;
  if (!snap) body = `<div class="p2-loading grow">${p2Pulse(28)}<span>Загружаю вывод…</span></div>`;
  else if (!output.trim()) {
    body = `<div class="p2-state">
      <span class="p2-state-ico plain" style="background:none;border:none">${icon(isRunning ? 'hourglass' : 'doc', 20)}</span>
      <div class="p2-state-title" style="font-size:12.5px">${isRunning ? 'Задача ещё ничего не вывела' : 'У задачи нет вывода'}</div>
      <div class="p2-state-msg">${isRunning ? 'Вывод появится здесь по мере выполнения.' : 'Команда завершилась без вывода.'}</div>
    </div>`;
  } else {
    body = `<pre class="p2-job-panel-output">${esc(output)}</pre>`;
  }
  return `<div class="p2-panel">${header}${body}</div>`;
}

/* ---------- Side chat ---------- */

function p2SideChatPanelHTML(tab) {
  const data = requireState();
  const thread = data && (data.threads || []).find((t) => t.id === (tab && tab.refID));
  if (!thread) return `<div class="p2-panel">${p2PanelHeader('Боковой чат', 'message')}<div class="p2-state"><div class="p2-state-title" style="font-size:12px">Боковой чат не найден</div></div></div>`;
  const messages = (thread.messages || []).slice(-80);
  const rows = messages.map((m) => `<div class="p2-side-msg">
    <div class="p2-side-role">${m.role === 'user' ? 'Вы' : 'Агент'}</div>
    <div class="p2-side-text" style="${m.isError ? 'color:var(--red)' : ''}">${esc(m.text || (m.toolCalls || []).map((c) => c.name).join(', '))}</div>
  </div>`).join('');
  return `<div class="p2-panel p2-sidechat">
    ${p2PanelHeader(thread.title || 'Боковой чат', 'message')}
    <div class="p2-side-scroll">${rows || '<div class="p2-ss-note">Пустой боковой чат. Напишите сообщение, чтобы продолжить ветку отдельно от основного чата.</div>'}</div>
    <div class="p2-div"></div>
    <div class="p2-side-composer">
      <input id="sideChatInput" class="p2-side-input" placeholder="Сообщение в боковой чат…" aria-label="Сообщение в боковой чат" autocomplete="off">
      ${p2Pill('Отправить', 'send', 'accent', true, `data-action="p2-side-send" data-id="${escAttr(thread.id)}"`)}
    </div>
  </div>`;
}

function p2PanelContentHTML(kind, tab) {
  switch (kind) {
    case 'files': return p2FilesPanelHTML();
    case 'browser': return p2BrowserPanelHTML();
    case 'terminal': return p2TerminalPanelHTML();
    case 'changes': return p2ChangesContentHTML();
    case 'codeReview': return p2CodeReviewPanelHTML();
    case 'session': return p2SessionPanelHTML();
    case 'timeline': return p2TimelinePanelHTML();
    case 'document': return p2RenderDocumentPanel();
    case 'project': return p2ProjectPanelHTML();
    case 'artifacts': return p2ArtifactsPanelHTML();
    case 'thoughtProcess': return p2ThoughtPanelHTML(tab);
    case 'subagent': case 'subagentChat': return p2SubagentPanelHTML(tab);
    case 'job': return p2JobPanelHTML(tab);
    case 'sideChat': return p2SideChatPanelHTML(tab);
    default: return p2RightEmptyHTML();
  }
}

let p2RightSignatureCache = '';
function p2RenderRightPanelParity(force = false) {
  const el = document.getElementById('rightPanel');
  if (!el) return;
  if (!ui.rightPanel) {
    if (ui.rightBarVisible && p2TabList().length === 0) {
      const html = p2RightTabBarHTML() + p2RightEmptyHTML();
      if (el.innerHTML !== html) el.innerHTML = html;
    } else if (el.innerHTML) {
      el.innerHTML = '';
    }
    p2RightSignatureCache = '';
    return;
  }
  p2ReconcileTabs();
  const tab = p2ActiveTab();
  if (!tab) { el.innerHTML = ''; return; }
  if (tab.kind === 'browser' && !force && document.getElementById('browserWebview')) return;
  const kind = tab.kind;
  const derivedSig = JSON.stringify([
    kind, tab.id, tab.title || '',
    ui.files ? [ui.files.path || '', (ui.files.entries || []).length, ui.files.loading ? 1 : 0, ui.files.error || '', ui.files.file ? [ui.files.file.path || '', ui.files.file.kind || '', String(ui.files.file.content || '').length, String(ui.files.file.dataUrl || '').length] : null] : null,
    ui.changes ? [ui.changes.error || '', ui.changes.isGit ? 1 : 0, (ui.changes.files || []).length, String(ui.changes.diff || '').length] : null,
    ui.changesLoading ? 1 : 0,
    ui.terminal ? [ui.terminal.id || '', String(ui.terminal.output || '').length] : null,
    ui.browserURL || '',
    ui.document ? [ui.document.path || '', ui.document.line || '', ui.document.data ? [ui.document.data.kind || '', String(ui.document.data.content || '').length, String(ui.document.data.dataUrl || '').length] : null] : null,
    ui.documentLoading ? 1 : 0,
    ui.jobOutputs && tab.refID ? String((ui.jobOutputs[tab.refID] || {}).output || '').length + ':' + ((ui.jobOutputs[tab.refID] || {}).status || '') : '',
    (state.runtime && state.runtime.runningThreadIDs || []).join(','),
    (state.runtime && state.runtime.pausedThreadIDs || []).join(','),
    (state.runtime && state.runtime.jobs || []).map((j) => j.id + ':' + j.status).join(','),
    JSON.stringify(ui.p2ThoughtExpanded || {}),
    ui.runPopoverOpen ? 1 : 0,
    ui.filesMenuOpen ? 1 : 0,
    (state.data && state.data.subagentRuns || []).map((r) => r.id + ':' + r.status + ':' + (r.messages || []).length).join(',')
  ]);
  if (!force && derivedSig === p2RightSignatureCache) return;
  p2RightSignatureCache = derivedSig;
  const active = document.activeElement;
  const activeId = active && el.contains(active) ? active.id : '';
  const activeSelection = activeId && active.selectionStart != null ? [active.selectionStart, active.selectionEnd] : null;
  const editor = document.getElementById('fileEditor');
  const editorScroll = editor ? { top: editor.scrollTop, left: editor.scrollLeft } : null;
  const bodyHTML = p2PanelContentHTML(kind, tab);
  el.innerHTML = p2RightTabBarHTML() + `<div class="p2-panel-host">${bodyHTML}</div>`;
  if (typeof bindPanelEvents === 'function') bindPanelEvents();
  if (kind === 'files' && ui.files && ui.files.file && ui.files.file.kind === 'text') {
    if (typeof bindFileEditorEvents === 'function') bindFileEditorEvents();
    p2BindFileEditorExtras();
    if (ui.fileSavedContent == null) ui.fileSavedContent = ui.files.file.content || '';
  }
  if (activeId) {
    const next = document.getElementById(activeId);
    if (next && next.focus) {
      next.focus();
      if (activeSelection && next.setSelectionRange) { try { next.setSelectionRange(activeSelection[0], activeSelection[1]); } catch {} }
    }
  }
  if (editorScroll) {
    const nextEditor = document.getElementById('fileEditor');
    if (nextEditor) { nextEditor.scrollTop = editorScroll.top; nextEditor.scrollLeft = editorScroll.left; if (typeof syncFileEditorScroll === 'function') syncFileEditorScroll(); }
  }
  if (kind === 'document' && ui.document && ui.document.line) {
    setTimeout(() => {
      const lineEl = document.querySelector('.p2-doc-line.highlight');
      if (lineEl) lineEl.scrollIntoView({ block: 'center' });
    }, 40);
  }
  if (kind === 'job' && tab.refID && !(ui.jobOutputs && ui.jobOutputs[tab.refID])) {
    p2FetchJobSnapshot(tab.refID);
  }
}

function p2BindFileEditorExtras() {
  const saveBtn = document.querySelector('.p2-save-file');
  const cacheBtn = document.getElementById('fileEditor');
  if (cacheBtn && ui.fileSavedContent == null) ui.fileSavedContent = cacheBtn.value;
  if (cacheBtn && typeof cacheBtn.addEventListener === 'function' && !cacheBtn.__p2Bound) {
    cacheBtn.__p2Bound = true;
    cacheBtn.addEventListener('input', () => {
      const dirty = cacheBtn.value !== (ui.fileSavedContent || '');
      ui.fileDirty = dirty;
      const btn = document.querySelector('.p2-save-file');
      if (btn) {
        btn.disabled = !dirty;
        btn.className = 'p2-pill ' + (dirty ? 'accent' : 'quiet') + ' compact p2-save-file';
        btn.innerHTML = `${icon(dirty ? 'save' : 'check', 10.5)}<span>${dirty ? 'Сохранить' : 'Сохранено'}</span>`;
      }
      const badgeHost = btn && btn.parentElement;
      const existing = document.querySelector('.p2-file-dirty-badge');
      if (dirty && !existing && badgeHost) {
        const span = document.createElement('span');
        span.className = 'p2-badge p2-file-dirty-badge';
        span.style.color = 'var(--accent)';
        span.innerHTML = '<span>Изменён</span>';
        badgeHost.insertBefore(span, btn);
      } else if (!dirty && existing) existing.remove();
    });
  }
}

async function p2FetchJobSnapshot(id) {
  try {
    const snap = await call('jobs:snapshot', id);
    if (!ui.jobOutputs) ui.jobOutputs = {};
    if (snap) ui.jobOutputs[id] = snap;
    if (ui.rightPanel === 'job') p2RenderRightPanelParity(true);
    p2RenderPopovers();
  } catch {}
}

/* ---------------------------- Settings v2 ---------------------------- */

Object.assign(ICON_PATHS, {
  collapse: '<polyline points="4 14 10 14 10 20"/><polyline points="20 10 14 10 14 4"/><line x1="14" y1="10" x2="21" y2="3"/><line x1="3" y1="21" x2="10" y2="14"/>',
  sliders: '<line x1="4" y1="21" x2="4" y2="14"/><line x1="4" y1="10" x2="4" y2="3"/><line x1="12" y1="21" x2="12" y2="12"/><line x1="12" y1="8" x2="12" y2="3"/><line x1="20" y1="21" x2="20" y2="16"/><line x1="20" y1="12" x2="20" y2="3"/><line x1="1" y1="14" x2="7" y2="14"/><line x1="9" y1="8" x2="15" y2="8"/><line x1="17" y1="16" x2="23" y2="16"/>',
  forward: '<path d="M5 4l10 8-10 8z" fill="currentColor" stroke="none"/>',
  cpu: '<rect x="6" y="6" width="12" height="12" rx="2"/><rect x="9.5" y="9.5" width="5" height="5" rx="1"/><path d="M9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4"/>'
});

function p2SetTabHeader(iconName, title, subtitle = '', trailing = '') {
  return `<div class="p2-set-tabhead">
    <span class="p2-set-icon-badge lg">${icon(iconName, 12)}</span>
    <span class="p2-set-tabhead-text"><span class="p2-set-tabhead-title">${esc(title)}</span>${subtitle ? `<span class="p2-set-tabhead-sub">${esc(subtitle)}</span>` : ''}</span>
    <span class="p2-row-space"></span>
    ${trailing}
  </div>`;
}

function p2SetSection(title, content, trailing = '') {
  return `<div class="settings-section p2-set-sec">
    <div class="settings-section-head p2-set-sec-head"><span class="settings-section-title p2-set-sec-title">${esc(title)}</span><span class="p2-row-space"></span>${trailing}</div>
    <div class="settings-panel p2-set-panel">${content}</div>
  </div>`;
}

function p2SetRow(title, subtitle = '', trailing = '', mono = false) {
  return `<div class="p2-set-row">
    <div class="p2-set-row-text"><div class="p2-set-row-title">${esc(title)}</div>${subtitle ? `<div class="p2-set-row-sub${mono ? ' mono' : ''}">${esc(subtitle)}</div>` : ''}</div>
    <span class="p2-row-space"></span>
    ${trailing}
  </div>`;
}

function p2SetLabel(title, hint = '') {
  return `<div class="p2-set-label-wrap"><div class="p2-set-label">${esc(title)}</div>${hint ? `<div class="p2-set-label-hint">${esc(hint)}</div>` : ''}</div>`;
}

function p2SetInput(id, value, placeholder = '', opts = {}) {
  const { type = 'text', mono = true, attrs = '', readonly = false } = opts;
  return `<input class="p2-set-field${mono ? ' mono' : ''}" id="${escAttr(id)}" type="${escAttr(type)}" value="${escAttr(value ?? '')}" placeholder="${escAttr(placeholder)}" autocomplete="off" spellcheck="false"${readonly ? ' readonly' : ''} ${attrs}>`;
}

function p2SetTextarea(id, value, placeholder = '', rows = 3, attrs = '') {
  return `<textarea class="p2-set-field mono p2-set-textarea" id="${escAttr(id)}" rows="${rows}" placeholder="${escAttr(placeholder)}" spellcheck="false" ${attrs}>${esc(value ?? '')}</textarea>`;
}

function p2SetSelect(id, value, options, attrs = '') {
  return `<select class="p2-set-field p2-set-select" id="${escAttr(id)}" ${attrs}>${options.map(([v, label]) => `<option value="${escAttr(v)}" ${String(v) === String(value) ? 'selected' : ''}>${esc(label)}</option>`).join('')}</select>`;
}

function p2SetDivider() { return '<div class="p2-div"></div>'; }

function p2SetEffortCompact(value, modelID) {
  return `<div class="p2-set-effort">${[['', 'Авто'], ['low', 'Low'], ['medium', 'Medium'], ['high', 'High']].map(([v, label]) => `<button class="p2-set-effort-btn${String(value || '') === v ? ' selected' : ''}" data-model-opt="reasoningEffort" data-model="${escAttr(modelID || '')}" data-value="${v}" type="button">${label}</button>`).join('')}</div>`;
}

function p2RenderAccountTab() {
  const data = state.data || {};
  const account = data.account || {};
  const user = account.user || {};
  const runtime = state.runtime || {};
  const appVersion = runtime.appVersion || '0.3.0';
  const tabs = [
    ['account', 'account', 'Аккаунт'],
    ['general', 'sliders', 'Общие'],
    ['providers', 'providers', 'Провайдеры'],
    ['plugins', 'plugins', 'Плагины'],
    ['mcp', 'network', 'MCP']
  ];
  const nav = tabs.map(([id, ico, label]) => `<button class="p2-set-tab${ui.settingsTab === id ? ' active' : ''}" data-action="settings-tab" data-tab="${id}"><span class="p2-set-tab-ico">${icon(ico, 11.5)}</span><span class="p2-set-tab-label">${esc(label)}</span>${id === 'general' && runtime.hasAvailableUpdate ? '<span class="p2-set-update-dot" title="Доступно обновление"></span>' : ''}</button>`).join('');
  return `<div class="overlay-backdrop p2-settings-backdrop" data-overlay="settings">
    <div class="settings-modal p2-settings-modal" data-modal="settings" role="dialog" aria-modal="true" aria-label="Настройки">
      <div class="settings-head p2-set-head">
        <span class="p2-set-icon-badge lg">${icon('settingsFill', 12)}</span>
        <h2>Настройки</h2>
        <span class="p2-row-space"></span>
        ${p2RoundBtn('x', 30, 10.5, 'data-action="close-settings"', 'Закрыть настройки', 'plain')}
      </div>
      <div class="p2-div"></div>
      <div class="settings-body p2-set-body">
        <div class="settings-side p2-set-side">
          ${nav}
          <span class="p2-row-space"></span>
          <div class="p2-set-side-foot">${icon('lock', 9)}<span>Melon Harness · ${esc(appVersion)}</span></div>
        </div>
        <div class="p2-set-vdiv"></div>
        <div class="settings-main p2-set-main">
          <div class="settings-scroll p2-set-scroll">${p2SetTabHeaderById(ui.settingsTab)}${p2RenderSettingsTabParity(ui.settingsTab)}</div>
        </div>
      </div>
    </div>
  </div>`;
}

function p2SetTabHeaderById(tab) {
  const data = state.data || {};
  const user = (data.account && data.account.user) || {};
  switch (tab) {
    case 'account': {
      const signedIn = !!(data.account && data.account.signedIn);
      const sub = signedIn ? (String(user.email || '').trim() || String(user.displayName || '').trim() || 'melon.su') : 'melon.su';
      const trailing = signedIn ? p2SBadge('вход выполнен', 'var(--green)', { dot: true }) : '';
      return p2SetTabHeader('personFill', 'Аккаунт', sub, trailing);
    }
    case 'providers':
      return p2SetTabHeader('providers', 'Провайдеры', 'Melon API и свои OpenAI-совместимые шлюзы');
    case 'plugins': {
      const plugins = (state.runtime && state.runtime.plugins) || [];
      const enabled = plugins.filter((p) => p.enabled !== false).length;
      return p2SetTabHeader('plugins', 'Плагины', `Включено ${enabled} из ${plugins.length}`);
    }
    case 'mcp':
      return p2SetTabHeader('network', 'MCP', 'Серверы, коннекторы и импорт конфигураций');
    default:
      return p2SetTabHeader('sliders', 'Общие', 'Подключение, модель и интерфейс');
  }
}

function p2AccountTabV2() {
  const data = state.data || {};
  const account = data.account || {};
  const user = account.user || {};
  const config = data.config || {};
  const runtime = state.runtime || {};
  const tokens = (n) => (typeof formatTokens === 'function' ? formatTokens(n) : String(n || 0));
  if (!account.signedIn) {
    return `${p2SetSection('Вход', `<div class="p2-set-text">Войдите по почте — ключ и бонусные модели подтянутся автоматически.</div><div class="p2-set-row-actions">${p2Pill('Войти по почте', 'envelope', 'accent', true, 'data-action="p2-show-login"')}</div>`)}`;
  }
  const bonus = account.bonus || null;
  const bonusRows = [];
  if (bonus) {
    if (bonus.unlimited) bonusRows.push(p2SetRow('Дневной лимит', 'Без ограничений'));
    else if (Number(bonus.limit) > 0) bonusRows.push(p2SetRow('Осталось сегодня', `${tokens(bonus.remaining)} из ${tokens(bonus.limit)} токенов`));
    if (Number(bonus.used) > 0 && bonus.unlimited) bonusRows.push(p2SetRow('Израсходовано сегодня', `${tokens(bonus.used)} токенов`));
    if (Array.isArray(bonus.models) && bonus.models.length) bonusRows.push(p2SetRow('Моделей в бонусе', String(bonus.models.length)));
    if (bonus.rankName) bonusRows.push(p2SetRow('Ранг', String(bonus.rankName)));
    if (bonus.resetsAt) bonusRows.push(p2SetRow('Сброс лимита', p2ResetTime(bonus.resetsAt)));
    if (bonus.checkedIn) bonusRows.push(p2SetRow('Чек Ин', 'Отмечено сегодня'));
  } else {
    bonusRows.push('<div class="p2-set-text">Бонусные модели загружаются…</div>');
  }
  if (ui.accountMessage) bonusRows.push(`<div class="${ui.accountError ? 'p2-set-red' : 'p2-set-green'}">${esc(ui.accountMessage)}</div>`);
  const bonusSection = p2SetSection('Бонусные модели', bonusRows.join(p2SetDivider()), p2Pill('Обновить', 'refresh', 'plain', true, 'data-action="account-refresh"'));
  let referralSection = '';
  if (bonus && (bonus.referralURL || bonus.telegramReferralURL)) {
    const refRow = (title, url) => `<div class="p2-set-row">
      <div class="p2-set-row-text"><div class="p2-set-row-title">${esc(title)}</div><div class="p2-set-row-sub mono">${esc(url)}</div></div>
      <span class="p2-row-space"></span>
      ${p2Pill('Копировать', 'copy', 'plain', true, `data-action="copy-referral" data-url="${escAttr(url)}"`)}
      ${p2RoundBtn('arrowUpRight', 26, 10, `data-action="open-url" data-url="${escAttr(url)}"`, 'Открыть ссылку', 'plain')}
    </div>`;
    const rows = [];
    if (bonus.referralURL) rows.push(refRow('Реферальная ссылка', bonus.referralURL));
    if (bonus.telegramReferralURL) rows.push(refRow('Telegram', bonus.telegramReferralURL));
    referralSection = p2SetSection('Пригласить друзей', rows.join(p2SetDivider()));
  }
  const actions = `<div class="p2-set-row-actions">
    ${p2Pill(ui.checkInBusy ? 'Отмечаю…' : 'Чек ин', ui.checkInBusy ? '' : 'calendarCheck', 'accent', true, `data-action="account-checkin"${ui.checkInBusy || (bonus && bonus.checkedIn) ? ' disabled' : ''}`)}
    ${p2Pill('Выйти из аккаунта', 'logout', 'plain-danger', true, 'data-action="account-signout"')}
  </div>
  <div class="p2-set-row-actions">
    ${p2Pill('Получить ключ', 'keyFill', 'plain', true, 'data-action="open-url" data-url="https://melon.su/console/token"')}
    ${p2Pill('Личный кабинет', 'account', 'plain', true, 'data-action="open-url" data-url="https://melon.su/console"')}
  </div>`;
  return `${bonusSection}${referralSection}${actions}`;
}

function p2GeneralTabV2() {
  const data = state.data || {};
  const config = data.config || {};
  const runtime = state.runtime || {};
  const selection = activeModelSelection();
  const phase = ui.updatePhase || runtime.update || { state: 'idle' };
  const signedIn = !!(data.account && data.account.signedIn);
  const keyIsSaved = !!(config.apiKey && String(config.apiKey).trim());
  const keyFromAccount = keyIsSaved && signedIn && data.account && data.account.apiKey && data.account.apiKey === config.apiKey;
  const showKey = !!ui.showKey;
  const connStatus = (() => {
    if (ui.connectionMessage) {
      const ok = ui.connectionOK !== false;
      return `<div class="p2-set-status">${icon(ok ? 'check' : 'alert', 10)}<span style="color:${ok ? 'var(--secondary)' : 'var(--red)'}">${esc(ui.connectionMessage)}</span></div>`;
    }
    if (!keyIsSaved) return `<div class="p2-set-status">${icon('key', 10)}<span>Ключ ещё не добавлен</span></div>`;
    if (signedIn) return `<div class="p2-set-status">${icon('check', 10)}<span>Аккаунт Melon подключён · ключ аккаунта</span></div>`;
    return `<div class="p2-set-status">${icon('check', 10)}<span>Ключ сохранён</span></div>`;
  })();
  const connectionSection = p2SetSection('Подключение', `
    <div class="p2-set-label-row">
      ${p2SetLabel('API-ключ')}
      <span class="p2-row-space"></span>
      ${keyFromAccount ? p2SBadge('ключ аккаунта', 'var(--green)', { iconName: 'person' }) : (keyIsSaved ? p2SBadge('сохранён', 'var(--green)', { iconName: 'check' }) : '')}
      <button class="p2-set-link" data-action="p2-toggle-key">${showKey ? 'Скрыть' : 'Показать'}</button>
    </div>
    <div class="p2-set-field-wrap">
      ${p2SetInput('generalApiKey', config.apiKey || '', 'sk-…', { type: showKey ? 'text' : 'password' })}
      <button class="p2-set-field-ico" data-action="p2-paste-key" title="Вставить ключ из буфера" aria-label="Вставить ключ из буфера">${icon('clipboard', 11)}</button>
    </div>
    ${connStatus}
    <div class="p2-set-row-actions">
      ${p2Pill(ui.connectionTesting ? 'Проверяю…' : 'Сохранить и проверить', ui.connectionTesting ? '' : 'boltFill', 'accent', true, `data-action="save-connection"${ui.connectionTesting ? ' disabled' : ''}`)}
      ${keyIsSaved ? p2Pill('Удалить ключ', 'trash', 'plain', true, 'data-action="delete-general-key"') : ''}
    </div>`);

  const subagentSummary = (() => {
    if (!config.subagentModel) return `Как у чата · ${p2ModelInfo(null, config.selectedModel || '').title}`;
    if (config.subagentProviderID) return `${p2ProviderName(config.subagentProviderID)} · ${config.subagentModel}`;
    return `Melon API · ${config.subagentModel}`;
  })();
  const models = runtime.models || [];
  const subagentOptions = [['', 'Как у чата']];
  for (const m of models) {
    const id = typeof m === 'string' ? m : m.id;
    if (id) subagentOptions.push([`melon:${id}`, `Melon API · ${titleForModel(m, id)}`]);
  }
  for (const p of config.providers || []) for (const id of p.models || []) subagentOptions.push([`provider:${p.id}:${id}`, `${p.name} · ${id}`]);
  const subagentValue = config.subagentModel ? (config.subagentProviderID ? `provider:${config.subagentProviderID}:${config.subagentModel}` : `melon:${config.subagentModel}`) : '';
  const modelSection = p2SetSection('Модель', `
    <div class="p2-set-model-row">
      <span class="p2-set-model-badge">${p2ModelBrand(selection.providerName, selection.modelID, 20)}</span>
      <span class="p2-set-row-text"><span class="p2-set-row-title">${esc(selection.modelTitle)}</span><span class="p2-set-row-sub mono">${esc(selection.providerName)} · ${esc(selection.modelID)}</span></span>
      <span class="p2-row-space"></span>
      ${p2Pill('Сменить', 'grid', 'plain', true, 'data-action="model-picker-open"')}
    </div>
    ${p2SetDivider()}
    ${p2SetRow('Модель субагентов', subagentSummary, `${p2SetSelect('generalSubagentModel', subagentValue, subagentOptions)}${p2Pill('Сохранить', '', 'plain', true, 'data-action="save-subagent-model"')}`)}`);

  const interfaceSection = p2SetSection('Интерфейс', `
    ${p2SetRow('Уведомления', 'Когда агент закончил в фоне', p2Toggle(config.notificationsEnabled !== false, 'data-action="toggle-config" data-key="notificationsEnabled"'))}
    ${p2SetDivider()}
    ${p2SetRow('Язык', '', `<span class="p2-set-lang">${p2SetSelect('generalLanguage', config.language === 'en' ? 'en' : 'ru', [['ru', 'Русский'], ['en', 'English']])}${p2Pill('Применить', '', 'plain', true, 'data-action="save-language"')}</span>`)}
    ${p2SetDivider()}
    ${p2SetRow('Картинки в модель', 'Vision-моделям — изображения, остальным — текст', p2Toggle(config.imagesInModel !== false, 'data-action="toggle-config" data-key="imagesInModel"'))}
    ${p2SetDivider()}
    ${p2SetRow('Масштаб интерфейса', 'Производительность и интерфейс · 90–130%', `<span class="p2-set-lang">${p2SetSelect('generalUiScale', Number(config.uiScale || 100), [90, 100, 110, 120, 130].map((v) => [v, v + '%']))}${p2Pill('Применить', '', 'plain', true, 'data-action="save-ui-scale"')}</span>`)}
    ${p2SetDivider()}
    <div class="p2-set-note">Тёмная тема: приложение всегда использует тёмное оформление. При включённом «Уменьшении прозрачности» стеклянные поверхности становятся непрозрачными.</div>`);

  const agentSection = p2SetSection('Агент', `
    ${p2SetRow('Инструменты', 'Файлы, терминал, браузер и субагенты', p2Toggle(config.toolsEnabled !== false, 'data-action="toggle-config" data-key="toolsEnabled"'))}
    ${p2SetDivider()}
    ${p2SetRow('Автопродолжение', 'Продолжать прерванные сессии при запуске', p2Toggle(config.autoResume !== false, 'data-action="toggle-config" data-key="autoResume"'))}
    ${p2SetDivider()}
    ${p2SetRow('LLM-сжатие контекста', 'Сжимать историю выбранной моделью; выключено — экстрактивная сводка', p2Toggle(!!config.llmCompact, 'data-action="toggle-config" data-key="llmCompact"'))}`);

  const remote = runtime.remote || { running: false, devices: [] };
  const devices = (remote.devices || []).map((d) => `<div class="p2-set-row">
    <span class="p2-set-device-ico">${icon('phone', 10.5)}</span>
    <span class="p2-set-row-text"><span class="p2-set-row-title sm">${esc(d.name)}</span><span class="p2-set-row-sub mono">Токен …${esc(String(d.token || '').slice(-6))}${d.lastSeenAt ? ' · ' + esc(shortRelativeDate(d.lastSeenAt)) : ''}</span></span>
    <span class="p2-row-space"></span>
    ${p2Pill('Отозвать', '', 'plain', true, `data-action="remote-revoke" data-id="${escAttr(d.id)}"`)}
  </div>`).join(p2SetDivider());
  const remoteSection = p2SetSection('Удалённое подключение', `
    <div class="p2-set-row">
      ${p2SetRow('Локальный веб-сервер', '', '')}
    </div>
    <div class="p2-set-text">Локальный веб-сервер Melon Harness в сети: откройте ссылку или QR на телефоне и отправляйте сообщения в открытый чат на этом Mac.</div>
    <div class="p2-set-row-actions">
      ${p2Pill(remote.running ? 'Остановить' : 'Запустить', remote.running ? 'stop' : 'play', remote.running ? 'plain' : 'accent', true, `data-action="${remote.running ? 'remote-stop' : 'remote-start'}"`)}
      ${remote.pairURL ? p2Pill('Копировать ссылку', 'link', 'plain', true, 'data-action="remote-copy-pair"') : ''}
      ${remote.token ? p2Pill('Копировать токен', 'key', 'plain', true, 'data-action="remote-copy-token"') : ''}
      ${p2Pill('Новый токен', 'refresh', 'plain', true, 'data-action="remote-regenerate"')}
    </div>
    ${remote.error ? `<div class="p2-set-red">${esc(remote.error)}</div>` : ''}
    ${remote.address && remote.pairURL ? `<div class="p2-set-remote-box">
      <div class="p2-remote-qr">${renderQR(remote.pairURL)}</div>
      <div class="p2-set-remote-col">
        <div class="p2-set-remote-addr">${esc(remote.address)}</div>
        <div class="p2-set-row-sub mono">Токен: ${esc(remote.token || '')}</div>
        ${remote.lastActivity ? `<div class="p2-set-row-sub">Последняя активность: ${esc(remote.lastActivity)}</div>` : ''}
        <div class="p2-set-row-sub wrap">API: /api/status и /api/message с заголовком X-Melon-Token. Устройства в сети подключаются по QR и получают отдельный токен.</div>
      </div>
    </div>` : ''}
    ${devices ? `${p2SetDivider()}<div class="p2-set-subhead">Подключённые устройства</div>${devices}` : ''}
    ${p2SetDivider()}
    <div class="p2-set-inline"><input class="p2-set-field" id="remotePairName" placeholder="Имя устройства" aria-label="Имя устройства">${p2Pill('Добавить', '', 'plain', true, 'data-action="remote-pair"')}</div>`,
    p2SBadge(remote.running ? 'Включено' : 'Выключено', remote.running ? 'var(--green)' : 'var(--secondary)', { iconName: remote.running ? 'wifi' : 'wifiOff' }));

  const hasUpdate = !!runtime.hasAvailableUpdate || phase.state === 'available';
  let updateButton;
  let updateStatus = '';
  const busy = phase.state === 'checking' || phase.state === 'working';
  if (phase.state === 'checking') updateButton = p2Pill('Проверяю…', 'refresh', 'plain', true, 'data-action="check-updates" disabled');
  else if (phase.state === 'working') updateButton = p2Pill('Устанавливаю…', 'refresh', 'plain', true, 'data-action="install-update" disabled');
  else if (phase.state === 'available' || phase.state === 'available' || hasUpdate) updateButton = p2Pill('Обновить', 'download', 'accent', true, 'data-action="install-update"');
  else if (phase.state === 'failed') updateButton = p2Pill('Повторить', 'refresh', 'plain', true, 'data-action="check-updates"');
  else updateButton = p2Pill('Проверить', 'refresh', 'plain', true, 'data-action="check-updates"');
  if (phase.state === 'checking') updateStatus = `${p2SetDivider()}<div class="p2-set-status">${p2Pulse(24)}<span>Проверяю обновления…</span></div>`;
  else if (phase.state === 'uptodate') updateStatus = `${p2SetDivider()}<div class="p2-set-status">${icon('check', 10)}<span>Установлена последняя версия</span></div>`;
  else if (phase.state === 'available') updateStatus = `${p2SetDivider()}<div class="p2-set-update-available"><div class="p2-set-status">${icon('arrowDownCircle', 10)}<span style="color:var(--text)">Доступно обновление ${esc(phase.version || runtime.availableUpdateVersion || '')}</span></div>${phase.notes ? `<div class="p2-set-text">${esc(phase.notes)}</div>` : ''}<div class="p2-set-note">Приложение закроется, установит обновление и откроется заново.</div></div>`;
  else if (phase.state === 'working') updateStatus = `${p2SetDivider()}<div class="p2-set-status">${p2Pulse(24)}<span>${esc(phase.text || 'Устанавливаю…')}</span></div>`;
  else if (phase.state === 'failed') updateStatus = `${p2SetDivider()}<div class="p2-set-status">${icon('alert', 10)}<span style="color:var(--red)">Не удалось проверить обновления</span></div><div class="p2-set-text">${esc(phase.message || '')}</div>`;
  const updateSection = p2SetSection('Обновления', `${p2SetRow(`Melon Harness ${runtime.appVersion || '0.3.0'}`, 'Обновления загружаются из GitHub Releases', updateButton)}${updateStatus}`);

  const advancedExpanded = !!ui.generalAdvanced;
  const advancedContent = `
    <div class="p2-set-label-row">${p2SetLabel('Base URL')}<span class="p2-row-space"></span><button class="p2-set-link" data-action="p2-reset-baseurl">Сбросить</button></div>
    ${p2SetInput('generalBaseURL', config.baseURL || 'https://api.melon.su/v1', 'https://api.melon.su/v1')}
    ${p2SetLabel('ID модели вручную')}
    <div class="p2-set-inline">${p2SetInput('manualModel', config.selectedModel || '', 'например, deepseek-v4.1-flash-1214')}${p2Pill('Использовать', '', 'plain', true, 'data-action="use-manual-model"')}</div>
    ${p2SetLabel('Контекстное окно (токенов)')}
    <div class="p2-set-inline">${p2SetInput('generalContextWindow', config.contextWindow || 128000, '128000')}${p2Pill('Сохранить', '', 'plain', true, 'data-action="save-context-window"')}</div>
    ${p2SetLabel('Лимит шагов агента (1–64)')}
    <div class="p2-set-inline">${p2SetInput('generalMaxSteps', config.maxToolSteps || 32, '32')}${p2Pill('Сохранить', '', 'plain', true, 'data-action="save-max-steps"')}</div>
    ${p2SetLabel('Прокси браузера')}
    <div class="p2-set-inline">${p2SetInput('generalBrowserProxy', config.browserProxy || '', 'host:port или socks5://host:port')}${p2Pill('Сохранить', '', 'plain', true, 'data-action="save-browser-proxy"')}</div>
    ${p2SetRow('Кэш промпта', 'Детерминированная сериализация system + tools для кэширования провайдером', p2Toggle(config.promptCache !== false, 'data-action="toggle-config" data-key="promptCache"'))}
    ${p2SetRow('Сворачивать в трей', 'Закрытие окна скрывает приложение, агент продолжает работу', p2Toggle(!!config.minimizeToTray, 'data-action="toggle-config" data-key="minimizeToTray"'))}`;
  const advancedSection = `<div class="p2-set-disclosure${advancedExpanded ? ' expanded' : ''}">
    <button class="p2-set-disclosure-head" data-action="p2-general-advanced">
      <span class="p2-set-row-text"><span class="p2-set-row-title">Дополнительно</span><span class="p2-set-row-sub">Base URL, ID модели и прокси</span></span>
      <span class="p2-row-space"></span>
      <span class="p2-set-disclosure-chev">${icon('chevronRight', 9)}</span>
    </button>
    <div class="p2-set-disclosure-body" ${advancedExpanded ? '' : 'hidden'}>${advancedContent}</div>
  </div>`;

  const dataSection = p2SetSection('Данные и сеть', `
    <div class="p2-set-text selectable">Данные приложения: ${esc(runtime.dataPath || (ui.appInfo && ui.appInfo.home) || '~/.config/melon-harness')}<br>
    Вложения: ${esc(runtime.attachmentsPath || '…/media/attachments')}<br>
    Резервные копии настроек: ${esc((runtime.backupPaths || ['harness.json.bak']).join(', '))}<br>
    Запросы к модели: ${esc(config.baseURL || 'https://api.melon.su/v1')} — ваш ключ уходит только туда.<br>
    melon.su: вход в аккаунт и каталог плагинов. GitHub Releases: обновления. Телеметрии в приложении нет.<br>
    Резервная копия содержит harness.json, account.json и mcp.json — в них могут быть API-ключи и токены; не отправляйте архив посторонним.<br>
    Удалённое подключение работает по локальной сети без TLS — включайте только в доверенной сети.</div>
    <div class="p2-set-row-actions">
      ${p2Pill('Экспорт диагностики…', 'docText', 'glass', true, 'data-action="export-diagnostics"')}
      ${p2Pill('Резервная копия…', 'save', 'glass', true, 'data-action="backup-settings"')}
      ${p2Pill('Восстановить…', 'restore', 'glass', true, 'data-action="restore-backup"')}
      ${p2Pill('Открыть журнал', 'docText', 'glass', true, 'data-action="open-log"')}
    </div>`);

  const systemSection = p2SetSection('Система', `<div class="p2-set-text selectable">Платформа: ${esc(runtime.platform || (typeof processPlatform === 'function' ? processPlatform() : ''))} · ${esc(runtime.arch || '')}<br>Рабочая область: ${esc(runtime.defaultWorkspacePath || '~/Melon Harness')}<br>Ядро: ${esc((runtime.core && runtime.core.installedVersion) || '2.1.0')}</div>`);

  return `${connectionSection}${modelSection}${interfaceSection}${agentSection}${remoteSection}${updateSection}${advancedSection}${dataSection}${systemSection}`;
}

function p2ProvidersTabV2() {
  const data = state.data || {};
  const config = data.config || {};
  const providers = config.providers || [];
  const editor = ui.providerEditor;
  const runtime = state.runtime || {};
  const melonRow = `<div class="p2-set-melon-row">
    <span class="p2-set-model-badge">${p2ModelBrand('Melon', 'melon', 20)}</span>
    <span class="p2-set-row-text"><span class="p2-set-row-title">Melon API · всегда доступен</span><span class="p2-set-row-sub">Бесплатные модели и ключ аккаунта</span></span>
    <span class="p2-row-space"></span>
    ${p2Pill('Настроить', 'key', 'plain', true, 'data-action="open-api-settings"')}
  </div>`;
  const rows = providers.map((p) => {
    const n = (p.models || []).length;
    return `<div class="p2-set-provider-row">
      <span class="p2-set-model-badge">${p2ModelBrand(p.name, p.name, 18)}</span>
      <span class="p2-set-row-text"><span class="p2-set-row-title">${esc(p.name)} ${p.enabled === false ? p2SBadge('выкл', 'var(--tertiary)') : ''}</span><span class="p2-set-row-sub mono">${esc(p.baseURL)} · моделей: ${n}</span></span>
      <span class="p2-row-space"></span>
      ${p2Pill('Изменить', 'pencil', 'plain', true, `data-action="provider-edit" data-id="${escAttr(p.id)}"`)}
      ${p2Pill('Удалить', 'trash', 'plain', true, `data-action="provider-delete" data-id="${escAttr(p.id)}"`)}
    </div>`;
  }).join(p2SetDivider());
  const existing = editor && editor.id ? providers.find((p) => p.id === editor.id) : null;
  const modelOptions = (existing && existing.modelOptions) || {};
  const modelLines = String((editor && editor.modelsText) || '').split(/[\n,]+/).map((s) => s.trim()).filter(Boolean);
  const optRows = modelLines.map((modelID) => {
    const opt = modelOptions[modelID] || {};
    return `<div class="p2-set-row p2-set-model-opt">
      <div class="p2-set-row-text"><div class="p2-set-row-title mono">${esc(modelID)}</div><div class="p2-set-row-sub">Лимиты и reasoning effort</div></div>
      <span class="p2-row-space"></span>
      <span class="p2-set-opt-fields">
        <input class="p2-set-field mono xs" data-model-opt="contextWindow" data-model="${escAttr(modelID)}" value="${escAttr(opt.contextWindow || '')}" placeholder="вход" aria-label="Контекстное окно">
        <input class="p2-set-field mono xs" data-model-opt="maxOutputTokens" data-model="${escAttr(modelID)}" value="${escAttr(opt.maxOutputTokens || '')}" placeholder="выход" aria-label="Максимум вывода">
        <select class="p2-set-field xs" data-model-opt="reasoningEffort" data-model="${escAttr(modelID)}" aria-label="Reasoning effort">
          ${[['', 'Авто'], ['low', 'Low'], ['medium', 'Medium'], ['high', 'High']].map(([v, l]) => `<option value="${v}" ${String(opt.reasoningEffort || '') === v ? 'selected' : ''}>${l}</option>`).join('')}
        </select>
      </span>
    </div>`;
  }).join('');
  const editorHTML = editor ? `<div class="p2-set-editor">
    <div class="p2-set-editor-head"><span class="p2-set-icon-badge">${icon('providers', 11.5)}</span><span class="p2-set-row-title">${editor.id ? 'Изменить провайдера' : 'Новый провайдер'}</span><span class="p2-row-space"></span>${p2RoundBtn('x', 26, 9.5, 'data-action="provider-cancel"', 'Закрыть', 'plain')}</div>
    ${p2SetLabel('Название')}${p2SetInput('providerName', editor.name || '', 'Например, DeepSeek', { mono: false })}
    ${p2SetLabel('Base URL')}${p2SetInput('providerBaseURL', editor.baseURL || '', 'https://api.deepseek.com/v1')}
    ${p2SetLabel('API-ключ')}${p2SetInput('providerApiKey', editor.apiKey || '', 'sk-…', { type: 'password' })}
    <div class="p2-set-label-row">${p2SetLabel('Модели (по одной в строке)')}<span class="p2-row-space"></span>${p2Pill('Загрузить модели', 'refresh', 'plain', true, 'data-action="provider-fetch-models"')}</div>
    ${p2SetTextarea('providerModels', editor.modelsText || '', '', 4)}
    ${ui.providerFetch && ui.providerFetch.message ? `<div class="${ui.providerFetch.ok ? 'p2-set-green' : 'p2-set-red'}">${esc(ui.providerFetch.message)}</div>` : ''}
    ${optRows ? `<div class="p2-set-subhead">Лимиты моделей</div>${optRows}` : ''}
    ${p2SetRow('Включён', '', p2Toggle(editor.enabled !== false, 'data-action="provider-editor-toggle"'))}
    <div class="p2-set-row-actions">${p2Pill('Сохранить', 'check', 'accent', true, 'data-action="provider-save"')}${p2Pill('Отмена', '', 'plain', true, 'data-action="provider-cancel"')}</div>
  </div>` : '';
  return `${p2SetSection('Melon API', melonRow)}
    ${p2SetSection('Свои провайдеры', `${rows || '<div class="p2-set-text">Пока нет своих провайдеров. Добавьте OpenAI-совместимый шлюз — он появится в выборе моделей.</div>'}${editor ? p2SetDivider() + editorHTML : ''}`, p2Pill('Добавить провайдера', 'plus', 'accent', true, 'data-action="provider-add"'))}`;
}

function p2PluginsTabV2() {
  const runtime = state.runtime || {};
  const plugins = runtime.plugins || [];
  const skills = runtime.skills || [];
  const bundles = (runtime.bundles || []).filter((b) => !b.builtin);
  const pluginRows = plugins.map((p, index) => {
    const required = !!p.required;
    return `${index ? p2SetDivider() : ''}<div class="p2-set-plugin-row">
      <span class="p2-set-plugin-ico">${icon(pluginIcon(p.icon), 12)}</span>
      <span class="p2-set-row-text"><span class="p2-set-row-title">${esc(p.title)}${required ? ' ' + p2SBadge('базовый', 'var(--tertiary)', { mono: true }) : ''}</span><span class="p2-set-row-sub">${esc(p.caption || '')}</span><span class="p2-set-row-sub faint mono">${esc((p.tools || []).slice(0, 10).join(', '))}${(p.tools || []).length > 10 ? ' …' : ''}</span></span>
      <span class="p2-row-space"></span>
      ${p2Toggle(p.enabled !== false, `data-action="plugin-toggle" data-id="${escAttr(p.id)}"`, required)}
    </div>`;
  }).join('');
  const skillRows = skills.length ? skills.map((s, index) => `${index ? p2SetDivider() : ''}<div class="p2-set-row">
      <span class="p2-set-plugin-ico plain">${icon('book', 11)}</span>
      <span class="p2-set-row-text"><span class="p2-set-row-title mono">${esc(s.name)}</span>${s.description ? `<span class="p2-set-row-sub">${esc(s.description)}</span>` : ''}</span>
    </div>`).join('') : `<div class="p2-set-empty"><div class="p2-set-empty-title">Навыков пока нет</div><div class="p2-set-text">Установите папку с SKILL.md или ZIP-архив.</div></div>`;
  const bundleRows = bundles.length ? bundles.map((b, index) => `${index ? p2SetDivider() : ''}<div class="p2-set-row">
      <span class="p2-set-plugin-ico">${icon('shippingbox', 12)}</span>
      <span class="p2-set-row-text"><span class="p2-set-row-title">${esc(b.title || b.id)} · v${esc(b.version || '?')}${b.enabled === false ? ' ' + p2SBadge('выкл', 'var(--tertiary)') : ''}</span><span class="p2-set-row-sub mono">${esc(b.id)} · MCP-серверов: ${(b.mcpServers || []).length}</span>${!b.valid ? `<span class="p2-set-red">${esc(b.error || 'повреждён')}</span>` : (b.description ? `<span class="p2-set-row-sub">${esc(b.description)}</span>` : '')}</span>
      <span class="p2-row-space"></span>
      ${p2Toggle(b.enabled !== false, `data-action="bundle-toggle" data-id="${escAttr(b.id)}" data-enabled="${b.enabled !== false ? '1' : '0'}"`, !b.valid)}
      ${p2Pill('Удалить', '', 'plain', true, `data-action="bundle-remove" data-id="${escAttr(b.id)}"`)}
    </div>`).join('') : '<div class="p2-set-text">Установленных бандлов пока нет</div>';
  return `${p2SetSection('Возможности', pluginRows || '<div class="p2-set-text">Плагины не загружены.</div>')}
    ${p2SetSection('Навыки', `${skillRows}${p2SetDivider()}<div class="p2-set-row-actions">${p2Pill('Установить навык…', 'import', 'plain', true, 'data-action="skill-install-folder"')}${p2Pill('Из ZIP', 'import', 'plain', true, 'data-action="skill-install-zip"')}</div>`)}
    ${p2SetSection('Бандлы MCP', `<div class="p2-set-text">Бандл — папка или архив с bundle.json и MCP-серверами. Можно установить локальную папку, ZIP, HTTPS-архив или Git-репозиторий.</div>
      <div class="p2-set-row-actions">${p2Pill('Папка или ZIP…', 'folder', 'plain', true, 'data-action="bundle-install-folder"')}${p2Pill('Из ZIP', 'import', 'plain', true, 'data-action="bundle-install-zip"')}${p2Pill('Обновить список', 'refresh', 'plain', true, 'data-action="p2-bundles-refresh"')}</div>
      <div class="p2-set-inline"><input class="p2-set-field mono" id="bundleURL" value="${escAttr(ui.bundleURL || '')}" placeholder="https://github.com/owner/repo.git" aria-label="URL бандла">${p2Pill('Из Git', 'download', 'plain', true, 'data-action="bundle-install-url"')}</div>
      ${p2SetDivider()}${bundleRows}`, p2SBadge(String(bundles.length), 'var(--secondary)', { mono: true }))}`;
}

function p2McpTabV2() {
  const runtime = state.runtime || {};
  const servers = runtime.mcpServers || [];
  const presets = runtime.mcpPresets || ui.mcpPresets || [];
  const presetRows = presets.map((preset) => {
    const exists = servers.some((s) => s.id === preset.id);
    const cmd = preset.url || ([preset.command].concat(preset.arguments || []).join(' '));
    return `<div class="p2-set-preset-row">
      <span class="p2-set-plugin-ico">${icon(preset.url ? 'globe' : 'terminal', 11)}</span>
      <span class="p2-set-row-text"><span class="p2-set-row-title">${esc(preset.title)}</span><span class="p2-set-row-sub">${esc(preset.subtitle || '')}</span><span class="p2-set-row-sub faint mono">${esc(cmd)}</span></span>
      <span class="p2-row-space"></span>
      ${exists ? p2SBadge('Добавлен', 'var(--green)', { iconName: 'check' }) : p2Pill('Добавить', 'plus', 'plain', true, `data-action="mcp-add-preset" data-id="${escAttr(preset.id)}"`)}
    </div>`;
  }).join(p2SetDivider());
  const serverRows = servers.map((s, index) => `${index ? p2SetDivider() : ''}<div class="p2-set-row">
      <span class="p2-set-plugin-ico">${icon(s.url ? 'globe' : 'terminal', 11)}</span>
      <span class="p2-set-row-text"><span class="p2-set-row-title">${esc(s.name || s.id)}${s.readOnly ? ' ' + p2SBadge('бандл', 'var(--tertiary)', { mono: true }) : ''}${s.enabled === false ? ' ' + p2SBadge('выкл', 'var(--tertiary)') : ''}</span><span class="p2-set-row-sub mono">${esc(s.url || ([s.command].concat(s.arguments || []).join(' ')))}</span></span>
      <span class="p2-row-space"></span>
      ${s.readOnly ? '' : `${p2Pill('Изменить', 'pencil', 'plain', true, `data-action="mcp-edit" data-id="${escAttr(s.id)}"`)}${p2Pill('Удалить', 'trash', 'plain', true, `data-action="mcp-delete" data-id="${escAttr(s.id)}"`)}`}
    </div>`).join(p2SetDivider());
  const editor = ui.mcpEditor;
  const existing = editor && editor.originalId ? servers.find((s) => s.id === editor.originalId) : null;
  const oauth = (existing && existing.oauth) || {};
  const editorHTML = editor ? `<div class="p2-set-editor">
    <div class="p2-set-editor-head"><span class="p2-set-icon-badge">${icon('network', 11.5)}</span><span class="p2-set-row-title">${editor.originalId ? 'Изменить MCP-сервер' : 'Новый MCP-сервер'}</span><span class="p2-row-space"></span>${p2RoundBtn('x', 26, 9.5, 'data-action="mcp-cancel"', 'Закрыть', 'plain')}</div>
    ${p2SetLabel('ID')}${p2SetInput('mcpId', editor.id || '', 'filesystem', { attrs: editor.originalId ? 'disabled' : '' })}
    ${p2SetLabel('Название')}${p2SetInput('mcpName', editor.name || '', 'Filesystem MCP', { mono: false })}
    ${p2SetLabel('URL (HTTP)')}${p2SetInput('mcpUrl', editor.url || '', 'https://example.com/mcp')}
    ${p2SetLabel('Команда (stdio)')}${p2SetInput('mcpCommand', editor.command || '', 'npx')}
    ${p2SetLabel('Аргументы (по одному в строке)')}${p2SetTextarea('mcpArgs', editor.argumentsText || '', '', 3)}
    ${p2SetLabel('Переменные окружения (KEY=VALUE)')}${p2SetTextarea('mcpEnv', editor.environmentText || '', '', 3)}
    ${p2SetLabel('Рабочая папка')}${p2SetInput('mcpCwd', editor.cwd || '', '~/projects/server')}
    ${p2SetLabel('Токен Bearer')}${p2SetInput('mcpToken', editor.token || '', '', { type: 'password' })}
    <div class="p2-set-subhead">OAuth client_credentials (необязательно)</div>
    ${p2SetInput('mcpOauthTokenURL', oauth.token_url || '', 'https://auth.example.com/oauth/token')}
    <div class="p2-set-grid2">${p2SetInput('mcpOauthClientID', oauth.client_id || '', 'client_id')}${p2SetInput('mcpOauthClientSecret', oauth.client_secret || '', 'client_secret', { type: 'password' })}</div>
    ${p2SetInput('mcpOauthScope', oauth.scope || '', 'scope')}
    ${p2SetRow('Включён', '', p2Toggle(editor.enabled !== false, 'data-action="mcp-editor-toggle"'))}
    <div class="p2-set-row-actions">${p2Pill('Сохранить', 'check', 'accent', true, 'data-action="mcp-save"')}${p2Pill('Отмена', '', 'plain', true, 'data-action="mcp-cancel"')}</div>
  </div>` : '';
  return `${p2SetSection('Коннекторы', presetRows || '<div class="p2-set-text">Каталог коннекторов пуст.</div>', p2SBadge(`${presets.length} готовых`, 'var(--secondary)', { mono: true }))}
    ${p2SetSection('Импорт конфигураций', `<div class="p2-set-text">Перенесите MCP-серверы из ~/.codex/config.toml и ~/.claude.json. Серверы с теми же ID пропускаются.</div><div class="p2-set-row-actions">${p2Pill('Из Codex', 'import', 'plain', true, 'data-action="mcp-import-codex"')}${p2Pill('Из Claude', 'import', 'plain', true, 'data-action="mcp-import-claude"')}</div>${ui.mcpMessage ? `<div class="${ui.mcpError ? 'p2-set-red' : 'p2-set-green'}">${esc(ui.mcpMessage)}</div>` : ''}`, p2SBadge('Codex · Claude', 'var(--secondary)', { mono: true }))}
    ${p2SetSection('Серверы', `${serverRows || '<div class="p2-set-text">MCP-серверы не настроены. Добавьте коннектор или свой сервер.</div>'}${editor ? p2SetDivider() + editorHTML : ''}`, p2Pill('Добавить', 'plus', 'accent', true, 'data-action="mcp-add"'))}`;
}

function p2RenderSettingsTabParity(tab) {
  if (tab === 'account') return p2AccountTabV2();
  if (tab === 'general') return p2GeneralTabV2();
  if (tab === 'providers') return p2ProvidersTabV2();
  if (tab === 'plugins') return p2PluginsTabV2();
  if (tab === 'mcp') return p2McpTabV2();
  return '';
}

function p2HotkeysSheetHTML() {
  if (!ui.hotkeysOpen) return '';
  const rows = [
    ['Ctrl+K', 'Командная палитра'],
    ['Ctrl+N', 'Новый чат'],
    ['Ctrl+,', 'Настройки'],
    ['Ctrl+Shift+O', 'Открыть проект…'],
    ['Ctrl+0', 'Показать или скрыть историю'],
    ['Ctrl+Alt+0', 'Показать или скрыть правую панель'],
    ['Ctrl+1…5', 'Панели: чат, файлы, браузер, изменения, терминал'],
    ['Ctrl+Enter', 'Отправить сообщение'],
    ['Ctrl+.', 'Остановить агента'],
    ['Esc', 'Закрыть окно, палитру или поиск']
  ];
  return `<div class="overlay-backdrop p2-hotkeys-backdrop" data-overlay="hotkeys">
    <div class="p2-hotkeys-sheet" role="dialog" aria-modal="true" aria-label="Горячие клавиши">
      <div class="p2-hotkeys-head">${icon('keyboard', 14)}<span>Горячие клавиши</span><span class="p2-row-space"></span></div>
      <div class="p2-hotkeys-list">${rows.map(([keys, title]) => `<div class="p2-hotkeys-row"><span class="p2-hotkeys-kbd">${esc(keys)}</span><span class="p2-hotkeys-title">${esc(title)}</span></div>`).join('')}</div>
      <div class="p2-hotkeys-foot"><span class="p2-row-space"></span>${p2Pill('Закрыть', '', 'accent', true, 'data-action="p2-hotkeys-close"')}</div>
    </div>
  </div>`;
}

/* ---------------------------- Wiring: state, signatures, actions ---------------------------- */

if (!Array.isArray(ui.rightTabs)) ui.rightTabs = [];
if (ui.rightBarVisible === undefined) ui.rightBarVisible = false;
if (ui.mainPane === undefined) ui.mainPane = 'chat';
if (!ui.jobExpanded) ui.jobExpanded = {};
if (!ui.jobOutputs) ui.jobOutputs = {};
if (!ui.p2ThoughtExpanded) ui.p2ThoughtExpanded = {};
if (!ui.p2Anchors || typeof ui.p2Anchors !== 'object') ui.p2Anchors = {};
if (!ui.collapsedProjects) ui.collapsedProjects = {};

const p2PrevRenderAll = window.renderAll || renderAllParity;
const p2PrevRenderOverlays = window.renderOverlays || renderOverlaysParity;
const p2PrevHandleAction = window.handleAction || handleAction;
const p2PrevParityAction = window.parityAction || parityAction;
const p2PrevExecuteCommand = window.executeCommand || executeCommand;

function p2SyncLayout() {
  const app = document.getElementById('app');
  if (app) {
    app.classList.toggle('main-changes', (ui.mainPane || 'chat') === 'changes');
    app.classList.toggle('right-open', !!(ui.rightBarVisible && (ui.rightPanel || p2TabList().length)));
  }
  const main = document.getElementById('main');
  if (main) main.classList.toggle('main-changes', (ui.mainPane || 'chat') === 'changes');
  const rightPanel = document.getElementById('rightPanel');
  if (rightPanel) rightPanel.hidden = !(ui.rightBarVisible && (ui.rightPanel || p2TabList().length));
}

window.renderAll = function renderAllV2() {
  p2PrevRenderAll();
  p2SyncLayout();
  p2RenderPopovers();
};
window.renderOverlays = function renderOverlaysV2() {
  p2PrevRenderOverlays();
  p2RenderPopovers();
};

window.railSignature = function railSignatureV2() {
  const runtime = state.runtime || {};
  const threads = (state.data && state.data.threads) || [];
  const unread = threads.reduce((sum, thread) => sum + threadUnreadCount(thread), 0);
  return hashParts([runtime.hasAvailableUpdate ? 1 : 0, runtime.availableUpdateVersion || '', ui.rightPanel || '', ui.mainPane || 'chat', unread, threads.length]);
};

window.sidebarSignature = function sidebarSignatureV2() {
  const data = state.data;
  if (!data) return '';
  const query = String(ui.search || '').trim().toLowerCase();
  const runtime = state.runtime || {};
  const parts = [
    data.selectedProjectID || '', data.selectedThreadID || '', query, ui.searchProject || '',
    ui.searchDate || 'all', ui.sidebarVisible ? 1 : 0,
    JSON.stringify(ui.collapsedProjects || {}), JSON.stringify(data.account || {}),
    (runtime.runningThreadIDs || []).join(','), (runtime.pausedThreadIDs || []).join(',')
  ];
  for (const project of data.projects || []) parts.push(`p:${project.id}:${project.name}:${project.path}:${project.lastOpenedAt || ''}`);
  for (const thread of data.threads || []) {
    parts.push(`t:${thread.id}:${thread.title}:${thread.projectID || ''}:${thread.archived ? 1 : 0}:${thread.markedUnread ? 1 : 0}:${thread.updatedAt}:${thread.lastReadAt || ''}:${(thread.messages || []).length}`);
  }
  return hashParts(parts);
};

window.topbarSignature = function topbarSignatureV2() {
  const data = state.data;
  if (!data) return '';
  const thread = currentThread();
  const runtime = state.runtime || {};
  return hashParts([
    data.selectedThreadID || '', thread ? thread.title : '', thread ? (thread.projectID || '') : '',
    data.selectedProjectID || '', runtime.workspacePath || '', (runtime.jobs || []).length,
    (data.subagentRuns || []).length, ui.rightPanel || '', ui.rightTabID || '', p2TabList().map((t) => t.id + ':' + t.kind + ':' + t.title).join(','),
    data.config.accessMode || '', (runtime.runningThreadIDs || []).join(','), (runtime.pausedThreadIDs || []).join(','),
    ui.subagentsOpen ? 1 : 0, ui.jobsOpen ? 1 : 0, ui.projectSwitcherOpen ? 1 : 0, ui.sidebarVisible === false ? 1 : 0
  ]);
};

window.chatSignature = function chatSignatureV2() {
  const data = state.data;
  if (!data) return '';
  const thread = currentThread();
  const runtime = state.runtime || {};
  const parts = [
    data.selectedThreadID || '', ui.messageLimit || 60, ui.mainPane || 'chat',
    (runtime.runningThreadIDs || []).join(','), (runtime.pausedThreadIDs || []).join(','),
    ui.chatFind && ui.chatFind.open ? 1 : 0, ui.chatFind && ui.chatFind.query || '',
    ui.rightPanel === 'thoughtProcess' ? 1 : 0,
    ui.changes ? JSON.stringify([ui.changes.workspace || '', (ui.changes.files || []).length, String(ui.changes.diff || '').length, ui.changes.error || '']) : '',
    ui.changesLoading ? 1 : 0,
    ui.p2TodoExpanded ? 1 : 0, ui.queueExpanded ? 1 : 0
  ];
  if (thread) {
    parts.push(thread.title, thread.chatMode ? 1 : 0, (thread.messages || []).length, JSON.stringify(thread.todos || []), JSON.stringify(thread.presentedFiles || []), JSON.stringify(thread.queue || []), thread.goal || '', thread.goalDone ? 1 : 0, thread.diffAdded || 0, thread.diffRemoved || 0);
    for (const message of thread.messages || []) {
      parts.push([
        message.id || '', message.role || '', String(message.text || '').length, String(message.reasoning || '').length,
        message.isError ? 1 : 0, message.errorNotice || '', message.finishedAt || '', (message.attachments || []).length,
        (message.toolCalls || []).map((call) => `${call.id}:${call.name}:${String(call.result || '').length}:${call.isError ? 1 : 0}:${call.outputPath || ''}`).join(',')
      ].join(':'));
    }
  }
  return hashParts(parts);
};

window.composerSignature = function composerSignatureV2() {
  const data = state.data;
  if (!data) return '';
  const thread = currentThread();
  const runtime = state.runtime || {};
  const info = runtime.contextInfo || {};
  return hashParts([
    data.selectedThreadID || '', ui.composerDraft, ui.voiceListening ? 1 : 0,
    (ui.attachments || []).map((a) => `${a.id}:${a.name}:${a.size}:${a.url || ''}`).join(','),
    (runtime.runningThreadIDs || []).join(','), (runtime.pausedThreadIDs || []).join(','),
    ui.agentProgress ? JSON.stringify(ui.agentProgress) : '',
    info.percent || 0, data.config.accessMode || '', data.config.planMode ? 1 : 0,
    data.config.selectedModel || '', data.config.selectedProviderID || '', data.config.apiKey ? 1 : 0,
    thread ? (thread.chatMode ? 1 : 0) : 0,
    JSON.stringify(apiStatus()), (runtime.update || {}).state || '',
    ui.plusOpen ? 1 : 0, ui.accessOpen ? 1 : 0, ui.modelPickerOpen ? 1 : 0, ui.limitsOpen ? 1 : 0,
    ui.question ? JSON.stringify([ui.question.id, ui.questionSelections || {}, ui.questionCustom || {}]) : ''
  ]);
};

window.threadContextMenuItems = function threadContextMenuItemsV2(thread) {
  return [
    { label: 'Переименовать…', icon: 'pencil', run: () => showPromptModal({ title: 'Переименовать чат', value: thread.title, confirmLabel: 'Переименовать', onSubmit: async (value) => { if (value && value.trim()) await call('thread:rename', { id: thread.id, title: value.trim() }); } }) },
    { label: 'Создать копию', icon: 'copy', run: async () => { try { await call('thread:fork', thread.id); showToast('Чат скопирован', 'success'); } catch (error) { showToast(error.message, 'error'); } } },
    { label: thread.muted ? 'Включить уведомления' : 'Выключить уведомления', icon: thread.muted ? 'bell' : 'bellOff', run: async () => { try { await call('thread:update', { id: thread.id, patch: { muted: !thread.muted } }); } catch (error) { showToast(error.message, 'error'); } } },
    { label: thread.markedUnread ? 'Отметить прочитанным' : 'Отметить непрочитанным', icon: thread.markedUnread ? 'mailOpen' : 'mailBadge', run: async () => { try { await call('thread:toggle-unread', thread.id); } catch (error) { showToast(error.message, 'error'); } } },
    { label: thread.chatMode ? 'Обычный режим агента' : 'Режим чата', icon: 'message', run: async () => { try { await call('thread:toggle-chat-mode', thread.id); } catch (error) { showToast(error.message, 'error'); } } },
    { label: 'Боковой чат', icon: 'panelSession', run: async () => { try { const side = await call('thread:side', thread.id); if (side && side.id) { p2OpenSideChat(side.id, side.title); } } catch (error) { showToast(error.message, 'error'); } } },
    { divider: true },
    { label: thread.archived ? 'Вернуть из архива' : 'В архив', icon: thread.archived ? 'history' : 'archivebox', run: async () => { try { await call('thread:archive', { id: thread.id, archived: !thread.archived }); } catch (error) { showToast(error.message, 'error'); } } },
    { divider: true },
    { label: 'Удалить чат…', icon: 'trash', danger: true, run: () => showConfirmModal({ title: 'Удалить чат?', message: `Чат «${thread.title}» и его сообщения будут удалены с этого Mac. Это действие нельзя отменить.`, confirmLabel: 'Удалить', danger: true, onConfirm: async () => { await call('thread:delete', thread.id); showToast('Чат удалён', 'info'); } }) }
  ];
};

document.addEventListener('contextmenu', (event) => {
  const row = event.target.closest && event.target.closest('[data-project-menu]');
  if (!row) return;
  event.preventDefault();
  const id = row.dataset.projectMenu;
  const project = ((state.data && state.data.projects) || []).find((p) => p.id === id);
  const items = [
    { label: 'Открыть другую папку…', icon: 'folderPlus', run: async () => { try { const p = await call('project:add-dialog'); if (p) { showToast(`Проект «${p.name}» открыт`, 'success'); renderAll(); } } catch (error) { showToast(error.message, 'error'); } } },
    { divider: true },
    { label: 'Убрать из списка', icon: 'trash', danger: true, run: () => showConfirmModal({ title: 'Убрать проект из списка?', message: 'Файлы на диске останутся на месте. Чаты проекта перейдут в рабочую область.', confirmLabel: 'Убрать', danger: true, onConfirm: async () => { await call('project:remove', id); showToast('Проект убран из списка', 'info'); } }) }
  ];
  ui.contextMenu = { x: event.clientX, y: event.clientY, items };
  ui.plusOpen = false; ui.accessOpen = false;
  renderOverlays();
});

function p2ClosePopovers() {
  let changed = false;
  for (const key of ['projectSwitcherOpen', 'subagentsOpen', 'jobsOpen', 'tabMenuOpen']) {
    if (ui[key]) { ui[key] = false; changed = true; }
  }
  return changed;
}

function p2OpenSideChat(id, title) {
  p2EnsureTab('sideChat', id, title || 'Боковой чат');
  ui.rightBarVisible = true;
  renderAll();
}

async function p2OpenJobTab(id) {
  const job = ((state.runtime && state.runtime.jobs) || []).find((j) => j.id === id);
  const title = job ? `${id} · ${String(job.title || job.command || '').replace(/\s+/g, ' ').slice(0, 22)}` : id;
  p2EnsureTab('job', id, title.slice(0, 34));
  ui.rightBarVisible = true;
  if (!ui.jobOutputs) ui.jobOutputs = {};
  renderAll();
  p2FetchJobSnapshot(id);
}

async function p2OpenPane(panel) {
  if (!panel || panel === 'chat') { ui.mainPane = 'chat'; renderAll(); return; }
  if (panel === 'changes') { ui.mainPane = 'changes'; ui.changesLoading = !ui.changes; renderAll(); await loadChanges(); renderAll(); return; }
  const kind = (panel === 'files' || panel === 'workspace') ? 'files' : (panel === 'browser' ? 'browser' : (panel === 'terminal' ? 'terminal' : panel));
  ui.mainPane = p2MainPaneForKind(kind) === 'chat' ? (ui.mainPane === 'changes' ? 'chat' : ui.mainPane) : p2MainPaneForKind(kind);
  p2EnsureTab(kind);
  ui.rightBarVisible = true;
  if (kind === 'browser' && !ui.browserURL) ui.browserURL = 'https://melon.su';
  renderAll();
  try {
    if (kind === 'files') await loadDirectory(ui.files.path || '');
    else if (kind === 'changes' || kind === 'codeReview') await loadChanges();
    else if (kind === 'terminal') await ensureTerminal();
  } catch {}
  p2RenderRightPanelParity(true);
  renderAll();
}

window.openRightPanel = async function openRightPanelV2(kind) { await p2OpenPane(kind); };
window.renderRightPanel = p2RenderRightPanelParity;

function p2CloseActiveTab() {
  const tab = p2ActiveTab();
  if (tab) p2CloseTabByID(tab.id);
  else { ui.rightPanel = null; ui.rightTabID = null; }
  if (!p2TabList().length) { ui.rightPanel = null; ui.rightTabID = null; ui.rightBarVisible = false; }
  ui.filesMenuOpen = false; ui.runPopoverOpen = false;
  renderAll();
}

async function p2TabsMenuOpen(kind) {
  ui.tabMenuOpen = false;
  if (kind === 'files') { p2EnsureTab('files'); ui.rightBarVisible = true; ui.mainPane = 'workspace'; renderAll(); await loadDirectory(ui.files.path || ''); renderAll(); return; }
  if (kind === 'browser') { p2EnsureTab('browser'); ui.rightBarVisible = true; ui.mainPane = 'browser'; if (!ui.browserURL) ui.browserURL = 'https://melon.su'; renderAll(); return; }
  if (kind === 'terminal') { p2EnsureTab('terminal'); ui.rightBarVisible = true; ui.mainPane = 'terminal'; renderAll(); await ensureTerminal(); renderAll(); return; }
  if (kind === 'changes' || kind === 'codeReview') { p2EnsureTab(kind); ui.rightBarVisible = true; renderAll(); await loadChanges(); renderAll(); return; }
  p2EnsureTab(kind);
  ui.rightBarVisible = true;
  renderAll();
}

window.handleAction = async function handleActionV2(action, target, event) {
  const dataset = (target && target.dataset) || {};
  switch (action) {
    case 'new-chat':
      await saveDraftNow();
      await call('thread:new', null);
      renderAll();
      focusComposer();
      return;
    case 'thread-select':
      await saveDraftNow();
      await call('thread:select', dataset.id);
      renderAll();
      return;
    case 'project-new-chat':
      await saveDraftNow();
      await call('project:select', dataset.id);
      await call('thread:new', dataset.id);
      renderAll();
      focusComposer();
      return;
    case 'project-select': {
      const data = state.data || {};
      const id = dataset.id;
      if (id && data.selectedProjectID === id) {
        ui.collapsedProjects[id] = !ui.collapsedProjects[id];
        renderSidebar();
        return;
      }
      await saveDraftNow();
      await call('project:select', id);
      renderAll();
      return;
    }
    case 'project-add': {
      ui.projectSwitcherOpen = false;
      try {
        const project = await call('project:add-dialog');
        if (project) { showToast(`Проект «${project.name}» открыт`, 'success'); renderAll(); }
      } catch (error) { showToast(error.message, 'error'); }
      return;
    }
    case 'project-remove': {
      event.stopPropagation();
      const id = dataset.id;
      showConfirmModal({
        title: 'Убрать проект из списка?',
        message: 'Файлы на диске останутся на месте. Чаты проекта перейдут в рабочую область.',
        confirmLabel: 'Убрать', danger: true,
        onConfirm: async () => { await call('project:remove', id); ui.projectSwitcherOpen = false; showToast('Проект убран из списка', 'info'); renderAll(); }
      });
      return;
    }
    case 'open-panel': await p2OpenPane(dataset.panel); return;
    case 'set-panel': {
      const kind = dataset.panel;
      if (kind === 'chat') { ui.mainPane = 'chat'; renderAll(); return; }
      if (kind === 'changes') { await p2OpenPane('changes'); return; }
      if (kind === 'files' || kind === 'browser' || kind === 'terminal') { await p2OpenPane(kind); return; }
      p2EnsureTab(kind); ui.rightBarVisible = true; renderAll(); return;
    }
    case 'close-right-panel': p2CloseActiveTab(); return;
    case 'toggle-right-panel': {
      if (ui.rightBarVisible && (ui.rightPanel || p2TabList().length)) {
        ui.rightBarVisible = false;
        renderAll();
      } else if (p2TabList().length) {
        const tab = p2TabList().find((t) => t.id === ui.rightTabID) || p2TabList()[p2TabList().length - 1];
        ui.rightPanel = tab.kind; ui.rightTabID = tab.id; ui.rightBarVisible = true;
        if (ui.mainPane === 'chat') ui.mainPane = p2MainPaneForKind(tab.kind) === 'chat' ? 'chat' : ui.mainPane;
        renderAll();
      } else {
        await p2OpenPane('files');
      }
      return;
    }
    case 'open-session': {
      p2EnsureTab('session'); ui.rightBarVisible = true; renderAll(); return;
    }
    case 'open-project-details': {
      const project = selectedProject();
      p2EnsureTab('project', null, project ? 'Настройки проекта' : 'Рабочая область');
      ui.rightBarVisible = true; renderAll(); return;
    }
    case 'open-subagents': ui.subagentsOpen = !ui.subagentsOpen; ui.jobsOpen = false; ui.projectSwitcherOpen = false; renderAll(); return;
    case 'toggle-archive': return;
    case 'onboarding-open-model': if (ui.p2Anchors) delete ui.p2Anchors.modelPicker; await p2PrevHandleAction('model-picker-open', target, event); return;
    default:
      return p2PrevHandleAction(action, target, event);
  }
};

window.executeCommand = async function executeCommandV2(command, payload = {}) {
  const thread = activeThreadOrNull();
  if (command === 'continue-response') { if (thread) { await call('chat:continue', thread.id); renderAll(); } return; }
  if (command === 'retry-response') { if (thread) { await call('chat:retry', thread.id); renderAll(); } return; }
  if (command === 'toggle-right-panel') { await handleAction('toggle-right-panel', { dataset: {} }, {}); return; }
  if (command === 'copy-diagnostics') { await p2PrevHandleAction('copy-diagnostics', { dataset: {} }, {}); return; }
  if (command === 'open-log') { await p2PrevHandleAction('open-logs', { dataset: {} }, {}); return; }
  if (command === 'hotkeys') { ui.hotkeysOpen = true; renderOverlays(); return; }
  if (command === 'open-model-picker') { if (ui.p2Anchors) delete ui.p2Anchors.modelPicker; return p2PrevExecuteCommand(command, payload); }
  return p2PrevExecuteCommand(command, payload);
};

function p2RefreshLoginButtons() {
  const auth = ui.accountAuth || {};
  const busy = !!auth.loading;
  const emailBtn = document.querySelector('[data-action="account-send-code"]');
  const emailInput = document.getElementById('accountEmail');
  if (emailBtn && emailInput) emailBtn.disabled = busy || !(p2LoginEmailValid(emailInput.value) && !!ui.loginAgreed);
  const codeBtn = document.querySelector('[data-action="account-verify-code"]');
  const codeInput = document.getElementById('accountCode');
  if (codeBtn && codeInput) codeBtn.disabled = busy || String(codeInput.value || '').length !== 6;
  const twofaBtn = document.querySelector('[data-action="account-verify-2fa"]');
  const twofaInput = document.getElementById('account2faCode');
  if (twofaBtn && twofaInput) twofaBtn.disabled = busy || String(twofaInput.value || '').length !== 6;
}

function p2QuestionHasAnswer() {
  if (!ui.question) return false;
  const qs = ui.question.questions || [];
  return qs.some((q, index) => {
    const qid = q.id || q.question || String(index);
    const sel = ui.questionSelections[qid];
    const chosen = Array.isArray(sel) ? sel.length > 0 : !!sel;
    const custom = String((ui.questionCustom && ui.questionCustom[qid]) || '').trim();
    return chosen || !!custom;
  });
}

function p2RefreshQuestionFoot() {
  const host = document.getElementById('questionCard');
  if (!host) return;
  const hint = host.querySelector('.p2-q-hint');
  const btn = host.querySelector('[data-action="question-submit"]');
  const has = p2QuestionHasAnswer();
  if (hint) hint.textContent = has ? 'Ответы готовы к отправке' : 'Выберите вариант или впишите свой ответ';
  if (btn) btn.disabled = !has;
}

window.questionValue = function questionValueV2(qid) {
  if (!ui.question) return '';
  const qs = ui.question.questions || [];
  const q = qs.find((item, index) => (item.id || item.question || String(index)) === qid);
  const sel = ui.questionSelections[qid];
  const chosen = Array.isArray(sel) ? sel : (sel ? [sel] : []);
  let custom = String((ui.questionCustom && ui.questionCustom[qid]) || '').trim();
  if (!custom) {
    const input = document.querySelector(`[data-question-input="${CSS.escape(qid)}"]`);
    custom = input && input.value ? input.value.trim() : '';
  }
  if (q && q.multi_select) {
    const options = Array.isArray(q.options) ? q.options : [];
    const labels = options.map((opt) => (typeof opt === 'string' ? opt : (opt.label || opt.text || ''))).filter((label) => chosen.includes(label));
    if (custom) labels.push(custom);
    return labels.length ? labels : '';
  }
  if (chosen.length) return chosen[0];
  return custom || '';
};

document.addEventListener('input', (event) => {
  const el = event.target;
  if (!el) return;
  if (el.id === 'accountEmail') { ui.accountAuth = ui.accountAuth || {}; ui.accountAuth.email = el.value; p2RefreshLoginButtons(); }
  else if (el.id === 'accountCode') {
    const digits = String(el.value || '').replace(/\D/g, '').slice(0, 6);
    if (el.value !== digits) el.value = digits;
    ui.loginCode = digits; p2RefreshLoginButtons();
  } else if (el.id === 'account2faCode') {
    const digits = String(el.value || '').replace(/\D/g, '').slice(0, 6);
    if (el.value !== digits) el.value = digits;
    ui.login2FA = digits; p2RefreshLoginButtons();
  } else if (el.dataset && el.dataset.questionInput) {
    if (!ui.questionCustom) ui.questionCustom = {};
    ui.questionCustom[el.dataset.questionInput] = el.value;
    p2RefreshQuestionFoot();
  } else if (el.id === 'onboardingApiKey') {
    const btn = document.querySelector('[data-action="p2-onb-save-key"]');
    if (btn) btn.disabled = !String(el.value || '').trim();
  } else if (el.id === 'pickerManualModel') {
    ui.modelPickerManual = el.value;
  } else if (el.id === 'runCommandInput') {
    ui.runCommandDraft = el.value;
    const btn = document.querySelector('.p2-run-popover [data-action="run-start"]');
    if (btn) btn.disabled = !String(el.value || '').trim();
  } else if (el.id === 'subagentInput') {
    const btn = document.querySelector('.p2-sub-send');
    if (btn) btn.classList.toggle('ready', !!String(el.value || '').trim());
  }
});

document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape') {
    if (ui.hotkeysOpen) { ui.hotkeysOpen = false; renderOverlays(); return; }
    if (ui.limitsOpen) { ui.limitsOpen = false; renderOverlays(); return; }
    if (p2ClosePopovers()) { renderAll(); return; }
    if (ui.runPopoverOpen) { ui.runPopoverOpen = false; p2RenderRightPanelParity(true); return; }
    if (ui.filesMenuOpen) { ui.filesMenuOpen = false; p2RenderRightPanelParity(true); return; }
  }
  const el = event.target;
  if (!el || event.key !== 'Enter') return;
  if (el.id === 'pickerManualModel') { event.preventDefault(); const btn = document.querySelector('[data-action="model-picker-manual"]'); if (btn) btn.click(); }
  else if (el.id === 'runCommandInput') { event.preventDefault(); const btn = document.querySelector('.p2-run-popover [data-action="run-start"]'); if (btn && !btn.disabled) btn.click(); }
  else if (el.id === 'sideChatInput') { event.preventDefault(); const tab = p2ActiveTab(); const btn = document.querySelector('.p2-side-composer [data-action="p2-side-send"]'); if (btn && String(el.value || '').trim()) btn.click(); }
  else if (el.id === 'onboardingApiKey') { event.preventDefault(); const btn = document.querySelector('[data-action="p2-onb-save-key"]'); if (btn && !btn.disabled) btn.click(); }
  else if (el.id === 'remotePairName') { event.preventDefault(); const btn = document.querySelector('[data-action="remote-pair"]'); if (btn) btn.click(); }
});

async function parityActionV2(action, target, event) {
  const thread = activeThreadOrNull();
  const data = state.data;
  const dataset = (target && target.dataset) || {};
  switch (action) {
    case 'p2-copy': await copyText(dataset.value || '', 'Скопировано'); return true;
    case 'p2-tab-select': {
      const tab = p2TabList().find((t) => t.id === dataset.id);
      if (!tab) return true;
      ui.rightTabID = tab.id; ui.rightPanel = tab.kind; ui.rightBarVisible = true;
      ui.filesMenuOpen = false; ui.runPopoverOpen = false;
      if (tab.kind === 'terminal') { try { await ensureTerminal(); } catch {} }
      else if (tab.kind === 'job' && tab.refID) p2FetchJobSnapshot(tab.refID);
      renderAll();
      return true;
    }
    case 'p2-tab-close': p2CloseTabByID(dataset.id); if (!p2TabList().length) ui.rightBarVisible = false; renderAll(); return true;
    case 'p2-tab-menu': { const was = ui.tabMenuOpen; p2CaptureAnchor('tabMenu', target); p2ClosePopovers(); ui.tabMenuOpen = !was; renderAll(); return true; }
    case 'p2-tab-open': await p2TabsMenuOpen(dataset.kind); return true;
    case 'project-switcher-toggle': { const was = ui.projectSwitcherOpen; p2CaptureAnchor('projectSwitcher', target); p2ClosePopovers(); ui.projectSwitcherOpen = !was; renderAll(); return true; }
    case 'p2-project-pick': {
      ui.projectSwitcherOpen = false;
      await saveDraftNow();
      await call('project:select', dataset.id || null);
      renderAll();
      return true;
    }
    case 'p2-project-remove': {
      const id = dataset.id;
      ui.projectSwitcherOpen = false;
      showConfirmModal({
        title: 'Убрать проект из списка?', message: 'Файлы на диске останутся на месте. Чаты проекта перейдут в рабочую область.', confirmLabel: 'Убрать', danger: true,
        onConfirm: async () => { await call('project:remove', id); showToast('Проект убран из списка', 'info'); renderAll(); }
      });
      return true;
    }
    case 'subagents-toggle': { const was = ui.subagentsOpen; p2CaptureAnchor('subagents', target); p2ClosePopovers(); ui.subagentsOpen = !was; renderAll(); return true; }
    case 'jobs-toggle': { const was = ui.jobsOpen; p2CaptureAnchor('jobs', target); p2ClosePopovers(); ui.jobsOpen = !was; renderAll(); if (ui.jobsOpen) { for (const job of ((state.runtime && state.runtime.jobs) || [])) { if (ui.jobExpanded && ui.jobExpanded[job.id] && !(ui.jobOutputs && ui.jobOutputs[job.id])) p2FetchJobSnapshot(job.id); } } return true; }
    case 'p2-subagent-open': {
      const run = ((data && data.subagentRuns) || []).find((r) => r.id === dataset.id);
      ui.subagentsOpen = false;
      if (!run) return true;
      p2EnsureTab('subagentChat', run.id, String(run.title || run.name || 'Субагент').slice(0, 24));
      ui.rightBarVisible = true;
      renderAll();
      return true;
    }
    case 'p2-job-toggle': {
      if (!ui.jobExpanded) ui.jobExpanded = {};
      ui.jobExpanded[dataset.id] = !ui.jobExpanded[dataset.id];
      if (ui.jobExpanded[dataset.id] && !(ui.jobOutputs && ui.jobOutputs[dataset.id])) await p2FetchJobSnapshot(dataset.id);
      renderAll();
      return true;
    }
    case 'p2-job-open': ui.jobsOpen = false; await p2OpenJobTab(dataset.id); return true;
    case 'p2-job-kill': try { await call('jobs:kill', dataset.id); showToast('Фоновая задача остановлена', 'info'); } catch (error) { showToast(error.message, 'error'); } if (ui.jobOutputs) delete ui.jobOutputs[dataset.id]; renderAll(); return true;
    case 'p2-jobs-clear': try { await call('jobs:clear-finished'); } catch (error) { showToast(error.message, 'error'); } renderAll(); return true;
    case 'p2-run-popover': ui.runPopoverOpen = !ui.runPopoverOpen; ui.runCommandDraft = null; p2RenderRightPanelParity(true); return true;
    case 'p2-run-suggest': if (!ui.runCommandDraft && dataset.command) { ui.runCommandDraft = dataset.command; p2RenderRightPanelParity(true); } return true;
    case 'run-start': {
      let command = '';
      const input = document.getElementById('runCommandInput');
      if (input) command = String(input.value || '').trim();
      if (!command) command = String(ui.runCommandDraft != null ? ui.runCommandDraft : ((state.runtime && state.runtime.run && (state.runtime.run.savedCommand || state.runtime.run.command || state.runtime.run.suggestion)) || '')).trim();
      if (!command) { showToast('Укажите команду запуска', 'error'); return true; }
      try {
        const previous = (state.runtime && state.runtime.run) || {};
        const status = await call('run:start', { command });
        if (state.runtime) {
          const merged = { ...previous, ...status };
          if ((previous.output || '').length > (status.output || '').length) merged.output = previous.output;
          state.runtime.run = merged;
        }
        ui.runPopoverOpen = false; ui.runCommandDraft = null;
        renderAll();
        if (ui.rightPanel === 'terminal') p2RenderRightPanelParity(true);
      } catch (error) { showToast(error.message, 'error'); }
      return true;
    }
    case 'run-stop': try { await call('run:stop'); } catch (error) { showToast(error.message, 'error'); } renderAll(); if (ui.rightPanel === 'terminal') p2RenderRightPanelParity(true); return true;
    case 'run-open-url': if (dataset.url) { ui.browserURL = dataset.url; p2EnsureTab('browser'); ui.rightBarVisible = true; renderAll(); } return true;
    case 'p2-terminal-close-id': {
      try { await call('terminal:close', dataset.id); } catch {}
      if (ui.terminal && ui.terminal.id === dataset.id) {
        const rest = ((state.runtime && state.runtime.terminals) || []).filter((t) => t.id !== dataset.id);
        ui.terminal = rest.length ? { id: rest[0].id, output: await call('terminal:read', rest[0].id).catch(() => ''), loading: false } : { id: null, output: '', loading: false };
      }
      renderAll(); p2RenderRightPanelParity(true); return true;
    }
    case 'p2-files-menu': ui.filesMenuOpen = !ui.filesMenuOpen; p2RenderRightPanelParity(true); return true;
    case 'file-new-file': case 'file-new-folder': ui.filesMenuOpen = false; p2RenderRightPanelParity(true); return p2PrevParityAction(action, target, event);
    case 'p2-file-external': if (ui.files && ui.files.file) { try { await call('shell:open-path', joinWorkspacePath(ui.files.file.path)); } catch (error) { showToast(error.message, 'error'); } } return true;
    case 'file-save': {
      const editor = document.getElementById('fileEditor');
      const before = editor ? editor.value : null;
      await p2PrevHandleAction('file-save', target, event);
      if (before != null && ui.files && ui.files.file && ui.files.file.content === before) {
        ui.fileDirty = false; ui.fileSavedContent = before;
        p2RenderRightPanelParity(true);
      }
      return true;
    }
    case 'file-back': ui.fileDirty = false; ui.fileSavedContent = null; return p2PrevHandleAction(action, target, event);
    case 'p2-doc-editor': {
      if (!ui.document) return true;
      const path = ui.document.path;
      p2EnsureTab('files'); ui.rightBarVisible = true;
      await openFile(path);
      ui.filesMenuOpen = false;
      renderAll(); p2RenderRightPanelParity(true);
      return true;
    }
    case 'p2-thought-toggle': {
      if (!ui.p2ThoughtExpanded) ui.p2ThoughtExpanded = {};
      ui.p2ThoughtExpanded[dataset.key] = !ui.p2ThoughtExpanded[dataset.key];
      p2RenderRightPanelParity(true);
      return true;
    }
    case 'open-thoughts': {
      if (!dataset.id) return true;
      p2EnsureTab('thoughtProcess', dataset.id, 'Размышления');
      ui.rightBarVisible = true;
      renderAll();
      return true;
    }
    case 'presented-clear': {
      if (thread) { try { await call('thread:update', { id: thread.id, patch: { presentedFiles: [] } }); } catch (error) { showToast(error.message, 'error'); } }
      renderAll();
      return true;
    }
    case 'agent-pause-toggle': {
      if (!thread) return true;
      const paused = p2IsPausedThread(thread.id);
      try {
        await call(paused ? 'chat:resume' : 'chat:pause', thread.id);
        if (state.runtime) {
          const ids = new Set(state.runtime.pausedThreadIDs || []);
          if (paused) ids.delete(thread.id); else ids.add(thread.id);
          state.runtime.pausedThreadIDs = [...ids];
        }
      } catch (error) { showToast(error.message, 'error'); }
      renderAll();
      return true;
    }
    case 'p2-tool-toggle': {
      const box = target.closest && target.closest('.p2-tool');
      if (!box) return true;
      const expanded = box.classList.toggle('expanded');
      box.classList.toggle('collapsed', !expanded);
      const chev = box.querySelector('.p2-tool-chev');
      if (chev) chev.classList.toggle('open', expanded);
      const head = box.querySelector('.p2-tool-head');
      if (head) head.setAttribute('aria-expanded', expanded ? 'true' : 'false');
      const body = box.querySelector('.p2-tool-body');
      if (body) body.hidden = !expanded;
      return true;
    }
    case 'p2-todo-toggle': ui.p2TodoExpanded = !ui.p2TodoExpanded; renderAll(); return true;
    case 'p2-limits-page': ui.limitsPage = dataset.page === 'context' ? 'context' : 'limits'; renderOverlays(); return true;
    case 'limits-open': p2CaptureAnchor('limits', target); ui.limitsPage = 'limits'; ui.limitsOpen = true; renderOverlays(); return true;
    case 'limits-close': ui.limitsOpen = false; ui.limitsPage = 'limits'; renderOverlays(); return true;
    case 'limits-checkin': {
      ui.checkInBusy = true; renderOverlays();
      try { await call('account:checkin'); showToast('Чек Ин выполнен', 'success'); ui.checkInError = ''; } catch (error) { ui.checkInError = error.message; showToast(error.message, 'error'); }
      ui.checkInBusy = false; renderAll(); renderOverlays(); return true;
    }
    case 'limits-plan-toggle': try { await call('config:update', { planMode: !(data.config.planMode) }); renderAll(); } catch (error) { showToast(error.message, 'error'); } return true;
    case 'p2-sidechat-open': p2OpenSideChat(dataset.id, ''); return true;
    case 'p2-side-send': {
      const input = document.getElementById('sideChatInput');
      const text = input ? String(input.value || '').trim() : '';
      if (!text || !dataset.id) return true;
      if (input) input.value = '';
      try { await saveDraftNow(); await call('thread:select', dataset.id); await call('chat:send', { threadID: dataset.id, text }); renderAll(); } catch (error) { showToast(error.message, 'error'); }
      return true;
    }
    case 'open-session': {
      p2EnsureTab('session'); ui.rightBarVisible = true; renderAll(); return true;
    }
    case 'open-project-details': {
      const project = selectedProject();
      p2EnsureTab('project', null, project ? 'Настройки проекта' : 'Рабочая область');
      ui.rightBarVisible = true; renderAll(); return true;
    }
    case 'open-api-settings': ui.settingsOpen = true; ui.settingsTab = 'general'; renderOverlays(); return true;
    case 'p2-open-plugins': ui.settingsOpen = true; ui.settingsTab = 'plugins'; renderOverlays(); return true;
    case 'p2-skills-note': showToast('Навыки ищутся в skills/, .agents/skills, .claude/skills и .codex/skills', 'info'); return true;
    case 'p2-project-open-folder': { const p = selectedProject(); if (p) { try { await call('shell:open-path', p.path); } catch (error) { showToast(error.message, 'error'); } } return true; }
    case 'p2-show-login': ui.loginDismissed = false; ui.settingsOpen = false; ui.accountAuth = ui.accountAuth || { loading: false, email: '', challengeID: null, step: null, flowToken: null, message: '', error: '' }; renderOverlays(); return true;
    case 'p2-login-consent': ui.loginAgreed = !ui.loginAgreed; renderOverlays(); return true;
    case 'p2-login-cancel-2fa': ui.accountAuth.step = 'email'; ui.accountAuth.flowToken = null; ui.login2FA = ''; renderOverlays(); return true;
    case 'login-change-email': ui.accountAuth.challengeID = null; ui.accountAuth.step = 'email'; ui.loginCode = ''; renderOverlays(); return true;
    case 'account-send-code': {
      const input = document.getElementById('accountEmail');
      const email = input ? input.value.trim() : (ui.accountAuth.email || '');
      ui.accountAuth.email = email;
      return p2PrevHandleAction(action, target, event);
    }
    case 'p2-toggle-key': ui.showKey = !ui.showKey; renderOverlays(); return true;
    case 'p2-paste-key': {
      try {
        const text = await navigator.clipboard.readText();
        const input = document.getElementById('generalApiKey');
        if (input && text) { input.value = text.trim(); }
      } catch { showToast('Буфер обмена недоступен — вставьте ключ вручную', 'info'); }
      return true;
    }
    case 'p2-reset-baseurl': { const input = document.getElementById('generalBaseURL'); if (input) input.value = 'https://api.melon.su/v1'; return true; }
    case 'p2-general-advanced': ui.generalAdvanced = !ui.generalAdvanced; renderOverlays(); return true;
    case 'p2-bundles-refresh': renderAll(); renderOverlays(); return true;
    case 'p2-onb-save-key': {
      const input = document.getElementById('onboardingApiKey');
      const value = input ? String(input.value || '').trim() : '';
      if (!value) return true;
      try {
        await call('config:update', { apiKey: value });
        showToast('API-ключ сохранён', 'success');
        renderAll(); renderOverlays();
      } catch (error) { showToast(error.message, 'error'); }
      return true;
    }
    case 'p2-hotkeys-close': ui.hotkeysOpen = false; renderOverlays(); return true;
    case 'remote-copy-token': { const token = (state.runtime && state.runtime.remote && state.runtime.remote.token) || ''; await copyText(token, 'Токен скопирован'); return true; }
    case 'plus-parity': {
      const kind = dataset.kind;
      ui.plusOpen = false;
      renderAll();
      if (kind === 'photo') { document.getElementById('attachImageInput').click(); return true; }
      if (kind === 'file') { document.getElementById('attachFileInput').click(); return true; }
      if (kind === 'voice') { startVoiceInput(); return true; }
      if (kind === 'chat-mode') { if (thread) await call('thread:toggle-chat-mode', thread.id); renderAll(); return true; }
      if (kind === 'side-chat') { if (thread) { try { const side = await call('thread:side', thread.id); if (side && side.id) p2OpenSideChat(side.id, side.title); } catch (error) { showToast(error.message, 'error'); } } return true; }
      if (kind === 'project') { await executeCommand('open-project'); return true; }
      if (kind === 'import-deepseek') { await executeCommand('import-deepseek'); return true; }
      if (kind === 'new-chat') { await handleAction('new-chat', target, event); return true; }
      if (kind === 'test-connection') { await p2PrevHandleAction('test-connection', target, event); return true; }
      if (kind === 'melon-api') { ui.settingsOpen = true; ui.settingsTab = 'general'; renderOverlays(); return true; }
      if (kind === 'clear-dialog' && thread) {
        showConfirmModal({ title: 'Очистить диалог?', message: 'Сообщения, задачи, цель и очередь этого чата будут удалены.', confirmLabel: 'Очистить', danger: true, onConfirm: async () => { await call('thread:clear', thread.id); showToast('Диалог очищен', 'info'); } });
        return true;
      }
      return true;
    }
    case 'plus-toggle': p2CaptureAnchor('plus', target); ui.plusOpen = !ui.plusOpen; ui.accessOpen = false; ui.modelPickerOpen = false; ui.limitsOpen = false; renderOverlays(); renderComposer(); return true;
    case 'access-open': {
      p2CaptureAnchor('access', target);
      ui.accessOpen = !ui.accessOpen; ui.plusOpen = false; ui.modelPickerOpen = false; ui.limitsOpen = false;
      renderOverlays(); renderComposer(); return true;
    }
    case 'access-set': {
      try { await call('config:update', { accessMode: dataset.mode }); ui.accessOpen = false; renderAll(); showToast('Режим доступа изменён', 'success'); } catch (error) { showToast(error.message, 'error'); }
      return true;
    }
    case 'model-picker-open': p2CaptureAnchor('modelPicker', target); ui.modelPickerOpen = true; ui.modelPickerProvider = null; ui.plusOpen = false; ui.accessOpen = false; ui.limitsOpen = false; renderOverlays(); if (typeof loadMelonModelsForPicker === 'function') loadMelonModelsForPicker().catch(() => {}); return true;
    case 'model-picker-close': if (ui.p2Anchors) delete ui.p2Anchors.modelPicker; ui.modelPickerOpen = false; ui.modelPickerProvider = null; renderOverlays(); return true;
    case 'question-submit': await answerQuestion(false); return true;
    case 'question-skip': await answerQuestion(true); return true;
    case 'open-doc': {
      return p2PrevParityAction(action, target, event);
    }
    case 'install-update': return p2PrevHandleAction(action, target, event);
    case 'open-settings': return p2PrevHandleAction(action, target, event);
    case 'send': return p2PrevHandleAction(action, target, event);
    default: return p2PrevParityAction(action, target, event);
  }
}
window.parityAction = parityActionV2;

([
  'p2-copy','p2-tab-select','p2-tab-close','p2-tab-menu','p2-tab-open','project-switcher-toggle','p2-project-pick','p2-project-remove',
  'subagents-toggle','jobs-toggle','p2-subagent-open','p2-job-toggle','p2-job-open','p2-job-kill','p2-jobs-clear','p2-run-popover','p2-run-suggest',
  'p2-terminal-close-id','p2-files-menu','p2-file-external','p2-doc-editor','p2-thought-toggle','open-thoughts','presented-clear','agent-pause-toggle',
  'p2-tool-toggle','p2-todo-toggle','p2-limits-page','p2-sidechat-open','p2-side-send','open-api-settings','p2-open-plugins','p2-skills-note',
  'p2-project-open-folder','p2-show-login','p2-login-consent','p2-login-cancel-2fa','p2-toggle-key','p2-paste-key','p2-reset-baseurl',
  'p2-general-advanced','p2-bundles-refresh','p2-onb-save-key','p2-hotkeys-close','remote-copy-token',
  'plus-toggle','access-open','model-picker-open'
]).forEach((action) => PARITY_ACTIONS.add(action));

/* ---------------------------- Window render overrides ---------------------------- */

window.renderRail = p2RenderRail;
window.renderSidebar = p2RenderSidebar;
window.topbarHTML = p2TopbarHTML;
window.renderTopbar = p2RenderTopbar;
window.renderHero = p2RenderHero;
window.renderMessageHTML = p2RenderMessageHTML;
window.renderToolCallHTML = p2RenderToolCallHTML;
window.renderQuestionCard = p2RenderQuestionCard;
window.renderComposer = p2RenderComposer;
window.updateSendButtonOnly = p2UpdateSendButtonOnly;
window.renderChat = p2RenderChatParity;
window.renderContextExtras = p2RenderContextExtras;
window.renderLoginHTML = p2RenderLoginHTML;
window.renderOnboardingHTML = p2RenderOnboardingHTML;
window.renderModelPickerHTML = p2ModelPickerHTML;
window.renderLimitsHTML = p2LimitsHTML;
window.renderAccessMenuHTML = p2AccessMenuHTML;
window.renderPlusMenuParity = p2RenderPlusMenuParity;
window.renderModalHTML = p2RenderModalHTML;
window.renderCommandPaletteHTML = p2RenderCommandPaletteHTML;
window.renderCommandPaletteItems = p2RenderCommandPaletteItems;
window.renderSettingsHTMLParity = p2RenderAccountTab;
window.renderSettingsTabParity = p2RenderSettingsTabParity;
window.renderGeneralTabParity = p2GeneralTabV2;
window.renderProvidersTabParity = p2ProvidersTabV2;
window.renderPluginsTabParity = p2PluginsTabV2;
window.renderMcpTabParity = p2McpTabV2;
window.renderTerminalPanelParity = p2TerminalPanelHTML;
window.renderChangesPanelParity = p2ChangesContentHTML;
window.renderFilesPanelParity = p2FilesPanelHTML;
window.renderReviewPanel = p2CodeReviewPanelHTML;
window.renderSessionPanel = p2SessionPanelHTML;
window.renderTimelinePanel = p2TimelinePanelHTML;
window.renderSubagentPanel = (() => p2SubagentPanelHTML({ refID: ui.subagentID }));
window.renderProjectPanelParity = p2ProjectPanelHTML;
window.renderDocumentPanel = p2RenderDocumentPanel;
window.panelHeaderHTML = (title, ico) => p2PanelHeader(title || (p2TabMeta(ui.rightPanel).title), ico || p2TabMeta(ui.rightPanel).ico);

// Compatibility: older callers toggle ui.rightPanel to 'session'/'project' directly.
applyStateParity = function applyStateParityV2(next) {
  if (!next) return;
  if (ui.subagentID && !(next.subagentRuns || []).some((r) => r.id === ui.subagentID)) ui.subagentID = null;
  if (state.runtime && state.runtime.loginRequired === false) ui.loginDismissed = true;
  if (state.runtime && state.runtime.jobs) {
    for (const id of Object.keys(ui.jobOutputs || {})) {
      if (!(state.runtime.jobs || []).some((j) => j.id === id)) delete ui.jobOutputs[id];
    }
  }
};

// If the app rendered before this script finished, force a full repaint.
try { if (window.__melonReady) renderAll(); } catch {}
