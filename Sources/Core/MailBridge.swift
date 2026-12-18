import AppKit
import Foundation

/// What to ask Mail about one account during a refresh.
struct AccountRequest: Equatable {
    var accountID: String
    /// Messages the app already has; their read and flag status is checked by id, which is fast.
    var knownIDs: [Int]
    /// Also look at the top of the inbox for messages the app doesn't have yet. This is the
    /// slow part on very large mailboxes, so it is only asked for when something changed.
    var checkTop: Bool
}

/// Everything MailBar asks of the Mail app goes through here, as AppleScripts run by
/// /usr/bin/osascript. Running them in a child process keeps a slow answer from Mail away from
/// the app's own threads, and lets a stuck script be stopped.
///
/// The scripts are shipped as text. osascript rewrites a compiled script file after running
/// it, and a file that changes inside the app bundle breaks the app's code signature.
enum MailBridge {
    static let mailBundleID = "com.apple.mail"

    /// True in a process that must never talk to Mail: the automated tests, and the app while
    /// it shows made-up mail (demo, snapshots, self-test). Every request then fails before a
    /// script is started, whatever the code that asked believes. Once set it stays set.
    private(set) static var isSealed = NSClassFromString("XCTestCase") != nil

    static func seal() { isSealed = true }

    static let sealedError = MailError.script("MailBar is showing made-up mail and does not talk to Mail.")

