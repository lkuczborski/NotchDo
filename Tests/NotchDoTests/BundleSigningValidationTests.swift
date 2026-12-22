import Foundation
import Testing

@Suite(.serialized)
struct BundleSigningValidationTests {
    private static let script = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("script/sparkle-bundle.sh")

    private var hostEntitlements: [String: Any] {
        [
            "com.apple.security.app-sandbox": true,
            "com.apple.security.personal-information.calendars": true,
            "com.apple.security.temporary-exception.mach-lookup.global-name": [
                "com.luku.NotchDo-spks", "com.luku.NotchDo-spki"
            ]
        ]
    }

    @Test func acceptsSandboxedHostWithExactInstallerExceptions() throws {
        let result = try validate(hostEntitlements, helper: false)
        #expect(result.status == 0, Comment(rawValue: result.output))
    }

    @Test(arguments: [
        "com.apple.security.network.client",
        "com.apple.security.get-task-allow",
        "com.apple.security.cs.disable-library-validation"
    ])
    func rejectsBroadenedHostEntitlements(_ key: String) throws {
        var entitlements = hostEntitlements
        entitlements[key] = true
        #expect(try validate(entitlements, helper: false).status != 0)
    }

    @Test func rejectsMissingSandboxAndWrongOrAdditionalInstallerExceptions() throws {
        var entitlements = hostEntitlements
        entitlements.removeValue(forKey: "com.apple.security.app-sandbox")
        #expect(try validate(entitlements, helper: false).status != 0)
        entitlements = hostEntitlements
        entitlements["com.apple.security.temporary-exception.mach-lookup.global-name"] = [
            "$(PRODUCT_BUNDLE_IDENTIFIER)-spks", "$(PRODUCT_BUNDLE_IDENTIFIER)-spki"
        ]
        #expect(try validate(entitlements, helper: false).status != 0)
        entitlements["com.apple.security.temporary-exception.mach-lookup.global-name"] = [
            "com.luku.NotchDo-spks", "com.luku.NotchDo-spki", "unrelated-service"
        ]
        #expect(try validate(entitlements, helper: false).status != 0)
    }

    @Test func acceptsPinnedHelperEntitlementsAndRejectsPrivilegeChanges() throws {
        let result = try validate([:], helper: true)
        #expect(result.status == 0, Comment(rawValue: result.output))
        #expect(try validate(["com.apple.security.network.client": true], helper: true).status != 0)
        #expect(try validate(["com.apple.security.get-task-allow": true], helper: true).status != 0)
    }

    private func validate(_ entitlements: [String: Any], helper: Bool) throws -> (status: Int32, output: String) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("notchdo-signing-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let plist = directory.appendingPathComponent("entitlements.plist")
        try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0).write(to: plist)
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            "-c", "source \"$1\"; \"$2\" \"$3\"", "--", Self.script.path,
            helper ? "sparkle_validate_helper_entitlements" : "sparkle_validate_host_entitlements", plist.path
        ]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}
