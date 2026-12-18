import Foundation

/// Looks through raw message bytes with the C library. A debug build runs those calls at full
/// speed, while a Swift loop over a 4 MB message would take most of a second there.
enum MIMEScan {
    /// The first place `byte` stands at in `bytes[from..<to]`.
    static func index(of byte: UInt8, in bytes: UnsafeBufferPointer<UInt8>, from: Int, to: Int) -> Int? {
        guard let base = bytes.baseAddress, from >= 0, from < to, to <= bytes.count,
              let hit = memchr(base + from, Int32(byte), to - from) else { return nil }
        return UnsafeRawPointer(base).distance(to: UnsafeRawPointer(hit))
    }

    /// The first place `needle` starts at in `bytes[from..<to]`.
    static func index(of needle: [UInt8], in bytes: UnsafeBufferPointer<UInt8>, from: Int, to: Int) -> Int? {
        guard let base = bytes.baseAddress, !needle.isEmpty, from >= 0, to <= bytes.count, to - from >= needle.count else { return nil }
        let hit = needle.withUnsafeBufferPointer { memmem(base + from, to - from, $0.baseAddress, $0.count) }
        guard let hit else { return nil }
        return UnsafeRawPointer(base).distance(to: UnsafeRawPointer(hit))
    }

    static func slice(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> UnsafeBufferPointer<UInt8> {
        UnsafeBufferPointer(rebasing: bytes[range.clamped(to: 0..<bytes.count)])
    }

    /// Space, tab and carriage return: what may trail on a line without meaning anything.
    static func isBlank(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0D
    }

    /// `range` without the blanks and line breaks at its two ends.
    static func trimmed(_ range: Range<Int>, in bytes: UnsafeBufferPointer<UInt8>) -> Range<Int> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, isBlank(bytes[lower]) || bytes[lower] == 0x0A { lower += 1 }
        while upper > lower, isBlank(bytes[upper - 1]) || bytes[upper - 1] == 0x0A { upper -= 1 }
        return lower..<upper
    }

    static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x41 + 10
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }
}

/// Undoes the transfer encoding of a message part.
enum MIMETransfer {
    enum Encoding: Equatable {
        case identity, base64, quotedPrintable
    }

