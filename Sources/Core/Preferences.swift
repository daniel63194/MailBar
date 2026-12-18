import Foundation
import Observation

/// A global keyboard shortcut: a virtual key code, Carbon modifier flags, and how to show it.
struct HotKeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String

    /// Control-Option-M
    static let standard = HotKeyCombo(keyCode: 46, modifiers: 4096 | 2048, display: "⌃⌥M")
}

/// Everything the user can set, saved in the app's defaults as soon as it changes.
@MainActor
@Observable
final class Preferences {
    enum Key {
        static let refreshInterval = "refreshInterval"
        static let maxMessages = "maxMessages"
        static let badgeMode = "badgeMode"
        static let showPreviews = "showPreviews"
        static let markReadOnOpen = "markReadOnOpen"
        static let keepMailRunning = "keepMailRunning"
        static let selectedAccount = "selectedAccount"
        static let filter = "filter"
        static let notifyMode = "notifyMode"
        static let notifySound = "notifySound"
        static let quietEnabled = "quietHoursEnabled"
        static let quietStart = "quietHoursStart"
        static let quietEnd = "quietHoursEnd"
        static let pausedUntil = "notificationsPausedUntil"
        static let autoCopyCodes = "autoCopyCodes"
        static let hotKey = "hotKey"
        static let hotKeyEnabled = "hotKeyEnabled"
        static let lastSeen = "lastSeen"
        static let onboardingDone = "onboardingDone"
        static let swipeRight = "swipeRightAction"
        static let swipeLeft = "swipeLeftAction"
        static let textScale = "readingTextScale"
        static let showFormatted = "showFormattedMail"
        static let loadRemoteContent = "loadRemoteContent"
        static let sendDelay = "sendDelay"
        static let quoteOriginal = "quoteOriginalInReplies"
        static let sendConfirmed = "firstSendConfirmed"
        static let popoverSize = "popoverSize"
    }

    @ObservationIgnored let defaults: UserDefaults
    /// Called with the key of every setting the user changes.
    @ObservationIgnored var onChange: ((String) -> Void)?
    /// False while init assigns the saved values, so that doesn't count as a change.
    @ObservationIgnored private var isReady = false

    var refreshInterval: Int { didSet { save(refreshInterval, Key.refreshInterval) } }
    var maxMessages: Int { didSet { save(maxMessages, Key.maxMessages) } }
    var badgeMode: BadgeMode { didSet { save(badgeMode.rawValue, Key.badgeMode) } }
    var showPreviews: Bool { didSet { save(showPreviews, Key.showPreviews) } }
    var markReadOnOpen: Bool { didSet { save(markReadOnOpen, Key.markReadOnOpen) } }
    var keepMailRunning: Bool { didSet { save(keepMailRunning, Key.keepMailRunning) } }
    /// Account whose inbox is shown; empty means all accounts.
    var selectedAccountID: String { didSet { save(selectedAccountID, Key.selectedAccount) } }
    var filter: MailFilter { didSet { save(filter.rawValue, Key.filter) } }

    var notifyMode: NotifyMode { didSet { save(notifyMode.rawValue, Key.notifyMode) } }
    var notifySound: Bool { didSet { save(notifySound, Key.notifySound) } }
    var quietEnabled: Bool { didSet { save(quietEnabled, Key.quietEnabled) } }
    /// Minutes after midnight.
    var quietStart: Int { didSet { save(quietStart, Key.quietStart) } }
    var quietEnd: Int { didSet { save(quietEnd, Key.quietEnd) } }
    var pausedUntil: Date? { didSet { save(pausedUntil?.timeIntervalSince1970, Key.pausedUntil) } }
    var autoCopyCodes: Bool { didSet { save(autoCopyCodes, Key.autoCopyCodes) } }

    var hotKey: HotKeyCombo { didSet { save(try? JSONEncoder().encode(hotKey), Key.hotKey) } }
    var hotKeyEnabled: Bool { didSet { save(hotKeyEnabled, Key.hotKeyEnabled) } }

    /// When the popover was last looked at; newer unread mail counts as "new".
    var lastSeen: Date { didSet { save(lastSeen.timeIntervalSince1970, Key.lastSeen) } }
    var onboardingDone: Bool { didSet { save(onboardingDone, Key.onboardingDone) } }

    /// What moving two fingers to the right and to the left across a row does.
    var swipeRightAction: SwipeAction { didSet { save(swipeRightAction.rawValue, Key.swipeRight) } }
    var swipeLeftAction: SwipeAction { didSet { save(swipeLeftAction.rawValue, Key.swipeLeft) } }
    /// Size of plain-text messages, as a factor; changed by pinching.
    var textScale: Double { didSet { save(textScale, Key.textScale) } }
    /// False shows every message as plain text.
    var showFormatted: Bool { didSet { save(showFormatted, Key.showFormatted) } }
    /// True loads the pictures a message links to without asking. Off by default: fetching
    /// them tells the sender that, when and roughly where the message was opened.
    var loadRemoteContent: Bool { didSet { save(loadRemoteContent, Key.loadRemoteContent) } }
    /// Seconds a reply waits after Send, during which it can still be taken back; 0 sends at once.
    var sendDelay: Int { didSet { save(sendDelay, Key.sendDelay) } }
    var quoteOriginal: Bool { didSet { save(quoteOriginal, Key.quoteOriginal) } }
    /// True once the user has sent a reply from MailBar and was told what that means.
    var sendConfirmed: Bool { didSet { save(sendConfirmed, Key.sendConfirmed) } }
    var popoverSize: PopoverSize { didSet { save(popoverSize.rawValue, Key.popoverSize) } }

