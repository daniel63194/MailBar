import AppKit
import Observation
import SwiftUI

/// What the trackpad gestures are doing at this moment, for the views to draw, and what the
/// views tell the gestures in return (where the rows are, whether the list is at its top).
@MainActor
@Observable
final class GestureState {
    // Pull to refresh
    /// How far the list has been pulled down.
    var pullOffset = 0.0
    /// True once letting go would refresh.
    var pullArmed = false
    /// True from the moment a pull is let go until Mail has answered.
    var isPullRefreshing = false

    // Swipe across a row
    var swipeRowID: String?
    var swipeOffset = 0.0
    var swipeAction: SwipeAction = .none
    var swipeArmed = false

    // Swipe out of a message
    var backOffset = 0.0
    /// From the moment the message starts to move aside until it is back in place or closed:
    /// the list under it is shown for that long, also while it springs back.
    var isMovingBack = false

    @ObservationIgnored var router = GestureRouter()
    /// Where the rows on screen are, in the popover's own coordinates (origin at the top left).
    @ObservationIgnored var rowFrames: [String: CGRect] = [:]
    /// The part of the popover the list is visible in; rows scrolled out of it can't be swiped.
    @ObservationIgnored var listFrame = CGRect.zero
    /// Where the bars at the bottom (Undo, the countdown to sending) cover the list: a swipe
    /// that starts on them is not a swipe of the row underneath.
    @ObservationIgnored var noticeFrame = CGRect.zero
    /// Top of the list's content relative to the list: 0 at rest, negative once scrolled down.
    @ObservationIgnored var listTop = 0.0
    /// True while a plain-text message is on screen: pinching resizes its text. (A formatted
    /// message is zoomed by its web view.)
    @ObservationIgnored var pinchScalesText = false
    /// Asked when a swipe starts in a message. False while the message is zoomed in (the swipe
    /// then moves the page) or when the system says two-finger swipes don't navigate.
    @ObservationIgnored var allowsBackSwipe: () -> Bool = { true }
    /// The message view the two settings above belong to. Going from one message to the
    /// next, the old view may leave after the new one has arrived: it then takes nothing back.
    @ObservationIgnored var messageOwner: String?
    /// How many refreshes were started by pulling; the self-test reads it.
    @ObservationIgnored var pullCount = 0

    /// Height of the strip that stays open at the top of the list while a pull's refresh runs.
    static let refreshingInset = 30.0

    /// Everything back to rest, at once.
    func clear() {
        _ = router.reset()
        pullOffset = 0
        pullArmed = false
        swipeRowID = nil
        swipeOffset = 0
        swipeArmed = false
        backOffset = 0
        isMovingBack = false
    }
}

extension ScrollSample {
    /// A scroll event as the gestures see it, or nil when it is not from fingers on a
    /// trackpad (a mouse wheel has no beginning and no end to follow).
    init?(_ event: NSEvent) {
        guard event.type == .scrollWheel, event.hasPreciseScrollingDeltas else { return nil }
        let phase = event.phase
        let momentum = event.momentumPhase
        let stage: Stage
        if phase.contains(.began) || phase.contains(.mayBegin) {
            stage = .began
        } else if phase.contains(.changed) {
            stage = .moved
        } else if phase.contains(.ended) {
            stage = .ended
        } else if phase.contains(.cancelled) {
            stage = .cancelled
        } else if momentum.contains(.ended) || momentum.contains(.cancelled) {
            stage = .momentumEnded
        } else if !momentum.isEmpty {
            stage = .momentum
        } else {
            return nil
        }
        self.init(
            stage: stage, dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY),
            followsFingers: event.isDirectionInvertedFromDevice)
    }
}

extension AppModel {
    // MARK: Scrolling gestures

    /// Takes one trackpad scroll event aimed at the popover; `point` is where the pointer is,
    /// in the popover's coordinates. Returns true when the views must not see the event.
    func handleScroll(_ sample: ScrollSample, at point: CGPoint?) -> Bool {
        let outcome = gestures.router.handle(sample) { gestureContext(at: point) }
        for effect in outcome.effects { apply(effect) }
        return outcome.consume
    }

