import XCTest
@testable import MailBar

/// The list the popover shows, checked against the built-in sample mail (no Mail involved).
@MainActor
final class AppModelTests: XCTestCase {
    func testDueRemindersArePinnedOnTop() {
        let model = AppModel(sample: .list)
        XCTAssertEqual(model.listed.count, 8)
        XCTAssertEqual(model.listed.first?.senderName, "Katherine Johnson")
        XCTAssertEqual(model.listed.dropFirst().first?.senderName, "Example Bank", "then newest first")
    }

    func testFilters() {
        let model = AppModel(sample: .list)
        model.prefs.filter = .unread
        XCTAssertEqual(model.listed.map(\.senderName), ["Example Bank", "Ada Lovelace", "build-bot@example.com", "Alan Turing"])
        model.prefs.filter = .vip
        XCTAssertEqual(model.listed.map(\.senderName), ["Ada Lovelace"])
        model.prefs.filter = .flagged
        XCTAssertEqual(Set(model.listed.map(\.senderName)), ["Ada Lovelace", "Katherine Johnson"])
        model.prefs.filter = .snoozed
        XCTAssertTrue(model.listed.isEmpty)
    }

    func testAccountSelection() {
        let model = AppModel(sample: .list)
        model.prefs.selectedAccountID = "b"
        XCTAssertEqual(model.listed.map(\.senderName), ["build-bot@example.com", "Hopper, Grace", "Billing"])
        XCTAssertEqual(model.store.displayedUnread, 4)
        model.prefs.selectedAccountID = ""
        XCTAssertEqual(model.store.displayedUnread, 1284)
    }

    func testSearchLooksAtSenderSubjectAndPreview() {
        let model = AppModel(sample: .search)
        XCTAssertEqual(model.listed.map(\.senderName), ["Ada Lovelace"])
        model.searchText = "TUESDAY"  // only in a preview
        XCTAssertEqual(model.listed.map(\.senderName), ["Alan Turing"])
        model.searchText = "grace thursday"  // every word must match
        XCTAssertEqual(model.listed.map(\.senderName), ["Hopper, Grace"])
        model.searchText = "grace lunch"
        XCTAssertTrue(model.listed.isEmpty)
        model.searchText = "   "
        XCTAssertEqual(model.listed.count, 8)
    }

    func testSnoozedMessagesLeaveTheInboxUntilTheyAreDue() {
        let model = AppModel(sample: .snoozed)
        XCTAssertEqual(model.listed.map(\.senderName), ["Hopper, Grace", "Alan Turing"], "soonest first")
        model.prefs.filter = .all
        XCTAssertEqual(model.listed.count, 6)
        XCTAssertFalse(model.listed.contains { $0.senderName == "Alan Turing" })

        let alan = model.store.messages.first { $0.senderName == "Alan Turing" }!
        model.unsnooze(alan)
        XCTAssertEqual(model.listed.count, 7)
    }

    func testMutedSendersAreHidden() {
        let model = AppModel(sample: .list)
        let ada = model.store.messages.first { $0.senderName == "Ada Lovelace" }!
        model.mute(ada)
        XCTAssertFalse(model.listed.contains { $0.senderName == "Ada Lovelace" })
        XCTAssertFalse(model.people.isVIP("ada@example.com"), "muting a VIP removes the star")
    }

    func testVerificationCodeIsOffered() {
        let model = AppModel(sample: .list)
        let bank = model.store.messages.first { $0.senderName == "Example Bank" }!
        XCTAssertEqual(model.code(for: bank), "482913")
        XCTAssertEqual(model.recentCode(for: bank), "482913")
        let ada = model.store.messages.first { $0.senderName == "Ada Lovelace" }!
        XCTAssertNil(model.code(for: ada))
    }

    func testNeighboursFollowTheVisibleList() {
        let model = AppModel(sample: .list)
        let rows = model.listed
        XCTAssertNil(model.neighbour(of: rows[0], offset: -1))
        XCTAssertEqual(model.neighbour(of: rows[0], offset: 1)?.id, rows[1].id)
        XCTAssertNil(model.neighbour(of: rows[rows.count - 1], offset: 1))
    }

    func testTheBadgeCountsNewMail() {
        let model = AppModel(sample: .list)
        XCTAssertFalse(model.badgeText.isEmpty)
        XCTAssertTrue(model.needsAttention)
    }
}
