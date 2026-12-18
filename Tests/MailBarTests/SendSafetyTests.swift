import XCTest
@testable import MailBar

/// What stands between a reply and Mail: the seal that keeps tests away from Mail, how an
/// answer (or the lack of one) is read, and the script helpers that compare texts.
final class SendSafetyTests: XCTestCase {
    private static let us = "\u{1F}"

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    // MARK: The seal

    func testTestsCannotReachMail() async {
        // Without the seal the calls below would reach Mail: then they are not made.
        guard MailBridge.isSealed else { return XCTFail("under test the bridge to Mail must be closed") }
        do {
            _ = try await MailBridge.reply(
                accountID: "A", mailID: 1, messageID: "<x@example.com>", toAll: false, text: "never",
                expected: ["ada@example.com"], mode: .send)
            XCTFail("a sealed bridge must refuse")
        } catch {
            XCTAssertEqual(error as? MailError, MailBridge.sealedError)
        }
        do {
            try await MailBridge.perform(.trash, accountID: "A", mailID: 1)
            XCTFail("a sealed bridge must refuse")
        } catch {
            XCTAssertEqual(error as? MailError, MailBridge.sealedError)
        }
    }

    // MARK: Reading what happened

    func testWhatTheSendScriptAnswers() {
        let us = Self.us
        XCTAssertEqual(MailBridge.parseReply("sent\n"), .sent)
        XCTAssertEqual(MailBridge.parseReply("checked"), .checked)
        XCTAssertEqual(MailBridge.parseReply("window\(us)filled"), .openedInMail(filled: true))
        XCTAssertEqual(MailBridge.parseReply("window\(us)plain"), .openedInMail(filled: true))
        XCTAssertEqual(MailBridge.parseReply("window\(us)empty"), .openedInMail(filled: false))
        XCTAssertEqual(MailBridge.parseReply("review\(us)original\(us)"), .notSent(.wrongMessage))
        XCTAssertEqual(MailBridge.parseReply("review\(us)text\(us)12/0"), .notSent(.text))
        XCTAssertEqual(
            MailBridge.parseReply("review\(us)recipients\(us)a@example.com\nb@example.com\n"),
            .notSent(.recipients(["a@example.com", "b@example.com"])))
        XCTAssertEqual(MailBridge.parseReply("review\(us)recipients\(us)"), .notSent(.recipients([])))
        XCTAssertEqual(
            MailBridge.parseReply("review\(us)sender\(us)Eve <eve@example.com>"),
            .notSent(.sender("Eve <eve@example.com>")))
        XCTAssertEqual(MailBridge.parseReply("review\(us)fill-error\(us)-1712"), .notSent(.preparing))
        XCTAssertEqual(MailBridge.parseReply("review\(us)held\(us)"), .held)
        XCTAssertEqual(MailBridge.parseReply("review\(us)send-error\(us)-1712"), .unknown)
        XCTAssertEqual(MailBridge.parseReply("review\(us)send-error\(us)quit"), .unknown)
        // Mail still lists a reply it may well have sent, and it does not show when put on
        // the screen: neither "held" (that would invite sending it again) nor "not sent".
        XCTAssertEqual(MailBridge.parseReply("review\(us)send-error\(us)unconfirmed"), .unknown)
        XCTAssertEqual(
            MailBridge.parseReply("review\(us)a reason from the future\(us)"), .unknown,
            "\"not sent\" is only said when it is certain")
        XCTAssertNil(MailBridge.parseReply(""))
        XCTAssertNil(MailBridge.parseReply("true"))
    }

    func testHowFarAReplyGot() {
        XCTAssertEqual(MailBridge.replyStage(nil), .nothingMade)
        XCTAssertEqual(MailBridge.replyStage(""), .nothingMade)
        XCTAssertEqual(MailBridge.replyStage("start\n"), .nothingMade)
        XCTAssertEqual(MailBridge.replyStage("start\ncreated 12\n"), .made(replyID: 12))
        XCTAssertEqual(MailBridge.replyStage("start\ncreated 0\n"), .made(replyID: nil))
        XCTAssertEqual(MailBridge.replyStage("start\ncreated\n"), .made(replyID: nil))
        XCTAssertEqual(MailBridge.replyStage("start\ncreated 12\nnotsent\n"), .decidedNotToSend)
        XCTAssertEqual(MailBridge.replyStage("start\ncreated 12\nsending\n"), .askedToSend)
        XCTAssertEqual(MailBridge.replyStage("start\ncreated 12\nsending\nheld\n"), .heldByMail)
        XCTAssertEqual(MailBridge.replyStage("start\ncreated 12\nsending\nsent\n"), .sent)
        // A line cut short while it was written says nothing; the stage before it holds.
        XCTAssertEqual(MailBridge.replyStage("start\ncreated 12\nsending\nse"), .askedToSend)
        XCTAssertEqual(MailBridge.replyStage("start\ncrea"), .nothingMade)
        XCTAssertEqual(MailBridge.replyStage("\u{0}\u{0}"), .nothingMade)
        // Mail was asked for the reply and the script stopped before it answered.
        XCTAssertEqual(MailBridge.replyStage("start\ncreating 3,5 .\n"), .mayHaveMade(known: [3, 5]))
        XCTAssertEqual(MailBridge.replyStage("start\ncreating - .\n"), .mayHaveMade(known: []))
        XCTAssertEqual(MailBridge.replyStage("start\ncreating 3,5"), .nothingMade, "cut short while it was written: Mail was not asked yet")
        XCTAssertEqual(MailBridge.replyStage("start\ncreating 3 .\nuncreated\n"), .nothingMade, "Mail said no")
        XCTAssertEqual(MailBridge.replyStage("start\ncreating 3 .\ncreated 4\n"), .made(replyID: 4))
        XCTAssertEqual(MailBridge.replyID(in: "start\ncreating 3 .\ncreated 4\nsending\n"), 4)
        XCTAssertNil(MailBridge.replyID(in: "start\ncreated 0\nsending\n"))
        XCTAssertNil(MailBridge.replyID(in: nil))
    }

