'use strict';

const fs = require('fs');
const path = require('path');
const { ensureDir, formatError, truncate, sleep, uuid } = require('./util');

function normalizeBrowserURL(raw) {
  let value = String(raw || '').trim();
  if (!value) throw new Error('Не указан URL.');
  if (/^(javascript|data|about|mailto|blob):/i.test(value)) {
    throw new Error('Поддерживаются только http(s) и file-ссылки.');
  }
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(value)) {
    let parsed;
    try { parsed = new URL(value); } catch { throw new Error('Некорректный URL: ' + value); }
    if (!['http:', 'https:', 'file:'].includes(parsed.protocol)) {
      throw new Error('Поддерживаются только http(s) и file-ссылки.');
    }
    return parsed.href;
  }
  if (/^(localhost|127\.0\.0\.1|\[::1\]|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/i.test(value) || /^[^/\s]+:\d+/.test(value)) {
    return 'http://' + value;
  }
  if (value.includes(' ') || !value.includes('.')) {
    return 'https://www.google.com/search?q=' + encodeURIComponent(value);
  }
  return 'https://' + value;
}

class BrowserAutomation {
  constructor({ screenshotDir, onShow, getProxy } = {}) {
    this.screenshotDir = screenshotDir;
    this.onShow = onShow || (() => {});
    this.getProxy = getProxy || (() => '');
    this.window = null;
  }

  ensureWindow() {
    if (this.window && !this.window.isDestroyed()) return this.window;
    const { BrowserWindow } = require('electron');
    this.window = new BrowserWindow({
      show: false,
      width: 1280,
      height: 860,
      webPreferences: {
        partition: 'persist:melon-browser',
        contextIsolation: true,
        nodeIntegration: false,
        sandbox: true
      }
    });
    this.window.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    this.window.webContents.on('will-navigate', (event, url) => {
      if (/^(https?|file):\/\//i.test(url) || url === 'about:blank') return;
      event.preventDefault();
    });
    return this.window;
  }

  async waitForLoad(timeoutMs = 25000) {
    const win = this.ensureWindow();
    const contents = win.webContents;
    if (!contents.isLoading()) return;
    await new Promise((resolve) => {
      let done = false;
      const finish = () => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        try { contents.removeListener('did-finish-load', finish); } catch {}
        try { contents.removeListener('did-fail-load', finish); } catch {}
        resolve();
      };
      const timer = setTimeout(finish, timeoutMs);
      contents.once('did-finish-load', finish);
      contents.once('did-fail-load', finish);
    });
    await sleep(250);
  }

  async navigate(urlRaw, timeoutMs = 25000) {
    const url = normalizeBrowserURL(urlRaw);
    const win = this.ensureWindow();
    try {
      const proxy = String(this.getProxy() || '').trim();
      if (proxy) await win.webContents.session.setProxy({ proxyRules: proxy });
      else await win.webContents.session.setProxy({ mode: 'direct' });
    } catch {}
    try {
      await win.loadURL(url);
    } catch (error) {
      // `loadURL` rejects on aborted navigations such as downloads or redirects;
      // keep going and let the page state report what actually loaded.
      if (!/ERR_ABORTED/i.test(formatError(error))) throw new Error('Браузер: ' + formatError(error));
    }
    await this.waitForLoad(timeoutMs);
    const state = await this.execute(`(() => ({ url: location.href, title: document.title }))()`);
    return `Открыто: ${state.url || url}${state.title ? ' · ' + state.title : ''}`;
  }

  async execute(code) {
    const win = this.ensureWindow();
    try {
      return await win.webContents.executeJavaScript(code, true);
    } catch (error) {
      throw new Error('Браузер: ' + formatError(error));
    }
  }

