import AppKit
import UserNotifications

/// What a notification carries about its message: the key; for a notification about a
/// message (not about a reply), that message's own id and the time it came in, since two
/// messages can carry the same key; and, from version 1.2 on, the sender and subject it
/// showed, with which a message that has left MailBar's list is still acted on.
struct NotifiedMail: Equatable {
    var key: String
    var id: String?
    var received: Date?
    var sender: String?
    var subject: String?
}

extension NotifiedMail {
    /// What is put into a notification about `message`.
    static func info(for message: MailMessage) -> [String: Any] {
        ["key": message.stableKey, "id": message.id, "received": message.date.timeIntervalSince1970,
         "sender": message.sender, "subject": message.subject]
    }

    /// What a notification that was posted with `info` says; nil when it names no message.
    init?(info: [AnyHashable: Any]) {
        guard let key = info["key"] as? String else { return nil }
        self.key = key
        id = info["id"] as? String
        received = (info["received"] as? Double).map { Date(timeIntervalSince1970: $0) }
        sender = info["sender"] as? String
        subject = info["subject"] as? String
    }
}

/// Posts MailBar's own notifications (new mail, verification codes, reminders) and passes on
/// what the user does with them.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private enum Category {
        static let mail = "MAIL"
        static let code = "MAIL_CODE"
        static let reminder = "REMINDER"
    }

    private enum ActionID {
        static let markRead = "MARK_READ"
        static let copyCode = "COPY_CODE"
        static let later = "REMIND_1H"
    }

    /// Called when a notification is clicked: it opens the message the notification was about.
    var onOpen: ((NotifiedMail) -> Void)?
    var onMarkRead: ((NotifiedMail) -> Void)?
    var onCopyCode: ((String) -> Void)?
    /// Called when "Remind me in 1 hour" is chosen.
    var onRemindLater: ((NotifiedMail) -> Void)?

    private var center: UNUserNotificationCenter { .current() }

    func configure() {
        center.delegate = self
        let markRead = UNNotificationAction(identifier: ActionID.markRead, title: L("Mark as Read"))
        let later = UNNotificationAction(identifier: ActionID.later, title: L("Remind Me in 1 Hour"))
        let copyCode = UNNotificationAction(identifier: ActionID.copyCode, title: L("Copy Code"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Category.mail, actions: [markRead, later], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.code, actions: [copyCode, markRead], intentIdentifiers: []),
            UNNotificationCategory(identifier: Category.reminder, actions: [later], intentIdentifiers: []),
        ])
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// Asks macOS for permission the first time; returns whether notifications are allowed.
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func postMail(_ message: MailMessage, preview: String?, code: String?, accountName: String, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = message.senderName
        content.subtitle = message.displaySubject
        var info = NotifiedMail.info(for: message)
        if let code {
            content.body = L("Verification code: %@", code)
            content.categoryIdentifier = Category.code
            info["code"] = code
        } else {
            content.body = preview.map { String($0.prefix(180)) } ?? ""
            content.categoryIdentifier = Category.mail
        }
        content.userInfo = info
        content.threadIdentifier = message.accountID
        if !accountName.isEmpty { content.summaryArgument = accountName }
        if sound { content.sound = .default }
        add(content, id: "mail:" + message.stableKey)
    }

    func postReminder(_ message: MailMessage, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = L("Reminder: %@", message.senderName)
        content.body = message.displaySubject
        content.categoryIdentifier = Category.reminder
        content.userInfo = NotifiedMail.info(for: message)
        if sound { content.sound = .default }
        add(content, id: "reminder:" + message.stableKey)
    }

    /// Something the user asked for did not happen (a reply was not sent). Clicking it opens
    /// the message the reply was written under: it carries no message id, the draft knows it.
    func postProblem(title: String, body: String, key: String, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["key": key]
        if sound { content.sound = .default }
        add(content, id: "problem:" + key)
    }

    /// Takes back what was said about replies that have since been sent, opened or discarded.
    func withdrawProblems(keys: [String]) {
        guard !keys.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: keys.map { "problem:" + $0 })
    }

    /// Takes back the notifications of messages that have since been read or removed.
    func withdraw(keys: [String]) {
        guard !keys.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: keys.flatMap { ["mail:" + $0, "reminder:" + $0] })
    }

    private func add(_ content: UNNotificationContent, id: String) {
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let mail = NotifiedMail(info: info)
        let code = info["code"] as? String
        let action = response.actionIdentifier
        await MainActor.run {
            switch action {
            case ActionID.markRead:
                if let mail { self.onMarkRead?(mail) }
            case ActionID.copyCode:
                if let code { self.onCopyCode?(code) }
            case ActionID.later:
                if let mail { self.onRemindLater?(mail) }
            case UNNotificationDefaultActionIdentifier:
                if let mail { self.onOpen?(mail) }
            default:
                break
            }
        }
    }
}
