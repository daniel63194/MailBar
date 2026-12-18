import XCTest
@testable import MailBar

final class TextToolsTests: XCTestCase {
    /// "a Ada" is wrong Italian: in front of a word that begins with an a, the preposition is
    /// "ad". The translation can't know which name will stand there.
    func testItalianWritesAdInFrontOfAnA() {
        func said(_ format: String, _ args: CVarArg...) -> String {
            String(format: Italian.fitted(format, args), locale: Locale(identifier: "it_IT"), arguments: args)
        }
        XCTAssertEqual(said("Invio a %@ tra %d secondi…", "Ada Lovelace", 9), "Invio ad Ada Lovelace tra 9 secondi…")
        XCTAssertEqual(said("Invio a %@ tra %d secondi…", "Bruno Rossi", 9), "Invio a Bruno Rossi tra 9 secondi…")
        XCTAssertEqual(said("La tua risposta a %@ non è stata inviata.", "àlvaro"), "La tua risposta ad àlvaro non è stata inviata.")
        XCTAssertEqual(said("La tua risposta a %@ non è stata inviata.", "“Anna”"), "La tua risposta ad “Anna” non è stata inviata.")
        XCTAssertEqual(said("Risposta inoltrata a %@", "andrea@example.com"), "Risposta inoltrata ad andrea@example.com")
        XCTAssertEqual(said("Fino a %@", "agosto"), "Fino ad agosto")
        XCTAssertEqual(said("Fino a %@", "domani"), "Fino a domani")
        XCTAssertEqual(said("Casa %@", "Anna"), "Casa Anna", "only the word a is the preposition")
        XCTAssertEqual(said("100%% a %@", "Anna"), "100% ad Anna")
        XCTAssertEqual(said("%2$@ scrive a %1$@", "Anna", "Bruno"), "Bruno scrive ad Anna")
        XCTAssertEqual(said("%d a %@", 3, "Anna"), "3 ad Anna", "a number before counts as an argument")
        XCTAssertEqual(said("Invia a %d persone", 8), "Invia a 8 persone")
        XCTAssertEqual(said("a %@", "Anna"), "ad Anna")
        XCTAssertEqual(said("a %@", ""), "a ")
        XCTAssertEqual(Italian.fitted("trailing a %", ["Anna"]), "trailing a %", "a sign cut off is left as it is")
        XCTAssertEqual(Italian.fitted("a %ld@", [3]), "a %ld@")
    }

    func testErrorsLoseTheNamesTheyQuote() {
        XCTAssertEqual(
            ErrorText.withoutNames("Mail got an error: Can't get mailbox \"Receipts\" of account \"jane@example.com\". (-1728)"),
            "Mail got an error: Can't get mailbox \"…\" of account \"…\". (-1728)")
        XCTAssertEqual(ErrorText.withoutNames("Impossibile ottenere «Ricevute» di “Lavoro”."), "Impossibile ottenere \"…\" di \"…\".")
        XCTAssertEqual(ErrorText.withoutNames("No account for jane.doe@example.com (9002)"), "No account for … (9002)")
        XCTAssertEqual(ErrorText.withoutNames("Mail took too long to answer."), "Mail took too long to answer.")
    }

    func testPreviewIsOneCleanParagraph() {
        XCTAssertEqual(PreviewText.clean("Hello,\n\n  world\t!\r\n"), "Hello, world !")
        XCTAssertEqual(PreviewText.clean("See https://example.com/x?y=1 now"), "See now")
        XCTAssertEqual(PreviewText.clean("Title\n==========\nText"), "Title Text")
        XCTAssertEqual(PreviewText.clean("\u{200C}\u{FEFF} \u{200B}Sale\u{00AD} today\u{FFFC}"), "Sale today")
        XCTAssertEqual(PreviewText.clean(""), "")
        XCTAssertEqual(PreviewText.clean(String(repeating: "a", count: 1000), limit: 50).count, 50)
    }

    func testSplitsOffTheQuotedMessage() {
        let english = "Thanks!\n\nOn Mon, Dec 7, 2026 at 10:12 AM Jane Doe <jane@example.com> wrote:\n> Hi\n> there"
        XCTAssertEqual(BodyFormatter.splitQuoted(english).main, "Thanks!")
        XCTAssertEqual(BodyFormatter.splitQuoted(english).quoted?.hasPrefix("On Mon"), true)

        let italian = "Va bene.\n\nIl giorno 7 dic 2026, alle ore 10:12, Mario Rossi <mario@example.com> ha scritto:\n> Ciao"
        XCTAssertEqual(BodyFormatter.splitQuoted(italian).main, "Va bene.")

        let wrapped = "Sure.\n\nOn Mon, Dec 7, 2026 at 10:12 AM Jane Doe\n<jane@example.com> wrote:\n\n> Hi"
        XCTAssertEqual(BodyFormatter.splitQuoted(wrapped).main, "Sure.")

        let outlook = "Ok\n\nFrom: Jane Doe\nSent: Monday, December 7, 2026\nTo: Me\nSubject: Hi\n\nEarlier text"
        XCTAssertEqual(BodyFormatter.splitQuoted(outlook).main, "Ok")

        let marker = "See below.\n\n-----Original Message-----\nFrom: someone"
        XCTAssertEqual(BodyFormatter.splitQuoted(marker).main, "See below.")

        let trailing = "Reply text\n\n> quoted 1\n> quoted 2\n"
        XCTAssertEqual(BodyFormatter.splitQuoted(trailing).main, "Reply text")
        XCTAssertEqual(BodyFormatter.splitQuoted(trailing).quoted, "> quoted 1\n> quoted 2")
    }