    /// 7bit, 8bit, binary and every name nobody knows mean "the bytes as they are".
    static func encoding(named name: String) -> Encoding {
        let token = name.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "(" || $0 == ";" }).first
        switch token {
        case "base64": return .base64
        case "quoted-printable": return .quotedPrintable
        default: return .identity
        }
    }

    /// Hands `body` the decoded bytes without copying them when there is nothing to decode.
    static func withDecoded<T>(_ bytes: UnsafeBufferPointer<UInt8>, _ encoding: Encoding,
                               _ body: (UnsafeBufferPointer<UInt8>) -> T) -> T {
        switch encoding {
        case .identity: return body(bytes)
        case .base64: return base64(bytes).withUnsafeBufferPointer(body)
        case .quotedPrintable: return quotedPrintable(bytes).withUnsafeBufferPointer(body)
        }
    }

    /// How many bytes decoding gives. For base64, the usual encoding of a large attachment,
    /// this is counted without decoding anything.
    static func decodedCount(_ bytes: UnsafeBufferPointer<UInt8>, _ encoding: Encoding) -> Int {
        switch encoding {
        case .identity: return bytes.count
        case .base64: return base64Count(bytes)
        case .quotedPrintable: return quotedPrintable(bytes).count
        }
    }

    /// The value of every base64 letter; 64 for the padding sign, 255 for whatever is skipped.
    private static let base64Values: [UInt8] = {
        var table = [UInt8](repeating: 255, count: 256)
        for (value, letter) in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8.enumerated() {
            table[Int(letter)] = UInt8(value)
        }
        table[0x3D] = 64
        return table
    }()

    /// Mail in the wild has line breaks, spaces, stray characters and missing padding in its
    /// base64, and sometimes several padded pieces glued together. Every letter of the alphabet
    /// counts, a padding sign ends a piece, the rest is skipped.
    static func base64(_ input: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        guard let source = input.baseAddress, !input.isEmpty else { return [] }
        let count = input.count
        return base64Values.withUnsafeBufferPointer { table in
            [UInt8](unsafeUninitializedCapacity: count / 4 * 3 + 3) { out, written in
                guard let target = out.baseAddress, let values = table.baseAddress else { return }
                var buffer: UInt32 = 0
                var bits = 0
                var produced = 0
                var index = 0
                while index < count {
                    let value = values[Int(source[index])]
                    index &+= 1
                    if value < 64 {
                        buffer = (buffer << 6) | UInt32(value)
                        bits &+= 6
                        if bits >= 8 {
                            bits &-= 8
                            target[produced] = UInt8(truncatingIfNeeded: buffer >> UInt32(bits))
                            produced &+= 1
                        }
                    } else if value == 64 {
                        bits = 0
                    }
                }
                written = produced
            }
        }
    }

    /// The size `base64` would return, by the same rules.
    static func base64Count(_ input: UnsafeBufferPointer<UInt8>) -> Int {
        guard let source = input.baseAddress, !input.isEmpty else { return 0 }
        let count = input.count
        return base64Values.withUnsafeBufferPointer { table in
            guard let values = table.baseAddress else { return 0 }
            var total = 0
            var letters = 0
            var index = 0
            while index < count {
                let value = values[Int(source[index])]
                index &+= 1
                if value < 64 {
                    letters &+= 1
                } else if value == 64 {
                    total &+= letters &* 6 / 8
                    letters = 0
                }
            }
            return total &+ letters &* 6 / 8
        }
    }

    /// Soft line breaks go, =XX becomes a byte, an "=" that starts nothing valid stays, and
    /// blanks at the end of a line are dropped (mail servers add them on the way).
    static func quotedPrintable(_ input: UnsafeBufferPointer<UInt8>) -> [UInt8] {
        guard let source = input.baseAddress, !input.isEmpty else { return [] }
        let count = input.count
        return [UInt8](unsafeUninitializedCapacity: count) { out, written in
            guard let target = out.baseAddress else { return }
            var produced = 0
            var lineStart = 0
            while lineStart < count {
                let lineEnd = MIMEScan.index(of: 0x0A, in: input, from: lineStart, to: count) ?? count
                var end = lineEnd
                while end > lineStart, MIMEScan.isBlank(source[end - 1]) { end -= 1 }
                let isSoftBreak = end > lineStart && source[end - 1] == 0x3D
                if isSoftBreak { end -= 1 }
                var index = lineStart
                while index < end {
                    let escape = MIMEScan.index(of: 0x3D, in: input, from: index, to: end) ?? end
                    if escape > index {
                        memcpy(target + produced, source + index, escape - index)
                        produced += escape - index
                    }
                    index = escape
                    guard index < end else { break }
                    if index + 2 < end, let high = MIMEScan.hexValue(source[index + 1]), let low = MIMEScan.hexValue(source[index + 2]) {
                        target[produced] = high << 4 | low
                        index += 3
                    } else {
                        target[produced] = 0x3D
                        index += 1
                    }
                    produced += 1
                }
                if !isSoftBreak, lineEnd < count {
                    target[produced] = 0x0A
                    produced += 1
                }
                lineStart = lineEnd + 1
            }
            written = produced
        }
    }
}

/// Turns the bytes of a text into a string, whatever the sender said or forgot to say about
/// them. Nothing here ever fails: what cannot be read becomes U+FFFD or Windows-1252.
enum MIMECharset {
    private enum Kind: Equatable {
        case utf8
        case windows1252
        /// nil: the byte order is not named and has to be found out.
        case utf16(bigEndian: Bool?)
        case utf32(bigEndian: Bool?)
        case other(CFStringEncoding)
    }

