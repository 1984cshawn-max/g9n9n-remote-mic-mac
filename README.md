# G9N9N Remote Mic for Mac

把 **Google Chromecast Voice Remote G9N9N** 变成 Mac 的无线语音输入遥控器。

面向 **Apple Silicon（M 系列）Mac**。按一下话筒键开始说话，松手后继续录音，再按一下结束；通过 BlackHole 2ch 把声音交给微信输入法，转成当前输入框里的文字。

![G9N9N 按键结构示意](docs/images/g9n9n-layout.svg)

## 下载与安装

在 [Releases 下载成品与源码](https://github.com/1984cshawn-max/g9n9n-remote-mic-mac/releases/latest)，普通用户优先选择 `G9N9N-Remote-Mic-Mac-0.1.3-arm64.dmg`，也可选择同名 ZIP。普通使用者不需要安装 Xcode、Python 或编译源码。

完整步骤见 [中文使用教程](docs/INSTALL.zh-CN.md)，也可打开随包附带的离线 HTML 教程。

1. 把“无线麦 Mac.app”放进 Mac 的“应用程序”文件夹。
2. 从官方渠道安装 **BlackHole 2ch** 和 **微信输入法**。
3. 在系统蓝牙中配对 G9N9N，再在应用里选择并连接 `Chromecast Remote`。
4. 给“无线麦 Mac”授予蓝牙、输入监控和辅助功能权限。
5. 无线麦的“输出设备”和微信输入法的“麦克风”都选 **BlackHole 2ch**。
6. 微信保留“按住右 ⌘ 说话”；无线麦的“话筒键操作”选择 **单击开始 / 再按结束**。
7. 点进文字输入框，点一下话筒键、松手说话，再点一下结束。

新 Mac 不会继承他人的偏好或授权，首次必须完成上述选择。程序新用户默认为按住模式，请主动选择“单击开始 / 再按结束”。

## 已提供的能力

- G9N9N 的蓝牙语音连接、16 kHz 音频解码和输出。
- 按住说话，或单击开始／再次单击结束；单次最长 **60 秒**。
- 微信输入法独立右 Command 触发，按键生命周期自动适配两种录音模式。
- BlackHole 2ch 自动保护：开始语音前、录音中每秒检测静音与零音量；仅修复静音和精确为 0 的音量，保留已有非零音量。连接页也提供手动“检测并修复”。
- 普通按键的单击、双击、长按与自定义快捷键映射。

## 兼容范围

| 项目 | 本次成品范围 |
| --- | --- |
| 遥控器 | Google Chromecast Voice Remote **G9N9N**；完整型号是一个字符串 |
| Mac | Apple Silicon / arm64；不提供 Intel 成品 |
| 系统 | 构建最低目标 macOS 12；实际使用验证为 macOS 27.0.1，其余版本未逐一实机验证 |
| 语音输入软件 | 微信输入法；其他语音软件需自行配置、验证 |
| 音频组件 | 官方 BlackHole **2ch**；不随本包安装或分发驱动 |
| 使用验证 | 维护者在 G9N9N + Apple Silicon 环境实际使用；2026-12-04 确认 0.1.3 使用稳定 |

程序仍保留上游其他设备入口；本发布只声明上表中的 G9N9N 组合。不同固件的全部普通按键和手势尚未逐项实机验收。

## 首次打开说明

本成品使用 **ad-hoc 本地签名**，没有 Developer ID 签名和 Apple 公证。首次打开可能被系统拦截；确认下载来源和校验值后，按 [Apple 官方说明](https://support.apple.com/zh-cn/102445)，在“系统设置 → 隐私与安全性”中对这个应用选择“仍要打开”。不需要关闭系统整体安全保护。

应用界面中的“本地开发版”和“Google（实验）”是保留的原有标记。本包沿用已稳定使用的程序实现，不将这些标记解读为经过 Apple 或 Google 认证。

## 隐私与运行方式

本应用仅在本机转发音频，不将录音写入文件，不主动上传语音，不改变系统默认输入／输出设备。微信输入法的语音识别由该软件自身提供，其网络与隐私行为适用微信输入法的规则；本应用不是离线语音识别引擎。

关闭设置窗口后程序仍在菜单栏运行。完全退出后蓝牙语音连接会断开，下次启动需要重新扫描、选择并连接遥控器。目前没有自动更新。

## 源码与构建

程序采用 **GPL-3.0-only**，对应源码与成品同时提供。版本为 0.1.3（4）。

Apple Silicon 开发机安装 Xcode Command Line Tools、具备 Swift 6 工具链后，在源码目录运行：

```bash
bash scripts/test-local.sh
bash scripts/build-local.sh
```

构建输出位于 `dist/builds/`，不会自动安装或替换现有应用。本公开源码包不包含两张授权范围未明确的第三方遥控器照片；界面使用已有的缺图处理。详见 [构建与验证](VALIDATION.md) 和 [来源说明](CREDITS.md)。

## 来源与许可

这是独立的非官方 macOS 适配与分发，不是 Google、腾讯或相关上游项目的官方发行。

- 原生 Mac 工程基础：[nijez/open-voice-bridge](https://github.com/nijez/open-voice-bridge)。
- Windows 协议参考：[ZSTDJan/windows-remote-mic-app](https://github.com/ZSTDJan/windows-remote-mic-app)。
- 右 Command 及单击语音会话参考：[HD838A/remote-mic-app（SayAll）](https://github.com/HD838A/remote-mic-app)。

完整来源见 [CREDITS.md](CREDITS.md)、[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)、[COPYRIGHT](COPYRIGHT) 和 [LICENSE](LICENSE)。Google、Chromecast、微信等名称归各自权利人所有。本项目没有使用这些产品的 Logo，也没有捆绑微信输入法或 BlackHole 安装器。
