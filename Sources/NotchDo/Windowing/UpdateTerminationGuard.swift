import AppKit

/// AppKit is necessary here because termination can be requested by Sparkle or
/// the system while no SwiftUI scene is visible. Refuse termination first; no
/// updater restart or install-on-quit may discard an active draft or save.
@MainActor
enum UpdateTerminationGuard {
    private static var isPresenting = false

    static func shouldTerminate(safety: UpdateSafetyStore) -> NSApplication.TerminateReply {
        guard safety.hasPendingEdits else { return .terminateNow }
        guard !isPresenting else { return .terminateCancel }
        isPresenting = true
        defer { isPresenting = false }

        let alert = NSAlert()
        alert.messageText = "Finish your reminder before quitting"
        alert.informativeText = "Save or discard your open reminder or list, and wait for any changes to finish saving. Then try quitting or installing the update again."
        if safety.pendingReasons.contains("Quick reminder") {
            alert.informativeText += " Open Quick Reminder again to finish the hidden draft, or press Escape there to discard it."
        }
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        return .terminateCancel
    }
}
