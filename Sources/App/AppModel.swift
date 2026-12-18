import AppKit
import Carbon.HIToolbox
import Foundation
import Observation
import ServiceManagement
import UserNotifications

enum SettingsTab: String, CaseIterable {
    case general, messages, notifications, people, about
}

/// Ties the parts of the app together and holds what the popover is showing right now.
@MainActor
@Observable
final class AppModel {
    let prefs: Preferences
    let people: PeopleStore
    let snoozes: SnoozeStore
    let previews: PreviewStore
    let store: MailStore
    let drafts: DraftStore
    let isSample: Bool
    /// What the trackpad gestures are doing; see GestureCoordinator.
    let gestures = GestureState()
    /// The reply being written and what can still be undone; see ReplyCoordinator.
    let composer = ComposerState()
    let undo = UndoState()

    // MARK: Popover state

    /// The message being read; nil shows the list.
    private(set) var opened: MailMessage?
    /// The web view that draws the open message when it is shown formatted. Kept for the
    /// app's own checks of itself; nothing on screen follows it.
    @ObservationIgnored weak var shownWeb: MailWebController?
    /// The row the arrow keys are on.
    var highlightedID: String?
    var searchText = ""
    /// Goes up every time the search field should take the keyboard.
    private(set) var searchFocusTick = 0
    private(set) var isBusy = false
    var actionError: String?
    /// True while the popover is on screen: only then has the user seen what it says.
    private(set) var isPopoverOpen = false
    /// A short confirmation shown at the bottom for a moment ("Code copied").
    private(set) var toast: String?
    /// Unread mail newer than this is marked as new in the list.
    private(set) var freshSince: Date
    /// The size the popover is shown at: the chosen one, or less on a small screen.
    var viewSize: CGSize

    // MARK: Settings window state

    var settingsTab: SettingsTab = .general
    /// Whether macOS lets MailBar show notifications; nil until the user has been asked.
    private(set) var notificationsAllowed: Bool?
    private(set) var hotKeyFailed = false
    private(set) var launchAtLogin = false
    private(set) var launchAtLoginError: String?
    private(set) var updateStatus: String?
    private(set) var availableUpdate: UpdateInfo?

    // MARK: Hooks installed by the app shell

    @ObservationIgnored var showSettings: (SettingsTab) -> Void = { _ in }
    @ObservationIgnored var closePopover: () -> Void = {}
    /// Takes the keyboard away from whatever text field has it.
    @ObservationIgnored var releaseKeyboard: () -> Void = {}
    /// Called when the view of a message has gone away; see `KeyboardFocus.passThrough`.
    @ObservationIgnored var settleKeyboard: () -> Void = {}
    /// Set by the open message's view: puts away a question it is showing (a link that
    /// opens another site than it says). True when there was one. Esc asks this first.
    @ObservationIgnored var dismissMessageQuestion: () -> Bool = { false }
    @ObservationIgnored var notifier: Notifier?

    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init() {
        isSample = false
        let defaults = UserDefaults.standard
        // Before anything reads the settings or the saved files: bring over those of the
        // provisional identifier of earlier versions (copies only, once).
        IdentityMigration.run(defaults: defaults, currentID: Product.bundleID,
                              supportBase: Product.supportDirectory.deletingLastPathComponent())
        let support = Product.supportDirectory
        prefs = Preferences(defaults: defaults)
        people = PeopleStore(defaults: defaults)
        snoozes = SnoozeStore(defaults: defaults)
        previews = PreviewStore(fileURL: support.appendingPathComponent("previews.json")) { ids in
            try await MailBridge.previews(maxChars: 700, ids: ids)
        }
        store = MailStore(prefs: prefs, cacheURL: support.appendingPathComponent("messages.json"))
        drafts = DraftStore(fileURL: support.appendingPathComponent("drafts.json"))
        freshSince = prefs.lastSeen
        viewSize = prefs.popoverSize.size
        launchAtLogin = SMAppService.mainApp.status == .enabled
        wire()
    }

