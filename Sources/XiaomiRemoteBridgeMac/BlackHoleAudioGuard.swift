// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation

struct LoopbackAudioDevice {
    let id: AudioDeviceID
    let uid: String
    let isVirtual: Bool
    let inputChannels: UInt32
    let outputChannels: UInt32
}

struct LoopbackAudioControl: Hashable {
    enum Scope: CaseIterable { case input, output }
    enum Kind: CaseIterable { case volume, mute }
    let scope: Scope
    let element: UInt32
    let kind: Kind

    func isBlocked(_ value: Double) -> Bool {
        kind == .mute ? value == 1 : value == 0
    }
    var repairedValue: Double { kind == .mute ? 0 : 1 }
}

/// Narrow adapter: neither its API nor the repair policy can set default devices,
/// sample rates, or controls on a different device. nil means an absent control;
/// an existing control that cannot be read must throw, never look healthy.
protocol LoopbackAudioControlAccess {
    func resolve(uid: String) throws -> LoopbackAudioDevice?
    func read(_ control: LoopbackAudioControl, device: AudioDeviceID) throws -> Double?
    func write(_ value: Double, control: LoopbackAudioControl, device: AudioDeviceID) throws
}

enum LoopbackAudioError: Error {
    case coreAudio(OSStatus), readOnly, invalidValue, missingControl
}

struct BlackHoleAudioHealth: Equatable {
    enum State: String { case unchecked, notApplicable, healthy, repaired, needsRepair, failed }
    let state: State
    let message: String
    var repairs: Int = 0
    var allowsVoice: Bool { [.notApplicable, .healthy, .repaired].contains(state) }
    static let unchecked = Self(state: .unchecked, message: "开始语音前将检查 BlackHole")
}

struct BlackHoleAudioGuard {
    static let supportedUID = "BlackHole2ch_UID"
    let access: LoopbackAudioControlAccess

    init(access: LoopbackAudioControlAccess = CoreAudioLoopbackControls()) { self.access = access }

    func check(deviceUID: String, repair: Bool) -> BlackHoleAudioHealth {
        guard deviceUID == Self.supportedUID else {
            return .init(state: .notApplicable, message: "自动保护仅适用于当前选择的 BlackHole 2ch")
        }
        var repairCount = 0
        do {
            guard let device = try access.resolve(uid: deviceUID), device.uid == deviceUID,
                  device.isVirtual, device.inputChannels == 2, device.outputChannels == 2 else {
                return .init(state: .failed, message: "BlackHole 2ch 不可用，请刷新音频设备")
            }
            let before = try snapshot(device)
            let blocked = before.filter { $0.0.isBlocked($0.1) }
            guard !blocked.isEmpty else {
                return .init(state: .healthy, message: "BlackHole 音量正常，未静音")
            }
            guard repair else {
                return .init(state: .needsRepair, message: "BlackHole 已静音或音量为 0，请点“检测并修复”")
            }
            for (control, _) in blocked {
                // Input/output controls may alias the same driver control. Also
                // preserve a nonzero level changed by the user since the snapshot.
                guard let current = try access.read(control, device: device.id) else {
                    throw LoopbackAudioError.missingControl
                }
                try validate(current, kind: control.kind)
                if control.isBlocked(current) {
                    try access.write(control.repairedValue, control: control, device: device.id)
                    repairCount += 1
                }
            }
            let after = try snapshot(device)
            guard Set(before.map { $0.0 }).isSubset(of: Set(after.map { $0.0 })),
                  !after.contains(where: { $0.0.isBlocked($0.1) }) else {
                return .init(state: .failed, message: "BlackHole 修复后仍静音或音量为 0，语音未继续", repairs: repairCount)
            }
            return .init(state: .repaired, message: "已修复 BlackHole 静音 / 零音量，读回检查通过", repairs: repairCount)
        } catch {
            let detail: String
            switch error {
            case LoopbackAudioError.readOnly: detail = "音量控制不可写"
            case LoopbackAudioError.coreAudio(let status): detail = "系统音频错误 \(status)"
            default: detail = "无法可靠读取音量控制"
            }
            return .init(state: .failed, message: "BlackHole 检测或修复失败：\(detail)，请检查“音频 MIDI 设置”", repairs: repairCount)
        }
    }

