import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let remindersStore = RemindersStore()
    let globalShortcutStore = GlobalShortcutStore()
    let updaterStore = UpdaterStore.application()
    let updateSafety = UpdateSafetyStore()
    private var panelController: NotchPanelController?
    private var quickCapturePanelController: QuickCapturePanelController?
    private var quickCaptureRequestObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let panelController = NotchPanelController(
            store: remindersStore, updater: updaterStore, updateSafety: updateSafety
        )
        self.panelController = panelController
        panelController.show()

        let quickCapturePanelController = QuickCapturePanelController(
            store: remindersStore, updateSafety: updateSafety
        )
        self.quickCapturePanelController = quickCapturePanelController
        globalShortcutStore.onPerformShortcut = { [weak quickCapturePanelController] in
            quickCapturePanelController?.toggle()
        }
        quickCaptureRequestObserver = NotificationCenter.default.addObserver(
            forName: AppActions.quickCaptureRequested,
            object: nil,
            queue: .main
        ) { [weak quickCapturePanelController] _ in
            Task { @MainActor in quickCapturePanelController?.show() }
        }

        Task {
            await remindersStore.start()
        }
        updaterStore.start()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Task {
            await remindersStore.refreshAuthorization()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        UpdateTerminationGuard.shouldTerminate(safety: updateSafety)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let quickCaptureRequestObserver {
            NotificationCenter.default.removeObserver(quickCaptureRequestObserver)
        }
    }
}
