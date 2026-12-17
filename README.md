# MyMac

用 iPhone 或 Apple Watch 通过蓝牙控制附近的 Mac。手机可以当触控板和键盘，手表单独配对后也能直接连接 Mac。

**iOS 17+** · **macOS 14+** · **watchOS 10+** · **简体中文 / English**

MyMac 是 [LazyRemote](https://github.com/ibrahimaltay/lazy-remote-for-desktop) 的独立开发分支，保留了上游提交历史。当前提供源码构建，使用时请从同一版本构建 Mac 和客户端。上游的 App Store 版本和安装包属于原项目。

## 可以做什么

| 设备 | 功能 |
| --- | --- |
| iPhone | 触控板、键盘、遥控器、聚焦搜索、音量调节、锁屏、电池状态和 Wi-Fi 管理 |
| Apple Watch | 查看状态、调节音量、锁屏、切换已知网络、运行无参数操作 |
| Mac | 从菜单栏管理配对、权限、快捷指令和本地脚本授权 |

iPhone 和 Apple Watch 都支持状态小组件与快捷指令。设备间的控制指令通过加密的蓝牙低功耗连接传输，无需连接同一个无线网络。

## 从源码运行

在安装了 Xcode、iOS 和 watchOS 平台支持的 Mac 上执行以下命令。首次使用可通过 Homebrew 安装 XcodeGen。

```sh
brew install xcodegen
git clone https://github.com/DTW7607/MyMac.git
cd MyMac
xcodegen generate
open MyMac.xcodeproj
```

1. 按[签名配置说明](docs/guide.md#architecture-and-builds)创建本地 `Config/Local.xcconfig`，填写自己的开发团队和应用标识。该文件由 Git 忽略。
2. 分别运行 `MyMac-macOS` 和 `MyMac-iOS`。使用手表时再运行 `MyMac-watchOS`。
3. 在 Mac 菜单栏打开 MyMac，按需授权蓝牙和辅助功能。打开手机或手表上的 MyMac，核对两端的十位配对码和授权范围，确认一致后再允许连接。

**授权提示**　获得系统控制权限的设备可以运行 Mac 上现有和未来新增的所有快捷指令。已授权的手机在锁屏后仍可执行部分操作。只批准可信设备，可从 Mac 菜单栏移除授权。

## 开发与使用

- [操作说明与快捷指令示例](docs/guide.md) · [重置配对](docs/guide.md#reset-pairing) · [本地数据与权限](PRIVACY.md)
- [架构、签名和构建命令](docs/guide.md#architecture-and-builds) · [蓝牙协议与发布前检查](docs/secure-protocol.md)
- [原生界面进展](docs/features/native_controls/plan.md) · [系统控制与真机验证进展](docs/features/system_control/plan.md)

工程配置以 `project.yml` 为准。修改配置或增删应用文件后重新执行 `xcodegen generate`。运行 `swift test` 检查共享 Swift 包，运行 `python3 scripts/check-localizations.py` 核对双语资源。

## 许可

沿用上游的 [MIT 许可](LICENSE)。感谢 [ibrahimaltay](https://github.com/ibrahimaltay/lazy-remote-for-desktop) 开源 LazyRemote。
