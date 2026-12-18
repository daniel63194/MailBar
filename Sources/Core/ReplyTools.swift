import Foundation

extension MailMessage {
    /// Whom a reply to this message goes to, for a sentence, when it goes to `recipients`
    /// (the addresses the composer showed): the sender as the To line shows them when it goes
    /// back to the sender, the address when it goes elsewhere (a Reply-To), nil when it goes
    /// to several people or to nobody known.
    func replyRecipientForText(_ recipients: [String]) -> String? {
        guard recipients.count == 1, let address = recipients.first else { return nil }
        if address.lowercased() == senderAddress.lowercased() { return shownSender }
        return MailAddress(name: "", address: address).shownAddress
    }

    /// The sender, as a sentence about a reply to them names them: the name they wrote, the
    /// way the To line shows it, so that a name written to look like another address is never
    /// given as the one the reply is for (then the address they wrote from stands there).
    var shownSender: String {
        if let sender = AddressParser.parse(sender).first ?? AddressParser.parse(senderAddress).first {
            let name = sender.shownName
            return name.isEmpty ? sender.shownAddress : name
        }
        let name = MailAddress(name: senderName, address: "").shownName
        return name.isEmpty ? L("Unknown sender") : name
    }
}

/// One mailbox of an address header.
struct MailAddress: Hashable, Sendable {
    /// The display name with its quotes and escapes resolved; empty when there is none.
    var name: String
    /// The address as it was written, without the white space around it.
    var address: String
}

extension MailAddress {
    /// The name as it stands beside the address before a reply goes out; "" when it is left
    /// out. A name is whatever the sender wrote, and one that holds an address of its own
    /// reads as somebody else ("Bank <service@bank.example>, Helper" <mallory@evil.example>):
    /// such a name is left out. A name with the signs a list of recipients is written with
    /// ("Rossi, Mario") is kept in quotation marks, so that it reads as one name.
    var shownName: String {
        var cleaned = HTMLMail.legible(name).split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !cleaned.isEmpty, cleaned.lowercased() != address.lowercased() else { return "" }
        if cleaned.contains(where: { "<>@\"\u{FF1C}\u{FF1E}\u{FF20}\u{FE6B}\u{2039}\u{203A}".contains($0) }) { return "" }
        if cleaned.count > 60 { cleaned = String(cleaned.prefix(59)) + "…" }
        return cleaned.contains(where: { ",;:".contains($0) }) ? "\"\(cleaned)\"" : cleaned
    }

    /// The address as it is shown: a domain in letters that can look like others stands in
    /// its xn-- form, the way it is looked up.
    var shownAddress: String {
        let cleaned = HTMLMail.legible(address)
        guard let at = cleaned.lastIndex(of: "@") else { return cleaned }
        let domain = String(cleaned[cleaned.index(after: at)...])
        guard !domain.isEmpty, !domain.allSatisfy(\.isASCII), let url = URL(string: "https://" + domain) else { return cleaned }
        let host = HTMLMail.displayHost(of: url)
        return host.isEmpty ? cleaned : String(cleaned[...at]) + host
    }

    /// "Ada Lovelace <ada@example.com>", or the address alone. The address is always there:
    /// it is what the reply is checked against before it is sent.
    var shown: String {
        let name = shownName
        return name.isEmpty ? shownAddress : "\(name) <\(shownAddress)>"
    }
}

