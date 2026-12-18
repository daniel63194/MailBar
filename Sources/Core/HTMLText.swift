import Foundation

/// Turns the HTML of a message into text: for the quote under a reply, for "show as plain
/// text", for the previews in the list and for finding verification codes.
///
/// It reads the HTML once, front to back, the way a browser does (so what it leaves out is what
/// a browser would not show either), and never looks back: the time it takes grows with the
/// length of the message and with nothing else, whatever the message holds.
enum HTMLText {
    /// The readable text of an HTML message body: what a person would see, without markup.
    static func plainText(from html: String) -> String {
        let source = Array(html.utf8)
        var reader = Reader(source: source, zeroFontHides: true)
        let text = reader.run()
        guard text.isEmpty, reader.droppedForFontSize else { return text }
        // Everything stood in elements with a font size of zero. Newsletter layouts set that
        // on their tables to close gaps and give the real size in a style sheet, which is not
        // read here; a message with no text at all helps nobody, so the rule is dropped.
        var again = Reader(source: source, zeroFontHides: false)
        return again.run()
    }
}

// MARK: - Elements

extension HTMLText {
    /// What an element does to the text.
    private enum Kind: UInt8 {
        /// Nothing by itself: span, b, font, and every element that is not known.
        case other
        /// Starts on a new line.
        case block
        /// Has an empty line above and below.
        case paragraph
        case lineBreak
        case rule
        case item
        case list
        case cell
        case row
        case table
        /// tbody, caption and the like: only matter for what a closing tag closes.
        case tablePart
        case quote
        case pre
        case link
        case image
        /// Its content is not markup and never shown: script, style.
        case raw
        /// Its content is markup that is never shown: head, svg.
        case dropped
        /// Has no content and shows nothing: meta, input.
        case void
        /// html and body.
        case root
    }

    private struct Tag {
        var id: Int
        var kind: Kind
    }

    /// The numbers of the elements the reader asks for by name; they are the first in `tags`.
    private enum Slot {
        static let p = 0
        static let li = 1
        static let ul = 2
        static let ol = 3
        static let td = 4
        static let th = 5
        static let tr = 6
        static let table = 7
        static let caption = 8
        static let a = 9
        static let head = 10
    }

    private static let tags: [String: Tag] = {
        var table: [String: Tag] = [:]
        func add(_ kind: Kind, _ names: String) {
            for name in names.split(separator: " ") where table[String(name)] == nil {
                table[String(name)] = Tag(id: table.count, kind: kind)
            }
        }
        // The order of these eleven is the order of Slot.
        add(.paragraph, "p")
        add(.item, "li")
        add(.list, "ul ol")
        add(.cell, "td th")
        add(.row, "tr")
        add(.table, "table")
        add(.tablePart, "caption")
        add(.link, "a")
        add(.dropped, "head")

        add(.paragraph, "h1 h2 h3 h4 h5 h6")
        add(.block, "div section article header footer address figure figcaption dl dt dd form")
        add(.block, "main nav aside center fieldset legend details summary hgroup menu dir")
        add(.tablePart, "tbody thead tfoot colgroup")
        add(.quote, "blockquote")
        add(.pre, "pre")
        add(.lineBreak, "br")
        add(.rule, "hr")
        add(.image, "img")
        add(.raw, "script style title noscript iframe noembed noframes")
        add(.dropped, "template svg math object")
        add(.void, "meta link base input area col embed source track wbr param basefont bgsound frame keygen")
        add(.root, "html body")
        return table
    }()

    /// An element that has been opened and not closed yet.
    private struct Open {
        var id: Int
        var kind: Kind
        /// True when the element and everything in it is left out.
        var hides: Bool
        /// Whether text had a font size of zero outside this element.
        var zeroFontBefore: Bool
        /// True when the element changed the line structure when it began, and so must
        /// change it back when it ends.
        var applied: Bool
    }

    /// The link being read: how much text there was when it began, and the description of the
    /// first picture in it, which stands in for a link that has no text of its own.
    private struct Link {
        var start: Int
        var alt: Range<Int>?
    }

    private struct Attributes {
        var isHidden = false
        var isSelfClosing = false
        var style: Range<Int>?
        var alt: Range<Int>?
        var className: Range<Int>?
    }

    /// What an inline style says about whether an element can be seen.
    private struct Style {
        enum Font { case same, zero, visible }
        var hides = false
        var font = Font.same
        /// True when the style takes away the space above and below a paragraph.
        var isTight = false
        /// True when the style asks for space above or below.
        var hasSpace = false
    }
}

// MARK: - Reading

extension HTMLText {
    private struct Reader {
        let source: [UInt8]
        /// Whether text with a font size of zero is left out.
        let zeroFontHides: Bool
        /// True when text was left out because of its font size.
        private(set) var droppedForFontSize = false

