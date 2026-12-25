import Foundation

// MARK: - 计量条与快照
//
// 一个 provider 抓一次数据得到一个 Snapshot，里面 1..n 个 Meter。
// Meter 统一表达「百分比用量」（5 小时 / 本周 / 本月）和「绝对值」（余额）两种形态，
// 这样以后接 DeepSeek 余额、Codex 额度都不用改 UI 层。

struct Meter: Codable, Equatable {
    enum Style: String, Codable { case percent, value }

    var id: String
    var label: String
    var percent: Double          // 0...100；style == .value 时无意义
    var status: String           // ok / rate-limited / unknown
    var resetsAt: Date?
    var detail: String?          // 例如 "剩余 $12.30"
    var style: Style = .percent
}

struct Snapshot: Codable {
    var providerID: String
    var providerName: String
    var plan: String?
    var meters: [Meter]
    var fetchedAt: Date
    var error: String?           // 抓取失败原因（旧数据会保留）
    var raw: String?             // 原始响应，供「诊断」窗口查看
}

extension Meter {
    var exhausted: Bool { status == "rate-limited" || style == .percent && percent >= 99.5 }
    var clamped: Double { min(100, max(0, percent)) }
}

extension Snapshot {
    var worstPercent: Double {
        meters.filter { $0.style == .percent }.map(\.clamped).max() ?? 0
    }
}

// MARK: - 展示格式

enum Format {
    static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    /// 用 Unicode 方块拼进度条：██████░░░░
    static func bar(_ value: Double, cells: Int = 10) -> String {
        let clamped = min(100, max(0, value))
        let filled = Int((clamped / 100 * Double(cells)).rounded())
        return String(repeating: "█", count: filled) + String(repeating: "░", count: max(0, cells - filled))
    }

    static func countdown(to date: Date, now: Date = Date()) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 { return "即将重置" }
        if seconds < 3600 { return "\(max(1, Int(seconds / 60))) 分钟后重置" }
        if seconds < 86400 {
            let h = Int(seconds / 3600)
            let m = Int(seconds.truncatingRemainder(dividingBy: 3600) / 60)
            return m > 0 ? "\(h) 小时 \(m) 分后重置" : "\(h) 小时后重置"
        }
        let d = Int(seconds / 86400)
        let h = Int(seconds.truncatingRemainder(dividingBy: 86400) / 3600)
        return h > 0 ? "\(d) 天 \(h) 小时后重置" : "\(d) 天后重置"
    }

    static func resetClock(_ date: Date) -> String {
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        if cal.isDateInToday(date) {
            f.dateFormat = "今天 HH:mm"
        } else if cal.isDateInTomorrow(date) {
            f.dateFormat = "明天 HH:mm"
        } else if date.timeIntervalSinceNow < 7 * 86400 {
            f.dateFormat = "EEE HH:mm"
        } else {
            f.dateFormat = "MM-dd HH:mm"
        }
        return f.string(from: date)
    }

    static func age(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return "刚刚更新" }
        if s < 3600 { return "\(Int(s / 60)) 分钟前更新" }
        if s < 86400 { return "\(Int(s / 3600)) 小时前更新" }
        return "\(Int(s / 86400)) 天前更新"
    }

    /// 严重度：0 正常 / 1 偏高 / 2 告急
    static func severity(_ percent: Double) -> Int {
        if percent >= 90 { return 2 }
        if percent >= 70 { return 1 }
        return 0
    }
}
