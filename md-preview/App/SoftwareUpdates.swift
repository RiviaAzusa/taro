import Sparkle
import SwiftUI

@MainActor
final class SoftwareUpdates: NSObject, SPUUpdaterDelegate, NSMenuItemValidation {
    static let delegate = SoftwareUpdates()
    private let coordinator = SoftwareUpdateCoordinator.shared

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        coordinator.ready(version: item.displayVersionString, releaseNotesURL: item.releaseNotesURL,
                          installNow: { install() })
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        coordinator.reset()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if coordinator.isReady { return true }
        return Self.controller?.updater.canCheckForUpdates == true
    }

    @objc func checkForUpdates() {
        if case let .readyToInstall(update) = coordinator.state {
            if let content = NSApp.keyWindow?.contentViewController as? DocumentContentController {
                content.updateBadge.showPopover()
            } else {
                update.installNow()
            }
        } else {
            Self.controller?.checkForUpdates(nil)
        }
    }

    static let controller: SPUStandardUpdaterController? = {
        guard Bundle.main.bundleIdentifier == "dev.azusa.taro" else { return nil }
        return SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: delegate,
                                            userDriverDelegate: nil)
    }()

    static func installMenuItem(in menu: NSMenu, at index: Int) {
        guard controller != nil else { return }
        let item = NSMenuItem(title: L("Check for Updates…"),
                              action: #selector(checkForUpdates),
                              keyEquivalent: "")
        item.target = delegate
        menu.insertItem(item, at: index)
    }
}

struct SoftwareUpdateSettings: View {
    let controller: SPUStandardUpdaterController
    @ObservedObject private var coordinator = SoftwareUpdateCoordinator.shared
    @State private var checks = false
    @State private var downloads = false
    @State private var canCheck = false
    @State private var lastCheck: Date?

    var body: some View {
        let updater = controller.updater
        VStack(alignment: .leading, spacing: 6) {
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
               let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                Text(verbatim: "Taro \(version) (\(build))")
            }
            Toggle(L("Automatically check for updates"), isOn: Binding(
                get: { checks }, set: { updater.automaticallyChecksForUpdates = $0 }
            ))
            Toggle(L("Automatically download updates in the background"), isOn: Binding(
                get: { downloads }, set: { updater.automaticallyDownloadsUpdates = $0 }
            ))
            .disabled(!checks)
            Button(L(coordinator.isReady ? "Restart and Update" : "Check for Updates…")) {
                SoftwareUpdates.delegate.checkForUpdates()
            }
                .disabled(!canCheck && !coordinator.isReady)
            if let lastCheck {
                Text(L("Last checked") + " " + lastCheck.formatted())
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)) { checks = $0 }
        .onReceive(updater.publisher(for: \.automaticallyDownloadsUpdates)) { downloads = $0 }
        .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
        .onReceive(updater.publisher(for: \.lastUpdateCheckDate)) { lastCheck = $0 }
    }
}