        private var out = Output()
        private var stack: [Open] = []
        /// For every element number, where in the stack the open elements of that kind are.
        /// This is what lets a closing tag find its element without searching the stack.
        private var openAt: [[Int]]
        /// The numbers given to element names that are not in `tags`.
        private var otherIDs: [String: Int] = [:]
        /// How many of the open elements hide their content.
        private var hidden = 0
        private var zeroFont = false
        private var link: Link?
        /// True once a search for the end of a CDATA section has failed, so that it is not
        /// repeated for every further section.
        private var noSectionEnd = false

        init(source: [UInt8], zeroFontHides: Bool) {
            self.source = source
            self.zeroFontHides = zeroFontHides
            openAt = Array(repeating: [], count: HTMLText.tags.count)
        }

        mutating func run() -> String {
            let count = source.count
            var index = 0
            var textStart = 0
            while index < count {
                guard source[index] == Byte.less else {
                    index += 1
                    continue
                }
                let next = index + 1 < count ? source[index + 1] : 0
                // "<" is markup before a letter, "!", "?" or "/"; anywhere else it is a
                // character like any other ("a < b").
                guard Byte.isLetter(next) || next == Byte.bang || next == Byte.question
                        || (next == Byte.slash && index + 2 < count) else {
                    index += 1
                    continue
                }
                text(textStart..<index)
                if Byte.isLetter(next) {
                    index = startTag(at: index)
                } else if next == Byte.slash {
                    if Byte.isLetter(source[index + 2]) {
                        index = endTag(at: index)
                    } else if source[index + 2] == Byte.greater {
                        index += 3
                    } else {
                        index = after(Byte.greater, from: index + 2)
                    }
                } else if next == Byte.bang {
                    index = declaration(at: index)
                } else {
                    index = after(Byte.greater, from: index + 2)
                }
                textStart = index
            }
            text(textStart..<count)
            close(downTo: 0)
            return out.text()
        }

        // MARK: Finding things

        private func find(_ byte: UInt8, from start: Int) -> Int? {
            var index = start
            while index < source.count {
                if source[index] == byte { return index }
                index += 1
            }
            return nil
        }

        /// The place after the next `byte`, or the end of the message when there is none.
        private func after(_ byte: UInt8, from start: Int) -> Int {
            if let found = find(byte, from: start) { return found + 1 }
            return source.count
        }

        private func has(_ word: [UInt8], at start: Int, ignoringCase: Bool = false) -> Bool {
            guard start + word.count <= source.count else { return false }
            for offset in word.indices {
                let byte = ignoringCase ? Byte.lowercased(source[start + offset]) : source[start + offset]
                if byte != word[offset] { return false }
            }
            return true
        }

        private func isName(_ range: Range<Int>, _ word: [UInt8]) -> Bool {
            range.count == word.count && has(word, at: range.lowerBound, ignoringCase: true)
        }

        /// The element name that starts at `start`, in small letters, and where it ends.
        private func name(from start: Int) -> (name: String, end: Int) {
            var end = start
            while end < source.count, !Byte.isSpace(source[end]), source[end] != Byte.slash, source[end] != Byte.greater {
                end += 1
            }
            let length = end - start
            let name = String(unsafeUninitializedCapacity: length) { buffer in
                for offset in 0..<length {
                    buffer[offset] = Byte.lowercased(source[start + offset])
                }
                return length
            }
            return (name, end)
        }

        private func knownTag(named name: String) -> Tag? {
            if let tag = HTMLText.tags[name] { return tag }
            if let id = otherIDs[name] { return Tag(id: id, kind: .other) }
            return nil
        }

        private mutating func tag(named name: String) -> Tag {
            if let tag = knownTag(named: name) { return tag }
            let id = openAt.count
            openAt.append([])
            otherIDs[name] = id
            return Tag(id: id, kind: .other)
        }

        /// Where in the stack the innermost open element with this number is; -1 for none.
        private func last(_ id: Int) -> Int {
            openAt[id].last ?? -1
        }

        /// The innermost open table cell, table or caption. A closing tag does not reach
        /// through it: "</div>" inside a cell does not close a div around the table.
        private var boundary: Int {
            max(max(last(Slot.td), last(Slot.th)), max(last(Slot.table), last(Slot.caption)))
        }

        // MARK: Markup

        /// Comments, the doctype and CDATA sections: none of them is shown.
        private mutating func declaration(at index: Int) -> Int {
            let count = source.count
            let start = index + 2
            if has(Word.dashes, at: start) {
                var end = start + 2
                // "<!-->" and "<!--->" are whole comments.
                if end < count, source[end] == Byte.greater { return end + 1 }
                if end + 1 < count, source[end] == Byte.dash, source[end + 1] == Byte.greater { return end + 2 }
                while end + 2 < count {
                    if source[end] == Byte.dash, source[end + 1] == Byte.dash, source[end + 2] == Byte.greater {
                        return end + 3
                    }
                    end += 1
                }
                // A comment that never ends hides the rest, as it does in a browser.
                return count
            }
            if has(Word.cdata, at: start), !noSectionEnd {
                var end = start + Word.cdata.count
                while end + 2 < count {
                    if source[end] == Byte.bracket, source[end + 1] == Byte.bracket, source[end + 2] == Byte.greater {
                        return end + 3
                    }
                    end += 1
                }
                noSectionEnd = true
            }
            return after(Byte.greater, from: start)
        }