    func gestureContext(at point: CGPoint?) -> GestureContext {
        var context = GestureContext()
        if opened != nil {
            context.screen = .message
            context.canGoBack = gestures.allowsBackSwipe()
            return context
        }
        context.screen = .list
        context.listAtTop = gestures.listTop >= -0.5
        context.canPull = !gestures.isPullRefreshing
        if let point, gestures.listFrame.contains(point),
           !gestures.noticeFrame.insetBy(dx: NoticeBar.margin, dy: 0).contains(point),
           let row = gestures.rowFrames.first(where: { $0.value.contains(point) }) {
            context.rowID = row.key
            context.rowWidth = Double(row.value.width)
        }
        context.rightAction = prefs.swipeRightAction
        context.leftAction = prefs.swipeLeftAction
        return context
    }

    private func apply(_ effect: GestureRouter.Effect) {
        switch effect {
        case .pull(let offset, let armed):
            if armed != gestures.pullArmed { Self.tick() }
            gestures.pullOffset = offset
            gestures.pullArmed = armed

        case .pullEnded(let refresh):
            animate(.spring(response: 0.32, dampingFraction: 0.86)) {
                self.gestures.pullOffset = 0
                self.gestures.pullArmed = false
                if refresh { self.gestures.isPullRefreshing = true }
            }
            if refresh { refreshFromPull() }

        case .row(let id, let offset, let action, let armed):
            if armed != gestures.swipeArmed, gestures.swipeRowID == id { Self.tick() }
            gestures.swipeRowID = id
            gestures.swipeOffset = offset
            gestures.swipeAction = action
            gestures.swipeArmed = armed

        case .rowEnded(let id, let action, let offset):
            finishRowSwipe(id: id, action: action, offset: offset)

        case .back(let offset, let armed):
            if armed != (gestures.backOffset >= SwipeMath.backThreshold) { Self.tick() }
            if offset > 0 { gestures.isMovingBack = true }
            gestures.backOffset = offset

        case .backEnded(let leave):
            guard leave else {
                animate(.spring(response: 0.3, dampingFraction: 0.86)) {
                    self.gestures.backOffset = 0
                } then: {
                    if self.gestures.backOffset == 0 { self.gestures.isMovingBack = false }
                }
                return
            }
            // The message slides the rest of the way out, and only then is it closed.
            animate(.easeOut(duration: 0.16), {
                self.gestures.backOffset = Double(self.viewSize.width)
            }, then: {
                self.back()
                self.gestures.backOffset = 0
                self.gestures.isMovingBack = false
            })
        }
    }

    private func finishRowSwipe(id: String, action: SwipeAction?, offset: Double) {
        let message = listed.first { $0.id == id }
        guard let action, let message else {
            animate(.spring(response: 0.3, dampingFraction: 0.86)) {
                self.gestures.swipeOffset = 0
                self.gestures.swipeArmed = false
            } then: {
                if self.gestures.swipeOffset == 0 { self.gestures.swipeRowID = nil }
            }
            return
        }
        let noArchive = action == .archive && store.accountsWithoutArchive.contains(message.accountID)
        if action.removesRow, !canRemove(message) || noArchive {
            // It has a reply that was not sent, or its account has no Archive mailbox: the row
            // comes back, and says why.
            perform(action, on: message)
            animate(.spring(response: 0.3, dampingFraction: 0.86)) {
                self.gestures.swipeOffset = 0
                self.gestures.swipeArmed = false
            } then: {
                if self.gestures.swipeOffset == 0 { self.gestures.swipeRowID = nil }
            }
        } else if action.removesRow {
            // The row leaves in the direction it was pushed, then the message goes.
            let width = Double(gestures.rowFrames[id]?.width ?? 420) + 20
            animate(.easeOut(duration: 0.16), {
                self.gestures.swipeOffset = offset > 0 ? width : -width
            }, then: {
                self.perform(action, on: message)
                self.gestures.swipeRowID = nil
                self.gestures.swipeOffset = 0
                self.gestures.swipeArmed = false
            })
        } else {
            perform(action, on: message)
            animate(.spring(response: 0.3, dampingFraction: 0.86)) {
                self.gestures.swipeOffset = 0
                self.gestures.swipeArmed = false
            } then: {
                if self.gestures.swipeOffset == 0 { self.gestures.swipeRowID = nil }
            }
        }
    }