    static let textScaleRange = 0.8...2.0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.refreshInterval: 60,
            Key.maxMessages: 20,
            Key.badgeMode: BadgeMode.new.rawValue,
            Key.showPreviews: true,
            Key.markReadOnOpen: true,
            Key.keepMailRunning: false,
            Key.selectedAccount: "",
            Key.filter: MailFilter.all.rawValue,
            Key.notifyMode: NotifyMode.off.rawValue,
            Key.notifySound: true,
            Key.quietEnabled: false,
            Key.quietStart: 22 * 60,
            Key.quietEnd: 7 * 60,
            Key.autoCopyCodes: false,
            Key.hotKeyEnabled: true,
            Key.onboardingDone: false,
            Key.swipeRight: SwipeAction.toggleRead.rawValue,
            Key.swipeLeft: SwipeAction.archive.rawValue,
            Key.textScale: 1.0,
            Key.showFormatted: true,
            Key.loadRemoteContent: false,
            Key.sendDelay: 5,
            Key.quoteOriginal: true,
            Key.sendConfirmed: false,
            Key.popoverSize: PopoverSize.compact.rawValue,
        ])

        // Settings saved by version 1.0, which had a plain on/off switch for each of these.
        if defaults.object(forKey: "showUnreadCount") != nil {
            if !defaults.bool(forKey: "showUnreadCount") {
                defaults.set(BadgeMode.none.rawValue, forKey: Key.badgeMode)
            }
            defaults.removeObject(forKey: "showUnreadCount")
        }
        if defaults.object(forKey: "unreadOnly") != nil {
            if defaults.bool(forKey: "unreadOnly") {
                defaults.set(MailFilter.unread.rawValue, forKey: Key.filter)
            }
            defaults.removeObject(forKey: "unreadOnly")
        }

        refreshInterval = max(15, defaults.integer(forKey: Key.refreshInterval))
        maxMessages = min(50, max(5, defaults.integer(forKey: Key.maxMessages)))
        badgeMode = BadgeMode(rawValue: defaults.string(forKey: Key.badgeMode) ?? "") ?? .new
        showPreviews = defaults.bool(forKey: Key.showPreviews)
        markReadOnOpen = defaults.bool(forKey: Key.markReadOnOpen)
        keepMailRunning = defaults.bool(forKey: Key.keepMailRunning)
        selectedAccountID = defaults.string(forKey: Key.selectedAccount) ?? ""
        filter = MailFilter(rawValue: defaults.string(forKey: Key.filter) ?? "") ?? .all
        notifyMode = NotifyMode(rawValue: defaults.string(forKey: Key.notifyMode) ?? "") ?? .off
        notifySound = defaults.bool(forKey: Key.notifySound)
        quietEnabled = defaults.bool(forKey: Key.quietEnabled)
        quietStart = defaults.integer(forKey: Key.quietStart)
        quietEnd = defaults.integer(forKey: Key.quietEnd)
        let paused = defaults.double(forKey: Key.pausedUntil)
        pausedUntil = paused > 0 ? Date(timeIntervalSince1970: paused) : nil
        autoCopyCodes = defaults.bool(forKey: Key.autoCopyCodes)
        if let data = defaults.data(forKey: Key.hotKey),
           let combo = try? JSONDecoder().decode(HotKeyCombo.self, from: data) {
            hotKey = combo
        } else {
            hotKey = .standard
        }
        hotKeyEnabled = defaults.bool(forKey: Key.hotKeyEnabled)
        let seen = defaults.double(forKey: Key.lastSeen)
        lastSeen = seen > 0 ? Date(timeIntervalSince1970: seen) : Date()
        onboardingDone = defaults.bool(forKey: Key.onboardingDone)
        swipeRightAction = SwipeAction(rawValue: defaults.string(forKey: Key.swipeRight) ?? "") ?? .toggleRead
        swipeLeftAction = SwipeAction(rawValue: defaults.string(forKey: Key.swipeLeft) ?? "") ?? .archive
        let scale = defaults.double(forKey: Key.textScale)
        textScale = scale > 0 ? min(max(scale, Self.textScaleRange.lowerBound), Self.textScaleRange.upperBound) : 1
        showFormatted = defaults.bool(forKey: Key.showFormatted)
        loadRemoteContent = defaults.bool(forKey: Key.loadRemoteContent)
        sendDelay = min(60, max(0, defaults.integer(forKey: Key.sendDelay)))
        quoteOriginal = defaults.bool(forKey: Key.quoteOriginal)
        sendConfirmed = defaults.bool(forKey: Key.sendConfirmed)
        popoverSize = PopoverSize(rawValue: defaults.string(forKey: Key.popoverSize) ?? "") ?? .compact
        isReady = true
        if seen <= 0 { defaults.set(lastSeen.timeIntervalSince1970, forKey: Key.lastSeen) }
    }

    private func save(_ value: Any?, _ key: String) {
        guard isReady else { return }
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        onChange?(key)
    }

    var isPaused: Bool {
        guard let pausedUntil else { return false }
        return pausedUntil > Date()
    }

    func isQuiet(at date: Date = Date()) -> Bool {
        quietEnabled && QuietHours.contains(date, start: quietStart, end: quietEnd)
    }
}