        /// Reads the attributes of a start tag. Nil when the tag never ends.
        private func attributes(from start: Int) -> (attributes: Attributes, end: Int)? {
            let count = source.count
            var result = Attributes()
            var index = start
            while true {
                var slash = false
                while index < count, Byte.isSpace(source[index]) || source[index] == Byte.slash {
                    slash = source[index] == Byte.slash
                    index += 1
                }
                guard index < count else { return nil }
                if source[index] == Byte.greater {
                    result.isSelfClosing = slash
                    return (result, index + 1)
                }
                let nameStart = index
                index += 1
                while index < count, !Byte.isSpace(source[index]), source[index] != Byte.slash,
                      source[index] != Byte.greater, source[index] != Byte.equals {
                    index += 1
                }
                let name = nameStart..<index
                while index < count, Byte.isSpace(source[index]) { index += 1 }
                var value = index..<index
                if index < count, source[index] == Byte.equals {
                    index += 1
                    while index < count, Byte.isSpace(source[index]) { index += 1 }
                    guard index < count else { return nil }
                    let quote = source[index]
                    if quote == Byte.doubleQuote || quote == Byte.singleQuote {
                        // Whatever stands between the quotes is the value, a ">" included.
                        guard let close = find(quote, from: index + 1) else { return nil }
                        value = (index + 1)..<close
                        index = close + 1
                    } else {
                        let valueStart = index
                        while index < count, !Byte.isSpace(source[index]), source[index] != Byte.greater { index += 1 }
                        value = valueStart..<index
                    }
                }
                if isName(name, Word.hidden) {
                    result.isHidden = true
                } else if isName(name, Word.style) {
                    if result.style == nil { result.style = value }
                } else if isName(name, Word.alt) {
                    if result.alt == nil { result.alt = value }
                } else if isName(name, Word.className) {
                    if result.className == nil { result.className = value }
                }
            }
        }

        private mutating func startTag(at index: Int) -> Int {
            let (name, nameEnd) = self.name(from: index + 1)
            // A tag that is still open where the message ends shows nothing of itself.
            guard let (attributes, end) = attributes(from: nameEnd) else { return source.count }
            let tag = self.tag(named: name)
            let isKnown = tag.id < HTMLText.tags.count

            // What a browser closes on its own when this element begins.
            if tag.kind != .void, tag.kind != .raw, name != "template", let head = openAt[Slot.head].last {
                // Anything that cannot be in the head ends it, "</head>" or not.
                close(downTo: head)
            }
            switch tag.kind {
            case .item:
                let item = last(Slot.li)
                if item >= 0, item > max(last(Slot.ul), last(Slot.ol)) { close(downTo: item) }
            case .cell:
                let cell = max(last(Slot.td), last(Slot.th))
                if cell >= 0, cell > last(Slot.table) { close(downTo: cell) }
            case .row:
                let row = last(Slot.tr)
                if row >= 0, row > last(Slot.table) { close(downTo: row) }
            case .link:
                if let link = openAt[Slot.a].last { close(downTo: link) }
            default:
                break
            }
            switch tag.kind {
            case .block, .paragraph, .rule, .item, .list, .table, .quote, .pre:
                let paragraph = last(Slot.p)
                if paragraph >= 0, paragraph > boundary { close(downTo: paragraph) }
            default:
                break
            }

            let isVisible = hidden == 0
            switch tag.kind {
            case .void:
                return end
            case .lineBreak:
                if isVisible { out.breakLine() }
                return end
            case .rule:
                if isVisible { out.endLine() }
                return end
            case .raw:
                return afterRawText(of: name, from: end)
            default:
                break
            }

            let style = attributes.style.map { self.style($0) } ?? Style()
            let hides = tag.kind == .dropped || attributes.isHidden || style.hides
            if tag.kind == .image {
                // A picture gives nothing, except its description to a link without text.
                if isVisible, !hides, var current = link, current.alt == nil,
                   let alt = attributes.alt, !alt.isEmpty {
                    current.alt = alt
                    link = current
                }
                return end
            }
            // "<o:p/>" and "<svg/>" are whole elements; "<div/>" is not, in HTML.
            if attributes.isSelfClosing, !isKnown || name == "svg" || name == "math" { return end }

            var entry = Open(id: tag.id, kind: tag.kind, hides: hides, zeroFontBefore: zeroFont, applied: false)
            if tag.id == Slot.p, style.isTight || (isOfficeClass(attributes.className) && !style.hasSpace) {
                // Outlook writes every line as a paragraph, and its style sheet takes the
                // space around them away. Such a paragraph is a line.
                entry.kind = .block
            }
            if isVisible, !hides {
                entry.applied = true
                begin(entry.kind)
            }
            if hides { hidden += 1 }
            switch style.font {
            case .zero: zeroFont = true
            case .visible: zeroFont = false
            case .same: break
            }
            openAt[tag.id].append(stack.count)
            stack.append(entry)
            return end
        }

