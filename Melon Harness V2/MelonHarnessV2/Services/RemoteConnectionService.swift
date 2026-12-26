import Foundation
import Network
import AppKit

/// Web remote connection for Melon Harness: a small local HTTP server with a
/// pairing token, status API and a web form that sends a message to the
/// current chat. The address is shown with a QR code in Settings; extra
/// pairings receive per-device tokens in `remote-devices.json`.
@MainActor
final class RemoteConnectionService: ObservableObject {
    static let shared = RemoteConnectionService()

    struct PairedDevice: Codable, Identifiable, Hashable {
        var id: UUID = UUID()
        var name: String
        var token: String
        var createdAt: Date = Date()
        var lastSeenAt: Date?
    }

    @Published private(set) var isRunning = false
    @Published private(set) var port: UInt16?
    @Published private(set) var token: String = ""
    @Published private(set) var devices: [PairedDevice] = []
    @Published private(set) var errorText: String?
    @Published private(set) var lastActivity: String?
    @Published private(set) var pairedDeviceName: String?

    var onMessage: ((String) -> Void)?
    var onPair: ((String) -> Void)?
    var statusProvider: (() -> [String: String])?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "su.melon.harness.remote", qos: .userInitiated)
    private let defaults = UserDefaults.standard

    private var devicesFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Melon Harness V2/remote-devices.json")
    }

    private init() {
        token = defaults.string(forKey: "melonHarness.remote.token") ?? ""
        if token.isEmpty { regenerateToken() }
        loadDevices()
    }

    var address: String? {
        guard let port else { return nil }
        let host = Self.localAddress() ?? "127.0.0.1"
        return "http://\(host):\(port)"
    }

    var pairURL: String? {
        guard let address else { return nil }
        return "\(address)/?token=\(token)"
    }

    func regenerateToken() {
        token = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)).lowercased()
        defaults.set(token, forKey: "melonHarness.remote.token")
    }

    func start() {
        guard !isRunning else { return }
        errorText = nil
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.handle(connection)
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.port = self.listener?.port?.rawValue
                        self.isRunning = true
                        self.errorText = nil
                    case .failed(let error):
                        self.errorText = "Сервер не запустился: \(error.localizedDescription)"
                        self.isRunning = false
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            errorText = "Не удалось открыть порт: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        port = nil
    }

    func toggle() {
        if isRunning { stop() } else { start() }
    }

    // MARK: - Devices

    func pairDevice(name rawName: String) -> PairedDevice {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Устройство" : rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let device = PairedDevice(
            name: Formatting.truncated(name, limit: 60),
            token: String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20)).lowercased()
        )
        devices.append(device)
        saveDevices()
        return device
    }

    func revokeDevice(_ id: UUID) {
        devices.removeAll { $0.id == id }
        saveDevices()
    }

    private func loadDevices() {
        guard let data = try? Data(contentsOf: devicesFile) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        devices = (try? decoder.decode([PairedDevice].self, from: data)) ?? []
    }

    private func saveDevices() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(devices) {
            try? FileManager.default.createDirectory(at: devicesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: devicesFile, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: devicesFile.path)
        }
    }

    // MARK: - HTTP

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection: connection, buffer: Data())
    }

    private nonisolated func receive(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            var accumulated = buffer
            if let data { accumulated.append(data) }
            let text = String(decoding: accumulated, as: UTF8.self)
            if let headerRange = text.range(of: "\r\n\r\n") {
                let headerPart = String(text[..<headerRange.lowerBound])
                let contentLength = Self.contentLength(in: headerPart)
                let bodyData = Data(text[headerRange.upperBound...].utf8)
                if bodyData.count >= contentLength || isComplete || error != nil {
                    let body = bodyData.prefix(contentLength)
                    Task { @MainActor [weak self] in
                        self?.respond(header: headerPart, body: Data(body), connection: connection)
                    }
                    return
                }
            }
            if isComplete || error != nil {
                Task { @MainActor [weak self] in
                    self?.sendResponse(connection: connection, status: 400, contentType: "text/plain; charset=utf-8", body: Data("Bad Request".utf8))
                }
                return
            }
            if accumulated.count > 262_144 {
                self?.sendResponse(connection: connection, status: 413, contentType: "text/plain; charset=utf-8", body: Data("Payload Too Large".utf8))
                return
            }
            self?.receive(connection: connection, buffer: accumulated)
        }
    }

    private nonisolated static func contentLength(in header: String) -> Int {
        for line in header.split(separator: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                return Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
    }

    private func respond(header: String, body: Data, connection: NWConnection) {
        let lines = header.split(separator: "\r\n").map(String.init)
        guard let requestLine = lines.first else {
            sendResponse(connection: connection, status: 400, contentType: "text/plain; charset=utf-8", body: Data("Bad Request".utf8))
            return
        }
        let parts = requestLine.split(separator: " ").map(String.init)
        guard parts.count >= 2 else {
            sendResponse(connection: connection, status: 400, contentType: "text/plain; charset=utf-8", body: Data("Bad Request".utf8))
            return
        }
        let method = parts[0].uppercased()
        let target = parts[1]
        let components = URLComponents(string: "http://localhost" + target)
        let path = components?.path ?? "/"
        let query = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let pair = line.split(separator: ":", maxSplits: 1).map(String.init)
            if pair.count == 2 { headers[pair[0].trimmingCharacters(in: .whitespaces).lowercased()] = pair[1].trimmingCharacters(in: .whitespaces) }
        }
        let provided = query["token"] ?? headers["x-melon-token"] ?? headers["authorization"]?.replacingOccurrences(of: "Bearer ", with: "")
        let validTokens = [token] + devices.map(\.token)
        let authorized = !validTokens.isEmpty && validTokens.contains(provided ?? "")
        lastActivity = "\(method) \(path)"

        switch (method, path) {
        case ("GET", "/"):
            let html = landingPage(authenticated: authorized)
            sendResponse(connection: connection, status: 200, contentType: "text/html; charset=utf-8", body: Data(html.utf8))
        case ("GET", "/api/status"):
            guard authorized else { sendUnauthorized(connection); return }
            var status = statusProvider?() ?? [:]
            status["app"] = "Melon Harness"
            status["version"] = CoreManifest.appVersion
            status["remote"] = "local"
            let json = Self.jsonString(status)
            sendResponse(connection: connection, status: 200, contentType: "application/json; charset=utf-8", body: Data(json.utf8))
        case ("POST", "/api/message"):
            guard authorized else { sendUnauthorized(connection); return }
            var text = ""
            if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let value = object["text"] as? String {
                text = value
            } else if let raw = String(data: body, encoding: .utf8) {
                if let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any], let value = object["text"] as? String {
                    text = value
                } else if let queryText = query["text"] {
                    text = queryText
                } else if raw.contains("text=") {
                    let form = URLComponents(string: "http://x/?" + raw)
                    text = form?.queryItems?.first(where: { $0.name == "text" })?.value ?? ""
                }
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                sendResponse(connection: connection, status: 400, contentType: "application/json; charset=utf-8", body: Data(#"{"ok":false,"error":"empty text"}"#.utf8))
                return
            }
            if let onMessage {
                onMessage(trimmed)
                sendResponse(connection: connection, status: 200, contentType: "application/json; charset=utf-8", body: Data(#"{"ok":true}"#.utf8))
            } else {
                sendResponse(connection: connection, status: 503, contentType: "application/json; charset=utf-8", body: Data(#"{"ok":false,"error":"app is not ready"}"#.utf8))
            }
        case ("POST", "/api/pair"):
            guard authorized else { sendUnauthorized(connection); return }
            var name = "Устройство"
            if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let value = object["name"] as? String, !value.isEmpty {
                name = value
            }
            let device = pairDevice(name: name)
            pairedDeviceName = device.name
            onPair?(device.name)
            let payload = Self.jsonString(["ok": true, "deviceId": device.id.uuidString, "token": device.token, "name": device.name])
            sendResponse(connection: connection, status: 200, contentType: "application/json; charset=utf-8", body: Data(payload.utf8))
        default:
            sendResponse(connection: connection, status: 404, contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8))
        }
    }

    private func sendUnauthorized(_ connection: NWConnection) {
        sendResponse(connection: connection, status: 401, contentType: "application/json; charset=utf-8", body: Data(#"{"ok":false,"error":"unauthorized"}"#.utf8))
    }

    private nonisolated func sendResponse(connection: NWConnection, status: Int, contentType: String, body: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        case 413: reason = "Payload Too Large"
        case 503: reason = "Service Unavailable"
        default: reason = "OK"
        }
        var response = "HTTP/1.1 \(status) \(reason)\r\n"
        response += "Content-Type: \(contentType)\r\n"
        response += "Content-Length: \(body.count)\r\n"
        response += "Cache-Control: no-store\r\n"
        response += "Connection: close\r\n\r\n"
        var data = Data(response.utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func landingPage(authenticated: Bool) -> String {
        let appVersion = CoreManifest.appVersion
        let status = statusProvider?() ?? [:]
        let thread = Self.escape(status["thread"] ?? "Новый чат")
        let model = Self.escape(status["model"] ?? "")
        return """
        <!doctype html><html lang="ru"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Melon Harness · Remote</title>
        <style>
        body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#212121;color:#e5e5e5;margin:0;padding:24px}
        .card{max-width:560px;margin:0 auto;background:#282828;border:1px solid #3a3a3a;border-radius:18px;padding:20px}
        h1{font-size:20px;margin:0 0 4px} .muted{color:#a2a2a2;font-size:13px}
        textarea{width:100%;min-height:96px;box-sizing:border-box;margin-top:14px;padding:10px;border-radius:12px;border:1px solid #4a4a4a;background:#1d1d1d;color:#e5e5e5;font:14px -apple-system,sans-serif}
        button{margin-top:10px;padding:8px 16px;border-radius:999px;border:0;background:#ffda6c;color:#211c11;font-weight:600;cursor:pointer}
        .pill{display:inline-block;margin-top:8px;padding:3px 9px;border-radius:999px;border:1px solid #4a4a4a;font-size:12px;color:#bbbbbb}
        #out{margin-top:10px;font-size:13px;color:#8be5ae}
        </style></head><body><div class="card">
        <h1>Melon Harness</h1><div class="muted">Версия \(Self.escape(appVersion)) · удалённое подключение</div>
        <div class="pill">Чат: \(thread)\(model.isEmpty ? "" : " · модель: " + model)</div>
        <p class="muted">Отправьте сообщение в открытый чат на этом Mac.</p>
        <textarea id="text" placeholder="Сообщение агенту…"></textarea><br>
        <button onclick="sendMsg()">Отправить</button><div id="out"></div></div>
        <script>
        const token = new URLSearchParams(location.search).get('token') || '';
        async function sendMsg(){
          const text = document.getElementById('text').value.trim();
          if(!text) return;
          const r = await fetch('/api/message',{method:'POST',headers:{'Content-Type':'application/json','X-Melon-Token':token},body:JSON.stringify({text})});
          const j = await r.json().catch(()=>({}));
          document.getElementById('out').textContent = j.ok ? 'Отправлено' : ('Ошибка: ' + (j.error || r.status));
          if(j.ok) document.getElementById('text').value = '';
        }
        </script></body></html>
        """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func jsonString(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private static func localAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            if let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let value = String(cString: host)
                        if !value.isEmpty, value != "127.0.0.1" { address = value; break }
                    }
                }
            }
            pointer = interface.ifa_next
        }
        return address ?? "127.0.0.1"
    }
}
