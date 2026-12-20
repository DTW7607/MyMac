<p align="center">
  <img src="docs/assets/mymac-cover.png" width="100%" alt="MyMac · 用 iPhone 或 Apple Watch 通过蓝牙遥控 Mac。图中展示了音量、亮度、锁屏和 Siri 入口，以及状态小组件和快捷指令。">
</p>

<p align="center">
  <sub>实机截图（示例数据）</sub>　<a href="docs/assets/ios/home.png">首页</a> · <a href="docs/assets/ios/widgets.png">小组件</a> · <a href="docs/assets/ios/shortcuts.png">快捷指令卡片</a>
</p>

在 iPhone 上调节 Mac 音量和内建屏幕亮度，轻点锁屏，或用文字和语音向 Mac 上的 Siri 提问。打开触控板就能使用键盘和聚焦搜索。Apple Watch 可独立连接 Mac，直接运行快捷指令。

## 快速开始

支持 macOS 14+、iOS 17+ 和 watchOS 10+。

1. **构建**　按[构建指南](docs/guide.md#architecture-and-builds)配置签名，运行 `xcodegen generate`，用 Xcode 启动 Mac 和 iPhone 应用。
2. **配对**　打开蓝牙，核对两端的 10 位配对码，在 Mac 上批准连接。Apple Watch 需单独配对。

仅向可信设备开放系统控制权限。获准的设备可以运行 Mac 上现有和今后新增的所有快捷指令。远程解锁默认关闭。在 Mac 上配置一次登录密码后，所有已配对的 iPhone 和 Apple Watch 都可以验证身份并请求解锁。

[使用指南](docs/guide.md) · [隐私与权限](PRIVACY.md) · [上游 LazyRemote](https://github.com/ibrahimaltay/lazy-remote-for-desktop) · [MIT 许可](LICENSE)
