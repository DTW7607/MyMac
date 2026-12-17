# ![MyMac · 用 iPhone 或 Apple Watch 遥控 Mac](docs/assets/mymac.svg)

<p align="center">
  <strong>macOS 14+</strong>　·　<strong>iOS 17+</strong>　·　<strong>watchOS 10+</strong>　·　简体中文 / English
</p>

<p align="center">
  <a href="#功能对照">功能对照</a>　·　<a href="#从源码安装">从源码安装</a>　·　<a href="#首次配对">首次配对</a>　·　<a href="#常见问题">常见问题</a>　·　<a href="docs/guide.md">English guide</a>
</p>

用 iPhone 给幻灯片翻页、移动光标或输入文字。离开座位时，抬腕就能锁定 Mac。**MyMac** 通过加密的低功耗蓝牙连接附近的 Mac，无需共用 Wi-Fi。Apple Watch 单独配对后，手机不在身边也能用。

## 功能对照

| 在 Mac 上执行的操作 | iPhone | Apple Watch |
| :--- | :--- | :--- |
| 移动光标、打字、聚焦搜索 | 触控板与键盘 | — |
| 翻页、控制播放、调节亮度 | 遥控器 | — |
| 调节音量、锁定屏幕 | 支持 | 支持 |
| 查看电量、音量和网络 | 主屏幕小组件 | 表盘小组件 |
| 管理 Wi-Fi | 扫描并加入新网络或已知网络 | 开关 Wi-Fi、加入已知网络 |
| 运行 Mac 快捷指令和已授权脚本 | 可传入文本，查看并复制输出 | 仅限无需输入的操作 |

<details>
<summary><strong>试一试 · 用快捷指令检查 Mac 电量</strong></summary>

配对后，在 iPhone 的「快捷指令」中创建一条指令。

1. 搜索 **MyMac**，添加「获取 Mac 状态」。
2. 添加「如果」，选择上一步的「电量」属性，条件设为「小于 20」。
3. 在条件内添加「显示通知」，填入「该给 Mac 充电了」。

运行这条指令时，电量低于 20% 就会收到提醒。电量字段为空表示没有读数。需要处理断连时，可以先判断「是否成功」。

[更多快捷指令示例](docs/guide.md#build-a-shortcut) · [授权本地脚本](docs/guide.md#run-a-mac-shortcut-or-script)

</details>

## 从源码安装

当前版本提供源码。请用同一份代码构建 Mac 和客户端。即使只使用 iPhone，也请在 Mac 的 Xcode 中安装 iOS 和 watchOS 平台支持，因为 iPhone 应用内嵌了手表应用。

### 1. 获取项目

```sh
brew install xcodegen
git clone https://github.com/DTW7607/MyMac.git
cd MyMac
```

### 2. 配置签名

在项目中创建 `Config/Local.xcconfig`，将前两行等号右侧的示例值换成自己的开发团队 ID 和唯一的应用标识。这个文件只在 Debug 构建中生效，Git 会忽略它。

```xcconfig
LAZY_TEAM = YOUR_TEAM_ID
LAZY_APP_ID = com.example.mymac.dev
LAZY_MAC_ID = $(LAZY_APP_ID).mac
LAZY_DISPLAY_NAME = MyMac
LAZY_ISOLATED_BUILD = YES
```

真机运行时，iPhone、Apple Watch 和两个小组件需要各自的签名描述文件，并共享同一个 App Group。详见[签名与构建说明](docs/guide.md#architecture-and-builds)。

### 3. 生成并运行工程

```sh
xcodegen generate
open MyMac.xcodeproj
```

在 Xcode 中选择对应的 Scheme 和运行设备，按 <kbd>⌘</kbd> + <kbd>R</kbd> 运行。先在 Mac 上运行 `MyMac-macOS`，再在 iPhone 上运行 `MyMac-iOS`。使用手表时选择 `MyMac-watchOS`。各端保持相同的 Debug 配置。

## 首次配对

1. 点击 Mac 菜单栏的 MyMac 图标，打开「权限…」。允许蓝牙访问。使用触控板、键盘或锁屏时，还需开启「辅助功能」。
2. 在 iPhone 或 Apple Watch 上打开 MyMac，允许蓝牙访问。首次配对时保持应用在前台。
3. 逐位核对两端显示的 **10 位配对码**。确认设备、配对码和授权范围后，在 Mac 上点击「允许」。手机和手表需要分别批准。

> [!IMPORTANT]
> 获得系统控制权限的设备可以运行 Mac 上**现有和以后新增的所有快捷指令**。iPhone 重启并首次解锁后，即使再次锁屏，仍可执行已授权的操作。只批准可信设备。撤销授权时，在 Mac 菜单栏打开 MyMac →「已配对的设备」，移除对应设备。

## 常见问题

<details>
<summary><strong>手机找不到 Mac，或无法重新连接</strong></summary>

确认 Mac 菜单栏中的 MyMac 已启用，双方都允许蓝牙访问。检查两端的 `LAZY_ISOLATED_BUILD` 是否一致，隔离开发版使用独立的蓝牙服务。然后在 iPhone 首页轻点 Mac 名称，选择「重新连接」。

如果重装后设备身份发生变化，先在 Mac 上移除旧设备，再在手机上选择「忽略此 Mac」，重新核对配对码。[重置全部配对](docs/guide.md#reset-pairing)会同时撤销其他手机和手表的访问权限。

</details>

<details>
<summary><strong>已经连上，为什么看不到 Wi-Fi 名称？</strong></summary>

网络由 Mac 扫描。在 Mac 的 MyMac 权限窗口中请求定位权限。如果曾经拒绝，请前往「系统设置 → 隐私与安全性 → 定位服务」，检查当前运行的 MyMac 是否已获授权。手表仅列出附近的已知网络。

</details>

<details>
<summary><strong>断开连接后，小组件为什么还有读数？</strong></summary>

小组件会保留最近一次状态。iPhone 上的绿点表示设备已连接，且读数距今不到六分钟。后台更新可能延迟，重新打开 MyMac 可以查看连接状态。

</details>

## 开发与文档

工程由 [XcodeGen 配置](project.yml) 生成。修改配置或增删应用文件后，请重新运行 `xcodegen generate`。

```sh
swift test
python3 scripts/check-localizations.py
```

[架构与构建](docs/guide.md#architecture-and-builds) · [数据与权限](PRIVACY.md) · [蓝牙协议与发布检查](docs/secure-protocol.md) · [界面验证](docs/features/native_controls/plan.md) · [系统控制验证](docs/features/system_control/plan.md)

---

MyMac 是 [ibrahimaltay / LazyRemote](https://github.com/ibrahimaltay/lazy-remote-for-desktop) 的 fork，沿用 [MIT 许可](LICENSE)。上游发布的 App Store 版本和 Mac 安装包属于原项目。