    /// A model filled with made-up mail that never talks to Mail or touches the real settings.
    init(sample scene: SampleScene) {
        isSample = true
        // Whatever happens in this process from here on, it does not reach Mail.
        MailBridge.seal()
        // Settings of its own, in memory: two made-up models never see each other's, and
        // nothing is written into the user's Preferences folder.
        let defaults = MemoryDefaults()
        prefs = Preferences(defaults: defaults)
        people = PeopleStore(defaults: defaults)
        snoozes = SnoozeStore(defaults: defaults)
        previews = PreviewStore(fileURL: nil) { _ in [] }
        store = MailStore(prefs: prefs, cacheURL: nil, isSample: true)
        drafts = DraftStore(fileURL: nil)
        freshSince = Date().addingTimeInterval(-3600)
        viewSize = prefs.popoverSize.size
        // The made-up user has sent replies before; the first-time question has its own scene.
        prefs.sendConfirmed = true
        wire()
        SampleData.apply(scene, to: self)
        SampleData.open(scene, in: self)
    }

    private func wire() {
        prefs.onChange = { [weak self] key in self?.settingChanged(key) }
        store.onArrivals = { [weak self] arrivals in self?.handleArrivals(arrivals) }
        store.onSettled = { [weak self] keys in self?.notifier?.withdraw(keys: keys) }
        // A message that turns up beside the one a reply was written under, and would pass for
        // it, is noted while both are there: once the first is gone, it is not taken for it.
        store.onChanged = { [weak self] in
            guard let self else { return }
            self.drafts.noteTwins(in: self.store.allCached)
        }
        drafts.noteTwins(in: store.allCached)
        previews.isEnabled = prefs.showPreviews
        // Mail answers one request at a time. What changes mail goes first, then the list,
        // then the snippets under it.
        previews.shouldYield = { [weak self] in
            guard let self else { return false }
            return self.store.isRefreshing || self.isChangingMail
        }
        store.isHeld = { [weak self] in self?.isChangingMail ?? false }
    }

    /// Begins the background work: refreshing, reminders, the global shortcut.
    func start() {
        guard !isSample else { return }
        // A reply's text that an earlier run left in the temporary folder, and once more
        // later for what this run may leave if it is stopped at the wrong moment.
        MailBridge.sweepHandoverFolders()
        Task {
            try? await Task.sleep(for: .seconds(1200))
            MailBridge.sweepHandoverFolders()
        }
        store.start()
        applyHotKey()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        Task { await refreshNotificationStatus() }
    }

    private func tick() {
        if let pausedUntil = prefs.pausedUntil, pausedUntil <= Date() { prefs.pausedUntil = nil }
        for item in snoozes.fireDue() {
            notifier?.postReminder(item.message, sound: prefs.notifySound)
        }
    }

    private func settingChanged(_ key: String) {
        switch key {
        case Preferences.Key.hotKey, Preferences.Key.hotKeyEnabled:
            applyHotKey()
        case Preferences.Key.showPreviews:
            previews.isEnabled = prefs.showPreviews
        case Preferences.Key.popoverSize:
            viewSize = prefs.popoverSize.size
        default:
            store.settingChanged(key)
        }
    }

    // MARK: What the list shows

    /// Loaded messages of the selected account(s), without muted senders.
    private var pool: [MailMessage] {
        store.messages.filter { !people.isMuted($0.senderAddress) }
    }

    /// The rows of the list for the current filter and search, in display order.
    var listed: [MailMessage] {
        let selectedAccount = prefs.selectedAccountID
        func inAccount(_ message: MailMessage) -> Bool {
            selectedAccount.isEmpty || message.accountID == selectedAccount
        }
        func current(_ item: SnoozedItem) -> MailMessage {
            store.currentVersion(of: item.message) ?? item.message
        }

        // Archived or deleted a moment ago: gone from the list, although Mail hasn't heard yet.
        let hidden = undo.hidden
        if prefs.filter == .snoozed {
            return search(snoozes.pending.map(current).filter { inAccount($0) && !hidden.contains($0.id) })
        }
        if prefs.filter == .drafts {
            return search(draftRows)
        }
        var rows = pool.filter { !snoozes.isPending($0.stableKey) && !hidden.contains($0.id) }
        switch prefs.filter {
        case .unread: rows = rows.filter { !$0.isRead }
        case .vip: rows = rows.filter { people.isVIP($0.senderAddress) }
        case .flagged: rows = rows.filter(\.isFlagged)
        case .all, .snoozed, .drafts: break
        }
        if prefs.filter == .all {
            // Reminders that came due stay on top until they are opened or dismissed.
            let due = snoozes.reminders.map(current).filter { inAccount($0) && !hidden.contains($0.id) }
            let dueKeys = Set(due.map(\.stableKey))
            rows = due + rows.filter { !dueKeys.contains($0.stableKey) }
        }
        return search(rows)
    }

