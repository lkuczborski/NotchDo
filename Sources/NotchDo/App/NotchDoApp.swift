import SwiftUI

@main
struct NotchDoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(
                store: appDelegate.remindersStore,
                globalShortcut: appDelegate.globalShortcutStore,
                updater: appDelegate.updaterStore
            )
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button(appDelegate.updaterStore.checkForUpdatesTitle,
                       action: appDelegate.updaterStore.checkForUpdates)
                    .disabled(!appDelegate.updaterStore.canCheckForUpdates)
            }
            CommandMenu("Capture") {
                Button("Quick Reminder…", action: AppActions.requestQuickCapture)
            }
        }
    }
}
