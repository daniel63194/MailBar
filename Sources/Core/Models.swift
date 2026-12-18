import Foundation

struct MailMessage: Identifiable, Hashable, Codable {
    let accountID: String
    /// Mail's own numeric id; stable while the message stays in its mailbox.
    let mailID: Int
    var date: Date
    var isRead: Bool
    var isFlagged = false
    /// The Message-ID header, without angle brackets.
    var messageID: String
    var sender: String
    var subject: String

    var id: String { "\(accountID)#\(mailID)" }

    /// Identifies the message across launches (previews, reminders, notifications).
    var stableKey: String { messageID.isEmpty ? id : messageID }

    /// "Jane Doe <jane@example.com>" -> "Jane Doe"; a bare address stays as it is.
    var senderName: String {
        let raw = sender.trimmingCharacters(in: .whitespaces)
        guard let open = raw.lastIndex(of: "<") else { return raw.isEmpty ? L("Unknown sender") : raw }
        let name = raw[..<open]
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if !name.isEmpty { return name }
        let address = raw[raw.index(after: open)...].trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        return address.isEmpty ? L("Unknown sender") : address
    }

    /// The sender's address in lower case, or an empty string when there is none.
    var senderAddress: String {
        let raw = sender.trimmingCharacters(in: .whitespaces)
        let address: String
        if let open = raw.lastIndex(of: "<") {
            address = raw[raw.index(after: open)...].trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        } else {
            address = raw
        }
        return address.contains("@") ? address.lowercased() : ""
    }

    /// One or two letters for the round badge next to the message.
    var senderInitials: String {
        guard !sender.trimmingCharacters(in: .whitespaces).isEmpty else { return "?" }
        let words = senderName.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    var displaySubject: String { subject.isEmpty ? L("(No subject)") : subject }

    /// True when this is another message (another number) that carries everything `other`
    /// is known by: its key, its account, the second it arrived in, its sender and subject.
    /// That is what a message Mail has renumbered looks like; it is also what a copy made to
    /// look like it would look like, so it is only asked once `other` itself is gone.
    func passes(for other: MailMessage) -> Bool {
        id != other.id && stableKey == other.stableKey && accountID == other.accountID
            && date == other.date && sender == other.sender && subject == other.subject
    }

    /// Opens this exact message in Mail.
    var mailURL: URL? {
        guard !messageID.isEmpty else { return nil }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~@")
        guard let encoded = messageID.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "message://%3C\(encoded)%3E")
    }
}

struct MailAccount: Identifiable, Hashable {
    let id: String
    let name: String
    /// Unread messages in this account's inbox.
    var unread: Int
}

/// The parts of a message that are only read when it is opened.
struct MailDetail: Equatable {
    /// Addresses the message went to, for display.
    var to: String
    var cc: String
    /// Names of the attached files.
    var attachments: [String]
    /// The message as plain text.
    var body: String
    var isTruncated: Bool
    /// Where the sender says you can unsubscribe, when the message is from a mailing list.
    var unsubscribe: URL?

    /// The message as the sender formatted it; nil when it has no HTML part.
    var html: String?
    /// Pictures the message carries for its HTML, by content id.
    var inline: [String: MIMEResource] = [:]
    /// True when showing the HTML in full would fetch pictures or styles from the internet.
    var hasRemoteContent = false

    /// Header values a reply is worked out from, as the sender wrote them.
    var fromHeader = ""
    var replyToHeader = ""
    var toHeader = ""
    var ccHeader = ""
    /// The addresses of the user's own accounts, which a reply to all leaves out.
    var ownAddresses: [String] = []
    var wasRepliedTo = false

    /// The message, or a part of it, was encrypted. Mail shows its text; MailBar never sends
    /// that text on, because a reply written here would leave unencrypted.
    var isEncrypted = false
    /// The text shown is Mail's reading of the message, not MailBar's own: the message is too
    /// large, Mail would not hand over its source, or nothing in the source was text MailBar
    /// could read. MailBar cannot say then that these words did not arrive encrypted, so they
    /// are shown and never quoted in a reply written here
    /// (`MailBridge.detail(fromMailsReading:answer:parsed:)`).
    var isUnchecked = false