        private mutating func endTag(at index: Int) -> Int {
            let (name, nameEnd) = self.name(from: index + 2)
            guard let close = find(Byte.greater, from: nameEnd) else { return source.count }
            let end = close + 1
            guard let tag = knownTag(named: name) else { return end }
            switch tag.kind {
            case .lineBreak:
                // Browsers read "</br>" as "<br>".
                if hidden == 0 { out.breakLine() }
                return end
            case .root, .void, .rule, .image, .raw:
                // "</body>" does not end the body: what follows it is still shown.
                return end
            default:
                break
            }
            guard let position = openAt[tag.id].last else {
                // "</p>" without a "<p>" is an empty paragraph.
                if tag.id == Slot.p, hidden == 0 { out.paragraph() }
                return end
            }
            switch tag.kind {
            case .table:
                break
            case .row, .cell, .tablePart:
                if position < last(Slot.table) { return end }
            default:
                if position < boundary { return end }
            }
            self.close(downTo: position)
            return end
        }

        /// Skips the content of a script, a style sheet and the like: up to its closing tag,
        /// whatever stands in between.
        private func afterRawText(of name: String, from start: Int) -> Int {
            let wanted = Array(name.utf8)
            let count = source.count
            var index = start
            while index + 1 < count {
                if source[index] == Byte.less, source[index + 1] == Byte.slash, has(wanted, at: index + 2, ignoringCase: true) {
                    let end = index + 2 + wanted.count
                    if end >= count || Byte.isSpace(source[end]) || source[end] == Byte.slash || source[end] == Byte.greater {
                        return after(Byte.greater, from: end)
                    }
                }
                index += 1
            }
            return count
        }

        private mutating func begin(_ kind: Kind) {
            switch kind {
            case .block, .list, .row, .table, .tablePart, .root:
                out.endLine()
            case .paragraph:
                out.paragraph()
            case .item:
                out.endLine()
                out.bullet = true
            case .cell:
                out.cell()
            case .quote:
                out.endLine()
                out.depth += 1
            case .pre:
                out.endLine()
                out.beginPre()
            case .link:
                link = Link(start: out.visibleCount, alt: nil)
            default:
                break
            }
        }

        private mutating func finish(_ kind: Kind) {
            switch kind {
            case .block, .row, .table, .tablePart, .root:
                out.endLine()
            case .list, .item:
                out.endLine()
                out.bullet = false
            case .paragraph:
                out.paragraph()
            case .cell:
                out.cell()
            case .quote:
                out.endLine()
                out.depth -= 1
            case .pre:
                out.endLine()
                out.endPre()
            case .link:
                if let current = link, current.start == out.visibleCount, let alt = current.alt {
                    append(alt, inAttribute: true)
                }
                link = nil
            default:
                break
            }
        }

        /// Closes the open elements from the innermost down to the one at `position`.
        private mutating func close(downTo position: Int) {
            while stack.count > max(position, 0), let entry = stack.popLast() {
                _ = openAt[entry.id].popLast()
                if entry.hides { hidden -= 1 }
                zeroFont = entry.zeroFontBefore
                if entry.applied { finish(entry.kind) }
            }
        }

        // MARK: Styles

        /// True for the classes Word gives its paragraphs: MsoNormal, MsoListParagraph, …
        private func isOfficeClass(_ range: Range<Int>?) -> Bool {
            guard let range else { return false }
            var start = range.lowerBound
            while start < range.upperBound, Byte.isSpace(source[start]) { start += 1 }
            return start + Word.office.count <= range.upperBound && has(Word.office, at: start, ignoringCase: true)
        }