  async snapshot() {
    const code = `(() => {
      const roots = [];
      const seen = new Set();
      const collect = (root, depth = 0) => {
        if (!root || seen.has(root) || depth > 8) return;
        seen.add(root);
        roots.push(root);
        let nodes;
        try { nodes = root.querySelectorAll('*'); } catch { return; }
        for (const el of nodes) {
          if (el.shadowRoot) collect(el.shadowRoot, depth + 1);
          if (el.tagName === 'IFRAME' || el.tagName === 'FRAME') {
            try { if (el.contentDocument) collect(el.contentDocument, depth + 1); } catch {}
          }
        }
      };
      collect(document);
      const isVisible = (el) => {
        if (!el || !el.getBoundingClientRect) return false;
        const r = el.getBoundingClientRect();
        const view = el.ownerDocument && el.ownerDocument.defaultView ? el.ownerDocument.defaultView : window;
        const s = view.getComputedStyle(el);
        return r.width > 1 && r.height > 1 && s.visibility !== 'hidden' && s.display !== 'none';
      };
      const selector = 'a[href], button, input, textarea, select, [role="button"], [role="link"], [onclick], summary';
      let ref = 0;
      for (const root of roots) {
        try { for (const old of root.querySelectorAll('[data-melon-ref]')) old.removeAttribute('data-melon-ref'); } catch {}
      }
      const lines = [];
      for (const root of roots) {
        let elements;
        try { elements = root.querySelectorAll(selector); } catch { continue; }
        for (const el of elements) {
          if (ref >= 120) break;
          if (!isVisible(el)) continue;
          const refId = 'e' + (++ref);
          el.setAttribute('data-melon-ref', refId);
          const tag = el.tagName.toLowerCase();
          const text = (el.innerText || el.value || el.getAttribute('aria-label') || el.getAttribute('placeholder') || el.getAttribute('title') || '').replace(/\\s+/g, ' ').trim().slice(0, 120);
          const extra = [];
          if (tag === 'input' || tag === 'textarea') {
            const type = el.getAttribute('type') || 'text';
            if (type !== 'text' && type !== '') extra.push('type=' + type);
            if (el.getAttribute('placeholder')) extra.push('placeholder="' + el.getAttribute('placeholder') + '"');
            if (el.value) extra.push('value="' + String(el.value).slice(0, 60) + '"');
          }
          if (tag === 'a' && el.href) extra.push('href=' + el.href.slice(0, 160));
          lines.push('[' + refId + '] ' + tag + (text ? ' «' + text + '»' : '') + (extra.length ? ' · ' + extra.join(' · ') : ''));
        }
        if (ref >= 120) break;
      }
      let frameText = '';
      for (const root of roots) {
        if (root === document) continue;
        try {
          const body = root.body || root;
          const txt = (body.innerText || '').trim();
          if (txt) frameText += '\\n' + txt;
        } catch {}
      }
      const mainText = document.body ? document.body.innerText : '';
      return {
        url: location.href,
        title: document.title,
        text: ((mainText + frameText).replace(/\\n{3,}/g, '\\n\\n')).slice(0, 10000),
        elements: lines
      };
    })()`;
    const state = await this.execute(code);
    const parts = [
      `URL: ${state.url || '—'}`,
      `Заголовок: ${state.title || '—'}`,
      state.elements.length ? `Элементы страницы (${state.elements.length}):\n${state.elements.join('\n')}` : 'Элементы страницы: не найдены',
      `Текст страницы:\n${truncate(state.text || '(пусто)', 8000)}`
    ];
    return parts.join('\n\n');
  }

  async click(args) {
    const ref = args.ref ? String(args.ref) : '';
    const selector = args.selector ? String(args.selector) : '';
    const x = args.x != null ? Number(args.x) : null;
    const y = args.y != null ? Number(args.y) : null;
    const result = await this.execute(`(() => {
      const roots = [];
      const seen = new Set();
      const collect = (root, depth = 0) => {
        if (!root || seen.has(root) || depth > 8) return;
        seen.add(root);
        roots.push(root);
        let nodes;
        try { nodes = root.querySelectorAll('*'); } catch { return; }
        for (const el of nodes) {
          if (el.shadowRoot) collect(el.shadowRoot, depth + 1);
          if (el.tagName === 'IFRAME' || el.tagName === 'FRAME') {
            try { if (el.contentDocument) collect(el.contentDocument, depth + 1); } catch {}
          }
        }
      };
      collect(document);
      let el = null;
      const ref = ${JSON.stringify(ref)};
      const selector = ${JSON.stringify(selector)};
      const x = ${JSON.stringify(x)};
      const y = ${JSON.stringify(y)};
      if (ref) {
        for (const root of roots) {
          try { el = root.querySelector('[data-melon-ref="' + ref.replace(/"/g, '\\\\"') + '"]'); } catch {}
          if (el) break;
        }
      }
      if (!el && selector) {
        for (const root of roots) {
          try { el = root.querySelector(selector); } catch {}
          if (el) break;
        }
      }
      if (!el && x != null && y != null) el = document.elementFromPoint(x, y);
      if (!el) return { ok: false, error: 'Элемент не найден' };
      el.scrollIntoView({ block: 'center', inline: 'center' });
      const rect = el.getBoundingClientRect();
      const view = el.ownerDocument && el.ownerDocument.defaultView ? el.ownerDocument.defaultView : window;
      const opts = { bubbles: true, cancelable: true, view, clientX: rect.left + rect.width / 2, clientY: rect.top + rect.height / 2 };
      el.dispatchEvent(new MouseEvent('mousedown', opts));
      el.dispatchEvent(new MouseEvent('mouseup', opts));
      if (typeof el.click === 'function') el.click();
      else el.dispatchEvent(new MouseEvent('click', opts));
      return { ok: true, tag: el.tagName.toLowerCase() };
    })()`);
    if (!result || !result.ok) throw new Error('browser_click: ' + ((result && result.error) || 'элемент не найден'));
    return 'Клик выполнен (' + result.tag + ').';
  }