    /// Carries out what a swipe across a row stands for.
    func perform(_ action: SwipeAction, on message: MailMessage) {
        switch action {
        case .none: break
        case .toggleRead: toggleRead(message)
        case .flag: toggleFlag(message)
        case .archive: remove(message, archive: true)
        case .trash: remove(message, archive: false)
        }
    }

    /// Starts the refresh a pull asked for and keeps its spinner up until Mail has answered.
    func refreshFromPull() {
        gestures.pullCount += 1
        gestures.isPullRefreshing = true
        Task {
            let started = Date()
            await store.refresh("pull", userInitiated: true)
            // A refresh that was already under way goes on after that call returns.
            while store.isRefreshing, Date().timeIntervalSince(started) < 90 {
                try? await Task.sleep(for: .milliseconds(120))
            }
            // Long enough to be seen, even when Mail answers at once.
            let shown = Date().timeIntervalSince(started)
            if shown < 0.7 { try? await Task.sleep(for: .seconds(0.7 - shown)) }
            animate(.easeOut(duration: 0.2)) { self.gestures.isPullRefreshing = false }
        }
    }

    // MARK: Pinching

    /// Pinching a plain-text message changes the size of its text.
    func handleMagnify(_ delta: Double) -> Bool {
        guard opened != nil, gestures.pinchScalesText else { return false }
        let range = Preferences.textScaleRange
        let scale = min(max(prefs.textScale * (1 + delta), range.lowerBound), range.upperBound)
        if abs(scale - prefs.textScale) > 0.001 { prefs.textScale = scale }
        return true
    }

    /// ⌘+ ⌘− ⌘0 and the ⋯ menu: what pinching does, for a mouse, the keyboard and VoiceOver.
    /// `step` is +1 (bigger), −1 (smaller) or 0 (the normal size). A plain-text message
    /// changes the size of its text, a formatted one zooms. False when no message is shown.
    @discardableResult
    func zoomMessage(_ step: Int) -> Bool {
        guard opened != nil else { return false }
        if gestures.pinchScalesText {
            let range = Preferences.textScaleRange
            let target = step == 0 ? 1 : ((prefs.textScale + 0.1 * Double(step)) * 10).rounded() / 10
            let scale = min(max(target, range.lowerBound), range.upperBound)
            if abs(scale - prefs.textScale) > 0.001 {
                animate(.easeOut(duration: 0.15)) { self.prefs.textScale = scale }
            }
            return true
        }
        guard let web = shownWeb, web.state == .shown else { return false }
        web.zoom(step)
        return true
    }

    /// A two-finger double tap switches between the normal size and a larger one.
    func handleSmartMagnify() -> Bool {
        guard opened != nil, gestures.pinchScalesText else { return false }
        animate(.easeOut(duration: 0.15)) {
            self.prefs.textScale = abs(self.prefs.textScale - 1) < 0.02 ? 1.3 : 1
        }
        return true
    }

    // MARK: Helpers

    /// The small tap under the finger that says "let go now and it happens".
    private static func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Animates unless the user asked macOS for less motion; `then` runs when it is over.
    func animate(_ animation: Animation, _ change: @escaping () -> Void, then: (() -> Void)? = nil) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            change()
            then?()
        } else if let then {
            withAnimation(animation, change, completion: then)
        } else {
            withAnimation(animation, change)
        }
    }
}
