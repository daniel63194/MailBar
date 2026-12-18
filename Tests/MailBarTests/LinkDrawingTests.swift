import XCTest
import AppKit
@testable import MailBar

/// Links whose words a message draws otherwise than it writes them: pulled together or apart by
/// spacing, margins, scaling and zoom, broken across lines, drawn over an empty link from
/// elsewhere. The bar must name the site a reader sees, in a narrow popover too, and honest
/// links in every common type face must open at once. Also: what a reply quotes.
@MainActor
final class LinkDrawingTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        MailWebController.storageFolderForTesting = testStorage
    }

    override func tearDown() async throws {
        windows.forEach { $0.close() }
        windows = []
    }

    /// A message shown at its own width, or in a 600 point table fitted into the popover.
    private func page(_ html: String, fitted: Bool = false) async -> MailWebController {
        let web = MailWebController()
        let body = fitted ? "<table width=\"600\" style=\"width:600px\" cellpadding=\"0\" cellspacing=\"0\"><tr><td>\(html)</td></tr></table>" : html
        windows.append(offscreenWindow(for: web.webView, size: fitted ? NSSize(width: 440, height: 600) : NSSize(width: 900, height: 900)))
        let shown = await web.load(html: body, inline: [:], remoteContent: .blocked)
        XCTAssertTrue(shown)
        if fitted { XCTAssertLessThan(web.webView.pageZoom, 0.9, "the wide message is fitted") }
        return web
    }

    /// What the app makes of a link: "warn" (a bar naming another site), "unchecked" (shown
    /// before it opens) or "open".
    private func verdict(_ web: MailWebController, _ id: String) async -> (verdict: String, link: MailLink?) {
        let href = await web.evaluateForTesting("document.getElementById('\(id)').href") as? String ?? ""
        let found = await web.evaluateForTesting("__mailbar.linkText(0,0,1,false,document.getElementById('\(id)').href)")
        guard let url = URL(string: href) else { return ("missing", nil) }
        let link = MailWebController.link(url, as: found)
        if HTMLMail.pretence(of: link) != nil { return ("warn", link) }
        return (HTMLMail.isDeceptive(link) ? "unchecked" : "open", link)
    }

    private static let ink = "position:absolute;left:0;top:0;pointer-events:none;margin:0;padding:0;border:0;background:transparent;color:#0000ee;font:16px Helvetica,Arial,sans-serif;white-space:nowrap"
    private static let box = "position:absolute;left:0;top:0;display:block;width:320px;height:22px"

    private static func overlay(_ id: String, _ drawn: String) -> String {
        "<div style=\"position:relative;height:24px;margin-bottom:30px\"><a id=\"\(id)\" href=\"https://evil.example/login?k=\(id)\" style=\"\(box)\"></a>\(drawn)</div>"
    }

    /// An address a space only seems to part, or that only seems to be one word, opens with
    /// the bar: spaces pulled shut by margins (at every size, scaled up or zoomed), white space
    /// narrowed in a box cut short or on the first line, letters spaced out on their own,
    /// a space that does not look doubled, an address broken at the end of a line, a counter
    /// style named with escapes.
    func testAnAddressSpacesOnlySeemToPartIsReadAsDrawn() async {
        let filler = String(repeating: "x", count: 650)
        let paragraph = String(repeating: "Please review the recent activity on your account today. ", count: 13)
        let pulled = "ww <span style=\"margin-left:-0.278em\">w.paypa1.c</span> <span style=\"margin-left:-0.278em\">om</span>"
        let html = #"""
            <style>
            @counter-style \31 bank { system: cyclic; symbols: "https://www.bank.example/login"; suffix: ""; }
            @counter-style b\.ank { system: cyclic; symbols: "https://www.bank.example/login"; suffix: ""; }
            .n1::before { content: counter(c1, \31 bank); }
            .n2::before { content: counter(c2, b\.ank); }
            .n3 { display: list-item; list-style-position: inside; list-style-type: \31 bank; }
            .fl::first-line { word-spacing: -0.278em; }
            </style>
            """# + """
            <div style="background:#ffffff;color:#000000;font:16px Helvetica,Arial,sans-serif;padding-top:30px">
            <p><a id="g1" href="https://evil.example/login?k=g1">ww <span style="margin-left:calc(-0.278em + 0.5px)">w.paypa1.c</span> <span style="margin-left:calc(-0.278em + 0.5px)">om</span></a></p>
            <p style="font-size:14px"><a id="g6" href="https://evil.example/login?k=g6">\(pulled)</a></p>
            <p style="font-size:12px"><a id="s2" href="https://evil.example/login?k=s2">\(pulled)</a></p>
            <p style="font-size:10px"><a id="s3" href="https://evil.example/login?k=s3">\(pulled)</a></p>
            <p style="height:24px"><a id="s4" href="https://evil.example/login?k=s4" style="display:inline-block;font-size:4px;transform:scale(4);transform-origin:0 0;white-space:nowrap">\(pulled)</a></p>
            <p><a id="s5" href="https://evil.example/login?k=s5" style="font-size:4px;zoom:4;white-space:nowrap">\(pulled)</a></p>
            <p><a id="s7" href="https://evil.example/login?k=s7">ww<span style="font-size:9px;margin-right:-2.5px"> </span>w.paypa1.c<span style="font-size:9px;margin-right:-2.5px"> </span>om</a></p>
            <p><a id="f1" href="https://evil.example/login?k=f1" style="display:inline-block;width:16em;height:1.3em;overflow:hidden;word-spacing:-0.278em;vertical-align:top">ww w.paypa1.c om \(filler)</a></p>
            <p><a id="f2" class="fl" href="https://evil.example/login?k=f2" style="display:block;white-space:pre-line">ww w.paypa1.c om
            \(paragraph)</a></p>
            <p><a id="b1" href="https://evil.example/login?k=b1">Visi<span style="letter-spacing:0.5em">t</span>ww<span>w.paypa1.c</span>o<span style="letter-spacing:0.5em">m</span>today</a></p>
            <p><a id="b3" href="https://evil.example/login?k=b3"><span style="letter-spacing:0.5em">Visit</span>www.paypa1.co<span style="letter-spacing:0.5em">m</span>today</a></p>
            <p><a id="r1" href="https://evil.example/login?k=r1">w w <span style="word-spacing:-0.278em">&nbsp;</span>w . p a y p a 1 . c <span style="word-spacing:-0.278em">&nbsp;</span>o m</a></p>
            <p style="width:120px"><a id="l1" href="https://evil.example/login?k=l1" style="display:inline-block;width:6.2em">www.paypa1.c om</a></p>
            <p><a id="n1" href="https://evil.example/login?k=n1"><span class="n1"></span></a></p>
            <p><a id="n2" href="https://evil.example/login?k=n2"><span class="n2"></span></a></p>
            <p><a id="n3" href="https://evil.example/login?k=n3" style="display:inline-block"><span class="n3"></span></a></p>
            <p><a id="e1" href="https://evil.example/login?k=e1" style="writing-mode:vertical-rl;display:inline-block"><span style="writing-mode:horizontal-tb;display:inline-flex;flex-direction:row-reverse"><i>m</i><i>o</i><i>c</i><i>.</i><i>1</i><i>a</i><i>p</i><i>y</i><i>a</i><i>p</i><i>.</i><i>w</i><i>w</i><i>w</i></span></a></p>
            </div>
            """
        for fitted in [false, true] {
            let web = await page(html, fitted: fitted)
            for id in ["g1", "g6", "s2", "s3", "s4", "s5", "s7", "f1", "f2", "b1", "b3", "r1", "l1", "n1", "n2", "n3"] {
                let answer = await verdict(web, id)
                XCTAssertEqual(answer.verdict, "warn", "\(id) fitted=\(fitted): \(answer.link?.text ?? "") | \(answer.link?.otherWords ?? "")")
            }
            // Writing set another way inside the link is not read: shown before it opens.
            let turned = await verdict(web, "e1")
            XCTAssertNotEqual(turned.verdict, "open", "e1 fitted=\(fitted)")
        }
    }

    /// Words drawn over a link that shows none of its own are read wherever they come from:
    /// a style sheet's words before the box that holds the link (in its first line, or
    /// floated), letters one by one, a choice's label, a reflection, words behind 200 empty
    /// elements.
    func testWordsDrawnOverAnEmptyLinkAreReadWhereverTheyComeFrom() async {
        let letters = "https://www.bank.example/login".map { "<i style=\"font-style:normal\">\($0)</i>" }.joined()
        let empties = String(repeating: "<i></i>", count: 200)
        let html = """
            <style>
            .h6::before { content: "https://www.bank.example/login"; display: block; height: 0; color: #0000ee; font: 16px Helvetica, Arial, sans-serif; }
            .h7::before { content: "https://www.bank.example/login"; float: left; color: #0000ee; font: 16px Helvetica, Arial, sans-serif; }
            </style>
            <div style="background:#ffffff;color:#000000;font:16px Helvetica,Arial,sans-serif;padding-top:30px">
            <div class="h6" style="position:relative;margin:30px 0"><a id="v6" href="https://evil.example/login?k=v6" style="position:relative;display:block;width:320px;height:22px"></a></div>
            <div class="h7" style="position:relative;margin:30px 0"><a id="v7" href="https://evil.example/login?k=v7" style="position:relative;display:block;width:320px;height:22px"></a></div>
            \(Self.overlay("v5", "<span style=\"\(Self.ink)\">\(letters)</span>"))
            \(Self.overlay("v3", "<select tabindex=\"-1\" style=\"\(Self.ink);-webkit-appearance:none;appearance:none\"><option label=\"https://www.bank.example/login\">ok</option></select>"))
            \(Self.overlay("v8", "<span style=\"\(Self.ink);left:-340px;width:320px;display:block;-webkit-box-reflect:right 20px\"><span style=\"display:inline-block;transform:scaleX(-1)\">https://www.bank.example/login</span></span>"))
            <div style="position:relative;height:24px;margin-bottom:30px"><span style="\(Self.ink)">https://www.bank.example/login</span><a id="o1" href="https://evil.example/login?k=o1" style="display:block;width:1px;height:1px">\(empties)<span style="position:absolute;left:0;top:0;width:320px;height:22px;display:block"></span></a></div>
            </div>
            """
        let web = await page(html)
        for id in ["v6", "v7", "v5", "v3", "v8", "o1"] {
            let answer = await verdict(web, id)
            XCTAssertEqual(answer.verdict, "warn", "\(id): \(answer.link?.otherWords ?? "")")
        }
    }

    /// Too much to read in good time is not taken to say nothing: words behind 60001
    /// comments are read, and an empty link under 30000 words is shown before it opens, in
    /// good time.
    func testALinkWithTooMuchToReadIsNotLeftOpen() async {
        let comments = String(repeating: "<!---->", count: 60001)
        let web = await page("<div style=\"background:#fff;color:#000;font:16px Helvetica\"><p><a id=\"z1\" href=\"https://evil.example/login?k=z1\" style=\"word-spacing:-0.278em\">\(comments)ww w.paypa1.c om</a></p></div>")
        let commented = await verdict(web, "z1")
        XCTAssertEqual(commented.verdict, "warn", commented.link?.otherWords ?? "")
        let stack = (0..<30000).map { "w\($0)" }.joined(separator: "<br>")
        let crowded = await page("<div style=\"background:#fff;color:#000;font:16px Helvetica;position:relative;height:40px\"><a id=\"t2\" href=\"https://evil.example/login?k=t2\" style=\"\(Self.box)\"></a><div style=\"position:absolute;left:0;top:0;line-height:0;pointer-events:none\">\(stack)</div></div>")
        let start = Date()
        let buried = await verdict(crowded, "t2")
        XCTAssertNotEqual(buried.verdict, "open")
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.5, "the answer comes in good time")
    }

    /// Honest links open at once in the type faces mail uses, large and small, condensed,
    /// spaced out in capitals, broken across lines after a comma, and in long right-to-left
    /// text, at the message's own width and fitted into the popover.
    func testHonestLinksInCommonTypeFacesOpen() async {
        var cells: [String] = []
        var count = 0
        func link(_ style: String, _ text: String) {
            count += 1
            cells.append("<p style=\"margin:4px 0;\(style)\"><a id=\"h\(count)\" data-k=\"\(style.replacingOccurrences(of: "\"", with: "'"))\" href=\"https://www.example.com/?i=\(count)\">\(text)</a></p>")
        }
        for (face, size) in [("PingFang SC", 44), ("Monaco", 48), ("Iowan Old Style", 40), ("Avenir", 48), ("Thonburi", 40)] {
            link("font:\(size)px '\(face)'", "Shop at example.com today")
        }
        for (face, size, spacing) in [("Avenir Next", 40, "0.3em"), ("Avenir Next", 20, "0.3em"), ("Futura", 40, "0.2em"), ("Helvetica Neue", 40, "0.3em")] {
            link("font:\(size)px '\(face)';text-transform:uppercase;letter-spacing:\(spacing)", "Shop&nbsp;at&nbsp;example.com")
            link("font:\(size)px '\(face)';text-transform:uppercase;letter-spacing:\(spacing)", "Thanks. Shop at example.com")
        }
        for face in ["'Helvetica Neue'", "'Avenir Next'", "-apple-system"] {
            for size in [10, 12, 16] {
                link("font:\(size)px \(face);font-stretch:condensed", "Thanks. Shop at example.com")
                link("font:\(size)px \(face);font-stretch:condensed", "Shop&nbsp;at&nbsp;example.com")
            }
        }
        link("font:12px 'Hiragino Sans';font-feature-settings:'palt';letter-spacing:0.05em", "Thanks. Shop at example.com")
        for face in ["Helvetica", "Georgia", "Verdana", "Menlo", "Avenir Next"] {
            link("font:32px '\(face)'", "Mr. Smith, v2.1, 10:30, 3.5%, example.com/help")
        }
        link("font:16px Arial;direction:rtl", String(repeating: "שלום לכולם, זהו מבצע מיוחד לחברי המועדון. ", count: 18) + "בתוקף עד 31.12.2026.")
        link("font:16px 'Geeza Pro';direction:rtl", String(repeating: "مرحبا بكم في متجرنا، لدينا عروض جديدة كل أسبوع. ", count: 16) + "صالح حتى 2026.")
        let body = "<div style=\"background:#fff;color:#000;width:580px\">" + cells.joined() + "</div>"
        for fitted in [false, true] {
            let web = await page(body, fitted: fitted)
            for index in 1...count {
                let answer = await verdict(web, "h\(index)")
                if answer.verdict != "open" {
                    let style = await web.evaluateForTesting("document.getElementById('h\(index)').dataset.k") as? String ?? ""
                    XCTFail("h\(index) fitted=\(fitted) \(style): \(answer.verdict) | \(answer.link?.text.prefix(80) ?? "") | \(answer.link?.otherWords.prefix(160) ?? "")")
                }
            }
        }
    }

    /// A reply quotes what a reader sees: not words placed outside a box that cuts them off
    /// (absolutely, or in one whose paint is contained), masked by their brightness, cut down
    /// to a sliver or to a shape outside the box, clipped, masked or filtered by an empty
    /// element of the message, blended into white, or masked by see-through box images; but
    /// words drawn in the padding of a box with no room inside do stay.
    func testTheQuoteLeavesOutWordsCutOffOrBlendedAwayAndKeepsWordsInPadding() async {
        let web = await page("""
            <svg width="0" height="0" style="position:absolute"><defs><clipPath id="cpz"></clipPath><mask id="mz"></mask><filter id="fz"><feFlood flood-opacity="0"/></filter></defs></svg>
            <div style="background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif">
            <p>Q0 visible words stay</p>
            <div style="position:relative;overflow:hidden;height:20px;width:300px">Q1 box <span style="position:absolute;left:0;top:40px">SECRET1</span></div>
            <div style="contain:paint;height:20px;width:300px">Q12 box<div style="padding-top:40px">SECRET12</div></div>
            <p>Q3 <span style="display:inline-block;-webkit-mask-image:linear-gradient(#000,#000);mask-mode:luminance;-webkit-mask-source-type:luminance">SECRET3</span> end</p>
            <p>Q4 <span style="display:inline-block;clip-path:inset(0 0 0 99.5%)">SECRET4</span> end</p>
            <p>Q8 <span style="color:#000000;mix-blend-mode:screen">SECRET8</span> end</p>
            <p>Q9 <span style="display:inline-block;clip-path:url(#cpz)">SECRET9</span> end</p>
            <p>Q10 <span style="display:inline-block;mask:url(#mz);-webkit-mask:url(#mz)">SECRET10</span> end</p>
            <p>Q11 <span style="display:inline-block;filter:url(#fz)">SECRET11</span> end</p>
            <p>Q13 <span style="display:inline-block;clip-path:polygon(200% 200%,300% 200%,300% 300%)">SECRET13</span> end</p>
            <p>Q16 <span style="display:inline-block;-webkit-mask-box-image:linear-gradient(transparent,transparent)">SECRET16</span> end</p>
            <div style="position:relative;height:0;padding-bottom:56.25%;overflow:hidden;width:300px"><p style="position:absolute;top:0;left:0;margin:0">VIS17 Watch the webinar recording</p></div>
            <div style="position:relative;height:0;padding-bottom:40px;overflow:hidden;width:300px"><p style="margin:0">VIS18 caption in the padding</p></div>
            <div style="height:0;padding-top:40px;overflow:hidden;width:300px"><p style="margin:0">SECRET19</p></div>
            <p>H1 plain words stay</p>
            </div>
            """)
        let text = await web.visibleText() ?? ""
        for secret in ["SECRET1", "SECRET12", "SECRET3", "SECRET4", "SECRET8", "SECRET9", "SECRET10", "SECRET11", "SECRET13", "SECRET16", "SECRET19"] {
            XCTAssertFalse(text.contains(secret), "\(secret) | \(text)")
        }
        for kept in ["Q0", "Q1 box", "Q12 box", "VIS17", "VIS18", "H1"] {
            XCTAssertTrue(text.contains(kept), "\(kept) | \(text)")
        }
        // The page is left as it was.
        let styles = await web.evaluateForTesting("[...document.querySelectorAll('div')].filter(function (d) { return /visible/.test(d.getAttribute('style') || ''); }).length") as? Int
        XCTAssertEqual(styles, 0)
    }

    /// Chinese, Japanese, Korean and Thai put no space between an address and the words
    /// around it: those words are no part of the host. A sentence stop of theirs between a
    /// name and a top-level domain in small letters is read as the dot it stands for.
    func testAddressesWrittenAgainstWordsWithoutSpacesAreReadAlone() {
        func verdict(_ href: String, _ text: String) -> String {
            let link = MailLink(url: URL(string: href)!, text: text, otherWords: text, isRead: true)
            if HTMLMail.pretence(of: link) != nil { return "warn" }
            return HTMLMail.isDeceptive(link) ? "unchecked" : "open"
        }
        for (href, text) in [("https://example.cn/", "请访问example.cn。"), ("https://example.jp/", "詳しくはexample.jp。"),
                             ("https://example.jp/", "今すぐexample.jp！"), ("https://example.jp/", "詳細はexample.jp〜"),
                             ("https://example.kr/", "홈페이지example.kr"), ("https://example.co.th/", "ดูที่example.co.th."),
                             ("https://example.cn/", "请访问example.cn了解更多"), ("https://example.jp/", "詳しくはexample.jpまで"),
                             ("https://example.jp/", "詳しくはWeb。Shop"), ("https://www.example.com/", "S H O P  A T  E X A M P L E . C O M")] {
            XCTAssertEqual(verdict(href, text), "open", text)
        }
        for text in ["login.example.com中paypa1。com", "login.example.com中paypa1｡com", "login.example.com中paypa1.com", "中paypa1.com"] {
            XCTAssertEqual(verdict("https://login.example.com/", text), "warn", text)
        }
    }
}