    /// The rows of the Drafts list, before the search. Each draft carries the message it
    /// answers, so it can be listed and opened also when that message is no longer among the
    /// loaded ones. With one account chosen, a draft of another account is listed too
    /// - when this account holds a message with its Message-ID: a reply under that message is
    ///   held up by it, and the refusal says to look in Drafts;
    /// - when it did not go out, or may not have: the bar at the top counts every such reply,
    ///   whatever account is chosen, and its Show leads here.
    /// The Drafts chip counts these rows, so that its number is what the list shows before a
    /// search (as the Snoozed chip's is); the bar's Show clears the search.
    var draftRows: [MailMessage] {
        let selectedAccount = prefs.selectedAccountID
        let keys = drafts.keys
        let problems = drafts.problemKeys
        let hidden = undo.hidden
        return drafts.all.compactMap { draft -> MailMessage? in
            guard keys.contains(draft.messageKey), let row = message(of: draft), !hidden.contains(row.id) else { return nil }
            guard selectedAccount.isEmpty || row.accountID == selectedAccount || problems.contains(draft.messageKey)
                    || store.messages(withKey: draft.messageKey).contains(where: { $0.accountID == selectedAccount })
            else { return nil }
            return row
        }
    }

    private func search(_ rows: [MailMessage]) -> [MailMessage] {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let tokens = searchText.folding(options: options, locale: nil).split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return rows }
        return rows.filter { message in
            let haystack = [message.sender, message.subject, previews.text(for: message) ?? ""]
                .joined(separator: " ")
                .folding(options: options, locale: nil)
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    func isFresh(_ message: MailMessage) -> Bool {
        !message.isRead && message.date > freshSince
    }

    /// Unread mail that arrived since the popover was last looked at, plus due reminders.
    var freshCount: Int {
        let since = prefs.lastSeen
        let fresh = pool.filter { !$0.isRead && $0.date > since && !snoozes.isPending($0.stableKey) }.count
        return fresh + snoozes.reminders.count
    }

    /// The number shown next to the menu bar icon; empty for none.
    var badgeText: String {
        let count: Int
        switch prefs.badgeMode {
        case .new: count = freshCount
        case .unread: count = store.displayedUnread
        case .none: count = 0
        }
        return count > 0 ? compactCount(count) : ""
    }

    /// Whether the menu bar icon should carry its dot.
    var needsAttention: Bool {
        return prefs.badgeMode == .unread ? store.displayedUnread > 0 : freshCount > 0
    }

    /// True while a reply that was sent off from here did not go out, or may not have, and
    /// the user has not dealt with it. The menu bar icon says so until they have: the
    /// popover, where it happened, is usually closed by then.
    var hasReplyProblem: Bool {
        !problemDrafts.isEmpty
    }

    var summary: String {
        let unread = store.displayedUnread
        let unreadText: String
        switch unread {
        case 0: unreadText = L("No unread messages")
        case 1: unreadText = L("1 unread message")
        default: unreadText = L("%@ unread messages", unread.formatted())
        }
        let fresh = pool.filter(isFresh).count
        guard fresh > 0 else { return unreadText }
        return (fresh == 1 ? L("1 new") : L("%d new", fresh)) + " · " + unreadText
    }

    func code(for message: MailMessage) -> String? {
        previews.code(for: message)
    }

    /// A code is only offered in the list while it can still be of use.
    func recentCode(for message: MailMessage) -> String? {
        guard Date().timeIntervalSince(message.date) < 2 * 3600 else { return nil }
        return previews.code(for: message)
    }

    // MARK: Popover lifecycle

    func popoverWillOpen() {
        if !isSample {
            freshSince = prefs.lastSeen
            prefs.lastSeen = Date()
        }
        // What went wrong while the popover was closed is still to be read; it is cleared
        // when the popover closes again.
        isPopoverOpen = true
        Task { await store.refresh("popover opened", userInitiated: true) }
    }

    func popoverDidClose() {
        isPopoverOpen = false
        if !isSample { prefs.lastSeen = Date() }
        gestures.clear()
        // Their Undo is off the screen now, so the removal and the discarded draft are final.
        commitRemoval()
        forgetDiscarded()
        drafts.flush()
        // A reply that is being written is where the popover opens again.
        if composer.messageKey == nil { opened = nil }
        highlightedID = nil
        searchText = ""
        actionError = nil
        previews.prune(keeping: Set(store.allCached.map(\.stableKey) + snoozes.items.map(\.id)))
    }

    // MARK: Navigation

    func open(_ message: MailMessage) {
        actionError = nil
        gestures.backOffset = 0
        gestures.isMovingBack = false
        // The search field stays where it is under the message; it must not keep the keys.
        if opened == nil { releaseKeyboard() }
        opened = message
        highlightedID = message.id
        composerFollows(message)
        // Looking at a reminder is what it was for.
        if snoozes.isReminder(message.stableKey) { snoozes.remove(message.stableKey) }
    }

    func back() {
        closeComposer()
        opened = nil
        actionError = nil
    }

    func focusSearch() {
        closeComposer()
        opened = nil
        searchFocusTick += 1
    }

    /// The message `offset` rows away from the open one, if any.
    func neighbour(of message: MailMessage, offset: Int) -> MailMessage? {
        let rows = listed
        guard let index = rows.firstIndex(where: { $0.id == message.id }) else { return nil }
        let target = index + offset
        return rows.indices.contains(target) ? rows[target] : nil
    }

    private func moveHighlight(by offset: Int) {
        let rows = listed
        guard !rows.isEmpty else { return }
        guard let current = highlightedID, let index = rows.firstIndex(where: { $0.id == current }) else {
            highlightedID = offset > 0 ? rows.first?.id : rows.last?.id
            return
        }
        highlightedID = rows[min(max(index + offset, 0), rows.count - 1)].id
    }

    private var highlighted: MailMessage? {
        guard let highlightedID else { return nil }
        return listed.first { $0.id == highlightedID }
    }

    func current(_ message: MailMessage) -> MailMessage {
        store.currentVersion(of: message) ?? message
    }

    // MARK: Reading

    func loadDetail(for message: MailMessage) async throws -> MailDetail {
        let detail = try await store.detail(for: message)
        // Also a message opened from a reminder or a notification after it left the list.
        if prefs.markReadOnOpen { markRead(message) }
        // Every message that is read teaches where the provider of its account puts its verdicts.
        people.noteAuthServer(detail.authServer, account: message.accountID, message: message.stableKey)
        return detail
    }

    /// The address the account's own mail provider vouches for as the sender of the message;
    /// nil when it vouches for nobody. A verdict counts only when it stands where the
    /// verdicts of this account's mail have stood all along: anybody can put a header of
    /// their own into a message they send.
    func vouchedSender(of message: MailMessage, detail: MailDetail?) -> String? {
        guard let detail, detail.senderVerified, !detail.fromAddress.isEmpty,
              people.speaksForProvider(detail.authServer, account: message.accountID) else { return nil }
        // The verdict is about the address in the message's From line. It only helps when
        // that is also the sender Mail shows, the one the user sees in the list.
        let shown = message.senderAddress
        guard shown.isEmpty || shown == detail.fromAddress else { return nil }
        return detail.fromAddress
    }

    // MARK: Actions on a message

    /// Replies are written here, in the popover; forwarding opens Mail's own window.
    func compose(_ action: MailAction, for message: MailMessage) {
        switch action {
        case .reply: startReply(to: message, all: false)
        case .replyAll: startReply(to: message, all: true)
        default: run { await self.store.compose(action, for: message) }
        }
    }

    func newMessage() {
        run { await self.store.newMessage() }
    }

    func toggleRead(_ message: MailMessage) {
        let message = current(message)
        store.setRead(message, !message.isRead)
        // Marking the open message unread only makes sense on the way out.
        if message.isRead, opened?.id == message.id { back() }
    }

    func toggleFlag(_ message: MailMessage) {
        let message = current(message)
        store.setFlagged(message, !message.isFlagged)
    }

    func openInMail(_ message: MailMessage) {
        store.openInMail(message)
        closePopover()
    }

    func snooze(_ message: MailMessage, until date: Date) {
        snoozes.snooze(current(message), until: date)
        if opened?.id == message.id { back() }
        showToast(L("Reminder set for %@", TimeText.due(date)))
        // A reminder is no use if it can't be shown.
        if !isSample, notificationsAllowed == nil {
            Task {
                _ = await notifier?.requestAuthorization()
                await refreshNotificationStatus()
            }
        }
    }

    func unsnooze(_ message: MailMessage) {
        snoozes.remove(message.stableKey)
    }

    func toggleVIP(_ message: MailMessage) {
        let address = message.senderAddress
        guard !address.isEmpty else { return }
        let makeVIP = !people.isVIP(address)
        people.setVIP(address, makeVIP)
        showToast(makeVIP ? L("%@ is now a VIP", message.senderName) : L("%@ is no longer a VIP", message.senderName))
    }

    func mute(_ message: MailMessage) {
        let address = message.senderAddress
        guard !address.isEmpty else { return }
        people.setMuted(address, true)
        if opened?.id == message.id { back() }
        showToast(L("Muted %@. Undo in Settings › People.", message.senderName))
    }

    func copy(_ text: String, confirmation: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast(confirmation)
    }

    func copyCode(_ code: String) {
        copy(code, confirmation: L("Code %@ copied", code))
    }

    /// The unread messages that "Mark All as Read" would change.
    var unreadListed: [MailMessage] { listed.filter { !$0.isRead } }

    func markAllRead() {
        let unread = unreadListed
        guard !unread.isEmpty else { return }
        run({ await self.store.markAllRead(unread) }, onSuccess: {
            self.showToast(unread.count == 1
                ? L("1 message marked as read")
                : L("%d messages marked as read", unread.count))
        })
    }

    func run(_ work: @escaping () async -> String?, onSuccess: (() -> Void)? = nil) {
        guard !isBusy else { return }
        isBusy = true
        actionError = nil
        Task {
            let error = await work()
            isBusy = false
            actionError = error
            if error == nil { onSuccess?() }
        }
    }

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: Keyboard

    /// Handles a key press in the popover. Returns true when the key was used.
    func handleKey(_ event: NSEvent, isEditingText: Bool) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = Int(event.keyCode)
        let character = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Holding ⌘↩ down must not send, fail and send again: only a fresh press counts.
        if event.isARepeat, flags == .command, key == kVK_Return || key == kVK_ANSI_KeypadEnter {
            return true
        }

        if isEditingText, opened != nil {
            // Writing a reply: every key belongs to the text. Esc takes back a question the
            // composer asks, or else puts the composer away (the draft stays); Send has its
            // own shortcut on the button.
            if composer.messageKey != nil, flags.isEmpty, key == kVK_Escape {
                if composer.question != nil {
                    composer.question = nil
                } else {
                    closeComposer()
                }
                return true
            }
            return false
        }

        if isEditingText {
            // Typing in the search field: only the keys that lead out of it are taken.
            switch key {
            case kVK_Escape:
                guard !searchText.isEmpty else { return false }
                searchText = ""
                return true
            case kVK_DownArrow:
                moveHighlight(by: 1)
                return true
            case kVK_UpArrow:
                moveHighlight(by: -1)
                return true
            case kVK_Return where highlighted != nil:
                highlighted.map(open)
                return true
            default:
                return false
            }
        }

        if flags == .command, character == "z", undoLast() {
            return true
        }

        if flags == .command, character == "f" {
            focusSearch()
            return true
        }

        if let message = opened {
            if composer.messageKey != nil {
                // A reply is open but the keyboard is somewhere else. Esc still puts the
                // composer away; single letters do nothing, so that text typed in the belief
                // that it goes into the reply can't archive or delete the message.
                if flags.isEmpty, key == kVK_Escape {
                    if composer.question != nil {
                        composer.question = nil
                    } else if !dismissMessageQuestion() {
                        closeComposer()
                    }
                    return true
                }
                if flags.subtracting(.shift).isEmpty { return false }
            }
            switch (flags, key, character) {
            case ([], kVK_Escape, _) where dismissMessageQuestion():
                break
            case ([], kVK_Escape, _), ([], kVK_LeftArrow, _):
                back()
            case ([], kVK_DownArrow, _), ([], _, "j"):
                if let next = neighbour(of: message, offset: 1) { open(next) }
            case ([], kVK_UpArrow, _), ([], _, "k"):
                if let previous = neighbour(of: message, offset: -1) { open(previous) }
            case ([.command], _, "r"), ([], _, "r"):
                compose(.reply, for: message)
            case ([.command, .shift], _, "r"), ([], _, "a"):
                compose(.replyAll, for: message)
            case ([.command, .shift], _, "f"), ([], _, "f"):
                compose(.forward, for: message)
            case ([.command, .shift], _, "u"), ([], _, "u"):
                toggleRead(message)
            case ([.command, .shift], _, "l"):
                toggleFlag(message)
            case ([.command, .control], _, "a"), ([], _, "e"):
                remove(message, archive: true)
            case ([], kVK_Delete, _), ([.command], kVK_Delete, _):
                remove(message, archive: false)
            // ⌘= is where ⌘+ is on keyboards that have "+" over "=".
            case ([.command], _, "+"), ([.command], _, "="), ([.command, .shift], _, "+"), ([.command, .shift], _, "="):
                guard zoomMessage(1) else { return false }
            case ([.command], _, "-"):
                guard zoomMessage(-1) else { return false }
            case ([.command], _, "0"):
                guard zoomMessage(0) else { return false }
            default:
                return false
            }
            return true
        }

        switch (flags, key, character) {
        case ([], kVK_DownArrow, _), ([], _, "j"):
            moveHighlight(by: 1)
        case ([], kVK_UpArrow, _), ([], _, "k"):
            moveHighlight(by: -1)
        case ([], kVK_Return, _), ([], kVK_RightArrow, _):
            guard let message = highlighted else { return false }
            open(message)
        case ([], _, "/"):
            focusSearch()
        case ([], _, "r"):
            guard let message = highlighted else { return false }
            startReply(to: message, all: false)
        case ([.command], _, "r"):
            Task { await store.refresh("keyboard", userInitiated: true) }
        case ([], kVK_Escape, _):
            guard !searchText.isEmpty else { return false }
            searchText = ""
        case ([], _, "u"):
            guard let message = highlighted else { return false }
            toggleRead(message)
        case ([], _, "e"):
            guard let message = highlighted else { return false }
            remove(message, archive: true)
        case ([], kVK_Delete, _), ([.command], kVK_Delete, _):
            guard let message = highlighted else { return false }
            remove(message, archive: false)
        default:
            return false
        }
        return true
    }