    func testLeavesOrdinaryMessagesWhole() {
        let plain = "Hello,\n\nFrom: here to there it is a long way.\nBye"
        XCTAssertEqual(BodyFormatter.splitQuoted(plain).main, plain)
        XCTAssertNil(BodyFormatter.splitQuoted(plain).quoted)

        // A message that is only a quote (a bare forward) is shown whole.
        let onlyQuote = "> a\n> b"
        XCTAssertEqual(BodyFormatter.splitQuoted(onlyQuote).main, onlyQuote)
        XCTAssertNil(BodyFormatter.splitQuoted(onlyQuote).quoted)

        // "> " in the middle of a message, with the sender's own words after it, stays.
        let inline = "You said:\n> this\nand I agree."
        XCTAssertNil(BodyFormatter.splitQuoted(inline).quoted)
    }

    /// The message view splits the quote off on the main thread, every time a message is
    /// opened: a body of nothing but ">" lines must not take it a second per open.
    func testAHostileQuoteIsSplitInOnePass() {
        let lines = String(repeating: ">\n", count: 19_999) + "x"
        let blanks = String(repeating: ">\n \n", count: 9_999) + "x"
        let quoteAtTheEnd = "Reply\n" + String(repeating: "> q\n\n", count: 9_999)
        let started = Date()
        XCTAssertNil(BodyFormatter.splitQuoted(lines).quoted, "the sender's own word comes after the \">\" lines")
        XCTAssertNil(BodyFormatter.splitQuoted(blanks).quoted)
        XCTAssertEqual(BodyFormatter.splitQuoted(quoteAtTheEnd).main, "Reply")
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)

        // The same answers as before for the ordinary cases around the edge.
        XCTAssertEqual(BodyFormatter.splitQuoted("Hi\n> a\n \n> b\n\n").quoted, "> a\n \n> b")
        XCTAssertNil(BodyFormatter.splitQuoted("Hi\n> a\n\nmy answer\n> b\nbye").quoted)
        XCTAssertEqual(BodyFormatter.splitQuoted("Hi\n> a\n\nmy answer\n> b").quoted, "> b")
        XCTAssertNil(BodyFormatter.splitQuoted("Hi\n\n\n").quoted, "blank lines alone are no quote")
    }

    func testMakesAddressesClickable() {
        let text = BodyFormatter.linkified("See https://example.com/a or write to bob@example.com. Not javascript:alert(1).")
        let links = text.runs.compactMap(\.link)
        XCTAssertEqual(links.map(\.absoluteString), ["https://example.com/a", "mailto:bob@example.com"])
        XCTAssertEqual(String(text.characters), "See https://example.com/a or write to bob@example.com. Not javascript:alert(1).")
    }

    func testUnsubscribeHeader() {
        XCTAssertEqual(
            Unsubscribe.target(inHeaders: "Subject: x\nList-Unsubscribe: <mailto:u@example.com>, <https://example.com/u?id=1>\nFrom: y"),
            URL(string: "https://example.com/u?id=1"))
        XCTAssertEqual(
            Unsubscribe.target(inHeaders: "list-unsubscribe: <mailto:u@example.com?subject=unsubscribe>"),
            URL(string: "mailto:u@example.com?subject=unsubscribe"))
        XCTAssertEqual(
            Unsubscribe.target(inHeaders: "List-Unsubscribe: <mailto:u@example.com>,\r\n <https://example.com/u>\r\nX-Other: 1"),
            URL(string: "https://example.com/u"))
        // Plain http and other schemes are not offered.
        XCTAssertNil(Unsubscribe.target(inHeaders: "List-Unsubscribe: <http://example.com/u>, <javascript:alert(1)>"))
        XCTAssertNil(Unsubscribe.target(inHeaders: "Subject: no list here"))
    }

    func testVersionComparison() {
        XCTAssertTrue(Version.isNewer("1.10", than: "1.9"))
        XCTAssertTrue(Version.isNewer("1.0.1", than: "1.0"))
        XCTAssertTrue(Version.isNewer("2.0-beta", than: "1.9.9"))
        XCTAssertFalse(Version.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(Version.isNewer("1.1.0", than: "1.1.0"))
        XCTAssertFalse(Version.isNewer("1.0", than: "1.1"))
        XCTAssertFalse(Version.isNewer("", than: "1.0"))
    }

    func testUpdateFeed() {
        func feed(_ json: String) -> UpdateInfo? { Updater.newer(in: Data(json.utf8), than: "1.1.0") }
        XCTAssertEqual(feed(#"{"version": "1.2", "url": "https://example.com/MailBar-1.2.dmg", "notes": "Fixes"}"#)?.version, "1.2")
        XCTAssertNil(feed(#"{"version": "1.1.0", "url": "https://example.com/MailBar.dmg"}"#))
        XCTAssertNil(feed(#"{"version": "9.0", "url": "http://example.com/MailBar.dmg"}"#), "downloads must be https")
        XCTAssertNil(feed("<html>not json</html>"))
    }
}
