import XCTest
@testable import MailBar

/// What is decided about a message's HTML before any of it is drawn.
final class HTMLMailTests: XCTestCase {
    // MARK: Renaming what must not be built

    func testElementsThatLoadAnotherDocumentAreRenamed() {
        XCTAssertEqual(HTMLMail.neutralised("<link rel=stylesheet href=x>"), "<x-link rel=stylesheet href=x>")
        XCTAssertEqual(HTMLMail.neutralised("<META http-equiv=refresh content='0;url=x'>"), "<x-META http-equiv=refresh content='0;url=x'>")
        XCTAssertEqual(HTMLMail.neutralised("<iframe src=x></IFrame>"), "<x-iframe src=x></x-IFrame>")
        XCTAssertEqual(HTMLMail.neutralised("<base href='//elsewhere.example/'>"), "<x-base href='//elsewhere.example/'>")
        for name in ["object", "embed", "applet", "frame", "frameset", "portal", "fencedframe"] {
            XCTAssertEqual(HTMLMail.neutralised("<\(name) data=x>"), "<x-\(name) data=x>", name)
        }
        // Whatever follows the name, and wherever the tag stands.
        XCTAssertEqual(HTMLMail.neutralised("<link/><link\n><linkage>"), "<x-link/><x-link\n><x-linkage>")
        XCTAssertEqual(HTMLMail.neutralised("<!-- <link> --><a title='<meta>'>t</a><style><base></style>"),
                       "<!-- <x-link> --><a title='<x-meta>'>t</a><style><x-base></style>")
        // A NUL inside the name, which one parser skips and another does not.
        XCTAssertEqual(HTMLMail.neutralised("<li\u{0}nk rel=stylesheet>"), "<x-link rel=stylesheet>")
        // The two attributes that hold a document of their own.
        XCTAssertEqual(HTMLMail.neutralised("<div srcdoc='<p>'><template shadowrootmode=open>"),
                       "<div x-srcdoc='<p>'><template x-shadowrootmode=open>")
        XCTAssertEqual(HTMLMail.neutralised("<p SrcDoc=x ShadowRoot=y>"), "<p x-SrcDoc=x x-ShadowRoot=y>")
    }

    func testEverythingElseIsLeftAsItIs() {
        for text in [
            "<p>a < b, a link, some meta data, the base of it</p>",
            "<p>perché — 日本語 👍 &amp; &lt;link&gt;</p>",
            "<a href=\"https://example.com/link\">link</a><img src=\"cid:meta\"><table><tr><td>base</td></tr></table>",
            "< link>< /meta>",
            "",
        ] {
            XCTAssertEqual(HTMLMail.neutralised(text), text)
        }
        let renamed = HTMLMail.neutralised("<link><meta>")
        XCTAssertEqual(HTMLMail.neutralised(renamed), renamed, "what was renamed is not renamed again")
    }

    // MARK: Would it fetch something?

    func testAMessageThatWouldFetchPictures() {
        for html in [
            "<img src=\"https://example.com/a.png\">",
            "<IMG SRC='HTTPS://EXAMPLE.COM/A.PNG'>",
            "<img alt=x src=https://example.com/a.png>",
            "<img\nsrc = \"https://example.com/a.png\">",
            "<img src=\"&#104;ttps://example.com/a.png\">",
            "<img src=\"https&colon;//example.com/a.png\">",
            "<img src=\"ht\ntps://example.com/a.png\">",
            "<img srcset=\"https://example.com/a.png 2x\">",
            "<picture><source srcset='small.png, https://example.com/a.png 2x'></picture>",
            "<input type=image src=\"https://example.com/a.png\">",
            "<video poster=\"https://example.com/a.png\"></video>",
            "<body background=\"https://example.com/a.png\">",
            "<td background=https://example.com/a.png>",
            "<p style=\"background:url(https://example.com/a.png)\">",
            "<style>p { background-image: url( 'https://example.com/a.png' ) }</style>",
            "<svg><image href=\"https://example.com/a.png\"/></svg>",
            "<svg><image xlink:href=\"https://example.com/a.png\"/></svg>",
            // Less common spellings: the "Load Pictures" bar is offered for them too.
            "<image src=\"https://example.com/a.png\">",
            "<img\u{0} src=\"https://example.com/a.png\">",
            "<img src=\"&#x0000068;ttps://example.com/a.png\">",
            "<img src=\"&#00000000104;ttps://example.com/a.png\">",
            "<div style=\"background:u\\72l(https://example.com/a.png)\">x</div>",
            "<div style=\"background:url(ht\\74ps://example.com/a.png)\">x</div>",
            "<style>p { background: url(ht\\000074ps\\3a //example.com/a.png) }</style>",
            "<div style=\"--src:url(https://example.com/a.png);background-image:var(--src)\">x</div>",
            "<svg><filter id=\"f\"><feImage href=\"https://example.com/a.png\"/></filter></svg>",
            "<img src=\"https:example.com/a.png\">",
        ] {
            XCTAssertTrue(HTMLMail.refersToRemoteContent(html), html)
        }
        for html in [
            "<p>Plain words, and an address: https://example.com/a.png</p>",
            "<a href=\"https://example.com/a.png\">a picture</a>",
            "<img src=\"cid:logo@example.com\">",
            "<img src=\"data:image/png;base64,iVBORw0KGgo=\">",
            "<img src=\"http://example.com/a.png\">",
            "<link rel=stylesheet href=\"https://example.com/a.css\">",
            "<style>@import url(https://example.com/a.css);</style>",
            "<script src=\"https://example.com/a.js\"></script>",
            "<iframe src=\"https://example.com/\"></iframe>",
            "<style>@font-face{font-family:x;src:url(https://example.com/f.woff)}</style>",
            "<img src=\"https:\">",
            "<p style=\"background:url(\\\\server\\a.png)\">x</p>",
            "",
        ] {
            XCTAssertFalse(HTMLMail.refersToRemoteContent(html), html)
        }
    }