    static var isMailRunning: Bool {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: mailBundleID).isEmpty { return true }
        // AppKit keeps that list current through the main run loop. A program without one
        // (the command-line tools that try MailBar on real mail) is told, a few seconds
        // after it started, that nothing is running at all. The system's own list of
        // processes has no such blind spot, so a "no" is checked there before it is believed.
        return isRunning(executable: mailExecutable)
    }

    /// Mail's program file, as the system's list of processes names it.
    private static let mailExecutable: String = {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: mailBundleID),
              let program = Bundle(url: app)?.executableURL else {
            return "/System/Applications/Mail.app/Contents/MacOS/Mail"
        }
        return program.resolvingSymlinksInPath().path
    }()

    /// True when a process of this user runs this very program file. Somebody else who is
    /// logged in on the same Mac may have the program open as well: theirs does not count,
    /// or MailBar would take Mail for open and start this user's Mail with its next script.
    static func isRunning(executable: String) -> Bool {
        var pids = [pid_t](repeating: 0, count: 16_384)
        let listed = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard listed > 0 else { return false }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let user = getuid()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        for pid in pids.prefix(min(Int(listed), pids.count)) where pid > 0 {
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0, String(cString: path) == executable else { continue }
            // Whose it is. A process that does not say is not taken for ours.
            var info = proc_bsdinfo()
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == user { return true }
        }
        return false
    }

    /// Opens Mail; `hidden` starts it in the background without bringing it forward.
    static func openMail(hidden: Bool = false) {
        guard !isSealed else { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: mailBundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !hidden
        configuration.hides = hidden
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    // MARK: Reading

    /// Accounts that aren't in `requests` are read from scratch.
    static func fetch(maxPerAccount: Int, requests: [AccountRequest]) async throws -> FetchResult {
        var args = [String(maxPerAccount)]
        for request in requests {
            args.append(request.accountID)
            args.append(request.knownIDs.isEmpty ? "-" : request.knownIDs.map(String.init).joined(separator: ","))
            args.append(request.checkTop ? "1" : "0")
        }
        let output = try await runScript(named: "fetch", arguments: args, timeout: 180)
        return parse(output)
    }

    /// Sources larger than this are not asked for: they would bring every attachment along.
    static let sourceLimit = 4_000_000

    /// The message as it was sent (its raw source), with what Mail knows about it.
    static func source(accountID: String, mailID: Int) async throws -> SourceAnswer {
        let output = try await runScript(
            named: "detail", arguments: [accountID, String(mailID), String(sourceLimit)], timeout: 60)
        guard let answer = parseSource(output) else {
            throw MailError.script(L("Mail returned an unexpected answer."))
        }
        return answer
    }

    static func detail(accountID: String, mailID: Int) async throws -> MailDetail {
        let answer = try await source(accountID: accountID, mailID: mailID)
        var parsed: ParsedMail?
        if let source = answer.source {
            // A few megabytes at most, but still not something to do on the main thread.
            let read = await Task.detached(priority: .userInitiated) { MIMEParser.parse(source) }.value
            if var detail = MailDetail(parsed: read, ownAddresses: answer.ownAddresses, wasRepliedTo: answer.wasRepliedTo) {
                detail.isJunk = answer.isJunk
                return detail
            }
            parsed = read
        }
        // Nothing in the source that MailBar can show (too large, encrypted, attachments
        // only): Mail converts the message itself, which is slower but always gives its text.
        let converted = try await runScript(named: "content", arguments: [accountID, String(mailID)], timeout: 90)
        guard let detail = parseDetail(converted) else {
            throw MailError.script(L("Mail returned an unexpected answer."))
        }
        return self.detail(fromMailsReading: detail, answer: answer, parsed: parsed)
    }

    /// What Mail's own reading of a message becomes when MailBar could show nothing of the
    /// message itself. `parsed` is what MailBar found in the source, nil when it did not get
    /// the source at all (too large, or Mail would not give it).
    static func detail(fromMailsReading converted: MailDetail, answer: SourceAnswer, parsed: ParsedMail?) -> MailDetail {
        var detail = converted
        detail.ownAddresses = answer.ownAddresses
        detail.wasRepliedTo = answer.wasRepliedTo
        detail.isJunk = answer.isJunk
        // Without the source, the headers are all there is to tell an encrypted message by.
        detail.isEncrypted = (parsed?.isEncrypted ?? false) || detail.isEncrypted
        detail.isSigned = parsed?.isSigned ?? false
        // This text is Mail's reading, not MailBar's. Mail decrypts what it can, and it looks
        // further into a message than MailBar does: deeper down, at more parts, at kinds of
        // text MailBar leaves alone. Where in the message Mail found these words is not
        // known here, so they are shown and never quoted. A message built to hide an
        // encrypted part from MailBar must not get its text sent back in the clear with
        // the next reply.
        detail.isUnchecked = true
        return detail
    }

    /// True when a message's own Content-Type says that it is encrypted (S/MIME or PGP/MIME).
    /// Used where the source was not read, so the headers are all MailBar has.
    static func saysEncrypted(contentType: String) -> Bool {
        let value = contentType.lowercased()
        let type = value.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        switch type {
        case "multipart/encrypted":
            return true
        case "application/pkcs7-mime", "application/x-pkcs7-mime":
            // The same type carries messages that are only signed, and says so.
            return !value.contains("signed-data") && !value.contains("certs-only")
        default:
            return false
        }
    }

    /// The first `maxChars` characters of each message's text; nil where it couldn't be read.
    static func previews(maxChars: Int, ids: [String: [Int]]) async throws -> [(accountID: String, mailID: Int, text: String?)] {
        let output = try await runScript(named: "previews", arguments: [String(maxChars)] + pairs(ids), timeout: 90)
        return parsePreviews(output)
    }

    // MARK: Acting

    /// `messageID`, when given, is the Message-ID the message under `mailID` must still carry
    /// for anything to be done: a message MailBar knows only by its number (it has left the
    /// list) may have been moved, and another message could have been given that number.
    static func perform(_ action: MailAction, accountID: String, mailID: Int, messageID: String = "") async throws {
        // Reply, Reply All and Forward open a window in Mail because the user asked for one
        // just now; they may start Mail. Everything else waits for Mail to be open.
        let opensWindow = action == .reply || action == .replyAll || action == .forward
        _ = try await runScript(
            named: "action", arguments: [accountID, String(mailID), action.rawValue] + (messageID.isEmpty ? [] : [messageID]),
            timeout: 60, mayStartMail: opensWindow)
    }

    /// Marks several messages as read (or unread) in one go.
    static func setRead(_ read: Bool, ids: [String: [Int]]) async throws {
        _ = try await runScript(named: "bulk", arguments: [read ? "read" : "unread"] + pairs(ids), timeout: 120)
    }

    /// Opens an empty compose window in Mail.
    static func compose() async throws {
        _ = try await runScript(named: "compose", arguments: [], timeout: 30, mayStartMail: true)
    }

    // MARK: Replying

    /// Hands a reply to Mail: to be sent, to be checked without sending, or to be carried
    /// over into Mail's own window (see `ReplyMode`).
    ///
    /// `messageID` is the Message-ID of the message being answered: Mail is only asked for a
    /// reply when the message it finds under `mailID` still is that message. `expected` are
    /// the addresses the user was shown; Mail's reply must go to exactly those.
    ///
    /// An error thrown from here means that nothing was sent and that Mail holds no reply.
    /// Everything else, the case where nobody knows included, comes back as a `ReplyOutcome`.
    static func reply(accountID: String, mailID: Int, messageID: String, toAll: Bool, text: String,
                      expected: [String], mode: ReplyMode) async throws -> ReplyOutcome {
        guard !isSealed else { throw sealedError }
        // A reply goes out some seconds after Send, or when a queue gets to it. By then Mail
        // may have been quit, and a script that talks to Mail would start it again.
        if mode != .window, !isMailRunning { throw MailError.mailNotRunning }

        // Text and addresses go through files only this user can read, not through the
        // command line, where every process on the Mac could see them.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(handoverPrefix + UUID().uuidString, isDirectory: true)
        // The sweep that clears away what earlier runs left behind must not take this one.
        setHandover(folder.lastPathComponent, inUse: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            setHandover(folder.lastPathComponent, inUse: false)
        }
        let text = plainLines(text)
        let request = ([messageID] + expected).map(singleLine).joined(separator: "\n")
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            throw MailError.script(L("The reply couldn't be handed to Mail."))
        }
        for (name, content) in [("text.txt", text), ("request.txt", request)] {
            guard FileManager.default.createFile(
                atPath: folder.appendingPathComponent(name).path, contents: Data(content.utf8),
                attributes: [.posixPermissions: 0o600]) else {
                throw MailError.script(L("The reply couldn't be handed to Mail."))
            }
        }

        let answer: String
        do {
            // The script gives up on each step by itself, well before this limit, and then
            // says how far it got. The limit is for a script that hangs outright.
            answer = try await runScript(
                named: "reply",
                arguments: [accountID, String(mailID), toAll ? "all" : "one", folder.path, mode.rawValue],
                timeout: 330, mayStartMail: mode == .window)
        } catch {
            return try await outcome(
                afterFailure: error, progress: progress(in: folder), folderIsGone: !FileManager.default.fileExists(atPath: folder.path))
        }
        if let outcome = parseReply(answer) { return outcome }
        return try await outcome(
            afterFailure: MailError.script(L("Mail returned an unexpected answer.")),
            progress: progress(in: folder), folderIsGone: !FileManager.default.fileExists(atPath: folder.path))
    }

    static let handoverPrefix = "MailBar-"

    private static let handoverLock = NSLock()
    /// The names of the handover folders of replies that are with Mail at this moment.
    private static var handoversInUse: Set<String> = []

    /// Says that the handover folder of this name belongs to a reply that is with Mail now,
    /// or that it no longer does.
    static func setHandover(_ name: String, inUse: Bool) {
        handoverLock.withLock {
            if inUse { handoversInUse.insert(name) } else { handoversInUse.remove(name) }
        }
    }

    /// The text with one kind of line ending. Mail turns every kind into a line break of its
    /// own; handing it line feeds only leaves nothing to compare wrongly afterwards.
    static func plainLines(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for character in text {
            // "\r\n" is one Character in Swift, like every other line ending.
            if character.isNewline { out.append("\n") } else { out.append(character) }
        }
        return out
    }

    /// What the reply script wrote down about how far it got; nil when it wrote nothing.
    static func progress(in folder: URL) -> String? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("progress.txt")) else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// What is true of a reply whose script never answered (it was stopped, or it failed),
    /// going by the last thing the script wrote down. Throws `error` when nothing had been
    /// made in Mail yet. `folderIsGone`: what the script wrote down can no longer be read, so
    /// nobody knows how far it got.
    static func outcome(afterFailure error: Error, progress: String?, folderIsGone: Bool = false) async throws -> ReplyOutcome {
        if folderIsGone, progress == nil { return .unknown }
        switch replyStage(progress) {
        case .nothingMade:
            throw error
        case .mayHaveMade(let known):
            // Mail was asked for the reply and did not answer in time. It may still make it
            // later, where nobody sees it: whatever it has made by now is put on the screen.
            await showReplies(notAmong: known)
            return .notSent(.stalled)
        case .made(let replyID):
            // Mail holds a reply that nobody can see. Put it on the screen if Mail still
            // answers; it was not sent either way.
            if let replyID { await showStrayReply(replyID) }
            return .notSent(.stalled)
        case .decidedNotToSend:
            return .notSent(.preparing)
        case .askedToSend:
            // If Mail still has it, it is most likely asking something about it on a window
            // nobody sees. Showing it changes nothing about what is known: only Mail knows.
            if let replyID = replyID(in: progress) { await showStrayReply(replyID) }
            return .unknown
        case .heldByMail:
            // The script noted this before it could show the reply: on the screen with it.
            if let replyID = replyID(in: progress) { await showStrayReply(replyID) }
            return .held
        case .sent:
            return .sent
        }
    }

    enum ReplyStage: Equatable {
        case nothingMade
        /// Mail was asked to make the reply and had not answered when the script stopped.
        /// `known` are the replies Mail already had before, by their ids.
        case mayHaveMade(known: [Int])
        case made(replyID: Int?)
        case decidedNotToSend
        case askedToSend
        /// Asked to send, and Mail still had the reply when the script stopped waiting.
        case heldByMail
        case sent
    }

    /// The script adds a line for every stage it reaches. The last line that can be read
    /// counts: one that was cut short while it was being written says nothing, and the stage
    /// before it still holds.
    static func replyStage(_ progress: String?) -> ReplyStage {
        for line in (progress ?? "").split(whereSeparator: \.isNewline).reversed() {
            let words = line.split(separator: " ").map(String.init)
            switch words.first {
            case "created":
                let id = words.count > 1 ? Int(words[1]) : nil
                return .made(replyID: id == 0 ? nil : id)
            case "creating":
                // "creating 3,5 ." The full stop closes the line: a list that was cut short
                // while it was written is not taken for the whole list.
                guard words.last == "." else { continue }
                let ids = words.count > 2 ? words[1].split(separator: ",").compactMap { Int($0) } : []
                return .mayHaveMade(known: ids)
            case "notsent": return .decidedNotToSend
            case "sending": return .askedToSend
            case "held": return .heldByMail
            case "sent": return .sent
            case "start", "uncreated": return .nothingMade
            default: continue
            }
        }
        return .nothingMade
    }

    /// The id Mail gave the reply, from the line the script wrote when it was made.
    static func replyID(in progress: String?) -> Int? {
        for line in (progress ?? "").split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ").map(String.init)
            if words.first == "created", words.count > 1, let id = Int(words[1]), id != 0 { return id }
        }
        return nil
    }

    /// Best effort: a reply left behind where nobody sees it is put on the screen in Mail.
    private static func showStrayReply(_ replyID: Int) async {
        guard isMailRunning else { return }
        _ = try? await runScript(named: "tidy", arguments: [String(replyID)], timeout: 30)
    }

    /// Best effort: every reply Mail holds that it did not hold before is put on the screen.
    private static func showReplies(notAmong known: [Int]) async {
        guard isMailRunning else { return }
        let list = known.isEmpty ? "-" : known.map(String.init).joined(separator: ",")
        _ = try? await runScript(named: "tidy", arguments: ["since", list], timeout: 60)
    }

    /// Text for one line of a file the scripts read line by line.
    private static func singleLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ")
    }

    /// Removes what an earlier run left in the temporary folder: a reply's text, if MailBar
    /// was stopped while Mail had it. Anything younger may belong to a reply on its way.
    static func sweepHandoverFolders(olderThan age: TimeInterval = 900, in directory: URL = FileManager.default.temporaryDirectory) {
        let manager = FileManager.default
        guard let entries = try? manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]) else { return }
        let inUse = handoverLock.withLock { handoversInUse }
        for entry in entries where entry.lastPathComponent.hasPrefix(handoverPrefix) {
            let name = String(entry.lastPathComponent.dropFirst(handoverPrefix.count))
            guard UUID(uuidString: name) != nil, !inUse.contains(entry.lastPathComponent),
                  let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]),
                  values.isDirectory == true,
                  let changed = values.contentModificationDate, Date().timeIntervalSince(changed) > age else { continue }
            try? manager.removeItem(at: entry)
        }
    }

    private static func pairs(_ ids: [String: [Int]]) -> [String] {
        ids.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.flatMap { accountID, list in
            [accountID, list.map(String.init).joined(separator: ",")]
        }
    }

    // MARK: Parsing

    private static let recordSeparator: Character = "\u{1E}"
    private static let fieldSeparator: Character = "\u{1F}"

    static func parse(_ output: String) -> FetchResult {
        var result = FetchResult()
        let calendar = Calendar.current
        for record in output.split(separator: recordSeparator, omittingEmptySubsequences: true) {
            let f = record.split(separator: fieldSeparator, omittingEmptySubsequences: false).map(String.init)
            guard let kind = f.first else { continue }
            switch kind {
            case "U" where f.count >= 2:
                result.unreadTotal = Int(f[1].trimmingCharacters(in: .whitespacesAndNewlines))
            case "A" where f.count >= 3:
                let unread = f.count >= 4 ? Int(f[3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 : 0
                result.accounts.append(MailAccount(id: f[1], name: f[2], unread: unread))
            case "N" where f.count >= 9:
                guard let mailID = Int(f[2]) else { continue }
                // The subject is last; if it ever contained the field separator, keep all of it.
                let subject = f[8...].joined(separator: " ")
                result.newMessages.append(MailMessage(
                    accountID: f[1],
                    mailID: mailID,
                    date: parseDate(f[3], calendar: calendar),
                    isRead: f[4] == "1",
                    isFlagged: f[5] == "1",
                    messageID: f[6],
                    sender: f[7],
                    subject: subject.trimmingCharacters(in: .whitespacesAndNewlines)))
            case "S" where f.count >= 5:
                guard let mailID = Int(f[2]) else { continue }
                result.statuses.append(MessageStatus(
                    accountID: f[1], mailID: mailID, isRead: f[3] == "1", isFlagged: f[4].hasPrefix("1")))
            case "D" where f.count >= 3:
                guard let mailID = Int(f[2].trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
                result.deleted.append((f[1], mailID))
            case "T" where f.count >= 3:
                result.inboxSizes[f[1]] = Int(f[2].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            case "E" where f.count >= 4:
                result.accountErrors[f[1]] = MailError(number: Int(f[2]), text: f[3...].joined(separator: " "))
            default:
                continue
            }
        }
        return result
    }

    struct SourceAnswer: Equatable {
        var size: Int
        var wasRepliedTo: Bool
        var isJunk = false
        var ownAddresses: [String]
        /// nil when the message was too large to ask for.
        var source: String?
    }

    static func parseSource(_ output: String) -> SourceAnswer? {
        // The source comes last and may contain anything, the separator included.
        let f = output.split(separator: fieldSeparator, maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard f.count == 5 else { return nil }
        let own = f[2].split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains("@") }
        // Two flags, one character each: replied to, held for junk.
        let flags = Array(f[1])
        return SourceAnswer(
            size: Int(f[0].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
            wasRepliedTo: flags.first == "1",
            isJunk: flags.count > 1 && flags[1] == "1",
            ownAddresses: own,
            source: f[3] == "source" && !f[4].isEmpty ? f[4] : nil)
    }

    static func parseReply(_ output: String) -> ReplyOutcome? {
        let f = output.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: fieldSeparator, omittingEmptySubsequences: false).map(String.init)
        let detail = f.count > 2 ? f[2] : ""
        switch f.first {
        case "sent":
            return .sent
        case "checked":
            return .checked
        case "window":
            // "plain" is Mail's own reply with nothing to put into it: nothing is missing.
            return .openedInMail(filled: f.count > 1 && f[1] != "empty")
        case "review":
            switch f.count > 1 ? f[1] : "" {
            case "original":
                return .notSent(.wrongMessage)
            case "text":
                return .notSent(.text)
            case "recipients":
                let addresses = detail.split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                return .notSent(.recipients(addresses))
            case "sender":
                return .notSent(.sender(detail.trimmingCharacters(in: .whitespacesAndNewlines)))
            case "fill-error":
                return .notSent(.preparing)
            case "held":
                return .held
            default:
                // "send-error": Mail failed, quit or took too long while sending, and only
                // Mail knows how far it got. A reason this version does not know is treated
                // the same way: "not sent" is only said when it is certain.
                return .unknown
            }
        default:
            return nil
        }
    }

    static func parseDetail(_ output: String) -> MailDetail? {
        let f = output.split(separator: fieldSeparator, maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard f.count == 5 else { return nil }
        var body = f[4]
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FFFC}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = MailDetail.bodyLimit
        let truncated = body.count > limit
        if truncated { body = String(body.prefix(limit)) }
        let attachments = f[2].split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // The reply is worked out from the headers, names included.
        let headers = MIMEParser.parse(f[3] + "\n\n")
        return MailDetail(
            to: f[0],
            cc: f[1],
            attachments: attachments,
            body: body,
            isTruncated: truncated,
            unsubscribe: Unsubscribe.target(inHeaders: f[3]),
            fromHeader: headers.header("From") ?? "",
            replyToHeader: headers.header("Reply-To") ?? "",
            toHeader: headers.header("To") ?? f[0],
            ccHeader: headers.header("Cc") ?? f[1],
            isEncrypted: saysEncrypted(contentType: headers.header("Content-Type") ?? ""),
            senderVerified: MailAuth.vouchesForSender(headers: headers.headers),
            authServer: MailAuth.verdict(headers: headers.headers)?.server,
            fromAddress: MailAuth.address(inFrom: headers.header("From") ?? ""))
    }

    static func parsePreviews(_ output: String) -> [(accountID: String, mailID: Int, text: String?)] {
        var rows: [(accountID: String, mailID: Int, text: String?)] = []
        for record in output.split(separator: recordSeparator, omittingEmptySubsequences: true) {
            let f = record.split(separator: fieldSeparator, maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 3, let mailID = Int(f[2].trimmingCharacters(in: .whitespacesAndNewlines)) else { continue }
            if f[0] == "P", f.count == 4 {
                rows.append((f[1], mailID, f[3]))
            } else if f[0] == "X" {
                rows.append((f[1], mailID, nil))
            }
        }
        return rows
    }

    /// "2026-12-9-36581" (year-month-day-secondsSinceMidnight, local time) -> Date
    static func parseDate(_ text: String, calendar: Calendar) -> Date {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 4 else { return .distantPast }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.second = parts[3]
        return calendar.date(from: components) ?? .distantPast
    }

    // MARK: Running AppleScript

    private final class DataBox: @unchecked Sendable { var data = Data() }

    /// Telling Mail anything starts it when it is not open. Only what the user asks for on
    /// the spot, and that is about a window in Mail, may do that (`mayStartMail`); a refresh,
    /// a message being read or something that was queued a while ago must not.
    private static func runScript(named name: String, arguments: [String], timeout: TimeInterval,
                                  mayStartMail: Bool = false) async throws -> String {
        guard !isSealed else { throw sealedError }
        guard mayStartMail || isMailRunning else { throw MailError.mailNotRunning }
        guard let scriptURL = Bundle.main.url(forResource: name, withExtension: "applescript") else {
            throw MailError.script("The \(name) script is missing from the app bundle.")
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = [scriptURL.path] + arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: MailError.script(error.localizedDescription))
                    return
                }

                let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                killer.cancel()

                if process.terminationReason == .uncaughtSignal {
                    continuation.resume(throwing: MailError.timedOut)
                    return
                }
                guard process.terminationStatus == 0 else {
                    continuation.resume(throwing: MailError(scriptOutput: String(decoding: errBox.data, as: UTF8.self)))
                    return
                }
                var text = String(decoding: outData, as: UTF8.self)
                if text.hasSuffix("\n") { text.removeLast() }
                continuation.resume(returning: text)
            }
        }
    }
}