    /// - Parameters:
    ///   - charset: the label from the message, if it has one.
    ///   - isHTML: lets a `<meta>` tag near the top name the charset when the message does not.
    ///   - sniffsMarks: a byte order mark at the start wins over the label, as in browsers.
    ///     Right for a body, wrong for the few bytes of an encoded word.
    static func decode(_ bytes: UnsafeBufferPointer<UInt8>, charset: String?, isHTML: Bool = false, sniffsMarks: Bool = true) -> String {
        let count = bytes.count
        guard count > 0 else { return "" }
        var kind = charset.flatMap(self.kind(named:))
        if sniffsMarks {
            if count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
                return String(decoding: MIMEScan.slice(bytes, 3..<count), as: UTF8.self)
            }
            let isUTF32: Bool
            if case .utf32 = kind { isUTF32 = true } else { isUTF32 = false }
            if !isUTF32, count >= 2, (bytes[0] == 0xFE && bytes[1] == 0xFF) || (bytes[0] == 0xFF && bytes[1] == 0xFE) {
                return utf16(bytes, bigEndian: nil)
            }
        }
        if kind == nil, isHTML, let label = metaCharset(in: bytes), let named = self.kind(named: label) {
            // The tag was readable as ASCII, so the page cannot really be UTF-16 or UTF-32.
            switch named {
            case .utf16, .utf32: kind = .utf8
            default: kind = named
            }
        }
        switch kind {
        case .utf8:
            return String(decoding: bytes, as: UTF8.self)
        case .windows1252:
            return windows1252(bytes)
        case .utf16(let bigEndian):
            // "unicode" or "utf-16" on what is plainly UTF-8 is a label some programs put on
            // everything. Real UTF-16 is full of zero bytes, or is no valid UTF-8.
            if bigEndian == nil, MIMEScan.index(of: 0, in: bytes, from: 0, to: count) == nil,
               let text = String(bytes: bytes, encoding: .utf8) {
                return text
            }
            return utf16(bytes, bigEndian: bigEndian)
        case .utf32(let bigEndian):
            return utf32(bytes, bigEndian: bigEndian)
        case .other(let encoding):
            return converted(bytes, encoding) ?? repaired(bytes, encoding)
        case nil:
            return String(bytes: bytes, encoding: .utf8) ?? windows1252(bytes)
        }
    }

    // MARK: Labels

    private static func encoding(_ value: CFStringEncodings) -> CFStringEncoding {
        CFStringEncoding(value.rawValue)
    }

    private static func kind(named label: String) -> Kind? {
        var name = label.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'")).lowercased()
        // "utf-8//TRANSLIT" is what a careless iconv call leaves behind.
        if let suffix = name.range(of: "//") { name = String(name[..<suffix.lowerBound]) }
        guard !name.isEmpty, name.utf8.count <= 64 else { return nil }
        let compact = name.filter { $0 != "-" && $0 != "_" && $0 != " " }

        // Spellings the system does not know, and the cases where browsers read a label as a
        // larger charset than it names because that is what senders really mean.
        switch compact {
        case "utf8", "xutf8", "utf8mb3", "utf8mb4", "utf8sig", "unicode11utf8", "cp65001", "65001":
            return .utf8
        case "usascii", "ascii", "us", "csascii", "646", "ansix3.41968", "ansix3.41986", "iso646us", "iso646.irv:1991", "isoir6",
             "ibm367", "cp367", "iso88591", "iso88591:1987", "latin1", "l1", "isoir100", "csisolatin1", "ibm819", "cp819",
             "windows1252", "cp1252", "win1252", "xcp1252", "xansi", "ansi", "1252":
            return .windows1252
        case "utf16", "ucs2", "iso10646ucs2":
            return .utf16(bigEndian: nil)
        case "utf16le", "ucs2le", "unicodefeff", "unicodelittle":
            return .utf16(bigEndian: false)
        case "utf16be", "ucs2be", "unicodefffe", "unicodebig":
            return .utf16(bigEndian: true)
        case "utf32", "ucs4", "iso10646ucs4":
            return .utf32(bigEndian: nil)
        case "utf32le", "ucs4le":
            return .utf32(bigEndian: false)
        case "utf32be", "ucs4be":
            return .utf32(bigEndian: true)
        case "shiftjis", "sjis", "xsjis", "mskanji", "csshiftjis", "windows31j", "cswindows31j", "cp932", "xmscp932":
            return .other(encoding(.dosJapanese))
        case "euckr", "xeuckr", "cseuckr", "ksc5601", "ksc56011987", "ksc56011989", "ksx1001", "korean", "isoir149",
             "windows949", "xwindows949", "cp949", "uhc":
            return .other(encoding(.dosKorean))
        case "gb2312", "xgb2312", "csgb2312", "gb231280", "chinese", "isoir58", "euccn", "xeuccn", "gbk", "xgbk",
             "cp936", "windows936", "ms936", "gb18030":
            return .other(encoding(.GB_18030_2000))
        case "big5", "xbig5", "xxbig5", "csbig5", "cnbig5", "big5hkscs":
            return .other(encoding(.big5_HKSCS_1999))
        case "tis620", "iso885911", "windows874", "cp874", "dos874":
            return .other(encoding(.dosThai))
        case "iso88599", "iso88599:1989", "latin5", "l5", "isoir148", "csisolatin5", "windows1254", "cp1254":
            return .other(encoding(.windowsLatin5))
        default:
            break
        }

        var candidates = [name]
        if name.hasPrefix("x-") { candidates.append(String(name.dropFirst(2))) }
        if compact.hasPrefix("win"), !compact.hasPrefix("windows"), compact.dropFirst(3).allSatisfy(\.isNumber) {
            candidates.append("windows-" + compact.dropFirst(3))
        }
        candidates.append(compact)
        for candidate in candidates {
            let found = CFStringConvertIANACharSetNameToEncoding(candidate as CFString)
            guard found != kCFStringEncodingInvalidId else { continue }
            switch found {
            case CFStringBuiltInEncodings.UTF8.rawValue:
                return .utf8
            case CFStringBuiltInEncodings.ASCII.rawValue, CFStringBuiltInEncodings.isoLatin1.rawValue,
                 CFStringBuiltInEncodings.windowsLatin1.rawValue:
                return .windows1252
            case CFStringBuiltInEncodings.UTF16.rawValue:
                return .utf16(bigEndian: nil)
            case CFStringBuiltInEncodings.UTF16BE.rawValue:
                return .utf16(bigEndian: true)
            case CFStringBuiltInEncodings.UTF16LE.rawValue:
                return .utf16(bigEndian: false)
            case CFStringBuiltInEncodings.UTF32.rawValue:
                return .utf32(bigEndian: nil)
            case CFStringBuiltInEncodings.UTF32BE.rawValue:
                return .utf32(bigEndian: true)
            case CFStringBuiltInEncodings.UTF32LE.rawValue:
                return .utf32(bigEndian: false)
            default:
                return CFStringIsEncodingAvailable(found) ? .other(found) : nil
            }
        }
        return nil
    }

    /// The charset a `<meta charset=…>` or `<meta http-equiv="Content-Type" content="…charset=…">`
    /// tag names in the first 4096 bytes.
    static func metaCharset(in bytes: UnsafeBufferPointer<UInt8>) -> String? {
        let limit = min(bytes.count, 4096)
        let head = [UInt8](unsafeUninitializedCapacity: limit) { out, written in
            for index in 0..<limit {
                let byte = bytes[index]
                out[index] = byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
            }
            written = limit
        }
        return head.withUnsafeBufferPointer { head -> String? in
            var position = 0
            while let tag = MIMEScan.index(of: Array("<meta".utf8), in: head, from: position, to: limit) {
                let tagEnd = MIMEScan.index(of: 0x3E, in: head, from: tag, to: limit) ?? limit
                position = tag + 5
                var search = position
                while let found = MIMEScan.index(of: Array("charset".utf8), in: head, from: search, to: tagEnd) {
                    var index = found + 7
                    search = index
                    while index < tagEnd, MIMEScan.isBlank(head[index]) || head[index] == 0x0A { index += 1 }
                    guard index < tagEnd, head[index] == 0x3D else { continue }
                    index += 1
                    while index < tagEnd, MIMEScan.isBlank(head[index]) || head[index] == 0x0A { index += 1 }
                    if index < tagEnd, head[index] == 0x22 || head[index] == 0x27 { index += 1 }
                    let start = index
                    while index < tagEnd, head[index] > 0x20, head[index] < 0x7F, !"\"';/>".utf8.contains(head[index]) { index += 1 }
                    if index > start { return String(decoding: MIMEScan.slice(head, start..<index), as: UTF8.self) }
                }
            }
            return nil
        }
    }

    // MARK: Decoders

    /// What Windows-1252 has where ISO-8859-1 has its second block of control codes. The five
    /// bytes it leaves undefined stay those control codes, as in browsers.
    private static let windows1252High: [UInt16] = [
        0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
        0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
    ]

    static func windows1252(_ bytes: UnsafeBufferPointer<UInt8>) -> String {
        guard let source = bytes.baseAddress, !bytes.isEmpty else { return "" }
        let count = bytes.count
        return windows1252High.withUnsafeBufferPointer { table in
            String(unsafeUninitializedCapacity: count * 3) { out in
                guard let target = out.baseAddress, let high = table.baseAddress else { return 0 }
                var produced = 0
                var index = 0
                while index < count {
                    let byte = source[index]
                    index &+= 1
                    if byte < 0x80 {
                        target[produced] = byte
                        produced &+= 1
                        continue
                    }
                    let scalar = byte < 0xA0 ? UInt32(high[Int(byte) - 0x80]) : UInt32(byte)
                    if scalar < 0x800 {
                        target[produced] = UInt8(truncatingIfNeeded: 0xC0 | (scalar >> 6))
                        target[produced &+ 1] = UInt8(truncatingIfNeeded: 0x80 | (scalar & 0x3F))
                        produced &+= 2
                    } else {
                        target[produced] = UInt8(truncatingIfNeeded: 0xE0 | (scalar >> 12))
                        target[produced &+ 1] = UInt8(truncatingIfNeeded: 0x80 | ((scalar >> 6) & 0x3F))
                        target[produced &+ 2] = UInt8(truncatingIfNeeded: 0x80 | (scalar & 0x3F))
                        produced &+= 3
                    }
                }
                return produced
            }
        }
    }

    /// A byte order mark decides; without one a named order, and failing that a look at where
    /// the zero bytes of ordinary Latin text are. Big-endian is what the standard says to assume.
    private static func utf16(_ bytes: UnsafeBufferPointer<UInt8>, bigEndian: Bool?) -> String {
        let count = bytes.count
        var start = 0
        var isBigEndian = bigEndian
        if count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            isBigEndian = true
            start = 2
        } else if count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
            isBigEndian = false
            start = 2
        }
        if isBigEndian == nil {
            var evenZeros = 0
            var oddZeros = 0
            for index in 0..<min(count, 512) where bytes[index] == 0 {
                if index % 2 == 0 { evenZeros += 1 } else { oddZeros += 1 }
            }
            isBigEndian = evenZeros >= oddZeros
        }
        let highFirst = isBigEndian ?? true
        let unitCount = (count - start) / 2
        let units = [UInt16](unsafeUninitializedCapacity: unitCount) { out, written in
            guard let source = bytes.baseAddress, let target = out.baseAddress else { return }
            var index = 0
            while index < unitCount {
                let first = UInt16(source[start &+ index &* 2])
                let second = UInt16(source[start &+ index &* 2 &+ 1])
                target[index] = highFirst ? (first << 8) | second : (second << 8) | first
                index &+= 1
            }
            written = unitCount
        }
        var text = String(decoding: units, as: UTF16.self)
        if (count - start) % 2 == 1 { text.append("\u{FFFD}") }
        return text
    }

    private static func utf32(_ bytes: UnsafeBufferPointer<UInt8>, bigEndian: Bool?) -> String {
        let count = bytes.count
        var start = 0
        var highFirst = bigEndian ?? true
        if count >= 4, bytes[0] == 0, bytes[1] == 0, bytes[2] == 0xFE, bytes[3] == 0xFF {
            highFirst = true
            start = 4
        } else if count >= 4, bytes[0] == 0xFF, bytes[1] == 0xFE, bytes[2] == 0, bytes[3] == 0 {
            highFirst = false
            start = 4
        }
        var scalars = String.UnicodeScalarView()
        var index = start
        while index + 4 <= count {
            let b0 = UInt32(bytes[index]), b1 = UInt32(bytes[index + 1]), b2 = UInt32(bytes[index + 2]), b3 = UInt32(bytes[index + 3])
            let value = highFirst ? (b0 << 24) | (b1 << 16) | (b2 << 8) | b3 : (b3 << 24) | (b2 << 16) | (b1 << 8) | b0
            scalars.append(Unicode.Scalar(value) ?? "\u{FFFD}")
            index += 4
        }
        if index < count { scalars.append("\u{FFFD}") }
        return String(scalars)
    }

    /// nil when the bytes are not valid in this encoding.
    private static func converted(_ bytes: UnsafeBufferPointer<UInt8>, _ encoding: CFStringEncoding) -> String? {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return "" }
        guard let made = CFStringCreateWithBytes(nil, base, bytes.count, encoding, false) else { return nil }
        var text = made as String
        text.makeContiguousUTF8()
        return text
    }

    /// The system converts a text whole or not at all, and one stray byte must not cost the
    /// reader the entire message. So what failed is converted again in blocks of lines, a
    /// failing block line by line, a failing line character by character, and only what still
    /// fails becomes U+FFFD. The number of attempts is capped: past it, the rest is read as
    /// Windows-1252, so that a hostile message cannot keep the app busy.
    private static func repaired(_ bytes: UnsafeBufferPointer<UInt8>, _ encoding: CFStringEncoding) -> String {
        let count = bytes.count
        var attempts = 100_000
        var result = ""
        // What each byte above ASCII is on its own; in a one-byte charset that answers everything.
        var singles = [String?](repeating: nil, count: 256)
        var isTried = [Bool](repeating: false, count: 256)

        func appendCharacters(_ range: Range<Int>) {
            var index = range.lowerBound
            while index < range.upperBound {
                if attempts <= 0 {
                    result += windows1252(MIMEScan.slice(bytes, index..<range.upperBound))
                    return
                }
                if bytes[index] < 0x80 {
                    var end = index + 1
                    while end < range.upperBound, bytes[end] < 0x80 { end += 1 }
                    result += String(decoding: MIMEScan.slice(bytes, index..<end), as: UTF8.self)
                    index = end
                    continue
                }
                var taken = 0
                let lead = Int(bytes[index])
                if !isTried[lead] {
                    isTried[lead] = true
                    attempts -= 1
                    if let single = converted(MIMEScan.slice(bytes, index..<(index + 1)), encoding), !single.isEmpty {
                        singles[lead] = single
                    }
                }
                if let single = singles[lead] {
                    result += single
                    index += 1
                    continue
                }
                for length in 2...4 where index + length <= range.upperBound {
                    attempts -= 1
                    if let text = converted(MIMEScan.slice(bytes, index..<(index + length)), encoding), !text.isEmpty {
                        result += text
                        taken = length
                        break
                    }
                }
                if taken == 0 {
                    result += "\u{FFFD}"
                    taken = 1
                }
                index += taken
            }
        }

        func appendLines(_ range: Range<Int>) {
            var lineStart = range.lowerBound
            while lineStart < range.upperBound {
                let lineEnd = (MIMEScan.index(of: 0x0A, in: bytes, from: lineStart, to: range.upperBound) ?? range.upperBound - 1) + 1
                attempts -= 1
                if attempts > 0, let text = converted(MIMEScan.slice(bytes, lineStart..<lineEnd), encoding) {
                    result += text
                } else {
                    appendCharacters(lineStart..<lineEnd)
                }
                lineStart = lineEnd
            }
        }

        var blockStart = 0
        while blockStart < count {
            if attempts <= 0 {
                result += windows1252(MIMEScan.slice(bytes, blockStart..<count))
                break
            }
            // A block ends at a line end, where no encoding is in the middle of a character.
            let wanted = min(blockStart + 4096, count)
            let blockEnd = wanted == count ? count : (MIMEScan.index(of: 0x0A, in: bytes, from: wanted, to: count) ?? count - 1) + 1
            attempts -= 1
            if let text = converted(MIMEScan.slice(bytes, blockStart..<blockEnd), encoding) {
                result += text
            } else {
                appendLines(blockStart..<blockEnd)
            }
            blockStart = blockEnd
        }
        return result
    }
}

