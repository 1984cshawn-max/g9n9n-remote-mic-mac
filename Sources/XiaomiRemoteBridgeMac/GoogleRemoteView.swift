// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

struct GoogleRemoteConnectionView: View {
    @ObservedObject var bridge: ChromecastBridge
    @State private var recordingShortcut = false
    @State private var outputs = CoreAudioDeviceCatalog.outputDevices()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox(label: Label("Chromecast · 实验适配", systemImage: "antenna.radiowaves.left.and.right")) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("已接入原 Windows 项目的 Google 协议；Mac 蓝牙通知与 HID 报告仍需实体遥控器核验。")
                        .foregroundColor(.secondary)
                    Text(bridge.status).font(.headline)
                    Picker("选择遥控器", selection: $bridge.selectedID) {
                        Text("请选择设备").tag(Optional<UUID>.none)
                        ForEach(Array(bridge.candidates.enumerated()), id: \.element.id) { index, device in
                            Text("\(device.name) · \(index + 1)").tag(Optional(device.id))
                        }
                    }
                    HStack {
                        Button("重新扫描") { bridge.scan() }.disabled(bridge.connectedID != nil)
                        Button("连接所选设备") { bridge.connectSelected() }
                            .disabled(!bridge.canConnect)
                        Button("断开连接") { bridge.disconnect() }.disabled(bridge.connectedID == nil)
                        Spacer()
                        Button("系统蓝牙设置") { openMacSettings("com.apple.BluetoothSettings") }
                    }
                    Text("先在系统蓝牙设置中配对。只连接一只同型号 Google 遥控器，以保证按键与语音来自同一设备。")
                        .font(.footnote).foregroundColor(.secondary)
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
            GroupBox(label: Label("语音输出", systemImage: "waveform")) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("话筒键操作", selection: Binding(
                        get: { bridge.voiceMode }, set: { bridge.setVoiceMode($0) }
                    )) {
                        ForEach(ChromecastVoiceMode.allCases) { Text($0.displayName).tag($0) }
                    }.disabled(bridge.isStreaming || bridge.voiceStopping || bridge.voiceReleasePending)
                    Picker("输出设备", selection: $bridge.outputUID) {
                        Text("请选择回环设备，例如 BlackHole 2ch").tag("")
                        if !bridge.outputUID.isEmpty && !outputs.contains(where: { $0.uid == bridge.outputUID }) {
                            Text("之前选择的设备当前不可用").tag(bridge.outputUID)
                        }
                        ForEach(outputs) { Text($0.name).tag($0.uid) }
                    }.disabled(bridge.isStreaming || bridge.voiceStopping || bridge.voiceReleasePending)
                    Toggle("自动修复 BlackHole 静音和零音量", isOn: $bridge.autoRepairAudio)
                        .disabled(bridge.isStreaming || bridge.voiceStopping || bridge.voiceReleasePending)
                    HStack {
                        Text(bridge.audioHealth.message)
                            .foregroundColor(bridge.audioHealth.allowsVoice || bridge.audioHealth.state == .unchecked ? .secondary : .red)
                            .font(.footnote)
                        Spacer()
                        Button("检测并修复") { bridge.checkAudioHealth(repair: true) }
                            .disabled(bridge.outputUID != BlackHoleAudioGuard.supportedUID || bridge.isStreaming || bridge.voiceStopping || bridge.voiceReleasePending)
                    }
                    if !bridge.lastAudioRepair.isEmpty && bridge.audioHealth.state != .repaired {
                        Text(bridge.lastAudioRepair).font(.footnote).foregroundColor(.secondary)
                    }
                    Text("开始语音前和录音中每秒检查；仅修复所选 BlackHole 2ch，保留已有非零音量。关闭后发现静音或零音量时会暂停语音并提示手动修复。")
                        .font(.footnote).foregroundColor(.secondary)
                    HStack {
                        Button("刷新音频设备") { outputs = CoreAudioDeviceCatalog.outputDevices() }
                        Button("BlackHole 官网") { NSWorkspace.shared.open(URL(string: "https://existential.audio/blackhole/")!) }
                        Spacer()
                        Button(bridge.voiceReleasePending ? "重试释放" : "立即停止语音") { bridge.stopVoice() }
                            .disabled(!bridge.isStreaming && !bridge.voiceReleasePending && !bridge.voiceStopping)
                    }
                    Text(bridge.voiceStatus).foregroundColor(bridge.isStreaming ? .green : .secondary)
                    if bridge.isStreaming {
                        Text("收到 \(bridge.sampleCount) 个样本 · 当前峰值 \(bridge.peak) / 32768")
                            .font(.system(.caption, design: .monospaced))
                    }
                    Text("\(bridge.voiceMode.instruction)。最长 60 秒，到时自动结束。输入法麦克风也选择 BlackHole；音频仅在内存中转发。")
                        .font(.footnote).foregroundColor(.secondary)
                    Divider()
                    HStack {
                        Picker("输入法语音触发", selection: Binding(
                            get: { bridge.voiceTrigger }, set: { bridge.setVoiceTrigger($0) }
                        )) {
                            Text("右 ⌘（微信输入法）").tag(VoiceTrigger.rightCommand)
                            Text("仅转发音频").tag(VoiceTrigger.audioOnly)
                            if case let .shortcut(chord) = bridge.voiceTrigger {
                                Text("自定义：\(chord.displayName)").tag(bridge.voiceTrigger)
                            }
                        }
                        Button("录制其他快捷键…") { recordingShortcut = true }
                    }
                    .disabled(bridge.isStreaming || bridge.voiceStopping || bridge.voiceReleasePending)
                    Text("微信继续保留“按住右 ⌘ 说话”。单击模式下，应用会保持语音触发，直到你再按一次结束；不会修改微信设置。")
                        .font(.footnote).foregroundColor(.secondary)
                }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(isPresented: $recordingShortcut) {
            ShortcutRecorderView(title: "Google 语音快捷键", onCancel: { recordingShortcut = false },
                                 onClear: { bridge.setVoiceShortcut(nil); recordingShortcut = false },
                                 onRecord: { bridge.setVoiceShortcut($0); recordingShortcut = false })
        }
    }
}