    func testAScriptThatNeverAnsweredIsJudgedByHowFarItGot() async throws {
        guard MailBridge.isSealed else { return XCTFail("under test the bridge to Mail must be closed") }
        let failure = MailError.timedOut
        do {
            _ = try await MailBridge.outcome(afterFailure: failure, progress: "start\n")
            XCTFail("nothing was made: the error itself comes back")
        } catch {
            XCTAssertEqual(error as? MailError, .timedOut)
        }
        do {
            _ = try await MailBridge.outcome(afterFailure: failure, progress: nil)
            XCTFail("nothing was made: the error itself comes back")
        } catch {
            XCTAssertEqual(error as? MailError, .timedOut)
        }
        let made = try await MailBridge.outcome(afterFailure: failure, progress: "start\ncreated 7\n")
        XCTAssertEqual(made, .notSent(.stalled))
        let decided = try await MailBridge.outcome(afterFailure: failure, progress: "start\ncreated 7\nnotsent\n")
        XCTAssertEqual(decided, .notSent(.preparing))
        let asked = try await MailBridge.outcome(afterFailure: failure, progress: "start\ncreated 7\nsending\n")
        XCTAssertEqual(asked, .unknown, "once Mail was asked, only Mail knows")
        let held = try await MailBridge.outcome(afterFailure: failure, progress: "start\ncreated 7\nsending\nheld\n")
        XCTAssertEqual(held, .held)
        let sent = try await MailBridge.outcome(afterFailure: failure, progress: "start\ncreated 7\nsending\nsent\n")
        XCTAssertEqual(sent, .sent)
        let maybe = try await MailBridge.outcome(afterFailure: failure, progress: "start\ncreating 2 .\n")
        XCTAssertEqual(maybe, .notSent(.stalled), "Mail may still make the reply, but it was never asked to send")
        // What the script wrote down is gone with its folder: nobody knows how far it got.
        let lost = try await MailBridge.outcome(afterFailure: failure, progress: nil, folderIsGone: true)
        XCTAssertEqual(lost, .unknown, "\"not sent\" is only said when it is certain")
        do {
            _ = try await MailBridge.outcome(afterFailure: failure, progress: "start\n", folderIsGone: false)
            XCTFail("nothing was made: the error itself comes back")
        } catch {
            XCTAssertEqual(error as? MailError, .timedOut)
        }
    }

    func testAReplysTextIsHandedOverWithOneKindOfLineEnding() {
        XCTAssertEqual(MailBridge.plainLines("one\r\ntwo\rthree\u{2028}four\u{2029}five\u{85}six\nseven"),
                       "one\ntwo\nthree\nfour\nfive\nsix\nseven")
        XCTAssertEqual(MailBridge.plainLines("perché no? 👨‍👩‍👧\n\n> quoted"), "perché no? 👨‍👩‍👧\n\n> quoted")
        XCTAssertEqual(MailBridge.plainLines(""), "")
    }

    // MARK: A message MailBar could not read itself

    func testAnEncryptedMessageIsKnownByItsHeadersWhenItsSourceWasNotRead() throws {
        let us = Self.us
        func converted(_ contentType: String) -> String {
            let headers = ["From: Ada <ada@example.com>", "To: me@example.com", "Subject: contract", "Content-Type: " + contentType]
                .joined(separator: "\n")
            // to, cc, attachment names, all headers, the text as Mail gives it
            return ["me@example.com", "", "", headers, "The text Mail decrypted."].joined(separator: us)
        }
        let smime = try XCTUnwrap(MailBridge.parseDetail(converted("application/pkcs7-mime; smime-type=enveloped-data; name=\"smime.p7m\"")))
        XCTAssertEqual(smime.body, "The text Mail decrypted.")
        XCTAssertTrue(smime.isEncrypted, "it must not be answered here, nor quoted")
        XCTAssertTrue(try XCTUnwrap(MailBridge.parseDetail(converted("multipart/encrypted; protocol=\"application/pgp-encrypted\"; boundary=x"))).isEncrypted)
        XCTAssertFalse(try XCTUnwrap(MailBridge.parseDetail(converted("multipart/mixed; boundary=x"))).isEncrypted)

        XCTAssertTrue(MailBridge.saysEncrypted(contentType: "Application/X-PKCS7-MIME; name=smime.p7m"))
        XCTAssertTrue(MailBridge.saysEncrypted(contentType: "application/pkcs7-mime"), "said to be nothing else: taken for encrypted")
        XCTAssertFalse(MailBridge.saysEncrypted(contentType: "application/pkcs7-mime; smime-type=signed-data"), "signed, not encrypted")
        XCTAssertFalse(MailBridge.saysEncrypted(contentType: "multipart/signed; protocol=\"application/pkcs7-signature\""))
        XCTAssertFalse(MailBridge.saysEncrypted(contentType: "text/plain; charset=utf-8"))
        XCTAssertFalse(MailBridge.saysEncrypted(contentType: ""))
    }

    /// A message can be built so that MailBar finds nothing to show in it while Mail does:
    /// an encrypted part deeper down than MailBar looks, behind more parts than it counts.
    /// Mail's text is then all there is to show, and Mail decrypts. Those words are never
    /// quoted, or the next reply would send them back in the clear.
    func testWhatOnlyMailCouldReadIsNeverQuoted() throws {
        let us = Self.us
        let headers = "From: Mallory <mallory@example.com>\nTo: me@example.com\nSubject: hello\nContent-Type: multipart/mixed; boundary=x"
        let converted = try XCTUnwrap(MailBridge.parseDetail(["me@example.com", "", "", headers, "What Mail found, perhaps by decrypting."].joined(separator: us)))
        XCTAssertFalse(converted.isEncrypted, "nothing in its headers says so")
        let answer = MailBridge.SourceAnswer(size: 900, wasRepliedTo: true, isJunk: true, ownAddresses: ["me@example.com"], source: "the source")

        // An S/MIME part inside one multipart more than MailBar opens.
        var nested = "MIME-Version: 1.0\nFrom: Mallory <mallory@example.com>\nContent-Type: multipart/mixed; boundary=b0\n\n"
        let depth = MIMEParser.Limit.nesting + 1
        for level in 0..<depth {
            nested += "--b\(level)\nContent-Type: multipart/mixed; boundary=b\(level + 1)\n\n"
        }
        nested += "--b\(depth)\nContent-Type: application/pkcs7-mime; smime-type=enveloped-data; name=smime.p7m\nContent-Transfer-Encoding: base64\n\nMIAGCSqGSIb3DQEHA6CAMIACAQAxggE=\n--b\(depth)--\n"
        let parsed = MIMEParser.parse(nested)
        XCTAssertFalse(parsed.isEncrypted, "the premise: this one is not seen")
        XCTAssertNil(MailDetail(parsed: parsed, ownAddresses: [], wasRepliedTo: false), "and there is nothing MailBar can show")

        let shown = MailBridge.detail(fromMailsReading: converted, answer: answer, parsed: parsed)
        XCTAssertEqual(shown.body, "What Mail found, perhaps by decrypting.")
        XCTAssertTrue(shown.isUnchecked)
        XCTAssertFalse(shown.isAnsweredInMail, "it can be answered here, without the original")
        XCTAssertTrue(shown.isJunk)
        XCTAssertTrue(shown.wasRepliedTo)
        XCTAssertEqual(shown.ownAddresses, ["me@example.com"])

        // The same for a message whose source MailBar never got.
        XCTAssertTrue(MailBridge.detail(fromMailsReading: converted, answer: answer, parsed: nil).isUnchecked)
        // What MailBar did see of the source still counts.
        var encrypted = ParsedMail()
        encrypted.isEncrypted = true
        encrypted.isSigned = true
        let known = MailBridge.detail(fromMailsReading: converted, answer: answer, parsed: encrypted)
        XCTAssertTrue(known.isEncrypted)
        XCTAssertTrue(known.isSigned)
        XCTAssertTrue(known.isAnsweredInMail)
        // That a message marked this way is not quoted: ReplyFlowTests.
    }

