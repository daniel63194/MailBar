import Foundation

/// Reads what the user's own mail provider wrote down about where a message really came from.
///
/// The name and address in a message's From line are whatever its sender typed. The provider
/// that receives the message checks them (SPF, DKIM, DMARC) and records the outcome in
/// Authentication-Results headers that it puts on top of the message. MailBar uses them for
/// one thing: pictures of a sender the user trusts are only loaded without asking when the
/// provider says the message really is from that sender.
///
/// A sender can write such headers too. Theirs are part of the message they sent, so they
/// sit below everything the provider added. That decides how the headers are read: from the
/// top down, and no further than the first one that says how SPF, DKIM or DMARC went.
///
///  - A provider that writes one header (Google, Microsoft) says everything in it.
///  - A provider that writes one header for each check (iCloud) stacks them as the checks
///    are made: the DMARC verdict stands above the SPF and DKIM ones, and only what is
///    checked after it (BIMI, ARC) stands above the verdict. (Seen on real iCloud mail,
///    December 2026: bimi, arc, dmarc, dkim, spf from the top, each under a name of its own.)
///
/// Either way that first header is the provider's own, and nothing below it is read. Even a
/// provider that for once gives no DMARC verdict leaves its own SPF and DKIM headers standing
/// between the top and whatever the sender wrote. On top of this the app only believes a
/// verdict that stands where the verdicts of the account's mail have stood all along
/// (`PeopleStore.speaksForProvider`).
///
/// What this cannot see through: a provider that writes no such header at all on some of its
/// mail (messages between its own users, say) and does not remove the ones a sender wrote.
/// There the sender's own header is the topmost one.
enum MailAuth {
    /// What the provider's headers of a message say about its sender.
    struct Verdict: Equatable {
        /// Where the verdict stands: the names the servers give themselves in the
        /// Authentication-Results headers, from the topmost one down to the one that was
        /// read, in lower case and joined by ">" ("" for a server that gives no name, which
        /// some providers don't). One name for a provider that writes one header.
        var server: String
        /// True when it says that the message comes from the domain of the address in From.
        var passed: Bool
    }

    /// The provider's verdict on the sender; nil when the message has no
    /// Authentication-Results header at all.
    static func verdict(headers: [MIMEHeader]) -> Verdict? {
        let records = headers.filter { $0.name.lowercased() == "authentication-results" }.map { Record($0.value) }
        guard let top = records.first else { return nil }
        // The header that decides is the first one that says how one of the three checks
        // went. One that cannot be read decides too, and says nothing: what it was meant to
        // say is not looked for further down, where the sender's own headers are.
        guard let index = records.firstIndex(where: { $0.isUnreadable || $0.statesAnOutcome }) else {
            return Verdict(server: place(of: [top]), passed: false)
        }
        let deciding = records[index]
        let place = place(of: records[...index])
        // With two From lines the provider may have checked one while Mail shows the other:
        // there must be exactly one, with exactly one address in it.
        let from = headers.filter { $0.name.lowercased() == "from" }
        guard from.count == 1, let fromDomain = domain(ofAddressIn: from[0].value) else {
            return Verdict(server: place, passed: false)
        }
        if deciding.dmarcStatements > 0 {
            return Verdict(server: place, passed: deciding.dmarc == "pass" && deciding.headerFrom == fromDomain)
        }
        // A provider that gives no DMARC verdict still says whose signatures it found in
        // order. A signature of the very domain in From is what DMARC itself asks for.
        return Verdict(server: place, passed: deciding.signedBy.contains(fromDomain))
    }

    /// True when the provider's headers say that the message comes from the address in From.
    /// Whether those headers are the provider's is for the caller to know.
    static func vouchesForSender(headers: [MIMEHeader]) -> Bool {
        verdict(headers: headers)?.passed == true
    }

    /// The names of the servers that wrote these headers, one after the other.
    private static func place(of records: ArraySlice<Record>) -> String {
        // The sign that keeps the names apart cannot be part of one.
        records.map { $0.server.replacingOccurrences(of: ">", with: "?") }.joined(separator: ">")
    }

    private static func place(of records: [Record]) -> String { place(of: records[...]) }

    /// The one address in a From header, in lower case; empty when there is not exactly one.
    static func address(inFrom header: String) -> String {
        let people = AddressParser.parse(header)
        guard people.count == 1 else { return "" }
        return people[0].address.lowercased()
    }

    /// One Authentication-Results header, taken apart (RFC 8601).
    struct Record: Equatable {
        /// The name of the server that wrote it ("mx.google.com"), in lower case; empty when
        /// the header starts with a result straight away.
        var server = ""
        /// "pass", "fail", "none"…; nil when the header says nothing about DMARC, or says it
        /// more than once: a provider gives one verdict, so two are not the provider's alone.
        var dmarc: String?
        /// The domain DMARC was checked for.
        var headerFrom: String?
        /// How many times the header speaks about DMARC.
        var dmarcStatements = 0
        /// The domains whose DKIM signature the header says is in order.
        var signedBy: [String] = []
        /// True when the header says how SPF or DKIM went.
        var statesSPFOrDKIM = false
        /// True when the header cannot be taken apart (a quote or a comment that never ends).
        var isUnreadable = false

