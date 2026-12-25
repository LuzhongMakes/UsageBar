import Cocoa

// MARK: - 颜色

enum Theme {
    static func color(for percent: Double) -> NSColor {
        switch Format.severity(percent) {
        case 2: return .systemRed
        case 1: return .systemOrange
        default: return .systemGreen
        }
    }

    static func gray() -> NSColor { NSColor.secondaryLabelColor }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var settingsWindow: NSWindow?
    private var diagnosticsWindow: NSWindow?
    private var diagnosticsTextView: NSTextView?

    private var keyFields: [String: NSSecureTextField] = [:]
    private var keyStatusLabels: [String: NSTextField] = [:]
    private var keySourcePopups: [String: NSPopUpButton] = [:]
    private var keychainServiceFields: [String: NSTextField] = [:]
    private var keychainAccountFields: [String: NSTextField] = [:]
    private var keychainRows: [String: NSStackView] = [:]
    private var keyEnvLabels: [String: NSTextField] = [:]
    private var settingsStack: NSStackView?
    private var intervalPopup: NSPopUpButton?
    private var stylePopup: NSPopUpButton?
    private var testLabel: NSTextField?
    private var mockCheck: NSButton?

    private let autoLabel = "com.chenluzhong.usagebar"

    // MARK: 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPaths.ensure()
        Log.write("启动 UsageBar \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "dev")")
        UsageCenter.shared.onChange = { [weak self] in
            self?.refreshUI()
        }
        setupStatusItem()
        scheduleTimer()
        UsageCenter.shared.refresh()

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
    }

    @objc private func didWake() {
        Log.write("系统唤醒，刷新一次")
        UsageCenter.shared.refresh()
    }

    // MARK: 状态栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = symbolImage()
        statusItem.button?.imagePosition = .imageLeft
        statusItem.button?.toolTip = "用量条"

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshUI()
    }

    private func symbolImage() -> NSImage? {
        let image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent",
                            accessibilityDescription: "用量")
        image?.isTemplate = true
        return image
    }

    private var now: Date { Date() }

    private func refreshUI() {
        updateStatusTitle()
        scheduleTimer()
    }

    private func updateStatusTitle() {
        guard let button = statusItem.button else { return }
        let center = UsageCenter.shared
        let providers = center.providers()
        let snapshots = providers.compactMap { center.snapshots[$0.id] }

        if center.isRefreshing && snapshots.isEmpty {
            button.attributedTitle = attributed(" 读取中…", color: Theme.gray(), size: 11, mono: false)
            return
        }
        if snapshots.isEmpty {
            button.attributedTitle = attributed(" 未配置", color: Theme.gray(), size: 11, mono: false)
            return
        }

        // 找一个「最告急」的 provider 代表整体状态
        let worst = snapshots.max { a, b in
            let sa = a.error == nil ? Format.severity(a.worstPercent) : -1
            let sb = b.error == nil ? Format.severity(b.worstPercent) : -1
            if sa != sb { return sa < sb }
            return a.worstPercent < b.worstPercent
        } ?? snapshots[0]

        switch center.config.statusStyle {
        case "dot":
            button.attributedTitle = attributed(" ●", color: Theme.color(for: worst.worstPercent), size: 12, mono: false)
        default:
            let prefix = (center.config.statusStyle == "go" || snapshots.count > 1)
                ? "\(providerShortName(worst.providerID)) " : ""
            let text: String
            if let error = worst.error, worst.meters.isEmpty {
                text = "⚠︎"
                button.toolTip = error
            } else {
                let demo = center.isMock ? "示例 " : ""
                text = demo + prefix + Format.percent(worst.worstPercent)
                button.toolTip = tooltipText(snapshots)
            }
            button.attributedTitle = attributed(" " + text, color: Theme.color(for: worst.worstPercent),
                                                size: 11, mono: true)
        }
    }

    private func providerShortName(_ id: String) -> String {
        switch id {
        case "opencode-go": return "GO"
        case "deepseek": return "DS"
        default: return id.uppercased()
        }
    }

    private func attributed(_ text: String, color: NSColor, size: CGFloat, mono: Bool) -> NSAttributedString {
        let font = mono ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
                        : NSFont.systemFont(ofSize: size, weight: .medium)
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    private func tooltipText(_ snapshots: [Snapshot]) -> String {
        snapshots.map { snapshot in
            if let error = snapshot.error, snapshot.meters.isEmpty {
                return "\(snapshot.providerName)：\(error)"
            }
            let parts = snapshot.meters.map { meter -> String in
                if meter.style == .value { return "\(meter.label) \(meter.detail ?? "-")" }
                return "\(meter.label) \(Format.percent(meter.percent))"
            }
            return "\(snapshot.providerName)：" + parts.joined(separator: " · ")
        }
        .joined(separator: "\n")
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let interval = max(30, TimeInterval(UsageCenter.shared.config.refreshSeconds))
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            UsageCenter.shared.refresh()
        }
        timer?.tolerance = 5
    }

    // MARK: 菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let center = UsageCenter.shared
        let providers = center.providers()

        // 打开菜单时若数据已过期（>30 秒）就顺手刷新一次，避免「点了没反应」的感觉
        let stale = center.lastRefresh.map { Date().timeIntervalSince($0) > 30 } ?? true
        if stale, !center.isRefreshing, providers.contains(where: { center.hasCredential(for: $0) }) {
            center.refresh()
        }

        if providers.isEmpty {
            menu.addItem(infoItem("没有启用任何用量来源", color: Theme.gray()))
            menu.addItem(.separator())
            menu.addItem(actionItem("设置…", #selector(openSettings), key: ","))
            menu.addItem(quitItem())
            return
        }

        for (index, provider) in providers.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            addSection(menu, provider: provider, snapshot: center.snapshots[provider.id], center: center)
        }

        menu.addItem(.separator())
        let refresh = actionItem(center.isRefreshing ? "刷新中…" : "立即刷新", #selector(refreshNow), key: "r")
        refresh.isEnabled = !center.isRefreshing
        menu.addItem(refresh)
        menu.addItem(actionItem("复制当前状态", #selector(copySummary), key: "c"))
        menu.addItem(actionItem("设置…", #selector(openSettings), key: ","))
        menu.addItem(actionItem("诊断…", #selector(openDiagnostics), key: "d"))

        let stamp = center.lastRefresh.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .medium) } ?? "—"
        let mode = center.isMock ? "示例模式（未联网）" : "每 \(center.config.refreshSeconds) 秒自动刷新"
        menu.addItem(infoItem("上次刷新 \(stamp) · \(mode)", color: Theme.gray(), size: 10))

        let auto = actionItem("开机自动启动", #selector(toggleAutostart), key: "")
        auto.state = FileManager.default.fileExists(atPath: autostartPath.path) ? .on : .off
        menu.addItem(auto)

        menu.addItem(.separator())
        menu.addItem(quitItem())
    }

    private func addSection(_ menu: NSMenu, provider: UsageProvider, snapshot: Snapshot?, center: UsageCenter) {
        let configured = center.hasCredential(for: provider)
        let stamp = snapshot.map { Format.age($0.fetchedAt, now: now) }

        var meters: [Meter] = []
        var note: (text: String, color: NSColor)?

        if !configured {
            note = (center.credentialHint(for: provider), .systemOrange)
        } else if let snapshot {
            meters = snapshot.meters
            if let error = snapshot.error {
                note = ("⚠︎ \(error)", .systemRed)
            }
        } else {
            note = ("正在读取…", .secondaryLabelColor)
        }

        let panel = ProviderPanelView(title: provider.displayName,
                                      subtitle: snapshot?.plan,
                                      stamp: stamp,
                                      meters: meters,
                                      note: note,
                                      now: now)
        let item = NSMenuItem()
        item.view = panel
        menu.addItem(item)
    }

    private func infoItem(_ text: String, color: NSColor, size: CGFloat = 12, bold: Bool = false) -> NSMenuItem {
        let item = NSMenuItem()
        item.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: bold ? NSFont.systemFont(ofSize: size + 1, weight: .semibold) : NSFont.systemFont(ofSize: size),
            .foregroundColor: color,
        ])
        item.isEnabled = false
        return item
    }

    private func actionItem(_ title: String, _ selector: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    private func quitItem() -> NSMenuItem {
        let item = NSMenuItem(title: "退出用量条", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return item
    }

    // MARK: 动作

    @objc private func refreshNow() {
        Log.write("手动刷新")
        testLabel?.stringValue = "正在刷新…"
        UsageCenter.shared.refresh(force: true)
    }

    @objc private func copySummary() {
        let center = UsageCenter.shared
        var lines: [String] = []
        for provider in center.providers() {
            guard let snapshot = center.snapshots[provider.id] else { continue }
            lines.append("\(provider.displayName)\(snapshot.plan.map { "（\($0)）" } ?? "")  \(Format.age(snapshot.fetchedAt, now: now))")
            for meter in snapshot.meters {
                if meter.style == .value {
                    lines.append("  \(meter.label)：\(meter.detail ?? "-")")
                } else {
                    var line = "  \(meter.label)：\(Format.percent(meter.percent)) \(Format.bar(meter.percent, cells: 10))"
                    if let reset = meter.resetsAt {
                        line += "  \(Format.countdown(to: reset, now: now))（\(Format.resetClock(reset))）"
                    }
                    lines.append(line)
                }
            }
            if let error = snapshot.error { lines.append("  ⚠︎ \(error)") }
        }
        let text = lines.isEmpty ? "用量条：暂无数据" : lines.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        Log.write("已复制状态摘要")
    }

    @objc private func toggleAutostart() {
        let path = autostartPath
        if FileManager.default.fileExists(atPath: path.path) {
            try? FileManager.default.removeItem(at: path)
            launchctl(["bootout", "gui/\(getuid())", path.path])
            Log.write("已关闭开机自启")
        } else {
            let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
            let plist: [String: Any] = [
                "Label": autoLabel,
                "ProgramArguments": [executable],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive",
            ]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? data.write(to: path)
                launchctl(["bootstrap", "gui/\(getuid())", path.path])
                Log.write("已开启开机自启：\(path.path)")
            }
        }
    }

    private var autostartPath: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(autoLabel).plist")
    }

    private func launchctl(_ args: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        try? process.run()
    }

    // MARK: 设置窗口

    private var allProviders: [UsageProvider] {
        [OpenCodeGoProvider(), DeepSeekProvider()]
    }

    @objc private func openSettings() {
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 480),
                              styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "用量条设置"
        window.isReleasedWhenClosed = false
        window.center()

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        settingsStack = stack

        let intro = NSTextField(wrappingLabelWithString:
            "API Key 有三种来源：设置页填写（存本应用钥匙串 com.chenluzhong.usagebar）、系统钥匙串已有条目（自填服务名与账户）、环境变量。都不写配置文件、不进日志。")
        intro.font = NSFont.systemFont(ofSize: 11)
        intro.textColor = Theme.gray()
        intro.preferredMaxLayoutWidth = 440
        stack.addArrangedSubview(intro)

        keyFields.removeAll()
        keyStatusLabels.removeAll()
        keySourcePopups.removeAll()
        keychainServiceFields.removeAll()
        keychainAccountFields.removeAll()
        keychainRows.removeAll()
        keyEnvLabels.removeAll()
        for provider in allProviders {
            addProviderSection(to: stack, provider: provider)
        }

        // 刷新间隔
        let intervalRow = NSStackView()
        intervalRow.orientation = .horizontal
        intervalRow.spacing = 8
        intervalRow.addArrangedSubview(NSTextField(labelWithString: "刷新间隔"))
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for (title, seconds) in [("60 秒", 60), ("2 分钟", 120), ("5 分钟", 300), ("15 分钟", 900)] {
            popup.addItem(withTitle: title)
            popup.lastItem?.tag = seconds
        }
        let current = UsageCenter.shared.config.refreshSeconds
        popup.selectItem(withTag: current)
        intervalPopup = popup
        intervalRow.addArrangedSubview(popup)
        stack.addArrangedSubview(intervalRow)

        // 状态栏样式
        let styleRow = NSStackView()
        styleRow.orientation = .horizontal
        styleRow.spacing = 8
        styleRow.addArrangedSubview(NSTextField(labelWithString: "状态栏显示"))
        let style = NSPopUpButton(frame: .zero, pullsDown: false)
        style.addItem(withTitle: "百分比（如 32%）")
        style.addItem(withTitle: "带来源前缀（GO 32%）")
        style.addItem(withTitle: "只看颜色圆点")
        switch UsageCenter.shared.config.statusStyle {
        case "go": style.selectItem(at: 1)
        case "dot": style.selectItem(at: 2)
        default: style.selectItem(at: 0)
        }
        stylePopup = style
        styleRow.addArrangedSubview(style)
        stack.addArrangedSubview(styleRow)

        // 调试用 mock
        let mock = NSButton(checkboxWithTitle: "使用示例数据（预览界面，不发网络请求）",
                            target: self, action: #selector(mockChanged))
        mock.state = UsageCenter.shared.config.mock ? .on : .off
        mockCheck = mock
        stack.addArrangedSubview(mock)

        let test = NSTextField(labelWithString: "")
        test.font = NSFont.systemFont(ofSize: 11)
        test.textColor = Theme.gray()
        test.maximumNumberOfLines = 4
        test.preferredMaxLayoutWidth = 440
        testLabel = test
        stack.addArrangedSubview(test)

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let save = NSButton(title: "保存并刷新", target: self, action: #selector(saveSettings))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        buttons.addArrangedSubview(save)
        let testButton = NSButton(title: "测试连接", target: self, action: #selector(testConnection))
        testButton.bezelStyle = .rounded
        buttons.addArrangedSubview(testButton)
        stack.addArrangedSubview(buttons)

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
        ])
        window.contentView = content
        settingsWindow = window
        resizeSettingsWindow()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 一个来源（provider）的设置块：标题 + 密钥来源下拉 + 三种来源各自的输入控件 + 状态行
    private func addProviderSection(to stack: NSStackView, provider: UsageProvider) {
        let center = UsageCenter.shared

        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 8
        let title = NSTextField(labelWithString: "\(provider.displayName)")
        title.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        header.addArrangedSubview(title)
        let caption = NSTextField(labelWithString: "密钥来源")
        caption.font = NSFont.systemFont(ofSize: 11)
        caption.textColor = Theme.gray()
        header.addArrangedSubview(caption)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["设置页填写", "系统钥匙串条目", "环境变量"])
        switch center.keySource(for: provider) {
        case .settings: popup.selectItem(at: 0)
        case .keychain: popup.selectItem(at: 1)
        case .env: popup.selectItem(at: 2)
        }
        popup.identifier = NSUserInterfaceItemIdentifier(provider.id)
        popup.target = self
        popup.action = #selector(keySourceChanged(_:))
        keySourcePopups[provider.id] = popup
        header.addArrangedSubview(popup)
        stack.addArrangedSubview(header)

        // 来源 1：设置页填写
        let field = NSSecureTextField()
        field.placeholderString = provider.credentialEnv
        field.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        field.widthAnchor.constraint(equalToConstant: 440).isActive = true
        keyFields[provider.id] = field
        stack.addArrangedSubview(field)

        // 来源 2：系统钥匙串已有条目（服务名 + 账户）
        let refRow = NSStackView()
        refRow.orientation = .horizontal
        refRow.spacing = 6
        let svcLabel = NSTextField(labelWithString: "服务名")
        svcLabel.font = NSFont.systemFont(ofSize: 11)
        svcLabel.textColor = Theme.gray()
        refRow.addArrangedSubview(svcLabel)
        let svc = NSTextField()
        svc.placeholderString = "钥匙串访问里显示的「名称」"
        svc.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        svc.widthAnchor.constraint(equalToConstant: 150).isActive = true
        svc.target = self
        svc.action = #selector(keychainRefEdited(_:))
        refRow.addArrangedSubview(svc)
        let accLabel = NSTextField(labelWithString: "账户")
        accLabel.font = NSFont.systemFont(ofSize: 11)
        accLabel.textColor = Theme.gray()
        refRow.addArrangedSubview(accLabel)
        let acc = NSTextField()
        acc.placeholderString = "钥匙串里的「账户」"
        acc.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        acc.widthAnchor.constraint(equalToConstant: 130).isActive = true
        acc.target = self
        acc.action = #selector(keychainRefEdited(_:))
        refRow.addArrangedSubview(acc)
        let ref = center.keychainRef(for: provider)
        svc.stringValue = ref.service
        acc.stringValue = ref.account
        keychainServiceFields[provider.id] = svc
        keychainAccountFields[provider.id] = acc
        keychainRows[provider.id] = refRow
        stack.addArrangedSubview(refRow)

        // 来源 3：环境变量
        let envLabel = NSTextField(labelWithString: "读取环境变量 \(provider.credentialEnv)（改完需重启应用）")
        envLabel.font = NSFont.systemFont(ofSize: 11)
        envLabel.textColor = Theme.gray()
        keyEnvLabels[provider.id] = envLabel
        stack.addArrangedSubview(envLabel)

        // 状态行
        let status = NSTextField(labelWithString: "")
        status.font = NSFont.systemFont(ofSize: 10.5)
        status.textColor = Theme.gray()
        status.maximumNumberOfLines = 2
        keyStatusLabels[provider.id] = status
        stack.addArrangedSubview(status)

        applyKeySourceVisibility(provider.id)
        refreshKeyStatus(provider)
    }

    private func currentSource(for id: String) -> KeySource {
        switch keySourcePopups[id]?.indexOfSelectedItem ?? 0 {
        case 1: return .keychain
        case 2: return .env
        default: return .settings
        }
    }

    private func applyKeySourceVisibility(_ id: String) {
        let source = currentSource(for: id)
        keyFields[id]?.isHidden = source != .settings
        keychainRows[id]?.isHidden = source != .keychain
        keyEnvLabels[id]?.isHidden = source != .env
    }

    @objc private func keySourceChanged(_ sender: NSPopUpButton) {
        guard let id = sender.identifier?.rawValue else { return }
        applyKeySourceVisibility(id)
        if let provider = allProviders.first(where: { $0.id == id }) {
            refreshKeyStatus(provider)
        }
        resizeSettingsWindow()
    }

    @objc private func keychainRefEdited(_ sender: NSTextField) {
        for provider in allProviders {
            if keychainServiceFields[provider.id] === sender || keychainAccountFields[provider.id] === sender {
                refreshKeyStatus(provider)
            }
        }
    }

    private func resizeSettingsWindow() {
        guard let window = settingsWindow, let stack = settingsStack, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let width = max(480, (stack.fittingSize.width + 36).rounded(.up))
        let height = (stack.fittingSize.height + 36).rounded(.up)
        window.setContentSize(NSSize(width: width, height: height))
    }

    @objc private func mockChanged() {
        UsageCenter.shared.config.mock = (mockCheck?.state == .on)
        UsageCenter.shared.config.save()
        UsageCenter.shared.refresh()
    }

    @objc private func saveSettings() {
        var config = UsageCenter.shared.config
        var savedAny = false
        for (id, field) in keyFields {
            let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            if Keychain.set(value, account: id) {
                field.stringValue = ""
                savedAny = true
                Log.write("已更新 \(id) 的密钥")
            } else {
                testLabel?.stringValue = "保存 \(id) 的密钥失败：钥匙串拒绝写入。"
            }
        }
        // 密钥来源与系统钥匙串条目
        for provider in allProviders {
            switch currentSource(for: provider.id) {
            case .keychain: config.keySources[provider.id] = "keychain"
            case .env: config.keySources[provider.id] = "env"
            case .settings: config.keySources[provider.id] = "settings"
            }
            let svc = keychainServiceFields[provider.id]?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let acc = keychainAccountFields[provider.id]?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !svc.isEmpty || !acc.isEmpty {
                config.keychainRefs[provider.id] = ["service": svc, "account": acc]
            } else {
                config.keychainRefs.removeValue(forKey: provider.id)
            }
        }
        // 刚填了 key 就是想看真实数据：自动退出示例模式，避免「保存了却还是假数据」
        if savedAny {
            config.mock = false
            mockCheck?.state = .off
        }
        if let popup = intervalPopup { config.refreshSeconds = popup.selectedTag() }
        switch stylePopup?.indexOfSelectedItem ?? 0 {
        case 1: config.statusStyle = "go"
        case 2: config.statusStyle = "dot"
        default: config.statusStyle = "worst"
        }
        config.mock = (mockCheck?.state == .on)

        // 先让新来源生效，再按「能否解析到凭据」决定启用哪些来源
        UsageCenter.shared.config = config
        var enabled: [String] = []
        if UsageCenter.shared.hasCredential(for: OpenCodeGoProvider()) { enabled.append("opencode-go") }
        if UsageCenter.shared.hasCredential(for: DeepSeekProvider()) { enabled.append("deepseek") }
        config.enabledProviders = enabled
        config.save()
        UsageCenter.shared.config = config
        UsageCenter.shared.refresh()
        for provider in allProviders { refreshKeyStatus(provider) }
        testLabel?.stringValue = config.mock
            ? "已保存。⚠️ 示例模式仍开着：取消勾选才会显示真实数据。"
            : "已保存，正在刷新真实数据…"
    }

    /// 状态行：按当前选择的来源显示 已就绪 / 未就绪
    private func refreshKeyStatus(_ provider: UsageProvider) {
        let source = keySourcePopups[provider.id].map { popup -> KeySource in
            switch popup.indexOfSelectedItem {
            case 1: return .keychain
            case 2: return .env
            default: return .settings
            }
        } ?? UsageCenter.shared.keySource(for: provider)
        let label = keyStatusLabels[provider.id]
        let field = keyFields[provider.id]

        switch source {
        case .settings:
            let saved = Keychain.get(provider.id) != nil
            field?.placeholderString = saved
                ? "已保存（留空则不改动；直接输入可替换）" : provider.credentialEnv
            label?.stringValue = saved ? "✓ 已保存到系统钥匙串" : "尚未保存"
            label?.textColor = saved ? .systemGreen : .secondaryLabelColor
        case .keychain:
            let svc = (keychainServiceFields[provider.id]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let acc = (keychainAccountFields[provider.id]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if svc.isEmpty || acc.isEmpty {
                label?.stringValue = "填写系统钥匙串里的「服务名（名称）」和「账户」"
                label?.textColor = .secondaryLabelColor
            } else if Keychain.get(service: svc, account: acc) != nil {
                label?.stringValue = "✓ 已从系统钥匙串读到条目"
                label?.textColor = .systemGreen
            } else {
                label?.stringValue = "✗ 系统钥匙串里没找到「\(svc) / \(acc)」"
                label?.textColor = .systemOrange
            }
        case .env:
            let name = provider.credentialEnv
            let value = name.isEmpty ? "" : (ProcessInfo.processInfo.environment[name] ?? "")
            label?.stringValue = value.isEmpty ? "未设置环境变量 \(name)" : "✓ 已检测到环境变量 \(name)"
            label?.textColor = value.isEmpty ? .systemOrange : .systemGreen
        }
    }

    @objc private func testConnection() {
        testLabel?.stringValue = "测试中…"
        var lines: [String] = []
        let group = DispatchGroup()
        let lock = NSLock()

        for provider in allProviders {
            let source = currentSource(for: provider.id)
            let key: String
            switch source {
            case .settings:
                var value = keyFields[provider.id]?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if value.isEmpty { value = Keychain.get(provider.id) ?? "" }
                if value.isEmpty, !provider.credentialEnv.isEmpty {
                    value = ProcessInfo.processInfo.environment[provider.credentialEnv] ?? ""
                }
                key = value
            case .keychain:
                let svc = keychainServiceFields[provider.id]?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let acc = keychainAccountFields[provider.id]?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                key = Keychain.get(service: svc, account: acc) ?? ""
            case .env:
                key = provider.credentialEnv.isEmpty ? "" : (ProcessInfo.processInfo.environment[provider.credentialEnv] ?? "")
            }

            if key.isEmpty {
                let msg: String
                switch source {
                case .keychain: msg = "系统钥匙串里没找到该条目，或未填服务名/账户"
                case .env: msg = "环境变量 \(provider.credentialEnv) 未设置"
                case .settings: msg = "未填密钥"
                }
                lines.append("\(provider.shortName)：跳过（\(msg)）")
                continue
            }

            group.enter()
            provider.fetch(credential: key) { result in
                lock.lock()
                switch result {
                case .success(let snapshot):
                    let parts = snapshot.meters.map { meter in
                        meter.style == .value ? "\(meter.label) \(meter.detail ?? "")"
                                              : "\(meter.label) \(Format.percent(meter.percent))"
                    }
                    lines.append("\(provider.shortName)：✅ " + parts.joined(separator: "，"))
                case .failure(let error):
                    lines.append("\(provider.shortName)：❌ \(error.localizedDescription)")
                }
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: .main) {
            self.testLabel?.stringValue = lines.sorted().joined(separator: "\n")
        }
    }

    // MARK: 诊断窗口

    @objc private func openDiagnostics() {
        if diagnosticsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                                  styleMask: [.titled, .closable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "用量条诊断"
            window.isReleasedWhenClosed = false
            window.center()
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.translatesAutoresizingMaskIntoConstraints = false
            let textView = NSTextView()
            textView.isEditable = false
            textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            textView.autoresizingMask = [.width]
            textView.isVerticallyResizable = true
            textView.textContainer?.widthTracksTextView = true
            scroll.documentView = textView
            window.contentView = scroll
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
            ])
            diagnosticsWindow = window
            diagnosticsTextView = textView
        }
        diagnosticsTextView?.string = diagnosticsText()
        diagnosticsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func diagnosticsText() -> String {
        let center = UsageCenter.shared
        var out: [String] = []
        out.append("UsageBar 诊断")
        out.append("版本: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "dev")")
        out.append("状态文件: \(AppPaths.cache.path)")
        out.append("配置文件: \(AppPaths.config.path)")
        out.append("日志: \(AppPaths.log.path)")
        out.append("刷新: 每 \(center.config.refreshSeconds) 秒，当前\(center.isRefreshing ? "刷新中" : "空闲")")
        out.append("")
        if let provider = center.providers().first(where: { $0.id == "opencode-go" }) as? OpenCodeGoProvider {
            out.append("OpenCode Go 端点: \(provider.endpoint.absoluteString)")
        }
        out.append("")
        for provider in center.providers() {
            out.append("===== \(provider.displayName) (\(provider.id)) =====")
            out.append("密钥: \(center.hasCredential(for: provider) ? "已配置" : "未配置")")
            if let snapshot = center.snapshots[provider.id] {
                out.append("抓取时间: \(snapshot.fetchedAt)")
                if let error = snapshot.error { out.append("错误: \(error)") }
                out.append("原始响应:")
                out.append(snapshot.raw ?? "(空)")
            } else {
                out.append("尚无数据")
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }
}
