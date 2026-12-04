// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Combine
import CoreBluetooth
import Foundation

struct GoogleRemoteCandidate: Identifiable {
    let id: UUID
    let name: String
}

/// Experimental CoreBluetooth + IOHID backend. Every peripheral delegate is
/// scoped to one attempt. Retired connection callbacks cannot revive a stream.
final class ChromecastBridge: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published private(set) var status = "尚未扫描"
    @Published private(set) var voiceStatus = "等待语音连接"
    @Published private(set) var hidStatus = "按键映射未启用"
    @Published private(set) var lastButton = "尚未收到按键"
    @Published private(set) var candidates: [GoogleRemoteCandidate] = []
    @Published private(set) var connectedID: UUID?
    @Published private(set) var isStreaming = false
    @Published private(set) var sampleCount = 0
    @Published private(set) var peak = 0
    @Published private(set) var audioHealth = BlackHoleAudioHealth.unchecked
    @Published private(set) var lastAudioRepair = ""
    @Published var autoRepairAudio: Bool {
        didSet { defaults.set(autoRepairAudio, forKey: "google.autoRepairBlackHole") }
    }
    @Published var selectedID: UUID?
    @Published var outputUID: String {
        didSet {
            defaults.set(outputUID, forKey: "google.outputUID")
            audioHealth = .unchecked; lastAudioRepair = ""
        }
    }
    @Published var mappingEnabled: Bool { didSet { defaults.set(mappingEnabled, forKey: "google.mappingEnabled"); resetGestures(); updateHID() } }
    @Published private(set) var bindings: [String: GestureBindings]
    @Published private(set) var voiceTrigger: VoiceTrigger
    @Published private(set) var voiceReleasePending = false
    @Published private(set) var voiceStopping = false
    @Published private(set) var voiceMode: ChromecastVoiceMode
    var onStatus: ((String) -> Void)?
    var onVoice: ((Bool) -> Void)?
    private let defaults: UserDefaults
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var proxy: GooglePeripheralDelegate?
    private var epoch: UInt64 = 0
    private var running = false
    private var tx: CBCharacteristic?
    private var pnpConfirmed = false
    private var notified = Set<CBUUID>()
    private var capsRequested = false
    private var phase = "idle"
    private var timeout: DispatchWorkItem?
    private var scanTimeout: DispatchWorkItem?
    private var session = ChromecastVoiceSession()
    private let output = VirtualAudioOutput()
    private let audioGuard = BlackHoleAudioGuard()
    private var nextAudioHealthCheck = 0.0
    private let hid = ChromecastHIDMonitor()
    private var timer: Timer?
    private var recognizers: [ChromecastButton: RemoteGestureRecognizer] = [:]
    private var heldButton: ChromecastButton?
    private var voiceHold = VoiceTriggerHold()
    private var releaseAttempts = 0
    private var nextReleaseRetryAt = 0.0
    private var lastAudioAt: Double?
    private var decodedTotal = 0
    private var decodedPeak = 0
    private var lastMeterUpdate = 0.0
    private let serviceID = CBUUID(string: ATVVProtocol.serviceUUID)
    private let txID = CBUUID(string: ATVVProtocol.transmitUUID)
    private let audioID = CBUUID(string: ATVVProtocol.audioUUID)
    private let controlID = CBUUID(string: ATVVProtocol.controlUUID)
    private let informationID = CBUUID(string: "180A")
    private let pnpID = CBUUID(string: "2A50")
    var canConnect: Bool { selectedID != nil && phase == "idle" }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        outputUID = defaults.string(forKey: "google.outputUID") ?? ""
        autoRepairAudio = defaults.object(forKey: "google.autoRepairBlackHole") as? Bool ?? true
        mappingEnabled = defaults.bool(forKey: "google.mappingEnabled")
        bindings = (defaults.data(forKey: "google.bindings").flatMap {
            try? JSONDecoder().decode([String: GestureBindings].self, from: $0)
        }) ?? [:]
        voiceTrigger = VoiceTrigger.load(from: defaults)
        let restoredMode = ChromecastVoiceMode(rawValue: defaults.string(forKey: "google.voiceMode") ?? "") ?? .hold
        voiceMode = restoredMode
        session = ChromecastVoiceSession(mode: restoredMode)
        super.init()
        hid.onStatus = { [weak self] in self?.hidStatus = $0 }
        hid.onReport = { [weak self] in self?.handleReport($0) }
        hid.onInvalidate = { [weak self] in self?.resetGestures() }
    }
    func binding(for button: ChromecastButton) -> GestureBindings {
        bindings[String(button.rawValue)] ?? GestureBindings(single: .preset(button.defaultAction))
    }
    func setBinding(_ binding: ButtonBinding, for button: ChromecastButton, gesture: RemoteGesture) {
        guard !isStreaming else { return }
        resetGestures()
        var values = self.binding(for: button)
        values[gesture] = binding
        bindings[String(button.rawValue)] = values
        defaults.set(try? JSONEncoder().encode(bindings), forKey: "google.bindings")
    }
    func setVoiceTrigger(_ trigger: VoiceTrigger) {
        guard !session.isBusy, !isStreaming, !voiceHold.isHeld, trigger.isValid else { return }
        voiceTrigger = trigger
        trigger.save(to: defaults)
    }
    func setVoiceShortcut(_ chord: KeyChord?) {
        setVoiceTrigger(chord.map(VoiceTrigger.shortcut) ?? .audioOnly)
    }
    func setVoiceMode(_ mode: ChromecastVoiceMode) {
        guard !session.isBusy, !isStreaming, !voiceHold.isHeld else { return }
        session.setMode(mode)
        voiceMode = mode
        defaults.set(mode.rawValue, forKey: "google.voiceMode")
        if connectedID != nil { voiceStatus = "\(mode.instruction) · 最长 60 秒" }
    }
    @discardableResult
    func checkAudioHealth(repair: Bool? = nil) -> BlackHoleAudioHealth {
        let report = audioGuard.check(deviceUID: outputUID, repair: repair ?? autoRepairAudio)
        if report != audioHealth {
            AppLogger.shared.write("GOOGLE AUDIO GUARD state=\(report.state.rawValue) repairs=\(report.repairs)")
            audioHealth = report
        }
        if report.state == .repaired { lastAudioRepair = report.message }
        nextAudioHealthCheck = ProcessInfo.processInfo.systemUptime + 1
        return report
    }
    func start() {
        guard !running else { return }
        running = true
        central = CBCentralManager(delegate: self, queue: .main)
    }
    func stop() {
        running = false
        scanTimeout?.cancel(); scanTimeout = nil
        central?.stopScan()
        detach()
        central?.delegate = nil; central = nil
        hid.stop(); hidStatus = "按键映射已停止"
        peripherals.removeAll(); candidates = []; selectedID = nil
        setStatus("Google 桥接已停止")
    }
    func scan() {
        guard running, let central, central.state == .poweredOn else { return }
        candidates = []
        peripherals = [:]
        for candidate in central.retrieveConnectedPeripherals(withServices: [serviceID]) {
            add(candidate)
        }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        setStatus("正在查找 Chromecast Remote；请按一下遥控器唤醒")
        scanTimeout?.cancel()
        let scanEpoch = epoch
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.running, self.epoch == scanEpoch else { return }
            self.central?.stopScan()
            if self.peripheral == nil {
                self.setStatus(self.candidates.isEmpty ? "未发现 Chromecast Remote；请先在系统蓝牙设置中配对" : "请选择设备并连接")
            }
        }
        scanTimeout = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: task)
    }
    func connectSelected() {
        guard running, phase == "idle", let id = selectedID, let candidate = peripherals[id], let central else { return }
        detach()
        scanTimeout?.cancel(); central.stopScan()
        peripheral = candidate
        proxy = GooglePeripheralDelegate(owner: self, epoch: epoch)
        candidate.delegate = proxy
        phase = "connecting"
        setStatus("正在连接所选 Google 遥控器")
        central.connect(candidate)
        armTimeout(seconds: 15, message: "连接或初始化超时；请唤醒遥控器后重试")
    }
    func disconnect() { detach(); setStatus("已断开，可重新扫描并选择设备") }
    func stopVoice() {
        session.stop(now: ProcessInfo.processInfo.systemUptime)
        flushVoiceCommands()
        endVoice()
    }
    private func detach() {
        timeout?.cancel(); timeout = nil
        stopVoice()
        hid.stop(); hidStatus = "按键映射未启用"
        if let peripheral {
            peripheral.delegate = nil
            central?.cancelPeripheralConnection(peripheral)
        }
        epoch &+= 1
        phase = "idle"; peripheral = nil; proxy = nil; connectedID = nil
        tx = nil; pnpConfirmed = false; notified = []; capsRequested = false
        session = ChromecastVoiceSession(mode: voiceMode)
        voiceStopping = false
        updateTimer()
    }
    private func setStatus(_ value: String) { status = value; onStatus?(value) }
    private func fail(_ message: String) {
        detach()
        setStatus(message)
        if !voiceReleasePending { voiceStatus = "语音不可用" }
    }
    private func armTimeout(seconds: Double, message: String) {
        timeout?.cancel()
        let token = epoch
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.running, self.epoch == token else { return }
            self.fail(message)
        }
        timeout = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }
    private func add(_ p: CBPeripheral) {
        guard ChromecastIdentity.matches(name: p.name) else { return }
        peripherals[p.identifier] = p
        if !candidates.contains(where: { $0.id == p.identifier }) {
            candidates.append(GoogleRemoteCandidate(id: p.identifier, name: p.name ?? "Chromecast Remote"))
        }
    }
    private func updateHID() {
        guard running, connectedID != nil, mappingEnabled else {
            hid.stop(); hidStatus = "按键映射未启用"; return
        }
        hid.start()
    }
    func retryPermissions() {
        updateHID()
        if voiceReleasePending {
            releaseAttempts = 0
            releaseVoiceTrigger()
            updateTimer()
        }
    }
    private func write(_ data: Data) {
        guard let peripheral, let tx else { return }
        peripheral.writeValue(data, for: tx, type: tx.properties.contains(.write) ? .withResponse : .withoutResponse)
    }
    private func requestCapabilities() {
        guard phase == "initializing", pnpConfirmed, tx != nil,
              notified.contains(audioID), notified.contains(controlID), !capsRequested else { return }
        capsRequested = true
        write(ChromecastVoiceSession.capabilitiesCommand)
    }
    private func endVoice() {
        if isStreaming { sampleCount = decodedTotal; peak = decodedPeak }
        output.stop()
        let wasStreaming = isStreaming
        isStreaming = false; lastAudioAt = nil
        if wasStreaming { onVoice?(false) }
        voiceStatus = sampleCount > 0 ? "语音结束 · 已接收 \(sampleCount) 个样本" : "语音已停止"
        releaseAttempts = 0
        releaseVoiceTrigger()
        voiceStopping = session.isClosing
        updateTimer()
    }
    private func releaseVoiceTrigger() {
        guard voiceHold.isHeld else { voiceReleasePending = false; return }
        releaseAttempts += 1
        nextReleaseRetryAt = ProcessInfo.processInfo.systemUptime + 0.25
        let wasPending = voiceReleasePending
        let released = voiceHold.release { KeyboardInjector.sendVoiceTrigger($0, isPressed: $1) }
        voiceReleasePending = !released
        if !released {
            voiceStatus = "语音触发键尚未释放；请恢复辅助功能权限后点击“重试释放”"
        } else if wasPending {
            voiceStatus = "语音触发键已释放，可以重新说话"
        }
    }
    private func handleControl(_ data: Data) {
        let event = session.control(data, now: ProcessInfo.processInfo.systemUptime)
        if let id = session.lastStreamID, let peripheral {
            defaults.set(Int(id), forKey: "google.lastStreamID.\(peripheral.identifier.uuidString)")
        }
        let b = Array(data)
        if b.first == 4, b.count == 4 {
            AppLogger.shared.write("GOOGLE VOICE start reason=\(b[1]) sid=\(b[3]) mode=\(voiceMode.rawValue) event=\(event)")
        } else if b.first == 0, b.count == 2 {
            AppLogger.shared.write("GOOGLE VOICE stop reason=\(b[1]) mode=\(voiceMode.rawValue) event=\(event)")
        }
        flushVoiceCommands()
        handleVoiceEvent(event)
    }
    private func flushVoiceCommands() {
        for command in session.takeCommands() {
            AppLogger.shared.write("GOOGLE VOICE tx opcode=\(command[0]) value=\(command[1])")
            write(command)
        }
    }
    private func handleVoiceEvent(_ event: ChromecastVoiceSession.Event) {
        switch event {
        case .ready:
            timeout?.cancel(); timeout = nil
            phase = "ready"; connectedID = peripheral?.identifier
            // Close the last exact known stream on this same peripheral, even
            // after a previous process exited before cleanup could complete.
            if let peripheral,
               let id = defaults.object(forKey: "google.lastStreamID.\(peripheral.identifier.uuidString)") as? Int,
               (0...128).contains(id) { write(Data([0x0D, UInt8(id)])) }
            setStatus("Google ATVV 已就绪")
            checkAudioHealth()
            if !voiceReleasePending { voiceStatus = "\(voiceMode.instruction) · 最长 60 秒" }
            updateHID()
        case .started:
            // A failed release from an earlier session must be resolved before
            // another key can be pressed or another audio engine can be opened.
            if voiceHold.isHeld {
                releaseAttempts = 0
                releaseVoiceTrigger()
                if voiceReleasePending { stopVoice(); return }
            }
            lastAudioRepair = ""
            let health = checkAudioHealth()
            guard health.allowsVoice else {
                stopVoice(); voiceStatus = health.message; return
            }
            guard output.configure(deviceUID: outputUID) else {
                stopVoice(); voiceStatus = output.status; return
            }
            guard voiceHold.begin(voiceTrigger, using: { KeyboardInjector.sendVoiceTrigger($0, isPressed: $1) }) else {
                stopVoice(); voiceStatus = "无法按下语音触发键，请检查辅助功能权限"; return
            }
            isStreaming = true; sampleCount = 0; peak = 0
            decodedTotal = 0; decodedPeak = 0; lastMeterUpdate = 0
            lastAudioAt = ProcessInfo.processInfo.systemUptime
            voiceStatus = voiceMode == .toggle ? "正在录音 · 再按一次话筒键结束" : "正在接收遥控器语音"
            onVoice?(true); updateTimer()
        case .continuing:
            lastAudioAt = ProcessInfo.processInfo.systemUptime
            voiceStatus = "正在接续收音，松手后可继续说话"
        case .resumed:
            lastAudioAt = ProcessInfo.processInfo.systemUptime
            voiceStatus = "正在持续录音 · 再按一次话筒键结束"
        case .stopped: endVoice()
        case .settled: break
        case .failed:
            endVoice()
            if !voiceReleasePending { voiceStatus = session.failureMessage }
        case .microphoneRequested: break
        case .rejected: fail("Google 返回了未适配的语音格式；连接已停止")
        case .ignored: break
        }
        voiceStopping = session.isClosing
        updateTimer()
    }
    private func handleReport(_ report: ChromecastReport) {
        let now = ProcessInfo.processInfo.systemUptime
        switch report {
        case .released:
            guard let button = heldButton else { return }
            var recognizer = recognizers[button] ?? RemoteGestureRecognizer()
            let gestures = recognizer.up(now: now, bindings: binding(for: button))
            recognizers[button] = recognizer; heldButton = nil
            execute(gestures, button: button)
        case let .pressed(button):
            guard heldButton != button else { return }
            if heldButton != nil { resetGestures() }
            heldButton = button
            lastButton = "\(button.label) · 按下"
            var recognizer = recognizers[button] ?? RemoteGestureRecognizer()
            let gestures = recognizer.down(now: now, bindings: binding(for: button))
            recognizers[button] = recognizer
            execute(gestures, button: button)
        }
        updateTimer()
    }
    private func resetGestures() { heldButton = nil; recognizers = [:]; updateTimer() }
    private func execute(_ gestures: [RemoteGesture], button: ChromecastButton) {
        guard running, connectedID != nil, mappingEnabled else { return }
        for gesture in gestures {
            lastButton = "\(button.label) · \(gesture.label)"
            if !KeyboardInjector.send(binding(for: button)[gesture]) {
                hid.stop(); resetGestures(); hidStatus = "辅助功能权限已失效"; return
            }
        }
    }
    private func updateTimer() {
        let needed = isStreaming || session.needsTick || (voiceReleasePending && releaseAttempts < 3)
            || recognizers.values.contains { $0.hasPendingWork }
        if !needed { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in self?.tick() }
    }
    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let event = session.tick(now: now)
        flushVoiceCommands()
        if event != .ignored { handleVoiceEvent(event) }
        if voiceReleasePending, !isStreaming, releaseAttempts < 3, now >= nextReleaseRetryAt {
            releaseVoiceTrigger()
        }
        if isStreaming, voiceHold.isHeld, !KeyboardInjector.isAccessibilityTrusted {
            stopVoice()
        }
        if isStreaming, now >= nextAudioHealthCheck {
            let health = checkAudioHealth()
            if !health.allowsVoice {
                stopVoice()
                if !voiceReleasePending { voiceStatus = health.message }
            }
        }
        if isStreaming, now - lastMeterUpdate >= 0.1 {
            sampleCount = decodedTotal; peak = decodedPeak; lastMeterUpdate = now
        }
        if isStreaming && (session.hasTimedOut(now: now) || now - (lastAudioAt ?? now) > 3) { stopVoice() }
        for button in Array(recognizers.keys) {
            guard var recognizer = recognizers[button] else { continue }
            let gestures = recognizer.tick(now: now, bindings: binding(for: button))
            recognizers[button] = recognizer
            execute(gestures, button: button)
        }
        updateTimer()
    }
    // MARK: CoreBluetooth (main queue)
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard running, central === self.central else { return }
        if central.state == .poweredOn { scan() }
        else { detach(); setStatus(central.state == .unauthorized ? "请在系统设置中允许无线麦 Mac 使用蓝牙" : "蓝牙未就绪，请检查系统蓝牙设置") }
    }
    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard running, central === self.central else { return }; add(p)
    }
    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard running, central === self.central, p === peripheral, phase == "connecting" else { return }
        phase = "initializing"
        setStatus("正在验证 Google VID/PID 与 ATVV 通道")
        p.discoverServices([serviceID, informationID])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard central === self.central, p === peripheral else { return }; fail("Google 连接失败，请唤醒遥控器后重试")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard central === self.central, p === peripheral else { return }; fail("Google 遥控器已断开，请重新连接")
    }
    fileprivate func accept(_ p: CBPeripheral, epoch: UInt64) -> Bool {
        running && p === peripheral && epoch == self.epoch && (phase == "initializing" || phase == "ready")
    }
    fileprivate func services(_ p: CBPeripheral, error: Error?) {
        guard error == nil, let services = p.services,
              services.contains(where: { $0.uuid == informationID }),
              services.contains(where: { $0.uuid == serviceID }) else { fail("缺少设备身份或 ATVV 服务，无法验证兼容性"); return }
        for service in services {
            if service.uuid == informationID { p.discoverCharacteristics([pnpID], for: service) }
            if service.uuid == serviceID { p.discoverCharacteristics([txID, audioID, controlID], for: service) }
        }
    }
    fileprivate func characteristics(_ p: CBPeripheral, service: CBService, error: Error?) {
        guard error == nil else { fail("Google 特征发现失败"); return }
        if service.uuid == informationID {
            guard let c = service.characteristics?.first(where: { $0.uuid == pnpID }) else { fail("Google 未提供 PnP ID；拒绝凭名称连接"); return }
            p.readValue(for: c)
        } else if service.uuid == serviceID {
            let chars = service.characteristics ?? []
            guard let transmit = chars.first(where: { $0.uuid == txID }),
                  transmit.properties.contains(.write) || transmit.properties.contains(.writeWithoutResponse),
                  let audio = chars.first(where: { $0.uuid == audioID }),
                  let control = chars.first(where: { $0.uuid == controlID }),
                  audio.properties.contains(.notify) || audio.properties.contains(.indicate),
                  control.properties.contains(.notify) || control.properties.contains(.indicate)
            else { fail("Google ATVV 通道不完整"); return }
            tx = transmit; p.setNotifyValue(true, for: audio); p.setNotifyValue(true, for: control)
        }
        requestCapabilities()
    }
    fileprivate func notification(_ c: CBCharacteristic, error: Error?) {
        guard error == nil, c.isNotifying else { fail("Google 语音订阅失败"); return }
        notified.insert(c.uuid); requestCapabilities()
    }
    fileprivate func value(_ c: CBCharacteristic, error: Error?) {
        guard error == nil, let data = c.value else { fail("Google 数据读取失败"); return }
        if c.uuid == pnpID {
            let bytes = Array(data)
            if bytes.count == 7 {
                let vendor = Int(bytes[1]) | Int(bytes[2]) << 8
                let product = Int(bytes[3]) | Int(bytes[4]) << 8
                let version = Int(bytes[5]) | Int(bytes[6]) << 8
                AppLogger.shared.write(String(format: "GOOGLE PNP source=%d vendor=%04X product=%04X version=%04X", Int(bytes[0]), vendor, product, version))
            } else {
                AppLogger.shared.write("GOOGLE PNP invalid_length=\(bytes.count)")
            }
            guard ChromecastIdentity.matches(pnpID: data) else { fail("Google PnP ID 与目标型号不符"); return }
            pnpConfirmed = true; requestCapabilities()
        } else if c.uuid == controlID, capsRequested {
            handleControl(data)
        } else if c.uuid == audioID, phase == "ready" {
            let samples = session.audio(data, gainDB: 10, now: ProcessInfo.processInfo.systemUptime)
            guard !samples.isEmpty else { return }
            lastAudioAt = ProcessInfo.processInfo.systemUptime
            decodedTotal += samples.count
            decodedPeak = samples.map { abs(Int($0)) }.max() ?? 0
            if !output.enqueue(samples: samples) { stopVoice(); voiceStatus = "音频输出已失效，录音已停止" }
        }
    }
    fileprivate func writeFailed() { fail("Google 控制命令发送失败") }
}

private final class GooglePeripheralDelegate: NSObject, CBPeripheralDelegate {
    weak var owner: ChromecastBridge?
    let epoch: UInt64
    init(owner: ChromecastBridge, epoch: UInt64) { self.owner = owner; self.epoch = epoch }
    private func withOwner(_ p: CBPeripheral, _ body: (ChromecastBridge) -> Void) {
        guard let owner, owner.accept(p, epoch: epoch) else { return }; body(owner)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) { withOwner(p) { $0.services(p, error: error) } }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        withOwner(p) { $0.characteristics(p, service: service, error: error) }
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        withOwner(p) { $0.notification(c, error: error) }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) { withOwner(p) { $0.value(c, error: error) } }
    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        if error != nil { withOwner(p) { $0.writeFailed() } }
    }
}
