import AppKit
import Observation
import SwiftUI

/// Something MailBar asks before a reply goes out.
enum SendQuestion: Equatable {
    /// The first reply ever sent from MailBar: say what Send does here.
    case firstSend
    /// This reply was handed to Mail once already and may have gone out.
    case sendAgain
}

/// The reply being written under the open message.
@MainActor
@Observable
final class ComposerState {
    /// Stable key of the message the composer is open for; nil when it is closed.
    var messageKey: String?
    /// That very message, by the number Mail gave it: another message can carry the same key.
    var messageID: String?
    var text = ""
    var replyAll = false
    var includeOriginal = true
    /// What went wrong the last time this reply was sent, or what is unsure about it.
    var error: String?
    /// Goes up every time the editor should take the keyboard.
    var focusTick = 0
    /// Waiting for a yes or a no before the reply is sent.
    var question: SendQuestion?
    /// True while the reply is being carried over into Mail's own window. The text Mail gets
    /// was fixed when that began, so nothing more is typed here until it is over.
    var isHandingOver = false
}

/// A message taken out of the list that Mail has not been told about yet.
struct PendingRemoval: Equatable {
    var message: MailMessage
    var archive: Bool
}

/// A reply on its way: waiting out the time in which it can be taken back, or with Mail.
struct OutgoingReply: Equatable {
    var message: MailMessage
    var draft: ReplyDraft
    /// What Mail is asked to send: the text and, below it, the quoted original. Fixed when
    /// Send was pressed; nothing typed afterwards can get into it.
    var body: String
    /// The addresses the user was shown as recipients.
    var expected: [String]
    var deadline: Date
    /// True once Mail has it. From then on it cannot be taken back.
    var isSending = false
}

extension OutgoingReply {
    /// Whom this reply goes to, for a sentence, as the composer showed it: nil when it goes
    /// to several people (then say how many, `expected.count`). The name is the one on the
    /// To line, so a name written to look like another address is never given as the one
    /// the reply goes to; a reply that goes elsewhere than the sender names that address.
    var recipientForText: String? {
        message.replyRecipientForText(expected.isEmpty ? [message.senderAddress] : expected)
    }
}

enum UndoKind {
    case removal, send, discard
}

/// What can still be taken back, for a few seconds after archiving, deleting, sending or
/// throwing a draft away.
@MainActor
@Observable
final class UndoState {
    var removal: PendingRemoval?
    var send: OutgoingReply?
    /// A removal Mail has not been told about because the reply to its message can still be
    /// taken back. It follows the reply to Mail, and is dropped when the reply is taken back.
    var afterSend: PendingRemoval?
    /// A draft that was thrown away a moment ago.
    var discarded: ReplyDraft?
    /// Messages that are no longer shown although Mail still has them in the inbox, each by
    /// its own id: a copy of the same mail in another account stays in the list.
    var hidden: Set<String> = []

    /// How long an archived or deleted message can be taken back.
    @ObservationIgnored var removalDelay: TimeInterval = 5
    /// How long a discarded draft can be taken back.
    @ObservationIgnored var discardDelay: TimeInterval = 7
    @ObservationIgnored var removalTask: Task<Void, Never>?
    @ObservationIgnored var sendTask: Task<Void, Never>?
    @ObservationIgnored var discardTask: Task<Void, Never>?
    /// Which of them came last, for ⌘Z.
    @ObservationIgnored var newest: UndoKind?
    /// The last of the jobs that change something in Mail; they run one after another.
    @ObservationIgnored var tail: Task<Void, Never>?
    @ObservationIgnored var jobs = 0
    /// True while the user is being asked what to do with the waiting reply. Nothing sends it
    /// in the meantime, whatever else happens.
    @ObservationIgnored var sendPaused = false
    /// How often the Mac has gone to sleep, so that a job can tell it waited through one.
    @ObservationIgnored var sleeps = 0
    /// Keeps macOS from putting the app to rest while a reply waits or is with Mail: a timer
    /// that runs late would send the reply at a moment nobody chose.
    @ObservationIgnored var activity: NSObjectProtocol?
}

extension AppModel {
    // MARK: One job for Mail at a time

    /// Runs `job` after the jobs queued before it. A reply must have gone out before the
    /// message it answers is archived, whatever order the two timers fire in.
    private func enqueue(_ job: @escaping @MainActor () async -> Void) {
        let previous = undo.tail
        undo.jobs += 1
        undo.tail = Task { @MainActor [weak self] in
            await previous?.value
            await job()
            guard let self else { return }
            self.undo.jobs -= 1
            if self.undo.jobs == 0 { self.store.resumeIfHeldBack() }
        }
    }

    /// True while something the user did has not reached Mail yet.
    var hasPendingWork: Bool {
        undo.removal != nil || undo.afterSend != nil || undo.send != nil || undo.jobs > 0
    }

