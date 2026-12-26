'use strict';

const api = window.melon;

async function call(channel, ...args) {
  if (!api) throw new Error('Мост Electron недоступен.');
  const result = await api.invoke(channel, ...args);
  if (!result || !result.ok) throw new Error((result && result.error) || 'Неизвестная ошибка');
  return result.value;
}

const ICON_PATHS = {
  plus: '<path d="M12 5v14M5 12h14"/>',
  history: '<path d="M3 12a9 9 0 1 0 3-6.7"/><polyline points="3 4 3 9 8 9"/><path d="M12 7v5l3 2"/>',
  chat: '<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/>',
  files: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
  browser: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18"/>',
  changes: '<path d="m8 6-6 6 6 6M16 6l6 6-6 6M14 4l-4 16"/>',
  terminal: '<polyline points="4 17 10 11 4 5"/><line x1="12" y1="19" x2="20" y2="19"/>',
  settings: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.9l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.9-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.2a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.9.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.9 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.2A1.7 1.7 0 0 0 4.7 9a1.7 1.7 0 0 0-.3-1.9l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.9.3h.1a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.2a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.9-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.9v.1a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.2a1.7 1.7 0 0 0-1.4 1z"/>',
  update: '<path d="M12 3v12"/><path d="m7 10 5 5 5-5"/><path d="M5 21h14"/>',
  send: '<path d="M12 19V5M5 12l7-7 7 7"/>',
  stop: '<rect x="6" y="6" width="12" height="12" rx="2" fill="currentColor" stroke="none"/>',
  copy: '<rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15V5a2 2 0 0 1 2-2h10"/>',
  trash: '<path d="M3 6h18M8 6V4h8v2M6 6l1 14h10l1-14"/>',
  pencil: '<path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"/>',
  speaker: '<path d="M11 5 6 9H2v6h4l5 4z"/><path d="M15.5 8.5a5 5 0 0 1 0 7M18.5 5.5a9 9 0 0 1 0 13"/>',
  mic: '<rect x="9" y="2" width="6" height="12" rx="3"/><path d="M5 10a7 7 0 0 0 14 0M12 19v3"/>',
  paperclip: '<path d="m21.4 11.1-9.2 9.2a6 6 0 0 1-8.5-8.5l9.2-9.2a4 4 0 0 1 5.7 5.7l-9.2 9.2a2 2 0 0 1-2.8-2.8l8.5-8.5"/>',
  folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
  file: '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/>',
  x: '<path d="M18 6 6 18M6 6l12 12"/>',
  check: '<polyline points="20 6 9 17 4 12"/>',
  refresh: '<path d="M21 12a9 9 0 1 1-3-6.7"/><polyline points="21 4 21 9 16 9"/>',
  chevronRight: '<polyline points="9 18 15 12 9 6"/>',
  chevronDown: '<polyline points="6 9 12 15 18 9"/>',
  chevronLeft: '<polyline points="15 18 9 12 15 6"/>',
  question: '<circle cx="12" cy="12" r="9"/><path d="M9.1 9a3 3 0 0 1 5.8 1c0 2-3 3-3 3M12 17h.01"/>',
  alert: '<path d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/><path d="M12 9v4M12 17h.01"/>',
  external: '<path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="m21 21-4.3-4.3"/>',
  sparkles: '<path d="m12 3 1.6 4.4L18 9l-4.4 1.6L12 15l-1.6-4.4L6 9l4.4-1.6z"/><path d="m19 15 .8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8z"/>',
  workspace: '<rect x="3" y="3" width="18" height="18" rx="4"/><path d="M3 9h18M9 21V9"/>',
  code: '<polyline points="16 18 22 12 16 6"/><polyline points="8 6 2 12 8 18"/>',
  network: '<rect x="9" y="2" width="6" height="6" rx="1"/><rect x="2" y="16" width="6" height="6" rx="1"/><rect x="16" y="16" width="6" height="6" rx="1"/><path d="M12 8v4M5 16v-4h14v4"/>',
  puzzle: '<path d="M19.4 13H21a1 1 0 0 1 0 2h-1.6a3 3 0 1 1-5.4 2H9a1 1 0 0 1-1-1v-3.6a3 3 0 1 1 0-5.8V4a1 1 0 0 1 1-1h3.6a3 3 0 1 1 5.8 0H20a1 1 0 0 1 1 1v3.6a3 3 0 1 1 0 5.4z"/>',
  book: '<path d="M4 19.5A2.5 2.5 0 0 1 6.5 17H20"/><path d="M6.5 2H20v20H6.5A2.5 2.5 0 0 1 4 19.5v-15A2.5 2.5 0 0 1 6.5 2z"/>',
  people: '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75"/>',
  checklist: '<path d="m3 7 2 2 4-4M3 17l2 2 4-4M13 6h8M13 12h8M13 18h8"/>',
  shippingbox: '<path d="M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16z"/><path d="m3.3 7 8.7 5 8.7-5M12 22V12"/>',
  message: '<path d="M21 11.5a8.4 8.4 0 0 1-9 8.4 8.5 8.5 0 0 1-3.8-.9L3 21l1.9-5.2a8.4 8.4 0 0 1-.9-3.8 8.4 8.4 0 0 1 8.5-8.5 8.4 8.4 0 0 1 8.5 8.5z"/>',
  braces: '<path d="M8 3H7a2 2 0 0 0-2 2v5a2 2 0 0 1-2 2 2 2 0 0 1 2 2v5a2 2 0 0 0 2 2h1M16 3h1a2 2 0 0 1 2 2v5a2 2 0 0 0 2 2 2 2 0 0 0-2 2v5a2 2 0 0 1-2 2h-1"/>',
  cursor: '<path d="m4 4 7 17 3-7 7-3z"/>',
  globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18"/>',
  sidebar: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>',
  panelRight: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M15 4v16"/>',
  logout: '<path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" y1="12" x2="9" y2="12"/>',
  folderPlus: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path d="M12 11v6M9 14h6"/>',
  filePlus: '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><path d="M12 12v6M9 15h6"/>',
  import: '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/>',
  download: '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" y1="15" x2="12" y2="3"/>',
  image: '<rect x="3" y="3" width="18" height="18" rx="2"/><circle cx="8.5" cy="8.5" r="1.5"/><path d="m21 15-5-5L5 21"/>',
  wave: '<path d="M2 12h3l2-7 3 14 3-11 2 7 2-3h5"/>',
  more: '<circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/>',
  eye: '<path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7-10-7-10-7z"/><circle cx="12" cy="12" r="3"/>',
  save: '<path d="M19 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11l5 5v11a2 2 0 0 1-2 2z"/><polyline points="17 21 17 13 7 13 7 21"/><polyline points="7 3 7 8 15 8"/>',
  clock: '<circle cx="12" cy="12" r="9"/><polyline points="12 7 12 12 15 14"/>',
  flag: '<path d="M5 21V4"/><path d="M5 4h12l-2 4 2 4H5"/>',
  play: '<polygon points="6 4 20 12 6 20 6 4" fill="currentColor" stroke="none"/>',
  sidebarLeft: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>',
  sidebarRight: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M15 4v16"/>',
  panelSession: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 10h18M9 10v10M15 10v10"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8h.01"/>',
  grid: '<rect x="3" y="3" width="7" height="7" rx="1"/><rect x="14" y="3" width="7" height="7" rx="1"/><rect x="3" y="14" width="7" height="7" rx="1"/><rect x="14" y="14" width="7" height="7" rx="1"/>',
  bug: '<rect x="8" y="6" width="8" height="12" rx="4"/><path d="M9 6 7 4M15 6l2-2M3 12h5M16 12h5M4 7l4 3M20 7l-4 3M4 17l4-3M20 17l-4-3"/>',
  shield: '<path d="M12 3 4 6v6c0 4.5 3.4 8 8 9 4.6-1 8-4.5 8-9V6z"/><polyline points="9 12 11 14 15 10"/>',
  hammer: '<path d="m14 5 5 5-3 3-5-5z"/><path d="m11 8-8 8 4 4 8-8"/><path d="M15 3l6 6"/>',
  key: '<circle cx="8" cy="15" r="4"/><path d="m10.8 12.2 8.2-8.2M16 7l3 3M13 10l2 2"/>',
  lock: '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  person: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>',
  envelope: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="m3 7 9 6 9-6"/>'
};

function thinkingGlyph(size = 21) {
  return `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" aria-hidden="true">
    <path d="M4.5 13a7.5 7.5 0 0 0 15 0Z" fill="currentColor" fill-opacity="0.14" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/>
    <path d="M6.4 13a5.6 5.6 0 0 0 11.2 0" stroke="currentColor" stroke-width="1.1" stroke-opacity="0.5"/>
    <circle cx="9.6" cy="14.6" r="0.075" fill="currentColor" stroke="currentColor" stroke-width="1.1"/>
    <circle cx="12" cy="15.5" r="0.075" fill="currentColor" stroke="currentColor" stroke-width="1.1"/>
    <circle cx="14.4" cy="14.6" r="0.075" fill="currentColor" stroke="currentColor" stroke-width="1.1"/>
  </svg>`;
}

function pulsingDotsHTML(width = 34) {
  return `<span class="pulsing-dots" style="width:${Number(width) || 34}px" aria-hidden="true"><span></span><span></span><span></span></span>`;
}

function shortRelativeDate(value) {
  try {
    const date = value ? new Date(value) : null;
    if (!date || !Number.isFinite(date.getTime())) return '';
    const diff = Date.now() - date.getTime();
    if (diff < 60000) return 'сейчас';
    if (diff < 3600000) return `${Math.floor(diff / 60000)} мин`;
    if (diff < 86400000) return `${Math.floor(diff / 3600000)} ч`;
    return date.toLocaleDateString('ru-RU', { day: 'numeric', month: 'short' });
  } catch { return ''; }
}

function dayGreeting() {
  const hour = new Date().getHours();
  if (hour < 5) return 'Доброй ночи';
  if (hour < 12) return 'Доброе утро';
  if (hour < 18) return 'Добрый день';
  return 'Добрый вечер';
}

function heroGreeting() {
  return dayGreeting();
}

/* SF Symbols exported from macOS (Apple SF Symbols via AppKit) as white-on-
   transparent PNG masks in assets/sf/. Each Linux icon key maps to the exact
   SF Symbol used in the corresponding macOS Melon Harness V2 view. */
const SF_ICON_MAP = {
  "account": "person.crop.circle",
  "alert": "exclamationmark.triangle.fill",
  "archivebox": "archivebox.fill",
  "arrowDown": "arrow.down",
  "arrowDownCircle": "arrow.down.circle",
  "arrowRight": "arrow.right",
  "arrowUp": "arrow.up",
  "arrowUpRight": "arrow.up.right",
  "bell": "bell",
  "bellOff": "bell.slash",
  "bolt": "bolt.horizontal.circle",
  "boltFill": "bolt.fill",
  "book": "book.closed.fill",
  "braces": "curlybraces",
  "browser": "globe",
  "bug": "ladybug",
  "calendarCheck": "calendar.badge.checkmark",
  "changes": "plus.forwardslash.minus",
  "chart": "chart.bar.doc.horizontal.fill",
  "chartFill": "chart.bar.doc.horizontal.fill",
  "chat": "bubble.left.and.bubble.right.fill",
  "chatFill": "bubble.left.fill",
  "chatMode": "bubble.left.and.bubble.right",
  "check": "checkmark",
  "checklist": "checklist",
  "chevronDown": "chevron.down",
  "chevronLeft": "chevron.left",
  "chevronRight": "chevron.right",
  "chevronUp": "chevron.up",
  "circle": "circle",
  "circleDash": "circle.dotted",
  "circleDot": "circle.inset.filled",
  "clipboard": "doc.on.clipboard",
  "clock": "clock",
  "code": "chevron.left.forwardslash.chevron.right",
  "collapse": "arrow.down.right.and.arrow.up.left",
  "copy": "doc.on.doc",
  "cpu": "cpu",
  "cursor": "cursorarrow",
  "doc": "doc.text",
  "docFill": "doc.fill",
  "docPlain": "doc",
  "docQuestionmark": "doc.questionmark",
  "docText": "doc.text",
  "docTextFill": "doc.text.fill",
  "download": "arrow.down.circle",
  "ellipsis": "ellipsis.circle",
  "envelope": "envelope.fill",
  "external": "arrow.up.right.square",
  "eye": "eye",
  "file": "doc",
  "filePlus": "doc.badge.plus",
  "files": "folder.fill",
  "flag": "flag.fill",
  "folder": "folder",
  "folderFill": "folder.fill",
  "folderPlus": "folder.badge.plus",
  "forward": "forward.end",
  "gearFill": "gearshape.2.fill",
  "globe": "globe",
  "grid": "square.grid.2x2",
  "hammer": "hammer",
  "history": "clock.arrow.circlepath",
  "hourglass": "hourglass",
  "image": "photo",
  "import": "square.and.arrow.down",
  "info": "info.circle",
  "infoFill": "info.circle.fill",
  "key": "key",
  "keyFill": "key.fill",
  "keyboard": "keyboard",
  "limits": "cylinder.split.1x2",
  "link": "link",
  "list": "list.bullet",
  "lock": "lock.fill",
  "lockOpen": "lock.open",
  "logout": "rectangle.portrait.and.arrow.right",
  "mailBadge": "envelope.badge",
  "mailOpen": "envelope.open",
  "message": "bubble.left.and.bubble.right",
  "mic": "mic.fill",
  "more": "ellipsis",
  "network": "network",
  "newChat": "square.and.pencil",
  "panelRight": "sidebar.right",
  "panelSession": "rectangle.3.group",
  "paperclip": "paperclip",
  "pause": "pause.fill",
  "pencil": "pencil",
  "people": "person.2",
  "peopleFill": "person.2.fill",
  "person": "person.crop.circle",
  "personFill": "person.fill",
  "phone": "iphone",
  "photoOnRectangle": "photo.on.rectangle",
  "play": "play.fill",
  "plugins": "puzzlepiece.extension",
  "plus": "plus",
  "providers": "server.rack",
  "puzzle": "puzzlepiece.extension.fill",
  "question": "questionmark.bubble.fill",
  "refresh": "arrow.clockwise",
  "restore": "square.and.arrow.up",
  "ret": "return",
  "return": "return",
  "rightEmpty": "square.on.square",
  "save": "square.and.arrow.down",
  "seal": "checkmark.seal.fill",
  "sealFill": "checkmark.seal.fill",
  "search": "magnifyingglass",
  "send": "arrow.up",
  "sessionFill": "rectangle.3.group.fill",
  "settings": "gearshape",
  "settingsFill": "gearshape.fill",
  "shield": "checkmark.shield",
  "shippingbox": "shippingbox.fill",
  "shippingboxPlain": "shippingbox",
  "sideChatFill": "bubble.left.and.bubble.right.fill",
  "sideChatSplit": "rectangle.split.2x1",
  "sidebar": "sidebar.left",
  "sidebarLeft": "sidebar.left",
  "sidebarRight": "sidebar.right",
  "sidebarRightFill": "sidebar.right",
  "sliders": "slider.horizontal.3",
  "sparkles": "sparkles",
  "speaker": "speaker.wave.2",
  "square": "square",
  "stack": "square.stack.3d.up",
  "stop": "stop.fill",
  "terminal": "terminal.fill",
  "terminalFill": "terminal.fill",
  "textBubble": "text.bubble",
  "trash": "trash",
  "tray": "tray",
  "update": "arrow.down.circle.fill",
  "wave": "waveform",
  "wifi": "wifi",
  "wifiOff": "wifi.slash",
  "workspace": "rectangle.3.group",
  "x": "xmark"
};

const SF_ICON_RATIO = {
  "archivebox.fill": [1, 0.8654],
  "arrow.clockwise": [0.8846, 1.0192],
  "arrow.down": [0.7692, 0.9327],
  "arrow.down.circle": [1.0192, 1.0192],
  "arrow.down.circle.fill": [1.0192, 1.0192],
  "arrow.down.right.and.arrow.up.left": [1, 0.9519],
  "arrow.right": [1, 0.7115],
  "arrow.up": [0.7692, 0.9327],
  "arrow.up.right": [0.8077, 0.7019],
  "arrow.up.right.square": [0.9231, 0.8654],
  "bell": [0.9135, 1.0385],
  "bell.slash": [0.9327, 1.0385],
  "bolt.fill": [0.7885, 1.1346],
  "bolt.horizontal.circle": [1.0192, 1.0192],
  "book.closed.fill": [0.9135, 1.0096],
  "bubble.left.and.bubble.right": [1.4615, 1.0769],
  "bubble.left.and.bubble.right.fill": [1.4615, 1.0865],
  "bubble.left.fill": [1.1731, 1.0481],
  "calendar.badge.checkmark": [1.2115, 1.0192],
  "chart.bar.doc.horizontal.fill": [0.9135, 1.0096],
  "checklist": [1.1442, 1.0096],
  "checkmark": [0.9423, 0.8654],
  "checkmark.seal.fill": [1.2115, 1.1346],
  "checkmark.shield": [0.8365, 0.9423],
  "chevron.down": [0.9423, 0.5192],
  "chevron.left": [0.5192, 0.8846],
  "chevron.left.forwardslash.chevron.right": [1.4519, 0.9615],
  "chevron.right": [0.5192, 0.8846],
  "chevron.up": [0.9423, 0.5192],
  "circle": [1.0192, 1.0192],
  "circle.dotted": [1.0192, 1.0192],
  "circle.inset.filled": [1.0192, 1.0192],
  "clock": [1.0192, 1.0192],
  "clock.arrow.circlepath": [1.1154, 1.0192],
  "cpu": [1.0673, 1.0096],
  "curlybraces": [1.0865, 1.0385],
  "cursorarrow": [0.5962, 1.0192],
  "cylinder.split.1x2": [0.9327, 1.0577],
  "doc": [0.9135, 1.0096],
  "doc.badge.plus": [1.0577, 1.0962],
  "doc.fill": [0.9135, 1.0096],
  "doc.on.clipboard": [1.0865, 1.2596],
  "doc.on.doc": [1.0865, 1.2596],
  "doc.questionmark": [0.9135, 1.0096],
  "doc.text": [0.9135, 1.0096],
  "doc.text.fill": [0.9135, 1.0096],
  "ellipsis": [0.9423, 0.2115],
  "ellipsis.circle": [1.0192, 1.0192],
  "envelope.badge": [1.3942, 0.9519],
  "envelope.fill": [1.2692, 0.875],
  "envelope.open": [1.2692, 1.0769],
  "exclamationmark.triangle.fill": [1.0385, 0.9519],
  "eye": [1.2885, 0.8558],
  "flag.fill": [0.8942, 0.9808],
  "folder": [1.1923, 0.8654],
  "folder.badge.plus": [1.3942, 0.9423],
  "folder.fill": [1.1923, 0.8654],
  "forward.end": [0.8365, 0.7981],
  "gearshape": [1.0192, 1.0192],
  "gearshape.2.fill": [1.3077, 1.0962],
  "gearshape.fill": [1.0577, 1.0577],
  "globe": [1.0192, 1.0192],
  "hammer": [1.2212, 1.2115],
  "hourglass": [0.6538, 0.8654],
  "info.circle": [1.0192, 1.0192],
  "info.circle.fill": [1.0192, 1.0192],
  "iphone": [0.6442, 1.0962],
  "key": [0.7308, 1.2404],
  "key.fill": [0.7115, 1.1635],
  "keyboard": [1.3173, 0.8077],
  "ladybug": [1.1442, 1.1827],
  "link": [1.0673, 1.0673],
  "list.bullet": [1.0865, 0.7019],
  "lock.fill": [0.7596, 0.9327],
  "lock.open": [1.0769, 0.9327],
  "magnifyingglass": [0.9231, 0.9808],
  "mic.fill": [0.8365, 1.0962],
  "network": [1.0192, 1.0192],
  "paperclip": [0.9712, 1.0288],
  "pause.fill": [0.7115, 0.8558],
  "pencil": [0.8462, 0.8462],
  "person.2": [1.375, 0.875],
  "person.2.fill": [1.4038, 0.8942],
  "person.crop.circle": [1.0192, 1.0192],
  "person.fill": [0.8365, 0.8942],
  "photo": [1.2212, 0.8654],
  "photo.on.rectangle": [1.3077, 1.0385],
  "play.fill": [0.8462, 0.875],
  "plus": [0.8846, 0.8269],
  "plus.forwardslash.minus": [1, 0.9327],
  "puzzlepiece.extension": [1.2212, 0.9712],
  "puzzlepiece.extension.fill": [1.1827, 0.9712],
  "questionmark.bubble.fill": [1.1731, 1.0481],
  "rectangle.3.group": [1.4712, 0.9423],
  "rectangle.3.group.fill": [1.4519, 0.9423],
  "rectangle.portrait.and.arrow.right": [1.2404, 1.0096],
  "rectangle.split.2x1": [1.2212, 0.8654],
  "return": [1.1442, 0.9423],
  "server.rack": [1.2212, 0.8654],
  "shippingbox": [1.0673, 1.0865],
  "shippingbox.fill": [1.0673, 1.0192],
  "sidebar.left": [1.2212, 0.8654],
  "sidebar.right": [1.2212, 0.8654],
  "slider.horizontal.3": [1.0865, 0.875],
  "sparkles": [0.9327, 1.1346],
  "speaker.wave.2": [1.1635, 0.8846],
  "square": [0.9231, 0.8654],
  "square.and.arrow.down": [0.9615, 1.0673],
  "square.and.arrow.up": [0.9615, 1.1346],
  "square.and.pencil": [0.9231, 0.9327],
  "square.grid.2x2": [0.9231, 0.8654],
  "square.on.square": [1.0769, 1.0096],
  "square.stack.3d.up": [0.9712, 1.125],
  "stop.fill": [0.8846, 0.8269],
  "terminal.fill": [1.2212, 0.8654],
  "text.bubble": [1.1731, 1.0481],
  "trash": [0.9808, 1.1154],
  "tray": [1.2308, 0.875],
  "waveform": [1.0096, 1.0577],
  "wifi": [1.0673, 0.7788],
  "wifi.slash": [1.0673, 0.9423],
  "xmark": [0.875, 0.8077]
};

/* Renders an SF Symbol mask at the same optical ink size as macOS SwiftUI
   Image(systemName:).font(.system(size: size, weight: .semibold)). Ratios are
   the symbol's ink bounds at pointSize 13 divided by 13. */
function icon(name, size = 16) {
  const symbol = SF_ICON_MAP[name] || SF_ICON_MAP.sparkles;
  const ratio = SF_ICON_RATIO[symbol] || [1, 1];
  const base = Number(size) || 16;
  const width = Math.max(1, Math.round(base * ratio[0] * 100) / 100);
  const height = Math.max(1, Math.round(base * ratio[1] * 100) / 100);
  return `<span class="sf-icon" style="width:${width}px;height:${height}px;--sf:url('../../assets/sf/${symbol}.png')" aria-hidden="true"></span>`;
}

