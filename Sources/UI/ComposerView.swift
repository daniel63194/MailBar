import SwiftUI

/// Writing a reply right under the message it answers. Mail sends it; nothing else opens.
struct ComposerView: View {
    let model: AppModel
    let message: MailMessage
    /// nil while the message is still loading: the reply can be written, but not sent yet,
    /// because who it goes to is not known.
    let detail: MailDetail?
    /// The message's text as it is on screen when it is shown formatted; nil when the plain
    /// text is what is shown. A reply quotes what was read.
    var shownText: String?

    @FocusState private var focused: Bool
    @State private var textHeight = 0.0
    @State private var showsAllRecipients = false
    @State private var showsQuote = false
    @State private var memo = ComposerMemo()

    private static let minHeight = 76.0
    private static let maxHeight = 190.0
    /// More recipients than this are folded away behind their number.
    private static let foldAfter = 3

    private var recipients: ReplyRecipients? {
        guard let detail else { return nil }
        let plan = memo.plan(for: message, detail: detail, model: model)
        return model.composer.replyAll ? plan.all : plan.one
    }

    /// Reply All is only offered when it would reach somebody a plain reply doesn't.
    private var replyAllDiffers: Bool {
        guard let detail else { return false }
        return memo.plan(for: message, detail: detail, model: model).differ
    }

    private var isEncrypted: Bool { detail?.isEncrypted == true }

    /// The message is answered in Mail, not here: it is encrypted, or MailBar can't tell.
    private var isAnsweredInMail: Bool { detail?.isAnsweredInMail == true }

