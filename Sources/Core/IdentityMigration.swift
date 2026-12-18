import Foundation

/// Version 1.3.1 gave MailBar its permanent identifier. Earlier versions kept their settings
/// (VIPs, muted senders, reminders, preferences) and their saved files (recent messages,
/// previews, unsent replies) under the provisional one. On the first launch under the new
/// identifier they are brought over once, by copying: nothing under the old identifier is
/// changed or removed, and nothing already saved under the new one is overwritten.
enum IdentityMigration {
    /// Identifiers MailBar used before.
    static let previousIDs = ["local.mailbar.app"]
    /// Set once the copy has been made, so it is never made again.
    static let doneKey = "MBCopiedFromPreviousIdentifier"

    struct Result: Equatable {
        var settings = 0
        var files = 0
    }

    /// - Parameters:
    ///   - defaults: the settings of this identifier.
    ///   - currentID: this build's identifier.
    ///   - supportBase: the folder that holds one folder per identifier
    ///     (~/Library/Application Support).
    ///   - previousSettings: reads the saved settings of another identifier; by default from
    ///     the user's Preferences folder (only the real app gets there, see AppModel).
    @discardableResult
    static func run(defaults: UserDefaults, currentID: String, supportBase: URL,
                    previousSettings: (String) -> [String: Any]? = { UserDefaults.standard.persistentDomain(forName: $0) })
        -> Result {
        var result = Result()
        guard !previousIDs.contains(currentID), defaults.object(forKey: doneKey) == nil else { return result }
        let fileManager = FileManager.default
        let target = supportBase.appendingPathComponent(currentID, isDirectory: true)
        for previous in previousIDs {
            for (key, value) in previousSettings(previous) ?? [:]
            where key != doneKey && defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
                result.settings += 1
            }
            let source = supportBase.appendingPathComponent(previous, isDirectory: true)
            guard let names = try? fileManager.contentsOfDirectory(atPath: source.path) else { continue }
            try? fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            for name in names.sorted() where !name.hasPrefix(".") {
                let from = source.appendingPathComponent(name)
                let to = target.appendingPathComponent(name)
                var isFolder: ObjCBool = false
                guard fileManager.fileExists(atPath: from.path, isDirectory: &isFolder), !isFolder.boolValue,
                      !fileManager.fileExists(atPath: to.path) else { continue }
                if (try? fileManager.copyItem(at: from, to: to)) != nil { result.files += 1 }
            }
        }
        defaults.set(true, forKey: doneKey)
        return result
    }
}
