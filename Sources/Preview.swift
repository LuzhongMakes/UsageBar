import Cocoa

// MARK: - 离线预览（把下拉面板渲染成图片，用于验收视觉，不依赖屏幕录制权限）
//
//   UsageBar --render-preview /tmp/panel.png
//
// 走的是和真实菜单完全相同的 ProviderPanelView，所以看到的就是点开菜单后的样子。
// 同时输出深色 / 浅色两张，方便确认在两种系统外观下都正常。

final class PreviewCanvas: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
    }
}

final class HairlineView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.fill()
    }
}

private func previewCanvas(panels: [NSView]) -> PreviewCanvas {
    let canvas = PreviewCanvas(frame: NSRect(x: 0, y: 0, width: ProviderPanelView.width, height: 10))
    var y: CGFloat = 0
    for (index, panel) in panels.enumerated() {
        if index > 0 {
            let line = HairlineView(frame: NSRect(x: 12, y: y, width: ProviderPanelView.width - 24, height: 1))
            canvas.addSubview(line)
            y += 1
        }
        panel.frame.origin = NSPoint(x: 0, y: y)
        canvas.addSubview(panel)
        y += panel.frame.height
    }
    canvas.frame = NSRect(x: 0, y: 0, width: ProviderPanelView.width, height: y)
    return canvas
}

private func png(from view: NSView) -> Data? {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep.representation(using: .png, properties: [:])
}

func renderPreview(to path: String) -> Int32 {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    guard let data = mockSnapshot() else {
        FileHandle.standardError.write(Data("预览失败：拿不到示例数据\n".utf8))
        return 1
    }

    let goPanel = ProviderPanelView(title: "OpenCode Go", subtitle: "Go Plus",
                                    stamp: "刚刚更新", meters: data.meters, note: nil)

    let balance = Meter(id: "balance-CNY", label: "余额 CNY", percent: 0, status: "ok",
                        resetsAt: nil, detail: "¥110.00（含赠送 10.00）", style: .value)
    let balancePanel = ProviderPanelView(title: "DeepSeek 余额", subtitle: nil,
                                         stamp: "3 分钟前更新", meters: [balance], note: nil)

    let codexMeters = [
        Meter(id: "rolling", label: "5 小时", percent: 100, status: "rate-limited",
              resetsAt: Date().addingTimeInterval(41 * 60), detail: nil, style: .percent),
        Meter(id: "weekly", label: "本周", percent: 78, status: "ok",
              resetsAt: Date().addingTimeInterval(3 * 86400 + 5 * 3600), detail: nil, style: .percent),
    ]
    let codexPanel = ProviderPanelView(title: "Codex（示例）", subtitle: "Plus",
                                       stamp: "1 分钟前更新", meters: codexMeters,
                                       note: ("⚠︎ 5 小时额度已用尽，可切到免费模型", .systemRed))

    var written: [String] = []
    for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)] {
        let canvas = previewCanvas(panels: [goPanel, balancePanel, codexPanel])
        canvas.appearance = NSAppearance(named: appearance)
        canvas.layoutSubtreeIfNeeded()

        let output = name == "dark" ? path : path.replacingOccurrences(of: ".png", with: "-light.png")
        if let data = png(from: canvas) {
            try? data.write(to: URL(fileURLWithPath: output))
            written.append(output)
        }
        if name == "dark" {
            let pdf = canvas.dataWithPDF(inside: canvas.bounds)
            try? pdf.write(to: URL(fileURLWithPath: path + ".pdf"))
        }
    }

    print("已生成：\(written.joined(separator: "、"))（\(Int(ProviderPanelView.width))×\(Int(ProviderPanelView.width)) 逻辑点）")
    return written.isEmpty ? 1 : 0
}

/// 同步跑一次 mock provider，拿固定示例数据
func mockSnapshot() -> Snapshot? {
    let semaphore = DispatchSemaphore(value: 0)
    var result: Snapshot?
    MockProvider().fetch(credential: nil) { outcome in
        if case .success(let snapshot) = outcome { result = snapshot }
        semaphore.signal()
    }
    semaphore.wait()
    return result
}
