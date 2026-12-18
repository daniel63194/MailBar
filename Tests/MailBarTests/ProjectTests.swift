import XCTest

/// Checks on the project's own files: translations and the rules the Mail scripts must keep.
final class ProjectTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func files(in folder: String, withExtension ext: String) throws -> [URL] {
        let start = root.appendingPathComponent(folder)
        let all = FileManager.default.enumerator(at: start, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { $0.pathExtension == ext }.sorted { $0.path < $1.path }
    }

    private func matches(_ pattern: String, in text: String, group: Int = 1) throws -> [String] {
        let regex = try NSRegularExpression(pattern: pattern)
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: group)) }
    }

    /// Every text the code shows through L("…"), as the app would look it up.
    private func keysInCode() throws -> Set<String> {
        var keys = Set<String>()
        for file in try files(in: "Sources", withExtension: "swift") {
            let source = try String(contentsOf: file, encoding: .utf8)
            for literal in try matches(#"\bL\("((?:[^"\\]|\\.)*)""#, in: source) {
                keys.insert(literal
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\n", with: "\n")
                    .replacingOccurrences(of: "\\\\", with: "\\"))
            }
        }
        return keys
    }

    func testItalianCoversEveryText() throws {
        let keys = try keysInCode()
        XCTAssertGreaterThan(keys.count, 200, "the scan found suspiciously few texts")

        let url = root.appendingPathComponent("Resources/it.lproj/Localizable.strings")
        let table = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "it.lproj/Localizable.strings does not parse")

        XCTAssertEqual(keys.subtracting(table.keys).sorted(), [], "texts without an Italian translation")
        XCTAssertEqual(Set(table.keys).subtracting(keys).sorted(), [], "translations of texts the code no longer has")

        for (key, value) in table {
            XCTAssertEqual(try matches(#"(%(?:\d+\$)?[@d])"#, in: key), try matches(#"(%(?:\d+\$)?[@d])"#, in: value),
                           "placeholders differ in: \(key)")
            XCTAssertFalse(value.trimmingCharacters(in: .whitespaces).isEmpty, "empty translation for: \(key)")
        }

        // A text translated twice takes the last translation, and the first one is read by
        // whoever corrects the file.
        let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        let written = try lines.flatMap { try matches(#"^"((?:[^"\\]|\\.)*)"\s*="#, in: $0) }
        XCTAssertEqual(written.count, table.count, "a text is translated more than once: \(Dictionary(grouping: written, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted())")
    }

    /// The made-up models keep their settings in memory. A call their stand-in did not answer
    /// itself would go on to the real settings of the user.
    func testTheSettingsInMemoryAnswerEveryCallTheAppMakes() throws {
        let memory = try String(contentsOf: root.appendingPathComponent("Sources/Core/MemoryDefaults.swift"), encoding: .utf8)
        var called = Set<String>()
        for file in try files(in: "Sources", withExtension: "swift") {
            let source = try String(contentsOf: file, encoding: .utf8)
            called.formUnion(try matches(#"\bdefaults\.([A-Za-z]+)\("#, in: source))
        }
        XCTAssertGreaterThan(called.count, 8, "the pattern no longer finds the calls")
        for name in called.sorted() {
            XCTAssertTrue(memory.contains("override func \(name)("), "MemoryDefaults does not answer \(name)")
        }
        // And nothing but the real app builds its model on the user's own settings.
        let model = try String(contentsOf: root.appendingPathComponent("Sources/App/AppModel.swift"), encoding: .utf8)
        XCTAssertEqual(try matches(#"(UserDefaults\.standard|UserDefaults\(suiteName)"#, in: model).count, 1)
    }

    /// A test that opens a suite of the real settings leaves a file behind in the Preferences
    /// folder of whoever runs it, every time. The tests keep their settings in memory.
    func testNoTestWritesIntoThePreferencesFolder() throws {
        let tests = try files(in: "Tests", withExtension: "swift")
        XCTAssertGreaterThan(tests.count, 5)
        for file in tests {
            let source = try String(contentsOf: file, encoding: .utf8)
            XCTAssertEqual(try matches(#"(UserDefaults\(suiteName|\.standard\.set\(|\.standard\.removeObject\()"#, in: source), [],
                           "\(file.lastPathComponent) uses the real settings")
        }
    }

    func testNoTextIsBuiltAtRuntime() throws {
        // L(variable) or L("a" + b) would never be found in the translation table.
        for file in try files(in: "Sources", withExtension: "swift") {
            let source = try String(contentsOf: file, encoding: .utf8)
            let calls = try matches(#"\bL\((.)"#, in: source)
            XCTAssertEqual(calls.filter { $0 != "\"" && $0 != "_" }, [], "L() must take a literal in \(file.lastPathComponent)")
        }
    }

    /// osascript rewrites a script file when its run handler leaves values behind, which would
    /// break the app's signature; and "whose" or positional requests freeze Mail on big inboxes.
    func testMailScriptsKeepTheRules() throws {
        let scripts = try files(in: "Scripts", withExtension: "applescript")
        XCTAssertGreaterThanOrEqual(scripts.count, 7)
        for file in scripts where file.lastPathComponent != "_lib.applescript" {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            let code = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("--") }

            let start = try XCTUnwrap(code.firstIndex(of: "on run argv"), "\(file.lastPathComponent) has no run handler")
            let end = try XCTUnwrap(code.firstIndex(of: "end run"), file.lastPathComponent)
            let body = Array(code[(start + 1)..<end])
            XCTAssertEqual(body.count, 1, "\(file.lastPathComponent): the run handler must only delegate")
            XCTAssertTrue(body.first?.hasPrefix("return my ") == true, file.lastPathComponent)

            for line in code {
                XCTAssertFalse(line.contains(" whose "), "\(file.lastPathComponent): \(line)")
                XCTAssertNil(line.range(of: #"messages? \d+ (thru|through) "#, options: .regularExpression), "\(file.lastPathComponent): \(line)")
            }
        }
    }

    /// One refresh must never report a message under two numbers: MailBar takes two numbers
    /// seen in one answer for two messages, and a reply begun under the old number would then
    /// stay with a number Mail no longer has. Mail renumbers a message that is moved or synced
    /// again; if that happened between looking up the known numbers and listing the inbox, the
    /// old number would still answer and the new one would be listed. Listing first closes the
    /// window: whatever is renumbered later is reported gone, and comes back in the next refresh.
    func testTheInboxIsListedBeforeTheKnownMessagesAreLookedUp() throws {
        let file = root.appendingPathComponent("Scripts/fetch.applescript")
        let code = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("--") }
        let listing = try XCTUnwrap(code.firstIndex { $0.hasPrefix("set allIDs to id of every message of mb") })
        let lookUp = try XCTUnwrap(code.firstIndex { $0.hasPrefix("repeat with kid in known") })
        let newRows = try XCTUnwrap(code.firstIndex { $0.hasPrefix("repeat with oneID in topIDs") })
        XCTAssertLessThan(listing, lookUp, "the inbox is listed first")
        XCTAssertLessThan(lookUp, newRows, "new messages are reported after the known ones were looked up")
    }

    /// When the inbox cannot be listed (Mail busy, a very large inbox that takes too long),
    /// what was read or flagged in Mail still comes through, and a lookup that fails then is
    /// not taken for a deletion: Mail may simply not be answering. The error comes after.
    func testAnInboxThatCannotBeListedStillReportsWhatWasReadButNoDeletion() throws {
        let file = root.appendingPathComponent("Scripts/fetch.applescript")
        let code = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("--") }
        let listing = try XCTUnwrap(code.firstIndex { $0.hasPrefix("set allIDs to id of every message of mb") })
        XCTAssertEqual(code[listing - 1], "try", "the listing has a try of its own")
        let caught = try XCTUnwrap(code[listing...].firstIndex { $0.hasPrefix("on error") })
        let lookUp = try XCTUnwrap(code.firstIndex { $0.hasPrefix("repeat with kid in known") })
        XCTAssertLessThan(caught, lookUp, "a failed listing is caught before the lookups")
        let deletion = try XCTUnwrap(code.firstIndex { $0.contains("\"D\" & US & aid & US & kidNum") })
        XCTAssertTrue(code[deletion].hasPrefix("if not listFailed then"), code[deletion])
        let error = try XCTUnwrap(code.firstIndex { $0.hasPrefix("if listFailed then set end of rows to \"E\"") })
        XCTAssertGreaterThan(error, lookUp)
    }

    /// A variable named like a word of AppleScript's own ("kind", "given") or of Mail's
    /// dictionary compiles, and then fails where it is set. The script that reads a message
    /// did exactly that, for every message, and nothing noticed: compiling a script is not
    /// running it. So every name the scripts give a value to is tried here, each in a script
    /// of its own that talks to no application, and compared with the words Mail defines.
    func testNoScriptVariableIsAWordOfAppleScriptOrOfMail() throws {
        var names = Set<String>()
        for file in try files(in: "Scripts", withExtension: "applescript") {
            for raw in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n") {
                var line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty, !line.hasPrefix("--") else { continue }
                // Without what is quoted: a word inside a text is not a name.
                line = line.replacingOccurrences(of: #""(?:[^"\\]|\\.)*""#, with: "\"\"", options: .regularExpression)
                names.formUnion(try matches(#"\bset\s+([A-Za-z_][A-Za-z0-9_]*)\s+to\b"#, in: line))
                names.formUnion(try matches(#"\brepeat with\s+([A-Za-z_][A-Za-z0-9_]*)\s+(?:in|from)\b"#, in: line))
                names.formUnion(try matches(#"\bon error\s+(?!number\b)([A-Za-z_][A-Za-z0-9_]*)"#, in: line))
                names.formUnion(try matches(#"\bon error\b.*?\bnumber\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: line))
                names.formUnion(try matches(#"^(?:local|global|property)\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: line))
                if let parameters = try matches(#"^on\s+[A-Za-z_][A-Za-z0-9_]*\s*\(([^)]*)\)"#, in: line).first {
                    names.formUnion(parameters.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
                }
            }
        }
        XCTAssertGreaterThan(names.count, 80, "the patterns no longer find the names")
        XCTAssertTrue(names.isSuperset(of: ["srcState", "junkFlag", "argv", "anAddress"]), "names that are known to be there are not found")

        // AppleScript's own words, and those of its standard additions. "kind" goes along to
        // show that the check can tell: it is the one name that must be refused.
        let candidates = (names.sorted() + ["kind"]).map { "\"\($0)\"" }.joined(separator: ", ")
        let refused = try runAppleScript("""
        set refused to {}
        repeat with candidate in {\(candidates)}
            try
                run script ("set " & candidate & " to 1" & linefeed & "return " & candidate)
            on error
                set end of refused to (candidate as text)
            end try
        end repeat
        set AppleScript's text item delimiters to ","
        set answer to refused as text
        set AppleScript's text item delimiters to ""
        return answer
        """)
        XCTAssertEqual(refused, "kind", "variables that AppleScript reads as words of its own")

        // Mail's words, from its dictionary file. A term of several words is in the way with
        // its first word already ("junk mail status" for a variable called junk).
        let dictionary = URL(fileURLWithPath: "/System/Applications/Mail.app/Contents/Resources/Mail.sdef")
        guard let sdef = try? String(contentsOf: dictionary, encoding: .utf8) else {
            throw XCTSkip("Mail's scripting dictionary is not where it is expected")
        }
        var words = Set<String>()
        let terms = try matches(#"<(?:property|class|enumerator|command|parameter|record-type|value-type|class-extension|event)\b[^>]*?\bname="([^"]+)""#, in: sdef)
            + (try matches(#"\bplural="([^"]+)""#, in: sdef))
        for term in terms {
            words.insert(String(term.lowercased().split(separator: " ").first ?? ""))
        }
        XCTAssertGreaterThan(words.count, 60, "Mail's dictionary was not read")
        XCTAssertTrue(words.isSuperset(of: ["junk", "source", "sender", "subject"]))
        XCTAssertEqual(names.filter { words.contains($0.lowercased()) }.sorted(), [], "variables named like a word of Mail's dictionary")
    }

    /// Runs a script that talks to no application and returns what it answers.
    private func runAppleScript(_ source: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let answer = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let complaint = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, complaint)
        return answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testProductConfigurationIsComplete() throws {
        let conf = try String(contentsOf: root.appendingPathComponent("Config/product.conf"), encoding: .utf8)
        for name in ["VERSION", "BUILD", "BUNDLE_ID", "COPYRIGHT", "WEBSITE_URL", "SUPPORT_EMAIL", "UPDATE_FEED_URL", "SIGN_IDENTITY", "NOTARY_PROFILE"] {
            XCTAssertTrue(conf.contains("\n\(name)=\""), "\(name) is missing from Config/product.conf")
        }
        let plist = try XCTUnwrap(NSDictionary(contentsOf: root.appendingPathComponent("Info.plist")))
        XCTAssertEqual(plist["LSUIElement"] as? Bool, true)
        XCTAssertNotNil(plist["NSAppleEventsUsageDescription"])
    }
}
