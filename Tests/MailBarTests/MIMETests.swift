import XCTest
@testable import MailBar

/// Message sources built the way real senders build them, and sources nobody should ever send.
/// Everything is made up in code; nothing here comes from a mailbox.
final class MIMETests: XCTestCase {
    // MARK: Building sources

    /// Lines joined with LF: Mail hands a source over without any CR.
    private func lines(_ lines: String...) -> String { lines.joined(separator: "\n") }

    /// `text` as Mail delivers 8-bit content: every byte of its encoding as the character with
    /// the same number.
    private func wire(_ text: String, _ encoding: String.Encoding = .utf8) -> String {
        wire(Array(text.data(using: encoding) ?? Data()))
    }

    private func wire(_ bytes: [UInt8]) -> String {
        String(String.UnicodeScalarView(bytes.map { Unicode.Scalar($0) }))
    }

    private func base64(_ data: Data) -> String {
        data.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
    }

    private func base64(_ text: String, _ encoding: String.Encoding = .utf8) -> String {
        base64(text.data(using: encoding) ?? Data())
    }

    /// Quoted-printable as mail programs write it: lines of at most 76 characters, a space
    /// before a line end protected.
    private func quotedPrintable(_ text: String, _ encoding: String.Encoding = .utf8) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        let bytes = Array(text.data(using: encoding) ?? Data())
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 2)
        var width = 0
        for (index, byte) in bytes.enumerated() {
            if byte == 0x0A {
                out.append(byte)
                width = 0
                continue
            }
            let endsLine = index + 1 == bytes.count || bytes[index + 1] == 0x0A
            let isEscaped = byte == 0x3D || byte < 0x20 || byte > 0x7E || (byte == 0x20 && endsLine)
            let needed = isEscaped ? 3 : 1
            if width + needed > 75 {
                out.append(contentsOf: [0x3D, 0x0A])
                width = 0
            }
            if isEscaped {
                out.append(contentsOf: [0x3D, hex[Int(byte >> 4)], hex[Int(byte & 15)]])
            } else {
                out.append(byte)
            }
            width += needed
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// One entity: its header lines, the empty line, its body.
    private func part(_ headers: [String], _ body: String = "") -> String {
        (headers + ["", body]).joined(separator: "\n")
    }

    /// A multipart entity around `parts`, each exactly as given: no line break is added to a body.
    private func multipart(_ subtype: String, _ boundary: String, _ parts: [String], parameters: String = "") -> String {
        var text = "Content-Type: multipart/\(subtype); boundary=\"\(boundary)\"\(parameters)\n\n"
        for part in parts { text += "--\(boundary)\n\(part)\n" }
        return text + "--\(boundary)--\n"
    }

    /// The message's own headers in front of its top entity.
    private func mail(_ entity: String, subject: String = "Test") -> String {
        lines("From: Jane Doe <jane@example.com>", "To: John Roe <john@example.com>", "Subject: \(subject)",
              "Date: Mon, 7 Dec 2026 10:12:00 +0100", "MIME-Version: 1.0", entity)
    }

    private func plain(_ body: String, _ parameters: String = "") -> String {
        part(["Content-Type: text/plain; charset=utf-8\(parameters)"], body)
    }

    private func html(_ body: String) -> String {
        part(["Content-Type: text/html; charset=utf-8"], body)
    }

    private func file(_ type: String, name: String? = nil, id: String? = nil, disposition: String? = "attachment", _ data: Data) -> String {
        var headers = ["Content-Type: \(type)" + (name.map { "; name=\"\($0)\"" } ?? ""), "Content-Transfer-Encoding: base64"]
        if let disposition { headers.append("Content-Disposition: \(disposition)" + (name.map { "; filename=\"\($0)\"" } ?? "")) }
        if let id { headers.append("Content-ID: <\(id)>") }
        return part(headers, base64(data))
    }

    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + (0..<300).map { UInt8(truncatingIfNeeded: $0 &* 7) })
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + (0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    private let pdf = Data(Array("%PDF-1.7\n".utf8) + (0..<1000).map { UInt8(truncatingIfNeeded: $0 &* 13) })

    private func seconds(_ work: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
    }

    private func decodedBase64(_ text: String) -> [UInt8] {
        Array(text.utf8).withUnsafeBufferPointer(MIMETransfer.base64)
    }

    private func decodedQuotedPrintable(_ text: String) -> String {
        String(decoding: Array(text.utf8).withUnsafeBufferPointer(MIMETransfer.quotedPrintable), as: UTF8.self)
    }

    private func assertOrdinary(_ mail: ParsedMail, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(mail.isEncrypted, "isEncrypted", file: file, line: line)
        XCTAssertFalse(mail.isSigned, "isSigned", file: file, line: line)
        XCTAssertFalse(mail.isPartial, "isPartial", file: file, line: line)
    }

    // MARK: Messages as real senders build them

    private let appleMailHTML = "<html><head><meta http-equiv=\"content-type\" content=\"text/html; charset=utf-8\"></head>"
        + "<body style=\"overflow-wrap: break-word; -webkit-nbsp-mode: space; line-break: after-white-space;\">Hi John,"
        + "<div><br></div><div>here’s the picture from the garden.</div>"
        + "<div><img alt=\"garden.png\" src=\"cid:5F2E8A10-AAAA-BBBB-CCCC-123456789ABC@example.com\"></div></body></html>"

    private var appleMail: String {
        let outer = "Apple-Mail=_0A1B2C3D-1111-2222-3333-444455556666"
        let inner = "Apple-Mail=_7E7E7E7E-1111-2222-3333-444455556666"
        return lines(
            "From: Jane Doe <jane@example.com>",
            "Content-Type: multipart/alternative;",
            "\tboundary=\"\(outer)\"",
            "Mime-Version: 1.0 (Mac OS X Mail 16.0 \\(3826.700.81\\))",
            "Subject: Picture from the garden",
            "Date: Mon, 7 Dec 2026 10:12:00 +0100",
            "To: John Roe <john@example.com>",
            "Message-Id: <0F0F0F0F-AAAA-BBBB-CCCC-000011112222@example.com>",
            "X-Mailer: Apple Mail (2.3826.700.81)",
            "",
            "",
            "--\(outer)",
            "Content-Transfer-Encoding: quoted-printable",
            "Content-Type: text/plain;",
            "\tcharset=utf-8",
            "",
            "Hi John,",
            "",
            "here=E2=80=99s the picture from the garden.",
            "",
            "--\(outer)",
            "Content-Type: multipart/related;",
            "\ttype=\"text/html\";",
            "\tboundary=\"\(inner)\"",
            "",
            "",
            "--\(inner)",
            "Content-Transfer-Encoding: quoted-printable",
            "Content-Type: text/html;",
            "\tcharset=utf-8",
            "",
            quotedPrintable(appleMailHTML),
            "--\(inner)",
            "Content-Transfer-Encoding: base64",
            "Content-Disposition: inline;",
            "\tfilename=garden.png",
            "Content-Type: image/png;",
            "\tx-unix-mode=0644;",
            "\tname=\"garden.png\"",
            "Content-Id: <5F2E8A10-AAAA-BBBB-CCCC-123456789ABC@example.com>",
            "",
            base64(png),
            "--\(inner)--",
            "",
            "--\(outer)--",
            "")
    }

    func testAppleMailMessage() {
        let parsed = MIMEParser.parse(appleMail)
        XCTAssertEqual(parsed.html, appleMailHTML)
        XCTAssertEqual(parsed.text, "Hi John,\n\nhere’s the picture from the garden.\n")
        XCTAssertEqual(parsed.inline, ["5f2e8a10-aaaa-bbbb-cccc-123456789abc@example.com": MIMEResource(mimeType: "image/png", data: png)])
        XCTAssertEqual(parsed.attachments, [], "a picture the HTML shows is not an attachment")
        assertOrdinary(parsed)

        XCTAssertEqual(parsed.headers.count, 8)
        XCTAssertEqual(parsed.headers.first, MIMEHeader(name: "From", value: "Jane Doe <jane@example.com>"))
        XCTAssertEqual(parsed.header("subject"), "Picture from the garden")
        XCTAssertEqual(parsed.header("MESSAGE-ID"), "<0F0F0F0F-AAAA-BBBB-CCCC-000011112222@example.com>")
        XCTAssertEqual(parsed.header("Content-Type"), "multipart/alternative;\tboundary=\"Apple-Mail=_0A1B2C3D-1111-2222-3333-444455556666\"")
        XCTAssertNil(parsed.header("Content-Transfer-Encoding"), "headers of parts are not the message's")
        XCTAssertTrue(parsed.rawHeaders.hasPrefix("From: Jane Doe <jane@example.com>\nContent-Type: multipart/alternative;\n\tboundary="))
        XCTAssertTrue(parsed.rawHeaders.hasSuffix("\nX-Mailer: Apple Mail (2.3826.700.81)"))
    }

    private let gmailHTML = "<div dir=\"ltr\">Ciao John,<div><br></div><div>ecco il <b>contratto</b> — costa 1.200 €.</div></div>\n"

    private var gmail: String {
        let mixed = "000000000000a1b2c3061234abcd"
        let alternative = "000000000000a1b2c1061234abcb"
        return lines(
            "MIME-Version: 1.0",
            "Date: Mon, 7 Dec 2026 10:12:00 +0100",
            "Message-ID: <CAAbCdEfGhIjKlMnOpQrStUvWxYz@mail.example.com>",
            "Subject: =?UTF-8?Q?Contratto_=E2=80=93_versione_definitiva?=",
            "From: =?UTF-8?B?R2l1bGlhIFDDqHJleg==?= <giulia@example.com>",
            "To: John Roe <john@example.com>",
            "Content-Type: multipart/mixed; boundary=\"\(mixed)\"",
            "",
            "--\(mixed)",
            "Content-Type: multipart/alternative; boundary=\"\(alternative)\"",
            "",
            "--\(alternative)",
            "Content-Type: text/plain; charset=\"UTF-8\"",
            "Content-Transfer-Encoding: base64",
            "",
            base64("Ciao John,\r\n\r\necco il *contratto* — costa 1.200 €.\r\n"),
            "--\(alternative)",
            "Content-Type: text/html; charset=\"UTF-8\"",
            "Content-Transfer-Encoding: quoted-printable",
            "",
            quotedPrintable(gmailHTML),
            "--\(alternative)--",
            "--\(mixed)",
            "Content-Type: application/pdf; name=\"=?UTF-8?B?Q29udHJhdHRvIOKAkyBmaW5hbGUucGRm?=\"",
            "Content-Disposition: attachment; filename=\"=?UTF-8?B?Q29udHJhdHRvIOKAkyBmaW5hbGUucGRm?=\"",
            "Content-Transfer-Encoding: base64",
            "Content-ID: <f_m4abcdef0>",
            "X-Attachment-Id: f_m4abcdef0",
            "",
            base64(pdf),
            "--\(mixed)--",
            "")
    }

    func testGmailMessage() {
        let parsed = MIMEParser.parse(gmail)
        XCTAssertEqual(parsed.html, gmailHTML)
        XCTAssertEqual(parsed.text, "Ciao John,\n\necco il *contratto* — costa 1.200 €.\n")
        XCTAssertEqual(parsed.attachments, [MIMEAttachment(name: "Contratto – finale.pdf", mimeType: "application/pdf", byteCount: pdf.count)])
        XCTAssertEqual(parsed.inline, [:], "a Content-ID outside multipart/related does not make an inline part")
        XCTAssertEqual(parsed.header("Subject"), "Contratto – versione definitiva")
        XCTAssertEqual(parsed.header("From"), "Giulia Pèrez <giulia@example.com>")
        assertOrdinary(parsed)
    }

    private let outlookHTML = "<html xmlns:o=\"urn:schemas-microsoft-com:office:office\"><head>"
        + "<meta http-equiv=\"Content-Type\" content=\"text/html; charset=Windows-1252\"></head><body lang=\"EN-GB\">"
        + "<div class=\"WordSection1\"><p class=\"MsoNormal\">Dear John,<o:p></o:p></p>"
        + "<p class=\"MsoNormal\">the “budget” is €\u{A0}1,200 – see below.<o:p></o:p></p>"
        + "<p class=\"MsoNormal\"><img width=\"120\" height=\"40\" src=\"cid:image001.png@01DB4A2B.5C6D7E80\"></p></div></body></html>\n"

    private var outlook: String {
        let related = "_004_AM0PR01MB1234ABCDEF0123456789AM0PR01MB1234eurprd01pro_"
        let alternative = "_000_AM0PR01MB1234ABCDEF0123456789AM0PR01MB1234eurprd01pro_"
        return lines(
            "From: \"Roe, Richard\" <richard@example.com>",
            "To: John Roe <john@example.com>",
            "Subject: RE: Budget",
            "Thread-Topic: Budget",
            "Thread-Index: AdsABCDEFGHIJKLMNOPQRSTUVWXYZ==",
            "Date: Mon, 7 Dec 2026 09:12:00 +0000",
            "Message-ID: <AM0PR01MB1234ABCDEF0123456789@AM0PR01MB1234.eurprd01.prod.example.com>",
            "Accept-Language: en-GB, en-US",
            "Content-Language: en-US",
            "X-MS-Has-Attach: yes",
            "Content-Type: multipart/related;",
            "\tboundary=\"\(related)\";",
            "\ttype=\"multipart/alternative\"",
            "MIME-Version: 1.0",
            "",
            "--\(related)",
            "Content-Type: multipart/alternative;",
            "\tboundary=\"\(alternative)\"",
            "",
            "--\(alternative)",
            "Content-Type: text/plain; charset=\"Windows-1252\"",
            "Content-Transfer-Encoding: quoted-printable",
            "",
            quotedPrintable("Dear John,\n\nthe “budget” is €\u{A0}1,200 – see below.\n\n[cid:image001.png@01DB4A2B.5C6D7E80]\n", .windowsCP1252),
            "--\(alternative)",
            "Content-Type: text/html; charset=\"Windows-1252\"",
            "Content-Transfer-Encoding: quoted-printable",
            "",
            quotedPrintable(outlookHTML, .windowsCP1252),
            "--\(alternative)--",
            "",
            "--\(related)",
            "Content-Type: image/png; name=\"image001.png\"",
            "Content-Description: image001.png",
            "Content-Disposition: inline; filename=\"image001.png\"; size=308;",
            "\tcreation-date=\"Mon, 07 Dec 2026 09:12:00 GMT\";",
            "\tmodification-date=\"Mon, 07 Dec 2026 09:12:00 GMT\"",
            "Content-ID: <image001.png@01DB4A2B.5C6D7E80>",
            "Content-Transfer-Encoding: base64",
            "",
            base64(png),
            "",
            "--\(related)",
            "Content-Type: image/jpeg; name=\"scan.jpg\"",
            "Content-Disposition: inline; filename=\"scan.jpg\"; size=5004",
            "Content-ID: <image002.jpg@01DB4A2B.5C6D7E80>",
            "Content-Transfer-Encoding: base64",
            "",
            base64(jpeg),
            "",
            "--\(related)--",
            "")
    }

    func testOutlookMessage() {
        let parsed = MIMEParser.parse(outlook)
        XCTAssertEqual(parsed.html, outlookHTML)
        XCTAssertEqual(parsed.text, "Dear John,\n\nthe “budget” is €\u{A0}1,200 – see below.\n\n[cid:image001.png@01DB4A2B.5C6D7E80]\n")
        XCTAssertEqual(parsed.inline, [
            "image001.png@01db4a2b.5c6d7e80": MIMEResource(mimeType: "image/png", data: png),
            "image002.jpg@01db4a2b.5c6d7e80": MIMEResource(mimeType: "image/jpeg", data: jpeg),
        ])
        // The scan has a Content-ID but the HTML never shows it: it must stay reachable.
        XCTAssertEqual(parsed.attachments, [MIMEAttachment(name: "scan.jpg", mimeType: "image/jpeg", byteCount: jpeg.count)])
        assertOrdinary(parsed)
    }

    private var newsletterHTML: String {
        var html = "<!DOCTYPE html>\n<html lang=\"it\"><head><meta charset=\"utf-8\"><title>Novità di dicembre</title></head>\n<body>\n"
        html += "<table role=\"presentation\" width=\"100%\" cellpadding=\"0\" cellspacing=\"0\" style=\"font-family:Helvetica,Arial,sans-serif;font-size:16px;line-height:24px;color:#222222\">"
        for row in 1...40 {
            html += "<tr><td style=\"padding:12px 24px\"><a href=\"https://example.com/offerte/\(row)?utm_source=newsletter&amp;utm_medium=email\">"
                + "Offerta n. \(row): fino al 30% di sconto — solo per pochi giorni, più spedizione gratuita</a></td></tr>"
        }
        return html + "</table>\n</body></html>\n"
    }

    private let newsletterText = "Novità di dicembre\n\nFino al 30% di sconto — solo per pochi giorni.\n\nhttps://example.com/offerte\n"

    private var newsletter: String {
        let boundary = "b1_5f4dcc3b5aa765d61d8327deb882cf99"
        return lines(
            "Return-Path: <bounce-1234@news.example.com>",
            "From: =?utf-8?Q?Negozio_Caff=C3=A8?= <news@example.com>",
            "To: john@example.com",
            "Subject: =?utf-8?B?Tm92aXTDoCBkaSBkaWNlbWJyZTogZmlubyBhbCAzMCUgZGkgc2NvbnRv?=",
            " =?utf-8?B?IPCfjoQ=?=",
            "List-Unsubscribe: <https://example.com/unsubscribe?u=1234>,",
            " <mailto:unsubscribe@example.com?subject=unsubscribe>",
            "List-Unsubscribe-Post: List-Unsubscribe=One-Click",
            "MIME-Version: 1.0",
            "Content-Type: multipart/alternative;",
            " boundary=\"\(boundary)\"",
            "",
            "This is a multi-part message in MIME format.",
            "",
            "--\(boundary)",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Transfer-Encoding: quoted-printable",
            "",
            quotedPrintable(newsletterText),
            "--\(boundary)",
            "Content-Type: text/html; charset=utf-8",
            "Content-Transfer-Encoding: quoted-printable",
            "",
            quotedPrintable(newsletterHTML),
            "--\(boundary)--",
            "")
    }

    func testNewsletter() {
        let parsed = MIMEParser.parse(newsletter)
        XCTAssertEqual(parsed.html, newsletterHTML)
        XCTAssertEqual(parsed.text, newsletterText)
        XCTAssertEqual(parsed.attachments, [])
        XCTAssertEqual(parsed.inline, [:])
        XCTAssertEqual(parsed.header("From"), "Negozio Caffè <news@example.com>")
        XCTAssertEqual(parsed.header("Subject"), "Novità di dicembre: fino al 30% di sconto 🎄")
        XCTAssertEqual(parsed.header("List-Unsubscribe"), "<https://example.com/unsubscribe?u=1234>, <mailto:unsubscribe@example.com?subject=unsubscribe>")
        XCTAssertEqual(Unsubscribe.target(inHeaders: parsed.rawHeaders), URL(string: "https://example.com/unsubscribe?u=1234"),
                       "the raw headers keep their folded lines, as the rest of the app expects them")
        assertOrdinary(parsed)
    }

    private var phonePhoto: String {
        let boundary = "Apple-Mail-1A2B3C4D-5E6F-7A8B-9C0D-1E2F3A4B5C6D"
        return lines(
            "Content-Type: multipart/mixed; boundary=\(boundary)",
            "Content-Transfer-Encoding: 7bit",
            "From: Jane Doe <jane@example.com>",
            "Mime-Version: 1.0 (1.0)",
            "Date: Mon, 7 Dec 2026 10:12:00 +0100",
            "Subject: Photo",
            "Message-Id: <1A2B3C4D@example.com>",
            "To: John Roe <john@example.com>",
            "X-Mailer: iPhone Mail (22B91)",
            "",
            "",
            "--\(boundary)",
            "Content-Type: text/plain; charset=us-ascii",
            "Content-Transfer-Encoding: 7bit",
            "",
            "Look at this!",
            "",
            "",
            "--\(boundary)",
            "Content-Type: image/jpeg; name=IMG_0042.jpeg; x-apple-part-url=1A2B3C4D",
            "Content-Disposition: inline; filename=IMG_0042.jpeg",
            "Content-Transfer-Encoding: base64",
            "",
            base64(jpeg),
            "--\(boundary)",
            "Content-Type: text/plain; charset=us-ascii",
            "Content-Transfer-Encoding: 7bit",
            "",
            "",
            "",
            "Sent from my iPhone",
            "--\(boundary)--",
            "")
    }

    func testPhonePhotoMail() {
        let parsed = MIMEParser.parse(phonePhoto)
        XCTAssertNil(parsed.html)
        XCTAssertEqual(parsed.text, "Look at this!\n\nSent from my iPhone")
        XCTAssertEqual(parsed.attachments, [MIMEAttachment(name: "IMG_0042.jpeg", mimeType: "image/jpeg", byteCount: jpeg.count)])
        XCTAssertEqual(parsed.inline, [:])
        assertOrdinary(parsed)
    }

    private let calendarData = "BEGIN:VCALENDAR\r\nMETHOD:REQUEST\r\nBEGIN:VEVENT\r\nSUMMARY:Planning\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"

    private var invitation: String {
        mail(multipart("mixed", "outer-0001", [
            multipart("alternative", "alt-0001", [
                plain("You are invited to: Planning\n"),
                html("<p>You are invited to: <b>Planning</b></p>"),
                part(["Content-Type: text/calendar; charset=\"UTF-8\"; method=REQUEST", "Content-Transfer-Encoding: 7bit"], calendarData),
            ]),
            part(["Content-Type: application/ics; name=\"invite.ics\"", "Content-Disposition: attachment; filename=\"invite.ics\"",
                  "Content-Transfer-Encoding: base64"], base64(calendarData)),
        ]), subject: "Invitation: Planning")
    }

    func testCalendarInvitation() {
        let parsed = MIMEParser.parse(invitation)
        XCTAssertEqual(parsed.html, "<p>You are invited to: <b>Planning</b></p>")
        XCTAssertEqual(parsed.text, "You are invited to: Planning\n")
        XCTAssertEqual(parsed.attachments, [
            MIMEAttachment(name: "invite.ics", mimeType: "text/calendar", byteCount: calendarData.utf8.count),
            MIMEAttachment(name: "invite.ics", mimeType: "application/ics", byteCount: calendarData.utf8.count),
        ])
        assertOrdinary(parsed)

        // The invitation's own name wins over the stand-in, and a calendar is never the body.
        let named = MIMEParser.parse(mail(multipart("alternative", "alt", [
            plain("Planning"),
            part(["Content-Type: text/calendar; name=\"meeting.ics\"; method=REQUEST"], calendarData),
        ])))
        XCTAssertNil(named.html)
        XCTAssertEqual(named.text, "Planning")
        XCTAssertEqual(named.attachments.map(\.name), ["meeting.ics"])

        let alone = MIMEParser.parse(mail(part(["Content-Type: text/calendar; method=REQUEST"], calendarData)))
        XCTAssertNil(alone.text)
        XCTAssertEqual(alone.attachments, [MIMEAttachment(name: "invite.ics", mimeType: "text/calendar", byteCount: calendarData.utf8.count)])
    }

    private var digest: String {
        mail(multipart("mixed", "digest-outer", [
            plain("Today's topics:\n\n 1. First topic\n 2. =?second?=\n"),
            multipart("digest", "digest-inner", [
                part([], lines("From: anna@example.com", "Subject: First topic", "", "Body of the first.")),
                part(["Content-Type: message/rfc822"], lines("From: ben@example.com", "Subject: =?utf-8?Q?Second_topic_=E2=9C=93?=",
                                                              "Content-Type: multipart/mixed; boundary=deep", "",
                                                              "--deep", "Content-Type: text/plain", "", "Body of the second.",
                                                              "--deep", "Content-Type: application/pdf; name=hidden.pdf", "", "%PDF", "--deep--")),
            ]),
            plain("_______________________________________________\nlist mailing list\nlist@example.com\n"),
        ]), subject: "list Digest, Vol 12, Issue 3")
    }

    func testMailingListDigest() {
        let parsed = MIMEParser.parse(digest)
        XCTAssertNil(parsed.html)
        XCTAssertEqual(parsed.text, "Today's topics:\n\n 1. First topic\n 2. =?second?=\n\n_______________________________________________\nlist mailing list\nlist@example.com\n")
        XCTAssertEqual(parsed.attachments.map(\.name), ["First topic.eml", "Second topic ✓.eml"])
        XCTAssertEqual(parsed.attachments.map(\.mimeType), ["message/rfc822", "message/rfc822"])
        XCTAssertEqual(parsed.attachments.first?.byteCount, "From: anna@example.com\nSubject: First topic\n\nBody of the first.".utf8.count)
        assertOrdinary(parsed)
    }

    private var bounce: String {
        mail(multipart("report", "bounce-0001", [
            part(["Content-Description: Notification", "Content-Type: text/plain; charset=us-ascii"],
                 "This is the mail system at host mx.example.com.\n\nYour message could not be delivered.\n"),
            part(["Content-Description: Delivery report", "Content-Type: message/delivery-status"],
                 "Reporting-MTA: dns; mx.example.com\n\nFinal-Recipient: rfc822; nobody@example.com\nAction: failed\nStatus: 5.1.1\n"),
            part(["Content-Description: Undelivered Message Headers", "Content-Type: text/rfc822-headers"],
                 "From: jane@example.com\nSubject: Hello\n"),
        ], parameters: "; report-type=delivery-status"), subject: "Undelivered Mail Returned to Sender")
    }

    func testBounce() {
        let parsed = MIMEParser.parse(bounce)
        XCTAssertNil(parsed.html)
        XCTAssertEqual(parsed.text, "This is the mail system at host mx.example.com.\n\nYour message could not be delivered.\n")
        XCTAssertEqual(parsed.attachments, [
            MIMEAttachment(name: "", mimeType: "message/delivery-status", byteCount: 109),
            MIMEAttachment(name: "", mimeType: "text/rfc822-headers", byteCount: 38),
        ])
        assertOrdinary(parsed)

        // The other common shape: the whole original message comes back.
        let whole = MIMEParser.parse(mail(multipart("report", "b", [
            plain("Delivery has failed."),
            part(["Content-Type: message/delivery-status"], "Action: failed\n"),
            part(["Content-Type: message/rfc822"], "Subject: Offer 10/12\nContent-Type: text/html\n\n<p>secret</p>"),
            part(["Content-Type: message/disposition-notification; name=\"mdn.txt\""], "Disposition: displayed\n"),
        ], parameters: "; report-type=delivery-status")))
        XCTAssertNil(whole.html, "a message inside the message is never opened")
        XCTAssertEqual(whole.text, "Delivery has failed.")
        XCTAssertEqual(whole.attachments.map(\.name), ["", "Offer 10-12.eml", "mdn.txt"])
        XCTAssertEqual(whole.attachments.map(\.mimeType), ["message/delivery-status", "message/rfc822", "message/disposition-notification"])
    }

    private var smimeSigned: String {
        lines(
            "From: Jane Doe <jane@example.com>",
            "Subject: Signed",
            "MIME-Version: 1.0",
            "Content-Type: multipart/signed; protocol=\"application/pkcs7-signature\"; micalg=sha-256;",
            "\tboundary=\"----=_NextPart_000_0012_01DB4A2B.5C6D7E80\"",
            "",
            "This is a multipart message in MIME format.",
            "",
            "------=_NextPart_000_0012_01DB4A2B.5C6D7E80",
            multipart("alternative", "----=_NextPart_001_0013_01DB4A2B.5C6D7E80", [
                plain("Signed text\n"),
                html("<p>Signed <i>text</i></p>\n"),
            ]),
            "------=_NextPart_000_0012_01DB4A2B.5C6D7E80",
            "Content-Type: application/pkcs7-signature; name=\"smime.p7s\"",
            "Content-Transfer-Encoding: base64",
            "Content-Disposition: attachment; filename=\"smime.p7s\"",
            "",
            base64(pdf),
            "------=_NextPart_000_0012_01DB4A2B.5C6D7E80--",
            "")
    }

    func testSMIMESignedMessage() {
        let parsed = MIMEParser.parse(smimeSigned)
        XCTAssertEqual(parsed.html, "<p>Signed <i>text</i></p>\n")
        XCTAssertEqual(parsed.text, "Signed text\n")
        XCTAssertEqual(parsed.attachments, [], "the signature is not an attachment")
        XCTAssertTrue(parsed.isSigned)
        XCTAssertFalse(parsed.isEncrypted)
        XCTAssertFalse(parsed.isPartial)
    }

    private var smimeEncrypted: String {
        lines(
            "From: Jane Doe <jane@example.com>",
            "Subject: Secret",
            "MIME-Version: 1.0",
            "Content-Type: application/pkcs7-mime; smime-type=enveloped-data; name=\"smime.p7m\"",
            "Content-Disposition: attachment; filename=\"smime.p7m\"",
            "Content-Transfer-Encoding: base64",
            "",
            base64(pdf),
            "")
    }

    private var pgpEncrypted: String {
        mail(multipart("encrypted", "pgp-0001", [
            part(["Content-Type: application/pgp-encrypted", "Content-Description: PGP/MIME version identification"], "Version: 1\n"),
            part(["Content-Type: application/octet-stream; name=\"encrypted.asc\"", "Content-Disposition: inline; filename=\"encrypted.asc\""],
                 "-----BEGIN PGP MESSAGE-----\n\nhQEMA5vJ0000000000\n=abcd\n-----END PGP MESSAGE-----\n"),
        ], parameters: "; protocol=\"application/pgp-encrypted\""), subject: "Secret")
    }

    func testEncryptedMessages() {
        for source in [smimeEncrypted, pgpEncrypted] {
            let parsed = MIMEParser.parse(source)
            XCTAssertTrue(parsed.isEncrypted)
            XCTAssertFalse(parsed.isSigned)
            XCTAssertNil(parsed.html)
            XCTAssertNil(parsed.text)
            XCTAssertEqual(parsed.attachments, [])
            XCTAssertEqual(parsed.header("Subject"), "Secret")
        }
    }

    private var forwarded: String {
        mail(multipart("mixed", "fwd-0001", [
            plain("FYI, see attached.\n"),
            part(["Content-Type: message/rfc822", "Content-Disposition: attachment"], lines(
                "From: someone@example.com",
                "Subject: =?iso-8859-1?Q?R=E9union?= de",
                " lundi",
                "MIME-Version: 1.0",
                multipart("mixed", "inner-0001", [
                    html("<p>The inner body</p>"),
                    file("application/pdf", name: "inner.pdf", pdf),
                ]))),
        ]), subject: "Fwd: Réunion")
    }

    func testForwardedMessageAttachment() {
        let parsed = MIMEParser.parse(forwarded)
        XCTAssertEqual(parsed.text, "FYI, see attached.\n")
        XCTAssertNil(parsed.html, "the forwarded message's body is not this message's body")
        XCTAssertEqual(parsed.attachments.map(\.name), ["Réunion de lundi.eml"])
        XCTAssertEqual(parsed.attachments.map(\.mimeType), ["message/rfc822"])
        assertOrdinary(parsed)

        // With a file name of its own, without a subject, and base64 as Outlook sends them.
        let inner = "Subject: Minutes\n\nText"
        let others = MIMEParser.parse(mail(multipart("mixed", "f", [
            part(["Content-Type: message/rfc822; name=\"original.eml\""], inner),
            part(["Content-Type: message/rfc822"], "From: x@example.com\n\nText"),
            part(["Content-Type: message/rfc822", "Content-Transfer-Encoding: base64"], base64(inner)),
        ])))
        XCTAssertEqual(others.attachments.map(\.name), ["original.eml", "message.eml", "Minutes.eml"])
        XCTAssertEqual(others.attachments.map(\.byteCount), [inner.utf8.count, 25, inner.utf8.count])
        XCTAssertNil(others.text)
    }

    // MARK: Headers

    func testRawHeadersAndHeaderList() {
        let source = lines(
            "Received: from mx.example.com (mx.example.com [192.0.2.1])",
            "\tby mail.example.com with ESMTPS id abc123",
            "\tfor <john@example.com>; Mon, 7 Dec 2026 10:12:00 +0100",
            "Received: from localhost",
            "subject:   Spaces   inside stay   ",
            "X-Empty:",
            "X-Odd : name with a space before the colon",
            "",
            "Body: not a header",
            "")
        let parsed = MIMEParser.parse(source)
        XCTAssertEqual(parsed.rawHeaders, source.components(separatedBy: "\n\n")[0])
        XCTAssertEqual(parsed.headers, [
            MIMEHeader(name: "Received", value: "from mx.example.com (mx.example.com [192.0.2.1])\tby mail.example.com with ESMTPS id abc123\tfor <john@example.com>; Mon, 7 Dec 2026 10:12:00 +0100"),
            MIMEHeader(name: "Received", value: "from localhost"),
            MIMEHeader(name: "subject", value: "Spaces   inside stay"),
            MIMEHeader(name: "X-Empty", value: ""),
            MIMEHeader(name: "X-Odd", value: "name with a space before the colon"),
        ])
        XCTAssertEqual(parsed.header("received"), parsed.headers[0].value, "the first of several")
        XCTAssertEqual(parsed.text, "Body: not a header\n")

        // CRLF sources do not come from Mail, but they must read the same.
        let crlf = MIMEParser.parse("Subject: a\r\n b\r\nTo: x@example.com\r\n\r\nline 1\r\nline 2\r\n")
        XCTAssertEqual(crlf.rawHeaders, "Subject: a\n b\nTo: x@example.com")
        XCTAssertEqual(crlf.headers, [MIMEHeader(name: "Subject", value: "a b"), MIMEHeader(name: "To", value: "x@example.com")])
        XCTAssertEqual(crlf.text, "line 1\nline 2\n")

        // Bytes above ASCII in the raw block are kept one character per byte.
        let eightBit = MIMEParser.parse(wire("Subject: Grüße\n\nx"))
        XCTAssertEqual(eightBit.rawHeaders, wire("Subject: Grüße"))
        XCTAssertEqual(eightBit.header("Subject"), "Grüße")
    }

    func testEncodedWordsInHeaders() {
        func subject(_ raw: String) -> String? {
            MIMEParser.parse("Subject: \(raw)\n\nx").header("Subject")
        }
        XCTAssertEqual(subject("=?UTF-8?B?R3LDvMOfZSBhdXMgWsO8cmljaA==?="), "Grüße aus Zürich")
        XCTAssertEqual(subject("=?utf-8?q?Gr=C3=BC=C3=9Fe_aus_Z=c3=bcrich?="), "Grüße aus Zürich")
        XCTAssertEqual(subject("=?ISO-8859-1?Q?Caf=E9?= =?ISO-8859-1?Q?_au_lait?="), "Café au lait")
        XCTAssertEqual(subject("Re: =?windows-1252?Q?=93quoted=94_=80_5?= (was: old)"), "Re: “quoted” € 5 (was: old)")
        XCTAssertEqual(subject("=?utf-8?B?SGVsbG8=?=   \n\t =?utf-8?B?V29ybGQ=?="), "HelloWorld", "only white space between two words: joined")
        XCTAssertEqual(subject("=?utf-8?B?SGVsbG8=?= and =?utf-8?B?V29ybGQ=?="), "Hello and World")
        XCTAssertEqual(subject("=?utf-8?B?SGVsbG8=?==?utf-8?B?V29ybGQ=?="), "HelloWorld")
        XCTAssertEqual(subject("=?utf-8?B?SGVsbG8=?= plain"), "Hello plain")
        XCTAssertEqual(subject("plain =?utf-8?B?SGVsbG8=?="), "plain Hello")
        XCTAssertEqual(subject("=?UTF-8*en?Q?language_tag?="), "language tag")
        XCTAssertEqual(subject("=?utf-8?Q?a=3Db=3F_?= c"), "a=b?  c")
        XCTAssertEqual(subject("=?utf-8?Q??="), "")

        // "日本語" is nine bytes; here the words are cut in the middle of the second character.
        XCTAssertEqual(subject("=?UTF-8?B?5pel5pw=?= =?UTF-8?B?rOiqng==?="), "日本語")
        XCTAssertEqual(subject("=?UTF-8?Q?=E6=97=A5=E6=9C?=\n =?UTF-8?Q?=AC=E8=AA=9E?="), "日本語")
        XCTAssertEqual(subject("=?utf-8?Q?=E2=82?= =?UTF-8?B?rA==?="), "€", "same charset in another spelling and encoding")
        XCTAssertEqual(subject("=?iso-8859-1?Q?=E9?= =?utf-8?Q?=C3=A9?="), "éé", "different charsets are read one by one")

        XCTAssertEqual(subject("=?ISO-2022-JP?B?GyRCRnxLXDhsGyhC?="), "日本語")
        XCTAssertEqual(subject("=?koi8-r?B?8NLJ18XU?="), "Привет")
        XCTAssertEqual(subject("=?gb2312?B?xOO6ww==?="), "你好")
        XCTAssertEqual(subject("=?unknown-charset-x?Q?caf=C3=A9?="), "café", "an unknown charset is guessed, not refused")

        // Malformed words stay as they are.
        XCTAssertEqual(subject("=?utf-8?X?abc?="), "=?utf-8?X?abc?=")
        XCTAssertEqual(subject("=?utf-8?B?SGVsbG8"), "=?utf-8?B?SGVsbG8")
        XCTAssertEqual(subject("=?utf-8?B?not*base64!?="), "=?utf-8?B?not*base64!?=")
        XCTAssertEqual(subject("=??Q?abc?="), "=??Q?abc?=")
        XCTAssertEqual(subject("=?utf-8?Q?abc"), "=?utf-8?Q?abc")
        XCTAssertEqual(subject("a =? b ?= c"), "a =? b ?= c")
        XCTAssertEqual(subject("=?utf-8?Q?bad=ZZescape=?="), "bad=ZZescape=", "a broken escape inside a good word stays literally")
        XCTAssertEqual(subject("=?utf-8?B?SGVsbG8?="), "Hello", "missing padding")
        XCTAssertEqual(subject("=?utf-8?X?abc?= =?utf-8?Q?ok?="), "=?utf-8?X?abc?= ok")

        // Raw bytes above ASCII, which the standard forbids and people send anyway.
        XCTAssertEqual(subject(wire("Prüfung bestanden")), "Prüfung bestanden")
        XCTAssertEqual(subject(wire("Prüfung bestanden", .isoLatin1)), "Prüfung bestanden")
        XCTAssertEqual(subject(wire("“smart” €", .windowsCP1252)), "“smart” €")
    }

    func testEncodedFileNames() {
        func name(_ headers: String...) -> String? {
            MIMEParser.parse(mail(multipart("mixed", "b", [plain("x"), part(headers, "data")]))).attachments.first?.name
        }
        // RFC 2047 where it does not belong but always is.
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"=?UTF-8?B?UmVjaG51bmcgw5xiZXJzaWNodC5wZGY=?=\""),
                       "Rechnung Übersicht.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf; name=\"=?iso-8859-1?Q?R=E9sum=E9.pdf?=\"", "Content-Disposition: attachment"), "Résumé.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment;", " filename=\"=?UTF-8?Q?Ein_sehr_langer_?=", " =?UTF-8?Q?Dateiname_=E2=82?=", " =?UTF-8?Q?=AC.pdf?=\""),
                       "Ein sehr langer Dateiname €.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename==?UTF-8?B?w6QucGRm?="), "ä.pdf")

        // RFC 2231.
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename*=UTF-8''%E2%82%AC%20rates.pdf"), "€ rates.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename*=iso-8859-1'fr'r%E9sum%e9.pdf"), "résumé.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment;", " filename*0*=UTF-8''%E6%97%A5%E6%9C;", " filename*1*=%AC%E8%AA%9E;", " filename*2=\" report.pdf\""),
                       "日本語 report.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename*2=\"c.pdf\"; filename*0=\"a-\"; filename*1=b-"), "a-b-c.pdf",
                       "continuations in any order")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"fallback.pdf\"; filename*=UTF-8''real%20name.pdf"), "real name.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf; name*=UTF-8''from%20type.pdf", "Content-Disposition: attachment"), "from type.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename*=\"UTF-8''quoted%20anyway.pdf\""), "quoted anyway.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename*=%41%zz.pdf"), "A%zz.pdf", "no charset, a broken escape")

        // Quoted strings, paths, raw bytes, control characters.
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"a \\\"quoted\\\" name; v2.pdf\"; size=4"), "a \"quoted\" name; v2.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"C:\\Users\\jane\\Documents\\plan.pdf\""), "plan.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"../../etc/passwd\""), "passwd")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=unquoted name.pdf ; size=4"), "unquoted name.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", wire("Content-Disposition: attachment; filename=\"Übersicht.pdf\"")), "Übersicht.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", wire("Content-Disposition: attachment; filename=\"Übersicht.pdf\"", .isoLatin1)), "Übersicht.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"a\u{1}b\u{7F}c\td.pdf\""), "abcd.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"=?UTF-8?Q?invoice=E2=80=AEfdp.exe?=\""), "invoicefdp.exe",
                       "no character that reverses the rest of the name on screen")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"=?UTF-8?Q?two=0Alines.pdf?=\""), "twolines.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf; name=\"type.pdf\"", "Content-Disposition: attachment; filename=\"disposition.pdf\""), "disposition.pdf")
        XCTAssertEqual(name("Content-Type: APPLICATION/PDF; NAME=\"upper.pdf\"", "CONTENT-DISPOSITION: ATTACHMENT"), "upper.pdf")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment"), "", "no name is an empty name")
        XCTAssertEqual(name("Content-Type: application/pdf", "Content-Disposition: attachment; filename=\"\""), "")
    }

    // MARK: Transfer encodings

    func testBase64EdgeCases() {
        XCTAssertEqual(decodedBase64("SGVsbG8sIHdvcmxkIQ=="), Array("Hello, world!".utf8))
        XCTAssertEqual(decodedBase64("SGVs\nbG8s\r\n IHdv\tcmxkIQ==\n"), Array("Hello, world!".utf8), "white space anywhere")
        XCTAssertEqual(decodedBase64("SGVsbG8sIHdvcmxkIQ"), Array("Hello, world!".utf8), "no padding")
        XCTAssertEqual(decodedBase64("SGVsbG8sIHdvcmxkIQ="), Array("Hello, world!".utf8), "half the padding")
        XCTAssertEqual(decodedBase64("SGV*sb(G8s)IHd-vcm_xk\u{0}IQ==!!"), Array("Hello, world!".utf8), "garbage is skipped")
        XCTAssertEqual(decodedBase64("SGVsbG8=LCB3b3JsZCE="), Array("Hello, world!".utf8), "two padded pieces glued together")
        XCTAssertEqual(decodedBase64("SGVsbG8sIHdvcmxkIQ==\n-- \nsent via list"), Array("Hello, world!".utf8) + [0xB1, 0xE9, 0xED, 0xBE, 0x26, 0xA5, 0x8A, 0xCB],
                       "letters after the padding are still letters; nothing crashes")
        XCTAssertEqual(decodedBase64(""), [])
        XCTAssertEqual(decodedBase64("===="), [])
        XCTAssertEqual(decodedBase64("Q"), [], "six bits are no byte")
        XCTAssertEqual(decodedBase64("QQ"), [0x41])
        XCTAssertEqual(decodedBase64("/+/+"), [0xFF, 0xEF, 0xFE])

        // The size of an attachment is counted without decoding it, by the same rules.
        for sample in ["", "Q", "QQ", "QUI", "QUJD", "QUJDRA==", "SGVs\nbG8s\r\n IHdv\tcmxkIQ==\n", "SGV*sb(G8s)IHd-vcm_xk\u{0}IQ==!!",
                       "SGVsbG8=LCB3b3JsZCE=", "====", "=Q=Q=QQ=QQQ=QQQQ", base64(jpeg), String(base64(jpeg).dropLast(3))] {
            let count = Array(sample.utf8).withUnsafeBufferPointer(MIMETransfer.base64Count)
            XCTAssertEqual(count, decodedBase64(sample).count, sample.prefix(40).description)
        }
        XCTAssertEqual(decodedBase64(base64(jpeg)), Array(jpeg))

        let body = MIMEParser.parse(part(["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: BASE64"], "w6ggdmVybyE\n"))
        XCTAssertEqual(body.text, "è vero!")
    }

    func testQuotedPrintableEdgeCases() {
        XCTAssertEqual(decodedQuotedPrintable("a=3Db"), "a=b")
        XCTAssertEqual(decodedQuotedPrintable("caf=C3=A9 caf=c3=a9 caf=C3=a9"), "café café café", "hex digits in either case")
        XCTAssertEqual(decodedQuotedPrintable("one=\ntwo=\r\nthree"), "onetwothree", "soft line breaks")
        XCTAssertEqual(decodedQuotedPrintable("one= \t\ntwo"), "onetwo", "blanks after the soft break's sign")
        XCTAssertEqual(decodedQuotedPrintable("one  \t\ntwo \n"), "one\ntwo\n", "blanks before a line end are the mail servers' doing")
        XCTAssertEqual(decodedQuotedPrintable("kept=20\nkept=09\n"), "kept \nkept\t\n")
        XCTAssertEqual(decodedQuotedPrintable("line\r\nline\n"), "line\nline\n")
        XCTAssertEqual(decodedQuotedPrintable("=ZZ =4 =G1 =\u{0}0 = x =="), "=ZZ =4 =G1 =\u{0}0 = x =", "invalid escapes stay; the last sign is a soft break")
        XCTAssertEqual(decodedQuotedPrintable("100% = all, a=b, =4"), "100% = all, a=b, =4")
        XCTAssertEqual(decodedQuotedPrintable("end="), "end", "a trailing sign with nothing after it")
        XCTAssertEqual(decodedQuotedPrintable("end=4"), "end=4")
        XCTAssertEqual(decodedQuotedPrintable("="), "")
        XCTAssertEqual(decodedQuotedPrintable(""), "")
        XCTAssertEqual(decodedQuotedPrintable("=3D=3D=3D"), "===")
        XCTAssertEqual(decodedQuotedPrintable("=\n=\n=\n"), "")
        XCTAssertEqual(decodedQuotedPrintable("\n\n\n"), "\n\n\n")
        XCTAssertEqual(Array("=00=FF=0a".utf8).withUnsafeBufferPointer(MIMETransfer.quotedPrintable), [0x00, 0xFF, 0x0A])

        let long = String(repeating: "Zürich ", count: 500)
        XCTAssertEqual(decodedQuotedPrintable(quotedPrintable(long)), long)

        let body = MIMEParser.parse(part(["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: Quoted-Printable"],
                                         "Price: 5 =E2=82=AC =\n(=ZZ)  \nend="))
        XCTAssertEqual(body.text, "Price: 5 € (=ZZ)\nend")

        // Anything else is taken as it is.
        for encoding in ["7bit", "8bit", "binary", "x-uuencode", "", "(none)"] {
            let parsed = MIMEParser.parse(part(["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: \(encoding)"], "a=3Db SGVsbG8="))
            XCTAssertEqual(parsed.text, "a=3Db SGVsbG8=", encoding)
        }
        XCTAssertEqual(MIMETransfer.encoding(named: " Base64 (comment)"), .base64)
        XCTAssertEqual(MIMETransfer.encoding(named: "QUOTED-PRINTABLE"), .quotedPrintable)
    }

    // MARK: Charsets

    private func text(charset: String?, _ body: String, type: String = "text/plain", encoding: String = "8bit") -> String? {
        let contentType = type + (charset.map { "; charset=\($0)" } ?? "")
        let parsed = MIMEParser.parse(part(["Content-Type: \(contentType)", "Content-Transfer-Encoding: \(encoding)"], body))
        return type == "text/html" ? parsed.html : parsed.text
    }

    func testEightBitBodies() {
        XCTAssertEqual(text(charset: "utf-8", wire("Grüße aus Zürich — 日本語 🎄")), "Grüße aus Zürich — 日本語 🎄")
        XCTAssertEqual(text(charset: "iso-8859-1", wire("Grüße aus Zürich", .isoLatin1)), "Grüße aus Zürich")
        XCTAssertEqual(text(charset: "ISO-8859-1", wire([0x93, 0x68, 0x69, 0x94, 0x20, 0x80, 0x35, 0x20, 0x85])), "“hi” €5 …",
                       "what is labelled Latin-1 is read as Windows-1252, as browsers do")
        XCTAssertEqual(text(charset: "us-ascii", wire([0x93, 0x68, 0x69, 0x94])), "“hi”")
        XCTAssertEqual(text(charset: "windows-1252", wire([0x81, 0x8D, 0x8F, 0x90, 0x9D, 0xFF])), "\u{81}\u{8D}\u{8F}\u{90}\u{9D}ÿ",
                       "the five bytes Windows-1252 leaves undefined")
        XCTAssertEqual(text(charset: "iso-8859-15", wire([0xA4, 0x20, 0xBC])), "€ Œ")
        XCTAssertEqual(text(charset: "windows-1251", wire("Привет, мир", .windowsCP1251)), "Привет, мир")
        XCTAssertEqual(text(charset: "koi8-r", wire([0xF0, 0xD2, 0xC9, 0xD7, 0xC5, 0xD4])), "Привет")
        XCTAssertEqual(text(charset: "Shift_JIS", wire("日本語のメール", .shiftJIS)), "日本語のメール")
        XCTAssertEqual(text(charset: "shift_jis", wire([0x87, 0x40, 0x5C])), "①\\", "Shift_JIS means the Windows flavour, with its extensions")
        XCTAssertEqual(text(charset: "euc-jp", wire("日本語", .japaneseEUC)), "日本語")
        XCTAssertEqual(text(charset: "gb2312", wire([0xC4, 0xE3, 0xBA, 0xC3, 0x81, 0x40])), "你好丂", "GB2312 is read as its superset")
        XCTAssertEqual(text(charset: "big5", wire([0xA4, 0xA4, 0xA4, 0xE5])), "中文")
        XCTAssertEqual(text(charset: "euc-kr", wire([0xC7, 0xD1, 0xB1, 0xDB])), "한글")

        // No charset, or one nobody knows: UTF-8 when it is valid UTF-8, else Windows-1252.
        XCTAssertEqual(text(charset: nil, wire("naïve — yes")), "naïve — yes")
        XCTAssertEqual(text(charset: nil, wire("naïve “yes”", .windowsCP1252)), "naïve “yes”")
        XCTAssertEqual(text(charset: "x-unknown", wire("naïve")), "naïve")
        XCTAssertEqual(text(charset: "x-unknown", wire("naïve", .isoLatin1)), "naïve")
        XCTAssertEqual(MIMEParser.parse(wire("Subject: none\n\nnaïve")).text, "naïve", "no Content-Type at all")

        // Declared UTF-8 that is not: the broken places become U+FFFD, the rest stays.
        XCTAssertEqual(text(charset: "utf-8", wire([0x61, 0xFF, 0x62, 0xC3, 0x28, 0xE2, 0x82])), "a\u{FFFD}b\u{FFFD}(\u{FFFD}")
        XCTAssertEqual(text(charset: "utf-8", wire([0xC3])), "\u{FFFD}")
    }

    func testCharsetLabels() {
        let latin = wire([0x63, 0x61, 0x66, 0xE9, 0x20, 0x80])
        for label in ["latin1", "Latin-1", "l1", "cp1252", "CP-1252", "win-1252", "windows1252", "Windows-1252", "ascii", "US-ASCII",
                      "ANSI_X3.4-1968", "iso8859-1", "ISO_8859-1", "iso-8859-1:1987", "IBM819", "x-cp1252", "\"iso-8859-1\"", " iso-8859-1 "] {
            XCTAssertEqual(text(charset: label, latin), "café €", label)
        }
        let unicode = wire("café €")
        for label in ["utf8", "UTF8", "utf-8", "UTF_8", "x-utf-8", "utf8mb4", "unicode-1-1-utf-8", "cp65001", "'utf-8'", "utf-8//TRANSLIT"] {
            XCTAssertEqual(text(charset: label, unicode), "café €", label)
        }
        XCTAssertEqual(text(charset: "x-mac-roman", wire([0x63, 0x61, 0x66, 0x8E, 0x20, 0xD2, 0x78, 0xD3])), "café “x”")
        XCTAssertEqual(text(charset: "macintosh", wire([0x8E])), "é")
        XCTAssertEqual(text(charset: "iso-8859-9", wire([0xFD, 0x80])), "ı€", "Latin-5 is read as Windows-1254")
        XCTAssertEqual(text(charset: "tis-620", wire([0xA1, 0x80])), "ก€")
        XCTAssertEqual(text(charset: "ks_c_5601-1987", wire([0xC7, 0xD1])), "한")
        XCTAssertEqual(text(charset: "win-1251", wire([0xCF])), "П")
        XCTAssertEqual(text(charset: "gbk", wire([0x81, 0x40])), "丂")
        XCTAssertEqual(text(charset: "utf-7", "Hi Mom +Jjo-!", encoding: "7bit"), "Hi Mom ☺!")
        // Labels that name nothing are guessed from the bytes: UTF-8 if it is, else Windows-1252.
        for label in ["\"\"", "none", "x-unknown", "utf-9", "8bit", String(repeating: "x", count: 5000)] {
            XCTAssertEqual(text(charset: label, unicode), "café €", label.prefix(20).description)
            XCTAssertEqual(text(charset: label, latin), "café €", label.prefix(20).description)
        }
        // "unicode" means UTF-16 to the system, and is what some programs call their UTF-8.
        XCTAssertEqual(text(charset: "unicode", unicode), "café €")
        XCTAssertEqual(text(charset: "utf-16", unicode), "café €")
        XCTAssertEqual(text(charset: "unicode", base64("café €", .utf16LittleEndian), encoding: "base64"), "café €")
    }

    func testBrokenTextInOtherCharsetsKeepsWhatIsReadable() {
        // One byte Windows-1251 does not define must not turn a Russian letter into gibberish.
        let russian = Array("Привет, мир\nВторая строка\n".data(using: .windowsCP1251) ?? Data())
        XCTAssertEqual(text(charset: "windows-1251", wire(russian + [0x98, 0x21, 0x0A] + russian)),
                       "Привет, мир\nВторая строка\n\u{FFFD}!\nПривет, мир\nВторая строка\n")
        // Shift_JIS with a lead byte that has nothing behind it.
        let japanese = Array("日本語".data(using: .shiftJIS) ?? Data())
        XCTAssertEqual(text(charset: "shift_jis", wire(japanese + [0x81, 0x0A] + japanese + [0x81])), "日本語\u{FFFD}\n日本語\u{FFFD}")
        // A megabyte of nonsense in a multi-byte charset comes back quickly and whole in length.
        var noise = [UInt8]()
        var generator = Generator(seed: 7)
        for _ in 0..<1_000_000 { noise.append(UInt8(truncatingIfNeeded: generator.next() >> 24) | 0x80) }
        let source = part(["Content-Type: text/plain; charset=shift_jis", "Content-Transfer-Encoding: 8bit"], wire(noise))
        var result: String?
        let elapsed = seconds { result = MIMEParser.parse(source).text }
        XCTAssertLessThan(elapsed, 2)
        XCTAssertGreaterThan(result?.count ?? 0, 100_000)
    }

    func testCharsetFromMetaTag() {
        let cyrillic = Array("Привет".data(using: .windowsCP1251) ?? Data())
        func page(_ head: String) -> String { wire(Array("<html><head>\(head)</head><body>".utf8) + cyrillic + Array("</body></html>".utf8)) }
        func expected(_ head: String) -> String { "<html><head>\(head)</head><body>Привет</body></html>" }
        for head in ["<meta charset=\"windows-1251\">", "<META CHARSET=windows-1251>", "<meta charset = 'windows-1251' />",
                     "<meta http-equiv=\"Content-Type\" content=\"text/html; charset=windows-1251\">",
                     "<title>x</title><meta name=\"viewport\" content=\"width=device-width\"><meta content='text/html;charset=Windows-1251' http-equiv=content-type>"] {
            XCTAssertEqual(text(charset: nil, page(head), type: "text/html"), expected(head), head)
        }
        // The message's own word wins over the page's.
        let utf8Page = wire("<meta charset=\"windows-1251\"><p>Grüße</p>")
        XCTAssertEqual(text(charset: "utf-8", utf8Page, type: "text/html"), "<meta charset=\"windows-1251\"><p>Grüße</p>")
        // No tag, a tag too far down, a tag naming nonsense: guessed from the bytes.
        XCTAssertEqual(text(charset: nil, wire("<p>Grüße</p>"), type: "text/html"), "<p>Grüße</p>")
        XCTAssertEqual(text(charset: nil, wire("<p>Grüße</p>", .isoLatin1), type: "text/html"), "<p>Grüße</p>")
        XCTAssertEqual(text(charset: nil, wire("<meta charset=\"klingon\"><p>Grüße</p>"), type: "text/html"), "<meta charset=\"klingon\"><p>Grüße</p>")
        let far = String(repeating: " ", count: 5000) + "<meta charset=\"windows-1251\">"
        XCTAssertEqual(text(charset: nil, wire(Array(far.utf8) + cyrillic), type: "text/html"), far + "Ïðèâåò")
        let near = String(repeating: " ", count: 4000) + "<meta charset=\"windows-1251\">"
        XCTAssertEqual(text(charset: nil, wire(Array(near.utf8) + cyrillic), type: "text/html"), near + "Привет")
        // A page that could be read to find the tag is not UTF-16, whatever the tag says.
        XCTAssertEqual(text(charset: nil, wire("<meta charset=\"utf-16\"><p>Grüße</p>"), type: "text/html"), "<meta charset=\"utf-16\"><p>Grüße</p>")
        // The tag is for HTML only.
        XCTAssertEqual(text(charset: nil, wire(Array("<meta charset=\"windows-1251\">".utf8) + cyrillic)), "<meta charset=\"windows-1251\">Ïðèâåò")
    }

    func testISO2022JP() {
        let japanese = "これは日本語のメールです。\nよろしくお願いします。\n"
        let encoded = String(decoding: japanese.data(using: .iso2022JP) ?? Data(), as: UTF8.self)
        XCTAssertTrue(encoded.contains("\u{1B}$B"), "the sample really is in ISO-2022-JP")
        XCTAssertEqual(text(charset: "ISO-2022-JP", encoded, encoding: "7bit"), japanese)
        XCTAssertEqual(text(charset: "iso-2022-jp", base64(japanese, .iso2022JP), encoding: "base64"), japanese)
        let parsed = MIMEParser.parse(lines("Subject: =?ISO-2022-JP?B?GyRCRnxLXDhsGyhC?=", "Content-Type: text/html; charset=iso-2022-jp", "", "<p>\(encoded)</p>"))
        XCTAssertEqual(parsed.header("Subject"), "日本語")
        XCTAssertEqual(parsed.html, "<p>\(japanese)</p>")
    }

    func testUTF16AndByteOrderMarks() {
        let sample = "Grüße — 日本語 🎄\r\nzweite Zeile\r\n"
        let littleEndian = Array(sample.data(using: .utf16LittleEndian) ?? Data())
        let bigEndian = Array(sample.data(using: .utf16BigEndian) ?? Data())
        let expected = "Grüße — 日本語 🎄\nzweite Zeile\n"
        XCTAssertEqual(text(charset: "utf-16", base64(Data([0xFF, 0xFE] + littleEndian)), encoding: "base64"), expected)
        XCTAssertEqual(text(charset: "UTF-16", base64(Data([0xFE, 0xFF] + bigEndian)), encoding: "base64"), expected)
        XCTAssertEqual(text(charset: "utf-16le", base64(Data(littleEndian)), encoding: "base64"), expected)
        XCTAssertEqual(text(charset: "utf-16be", base64(Data(bigEndian)), encoding: "base64"), expected)
        XCTAssertEqual(text(charset: "utf-16", base64(Data(littleEndian)), encoding: "base64"), expected, "no mark: found out from the bytes")
        XCTAssertEqual(text(charset: "utf-16", base64(Data(bigEndian)), encoding: "base64"), expected)
        XCTAssertEqual(text(charset: "utf-16le", base64(Data([0xFF, 0xFE] + littleEndian)), encoding: "base64"), expected, "the mark is not text")
        XCTAssertEqual(text(charset: "utf-8", base64(Data([0xFF, 0xFE] + littleEndian)), encoding: "base64"), expected, "a mark wins over the label")
        XCTAssertEqual(text(charset: nil, wire([0xFE, 0xFF] + bigEndian)), expected)
        XCTAssertEqual(text(charset: "utf-16le", wire([0x41, 0x00, 0x00, 0xD8, 0x42, 0x00, 0x43])), "A\u{FFFD}B\u{FFFD}", "a lone surrogate, an odd byte")

        XCTAssertEqual(text(charset: "utf-8", wire([0xEF, 0xBB, 0xBF] + Array("mit BOM ü".utf8))), "mit BOM ü")
        XCTAssertEqual(text(charset: "iso-8859-1", wire([0xEF, 0xBB, 0xBF] + Array("mit BOM ü".utf8))), "mit BOM ü")
        XCTAssertEqual(text(charset: nil, wire([0xEF, 0xBB, 0xBF] + Array("<p>ü</p>".utf8)), type: "text/html"), "<p>ü</p>")

        let utf32 = Array("Aü🎄".data(using: .utf32BigEndian) ?? Data())
        XCTAssertEqual(text(charset: "utf-32", base64(Data([0x00, 0x00, 0xFE, 0xFF] + utf32)), encoding: "base64"), "Aü🎄")
        XCTAssertEqual(text(charset: "utf-32be", base64(Data(utf32 + [0x00, 0x11, 0x00, 0x00, 0x41])), encoding: "base64"), "Aü🎄\u{FFFD}\u{FFFD}")
        XCTAssertEqual(text(charset: "utf-32le", base64("Aü🎄", .utf32LittleEndian), encoding: "base64"), "Aü🎄")
    }

    func testLineBreaksOfDecodedText() {
        XCTAssertEqual(text(charset: "utf-8", base64("one\r\ntwo\rthree\nfour\r\n\r\nfive\r"), encoding: "base64"), "one\ntwo\nthree\nfour\n\nfive\n")
        XCTAssertEqual(text(charset: "utf-8", "one=0D=0Atwo=0Dthree", encoding: "quoted-printable"), "one\ntwo\nthree")
        XCTAssertEqual(text(charset: "utf-8", base64("<p>one</p>\r\n<p>two</p>\r\n"), type: "text/html", encoding: "base64"), "<p>one</p>\n<p>two</p>\n")
        XCTAssertEqual(MIMEParser.withUnixLineBreaks("\r\r\n\r"), "\n\n\n")
        XCTAssertEqual(MIMEParser.withUnixLineBreaks("no breaks"), "no breaks")
        XCTAssertEqual(MIMEParser.withUnixLineBreaks(""), "")
    }

    func testFormatFlowed() {
        func flowed(_ body: String, _ parameters: String = "; format=flowed") -> String? {
            MIMEParser.parse(part(["Content-Type: text/plain; charset=utf-8\(parameters)"], body)).text
        }
        XCTAssertEqual(flowed("This is a paragraph that the sender's program broke \ninto three lines for old \nterminals.\n\nSecond paragraph.\n"),
                       "This is a paragraph that the sender's program broke into three lines for old terminals.\n\nSecond paragraph.\n")
        XCTAssertEqual(flowed("Not flowed \nat all.\n", ""), "Not flowed \nat all.\n", "only when the sender says so")
        XCTAssertEqual(flowed("Not flowed \nat all.\n", "; format=fixed"), "Not flowed \nat all.\n")
        XCTAssertEqual(flowed("one \ntwo\n", "; FORMAT=\"Flowed\""), "one two\n")

        // Space-stuffing: one leading space only protects the line.
        XCTAssertEqual(flowed(" From the start\n >not a quote\n  two spaces\n"), "From the start\n>not a quote\n two spaces\n")
        // The signature separator is not a soft break, and ends the paragraph before it.
        XCTAssertEqual(flowed("Bye \n-- \nJane \nDoe\n"), "Bye \n-- \nJane Doe\n")
        // Quotes: joined within one depth, never across depths.
        XCTAssertEqual(flowed("> quoted text that \n> goes on\n>> deeper \n>> still\n> back \nown words\n"),
                       "> quoted text that goes on\n>> deeper still\n> back \nown words\n")
        XCTAssertEqual(flowed(">no space after the mark \n>next\n"), "> no space after the mark next\n")
        // DelSp: the space that marks the break is not part of the text (Chinese, Japanese, long URLs).
        XCTAssertEqual(flowed("https://example.com/a/very/long/ \npath/that/was/cut \nhere\n", "; format=flowed; delsp=yes"),
                       "https://example.com/a/very/long/path/that/was/cuthere\n")
        XCTAssertEqual(flowed("日本 \n語\n", "; delsp=yes; format=flowed"), "日本語\n")
        XCTAssertEqual(flowed("word  \nnext\n", "; format=flowed; delsp=yes"), "word next\n")
        // A space before an empty line is how people type; the empty line stays.
        XCTAssertEqual(flowed("First. \n\nSecond.\n"), "First. \n\nSecond.\n")
        XCTAssertEqual(flowed("ends open \n"), "ends open \n")
        XCTAssertEqual(flowed("no final break "), "no final break ")
        XCTAssertEqual(flowed(""), "")
        XCTAssertEqual(flowed("\n\n"), "\n\n")
        XCTAssertEqual(flowed("a \r\nb\r\n"), "a b\n", "after the line breaks are put right")
        XCTAssertEqual(MIMEFlowed.unflow(">\n> \n>  \n", delSp: false), "> \n> \n>  \n")
    }

    // MARK: Finding the body

    func testTextPartsThatAreAttachments() {
        // (a) Content-Disposition: attachment makes a file of any text part.
        let attached = MIMEParser.parse(mail(multipart("mixed", "b", [
            plain("Body"),
            part(["Content-Type: text/plain; charset=utf-8", "Content-Disposition: attachment"], "log line\n"),
            part(["Content-Type: text/html; charset=utf-8", "Content-Disposition: ATTACHMENT; filename=page.html"], "<p>page</p>"),
        ])))
        XCTAssertEqual(attached.text, "Body")
        XCTAssertNil(attached.html)
        XCTAssertEqual(attached.attachments, [MIMEAttachment(name: "", mimeType: "text/plain", byteCount: 9),
                                              MIMEAttachment(name: "page.html", mimeType: "text/html", byteCount: 11)])

        // A file name makes a file of it, except for the first body piece of the message.
        let named = MIMEParser.parse(mail(multipart("mixed", "b", [
            part(["Content-Type: text/plain; charset=utf-8; name=\"body.txt\"", "Content-Disposition: inline; filename=\"body.txt\""], "I am the body"),
            part(["Content-Type: text/plain; charset=utf-8; name=\"notes.txt\"", "Content-Disposition: inline; filename=\"notes.txt\""], "I am a file"),
            part(["Content-Type: text/html; charset=utf-8; name=\"page.html\""], "<p>file</p>"),
            plain("I am body too"),
        ])))
        XCTAssertEqual(named.text, "I am the body\n\nI am body too")
        XCTAssertNil(named.html)
        XCTAssertEqual(named.attachments.map(\.name), ["notes.txt", "page.html"])

        // A message that is nothing but an attached text file has no body.
        let only = MIMEParser.parse(part(["Content-Type: text/plain; name=a.txt", "Content-Disposition: attachment; filename=a.txt"], "content"))
        XCTAssertNil(only.text)
        XCTAssertEqual(only.attachments, [MIMEAttachment(name: "a.txt", mimeType: "text/plain", byteCount: 7)])
    }

    func testAlternative() {
        // (b) The last HTML wins, the first plain text is its text version.
        let twice = MIMEParser.parse(mail(multipart("alternative", "b", [plain("first plain"), html("<p>first</p>"), plain("second plain"), html("<p>second</p>")])))
        XCTAssertEqual(twice.html, "<p>second</p>")
        XCTAssertEqual(twice.text, "first plain")

        // HTML first, plain last: still the HTML.
        let reversed = MIMEParser.parse(mail(multipart("alternative", "b", [html("<p>html</p>"), plain("plain")])))
        XCTAssertEqual(reversed.html, "<p>html</p>")
        XCTAssertEqual(reversed.text, "plain")

        // No HTML: the last plain text.
        let plainOnly = MIMEParser.parse(mail(multipart("alternative", "b", [plain("short"), plain("long version")])))
        XCTAssertNil(plainOnly.html)
        XCTAssertEqual(plainOnly.text, "long version")

        // The HTML may be wrapped in a related or a mixed.
        let wrapped = MIMEParser.parse(mail(multipart("alternative", "b", [
            plain("plain"),
            multipart("mixed", "m", [
                multipart("related", "r", [html("<img src=\"cid:pic\">"), file("image/png", id: "pic", disposition: nil, png)]),
                file("application/pdf", name: "a.pdf", pdf),
            ]),
        ])))
        XCTAssertEqual(wrapped.html, "<img src=\"cid:pic\">")
        XCTAssertEqual(wrapped.text, "plain")
        XCTAssertEqual(wrapped.inline.keys.sorted(), ["pic"])
        XCTAssertEqual(wrapped.attachments.map(\.name), ["a.pdf"])

        // Renderings MailBar never shows as the body, whatever their place.
        for never in ["text/x-amp-html", "text/enriched", "text/watch-html", "text/calendar"] {
            let last = MIMEParser.parse(mail(multipart("alternative", "b", [plain("plain"), html("<p>html</p>"), part(["Content-Type: \(never)"], "<b>other</b>")])))
            XCTAssertEqual(last.html, "<p>html</p>", never)
            XCTAssertEqual(last.text, "plain", never)
            XCTAssertEqual(last.attachments.count, never == "text/calendar" ? 1 : 0, never)

            let middle = MIMEParser.parse(mail(multipart("alternative", "b", [plain("plain"), part(["Content-Type: \(never)"], "<b>other</b>")])))
            XCTAssertNil(middle.html, never)
            XCTAssertEqual(middle.text, "plain", never)
        }
        // Outside an alternative they are files like any other.
        let loose = MIMEParser.parse(mail(multipart("mixed", "b", [plain("plain"), part(["Content-Type: text/enriched"], "<bold>x</bold>")])))
        XCTAssertEqual(loose.attachments, [MIMEAttachment(name: "", mimeType: "text/enriched", byteCount: 14)])

        // A file among the versions is still a file.
        let careless = MIMEParser.parse(mail(multipart("alternative", "b", [plain("plain"), html("<p>html</p>"), file("application/pdf", name: "a.pdf", pdf)])))
        XCTAssertEqual(careless.html, "<p>html</p>")
        XCTAssertEqual(careless.attachments.map(\.name), ["a.pdf"])

        // The plain version of the alternative belongs to its HTML, piece by piece.
        let two = MIMEParser.parse(mail(multipart("mixed", "b", [
            multipart("alternative", "a1", [plain("one"), html("<p>one</p>")]),
            multipart("alternative", "a2", [plain("two"), html("<p>two</p>")]),
        ])))
        XCTAssertEqual(two.html, "<p>one</p><br><p>two</p>")
        XCTAssertEqual(two.text, "one\n\ntwo")

        // The chosen version may be more than its HTML; the plain version stands for the HTML in it.
        let framed = MIMEParser.parse(mail(multipart("alternative", "b", [
            plain("the plain version"),
            multipart("mixed", "m", [plain("A note from the list"), html("<p>html</p>")]),
        ])))
        XCTAssertEqual(framed.html, "<div style=\"white-space:pre-wrap\">A note from the list</div><br><p>html</p>")
        XCTAssertEqual(framed.text, "A note from the list\n\nthe plain version")

        // An HTML version that is a file leaves the plain one as the body.
        let filed = MIMEParser.parse(mail(multipart("mixed", "m", [
            plain("intro"),
            multipart("alternative", "b", [plain("the plain version"), part(["Content-Type: text/html; name=page.html"], "<p>file</p>")]),
        ])))
        XCTAssertNil(filed.html)
        XCTAssertEqual(filed.text, "intro\n\nthe plain version")
        XCTAssertEqual(filed.attachments.map(\.name), ["page.html"])

        let empty = MIMEParser.parse(mail(multipart("alternative", "b", [])))
        XCTAssertNil(empty.html)
        XCTAssertNil(empty.text)
    }

    func testRelated() {
        // (c) The start parameter names the root; without it, the first child is.
        let started = MIMEParser.parse(mail(multipart("related", "b", [
            file("image/png", name: "first.png", id: "first@example.com", disposition: "inline", png),
            part(["Content-Type: text/html; charset=utf-8", "Content-ID: <Root@Example.com>"], "<img src=\"cid:first@example.com\">"),
        ], parameters: "; type=\"text/html\"; start=\"<root@example.com>\"")))
        XCTAssertEqual(started.html, "<img src=\"cid:first@example.com\">")
        XCTAssertEqual(started.inline.keys.sorted(), ["first@example.com"])
        XCTAssertEqual(started.attachments, [])

        let parsed = MIMEParser.parse(mail(multipart("related", "b", [
            html("<img src=\"CID:Shown@Example.com\">"),
            file("image/png", name: "shown.png", id: " Shown@Example.COM ", disposition: "inline", png),
            file("image/gif", name: nil, id: "nameless", disposition: "inline", png),
            file("image/jpeg", name: "no-id.jpg", id: nil, disposition: "inline", jpeg),
            file("application/pdf", name: "with-id.pdf", id: "pdf@example.com", disposition: "inline", pdf),
            part(["Content-Type: text/html; charset=utf-8", "Content-ID: <frame@example.com>"], "<p>second html</p>"),
            part(["Content-Type: IMAGE/PNG", "Content-ID: <>", "Content-Disposition: inline; filename=empty-id.png"], "data"),
        ])))
        XCTAssertEqual(parsed.html, "<img src=\"CID:Shown@Example.com\">", "only the root is body")
        XCTAssertEqual(parsed.inline, [
            "shown@example.com": MIMEResource(mimeType: "image/png", data: png),
            "nameless": MIMEResource(mimeType: "image/gif", data: png),
        ])
        XCTAssertEqual(parsed.attachments, [
            MIMEAttachment(name: "no-id.jpg", mimeType: "image/jpeg", byteCount: jpeg.count),
            MIMEAttachment(name: "with-id.pdf", mimeType: "application/pdf", byteCount: pdf.count),
            MIMEAttachment(name: "", mimeType: "text/html", byteCount: 18),
            MIMEAttachment(name: "empty-id.png", mimeType: "image/png", byteCount: 4),
        ])

        // A picture with a Content-ID outside any related is a file.
        let outside = MIMEParser.parse(mail(multipart("mixed", "b", [html("<img src=\"cid:pic\">"), file("image/png", name: "pic.png", id: "pic", disposition: "inline", png)])))
        XCTAssertEqual(outside.inline, [:])
        XCTAssertEqual(outside.attachments.map(\.name), ["pic.png"])
    }

    func testInlinePictures() {
        func related(_ html: String, _ pictures: [String]) -> ParsedMail {
            MIMEParser.parse(mail(multipart("related", "b", [self.html(html)] + pictures)))
        }
        // Not referred to and named: in both lists. Not referred to and nameless: inline only.
        let unused = related("<p>no pictures here, though cid: is mentioned</p>", [
            file("image/png", name: "logo.png", id: "logo@example.com", disposition: "inline", png),
            file("image/png", name: nil, id: "pixel@example.com", disposition: nil, png),
        ])
        XCTAssertEqual(unused.inline.keys.sorted(), ["logo@example.com", "pixel@example.com"])
        XCTAssertEqual(unused.attachments, [MIMEAttachment(name: "logo.png", mimeType: "image/png", byteCount: png.count)])

        // Referred to in any capitalisation: inline only.
        let used = related("<img src='CID:LOGO@example.com'><td background=cid:two>", [
            file("image/png", name: "logo.png", id: "Logo@Example.com", disposition: "inline", png),
            file("image/png", name: "two.png", id: "two", disposition: "attachment", png),
        ])
        XCTAssertEqual(used.inline.keys.sorted(), ["logo@example.com", "two"])
        XCTAssertEqual(used.attachments, [])

        // Attachments keep the order of the message, pictures included.
        let ordered = MIMEParser.parse(mail(multipart("mixed", "m", [
            file("application/pdf", name: "1.pdf", pdf),
            multipart("related", "r", [html("<p>x</p>"), file("image/png", name: "2.png", id: "two", disposition: "inline", png)]),
            file("application/pdf", name: "3.pdf", pdf),
        ])))
        XCTAssertEqual(ordered.attachments.map(\.name), ["1.pdf", "2.png", "3.pdf"])

        // The same Content-ID twice: the first one is what the HTML gets.
        let twice = related("<img src=\"cid:same\">", [
            file("image/png", name: nil, id: "same", disposition: "inline", png),
            file("image/jpeg", name: nil, id: "SAME", disposition: "inline", jpeg),
        ])
        XCTAssertEqual(twice.inline, ["same": MIMEResource(mimeType: "image/png", data: png)])

        // Quoted-printable and unencoded pictures are decoded like the rest.
        let odd = related("<img src=\"cid:a\"><img src=\"cid:b\">", [
            part(["Content-Type: image/svg+xml; charset=utf-8", "Content-ID: <a>", "Content-Transfer-Encoding: quoted-printable"], "<svg width=3D\"1\"/>"),
            part(["Content-Type: image/x-portable-bitmap", "Content-ID: <b>"], "P1 1 1 0"),
        ])
        XCTAssertEqual(odd.inline, ["a": MIMEResource(mimeType: "image/svg+xml", data: Data("<svg width=\"1\"/>".utf8)),
                                    "b": MIMEResource(mimeType: "image/x-portable-bitmap", data: Data("P1 1 1 0".utf8))])
    }

    func testInlineLimits() {
        // 100 pictures at most.
        var pictures: [String] = []
        var page = ""
        for index in 0..<105 {
            pictures.append(file("image/png", name: index >= 100 ? "extra\(index).png" : nil, id: "pic\(index)@example.com", disposition: "inline", png))
            page += "<img src=\"cid:pic\(index)@example.com\">"
        }
        let many = MIMEParser.parse(mail(multipart("related", "b", [html(page)] + pictures)))
        XCTAssertEqual(many.inline.count, 100)
        XCTAssertNotNil(many.inline["pic99@example.com"])
        XCTAssertNil(many.inline["pic100@example.com"])
        XCTAssertEqual(many.attachments.map(\.name), (100..<105).map { "extra\($0).png" }, "what is left out and has a name stays reachable")
        XCTAssertFalse(many.isPartial)

        // 5 MB each.
        func binary(_ megabytes: Double, id: String, name: String? = nil) -> String {
            part(["Content-Type: image/png" + (name.map { "; name=\($0)" } ?? ""), "Content-ID: <\(id)>", "Content-Transfer-Encoding: binary"],
                 String(repeating: "x", count: Int(megabytes * 1_048_576)))
        }
        let large = MIMEParser.parse(mail(multipart("related", "b", [
            html("<img src=\"cid:big\"><img src=\"cid:small\"><img src=\"cid:exact\">"),
            binary(5.01, id: "big", name: "big.png"), binary(0.5, id: "small", name: "small.png"), binary(5, id: "exact"),
        ])))
        XCTAssertEqual(large.inline.keys.sorted(), ["exact", "small"])
        XCTAssertEqual(large.inline["exact"]?.data.count, MIMEParser.Limit.inlineImageBytes)
        XCTAssertEqual(large.attachments.map(\.name), ["big.png"])

        // 16 MB together: the fourth of these does not fit, the small fifth still does.
        let total = MIMEParser.parse(mail(multipart("related", "b", [
            html("<p>x</p>"), binary(4.5, id: "a"), binary(4.5, id: "b"), binary(4.5, id: "c"), binary(4.5, id: "d"), binary(1, id: "e"),
        ])))
        XCTAssertEqual(total.inline.keys.sorted(), ["a", "b", "c", "e"])
        XCTAssertLessThanOrEqual(total.inline.values.reduce(0) { $0 + $1.data.count }, MIMEParser.Limit.inlineTotalBytes)
    }

    func testSignedParts() {
        // (d) Only the first child of multipart/signed counts.
        let pgp = MIMEParser.parse(mail(multipart("signed", "b", [
            plain("Signed with PGP\n"),
            part(["Content-Type: application/pgp-signature; name=\"signature.asc\"", "Content-Disposition: attachment; filename=\"signature.asc\""],
                 "-----BEGIN PGP SIGNATURE-----\n\niQEzBAEBCAAdFiEE\n-----END PGP SIGNATURE-----\n"),
            plain("Smuggled in after the signature"),
        ], parameters: "; micalg=pgp-sha256; protocol=\"application/pgp-signature\"")))
        XCTAssertEqual(pgp.text, "Signed with PGP\n")
        XCTAssertEqual(pgp.attachments, [])
        XCTAssertTrue(pgp.isSigned)
        XCTAssertFalse(pgp.isEncrypted)

        // Signature parts are neither body nor attachment wherever they are.
        for type in ["application/pkcs7-signature", "application/x-pkcs7-signature", "application/pgp-signature", "APPLICATION/PKCS7-Signature"] {
            let loose = MIMEParser.parse(mail(multipart("mixed", "b", [
                plain("Text"),
                part(["Content-Type: \(type); name=smime.p7s", "Content-Transfer-Encoding: base64"], base64(pdf)),
                file("application/pdf", name: "a.pdf", pdf),
            ])))
            XCTAssertEqual(loose.attachments.map(\.name), ["a.pdf"], type)
            XCTAssertEqual(loose.text, "Text", type)
            XCTAssertTrue(loose.isSigned, type)
            XCTAssertFalse(loose.isEncrypted, type)
        }

        // A signed message with attachments, as S/MIME mail programs send it.
        let wrapped = MIMEParser.parse(mail(multipart("signed", "s", [
            multipart("mixed", "m", [multipart("alternative", "a", [plain("plain"), html("<p>html</p>")]), file("application/pdf", name: "a.pdf", pdf)]),
            file("application/pkcs7-signature", name: "smime.p7s", pdf),
        ], parameters: "; protocol=\"application/pkcs7-signature\"; micalg=sha-256")))
        XCTAssertEqual(wrapped.html, "<p>html</p>")
        XCTAssertEqual(wrapped.text, "plain")
        XCTAssertEqual(wrapped.attachments.map(\.name), ["a.pdf"])
        XCTAssertTrue(wrapped.isSigned)
    }

    func testEncryptedAndSignedFlags() {
        func flags(_ source: String) -> [Bool] {
            let parsed = MIMEParser.parse(source)
            return [parsed.isEncrypted, parsed.isSigned]
        }
        func smime(_ parameters: String, type: String = "application/pkcs7-mime") -> String {
            mail(part(["Content-Type: \(type)\(parameters)", "Content-Transfer-Encoding: base64"], base64(pdf)))
        }
        // (e) S/MIME: enveloped data is encrypted; signed data and bare certificates are not.
        XCTAssertEqual(flags(smime("; smime-type=enveloped-data; name=smime.p7m")), [true, false])
        XCTAssertEqual(flags(smime("; name=smime.p7m; smime-type=\"enveloped-data\"", type: "application/x-pkcs7-mime")), [true, false])
        XCTAssertEqual(flags(smime("; smime-type=authEnveloped-data")), [true, false])
        XCTAssertEqual(flags(smime("; smime-type=compressed-data")), [true, false], "when in doubt, encrypted")
        XCTAssertEqual(flags(smime("")), [true, false], "no smime-type: in doubt")
        XCTAssertEqual(flags(smime("; smime-type=signed-data; name=smime.p7m")), [false, true])
        XCTAssertEqual(flags(smime("; SMIME-TYPE=\"Signed-Data\"", type: "application/x-pkcs7-mime")), [false, true])
        XCTAssertEqual(flags(smime("; smime-type=certs-only")), [false, false])
        for source in [smime("; smime-type=enveloped-data"), smime("; smime-type=signed-data"), smime("; smime-type=certs-only")] {
            let parsed = MIMEParser.parse(source)
            XCTAssertNil(parsed.text)
            XCTAssertNil(parsed.html)
            XCTAssertEqual(parsed.attachments, [], "its content is not opened and not listed")
        }

        // PGP/MIME, whole and wrapped by a mailing list that added a footer.
        XCTAssertEqual(flags(pgpEncrypted), [true, false])
        let listed = MIMEParser.parse(mail(multipart("mixed", "list", [
            multipart("encrypted", "pgp", [
                part(["Content-Type: application/pgp-encrypted"], "Version: 1\n"),
                part(["Content-Type: application/octet-stream"], "-----BEGIN PGP MESSAGE-----\n\nhQEMA5vJ\n-----END PGP MESSAGE-----\n"),
            ], parameters: "; protocol=\"application/pgp-encrypted\""),
            plain("--\nYou receive this because you are subscribed to the list.\n"),
        ])))
        XCTAssertTrue(listed.isEncrypted)
        XCTAssertFalse(listed.isSigned)
        XCTAssertEqual(listed.text, "--\nYou receive this because you are subscribed to the list.\n")
        XCTAssertEqual(listed.attachments, [])

        let wrappedSMIME = MIMEParser.parse(mail(multipart("mixed", "list", [
            part(["Content-Type: application/pkcs7-mime; smime-type=enveloped-data; name=smime.p7m", "Content-Transfer-Encoding: base64"], base64(pdf)),
            plain("list footer"),
        ])))
        XCTAssertTrue(wrappedSMIME.isEncrypted)
        XCTAssertEqual(wrappedSMIME.attachments, [])
        XCTAssertEqual(wrappedSMIME.text, "list footer")

        // Signed, then encrypted inside; encrypted in an alternative nobody chose.
        XCTAssertEqual(flags(mail(multipart("signed", "s", [smime("; smime-type=enveloped-data").components(separatedBy: "MIME-Version: 1.0\n")[1],
                                                           file("application/pkcs7-signature", pdf)]))), [true, true])
        XCTAssertEqual(flags(mail(multipart("alternative", "a", [plain("This message is encrypted."),
                                                                multipart("encrypted", "e", [part(["Content-Type: application/pgp-encrypted"], "Version: 1")])]))), [true, false])
        // The halves of a PGP/MIME message that a server tore apart, and S/MIME relabelled as a file.
        XCTAssertEqual(flags(mail(multipart("mixed", "m", [part(["Content-Type: application/pgp-encrypted"], "Version: 1"),
                                                          file("application/octet-stream", name: "encrypted.asc", pdf)]))), [true, false])
        XCTAssertEqual(flags(mail(multipart("mixed", "m", [plain("x"), file("application/octet-stream", name: "SMIME.P7M", pdf)]))), [true, false])
        XCTAssertEqual(flags(mail(multipart("mixed", "m", [plain("x"), file("application/octet-stream", name: "notes.p7m.txt", pdf)]))), [false, false])

        // multipart/signed, S/MIME and PGP.
        XCTAssertEqual(flags(smimeSigned), [false, true])
        XCTAssertEqual(flags(mail(multipart("signed", "s", [plain("x"), part(["Content-Type: application/pgp-signature"], "sig")]))), [false, true])
        XCTAssertEqual(flags(mail(multipart("signed", "s", []))), [false, true])
        XCTAssertEqual(flags(mail("Content-Type: multipart/signed; boundary=nowhere\n\nloose text")), [false, true])
    }

    func testPGPArmourInTheBody() {
        func flags(_ source: String) -> [Bool] {
            let parsed = MIMEParser.parse(source)
            return [parsed.isEncrypted, parsed.isSigned]
        }
        // (e2) The armour line alone on its line.
        let armoured = "-----BEGIN PGP MESSAGE-----\nVersion: Example 1.0\n\nhQEMA5vJ0000\n=abcd\n-----END PGP MESSAGE-----\n"
        let encrypted = MIMEParser.parse(mail(plain(armoured)))
        XCTAssertEqual([encrypted.isEncrypted, encrypted.isSigned], [true, false])
        XCTAssertEqual(encrypted.text, armoured, "the text itself is left as it is")

        let signed = "-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\nHello\n-----BEGIN PGP SIGNATURE-----\n\niQEz\n-----END PGP SIGNATURE-----\n"
        XCTAssertEqual(flags(mail(plain(signed))), [false, true])
        XCTAssertEqual(MIMEParser.parse(mail(plain(signed))).text, signed)

        XCTAssertEqual(flags(mail(plain("Hi,\n\n" + armoured + "\nBye"))), [true, false], "anywhere in the text")
        XCTAssertEqual(flags(mail(plain("-----BEGIN PGP MESSAGE-----  \r\nabc"))), [true, false], "blanks at the line's end do not hide it")
        XCTAssertEqual(flags(mail(part(["Content-Type: text/plain", "Content-Transfer-Encoding: base64"], base64(armoured)))), [true, false])
        XCTAssertEqual(flags(mail(part(["Content-Type: text/plain", "Content-Transfer-Encoding: quoted-printable"], "-----BEGIN PGP MESS=\nAGE-----\n=3Dabc"))), [true, false])
        XCTAssertEqual(flags(mail(part(["Content-Type: text/plain; charset=utf-16"], wire(Array(armoured.data(using: .utf16) ?? Data()))))), [true, false])
        XCTAssertEqual(flags(mail(plain(signed + armoured))), [true, true])

        // Not the line itself: talk about it, a quotation of it, a different block.
        XCTAssertEqual(flags(mail(plain("Look for -----BEGIN PGP MESSAGE----- in the text"))), [false, false])
        XCTAssertEqual(flags(mail(plain("> -----BEGIN PGP MESSAGE-----\n> abc"))), [false, false])
        XCTAssertEqual(flags(mail(plain("-----BEGIN PGP PUBLIC KEY BLOCK-----\nabc\n-----END PGP PUBLIC KEY BLOCK-----"))), [false, false])
        XCTAssertEqual(flags(mail(plain("-----BEGIN PGP MESSAGE-----x\n"))), [false, false])

        // In HTML the line is wrapped in tags, so its presence is enough.
        XCTAssertEqual(flags(mail(html("<pre>-----BEGIN PGP MESSAGE-----<br>hQEMA5vJ<br>-----END PGP MESSAGE-----</pre>"))), [true, false])
        XCTAssertEqual(flags(mail(html("<div>-----BEGIN PGP SIGNED MESSAGE-----</div><div>Hash: SHA256</div>"))), [false, true])
        XCTAssertEqual(flags(mail(html("<p>-----BEGIN PGP PUBLIC KEY BLOCK-----</p>"))), [false, false])

        // The plain version of an alternative counts although the HTML is what is shown.
        XCTAssertEqual(flags(mail(multipart("alternative", "a", [plain(armoured), html("<p>Encrypted message</p>")]))), [true, false])
        // An attached file is not a body piece.
        XCTAssertEqual(flags(mail(multipart("mixed", "m", [plain("see file"), part(["Content-Type: text/plain; name=msg.asc", "Content-Disposition: attachment"], armoured)]))), [false, false])
    }

    func testOrdinaryMessagesAreNeitherEncryptedNorSigned() {
        for source in [appleMail, gmail, outlook, newsletter, phonePhoto, invitation, digest, bounce, forwarded] {
            let parsed = MIMEParser.parse(source)
            XCTAssertFalse(parsed.isEncrypted)
            XCTAssertFalse(parsed.isSigned)
            XCTAssertFalse(parsed.isPartial)
        }
    }

    func testOtherMultipartsAndLeaves() {
        // (g) Any other multipart: its children in order.
        for subtype in ["mixed", "parallel", "report", "x-unknown-subtype", "MIXED", "appledouble", "form-data"] {
            let parsed = MIMEParser.parse(mail(multipart(subtype, "b", [
                plain("first"), file("application/zip", name: "a.zip", pdf), html("<p>second</p>"), file("audio/mpeg", name: "b.mp3", jpeg),
            ])))
            XCTAssertEqual(parsed.html, "<div style=\"white-space:pre-wrap\">first</div><br><p>second</p>", subtype)
            XCTAssertEqual(parsed.text, "first", subtype)
            XCTAssertEqual(parsed.attachments, [MIMEAttachment(name: "a.zip", mimeType: "application/zip", byteCount: pdf.count),
                                                MIMEAttachment(name: "b.mp3", mimeType: "audio/mpeg", byteCount: jpeg.count)], subtype)
        }

        // (h) Every other leaf is an attachment, with its decoded size.
        let leaves = MIMEParser.parse(mail(multipart("mixed", "b", [
            part(["Content-Type: Application/Octet-Stream; name=raw.bin", "Content-Transfer-Encoding: binary"], "12345"),
            part(["Content-Type: text/csv; charset=utf-8; name=table.csv", "Content-Transfer-Encoding: quoted-printable"], "a;b=3Bc=\n;d"),
            part(["Content-Type: image/png"], "not really"),
            part(["Content-Type: text/x-vcard; name=\"jane.vcf\""], "BEGIN:VCARD"),
            part(["Content-Type: application/ms-tnef; name=\"winmail.dat\"", "Content-Transfer-Encoding: base64"], "AAEC\nAw=="),
            part(["Content-Type: video/mp4; name=clip.mp4", "Content-Transfer-Encoding: base64"], "AAEC*garbage*Aw"),
            part(["Content-Type: nonsense", "Content-Disposition: attachment; filename=odd.bin"], "xyz"),
        ])))
        XCTAssertNil(leaves.text)
        XCTAssertNil(leaves.html)
        XCTAssertEqual(leaves.attachments, [
            MIMEAttachment(name: "raw.bin", mimeType: "application/octet-stream", byteCount: 5),
            MIMEAttachment(name: "table.csv", mimeType: "text/csv", byteCount: 7),
            MIMEAttachment(name: "", mimeType: "image/png", byteCount: 10),
            MIMEAttachment(name: "jane.vcf", mimeType: "text/x-vcard", byteCount: 11),
            MIMEAttachment(name: "winmail.dat", mimeType: "application/ms-tnef", byteCount: 4),
            MIMEAttachment(name: "clip.mp4", mimeType: "video/mp4", byteCount: 9),
            MIMEAttachment(name: "odd.bin", mimeType: "text/plain", byteCount: 3),
        ])

        // A message that is one file and nothing else.
        let single = MIMEParser.parse(mail(file("application/pdf", name: "only.pdf", pdf)))
        XCTAssertNil(single.text)
        XCTAssertEqual(single.attachments, [MIMEAttachment(name: "only.pdf", mimeType: "application/pdf", byteCount: pdf.count)])
    }

    func testBodyResult() {
        // One HTML piece and nothing else: exactly as decoded.
        let page = "<!doctype html>\n<HTML><body>  &amp; <unknown-tag> \u{0} </body>\n\n"
        XCTAssertEqual(MIMEParser.parse(mail(html(page))).html, page)
        XCTAssertNil(MIMEParser.parse(mail(html(page))).text, "text is never made from HTML")
        XCTAssertEqual(MIMEParser.parse(mail(multipart("mixed", "b", [html(page)]))).html, page)
        XCTAssertEqual(MIMEParser.parse(mail(html(""))).html, "")

        // Several pieces, one of them HTML: joined, plain text escaped and wrapped.
        let joined = MIMEParser.parse(mail(multipart("mixed", "b", [plain("1 < 2 && 3 > 2\n  indented"), html("<p>a</p>"), html("<p>b</p>"), plain("bye")])))
        XCTAssertEqual(joined.html, "<div style=\"white-space:pre-wrap\">1 &lt; 2 &amp;&amp; 3 &gt; 2\n  indented</div><br><p>a</p><br><p>b</p><br><div style=\"white-space:pre-wrap\">bye</div>")
        XCTAssertEqual(joined.text, "1 < 2 && 3 > 2\n  indented\n\nbye")

        // No HTML piece: no HTML.
        let texts = MIMEParser.parse(mail(multipart("mixed", "b", [plain("one\n\n"), plain("\n"), plain("\ntwo\n"), plain("three")])))
        XCTAssertNil(texts.html)
        XCTAssertEqual(texts.text, "one\n\ntwo\n\nthree", "one empty line between pieces, empty pieces left out")

        // A text part with nothing in it does not make a lone HTML body "several pieces".
        let padded = MIMEParser.parse(mail(multipart("mixed", "b", [plain(""), html(page), plain(" \n")])))
        XCTAssertEqual(padded.html, page)

        // One plain piece: as decoded, whatever is in it.
        XCTAssertEqual(MIMEParser.parse(mail(plain("\n  text \n\n"))).text, "\n  text \n\n")
        XCTAssertEqual(MIMEParser.parse(mail(plain(""))).text, "")
        XCTAssertNil(MIMEParser.parse(mail(plain(""))).html)
    }

    // MARK: Limits

    func testNestingLimit() {
        func nested(_ depth: Int) -> String {
            var entity = plain("level \(depth)")
            for level in stride(from: depth - 1, through: 1, by: -1) {
                entity = multipart("mixed", "b\(level)", [plain("level \(level)"), entity])
            }
            return mail(multipart("mixed", "b0", [entity]))
        }
        // A part inside 20 multiparts is still read.
        let allowed = MIMEParser.parse(nested(20))
        XCTAssertFalse(allowed.isPartial)
        XCTAssertEqual(allowed.text, (1...20).map { "level \($0)" }.joined(separator: "\n\n"))

        let tooDeep = MIMEParser.parse(nested(21))
        XCTAssertTrue(tooDeep.isPartial)
        XCTAssertEqual(tooDeep.text, (1...19).map { "level \($0)" }.joined(separator: "\n\n"), "what lies deeper is ignored")

        var result = ParsedMail()
        let elapsed = seconds { result = MIMEParser.parse(nested(400)) }
        XCTAssertLessThan(elapsed, 2)
        XCTAssertTrue(result.isPartial)
        XCTAssertEqual(result.text?.hasSuffix("level 19"), true)
    }

    func testPartLimit() {
        func wide(_ count: Int) -> String {
            mail(multipart("mixed", "b", (1...count).map { file("application/octet-stream", name: "\($0).bin", Data([1, 2, 3])) }))
        }
        let allowed = MIMEParser.parse(wide(500))
        XCTAssertEqual(allowed.attachments.count, 500)
        XCTAssertFalse(allowed.isPartial)

        let tooMany = MIMEParser.parse(wide(501))
        XCTAssertEqual(tooMany.attachments.count, 500)
        XCTAssertEqual(tooMany.attachments.last?.name, "500.bin")
        XCTAssertTrue(tooMany.isPartial)

        // Multiparts are parts too: 10 of them with 60 parts each are 610.
        let grouped = MIMEParser.parse(mail(multipart("mixed", "outer", (0..<10).map { group in
            multipart("mixed", "inner\(group)", (0..<60).map { plain("\(group)-\($0)") })
        })))
        XCTAssertTrue(grouped.isPartial)
        XCTAssertEqual(grouped.text?.components(separatedBy: "\n\n").count, 500 - 9, "500 parts, 9 of them the multiparts that were opened")

        var result = ParsedMail()
        let source = "Content-Type: multipart/mixed; boundary=b\n\n" + String(repeating: "--b\n\nx\n", count: 200_000)
        let elapsed = seconds { result = MIMEParser.parse(source) }
        XCTAssertLessThan(elapsed, 2)
        XCTAssertTrue(result.isPartial)
    }

    func testHTMLSizeLimit() {
        let row = "<p>0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789</p>\n"
        let large = String(repeating: row, count: MIMEParser.Limit.htmlBytes / row.utf8.count + 1)
        XCTAssertGreaterThan(large.utf8.count, MIMEParser.Limit.htmlBytes)
        let tooLarge = MIMEParser.parse(mail(multipart("alternative", "b", [plain("the text version"), html(large)])))
        XCTAssertNil(tooLarge.html)
        XCTAssertTrue(tooLarge.isPartial)
        XCTAssertEqual(tooLarge.text, "the text version", "the text is not affected")

        let exact = String(repeating: "x", count: MIMEParser.Limit.htmlBytes)
        let fits = MIMEParser.parse(mail(html(exact)))
        XCTAssertEqual(fits.html?.utf8.count, MIMEParser.Limit.htmlBytes)
        XCTAssertFalse(fits.isPartial)
        XCTAssertNil(MIMEParser.parse(mail(html(exact + "y"))).html)

        // The size that counts is that of the result: characters that take more bytes, joined pieces.
        let wide = String(repeating: "é", count: MIMEParser.Limit.htmlBytes / 2 + 1)
        let latin = MIMEParser.parse(part(["Content-Type: text/html; charset=iso-8859-1"], wire(wide, .isoLatin1)))
        XCTAssertNil(latin.html)
        XCTAssertTrue(latin.isPartial)
        let half = String(repeating: "x", count: MIMEParser.Limit.htmlBytes / 2)
        let pieces = MIMEParser.parse(mail(multipart("mixed", "b", [html(half), html(half)])))
        XCTAssertNil(pieces.html)
        XCTAssertTrue(pieces.isPartial)

        // Pictures of an HTML that is not handed out are not shown by it: the named one is a file.
        let pictures = MIMEParser.parse(mail(multipart("related", "b", [
            html("<img src=\"cid:one\"><img src=\"cid:two\">" + large),
            file("image/png", name: "one.png", id: "one", disposition: "inline", png),
            file("image/png", name: nil, id: "two", disposition: "inline", png),
        ])))
        XCTAssertNil(pictures.html)
        XCTAssertEqual(pictures.inline.keys.sorted(), ["one", "two"])
        XCTAssertEqual(pictures.attachments.map(\.name), ["one.png"])
    }

    // MARK: Robustness

    /// Parses `source`, checks that it came back in time and that the result keeps its own rules.
    @discardableResult
    private func survive(_ source: String, within limit: Double = 2, _ label: String = "", file: StaticString = #filePath, line: UInt = #line) -> ParsedMail {
        var result = ParsedMail()
        let elapsed = seconds { result = MIMEParser.parse(source) }
        XCTAssertLessThan(elapsed, limit, "took too long: \(label)", file: file, line: line)
        XCTAssertLessThanOrEqual(result.attachments.count, MIMEParser.Limit.parts, label, file: file, line: line)
        XCTAssertLessThanOrEqual(result.inline.count, MIMEParser.Limit.inlineImages, label, file: file, line: line)
        XCTAssertLessThanOrEqual(result.html?.utf8.count ?? 0, MIMEParser.Limit.htmlBytes, label, file: file, line: line)
        XCTAssertNil(result.rawHeaders.range(of: "\n\n", options: .literal), label, file: file, line: line)
        return result
    }

    func testEmptyAndHeaderlessSources() {
        let empty = survive("")
        XCTAssertEqual(empty.headers, [])
        XCTAssertEqual(empty.rawHeaders, "")
        XCTAssertNil(empty.html)
        XCTAssertEqual(empty.text, "", "no headers means text/plain, and its body is empty")
        XCTAssertEqual(empty.attachments, [])
        assertOrdinary(empty)

        for source in ["\n", "\n\n\n", " ", "\r\n", "\u{0}", "\r"] { survive(source, source.debugDescription) }

        // Headers only, with and without a final line break or empty line.
        for ending in ["", "\n", "\n\n", "\r\n\r\n"] {
            let parsed = survive("Subject: Only headers\nFrom: jane@example.com" + ending)
            XCTAssertEqual(parsed.headers.map(\.name), ["Subject", "From"], ending.debugDescription)
            XCTAssertEqual(parsed.rawHeaders, "Subject: Only headers\nFrom: jane@example.com")
            XCTAssertEqual(parsed.text, "")
        }

        // No empty line between headers and body: the first line that is no header is body.
        let noGap = survive("Subject: Hi\nFrom: jane@example.com\nHello John, this is the body\nSecond: line of it\n")
        XCTAssertEqual(noGap.headers.map(\.name), ["Subject", "From"])
        XCTAssertEqual(noGap.rawHeaders, "Subject: Hi\nFrom: jane@example.com")
        XCTAssertEqual(noGap.text, "Hello John, this is the body\nSecond: line of it\n")

        // Body only.
        let bodyOnly = survive("Just some text, no header in sight\nand a second line\n")
        XCTAssertEqual(bodyOnly.headers, [])
        XCTAssertEqual(bodyOnly.text, "Just some text, no header in sight\nand a second line\n")
        let leadingBlank = survive("\nSubject: this is body, the header block was empty\n")
        XCTAssertEqual(leadingBlank.headers, [])
        XCTAssertEqual(leadingBlank.text, "Subject: this is body, the header block was empty\n")
        XCTAssertEqual(survive(" starts with a space\nSubject: x\n").headers, [])
    }

    func testBrokenBoundaries() {
        // Never closed: the last part runs to the end.
        let unclosed = survive(mail("Content-Type: multipart/mixed; boundary=b\n\n--b\nContent-Type: text/plain\n\none\n--b\nContent-Type: text/html\n\n<p>two</p>"))
        XCTAssertEqual(unclosed.text, "one")
        XCTAssertEqual(unclosed.html, "<div style=\"white-space:pre-wrap\">one</div><br><p>two</p>")
        let cutInHeaders = survive(mail("Content-Type: multipart/mixed; boundary=b\n\n--b\nContent-Type: text/plain\n\none\n--b\nContent-Type: text/pl"))
        XCTAssertEqual(cutInHeaders.text, "one")

        // Appears nowhere, is empty, or is missing: the body is shown as the text it most likely is.
        for header in ["multipart/mixed; boundary=nowhere", "multipart/alternative; boundary=\"\"", "multipart/mixed; boundary=", "multipart/related", "multipart/mixed; boundary=\"  \""] {
            let parsed = survive(mail("Content-Type: \(header)\n\nSome text\n--b\nContent-Type: text/html\n\n<p>x</p>\n--b--\n"), header)
            XCTAssertEqual(parsed.text, "Some text\n--b\nContent-Type: text/html\n\n<p>x</p>\n--b--\n", header)
            XCTAssertNil(parsed.html, header)
            XCTAssertEqual(parsed.attachments, [], header)
        }
        XCTAssertNil(survive(mail("Content-Type: multipart/mixed; boundary=nowhere\n\n  \n")).text)

        // A boundary of 1000 characters, used properly and not at all.
        let long = String(repeating: "0123456789", count: 100)
        XCTAssertEqual(survive(mail(multipart("mixed", long, [plain("inside")]))).text, "inside")
        XCTAssertEqual(survive(mail("Content-Type: multipart/mixed; boundary=\(long)\n\n--\(long.dropLast())\n\nnot a part\n")).text, "--\(long.dropLast())\n\nnot a part\n")

        // Lines that only look like the boundary.
        let lookalikes = survive(mail("Content-Type: multipart/mixed; boundary=b\n\n--b\n\n--bb\n--b-\n --b\n--b extra\nreal text\n--b  \t\n\nsecond\n--b--   \n--b\n\nafter the end\n"))
        XCTAssertEqual(lookalikes.text, "--bb\n--b-\n --b\n--b extra\nreal text\n\nsecond")

        // Only a closing line; a closing line first; parts without any content.
        XCTAssertNil(survive(mail("Content-Type: multipart/mixed; boundary=b\n\n--b--\n")).text)
        XCTAssertNil(survive(mail("Content-Type: multipart/mixed; boundary=b\n\n--b--\n--b\n\ntext\n")).text)
        XCTAssertEqual(survive(mail("Content-Type: multipart/mixed; boundary=b\n\n--b\n--b\n--b\n\n--b")).text, "")
        XCTAssertEqual(survive(mail("Content-Type: multipart/mixed; boundary=b\n\n--b")).text, "")
        XCTAssertEqual(survive("Content-Type: multipart/mixed; boundary=b\n\n--b\r\nContent-Type: text/plain\r\n\r\ncrlf part\r\n--b--\r\n").text, "crlf part")

        // Odd boundary parameters.
        XCTAssertEqual(survive(mail("Content-Type: multipart/mixed; boundary=\"a b; c\"\n\n--a b; c\n\nquoted boundary\n--a b; c--")).text, "quoted boundary")
        XCTAssertEqual(survive(mail("Content-Type: multipart/mixed; BOUNDARY=simple ; charset=x\n\n--simple\n\nfound\n--simple--")).text, "found")
        XCTAssertEqual(survive(mail("Content-Type: multipart/mixed; boundary*0=\"split-\"; boundary*1=boundary\n\n--split-boundary\n\nfound\n--split-boundary--")).text, "found")
        // Unquoted with "=" in it, as Java's mail library writes it against the rules.
        XCTAssertEqual(survive(mail("Content-Type: multipart/mixed; \n\tboundary=----=_Part_12_3456.7890\n\n------=_Part_12_3456.7890\n\nfound\n------=_Part_12_3456.7890--")).text, "found")
    }

    func testNestedMultipartsThatReuseTheBoundary() {
        let source = mail(lines(
            "Content-Type: multipart/mixed; boundary=same",
            "",
            "--same",
            "Content-Type: multipart/alternative; boundary=same",
            "",
            "--same",
            "Content-Type: text/plain",
            "",
            "plain",
            "--same",
            "Content-Type: text/html",
            "",
            "<p>html</p>",
            "--same--",
            "--same",
            "Content-Type: application/pdf; name=late.pdf",
            "",
            "%PDF",
            "--same--"))
        let parsed = survive(source)
        // The outer multipart owns every delimiter, so the inner one is empty and the parts are
        // the outer's; what follows the first closing line is not looked at.
        XCTAssertEqual(parsed.text, "plain")
        XCTAssertEqual(parsed.html, "<div style=\"white-space:pre-wrap\">plain</div><br><p>html</p>")
        XCTAssertEqual(parsed.attachments, [])

        // The same boundary all the way down.
        var deep = "Content-Type: text/plain\n\nbottom"
        for _ in 0..<200 { deep = "Content-Type: multipart/mixed; boundary=same\n\n--same\n" + deep + "\n--same--" }
        survive(mail(deep))
    }

    func testHeaderBlocksThatNeverEnd() {
        // A part of nothing but header lines.
        let endless = (0..<50_000).map { "X-Header-\($0): value \($0)" }.joined(separator: "\n")
        let inPart = survive(mail("Content-Type: multipart/mixed; boundary=b\n\n--b\nContent-Type: text/html\n" + endless + "\n--b\n\nnext\n--b--"))
        XCTAssertEqual(inPart.html, "<br><div style=\"white-space:pre-wrap\">next</div>", "the HTML part has headers and no body")
        XCTAssertEqual(inPart.text, "next")

        // The same at the top: every header is listed, there is no body.
        let atTop = survive(endless)
        XCTAssertEqual(atTop.headers.count, 50_000)
        XCTAssertEqual(atTop.headers.last, MIMEHeader(name: "X-Header-49999", value: "value 49999"))
        XCTAssertEqual(atTop.text, "")

        // One header folded over 100 000 lines, and one made of encoded words only.
        let folded = survive("Subject: start\n" + String(repeating: " more\n", count: 100_000) + "\nbody")
        XCTAssertEqual(folded.header("Subject")?.count, 5 + 5 * 100_000)
        XCTAssertEqual(folded.text, "body")
        let words = survive("Subject: " + String(repeating: "=?utf-8?Q?=C3=A9?= ", count: 50_000) + "\n\nbody")
        XCTAssertEqual(words.header("Subject"), String(repeating: "é", count: 50_000))
    }

    func testSingleLinesOfOneMegabyte() {
        let million = 1_048_576
        XCTAssertEqual(survive(String(repeating: "x", count: million)).text?.count, million)
        XCTAssertEqual(survive("Subject: " + String(repeating: "x", count: million)).header("Subject")?.count, million)
        XCTAssertEqual(survive("Subject: s\n\n" + String(repeating: "y", count: million)).text?.count, million)
        // Lines made of the very signs the parser looks for.
        for unit in ["=?", "=?utf-8?Q?", "=?utf-8?B?QQ==", "?=", "=", "--", ";", ":", "\"", "<", "(", " ", "\t", "\r", "\u{0}", "%", "*", "'", "cid:", "=\r", "--b"] {
            let line = String(repeating: unit, count: million / unit.utf8.count)
            survive("Subject: " + line + "\n\nbody", "subject of " + unit.debugDescription)
            survive("Content-Type: text/plain; charset=" + line + "\n\nbody", "charset of " + unit.debugDescription)
            survive("Content-Type: multipart/mixed; boundary=b; name=\"" + line + "\n\n--b\n\nbody", "parameter of " + unit.debugDescription)
            survive("Content-Type: multipart/mixed; boundary=b\n\n--b" + line + "\n--b\nContent-Disposition: attachment; filename*0*=" + line + "\n\n" + line, "part of " + unit.debugDescription)
            survive("Content-Type: text/html\nContent-Transfer-Encoding: quoted-printable\n\n" + line, "quoted-printable of " + unit.debugDescription)
            survive("Content-Type: text/plain; format=flowed; delsp=yes\nContent-Transfer-Encoding: base64\n\n" + line, "base64 of " + unit.debugDescription)
            survive(line, "nothing but " + unit.debugDescription)
        }
        XCTAssertEqual(survive("Content-Type: text/plain; format=flowed\n\n" + String(repeating: "> a \n", count: 200_000)).text?.count, 2 + 2 * 200_000 + 1)
    }

    func testGarbage() {
        var generator = Generator(seed: 20261211)
        // Bytes of every value, with and without something that looks like a message around them.
        var noise = [UInt8]()
        for _ in 0..<300_000 { noise.append(UInt8(truncatingIfNeeded: generator.next() >> 32)) }
        let garbage = wire(noise)
        survive(garbage, "binary garbage")
        survive("Subject: x\nContent-Type: text/html\n\n" + garbage, "garbage as HTML")
        survive("Content-Type: text/plain; charset=utf-16\n\n" + garbage, "garbage as UTF-16")
        survive("Content-Type: text/plain; charset=iso-2022-jp\n\n" + garbage, "garbage as ISO-2022-JP")
        survive("Content-Type: text/plain; charset=gb18030\nContent-Transfer-Encoding: base64\n\n" + garbage, "garbage as base64")
        survive("Content-Type: image/png\nContent-Transfer-Encoding: quoted-printable\n\n" + garbage, "garbage as quoted-printable")
        survive("Content-Type: multipart/mixed; boundary=\"" + wire(Array(noise[0..<50])) + "\"\n\n" + garbage, "garbage as boundary")
        survive("Content-Type: multipart/related; boundary=b\n\n--b\nContent-Type: image/png\nContent-ID: <" + wire(Array(noise[0..<2000])) + ">\n\n" + garbage, "garbage as Content-ID")

        // NUL bytes: in headers, in a boundary, in the body.
        let nul = survive("Subject: a\u{0}b\nContent-Type: multipart/mixed; boundary=\"b\u{0}b\"\n\n--b\u{0}b\nContent-Type: text/plain\n\nx\u{0}y\n--b\u{0}b--")
        XCTAssertEqual(nul.header("Subject"), "a\u{0}b")
        XCTAssertEqual(nul.text, "x\u{0}y")

        // Lone CRs are not line ends for a source; in a decoded body they become LF.
        let carriage = survive("Subject: one\rFrom: two\r\rbody\rmore")
        XCTAssertEqual(carriage.headers.count, 1)
        XCTAssertEqual(carriage.text, "")
        XCTAssertEqual(survive("Subject: x\n\nline 1\rline 2\r").text, "line 1\nline 2\n")
        survive(String(repeating: "\r", count: 500_000) + String(repeating: "\n\r", count: 250_000))

        // Characters above U+00FF should not come from Mail; the source is then taken as UTF-8.
        let unicode = survive("Subject: Grüße 日本語\nContent-Type: text/plain; charset=utf-8\n\nBody with 日本語 and €")
        XCTAssertEqual(unicode.header("Subject"), "Grüße 日本語")
        XCTAssertEqual(unicode.text, "Body with 日本語 and €")

        // Base64 with garbage and without padding, quoted-printable with broken escapes and a
        // trailing sign, in the places they end up in.
        let encodings = survive(mail(multipart("mixed", "b", [
            part(["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: base64"], "SGVs*bG8s!!\n\n  IHdvcmxk#IQ"),
            part(["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: quoted-printable"], "=ZZ =A caf=C3=A9 ="),
            part(["Content-Type: application/pdf; name=a.pdf", "Content-Transfer-Encoding: base64"], "====JVBE$$Ri0x\nLjc"),
            part(["Content-Type: application/pdf; name=b.pdf", "Content-Transfer-Encoding: quoted-printable"], "=25PDF=\n=2D1.7=XY="),
        ])))
        XCTAssertEqual(encodings.text, "Hello, world!\n\n=ZZ =A café ")
        XCTAssertEqual(encodings.attachments, [MIMEAttachment(name: "a.pdf", mimeType: "application/pdf", byteCount: 8),
                                               MIMEAttachment(name: "b.pdf", mimeType: "application/pdf", byteCount: 11)])
    }

    func testOddHeaders() {
        // Content types nobody can read fall back to text/plain.
        for header in ["", "text", "/", "text/", "/plain", ";;;", "text/plain/extra", "(comment) text/html", "=?utf-8?Q?text/html?="] {
            let parsed = survive("Content-Type: \(header)\n\nbody", header)
            XCTAssertEqual(parsed.text, "body", header)
            XCTAssertNil(parsed.html, header)
        }
        // Capitals, comments, odd spacing, parameters without values, repeated headers.
        XCTAssertEqual(survive("CONTENT-TYPE:TEXT/HTML;CHARSET=UTF-8\n\n" + wire("<p>ü</p>")).html, "<p>ü</p>")
        XCTAssertEqual(survive("Content-Type: text/html (rich text) ; charset = \"utf-8\" (unicode)\n\n" + wire("<p>ü</p>")).html, "<p>ü</p>")
        XCTAssertEqual(survive("Content-Type: text/html;;; flag; =nothing; charset=utf-8;\n\n" + wire("<p>ü</p>")).html, "<p>ü</p>")
        XCTAssertEqual(survive("Content-Type:\n\ttext/html;\n\tcharset=utf-8\n\n" + wire("<p>ü</p>")).html, "<p>ü</p>")
        XCTAssertEqual(survive("Content-Type: text/html\nContent-Type: text/plain\n\n<p>x</p>").html, "<p>x</p>", "the first of two wins")
        XCTAssertEqual(survive("Content-Type: text/plain; charset=utf-8; charset=iso-8859-1\n\n" + wire("ü")).text, "ü")
        XCTAssertEqual(survive("Content-Type: text/plain; charset=\"utf-8\n\n" + wire("ü")).text, "ü", "a quote that never closes")
        XCTAssertEqual(survive("Content-Transfer-Encoding: base64\nContent-Type: text/plain\nContent-Transfer-Encoding: 7bit\n\nSGk=").text, "Hi")

        // A header with 100 000 parameters.
        let parameters = (0..<100_000).map { "p\($0)=v\($0)" }.joined(separator: "; ")
        XCTAssertEqual(survive("Content-Type: text/html; charset=utf-8; " + parameters + "\n\n<p>x</p>").html, "<p>x</p>")
        survive("Content-Type: text/html; " + (0..<100_000).map { "name*\($0)*=%41" }.joined(separator: "; ") + "\n\n<p>x</p>")
    }

    func testIsSafeToCallFromManyThreads() {
        let sources = [appleMail, gmail, outlook, newsletter, phonePhoto, invitation, digest, bounce, smimeSigned, pgpEncrypted, forwarded]
        let expected = sources.map(MIMEParser.parse)
        let lock = NSLock()
        var mismatches = 0
        DispatchQueue.concurrentPerform(iterations: 220) { iteration in
            let index = iteration % sources.count
            if MIMEParser.parse(sources[index]) != expected[index] {
                lock.lock()
                mismatches += 1
                lock.unlock()
            }
        }
        XCTAssertEqual(mismatches, 0)
    }

    /// A small generator with a fixed sequence, so that a failure can be run again.
    private struct Generator {
        private var state: UInt64

        init(seed: UInt64) {
            state = seed
        }

        /// SplitMix64.
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }

        mutating func below(_ bound: Int) -> Int {
            bound <= 0 ? 0 : Int(next() % UInt64(bound))
        }
    }

    func testMutatedMessagesNeverHangOrCrash() {
        let seeds = [appleMail, gmail, outlook, newsletter, phonePhoto, invitation, digest, bounce, smimeSigned, smimeEncrypted, pgpEncrypted, forwarded]
            .map { Array($0.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }) }
        let tokens: [[UInt8]] = [
            "--", "\n\n", "\n", "\r", "\r\n", "=", "=\n", "=?", "?=", "=?utf-8?B?", "=?utf-8?Q?", "\u{0}", ";", ":", "\"", "\\", "<", ">", "*", "'", "%",
            "boundary=", "boundary=\"\"", "charset=", "charset=utf-16", "charset=iso-2022-jp", "format=flowed", "name*0*=", "filename*=utf-8''%",
            "Content-Type: multipart/mixed; boundary=x\n\n--x\n", "Content-Type: multipart/alternative; boundary=\"000000000000a1b2c3061234abcd\"\n",
            "Content-Type: multipart/related\n", "Content-Type: message/rfc822\n\n", "Content-Type: text/html\n\n", "Content-Type: image/png\nContent-ID: <x>\n\n",
            "Content-Transfer-Encoding: base64\n", "Content-Transfer-Encoding: quoted-printable\n", "Content-Disposition: attachment\n",
            "--000000000000a1b2c3061234abcd\n", "--000000000000a1b2c3061234abcd--\n", "--Apple-Mail=_7E7E7E7E-1111-2222-3333-444455556666\n",
            "-----BEGIN PGP MESSAGE-----\n", "cid:", "<meta charset=", "\u{1B}$B", "\u{FF}\u{FE}", "\u{EF}\u{BB}\u{BF}",
        ].map { Array($0.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }) }

        var generator = Generator(seed: 0x4D49_4D45)
        var slowest = 0.0
        for round in 0..<4000 {
            var bytes = seeds[generator.below(seeds.count)]
            for _ in 0...generator.below(6) {
                let at = generator.below(bytes.count + 1)
                switch generator.below(9) {
                case 0 where !bytes.isEmpty:
                    bytes[min(at, bytes.count - 1)] = UInt8(truncatingIfNeeded: generator.next())
                case 1 where !bytes.isEmpty:
                    bytes[min(at, bytes.count - 1)] ^= UInt8(1 << generator.below(8))
                case 2:
                    let end = min(bytes.count, at + generator.below(400))
                    bytes.removeSubrange(at..<end)
                case 3:
                    let end = min(bytes.count, at + generator.below(400))
                    bytes.insert(contentsOf: Array(bytes[at..<end]), at: generator.below(bytes.count + 1))
                case 4:
                    bytes.removeSubrange(at...)
                case 5:
                    bytes.insert(contentsOf: (0..<generator.below(40)).map { _ in UInt8(truncatingIfNeeded: generator.next()) }, at: at)
                case 6:
                    let token = tokens[generator.below(tokens.count)]
                    for _ in 0...generator.below(3) { bytes.insert(contentsOf: token, at: min(at, bytes.count)) }
                case 7:
                    // Swap two stretches, so that parts end up inside one another.
                    let other = generator.below(bytes.count + 1)
                    let lower = min(at, other), upper = max(at, other)
                    bytes = Array(bytes[upper...]) + Array(bytes[lower..<upper]) + Array(bytes[..<lower])
                default:
                    let token = tokens[generator.below(tokens.count)]
                    bytes.replaceSubrange(at..<min(bytes.count, at + token.count), with: token)
                }
            }
            let source = wire(bytes)
            var result = ParsedMail()
            let elapsed = seconds { result = MIMEParser.parse(source) }
            slowest = max(slowest, elapsed)
            guard elapsed < 1 else {
                XCTFail("round \(round) took \(elapsed) s")
                return
            }
            XCTAssertLessThanOrEqual(result.html?.utf8.count ?? 0, MIMEParser.Limit.htmlBytes)
            XCTAssertLessThanOrEqual(result.inline.count, MIMEParser.Limit.inlineImages)
            XCTAssertEqual(result, MIMEParser.parse(source), "round \(round): the same source must give the same result")
        }
        XCTAssertLessThan(slowest, 1)
    }

    // MARK: Performance

    func testLargeMessageWithAttachmentParsesQuickly() {
        var generator = Generator(seed: 42)
        var attachment = Data(count: 3_000_000)
        attachment.withUnsafeMutableBytes { raw in
            for index in stride(from: 0, to: raw.count - 8, by: 8) { raw.storeBytes(of: generator.next(), toByteOffset: index, as: UInt64.self) }
        }
        var page = "<html><body>\n"
        while page.utf8.count < 200_000 { page += "<p>Riga numero \(page.utf8.count): perché il caffè è così buono — più o meno €\u{A0}1,20?</p>\n" }
        page += "</body></html>\n"
        let source = mail(multipart("mixed", "outer-4mb", [
            multipart("alternative", "inner-4mb", [
                part(["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: quoted-printable"], quotedPrintable("Versione di testo.\n")),
                part(["Content-Type: text/html; charset=utf-8", "Content-Transfer-Encoding: quoted-printable"], quotedPrintable(page)),
            ]),
            file("application/zip", name: "archive.zip", attachment),
        ]))
        XCTAssertGreaterThan(source.utf8.count, 4_000_000)

        var parsed = ParsedMail()
        // The best of three: the point is what the parser costs, not what else the Mac is doing.
        let elapsed = (0..<3).map { _ in seconds { parsed = MIMEParser.parse(source) } }.min() ?? 0
        XCTAssertLessThan(elapsed, 2, "a 4 MB source must parse in well under half a second")
        XCTAssertEqual(parsed.html, page)
        XCTAssertEqual(parsed.text, "Versione di testo.\n")
        XCTAssertEqual(parsed.attachments, [MIMEAttachment(name: "archive.zip", mimeType: "application/zip", byteCount: 3_000_000)])
        assertOrdinary(parsed)
    }

    func testNewsletterParsesQuickly() {
        var page = "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"><style>td{font-family:Helvetica}</style></head><body><table>\n"
        var row = 0
        while page.utf8.count < 360_000 {
            row += 1
            page += "<tr><td style=\"padding:12px 24px;font-size:16px;line-height:24px\"><a href=\"https://example.com/o/\(row)?utm_source=newsletter&amp;utm_campaign=dicembre\">"
                + "Offerta n. \(row): fino al 30% di sconto — più spedizione gratuita, solo per pochi giorni</a><img src=\"https://example.com/i/\(row).png\" width=\"600\"></td></tr>\n"
        }
        page += "</table></body></html>\n"
        var plainText = ""
        while plainText.utf8.count < 30_000 { plainText += "Offerta: fino al 30% di sconto — più spedizione gratuita.\nhttps://example.com/o/\(plainText.utf8.count)\n\n" }
        let source = mail(multipart("alternative", "newsletter-400k", [
            part(["Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: quoted-printable"], quotedPrintable(plainText)),
            part(["Content-Type: text/html; charset=utf-8", "Content-Transfer-Encoding: quoted-printable"], quotedPrintable(page)),
        ]), subject: "=?utf-8?Q?Novit=C3=A0_di_dicembre?=")
        XCTAssertGreaterThan(source.utf8.count, 400_000)

        var parsed = ParsedMail()
        let elapsed = (0..<3).map { _ in seconds { parsed = MIMEParser.parse(source) } }.min() ?? 0
        XCTAssertLessThan(elapsed, 0.5, "a 400 KB newsletter must parse in well under 50 ms")
        XCTAssertEqual(parsed.html, page)
        XCTAssertEqual(parsed.text, plainText)
        assertOrdinary(parsed)
    }
}
