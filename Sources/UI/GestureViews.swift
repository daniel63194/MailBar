import AppKit
import SwiftUI

/// Names of the coordinate spaces the gestures measure in.
enum GestureSpace {
    /// The whole popover, origin at its top left corner: where the pointer is reported.
    static let popover = "popover"
    /// The message list's scroll view.
    static let list = "list"
}

/// Where each row on screen is, in the popover's coordinates, by message id.
struct RowFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Top of the list's content relative to the list: 0 at rest, negative once scrolled down.
///
/// Only the view that measures it reports a value. The key must keep that one: the views next
/// to it answer with the default, and taking the latest answer would leave the list "at its
/// top" for good, so that every drag downwards became a pull.
struct ListTopKey: PreferenceKey {
    static let defaultValue: Double? = nil

    static func reduce(value: inout Double?, nextValue: () -> Double?) {
        value = value ?? nextValue()
    }
}

/// The part of the popover the list is visible in.
struct ListFrameKey: PreferenceKey {
    static let defaultValue = CGRect.zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

// MARK: - Pull to refresh

/// Moves its content down as the list is pulled, and shows in the gap what letting go will do.
/// Only this small view is redrawn while the fingers move.
struct PullToRefresh<Content: View>: View {
    let gestures: GestureState
    @ViewBuilder var content: Content

    var body: some View {
        let inset = gestures.isPullRefreshing ? GestureState.refreshingInset : 0
        ZStack(alignment: .top) {
            PullIndicator(
                height: gestures.pullOffset + inset,
                armed: gestures.pullArmed,
                refreshing: gestures.isPullRefreshing)
            content
                // While Mail is being asked the list really sits lower (rows are found where
                // they are drawn); while the fingers pull it is only drawn lower, which is cheap.
                .padding(.top, inset)
                .offset(y: gestures.pullOffset)
        }
        .clipped()
    }
}

struct PullIndicator: View {
    let height: Double
    let armed: Bool
    let refreshing: Bool

    var body: some View {
        HStack(spacing: 7) {
            if refreshing {
                ProgressView()
                    .controlSize(.small)
                Text(L("Checking for new mail…"))
            } else {
                Image(systemName: "arrow.down")
                    .font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(armed ? 180 : 0))
                    .animation(.easeOut(duration: 0.15), value: armed)
                Text(armed ? L("Release to refresh") : L("Pull to refresh"))
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(armed || refreshing ? Color.primary : Color.secondary)
        .frame(maxWidth: .infinity)
        .frame(height: max(height, 1))
        // Nothing to read until there is room for it.
        .opacity(refreshing ? 1 : min(1, max(0, (height - 10) / 18)))
        .accessibilityHidden(!refreshing)
    }
}

// MARK: - Swipe across a row

/// What shows in the strip a row uncovers as it is pushed aside: the action letting go will
/// carry out.
struct SwipeBackdrop: View {
    let action: SwipeAction
    let offset: Double
    let armed: Bool
    let message: MailMessage

