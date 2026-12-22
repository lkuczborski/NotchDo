import Foundation
import Testing
@testable import NotchDo

@Suite("Updater configuration")
struct UpdaterConfigurationTests {
    private var configuration: [String: Any] {
        ["SUFeedURL": "https://updates.notchdo.app/appcast.xml",
         "SUPublicEDKey": Data(0..<32).base64EncodedString()]
    }

    @Test("Only the production bundle can create a production updater")
    func identity() throws {
        try UpdaterConfiguration.validate(bundleIdentifier: "com.luku.NotchDo", info: configuration)
        for identifier in [nil, "com.luku.NotchDo.Demo", "com.luku.NotchDo.Rehearsal"] {
            #expect(throws: Error.self) {
                try UpdaterConfiguration.validate(bundleIdentifier: identifier, info: configuration)
            }
        }
    }

    @Test("Unconfigured, insecure, and placeholder feeds fail closed")
    func feeds() {
        for feed in ["", "http://notchdo.app/appcast.xml", "https://example.com/appcast.xml",
                     "https://localhost/appcast.xml", "https://staging.invalid/appcast.xml",
                     "https://user:password@notchdo.app/appcast.xml"] {
            var info = configuration
            info["SUFeedURL"] = feed
            #expect(throws: Error.self) {
                try UpdaterConfiguration.validate(bundleIdentifier: "com.luku.NotchDo", info: info)
            }
        }
    }

    @Test("Missing or placeholder public keys cannot start the updater")
    func keys() {
        for key in ["", "TODO", Data(repeating: 0, count: 32).base64EncodedString(),
                    Data(0..<31).base64EncodedString()] {
            var info = configuration
            info["SUPublicEDKey"] = key
            #expect(throws: Error.self) {
                try UpdaterConfiguration.validate(bundleIdentifier: "com.luku.NotchDo", info: info)
            }
        }
    }
}
