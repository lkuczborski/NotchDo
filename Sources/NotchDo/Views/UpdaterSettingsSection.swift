import SwiftUI

struct UpdaterSettingsSection: View {
    let store: UpdaterStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Updates").font(.headline)
            Toggle("Automatically check for updates", isOn: Binding(
                get: { store.snapshot.automaticallyChecksForUpdates },
                set: store.setAutomaticallyChecksForUpdates
            ))
            .disabled(!store.isStarted)
            Toggle("Download and install updates automatically", isOn: Binding(
                get: { store.snapshot.automaticallyDownloadsUpdates },
                set: store.setAutomaticallyDownloadsUpdates
            ))
            .disabled(!store.isStarted || !store.snapshot.allowsAutomaticUpdates)

            Text("Downloaded updates can install when you quit NotchDo.")
                .font(.callout).foregroundStyle(.secondary)
            Button(store.checkForUpdatesTitle, action: store.checkForUpdates)
                .disabled(!store.canCheckForUpdates)

            if let message = store.startupError ?? store.snapshot.statusMessage {
                Text(message)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let date = store.snapshot.lastUpdateCheckDate {
                Text("Last checked: \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
