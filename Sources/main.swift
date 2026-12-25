import Cocoa

// MARK: - 命令行模式：UsageBar --dump [--mock]
// 不开界面，只抓一次数据打印到终端，方便验证 API Key 与接口。

func runDump() -> Int32 {
    let center = UsageCenter.shared
    if CommandLine.arguments.contains("--mock") {
        center.config.mock = true
    }

    let providers = center.providers()
    guard !providers.isEmpty else {
        FileHandle.standardError.write(Data("没有启用的用量来源，请先运行 UsageBar 在「设置…」里启用。\n".utf8))
        return 2
    }

    var failed = false
    for provider in providers {
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: Result<Snapshot, Error>?
        provider.fetch(credential: center.credential(for: provider)) { result in
            outcome = result
            semaphore.signal()
        }
        semaphore.wait()

        switch outcome {
        case .success(let snapshot):
            print("\(snapshot.providerName)\(snapshot.plan.map { "（\($0)）" } ?? "")")
            for meter in snapshot.meters {
                if meter.style == .value {
                    print("  \(meter.label)  \(meter.detail ?? "-")")
                } else {
                    var line = "  \(meter.label)  \(Format.percent(meter.percent))  \(Format.bar(meter.percent, cells: 10))"
                    if let reset = meter.resetsAt {
                        line += "  \(Format.countdown(to: reset))（\(Format.resetClock(reset))）"
                    }
                    print(line)
                }
            }
        case .failure(let error):
            failed = true
            FileHandle.standardError.write(Data("\(provider.displayName): \(error.localizedDescription)\n".utf8))
        case nil:
            failed = true
            FileHandle.standardError.write(Data("\(provider.displayName): 无响应\n".utf8))
        }
    }
    return failed ? 1 : 0
}

if let index = CommandLine.arguments.firstIndex(of: "--render-preview") {
    let path = CommandLine.arguments.count > index + 1 ? CommandLine.arguments[index + 1] : "/tmp/usagebar-preview.png"
    exit(renderPreview(to: path))
}

if CommandLine.arguments.contains("--dump") {
    exit(runDump())
}

// MARK: - 菜单栏应用

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
