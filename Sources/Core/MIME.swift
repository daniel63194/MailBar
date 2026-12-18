import Foundation

/// Reads the source of a message, as Mail's AppleScript returns it, and picks out what MailBar
/// shows: the body as HTML and as text, the pictures the HTML points to, and the attachments.
///
/// The source is whatever somebody on the internet sent, so nothing in here trusts it. Every
/// loop moves forward through the bytes, the depth and the number of parts are capped, and
/// broken structure is read as far as it makes sense instead of being refused.
enum MIMEParser {
    /// How much of a message is looked at, and how much of it is kept.
    enum Limit {
        /// Multiparts inside multiparts; what lies deeper is ignored.
        static let nesting = 20
        /// Parts of multiparts in the whole message; later ones are ignored.
        static let parts = 500
        /// An HTML body larger than this is not handed out: the text version is shown instead.
        static let htmlBytes = 1_572_864
        static let inlineImages = 100
        static let inlineImageBytes = 5 * 1_048_576
        static let inlineTotalBytes = 16 * 1_048_576
    }

    /// Turns a message source, as Mail's AppleScript returns it, into what MailBar shows.
    static func parse(_ source: String) -> ParsedMail {
        // Mail hands the message's bytes over as the characters with the same numbers. Should a
        // character above U+00FF ever turn up, the text is something else: take it as UTF-8.
        let data = source.data(using: .isoLatin1) ?? Data(source.utf8)
        return data.withUnsafeBytes { read($0.bindMemory(to: UInt8.self)) }
    }

