# 原生遥控界面、权限引导与本地化

Status: implemented, device QA in progress

## Goal

从 iPhone 的设置式首页控制 Mac，并在 Mac 端了解、申请和复查权限。

## Design inputs

用户提供的 macOS 系统音量条与 iPhone 设置截图。保留原遥控手势、键盘和 Spotlight。

## Decisions

- 使用系统导航、搜索与分组列表。设备、状态和控制分开呈现。
- 通过系统音量键请求原生 HUD。百分比动作按实际值回读。
- 共用中英文资源，保留协议字段及用户输入原文。权限由用户通过系统界面授予。
- 首页直达工具关闭时回首页，触控板内调用的工具关闭时回触控板。锁屏确认跟随触发行。
- 已知网络只显示附近匹配 macOS 配置的网络。无扫描数据时不猜测信号、热点或加密类型。
- 首页直接显示音量条，快捷指令动作本身提供说明。Mac 菜单栏提供设置与授权入口，再次打开运行中的应用可调出设置。
- 短暂离开时暂停输入，已认证连接可继续接收状态。后台操作使用独立的自动化身份。
- 音量随拖动发送，等待回执时仅合并未发送的目标。Mac 权限说明仅在 Mac 展示。

## Scope

Mac 权限、音量反馈、iPhone 导航、中英文和扩展方式。沿用已有 BLE、配对和快捷指令。

## Constraints

沿用签名身份和加密协议。已知网络查询由独立能力标记协商，旧版扫描响应不变。Swift 6，工程由 XcodeGen 生成。

## Steps

- [x] [逐页复查 iPhone 交互与布局](ios-review.md)，改进聚焦搜索、加入网络、网络详情、快捷指令网格及小组件。
- [ ] 实测切换已知网络、错误密码重试、连接期间改选及系统键盘展开后的布局。

- [x] 权限引导和状态复查
- [x] 音量反馈和边界测试
- [x] 原生设置主页、搜索和全部输入入口
- [x] 本地化资源及完整性检查
- [x] 构建及真机部署
- [x] 实时音量、独立工具返回、锁屏确认位置和设备页精简
- [x] 无线局域网自动扫描、网络详情、按需输入密码和列表去重
- [x] iPhone 13 mini 真机核对锁屏气泡锚点、无线局域网分组（示例网络）和音量页布局
- [x] 覆盖安装最终开发版，确认原配对自动重连、网络名称与音量同步
- [x] 核对首页音量条、遥控器和无线局域网的真机布局，验证 macOS 已知网络标记及切换前后台时保留会话
- [x] 验证菜单栏设置、旧版授权表单及重新打开应用的入口
- [x] 移除自建预设、开放网络选择和快捷指令白名单。保留脚本授权。
- [x] 首页与触控板共用系统导航栈。触控板移除连接菜单，页面边缘保留系统返回，内部手势控制 Mac。
- [x] 移除“其他网络”刷新按钮，在无线局域网页面可见且空闲时自动扫描。
- [x] iPhone 13 mini 上通过临时调试代码核对 10 次导航切换、页面标题、导航深度及系统边缘手势启用状态。调试代码已移除。
- [x] 使用自适应键盘输入区和方向键，遥控器分为方向区、两侧调节键与媒体控制区。已核对 13 mini 竖屏应用布局。
- [x] iPhone 小、中组件移除时间，区分连接状态，核对浅色与深色样例。应用组快照与在线有效期在 13 mini 上验证。
- [x] iPhone 首页与详情标题统一为“快捷指令”。移除方向键三角形高亮，按键抬手触发，滑动取消，长按持续发送并在结束时释放。
- [x] 13 mini 核对 12 个按键中心命中、向下键按压预览、边缘与全屏返回手势启用状态。4 项输入测试覆盖轻点、折返、快速滑动、取消和长按。
- [ ] 在主屏幕核对 WidgetKit 实际刷新时间，并手动检查横屏键盘、连续按键和中文组合输入。
- [ ] 手动复核实际右滑和中途取消时的触控板、键盘焦点与返回路径，以及连续拖动音量的听感。

## Acceptance criteria

能区分已授权、未授权、系统限制和按需请求。原有控制可从首页进入。
中英文均能阅读状态、指引、错误和动作。在可调设备上核对音量条和最终值。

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
