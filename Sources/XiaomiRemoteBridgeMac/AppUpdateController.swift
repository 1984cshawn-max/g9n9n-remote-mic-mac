import AppKit
import Combine

/// A local derivative must never install an upstream app over its own bundle.
@MainActor
final class AppUpdateController: ObservableObject {
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false
    func start() {}
    func checkForUpdates() {}
    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {}
    func makeCheckForUpdatesMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "本地开发版 · 手动更新", action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
    var currentVersionText: String { UpdatePolicy.displayVersion() + " · 本地开发版" }
}
