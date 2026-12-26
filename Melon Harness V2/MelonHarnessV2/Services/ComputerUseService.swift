import Foundation
import AppKit
import ApplicationServices
import JavaScriptCore

/// Native macOS Computer Use primitives for the DeepSeek Harness 0.3.0
/// `cua_run_code` surface: window enumeration, screenshots (screencapture),
/// application activation and mouse/keyboard input via CGEvent.
@MainActor
final class ComputerUseService {
    static let shared = ComputerUseService()

    struct AppInfo {
        var name: String
        var bundleID: String
        var pid: Int32
        var active: Bool
    }

    var accessibilityTrusted: Bool { AXIsProcessTrusted() }
    var screenRecordingAllowed: Bool {
        if #available(macOS 10.15, *) { return CGPreflightScreenCaptureAccess() }
        return true
    }

    func listApps() -> [[String: Any]] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy != .prohibited && !$0.isTerminated }
            .prefix(80)
            .map { app in
                [
                    "name": app.localizedName ?? "",
                    "bundleId": app.bundleIdentifier ?? "",
                    "pid": Int(app.processIdentifier),
                    "active": app.isActive
                ]
            }
    }

    func listWindows() -> [[String: Any]] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        var result: [[String: Any]] = []
        for item in raw {
            let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0 || layer == 3 else { continue }
            let id = (item[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0
            guard id > 0 else { continue }
            let owner = item[kCGWindowOwnerName as String] as? String ?? ""
            let title = item[kCGWindowName as String] as? String ?? ""
            let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.intValue ?? 0
            let boundsDict = item[kCGWindowBounds as String] as? [String: Any] ?? [:]
            let x = (boundsDict["X"] as? NSNumber)?.doubleValue ?? 0
            let y = (boundsDict["Y"] as? NSNumber)?.doubleValue ?? 0
            let w = (boundsDict["Width"] as? NSNumber)?.doubleValue ?? 0
            let h = (boundsDict["Height"] as? NSNumber)?.doubleValue ?? 0
            guard w >= 40, h >= 40 else { continue }
            result.append([
                "id": id,
                "app": owner,
                "title": title,
                "pid": pid,
                "x": Int(x), "y": Int(y), "width": Int(w), "height": Int(h)
            ])
            if result.count >= 80 { break }
        }
        return result
    }

    func activate(pid: Int) -> String {
        guard let app = NSRunningApplication(processIdentifier: pid_t(pid)) else {
            return "Приложение с pid \(pid) не найдено."
        }
        let ok = app.activate(options: [.activateIgnoringOtherApps])
        return ok ? "Активировано: \(app.localizedName ?? "pid \(pid)")." : "macOS не разрешила активировать pid \(pid)."
    }

    func launch(app name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Не указано имя приложения." }
        let url = URL(fileURLWithPath: "/Applications/\(trimmed.hasSuffix(".app") ? trimmed : trimmed + ".app")")
        if FileManager.default.fileExists(atPath: url.path) {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                if let error { print("ComputerUse launch error: \(error.localizedDescription)") }
            }
            return "Запускаю \(url.lastPathComponent)."
        }
        let ok = NSWorkspace.shared.launchApplication(trimmed)
        return ok ? "Запускаю \(trimmed)." : "Приложение «\(trimmed)» не найдено в /Applications."
    }

    func screenshot(windowID: Int?, rect: [Int]?, workspaceRoot: URL?) -> String {
        let dir = workspaceRoot?.appendingPathComponent("cua-screenshots", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("MelonHarness-CUA", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("cua-\(UUID().uuidString.prefix(8)).png").path
        var args = ["-x", "-t", "png"]
        if let windowID { args += ["-l", String(windowID)] }
        if let rect, rect.count == 4 { args += ["-R", rect.map(String.init).joined(separator: ",")] }
        args.append(path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = args
        let err = Pipe()
        process.standardError = err
        do { try process.run() } catch { return "screencapture не запустился: \(error.localizedDescription)" }
        let deadline = Date().addingTimeInterval(20)
        while process.isRunning && Date() < deadline { usleep(50_000) }
        if process.isRunning { process.terminate() }
        if FileManager.default.fileExists(atPath: path) {
            return path
        }
        let message = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return "Снимок не создан" + (screenRecordingAllowed ? "" : " (нет разрешения Screen Recording для Melon Harness)") + ": " + Formatting.truncated(message, limit: 300)
    }

    private func postMouse(_ type: CGEventType, point: CGPoint, button: CGMouseButton = .left, clicks: Int64 = 1) -> Bool {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return false }
        event.setIntegerValueField(.mouseEventClickState, value: clicks)
        event.post(tap: .cghidEventTap)
        return true
    }

    func click(x: Double, y: Double, button: String = "left", count: Int = 1) -> String {
        let point = CGPoint(x: x, y: y)
        _ = postMouse(.mouseMoved, point: point)
        usleep(30_000)
        let right = button.lowercased() == "right"
        let mouseButton: CGMouseButton = right ? .right : .left
        let down: CGEventType = right ? .rightMouseDown : .leftMouseDown
        let up: CGEventType = right ? .rightMouseUp : .leftMouseUp
        for click in 1...max(1, min(3, count)) {
            _ = postMouse(down, point: point, button: mouseButton, clicks: Int64(click))
            usleep(20_000)
            _ = postMouse(up, point: point, button: mouseButton, clicks: Int64(click))
            usleep(40_000)
        }
        return "Клик \(button) \(Int(x)),\(Int(y)) ×\(max(1, min(3, count)))" + (accessibilityTrusted ? "" : " (нужно разрешение Accessibility для ввода)")
    }

    func move(x: Double, y: Double) -> String {
        _ = postMouse(.mouseMoved, point: CGPoint(x: x, y: y))
        return "Курсор перемещён в \(Int(x)),\(Int(y))."
    }

    func scroll(dx: Int32, dy: Int32) -> String {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else {
            return "Не удалось создать событие прокрутки."
        }
        event.post(tap: .cghidEventTap)
        return "Прокрутка dx=\(dx), dy=\(dy)."
    }

    func typeText(_ text: String) -> String {
        guard !text.isEmpty else { return "Пустой текст." }
        for scalar in text.unicodeScalars {
            var unit = Array(String(scalar).utf16)
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { continue }
            down.keyboardSetUnicodeString(stringLength: unit.count, unicodeString: &unit)
            up.keyboardSetUnicodeString(stringLength: unit.count, unicodeString: &unit)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            usleep(8_000)
        }
        return "Введено символов: \(text.count)" + (accessibilityTrusted ? "" : " (нужно разрешение Accessibility для ввода)")
    }

    private static let keyCodes: [String: CGKeyCode] = [
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
        "escape": 53, "esc": 53, "arrowleft": 123, "left": 123, "arrowright": 124, "right": 124,
        "arrowdown": 125, "down": 125, "arrowup": 126, "up": 126, "home": 115, "end": 119,
        "pageup": 116, "pagedown": 121, "f1": 122, "f2": 120, "f3": 99, "f4": 118,
        "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5, "h": 4, "i": 34, "j": 38,
        "k": 40, "l": 37, "m": 46, "n": 45, "o": 31, "p": 35, "q": 12, "r": 15, "s": 1, "t": 17,
        "u": 32, "v": 9, "w": 13, "x": 7, "y": 16, "z": 6
    ]

    func pressKey(_ name: String, modifiers: [String] = []) -> String {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let code = Self.keyCodes[key] else {
            return "Неизвестная клавиша «\(name)»."
        }
        var flags: CGEventFlags = []
        for modifier in modifiers.map({ $0.lowercased() }) {
            switch modifier {
            case "cmd", "command", "meta": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "alt", "option": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: break
            }
        }
        let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
        let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        usleep(20_000)
        up?.post(tap: .cghidEventTap)
        return "Клавиша \(key)" + (modifiers.isEmpty ? "" : " + \(modifiers.joined(separator: "+"))") + " нажата."
    }

    /// Executes a JavaScript program with the global `cua` object. All calls
    /// are synchronous native operations; the result or console output is
    /// returned as text.
    func runCode(_ code: String, workspaceRoot: URL?) -> String {
        guard let context = JSContext() else { return "Ошибка: не удалось создать JavaScriptCore-контекст." }
        var logs: [String] = []
        let logBlock: @convention(block) (String) -> Void = { message in
            if logs.count < 300 { logs.append(Formatting.truncated(message, limit: 4000)) }
        }
        context.setObject(unsafeBitCast(logBlock, to: AnyObject.self), forKeyedSubscript: "melonLog" as NSString)

        let windowsBlock: @convention(block) () -> String = { [weak self] in
            guard let self else { return "[]" }
            return Self.jsonString(self.listWindows())
        }
        let appsBlock: @convention(block) () -> String = { [weak self] in
            guard let self else { return "[]" }
            return Self.jsonString(self.listApps())
        }
        let screenshotBlock: @convention(block) (NSNumber, NSString) -> String = { [weak self] windowID, path in
            guard let self else { return "приложение недоступно" }
            if path.length > 0 {
                return self.screenshot(windowID: windowID.intValue, rect: nil, workspaceRoot: URL(fileURLWithPath: path as String).deletingLastPathComponent())
            }
            return self.screenshot(windowID: windowID.intValue, rect: nil, workspaceRoot: workspaceRoot)
        }
        let clickBlock: @convention(block) (Double, Double, NSString) -> String = { [weak self] x, y, button in
            self?.click(x: x, y: y, button: button as String) ?? "ошибка"
        }
        let typeBlock: @convention(block) (NSString) -> String = { [weak self] text in
            self?.typeText(text as String) ?? "ошибка"
        }
        let keyBlock: @convention(block) (NSString) -> String = { [weak self] key in
            self?.pressKey(key as String) ?? "ошибка"
        }
        let activateBlock: @convention(block) (NSNumber) -> String = { [weak self] pid in
            self?.activate(pid: pid.intValue) ?? "ошибка"
        }
        let launchBlock: @convention(block) (NSString) -> String = { [weak self] name in
            self?.launch(app: name as String) ?? "ошибка"
        }
        let scrollBlock: @convention(block) (NSNumber, NSNumber) -> String = { [weak self] dy, dx in
            self?.scroll(dx: dx.int32Value, dy: dy.int32Value) ?? "ошибка"
        }
        let moveBlock: @convention(block) (Double, Double) -> String = { [weak self] x, y in
            self?.move(x: x, y: y) ?? "ошибка"
        }
        let flagsBlock: @convention(block) () -> String = { [weak self] in
            guard let self else { return "" }
            return "accessibility=\(self.accessibilityTrusted ? "granted" : "missing"), screenRecording=\(self.screenRecordingAllowed ? "granted" : "missing")"
        }
        context.setObject(unsafeBitCast(windowsBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaWindows" as NSString)
        context.setObject(unsafeBitCast(appsBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaApps" as NSString)
        context.setObject(unsafeBitCast(screenshotBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaScreenshot" as NSString)
        context.setObject(unsafeBitCast(clickBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaClick" as NSString)
        context.setObject(unsafeBitCast(typeBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaType" as NSString)
        context.setObject(unsafeBitCast(keyBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaKey" as NSString)
        context.setObject(unsafeBitCast(activateBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaActivate" as NSString)
        context.setObject(unsafeBitCast(launchBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaLaunch" as NSString)
        context.setObject(unsafeBitCast(scrollBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaScroll" as NSString)
        context.setObject(unsafeBitCast(moveBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaMove" as NSString)
        context.setObject(unsafeBitCast(flagsBlock, to: AnyObject.self), forKeyedSubscript: "melonCuaFlags" as NSString)
        context.evaluateScript("""
        var console = {
          log: function() {
            var parts = [];
            for (var i = 0; i < arguments.length; i++) parts.push(typeof arguments[i] === 'string' ? arguments[i] : JSON.stringify(arguments[i]));
            melonLog(parts.join(' '));
          }
        };
        console.info = console.log; console.warn = console.log; console.error = console.log;
        var cua = {
          apps: function() { return JSON.parse(melonCuaApps()); },
          windows: function() { return JSON.parse(melonCuaWindows()); },
          screenshot: function(windowId, path) { return melonCuaScreenshot(windowId == null ? 0 : windowId, path || ''); },
          click: function(x, y, button) { return melonCuaClick(x, y, button || 'left'); },
          type: function(text) { return melonCuaType(String(text)); },
          key: function(name) { return melonCuaKey(String(name)); },
          activate: function(pid) { return melonCuaActivate(pid); },
          launch: function(name) { return melonCuaLaunch(String(name)); },
          scroll: function(dy, dx) { return melonCuaScroll(dy || 0, dx || 0); },
          move: function(x, y) { return melonCuaMove(x, y); },
          permissions: function() { return melonCuaFlags(); }
        };
        """)
        var value = context.evaluateScript(code)
        var failure: String?
        if let exception = context.exception {
            let first = exception.toString() ?? "неизвестная ошибка"
            context.exception = nil
            if code.contains("return"), first.lowercased().contains("return") {
                value = context.evaluateScript("(function(){\n" + code + "\n})()")
                if let second = context.exception {
                    failure = second.toString() ?? first
                }
            } else {
                failure = first
            }
        }
        var resultText = ""
        if let value, !value.isUndefined, !value.isNull {
            if value.isString {
                resultText = value.toString() ?? ""
            } else if let json = context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [value])?.toString(), json != "undefined" {
                resultText = json
            } else {
                resultText = value.toString() ?? ""
            }
        }
        var lines: [String] = []
        if !logs.isEmpty { lines.append("console:\n" + logs.joined(separator: "\n")) }
        if let failure { lines.append("Ошибка: " + failure) }
        lines.append("Результат: " + (resultText.isEmpty ? "(пусто)" : Formatting.truncated(resultText, limit: 8000)))
        lines.append("Права: " + (accessibilityTrusted ? "Accessibility OK" : "Accessibility не выдано") + " · " + (screenRecordingAllowed ? "Screen Recording OK" : "Screen Recording не выдано"))
        return lines.joined(separator: "\n")
    }

    private static func jsonString(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }
}
