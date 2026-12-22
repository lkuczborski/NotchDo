import CryptoKit
import Foundation
import Testing

@Suite(.serialized)
struct ReleaseToolTests {
    @Test func stagedArchiveSignatureAndPlainTextNotesRoundTrip() throws {
        let fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        let stage = try fixture.command("stage")
        #expect(stage.status == 0, Comment(rawValue: stage.output))
        let validate = try fixture.command("validate")
        #expect(validate.status == 0, Comment(rawValue: validate.output))
        let xml = try String(contentsOf: fixture.file("appcast.xml"), encoding: .utf8)
        #expect(xml.contains("14.0.0"))
        #expect(xml.contains("plain-text"))
        #expect(xml.contains("&lt;markup&gt;"))
        let manifest = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture.file("publication.json"))) as? [String: Any])
        #expect(manifest["isolatedUpdateRehearsalVerified"] as? Bool == false)
        #expect(manifest["build"] as? Int == 5)
    }

    @Test(arguments: ["4", "3", "not-a-build"])
    func rejectsNonIncreasingOrInvalidBuilds(_ build: String) throws {
        var fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        fixture.info["CFBundleVersion"] = build
        #expect(try fixture.command("configure").status != 0)
    }

    @Test(arguments: ["http://notchdo.app/appcast.xml", "https://example.com/appcast.xml", "https://127.0.0.1/appcast.xml", "https://user:secret@notchdo.app/appcast.xml", "https://notchdo.app/appcast.xml?token=secret"])
    func rejectsUnsafeFeedURLs(_ feed: String) throws {
        var fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        fixture.info["SUFeedURL"] = feed
        #expect(try fixture.command("configure").status != 0)
    }

    @Test func rejectsDemoAndMissingPublicConfiguration() throws {
        var fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        fixture.info["CFBundleIdentifier"] = "com.luku.NotchDo.Demo"
        #expect(try fixture.command("configure").status != 0)
        fixture.info["CFBundleIdentifier"] = "com.luku.NotchDo"
        fixture.info.removeValue(forKey: "SUPublicEDKey")
        #expect(try fixture.command("configure").status != 0)
        fixture.info["SUPublicEDKey"] = Data(repeating: 0, count: 32).base64EncodedString()
        #expect(try fixture.command("configure").status != 0)
        fixture.info["SUPublicEDKey"] = "pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ="
        #expect(try fixture.command("configure").status != 0)
        fixture.info["SUPublicEDKey"] = fixture.privateKey.publicKey.rawRepresentation.base64EncodedString()
        fixture.info.removeValue(forKey: "SUFeedURL")
        #expect(try fixture.command("configure").status != 0)
    }

    @Test func rejectsWrongAssetOrEmptyNotesBeforeSigning() throws {
        let fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        #expect(try fixture.command("configure", extra: ["--download-url", "https://notchdo.app/wrong.zip"]).status != 0)
        try Data("   \n".utf8).write(to: fixture.file("empty.txt"))
        #expect(try fixture.command("configure", extra: ["--notes", fixture.file("empty.txt").path]).status != 0)
    }

    @Test func rejectsCorruptArchivesAndMismatchedKeys() throws {
        var fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        #expect(try fixture.command("stage").status == 0)
        let archiveURL = fixture.file("NotchDo-v0.4.0-macos-universal.zip")
        var bytes = try Data(contentsOf: archiveURL)
        bytes[0] ^= 1 // Same length: signature verification, not just length, must fail.
        try bytes.write(to: archiveURL)
        #expect(try fixture.command("validate").status != 0)
        bytes[0] ^= 1
        try bytes.write(to: archiveURL)
        let otherKey = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(32..<64))
        fixture.info["SUPublicEDKey"] = otherKey.publicKey.rawRepresentation.base64EncodedString()
        #expect(try fixture.command("stage").status != 0)
    }

    @Test func rejectsMalformedFeedAndLengthMismatch() throws {
        let fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        #expect(try fixture.command("stage").status == 0)
        let feed = fixture.file("appcast.xml")
        let xml = try String(contentsOf: feed, encoding: .utf8)
        // Use XML editing so the test does not depend on the fixture byte length.
        let document = try XMLDocument(xmlString: xml)
        let enclosure = try #require(document.nodes(forXPath: "/rss/channel/item/enclosure").first as? XMLElement)
        enclosure.attribute(forName: "length")?.stringValue = "1"
        try document.xmlData().write(to: feed)
        #expect(try fixture.command("validate").status != 0)
        try Data("not XML".utf8).write(to: feed)
        #expect(try fixture.command("validate").status != 0)
    }

    @Test func refusesRequiredSignedFeedAndStaleFeedSignatures() throws {
        var fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        fixture.info["SURequireSignedFeed"] = true
        #expect(try fixture.command("configure").status != 0)
        fixture.info["SURequireSignedFeed"] = false
        #expect(try fixture.command("stage").status == 0)
        let feed = try String(contentsOf: fixture.file("appcast.xml"), encoding: .utf8)
        try Data((feed + "\n<!-- sparkle-signatures:\nedSignature: stale\nlength: 1\n-->\n").utf8).write(to: fixture.file("previous.xml"))
        fixture.info["CFBundleVersion"] = "6"
        #expect(try fixture.command("stage", extra: ["--previous-appcast", fixture.file("previous.xml").path]).status != 0)
    }

    @Test func preservesPriorItemsAndRequiresNewerBuildThanFeed() throws {
        var fixture = try ReleaseToolFixture()
        defer { fixture.remove() }
        #expect(try fixture.command("stage").status == 0)
        try FileManager.default.copyItem(at: fixture.file("appcast.xml"), to: fixture.file("previous.xml"))
        let previous = ["--previous-appcast", fixture.file("previous.xml").path]
        #expect(try fixture.command("configure", extra: previous).status != 0)
        fixture.info["CFBundleVersion"] = "6"
        let stage = try fixture.command("stage", extra: previous)
        #expect(stage.status == 0, Comment(rawValue: stage.output))
        let document = try XMLDocument(contentsOf: fixture.file("appcast.xml"))
        #expect(try document.nodes(forXPath: "/rss/channel/item").count == 2)
    }
}