        private func style(_ range: Range<Int>) -> Style {
            var result = Style()
            guard range.count >= 6 else { return result }
            // The value in small letters, with its character references resolved.
            var text: [UInt8] = []
            text.reserveCapacity(range.count)
            var index = range.lowerBound
            while index < range.upperBound {
                let byte = source[index]
                if byte == Byte.ampersand, let (scalar, end) = Entities.read(source, at: index, limit: range.upperBound, inAttribute: true) {
                    text.append(scalar < 0x80 ? Byte.lowercased(UInt8(scalar)) : Byte.question)
                    index = end
                } else {
                    text.append(Byte.lowercased(byte))
                    index += 1
                }
            }

            var hidesBy: [String: Bool] = [:]
            // Nil as long as the style says nothing about that side.
            var marginTop: Bool?
            var marginBottom: Bool?
            for declaration in text.split(separator: Byte.semicolon) {
                guard let colon = declaration.firstIndex(of: Byte.colon) else { continue }
                let property = String(decoding: declaration[..<colon], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                var value = String(decoding: declaration[(colon + 1)...], as: UTF8.self)
                if let important = value.firstIndex(of: "!") { value = String(value[..<important]) }
                value = value.trimmingCharacters(in: .whitespacesAndNewlines)
                switch property {
                case "display":
                    hidesBy[property] = value == "none"
                case "visibility":
                    hidesBy[property] = value == "hidden" || value == "collapse"
                case "mso-hide":
                    hidesBy[property] = value == "all"
                case "max-height", "opacity":
                    hidesBy[property] = Self.isZero(value)
                case "font-size":
                    if Self.isZero(value) {
                        result.font = .zero
                    } else if Self.isOwnSize(value) {
                        result.font = .visible
                    }
                case "margin":
                    let sides = value.split(separator: " ")
                    guard let top = sides.first else { continue }
                    let topIsZero = Self.isZero(String(top))
                    marginTop = topIsZero
                    marginBottom = sides.count >= 3 ? Self.isZero(String(sides[2])) : topIsZero
                case "margin-top":
                    marginTop = Self.isZero(value)
                case "margin-bottom":
                    marginBottom = Self.isZero(value)
                default:
                    continue
                }
            }
            result.hides = hidesBy.values.contains(true)
            result.isTight = marginTop == true && marginBottom == true
            result.hasSpace = marginTop == false || marginBottom == false
            return result
        }

        /// True for "0", "0px", "0.0em", ".0pt": a length or number that is nothing.
        private static func isZero(_ value: String) -> Bool {
            var digits = 0
            var rest = Substring(value)
            if let sign = rest.first, sign == "+" || sign == "-" { rest = rest.dropFirst() }
            while let character = rest.first, character.isASCII, character.isNumber || character == "." {
                if character != ".", character != "0" { return false }
                if character == "0" { digits += 1 }
                rest = rest.dropFirst()
            }
            return digits > 0 && rest.allSatisfy { $0.isLetter || $0 == "%" }
        }

        /// True for a font size that does not depend on the size around it, so that text in
        /// an element with it can be read even inside an element whose font size is zero.
        private static func isOwnSize(_ value: String) -> Bool {
            if ["xx-small", "x-small", "small", "medium", "large", "x-large", "xx-large", "xxx-large", "initial"].contains(value) {
                return true
            }
            guard let first = value.first, first.isASCII, first.isNumber || first == "." else { return false }
            let unit = value.drop { $0.isNumber || $0 == "." }
            return !["em", "%", "ex", "ch", "lh"].contains(String(unit))
        }

        // MARK: Text

        private mutating func text(_ range: Range<Int>) {
            guard !range.isEmpty, hidden == 0 else { return }
            if zeroFont, zeroFontHides {
                if !droppedForFontSize {
                    droppedForFontSize = source[range].contains { $0 > 0x20 }
                }
                return
            }
            append(range, inAttribute: false)
        }

        /// Hands the text in `range` to the output, character by character.
        private mutating func append(_ range: Range<Int>, inAttribute: Bool) {
            var index = range.lowerBound
            let limit = range.upperBound
            while index < limit {
                let byte = source[index]
                if byte == Byte.ampersand {
                    if let (scalar, end) = Entities.read(source, at: index, limit: limit, inAttribute: inAttribute) {
                        out.put(scalar)
                        index = end
                    } else {
                        // Not a character reference: it stays as it is written.
                        out.put(UInt32(byte))
                        index += 1
                    }
                } else if byte < 0x80 {
                    out.put(UInt32(byte))
                    index += 1
                } else {
                    let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
                    guard length > 1, index + length <= limit else {
                        out.put(0xFFFD)
                        index += 1
                        continue
                    }
                    var scalar = UInt32(byte) & (0xFF >> UInt32(length + 1))
                    for offset in 1..<length {
                        scalar = scalar << 6 | UInt32(source[index + offset] & 0x3F)
                    }
                    out.put(scalar)
                    index += length
                }
            }
        }
    }
}

// MARK: - Writing

extension HTMLText {
    private struct Line {
        var start: Int
        var end: Int
        /// How many quotes the line stands in.
        var depth: Int
        var isPreformatted: Bool

        var isEmpty: Bool { start == end }
    }

    /// Collects the text line by line and takes care of the white space.
    private struct Output {
        /// Quote marks are not written beyond this depth. It keeps the result from growing
        /// with the square of the input when quotes are nested thousands deep.
        private static let deepestQuote = 30

        /// The text of all lines, one after the other; `lines` says where each begins and ends.
        private var buffer: [UInt8] = []
        private var lines: [Line] = []
        private var lineStart = 0
        /// How many quotes are open.
        var depth = 0
        /// True when the next text begins a list item.
        var bullet = false
        /// How many characters that can be seen have been written.
        private(set) var visibleCount = 0

        private var preformatted = 0
        private var pendingSpace = false
        /// True when the line holds a non-breaking space: such a line is kept even when it
        /// holds nothing else, which is how many programs write an empty line.
        private var keepsLine = false
        /// True right after a character that a joiner can follow: one that can be seen and is
        /// not a plain ASCII one.
        private var canJoin = false
        /// A zero-width joiner or non-joiner waiting for the character it joins to the last.
        private var joiner: UInt32 = 0
        /// The line break right after "<pre>" is not part of the text.
        private var skipsLineEnd = false
        private var afterReturn = false

