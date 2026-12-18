import Foundation

/// Whether a message may fetch its pictures from the network.
enum RemoteContent: Sendable { case blocked, allowed }

/// A link in a message: where it really leads and what its text says.
struct MailLink: Equatable, Sendable {
    let url: URL
    /// The words a reader sees of the link, trimmed; "" when it has none.
    let text: String
    /// Every other word the link holds, seen or not: words drawn so that the check of what is
    /// seen took them for hidden, the alt text of its pictures (shown while pictures are off),
    /// the values of form fields. Looked at apart from `text`, so that they cannot push what
    /// is seen out of the check.
    var otherWords = ""
    /// False when the link's text could not be read: it was not found on the page, the links
    /// with that address say different things, or what is drawn may not be what was read (its
    /// writing turned round, a link that shows nothing). Such a link is shown before it opens,
    /// and its words count against it only.
    var isRead = true
}

/// What is known about a message's HTML without rendering it, and the rules the view that
/// renders it is held to. The HTML is written by strangers: nothing here trusts it.
enum HTMLMail {
    // MARK: Questions about a message

    /// True when the HTML would fetch something from the network if it were allowed to.
    /// Only pictures at https addresses are ever fetched, so only those count: a message whose
    /// remote parts are style sheets, fonts or http pictures gains nothing from being allowed.
    ///
    /// The markup is read once from front to back, whatever it holds: a message is free to
    /// be 1.5 MB of anything, and this is asked of every message that is opened.
    static func refersToRemoteContent(_ html: String) -> Bool {
        // Without the NUL bytes, as the view gets the markup (see `neutralised`).
        var bytes = Array(html.utf8)
        if bytes.contains(0) { bytes.removeAll { $0 == 0 } }
        return styleNamesARemotePicture(bytes, 0..<bytes.count) || tagsNameARemotePicture(bytes)
    }

    /// True when the message sets colours of its own, so it has to be shown on a white page.
    ///
    /// The rule: a colour attribute (bgcolor, text, link, vlink, alink, color, background)
    /// or a `color`, `background`, `background-color` or `background-image` declaration with a
    /// real value, anywhere in the markup. Font, size, margin and border declarations do not
    /// count. A match in a comment or in the visible text counts too: a white page is always
    /// readable, a sender's dark grey on the dark background of the popover is not.
    static func declaresColours(_ html: String) -> Bool {
        matches(colourAttribute, html) || matches(colourDeclaration, html)
    }

    /// True when a web link is to be shown before it opens: its text shows the address of one
    /// site while it leads to another, its address hides the real host behind a user name
    /// (https://bank.example@evil.example/), or what it shows could not be read in full.
    static func isDeceptive(_ link: MailLink) -> Bool {
        finding(for: link) != .honest
    }

    /// What such a link passes itself off as: the site its text names, or the name its address
    /// puts in front of the real host. nil for an honest link, for one whose text could not be
    /// read, and for one that is no web address.
    static func pretence(of link: MailLink) -> String? {
        guard case .pretends(let shown) = finding(for: link) else { return nil }
        return shown
    }

    /// What the bar above a link that is shown before it opens says.
    static func warning(for link: MailLink) -> String {
        let opens = shortHost(displayHost(of: link.url), limit: 60)
        guard let pretence = pretence(of: link) else {
            return L("This link opens %@. What it shows could not be checked.", opens)
        }
        return L("This link says “%@” but opens %@.", shortHost(pretence, limit: 60), opens)
    }

    private enum Finding: Equatable {
        case honest
        /// The site, or the user name, the link passes itself off as.
        case pretends(String)
        /// What the link shows could not be read, or not all of it.
        case unchecked
    }

    /// The text is searched word by word: an address among other words ("Sign in at
    /// www.bank.example ›") counts as much as one that stands alone. The words a reader sees
    /// are looked at first, then every other word the link holds, each up to 600 words that
    /// could name a site; a link that holds more than that is one whose text could not be
    /// checked. Words the page says may not be what is drawn (writing turned round, a link
    /// that shows nothing) count against the link only: naming no other site, it is still
    /// one whose text could not be checked.
    private static func finding(for link: MailLink) -> Finding {
        guard isWebAddress(link.url) else { return .honest }
        let user = link.url.user(percentEncoded: false) ?? ""
        if !user.isEmpty { return .pretends(String(legible(user).prefix(80))) }
        if link.url.password(percentEncoded: true) != nil { return .pretends("@") }
        let real = displayHost(of: link.url)
        let seen = otherSite(in: link.text, than: real)
        if let shown = seen.shown { return .pretends(shown) }
        let other = otherSite(in: link.otherWords, than: real)
        if let shown = other.shown { return .pretends(shown) }
        // Words that name no other site say nothing when they may not be what is drawn.
        guard link.isRead else { return .unchecked }
        return seen.isComplete && other.isComplete ? .honest : .unchecked
    }

    private static func isWebAddress(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "http" || scheme == "https"
    }

    /// A host cut down to `limit` characters from the front: the end of a name says whose it
    /// is ("…signin.bank.example.evil.example"), so the end is what stays.
    static func shortHost(_ host: String, limit: Int = 48) -> String {
        guard host.count > limit, limit > 1 else { return host }
        return "…" + host.suffix(limit - 1)
    }

    /// `text` without the characters that are not drawn but change how the rest is read:
    /// marks that turn the writing direction, joiners, soft hyphens.
    static func legible(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where scalar.properties.generalCategory != .format { scalars.append(scalar) }
        return String(scalars)
    }

