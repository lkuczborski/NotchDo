import Foundation
@testable import NotchDo

@MainActor
final class FakeUpdaterAdapter: UpdaterAdapter {
    var snapshot = UpdaterSnapshot(canCheckForUpdates: true)
    var onChange: (@MainActor () -> Void)?
    var startError: Error?
    var startCount = 0
    var checkCount = 0
    var preferenceWrites = 0

    func start() throws {
        startCount += 1
        if let startError { throw startError }
    }

    func checkForUpdates() {
        checkCount += 1
        snapshot.canCheckForUpdates = false
        onChange?()
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        preferenceWrites += 1
        snapshot.automaticallyChecksForUpdates = enabled
        snapshot.allowsAutomaticUpdates = enabled
        onChange?()
    }

    func setAutomaticallyDownloadsUpdates(_ enabled: Bool) {
        preferenceWrites += 1
        snapshot.automaticallyDownloadsUpdates = enabled
        onChange?()
    }
}
