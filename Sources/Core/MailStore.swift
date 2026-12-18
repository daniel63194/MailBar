import AppKit
import Foundation
import Observation
import os

/// The recent inbox messages of every Mail account, kept current in the background.
///
/// Mail answers in milliseconds when asked about a message by id, but listing an inbox can
/// take seconds when it holds tens of thousands of messages, and Mail is unresponsive while
/// it does. So the store remembers what it has (also across launches), checks those messages
/// by id on every refresh, and only lists an inbox when there is reason to: more unread mail
/// than the known messages account for, the user asked, or a while has passed.
@MainActor
@Observable
final class MailStore {
    enum Phase: Equatable {
        case loading
        case loaded
        case mailNotRunning
        case needsPermission
        case failed(String)
    }

    // MARK: State shown in the UI

    /// Messages of the selected account, or one gap-free timeline of all accounts; newest first.
    private(set) var messages: [MailMessage] = []
    private(set) var accounts: [MailAccount] = []
    private(set) var unreadTotal = 0
    private(set) var phase: Phase = .loading
    private(set) var isRefreshing = false
    private(set) var lastUpdated: Date?
    private(set) var lastRefreshDuration: TimeInterval = 0

    // MARK: Hooks

    /// Unread messages that arrived since the previous refresh.
    @ObservationIgnored var onArrivals: (([MailMessage]) -> Void)?
    /// Keys of messages that left the inbox or were read, so their notifications can go.
    @ObservationIgnored var onSettled: (([String]) -> Void)?
    /// Called after the messages the store holds changed.
    @ObservationIgnored var onChanged: (() -> Void)?
    /// True while something that changes mail (a reply being sent, a message being archived)
    /// is with Mail or about to be. Mail answers one request at a time, and those go first:
    /// a refresh waits until they are through.
    @ObservationIgnored var isHeld: () -> Bool = { false }
    /// A refresh was asked for while `isHeld` said to wait.
    @ObservationIgnored private var heldBack = false
    /// Accounts in which Mail found no Archive mailbox. Archiving there is refused at once
    /// instead of failing a few seconds later, when nobody is looking any more.
    @ObservationIgnored private(set) var accountsWithoutArchive: Set<String> = []

    // MARK: Private

    @ObservationIgnored private let prefs: Preferences
    /// Newest messages per account id, newest first.
    @ObservationIgnored private var cache: [String: [MailMessage]] = [:]
    @ObservationIgnored private var lastTopCheck: [String: Date] = [:]
    /// Accounts whose inbox takes long to list; their routine checks are spaced further apart.
    @ObservationIgnored private var slowAccounts: Set<String> = []
    @ObservationIgnored private var wantsTopCheck: Set<String> = []
    /// Accounts whose whole inbox is smaller than the number of messages we keep.
    @ObservationIgnored private var exhausted: Set<String> = []
    /// Messages the user just changed here, by id. For a few seconds Mail's answer about them
    /// may still be the old one (a refresh was already under way), so it is not trusted.
    @ObservationIgnored private var locallyChanged: [String: Date] = [:]
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var refreshQueued = false
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let cacheURL: URL?
    @ObservationIgnored private let isSample: Bool
    @ObservationIgnored private let log = Logger(subsystem: Product.bundleID, category: "refresh")

    /// How long the top of an inbox can go unchecked while nothing seems to change.
    private static let topCheckInterval: TimeInterval = 300
    private static let slowTopCheckInterval: TimeInterval = 1800
    /// A refresh that lists inboxes and takes longer than this marks them as slow.
    private static let slowRefresh: TimeInterval = 2.5
    /// How fresh a top check must be for a user-initiated refresh to skip it.
    private static let userTopCheckInterval: TimeInterval = 30

    init(prefs: Preferences, cacheURL: URL?, isSample: Bool = false) {
        self.prefs = prefs
        self.cacheURL = cacheURL
        self.isSample = isSample
        if let cacheURL, let data = try? Data(contentsOf: cacheURL),
           let saved = try? JSONDecoder().decode([String: [MailMessage]].self, from: data) {
            cache = saved.mapValues { Array($0.sorted { $0.date > $1.date }.prefix(prefs.maxMessages)) }
            rebuildMessages()
            // Shown at once; the first refresh confirms it and looks for what arrived meanwhile.
            if !messages.isEmpty { phase = .loaded }
        }
    }

