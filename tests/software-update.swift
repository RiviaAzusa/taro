import AppKit
import Sparkle

@MainActor
final class Probe: NSObject, SPUUpdaterDelegate, NSApplicationDelegate {
    private var cancelled = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if cancelled { return .terminateNow }
        cancelled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
            let data = try! Data(contentsOf: url)
            let info = try! PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
            precondition(info["CFBundleVersion"] as? String == "1")
            NSLog("Cancelled first quit, retrying")
            sender.terminate(nil)
        }
        return .terminateCancel
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        NSLog("Update failed: %@", error as NSError)
        exit(1)
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        NSLog("Update ready for normal termination")
        DispatchQueue.main.async { NSApp.terminate(nil) }
        return false
    }
}

let app = NSApplication.shared
let probe = Probe()
app.delegate = probe
let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: probe,
                                              userDriverDelegate: nil)
try controller.updater.start()
controller.updater.checkForUpdatesInBackground()
DispatchQueue.main.asyncAfter(deadline: .now() + 45) { exit(2) }
app.run()
