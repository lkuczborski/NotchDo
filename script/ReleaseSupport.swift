import CryptoKit
import Foundation

/// Offline release metadata and Ed25519 validation. This tool never contacts a server or reads a private key.
@main
enum ReleaseSupport {
    static let namespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    struct Configuration {
        let info: [String: Any]
        let version: String
        let build: Int
        let feed: URL
        let publicKey: Curve25519.Signing.PublicKey
    }

    static func main() {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            guard let command = arguments.first, ["configure", "stage", "validate"].contains(command) else {
                throw Failure("usage: ReleaseSupport configure|stage|validate --info <plist> [options]; see script/release.sh --help")
            }
            var options: [String: String] = [:]
            var index = 1
            while index < arguments.count {
                guard arguments[index].hasPrefix("--"), index + 1 < arguments.count,
                      options[arguments[index]] == nil else { throw Failure("invalid or repeated option") }
                options[arguments[index]] = arguments[index + 1]
                index += 2
            }
            let allowed: Set<String> = ["--info", "--feed-url", "--public-key", "--previous-build", "--previous-appcast", "--version", "--archive", "--signature", "--notes", "--download-url", "--appcast", "--manifest", "--commit"]
            guard Set(options.keys).isSubset(of: allowed) else { throw Failure("unknown option") }
            let infoURL = try path("--info", options)
            var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: infoURL), format: nil) as? [String: Any] ?? [:]
            if command == "configure" {
                if let value = options["--feed-url"] { info["SUFeedURL"] = value }
                if let value = options["--public-key"] { info["SUPublicEDKey"] = value }
            }
            let config = try configuration(info, options)
            switch command {
            case "configure":
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: infoURL, options: .atomic)
                print("Release configuration validated: \(config.version) (\(config.build))")
            case "stage":
                try stage(config, options)
                try validate(config, options)
                print("Staged appcast and archive signature validated; nothing published.")
            default:
                try validate(config, options)
                print("Appcast metadata, archive length, and Ed25519 signature validated.")
            }
        } catch {
            fputs("error: \(error)\n", stderr)
            exit(1)
        }
    }

    static func required(_ key: String, _ options: [String: String]) throws -> String {
        guard let value = options[key], !value.isEmpty else { throw Failure("missing \(key)") }
        return value
    }

    static func path(_ key: String, _ options: [String: String]) throws -> URL {
        URL(fileURLWithPath: try required(key, options))
    }

    static func publicURL(_ text: String) throws -> URL {
        guard let parts = URLComponents(string: text), parts.scheme == "https", let host = parts.host?.lowercased(),
              host.contains("."), !host.hasSuffix("."), parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.port == nil || parts.port == 443,
              !parts.path.isEmpty,
              !host.split(separator: ".").contains(where: { ["example", "invalid", "test", "localhost", "local", "placeholder"].contains(String($0)) }),
              host.range(of: "^[0-9.]+$", options: .regularExpression) == nil,
              !host.contains(":"), let url = parts.url else {
            throw Failure("update URLs must be public HTTPS URLs without credentials, queries, fragments, or placeholder hosts")
        }
        return url
    }

    static func configuration(_ info: [String: Any], _ options: [String: String]) throws -> Configuration {
        guard info["CFBundleIdentifier"] as? String == "com.luku.NotchDo",
              info["CFBundleExecutable"] as? String == "NotchDo",
              info["CFBundleName"] as? String == "NotchDo",
              info["NotchDoDemo"] == nil else { throw Failure("refusing non-production or demo bundle") }
        guard let version = info["CFBundleShortVersionString"] as? String,
              version.range(of: "^[0-9]+(\\.[0-9]+)*$", options: .regularExpression) != nil else { throw Failure("invalid release version") }
        if let expected = options["--version"], expected != "v" + version { throw Failure("release tag does not match Info.plist") }
        guard let buildString = info["CFBundleVersion"] as? String,
              buildString.range(of: "^[1-9][0-9]*$", options: .regularExpression) != nil,
              let build = Int(buildString) else { throw Failure("build must be a positive integer") }
        guard let baseline = Int(options["--previous-build"] ?? "4"), baseline >= 4 else { throw Failure("previous build must be at least 4") }
        var previous = baseline
        if let previousPath = options["--previous-appcast"] {
            let document = try xml(URL(fileURLWithPath: previousPath))
            for item in try document.nodes(forXPath: "/rss/channel/item") {
                guard let item = item as? XMLElement,
                      let value = Int(try child("version", item, sparkle: true)) else { throw Failure("previous appcast has an invalid build") }
                previous = max(previous, value)
            }
        }
        guard build > previous else { throw Failure("release build \(build) must be greater than previous build \(previous)") }
        guard ["14.0", "14.0.0"].contains(info["LSMinimumSystemVersion"] as? String ?? "") else { throw Failure("NotchDo requires minimum macOS 14.0") }
        guard info["SUEnableInstallerLauncherService"] as? Bool == true,
              info["SUEnableDownloaderService"] as? Bool == true,
              info["SUEnableSystemProfiling"] as? Bool == false else { throw Failure("unexpected Sparkle sandbox or profiling configuration") }
        guard info["SURequireSignedFeed"] as? Bool != true else {
            throw Failure("this pipeline signs archives, not feeds; SURequireSignedFeed is unsupported")
        }
        let feed = try publicURL(info["SUFeedURL"] as? String ?? "")
        if let download = options["--download-url"] {
            guard try publicURL(download).lastPathComponent == "NotchDo-v\(version)-macos-universal.zip" else {
                throw Failure("download URL must name the immutable archive for this release version")
            }
        }
        if let notesPath = options["--notes"] {
            let notes = try String(contentsOfFile: notesPath, encoding: .utf8)
            guard !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure("release notes are empty") }
        }
        guard let keyString = info["SUPublicEDKey"] as? String,
              let keyData = Data(base64Encoded: keyString), keyData.count == 32,
              keyData.base64EncodedString() == keyString,
              Set(keyData).count > 1,
              keyString != "pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ=" else {
            throw Failure("SUPublicEDKey must be a real 32-byte Ed25519 public key, not a placeholder or documentation example")
        }
        return Configuration(info: info, version: version, build: build, feed: feed, publicKey: try Curve25519.Signing.PublicKey(rawRepresentation: keyData))
    }

    static func xml(_ url: URL) throws -> XMLDocument {
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8), !text.uppercased().contains("<!DOCTYPE") else { throw Failure("appcast must be UTF-8 XML without a DTD") }
        guard !text.contains("sparkle-signatures:") else { throw Failure("signed feeds require a separate feed-signing pipeline; refusing to preserve a stale signature") }
        let document = try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever)
        guard try document.nodes(forXPath: "/rss/channel").count == 1 else { throw Failure("appcast must have one RSS channel") }
        return document
    }

    static func child(_ name: String, _ parent: XMLElement, sparkle: Bool = false) throws -> String {
        let matches = parent.children?.compactMap { $0 as? XMLElement }.filter {
            $0.localName == name && (sparkle ? $0.uri == namespace : ($0.uri ?? "").isEmpty)
        } ?? []
        guard matches.count == 1, let value = matches.first?.stringValue, !value.isEmpty else { throw Failure("expected one \(name) element") }
        return value
    }

    static func element(_ name: String, _ value: String, sparkle: Bool = false) -> XMLElement {
        let node = XMLElement(name: sparkle ? "sparkle:" + name : name, stringValue: value)
        if sparkle { node.uri = namespace }
        return node
    }

    static func stage(_ config: Configuration, _ options: [String: String]) throws {
        let archiveURL = try path("--archive", options)
        let archive = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        let signature = try String(contentsOf: path("--signature", options), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        try verify(signature, archive: archive, config: config)
        let download = try publicURL(required("--download-url", options))
        guard download.lastPathComponent == archiveURL.lastPathComponent else { throw Failure("download URL must name the staged archive") }
        let notes = try String(contentsOf: path("--notes", options), encoding: .utf8)
        guard !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure("release notes are empty") }
        let document: XMLDocument
        let channel: XMLElement
        if let previous = options["--previous-appcast"] {
            document = try xml(URL(fileURLWithPath: previous))
            channel = try document.nodes(forXPath: "/rss/channel")[0] as! XMLElement
            document.rootElement()?.addNamespace(XMLNode.namespace(withName: "sparkle", stringValue: namespace) as! XMLNode)
        } else {
            let rss = XMLElement(name: "rss")
            rss.addAttribute(XMLNode.attribute(withName: "version", stringValue: "2.0") as! XMLNode)
            rss.addNamespace(XMLNode.namespace(withName: "sparkle", stringValue: namespace) as! XMLNode)
            channel = XMLElement(name: "channel")
            channel.addChild(element("title", "NotchDo Updates"))
            channel.addChild(element("link", config.feed.absoluteString))
            channel.addChild(element("description", "NotchDo for macOS"))
            rss.addChild(channel)
            document = XMLDocument(rootElement: rss)
        }
        let item = XMLElement(name: "item")
        item.addChild(element("title", "NotchDo \(config.version)"))
        item.addChild(element("version", String(config.build), sparkle: true))
        item.addChild(element("shortVersionString", config.version, sparkle: true))
        item.addChild(element("minimumSystemVersion", "14.0.0", sparkle: true))
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT: 0)
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        item.addChild(element("pubDate", date.string(from: Date())))
        let description = element("description", notes)
        description.addAttribute(XMLNode.attribute(withName: "sparkle:format", uri: namespace, stringValue: "plain-text") as! XMLNode)
        item.addChild(description)
        let enclosure = XMLElement(name: "enclosure")
        for (key, value) in ["url": download.absoluteString, "length": String(archive.count), "type": "application/octet-stream"] {
            enclosure.addAttribute(XMLNode.attribute(withName: key, stringValue: value) as! XMLNode)
        }
        enclosure.addAttribute(XMLNode.attribute(withName: "sparkle:edSignature", uri: namespace, stringValue: signature) as! XMLNode)
        item.addChild(enclosure)
        channel.insertChild(item, at: 0)
        document.characterEncoding = "UTF-8"
        document.version = "1.0"
        try document.xmlData(options: .nodePrettyPrint).write(to: path("--appcast", options), options: .atomic)
        let manifest: [String: Any] = [
            "bundleIdentifier": "com.luku.NotchDo", "version": config.version, "build": config.build,
            "minimumSystemVersion": "14.0.0", "feedURL": config.feed.absoluteString,
            "archiveURL": download.absoluteString, "archive": archiveURL.lastPathComponent,
            "archiveBytes": archive.count, "sha256": SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined(),
            "edSignature": signature, "sourceCommit": options["--commit"] ?? "unknown",
            "archiveLayout": "NotchDo.app at archive root; licenses inside Contents/Resources",
            "publicationState": "staged; upload immutable archive first, verify its bytes, publish appcast last",
            "feedOwnershipVerified": false, "isolatedUpdateRehearsalVerified": false
        ]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]).write(to: path("--manifest", options), options: .atomic)
    }

    static func verify(_ signature: String, archive: Data, config: Configuration) throws {
        guard let bytes = Data(base64Encoded: signature), bytes.count == 64,
              config.publicKey.isValidSignature(bytes, for: archive) else { throw Failure("archive Ed25519 signature does not match SUPublicEDKey") }
    }

    static func validate(_ config: Configuration, _ options: [String: String]) throws {
        let document = try xml(path("--appcast", options))
        let items = try document.nodes(forXPath: "/rss/channel/item").compactMap { $0 as? XMLElement }
        let matches = try items.filter { try child("version", $0, sparkle: true) == String(config.build) }
        guard matches.count == 1, let item = matches.first else { throw Failure("appcast must contain this build exactly once") }
        guard try child("shortVersionString", item, sparkle: true) == config.version,
              try child("minimumSystemVersion", item, sparkle: true) == "14.0.0" else { throw Failure("appcast version or macOS minimum mismatch") }
        guard let description = item.elements(forName: "description").first,
              description.attribute(forLocalName: "format", uri: namespace)?.stringValue == "plain-text",
              !(description.stringValue ?? "").isEmpty,
              item.children?.contains(where: { $0.localName == "releaseNotesLink" }) == false else {
            throw Failure("appcast must use embedded plain-text release notes for Downloader XPC")
        }
        let enclosures = item.elements(forName: "enclosure")
        guard enclosures.count == 1, let enclosure = enclosures.first,
              let urlString = enclosure.attribute(forName: "url")?.stringValue,
              let length = enclosure.attribute(forName: "length")?.stringValue,
              let signature = enclosure.attribute(forLocalName: "edSignature", uri: namespace)?.stringValue else { throw Failure("missing enclosure metadata") }
        let download = try publicURL(urlString)
        let archiveURL = try path("--archive", options)
        let archive = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
        guard download.lastPathComponent == archiveURL.lastPathComponent,
              Int(length) == archive.count else { throw Failure("enclosure URL or archive length mismatch") }
        try verify(signature, archive: archive, config: config)
    }
}
