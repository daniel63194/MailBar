import AppKit
import Foundation

/// The made-up situations the app can be drawn in without talking to Mail: for the layout
/// snapshots (see DebugSnapshot) and for screenshots that don't show anybody's real mail.
enum SampleScene: String {
    case list, detail, search, snoozed, empty, permission, notRunning = "notrunning"
    /// A formatted newsletter; a reply being written; a message that can still be un-archived;
    /// the list pulled down; a row swiped aside.
    case html, compose, undo, pull, swipe
    /// The question before the first reply ever sent; a reply waiting out its undo time; a
    /// reply that did not go out; the replies in progress.
    case confirm, sending, notSent = "notsent", drafts
    case settingsGeneral = "settings-general"
    case settingsMessages = "settings-messages"
    case settingsNotifications = "settings-notifications"
    case settingsPeople = "settings-people"
    case settingsAbout = "settings-about"
    case onboarding

    var settingsTab: SettingsTab? {
        switch self {
        case .settingsGeneral: return .general
        case .settingsMessages: return .messages
        case .settingsNotifications: return .notifications
        case .settingsPeople: return .people
        case .settingsAbout: return .about
        default: return nil
        }
    }
}

@MainActor
enum SampleData {
    static let detail = MailDetail(
        to: "you@example.com, team@example.com",
        cc: "",
        attachments: ["Engine notes.pdf", "Diagram p3.png"],
        body: """
        Hello,

        Here are the notes on the analytical engine we talked about. The first section covers the \
        mill and the store; the second walks through the Bernoulli numbers example step by step.

        Could you look through the diagram on page three before Thursday? I think the variable \
        cards are labelled the wrong way round, but I'd like a second pair of eyes. The scans are \
        also at https://example.com/engine/notes if that's easier.

        Best,
        Ada

        On 7 Dec 2026, at 16:20, Charles Babbage <charles@example.com> wrote:

        Could you send me your notes when they are ready? I would like to print them with the paper.
        """,
        isTruncated: false,
        unsubscribe: nil,
        fromHeader: "Ada Lovelace <ada@example.com>",
        toHeader: "you@example.com, Engine Team <team@example.com>",
        ownAddresses: ownAddresses)

    static let ownAddresses = ["you@example.com", "you@work.example.com"]

    /// What opening a sample message shows: the long example for Ada's message, the newsletter
    /// as a real formatted message, and for the others their own text, so the demo doesn't put
    /// one message's body under another's subject.
    static func detail(for message: MailMessage) -> MailDetail {
        guard let sample = samples.first(where: { $0.subject == message.subject }),
              sample.subject != "Notes on the analytical engine" else { return detail }
        if sample.sender.hasPrefix("Example Newsletter"),
           let formatted = MailDetail(
            parsed: MIMEParser.parse(newsletterSource), ownAddresses: ownAddresses, wasRepliedTo: false) {
            return formatted
        }
        return MailDetail(
            to: "you@example.com", cc: "", attachments: sample.subject.contains("receipt") ? ["Receipt-2026-12.pdf"] : [],
            body: sample.preview, isTruncated: false,
            unsubscribe: nil,
            fromHeader: sample.sender,
            toHeader: "you@example.com",
            ownAddresses: ownAddresses,
            wasRepliedTo: sample.subject.hasPrefix("Re:"))
    }

    // MARK: A formatted message