    /// True while a job that changes mail is with Mail or queued for it.
    var isChangingMail: Bool { undo.jobs > 0 }

    /// Carries out what is still waiting, for when the app quits. A reply that is still inside
    /// its undo time is sent only when `sendWaitingReply` says so; otherwise it stays a draft.
    /// `reason` is for a quit nobody was asked about (logging out, shutting down): the draft
    /// then says that Send was pressed and that the reply did not go out.
    /// Gives up after `limit` seconds; a reply that Mail has not confirmed by then keeps its
    /// draft, marked as such.
    func flushPendingWork(sendWaitingReply: Bool = false, keeping reason: String? = nil, limit: TimeInterval = 25) async {
        undo.sendPaused = false
        if sendWaitingReply { commitSend() } else { cancelWaitingSend(because: reason, notify: false) }
        commitRemoval()
        drafts.flush()
        let deadline = Date().addingTimeInterval(limit)
        while undo.jobs > 0, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(40))
        }
        drafts.flush()
    }

    /// The Mac is going to sleep. A reply that is still waiting is not sent when it wakes up,
    /// hours later and with nobody watching: it goes back to being a draft, and says so.
    func systemWillSleep() {
        // A reply that is past its undo time and still stands in the queue sees this number
        // change, and is not handed to Mail when the Mac wakes up (see commitSend).
        undo.sleeps += 1
        cancelWaitingSend(because: L("Your Mac went to sleep before this reply was sent, so it wasn't sent."))
        commitRemoval()
        drafts.flush()
    }

    // MARK: Writing a reply

    /// Opens the composer under `message`, on the reply that was begun for it, if any.
    /// `all` chooses between Reply and Reply All; nil keeps what the draft says.
    func startReply(to message: MailMessage, all: Bool? = nil) {
        // A reply that is waiting or with Mail is not opened again, through no copy of its
        // message (one mail delivered to two accounts): what would be typed there is not
        // what goes out.
        guard undo.send?.draft.messageKey != message.stableKey else { return }
        if opened?.id != message.id { open(message) }
        let key = message.stableKey
        // A reply that was begun under another message with the same Message-ID stays with
        // that message: its words were written for whoever sent that one.
        if let other = drafts.draft(for: key), !isDraft(other, for: message) {
            showToast(L("You began a reply to another copy of this message. It is in Drafts: send or discard it first."))
            return
        }
        if !isComposing(under: message) {
            let draft = drafts.draft(for: key)
            composer.messageKey = key
            composer.messageID = message.id
            composer.text = draft?.text ?? ""
            composer.replyAll = draft?.replyAll ?? false
            composer.includeOriginal = draft?.includeOriginal ?? prefs.quoteOriginal
            composer.error = draft.flatMap(Self.problem(of:))
            composer.question = nil
            // Its writer is looking at it now: the notification about it has done its work.
            if draft?.hasProblem == true { notifier?.withdrawProblems(keys: [key]) }
            // A reply that certainly did not go out is an ordinary draft again once its writer
            // has been shown why. One that may have gone out stays marked until it is sent
            // again or thrown away.
            if var seen = draft, seen.sendState == .failed {
                seen.sendState = .writing
                seen.failure = nil
                drafts.save(seen)
            }
        }
        if let all { composer.replyAll = all }
        saveDraft()
        composer.focusTick += 1
    }

    /// Called when a message is opened. A reply that was begun for it is not forced on the
    /// reader: the message shows a bar that leads back to it.
    func composerFollows(_ message: MailMessage) {
        if !isComposing(under: message) { closeComposer() }
    }

    /// Opens the message a draft answers, with the draft under it.
    func openDraft(_ draft: ReplyDraft) {
        guard let message = message(of: draft) else { return }
        startReply(to: message)
    }

    /// The problem bar's Show: the one reply that did not go out, or may not have; with more
    /// than one, the Drafts list, which holds every reply the bar counts (a search would hide
    /// some of them, so it is cleared).
    func showReplyProblems() {
        let problems = problemDrafts
        if problems.count == 1, let only = problems.first {
            openDraft(only)
        } else if problems.count > 1 {
            searchText = ""
            prefs.filter = .drafts
        }
    }

    // MARK: Whose draft it is

    /// True while the composer is open under this very message.
    func isComposing(under message: MailMessage) -> Bool {
        composer.messageKey == message.stableKey && composer.messageID == message.id
    }

    /// True when `draft` was written under `message` (see `ReplyDraft.answers`).
    func isDraft(_ draft: ReplyDraft, for message: MailMessage) -> Bool {
        draft.answers(message, originalIsGone: draft.message.map { store.currentVersion(of: $0) == nil } ?? true)
    }

    /// The reply that was begun under this very message, if there is one.
    func draft(for message: MailMessage) -> ReplyDraft? {
        // Asked through the set the views watch, so that a row follows its draft.
        guard drafts.has(message.stableKey), let draft = drafts.draft(for: message.stableKey),
              isDraft(draft, for: message) else { return nil }
        return draft
    }

    func hasDraft(for message: MailMessage) -> Bool {
        draft(for: message) != nil
    }

    /// The message a draft answers: as the inbox has it now, or else as it was when the
    /// reply was written. Never another message that merely carries the same Message-ID.
    func message(of draft: ReplyDraft) -> MailMessage? {
        guard let own = draft.message else { return store.message(withKey: draft.messageKey) }
        if let current = store.currentVersion(of: own) { return current }
        return store.messages(withKey: draft.messageKey).first { draft.answers($0, originalIsGone: true) } ?? own
    }

    /// Why a draft is still here although it was sent off once.
    static func problem(of draft: ReplyDraft) -> String? {
        switch draft.sendState {
        case .writing:
            return nil
        case .unconfirmed:
            return draft.failure
                ?? L("MailBar handed this reply to Mail and never heard back. Look in Mail's Sent mailbox before you send it again.")
        case .failed:
            return draft.failure ?? L("Mail couldn't send this reply.")
        }
    }

    /// Replies that did not go out the way they were sent off, the latest first. One that is
    /// with Mail at this moment is not among them.
    var problemDrafts: [ReplyDraft] {
        let onItsWay = undo.send?.draft.messageKey
        return drafts.problemKeys
            .filter { $0 != onItsWay }
            .compactMap { drafts.draft(for: $0) }
            .sorted { $0.updated > $1.updated }
    }

    /// For a reply that may or may not have gone out: what Mail's own mark on the message
    /// says about it now.
    func replyHint(for message: MailMessage, detail: MailDetail?) -> String? {
        guard let draft = draft(for: message), draft.sendState == .unconfirmed,
              let detail, detail.wasRepliedTo, draft.answeredBefore == false else { return nil }
        return L("Mail now shows this message as answered, so your reply most likely went out. If it is in Mail's Sent mailbox, discard this draft.")
    }

    func setReplyText(_ text: String) {
        guard composer.messageKey != nil, composer.text != text else { return }
        composer.text = text
        composer.question = nil
        saveDraft()
    }

    func setReplyAll(_ all: Bool) {
        guard composer.replyAll != all else { return }
        composer.replyAll = all
        composer.question = nil
        saveDraft()
    }

    /// The choice is remembered: the next reply starts the same way.
    func setIncludeOriginal(_ include: Bool) {
        guard composer.includeOriginal != include else { return }
        composer.includeOriginal = include
        prefs.quoteOriginal = include
        saveDraft()
    }

    private func saveDraft() {
        guard let key = composer.messageKey else { return }
        var draft = drafts.draft(for: key)
            ?? ReplyDraft(messageKey: key, text: "", replyAll: false, includeOriginal: true, updated: Date())
        draft.text = composer.text
        draft.replyAll = composer.replyAll
        draft.includeOriginal = composer.includeOriginal
        draft.updated = Date()
        // The draft remembers the message it is written under, as that message is now, and
        // no other: the composer is only ever open under its own.
        if let opened, opened.stableKey == key, opened.id == composer.messageID { draft.message = current(opened) }
        if draft.hasTwin != true, draft.seesTwin(in: store.messages(withKey: key)) { draft.hasTwin = true }
        drafts.save(draft)
        // Writing again where a draft was just thrown away: there is nothing to put back.
        if !draft.isBlank, undo.discarded?.messageKey == key { forgetDiscarded() }
    }

    /// Puts the composer away. What was written stays as a draft of that message.
    func closeComposer() {
        guard composer.messageKey != nil else { return }
        composer.messageKey = nil
        composer.messageID = nil
        composer.text = ""
        composer.error = nil
        composer.question = nil
        composer.isHandingOver = false
    }

    // MARK: Throwing a draft away, with a way back

    func discardReply() {
        if let key = composer.messageKey { discard(key) }
    }

    func discardDraft(of message: MailMessage) {
        guard hasDraft(for: message) else { return }
        discard(message.stableKey)
    }

    private func discard(_ key: String) {
        if let outgoing = undo.send, outgoing.draft.messageKey == key {
            // What is thrown away must not go out. A reply that still waits is taken back
            // first; one that Mail already has can no longer be thrown away here.
            guard !outgoing.isSending else {
                showToast(L("This reply is already on its way."))
                return
            }
            cancelWaitingSend()
        }
        let draft = drafts.draft(for: key)
        drafts.remove(key)
        notifier?.withdrawProblems(keys: [key])
        if composer.messageKey == key { closeComposer() }
        guard let draft else { return }
        undo.discardTask?.cancel()
        undo.discarded = draft
        undo.newest = .discard
        let delay = undo.discardDelay
        undo.discardTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.undo.discarded = nil
        }
    }

    func undoDiscard() {
        guard let draft = undo.discarded else { return }
        forgetDiscarded()
        let key = draft.messageKey
        guard !drafts.has(key) else { return }
        drafts.save(draft)
        // The message was archived or deleted in the meantime and that can still be taken
        // back: it comes back with its reply. A reply without its message could not be sent.
        if let pending = undo.removal, isDraft(draft, for: pending.message) { undoRemoval() }
        if composer.messageKey == key, let opened, !isDraft(draft, for: opened) {
            // An empty reply is open under another message with the same Message-ID. The
            // draft that comes back belongs to its own message, and there is room for one.
            closeComposer()
        } else if composer.messageKey == key {
            // The reply is open, and empty: the text comes back where its writer is looking,
            // not into a store that the next key press would write over.
            composer.text = draft.text
            composer.replyAll = draft.replyAll
            composer.includeOriginal = draft.includeOriginal
            composer.error = Self.problem(of: draft)
            composer.question = nil
            composer.focusTick += 1
        } else if let opened, composer.messageKey == nil, isDraft(draft, for: opened) {
            startReply(to: opened)
        }
    }

    func forgetDiscarded() {
        undo.discardTask?.cancel()
        undo.discarded = nil
    }

    /// Forgets every draft, for good.
    func deleteDrafts() {
        cancelWaitingSend()
        closeComposer()
        forgetDiscarded()
        notifier?.withdrawProblems(keys: Array(drafts.problemKeys))
        drafts.removeAll()
    }

    // MARK: What goes out, and to whom

    /// Who a reply to the message goes to. The composer shows exactly this, and Mail's own
    /// reply is checked against it before anything is sent.
    func replyRecipients(for message: MailMessage, detail: MailDetail, all: Bool) -> ReplyRecipients {
        ReplyPlanner.recipients(
            from: detail.fromHeader.isEmpty ? message.sender : detail.fromHeader,
            replyTo: detail.replyToHeader,
            to: detail.toHeader,
            cc: detail.ccHeader,
            ownAddresses: detail.ownAddresses,
            replyAll: all)
    }

    /// The original message as it is quoted under a reply, or nil when it is left out.
    /// `shown` is the text of the message as it was on screen when it was drawn formatted;
    /// what is quoted is what was read, not another version the message may carry.
    func replyQuote(for message: MailMessage, detail: MailDetail, quoting shown: String? = nil) -> String? {
        // Text that arrived encrypted never leaves in a reply that is not; and a message
        // MailBar could not read itself is not known to have arrived unencrypted.
        guard composer.includeOriginal, !detail.isEncrypted, !detail.isUnchecked else { return nil }
        let original = (shown ?? detail.body).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return nil }
        let when = message.date == .distantPast ? "" : message.date.formatted(date: .abbreviated, time: .shortened)
        let attribution = when.isEmpty
            ? L("%@ wrote:", message.senderName)
            : L("On %@, %@ wrote:", when, message.senderName)
        return ReplyPlanner.quote(original, attribution: attribution)
    }

    /// The text Mail is asked to send: what was written and, if wanted, the original below it.
    func replyBody(for message: MailMessage, detail: MailDetail, quoting shown: String? = nil) -> String {
        ReplyPlanner.body(text: composer.text, quote: replyQuote(for: message, detail: detail, quoting: shown))
    }

    // MARK: Sending

    /// A timer that fires this much too late did not run late, it slept.
    static let lateSendLimit: TimeInterval = 60

    /// Sends the reply in the composer, after the time in which it can be taken back.
    /// Returns false when nothing was sent off: there was nothing to send, nobody to send it
    /// to, or a question has to be answered first (`composer.question`; the answer comes back
    /// here with `confirmed`).
    @discardableResult
    func sendReply(to message: MailMessage, detail: MailDetail, quoting shown: String? = nil, confirmed: Bool = false) -> Bool {
        guard isComposing(under: message), undo.send == nil else { return false }
        guard !detail.isAnsweredInMail else {
            composer.error = detail.isEncrypted
                ? L("This message is encrypted. Reply to it in Mail, so that your answer is encrypted too.")
                : Self.cannotTellIfEncrypted
            return false
        }
        guard !composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            composer.error = L("There is nothing to send yet.")
            return false
        }
        let recipients = replyRecipients(for: message, detail: detail, all: composer.replyAll)
        guard !recipients.allAddresses.isEmpty else {
            composer.error = L("MailBar can't tell who this reply should go to. Use Open in Mail instead.")
            return false
        }
        saveDraft()
        // The words go to the message they were written under, or nowhere.
        guard var draft = self.draft(for: message) else { return false }

        if !confirmed {
            // A reply that may already have gone out is never sent again by one key press.
            if draft.sendState == .unconfirmed {
                composer.question = .sendAgain
                return false
            }
            if !prefs.sendConfirmed {
                composer.question = .firstSend
                return false
            }
        }
        composer.question = nil
        if !prefs.sendConfirmed { prefs.sendConfirmed = true }

        // For a reply that may already have gone out, what Mail showed before the first
        // attempt is kept: that is what its mark on the message is compared with.
        if draft.sendState != .unconfirmed || draft.answeredBefore == nil { draft.answeredBefore = detail.wasRepliedTo }
        // Written down at once: if MailBar is gone before the time is up (a crash, a power
        // cut, logging out), the draft says that Send was pressed and nothing was sent, and
        // to whom it was to go.
        draft.isWaiting = true
        draft.sentTo = recipients.allAddresses
        drafts.save(draft)
        guard drafts.flush(durable: true) else {
            // Without that note on disk nothing would say, after a crash, that Send was
            // pressed. A reply MailBar can't keep track of is not sent.
            stopWaiting(message.stableKey)
            composer.error = Self.cannotSave
            return false
        }
        let delay = TimeInterval(max(0, prefs.sendDelay))
        undo.send = OutgoingReply(
            message: message, draft: draft, body: replyBody(for: message, detail: detail, quoting: shown),
            expected: recipients.allAddresses, deadline: Date().addingTimeInterval(delay))
        undo.newest = .send
        beginSendActivity()
        closeComposer()
        actionError = nil
        startSendTimer(delay)
        return true
    }

    private func startSendTimer(_ delay: TimeInterval) {
        undo.sendTask?.cancel()
        guard delay > 0 else {
            commitSend()
            return
        }
        undo.sendTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            if let waiting = self.undo.send, Date().timeIntervalSince(waiting.deadline) > Self.lateSendLimit {
                self.cancelWaitingSend(because: L("Your Mac went to sleep before this reply was sent, so it wasn't sent."))
                return
            }
            self.commitSend()
        }
    }

    /// Stops the clock of a reply that is waiting, while the user is asked what to do with it.
    /// Until the answer is in (`resumeWaitingSend`, `flushPendingWork`), nothing sends it.
    func pauseWaitingSend() {
        guard let outgoing = undo.send, !outgoing.isSending else { return }
        undo.sendTask?.cancel()
        undo.sendPaused = true
    }

    /// Starts the clock of a waiting reply again, from the beginning.
    func resumeWaitingSend() {
        undo.sendPaused = false
        guard var outgoing = undo.send, !outgoing.isSending else { return }
        let delay = TimeInterval(max(1, prefs.sendDelay))
        outgoing.deadline = Date().addingTimeInterval(delay)
        undo.send = outgoing
        startSendTimer(delay)
    }

    /// Takes a reply back while it is still waiting, and opens it again where it was written.
    func undoSend() {
        guard let outgoing = undo.send, !outgoing.isSending else { return }
        undo.sendTask?.cancel()
        undo.send = nil
        undo.sendPaused = false
        endSendActivity()
        stopWaiting(outgoing.draft.messageKey)
        drafts.flush()
        keepMessage(of: outgoing)
        startReply(to: store.currentVersion(of: outgoing.message) ?? outgoing.message)
    }

    /// Takes a reply that is still waiting out of the queue without sending it. It stays a
    /// draft; with a `reason` it is marked as not sent, and the user is told (`notify` false
    /// leaves the notification out: the mark on the draft is enough when the app is quitting).
    func cancelWaitingSend(because reason: String? = nil, notify: Bool = true) {
        guard let outgoing = undo.send, !outgoing.isSending else { return }
        undo.sendTask?.cancel()
        undo.send = nil
        undo.sendPaused = false
        endSendActivity()
        keepMessage(of: outgoing)
        guard let reason else {
            stopWaiting(outgoing.draft.messageKey)
            drafts.flush()
            return
        }
        keepDraft(outgoing.draft, state: .failed, failure: reason)
        drafts.flush()
        report(reason, title: L("A reply was not sent"), about: outgoing.message, notify: notify)
    }

    /// Said about a message of which MailBar could read neither the source nor the headers.
    static var cannotTellIfEncrypted: String {
        L("MailBar couldn't read enough of this message to tell whether it is encrypted. Reply to it in Mail.")
    }

    /// Said when the drafts file can't be written at the moment a reply is about to go out.
    static var cannotSave: String {
        L("MailBar couldn't save this reply on your Mac, so it wasn't sent. Check that the disk isn't full, then send it again.")
    }

    /// The draft no longer says that Send was pressed for it.
    private func stopWaiting(_ key: String) {
        guard var draft = drafts.draft(for: key), draft.isWaiting != nil else { return }
        draft.isWaiting = nil
        drafts.save(draft)
    }

    /// A reply that did not go out keeps its message in the inbox: Mail could not be asked to
    /// answer a message that has left it. A removal that waited for the reply, or that can
    /// still be taken back, is dropped, and the message is in the list again.
    private func keepMessage(of outgoing: OutgoingReply) {
        let id = outgoing.message.id
        if let pending = undo.afterSend, pending.message.id == id {
            undo.afterSend = nil
            undo.hidden.remove(id)
        }
        if let pending = undo.removal, pending.message.id == id {
            undoRemoval()
        }
    }

    /// Hands the waiting reply to Mail now.
    func commitSend() {
        guard var outgoing = undo.send, !outgoing.isSending, !undo.sendPaused else { return }
        undo.sendTask?.cancel()
        outgoing.isSending = true
        undo.send = outgoing

        // Written down before Mail is asked: if MailBar is gone before the answer comes, the
        // draft says that this reply may already have been sent.
        var draft = outgoing.draft
        draft.sendState = .unconfirmed
        draft.failure = nil
        draft.isWaiting = nil
        drafts.save(draft)
        guard drafts.flush(durable: true) else {
            // The mark could not be written. If MailBar were gone before Mail answered,
            // nothing would say that this reply may be out; so Mail is not asked.
            keepMessage(of: outgoing)
            notSent(outgoing, Self.cannotSave)
            return
        }

        let sleeps = undo.sleeps
        enqueue { [weak self] in
            guard let self else { return }
            // Mail answers one script at a time. A refresh that is under way finishes first;
            // new ones wait until the reply is through (see MailStore.isHeld).
            await self.store.waitUntilQuiet(limit: 20)
            // The Mac slept while this reply stood in the queue. Mail has not been asked
            // yet, and is not asked now, hours later and with nobody watching.
            guard self.undo.sleeps == sleeps else {
                self.notSent(outgoing, L("Your Mac went to sleep before this reply was sent, so it wasn't sent."))
                return
            }
            do {
                let outcome = try await self.store.reply(
                    to: outgoing.message, toAll: outgoing.draft.replyAll, text: outgoing.body,
                    expected: outgoing.expected, mode: .send)
                self.finishSend(outgoing, outcome)
            } catch {
                self.failSend(outgoing, error)
            }
        }
        // The message this reply answers was archived or deleted while the reply could still
        // be taken back. Now that the reply stands in the queue, the removal follows it.
        if let pending = undo.afterSend {
            undo.afterSend = nil
            enqueueRemoval(pending)
        }
    }

    private func finishSend(_ outgoing: OutgoingReply, _ outcome: ReplyOutcome) {
        let key = outgoing.draft.messageKey
        undo.send = nil
        endSendActivity()
        switch outcome {
        case .sent:
            drafts.remove(key)
            notifier?.withdrawProblems(keys: [key])
            showToast(L("Reply sent"))

        case .unknown:
            let explanation = L("Mail was asked to send your reply and never said whether it did. Look in Mail's Sent mailbox before you send it again.")
            keepDraft(outgoing.draft, state: .unconfirmed, failure: explanation)
            report(explanation, title: L("A reply may not have been sent"), about: outgoing.message)

        case .held:
            let explanation = L("Mail has not sent your reply: it is probably asking you something about it. The reply is open in Mail. If you send it from there, discard the draft here.")
            keepDraft(outgoing.draft, state: .unconfirmed, failure: explanation)
            report(explanation, title: L("A reply is waiting in Mail"), about: outgoing.message)

        case .notSent(let problem):
            let explanation = Self.explain(problem)
            keepDraft(outgoing.draft, state: .failed, failure: explanation)
            report(explanation, title: L("A reply was not sent"), about: outgoing.message)

        case .checked, .openedInMail:
            // Not what was asked for. Whatever Mail did, it did not send.
            let explanation = L("Mail didn't send your reply. It is open in Mail; your text is kept here as a draft.")
            keepDraft(outgoing.draft, state: .failed, failure: explanation)
            report(explanation, title: L("A reply was not sent"), about: outgoing.message)
        }
        drafts.flush()
    }

    /// An error from the store means that nothing was sent and Mail holds no reply.
    private func failSend(_ outgoing: OutgoingReply, _ error: Error) {
        let reason = (error as? MailError)?.safeMessage ?? L("Mail did not answer.")
        notSent(outgoing, L("Your reply wasn't sent: %@", reason))
    }

    /// The reply was not sent and Mail holds nothing of it: it is a draft again, and says why.
    private func notSent(_ outgoing: OutgoingReply, _ explanation: String) {
        undo.send = nil
        endSendActivity()
        keepDraft(outgoing.draft, state: .failed, failure: explanation)
        drafts.flush()
        report(explanation, title: L("A reply was not sent"), about: outgoing.message)
    }

    /// Says in a sentence why a reply was not sent and where it is now.
    static func explain(_ problem: ReplyProblem) -> String {
        switch problem {
        case .wrongMessage:
            return L("Mail no longer has this message where MailBar found it, so your reply wasn't sent. Your text is kept here as a draft.")
        case .text:
            return L("Mail changed the text of your reply, so MailBar didn't send it. Mail's version is open in Mail; your own text is kept here as a draft.")
        case .recipients(let actual):
            guard !actual.isEmpty else {
                return L("Mail's reply had nobody to go to, so it wasn't sent. It is open in Mail; your text is kept here as a draft.")
            }
            let shown = actual.prefix(4).joined(separator: ", ") + (actual.count > 4 ? "…" : "")
            return L("Mail addressed your reply to %@, which is not what MailBar showed, so it wasn't sent. It is open in Mail; your text is kept here as a draft.", shown)
        case .sender(let from):
            guard !from.isEmpty else {
                return L("MailBar couldn't check which of your addresses Mail would send your reply from, so it wasn't sent. It is open in Mail; your text is kept here as a draft.")
            }
            return L("Mail would have sent your reply from %@, which is not one of your accounts, so it wasn't sent. It is open in Mail; your text is kept here as a draft.", from)
        case .preparing:
            return L("Mail reported a problem while preparing your reply, so it wasn't sent. Your text is kept here as a draft.")
        case .stalled:
            return L("Mail stopped answering before your reply was sent. Your text is kept here as a draft.")
        }
    }

    /// Keeps the reply as a draft that says what became of it. `draft` is the reply as it
    /// stood before this attempt.
    private func keepDraft(_ draft: ReplyDraft, state: ReplyDraft.SendState, failure: String?) {
        var draft = draft
        if draft.sendState == .unconfirmed, state == .failed {
            // An earlier attempt may have gone out. That this one certainly did not says
            // nothing about the earlier one: the mark stays, with what is known now, until
            // the reply is sent for certain or thrown away.
            let reason = failure ?? L("Mail couldn't send this reply.")
            draft.failure = L("%@ An earlier attempt to send it may have gone out, though: look in Mail's Sent mailbox before you send it again.", reason)
        } else {
            draft.sendState = state
            draft.failure = failure
        }
        draft.isWaiting = nil
        draft.updated = Date()
        drafts.save(draft)
        if composer.messageKey == draft.messageKey { composer.error = Self.problem(of: draft) }
    }

    /// Tells the user about a reply that did not go out the way they asked. The draft keeps
    /// the explanation, so it is there whenever they look: the menu bar icon is marked and the
    /// list says so. Where the user allowed notifications, one goes out as well, because by
    /// now the popover is likely closed.
    private func report(_ text: String, title: String, about message: MailMessage, notify: Bool = true) {
        actionError = text
        if isPopoverOpen, opened?.id == message.id, composer.messageKey == nil, drafts.has(message.stableKey) {
            // They are looking at the message: the reply opens under it again, with the reason.
            startReply(to: message)
            return
        }
        if notify, !isSample, notificationsAllowed == true {
            // Neither the title nor the text names anybody or says what was written: a
            // notification is read by whoever sees the screen.
            notifier?.postProblem(
                title: title, body: L("Open MailBar to see what happened. Your text is kept as a draft."),
                key: message.stableKey, sound: prefs.notifySound)
        }
    }

    private func beginSendActivity() {
        guard undo.activity == nil, !isSample else { return }
        undo.activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep], reason: "Sending a reply")
    }

    private func endSendActivity() {
        guard let activity = undo.activity else { return }
        ProcessInfo.processInfo.endActivity(activity)
        undo.activity = nil
    }

    // MARK: Going on in Mail

    /// Carries the reply over to Mail's own window, for attachments or formatting. The text
    /// is put into the reply before the window appears, and is only given up here once Mail
    /// holds exactly what was written.
    func continueReplyInMail(to message: MailMessage, detail: MailDetail, quoting shown: String? = nil) {
        guard isComposing(under: message) else { return }
        saveDraft()
        let hasText = !composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let body = hasText ? replyBody(for: message, detail: detail, quoting: shown) : ""
        let handed = composer.text
        let toAll = composer.replyAll
        let key = message.stableKey
        run({
            // Mail can take a while, above all when it has to start. What it gets is the text
            // as it stands now, so the editor is locked until Mail has answered.
            if self.composer.messageKey == key { self.composer.isHandingOver = true }
            defer { self.composer.isHandingOver = false }
            do {
                let outcome = try await self.store.reply(to: message, toAll: toAll, text: body, expected: [], mode: .window)
                switch outcome {
                case .openedInMail(filled: true):
                    // Given up here only when Mail holds all of it.
                    if let draft = self.drafts.draft(for: key), draft.text != handed {
                        return L("Mail has your reply as it was when you chose Continue in Mail. What you wrote after that is only here, in this draft.")
                    }
                    self.drafts.remove(key)
                    self.notifier?.withdrawProblems(keys: [key])
                    if self.composer.messageKey == key { self.closeComposer() }
                    self.closePopover()
                    return nil
                case .openedInMail(filled: false):
                    return L("Mail opened the reply, but MailBar couldn't put your text into it. It is still here as a draft.")
                case .notSent(.wrongMessage):
                    return L("Mail no longer has this message where MailBar found it. Your text is kept here as a draft.")
                default:
                    return L("Mail couldn't open the reply. Your text is kept here as a draft.")
                }
            } catch {
                return (error as? MailError)?.safeMessage ?? L("Mail did not answer.")
            }
        })
    }

    /// Opens Mail's own reply window and nothing else. For messages MailBar must not answer
    /// itself (encrypted ones: Mail encrypts the answer, MailBar could not).
    func replyInMail(to message: MailMessage, all: Bool) {
        if isComposing(under: message), composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            closeComposer()
        }
        run({ await self.store.compose(all ? .replyAll : .reply, for: message) }, onSuccess: { self.closePopover() })
    }

    // MARK: Archive and Trash, with a way back

    /// A message with a reply that was written and has not gone out stays where it is: once
    /// it has left the inbox, Mail could no longer be asked to answer it, and the reply would
    /// be stranded. A reply that is on its way does not stand in the way; the removal waits
    /// for it.
    func canRemove(_ message: MailMessage) -> Bool {
        if undo.send?.message.id == message.id { return true }
        return !hasDraft(for: message)
    }

    /// Takes the message out of the list at once. Mail hears about it a few seconds later,
    /// and until then the user can change their mind.
    func remove(_ message: MailMessage, archive: Bool) {
        let message = current(message)
        guard canRemove(message) else {
            showToast(L("Send or discard your reply to this message first."))
            return
        }
        if archive, store.accountsWithoutArchive.contains(message.accountID) {
            actionError = MailError.noArchiveMailbox.message
            return
        }
        commitRemoval()
        let next = neighbour(of: message, offset: 1) ?? neighbour(of: message, offset: -1)
        undo.removal = PendingRemoval(message: message, archive: archive)
        undo.hidden.insert(message.id)
        undo.newest = .removal
        actionError = nil
        if opened?.id == message.id { back() }
        highlightedID = next?.id

        let delay = undo.removalDelay
        undo.removalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.commitRemoval()
        }
    }

    func undoRemoval() {
        guard let pending = undo.removal else { return }
        undo.removalTask?.cancel()
        undo.removal = nil
        undo.hidden.remove(pending.message.id)
        highlightedID = pending.message.id
    }

    /// Tells Mail about the removal now; after this it can only be undone in Mail.
    func commitRemoval() {
        guard let pending = undo.removal else { return }
        undo.removalTask?.cancel()
        undo.removal = nil
        // From here on the message can only be brought back in Mail. A draft of it that was
        // thrown away a moment ago can no longer come back: its message would be gone.
        if let discarded = undo.discarded, isDraft(discarded, for: pending.message) { forgetDiscarded() }
        // A reply to this message that can still be taken back is not hurried along: the
        // time the user was promised is theirs. The message stays out of sight and goes to
        // Mail after the reply (see commitSend); if the reply is taken back, it stays.
        if let waiting = undo.send, !waiting.isSending, waiting.message.id == pending.message.id {
            undo.afterSend = pending
            return
        }
        enqueueRemoval(pending)
    }

    private func enqueueRemoval(_ pending: PendingRemoval) {
        let key = pending.message.stableKey
        let id = pending.message.id
        enqueue { [weak self] in
            guard let self else { return }
            // The jobs before this one are through. If the reply did not go out (or another
            // one was begun meanwhile), its text is still here as a draft, and the message
            // stays: the reply's own report has said why.
            guard !self.hasDraft(for: pending.message) else {
                self.undo.hidden.remove(id)
                self.actionError = pending.archive
                    ? L("The message was not archived, because your reply to it has not been sent.")
                    : L("The message was not moved to the Trash, because your reply to it has not been sent.")
                return
            }
            let error = await self.store.remove(pending.message, archive: pending.archive)
            self.undo.hidden.remove(id)
            if let error {
                // The message is still in the inbox, and back in the list.
                self.actionError = error
            } else {
                self.snoozes.remove(key)
            }
        }
    }

    /// ⌘Z: takes back the last thing that still can be. Returns false when there is nothing.
    func undoLast() -> Bool {
        var order: [UndoKind] = [.discard, .send, .removal]
        if let newest = undo.newest {
            order.removeAll { $0 == newest }
            order.insert(newest, at: 0)
        }
        for kind in order {
            switch kind {
            case .send:
                guard let waiting = undo.send, !waiting.isSending else { continue }
                undoSend()
            case .removal:
                guard undo.removal != nil else { continue }
                undoRemoval()
            case .discard:
                guard undo.discarded != nil else { continue }
                undoDiscard()
            }
            return true
        }
        return false
    }
}
