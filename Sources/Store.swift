import Foundation
import Security

// MARK: - 路径

enum AppPaths {
    static let support = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/UsageBar", isDirectory: true)
    static let cache = support.appendingPathComponent("state.json")
    static let config = support.appendingPathComponent("config.json")
    static let log = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/UsageBar.log")

    static func ensure() {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
    }
}

enum Log {
    private static let queue = DispatchQueue(label: "usagebar.log")
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static func write(_ message: String) {
        queue.async {
            AppPaths.ensure()
            let line = "[\(formatter.string(from: Date()))] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: AppPaths.log) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: AppPaths.log)
            }
        }
    }
}

// MARK: - 配置

struct Config: Codable {
    var refreshSeconds: Int = 120
    var statusStyle: String = "worst"        // worst | dot | go
    var enabledProviders: [String] = ["opencode-go"]
    var goEndpoint: String? = nil
    var mock: Bool = false
    /// 密钥来源：provider id -> settings（设置页填写）| keychain（系统钥匙串已有条目）| env（环境变量）
    var keySources: [String: String] = [:]
    /// keychain 来源要读取的条目：provider id -> ["service": …, "account": …]
    var keychainRefs: [String: [String: String]] = [:]

    init() {}

    // 手写解码：老配置文件缺新字段时用默认值，不丢已保存的设置
    private enum CodingKeys: String, CodingKey {
        case refreshSeconds, statusStyle, enabledProviders, goEndpoint, mock, keySources, keychainRefs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        refreshSeconds = try c.decodeIfPresent(Int.self, forKey: .refreshSeconds) ?? 120
        statusStyle = try c.decodeIfPresent(String.self, forKey: .statusStyle) ?? "worst"
        enabledProviders = try c.decodeIfPresent([String].self, forKey: .enabledProviders) ?? ["opencode-go"]
        goEndpoint = try c.decodeIfPresent(String.self, forKey: .goEndpoint)
        mock = try c.decodeIfPresent(Bool.self, forKey: .mock) ?? false
        keySources = try c.decodeIfPresent([String: String].self, forKey: .keySources) ?? [:]
        keychainRefs = try c.decodeIfPresent([String: [String: String]].self, forKey: .keychainRefs) ?? [:]
    }

    static func load() -> Config {
        guard let data = try? Data(contentsOf: AppPaths.config),
              let config = try? JSONDecoder().decode(Config.self, from: data) else {
            return Config()
        }
        return config
    }

    func save() {
        AppPaths.ensure()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: AppPaths.config)
        }
    }
}

// MARK: - Keychain（密钥只落系统钥匙串，不写配置文件、不进日志）

enum Keychain {
    static let appService = "com.chenluzhong.usagebar"

    /// 读本应用自己存的条目（设置页填的 Key）
    static func get(_ account: String) -> String? {
        get(service: appService, account: account)
    }

    /// 读任意通用密码条目（“系统钥匙串已有条目”模式）
    static func get(service: String, account: String) -> String? {
        let svc = service.trimmingCharacters(in: .whitespacesAndNewlines)
        let acc = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !svc.isEmpty, !acc.isEmpty else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svc,
            kSecAttrAccount as String: acc,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        set(value, service: appService, account: account)
    }

    @discardableResult
    static func set(_ value: String, service: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return delete(service: service, account: account) }
        let data = Data(trimmed.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) == errSecSuccess {
            return true
        }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func delete(_ account: String) -> Bool {
        delete(service: appService, account: account)
    }

    @discardableResult
    static func delete(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        return SecItemDelete(query as CFDictionary) == errSecSuccess
    }
}

// MARK: - 密钥来源

enum KeySource: String {
    case settings     // 设置页填写（存本应用钥匙串条目 com.chenluzhong.usagebar）
    case keychain     // 系统钥匙串里已有的任意通用密码条目（自填服务名 + 账户）
    case env          // 环境变量 OPENCODE_API_KEY / DEEPSEEK_API_KEY
}

// MARK: - 抓取中心

final class UsageCenter {
    static let shared = UsageCenter()

    private(set) var snapshots: [String: Snapshot] = [:]
    private(set) var isRefreshing = false
    private(set) var lastRefresh: Date?
    private(set) var refreshStarted: Date?
    var config = Config.load()
    var onChange: (() -> Void)?

    private let lock = NSLock()

    private init() {
        loadCache()
    }

    // MARK: providers