    private var hasText: Bool {
        !model.composer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// True for a reply that was handed to Mail once without an answer coming back.
    private var mayHaveBeenSent: Bool {
        model.drafts.problemKeys.contains(message.stableKey)
            && model.drafts.draft(for: message.stableKey)?.sendState == .unconfirmed
    }

    private var canSend: Bool {
        detail != nil && !isAnsweredInMail && model.undo.send == nil && !model.isBusy && hasText
    }

    /// The original as it will stand under the reply; nil when it is left out.
    private var quote: String? {
        guard let detail else { return nil }
        return memo.quote(for: message, detail: detail, shown: shownText, model: model)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let note = replyToNote {
                note_(note, symbol: "arrow.triangle.branch", color: .secondary)
            }
            if isEncrypted {
                note_(L("This message is encrypted. Reply to it in Mail, so that your answer is encrypted too."),
                      symbol: "lock.fill", color: .secondary)
            } else if isAnsweredInMail {
                note_(AppModel.cannotTellIfEncrypted, symbol: "questionmark.circle", color: .secondary)
            } else if detail?.isUnchecked == true {
                note_(L("MailBar couldn't read this message in full itself, so a reply written here doesn't quote it."),
                      symbol: "info.circle", color: .secondary)
            }
            if model.drafts.saveFailed {
                note_(L("MailBar can't save what you write right now: the disk may be full. Until it can, your text is lost if MailBar quits."),
                      symbol: "externaldrive.badge.exclamationmark", color: .orange)
            }
            if let error = model.composer.error {
                note_(error, symbol: "exclamationmark.triangle.fill", color: .orange)
            }
            if let hint = model.replyHint(for: message, detail: detail) {
                note_(hint, symbol: "checkmark.circle", color: .secondary)
            }
            editor
            if showsQuote, let quote {
                quoteView(quote)
            }
            if let question = model.composer.question, let detail {
                questionBar(question, detail: detail)
            } else {
                controls
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(Color.primary.opacity(0.04))
        .onAppear { focused = true }
        .onChange(of: model.composer.focusTick) { focused = true }
    }

    private func note_(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Who it goes to

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: model.composer.replyAll ? "arrowshape.turn.up.left.2.fill" : "arrowshape.turn.up.left.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
                .padding(.top, 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                if let recipients {
                    let limit = showsAllRecipients ? Int.max : Self.foldAfter
                    let to = Array(recipients.to.prefix(limit))
                    let cc = Array(recipients.cc.prefix(max(0, limit - to.count)))
                    let folded = recipients.to.count + recipients.cc.count - to.count - cc.count
                    Text(L("To: %@", Self.list(to)))
                        .help(Self.addresses(recipients.to))
                    if !cc.isEmpty {
                        Text(L("Cc: %@", Self.list(cc)))
                            .foregroundStyle(.secondary)
                            .help(Self.addresses(recipients.cc))
                    }
                    if folded > 0 {
                        // Everybody a reply goes to can be read before it is sent.
                        Button(folded == 1 ? L("and 1 more…") : L("and %d more…", folded)) { showsAllRecipients = true }
                            .buttonStyle(.link)
                            .help(Self.addresses(recipients.to + recipients.cc))
                    }
                } else {
                    // Until the message is read, whom the reply goes to is not known: it can
                    // be a Reply-To address and not the sender.
                    Text(L("To: %@", "…"))
                        .lineLimit(1)
                }
            }
            .font(.system(size: 12))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

            if replyAllDiffers {
                Picker(L("Reply to"), selection: Binding(
                    get: { model.composer.replyAll },
                    set: { model.setReplyAll($0) })
                ) {
                    Text(L("Reply")).tag(false)
                    Text(L("Reply All")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }

            Button {
                model.closeComposer()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(L("Put the reply away; it is kept as a draft (Esc)"))
            .accessibilityLabel(L("Put the reply away"))
        }
    }

    /// Said when the answer goes somewhere else than the message came from: the sender asked
    /// for that, which is common for mailing lists and worth a look everywhere else.
    private var replyToNote: String? {
        guard let detail, !detail.replyToHeader.isEmpty else { return nil }
        return memo.plan(for: message, detail: detail, model: model).replyToNote
    }

    /// "Ada Lovelace <ada@example.com>, team@example.com": the addresses are always shown,
    /// because they are what the reply is checked against before it is sent.
    private static func list(_ people: [MailAddress]) -> String {
        people.map(\.shown).joined(separator: ", ")
    }

    private static func addresses(_ people: [MailAddress]) -> String {
        people.map(\.shownAddress).joined(separator: "\n")
    }

    // MARK: The text

    private var editor: some View {
        let text = Binding(get: { model.composer.text }, set: { model.setReplyText($0) })
        return TextEditor(text: text)
            .font(.system(size: 13))
            .scrollContentBackground(.hidden)
            .focused($focused)
            .disabled(model.composer.isHandingOver)
            .frame(height: min(max(textHeight + 14, Self.minHeight), Self.maxHeight))
            .padding(.horizontal, 3)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor).opacity(0.75)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(focused ? 0.28 : 0.14)))
            .overlay(alignment: .topLeading) {
                if model.composer.text.isEmpty {
                    Text(L("Write your reply…"))
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 8)
                        .padding(.top, 5)
                        .allowsHitTesting(false)
                }
            }
            // The same text, drawn out of sight, says how tall the field wants to be.
            .background(alignment: .topLeading) {
                Text(model.composer.text + " ")
                    .font(.system(size: 13))
                    .padding(.horizontal, 8)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: TextHeightKey.self, value: Double(proxy.size.height))
                    })
            }
            .onPreferenceChange(TextHeightKey.self) { textHeight = $0 }
            .accessibilityLabel(L("Your reply"))
    }

    /// What goes out below the reply, to be read before it is sent.
    private func quoteView(_ quote: String) -> some View {
        ScrollView {
            Text(quote)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
        .frame(height: 84)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
        .accessibilityLabel(L("The original message, as it is quoted below your reply"))
    }

    // MARK: Send and the rest

    private var controls: some View {
        HStack(spacing: 8) {
            Toggle(L("Include the original message"), isOn: Binding(
                get: { model.composer.includeOriginal },
                set: { model.setIncludeOriginal($0) }))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .help(L("Quotes the message you are answering below your text"))
                .disabled(isAnsweredInMail || detail?.isUnchecked == true)
            if quote != nil {
                Button(showsQuote ? L("Hide") : L("Show")) { showsQuote.toggle() }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                    .help(L("Shows what will be quoted below your reply"))
            }

            Spacer(minLength: 4)

            Menu {
                Button(L("Continue in Mail")) {
                    if let detail { model.continueReplyInMail(to: message, detail: detail, quoting: shownText) }
                }
                .disabled(detail == nil)
                Divider()
                Button(L("Discard Draft"), role: .destructive) { model.discardReply() }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14))
                    .frame(width: 24, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("More"))
            .accessibilityLabel(L("More"))

            if isAnsweredInMail {
                Button(L("Continue in Mail")) {
                    if let detail { model.continueReplyInMail(to: message, detail: detail, quoting: shownText) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy)
            } else {
                Button {
                    if let detail { model.sendReply(to: message, detail: detail, quoting: shownText) }
                } label: {
                    Label(sendTitle, systemImage: "paperplane.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSend)
                .help(model.prefs.sendDelay > 0
                    ? L("Send the reply (⌘↩). You have %d seconds to take it back.", model.prefs.sendDelay)
                    : L("Send the reply (⌘↩)"))
            }
        }
    }

    /// The button says how many people the reply goes to when it is more than one.
    private var sendTitle: String {
        if mayHaveBeenSent { return L("Send Again…") }
        let count = recipients?.allAddresses.count ?? 1
        return count > 1 ? L("Send to %d People", count) : L("Send")
    }

    /// Asked in place of the buttons. Neither answer has a keyboard shortcut: a key that is
    /// held down, or pressed out of habit, must not be able to say yes.
    private func questionBar(_ question: SendQuestion, detail: MailDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(questionText(question), systemImage: question == .sendAgain ? "exclamationmark.triangle.fill" : "paperplane")
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button(L("Cancel")) {
                    model.composer.question = nil
                    focused = true
                }
                Button(question == .sendAgain ? L("Send Again") : L("Send")) {
                    model.sendReply(to: message, detail: detail, quoting: shownText, confirmed: true)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.orange.opacity(question == .sendAgain ? 0.14 : 0.0)))
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(question == .sendAgain ? 0.0 : 0.1)))
    }

    private func questionText(_ question: SendQuestion) -> String {
        switch question {
        case .sendAgain:
            return L("This reply may already have been sent. Look in Mail's Sent mailbox first. Send it again?")
        case .firstSend:
            return model.prefs.sendDelay > 0
                ? L("Mail will send this reply from your account. After Send you have %d seconds to take it back; then it is on its way.", model.prefs.sendDelay)
                : L("Mail will send this reply from your account, at once. It can't be taken back.")
        }
    }
}

