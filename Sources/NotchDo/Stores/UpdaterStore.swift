import Foundation
import Observation

@MainActor
@Observable
final class UpdaterStore {
    @ObservationIgnored private let adapter: any UpdaterAdapter
    private(set) var snapshot: UpdaterSnapshot
    private(set) var startupError: String?
    private(set) var isStarted = false

    init(adapter: any UpdaterAdapter) {
        self.adapter = adapter
        snapshot = adapter.snapshot
        adapter.onChange = { [weak self] in self?.refresh() }
    }

    static func application() -> UpdaterStore {
        #if NOTCHDO_DEMO
        let showUpdate = ProcessInfo.processInfo.environment["NOTCHDO_DEMO_UPDATE_AVAILABLE"] == "1"
        return UpdaterStore(adapter: DemoUpdaterAdapter(availableVersion: showUpdate ? "Demo Preview" : nil))
        #else
        return UpdaterStore(adapter: SparkleUpdaterAdapter())
        #endif
    }

    var canCheckForUpdates: Bool { isStarted && snapshot.canCheckForUpdates }
    var checkForUpdatesTitle: String {
        snapshot.availableVersion.map { "Update to \($0)…" } ?? "Check for Updates…"
    }

    func start() {
        guard !isStarted else { return }
        startupError = nil
        do {
            try adapter.start()
            isStarted = true
        } catch {
            startupError = "Updates are unavailable: \(error.localizedDescription)"
        }
        refresh()
    }

    func checkForUpdates() {
        // Re-read Sparkle's state to reject a click queued just before a busy transition.
        refresh()
        guard canCheckForUpdates else { return }
        adapter.checkForUpdates()
        refresh()
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        guard isStarted, snapshot.automaticallyChecksForUpdates != enabled else { return }
        adapter.setAutomaticallyChecksForUpdates(enabled)
        refresh()
    }

    func setAutomaticallyDownloadsUpdates(_ enabled: Bool) {
        guard isStarted, snapshot.allowsAutomaticUpdates,
              snapshot.automaticallyDownloadsUpdates != enabled else { return }
        adapter.setAutomaticallyDownloadsUpdates(enabled)
        refresh()
    }

    private func refresh() {
        snapshot = adapter.snapshot
    }
}
