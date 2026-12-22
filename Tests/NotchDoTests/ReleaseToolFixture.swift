import CryptoKit
import Foundation

/// Only temporary files and deterministic test keys; never reads Keychain or opens an app.
struct ReleaseToolFixture {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let compiledTool: Result<URL, Error> = Result {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("notchdo-release-tool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let executable = directory.appendingPathComponent("release-support")
        let result = try run(URL(fileURLWithPath: "/usr/bin/xcrun"), [
            "swiftc", "-parse-as-library", "-module-cache-path", directory.appendingPathComponent("cache").path,
            repository.appendingPathComponent("script/ReleaseSupport.swift").path, "-o", executable.path
        ])
        guard result.status == 0 else { throw CocoaError(.executableNotLoadable, userInfo: [NSLocalizedDescriptionKey: result.output]) }
        return executable
    }

    let directory: URL
    let privateKey: Curve25519.Signing.PrivateKey
    var info: [String: Any]

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("notchdo-release-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        privateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(0..<32))
        info = [
            "CFBundleIdentifier": "com.luku.NotchDo", "CFBundleName": "NotchDo", "CFBundleExecutable": "NotchDo",
            "CFBundleShortVersionString": "0.4.0", "CFBundleVersion": "5", "LSMinimumSystemVersion": "14.0",
            "SUEnableInstallerLauncherService": true, "SUEnableDownloaderService": true, "SUEnableSystemProfiling": false,
            "SUFeedURL": "https://notchdo.app/appcast.xml", "SUPublicEDKey": privateKey.publicKey.rawRepresentation.base64EncodedString()
        ]
        try Data("fictional archive bytes; never installed".utf8).write(to: file("NotchDo-v0.4.0-macos-universal.zip"))
        try Data("Fictional release notes: <markup> & punctuation remain plain text.".utf8).write(to: file("notes.txt"))
        let archive = try Data(contentsOf: file("NotchDo-v0.4.0-macos-universal.zip"))
        try Data(privateKey.signature(for: archive).base64EncodedString().utf8).write(to: file("signature.txt"))
    }

    func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
    func remove() { try? FileManager.default.removeItem(at: directory) }

    func command(_ command: String, extra: [String] = []) throws -> (status: Int32, output: String) {
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: file("Info.plist"))
        var args = [command, "--info", file("Info.plist").path]
        if command != "configure" {
            args += ["--archive", file("NotchDo-v0.4.0-macos-universal.zip").path, "--appcast", file("appcast.xml").path]
        }
        if command == "stage" {
            args += [
                "--signature", file("signature.txt").path, "--notes", file("notes.txt").path,
                "--download-url", "https://github.com/lukus/NotchDo/releases/download/v0.4.0/NotchDo-v0.4.0-macos-universal.zip",
                "--manifest", file("publication.json").path
            ]
        }
        return try Self.run(Self.compiledTool.get(), args + extra)
    }

    static func run(_ executable: URL, _ args: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
