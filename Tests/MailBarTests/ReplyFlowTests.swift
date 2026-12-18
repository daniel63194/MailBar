import AppKit
import Carbon.HIToolbox
import XCTest
@testable import MailBar

/// Replying inside the popover, undo for sending, archiving and deleting: everything up to
/// the point where Mail would be asked, with the made-up mail (no Mail involved).
@MainActor
final class ReplyFlowTests: XCTestCase {
    private func ada(_ model: AppModel) -> MailMessage {
        model.listed.first { $0.senderAddress == "ada@example.com" }!
    }

    /// Waits until `condition` holds, for at most two seconds.
    private func eventually(_ condition: @autoclosure () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "did not happen in time", file: file, line: line)
    }

    // MARK: Whose draft it is

    /// Another message in the same inbox that carries the Message-ID of `message`: from
    /// somebody else, arrived later.
    private func impostor(of message: MailMessage, in model: AppModel, sender: String = "Mallory <mallory@example.net>") -> MailMessage {
        let other = MailMessage(
            accountID: message.accountID, mailID: 9_002, date: Date(), isRead: false, isFlagged: false,
            messageID: message.messageID, sender: sender, subject: "Re: " + message.subject)
        model.store.loadSample(
            accounts: model.store.accounts, messages: model.store.allCached + [other], unreadTotal: 1, phase: .loaded)
        return other
    }

    /// A draft is kept under the Message-ID of the message it answers, and that is a text its
    /// sender chose: everyone in the thread knows it and can send a message that carries the
    /// same one. The draft stays with the message it was written under.
    func testADraftStaysWithTheMessageItWasWrittenUnder() async throws {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.prefs.sendDelay = 0
        model.startReply(to: message, all: false)
        model.setReplyText("Between us: we can go up to 40,000.")
        model.back()
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.message?.id, message.id)

        let other = impostor(of: message, in: model)
        XCTAssertEqual(other.stableKey, message.stableKey, "the premise: the same key")
        XCTAssertNotEqual(other.id, message.id, "and another message, from somebody else")

        // What the list and the message views go by.
        XCTAssertTrue(model.hasDraft(for: message))
        XCTAssertFalse(model.hasDraft(for: other), "no draft mark, and no draft bar, under the other message")
        XCTAssertNil(model.replyHint(for: other, detail: nil))
        XCTAssertFalse(model.canRemove(message), "the message with the unsent reply stays")
        XCTAssertTrue(model.canRemove(other), "the other one is free to go")

        // The Drafts list, and the way from there to the reply.
        model.prefs.filter = .drafts
        XCTAssertEqual(model.listed.map(\.sender), [message.sender], "who the Drafts list says the reply is for")
        let draft = try XCTUnwrap(model.drafts.draft(for: message.stableKey))
        XCTAssertEqual(model.message(of: draft)?.id, message.id)
        model.openDraft(draft)
        XCTAssertEqual(model.opened?.id, message.id)
        XCTAssertEqual(model.composer.text, "Between us: we can go up to 40,000.")
        XCTAssertTrue(model.isComposing(under: message))
        XCTAssertFalse(model.isComposing(under: other))

        // Going on to the other message leaves the reply behind.
        model.open(other)
        XCTAssertNil(model.composer.messageKey, "the composer does not follow to another message with the same ID")
        let otherDetail = MailDetail(
            to: "you@example.com", cc: "", attachments: [], body: "Any news?", isTruncated: false, unsubscribe: nil,
            fromHeader: other.sender, toHeader: "you@example.com", ownAddresses: SampleData.detail(for: message).ownAddresses, wasRepliedTo: false)
        XCTAssertFalse(model.sendReply(to: other, detail: otherDetail), "nothing is open to send")

        // Reply under the other message: the words written for Ada are not offered there.
        model.startReply(to: other)
        XCTAssertNil(model.composer.messageKey)
        XCTAssertNotNil(model.toast, "it says why")
        XCTAssertFalse(model.sendReply(to: other, detail: otherDetail))
        model.discardDraft(of: other)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Between us: we can go up to 40,000.", "nor thrown away from there")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.message?.id, message.id, "and the draft still knows its message")
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)

        // A notification about the reply leads to its own message.
        model.back()
        XCTAssertTrue(model.open(messageKey: message.stableKey))
        XCTAssertEqual(model.opened?.id, message.id)

        // A notification about the other message opens the other message, not the one with the
        // draft; so do its Mark as Read and Remind Me buttons.
        model.back()
        XCTAssertTrue(model.open(messageKey: other.stableKey, id: other.id))
        XCTAssertEqual(model.opened?.id, other.id)
        model.back()
        model.markRead(messageKey: other.stableKey, id: other.id)
        XCTAssertEqual(model.store.currentVersion(of: other)?.isRead, true)
        XCTAssertEqual(model.store.currentVersion(of: message)?.isRead, message.isRead)
        model.remindLater(messageKey: other.stableKey, id: other.id)
        XCTAssertEqual(model.snoozes.item(for: other.stableKey)?.message.id, other.id)
        model.snoozes.remove(other.stableKey)

        // Sent from under its own message, it goes to Ada.
        model.startReply(to: message)
        XCTAssertTrue(model.sendReply(to: message, detail: SampleData.detail(for: message)))
        await eventually(model.undo.send == nil)
        XCTAssertEqual(model.store.sampleOutbox.first?.expected, ["ada@example.com"])
        XCTAssertEqual(model.store.sampleOutbox.count, 1)
        XCTAssertFalse(model.drafts.has(message.stableKey))

        // With that draft gone, the other message can be answered like any other.
        model.startReply(to: other)
        XCTAssertTrue(model.isComposing(under: other))
        model.setReplyText("No news.")
        XCTAssertEqual(model.drafts.draft(for: other.stableKey)?.message?.id, other.id)
        XCTAssertTrue(model.hasDraft(for: other))
        XCTAssertFalse(model.hasDraft(for: message))
    }

    /// A reminder and a notification about new mail act on the message they were posted for.
    /// When that message has left MailBar's list (only the newest are kept), another message
    /// with the same key is not taken in its place: not the copy in another account, not one
    /// made to look like it. A message Mail has renumbered is found again.
    func testANotificationActsOnItsOwnMessageAlsoWhenThatLeftTheList() {
        for place in ["same account, another sender", "the copy in another account"] {
            let model = AppModel(sample: .list)
            let message = ada(model)
            let sameAccount = place.hasPrefix("same")
            let other = MailMessage(
                accountID: sameAccount ? message.accountID : "second-account", mailID: 9_002, date: Date(),
                isRead: false, isFlagged: false, messageID: message.messageID,
                sender: sameAccount ? "Mallory <mallory@example.net>" : message.sender,
                subject: sameAccount ? "Re: " + message.subject : message.subject)
            let accounts = model.store.accounts + (sameAccount ? [] : [MailAccount(id: "second-account", name: "Second", unread: 1)])
            model.store.loadSample(accounts: accounts, messages: model.store.allCached.filter { $0.id != message.id } + [other],
                                   unreadTotal: 1, phase: .loaded)

            // Her reminder opens her message,
            model.snoozes.snooze(message, until: Date().addingTimeInterval(3600))
            XCTAssertTrue(model.open(messageKey: message.stableKey, id: message.id, received: message.date))
            XCTAssertEqual(model.opened?.id, message.id, place)
            model.back()
            // and Remind Me in 1 Hour puts off her message.
            model.snoozes.snooze(message, until: Date().addingTimeInterval(3600))
            model.remindLater(messageKey: message.stableKey, id: message.id, received: message.date)
            XCTAssertEqual(model.snoozes.item(for: message.stableKey)?.message.id, message.id, place)
            model.snoozes.remove(message.stableKey)

            // A notification about her new message posted by an older version (it carries no
            // sender or subject): Mark as Read marks no other message, and a click opens no
            // other message (the list is shown, with a word about it).
            model.markRead(messageKey: message.stableKey, id: message.id, received: message.date)
            XCTAssertEqual(model.store.currentVersion(of: other)?.isRead, false, place)
            XCTAssertTrue(model.store.markedOutsideList.isEmpty, place)
            XCTAssertFalse(model.open(messageKey: message.stableKey, id: message.id, received: message.date), place)
            XCTAssertNil(model.opened, place)
            XCTAssertNotNil(model.toast, place)
            model.remindLater(messageKey: message.stableKey, id: message.id, received: message.date)
            XCTAssertNil(model.snoozes.item(for: message.stableKey), place)

            // Posted by this version, it says enough to act on her message by its number, where
            // Mail still has it: the click opens hers, Mark as Read asks Mail to mark hers and no
            // other, and Remind Me puts hers off.
            // (The time goes through the notification as seconds since 1970: Mail's times are
            // whole seconds, the made-up ones are not.)
            var posted = NotifiedMail(info: NotifiedMail.info(for: message))
            XCTAssertEqual(posted?.received?.timeIntervalSince1970 ?? 0, message.date.timeIntervalSince1970, accuracy: 0.001, place)
            posted?.received = message.date
            XCTAssertEqual(posted, NotifiedMail(key: message.stableKey, id: message.id, received: message.date,
                                                sender: message.sender, subject: message.subject), place)
            XCTAssertTrue(model.open(messageKey: message.stableKey, id: message.id, received: message.date,
                                     sender: message.sender, subject: message.subject), place)
            XCTAssertEqual(model.opened?.id, message.id, place)
            XCTAssertEqual(model.opened?.subject, message.subject, place)
            XCTAssertEqual(model.opened?.messageID, message.messageID, place)
            model.back()
            model.markRead(messageKey: message.stableKey, id: message.id, received: message.date,
                           sender: message.sender, subject: message.subject)
            XCTAssertEqual(model.store.currentVersion(of: other)?.isRead, false, place)
            XCTAssertEqual(model.store.markedOutsideList, [message.id], place)
            model.remindLater(messageKey: message.stableKey, id: message.id, received: message.date,
                              sender: message.sender, subject: message.subject)
            XCTAssertEqual(model.snoozes.item(for: message.stableKey)?.message.id, message.id, place)
            XCTAssertEqual(model.snoozes.item(for: message.stableKey)?.message.sender, message.sender, place)
            model.snoozes.remove(message.stableKey)

            // Its number taken by another message in the list: nothing is done to that one.
            let taken = MailMessage(
                accountID: message.accountID, mailID: message.mailID, date: Date(), isRead: false, isFlagged: false,
                messageID: "someone-else@example.org", sender: "Someone <someone@example.org>", subject: "Hello")
            model.store.loadSample(accounts: model.store.accounts, messages: model.store.allCached + [taken], unreadTotal: 1, phase: .loaded)
            XCTAssertFalse(model.open(messageKey: message.stableKey, id: message.id, received: message.date,
                                      sender: message.sender, subject: message.subject), place)
            model.markRead(messageKey: message.stableKey, id: message.id, received: message.date,
                           sender: message.sender, subject: message.subject)
            XCTAssertEqual(model.store.currentVersion(of: taken)?.isRead, false, place)
        }

        // Renumbered by Mail: the same account, the same second, sender and subject.
        let model = AppModel(sample: .list)
        let message = ada(model)
        let moved = MailMessage(
            accountID: message.accountID, mailID: 9_100, date: message.date, isRead: message.isRead,
            isFlagged: message.isFlagged, messageID: message.messageID, sender: message.sender, subject: message.subject)
        model.store.loadSample(accounts: model.store.accounts, messages: model.store.allCached.filter { $0.id != message.id } + [moved],
                               unreadTotal: 1, phase: .loaded)
        model.snoozes.snooze(message, until: Date().addingTimeInterval(3600))
        XCTAssertTrue(model.open(messageKey: message.stableKey, id: message.id, received: message.date))
        XCTAssertEqual(model.opened?.id, moved.id, "the reminder")
        model.back()
        model.snoozes.snooze(message, until: Date().addingTimeInterval(3600))
        model.remindLater(messageKey: message.stableKey, id: message.id, received: message.date)
        XCTAssertEqual(model.snoozes.item(for: message.stableKey)?.message.id, moved.id)
        model.snoozes.remove(message.stableKey)
        XCTAssertTrue(model.open(messageKey: message.stableKey, id: message.id, received: message.date))
        XCTAssertEqual(model.opened?.id, moved.id, "the notification about new mail")
    }

    /// A reminder posted by an older version names its message by the key alone. While that
    /// message is in the list it is the one opened and put off again, not another message
    /// that would pass for it (the same account, second, sender, subject and Message-ID).
    func testAKeyOnlyReminderActsOnItsOwnMessageWhileThatIsListed() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        let twin = MailMessage(accountID: message.accountID, mailID: 9_003, date: message.date, isRead: false, isFlagged: false,
                               messageID: message.messageID, sender: message.sender, subject: message.subject)
        model.store.loadSample(accounts: model.store.accounts, messages: model.store.allCached + [twin], unreadTotal: 1, phase: .loaded)
        model.snoozes.snooze(message, until: Date().addingTimeInterval(3600))
        XCTAssertTrue(model.open(messageKey: message.stableKey))
        XCTAssertEqual(model.opened?.id, message.id)
        model.back()
        model.remindLater(messageKey: message.stableKey)
        XCTAssertEqual(model.snoozes.item(for: message.stableKey)?.message.id, message.id)
    }

    /// A notification posted by an older version names its message by the key alone. The same
    /// mail delivered to two of the user's accounts (an alias, a list) is opened in the chosen
    /// account, or its newest copy, and Mark as Read marks that copy. Messages that only
    /// share the key are not copies of one mail, and none of them is guessed at.
    func testAKeyOnlyNotificationAboutMailInTwoAccountsActsOnOneCopy() {
        let model = AppModel(sample: .list)
        var message = ada(model)
        message.isRead = false
        let copy = MailMessage(accountID: "second-account", mailID: 9_001, date: message.date.addingTimeInterval(2), isRead: false,
                               isFlagged: false, messageID: message.messageID, sender: message.sender, subject: message.subject)
        model.store.loadSample(accounts: model.store.accounts + [MailAccount(id: "second-account", name: "Second", unread: 1)],
                               messages: model.store.allCached.filter { $0.id != message.id } + [message, copy],
                               unreadTotal: 2, phase: .loaded)
        model.prefs.selectedAccountID = ""
        XCTAssertTrue(model.open(messageKey: message.stableKey))
        XCTAssertEqual(model.opened?.id, copy.id, "the newest copy")
        model.back()
        model.prefs.selectedAccountID = message.accountID
        XCTAssertTrue(model.open(messageKey: message.stableKey))
        XCTAssertEqual(model.opened?.id, message.id, "the copy in the chosen account")
        model.back()
        model.markRead(messageKey: message.stableKey)
        XCTAssertEqual(model.store.currentVersion(of: message)?.isRead, true)
        XCTAssertEqual(model.store.currentVersion(of: copy)?.isRead, false)

        let other = MailMessage(accountID: "second-account", mailID: 9_002, date: message.date, isRead: false, isFlagged: false,
                                messageID: message.messageID, sender: "Mallory <mallory@example.net>", subject: message.subject)
        model.store.loadSample(accounts: model.store.accounts, messages: model.store.allCached.filter { $0.id != copy.id } + [other],
                               unreadTotal: 1, phase: .loaded)
        model.prefs.selectedAccountID = ""
        XCTAssertFalse(model.open(messageKey: message.stableKey))
        XCTAssertNil(model.opened)
        model.markRead(messageKey: message.stableKey)
        XCTAssertEqual(model.store.currentVersion(of: other)?.isRead, false)
    }

    /// Show on the problem bar leads to every reply the bar counts, also with a search typed;
    /// with one reply, to that reply.
    func testShowOnTheProblemBarLeadsToEveryReplyItCounts() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        let second = MailMessage(accountID: message.accountID, mailID: 9_001, date: Date(), isRead: false, isFlagged: false,
                                 messageID: "lunch-9001@example.org", sender: "Bob Example <bob@example.org>", subject: "Quarterly lunch")
        model.store.loadSample(accounts: model.store.accounts, messages: model.store.allCached + [second], unreadTotal: 1, phase: .loaded)
        for (answered, state) in [(message, ReplyDraft.SendState.failed), (second, .unconfirmed)] {
            var draft = ReplyDraft(messageKey: answered.stableKey, text: "About \(answered.subject)", replyAll: false,
                                   includeOriginal: true, updated: Date())
            draft.message = answered
            draft.sendState = state
            model.drafts.save(draft)
        }
        model.searchText = "quarterly"
        XCTAssertEqual(model.problemDrafts.count, 2)
        model.showReplyProblems()
        XCTAssertEqual(model.prefs.filter, .drafts)
        XCTAssertEqual(model.searchText, "")
        XCTAssertEqual(Set(model.listed.map(\.id)), [message.id, second.id])
        XCTAssertEqual(model.draftRows.count, model.listed.count, "the chip says what the list shows")

        model.drafts.remove(second.stableKey)
        model.prefs.filter = .all
        model.showReplyProblems()
        XCTAssertEqual(model.opened?.id, message.id)
        XCTAssertTrue(model.isComposing(under: message))
    }

    /// A reply to all that did not go out, written down before its recipients were kept: the
    /// bar does not give the sender alone as the one it was for.
    func testTheBarNamesNobodyForAnOldReplyToAll() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        var draft = ReplyDraft(messageKey: message.stableKey, text: "Yes", replyAll: true, includeOriginal: true, updated: Date())
        draft.message = message
        draft.sendState = .failed
        XCTAssertEqual(ReplyProblemBar.text([draft]), L("A reply was not sent"))
        draft.sendState = .unconfirmed
        XCTAssertEqual(ReplyProblemBar.text([draft]), L("A reply may not have been sent"))
        draft.replyAll = false
        XCTAssertEqual(ReplyProblemBar.text([draft]), L("Your reply to %@ may not have been sent.", message.shownSender))
        draft.replyAll = true
        draft.sentTo = ["ada@example.com", "babbage@example.com"]
        XCTAssertEqual(ReplyProblemBar.text([draft]), L("Your reply to %d people may not have been sent.", 2))
    }

    /// Two messages that were in the inbox at the same time are two messages, however alike:
    /// one that arrived in the same second as Ada's, with her Message-ID, sender and subject
    /// (a list's copy with a Reply-To of its own, a forgery fetched in the same batch), never
    /// takes over the reply written for her when her message leaves the inbox.
    func testAMessageSeenBesideTheOriginalNeverInheritsItsDraft() throws {
        for seenWhen in ["before the reply was begun", "after it"] {
            let model = AppModel(sample: .list)
            let message = ada(model)
            let twin = MailMessage(
                accountID: message.accountID, mailID: 9_003, date: message.date, isRead: false, isFlagged: false,
                messageID: message.messageID, sender: message.sender, subject: message.subject)
            func showTwin() {
                model.store.loadSample(accounts: model.store.accounts, messages: model.store.allCached + [twin], unreadTotal: 1, phase: .loaded)
            }
            if seenWhen == "before the reply was begun" { showTwin() }
            model.startReply(to: message, all: false)
            model.setReplyText("Between us: we can go up to 40,000.")
            model.back()
            if seenWhen == "after it" { showTwin() }
            XCTAssertFalse(model.hasDraft(for: twin), seenWhen)
            XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.hasTwin, true, seenWhen)

            // Ada's message leaves the inbox.
            model.store.loadSample(
                accounts: model.store.accounts, messages: model.store.allCached.filter { $0.id != message.id }, unreadTotal: 1, phase: .loaded)
            XCTAssertFalse(model.hasDraft(for: twin), "\(seenWhen): the other message took Ada's draft over")
            let draft = try XCTUnwrap(model.drafts.draft(for: message.stableKey))
            XCTAssertEqual(model.message(of: draft)?.id, message.id, "the draft stays with Ada's message as it was")
            model.open(twin)
            model.startReply(to: twin)
            XCTAssertNil(model.composer.messageKey, "\(seenWhen): Ada's words are not opened under the other message")
            XCTAssertNotNil(model.toast)
            model.back()
            model.prefs.filter = .drafts
            XCTAssertEqual(model.listed.map(\.id), [message.id], "\(seenWhen): the Drafts list still has it, under Ada's message")

            // The mark is kept on disk, and a drafts file from before it is read as before.
            let data = try JSONEncoder().encode(draft)
            XCTAssertEqual(try JSONDecoder().decode(ReplyDraft.self, from: data).hasTwin, true)
            var older = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            older.removeValue(forKey: "hasTwin")
            let old = try JSONDecoder().decode(ReplyDraft.self, from: JSONSerialization.data(withJSONObject: older))
            XCTAssertNil(old.hasTwin)
        }
    }

    /// One mail in two accounts, a reply begun under the first account's copy. With the
    /// second account chosen, a reply under its copy is refused with "It is in Drafts": the
    /// Drafts list of that account shows the draft that holds it up, and says whose it is.
    func testTheDraftThatHoldsUpAReplyIsInTheChosenAccountsDrafts() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        let copy = MailMessage(
            accountID: "second-account", mailID: 9_001, date: message.date, isRead: message.isRead,
            isFlagged: message.isFlagged, messageID: message.messageID, sender: message.sender, subject: message.subject)
        let accounts = model.store.accounts + [MailAccount(id: "second-account", name: "Second", unread: 0)]
        model.store.loadSample(accounts: accounts, messages: model.store.allCached + [copy], unreadTotal: 0, phase: .loaded)
        model.startReply(to: message, all: false)
        model.setReplyText("Written under the copy in my first account.")
        model.back()

        model.prefs.selectedAccountID = "second-account"
        model.open(copy)
        model.startReply(to: copy)
        XCTAssertNil(model.composer.messageKey)
        XCTAssertTrue(model.toast?.contains("Drafts") == true)
        model.back()
        model.prefs.filter = .drafts
        XCTAssertEqual(model.listed.map(\.id), [message.id], "the draft that holds the reply up")

        // Once the first copy has left the inbox, too.
        model.store.loadSample(accounts: accounts, messages: model.store.allCached.filter { $0.id != message.id }, unreadTotal: 0, phase: .loaded)
        XCTAssertEqual(model.listed.map(\.id), [message.id])

        // A draft with nothing to do with this account is not listed in it.
        model.prefs.selectedAccountID = "second-account"
        model.store.loadSample(accounts: accounts, messages: model.store.allCached.filter { $0.id != copy.id }, unreadTotal: 0, phase: .loaded)
        XCTAssertTrue(model.listed.isEmpty)
        model.prefs.selectedAccountID = ""
        XCTAssertEqual(model.listed.map(\.id), [message.id])
    }

    /// The bar at the top counts every reply that did not go out, whatever account is chosen,
    /// and its Show leads to Drafts: there they are all listed, and the Drafts chip counts
    /// what the list shows.
    func testEveryReplyTheBarCountsIsInDrafts() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        let second = MailMessage(
            accountID: "second-account", mailID: 9_001, date: Date(), isRead: false, isFlagged: false,
            messageID: "lunch-9001@example.org", sender: "Bob Example <bob@example.org>", subject: "Lunch")
        let accounts = model.store.accounts + [MailAccount(id: "second-account", name: "Second", unread: 1)]
        model.store.loadSample(accounts: accounts, messages: model.store.allCached + [second], unreadTotal: 1, phase: .loaded)
        for (answered, state) in [(message, ReplyDraft.SendState.failed), (second, ReplyDraft.SendState.unconfirmed)] {
            var draft = ReplyDraft(messageKey: answered.stableKey, text: "About \(answered.subject)", replyAll: false, includeOriginal: true, updated: Date())
            draft.message = answered
            draft.sendState = state
            model.drafts.save(draft)
        }
        model.prefs.selectedAccountID = "second-account"
        XCTAssertEqual(model.problemDrafts.count, 2)
        model.prefs.filter = .drafts
        XCTAssertEqual(Set(model.listed.map(\.id)), [message.id, second.id])
        XCTAssertEqual(model.draftRows.count, 2)

        // A draft of the other account that is only being written is not listed there, and
        // not counted either.
        model.drafts.remove(message.stableKey)
        var writing = ReplyDraft(messageKey: message.stableKey, text: "Still writing", replyAll: false, includeOriginal: true, updated: Date())
        writing.message = message
        model.drafts.save(writing)
        XCTAssertEqual(model.listed.map(\.id), [second.id])
        XCTAssertEqual(model.draftRows.count, 1)
        model.prefs.selectedAccountID = ""
        XCTAssertEqual(model.draftRows.count, 2)
    }

    /// Mail gives a message a new number when it is moved away and comes back. The draft
    /// finds it again by what the message kept; a message that only looks alike does not
    /// get it.
    func testADraftFindsItsMessageAgainUnderANewNumber() throws {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.startReply(to: message, all: false)
        model.setReplyText("Still for Ada.")
        model.back()
        let draft = try XCTUnwrap(model.drafts.draft(for: message.stableKey))

        // The message as it is after a round trip: everything the same, another number.
        var moved = message
        moved = MailMessage(
            accountID: message.accountID, mailID: 7_777, date: message.date, isRead: message.isRead, isFlagged: message.isFlagged,
            messageID: message.messageID, sender: message.sender, subject: message.subject)
        let lookalike = MailMessage(
            accountID: message.accountID, mailID: 7_778, date: message.date.addingTimeInterval(90), isRead: false, isFlagged: false,
            messageID: message.messageID, sender: message.sender, subject: message.subject)
        let elsewhere = MailMessage(
            accountID: "second-account", mailID: 7_779, date: message.date, isRead: false, isFlagged: false,
            messageID: message.messageID, sender: message.sender, subject: message.subject)

        // While the message is where it was, nothing else is taken for it.
        model.store.loadSample(
            accounts: model.store.accounts, messages: model.store.allCached + [lookalike], unreadTotal: 0, phase: .loaded)
        XCTAssertTrue(model.hasDraft(for: message))
        XCTAssertFalse(model.hasDraft(for: lookalike))

        // It is gone from under its number, and back under another (a round trip through
        // another mailbox never lists both numbers at once).
        let others = model.store.allCached.filter { $0.id != message.id && $0.id != lookalike.id }
        model.store.loadSample(
            accounts: model.store.accounts, messages: others + [lookalike, elsewhere, moved], unreadTotal: 0, phase: .loaded)
        XCTAssertTrue(model.hasDraft(for: moved))
        XCTAssertFalse(model.hasDraft(for: lookalike), "it arrived at another moment: not the same message")
        XCTAssertFalse(model.hasDraft(for: elsewhere), "nor is the copy in another account")
        XCTAssertEqual(model.message(of: draft)?.id, moved.id)
        model.openDraft(draft)
        XCTAssertEqual(model.opened?.id, moved.id)
        XCTAssertEqual(model.composer.text, "Still for Ada.")
        model.setReplyText("Still for Ada, under the new number.")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.message?.id, moved.id, "the draft now remembers the new number")

        // Gone altogether, the draft still opens on the message as it was.
        model.back()
        model.store.loadSample(accounts: model.store.accounts, messages: others + [lookalike], unreadTotal: 0, phase: .loaded)
        let kept = try XCTUnwrap(model.drafts.draft(for: message.stableKey))
        XCTAssertEqual(model.message(of: kept)?.id, moved.id, "as it was when the reply was written, not the lookalike")
        model.prefs.filter = .drafts
        XCTAssertEqual(model.listed.map(\.id), [moved.id])
    }

    /// One mail delivered to two accounts: two messages with one Message-ID. Archiving one
    /// hides that one, and a removal that waits for its reply is not forgotten when the
    /// other copy goes too.
    func testARemovalThatWaitsForItsReplyIsNotForgottenWhenTheOtherCopyIsRemovedToo() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        let twin = MailMessage(
            accountID: "second-account", mailID: 9_001, date: message.date, isRead: message.isRead,
            isFlagged: message.isFlagged, messageID: message.messageID, sender: message.sender, subject: message.subject)
        model.store.loadSample(
            accounts: model.store.accounts + [MailAccount(id: "second-account", name: "Second", unread: 0)],
            messages: model.store.allCached + [twin], unreadTotal: 0, phase: .loaded)
        XCTAssertEqual(twin.stableKey, message.stableKey, "the premise: one mail, delivered to two accounts")
        model.prefs.sendDelay = 30
        model.undo.removalDelay = 0.05
        model.startReply(to: message, all: false)
        model.setReplyText("One answer.")
        XCTAssertTrue(model.sendReply(to: message, detail: SampleData.detail(for: message)))

        model.remove(message, archive: true)
        XCTAssertFalse(model.listed.contains { $0.id == message.id })
        XCTAssertTrue(model.listed.contains { $0.id == twin.id }, "the other copy stays in the list")
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.undo.afterSend?.message.id, message.id)
        // The other copy is opened (from a notification, say) and archived as well.
        model.open(twin)
        model.remove(twin, archive: true)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.undo.afterSend?.message.id, message.id, "still waiting for its reply")
        model.commitSend()
        await eventually(!model.hasPendingWork)
        XCTAssertEqual(model.store.sampleOutbox.count, 1)
        let left = model.store.allCached.filter { $0.stableKey == message.stableKey }.map(\.id)
        XCTAssertTrue(left.isEmpty, "both copies were archived by the user; still in the inbox: \(left)")
        XCTAssertTrue(model.undo.hidden.isEmpty)
        XCTAssertNil(model.actionError)
    }

    /// A draft that was thrown away comes back to its own message, also when an empty reply
    /// was opened under another message with the same ID in the meantime.
    func testADiscardedDraftComesBackToItsOwnMessage() throws {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.startReply(to: message, all: false)
        model.setReplyText("For Ada only.")
        let other = impostor(of: message, in: model)
        model.discardReply()
        XCTAssertFalse(model.drafts.has(message.stableKey))
        // Nothing stands in the way of a reply to the other message now; it is open and empty.
        model.startReply(to: other)
        XCTAssertTrue(model.isComposing(under: other))
        model.undoDiscard()
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "For Ada only.")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.message?.id, message.id)
        XCTAssertNil(model.composer.messageKey, "the words for Ada do not appear under the other message")
        XCTAssertTrue(model.hasDraft(for: message))
        XCTAssertFalse(model.hasDraft(for: other))
    }

    // MARK: A reply that may have gone out stays marked

    /// After "nobody knows whether it went out", a second attempt that certainly fails says
    /// nothing about the first. The mark, the question before the next Send and the hint
    /// from Mail's own mark all stay.
    func testAReplyThatMayHaveGoneOutStaysMarkedWhenSendingItAgainCertainlyFails() async {
        let (model, message, detail) = writing("It may be out already.")
        let key = message.stableKey
        model.store.sampleReplyOutcome = .unknown
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        await eventually(model.undo.send == nil)
        XCTAssertEqual(model.drafts.draft(for: key)?.sendState, .unconfirmed, "the premise: nobody knows whether attempt 1 went out")
        XCTAssertEqual(model.drafts.draft(for: key)?.answeredBefore, false)

        // Asked, the user says "send again"; this time Mail is not open: certainly not sent.
        // Mail meanwhile shows the message as answered, which is what the first attempt did.
        var answered = detail
        answered.wasRepliedTo = true
        model.startReply(to: message)
        XCTAssertFalse(model.sendReply(to: message, detail: answered))
        XCTAssertEqual(model.composer.question, .sendAgain)
        model.store.sampleReplyOutcome = nil
        model.store.sampleReplyFailure = .mailNotRunning
        XCTAssertTrue(model.sendReply(to: message, detail: answered, confirmed: true))
        await eventually(model.undo.send == nil)
        XCTAssertEqual(model.store.sampleOutbox.count, 2)

        let kept = model.drafts.draft(for: key)
        XCTAssertEqual(kept?.sendState, .unconfirmed, "the first attempt may still have gone out")
        XCTAssertEqual(kept?.answeredBefore, false, "what Mail showed before the first attempt")
        XCTAssertTrue(kept?.failure?.contains("An earlier attempt") == true, kept?.failure ?? "nil")
        XCTAssertTrue(model.drafts.problemKeys.contains(key))
        XCTAssertNotNil(model.replyHint(for: message, detail: answered), "Mail's own mark still tells")

        // The user opens Mail, comes back to the draft and presses Send.
        model.store.sampleReplyFailure = nil
        model.startReply(to: message)
        XCTAssertEqual(model.drafts.draft(for: key)?.sendState, .unconfirmed, "opening it does not make it an ordinary draft")
        XCTAssertFalse(model.sendReply(to: message, detail: answered), "a reply that may already be out went off again without the question")
        XCTAssertEqual(model.composer.question, .sendAgain)
        XCTAssertEqual(model.store.sampleOutbox.count, 2, "no third hand-over to Mail, unasked")

        // Sent for certain, the mark goes.
        model.store.sampleReplyOutcome = .sent
        XCTAssertTrue(model.sendReply(to: message, detail: answered, confirmed: true))
        await eventually(model.undo.send == nil)
        XCTAssertFalse(model.drafts.has(key))
    }

    func testAReplyThatMayHaveGoneOutStaysMarkedWhenTheMacSleepsBeforeItGoesAgain() async {
        let (model, message, detail) = writing("It may be out already.", delay: 5)
        let key = message.stableKey
        model.store.sampleReplyOutcome = .held
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        model.commitSend()
        await eventually(model.undo.send == nil)
        XCTAssertEqual(model.drafts.draft(for: key)?.sendState, .unconfirmed, "the premise: Mail still holds attempt 1")
        XCTAssertTrue(model.hasReplyProblem)

        // "Send Again", answered with yes; the lid is closed during the undo time.
        model.startReply(to: message)
        XCTAssertTrue(model.sendReply(to: message, detail: detail, confirmed: true))
        model.systemWillSleep()
        XCTAssertNil(model.undo.send)
        XCTAssertEqual(model.store.sampleOutbox.count, 1, "the second attempt was never handed over")
        let after = model.drafts.draft(for: key)
        XCTAssertEqual(after?.sendState, .unconfirmed, "attempt 1 may still go out")
        XCTAssertTrue(after?.failure?.contains("went to sleep") == true && after?.failure?.contains("An earlier attempt") == true, after?.failure ?? "nil")
        XCTAssertNil(after?.isWaiting)

        // A first attempt that certainly fails is still an ordinary failure.
        let (fresh, other, otherDetail) = writing("Never left.", delay: 5)
        XCTAssertTrue(fresh.sendReply(to: other, detail: otherDetail))
        fresh.systemWillSleep()
        XCTAssertEqual(fresh.drafts.draft(for: other.stableKey)?.sendState, .failed)
        XCTAssertFalse(fresh.drafts.draft(for: other.stableKey)?.failure?.contains("An earlier attempt") ?? true)
    }

    private func key(_ code: Int, _ characters: String, flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat, keyCode: UInt16(code))!
    }

    /// A model with a reply to Ada written and ready to send.
    private func writing(_ text: String, delay: Int = 0, all: Bool = false) -> (AppModel, MailMessage, MailDetail) {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.prefs.sendDelay = delay
        model.startReply(to: message, all: all)
        model.setReplyText(text)
        return (model, message, SampleData.detail(for: message))
    }

    // MARK: Writing

    func testAReplyIsWrittenHereAndKeptAsADraft() {
        let model = AppModel(sample: .list)
        let message = ada(model)

        model.compose(.reply, for: message)
        XCTAssertEqual(model.opened?.id, message.id, "replying opens the message")
        XCTAssertEqual(model.composer.messageKey, message.stableKey)
        XCTAssertFalse(model.drafts.has(message.stableKey), "an empty reply is not a draft")

        model.setReplyText("Thank you!")
        XCTAssertTrue(model.drafts.has(message.stableKey))

        model.closeComposer()
        XCTAssertNil(model.composer.messageKey)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Thank you!", "putting the composer away keeps the text")

        model.back()
        model.open(message)
        XCTAssertNil(model.composer.messageKey, "a draft is offered, not forced on someone who came to read")
        model.startReply(to: message)
        XCTAssertEqual(model.composer.text, "Thank you!")

        model.discardReply()
        XCTAssertFalse(model.drafts.has(message.stableKey))
        XCTAssertNil(model.composer.messageKey)
    }

    func testReplyAllIsRememberedWithTheDraft() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.compose(.replyAll, for: message)
        model.setReplyText("Hello all")
        model.back()
        model.startReply(to: message)
        XCTAssertTrue(model.composer.replyAll)
        model.startReply(to: message, all: false)
        XCTAssertFalse(model.composer.replyAll)
        XCTAssertEqual(model.composer.text, "Hello all", "switching between Reply and Reply All keeps the text")
    }

    func testOpeningAnotherMessagePutsTheReplyAway() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.startReply(to: message, all: false)
        model.setReplyText("Half a thought")
        let other = model.listed.first { $0.id != message.id }!
        model.open(other)
        XCTAssertNil(model.composer.messageKey)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Half a thought")
    }

    func testClosingThePopoverKeepsTheReplyOpen() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.startReply(to: message, all: false)
        model.setReplyText("Still writing")
        model.popoverDidClose()
        XCTAssertEqual(model.opened?.id, message.id, "the popover opens again where the reply was being written")
        XCTAssertEqual(model.composer.text, "Still writing")

        model.closeComposer()
        model.popoverDidClose()
        XCTAssertNil(model.opened, "without a reply in progress it opens on the list, as before")
    }

    func testRecipients() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        let detail = SampleData.detail(for: message)
        XCTAssertEqual(model.replyRecipients(for: message, detail: detail, all: false).allAddresses, ["ada@example.com"])
        XCTAssertEqual(
            model.replyRecipients(for: message, detail: detail, all: true).allAddresses,
            ["ada@example.com", "team@example.com"], "everybody but me")
    }

    // MARK: Sending

    func testSendWaitsAndCanBeTakenBack() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        let detail = SampleData.detail(for: message)
        XCTAssertEqual(model.prefs.sendDelay, 5, "the default leaves time to undo")

        model.startReply(to: message, all: false)
        model.setReplyText("On my way.")
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        XCTAssertNotNil(model.undo.send)
        XCTAssertNil(model.composer.messageKey)
        XCTAssertFalse(model.sendReply(to: message, detail: detail), "one reply at a time")

        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(model.store.sampleOutbox.isEmpty, "nothing goes out during the undo time")

        XCTAssertTrue(model.undoLast())
        XCTAssertNil(model.undo.send)
        XCTAssertEqual(model.composer.messageKey, message.stableKey, "undo leads back to the text")
        XCTAssertEqual(model.composer.text, "On my way.")
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)
    }

    func testTheReplyThatGoesOutIsTheTextAndTheQuotedOriginal() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        let detail = SampleData.detail(for: message)
        model.prefs.sendDelay = 0

        model.startReply(to: message, all: true)
        model.setReplyText("Thank you, Ada.")
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        await eventually(model.store.sampleOutbox.count == 1)

        let sent = model.store.sampleOutbox[0]
        XCTAssertEqual(sent.key, message.stableKey)
        XCTAssertTrue(sent.toAll)
        XCTAssertEqual(sent.mode, .send)
        XCTAssertEqual(sent.expected, ["ada@example.com", "team@example.com"])
        XCTAssertTrue(sent.text.hasPrefix("Thank you, Ada."))
        XCTAssertTrue(sent.text.contains("> Hello,"), "the original is quoted")
        XCTAssertTrue(sent.text.contains("Ada Lovelace"), "and says whose words they are")

        await eventually(model.undo.send == nil)
        XCTAssertFalse(model.drafts.has(message.stableKey), "a sent reply is no longer a draft")
        XCTAssertEqual(model.toast, "Reply sent")
    }

    func testTheOriginalCanBeLeftOut() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.prefs.sendDelay = 0
        model.startReply(to: message, all: false)
        model.setIncludeOriginal(false)
        model.setReplyText("Just this.")
        model.sendReply(to: message, detail: SampleData.detail(for: message))
        await eventually(model.store.sampleOutbox.count == 1)
        XCTAssertEqual(model.store.sampleOutbox[0].text.trimmingCharacters(in: .whitespacesAndNewlines), "Just this.")
        XCTAssertFalse(model.prefs.quoteOriginal, "the choice is remembered for the next reply")
    }

    func testAnEmptyReplyIsNotSent() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.startReply(to: message, all: false)
        model.setReplyText("  \n ")
        XCTAssertFalse(model.sendReply(to: message, detail: SampleData.detail(for: message)))
        XCTAssertNil(model.undo.send)
        XCTAssertNotNil(model.composer.error)
    }

    func testAReplyWithoutAnyRecipientIsNotSent() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        var detail = SampleData.detail(for: message)
        detail.fromHeader = "undisclosed"
        var nobody = message
        nobody.sender = ""
        model.startReply(to: message, all: false)
        model.setReplyText("Hello?")
        XCTAssertFalse(model.sendReply(to: nobody, detail: detail))
        XCTAssertNil(model.undo.send)
    }

    func testTheFirstReplyEverAsksBeforeItGoesOut() async {
        let (model, message, detail) = writing("First one")
        model.prefs.sendConfirmed = false

        XCTAssertFalse(model.sendReply(to: message, detail: detail))
        XCTAssertEqual(model.composer.question, .firstSend)
        XCTAssertNil(model.undo.send)
        XCTAssertEqual(model.composer.messageKey, message.stableKey, "the reply stays on screen")

        model.setReplyText("First one, reworded")
        XCTAssertNil(model.composer.question, "typing again takes the question away")
        XCTAssertFalse(model.sendReply(to: message, detail: detail))
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)

        XCTAssertTrue(model.sendReply(to: message, detail: detail, confirmed: true))
        await eventually(model.store.sampleOutbox.count == 1)
        XCTAssertTrue(model.prefs.sendConfirmed)
        await eventually(model.undo.send == nil)

        model.startReply(to: message, all: false)
        model.setReplyText("Second one")
        XCTAssertTrue(model.sendReply(to: message, detail: detail), "it is asked once")
    }

    func testAnErrorFromMailMeansNotSentAndTheDraftSaysWhy() async {
        let (model, message, detail) = writing("Did this arrive?")
        model.popoverWillOpen()
        model.store.sampleReplyFailure = .messageGone
        model.sendReply(to: message, detail: detail)
        await eventually(model.undo.send == nil)

        XCTAssertNotNil(model.actionError)
        XCTAssertNil(model.toast, "it must not say that the reply was sent")
        XCTAssertEqual(model.composer.messageKey, message.stableKey, "the text is back on screen")
        XCTAssertNotNil(model.composer.error)
        let draft = model.drafts.draft(for: message.stableKey)
        XCTAssertEqual(draft?.text, "Did this arrive?")
        XCTAssertEqual(draft?.sendState, .writing, "once its writer has seen why, it is an ordinary draft again")
        XCTAssertTrue(model.problemDrafts.isEmpty)
    }

    func testAFailedReplyWaitsToBeSeenWhileThePopoverIsClosed() async {
        let (model, message, detail) = writing("Sent and then walked away")
        model.store.sampleReplyFailure = .timedOut
        model.sendReply(to: message, detail: detail)
        await eventually(model.undo.send == nil)

        XCTAssertNil(model.composer.messageKey, "nothing opens behind the user's back")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .failed)
        XCTAssertEqual(model.problemDrafts.map(\.messageKey), [message.stableKey])
        XCTAssertTrue(model.hasReplyProblem, "the menu bar icon says so")
        XCTAssertTrue(ReplyProblemBar.text(model.problemDrafts).contains("Ada"))

        model.popoverWillOpen()
        XCTAssertNotNil(model.actionError, "what went wrong is still to be read")
        model.openDraft(model.problemDrafts[0])
        XCTAssertEqual(model.composer.text, "Sent and then walked away")
        XCTAssertNotNil(model.composer.error)
        XCTAssertFalse(model.hasReplyProblem)
    }

    func testAReplyNobodyKnowsAboutIsMarkedAndAsksBeforeItGoesOutAgain() async {
        let (model, message, detail) = writing("Maybe sent")
        model.store.sampleReplyOutcome = .unknown
        model.sendReply(to: message, detail: detail)
        await eventually(model.undo.send == nil)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .unconfirmed)
        XCTAssertNil(model.toast)

        model.startReply(to: message)
        XCTAssertNotNil(model.composer.error)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .unconfirmed, "looking at it does not make it sure")

        model.store.sampleReplyOutcome = nil
        XCTAssertFalse(model.sendReply(to: message, detail: detail), "never again by one key press")
        XCTAssertEqual(model.composer.question, .sendAgain)
        XCTAssertEqual(model.store.sampleOutbox.count, 1)

        XCTAssertTrue(model.sendReply(to: message, detail: detail, confirmed: true))
        await eventually(model.store.sampleOutbox.count == 2)
        await eventually(!model.drafts.has(message.stableKey))
    }

    func testAReplyMailIsHoldingIsNotCalledSent() async {
        let (model, message, detail) = writing("Stuck on a question")
        model.store.sampleReplyOutcome = .held
        model.sendReply(to: message, detail: detail)
        await eventually(model.undo.send == nil)
        let draft = model.drafts.draft(for: message.stableKey)
        XCTAssertEqual(draft?.sendState, .unconfirmed)
        XCTAssertNotNil(draft?.failure)
        XCTAssertNotNil(model.actionError)
        XCTAssertNil(model.toast)
    }

    func testWhenMailsReplyDiffersNothingIsSentAndTheDraftStays() async {
        let (model, message, detail) = writing("First try")
        model.store.sampleReplyOutcome = .notSent(.recipients(["eve@example.com"]))
        model.sendReply(to: message, detail: detail)
        await eventually(model.undo.send == nil)
        var draft = model.drafts.draft(for: message.stableKey)
        XCTAssertEqual(draft?.sendState, .failed)
        XCTAssertEqual(draft?.text, "First try")
        XCTAssertTrue(draft?.failure?.contains("eve@example.com") == true, "it says who Mail would have written to")
        XCTAssertNil(model.toast, "it must not say that the reply was sent")

        model.store.sampleReplyOutcome = .notSent(.text)
        model.startReply(to: message)
        model.setReplyText("Second try")
        model.sendReply(to: message, detail: detail)
        await eventually(model.undo.send == nil)
        draft = model.drafts.draft(for: message.stableKey)
        XCTAssertEqual(draft?.text, "Second try")
        XCTAssertEqual(draft?.sendState, .failed)
    }

    func testEveryReasonForNotSendingIsExplained() {
        let problems: [ReplyProblem] = [
            .wrongMessage, .text, .recipients([]), .recipients(["a@example.com", "b@example.com", "c@example.com", "d@example.com", "e@example.com"]),
            .sender("Eve <eve@example.com>"), .preparing, .stalled,
        ]
        let texts = problems.map(AppModel.explain)
        XCTAssertEqual(Set(texts).count, texts.count)
        XCTAssertTrue(texts[3].contains("d@example.com"))
        XCTAssertFalse(texts[3].contains("e@example.com"), "a long list is cut")
        XCTAssertTrue(texts[4].contains("eve@example.com"))
    }

    func testMailsOwnMarkTellsWhetherAnUnsureReplyWentOut() async {
        let (model, message, detail) = writing("Did it go?")
        XCTAssertFalse(detail.wasRepliedTo)
        model.store.sampleReplyOutcome = .unknown
        model.sendReply(to: message, detail: detail)
        await eventually(model.undo.send == nil)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.answeredBefore, false)

        XCTAssertNil(model.replyHint(for: message, detail: detail))
        var answered = detail
        answered.wasRepliedTo = true
        XCTAssertNotNil(model.replyHint(for: message, detail: answered))
    }

    func testAnEncryptedMessageIsNotAnsweredFromHere() {
        let (model, message, plain) = writing("Secret answer")
        var detail = plain
        detail.isEncrypted = true
        XCTAssertFalse(model.sendReply(to: message, detail: detail))
        XCTAssertNil(model.undo.send)
        XCTAssertNotNil(model.composer.error)
        XCTAssertNil(model.replyQuote(for: message, detail: detail), "decrypted text never leaves in a reply that is not encrypted")
        XCTAssertEqual(model.replyBody(for: message, detail: detail), "Secret answer")
    }

    func testTheQuoteIsWhatWasOnScreen() {
        let (model, message, detail) = writing("Agreed.")
        let body = model.replyBody(for: message, detail: detail, quoting: "What the formatted message showed.")
        XCTAssertTrue(body.hasPrefix("Agreed."))
        XCTAssertTrue(body.contains("> What the formatted message showed."))
        XCTAssertFalse(body.contains("> Hello,"), "not another version the message carries beside it")
    }

    func testContinuingInMailHandsTheTextOver() async {
        let (model, message, detail) = writing("To be finished in Mail")
        model.continueReplyInMail(to: message, detail: detail)
        await eventually(model.store.sampleOutbox.count == 1)
        XCTAssertEqual(model.store.sampleOutbox[0].mode, .window)
        XCTAssertTrue(model.store.sampleOutbox[0].text.hasPrefix("To be finished in Mail"))
        await eventually(!model.drafts.has(message.stableKey))
        XCTAssertNil(model.composer.messageKey)
    }

    func testContinuingInMailKeepsTheDraftWhenTheTextDidNotArrive() async {
        let (model, message, detail) = writing("Too precious to lose")
        model.store.sampleReplyOutcome = .openedInMail(filled: false)
        model.continueReplyInMail(to: message, detail: detail)
        await eventually(model.store.sampleOutbox.count == 1)
        await eventually(model.actionError != nil)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Too precious to lose")
    }

    // MARK: Drafts

    func testADiscardedDraftCanBeBroughtBack() {
        let (model, message, _) = writing("Not sure about this")
        model.discardReply()
        XCTAssertFalse(model.drafts.has(message.stableKey))
        XCTAssertNil(model.composer.messageKey)
        XCTAssertEqual(model.undo.discarded?.text, "Not sure about this")

        XCTAssertTrue(model.undoLast(), "⌘Z")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Not sure about this")
        XCTAssertEqual(model.composer.messageKey, message.stableKey, "and it is open again")
        XCTAssertNil(model.undo.discarded)
        XCTAssertFalse(model.undoLast())
    }

    func testADiscardedDraftIsGoneWhenThePopoverClosesOrWritingStartsAgain() {
        let (model, message, _) = writing("One")
        model.discardReply()
        model.popoverDidClose()
        XCTAssertNil(model.undo.discarded)

        model.startReply(to: message, all: false)
        model.setReplyText("Two")
        model.closeComposer()
        model.discardDraft(of: message)
        XCTAssertEqual(model.undo.discarded?.text, "Two")
        model.startReply(to: message, all: false)
        model.setReplyText("Three")
        XCTAssertNil(model.undo.discarded, "there is nothing to put back over new text")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Three")
    }

    func testTheDraftsFilterListsRepliesInProgress() {
        let (model, message, _) = writing("Later")
        model.back()
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.message?.id, message.id, "the draft carries its message")
        model.prefs.filter = .drafts
        XCTAssertEqual(model.listed.map(\.id), [message.id])

        model.deleteDrafts()
        XCTAssertEqual(model.drafts.count, 0)
        XCTAssertTrue(model.listed.isEmpty)
        XCTAssertNil(model.undo.discarded, "deleted for good")
    }

    // MARK: Keys

    func testWhileAReplyIsOpenLettersCannotArchiveOrDelete() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.startReply(to: message, all: false)
        model.setReplyText("typing")

        // The cursor is in the reply: every key is text.
        XCTAssertFalse(model.handleKey(key(kVK_ANSI_E, "e"), isEditingText: true))
        XCTAssertFalse(model.handleKey(key(kVK_Delete, "\u{7F}"), isEditingText: true))
        XCTAssertFalse(model.handleKey(key(kVK_DownArrow, ""), isEditingText: true))
        // The cursor is somewhere else: still nothing a stray letter can break.
        XCTAssertFalse(model.handleKey(key(kVK_ANSI_E, "e"), isEditingText: false))
        XCTAssertFalse(model.handleKey(key(kVK_Delete, "\u{7F}"), isEditingText: false))
        XCTAssertEqual(model.opened?.id, message.id)
        XCTAssertNil(model.undo.removal)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })

        // Esc puts the composer away and keeps the draft; the next Esc leaves the message.
        XCTAssertTrue(model.handleKey(key(kVK_Escape, "\u{1B}"), isEditingText: true))
        XCTAssertNil(model.composer.messageKey)
        XCTAssertTrue(model.drafts.has(message.stableKey))
        XCTAssertTrue(model.handleKey(key(kVK_Escape, "\u{1B}"), isEditingText: false))
        XCTAssertNil(model.opened)
    }

    /// Esc takes back the question before the first send (or before sending again) and
    /// leaves the reply as it was; only the next Esc puts the composer away.
    func testEscTakesBackTheQuestionFirst() {
        let (model, message, detail) = writing("First one")
        model.prefs.sendConfirmed = false
        XCTAssertFalse(model.sendReply(to: message, detail: detail))
        XCTAssertEqual(model.composer.question, .firstSend)

        XCTAssertTrue(model.handleKey(key(kVK_Escape, "\u{1B}"), isEditingText: true))
        XCTAssertNil(model.composer.question)
        XCTAssertEqual(model.composer.messageKey, message.stableKey, "the reply is still open")
        XCTAssertEqual(model.composer.text, "First one")

        // The same with the keyboard elsewhere in the message.
        XCTAssertFalse(model.sendReply(to: message, detail: detail))
        XCTAssertTrue(model.handleKey(key(kVK_Escape, "\u{1B}"), isEditingText: false))
        XCTAssertNil(model.composer.question)
        XCTAssertEqual(model.composer.messageKey, message.stableKey)
        XCTAssertEqual(model.opened?.id, message.id)

        XCTAssertTrue(model.handleKey(key(kVK_Escape, "\u{1B}"), isEditingText: true))
        XCTAssertNil(model.composer.messageKey, "then Esc puts the composer away")
    }

    /// The message view asks its own question (a link that opens another site than it says):
    /// Esc puts that away first, and leaves the message only when it is pressed again.
    func testEscPutsAwayTheMessagesOwnQuestionFirst() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.open(message)
        var asking = true
        model.dismissMessageQuestion = {
            guard asking else { return false }
            asking = false
            return true
        }
        XCTAssertTrue(model.handleKey(key(kVK_Escape, "\u{1B}"), isEditingText: false))
        XCTAssertEqual(model.opened?.id, message.id, "the first Esc only put the question away")
        XCTAssertFalse(asking)
        XCTAssertTrue(model.handleKey(key(kVK_Escape, "\u{1B}"), isEditingText: false))
        XCTAssertNil(model.opened)
    }

    /// The bar that counts down to sending names whom the reply goes to, as the composer
    /// showed it: not the sender of the message when it goes to others too, or elsewhere.
    func testTheCountdownNamesWhomTheReplyGoesTo() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        func outgoing(_ expected: [String]) -> OutgoingReply {
            OutgoingReply(message: message, draft: ReplyDraft(messageKey: message.stableKey, text: "x", replyAll: false, includeOriginal: true, updated: Date()),
                          body: "x", expected: expected, deadline: Date())
        }
        XCTAssertEqual(SendBar.countdown(outgoing(["ada@example.com"]), seconds: 5), "Sending to \(message.senderName) in 5 seconds…")
        XCTAssertEqual(SendBar.countdown(outgoing(["ADA@example.com"]), seconds: 1), "Sending to \(message.senderName) in 1 second…")
        XCTAssertEqual(SendBar.countdown(outgoing(["replies@lists.example.com"]), seconds: 5), "Sending to replies@lists.example.com in 5 seconds…")
        XCTAssertEqual(SendBar.countdown(outgoing(["ada@example.com", "team@example.com", "bob@example.com"]), seconds: 5), "Sending to 3 people in 5 seconds…")
        XCTAssertEqual(SendBar.countdown(outgoing(["ada@example.com", "team@example.com"]), seconds: 1), "Sending to 2 people in 1 second…")

        // The sender wrote another address as their name: the bar names the address the
        // reply really goes to, as the To line does.
        var posing = message
        posing.sender = "\"boss@company.example\" <x@evil.example>"
        let reply = OutgoingReply(message: posing, draft: ReplyDraft(messageKey: posing.stableKey, text: "x", replyAll: false, includeOriginal: true, updated: Date()),
                                  body: "x", expected: ["x@evil.example"], deadline: Date())
        XCTAssertEqual(SendBar.countdown(reply, seconds: 5), "Sending to x@evil.example in 5 seconds…")
        XCTAssertEqual(reply.recipientForText, "x@evil.example")
    }

    /// The bar at the top of the list never says "not sent" of a reply that may have gone.
    func testTheProblemBarTellsUnsureRepliesApartFromUnsentOnes() {
        func draft(_ state: ReplyDraft.SendState) -> ReplyDraft {
            var draft = ReplyDraft(messageKey: UUID().uuidString, text: "x", replyAll: false, includeOriginal: true, updated: Date())
            draft.sendState = state
            return draft
        }
        XCTAssertEqual(ReplyProblemBar.text([draft(.failed), draft(.failed)]), "2 replies were not sent.")
        XCTAssertEqual(ReplyProblemBar.text([draft(.unconfirmed), draft(.unconfirmed)]), "2 replies may not have been sent.")
        XCTAssertEqual(ReplyProblemBar.text([draft(.failed), draft(.unconfirmed)]), "2 replies were not sent, or may not have been.")
        XCTAssertEqual(ReplyProblemBar.text([draft(.unconfirmed)]), "A reply may not have been sent")
        XCTAssertEqual(ReplyProblemBar.text([draft(.failed)]), "A reply was not sent")
    }

    /// A sender who wrote another address as their name is never named by it: not in the bar
    /// about a reply that may not have gone, not on the composer's To line while it loads.
    func testASenderWrittenAddressIsNeverGivenAsWhomTheReplyIsFor() {
        let model = AppModel(sample: .list)
        var posing = ada(model)
        posing.sender = "\"boss@company.example\" <mallory@evil.example>"
        var draft = ReplyDraft(messageKey: posing.stableKey, text: "x", replyAll: false, includeOriginal: true, updated: Date())
        draft.message = posing
        draft.sendState = .unconfirmed
        XCTAssertEqual(ReplyProblemBar.text([draft]), "Your reply to mallory@evil.example may not have been sent.")
        draft.sendState = .failed
        XCTAssertEqual(ReplyProblemBar.text([draft]), "Your reply to mallory@evil.example wasn't sent.")
        XCTAssertEqual(posing.shownSender, "mallory@evil.example")

        // An ordinary name stays a name; a sender with no address at all is nobody in particular.
        XCTAssertEqual(ada(model).shownSender, ada(model).senderName)
        posing.sender = "Mario Rossi <mario@example.com>"
        XCTAssertEqual(posing.shownSender, "Mario Rossi")
        posing.sender = "mario@example.com"
        XCTAssertEqual(posing.shownSender, "mario@example.com")
        posing.sender = "\"boss@company.example\""
        XCTAssertEqual(posing.shownSender, "Unknown sender")
        posing.sender = ""
        XCTAssertEqual(posing.shownSender, "Unknown sender")
    }

    /// The bar at the top names whom a reply that did not go out was for, the way the To
    /// line, the countdown and the quit question did: the address a Reply-To asked for, not
    /// the sender's own name; how many people, for a reply to several.
    func testTheProblemBarNamesWhomTheReplyWasFor() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        var draft = ReplyDraft(messageKey: message.stableKey, text: "x", replyAll: false, includeOriginal: true, updated: Date())
        draft.message = message
        draft.sendState = .unconfirmed
        draft.sentTo = ["list@example.org"]
        XCTAssertEqual(ReplyProblemBar.text([draft]), "Your reply to list@example.org may not have been sent.")
        draft.sentTo = ["ADA@example.com"]
        XCTAssertEqual(ReplyProblemBar.text([draft]), "Your reply to Ada Lovelace may not have been sent.")
        draft.sentTo = ["ada@example.com", "team@example.com"]
        draft.sendState = .failed
        XCTAssertEqual(ReplyProblemBar.text([draft]), "Your reply to 2 people wasn't sent.")
        draft.sentTo = nil
        XCTAssertEqual(ReplyProblemBar.text([draft]), "Your reply to Ada Lovelace wasn't sent.", "a draft from before names the sender")

        // Send writes down whom the reply goes to, as the countdown names them.
        let (sending, answered, detail) = writing("Maybe sent", all: true)
        sending.store.sampleReplyOutcome = .unknown
        sending.sendReply(to: answered, detail: detail)
        await eventually(sending.undo.send == nil)
        let sent = try? XCTUnwrap(sending.drafts.draft(for: answered.stableKey))
        XCTAssertEqual(sent?.sentTo, sending.store.sampleOutbox.first?.expected)
        XCTAssertEqual(sent.map { ReplyProblemBar.text([$0]) }, "Your reply to 2 people may not have been sent.")
    }

    func testHoldingTheSendKeysDownDoesNotSendAgain() async {
        let (model, _, _) = writing("Once")
        XCTAssertTrue(
            model.handleKey(key(kVK_Return, "\r", flags: .command, isRepeat: true), isEditingText: true),
            "a key that repeats is swallowed")
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertNil(model.undo.send)
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)
    }

    func testRStartsAReplyFromTheListAndFromAMessage() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.highlightedID = message.id
        XCTAssertTrue(model.handleKey(key(kVK_ANSI_R, "r"), isEditingText: false))
        XCTAssertEqual(model.composer.messageKey, message.stableKey)
        XCTAssertFalse(model.composer.replyAll)

        model.closeComposer()
        XCTAssertTrue(model.handleKey(key(kVK_ANSI_A, "a"), isEditingText: false))
        XCTAssertTrue(model.composer.replyAll)
    }

    // MARK: Archive and Trash

    func testAnArchivedMessageCanBeTakenBack() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.open(message)
        model.remove(message, archive: true)

        XCTAssertNil(model.opened, "back to the list")
        XCTAssertFalse(model.listed.contains { $0.id == message.id }, "gone from the list at once")
        XCTAssertEqual(model.undo.removal, PendingRemoval(message: model.store.currentVersion(of: message)!, archive: true))
        XCTAssertNotNil(model.store.currentVersion(of: message), "Mail has not been told yet")

        XCTAssertTrue(model.handleKey(key(kVK_ANSI_Z, "z", flags: .command), isEditingText: false), "⌘Z")
        XCTAssertNil(model.undo.removal)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
        XCTAssertEqual(model.highlightedID, message.id)

        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertNotNil(model.store.currentVersion(of: message), "and it stays")
        XCTAssertFalse(model.undoLast(), "nothing left to undo")
    }

    func testARemovalBecomesFinalAfterItsTime() async {
        let model = AppModel(sample: .list)
        model.undo.removalDelay = 0.05
        let message = ada(model)
        model.snoozes.snooze(message, until: Date().addingTimeInterval(3600))
        model.remove(message, archive: false)
        XCTAssertNotNil(model.store.currentVersion(of: message))
        await eventually(model.store.currentVersion(of: message) == nil)
        await eventually(!model.hasPendingWork)
        XCTAssertNil(model.undo.removal)
        XCTAssertTrue(model.undo.hidden.isEmpty)
        XCTAssertNil(model.snoozes.item(for: message.stableKey), "its reminder goes with it")
    }

    func testTheNextRemovalMakesTheOneBeforeFinal() async {
        let model = AppModel(sample: .list)
        let first = model.listed[1]
        let second = model.listed[2]
        model.remove(first, archive: true)
        model.remove(second, archive: true)
        XCTAssertEqual(model.undo.removal?.message.id, second.id)
        await eventually(model.store.currentVersion(of: first) == nil)
        XCTAssertNotNil(model.store.currentVersion(of: second), "only the last one can still be undone")
        XCTAssertFalse(model.listed.contains { $0.id == first.id || $0.id == second.id })
    }

    func testClosingThePopoverMakesARemovalFinal() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.remove(message, archive: true)
        model.popoverDidClose()
        XCTAssertNil(model.undo.removal)
        await eventually(model.store.currentVersion(of: message) == nil)
    }

    func testAReplyGoesOutBeforeItsMessageIsArchived() async {
        let model = AppModel(sample: .list)
        model.undo.removalDelay = 0.05
        model.prefs.sendDelay = 30
        let message = ada(model)
        model.startReply(to: message, all: false)
        model.setReplyText("Done, archiving this.")
        model.sendReply(to: message, detail: SampleData.detail(for: message))

        // Reply, then archive straight away: the classic. The archive must not strand the
        // reply, and it must not hurry it either: the time to take it back was promised.
        model.remove(message, archive: true)
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(model.undo.removal, "the removal's own time is over")
        XCTAssertEqual(model.undo.afterSend?.message.id, message.id, "and it waits for the reply")
        XCTAssertEqual(model.undo.send?.isSending, false, "the reply can still be taken back")
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)
        XCTAssertNotNil(model.store.currentVersion(of: message), "Mail has not been told")
        XCTAssertFalse(model.listed.contains { $0.id == message.id }, "but the message is out of sight")

        model.commitSend()   // the reply's time is up
        await eventually(model.store.currentVersion(of: message) == nil)
        XCTAssertEqual(model.store.sampleOutbox.map(\.key), [message.stableKey], "the reply was sent first")
        await eventually(!model.hasPendingWork)
        XCTAssertFalse(model.drafts.has(message.stableKey))
        XCTAssertNil(model.undo.afterSend)
    }

    func testArchivingNeverCutsTheTimeToTakeAReplyBack() async {
        let (model, message, detail) = writing("Thirty seconds to change my mind", delay: 30)
        let other = model.listed.first { $0.id != message.id }!
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        model.remove(message, archive: true)
        // Archiving another message makes the first removal final...
        model.remove(other, archive: true)
        XCTAssertEqual(model.undo.send?.isSending, false, "...but not the reply")
        // ...and so does closing the popover.
        model.popoverDidClose()
        XCTAssertEqual(model.undo.send?.isSending, false)
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)

        // Taking the reply back brings its message back with it: a message that has left the
        // inbox could not be answered.
        XCTAssertTrue(model.undoLast(), "⌘Z still takes the reply back")
        XCTAssertNil(model.undo.send)
        XCTAssertNil(model.undo.afterSend)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
        XCTAssertEqual(model.composer.messageKey, message.stableKey)
        XCTAssertEqual(model.composer.text, "Thirty seconds to change my mind")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .writing)
        XCTAssertNil(model.drafts.draft(for: message.stableKey)?.isWaiting)

        await eventually(model.store.currentVersion(of: other) == nil)
        await eventually(!model.hasPendingWork)
        XCTAssertNotNil(model.store.currentVersion(of: message), "the answered message was never archived")
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)
    }

    func testTakingAReplyBackAlsoTakesBackARemovalThatCouldStillBeUndone() {
        let (model, message, detail) = writing("On second thoughts", delay: 30)
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        model.remove(message, archive: false)
        XCTAssertNotNil(model.undo.removal)
        model.undoSend()
        XCTAssertNil(model.undo.removal)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
        XCTAssertEqual(model.composer.messageKey, message.stableKey)
    }

    func testAMessageWithAnUnsentReplyStaysWhereItIs() {
        let (model, message, _) = writing("Half written")
        model.back()
        XCTAssertFalse(model.canRemove(message))
        model.remove(message, archive: true)
        XCTAssertNil(model.undo.removal)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
        XCTAssertNotNil(model.toast, "and says why")

        model.discardDraft(of: message)
        XCTAssertTrue(model.canRemove(message))
        model.remove(message, archive: true)
        XCTAssertEqual(model.undo.removal?.message.id, message.id)
    }

    func testWhenTheReplyFailsItsMessageIsNotArchived() async {
        let (model, message, detail) = writing("Done, archiving this.", delay: 30)
        model.undo.removalDelay = 0.05
        model.store.sampleReplyFailure = .timedOut
        model.sendReply(to: message, detail: detail)
        model.remove(message, archive: true)
        XCTAssertFalse(model.listed.contains { $0.id == message.id })
        try? await Task.sleep(for: .milliseconds(200))
        model.commitSend()   // the reply's time is up

        await eventually(!model.hasPendingWork)
        XCTAssertNotNil(model.store.currentVersion(of: message), "still in the inbox")
        XCTAssertTrue(model.listed.contains { $0.id == message.id }, "and back in the list")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .failed)
        XCTAssertNotNil(model.actionError)
    }

    func testAnAccountWithoutAnArchiveIsRememberedAndTheMessageComesBack() async {
        let model = AppModel(sample: .list)
        model.undo.removalDelay = 0.02
        let message = ada(model)
        model.store.sampleRemoveFailure = .noArchiveMailbox
        model.remove(message, archive: true)
        await eventually(!model.hasPendingWork)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
        XCTAssertNotNil(model.actionError)

        model.actionError = nil
        model.remove(message, archive: true)
        XCTAssertNil(model.undo.removal, "the second time it is not even tried")
        XCTAssertNotNil(model.actionError)
    }

    // MARK: Quitting and sleeping

    func testQuittingKeepsAWaitingReplyAsADraft() async {
        let (model, message, detail) = writing("Not yet", delay: 5)
        let other = model.listed.first { $0.id != message.id }!
        model.sendReply(to: message, detail: detail)
        model.remove(other, archive: false)
        XCTAssertTrue(model.hasPendingWork)

        await model.flushPendingWork(limit: 2)
        XCTAssertFalse(model.hasPendingWork)
        XCTAssertTrue(model.store.sampleOutbox.isEmpty, "quitting is not sending")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Not yet")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .writing)
        XCTAssertNil(model.store.currentVersion(of: other), "what was archived or deleted is carried out")
    }

    func testNothingIsSentWhileTheUserIsAskedAboutQuitting() async {
        // Send, archive the answered message, ⌘Q: the question is on the screen.
        let (model, message, detail) = writing("Not sure about this one yet", delay: 30)
        model.undo.removalDelay = 0.05
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        model.remove(message, archive: true)
        model.pauseWaitingSend()
        model.popoverDidClose()                            // the question closes the popover
        try? await Task.sleep(for: .milliseconds(300))     // the user reads; the removal's time runs out
        model.commitSend()                                 // whoever else might try
        XCTAssertEqual(model.undo.send?.isSending, false, "nothing sends a reply the user is being asked about")
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)

        // The answer: Keep as Draft.
        await model.flushPendingWork(sendWaitingReply: false, limit: 2)
        XCTAssertTrue(model.store.sampleOutbox.isEmpty, "Keep as Draft sends nothing")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Not sure about this one yet")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .writing, "the user chose this: nothing went wrong")
        XCTAssertNotNil(model.store.currentVersion(of: message), "and its message stays in the inbox")
        XCTAssertFalse(model.hasPendingWork)
    }

    func testAnsweringSendNowSendsAndThenArchives() async {
        let (model, message, detail) = writing("Go", delay: 30)
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        model.remove(message, archive: true)
        model.pauseWaitingSend()
        model.popoverDidClose()
        await model.flushPendingWork(sendWaitingReply: true, limit: 2)
        XCTAssertEqual(model.store.sampleOutbox.map(\.key), [message.stableKey])
        XCTAssertNil(model.store.currentVersion(of: message), "archived after the reply")
        XCTAssertFalse(model.drafts.has(message.stableKey))
    }

    func testAnsweringDoNotQuitStartsTheClockAgain() async {
        let (model, message, detail) = writing("Stay", delay: 1)
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        model.pauseWaitingSend()
        model.resumeWaitingSend()
        XCTAssertEqual(model.undo.send?.isSending, false)
        await eventually(model.store.sampleOutbox.count == 1)
        XCTAssertEqual(model.store.sampleOutbox[0].key, message.stableKey)
    }

    func testAReplyStoppedByTheSystemQuittingSaysSo() async {
        // Logging out or shutting down inside the undo time: nobody is asked.
        let (model, message, detail) = writing("Sent just before shutting down", delay: 5)
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.isWaiting, true, "written down the moment Send is pressed")
        await model.flushPendingWork(sendWaitingReply: false, keeping: "MailBar was closed first.", limit: 2)
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)
        let draft = model.drafts.draft(for: message.stableKey)
        XCTAssertEqual(draft?.sendState, .failed, "Send was pressed and nothing was sent: the draft says so")
        XCTAssertEqual(draft?.failure, "MailBar was closed first.")
        XCTAssertNil(draft?.isWaiting)
        XCTAssertTrue(model.hasReplyProblem, "and the menu bar icon is marked")
    }

    func testAReplyThatStoodInTheQueueThroughSleepIsNotSentAfterwards() async {
        // No time to take it back: it is committed at once, and waits its turn for Mail.
        let (model, message, detail) = writing("Before the lid closes", delay: 0)
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        XCTAssertEqual(model.undo.send?.isSending, true)
        model.systemWillSleep()                            // before its turn came
        await eventually(!model.hasPendingWork)
        XCTAssertTrue(model.store.sampleOutbox.isEmpty, "not sent hours later, with nobody watching")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .failed)
        XCTAssertNotNil(model.drafts.draft(for: message.stableKey)?.failure)
    }

    func testWhatIsTypedWhileMailOpensItsWindowIsNotLost() async {
        let (model, message, detail) = writing("First half.")
        model.store.sampleReplyDelay = 0.3                 // Mail needs a moment
        model.continueReplyInMail(to: message, detail: detail)
        model.setReplyText("First half. Second half, typed while Mail was opening.")
        await eventually(!model.isBusy)
        XCTAssertEqual(model.store.sampleOutbox.last?.text.contains("Second half"), false, "Mail got the text as it was")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "First half. Second half, typed while Mail was opening.",
                       "so what came after it is kept here")
        XCTAssertNotNil(model.actionError, "and the user is told")
        XCTAssertFalse(model.composer.isHandingOver)

        // Nothing typed in between: the draft is given up, as before.
        let (second, other, otherDetail) = writing("All of it.")
        second.continueReplyInMail(to: other, detail: otherDetail)
        await eventually(!second.isBusy)
        XCTAssertFalse(second.drafts.has(other.stableKey))
        XCTAssertNil(second.actionError)
    }

    func testAMessageMailBarCouldNotReadItselfIsNotQuoted() {
        let (model, message, detail) = writing("Thanks")
        XCTAssertNotNil(model.replyQuote(for: message, detail: detail))
        var unchecked = detail
        unchecked.isUnchecked = true
        XCTAssertNil(model.replyQuote(for: message, detail: unchecked), "it may hold a part that arrived encrypted")
        XCTAssertEqual(model.replyBody(for: message, detail: unchecked), "Thanks")
        // Not even its headers could be read: nothing says whether it arrived encrypted.
        var unknown = unchecked
        unknown.fromHeader = ""
        XCTAssertTrue(unknown.isAnsweredInMail)
        XCTAssertFalse(model.sendReply(to: message, detail: unknown), "MailBar leaves that one to Mail")
        XCTAssertEqual(model.composer.error, AppModel.cannotTellIfEncrypted)
        XCTAssertNil(model.undo.send)

        XCTAssertFalse(unchecked.isAnsweredInMail)
        XCTAssertTrue(model.sendReply(to: message, detail: unchecked), "one that is merely large can still be answered")
    }

    func testOnlyTheAccountsOwnProviderVouchesForASender() {
        let model = AppModel(sample: .list)
        let message = ada(model)
        var detail = SampleData.detail(for: message)
        detail.senderVerified = true
        detail.authServer = "mx.provider.example"
        detail.fromAddress = "ada@example.com"
        XCTAssertNil(model.vouchedSender(of: message, detail: detail), "nothing is known about this account's provider yet")
        for id in 1...8 {
            model.people.noteAuthServer("mx.provider.example", account: message.accountID, message: "seen-\(id)")
        }
        XCTAssertEqual(model.vouchedSender(of: message, detail: detail), "ada@example.com")

        // The verdict is about the From line. Mail showing another sender for the message
        // (a second From line, a line read differently) is no match.
        var other = detail
        other.fromAddress = "ada@elsewhere.example"
        XCTAssertNil(model.vouchedSender(of: message, detail: other))

        var forged = detail
        forged.authServer = "anything.mallory.example"
        XCTAssertNil(model.vouchedSender(of: message, detail: forged), "a header from a server that never spoke for this account")
        forged = detail
        forged.senderVerified = false
        XCTAssertNil(model.vouchedSender(of: message, detail: forged))
        forged = detail
        forged.fromAddress = ""
        XCTAssertNil(model.vouchedSender(of: message, detail: forged), "nobody vouches for two authors, or for none")
        XCTAssertNil(model.vouchedSender(of: message, detail: nil))
    }

    // MARK: Marks, discards and copies

    func testAReplyThatMayHaveGoneOutStillAsksAfterItsTextWasRewritten() async {
        let (model, message, detail) = writing("Did this go out?")
        model.store.sampleReplyOutcome = .unknown
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        await eventually(model.undo.send == nil)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .unconfirmed)
        XCTAssertTrue(model.hasReplyProblem)
        model.store.sampleReplyOutcome = nil

        // The user opens it, selects everything, deletes it and writes it anew.
        model.startReply(to: message)
        model.setReplyText("")
        XCTAssertTrue(model.hasReplyProblem, "nothing was resolved by emptying the editor")
        XCTAssertFalse(model.canRemove(message), "and its message stays where it is")
        model.setReplyText("Did this go out? Sending once more.")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .unconfirmed)

        XCTAssertFalse(model.sendReply(to: message, detail: detail), "a reply that may already be out asks first")
        XCTAssertEqual(model.composer.question, .sendAgain)
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(model.store.sampleOutbox.count, 1, "no second reply without the question")

        // Throwing it away is what ends it.
        model.discardReply()
        XCTAssertFalse(model.hasReplyProblem)
        XCTAssertFalse(model.drafts.has(message.stableKey))
    }

    func testUndoingADiscardBringsTheTextBackWhereTheUserIsWriting() {
        let (model, message, _) = writing("A long answer that took ten minutes to write.")
        model.setReplyAll(true)
        model.discardReply()
        XCTAssertNotNil(model.undo.discarded)

        // Looking for it: Reply again. The composer is empty, Undo is still offered.
        model.startReply(to: message)
        XCTAssertEqual(model.composer.text, "")
        XCTAssertNotNil(model.undo.discarded)
        XCTAssertTrue(model.undoLast())
        XCTAssertEqual(model.composer.text, "A long answer that took ten minutes to write.")
        XCTAssertTrue(model.composer.replyAll)

        // The next key press adds to the text; it does not write over it.
        model.setReplyText(model.composer.text + " N")
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "A long answer that took ten minutes to write. N")
    }

    func testUndoingADiscardNeverLeavesAReplyWithoutItsMessage() async {
        // While the archive can still be taken back, the message comes back with its reply.
        let (model, message, _) = writing("Answer I threw away by mistake")
        model.discardReply()
        model.remove(message, archive: true)        // allowed: there is no draft at this moment
        XCTAssertNotNil(model.undo.removal)
        model.undoDiscard()
        XCTAssertNil(model.undo.removal)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.text, "Answer I threw away by mistake")

        // Once Mail has been told, the discard is final as well.
        let (second, other, _) = writing("Another one")
        second.undo.removalDelay = 0.05             // 5 s in the app; a discard can be undone for 7 s
        second.discardReply()
        second.remove(other, archive: true)
        await eventually(second.store.currentVersion(of: other) == nil)
        XCTAssertNil(second.undo.discarded, "Undo is no longer offered: its message has left the inbox")
        second.undoDiscard()
        XCTAssertFalse(second.drafts.has(other.stableKey))
    }

    func testAReplyOnItsWayCannotBeReopenedThroughAnotherCopyOfItsMessage() async {
        // One mail delivered to two of the user's accounts: two rows, one Message-ID, one draft.
        let model = AppModel(sample: .list)
        let first = ada(model)
        let copy = MailMessage(
            accountID: first.accountID == "a" ? "b" : "a", mailID: 9001, date: first.date,
            isRead: first.isRead, isFlagged: first.isFlagged, messageID: first.messageID,
            sender: first.sender, subject: first.subject)
        model.store.loadSample(
            accounts: model.store.accounts, messages: model.store.allCached + [copy],
            unreadTotal: model.store.unreadTotal, phase: .loaded)
        XCTAssertEqual(copy.stableKey, first.stableKey)
        let detail = SampleData.detail(for: first)

        model.prefs.sendDelay = 30
        model.startReply(to: first, all: false)
        model.setReplyText("First version")
        XCTAssertTrue(model.sendReply(to: first, detail: detail))

        model.startReply(to: copy)
        XCTAssertNil(model.composer.messageKey, "the reply that waits to go out is not opened for writing again")
        model.setReplyText("Second version")
        XCTAssertFalse(model.sendReply(to: copy, detail: detail))

        await model.flushPendingWork(sendWaitingReply: true, limit: 2)
        XCTAssertEqual(model.store.sampleOutbox.map(\.text.isEmpty), [false])
        XCTAssertTrue(model.store.sampleOutbox[0].text.hasPrefix("First version"))
        XCTAssertFalse(model.drafts.has(first.stableKey))
    }

    func testWhatIsThrownAwayDoesNotGoOut() async {
        // Still waiting: the reply is taken back first, then thrown away.
        let (model, message, detail) = writing("Never mind", delay: 30)
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        model.remove(message, archive: true)
        model.discardDraft(of: message)
        XCTAssertNil(model.undo.send)
        XCTAssertFalse(model.drafts.has(message.stableKey))
        XCTAssertEqual(model.undo.discarded?.text, "Never mind", "and it can still be brought back")
        XCTAssertNil(model.undo.discarded?.isWaiting)
        XCTAssertTrue(model.listed.contains { $0.id == message.id }, "its message is back in the list")
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)

        // With Mail already: it can no longer be thrown away here.
        let (second, other, otherDetail) = writing("Too late", delay: 0)
        second.store.sampleReplyDelay = 0.3
        XCTAssertTrue(second.sendReply(to: other, detail: otherDetail))
        XCTAssertEqual(second.undo.send?.isSending, true)
        second.discardDraft(of: other)
        XCTAssertNil(second.undo.discarded)
        XCTAssertTrue(second.drafts.has(other.stableKey), "the mark stays until Mail has answered")
        await eventually(second.undo.send == nil)
        XCTAssertEqual(second.store.sampleOutbox.count, 1)
        XCTAssertFalse(second.drafts.has(other.stableKey))
    }

    func testAReplyThatCannotBeWrittenDownIsNotSent() async {
        let (model, message, detail) = writing("The disk is full", delay: 0)
        model.drafts.failsToWrite = true
        XCTAssertFalse(model.sendReply(to: message, detail: detail))
        XCTAssertEqual(model.composer.error, AppModel.cannotSave)
        XCTAssertNil(model.undo.send)
        XCTAssertEqual(model.composer.text, "The disk is full", "the reply stays open, as it was")
        XCTAssertNil(model.drafts.draft(for: message.stableKey)?.isWaiting)
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)

        model.drafts.failsToWrite = false
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        await eventually(model.store.sampleOutbox.count == 1)
    }

    func testTheMarkIsOnDiskBeforeMailIsAsked() async {
        let (model, message, detail) = writing("Thirty seconds", delay: 30)
        XCTAssertTrue(model.sendReply(to: message, detail: detail))
        model.remove(message, archive: true)
        model.drafts.failsToWrite = true             // the disk fills up during the wait
        model.commitSend()
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(model.store.sampleOutbox.isEmpty, "Mail is not asked for a reply nothing could keep track of")
        XCTAssertNil(model.undo.send)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .failed)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.failure, AppModel.cannotSave)
        XCTAssertTrue(model.listed.contains { $0.id == message.id }, "and its message stays")
        XCTAssertNotNil(model.store.currentVersion(of: message))
        XCTAssertFalse(model.hasPendingWork)
    }

    func testMadeUpModelsDoNotShareTheirSettings() {
        let first = AppModel(sample: .list)
        first.prefs.sendDelay = 30
        first.people.setTrusted("news@example.com", true)
        let second = AppModel(sample: .list)
        XCTAssertNotEqual(second.prefs.sendDelay, 30)
        XCTAssertFalse(second.people.isTrusted("news@example.com"))
        second.prefs.sendDelay = 10
        second.people.setTrusted("news@example.com", false)
        first.popoverWillOpen()
        XCTAssertEqual(first.prefs.sendDelay, 30, "the first does not see what the second wrote")
        XCTAssertTrue(first.people.isTrusted("news@example.com"))
    }

    func testQuittingSendsAWaitingReplyWhenToldTo() async {
        let (model, message, detail) = writing("Sent on the way out", delay: 5)
        model.sendReply(to: message, detail: detail)
        await model.flushPendingWork(sendWaitingReply: true, limit: 2)
        XCTAssertFalse(model.hasPendingWork)
        XCTAssertEqual(model.store.sampleOutbox.count, 1)
        XCTAssertFalse(model.drafts.has(message.stableKey))
    }

    func testAReplyStillWithMailWhenTimeRunsOutKeepsItsDraftMarked() async {
        let (model, message, detail) = writing("Slow one")
        model.store.sampleReplyDelay = 1.5
        model.sendReply(to: message, detail: detail)
        await model.flushPendingWork(limit: 0.2)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .unconfirmed, "written down before Mail was asked")
    }

    func testGoingToSleepDoesNotSendLater() async {
        let (model, message, detail) = writing("Before the lid closes", delay: 30)
        model.sendReply(to: message, detail: detail)
        model.systemWillSleep()
        XCTAssertNil(model.undo.send)
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)
        let draft = model.drafts.draft(for: message.stableKey)
        XCTAssertEqual(draft?.sendState, .failed)
        XCTAssertNotNil(draft?.failure)
        XCTAssertTrue(model.hasReplyProblem)
    }

    func testATimerThatFiresFarTooLateDoesNotSend() async {
        let (model, message, detail) = writing("From before the nap", delay: 1)
        model.sendReply(to: message, detail: detail)
        // As if the Mac had slept through the deadline.
        model.undo.send?.deadline = Date().addingTimeInterval(-AppModel.lateSendLimit - 5)
        await eventually(model.undo.send == nil)
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)
        XCTAssertEqual(model.drafts.draft(for: message.stableKey)?.sendState, .failed)
    }

    func testAskingAboutAWaitingReplyStopsItsClock() async {
        let (model, message, detail) = writing("Hold on", delay: 1)
        model.sendReply(to: message, detail: detail)
        model.pauseWaitingSend()
        try? await Task.sleep(for: .milliseconds(1250))
        XCTAssertNotNil(model.undo.send, "still waiting")
        XCTAssertTrue(model.store.sampleOutbox.isEmpty)

        model.resumeWaitingSend()
        XCTAssertNotNil(model.undo.send)
        await eventually(model.store.sampleOutbox.count == 1)
        XCTAssertEqual(model.store.sampleOutbox[0].key, message.stableKey)
    }

    // MARK: Gestures, end to end

    func testSwipingARowArchivesItWithUndo() async {
        let model = AppModel(sample: .list)
        let message = model.listed[2]
        model.gestures.listFrame = CGRect(x: 0, y: 100, width: 440, height: 400)
        model.gestures.rowFrames = [message.id: CGRect(x: 6, y: 200, width: 428, height: 60)]
        let point = CGPoint(x: 200, y: 230)

        XCTAssertFalse(model.handleScroll(ScrollSample(stage: .began), at: point))
        for _ in 0..<12 {
            XCTAssertTrue(model.handleScroll(ScrollSample(stage: .moved, dx: -12), at: point))
        }
        XCTAssertEqual(model.gestures.swipeRowID, message.id)
        XCTAssertEqual(model.gestures.swipeAction, .archive)
        XCTAssertTrue(model.gestures.swipeArmed)
        XCTAssertFalse(model.handleScroll(ScrollSample(stage: .ended), at: point))

        await eventually(model.undo.removal?.message.id == message.id)
        XCTAssertFalse(model.listed.contains { $0.id == message.id })
        await eventually(model.gestures.swipeRowID == nil)
        model.undoRemoval()
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
    }

    func testSwipingAMessageWithAnUnsentReplyLeavesItInPlace() async {
        let model = AppModel(sample: .list)
        let message = model.listed[2]
        model.startReply(to: message, all: false)
        model.setReplyText("Half written")
        model.back()
        model.gestures.listFrame = CGRect(x: 0, y: 100, width: 440, height: 400)
        model.gestures.rowFrames = [message.id: CGRect(x: 6, y: 200, width: 428, height: 60)]
        let point = CGPoint(x: 200, y: 230)
        _ = model.handleScroll(ScrollSample(stage: .began), at: point)
        for _ in 0..<12 { _ = model.handleScroll(ScrollSample(stage: .moved, dx: -12), at: point) }
        XCTAssertEqual(model.gestures.swipeAction, .archive)
        _ = model.handleScroll(ScrollSample(stage: .ended), at: point)

        await eventually(model.gestures.swipeRowID == nil)
        XCTAssertNil(model.undo.removal)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
        XCTAssertNotNil(model.toast)
    }

    /// A swipe that starts on the Undo bar over the list leaves the row underneath alone.
    func testASwipeOnTheUndoBarIsNotASwipeOfTheRowUnderIt() async {
        let model = AppModel(sample: .list)
        let message = model.listed[2]
        model.gestures.listFrame = CGRect(x: 0, y: 100, width: 440, height: 400)
        model.gestures.rowFrames = [message.id: CGRect(x: 6, y: 200, width: 428, height: 60)]
        model.gestures.noticeFrame = CGRect(x: 60, y: 210, width: 320, height: 36)
        let onTheBar = CGPoint(x: 200, y: 228)
        _ = model.handleScroll(ScrollSample(stage: .began), at: onTheBar)
        for _ in 0..<12 {
            XCTAssertFalse(model.handleScroll(ScrollSample(stage: .moved, dx: -12), at: onTheBar), "the bar's events go on")
        }
        _ = model.handleScroll(ScrollSample(stage: .ended), at: onTheBar)
        XCTAssertNil(model.gestures.swipeRowID)
        XCTAssertNil(model.undo.removal)

        // Beside the bar, where the row shows through, the row is swiped as usual.
        let beside = CGPoint(x: 70, y: 228)
        _ = model.handleScroll(ScrollSample(stage: .began), at: beside)
        for _ in 0..<12 { _ = model.handleScroll(ScrollSample(stage: .moved, dx: -12), at: beside) }
        XCTAssertEqual(model.gestures.swipeRowID, message.id)
        _ = model.handleScroll(ScrollSample(stage: .ended), at: beside)
        await eventually(model.undo.removal?.message.id == message.id)
    }

    /// An account known to have no Archive mailbox: the row does not fly out and jump back,
    /// it springs back and the reason is shown.
    func testSwipeArchivingWithoutAnArchiveMailboxSpringsBack() async {
        let model = AppModel(sample: .list)
        let message = model.listed[2]
        // Mail said so once, when another message of the account was archived.
        model.store.sampleRemoveFailure = .noArchiveMailbox
        _ = await model.store.remove(message, archive: true)
        model.store.sampleRemoveFailure = nil
        XCTAssertTrue(model.store.accountsWithoutArchive.contains(message.accountID), "precondition")
        model.gestures.listFrame = CGRect(x: 0, y: 100, width: 440, height: 400)
        model.gestures.rowFrames = [message.id: CGRect(x: 6, y: 200, width: 428, height: 60)]
        let point = CGPoint(x: 200, y: 230)
        _ = model.handleScroll(ScrollSample(stage: .began), at: point)
        for _ in 0..<12 { _ = model.handleScroll(ScrollSample(stage: .moved, dx: -12), at: point) }
        XCTAssertEqual(model.gestures.swipeAction, .archive)
        _ = model.handleScroll(ScrollSample(stage: .ended), at: point)
        XCTAssertEqual(model.gestures.swipeOffset, 0, "the row goes back at once, it does not fly out first")
        XCTAssertNotNil(model.actionError)
        await eventually(model.gestures.swipeRowID == nil)
        XCTAssertNil(model.undo.removal)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
    }

    func testSwipingARowRightMarksItRead() async {
        let model = AppModel(sample: .list)
        let message = model.listed.first { !$0.isRead }!
        model.gestures.listFrame = CGRect(x: 0, y: 100, width: 440, height: 400)
        model.gestures.rowFrames = [message.id: CGRect(x: 6, y: 200, width: 428, height: 60)]
        let point = CGPoint(x: 200, y: 230)
        _ = model.handleScroll(ScrollSample(stage: .began), at: point)
        for _ in 0..<10 { _ = model.handleScroll(ScrollSample(stage: .moved, dx: 12), at: point) }
        _ = model.handleScroll(ScrollSample(stage: .ended), at: point)
        XCTAssertTrue(model.current(message).isRead)
        XCTAssertTrue(model.listed.contains { $0.id == message.id })
    }

    func testARowUnderTheHeaderCannotBeSwiped() {
        let model = AppModel(sample: .list)
        let message = model.listed[2]
        model.gestures.listFrame = CGRect(x: 0, y: 100, width: 440, height: 400)
        // Scrolled up out of sight, under the header.
        model.gestures.rowFrames = [message.id: CGRect(x: 6, y: 40, width: 428, height: 60)]
        let point = CGPoint(x: 200, y: 70)
        _ = model.handleScroll(ScrollSample(stage: .began), at: point)
        for _ in 0..<12 {
            XCTAssertFalse(model.handleScroll(ScrollSample(stage: .moved, dx: -12), at: point))
        }
        XCTAssertNil(model.gestures.swipeRowID)
    }

    func testPullingTheListDownRefreshes() async {
        let model = AppModel(sample: .list)
        _ = model.handleScroll(ScrollSample(stage: .began), at: nil)
        for _ in 0..<20 { _ = model.handleScroll(ScrollSample(stage: .moved, dy: 10), at: nil) }
        XCTAssertTrue(model.gestures.pullArmed)
        XCTAssertGreaterThan(model.gestures.pullOffset, PullMath.threshold)
        _ = model.handleScroll(ScrollSample(stage: .ended), at: nil)
        XCTAssertEqual(model.gestures.pullCount, 1)
        XCTAssertTrue(model.gestures.isPullRefreshing)
        await eventually(!model.gestures.isPullRefreshing)
        XCTAssertEqual(model.gestures.pullOffset, 0)
    }

    func testSwipingRightInAMessageGoesBackToTheList() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.open(message)
        _ = model.handleScroll(ScrollSample(stage: .began), at: nil)
        for _ in 0..<10 { _ = model.handleScroll(ScrollSample(stage: .moved, dx: 15), at: nil) }
        XCTAssertEqual(model.gestures.backOffset, 150)
        XCTAssertTrue(model.gestures.isMovingBack, "the list shows under the message while it moves")
        _ = model.handleScroll(ScrollSample(stage: .ended), at: nil)
        await eventually(model.opened == nil)
        XCTAssertEqual(model.gestures.backOffset, 0)
        await eventually(!model.gestures.isMovingBack)
        XCTAssertFalse(model.gestures.isMovingBack)
    }

    /// A swipe let go too early: the message springs back, and the list under it stays visible
    /// until it is back in place; then the list is hidden again and the message stays open.
    func testASwipeLetGoTooEarlySpringsBack() async {
        let model = AppModel(sample: .list)
        let message = ada(model)
        model.open(message)
        XCTAssertFalse(model.gestures.isMovingBack)
        _ = model.handleScroll(ScrollSample(stage: .began), at: nil)
        for _ in 0..<4 { _ = model.handleScroll(ScrollSample(stage: .moved, dx: 15), at: nil) }
        XCTAssertTrue(model.gestures.isMovingBack)
        _ = model.handleScroll(ScrollSample(stage: .ended), at: nil)
        XCTAssertEqual(model.gestures.backOffset, 0)
        await eventually(!model.gestures.isMovingBack)
        XCTAssertFalse(model.gestures.isMovingBack)
        XCTAssertEqual(model.opened?.id, message.id)
    }

    func testPinchingResizesPlainText() {
        let model = AppModel(sample: .list)
        XCTAssertFalse(model.handleMagnify(0.2), "nothing to resize in the list")
        model.open(ada(model))
        model.gestures.pinchScalesText = true
        XCTAssertTrue(model.handleMagnify(0.2))
        XCTAssertEqual(model.prefs.textScale, 1.2, accuracy: 0.001)
        for _ in 0..<20 { _ = model.handleMagnify(0.5) }
        XCTAssertEqual(model.prefs.textScale, Preferences.textScaleRange.upperBound)
        for _ in 0..<40 { _ = model.handleMagnify(-0.5) }
        XCTAssertEqual(model.prefs.textScale, Preferences.textScaleRange.lowerBound)
        model.gestures.pinchScalesText = false
        XCTAssertFalse(model.handleMagnify(0.2), "a formatted message zooms by itself")
    }
}