/// Reads the text of a header: RFC 2047 encoded words, and raw bytes above ASCII that some
/// senders put there against the rules.
enum MIMEHeaderText {
    private struct Word {
        var charset: String
        var bytes: [UInt8]
        var end: Int
    }

    /// `bytes` is a header value, or a parameter of one, already unfolded.
    static func decode(_ bytes: UnsafeBufferPointer<UInt8>) -> String {
        let count = bytes.count
        let marker: [UInt8] = [0x3D, 0x3F]
        guard var position = MIMEScan.index(of: marker, in: bytes, from: 0, to: count) else { return plain(bytes, 0..<count) }

        var result = ""
        var textStart = 0
        // Neighbouring words in one charset are joined as bytes before they are read as text:
        // senders split a word wherever the line is full, even in the middle of a character.
        var run: (charset: String, bytes: [UInt8])?

        func endRun() {
            guard let finished = run else { return }
            result += finished.bytes.withUnsafeBufferPointer { MIMECharset.decode($0, charset: finished.charset, sniffsMarks: false) }
            run = nil
        }

        while true {
            if let word = word(in: bytes, at: position) {
                // White space between two encoded words only separates them; it is not text.
                let gap = textStart..<position
                let separatesWords = run != nil && !gap.contains { !MIMEScan.isBlank(bytes[$0]) && bytes[$0] != 0x0A }
                if !separatesWords {
                    endRun()
                    result += plain(bytes, gap)
                }
                if run?.charset == word.charset {
                    run?.bytes.append(contentsOf: word.bytes)
                } else {
                    endRun()
                    run = (word.charset, word.bytes)
                }
                textStart = word.end
                guard let next = MIMEScan.index(of: marker, in: bytes, from: word.end, to: count) else { break }
                position = next
            } else {
                guard let next = MIMEScan.index(of: marker, in: bytes, from: position + 1, to: count) else { break }
                position = next
            }
        }
        endRun()
        result += plain(bytes, textStart..<count)
        return result
    }