    /// A newsletter the way Mail hands a message over: its raw source, every byte as one
    /// character. It goes through the same reading as real mail: an HTML part in UTF-8, a
    /// plain-text alternative, a picture that travels inside the message, and two pictures
    /// that would be fetched from the internet (and are not, unless the user asks).
    static let newsletterSource: String = {
        let html = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>The Example Weekly</title></head>
        <body style="margin:0;padding:0;background-color:#f2efe9;">
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="#f2efe9"><tr><td align="center" style="padding:22px 12px;">
        <table role="presentation" width="600" cellpadding="0" cellspacing="0" style="width:600px;max-width:100%;background-color:#ffffff;border-radius:10px;">
        <tr><td style="padding:20px 28px;background-color:#1f3a5f;border-radius:10px 10px 0 0;">
        <img src="cid:logo@example.com" width="36" height="36" alt="" style="vertical-align:middle;border-radius:8px;">
        <span style="font:600 19px -apple-system,Helvetica,Arial,sans-serif;color:#ffffff;padding-left:10px;vertical-align:middle;">The Example Weekly</span>
        </td></tr>
        <tr><td><img src="https://example.com/newsletter/loom.jpg" width="600" height="150" alt="A Jacquard loom" style="display:block;width:100%;height:150px;background-color:#dfe6ee;color:#5b6b7c;font:13px -apple-system,Helvetica,Arial,sans-serif;"></td></tr>
        <tr><td style="padding:24px 28px 6px;font:15px/1.5 -apple-system,Helvetica,Arial,sans-serif;color:#222222;">
        <h1 style="margin:0 0 10px;font-size:23px;line-height:1.25;">Five ideas worth your time</h1>
        <p style="margin:0 0 18px;color:#555555;">A short read on mechanical computation, a long one on weaving, and three links we couldn’t stop talking about.</p>
        <h2 style="margin:0 0 4px;font-size:16px;">1 · The mill and the store</h2>
        <p style="margin:0 0 16px;">Why the engine keeps its numbers apart from the place where it works on them — and why every machine since has done the same.</p>
        <h2 style="margin:0 0 4px;font-size:16px;">2 · Cards that carry a pattern</h2>
        <p style="margin:0 0 16px;">A loom in Lyon wove a portrait from twenty-four thousand punched cards. “It weaves algebraical patterns,” a reader wrote to us, “just as the loom weaves flowers and leaves.”</p>
        <h2 style="margin:0 0 4px;font-size:16px;">3 · Three links</h2>
        <p style="margin:0 0 20px;">Difference tables by hand, a café that still uses a mechanical till, and the best explanation of carrying we have seen.</p>
        <p style="margin:0 0 22px;"><a href="https://example.com/weekly/212" style="display:inline-block;padding:10px 18px;background-color:#1f3a5f;color:#ffffff;text-decoration:none;border-radius:6px;font-weight:600;">Read the whole issue</a></p>
        </td></tr>
        <tr><td style="padding:14px 28px 22px;font:12px/1.5 -apple-system,Helvetica,Arial,sans-serif;color:#8a8a8a;border-top:1px solid #eeeeee;">
        You receive this because you subscribed at example.com. <a href="https://example.com/unsubscribe" style="color:#8a8a8a;">Unsubscribe</a>
        <img src="https://example.com/open.gif?id=212" width="1" height="1" alt="">
        </td></tr>
        </table>
        </td></tr></table>
        </body></html>
        """
        let text = """
        THE EXAMPLE WEEKLY

        Five ideas worth your time

        A short read on mechanical computation, a long one on weaving, and three links we couldn’t stop talking about.

        1 · The mill and the store
        Why the engine keeps its numbers apart from the place where it works on them.

        2 · Cards that carry a pattern
        A loom in Lyon wove a portrait from twenty-four thousand punched cards.

        3 · Three links
        Difference tables by hand, a café that still uses a mechanical till, and the best explanation of carrying we have seen.

        Read the whole issue: https://example.com/weekly/212
        Unsubscribe: https://example.com/unsubscribe
        """
        let logo = logoPNG.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
        let source = """
        From: Example Newsletter <news@example.com>
        To: you@example.com
        Subject: This week: five ideas worth your time
        Date: Tue, 8 Dec 2026 09:00:00 +0000
        Message-ID: <sample-4@example.com>
        List-Unsubscribe: <https://example.com/unsubscribe>
        MIME-Version: 1.0
        Content-Type: multipart/related; boundary="=_related"

        --=_related
        Content-Type: multipart/alternative; boundary="=_alternative"

        --=_alternative
        Content-Type: text/plain; charset=utf-8
        Content-Transfer-Encoding: 8bit

        \(text)
        --=_alternative
        Content-Type: text/html; charset=utf-8
        Content-Transfer-Encoding: 8bit

        \(html)
        --=_alternative--
        --=_related
        Content-Type: image/png; name="logo.png"
        Content-Transfer-Encoding: base64
        Content-ID: <logo@example.com>
        Content-Disposition: inline; filename="logo.png"

        \(logo)
        --=_related--

        """
        // Mail hands the bytes over one character each, so UTF-8 text arrives looking garbled;
        // putting that right is part of what is being shown here.
        return String(data: Data(source.utf8), encoding: .isoLatin1) ?? source
    }()

    /// A small picture to travel inside the sample newsletter.
    private static let logoPNG: Data = {
        let side = 72
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return Data() }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let bounds = NSRect(x: 0, y: 0, width: side, height: side)
        NSGradient(starting: NSColor(red: 0.98, green: 0.72, blue: 0.25, alpha: 1), ending: NSColor(red: 0.93, green: 0.42, blue: 0.2, alpha: 1))?
            .draw(in: NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16), angle: -60)
        NSColor.white.setStroke()
        for (index, inset) in [14.0, 23.0, 32.0].enumerated() {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset))
            ring.lineWidth = index == 2 ? 6 : 3.5
            ring.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }()

    /// Puts the model where a scene wants it: a message open, a reply begun, a gesture half done.
    static func open(_ scene: SampleScene, in model: AppModel) {
        func message(from address: String) -> MailMessage? {
            model.listed.first { $0.senderAddress == address }
        }
        switch scene {
        case .detail:
            if let ada = message(from: "ada@example.com") ?? model.listed.first { model.open(ada) }
        case .html:
            if let newsletter = message(from: "news@example.com") { model.open(newsletter) }
        case .compose:
            if let ada = message(from: "ada@example.com") {
                model.startReply(to: ada, all: true)
                model.setReplyText("Thank you, Ada. I read the notes last night: the second section is much clearer now.\n\nI'll go through the diagram on page three tomorrow and send you my comments before Thursday.")
            }
        case .confirm, .sending:
            if let ada = message(from: "ada@example.com") {
                model.prefs.sendConfirmed = scene == .sending
                model.prefs.sendDelay = 10
                model.startReply(to: ada, all: false)
                model.setReplyText("Thank you, Ada. I'll go through the diagram on page three tomorrow and send you my comments before Thursday.")
                model.sendReply(to: ada, detail: detail(for: ada))
            }
        case .notSent, .drafts:
            if let ada = message(from: "ada@example.com"), let alan = message(from: "alan@example.com") {
                var unsure = ReplyDraft(
                    messageKey: ada.stableKey, text: "Thank you, Ada. I'll send you my comments before Thursday.",
                    replyAll: false, includeOriginal: true, updated: Date())
                unsure.sendState = .unconfirmed
                unsure.message = ada
                model.drafts.save(unsure)
                if scene == .drafts {
                    var begun = ReplyDraft(
                        messageKey: alan.stableKey, text: "Tuesday suits me. Same place as last time?",
                        replyAll: false, includeOriginal: true, updated: Date().addingTimeInterval(-600))
                    begun.message = alan
                    model.drafts.save(begun)
                    model.prefs.filter = .drafts
                }
            }
        case .undo:
            if model.listed.count > 2 { model.remove(model.listed[2], archive: true) }
        case .pull:
            model.gestures.pullOffset = 62
            model.gestures.pullArmed = true
        case .swipe:
            if model.listed.count > 3 {
                model.gestures.swipeRowID = model.listed[3].id
                model.gestures.swipeOffset = -168
                model.gestures.swipeAction = .archive
                model.gestures.swipeArmed = true
            }
        default:
            break
        }
    }

    private struct Sample {
        let sender: String
        let subject: String
        /// How long ago it arrived, in seconds.
        let age: Double
        let isRead: Bool
        let isFlagged: Bool
        let account: String
        let preview: String
    }

    private static let samples: [Sample] = [
        Sample(sender: "Example Bank <no-reply@bank.example.com>", subject: "Your verification code",
               age: 2 * 60, isRead: false, isFlagged: false, account: "a",
               preview: "Your verification code is 482913. It expires in 10 minutes. If you didn't ask for it, ignore this message."),
        Sample(sender: "Ada Lovelace <ada@example.com>", subject: "Notes on the analytical engine",
               age: 9 * 60, isRead: false, isFlagged: true, account: "a",
               preview: "Hello, here are the notes on the analytical engine we talked about. The first section covers the mill and the store; the second walks through the Bernoulli numbers example."),
        Sample(sender: "build-bot@example.com", subject: "Nightly build passed",
               age: 50 * 60, isRead: false, isFlagged: false, account: "b",
               preview: "All 1,204 tests passed in 6 minutes 12 seconds. Artifacts are attached to the run."),
        Sample(sender: "\"Hopper, Grace\" <grace@example.com>", subject: "Re: Compiler meeting moved to Thursday",
               age: 3 * 3600, isRead: true, isFlagged: false, account: "b",
               preview: "Thursday at 10 works for me. I'll bring the listing with the subroutine library so we can go through it together."),
        Sample(sender: "Example Newsletter <news@example.com>", subject: "This week: five ideas worth your time",
               age: 26 * 3600, isRead: true, isFlagged: false, account: "a",
               preview: "A short read on mechanical computation, a long one on weaving, and three links we couldn't stop talking about."),
        Sample(sender: "Alan Turing <alan@example.com>", subject: "Lunch next week?",
               age: 3 * 86_400, isRead: false, isFlagged: false, account: "a",
               preview: "I'm in town from Tuesday. Any day but Wednesday suits me, and I still owe you for last time."),
        Sample(sender: "Billing <billing@example.com>", subject: "Your receipt for December",
               age: 5 * 86_400, isRead: true, isFlagged: false, account: "b",
               preview: "Thank you for your payment. Your receipt for December is attached; no action is needed."),
        Sample(sender: "Katherine Johnson <kj@example.com>", subject: "Trajectory figures attached",
               age: 12 * 86_400, isRead: true, isFlagged: true, account: "a",
               preview: "The figures for the re-entry window are attached. The second sheet has the corrections we discussed."),
    ]

    static func apply(_ scene: SampleScene, to model: AppModel) {
        let accounts = [
            MailAccount(id: "a", name: "Personal", unread: 1280),
            MailAccount(id: "b", name: "Work", unread: 4),
        ]
        if let tab = scene.settingsTab { model.settingsTab = tab }

        switch scene {
        case .permission:
            model.store.loadSample(accounts: accounts, messages: [], unreadTotal: 0, phase: .needsPermission)
            return
        case .notRunning:
            model.store.loadSample(accounts: accounts, messages: [], unreadTotal: 0, phase: .mailNotRunning)
            return
        case .empty:
            model.store.loadSample(accounts: accounts, messages: [], unreadTotal: 0, phase: .loaded)
            return
        default:
            break
        }

        let now = Date()
        var messages: [MailMessage] = []
        var previews: [String: String] = [:]
        for (index, sample) in samples.enumerated() {
            let message = MailMessage(
                accountID: sample.account, mailID: index + 1, date: now.addingTimeInterval(-sample.age),
                isRead: sample.isRead, isFlagged: sample.isFlagged, messageID: "sample-\(index)@example.com",
                sender: sample.sender, subject: sample.subject)
            messages.append(message)
            previews[message.stableKey] = sample.preview
        }
        model.store.loadSample(accounts: accounts, messages: messages, unreadTotal: 1284, phase: .loaded)
        model.previews.seed(previews)
        model.people.setVIP("ada@example.com", true)
        model.people.setVIP("@work.example.com", true)
        model.people.setMuted("offers@shop.example.com", true)

        switch scene {
        case .search:
            model.searchText = "engine"
        case .snoozed:
            model.snoozes.snooze(messages[5], until: now.addingTimeInterval(20 * 3600))
            model.snoozes.snooze(messages[3], until: now.addingTimeInterval(2 * 3600))
            model.prefs.filter = .snoozed
        case .list:
            // One reminder that has come due, to show how it is pinned to the top.
            model.snoozes.snooze(messages[7], until: now.addingTimeInterval(-60))
            _ = model.snoozes.fireDue(now: now)
        default:
            break
        }
    }
}