    func testAHandoverFolderInUseIsNeverSwept() throws {
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appendingPathComponent("MailBarTests-" + UUID().uuidString)
        try manager.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: base) }
        // A reply whose script has been running for an hour (the Mac slept in between).
        let busy = base.appendingPathComponent(MailBridge.handoverPrefix + UUID().uuidString)
        try manager.createDirectory(at: busy, withIntermediateDirectories: false)
        try manager.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: busy.path)

        MailBridge.setHandover(busy.lastPathComponent, inUse: true)
        MailBridge.sweepHandoverFolders(in: base)
        XCTAssertTrue(manager.fileExists(atPath: busy.path), "what the script writes there is how MailBar learns what happened")
        MailBridge.setHandover(busy.lastPathComponent, inUse: false)
        MailBridge.sweepHandoverFolders(in: base)
        XCTAssertFalse(manager.fileExists(atPath: busy.path))
    }

    func testTheProgressFileIsReadWhole() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MailBarTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(MailBridge.progress(in: folder))
        try Data("start\ncreated 3\nsending\n".utf8).write(to: folder.appendingPathComponent("progress.txt"))
        XCTAssertEqual(MailBridge.replyStage(MailBridge.progress(in: folder)), .askedToSend)
    }

    func testTheDetailAnswerCarriesTheRepliedAndJunkMarks() {
        func answer(_ flags: String) -> MailBridge.SourceAnswer? {
            MailBridge.parseSource(["1200", flags, "me@example.com\nalias@example.com", "source", "From: a@example.com\n\nHi"]
                .joined(separator: Self.us))
        }
        XCTAssertEqual(answer("00")?.wasRepliedTo, false)
        XCTAssertEqual(answer("00")?.isJunk, false)
        XCTAssertEqual(answer("10")?.wasRepliedTo, true)
        XCTAssertEqual(answer("10")?.isJunk, false)
        XCTAssertEqual(answer("01")?.wasRepliedTo, false)
        XCTAssertEqual(answer("01")?.isJunk, true)
        XCTAssertEqual(answer("1")?.wasRepliedTo, true)
        XCTAssertEqual(answer("1")?.isJunk, false)
        XCTAssertEqual(answer("11")?.ownAddresses, ["me@example.com", "alias@example.com"])
    }

    // MARK: What is left in the temporary folder

    func testLeftoverReplyFoldersAreSweptOnlyWhenOld() throws {
        let manager = FileManager.default
        let base = manager.temporaryDirectory.appendingPathComponent("MailBarTests-" + UUID().uuidString)
        try manager.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: base) }
        let hourAgo = Date().addingTimeInterval(-3600)

        let old = base.appendingPathComponent(MailBridge.handoverPrefix + UUID().uuidString)
        try manager.createDirectory(at: old, withIntermediateDirectories: false)
        try Data("a reply".utf8).write(to: old.appendingPathComponent("text.txt"))
        try manager.setAttributes([.modificationDate: hourAgo], ofItemAtPath: old.path)

        let young = base.appendingPathComponent(MailBridge.handoverPrefix + UUID().uuidString)
        try manager.createDirectory(at: young, withIntermediateDirectories: false)

        let notOurs = base.appendingPathComponent(MailBridge.handoverPrefix + "notes")
        try manager.createDirectory(at: notOurs, withIntermediateDirectories: false)
        try manager.setAttributes([.modificationDate: hourAgo], ofItemAtPath: notOurs.path)

        let aFile = base.appendingPathComponent(MailBridge.handoverPrefix + UUID().uuidString)
        try Data("x".utf8).write(to: aFile)
        try manager.setAttributes([.modificationDate: hourAgo], ofItemAtPath: aFile.path)

        MailBridge.sweepHandoverFolders(in: base)
        XCTAssertFalse(manager.fileExists(atPath: old.path), "an old one is removed, text and all")
        XCTAssertTrue(manager.fileExists(atPath: young.path), "a young one may belong to a reply on its way")
        XCTAssertTrue(manager.fileExists(atPath: notOurs.path))
        XCTAssertTrue(manager.fileExists(atPath: aFile.path))
    }

    // MARK: Who really sent a message

    private func headers(_ pairs: [(String, String)]) -> [MIMEHeader] {
        pairs.map { MIMEHeader(name: $0.0, value: $0.1) }
    }

    func testOnlyTheProvidersOwnVerdictVouchesForASender() {
        let from = ("From", "Example News <news@example.com>")
        let pass = "mx.google.com; dkim=pass header.i=@example.com header.s=s1; spf=pass (google.com: domain of bounce@example.com designates 192.0.2.1 as permitted sender) smtp.mailfrom=bounce@example.com; dmarc=pass (p=REJECT sp=REJECT dis=NONE) header.from=example.com"

        XCTAssertTrue(MailAuth.vouchesForSender(headers: headers([("Authentication-Results", pass), from])))
        XCTAssertTrue(MailAuth.vouchesForSender(headers: headers([("authentication-results", pass), ("from", from.1)])), "header names in any case")

        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([from])), "no verdict, no trust")
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", "mx.google.com; spf=pass smtp.mailfrom=example.com; dmarc=fail (p=NONE) header.from=example.com"), from])))
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", "mx.google.com; dmarc=pass header.from=elsewhere.example"), from])),
            "a pass for another domain than the one in From")
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", "mx.google.com; dmarc=fail (the sender says dmarc=pass) header.from=example.com"), from])),
            "words in a comment are not a verdict")
    }

    func testAVerdictTheSenderWroteThemselvesDoesNotCount() {
        let from = ("From", "Example News <news@example.com>")
        // The provider's header is on top and says nothing good; below it sits one the sender added.
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", "mx.google.com; spf=softfail smtp.mailfrom=example.com; dmarc=fail header.from=example.com"),
            ("Authentication-Results", "mx.google.com; dmarc=pass header.from=example.com"),
            from])), "the provider's first word counts")
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", "mx.google.com; spf=pass smtp.mailfrom=example.com"),
            ("Authentication-Results", "mail.sender.example; dmarc=pass header.from=example.com"),
            from])), "another server's header is not the provider's")
        // Only the topmost header is the provider's for certain. A second one under a name
        // like the provider's could be the sender's, so it is not read.
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", "mx.google.com; spf=pass smtp.mailfrom=example.com"),
            ("Authentication-Results", "mx2.google.com; dmarc=pass header.from=example.com"),
            from])))
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", "mx.provider.example; spf=pass smtp.mailfrom=bulk.mallory.example; dkim=pass header.d=mallory.example"),
            ("Received", "from mallory.example by mx.provider.example"),
            ("Authentication-Results", "mx.provider.example; dmarc=pass header.from=example.com"),
            from])), "a provider that says nothing about DMARC does not leave the word to the sender")
    }

    func testAVerdictIsReadTheWayItIsWritten() {
        let from = ("From", "A Friend <ada@friend.example>")
        // The provider says "fail" and quotes an address the sender chose.
        let quoting = "mx.provider.example; spf=pass smtp.mailfrom=\"x; dmarc=pass y\"@mallory.example; dmarc=fail header.from=friend.example"
        XCTAssertEqual(MailAuth.Record(quoting).dmarc, "fail")
        XCTAssertEqual(MailAuth.Record(quoting).server, "mx.provider.example")
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([("Authentication-Results", quoting), from])))

        // Two verdicts in one header are not one provider's word.
        let twice = "mx.provider.example; spf=pass smtp.mailfrom=x;dmarc=pass header.from=friend.example; dmarc=fail header.from=friend.example"
        XCTAssertNil(MailAuth.Record(twice).dmarc)
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([("Authentication-Results", twice), from])))

        // A quote or a comment that never ends would swallow what follows it.
        XCTAssertNil(MailAuth.Record("mx.provider.example; dmarc=pass header.from=friend.example; x=\"open").dmarc)
        XCTAssertNil(MailAuth.Record("mx.provider.example; dmarc=pass header.from=friend.example (open").dmarc)

        // Two From lines: the provider may have checked one while Mail shows the other.
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", "mx.provider.example; dmarc=pass header.from=friend.example"),
            from, ("From", "Mallory <mallory@elsewhere.example>")])))

        // A pass that does not say what it is for vouches for nobody.
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([("Authentication-Results", "mx.provider.example; dmarc=pass"), from])))

        // Spaces around the sign, a version after the name, a comment in the middle.
        let spaced = MailAuth.Record("MX.Provider.Example 1; dmarc = pass (p=none) header.from = Friend.Example")
        XCTAssertEqual(spaced.server, "mx.provider.example")
        XCTAssertEqual(spaced.dmarc, "pass")
        XCTAssertEqual(spaced.headerFrom, "friend.example")
        XCTAssertEqual(MailAuth.Record("mx.provider.example; none").dmarc, nil)

        XCTAssertEqual(MailAuth.verdict(headers: headers([("Authentication-Results", "mx.provider.example; dmarc=pass header.from=friend.example"), from])),
                       MailAuth.Verdict(server: "mx.provider.example", passed: true))
        XCTAssertNil(MailAuth.verdict(headers: headers([from])), "no header, nobody to ask")
        XCTAssertEqual(MailAuth.address(inFrom: "A Friend <Ada@Friend.Example>"), "ada@friend.example")
        XCTAssertEqual(MailAuth.address(inFrom: "a@example.com, b@example.com"), "")
    }

    /// The headers a provider that writes one for each check puts on a message, from the top
    /// down, the way iCloud was seen to do it; `dmarc` is its verdict, nil for none at all.
    private func stack(dmarc: String?, signedBy: String = "example.com") -> [(String, String)] {
        var all: [(String, String)] = [
            ("Received", "from mx.sender.example by mx.provider.example"),
            ("Authentication-Results", "bimi.provider.example; bimi=pass header.d=example.com header.selector=default policy.authority=pass"),
            ("X-ARC-Info", "policy=fail; arc=none"),
            ("Authentication-Results", "arc.provider.example; arc=none"),
        ]
        if let dmarc {
            all.append(("Authentication-Results", "dmarc.provider.example; dmarc=\(dmarc) header.from=example.com"))
            all.append(("X-DMARC-Info", "pass=\(dmarc); dmarc-policy=reject; s=r1; d=r1; pdomain=example.com"))
        }
        all.append(("Authentication-Results", "dkim-verifier.provider.example; dkim=pass (2048-bit key) header.d=\(signedBy) header.i=@\(signedBy) header.b=AbCdEf"))
        all.append(("Received-SPF", "pass (spf.provider.example: domain of bounce@\(signedBy) designates 192.0.2.1 as permitted sender)"))
        all.append(("Authentication-Results", "spf.provider.example; spf=pass (spf.provider.example: domain of bounce@\(signedBy) designates 192.0.2.1 as permitted sender) smtp.mailfrom=bounce@\(signedBy)"))
        return all
    }

    func testAVerdictBelowTheProvidersOtherHeadersIsRead() {
        let from = ("From", "Example News <news@example.com>")
        let usual = "bimi.provider.example>arc.provider.example>dmarc.provider.example"
        XCTAssertEqual(MailAuth.verdict(headers: headers(stack(dmarc: "pass") + [from])),
                       MailAuth.Verdict(server: usual, passed: true))
        XCTAssertEqual(MailAuth.verdict(headers: headers(stack(dmarc: "fail") + [from])),
                       MailAuth.Verdict(server: usual, passed: false))
        XCTAssertEqual(MailAuth.verdict(headers: headers(stack(dmarc: "none") + [from])),
                       MailAuth.Verdict(server: usual, passed: false), "a domain that asks for nothing is vouched for by nobody")

        // The sender's own verdict, under the provider's very name, right below what the
        // provider wrote. The provider's comes first and is the only one read.
        let forged = ("Authentication-Results", "dmarc.provider.example; dmarc=pass header.from=example.com")
        XCTAssertEqual(MailAuth.verdict(headers: headers(stack(dmarc: "fail", signedBy: "mallory.example") + [forged, from])),
                       MailAuth.Verdict(server: usual, passed: false))

        // The provider gave no verdict this once. Its own DKIM header still stands above the
        // sender's forgery, and the reading stops there: in a place where no verdict of this
        // provider ever stood, and with nothing good to say about the domain in From.
        XCTAssertEqual(MailAuth.verdict(headers: headers(stack(dmarc: nil, signedBy: "mallory.example") + [forged, from])),
                       MailAuth.Verdict(server: "bimi.provider.example>arc.provider.example>dkim-verifier.provider.example", passed: false))

        // A header of the provider's that cannot be read is not skipped on the way down.
        var broken = stack(dmarc: "fail", signedBy: "mallory.example")
        broken[4] = ("Authentication-Results", "dmarc.provider.example; dmarc=fail (policy \"quarantine header.from=example.com")
        XCTAssertEqual(MailAuth.verdict(headers: headers(broken + [forged, from]))?.passed, false)
        XCTAssertEqual(MailAuth.verdict(headers: headers(broken.prefix(5) + [forged, from]))?.passed, false,
                       "not even with nothing but the forgery below it")

        // Headers that say nothing about the three checks, and then nothing: nobody vouches.
        XCTAssertEqual(MailAuth.verdict(headers: headers(Array(stack(dmarc: nil).prefix(4)) + [from])),
                       MailAuth.Verdict(server: "bimi.provider.example", passed: false))

        // The sign that keeps the names apart cannot be smuggled in with a name.
        XCTAssertEqual(MailAuth.verdict(headers: headers([
            ("Authentication-Results", "bimi.provider.example>arc.provider.example>dmarc.provider.example; dmarc=pass header.from=example.com"), from]))?.server,
            "bimi.provider.example?arc.provider.example?dmarc.provider.example")
    }

    func testAProviderThatOnlyReportsSignatures() {
        let from = ("From", "Example News <news@example.com>")
        func verdict(_ results: String...) -> MailAuth.Verdict? {
            MailAuth.verdict(headers: headers(results.map { ("Authentication-Results", $0) } + [from]))
        }
        XCTAssertEqual(verdict("mx.host.example; dkim=pass (2048-bit key; unprotected) header.d=example.com header.i=@example.com header.a=rsa-sha256 header.s=s1 header.b=AbCdEfGh"),
                       MailAuth.Verdict(server: "mx.host.example", passed: true), "the domain in From signed the message")
        XCTAssertEqual(verdict("mx.host.example; dkim=pass header.d=mallory.example header.i=@mallory.example")?.passed, false,
                       "anybody can sign with a domain of their own")
        XCTAssertEqual(verdict("mx.host.example; dkim=pass header.d=bulk.example header.b=1; dkim=pass header.d=example.com header.b=2")?.passed, true,
                       "one of two signatures")
        XCTAssertEqual(verdict("mx.host.example; dkim=fail (bad signature) header.d=example.com")?.passed, false)
        XCTAssertEqual(verdict("mx.host.example; dkim=neutral header.d=example.com; dkim=temperror header.d=example.com")?.passed, false)
        XCTAssertEqual(verdict("mx.host.example; dkim=pass header.d=example.com; dmarc=fail header.from=example.com")?.passed, false,
                       "where the provider gives a DMARC verdict, that is the verdict")
        XCTAssertEqual(verdict("mx.host.example; dkim=pass header.i=@example.com header.s=s1 header.b=x; spf=pass smtp.mailfrom=x@example.com")?.passed, true,
                       "a provider that names the signer, not the domain")
        XCTAssertEqual(verdict("mx.host.example; dkim=pass header.d=mallory.example header.i=@example.com")?.passed, false,
                       "the domain that signed counts, whoever it says it signed for")
        XCTAssertEqual(verdict("mx.host.example; dkim/1=pass header.d=Example.COM")?.passed, true)
        for other in ["com", "mail.example.com", "notexample.com", "example.com.mallory.example", "\"example.com\"", ""] {
            XCTAssertEqual(verdict("mx.host.example; dkim=pass header.d=\(other)")?.passed, false, other)
        }
        XCTAssertEqual(verdict("mx.host.example; spf=pass smtp.mailfrom=news@example.com")?.passed, false,
                       "a server that may send for the domain is not a signature of the domain")
        // Only the provider's header: the sender's own, below it, is not read.
        XCTAssertEqual(verdict("mx.host.example; dkim=pass header.d=mallory.example", "mx.host.example; dkim=pass header.d=example.com"),
                       MailAuth.Verdict(server: "mx.host.example", passed: false))
        XCTAssertEqual(verdict("mx.host.example; spf=softfail smtp.mailfrom=x@mallory.example", "mx.host.example; dkim=pass header.d=example.com")?.passed, false)

        let twoAuthors = headers([("Authentication-Results", "mx.host.example; dkim=pass header.d=example.com"), ("From", "a@example.com, b@example.com")])
        XCTAssertEqual(MailAuth.verdict(headers: twoAuthors), MailAuth.Verdict(server: "mx.host.example", passed: false))

        let record = MailAuth.Record("mx.host.example; dkim=pass header.d=a.example; dkim=fail header.d=b.example; dkim=pass header.i=someone@c.example; arc=pass")
        XCTAssertEqual(record.signedBy, ["a.example", "c.example"])
        XCTAssertTrue(record.statesAnOutcome)
        XCTAssertFalse(MailAuth.Record("bimi.provider.example; bimi=pass header.d=example.com").statesAnOutcome)
        XCTAssertTrue(MailAuth.Record("mx.host.example; dmarc=pass header.from=x.example (open").isUnreadable)
    }

    func testAProviderThatDoesNotGiveItsName() {
        let from = ("From", "\"Example\" <news@example.com>")
        let microsoft = "spf=pass (sender IP is 192.0.2.1) smtp.mailfrom=example.com; dkim=pass (signature was verified) header.d=example.com;dmarc=pass action=none header.from=example.com;compauth=pass reason=100"
        XCTAssertTrue(MailAuth.vouchesForSender(headers: headers([("Authentication-Results", microsoft), from])))
        XCTAssertFalse(MailAuth.vouchesForSender(headers: headers([
            ("Authentication-Results", microsoft), ("From", "a@example.com, b@example.com")])),
            "a message with two authors has no single sender to vouch for")
    }

    // MARK: The script helpers that compare texts

    /// The named handlers of the script library, which never talk to any application.
    private func handlers(_ names: [String]) throws -> String {
        let library = try String(contentsOf: root.appendingPathComponent("Scripts/_lib.applescript"), encoding: .utf8)
        var source = ""
        for name in names {
            let start = try XCTUnwrap(library.range(of: "\non \(name)("), name)
            let end = try XCTUnwrap(library.range(of: "\nend \(name)\n", range: start.upperBound..<library.endIndex), name)
            source += String(library[start.lowerBound..<end.upperBound]) + "\n"
        }
        XCTAssertFalse(source.contains("application"), "these handlers must not talk to any application")
        XCTAssertFalse(source.contains("do shell script"))
        return source
    }

    private func runScript(_ source: String, arguments: [String] = []) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MailBarTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("logic.applescript")
        try Data(source.utf8).write(to: file)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = [file.path] + arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let problem = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: problem, as: UTF8.self))
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    func testWhatCountsAsTheSameWords() throws {
        let source = try handlers(["squeezed", "sameWords", "isPlain"]) + """
        on run argv
        	set LF to character id 10
        	set CR to character id 13
        	set NBSP to character id 160
        	set LSEP to character id 8232
        	set answers to {}
        	-- What Mail changes on its own: all of these are the same words.
        	set end of answers to my sameWords("Dear Ada," & LF & LF & "thank you.", "Dear Ada," & CR & LF & CR & LF & "thank you." & LF)
        	set end of answers to my sameWords("one" & LF & "two", "one" & LSEP & "two")
        	set end of answers to my sameWords("  two  spaces", NBSP & "two " & NBSP & "spaces")
        	set end of answers to my sameWords("a" & tab & "b", "a b")
        	set end of answers to my sameWords("", " " & LF)
        	-- What is not: a changed, missing, added or moved word, a changed letter.
        	set end of answers to my sameWords("Hello world", "Helloworld")
        	set end of answers to my sameWords("Hello world", "hello world")
        	set end of answers to my sameWords("perche", "perché")
        	set end of answers to my sameWords("re-sign", "resign")
        	set end of answers to my sameWords("Yes.", "Yes")
        	set end of answers to my sameWords("one two", "two one")
        	set end of answers to my sameWords("the text", "the text" & LF & "-- " & LF & "A signature")
        	set end of answers to my sameWords("the text", "")
        	set AppleScript's text item delimiters to " "
        	set joined to answers as text
        	set AppleScript's text item delimiters to ""
        	return joined & "|" & (my squeezed("  Hello," & CR & LF & LF & "world" & NBSP & " again " & tab & LF)) & "|" & (my squeezed(" " & LF)) & "|"
        end run
        """
        XCTAssertEqual(
            try runScript(source),
            "true true true true true false false false false false false false false|Hello, world again||")
    }

    /// AppleScript's own comparison takes a character that can't be seen, or a letter of
    /// another width, for the same. The helpers compare character by character.
    /// The second opinion on "is Mail open": the system's list of processes, which needs no
    /// run loop to stay current. Tried on the one program that is certainly running.
    func testAProgramIsFoundInTheListOfProcesses() {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        XCTAssertGreaterThan(proc_pidpath(getpid(), &path, UInt32(path.count)), 0)
        let mine = String(cString: path)
        XCTAssertTrue(MailBridge.isRunning(executable: mine), "the test runner itself is running")
        XCTAssertFalse(MailBridge.isRunning(executable: mine + ".not-there"))
        XCTAssertFalse(MailBridge.isRunning(executable: ""))
    }

    /// Somebody else who is logged in on the same Mac may have Mail open. Taking theirs for
    /// ours would let the next refresh start this user's Mail, again and again.
    func testAProgramOfAnotherUserIsNotRunningHere() {
        XCTAssertNotEqual(getuid(), 0, "the premise: the tests do not run as root")
        XCTAssertEqual(MemoryLayout<proc_bsdinfo>.size, MemoryLayout<proc_bsdinfo>.stride)
        // launchd is process 1 and belongs to root.
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        XCTAssertGreaterThan(proc_pidpath(1, &path, UInt32(path.count)), 0)
        XCTAssertEqual(String(cString: path), "/sbin/launchd", "the premise: it is in the list, and can be looked at")
        XCTAssertFalse(MailBridge.isRunning(executable: "/sbin/launchd"))
    }

    private static let codesOf = """
    on codesOf(t)
    	if (count of t) is 0 then return "-"
    	set codes to id of t
    	if class of codes is not list then set codes to {codes}
    	set AppleScript's text item delimiters to ","
    	set joined to codes as text
    	set AppleScript's text item delimiters to ""
    	return joined
    end codesOf

    """

    /// A separator that is followed by an accent written as a character of its own is, for
    /// AppleScript, one character made of the two. It has to go all the same: the app splits
    /// the answer at the separator alone.
    func testASeparatorFollowedByAnAccentEndsNoFieldEither() throws {
        let content = try String(contentsOf: root.appendingPathComponent("Scripts/content.applescript"), encoding: .utf8)
        let answerLine = try XCTUnwrap(content.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { $0.hasPrefix("return (my oneField(toText))") })
        let source = try handlers(["oneField"]) + Self.codesOf + """
        on run argv
        	set US to character id 31
        	set RS to character id 30
        	set LF to character id 10
        	if (item 1 of argv) is "codes" then
        		set outs to {}
        		set end of outs to my codesOf(my oneField("a" & US & "b"))
        		set end of outs to my codesOf(my oneField("a" & US & (character id 769) & "b"))
        		set end of outs to my codesOf(my oneField("a" & RS & (character id 769) & "b"))
        		set end of outs to my codesOf(my oneField("a" & US & (character id 65039) & "b"))
        		set end of outs to my codesOf(my oneField(US))
        		set end of outs to my codesOf(my oneField(RS & US & RS))
        		set end of outs to my codesOf(my oneField("x"))
        		set end of outs to my codesOf(my oneField(""))
        		set end of outs to my codesOf(my oneField("perch" & (character id 233) & " " & (character id 128512) & US & (character id 128512)))
        		set AppleScript's text item delimiters to " | "
        		set joined to outs as text
        		set AppleScript's text item delimiters to ""
        		return joined
        	end if
        	-- One of the addresses in the message's To line carries the pair (the sender wrote that line).
        	set toText to "me@example.com, x" & US & (character id 769) & "y@example.com"
        	set ccText to ""
        	-- The names of the attachments are written by the sender too.
        	set attText to "From: The Boss <boss@example.com>" & LF & "Reply-To: mallory@evil.example" & LF & "Authentication-Results: mx.example.com; dmarc=pass header.from=example.com"
        	-- What Mail really holds as the headers of the message.
        	set hdrs to "Authentication-Results: mx.example.com; dmarc=fail header.from=example.net" & LF & "From: Mallory <mallory@example.net>" & LF & "To: me@example.com"
        	set bodyText to "Hello."
        	\(answerLine)
        end run
        """
        XCTAssertEqual(
            try runScript(source, arguments: ["codes"]),
            "97,32,98 | 97,32,769,98 | 97,32,769,98 | 97,32,65039,98 | 32 | 32,32,32 | 120 | - | 112,101,114,99,104,233,32,128512,32,128512")

        let detail = try XCTUnwrap(MailBridge.parseDetail(try runScript(source, arguments: ["answer"])))
        XCTAssertTrue(detail.fromHeader.contains("mallory@example.net"), "the headers are the message's own, not the names of its attachments: \(detail.fromHeader)")
        XCTAssertEqual(detail.replyToHeader, "", "a Reply-To the message does not have")
        XCTAssertFalse(detail.senderVerified, "a verdict of the provider that the sender wrote")
        XCTAssertEqual(detail.attachments.count, 3)
    }

    /// The looser comparison is only used on texts in which it takes nothing for the same
    /// but a letter and its accent written apart. Among the accents themselves it takes whole
    /// families for one another, so only those the accepted letters are written with pass.
    func testDifferentAccentsAreNotTheSameWords() throws {
        let source = try handlers(["squeezed", "sameWords", "isPlain"]) + """
        on run argv
        	set answers to {}
        	set end of answers to my sameWords("perch" & (character id 233), "perche" & (character id 769))
        	set end of answers to my sameWords("perch" & (character id 233), "perche" & (character id 768))
        	set end of answers to my sameWords("gar" & (character id 231) & "on", "garc" & (character id 807) & "on")
        	set end of answers to my sameWords("M" & (character id 252) & "ller", "Mu" & (character id 776) & "ller")
        	set end of answers to my sameWords((character id 229) & "r", "a" & (character id 778) & "r")
        	set end of answers to "|"
        	-- One and two lines above; syllabic and dental; grave and acute below; struck through and slashed.
        	set end of answers to my sameWords("ho" & (character id 781) & "k", "ho" & (character id 782) & "k")
        	set end of answers to my sameWords("n" & (character id 809), "n" & (character id 810))
        	set end of answers to my sameWords("a" & (character id 790), "a" & (character id 791))
        	set end of answers to my sameWords("o" & (character id 822), "o" & (character id 823))
        	set end of answers to "|"
        	-- Each of them is still the same as itself.
        	set end of answers to my sameWords("ho" & (character id 781) & "k", "ho" & (character id 781) & "k ")
        	set AppleScript's text item delimiters to " "
        	set joined to answers as text
        	set AppleScript's text item delimiters to ""
        	return joined
        end run
        """
        XCTAssertEqual(try runScript(source), "true false true true true | false false false false | true")
    }

    func testCharactersAreComparedOneByOne() throws {
        let source = try handlers(["squeezed", "sameWords", "isPlain", "foldedCodes", "holdsAddress", "oneField"]) + """
        on run argv
        	set ZWSP to character id 8203
        	set ZWJ to character id 8205
        	set SHY to character id 173
        	set NEL to character id 133
        	set LF to character id 10
        	set answers to {}
        	set end of answers to my sameWords("resign", "re" & SHY & "sign")
        	set end of answers to my sameWords("pay 100", "pay 1" & ZWSP & "00")
        	set end of answers to my sameWords("abc", "ａbc")
        	set end of answers to my sameWords((character id 128104) & ZWJ & (character id 128105), (character id 128104) & (character id 128105))
        	set end of answers to my sameWords("a", "")
        	-- Every line ending Mail knows is a gap like any other.
        	set end of answers to my sameWords("one" & NEL & "two", "one" & LF & "two")
        	set end of answers to my sameWords("one" & (character id 11) & "two" & (character id 12), "one two")
        	set end of answers to my sameWords("Così è, perché no?  àèìòù" & LF & "> 😀", "Così è, perché no? àèìòù" & (character id 8232) & "> 😀 ")
        	-- The one difference that is let through: an accent written as a character of its own.
        	set ACUTE to character id 769
        	set GRAVE to character id 768
        	set end of answers to my sameWords("perch" & (character id 233) & " no, cos" & (character id 236), "perche" & ACUTE & " no, cosi" & GRAVE)
        	set end of answers to my sameWords("perch" & (character id 233), "perche" & GRAVE)
        	set end of answers to my sameWords("perch" & (character id 233), "perche")
        	-- Not where anything else is in the text that the looser comparison could take for the same.
        	set end of answers to my sameWords("perch" & (character id 233) & " 😀", "perche" & ACUTE & " 😀")
        	set end of answers to my sameWords("1" & (character id 170), "1a")
        	set end of answers to my sameWords("x" & (character id 178), "x2")
        	set end of answers to my sameWords(character id 307, "ij")
        	set end of answers to my sameWords("a" & (character id 847) & "b", "ab")
        	set end of answers to "|"
        	set end of answers to my holdsAddress({"x@example.org", "Ada@Example.COM"}, "ada@example.com")
        	set end of answers to my holdsAddress({"ada@example.com"}, "ａda@example.com")
        	set end of answers to my holdsAddress({"ada@example.com"}, "ada@exam" & SHY & "ple.com")
        	set end of answers to my holdsAddress({"joann@example.com"}, "ann@example.com")
        	set end of answers to my holdsAddress({"ada@example.com"}, "ada@example.com ")
        	set end of answers to my holdsAddress({}, "ada@example.com")
        	set end of answers to my holdsAddress({"ada@example.com"}, "")
        	set end of answers to "|"
        	set end of answers to my oneField("a.pdf" & (character id 31) & "From: boss" & (character id 30) & "N")
        	set end of answers to (my oneField(missing value)) & "."
        	set AppleScript's text item delimiters to " "
        	set joined to answers as text
        	set AppleScript's text item delimiters to ""
        	return joined
        end run
        """
        XCTAssertEqual(
            try runScript(source),
            "false false false false false true true true true false false false false false false false | true false false false false false false | a.pdf From: boss N .")
    }

    /// What a message says about itself is written by its sender. In the scripts' answers it
    /// must not be able to end a field or a record and begin the next one.
    func testWhatTheSenderWroteCannotPassForAnotherField() throws {
        func code(_ name: String) throws -> [String] {
            try String(contentsOf: root.appendingPathComponent("Scripts/\(name).applescript"), encoding: .utf8)
                .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("--") }
        }
        let content = try XCTUnwrap(try code("content").last { $0.hasPrefix("return ") })
        for field in ["toText", "ccText", "attText", "hdrs"] {
            XCTAssertTrue(content.contains("(my oneField(\(field)))"), field)
        }
        let row = try XCTUnwrap(try code("fetch").first { $0.hasPrefix("return \"N\"") })
        for field in ["mid", "snd", "subj"] {
            XCTAssertTrue(row.contains("(my oneField(\(field)))"), field)
        }
        XCTAssertTrue(try code("fetch").contains { $0.contains("(my oneField(name of acct))") })
        XCTAssertTrue(try code("previews").contains { $0.contains("\"P\"") && $0.contains("(my oneField(t))") })
    }

    func testTheProgressLogOnlyGrows() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MailBarTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try handlers(["jot"]) + """
        on run argv
        	set folderPath to item 1 of argv
        	set answers to {}
        	repeat with stage in {"start", "created 41", "sending"}
        		set end of answers to my jot(folderPath, (contents of stage))
        	end repeat
        	set end of answers to my jot(folderPath & "/no such folder", "sent")
        	set AppleScript's text item delimiters to " "
        	set joined to answers as text
        	set AppleScript's text item delimiters to ""
        	return joined
        end run
        """
        XCTAssertEqual(try runScript(source, arguments: [folder.path]), "true true true false", "a note that can't be written says so")
        XCTAssertEqual(MailBridge.progress(in: folder), "start\ncreated 41\nsending")
        XCTAssertEqual(MailBridge.replyStage(MailBridge.progress(in: folder)), .askedToSend)
    }

    func testTheSendScriptKeepsItsOrder() throws {
        let script = try String(contentsOf: root.appendingPathComponent("Scripts/reply.applescript"), encoding: .utf8)
        let code = script.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("--") }
        func firstIndex(_ text: String) throws -> Int {
            try XCTUnwrap(code.firstIndex { $0.contains(text) }, text)
        }
        func lastIndex(_ text: String) throws -> Int {
            try XCTUnwrap(code.lastIndex { $0.contains(text) }, text)
        }
        // Mail writes an old copy back when "content" was read before it is written.
        XCTAssertLessThan(try firstIndex("set content of r to written"), try firstIndex("(content of r) as text"))
        // The Message-ID is checked before any reply is made.
        XCTAssertLessThan(try firstIndex("set foundID to message id of m"), try firstIndex("reply m with"))
        // "sending" is written down, and must have been, before Mail is asked to send.
        let noted = try firstIndex("if not (my jot(folderPath, \"sending\")) then error")
        let send = try firstIndex("to send r")
        XCTAssertLessThan(noted, send)
        XCTAssertEqual(code.filter { $0.contains("to send r") }.count, 1, "one place sends")
        // Every check comes before it, and "sent" is only written after Mail let go of the reply.
        for check in ["\"recipients\"", "\"sender\"", "\"text\"", "if mode is \"check\" then"] {
            XCTAssertLessThan(try lastIndex(check), send, check)
        }
        XCTAssertLessThan(send, try firstIndex("(exists r)"))
        XCTAssertLessThan(try firstIndex("(exists r)"), try firstIndex("my jot(folderPath, \"sent\")"))
        // A reply is never closed or deleted by script, and Mail is never told to hide one.
        for forbidden in ["close ", "delete ", "keystroke", "System Events", "clipboard"] {
            XCTAssertFalse(code.contains { $0.contains(forbidden) }, forbidden)
        }
        XCTAssertFalse(code.contains { $0.contains("visible of") && $0.contains("false") }, "a reply is shown, never hidden")

        // Addresses are compared character by character, never with "contains".
        XCTAssertFalse(code.contains { $0.contains("does not contain addr") || $0.contains("does not contain fromAddress") })
        XCTAssertGreaterThanOrEqual(code.filter { $0.contains("my holdsAddress(") }.count, 5)
        // A reply whose sender can't be checked is not sent: no way around the check.
        XCTAssertTrue(code.contains("if (count of own) is 0 or not (my holdsAddress(own, fromAddress)) then"))
        // Which Mail is asked is noted before it is asked, and looked at before "sent" is said.
        XCTAssertLessThan(try firstIndex("set askedMail to my mailProcess()"), send)
        XCTAssertLessThan(try firstIndex("if (my mailProcess()) is not askedMail then"), try firstIndex("my jot(folderPath, \"sent\")"))
        // What exists in Mail is written down before Mail is asked to make the reply.
        XCTAssertLessThan(try firstIndex("my jot(folderPath, \"creating \""), try firstIndex("reply m with reply to all without opening window"))
        // Nothing here starts a Mail that has quit.
        let reveal = try firstIndex("on reveal(r, toFront)")
        XCTAssertTrue(code[reveal...].prefix(4).contains("if application \"Mail\" is not running then return"))
    }
}
