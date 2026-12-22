import Foundation

enum UpdaterConfiguration {
    static func validate(bundleIdentifier: String?, info: [String: Any]) throws {
        guard bundleIdentifier == "com.luku.NotchDo" else {
            throw failure("This app is not a production update target.")
        }
        guard let feed = info["SUFeedURL"] as? String,
              let url = URLComponents(string: feed), url.scheme == "https",
              let host = url.host, !host.isEmpty, !host.hasSuffix(".invalid"),
              host != "example.com", host != "localhost",
              url.user == nil, url.password == nil else {
            throw failure("This build has no configured secure update feed.")
        }
        guard let key = info["SUPublicEDKey"] as? String,
              let data = Data(base64Encoded: key), data.count == 32,
              Set(data).count > 1 else {
            throw failure("This build has no configured update verification key.")
        }
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NotchDo.UpdaterConfiguration", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
