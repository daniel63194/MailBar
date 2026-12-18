import Foundation
import Observation

/// The senders the user marked as important (VIP) or doesn't want to see here (muted).
/// An entry is a full address ("jane@example.com") or a whole domain ("@example.com").
@MainActor
@Observable
final class PeopleStore {
    private(set) var vips: [String]
    private(set) var muted: [String]
    /// Senders whose messages may load pictures from the internet without asking.
    private(set) var trusted: [String]

    /// For each account, how often the verdict on the sender of a message that was opened
    /// stood in each place (`place(of:)`; "none" for a message without such a header). It
    /// changes when a message is opened; nothing on screen follows it live.
    @ObservationIgnored private(set) var authServers: [String: [String: Int]]
    /// The messages already counted since the app started, so that reading one twice does
    /// not count it twice.
    @ObservationIgnored private var counted: Set<String> = []

    @ObservationIgnored private let defaults: UserDefaults
    private static let vipKey = "vipSenders"
    private static let mutedKey = "mutedSenders"
    private static let trustedKey = "remoteContentSenders"
    private static let authServersKey = "authPlaces"
    /// Where the count was kept while only the topmost header of a message was looked at
    /// (before 1.2). What it counted is not what is counted now, so it is not carried over.
    private static let earlierAuthServersKey = "authServers"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        vips = (defaults.stringArray(forKey: Self.vipKey) ?? []).compactMap(Self.normalize).sorted()
        muted = (defaults.stringArray(forKey: Self.mutedKey) ?? []).compactMap(Self.normalize).sorted()
        trusted = (defaults.stringArray(forKey: Self.trustedKey) ?? []).compactMap(Self.normalize).sorted()
        authServers = (defaults.dictionary(forKey: Self.authServersKey) as? [String: [String: Int]]) ?? [:]
        if defaults.object(forKey: Self.earlierAuthServersKey) != nil {
            defaults.removeObject(forKey: Self.earlierAuthServersKey)
        }
    }

    // MARK: Which server speaks for an account's provider

    /// A provider puts its verdict on top of every message it delivers, always in the same
    /// place: in its one header, or so many headers down from the top among its own. A header
    /// a sender wrote themselves can only stand there where the provider writes none. So the
    /// place where the verdict of nearly all of an account's mail has stood is the
    /// provider's, and a verdict found anywhere else is not believed. Until enough messages
    /// were seen to tell, none is.
    static let messagesToLearnFrom = 8

    /// Counts where the message's verdict stands (`MailAuth.Verdict.server`) for its account.
    /// `server` is nil when the message has no Authentication-Results header at all.
    func noteAuthServer(_ server: String?, account: String, message key: String) {
        guard !account.isEmpty, counted.insert(key).inserted else { return }
        var tally = authServers[account] ?? [:]
        tally[Self.place(of: server), default: 0] += 1
        // Old habits fade, so that a provider that changes its server's name is learnt anew;
        // and the list of names never grows without end.
        if tally.values.reduce(0, +) > 240 {
            tally = tally.mapValues { $0 / 2 }.filter { $0.value > 0 }
        }
        if tally.count > 16 {
            tally = Dictionary(uniqueKeysWithValues: tally.sorted { $0.value > $1.value }.prefix(16).map { ($0.key, $0.value) })
        }
        authServers[account] = tally
        defaults.set(authServers, forKey: Self.authServersKey)
    }

    /// True when a verdict standing where `server` says stands where the verdicts of at least
    /// four in five of the account's messages stood, once enough of them were seen.
    func speaksForProvider(_ server: String?, account: String) -> Bool {
        guard let server, let tally = authServers[account] else { return false }
        let total = tally.values.reduce(0, +)
        guard total >= Self.messagesToLearnFrom, let seen = tally[Self.place(of: server)] else { return false }
        return seen * 5 >= total * 4
    }

    /// Forgets what was learnt about the accounts' servers.
    func forgetAuthServers() {
        authServers = [:]
        counted = []
        defaults.removeObject(forKey: Self.authServersKey)
    }

    /// Under which name a message is counted: where its verdict stands, or "none" for a
    /// message without such a header. The prefix keeps a server that calls itself "none"
    /// apart from that.
    ///
    /// Each server counts as the provider it belongs to, the last two parts of its name:
    /// a provider whose machines each sign with a name of their own is still one provider.
    /// This is for telling the usual from the unusual, not for telling friend from foe: a
    /// sender who writes a header writes whatever name they like into it.
    static func place(of server: String?) -> String {
        guard let server else { return "none" }
        return "s:" + server.split(separator: ">", omittingEmptySubsequences: false)
            .map { $0.split(separator: ".").suffix(2).joined(separator: ".") }
            .joined(separator: ">")
    }

    func isVIP(_ address: String) -> Bool { Self.contains(vips, address) }
    func isMuted(_ address: String) -> Bool { Self.contains(muted, address) }
    func isTrusted(_ address: String) -> Bool { Self.contains(trusted, address) }

    /// Returns false when `entry` is neither an address nor a domain.
    @discardableResult
    func setVIP(_ entry: String, _ on: Bool) -> Bool {
        guard let entry = Self.normalize(entry) else { return false }
        vips = Self.updated(vips, entry, on)
        if on { muted = Self.updated(muted, entry, false) }
        save()
        return true
    }

    @discardableResult
    func setMuted(_ entry: String, _ on: Bool) -> Bool {
        guard let entry = Self.normalize(entry) else { return false }
        muted = Self.updated(muted, entry, on)
        if on { vips = Self.updated(vips, entry, false) }
        save()
        return true
    }

    @discardableResult
    func setTrusted(_ entry: String, _ on: Bool) -> Bool {
        guard let entry = Self.normalize(entry) else { return false }
        trusted = Self.updated(trusted, entry, on)
        save()
        return true
    }

    func clearTrusted() {
        trusted = []
        save()
    }

    private func save() {
        defaults.set(vips, forKey: Self.vipKey)
        defaults.set(muted, forKey: Self.mutedKey)
        defaults.set(trusted, forKey: Self.trustedKey)
    }

    private static func updated(_ list: [String], _ entry: String, _ on: Bool) -> [String] {
        var set = Set(list)
        if on { set.insert(entry) } else { set.remove(entry) }
        return set.sorted()
    }

    /// "  Jane@Example.com " -> "jane@example.com"; "@Example.com" stays a domain entry;
    /// anything that isn't one of the two gives nil.
    nonisolated static func normalize(_ entry: String) -> String? {
        let text = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.contains(" "), let at = text.firstIndex(of: "@") else { return nil }
        let domain = text[text.index(after: at)...]
        guard domain.contains("."), !domain.hasPrefix("."), !domain.hasSuffix("."), !domain.contains("@") else {
            return nil
        }
        return text
    }

    nonisolated static func contains(_ entries: [String], _ address: String) -> Bool {
        let address = address.lowercased()
        guard !address.isEmpty else { return false }
        return entries.contains { entry in
            entry.hasPrefix("@") ? address.hasSuffix(entry) : address == entry
        }
    }
}
