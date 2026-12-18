import Foundation
import Observation

/// A reply that was started in MailBar and has not gone out.
struct ReplyDraft: Codable, Equatable {
    enum SendState: String, Codable {
        /// Still being written.
        case writing
        /// Handed to Mail without an answer coming back (MailBar quit, Mail hung): it may or
        /// may not have been sent.
        case unconfirmed
        /// Mail refused it; `failure` says why.
        case failed

        /// A state this version does not know was written by a later one. The careful
        /// reading is that the reply may have gone out.
        init(from decoder: Decoder) throws {
            let name = try decoder.singleValueContainer().decode(String.self)
            self = SendState(rawValue: name) ?? .unconfirmed
        }
    }

    /// Stable key of the message being answered.
    var messageKey: String
    var text: String
    var replyAll: Bool
    var includeOriginal: Bool
    var updated: Date
    var sendState: SendState = .writing
    var failure: String?
    /// The message being answered, as it was when the reply was written: enough to list the
    /// draft and to open it, also after the message has left the list.
    var message: MailMessage?
    /// Whether Mail already showed the message as answered when this reply was handed over.
    /// If it didn't then and does now, the reply went out.
    var answeredBefore: Bool?
    /// Set from the moment Send is pressed until the reply is handed to Mail or taken back.
    /// A draft that is read from disk with this set was not sent: MailBar was gone first.
    var isWaiting: Bool?
    /// Set once another message that would pass for the one this reply was written under
    /// (same account, same second, same sender, subject and Message-ID) was in the inbox at
    /// the same time as it. The two were then certainly two messages, and when the first is
    /// gone the other is not taken for it come back under a new number: the draft stays with
    /// the message as it was.
    var hasTwin: Bool?
    /// The addresses the composer showed as recipients when Send was last pressed: whom a
    /// reply that did not go out, or may have, was for (a Reply-To can send it elsewhere than
    /// to the sender).
    var sentTo: [String]?

    var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// True when the reply was sent off once and that did not end well.
    var hasProblem: Bool { sendState != .writing }

    /// True when this draft was written under `message`, and not under another message that
    /// carries the same Message-ID: that is a text its sender chose, and anybody who has seen
    /// one message can send another with the same one.
    ///
    /// The draft remembers its message by the number Mail gave it. Mail gives a message a new
    /// number when it is moved away and comes back; `originalIsGone` says that the remembered
    /// number is no longer in the inbox, and the message is then known by what it kept: its
    /// account, and the second it arrived in, which no sender chooses.
    func answers(_ message: MailMessage, originalIsGone: Bool) -> Bool {
        guard messageKey == message.stableKey else { return false }
        // A draft that remembers no message was not written by this version.
        guard let own = self.message else { return true }
        if own.id == message.id { return true }
        return originalIsGone && hasTwin != true && passesFor(message)
    }

    /// True when `message` is another message that carries everything the one this reply
    /// was written under kept: its account, the second it arrived in, its sender and subject.
    private func passesFor(_ message: MailMessage) -> Bool {
        guard let own = self.message, messageKey == message.stableKey else { return false }
        return message.passes(for: own)
    }

    /// True when `messages` hold the message this reply was written under and, beside it,
    /// another that would pass for it (see `hasTwin`).
    func seesTwin(in messages: [MailMessage]) -> Bool {
        guard let own = self.message, messages.contains(where: { $0.id == own.id }) else { return false }
        return messages.contains(where: passesFor)
    }

    /// A draft with nothing written in it is no draft, with one exception: a reply that may
    /// already have gone out keeps its mark until it is sent again or thrown away. Emptying
    /// the editor to write it anew must not make the question go away.
    var isWorthKeeping: Bool { !isBlank || sendState == .unconfirmed }
}

