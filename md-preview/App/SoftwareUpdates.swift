import Sparkle
import SwiftUI

@MainActor
enum SoftwareUpdates {
    static let controller: SPUStandardUpdaterController? = {
        guard Bundle.main.bundleIdentifier == "dev.azusa.taro" else { return nil }
        return SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                            userDriverDelegate: nil)
    }()

    static func installMenuItem(in menu: NSMenu, at index: Int) {
        guard let controller else { return }
        let item = NSMenuItem(title: L("Check for Updates…"),
                              action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                              keyEquivalent: "")
        item.target = controller
        menu.insertItem(item, at: index)
    }
}

struct SoftwareUpdateSettings: View {
    let controller: SPUStandardUpdaterController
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
            Toggle(L("Download updates and install on quit"), isOn: Binding(
                get: { downloads }, set: { updater.automaticallyDownloadsUpdates = $0 }
            ))
            .disabled(!checks)
            Button(L("Check for Updates…")) { controller.checkForUpdates(nil) }
                .disabled(!canCheck)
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
