import SwiftUI

/// One message in the list.
struct MessageRow: View {
    let model: AppModel
    let message: MailMessage
    let showsAccount: Bool

    @State private var hovering = false

    private var isHighlighted: Bool { model.highlightedID == message.id }

    /// How far this row is pushed aside by a swipe, and what letting go would do; nil for
    /// every row but the one under the fingers.
    private var swipe: (offset: Double, action: SwipeAction, armed: Bool)? {
        let gestures = model.gestures
        guard gestures.swipeRowID == message.id else { return nil }
        return (gestures.swipeOffset, gestures.swipeAction, gestures.swipeArmed)
    }
    private var isVIP: Bool { model.people.isVIP(message.senderAddress) }
    private var snooze: SnoozedItem? { model.snoozes.item(for: message.stableKey) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(message.isRead ? Color.clear : Color.accentColor)
                .frame(width: 7, height: 7)
                .padding(.top, 12)

            AvatarView(
                initials: message.senderInitials,
                seed: message.senderAddress.isEmpty ? message.senderName : message.senderAddress)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                titleLine
                Text(message.displaySubject)
                    .font(.system(size: 12, weight: message.isRead ? .regular : .medium))
                    .foregroundStyle(message.isRead ? .secondary : .primary)
                    .lineLimit(1)
                if model.prefs.showPreviews, let preview = model.previews.text(for: message) {
                    Text(preview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                tagLine
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(background))
        .offset(x: swipe?.offset ?? 0)
        .background {
            if let swipe {
                SwipeBackdrop(action: swipe.action, offset: swipe.offset, armed: swipe.armed, message: message)
            }
        }
        .background(GeometryReader { proxy in
            Color.clear.preference(key: RowFramesKey.self, value: [message.id: proxy.frame(in: .named(GestureSpace.popover))])
        })
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.open(message) }
        .contextMenu { MessageMenuItems(model: model, message: message) }
        .onAppear {
            if model.prefs.showPreviews { model.previews.request(message) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(accessibilityText)
    }

    private var background: Color {
        if isHighlighted { return Color.accentColor.opacity(0.18) }
        if hovering { return Color.primary.opacity(0.07) }
        return .clear
    }

    // MARK: Sender, markers, time

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(message.senderName)
                .font(.system(size: 13, weight: message.isRead ? .regular : .semibold))
                .lineLimit(1)
            if isVIP {
                Image(systemName: "star.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.yellow)
                    .help(L("VIP"))
            }
            if message.isFlagged {
                Image(systemName: "flag.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
                    .help(L("Flagged"))
            }
            Spacer(minLength: 4)
            if hovering {
                hoverActions
            } else {
                Text(TimeText.short(message.date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .frame(height: 17)
    }

    private var hoverActions: some View {
        HStack(spacing: 2) {
            quickButton(
                message.isRead ? "envelope.badge" : "envelope.open",
                help: message.isRead ? L("Mark as Unread") : L("Mark as Read")
            ) { model.toggleRead(message) }

            Menu {
                SnoozeMenuItems(model: model, message: message)
            } label: {
                Image(systemName: "clock")
                    .font(.system(size: 12))
                    .frame(width: 22, height: 17)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("Remind Me"))
            .accessibilityLabel(L("Remind Me"))

            quickButton("archivebox", help: L("Archive")) { model.remove(message, archive: true) }
            quickButton("trash", help: L("Move to Trash")) { model.remove(message, archive: false) }
        }
    }

    private func quickButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 22, height: 17)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: Code, reminder, account

    @ViewBuilder
    private var tagLine: some View {
        let code = model.recentCode(for: message)
        let accountName = showsAccount ? model.store.accountName(for: message) : ""
        let reply = replyState
        if code != nil || snooze != nil || model.isFresh(message) || !accountName.isEmpty || reply != nil {
            HStack(spacing: 6) {
                if let reply {
                    Label(reply.text, systemImage: reply.symbol)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(reply.isProblem ? Color.orange : Color.secondary)
                }
                if let code {
                    Button {
                        model.copyCode(code)
                    } label: {
                        Label(L("Copy %@", code), systemImage: "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                            .foregroundStyle(Color.accentColor)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L("Copy the verification code"))
                }
                if let snooze {
                    Label(
                        snooze.fired ? L("Reminder") : TimeText.until(snooze.until),
                        systemImage: snooze.fired ? "bell.fill" : "clock")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(snooze.fired ? Color.orange : Color.secondary)
                } else if model.isFresh(message) {
                    Text(L("New"))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor))
                        .foregroundStyle(.white)
                }
                if !accountName.isEmpty {
                    Text(accountName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.top, 1)
        }
    }

    /// What became of the reply written under this message, if there is one: being written,
    /// on its way, certainly not sent, or sent off without Mail saying whether it went.
    private var replyState: (text: String, symbol: String, isProblem: Bool)? {
        // Read through the sets the views watch, so that the row follows its draft.
        guard let draft = model.draft(for: message) else { return nil }
        _ = model.drafts.problemKeys.contains(message.stableKey)
        if model.undo.send?.message.id == message.id { return (L("Sending…"), "paperplane", false) }
        switch draft.sendState {
        case .writing: return (L("Draft"), "pencil.line", false)
        case .failed: return (L("Not sent"), "exclamationmark.triangle.fill", true)
        case .unconfirmed: return (L("Unconfirmed"), "questionmark.circle.fill", true)
        }
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if !message.isRead { parts.append(L("Unread")) }
        if let reply = replyState { parts.append(reply.text) }
        if isVIP { parts.append(L("VIP")) }
        if message.isFlagged { parts.append(L("Flagged")) }
        parts.append(message.senderName)
        parts.append(message.displaySubject)
        parts.append(TimeText.short(message.date))
        return parts.joined(separator: ", ")
    }
}