/// Writes files that only this user can read, replacing the old file in one step.
enum PrivateFile {
    /// `durable` comes back only when the bytes are on the disk itself and no longer in a
    /// cache on the way there. It takes a moment, and is for the few writes that something
    /// relies on even after a power cut.
    @discardableResult
    static func write(_ data: Data, to url: URL, durable: Bool = false) -> Bool {
        let folder = url.deletingLastPathComponent()
        let temporary = folder.appendingPathComponent("." + url.lastPathComponent + "." + UUID().uuidString)
        // Created with its final permissions: the content is never readable by anyone else,
        // not even for a moment.
        let file = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard file >= 0 else { return false }
        var written = fchmod(file, 0o600) == 0
        if written {
            written = data.withUnsafeBytes { bytes -> Bool in
                var offset = 0
                while offset < bytes.count {
                    let count = Darwin.write(file, bytes.baseAddress! + offset, bytes.count - offset)
                    if count < 0 {
                        if errno == EINTR { continue }
                        return false
                    }
                    offset += count
                }
                return true
            }
        }
        if written, durable { written = reachesDisk(file) }
        if close(file) != 0 { written = false }
        if written, rename(temporary.path, url.path) == 0 {
            if durable {
                // The new name is part of the folder, which has its own way to the disk.
                let directory = open(folder.path, O_RDONLY | O_CLOEXEC)
                if directory >= 0 {
                    _ = reachesDisk(directory)
                    close(directory)
                }
            }
            return true
        }
        try? FileManager.default.removeItem(at: temporary)
        return false
    }

    /// Asks the disk itself to have what was written; where a volume can't be asked that, the
    /// system's own promise has to do.
    private static func reachesDisk(_ descriptor: Int32) -> Bool {
        fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0
    }
}

/// The replies in progress, one per message. They are written to disk as they are typed, so
/// closing the popover, quitting or a crash never loses what was written.
@MainActor
@Observable
final class DraftStore {
    /// The messages that have a draft. This changes only when a draft appears or goes away,
    /// so the list is not redrawn at every keystroke.
    private(set) var keys: Set<String> = []
    /// The drafts that were sent off once without that ending well.
    private(set) var problemKeys: Set<String> = []
    /// Where a drafts file that could not be read, in whole or in part, was put at this
    /// start, so that nothing in it is lost.
    private(set) var damagedCopy: URL?
    /// True while such copies exist on disk, from this start or an earlier one.
    private(set) var hasUnreadableCopies = false
    /// True while the drafts could not be written to disk (a full disk, a folder that is
    /// gone). What is written is then only kept in memory; the write is tried again.
    private(set) var saveFailed = false

    @ObservationIgnored private var drafts: [String: ReplyDraft] = [:]
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var isDirty = false
    /// True when the file as it stands was written through to the disk itself.
    @ObservationIgnored private var isOnDisk = false
    #if DEBUG
    /// For the tests: writing fails, as it does on a full disk.
    @ObservationIgnored var failsToWrite = false
    /// For the tests: how long after a failed write the next one is tried.
    @ObservationIgnored var retryDelay: TimeInterval = DraftStore.retryAfter
    #else
    private let retryDelay: TimeInterval = DraftStore.retryAfter
    #endif

    /// A draft nobody touched for this long is dropped.
    static let keepFor: TimeInterval = 120 * 86_400
    static let limit = 200
    /// How long after a write that failed the next one is tried.
    static let retryAfter: TimeInterval = 10

    /// One entry of the drafts file; nil when this version cannot read it.
    private struct Entry: Decodable {
        var draft: ReplyDraft?
        init(from decoder: Decoder) throws { draft = try? ReplyDraft(from: decoder) }
    }

