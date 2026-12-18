import XCTest
@testable import MailBar

@MainActor
final class StoresTests: XCTestCase {
    /// In memory: a suite of the real settings would leave a file in the Preferences folder
    /// of whoever runs the tests, one for every test.
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = MemoryDefaults()
    }

    private func message(_ id: Int, sender: String = "Jane <jane@example.com>") -> MailMessage {
        MailMessage(accountID: "a", mailID: id, date: Date(timeIntervalSince1970: 1_800_000_000), isRead: false,
                    messageID: "m\(id)@example.com", sender: sender, subject: "Subject \(id)")
    }

    // MARK: People

    func testSenderEntries() {
        XCTAssertEqual(PeopleStore.normalize("  Jane@Example.com "), "jane@example.com")
        XCTAssertEqual(PeopleStore.normalize("@Example.com"), "@example.com")
        for bad in ["jane", "jane@localhost", "a b@example.com", "jane@.com", "jane@example.", "a@b@example.com", ""] {
            XCTAssertNil(PeopleStore.normalize(bad), bad)
        }
        XCTAssertTrue(PeopleStore.contains(["@example.com"], "Bob@Example.com"))
        XCTAssertFalse(PeopleStore.contains(["@example.com"], "bob@notexample.com"))
        XCTAssertFalse(PeopleStore.contains(["@example.com"], "bob@mail.example.com"))
        XCTAssertFalse(PeopleStore.contains(["@example.com"], ""))
        XCTAssertTrue(PeopleStore.contains(["bob@example.com"], "bob@example.com"))
    }

    func testVIPAndMutedExcludeEachOtherAndPersist() {
        let people = PeopleStore(defaults: defaults)
        XCTAssertTrue(people.setVIP("Ada@Example.com", true))
        XCTAssertTrue(people.isVIP("ada@example.com"))
        XCTAssertTrue(people.setMuted("ada@example.com", true))
        XCTAssertFalse(people.isVIP("ada@example.com"))
        XCTAssertTrue(people.isMuted("ada@example.com"))
        XCTAssertFalse(people.setVIP("not an address", true))
        XCTAssertTrue(people.setVIP("@work.example.com", true))

        let reloaded = PeopleStore(defaults: defaults)
        XCTAssertEqual(reloaded.muted, ["ada@example.com"])
        XCTAssertEqual(reloaded.vips, ["@work.example.com"])
        XCTAssertTrue(reloaded.isVIP("boss@work.example.com"))
    }

    // MARK: Reminders

    func testSnoozeLifecycle() {
        let snoozes = SnoozeStore(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        snoozes.snooze(message(1), until: now.addingTimeInterval(7200))
        snoozes.snooze(message(2), until: now.addingTimeInterval(3600))
        XCTAssertEqual(snoozes.pending.map(\.message.mailID), [2, 1], "soonest first")
        XCTAssertTrue(snoozes.isPending("m1@example.com"))

        XCTAssertTrue(snoozes.fireDue(now: now).isEmpty)
        XCTAssertEqual(snoozes.fireDue(now: now.addingTimeInterval(3600)).map(\.message.mailID), [2])
        XCTAssertTrue(snoozes.fireDue(now: now.addingTimeInterval(3601)).isEmpty, "a reminder fires once")
        XCTAssertTrue(snoozes.isReminder("m2@example.com"))
        XCTAssertFalse(snoozes.isPending("m2@example.com"))

        // Snoozing again replaces the old entry.
        snoozes.snooze(message(2), until: now.addingTimeInterval(9000))
        XCTAssertEqual(snoozes.items.count, 2)
        XCTAssertTrue(snoozes.isPending("m2@example.com"))

        let reloaded = SnoozeStore(defaults: defaults)
        XCTAssertEqual(reloaded.items, snoozes.items)
        reloaded.remove("m1@example.com")
        XCTAssertNil(reloaded.item(for: "m1@example.com"))
        XCTAssertEqual(SnoozeStore(defaults: defaults).items.count, 1)
    }
}

