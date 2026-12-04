# G9N9N Remote Mic for Mac 0.1.3 · Apple Silicon

让 Google Chromecast Voice Remote **G9N9N** 在 M 系列 Mac 上进行语音输入：按一下开始、松手说话、再按一下结束。通过 BlackHole 2ch 对接微信输入法，保留微信的右 Command 快捷键。

本包还包含 BlackHole 静音／零音量自动保护、中文离线教程、完整对应源码和 GPL-3.0-only 许可。

## 下载哪个文件

- `G9N9N-Remote-Mic-Mac-0.1.3-arm64.dmg`：普通 Mac 用户，拖到“应用程序”后使用。
- `G9N9N-Remote-Mic-Mac-0.1.3-arm64.zip`：完整可转发包，包含应用、教程和源码 ZIP。
- `G9N9N-Remote-Mic-Mac-0.1.3-source.zip`：对应源码与构建说明。
- `SHA256SUMS.txt`：校验上述发行文件。

需要单独从官方安装 BlackHole **2ch** 和微信输入法；包内教程给出下载入口与设置步骤。适配范围为 **G9N9N + Apple Silicon**，不是所有外观类似的 Google 遥控器，也不包含 Intel 成品。

本成品没有 Developer ID 签名和 Apple 公证。首次打开可能需要按照 Apple 官方步骤，在系统“隐私与安全性”中对这个应用选择“仍要打开”。最低构建目标为 macOS 12，实际使用验证环境为 macOS 27.0.1；其他系统没有逐一实机测试。

维护者已在上述组合中实际使用并于 2026-12-04 确认稳定。本次公开整理没有重编译语音实现；清理了本机调试路径、私人开发文档和第三方照片后重新进行 ad-hoc 签名。此副本在接收方 Mac 上需要独立授权。

这是独立的非官方适配。源码与许可证和二进制同时提供；不代表 Google、腾讯或上游项目的官方发布。
