import Foundation

/// Settings that live in memory only, for the made-up models of the demo, the self-test and
/// the tests. Nothing is written into the user's Preferences folder, nothing is read from it,
/// and two models never see each other's values.
///
/// Every method the app calls on its settings is answered here and never passed on: one that
/// was passed on would read or write the real settings. `ProjectTests` checks that the list
/// is complete.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    private var registered: [String: Any] = [:]
    private let lock = NSLock()

    init() {
        // The domain this names is never touched: every call is answered from memory.
        super.init(suiteName: nil)!
    }

    private func value(_ key: String) -> Any? {
        lock.withLock { values[key] ?? registered[key] }
    }

    override func object(forKey defaultName: String) -> Any? { value(defaultName) }

    override func set(_ value: Any?, forKey defaultName: String) {
        // The real settings refuse what a property list cannot hold. So does this, where the
        // tests run, or such a mistake would show only in the real app.
        assert(value.map { $0 is URL || PropertyListSerialization.propertyList($0, isValidFor: .binary) } ?? true,
               "the settings cannot hold this value for \(defaultName)")
        lock.withLock { values[defaultName] = value }
    }

    override func set(_ value: Int, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Float, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Double, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ value: Bool, forKey defaultName: String) { set(value as Any?, forKey: defaultName) }
    override func set(_ url: URL?, forKey defaultName: String) { set(url as Any?, forKey: defaultName) }

    override func removeObject(forKey defaultName: String) {
        lock.withLock { _ = values.removeValue(forKey: defaultName) }
    }

    override func string(forKey defaultName: String) -> String? {
        switch value(defaultName) {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    override func array(forKey defaultName: String) -> [Any]? { value(defaultName) as? [Any] }
    override func dictionary(forKey defaultName: String) -> [String: Any]? { value(defaultName) as? [String: Any] }
    override func data(forKey defaultName: String) -> Data? { value(defaultName) as? Data }
    override func stringArray(forKey defaultName: String) -> [String]? { value(defaultName) as? [String] }
    override func url(forKey defaultName: String) -> URL? { value(defaultName) as? URL }

    override func integer(forKey defaultName: String) -> Int {
        switch value(defaultName) {
        case let number as NSNumber: return number.intValue
        case let text as String: return Int(text) ?? 0
        default: return 0
        }
    }

    override func float(forKey defaultName: String) -> Float {
        switch value(defaultName) {
        case let number as NSNumber: return number.floatValue
        case let text as String: return Float(text) ?? 0
        default: return 0
        }
    }

    override func double(forKey defaultName: String) -> Double {
        switch value(defaultName) {
        case let number as NSNumber: return number.doubleValue
        case let text as String: return Double(text) ?? 0
        default: return 0
        }
    }

    override func bool(forKey defaultName: String) -> Bool {
        switch value(defaultName) {
        case let number as NSNumber: return number.boolValue
        case let text as String: return ["yes", "true", "1"].contains(text.lowercased())
        default: return false
        }
    }

    override func register(defaults registrationDictionary: [String: Any]) {
        lock.withLock { registered.merge(registrationDictionary) { _, new in new } }
    }

    override func dictionaryRepresentation() -> [String: Any] {
        lock.withLock { registered.merging(values) { _, new in new } }
    }

    override func removePersistentDomain(forName domainName: String) {
        lock.withLock { values = [:] }
    }

    override func synchronize() -> Bool { true }
}
