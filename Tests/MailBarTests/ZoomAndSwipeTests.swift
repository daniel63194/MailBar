import AppKit
import Carbon.HIToolbox
import XCTest
@testable import MailBar

/// What the trackpad does at the edges of its gestures, and the ways to the same result
/// without a trackpad.
@MainActor
final class ZoomAndSwipeTests: XCTestCase {
    private var listener: LoopbackListener?
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        MailWebController.storageFolderForTesting = testStorage
    }

    override func tearDown() async throws {
        listener?.stop()
        listener = nil
        windows.forEach { $0.close() }
        windows = []
    }

    private func atTop(_ top: Bool = true) -> GestureContext {
        GestureContext(screen: .list, listAtTop: top, canPull: true, rowID: "a#1",
                       rightAction: .toggleRead, leftAction: .archive, rowWidth: 420, canGoBack: false)
    }

    // MARK: A pull that is taken back

    /// At the top of the list the fingers first go down a little (a pull starts), then the user
    /// changes their mind and moves up to scroll to older mail. Once the pull is back at zero
    /// the list must scroll again, as a list does everywhere else on the Mac.
    func testAPullTakenBackGivesTheListItsScrollingBack() {
        var router = GestureRouter()
        _ = router.handle(ScrollSample(stage: .began)) { self.atTop() }
        for _ in 0..<3 { _ = router.handle(ScrollSample(stage: .moved, dy: 4)) { self.atTop() } }
        XCTAssertEqual(router.mode, .pull, "precondition: 12 pt down at the top is a pull")

        // Up again, 200 pt: the first 12 take the pull back, the rest is scrolling.
        let outcomes = (0..<10).map { _ in router.handle(ScrollSample(stage: .moved, dy: -20)) { self.atTop() } }
        let swallowed = outcomes.dropFirst(1).filter(\.consume).count
        XCTAssertEqual(swallowed, 0, "every scroll event after the pull was back at 0 reaches the list (\(swallowed) of 9 did not; mode \(router.mode))")
    }

    /// A long two-finger scroll back to the top of the list goes a little past it (that part is
    /// a pull, by design), then the fingers reverse to go down again: the list must follow.
    func testAScrollThatTurnedIntoAPullAndReversesScrollsAgain() {
        var router = GestureRouter()
        var top = false
        _ = router.handle(ScrollSample(stage: .began)) { self.atTop(top) }
        for _ in 0..<6 { _ = router.handle(ScrollSample(stage: .moved, dy: 25)) { self.atTop(top) } }
        XCTAssertEqual(router.mode, .scrolling, "precondition: scrolling up in the middle of the list")
        top = true
        _ = router.handle(ScrollSample(stage: .moved, dy: 10)) { self.atTop(top) }
        XCTAssertEqual(router.mode, .pull, "precondition: arrived at the top and still going: a pull")

        let outcomes = (0..<10).map { _ in router.handle(ScrollSample(stage: .moved, dy: -20)) { self.atTop(top) } }
        let swallowed = outcomes.dropFirst(1).filter(\.consume).count
        XCTAssertEqual(swallowed, 0, "the list follows the fingers back down (\(swallowed) of 9 events did not reach it)")
    }

    // MARK: The reading size without a pinch

    /// A keyboard or mouse user (or anyone without a trackpad) wants the text of a plain-text
    /// message bigger. ⌘+ / ⌘− are the Mac's way; nothing else in the app writes textScale either.
    func testTextSizeCanBeChangedWithoutAPinch() throws {
        let model = AppModel(sample: .list)
        let message = try XCTUnwrap(model.listed.first)
        model.open(message)
        model.gestures.pinchScalesText = true   // what MessageDetailView sets for plain text
        let before = model.prefs.textScale

        func key(_ code: Int, _ characters: String, _ plain: String) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                             context: nil, characters: characters, charactersIgnoringModifiers: plain,
                             isARepeat: false, keyCode: UInt16(code))
        }
        let bigger = try XCTUnwrap(key(kVK_ANSI_Equal, "=", "="))
        let handled = model.handleKey(bigger, isEditingText: false)
        XCTAssertTrue(handled || model.prefs.textScale > before,
                      "⌘+ makes the text bigger (handled: \(handled), textScale \(model.prefs.textScale))")
        let smaller = try XCTUnwrap(key(kVK_ANSI_Minus, "-", "-"))
        _ = model.handleKey(smaller, isEditingText: false)
        _ = model.handleKey(smaller, isEditingText: false)
        XCTAssertLessThan(model.prefs.textScale, before, "⌘− makes it smaller")
    }

    // MARK: A part that starts to scroll sideways later

    private func controller(_ changes: [MailWebController.Change] = []) -> MailWebController {
        let controller = changes.isEmpty ? MailWebController() : MailWebController(testing: changes)
        windows.append(offscreenWindow(for: controller.webView))
        return controller
    }

    private func boxScrollsSideways(_ web: MailWebController) async -> Bool {
        let answer = await web.evaluateForTesting(
            "(function(){var b=document.getElementById('box');return b.scrollWidth>b.clientWidth+1})()")
        return (answer as? Bool) ?? ((answer as? NSNumber)?.boolValue ?? false)
    }

    /// The user allowed this sender's pictures. A wide picture sits in a box that scrolls sideways
    /// by itself; like every remote picture it arrives after the page was parsed. Two fingers
    /// moving sideways over it must move the box (movesSideways), not leave the message.
    func testAPictureThatArrivesLateInASidewaysBoxKeepsTheSwipe() async throws {
        let listener = try LoopbackListener()
        self.listener = listener
        let web = controller([.insecurePictures])
        let html = """
            <p>This week's chart</p>
            <div id="box" style="overflow-x:auto;overflow-y:hidden;max-width:100%;height:140px">\
            <img src="\(listener.base)/slow-chart.png" style="height:900px"></div>
            <p>Regards</p>
            """
        let shown = await web.load(html: html, inline: [:], remoteContent: .allowed)
        XCTAssertTrue(shown, "precondition: the message came on screen")
        await pause(0.5)
        XCTAssertFalse(web.movesSideways, "precondition: before the picture arrives nothing is wide")
        // The picture (1:1, 900 pt high, so 900 pt wide) arrives after 2.5 s; the load ends.
        var scrolls = false
        for _ in 0..<40 where !scrolls {
            await pause(0.25)
            scrolls = await boxScrollsSideways(web)
        }
        XCTAssertTrue(scrolls, "precondition: the box now scrolls sideways in the page")
        await pause(1.0)   // didFinish, checkFit: everything the controller does after the load
        XCTAssertTrue(web.movesSideways,
                      "once the picture is in, two fingers sideways move the box instead of leaving the message")
    }

    /// The same message, open with a reply being written, when the popover opens again on a
    /// narrower screen: the table that fitted its box now scrolls sideways in it.
    func testABoxThatStartsToScrollAfterTheViewGotNarrowerKeepsTheSwipe() async {
        let web = controller()
        let html = """
            <p>Figures</p>
            <div id="box" style="overflow-x:auto;max-width:100%"><table width="360" cellspacing="0"><tr>\
            <td>one</td><td>two</td><td>three</td></tr></table></div>
            """
        let shown = await web.load(html: html, inline: [:], remoteContent: .blocked)
        XCTAssertTrue(shown, "precondition: the message came on screen")
        await pause(0.6)
        let before = await boxScrollsSideways(web)
        XCTAssertFalse(before, "precondition: in 440 pt the table fits its box")
        XCTAssertFalse(web.movesSideways)

        web.webView.setFrameSize(NSSize(width: 280, height: 600))
        await pause(1.0)
        let after = await boxScrollsSideways(web)
        XCTAssertTrue(after, "precondition: in 280 pt the box scrolls sideways")
        XCTAssertTrue(web.movesSideways, "in the narrower view two fingers sideways move the box")
    }
    /// ⌘0 brings the text back to its normal size, and the size stays within its range
    /// however often the keys are pressed.
    func testActualSizeAndTheLimits() throws {
        let model = AppModel(sample: .list)
        let message = try XCTUnwrap(model.listed.first)
        model.open(message)
        model.gestures.pinchScalesText = true
        model.prefs.textScale = 1
        for _ in 0..<30 { model.zoomMessage(1) }
        XCTAssertEqual(model.prefs.textScale, Preferences.textScaleRange.upperBound, accuracy: 0.001)
        for _ in 0..<30 { model.zoomMessage(-1) }
        XCTAssertEqual(model.prefs.textScale, Preferences.textScaleRange.lowerBound, accuracy: 0.001)
        model.zoomMessage(0)
        XCTAssertEqual(model.prefs.textScale, 1, accuracy: 0.001)
        model.back()
        XCTAssertFalse(model.zoomMessage(1), "with no message on screen there is nothing to zoom")
        model.prefs.textScale = 1
    }

    /// A box that overflows by a sliver, or that nobody can see, keeps the back swipe.
    func testASliverOrAHiddenBoxKeepsTheBackSwipe() async {
        let web = controller()
        let html = """
            <p>Hello</p>
            <div style="overflow-x:auto;width:200px"><div style="width:204px">almost fits</div></div>
            <div style="overflow-x:auto;width:200px;display:none"><div style="width:900px">hidden</div></div>
            <div style="overflow-x:auto;width:200px;visibility:hidden"><div style="width:900px">unseen</div></div>
            """
        let shown = await web.load(html: html, inline: [:], remoteContent: .blocked)
        XCTAssertTrue(shown, "precondition: the message came on screen")
        await pause(0.6)
        XCTAssertFalse(web.movesSideways)
    }
}
