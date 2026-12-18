import XCTest
@testable import MailBar

/// What Mail's scripts print, and how the app reads it.
final class ParsingTests: XCTestCase {
    private let rs = "\u{1E}"
    private let fs = "\u{1F}"

    private func record(_ fields: String...) -> String { fields.joined(separator: fs) }

    func testFetchOutput() {
        let output = [
            record("U", "31290"),
            record("A", "acc1", "iCloud", "120"),
            record("N", "acc1", "501", "2026-12-9-36581", "0", "1", "abc@example.com", "Jane Doe <jane@example.com>", "Hello there"),
            record("S", "acc1", "400", "1", "0"),
            record("D", "acc1", "399"),
            record("T", "acc1", "42600"),
            record("E", "acc2", "-1712", "Mail got an error: AppleEvent timed out."),
        ].joined(separator: rs)

        let result = MailBridge.parse(output)
        XCTAssertEqual(result.unreadTotal, 31290)
        XCTAssertEqual(result.accounts, [MailAccount(id: "acc1", name: "iCloud", unread: 120)])

        XCTAssertEqual(result.newMessages.count, 1)
        let message = result.newMessages[0]
        XCTAssertEqual(message.id, "acc1#501")
        XCTAssertFalse(message.isRead)
        XCTAssertTrue(message.isFlagged)
        XCTAssertEqual(message.messageID, "abc@example.com")
        XCTAssertEqual(message.senderName, "Jane Doe")
        XCTAssertEqual(message.subject, "Hello there")
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: message.date)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second], [2026, 12, 9, 10, 9, 41])

        XCTAssertEqual(result.statuses, [MessageStatus(accountID: "acc1", mailID: 400, isRead: true, isFlagged: false)])
        XCTAssertEqual(result.deleted.map(\.accountID), ["acc1"])
        XCTAssertEqual(result.deleted.map(\.mailID), [399])
        XCTAssertEqual(result.inboxSizes, ["acc1": 42600])
        XCTAssertEqual(result.accountErrors, ["acc2": .timedOut])
    }

    func testFetchOutputSurvivesOddRows() {
        // An unknown row type, a row cut short, an id that isn't a number: skipped, not fatal.
        let output = [
            record("Z", "whatever"),
            record("N", "acc1", "12"),
            record("S", "acc1", "x", "1", "0"),
            record("A", "acc1", "Work"),
            "",
        ].joined(separator: rs)
        let result = MailBridge.parse(output)
        XCTAssertTrue(result.newMessages.isEmpty)
        XCTAssertTrue(result.statuses.isEmpty)
        XCTAssertEqual(result.accounts, [MailAccount(id: "acc1", name: "Work", unread: 0)])
        XCTAssertNil(result.unreadTotal)
    }

    func testSubjectKeepsAStrayFieldSeparator() {
        let output = record("N", "a", "1", "2026-1-2-0", "1", "0", "", "x@example.com", "Part one", "part two")
        XCTAssertEqual(MailBridge.parse(output).newMessages.first?.subject, "Part one part two")
    }

    func testUnreadableDateBecomesDistantPast() {
        XCTAssertEqual(MailBridge.parseDate("not a date", calendar: .current), .distantPast)
    }

    func testDetailOutput() {
        let output = ["to@example.com", "cc@example.com", "a.pdf\nb.png\n",
                      "List-Unsubscribe: <https://example.com/u>\n", "Hello\r\nWorld\u{FFFC}\n"].joined(separator: fs)
        let detail = MailBridge.parseDetail(output)
        XCTAssertEqual(detail?.to, "to@example.com")
        XCTAssertEqual(detail?.cc, "cc@example.com")
        XCTAssertEqual(detail?.attachments, ["a.pdf", "b.png"])
        XCTAssertEqual(detail?.unsubscribe, URL(string: "https://example.com/u"))
        XCTAssertEqual(detail?.body, "Hello\nWorld")
        XCTAssertEqual(detail?.isTruncated, false)
    }

    func testDetailBodyMayContainTheSeparatorAndIsCapped() {
        let long = String(repeating: "a", count: 50_000)
        let detail = MailBridge.parseDetail(["", "", "", "", "one\(fs)two " + long].joined(separator: fs))
        XCTAssertEqual(detail?.body.hasPrefix("one\(fs)two "), true)
        XCTAssertEqual(detail?.body.count, 40_000)
        XCTAssertEqual(detail?.isTruncated, true)
        XCTAssertNil(MailBridge.parseDetail("too" + fs + "few"))
    }

    func testPreviewOutput() {
        let rows = MailBridge.parsePreviews([record("P", "a", "12", "Some text"), record("X", "a", "13"), record("P", "a", "nope", "x")].joined(separator: rs))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].mailID, 12)
        XCTAssertEqual(rows[0].text, "Some text")
        XCTAssertEqual(rows[1].mailID, 13)
        XCTAssertNil(rows[1].text)
    }

    func testScriptErrorsAreRecognised() {
        XCTAssertEqual(MailError(scriptOutput: "fetch.applescript:1:2: execution error: Not authorized to send Apple events to Mail. (-1743)\n"), .notAuthorized)
        XCTAssertEqual(MailError(scriptOutput: "execution error: Mail got an error: AppleEvent timed out. (-1712)"), .timedOut)
        XCTAssertEqual(MailError(scriptOutput: "execution error: Mail got an error: Application isn't running. (-600)"), .mailNotRunning)
        XCTAssertEqual(MailError(scriptOutput: "execution error: Mail got an error: Can't get message id 5 of mailbox. (-1728)"), .messageGone)
        XCTAssertEqual(MailError(scriptOutput: "execution error: no archive (9001)"), .noArchiveMailbox)
        XCTAssertEqual(MailError(scriptOutput: "execution error: no inbox (9002)"), .noInbox)
        XCTAssertEqual(MailError(scriptOutput: "x.applescript:5:9: execution error: Something else went wrong. (-2700)"), .script("Something else went wrong. (-2700)"))
        XCTAssertEqual(MailError(scriptOutput: "  "), .script("Mail did not answer."))
    }

    func testSenderParts() {
        func message(_ sender: String, messageID: String = "id@example.com") -> MailMessage {
            MailMessage(accountID: "a", mailID: 1, date: Date(), isRead: true, messageID: messageID, sender: sender, subject: "")
        }
        XCTAssertEqual(message("Jane Doe <Jane@Example.com>").senderName, "Jane Doe")
        XCTAssertEqual(message("Jane Doe <Jane@Example.com>").senderAddress, "jane@example.com")
        XCTAssertEqual(message("Jane Doe <Jane@Example.com>").senderInitials, "JD")
        XCTAssertEqual(message("\"Hopper, Grace\" <grace@example.com>").senderName, "Hopper, Grace")
        XCTAssertEqual(message("\"Hopper, Grace\" <grace@example.com>").senderInitials, "HG")
        XCTAssertEqual(message("<bot@example.com>").senderName, "bot@example.com")
        XCTAssertEqual(message("bot@example.com").senderAddress, "bot@example.com")
        XCTAssertEqual(message("Mailer Daemon").senderAddress, "")
        XCTAssertEqual(message("").senderName, "Unknown sender")
        XCTAssertEqual(message("").senderInitials, "?")
        XCTAssertEqual(message("x").displaySubject, "(No subject)")
        XCTAssertEqual(message("x", messageID: "abc+1@example.com").mailURL?.absoluteString, "message://%3Cabc%2B1@example.com%3E")
        XCTAssertNil(message("x", messageID: "").mailURL)
        XCTAssertEqual(message("x", messageID: "").stableKey, "a#1")
    }

    func testCompactCount() {
        XCTAssertEqual([7, 999, 1000, 1250, 9999, 31290, 2_500_000].map(compactCount), ["7", "999", "1K", "1.2K", "9.9K", "31K", "2M"])
    }
}
