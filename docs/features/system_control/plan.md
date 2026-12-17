# Mac 系统控制与快捷指令

Status: in progress

## Goal

让 iPhone 和 Apple Watch 独立通过加密 BLE 控制附近的 Mac。手表无需 iPhone 代发。

## Design inputs

沿用现有遥控器布局。没有新增的设计稿。

## Decisions

- Mac 管理系统动作与脚本授权。iPhone 锁屏沿用已授权操作。手表单独配对。
- 由 macOS 管理已知网络。已配对设备可运行 Mac 上全部快捷指令，本地脚本按设备授权。
- 全量扫描和连接新网络只对手机开放，手表仅可查看和连接附近的已知网络。选网和失败处理交给快捷指令。发送后无法确认时不重放。

## Scope

包括 Wi-Fi、音量、锁屏、状态同步、小组件、快捷指令、Mac 自定义动作和独立手表客户端。
不增加网络传输、远程任意命令执行或 App 内网络排序。

## Constraints

[安全协议](../../secure-protocol.md)。保留旧标签和限制，拒绝错误的签名、权限、阶段和通道。
Swift 6，CoreBluetooth 在串行队列工作。工程源为 project.yml。

## Steps

- [x] 手机按需查询 Mac 当前网络详情，验证只读能力协商、作用域和同一网卡地址匹配。

- [x] 记录原版基线：Xcode 27.3，Swift 6.4.4，127 项测试通过，Mac 和 iOS 模拟器目标无签名构建通过。
- [ ] 真机可行性验证：后台冷启动、锁屏、个人热点、双端并发。
- [x] 加密系统控制消息、权限与回执。协议说明和自动化密钥隔离测试已补充。
- [x] iPhone App Intents、音量与锁屏。产物内有 7 个动作。
- [x] 状态订阅与 WidgetKit。Mac 在连接期间采样，按变化推送。手机和手表独立缓存。
- [x] Wi-Fi 由系统判断安全类型、尝试使用已存凭据，停用旧版预设接口。
- [x] Mac 快捷指令分页与本地脚本授权。本机临时脚本已测试，Mac 快捷指令仍需实测。
- [x] 手表直连与常用操作。产物内有 5 个动作和矩形表盘组件。
- [x] [审查快捷指令](shortcuts-review.md)，将双语说明改为动作效果，增加参数摘要、名称搜索、分类和 Siri 反馈。核对 iPhone 与手表产物中的动作元数据。
- [x] 7 个 iPhone 动作和 5 个手表动作改为原生返回值，真机自检核对音量、电量、网络名称、扫描列表和错误后继续。
- [x] iPhone 小组件改为双环显示，不显示时间。绿点由连接状态和快照有效期共同决定。
- [ ] 端到端回归及独立安全审查。

## Acceptance criteria

- 锁屏手机从未连接状态触发调音量到 30%，按实际回读分支。失败返回错误，继续工作流。
- 关 Mac Wi-Fi 后仍能重开，扫描、连接、热点、临时密码和已知网络分别验证。不泄露密码。
- 手机关机时手表可独立连接已知网络。撤销手表不影响手机。
- 脚本和快捷指令支持文本和 JSON。无权限、未知目标和重复请求不得执行。
- App 自动同步，iPhone 小组件连接时显示绿点，手表保留状态时间，保留原有输入和 Spotlight 功能。

## Verification

最新开发自检。150 项 Swift 测试通过，Mac、iPhone、手表及组件签名构建通过。
新版已部署到 Mac 和 iPhone 13 mini。后台冷启动自检读取了 67 条操作，与 Mac 快捷指令总数相符。
附近网络扫描成功，无效操作 ID 返回结构化错误后仍可读取状态，恢复前台时自动建立已授权连接。
本轮未切换实际网络、运行个人快捷指令或在手表上实测。

### 早期版本记录