  async type(args) {
    const ref = args.ref ? String(args.ref) : '';
    const selector = args.selector ? String(args.selector) : '';
    const text = String(args.text ?? '');
    const submit = !!args.submit;
    const result = await this.execute(`(() => {
      const roots = [];
      const seen = new Set();
      const collect = (root, depth = 0) => {
        if (!root || seen.has(root) || depth > 8) return;
        seen.add(root);
        roots.push(root);
        let nodes;
        try { nodes = root.querySelectorAll('*'); } catch { return; }
        for (const el of nodes) {
          if (el.shadowRoot) collect(el.shadowRoot, depth + 1);
          if (el.tagName === 'IFRAME' || el.tagName === 'FRAME') {
            try { if (el.contentDocument) collect(el.contentDocument, depth + 1); } catch {}
          }
        }
      };
      collect(document);
      let el = null;
      const ref = ${JSON.stringify(ref)};
      const selector = ${JSON.stringify(selector)};
      if (ref) {
        for (const root of roots) {
          try { el = root.querySelector('[data-melon-ref="' + ref.replace(/"/g, '\\\\"') + '"]'); } catch {}
          if (el) break;
        }
      }
      if (!el && selector) {
        for (const root of roots) {
          try { el = root.querySelector(selector); } catch {}
          if (el) break;
        }
      }
      if (!el) return { ok: false, error: 'Поле не найдено' };
      el.focus();
      if (el.isContentEditable) {
        el.textContent = ${JSON.stringify(text)};
      } else {
        const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        const setter = Object.getOwnPropertyDescriptor(proto, 'value')?.set;
        if (setter) setter.call(el, ${JSON.stringify(text)}); else el.value = ${JSON.stringify(text)};
      }
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
      ${submit ? `
      if (el.form && typeof el.form.requestSubmit === 'function') el.form.requestSubmit();
      else el.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', bubbles: true }));
      ` : ''}
      return { ok: true, tag: el.tagName.toLowerCase() };
    })()`);
    if (!result || !result.ok) throw new Error('browser_type: ' + ((result && result.error) || 'поле не найдено'));
    return submit ? 'Текст введён и форма отправлена.' : 'Текст введён.';
  }