/// Reads the address lists of mail headers.
///
/// The parser is forgiving about how a list is written and strict about what counts as an
/// address: what it returns is shown next to the Send button and compared with what Mail is
/// about to send to, so an entry it cannot make sense of is left out rather than guessed at.
enum AddressParser {
    /// Splits the value of a From, To, Cc or Reply-To header into mailboxes.
    static func parse(_ list: String) -> [MailAddress] {
        let text = Array(list.unicodeScalars)
        var result: [MailAddress] = []
        var entry = Entry()
        var index = 0
        while index < text.count {
            let scalar = text[index]
            index += 1
            switch scalar {
            case "\"":
                // A quoted string: commas, brackets and colons in it mean nothing.
                var raw: [Unicode.Scalar] = [scalar]
                var shown: [Unicode.Scalar] = []
                while index < text.count, text[index] != "\"" {
                    if text[index] == "\\", index + 1 < text.count {
                        raw.append(text[index])
                        index += 1
                    }
                    raw.append(text[index])
                    shown.append(text[index])
                    index += 1
                }
                if index < text.count {
                    raw.append("\"")
                    index += 1
                }
                entry.add(raw: raw, shown: shown, quoted: true)
            case "(":
                // A comment; comments can hold other comments.
                var depth = 1
                var comment: [Unicode.Scalar] = []
                while index < text.count, depth > 0 {
                    var inner = text[index]
                    index += 1
                    if inner == "\\", index < text.count {
                        inner = text[index]
                        index += 1
                    } else if inner == "(" {
                        depth += 1
                    } else if inner == ")" {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    comment.append(inner)
                }
                entry.add(comment: comment)
            case "<":
                entry.openAngle()
            case ">":
                entry.closeAngle()
            case ",", ";":
                // Also ends an angle bracket that was never closed, so that one slip does not
                // swallow the rest of the list.
                entry.finish(into: &result)
                entry = Entry()
            case ":" where entry.isBeforeAddress:
                // "Team: a@example.com, b@example.com;" What came so far names a group.
                entry = Entry()
            default:
                if scalar.properties.isWhitespace {
                    entry.addSpace(scalar)
                } else {
                    entry.add(raw: [scalar], shown: [scalar], quoted: false)
                }
            }
        }
        entry.finish(into: &result)
        return result
    }

    /// True for text, an at sign, text, with nothing in it that an address cannot hold.
    private static func looksLikeAddress(_ text: [Unicode.Scalar]) -> Bool {
        guard let at = text.lastIndex(of: "@"), at > text.startIndex, at < text.endIndex - 1 else { return false }
        for scalar in text {
            if scalar.properties.isWhitespace || scalar.properties.generalCategory == .control { return false }
            // Characters that reorder or hide text have no place in an address; one that
            // carries them is meant to be misread.
            if directionControls.contains(scalar.value) || invisible.contains(scalar.value) { return false }
            switch scalar {
            case "<", ">", "(", ")", ",", ";": return false
            default: continue
            }
        }
        // A second at sign can only stand in a quoted first part: "ada@home"@example.com.
        if text.first != "\"", text[..<at].contains("@") { return false }
        let domain = text[(at + 1)...]
        if domain.first == "[" {
            // A network address: ada@[192.0.2.1].
            return domain.last == "]"
        }
        return domain.allSatisfy { scalar in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", "-", ".", "_": return true
            // International domains are written in their own letters.
            default: return scalar.value >= 0x80
            }
        }
    }

    /// The Unicode characters that change the direction text is drawn in.
    private static let directionControls: Set<UInt32> = [
        0x061C, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069,
    ]

    /// Characters that take no room on screen. (The two joiners U+200C and U+200D are not
    /// among them: names in several scripts, and emoji, need them.)
    private static let invisible: Set<UInt32> = [
        0x00AD, 0x180E, 0x200B, 0x2060, 0x2061, 0x2062, 0x2063, 0x2064, 0xFEFF, 0xFFFC,
    ]

    /// A name as it is safe to show: no control characters, nothing that changes the direction
    /// of the text, white space reduced to single spaces.
    private static func displayName(_ raw: [Unicode.Scalar]) -> String {
        var name = clean(raw)
        // Outlook writes 'Ada Lovelace' <ada@example.com>.
        if name.count >= 2, name.first == "'", name.last == "'" {
            name = clean(Array(name.dropFirst().dropLast()))
        }
        return String(name)
    }

    private static func clean(_ raw: [Unicode.Scalar]) -> String.UnicodeScalarView {
        var name = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in raw {
            if directionControls.contains(scalar.value) || invisible.contains(scalar.value) { continue }
            if scalar.properties.isWhitespace {
                pendingSpace = !name.isEmpty
                continue
            }
            if scalar.properties.generalCategory == .control { continue }
            if pendingSpace {
                name.append(" ")
                pendingSpace = false
            }
            name.append(scalar)
        }
        return name
    }