    /// 当前是否处于示例模式（配置勾选或环境变量强制）
    var isMock: Bool {
        config.mock || ProcessInfo.processInfo.environment["USAGEBAR_MOCK"] == "1"
    }

    func providers() -> [UsageProvider] {
        if isMock {
            return [MockProvider()]
        }
        var list: [UsageProvider] = []
        let enabled = config.enabledProviders
        if enabled.contains("opencode-go") {
            list.append(OpenCodeGoProvider(endpoint: config.goEndpoint.flatMap(URL.init(string:))))
        }
        if enabled.contains("deepseek") {
            list.append(DeepSeekProvider())
        }
        return list
    }

    func keySource(for provider: UsageProvider) -> KeySource {
        KeySource(rawValue: config.keySources[provider.id] ?? "") ?? .settings
    }

    /// keychain 来源时，在系统钥匙串里查找的条目（服务名、账户）
    func keychainRef(for provider: UsageProvider) -> (service: String, account: String) {
        let ref = config.keychainRefs[provider.id] ?? [:]
        return ((ref["service"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                (ref["account"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func envCredential(for provider: UsageProvider) -> String? {
        guard !provider.credentialEnv.isEmpty,
              let env = ProcessInfo.processInfo.environment[provider.credentialEnv], !env.isEmpty else { return nil }
        return env
    }

    /// 按当前配置的「密钥来源」解析凭据：
    ///   settings：设置页填的 Key（本应用钥匙串条目），没有再回落环境变量
    ///   keychain：从系统钥匙串指定条目读取
    ///   env      ：只读环境变量
    func credential(for provider: UsageProvider) -> String? {
        switch keySource(for: provider) {
        case .settings:
            if let key = Keychain.get(provider.id), !key.isEmpty { return key }
            return envCredential(for: provider)
        case .keychain:
            let ref = keychainRef(for: provider)
            return Keychain.get(service: ref.service, account: ref.account)
        case .env:
            return envCredential(for: provider)
        }
    }

    func hasCredential(for provider: UsageProvider) -> Bool {
        credential(for: provider) != nil
    }

    /// 没解析到凭据时，给用户看的下一步提示（按来源区分）
    func credentialHint(for provider: UsageProvider) -> String {
        switch keySource(for: provider) {
        case .settings: return "在「设置…」里填入 API Key（存入系统钥匙串）"
        case .keychain: return "在「设置…」里填写系统钥匙串条目的服务名与账户"
        case .env: return "设置环境变量 \(provider.credentialEnv) 后重启应用"
        }
    }

    // MARK: 刷新

    /// 并发抓取所有启用的 provider，结果按 provider 顺序合并；失败保留上一次成功的数据。
    func refresh(force: Bool = false) {
        if isRefreshing {
            // 上一次抓取超过 45 秒还没回来，视为卡住，允许强制重新开始
            let stuck = refreshStarted.map { Date().timeIntervalSince($0) > 45 } ?? false
            guard force && stuck else { return }
            Log.write("上次刷新超时未返回，强制重新开始")
            isRefreshing = false
        }
        refreshStarted = Date()
        let providers = providers()
        if providers.isEmpty { return }
        isRefreshing = true
        onChange?()

        let group = DispatchGroup()
        var results: [String: Snapshot] = [:]

        for provider in providers {
            group.enter()
            let credential = credential(for: provider)
            provider.fetch(credential: credential) { result in
                self.lock.lock()
                switch result {
                case .success(let snapshot):
                    results[provider.id] = snapshot
                case .failure(let error):
                    var snapshot = self.snapshots[provider.id]
                        ?? Snapshot(providerID: provider.id, providerName: provider.displayName,
                                    plan: nil, meters: [], fetchedAt: Date(), error: nil, raw: nil)
                    snapshot.error = error.localizedDescription
                    results[provider.id] = snapshot
                    Log.write("\(provider.id) 抓取失败：\(error.localizedDescription)")
                }
                self.lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: .main) {
            self.lock.lock()
            self.snapshots = results
            self.lock.unlock()
            self.isRefreshing = false
            self.lastRefresh = Date()
            self.saveCache()
            self.onChange?()
        }
    }

    // MARK: 缓存

    private func loadCache() {
        guard let data = try? Data(contentsOf: AppPaths.cache) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let cached = try? decoder.decode([String: Snapshot].self, from: data) else { return }
        snapshots = cached
    }

    private func saveCache() {
        AppPaths.ensure()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(snapshots) {
            try? data.write(to: AppPaths.cache)
        }
    }
}