    var body: some View {
        if action != .none {
            let side: Alignment = offset > 0 ? .leading : .trailing
            RoundedRectangle(cornerRadius: 7)
                .fill(color.opacity(armed ? 1 : 0.5))
                .overlay(alignment: side) {
                    HStack(spacing: 5) {
                        Image(systemName: symbol)
                            .font(.system(size: armed ? 16 : 14, weight: .semibold))
                        if abs(offset) > 150 {
                            Text(title)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .opacity(min(1, abs(offset) / 44))
                }
                // A hair narrower than the gap, so the row and the strip read as two things.
                .frame(width: max(0, abs(offset) - 3))
                .clipped()
                .frame(maxWidth: .infinity, alignment: side)
                .animation(.easeOut(duration: 0.12), value: armed)
                .accessibilityHidden(true)
        }
    }

    private var color: Color {
        switch action {
        case .none: return .clear
        case .toggleRead: return .blue
        case .flag: return .orange
        case .archive: return .purple
        case .trash: return .red
        }
    }

    private var symbol: String {
        switch action {
        case .none: return "circle"
        case .toggleRead: return message.isRead ? "envelope.badge.fill" : "envelope.open.fill"
        case .flag: return message.isFlagged ? "flag.slash.fill" : "flag.fill"
        case .archive: return "archivebox.fill"
        case .trash: return "trash.fill"
        }
    }

    private var title: String {
        switch action {
        case .none: return ""
        case .toggleRead: return message.isRead ? L("Mark as Unread") : L("Mark as Read")
        case .flag: return message.isFlagged ? L("Remove Flag") : L("Flag")
        case .archive: return L("Archive")
        case .trash: return L("Move to Trash")
        }
    }
}

// MARK: - Swipe out of a message

/// The open message, lying on top of the list. A swipe to the right moves it aside with the
/// fingers, and the list shows underneath.
struct BackSwipeContainer<Content: View>: View {
    let gestures: GestureState
    @ViewBuilder var content: Content

    var body: some View {
        let offset = gestures.backOffset
        content
            // A background of its own only while it is moved aside: the rest of the time the
            // list under it is hidden and the popover's own background shows through, the
            // same as behind the list. A second layer of the material is never quite the
            // same shade as the popover's.
            .background { if gestures.isMovingBack { PopoverBackdrop() } }
            .shadow(color: .black.opacity(offset > 0 ? 0.25 : 0), radius: 9, x: -3)
            .offset(x: offset)
    }
}

/// The popover's own background, for a view that covers another one inside the popover.
struct PopoverBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// MARK: - Undo and confirmations

/// The bars at the bottom of the popover: what can still be undone, and short confirmations.
struct NoticeStack: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            if let outgoing = model.undo.send {
                SendBar(model: model, outgoing: outgoing)
                    .transition(.opacity)
            }
            if let removal = model.undo.removal {
                NoticeBar(
                    symbol: removal.archive ? "archivebox" : "trash",
                    text: removal.archive ? L("Archived") : L("Moved to Trash"),
                    actionTitle: L("Undo"),
                    actionHelp: L("Put the message back (⌘Z)")
                ) { model.undoRemoval() }
                    .transition(.opacity)
            }
            if model.undo.discarded != nil {
                NoticeBar(
                    symbol: "trash",
                    text: L("Draft discarded"),
                    actionTitle: L("Undo"),
                    actionHelp: L("Bring the draft back (⌘Z)")
                ) { model.undoDiscard() }
                    .transition(.opacity)
            }
            if let toast = model.toast {
                ToastView(text: toast)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.toast)
        .animation(.easeOut(duration: 0.15), value: model.undo.discarded == nil)
        .animation(.easeOut(duration: 0.15), value: model.undo.removal)
        .animation(.easeOut(duration: 0.15), value: model.undo.send?.isSending)
        .animation(.easeOut(duration: 0.15), value: model.undo.send == nil)
        .background(GeometryReader { proxy in
            Color.clear.preference(key: NoticeFrameKey.self, value: proxy.frame(in: .named(GestureSpace.popover)))
        })
        .onPreferenceChange(NoticeFrameKey.self) { model.gestures.noticeFrame = $0 }
    }
}

/// Where the notice bars are, in the popover's coordinates; empty when there are none.
struct NoticeFrameKey: PreferenceKey {
    static let defaultValue = CGRect.zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

/// A reply that is about to go out, with the seconds left to take it back.
struct SendBar: View {
    let model: AppModel
    let outgoing: OutgoingReply

    /// Who the reply goes to, as the composer showed it: the sender by name when it goes to
    /// them alone, the address when the message asked for replies elsewhere, how many
    /// people when it goes to several.
    static func countdown(_ outgoing: OutgoingReply, seconds: Int) -> String {
        guard let who = outgoing.recipientForText else {
            return seconds == 1
                ? L("Sending to %d people in 1 second…", outgoing.expected.count)
                : L("Sending to %d people in %d seconds…", outgoing.expected.count, seconds)
        }
        return seconds == 1
            ? L("Sending to %@ in 1 second…", who)
            : L("Sending to %@ in %d seconds…", who, seconds)
    }

    var body: some View {
        if outgoing.isSending {
            NoticeBar(symbol: nil, text: L("Sending your reply…"), actionTitle: nil, actionHelp: "") {}
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let seconds = max(1, Int(outgoing.deadline.timeIntervalSince(context.date).rounded(.up)))
                NoticeBar(
                    symbol: "paperplane",
                    text: Self.countdown(outgoing, seconds: seconds),
                    actionTitle: L("Undo"),
                    actionHelp: L("Don't send it and go back to writing (⌘Z)")
                ) { model.undoSend() }
            }
        }
    }
}

struct NoticeBar: View {
    /// nil shows a spinner.
    let symbol: String?
    let text: String
    let actionTitle: String?
    let actionHelp: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            if let actionTitle {
                Divider()
                    .frame(height: 14)
                Button(actionTitle, action: action)
                    .buttonStyle(.borderless)
                    .font(.system(size: 12, weight: .semibold))
                    .help(actionHelp)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        .padding(.horizontal, Self.margin)
    }

    /// The room left on each side of a bar, where the list shows through.
    static let margin: CGFloat = 24
}
