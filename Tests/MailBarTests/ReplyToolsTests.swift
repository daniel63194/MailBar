import XCTest
@testable import MailBar

final class ReplyToolsTests: XCTestCase {
    /// A name beside an address is whatever the sender wrote. Where it could be read as an
    /// address, or as a second recipient, the address stands alone.
    func testANameCannotPassForAnotherRecipient() {
        func shown(_ name: String, _ address: String) -> String { MailAddress(name: name, address: address).shown }
        XCTAssertEqual(shown("Ada Lovelace", "ada@example.com"), "Ada Lovelace <ada@example.com>")
        XCTAssertEqual(shown("", "ada@example.com"), "ada@example.com")
        XCTAssertEqual(shown("ADA@example.com", "ada@example.com"), "ada@example.com")
        XCTAssertEqual(shown("Bank <service@bank.example>, Helper", "mallory@evil.example"), "mallory@evil.example")
        XCTAssertEqual(shown("service@bank.example", "mallory@evil.example"), "mallory@evil.example")
        XCTAssertEqual(shown("Ada; Bob", "mallory@evil.example"), "\"Ada; Bob\" <mallory@evil.example>")
        XCTAssertEqual(shown("To: Ada", "mallory@evil.example"), "\"To: Ada\" <mallory@evil.example>")
        XCTAssertEqual(shown("Hopper, Grace", "grace@example.com"), "\"Hopper, Grace\" <grace@example.com>", "a name written surname first is kept, as one name")
        XCTAssertEqual(shown("Dr. Ada O'Neil (Team)", "ada@example.com"), "Dr. Ada O'Neil (Team) <ada@example.com>")
        XCTAssertEqual(shown("Ada \"the Countess\"", "ada@example.com"), "ada@example.com", "a quotation mark could close the quotes")
        XCTAssertEqual(shown("Bank\u{FF1C}service\u{FF20}bank.example\u{FF1E}", "mallory@evil.example"), "mallory@evil.example", "look-alikes of < @ > count as those")
        XCTAssertEqual(shown("Αδα Λάβλεϊς", "ada@example.com"), "Αδα Λάβλεϊς <ada@example.com>")
        XCTAssertEqual(shown("Ada\n  Lovelace\t(she)", "ada@example.com"), "Ada Lovelace (she) <ada@example.com>")
        XCTAssertEqual(shown("\u{202E}adA", "ada@example.com"), "adA <ada@example.com>", "marks that turn the writing round are dropped")
        XCTAssertEqual(shown("\u{200B}", "ada@example.com"), "ada@example.com")
        XCTAssertEqual(shown(String(repeating: "A", count: 200), "ada@example.com"), String(repeating: "A", count: 59) + "… <ada@example.com>")
        // A domain in letters that look like others is shown the way it is looked up.
        XCTAssertEqual(shown("Ada", "ada@b\u{00FC}cher.example"), "Ada <ada@xn--bcher-kva.example>")
        XCTAssertEqual(shown("", "ada@p\u{0430}ypal.com"), "ada@xn--pypal-4ve.com")
        XCTAssertEqual(MailAddress(name: "", address: "ada\u{202E}@example.com").shownAddress, "ada@example.com")
        XCTAssertEqual(MailAddress(name: "", address: "not an address").shownAddress, "not an address")
    }

    private func parsed(_ list: String) -> [String] {
        AddressParser.parse(list).map { $0.name.isEmpty ? $0.address : "\($0.name) <\($0.address)>" }
    }

    private func box(_ name: String, _ address: String) -> MailAddress {
        MailAddress(name: name, address: address)
    }

    // MARK: AddressParser

