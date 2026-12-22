#if !NOTCHDO_DEMO
import Combine
import Foundation
import Sparkle

@MainActor
final class SparkleUpdaterAdapter: NSObject, UpdaterAdapter, @MainActor SPUStandardUserDriverDelegate, SPUUpdaterDelegate {
    var onChange: (@MainActor () -> Void)?
    private var controller: SPUStandardUpdaterController?
    private var observations: Set<AnyCancellable> = []
    private var availableVersion: String?

    var snapshot: UpdaterSnapshot {
        guard let updater = controller?.updater else { return UpdaterSnapshot() }
        return UpdaterSnapshot(
            canCheckForUpdates: updater.canCheckForUpdates,
            automaticallyChecksForUpdates: updater.automaticallyChecksForUpdates,
            automaticallyDownloadsUpdates: updater.automaticallyDownloadsUpdates,
            allowsAutomaticUpdates: updater.allowsAutomaticUpdates,
            lastUpdateCheckDate: updater.lastUpdateCheckDate,
            availableVersion: availableVersion
        )
    }

    func start() throws {
        guard controller == nil else { return }
        try UpdaterConfiguration.validate(bundleIdentifier: Bundle.main.bundleIdentifier,
                                          info: Bundle.main.infoDictionary ?? [:])
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: self
        )
        // Use the throwing updater API so a configuration error is visible in Settings.
        // The standard controller remains the sole owner of Sparkle's installation UI.
        try controller.updater.start()
        self.controller = controller
        observe(controller.updater, \.canCheckForUpdates)
        observe(controller.updater, \.automaticallyChecksForUpdates)
        observe(controller.updater, \.automaticallyDownloadsUpdates)
        observe(controller.updater, \.allowsAutomaticUpdates)
        observe(controller.updater, \.lastUpdateCheckDate)
        onChange?()
    }

    func checkForUpdates() { controller?.checkForUpdates(nil) }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    func setAutomaticallyDownloadsUpdates(_ enabled: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = enabled
    }

    private func observe<Value>(_ updater: SPUUpdater, _ keyPath: KeyPath<SPUUpdater, Value>) {
        updater.publisher(for: keyPath).sink { [weak self] _ in
            // Sparkle is main-thread-only, including its KVO properties.
            MainActor.assumeIsolated { self?.onChange?() }
        }.store(in: &observations)
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        // Even a check just after launch must not interrupt typing in the notch.
        // The visible header affordance opens Sparkle's standard UI on user request.
        false
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        availableVersion = handleShowingUpdate ? nil : update.displayVersionString
        onChange?()
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        clearAvailableUpdate()
    }

    func standardUserDriverWillFinishUpdateSession() { clearAvailableUpdate() }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        clearAvailableUpdate()
    }

    func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? { [] }

    private func clearAvailableUpdate() {
        availableVersion = nil
        onChange?()
    }
}
#endif
