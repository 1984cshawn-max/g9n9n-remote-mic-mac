// SPDX-License-Identifier: GPL-3.0-only
// Protocol facts: ZSTDJan/windows-remote-mic-app @ f782e978db1377d3b801f6d99b00b4357f9a77f0.
import Foundation

enum ChromecastButton: UInt8, Codable, CaseIterable, Identifiable {
    case power = 1, up = 3, down = 4, left = 5, right = 6, ok = 7, mute = 8
    case home = 10, back = 11, volumeUp = 12, volumeDown = 13, youtube = 14, netflix = 15, input = 17
    var id: UInt8 { rawValue }
    var label: String {
        switch self {
        case .power: return "电源"
        case .up: return "上"
        case .down: return "下"
        case .left: return "左"
        case .right: return "右"
        case .ok: return "确定"
        case .mute: return "静音"
        case .home: return "主页"
        case .back: return "返回"
        case .volumeUp: return "音量 +"
        case .volumeDown: return "音量 −"
        case .youtube: return "YouTube"
        case .netflix: return "Netflix"
        case .input: return "输入源"
        }
    }
    var defaultAction: ButtonAction {
        switch self {
        case .power: return .escape
        case .up: return .arrowUp
        case .down: return .arrowDown
        case .left: return .arrowLeft
        case .right: return .arrowRight
        case .ok: return .returnKey
        case .mute: return .volumeMute
        case .home: return .showDesktop
        case .back: return .deleteBackward
        case .volumeUp: return .volumeUp
        case .volumeDown: return .volumeDown
        case .youtube: return .playPause
        case .netflix: return .appSwitcher
        case .input: return .contextMenu
        }
    }
}

enum RemoteGesture: String, CaseIterable, Codable, Identifiable {
    case single, double, long
    var id: String { rawValue }
    var label: String {
        switch self { case .single: return "单击"; case .double: return "双击"; case .long: return "长按" }
    }
}

struct GestureBindings: Codable, Equatable {
    var single: ButtonBinding
    var double: ButtonBinding = .preset(.disabled)
    var long: ButtonBinding = .preset(.disabled)
    subscript(_ gesture: RemoteGesture) -> ButtonBinding {
        get { switch gesture { case .single: return single; case .double: return double; case .long: return long } }
        set { switch gesture { case .single: single = newValue; case .double: double = newValue; case .long: long = newValue } }
    }
}

/// Monotonic, pure recognizer. The caller discards it on disconnect, permission
/// loss, mapping edits or profile change, so a stale release never triggers an action.
struct RemoteGestureRecognizer {
    static let doubleInterval = 0.30
    static let longInterval = 0.60
    private var downAt: Double?
    private var pendingSingleAt: Double?
    private var fired = false
    private var secondTap = false
    var hasPendingWork: Bool { downAt != nil || pendingSingleAt != nil }

    mutating func advance(now: Double) -> [RemoteGesture] {
        var result: [RemoteGesture] = []
        if let deadline = pendingSingleAt, now >= deadline {
            pendingSingleAt = nil
            result.append(.single)
        }
        return result
    }
    mutating func down(now: Double, bindings: GestureBindings) -> [RemoteGesture] {
        var result = advance(now: now)
        guard downAt == nil else { return result }
        secondTap = pendingSingleAt != nil
        pendingSingleAt = nil
        downAt = now
        fired = false
        if bindings.double.isDisabled && bindings.long.isDisabled {
            fired = true
            result.append(.single)
        }
        return result
    }
    mutating func tick(now: Double, bindings: GestureBindings) -> [RemoteGesture] {
        var result = advance(now: now)
        if let start = downAt, !fired, !bindings.long.isDisabled, now - start >= Self.longInterval {
            // A first click followed by a held second press remains a single + long.
            if secondTap { result.append(.single); secondTap = false }
            fired = true
            result.append(.long)
        }
        return result
    }
    mutating func up(now: Double, bindings: GestureBindings) -> [RemoteGesture] {
        var result = tick(now: now, bindings: bindings)
        guard downAt != nil else { return result }
        downAt = nil
        guard !fired else { secondTap = false; return result }
        if secondTap { result.append(.double); secondTap = false }
        else if !bindings.double.isDisabled { pendingSingleAt = now + Self.doubleInterval }
        else { result.append(.single) }
        return result
    }
}

enum ChromecastReport: Equatable {
    case released, pressed(ChromecastButton)
    static func parse(reportID: UInt32, data: Data) -> Self? {
        // Actual G9N9N macOS descriptor: Consumer Control, report ID 1,
        // two 8-bit array slots. IOHID may include or omit the report-ID byte.
        // Also retain the reference Windows transport's padded 8-byte form.
        guard reportID == 1 else { return nil }
        var bytes = Array(data)
        if bytes.count == 3 || bytes.count == 9 {
            guard bytes[0] == UInt8(reportID) else { return nil }
            bytes.removeFirst()
        }
        guard bytes.count == 2 || bytes.count == 8,
              bytes.dropFirst().allSatisfy({ $0 == 0 }) else { return nil }
        if bytes[0] == 0 { return .released }
        return ChromecastButton(rawValue: bytes[0]).map(Self.pressed)
    }
}