    /// Two hosts of one site: the same name, or one a part of the other. A "www." in front
    /// says nothing about whose site it is.
    private static func isSameSite(_ one: String, _ other: String) -> Bool {
        func bare(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
        let first = bare(one), second = bare(other)
        return first == second || first.hasSuffix("." + second) || second.hasSuffix("." + first)
    }

    /// The host of an address the way a person should see it: lowercased, an internationalised
    /// name in its xn-- form, so that look-alike letters cannot pass for another site.
    static func displayHost(of url: URL) -> String {
        var host = URLComponents(url: url, resolvingAgainstBaseURL: true)?.encodedHost ?? url.host(percentEncoded: true) ?? ""
        if !host.allSatisfy(\.isASCII) {
            // An address built from parts can still carry the name in its own letters.
            host = URL(string: "https://" + host)?.host(percentEncoded: true) ?? host
        }
        host = host.lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        return host
    }

    // MARK: Making markup harmless

    /// Elements that load another document or change how every address in the message is
    /// read. They are renamed, so the parser never builds them.
    private static let renamedElements: [[UInt8]] = [
        "link", "meta", "base", "iframe", "frame", "object", "embed", "applet", "portal", "fencedframe",
    ].map { Array($0.utf8) }

    /// Attribute names that make the parser build a second document, or a tree scripts cannot
    /// reach, out of text the filter cannot read. They are renamed wherever the word stands.
    private static let renamedWords: [[UInt8]] = ["srcdoc", "shadowroot"].map { Array($0.utf8) }

    /// The markup with every link, meta, base and embedding element renamed to an element that
    /// does nothing ("<link" becomes "<x-link"), before any parser sees it.
    ///
    /// It works on the text alone and never tries to follow the parser: every "<" that is
    /// followed by one of the names is changed, whatever comes after the name and wherever it
    /// stands (in a comment, an attribute, a style sheet). That changes too much now and then,
    /// which only costs looks; it cannot change too little, because a tag's name is always
    /// spelled out in plain ASCII letters right after its "<". NUL bytes go first, since
    /// parsers disagree on whether they are skipped.
    static func neutralised(_ html: String) -> String {
        let source = Array(html.utf8).filter { $0 != 0 }
        var result = [UInt8]()
        result.reserveCapacity(source.count + source.count / 32 + 16)
        let insertion = Array("x-".utf8)
        let first = Set(renamedWords.compactMap(\.first))
        var index = 0
        while index < source.count {
            let byte = source[index]
            if byte == UInt8(ascii: "<") {
                result.append(byte)
                index += 1
                if index < source.count, source[index] == UInt8(ascii: "/") {
                    result.append(source[index])
                    index += 1
                }
                if renamedElements.contains(where: { hasPrefix(source, at: index, $0) }) {
                    result.append(contentsOf: insertion)
                }
                continue
            }
            if first.contains(byte | 0x20), renamedWords.contains(where: { hasPrefix(source, at: index, $0) }) {
                result.append(contentsOf: insertion)
            }
            result.append(byte)
            index += 1
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// True when `bytes` continues at `index` with `word`, whatever the case of its letters.
    private static func hasPrefix(_ bytes: [UInt8], at index: Int, _ word: [UInt8]) -> Bool {
        guard index + word.count <= bytes.count else { return false }
        for offset in 0..<word.count where bytes[index + offset] | 0x20 != word[offset] { return false }
        return true
    }

    // MARK: Inline pictures

    /// A content id the way the lookup compares it: percent-decoded, without angle brackets
    /// and white space, lowercased.
    static func contentID(_ raw: String) -> String {
        var id = raw.removingPercentEncoding ?? raw
        id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.hasPrefix("<") { id.removeFirst() }
        if id.hasSuffix(">") { id.removeLast() }
        return id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The picture type the data really has, told from its first bytes: PNG, JPEG, GIF or
    /// WebP. nil for everything else, SVG included, whatever type the sender declared.
    static func imageType(of data: Data) -> String? {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "image/png" }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if head.starts(with: Array("GIF87a".utf8)) || head.starts(with: Array("GIF89a".utf8)) { return "image/gif" }
        if head.count == 12, head.starts(with: Array("RIFF".utf8)), Array(head[8...]) == Array("WEBP".utf8) { return "image/webp" }
        return nil
    }

    /// What a cid: address is answered with, or nil when it must fail: the id is not among the
    /// message's own parts, or the part is not one of the four picture types.
    static func inlineAnswer(to address: String, from inline: [String: MIMEResource]) -> (headers: [String: String], data: Data)? {
        guard address.lowercased().hasPrefix("cid:") else { return nil }
        let wanted = contentID(String(address.dropFirst(4)))
        guard !wanted.isEmpty,
              let part = inline[wanted] ?? inline.first(where: { contentID($0.key) == wanted })?.value,
              let type = imageType(of: part.data) else { return nil }
        return ([
            "Content-Type": type,
            "Content-Length": String(part.data.count),
            "X-Content-Type-Options": "nosniff",
            "Cache-Control": "no-store",
        ], part.data)
    }

    // MARK: The rules the view is held to

    /// The policy sent with the message. On its own it stops every fetch but pictures from the
    /// message itself (and https pictures once they are allowed), every script, form, frame
    /// and plug-in. `sandbox` takes scripts, forms and top navigation away a second time;
    /// allow-popups is there so that a click on a target="_blank" link still reaches the app,
    /// which opens nothing.
    static func contentSecurityPolicy(_ remote: RemoteContent, insecurePictures: Bool = false) -> String {
        var pictures = "cid: data:"
        if remote == .allowed { pictures += insecurePictures ? " https: http:" : " https:" }
        return [
            "default-src 'none'", "script-src 'none'", "script-src-elem 'none'", "script-src-attr 'none'",
            "img-src \(pictures)", "style-src 'unsafe-inline'", "font-src 'none'", "media-src 'none'",
            "connect-src 'none'", "frame-src 'none'", "child-src 'none'", "worker-src 'none'",
            "object-src 'none'", "manifest-src 'none'", "form-action 'none'", "base-uri 'none'",
            "frame-ancestors 'none'", "sandbox allow-popups",
        ].joined(separator: "; ")
    }

    /// The headers the message's document is answered with.
    static func documentHeaders(_ remote: RemoteContent, insecurePictures: Bool = false, byteCount: Int) -> [String: String] {
        [
            "Content-Type": "text/html; charset=utf-8",
            "Content-Length": String(byteCount),
            "Content-Security-Policy": contentSecurityPolicy(remote, insecurePictures: insecurePictures),
            "X-Content-Type-Options": "nosniff",
            "X-DNS-Prefetch-Control": "off",
            "Referrer-Policy": "no-referrer",
            "Cache-Control": "no-store",
        ]
    }

    /// The path of a message's document: who may fetch pictures ("i") or not ("b"), and
    /// whether the page keeps the message's own colours ("c") or gets the app's ("p"). The
    /// blocking rules read the first letter, the app's script the second.
    static func documentPath(_ remote: RemoteContent, coloured: Bool) -> String {
        "/" + (remote == .allowed ? "i" : "b") + (coloured ? "c" : "p")
    }

    /// The content rule list, as WebKit's JSON. It blocks every load there is, then lets
    /// through the message's own document, the pictures the message carries, and https
    /// pictures for a document whose address says they are allowed.
    static func blockingRules(scheme: String, insecurePictures: Bool = false) -> String {
        let pictures = insecurePictures ? "^https?://" : "^https://"
        return """
        [
         {"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
         {"trigger": {"url-filter": "^\(scheme)://[0-9a-f]+/[a-z]+$", "resource-type": ["document"], "load-context": ["top-frame"]},
          "action": {"type": "ignore-previous-rules"}},
         {"trigger": {"url-filter": "^cid:", "resource-type": ["image"]}, "action": {"type": "ignore-previous-rules"}},
         {"trigger": {"url-filter": "\(pictures)", "resource-type": ["image"], "if-top-url": ["^\(scheme)://[0-9a-f]+/i[a-z]$"]},
          "action": {"type": "ignore-previous-rules"}}
        ]
        """
    }

    // MARK: Patterns

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    // The quantifiers are possessive ("*+", "?+"): what blanks they have taken they keep. Two
    // plain "\s*" with an optional quote between them try every way of sharing a run of
    // blanks, and a megabyte of blanks after "color=" then takes hours on the main thread.

    private static let colourAttribute = regex(
        #"[\s"'/](?:bgcolor|text|link|vlink|alink|color|background)\s*+=\s*+["']?+\s*+[#a-z0-9(]"#)

    private static let colourDeclaration = regex(
        #"(?:^|[\s;{"'])(?:color|background(?:-color|-image)?)\s*+:(?!\s*+(?:inherit|initial|unset|none|transparent|currentcolor)\b)\s*+[^\s;}"']"#)

    // MARK: Reading markup for picture addresses

    /// Where a picture's address can stand in a tag: the attribute, and the elements it counts
    /// on (nil: on any). Scripts, frames, sound and film have a `src` too and fetch no picture.
    private static let pictureAttributes: [(name: [UInt8], elements: [[UInt8]]?, anywhereInValue: Bool)] = [
        // An <image> is built as an <img>.
        (Array("src".utf8), [Array("img".utf8), Array("input".utf8), Array("image".utf8)], false),
        (Array("poster".utf8), [Array("video".utf8)], false),
        (Array("srcset".utf8), [Array("img".utf8), Array("source".utf8), Array("image".utf8)], true),
        (Array("href".utf8), [Array("image".utf8), Array("feimage".utf8)], false),
        (Array("xlink:href".utf8), [Array("image".utf8), Array("feimage".utf8)], false),
        (Array("background".utf8), nil, false),
    ]
    private static let styleAttribute = Array("style".utf8)

    private static func isBlank(_ byte: UInt8) -> Bool {
        byte == 0x20 || (byte >= 0x09 && byte <= 0x0D)
    }

    private static func folded(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    private static func equals(_ bytes: [UInt8], _ range: Range<Int>, _ word: [UInt8]) -> Bool {
        guard range.count == word.count else { return false }
        for offset in 0..<word.count where folded(bytes[range.lowerBound + offset]) != word[offset] { return false }
        return true
    }

    private static let secureScheme = Array("https:".utf8)

    /// True when an address parser reads what stands at `start` as an https address: blanks
    /// in front are dropped, tabs and line breaks anywhere inside are skipped, a backslash is
    /// as good as a slash, and the slashes may be left out ("https:example.com/a.png").
    private static func isSecureAddress(_ bytes: [UInt8], _ range: Range<Int>) -> Bool {
        var index = range.lowerBound
        let end = range.upperBound
        while index < end, bytes[index] <= 0x20 { index += 1 }
        for letter in secureScheme {
            while index < end, bytes[index] == 0x09 || bytes[index] == 0x0A || bytes[index] == 0x0D { index += 1 }
            guard index < end, folded(bytes[index]) == letter else { return false }
            index += 1
        }
        while index < end, bytes[index] == 0x09 || bytes[index] == 0x0A || bytes[index] == 0x0D { index += 1 }
        guard index < end else { return false }
        let next = folded(bytes[index])
        return next == UInt8(ascii: "/") || next == UInt8(ascii: "\\") || next == UInt8(ascii: "[")
            || (next >= UInt8(ascii: "a") && next <= UInt8(ascii: "z")) || (next >= UInt8(ascii: "0") && next <= UInt8(ascii: "9"))
            || next >= 0x80
    }

    /// Walks the tags the way a parser splits them into a name and attributes (a quoted value
    /// may hold a ">"), and asks of each attribute whether it names a picture on the internet.
    /// Tags inside comments and style sheets are walked as well: too many are found now and
    /// then, never too few. Every byte is looked at once.
    private static func tagsNameARemotePicture(_ bytes: [UInt8]) -> Bool {
        let count = bytes.count
        var index = 0
        while index < count {
            guard bytes[index] == UInt8(ascii: "<") else { index += 1; continue }
            index += 1
            // A tag's name starts with a letter and runs up to a blank, a slash or the end.
            let nameStart = index
            guard index < count, folded(bytes[index]) >= UInt8(ascii: "a"), folded(bytes[index]) <= UInt8(ascii: "z") else { continue }
            while index < count, !isBlank(bytes[index]), bytes[index] != UInt8(ascii: "/"), bytes[index] != UInt8(ascii: ">") { index += 1 }
            let element = nameStart..<index

            while index < count {
                while index < count, isBlank(bytes[index]) || bytes[index] == UInt8(ascii: "/") { index += 1 }
                guard index < count else { break }
                if bytes[index] == UInt8(ascii: ">") { index += 1; break }
                // The attribute's name; an "=" in first place belongs to it.
                let attributeStart = index
                index += 1
                while index < count, !isBlank(bytes[index]), bytes[index] != UInt8(ascii: "="),
                      bytes[index] != UInt8(ascii: ">"), bytes[index] != UInt8(ascii: "/") { index += 1 }
                let attribute = attributeStart..<index
                while index < count, isBlank(bytes[index]) { index += 1 }
                guard index < count, bytes[index] == UInt8(ascii: "=") else { continue }
                index += 1
                while index < count, isBlank(bytes[index]) { index += 1 }
                guard index < count else { break }
                var value = index..<index
                if bytes[index] == UInt8(ascii: "\"") || bytes[index] == UInt8(ascii: "'") {
                    let quote = bytes[index]
                    index += 1
                    let start = index
                    while index < count, bytes[index] != quote { index += 1 }
                    value = start..<index
                    if index < count { index += 1 }
                } else {
                    let start = index
                    while index < count, !isBlank(bytes[index]), bytes[index] != UInt8(ascii: ">") { index += 1 }
                    value = start..<index
                }
                if namesARemotePicture(bytes, element: element, attribute: attribute, value: value) { return true }
            }
        }
        return false
    }

    private static func namesARemotePicture(_ bytes: [UInt8], element: Range<Int>, attribute: Range<Int>, value: Range<Int>) -> Bool {
        let isStyle = equals(bytes, attribute, styleAttribute)
        let rule = pictureAttributes.first { equals(bytes, attribute, $0.name) }
        if let rule, let elements = rule.elements, !elements.contains(where: { equals(bytes, element, $0) }) { return false }
        guard isStyle || rule != nil else { return false }

        // A value is read with its character references resolved ("&#104;ttps:", "&quot;").
        var text = bytes
        var range = value
        if bytes[value].contains(UInt8(ascii: "&")) {
            text = Array(decodingCharacterReferences(String(decoding: bytes[value], as: UTF8.self)).utf8)
            range = 0..<text.count
        } else if isStyle {
            // As it stands it was read with the rest of the markup already.
            return false
        }
        if isStyle { return styleNamesARemotePicture(text, range) }
        guard let rule else { return false }
        if !rule.anywhereInValue { return isSecureAddress(text, range) }
        // A list of candidates: any of them may be the one that is fetched.
        var index = range.lowerBound
        while index < range.upperBound {
            if folded(text[index]) == UInt8(ascii: "h"), isSecureAddress(text, index..<range.upperBound) { return true }
            index += 1
        }
        return false
    }

    private static let importWord = Array("@import".utf8)
    private static let sourceWord = Array("src".utf8)
    private static let urlWord = Array("url".utf8)
    private static let imageSetWord = Array("image-set".utf8)

    /// True when style rules in `range` name a picture at an https address: `url(...)`, or a
    /// quoted address inside `image-set(...)`. Style sheets and fonts are named with url()
    /// too; their two commonest spellings (`@import url(`, `src: url(`) are left out, the rest
    /// errs towards "yes". The text is read as it stands, wherever it is: in a style sheet,
    /// in a style attribute, or in plain words. Every byte is looked at once.
    private static func styleNamesARemotePicture(_ bytes: [UInt8], _ range: Range<Int>) -> Bool {
        // Style rules can spell any letter as an escape ("u\72l(", "ht\74ps:"): they are read
        // as the letters they stand for, and as they are written.
        guard bytes[range].contains(UInt8(ascii: "\\")) else { return plainStyleNamesARemotePicture(bytes, range) }
        if plainStyleNamesARemotePicture(bytes, range) { return true }
        let plain = withoutStyleEscapes(bytes, range)
        return plainStyleNamesARemotePicture(plain, 0..<plain.count)
    }

    private static func plainStyleNamesARemotePicture(_ bytes: [UInt8], _ range: Range<Int>) -> Bool {
        var insideImageSet = false
        var index = range.lowerBound
        let end = range.upperBound
        while index < end {
            let byte = bytes[index]
            if byte == UInt8(ascii: "(") {
                let start = index - range.lowerBound
                if start >= imageSetWord.count, equals(bytes, (index - imageSetWord.count)..<index, imageSetWord) {
                    insideImageSet = true
                } else if start >= urlWord.count, equals(bytes, (index - urlWord.count)..<index, urlWord),
                          !isStyleSheetOrFont(bytes, before: index - urlWord.count, from: range.lowerBound) {
                    var address = index + 1
                    while address < end, isBlank(bytes[address]) { address += 1 }
                    if address < end, bytes[address] == UInt8(ascii: "\"") || bytes[address] == UInt8(ascii: "'") { address += 1 }
                    if isSecureAddress(bytes, address..<end) { return true }
                }
            } else if byte == UInt8(ascii: ")") {
                insideImageSet = false
            } else if insideImageSet, byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                if isSecureAddress(bytes, (index + 1)..<end) { return true }
            }
            index += 1
        }
        return false
    }

    /// `range` of `bytes` with the escapes of style rules replaced by what they stand for:
    /// a backslash and up to six hex digits (and one blank after them) is that character, a
    /// backslash and anything else is that thing. Every byte is looked at once.
    private static func withoutStyleEscapes(_ bytes: [UInt8], _ range: Range<Int>) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(range.count)
        var index = range.lowerBound
        let end = range.upperBound
        func hexValue(_ byte: UInt8) -> UInt32? {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return UInt32(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): return UInt32(byte - UInt8(ascii: "a") + 10)
            case UInt8(ascii: "A")...UInt8(ascii: "F"): return UInt32(byte - UInt8(ascii: "A") + 10)
            default: return nil
            }
        }
        while index < end {
            let byte = bytes[index]
            guard byte == UInt8(ascii: "\\"), index + 1 < end else {
                result.append(byte)
                index += 1
                continue
            }
            index += 1
            if hexValue(bytes[index]) != nil {
                var value: UInt32 = 0
                var digits = 0
                while index < end, digits < 6, let digit = hexValue(bytes[index]) {
                    value = value &* 16 &+ digit
                    digits += 1
                    index += 1
                }
                if index < end, isBlank(bytes[index]) { index += 1 }
                if let scalar = Unicode.Scalar(value), value != 0 {
                    result.append(contentsOf: Array(String(Character(scalar)).utf8))
                } else {
                    result.append(contentsOf: [0xEF, 0xBF, 0xBD])
                }
            } else if bytes[index] == 0x0A || bytes[index] == 0x0C || bytes[index] == 0x0D {
                index += 1
            } else {
                result.append(bytes[index])
                index += 1
            }
        }
        return result
    }

    /// True when the `url(` that starts at `position` follows "@import" or "src:" (a font's
    /// source), with at most four blanks in each gap.
    private static func isStyleSheetOrFont(_ bytes: [UInt8], before position: Int, from lowerBound: Int) -> Bool {
        func skippingBlanks(_ index: Int) -> Int {
            var index = index
            var skipped = 0
            while index > lowerBound, skipped < 4, isBlank(bytes[index - 1]) { index -= 1; skipped += 1 }
            return index
        }
        let afterWord = skippingBlanks(position)
        if afterWord - lowerBound >= importWord.count, equals(bytes, (afterWord - importWord.count)..<afterWord, importWord) { return true }
        guard afterWord > lowerBound, bytes[afterWord - 1] == UInt8(ascii: ":") else { return false }
        let afterSource = skippingBlanks(afterWord - 1)
        guard afterSource - lowerBound >= sourceWord.count, equals(bytes, (afterSource - sourceWord.count)..<afterSource, sourceWord) else { return false }
        // "src" as a word of its own, not the end of another ("--src", a property of the
        // sender's own that can hold a picture).
        let before = afterSource - sourceWord.count
        guard before > lowerBound else { return true }
        let previous = folded(bytes[before - 1])
        let isWordByte = (previous >= UInt8(ascii: "a") && previous <= UInt8(ascii: "z"))
            || (previous >= UInt8(ascii: "0") && previous <= UInt8(ascii: "9")) || previous == UInt8(ascii: "_")
            || previous == UInt8(ascii: "-")
        return !isWordByte
    }

    /// `text` with numeric character references, and the few named ones an address or a
    /// style rule can be spelled with, replaced by their characters. Built from front to
    /// back: a text that is nothing but references costs no more than its length.
    private static func decodingCharacterReferences(_ text: String) -> String {
        let named = [
            "colon": ":", "sol": "/", "bsol": "\\", "period": ".", "amp": "&", "tab": "\t", "newline": "\n",
            "quot": "\"", "apos": "'", "lpar": "(", "rpar": ")",
        ]
        let ns = text as NSString
        let result = NSMutableString(capacity: ns.length)
        var copied = 0
        characterReference.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
            guard let match else { return }
            let body = ns.substring(with: match.range(at: 1)).lowercased()
            var replacement: String?
            if body.hasPrefix("#x") {
                replacement = UInt32(body.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if body.hasPrefix("#") {
                replacement = UInt32(body.dropFirst(1), radix: 10).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else {
                replacement = named[body]
            }
            guard let replacement else { return }
            result.append(ns.substring(with: NSRange(location: copied, length: match.range.location - copied)))
            result.append(replacement)
            copied = match.range.location + match.range.length
        }
        result.append(ns.substring(from: copied))
        return result as String
    }

    private static let characterReference = regex(#"&(#x0*[0-9a-f]{1,6}|#0*[0-9]{1,7}|[a-z]{2,8});?"#)

    // MARK: Hosts

    /// Endings that are top-level domains too, and that a file's name has far more often than
    /// a site's in a link's text ("notes.md", "setup.zip"): written without "https://" or
    /// "www.", such a word is a file. Every other ending that is no top-level domain ("heic",
    /// "pages", "numbers") is a file's anyway. ".ai" is kept for sites: it is the ending of
    /// many a company whose name is worth borrowing, and an Illustrator file is rarely what a
    /// link says alone.
    private static let fileEndings: Set<String> = ["zip", "md", "mov", "py", "java", "cab"]

    private static let shownAddress = regex(
        #"^(https?://)?([^\s/@?#]*@)?((?:[^\s/@:?#.]+\.)+[^\s/@:?#.0-9][^\s/@:?#.]+)\.?(?::[0-9]{1,5})?(?:[/?#]\S*)?$"#)

    /// A network address in place of a name: "http://192.0.2.1/login", "https://[2001:db8::1]/".
    private static let shownNetworkAddress = regex(
        #"^(https?://)?(?:[^\s/@?#]*@)?(\[[0-9a-f:.]+\]|[0-9]{1,3}(?:\.[0-9]{1,3}){3})(:[0-9]{1,5})?([/?#]\S*)?$"#)

    /// Endings a reader takes for a site's when a name stands among other words
    /// ("go to bank.com now"). There the list decides: "Mr.Smith" and "the end.Then" are
    /// not sites. A name that is a link's whole text, or is written with "https://" or
    /// "www.", needs no such ending.
    private static let siteEndings: Set<String> = [
        "com", "net", "org", "edu", "gov", "info", "biz", "app", "dev", "io", "co", "me", "tv", "ai", "eu",
        "it", "de", "fr", "es", "uk", "us", "ca", "au", "nz", "ch", "at", "nl", "be", "se", "no", "dk", "fi", "pl", "cz",
        "pt", "gr", "ie", "ru", "ua", "cn", "jp", "kr", "in", "br", "mx", "ar", "za", "tr", "il", "sg", "hk",
        "online", "site", "shop", "store", "xyz", "top", "club", "bank", "cloud", "tech",
    ]

    /// What may stand around an address in a sentence: brackets, quotation marks, arrows.
    private static let aroundAnAddress = CharacterSet.punctuationCharacters.union(.symbols)

    /// A host a link's text names, and the words of the text that name it.
    private struct NamedHost {
        let shown: String
        let host: String
    }

    /// The first site a link's text names that is not `real`'s, and whether the whole text
    /// was read. A site is named by the text as a whole when it is an address or a host name
    /// ("https://www.example.com/login", "www.example.com", "example.com/path"), and by every
    /// word of a longer text that is one. Written without a scheme, a name is a host only when
    /// it ends in a top-level domain that is not a file's ending, and never when it holds a
    /// "_", which no host name does.
    ///
    /// The text is read as it looks: letters and dots that are drawn like others ("ｂａｎｋ",
    /// "www․bank․example", "www܂bank܂example") count as the ones they look like, and an
    /// address that spaces pull apart on the screen ("https://www .bank .example") is read
    /// joined up as well. Only the words that can name a site (with a dot, a "[" or an "@")
    /// count towards the 600 that are read: plain words, however many, hide nothing.
    private static func otherSite(in text: String, than real: String) -> (shown: String?, isComplete: Bool) {
        // No link says this much: beyond it, the text is not looked through to the end.
        let limit = 200_000
        let read = text.utf8.count > limit ? String(text.unicodeScalars.prefix(limit)) : text
        // Letters drawn one by one with a gap after each ("h t t p s : / / w w w ."): a run
        // of three or more pieces of one character each is read as one word. A wider gap (two
        // spaces or more) ends such a word ("S H O P  A T  E X A M P L E . C O M").
        var pieces: [String] = []
        var run: [Substring] = []
        func endRun() {
            if run.count >= 3 { pieces.append(run.joined()) } else { pieces.append(contentsOf: run.map(String.init)) }
            run.removeAll()
        }
        var wide = false
        let plain = withPlainDots(legible(read).precomposedStringWithCompatibilityMapping)
        for piece in plain.split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace) {
            if piece.isEmpty { wide = true; continue }
            if piece.count == 1 {
                if wide { endRun() }
                run.append(piece)
            } else {
                endRun()
                pieces.append(String(piece))
            }
            wide = false
        }
        endRun()
        var candidates: [String] = []
        var wordCount = 0
        var isComplete = true
        func canNameASite(_ word: String) -> Bool { word.contains(".") || word.contains("[") || word.contains("@") }
        /// An address that begins inside a word: written right after words of a language that
        /// puts no spaces between them ("詳細www.bank.example", "ログイン：https://…").
        func addressTail(_ word: String) -> String? {
            if let mark = word.range(of: "://") {
                var start = mark.lowerBound
                while start > word.startIndex {
                    let previous = word[word.index(before: start)]
                    guard previous.isASCII, previous.isLetter || previous.isNumber || "+-.".contains(previous) else { break }
                    start = word.index(before: start)
                }
                let scheme = word[start..<mark.lowerBound].lowercased()
                return start > word.startIndex && (scheme == "http" || scheme == "https") ? String(word[start...]) : nil
            }
            guard let www = word.range(of: "www.", options: .caseInsensitive), www.lowerBound > word.startIndex else { return nil }
            let previous = word[word.index(before: www.lowerBound)]
            if previous.isASCII, previous.isLetter || previous.isNumber || "-._".contains(previous) { return nil }
            return String(word[www.lowerBound...])
        }
        /// Whether the host an address names ends in a top-level domain that exists, and is
        /// more than "www." and an ending ("all of it is on the www. Shop now").
        func endsInATopLevelDomain(_ text: String) -> Bool {
            var rest = Substring(addressAlone(text))
            if let scheme = rest.range(of: "://") { rest = rest[scheme.upperBound...] }
            let name = String(rest.prefix { !"/?#:@".contains($0) }).lowercased()
            guard name.contains(".") else { return false }
            let host = URL(string: "https://" + name).map { displayHost(of: $0) } ?? ""
            let full = host.isEmpty ? name : host
            guard (full.hasPrefix("www.") ? String(full.dropFirst(4)) : full).contains(".") else { return false }
            let ending = full.split(separator: ".").last.map(String.init) ?? ""
            return TopLevelDomains.contains(ending)
        }
        /// A piece that ends in "." where the rest of an address may follow: it begins like
        /// one ("https://www.", "www.paypal.").
        func opensAnAddress(_ text: String) -> Bool {
            guard text.hasSuffix(".") else { return false }
            let trimmed = text.trimmingCharacters(in: aroundAnAddress)
            let whole = (addressTail(trimmed) ?? trimmed).lowercased()
            return whole.hasPrefix("http://") || whole.hasPrefix("https://") || whole == "www" || whole.hasPrefix("www.")
        }
        // Pieces that a space only seems to part: one that ends in ":" or "/", or a next one
        // that starts with "." or "/". Joined, they count only as an address with a scheme
        // or a "www." ("Now. It is" stays two words).
        var index = 0
        while index < pieces.count, isComplete {
            let piece = pieces[index]
            var joined = String(piece)
            var next = index + 1
            while next < pieces.count, next - index < 8, joined.utf8.count < 4096,
                  joined.hasSuffix(":") || joined.hasSuffix("/") || pieces[next].hasPrefix(".") || pieces[next].hasPrefix("/") {
                joined += pieces[next]
                next += 1
            }
            let word = piece.trimmingCharacters(in: aroundAnAddress)
            if !word.isEmpty {
                wordCount += 1
                if canNameASite(word) {
                    // The address alone first: the host it names is what the reader sees.
                    for found in [addressTail(word), word].compactMap({ $0 }) {
                        if candidates.count < 600 { candidates.append(found) } else { isComplete = false }
                    }
                }
            }
            if next > index + 1 {
                let trimmed = joined.trimmingCharacters(in: aroundAnAddress)
                let whole = addressTail(trimmed) ?? trimmed
                let lower = whole.lowercased()
                if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
                    if candidates.count < 600 { candidates.append(whole) } else { isComplete = false }
                }
            }
            // An address pulled apart after its dots ("https://www. paypal. com"): joined piece
            // by piece, it counts as far as the longest join whose host ends in a top-level
            // domain that exists ("Type www. Then" stays apart, and a sentence after the
            // address is no part of it).
            if opensAnAddress(joined) {
                var further = joined
                var after = next
                var longest: String?
                while after < pieces.count, after - index < 8, further.utf8.count < 4096,
                      further.hasSuffix(".") || further.hasSuffix(":") || further.hasSuffix("/")
                        || pieces[after].hasPrefix(".") || pieces[after].hasPrefix("/") {
                    further += pieces[after]
                    after += 1
                    let trimmed = further.trimmingCharacters(in: aroundAnAddress)
                    let whole = addressTail(trimmed) ?? trimmed
                    if endsInATopLevelDomain(whole) { longest = whole }
                }
                if let longest {
                    if candidates.count < 600 { candidates.append(longest) } else { isComplete = false }
                }
            }
            index += 1
        }
        for word in candidates where word.contains(".") || word.contains("[") {
            let address = addressAlone(word.utf8.count > 8192 ? String(word.prefix(4096)) : word)
            // The host is at the front of an address however long its tail.
            let front = address.count > 2048 ? String(address.prefix(2048)) : address
            guard let named = hostNamed(by: front, alone: wordCount == 1) else { continue }
            if real.isEmpty || !isSameSite(named.host, real) { return (named.shown, isComplete) }
        }
        return (nil, isComplete && read.utf8.count == text.utf8.count)
    }

    /// An address as far as a reader takes it to go. Hebrew writes a little word ("in", "to",
    /// "from": ב ל מ …) with a hyphen in front of a Latin name ("ב-shop.example"), and right-
    /// to-left writing read in the order it is drawn puts it after the name; Chinese,
    /// Japanese, Korean and Thai put no space between an address and the words around it
    /// ("请访问example.cn", "www.example.jpへ"). Those letters are no part of the host: it
    /// begins where they meet a Latin name that ends in a top-level domain, and ends where such
    /// a name meets them, unless a dot follows them.
    private static func addressAlone(_ word: String) -> String {
        var scalars = Array(word.unicodeScalars)
        let prefixes: Set<UInt32> = [0x05D1, 0x05D4, 0x05D5, 0x05DB, 0x05DC, 0x05DE, 0x05E9]
        func isHyphen(_ scalar: Unicode.Scalar) -> Bool { scalar == "-" || scalar.value == 0x05BE }
        func isLatinOrDigit(_ scalar: Unicode.Scalar) -> Bool {
            scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar))
        }
        var lead = 0
        while lead < min(3, scalars.count), prefixes.contains(scalars[lead].value) { lead += 1 }
        if lead > 0, lead + 1 < scalars.count, isHyphen(scalars[lead]), isLatinOrDigit(scalars[lead + 1]) {
            scalars.removeFirst(lead + 1)
        }
        var tail = 0
        while tail < min(3, scalars.count), prefixes.contains(scalars[scalars.count - 1 - tail].value) { tail += 1 }
        if tail > 0, scalars.count >= tail + 2, isHyphen(scalars[scalars.count - 1 - tail]),
           isLatinOrDigit(scalars[scalars.count - 2 - tail]) {
            scalars.removeLast(tail + 1)
        }
        // The host runs from after the scheme to the first "/", "?" or "#".
        var start = 0
        if scalars.count >= 3, let mark = (0...(scalars.count - 3)).first(where: {
            scalars[$0] == ":" && scalars[$0 + 1] == "/" && scalars[$0 + 2] == "/"
        }) {
            start = mark + 3
        }
        let ends: Set<Unicode.Scalar> = ["/", "?", "#"]
        if start == 0, let first = scalars.firstIndex(where: { !writtenWithoutSpaces($0) }), first > 0 {
            var name = String(String.UnicodeScalarView(scalars[first...].prefix {
                !ends.contains($0) && $0 != ":" && !writtenWithoutSpaces($0)
            })).lowercased()
            if name.hasSuffix(".") { name.removeLast() }
            if let head = name.unicodeScalars.first, isLatinOrDigit(head), name.contains("."),
               name.unicodeScalars.allSatisfy(\.isASCII),
               let ending = name.split(separator: ".").last, TopLevelDomains.contains(String(ending)) {
                scalars.removeFirst(first)
            }
        }
        var index = start
        while index < scalars.count, !ends.contains(scalars[index]) {
            if writtenWithoutSpaces(scalars[index]) {
                let rest = scalars[index...].prefix { !ends.contains($0) }
                var name = String(String.UnicodeScalarView(scalars[start..<index])).lowercased()
                if let at = name.lastIndex(of: "@") { name = String(name[name.index(after: at)...]) }
                if let colon = name.firstIndex(of: ":") { name = String(name[..<colon]) }
                if name.hasSuffix(".") { name.removeLast() }
                if !rest.contains("."), name.contains("."), name.unicodeScalars.allSatisfy(\.isASCII),
                   let ending = name.split(separator: ".").last, TopLevelDomains.contains(String(ending)) {
                    scalars.removeSubrange(index...)
                }
                break
            }
            index += 1
        }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Letters and signs of writing that puts no space between its words and a Latin word next
    /// to them: Chinese, Japanese, Korean, Thai, Lao, Khmer and Burmese, and their stops.
    private static func writtenWithoutSpaces(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1100...0x11FF, 0x1780...0x17FF, 0x3000...0x303F, 0x3040...0x30FF,
             0x3130...0x318F, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF,
             0xFF01...0xFF0F, 0xFF1A...0xFF20, 0xFF61...0xFF9F, 0x20000...0x3FFFF:
            return true
        default:
            return false
        }
    }

    /// The characters withPlainDots reads as a dot. The page's script measures text that holds
    /// one letter by letter, as it does text that holds a dot.
    static let lookAlikeDots: Set<UInt32> = [0x0660, 0x06F0, 0x0701, 0x0702, 0x2024, 0xA4F8, 0xA60E, 0x10A50, 0x1D16D,
                                            0xFE52, 0xFF0E, 0x3002, 0xFF61]

    /// Characters drawn like a full stop that no folding turns into one (a Syriac, a Lisu, a
    /// Vai stop, an Arabic-Indic zero, …): between Latin letters or digits, where a dot of a
    /// host name would stand, they are read as the dot they look like. Elsewhere (Arabic
    /// digits in a row) they stay as they are. The full stops of Chinese and Japanese end
    /// sentences, also right after a Latin word ("詳しくはWeb。Shop"): those two are read as a
    /// dot only after a run of Latin letters and digits that stands on its own (at the start,
    /// after a space or a sign) or begins like an address ("www", "http"), or before the ending
    /// of a host name in small letters, as no sentence begins ("中paypa1。com").
    static func withPlainDots(_ text: String) -> String {
        let lookAlikes = lookAlikeDots
        let sentenceStops: Set<UInt32> = [0x3002, 0xFF61]
        let scalars = Array(text.unicodeScalars)
        guard scalars.contains(where: { lookAlikes.contains($0.value) }) else { return text }
        func isLatinOrDigit(_ scalar: Unicode.Scalar) -> Bool {
            if scalar.isASCII { return scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) }
            return scalar.properties.isAlphabetic && (scalar.value < 0x0250 || (0x1E00...0x1EFF).contains(scalar.value))
        }
        /// For a sentence stop at `index`: whether the Latin run before it may be part of a
        /// host name rather than the last word of a sentence in another script.
        func runStandsAlone(before index: Int) -> Bool {
            var start = index
            while start > 0 {
                let previous = scalars[start - 1]
                guard isLatinOrDigit(previous) || previous == "." || previous == "-" || lookAlikes.contains(previous.value) else { break }
                start -= 1
            }
            let run = String(String.UnicodeScalarView(scalars[start..<index])).lowercased()
            if run.hasPrefix("www") || run.hasPrefix("http") { return true }
            return start == 0 || !scalars[start - 1].properties.isAlphabetic
        }
        /// For a sentence stop at `index`: whether a top-level domain written in small letters
        /// follows it, and nothing Latin after that.
        func endingFollows(after index: Int) -> Bool {
            var end = index + 1
            while end < scalars.count, scalars[end].isASCII, scalars[end].properties.isLowercase { end += 1 }
            guard end > index + 1 else { return false }
            if end < scalars.count, isLatinOrDigit(scalars[end]) || scalars[end] == "-" { return false }
            return TopLevelDomains.contains(String(String.UnicodeScalarView(scalars[(index + 1)..<end])))
        }
        var result = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            if lookAlikes.contains(scalar.value), index > 0, index + 1 < scalars.count,
               isLatinOrDigit(scalars[index - 1]), isLatinOrDigit(scalars[index + 1]),
               !sentenceStops.contains(scalar.value) || runStandsAlone(before: index) || endingFollows(after: index) {
                result.append(".")
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }

    private static func hostNamed(by word: String, alone: Bool) -> NamedHost? {
        let ns = word as NSString
        let whole = NSRange(location: 0, length: ns.length)
        if let match = shownNetworkAddress.firstMatch(in: word, range: whole) {
            // A network address claims a site only with a scheme, or standing alone with a
            // port or a path: "1.2.0.4" alone is more often a version than an address.
            let hasScheme = match.range(at: 1).location != NSNotFound
            let goesOn = match.range(at: 3).location != NSNotFound || match.range(at: 4).location != NSNotFound
            let literal = ns.substring(with: match.range(at: 2)).lowercased()
            if literal.hasPrefix("[") {
                guard hasScheme, let url = URL(string: "https://" + literal) else { return nil }
                let host = displayHost(of: url)
                return host.isEmpty ? nil : NamedHost(shown: literal, host: host)
            }
            guard hasScheme || (alone && goesOn),
                  literal.split(separator: ".").allSatisfy({ (Int($0) ?? 256) <= 255 }) else { return nil }
            return NamedHost(shown: literal, host: literal)
        }
        guard let match = shownAddress.firstMatch(in: word, range: whole),
              match.range(at: 3).location != NSNotFound else { return nil }
        let name = ns.substring(with: match.range(at: 3)).lowercased()
        let hasScheme = match.range(at: 1).location != NSNotFound
        let host: String
        if let url = URL(string: "https://" + name), !displayHost(of: url).isEmpty {
            host = displayHost(of: url)
        } else {
            host = name
        }
        // "support@bank.example" is a mailbox: the bar quotes it whole, not as "bank.example".
        let isMailbox = !hasScheme && match.range(at: 2).location != NSNotFound
        if !hasScheme, !name.hasPrefix("www.") {
            if name.contains("_") { return nil }
            let ending = host.split(separator: ".").last.map(String.init) ?? ""
            if fileEndings.contains(ending) || !TopLevelDomains.contains(ending) { return nil }
            if !alone, !siteEndings.contains(ending) { return nil }
        }
        return NamedHost(shown: isMailbox ? ns.substring(with: match.range).lowercased() : host, host: host)
    }
}
