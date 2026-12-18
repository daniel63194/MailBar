import AppKit
import XCTest
@testable import MailBar

/// The trackpad gestures, fed event by event the way the trackpad would, without a trackpad.
final class GestureTests: XCTestCase {
    private func list(
        atTop: Bool = true, canPull: Bool = true, row: String? = "a#1",
        right: SwipeAction = .toggleRead, left: SwipeAction = .archive
    ) -> GestureContext {
        GestureContext(
            screen: .list, listAtTop: atTop, canPull: canPull, rowID: row,
            rightAction: right, leftAction: left, rowWidth: 420, canGoBack: false)
    }

    private let message = GestureContext(screen: .message, canGoBack: true)

    private func moves(dx: Double = 0, dy: Double = 0, count: Int, natural: Bool = true) -> [ScrollSample] {
        Array(repeating: ScrollSample(stage: .moved, dx: dx, dy: dy, followsFingers: natural), count: count)
    }

    /// Feeds the samples and returns what came of each one.
    @discardableResult
    private func feed(
        _ router: inout GestureRouter, _ samples: [ScrollSample], _ context: @autoclosure () -> GestureContext
    ) -> [GestureRouter.Outcome] {
        samples.map { router.handle($0) { context() } }
    }

    private func effects(_ outcomes: [GestureRouter.Outcome]) -> [GestureRouter.Effect] {
        outcomes.flatMap(\.effects)
    }

    // MARK: Pull to refresh

    func testAPullPastTheThresholdRefreshesWhenLetGo() {
        var router = GestureRouter()
        let began = feed(&router, [ScrollSample(stage: .began)], list())
        XCTAssertEqual(began.map(\.consume), [false], "the touch itself belongs to everybody")

        let dragged = feed(&router, moves(dy: 10, count: 20), list())
        XCTAssertEqual(router.mode, .pull)
        XCTAssertTrue(dragged.allSatisfy(\.consume), "the list must not scroll or bounce while it is pulled")
        guard case .pull(let offset, let armed)? = effects(dragged).last else { return XCTFail("no pull") }
        XCTAssertGreaterThanOrEqual(offset, PullMath.threshold)
        XCTAssertTrue(armed)

        let ended = feed(&router, [ScrollSample(stage: .ended)], list())
        XCTAssertEqual(effects(ended), [.pullEnded(refresh: true)])
        XCTAssertEqual(ended.map(\.consume), [false], "the end of the touch is passed on")
        XCTAssertEqual(router.mode, .idle)
    }

