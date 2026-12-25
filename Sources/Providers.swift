import Foundation

// MARK: - 错误

enum ProviderError: LocalizedError {
    case noCredential(String)
    case unauthorized
    case forbidden(String)
    case http(Int, String)
    case decode(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .noCredential(let hint): return hint
        case .unauthorized: return "密钥无效（HTTP 401），请检查 API Key 是否正确"
        case .forbidden(let msg): return "没有开通权限（HTTP 403）：\(msg)"
        case .http(let code, let body): return "HTTP \(code)：\(body)"
        case .decode(let msg): return "响应解析失败：\(msg)"
        case .network(let msg): return "网络错误：\(msg)"
        }
    }
}

// MARK: - HTTP

enum HTTPClient {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 30
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpAdditionalHeaders = ["User-Agent": "usagebar/1.0 (macOS; +https://opencode.ai/docs/go)"]
        return URLSession(configuration: cfg)
    }()

    static func get(_ url: URL, bearer: String?, completion: @escaping (Result<(Int, Data), Error>) -> Void) {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer, !bearer.isEmpty {
            req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        session.dataTask(with: req) { data, resp, err in
            if let err {
                completion(.failure(ProviderError.network(err.localizedDescription)))
                return
            }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            completion(.success((code, data ?? Data())))
        }
        .resume()
    }
}

// MARK: - Provider 协议

protocol UsageProvider {
    var id: String { get }
    var displayName: String { get }
    var shortName: String { get }
    var credentialEnv: String { get }
    func fetch(credential: String?, completion: @escaping (Result<Snapshot, Error>) -> Void)
}

// MARK: - JSON 宽容解析工具

enum JSON {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func number(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    static func date(_ any: Any?) -> Date? {
        if let s = any as? String { return date(from: s) }
        if let n = any as? NSNumber { return Date(timeIntervalSince1970: n.doubleValue / 1000) }
        return nil
    }

    static func date(from string: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFraction.date(from: string) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    static func snippet(_ data: Data, limit: Int = 220) -> String {
        let text = String(data: data, encoding: .utf8) ?? "<\(data.count) bytes>"
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
    }

    static func pretty(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: pretty, encoding: .utf8) else { return nil }
        return text
    }
}

// MARK: - OpenCode Go
//
// 文档：https://opencode.ai/docs/go/#usage
//   GET https://opencode.ai/inference/go/v1/usage
//   Authorization: Bearer <Go 个人 API Key 或服务账号 Key>
// 响应：
//   {"usage":{"rolling":{"status":"ok","percent":30,"resetsAt":"…"},
//             "weekly":{…},"monthly":{…}}}

struct OpenCodeGoProvider: UsageProvider {
    let id = "opencode-go"
    let displayName = "OpenCode Go"
    let shortName = "GO"
    let credentialEnv = "OPENCODE_API_KEY"
    var endpoint: URL

    init(endpoint: URL? = nil) {
        let override = ProcessInfo.processInfo.environment["USAGEBAR_GO_ENDPOINT"]
        self.endpoint = endpoint
            ?? override.flatMap(URL.init(string:))
            ?? URL(string: "https://opencode.ai/inference/go/v1/usage")!
    }

    private let order: [(String, String)] = [("rolling", "5 小时"), ("weekly", "本周"), ("monthly", "本月")]

    func fetch(credential: String?, completion: @escaping (Result<Snapshot, Error>) -> Void) {
        guard let key = credential?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            completion(.failure(ProviderError.noCredential("尚未设置 OpenCode Go 的 API Key")))
            return
        }
        HTTPClient.get(endpoint, bearer: key) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let (code, data)):
                do {
                    let snapshot = try self.parse(code: code, data: data)
                    completion(.success(snapshot))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }

    private func parse(code: Int, data: Data) throws -> Snapshot {
        let raw = JSON.pretty(data) ?? JSON.snippet(data, limit: 2000)
        if code == 401 { throw ProviderError.unauthorized }
        if code == 403 {
            let message = JSON.object(data).flatMap { root -> String? in
                (root["error"] as? [String: Any])?["message"] as? String
            } ?? "当前工作区没有生效中的 Go 订阅"
            throw ProviderError.forbidden(message)
        }
        guard (200..<300).contains(code) else {
            throw ProviderError.http(code, JSON.snippet(data))
        }
        guard let root = JSON.object(data) else {
            throw ProviderError.decode("不是 JSON 对象：\(JSON.snippet(data))")
        }

        let usage = (root["usage"] as? [String: Any])
            ?? (root["data"] as? [String: Any])
            ?? root

        var meters: [Meter] = []
        for (key, label) in order {
            guard let obj = usage[key] as? [String: Any] else { continue }
            let percent = JSON.number(obj["percent"]) ?? JSON.number(obj["used_percent"]) ?? 0
            let status = (obj["status"] as? String) ?? "ok"
            let reset = JSON.date(obj["resetsAt"] ?? obj["resets_at"] ?? obj["reset_at"])
            meters.append(Meter(id: key, label: label, percent: percent, status: status,
                                resetsAt: reset, detail: nil, style: .percent))
        }

        // 「每日」不是 Go 现有限制（官方只给 5 小时/周/月），但接口若新增就自动显示
        for (key, label) in [("daily", "每日"), ("day", "每日"), ("today", "今日")] {
            guard let obj = usage[key] as? [String: Any],
                  let percent = JSON.number(obj["percent"]) else { continue }
            meters.insert(Meter(id: key, label: label, percent: percent,
                                status: (obj["status"] as? String) ?? "ok",
                                resetsAt: JSON.date(obj["resetsAt"] ?? obj["resets_at"]),
                                detail: nil, style: .percent), at: 0)
            break
        }

        // 兜底：接口字段改名时，把任何带 percent 的对象都当成计量条，界面不至于全空
        if meters.isEmpty {
            for (key, value) in usage.sorted(by: { $0.key < $1.key }) {
                guard let obj = value as? [String: Any], let percent = JSON.number(obj["percent"]) else { continue }
                meters.append(Meter(id: key, label: key, percent: percent,
                                    status: (obj["status"] as? String) ?? "ok",
                                    resetsAt: JSON.date(obj["resetsAt"] ?? obj["resets_at"]),
                                    detail: nil, style: .percent))
            }
        }
        guard !meters.isEmpty else {
            throw ProviderError.decode("响应里没有找到 percent 计量条：\(JSON.snippet(data))")
        }

        var plan: String?
        if let p = root["plan"] as? String {
            plan = p
        } else if let sub = root["subscription"] as? [String: Any], let p = sub["plan"] as? String {
            plan = p
        }

        return Snapshot(providerID: id, providerName: displayName, plan: plan, meters: meters,
                        fetchedAt: Date(), error: nil, raw: raw)
    }
}