/// Drafts of replies: kept on disk, private, and never lost.
@MainActor
final class DraftStoreTests: XCTestCase {
    private func temporaryFile() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MailBarTests-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("drafts.json")
    }

    private func draft(_ key: String, _ text: String, updated: Date = Date()) -> ReplyDraft {
        ReplyDraft(messageKey: key, text: text, replyAll: false, includeOriginal: true, updated: updated)
    }

    func testDraftsSurviveARestartInAFileOnlyTheUserCanRead() throws {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        store.save(draft("a@example.com", "Dear Ada,\nmore soon."))
        var second = draft("b@example.com", "Unsure")
        second.replyAll = true
        second.sendState = .unconfirmed
        store.save(second)
        XCTAssertEqual(store.keys, ["a@example.com", "b@example.com"])
        store.flush()

        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let reopened = DraftStore(fileURL: file)
        XCTAssertEqual(reopened.draft(for: "a@example.com")?.text, "Dear Ada,\nmore soon.")
        XCTAssertEqual(reopened.draft(for: "b@example.com")?.sendState, .unconfirmed)
        XCTAssertEqual(reopened.draft(for: "b@example.com")?.replyAll, true)
        XCTAssertEqual(reopened.count, 2)
    }

    /// The two notes the send path leans on are written through to the disk itself; the
    /// file is the same file either way, private and whole.
    func testAWriteThatHasToSurviveAPowerCut() throws {
        let file = temporaryFile()
        let folder = file.deletingLastPathComponent()
        XCTAssertTrue(PrivateFile.write(Data("first".utf8), to: file, durable: true))
        XCTAssertEqual(try Data(contentsOf: file), Data("first".utf8))
        XCTAssertTrue(PrivateFile.write(Data(), to: file, durable: true), "nothing at all is written the same way")
        XCTAssertEqual(try Data(contentsOf: file).count, 0)
        let big = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0) })
        XCTAssertTrue(PrivateFile.write(big, to: file))
        XCTAssertEqual(try Data(contentsOf: file), big)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["drafts.json"], "nothing is left beside it")
        // Where it can't be written, it says so and leaves nothing behind.
        let nowhere = folder.appendingPathComponent("no such folder/drafts.json")
        XCTAssertFalse(PrivateFile.write(Data("x".utf8), to: nowhere, durable: true))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["drafts.json"])

        let store = DraftStore(fileURL: file)
        store.save(draft("a", "kept"))
        XCTAssertTrue(store.flush())
        XCTAssertTrue(store.flush(durable: true), "written again, this time through to the disk")
        XCTAssertTrue(store.flush(durable: true))
        XCTAssertEqual(DraftStore(fileURL: file).draft(for: "a")?.text, "kept")
    }

    /// Quitting is the last chance to write: a few tries, and an honest answer.
    func testQuittingTriesAgainBeforeItGivesUpOnTheDrafts() async {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        store.save(draft("a", "typed while the disk was full"))
        store.failsToWrite = true
        let lost = await store.flushPatiently(tries: 2, pause: 0.05)
        XCTAssertFalse(lost)
        XCTAssertTrue(store.saveFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        // The disk has room again between two tries.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            store.failsToWrite = false
        }
        let saved = await store.flushPatiently(tries: 4, pause: 0.05)
        XCTAssertTrue(saved)
        XCTAssertFalse(store.saveFailed)
        XCTAssertEqual(DraftStore(fileURL: file).draft(for: "a")?.text, "typed while the disk was full")
    }

    /// A quit that could not save the drafts, answered Don't Quit, with the popover already
    /// closed: the drafts are written by themselves once the disk has room again.
    func testAfterAQuitThatCouldNotSaveTheDraftsAreTriedAgain() async {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        store.retryDelay = 0.1
        store.save(draft("a", "typed while the disk was full"))
        store.failsToWrite = true
        let saved = await store.flushPatiently(tries: 2, pause: 0.02)
        XCTAssertFalse(saved)
        store.failsToWrite = false                  // the user frees some space and walks away
        for _ in 0..<40 where store.saveFailed { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(store.saveFailed, "the write was tried again")
        XCTAssertEqual(DraftStore(fileURL: file).draft(for: "a")?.text, "typed while the disk was full")
    }

    func testABlankDraftIsNoDraft() {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        store.save(draft("a", "   \n"))
        XCTAssertFalse(store.has("a"))
        store.save(draft("a", "text"))
        XCTAssertTrue(store.has("a"))
        store.save(draft("a", ""))
        XCTAssertFalse(store.has("a"), "deleting all the text deletes the draft")
        store.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "no drafts, no file")
    }

    func testRemovingADraft() {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        store.save(draft("a", "one"))
        store.save(draft("b", "two"))
        store.flush()
        store.remove("a")
        store.remove("never there")
        store.flush()
        let reopened = DraftStore(fileURL: file)
        XCTAssertEqual(reopened.keys, ["b"])
    }

    func testOldDraftsAreDroppedAndADamagedFileIsNotFatal() throws {
        let file = temporaryFile()
        let old = Date().addingTimeInterval(-DraftStore.keepFor - 60)
        let data = try JSONEncoder().encode([draft("old", "forgotten", updated: old), draft("new", "fresh")])
        try data.write(to: file)
        XCTAssertEqual(DraftStore(fileURL: file).keys, ["new"])

        try Data("not json".utf8).write(to: file)
        let store = DraftStore(fileURL: file)
        XCTAssertEqual(store.count, 0)
        // Somebody's unsent words may be in a file that can't be read: it is kept, not written over.
        let copy = try XCTUnwrap(store.damagedCopy)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "not json")
        XCTAssertTrue(copy.lastPathComponent.hasPrefix("drafts-unreadable-"))
        let attributes = try FileManager.default.attributesOfItem(atPath: copy.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        store.save(draft("a", "still works"))
        store.flush()
        let reopened = DraftStore(fileURL: file)
        XCTAssertEqual(reopened.keys, ["a"])
        XCTAssertNil(reopened.damagedCopy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
    }

    func testAReplyThatWasWaitingWhenMailBarWasClosedSaysSo() throws {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        // What is on disk from the moment Send is pressed until the reply is handed to Mail.
        var waiting = draft("a@example.com", "On its way")
        waiting.isWaiting = true
        store.save(waiting)
        XCTAssertTrue(store.problemKeys.isEmpty, "while it waits it is no problem")
        // One that was sent off once before, without an answer, and was being sent again.
        var again = draft("b@example.com", "Second try")
        again.sendState = .unconfirmed
        again.isWaiting = true
        store.save(again)
        store.flush()

        // A crash, a power cut, a forced quit: nothing was handed to Mail.
        let afterwards = DraftStore(fileURL: file)
        let first = try XCTUnwrap(afterwards.draft(for: "a@example.com"))
        XCTAssertEqual(first.text, "On its way")
        XCTAssertEqual(first.sendState, .failed, "Send was pressed and nothing was sent: the draft says so")
        XCTAssertNotNil(first.failure)
        XCTAssertNil(first.isWaiting)
        XCTAssertEqual(afterwards.draft(for: "b@example.com")?.sendState, .unconfirmed, "what was unsure before stays unsure")
        XCTAssertEqual(afterwards.problemKeys, ["a@example.com", "b@example.com"])
        // It is written down again at once: read a third time, nothing is waiting any more.
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("isWaiting"))
    }

    func testOneEntryThatCannotBeReadCostsOnlyThatDraft() throws {
        let file = temporaryFile()
        let first = DraftStore(fileURL: file)
        first.save(draft("a@example.com", "Readable A"))
        first.save(draft("b@example.com", "Readable B"))
        first.save(draft("c@example.com", "Readable C"))
        first.flush()
        // One entry is damaged, another carries a state only a later version knows.
        var entries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        XCTAssertEqual(entries.count, 3)
        for index in entries.indices {
            switch entries[index]["messageKey"] as? String {
            case "a@example.com": entries[index]["text"] = 17
            case "b@example.com": entries[index]["sendState"] = "somethingNew"
            default: break
            }
        }
        try JSONSerialization.data(withJSONObject: entries).write(to: file)

        let second = DraftStore(fileURL: file)
        XCTAssertEqual(second.count, 2, "the drafts that can be read are still there")
        XCTAssertNil(second.draft(for: "a@example.com"))
        XCTAssertEqual(second.draft(for: "b@example.com")?.sendState, .unconfirmed, "a state from the future is read with care: it may have been sent")
        XCTAssertEqual(second.draft(for: "c@example.com")?.sendState, .writing)
        // The file as it was is kept, and the user can be told.
        let copy = try XCTUnwrap(second.damagedCopy)
        XCTAssertTrue(try String(contentsOf: copy, encoding: .utf8).contains("\"text\":17"))
        XCTAssertTrue(second.hasUnreadableCopies)
        XCTAssertEqual(second.newestUnreadableCopy, copy)
        let attributes = try FileManager.default.attributesOfItem(atPath: copy.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // The next start finds a file it can read, and no new copy is made.
        let third = DraftStore(fileURL: file)
        XCTAssertEqual(third.count, 2)
        XCTAssertNil(third.damagedCopy)
        XCTAssertTrue(third.hasUnreadableCopies, "the copy is still on disk")
    }

    func testDeletingEveryDraftRemovesTheCopiesThatCouldNotBeReadToo() throws {
        let file = temporaryFile()
        let folder = file.deletingLastPathComponent()
        try Data("[{\"messageKey\":\"a@example.com\",\"text\":\"Private words to Ada\"".utf8).write(to: file)
        // What a write that was cut short leaves behind.
        try Data("half".utf8).write(to: folder.appendingPathComponent(".drafts.json.4F2A"))
        try Data("keep".utf8).write(to: folder.appendingPathComponent("messages.json"))

        let store = DraftStore(fileURL: file)
        XCTAssertNotNil(store.damagedCopy)
        XCTAssertTrue(store.hasUnreadableCopies)
        XCTAssertEqual(store.count, 0)
        // "Delete Drafts" works with no draft in the list as well.
        store.removeAll()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["messages.json"])
        XCTAssertFalse(store.hasUnreadableCopies)
        XCTAssertNil(store.damagedCopy)

        store.save(draft("b@example.com", "Another"))
        store.flush()
        store.removeAll()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["messages.json"])
    }

    func testAReplyThatMayBeOutKeepsItsMarkWithNothingWrittenInIt() throws {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        var unsure = draft("a@example.com", "Did this go out?")
        unsure.sendState = .unconfirmed
        store.save(unsure)
        store.save(draft("b@example.com", "An ordinary one"))

        // The editor is emptied to write the reply anew.
        unsure.text = ""
        store.save(unsure)
        XCTAssertTrue(store.has("a@example.com"), "the mark does not go away with the text")
        XCTAssertEqual(store.problemKeys, ["a@example.com"])
        var ordinary = try XCTUnwrap(store.draft(for: "b@example.com"))
        ordinary.text = "  \n"
        store.save(ordinary)
        XCTAssertFalse(store.has("b@example.com"), "an ordinary draft with nothing in it is no draft")
        store.flush()

        let reopened = DraftStore(fileURL: file)
        XCTAssertEqual(reopened.draft(for: "a@example.com")?.sendState, .unconfirmed, "it is still marked after a restart")
        XCTAssertEqual(reopened.count, 1)
        reopened.remove("a@example.com")
        XCTAssertTrue(reopened.problemKeys.isEmpty, "throwing it away ends it")
    }

    func testADraftsFileThatCannotBeWrittenIsNoticedAndTriedAgain() throws {
        let file = temporaryFile()
        let folder = file.deletingLastPathComponent()
        let store = DraftStore(fileURL: file)
        store.save(draft("a@example.com", "First"))
        XCTAssertTrue(store.flush())
        XCTAssertFalse(store.saveFailed)
        XCTAssertTrue(store.flush(), "nothing new to write is no failure")

        // The folder can no longer be written to, as with a full disk.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        store.save(draft("b@example.com", "Second"))
        XCTAssertFalse(store.flush(), "whoever asked hears that nothing was written")
        XCTAssertTrue(store.saveFailed)
        XCTAssertEqual(store.draft(for: "b@example.com")?.text, "Second", "it is still in memory")
        XCTAssertEqual(DraftStore(fileURL: file).count, 1, "and the file is as it was")

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        XCTAssertTrue(store.flush(), "it is written as soon as that works again")
        XCTAssertFalse(store.saveFailed)
        XCTAssertEqual(DraftStore(fileURL: file).count, 2)
    }

    func testSettingsKeptInMemoryBehaveLikeTheRealOnes() {
        let memory = MemoryDefaults()
        memory.register(defaults: ["interval": 5, "sound": true])
        XCTAssertEqual(memory.integer(forKey: "interval"), 5)
        XCTAssertTrue(memory.bool(forKey: "sound"))
        memory.set(12, forKey: "interval")
        memory.set(false, forKey: "sound")
        memory.set(1.5, forKey: "zoom")
        memory.set("it", forKey: "language")
        memory.set(["a@example.com"], forKey: "list")
        memory.set(Data([1, 2]), forKey: "blob")
        memory.set(["A": ["x": 2]], forKey: "tally")
        XCTAssertEqual(memory.integer(forKey: "interval"), 12)
        XCTAssertFalse(memory.bool(forKey: "sound"))
        XCTAssertEqual(memory.double(forKey: "zoom"), 1.5)
        XCTAssertEqual(memory.string(forKey: "language"), "it")
        XCTAssertEqual(memory.stringArray(forKey: "list"), ["a@example.com"])
        XCTAssertEqual(memory.data(forKey: "blob"), Data([1, 2]))
        XCTAssertEqual(memory.dictionary(forKey: "tally") as? [String: [String: Int]], ["A": ["x": 2]])
        XCTAssertNil(memory.object(forKey: "missing"))
        XCTAssertEqual(memory.integer(forKey: "missing"), 0)
        XCTAssertFalse(memory.bool(forKey: "missing"))
        memory.removeObject(forKey: "interval")
        XCTAssertEqual(memory.integer(forKey: "interval"), 5, "back to what was registered")

        // Nothing of it reaches the real settings, and another one knows nothing about it.
        let key = "mailbar-test-" + UUID().uuidString
        memory.set("only here", forKey: key)
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
        XCTAssertNil(MemoryDefaults().string(forKey: key))
        XCTAssertNil(MemoryDefaults().string(forKey: "language"))

        // The stores work on it as on the real thing.
        let people = PeopleStore(defaults: memory)
        XCTAssertTrue(people.setTrusted("news@example.com", true))
        for id in 1...8 { people.noteAuthServer("mx.provider.example", account: "A", message: "m\(id)") }
        let again = PeopleStore(defaults: memory)
        XCTAssertTrue(again.isTrusted("news@example.com"))
        XCTAssertTrue(again.speaksForProvider("mx.provider.example", account: "A"))
        XCTAssertFalse(PeopleStore(defaults: MemoryDefaults()).isTrusted("news@example.com"))
    }

    func testDraftsThatDidNotGoOutAreKnownApart() {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        store.save(draft("a", "writing", updated: Date().addingTimeInterval(-30)))
        var failed = draft("b", "did not go", updated: Date().addingTimeInterval(-20))
        failed.sendState = .failed
        failed.failure = "Mail said no."
        store.save(failed)
        var unsure = draft("c", "maybe went", updated: Date().addingTimeInterval(-10))
        unsure.sendState = .unconfirmed
        store.save(unsure)
        XCTAssertEqual(store.problemKeys, ["b", "c"])
        XCTAssertEqual(store.all.map(\.messageKey), ["c", "b", "a"], "the one touched last first")
        store.flush()

        let reopened = DraftStore(fileURL: file)
        XCTAssertEqual(reopened.problemKeys, ["b", "c"], "a restart does not forget that a reply did not go out")
        XCTAssertEqual(reopened.draft(for: "b")?.failure, "Mail said no.")

        failed.sendState = .writing
        failed.failure = nil
        reopened.save(failed)
        XCTAssertEqual(reopened.problemKeys, ["c"])
        reopened.remove("c")
        XCTAssertTrue(reopened.problemKeys.isEmpty)

        reopened.removeAll()
        XCTAssertEqual(reopened.count, 0)
        XCTAssertTrue(reopened.keys.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "deleted on disk too")
    }

    func testADraftRemembersTheMessageItAnswers() throws {
        let file = temporaryFile()
        let store = DraftStore(fileURL: file)
        let message = try XCTUnwrap(AppModel(sample: .list).listed.first)
        var withMessage = draft(message.stableKey, "about this")
        withMessage.message = message
        withMessage.answeredBefore = false
        store.save(withMessage)
        store.flush()
        let reopened = DraftStore(fileURL: file).draft(for: message.stableKey)
        XCTAssertEqual(reopened?.message, message)
        XCTAssertEqual(reopened?.answeredBefore, false)
    }

    func testDraftsWrittenByAnEarlierVersionStillOpen() throws {
        let file = temporaryFile()
        let old = """
        [{"messageKey":"a","text":"from 1.1","replyAll":false,"includeOriginal":true,"updated":\(Date().timeIntervalSinceReferenceDate),"sendState":"writing"}]
        """
        try Data(old.utf8).write(to: file)
        let store = DraftStore(fileURL: file)
        XCTAssertEqual(store.draft(for: "a")?.text, "from 1.1")
        XCTAssertNil(store.damagedCopy)
    }

    func testWithoutAFileDraftsLiveInMemory() {
        let store = DraftStore(fileURL: nil)
        store.save(draft("a", "text"))
        store.flush()
        XCTAssertEqual(store.draft(for: "a")?.text, "text")
    }

    func testOnlyTheServerThatAlwaysSpeaksForAnAccountIsBelieved() throws {
        let defaults = MemoryDefaults()
        let people = PeopleStore(defaults: defaults)
        XCTAssertFalse(people.speaksForProvider("mx.provider.example", account: "A"), "nothing seen yet: nobody is believed")
        for id in 1...7 {
            people.noteAuthServer("mx.provider.example", account: "A", message: "m\(id)")
        }
        XCTAssertFalse(people.speaksForProvider("mx.provider.example", account: "A"), "seven messages are not enough to tell")
        people.noteAuthServer("mx.provider.example", account: "A", message: "m7")
        XCTAssertFalse(people.speaksForProvider("mx.provider.example", account: "A"), "the same message read twice counts once")
        people.noteAuthServer("mx.provider.example", account: "A", message: "m8")
        XCTAssertTrue(people.speaksForProvider("mx.provider.example", account: "A"))
        XCTAssertFalse(people.speaksForProvider("mx.mallory.example", account: "A"), "a server that only one message names")
        XCTAssertFalse(people.speaksForProvider(nil, account: "A"), "a message without a verdict")
        XCTAssertFalse(people.speaksForProvider("mx.provider.example", account: "B"), "what one account's provider does says nothing about another's")
        XCTAssertTrue(PeopleStore(defaults: defaults).speaksForProvider("mx.provider.example", account: "A"), "it is remembered")

        // A provider that writes no verdicts: whatever stands on top was written by the senders.
        for id in 1...8 {
            people.noteAuthServer(nil, account: "B", message: "b\(id)")
        }
        people.noteAuthServer("mx.mallory.example", account: "B", message: "b9")
        people.noteAuthServer("mx.mallory.example", account: "B", message: "b10")
        XCTAssertFalse(people.speaksForProvider("mx.mallory.example", account: "B"))
        // A sender cannot pass for "no header at all" by naming their server after it.
        for name in ["none", "-", ""] {
            XCTAssertFalse(people.speaksForProvider(name, account: "B"), name)
        }

        // A provider that gives no name (Microsoft) is still one and the same every time.
        for id in 1...8 {
            people.noteAuthServer("", account: "C", message: "c\(id)")
        }
        XCTAssertTrue(people.speaksForProvider("", account: "C"))

        // A stranger's messages among the provider's do not change who is believed.
        people.noteAuthServer("mx.mallory.example", account: "A", message: "m9")
        XCTAssertTrue(people.speaksForProvider("mx.provider.example", account: "A"))
        XCTAssertFalse(people.speaksForProvider("mx.mallory.example", account: "A"))

        // Another machine of the provider is the provider.
        XCTAssertTrue(people.speaksForProvider("mx7.eu-west.provider.example", account: "A"))
        XCTAssertFalse(people.speaksForProvider("provider.example.mallory.example", account: "A"))
        XCTAssertFalse(people.speaksForProvider("example", account: "A"))

        // A provider that writes a header for each check: the place of its verdict is the
        // whole way down from the top, and a verdict found anywhere else is not its own.
        let usual = "bimi.stack.example>arc.stack.example>dmarc.stack.example"
        for id in 1...9 {
            people.noteAuthServer(usual, account: "D", message: "d\(id)")
        }
        people.noteAuthServer("bimi.stack.example>dmarc.stack.example", account: "D", message: "d10")
        XCTAssertTrue(people.speaksForProvider(usual, account: "D"))
        XCTAssertFalse(people.speaksForProvider("bimi.stack.example>dmarc.stack.example", account: "D"), "one header higher than usual")
        XCTAssertFalse(people.speaksForProvider("dmarc.stack.example", account: "D"), "on top")
        XCTAssertFalse(people.speaksForProvider(usual + ">dkim.stack.example>spf.stack.example>dmarc.stack.example", account: "D"),
                       "below the provider's last header, where the sender's begin")
        XCTAssertEqual(PeopleStore.place(of: usual), "s:stack.example>stack.example>stack.example")
        XCTAssertEqual(PeopleStore.place(of: ">"), "s:>")
        XCTAssertEqual(PeopleStore.place(of: nil), "none")

        people.forgetAuthServers()
        XCTAssertFalse(PeopleStore(defaults: defaults).speaksForProvider("mx.provider.example", account: "A"))
    }

    /// Before 1.2 the count was of the topmost header's name alone. Those numbers would
    /// stand in the way of the new ones for months.
    func testWhatWasCountedTheOldWayIsNotCarriedOver() {
        let defaults = MemoryDefaults()
        defaults.set(["A": ["s:bimi.provider.example": 40]], forKey: "authServers")
        let people = PeopleStore(defaults: defaults)
        XCTAssertFalse(people.speaksForProvider("bimi.provider.example", account: "A"))
        XCTAssertNil(defaults.object(forKey: "authServers"))
        for id in 1...8 {
            people.noteAuthServer("bimi.provider.example>dmarc.provider.example", account: "A", message: "m\(id)")
        }
        XCTAssertTrue(PeopleStore(defaults: defaults).speaksForProvider("bimi.provider.example>dmarc.provider.example", account: "A"))
    }

    func testTrustedSendersAndNewSettingsPersist() {
        let defaults = MemoryDefaults()

        let people = PeopleStore(defaults: defaults)
        XCTAssertFalse(people.isTrusted("news@example.com"))
        XCTAssertTrue(people.setTrusted("News@Example.com", true))
        XCTAssertFalse(people.setTrusted("not an address", true))
        XCTAssertTrue(PeopleStore(defaults: defaults).isTrusted("news@example.com"))
        people.clearTrusted()
        XCTAssertFalse(PeopleStore(defaults: defaults).isTrusted("news@example.com"))

        let prefs = Preferences(defaults: defaults)
        XCTAssertEqual(prefs.swipeRightAction, .toggleRead)
        XCTAssertEqual(prefs.swipeLeftAction, .archive)
        XCTAssertTrue(prefs.showFormatted)
        XCTAssertFalse(prefs.loadRemoteContent, "pictures from the internet are off until the user says otherwise")
        XCTAssertEqual(prefs.sendDelay, 5)
        XCTAssertTrue(prefs.quoteOriginal)
        XCTAssertEqual(prefs.popoverSize, .compact)
        XCTAssertEqual(prefs.textScale, 1)

        prefs.swipeLeftAction = .trash
        prefs.swipeRightAction = .none
        prefs.sendDelay = 30
        prefs.popoverSize = .large
        prefs.textScale = 1.4
        prefs.loadRemoteContent = true
        let again = Preferences(defaults: defaults)
        XCTAssertEqual(again.swipeLeftAction, .trash)
        XCTAssertEqual(again.swipeRightAction, .none)
        XCTAssertEqual(again.sendDelay, 30)
        XCTAssertEqual(again.popoverSize, .large)
        XCTAssertEqual(again.textScale, 1.4, accuracy: 0.0001)
        XCTAssertTrue(again.loadRemoteContent)

        defaults.set("nonsense", forKey: Preferences.Key.swipeLeft)
        defaults.set(99.0, forKey: Preferences.Key.textScale)
        defaults.set(-4, forKey: Preferences.Key.sendDelay)
        let repaired = Preferences(defaults: defaults)
        XCTAssertEqual(repaired.swipeLeftAction, .archive)
        XCTAssertEqual(repaired.textScale, Preferences.textScaleRange.upperBound)
        XCTAssertEqual(repaired.sendDelay, 0)
    }
}
