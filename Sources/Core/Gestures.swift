import Foundation

/// What a swipe across a row of the list does.
enum SwipeAction: String, CaseIterable, Codable {
    case none
    case toggleRead = "read"
    case flag
    case archive
    case trash

    var title: String {
        switch self {
        case .none: return L("Nothing")
        case .toggleRead: return L("Mark as Read or Unread")
        case .flag: return L("Flag or Remove Flag")
        case .archive: return L("Archive")
        case .trash: return L("Move to Trash")
        }
    }

    /// Archive and Trash take the row away; the others leave it where it is.
    var removesRow: Bool { self == .archive || self == .trash }
}

/// One two-finger scroll event from a trackpad, reduced to what the gestures look at.
struct ScrollSample: Equatable {
    enum Stage: Equatable {
        /// The fingers are down, or have just started to move: the event that begins a
        /// gesture usually carries its first movement.
        case began
        case moved
        /// The fingers lifted.
        case ended
        /// The system took the gesture away (a third finger, a click).
        case cancelled
        /// The content coasting after the fingers lifted.
        case momentum
        case momentumEnded
    }

    var stage: Stage
    /// How far the content would move, in points: right and down are positive.
    var dx: Double = 0
    var dy: Double = 0
    /// True with "natural" scrolling, where the content moves the way the fingers do.
    var followsFingers = true
}

/// What the popover shows, and what the pointer is over, when a gesture starts.
struct GestureContext: Equatable {
    enum Screen: Equatable { case list, message, other }

    var screen: Screen = .other
    /// The list is scrolled all the way up, or there is nothing to scroll.
    var listAtTop = true
    var canPull = true
    /// The row under the pointer.
    var rowID: String?
    /// What moving the fingers to the right and to the left does to that row.
    var rightAction: SwipeAction = .none
    var leftAction: SwipeAction = .none
    /// Width of the row, the furthest it can be dragged.
    var rowWidth: Double = 420
    /// A swipe to the right may leave the message that is open.
    var canGoBack = false
}

/// How far the list comes down when it is pulled, and when letting go refreshes.
enum PullMath {
    /// The list never comes down further than this, however far the fingers go.
    static let limit = 140.0
    /// Past this the pull is armed: letting go refreshes.
    static let threshold = 46.0

    /// The further the pull, the less the list gives: it should feel like stretching something.
    static func offset(forTravel travel: Double) -> Double {
        guard travel > 0 else { return 0 }
        return limit * (1 - 1 / (travel * 0.5 / limit + 1))
    }
}

enum SwipeMath {
    /// A row dragged at least this far carries out its action when it is let go.
    static let rowThreshold = 96.0
    /// The same for the swipe that leaves a message.
    static let backThreshold = 110.0
    /// How much a row gives when its direction has no action: enough to show nothing is there.
    static let deadResistance = 0.18
}

/// Follows one two-finger gesture from touch to lift and decides, once it is clear which way
/// the fingers are going, what it is: a pull on the list, a swipe across a row, a swipe out of
/// a message, or plain scrolling that is none of our business.
///
/// It only does arithmetic, so the whole behaviour can be tested without a trackpad.
struct GestureRouter {
    enum Mode: Equatable {
        case idle
        /// Fingers down, direction not clear yet.
        case undecided
        /// The scroll view's gesture; every event is passed on.
        case scrolling
        case pull
        case row(String)
        case back
    }

    enum Effect: Equatable {
        case pull(offset: Double, armed: Bool)
        case pullEnded(refresh: Bool)
        case row(id: String, offset: Double, action: SwipeAction, armed: Bool)
        /// `action` is nil when the row was let go too early or the gesture was cancelled.
        case rowEnded(id: String, action: SwipeAction?, offset: Double)
        case back(offset: Double, armed: Bool)
        case backEnded(leave: Bool)
    }

    struct Outcome: Equatable {
        var effects: [Effect] = []
        /// True when the views underneath must not see this event.
        var consume = false
    }

    private(set) var mode: Mode = .idle
    private var travelX = 0.0
    private var travelY = 0.0
    private var context = GestureContext()
    private var followsFingers = true
    /// The coasting that follows a gesture we took is ours to swallow too.
    private var ownsMomentum = false
    /// The fingers are scrolling the list up and down: if they reach its top and keep
    /// pulling, the same gesture turns into a pull.
    private var mayBecomePull = false

    /// Movement below this says nothing about where the fingers are heading.
    private static let slop = 4.0
    /// One direction must outweigh the other this much to count as that direction.
    private static let dominance = 1.5
    /// A gesture that has moved this far without a clear direction is diagonal scrolling.
    private static let giveUp = 14.0

    private var isOwned: Bool {
        switch mode {
        case .pull, .row, .back: return true
        case .idle, .undecided, .scrolling: return false
        }
    }

    /// How far the fingers have gone to the right, whatever the scrolling direction setting.
    private var fingerTravel: Double { followsFingers ? travelX : -travelX }

