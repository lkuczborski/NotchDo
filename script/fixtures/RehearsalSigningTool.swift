import CryptoKit
import Foundation

/// Disposable fixture keys only. No Keychain access and no production signing.
@main
enum RehearsalSigningTool {
    static func main() throws {
        let args = CommandLine.arguments
        let directory = URL(fileURLWithPath: args[2])
        let keyURL = directory.appendingPathComponent("ephemeral-private-key")
        if args[1] == "key" {
            let key = Curve25519.Signing.PrivateKey()
            guard FileManager.default.createFile(atPath: keyURL.path, contents: key.rawRepresentation,
                                                 attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try Data(key.publicKey.rawRepresentation.base64EncodedString().utf8).write(to: directory.appendingPathComponent("public-key.txt"))
            return
        }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: keyURL))
        let archive = directory.appendingPathComponent("NotchDo-Update-Rehearsal-v2.zip")
        let data = try Data(contentsOf: archive)
        let signature = try key.signature(for: data).base64EncodedString()
        let port = args[3]
        let template = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
        <title>Isolated NotchDo Update Rehearsal</title><item><title>Fictional version 2</title>
        <sparkle:version>2</sparkle:version><sparkle:shortVersionString>0.0.2</sparkle:shortVersionString>
        <sparkle:minimumSystemVersion>14.0.0</sparkle:minimumSystemVersion>
        <description sparkle:format="plain-text">Fictional update. Verify the saved note and preference after relaunch.</description>
        <enclosure url="http://127.0.0.1:\(port)/NotchDo-Update-Rehearsal-v2.zip" sparkle:edSignature="\(signature)" length="\(data.count)" type="application/octet-stream"/>
        </item></channel></rss>
        """
        func write(_ name: String, _ content: String) throws {
            try Data(content.utf8).write(to: directory.appendingPathComponent(name))
        }
        try write("appcast.xml", template)
        try write("available.xml", template)
        try write("no-update.xml", template.replacingOccurrences(of: "<sparkle:version>2</sparkle:version>", with: "<sparkle:version>1</sparkle:version>"))
        try write("missing-archive.xml", template.replacingOccurrences(of: "v2.zip", with: "missing.zip"))
        try write("invalid-signature.xml", template.replacingOccurrences(of: signature, with: Data(repeating: 0, count: 64).base64EncodedString()))
        var corrupt = data
        corrupt[0] ^= 1
        try corrupt.write(to: directory.appendingPathComponent("NotchDo-Update-Rehearsal-corrupt.zip"))
        try write("corrupt-archive.xml", template.replacingOccurrences(of: "v2.zip", with: "corrupt.zip"))
        try write("malformed.xml", "this is not XML")
        try FileManager.default.removeItem(at: keyURL)
    }
}