    // MARK: New mail

    private func handleArrivals(_ arrivals: [MailMessage]) {
        guard !isSample else { return }
        let candidates = arrivals.filter { !people.isMuted($0.senderAddress) }
        guard !candidates.isEmpty, prefs.notifyMode != .off || prefs.autoCopyCodes else { return }
        Task {
            // The text is needed for the snippet and to spot a verification code.
            await previews.load(candidates)
            let quiet = prefs.isQuiet()
            let paused = prefs.isPaused
            for message in candidates {
                let code = previews.code(for: message)
                if let code, prefs.autoCopyCodes {
                    copyCode(code)
                }
                guard notificationsAllowed != false, NotificationPolicy.shouldNotify(
                    mode: prefs.notifyMode, isVIP: people.isVIP(message.senderAddress), hasCode: code != nil,
                    isMuted: false, isQuiet: quiet, isPaused: paused) else { continue }
                notifier?.postMail(
                    message, preview: previews.text(for: message), code: code,
                    accountName: store.accountName(for: message), sound: prefs.notifySound)
            }
        }
    }

    // MARK: Things the notifications ask for

    /// Opens what a notification is about. `id` is the message's own id, for a notification
    /// about a message; one about a reply has none and leads to the message that reply was
    /// written under. `sender` and `subject` are what the notification showed: with them, a
    /// message that has left MailBar's list (only the newest are kept) is still opened.
    @discardableResult
    func open(messageKey key: String, id: String? = nil, received: Date? = nil,
              sender: String? = nil, subject: String? = nil) -> Bool {
        if id == nil, let draft = drafts.draft(for: key), let message = message(of: draft) {
            open(message)
            return true
        }
        if let message = notified(key: key, id: id, received: received, sender: sender, subject: subject) {
            open(message)
            return true
        }
        showToast(L("That message is no longer among the recent ones in MailBar. You'll find it in Mail."))
        return false
    }

