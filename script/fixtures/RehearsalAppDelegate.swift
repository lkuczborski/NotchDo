import AppKit
import Sparkle

@MainActor
final class RehearsalAppDelegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    let model = RehearsalModel()
    private(set) var controller: SPUStandardUpdaterController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A fixture can never target the installed NotchDo or the regular demo.
        guard Bundle.main.bundleIdentifier == "com.luku.NotchDo.UpdateRehearsal",
              let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: feed), url.host == "127.0.0.1", url.scheme == "http" else {
            fatalError("Update rehearsal requires its isolated bundle identity and loopback feed")
        }
        NSApp.setActivationPolicy(.regular)
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        controller?.startUpdater()
        NSApp.activate(ignoringOtherApps: true)
    }

    func check() { controller?.checkForUpdates(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        resolveUnsavedNote() ? .terminateNow : .terminateCancel
    }
    private func resolveUnsavedNote() -> Bool {
        guard model.hasUnsavedChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Save your fictional note before restarting?"
        alert.informativeText = "The rehearsal keeps all data in its own preferences."
        alert.addButton(withTitle: "Save and Continue")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard")
        switch alert.runModal() {
        case .alertFirstButtonReturn: model.save(); return true
        case .alertThirdButtonReturn: model.discard(); return true
        default: return false
        }
    }
}