    /// The questions are asked of every message that is opened, one of them on the main
    /// thread. Markup written to make them slow (long runs of blanks where a value should
    /// follow, thousands of tags that never close) must not get more than a moment.
    func testMarkupWrittenToStallTheQuestionsDoesNot() {
        let size = 1_500_000
        func blanks(_ count: Int) -> String { String(repeating: " ", count: count) }
        func filled(_ unit: String) -> String { String(repeating: unit, count: size / unit.utf8.count) }
        let hostile: [(String, String)] = [
            ("blanks after a colour attribute", "<p color=" + blanks(size) + "!>"),
            ("blanks after a colour declaration", "<p style=\"color:" + blanks(size) + "\">"),
            ("blanks after src", "<img src=" + blanks(size) + "!>"),
            ("blanks after background", "<td background=" + blanks(size) + "!>"),
            ("blanks after url(", "<style>p{background:url(" + blanks(size) + "!)}</style>"),
            ("tags that never close", filled("<img ")),
            ("tags that never close, with an address far away", filled("<img ") + "src=http://example.com/a.png"),
            ("srcset that never ends", "<img srcset=\"" + filled("a.png 1x, ")),
            ("image-set that never closes", "<style>" + filled("image-set( ")),
            ("character references", filled("&#104;")),
            ("an address spelled with references only", "<img src=\"" + filled("&#104;") + "\">"),
            ("a style spelled with references only", "<p style=\"" + filled("&quot;&lpar;") + "\">"),
            ("many attributes with a reference each", "<img " + filled("src=\"&amp;\" ") + ">"),
            ("src without a picture, many times", "<a " + filled("src=https://example.com/a ")),
            ("tabs inside an address", "<img src=\"h" + String(repeating: "\t", count: size) + "x\">"),
            ("many starts of an address", "<img srcset=\"" + filled("h\t") + "\">"),
            ("colour words", filled(" color ")),
            ("quotes that never close", filled("<img alt=\"")),
        ]
        for (name, html) in hostile {
            var started = Date()
            _ = HTMLMail.declaresColours(html)
            let colours = Date().timeIntervalSince(started)
            XCTAssertLessThan(colours, 2, "declaresColours: \(name)")
            started = Date()
            _ = HTMLMail.refersToRemoteContent(html)
            let pictures = Date().timeIntervalSince(started)
            XCTAssertLessThan(pictures, 2, "refersToRemoteContent: \(name)")
            if ProcessInfo.processInfo.environment["MAILBAR_TIMINGS"] != nil {
                print(String(format: "TIMING %.3f s colours, %.3f s pictures: %@", colours, pictures, name))
            }
        }
    }

    /// What the questions answer in corners the tokenizer has to get right.
    /// The same numbers at every run, so that a failure can be had again.
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// A message can end anywhere and hold anything. Markup cut off at every byte, and markup
    /// with bytes changed, dropped and added at random, is read to its end: no question about
    /// it may stop the app, whatever the answer.
    func testMarkupCutOffOrDamagedAnywhereIsStillRead() {
        let sample = """
            <!DOCTYPE html><html><head><style>@import url("https://example.com/a.css");
            @font-face { font-family: x; src: url(https://example.com/f.woff2) }
            .hero { background: #fff url( 'https://example.com/hero.png' ) no-repeat; color: #111 }
            .set { background-image: image-set("https://example.com/1x.png" 1x, "https://example.com/2x.png" 2x) }
            </style></head><body bgcolor="#ffffff" background=https://example.com/bg.gif>
            <!-- a comment with <img src="https://example.com/no.png"> inside -->
            <table BACKGROUND='cid:part1'><tr><td style="background:url(&quot;https://example.com/q.png&quot;);color:red">
            <img alt="a > b" src="https://example.com/a.png" srcset="https://example.com/a.png 1x, https://example.com/b.png 2x">
            <IMG SRC=cid:logo@example.com><input type=image src=https://example.com/i.png>
            <video poster="https://example.com/p.jpg"></video><picture><source srcset="https://example.com/s.webp"></picture>
            <svg><image href="https://example.com/v.svg" xlink:href='https://example.com/w.svg'/></svg>
            <a href="https://example.com/?a=1&amp;b=2">caf&eacute; &#233; &#xE9; &#0; &#x110000; &#55357; &amp;amp; &lt;b&gt; &unknown; &#</a>
            <p style='color:#333;background-color:rgb(1,2,3)'>Text</p></td></tr></table></body></html>
            """
        let bytes = Array(sample.utf8)
        func ask(_ bytes: [UInt8]) {
            let text = String(decoding: bytes, as: UTF8.self)
            _ = HTMLMail.refersToRemoteContent(text)
            _ = HTMLMail.declaresColours(text)
            _ = HTMLMail.neutralised(text)
        }
        for end in 0...bytes.count { ask(Array(bytes[..<end])) }
        for start in stride(from: 0, to: bytes.count, by: 3) { ask(Array(bytes[start...])) }

        let pieces: [[UInt8]] = ["<", ">", "\"", "'", "=", "&", ";", "#", "(", ")", "/", "\\", " ", "\n", "\0", "<!--", "-->", "url(", "src", "style=", "&#x", "<img ", "@import", "image-set(", "\u{FF}", "é"].map { Array($0.utf8) } + [[0xFF], [0xC3], [0xED, 0xA0, 0x80]]
        var dice = Dice(state: 20_261_213)
        for _ in 0..<4000 {
            var changed = bytes
            for _ in 0..<Int.random(in: 1...8, using: &dice) {
                guard !changed.isEmpty else { break }
                let at = Int.random(in: 0..<changed.count, using: &dice)
                let piece = pieces[Int.random(in: 0..<pieces.count, using: &dice)]
                switch Int.random(in: 0..<4, using: &dice) {
                case 0: changed.replaceSubrange(at..<min(changed.count, at + piece.count), with: piece)
                case 1: changed.insert(contentsOf: piece, at: at)
                case 2: changed.removeSubrange(at..<min(changed.count, at + Int.random(in: 1...60, using: &dice)))
                default: changed.swapAt(at, Int.random(in: 0..<changed.count, using: &dice))
                }
            }
            ask(changed)
        }

        // Links, too: whatever stands in the text of one, the check answers.
        let words = ["https://", "www.", "example.com", "evil.example", "@", ".", "..", "/", ":", "%2e", "\u{202E}", "\u{200B}", "xn--", "é", " ", "→", "bank", ".com", ".pdf", "[", "]", "?", "#", "\n", "\0"]
        for _ in 0..<4000 {
            let text = (0..<Int.random(in: 0...9, using: &dice)).map { _ in words[Int.random(in: 0..<words.count, using: &dice)] }.joined()
            let address = (0..<Int.random(in: 1...6, using: &dice)).map { _ in words[Int.random(in: 0..<words.count, using: &dice)] }.joined()
            let url = URL(string: "https://" + address) ?? URL(string: "https://example.com/")!
            let link = MailLink(url: url, text: text)
            _ = HTMLMail.pretence(of: link)
            _ = HTMLMail.shortHost(HTMLMail.displayHost(of: url), limit: Int.random(in: 1...12, using: &dice))
            _ = HTMLMail.legible(text)
        }
    }

