import AppKit
import SwiftUI

// MARK: - Empty and error states

struct StatusView: View {
    let symbol: String
    let title: String
    let detail: String
    var primary: (String, () -> Void)?
    var secondary: (String, () -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let primary {
                Button(primary.0, action: primary.1)
                    .controlSize(.large)
                    .padding(.top, 6)
            }
            if let secondary {
                Button(secondary.0, action: secondary.1)
                    .buttonStyle(.borderless)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Sender badge

/// A round badge with the sender's initials, in a colour that is always the same for that sender.
struct AvatarView: View {
    let initials: String
    let seed: String
    var size: CGFloat = 30

    var body: some View {
        Circle()
            .fill(Self.color(for: seed).gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(initials)
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            .accessibilityHidden(true)
    }

    /// Swift's own hashes change from launch to launch, so the colour uses a fixed one.
    static func hue(for seed: String) -> Double {
        var hash: UInt32 = 5381
        for scalar in seed.lowercased().unicodeScalars {
            hash = hash &* 33 &+ scalar.value
        }
        return Double(hash % 24) / 24
    }

    static func color(for seed: String) -> Color {
        Color(hue: hue(for: seed), saturation: 0.52, brightness: 0.74)
    }
}

// MARK: - Search field

struct SearchField: View {
    @Binding var text: String
    /// Changes when the field should take the keyboard.
    let focusTick: Int
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField(L("Search recent messages"), text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L("Clear"))
                .accessibilityLabel(L("Clear"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
        .onChange(of: focusTick) { focused = true }
    }
}

// MARK: - Filter chips

struct FilterChips: View {
    let model: AppModel

    /// Drafts gets its place only while there are any to list: most of the time there are
    /// none. Its number is what the list shows before a search (with one account chosen, the
    /// drafts of that account and the replies that did not go out).
    private var filters: [MailFilter] {
        MailFilter.allCases.filter { $0 != .drafts || !model.draftRows.isEmpty || model.prefs.filter == .drafts }
    }

    private func count(for filter: MailFilter) -> Int {
        switch filter {
        case .snoozed: return model.snoozes.pending.count
        case .drafts: return model.draftRows.count
        default: return 0
        }
    }

    var body: some View {
        // With every filter showing, in a language with long words, the row can be wider
        // than a small popover; then it scrolls.
        ScrollView(.horizontal, showsIndicators: false) {
            chips
        }
    }

    private var chips: some View {
        HStack(spacing: 6) {
            ForEach(filters, id: \.self) { filter in
                let selected = model.prefs.filter == filter
                Button {
                    model.prefs.filter = filter
                    model.highlightedID = nil
                } label: {
                    HStack(spacing: 4) {
                        Text(filter.title)
                        if count(for: filter) > 0 {
                            Text("\(count(for: filter))")
                                .monospacedDigit()
                                .opacity(0.75)
                        }
                    }
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(selected ? Color.accentColor : Color.primary.opacity(0.07)))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Toast

struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
            .padding(.horizontal, 24)
    }
}

// MARK: - Shared menus

/// The "Remind Me" choices for a message.
struct SnoozeMenuItems: View {
    let model: AppModel
    let message: MailMessage

    var body: some View {
        let now = Date()
        ForEach(SnoozeOption.allCases) { option in
            if let date = option.date(from: now) {
                Button(option.title) { model.snooze(message, until: date) }
            }
        }
        if model.snoozes.item(for: message.stableKey) != nil {
            Divider()
            Button(L("Cancel Reminder")) { model.unsnooze(message) }
        }
    }
}

/// Everything that can be done with a message, for the row's context menu.
struct MessageMenuItems: View {
    let model: AppModel
    let message: MailMessage

    var body: some View {
        let isVIP = model.people.isVIP(message.senderAddress)
        Button(L("Reply")) { model.compose(.reply, for: message) }
        Button(L("Reply All")) { model.compose(.replyAll, for: message) }
        Button(L("Forward")) { model.compose(.forward, for: message) }
        Divider()
        Button(message.isRead ? L("Mark as Unread") : L("Mark as Read")) { model.toggleRead(message) }
        Button(message.isFlagged ? L("Remove Flag") : L("Flag")) { model.toggleFlag(message) }
        Menu(L("Remind Me")) { SnoozeMenuItems(model: model, message: message) }
        Divider()
        Button(L("Archive")) { model.remove(message, archive: true) }
        Button(L("Move to Trash")) { model.remove(message, archive: false) }
        Divider()
        if let code = model.code(for: message) {
            Button(L("Copy Code %@", code)) { model.copyCode(code) }
        }
        if !message.senderAddress.isEmpty {
            Button(isVIP ? L("Remove Sender from VIPs") : L("Add Sender to VIPs")) { model.toggleVIP(message) }
            Button(L("Mute Sender in MailBar")) { model.mute(message) }
            Button(L("Copy Sender's Address")) {
                model.copy(message.senderAddress, confirmation: L("Address copied"))
            }
        }
        Divider()
        Button(L("Open in Mail")) { model.openInMail(message) }
    }
}

// MARK: - Shortcut recorder

/// A button that shows the global shortcut and, when clicked, records a new one.
struct HotKeyRecorder: View {
    let model: AppModel
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? L("Type a shortcut…") : model.prefs.hotKey.display)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .frame(minWidth: 90)
        }
        .help(L("Click, then press the keys to use. Esc cancels."))
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        model.suspendHotKey(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {  // Esc
                stop()
            } else if let combo = HotKeyCombo(event: event) {
                model.prefs.hotKey = combo
                model.prefs.hotKeyEnabled = true
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        model.suspendHotKey(false)
    }
}