    private func snapshot(_ device: LoopbackAudioDevice) throws -> [(LoopbackAudioControl, Double)] {
        var result: [(LoopbackAudioControl, Double)] = []
        for scope in LoopbackAudioControl.Scope.allCases {
            let count = scope == .input ? device.inputChannels : device.outputChannels
            for element in 0...count {
                for kind in LoopbackAudioControl.Kind.allCases {
                    let control = LoopbackAudioControl(scope: scope, element: element, kind: kind)
                    if let value = try access.read(control, device: device.id) {
                        try validate(value, kind: kind)
                        result.append((control, value))
                    }
                }
            }
            // Master OR channel controls are sufficient. Unsupported individual
            // controls are normal, but never claim an unchecked scope is healthy.
            for kind in LoopbackAudioControl.Kind.allCases {
                guard result.contains(where: { $0.0.scope == scope && $0.0.kind == kind }) else {
                    throw LoopbackAudioError.missingControl
                }
            }
        }
        return result
    }

    private func validate(_ value: Double, kind: LoopbackAudioControl.Kind) throws {
        guard value.isFinite, (0...1).contains(value), kind != .mute || value == 0 || value == 1 else {
            throw LoopbackAudioError.invalidValue
        }
    }
}

struct CoreAudioLoopbackControls: LoopbackAudioControlAccess {
    func resolve(uid: String) throws -> LoopbackAudioDevice? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        try checked(AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size))
        guard size > 0, size.isMultiple(of: UInt32(MemoryLayout<AudioDeviceID>.size)) else { return nil }
        var ids = Array(repeating: AudioDeviceID(0), count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        try checked(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids))
        for id in ids {
            var uidAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var value: Unmanaged<CFString>?
            var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            // An unrelated device disappearing must not hide an available BlackHole.
            guard AudioObjectGetPropertyData(id, &uidAddress, 0, nil, &uidSize, &value) == noErr,
                  let foundUID = value?.takeUnretainedValue() as String?, foundUID == uid else { continue }
            var transportAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var transport: UInt32 = 0
            var transportSize = UInt32(MemoryLayout<UInt32>.size)
            try checked(AudioObjectGetPropertyData(id, &transportAddress, 0, nil, &transportSize, &transport))
            return LoopbackAudioDevice(id: id, uid: foundUID, isVirtual: transport == kAudioDeviceTransportTypeVirtual,
                inputChannels: try channels(id, scope: kAudioDevicePropertyScopeInput),
                outputChannels: try channels(id, scope: kAudioDevicePropertyScopeOutput))
        }
        return nil
    }

    func read(_ control: LoopbackAudioControl, device: AudioDeviceID) throws -> Double? {
        var address = property(control)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var size = UInt32(MemoryLayout<UInt32>.size)
        if control.kind == .mute {
            var value: UInt32 = 0
            try checked(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value))
            return Double(value)
        }
        var value: Float32 = 0
        try checked(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value))
        return Double(value)
    }

    func write(_ value: Double, control: LoopbackAudioControl, device: AudioDeviceID) throws {
        guard value.isFinite, (0...1).contains(value),
              control.kind != .mute || value == 0 || value == 1 else { throw LoopbackAudioError.invalidValue }
        var address = property(control)
        var settable: DarwinBoolean = false
        try checked(AudioObjectIsPropertySettable(device, &address, &settable))
        guard settable.boolValue else { throw LoopbackAudioError.readOnly }
        if control.kind == .mute {
            var typed = UInt32(value)
            try checked(AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &typed))
        } else {
            var typed = Float32(value)
            try checked(AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &typed))
        }
    }

    private func property(_ control: LoopbackAudioControl) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: control.kind == .mute ? kAudioDevicePropertyMute : kAudioDevicePropertyVolumeScalar,
            mScope: control.scope == .input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
            mElement: control.element)
    }

    private func channels(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) throws -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        try checked(AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size))
        guard size >= MemoryLayout<AudioBufferList>.size else { throw LoopbackAudioError.invalidValue }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        try checked(AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw))
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
            .reduce(UInt32(0)) { $0 + $1.mNumberChannels }
    }

    private func checked(_ status: OSStatus) throws {
        if status != noErr { throw LoopbackAudioError.coreAudio(status) }
    }
}