    /// What has been read of one entry of the list.
    private struct Entry {
        struct Word {
            /// As written, quotes and escapes included.
            var raw: [Unicode.Scalar]
            /// As read: without the quotes, escapes resolved.
            var shown: [Unicode.Scalar]
            /// False for a word that is nothing but quoted text, which can only be a name.
            var hasBareText: Bool
        }

        var words: [Word] = []
        /// True while the last word can still grow (no white space since).
        private var wordIsOpen = false
        /// What stood between angle brackets, and how many words came before each.
        private var angles: [(text: [Unicode.Scalar], wordsBefore: Int)] = []
        private var inAngle = false
        private var comments: [[Unicode.Scalar]] = []
        private var sawAtSign = false

        /// True while nothing of an address has been read; a colon then ends a group's name.
        var isBeforeAddress: Bool { !inAngle && angles.isEmpty && !sawAtSign }

        mutating func add(raw: [Unicode.Scalar], shown: [Unicode.Scalar], quoted: Bool) {
            if inAngle {
                angles[angles.count - 1].text.append(contentsOf: raw)
                return
            }
            if !quoted, raw.contains("@") { sawAtSign = true }
            if wordIsOpen {
                words[words.count - 1].raw.append(contentsOf: raw)
                words[words.count - 1].shown.append(contentsOf: shown)
                if !quoted { words[words.count - 1].hasBareText = true }
            } else {
                words.append(Word(raw: raw, shown: shown, hasBareText: !quoted))
                wordIsOpen = true
            }
        }

        mutating func addSpace(_ scalar: Unicode.Scalar) {
            if inAngle {
                angles[angles.count - 1].text.append(scalar)
            } else {
                wordIsOpen = false
            }
        }

        mutating func add(comment: [Unicode.Scalar]) {
            wordIsOpen = false
            if !inAngle { comments.append(comment) }
        }

        mutating func openAngle() {
            wordIsOpen = false
            if inAngle {
                // "<<ada@example.com>": start over.
                angles[angles.count - 1].text.removeAll()
            } else {
                angles.append(([], words.count))
                inAngle = true
            }
        }

        mutating func closeAngle() {
            wordIsOpen = false
            inAngle = false
        }

        private func shownName(_ parts: [[Unicode.Scalar]]) -> String {
            AddressParser.displayName(Array(parts.joined(separator: [" "])))
        }

        private func mailbox(name words: [Word], address: [Unicode.Scalar]) -> MailAddress {
            let address = String(String.UnicodeScalarView(address))
            var name = shownName(words.map(\.shown))
            if name.isEmpty { name = shownName(comments) }
            if name.lowercased() == address.lowercased() { name = "" }
            return MailAddress(name: name, address: address)
        }

        func finish(into result: inout [MailAddress]) {
            // "Ada Lovelace <ada@example.com>": the address is what stands in the brackets.
            for angle in angles {
                var text = angle.text[...]
                while let last = text.last, last.properties.isWhitespace { text = text.dropLast() }
                // "<@relay.example.com:ada@example.com>": the way a message once had to take is
                // not part of the address. Nor is the "mailto:" some programs put there.
                if let at = text.lastIndex(of: "@"), let colon = text[..<at].lastIndex(of: ":"), !text[..<colon].contains("\"") {
                    text = text[(colon + 1)...]
                }
                while let first = text.first, first.properties.isWhitespace { text = text.dropFirst() }
                let address = Array(text)
                guard AddressParser.looksLikeAddress(address) else { continue }
                result.append(mailbox(name: Array(words.prefix(angle.wordsBefore)), address: address))
                return
            }
            // "ada@example.com" or "ada@example.com (Ada Lovelace)". Without brackets every
            // word must be an address: "ada@exam ple.com" is a slip, not ada@exam.
            let bare = words.indices.filter { words[$0].hasBareText }
            guard bare.allSatisfy({ AddressParser.looksLikeAddress(words[$0].raw) }) else { return }
            if bare.count == 1, let index = bare.first {
                var others = words
                others.remove(at: index)
                result.append(mailbox(name: others, address: words[index].raw))
            } else {
                // Several addresses with no comma between them: each stands for itself, and
                // none of them is shown as the name of another.
                for index in bare {
                    result.append(MailAddress(name: "", address: String(String.UnicodeScalarView(words[index].raw))))
                }
            }
        }
    }
}