    /// Text outside encoded words: UTF-8 when it is valid UTF-8, else Windows-1252.
    private static func plain(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> String {
        guard !range.isEmpty else { return "" }
        return MIMECharset.decode(MIMEScan.slice(bytes, range), charset: nil, sniffsMarks: false)
    }

    /// The encoded word that starts at `start` ("=?charset?Q?text?="), or nil when what stands
    /// there is not a well-formed one. A malformed word is left in the header as it is.
    private static func word(in bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> Word? {
        let count = bytes.count
        var index = start + 2
        let charsetStart = index
        while index < count, bytes[index] != 0x3F {
            guard bytes[index] > 0x20, bytes[index] < 0x7F, index - charsetStart < 64 else { return nil }
            index += 1
        }
        guard index > charsetStart, index + 2 < count, bytes[index + 2] == 0x3F else { return nil }
        var charset = String(decoding: MIMEScan.slice(bytes, charsetStart..<index), as: UTF8.self).lowercased()
        // "=?utf-8*en?…": a language tag after the charset says nothing about the bytes.
        if let star = charset.firstIndex(of: "*") { charset = String(charset[..<star]) }
        let kind = bytes[index + 1] | 0x20
        let textStart = index + 3
        guard let textEnd = MIMEScan.index(of: 0x3F, in: bytes, from: textStart, to: count),
              textEnd + 1 < count, bytes[textEnd + 1] == 0x3D else { return nil }
        let text = MIMEScan.slice(bytes, textStart..<textEnd)

        var decoded: [UInt8]
        switch kind {
        case 0x62:
            // Anything outside the alphabet means this is not base64 at all.
            let isBase64 = text.allSatisfy { byte in
                (byte >= 0x30 && byte <= 0x39) || (byte | 0x20 >= 0x61 && byte | 0x20 <= 0x7A)
                    || byte == 0x2B || byte == 0x2F || byte == 0x3D || byte == 0x20 || byte == 0x09
            }
            guard isBase64 else { return nil }
            decoded = MIMETransfer.base64(text)
        case 0x71:
            decoded = []
            decoded.reserveCapacity(text.count)
            var at = 0
            while at < text.count {
                let byte = text[at]
                if byte == 0x5F {
                    decoded.append(0x20)
                } else if byte == 0x3D, at + 2 < text.count, let high = MIMEScan.hexValue(text[at + 1]), let low = MIMEScan.hexValue(text[at + 2]) {
                    decoded.append(high << 4 | low)
                    at += 2
                } else {
                    decoded.append(byte)
                }
                at += 1
            }
        default:
            return nil
        }
        return Word(charset: charset, bytes: decoded, end: textEnd + 2)
    }
}

/// A header made of a value and parameters, such as
/// `Content-Type: text/plain; charset=utf-8` or `Content-Disposition: attachment; filename="a.pdf"`.
struct MIMEHeaderValue {
    private struct Parameter {
        var bytes: [UInt8]
        /// The charset an RFC 2231 value names for itself.
        var charset: String?
        var isExtended = false
    }

    /// What stands before the first semicolon, lowercased: "text/html", "attachment".
    private(set) var value = ""
    private var parameters: [String: Parameter] = [:]

    /// A header can be megabytes of parameters; nobody needs more than the first few.
    private static let parameterLimit = 200

    init() {}

    /// `bytes` is the header's value, unfolded.
    init(_ bytes: UnsafeBufferPointer<UInt8>) {
        let count = bytes.count
        var index = 0
        while index < count, MIMEScan.isBlank(bytes[index]) { index += 1 }
        let valueStart = index
        while index < count, !MIMEScan.isBlank(bytes[index]), bytes[index] != 0x3B, bytes[index] != 0x28 { index += 1 }
        value = String(decoding: MIMEScan.slice(bytes, valueStart..<index), as: UTF8.self).lowercased()
        index = MIMEScan.index(of: 0x3B, in: bytes, from: index, to: count) ?? count

        var pieces: [String: [(index: Int, isEncoded: Bool, bytes: [UInt8])]] = [:]
        var seen = 0
        while index < count, seen < Self.parameterLimit {
            index += 1
            let nameStart = index
            while index < count, bytes[index] != 0x3D, bytes[index] != 0x3B { index += 1 }
            guard index < count, bytes[index] == 0x3D else { continue }
            let name = String(decoding: MIMEScan.slice(bytes, MIMEScan.trimmed(nameStart..<index, in: bytes)), as: UTF8.self).lowercased()
            index += 1
            while index < count, MIMEScan.isBlank(bytes[index]) { index += 1 }

            var content: [UInt8] = []
            if index < count, bytes[index] == 0x22 {
                index += 1
                while index < count, bytes[index] != 0x22 {
                    // Only \" and \\ are taken as escapes: Windows senders put whole paths with
                    // single backslashes between the quotes.
                    if bytes[index] == 0x5C, index + 1 < count, bytes[index + 1] == 0x22 || bytes[index + 1] == 0x5C { index += 1 }
                    content.append(bytes[index])
                    index += 1
                }
                index = MIMEScan.index(of: 0x3B, in: bytes, from: min(index + 1, count), to: count) ?? count
            } else {
                let end = MIMEScan.index(of: 0x3B, in: bytes, from: index, to: count) ?? count
                content = Array(MIMEScan.slice(bytes, MIMEScan.trimmed(index..<end, in: bytes)))
                index = end
            }
            seen += 1

            // RFC 2231: name*=charset'language'%XX…, and long values cut into name*0, name*1*, ….
            if let star = name.firstIndex(of: "*") {
                let base = String(name[..<star])
                var rest = name[name.index(after: star)...]
                let isEncoded = rest.isEmpty || rest.hasSuffix("*")
                if rest.hasSuffix("*") { rest = rest.dropLast() }
                if let number = rest.isEmpty ? 0 : Int(rest), number >= 0 {
                    pieces[base, default: []].append((number, isEncoded, content))
                    continue
                }
            }
            if parameters[name] == nil { parameters[name] = Parameter(bytes: content) }
        }

        // What RFC 2231 spells out wins over a plain parameter of the same name, which senders
        // add next to it for old readers.
        for (name, list) in pieces {
            var joined = Parameter(bytes: [])
            for (position, piece) in list.sorted(by: { $0.index < $1.index }).enumerated() {
                guard piece.isEncoded else {
                    joined.bytes.append(contentsOf: piece.bytes)
                    continue
                }
                joined.isExtended = true
                var content = piece.bytes[...]
                if position == 0, let first = content.firstIndex(of: 0x27),
                   let second = content[(first + 1)...].firstIndex(of: 0x27) {
                    joined.charset = String(decoding: content[..<first], as: UTF8.self)
                    content = content[(second + 1)...]
                }
                var at = content.startIndex
                while at < content.endIndex {
                    if content[at] == 0x25, at + 2 < content.endIndex,
                       let high = MIMEScan.hexValue(content[at + 1]), let low = MIMEScan.hexValue(content[at + 2]) {
                        joined.bytes.append(high << 4 | low)
                        at += 3
                    } else {
                        joined.bytes.append(content[at])
                        at += 1
                    }
                }
            }
            parameters[name] = joined
        }
    }

    /// The parameter's bytes as the sender wrote them, for what must match the body byte for
    /// byte: the boundary.
    func bytes(_ name: String) -> [UInt8]? {
        parameters[name]?.bytes
    }

    /// The parameter as text. Encoded words are decoded here too: the standard forbids them in
    /// parameters, and half the world's mail programs write file names that way.
    func text(_ name: String) -> String? {
        guard let parameter = parameters[name] else { return nil }
        return parameter.bytes.withUnsafeBufferPointer { bytes in
            parameter.isExtended
                ? MIMECharset.decode(bytes, charset: parameter.charset, sniffsMarks: false)
                : MIMEHeaderText.decode(bytes)
        }
    }

    /// A parameter that is a keyword, such as format=flowed: trimmed and lowercased.
    func keyword(_ name: String) -> String? {
        text(name)?.trimmingCharacters(in: .whitespaces).lowercased()
    }
}

/// Text sent as format=flowed (RFC 3676): lines broken for old terminals that the reader is
/// meant to join again.
enum MIMEFlowed {
    /// - Parameter delSp: the sender said the space that marks a soft break is not part of the text.
    static func unflow(_ text: String, delSp: Bool) -> String {
        let input = Array(text.utf8)
        let count = input.count
        guard count > 0 else { return "" }
        let output = input.withUnsafeBufferPointer { source in
            // A line can gain one space after its quote marks, so twice the size always fits.
            [UInt8](unsafeUninitializedCapacity: count * 2 + 2) { out, written in
                guard let target = out.baseAddress else { return }
                var produced = 0
                var isFirst = true
                var openDepth: Int?
                var lineStart = 0
                while lineStart < count {
                    let lineEnd = MIMEScan.index(of: 0x0A, in: source, from: lineStart, to: count) ?? count
                    var start = lineStart
                    while start < lineEnd, source[start] == 0x3E { start += 1 }
                    let depth = start - lineStart
                    // One space after the quote marks only protects what follows it.
                    if start < lineEnd, source[start] == 0x20 { start += 1 }
                    let length = lineEnd - start
                    // "-- " opens the signature and never flows into the next line.
                    let isSeparator = length == 3 && source[start] == 0x2D && source[start + 1] == 0x2D && source[start + 2] == 0x20
                    let isFlowed = !isSeparator && length > 0 && source[lineEnd - 1] == 0x20
                    // An empty line always stands alone, even after a line that ends in a space:
                    // people type that space before a paragraph break all the time.
                    if openDepth != depth || isSeparator || length == 0 {
                        if !isFirst {
                            target[produced] = 0x0A
                            produced += 1
                        }
                        isFirst = false
                        if depth > 0 {
                            memset(target + produced, 0x3E, depth)
                            target[produced + depth] = 0x20
                            produced += depth + 1
                        }
                    }
                    let kept = isFlowed && delSp ? length - 1 : length
                    if kept > 0, let from = source.baseAddress {
                        memcpy(target + produced, from + start, kept)
                        produced += kept
                    }
                    openDepth = isFlowed ? depth : nil
                    lineStart = lineEnd + 1
                }
                if source[count - 1] == 0x0A {
                    target[produced] = 0x0A
                    produced += 1
                }
                written = produced
            }
        }
        return String(decoding: output, as: UTF8.self)
    }
}
