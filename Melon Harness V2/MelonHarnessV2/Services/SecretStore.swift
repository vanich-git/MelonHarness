import Foundation

/// Stores API keys and MCP tokens in the macOS Keychain, mirrored into a
/// private `secrets.json` (0600) as a transparent fallback. Ad-hoc signed
/// builds change code identity on every update, and a Keychain read could
/// otherwise block on an access dialog; the local mirror keeps startup fast
/// and secrets available offline. Values stay scoped per data directory.
final class SecretStore {
    static let service = "su.melon.harness.v2.secrets"

    private let scope: String
    private let fallbackURL: URL
    private let lock = NSLock()
    private let keychainQueue = DispatchQueue(label: "su.melon.harness.secrets.keychain", qos: .utility)
    private var cache: [String: String] = [:]
    private var loaded = false

    init(directory: URL) {
        self.scope = SecretStore.scopeID(for: directory.standardizedFileURL.path)
        self.fallbackURL = directory.appendingPathComponent("secrets.json")
    }

    /// Stable FNV-1a hash of the data folder path.
    static func scopeID(for path: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    private func account(_ name: String) -> String {
        "\(scope).\(name)"
    }

    private func loadCacheLocked() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fallbackURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        for (key, value) in object {
            if let text = value as? String, !text.isEmpty {
                cache[key] = text
            }
        }
    }

    /// Re-reads the mirror so two stores in the same process (harness and MCP)
    /// never overwrite each other's entries.
    private func persistFallbackLocked() {
        var merged: [String: String] = [:]
        if let data = try? Data(contentsOf: fallbackURL),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (key, value) in object {
                if let text = value as? String, !text.isEmpty { merged[key] = text }
            }
        }
        for (key, value) in cache {
            if value.isEmpty { merged.removeValue(forKey: key) } else { merged[key] = value }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys]) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: fallbackURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fallbackURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackURL.path)
    }

    func get(_ name: String) -> String? {
        lock.lock()
        loadCacheLocked()
        if let cached = cache[name] {
            lock.unlock()
            return cached.isEmpty ? nil : cached
        }
        lock.unlock()
        // Reads come from the local 0600 mirror: a legacy Keychain read may
        // block on an access dialog after an ad-hoc build changes identity.
        return nil
    }

    @discardableResult
    func set(_ name: String, _ value: String?) -> Bool {
        let text = value ?? ""
        lock.lock()
        loadCacheLocked()
        if let cached = cache[name], cached == text {
            lock.unlock()
            return true
        }
        cache[name] = text
        persistFallbackLocked()
        lock.unlock()
        let keychainAccount = account(name)
        keychainQueue.async {
            if text.isEmpty {
                KeychainStore.remove(account: keychainAccount, service: Self.service)
            } else {
                _ = KeychainStore.set(text, account: keychainAccount, service: Self.service)
            }
        }
        return true
    }

    func remove(_ name: String) {
        _ = set(name, "")
    }

    /// Moves secrets out of the persisted copy before `harness.json` is
    /// written. Values are kept in the 0600 mirror if the Keychain is locked.
    func redact(config: inout AppConfig) {
        if set("config.apiKey", config.apiKey) { config.apiKey = "" }
        if set("config.melonAPIKey", config.melonAPIKey) { config.melonAPIKey = "" }
        for index in config.providers.indices {
            let key = "provider.\(config.providers[index].id.uuidString).apiKey"
            if set(key, config.providers[index].apiKey) {
                config.providers[index].apiKey = ""
            }
        }
    }

    /// Restores secrets missing from a loaded `harness.json` and migrates
    /// legacy plaintext keys into the protected store.
    func hydrate(config: inout AppConfig) {
        if config.apiKey.isEmpty, let stored = get("config.apiKey"), !stored.isEmpty {
            config.apiKey = stored
        } else if !config.apiKey.isEmpty {
            _ = set("config.apiKey", config.apiKey)
        }
        if config.melonAPIKey.isEmpty, let stored = get("config.melonAPIKey"), !stored.isEmpty {
            config.melonAPIKey = stored
        } else if !config.melonAPIKey.isEmpty {
            _ = set("config.melonAPIKey", config.melonAPIKey)
        }
        for index in config.providers.indices {
            let key = "provider.\(config.providers[index].id.uuidString).apiKey"
            if config.providers[index].apiKey.isEmpty, let stored = get(key), !stored.isEmpty {
                config.providers[index].apiKey = stored
            } else if !config.providers[index].apiKey.isEmpty {
                _ = set(key, config.providers[index].apiKey)
            }
        }
    }

    var backendSummary: String {
        "macOS Keychain + резервный secrets.json (0600, ключи не хранятся в harness.json)"
    }
}
