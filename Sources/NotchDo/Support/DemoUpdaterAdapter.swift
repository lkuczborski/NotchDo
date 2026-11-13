import Foundation

/// An in-memory demo with no Sparkle controller, feed, download, or install target.
@MainActor
final class DemoUpdaterAdapter: UpdaterAdapter {
    private(set) var snapshot = UpdaterSnapshot(isDemo: true,
        statusMessage: "Demo update checks are simulated. Nothing is downloaded or installed.")
    var onChange: (@MainActor () -> Void)?

    init(availableVersion: String? = nil) {
        snapshot.availableVersion = availableVersion
    }

    func start() {
        snapshot.canCheckForUpdates = true
        onChange?()
    }

    func checkForUpdates() {
        snapshot.availableVersion = nil
        snapshot.statusMessage = "Demo check complete. Nothing was downloaded or installed."
        onChange?()
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        snapshot.automaticallyChecksForUpdates = enabled
        snapshot.allowsAutomaticUpdates = enabled
        onChange?()
    }

    func setAutomaticallyDownloadsUpdates(_ enabled: Bool) {
        snapshot.automaticallyDownloadsUpdates = enabled
        onChange?()
    }
}
