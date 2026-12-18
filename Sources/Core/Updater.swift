import Foundation

/// Looks for a newer version at the address given in Config/product.conf, if there is one.
/// The feed is a small JSON file: {"version": "1.1", "url": "https://…", "notes": "…"}
struct UpdateInfo: Codable, Equatable {
    var version: String
    var url: URL
    var notes: String?
}

enum Updater {
    /// The newer version on offer, or nil when this one is current.
    static func check(feed: URL, currentVersion: String, session: URLSession = .shared) async throws -> UpdateInfo? {
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await session.data(for: request)
        return newer(in: data, than: currentVersion)
    }

    static func newer(in data: Data, than currentVersion: String) -> UpdateInfo? {
        guard let info = try? JSONDecoder().decode(UpdateInfo.self, from: data),
              info.url.scheme == "https",
              Version.isNewer(info.version, than: currentVersion) else { return nil }
        return info
    }
}
