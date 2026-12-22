import Foundation

struct UpdaterSnapshot: Equatable {
    var canCheckForUpdates = false
    var automaticallyChecksForUpdates = false
    var automaticallyDownloadsUpdates = false
    var allowsAutomaticUpdates = false
    var lastUpdateCheckDate: Date?
    var availableVersion: String?
    var isDemo = false
    var statusMessage: String?
}
