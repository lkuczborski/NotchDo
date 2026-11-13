import Foundation
import Testing
@testable import NotchDo

@Suite("Updater store", .serialized)
@MainActor
struct UpdaterStoreTests {
    @Test("Startup reads persisted choices without writing defaults and starts once")
    func startOnce() {
        let adapter = FakeUpdaterAdapter()
        adapter.snapshot.automaticallyChecksForUpdates = true
        adapter.snapshot.automaticallyDownloadsUpdates = true
        let store = UpdaterStore(adapter: adapter)
        #expect(!store.canCheckForUpdates)
        store.start()
        store.start()
        #expect(adapter.startCount == 1)
        #expect(adapter.preferenceWrites == 0)
        #expect(store.snapshot.automaticallyChecksForUpdates)
        #expect(store.snapshot.automaticallyDownloadsUpdates)
        #expect(store.canCheckForUpdates)
    }

    @Test("Configuration failure remains visible, disables controls, and can retry")
    func startupFailure() {
        let adapter = FakeUpdaterAdapter()
        adapter.startError = NSError(domain: "Test", code: 1,
                                    userInfo: [NSLocalizedDescriptionKey: "missing feed"])
        let store = UpdaterStore(adapter: adapter)
        store.start()
        store.checkForUpdates()
        store.setAutomaticallyChecksForUpdates(true)
        #expect(store.startupError?.contains("missing feed") == true)
        #expect(!store.canCheckForUpdates)
        #expect(adapter.checkCount == 0)
        #expect(adapter.preferenceWrites == 0)
        adapter.startError = nil
        store.start()
        #expect(store.isStarted)
        #expect(store.startupError == nil)
    }

    @Test("Busy state rejects duplicate manual checks and stale queued clicks")
    func busyState() {
        let adapter = FakeUpdaterAdapter()
        let store = UpdaterStore(adapter: adapter)
        store.start()
        adapter.snapshot.canCheckForUpdates = false // before observation delivery
        store.checkForUpdates()
        #expect(adapter.checkCount == 0)
        adapter.snapshot.canCheckForUpdates = true
        adapter.onChange?()
        store.checkForUpdates()
        store.checkForUpdates()
        #expect(adapter.checkCount == 1)
        #expect(!store.canCheckForUpdates)
    }

    @Test("Preference changes go to the adapter once and external changes flow back")
    func preferences() {
        let adapter = FakeUpdaterAdapter()
        let store = UpdaterStore(adapter: adapter)
        store.start()
        store.setAutomaticallyDownloadsUpdates(true)
        #expect(adapter.preferenceWrites == 0)
        store.setAutomaticallyChecksForUpdates(true)
        store.setAutomaticallyChecksForUpdates(true)
        store.setAutomaticallyDownloadsUpdates(true)
        #expect(adapter.preferenceWrites == 2)
        store.setAutomaticallyChecksForUpdates(false)
        #expect(store.snapshot.automaticallyDownloadsUpdates) // preserve user's install choice
        #expect(!store.snapshot.allowsAutomaticUpdates)
        adapter.snapshot.automaticallyDownloadsUpdates = false
        adapter.onChange?()
        #expect(!store.snapshot.automaticallyDownloadsUpdates)
        #expect(adapter.preferenceWrites == 3)
    }

    @Test("Gentle update availability clears when the adapter ends the session")
    func availability() {
        let adapter = FakeUpdaterAdapter()
        let store = UpdaterStore(adapter: adapter)
        store.start()
        adapter.snapshot.availableVersion = "0.5.0"
        adapter.onChange?()
        #expect(store.checkForUpdatesTitle == "Update to 0.5.0…")
        adapter.snapshot.availableVersion = nil
        adapter.onChange?()
        #expect(store.checkForUpdatesTitle == "Check for Updates…")
    }

    @Test("Demo checks have no persistence or production updater")
    func demoIsolation() {
        let adapter = DemoUpdaterAdapter()
        let store = UpdaterStore(adapter: adapter)
        store.start()
        store.setAutomaticallyChecksForUpdates(true)
        store.checkForUpdates()
        #expect(store.snapshot.isDemo)
        #expect(store.snapshot.statusMessage?.contains("Nothing was downloaded or installed") == true)
        #expect(store.snapshot.availableVersion == nil)
        #expect(!DemoUpdaterAdapter().snapshot.automaticallyChecksForUpdates)
    }

    @Test("The demo can preview and dismiss a gentle reminder without an install target")
    func demoAvailableUpdate() {
        let store = UpdaterStore(adapter: DemoUpdaterAdapter(availableVersion: "Demo Preview"))
        store.start()
        #expect(store.checkForUpdatesTitle == "Update to Demo Preview…")
        store.checkForUpdates()
        #expect(store.snapshot.availableVersion == nil)
        #expect(store.canCheckForUpdates)
    }
}
