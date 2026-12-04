// SPDX-License-Identifier: GPL-3.0-only
// Right Command key code/side flags and empty release flags adapted from
// HD838A/remote-mic-app (SayAll), commit bcf2da070149705dd873718c751039254974a259,
// Sources/RemoteMic/VoiceKeyMode.swift and KeyboardInjector.swift (GPL-3.0-only).
import Foundation

/// A dedicated modifier is distinct from an ordinary recorded key chord.
enum VoiceTrigger: Codable, Hashable {
    case rightCommand
    case shortcut(KeyChord)
    case audioOnly

    var displayName: String {
        switch self {
        case .rightCommand: return "右 ⌘（微信输入法）"
        case let .shortcut(chord): return "自定义：\(chord.displayName)"
        case .audioOnly: return "仅转发音频"
        }
    }

    var isValid: Bool {
        if case let .shortcut(chord) = self { return chord.isValid }
        return true
    }

    static func load(from defaults: UserDefaults) -> Self {
        if let data = defaults.data(forKey: "google.voiceTrigger"),
           let saved = try? JSONDecoder().decode(Self.self, from: data), saved.isValid {
            return saved
        }
        // Preserve a previously recorded ordinary shortcut during the upgrade.
        if let data = defaults.data(forKey: "google.voiceShortcut"),
           let chord = try? JSONDecoder().decode(KeyChord.self, from: data), chord.isValid {
            return .shortcut(chord)
        }
        return .rightCommand
    }

    func save(to defaults: UserDefaults) {
        guard isValid, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: "google.voiceTrigger")
    }
}

/// Retain the exact key that was successfully pressed until its release is
/// delivered. A failed release must block a different trigger from replacing it.
struct VoiceTriggerHold {
    private(set) var held: VoiceTrigger?
    var isHeld: Bool { held != nil }

    @discardableResult
    mutating func begin(_ trigger: VoiceTrigger, using deliver: (VoiceTrigger, Bool) -> Bool) -> Bool {
        guard trigger.isValid else { return false }
        if let held { return held == trigger }
        if trigger == .audioOnly { return true }
        guard deliver(trigger, true) else { return false }
        held = trigger
        return true
    }

    @discardableResult
    mutating func release(using deliver: (VoiceTrigger, Bool) -> Bool) -> Bool {
        guard let held else { return true }
        guard deliver(held, false) else { return false }
        self.held = nil
        return true
    }
}
