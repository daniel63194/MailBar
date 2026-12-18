import XCTest
@testable import MailBar

/// Moving to the permanent identifier must keep what users had, without touching the old copy.
final class IdentityMigrationTests: XCTestCase {
    private var base: URL!
    private let old = "local.mailbar.app"
    private let new = "io.github.example.mailbar"

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("MailBarTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base.appendingPathComponent(old), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    private func write(_ text: String, _ name: String, in id: String) throws {
        let folder = base.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func read(_ name: String, in id: String) -> String? {
        try? String(contentsOf: base.appendingPathComponent(id).appendingPathComponent(name), encoding: .utf8)
    }

    func testSettingsAndFilesAreCopiedOnceAndTheOldOnesStay() throws {
        try write("drafts", "drafts.json", in: old)
        try write("messages", "messages.json", in: old)
        let defaults = MemoryDefaults()
        var asked: [String] = []
        let first = IdentityMigration.run(defaults: defaults, currentID: new, supportBase: base) { id in
            asked.append(id)
            return ["vipAddresses": ["ada@example.com"], "notifyMode": 2]
        }
        XCTAssertEqual(asked, [old])
        XCTAssertEqual(first, .init(settings: 2, files: 2))
        XCTAssertEqual(defaults.object(forKey: "vipAddresses") as? [String], ["ada@example.com"])
        XCTAssertEqual(defaults.object(forKey: "notifyMode") as? Int, 2)
        XCTAssertEqual(read("drafts.json", in: new), "drafts")
        XCTAssertEqual(read("messages.json", in: new), "messages")
        XCTAssertEqual(read("drafts.json", in: old), "drafts", "the old copy is left as it was")

        // Never a second time, even if the old copy changes later.
        try write("newer", "previews.json", in: old)
        let second = IdentityMigration.run(defaults: defaults, currentID: new, supportBase: base) { _ in
            XCTFail("the old settings are not read again"); return nil
        }
        XCTAssertEqual(second, .init())
        XCTAssertNil(read("previews.json", in: new))
    }

    func testNothingSavedUnderTheNewIdentifierIsOverwritten() throws {
        try write("old drafts", "drafts.json", in: old)
        try write("new drafts", "drafts.json", in: new)
        let defaults = MemoryDefaults()
        defaults.set(1, forKey: "notifyMode")
        let result = IdentityMigration.run(defaults: defaults, currentID: new, supportBase: base) { _ in
            ["notifyMode": 2, "badgeMode": 0]
        }
        XCTAssertEqual(result, .init(settings: 1, files: 0))
        XCTAssertEqual(defaults.object(forKey: "notifyMode") as? Int, 1)
        XCTAssertEqual(read("drafts.json", in: new), "new drafts")
    }

    func testABuildThatStillUsesTheOldIdentifierCopiesNothing() throws {
        try write("drafts", "drafts.json", in: old)
        let defaults = MemoryDefaults()
        let result = IdentityMigration.run(defaults: defaults, currentID: old, supportBase: base) { _ in
            XCTFail("nothing to copy from itself"); return nil
        }
        XCTAssertEqual(result, .init())
        XCTAssertNil(defaults.object(forKey: IdentityMigration.doneKey))
    }

    func testWithNoEarlierVersionItOnlyRemembersThatItLooked() {
        let defaults = MemoryDefaults()
        try? FileManager.default.removeItem(at: base.appendingPathComponent(old))
        let result = IdentityMigration.run(defaults: defaults, currentID: new, supportBase: base) { _ in nil }
        XCTAssertEqual(result, .init())
        XCTAssertNotNil(defaults.object(forKey: IdentityMigration.doneKey))
    }
}