2026-12-17 开发自检。以上勾选表示代码已落地。140 项 Swift 包测试全部通过。
Mac、iOS 模拟器和通用设备 Debug 无签名构建通过。全新模拟器构建和设备产物都已核对嵌入手表 App、两个组件、App Group 与隐私清单。
Mac 开发版已使用本机 Apple Development 证书签名。签名完整性、Hardened Runtime 和独立标识检查通过。
与已安装的旧版分别使用不同的 BLE 服务与钥匙串命名空间。启动日志已确认开发版开始广播。
手机、手表和两个组件均已完成开发签名。四份描述文件与签名中均已核对对应 App ID 和同一 App Group。
iPhone 13 mini 已通过无线 Xcode 安装并启动开发版。Mac 日志确认 BLE 订阅、加密握手、首次授权和后续自动重连。
独立 Debug 版增加首次配对窗口，Mac Release 构建已确认没有包含该窗口。
两次无线 XCTest 会话在测试进程启动时断开。改用 Xcode 在真机后台冷启动开发版，直接调用 App Intent 处理函数。
已确认开始和结束时均在后台，状态和预设查询成功，无效预设返回结构化失败，后续状态查询成功。切回前台约 1.6 秒后自动恢复已授权会话。
从手机 App Group 读到新鲜快照，包含电量、供电、音量及 Wi-Fi 开关，音量与 Mac 读数一致。该次未返回 SSID。
仍需单独验证快捷指令 App 触发、锁屏状态、实际控制动作、小组件展示和手表运行。后台自检未修改 Mac 网络、音量或锁屏状态。
配置入口和动作名称见 [README](../../guide.md#mac-controls-and-shortcuts-development-builds)。

| 阶段 | 尚待完成的验收 | 通过标准 |
| --- | --- | --- |
| 0 配对与后台 | 分别签名、安装，核对两端校验码。首次解锁后让手机锁屏并断开 BLE，再从自动化调音量 | 无需打开 App，收到实际音量。分别记录后台、冷启动和系统拒绝运行的结果 |
| 1 权限与回执 | 在发送前关闭蓝牙，发送后断开，排队中撤销授权，伪造旧请求 | 前者失败，丢失回执时状态未知，撤销后新动作与重复请求均不执行。后续快捷指令仍可运行 |
| 2 系统动作 | 可调和固定输出设备分别调音量。授予和拒绝辅助功能时锁屏 | 回读值与系统一致或报告不支持。锁屏只返回发送状态，在 Mac 端确认效果 |
| 3 状态 | 修改音量、供电和 Wi-Fi，切换前后台、睡眠和离线，观察两个组件 | 前台随变化更新，记录后台延迟。离线保留时间，收到撤销通知后清除缓存 |
| 4 网络 | Wi-Fi 开关、已存凭据、临时密码、开放网络、同名不同安全类型、个人热点、旧预设请求 | BLE 仍可用。只连接指定 SSID 与安全类型，已知网络失败时可输入密码。旧预设 ID 不执行，日志和列表不含密码 |
| 5 自定义操作 | Mac 快捷指令及三类脚本，文本和 JSON 回传，文件修改、超长输入输出、超时及撤权 | 参数作为数据传递，错误可分支。仅授权设备可执行，未确认的动作不自动重试 |
| 6 手表 | iPhone 关机时用手表调音量、锁屏、加入已知网络和执行无参数快捷指令。再让两端同时连接 | 手表可独立工作，拒绝动态输入、全量扫描和加入新网络。撤销手表不影响手机 |
| 7 发布 | 回归键盘、指针和 Spotlight，实机检查分片、重放和明文泄露，完成独立安全审查 | 逐项满足安全协议发布条件，保留测试记录 |

## Done when

- [ ] Acceptance criteria verified by tests
- [x] `swift test` passes
- [x] Both app targets build
- [ ] Tester findings resolved with the developer
- [ ] Last QA round: every acceptance criterion passes on device, no open issues
- [ ] Marketer has reviewed the promo GIFs for this feature (after QA passes)

## QA log

Only the user and the tester agent may add or change rows here. One row per
issue found in manual QA. Minor bug (code wrong, plan right) goes to the developer, then the tester, then a redeploy. Design or behavior problem
(plan wrong) goes back to the architect and gets a new row in Decisions.

| Round | Build | Issue | Severity | Routed to | Status |
|-------|-------|-------|----------|-----------|--------|

## Open questions