    /// Starts the background refresh and the observers that keep it in step with the system.
    func start() {
        guard !isSample else { return }
        restartTimer()
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // Give the network a moment to come back before asking Mail.
                try? await Task.sleep(for: .seconds(8))
                self?.wantsTopCheck.formUnion(self?.cache.keys.map { $0 } ?? [])
                await self?.refresh("wake")
            }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard Self.isMail(note) else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                await self?.refresh("Mail opened")
            }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard Self.isMail(note) else { return }
            Task { @MainActor in await self?.refresh("Mail quit") }
        })
    }

    private nonisolated static func isMail(_ note: Notification) -> Bool {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return app?.bundleIdentifier == MailBridge.mailBundleID
    }

    // MARK: Derived values

    var selectedAccount: MailAccount? {
        accounts.first { $0.id == prefs.selectedAccountID }
    }

    /// Unread count for what is being shown: the selected account, or everything.
    var displayedUnread: Int {
        selectedAccount?.unread ?? unreadTotal
    }

    func accountName(for message: MailMessage) -> String {
        accounts.first { $0.id == message.accountID }?.name ?? ""
    }

    /// The latest known state of a message, or nil once it has left the cached inbox.
    func currentVersion(of message: MailMessage) -> MailMessage? {
        cache[message.accountID]?.first { $0.mailID == message.mailID }
    }

    func message(withKey key: String) -> MailMessage? {
        for list in cache.values {
            if let found = list.first(where: { $0.stableKey == key }) { return found }
        }
        return nil
    }

    /// Every message that carries this key. Usually one; the same mail delivered to two
    /// accounts makes two, and so does a message whose sender copied another's Message-ID.
    func messages(withKey key: String) -> [MailMessage] {
        cache.values.flatMap { $0.filter { $0.stableKey == key } }
    }

    /// Every message the store holds, for all accounts.
    var allCached: [MailMessage] { Array(cache.values.joined()) }

    // MARK: Settings

    func settingChanged(_ key: String) {
        switch key {
        case Preferences.Key.refreshInterval:
            restartTimer()
        case Preferences.Key.maxMessages:
            // Fewer: trim now. More: the next refresh reads further down each inbox.
            for accountID in cache.keys {
                cache[accountID] = Array((cache[accountID] ?? []).prefix(prefs.maxMessages))
            }
            exhausted.removeAll()
            wantsTopCheck.formUnion(cache.keys)
            rebuildMessages()
            Task { await refresh("setting changed") }
        case Preferences.Key.selectedAccount:
            rebuildMessages()
        default:
            break
        }
    }

    // MARK: Refreshing

    private func restartTimer() {
        timer?.cancel()
        guard !isSample else { return }
        let interval = max(15, prefs.refreshInterval)
        timer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh("timer")
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// `userInitiated` refreshes (opening the popover, the refresh button) look at the top of
    /// every inbox unless that was done moments ago.
    func refresh(_ reason: String, userInitiated: Bool = false) async {
        if isSample { return }
        if isRefreshing {
            refreshQueued = true
            if userInitiated { wantsTopCheck.formUnion(cache.keys) }
            return
        }
        if isHeld() {
            heldBack = true
            if userInitiated { wantsTopCheck.formUnion(cache.keys) }
            return
        }
        guard MailBridge.isMailRunning else {
            if prefs.keepMailRunning {
                MailBridge.openMail(hidden: true)
                log.notice("Mail wasn't running; opened it in the background")
            }
            phase = .mailNotRunning
            return
        }
        isRefreshing = true
        if phase != .loaded && phase != .needsPermission { phase = .loading }

        let limit = prefs.maxMessages
        let now = Date()
        var requests: [AccountRequest] = []
        for (accountID, list) in cache where !list.isEmpty {
            let age = now.timeIntervalSince(lastTopCheck[accountID] ?? .distantPast)
            let needsFill = list.count < limit && !exhausted.contains(accountID)
            let routine = slowAccounts.contains(accountID) ? Self.slowTopCheckInterval : Self.topCheckInterval
            let checkTop = wantsTopCheck.contains(accountID)
                || age > routine
                || (userInitiated && age > Self.userTopCheckInterval)
                || (needsFill && age > Self.userTopCheckInterval)
            requests.append(AccountRequest(accountID: accountID, knownIDs: list.map(\.mailID), checkTop: checkTop))
        }

        let started = Date()
        do {
            let result = try await MailBridge.fetch(maxPerAccount: limit, requests: requests)
            lastRefreshDuration = Date().timeIntervalSince(started)
            if !result.inboxSizes.isEmpty {
                if lastRefreshDuration > Self.slowRefresh {
                    slowAccounts.formUnion(result.inboxSizes.keys)
                } else {
                    slowAccounts.subtract(result.inboxSizes.keys)
                }
            }
            let followUp = apply(result, requests: requests, limit: limit, now: Date())
            if followUp { refreshQueued = true }
            if result.accounts.isEmpty {
                phase = .failed(L("No mail accounts are set up in Mail."))
            } else if cache.values.allSatisfy(\.isEmpty), let firstError = result.accountErrors.values.first {
                phase = .failed(firstError.message)
            } else {
                phase = .loaded
            }
            lastUpdated = Date()
            let topChecks = result.inboxSizes.count
            log.notice("refresh ok (\(reason, privacy: .public)): accounts=\(result.accounts.count) cached=\(self.allCached.count) shown=\(self.messages.count) unread=\(self.unreadTotal) new=\(result.newMessages.count) gone=\(result.deleted.count) topChecks=\(topChecks) accountErrors=\(result.accountErrors.count) secs=\(self.lastRefreshDuration, format: .fixed(precision: 2))")
        } catch {
            lastRefreshDuration = Date().timeIntervalSince(started)
            let failure = (error as? MailError) ?? .script(error.localizedDescription)
            if failure == .notAuthorized {
                phase = .needsPermission
            } else if failure == .mailNotRunning {
                phase = .mailNotRunning
            } else if messages.isEmpty {
                phase = .failed(failure.message)
            }
            log.notice("refresh failed (\(reason, privacy: .public)): \(ErrorText.withoutNames(failure.message), privacy: .public)")
        }

        isRefreshing = false
        if refreshQueued {
            refreshQueued = false
            await refresh("follow-up")
        }
    }

    /// Does the refresh that was put off while `isHeld` said to wait.
    func resumeIfHeldBack() {
        guard heldBack, !isHeld() else { return }
        heldBack = false
        Task { await refresh("held back") }
    }

    /// Returns once no refresh is running, or after `limit` seconds.
    func waitUntilQuiet(limit: TimeInterval) async {
        let deadline = Date().addingTimeInterval(limit)
        while isRefreshing, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Merges what Mail said into the cache. Returns true when another refresh should follow
    /// straight away (an inbox changed in a way that calls for a look at its top).
    private func apply(_ result: FetchResult, requests: [AccountRequest], limit: Int, now: Date) -> Bool {
        let previousUnread = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.unread) })
        let previousNewest = cache.mapValues { $0.first?.date ?? .distantPast }
        let requested = Dictionary(uniqueKeysWithValues: requests.map { ($0.accountID, $0) })
        var explainedUnread: [String: Int] = [:]
        var settled: [String] = []

        accounts = result.accounts
        if let total = result.unreadTotal { unreadTotal = total }

        let liveAccounts = Set(result.accounts.map(\.id))
        cache = cache.filter { liveAccounts.contains($0.key) }

        // Accounts read from scratch replace whatever was cached for them.
        for accountID in liveAccounts where requested[accountID] == nil && result.accountErrors[accountID] == nil {
            cache[accountID] = []
        }

        locallyChanged = locallyChanged.filter { now.timeIntervalSince($0.value) < 10 }
        let unsettledAccounts = Set(locallyChanged.keys.compactMap { $0.split(separator: "#").first.map(String.init) })

        for status in result.statuses {
            guard locallyChanged["\(status.accountID)#\(status.mailID)"] == nil,
                  let index = cache[status.accountID]?.firstIndex(where: { $0.mailID == status.mailID }) else { continue }
            let wasRead = cache[status.accountID]![index].isRead
            if wasRead != status.isRead {
                explainedUnread[status.accountID, default: 0] += status.isRead ? -1 : 1
                if status.isRead { settled.append(cache[status.accountID]![index].stableKey) }
            }
            cache[status.accountID]![index].isRead = status.isRead
            cache[status.accountID]![index].isFlagged = status.isFlagged
        }

        for gone in result.deleted {
            guard let index = cache[gone.accountID]?.firstIndex(where: { $0.mailID == gone.mailID }) else { continue }
            let message = cache[gone.accountID]![index]
            if !message.isRead { explainedUnread[gone.accountID, default: 0] -= 1 }
            settled.append(message.stableKey)
            cache[gone.accountID]!.remove(at: index)
        }

        var arrivals: [MailMessage] = []
        for message in result.newMessages {
            var list = cache[message.accountID] ?? []
            guard !list.contains(where: { $0.mailID == message.mailID }) else { continue }
            list.append(message)
            cache[message.accountID] = list
            if !message.isRead {
                explainedUnread[message.accountID, default: 0] += 1
                // Only mail newer than what we had is news; older rows are the list filling up.
                if let newest = previousNewest[message.accountID], message.date > newest,
                   now.timeIntervalSince(message.date) < 12 * 3600 {
                    arrivals.append(message)
                }
            }
        }

        for accountID in cache.keys {
            cache[accountID] = Array((cache[accountID] ?? []).sorted { $0.date > $1.date }.prefix(limit))
        }

        var followUp = false
        for account in result.accounts where result.accountErrors[account.id] == nil {
            if let request = requested[account.id], !request.checkTop {
                // More unread mail than the messages we know account for: something arrived.
                // Look at the top of this inbox straight away. (Fewer means older mail was
                // read elsewhere, which changes nothing here.)
                let expected = (previousUnread[account.id] ?? account.unread) + (explainedUnread[account.id] ?? 0)
                if account.unread > expected, !unsettledAccounts.contains(account.id) {
                    wantsTopCheck.insert(account.id)
                    followUp = true
                }
            } else if let size = result.inboxSizes[account.id] {
                lastTopCheck[account.id] = now
                wantsTopCheck.remove(account.id)
                if size <= limit {
                    exhausted.insert(account.id)
                } else {
                    exhausted.remove(account.id)
                }
            }
        }

        if !prefs.selectedAccountID.isEmpty && !liveAccounts.contains(prefs.selectedAccountID) {
            prefs.selectedAccountID = ""  // the change handler rebuilds the list
        }
        rebuildMessages()
        scheduleSave()
        if !settled.isEmpty { onSettled?(settled) }
        if !arrivals.isEmpty { onArrivals?(arrivals.sorted { $0.date < $1.date }) }
        return followUp
    }

    private func rebuildMessages() {
        defer { onChanged?() }
        let selected = prefs.selectedAccountID
        if !selected.isEmpty {
            messages = cache[selected] ?? []
            return
        }
        // Each account's list stops at a different point in time. Showing everything would
        // leave holes (an old message of one account next to a week of another's that isn't
        // loaded), so the combined list ends where the shortest-reaching full list ends.
        var cutoff = Date.distantPast
        for (accountID, list) in cache where list.count >= prefs.maxMessages && !exhausted.contains(accountID) {
            if let oldest = list.last?.date { cutoff = max(cutoff, oldest) }
        }
        messages = cache.values.joined().filter { $0.date >= cutoff }.sorted { $0.date > $1.date }
    }

    private func scheduleSave() {
        guard let cacheURL, saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self else { return }
            self.saveTask = nil
            guard let data = try? JSONEncoder().encode(self.cache) else { return }
            try? data.write(to: cacheURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
        }
    }

    /// Forgets everything read from Mail, on disk and in memory.
    func clearCache() {
        cache = [:]
        lastTopCheck = [:]
        exhausted = []
        messages = []
        if let cacheURL { try? FileManager.default.removeItem(at: cacheURL) }
        Task { await refresh("cache cleared") }
    }

    // MARK: Reading one message

    func detail(for message: MailMessage) async throws -> MailDetail {
        if isSample { return SampleData.detail(for: message) }
        return try await MailBridge.detail(accountID: message.accountID, mailID: message.mailID)
    }

    // MARK: Actions

    /// Opens the message in the Mail app itself.
    func openInMail(_ message: MailMessage) {
        // The seal is asked here too: this is the one way to Mail that is not a script.
        guard !isSample, !MailBridge.isSealed else { return }
        if let url = message.mailURL {
            NSWorkspace.shared.open(url)
        } else {
            MailBridge.openMail()
        }
        // Mail marks the message as read when it opens; pick that up shortly after.
        Task {
            try? await Task.sleep(for: .seconds(3))
            await refresh("opened message")
        }
    }

    func openMail() {
        guard !isSample else { return }
        MailBridge.openMail()
        Task {
            try? await Task.sleep(for: .seconds(4))
            await refresh("opened Mail")
        }
    }

    func setRead(_ message: MailMessage, _ read: Bool) {
        guard update(message, { $0.isRead != read }, { $0.isRead = read }) else { return }
        adjustUnread(accountID: message.accountID, by: read ? -1 : 1)
        if read { onSettled?([message.stableKey]) }
        guard !isSample else { return }
        Task {
            try? await MailBridge.perform(read ? .read : .unread, accountID: message.accountID, mailID: message.mailID)
        }
    }

    /// Marks read in Mail a message that is no longer in the list, which a reminder, a draft
    /// or a notification still leads to. Mail is asked by its number and does nothing unless
    /// the message under that number still carries this one's Message-ID. The unread counts
    /// follow with the refresh after it. Asked once per message.
    func markReadOutsideList(_ message: MailMessage) {
        guard currentVersion(of: message) == nil, markedOutsideList.insert(message.id).inserted else { return }
        onSettled?([message.stableKey])
        guard !isSample else { return }
        Task {
            guard (try? await MailBridge.perform(.read, accountID: message.accountID, mailID: message.mailID,
                                                 messageID: message.messageID)) != nil else { return }
            await refresh("marked read outside the list")
        }
    }

    func setFlagged(_ message: MailMessage, _ flagged: Bool) {
        guard update(message, { $0.isFlagged != flagged }, { $0.isFlagged = flagged }) else { return }
        guard !isSample else { return }
        Task {
            try? await MailBridge.perform(flagged ? .flag : .unflag, accountID: message.accountID, mailID: message.mailID)
        }
    }

    /// Marks all of `list` as read. Returns an error description, or nil on success.
    func markAllRead(_ list: [MailMessage]) async -> String? {
        var ids: [String: [Int]] = [:]
        for message in list where update(message, { !$0.isRead }, { $0.isRead = true }) {
            ids[message.accountID, default: []].append(message.mailID)
            adjustUnread(accountID: message.accountID, by: -1)
        }
        guard !ids.isEmpty else { return nil }
        onSettled?(list.map(\.stableKey))
        guard !isSample else { return nil }
        do {
            try await MailBridge.setRead(true, ids: ids)
            return nil
        } catch {
            await refresh("mark all read failed")
            return describe(error)
        }
    }

    /// Opens Mail's compose window for a reply, reply-all or forward of the message.
    /// Returns a description of what went wrong, or nil on success.
    func compose(_ action: MailAction, for message: MailMessage) async -> String? {
        guard !isSample else { return nil }
        do {
            try await MailBridge.perform(action, accountID: message.accountID, mailID: message.mailID)
            return nil
        } catch {
            return describe(error)
        }
    }

    /// Hands `text` to Mail as a reply to the message: to send it, to check it without
    /// sending, or to open it in Mail's own window. An error thrown from here means that
    /// nothing was sent and Mail holds no reply.
    func reply(to message: MailMessage, toAll: Bool, text: String, expected: [String], mode: ReplyMode) async throws -> ReplyOutcome {
        if isSample {
            sampleOutbox.append(SampleReply(key: message.stableKey, toAll: toAll, text: text, expected: expected, mode: mode))
            if sampleReplyDelay > 0 { try? await Task.sleep(for: .seconds(sampleReplyDelay)) }
            if let failure = sampleReplyFailure { throw failure }
            if let outcome = sampleReplyOutcome { return outcome }
            switch mode {
            case .send: return .sent
            case .check: return .checked
            case .window: return .openedInMail(filled: true)
            }
        }
        return try await MailBridge.reply(
            accountID: message.accountID, mailID: message.mailID, messageID: message.messageID,
            toAll: toAll, text: text, expected: expected, mode: mode)
    }

    func newMessage() async -> String? {
        guard !isSample else { return nil }
        do {
            try await MailBridge.compose()
            return nil
        } catch {
            return describe(error)
        }
    }

    /// Moves the message to the Trash or to the account's Archive mailbox.
    /// Returns an error description, or nil on success.
    func remove(_ message: MailMessage, archive: Bool) async -> String? {
        if isSample, let failure = sampleRemoveFailure {
            if failure == .noArchiveMailbox { accountsWithoutArchive.insert(message.accountID) }
            return describe(failure)
        }
        if !isSample {
            do {
                try await MailBridge.perform(archive ? .archive : .trash, accountID: message.accountID, mailID: message.mailID)
            } catch MailError.messageGone {
                // Already gone from the inbox, which is what was asked for.
            } catch {
                if (error as? MailError) == .noArchiveMailbox { accountsWithoutArchive.insert(message.accountID) }
                return describe(error)
            }
        }
        if let cached = currentVersion(of: message), !cached.isRead {
            adjustUnread(accountID: message.accountID, by: -1)
        }
        cache[message.accountID]?.removeAll { $0.mailID == message.mailID }
        onSettled?([message.stableKey])
        rebuildMessages()
        scheduleSave()
        return nil
    }

    func describe(_ error: Error) -> String {
        (error as? MailError)?.message ?? error.localizedDescription
    }

    /// Applies `change` to the cached copy of `message` when `condition` holds for it.
    private func update(_ message: MailMessage, _ condition: (MailMessage) -> Bool, _ change: (inout MailMessage) -> Void) -> Bool {
        guard let index = cache[message.accountID]?.firstIndex(where: { $0.mailID == message.mailID }),
              condition(cache[message.accountID]![index]) else { return false }
        change(&cache[message.accountID]![index])
        locallyChanged[message.id] = Date()
        rebuildMessages()
        scheduleSave()
        return true
    }

    private func adjustUnread(accountID: String, by delta: Int) {
        unreadTotal = max(0, unreadTotal + delta)
        if let index = accounts.firstIndex(where: { $0.id == accountID }) {
            accounts[index].unread = max(0, accounts[index].unread + delta)
        }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Sample data

    /// What the made-up store was asked to send, so tests and the self-test can look at it.
    struct SampleReply: Equatable {
        var key: String
        var toAll: Bool
        var text: String
        var expected: [String]
        var mode: ReplyMode
    }

    @ObservationIgnored private(set) var sampleOutbox: [SampleReply] = []
    /// The messages outside the list that Mail was asked to mark read (also by the made-up
    /// store, which only notes them).
    @ObservationIgnored private(set) var markedOutsideList: Set<String> = []
    /// What the made-up Mail answers to a reply; nil means that it does what it was asked.
    @ObservationIgnored var sampleReplyOutcome: ReplyOutcome?
    @ObservationIgnored var sampleReplyFailure: MailError?
    /// How long the made-up Mail takes over a reply, in seconds.
    @ObservationIgnored var sampleReplyDelay = 0.0
    /// What the made-up Mail answers when asked to archive or delete; nil means that it does.
    @ObservationIgnored var sampleRemoveFailure: MailError?

    /// Fills the store with made-up messages, for layout snapshots and tests.
    func loadSample(accounts: [MailAccount], messages: [MailMessage], unreadTotal: Int, phase: Phase) {
        self.accounts = accounts
        self.unreadTotal = unreadTotal
        self.phase = phase
        cache = Dictionary(grouping: messages, by: \.accountID)
            .mapValues { $0.sorted { $0.date > $1.date } }
        exhausted = Set(cache.keys)
        lastUpdated = Date()
        rebuildMessages()
    }
}
