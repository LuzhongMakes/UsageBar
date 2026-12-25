# 用量条 UsageBar

[![Build](https://github.com/LuzhongMakes/UsageBar/actions/workflows/build.yml/badge.svg)](https://github.com/LuzhongMakes/UsageBar/actions/workflows/build.yml)

macOS 状态栏小工具：点一下，直接看到 **OpenCode Go 的 5 小时 / 本周 / 本月额度用了多少、什么时候重置**。
以后要加 DeepSeek 余额、Codex 额度，只是新增一个数据源，界面不用改。

<img src="https://cdn.jsdelivr.net/gh/LuzhongMakes/UsageBar@main/docs/preview-dark.png" alt="菜单面板" width="380">

> 图片加载不出来？[点此直接打开原图](https://cdn.jsdelivr.net/gh/LuzhongMakes/UsageBar@main/docs/preview-dark.png)（部分网络访问 `raw.githubusercontent.com` 不稳定，所以 README 走了 CDN）。

## 安装位置

| 项 | 路径 |
|---|---|
| 应用 | `~/Applications/UsageBar.app` |
| 配置 | `~/Library/Application Support/UsageBar/config.json` |
| 缓存（上次抓到的数据） | `~/Library/Application Support/UsageBar/state.json` |
| 日志 | `~/Library/Logs/UsageBar.log` |
| 密钥 | 系统钥匙串，service `com.chenluzhong.usagebar` |
| 开机自启 | LaunchAgent `com.chenluzhong.usagebar`（菜单里勾选才创建） |

## 下载（免编译）

到 [Releases](https://github.com/LuzhongMakes/UsageBar/releases) 按电脑芯片下载对应安装包：

- Apple Silicon（M 系列）：`UsageBar-<版本>-macos-arm64.zip`
- Intel：`UsageBar-<版本>-macos-x86_64.zip`

解压后把 `UsageBar.app` 放进 `~/Applications/`（或 `/Applications/`）。

> 应用是 ad-hoc 签名（未公证），首次打开若被 Gatekeeper 拦截：右键 → 打开；
> 或执行 `xattr -dr com.apple.quarantine ~/Applications/UsageBar.app`。支持 Intel 与 Apple Silicon，要求 macOS 13+。

## 用起来

```bash
git clone https://github.com/LuzhongMakes/UsageBar.git usagebar && cd usagebar
./build.sh run          # 编译 + 装到 ~/Applications + 启动（可用 APP_DEST=... 改安装位置）
ARCH=x86_64 ./build.sh  # 编译 Intel 版本
ARCH=arm64 ./build.sh   # 编译 Apple Silicon 版本
ARCH=universal ./build.sh  # 编译同时支持 Intel 与 Apple Silicon 的通用版本
```

要求：macOS 13+、Xcode Command Line Tools（提供 `swiftc`）。
默认按当前机器架构构建；Push 到 `main` / PR 会由 GitHub Actions 交叉验证 `arm64` 与 `x86_64`，
推送 `v*` 标签时会自动发布两个架构的 zip。

1. 状态栏出现仪表图标 + 百分比（颜色随用量变化：<70% 绿、70–90% 橙、>90% 红）。
2. 点图标 → 下拉面板，按来源分组：
   - **OpenCode Go**：5 小时 / 本周 / 本月，每条都有进度条、百分比、还有多久重置、重置的具体时间。
   - **DeepSeek 余额**：余额与赠送金额（填了 key 才显示）。
3. 菜单底部：立即刷新（⌘R）、复制当前状态、设置（⌘,）、诊断（⌘d）、开机自启、退出。

首次使用：菜单 → **设置…** → 填 `OpenCode Go API Key` → 保存并刷新。
**填了 key 并保存后，示例模式会自动关闭**（不用再手动取消勾选）。

设置页里 key 输入框在保存后是**故意清空**的：key 存进钥匙串后不再回显，框下方会显示
「✓ 已保存到系统钥匙串」，占位文字变成「已保存（留空则不改动；直接输入可替换）」。留空保存不会删除已存的 key。
Key 在 [OpenCode Console](https://opencode.ai/console) 里生成（Go / Go Plus 用订阅者本人的 personal API key）。

## 密钥来源（设置页可切换，每个来源单独选）

设置 → 每个 API Key 上方有「密钥来源」下拉，三选一：

| 来源 | 行为 |
|---|---|
| **设置页填写**（默认） | 输入框里的 Key 存进本应用自己的钥匙串条目（service `com.chenluzhong.usagebar`，account = 来源 id）；没填且钥匙串里没有时回落环境变量 |
| **系统钥匙串条目** | 从系统钥匙串里**已有**的通用密码条目读取，填「服务名」+「账户」两项（对应「钥匙串访问」里的名称 / 账户；也等于 `security add-generic-password -s <服务名> -a <账户>`） |
| **环境变量** | 只读 `OPENCODE_API_KEY` / `DEEPSEEK_API_KEY`（修改后需重启应用） |

- 界面会按来源在下面显示状态行：`✓ 已保存到系统钥匙串`、`✓ 已从系统钥匙串读到条目` / `✗ 没找到「服务名 / 账户」`、`✓ 已检测到环境变量`。
- 「测试连接」同样按当前选择的来源解析凭据。
- 配置写在 `~/Library/Application Support/UsageBar/config.json`：`keySources: { "<provider>": "settings" | "keychain" | "env" }`、`keychainRefs: { "<provider>": { "service": "...", "account": "..." } }`。
- 配置格式向后兼容：老配置缺这两个字段时按默认值（settings）处理，不会丢已保存的设置。

## 数据源

| 来源 | 接口 | 状态 |
|---|---|---|
| OpenCode Go | `GET https://opencode.ai/inference/go/v1/usage`，`Authorization: Bearer <key>` | ✅ 已接（官方文档 [Usage](https://opencode.ai/docs/go/#usage)） |
| DeepSeek 余额 | `GET https://api.deepseek.com/user/balance` | ✅ 已接 |
| Codex 额度 | 待定（ChatGPT 后端接口，需逆向/跟随 CLI 版本） | ⏳ 规划中 |
| DeepSeek 当天用量 | 无公开接口 | ⏳ 规划中 |

Go 接口只返回三个窗口：`rolling`（5 小时，起始于首次使用，长度为 5 小时）、`weekly`（每周一 00:00 UTC 重置）、
`monthly`（按账单周期重置），字段为 `{status, percent, resetsAt}`。**没有"每日"窗口** —— 面板里的「每日」
一行只有在接口返回了 `daily` 字段时才会出现（现在是示例数据在演示这个位置）。

## 版本

- 0.1.2：API Key 支持三种来源并可在设置页切换（设置页填写 / 系统钥匙串已有条目 / 环境变量），状态行与「测试连接」按来源生效；配置新增 `keySources`、`keychainRefs`。
- 0.1.1：修复「保存后 key 框清空令人误解」——新增钥匙串保存状态行；填 key 保存时自动关闭示例模式；
  菜单显示上次刷新时间；打开菜单自动刷新过期数据；刷新卡死 45 秒后允许强制重启；状态栏示例模式加「示例」前缀。
- 0.1.0：首版。

## 开发

```bash
./build.sh                       # 只编译打包
./build.sh dump                  # 编译后跑一次 --dump（示例数据，终端看结果）
./build/UsageBar --dump                # 用真实 key 抓一次，打印到终端（最快的排错方式）
./build/UsageBar --dump --mock         # 不联网，看渲染格式
./build/UsageBar --render-preview /tmp/p.png   # 把下拉面板渲染成 PNG（深/浅色各一张），无需屏幕录制权限
```

- 纯 Swift / AppKit，`swiftc` 直接编译，**无 Xcode 工程、无第三方依赖**，产物约 430 KB。
- 结构：`Sources/Models.swift`（数据模型 + 格式化）、`Providers.swift`（各数据源）、`Store.swift`（Keychain / 配置 / 缓存 / 抓取中心）、`MenuPanel.swift`（下拉面板绘制）、`Menu.swift`（状态栏 + 菜单 + 设置 + 诊断）、`Preview.swift`（离线渲染）、`main.swift`。
- 编译产物在 `build/`（已 gitignore）；架构、数据源计划与里程碑见 [docs/DESIGN.md](docs/DESIGN.md)。
- 加一个数据源：实现 `UsageProvider`（`id` / `displayName` / `fetch`），在 `UsageCenter.providers()` 里注册，返回 `Snapshot(meters: [Meter])` 即可，界面会自动按主题分组。

## 常见问题

| 现象 | 原因 / 处理 |
|---|---|
| 设置页保存后两个 key 框变空 | 正常：key 已进钥匙串、不再回显；看框下方的「✓ 已保存到系统钥匙串」 |
| 填了 key 但状态栏还是示例数字 | 旧版需要手动取消勾选示例模式；0.1.1 起保存 key 会自动关闭 |
| 点了刷新像没反应 | 菜单底部有「上次刷新 HH:mm:ss」；打开菜单时若数据超过 30 秒会自动刷新一次。还不行就看菜单「诊断…」里的错误，或跑 `./UsageBar --dump` 看终端报错 |
| 重装应用后第一次读 key 弹钥匙串授权 | ad-hoc 签名换了，点「始终允许」即可 |

## 已知限制

- Go 的「每日」窗口官方接口不提供；若要"今日用量"，可走 Console 的 usage 导出接口（需要 `oc_sk_` 控制台 Key + `Usage: Read` 权限），属于 v0.3。
- DeepSeek 只公开余额接口，没有当日消费接口。
- Key 以明文存进系统钥匙串（这是 macOS 标准做法）；应用不做任何上传、不含遥测。
- 仓库不含任何真实 API Key、配置或用量数据；`build/`、状态文件、日志都不入库（见 `.gitignore`）。

## 许可

[MIT](LICENSE) © 2026 chenluzhong
