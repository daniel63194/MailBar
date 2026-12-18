import Foundation

/// Looks up a user-facing string. Every string the app shows goes through this function with
/// a literal key, so the localization test can find them all with one pattern.
func L(_ key: String, _ args: CVarArg...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    guard !args.isEmpty else { return format }
    let fitted = Bundle.main.preferredLocalizations.first == "it" ? Italian.fitted(format, args) : format
    return String(format: fitted, locale: Locale.current, arguments: args)
}

/// Italian grammar that a translation can't hold by itself, because it depends on the words
/// put into it.
enum Italian {
    /// The preposition "a" is written "ad" in front of a word that begins with an a: "ad Ada",
    /// "ad agosto", but "a Bruno". A translation says "a %@"; which of the two it is depends
    /// on what takes the place of %@.
    static func fitted(_ format: String, _ args: [CVarArg]) -> String {
        var result = ""
        var index = format.startIndex
        var next = 0
        while index < format.endIndex {
            guard format[index] == "%" else {
                result.append(format[index])
                index = format.index(after: index)
                continue
            }
            var cursor = format.index(after: index)
            if cursor < format.endIndex, format[cursor] == "%" {
                result += "%%"
                index = format.index(after: cursor)
                continue
            }
            // "%2$@" names its argument; "%@" takes the next one.
            var digits = ""
            var probe = cursor
            while probe < format.endIndex, let digit = format[probe].wholeNumberValue, format[probe].isASCII {
                digits.append(String(digit))
                probe = format.index(after: probe)
            }
            let position: Int
            if let number = Int(digits), probe < format.endIndex, format[probe] == "$" {
                position = number - 1
                cursor = format.index(after: probe)
            } else {
                position = next
                next += 1
            }
            while cursor < format.endIndex, "#0- +'.123456789hlqLzjt".contains(format[cursor]) {
                cursor = format.index(after: cursor)
            }
            guard cursor < format.endIndex else {
                result += format[index...]
                break
            }
            if format[cursor] == "@", position >= 0, position < args.count,
               let word = (args[position] as? String) ?? (args[position] as? NSString).map({ $0 as String }),
               beginsWithA(word), result.hasSuffix("a ") {
                let before = result.dropLast(2).last
                if before == nil || !(before!.isLetter || before!.isNumber) {
                    result.removeLast()
                    result += "d "
                }
            }
            result += format[index...cursor]
            index = format.index(after: cursor)
        }
        return result
    }

    private static func beginsWithA(_ word: String) -> Bool {
        guard let first = word.first(where: { $0.isLetter || $0.isNumber }) else { return false }
        return String(first).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) == "a"
    }
}

/// Facts about this build. The values that differ per distribution (website, support address,
/// update feed) come from Info.plist, where build.sh puts them from Config/product.conf.
enum Product {
    static let name = "MailBar"

    static var bundleID: String { Bundle.main.bundleIdentifier ?? "io.github.daniel63194.mailbar" }
    static var version: String { info("CFBundleShortVersionString") ?? "0" }
    static var build: String { info("CFBundleVersion") ?? "0" }
    static var copyright: String { info("NSHumanReadableCopyright") ?? "" }

    static var websiteURL: URL? { url("MBWebsiteURL") }
    static var updateFeedURL: URL? { url("MBUpdateFeedURL") }
    static var supportEmail: String? { info("MBSupportEmail") }

    /// ~/Library/Application Support/<bundle id>, created on first use.
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let directory = base.appendingPathComponent(bundleID, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func info(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func url(_ key: String) -> URL? {
        guard let text = info(key), let url = URL(string: text), url.scheme == "https" else { return nil }
        return url
    }
}
