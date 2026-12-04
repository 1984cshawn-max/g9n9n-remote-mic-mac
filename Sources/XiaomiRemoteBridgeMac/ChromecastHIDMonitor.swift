// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import IOKit.hid

private func googleHIDMatched(_ context: UnsafeMutableRawPointer?, _ result: IOReturn,
                              _ sender: UnsafeMutableRawPointer?, _ device: IOHIDDevice) {
    guard let context else { return }
    Unmanaged<ChromecastHIDMonitor>.fromOpaque(context).takeUnretainedValue().refreshDevice()
}
private func googleHIDReport(_ context: UnsafeMutableRawPointer?, _ result: IOReturn,
                             _ sender: UnsafeMutableRawPointer?, _ type: IOHIDReportType,
                             _ reportID: UInt32, _ report: UnsafeMutablePointer<UInt8>, _ length: CFIndex) {
    guard let context, result == kIOReturnSuccess, (1...64).contains(length) else { return }
    Unmanaged<ChromecastHIDMonitor>.fromOpaque(context).takeUnretainedValue()
        .receive(reportID: reportID, data: Data(bytes: report, count: length))
}

/// Opens only the exact Google VID/PID, exclusively. No global keyboard hook.
/// Multiple identical remotes cannot yet be correlated with a BLE instance, so
/// all Google HID actions stop until only one matching device remains.
final class ChromecastHIDMonitor {
    var onStatus: ((String) -> Void)?
    var onReport: ((ChromecastReport) -> Void)?
    var onInvalidate: (() -> Void)?
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var permissionTimer: Timer?

    func start() {
        stop()
        guard HIDRemoteMonitor.isInputMonitoringGranted, KeyboardInjector.isAccessibilityTrusted else {
            onStatus?("按键未启用：需要输入监控和辅助功能权限")
            return
        }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatching(m, [kIOHIDVendorIDKey: ChromecastIdentity.vendorID,
                                          kIOHIDProductIDKey: ChromecastIdentity.productID] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, googleHIDMatched, context)
        IOHIDManagerRegisterDeviceRemovalCallback(m, googleHIDMatched, context)
        IOHIDManagerRegisterInputReportCallback(m, googleHIDReport, context)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        guard IOHIDManagerOpen(m, 0) == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            onStatus?("无法打开 Chromecast HID 接收器")
            return
        }
        manager = m
        refreshDevice()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard HIDRemoteMonitor.isInputMonitoringGranted, KeyboardInjector.isAccessibilityTrusted else {
                self?.stop()
                self?.onStatus?("权限已撤销；按键已停止")
                return
            }
        }
    }
    func stop() {
        permissionTimer?.invalidate(); permissionTimer = nil
        releaseDevice()
        if let manager {
            IOHIDManagerRegisterInputReportCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, 0)
        }
        manager = nil
    }
    fileprivate func refreshDevice() {
        // Invalidate synchronously before a new device can submit a report.
        releaseDevice()
        // The matched/removed callback may precede IOHIDManagerCopyDevices' update.
        let expectedManager = manager
        DispatchQueue.main.async { [weak self] in
            guard let self, let manager = self.manager, manager === expectedManager else { return }
            let devices = (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? []
            guard devices.count == 1, let candidate = devices.first else {
                self.releaseDevice()
                self.onStatus?(devices.count > 1 ? "检测到多只 Google 遥控器；请只连接一只" : "等待 Chromecast HID 设备")
                return
            }
            if let active = self.device, CFEqual(active, candidate) { return }
            self.releaseDevice()
            guard IOHIDDeviceOpen(candidate, IOOptionBits(kIOHIDOptionsTypeSeizeDevice)) == kIOReturnSuccess else {
                self.onStatus?("无法独占 Google 按键；已停止映射以避免重复动作")
                return
            }
            self.device = candidate
            self.onStatus?("Google HID 已连接；按键报告格式仍需实机核验")
        }
    }
    private func releaseDevice() {
        onInvalidate?()
        if let device { IOHIDDeviceClose(device, 0) }
        device = nil
    }
    fileprivate func receive(reportID: UInt32, data: Data) {
        guard device != nil, manager != nil else { return }
        guard HIDRemoteMonitor.isInputMonitoringGranted, KeyboardInjector.isAccessibilityTrusted else {
            stop(); onStatus?("权限已撤销；按键已停止"); return
        }
        guard let report = ChromecastReport.parse(reportID: reportID, data: data) else {
            onInvalidate?()
            onStatus?("收到未适配的 HID 报告；该报告未执行动作")
            return
        }
        onReport?(report)
    }
}
