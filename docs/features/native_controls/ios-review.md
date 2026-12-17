# iPhone 界面复查

本轮复查覆盖 iOS 应用的 SwiftUI 页面、输入组件及 iPhone 小组件。检查项包括操作反馈、导航、字号、颜色、触控范围和断线状态。下表区分代码检查和真机验证。

| 页面 | 发现与处理 | 验证范围 |
| --- | --- | --- |
| 首页、音量与锁屏 | 后台读取会连带禁用无关操作。音量和锁屏改为独立反馈，左侧音量按钮扩大到 44 点。锁屏仍需确认，最多等候 2 秒再发送。 | 代码复查，未锁定 Mac |
| 配对、设备、语言 | 配对码只在等待批准时出现，忽略设备保留确认。语言引导仍由 iOS 设置完成。 | 代码复查 |
| 电池 | 移除共享操作提示，页面只显示与本次状态读取有关的错误。 | 代码复查 |
| 无线局域网 | 仅正在加入的行显示进度。其他行可浏览和改选。改选替换未发出的连接请求，已经交给 Mac 的请求无法撤回。已知网络要求 Mac 重新核对配置，连接无法确认时不再弹密码框。 | 包测试覆盖分流、同名网络和安全性，不切换真机网络 |
| 加入网络 | 图标居中，标题及说明左对齐，系统工具栏提供取消和加入。密码不显示明文，支持回车提交。说明按 Mac 远程加入流程编写。 | 13 mini 使用示例名称测得左右边距 38 点、输入框 299 × 52 点。测量后调整垂直间距。未测试真实密码提交 |
| 网络详情 | 展示安全性、信号、频段和信道。传输速率和地址仅用于当前网络。只读查询按需发起，数据不写入小组件快照。 | 已通过 13 mini 读取对应 Mac 网络的信道、IPv4、路由器及 DNS，校验只记录字段是否存在 |
| 触控板、键盘与遥控器 | 扩展停靠工具和聚焦搜索触控区，保留原有键盘组合输入、按键抬起触发和滑动取消路径。 | 代码和包测试，仍需横屏实测 |
| 聚焦搜索 | 首页和触控板采用系统材质和自适应配色，取消强制深色。输入框和结果卡片提供独立底色。 | 代码检查和应用层截图，系统材质合成、键盘与最终深色对比度仍需目视复核 |
| 快捷指令 | 可搜索的卡片网格。大号辅助字体改为单列。点击卡片后可填写参数并确认执行，结果可选择复制。Mac 只提供名称和标识，卡片采用本地固定配色及符号。 | 13 mini 使用示例名称检查双列布局，未运行用户快捷指令或脚本 |
| 小组件 | 小号省略设备名，保留音量、电量、无线网络和在线绿点。中号保留名称。 | 真机浅色、深色样例渲染。主屏幕刷新时间仍需观察 |

## 设计依据

- Apple HIG，loading.md › Best practices， “Let people do other things in your app or game while they wait for content to load.” 连接期间可继续查看其他网络。
- Apple HIG，text-fields.md › Best practices， “Use secure text fields to hide private data.” 保留安全输入。
- Apple HIG，dark-mode.md › Best practices， “Ensure that your app looks good in both appearance modes.” 聚焦搜索跟随系统外观。
- Apple HIG，collections.md › Best practices， “Use the standard row or grid layout whenever possible.” 快捷指令采用系统自适应网格。
- Apple HIG，widgets.md › Best practices， “Prefer dynamic information that changes throughout the day.” 优先保留当前状态。