    func markRead(messageKey key: String, id: String? = nil, received: Date? = nil,
                  sender: String? = nil, subject: String? = nil) {
        guard let message = notified(key: key, id: id, received: received, sender: sender, subject: subject) else { return }
        markRead(message)
    }

    func remindLater(messageKey key: String, id: String? = nil, received: Date? = nil,
                     sender: String? = nil, subject: String? = nil) {
        guard let message = notified(key: key, id: id, received: received, sender: sender, subject: subject) else { return }
        snoozes.snooze(message, until: Date().addingTimeInterval(3600))
    }

    /// Marks a message read, also one that is no longer in the list: Mail is then asked by
    /// its number, and acts only while that number still names this message.
    private func markRead(_ message: MailMessage) {
        guard let listed = store.currentVersion(of: message) else {
            if !message.isRead { store.markReadOutsideList(message) }
            return
        }
        // The number now names another message: this one is no longer there.
        guard listed.stableKey == message.stableKey else { return }
        store.setRead(listed, true)
    }

    /// The message a notification was posted for, and never another one that only carries
    /// the same key (a copy in another account, or a message made to look like it):
    /// - by its number, while MailBar lists it under that number;
    /// - a reminder remembers its message: the message itself while MailBar lists it; if Mail
    ///   has renumbered it, the message in the same account that passes for it; else the
    ///   remembered message (it may only have left MailBar's list of the newest messages, and
    ///   Mail still has it by that number), unless that number now names another message;
    /// - a notification about new mail remembers its number and the second the message came
    ///   in: if the number is gone, the one message in the same account that came in then;
    ///   if there is none, the message as the notification showed it, by its number (it has
    ///   left the list; Mail still has it there);
    /// - without a number (a notification about a reply, or one posted by an older version),
    ///   the message with the key, if there is only one; the same mail delivered to two of the
    ///   user's accounts is opened in the chosen account, or the newest copy, but only while
    ///   every copy agrees on who sent it, what about and when.
    private func notified(key: String, id: String?, received: Date?, sender: String?, subject: String?) -> MailMessage? {
        let candidates = store.messages(withKey: key)
        if let id, let message = candidates.first(where: { $0.id == id }) { return message }
        if let item = snoozes.item(for: key)?.message, id == nil || item.id == id {
            let listed = store.currentVersion(of: item)
            if let listed, listed.stableKey == key { return listed }
            if let moved = candidates.first(where: { $0.passes(for: item) }) { return moved }
            return listed == nil ? item : nil
        }
        guard let id else { return oneCopy(of: candidates) }
        guard let mark = id.lastIndex(of: "#"), let number = Int(id[id.index(after: mark)...]) else { return nil }
        let account = String(id[..<mark])
        let same = candidates.filter { candidate in
            candidate.accountID == account && received.map { abs(candidate.date.timeIntervalSince($0)) < 1 } ?? false
        }
        guard same.isEmpty else { return same.count == 1 ? same.first : nil }
        // Gone from the list. A notification posted by this version says enough about its
        // message to act on it by its number, as a reminder does.
        guard let sender, let subject, let received, store.accounts.contains(where: { $0.id == account }) else { return nil }
        let shown = MailMessage(
            accountID: account, mailID: number, date: received, isRead: false, isFlagged: false,
            messageID: key == id ? "" : key, sender: sender, subject: subject)
        return store.currentVersion(of: shown) == nil ? shown : nil
    }

