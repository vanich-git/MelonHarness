import Foundation
import AppKit

// MARK: - Launch options

struct LaunchOptions {
    var storeDirectory: URL?
    var demo: Bool = false
    var demoEmpty: Bool = false
    var screenshotPath: String?
    var projectPath: String?
    var openIntegration: Bool = false
    var settingsTab: String?
    var providerEditor: String?
    var providerLoad: Bool = false
    var skipAPIProbe: Bool = false
    var selfTest: Bool = false
    var selfTestBaseURL: String?
    var browserSelfTest: Bool = false
    var demoPane: String?
    var openModelPicker: Bool = false
    var openModelPickerPage: String?
    var demoQuestion: Bool = false
    var demoThinking: Bool = false
    var demoLongDraft: Bool = false
    var demoQueue: Bool = false
    var dumpRequest: Bool = false
    var autoSend: String?
    var openProjectDetails: Bool = false
    var openThoughts: Bool = false
    var demoAgents: Bool = false

    static let current: LaunchOptions = {
        let args = ProcessInfo.processInfo.arguments
        var options = LaunchOptions()

        func value(after flag: String) -> String? {
            guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
            return args[index + 1]
        }

        if let store = value(after: "--store-dir") {
            options.storeDirectory = URL(fileURLWithPath: (store as NSString).expandingTildeInPath)
        }
        options.demo = args.contains("--demo")
        options.demoEmpty = args.contains("--demo-empty")
        options.screenshotPath = value(after: "--screenshot")
        options.projectPath = value(after: "--project-path")
        options.openIntegration = args.contains("--open-integration")
        options.settingsTab = value(after: "--settings-tab")
        options.providerEditor = value(after: "--provider-editor")
        options.providerLoad = args.contains("--provider-load")
        options.skipAPIProbe = args.contains("--skip-api-probe")
        options.selfTest = args.contains("--self-test")
        options.selfTestBaseURL = value(after: "--self-test-base-url")
        options.browserSelfTest = args.contains("--browser-self-test")
        options.demoPane = value(after: "--demo-pane")
        options.openModelPicker = args.contains("--open-model-picker")
        options.openModelPickerPage = value(after: "--open-model-picker-page")
        options.demoQuestion = args.contains("--demo-question")
        options.demoThinking = args.contains("--demo-thinking")
        options.demoLongDraft = args.contains("--demo-long-draft")
        options.demoQueue = args.contains("--demo-queue")
        options.dumpRequest = args.contains("--dump-request")
        options.autoSend = value(after: "--auto-send")
        options.openProjectDetails = args.contains("--open-project-details")
        options.openThoughts = args.contains("--open-thoughts")
        options.demoAgents = args.contains("--demo-agents")
        return options
    }()
}

/// App-wide exit hooks: AppModel registers a closure that stops running
/// processes and flushes the store before any `exit()` path.
@MainActor
enum AppLifecycle {
    static var prepareForExit: (() -> Void)?

    static func terminateAndFlush() {
        prepareForExit?()
    }
}

// MARK: - Formatting

enum Formatting {
    static func greeting(for date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<12: return "Доброе утро,"
        case 12..<18: return "Добрый день,"
        case 18..<23: return "Добрый вечер,"
        default: return "Доброй ночи,"
        }
    }

    static func firstName(from fullName: String) -> String {
        let trimmed = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.split(whereSeparator: { $0 == " " || $0 == "," }).first else { return "друг" }
        let word = String(first)
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    private static let shortDateLock = NSLock()
    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMM"
        return formatter
    }()

    private static let timeLock = NSLock()
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = .current
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func shortRelativeDate(_ date: Date, now: Date = Date()) -> String {
        let delta = max(0, now.timeIntervalSince(date))
        if delta < 60 { return "сейчас" }
        if delta < 3600 { return "\(Int(delta / 60)) мин" }
        if delta < 86_400 { return "\(Int(delta / 3600)) ч" }
        if delta < 172_800 { return "вчера" }
        if delta < 604_800 * 7 { return "\(Int(delta / 86_400)) дн" }
        shortDateLock.lock()
        defer { shortDateLock.unlock() }
        return shortDateFormatter.string(from: date)
    }

    static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000).replacingOccurrences(of: ".0M", with: "M")
        }
        if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000).replacingOccurrences(of: ".0k", with: "k")
        }
        return "\(count)"
    }

    static func cleanOneLine(_ text: String) -> String {
        // Manual whitespace folding is much faster than a regular expression
        // and is called for every request preview and tool description.
        var output = ""
        output.reserveCapacity(text.utf8.count)
        var pendingSpace = false
        var started = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                if started { pendingSpace = true }
            } else {
                if pendingSpace {
                    output.append(" ")
                    pendingSpace = false
                }
                output.unicodeScalars.append(scalar)
                started = true
            }
        }
        return output
    }

    static func truncated(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func time(_ date: Date) -> String {
        timeLock.lock()
        defer { timeLock.unlock() }
        return timeFormatter.string(from: date)
    }

    static func duration(_ ms: Int) -> String {
        if ms < 1000 { return "\(ms) мс" }
        return String(format: "%.1f с", Double(ms) / 1000)
    }

    /// Countdown like «5 ч 12 мин» or «40 с» for timers and resets.
    static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 { return "\(hours) ч \(minutes) мин" }
        if minutes > 0 { return "\(minutes) мин \(secs) с" }
        return "\(secs) с"
    }

    static func errorText(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription, !description.isEmpty {
            return description
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return "Нет соединения с интернетом."
            case NSURLErrorTimedOut:
                return "Сервер не ответил вовремя."
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost:
                return "Не удалось подключиться к серверу."
            case NSURLErrorCancelled:
                return "Запрос отменён."
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                return "Соединение заблокировано политикой ATS."
            default:
                break
            }
        }
        return ns.localizedDescription
    }
}

// MARK: - Toast

@MainActor
final class ToastCenter: ObservableObject {
    @Published var toast: ToastMessage?
    private var task: Task<Void, Never>?

    func show(_ text: String, kind: ToastKind = .info, duration: TimeInterval = 3.4) {
        task?.cancel()
        let message = ToastMessage(text: text, kind: kind)
        toast = message
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self?.toast?.id == message.id { self?.toast = nil }
            }
        }
    }

    func dismiss() {
        task?.cancel()
        toast = nil
    }
}