enum ChromecastIdentity {
    static let vendorID = 0x18D1
    static let productID = 0x9450
    static func matches(name: String?) -> Bool {
        name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "chromecast remote"
    }
    static func matches(pnpID: Data) -> Bool {
        let b = Array(pnpID)
        // This G9N9N reports source 1 on macOS (IOHID VendorIDSource=1),
        // while the reference Windows device identity uses source 2. Keep
        // both VID and PID exact and reject all other source values.
        return b.count == 7 && (b[0] == 1 || b[0] == 2) && (Int(b[1]) | Int(b[2]) << 8) == vendorID
            && (Int(b[3]) | Int(b[4]) << 8) == productID
    }
}

enum ChromecastVoiceMode: String, CaseIterable, Identifiable {
    case hold, toggle
    var id: String { rawValue }
    var displayName: String { self == .hold ? "按住说话" : "单击开始 / 再按结束" }
    var instruction: String {
        self == .hold ? "按住话筒键说话，松开结束" : "按一下话筒键后松手说话，再按一下结束"
    }
}

/// Logical recording outlives the physical HTT segment in toggle mode.
/// Exact stream close, delayed capture-mode open, and the one-shot host grant
/// follow SayAll's public hardware findings at bcf2da070149705dd873718c751039254974a259
/// (Testing/ChromecastVoicePitfalls.md, GPL-3.0-only). No private package is used.
final class ChromecastVoiceSession {
    enum Event: Equatable {
        case ready, started, continuing, resumed, stopped, settled, failed
        case microphoneRequested, ignored, rejected
    }
    enum Phase: Equatable { case idle, physical, opening, continuous, closing, blocked }
    private(set) var mode: ChromecastVoiceMode
    private(set) var phase: Phase = .idle
    private(set) var capabilities: ATVVCapabilities?
    private(set) var sessionID: UInt8?
    private(set) var lastStreamID: UInt8?
    private(set) var streaming = false
    private(set) var failureMessage = ""
    var isBusy: Bool { phase != .idle }
    var needsTick: Bool { phase != .idle && phase != .blocked }
    var isClosing: Bool { phase == .closing || phase == .blocked }
    private var accumulator = FrameAccumulator()
    private let decoder = IMAADPCMDecoder()
    private var pendingSync: (Int, Int)?
    private var startedAt: Double?
    private var commands: [Data] = []
    private var ownedIDs = Set<UInt8>()
    private var closedIDs = Set<UInt8>()
    private var openAt = 0.0
    private var openSentAt: Double?
    private var closeAckUntil = 0.0
    private var physicalCloseAckPending = false
    private var closingAt = 0.0
    private var closeConfirmed = false
    private var lastActivity = 0.0
    private var nextExtendAt = 0.0
    static let capabilitiesCommand = Data([0x0A, 1, 0, 0, 2, 3])

    init(mode: ChromecastVoiceMode = .hold) { self.mode = mode }