private struct GoogleRecordingTarget: Identifiable {
    let button: ChromecastButton
    let gesture: RemoteGesture
    var id: String { "\(button.rawValue)-\(gesture.rawValue)" }
}

struct GoogleRemoteMappingView: View {
    @ObservedObject var bridge: ChromecastBridge
    @State private var selected = ChromecastButton.ok
    @State private var recording: GoogleRecordingTarget?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("启用 Google 自定义按键映射", isOn: $bridge.mappingEnabled)
            Text(bridge.hidStatus).font(.footnote).foregroundColor(.secondary)
            Text("最近按键：\(bridge.lastButton)").font(.headline)
            HStack(alignment: .top, spacing: 24) {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(ChromecastButton.allCases) { button in
                            Button(action: { selected = button }) {
                                Text(button.label).frame(maxWidth: .infinity, alignment: .leading).padding(5)
                            }.buttonStyle(.bordered)
                            .foregroundColor(selected == button ? .accentColor : .primary)
                        }
                    }
                }.frame(width: 160)
                VStack(alignment: .leading, spacing: 18) {
                    Text(selected.label).font(.title2)
                    ForEach(RemoteGesture.allCases) { gesture in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(gesture.label).font(.headline)
                            Picker("动作", selection: Binding(
                                get: { presetSelection(for: gesture) },
                                set: { if let action = ButtonAction(rawValue: $0) { bridge.setBinding(.preset(action), for: selected, gesture: gesture) } }
                            )) {
                                if presetSelection(for: gesture) == "custom" { Text("自定义快捷键").tag("custom") }
                                ForEach(ButtonAction.allCases) { Text($0.displayName).tag($0.rawValue) }
                            }
                            HStack {
                                Text(bridge.binding(for: selected)[gesture].displayName)
                                    .font(.footnote).foregroundColor(.secondary)
                                Spacer()
                                Button("录制快捷键…") { recording = GoogleRecordingTarget(button: selected, gesture: gesture) }
                            }
                        }
                    }
                    Text("配置自动保存，与小米映射隔离。开启双击会等待 0.3 秒区分单击；长按在 0.6 秒触发一次。语音键独立用于按住说话。")
                        .font(.footnote).foregroundColor(.secondary)
                    Spacer()
                }.disabled(bridge.isStreaming)
            }
        }.padding(12)
        .sheet(item: $recording) { target in
            ShortcutRecorderView(title: "Google \(target.button.label) · \(target.gesture.label)",
                                 onCancel: { recording = nil },
                                 onClear: { bridge.setBinding(.preset(.disabled), for: target.button, gesture: target.gesture); recording = nil },
                                 onRecord: { bridge.setBinding(.shortcut($0), for: target.button, gesture: target.gesture); recording = nil })
        }
    }
    private func presetSelection(for gesture: RemoteGesture) -> String {
        if case let .preset(action) = bridge.binding(for: selected)[gesture] { return action.rawValue }
        return "custom"
    }
}

struct GooglePermissionsView: View {
    @ObservedObject var bridge: ChromecastBridge
    var body: some View {
        GroupBox(label: Label("Google 遥控器权限", systemImage: "lock.shield")) {
            VStack(alignment: .leading, spacing: 12) {
                Text("蓝牙用于连接语音；输入监控用于读取遥控器 HID；辅助功能用于执行你设置的快捷键。遥控器语音不采集 Mac 麦克风。")
                HStack {
                    Text("输入监控：\(HIDRemoteMonitor.isInputMonitoringGranted ? "已授权" : "未授权")")
                    Spacer()
                    Button("请求输入监控") { _ = HIDRemoteMonitor.requestInputMonitoringAccess(); openMacSettings("com.apple.preference.security?Privacy_ListenEvent") }
                }
                HStack {
                    Text("辅助功能：\(KeyboardInjector.isAccessibilityTrusted ? "已授权" : "未授权")")
                    Spacer()
                    Button("请求辅助功能") { _ = KeyboardInjector.requestAccessibilityAccess(); openMacSettings("com.apple.preference.security?Privacy_Accessibility") }
                }
                Button("已授权，重试按键接收") { bridge.retryPermissions() }
                Text("如果授权后仍无法读取，完全退出后重新打开“无线麦 Mac”。Google 按键只在能独占目标设备时工作，避免重复触发系统原动作。")
                    .font(.footnote).foregroundColor(.secondary)
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private func openMacSettings(_ suffix: String) {
    if let url = URL(string: "x-apple.systempreferences:\(suffix)") { NSWorkspace.shared.open(url) }
}
