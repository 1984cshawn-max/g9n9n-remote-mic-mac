# 来源与本分发的改动

本程序采用 GPL-3.0-only，保留原作者版权。它是独立的非官方适配，不代表下列上游项目、Google 或腾讯。

- 原生 Mac 基础：`nijez/open-voice-bridge`，参考提交 `1796b149f752ff2d2fa82fd818f8a5a2bc60802a`，GPL-3.0-only。https://github.com/nijez/open-voice-bridge
- Windows Google 协议参考：`ZSTDJan/windows-remote-mic-app`，提交 `f782e978db1377d3b801f6d99b00b4357f9a77f0`。参考 VID/PID、按键码及 ATVV 通道事实，以 Swift 和 Apple 公共框架实现 Mac 后端。https://github.com/ZSTDJan/windows-remote-mic-app
- 更早的 RC003 协议来源：`xxb26553663-star/remote-bridge-hub`，提交 `8a93f321ac71a602300c6cd77f7256fa4b63068e`，GPL-3.0-only。https://github.com/xxb26553663-star/remote-bridge-hub
- SayAll：`HD838A/remote-mic-app`，提交 `bcf2da070149705dd873718c751039254974a259`，GPL-3.0-only。右 Command 键码、左右侧标志与成对释放参考 `VoiceKeyMode.swift`、`KeyboardInjector.swift` 和相关测试；单击持续语音参考其公开的 `Testing/ChromecastVoicePitfalls.md`、`Testing/ChromecastHardwareInterface.md` 硬件观察。未引入私有包、品牌资产或驱动。https://github.com/HD838A/remote-mic-app

本地改动包括 Google 身份验证、CoreBluetooth / IOHID 接入、单击持续录音状态机、右 Command 触发与释放保护，以及 0.1.3 的 BlackHole 静音／零音量检测修复。

2026-12-04 转发版沿用已稳定使用的 0.1.3 程序，只移除调试符号中的开发机路径，清理应用包内的私人开发文档和两张授权范围未明确的小米照片，补入公开教程与对应源码。程序代码段的 SHA256 在处理前后相同。该分发副本重新进行 ad-hoc 签名；没有修改开发机正在使用的应用或权限。

图标为本项目通过 AppKit 绘制；G9N9N 结构示意图为本次原创 SVG，均随本项目按 GPL-3.0-only 提供。未使用 Google、微信、SayAll 的 Logo。原有非代码素材的权利不因程序 GPL 许可而改变，因此本公开源码和成品不包含两张第三方遥控器照片。

BlackHole 和微信输入法由用户分别从其官方渠道安装，不随本包分发。本程序不链接 Sparkle 或其他外部框架；打包成品仅依赖 Apple 系统框架。