private struct TextHeightKey: PreferenceKey {
    static let defaultValue = 0.0

    static func reduce(value: inout Double, nextValue: () -> Double) {
        value = max(value, nextValue())
    }
}

/// Shown under a message that has a reply waiting to be finished.
struct DraftBar: View {
    let model: AppModel
    let message: MailMessage
    var detail: MailDetail?

    var body: some View {
        let hasProblem = model.drafts.problemKeys.contains(message.stableKey)
        let unsure = hasProblem && model.drafts.draft(for: message.stableKey)?.sendState == .unconfirmed
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: unsure ? "questionmark.circle.fill" : hasProblem ? "exclamationmark.triangle.fill" : "pencil.line")
                    .font(.system(size: 12))
                    .foregroundStyle(hasProblem ? Color.orange : Color.secondary)
                Text(!hasProblem
                    ? L("You started a reply to this message.")
                    : unsure ? L("Your reply to this message may not have been sent.") : L("Your reply to this message wasn't sent."))
                    .font(.system(size: 12))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(L("Discard")) { model.discardDraft(of: message) }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                Button(L("Continue")) { model.startReply(to: message) }
                    .controlSize(.small)
            }
            if let hint = model.replyHint(for: message, detail: detail) {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04))
    }
}

/// Shown at the top of the list while a reply that was sent off from here did not go out, or
/// may not have. It stays until the reply has been looked at.
struct ReplyProblemBar: View {
    let model: AppModel