    func setMode(_ mode: ChromecastVoiceMode) {
        guard !isBusy else { return }
        self.mode = mode
    }
    func takeCommands() -> [Data] {
        let result = commands
        commands.removeAll()
        return result
    }
    private func close(_ id: UInt8) {
        if closedIDs.insert(id).inserted { commands.append(Data([0x0D, id])) }
    }
    private func resetAudio() {
        accumulator.reset(); decoder.reset(); pendingSync = nil
    }
    private func beginTransport(id: UInt8, now: Double, preserveSync: Bool = false) {
        let sync = preserveSync ? pendingSync : nil
        resetAudio(); pendingSync = sync
        sessionID = id; lastStreamID = id; streaming = true
        ownedIDs.insert(id); closedIDs.remove(id)
        nextExtendAt = now + 4
    }
    func control(_ data: Data, now: Double) -> Event {
        let b = Array(data)
        guard let opcode = b.first else { return .rejected }
        switch opcode {
        case 0x0B:
            guard !isBusy, b.count == 9, b[1] == 1, b[2] == 0, b[3] & 2 != 0,
                  b[4] == 3, let caps = ATVVCapabilities.parse(data),
                  (1...512).contains(Int(b[5]) << 8 | Int(b[6])), caps.sampleRate == 16_000
            else { return .rejected }
            capabilities = caps
            return .ready
        case 0x04:
            guard capabilities != nil, b.count == 4, b[2] == 2,
                  (b[1] == 3 && (1...128).contains(Int(b[3]))) || (b[1] == 0 && b[3] == 0)
            else { return .rejected }
            lastStreamID = b[3]
            if isClosing {
                ownedIDs.insert(b[3]); closedIDs.remove(b[3]); close(b[3])
                lastActivity = now
                return .ignored
            }
            if streaming && sessionID == b[3] { return .ignored }
            switch phase {
            case .idle:
                guard b[1] == 3 else { close(b[3]); return .rejected }
                ownedIDs = []; closedIDs = []; failureMessage = ""
                startedAt = now; phase = .physical
                beginTransport(id: b[3], now: now)
                return .started
            case .opening:
                if let sentAt = openSentAt, now - sentAt <= 1.5, !closedIDs.contains(b[3]) {
                    // Some G9N9N firmware labels a host-opened stream reason 3.
                    // Consume exactly one grant; it is not the second key press.
                    phase = .continuous; openSentAt = nil
                    beginTransport(id: b[3], now: now, preserveSync: true)
                    return .resumed
                }
                if closedIDs.contains(b[3]) { return .ignored }
                ownedIDs.insert(b[3]); stop(now: now)
                return .stopped
            case .continuous:
                guard b[1] == 3 else { close(b[3]); return .ignored }
                ownedIDs.insert(b[3]); stop(now: now)
                return .stopped
            case .physical:
                guard mode == .toggle, b[1] == 3 else { return .rejected }
                ownedIDs.insert(b[3]); stop(now: now)
                return .stopped
            case .closing, .blocked: return .ignored
            }
        case 0x08:
            // In negotiated HTT the physical AUDIO_START is authoritative.
            // START_SEARCH must not issue MIC_OPEN into a physical stream or
            // become a second gesture alongside that same AUDIO_START.
            return capabilities != nil && phase == .idle && b.count == 1 ? .microphoneRequested : .ignored
        case 0x00:
            guard b.count == 2, b[1] == 0 || b[1] == 2 else { return .rejected }
            if isClosing {
                closeConfirmed = true; lastActivity = now
                if phase == .blocked { phase = .closing; closingAt = now }
                return .ignored
            }
            if phase == .opening {
                physicalCloseAckPending = false
                return .ignored
            }
            if phase == .continuous, physicalCloseAckPending, now <= closeAckUntil {
                physicalCloseAckPending = false
                return .ignored
            }
            guard streaming else { return .ignored }
            if mode == .toggle, phase == .physical, b[1] == 2, let id = sessionID {
                close(id) // Required before persistent MIC_OPEN on real G9N9N.
                streaming = false; sessionID = nil; resetAudio()
                phase = .opening; openAt = now + 0.25; openSentAt = nil
                physicalCloseAckPending = true; closeAckUntil = now + 1.75
                return .continuing
            }
            stop(now: now, remoteStopped: true)
            return .stopped
        case 0x0A:
            if isClosing { return .ignored }
            guard streaming || phase == .opening, b.count == 7, b[6] <= 88 else { return .rejected }
            pendingSync = (Int(Int16(bitPattern: UInt16(b[4]) << 8 | UInt16(b[5]))), Int(b[6]))
            accumulator.reset()
            return .ignored
        case 0x0C:
            guard b.count == 3 else { return .rejected }
            stop(now: now); phase = .blocked
            failureMessage = "遥控器拒绝持续开麦，已停止；请断开后重新连接"
            return .failed
        default: return .ignored
        }
    }
    func audio(_ data: Data, gainDB: Double, now: Double? = nil) -> [Int16] {
        if isClosing, !data.isEmpty, let now { lastActivity = now }
        guard streaming, let capabilities, (1...512).contains(data.count) else { return [] }
        return accumulator.append(data, frameSize: capabilities.frameSize).flatMap { frame in
            if let sync = pendingSync {
                decoder.reset(predictor: sync.0, stepIndex: sync.1)
                pendingSync = nil
            }
            return PCMPostprocessor.process(decoder.decode(frame), gainDB: gainDB)
        }
    }
    func hasTimedOut(now: Double) -> Bool { startedAt.map { now - $0 >= 60 } ?? false }
    func stop(now: Double = 0, remoteStopped: Bool = false) {
        guard isBusy else { return }
        guard phase != .closing else { return }
        let alreadyClosed = phase == .opening && openSentAt == nil && !physicalCloseAckPending
        if phase == .blocked { closedIDs = [] }
        for id in ownedIDs.sorted() { close(id) }
        if phase == .opening, openSentAt != nil { close(0) }
        streaming = false; startedAt = nil; sessionID = nil
        resetAudio(); openSentAt = nil
        phase = .closing; closingAt = now; lastActivity = now
        closeConfirmed = remoteStopped || alreadyClosed
    }
    func tick(now: Double) -> Event {
        if hasTimedOut(now: now) { stop(now: now); return .stopped }
        if phase == .opening {
            if let sentAt = openSentAt, now - sentAt >= 1.5 {
                stop(now: now); phase = .blocked
                failureMessage = "持续收音未确认，已停止；请断开后重新连接"
                return .failed
            }
            if openSentAt == nil, now >= openAt {
                resetAudio()
                commands.append(Data([0x0C, 0x01]))
                openSentAt = now
            }
        }
        if phase == .continuous, let id = sessionID, now >= nextExtendAt {
            commands.append(Data([0x0E, id])); nextExtendAt = now + 4
        }
        if phase == .closing {
            if closeConfirmed, now - lastActivity >= 0.3 {
                phase = .idle; ownedIDs = []; closedIDs = []
                physicalCloseAckPending = false
                return .settled
            }
            if now - closingAt >= 3 {
                phase = .blocked
                failureMessage = "遥控器关麦未确认；请重试停止或断开连接"
                return .failed
            }
        }
        return .ignored
    }
}