/// Who a reply goes to.
struct ReplyRecipients: Equatable, Sendable {
    var to: [MailAddress]
    var cc: [MailAddress]

    /// Lowercased addresses of to and cc together, sorted, without duplicates.
    var allAddresses: [String] {
        Array(Set((to + cc).map { $0.address.lowercased() })).sorted()
    }
}

/// Works out what a reply looks like before Mail is asked to make it: who it goes to and what
/// text it carries. Mail decides the recipients itself when it creates the reply; the app works
/// them out the same way to show them first, and nothing is sent when the two disagree.
enum ReplyPlanner {
    // MARK: Recipients

    /// The recipients Apple Mail gives a reply (or a reply to all) to a message with these
    /// header values. `ownAddresses` are the addresses of the user's accounts.
    static func recipients(from: String, replyTo: String, to: String, cc: String,
                           ownAddresses: [String], replyAll: Bool) -> ReplyRecipients {
        var own = Set<String>()
        for entry in ownAddresses {
            // Usually a bare address; "Name <address>" is understood as well.
            let parsed = AddressParser.parse(entry).map { $0.address.lowercased() }
            let plain = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            for address in parsed.isEmpty ? [plain] : parsed where !address.isEmpty {
                own.insert(address)
            }
        }
        func isOwn(_ mailbox: MailAddress) -> Bool { own.contains(mailbox.address.lowercased()) }

        let authors = AddressParser.parse(from)
        let asked = AddressParser.parse(replyTo)
        let targets = asked.isEmpty ? authors : asked
        let originalTo = AddressParser.parse(to)

        // Answering one's own message means writing to the same people again.
        var first = targets
        if asked.isEmpty, let author = authors.first, isOwn(author), !originalTo.isEmpty {
            first = originalTo
        }
        guard replyAll else {
            return ReplyRecipients(to: unique(first, not: []), cc: [])
        }

        var everyone = unique(first + originalTo.filter { !isOwn($0) }, not: [])
        if everyone.isEmpty { everyone = unique(targets, not: []) }
        let copies = unique(AddressParser.parse(cc).filter { !isOwn($0) }, not: everyone)
        return ReplyRecipients(to: everyone, cc: copies)
    }

    /// `list` without the addresses that are in `taken` or came earlier in the list itself.
    private static func unique(_ list: [MailAddress], not taken: [MailAddress]) -> [MailAddress] {
        var seen = Set(taken.map { $0.address.lowercased() })
        return list.filter { seen.insert($0.address.lowercased()).inserted }
    }

    // MARK: Text

    /// The original message as it stands under a reply: the line saying who wrote it, an empty
    /// line, and the text with a quote mark in front of every line. A body longer than `limit`
    /// characters is cut at the end of a line and marked with "[...]".
    static func quote(_ body: String, attribution: String, limit: Int = 20_000) -> String {
        let head = trimmedAtEnd(lines(of: attribution).joined(separator: "\n"))
        var lines = lines(of: body)[...]
        while let first = lines.first, isBlank(first) { lines = lines.dropFirst() }
        while let last = lines.last, isBlank(last) { lines = lines.dropLast() }
        guard !lines.isEmpty else { return head }

        let limit = max(0, limit)
        var isCut = false
        let length = lines.reduce(lines.count - 1) { $0 + $1.count }
        if length > limit {
            isCut = true
            // A line stays when the line end after it comes before the limit.
            var kept = 0
            var used = 0
            for line in lines {
                let end = used + line.count
                if end >= limit { break }
                kept += 1
                used = end + 1
            }
            if kept > 0 {
                lines = lines.prefix(kept)
            } else {
                // Not even one whole line fits: its beginning is better than nothing.
                lines = [String(lines[lines.startIndex].prefix(limit))][...]
            }
            while let last = lines.last, isBlank(last) { lines = lines.dropLast() }
        }

        var quoted: [String] = []
        quoted.reserveCapacity(lines.count + 1)
        for line in lines {
            if isBlank(line) {
                quoted.append(">")
            } else if line.first == ">" {
                quoted.append(">" + line)
            } else {
                quoted.append("> " + line)
            }
        }
        if isCut { quoted.append("> [...]") }
        let text = quoted.joined(separator: "\n")
        return head.isEmpty ? text : head + "\n\n" + text
    }