    /// True when MailBar leaves the answer to Mail: the message arrived encrypted (Mail
    /// encrypts the answer, MailBar could not), or so little of it could be read, not even
    /// who it is from, that nothing says whether it did.
    var isAnsweredInMail: Bool { isEncrypted || (isUnchecked && fromHeader.isEmpty) }
    /// The message carries a signature. MailBar does not check signatures.
    var isSigned = false
    /// Mail holds the message for junk. It is shown as plain text, without pictures.
    var isJunk = false
    /// The Authentication-Results headers on top of the message say that it comes from the
    /// address in its From line. It is the provider's word only when `authServer` is where
    /// the verdicts of the account's mail stand (see `AppModel.vouchedSender`).
    var senderVerified = false
    /// Where that verdict stands: the names of the servers that wrote the headers from the
    /// topmost one down to the one that holds it (`MailAuth.Verdict.server`); nil when the
    /// message has no such header at all.
    var authServer: String?
    /// The one address in the message's own From line, in lower case; empty when there is
    /// not exactly one. This, not the name Mail shows, is what a verdict is about.
    var fromAddress = ""

    /// Longer messages are cut here; the rest is one click away in Mail.
    static let bodyLimit = 40_000
}

extension MailDetail {
    /// What a message's source holds, or nil when it has nothing that can be shown (encrypted
    /// mail, a message that is only attachments): Mail is then asked for its own rendering.
    init?(parsed: ParsedMail, ownAddresses: [String], wasRepliedTo: Bool) {
        let html = parsed.html.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        var text = (parsed.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty, let html {
            text = HTMLText.plainText(from: html)
        }
        guard html != nil || !text.isEmpty else { return nil }

        let truncated = text.count > Self.bodyLimit
        let toHeader = parsed.header("To") ?? ""
        let ccHeader = parsed.header("Cc") ?? ""
        self.init(
            to: AddressParser.parse(toHeader).map(\.address).joined(separator: ", "),
            cc: AddressParser.parse(ccHeader).map(\.address).joined(separator: ", "),
            attachments: parsed.attachments.map { $0.name.isEmpty ? L("Untitled attachment") : $0.name },
            body: truncated ? String(text.prefix(Self.bodyLimit)) : text,
            isTruncated: truncated || parsed.isPartial,
            unsubscribe: Unsubscribe.target(inHeaders: parsed.rawHeaders),
            html: html,
            inline: parsed.inline,
            hasRemoteContent: html.map(HTMLMail.refersToRemoteContent) ?? false,
            fromHeader: parsed.header("From") ?? "",
            replyToHeader: parsed.header("Reply-To") ?? "",
            toHeader: toHeader,
            ccHeader: ccHeader,
            ownAddresses: ownAddresses,
            wasRepliedTo: wasRepliedTo,
            isEncrypted: parsed.isEncrypted,
            isSigned: parsed.isSigned,
            senderVerified: MailAuth.vouchesForSender(headers: parsed.headers),
            authServer: MailAuth.verdict(headers: parsed.headers)?.server,
            fromAddress: MailAuth.address(inFrom: parsed.header("From") ?? ""))
    }
}

enum MailAction: String {
    case read, unread, flag, unflag, trash, archive, reply, replyAll = "replyall", forward
}

struct MessageStatus: Equatable {
    var accountID: String
    var mailID: Int
    var isRead: Bool
    var isFlagged: Bool
}

struct FetchResult {
    var unreadTotal: Int?
    var accounts: [MailAccount] = []
    var newMessages: [MailMessage] = []
    var statuses: [MessageStatus] = []
    var deleted: [(accountID: String, mailID: Int)] = []
    /// Accounts whose inbox was listed during this fetch, with the number of messages in it.
    var inboxSizes: [String: Int] = [:]
    var accountErrors: [String: MailError] = [:]
}

enum MailError: Error, Equatable {
    case notAuthorized
    case timedOut
    case mailNotRunning
    /// The message is no longer in the inbox (moved, deleted or archived elsewhere).
    case messageGone
    case noArchiveMailbox
    case noInbox
    case script(String)

    /// Builds the error from what osascript printed, e.g. "… execution error: Mail got an error: … (-1728)".
    init(scriptOutput: String) {
        let text = scriptOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        var number: Int?
        if let open = text.lastIndex(of: "("), text.hasSuffix(")") {
            number = Int(text[text.index(after: open)..<text.index(before: text.endIndex)])
        }
        self.init(number: number, text: text)
    }

    init(number: Int?, text: String) {
        switch number {
        case -1743: self = .notAuthorized
        case -1712: self = .timedOut
        case -600, -609: self = .mailNotRunning
        case -1728, -1719: self = .messageGone
        case 9001: self = .noArchiveMailbox
        case 9002: self = .noInbox
        default:
            var message = text
            if let range = message.range(of: "execution error: ") {
                message = String(message[range.upperBound...])
            }
            self = .script(message.isEmpty ? L("Mail did not answer.") : message)
        }
    }