        mutating func put(_ scalar: UInt32) {
            if scalar > 0x20, scalar < 0x7F {
                write(scalar)
                return
            }
            if preformatted > 0, putPreformatted(scalar) { return }
            switch scalar {
            case 0x09...0x0D, 0x20, 0x85, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
                space()
            case 0xA0:
                space()
                keepsLine = true
            case 0x200C, 0x200D:
                // Between two characters of a script that uses them, or two parts of an emoji,
                // these shape what is drawn. Anywhere else (next to a space, in a row, between
                // digits or Latin letters, where they only keep a number from being found)
                // they are padding.
                joiner = canJoin ? scalar : 0
                canJoin = false
            case 0x00...0x1F, 0x7F...0x9F, 0xAD, 0x034F, 0x200B, 0x2060, 0xFEFF:
                // Control characters and the invisible ones newsletters pad with.
                canJoin = false
                joiner = 0
            default:
                write(scalar)
            }
        }

        /// Inside pre, spaces and line breaks are kept. False when the character is none.
        private mutating func putPreformatted(_ scalar: UInt32) -> Bool {
            switch scalar {
            case 0x0D:
                if skipsLineEnd { skipsLineEnd = false } else { finishLine(always: true) }
                afterReturn = true
                return true
            case 0x0A:
                if afterReturn {
                    afterReturn = false
                } else if skipsLineEnd {
                    skipsLineEnd = false
                } else {
                    finishLine(always: true)
                }
                return true
            case 0x09:
                buffer.append(0x09)
            case 0x0B, 0x0C, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
                buffer.append(0x20)
            default:
                return false
            }
            afterReturn = false
            skipsLineEnd = false
            canJoin = false
            joiner = 0
            return true
        }

        private mutating func space() {
            pendingSpace = true
            canJoin = false
            joiner = 0
        }

        private mutating func write(_ scalar: UInt32) {
            if buffer.count == lineStart {
                if bullet {
                    buffer.append(contentsOf: [0xE2, 0x80, 0xA2, 0x20])
                    bullet = false
                }
            } else if pendingSpace {
                buffer.append(0x20)
            }
            pendingSpace = false
            if preformatted > 0 {
                afterReturn = false
                skipsLineEnd = false
            }
            if joiner != 0 {
                if scalar >= 0x80 { encode(joiner) }
                joiner = 0
            }
            encode(scalar)
            visibleCount += 1
            canJoin = scalar >= 0x80
        }

        private mutating func encode(_ scalar: UInt32) {
            if scalar < 0x80 {
                buffer.append(UInt8(truncatingIfNeeded: scalar))
            } else if scalar < 0x800 {
                buffer.append(0xC0 | UInt8(truncatingIfNeeded: scalar >> 6))
                buffer.append(0x80 | UInt8(truncatingIfNeeded: scalar & 0x3F))
            } else if scalar < 0x10000 {
                buffer.append(0xE0 | UInt8(truncatingIfNeeded: scalar >> 12))
                buffer.append(0x80 | UInt8(truncatingIfNeeded: (scalar >> 6) & 0x3F))
                buffer.append(0x80 | UInt8(truncatingIfNeeded: scalar & 0x3F))
            } else {
                buffer.append(0xF0 | UInt8(truncatingIfNeeded: (scalar >> 18) & 0x07))
                buffer.append(0x80 | UInt8(truncatingIfNeeded: (scalar >> 12) & 0x3F))
                buffer.append(0x80 | UInt8(truncatingIfNeeded: (scalar >> 6) & 0x3F))
                buffer.append(0x80 | UInt8(truncatingIfNeeded: scalar & 0x3F))
            }
        }

        private mutating func add(_ line: Line) {
            // Empty lines in a row are one empty line, at the shallowest of their depths.
            if line.isEmpty, !line.isPreformatted, let last = lines.last, last.isEmpty, !last.isPreformatted {
                lines[lines.count - 1].depth = min(last.depth, line.depth)
            } else {
                lines.append(line)
            }
        }

        private mutating func finishLine(always: Bool) {
            // Only preformatted text can have white space here.
            while buffer.count > lineStart, let last = buffer.last, last == 0x20 || last == 0x09 {
                buffer.removeLast()
            }
            if buffer.count > lineStart || always || keepsLine {
                add(Line(start: lineStart, end: buffer.count, depth: depth, isPreformatted: preformatted > 0))
                lineStart = buffer.count
            }
            pendingSpace = false
            keepsLine = false
            canJoin = false
            joiner = 0
        }

        /// What follows starts on a new line.
        mutating func endLine() {
            finishLine(always: false)
        }

        /// A line break that was asked for: it ends the line even when the line is empty.
        mutating func breakLine() {
            finishLine(always: true)
        }

        /// What follows is separated from what came before by an empty line.
        mutating func paragraph() {
            finishLine(always: false)
            add(Line(start: lineStart, end: lineStart, depth: depth, isPreformatted: false))
        }

        /// The edge of a table cell: a space between it and its neighbour.
        mutating func cell() {
            if buffer.count > lineStart { pendingSpace = true }
            canJoin = false
            joiner = 0
        }

        mutating func beginPre() {
            preformatted += 1
            skipsLineEnd = true
            afterReturn = false
        }