    /// The text Mail is asked to send: what the user wrote and, below an empty line, the quote.
    static func body(text: String, quote: String?) -> String {
        let own = trimmedAtEnd(lines(of: text).joined(separator: "\n"))
        guard let quote else { return own }
        let below = trimmedAtEnd(lines(of: quote).joined(separator: "\n"))
        if below.isEmpty { return own }
        // Nothing written: the quote alone, not two empty lines above it.
        return own.isEmpty ? below : own + "\n\n" + below
    }

    /// True when `a` and `b` are the same message text once everything Mail changes on its own
    /// when it stores text is set aside: the kind of line ending, spaces and tabs at the ends of
    /// lines, non-breaking spaces turned into ordinary ones, empty lines at the top and bottom.
    ///
    /// A reply is only sent when this says that the text Mail holds is the text the user saw,
    /// so everything else counts as a difference, down to two spellings of the same accented
    /// letter.
    static func sameText(_ a: String, _ b: String) -> Bool {
        stored(a) == stored(b)
    }

    /// The text reduced to what Mail keeps of it for certain.
    private static func stored(_ text: String) -> [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity(text.utf8.count)
        var afterReturn = false
        func endLine() {
            while let last = out.last, last == 0x20 || last == 0x09 { out.removeLast() }
            // Empty lines above the text are not part of it.
            if !out.isEmpty { out.append(0x0A) }
        }
        for scalar in text.unicodeScalars {
            let wasReturn = afterReturn
            afterReturn = false
            switch scalar.value {
            case 0x0D:
                endLine()
                afterReturn = true
            case 0x0A:
                // The second half of a CRLF.
                if !wasReturn { endLine() }
            case 0x2028, 0x2029:
                endLine()
            case 0xA0:
                out.append(0x20)
            default:
                out.append(scalar.value)
            }
        }
        while let last = out.last, last == 0x20 || last == 0x09 || last == 0x0A { out.removeLast() }
        return out
    }

    /// The lines of a text, whatever it ends its lines with: LF, CRLF, CR or one of the two
    /// Unicode separators Mail turns into line ends.
    private static func lines(of text: String) -> [String] {
        var lines: [String] = []
        var line = String.UnicodeScalarView()
        var afterReturn = false
        for scalar in text.unicodeScalars {
            let wasReturn = afterReturn
            afterReturn = false
            switch scalar.value {
            case 0x0D:
                lines.append(String(line))
                line.removeAll(keepingCapacity: true)
                afterReturn = true
            case 0x0A where wasReturn:
                continue
            case 0x0A, 0x2028, 0x2029:
                lines.append(String(line))
                line.removeAll(keepingCapacity: true)
            default:
                line.append(scalar)
            }
        }
        lines.append(String(line))
        return lines
    }

    private static func isBlank(_ line: String) -> Bool {
        line.unicodeScalars.allSatisfy { $0.properties.isWhitespace }
    }

    private static func trimmedAtEnd(_ text: String) -> String {
        var scalars = text.unicodeScalars[...]
        while let last = scalars.last, last.properties.isWhitespace { scalars = scalars.dropLast() }
        return String(scalars)
    }
}