    func testWhereAPictureAddressCounts() {
        for html in [
            "<img alt=\"a > b\" src=\"https://example.com/a.png\">",
            "<img alt='it\"s' src=https://example.com/a.png>",
            "<img/src=\"https://example.com/a.png\">",
            "<img data-x=1 src=\" https://example.com/a.png\">",
            "<img src=\"https:\\\\example.com\\a.png\">",
            "<img src=\"https://example.com/a.png",
            "<!-- <img src=\"https://example.com/a.png\"> -->",
            "<img srcset=\"a.png 1x,https://example.com/a.png 2x\">",
            "<table><tr><td background = 'https://example.com/a.png'>",
            "<p style='background-image:URL(\"https://example.com/a.png\")'>",
            "<p style=\"background-image: image-set('a.png' 1x, 'https://example.com/a.png' 2x)\">",
            "<p style=\"background: url(&quot;https://example.com/a.png&quot;)\">",
            "<img src=\"&#x68;&#x74;&#x74;&#x70;&#x73;&#x3a;&#x2f;&#x2f;example.com/a.png\">",
            // The view reads this one as https://example.png/: a host of that name.
            "<img src=\"https:example.png\">",
        ] {
            XCTAssertTrue(HTMLMail.refersToRemoteContent(html), html)
        }
        for html in [
            "<img alt=\"src=https://example.com/a.png\">",
            "<img data-src=\"https://example.com/a.png\">",
            "<a href=\"https://example.com/\"><img src=\"cid:a\"></a>",
            "<audio src=\"https://example.com/a.mp3\"></audio>",
            "<video src=\"https://example.com/a.mp4\"></video>",
            "<style>@font-face { font-family: x; src: url(https://example.com/a.woff) }</style>",
            "<style>@import  url('https://example.com/a.css');</style>",
            "<p>image-set(</p><p>\"https://example.com/a.png\")</p><p>(as text, with the closing bracket first) ) \"https://example.com/\"</p>".replacingOccurrences(of: "image-set(</p><p>", with: "image-set()</p><p>"),
            "<img src=\"//example.com/a.png\">",
        ] {
            XCTAssertFalse(HTMLMail.refersToRemoteContent(html), html)
        }
    }

    // MARK: Colours

    func testAMessageWithColoursOfItsOwn() {
        for html in [
            "<body bgcolor=\"#ffffff\">", "<body text=#000000>", "<font color=red>x</font>", "<table background=\"a.png\">",
            "<p style=\"color:#222\">", "<p style=\"font-size:12px; background-color: rgb(1,2,3)\">",
            "<style>td { background: #eee }</style>", "<p style='COLOR : Red'>", "<body link=\"#00f\">",
            "<p style=\"background-image:url(a.png)\">",
        ] {
            XCTAssertTrue(HTMLMail.declaresColours(html), html)
        }
        for html in [
            "<p>No styles</p>", "<p style=\"font-size:12px;margin:0;border:1px solid\">", "<table border=0 cellpadding=4>",
            "<p style=\"color:inherit\">", "<p style=\"background-color: transparent\">", "<p style=\"background:none\">",
            "<a href=\"https://example.com/?color=red\">link</a>", "<p align=center width=100>", "",
        ] {
            XCTAssertFalse(HTMLMail.declaresColours(html), html)
        }
    }

    // MARK: Links that lie

    private func link(_ address: String, _ text: String) -> MailLink {
        MailLink(url: URL(string: address)!, text: text)
    }