    var body: some View {
        let problems = model.problemDrafts
        if !problems.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                Text(Self.text(problems))
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(L("Show")) { model.showReplyProblems() }
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.12))
        }
    }

    /// "Not sent" and "may not have been sent" are never said of each other: the second
    /// asks for a look in Mail's Sent mailbox before anything is sent again.
    static func text(_ problems: [ReplyDraft]) -> String {
        let unsure = problems.filter { $0.sendState == .unconfirmed }.count
        guard problems.count == 1, let draft = problems.first else {
            if unsure == 0 { return L("%d replies were not sent.", problems.count) }
            if unsure == problems.count { return L("%d replies may not have been sent.", problems.count) }
            return L("%d replies were not sent, or may not have been.", problems.count)
        }
        // Whom it was for, as the To line, the countdown and the quit question said: the
        // address a Reply-To asked for, not the sender's own name. A draft from before that
        // was written down names the sender of a plain reply, and nobody for a reply to all
        // (whom else it went to was not kept).
        let recipients = draft.sentTo ?? (draft.replyAll ? [] : draft.message.map { [$0.senderAddress] } ?? [])
        if recipients.count > 1 {
            return unsure == 1
                ? L("Your reply to %d people may not have been sent.", recipients.count)
                : L("Your reply to %d people wasn't sent.", recipients.count)
        }
        guard let name = draft.message?.replyRecipientForText(recipients) else {
            return unsure == 1 ? L("A reply may not have been sent") : L("A reply was not sent")
        }
        return unsure == 1
            ? L("Your reply to %@ may not have been sent.", name)
            : L("Your reply to %@ wasn't sent.", name)
    }
}

/// What the composer shows beside the reply and has no need to work out again at every key
/// press: who the reply goes to and what it quotes are read from the message, which is as
/// long as its sender liked.
@MainActor
final class ComposerMemo {
    struct Plan {
        let one: ReplyRecipients
        let all: ReplyRecipients
        /// True when Reply All reaches somebody a plain reply doesn't.
        let differ: Bool
        let replyToNote: String?
    }

    private var planKey: [String] = []
    private var plan: Plan?
    private var quoteKey: [String] = []
    private var quote: String?

    func plan(for message: MailMessage, detail: MailDetail, model: AppModel) -> Plan {
        let key = [message.sender, detail.fromHeader, detail.replyToHeader, detail.toHeader, detail.ccHeader] + detail.ownAddresses
        if let plan, key == planKey { return plan }
        let one = model.replyRecipients(for: message, detail: detail, all: false)
        let all = model.replyRecipients(for: message, detail: detail, all: true)
        var note: String?
        if !detail.replyToHeader.isEmpty {
            let from = AddressParser.parse(detail.fromHeader.isEmpty ? message.sender : detail.fromHeader).first
            let replyTo = AddressParser.parse(detail.replyToHeader).map { $0.address.lowercased() }
            if let from, !replyTo.isEmpty, !replyTo.contains(from.address.lowercased()) {
                note = L("This message came from %@, and asks for replies at another address.", from.shownAddress.lowercased())
            }
        }
        let made = Plan(one: one, all: all, differ: one.allAddresses != all.allAddresses, replyToNote: note)
        planKey = key
        plan = made
        return made
    }

    func quote(for message: MailMessage, detail: MailDetail, shown: String?, model: AppModel) -> String? {
        let key = [
            message.id, message.sender, String(message.date.timeIntervalSinceReferenceDate),
            model.composer.includeOriginal ? "1" : "0", detail.isEncrypted ? "1" : "0",
            detail.isUnchecked ? "1" : "0", shown == nil ? "0" : "1", shown ?? detail.body,
        ]
        if key == quoteKey { return quote }
        let made = model.replyQuote(for: message, detail: detail, quoting: shown)
        quoteKey = key
        quote = made
        return made
    }
}
