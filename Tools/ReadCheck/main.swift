import AppKit
import Foundation

// Developer aid, never part of the app: checks on REAL mail how MailBar reads the messages in
// your inboxes. It is compiled and started by Tools/read-check.sh together with the app's own
// code for talking to Mail and for reading messages, so what runs here is what the app does
// when you open a message.
//
// It only reads. It sends nothing, changes nothing (not even which messages count as read),
// opens no window and starts no app; what it reads stays in memory and is gone when it ends.
// It prints numbers only: never a sender, a subject, an address or a word of any message.

@main
@MainActor
struct ReadCheck {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.first == "run" else {
            print("""
            Checks on real mail how MailBar reads the messages in your inboxes.

              Tools/read-check.sh run [--messages <number>]
                  reads the newest messages of your inboxes (40 unless you say otherwise, 200
                  at most) the way MailBar does when you open one, and reports in numbers how
                  that went: how many it could read itself, how many have a formatted version,
                  how long it took, for how many your mail provider vouches for the sender.

            It only reads: nothing is sent, changed, marked or opened, and it prints numbers
            only, never a sender, a subject or a word of any message. Mail must be open.
            """)
            return
        }
        let asked = value(of: "--messages", in: arguments).flatMap(Int.init) ?? 40
        do {
            exit(try await run(messages: min(max(asked, 1), 200)) ? 0 : 1)
        } catch {
            print("STOPPED: \(describe(error))")
            exit(1)
        }
    }

    static func value(of flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// What went wrong, without anything Mail said: its words can name accounts and mailboxes.
    static func describe(_ error: Error) -> String {
        switch error as? MailError {
        case .notAuthorized: return "macOS has not allowed this program to control Mail (System Settings › Privacy & Security › Automation)."
        case .timedOut: return "Mail took too long to answer."
        case .mailNotRunning: return "Mail is not open. Open it and try again."
        case .messageGone: return "A message was no longer where it had been."
        case .noInbox: return "An account has no inbox."
        case .noArchiveMailbox, .script, nil: return "Mail reported an error."
        }
    }

    // MARK: What is counted

    struct Tally {
        var gone = 0
        var errors = 0
        var tooLarge = 0
        var nothingToShow = 0
        var read = 0

        var formatted = 0
        var formattedOnly = 0
        var plainOnly = 0
        var withInlinePictures = 0
        var withAttachments = 0
        var withRemoteContent = 0
        var shortened = 0
        var partial = 0
        var encrypted = 0
        var signed = 0
        var junk = 0
        var garbled = 0
        var emptyFromHTML = 0

        var noSingleSender = 0
        var noRecipient = 0
        var replyAllWider = 0
        var cannotQuote = 0

        var sizes: [Int] = []
        var fetchTimes: [Double] = []
        var parseTimes: [Double] = []
        var textTimes: [Double] = []
    }

    /// One message's verdict on its sender, kept until every message has been seen: whose
    /// word counts is learned from all of them.
    struct Verdict {
        var account: String
        var server: String?
        var passed: Bool
        var fromAddress: String
        var shownAddress: String
    }

    // MARK: The check

    static func run(messages wanted: Int) async throws -> Bool {
        guard MailBridge.isMailRunning else { throw MailError.mailNotRunning }

        let listStart = Date()
        let fetched = try await MailBridge.fetch(maxPerAccount: wanted, requests: [])
        let listTime = Date().timeIntervalSince(listStart)
        let messages = Array(fetched.newMessages.sorted { $0.date > $1.date }.prefix(wanted))
        print("MailBar read check: \(fetched.accounts.count) account(s), the \(messages.count) newest message(s) of their inboxes")
        print("  listing the inboxes took \(seconds(listTime))")
        if !fetched.accountErrors.isEmpty {
            print("  accounts Mail could not list: \(fetched.accountErrors.count)")
        }
        guard !messages.isEmpty else {
            print("There is nothing to read.")
            return false
        }

        var tally = Tally()
        var verdicts: [Verdict] = []
        let people = PeopleStore(defaults: MemoryDefaults())

        for message in messages {
            let start = Date()
            let answer: MailBridge.SourceAnswer
            do {
                answer = try await MailBridge.source(accountID: message.accountID, mailID: message.mailID)
            } catch MailError.messageGone {
                tally.gone += 1
                continue
            } catch MailError.notAuthorized {
                throw MailError.notAuthorized
            } catch MailError.mailNotRunning {
                throw MailError.mailNotRunning
            } catch {
                tally.errors += 1
                continue
            }
            tally.fetchTimes.append(Date().timeIntervalSince(start))
            if answer.isJunk { tally.junk += 1 }
            guard let source = answer.source else {
                tally.tooLarge += 1
                continue
            }
            tally.sizes.append(source.unicodeScalars.count)

            let parseStart = Date()
            let parsed = MIMEParser.parse(source)
            tally.parseTimes.append(Date().timeIntervalSince(parseStart))
            if parsed.isPartial { tally.partial += 1 }
            if parsed.isEncrypted { tally.encrypted += 1 }
            if parsed.isSigned { tally.signed += 1 }

            guard let detail = MailDetail(parsed: parsed, ownAddresses: answer.ownAddresses, wasRepliedTo: answer.wasRepliedTo) else {
                tally.nothingToShow += 1
                continue
            }
            tally.read += 1
            let plain = (parsed.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let html = detail.html {
                tally.formatted += 1
                if plain.isEmpty { tally.formattedOnly += 1 }
                let textStart = Date()
                let fromHTML = HTMLText.plainText(from: html)
                tally.textTimes.append(Date().timeIntervalSince(textStart))
                if fromHTML.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { tally.emptyFromHTML += 1 }
                if looksGarbled(fromHTML) { tally.garbled += 1 }
            } else {
                tally.plainOnly += 1
                if looksGarbled(detail.body) { tally.garbled += 1 }
            }
            if !detail.inline.isEmpty { tally.withInlinePictures += 1 }
            if !detail.attachments.isEmpty { tally.withAttachments += 1 }
            if detail.hasRemoteContent { tally.withRemoteContent += 1 }
            if detail.isTruncated { tally.shortened += 1 }

            // What a reply would be worked out from.
            if detail.fromAddress.isEmpty { tally.noSingleSender += 1 }
            let reply = ReplyPlanner.recipients(
                from: detail.fromHeader, replyTo: detail.replyToHeader, to: detail.toHeader, cc: detail.ccHeader,
                ownAddresses: detail.ownAddresses, replyAll: false)
            let replyAll = ReplyPlanner.recipients(
                from: detail.fromHeader, replyTo: detail.replyToHeader, to: detail.toHeader, cc: detail.ccHeader,
                ownAddresses: detail.ownAddresses, replyAll: true)
            if reply.to.isEmpty { tally.noRecipient += 1 }
            if replyAll.allAddresses.count > reply.allAddresses.count { tally.replyAllWider += 1 }
            let quote = ReplyPlanner.quote(detail.body, attribution: "-")
            let whole = ReplyPlanner.body(text: "-", quote: quote)
            if !ReplyPlanner.sameText(whole, whole) { tally.cannotQuote += 1 }

            people.noteAuthServer(detail.authServer, account: message.accountID, message: message.stableKey)
            verdicts.append(Verdict(
                account: message.accountID, server: detail.authServer, passed: detail.senderVerified,
                fromAddress: detail.fromAddress, shownAddress: message.senderAddress))
        }

        report(tally, of: messages.count)
        report(verdicts, accounts: fetched.accounts.map(\.id), people: people)

        let failed = tally.errors > 0 || tally.cannotQuote > 0
        print("")
        print(failed ? "RESULT: something needs a look (see the lines marked with !)." : "RESULT: every message was read.")
        return !failed
    }

    /// Text that was decoded with the wrong character set shows it: "Ã" or "â€" in front of
    /// what should have been one letter, or the sign for a character nobody could read.
    static func looksGarbled(_ text: String) -> Bool {
        if text.unicodeScalars.contains("\u{FFFD}") { return true }
        var marks = 0
        var previous: Unicode.Scalar = " "
        for scalar in text.unicodeScalars {
            if (previous == "\u{C3}" && (0x80...0xBF).contains(scalar.value)) || (previous == "\u{E2}" && scalar == "\u{20AC}") {
                marks += 1
                if marks >= 2 { return true }
            }
            previous = scalar
        }
        return false
    }

    // MARK: The report

    static func report(_ tally: Tally, of total: Int) {
        func line(_ label: String, _ count: Int, alarm: Bool = false) {
            print("  \(alarm && count > 0 ? "!" : " ") \(label.padding(toLength: 62, withPad: " ", startingAt: 0)) \(count)")
        }
        print("")
        print("Reading (\(total) messages)")
        line("read by MailBar itself", tally.read)
        line("left to Mail: too large for MailBar to read (over 4 MB)", tally.tooLarge)
        line("left to Mail: nothing MailBar can show (encrypted, files only)", tally.nothingToShow)
        line("gone from the inbox meanwhile", tally.gone)
        line("could not be read at all", tally.errors, alarm: true)

        print("")
        print("What they hold (of the \(tally.read) read by MailBar)")
        line("with a formatted (HTML) version", tally.formatted)
        line("   of which without a plain-text version", tally.formattedOnly)
        line("plain text only", tally.plainOnly)
        line("with pictures that travel inside the message", tally.withInlinePictures)
        line("that would fetch something from the internet", tally.withRemoteContent)
        line("with attached files", tally.withAttachments)
        line("longer than MailBar shows as text", tally.shortened)
        line("with more parts than MailBar looks at", tally.partial)
        line("encrypted in part", tally.encrypted)
        line("signed", tally.signed)
        line("held by Mail as junk (among all \(total))", tally.junk)
        line("formatted, but no text could be drawn from the HTML", tally.emptyFromHTML, alarm: true)
        line("whose text looks wrongly decoded", tally.garbled, alarm: true)

        print("")
        print("Replying")
        line("without exactly one address in From", tally.noSingleSender)
        line("for which no recipient can be worked out", tally.noRecipient, alarm: true)
        line("where Reply All reaches more people than Reply", tally.replyAllWider)
        line("whose quoted text would not compare equal to itself", tally.cannotQuote, alarm: true)

        print("")
        print("Time and size")
        print("    getting a message from Mail   median \(seconds(median(tally.fetchTimes)))   slowest \(seconds(tally.fetchTimes.max() ?? 0))")
        print("    reading it                    median \(milliseconds(median(tally.parseTimes)))   slowest \(milliseconds(tally.parseTimes.max() ?? 0))")
        print("    HTML into text                median \(milliseconds(median(tally.textTimes)))   slowest \(milliseconds(tally.textTimes.max() ?? 0))")
        let sizes = tally.sizes.map(Double.init)
        print("    size of a message             median \(Int(median(sizes) / 1024)) KB   largest \(Int((sizes.max() ?? 0) / 1024)) KB")
    }

    /// Whose word on a sender the app would take, account by account, had it opened exactly
    /// these messages. Accounts are numbered, not named.
    static func report(_ verdicts: [Verdict], accounts: [String], people: PeopleStore) {
        print("")
        print("Does the mail provider vouch for the sender? (decides whether pictures of a trusted sender load by themselves)")
        for (index, account) in accounts.enumerated() {
            let mine = verdicts.filter { $0.account == account }
            guard !mine.isEmpty else { continue }
            let stamped = mine.filter { $0.server != nil }
            let names = Dictionary(grouping: stamped, by: { PeopleStore.place(of: $0.server) }).mapValues(\.count)
            let top = names.values.max() ?? 0
            let vouched = mine.filter { verdict in
                verdict.passed && !verdict.fromAddress.isEmpty
                    && people.speaksForProvider(verdict.server, account: account)
                    && (verdict.shownAddress.isEmpty || verdict.shownAddress == verdict.fromAddress)
            }
            let differing = mine.filter { !$0.shownAddress.isEmpty && !$0.fromAddress.isEmpty && $0.shownAddress != $0.fromAddress }
            print("    account \(index + 1): \(mine.count) read, \(stamped.count) carry the provider's headers, the verdict standing in \(names.count) place(s) (the commonest on \(top)); "
                + "\(mine.filter(\.passed).count) say the sender is genuine; MailBar would take \(vouched.count) of them as vouched for"
                + (differing.isEmpty ? "" : "; in \(differing.count) the sender Mail shows is not the address in From"))
        }
        print("    (MailBar believes a verdict once it has seen \(PeopleStore.messagesToLearnFrom) messages of an account and the verdict of four in five stood in the same place.)")
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    static func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }
    static func milliseconds(_ value: Double) -> String { String(format: "%.1f ms", value * 1000) }
}