    init(fileURL: URL?, now: Date = Date()) {
        self.fileURL = fileURL
        guard let fileURL else { return }
        defer { hasUnreadableCopies = !Self.unreadableCopies(near: fileURL).isEmpty }
        guard let data = try? Data(contentsOf: fileURL) else { return }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            // Somebody's unsent words may be in there. The file is kept under another name
            // instead of being written over by the next draft.
            damagedCopy = Self.setAside(fileURL, now: now, moving: true)
            return
        }
        var rewrite = false
        if entries.contains(where: { $0.draft == nil }) {
            // An entry that can't be read costs that one draft, not the others. The file as
            // it was is kept under another name before it is written again without the entry.
            damagedCopy = Self.setAside(fileURL, now: now, moving: false)
            rewrite = damagedCopy != nil
        }
        let kept = entries.compactMap(\.draft)
            .filter { $0.isWorthKeeping && now.timeIntervalSince($0.updated) < Self.keepFor }
            .sorted { $0.updated > $1.updated }
            .prefix(Self.limit)
        for var draft in kept where drafts[draft.messageKey] == nil {
            if draft.isWaiting != nil {
                // Send was pressed, and MailBar was gone before the reply was handed to Mail:
                // a crash, a power cut, a forced quit. It was not sent, and the draft says so.
                draft.isWaiting = nil
                if draft.sendState == .writing {
                    draft.sendState = .failed
                    draft.failure = L("MailBar was closed before this reply was sent, so it wasn't sent.")
                }
                rewrite = true
            }
            drafts[draft.messageKey] = draft
        }
        keys = Set(drafts.keys)
        problemKeys = Set(drafts.values.filter(\.hasProblem).map(\.messageKey))
        if rewrite {
            isDirty = true
            flush()
        }
    }

    /// Keeps the drafts file as it is under another name: moved there, or copied when the
    /// file itself stays in use. nil when that did not work.
    private static func setAside(_ fileURL: URL, now: Date, moving: Bool) -> URL? {
        let folder = fileURL.deletingLastPathComponent()
        var stamp = Int(now.timeIntervalSince1970)
        var copy = folder.appendingPathComponent("\(unreadablePrefix)\(stamp).json")
        while FileManager.default.fileExists(atPath: copy.path) {
            stamp += 1
            copy = folder.appendingPathComponent("\(unreadablePrefix)\(stamp).json")
        }
        if moving {
            guard rename(fileURL.path, copy.path) == 0 else { return nil }
        } else {
            guard (try? FileManager.default.copyItem(at: fileURL, to: copy)) != nil else { return nil }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
        return copy
    }

    private static let unreadablePrefix = "drafts-unreadable-"

    /// Every file next to the drafts file that holds reply text and is not the drafts file:
    /// the copies set aside above, and what a write that was cut short left behind.
    static func unreadableCopies(near fileURL: URL) -> [URL] {
        let folder = fileURL.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names
            .filter { ($0.hasPrefix(unreadablePrefix) && $0.hasSuffix(".json")) || $0.hasPrefix("." + fileURL.lastPathComponent + ".") }
            .sorted()
            .map { folder.appendingPathComponent($0) }
    }

    /// The newest of the copies that could not be read, to show it in the Finder.
    var newestUnreadableCopy: URL? {
        guard let fileURL else { return nil }
        return Self.unreadableCopies(near: fileURL).last { $0.lastPathComponent.hasPrefix(Self.unreadablePrefix) }
    }

    var count: Int { drafts.count }

    /// Every draft, the one touched last first.
    var all: [ReplyDraft] { drafts.values.sorted { $0.updated > $1.updated } }

    func draft(for key: String) -> ReplyDraft? { drafts[key] }

    func has(_ key: String) -> Bool { keys.contains(key) }

    /// Keeps the draft, or forgets it when there is nothing in it worth keeping.
    func save(_ draft: ReplyDraft) {
        guard draft.isWorthKeeping else {
            remove(draft.messageKey)
            return
        }
        guard drafts[draft.messageKey] != draft else { return }
        drafts[draft.messageKey] = draft
        if !keys.contains(draft.messageKey) { keys.insert(draft.messageKey) }
        if draft.hasProblem != problemKeys.contains(draft.messageKey) {
            if draft.hasProblem { problemKeys.insert(draft.messageKey) } else { problemKeys.remove(draft.messageKey) }
        }
        scheduleSave()
    }

    /// Marks the drafts whose message is among `messages` with a twin beside it (see
    /// `ReplyDraft.hasTwin`). Called whenever the messages the inbox holds change.
    func noteTwins(in messages: [MailMessage]) {
        let unmarked = drafts.values.filter { $0.hasTwin != true && $0.message != nil }
        guard !unmarked.isEmpty else { return }
        let wanted = Set(unmarked.map(\.messageKey))
        let byKey = Dictionary(grouping: messages.filter { wanted.contains($0.stableKey) }, by: \.stableKey)
        var marked = false
        for var draft in unmarked {
            guard let same = byKey[draft.messageKey], same.count > 1, draft.seesTwin(in: same) else { continue }
            draft.hasTwin = true
            drafts[draft.messageKey] = draft
            marked = true
        }
        if marked { scheduleSave() }
    }

    func remove(_ key: String) {
        guard drafts.removeValue(forKey: key) != nil else { return }
        keys.remove(key)
        problemKeys.remove(key)
        scheduleSave()
    }

    /// Forgets every draft, on disk too, with the copies of drafts that could not be read:
    /// they hold what somebody wrote as well.
    func removeAll() {
        if let fileURL {
            for copy in Self.unreadableCopies(near: fileURL) { try? FileManager.default.removeItem(at: copy) }
            hasUnreadableCopies = !Self.unreadableCopies(near: fileURL).isEmpty
        }
        damagedCopy = nil
        guard !drafts.isEmpty else { return }
        drafts = [:]
        keys = []
        problemKeys = []
        isDirty = true
        flush()
    }

    /// Writes to disk now. Called when the popover closes, before a reply is handed to Mail
    /// and when the app quits. Returns false when the drafts could not be written: they are
    /// then only in memory, and the write is tried again a little later.
    /// `durable` is for the two notes the send path leans on ("Send was pressed", "may
    /// already have been sent"): it returns only when they would survive a power cut.
    @discardableResult
    func flush(durable: Bool = false) -> Bool {
        saveTask?.cancel()
        saveTask = nil
        guard isDirty || (durable && !isOnDisk) else { return true }
        let written = write(durable: durable)
        if written { isOnDisk = durable }
        isDirty = !written
        if saveFailed == written { saveFailed = !written }
        if !written {
            saveTask = Task { [weak self, retryDelay] in
                try? await Task.sleep(for: .seconds(retryDelay))
                guard !Task.isCancelled, let self else { return }
                self.saveTask = nil
                self.flush()
            }
        }
        return written
    }

    /// Tries a few times to get the drafts on disk, for when the app is about to quit and a
    /// later try would never come. True when they are there. When they are not, the last
    /// failed write leaves its own retry in place: if the user answers Don't Quit, the drafts
    /// are written as soon as the disk has room again.
    func flushPatiently(tries: Int = 3, pause: TimeInterval = 0.5) async -> Bool {
        for attempt in 0..<max(1, tries) {
            if flush() { return true }
            if attempt + 1 < tries { try? await Task.sleep(for: .seconds(pause)) }
        }
        return false
    }

    /// True when the drafts are on disk as they are in memory, or when there is no file to
    /// keep them in.
    private func write(durable: Bool = false) -> Bool {
        #if DEBUG
        if failsToWrite { return false }
        #endif
        guard let fileURL else { return true }
        if drafts.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
            return !FileManager.default.fileExists(atPath: fileURL.path)
        }
        let list = drafts.values.sorted { $0.updated > $1.updated }
        guard let data = try? JSONEncoder().encode(list) else { return false }
        return PrivateFile.write(data, to: fileURL, durable: durable)
    }

    private func scheduleSave() {
        isDirty = true
        guard fileURL != nil, saveTask == nil else { return }
        saveTask = Task { [weak self] in
            // Typing changes the draft many times a second; the disk hears about it less often.
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            self.flush()
        }
    }
}
