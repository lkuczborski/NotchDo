import SwiftUI

@main
struct RehearsalApp: App {
    @NSApplicationDelegateAdaptor(RehearsalAppDelegate.self) private var delegate
    var body: some Scene {
        WindowGroup("NotchDo Update Rehearsal") {
            @Bindable var model = delegate.model
            VStack(alignment: .leading, spacing: 16) {
                Text("Isolated update rehearsal").font(.title2)
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?")")
                    .accessibilityIdentifier("fixtureVersion")
                Text("Fictional data only. No Apple Reminders access.")
                Toggle("Remember this harmless preference", isOn: $model.preference)
                TextField("Fictional note", text: $model.draft)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Save Note", action: model.save).disabled(!model.hasUnsavedChanges)
                    Text(model.hasUnsavedChanges ? "Unsaved changes" : "Saved").foregroundStyle(.secondary)
                }
                Button("Check for Fixture Update…", action: delegate.check)
                Button("Quit Rehearsal") { NSApp.terminate(nil) }
            }
            .padding(24)
            .frame(width: 440)
        }
    }
}