function esc(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function escAttr(value) {
  return esc(value).replace(/`/g, '&#96;');
}

function formatBytes(value) {
  const n = Number(value) || 0;
  if (n < 1024) return `${n} Б`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} КБ`;
  if (n < 1024 * 1024 * 1024) return `${(n / 1024 / 1024).toFixed(1)} МБ`;
  return `${(n / 1024 / 1024 / 1024).toFixed(2)} ГБ`;
}

function formatTime(iso) {
  try {
    return new Date(iso || Date.now()).toLocaleTimeString('ru-RU', { hour: '2-digit', minute: '2-digit' });
  } catch { return ''; }
}

function relativeTime(iso) {
  try {
    const date = new Date(iso);
    const diff = Date.now() - date.getTime();
    if (!Number.isFinite(diff)) return '';
    if (diff < 60000) return 'сейчас';
    if (diff < 3600000) return `${Math.floor(diff / 60000)} мин`;
    if (diff < 86400000) return `${Math.floor(diff / 3600000)} ч`;
    return date.toLocaleDateString('ru-RU', { day: 'numeric', month: 'short' });
  } catch { return ''; }
}

function modelTitle(modelID, providerID) {
  const data = state.data;
  if (!data) return modelID || '';
  if (!providerID) {
    const models = (state.runtime && state.runtime.models) || [];
    const found = models.find((m) => m.id === modelID) || (data.config.providers || []).flatMap((p) => (p.models || []).map((id) => ({ id }))).find((m) => m.id === modelID);
    return found && found.title ? found.title : (modelID || 'Модель');
  }
  const provider = (data.config.providers || []).find((p) => p.id === providerID);
  return (provider ? provider.name + ' · ' : '') + (modelID || 'модель');
}

/* ---------------------------- Markdown ---------------------------- */

const CODE_KEYWORDS = {
  js: ['function','const','let','var','return','if','else','for','while','class','import','export','from','default','new','async','await','try','catch','finally','throw','typeof','instanceof','in','of','switch','case','break','continue','extends','super','this','null','undefined','true','false','yield','delete','void'],
  ts: ['function','const','let','var','return','if','else','for','while','class','import','export','from','default','new','async','await','try','catch','finally','throw','typeof','interface','type','enum','implements','extends','readonly','public','private','protected','as','null','undefined','true','false'],
  py: ['def','class','import','from','return','if','elif','else','for','while','try','except','finally','with','as','lambda','None','True','False','pass','raise','yield','async','await','and','or','not','in','is','global','nonlocal','assert','break','continue'],
  swift: ['let','var','func','struct','enum','class','if','else','for','while','return','guard','import','private','public','internal','static','final','extension','init','self','throw','throws','try','await','async','case','switch','default','nil','true','false','protocol','where','in','defer','some','any'],
  sh: ['if','then','else','elif','fi','for','in','do','done','while','case','esac','function','return','export','local','echo','exit','set','readonly','true','false'],
  json: ['true','false','null'],
  css: []
};
const CODE_LANG_ALIASES = { javascript: 'js', jsx: 'js', typescript: 'ts', tsx: 'ts', python: 'py', bash: 'sh', zsh: 'sh', shell: 'sh', jsonc: 'json', html: 'html', xml: 'html', markdown: 'md' };

function codeLanguage(lang) {
  const key = String(lang || '').trim().toLowerCase().split(/\s+/)[0];
  const normalized = CODE_LANG_ALIASES[key] || key;
  return CODE_KEYWORDS[normalized] ? normalized : 'plain';
}

function highlightCode(code, lang) {
  const language = codeLanguage(lang);
  if (language === 'plain' || language === 'md') return esc(code);
  const keywords = new Set(CODE_KEYWORDS[language] || []);
  const pattern = language === 'sh'
    ? /(#[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|\b\d+(?:\.\d+)?\b|\b[A-Za-z_$][\w$]*\b)/g
    : /(\/\/[^\n]*|\/\*[\s\S]*?\*\/|#[^\n]*|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`|\b\d+(?:\.\d+)?\b|\b[A-Za-z_$][\w$]*\b)/g;
  let out = '';
  let last = 0;
  let match;
  while ((match = pattern.exec(code))) {
    out += esc(code.slice(last, match.index));
    const token = match[0];
    let cls = '';
    if (/^(\/\/|#|\/\*)/.test(token)) cls = 'tok-comment';
    else if (/^["'`]/.test(token)) cls = 'tok-string';
    else if (/^\d/.test(token)) cls = 'tok-number';
    else if (keywords.has(token)) cls = 'tok-key';
    else if (/^(true|false|null|undefined|nil|None|True|False)$/.test(token)) cls = 'tok-const';
    else if (/^[A-Z]/.test(token)) cls = 'tok-type';
    out += cls ? `<span class="${cls}">${esc(token)}</span>` : esc(token);
    last = match.index + token.length;
  }
  out += esc(code.slice(last));
  return out;
}

function renderInlineMarkdownWithLinks(text, allowFileLinks = false) {
  const source = String(text ?? '');
  const codeSpans = [];
  let working = '';
  let lastIndex = 0;
  const codeRe = /`([^`\n]+)`/g;
  let match;
  while ((match = codeRe.exec(source))) {
    working += esc(source.slice(lastIndex, match.index)) + `\u0000CODE${codeSpans.length}\u0000`;
    codeSpans.push(`<code>${esc(match[1])}</code>`);
    lastIndex = match.index + match[0].length;
  }
  working += esc(source.slice(lastIndex));
  working = working.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
  working = working.replace(/__([^_]+)__/g, '<strong>$1</strong>');
  working = working.replace(/(^|[^*])\*([^*\n]+)\*/g, '$1<em>$2</em>');
  working = working.replace(/~~([^~]+)~~/g, '<del>$1</del>');
  working = working.replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (whole, label, href) => {
    if (/^https?:\/\//i.test(href)) return `<a href="${href}" data-external="${href}">${label}</a>`;
    if (/^[a-z][a-z0-9+.-]*:/i.test(href)) return `<a href="${href}" data-external="${href}">${label}</a>`;
    if (allowFileLinks) return `<a href="#" data-action="open-doc" data-path="${href}">${label}</a>`;
    return whole;
  });
  return working.replace(/\u0000CODE(\d+)\u0000/g, (_, index) => codeSpans[Number(index)] || '');
}

function renderInlineMarkdown(text) {
  return renderInlineMarkdownWithLinks(text, false);
}

function renderMarkdown(raw) {
  const text = String(raw || '').replace(/\r\n/g, '\n');
  if (!text) return '';
  const lines = text.split('\n');
  const html = [];
  let i = 0;
  let paragraph = [];
  let listType = null;
  const flushParagraph = () => {
    if (!paragraph.length) return;
    html.push('<p>' + paragraph.map(renderInlineMarkdown).join('<br>') + '</p>');
    paragraph = [];
  };
  const closeList = () => {
    if (listType) { html.push(listType === 'ol' ? '</ol>' : '</ul>'); listType = null; }
  };
  while (i < lines.length) {
    const line = lines[i];
    if (line.test && false) { /* noop */ }
    if (/^```/.test(line)) {
      flushParagraph(); closeList();
      const lang = line.slice(3).trim();
      const code = [];
      i++;
      while (i < lines.length && !/^```/.test(lines[i])) { code.push(lines[i]); i++; }
      i++;
      const codeText = code.join('\n');
      html.push(`<div class="code-block"><div class="code-head"><span class="code-lang">${esc(lang || 'код')}</span><button class="mini-btn" data-action="copy-code" title="Копировать код" aria-label="Копировать код">${icon('copy', 11)}</button></div><pre><code${lang ? ` data-lang="${escAttr(lang)}"` : ''}>${highlightCode(codeText, lang)}</code></pre></div>`);
      continue;
    }
    if (/^\s*$/.test(line)) { flushParagraph(); closeList(); i++; continue; }
    const heading = line.match(/^(#{1,4})\s+(.+)$/);
    if (heading) {
      flushParagraph(); closeList();
      const level = Math.min(3, heading[1].length);
      html.push(`<h${level}>${renderInlineMarkdown(heading[2])}</h${level}>`);
      i++; continue;
    }
    if (/^\s*(---+|\*\*\*+|___+)\s*$/.test(line)) {
      flushParagraph(); closeList(); html.push('<hr>'); i++; continue;
    }
    if (/^\s*>\s?/.test(line)) {
      flushParagraph(); closeList();
      const quote = [];
      while (i < lines.length && /^\s*>\s?/.test(lines[i])) { quote.push(lines[i].replace(/^\s*>\s?/, '')); i++; }
      html.push('<blockquote>' + quote.map(renderInlineMarkdown).join('<br>') + '</blockquote>');
      continue;
    }
    const ul = line.match(/^\s*[-*+]\s+(.+)$/);
    const ol = line.match(/^\s*\d+[.)]\s+(.+)$/);
    if (ul || ol) {
      flushParagraph();
      const type = ol ? 'ol' : 'ul';
      if (listType !== type) { closeList(); html.push(type === 'ol' ? '<ol>' : '<ul>'); listType = type; }
      html.push('<li>' + renderInlineMarkdown((ul || ol)[1]) + '</li>');
      i++; continue;
    }
    if (/^\s*\|/.test(line)) {
      const next = lines[i + 1] || '';
      if (/^\s*\|?\s*:?-+:?\s*\|/.test(next)) {
        flushParagraph(); closeList();
        const splitRow = (row) => row.trim().replace(/^\||\|$/g, '').split('|').map((c) => c.trim());
        const headers = splitRow(line);
        i += 2;
        const rows = [];
        while (i < lines.length && /^\s*\|/.test(lines[i])) { rows.push(splitRow(lines[i])); i++; }
        html.push('<table><thead><tr>' + headers.map((h) => `<th>${renderInlineMarkdown(h)}</th>`).join('') + '</tr></thead><tbody>' +
          rows.map((r) => '<tr>' + r.map((c) => `<td>${renderInlineMarkdown(c)}</td>`).join('') + '</tr>').join('') + '</tbody></table>');
        continue;
      }
    }
    paragraph.push(line);
    i++;
  }
  flushParagraph(); closeList();
  return html.join('');
}

/* ---------------------------- State ---------------------------- */

const state = { data: null, runtime: null };
const ui = {
  rightPanel: null,
  settingsOpen: false,
  settingsTab: 'general',
  search: '',
  sidebarVisible: true,
  archiveOpen: false,
  plusOpen: false,
  plusPos: null,
  modelPickerOpen: false,
  modelPickerLoading: false,
  modelPickerMelon: null,
  modelPickerProvider: null,
  modelPickerProviders: {},
  accessOpen: false,
  accessPos: null,
  question: null,
  questionSelections: {},
  attachments: [],
  composerDraft: '',
  streamRenderScheduled: false,
  expandedReasoning: new Set(),
  files: { path: '', entries: [], file: null, loading: false, error: '' },
  browserURL: '',
  changes: null,
  changesLoading: false,
  terminal: { id: null, output: '', loading: false },
  jobs: [],
  agents: [],
  connectionMessage: null,
  connectionOK: null,
  updatePhase: { state: 'idle' },
  contextMenu: null,
  modal: null,
  providerEditor: null,
  providerFetch: null,
  mcpEditor: null,
  accountAuth: { email: '', code: '', step: 'email', challengeID: null, flowToken: null, loading: false, message: '', error: '' },
  mcpPresets: [],
  skills: [],
  lastSelectedThread: null,
  appInfo: null,
  localAnswers: {},
  aboutOpen: false,
  commandPaletteOpen: false,
  commandQuery: '',
  onboardingDismissed: false,
  lastRejection: null,
  chatScroll: { threadID: null, top: 0 },
  streamRenderTimer: null,
  streamLastRender: 0,
  stateRenderFrame: null,
  stateRenderPending: null,
  searchProject: '',
  searchDate: 'all',
  chatFind: { open: false, query: '', index: 0, total: 0 },
  fileFind: { open: false, query: '', index: 0, total: 0 },
  agentProgress: null,
  agentRunStartedAt: 0,
  overlayDraftValues: {}
};

function currentThread() {
  if (!state.data) return null;
  const id = state.data.selectedThreadID;
  return id ? state.data.threads.find((t) => t.id === id) || null : null;
}

function selectedProject() {
  const id = state.data && state.data.selectedProjectID;
  return id ? state.data.projects.find((p) => p.id === id) || null : null;
}

function isAgentRunning(threadID) {
  const ids = (state.runtime && state.runtime.runningThreadIDs) || [];
  return ids.includes(threadID || (state.data && state.data.selectedThreadID));
}

function applyState(next) {
  if (!next) return;
  const previousThread = state.data ? state.data.selectedThreadID : null;
  state.data = next;
  state.runtime = next.runtime || {};
  ui.updatePhase = state.runtime.update || { state: 'idle' };
  ui.mcpPresets = state.runtime.mcpPresets || [];
  ui.skills = state.runtime.skills || [];
  ui.jobs = state.runtime.jobs || [];
  if (previousThread !== next.selectedThreadID) {
    ui.rightPanel = ui.rightPanel || null;
    const thread = currentThread();
    ui.composerDraft = thread ? (thread.draft || '') : '';
    ui.attachments = thread && Array.isArray(thread.draftAttachments) ? thread.draftAttachments.map((a) => ({ ...a })) : [];
    syncComposerValue();
  } else if (!next.selectedThreadID) {
    ui.composerDraft = ui.composerDraft || '';
  }
}

function syncComposerValue() {
  const input = document.getElementById('composerInput');
  if (input && input.value !== ui.composerDraft && document.activeElement !== input) {
    input.value = ui.composerDraft;
    autoResizeComposer();
  }
}

function showToast(text, kind = '') {
  const host = document.getElementById('toastHost');
  if (!host) return;
  const el = document.createElement('div');
  el.className = 'toast ' + kind;
  el.innerHTML = `${icon(kind === 'success' ? 'check' : (kind === 'error' ? 'alert' : 'sparkles'), 12)}<span>${esc(text)}</span>`;
  host.appendChild(el);
  setTimeout(() => { el.style.opacity = '0'; el.style.transition = 'opacity .25s'; }, 2800);
  setTimeout(() => el.remove(), 3200);
}

async function copyText(text, successMessage = 'Скопировано') {
  try {
    await navigator.clipboard.writeText(String(text ?? ''));
  } catch {
    const ta = document.createElement('textarea');
    ta.value = String(text ?? '');
    document.body.appendChild(ta);
    ta.select();
    document.execCommand('copy');
    ta.remove();
  }
  if (successMessage) showToast(successMessage, 'success');
}

/* ---------------------------- Rendering: shell ---------------------------- */

function renderRail() {
  const el = document.getElementById('rail');
  if (!el) return;
  const runtime = state.runtime || {};
  const unreadTotal = ((state.data && state.data.threads) || []).reduce((sum, thread) => sum + threadUnreadCount(thread), 0);
  const paneActive = (panel) => (panel === 'chat' ? !ui.rightPanel : ui.rightPanel === panel);
  const railPanes = [
    ['chat', 'chat', 'Чат (⌘1)'],
    ['files', 'files', 'Файлы проекта (⌘2)'],
    ['browser', 'browser', 'Браузер (⌘3)'],
    ['changes', 'changes', 'Изменения (⌘4)'],
    ['terminal', 'terminal', 'Терминал (⌘5)']
  ];
  el.innerHTML = `
    <button class="rail-btn primary" data-action="new-chat" title="Новый чат (Ctrl/Cmd+N)" aria-label="Новый чат">${icon('pencil', 12.5)}</button>
    <div class="rail-group">
      ${railPanes.map(([panel, ico, title]) => `<button class="rail-btn ${paneActive(panel) ? 'active' : ''}" data-action="open-panel" data-panel="${panel}" title="${title}" aria-label="${escAttr(title)}">${icon(ico, 13)}${panel === 'chat' && unreadTotal ? `<span class="unread-badge">${unreadTotal > 9 ? '9+' : unreadTotal}</span>` : ''}</button>`).join('')}
    </div>
    <div class="rail-spacer"></div>
    <div class="rail-bottom">
      ${runtime.hasAvailableUpdate ? `<button class="rail-btn update-btn pulse" data-action="open-settings" title="Обновить Melon Harness до ${esc(runtime.availableUpdateVersion || 'новой версии')}" aria-label="Обновить приложение">${icon('update', 12)}</button>` : ''}
      <button class="rail-btn" data-action="open-settings" title="Настройки (Ctrl/Cmd+,)" aria-label="Настройки">${icon('settings', 12)}</button>
    </div>
  `;
}

function threadUnreadCount(thread) {
  if (!thread) return 0;
  if (thread.markedUnread) return 1;
  if (thread.id === (state.data && state.data.selectedThreadID)) return 0;
  const lastRead = thread.lastReadAt ? new Date(thread.lastReadAt).getTime() : 0;
  return (thread.messages || []).filter((m) => m.role === 'assistant' && m.finishedAt && new Date(m.finishedAt).getTime() > lastRead).length;
}

function highlightText(text, query) {
  const raw = String(text ?? '');
  if (!query) return esc(raw);
  const lower = raw.toLowerCase();
  let out = '';
  let last = 0;
  let index = lower.indexOf(query);
  while (index !== -1) {
    out += esc(raw.slice(last, index)) + '<mark class="search-hit">' + esc(raw.slice(index, index + query.length)) + '</mark>';
    last = index + query.length;
    index = lower.indexOf(query, last);
  }
  return out + esc(raw.slice(last));
}

function threadMessageMatches(thread, query) {
  if (!query) return { count: 0, snippet: '' };
  let count = 0;
  let snippet = '';
  for (const message of thread.messages || []) {
    if (message.role !== 'user' && message.role !== 'assistant') continue;
    const text = String(message.text || '');
    const lower = text.toLowerCase();
    let index = lower.indexOf(query);
    while (index !== -1) {
      count++;
      if (!snippet) {
        const from = Math.max(0, index - 32);
        const to = Math.min(text.length, index + query.length + 64);
        snippet = (from > 0 ? '…' : '') + text.slice(from, to).replace(/\s+/g, ' ') + (to < text.length ? '…' : '');
      }
      index = lower.indexOf(query, index + query.length);
    }
  }
  return { count, snippet };
}

function renderSidebar() {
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
  const greeting = dayGreeting();
  const query = String(ui.search || '').trim().toLowerCase();
  const projects = data.projects || [];
  const projectById = new Map(projects.map((p) => [p.id, p]));
  const cutoff = ui.searchDate === '7d' ? Date.now() - 7 * 86400000
    : (ui.searchDate === '30d' ? Date.now() - 30 * 86400000 : 0);
  let remainingMessageMatches = 200;
  let messageMatchLimitHit = false;
  const matchesFilters = (thread) => {
    if (ui.searchProject && thread.projectID !== ui.searchProject) return false;
    if (cutoff && new Date(thread.updatedAt || 0).getTime() < cutoff) return false;
    return true;
  };
  const projectName = (thread) => {
    if (!thread.projectID) return '';
    const p = projectById.get(thread.projectID);
    return p ? p.name : '';
  };
  const threadMatchesQuery = (thread, projectNameText = '') => {
    if (!query) return true;
    if (String(thread.title || '').toLowerCase().includes(query)) return true;
    if (projectNameText && projectNameText.toLowerCase().includes(query)) return true;
    return threadMessageMatches(thread, query).count > 0;
  };
  const visibleThreads = (data.threads || []).filter((thread) => {
    if (!matchesFilters(thread)) return false;
    if (!query) return true;
    const pname = projectName(thread);
    const titleMatch = String(thread.title || '').toLowerCase().includes(query) || pname.toLowerCase().includes(query);
    const match = threadMessageMatches(thread, query);
    if (match.count > 0 && remainingMessageMatches <= 0) { messageMatchLimitHit = true; return titleMatch; }
    if (match.count > 0) remainingMessageMatches = Math.max(0, remainingMessageMatches - match.count);
    return titleMatch || match.count > 0;
  });
  const activeThreads = visibleThreads.filter((t) => !t.archived).sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
  const archivedThreads = visibleThreads.filter((t) => t.archived).sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
  const selectedThread = data.selectedThreadID ? (data.threads || []).find((t) => t.id === data.selectedThreadID) : null;
  const effectiveSelectedProject = data.selectedProjectID || (selectedThread && selectedThread.projectID) || null;

  const renderThreadRow = (thread, options = {}) => {
    const nested = !!options.nested;
    const archived = !!options.archived;
    const selected = data.selectedThreadID === thread.id;
    const pname = projectName(thread);
    const searchMatch = query ? threadMessageMatches(thread, query) : { count: 0, snippet: '' };
    const running = isAgentRunning(thread.id);
    const preview = searchMatch.snippet ? `Найдено: ${highlightText(searchMatch.snippet, query)}${searchMatch.count > 1 ? ` <span class="search-count">ещё ${searchMatch.count - 1} совп.</span>` : ''}` : '';
    return `
      <div class="thread-row ${nested ? 'nested' : ''} ${archived ? 'archived' : ''} ${selected ? 'selected' : ''} ${running ? 'thinking' : ''}" role="button" tabindex="0" aria-current="${selected ? 'true' : 'false'}" data-action="thread-select" data-id="${escAttr(thread.id)}" data-thread-menu="${escAttr(thread.id)}" title="${escAttr(pname ? thread.title + ' · ' + pname : thread.title)}">
        ${archived ? `<span class="row-ico">${icon('history', 10)}</span>` : ''}
        <div class="row-main">
          <div class="row-title">${highlightText(thread.title, query)}</div>
          ${preview ? `<div class="row-sub">${preview}</div>` : ''}
        </div>
        ${pname && thread.projectID !== effectiveSelectedProject ? `<span class="row-sub row-project">${esc(pname)}</span>` : ''}
        ${running ? `<span class="row-ico" title="Агент работает в этом чате">${icon('sparkles', 9)}</span>` : ''}
        <span class="row-sub row-time">${esc(shortRelativeDate(thread.updatedAt))}</span>
      </div>`;
  };

  const projectRows = projects.filter((p) => !query || p.name.toLowerCase().includes(query) || p.path.toLowerCase().includes(query) || (data.threads || []).some((t) => t.projectID === p.id && threadMatchesQuery(t, p.name))).map((p) => {
    const selected = effectiveSelectedProject === p.id;
    const projectThreads = (data.threads || [])
      .filter((t) => t.projectID === p.id && !t.archived && matchesFilters(t) && threadMatchesQuery(t, p.name))
      .sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
    const expanded = selected || (!!query && projectThreads.length > 0);
    return `
      <div class="project-block">
        <div class="project-row ${selected ? 'selected' : ''}" role="button" tabindex="0" aria-current="${selected ? 'true' : 'false'}" data-action="project-select" data-id="${escAttr(p.id)}" title="${escAttr(p.name + ' · ' + p.path)}">
          <span class="project-tile">${icon('folder', 11.5)}</span>
          <div class="row-main"><div class="row-title">${highlightText(p.name, query)}</div></div>
          <button class="row-action" data-action="project-new-chat" data-id="${escAttr(p.id)}" title="Новый чат в проекте «${escAttr(p.name)}»" aria-label="Новый чат в проекте">${icon('pencil', 10)}</button>
          <button class="row-action danger" data-action="project-remove" data-id="${escAttr(p.id)}" title="Убрать из списка" aria-label="Убрать проект">${icon('trash', 10)}</button>
          <span class="row-ico" style="color:var(--tertiary)">${icon(expanded ? 'chevronDown' : 'chevronRight', 8)}</span>
        </div>
        ${expanded && projectThreads.length ? `<div class="thread-list">${projectThreads.map((t) => renderThreadRow(t, { nested: true })).join('')}</div>` : ''}
      </div>`;
  }).join('');

  const defaultThreads = activeThreads.filter((t) => !t.projectID);
  const threadRows = defaultThreads.map((thread) => renderThreadRow(thread, {})).join('');

  const messageResults = [];
  if (query) {
    for (const thread of visibleThreads) {
      const match = threadMessageMatches(thread, query);
      if (!match.count || !match.snippet) continue;
      messageResults.push({ thread, snippet: match.snippet });
      if (messageResults.length >= 20) break;
    }
  }
  const messageRows = messageResults.map(({ thread, snippet }) => `
    <button class="message-result-card" data-action="thread-select" data-id="${escAttr(thread.id)}" title="${escAttr(snippet)}">
      <span class="message-result-head">
        ${icon('message', 9.5)}
        <span class="message-result-title">${highlightText(thread.title, query)}</span>
        <span class="message-result-date">${esc(shortRelativeDate(thread.updatedAt))}</span>
      </span>
      <span class="message-result-snippet">${highlightText(snippet, query)}</span>
    </button>`).join('');

  const archiveRows = archivedThreads.map((thread) => renderThreadRow(thread, { archived: true })).join('');
  const projectOptions = projects.map((p) => `<option value="${escAttr(p.id)}" ${ui.searchProject === p.id ? 'selected' : ''}>${esc(p.name)}</option>`).join('');
  el.innerHTML = `
    <div class="profile-header">
      <div class="profile-top" title="${escAttr(limitHelp)}">
        <img class="profile-slice" src="../../assets/melon.svg" alt="">
        <span class="profile-limit" aria-label="Дневной лимит Free-моделей" aria-valuetext="${escAttr(limitLabel)}">${esc(limitLabel)}</span>
      </div>
      <div class="profile-name-block">
        <div class="profile-greeting">${esc(greeting)}</div>
        <div class="profile-name" title="${escAttr(displayName)}">${esc(displayName)}</div>
      </div>
    </div>
    <div class="panel-divider"></div>
    <div class="sidebar-scroll">
      <div class="side-search">
        ${icon('search', 10)}
        <input id="sidebarSearch" value="${escAttr(ui.search)}" placeholder="Поиск чатов и проектов" autocomplete="off" aria-label="Поиск чатов и проектов">
        ${ui.search ? `<button class="side-search-clear" data-action="sidebar-search-clear" title="Очистить поиск" aria-label="Очистить поиск">${icon('x', 11)}</button>` : ''}
      </div>
      <div class="side-filters">
        <select id="sidebarProjectFilter" aria-label="Фильтр по проекту"><option value="">Все проекты</option>${projectOptions}</select>
        <select id="sidebarDateFilter" aria-label="Фильтр по дате">
          <option value="all" ${ui.searchDate === 'all' ? 'selected' : ''}>За всё время</option>
          <option value="7d" ${ui.searchDate === '7d' ? 'selected' : ''}>7 дней</option>
          <option value="30d" ${ui.searchDate === '30d' ? 'selected' : ''}>30 дней</option>
        </select>
      </div>
      <div class="side-section">
        <div class="side-section-head">
          ПРОЕКТЫ
          <span class="spacer"></span>
          <button class="icon-btn-mini" data-action="project-add" title="Открыть папку проекта…" aria-label="Открыть папку проекта">${icon('folderPlus', 9.5)}</button>
        </div>
        ${projectRows || `<div class="side-empty">${query ? `Проекты и чаты по запросу «${esc(ui.search)}» не найдены.` : 'Откройте папку проекта — агент получит доступ к файлам, терминалу и изменениям.'}</div>`}
      </div>
      <div class="side-section">
        <div class="side-section-head">
          ЧАТЫ ${defaultThreads.length || messageMatchLimitHit ? `<span class="count">${defaultThreads.length}${messageMatchLimitHit ? '+' : ''}</span>` : ''}
          <span class="spacer"></span>
          <button class="icon-btn-mini" data-action="new-chat" title="Новый чат (Ctrl/Cmd+N)" aria-label="Новый чат">${icon('pencil', 9.5)}</button>
        </div>
        ${threadRows ? `<div class="thread-list">${threadRows}</div>` : `<div class="side-empty">${query ? `Чаты по запросу «${esc(ui.search)}» не найдены.` : 'Пока нет чатов. Начните новый — он появится здесь и сохранится на этом Mac.'}</div>`}
      </div>
      ${messageRows ? `
      <div class="side-section">
        <div class="side-section-head">СООБЩЕНИЯ <span class="count">${messageResults.length}</span><span class="spacer"></span><span class="row-ico">${icon('search', 9.5)}</span></div>
        <div class="thread-list">${messageRows}</div>
      </div>` : ''}
      ${archivedThreads.length ? `
      <div class="side-section">
        <button class="archive-toggle" data-action="toggle-archive" aria-expanded="${ui.archiveOpen ? 'true' : 'false'}">
          ${icon(ui.archiveOpen ? 'chevronDown' : 'chevronRight', 8)} АРХИВ <span class="count">${archivedThreads.length}</span>
        </button>
        ${ui.archiveOpen ? `<div class="thread-list">${archiveRows}</div>` : ''}
      </div>` : ''}
    </div>
  `;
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

function apiStatus() {
  const data = state.data;
  if (!data) return { text: 'API', cls: '' };
  const account = data.account || {};
  if (ui.connectionMessage) return { text: ui.connectionMessage, cls: ui.connectionOK ? 'ok' : 'bad' };
  if (account.signedIn) return { text: 'Аккаунт', cls: 'ok' };
  if (data.config.apiKey && data.config.apiKey.trim()) return { text: 'API', cls: 'ok' };
  return { text: 'Нет ключа', cls: 'warn' };
}

function topbarHTML() {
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
  const sessionActive = ui.rightPanel === 'session';
  const projectName = project ? project.name : 'Рабочая область';
  const threadTitle = thread ? thread.title : 'Новый чат';
  const runningThread = (data.threads || []).find((t) => isAgentRunning(t.id) && t.id !== (data.selectedThreadID || null));
  const projectTip = `${projectName} · ${workspace.replace(/^\/home\/[^/]+/, '~').replace(/^\/Users\/[^/]+/, '~')}`;
  return `
    <button class="topbar-icon" data-action="toggle-sidebar" title="${ui.sidebarVisible === false ? 'Показать проекты и чаты (Ctrl/Cmd+0)' : 'Скрыть проекты и чаты (Ctrl/Cmd+0)'}" aria-label="${ui.sidebarVisible === false ? 'Показать проекты и чаты' : 'Скрыть проекты и чаты'}">${icon('sidebarLeft', 13)}</button>
    <button class="topbar-breadcrumb" data-action="project-add" title="${escAttr(projectTip)} · нажмите, чтобы открыть проект">
      <span class="topbar-folder-tile">${icon('folder', 10.5)}</span>
      <span class="topbar-project">${esc(projectName)}</span>
      <span class="topbar-chevron">${icon('chevronRight', 8.5)}</span>
      <span class="topbar-thread">${esc(threadTitle)}${thread && thread.sideParentID ? ' · боковой' : ''}</span>
      <span class="topbar-chevron">${icon('chevronDown', 8)}</span>
    </button>
    ${readOnly ? `<span class="badge warn readonly-badge" title="Режим только чтения: агент не меняет файлы">${icon('eye', 10)} Только чтение</span>` : ''}
    <button class="topbar-counter" data-action="open-subagents" title="Субагенты: ${agents.length} · нажмите, чтобы открыть список">${icon('people', 10.5)}<span>Субагенты ${agents.length}</span></button>
    <button class="topbar-counter" data-action="open-session" title="Фоновые задачи: ${jobs.length} · нажмите, чтобы открыть список">${icon('terminal', 10.5)}<span>Фоновые задачи: ${jobs.length}</span></button>
    ${runningThread ? `<button class="topbar-counter" data-action="thread-select" data-id="${escAttr(runningThread.id)}" title="Агент работает в фоне · «${esc(runningThread.title)}» · нажмите, чтобы открыть чат">${icon('sparkles', 10.5)}<span>Агент · ${esc(String(runningThread.title || 'Агент').slice(0, 18))}</span></button>` : ''}
    <span class="topbar-spacer"></span>
    <span class="topbar-right">
      <button class="topbar-icon ${sessionActive ? 'active' : ''}" data-action="open-session" title="Панель сессии" aria-label="Панель сессии">${icon('panelSession', 13)}</button>
      <button class="topbar-icon" data-action="open-project-details" title="${project ? 'Настройки проекта' : 'Рабочая область'}" aria-label="${project ? 'Настройки проекта' : 'Рабочая область'}">${icon('info', 13)}</button>
      <button class="topbar-icon ${ui.rightPanel ? 'active' : ''}" data-action="toggle-right-panel" title="${ui.rightPanel ? 'Скрыть правую панель (Ctrl/Cmd+Alt+0)' : 'Показать правую панель (Ctrl/Cmd+Alt+0)'}" aria-label="Правая панель">${icon('sidebarRight', 13)}</button>
    </span>`;
}

function renderTopbar() {
  const el = document.getElementById('topbar');
  if (!el) return;
  el.innerHTML = topbarHTML();
}

function activeModelSelection() {
  const data = state.data;
  const thread = currentThread();
  const config = data.config;
  const rawProviderID = (thread && thread.providerID) || config.selectedProviderID || null;
  const provider = rawProviderID ? (config.providers || []).find((p) => p.id === rawProviderID && p.enabled !== false) : null;
  const threadModel = provider && thread && thread.providerID === provider.id
    ? thread.modelID
    : ((!provider && thread && !thread.providerID) ? thread.modelID : null);
  const modelID = threadModel || (provider && provider.selectedModel) || config.selectedModel || '';
  return {
    providerID: provider ? provider.id : null,
    providerName: provider ? provider.name : 'Melon API',
    modelID,
    modelTitle: modelTitle(modelID, provider ? provider.id : null)
  };
}

let agentPhaseTimer = null;

function agentPhaseText() {
  const thread = currentThread();
  if (!thread || !isAgentRunning(thread.id)) return '';
  const lastAssistant = [...(thread.messages || [])].reverse().find((m) => m.role === 'assistant');
  const pendingTool = lastAssistant && (lastAssistant.toolCalls || []).find((c) => c.result == null || c.result === '');
  let phase = '';
  if (pendingTool) phase = `Выполняется инструмент: ${pendingTool.name}…`;
  else if (lastAssistant && lastAssistant.text) phase = 'Печатает ответ…';
  else if (lastAssistant && lastAssistant.reasoning) phase = 'Размышляет…';
  else phase = 'Ожидает ответ модели…';
  const progress = ui.agentProgress;
  const step = progress && progress.maxSteps ? `Шаг ${progress.step} из ${progress.maxSteps} · ` : '';
  const elapsed = ui.agentRunStartedAt ? Math.max(0, Math.round((Date.now() - ui.agentRunStartedAt) / 1000)) : 0;
  const wait = elapsed >= 2 ? ` · ${elapsed} с` : '';
  return step + phase + wait;
}

function updateAgentPhaseOnly() {
  const phaseEl = document.getElementById('agentPhase');
  if (!phaseEl) return;
  const phaseText = agentPhaseText();
  phaseEl.hidden = !phaseText;
  const nextPhase = phaseText ? `${pulsingDotsHTML(22)}<span>${esc(phaseText.replace(/^Шаг (.+?) из (.+?) · /, 'Агент работает: шаг $1 из $2 · '))}</span>` : '';
  if (phaseEl.innerHTML !== nextPhase) {
    phaseEl.innerHTML = nextPhase;
  }
}

function syncAgentPhaseTimer(running) {
  if (running) {
    if (!ui.agentRunStartedAt) ui.agentRunStartedAt = Date.now();
    if (!agentPhaseTimer) agentPhaseTimer = setInterval(updateAgentPhaseOnly, 1000);
  } else {
    ui.agentRunStartedAt = 0;
    if (agentPhaseTimer) { clearInterval(agentPhaseTimer); agentPhaseTimer = null; }
  }
}

function renderComposer() {
  const data = state.data;
  if (!data) return;
  const thread = currentThread();
  const config = data.config;
  const selection = activeModelSelection();
  const running = thread ? isAgentRunning(thread.id) : false;
  const threadProject = thread && thread.projectID ? (data.projects || []).find((p) => p.id === thread.projectID) : null;
  const project = thread ? threadProject : selectedProject();
  const plus = document.getElementById('plusButton');
  if (plus) plus.innerHTML = icon('plus', 11);
  const modelBtn = document.getElementById('modelButton');
  if (modelBtn) {
    modelBtn.innerHTML = `${icon('sparkles', 13.5)}<span>${esc(selection.modelTitle)}</span>${icon('chevronDown', 7.5)}`;
    modelBtn.title = 'Выбрать модель и reasoning effort';
  }
  const accessBtn = document.getElementById('accessButton');
  const modeLabels = {
    readOnly: ['Только чтение', 'eye'],
    workspaceWrite: ['Запись в рабочей области', 'files'],
    fullAccess: ['Полный доступ', 'lock']
  };
  if (accessBtn) {
    const labels = modeLabels[config.accessMode] || modeLabels.workspaceWrite;
    accessBtn.className = 'composer-text-btn' + ((config.accessMode || 'workspaceWrite') === 'readOnly' ? ' warn access-readonly' : '');
    accessBtn.innerHTML = `${icon(labels[1], 9.5)}<span>${esc(labels[0])}</span>${icon('chevronDown', 7.5)}`;
    accessBtn.title = (config.accessMode || 'workspaceWrite') === 'readOnly'
      ? 'Режим доступа: только чтение — агент не меняет файлы'
      : 'Режим доступа инструментов';
    accessBtn.setAttribute('aria-label', 'Доступ агента: ' + labels[0]);
  }
  const limitsBtn = document.getElementById('limitsButton');
  if (limitsBtn) {
    limitsBtn.innerHTML = icon('wave', 12);
    limitsBtn.title = 'Лимиты, Чек Ин и контекст';
  }
  const input = document.getElementById('composerInput');
  if (input) {
    const projectName = project ? project.name : null;
    let placeholder = 'Спросите Melon или опишите задачу…';
    if (running) placeholder = 'Агент работает… Можно подготовить следующее сообщение';
    else if (thread && thread.messages && thread.messages.length) placeholder = 'Продолжите задачу или задайте вопрос…';
    else if (projectName) placeholder = `Что сделать в проекте «${projectName}»?`;
    else placeholder = 'Что сделать в рабочей области?';
    input.placeholder = placeholder;
    if (document.activeElement !== input && input.value !== ui.composerDraft) input.value = ui.composerDraft;
  }
  updateSendButtonOnly();
  const attachRow = document.getElementById('attachmentRow');
  if (attachRow) {
    attachRow.innerHTML = ui.attachments.map((a) => {
      const preview = a.kind === 'image' && (a.dataUrl || a.url)
        ? `<img class="attach-thumb" src="${escAttr(a.dataUrl || a.url)}" alt="">`
        : icon(a.kind === 'image' ? 'image' : (a.kind === 'text' ? 'file' : 'paperclip'), 9.5);
      return `
      <span class="attach-chip">
        ${preview}
        <span title="${escAttr(a.name)}">${esc(a.name)}</span>
        <button data-action="remove-attachment" data-id="${escAttr(a.id)}" title="Убрать вложение" aria-label="Убрать вложение ${escAttr(a.name)}">${icon('x', 7.5)}</button>
      </span>`;
    }).join('');
  }
  syncAgentPhaseTimer(running);
  updateAgentPhaseOnly();
  const warningEl = document.getElementById('contextWarning');
  if (warningEl) {
    const info = (state.runtime && state.runtime.contextInfo) || null;
    const percent = info ? Number(info.percent) || 0 : 0;
    const show = !!(info && percent >= 80 && thread);
    warningEl.hidden = !show;
    warningEl.innerHTML = show
      ? `<span style="display:inline-flex;align-items:center;gap:7px">${icon('alert', 10)} Контекст заполнен на ${percent}%</span><span class="spacer"></span><button class="pill small-pill" data-action="limits-compact">${icon('check', 10)} Сжать</button><button class="pill small-pill" data-action="limits-open">${icon('info', 10)} Подробнее</button>`
      : '';
  }
  const todoStrip = document.getElementById('todoStrip');
  if (todoStrip) {
    const todos = (thread && thread.todos) || [];
    todoStrip.innerHTML = todos.map((t) => {
      const cls = t.status === 'completed' ? 'done' : (t.status === 'in_progress' ? 'progress' : '');
      const ico = t.status === 'completed' ? 'check' : (t.status === 'in_progress' ? 'sparkles' : 'checklist');
      return `<span class="todo-chip ${cls}" title="${escAttr(t.content)}">${icon(ico, 10)}${esc(t.content)}</span>`;
    }).join('');
  }
  renderQuestionCard();
}

function renderQuestionCard() {
  const host = document.getElementById('questionCard');
  if (!host) return;
  if (!ui.question) { host.innerHTML = ''; return; }
  const questions = ui.question.questions || [];
  const blocks = questions.map((q, index) => {
    const qid = q.id || q.question || String(index);
    const options = Array.isArray(q.options) ? q.options : [];
    const selected = ui.questionSelections[qid];
    const optionButtons = options.map((opt, oi) => {
      const label = typeof opt === 'string' ? opt : (opt.label || opt.text || String(opt));
      const desc = typeof opt === 'object' && opt.description ? opt.description : '';
      const active = q.multi_select
        ? Array.isArray(selected) && selected.includes(label)
        : selected === label;
      return `<button class="question-opt ${active ? 'selected' : ''}" data-action="question-option" data-qid="${escAttr(qid)}" data-value="${escAttr(label)}" title="${escAttr(desc)}">${q.multi_select && active ? icon('check', 10) : ''}${esc(label)}</button>`;
    }).join('');
    return `
      <div class="question-item" data-qid="${escAttr(qid)}">
        <div class="question-title">${q.header ? `<span class="badge">${esc(q.header)}</span> ` : ''}${esc(q.question || '')}</div>
        ${optionButtons ? `<div class="question-options">${optionButtons}</div>` : ''}
        <input class="question-input" data-question-input="${escAttr(qid)}" placeholder="Свой ответ…">
      </div>`;
  }).join('');
  host.innerHTML = `
    <div class="question-card">
      ${blocks}
      <div class="question-actions">
        <button class="pill small-pill" data-action="question-skip">Пропустить</button>
        <button class="pill small-pill accent" data-action="question-submit">Ответить</button>
      </div>
    </div>
  `;
}

/* ---------------------------- Rendering: chat ---------------------------- */

function renderHero() {
  const data = state.data || {};
  const config = data.config || {};
  const projects = data.projects || [];
  const project = selectedProject();
  const hasKey = !!(config.apiKey && config.apiKey.trim());
  const showConnect = !hasKey;
  const showOpenProject = !project && !projects.length;
  return `
    <div class="hero">
      <img class="hero-logo" src="../../assets/melon.svg" alt="">
      <div class="hero-brand">Melon Harness</div>
      <h1>Что будем делать?</h1>
      <p>Опишите задачу — агент изучит проект, внесёт правки и проверит результат.</p>
      ${(showConnect || showOpenProject) ? `<div class="hero-actions">
        ${showConnect ? `<button class="pill accent" data-action="hero-connect">${icon('key', 12)} Подключить Melon API</button>` : ''}
        ${showOpenProject ? `<button class="pill" data-action="project-add">${icon('folder', 12)} Открыть папку проекта</button>` : ''}
      </div>` : ''}
      <div class="quick-prompts">
        <button class="pill" data-action="quick-prompt" data-text="Изучи структуру проекта и коротко опиши, как он устроен. Предложи следующий шаг." title="Изучи структуру проекта и коротко опиши, как он устроен. Предложи следующий шаг.">${icon('grid', 11.5)} Изучи проект</button>
        <button class="pill" data-action="quick-prompt" data-text="Проверь проект на явные баги и проблемы. Найди самую важную и исправь её, затем проверь изменение." title="Проверь проект на явные баги и проблемы. Найди самую важную и исправь её, затем проверь изменение.">${icon('bug', 11.5)} Найди баг</button>
        <button class="pill" data-action="quick-prompt" data-text="Добавь тесты для ключевой логики проекта и запусти их. Если тесты уже есть — проверь, чего не хватает." title="Добавь тесты для ключевой логики проекта и запусти их. Если тесты уже есть — проверь, чего не хватает.">${icon('shield', 11.5)} Напиши тесты</button>
        <button class="pill" data-action="quick-prompt" data-text="Собери проект, исправь ошибки сборки и покажи результат." title="Собери проект, исправь ошибки сборки и покажи результат.">${icon('hammer', 11.5)} Собери проект</button>
      </div>
    </div>`;
}

const REASONING_PHRASES = [
  'Размышляет',
  'Нарезает мысли',
  'Слайсит размышления',
  'Выбирает спелый ответ',
  'Считает сахар в идеях',
  'Режет логику на дольки',
  'Охлаждает догадки',
  'Поливает семечки',
  'Солит гипотезы',
  'Дозревает до ответа',
  'Перебирает корки мысли'
];

function reasoningClock(seconds) {
  const safe = Math.max(0, Math.floor(Number(seconds) || 0));
  return String(Math.floor(safe / 60)) + ':' + String(safe % 60).padStart(2, '0');
}

function toolIconName(name) {
  if (name === 'bash' || name === 'pwsh') return 'terminal';
  if (name === 'read' || name === 'read_file' || name === 'edit' || name === 'write' || name === 'apply_patch') return 'file';
  if (name === 'grep' || name === 'glob' || name === 'search_files' || name === 'list_files') return 'search';
  if (name === 'web_search' || name === 'web_fetch') return 'globe';
  if (name === 'read_image' || name === 'present') return 'image';
  if (name === 'mcp_call' || name === 'mcp_list') return 'network';
  return 'sparkles';
}

function renderToolCallHTML(call) {
  const hasResult = call.result != null && call.result !== '';
  let argsPreview = '';
  try {
    const parsed = call.arguments ? JSON.parse(call.arguments) : {};
    argsPreview = Object.entries(parsed).slice(0, 2).map(([k, v]) => `${k}=${typeof v === 'string' ? v : JSON.stringify(v)}`).join(' · ');
  } catch { argsPreview = call.arguments || ''; }
  const stateCls = call.isError ? 'error' : (hasResult ? 'ok' : '');
  const stateText = call.isError ? 'ошибка' : (hasResult ? 'готово' : 'выполняется…');
  let risky = false;
  if (call.name === 'bash' || call.name === 'pwsh') {
    try {
      const parsed = call.arguments ? JSON.parse(call.arguments) : {};
      risky = /(?:^|[;&|\s])(rm|mv|dd|truncate|chmod|chown|kill|pkill|git\s+(?:reset|clean|checkout|rebase))(?=[\s;&|]|$)/i.test(String(parsed.command || ''));
    } catch {}
  }
  return `
    <details class="tool-call">
      <summary>
        <span class="tool-ico">${icon(toolIconName(call.name), 11)}</span>
        <span class="tool-name">${esc(call.name)}</span>
        ${risky ? '<span class="badge warn" title="Разрушительная команда">риск</span>' : ''}
        ${argsPreview ? `<span style="color:var(--tertiary);overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:220px">${esc(argsPreview.slice(0, 80))}</span>` : ''}
        <span class="tool-state ${stateCls}">${stateText}</span>
      </summary>
      ${argsPreview ? `<div class="tool-args">${esc(call.arguments || '')}</div>` : ''}
      ${hasResult ? `<div class="tool-result">${esc(call.result)}</div>` : ''}
      ${call.outputPath ? `<div class="error-actions" style="margin-top:6px"><button class="pill small-pill" data-action="open-full-output" data-path="${escAttr(call.outputPath)}">${icon('external', 11)} Открыть полный вывод</button></div>` : ''}
    </details>`;
}

function messageBodyHTML(message, thread) {
  const streaming = isAgentRunning(thread.id) && thread.messages[thread.messages.length - 1] && thread.messages[thread.messages.length - 1].id === message.id;
  const parts = [];
  const hasReasoning = !!(message.reasoning && String(message.reasoning).trim());
  const hasTools = Array.isArray(message.toolCalls) && message.toolCalls.length > 0;
  const showsReasoning = hasReasoning || hasTools || (streaming && !message.text);
  const started = new Date(message.createdAt || Date.now()).getTime();
  const ended = message.finishedAt ? new Date(message.finishedAt).getTime() : Date.now();
  const seconds = Math.max(0, Math.floor((ended - started) / 1000));
  if (showsReasoning) {
    const phrase = streaming && !message.text
      ? REASONING_PHRASES[Math.floor(seconds / 4) % REASONING_PHRASES.length]
      : 'Размышления';
    const open = streaming && !message.text && !message.isError ? 'open' : '';
    parts.push(`
      <details class="reasoning-box" ${open} data-reasoning="${escAttr(message.id)}">
        <summary>
          <span class="reasoning-glyph">${thinkingGlyph(21)}</span>
          <span>${esc(phrase)}</span>
          ${(streaming || message.finishedAt) ? `<span class="reasoning-time">· ${reasoningClock(seconds)}</span>` : ''}
        </summary>
        ${hasReasoning ? `<div class="reasoning-content">${esc(message.reasoning)}</div>` : ''}
        ${hasTools ? `<div class="tool-list">${message.toolCalls.map((call) => renderToolCallHTML(call)).join('')}</div>` : ''}
      </details>`);
  }
  if (message.text) {
    parts.push(`<div class="markdown">${renderMarkdown(message.text)}${streaming ? '<span class="stream-caret"></span>' : ''}</div>`);
  } else if (streaming && !hasReasoning && !hasTools && !message.isError) {
    parts.push(`<div class="stream-thinking">${pulsingDotsHTML(34)}<span>Агент думает…</span></div>`);
  }
  if (message.isError) {
    const notice = message.errorNotice || message.text || 'Ошибка запроса';
    let heading = 'Ошибка запроса';
    if (notice.startsWith('Приложение было закрыто')) heading = 'Запрос прерван';
    else if (notice.toLowerCase().includes('остановлен') || notice.toLowerCase().includes('остановлено') || notice === 'Пауза') heading = 'Остановлено';
    else if (/таймаут|перестал присылать|соединение|обрыв|вовремя|общий лимит/i.test(notice)) heading = 'Соединение прервано';
    const hasPartial = !!(message.text || message.reasoning) && !(message.toolCalls || []).length;
    parts.push(`
      <div class="error-card">
        <div class="error-title">${esc(heading)}</div>
        <div class="error-text">${esc(notice)}</div>
        <div class="error-actions">
          ${hasPartial ? `<button class="pill small-pill accent" data-action="continue-turn" data-thread="${escAttr(thread.id)}">${icon('play', 11)} Продолжить</button>` : ''}
          <button class="pill small-pill" data-action="retry-turn" data-thread="${escAttr(thread.id)}">${icon('refresh', 11)} Повторить</button>
          <button class="pill small-pill" data-action="copy-diagnostics">${icon('copy', 11)} Диагностика</button>
          <button class="pill small-pill" data-action="open-logs">${icon('file', 11)} Журнал</button>
        </div>
      </div>`);
  }
  const usage = message.usage;
  const footerBits = [];
  if (message.text) {
    footerBits.push(`<button class="mini-btn" data-action="copy-message" data-id="${escAttr(message.id)}" title="Копировать" aria-label="Копировать">${icon('copy', 11)}</button>`);
    footerBits.push(`<button class="mini-btn" data-action="speak-message" data-id="${escAttr(message.id)}" title="Озвучить ответ" aria-label="Озвучить ответ">${icon('speaker', 11)}</button>`);
  }
  if (usage && usage.total) footerBits.push(`<span>${usage.total} токенов</span>`);
  footerBits.push(`<span>${esc(formatTime(message.createdAt))}</span>`);
  const errorOnly = message.isError && !message.text && !message.reasoning && !(message.toolCalls || []).length;
  if (!errorOnly && footerBits.length) parts.push(`<div class="message-footer">${footerBits.join('')}</div>`);
  return parts.join('');
}

function renderMessageHTML(message, thread) {
  if (message.role === 'user') {
    const attachments = Array.isArray(message.attachments) ? message.attachments : [];
    const attach = attachments.length ? `<div class="attachments" style="margin-bottom:7px">${attachments.map((a) => {
      const preview = a.kind === 'image' && (a.url || a.dataUrl)
        ? `<img class="attach-thumb" src="${escAttr(a.url || a.dataUrl)}" alt="">`
        : icon(a.kind === 'image' ? 'image' : 'file', 9.5);
      return `<span class="attach-chip user-attach">${preview}<span>${esc(a.name)}${a.size ? ` · ${formatBytes(a.size)}` : ''}</span></span>`;
    }).join('')}</div>` : '';
    const copyValue = message.text || attachments.map((a) => a.path || '').filter(Boolean).join('\n');
    return `
      <div class="message-row user" data-message-id="${escAttr(message.id)}">
        <div class="user-bubble">${attach}${message.text ? `<div>${esc(message.text)}</div>` : ''}</div>
        <div class="user-meta">
          <span>${esc(formatTime(message.createdAt))}</span>
          <button class="mini-btn" data-action="copy-message" data-id="${escAttr(message.id)}" title="Копировать сообщение" aria-label="Копировать сообщение">${icon('copy', 11)}</button>
        </div>
      </div>`;
  }
  return `
    <div class="message-row assistant" data-message-id="${escAttr(message.id)}">
      <div class="assistant-card">${messageBodyHTML(message, thread)}</div>
    </div>`;
}

function renderChat() {
  const content = document.getElementById('content');
  if (!content) return;
  const thread = currentThread();
  const wasNearBottom = content.scrollHeight - content.scrollTop - content.clientHeight < 180;
  if (!thread || !thread.messages || !thread.messages.length) {
    content.innerHTML = renderHero();
    return;
  }
  const rows = thread.messages.map((m) => renderMessageHTML(m, thread)).join('');
  content.innerHTML = `<div class="chat-wrap"><div class="messages">${rows}</div></div>`;
  if (wasNearBottom || isAgentRunning(thread.id)) {
    content.scrollTop = content.scrollHeight;
  }
}

function updateStreamingMessage(threadID, messageID) {
  if (!state.data || state.data.selectedThreadID !== threadID) return;
  const thread = state.data.threads.find((t) => t.id === threadID);
  if (!thread) return;
  const message = thread.messages.find((m) => m.id === messageID);
  if (!message) return;
  const content = document.getElementById('content');
  if (!content) return;
  const wasNearBottom = content.scrollHeight - content.scrollTop - content.clientHeight < 200;
  const previousTop = content.scrollTop;
  const existing = content.querySelector(`[data-message-id="${CSS.escape(messageID)}"]`);
  if (!existing) { renderChat(); return; }
  const card = existing.querySelector('.assistant-card');
  if (card) card.innerHTML = messageBodyHTML(message, thread);
  else {
    const wrapper = document.createElement('div');
    wrapper.innerHTML = renderMessageHTML(message, thread);
    const next = wrapper.firstElementChild;
    if (next) existing.replaceWith(next);
  }
  if (wasNearBottom) content.scrollTop = content.scrollHeight;
  else content.scrollTop = previousTop;
  ui.chatScroll = { threadID, top: content.scrollTop };
}

const renderedSignatures = {};
let renderFrameScheduled = false;

function sectionChanged(name, signature) {
  if (renderedSignatures[name] === signature) return false;
  renderedSignatures[name] = signature;
  return true;
}

function hashParts(parts) {
  let hash = 5381;
  const text = parts.join('|');
  for (let i = 0; i < text.length; i++) hash = ((hash << 5) + hash + text.charCodeAt(i)) | 0;
  return String(hash);
}

function compactMessageSignature(message) {
  return [
    message.id || '', message.role || '', String(message.text || '').length,
    String(message.reasoning || '').length, message.isError ? 1 : 0, message.finishedAt || '',
    (message.attachments || []).length,
    (message.toolCalls || []).map((call) => `${call.id}:${call.name}:${String(call.result || '').length}:${call.isError ? 1 : 0}:${call.outputPath || ''}`).join(',')
  ].join(':');
}

function railSignature() {
  const runtime = state.runtime || {};
  const threads = (state.data && state.data.threads) || [];
  const unread = threads.reduce((sum, thread) => sum + threadUnreadCount(thread), 0);
  return hashParts([runtime.hasAvailableUpdate ? 1 : 0, runtime.availableUpdateVersion || '', ui.rightPanel || '', unread, threads.length]);
}

function sidebarSignature() {
  const data = state.data;
  if (!data) return '';
  const query = String(ui.search || '').trim().toLowerCase();
  const parts = [
    data.selectedProjectID || '', data.selectedThreadID || '', query, ui.searchProject || '',
    ui.searchDate || 'all', ui.archiveOpen ? 1 : 0, ui.sidebarVisible ? 1 : 0,
    JSON.stringify(data.account || {}), data.config.apiKey ? 1 : 0, data.config.accessMode || ''
  ];
  for (const project of data.projects || []) parts.push(`p:${project.id}:${project.name}:${project.path}`);
  for (const thread of data.threads || []) {
    const last = thread.messages && thread.messages[thread.messages.length - 1];
    parts.push(`t:${thread.id}:${thread.title}:${thread.projectID || ''}:${thread.archived ? 1 : 0}:${thread.markedUnread ? 1 : 0}:${thread.updatedAt}:${thread.lastReadAt || ''}:${thread.chatMode ? 1 : 0}:${(thread.messages || []).length}:${last ? compactMessageSignature(last) : ''}`);
    if (query) {
      for (const message of thread.messages || []) {
        if (message.role !== 'user' && message.role !== 'assistant') continue;
        parts.push(`${message.role}:${String(message.text || '').length}:${String(message.text || '').slice(0, 80)}`);
      }
    }
  }
  return hashParts(parts);
}

function topbarSignature() {
  const data = state.data;
  if (!data) return '';
  const thread = currentThread();
  const runtime = state.runtime || {};
  const status = apiStatus();
  return hashParts([
    data.selectedThreadID || '', thread ? thread.title : '', thread ? (thread.projectID || '') : '',
    data.selectedProjectID || '', runtime.workspacePath || '', (runtime.jobs || []).length,
    (data.subagentRuns || []).length, status.text, status.cls, ui.rightPanel || '',
    data.config.accessMode || '', (runtime.runningThreadIDs || []).join(','),
    JSON.stringify(ui.agentProgress || null)
  ]);
}

function chatSignature() {
  const data = state.data;
  if (!data) return '';
  const thread = currentThread();
  const runtime = state.runtime || {};
  const parts = [
    data.selectedThreadID || '', ui.messageLimit || 60,
    (runtime.runningThreadIDs || []).join(','), ui.chatFind && ui.chatFind.open ? 1 : 0,
    ui.chatFind && ui.chatFind.query || ''
  ];
  if (thread) {
    parts.push(thread.title, thread.chatMode ? 1 : 0, (thread.messages || []).length);
    for (const message of thread.messages || []) parts.push(compactMessageSignature(message));
  }
  return hashParts(parts);
}

function composerSignature() {
  const data = state.data;
  if (!data) return '';
  const thread = currentThread();
  const runtime = state.runtime || {};
  const info = runtime.contextInfo || {};
  return hashParts([
    data.selectedThreadID || '', ui.composerDraft, ui.voiceListening ? 1 : 0,
    (ui.attachments || []).map((a) => `${a.id}:${a.name}:${a.size}:${a.url || ''}`).join(','),
    (runtime.runningThreadIDs || []).join(','), ui.agentProgress ? JSON.stringify(ui.agentProgress) : '',
    info.percent || 0, data.config.accessMode || '', data.config.planMode ? 1 : 0,
    data.config.selectedModel || '', data.config.selectedProviderID || '',
    thread ? (thread.chatMode ? 1 : 0) : 0,
    JSON.stringify(apiStatus()), (runtime.update || {}).state || ''
  ]);
}

function renderAll() {
  const app = document.getElementById('app');
  if (app) {
    app.classList.toggle('right-open', !!ui.rightPanel);
    app.classList.toggle('sidebar-hidden', !ui.sidebarVisible);
  }
  const rightPanel = document.getElementById('rightPanel');
  if (rightPanel) rightPanel.hidden = !ui.rightPanel;
  if (sectionChanged('rail', railSignature())) renderRail();
  if (sectionChanged('sidebar', sidebarSignature())) renderSidebar();
  if (sectionChanged('topbar', topbarSignature())) renderTopbar();
  if (sectionChanged('chat', chatSignature())) renderChat();
  if (sectionChanged('composer', composerSignature())) renderComposer();
  renderRightPanel(false);
  renderOverlays();
}

/* ---------------------------- Rendering: right panel ---------------------------- */

const RIGHT_PANELS = [
  ['files', 'files', 'Файлы'],
  ['browser', 'browser', 'Браузер'],
  ['terminal', 'terminal', 'Терминал'],
  ['changes', 'changes', 'Изменения'],
  ['codeReview', 'checklist', 'Code Review'],
  ['session', 'people', 'Сессия'],
  ['timeline', 'history', 'Timeline'],
  ['document', 'file', 'Документ'],
  ['subagent', 'people', 'Субагент'],
  ['project', 'info', 'Настройки проекта']
];

function panelHeaderHTML(title, ico) {
  const current = RIGHT_PANELS.find(([id]) => id === ui.rightPanel) || [ui.rightPanel || '', ico || 'panelRight', title || 'Панель'];
  return `
    <div class="panel-header">
      <div class="panel-tabs">
        <button class="panel-tab-chip active" data-action="set-panel" data-panel="${escAttr(current[0])}" title="${escAttr(current[2])}">${icon(current[1], 10)}<span>${esc(current[2])}</span></button>
      </div>
      <button class="panel-tab round" data-action="close-right-panel" title="Закрыть панель" aria-label="Закрыть панель">${icon('x', 10)}</button>
    </div>`;
}

function renderFilesPanel() {
  const files = ui.files;
  if (files.loading) return panelHeaderHTML('Файлы', 'files') + `<div class="panel-body"><div class="panel-empty"><span class="spinner"></span> Загрузка…</div></div>`;
  if (files.file) {
    const file = files.file;
    let body = '';
    if (file.kind === 'image') {
      body = `<div class="file-editor-wrap"><div class="file-editor-head"><button class="pill small-pill" data-action="file-back">${icon('chevronLeft', 12)} Назад</button><span class="file-path">${esc(file.path)}</span><span class="badge">${esc(formatBytes(file.size))}</span></div><div style="flex:1;min-height:0;overflow:auto;display:flex"><img class="file-image" src="${escAttr(file.dataUrl)}" alt=""></div></div>`;
    } else if (file.kind === 'text') {
      body = `<div class="file-editor-wrap">
        <div class="file-editor-head">
          <button class="pill small-pill" data-action="file-back">${icon('chevronLeft', 12)} Назад</button>
          <span class="file-path">${esc(file.path)}${file.truncated ? ' · показаны первые 4 МБ' : ''}</span>
          <span class="badge">${esc(formatBytes(file.size))}</span>
          <button class="pill small-pill accent" data-action="file-save">${icon('save', 12)} Сохранить</button>
          <button class="pill small-pill" data-action="file-delete" title="Удалить файл">${icon('trash', 12)}</button>
        </div>
        <textarea id="fileEditor" class="file-editor" spellcheck="false">${esc(file.content)}</textarea>
      </div>`;
    } else {
      body = `<div class="file-editor-wrap"><div class="file-editor-head"><button class="pill small-pill" data-action="file-back">${icon('chevronLeft', 12)} Назад</button><span class="file-path">${esc(file.path)}</span></div><div class="file-preview-note">${icon('file', 22)}<br>Бинарный файл · ${esc(formatBytes(file.size))}</div></div>`;
    }
    return panelHeaderHTML('Файлы', 'files') + `<div class="panel-body">${body}</div>`;
  }
  const pathLabel = files.path || '.';
  const rows = (files.entries || []).map((entry) => `
    <div class="file-row ${entry.isDir ? 'dir' : ''}" data-action="file-click" data-path="${escAttr(entry.path)}" data-dir="${entry.isDir ? '1' : '0'}">
      <span class="file-ico">${icon(entry.isDir ? 'folder' : 'file', 13)}</span>
      <span class="file-name">${esc(entry.name)}</span>
      ${entry.isDir ? '' : `<span class="file-size">${esc(formatBytes(entry.size))}</span>`}
    </div>`).join('');
  return panelHeaderHTML('Файлы', 'files') + `
    <div class="panel-toolbar">
      ${files.path ? `<button class="panel-tab" data-action="file-up" title="Наверх">${icon('chevronLeft', 13)}</button>` : ''}
      <span class="crumb" title="${escAttr(files.path || '')}">${esc(pathLabel)}</span>
      <button class="panel-tab" data-action="file-refresh" title="Обновить">${icon('refresh', 13)}</button>
      <button class="panel-tab" data-action="file-new-file" title="Новый файл">${icon('filePlus', 13)}</button>
      <button class="panel-tab" data-action="file-new-folder" title="Новая папка">${icon('folderPlus', 13)}</button>
    </div>
    <div class="panel-body">
      ${files.error ? `<div class="inline-error" style="padding:10px">${esc(files.error)}</div>` : ''}
      <div class="file-list">${rows || '<div class="panel-empty">Папка пуста</div>'}</div>
    </div>`;
}

function renderChangesPanel() {
  const changes = ui.changes;
  let body = '';
  if (ui.changesLoading) {
    body = `<div class="panel-body"><div class="panel-empty"><span class="spinner"></span> Проверяю git…</div></div>`;
  } else if (!changes) {
    body = `<div class="panel-body"><div class="panel-empty">Нажмите обновить, чтобы увидеть изменения в рабочей папке.</div></div>`;
  } else if (!changes.isGit) {
    body = `<div class="panel-body"><div class="panel-empty">В этой рабочей папке нет git-репозитория.</div></div>`;
  } else if (changes.error) {
    body = `<div class="panel-body"><div class="inline-error" style="padding:10px">${esc(changes.error)}</div></div>`;
  } else {
    const files = (changes.files || []).map((f) => `<div class="change-file"><span class="code">${esc(f.code.trim() || '·')}</span><span>${esc(f.file)}</span></div>`).join('');
    body = `<div class="panel-body"><div class="changes-body">
      <div class="settings-row"><div class="left"><div class="title">${esc(changes.branch || 'Git')}</div><div class="subtitle">${esc(changes.workspace)}</div></div><span class="badge">${(changes.files || []).length} файлов</span></div>
      ${files || '<div class="settings-note">Рабочее дерево чистое.</div>'}
      ${changes.diff ? `<pre class="diff-pre">${esc(changes.diff)}</pre>` : ''}
    </div></div>`;
  }
  return panelHeaderHTML('Изменения', 'changes') + `
    <div class="panel-toolbar">
      <span class="crumb">${esc(changes && changes.branch ? changes.branch : 'git status / diff')}</span>
      <button class="panel-tab" data-action="changes-refresh" title="Обновить">${icon('refresh', 13)}</button>
      <button class="pill small-pill" data-action="copy-diff" title="Копировать diff">${icon('copy', 11)} Diff</button>
    </div>${body}`;
}

function renderTerminalPanel() {
  const t = ui.terminal;
  const running = runtimeTerminal(t.id);
  return panelHeaderHTML('Терминал', 'terminal') + `
    <div class="panel-toolbar">
      <span class="crumb">${esc(t.id ? 'Терминал ' + t.id.slice(0, 8) : 'Терминал не открыт')}</span>
      <span class="badge ${running ? 'ok' : ''}">${running ? 'работает' : 'остановлен'}</span>
      <button class="panel-tab" data-action="terminal-new" title="Новый терминал">${icon('plus', 13)}</button>
      <button class="panel-tab" data-action="terminal-close" title="Закрыть терминал">${icon('trash', 13)}</button>
    </div>
    <pre id="terminalOutput" class="terminal-output">${esc(t.output || '')}</pre>
    <div class="terminal-bar">
      <input id="terminalInput" placeholder="Команда…" autocomplete="off" spellcheck="false">
      <button class="pill small-pill" data-action="terminal-ctrl-c" title="Ctrl+C">${icon('stop', 11)}</button>
      <button class="pill small-pill accent" data-action="terminal-send">${icon('send', 11)}</button>
    </div>`;
}

function runtimeTerminal(id) {
  const list = (state.runtime && state.runtime.terminals) || [];
  const found = list.find((t) => t.id === id);
  return !!(found && found.running);
}

function renderBrowserPanel() {
  const url = ui.browserURL || 'https://melon.su';
  return panelHeaderHTML('Браузер', 'browser') + `
    <div class="panel-body" style="overflow:hidden">
      <div class="file-editor-head" style="padding-bottom:10px">
        <button class="panel-tab round" style="width:32px;height:32px" data-action="browser-back" title="Назад" aria-label="Назад">${icon('chevronLeft', 11)}</button>
        <button class="panel-tab round" style="width:32px;height:32px" data-action="browser-forward" title="Вперёд" aria-label="Вперёд">${icon('chevronRight', 11)}</button>
        <div class="row-main" style="min-width:0">
          <div class="topbar-title" style="font-size:13px;font-weight:500">${esc(url.includes('melon.su') && url.replace(/\/$/, '') === 'https://melon.su' ? 'Браузер' : 'Страница')}</div>
          <div class="file-path" style="font-size:10px;font-weight:400">${esc(url)}</div>
        </div>
        <button class="panel-tab round" style="width:32px;height:32px" data-action="browser-external" title="Открыть в браузере по умолчанию" aria-label="Открыть в браузере по умолчанию">${icon('external', 11)}</button>
      </div>
      <div class="webview-wrap">
        <webview id="browserWebview" src="${escAttr(url)}" allowpopups></webview>
      </div>
      <div style="padding:10px 16px 14px">
        <div class="panel-toolbar" style="border:none;padding:0;border-radius:999px;background:rgba(255,255,255,0.04);border:var(--hairline-width) solid var(--border)">
          ${icon('sparkles', 10.5)}
          <input id="browserURLInput" value="${escAttr(url)}" placeholder="Введите адрес или localhost:3000" spellcheck="false" style="border:none;background:transparent;padding:6px 4px;font-size:11px">
          <button class="panel-tab" data-action="browser-reload" title="Перезагрузить" aria-label="Перезагрузить">${icon('refresh', 10.5)}</button>
          <button class="panel-tab" data-action="browser-go" title="Перейти" aria-label="Перейти">${icon('chevronRight', 10.5)}</button>
        </div>
      </div>
    </div>`;
}

function renderRightPanel(force = false) {
  const el = document.getElementById('rightPanel');
  if (!el) return;
  if (!ui.rightPanel) { el.innerHTML = ''; return; }
  if (ui.rightPanel === 'browser' && !force && document.getElementById('browserWebview')) return;
  let html = '';
  if (ui.rightPanel === 'files') html = renderFilesPanel();
  else if (ui.rightPanel === 'browser') html = renderBrowserPanel();
  else if (ui.rightPanel === 'changes') html = renderChangesPanel();
  else if (ui.rightPanel === 'terminal') html = renderTerminalPanel();
  el.innerHTML = html;
  bindPanelEvents();
}

function bindPanelEvents() {
  const webview = document.getElementById('browserWebview');
  if (webview) {
    const updateURL = (url) => {
      if (!url) return;
      const normalized = normalizeBrowserInput(url);
      if (!normalized) return;
      ui.browserURL = normalized;
      const input = document.getElementById('browserURLInput');
      if (input) input.value = normalized;
    };
    webview.addEventListener('did-navigate', (event) => updateURL(event.url));
    webview.addEventListener('did-navigate-in-page', (event) => updateURL(event.url));
  }
  const termInput = document.getElementById('terminalInput');
  if (termInput) {
    termInput.addEventListener('keydown', (event) => {
      if (event.key === 'Enter') {
        event.preventDefault();
        sendTerminalInput();
      }
    });
  }
  const fileEditor = document.getElementById('fileEditor');
  if (fileEditor) {
    fileEditor.addEventListener('keydown', (event) => {
      if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 's') {
        event.preventDefault();
        saveCurrentFile();
      }
    });
  }
}

async function sendTerminalInput() {
  const input = document.getElementById('terminalInput');
  if (!input) return;
  const text = input.value;
  if (!ui.terminal.id) await ensureTerminal();
  if (!ui.terminal.id) return;
  try {
    await call('terminal:write', { id: ui.terminal.id, text, newline: true });
    input.value = '';
  } catch (error) { showToast(error.message, 'error'); }
}

async function ensureTerminal(forceNew = false) {
  try {
    const list = await call('terminal:list');
    let id = null;
    const openInfo = async () => {
      const info = await call('terminal:open', {});
      return info && info.id ? info.id : null;
    };
    if (forceNew) {
      id = await openInfo();
    } else {
      if (ui.terminal.id && (list || []).some((t) => t.id === ui.terminal.id)) id = ui.terminal.id;
      if (!id && Array.isArray(list) && list.length) id = list[list.length - 1].id;
      if (!id) id = await openInfo();
    }
    if (!id) throw new Error('Терминал недоступен');
    ui.terminal.id = id;
    try { ui.terminal.output = await call('terminal:read', id); } catch { ui.terminal.output = ''; }
    renderRightPanel(true);
    if (ui.rightPanel === 'terminal') {
      const input = document.getElementById('terminalInput');
      if (input) input.focus();
    }
  } catch (error) { showToast(error.message, 'error'); }
}

async function loadDirectory(relative) {
  ui.files.loading = true;
  ui.files.error = '';
  renderRightPanel(true);
  try {
    const result = await call('file:list', relative || '');
    ui.files.path = result.path || '';
    ui.files.entries = result.entries || [];
    ui.files.file = null;
  } catch (error) {
    ui.files.error = error.message;
    ui.files.entries = [];
  } finally {
    ui.files.loading = false;
    renderRightPanel(true);
  }
}

async function openFile(relative) {
  ui.files.loading = true;
  renderRightPanel(true);
  try {
    const file = await call('file:read', relative);
    ui.files.file = file;
  } catch (error) {
    showToast(error.message, 'error');
  } finally {
    ui.files.loading = false;
    renderRightPanel(true);
  }
}

async function saveCurrentFile() {
  const file = ui.files.file;
  const editor = document.getElementById('fileEditor');
  if (!file || !editor) return;
  try {
    await call('file:write', { path: file.path, content: editor.value });
    file.content = editor.value;
    showToast('Файл сохранён', 'success');
  } catch (error) { showToast(error.message, 'error'); }
}

async function loadChanges() {
  ui.changesLoading = true;
  renderRightPanel(true);
  try {
    ui.changes = await call('git:changes');
  } catch (error) {
    ui.changes = { isGit: false, error: error.message };
    showToast(error.message, 'error');
  } finally {
    ui.changesLoading = false;
    renderRightPanel(true);
  }
}

function normalizeBrowserInput(raw) {
  let value = String(raw || '').trim();
  if (!value) return '';
  if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(value)) value = 'https://' + value;
  try {
    const parsed = new URL(value);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return '';
    return parsed.href;
  } catch {
    return '';
  }
}

function showBrowserURL(url) {
  const normalized = normalizeBrowserInput(url) || 'https://melon.su';
  ui.rightPanel = 'browser';
  ui.browserURL = normalized;
  renderAll();
  renderRightPanel(true);
  const webview = document.getElementById('browserWebview');
  if (webview) {
    try { webview.loadURL(normalized); } catch {}
  }
}

/* ---------------------------- Rendering: settings ---------------------------- */

function settingTitle(tab) {
  return {
    account: ['Аккаунт', 'melonsu'],
    general: ['Общие', 'Подключение, модель и интерфейс'],
    providers: ['Провайдеры', 'Пользовательские OpenAI-совместимые шлюзы'],
    plugins: ['Плагины', 'Возможности, инструменты и навыки'],
    mcp: ['MCP', 'Серверы, коннекторы и импорт конфигураций']
  }[tab] || ['Настройки', ''];
}

function toggleButton(on, action, attrs = '', disabled = false) {
  return `<button class="toggle ${on ? 'on' : ''}" data-action="${action}" ${attrs} ${disabled ? 'disabled' : ''} title="${on ? 'Включено' : 'Выключено'}" aria-pressed="${on ? 'true' : 'false'}"></button>`;
}

function renderAccountTab() {
  const data = state.data;
  const account = data.account || {};
  const auth = ui.accountAuth;
  const config = data.config;
  if (account.signedIn) {
    const user = account.user || {};
    const bonus = account.bonus || null;
    const limitText = bonus ? (bonus.unlimited ? '∞' : formatTokens(bonus.limit)) : '—';
    const remainingText = bonus ? (bonus.unlimited ? '∞' : formatTokens(bonus.remaining)) : '—';
    return `
      <div class="settings-section">
        <div class="settings-section-head"><span class="plugin-icon">${icon('sparkles', 13)}</span><span class="settings-section-title">Аккаунт Melon</span><span class="badge ok">Вход выполнен</span></div>
        <div class="settings-row"><div class="left"><div class="title">${esc(user.displayName || user.username || 'Пользователь')}</div><div class="subtitle">${esc(user.email || '')}${user.id ? ' · ID ' + esc(user.id) : ''}</div></div></div>
        <div class="settings-divider"></div>
        <div class="settings-row"><div class="left"><div class="title">Free-лимит</div><div class="subtitle">${bonus ? (bonus.checkedIn ? 'Чек Ин выполнен сегодня' : 'Чек Ин ещё не выполнен') : 'Нет данных о лимите'}</div></div><span class="badge ${bonus && bonus.checkedIn ? 'ok' : 'warn'}">${esc(remainingText)} / ${esc(limitText)}</span></div>
        ${bonus && bonus.rankName ? `<div class="settings-note">Ранг: ${esc(bonus.rankName)}${bonus.daysActive ? ' · дней активности: ' + esc(bonus.daysActive) : ''}${bonus.rpmLimit ? ' · RPM: ' + esc(bonus.rpmLimit) : ''}</div>` : ''}
        <div class="field-row" style="flex-wrap:wrap">
          <button class="pill small-pill" data-action="account-refresh">${icon('refresh', 11)} Обновить</button>
          ${bonus && !bonus.checkedIn ? `<button class="pill small-pill accent" data-action="account-checkin">${icon('check', 11)} Чек Ин</button>` : ''}
          <button class="pill small-pill" data-action="account-signout">${icon('logout', 11)} Выйти</button>
        </div>
        ${bonus && (bonus.referralURL || bonus.telegramReferralURL) ? `<div class="field-row" style="flex-wrap:wrap;margin-top:4px">
          ${bonus.referralURL ? `<button class="pill small-pill" data-action="copy-referral" data-url="${escAttr(bonus.referralURL)}">${icon('copy', 11)} Реферальная ссылка</button><button class="pill small-pill" data-action="open-url" data-url="${escAttr(bonus.referralURL)}">${icon('external', 11)} Открыть</button>` : ''}
          ${bonus.telegramReferralURL ? `<button class="pill small-pill" data-action="open-url" data-url="${escAttr(bonus.telegramReferralURL)}">${icon('external', 11)} Telegram</button>` : ''}
        </div>` : ''}
        <div class="field-row" style="flex-wrap:wrap;margin-top:4px">
          <button class="pill small-pill" data-action="open-url" data-url="https://melon.su/console">${icon('external', 11)} Личный кабинет</button>
          <button class="pill small-pill" data-action="open-url" data-url="https://melon.su/console/token">${icon('external', 11)} Получить ключ</button>
        </div>
        ${ui.accountMessage ? `<div class="${ui.accountError ? 'inline-error' : 'inline-ok'}">${esc(ui.accountMessage)}</div>` : ''}
      </div>
      <div class="settings-section">
        <div class="settings-section-head"><span class="settings-section-title">API-ключ аккаунта</span></div>
        <div class="field-row">
          <input class="field mono" id="accountApiKey" type="password" readonly value="${escAttr(config.apiKey || '')}" placeholder="sk-…">
          <button class="pill small-pill" data-action="copy-api-key">${icon('copy', 11)}</button>
        </div>
        <div class="settings-note">Ключ хранится локально в ${esc((state.runtime && state.runtime.defaultWorkspacePath) ? 'папке данных приложения' : 'папке данных приложения')}. Изменения можно сохранить в «Общих».</div>
      </div>`;
  }
  return `
    <div class="settings-section">
      <div class="settings-section-head"><span class="plugin-icon">${icon('sparkles', 13)}</span><span class="settings-section-title">Вход по почте melon.su</span></div>
      <div class="settings-note">Введите почту аккаунта — сервер пришлёт шестизначный код. После входа API-ключ и бонусный лимит подтянутся автоматически.</div>
      <div class="field-row">
        <input class="field" id="accountEmail" type="email" value="${escAttr(auth.email || '')}" placeholder="you@example.com" autocomplete="email">
        <button class="pill small-pill accent" data-action="account-send-code" ${auth.loading ? 'disabled' : ''}>Получить код</button>
      </div>
      ${auth.challengeID ? `
        <div class="field-label" style="font-size:12px;color:var(--secondary)">Код из письма</div>
        <div class="field-row">
          <input class="field mono" id="accountCode" inputmode="numeric" maxlength="6" placeholder="123456" autocomplete="one-time-code">
          <button class="pill small-pill accent" data-action="account-verify-code" ${auth.loading ? 'disabled' : ''}>Войти</button>
        </div>` : ''}
      ${auth.step === '2fa' && auth.flowToken ? `
        <div class="field-label" style="font-size:12px;color:var(--secondary)">Код двухфакторной защиты</div>
        <div class="field-row">
          <input class="field mono" id="account2faCode" inputmode="numeric" maxlength="6" placeholder="123456">
          <button class="pill small-pill accent" data-action="account-verify-2fa" ${auth.loading ? 'disabled' : ''}>Подтвердить</button>
        </div>` : ''}
      ${auth.message ? `<div class="inline-ok">${esc(auth.message)}</div>` : ''}
      ${auth.error ? `<div class="inline-error">${esc(auth.error)}</div>` : ''}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Или используйте API-ключ</span></div>
      <div class="settings-note">Без входа в аккаунт можно указать ключ Melon API вручную в разделе «Общие» — приложение будет работать с ним.</div>
    </div>`;
}

function formatTokens(value) {
  const n = Number(value) || 0;
  if (n >= 1_000_000) return (n / 1_000_000).toFixed(n % 1_000_000 === 0 ? 0 : 1) + 'M';
  if (n >= 1_000) return (n / 1_000).toFixed(n % 1_000 === 0 ? 0 : 1) + 'K';
  return String(n);
}

function renderGeneralTab() {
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
  return `
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Подключение</span></div>
      <div class="settings-field-label">Base URL Melon API</div>
      <input class="field mono" id="generalBaseURL" value="${escAttr(config.baseURL || 'https://api.melon.su/v1')}" placeholder="https://api.melon.su/v1">
      <div class="settings-field-label" style="margin-top:4px">API-ключ</div>
      <div class="field-row">
        <input class="field mono" id="generalApiKey" type="password" value="${escAttr(config.apiKey || '')}" placeholder="sk-…">
        <button class="pill small-pill" data-action="copy-general-key">${icon('copy', 11)}</button>
      </div>
      <div class="field-row" style="margin-top:2px">
        <button class="pill small-pill accent" data-action="save-connection">${icon('check', 11)} Сохранить</button>
        <button class="pill small-pill" data-action="test-connection">${icon('wave', 11)} Проверить подключение</button>
      </div>
      ${ui.connectionMessage ? `<div class="${ui.connectionOK ? 'inline-ok' : 'inline-error'}">${esc(ui.connectionMessage)}</div>` : ''}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Модель</span></div>
      <div class="settings-row">
        <div class="left"><div class="title">${esc(selection.providerName)} · ${esc(selection.modelTitle)}</div><div class="subtitle">Текущая модель чата</div></div>
        <button class="pill small-pill" data-action="model-picker-open">${icon('sparkles', 11)} Выбрать</button>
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
      <div class="settings-row">
        <div class="left"><div class="title">Инструменты</div><div class="subtitle">Файлы, терминал, браузер, MCP и субагенты</div></div>
        ${toggleButton(config.toolsEnabled !== false, 'toggle-config', 'data-key="toolsEnabled"')}
      </div>
      <div class="settings-divider"></div>
      <div class="settings-row">
        <div class="left"><div class="title">Автопродолжение</div><div class="subtitle">Продолжать прерванные сессии при запуске</div></div>
        ${toggleButton(!!config.autoResume, 'toggle-config', 'data-key="autoResume"')}
      </div>
      <div class="settings-divider"></div>
      <div class="settings-row">
        <div class="left"><div class="title">Уведомления</div><div class="subtitle">Показывать баннер, когда агент завершил ответ</div></div>
        ${toggleButton(config.notificationsEnabled !== false, 'toggle-config', 'data-key="notificationsEnabled"')}
      </div>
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
      <div class="settings-section-head"><span class="settings-section-title">Система</span></div>
      <div class="settings-note">Платформа: ${esc(runtime.platform || processPlatform())} · ${esc(runtime.arch || '')}<br>Рабочая область: ${esc(runtime.defaultWorkspacePath || '~/Melon Harness')}<br>Данные приложения: ${esc((ui.appInfo && ui.appInfo.home) || '~/.config/melon-harness')}</div>
    </div>`;
}

function processPlatform() {
  return navigator.platform || 'Linux';
}

function renderProvidersTab() {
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

function renderPluginsTab() {
  const runtime = state.runtime || {};
  const plugins = runtime.plugins || [];
  const rows = plugins.map((p) => {
    const required = p.id === 'melonAPI' || p.id === 'pluginManager';
    return `
      <div class="plugin-row">
        <span class="plugin-icon">${icon(pluginIcon(p.icon), 13)}</span>
        <div class="plugin-text">
          <div class="plugin-name">${esc(p.title)}</div>
          <div class="plugin-desc">${esc(p.caption || '')}</div>
          <div class="plugin-tools">${esc((p.tools || []).slice(0, 8).join(', '))}${(p.tools || []).length > 8 ? ' …' : ''}</div>
        </div>
        ${toggleButton(p.enabled, 'plugin-toggle', `data-id="${escAttr(p.id)}"`, required)}
      </div>`;
  }).join('');
  const skills = runtime.skills || [];
  return `
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Возможности</span><span class="badge">${plugins.filter((p) => p.enabled).length} из ${plugins.length}</span></div>
      ${rows}
    </div>
    <div class="settings-section">
      <div class="settings-section-head"><span class="settings-section-title">Навыки</span><span class="badge">${skills.length}</span></div>
      ${skills.length ? skills.map((s) => `<div class="skill-row"><span class="plugin-icon">${icon('book', 12)}</span><div class="plugin-text"><div class="plugin-name">${esc(s.name)}</div><div class="plugin-desc">${esc(s.description || '')}</div></div></div>`).join('') : '<div class="settings-note">Навыков пока нет. Положите папку с SKILL.md в skills/ проекта или в ~/.claude/skills.</div>'}
    </div>`;
}

function pluginIcon(name) {
  const map = {
    folder: 'folder', 'folder.fill': 'folder', terminal: 'terminal', 'terminal.fill': 'terminal',
    globe: 'globe', compass: 'browser', safari: 'browser', diff: 'changes', sparkles: 'sparkles',
    checklist: 'checklist', questionmark: 'question', 'questionmark.bubble': 'question',
    book: 'book', 'book.closed': 'book', people: 'people', person: 'people', person2: 'people', person3: 'people',
    shippingbox: 'shippingbox', puzzle: 'puzzle', 'puzzlepiece.extension': 'puzzle',
    message: 'message', 'bubble.left.and.bubble.right': 'message', network: 'network',
    braces: 'braces', 'curlybraces': 'braces', code: 'code', cursor: 'cursor'
  };
  return map[name] || 'puzzle';
}

function renderMcpTab() {
  const runtime = state.runtime || {};
  const servers = runtime.mcpServers || [];
  const presets = ui.mcpPresets || [];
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
        <div class="plugin-name">${esc(s.name || s.id)} ${s.enabled ? '' : '<span class="badge">выкл</span>'}</div>
        <div class="plugin-desc mono" style="font-family:var(--mono);font-size:12px">${esc(s.url || ([s.command].concat(s.arguments || []).join(' ')))}</div>
      </div>
      <button class="pill small-pill" data-action="mcp-edit" data-id="${escAttr(s.id)}">${icon('pencil', 11)}</button>
      <button class="pill small-pill" data-action="mcp-delete" data-id="${escAttr(s.id)}">${icon('trash', 11)}</button>
    </div>`).join('');
  const editor = ui.mcpEditor;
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

function wrapSettingsPanels(html) {
  const chunks = String(html || '').split(/(?=<div class="settings-section">)/);
  return chunks.map((chunk) => {
    if (!chunk.trimStart().startsWith('<div class="settings-section">')) return chunk;
    const match = chunk.match(/<div class="settings-section-head">[\s\S]*?<\/div>/);
    if (!match) return chunk;
    const index = match.index + match[0].length;
    return `${chunk.slice(0, index)}<div class="settings-panel">${chunk.slice(index)}</div>`;
  }).join('');
}

function renderSettingsTab(tab) {
  if (tab === 'account') return wrapSettingsPanels(renderAccountTab());
  if (tab === 'general') return wrapSettingsPanels(renderGeneralTab());
  if (tab === 'providers') return wrapSettingsPanels(renderProvidersTab());
  if (tab === 'plugins') return wrapSettingsPanels(renderPluginsTab());
  if (tab === 'mcp') return wrapSettingsPanels(renderMcpTab());
  return '';
}

function settingsTabHeaderHTML(tab) {
  const data = state.data || {};
  const account = data.account || {};
  const user = account.user || {};
  const meta = {
    account: ['person', 'Аккаунт', user.email || 'melon.su'],
    general: ['settings', 'Общие', 'Подключение, модель и интерфейс'],
    providers: ['network', 'Провайдеры', 'Пользовательские OpenAI-совместимые шлюзы'],
    plugins: ['puzzle', 'Плагины', 'Возможности, инструменты и навыки'],
    mcp: ['message', 'MCP', 'Серверы, коннекторы и импорт конфигураций']
  }[tab] || ['settings', 'Настройки', ''];
  return `<div class="settings-tab-title">
    <span class="settings-tab-badge">${icon(meta[0], 12)}</span>
    <div><h3>${esc(meta[1])}</h3><div class="sub">${esc(meta[2])}</div></div>
  </div>`;
}

function renderSettingsHTML() {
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
            <div class="settings-scroll">${settingsTabHeaderHTML(ui.settingsTab)}${renderSettingsTab(ui.settingsTab)}</div>
          </div>
        </div>
      </div>
    </div>`;
}

/* ---------------------------- Rendering: overlays ---------------------------- */

function renderModelPickerHTML() {
  const data = state.data;
  const selection = activeModelSelection();
  const runtime = state.runtime || {};
  const config = data.config || {};
  const providers = (config.providers || []).filter((p) => p.enabled !== false);
  const melonModels = ui.modelPickerMelon || runtime.models || [];
  const page = ui.modelPickerProvider || null;
  const provider = page && page !== 'melon' ? providers.find((p) => p.id === page) : null;
  const effort = config.reasoningEffort || '';
  const effortRow = `<div class="model-picker-section" style="padding:0 8px 8px">
      <div style="height:0.5px;background:var(--hairline);margin:4px 0 6px"></div>
      <div class="model-picker-section-title" style="padding:2px 4px 4px">Рассуждения</div>
      <div class="field-row" style="flex-wrap:wrap;gap:4px">
        ${[['', 'Авто'], ['low', 'Low'], ['medium', 'Medium'], ['high', 'High']].map(([value, label]) => `<button class="pill small-pill ${effort === value ? 'on active' : ''}" data-action="set-reasoning-effort" data-value="${value}" style="flex:1">${label}</button>`).join('')}
      </div>
    </div>`;
  if (!page) {
    const subtitle = selection.providerID == null && selection.modelID
      ? selection.modelTitle
      : `Модели Melon API · ${modelTitle(config.selectedModel || '')}`;
    const providerRows = providers.map((p) => {
      const selectedProvider = selection.providerID === p.id && !!selection.modelID;
      const enabledCount = (p.models || []).length;
      const sub = selectedProvider
        ? `${selection.modelTitle} · выбрано ${enabledCount}`
        : (enabledCount === 0 ? ((p.models || []).length === 0 ? 'Модели не загружены' : 'Модели не выбраны') : `Моделей: ${enabledCount}`);
      return `<button class="model-option provider-option" data-action="model-picker-page" data-page="${escAttr(p.id)}" style="min-height:46px;padding:0 16px">
        <span style="display:flex;flex-direction:column;gap:2px;text-align:left;min-width:0">
          <strong style="font-size:13.5px;font-weight:500;color:var(--text);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(p.name)}</strong>
          <span style="font-size:11px;color:var(--secondary);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(sub)}</span>
        </span>
        <span class="spacer"></span>
        ${selectedProvider ? `<span style="color:var(--secondary)">${icon('check', 10.5)}</span>` : ''}
        <span style="color:var(--tertiary)">${icon('chevronRight', 9)}</span>
      </button>`;
    }).join('');
    return `
      <div class="overlay-backdrop" data-overlay="model-picker" style="padding:0;background:transparent;align-items:flex-start;justify-content:center;padding-top:12vh">
        <div class="model-picker" data-modal="model-picker" style="width:360px;max-height:min(480px,84vh)">
          <div class="model-picker-body" style="padding:4px 0">
            <button class="model-option free-row" data-action="model-picker-page" data-page="melon" style="min-height:56px;padding:0 16px">
              <span style="display:flex;flex-direction:column;gap:2px;text-align:left;min-width:0">
                <strong style="font-size:14px;font-weight:600;color:var(--text)">Бесплатные модели</strong>
                <span style="font-size:11.5px;color:var(--secondary);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(subtitle)}</span>
              </span>
              <span class="spacer"></span>
              <span style="color:var(--tertiary)">${icon('chevronRight', 9)}</span>
            </button>
            <div style="height:0.5px;background:var(--hairline);margin:4px 16px"></div>
            ${providerRows || '<div style="padding:0 16px;min-height:56px;display:flex;align-items:center;font-size:11.5px;color:var(--tertiary);line-height:1.35">Пользовательские провайдеры не добавлены</div>'}
          </div>
        </div>
      </div>`;
  }
  const isMelon = page === 'melon';
  const models = isMelon ? melonModels : (ui.modelPickerProviders[page] || ((provider && provider.models) || []).map((id) => ({ id })));
  const title = isMelon ? 'Бесплатные модели' : (provider ? provider.name : 'Провайдер');
  const selectedProviderID = isMelon ? null : page;
  const modelRows = models.map((m) => {
    const id = typeof m === 'string' ? m : m.id;
    const isSelected = (selection.providerID || null) === (selectedProviderID || null) && selection.modelID === id;
    const label = typeof m === 'string' ? id : (m.title || m.id);
    return `<button class="model-option ${isSelected ? 'selected' : ''}" data-action="model-pick" data-provider="${escAttr(selectedProviderID || '')}" data-model="${escAttr(id)}" style="min-height:32px;padding:4px 12px">
      <span style="font-size:12.5px;color:var(--text);flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(label)}</span>
      ${isSelected ? `<span style="color:var(--accent);display:inline-flex">${icon('check', 10.5)}</span>` : ''}
      ${!isMelon && typeof m === 'object' && m.owned_by ? `<span class="meta">${esc(m.owned_by)}</span>` : ''}
    </button>`;
  }).join('');
  return `
    <div class="overlay-backdrop" data-overlay="model-picker" style="padding:0;background:transparent;align-items:flex-start;justify-content:center;padding-top:12vh">
      <div class="model-picker" data-modal="model-picker" style="width:360px;max-height:min(480px,84vh)">
        <div class="model-picker-head" style="padding:0 10px 0 6px">
          <button class="panel-tab" data-action="model-picker-back" title="Назад" aria-label="Назад">${icon('chevronLeft', 11)}</button>
          <h3 style="flex:1;min-width:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(title)}</h3>
          ${isMelon ? `<button class="panel-tab" data-action="model-picker-refresh" title="Обновить модели" aria-label="Обновить модели">${icon('refresh', 11)}</button>` : `<button class="panel-tab" data-action="pick-provider-load" data-id="${escAttr(page)}" title="Загрузить модели" aria-label="Загрузить модели">${icon('refresh', 11)}</button>`}
        </div>
        <div class="model-picker-body" style="padding:4px 0">
          ${ui.modelPickerLoading ? `<div class="panel-empty" style="padding:16px">${pulsingDotsHTML(30)}<span>Загружаю модели…</span></div>` : (modelRows || '<div class="panel-empty" style="padding:18px 16px;font-size:11.5px">Модели не загружены — нажмите кнопку обновления.</div>')}
          ${isMelon ? `<div style="height:0.5px;background:var(--hairline);margin:4px 16px"></div>
          <div class="field-row" style="padding:4px 12px 6px"><input class="field mono" id="pickerManualModel" placeholder="ID модели вручную" autocomplete="off"><button class="pill small-pill" data-action="model-picker-manual">Выбрать</button></div>` : ''}
        </div>
        ${effortRow}
      </div>
    </div>`;
}

function renderPlusMenuHTML() {
  const pos = ui.plusPos || { left: 300, bottom: 150 };
  return `
    <div class="floating-menu" style="left:${Math.max(8, pos.left)}px; bottom:${Math.max(8, pos.bottom)}px; width:290px" data-menu="plus">
      <button class="menu-item" data-action="plus-action" data-kind="photo"><span class="ico">${icon('image', 14)}</span><span class="text">Фото<span class="sub">Изображения из файлов</span></span></button>
      <button class="menu-item" data-action="plus-action" data-kind="file"><span class="ico">${icon('file', 14)}</span><span class="text">Файл<span class="sub">Текст файла попадёт в сообщение</span></span></button>
      <div class="menu-divider"></div>
      <button class="menu-item" data-action="plus-action" data-kind="project"><span class="ico">${icon('folder', 14)}</span><span class="text">Открыть проект…<span class="sub">Выбрать папку на компьютере</span></span></button>
      <button class="menu-item" data-action="plus-action" data-kind="new-chat"><span class="ico">${icon('plus', 14)}</span><span class="text">Новый чат</span></button>
      <div class="menu-divider"></div>
      <button class="menu-item danger" data-action="plus-action" data-kind="clear-dialog"><span class="ico">${icon('trash', 14)}</span><span class="text">Очистить диалог</span></button>
    </div>`;
}

function renderAccessMenuHTML() {
  const pos = ui.accessPos || { left: 300, bottom: 150 };
  const mode = (state.data && state.data.config.accessMode) || 'workspaceWrite';
  const options = [
    ['readOnly', 'Только чтение', 'Агент читает файлы, но не меняет их и не запускает изменяющие инструменты.'],
    ['workspaceWrite', 'Запись в рабочей области', 'Правки и команды внутри рабочей папки проекта.'],
    ['fullAccess', 'Полный доступ', 'Файлы и команды за пределами рабочей папки.']
  ];
  return `
    <div class="floating-menu" style="left:${Math.max(8, pos.left)}px; bottom:${Math.max(8, pos.bottom)}px; width:330px" data-menu="access">
      <div class="menu-title">Режим доступа</div>
      ${options.map(([id, title, desc]) => `
        <button class="access-option ${mode === id ? 'selected' : ''}" data-action="access-set" data-mode="${id}">
          <span class="check">${mode === id ? icon('check', 12) : ''}</span>
          <span class="text"><strong>${esc(title)}</strong><span>${esc(desc)}</span></span>
        </button>`).join('')}
    </div>`;
}

function renderContextMenuHTML() {
  const menu = ui.contextMenu;
  if (!menu) return '';
  const items = (menu.items || []).map((item, index) => {
    if (item.divider) return '<div class="menu-divider"></div>';
    return `<button class="menu-item ${item.danger ? 'danger' : ''}" data-action="context-item" data-index="${index}">
      <span class="ico">${icon(item.icon || 'sparkles', 13)}</span>
      <span class="text">${esc(item.label)}</span>
    </button>`;
  }).join('');
  return `<div class="floating-menu" style="left:${Math.max(8, Math.min(window.innerWidth - 270, menu.x))}px; top:${Math.max(8, Math.min(window.innerHeight - 240, menu.y))}px; width:250px" data-menu="context">${items}</div>`;
}

function renderModalHTML() {
  const modal = ui.modal;
  if (!modal) return '';
  return `
    <div class="modal-backdrop" data-overlay="modal">
      <div class="modal-card" data-modal="prompt">
        <h3>${esc(modal.title || '')}</h3>
        ${modal.message ? `<p>${esc(modal.message)}</p>` : ''}
        ${modal.input ? `<input class="field ${modal.mono ? 'mono' : ''}" id="modalInput" type="${escAttr(modal.type || 'text')}" value="${escAttr(modal.value || '')}" placeholder="${escAttr(modal.placeholder || '')}" autocomplete="off">` : ''}
        <div class="modal-actions">
          <button class="pill small-pill" data-action="modal-cancel">Отмена</button>
          <button class="pill small-pill ${modal.danger ? 'warn' : 'accent'}" data-action="modal-confirm">${esc(modal.confirmLabel || 'Готово')}</button>
        </div>
      </div>
    </div>`;
}

const PALETTE_COMMANDS = [
  { id: 'new-chat', label: 'Новый чат', icon: 'plus', hint: 'Создать чат' },
  { id: 'open-project', label: 'Открыть проект…', icon: 'folder', hint: 'Выбрать папку' },
  { id: 'open-settings', label: 'Настройки', icon: 'settings', hint: 'Общие, провайдеры, MCP' },
  { id: 'open-model-picker', label: 'Выбрать модель', icon: 'sparkles', hint: 'Melon API и провайдеры' },
  { id: 'compact-context', label: 'Сжать контекст', icon: 'wave', hint: 'Сводка старых ходов' },
  { id: 'toggle-sidebar', label: 'Показать/скрыть историю', icon: 'sidebar', hint: 'Боковая панель' },
  { id: 'panel-files', label: 'Панель «Файлы»', icon: 'folder', hint: 'Правая панель' },
  { id: 'panel-browser', label: 'Панель «Браузер»', icon: 'globe', hint: 'Правая панель' },
  { id: 'panel-changes', label: 'Панель «Изменения»', icon: 'changes', hint: 'git diff' },
  { id: 'panel-terminal', label: 'Панель «Терминал»', icon: 'terminal', hint: 'Терминал и Run' },
  { id: 'import-deepseek', label: 'Импорт диалогов DeepSeek…', icon: 'import', hint: 'JSON-экспорт' },
  { id: 'export-diagnostics', label: 'Экспорт диагностики…', icon: 'file', hint: 'Без секретов' },
  { id: 'backup-settings', label: 'Резервная копия…', icon: 'save', hint: 'ZIP настроек' },
  { id: 'restore-backup', label: 'Восстановить из копии…', icon: 'import', hint: 'Проверка архива' },
  { id: 'toggle-plan', label: 'Переключить Plan Mode', icon: 'checklist', hint: 'План перед правками' },
  { id: 'toggle-readonly', label: 'Переключить «Только чтение»', icon: 'eye', hint: 'Запретить изменения файлов' },
  { id: 'hotkeys', label: 'Горячие клавиши', icon: 'checklist', hint: 'Шпаргалка по сочетаниям' }
];

function commandPaletteItems() {
  const query = String(ui.commandQuery || '').trim().toLowerCase();
  return PALETTE_COMMANDS.filter((item) => !query || (item.label + ' ' + item.hint).toLowerCase().includes(query));
}

function renderCommandPaletteItems() {
  const items = commandPaletteItems();
  if (!items.length) return '<div class="settings-note" style="padding:14px">Ничего не найдено</div>';
  return items.map((item, index) => `
    <button class="command-item ${index === 0 ? 'selected' : ''}" data-action="command-run" data-command="${escAttr(item.id)}">
      <span class="command-icon">${icon(item.icon, 14)}</span>
      <span class="command-text"><strong>${esc(item.label)}</strong><span>${esc(item.hint)}</span></span>
      <span class="command-enter">↵</span>
    </button>`).join('');
}

function renderCommandPaletteHTML() {
  if (!ui.commandPaletteOpen) return '';
  return `
    <div class="overlay-backdrop command-backdrop" data-overlay="command-palette">
      <div class="command-palette" role="dialog" aria-modal="true" aria-label="Командная палитра" data-modal="command-palette">
        <div class="command-head">${icon('search', 15)}<input id="commandInput" value="${escAttr(ui.commandQuery || '')}" placeholder="Команда или действие…" autocomplete="off" spellcheck="false" aria-label="Поиск команды"><kbd>Esc</kbd></div>
        <div class="command-list" id="commandList">${renderCommandPaletteItems()}</div>
        <div class="command-foot">↑↓ выбрать · Enter выполнить · Esc закрыть</div>
      </div>
    </div>`;
}

function updateCommandPaletteList() {
  const list = document.getElementById('commandList');
  if (list) list.innerHTML = renderCommandPaletteItems();
}

function openCommandPalette() {
  ui.commandPaletteOpen = true;
  ui.commandQuery = '';
  ui.plusOpen = false;
  ui.accessOpen = false;
  ui.contextMenu = null;
  renderOverlays();
  setTimeout(() => {
    const input = document.getElementById('commandInput');
    if (input) { input.focus(); input.select(); }
  }, 10);
}

function moveCommandSelection(delta) {
  const list = document.getElementById('commandList');
  if (!list) return;
  const items = [...list.querySelectorAll('.command-item')];
  if (!items.length) return;
  let index = items.findIndex((item) => item.classList.contains('selected'));
  if (index < 0) index = 0;
  index = (index + delta + items.length) % items.length;
  items.forEach((item, i) => item.classList.toggle('selected', i === index));
  items[index].scrollIntoView({ block: 'nearest' });
}

async function runCommandPalette(command) {
  ui.commandPaletteOpen = false;
  ui.commandQuery = '';
  renderOverlays();
  try {
    if (typeof executeCommand === 'function') {
      if (command === 'panel-files') { await executeCommand('panel', { panel: 'files' }); return; }
      if (command === 'panel-browser') { await executeCommand('panel', { panel: 'browser' }); return; }
      if (command === 'panel-changes') { await executeCommand('panel', { panel: 'changes' }); return; }
      if (command === 'panel-terminal') { await executeCommand('panel', { panel: 'terminal' }); return; }
      if (command === 'toggle-plan') { await call('config:update', { planMode: !state.data.config.planMode }); renderAll(); return; }
      if (command === 'toggle-readonly') {
        const nextMode = state.data.config.accessMode === 'readOnly' ? 'workspaceWrite' : 'readOnly';
        await call('config:update', { accessMode: nextMode });
        renderAll();
        showToast(nextMode === 'readOnly' ? 'Режим: только чтение' : 'Режим: запись в рабочей области', 'info');
        return;
      }
      await executeCommand(command, {});
      return;
    }
  } catch (error) {
    showToast(error.message, 'error');
  }
}

function shouldShowOnboarding() {
  if (!state.data || !state.runtime || state.runtime.smokeTest) return false;
  if (ui.onboardingDismissed) return false;
  try { if (localStorage.getItem('melonHarness.onboardingDone')) return false; } catch {}
  const data = state.data;
  if (Array.isArray(data.threads) && data.threads.length) return false;
  if (ui.settingsOpen || ui.modelPickerOpen || ui.commandPaletteOpen || ui.modal) return false;
  if (typeof shouldShowLogin === 'function' && shouldShowLogin()) return false;
  return true;
}

function renderOnboardingHTML() {
  if (!shouldShowOnboarding()) return '';
  const shortcuts = [
    ['Ctrl+K', 'Командная палитра'],
    ['Ctrl+N', 'Новый чат'],
    ['Ctrl+,', 'Настройки'],
    ['Ctrl+Shift+O', 'Открыть проект'],
    ['Ctrl+Enter', 'Отправить сообщение']
  ];
  return `
    <div class="overlay-backdrop onboarding-backdrop" data-overlay="onboarding">
      <div class="onboarding-card" role="dialog" aria-modal="true" aria-label="Добро пожаловать в Melon Harness" data-modal="onboarding">
        <div class="onboarding-head">
          ${icon('sparkles', 16)}
          <div><div class="settings-section-title" style="font-size:17px;color:var(--text);font-weight:600">Добро пожаловать в Melon Harness</div><div class="settings-note">Четыре шага до первого чата — всё можно изменить позже в настройках.</div></div>
        </div>
        <div class="onboarding-step">
          <span class="onboarding-num">1</span>
          <div class="onboarding-text"><strong>1 · Подключение</strong><span>Войдите в аккаунт melon.su или укажите API-ключ Melon API в настройках.</span></div>
          <button class="pill small-pill accent" data-action="onboarding-open-settings">Настроить</button>
        </div>
        <div class="onboarding-step">
          <span class="onboarding-num">2</span>
          <div class="onboarding-text"><strong>2 · Модель</strong><span>Текущая модель чата. Сменить можно в правом верхнем углу или в «Настройках → Общие».</span></div>
          <button class="pill small-pill" data-action="onboarding-open-model">Выбрать</button>
        </div>
        <div class="onboarding-step">
          <span class="onboarding-num">3</span>
          <div class="onboarding-text"><strong>3 · Проект</strong><span>Откройте папку проекта. По умолчанию агент пишет только внутри неё; режим «Только чтение» виден в композере.</span></div>
          <button class="pill small-pill" data-action="onboarding-open-project">Открыть папку</button>
        </div>
        <div class="onboarding-step" style="flex-direction:column;align-items:stretch;gap:7px">
          <div class="onboarding-text"><strong>4 · Горячие клавиши</strong></div>
          <div style="display:flex;flex-direction:column;gap:4px">
            ${shortcuts.map(([keys, title]) => `<div style="display:flex;align-items:center;gap:8px"><span class="badge" style="font-family:var(--mono);font-size:10.5px;font-weight:600;color:var(--text)">${esc(keys)}</span><span style="font-size:11.5px;color:var(--secondary)">${esc(title)}</span></div>`).join('')}
          </div>
          <div class="settings-note" style="font-size:10.5px;color:var(--tertiary)">Полный список — «Горячие клавиши» в командной палитре.</div>
        </div>
        <div class="onboarding-actions">
          <button class="pill accent" data-action="onboarding-done">${icon('chevronRight', 12)} Начать работу</button>
        </div>
      </div>
    </div>`;
}

function renderOverlays() {
  const overlay = document.getElementById('overlay');
  if (!overlay) return;
  let html = '';
  if (ui.settingsOpen) html += renderSettingsHTML();
  if (ui.modelPickerOpen) html += renderModelPickerHTML();
  if (ui.plusOpen) html += renderPlusMenuHTML();
  if (ui.accessOpen) html += renderAccessMenuHTML();
  if (ui.contextMenu) html += renderContextMenuHTML();
  if (ui.modal) html += renderModalHTML();
  overlay.innerHTML = html;
  if (ui.modal && ui.modal.input) {
    setTimeout(() => {
      const input = document.getElementById('modalInput');
      if (input) { input.focus(); input.select(); }
    }, 10);
  }
  if (ui.settingsOpen) bindSettingsEvents();
}

function bindSettingsEvents() {
  // Inputs are read on action buttons; only Enter shortcuts and some live
  // updates are bound here.
  const modalInput = document.getElementById('modalInput');
  if (modalInput && ui.modal) {
    modalInput.addEventListener('keydown', (event) => {
      if (event.key === 'Enter') { event.preventDefault(); confirmModal(); }
    });
  }
  const accountEmail = document.getElementById('accountEmail');
  if (accountEmail) {
    accountEmail.addEventListener('input', () => { ui.accountAuth.email = accountEmail.value; });
  }
  const accountCode = document.getElementById('accountCode');
  if (accountCode) accountCode.addEventListener('keydown', (event) => { if (event.key === 'Enter') verifyAccountCode(); });
  const account2fa = document.getElementById('account2faCode');
  if (account2fa) account2fa.addEventListener('keydown', (event) => { if (event.key === 'Enter') verifyAccount2FA(); });
}


/* ---------------------------- Actions ---------------------------- */

let draftSaveTimer = null;

function focusComposer() {
  const input = document.getElementById('composerInput');
  if (input) input.focus();
}

function autoResizeComposer() {
  const input = document.getElementById('composerInput');
  if (!input) return;
  input.style.height = 'auto';
  input.style.height = Math.min(160, Math.max(22, input.scrollHeight)) + 'px';
}

function updateSendButtonOnly() {
  const sendBtn = document.getElementById('sendButton');
  if (!sendBtn) return;
  const thread = currentThread();
  const running = thread ? isAgentRunning(thread.id) : false;
  const hasContent = !!ui.composerDraft.trim() || !!ui.attachments.length;
  const showsStop = running && !hasContent;
  sendBtn.className = 'send-button' + (showsStop ? ' stop' : '');
  sendBtn.disabled = !hasContent && !showsStop;
  sendBtn.innerHTML = icon(showsStop ? 'stop' : 'send', showsStop ? 10.5 : 12.5);
  sendBtn.title = hasContent ? (running ? 'Поставить в очередь (Enter)' : 'Отправить (Enter)') : (showsStop ? 'Остановить агента' : 'Отправить (Enter)');
  sendBtn.setAttribute('aria-label', showsStop ? 'Остановить агента' : (hasContent ? (running ? 'Поставить сообщение в очередь' : 'Отправить сообщение') : 'Отправить сообщение'));
}

function scheduleDraftSave() {
  const thread = currentThread();
  if (!thread) return;
  clearTimeout(draftSaveTimer);
  draftSaveTimer = setTimeout(() => {
    call('thread:set-draft', { id: thread.id, draft: ui.composerDraft, attachments: ui.attachments }).catch(() => {});
  }, 450);
}

function showPromptModal(options) {
  ui.modal = {
    title: options.title || '',
    message: options.message || '',
    input: options.input !== false,
    value: options.value || '',
    placeholder: options.placeholder || '',
    confirmLabel: options.confirmLabel || 'Готово',
    danger: !!options.danger,
    mono: !!options.mono,
    type: options.type || 'text',
    onSubmit: options.onSubmit || (() => {})
  };
  renderOverlays();
}

function showConfirmModal(options) {
  ui.modal = {
    title: options.title || 'Подтвердите действие',
    message: options.message || '',
    input: false,
    confirmLabel: options.confirmLabel || 'Подтвердить',
    danger: options.danger !== false,
    onSubmit: options.onConfirm || (() => {})
  };
  renderOverlays();
}

async function confirmModal() {
  const modal = ui.modal;
  if (!modal) return;
  const input = document.getElementById('modalInput');
  const value = modal.input ? (input ? input.value : modal.value || '') : null;
  ui.modal = null;
  renderOverlays();
  try {
    await modal.onSubmit(value);
  } catch (error) {
    showToast(error.message, 'error');
  }
}

function cancelModal() {
  ui.modal = null;
  renderOverlays();
}

function threadContextMenuItems(thread) {
  return [
    {
      label: 'Переименовать…', icon: 'pencil', run: () => {
        showPromptModal({
          title: 'Переименовать чат', value: thread.title, confirmLabel: 'Переименовать',
          onSubmit: async (value) => {
            if (!value || !value.trim()) return;
            await call('thread:rename', { id: thread.id, title: value.trim() });
          }
        });
      }
    },
    {
      label: 'Создать копию', icon: 'copy', run: async () => {
        try { await call('thread:fork', thread.id); showToast('Чат скопирован', 'success'); } catch (error) { showToast(error.message, 'error'); }
      }
    },
    {
      label: 'Боковой чат', icon: 'message', run: async () => {
        try { await call('thread:side', thread.id); ui.rightPanel = null; renderAll(); focusComposer(); } catch (error) { showToast(error.message, 'error'); }
      }
    },
    {
      label: thread.chatMode ? 'Обычный режим агента' : 'Режим чата', icon: 'message', run: async () => {
        try { await call('thread:toggle-chat-mode', thread.id); } catch (error) { showToast(error.message, 'error'); }
      }
    },
    {
      label: thread.markedUnread ? 'Отметить прочитанным' : 'Отметить непрочитанным', icon: 'eye', run: async () => {
        try { await call('thread:toggle-unread', thread.id); } catch (error) { showToast(error.message, 'error'); }
      }
    },
    {
      label: 'Экспорт чата…', icon: 'import', run: async () => {
        try { const saved = await call('thread:export', thread.id); if (saved) showToast('Чат экспортирован', 'success'); } catch (error) { showToast(error.message, 'error'); }
      }
    },
    { divider: true },
    {
      label: thread.archived ? 'Вернуть из архива' : 'В архив', icon: 'history', run: async () => {
        try { await call('thread:archive', { id: thread.id, archived: !thread.archived }); } catch (error) { showToast(error.message, 'error'); }
      }
    },
    { divider: true },
    {
      label: 'Удалить чат…', icon: 'trash', danger: true, run: () => {
        showConfirmModal({
          title: 'Удалить чат?',
          message: `Чат «${thread.title}» будет удалён вместе с сообщениями на этом компьютере.`,
          confirmLabel: 'Удалить',
          onConfirm: async () => { await call('thread:delete', thread.id); showToast('Чат удалён', 'info'); }
        });
      }
    }
  ];
}

function openThreadMenu(threadID, x, y) {
  const thread = state.data.threads.find((t) => t.id === threadID);
  if (!thread) return;
  ui.contextMenu = { x, y, items: threadContextMenuItems(thread) };
  ui.plusOpen = false;
  ui.accessOpen = false;
  renderOverlays();
}

async function openRightPanel(kind) {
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
  if (kind === 'files') {
    await loadDirectory(ui.files.path || '');
  } else if (kind === 'changes') {
    await loadChanges();
  } else if (kind === 'terminal') {
    await ensureTerminal();
  } else if (kind === 'browser') {
    if (!ui.browserURL) ui.browserURL = 'https://melon.su';
    renderRightPanel(true);
  }
}

async function saveDraftNow() {
  const thread = currentThread();
  if (!thread) return;
  clearTimeout(draftSaveTimer);
  try { await call('thread:set-draft', { id: thread.id, draft: ui.composerDraft, attachments: ui.attachments }); } catch {}
}

async function sendComposer() {
  const thread = currentThread();
  const input = document.getElementById('composerInput');
  let text = (input ? input.value : ui.composerDraft).trim();
  if (!text && !ui.attachments.length) return;
  if (text === '/side' || text.startsWith('/side ')) {
    const rest = text.slice('/side'.length).trim();
    try {
      const carriedAttachments = ui.attachments.map((a) => ({ ...a }));
      ui.composerDraft = '';
      if (input) { input.value = ''; autoResizeComposer(); }
      clearTimeout(draftSaveTimer);
      if (thread) {
        try { await call('thread:set-draft', { id: thread.id, draft: '', attachments: carriedAttachments }); } catch {}
      }
      const side = await call('thread:side', thread ? thread.id : null);
      ui.composerDraft = '';
      if (input) { input.value = ''; autoResizeComposer(); }
      ui.rightPanel = null;
      renderAll();
      if (rest) {
        const sideID = side && side.id ? side.id : (state.data && state.data.selectedThreadID);
        await call('chat:send', { threadID: sideID, text: rest, attachments: [] });
        renderAll();
      } else {
        showToast('Боковой чат создан', 'success');
      }
      focusComposer();
      scheduleDraftSave();
    } catch (error) { showToast(error.message, 'error'); }
    return;
  }
  if (text === '/office' || text.startsWith('/office ')) {
    const rest = text.slice('/office'.length).trim();
    if (!rest) {
      ui.composerDraft = '';
      if (input) { input.value = ''; autoResizeComposer(); }
      showToast('Office: добавьте файл в композер или напишите «/office <задача>». Инструменты: office_read, document_convert, document_recalculate, document_render.', 'info');
      renderComposer();
      scheduleDraftSave();
      return;
    }
    text = `/office-запрос: ${rest}\nИспользуй инструменты office_read/document_convert/document_recalculate/document_render для файлов Word, Excel, PowerPoint и PDF; для PDF при необходимости можно использовать системный Python с pypdf, если он доступен.`;
    ui.composerDraft = text;
    if (input) input.value = text;
  }
  if (text === '/goal' || text.startsWith('/goal ')) {
    const rest = text.slice('/goal'.length).trim();
    if (!rest) {
      const goal = thread && thread.goal;
      showToast(goal ? 'Цель: ' + goal : 'Цель не задана. Напишите: /goal <цель>', 'info');
      ui.composerDraft = '';
      if (input) { input.value = ''; autoResizeComposer(); }
      renderComposer();
      scheduleDraftSave();
      return;
    }
    try {
      let target = thread;
      if (!target) {
        target = await call('thread:new', null);
        ui.rightPanel = null;
      }
      const targetID = target && target.id ? target.id : (state.data && state.data.selectedThreadID);
      if (targetID) await call('thread:update', { id: targetID, patch: { goal: rest.slice(0, 500), goalDone: false } });
      showToast('Цель задана', 'success');
      text = rest;
      ui.composerDraft = text;
      if (input) input.value = text;
    } catch (error) { showToast(error.message, 'error'); return; }
  }
  const attachments = ui.attachments.map((a) => ({
    id: a.id,
    name: a.name,
    kind: a.kind,
    size: a.size || 0,
    mime: a.mime || '',
    content: a.content || '',
    path: a.path || '',
    url: a.url || '',
    dataUrl: a.dataUrl || ''
  }));
  const threadID = thread ? thread.id : null;
  ui.composerDraft = '';
  ui.attachments = [];
  if (input) { input.value = ''; autoResizeComposer(); }
  renderComposer();
  try {
    await call('chat:send', { threadID, text, attachments });
    focusComposer();
  } catch (error) {
    showToast(error.message, 'error');
    ui.composerDraft = text;
    if (input) { input.value = text; autoResizeComposer(); }
    renderComposer();
  }
}

async function attachFiles(files, imageOnly = false) {
  const list = Array.from(files || []);
  for (const file of list) {
    if (ui.attachments.length >= 6) { showToast('Можно прикрепить не более 6 файлов', 'info'); break; }
    const isImage = file.type.startsWith('image/') || /\.(png|jpe?g|gif|webp|bmp|svg)$/i.test(file.name);
    if (imageOnly && !isImage) continue;
    if (isImage) {
      const dataUrl = await new Promise((resolve) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result || ''));
        reader.onerror = () => resolve('');
        reader.readAsDataURL(file);
      });
      ui.attachments.push({ id: cryptoRandom(), name: file.name, kind: 'image', size: file.size, mime: file.type || '', dataUrl });
    } else if (file.size <= 200_000 && !/\.(zip|tar|gz|bin|exe|pdf|docx|xlsx|pptx)$/i.test(file.name)) {
      const content = await file.text();
      ui.attachments.push({ id: cryptoRandom(), name: file.name, kind: 'text', size: file.size, mime: file.type || '', content: content.slice(0, 20000) });
    } else {
      ui.attachments.push({ id: cryptoRandom(), name: file.name, kind: 'file', size: file.size, path: file.path || '' });
    }
  }
  renderComposer();
  scheduleDraftSave();
}

function cryptoRandom() {
  if (window.crypto && crypto.randomUUID) return crypto.randomUUID();
  return 'a' + Math.random().toString(36).slice(2, 12);
}

function questionValue(qid) {
  const selected = ui.questionSelections[qid];
  if (Array.isArray(selected) && selected.length) return selected;
  if (typeof selected === 'string' && selected) return selected;
  const input = document.querySelector(`[data-question-input="${CSS.escape(qid)}"]`);
  return input && input.value.trim() ? input.value.trim() : '';
}

async function answerQuestion(skip = false) {
  if (!ui.question) return;
  const id = ui.question.id;
  const answers = {};
  if (!skip) {
    for (const q of ui.question.questions || []) {
      const qid = q.id || q.question;
      const value = questionValue(qid);
      if (value) answers[qid] = value;
    }
  }
  ui.question = null;
  ui.questionSelections = {};
  renderComposer();
  try { await call('question:answer', { id, answers, skipped: !!skip }); } catch (error) { showToast(error.message, 'error'); }
}

async function loadMelonModelsForPicker() {
  ui.modelPickerLoading = true;
  renderOverlays();
  try {
    const result = await call('models:list', { providerID: null, force: false });
    ui.modelPickerMelon = result.models && result.models.length ? result.models : ui.modelPickerMelon;
  } catch {}
  ui.modelPickerLoading = false;
  renderOverlays();
}

async function fetchProviderModelsIntoPicker(providerID) {
  try {
    const result = await call('models:list', { providerID, force: true });
    if (result.source === 'error') {
      showToast(result.error || 'Не удалось загрузить модели', 'error');
      if (!ui.modelPickerProviders[providerID] || !ui.modelPickerProviders[providerID].length) {
        const provider = state.data.config.providers.find((p) => p.id === providerID);
        ui.modelPickerProviders[providerID] = (provider && provider.models || []).map((id) => ({ id }));
      }
    } else {
      ui.modelPickerProviders[providerID] = result.models || [];
      showToast(`Моделей загружено: ${(result.models || []).length}`, 'success');
    }
  } catch (error) { showToast(error.message, 'error'); }
  renderOverlays();
}

function readProviderEditorFields() {
  const editor = ui.providerEditor;
  if (!editor) return;
  const name = document.getElementById('providerName');
  const baseURL = document.getElementById('providerBaseURL');
  const apiKey = document.getElementById('providerApiKey');
  const models = document.getElementById('providerModels');
  if (name) editor.name = name.value;
  if (baseURL) editor.baseURL = baseURL.value;
  if (apiKey) editor.apiKey = apiKey.value;
  if (models) editor.modelsText = models.value;
}

function readMcpEditorFields() {
  const editor = ui.mcpEditor;
  if (!editor) return;
  const get = (id) => document.getElementById(id);
  if (get('mcpId')) editor.id = get('mcpId').value;
  if (get('mcpName')) editor.name = get('mcpName').value;
  if (get('mcpUrl')) editor.url = get('mcpUrl').value;
  if (get('mcpCommand')) editor.command = get('mcpCommand').value;
  if (get('mcpArgs')) editor.argumentsText = get('mcpArgs').value;
  if (get('mcpEnv')) editor.environmentText = get('mcpEnv').value;
  if (get('mcpCwd')) editor.cwd = get('mcpCwd').value;
  if (get('mcpToken')) editor.token = get('mcpToken').value;
}

async function verifyAccountCode() {
  const auth = ui.accountAuth;
  if (!auth.challengeID) return;
  const input = document.getElementById('accountCode');
  const code = input ? input.value.trim() : auth.code;
  if (!/^\d{6}$/.test(code)) { auth.error = 'Введите шестизначный код из письма.'; renderOverlays(); return; }
  auth.loading = true; auth.error = ''; auth.message = 'Проверяю код…';
  renderOverlays();
  try {
    const result = await call('account:verify-otp', { challengeID: auth.challengeID, code });
    auth.loading = false;
    if (result.outcome === 'signedIn') {
      auth.step = 'email'; auth.challengeID = null; auth.flowToken = null; auth.code = ''; auth.message = 'Вход выполнен';
      showToast('Вход выполнен', 'success');
    } else if (result.outcome === 'twoFactor') {
      auth.step = '2fa'; auth.flowToken = result.flowToken; auth.message = 'Введите код двухфакторной защиты'; auth.error = '';
    } else {
      auth.step = '2fa'; auth.flowToken = result.flowToken; auth.message = 'Аккаунт защищён passkey — подтвердите вход на melon.su или введите код 2FA'; auth.error = '';
    }
  } catch (error) {
    auth.loading = false; auth.error = error.message; auth.message = '';
  }
  renderOverlays();
}

async function verifyAccount2FA() {
  const auth = ui.accountAuth;
  if (!auth.flowToken) return;
  const input = document.getElementById('account2faCode');
  const code = input ? input.value.trim() : '';
  if (!/^\d{6}$/.test(code)) { auth.error = 'Введите шестизначный код.'; renderOverlays(); return; }
  auth.loading = true; auth.error = ''; auth.message = 'Проверяю…'; renderOverlays();
  try {
    await call('account:verify-2fa', { flowToken: auth.flowToken, code });
    auth.loading = false; auth.step = 'email'; auth.flowToken = null; auth.challengeID = null; auth.message = 'Вход выполнен'; auth.error = '';
    showToast('Вход выполнен', 'success');
  } catch (error) {
    auth.loading = false; auth.error = error.message; auth.message = '';
  }
  renderOverlays();
}

async function handleAction(action, target, event) {
  if (!action) return;
  if (!['plus-toggle', 'access-open', 'model-picker-open', 'context-item'].includes(action)) {
    if (ui.plusOpen || ui.accessOpen || ui.contextMenu) {
      ui.plusOpen = false; ui.accessOpen = false; ui.contextMenu = null;
      renderOverlays();
    }
  }
  try {
    switch (action) {
      case 'new-chat':
        await saveDraftNow();
        await call('thread:new', null);
        ui.rightPanel = null;
        renderAll();
        focusComposer();
        break;
      case 'toggle-sidebar':
        ui.sidebarVisible = !ui.sidebarVisible;
        renderAll();
        break;
      case 'open-panel':
        await openRightPanel(target.dataset.panel);
        break;
      case 'set-panel':
        await openRightPanel(target.dataset.panel);
        break;
      case 'close-right-panel':
        ui.rightPanel = null;
        renderAll();
        break;
      case 'toggle-right-panel':
        await openRightPanel(ui.rightPanel ? null : 'files');
        break;
      case 'open-settings':
        ui.settingsOpen = true;
        ui.settingsTab = ui.settingsTab || 'general';
        ui.modelPickerOpen = false;
        if (!ui.appInfo) call('app:info').then((info) => { ui.appInfo = info; if (ui.settingsOpen) renderOverlays(); }).catch(() => {});
        renderOverlays();
        break;
      case 'close-settings':
        ui.settingsOpen = false;
        ui.providerEditor = null;
        ui.mcpEditor = null;
        renderOverlays();
        break;
      case 'settings-tab':
        ui.settingsTab = target.dataset.tab;
        renderOverlays();
        break;
      case 'project-add': {
        const project = await call('project:add-dialog');
        if (project) { showToast(`Проект «${project.name}» открыт`, 'success'); renderAll(); }
        break;
      }
      case 'project-select':
        await saveDraftNow();
        await call('project:select', target.dataset.id);
        break;
      case 'project-new-chat':
        await saveDraftNow();
        await call('project:select', target.dataset.id);
        await call('thread:new', target.dataset.id);
        ui.rightPanel = null;
        renderAll();
        focusComposer();
        break;
      case 'project-remove':
        event.stopPropagation();
        showConfirmModal({
          title: 'Убрать проект из списка?',
          message: 'Файлы на диске останутся на месте. Чаты проекта перейдут в рабочую область.',
          confirmLabel: 'Убрать',
          onConfirm: async () => { await call('project:remove', target.dataset.id); showToast('Проект убран из списка', 'info'); }
        });
        break;
      case 'thread-select':
        await saveDraftNow();
        await call('thread:select', target.dataset.id);
        ui.rightPanel = null;
        renderAll();
        break;
      case 'toggle-archive':
        ui.archiveOpen = !ui.archiveOpen;
        renderSidebar();
        break;
      case 'sidebar-search-clear':
        ui.search = '';
        renderSidebar();
        break;
      case 'hero-connect':
        ui.settingsOpen = true;
        ui.settingsTab = 'general';
        renderOverlays();
        break;
      case 'quick-prompt': {
        const input = document.getElementById('composerInput');
        ui.composerDraft = target.dataset.text || '';
        if (input) { input.value = ui.composerDraft; autoResizeComposer(); input.focus(); }
        updateSendButtonOnly();
        scheduleDraftSave();
        break;
      }
      case 'send': {
        const thread = currentThread();
        const hasContent = !!ui.composerDraft.trim() || !!ui.attachments.length;
        if (thread && isAgentRunning(thread.id) && !hasContent) {
          await call('chat:stop', thread.id);
        } else {
          await sendComposer();
        }
        break;
      }
      case 'retry-turn':
        await call('chat:retry', target.dataset.thread || null);
        break;
      case 'continue-turn':
        await call('chat:continue', target.dataset.thread || null);
        break;
      case 'copy-diagnostics': {
        try {
          const text = await call('system:diagnostics');
          await copyText(String(text || ''), 'Диагностика скопирована');
        } catch (error) { showToast(error.message, 'error'); }
        break;
      }
      case 'open-logs': {
        try {
          const file = await call('system:open-logs');
          if (!file) showToast('Журнал ещё не создан', 'info');
        } catch (error) { showToast(error.message, 'error'); }
        break;
      }
      case 'copy-code': {
        const block = target.closest('.code-block');
        const code = block ? block.querySelector('code') : null;
        if (code) await copyText(code.textContent || '', 'Код скопирован');
        break;
      }
      case 'open-full-output': {
        if (target.dataset.path) {
          try { await call('shell:open-path', target.dataset.path); } catch (error) { showToast(error.message, 'error'); }
        }
        break;
      }
      case 'save-ui-scale': {
        const select = document.getElementById('generalUiScale');
        try {
          await call('config:update', { uiScale: Number(select ? select.value : 100) });
          showToast('Масштаб интерфейса сохранён', 'success');
        } catch (error) { showToast(error.message, 'error'); }
        break;
      }
      case 'save-max-steps': {
        const input = document.getElementById('generalMaxSteps');
        try {
          await call('config:update', { maxToolSteps: Number(input ? input.value : 32) });
          showToast('Лимит шагов агента сохранён', 'success');
          renderAll(); renderOverlays();
        } catch (error) { showToast(error.message, 'error'); }
        break;
      }
      case 'file-search-toggle': if (typeof openFileFind === 'function') openFileFind(); break;
      case 'file-find-next': if (typeof fileFindStep === 'function') fileFindStep(1); break;
      case 'file-find-prev': if (typeof fileFindStep === 'function') fileFindStep(-1); break;
      case 'find-next': if (typeof chatFindStep === 'function') chatFindStep(1); break;
      case 'find-prev': if (typeof chatFindStep === 'function') chatFindStep(-1); break;
      case 'find-close': if (typeof closeChatFind === 'function') closeChatFind(); break;
      case 'error-open-settings':
        await handleAction('open-settings', target, event);
        break;
      case 'scroll-bottom': {
        const content = document.getElementById('content');
        if (content) content.scrollTo({ top: content.scrollHeight, behavior: 'smooth' });
        break;
      }
      case 'command-palette-open':
        openCommandPalette();
        break;
      case 'command-palette-close':
        ui.commandPaletteOpen = false;
        renderOverlays();
        focusComposer();
        break;
      case 'command-run':
        await runCommandPalette(target.dataset.command, target);
        break;
      case 'onboarding-open-settings':
        ui.settingsOpen = true;
        ui.settingsTab = 'general';
        await handleAction('open-settings', target, event);
        break;
      case 'onboarding-open-project':
        await handleAction('project-add', target, event);
        break;
      case 'onboarding-open-model':
        await handleAction('model-picker-open', target, event);
        break;
      case 'onboarding-done':
        try { localStorage.setItem('melonHarness.onboardingDone', '1'); } catch {}
        ui.onboardingDismissed = true;
        renderOverlays();
        focusComposer();
        break;
      case 'quick-start':
        ui.settingsOpen = true;
        ui.settingsTab = 'general';
        renderOverlays();
        break;
      case 'copy-message': {
        const thread = currentThread();
        const message = thread && thread.messages.find((m) => m.id === target.dataset.id);
        if (message) await copyText(message.text || '', 'Сообщение скопировано');
        break;
      }
      case 'speak-message': {
        const thread = currentThread();
        const message = thread && thread.messages.find((m) => m.id === target.dataset.id);
        if (!message || !('speechSynthesis' in window)) { showToast('Синтез речи недоступен в системе', 'info'); break; }
        if (window.speechSynthesis.speaking) { window.speechSynthesis.cancel(); break; }
        const text = String(message.text || '').replace(/```[\s\S]*?```/g, ' ').replace(/[#*`_>]/g, '').trim();
        if (!text) break;
        const utterance = new SpeechSynthesisUtterance(text);
        utterance.lang = 'ru-RU';
        window.speechSynthesis.speak(utterance);
        break;
      }
      case 'plus-toggle': {
        const rect = target.getBoundingClientRect();
        ui.plusPos = { left: rect.left, bottom: window.innerHeight - rect.top + 8 };
        ui.plusOpen = !ui.plusOpen;
        ui.accessOpen = false;
        ui.modelPickerOpen = false;
        renderOverlays();
        break;
      }
      case 'plus-action': {
        const kind = target.dataset.kind;
        ui.plusOpen = false;
        renderOverlays();
        if (kind === 'photo') document.getElementById('attachImageInput').click();
        else if (kind === 'file') document.getElementById('attachFileInput').click();
        else if (kind === 'project') await handleAction('project-add', target, event);
        else if (kind === 'new-chat') await handleAction('new-chat', target, event);
        else if (kind === 'clear-dialog') {
          const thread = currentThread();
          if (thread && thread.messages.length) {
            showConfirmModal({
              title: 'Очистить диалог?',
              message: 'Сообщения, задачи и цель этого чата будут удалены.',
              confirmLabel: 'Очистить',
              onConfirm: async () => { await call('thread:clear', thread.id); showToast('Диалог очищен', 'info'); }
            });
          }
        }
        break;
      }
      case 'remove-attachment':
        ui.attachments = ui.attachments.filter((a) => a.id !== target.dataset.id);
        scheduleDraftSave();
        renderComposer();
        break;
      case 'model-picker-open':
        ui.modelPickerOpen = true;
        ui.modelPickerProvider = null;
        ui.plusOpen = false;
        ui.accessOpen = false;
        if (!ui.modelPickerMelon) ui.modelPickerMelon = (state.runtime && state.runtime.models) || [];
        renderOverlays();
        loadMelonModelsForPicker();
        break;
      case 'model-picker-close':
        ui.modelPickerOpen = false;
        renderOverlays();
        break;
      case 'model-picker-page':
        ui.modelPickerProvider = target.dataset.page || null;
        renderOverlays();
        if (ui.modelPickerProvider && ui.modelPickerProvider !== 'melon' && !(ui.modelPickerProviders[ui.modelPickerProvider] || []).length) {
          const provider = (state.data.config.providers || []).find((p) => p.id === ui.modelPickerProvider);
          if (provider && (!provider.models || !provider.models.length)) fetchProviderModelsIntoPicker(ui.modelPickerProvider).catch(() => {});
        }
        break;
      case 'model-picker-back':
        ui.modelPickerProvider = null;
        renderOverlays();
        break;
      case 'model-picker-refresh':
        loadMelonModelsForPicker().catch(() => {});
        break;
      case 'model-picker-manual': {
        const input = document.getElementById('pickerManualModel');
        const value = input ? input.value.trim() : '';
        if (!value) { showToast('Введите ID модели', 'error'); break; }
        const providerID = ui.modelPickerProvider && ui.modelPickerProvider !== 'melon' ? ui.modelPickerProvider : null;
        await call('model:select', { modelID: value, providerID });
        ui.modelPickerOpen = false;
        ui.modelPickerProvider = null;
        renderAll();
        showToast('Модель выбрана: ' + value, 'success');
        break;
      }
      case 'model-pick': {
        const providerID = target.dataset.provider || null;
        const modelID = target.dataset.model;
        await call('model:select', { modelID, providerID });
        ui.modelPickerOpen = false;
        ui.modelPickerProvider = null;
        renderAll();
        showToast('Модель выбрана: ' + modelTitle(modelID, providerID), 'success');
        break;
      }
      case 'pick-provider-load':
        await fetchProviderModelsIntoPicker(target.dataset.id);
        break;
      case 'access-open': {
        const rect = target.getBoundingClientRect();
        ui.accessPos = { left: rect.left, bottom: window.innerHeight - rect.top + 8 };
        ui.accessOpen = !ui.accessOpen;
        ui.plusOpen = false;
        ui.modelPickerOpen = false;
        renderOverlays();
        break;
      }
      case 'access-set':
        await call('config:update', { accessMode: target.dataset.mode });
        ui.accessOpen = false;
        renderAll();
        showToast('Режим доступа изменён', 'success');
        break;
      case 'toggle-chat-mode': {
        const thread = currentThread();
        if (!thread) { showToast('Откройте чат, чтобы включить режим чата', 'info'); break; }
        const updated = await call('thread:toggle-chat-mode', thread.id);
        showToast(updated.chatMode ? 'Режим чата: инструменты отключены' : 'Режим агента: инструменты включены', 'info');
        break;
      }
      case 'toggle-plan-mode': {
        const next = !state.data.config.planMode;
        await call('config:update', { planMode: next });
        const thread = currentThread();
        if (next && thread) await call('thread:update', { id: thread.id, patch: { planApproved: false } });
        showToast(next ? 'Plan Mode включён' : 'Plan Mode выключен', 'info');
        renderOverlays();
        break;
      }
      case 'set-reasoning-effort': {
        const value = target.dataset.value || '';
        await call('config:update', { reasoningEffort: value });
        renderOverlays();
        showToast(value ? 'Рассуждения: ' + value : 'Рассуждения: авто', 'info');
        break;
      }
      case 'toggle-config': {
        const key = target.dataset.key;
        const current = state.data.config[key];
        await call('config:update', { [key]: !current });
        break;
      }
      case 'save-connection': {
        const baseURL = document.getElementById('generalBaseURL').value.trim();
        const apiKey = document.getElementById('generalApiKey').value.trim();
        await call('config:update', { baseURL, apiKey });
        ui.connectionMessage = 'Настройки подключения сохранены';
        ui.connectionOK = true;
        showToast('Настройки сохранены', 'success');
        renderOverlays();
        break;
      }
      case 'test-connection': {
        ui.connectionMessage = 'Проверяю подключение…';
        ui.connectionOK = null;
        renderTopbar();
        renderOverlays();
        const result = await call('connection:test');
        ui.connectionMessage = result.message;
        ui.connectionOK = result.ok;
        showToast(result.message, result.ok ? 'success' : 'error');
        renderAll();
        break;
      }
      case 'copy-general-key': {
        const input = document.getElementById('generalApiKey');
        await copyText(input ? input.value : state.data.config.apiKey || '', 'Ключ скопирован');
        break;
      }
      case 'copy-api-key': {
        const input = document.getElementById('accountApiKey');
        await copyText(input ? input.value : state.data.config.apiKey || '', 'Ключ скопирован');
        break;
      }
      case 'use-manual-model': {
        const value = document.getElementById('manualModel').value.trim();
        if (!value) { showToast('Введите ID модели', 'error'); break; }
        await call('model:select', { modelID: value, providerID: null });
        showToast('Модель выбрана: ' + value, 'success');
        renderAll();
        break;
      }
      case 'check-updates': {
        const result = await call('update:check', true);
        if (result.available) showToast(`Доступно обновление ${result.version}`, 'accent');
        else if (result.phase && result.phase.state === 'uptodate') showToast('Установлена последняя версия', 'success');
        else showToast((result.phase && result.phase.message) || 'Не удалось проверить обновления', 'error');
        ui.updatePhase = result.phase || { state: 'idle' };
        renderAll();
        break;
      }
      case 'install-update': {
        ui.updatePhase = { state: 'working', text: 'Скачиваю обновление…' };
        renderAll();
        const result = await call('update:install');
        if (result && result.installed) showToast('Устанавливаю обновление и перезапускаю…', 'success');
        else if (result && result.file) showToast('Обновление скачано: ' + result.file, 'success');
        renderAll();
        break;
      }
      case 'account-send-code': {
        const input = document.getElementById('accountEmail');
        const email = input ? input.value.trim() : ui.accountAuth.email;
        ui.accountAuth.email = email;
        ui.accountAuth.loading = true; ui.accountAuth.error = ''; ui.accountAuth.message = 'Отправляю код…';
        renderOverlays();
        try {
          const challenge = await call('account:start-otp', { email });
          ui.accountAuth.challengeID = challenge.challengeID;
          ui.accountAuth.step = 'email';
          ui.accountAuth.message = 'Код отправлен на почту. Проверьте входящие.';
        } catch (error) { ui.accountAuth.error = error.message; ui.accountAuth.message = ''; }
        ui.accountAuth.loading = false;
        renderOverlays();
        break;
      }
      case 'account-verify-code':
        await verifyAccountCode();
        break;
      case 'account-verify-2fa':
        await verifyAccount2FA();
        break;
      case 'account-refresh':
        try { await call('account:refresh'); showToast('Аккаунт обновлён', 'success'); } catch (error) { showToast(error.message, 'error'); }
        break;
      case 'account-checkin':
        try { await call('account:checkin'); showToast('Чек Ин выполнен', 'success'); renderOverlays(); } catch (error) { showToast(error.message, 'error'); }
        break;
      case 'account-signout':
        try { await call('account:signout'); showToast('Вы вышли из аккаунта', 'info'); renderOverlays(); } catch (error) { showToast(error.message, 'error'); }
        break;
      case 'provider-add':
        ui.providerEditor = { id: null, name: '', baseURL: '', apiKey: '', modelsText: '', enabled: true };
        ui.providerFetch = null;
        renderOverlays();
        break;
      case 'provider-edit': {
        const provider = state.data.config.providers.find((p) => p.id === target.dataset.id);
        if (!provider) break;
        ui.providerEditor = { id: provider.id, name: provider.name || '', baseURL: provider.baseURL || '', apiKey: provider.apiKey || '', modelsText: (provider.models || []).join('\n'), enabled: provider.enabled !== false };
        ui.providerFetch = null;
        renderOverlays();
        break;
      }
      case 'provider-delete': {
        const id = target.dataset.id;
        const provider = state.data.config.providers.find((p) => p.id === id);
        showConfirmModal({
          title: 'Удалить провайдера?',
          message: `Провайдер «${provider ? provider.name : id}» и его список моделей будут удалены.`,
          confirmLabel: 'Удалить',
          onConfirm: async () => { await call('provider:delete', id); showToast('Провайдер удалён', 'info'); }
        });
        break;
      }
      case 'provider-editor-toggle':
        if (ui.providerEditor) { ui.providerEditor.enabled = !ui.providerEditor.enabled; renderOverlays(); }
        break;
      case 'provider-fetch-models': {
        readProviderEditorFields();
        const editor = ui.providerEditor;
        if (!editor || !editor.baseURL.trim()) { showToast('Укажите Base URL провайдера', 'error'); break; }
        ui.providerFetch = { ok: true, message: 'Загружаю модели…' };
        renderOverlays();
        const result = await call('models:list', { providerID: editor.id || undefined, force: true, baseURL: editor.baseURL.trim(), apiKey: editor.apiKey || '' });
        if (result.source === 'error') {
          ui.providerFetch = { ok: false, message: result.error || 'Не удалось загрузить модели' };
        } else {
          const models = (result.models || []).map((m) => m.id);
          editor.modelsText = models.join('\n');
          ui.providerFetch = { ok: true, message: `Загружено моделей: ${models.length}` };
          showToast(`Моделей загружено: ${models.length}`, 'success');
        }
        renderOverlays();
        break;
      }
      case 'provider-save': {
        readProviderEditorFields();
        const editor = ui.providerEditor;
        if (!editor) break;
        const existing = editor.id ? state.data.config.providers.find((p) => p.id === editor.id) : null;
        const models = editor.modelsText.split(/[\n,]+/).map((s) => s.trim()).filter(Boolean);
        const saved = await call('provider:save', {
          id: editor.id || undefined,
          name: editor.name.trim() || 'Провайдер',
          baseURL: editor.baseURL.trim(),
          apiKey: editor.apiKey || '',
          models,
          selectedModel: (existing && existing.selectedModel) || models[0] || '',
          enabled: editor.enabled !== false
        });
        ui.providerEditor = null;
        ui.providerFetch = null;
        showToast(`Провайдер «${saved.name}» сохранён`, 'success');
        renderAll();
        renderOverlays();
        break;
      }
      case 'provider-cancel':
        ui.providerEditor = null;
        ui.providerFetch = null;
        renderOverlays();
        break;
      case 'plugin-toggle': {
        const plugin = (state.runtime.plugins || []).find((p) => p.id === target.dataset.id);
        if (!plugin) break;
        await call('plugin:toggle', { id: plugin.id, enabled: !plugin.enabled });
        showToast(`Плагин «${plugin.title}» ${!plugin.enabled ? 'включён' : 'выключен'}`, 'info');
        break;
      }
      case 'mcp-add-preset':
        try {
          const server = await call('mcp:add-preset', target.dataset.id);
          showToast(`Коннектор «${server.name || server.id}» добавлен`, 'success');
          renderOverlays();
        } catch (error) { showToast(error.message, 'error'); }
        break;
      case 'mcp-import-codex':
        try {
          const summary = await call('mcp:import-codex');
          ui.mcpMessage = 'Codex: ' + summary.message;
          ui.mcpError = (summary.errors || []).length > 0;
          showToast(ui.mcpMessage, ui.mcpError ? 'info' : 'success');
          renderOverlays();
        } catch (error) { ui.mcpMessage = error.message; ui.mcpError = true; renderOverlays(); showToast(error.message, 'error'); }
        break;
      case 'mcp-import-claude':
        try {
          const summary = await call('mcp:import-claude');
          ui.mcpMessage = 'Claude: ' + summary.message;
          ui.mcpError = (summary.errors || []).length > 0;
          showToast(ui.mcpMessage, ui.mcpError ? 'info' : 'success');
          renderOverlays();
        } catch (error) { ui.mcpMessage = error.message; ui.mcpError = true; renderOverlays(); showToast(error.message, 'error'); }
        break;
      case 'mcp-add':
        ui.mcpEditor = { originalId: null, id: '', name: '', url: '', command: '', argumentsText: '', environmentText: '', cwd: '', token: '', enabled: true };
        renderOverlays();
        break;
      case 'mcp-edit': {
        const server = (state.runtime.mcpServers || []).find((s) => s.id === target.dataset.id);
        if (!server) break;
        ui.mcpEditor = {
          originalId: server.id,
          id: server.id,
          name: server.name || '',
          url: server.url || '',
          command: server.command || '',
          argumentsText: (server.arguments || []).join('\n'),
          environmentText: Object.entries(server.environment || {}).map(([k, v]) => `${k}=${v}`).join('\n'),
          cwd: server.cwd || '',
          token: server.token || '',
          enabled: server.enabled !== false
        };
        renderOverlays();
        break;
      }
      case 'mcp-delete': {
        const id = target.dataset.id;
        showConfirmModal({
          title: 'Удалить MCP-сервер?',
          message: `Сервер «${id}» будет удалён из mcp.json.`,
          confirmLabel: 'Удалить',
          onConfirm: async () => { await call('mcp:delete', id); showToast('MCP-сервер удалён', 'info'); }
        });
        break;
      }
      case 'mcp-editor-toggle':
        if (ui.mcpEditor) { ui.mcpEditor.enabled = !ui.mcpEditor.enabled; renderOverlays(); }
        break;
      case 'mcp-save': {
        readMcpEditorFields();
        const editor = ui.mcpEditor;
        if (!editor) break;
        const environment = {};
        let envError = '';
        for (const line of editor.environmentText.split(/\r?\n/)) {
          const trimmed = line.trim();
          if (!trimmed) continue;
          const eq = trimmed.indexOf('=');
          const key = eq > 0 ? trimmed.slice(0, eq).trim() : '';
          if (!key || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) {
            envError = 'Переменные окружения должны быть KEY=VALUE (латиница, цифры, _): ' + trimmed;
            break;
          }
          environment[key] = trimmed.slice(eq + 1).trim();
        }
        if (envError) { showToast(envError, 'error'); break; }
        const server = {
          id: editor.id.trim(),
          name: editor.name.trim(),
          url: editor.url.trim(),
          command: editor.command.trim(),
          arguments: editor.argumentsText.split(/\r?\n/).map((s) => s.trim()).filter(Boolean),
          environment: Object.keys(environment).length ? environment : null,
          cwd: editor.cwd.trim(),
          token: editor.token.trim(),
          enabled: editor.enabled !== false
        };
        try {
          if (editor.originalId && editor.originalId !== server.id) await call('mcp:delete', editor.originalId);
          await call('mcp:save', server);
          ui.mcpEditor = null;
          showToast(`MCP-сервер «${server.name || server.id}» сохранён`, 'success');
          renderAll();
          renderOverlays();
        } catch (error) { showToast(error.message, 'error'); }
        break;
      }
      case 'mcp-cancel':
        ui.mcpEditor = null;
        renderOverlays();
        break;
      case 'file-click':
        if (target.dataset.dir === '1') await loadDirectory(target.dataset.path);
        else await openFile(target.dataset.path);
        break;
      case 'file-back':
        ui.files.file = null;
        renderRightPanel(true);
        break;
      case 'file-refresh':
        await loadDirectory(ui.files.path || '');
        break;
      case 'file-up': {
        const current = ui.files.path || '';
        const parts = current.split('/').filter(Boolean);
        parts.pop();
        await loadDirectory(parts.join('/'));
        break;
      }
      case 'file-new-file':
      case 'file-new-folder': {
        const isDir = action === 'file-new-folder';
        const base = ui.files.path || '';
        showPromptModal({
          title: isDir ? 'Новая папка' : 'Новый файл',
          placeholder: isDir ? 'имя-папки' : 'имя-файла.txt',
          confirmLabel: 'Создать',
          onSubmit: async (value) => {
            const name = String(value || '').trim();
            if (!name) return;
            await call('file:create', { path: base ? base + '/' + name : name, isDir });
            await loadDirectory(base);
            showToast(isDir ? 'Папка создана' : 'Файл создан', 'success');
          }
        });
        break;
      }
      case 'file-save':
        await saveCurrentFile();
        break;
      case 'file-delete': {
        if (!ui.files.file) break;
        const pathToDelete = ui.files.file.path;
        showConfirmModal({
          title: 'Удалить файл?',
          message: `Файл «${pathToDelete}» будет удалён с диска.`,
          confirmLabel: 'Удалить',
          danger: true,
          onConfirm: async () => {
            await call('file:delete', pathToDelete);
            ui.files.file = null;
            await loadDirectory(ui.files.path || '');
            showToast('Файл удалён', 'info');
          }
        });
        break;
      }
      case 'browser-external': {
        const url = normalizeBrowserInput((document.getElementById('browserURLInput') || {}).value || ui.browserURL || '');
        if (url) await call('shell:open-external', url);
        break;
      }
      case 'browser-go': {
        const input = document.getElementById('browserURLInput');
        const value = input ? input.value.trim() : '';
        if (!value) break;
        const normalized = normalizeBrowserInput(value);
        if (!normalized) { showToast('Введите http(s)-ссылку', 'error'); break; }
        if (ui.rightPanel !== 'browser') { ui.rightPanel = 'browser'; renderAll(); renderRightPanel(true); }
        const webview = document.getElementById('browserWebview');
        if (webview) { try { webview.loadURL(normalized); } catch {} }
        ui.browserURL = normalized;
        break;
      }
      case 'browser-back':
      case 'browser-forward':
      case 'browser-reload': {
        const webview = document.getElementById('browserWebview');
        if (!webview) { renderRightPanel(true); break; }
        try {
          if (action === 'browser-back' && webview.canGoBack()) webview.goBack();
          else if (action === 'browser-forward' && webview.canGoForward()) webview.goForward();
          else if (action === 'browser-reload') webview.reload();
        } catch {}
        break;
      }
      case 'changes-refresh':
        await loadChanges();
        break;
      case 'copy-diff':
        if (ui.changes && ui.changes.diff) await copyText(ui.changes.diff, 'Diff скопирован');
        else showToast('Diff пуст', 'info');
        break;
      case 'terminal-new':
        await ensureTerminal(true);
        break;
      case 'terminal-close':
        if (!ui.terminal.id) break;
        try { await call('terminal:close', ui.terminal.id); } catch {}
        ui.terminal = { id: null, output: '', loading: false };
        renderRightPanel(true);
        break;
      case 'terminal-send':
        await sendTerminalInput();
        break;
      case 'terminal-ctrl-c':
        if (!ui.terminal.id) break;
        try { await call('terminal:signal', { id: ui.terminal.id, signal: 'INT' }); } catch (error) { showToast(error.message, 'error'); }
        break;
      case 'question-option': {
        if (!ui.question) break;
        const qid = target.dataset.qid;
        const value = target.dataset.value;
        const q = (ui.question.questions || []).find((item, index) => (item.id || item.question || String(index)) === qid);
        if (q && q.multi_select) {
          const current = Array.isArray(ui.questionSelections[qid]) ? [...ui.questionSelections[qid]] : [];
          const idx = current.indexOf(value);
          if (idx >= 0) current.splice(idx, 1); else current.push(value);
          ui.questionSelections[qid] = current;
        } else {
          ui.questionSelections[qid] = value;
        }
        renderQuestionCard();
        break;
      }
      case 'question-submit':
        await answerQuestion(false);
        break;
      case 'question-skip':
        await answerQuestion(true);
        break;
      case 'context-item': {
        const menu = ui.contextMenu;
        if (!menu) break;
        const item = menu.items[Number(target.dataset.index)];
        ui.contextMenu = null;
        renderOverlays();
        if (item && item.run) await item.run();
        break;
      }
      case 'modal-confirm':
        await confirmModal();
        break;
      case 'modal-cancel':
        cancelModal();
        break;
      default:
        break;
    }
  } catch (error) {
    showToast(error.message || String(error), 'error');
  }
}

/* ---------------------------- Event wiring ---------------------------- */

document.addEventListener('click', (event) => {
  const externalLink = event.target.closest('a[data-external]');
  if (externalLink) {
    event.preventDefault();
    const url = externalLink.dataset.external || externalLink.href || '';
    if (/^https?:\/\//i.test(url)) call('shell:open-external', url).catch((error) => showToast(error.message, 'error'));
    return;
  }
  const target = event.target.closest('[data-action]');
  if (target) {
    event.preventDefault();
    event.stopPropagation();
    handleAction(target.dataset.action, target, event);
    return;
  }
  const menu = event.target.closest('.floating-menu');
  if (!menu && (ui.plusOpen || ui.accessOpen || ui.contextMenu)) {
    ui.plusOpen = false;
    ui.accessOpen = false;
    ui.contextMenu = null;
    renderOverlays();
    return;
  }
  const overlay = event.target.closest('[data-overlay]');
  if (overlay && event.target === overlay) {
    if (overlay.dataset.overlay === 'settings') {
      ui.settingsOpen = false;
      ui.providerEditor = null;
      ui.mcpEditor = null;
      renderOverlays();
    } else if (overlay.dataset.overlay === 'model-picker') {
      ui.modelPickerOpen = false;
      renderOverlays();
    } else if (overlay.dataset.overlay === 'modal') {
      cancelModal();
    }
  }
});

document.addEventListener('contextmenu', (event) => {
  const row = event.target.closest('[data-thread-menu]');
  if (!row) return;
  event.preventDefault();
  openThreadMenu(row.dataset.threadMenu, event.clientX, event.clientY);
});

document.addEventListener('input', (event) => {
  const target = event.target;
  if (target.id === 'composerInput') {
    ui.composerDraft = target.value;
    autoResizeComposer();
    updateSendButtonOnly();
    scheduleDraftSave();
  } else if (target.id === 'sidebarSearch') {
    // handled by sidebar listener
  } else if (target.id === 'commandInput') {
    ui.commandQuery = target.value;
    updateCommandPaletteList();
  }
});

function trapOverlayFocus(event) {
  const overlays = [...document.querySelectorAll('[data-overlay]')].filter((el) => el.offsetParent !== null || el.getClientRects().length);
  const active = overlays[overlays.length - 1];
  if (!active) return false;
  const focusable = [...active.querySelectorAll('button, [href], input, textarea, select, [tabindex]:not([tabindex="-1"])')]
    .filter((el) => !el.disabled && el.offsetParent !== null);
  if (!focusable.length) return false;
  const first = focusable[0];
  const last = focusable[focusable.length - 1];
  if (event.shiftKey && (document.activeElement === first || !active.contains(document.activeElement))) {
    event.preventDefault();
    last.focus();
    return true;
  }
  if (!event.shiftKey && (document.activeElement === last || !active.contains(document.activeElement))) {
    event.preventDefault();
    first.focus();
    return true;
  }
  return false;
}

document.addEventListener('keydown', (event) => {
  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'f') {
    const active = document.activeElement;
    if (active && active.id === 'fileEditor') {
      event.preventDefault();
      if (typeof openFileFind === 'function') openFileFind();
      return;
    }
    if (ui.rightPanel === 'files' && ui.files && ui.files.file && ui.files.file.kind === 'text') {
      event.preventDefault();
      if (typeof openFileFind === 'function') openFileFind();
      return;
    }
    event.preventDefault();
    if (typeof openChatFind === 'function') openChatFind();
    return;
  }
  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'k') {
    event.preventDefault();
    if (ui.commandPaletteOpen) { ui.commandPaletteOpen = false; renderOverlays(); focusComposer(); }
    else openCommandPalette();
    return;
  }
  if (ui.commandPaletteOpen) {
    if (event.key === 'Escape') { event.preventDefault(); ui.commandPaletteOpen = false; renderOverlays(); focusComposer(); return; }
    if (event.key === 'ArrowDown') { event.preventDefault(); moveCommandSelection(1); return; }
    if (event.key === 'ArrowUp') { event.preventDefault(); moveCommandSelection(-1); return; }
    if (event.key === 'Enter') {
      const selected = document.querySelector('#commandList .command-item.selected') || document.querySelector('#commandList .command-item');
      if (selected) { event.preventDefault(); runCommandPalette(selected.dataset.command); return; }
    }
  }
  const keyTarget = event.target;
  if (keyTarget && keyTarget.closest) {
    const actionable = keyTarget.closest('[role="button"][data-action]');
    if (actionable && keyTarget === actionable && (event.key === 'Enter' || event.key === ' ')) {
      event.preventDefault();
      actionable.click();
      return;
    }
    const row = keyTarget.closest('.thread-row');
    if (row && (event.key === 'ArrowDown' || event.key === 'ArrowUp')) {
      const rows = [...document.querySelectorAll('.sidebar-scroll .thread-row')];
      const index = rows.indexOf(row);
      const next = rows[index + (event.key === 'ArrowDown' ? 1 : -1)];
      if (next) { event.preventDefault(); next.focus(); }
      return;
    }
  }
  if (event.key === 'Tab') { if (trapOverlayFocus(event)) return; }
  if (event.key === 'Escape') {
    if (ui.modal) { cancelModal(); return; }
    if (ui.chatFind && ui.chatFind.open) { if (typeof closeChatFind === 'function') closeChatFind(); return; }
    if (ui.modelPickerOpen) { ui.modelPickerOpen = false; renderOverlays(); return; }
    if (ui.settingsOpen) { ui.settingsOpen = false; renderOverlays(); return; }
    if (ui.plusOpen || ui.accessOpen || ui.contextMenu) {
      ui.plusOpen = false; ui.accessOpen = false; ui.contextMenu = null; renderOverlays(); return;
    }
    if (ui.question) { answerQuestion(true); return; }
  }
  const target = event.target;
  if (target && target.id === 'composerInput') {
    if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) {
      event.preventDefault();
      sendComposer();
    }
  }
  if (target && target.id === 'modalInput' && event.key === 'Enter') {
    event.preventDefault();
    confirmModal();
  }
});