    func testALinkThatShowsOneSiteAndLeadsToAnother() {
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.example/login", "www.bank.example")))
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.example/login", "https://www.bank.example/login")))
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://bank.example.evil.example/", "bank.example")))
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://notbank.example/", "bank.example")))
        XCTAssertTrue(HTMLMail.isDeceptive(link("http://192.0.2.7/login", "www.bank.example")))
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://bank.example@evil.example/", "Sign in")), "the real site hides behind a user name")
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://bank.example:secret@evil.example/", "Sign in")))
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.example/", "  bank.example/account  ")))
    }

    /// One more word, an arrow or a bracket beside the address must not be enough to get a
    /// link past the comparison.
    func testAnAddressAmongOtherWordsCountsToo() {
        for text in [
            "www.bank.example ›", "→ https://www.bank.example/login", "Sign in at www.bank.example now",
            "(https://bank.example)", "«bank.example»", "Go to bank.com today", "Your Bank.com account",
            "www.bank\u{200B}.example", "\u{202E}www.bank.example", "https://www.bank.example/login - click here",
            "ada@bank.com", "Write to ada@bank.com or see the site",
        ] {
            XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.example/login", text)), text)
        }
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "Sign in at www.bank.example now")), "www.bank.example")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "see evil.example or www.bank.example")), "www.bank.example",
                       "the one that is not where the link leads")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://bank.example@evil.example/", "Sign in")), "bank.example")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://bank.example\u{202E}@evil.example/", "Sign in")), "bank.example")
        XCTAssertNil(HTMLMail.pretence(of: link("https://example.com/", "Read more")))

        for text in [
            "Mr.Smith wrote this", "The end.Then more", "Version 2.0 is out. Read on", "See report.pdf and notes.txt",
            "e.g. this, i.e. that", "It costs 3.50 EUR", "Read more…", "node.js and main.swift", "Say Hello.World now",
        ] {
            XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/read", text)), text)
        }
        // One site under several names is no pretence.
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://click.shop.com/c/abc", "www.shop.com")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://shop.com/c/abc", "Visit www.shop.com today")))
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://shop.com.evil.example/", "www.shop.com")))
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.co.uk/", "www.bank.co.uk")), "two names under one ending are two sites")
    }

    func testALongHostKeepsItsEnd() {
        XCTAssertEqual(HTMLMail.shortHost("example.com"), "example.com")
        let long = "www.bank.example." + String(repeating: "a", count: 60) + ".signin.evil.example"
        let short = HTMLMail.shortHost(long)
        XCTAssertLessThanOrEqual(short.count, 48)
        XCTAssertTrue(short.hasPrefix("…"))
        XCTAssertTrue(short.hasSuffix(".signin.evil.example"), short)
        XCTAssertFalse(short.contains("bank"), "what stood in front is what a liar puts there")
        XCTAssertEqual(HTMLMail.shortHost(String(repeating: "a", count: 80) + ".example", limit: 20), "…" + String(repeating: "a", count: 11) + ".example")
    }

    func testAnHonestLinkIsLeftAlone() {
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/read", "Read more")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/other", "https://example.com/path")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://www.example.com/", "example.com")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/", "www.example.com")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://EXAMPLE.com./", "Example.COM")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://files.example/download/42", "report.pdf")), "a file's name is not a site")
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/", "")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/", "Version 2.0 is out. Read on")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("mailto:ada@example.com", "www.bank.example")), "only web addresses are compared")
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://tracking.example/c/abc", "Unsubscribe")))
    }

    /// Share notifications use a file's name as the link's text; a file is not a site,
    /// whatever its ending, unless the ending is a top-level domain too (then the list of
    /// file endings decides).
    func testAFilesNameIsNoSite() {
        for name in [
            "IMG_1234.HEIC", "slides.key", "notes.pages", "budget.numbers", "logo.svg", "photo.webp", "backup.tar.gz",
            "setup.dmg", "contract.rtf", "Scan.tiff", "Minutes.odt", "Voice.m4a", "Clip.avi", "Book.epub", "Design.sketch",
            "notes.md", "setup.zip", "clip.mov", "main.py", "Main.java", "report.pdf", "Shared with you: IMG_1234.HEIC",
            "my_site.com", "Open budget.numbers in Numbers",
        ] {
            XCTAssertFalse(HTMLMail.isDeceptive(link("https://drive.example.com/file/d/42", name)), name)
        }
        // A real ending still makes a site's name, alone or in a sentence.
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "bank.example")), "bank.example")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "claude.ai")), "claude.ai", ".ai is kept for sites")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "Pay at shop.store now")), "shop.store")
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.example/", "https://notes.md/login")), "with a scheme, any ending")
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.example/", "www.setup.zip")))
    }

    /// A mailbox in a link's text is quoted whole: the bar says what the link says.
    func testAMailboxIsQuotedWhole() {
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "support@bank.example")), "support@bank.example")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "Write to support@bank.com today")), "support@bank.com")
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://bank.example/contact", "support@bank.example")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://drive.example.com/", "photo_of@party.heic")))
    }

    /// Letters and dots drawn like others count as the ones they look like.
    func testLookAlikeDotsAndLettersAreReadAsTheyLook() {
        for text in [
            "https://www\u{2024}bank\u{2024}example/login", "www\u{2024}bank\u{2024}example", "www\u{FF0E}bank\u{FF0E}example",
            "www\u{FE52}bank\u{FE52}example", "www\u{3002}bank\u{3002}example", "www\u{FF61}bank\u{FF61}example",
            "\u{FF57}\u{FF57}\u{FF57}.\u{FF42}\u{FF41}\u{FF4E}\u{FF4B}.example",
        ] {
            XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", text)), "www.bank.example", text)
        }
        // A dotted line in front is not enough to push the address out of the check.
        let dots = String(repeating: "\u{00B7} ", count: 700) + "www.bank.example"
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", dots)), "www.bank.example")
        // Nor is a crowd of names of the site the link really opens.
        let crowd = (1...12).map { "s\($0).evil.example" }.joined(separator: " ") + " www.bank.example"
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", crowd)), "www.bank.example")
        // Nor a tail long enough to make the address one long word.
        let long = "https://www.bank.example/login?" + String(repeating: "a", count: 3000)
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", long)), "www.bank.example")
    }

    /// Dots of other scripts drawn like a full stop count as one between the letters of a
    /// name, and stay what they are anywhere else.
    func testDotsOfOtherScriptsAreReadAsTheyLook() {
        for dot in ["\u{0701}", "\u{0702}", "\u{A4F8}", "\u{A60E}", "\u{0660}", "\u{06F0}", "\u{10A50}", "\u{1D16D}"] {
            let name = "U+" + String(dot.unicodeScalars.first!.value, radix: 16, uppercase: true)
            for text in ["https://www\(dot)bank\(dot)example/login", "www\(dot)bank\(dot)example"] {
                XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", text)), "www.bank.example", name)
            }
        }
        XCTAssertEqual(HTMLMail.withPlainDots("\u{0661}\u{0660}\u{0660}"), "\u{0661}\u{0660}\u{0660}", "Arabic digits")
        XCTAssertEqual(HTMLMail.withPlainDots("谢谢。再见"), "谢谢。再见")
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/", "السعر \u{0661}\u{0660}\u{0660} ريال")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/", "欢迎访问我们的网站。")))

        // The full stop of a Japanese or Chinese sentence that ends on a Latin word, before a
        // Latin word, ends a sentence; an address written with it is still read.
        for text in ["詳しくはWeb。Shop Online", "公式Web。App", "下载App。Now更新"] {
            XCTAssertFalse(HTMLMail.isDeceptive(link("https://shop.example.jp/", text)), text)
        }
        for stop in ["\u{3002}", "\u{FF61}"] {
            for text in ["www\(stop)bank\(stop)example", "https://www\(stop)bank\(stop)example/login", "詳細www\(stop)bank\(stop)example",
                         "ログイン：https://www\(stop)bank\(stop)example", "Visit bank\(stop)com today"] {
                XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", text)), text.hasPrefix("Visit") ? "bank.com" : "www.bank.example", text)
            }
        }
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "詳細www\u{2024}bank\u{2024}example")), "www.bank.example")
        // An address written right after words with no space between them is read on its own.
        for text in ["ログイン：https://www.bank.example/login", "詳細はwww.bank.example", "→https://www.bank.example", "ログイン：https:// www.bank.example"] {
            XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", text)), "www.bank.example", text)
        }
        for text in ["詳細：https://www.example.jp/sale", "詳しくはwww.example.jpで", "awww.example.jp"] {
            XCTAssertNotEqual(HTMLMail.pretence(of: link("https://www.example.jp/sale", text)), "www.bank.example", text)
        }
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://www.example.jp/sale", "詳細：https://www.example.jp/sale")))
    }

    /// Plain words, however many, hide no site: a long honest link opens at once, and a site
    /// named after them is still found.
    func testALongTextIsReadForTheWordsThatCanNameASite() {
        let sentence = "Our winter collection is here and it is warm. "
        for count in [59, 60, 61, 70, 300] {
            let words = String(repeating: sentence, count: count)
            let long = MailLink(url: URL(string: "https://click.example.net/c")!, text: words, otherWords: words)
            XCTAssertFalse(HTMLMail.isDeceptive(long), "\(count * 10) words")
        }
        let after = String(repeating: "word ", count: 5000) + "www.bank.example"
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", after)), "www.bank.example")
        // A text longer than any link's is read as far as it goes, and is never taken for honest.
        let endless = String(repeating: "word ", count: 50_000)
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://example.com/", endless)))
        XCTAssertNil(HTMLMail.pretence(of: link("https://example.com/", endless)))
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "www.bank.example " + endless)), "www.bank.example")
    }

    /// An address that spaces pull apart on the screen is read joined up; words that only
    /// stand near a full stop or a slash are not joined into one.
    func testAnAddressPulledApartBySpacesIsReadJoined() {
        for text in ["https://www .bank .example/login", "https: //www.bank.example/login", "https:// www.bank.example",
                     "www .bank .example", "Sign in at https:// www .bank .example now"] {
            XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", text)), "www.bank.example", text)
        }
        // Pulled apart after the dots, where the address is not finished yet: read up to the
        // end of its host, where a top-level domain that exists ends it.
        for text in ["https://www. paypa1. com/login", "www. paypa1. com", "Sign in at https://www. paypa1. com/login now",
                     "https:// www. paypa1. com", "Sign in: www. paypa1. com. Then wait"] {
            XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", text)), "www.paypa1.com", text)
        }
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.example/login", "https://www. bank. example/login")))
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "Sign in at https:// www.bank.example. Then")), "www.bank.example")
        // Drawn letter by letter with a gap after each: read as the same letters written
        // together would be.
        let spaced = "https://www.paypa1.com/login".map(String.init).joined(separator: " ")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "Sign in at " + spaced)), "www.paypa1.com")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "Sign in at w w w . p a y p a 1 . c o m")), "www.paypa1.com")
        for text in ["S A L E today", "Q & A", "A / B testing", "1 2 3 go", "S U M M E R   S A L E", "N E W  A R R I V A L S"] {
            XCTAssertFalse(HTMLMail.isDeceptive(link("https://shop.example.com/", text)), text)
        }
        for text in ["Now. It is late", "Read more: / Next", "and/or .5 more", "Page 1 / 3", "Mr. Smith", "Note: .NET 8 is out",
                     "Visit www.example.com. Then sign in", "See https://www.example.com/help. Thanks", "Type www. Then the name"] {
            XCTAssertFalse(HTMLMail.isDeceptive(link("https://www.example.com/read", text)), text)
        }
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://www.example.com/", "https://www .example .com")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://www.example.com/", "https://www. example. com")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/", "Type https:// e.g. before the name")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://www.amazon.co.uk/", "Shop at www. amazon. co. uk today")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://mail.google.com/", "Open https://mail. google. com. Then sign in")))
    }

    /// Chinese, Japanese, Korean and Thai put no space between an address and the words
    /// next to it, and Hebrew writes a little word with a hyphen in front of a Latin name:
    /// those letters are no part of the address. A host whose own names are in such letters
    /// stays whole.
    func testWordsGluedToAnAddressInAnotherWritingAreNoPartOfIt() {
        for (address, text) in [
            ("https://www.example.jp/campaign", "冬のセール開催中 / 最大50%オフ。詳しくはwww.example.jpをご覧ください"),
            ("https://www.example.jp/", "公式サイトwww.example.jpへ"),
            ("https://www.example.cn/orders", "登录www.example.cn查看订单详情"),
            ("https://www.example.jp/", "詳細はhttps://www.example.jpをご確認ください"),
            ("https://www.example.jp/", "詳しくはwww.example.jp、またはお電話で"),
            ("https://www.example.jp/", "公式サイトwww.example.jp。詳しくは店頭で"),
            ("https://www.example.co.kr/", "자세한 내용은 www.example.co.kr에서 확인하세요"),
            ("https://www.example.com/", "ดูรายละเอียดที่www.example.comได้เลย"),
            ("https://shop.example.co.il/", "הזמינו עכשיו ב-shop.example.co.il"),
            ("https://www.example.co.il/", "לפרטים היכנסו ל-example.co.il"),
            ("https://shop.example.co.il/", "shop.example.co.il-ב וישכע ונימזה"),
        ] {
            XCTAssertFalse(HTMLMail.isDeceptive(link(address, text)), text)
        }
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "詳しくはwww.bank.example.comへ")), "www.bank.example.com")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "登录www.bank.example.com查看")), "www.bank.example.com")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "היכנסו ב-paypal.com")), "paypal.com")
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://evil.example/login", "www.例え.jp")), "a name in such letters is the host's own")
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://my-bank.example/", "my-bank.example")))
    }

    /// A wider gap ends a word drawn letter by letter, and "www." that ends a sentence makes
    /// no address with the word after it.
    func testAWideGapEndsAWordDrawnLetterByLetter() {
        for text in ["S H O P  A T  E X A M P L E . C O M", "V I S I T  E X A M P L E . C O M",
                     "All of it on the www. Shop now and save", "Everything on the www. Today we look back"] {
            XCTAssertFalse(HTMLMail.isDeceptive(link("https://www.example.com/", text)), text)
        }
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "h t t p s : / / w w w . b a n k . c o m")), "www.bank.com")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "https://www. bank. com/login")), "www.bank.com")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/login", "S I G N  I N  A T  B A N K . C O M")), "bank.com")
    }

    /// What the page says may not be what is drawn (writing turned round, a link that shows
    /// nothing) counts against a link, never for it.
    func testWhatMayNotBeDrawnAsReadCountsOnlyAgainstALink() {
        let url = URL(string: "https://evil.example/login")!
        let page = "https://evil.example/login"
        XCTAssertFalse(HTMLMail.isDeceptive(MailWebController.link(url, as: [page, "Read more", "Read more", 0])))
        XCTAssertFalse(HTMLMail.isDeceptive(MailWebController.link(url, as: [page, "Read more", "Read more"])))
        let turned = MailWebController.link(url, as: [page, "nigol/elpmaxe.knab.www//:sptth", "", 1])
        XCTAssertFalse(turned.isRead)
        XCTAssertTrue(HTMLMail.isDeceptive(turned))
        XCTAssertNil(HTMLMail.pretence(of: turned))
        XCTAssertEqual(HTMLMail.warning(for: turned), "This link opens evil.example. What it shows could not be checked.")
        XCTAssertEqual(HTMLMail.pretence(of: MailWebController.link(url, as: [page, "www.bank.example", "", 1])), "www.bank.example")
        XCTAssertFalse(MailWebController.link(url, as: [page, "Read more", "Read more", 1, 2]).isRead, "an answer of another shape")
    }

    /// A link that holds a great deal of text is looked through quickly: the bar is drawn
    /// again and again.
    func testAVeryLongLinkTextIsLookedThroughQuickly() {
        let evil = URL(string: "https://evil.example/login")!
        let texts = [String(repeating: "word ", count: 280_000), String(repeating: "a.b ", count: 350_000),
                     String(repeating: "a", count: 1_400_000), String(repeating: "https:/ ", count: 175_000),
                     String(repeating: "\u{0702}a ", count: 300_000)]
        for (index, text) in texts.enumerated() {
            let started = Date()
            _ = HTMLMail.warning(for: MailLink(url: evil, text: text, otherWords: text))
            let took = Date().timeIntervalSince(started)
            print("long link text \(index): \(String(format: "%.3f", took)) s")
            XCTAssertLessThan(took, 0.5, "text \(index)")
        }
    }

    /// A network address in place of a name.
    func testANetworkAddressIsASite() {
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "http://192.0.2.1/login")), "192.0.2.1")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "192.0.2.1/login")), "192.0.2.1")
        XCTAssertEqual(HTMLMail.pretence(of: link("https://evil.example/", "https://[2001:db8::1]/login")), "[2001:db8::1]")
        XCTAssertFalse(HTMLMail.isDeceptive(link("http://192.0.2.1/login", "http://192.0.2.1/login")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/notes", "1.2.0.4")), "a version, not an address")
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/notes", "Version 10.0.0.1 is out")))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://evil.example/", "http://300.0.2.1/login")), "no such address")
    }

    /// What could not be read, or not all of it, is not taken for honest.
    func testALinkWhoseTextCouldNotBeCheckedIsShownFirst() {
        let unread = MailLink(url: URL(string: "https://evil.example/login")!, text: "", isRead: false)
        XCTAssertTrue(HTMLMail.isDeceptive(unread))
        XCTAssertNil(HTMLMail.pretence(of: unread))
        XCTAssertEqual(HTMLMail.warning(for: unread), "This link opens evil.example. What it shows could not be checked.")
        XCTAssertFalse(HTMLMail.isDeceptive(MailLink(url: URL(string: "mailto:ada@example.com")!, text: "", isRead: false)))

        let wordy = Array(repeating: "e.g.", count: 650).joined(separator: " ")
        XCTAssertTrue(HTMLMail.isDeceptive(link("https://example.com/", wordy)), "more words that could name a site than are read")
        XCTAssertNil(HTMLMail.pretence(of: link("https://example.com/", wordy)))
        XCTAssertFalse(HTMLMail.isDeceptive(link("https://example.com/", Array(repeating: "e.g.", count: 600).joined(separator: " "))))

        // The other words of a link are checked on their own.
        let hidden = MailLink(url: URL(string: "https://evil.example/")!, text: "Read more", otherWords: "Read more https://www.bank.example/login")
        XCTAssertEqual(HTMLMail.pretence(of: hidden), "www.bank.example")
        XCTAssertEqual(HTMLMail.warning(for: hidden), "This link says “www.bank.example” but opens evil.example.")
        let honest = MailLink(url: URL(string: "https://example.com/")!, text: "Read more", otherWords: "Read more on example.com")
        XCTAssertFalse(HTMLMail.isDeceptive(honest))
    }

    /// The address a page spells one way and the app's side another is the same address.
    func testTheAppChecksTheClickedAddressInItsOwnSpelling() {
        let url = URL(string: "https://evil.example/login?next=%7Ba%7D")!
        let read = MailWebController.link(url, as: ["https://evil.example/login?next={a}", "https://www.bank.example/login", "x"])
        XCTAssertTrue(read.isRead)
        XCTAssertEqual(read.text, "https://www.bank.example/login")
        XCTAssertEqual(read.otherWords, "x")
        XCTAssertFalse(MailWebController.link(url, as: ["https://other.example/", "Read", "Read"]).isRead, "told of another address")
        XCTAssertFalse(MailWebController.link(url, as: nil).isRead)
        XCTAssertFalse(MailWebController.link(url, as: "https://www.bank.example/login").isRead)

        // Addresses that mix what the page keeps as it is with escapes of their own: the
        // escapes stay as they are (read as a URL, their % would be escaped once more).
        for (page, handed) in [
            ("https://click.example.net/?utm_content=hero|cta&e=ada%40example.org", "https://click.example.net/?utm_content=hero%7Ccta&e=ada%40example.org"),
            ("https://click.example.net/a%5Eb|c", "https://click.example.net/a%5Eb%7Cc"),
            ("https://click.example.net/?t={{token}}&e=ada%40example.org", "https://click.example.net/?t=%7B%7Btoken%7D%7D&e=ada%40example.org"),
            ("https://click.example.net/?a=%zz&b=%e2%82", "https://click.example.net/?a=%25zz&b=%e2%82"),
            ("https://click.example.net/a b#x#y", "https://click.example.net/a%20b#x%23y"),
            ("https://click.example.net/caff\u{00E8}", "https://click.example.net/caff%C3%A8"),
            ("https://click.example.net/a%2", "https://click.example.net/a%252"),
        ] {
            XCTAssertEqual(MailWebController.appSpelling(page), handed)
            XCTAssertTrue(MailWebController.link(URL(string: handed)!, as: [page, "Read more", "Read more"]).isRead, page)
        }
        XCTAssertEqual(MailWebController.appSpelling("mailto:ada@example.com"), "mailto:ada@example.com")
        XCTAssertEqual(MailWebController.appSpelling("no address"), "no address")
    }

    func testAHostIsShownInPlainLetters() {
        XCTAssertEqual(HTMLMail.displayHost(of: URL(string: "https://WWW.Example.COM./path?q#f")!), "www.example.com")
        XCTAssertEqual(HTMLMail.displayHost(of: URL(string: "https://example.com:8443/")!), "example.com")
        // Letters that look like others show as what they are.
        let lookalike = HTMLMail.displayHost(of: URL(string: "https://b\u{00FC}cher.example/")!)
        XCTAssertEqual(lookalike, "xn--bcher-kva.example")
        XCTAssertEqual(HTMLMail.displayHost(of: URL(string: "mailto:ada@example.com")!), "")
    }

    // MARK: Pictures that travel inside the message

    func testAContentIDIsComparedTheSameHoweverItIsSpelled() {
        XCTAssertEqual(HTMLMail.contentID("<Logo@Example.com>"), "logo@example.com")
        XCTAssertEqual(HTMLMail.contentID("logo%40example.com"), "logo@example.com")
        XCTAssertEqual(HTMLMail.contentID("  < a b >\n"), "a b")
        XCTAssertEqual(HTMLMail.contentID(""), "")
    }

    func testAPictureIsKnownByItsFirstBytesNotByWhatItClaims() {
        XCTAssertEqual(HTMLMail.imageType(of: Pictures.png), "image/png")
        XCTAssertEqual(HTMLMail.imageType(of: Pictures.jpeg), "image/jpeg")
        XCTAssertEqual(HTMLMail.imageType(of: Pictures.gif), "image/gif")
        XCTAssertEqual(HTMLMail.imageType(of: Pictures.webp), "image/webp")
        for other in [Pictures.svg, Pictures.bmp, Pictures.tiff, Data(), Data("<html>".utf8), Data([0x89, 0x50]), Data("RIFFxxxxWAVE".utf8)] {
            XCTAssertNil(HTMLMail.imageType(of: other))
        }

        let inline = [
            "logo@example.com": MIMEResource(mimeType: "text/html", data: Pictures.png),
            "vector": MIMEResource(mimeType: "image/png", data: Pictures.svg),
        ]
        let answer = HTMLMail.inlineAnswer(to: "cid:Logo%40example.com", from: inline)
        XCTAssertEqual(answer?.data, Pictures.png)
        XCTAssertEqual(answer?.headers["Content-Type"], "image/png", "what it is, not what the sender called it")
        XCTAssertEqual(answer?.headers["X-Content-Type-Options"], "nosniff")
        XCTAssertNil(HTMLMail.inlineAnswer(to: "cid:vector", from: inline), "not one of the four kinds")
        XCTAssertNil(HTMLMail.inlineAnswer(to: "cid:missing", from: inline))
        XCTAssertNil(HTMLMail.inlineAnswer(to: "cid:", from: inline))
        XCTAssertNil(HTMLMail.inlineAnswer(to: "https://example.com/logo@example.com", from: inline))
    }

    // MARK: The rules sent along

    func testThePolicyNamesTheOnlyThingsAMessageMayLoad() {
        let blocked = HTMLMail.contentSecurityPolicy(.blocked)
        let allowed = HTMLMail.contentSecurityPolicy(.allowed)
        for policy in [blocked, allowed] {
            let directives = policy.components(separatedBy: "; ")
            for wanted in ["default-src 'none'", "script-src 'none'", "script-src-elem 'none'", "script-src-attr 'none'", "connect-src 'none'",
                           "frame-src 'none'", "object-src 'none'", "font-src 'none'", "media-src 'none'", "form-action 'none'",
                           "base-uri 'none'", "style-src 'unsafe-inline'", "sandbox allow-popups"] {
                XCTAssertTrue(directives.contains(wanted), wanted)
            }
            XCTAssertFalse(policy.contains("unsafe-eval"))
            XCTAssertFalse(policy.contains("allow-scripts"))
            XCTAssertFalse(policy.contains("allow-same-origin"))
            XCTAssertFalse(policy.contains("*"))
        }
        XCTAssertTrue(blocked.components(separatedBy: "; ").contains("img-src cid: data:"))
        XCTAssertTrue(allowed.components(separatedBy: "; ").contains("img-src cid: data: https:"))
        XCTAssertFalse(allowed.contains("http:"), "never in the clear")

        let headers = HTMLMail.documentHeaders(.blocked, byteCount: 12)
        XCTAssertEqual(headers["Content-Security-Policy"], blocked)
        XCTAssertEqual(headers["Content-Type"], "text/html; charset=utf-8")
        XCTAssertEqual(headers["Referrer-Policy"], "no-referrer")
        XCTAssertEqual(headers["Content-Length"], "12")

        XCTAssertEqual(HTMLMail.documentPath(.blocked, coloured: false), "/bp")
        XCTAssertEqual(HTMLMail.documentPath(.blocked, coloured: true), "/bc")
        XCTAssertEqual(HTMLMail.documentPath(.allowed, coloured: false), "/ip")
        XCTAssertEqual(HTMLMail.documentPath(.allowed, coloured: true), "/ic")
    }

    func testTheBlockingRulesBlockEverythingFirst() throws {
        let rules = HTMLMail.blockingRules(scheme: "x-message")
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(rules.utf8)) as? [[String: Any]])
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual((list[0]["trigger"] as? [String: Any])?["url-filter"] as? String, ".*")
        XCTAssertEqual((list[0]["action"] as? [String: Any])?["type"] as? String, "block")
        for rule in list.dropFirst() {
            XCTAssertEqual((rule["action"] as? [String: Any])?["type"] as? String, "ignore-previous-rules")
            XCTAssertNotNil((rule["trigger"] as? [String: Any])?["resource-type"], "an exception names the one kind of load it is for")
        }
        // Remote pictures only for a document whose address says they are allowed, and only over https.
        let remote = try XCTUnwrap(list[3]["trigger"] as? [String: Any])
        XCTAssertEqual(remote["url-filter"] as? String, "^https://")
        XCTAssertEqual(remote["if-top-url"] as? [String], ["^x-message://[0-9a-f]+/i[a-z]$"])
        XCTAssertEqual(remote["resource-type"] as? [String], ["image"])
    }
}