        mutating func endPre() {
            preformatted = max(0, preformatted - 1)
        }

        mutating func text() -> String {
            finishLine(always: false)
            guard let first = lines.firstIndex(where: { !$0.isEmpty }),
                  let last = lines.lastIndex(where: { !$0.isEmpty }) else { return "" }
            var result: [UInt8] = []
            result.reserveCapacity(buffer.count + 3 * lines.count)
            for index in first...last {
                let line = lines[index]
                var depth = line.depth
                if line.isEmpty, !line.isPreformatted, index > first, index < last {
                    // An empty line between a quote and what is outside it belongs outside.
                    depth = min(depth, min(lines[index - 1].depth, lines[index + 1].depth))
                }
                depth = max(0, min(depth, Self.deepestQuote))
                if index > first { result.append(0x0A) }
                for _ in 0..<depth { result.append(0x3E) }
                if !line.isEmpty {
                    if depth > 0 { result.append(0x20) }
                    result.append(contentsOf: buffer[line.start..<line.end])
                }
            }
            return String(decoding: result, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

// MARK: - Characters

extension HTMLText {
    private enum Byte {
        static let less = UInt8(ascii: "<")
        static let greater = UInt8(ascii: ">")
        static let slash = UInt8(ascii: "/")
        static let bang = UInt8(ascii: "!")
        static let question = UInt8(ascii: "?")
        static let dash = UInt8(ascii: "-")
        static let bracket = UInt8(ascii: "]")
        static let equals = UInt8(ascii: "=")
        static let doubleQuote = UInt8(ascii: "\"")
        static let singleQuote = UInt8(ascii: "'")
        static let ampersand = UInt8(ascii: "&")
        static let semicolon = UInt8(ascii: ";")
        static let colon = UInt8(ascii: ":")
        static let hash = UInt8(ascii: "#")

        static func isLetter(_ byte: UInt8) -> Bool {
            (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
        }

        static func isDigit(_ byte: UInt8) -> Bool {
            byte >= 0x30 && byte <= 0x39
        }

        /// The white space of HTML: space, tab, line feed, form feed, carriage return.
        static func isSpace(_ byte: UInt8) -> Bool {
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
        }

        static func lowercased(_ byte: UInt8) -> UInt8 {
            byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte
        }
    }

    private enum Word {
        static let dashes = Array("--".utf8)
        static let cdata = Array("[CDATA[".utf8)
        static let hidden = Array("hidden".utf8)
        static let style = Array("style".utf8)
        static let alt = Array("alt".utf8)
        static let className = Array("class".utf8)
        static let office = Array("mso".utf8)
    }

    /// Character references: "&amp;", "&#8217;", "&#x2019;".
    private enum Entities {
        /// Reads the reference that starts with the "&" at `index`. Nil when there is none,
        /// in which case the "&" is an ordinary character.
        static func read(_ source: [UInt8], at index: Int, limit: Int, inAttribute: Bool) -> (scalar: UInt32, end: Int)? {
            var end = index + 1
            guard end < limit else { return nil }
            if source[end] == Byte.hash {
                end += 1
                var isHex = false
                if end < limit, source[end] == 0x78 || source[end] == 0x58 {
                    isHex = true
                    end += 1
                }
                var value: UInt32 = 0
                var digits = 0
                while end < limit {
                    let byte = source[end]
                    var digit: UInt32
                    if Byte.isDigit(byte) {
                        digit = UInt32(byte) - 0x30
                    } else if isHex, Byte.isLetter(byte), Byte.lowercased(byte) <= 0x66 {
                        digit = UInt32(Byte.lowercased(byte)) - 0x61 + 10
                    } else {
                        break
                    }
                    // Past the last code point the exact number no longer matters.
                    value = min(value * (isHex ? 16 : 10) + digit, 0x110000)
                    digits += 1
                    end += 1
                }
                guard digits > 0 else { return nil }
                if end < limit, source[end] == Byte.semicolon { end += 1 }
                return (codePoint(value), end)
            }

            let start = end
            while end < limit, end - start < 32, Byte.isLetter(source[end]) || Byte.isDigit(source[end]) { end += 1 }
            guard end > start else { return nil }
            if end < limit, source[end] == Byte.semicolon,
               let scalar = named[String(decoding: source[start..<end], as: UTF8.self)] {
                return (scalar, end + 1)
            }
            // The old names also count without the semicolon ("&nbsp", "&copy 2026"); the
            // longest one that fits is meant.
            var length = min(end - start, 6)
            while length >= 2 {
                if let scalar = legacy[String(decoding: source[start..<(start + length)], as: UTF8.self)] {
                    let next = start + length
                    if inAttribute, next < limit, source[next] == Byte.equals || Byte.isLetter(source[next]) || Byte.isDigit(source[next]) {
                        return nil
                    }
                    return (scalar, next)
                }
                length -= 1
            }
            return nil
        }

        /// The character a number stands for, the way browsers read it.
        private static func codePoint(_ value: UInt32) -> UInt32 {
            if value == 0 || value > 0x10FFFF || (value >= 0xD800 && value <= 0xDFFF) { return 0xFFFD }
            if value >= 0x80, value <= 0x9F {
                // Numbers from the Windows character set, as old versions of Word wrote them.
                return windows[Int(value - 0x80)]
            }
            return value
        }

        private static let windows: [UInt32] = [
            0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
            0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178,
        ]

        /// The names for U+00A0 to U+00FF, in that order.
        private static let latin = """
            nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr \
            deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest \
            Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml \
            ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig \
            agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml \
            eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml
            """

        /// The other names of HTML 4, and the ones of HTML 5 that mail software writes.
        private static let others = """
            quot 34 amp 38 apos 39 lt 60 gt 62 QUOT 34 AMP 38 LT 60 GT 62 COPY 169 REG 174 TRADE 8482 \
            OElig 338 oelig 339 Scaron 352 scaron 353 Yuml 376 fnof 402 circ 710 tilde 732 \
            Alpha 913 Beta 914 Gamma 915 Delta 916 Epsilon 917 Zeta 918 Eta 919 Theta 920 Iota 921 Kappa 922 \
            Lambda 923 Mu 924 Nu 925 Xi 926 Omicron 927 Pi 928 Rho 929 Sigma 931 Tau 932 Upsilon 933 Phi 934 \
            Chi 935 Psi 936 Omega 937 alpha 945 beta 946 gamma 947 delta 948 epsilon 949 zeta 950 eta 951 \
            theta 952 iota 953 kappa 954 lambda 955 mu 956 nu 957 xi 958 omicron 959 pi 960 rho 961 sigmaf 962 \
            sigma 963 tau 964 upsilon 965 phi 966 chi 967 psi 968 omega 969 thetasym 977 upsih 978 piv 982 \
            ensp 8194 emsp 8195 emsp13 8196 emsp14 8197 numsp 8199 puncsp 8200 thinsp 8201 hairsp 8202 \
            ZeroWidthSpace 8203 zwnj 8204 zwj 8205 lrm 8206 rlm 8207 hyphen 8208 dash 8208 \
            ndash 8211 mdash 8212 horbar 8213 lsquo 8216 rsquo 8217 rsquor 8217 sbquo 8218 lsquor 8218 \
            ldquo 8220 rdquo 8221 rdquor 8221 bdquo 8222 ldquor 8222 dagger 8224 Dagger 8225 bull 8226 bullet 8226 \
            hellip 8230 mldr 8230 permil 8240 prime 8242 Prime 8243 lsaquo 8249 rsaquo 8250 oline 8254 frasl 8260 \
            NoBreak 8288 euro 8364 image 8465 weierp 8472 real 8476 trade 8482 alefsym 8501 \
            larr 8592 uarr 8593 rarr 8594 darr 8595 harr 8596 crarr 8629 lArr 8656 uArr 8657 rArr 8658 dArr 8659 hArr 8660 \
            forall 8704 part 8706 exist 8707 empty 8709 nabla 8711 isin 8712 notin 8713 ni 8715 prod 8719 sum 8721 \
            minus 8722 lowast 8727 radic 8730 prop 8733 infin 8734 ang 8736 and 8743 or 8744 cap 8745 cup 8746 \
            int 8747 there4 8756 sim 8764 cong 8773 asymp 8776 ne 8800 equiv 8801 le 8804 ge 8805 sub 8834 sup 8835 \
            nsub 8836 sube 8838 supe 8839 oplus 8853 otimes 8855 perp 8869 sdot 8901 lceil 8968 rceil 8969 \
            lfloor 8970 rfloor 8971 lang 10216 rang 10217 loz 9674 spades 9824 clubs 9827 hearts 9829 diams 9830 \
            phone 9742 star 9734 starf 9733 check 10003 cross 10007 \
            Tab 9 NewLine 10 excl 33 num 35 dollar 36 percnt 37 lpar 40 rpar 41 ast 42 plus 43 comma 44 period 46 \
            sol 47 colon 58 semi 59 equals 61 quest 63 commat 64 lsqb 91 lbrack 91 bsol 92 rsqb 93 rbrack 93 \
            Hat 94 lowbar 95 grave 96 lcub 123 lbrace 123 verbar 124 vert 124 rcub 125 rbrace 125 centerdot 183 half 189
            """

        /// The names browsers accept without a semicolon.
        private static let legacy: [String: UInt32] = {
            var table: [String: UInt32] = ["quot": 34, "amp": 38, "lt": 60, "gt": 62, "QUOT": 34, "AMP": 38, "LT": 60, "GT": 62, "COPY": 169, "REG": 174]
            for (offset, name) in latin.split(separator: " ").enumerated() {
                table[String(name)] = UInt32(0xA0 + offset)
            }
            return table
        }()

        private static let named: [String: UInt32] = {
            var table = legacy
            let words = others.split(separator: " ")
            var index = 0
            while index + 1 < words.count {
                if let value = UInt32(words[index + 1]) { table[String(words[index])] = value }
                index += 2
            }
            return table
        }()
    }
}