    /// The one message among those that carry a key, for a notification that names no
    /// account: when there are several, they must be copies of one mail (the same sender
    /// and subject, within a minute), and then the copy in the chosen account or the newest.
    private func oneCopy(of candidates: [MailMessage]) -> MailMessage? {
        guard let first = candidates.first else { return nil }
        guard candidates.count > 1 else { return first }
        guard candidates.allSatisfy({
            $0.sender == first.sender && $0.subject == first.subject && abs($0.date.timeIntervalSince(first.date)) < 60
        }) else { return nil }
        let chosen = prefs.selectedAccountID
        return candidates.first(where: { $0.accountID == chosen })
            ?? candidates.max(by: { ($0.date, $0.id) < ($1.date, $1.id) })
    }

    // MARK: Settings actions

    func setNotifyMode(_ mode: NotifyMode) {
        prefs.notifyMode = mode
        guard mode != .off, !isSample else { return }
        Task {
            _ = await notifier?.requestAuthorization()
            await refreshNotificationStatus()
        }
    }

    func refreshNotificationStatus() async {
        guard let notifier else { return }
        switch await notifier.authorizationStatus() {
        case .authorized, .provisional: notificationsAllowed = true
        case .denied: notificationsAllowed = false
        default: notificationsAllowed = nil
        }
    }