// MARK: - DeepSeek 余额
//
// 文档：https://api-docs.deepseek.com/api/get-user-balance
//   GET https://api.deepseek.com/user/balance
//   {"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"110.00",
//     "granted_balance":"10.00","topped_up_balance":"100.00"}]}

struct DeepSeekProvider: UsageProvider {
    let id = "deepseek"
    let displayName = "DeepSeek 余额"
    let shortName = "DS"
    let credentialEnv = "DEEPSEEK_API_KEY"
    var endpoint = URL(string: "https://api.deepseek.com/user/balance")!

    func fetch(credential: String?, completion: @escaping (Result<Snapshot, Error>) -> Void) {
        guard let key = credential?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            completion(.failure(ProviderError.noCredential("尚未设置 DeepSeek API Key")))
            return
        }
        HTTPClient.get(endpoint, bearer: key) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let (code, data)):
                do {
                    completion(.success(try self.parse(code: code, data: data)))
                } catch {
                    completion(.failure(error))
                }
            }
        }
    }

    private func parse(code: Int, data: Data) throws -> Snapshot {
        let raw = JSON.pretty(data) ?? JSON.snippet(data, limit: 2000)
        if code == 401 { throw ProviderError.unauthorized }
        guard (200..<300).contains(code) else { throw ProviderError.http(code, JSON.snippet(data)) }
        guard let root = JSON.object(data) else {
            throw ProviderError.decode("不是 JSON 对象：\(JSON.snippet(data))")
        }

        let infos = (root["balance_infos"] as? [[String: Any]]) ?? []
        var meters: [Meter] = []
        for info in infos {
            let currency = (info["currency"] as? String) ?? "CNY"
            let total = JSON.number(info["total_balance"]) ?? 0
            let granted = JSON.number(info["granted_balance"]) ?? 0
            let symbol = currency == "USD" ? "$" : "¥"
            let detail = String(format: "%@%.2f", symbol, total)
                + (granted > 0 ? String(format: "（含赠送 %.2f）", granted) : "")
            meters.append(Meter(id: "balance-\(currency)", label: "余额 \(currency)", percent: 0,
                                status: (root["is_available"] as? Bool) == false ? "unavailable" : "ok",
                                resetsAt: nil, detail: detail, style: .value))
        }
        guard !meters.isEmpty else {
            throw ProviderError.decode("没有 balance_infos：\(JSON.snippet(data))")
        }
        return Snapshot(providerID: id, providerName: displayName, plan: nil, meters: meters,
                        fetchedAt: Date(), error: nil, raw: raw)
    }
}

// MARK: - Mock（无密钥预览 UI / 截图用）

struct MockProvider: UsageProvider {
    let id = "mock"
    let displayName = "OpenCode Go（示例）"
    let shortName = "DEMO"
    let credentialEnv = ""
    var anchor = Date()

    func fetch(credential: String?, completion: @escaping (Result<Snapshot, Error>) -> Void) {
        let jitter = Double(Int.random(in: -3...3))
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: anchor.addingTimeInterval(86400))
        let meters = [
            Meter(id: "daily", label: "每日", percent: 5 + jitter, status: "ok",
                  resetsAt: midnight, detail: nil, style: .percent),
            Meter(id: "rolling", label: "5 小时", percent: 32 + jitter, status: "ok",
                  resetsAt: anchor.addingTimeInterval(2 * 3600 + 14 * 60), detail: nil, style: .percent),
            Meter(id: "weekly", label: "本周", percent: 78, status: "ok",
                  resetsAt: anchor.addingTimeInterval(3 * 86400 + 5 * 3600), detail: nil, style: .percent),
            Meter(id: "monthly", label: "本月", percent: 51, status: "ok",
                  resetsAt: anchor.addingTimeInterval(16 * 86400), detail: nil, style: .percent),
        ]
        let snapshot = Snapshot(providerID: id, providerName: displayName, plan: "Go Plus",
                                meters: meters, fetchedAt: Date(), error: nil,
                                raw: "{\n  \"mock\": true\n}")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            completion(.success(snapshot))
        }
    }
}
