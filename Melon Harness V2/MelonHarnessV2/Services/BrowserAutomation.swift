import Foundation
import AppKit
import WebKit

/// Stagehand-style browser automation on the app's built-in WKWebView.
/// The agent drives the same browser panel the user sees: snapshots with
/// stable element refs, clicks, typing, key presses, scrolling, waiting and
/// screenshots.
extension BrowserModel {
    func runAutomationTool(name: String, arguments: [String: Any]) async -> ToolResult {
        do {
            switch name {
            case "browser_open":
                return try await automationOpen(arguments)
            case "browser_snapshot":
                return try await automationSnapshot()
            case "browser_click":
                return try await automationClick(arguments)
            case "browser_type":
                return try await automationType(arguments)
            case "browser_press":
                return try await automationPress(arguments)
            case "browser_scroll":
                return try await automationScroll(arguments)
            case "browser_screenshot":
                return try await automationScreenshot()
            case "browser_wait":
                return try await automationWait(arguments)
            default:
                throw ToolFailure("Неизвестный инструмент браузера: \(name).")
            }
        } catch {
            return ToolResult(content: "Ошибка: \(error.localizedDescription)", isError: true, summary: "")
        }
    }

    // MARK: - Tools

    /// Deep DOM helpers shared by the automation scripts: they search the top
    /// document, same-origin iframes and open shadow roots.
    static let deepQueryJS = #"""
    function melonDocs() {
      var docs = [];
      function walk(doc) {
        if (!doc || docs.indexOf(doc) >= 0) return;
        docs.push(doc);
        var frames = doc.querySelectorAll('iframe,frame');
        for (var i = 0; i < frames.length; i++) {
          try { var d = frames[i].contentDocument; if (d) walk(d); } catch (e) {}
        }
      }
      walk(document);
      return docs;
    }
    function melonRoots() {
      var roots = [];
      function walk(root) {
        if (!root || roots.indexOf(root) >= 0) return;
        roots.push(root);
        var all = root.querySelectorAll ? root.querySelectorAll('*') : [];
        for (var i = 0; i < all.length && i < 6000; i++) {
          if (all[i].shadowRoot) walk(all[i].shadowRoot);
          if (all[i].tagName === 'IFRAME' || all[i].tagName === 'FRAME') {
            try { if (all[i].contentDocument) walk(all[i].contentDocument); } catch (e) {}
          }
        }
      }
      var docs = melonDocs();
      for (var j = 0; j < docs.length; j++) walk(docs[j]);
      return roots;
    }
    function melonAll(selector) {
      var roots = melonRoots(), out = [];
      for (var i = 0; i < roots.length; i++) {
        var found;
        try { found = roots[i].querySelectorAll(selector); } catch (e) { continue; }
        for (var j = 0; j < found.length; j++) if (out.indexOf(found[j]) < 0) out.push(found[j]);
      }
      return out;
    }
    function melonFindRef(ref) {
      var roots = melonRoots();
      for (var i = 0; i < roots.length; i++) {
        var el = null;
        try { el = roots[i].querySelector('[data-melon-ref="' + ref + '"]'); } catch (e) {}
        if (el) return el;
      }
      return null;
    }
    function melonFind(selector) {
      var roots = melonRoots();
      var el = document.querySelector(selector);
      if (el) return el;
      for (var i = 0; i < roots.length; i++) {
        el = roots[i].querySelector(selector);
        if (el) return el;
      }
      return null;
    }
    function melonActive() {
      var docs = melonDocs();
      for (var i = docs.length - 1; i >= 0; i--) {
        var a = docs[i].activeElement;
        if (a && a !== docs[i].body) return a;
      }
      return document.activeElement || document.body;
    }
    """#

    private func automationOpen(_ args: [String: Any]) async throws -> ToolResult {
        let raw = trimmedString(args["url"])
        guard let url = BrowserModel.normalize(raw) else {
            throw ToolFailure("Не удалось разобрать адрес: \(raw.isEmpty ? "(пусто)" : raw)")
        }
        let timeout = min(30_000, max(500, intArgument(args["timeout_ms"]) ?? 15_000))
        load(url: url)
        let quiet = await waitForPageQuiet(timeoutMs: timeout)
        let status = await pageStatusLine()
        let suffix = quiet ? "" : "\nСтраница ещё загружается (таймаут \(timeout) мс)."
        return ToolResult(
            content: "Открыто в браузере: \(url.absoluteString)\n" + status + suffix + "\nВызовите browser_snapshot, чтобы увидеть элементы страницы.",
            isError: false,
            summary: ""
        )
    }

    private func automationSnapshot() async throws -> ToolResult {
        _ = await waitForPageQuiet(timeoutMs: 2_500)
        let script = Self.deepQueryJS + "\n" + #"""
        (function () {
          try {
            var old = melonAll('[data-melon-ref]');
            for (var i = 0; i < old.length; i++) old[i].removeAttribute('data-melon-ref');
            var root = document.body || document.documentElement;
            if (!root) return JSON.stringify({url: String(location.href), title: String(document.title || ''), ready: String(document.readyState || ''), scroll: {x: 0, y: 0, width: 0, height: 0, viewportW: 0, viewportH: 0}, elements: [], text: ''});
            var selector = 'a[href],button,input,textarea,select,[role="button"],[role="link"],[role="tab"],[role="checkbox"],[role="radio"],[role="menuitem"],[role="option"],[contenteditable="true"],[onclick]';
            var nodes = melonAll(selector);
            var elements = [];
            var seen = (typeof Set === 'function') ? new Set() : null;
            var counter = 0;
            for (var j = 0; j < nodes.length && elements.length < 120; j++) {
              var el = nodes[j];
              if (seen) { if (seen.has(el)) continue; seen.add(el); }
              var rect = el.getBoundingClientRect();
              if (rect.width < 1 || rect.height < 1) continue;
              var win = el.ownerDocument && el.ownerDocument.defaultView;
              var style = win ? win.getComputedStyle(el) : null;
              if (!style || style.visibility === 'hidden' || style.display === 'none' || parseFloat(style.opacity) === 0) continue;
              counter += 1;
              var ref = 'e' + counter;
              el.setAttribute('data-melon-ref', ref);
              var tag = (el.tagName || '').toLowerCase();
              var role = el.getAttribute('role') || '';
              if (!role) {
                if (tag === 'a') role = 'link';
                else if (tag === 'button') role = 'button';
                else if (tag === 'select') role = 'combobox';
                else if (tag === 'textarea') role = 'textbox';
                else if (tag === 'input') {
                  var type = (el.type || 'text').toLowerCase();
                  if (type === 'checkbox') role = 'checkbox';
                  else if (type === 'radio') role = 'radio';
                  else if (type === 'submit' || type === 'button' || type === 'reset') role = 'button';
                  else role = 'textbox';
                } else if (el.isContentEditable) role = 'textbox';
                else role = 'control';
              }
              var label = el.getAttribute('aria-label') || '';
              if (!label) label = el.getAttribute('placeholder') || '';
              if (!label && (tag === 'input' || tag === 'textarea')) label = el.value || '';
              if (!label) label = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
              if (!label) label = el.getAttribute('title') || el.getAttribute('alt') || el.getAttribute('name') || el.getAttribute('href') || tag;
              var entry = {
                ref: ref,
                role: role,
                tag: tag,
                name: String(label).replace(/\s+/g, ' ').trim().slice(0, 160),
                x: Math.round(rect.left),
                y: Math.round(rect.top)
              };
              if (el.type) entry.type = String(el.type);
              if (el.disabled) entry.disabled = true;
              if (tag === 'input' && typeof el.checked === 'boolean') entry.checked = el.checked;
              if ((tag === 'input' || tag === 'textarea') && el.value) entry.value = String(el.value).slice(0, 80);
              elements.push(entry);
            }
            var text = (root.innerText || root.textContent || '').replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
            var docEl = document.documentElement;
            return JSON.stringify({
              url: String(location.href),
              title: String(document.title || ''),
              ready: String(document.readyState || ''),
              scroll: {
                x: Math.round(window.scrollX || 0),
                y: Math.round(window.scrollY || 0),
                width: Math.round(docEl ? docEl.scrollWidth : 0),
                height: Math.round(docEl ? docEl.scrollHeight : 0),
                viewportW: Math.round(window.innerWidth || 0),
                viewportH: Math.round(window.innerHeight || 0)
              },
              elements: elements,
              text: text.slice(0, 7000)
            });
          } catch (e) {
            return JSON.stringify({error: String(e && e.message ? e.message : e)});
          }
        })()
        """#
        let object = try jsonObject(try await evaluateAutomationJSON(script))
        if let error = object["error"] as? String {
            throw ToolFailure("Снимок страницы не удался: \(error)")
        }
        let url = object["url"] as? String ?? ""
        let title = Formatting.truncated(object["title"] as? String ?? "", limit: 120)
        let ready = object["ready"] as? String ?? ""
        let scroll = object["scroll"] as? [String: Any] ?? [:]
        let elements = object["elements"] as? [[String: Any]] ?? []
        let pageText = (object["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var lines: [String] = []
        lines.append("Страница: «\(title.isEmpty ? "без названия" : title)» · \(url)")
        lines.append("Готовность: \(ready.isEmpty ? "неизвестно" : ready)" + " · элементов: \(elements.count)")
        let viewportW = intValue(scroll["viewportW"])
        let viewportH = intValue(scroll["viewportH"])
        let scrollY = intValue(scroll["y"])
        let scrollHeight = intValue(scroll["height"])
        let maxScroll = max(0, scrollHeight - viewportH)
        lines.append("Прокрутка: y=\(scrollY) из \(maxScroll) · вьюпорт \(viewportW)×\(viewportH)")

        if elements.isEmpty {
            lines.append("Интерактивных элементов не видно.")
        } else {
            lines.append("Интерактивные элементы (используйте ref в browser_click и browser_type):")
            for entry in elements {
                let ref = entry["ref"] as? String ?? "?"
                let role = entry["role"] as? String ?? "control"
                let name = entry["name"] as? String ?? ""
                var parts = [role]
                if !name.isEmpty { parts.append("«\(Formatting.truncated(name, limit: 90))»") }
                if (entry["disabled"] as? Bool) == true { parts.append("недоступен") }
                if let checked = entry["checked"] as? Bool { parts.append(checked ? "включён" : "выключен") }
                if let value = entry["value"] as? String, !value.isEmpty {
                    parts.append("значение: «\(Formatting.truncated(value, limit: 40))»")
                }
                lines.append("- \(ref) → " + parts.joined(separator: " · ") + " · \(intValue(entry["x"])),\(intValue(entry["y"]))")
            }
        }
        lines.append("Текст страницы:")
        lines.append(pageText.isEmpty ? "(текста нет)" : Formatting.truncated(pageText, limit: 6_500))
        return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
    }

    private func automationClick(_ args: [String: Any]) async throws -> ToolResult {
        let ref = trimmedString(args["ref"])
        let selector = trimmedString(args["selector"])
        let x = doubleValue(args["x"])
        let y = doubleValue(args["y"])
        guard !ref.isEmpty || !selector.isEmpty || (x != nil && y != nil) else {
            throw ToolFailure("Укажите ref из browser_snapshot, CSS selector или координаты x и y.")
        }
        let script = Self.deepQueryJS + "\n" + #"""
        (function () {
          try {
            var ref = \#(ref.isEmpty ? "null" : jsString(ref));
            var selector = \#(selector.isEmpty ? "null" : jsString(selector));
            var x = \#(x.map(jsNumber) ?? "null");
            var y = \#(y.map(jsNumber) ?? "null");
            var el = null;
            var used = '';
            if (ref) { el = melonFindRef(ref); used = 'ref ' + ref; }
            if (!el && selector) {
              try { el = melonFind(selector); used = 'selector ' + selector; }
              catch (err) { return JSON.stringify({ok: false, error: 'Некорректный selector: ' + String(err && err.message ? err.message : err)}); }
            }
            if (!el && x !== null && y !== null) { el = document.elementFromPoint(x, y); used = 'точка ' + x + ',' + y; }
            if (!el) return JSON.stringify({ok: false, error: 'Элемент не найден (' + (used || 'не указан ref, selector или координаты') + '). Сделайте browser_snapshot и возьмите актуальный ref.'});
            var label = el.getAttribute('aria-label') || el.getAttribute('placeholder') || (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 80) || el.tagName.toLowerCase();
            if (el.scrollIntoView) el.scrollIntoView({block: 'center', inline: 'center'});
            try { if (el.focus) el.focus({preventScroll: true}); } catch (e1) {}
            el.click();
            return JSON.stringify({ok: true, tag: (el.tagName || '').toLowerCase(), name: label, used: used, url: String(location.href)});
          } catch (e) {
            return JSON.stringify({ok: false, error: String(e && e.message ? e.message : e)});
          }
        })()
        """#
        let object = try jsonObject(try await evaluateAutomationJSON(script))
        guard (object["ok"] as? Bool) == true else {
            throw ToolFailure(object["error"] as? String ?? "Клик не выполнен.")
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        let status = await pageStatusLine()
        let tag = object["tag"] as? String ?? "элемент"
        let name = Formatting.truncated(object["name"] as? String ?? "", limit: 80)
        let used = object["used"] as? String ?? ""
        var lines = ["Клик выполнен: \(tag) «\(name)» (\(used))."]
        lines.append(status)
        lines.append("Вызовите browser_snapshot, чтобы увидеть новое состояние страницы.")
        return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
    }

    private func automationType(_ args: [String: Any]) async throws -> ToolResult {
        let ref = trimmedString(args["ref"])
        let selector = trimmedString(args["selector"])
        guard let text = args["text"] as? String else {
            throw ToolFailure("Не указан text для browser_type.")
        }
        guard !ref.isEmpty || !selector.isEmpty else {
            throw ToolFailure("Укажите ref из browser_snapshot или CSS selector поля.")
        }
        let submit = (args["submit"] as? Bool) ?? false
        let script = Self.deepQueryJS + "\n" + #"""
        (function () {
          try {
            var ref = \#(ref.isEmpty ? "null" : jsString(ref));
            var selector = \#(selector.isEmpty ? "null" : jsString(selector));
            var text = \#(jsString(text));
            var submit = \#(submit ? "true" : "false");
            var el = null;
            var used = '';
            if (ref) { el = melonFindRef(ref); used = 'ref ' + ref; }
            if (!el && selector) {
              try { el = melonFind(selector); used = 'selector ' + selector; }
              catch (err) { return JSON.stringify({ok: false, error: 'Некорректный selector: ' + String(err && err.message ? err.message : err)}); }
            }
            if (!el) return JSON.stringify({ok: false, error: 'Поле не найдено (' + (used || 'не указан ref или selector') + '). Сделайте browser_snapshot и возьмите актуальный ref.'});
            if (el.scrollIntoView) el.scrollIntoView({block: 'center', inline: 'center'});
            try { if (el.focus) el.focus({preventScroll: true}); } catch (e1) {}
            var tag = (el.tagName || '').toLowerCase();
            if (tag === 'select') {
              var matched = false;
              for (var i = 0; i < el.options.length; i++) {
                var opt = el.options[i];
                if (opt.value === text || (opt.text || '').trim() === text) { el.selectedIndex = i; matched = true; break; }
              }
              if (!matched) {
                for (var j = 0; j < el.options.length; j++) {
                  if ((el.options[j].text || '').trim().toLowerCase() === text.toLowerCase()) { el.selectedIndex = j; matched = true; break; }
                }
              }
              if (!matched) {
                var choices = Array.prototype.map.call(el.options, function (o) { return o.text; }).join(', ');
                return JSON.stringify({ok: false, error: 'В select нет варианта «' + text + '». Доступно: ' + choices.slice(0, 300)});
              }
            } else if (tag === 'input' || tag === 'textarea') {
              var proto = tag === 'textarea' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
              var desc = Object.getOwnPropertyDescriptor(proto, 'value');
              if (desc && desc.set) { desc.set.call(el, text); } else { el.value = text; }
            } else if (el.isContentEditable) {
              el.textContent = text;
            } else {
              el.value = text;
            }
            try { el.dispatchEvent(new Event('input', {bubbles: true})); } catch (e2) {}
            try { el.dispatchEvent(new Event('change', {bubbles: true})); } catch (e3) {}
            var submitted = false;
            if (submit) {
              var form = el.form || (el.closest ? el.closest('form') : null);
              if (form) {
                try { if (form.requestSubmit) { form.requestSubmit(); } else { form.submit(); } submitted = true; } catch (e4) {}
              } else {
                var init = {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true};
                try { el.dispatchEvent(new KeyboardEvent('keydown', init)); } catch (e5) {}
                try { el.dispatchEvent(new KeyboardEvent('keyup', init)); } catch (e6) {}
              }
            }
            var label = el.getAttribute('aria-label') || el.getAttribute('placeholder') || el.getAttribute('name') || tag;
            return JSON.stringify({ok: true, tag: tag, name: label, used: used, submitted: submitted, url: String(location.href)});
          } catch (e) {
            return JSON.stringify({ok: false, error: String(e && e.message ? e.message : e)});
          }
        })()
        """#
        let object = try jsonObject(try await evaluateAutomationJSON(script))
        guard (object["ok"] as? Bool) == true else {
            throw ToolFailure(object["error"] as? String ?? "Ввод не выполнен.")
        }
        if submit { try? await Task.sleep(nanoseconds: 300_000_000) }
        let status = await pageStatusLine()
        let used = object["used"] as? String ?? ""
        let tag = object["tag"] as? String ?? "поле"
        let submitted = (object["submitted"] as? Bool) == true
        var lines = ["Текст введён в \(tag) (\(used)), символов: \(text.count)." + (submitted ? " Форма отправлена." : "")]
        lines.append(status)
        lines.append("Вызовите browser_snapshot, чтобы проверить результат.")
        return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
    }

    private func automationPress(_ args: [String: Any]) async throws -> ToolResult {
        guard let key = trimmedString(args["key"]).nonEmpty else {
            throw ToolFailure("Не указан key для browser_press.")
        }
        let ref = trimmedString(args["ref"])
        let selector = trimmedString(args["selector"])
        let script = Self.deepQueryJS + "\n" + #"""
        (function () {
          try {
            var key = \#(jsString(key));
            var ref = \#(ref.isEmpty ? "null" : jsString(ref));
            var selector = \#(selector.isEmpty ? "null" : jsString(selector));
            if (ref) { var el0 = melonFindRef(ref); if (el0 && el0.focus) el0.focus(); }
            else if (selector) {
              try { var el1 = melonFind(selector); if (el1 && el1.focus) el1.focus(); }
              catch (err) { return JSON.stringify({ok: false, error: 'Некорректный selector: ' + String(err && err.message ? err.message : err)}); }
            }
            var active = melonActive();
            var tag = active ? (active.tagName || '').toLowerCase() : '';
            var isEditable = tag === 'input' || tag === 'textarea' || (active && active.isContentEditable);
            var submitted = false;
            if (key === 'Enter' && isEditable && active && active.form) {
              try { if (active.form.requestSubmit) { active.form.requestSubmit(); } else { active.form.submit(); } submitted = true; } catch (e1) {}
            }
            var codes = {Enter: 13, Tab: 9, Escape: 27, Backspace: 8, ArrowDown: 40, ArrowUp: 38, ArrowLeft: 37, ArrowRight: 39, ' ': 32, Space: 32, Delete: 46, Home: 36, End: 35, PageDown: 34, PageUp: 33};
            var code = codes[key] || (key.length === 1 ? key.toUpperCase().charCodeAt(0) : 0);
            var eventKey = key === 'Space' ? ' ' : key;
            var init = {key: eventKey, code: key, keyCode: code, which: code, bubbles: true, cancelable: true};
            if (active) {
              try { active.dispatchEvent(new KeyboardEvent('keydown', init)); } catch (e2) {}
              try { active.dispatchEvent(new KeyboardEvent('keypress', init)); } catch (e3) {}
              try { active.dispatchEvent(new KeyboardEvent('keyup', init)); } catch (e4) {}
            }
            return JSON.stringify({ok: true, key: key, target: tag, submitted: submitted, url: String(location.href)});
          } catch (e) {
            return JSON.stringify({ok: false, error: String(e && e.message ? e.message : e)});
          }
        })()
        """#
        let object = try jsonObject(try await evaluateAutomationJSON(script))
        guard (object["ok"] as? Bool) == true else {
            throw ToolFailure(object["error"] as? String ?? "Нажатие не выполнено.")
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
        let status = await pageStatusLine()
        let target = object["target"] as? String ?? ""
        let submitted = (object["submitted"] as? Bool) == true
        var lines = ["Нажата клавиша \(key)" + (target.isEmpty ? "" : " → \(target)") + "." + (submitted ? " Форма отправлена." : "")]
        lines.append(status)
        lines.append("Вызовите browser_snapshot, чтобы проверить результат.")
        return ToolResult(content: lines.joined(separator: "\n"), isError: false, summary: "")
    }

    private func automationScroll(_ args: [String: Any]) async throws -> ToolResult {
        let direction = trimmedString(args["direction"]).lowercased()
        let deltaY = doubleValue(args["deltaY"])
        let ref = trimmedString(args["ref"])
        let selector = trimmedString(args["selector"])
        if !direction.isEmpty, !["up", "down", "top", "bottom"].contains(direction) {
            throw ToolFailure("direction должен быть down, up, top или bottom.")
        }
        let script = Self.deepQueryJS + "\n" + #"""
        (function () {
          try {
            var direction = \#(direction.isEmpty ? "null" : jsString(direction));
            var deltaY = \#(deltaY.map(jsNumber) ?? "null");
            var ref = \#(ref.isEmpty ? "null" : jsString(ref));
            var selector = \#(selector.isEmpty ? "null" : jsString(selector));
            var el = null;
            if (ref) el = melonFindRef(ref);
            if (!el && selector) {
              try { el = melonFind(selector); }
              catch (err) { return JSON.stringify({ok: false, error: 'Некорректный selector: ' + String(err && err.message ? err.message : err)}); }
            }
            if (el && el.scrollIntoView) {
              el.scrollIntoView({block: 'center', inline: 'center'});
            } else if (deltaY !== null) {
              window.scrollBy(0, deltaY);
            } else {
              var step = Math.max(240, Math.round((window.innerHeight || 800) * 0.85));
              var dir = (direction || 'down').toLowerCase();
              if (dir === 'top') window.scrollTo(0, 0);
              else if (dir === 'bottom') window.scrollTo(0, Math.max((document.documentElement ? document.documentElement.scrollHeight : 0) || 0, document.body ? document.body.scrollHeight : 0));
              else if (dir === 'up') window.scrollBy(0, -step);
              else window.scrollBy(0, step);
            }
            var docEl = document.documentElement;
            return JSON.stringify({ok: true, y: Math.round(window.scrollY || 0), height: Math.round(docEl ? docEl.scrollHeight : 0), viewportH: Math.round(window.innerHeight || 0), url: String(location.href)});
          } catch (e) {
            return JSON.stringify({ok: false, error: String(e && e.message ? e.message : e)});
          }
        })()
        """#
        let object = try jsonObject(try await evaluateAutomationJSON(script))
        guard (object["ok"] as? Bool) == true else {
            throw ToolFailure(object["error"] as? String ?? "Прокрутка не выполнена.")
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        let y = intValue(object["y"])
        let height = intValue(object["height"])
        let viewportH = intValue(object["viewportH"])
        let maxScroll = max(0, height - viewportH)
        let url = object["url"] as? String ?? ""
        let content = "Прокрутка выполнена: y=\(y) из \(maxScroll) · \(url)"
        return ToolResult(content: content, isError: false, summary: "")
    }

    private func automationWait(_ args: [String: Any]) async throws -> ToolResult {
        let timeoutMs = min(30_000, max(100, intArgument(args["timeout_ms"]) ?? 5_000))
        let target = trimmedString(args["target"])
        let selector = trimmedString(args["selector"])
        if target.isEmpty && selector.isEmpty {
            let quiet = await waitForPageQuiet(timeoutMs: timeoutMs)
            if Task.isCancelled { throw ToolFailure("Ожидание отменено.") }
            guard quiet else {
                throw ToolFailure("Таймаут ожидания загрузки (\(timeoutMs) мс): страница всё ещё загружается или не отвечает. Сделайте browser_snapshot, чтобы увидеть состояние.")
            }
            let status = await pageStatusLine()
            return ToolResult(content: "Страница загружена.\n" + status, isError: false, summary: "")
        }
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutMs) / 1000)
        if !target.isEmpty {
            let script = "JSON.stringify({found: (function(){ try { var body = document.body ? (document.body.innerText || '') : ''; return body.indexOf(" + jsString(target) + ") >= 0; } catch (e) { return false; } })()})"
            while Date() < deadline {
                if Task.isCancelled { throw ToolFailure("Ожидание отменено.") }
                if let object = try? jsonObject(try await evaluateAutomationJSON(script)),
                   (object["found"] as? Bool) == true {
                    let status = await pageStatusLine()
                    return ToolResult(
                        content: "Текст «\(Formatting.truncated(target, limit: 60))» найден на странице.\n" + status,
                        isError: false, summary: ""
                    )
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            throw ToolFailure("Таймаут ожидания (\(timeoutMs) мс): текст «\(Formatting.truncated(target, limit: 60))» не появился. Сделайте browser_snapshot, чтобы увидеть страницу.")
        }
        let script = "JSON.stringify((function(){ try { return {found: !!document.querySelector(" + jsString(selector) + ")}; } catch (e) { return {found: false, error: String(e && e.message ? e.message : e)}; } })())"
        while Date() < deadline {
            if Task.isCancelled { throw ToolFailure("Ожидание отменено.") }
            if let object = try? jsonObject(try await evaluateAutomationJSON(script)) {
                if let error = object["error"] as? String {
                    throw ToolFailure("Некорректный selector «\(selector)»: \(error)")
                }
                if (object["found"] as? Bool) == true {
                    let status = await pageStatusLine()
                    return ToolResult(
                        content: "Элемент «\(Formatting.truncated(selector, limit: 60))» появился на странице.\n" + status,
                        isError: false, summary: ""
                    )
                }
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        throw ToolFailure("Таймаут ожидания (\(timeoutMs) мс): элемент «\(Formatting.truncated(selector, limit: 60))» не появился. Сделайте browser_snapshot, чтобы увидеть страницу.")
    }

    private func automationScreenshot() async throws -> ToolResult {
        _ = await waitForPageQuiet(timeoutMs: 2_500)
        ensureAutomationViewport()
        let view = webView
        let configuration = WKSnapshotConfiguration()
        let image: NSImage = try await withCheckedThrowingContinuation { continuation in
            view.takeSnapshot(with: configuration) { image, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: ToolFailure("WKWebView не вернул снимок страницы."))
                }
            }
        }
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            throw ToolFailure("Не удалось закодировать скриншот в PNG.")
        }
        let directory = screenshotDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Melon Harness V2/browser", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let fileURL = directory.appendingPathComponent("shot-\(formatter.string(from: Date())).png")
            try png.write(to: fileURL, options: .atomic)
            let status = await pageStatusLine()
            let content = "Скриншот браузера сохранён: \(fileURL.path) · \(Int(image.size.width))×\(Int(image.size.height)) · \(Formatting.bytes(Int64(png.count)))\n" + status
            return ToolResult(content: content, isError: false, summary: "")
        } catch {
            throw ToolFailure("Не удалось сохранить скриншот: \(error.localizedDescription)")
        }
    }

    // MARK: - WebView helpers

    private func ensureAutomationViewport() {
        let view = webView
        if view.bounds.width < 10 || view.bounds.height < 10 {
            view.frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
        }
    }

    /// Runs JavaScript that returns a JSON string and returns that string.
    func evaluateAutomationJSON(_ script: String) async throws -> String {
        ensureAutomationViewport()
        let view = webView
        return try await withCheckedThrowingContinuation { continuation in
            view.evaluateJavaScript(script) { result, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                if let text = result as? String {
                    continuation.resume(returning: text)
                    return
                }
                if let object = result as? [String: Any],
                   let data = try? JSONSerialization.data(withJSONObject: object),
                   let text = String(data: data, encoding: .utf8) {
                    continuation.resume(returning: text)
                    return
                }
                continuation.resume(returning: "{}")
            }
        }
    }

    private func waitForPageQuiet(timeoutMs: Int) async -> Bool {
        let deadline = Date().addingTimeInterval(TimeInterval(timeoutMs) / 1000)
        var quietSince: Date?
        var lastResources = -1
        let probe = #"JSON.stringify({ready: String(document.readyState || ''), resources: performance && performance.getEntriesByType ? performance.getEntriesByType('resource').length : 0})"#
        while Date() < deadline {
            if Task.isCancelled { return false }
            let view = webView
            let loading = isLoading || view.isLoading
            var ready = ""
            var resources = -1
            if let json = try? await evaluateAutomationJSON(probe),
               let object = try? jsonObject(json) {
                ready = object["ready"] as? String ?? ""
                resources = intValue(object["resources"])
            }
            // Also wait until no new resource requests (fetch/XHR/scripts)
            // have appeared for 0.3 s, so SPA pages can finish rendering.
            if !loading, ready == "complete", resources == lastResources {
                if let quietSince {
                    if Date().timeIntervalSince(quietSince) >= 0.3 { return true }
                } else {
                    quietSince = Date()
                }
            } else {
                quietSince = nil
                lastResources = resources
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        return false
    }

    private func pageStatusLine() async -> String {
        let script = #"JSON.stringify({url: String(location.href), title: String(document.title || ''), ready: String(document.readyState || '')})"#
        guard let text = try? await evaluateAutomationJSON(script),
              let object = try? jsonObject(text) else {
            return "Текущая страница недоступна."
        }
        let url = object["url"] as? String ?? ""
        let title = Formatting.truncated(object["title"] as? String ?? "", limit: 100)
        let ready = object["ready"] as? String ?? ""
        return "Сейчас: «\(title.isEmpty ? "без названия" : title)» · \(url) · readyState: \(ready)"
    }

    // MARK: - Argument helpers

    private func jsonObject(_ text: String) throws -> [String: Any] {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ToolFailure("Страница вернула неожиданный ответ.")
        }
        return object
    }

    private func jsString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let text = String(data: data, encoding: .utf8),
              text.count >= 2 else {
            return "\"\""
        }
        return String(text.dropFirst().dropLast())
    }

    private func jsNumber(_ value: Double) -> String {
        value.isFinite ? String(value) : "0"
    }

    private func trimmedString(_ value: Any?) -> String {
        (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private func intValue(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) ?? 0 }
        return 0
    }

    private func intArgument(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
