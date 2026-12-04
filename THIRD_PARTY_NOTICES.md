# Third-party notices

## Open Voice Bridge and remote-bridge-hub

The native macOS code derives from Open Voice Bridge contributors' work at `nijez/open-voice-bridge`, reference revision `1796b149f752ff2d2fa82fd818f8a5a2bc60802a`. Its original RC003 interoperability code was informed by `xxb26553663-star/remote-bridge-hub`, revision `8a93f321ac71a602300c6cd77f7256fa4b63068e`. Original authors retain their copyrights. The derivative program is distributed under GPL-3.0-only; the complete license is included in LICENSE.

## Windows protocol reference

`ZSTDJan/windows-remote-mic-app`, revision `f782e978db1377d3b801f6d99b00b4357f9a77f0`, supplied Google remote identity, button and ATVV protocol references. No Windows executable, Frida binary or driver is included in this macOS distribution.

## SayAll

Project: https://github.com/HD838A/remote-mic-app

Reference revision: `bcf2da070149705dd873718c751039254974a259`; license: GPL-3.0-only.

The VoiceTrigger / KeyboardInjector implementation adapts right Command key codes, physical-side flags and matching release flags from VoiceKeyMode.swift and KeyboardInjector.swift, with tests informed by VoiceKeyModeTests.swift. The toggle recording implementation also follows public hardware findings in Testing/ChromecastVoicePitfalls.md and Testing/ChromecastHardwareInterface.md at that revision. Original authors retain their copyrights. No private SayAll package, branding, non-code asset or driver is included.

## BlackHole and WeType

BlackHole (https://github.com/ExistentialAudio/BlackHole) and WeType (https://z.weixin.qq.com/) are independent products. Neither software nor installer is included in this distribution. Users obtain and install them separately through their official sources. Their respective names and trademarks remain with their owners.

## Apple frameworks and images

The application links system frameworks provided by macOS. Sparkle and other third-party frameworks are not bundled or linked in this build. Two inherited Xiaomi product photos whose redistribution authorization was not established are omitted from the binary and corresponding source package; they are not relicensed under GPL. The app icon and remote schematic supplied with this release are original project assets.
