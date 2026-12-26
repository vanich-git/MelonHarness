import Foundation
import AppKit
import Combine

/// One terminal tab: a persistent interactive shell in a pseudo-terminal.
/// `/usr/bin/script` allocates the PTY for `/bin/zsh -il`, so line editing
/// and prompts work while the app still talks to it through plain pipes.
@MainActor
final class PTYSession: ObservableObject, Identifiable {
    let id: UUID
    var title: String
    var directory: URL
    let createdAt: Date

    @Published var output: String = ""
    @Published var isRunning: Bool = false

    private var process: Process?
    private var inputPipe: Pipe?

    init(id: UUID = UUID(), title: String, directory: URL, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.directory = directory
        self.createdAt = createdAt
    }

    var info: TerminalSessionInfo {
        TerminalSessionInfo(id: id, title: title, directory: directory.path, createdAt: createdAt)
    }

    func startIfNeeded() {
        guard !isRunning else { return }
        start()
    }

    func start() {
        stop()
        let fm = FileManager.default
        var isDir: ObjCBool = false
        var notice = ""
        if !fm.fileExists(atPath: directory.path, isDirectory: &isDir) || !isDir.boolValue {
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                let fallback = fm.homeDirectoryForCurrentUser
                notice = "Папка \(directory.path) недоступна (\(error.localizedDescription)); терминал открыт в \(fallback.path).\n"
                directory = fallback
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", "/bin/zsh", "-il"]
        process.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["NO_COLOR"] = "1"
        env["PROMPT_EOL_MARK"] = ""
        process.environment = env
        let input = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = input
        process.standardOutput = outPipe
        process.standardError = errPipe
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = PTYTerminal.stripANSI(String(decoding: data, as: UTF8.self))
            guard !text.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.output += text
                if self.output.count > 60_000 {
                    self.output = String(self.output.suffix(40_000))
                }
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let text = PTYTerminal.stripANSI(String(decoding: data, as: UTF8.self))
            guard !text.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.output += text
                if self.output.count > 60_000 {
                    self.output = String(self.output.suffix(40_000))
                }
            }
        }
        process.terminationHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isRunning = false
                self?.process = nil
                self?.output += "\n[процесс терминала завершён]\n"
            }
        }
        do {
            try process.run()
        } catch {
            output += "Не удалось запустить терминал: \(error.localizedDescription)\n"
            return
        }
        self.process = process
        self.inputPipe = input
        self.output = notice
        self.isRunning = true
    }

    func send(_ line: String) {
        guard let inputPipe else { return }
        let text = line.hasSuffix("\n") ? line : line + "\n"
        try? inputPipe.fileHandleForWriting.write(contentsOf: Data(text.utf8))
    }

    func sendRaw(_ text: String) {
        guard let inputPipe else { return }
        try? inputPipe.fileHandleForWriting.write(contentsOf: Data(text.utf8))
    }

    func sendSignal(_ name: String) {
        let upper = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper == "INT" || upper == "SIGINT" {
            interrupt()
            return
        }
        let signalNumber: Int32?
        switch upper {
        case "TERM", "SIGTERM": signalNumber = SIGTERM
        case "KILL", "SIGKILL": signalNumber = SIGKILL
        case "HUP", "SIGHUP": signalNumber = SIGHUP
        case "QUIT", "SIGQUIT": signalNumber = SIGQUIT
        case "TSTP", "SIGTSTP": signalNumber = SIGTSTP
        default: signalNumber = nil
        }
        if let signalNumber, let process, process.isRunning {
            kill(process.processIdentifier, signalNumber)
        }
    }

    func interrupt() {
        guard let inputPipe else { return }
        try? inputPipe.fileHandleForWriting.write(contentsOf: Data([0x03]))
    }

    func stop() {
        if let process, process.isRunning {
            process.terminationHandler = nil
            ShellRunner.terminateTree(process)
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
                if process.isRunning { ShellRunner.killTree(process) }
            }
        }
        process = nil
        inputPipe = nil
        isRunning = false
    }
}

/// Terminal tabs: every tab keeps its own zsh in its own folder. The old
/// single-session API (`start(in:)`, `send`, `interrupt`, `output`,
/// `isRunning`) keeps working on the active tab.
@MainActor
final class PTYTerminal: ObservableObject {
    @Published var sessions: [PTYSession] = []
    @Published var activeID: UUID?
    @Published private(set) var revision: Int = 0

    /// Called when tabs are added, closed or restored, so the app can save.
    var onSessionsChanged: (() -> Void)?

    private var cancellables: [UUID: AnyCancellable] = [:]

    var active: PTYSession? {
        if let id = activeID, let session = sessions.first(where: { $0.id == id }) { return session }
        return sessions.first
    }

    // MARK: Legacy single-session API

    var output: String { active?.output ?? "" }
    var isRunning: Bool { active?.isRunning ?? false }

    func start(in directory: URL) {
        if let current = active {
            let sameFolder = current.directory.standardizedFileURL.path == directory.standardizedFileURL.path
            if !sameFolder || !current.isRunning {
                current.stop()
                current.directory = directory
                current.start()
            }
            activeID = current.id
            return
        }
        let session = makeSession(in: directory, title: "Терминал 1")
        activeID = session.id
        session.start()
        notifyChanged()
    }

    func send(_ line: String) {
        active?.send(line)
    }

    func interrupt() {
        active?.interrupt()
    }

    func stop() {
        for session in sessions { session.stop() }
    }

    func terminateForExit() {
        stop()
    }

    // MARK: Tabs

    @discardableResult
    func newSession(in directory: URL, title: String? = nil, start: Bool = true) -> PTYSession {
        let session = makeSession(in: directory, title: title ?? nextTitle())
        activeID = session.id
        if start { session.start() }
        notifyChanged()
        return session
    }

    func selectSession(_ id: UUID) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        activeID = session.id
        session.startIfNeeded()
        notifyChanged()
    }

    func closeSession(_ id: UUID) {
        sessions.first(where: { $0.id == id })?.stop()
        sessions.removeAll { $0.id == id }
        cancellables[id] = nil
        if activeID == id { activeID = sessions.first?.id }
        notifyChanged()
    }

    func session(_ id: UUID) -> PTYSession? {
        sessions.first(where: { $0.id == id })
    }

    /// Restores saved tabs after a restart: shells start when a tab is opened.
    func restore(_ infos: [TerminalSessionInfo]) {
        guard sessions.isEmpty else { return }
        for info in infos {
            let session = PTYSession(
                id: info.id,
                title: info.title,
                directory: URL(fileURLWithPath: info.directory),
                createdAt: info.createdAt
            )
            attach(session)
            sessions.append(session)
        }
        if activeID == nil { activeID = sessions.first?.id }
        notifyChanged()
    }

    var sessionInfos: [TerminalSessionInfo] {
        sessions.map(\.info)
    }

    private func nextTitle() -> String {
        "Терминал \(sessions.count + 1)"
    }

    private func makeSession(in directory: URL, title: String) -> PTYSession {
        let session = PTYSession(title: title, directory: directory)
        attach(session)
        sessions.append(session)
        return session
    }

    private func attach(_ session: PTYSession) {
        cancellables[session.id] = session.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    private func notifyChanged() {
        revision &+= 1
        onSessionsChanged?()
    }

    nonisolated static func stripANSI(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "")
        return s
    }
}