  async press(args) {
    const key = String(args.key || 'Enter');
    const win = this.ensureWindow();
    const allowed = ['Enter', 'Tab', 'Escape', 'Backspace', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Space'];
    if (!allowed.includes(key)) throw new Error('browser_press: неподдерживаемая клавиша ' + key);
    const keyCode = key === 'Space' ? ' ' : key;
    win.webContents.sendInputEvent({ type: 'keyDown', keyCode });
    win.webContents.sendInputEvent({ type: 'char', keyCode });
    win.webContents.sendInputEvent({ type: 'keyUp', keyCode });
    return `Клавиша ${key} нажата.`;
  }

  async scroll(args) {
    const direction = String(args.direction || 'down');
    const delta = direction === 'up' ? -700 : (Number(args.deltaY) || 700);
    await this.execute(`window.scrollBy(0, ${delta}); true`);
    return `Прокрутка ${direction === 'up' ? 'вверх' : 'вниз'}.`;
  }

  async wait(args) {
    const target = args.target != null ? String(args.target) : '';
    const selector = args.selector ? String(args.selector) : '';
    const timeout = Math.min(30000, Math.max(200, Number(args.timeout_ms || args.timeoutMs) || 8000));
    const deadline = Date.now() + timeout;
    do {
      if (target) {
        const text = await this.execute(`document.body ? document.body.innerText : ''`);
        if (String(text || '').includes(target)) return `Текст «${target}» найден.`;
      }
      if (selector) {
        const found = await this.execute(`(() => {
          const seen = new Set();
          const search = (root, depth) => {
            if (!root || seen.has(root) || depth > 8) return false;
            seen.add(root);
            try { if (root.querySelector(${JSON.stringify(selector)})) return true; } catch {}
            let nodes;
            try { nodes = root.querySelectorAll('*'); } catch { return false; }
            for (const el of nodes) {
              if (el.shadowRoot && search(el.shadowRoot, depth + 1)) return true;
              if ((el.tagName === 'IFRAME' || el.tagName === 'FRAME') && el.contentDocument && search(el.contentDocument, depth + 1)) return true;
            }
            return false;
          };
          return search(document, 0);
        })()`);
        if (found) return `Элемент ${selector} найден.`;
      }
      if (!target && !selector) {
        const ready = await this.execute(`document.readyState === 'complete'`);
        if (ready) return 'Страница загружена.';
      }
      await sleep(200);
    } while (Date.now() < deadline);
    if (target || selector) return `Ожидание (${target || selector}) истекло (${timeout} мс).`;
    return 'Страница загружена.';
  }

  async screenshot(savePath) {
    const win = this.ensureWindow();
    const image = await win.webContents.capturePage();
    const dir = this.screenshotDir || path.join(process.cwd(), 'browser');
    ensureDir(dir);
    const target = savePath || path.join(dir, `shot-${new Date().toISOString().replace(/[-:.TZ]/g, '').slice(0, 14)}-${uuid().slice(0, 6)}.png`);
    fs.writeFileSync(target, image.toPNG());
    return target;
  }

  async run(name, args, context = {}) {
    const canonical = name.replace(/^stagehand_/, 'browser_').replace(/^browser_act$/, 'browser_act');
    switch (name) {
      case 'browser_open':
      case 'stagehand_navigate':
      case 'stagehand_navigate_to':
        return { content: await this.navigate(args.url || args.urlRaw || args.target, args.timeout_ms || args.timeoutMs || 25000), isError: false };
      case 'browser_snapshot':
      case 'stagehand_observe':
      case 'stagehand_tabs':
        return { content: await this.snapshot(), isError: false };
      case 'browser_click':
        return { content: await this.click(args), isError: false };
      case 'browser_type':
        return { content: await this.type(args), isError: false };
      case 'browser_press':
        return { content: await this.press(args), isError: false };
      case 'browser_scroll':
        return { content: await this.scroll(args), isError: false };
      case 'browser_wait':
        return { content: await this.wait(args), isError: false };
      case 'browser_screenshot':
      case 'stagehand_screenshot': {
        const file = await this.screenshot(args.path || args.file_path);
        return { content: `Скриншот сохранён: ${file}`, isError: false };
      }
      case 'stagehand_act': {
        const instruction = String(args.instruction || args.action || '').trim();
        if (!instruction) throw new Error('stagehand_act: не указана инструкция.');
        if (args.selector || args.ref) {
          if (/нажм|клик|click|press/i.test(instruction)) return { content: await this.click(args), isError: false };
          return { content: await this.type({ ...args, text: args.text || instruction }), isError: false };
        }
        const match = instruction.match(/["«]([^"»]+)["»]/);
        if (/нажм|клик|click/i.test(instruction)) {
          const label = match ? match[1] : instruction;
          const snapped = await this.snapshot();
          const line = snapped.split('\n').find((l) => l.includes('«') && l.toLowerCase().includes(label.toLowerCase().replace(/^.*?«|».*$/g, '')));
          const ref = line && line.match(/\[(e\d+)\]/);
          if (ref) return { content: await this.click({ ref: ref[1] }), isError: false };
        }
        return { content: await this.snapshot(), isError: false };
      }
      case 'stagehand_extract': {
        const state = await this.execute(`({ url: location.href, title: document.title, text: document.body ? document.body.innerText : '' })`);
        return { content: truncate(state.text || '', 12000), isError: false };
      }
      default:
        return null;
    }
  }

  close() {
    if (this.window && !this.window.isDestroyed()) {
      try { this.window.destroy(); } catch {}
    }
    this.window = null;
  }
}

module.exports = { BrowserAutomation, normalizeBrowserURL };
