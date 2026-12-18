import Foundation
import Observation

/// A message the user asked to be reminded of later.
struct SnoozedItem: Codable, Identifiable, Equatable {
    /// The message as it was when it was snoozed; enough to show and open it later.
    var message: MailMessage
    var until: Date
    /// True once the time has come: the message is back, pinned to the top, until it is opened
    /// or dismissed.
    var fired = false

    var id: String { message.stableKey }
}

/// "Remind me later", kept entirely inside MailBar: the message itself is not touched in Mail.
@MainActor
@Observable
final class SnoozeStore {
    private(set) var items: [SnoozedItem]

    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "snoozedMessages"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([SnoozedItem].self, from: data) {
            items = saved
        } else {
            items = []
        }
    }

    /// Hidden from the inbox until their time comes, soonest first.
    var pending: [SnoozedItem] { items.filter { !$0.fired }.sorted { $0.until < $1.until } }

    /// Due and waiting to be looked at, most recently due first.
    var reminders: [SnoozedItem] { items.filter(\.fired).sorted { $0.until > $1.until } }

    func isPending(_ key: String) -> Bool { items.contains { $0.id == key && !$0.fired } }
    func isReminder(_ key: String) -> Bool { items.contains { $0.id == key && $0.fired } }
    func item(for key: String) -> SnoozedItem? { items.first { $0.id == key } }

    func snooze(_ message: MailMessage, until: Date) {
        items.removeAll { $0.id == message.stableKey }
        items.append(SnoozedItem(message: message, until: until))
        save()
    }

    func remove(_ key: String) {
        guard items.contains(where: { $0.id == key }) else { return }
        items.removeAll { $0.id == key }
        save()
    }

    /// Marks every snooze whose time has come as due and returns the ones that just changed.
    func fireDue(now: Date = Date()) -> [SnoozedItem] {
        var fired: [SnoozedItem] = []
        for index in items.indices where !items[index].fired && items[index].until <= now {
            items[index].fired = true
            fired.append(items[index])
        }
        if !fired.isEmpty { save() }
        return fired
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(items), forKey: Self.key)
    }
}