document.getElementById('attachFileInput').addEventListener('change', async (event) => {
  await attachFiles(event.target.files, false);
  event.target.value = '';
});

document.getElementById('attachImageInput').addEventListener('change', async (event) => {
  await attachFiles(event.target.files, true);
  event.target.value = '';
});

function bindBridgeEvents() {
  api.on('state:changed', (next) => {
    ui.stateRenderPending = next;
    if (ui.stateRenderFrame) return;
    ui.stateRenderFrame = requestAnimationFrame(() => {
      ui.stateRenderFrame = null;
      const pending = ui.stateRenderPending;
      ui.stateRenderPending = null;
      if (!pending) return;
      applyState(pending);
      renderAll();
    });
  });
  api.on('chat:round', () => {
    renderTopbar();
    renderComposer();
  });
  api.on('chat:progress', (payload) => {
    if (!payload) return;
    ui.agentProgress = { threadID: payload.threadID, step: payload.step, maxSteps: payload.maxSteps };
    updateAgentPhaseOnly();
    if (sectionChanged('topbar', topbarSignature())) renderTopbar();
  });
  api.on('chat:notice', (payload) => {
    if (payload && payload.message) showToast(payload.message, 'info');
  });
  api.on('chat:delta', (payload) => {
    const thread = state.data && state.data.threads.find((t) => t.id === payload.threadID);
    if (!thread) return;
    const message = thread.messages.find((m) => m.id === payload.messageID);
    if (!message) return;
    if (payload.content) message.text = (message.text || '') + payload.content;
    if (payload.reasoning) message.reasoning = (message.reasoning || '') + payload.reasoning;
    ui.lastStreamPayload = payload;
    if (ui.streamRenderTimer) return;
    const elapsed = performance.now() - (ui.streamLastRender || 0);
    const wait = Math.max(0, 33 - elapsed);
    ui.streamRenderTimer = setTimeout(() => {
      ui.streamRenderTimer = null;
      ui.streamLastRender = performance.now();
      const latest = ui.lastStreamPayload;
      if (latest) updateStreamingMessage(latest.threadID, latest.messageID);
    }, wait);
  });
  api.on('chat:tool', (payload) => {
    const thread = state.data && state.data.threads.find((t) => t.id === payload.threadID);
    if (!thread) return;
    const message = thread.messages.find((m) => m.id === payload.messageID);
    if (!message) return;
    const index = (message.toolCalls || []).findIndex((c) => c.id === payload.toolCall.id);
    if (index >= 0) message.toolCalls[index] = payload.toolCall;
    updateStreamingMessage(payload.threadID, payload.messageID);
  });
  api.on('chat:running', (payload) => {
    if (!state.runtime) state.runtime = {};
    const ids = new Set(state.runtime.runningThreadIDs || []);
    if (payload.running) ids.add(payload.threadID); else ids.delete(payload.threadID);
    state.runtime.runningThreadIDs = [...ids];
    if (payload.running) {
      if (!ui.agentRunStartedAt) ui.agentRunStartedAt = Date.now();
    } else {
      ui.agentRunStartedAt = 0;
      ui.agentProgress = null;
    }
    syncAgentPhaseTimer(payload.running);
    renderedSignatures.sidebar = '';
    renderedSignatures.topbar = '';
    renderedSignatures.chat = '';
    renderedSignatures.composer = '';
    renderSidebar();
    renderTopbar();
    renderComposer();
    if (payload.running && payload.threadID === state.data.selectedThreadID) renderChat();
  });
  api.on('chat:error', (payload) => {
    showToast(payload.message || 'Ошибка агента', 'error');
  });
  api.on('question:ask', (payload) => {
    ui.question = payload;
    ui.questionSelections = {};
    renderComposer();
  });
  api.on('question:answered', () => {
    ui.question = null;
    renderComposer();
  });
  api.on('terminal:output', (payload) => {
    if (payload.id !== ui.terminal.id) return;
    ui.terminal.output = (ui.terminal.output || '') + payload.chunk;
    if (ui.terminal.output.length > 250000) ui.terminal.output = ui.terminal.output.slice(-200000);
    const pre = document.getElementById('terminalOutput');
    if (pre) {
      pre.textContent = ui.terminal.output;
      pre.scrollTop = pre.scrollHeight;
    }
  });
  api.on('terminal:update', (info) => {
    if (!info) return;
    if (info.id === ui.terminal.id && info.closed) {
      ui.terminal = { id: null, output: '', loading: false };
      if (ui.rightPanel === 'terminal') renderRightPanel(true);
    }
    if (state.runtime) {
      const list = (state.runtime.terminals || []).filter((t) => t.id !== info.id);
      if (!info.closed) list.push({ id: info.id, title: info.title, cwd: info.cwd, running: info.running, createdAt: info.createdAt });
      state.runtime.terminals = list;
      if (ui.rightPanel === 'terminal') renderRightPanel(true);
    }
  });
  api.on('browser:show', (payload) => {
    if (!payload || !payload.url) return;
    showBrowserURL(payload.url);
  });
  api.on('jobs:changed', (jobs) => {
    if (state.runtime) state.runtime.jobs = jobs || [];
    renderTopbar();
  });
  api.on('agents:changed', (agents) => {
    ui.agents = agents || [];
  });
  api.on('update:phase', (phase) => {
    ui.updatePhase = phase || { state: 'idle' };
    if (state.runtime) {
      state.runtime.update = phase;
      if (phase && phase.state === 'available') {
        state.runtime.hasAvailableUpdate = true;
        state.runtime.availableUpdateVersion = phase.version;
      } else if (phase && (phase.state === 'uptodate' || phase.state === 'failed' || phase.state === 'idle')) {
        state.runtime.hasAvailableUpdate = false;
      }
    }
    renderRail();
    if (ui.settingsOpen) renderOverlays();
  });
  api.on('app:about', () => {
    showToast('Melon Harness ' + ((state.runtime && state.runtime.appVersion) || '0.3.0') + ' · Linux', 'accent');
  });
}

async function init() {
  if (!api) {
    document.getElementById('content').innerHTML = '<div class="panel-empty">Приложение запущено вне Electron.</div>';
    return;
  }
  bindBridgeEvents();
  try {
    applyState(await call('state:get'));
  } catch (error) {
    showToast('Не удалось загрузить состояние: ' + error.message, 'error');
    return;
  }
  try { ui.appInfo = await call('app:info'); } catch {}
  renderAll();
  syncComposerValue();
  focusComposer();
  if (state.runtime && state.runtime.recoveryNotice) {
    showToast(state.runtime.recoveryNotice, 'error');
  }
  const contentEl = document.getElementById('content');
  if (contentEl) {
    contentEl.addEventListener('scroll', () => {
      const thread = currentThread();
      if (thread) ui.chatScroll = { threadID: thread.id, top: contentEl.scrollTop };
      const button = contentEl.querySelector('.scroll-bottom');
      if (button) {
        const away = contentEl.scrollHeight - contentEl.scrollTop - contentEl.clientHeight > 220;
        button.hidden = !away;
      }
    }, { passive: true });
  }
  window.__melonReady = true;
}

init();