    func setNotificationsPaused(_ paused: Bool) {
        prefs.pausedUntil = paused ? Date().addingTimeInterval(3600) : nil
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func applyHotKey() {
        guard !isSample else { return }
        if prefs.hotKeyEnabled {
            hotKeyFailed = !HotKeyCenter.shared.register(prefs.hotKey)
        } else {
            HotKeyCenter.shared.unregister()
            hotKeyFailed = false
        }
    }

    /// Lets go of the shortcut while a new one is being recorded, so pressing it isn't swallowed.
    func suspendHotKey(_ suspended: Bool) {
        guard !isSample else { return }
        if suspended { HotKeyCenter.shared.unregister() } else { applyHotKey() }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !isSample else {
            launchAtLogin = enabled
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func checkForUpdates() {
        guard let feed = Product.updateFeedURL else { return }
        updateStatus = L("Checking…")
        availableUpdate = nil
        Task {
            do {
                if let info = try await Updater.check(feed: feed, currentVersion: Product.version) {
                    availableUpdate = info
                    updateStatus = L("Version %@ is available.", info.version)
                } else {
                    updateStatus = L("MailBar is up to date.")
                }
            } catch {
                updateStatus = L("Couldn't check for updates.")
            }
        }
    }

    func clearCaches() {
        previews.clear()
        store.clearCache()
    }

    /// Facts for a support request. Contains no mail content, senders or addresses.
    var diagnostics: String {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let phase: String
        switch store.phase {
        case .loading: phase = "loading"
        case .loaded: phase = "loaded"
        case .mailNotRunning: phase = "mail not running"
        case .needsPermission: phase = "needs permission"
        case .failed(let message): phase = "failed: \(ErrorText.withoutNames(message))"
        }
        let notifications = notificationsAllowed.map { $0 ? "allowed" : "denied" } ?? "not asked"
        return """
        \(Product.name) \(Product.version) (\(Product.build))
        macOS \(os)
        State: \(phase)
        Accounts: \(store.accounts.count), messages loaded: \(store.allCached.count), per account: \(prefs.maxMessages)
        Last refresh: \(String(format: "%.2f", store.lastRefreshDuration)) s, every \(prefs.refreshInterval) s
        Notifications: \(prefs.notifyMode.rawValue), system: \(notifications)
        Previews: \(prefs.showPreviews ? "on" : "off"), stored: \(previews.entries.count)
        VIPs: \(people.vips.count), muted: \(people.muted.count), reminders: \(snoozes.items.count), drafts: \(drafts.count) (\(drafts.problemKeys.count) not sent\(drafts.damagedCopy == nil ? "" : ", an unreadable drafts file was set aside"))
        Messages: \(prefs.showFormatted ? "formatted" : "plain text"), remote content: \(prefs.loadRemoteContent ? "loaded" : "blocked"), trusted senders: \(people.trusted.count)
        Swipes: right \(prefs.swipeRightAction.rawValue), left \(prefs.swipeLeftAction.rawValue); undo send: \(prefs.sendDelay) s; popover: \(prefs.popoverSize.rawValue)
        Shortcut: \(prefs.hotKeyEnabled ? prefs.hotKey.display : "off")\(hotKeyFailed ? " (not available)" : "")
        """
    }
}
