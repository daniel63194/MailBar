import XCTest
@testable import MailBar

final class HTMLTextTests: XCTestCase {
    private func text(_ html: String) -> String {
        HTMLText.plainText(from: html)
    }

    // MARK: Messages as mail programs write them

    /// A reply written in Outlook: Word's markup, with its style sheet, conditional comments
    /// and one paragraph per line.
    private let outlook = #"""
        <html xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:w="urn:schemas-microsoft-com:office:word" xmlns:m="http://schemas.microsoft.com/office/2004/12/omml" xmlns="http://www.w3.org/TR/REC-html40">
        <head>
        <meta http-equiv=Content-Type content="text/html; charset=utf-8">
        <meta name=Generator content="Microsoft Word 15 (filtered medium)">
        <!--[if !mso]><style>v\:* {behavior:url(#default#VML);}
        o\:* {behavior:url(#default#VML);}
        </style><![endif]-->
        <style><!--
        /* Font Definitions */
        @font-face
        	{font-family:Calibri;
        	panose-1:2 15 5 2 2 2 4 3 2 4;}
        /* Style Definitions */
        p.MsoNormal, li.MsoNormal, div.MsoNormal
        	{margin:0cm;
        	font-size:11.0pt;
        	font-family:"Calibri",sans-serif;}
        a:link, span.MsoHyperlink
        	{mso-style-priority:99;
        	color:#0563C1;
        	text-decoration:underline;}
        @page WordSection1
        	{size:612.0pt 792.0pt;
        	margin:70.85pt 2.0cm 2.0cm 2.0cm;}
        div.WordSection1
        	{page:WordSection1;}
        --></style>
        <!--[if gte mso 9]><xml>
        <o:shapedefaults v:ext="edit" spidmax="1026" />
        </xml><![endif]--><!--[if gte mso 9]><xml>
        <o:shapelayout v:ext="edit">
        <o:idmap v:ext="edit" data="1" />
        </o:shapelayout></xml><![endif]-->
        </head>
        <body lang=EN-GB link="#0563C1" vlink="#954F72" style='word-wrap:break-word'>
        <div class=WordSection1>
        <p class=MsoNormal>Hi Ada,<o:p></o:p></p>
        <p class=MsoNormal><o:p>&nbsp;</o:p></p>
        <p class=MsoNormal>The figures are attached &#8211; please check <b>table&nbsp;2</b>
        before Friday.<o:p></o:p></p>
        <p class=MsoNormal><o:p>&nbsp;</o:p></p>
        <p class=MsoNormal><span style='mso-fareast-language:EN-GB'>Kind regards,<o:p></o:p></span></p>
        <p class=MsoNormal><span style='mso-fareast-language:EN-GB'>Alan<o:p></o:p></span></p>
        <p class=MsoNormal><o:p>&nbsp;</o:p></p>
        <div style='border:none;border-top:solid #E1E1E1 1.0pt;padding:3.0pt 0cm 0cm 0cm'>
        <p class=MsoNormal><b><span lang=EN-US>From:</span></b><span lang=EN-US> Ada Lovelace &lt;ada@example.com&gt; <br>
        <b>Sent:</b> Monday, December 7, 2026 10:12 AM<br>
        <b>To:</b> Alan Turing &lt;alan@example.com&gt;<br>
        <b>Subject:</b> Figures<o:p></o:p></span></p>
        </div>
        <p class=MsoNormal><o:p>&nbsp;</o:p></p>
        <p class=MsoNormal>Could you send the figures?<o:p></o:p></p>
        </div>
        </body>
        </html>
        """#

    func testOutlookMessage() {
        XCTAssertEqual(text(outlook), """
            Hi Ada,

            The figures are attached – please check table 2 before Friday.

            Kind regards,
            Alan

            From: Ada Lovelace <ada@example.com>
            Sent: Monday, December 7, 2026 10:12 AM
            To: Alan Turing <alan@example.com>
            Subject: Figures

            Could you send the figures?
            """)
    }

    /// A reply written in Gmail, quoting a message that quotes another.
    private let gmail = #"""
        <div dir="ltr"><div>Hi Alan,</div><div><br></div><div>Tuesday works for me. See <a href="https://example.com/agenda?id=1&amp;v=2">the agenda</a>.</div><div><br></div><div>Ada</div></div><br><div class="gmail_quote gmail_quote_container"><div dir="ltr" class="gmail_attr">On Mon, Dec 7, 2026 at 10:12 AM Alan Turing &lt;<a href="mailto:alan@example.com">alan@example.com</a>&gt; wrote:<br></div><blockquote class="gmail_quote" style="margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex"><div dir="ltr"><div>Shall we meet on Tuesday?</div><div><br></div><div>Alan</div></div><br><div class="gmail_quote"><div dir="ltr" class="gmail_attr">On Sun, Dec 6, 2026 at 9:00 PM Ada Lovelace &lt;<a href="mailto:ada@example.com">ada@example.com</a>&gt; wrote:<br></div><blockquote class="gmail_quote" style="margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex"><div dir="ltr">When are you free?</div>
        </blockquote></div>
        </blockquote></div>

        """#

    func testGmailMessage() {
        XCTAssertEqual(text(gmail), """
            Hi Alan,

            Tuesday works for me. See the agenda.

            Ada

            On Mon, Dec 7, 2026 at 10:12 AM Alan Turing <alan@example.com> wrote:
            > Shall we meet on Tuesday?
            >
            > Alan
            >
            > On Sun, Dec 6, 2026 at 9:00 PM Ada Lovelace <ada@example.com> wrote:
            >> When are you free?
            """)
    }

    /// A reply written in Apple Mail.
    private let appleMail = #"""
        <html><head><meta http-equiv="content-type" content="text/html; charset=utf-8"></head><body style="overflow-wrap: break-word; -webkit-nbsp-mode: space; line-break: after-white-space;">Sounds good.<div><br></div><div>Grace<br><div><br><blockquote type="cite"><div>On 7 Dec 2026, at 10:12, Ada Lovelace &lt;ada@example.com&gt; wrote:</div><br class="Apple-interchange-newline"><div><meta charset="UTF-8"><div style="caret-color: rgb(0, 0, 0); font-family: Helvetica; font-size: 12px;">Lunch on Thursday?</div><div style="caret-color: rgb(0, 0, 0); font-family: Helvetica; font-size: 12px;"><br></div><div style="caret-color: rgb(0, 0, 0); font-family: Helvetica; font-size: 12px;">Ada</div></div></blockquote></div><br></div></body></html>
        """#

    func testAppleMailMessage() {
        XCTAssertEqual(text(appleMail), """
            Sounds good.

            Grace

            > On 7 Dec 2026, at 10:12, Ada Lovelace <ada@example.com> wrote:
            >
            > Lunch on Thursday?
            >
            > Ada
            """)
    }

    /// A newsletter: layout tables, a hidden preheader padded with invisible characters,
    /// spacer cells, a logo that is a link, a button, a tracking pixel.
    private let newsletter = #"""
        <!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
        <html xmlns="http://www.w3.org/1999/xhtml">
        <head>
        <meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />
        <title>Your weekly digest</title>
        <style type="text/css">
          body { margin:0; padding:0; }
          .preheader { display:none !important; }
          a > img { border:0; }
          @media only screen and (max-width:600px) { .col { width:100% !important; } }
        </style>
        <!--[if mso]><style>.fallback { font-family: Arial, sans-serif; }</style><![endif]-->
        </head>
        <body style="margin:0;padding:0;background-color:#f4f4f4;">
        <div class="preheader" style="display:none;font-size:1px;color:#f4f4f4;line-height:1px;max-height:0px;max-width:0px;opacity:0;overflow:hidden;mso-hide:all;">Three new stories this week&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;&nbsp;&#847;&nbsp;&#847;&nbsp;</div>
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0">
        <tr><td align="center">
        <!--[if mso]><table width="600"><tr><td><![endif]-->
        <table role="presentation" width="600" cellpadding="0" cellspacing="0" border="0" style="max-width:600px;">
        <tr><td height="24" style="font-size:0;line-height:0;">&nbsp;</td></tr>
        <tr><td style="padding:0 24px;"><a href="https://example.com/"><img src="https://example.com/logo.png" width="120" height="32" alt="Example Weekly" style="display:block;border:0;" /></a></td></tr>
        <tr><td style="padding:24px;"><h1 style="margin:0;font-size:24px;">This week&rsquo;s stories</h1>
        <p style="margin:16px 0 0 0;">Hello Ada, here is what happened &mdash; in three points:</p>
        <ul><li>Engines got <strong>faster</strong></li><li>Tables got longer</li><li>Nobody   noticed</li></ul>
        </td></tr>
        <tr><td style="padding:0 24px;">
        <table role="presentation" width="100%"><tr>
        <td width="48%" valign="top">Plan</td><td width="4%" style="font-size:0;">&nbsp;</td><td width="48%" valign="top">&euro;&nbsp;12 a month</td>
        </tr><tr>
        <td>Renews</td><td style="font-size:0;">&nbsp;</td><td>1 January 2027</td>
        </tr></table>
        </td></tr>
        <tr><td align="center" style="padding:24px;"><a href="https://example.com/read?utm_source=mail&utm_medium=email" style="background:#0a84ff;color:#ffffff;">Read online</a></td></tr>
        <tr><td style="padding:24px;font-size:12px;color:#888888;">You get this because you signed up at example.com.<br />
        <a href="https://example.com/unsubscribe">Unsubscribe</a> &middot; <a href="https://example.com/prefs">Preferences</a><br />&copy; 2026 Example Ltd</td></tr>
        </table>
        <!--[if mso]></td></tr></table><![endif]-->
        </td></tr>
        </table>
        <img src="https://example.com/open.gif?id=123" width="1" height="1" alt="" style="display:none" />
        </body>
        </html>
        """#

    func testNewsletter() {
        XCTAssertEqual(text(newsletter), """
            Example Weekly

            This week’s stories

            Hello Ada, here is what happened — in three points:

            • Engines got faster
            • Tables got longer
            • Nobody noticed
            Plan € 12 a month
            Renews 1 January 2027
            Read online
            You get this because you signed up at example.com.
            Unsubscribe · Preferences
            © 2026 Example Ltd
            """)
    }

    // MARK: What is dropped

    func testCommentsAndDoctype() {
        XCTAssertEqual(text("before<!-- SECRET -->after"), "beforeafter")
        XCTAssertEqual(text("a<!-- SECRET > still -- SECRET -->b"), "ab")
        XCTAssertEqual(text("a<!---->b<!-->c<!--->d"), "abcd")
        XCTAssertEqual(text("<!DOCTYPE html SECRET><!doctype html>x"), "x")
        XCTAssertEqual(text("a<!--[if mso]><p>SECRET</p><![endif]-->b"), "ab")
        XCTAssertEqual(text("a<!--[if !mso]><!-->shown<!--<![endif]-->b"), "ashownb")
        XCTAssertEqual(text("a<![if !mso]>shown<![endif]>b"), "ashownb")
        XCTAssertEqual(text("<?xml version=\"1.0\" encoding=\"SECRET\"?>x"), "x")
        // A comment that never ends hides the rest, as in a browser.
        XCTAssertEqual(text("shown<!-- SECRET <p>SECRET</p>"), "shown")
    }

    func testElementsWithoutText() {
        let dropped = [
            "<head><title>SECRET</title><meta name=\"x\" content=\"SECRET\"></head>",
            "<title>SECRET</title>",
            "<style>p::before { content: \"SECRET\" } a > b { color: red }</style>",
            "<style type=\"text/css\"><!-- .SECRET { } --></style>",
            "<script>var a = \"<p>SECRET</p>\"; if (a < b && c > d) { document.write('</div>SECRET') }</script>",
            "<script type=\"application/ld+json\">{\"name\": \"SECRET\"}</script>",
            "<noscript><p>SECRET</p><img alt=\"SECRET\"></noscript>",
            "<template><p>SECRET</p></template>",
            "<svg width=\"10\" height=\"10\"><title>SECRET</title><text x=\"0\" y=\"0\">SECRET</text><g><desc>SECRET</desc></g></svg>",
            "<svg/>",
            "<math><mi>SECRET</mi><mo>+</mo></math>",
            "<object data=\"x.swf\"><p>SECRET</p><param name=\"x\" value=\"SECRET\"></object>",
            "<embed src=\"x\" title=\"SECRET\">",
            "<iframe src=\"https://example.com/\">SECRET <p>SECRET</p></iframe>",
            "<img src=\"x.png\" alt=\"SECRET\" title=\"SECRET\">",
            "<input type=\"hidden\" value=\"SECRET\">",
        ]
        for html in dropped {
            XCTAssertEqual(text("<div>before</div>\(html)<div>after</div>"), "before\nafter", html)
            XCTAssertEqual(text("one \(html) two"), "one two", html)
        }
        // In capitals, and with a closing tag written carelessly.
        XCTAssertEqual(text("a<SCRIPT>SECRET</SCRIPT >b<Style>SECRET</sTYLE\n>c"), "abc")
        // Never closed: nothing after it shows, as in a browser.
        XCTAssertEqual(text("shown<style>SECRET <p>SECRET</p>"), "shown")
        XCTAssertEqual(text("shown<script>SECRET</scripty>SECRET"), "shown")
    }

    func testHeadWithoutItsEnd() {
        XCTAssertEqual(text("<html><head><title>SECRET</title><style>SECRET</style><body><p>Hello</p></body></html>"), "Hello")
        XCTAssertEqual(text("<head><meta charset=\"utf-8\"><link rel=\"x\"><title>SECRET</title><p>Hello</p>"), "Hello")
    }

    func testHiddenAttribute() {
        XCTAssertEqual(text("a<div hidden>SECRET</div>b"), "ab")
        XCTAssertEqual(text("a<span HIDDEN=\"\">SECRET</span>b<p hidden=hidden>SECRET</p>c"), "abc")
        XCTAssertEqual(text("<table><tr><td>a</td><td hidden>SECRET</td><td>b</td></tr></table>"), "a b")
        XCTAssertEqual(text("<div hidden><div>SECRET<div>SECRET</div></div><p>SECRET</p><ul><li>SECRET</ul></div>shown"), "shown")
        // Not the attribute: a value, another name, a class.
        XCTAssertEqual(text("<div title=\"hidden\" data-hidden class=\"hidden\" aria-hidden=\"true\">shown</div>"), "shown")
    }

    func testHiddenByStyle() {
        let hiding = [
            "display:none", "DISPLAY: NONE", "display : none !important", "color:red;display:none;", " display:none ; color : red",
            "visibility:hidden", "visibility: hidden;", "mso-hide:all", "MSO-HIDE: ALL",
            "font-size:0", "font-size:0px", "font-size: 0.0pt", "font-size:0em;line-height:0", "font-size:0 !important",
            "max-height:0", "max-height:0px;overflow:hidden", "max-height: 0 !important",
            "opacity:0", "opacity: 0.0", "opacity:0%",
            "display:none;font-size:1px;color:#333333;line-height:1px;max-height:0px;max-width:0px;opacity:0;overflow:hidden;",
            "display&#58;none", "display:&#110;one",
        ]
        for style in hiding {
            XCTAssertEqual(text("<p>before</p><div style=\"\(style)\">SECRET <b>SECRET</b><div>SECRET</div></div><p>after</p>"), "before\n\nafter", style)
            XCTAssertEqual(text("one <span style='\(style)'>SECRET</span> two"), "one two", style)
        }
        XCTAssertEqual(text("one <span style=display:none>SECRET</span> two"), "one two")
        XCTAssertEqual(text("one <SPAN STYLE=\"display:none\">SECRET</SPAN> two"), "one two")

        let showing = [
            "display:block", "display:inline-block", "visibility:visible", "font-size:10px", "font-size:0.8em", "font-size:100%",
            "max-height:100px", "max-height:none", "opacity:0.5", "opacity:1", "line-height:0", "height:0", "max-width:0",
            "display:none;display:block", "color:#000000", "", "background:url(x.png?display:none)", "mso-hide:none",
        ]
        for style in showing {
            XCTAssertEqual(text("one <span style=\"\(style)\">shown</span> two"), "one shown two", style)
        }
    }

    func testFontSizeZeroEndsWhereASizeIsGiven() {
        // The layout of a well-known newsletter tool: font size zero on the cells to close
        // the gaps between columns, the real size on the text.
        let html = #"""
            <div style="background:#ffffff;margin:0px auto;max-width:600px;"><table align="center" border="0" cellpadding="0" cellspacing="0" role="presentation" style="width:100%;"><tbody><tr><td style="direction:ltr;font-size:0px;padding:20px 0;text-align:center;"> <div class="mj-column-per-100" style="font-size:0px;text-align:left;direction:ltr;display:inline-block;vertical-align:top;width:100%;"><table border="0" cellpadding="0" cellspacing="0" role="presentation" width="100%"><tbody><tr><td align="center" style="font-size:0px;padding:10px 25px;"><a href="https://example.com/"><img alt="Example Shop" height="auto" src="https://example.com/logo.png" style="border:0;display:block;font-size:13px;" width="100"></a></td></tr><tr><td align="left" style="font-size:0px;padding:10px 25px;word-break:break-word;"><div style="font-family:Helvetica;font-size:13px;line-height:1;text-align:left;color:#000000;">Your order has shipped.</div></td></tr><tr><td style="font-size:0px;">SECRET<span style="font-size:inherit">SECRET</span><span style="font-size:1em">SECRET</span><span style="font-size:large">Thank you!</span></td></tr></tbody></table></div></td></tr></tbody></table></div>
            """#
        XCTAssertEqual(text(html), "Example Shop\nYour order has shipped.\nThank you!")
    }

    func testAMessageThatIsAllFontSizeZeroIsShownAnyway() {
        // The sizes are in a style sheet, which is not read: better all of it than nothing.
        let html = "<style>.t { font-size: 14px }</style><table><tr><td style=\"font-size:0\"><div class=\"t\">Your code is 123456</div></td></tr></table>"
        XCTAssertEqual(text(html), "Your code is 123456")
        XCTAssertEqual(text("<div style=\"font-size:0\"> &nbsp; </div>"), "")
    }

    // MARK: Lines

    func testLineBreaks() {
        XCTAssertEqual(text("one<br>two<br/>three<BR />four<br clear=\"all\">five</br>six"), "one\ntwo\nthree\nfour\nfive\nsix")
        // A line break at the end of a block adds nothing, as in a browser.
        XCTAssertEqual(text("<div>one<br></div><div>two</div>"), "one\ntwo")
        XCTAssertEqual(text("<div>one</div><div><br></div><div>two</div>"), "one\n\ntwo")
        XCTAssertEqual(text("<div>one<br><br></div><div>two</div>"), "one\n\ntwo")
    }

    func testBlocksStartOnANewLine() {
        let blocks = [
            "div", "section", "article", "header", "footer", "table", "tr", "ul", "ol", "blockquote", "pre",
            "address", "figure", "figcaption", "dl", "dt", "dd", "form",
        ]
        for name in blocks {
            let found = text("before<\(name)>inside</\(name)>after").components(separatedBy: "\n")
            XCTAssertEqual(found.count, 3, name)
            XCTAssertEqual(found.first, "before", name)
            XCTAssertEqual(found.last, "after", name)
            XCTAssertTrue(found.dropFirst().first?.hasSuffix("inside") == true, name)
            XCTAssertEqual(text("<\(name.uppercased())>one</\(name.uppercased())><\(name)>two</\(name)>").components(separatedBy: "\n").count, 2, name)
        }
        XCTAssertEqual(text("before<hr>after<hr/>end"), "before\nafter\nend")
        XCTAssertEqual(text("<dl><dt>Term</dt><dd>Meaning</dd><dt>Other</dt><dd>Thing</dd></dl>"), "Term\nMeaning\nOther\nThing")
        XCTAssertEqual(text("<figure><img src=\"x\" alt=\"x\"><figcaption>The caption</figcaption></figure>next"), "The caption\nnext")
        // Elements inside a line do not break it.
        XCTAssertEqual(text("a <b>b</b><i>c</i> <span>d</span><font color=red>e</font><u> f</u><em>g </em>h<sup>2</sup>"), "a bc de fg h2")
    }

    func testParagraphsAndHeadings() {
        XCTAssertEqual(text("<p>One</p><p>Two</p><p>Three</p>"), "One\n\nTwo\n\nThree")
        XCTAssertEqual(text("before<p>inside</p>after"), "before\n\ninside\n\nafter")
        XCTAssertEqual(text("<h1>Title</h1><p>Text</p><h2>Part</h2>More<h3>a</h3><h4>b</h4><h5>c</h5><h6>d</h6>"),
                       "Title\n\nText\n\nPart\n\nMore\n\na\n\nb\n\nc\n\nd")
        // One empty line, however many paragraphs are empty.
        XCTAssertEqual(text("<p>One</p><p></p><p> </p><p>\n</p><p>Two</p>"), "One\n\nTwo")
        XCTAssertEqual(text("<div><p>One</p></div><div><p>Two</p></div>"), "One\n\nTwo")
        XCTAssertEqual(text("One</p>Two"), "One\n\nTwo")
    }

    func testParagraphsWithoutSpaceAroundThemAreLines() {
        // What Outlook, and others, write for a line.
        XCTAssertEqual(text("<p class=MsoNormal>One</p><p class=\"MsoNormal\">Two</p><p class='MsoListParagraph'>Three</p>"), "One\nTwo\nThree")
        XCTAssertEqual(text("<p style=\"margin:0\">One</p><p style=\"margin: 0cm 0cm 0cm 36pt\">Two</p><p style=\"margin-top:0;margin-bottom:0px\">Three</p>"), "One\nTwo\nThree")
        XCTAssertEqual(text("<p style=\"margin:0\">One</p><p style=\"margin:0\">&nbsp;</p><p style=\"margin:0\">Two</p>"), "One\n\nTwo")
        XCTAssertEqual(text("<p style=\"margin:0 0 12px\">One</p><p style=\"margin:1em 0\">Two</p><p style=\"margin-top:0\">Three</p>"), "One\n\nTwo\n\nThree")
        // Outlook asks for the space where it wants it.
        XCTAssertEqual(text("<p class=MsoNormal style='margin-bottom:12.0pt'>One</p><p class=MsoNormal>Two</p><p class=MsoNormal>Three</p>"), "One\n\nTwo\nThree")
        // Its lists: the bullet is text, in a comment-like bracket only Word understands.
        XCTAssertEqual(
            text("<p class=MsoListParagraph style='text-indent:-18.0pt;mso-list:l0 level1 lfo1'><![if !supportLists]><span style='font-family:Symbol'><span style='mso-list:Ignore'>·<span style='font:7.0pt \"Times New Roman\"'>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; </span></span></span><![endif]>Item one<o:p></o:p></p><p class=MsoListParagraph><![if !supportLists]><span>·<span>&nbsp;&nbsp; </span></span><![endif]>Item two<o:p></o:p></p>"),
            "· Item one\n· Item two")
    }

    func testLists() {
        XCTAssertEqual(text("<ul><li>One</li><li>Two</li></ul>"), "• One\n• Two")
        XCTAssertEqual(text("Shopping:<ol>\n  <li>Milk</li>\n  <li><b>Bread</b> and butter</li>\n</ol>Done"), "Shopping:\n• Milk\n• Bread and butter\nDone")
        XCTAssertEqual(text("<ul><li>One<ul><li>Inner</li></ul></li><li>Two</li></ul>"), "• One\n• Inner\n• Two")
        XCTAssertEqual(text("<ul><li><p>One</p></li><li><div>Two</div></li></ul>"), "• One\n\n• Two")
        // Closing tags left out, and an item with nothing in it.
        XCTAssertEqual(text("<ul><li>One<li>Two<li></li><li> </ul>after"), "• One\n• Two\nafter")
    }

    func testTables() {
        XCTAssertEqual(
            text("<table><thead><tr><th>Item</th><th>Price</th></tr></thead><tbody><tr><td>Tea</td><td>3</td></tr><tr><td>Cake</td><td>4</td></tr></tbody></table>"),
            "Item Price\nTea 3\nCake 4")
        XCTAssertEqual(text("<table>\n <tr>\n  <td> Name: </td>\n  <td>\n   Ada\n  </td>\n </tr>\n</table>"), "Name: Ada")
        // Spacer cells leave no trace.
        XCTAssertEqual(text("<table><tr><td>a</td><td width=10>&nbsp;</td><td></td><td> </td><td>b</td></tr></table>"), "a b")
        // Closing tags left out.
        XCTAssertEqual(text("<table><tr><td>a<td>b<tr><td>c<td>d</table>e"), "a b\nc d\ne")
        // A table in a cell.
        XCTAssertEqual(text("<table><tr><td>a</td><td><table><tr><td>b</td><td>c</td></tr><tr><td>d</td></tr></table></td><td>e</td></tr></table>"), "a\nb c\nd\ne")
    }

    func testQuotes() {
        XCTAssertEqual(text("<blockquote>one<br>two</blockquote>three"), "> one\n> two\nthree")
        XCTAssertEqual(
            text("a<blockquote>one<br>two<blockquote>three<br><br>four</blockquote>five</blockquote>six"),
            "a\n> one\n> two\n>> three\n>>\n>> four\n> five\nsix")
        XCTAssertEqual(
            text("<p>Intro</p><blockquote type=\"cite\"><p>First</p><p>Second</p></blockquote><p>Outro</p>"),
            "Intro\n\n> First\n>\n> Second\n\nOutro")
        XCTAssertEqual(text("<blockquote><ul><li>One</li><li>Two</li></ul><pre>  code\n</pre></blockquote>"), "> • One\n> • Two\n>   code")
        // Never closed: the rest is the quote.
        XCTAssertEqual(text("a<blockquote>b<div>c</div>"), "a\n> b\n> c")
        XCTAssertEqual(text("<BLOCKQUOTE><blockquote><blockquote>deep</blockquote></blockquote></BLOCKQUOTE>"), ">>> deep")
    }

    func testPreformattedText() {
        XCTAssertEqual(
            text("<p>Code:</p><pre>\nfunc f() {\n    return  1\t// one\n}\n\n\n// end\n</pre><p>Done</p>"),
            "Code:\n\nfunc f() {\n    return  1\t// one\n}\n\n\n// end\n\nDone")
        XCTAssertEqual(text("<pre>a\r\n  b\r\rc</pre>"), "a\n  b\n\nc")
        XCTAssertEqual(text("x<pre>  a  <b>b</b>   &lt;c&gt;&nbsp;&nbsp;d   \n   e</pre>y"), "x\n  a  b   <c>  d\n   e\ny")
        XCTAssertEqual(text("<pre>one<br>  two</pre>"), "one\n  two")
        // Outside pre the same text is one line.
        XCTAssertEqual(text("<div>\nfunc f() {\n    return  1\n}\n</div>"), "func f() { return 1 }")
    }

    // MARK: Links and pictures

    func testLinks() {
        XCTAssertEqual(text("Read <a href=\"https://example.com/report?id=1&amp;x=2\">the report</a> today."), "Read the report today.")
        XCTAssertEqual(text("<a href=\"https://example.com/\">https://example.com/</a>"), "https://example.com/")
        XCTAssertEqual(text("Write to <a href=\"mailto:ada@example.com\">Ada</a>."), "Write to Ada.")
        XCTAssertEqual(text("<a name=\"top\"></a>Top <a href=\"https://example.com/SECRET\"></a>end"), "Top end")
    }

    func testPicturesInLinks() {
        XCTAssertEqual(text("<a href=\"https://example.com/\"><img src=\"logo.png\" alt=\"Example &amp; Co.\"></a>"), "Example & Co.")
        XCTAssertEqual(text("See <a href=\"x\"><IMG ALT='the  chart\n for May' SRC=y></a> now"), "See the chart for May now")
        // A link with text keeps its text only.
        XCTAssertEqual(text("<a href=\"x\"><img src=\"i.png\" alt=\"SECRET\"> Home</a>"), "Home")
        XCTAssertEqual(text("<a href=\"x\">Home <img src=\"i.png\" alt=\"SECRET\"></a>"), "Home")
        // Pictures anywhere else give nothing.
        XCTAssertEqual(text("Before <img src=\"x.png\" alt=\"SECRET\"> after"), "Before after")
        XCTAssertEqual(text("<a href=\"x\"><img src=\"x.png\"></a><a href=\"y\"><img src=\"y.png\" alt=\"\"></a>end"), "end")
        XCTAssertEqual(text("<a href=\"x\"><img alt=\"\"><img alt=\"Second\"><img alt=\"Third\"></a>"), "Second")
        XCTAssertEqual(text("<a href=\"x\"><img alt=\"One\"></a> <a href=\"y\"><img alt=\"Two\"></a>"), "One Two")
        XCTAssertEqual(text("<a href=\"x\"><img alt=\"SECRET\" style=\"display:none\"></a><a href=\"y\" hidden><img alt=\"SECRET\"></a>end"), "end")
    }

    // MARK: Character references

    func testNumericReferences() {
        XCTAssertEqual(text("&#65;&#x42;&#X43;&#0068;&#x00045;"), "ABCDE")
        XCTAssertEqual(text("&#8364;&#x20AC;&#128512;&#x1F600;"), "€€😀😀")
        // Without the semicolon.
        XCTAssertEqual(text("&#65 &#x42 &#67&#68, &#x45z &#8217s"), "A B CD, Ez ’s")
        // Code points that are none.
        XCTAssertEqual(text("a&#0;b&#xD800;c&#xDFFF;d&#x110000;e&#99999999999999999999999999;f&#xFFFFFFFFFFFFFFFFF;g"),
                       "a\u{FFFD}b\u{FFFD}c\u{FFFD}d\u{FFFD}e\u{FFFD}f\u{FFFD}g")
        XCTAssertEqual(text("&#x10FFFF;").unicodeScalars.map(\.value), [0x10FFFF])
        // Numbers from the Windows character set, as browsers read them.
        XCTAssertEqual(text("It&#146;s &#147;here&#148; &#150; &#128;5&#133;"), "It’s “here” – €5…")
        // Not references.
        XCTAssertEqual(text("&#; &#x; &#xG; &# 65; &#-1;"), "&#; &#x; &#xG; &# 65; &#-1;")
    }

    func testNamedReferences() {
        XCTAssertEqual(text("a&nbsp;b &amp; c &lt;d&gt; &quot;e&quot; &apos;f&apos;"), "a b & c <d> \"e\" 'f'")
        XCTAssertEqual(
            text("&hellip;&mdash;&ndash;&lsquo;&rsquo;&ldquo;&rdquo;&bull;&middot;&copy;&reg;&trade;&euro;&laquo;&raquo;"),
            "…—–‘’“”•·©®™€«»")
        XCTAssertEqual(text("caf&eacute; na&iuml;ve Stra&szlig;e &Aring;ngstr&ouml;m &Ccedil;a &ntilde; &Oslash; &yuml; &iexcl;&iquest;"), "café naïve Straße Ångström Ça ñ Ø ÿ ¡¿")
        XCTAssertEqual(text("&alpha;&beta;&gamma; &Omega; &pi; &Sigma;&sigmaf;"), "αβγ Ω π Σς")
        XCTAssertEqual(text("&pound;5 &yen;5 &cent;5 5&deg; &plusmn;1 &frac12; &times; &divide; &sect; &para; &micro;"), "£5 ¥5 ¢5 5° ±1 ½ × ÷ § ¶ µ")
        XCTAssertEqual(text("&larr;&rarr;&uarr;&darr;&harr; &ne; &le; &ge; &infin; &minus; &hearts; &dagger; &permil; &prime;"), "←→↑↓↔ ≠ ≤ ≥ ∞ − ♥ † ‰ ′")
        XCTAssertEqual(text("&OElig;uvre &oelig; &Scaron;&scaron; &Yuml; &circ; &tilde; &sbquo;&bdquo; &lsaquo;&rsaquo;"), "Œuvre œ Šš Ÿ ˆ ˜ ‚„ ‹›")
        // Names are told apart by their capitals.
        XCTAssertEqual(text("&Eacute;&eacute; &Prime;&prime; &Dagger;&dagger;"), "Éé ″′ ‡†")
        // Spaces by name are spaces.
        XCTAssertEqual(text("a&ensp;b&emsp;c&thinsp;d&nbsp;&nbsp;e"), "a b c d e")
    }

    func testInvisibleReferences() {
        XCTAssertEqual(text("auto&shy;matic co&#173;operate"), "automatic cooperate")
        // Joiners used as padding go; in a word that needs one it is part of the word.
        XCTAssertEqual(text("Sale&zwnj;&zwnj;&zwnj; &zwj; now&zwnj;"), "Sale now")
        XCTAssertEqual(text("Your code is 123&zwnj;456, call 555&zwj;0100 or see exam&#8204;ple.com&zwj;"), "Your code is 123456, call 5550100 or see example.com")
        XCTAssertEqual(text("&#1605;&#1740;&zwnj;&zwnj;&#1582; &#1605;&#1740;&zwnj; &#1582; &#1605;&zwnj;a"), "\u{645}\u{6CC}\u{62E} \u{645}\u{6CC} \u{62E} \u{645}a")
        XCTAssertEqual(text("&zwnj;&nbsp;&zwnj;&nbsp;&zwnj;Hello&zwj;&nbsp;&zwj;"), "Hello")
        XCTAssertEqual(text("&#1605;&#1740;&zwnj;&#1582;&#1608;&#1575;&#1607;&#1605;"), "می\u{200C}خواهم")
        XCTAssertEqual(text("&lrm;&rlm;").unicodeScalars.map(\.value), [0x200E, 0x200F])
    }

    func testReferencesWithoutSemicolon() {
        XCTAssertEqual(text("&copy 2026 &amp more &lt;b&gt &quot;x&quot"), "© 2026 & more <b> \"x\"")
        XCTAssertEqual(text("a&nbspb &pound5 &eacuteé &notit; &amp;amp;"), "a b £5 éé ¬it; &amp;")
        XCTAssertEqual(text("&AMP; &LT; &GT; &QUOT; &COPY &REG"), "& < > \" © ®")
        // The newer names need theirs.
        XCTAssertEqual(text("&hellip &mdash &euro &rsquo"), "&hellip &mdash &euro &rsquo")
    }

    func testUnknownReferencesStay() {
        XCTAssertEqual(text("AT&T, fish &chips; &unknown; &; & &&amp;& R&D &x1; &Amp; &NBSP;"), "AT&T, fish &chips; &unknown; &; & &&& R&D &x1; &Amp; &NBSP;")
        XCTAssertEqual(text("a & b &"), "a & b &")
        XCTAssertEqual(text("&"), "&")
    }

    // MARK: White space

    func testWhiteSpaceCollapses() {
        XCTAssertEqual(text("Hello,\n   world\t!\r\n"), "Hello, world !")
        XCTAssertEqual(text("<div>one\r\ntwo\rthree\nfour\u{0C}five</div>"), "one two three four five")
        XCTAssertEqual(text("a&nbsp;&nbsp; &nbsp;b\u{A0}\u{A0}c &#160; d &#xA0;e"), "a b c d e")
        XCTAssertFalse(text("a&nbsp;b\u{A0}c<pre>d&nbsp;e</pre>").contains("\u{A0}"))
        XCTAssertEqual(text("a\u{2003}b\u{2009}\u{2009}c\u{3000}d\u{2028}e\u{202F}f"), "a b c d e f")
        XCTAssertEqual(text("one<b> two</b> <i> three </i> <u>four</u>"), "one two three four")
        XCTAssertEqual(text("a<span> </span>b<span>\n</span>c"), "a b c")
    }

    func testLinesAreTrimmed() {
        XCTAssertEqual(text("<div>  one  </div><div>&nbsp;two&nbsp;</div><div>\n\tthree\n</div>"), "one\ntwo\nthree")
        XCTAssertEqual(text("one <br> two&nbsp;<br>&nbsp;three"), "one\ntwo\nthree")
        XCTAssertEqual(text("<blockquote>  one  <br>  two  </blockquote>"), "> one\n> two")
        XCTAssertEqual(text("<ul><li>  one  </li></ul>"), "• one")
    }

    func testNeverMoreThanOneEmptyLine() {
        XCTAssertEqual(text("a<br><br><br><br><br>b"), "a\n\nb")
        XCTAssertEqual(text("a<br>\n<br>\n\n<br>&nbsp;<br> <br>b"), "a\n\nb")
        XCTAssertEqual(text("<p>a</p><br><br><p></p><div><br></div><p>b</p>"), "a\n\nb")
        XCTAssertEqual(text("<blockquote>a<br><br><br><br>b</blockquote>"), "> a\n>\n> b")
        XCTAssertEqual(text("<div>a</div><div>&nbsp;</div><div>&nbsp;</div><div>&nbsp;</div><div>b</div>"), "a\n\nb")
        XCTAssertFalse(text(newsletter + outlook + gmail + appleMail).contains("\n\n\n"))
    }

    func testResultIsTrimmed() {
        XCTAssertEqual(text("<br><br><p> a </p><br><br>"), "a")
        XCTAssertEqual(text("\n\n  <div><br></div><p></p>&nbsp;<div>a</div><p>&nbsp;</p><div><br></div>\n\n"), "a")
        XCTAssertEqual(text("<blockquote><br><p>a</p><br></blockquote><br>"), "> a")
        XCTAssertEqual(text("   "), "")
        XCTAssertEqual(text("<p></p><br><div>&nbsp;</div>"), "")
        XCTAssertEqual(text(""), "")
    }

    func testInvisibleCharactersAreRemoved() {
        XCTAssertEqual(text("S\u{200B}a\u{2060}l\u{FEFF}e\u{AD}s\u{34F}!"), "Sales!")
        XCTAssertEqual(text("\u{FEFF}<p>\u{200B}Hello\u{200B} \u{200B}there\u{200C}\u{200C}\u{200D}</p>"), "Hello there")
        XCTAssertEqual(text("&#8203;&#x200C;&#8205;&#8288;&#65279;&#173;&#847;x&#8203;"), "x")
        XCTAssertEqual(text("<div>\u{200B}\u{200C}\u{FEFF}</div><div>a</div><div>\u{34F} \u{34F} \u{34F}</div><div>b</div>"), "a\nb")
        // Control characters are not text either.
        XCTAssertEqual(text("a\u{0}b\u{7}c\u{1B}d\u{7F}e&#1;f"), "abcdef")
        for padding in ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{AD}", "\u{34F}"] {
            let found = text("Preview\(padding)\(padding) \(padding)\(padding) \(padding)<pre>\(padding)code\(padding)\(padding)</pre>")
            XCTAssertEqual(found, "Preview\ncode", "U+\(String(padding.unicodeScalars.first?.value ?? 0, radix: 16))")
        }
        // An emoji made of joined parts, and a word that needs its non-joiner, stay whole.
        XCTAssertEqual(text("<p>Family: 👨‍👩‍👧 می‌خواهم</p>"), "Family: 👨‍👩‍👧 می‌خواهم")
    }

    // MARK: Tolerance

    func testUnclosedTags() {
        XCTAssertEqual(text("<div><p>one<p>two<ul><li>a<li>b</ul><b>bold"), "one\n\ntwo\n\n• a\n• b\nbold")
        XCTAssertEqual(text("<b>bold <i>both</b> italic</i> plain"), "bold both italic plain")
        XCTAssertEqual(text("</div></p></span>text</b></table></td>"), "text")
        XCTAssertEqual(text("<html><body><div><span>text"), "text")
        // What is hidden ends where a browser ends it.
        XCTAssertEqual(text("<p style=\"display:none\">SECRET<p>shown"), "shown")
        XCTAssertEqual(text("<table><tr><td style=\"display:none\">SECRET<td>shown<tr hidden><td>SECRET<tr><td>too</table>"), "shown\ntoo")
        XCTAssertEqual(text("<ul><li hidden>SECRET<li>shown</ul>"), "• shown")
        // A closing tag does not reach out of a table cell.
        XCTAssertEqual(text("<div hidden><table><tr><td>SECRET</div>SECRET</td></tr></table>SECRET</div>shown"), "shown")
        // A tag that never ends takes the rest with it, as in a browser.
        XCTAssertEqual(text("Hello <b"), "Hello")
        XCTAssertEqual(text("Hello <div class=\"x\" "), "Hello")
    }

    func testUnclosedAttributes() {
        XCTAssertEqual(text("Hello <a href=\"https://example.com>world</a> bye"), "Hello")
        XCTAssertEqual(text("Hello <a href=\"x>one</a> <a href=\"y\">two</a>"), "Hello two")
        XCTAssertEqual(text("Hello <a href='x>one</a> <a href='y'>two</a>"), "Hello two")
        XCTAssertEqual(text("<a href=>empty</a> <a href>none</a> <a =x>odd</a> <a href = \"x\" >spaced</a>"), "empty none odd spaced")
        XCTAssertEqual(text("<div style=>a</div><div style>b</div><div style=\"\">c</div><div style=\";;:;\">d</div>"), "a\nb\nc\nd")
    }

    func testALessThanSignThatIsText() {
        let plain = "if a < b and b > c then 1 <2, I <3 you <> and x<=y, 2<3"
        XCTAssertEqual(text(plain), plain)
        XCTAssertEqual(text("a <"), "a <")
        XCTAssertEqual(text("a </"), "a </")
        XCTAssertEqual(text("<<<b>bold</b>>>"), "<<bold>>")
        XCTAssertEqual(text("a</>b</ SECRET>c"), "abc")
        XCTAssertEqual(text("1 &lt; 2 &gt; 0 <b>&lt;b&gt;</b>"), "1 < 2 > 0 <b>")
    }

    func testAttributeValuesWithAGreaterThanSign() {
        XCTAssertEqual(text("<a title=\"a > b\" href='x>y'>link</a> <span data-x=\"<p>SECRET</p>\">text</span>"), "link text")
        XCTAssertEqual(text("<a href=\"x\"><img alt=\"1 > 0 <b>\" src=\"a>b\"></a>"), "1 > 0 <b>")
        XCTAssertEqual(text("<div style=\"background:url('a>b');display:none\">SECRET</div>shown"), "shown")
        XCTAssertEqual(text("<div title='it\"s > that' hidden>SECRET</div>shown"), "shown")
    }

    func testCapitalsAndNamespaces() {
        XCTAssertEqual(
            text("<P>One</P><DIV STYLE=\"DISPLAY:NONE\">SECRET</DIV>Two<BR>Three<UL><LI>Four</LI></UL><TABLE><TR><TD>a</TD><TD>b</TD></TR></TABLE><A HREF=\"x\">link</A>"),
            "One\n\nTwo\nThree\n• Four\na b\nlink")
        XCTAssertEqual(text("<p class=MsoNormal>Text<o:p></o:p></p><p class=MsoNormal>More <st1:place w:st=\"on\">London</st1:place><o:p/> text</p>"), "Text\nMore London text")
        XCTAssertEqual(text("a<v:shape style=\"display:none\"><v:textbox>SECRET</v:textbox></v:shape>b<v:rect hidden/>c"), "abc")
        XCTAssertEqual(text("<html:div>one</html:div> <x:y>and</x:y> <custom-element some.attr=1>two</custom-element>"), "one and two")
    }

    func testCDATA() {
        XCTAssertEqual(text("a<![CDATA[SECRET <b>SECRET</b> > SECRET]]>b"), "ab")
        XCTAssertEqual(text("<style><![CDATA[ p { color: red } ]]></style><script>//<![CDATA[\nvar SECRET = 1 < 2;\n//]]></script>shown"), "shown")
        // Never closed: it ends at the first ">", as it does in a browser.
        XCTAssertEqual(text("a<![CDATA[SECRET> b"), "a b")
        XCTAssertEqual(text("a<![CDATA["), "a")
    }

    func testADocumentThatIsOnlyText() {
        XCTAssertEqual(text("Just text, no markup & nothing else."), "Just text, no markup & nothing else.")
        XCTAssertEqual(text("Two lines\nof text."), "Two lines of text.")
        XCTAssertEqual(text("Ünïcödé — “text” 你好 😀"), "Ünïcödé — “text” 你好 😀")
    }

    func testOddInputDoesNotCrash() {
        let odd = [
            "<", ">", "</", "<!", "<!-", "<!--", "<!---", "<?", "<a", "<a ", "<a b", "<a b=", "<a b=\"", "<a b='", "</a", "</a ", "&", "&#", "&#x",
            "<>", "</>", "<!>", "<?>", "< >", "<a/>", "</a/>", "<a//>", "<a / >", "<a b=c/>", "<=>", "<a =>", "&;", "&#;", "&#x;", "\u{0}", "<\u{0}>",
            "<![CDATA[", "<![CDATA[]]>", "]]>", "-->", "<pre>", "</pre>", "<pre>\n", "<pre>\r", "<li>", "</li>", "<td>", "</tr>", "<a><a><a>", "</a></a>",
            "<blockquote>", "</blockquote></blockquote>", "<p", "</p", "<br", "<img", "<img alt", "<a><img alt=x", "<style>", "</style>", "<script", "<svg",
            "<head>", "</head>", "<body>", "</body>", "</html>text", "<title>", "<div hidden", "<div style=\"display:none", "\u{FFFD}", "\u{10FFFF}",
        ]
        for a in odd {
            _ = text(a)
            for b in odd {
                _ = text(a + b)
                _ = text(a + "x" + b + "y")
            }
        }
        XCTAssertEqual(text("</body></html>after"), "after")
        XCTAssertEqual(text("<body>one</body>two</html>three"), "onetwothree")
    }

    // MARK: Time

    private func megabyte(of piece: String) -> String {
        String(repeating: piece, count: 1_048_576 / piece.utf8.count + 1)
    }

    func testAMegabyteTakesWellUnderASecond() {
        let html = megabyte(of: newsletter + outlook + gmail + appleMail)
        XCTAssertGreaterThanOrEqual(html.utf8.count, 1_048_576)
        let start = Date()
        let found = text(html)
        let seconds = Date().timeIntervalSince(start)
        XCTAssertLessThan(seconds, 2, "1 MB of ordinary mail took \(seconds) s")
        XCTAssertTrue(found.hasPrefix("Example Weekly\n\nThis week’s stories"))
        XCTAssertTrue(found.hasSuffix("> Lunch on Thursday?\n>\n> Ada"))
        XCTAssertFalse(found.contains("SECRET") || found.contains("Three new stories") || found.contains("MsoNormal"))
    }

    /// A megabyte of each thing the reader could be tempted to look back or ahead for.
    func testTimeGrowsWithTheLengthOnly() {
        let shapes = [
            "<", "<<", "<a", "<a ", "<a b=", "<a b=\"", "<a b='c' ", "</", "</a", "</a>", "<a>", "<p>", "</p>", "<div>", "</div>", "<b>x</b>",
            "&", "&#", "&#x", "&#1", "&amp", "&amp;", "&zwnj;", "&nbsp;", "&unknownname;", "&aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            "<!", "<!-", "<!--", "<!-- -", "<!---->", "<![CDATA[", "<![CDATA[>", "<![CDATA[]]>", "<?", "-->", "]]>",
            "<blockquote>", "<blockquote>a<br>", "</blockquote>", "<table><tr><td>", "<td>a", "<tr>", "<li>", "<li>a", "<ul><li>", "<ul>",
            "<a href=\"x\">", "<a><img alt=\"a\">", "<pre>", "<pre>\n", "\n", "\r\n", " ", "<br>", "<p>a</p>", "<h1>", "<hr>",
            "<script>", "<script></script>", "</script>", "<style>a", "<title>", "<svg>", "<svg><svg/>", "<head>", "<head><div>", "<object>",
            "<span hidden>", "<div style=\"display:none\">", "<td style=\"font-size:0\">a", "<p style=\"margin:0;margin:0;margin:0\">a",
            "<div style=\"font-size:0\"><div style=\"font-size:12px\">", "<o:p>", "<o:p/>", "<x:y z=1>a</q:r>", "\u{200D}", "a\u{200D}", "\u{A0}", "é", "😀",
            "<div><table><tr><td></div>", "<p><table><tr><td><p>", "<a><table><td><a>", "<li><ul>", "</li>", "</td>", "</table>",
        ]
        var slowest = (shape: "", seconds: 0.0)
        for shape in shapes {
            let html = megabyte(of: shape)
            let start = Date()
            _ = text(html)
            let seconds = Date().timeIntervalSince(start)
            if seconds > slowest.seconds { slowest = (shape, seconds) }
            XCTAssertLessThan(seconds, 2, "1 MB of \(shape.debugDescription) took \(seconds) s")
        }
        // Element names that are all different.
        var names = ""
        var number = 0
        while names.utf8.count < 1_048_576 {
            names += "<t\(number)>a</u\(number)>"
            number += 1
        }
        let start = Date()
        _ = text(names)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2, "1 MB of different element names")
        XCTAssertLessThan(slowest.seconds, 2, slowest.shape)
    }

    func testDeepNestingStaysSmall() {
        // Thousands of quotes inside each other must not make every line thousands long.
        let html = String(repeating: "<blockquote>", count: 20_000) + String(repeating: "line<br>", count: 20_000)
        let start = Date()
        let found = text(html)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertLessThan(found.utf8.count, 2_000_000)
        XCTAssertTrue(found.hasPrefix(">>>>>>>>>>"))
        XCTAssertEqual(found.components(separatedBy: "\n").count, 20_000)
    }

    // MARK: Fuzz

    private static let fuzzPieces = [
        "<", ">", "</", "/>", "<!--", "-->", "<!", "<![CDATA[", "]]>", "<?", "=", "\"", "'", "&", "&#", "&#x", ";", " ", "\n", "\r\n", "\t",
        "<p>", "</p>", "<div>", "</div>", "<br>", "<span>", "</span>", "<b>", "</b>", "<a href=\"https://example.com/?a=1&b=2\">", "</a>",
        "<img src=\"x\" alt=\"picture\">", "<img alt='", "<ul>", "<ol>", "<li>", "</li>", "</ul>", "<table>", "<tr>", "<td>", "<th>", "</td>", "</tr>", "</table>",
        "<blockquote>", "</blockquote>", "<h1>", "</h1>", "<hr>", "<head>", "</head>", "<body>", "</body>", "<html>", "</html>",
        "<style>", "</style>", "<script>", "</script>", "<title>", "</title>", "<svg>", "</svg>", "<template>", "<object>", "<iframe>", "</iframe>",
        "<div hidden>", "<div style=\"display:none\">", "<td style=\"font-size:0\">", "<span style='font-size:12px'>", "<p class=MsoNormal>", "<o:p>", "</o:p>", "<o:p/>",
        " style=\"", " hidden", " alt=", "&amp;", "&nbsp;", "&zwnj;", "&#8217;", "&#x1F600;", "&#0;", "&copy", "&bogus;", "&#99999999;",
        "word", "Hello", "two words", "é", "你好", "😀", "👨‍👩‍👧", "\u{A0}", "\u{200B}", "\u{200D}", "\u{FEFF}", "\u{AD}", "\u{34F}", "\u{0}", "\u{2028}", "1 < 2",
    ]

    private func random(_ pieces: [String], upTo count: Int, using generator: inout SeededGenerator) -> String {
        var html = ""
        for _ in 0..<Int.random(in: 0...count, using: &generator) {
            html += pieces[Int.random(in: 0..<pieces.count, using: &generator)]
        }
        return html
    }

    /// What must hold for the text of any input without preformatted parts.
    private func check(_ found: String, from html: String, file: StaticString = #filePath, line: UInt = #line) {
        let scalars = found.unicodeScalars
        let unwanted: Set<UInt32> = [0x0D, 0xA0, 0x200B, 0x2060, 0xFEFF, 0xAD, 0x34F, 0x00, 0x09, 0x2028]
        let description = html.debugDescription
        XCTAssertFalse(scalars.contains { unwanted.contains($0.value) }, description, file: file, line: line)
        XCTAssertFalse(found.contains("\n\n\n"), description, file: file, line: line)
        XCTAssertFalse(found.contains("  "), description, file: file, line: line)
        XCTAssertEqual(found, found.trimmingCharacters(in: .whitespacesAndNewlines), description, file: file, line: line)
        for part in found.split(separator: "\n", omittingEmptySubsequences: false) {
            XCTAssertFalse(part.hasPrefix(" ") || part.hasSuffix(" "), description, file: file, line: line)
        }
    }

    func testFuzzOfRandomMarkup() {
        var generator = SeededGenerator(seed: 0xC0FFEE)
        let start = Date()
        for _ in 0..<4000 {
            let html = random(Self.fuzzPieces, upTo: 60, using: &generator)
            check(text(html), from: html)
        }
        // With pre in the mix only the weaker promises hold: it returns, without invisible characters.
        let withPre = Self.fuzzPieces + ["<pre>", "</pre>", "<pre>\n", "  ", "\n\n\n"]
        for _ in 0..<2000 {
            let html = random(withPre, upTo: 60, using: &generator)
            let found = text(html)
            XCTAssertFalse(found.unicodeScalars.contains { [0x0D, 0xA0, 0x200B, 0xFEFF, 0xAD, 0x00].contains($0.value) }, html.debugDescription)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
    }

    func testFuzzOfMutatedMessages() {
        var generator = SeededGenerator(seed: 0xDEC0DE)
        let originals = [newsletter, outlook, gmail, appleMail].map { Array($0.utf8) }
        let insertions = ["<", ">", "\"", "'", "&", "<!--", "-->", "</div>", "<td>", "</table>", "<blockquote>", "<pre>", "<script>", " hidden ", "=", "/", "\u{0}"].map { Array($0.utf8) }
        let start = Date()
        for round in 0..<1500 {
            var bytes = originals[round % originals.count]
            for _ in 0..<Int.random(in: 1...12, using: &generator) {
                let position = Int.random(in: 0..<bytes.count, using: &generator)
                switch Int.random(in: 0..<5, using: &generator) {
                case 0:
                    // Something is lost.
                    bytes.removeSubrange(position..<min(bytes.count, position + Int.random(in: 1...40, using: &generator)))
                case 1:
                    // Something is there twice.
                    let end = min(bytes.count, position + Int.random(in: 1...200, using: &generator))
                    bytes.insert(contentsOf: Array(bytes[position..<end]), at: position)
                case 2:
                    bytes.insert(contentsOf: insertions[Int.random(in: 0..<insertions.count, using: &generator)], at: position)
                case 3:
                    // The message stops in the middle.
                    if round % 7 == 0 { bytes.removeSubrange(position...) }
                default:
                    bytes[position] = UInt8.random(in: 0...255, using: &generator)
                }
                if bytes.isEmpty { bytes = [0x3C] }
            }
            let html = String(decoding: bytes, as: UTF8.self)
            let found = text(html)
            XCTAssertFalse(found.unicodeScalars.contains { [0x0D, 0xA0, 0x200B, 0xFEFF, 0xAD, 0x00].contains($0.value) }, "round \(round)")
            XCTAssertEqual(found, found.trimmingCharacters(in: .whitespacesAndNewlines), "round \(round)")
            XCTAssertLessThanOrEqual(found.utf8.count, 40 * html.utf8.count + 100, "round \(round)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 30)
    }

    // MARK: With the rest of the app

    func testTheTextIsFitToBeQuoted() {
        let quote = ReplyPlanner.quote(text(gmail), attribution: "On 7 Dec 2026, Ada wrote:")
        XCTAssertTrue(quote.hasPrefix("On 7 Dec 2026, Ada wrote:\n\n> Hi Alan,\n>\n> Tuesday works for me. See the agenda.\n"))
        XCTAssertTrue(quote.hasSuffix("\n>> Shall we meet on Tuesday?\n>>\n>> Alan\n>>\n>> On Sun, Dec 6, 2026 at 9:00 PM Ada Lovelace <ada@example.com> wrote:\n>>> When are you free?"))
        // Mail turns non-breaking spaces into ordinary ones; the text must not hold any.
        XCTAssertFalse((text(outlook) + text(newsletter)).contains("\u{A0}"))
    }
}