    private static func read(_ bytes: UnsafeBufferPointer<UInt8>) -> ParsedMail {
        var mail = ParsedMail()
        var fields = MIMEFields()
        var headers: [MIMEHeader] = []
        let block = MIMETree.scanHeaders(in: bytes, 0..<bytes.count) { name, value in
            fields.note(name, value, in: bytes)
            let text = MIMETree.unfolded(value, in: bytes).withUnsafeBufferPointer(MIMEHeaderText.decode)
            headers.append(MIMEHeader(
                name: String(decoding: MIMEScan.slice(bytes, name), as: UTF8.self),
                value: text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        mail.headers = headers
        mail.rawHeaders = (String(bytes: MIMEScan.slice(bytes, 0..<block.headerEnd), encoding: .isoLatin1) ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n", options: .literal)

        var tree = MIMETree(bytes: bytes)
        let root = tree.entity(fields, body: block.bodyStart..<bytes.count, nesting: 0, defaultType: "text/plain")
        var content = MIMEContent(bytes: bytes)
        content.walk(root, inRelated: false, asAttachment: false)
        content.finish(&mail)
        mail.isPartial = mail.isPartial || tree.isPartial
        return mail
    }

    /// A Content-ID as `ParsedMail.inline` is keyed: no angle brackets, trimmed, lowercased.
    static func contentID(_ raw: String) -> String {
        var id = Substring(raw)
        if let open = id.firstIndex(of: "<") {
            let rest = id[id.index(after: open)...]
            id = rest.firstIndex(of: ">").map { rest[..<$0] } ?? rest
        }
        return id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// A file name fit to show and to save under: the last path component only, and none of
    /// the invisible characters that make "exe.fdp" read as "pdf.exe".
    static func fileName(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029, 0x202A...0x202E, 0x2066...0x2069:
                continue
            case 0x2F, 0x5C:
                scalars.removeAll(keepingCapacity: true)
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    /// True when there is nothing in `text` but spaces and line breaks.
    static func isBlank(_ text: String) -> Bool {
        !text.utf8.contains { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }
    }

    /// `text` with CRLF and lone CR turned into LF.
    static func withUnixLineBreaks(_ text: String) -> String {
        let input = Array(text.utf8)
        return input.withUnsafeBufferPointer { source -> String? in
            let count = source.count
            guard let from = source.baseAddress, var next = MIMEScan.index(of: 0x0D, in: source, from: 0, to: count) else { return nil }
            let output = [UInt8](unsafeUninitializedCapacity: count) { out, written in
                guard let target = out.baseAddress else { return }
                var produced = 0
                var start = 0
                while true {
                    memcpy(target + produced, from + start, next - start)
                    produced += next - start
                    target[produced] = 0x0A
                    produced += 1
                    start = next + 1
                    if start < count, source[start] == 0x0A { start += 1 }
                    guard let following = MIMEScan.index(of: 0x0D, in: source, from: start, to: count) else { break }
                    next = following
                }
                memcpy(target + produced, from + start, count - start)
                written = produced + count - start
            }
            return String(decoding: output, as: UTF8.self)
        } ?? text
    }
}

/// Where the headers that describe a part stand in the source.
private struct MIMEFields {
    var contentType: Range<Int>?
    var transferEncoding: Range<Int>?
    var disposition: Range<Int>?
    var contentID: Range<Int>?

    /// Keeps the first of each; a repeated header is somebody trying to confuse the reader.
    mutating func note(_ name: Range<Int>, _ value: Range<Int>, in bytes: UnsafeBufferPointer<UInt8>) {
        guard name.count >= 10, bytes[name.lowerBound] | 0x20 == 0x63 else { return }
        if contentType == nil, MIMETree.matches(name, "content-type", in: bytes) {
            contentType = value
        } else if transferEncoding == nil, MIMETree.matches(name, "content-transfer-encoding", in: bytes) {
            transferEncoding = value
        } else if disposition == nil, MIMETree.matches(name, "content-disposition", in: bytes) {
            disposition = value
        } else if contentID == nil, MIMETree.matches(name, "content-id", in: bytes) {
            contentID = value
        }
    }
}

/// The message itself or one part of a multipart: what its headers say and where its body is.
private struct MIMEEntity {
    /// Lowercased and without parameters; "text/plain" when the header is missing or unreadable.
    var type = "text/plain"
    var isMultipart = false
    var contentType = MIMEHeaderValue()
    var disposition = MIMEHeaderValue()
    var encoding = MIMETransfer.Encoding.identity
    /// As `MIMEParser.contentID` gives it; empty when the part has none.
    var contentID = ""
    var body = 0..<0
    var children: [MIMEEntity] = []
    /// A multipart whose boundary stands nowhere in its body. Its body is shown as text then,
    /// which is what it most likely is; `hasLooseText` says whether there is any.
    var isUnsplit = false
    var hasLooseText = false
}

/// Cuts the source into its parts.
private struct MIMETree {
    let bytes: UnsafeBufferPointer<UInt8>
    var partCount = 0
    /// True when a limit made this leave parts out.
    var isPartial = false

    /// - Parameter nesting: the number of multiparts this entity is inside of.
    mutating func entity(_ fields: MIMEFields, body: Range<Int>, nesting: Int, defaultType: String) -> MIMEEntity {
        var entity = MIMEEntity()
        entity.body = body
        if let range = fields.contentType {
            entity.contentType = Self.unfolded(range, in: bytes).withUnsafeBufferPointer { MIMEHeaderValue($0) }
        }
        entity.type = Self.isMediaType(entity.contentType.value) ? entity.contentType.value : defaultType
        if let range = fields.disposition {
            entity.disposition = Self.unfolded(range, in: bytes).withUnsafeBufferPointer { MIMEHeaderValue($0) }
        }
        if let range = fields.contentID {
            entity.contentID = MIMEParser.contentID(String(decoding: Self.unfolded(range, in: bytes), as: UTF8.self))
        }
        entity.isMultipart = entity.type.hasPrefix("multipart/")
        guard entity.isMultipart else {
            if let range = fields.transferEncoding {
                entity.encoding = MIMETransfer.encoding(named: String(decoding: Self.unfolded(range, in: bytes), as: UTF8.self))
            }
            return entity
        }

        // One more than may be kept, so that leaving parts out does not go unnoticed.
        let room = nesting < MIMEParser.Limit.nesting ? MIMEParser.Limit.parts - partCount + 1 : 1
        let split = Self.partRanges(in: bytes, body, boundary: entity.contentType.bytes("boundary") ?? [], limit: room)
        guard split.foundDelimiter else {
            entity.isUnsplit = true
            entity.hasLooseText = !MIMEScan.trimmed(body, in: bytes).isEmpty
            return entity
        }
        guard nesting < MIMEParser.Limit.nesting else {
            if !split.parts.isEmpty { isPartial = true }
            return entity
        }
        // The parts of a digest are messages unless they say otherwise.
        let childType = entity.type == "multipart/digest" ? "message/rfc822" : "text/plain"
        let bytes = self.bytes
        for part in split.parts {
            guard partCount < MIMEParser.Limit.parts else {
                isPartial = true
                break
            }
            partCount += 1
            var partFields = MIMEFields()
            let block = Self.scanHeaders(in: bytes, part) { name, value in partFields.note(name, value, in: bytes) }
            entity.children.append(self.entity(partFields, body: block.bodyStart..<part.upperBound, nesting: nesting + 1, defaultType: childType))
        }
        return entity
    }

    /// True for "type/subtype" in the characters such names are made of. Anything else in a
    /// Content-Type header is treated like a missing header.
    private static func isMediaType(_ value: String) -> Bool {
        let halves = value.utf8.split(separator: 0x2F, omittingEmptySubsequences: false)
        return halves.count == 2 && halves.allSatisfy { half in
            !half.isEmpty && half.allSatisfy { ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) || "!#$&^_.+-".utf8.contains($0) }
        }
    }

    /// Walks the header lines that start at `range` and reports each header with its
    /// continuation lines. The block ends at the first empty line, or at the first line that
    /// cannot be a header: some senders forget the empty line, and then that line is body.
    ///
    /// - Returns: where the last header line ends, and where the body begins.
    static func scanHeaders(in bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>,
                            field: (_ name: Range<Int>, _ value: Range<Int>) -> Void) -> (headerEnd: Int, bodyStart: Int) {
        var lineStart = range.lowerBound
        var headerEnd = range.lowerBound
        var name: Range<Int>?
        var value = 0..<0
        while lineStart < range.upperBound {
            let lineFeed = MIMEScan.index(of: 0x0A, in: bytes, from: lineStart, to: range.upperBound) ?? range.upperBound
            var lineEnd = lineFeed
            if lineEnd > lineStart, bytes[lineEnd - 1] == 0x0D { lineEnd -= 1 }
            let next = min(lineFeed + 1, range.upperBound)
            if lineEnd == lineStart {
                if let name { field(name, value) }
                return (headerEnd, next)
            }
            if name != nil, bytes[lineStart] == 0x20 || bytes[lineStart] == 0x09 {
                value = value.lowerBound..<lineEnd
            } else if let colon = MIMEScan.index(of: 0x3A, in: bytes, from: lineStart, to: lineEnd),
                      let found = headerName(lineStart..<colon, in: bytes) {
                if let name { field(name, value) }
                name = found
                value = (colon + 1)..<lineEnd
            } else {
                if let name { field(name, value) }
                return (headerEnd, lineStart)
            }
            headerEnd = lineEnd
            lineStart = next
        }
        if let name { field(name, value) }
        return (headerEnd, range.upperBound)
    }

    /// `range` without trailing blanks when it can be the name of a header: visible ASCII only.
    private static func headerName(_ range: Range<Int>, in bytes: UnsafeBufferPointer<UInt8>) -> Range<Int>? {
        var upper = range.upperBound
        while upper > range.lowerBound, bytes[upper - 1] == 0x20 || bytes[upper - 1] == 0x09 { upper -= 1 }
        guard upper > range.lowerBound else { return nil }
        for index in range.lowerBound..<upper where bytes[index] < 0x21 || bytes[index] > 0x7E { return nil }
        return range.lowerBound..<upper
    }

    /// True when the header name at `range` is `name` (given in lowercase) in any capitalisation.
    static func matches(_ range: Range<Int>, _ name: String, in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let wanted = name.utf8
        guard range.count == wanted.count else { return false }
        var index = range.lowerBound
        for letter in wanted {
            let byte = bytes[index]
            guard (byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte) == letter else { return false }
            index += 1
        }
        return true
    }

    /// A header's value as one line: the line breaks of folding are gone, the blanks that
    /// follow them stay, and the ends are trimmed.
    static func unfolded(_ range: Range<Int>, in bytes: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        let range = MIMEScan.trimmed(range, in: bytes)
        guard MIMEScan.index(of: 0x0A, in: bytes, from: range.lowerBound, to: range.upperBound) != nil else {
            return Array(MIMEScan.slice(bytes, range))
        }
        var result: [UInt8] = []
        result.reserveCapacity(range.count)
        var start = range.lowerBound
        while start < range.upperBound {
            let lineFeed = MIMEScan.index(of: 0x0A, in: bytes, from: start, to: range.upperBound) ?? range.upperBound
            var end = lineFeed
            if end > start, bytes[end - 1] == 0x0D { end -= 1 }
            result.append(contentsOf: MIMEScan.slice(bytes, start..<end))
            start = lineFeed + 1
        }
        return result
    }

    /// The bodies of the parts that the lines "--boundary" cut `body` into, up to `limit` of
    /// them. A multipart that is never closed ends where its parent ends: mail gets cut off.
    static func partRanges(in bytes: UnsafeBufferPointer<UInt8>, _ body: Range<Int>, boundary: [UInt8],
                           limit: Int) -> (parts: [Range<Int>], foundDelimiter: Bool) {
        guard !boundary.isEmpty else { return ([], false) }
        let delimiter = [0x2D, 0x2D] + boundary
        let delimiterAfterLineBreak = [0x0A] + delimiter
        var parts: [Range<Int>] = []
        var foundDelimiter = false
        var partStart: Int?
        var searchFrom = body.lowerBound
        // Only the very first line can be a delimiter without a line break before it.
        var isAtStart = true
        while parts.count < limit {
            let lineStart: Int
            if isAtStart, MIMEScan.index(of: delimiter, in: bytes, from: body.lowerBound, to: min(body.upperBound, body.lowerBound + delimiter.count)) != nil {
                lineStart = body.lowerBound
            } else if let hit = MIMEScan.index(of: delimiterAfterLineBreak, in: bytes, from: searchFrom, to: body.upperBound) {
                lineStart = hit + 1
            } else {
                break
            }
            isAtStart = false
            var after = lineStart + delimiter.count
            var isClosing = false
            if after + 1 < body.upperBound, bytes[after] == 0x2D, bytes[after + 1] == 0x2D {
                isClosing = true
                after += 2
            }
            while after < body.upperBound, MIMEScan.isBlank(bytes[after]) { after += 1 }
            // Anything else on the line means it is not this boundary: a nested multipart's
            // boundary often starts with its parent's.
            guard after == body.upperBound || bytes[after] == 0x0A else {
                searchFrom = lineStart
                continue
            }
            foundDelimiter = true
            if let start = partStart {
                // The line break before a delimiter belongs to the delimiter.
                var end = max(start, lineStart - 1)
                if end > start, bytes[end - 1] == 0x0D { end -= 1 }
                parts.append(start..<end)
            }
            partStart = nil
            if isClosing { break }
            partStart = min(after + 1, body.upperBound)
            // The line break that ends this delimiter may be the one that begins the next.
            searchFrom = after
        }
        if let start = partStart, parts.count < limit { parts.append(start..<body.upperBound) }
        return (parts, foundDelimiter)
    }
}

/// Goes through the parts in the order they stand in the message and sorts them into body,
/// pictures for the body, and attachments.
private struct MIMEContent {
    /// A stretch of body. `html` is nil for one sent as plain text only; for an HTML piece,
    /// `text` is the plain-text version the sender put next to it, if there is one.
    private struct Piece {
        var html: String?
        var text: String?
    }

    /// A picture inside a multipart/related that the HTML can point to by its Content-ID.
    private struct Image {
        var id: String
        var type: String
        var name: String
        var body: Range<Int>
        var encoding: MIMETransfer.Encoding
    }

    /// The attachment list keeps the order of the message, and whether a picture belongs in it
    /// is only known once the whole HTML is.
    private enum Listed {
        case file(MIMEAttachment)
        case image(Int)
    }

    let bytes: UnsafeBufferPointer<UInt8>
    private var pieces: [Piece] = []
    private var listed: [Listed] = []
    private var images: [Image] = []
    private var isEncrypted = false
    private var isSigned = false

    init(bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
    }

    /// Other renderings of the same text that MailBar never shows as the body.
    private static let unshownVersions: Set<String> = ["text/x-amp-html", "text/enriched", "text/watch-html"]

    /// - Parameters:
    ///   - inRelated: the entity is somewhere inside a multipart/related.
    ///   - asAttachment: text found here is a file, not body.
    mutating func walk(_ entity: MIMEEntity, inRelated: Bool, asAttachment: Bool) {
        switch entity.type {
        case "application/pkcs7-signature", "application/x-pkcs7-signature", "application/pgp-signature":
            isSigned = true
            return
        case "multipart/encrypted", "application/pgp-encrypted":
            isEncrypted = true
            return
        case "application/pkcs7-mime", "application/x-pkcs7-mime":
            // Only what plainly says it is merely signed, or merely certificates, is not
            // taken for encrypted.
            switch entity.contentType.keyword("smime-type") {
            case "signed-data": isSigned = true
            case "certs-only": break
            default: isEncrypted = true
            }
            return
        case "multipart/signed":
            isSigned = true
        default:
            break
        }

        if entity.isMultipart {
            if entity.isUnsplit {
                guard entity.hasLooseText else { return }
                if asAttachment {
                    attach(entity, name: Self.fileName(of: entity))
                } else {
                    pieces.append(Piece(text: text(of: entity)))
                }
                return
            }
            switch entity.type {
            case "multipart/signed":
                if let signedPart = entity.children.first {
                    walk(signedPart, inRelated: inRelated, asAttachment: asAttachment)
                }
            case "multipart/alternative" where !asAttachment:
                walkAlternative(entity, inRelated: inRelated)
            case "multipart/related":
                let root = relatedRoot(of: entity)
                for (index, child) in entity.children.enumerated() {
                    walk(child, inRelated: true, asAttachment: asAttachment || index != root)
                }
            default:
                for child in entity.children {
                    walk(child, inRelated: inRelated, asAttachment: asAttachment)
                }
            }
            return
        }

        // Messages inside the message, and the reports about one, stay closed.
        if entity.type.hasPrefix("message/") || entity.type == "text/rfc822-headers" {
            attach(entity, name: messageName(of: entity))
            return
        }
        if !asAttachment, entity.type == "text/plain" || entity.type == "text/html", isBody(entity) {
            let body = text(of: entity)
            pieces.append(entity.type == "text/html" ? Piece(html: body) : Piece(text: body))
            return
        }
        if inRelated, !entity.contentID.isEmpty, entity.type.hasPrefix("image/") {
            listed.append(.image(images.count))
            images.append(Image(id: entity.contentID, type: entity.type, name: Self.fileName(of: entity),
                                body: entity.body, encoding: entity.encoding))
            return
        }
        var name = Self.fileName(of: entity)
        if name.isEmpty, entity.type == "text/calendar" { name = "invite.ics" }
        // S/MIME mail that a server on the way relabelled as an ordinary file.
        if entity.type == "application/octet-stream", name.lowercased().hasSuffix(".p7m") { isEncrypted = true }
        attach(entity, name: name)
    }

    /// The sender offers the same content several times, the richest version last. One is shown.
    private mutating func walkAlternative(_ entity: MIMEEntity, inRelated: Bool) {
        let children = entity.children
        let chosen = children.lastIndex { leads($0, to: "text/html") } ?? children.lastIndex { leads($0, to: "text/plain") }
        let plain = children.firstIndex { $0.type == "text/plain" && $0.disposition.value != "attachment" }
        let countBefore = pieces.count
        for (index, child) in children.enumerated() {
            if index == chosen {
                walk(child, inRelated: inRelated, asAttachment: false)
            } else if Self.unshownVersions.contains(child.type) || leads(child, to: "text/html") || leads(child, to: "text/plain") {
                continue
            } else {
                // An invitation, or a file a careless sender filed among the versions.
                walk(child, inRelated: inRelated, asAttachment: true)
            }
        }
        guard let plain, plain != chosen else { return }
        if pieces.count == countBefore {
            // The chosen version turned out to be a file; the plain one is all there is to show.
            walk(children[plain], inRelated: inRelated, asAttachment: false)
        } else if let shown = pieces[countBefore...].firstIndex(where: { $0.html != nil }), pieces[shown].text == nil {
            pieces[shown].text = text(of: children[plain])
        }
    }

    /// True when showing `entity` would show a body of this type.
    private func leads(_ entity: MIMEEntity, to type: String) -> Bool {
        guard entity.isMultipart else { return entity.type == type && entity.disposition.value != "attachment" }
        if entity.isUnsplit { return type == "text/plain" && entity.hasLooseText }
        switch entity.type {
        case "multipart/encrypted":
            return false
        case "multipart/signed":
            return entity.children.first.map { leads($0, to: type) } ?? false
        case "multipart/related":
            return relatedRoot(of: entity).map { leads(entity.children[$0], to: type) } ?? false
        default:
            return entity.children.contains { leads($0, to: type) }
        }
    }

    /// The child of a multipart/related that the others belong to: the one its start parameter
    /// names, else the first.
    private func relatedRoot(of entity: MIMEEntity) -> Int? {
        guard !entity.children.isEmpty else { return nil }
        if let start = entity.contentType.text("start").map(MIMEParser.contentID), !start.isEmpty,
           let named = entity.children.firstIndex(where: { $0.contentID == start }) {
            return named
        }
        return 0
    }

    /// A text part is body unless it says it is a file, or has a file name and something
    /// else already is the body.
    private func isBody(_ entity: MIMEEntity) -> Bool {
        entity.disposition.value != "attachment" && (pieces.isEmpty || Self.fileName(of: entity).isEmpty)
    }

    private static func fileName(of entity: MIMEEntity) -> String {
        if let name = entity.disposition.text("filename").map(MIMEParser.fileName), !name.isEmpty { return name }
        return entity.contentType.text("name").map(MIMEParser.fileName) ?? ""
    }

    /// A forwarded message without a file name is called after its subject, as Mail does.
    private func messageName(of entity: MIMEEntity) -> String {
        let declared = Self.fileName(of: entity)
        guard declared.isEmpty, entity.type == "message/rfc822" || entity.type == "message/global" else { return declared }
        // The subject is near the top; no need to decode a whole message to find it.
        let head = MIMEScan.slice(bytes, entity.body.lowerBound..<min(entity.body.upperBound, entity.body.lowerBound + 65_536))
        let subject = MIMETransfer.withDecoded(head, entity.encoding) { inner -> String in
            var subject: String?
            _ = MIMETree.scanHeaders(in: inner, 0..<inner.count) { name, value in
                guard subject == nil, MIMETree.matches(name, "subject", in: inner) else { return }
                subject = MIMETree.unfolded(value, in: inner).withUnsafeBufferPointer(MIMEHeaderText.decode)
            }
            return subject ?? ""
        }
        // A slash in a subject is not a folder.
        let slashless = subject.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-")
        let name = String(MIMEParser.fileName(slashless).prefix(120)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "message.eml" : name + ".eml"
    }

    private mutating func attach(_ entity: MIMEEntity, name: String) {
        let size = MIMETransfer.decodedCount(MIMEScan.slice(bytes, entity.body), entity.encoding)
        listed.append(.file(MIMEAttachment(name: name, mimeType: entity.type, byteCount: size)))
    }

    /// The part's body as text, and a look at whether that text is PGP's own armour.
    private mutating func text(of entity: MIMEEntity) -> String {
        let isHTML = entity.type == "text/html"
        let charset = entity.contentType.text("charset")
        var text = MIMETransfer.withDecoded(MIMEScan.slice(bytes, entity.body), entity.encoding) { decoded in
            MIMECharset.decode(decoded, charset: charset, isHTML: isHTML)
        }
        text = MIMEParser.withUnixLineBreaks(text)
        if entity.type == "text/plain", entity.contentType.keyword("format") == "flowed" {
            text = MIMEFlowed.unflow(text, delSp: entity.contentType.keyword("delsp") == "yes")
        }

        // In plain text the armour line stands alone on its line. HTML wraps it in whatever
        // tags it likes, so there its mere presence counts: better to ask Mail once too often
        // than to quote decrypted text into an open reply.
        var copy = text
        let found = copy.withUTF8 { utf8 -> (encrypted: Bool, signed: Bool) in
            guard MIMEScan.index(of: Array("-----BEGIN PGP ".utf8), in: utf8, from: 0, to: utf8.count) != nil else { return (false, false) }
            return (Self.hasLine("-----BEGIN PGP MESSAGE-----", in: utf8, anywhere: isHTML),
                    Self.hasLine("-----BEGIN PGP SIGNED MESSAGE-----", in: utf8, anywhere: isHTML))
        }
        if found.encrypted { isEncrypted = true }
        if found.signed { isSigned = true }
        return text
    }

    private static func hasLine(_ line: String, in text: UnsafeBufferPointer<UInt8>, anywhere: Bool) -> Bool {
        let wanted = Array(line.utf8)
        var from = 0
        while let start = MIMEScan.index(of: wanted, in: text, from: from, to: text.count) {
            if anywhere { return true }
            var end = start + wanted.count
            while end < text.count, MIMEScan.isBlank(text[end]) { end += 1 }
            if start == 0 || text[start - 1] == 0x0A, end == text.count || text[end] == 0x0A { return true }
            from = start + 1
        }
        return false
    }

    // MARK: Result

    mutating func finish(_ mail: inout ParsedMail) {
        // A text part with nothing in it (mail programs leave them between attachments) is
        // not worth wrapping a lone HTML body for.
        let shown = pieces.filter { $0.html != nil || !MIMEParser.isBlank($0.text ?? "") }
        var html: String?
        if shown.contains(where: { $0.html != nil }) {
            html = shown.count == 1 ? shown[0].html : shown.map { $0.html ?? Self.htmlBlock($0.text ?? "") }.joined(separator: "<br>")
        }

        let texts = pieces.compactMap(\.text)
        if texts.count == 1 {
            mail.text = texts[0]
        } else if texts.count > 1 {
            let filled = texts.filter { !MIMEParser.isBlank($0) }
            mail.text = filled.enumerated()
                .map { Self.trimmingLineBreaks($1, leading: $0 > 0, trailing: $0 < filled.count - 1) }
                .joined(separator: "\n\n")
        }

        if let whole = html, whole.utf8.count > MIMEParser.Limit.htmlBytes {
            html = nil
            mail.isPartial = true
        }
        mail.html = html

        // Looked for in the HTML that is handed out: when that was too large to show, none of
        // its pictures is shown either.
        var lowered = html?.lowercased() ?? ""
        var total = 0
        var imageFiles = [MIMEAttachment?](repeating: nil, count: images.count)
        for (index, image) in images.enumerated() {
            let source = MIMEScan.slice(bytes, image.body)
            let size = MIMETransfer.decodedCount(source, image.encoding)
            var isKept = false
            if mail.inline[image.id] == nil, mail.inline.count < MIMEParser.Limit.inlineImages,
               size <= MIMEParser.Limit.inlineImageBytes, total + size <= MIMEParser.Limit.inlineTotalBytes {
                let data = MIMETransfer.withDecoded(source, image.encoding) { Data(buffer: $0) }
                mail.inline[image.id] = MIMEResource(mimeType: image.type, data: data)
                total += size
                isKept = true
            }
            // A named picture the body does not show would otherwise be out of the user's reach.
            guard !image.name.isEmpty else { continue }
            let reference = Array(("cid:" + image.id).utf8)
            let isShown = isKept && lowered.withUTF8 { MIMEScan.index(of: reference, in: $0, from: 0, to: $0.count) != nil }
            if !isShown { imageFiles[index] = MIMEAttachment(name: image.name, mimeType: image.type, byteCount: size) }
        }
        mail.attachments = listed.compactMap { entry in
            switch entry {
            case .file(let attachment): return attachment
            case .image(let index): return imageFiles[index]
            }
        }

        mail.isEncrypted = isEncrypted
        mail.isSigned = isSigned
    }

    /// A plain-text piece as it stands between HTML pieces.
    private static func htmlBlock(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "&", with: "&amp;", options: .literal)
            .replacingOccurrences(of: "<", with: "&lt;", options: .literal)
            .replacingOccurrences(of: ">", with: "&gt;", options: .literal)
        return "<div style=\"white-space:pre-wrap\">" + escaped + "</div>"
    }

    private static func trimmingLineBreaks(_ text: String, leading: Bool, trailing: Bool) -> String {
        let utf8 = text.utf8
        var start = utf8.startIndex
        var end = utf8.endIndex
        if leading {
            while start < end, utf8[start] == 0x0A { start = utf8.index(after: start) }
        }
        if trailing {
            while end > start, utf8[utf8.index(before: end)] == 0x0A { end = utf8.index(before: end) }
        }
        return String(text[start..<end])
    }
}