    /// Feeds one event. `makeContext` is only asked at the moment the gesture is decided.
    mutating func handle(_ sample: ScrollSample, context makeContext: () -> GestureContext) -> Outcome {
        switch sample.stage {
        case .began:
            // A gesture that never reported its end is over now.
            let leftovers = finish(completed: false)
            mode = .undecided
            followsFingers = sample.followsFingers
            travelX = sample.dx
            travelY = sample.dy
            ownsMomentum = false
            mayBecomePull = false
            return Outcome(effects: leftovers, consume: false)

        case .moved:
            if mode == .scrolling {
                guard mayBecomePull, sample.dy > 0 else { return Outcome() }
                let context = makeContext()
                guard context.screen == .list, context.listAtTop, context.canPull else { return Outcome() }
                // The list has arrived at its top and is still being dragged down.
                self.context = context
                mode = .pull
                travelX = 0
                travelY = sample.dy
                return Outcome(effects: progress(), consume: true)
            }
            guard mode != .idle else { return Outcome() }
            followsFingers = sample.followsFingers
            travelX += sample.dx
            travelY += sample.dy
            if mode == .pull, travelY < 0 {
                // The fingers took the pull back and keep going: from here on they scroll the
                // list, as they would have if the pull had never begun. Back at the top and
                // pulling again, the same gesture is a pull again.
                mode = .scrolling
                mayBecomePull = true
                travelX = 0
                travelY = 0
                return Outcome(effects: [.pullEnded(refresh: false)], consume: false)
            }
            if mode == .undecided {
                decide(makeContext)
                guard isOwned else { return Outcome() }
            }
            return Outcome(effects: progress(), consume: true)

        case .ended, .cancelled:
            let owned = isOwned
            let effects = finish(completed: sample.stage == .ended)
            ownsMomentum = owned
            // The end of the touch is passed on, so a scroll view that saw its beginning
            // doesn't wait for more.
            return Outcome(effects: effects, consume: false)

        case .momentum:
            return Outcome(consume: ownsMomentum)

        case .momentumEnded:
            let consume = ownsMomentum
            ownsMomentum = false
            return Outcome(consume: consume)
        }
    }

    /// Ends whatever is going on without carrying anything out (the popover closed).
    mutating func reset() -> [Effect] {
        ownsMomentum = false
        return finish(completed: false)
    }

    private mutating func decide(_ makeContext: () -> GestureContext) {
        let across = abs(travelX)
        let along = abs(travelY)
        guard max(across, along) >= Self.slop else { return }

        let context = makeContext()
        self.context = context
        if across > along * Self.dominance {
            switch context.screen {
            case .list:
                let hasAction = context.rightAction != .none || context.leftAction != .none
                if let rowID = context.rowID, hasAction {
                    mode = .row(rowID)
                } else {
                    mode = .scrolling
                }
            case .message:
                mode = context.canGoBack && fingerTravel > 0 ? .back : .scrolling
            case .other:
                mode = .scrolling
            }
        } else if along > across * Self.dominance {
            // A pull is the list being dragged down past its top, whichever way the fingers
            // have to move for that.
            let pullsDown = travelY > 0
            mode = context.screen == .list && context.listAtTop && context.canPull && pullsDown ? .pull : .scrolling
            mayBecomePull = context.screen == .list
        } else if max(across, along) >= Self.giveUp {
            mode = .scrolling
        }
    }

    private mutating func progress() -> [Effect] {
        switch mode {
        case .pull:
            travelY = max(0, travelY)
            let offset = PullMath.offset(forTravel: travelY)
            return [.pull(offset: offset, armed: offset >= PullMath.threshold)]

        case .row(let id):
            let state = rowState
            return [.row(id: id, offset: state.offset, action: state.action, armed: state.armed)]

        case .back:
            if fingerTravel < 0 { travelX = 0 }
            let offset = max(0, fingerTravel)
            return [.back(offset: offset, armed: offset >= SwipeMath.backThreshold)]

        case .idle, .undecided, .scrolling:
            return []
        }
    }

    private var rowState: (offset: Double, action: SwipeAction, armed: Bool) {
        let fingers = fingerTravel
        let action = fingers > 0 ? context.rightAction : context.leftAction
        guard action != .none else {
            return (fingers * SwipeMath.deadResistance, .none, false)
        }
        let reach = max(SwipeMath.rowThreshold + 40, context.rowWidth)
        let offset = min(max(fingers, -reach), reach)
        return (offset, action, abs(offset) >= SwipeMath.rowThreshold)
    }

    private mutating func finish(completed: Bool) -> [Effect] {
        defer { mode = .idle }
        switch mode {
        case .pull:
            let offset = PullMath.offset(forTravel: travelY)
            return [.pullEnded(refresh: completed && offset >= PullMath.threshold)]
        case .row(let id):
            let state = rowState
            return [.rowEnded(id: id, action: completed && state.armed ? state.action : nil, offset: state.offset)]
        case .back:
            return [.backEnded(leave: completed && max(0, fingerTravel) >= SwipeMath.backThreshold)]
        case .idle, .undecided, .scrolling:
            return []
        }
    }
}
