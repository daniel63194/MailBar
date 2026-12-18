import AppKit
import Foundation

// Developer aid, never part of the app: checks on REAL mail that a reply written in MailBar
// goes out through Mail the way the app expects. It is compiled and started by
// Tools/live-reply-test.sh together with the app's own code for talking to Mail, so what runs
// here is the path the app takes.
//
// It sends two messages, both to the account's own address and to nobody else:
//   1. a test message from the account to itself (the one piece of code that is only here);
//   2. the reply to that message, through MailBridge.reply, exactly as the app sends one.
// Then it reads the reply as it arrived and says how Mail formatted it.
//
// It refuses to send anything without the flag that says so, and it refuses to reply to
// anything but the test message it just sent itself: a message whose subject carries this
// run's random marker, whose sender is one of the user's own addresses, and whose reply would
// go to the user's own addresses only. It prints counts and yes/no answers, never the
// content or the addresses of any mail.

@main
struct LiveReplyTest {
    static let sendFlag = "--yes-send-two-emails-to-myself"
    static var report: [String] = []

    static func say(_ line: String) {
        report.append(line)
        print(line)
        fflush(stdout)
    }

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let command = arguments.first ?? "help"
        do {
            switch command {
            case "accounts":
                try await listAccounts()
            case "run":
                guard arguments.contains(sendFlag) else {
                    say("Nothing was sent. This test sends two real emails, both only to the account's own address.")
                    say("To run it:  Tools/live-reply-test.sh run --account <number> \(sendFlag)")
                    exit(2)
                }
                let number = value(of: "--account", in: arguments).flatMap(Int.init) ?? 1
                let all = arguments.contains("--reply-all")
                let reused = value(of: "--marker", in: arguments)
                let passed = try await run(accountNumber: number, replyAll: all, reusing: reused)
                save()
                exit(passed ? 0 : 1)
            default:
                print("""
                Checks on real mail that replying from MailBar works with one of your accounts.

                  Tools/live-reply-test.sh accounts
                      lists the accounts Mail has, by number (no addresses are shown)

                  Tools/live-reply-test.sh run --account <number> \(sendFlag)
                      sends a test message from that account to its own address, waits for it,
                      answers it the way MailBar does, waits for the answer and reports how it
                      arrived. Two emails are sent, both only to yourself; they stay in your
                      mailbox for you to look at. Add --reply-all to test Reply All.
                      Add --marker <marker> to answer the test message an earlier run sent
                      (its marker is in the report): then only the reply is sent.

                Mail must be open. The report is also written to .build/live-test/report.txt
                """)
            }
        } catch {
            say("STOPPED: \(describe(error))")
            save()
            exit(1)
        }
    }

    static func value(of flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static func describe(_ error: Error) -> String {
        if let mail = error as? MailError { return String(describing: mail) }
        return error.localizedDescription
    }

    static func save() {
        let folder = URL(fileURLWithPath: Bundle.main.bundlePath)
        try? (report.joined(separator: "\n") + "\n").write(
            to: folder.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: Accounts

    static func accounts() async throws -> [MailAccount] {
        guard MailBridge.isMailRunning else { throw MailError.mailNotRunning }
        // One message per account is enough to learn which accounts there are.
        return try await MailBridge.fetch(maxPerAccount: 1, requests: []).accounts
    }

    static func listAccounts() async throws {
        let list = try await accounts()
        say("Mail has \(list.count) account(s) with an inbox:")
        for (index, account) in list.enumerated() {
            say("  \(index + 1). an account with \(account.unread) unread message(s) in its inbox")
        }
        say("They are numbered in the order MailBar lists them in its account menu.")
    }

    // MARK: The test

    static func run(accountNumber: Int, replyAll: Bool, reusing reused: String?) async throws -> Bool {
        let list = try await accounts()
        guard accountNumber >= 1, accountNumber <= list.count else {
            say("There is no account number \(accountNumber): Mail has \(list.count).")
            return false
        }
        let account = list[accountNumber - 1]
        if let reused, !reused.hasPrefix("mbtest-") || reused.count != 15 {
            say("A marker looks like mbtest-1a2b3c4d. Nothing was sent.")
            return false
        }
        let marker = reused ?? "mbtest-" + String(UUID().uuidString.prefix(8)).lowercased()
        let subject = "MailBar live test \(marker)"
        let replyLine = "Reply written by the MailBar live test (\(marker))."
        say("MailBar live reply test, account \(accountNumber) of \(list.count), marker \(marker)")

        if reused == nil {
            // 1. The test message, from the account to itself.
            say("")
            say("1. Sending the test message to the account's own address…")
            let body = "First line of the test message (\(marker)).\n\nSecond paragraph, with accents: àèìòù é, and a long line that goes on for a while so that it has to be wrapped somewhere by whoever shows it or sends it on."
            let sent = try await sendTestMessage(accountID: account.id, subject: subject, body: body)
            say("   Mail's answer: \(sent)")
            if sent == "held" {
                // Mail may list a message it has sent among those being written: whether it
                // arrives decides.
                say("   Mail still lists it among the messages being written; whether it arrives decides.")
            } else if sent != "sent" {
                say("   Mail did not take the test message, so there is nothing to reply to. Nothing else was sent.")
                return false
            }
        } else {
            say("")
            say("1. Using the test message an earlier run sent; no new one is sent.")
        }

        // 2. Its arrival in the inbox.
        say("2. Waiting for it to be in the inbox…")
        let started = Date()
        guard let original = try await waitForMessage(in: account.id, timeout: reused == nil ? 180 : 30, where: { message in
            message.subject.contains(marker) && !message.subject.lowercased().hasPrefix("re:")
        }) else {
            say("   It did not arrive within 3 minutes. Some providers don't put mail you send to yourself into the inbox.")
            say("   Nothing else was sent. Try another account, or send yourself a message and reply to it from MailBar.")
            return false
        }
        say("   Arrived after \(Int(Date().timeIntervalSince(started))) s.")

        // 3. The reply, exactly as the app would send it.
        say("3. Replying through MailBar's own path…")
        let detail = try await MailBridge.detail(accountID: original.accountID, mailID: original.mailID)
        let own = Set(detail.ownAddresses.map { $0.lowercased() })
        let from = AddressParser.parse(detail.fromHeader.isEmpty ? original.sender : detail.fromHeader).map { $0.address.lowercased() }
        guard !own.isEmpty, from.count == 1, own.contains(from[0]) else {
            say("   REFUSED: the message found is not one this account sent to itself. Nothing was sent.")
            return false
        }
        let recipients = ReplyPlanner.recipients(
            from: detail.fromHeader.isEmpty ? original.sender : detail.fromHeader,
            replyTo: detail.replyToHeader, to: detail.toHeader, cc: detail.ccHeader,
            ownAddresses: detail.ownAddresses, replyAll: replyAll)
        let expected = recipients.allAddresses
        guard !expected.isEmpty, expected.allSatisfy({ own.contains($0.lowercased()) }) else {
            say("   REFUSED: the reply would go to \(expected.count) address(es), not all of them the user's own. Nothing was sent.")
            return false
        }
        say("   Recipients MailBar would show: \(expected.count) (all of them the user's own).")
        let quote = ReplyPlanner.quote(
            detail.body.trimmingCharacters(in: .whitespacesAndNewlines), attribution: "The test message said:")
        let text = ReplyPlanner.body(text: replyLine + "\n\nA second paragraph of the reply.", quote: quote)

        let sendStarted = Date()
        let outcome: ReplyOutcome
        do {
            outcome = try await MailBridge.reply(
                accountID: original.accountID, mailID: original.mailID, messageID: original.messageID,
                toAll: replyAll, text: text, expected: expected, mode: .send)
        } catch {
            say("   NOT SENT, and Mail holds no reply: \(describe(error))")
            return false
        }
        say("   Outcome after \(String(format: "%.1f", Date().timeIntervalSince(sendStarted))) s: \(describe(outcome))")
        let marked = (try? await inline(repliedScript, [original.accountID, String(original.mailID)])) ?? "unreadable"
        let listed = (try? await inline(listedScript, [marker])) ?? "unreadable"
        say("   The test message is marked as replied to: \(marked); messages with the marker Mail still lists as being written: \(listed)")
        guard outcome == .sent else {
            say("   The reply did not go out the way the app expects. See the outcome above; if Mail shows a reply window, that is the reply.")
            return false
        }

        // 4. The reply as it arrived.
        say("4. Waiting for the reply to arrive…")
        let replyStarted = Date()
        guard let reply = try await waitForMessage(in: account.id, timeout: 240, where: { message in
            message.subject.contains(marker) && message.mailID != original.mailID
        }) else {
            say("   The reply was sent but did not arrive in the inbox within 4 minutes (Mail's own Undo Send delay adds up to 30 s).")
            say("   Look for it in Mail's Sent mailbox.")
            return false
        }
        say("   Arrived after \(Int(Date().timeIntervalSince(replyStarted))) s.")
        let answer = try await MailBridge.source(accountID: reply.accountID, mailID: reply.mailID)
        guard let source = answer.source else {
            say("   The reply is too large to read back (\(answer.size) bytes).")
            return false
        }
        say("")
        say("How the reply arrived:")
        let passed = examine(source: source, replyLine: replyLine, marker: marker, own: own)
        say("")
        say(passed
            ? "RESULT: the reply went out and arrived as MailBar expects."
            : "RESULT: the reply went out, but something about it is not as MailBar expects (see the lines marked !).")
        say("Both messages are still in the mailbox: look at them in Mail, then delete them.")
        return passed
    }

    static func describe(_ outcome: ReplyOutcome) -> String {
        switch outcome {
        case .sent: return "sent"
        case .unknown: return "UNKNOWN (Mail never said whether it sent)"
        case .held: return "HELD (Mail still holds the reply; it is on the screen in Mail)"
        case .checked: return "checked"
        case .openedInMail(let filled): return "opened in Mail (filled: \(filled))"
        case .notSent(let problem): return "NOT SENT: \(problem)"
        }
    }

    /// Looks at the top of the account's inbox every few seconds until a message passes.
    static func waitForMessage(in accountID: String, timeout: TimeInterval, where matches: (MailMessage) -> Bool) async throws -> MailMessage? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let result = try await MailBridge.fetch(maxPerAccount: 20, requests: [])
            if let found = result.newMessages.first(where: { $0.accountID == accountID && matches($0) }) {
                return found
            }
            try await Task.sleep(for: .seconds(6))
        }
        return nil
    }

    // MARK: Reading the reply back

    /// Says how the reply is built, in counts and yes/no. Returns false when something the
    /// app relies on is not so.
    static func examine(source: String, replyLine: String, marker: String, own: Set<String>) -> Bool {
        var passed = true
        func line(_ ok: Bool?, _ text: String) {
            say("  \(ok == false ? "!" : " ") \(text)")
            if ok == false { passed = false }
        }
        let parsed = MIMEParser.parse(source)
        let contentType = (parsed.header("Content-Type") ?? "none").split(separator: ";").first.map(String.init) ?? "none"
        line(nil, "size \(source.utf8.count) bytes, top-level type \(contentType.trimmingCharacters(in: .whitespaces))")

        let from = AddressParser.parse(parsed.header("From") ?? "").map { $0.address.lowercased() }
        let to = AddressParser.parse(parsed.header("To") ?? "").map { $0.address.lowercased() }
        let cc = AddressParser.parse(parsed.header("Cc") ?? "").map { $0.address.lowercased() }
        line(from.count == 1 && own.contains(from.first ?? ""), "sent from one of the user's own addresses: \(from.count == 1 && own.contains(from.first ?? "") ? "yes" : "NO")")
        line(!to.isEmpty && (to + cc).allSatisfy(own.contains), "goes to \(to.count) To and \(cc.count) Cc address(es), all the user's own: \((to + cc).allSatisfy(own.contains) ? "yes" : "NO")")
        line((parsed.header("Subject") ?? "").lowercased().hasPrefix("re:"), "subject starts with Re: \((parsed.header("Subject") ?? "").lowercased().hasPrefix("re:") ? "yes" : "NO")")
        let threaded = parsed.header("In-Reply-To") != nil
        line(threaded, "threads with the original (In-Reply-To header): \(threaded ? "yes" : "NO")")

        if let text = parsed.text {
            let lines = text.components(separatedBy: "\n")
            let quotedLines = lines.filter { $0.hasPrefix(">") }.count
            let mine = lines.first { $0.contains(marker) && $0.contains("Reply written") }
            line(mine != nil, "plain-text part: \(lines.count) lines, \(quotedLines) of them start with \">\"; the reply's own text is there: \(mine != nil ? "yes" : "NO")")
            if let mine {
                // Known behaviour of Mail (text from a script is treated as a quotation); not a
                // failure of the app, but worth knowing for each account.
                line(nil, "plain-text part: the reply's own text is marked as quoted (\">\" in front): \(mine.hasPrefix(">") ? "YES (Mail's known behaviour)" : "no")")
            }
            let deepest = lines.map { $0.prefix { $0 == ">" || $0 == " " }.filter { $0 == ">" }.count }.max() ?? 0
            line(nil, "plain-text part: deepest quoting level \(deepest)")
        } else {
            line(nil, "plain-text part: none")
        }

        if let html = parsed.html {
            let lower = html.lowercased()
            let blocks = lower.components(separatedBy: "<blockquote").count - 1
            var inside = false
            if let position = lower.range(of: marker.lowercased() + ").") ?? lower.range(of: "reply written") {
                let before = lower[..<position.lowerBound]
                let opened = before.components(separatedBy: "<blockquote").count - 1
                let closed = before.components(separatedBy: "</blockquote").count - 1
                inside = opened > closed
            }
            line(lower.contains("reply written"), "HTML part: \(html.utf8.count) bytes, \(blocks) blockquote element(s); the reply's own text is there: \(lower.contains("reply written") ? "yes" : "NO")")
            line(nil, "HTML part: the reply's own text sits inside a blockquote: \(inside ? "YES (Mail's known behaviour; most mail programs show it normally)" : "no")")
        } else {
            line(nil, "HTML part: none")
        }
        line(nil, "attachments: \(parsed.attachments.count), signed: \(parsed.isSigned ? "yes" : "no"), encrypted: \(parsed.isEncrypted ? "yes" : "no")")
        return passed
    }

    // MARK: The one message this tool sends by itself

    /// Has Mail send a plain message from the account to its own first address. This script
    /// exists only here: the app has no way to send anything but a reply.
    static let sendToSelfScript = """
    on run argv
    	set aid to item 1 of argv
    	set theSubject to item 2 of argv
    	set theBody to item 3 of argv
    	tell application "Mail"
    		set addrs to email addresses of account id aid
    		if (count of addrs) is 0 then error "The account has no address." number 9101
    		set myAddress to (item 1 of addrs) as text
    		set m to make new outgoing message with properties {subject:theSubject, content:theBody, visible:false}
    		tell m
    			make new to recipient at end of to recipients with properties {address:myAddress}
    		end tell
    		set sender of m to myAddress
    		if (count of to recipients of m) is not 1 then error "The test message has the wrong recipients." number 9102
    		if (address of to recipient 1 of m) is not myAddress then error "The test message has the wrong recipient." number 9103
    		send m
    		repeat 60 times
    			delay 0.25
    			try
    				if not (exists m) then return "sent"
    			on error
    				return "sent"
    			end try
    		end repeat
    		return "held"
    	end tell
    end run
    """

    /// Read only: "true" or "false", whether Mail marks the message as replied to.
    static let repliedScript = """
    on run argv
    	return my repliedState(item 1 of argv, item 2 of argv)
    end run

    on repliedState(aid, messageNumber)
    	tell application "Mail"
    		set mb to missing value
    		repeat with candidate in (every mailbox of account id aid)
    			if (name of candidate) is "INBOX" or (name of candidate) is "Inbox" then set mb to contents of candidate
    		end repeat
    		if mb is missing value then return "no inbox"
    		return (was replied to of («class mssg» id (messageNumber as integer) of mb)) as text
    	end tell
    end repliedState
    """

    /// Read only: how many messages Mail lists as being written carry the marker.
    static let listedScript = """
    on run argv
    	return my countListed(item 1 of argv)
    end run

    on countListed(testMarker)
    	tell application "Mail"
    		set matchCount to 0
    		repeat with draftItem in (get every outgoing message)
    			try
    				if (subject of draftItem as text) contains testMarker then set matchCount to matchCount + 1
    			end try
    		end repeat
    		return matchCount as text
    	end tell
    end countListed
    """

    static func inline(_ source: String, _ arguments: [String]) async throws -> String {
        let folder = URL(fileURLWithPath: Bundle.main.bundlePath)
        let script = folder.appendingPathComponent("inline-check.applescript")
        try source.write(to: script, atomically: true, encoding: .utf8)
        return try await osascript(script, arguments)
    }

    static func sendTestMessage(accountID: String, subject: String, body: String) async throws -> String {
        guard MailBridge.isMailRunning else { throw MailError.mailNotRunning }
        let folder = URL(fileURLWithPath: Bundle.main.bundlePath)
        let script = folder.appendingPathComponent("send-to-self.applescript")
        try sendToSelfScript.write(to: script, atomically: true, encoding: .utf8)
        return try await osascript(script, [accountID, subject, body])
    }

    static func osascript(_ script: URL, _ arguments: [String]) async throws -> String {
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = [script.path] + arguments
                let out = Pipe()
                let err = Pipe()
                process.standardOutput = out
                process.standardError = err
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: killer)
                let output = out.fileHandleForReading.readDataToEndOfFile()
                let problems = err.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                killer.cancel()
                guard process.terminationStatus == 0 else {
                    continuation.resume(throwing: MailError(scriptOutput: String(decoding: problems, as: UTF8.self)))
                    return
                }
                continuation.resume(returning: String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }
}