    /// The same, except that whatever Mail printed is left out: it can name accounts and
    /// mailboxes, and this text goes into notifications.
    var safeMessage: String {
        if case .script = self { return L("Mail reported an error.") }
        return message
    }

    var message: String {
        switch self {
        case .notAuthorized:
            return L("MailBar isn't allowed to control Mail. Allow it in System Settings › Privacy & Security › Automation.")
        case .timedOut:
            return L("Mail took too long to answer.")
        case .mailNotRunning:
            return L("Mail isn't open.")
        case .messageGone:
            return L("This message is no longer in the inbox.")
        case .noArchiveMailbox:
            return L("This account has no Archive mailbox that MailBar recognises. Archive the message in Mail instead.")
        case .noInbox:
            return L("This account has no inbox.")
        case .script(let text):
            return text
        }
    }
}

enum MailFilter: String, CaseIterable {
    case all, unread, vip, flagged, snoozed
    /// Messages with a reply that was begun here and has not gone out.
    case drafts

    var title: String {
        switch self {
        case .all: return L("All")
        case .unread: return L("Unread")
        case .vip: return L("VIP")
        case .flagged: return L("Flagged")
        case .snoozed: return L("Snoozed")
        case .drafts: return L("Drafts")
        }
    }
}

/// What the number next to the menu bar icon counts.
enum BadgeMode: String, CaseIterable {
    case new, unread, none

    var title: String {
        switch self {
        case .new: return L("New since you last looked")
        case .unread: return L("All unread messages")
        case .none: return L("Nothing, just the icon")
        }
    }
}

enum NotifyMode: String, CaseIterable {
    case off, important, all

    var title: String {
        switch self {
        case .off: return L("Nothing")
        case .important: return L("VIPs and verification codes")
        case .all: return L("All new mail")
        }
    }
}

/// How big the popover is. Newsletters are laid out for about 600 points of width.
enum PopoverSize: String, CaseIterable {
    case compact, medium, large

    var title: String {
        switch self {
        case .compact: return L("Compact")
        case .medium: return L("Medium")
        case .large: return L("Large")
        }
    }

    var size: CGSize {
        switch self {
        case .compact: return CGSize(width: 440, height: 600)
        case .medium: return CGSize(width: 520, height: 680)
        case .large: return CGSize(width: 620, height: 760)
        }
    }
}

/// What Mail is asked to do with a reply written in MailBar.
enum ReplyMode: String, Equatable {
    /// Check Mail's reply against what the user saw, then send it.
    case send
    /// Check it the same way, then show it in Mail instead of sending it.
    case check
    /// Carry the text over into Mail's own reply window.
    case window
}

/// Why a reply was not sent, when it is certain that it wasn't.
enum ReplyProblem: Equatable {
    /// The message in Mail is no longer the one the reply was written for.
    case wrongMessage
    /// Mail's reply did not hold the text that was written.
    case text
    /// Mail's reply was addressed to other people than MailBar showed: these.
    case recipients([String])
    /// Mail would have sent it from this address, which is not one of the user's own.
    case sender(String)
    /// Mail failed while the reply was being prepared.
    case preparing
    /// Mail stopped answering before it was asked to send.
    case stalled
}

/// What came of handing a reply to Mail. Three things can be true of a reply afterwards: it
/// was sent, it was not sent, or nobody knows. The third must never be mistaken for either
/// of the others: the first loses a reply, the second sends it twice.
enum ReplyOutcome: Equatable {
    case sent
    /// Nothing was sent, and that is certain.
    case notSent(ReplyProblem)
    /// Mail was asked to send and never said what came of it. The reply may have gone out.
    case unknown
    /// Mail was asked to send and still holds the reply: most likely it is asking the user
    /// something about it. The reply is on the screen in Mail, and may yet go out from there.
    case held
    /// Everything matched, and the reply is in front in Mail, unsent (`ReplyMode.check`).
    case checked
    /// The reply is in Mail's own window. `filled` is false when the text could not be put
    /// into it.
    case openedInMail(filled: Bool)
}

/// 7 -> "7", 1250 -> "1.2K", 31290 -> "31K"
func compactCount(_ value: Int) -> String {
    switch value {
    case ..<1000:
        return "\(value)"
    case ..<10_000:
        let tenths = value / 100
        return tenths % 10 == 0 ? "\(tenths / 10)K" : "\(tenths / 10).\(tenths % 10)K"
    case ..<1_000_000:
        return "\(value / 1000)K"
    default:
        return "\(value / 1_000_000)M"
    }
}
