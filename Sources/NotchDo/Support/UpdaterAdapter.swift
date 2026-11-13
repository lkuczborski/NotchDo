import Foundation

/// Sparkle owns scheduling, downloads, installation, and persisted preferences.
@MainActor
protocol UpdaterAdapter: AnyObject {
    var snapshot: UpdaterSnapshot { get }
    var onChange: (@MainActor () -> Void)? { get set }
    func start() throws
    func checkForUpdates()
    func setAutomaticallyChecksForUpdates(_ enabled: Bool)
    func setAutomaticallyDownloadsUpdates(_ enabled: Bool)
}
