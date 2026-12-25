# 设计说明

## 一、目标

在 macOS 状态栏一眼看到各订阅 / 账号的额度：**先做 OpenCode Go**（5 小时 / 本周 / 本月），
后续接 DeepSeek 余额与当天用量、Codex 账号额度。

## 二、形态：独立状态栏小应用

- 只读、无副作用：只拉取用量接口并显示，不修改任何服务或文件。
- 单进程，可单独重启 / 自启 / 分发。
- 纯 Swift + AppKit，`swiftc` 直接编译，**无 Xcode 工程、无第三方依赖**。
- 约定：`./build.sh` → `~/Applications/UsageBar.app`；状态文件 `~/Library/Application Support/UsageBar/`；
  日志 `~/Library/Logs/UsageBar.log`；开机自启用 LaunchAgent（菜单里勾选才创建）。

## 三、架构

```
Providers（数据源） → UsageCenter（并发拉取 / 缓存 / 失败降级） → ProviderPanelView（每主题一块面板） → NSStatusItem + NSMenu
```

- **数据源协议** `UsageProvider`：`id` / `displayName` / `shortName` / `credentialEnv` / `fetch(credential:) -> Snapshot`。
  `Snapshot` 里是 `[Meter]`，`Meter` 统一表达两种形态：百分比窗口（5 小时 / 周 / 月）与绝对值（余额）。
  → 加一个数据源只需实现协议 + 注册，界面零改动。
- **并发与降级**：所有来源并发抓取；某个失败时**保留上一次成功数据**并把错误显示在该主题面板底部，
  不会"一坏全空"。
- **刷新策略**：默认 120 秒（设置里可改 60 秒–15 分钟）；系统唤醒后立即刷新；
  打开菜单时若数据超过 30 秒自动刷新一次；手动 ⌘R；刷新卡住超过 45 秒允许强制重启。
- **面板渲染**：`ProviderPanelView` 用真实绘制的圆角进度条（非字符 █░），
  每条形如「每日 / 5 小时 / 本周 / 本月」+ 进度条 + 百分比 + 倒计时 + 重置时刻；
  按 `status` 上色（绿 <70%、橙 70–90%、红 ≥90%、`rate-limited` 显示"已用尽"）。
- **状态栏**：仪表图标 + 最告急来源的百分比；示例模式下加「示例」前缀。
- **错误语义**：401 → "密钥无效"；403 → 直接透出接口给的授权原因；网络错误 → 网络提示。
- **密钥来源**（设置页每个来源可选）：设置页填写（本应用钥匙串条目，service `com.chenluzhong.usagebar`）/
  系统钥匙串已有条目（自填服务名 + 账户）/ 环境变量（`OPENCODE_API_KEY`、`DEEPSEEK_API_KEY`）。
  配置文件只记来源与钥匙串条目名，**不存密钥**；应用只读、无遥测。
- **配置兼容**：`Config` 手写 `decodeIfPresent`，新增字段不影响旧配置。
- **可诊断**：菜单「诊断…」直接显示端点、状态文件路径、上次原始 JSON 与错误；
  `--dump` 在终端打印一次抓取结果；`--render-preview` 离线渲染面板（不依赖屏幕录制权限）。

## 四、数据源接入计划

| 数据源 | 接口 | 状态 | 说明 |
|---|---|---|---|
| OpenCode Go | `GET https://opencode.ai/inference/go/v1/usage` | ✅ 已接 | 官方文档给出了完整响应结构：`usage.rolling/weekly/monthly = {status, percent, resetsAt}`；401 无效 Key，403 无订阅权限 |
| DeepSeek 余额 | `GET https://api.deepseek.com/user/balance` | ✅ 已接 | `balance_infos[].total_balance / granted_balance` |
| DeepSeek 当天用量 | 无公开接口 | ⏳ 规划 | 可选：从本地客户端日志聚合（只能算请求/token，不是官方口径），或人工录入 |
| Codex 账号额度 | ChatGPT 后端（跟随 CLI 版本） | ⏳ 规划 | 需要先确认当前 CLI 版本的用量接口与认证方式（`~/.codex/auth.json`） |
| OpenCode Console 导出 | `GET https://opencode.ai/console/api/v2/usage/export?range=7d` | ⏳ 规划 | CSV 按天/成员/模型；需要 `oc_sk_` 控制台 Key（`Usage: Read`），可补"每日"维度 |

### 关于「每日用量」

Go 的额度体系只有三层：5 小时（月度额度的 20%）、周（50%）、月（100%），官方接口不返回"每日"。
所以：

- 面板**已支持**「每日」行 —— 接口哪天返回 `daily`/`day`/`today` 字段就会自动出现（容错解析已写好）；
- 示例数据里的「每日」是在演示这个位置；
- 真要"今日用量"，走 Console usage 导出（按 UTC 天聚合）最靠谱。

## 五、里程碑

- **v0.1**：状态栏百分比 + 分组下拉面板 + Go 三层额度 + DeepSeek 余额 + Keychain + 设置 / 诊断 / 开机自启 + 离线预览与 `--dump`。
- **v0.1.1 / v0.1.2**：设置页状态行、保存 key 自动关闭示例模式、刷新反馈与卡死保护；密钥来源三选一（设置页 / 系统钥匙串条目 / 环境变量）。
- **v0.2**：应用图标；阈值通知（如周额度 80% 提醒）；登录项改用 SMAppService；多账号。
- **v0.3**：Codex 额度；DeepSeek 当天用量；Console usage 导出补「每日」；菜单项直达控制台页面。

## 六、风险与待定

1. **Go 接口字段可能调整** —— 已做容错解析 + 原始 JSON 诊断视图；真变了改一处 `OpenCodeGoProvider.parse`。
2. **Key 权限差异**：个人 Key / 服务账号 Key / 控制台 `oc_sk_` Key 是三套，403 时要把接口原话显示出来，避免"莫名其妙没数据"。
3. **倒计时的时区**：接口给的是 UTC 时刻，界面按本机时区渲染（周窗口显示"周一 08:00"即 UTC 00:00）。
4. **多来源时的状态栏标题**：目前显示"最告急"的那一个百分比；来源多了可能需要改成轮播或图标分格 —— 等接了 Codex 再定。
