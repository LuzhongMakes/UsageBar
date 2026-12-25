import Cocoa

// MARK: - 进度条
//
// 菜单项里放的是真实绘制的圆角进度条（不是字符 █░），随系统亮/暗色自动取色。

final class BarView: NSView {
    var percent: Double = 0 { didSet { needsDisplay = true } }
    var color: NSColor = .systemGreen { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let radius = bounds.height / 2
        NSColor.tertiaryLabelColor.withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        let ratio = CGFloat(min(100, max(0, percent)) / 100)
        guard ratio > 0.005 else { return }
        let width = max(bounds.height, bounds.width * ratio)
        let rect = NSRect(x: 0, y: 0, width: min(bounds.width, width), height: bounds.height)
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
}

// MARK: - 一个「主题」面板
//
// 菜单里每个来源（OpenCode / DeepSeek / …）渲染成一块面板：
//
//   OpenCode Go  Go Plus                    刚刚更新
//   5 小时  ████░░░░░░░░░░░░  32%
//           2 小时 14 分后重置 · 今天 20:12
//   …
//
// 新增来源只要给出 Meter 数组，不需要改这里的布局。

final class ProviderPanelView: NSView {

    static let width: CGFloat = 384

    private let padX: CGFloat = 16
    private let labelWidth: CGFloat = 60
    private let percentWidth: CGFloat = 44
    private var rowCount = 0
    private var hasNote = false

    override var isFlipped: Bool { true }

    init(title: String,
         subtitle: String?,
         stamp: String?,
         meters: [Meter],
         note: (text: String, color: NSColor)?,
         now: Date = Date()) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 10))
        rowCount = meters.count
        hasNote = note != nil

        let headerHeight: CGFloat = 30
        let rowHeight: CGFloat = 40
        let noteHeight: CGFloat = 20
        let topPad: CGFloat = 8
        let bottomPad: CGFloat = 8
        let height = topPad + headerHeight
            + CGFloat(meters.count) * rowHeight
            + (note != nil ? noteHeight : 0)
            + bottomPad
        frame = NSRect(x: 0, y: 0, width: Self.width, height: height)

        // 标题
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.frame = NSRect(x: padX, y: topPad + 3, width: 200, height: 17)
        addSubview(titleLabel)

        if let subtitle, !subtitle.isEmpty {
            let badge = NSTextField(labelWithString: subtitle)
            badge.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
            badge.textColor = .secondaryLabelColor
            let x = padX + ceil(titleLabel.intrinsicContentSize.width) + 6
            badge.frame = NSRect(x: x, y: topPad + 5, width: 120, height: 14)
            addSubview(badge)
        }

        if let stamp {
            let stampLabel = NSTextField(labelWithString: stamp)
            stampLabel.font = NSFont.systemFont(ofSize: 10)
            stampLabel.textColor = .tertiaryLabelColor
            stampLabel.alignment = .right
            stampLabel.frame = NSRect(x: Self.width - padX - 150, y: topPad + 5, width: 150, height: 14)
            addSubview(stampLabel)
        }

        // 计量条
        var y = topPad + headerHeight
        for meter in meters {
            addMeterRow(meter, at: y, now: now)
            y += rowHeight
        }

        if let note {
            let noteLabel = NSTextField(wrappingLabelWithString: note.text)
            noteLabel.font = NSFont.systemFont(ofSize: 10.5)
            noteLabel.textColor = note.color
            noteLabel.frame = NSRect(x: padX, y: y + 2, width: Self.width - padX * 2, height: 16)
            addSubview(noteLabel)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    private func addMeterRow(_ meter: Meter, at y: CGFloat, now: Date) {
        let label = NSTextField(labelWithString: meter.label)
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = .labelColor
        label.frame = NSRect(x: padX, y: y + 5, width: labelWidth, height: 16)
        addSubview(label)

        let valueX = Self.width - padX - percentWidth

        if meter.style == .value {
            let value = NSTextField(labelWithString: meter.detail ?? "-")
            value.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
            value.textColor = meter.status == "unavailable" ? .systemRed : .labelColor
            value.alignment = .right
            value.frame = NSRect(x: padX + labelWidth, y: y + 5,
                                 width: Self.width - padX * 2 - labelWidth, height: 17)
            addSubview(value)
            return
        }

        let percent = meter.clamped
        let color = Theme.color(for: percent)

        let barX = padX + labelWidth
        let bar = BarView(frame: NSRect(x: barX, y: y + 10,
                                        width: valueX - barX - 10, height: 6))
        bar.percent = percent
        bar.color = color
        addSubview(bar)

        let value = NSTextField(labelWithString: meter.exhausted ? "已用尽" : Format.percent(percent))
        value.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        value.textColor = color
        value.alignment = .right
        value.frame = NSRect(x: valueX, y: y + 4, width: percentWidth, height: 16)
        addSubview(value)

        // 第二行：多久重置 / 具体时间
        var parts: [String] = []
        if let reset = meter.resetsAt,
           let countdown = Self.countdown(reset, now: now) {
            parts.append(countdown)
            parts.append(Format.resetClock(reset))
        }
        if let detail = meter.detail { parts.append(detail) }
        if parts.isEmpty {
            parts.append(meter.status == "ok" ? "额度正常" : meter.status)
        }

        let sub = NSTextField(labelWithString: parts.joined(separator: " · "))
        sub.font = NSFont.systemFont(ofSize: 10.5)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail
        sub.frame = NSRect(x: barX, y: y + 22, width: Self.width - padX - barX, height: 14)
        addSubview(sub)
    }

    /// 只有「确实会重置」的计量条才显示倒计时，避免余额这类没有窗口的项误导用户。
    private static func countdown(_ date: Date, now: Date) -> String? {
        guard date.timeIntervalSince(now) > 0 else { return "已重置" }
        return Format.countdown(to: date, now: now)
    }
}