    func testParsesAnOrdinaryList() {
        XCTAssertEqual(
            AddressParser.parse(#""Hopper, Grace" <grace@example.com>, alan@example.com, Ada Lovelace <ada@example.com>"#),
            [box("Hopper, Grace", "grace@example.com"), box("", "alan@example.com"), box("Ada Lovelace", "ada@example.com")])
        XCTAssertEqual(AddressParser.parse("ada@example.com"), [box("", "ada@example.com")])
        XCTAssertEqual(AddressParser.parse("<ada@example.com>"), [box("", "ada@example.com")])
        XCTAssertEqual(AddressParser.parse(""), [])
    }

    func testQuotedNames() {
        // A comma, an escaped quote and an escaped backslash inside the quotes.
        XCTAssertEqual(
            AddressParser.parse(#""Lovelace, Ada \"the Countess\"" <ada@example.com>, "Back\\slash" <b@example.com>"#),
            [box(#"Lovelace, Ada "the Countess""#, "ada@example.com"), box(#"Back\slash"#, "b@example.com")])
        // Angle brackets, semicolons and colons inside quotes are part of the name.
        XCTAssertEqual(
            AddressParser.parse(#""Re: Ada <the first>; really" <ada@example.com>"#),
            [box("Re: Ada <the first>; really", "ada@example.com")])
        // Quoted and unquoted words together.
        XCTAssertEqual(AddressParser.parse(#""Grace B." Hopper <grace@example.com>"#), [box("Grace B. Hopper", "grace@example.com")])
        // Outlook's single quotes.
        XCTAssertEqual(AddressParser.parse("'Alan Turing' <alan@example.com>"), [box("Alan Turing", "alan@example.com")])
        XCTAssertEqual(AddressParser.parse(#""'alan@example.com'" <alan@example.com>"#), [box("", "alan@example.com")])
    }

    func testANameWithAnAtSign() {
        XCTAssertEqual(
            AddressParser.parse(#""ada@home" <ada@example.com>, "grace@work, the real one" <grace@example.com>"#),
            [box("ada@home", "ada@example.com"), box("grace@work, the real one", "grace@example.com")])
        // Quoted text alone is a name, never an address.
        XCTAssertEqual(AddressParser.parse(#""ada@example.com""#), [])
    }

    func testANameThatIsTheAddressIsNoName() {
        XCTAssertEqual(AddressParser.parse("ada@example.com <ada@example.com>"), [box("", "ada@example.com")])
        XCTAssertEqual(AddressParser.parse(#""Ada@Example.com" <ada@example.com>"#), [box("", "ada@example.com")])
        XCTAssertEqual(AddressParser.parse("ada@example.com (ada@example.com)"), [box("", "ada@example.com")])
    }

    func testComments() {
        XCTAssertEqual(AddressParser.parse("ada@example.com (Ada Lovelace)"), [box("Ada Lovelace", "ada@example.com")])
        XCTAssertEqual(AddressParser.parse("(Ada Lovelace) ada@example.com"), [box("Ada Lovelace", "ada@example.com")])
        XCTAssertEqual(
            AddressParser.parse(#"ada@example.com (Ada \(the first\) (of her name), countess), alan@example.com"#),
            [box("Ada (the first) (of her name), countess", "ada@example.com"), box("", "alan@example.com")])
        // With a name in front, the name wins and the comment is dropped.
        XCTAssertEqual(AddressParser.parse("Ada Lovelace <ada@example.com> (work)"), [box("Ada Lovelace", "ada@example.com")])
        XCTAssertEqual(AddressParser.parse("Ada (Countess) Lovelace <ada@example.com>"), [box("Ada Lovelace", "ada@example.com")])
        XCTAssertEqual(AddressParser.parse("<ada@example.com> (Ada)"), [box("Ada", "ada@example.com")])
    }

    func testGroups() {
        XCTAssertEqual(parsed("Team: a@example.com, Bee <b@example.com>;"), ["a@example.com", "Bee <b@example.com>"])
        XCTAssertEqual(parsed("undisclosed-recipients:;"), [])
        XCTAssertEqual(parsed("Undisclosed recipients: ;"), [])
        XCTAssertEqual(
            parsed("ada@example.com, Team: a@example.com, b@example.com;, alan@example.com"),
            ["ada@example.com", "a@example.com", "b@example.com", "alan@example.com"])
        XCTAssertEqual(parsed(#""The Team": a@example.com;"#), ["a@example.com"])
        // A colon that belongs to an address is not a group.
        XCTAssertEqual(parsed("ada@[IPv6:2001:db8::1], <alan@[IPv6:2001:db8::2]>"), ["ada@[IPv6:2001:db8::1]", "alan@[IPv6:2001:db8::2]"])
    }

    func testUntidyLists() {
        // Empty entries, stray commas and semicolons, white space all around.
        XCTAssertEqual(parsed(" ,, ada@example.com ,;; , alan@example.com,  "), ["ada@example.com", "alan@example.com"])
        XCTAssertEqual(parsed("ada@example.com; alan@example.com"), ["ada@example.com", "alan@example.com"])
        // A header folded over several lines.
        XCTAssertEqual(
            parsed("Ada Lovelace\r\n <ada@example.com>,\r\n\t\"Hopper,\r\n Grace\" <grace@example.com>,\n alan@example.com\n"),
            ["Ada Lovelace <ada@example.com>", "Hopper, Grace <grace@example.com>", "alan@example.com"])
        // Angle brackets with spaces inside.
        XCTAssertEqual(parsed("Ada < ada@example.com >,<\talan@example.com\t>"), ["Ada <ada@example.com>", "alan@example.com"])
        XCTAssertEqual(AddressParser.parse("  Ada   Lovelace   <ada@example.com>  "), [box("Ada Lovelace", "ada@example.com")])
        // The address is kept as written.
        XCTAssertEqual(parsed("Ada <Ada.Lovelace+Notes@Example.COM>"), ["Ada <Ada.Lovelace+Notes@Example.COM>"])
        XCTAssertEqual(parsed("o'brien@example.com, \"ada@home\"@example.com, <\"a b\"@example.com>, x_y@my_host.example.com., a@[192.0.2.1]"),
                       ["o'brien@example.com", "\"ada@home\"@example.com", "x_y@my_host.example.com.", "a@[192.0.2.1]"])
        // Neither the route a message once had to take nor "mailto:" is part of an address.
        XCTAssertEqual(parsed("Ada <@relay.example.com:ada@example.com>, Alan <mailto:alan@example.com>, mailto:grace@example.com"),
                       ["Ada <ada@example.com>", "Alan <alan@example.com>", "grace@example.com"])
        // An angle bracket that is never closed does not swallow the next entry.
        XCTAssertEqual(parsed("Ada <ada@example.com, alan@example.com"), ["Ada <ada@example.com>", "alan@example.com"])
        XCTAssertEqual(parsed("Ada <<ada@example.com>>, alan@example.com>"), ["Ada <ada@example.com>", "alan@example.com"])
        // Two addresses without a comma are two recipients, not a name and an address.
        XCTAssertEqual(parsed("ada@example.com alan@example.com"), ["ada@example.com", "alan@example.com"])
    }

    func testEntriesWithoutAnAddressAreDropped() {
        XCTAssertEqual(parsed("Ada Lovelace, alan@example.com, <>, <not an address>, @example.com, ada@, @, Grace <grace>"), ["alan@example.com"])
        XCTAssertEqual(parsed("Ada <ada @example.com>, Alan <alan@example.com>"), ["Alan <alan@example.com>"])
        XCTAssertEqual(parsed("ada@exam ple.com"), [])
        XCTAssertEqual(parsed("Ada Lovelace ada@example.com, write to alan@example.com please"), [])
        XCTAssertEqual(parsed("\"Ada Lovelace\" ada@example.com"), ["Ada Lovelace <ada@example.com>"])
        // Something after the at sign that no domain is made of.
        XCTAssertEqual(parsed("'ada@example.com', ada@exam!ple.com, ada@example.com/x, a@b@example.com, ada@\"example.com\", <ada@[192.0.2.1>, grace@example.com"), ["grace@example.com"])
        XCTAssertEqual(parsed("\"unclosed <ada@example.com>, alan@example.com"), [])
        XCTAssertEqual(parsed("(unclosed ada@example.com, alan@example.com"), [])
    }

    func testInternationalNamesAndDomains() {
        XCTAssertEqual(
            AddressParser.parse("Jürgen Müller <juergen@bücher.example>, 山田 太郎 <taro@例え.jp>, \"Ελένη, Παπαδοπούλου\" <eleni@example.com>, Зоя <зоя@пример.рф>"),
            [box("Jürgen Müller", "juergen@bücher.example"), box("山田 太郎", "taro@例え.jp"),
             box("Ελένη, Παπαδοπούλου", "eleni@example.com"), box("Зоя", "зоя@пример.рф")])
        // An emoji made of several joined parts stays whole.
        XCTAssertEqual(AddressParser.parse("The Lovelaces 👨‍👩‍👧 <family@example.com>"), [box("The Lovelaces 👨‍👩‍👧", "family@example.com")])
    }

    func testNamesCannotDisguiseAnything() {
        // Right-to-left override: "Ada <moc.elpmaxe@ada>" must not be drawn backwards.
        XCTAssertEqual(
            AddressParser.parse("\"Ada \u{202E}moc.elpmaxe@lave\u{202C}\" <ada@example.com>"),
            [box("Ada moc.elpmaxe@lave", "ada@example.com")])
        let controls = "\u{200E}\u{200F}\u{061C}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"
        for scalar in controls.unicodeScalars {
            let name = AddressParser.parse("A\(scalar)d\(scalar)a <ada@example.com>").first?.name
            XCTAssertEqual(name, "Ada", "U+\(String(scalar.value, radix: 16)) stayed in the name")
        }
        // Control characters go; a line break or a tab in a name is a space.
        XCTAssertEqual(
            AddressParser.parse("\"Ada\u{0}\u{7}\u{1B}\u{7F}\u{9B} Love\u{8}lace\" <ada@example.com>"),
            [box("Ada Lovelace", "ada@example.com")])
        XCTAssertEqual(
            AddressParser.parse("\"Ada\n\n\t  Lovelace\u{A0}\u{A0}(security@example.com)   \" <ada@example.com>"),
            [box("Ada Lovelace (security@example.com)", "ada@example.com")])
        // A name made only of such characters is no name.
        XCTAssertEqual(AddressParser.parse("\"\u{202E}\u{200F} \u{1}\" <ada@example.com>"), [box("", "ada@example.com")])
        // The same characters in a comment used as a name.
        XCTAssertEqual(AddressParser.parse("ada@example.com (Ada\u{202E}\tL.)"), [box("Ada L.", "ada@example.com")])
        // An address that carries them is not an address.
        XCTAssertEqual(parsed("Ada <ada@example.com\u{202E}>, alan@exa\u{200B}mple.com, grace@example.com"), ["grace@example.com"])
    }

    func testParserSurvivesAnything() {
        let nasty = [
            "<", ">", "<>", "\"", "\\", "(", ")", "((((", "))))", ":", ";", ",", "@", "<@>", "\"\\", "(\\", "<\"", "a@b",
            "\"\"", "\"\" <a@b>", "()", "<<<<", ">>>>", ":::::", "a:b:c@d", "\u{0}", "\u{FFFD}", "a@b <", "a@b (", "a@b \"",
        ]
        for text in nasty {
            _ = AddressParser.parse(text)
            _ = AddressParser.parse(text + text + ", ada@example.com")
        }
        XCTAssertEqual(parsed("a@b"), ["a@b"])
        XCTAssertEqual(parsed("\"\" <a@b>"), ["a@b"])
    }

    /// Mutated headers from a fixed seed: the parser must return, quickly, and only ever with
    /// entries that have an address.
    func testParserFuzz() {
        var random = SeededGenerator(seed: 0x5EED_AD0E)
        let pieces = [
            "\"", "\\", "(", ")", "<", ">", ",", ";", ":", "@", " ", "\t", "\r\n ", "ada", "example.com", "Ada Lovelace",
            "\"Hopper, Grace\"", "<grace@example.com>", "alan@example.com", "Team:", "(comment)", "\u{202E}", "\u{0}", "é", "例え", "👩‍💻",
            "undisclosed-recipients:;", "=?utf-8?q?x?=", "[IPv6:::1]", "'",
        ]
        let start = Date()
        for _ in 0..<3000 {
            var text = ""
            for _ in 0..<Int.random(in: 0...40, using: &random) {
                text += pieces[Int.random(in: 0..<pieces.count, using: &random)]
            }
            for mailbox in AddressParser.parse(text) {
                XCTAssertTrue(mailbox.address.contains("@"), "no address in an entry of: \(text.debugDescription)")
                XCTAssertNil(mailbox.address.rangeOfCharacter(from: .whitespacesAndNewlines), text.debugDescription)
                XCTAssertFalse(mailbox.name.unicodeScalars.contains { $0.value == 0x202E || $0.value < 0x20 }, text.debugDescription)
                XCTAssertFalse(mailbox.name.hasPrefix(" ") || mailbox.name.hasSuffix(" ") || mailbox.name.contains("  "), text.debugDescription)
            }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    /// Twice the input must not take much more than twice the time.
    func testParserTakesLinearTime() {
        let shapes = [
            "\"Hopper, Grace\" <grace@example.com>, ", "(", "\"", "<", "((((a))))", "a@b ", "a:", "\\", ";", "\"\\\"", "x (c) ", ">",
        ]
        for shape in shapes {
            let big = String(repeating: shape, count: 400_000 / shape.count)
            let start = Date()
            _ = AddressParser.parse(big)
            XCTAssertLessThan(Date().timeIntervalSince(start), 2, "slow on a long run of \(shape.debugDescription)")
        }
        let list = String(repeating: "Ada Lovelace <ada@example.com>, ", count: 10_000)
        XCTAssertEqual(AddressParser.parse(list).count, 10_000)
    }

    // MARK: Recipients

    private func plan(from: String, replyTo: String = "", to: String = "", cc: String = "",
                      own: [String] = ["me@example.com"], all: Bool) -> ReplyRecipients {
        ReplyPlanner.recipients(from: from, replyTo: replyTo, to: to, cc: cc, ownAddresses: own, replyAll: all)
    }

    private func addresses(_ list: [MailAddress]) -> [String] { list.map(\.address) }

    func testReplyGoesToTheSender() {
        let reply = plan(from: "Ada Lovelace <ada@example.com>", to: "me@example.com, team@example.com", cc: "boss@example.com", all: false)
        XCTAssertEqual(reply.to, [box("Ada Lovelace", "ada@example.com")])
        XCTAssertEqual(reply.cc, [])
        XCTAssertEqual(reply.allAddresses, ["ada@example.com"])
    }

    func testReplyToWinsOverFrom() {
        let reply = plan(from: "Ada <ada@example.com>", replyTo: "List <list@example.com>, Ada's desk <desk@example.com>",
                         to: "me@example.com", all: false)
        XCTAssertEqual(addresses(reply.to), ["list@example.com", "desk@example.com"])
        XCTAssertEqual(reply.to.first?.name, "List")
        XCTAssertEqual(reply.cc, [])
        // A Reply-To with nothing usable in it is no Reply-To.
        XCTAssertEqual(addresses(plan(from: "ada@example.com", replyTo: "  ", all: false).to), ["ada@example.com"])
        XCTAssertEqual(addresses(plan(from: "ada@example.com", replyTo: "nobody, <>", all: false).to), ["ada@example.com"])
    }

    func testReplyToOnesOwnMessageGoesToItsRecipients() {
        let reply = plan(from: "Me <ME@example.com>", to: "ada@example.com, alan@example.com", cc: "grace@example.com", all: false)
        XCTAssertEqual(addresses(reply.to), ["ada@example.com", "alan@example.com"])
        XCTAssertEqual(reply.cc, [])
        // Own addresses are compared without regard to case, either way round.
        XCTAssertEqual(addresses(plan(from: "me@example.com", to: "ada@example.com", own: ["Me@Example.COM"], all: false).to), ["ada@example.com"])
        // With a Reply-To the exception does not apply.
        XCTAssertEqual(
            addresses(plan(from: "me@example.com", replyTo: "notes@example.com", to: "ada@example.com", all: false).to),
            ["notes@example.com"])
        // Without anybody in To (a message sent to hidden recipients) it goes back to the sender.
        XCTAssertEqual(addresses(plan(from: "me@example.com", to: "undisclosed-recipients:;", all: false).to), ["me@example.com"])
        // Somebody else's message is never treated that way.
        XCTAssertEqual(addresses(plan(from: "ada@example.com", to: "alan@example.com", all: false).to), ["ada@example.com"])
    }

    func testReplyAll() {
        let reply = plan(
            from: "Ada Lovelace <ada@example.com>",
            to: "Me <me@example.com>, Alan <alan@example.com>, team@example.com",
            cc: "Grace <grace@example.com>, ME@EXAMPLE.COM, boss@example.com",
            all: true)
        XCTAssertEqual(reply.to, [box("Ada Lovelace", "ada@example.com"), box("Alan", "alan@example.com"), box("", "team@example.com")])
        XCTAssertEqual(reply.cc, [box("Grace", "grace@example.com"), box("", "boss@example.com")])
        XCTAssertEqual(reply.allAddresses, ["ada@example.com", "alan@example.com", "boss@example.com", "grace@example.com", "team@example.com"])
    }

    func testReplyAllWithReplyTo() {
        let reply = plan(from: "Ada <ada@example.com>", replyTo: "list@example.com",
                         to: "list@example.com, me@example.com, alan@example.com", cc: "ada@example.com", all: true)
        XCTAssertEqual(addresses(reply.to), ["list@example.com", "alan@example.com"])
        XCTAssertEqual(addresses(reply.cc), ["ada@example.com"], "the author is only reached through Cc here")
    }

    func testReplyAllToOnesOwnMessage() {
        let reply = plan(from: "me@example.com", to: "ada@example.com, alan@example.com", cc: "grace@example.com, me@example.com", all: true)
        XCTAssertEqual(addresses(reply.to), ["ada@example.com", "alan@example.com"])
        XCTAssertEqual(addresses(reply.cc), ["grace@example.com"])
    }

    func testReplyAllToAMessageOnlyToOneself() {
        // A note to oneself: there is nobody else, so it goes to oneself.
        let note = plan(from: "Me <me@example.com>", to: "me@example.com", cc: "ME@example.com", all: true)
        XCTAssertEqual(addresses(note.to), ["me@example.com"])
        XCTAssertEqual(note.cc, [])
        let hidden = plan(from: "me@example.com", to: "", all: true)
        XCTAssertEqual(addresses(hidden.to), ["me@example.com"])
        XCTAssertEqual(hidden.cc, [])
        // From another of one's own addresses.
        let other = plan(from: "work@example.com", to: "me@example.com", own: ["me@example.com", "work@example.com"], all: true)
        XCTAssertEqual(addresses(other.to), ["me@example.com"])
        XCTAssertEqual(other.cc, [])
    }

    func testNoAddressTwice() {
        let reply = plan(
            from: "Ada <ada@example.com>",
            to: "ADA@example.com, alan@example.com, Alan Again <Alan@Example.com>, grace@example.com",
            cc: "Grace <GRACE@example.com>, bob@example.com, Bob <bob@example.com>, ada@example.com",
            all: true)
        // The first occurrence wins, To wins over Cc, the order is kept.
        XCTAssertEqual(reply.to, [box("Ada", "ada@example.com"), box("", "alan@example.com"), box("", "grace@example.com")])
        XCTAssertEqual(reply.cc, [box("", "bob@example.com")])

        let twice = plan(from: "ada@example.com", replyTo: "ada@example.com, Ada <ADA@EXAMPLE.COM>, list@example.com", all: false)
        XCTAssertEqual(addresses(twice.to), ["ada@example.com", "list@example.com"])
    }

    func testAllAddresses() {
        let recipients = ReplyRecipients(
            to: [box("Z", "Zoe@Example.com"), box("", "ada@example.com")],
            cc: [box("", "ZOE@example.com"), box("", "Bob@example.com")])
        XCTAssertEqual(recipients.allAddresses, ["ada@example.com", "bob@example.com", "zoe@example.com"])
        XCTAssertEqual(ReplyRecipients(to: [], cc: []).allAddresses, [])
    }

    func testOwnAddressesMayBeWrittenWithAName() {
        let reply = plan(from: "ada@example.com", to: "me@example.com, alan@example.com", own: [" Me <ME@example.com> ", ""], all: true)
        XCTAssertEqual(addresses(reply.to), ["ada@example.com", "alan@example.com"])
    }

    func testAMessageWithSeveralAuthors() {
        let reply = plan(from: "Ada <ada@example.com>, Alan <alan@example.com>", to: "me@example.com", all: false)
        XCTAssertEqual(addresses(reply.to), ["ada@example.com", "alan@example.com"])
    }

    func testNothingToReplyTo() {
        XCTAssertEqual(plan(from: "", all: false), ReplyRecipients(to: [], cc: []))
        XCTAssertEqual(plan(from: "Mailer Daemon", to: "me@example.com", all: true), ReplyRecipients(to: [], cc: []))
    }

    // MARK: Quote

    func testQuote() {
        XCTAssertEqual(
            ReplyPlanner.quote("Hello,\n\nsee you at ten.\nAda", attribution: "On 7 Dec 2026, Ada Lovelace wrote:"),
            "On 7 Dec 2026, Ada Lovelace wrote:\n\n> Hello,\n>\n> see you at ten.\n> Ada")
    }

    func testQuoteOfAQuote() {
        XCTAssertEqual(
            ReplyPlanner.quote("Fine.\n\n> When?\n>> Soon.\n>\n>not spaced", attribution: "Ada wrote:"),
            "Ada wrote:\n\n> Fine.\n>\n>> When?\n>>> Soon.\n>>\n>>not spaced")
    }

    func testQuoteLineEndings() {
        let expected = "Ada wrote:\n\n> one\n> two\n>\n> three"
        XCTAssertEqual(ReplyPlanner.quote("one\ntwo\n\nthree", attribution: "Ada wrote:"), expected)
        XCTAssertEqual(ReplyPlanner.quote("one\r\ntwo\r\n\r\nthree", attribution: "Ada wrote:"), expected)
        XCTAssertEqual(ReplyPlanner.quote("one\rtwo\r\rthree", attribution: "Ada wrote:"), expected)
        XCTAssertEqual(ReplyPlanner.quote("one\r\ntwo\n\rthree\r\n", attribution: "Ada wrote:"), expected)
        XCTAssertFalse(ReplyPlanner.quote("one\r\ntwo\rthree", attribution: "Ada\r\nwrote:").contains("\r"))
    }

    func testQuoteDropsEmptyLinesAtBothEnds() {
        XCTAssertEqual(
            ReplyPlanner.quote("\n\r\n  \n\t\nHello\n\n  indented\n\n \n\n", attribution: "Ada wrote:"),
            "Ada wrote:\n\n> Hello\n>\n>   indented")
    }

    func testQuoteOfNothing() {
        XCTAssertEqual(ReplyPlanner.quote("", attribution: "Ada wrote:"), "Ada wrote:")
        XCTAssertEqual(ReplyPlanner.quote(" \n\t\r\n\u{A0}\n", attribution: "Ada wrote:"), "Ada wrote:")
    }

    func testQuoteIsCutAtALineEnd() {
        // 30 lines of 9 characters and a line end each: 299 characters in all.
        let lines = (1...30).map { String(format: "line %04d", $0) }
        let body = lines.joined(separator: "\n")
        XCTAssertEqual(body.count, 299)

        func quoted(_ limit: Int) -> [String] {
            ReplyPlanner.quote(body, attribution: "Ada wrote:", limit: limit).components(separatedBy: "\n")
        }
        // Not longer than the limit: all of it, no mark.
        XCTAssertEqual(quoted(299), ["Ada wrote:", ""] + lines.map { "> " + $0 })
        XCTAssertEqual(quoted(20_000).count, 32)
        // One character too long: the last line goes, and the mark says so.
        XCTAssertEqual(quoted(298), ["Ada wrote:", ""] + lines.prefix(29).map { "> " + $0 } + ["> [...]"])
        // The cut falls inside line 4 (characters 30 to 38): three whole lines stay.
        XCTAssertEqual(quoted(35), ["Ada wrote:", "", "> line 0001", "> line 0002", "> line 0003", "> [...]"])
        // The limit is exactly at the end of line 3: its line end is not before the limit.
        XCTAssertEqual(quoted(29), ["Ada wrote:", "", "> line 0001", "> line 0002", "> [...]"])
        XCTAssertEqual(quoted(30), ["Ada wrote:", "", "> line 0001", "> line 0002", "> line 0003", "> [...]"])
        // The default limit.
        let long = String(repeating: "0123456789 0123456789 0123456789 0123456789 0123456789\n", count: 1000)
        let cut = ReplyPlanner.quote(long, attribution: "Ada wrote:")
        XCTAssertTrue(cut.hasSuffix("0123456789\n> [...]"))
        XCTAssertLessThanOrEqual(cut.count, 20_000 + 2 * 364 + 30)
        XCTAssertEqual(cut.components(separatedBy: "\n").count, 2 + 363 + 1)
    }

    func testQuoteCutCornerCases() {
        // No line end before the limit: the beginning of the line is kept.
        XCTAssertEqual(ReplyPlanner.quote("abcdefghij", attribution: "A:", limit: 4), "A:\n\n> abcd\n> [...]")
        XCTAssertEqual(ReplyPlanner.quote("abcdefghij\nxyz", attribution: "A:", limit: 4), "A:\n\n> abcd\n> [...]")
        // Empty lines left at the end by the cut are dropped.
        XCTAssertEqual(ReplyPlanner.quote("ab\n\n\n\ncdefghijkl", attribution: "A:", limit: 8), "A:\n\n> ab\n> [...]")
        XCTAssertEqual(ReplyPlanner.quote("abc", attribution: "A:", limit: 0), "A:\n\n> [...]")
        XCTAssertEqual(ReplyPlanner.quote("abc", attribution: "A:", limit: -5), "A:\n\n> [...]")
        // Characters, not bytes: ten letters with accents fit in ten.
        XCTAssertEqual(ReplyPlanner.quote("àèìòùàèìòù", attribution: "A:", limit: 10), "A:\n\n> àèìòùàèìòù")
    }

    // MARK: Body

    func testBody() {
        XCTAssertEqual(ReplyPlanner.body(text: "Thanks!", quote: "Ada wrote:\n\n> Hi"), "Thanks!\n\nAda wrote:\n\n> Hi")
        XCTAssertEqual(ReplyPlanner.body(text: "Thanks!", quote: nil), "Thanks!")
    }

    func testBodyTrimsTheEndOnly() {
        XCTAssertEqual(
            ReplyPlanner.body(text: "\n  Thanks,  \n\n   Me \t \n\n \n\t\n", quote: "Ada wrote:\n\n> Hi\n"),
            "\n  Thanks,  \n\n   Me\n\nAda wrote:\n\n> Hi")
        XCTAssertEqual(ReplyPlanner.body(text: "  kept in front\n\n\n", quote: nil), "  kept in front")
        XCTAssertEqual(ReplyPlanner.body(text: "one\r\ntwo\rthree\r\n", quote: "A:\r\n\r\n> x\r\n"), "one\ntwo\nthree\n\nA:\n\n> x")
        XCTAssertFalse(ReplyPlanner.body(text: "a\r\nb", quote: "c\rd").contains("\r"))
    }

    func testBodyWithoutTextOrQuote() {
        XCTAssertEqual(ReplyPlanner.body(text: "", quote: nil), "")
        XCTAssertEqual(ReplyPlanner.body(text: " \n\n", quote: nil), "")
        XCTAssertEqual(ReplyPlanner.body(text: "Thanks!", quote: ""), "Thanks!")
        XCTAssertEqual(ReplyPlanner.body(text: "Thanks!", quote: " \n"), "Thanks!")
        XCTAssertEqual(ReplyPlanner.body(text: " \n", quote: "Ada wrote:\n\n> Hi"), "Ada wrote:\n\n> Hi")
    }

    func testBodyAndQuoteTogetherSurviveMail() {
        let quote = ReplyPlanner.quote("Hello,  \r\n\r\nsee you at\u{A0}ten.\r\n", attribution: "On 7 Dec 2026, Ada wrote:")
        let body = ReplyPlanner.body(text: "Fine.\n", quote: quote)
        XCTAssertEqual(body, "Fine.\n\nOn 7 Dec 2026, Ada wrote:\n\n> Hello,  \n>\n> see you at\u{A0}ten.")
        // What Mail hands back after storing it.
        let stored = body
            .replacingOccurrences(of: "Hello,  ", with: "Hello,")
            .replacingOccurrences(of: "\u{A0}", with: " ")
            .replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"
        XCTAssertNotEqual(body, stored)
        XCTAssertTrue(ReplyPlanner.sameText(body, stored))
        XCTAssertFalse(ReplyPlanner.sameText(body, stored + "Sent from my phone"))
    }

    // MARK: sameText

    func testSameTextIgnoresWhatMailChanges() {
        let pairs: [(String, String, String)] = [
            ("a\nb", "a\nb", "identical"),
            ("", "", "both empty"),
            ("a\nb\n\nc", "a\r\nb\r\n\r\nc", "CRLF"),
            ("a\nb\n\nc", "a\rb\r\rc", "CR"),
            ("a\r\nb", "a\rb", "CRLF and CR"),
            ("a\nb\nc", "a\u{2028}b\u{2029}c", "Unicode line and paragraph separators"),
            ("a\nb", "a  \nb\t \t", "spaces and tabs at line ends"),
            ("a\nb", "a \r\nb \r\n", "spaces before CRLF"),
            ("a b\u{A0}c", "a\u{A0}b c", "non-breaking spaces"),
            ("a\nb", "a\u{A0}\u{A0}\nb\u{A0}", "non-breaking spaces at line ends"),
            ("a\nb", "\n\n\na\nb", "empty lines at the top"),
            ("a\nb", "a\nb\n\n\n", "empty lines at the bottom"),
            ("a\nb", "a\nb\n", "a trailing newline"),
            ("a\nb", " \n\t\r\n\u{A0}\na\nb\n \n\t", "lines of white space at both ends"),
            ("a\n\n\nb", "a\r\n \r\n\t\r\nb", "white space on empty lines in the middle"),
            ("  a\n\tb", "\n  a  \n\tb", "the indentation stays the same"),
            (" \n\n", "", "nothing but white space"),
            ("Fine.\n\nOn 7 Dec, Ada wrote:\n\n> Hi\n>\n> there", "Fine.\r\n\r\nOn 7 Dec, Ada wrote:\r\n\r\n> Hi\r\n>\r\n> there\r\n", "a whole reply"),
            ("> a \n>", ">\u{A0}a\n> ", "a quote mark with its space"),
        ]
        for (a, b, what) in pairs {
            XCTAssertTrue(ReplyPlanner.sameText(a, b), what)
            XCTAssertTrue(ReplyPlanner.sameText(b, a), what + " (the other way round)")
        }
    }

    func testSameTextIgnoresNothingElse() {
        let pairs: [(String, String, String)] = [
            ("see you at ten", "see you at two", "a changed word"),
            ("a\nb\nc", "a\nc", "a missing line"),
            ("a\nb\nc", "a\nc\nb", "another order"),
            ("a\nb", "a\nb\n--\nSent from my phone", "a signature added"),
            ("a\nb", "a\nb\n\nOn 7 Dec, Ada wrote:\n> x", "a second quote added"),
            ("a\nb", "Dear all,\na\nb", "text added in front"),
            ("a\nb", "a\nb\nb", "a line twice"),
            ("a\nb", "a b", "a line break turned into a space"),
            ("a\nb", "a\n\nb", "an empty line added in the middle"),
            ("a\n\nb", "a\n\n\nb", "a second empty line in the middle"),
            ("a b", "a  b", "two spaces in the middle"),
            ("a b", "ab", "a missing space"),
            ("a", " a", "a space in front of the first line"),
            ("a\nb", "a\n b", "a space in front of a later line"),
            ("a\tb", "a b", "a tab and a space"),
            ("Hello", "hello", "capitals"),
            ("caf\u{E9}", "cafe\u{301}", "two spellings of the same letter"),
            ("a", "a\u{200B}", "a zero-width space"),
            ("a", "a.", "a full stop"),
            ("a", "", "everything missing"),
            ("a\nb", "a\u{0B}b", "a vertical tab is not a line end"),
            ("a\nb", "a\u{0C}b", "a form feed is not a line end"),
            ("> a", ">> a", "a deeper quote"),
            ("> a", "a", "a missing quote mark"),
            ("a b", "a\u{2009}b", "a thin space"),
            ("\"a\"", "\u{201C}a\u{201D}", "curly quotes"),
            ("a - b", "a \u{2013} b", "a dash"),
            ("a...", "a\u{2026}", "an ellipsis"),
        ]
        for (a, b, what) in pairs {
            XCTAssertFalse(ReplyPlanner.sameText(a, b), what)
            XCTAssertFalse(ReplyPlanner.sameText(b, a), what + " (the other way round)")
        }
    }

    func testSameTextOnALongText() {
        let text = String(repeating: "A line of an ordinary message.  \r\n\r\n", count: 20_000)
        let start = Date()
        XCTAssertTrue(ReplyPlanner.sameText(text, text.replacingOccurrences(of: "  \r\n", with: "\n")))
        XCTAssertFalse(ReplyPlanner.sameText(text, text + "x"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}

/// A small random number generator with a fixed sequence (SplitMix64), so that a fuzz test
/// that fails can be run again and fails the same way.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