        /// True when the header says how SPF, DKIM or DMARC went.
        var statesAnOutcome: Bool { dmarcStatements > 0 || statesSPFOrDKIM }

        init(_ value: String) {
            let parts = MailAuth.statements(of: value)
            isUnreadable = parts.isEmpty
            var statements = parts[...]
            if let first = parts.first, !first.contains(where: { $0.contains("=") }) {
                server = first.first?.lowercased() ?? ""
                statements = parts.dropFirst()
            }
            for words in statements {
                guard let first = words.first?.lowercased(), let sign = first.firstIndex(of: "=") else { continue }
                // "dkim/1=pass": the name of a check may carry a version.
                let method = first[..<sign].split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? ""
                let result = String(first[first.index(after: sign)...])
                let properties = words.dropFirst().map { $0.lowercased() }
                func property(_ name: String) -> String? {
                    properties.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
                }
                switch method {
                case "dmarc":
                    dmarcStatements += 1
                    guard dmarcStatements == 1 else { continue }
                    dmarc = result
                    headerFrom = property("header.from")
                case "dkim":
                    statesSPFOrDKIM = true
                    guard result == "pass" else { continue }
                    // The domain that signed; a provider that only names who signed
                    // ("header.i=@example.com") names somebody of that domain or below it.
                    if let domain = property("header.d") {
                        if !domain.isEmpty { signedBy.append(domain) }
                    } else if let identity = property("header.i"), let at = identity.lastIndex(of: "@") {
                        let domain = String(identity[identity.index(after: at)...])
                        if !domain.isEmpty { signedBy.append(domain) }
                    }
                case "spf":
                    statesSPFOrDKIM = true
                default:
                    continue
                }
            }
            if dmarcStatements > 1 {
                dmarc = nil
                headerFrom = nil
            }
        }
    }

    /// The header cut into its statements (at the semicolons) and each statement into its
    /// words. Comments in round brackets are left out, nested ones too; text in double quotes
    /// stays one piece of the word it stands in, whatever it holds: a semicolon or a verdict
    /// inside an address the sender chose is not a statement of the provider's.
    static func statements(of value: String) -> [[String]] {
        var statements: [[String]] = []
        var words: [String] = []
        var word = ""
        var depth = 0
        var quoted = false
        var escaped = false

        func endWord() {
            if !word.isEmpty { words.append(word) }
            word = ""
        }
        for character in value {
            if quoted {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    quoted = false
                }
                // What is quoted can never be a keyword: it is kept apart from plain text.
                if depth == 0 { word.append(character == "=" || character == ";" ? "\u{FFFD}" : character) }
                continue
            }
            switch character {
            case "\"":
                quoted = true
                if depth == 0 { word.append(character) }
            case "(":
                depth += 1
            case ")":
                if depth > 0 { depth -= 1 }
            case ";" where depth == 0:
                endWord()
                statements.append(words)
                words = []
            case _ where depth > 0:
                continue
            case _ where character.isWhitespace:
                endWord()
            default:
                word.append(character)
            }
        }
        endWord()
        statements.append(words)
        // A quote or a bracket that is never closed swallows whatever came after it, the
        // provider's verdict perhaps. Such a header says nothing that can be relied on.
        guard !quoted, depth == 0 else { return [] }
        // "dmarc = pass" is allowed to have spaces around the sign: put such words together.
        return statements.map(joinedAroundEquals)
    }

    private static func joinedAroundEquals(_ words: [String]) -> [String] {
        var out: [String] = []
        var index = 0
        while index < words.count {
            var word = words[index]
            if word == "=", let last = out.popLast(), index + 1 < words.count {
                word = last + "=" + words[index + 1]
                index += 1
            } else if word.hasSuffix("="), word.count > 1, index + 1 < words.count, !words[index + 1].contains("=") {
                word += words[index + 1]
                index += 1
            } else if word.hasPrefix("="), word.count > 1, let last = out.popLast() {
                word = last + word
            }
            out.append(word)
            index += 1
        }
        return out
    }

    /// "Ada <ada@Example.com>" -> "example.com"; nil when there is no single address in it.
    static func domain(ofAddressIn header: String) -> String? {
        let address = address(inFrom: header)
        // More than one author is legal and rare; nobody vouches for a list.
        guard let at = address.lastIndex(of: "@") else { return nil }
        let domain = String(address[address.index(after: at)...])
        return domain.isEmpty ? nil : domain
    }
}
