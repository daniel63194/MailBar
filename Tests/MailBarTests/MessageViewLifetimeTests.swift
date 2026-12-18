import SwiftUI
import WebKit
import XCTest
@testable import MailBar

/// A formatted message is drawn by a web view with a process of its own behind it. MailBar
/// stays open for weeks: when a message is closed, all of that has to go. These tests put the
/// real popover into a window far off screen, with made-up mail, and watch what is let go.
@MainActor
final class MessageViewLifetimeTests: XCTestCase {
    /// A window that takes a first responder like the popover's does.
    private final class Stage: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    private var window: NSWindow?

    override func setUp() async throws {
        _ = NSApplication.shared
        MailWebController.storageFolderForTesting = testStorage
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
    }

    private func popover(_ model: AppModel, settles: Bool = true) -> NSView {
        let hosting = NSHostingView(rootView: PopoverView(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: 440, height: 600)
        let stage = Stage(contentRect: NSRect(x: -10000, y: 0, width: 440, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        stage.isReleasedWhenClosed = false
        stage.contentView = hosting
        stage.orderBack(nil)
        window = stage
        if settles {
            // What the app does (Main.swift), without the wait.
            model.settleKeyboard = { [weak hosting] in
                DispatchQueue.main.async { hosting.map(KeyboardFocus.passThrough) }
            }
        }
        return hosting
    }

    /// Opens the sample newsletter and waits until its web view has drawn it.
    private func openNewsletter(_ model: AppModel, file: StaticString = #filePath, line: UInt = #line) async -> MailMessage? {
        await pause(0.4)
        guard let newsletter = model.listed.first(where: { $0.senderName.hasPrefix("Example Newsletter") }) else {
            XCTFail("the sample newsletter is not in the list", file: file, line: line)
            return nil
        }
        model.open(newsletter)
        let drawn = await eventually(12) { model.shownWeb?.state == .shown }
        XCTAssertTrue(drawn, "the formatted message was drawn", file: file, line: line)
        return newsletter
    }

    private func writeAndPutAway(_ model: AppModel, _ message: MailMessage) async {
        model.startReply(to: message, all: false)
        await pause(0.7)
        XCTAssertTrue(window?.firstResponder is NSText, "the reply has the keyboard")
        model.closeComposer()
        await pause(0.3)
    }

    /// Going from one message straight to the next, the view of the first may leave after
    /// the view of the second has arrived. What the second set up for the trackpad stays.
    func testTheNextMessageKeepsItsGestures() async {
        let model = AppModel(sample: .list)
        _ = popover(model)
        await pause(0.4)
        let plain = model.listed.filter { !$0.senderName.hasPrefix("Example Newsletter") }
        guard plain.count >= 3 else { return XCTFail("the sample list has too few plain messages") }
        for message in plain.prefix(3) {
            model.open(message)
            let ready = await eventually(5) { model.gestures.messageOwner == message.id && model.gestures.pinchScalesText }
            XCTAssertTrue(ready, "a pinch resizes the text of \(message.senderName)'s plain message")
            await pause(0.3)
            XCTAssertEqual(model.gestures.messageOwner, message.id, "the view that left did not take it back")
            XCTAssertTrue(model.gestures.pinchScalesText)
        }
        model.back()
        let rest = await eventually(5) { model.gestures.messageOwner == nil && !model.gestures.pinchScalesText }
        XCTAssertTrue(rest, "back in the list, nothing is left set")
    }

    func testAClosedMessageLetsItsWebViewGo() async {
        let model = AppModel(sample: .list)
        _ = popover(model)
        guard await openNewsletter(model) != nil else { return }
        weak var web = model.shownWeb
        weak var view = model.shownWeb?.webView
        model.back()
        _ = await eventually(5) { web == nil && view == nil }
        XCTAssertNil(web, "the controller of a closed message is still held")
        XCTAssertNil(view, "the web view of a closed message is still held")
    }

    func testAfterAReplyWasWrittenTheClosedMessageIsStillLetGo() async {
        let model = AppModel(sample: .list)
        _ = popover(model)
        guard let newsletter = await openNewsletter(model) else { return }
        weak var web = model.shownWeb
        await writeAndPutAway(model, newsletter)
        model.back()
        _ = await eventually(5) { web == nil }
        XCTAssertNil(web, "a message under which a reply was written is still held after it was closed")
        XCTAssertFalse(window?.firstResponder is NSView, "and nobody is left holding the keyboard")
    }

    func testGoingOnToAnotherMessageLetsTheFirstOneGo() async {
        let model = AppModel(sample: .list)
        _ = popover(model)
        guard let newsletter = await openNewsletter(model) else { return }
        weak var web = model.shownWeb
        await writeAndPutAway(model, newsletter)
        guard let other = model.listed.first(where: { $0.id != newsletter.id }) else { return XCTFail("no second message") }
        model.open(other)
        _ = await eventually(5) { web == nil }
        XCTAssertNil(web)
    }

    /// The pass-through must never take the keyboard from somebody who is typing.
    func testTheKeyboardIsLeftToWhoeverIsTyping() async {
        let model = AppModel(sample: .list)
        let hosting = popover(model)
        guard let newsletter = await openNewsletter(model) else { return }
        weak var web = model.shownWeb
        await writeAndPutAway(model, newsletter)

        // "/" in a message: the message closes and the search field takes the keyboard.
        model.focusSearch()
        _ = await eventually(3) { self.window?.firstResponder is NSText }
        await pause(0.3)
        XCTAssertTrue(window?.firstResponder is NSText, "the search field kept the keyboard")
        _ = await eventually(5) { web == nil }
        XCTAssertNil(web, "the keyboard going to the search field is change enough")

        // A reply being written keeps it too.
        guard let other = model.listed.first(where: { $0.id != newsletter.id }) else { return XCTFail("no second message") }
        model.open(other)
        model.startReply(to: other, all: false)
        _ = await eventually(3) { model.composer.messageKey == other.stableKey && self.window?.firstResponder is NSText }
        let typing = window?.firstResponder
        KeyboardFocus.passThrough(hosting)
        XCTAssertTrue(window?.firstResponder === typing, "the reply kept the keyboard")
    }

    /// Why `KeyboardFocus` exists. Without it, a message under which a reply was written and
    /// put away stays in memory after it was closed. If this test starts failing, a newer
    /// system no longer needs the workaround: it can go, and this test with it.
    func testWithoutThePassThroughSuchAMessageStays() async {
        let model = AppModel(sample: .list)
        _ = popover(model, settles: false)
        guard let newsletter = await openNewsletter(model) else { return }
        weak var web = model.shownWeb
        await writeAndPutAway(model, newsletter)
        model.back()
        await pause(1.5)
        XCTAssertNotNil(web, "SwiftUI now lets the message go by itself: KeyboardFocus is no longer needed")
    }
}
