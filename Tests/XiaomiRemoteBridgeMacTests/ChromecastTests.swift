import Foundation
import CoreGraphics
import IOKit.hidsystem
import Testing
@testable import XiaomiRemoteBridgeMac

@Suite("Google remote protocol and gestures")
struct ChromecastTests {
    let caps = Data([0x0B, 1, 0, 2, 3, 0, 120, 0, 0])
    @Test func toggleReleaseClosesPhysicalStreamBeforePersistentOpen() {
        let s = ChromecastVoiceSession(mode: .toggle)
        #expect(s.control(caps, now: 0) == .ready)
        #expect(s.control(Data([4, 3, 2, 42]), now: 0) == .started)
        #expect(s.control(Data([0, 2]), now: 0.1) == .continuing)
        #expect(!s.streaming && s.isBusy)
        #expect(s.takeCommands() == [Data([0x0D, 42])])
        #expect(s.tick(now: 0.3) == .ignored)
        #expect(s.takeCommands().isEmpty)
        #expect(s.tick(now: 0.36) == .ignored)
        #expect(s.takeCommands() == [Data([0x0C, 1])])
        #expect(s.control(Data([0, 0]), now: 0.37) == .ignored)
        #expect(s.control(Data([4, 3, 2, 43]), now: 0.4) == .resumed)
        #expect(s.streaming && s.phase == .continuous)
        #expect(s.audio(Data(repeating: 0x11, count: 120), gainDB: 0).count == 240)
        #expect(s.control(Data([4, 3, 2, 43]), now: 0.5) == .ignored)
        #expect(s.tick(now: 4.5) == .ignored)
        #expect(s.takeCommands() == [Data([0x0E, 43])])
        #expect(s.control(Data([4, 3, 2, 44]), now: 5) == .stopped)
        #expect(s.takeCommands() == [Data([0x0D, 43]), Data([0x0D, 44])])
        #expect(!s.streaming)
        #expect(s.control(Data([0, 2]), now: 5.1) == .ignored)
        #expect(s.tick(now: 5.41) == .settled)
        #expect(!s.isBusy)
        #expect(s.control(Data([4, 3, 2, 45]), now: 6) == .started)
    }
    @Test func toggleAlsoAcceptsStandardHostRequestedStreamZero() {
        let s = ChromecastVoiceSession(mode: .toggle)
        _ = s.control(caps, now: 0)
        _ = s.control(Data([4, 3, 2, 1]), now: 0)
        _ = s.control(Data([0, 2]), now: 0.1)
        _ = s.takeCommands(); _ = s.tick(now: 0.4); _ = s.takeCommands()
        #expect(s.control(Data([4, 0, 2, 0]), now: 0.5) == .resumed)
        #expect(s.sessionID == 0)
        #expect(s.control(Data([0, 0]), now: 0.6) == .ignored) // late physical close ACK
        #expect(s.streaming)
        s.stop(now: 2)
        #expect(s.takeCommands() == [Data([0x0D, 0])])
        #expect(s.audio(Data(repeating: 0x11, count: 120), gainDB: 0).isEmpty)
    }
    @Test func toggleHasExactlyOneHostKeyDownAndOneUpAcrossSegments() {
        let s = ChromecastVoiceSession(mode: .toggle)
        var hold = VoiceTriggerHold()
        var posted: [Bool] = []
        func apply(_ event: ChromecastVoiceSession.Event) {
            if event == .started { _ = hold.begin(.rightCommand) { _, down in posted.append(down); return true } }
            if event == .stopped { _ = hold.release { _, down in posted.append(down); return true } }
        }
        _ = s.control(caps, now: 0)
        apply(s.control(Data([4, 3, 2, 10]), now: 0))
        apply(s.control(Data([8]), now: 0.05))
        apply(s.control(Data([0, 2]), now: 0.1))
        #expect(hold.isHeld && posted == [true])
        _ = s.tick(now: 0.4)
        apply(s.control(Data([4, 3, 2, 11]), now: 0.5))
        apply(s.control(Data([4, 3, 2, 11]), now: 0.6))
        #expect(hold.isHeld && posted == [true])
        apply(s.control(Data([4, 3, 2, 12]), now: 2))
        apply(s.control(Data([0, 2]), now: 2.1))
        #expect(!hold.isHeld && posted == [true, false])
    }
    @Test func closingFencesLateStartsAudioAndSearchNotifications() {
        let s = ChromecastVoiceSession(mode: .toggle)
        _ = s.control(caps, now: 0)
        _ = s.control(Data([4, 3, 2, 20]), now: 0)
        s.stop(now: 1); _ = s.takeCommands()
        #expect(s.control(Data([4, 3, 2, 21]), now: 1.05) == .ignored)
        #expect(s.takeCommands() == [Data([0x0D, 21])])
        #expect(s.control(Data([8]), now: 1.1) == .ignored)
        #expect(s.control(Data([0, 2]), now: 1.2) == .ignored)
        #expect(s.audio(Data([0x11]), gainDB: 0, now: 1.4).isEmpty)
        #expect(s.tick(now: 1.6) == .ignored)
        #expect(s.tick(now: 1.71) == .settled)
        #expect(s.takeCommands().isEmpty)
    }
    @Test func persistentOpenTimeoutFailsClosedWithoutReopeningOrKeepalive() {
        let s = ChromecastVoiceSession(mode: .toggle)
        _ = s.control(caps, now: 0)
        _ = s.control(Data([4, 3, 2, 30]), now: 0)
        _ = s.control(Data([0, 2]), now: 0.1); _ = s.takeCommands()
        _ = s.tick(now: 0.4); _ = s.takeCommands()
        #expect(s.tick(now: 1.91) == .failed)
        #expect(s.phase == .blocked && !s.streaming)
        #expect(!s.failureMessage.isEmpty)
        #expect(s.takeCommands() == [Data([0x0D, 0])])
        #expect(s.tick(now: 20) == .ignored)
        #expect(s.takeCommands().isEmpty)
        #expect(s.control(Data([4, 3, 2, 31]), now: 21) == .ignored)
        #expect(s.takeCommands() == [Data([0x0D, 31])])
        #expect(s.control(Data([0, 0]), now: 21.1) == .ignored)
        #expect(s.tick(now: 21.41) == .settled)
    }
    @Test func stopBeforeDelayedOpenCancelsItAndRepeatedStopIsIdempotent() {
        let s = ChromecastVoiceSession(mode: .toggle)
        _ = s.control(caps, now: 0)
        _ = s.control(Data([4, 3, 2, 40]), now: 0)
        _ = s.control(Data([0, 2]), now: 0.1); _ = s.takeCommands()
        _ = s.control(Data([0, 0]), now: 0.15)
        s.stop(now: 0.2)
        s.stop(now: 0.25)
        #expect(s.tick(now: 0.51) == .settled)
        #expect(s.takeCommands().isEmpty)
        #expect(s.tick(now: 2) == .ignored)
    }
    @Test func toggleLimitCoversWholeLogicalRecordingAndNeverExtendsAfterStop() {
        let s = ChromecastVoiceSession(mode: .toggle)
        _ = s.control(caps, now: 0)
        _ = s.control(Data([4, 3, 2, 50]), now: 0)
        _ = s.control(Data([0, 2]), now: 0.1); _ = s.takeCommands()
        _ = s.tick(now: 0.4); _ = s.takeCommands()
        _ = s.control(Data([4, 3, 2, 51]), now: 0.5)
        #expect(!s.hasTimedOut(now: 59.9))
        #expect(s.hasTimedOut(now: 60))
        #expect(s.tick(now: 60) == .stopped)
        #expect(s.takeCommands() == [Data([0x0D, 51])])
        #expect(s.tick(now: 61) == .ignored)
        #expect(s.takeCommands().isEmpty)
    }
    @Test func holdModeNeverOpensPersistentAudioAndRearmsAfterCleanStop() {
        let s = ChromecastVoiceSession()
        _ = s.control(caps, now: 0)
        #expect(s.mode == .hold)
        _ = s.control(Data([4, 3, 2, 60]), now: 0)
        s.setMode(.toggle)
        #expect(s.mode == .hold)
        #expect(s.control(Data([0, 2]), now: 1) == .stopped)
        #expect(s.takeCommands() == [Data([0x0D, 60])])
        #expect(s.tick(now: 1.31) == .settled)
        #expect(s.takeCommands().isEmpty)
        s.setMode(.toggle)
        #expect(s.mode == .toggle)
    }
    @Test func pendingHostSyncSurvivesTransportStartAndDecoderReset() {
        let s = ChromecastVoiceSession(mode: .toggle)
        _ = s.control(caps, now: 0)
        _ = s.control(Data([4, 3, 2, 70]), now: 0)
        _ = s.control(Data([0, 2]), now: 0.1)
        _ = s.tick(now: 0.4)
        #expect(s.control(Data([10, 2, 0, 0, 0xFF, 0x9C, 0]), now: 0.41) == .ignored)
        #expect(s.control(Data([4, 3, 2, 71]), now: 0.45) == .resumed)
        #expect(s.audio(Data(repeating: 0, count: 120), gainDB: 0).first == -100)
    }
    @Test func rightCommandCarriesPhysicalSideAndReleasesWithNoFlags() {
        var events: [(CGKeyCode, Bool, CGEventFlags)] = []
        let post: KeyboardInjector.VoiceEventPoster = { code, down, flags in
            events.append((code, down, flags)); return true
        }
        #expect(KeyboardInjector.sendVoiceTrigger(.rightCommand, isPressed: true,
                                                  accessibilityTrusted: { true }, eventPoster: post))
        #expect(KeyboardInjector.sendVoiceTrigger(.rightCommand, isPressed: false,
                                                  accessibilityTrusted: { true }, eventPoster: post))
        #expect(events.count == 2)
        #expect(events[0].0 == 54 && events[0].1)
        #expect(events[0].2.contains(.maskCommand))
        #expect(events[0].2.contains(CGEventFlags(rawValue: UInt64(NX_DEVICERCMDKEYMASK))))
        #expect(!events[0].2.contains(CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))))
        #expect(events[1].0 == 54 && !events[1].1 && events[1].2.isEmpty)
        // Construct the actual CGEvents without posting anything to the desktop.
        let down = KeyboardInjector.makeKeyStateEvent(code: events[0].0, isDown: events[0].1, flags: events[0].2)
        let up = KeyboardInjector.makeKeyStateEvent(code: events[1].0, isDown: events[1].1, flags: events[1].2)
        #expect(down != nil && up != nil)
        #expect(down?.type == .flagsChanged)
        #expect(up?.type == .flagsChanged)
        #expect(down?.getIntegerValueField(.keyboardEventKeycode) == 54)
        #expect(up?.getIntegerValueField(.keyboardEventKeycode) == 54)
        #expect(down?.flags == events[0].2)
        #expect(up?.flags.isEmpty == true)
        #expect(down?.getIntegerValueField(.eventSourceUserData) == KeyboardInjector.syntheticEventMarker)
        #expect(up?.getIntegerValueField(.eventSourceUserData) == KeyboardInjector.syntheticEventMarker)
    }
    @Test func permissionDenialNeverPostsAndAudioOnlyNeedsNoKey() {
        var posts = 0
        let post: KeyboardInjector.VoiceEventPoster = { _, _, _ in posts += 1; return true }
        #expect(!KeyboardInjector.sendVoiceTrigger(.rightCommand, isPressed: true,
                                                   accessibilityTrusted: { false }, eventPoster: post))
        #expect(!KeyboardInjector.sendVoiceTrigger(.rightCommand, isPressed: false,
                                                   accessibilityTrusted: { false }, eventPoster: post))
        #expect(KeyboardInjector.sendVoiceTrigger(.audioOnly, isPressed: true,
                                                  accessibilityTrusted: { false }, eventPoster: post))
        #expect(posts == 0)
    }
    @Test func voiceHoldKeepsOriginalKeyAcrossFailedReleaseAndRecovery() {
        let other = VoiceTrigger.shortcut(KeyChord(keyCode: 49, keyLabel: "Space", modifiers: [.control, .option]))
        var hold = VoiceTriggerHold()
        var events: [Bool] = []
        #expect(hold.begin(.rightCommand) { _, down in events.append(down); return true })
        #expect(hold.begin(.rightCommand) { _, _ in events.append(true); return true })
        #expect(events == [true]) // duplicate start cannot post a second down
        #expect(!hold.release { _, _ in false })
        #expect(hold.held == .rightCommand)
        #expect(!hold.begin(other) { _, _ in events.append(true); return true })
        #expect(hold.release { key, down in
            #expect(key == .rightCommand)
            events.append(down); return true
        })
        #expect(!hold.isHeld)
        #expect(hold.release { _, _ in events.append(false); return true })
        #expect(events == [true, false]) // duplicate stop cannot post a second up
    }
    @Test func failedPressAndAudioOnlyNeverLeaveAKeyHeld() {
        var hold = VoiceTriggerHold()
        #expect(!hold.begin(.rightCommand) { _, _ in false })
        #expect(!hold.isHeld)
        var posts = 0
        #expect(hold.release { _, _ in posts += 1; return true })
        #expect(hold.begin(.audioOnly) { _, _ in posts += 1; return true })
        #expect(hold.release { _, _ in posts += 1; return true })
        #expect(posts == 0 && !hold.isHeld)
    }
    @Test func voicePreferencesMigrateAndRespectExplicitAudioOnly() {
        let suite = "RemoteMicVoiceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(VoiceTrigger.load(from: defaults) == .rightCommand)
        let chord = KeyChord(keyCode: 49, keyLabel: "Space", modifiers: [.control, .option])
        defaults.set(try? JSONEncoder().encode(chord), forKey: "google.voiceShortcut")
        #expect(VoiceTrigger.load(from: defaults) == .shortcut(chord))
        VoiceTrigger.audioOnly.save(to: defaults)
        #expect(VoiceTrigger.load(from: defaults) == .audioOnly)
        VoiceTrigger.rightCommand.save(to: defaults)
        #expect(VoiceTrigger.load(from: defaults) == .rightCommand)
        VoiceTrigger.shortcut(chord).save(to: defaults)
        #expect(VoiceTrigger.load(from: defaults) == .shortcut(chord))
        defaults.set(Data([0xFF]), forKey: "google.voiceTrigger")
        #expect(VoiceTrigger.load(from: defaults) == .shortcut(chord))
        defaults.removeObject(forKey: "google.voiceShortcut")
        #expect(VoiceTrigger.load(from: defaults) == .rightCommand)
    }
    @Test func recordedVoiceChordsKeepTheirExistingKeyAndModifiers() {
        let chord = KeyChord(keyCode: 49, keyLabel: "Space", modifiers: [.control, .option])
        var events: [(CGKeyCode, Bool, CGEventFlags)] = []
        for down in [true, false] {
            #expect(KeyboardInjector.sendVoiceTrigger(.shortcut(chord), isPressed: down,
                                                       accessibilityTrusted: { true }, eventPoster: { code, pressed, flags in
                events.append((code, pressed, flags)); return true
            }))
        }
        #expect(events.count == 2)
        #expect(events[0].0 == 49 && events[0].1)
        #expect(events[1].0 == 49 && !events[1].1)
        #expect(events.allSatisfy { $0.2 == [.maskControl, .maskAlternate] })
    }
    @Test func exactDeviceIdentity() {
        #expect(ChromecastIdentity.matches(name: " Chromecast Remote "))
        #expect(!ChromecastIdentity.matches(name: "Fake Chromecast Remote"))
        #expect(!ChromecastIdentity.matches(name: nil))
        #expect(ChromecastIdentity.matches(pnpID: Data([2, 0xD1, 0x18, 0x50, 0x94, 0x10, 1])))
        #expect(ChromecastIdentity.matches(pnpID: Data([1, 0xD1, 0x18, 0x50, 0x94, 0x10, 1])))
        #expect(!ChromecastIdentity.matches(pnpID: Data([0, 0xD1, 0x18, 0x50, 0x94, 0x10, 1])))
        #expect(!ChromecastIdentity.matches(pnpID: Data([3, 0xD1, 0x18, 0x50, 0x94, 0x10, 1])))
        #expect(!ChromecastIdentity.matches(pnpID: Data([1, 0x17, 0x27, 0x50, 0x94, 0x10, 1])))
        #expect(!ChromecastIdentity.matches(pnpID: Data([2, 0x17, 0x27, 0x50, 0x94, 0x10, 1])))
        #expect(!ChromecastIdentity.matches(pnpID: Data([2, 0xD1, 0x18])))
    }
    @Test func allFourteenButtonsAndRelease() {
        #expect(ChromecastButton.allCases.count == 14)
        for button in ChromecastButton.allCases {
            #expect(ChromecastReport.parse(reportID: 1, data: Data([button.rawValue] + Array(repeating: 0, count: 7))) == .pressed(button))
            #expect(ChromecastReport.parse(reportID: 1, data: Data([button.rawValue, 0])) == .pressed(button))
            #expect(ChromecastReport.parse(reportID: 1, data: Data([1, button.rawValue, 0])) == .pressed(button))
        }
        #expect(ChromecastReport.parse(reportID: 1, data: Data([0, 0])) == .released)
        #expect(ChromecastReport.parse(reportID: 1, data: Data([1, 0, 0])) == .released)
        #expect(ChromecastReport.parse(reportID: 2, data: Data([7, 0])) == nil)
        #expect(ChromecastReport.parse(reportID: 1, data: Data([2, 7, 0])) == nil)
        #expect(ChromecastReport.parse(reportID: 1, data: Data([7, 3])) == nil)
        #expect(ChromecastReport.parse(reportID: 1, data: Data(repeating: 0, count: 8)) == .released)
        #expect(ChromecastReport.parse(reportID: 1, data: Data([1, 7, 0, 0, 0, 0, 0, 0, 0])) == .pressed(.ok))
        #expect(ChromecastReport.parse(reportID: 1, data: Data([8, 0, 0, 0, 0, 0, 0, 0])) == .pressed(.mute))
        #expect(ChromecastReport.parse(reportID: 1, data: Data([7, 1, 0, 0, 0, 0, 0, 0])) == nil)
        #expect(ChromecastReport.parse(reportID: 1, data: Data([2, 0, 0, 0, 0, 0, 0, 0])) == nil)
        #expect(ChromecastReport.parse(reportID: 1, data: Data([7])) == nil)
    }
    @Test func voiceNeedsNegotiationAndExplicitStart() {
        let session = ChromecastVoiceSession()
        #expect(session.audio(Data(repeating: 0x11, count: 120), gainDB: 0).isEmpty)
        #expect(session.control(Data([4, 3, 2, 1]), now: 0) == .rejected)
        #expect(session.control(caps, now: 0) == .ready)
        #expect(session.control(Data([8]), now: 0) == .microphoneRequested)
        #expect(session.control(Data([4, 3, 2, 1]), now: 0) == .started)
        #expect(session.audio(Data(repeating: 0x11, count: 120), gainDB: 0).count == 240)
        #expect(session.control(Data([0, 2]), now: 1) == .stopped)
        #expect(session.audio(Data(repeating: 0x11, count: 120), gainDB: 0).isEmpty)
        #expect(!session.streaming)
    }
    @Test func rejectsUnknownAndOversizedVoiceFormats() {
        let session = ChromecastVoiceSession()
        #expect(session.control(Data([0x0B, 1, 0, 1, 3, 0, 120, 0, 0]), now: 0) == .rejected)
        #expect(session.control(Data([0x0B, 1, 0, 2, 3, 2, 1, 0, 0]), now: 0) == .rejected)
        #expect(session.control(Data([0x0B, 1, 0, 2, 3, 0, 0, 0, 0]), now: 0) == .rejected)
        #expect(session.control(caps, now: 0) == .ready)
        #expect(session.control(Data([4, 3, 1, 1]), now: 0) == .rejected)
        #expect(session.control(Data([4, 0, 2, 0]), now: 0) == .rejected) // toggle is not advertised
    }
    @Test func duplicateStartDoesNotResetDecoderOrPendingFrame() {
        let session = ChromecastVoiceSession()
        _ = session.control(caps, now: 0)
        _ = session.control(Data([4, 3, 2, 1]), now: 0)
        #expect(session.audio(Data(repeating: 0x11, count: 60), gainDB: 0).isEmpty)
        #expect(session.control(Data([4, 3, 2, 1]), now: 0.1) == .ignored)
        #expect(session.audio(Data(repeating: 0x11, count: 60), gainDB: 0).count == 240)
        #expect(!session.hasTimedOut(now: 59.9))
        #expect(session.hasTimedOut(now: 60))
    }
    @Test func syncAppliesOnceAtFrameBoundary() {
        let session = ChromecastVoiceSession()
        _ = session.control(caps, now: 0)
        _ = session.control(Data([4, 3, 2, 1]), now: 0)
        _ = session.control(Data([10, 0, 0, 0, 0xFF, 0x9C, 0]), now: 0)
        let samples = session.audio(Data(repeating: 0, count: 120), gainDB: 0)
        #expect(samples.first == -100)
        session.stop()
        #expect(session.sessionID == nil)
        #expect(session.audio(Data(repeating: 0, count: 120), gainDB: 0).isEmpty)
    }
    @Test func immediateSingleDoesNotFireOnReleaseOrRepeat() {
        var recognizer = RemoteGestureRecognizer()
        let bindings = GestureBindings(single: .preset(.returnKey))
        #expect(recognizer.down(now: 0, bindings: bindings) == [.single])
        #expect(recognizer.down(now: 0.2, bindings: bindings).isEmpty)
        #expect(recognizer.up(now: 0.9, bindings: bindings).isEmpty)
        #expect(!recognizer.hasPendingWork)
    }
    @Test func doubleSuppressesSingleAndLongSuppressesClick() {
        var recognizer = RemoteGestureRecognizer()
        let bindings = GestureBindings(single: .preset(.returnKey), double: .preset(.escape), long: .preset(.contextMenu))
        #expect(recognizer.down(now: 0, bindings: bindings).isEmpty)
        #expect(recognizer.up(now: 0.1, bindings: bindings).isEmpty)
        #expect(recognizer.down(now: 0.2, bindings: bindings).isEmpty)
        #expect(recognizer.up(now: 0.3, bindings: bindings) == [.double])
        #expect(recognizer.tick(now: 1, bindings: bindings).isEmpty)
        _ = recognizer.down(now: 2, bindings: bindings)
        #expect(recognizer.tick(now: 2.7, bindings: bindings) == [.long])
        #expect(recognizer.up(now: 3, bindings: bindings).isEmpty)
    }
    @Test func pendingSingleAndDisconnectBoundary() {
        var recognizer = RemoteGestureRecognizer()
        let bindings = GestureBindings(single: .preset(.returnKey), double: .preset(.escape))
        _ = recognizer.down(now: 0, bindings: bindings)
        _ = recognizer.up(now: 0.1, bindings: bindings)
        #expect(recognizer.tick(now: 0.41, bindings: bindings) == [.single])
        #expect(recognizer.tick(now: 0.5, bindings: bindings).isEmpty)
        _ = recognizer.down(now: 1, bindings: bindings)
        recognizer = RemoteGestureRecognizer() // a retired connection's release is ignored
        #expect(recognizer.up(now: 2, bindings: bindings).isEmpty)
    }
    @Test func firstSingleThenSecondLongIsNotDouble() {
        var recognizer = RemoteGestureRecognizer()
        let bindings = GestureBindings(single: .preset(.returnKey), double: .preset(.escape), long: .preset(.contextMenu))
        _ = recognizer.down(now: 0, bindings: bindings)
        _ = recognizer.up(now: 0.1, bindings: bindings)
        _ = recognizer.down(now: 0.2, bindings: bindings)
        #expect(recognizer.tick(now: 0.9, bindings: bindings) == [.single, .long])
        #expect(recognizer.up(now: 1, bindings: bindings).isEmpty)
    }
}
