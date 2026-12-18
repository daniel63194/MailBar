import Foundation

/// Turns the beginning of a message into the one-paragraph snippet shown in the list.
enum PreviewText {
    /// Characters newsletters pad their hidden "preheader" with, plus Mail's attachment marker.
    private static let invisible: Set<UInt32> = [
        0x00AD, 0x034F, 0x061C, 0x115F, 0x1160, 0x17B4, 0x17B5, 0x180E,
        0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
        0x2060, 0x2061, 0x2062, 0x2063, 0x2064, 0x2800, 0x3164, 0xFEFF, 0xFFFC,
    ]

    private static let urls = try! NSRegularExpression(pattern: #"<?\bhttps?://[^\s<>]+>?"#, options: [.caseInsensitive])
    private static let rules = try! NSRegularExpression(pattern: #"([-=_*~#•·|])\1{2,}"#)

    static func clean(_ raw: String, limit: Int = 400) -> String {
        var text = raw
        for pattern in [urls, rules] {
            text = pattern.stringByReplacingMatches(
                in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: " ")
        }
        var result = String.UnicodeScalarView()
        var count = 0
        var pendingSpace = false
        for scalar in text.unicodeScalars {
            if invisible.contains(scalar.value) { continue }
            if scalar.properties.isWhitespace || scalar.value < 0x20 {
                pendingSpace = count > 0
                continue
            }
            if pendingSpace {
                result.append(" ")
                count += 1
                pendingSpace = false
            }
            result.append(scalar)
            count += 1
            if count >= limit { break }
        }
        return String(result)
    }
}

/// Splits a reply into what the sender wrote and the earlier messages quoted below it,
/// and makes the web and mail addresses in a text clickable.
enum BodyFormatter {
    private static let attribution = try! NSRegularExpression(
        pattern: #"^\s*(On|Il|Am|Le|El|Em|Op)\b.{4,300}\b(wrote|ha scritto|schrieb|a écrit|escribió|escreveu|schreef)\s*:\s*$"#,
        options: [.caseInsensitive])
    private static let originalMessage = try! NSRegularExpression(
        pattern: #"^\s*-{2,}\s*(Original Message|Messaggio originale|Forwarded message|Messaggio inoltrato|Ursprüngliche Nachricht|Message d'origine)\s*-{2,}\s*$"#,
        options: [.caseInsensitive])
    private static let fromLine = try! NSRegularExpression(
        pattern: #"^\s*(From|Da|Von|De)\s*:\s*\S"#, options: [.caseInsensitive])
    private static let sentLine = try! NSRegularExpression(
        pattern: #"^\s*(Sent|Inviato|Date|Data|Gesendet|Envoyé|Enviado)\s*:\s*\S"#, options: [.caseInsensitive])

    private static func matches(_ regex: NSRegularExpression, _ line: String) -> Bool {
        regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    static func splitQuoted(_ body: String) -> (main: String, quoted: String?) {
        let lines = body.components(separatedBy: "\n")
        // Where the run of "> quoted" and blank lines that ends the message begins. Found once,
        // walking back from the end, so that a long quote costs one pass and not one per line.
        var trailingStart = lines.endIndex
        while trailingStart > lines.startIndex {
            let line = lines[trailingStart - 1]
            guard line.hasPrefix(">") || line.trimmingCharacters(in: .whitespaces).isEmpty else { break }
            trailingStart -= 1
        }
        var cut: Int?
        for index in lines.indices {
            let line = lines[index]
            if line.count < 400, matches(attribution, line) || matches(originalMessage, line) {
                cut = index
                break
            }
            // "On … at 10:12, Jane Doe <jane@example.com>" / "wrote:" wrapped onto two lines.
            if index + 1 < lines.count, line.count < 300,
               matches(attribution, line + " " + lines[index + 1]) {
                cut = index
                break
            }
            // The header block Outlook puts above a quoted message.
            if matches(fromLine, line) {
                let following = lines[(index + 1)...].prefix(4)
                if following.contains(where: { matches(sentLine, $0) }) {
                    cut = index
                    break
                }
            }
            // A block of "> quoted" lines that runs to the end of the message.
            if line.hasPrefix(">"), index >= trailingStart {
                cut = index
                break
            }
        }
        guard let cut else { return (body, nil) }
        let main = lines[..<cut].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let quoted = lines[cut...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // A message that is nothing but the quote (a bare forward) is shown whole.
        guard !main.isEmpty, !quoted.isEmpty else { return (body, nil) }
        return (main, quoted)
    }

    static func linkified(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return result
        }
        let whole = NSRange(location: 0, length: (text as NSString).length)
        for match in detector.matches(in: text, range: whole) {
            guard let url = match.url,
                  let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme),
                  let range = Range(match.range, in: text),
                  let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].link = url
        }
        return result
    }
}

/// Reads the List-Unsubscribe header that mailing lists add to their messages.
enum Unsubscribe {
    /// The web address to unsubscribe at, or else the mail address to write to.
    static func target(inHeaders headers: String) -> URL? {
        // A header can continue on the following lines when they start with white space.
        var value: String?
        for line in headers.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if let current = value {
                if line.hasPrefix(" ") || line.hasPrefix("\t") {
                    value = current + line.trimmingCharacters(in: .whitespaces)
                    continue
                }
                break
            }
            if line.lowercased().hasPrefix("list-unsubscribe:") {
                value = String(line.dropFirst("list-unsubscribe:".count)).trimmingCharacters(in: .whitespaces)
            }
        }
        guard let value else { return nil }

        var web: URL?
        var mail: URL?
        var rest = Substring(value)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let entry = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            rest = rest[rest.index(after: close)...]
            guard let url = URL(string: entry), let scheme = url.scheme?.lowercased() else { continue }
            if scheme == "https", web == nil { web = url }
            if scheme == "mailto", mail == nil { mail = url }
        }
        return web ?? mail
    }
}

/// Compares version numbers such as "1.2" and "1.10.1".
enum ErrorText {
    /// `text` with whatever stands between quotation marks replaced by an ellipsis, and
    /// anything shaped like an email address removed. The errors Mail reports quote the names
    /// of mailboxes and accounts, and an account is often named after its address; this is
    /// what goes into the log and the diagnostics, where those names have no business.
    static func withoutNames(_ text: String) -> String {
        text.replacing(#/"[^"]*"|“[^”]*”|«[^»]*»/#, with: "\"…\"")
            .replacing(#/[^\s"<>()]+@[^\s"<>()]+/#, with: "…")
    }
}

enum Version {
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parts(candidate)
        let b = parts(current)
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    private static func parts(_ text: String) -> [Int] {
        text.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    }
}