    func testAShortPullSpringsBackWithoutRefreshing() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dy: 10, count: 4), list())
        XCTAssertEqual(effects(feed(&router, [ScrollSample(stage: .ended)], list())), [.pullEnded(refresh: false)])
    }

    func testAPullThatIsTakenBackDoesNotRefresh() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dy: 10, count: 20), list())
        let back = feed(&router, moves(dy: -10, count: 18), list())
        guard case .pull(_, let armed)? = effects(back).last else { return XCTFail("no pull") }
        XCTAssertFalse(armed)
        XCTAssertEqual(effects(feed(&router, [ScrollSample(stage: .ended)], list())), [.pullEnded(refresh: false)])
    }

    func testACancelledPullDoesNotRefresh() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dy: 10, count: 30), list())
        XCTAssertEqual(effects(feed(&router, [ScrollSample(stage: .cancelled)], list())), [.pullEnded(refresh: false)])
    }

    func testPullingOnlyWorksAtTheTopOfTheList() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dy: 10, count: 20), list(atTop: false))
        XCTAssertEqual(router.mode, .scrolling)
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty }, "ordinary scrolling is none of our business")
    }

    func testScrollingDownIsNeverAPull() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dy: -10, count: 20), list())
        XCTAssertEqual(router.mode, .scrolling)
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume })
    }

    func testNoSecondPullWhileOneIsRefreshing() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dy: 10, count: 20), list(canPull: false))
        XCTAssertEqual(router.mode, .scrolling)
    }

    func testAScrollThatReachesTheTopTurnsIntoAPull() {
        var router = GestureRouter()
        var atTop = false
        feed(&router, [ScrollSample(stage: .began)] + moves(dy: 10, count: 6), list(atTop: atTop))
        XCTAssertEqual(router.mode, .scrolling)
        atTop = true
        let outcomes = feed(&router, moves(dy: 10, count: 20), list(atTop: atTop))
        XCTAssertEqual(router.mode, .pull)
        XCTAssertTrue(outcomes.allSatisfy(\.consume))
        XCTAssertEqual(effects(feed(&router, [ScrollSample(stage: .ended)], list())), [.pullEnded(refresh: true)])
    }

    func testAHorizontalScrollNeverTurnsIntoAPull() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dx: 10, count: 6), list(row: nil))
        XCTAssertEqual(router.mode, .scrolling)
        feed(&router, moves(dy: 10, count: 20), list(row: nil))
        XCTAssertEqual(router.mode, .scrolling)
    }

    func testThePullGivesLessTheFurtherItGoes() {
        XCTAssertEqual(PullMath.offset(forTravel: 0), 0)
        XCTAssertEqual(PullMath.offset(forTravel: -50), 0)
        var previous = 0.0
        for travel in stride(from: 10.0, through: 5000, by: 10) {
            let offset = PullMath.offset(forTravel: travel)
            XCTAssertGreaterThan(offset, previous)
            XCTAssertLessThan(offset, PullMath.limit)
            previous = offset
        }
        XCTAssertLessThan(PullMath.offset(forTravel: 100), PullMath.threshold, "a nudge must not refresh")
        XCTAssertGreaterThan(PullMath.offset(forTravel: 200), PullMath.threshold, "a comfortable pull must")
    }

    // MARK: Swipes across a row

    func testSwipingARowToTheRightCarriesOutTheRightAction() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 12, count: 10), list())
        XCTAssertEqual(router.mode, .row("a#1"))
        XCTAssertEqual(effects(outcomes).last, .row(id: "a#1", offset: 120, action: .toggleRead, armed: true))
        XCTAssertEqual(
            effects(feed(&router, [ScrollSample(stage: .ended)], list())),
            [.rowEnded(id: "a#1", action: .toggleRead, offset: 120)])
    }

    func testSwipingARowToTheLeftCarriesOutTheLeftAction() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dx: -12, count: 10), list())
        XCTAssertEqual(
            effects(feed(&router, [ScrollSample(stage: .ended)], list())),
            [.rowEnded(id: "a#1", action: .archive, offset: -120)])
    }

    func testARowLetGoEarlyGoesBack() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 10, count: 6), list())
        XCTAssertEqual(effects(outcomes).last, .row(id: "a#1", offset: 60, action: .toggleRead, armed: false))
        XCTAssertEqual(
            effects(feed(&router, [ScrollSample(stage: .ended)], list())),
            [.rowEnded(id: "a#1", action: nil, offset: 60)])
    }

    func testDraggingARowBackCancelsItsAction() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dx: 12, count: 10), list())
        feed(&router, moves(dx: -12, count: 8), list())
        XCTAssertEqual(
            effects(feed(&router, [ScrollSample(stage: .ended)], list())),
            [.rowEnded(id: "a#1", action: nil, offset: 24)])
    }

    func testACancelledSwipeDoesNothing() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dx: -12, count: 12), list())
        XCTAssertEqual(
            effects(feed(&router, [ScrollSample(stage: .cancelled)], list())),
            [.rowEnded(id: "a#1", action: nil, offset: -144)])
    }

    func testTheRowStaysTheOneTheSwipeStartedOn() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dx: 12, count: 3), list(row: "a#1"))
        // The list moved under the pointer meanwhile; the swipe still belongs to its first row.
        let later = feed(&router, moves(dx: 12, count: 7), list(row: "b#2"))
        XCTAssertEqual(effects(later).last, .row(id: "a#1", offset: 120, action: .toggleRead, armed: true))
    }

    func testASideWithoutAnActionOnlyGivesALittle() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: -20, count: 10), list(left: .none))
        XCTAssertEqual(effects(outcomes).last, .row(id: "a#1", offset: -200 * SwipeMath.deadResistance, action: .none, armed: false))
        guard case .rowEnded(_, let action, _)? = effects(feed(&router, [ScrollSample(stage: .ended)], list(left: .none))).first else {
            return XCTFail("no end")
        }
        XCTAssertNil(action)
    }

    func testWithoutARowOrWithoutActionsASwipeIsPlainScrolling() {
        var router = GestureRouter()
        var outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 12, count: 10), list(row: nil))
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty })

        outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 12, count: 10), list(right: .none, left: .none))
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty })
    }

    func testARowCannotBeDraggedFurtherThanItsWidth() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 50, count: 40), list())
        XCTAssertEqual(effects(outcomes).last, .row(id: "a#1", offset: 420, action: .toggleRead, armed: true))
    }

    // MARK: Swipe out of a message

    func testSwipingRightInAMessageGoesBack() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 15, count: 8), message)
        XCTAssertEqual(router.mode, .back)
        XCTAssertEqual(effects(outcomes).last, .back(offset: 120, armed: true))
        XCTAssertEqual(effects(feed(&router, [ScrollSample(stage: .ended)], message)), [.backEnded(leave: true)])
    }

    func testAShortSwipeStaysInTheMessage() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dx: 15, count: 4), message)
        XCTAssertEqual(effects(feed(&router, [ScrollSample(stage: .ended)], message)), [.backEnded(leave: false)])
    }

    func testSwipingLeftOrScrollingInAMessageIsLeftAlone() {
        var router = GestureRouter()
        var outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: -15, count: 8), message)
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty })
        outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dy: -15, count: 8), message)
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty })
        outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dy: 15, count: 8), message)
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty }, "there is no pull inside a message")
    }

    func testAZoomedMessageKeepsItsSwipes() {
        var router = GestureRouter()
        let zoomed = GestureContext(screen: .message, canGoBack: false)
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 15, count: 8), zoomed)
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty })
    }

    // MARK: Telling gestures apart

    func testTinyMovementsDecideNothing() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 1, dy: 1, count: 2), list())
        XCTAssertEqual(router.mode, .undecided)
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume })
    }

    func testADiagonalMovementIsPlainScrolling() {
        var router = GestureRouter()
        let outcomes = feed(&router, [ScrollSample(stage: .began)] + moves(dx: 5, dy: 5, count: 10), list())
        XCTAssertEqual(router.mode, .scrolling)
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty })
    }

    func testTheCoastingAfterOurGestureIsSwallowedAndOtherwisePassedOn() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dy: 10, count: 20) + [ScrollSample(stage: .ended)], list())
        let coasting = feed(&router, [ScrollSample(stage: .momentum, dy: 8), ScrollSample(stage: .momentum, dy: 4), ScrollSample(stage: .momentumEnded)], list())
        XCTAssertEqual(coasting.map(\.consume), [true, true, true], "the list must not jump after a pull")
        XCTAssertEqual(feed(&router, [ScrollSample(stage: .momentum, dy: 2)], list()).map(\.consume), [false])

        feed(&router, [ScrollSample(stage: .began)] + moves(dy: -10, count: 20) + [ScrollSample(stage: .ended)], list())
        XCTAssertEqual(feed(&router, [ScrollSample(stage: .momentum, dy: -8)], list()).map(\.consume), [false])
    }

    func testANewTouchEndsAGestureThatNeverReportedItsEnd() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dx: 12, count: 10), list())
        let outcomes = feed(&router, [ScrollSample(stage: .began)], list())
        XCTAssertEqual(effects(outcomes), [.rowEnded(id: "a#1", action: nil, offset: 120)], "nothing is carried out behind the user's back")
        XCTAssertEqual(router.mode, .undecided)
    }

    func testResetLetsGoWithoutCarryingAnythingOut() {
        var router = GestureRouter()
        feed(&router, [ScrollSample(stage: .began)] + moves(dy: 10, count: 30), list())
        XCTAssertEqual(router.reset(), [.pullEnded(refresh: false)])
        XCTAssertEqual(router.mode, .idle)
        XCTAssertEqual(router.reset(), [])
    }

    func testEventsWithoutATouchAreIgnored() {
        var router = GestureRouter()
        let outcomes = feed(&router, moves(dy: 10, count: 5) + [ScrollSample(stage: .ended)], list())
        XCTAssertTrue(outcomes.allSatisfy { !$0.consume && $0.effects.isEmpty })
    }

    func testTheMovementThatComesWithTheFirstEventCounts() {
        // The event that begins a gesture usually carries its first few points.
        var plain = GestureRouter()
        feed(&plain, [ScrollSample(stage: .began)] + moves(dy: 10, count: 13), list())
        guard case .pull(let without, _)? = effects(feed(&plain, moves(dy: 10, count: 1), list())).last else { return XCTFail("no pull") }

        var carried = GestureRouter()
        feed(&carried, [ScrollSample(stage: .began, dy: 20)] + moves(dy: 10, count: 13), list())
        guard case .pull(let with, _)? = effects(feed(&carried, moves(dy: 10, count: 1), list())).last else { return XCTFail("no pull") }
        XCTAssertGreaterThan(with, without)

        // Fingers resting (no movement) and then starting: the second beginning starts afresh.
        var rested = GestureRouter()
        feed(&rested, [ScrollSample(stage: .began), ScrollSample(stage: .began, dx: -3)] + moves(dx: -12, count: 12), list())
        XCTAssertEqual(rested.mode, .row("a#1"))
    }

    func testTheListReportsItsTopThroughItsNeighbours() {
        // The view that measures is followed by views that say nothing. Whatever the order
        // they are asked in, the measured value must survive: a list that always seemed to be
        // at its top turned every drag downwards into a refresh.
        var value: Double? = nil
        ListTopKey.reduce(value: &value) { -214 }
        ListTopKey.reduce(value: &value) { nil }
        XCTAssertEqual(value, -214)

        var later: Double? = nil
        ListTopKey.reduce(value: &later) { nil }
        ListTopKey.reduce(value: &later) { -30 }
        XCTAssertEqual(later, -30)
        XCTAssertNil(ListTopKey.defaultValue)
    }

    // MARK: What the trackpad sends

    /// A scroll event as the system delivers it, made here instead of by a trackpad.
    private func scrollEvent(
        phase: Int64 = 0, momentum: Int64 = 0, dy: Int32 = 7, dx: Int32 = 3, natural: Bool = true, precise: Bool = true
    ) throws -> NSEvent {
        let made = CGEvent(
            scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
        let event = try XCTUnwrap(made)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        // The field that says the scrolling direction is "natural".
        event.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 137)), value: natural ? 1 : 0)
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    func testTrackpadEventsAreReadCorrectly() throws {
        XCTAssertEqual(ScrollSample(try scrollEvent(phase: 1))?.stage, .began)
        XCTAssertEqual(ScrollSample(try scrollEvent(phase: 128))?.stage, .began, "fingers resting on the trackpad")
        XCTAssertEqual(ScrollSample(try scrollEvent(phase: 4))?.stage, .ended)
        XCTAssertEqual(ScrollSample(try scrollEvent(phase: 8))?.stage, .cancelled)
        XCTAssertEqual(ScrollSample(try scrollEvent(momentum: 1))?.stage, .momentum)
        XCTAssertEqual(ScrollSample(try scrollEvent(momentum: 2))?.stage, .momentum)
        XCTAssertEqual(ScrollSample(try scrollEvent(momentum: 3))?.stage, .momentumEnded)

        let moved = try XCTUnwrap(ScrollSample(try scrollEvent(phase: 2, dy: 7, dx: -3)))
        XCTAssertEqual(moved.stage, .moved)
        XCTAssertEqual(moved.dy, 7)
        XCTAssertEqual(moved.dx, -3)
        XCTAssertTrue(moved.followsFingers)
        XCTAssertEqual(ScrollSample(try scrollEvent(phase: 2, natural: false))?.followsFingers, false)
    }

    func testAMouseWheelIsNotAGesture() throws {
        XCTAssertNil(ScrollSample(try scrollEvent(precise: false)), "a wheel that clicks")
        XCTAssertNil(ScrollSample(try scrollEvent()), "a smooth wheel has no touch to follow either")
    }
}
