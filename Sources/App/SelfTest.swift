import AppKit
import Carbon.HIToolbox

/// Developer aid: the app drives its own menu bar item, popover and windows with made-up mail
/// (never real mail, never Mail itself) and writes down what happened.
///
///     MailBar.app/Contents/MacOS/MailBar -MailBarSelfTest /path/to/folder
///
/// The folder gets report.txt and a picture of each screen; the exit code is 0 when no check
/// failed. The popover and windows really appear on screen for a few seconds. Run it with the
/// screen on: locked or asleep, the checks that wait for a window animation are skipped.
extension AppDelegate {
    func runSelfTest(reportingTo folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var report: [String] = []
        var failures = 0
        var skipped = 0

        /// With the screen locked or the display asleep the system doesn't finish window
        /// animations or deliver keys to a window, so a popover that was told to close never
        /// reports that it has. The checks that need the screen are left out, and named,
        /// rather than failing for a reason that has nothing to do with the app. Asked again
        /// before each of them: the display may go to sleep while the test runs.
        func screenIsOff() -> Bool {
            // For finding out what does work with the screen off: nothing is skipped then.
            if ProcessInfo.processInfo.environment["MAILBAR_SELFTEST_IGNORE_SCREEN"] == "1" { return false }
            let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
            let locked = (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
            return locked || CGDisplayIsAsleep(CGMainDisplayID()) != 0
        }
        /// True once the screen was found off after the test began with it on.
        var screenWentOff = false
        let screenWasOn = !screenIsOff()
        /// True once the person at the Mac typed, clicked, scrolled or moved the pointer while
        /// the test ran: another app may then have had the keyboard, or a click outside closed
        /// the popover. The test's own events go to the app's queue and are not counted.
        let started = Date()
        var someoneWorked = false
        func noteSomeoneWorking() {
            let kinds: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel, .leftMouseDragged]
            let since = kinds.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
            if since + 0.5 < Date().timeIntervalSince(started) { someoneWorked = true }
        }

        func check(_ name: String, _ passed: Bool) {
            report.append((passed ? "PASS  " : "FAIL  ") + name)
            if !passed { failures += 1 }
            if screenWasOn, screenIsOff() { screenWentOff = true }
            noteSomeoneWorking()
        }
        func skip(_ name: String) {
            report.append("SKIP  " + name)
            skipped += 1
        }
        func pause(_ seconds: Double = 0.5) async {
            try? await Task.sleep(for: .seconds(seconds))
        }
        func picture(_ view: NSView?, _ name: String) async {
            guard let view, let rep = await DebugSnapshot.picture(of: view, backdrop: true) else { return }
            try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
        }
        /// Puts a key press in the app's event queue, addressed to the popover, as the system would.
        func press(_ keyCode: Int, _ characters: String, flags: NSEvent.ModifierFlags = []) async {
            guard let window = popover.contentViewController?.view.window,
                  let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                    keyCode: UInt16(keyCode)) else { return }
            NSApp.postEvent(event, atStart: false)
            await pause(0.35)
        }
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        /// What a click on the menu bar icon does once the system has tracked it: the button
        /// sends its action. (performClick is ignored by menu bar buttons.)
        func click() {
            guard let button = statusItem.button, let action = button.action else { return }
            NSApp.sendAction(action, to: button.target, from: button)
        }

        // The system places the menu bar item a moment after launch.
        await pause(1.0)

        // --- Menu bar item and popover ---------------------------------------------------
        check("the menu bar item is there", statusItem.button != nil && statusItem.isVisible)
        check("the icon shows how many messages are new", !(statusItem.button?.title ?? "").isEmpty)

        click()
        await pause(1.0)
        check("a click on the icon opens the popover", popover.isShown)
        let content = popover.contentViewController?.view
        check("the popover has its designed size", content?.frame.size == model.viewSize && model.viewSize.width >= 360)
        check("the list holds the sample messages", model.listed.count == 8)
        await picture(content, "1-list")

        // --- Keyboard --------------------------------------------------------------------
        let rows = model.listed
        await press(kVK_DownArrow, down)
        check("Down highlights the first message", model.highlightedID == rows.first?.id)
        await press(kVK_DownArrow, down)
        await press(kVK_Return, "\r")
        check("Return opens the highlighted message", model.opened?.id == rows[1].id)
        await pause(0.8)
        check("opening a message marks it as read", model.current(rows[1]).isRead)
        await picture(content, "2-message")
        await press(kVK_ANSI_J, "j")
        check("J goes to the next message", model.opened?.id == rows[2].id)
        await press(kVK_Escape, "\u{1B}")
        check("Esc returns to the list", model.opened == nil)

        await press(kVK_ANSI_Slash, "/")
        await pause(0.4)
        check("/ puts the cursor in the search field", content?.window?.firstResponder is NSTextView)
        model.searchText = "engine"
        await pause(0.4)
        check("searching narrows the list", model.listed.count == 1)
        await picture(content, "3-search")
        await press(kVK_Escape, "\u{1B}")
        check("Esc clears the search", model.searchText.isEmpty)

        // --- Filters and accounts ----------------------------------------------------------
        model.prefs.filter = .unread
        await pause(0.3)
        // Four were unread; the two opened above have been read since.
        check("the Unread filter leaves only unread messages", model.listed.allSatisfy { !$0.isRead } && model.listed.count == 2)
        model.prefs.filter = .all
        model.prefs.selectedAccountID = "b"
        await pause(0.3)
        check("choosing an account shows only its messages", model.listed.allSatisfy { $0.accountID == "b" } && model.listed.count == 3)
        await picture(content, "4-one-account")
        model.prefs.selectedAccountID = ""

        // --- Replying inside the popover ---------------------------------------------------
        // The made-up mail has no Mail behind it: "sending" ends in the sample store's outbox.
        let ada = rows[1]
        model.open(ada)
        await pause(0.6)
        await press(kVK_ANSI_R, "r")
        await pause(0.6)
        check("R opens a reply under the message", model.composer.messageKey == ada.stableKey)
        check("with the cursor in it", content?.window?.firstResponder is NSTextView)
        await press(kVK_ANSI_O, "O", flags: .shift)
        await press(kVK_ANSI_K, "k")
        check("typing goes into the reply, not to the shortcuts", model.composer.text == "Ok" && model.opened?.id == ada.id)
        check("and is kept as a draft", model.drafts.draft(for: ada.stableKey)?.text == "Ok")
        await picture(content, "4a-reply")

        // ⌘↩ belongs to the Send button, and a button's shortcut is delivered through the
        // key window. With the screen locked or asleep no window becomes key: the shortcut is
        // then left out, and named, and Send is asked for the way the button asks for it, so
        // that everything after the key press is still checked.
        let shortcutsArrive = content?.window?.isKeyWindow == true
        func send() async {
            if shortcutsArrive {
                await press(kVK_Return, "\r", flags: .command)
            } else if let opened = model.opened {
                model.sendReply(to: model.current(opened), detail: SampleData.detail(for: opened))
                await pause(0.35)
            }
        }
        model.prefs.sendDelay = 5
        await send()
        await pause(0.4)
        if shortcutsArrive {
            check("⌘↩ starts the wait before sending", model.undo.send != nil && model.composer.messageKey == nil)
        } else {
            skip("⌘↩ starts the wait before sending")
            check("Send starts the wait before sending", model.undo.send != nil && model.composer.messageKey == nil)
        }
        check("nothing is handed over while it waits", model.store.sampleOutbox.isEmpty)
        await picture(content, "4b-sending")
        await press(kVK_ANSI_Z, "z", flags: .command)
        await pause(0.4)
        check("⌘Z takes the reply back for more writing", model.undo.send == nil && model.composer.text == "Ok")

        model.prefs.sendDelay = 0
        await send()
        await pause(1.0)
        check("without a wait the reply is handed over, once", model.store.sampleOutbox.count == 1)
        check("with the text that was written", model.store.sampleOutbox.first?.text.hasPrefix("Ok") == true)
        check("and its draft is gone", !model.drafts.has(ada.stableKey))
        await press(kVK_Escape, "\u{1B}")
        check("Esc returns to the list after replying", model.opened == nil)

        // --- A formatted message -----------------------------------------------------------
        // Drawn by the real web view, from the sample newsletter's source. Its two pictures
        // on the internet are not asked for: nothing here allows them.
        if let newsletter = model.listed.first(where: { $0.senderName.hasPrefix("Example Newsletter") }) {
            model.open(newsletter)
            var drawn = false
            for _ in 0..<60 where !drawn {
                await pause(0.2)
                drawn = model.shownWeb?.state == .shown
            }
            check("a formatted message is drawn the way it was sent", drawn && model.opened?.id == newsletter.id)
            let words = await model.shownWeb?.visibleText() ?? ""
            check("and its words are read from the page", words.contains("Five ideas worth your time") && words.contains("Unsubscribe"))
            check("it fits the popover without scrolling sideways", (model.shownWeb?.webView.pageZoom ?? 0) > 0.5 && model.shownWeb?.isZoomedIn == false)
            await picture(content, "4c-formatted")
            await press(kVK_ANSI_R, "r")
            await pause(0.8)
            let quote = model.opened.flatMap { opened in
                model.replyQuote(for: opened, detail: SampleData.detail(for: opened), quoting: words)
            } ?? ""
            check("a reply to it quotes the words that were on screen", model.composer.messageKey == newsletter.stableKey && quote.contains("> Five ideas worth your time"))
            await press(kVK_Escape, "\u{1B}")
            await pause(0.3)
            if model.composer.messageKey != nil { await press(kVK_Escape, "\u{1B}") }
            await press(kVK_Escape, "\u{1B}")
            await pause(0.3)
            check("Esc returns to the list from a formatted message", model.opened == nil)
            var released = false
            for _ in 0..<40 where !released {
                await pause(0.2)
                released = model.shownWeb == nil
            }
            check("and the web view of the closed message is let go", released)
        } else {
            check("the sample newsletter is in the list", false)
        }

        // --- Trackpad ------------------------------------------------------------------------
        // Two-finger events made here and put into this app's own queue: they take the same
        // way in as real ones. With the display off nothing scrolls, so these are left out.
        if screenIsOff() {
            skip("pulling the list down arms a refresh")
            skip("letting go refreshes, once")
            skip("a pull taken back gives the list its scrolling back")
            skip("two fingers scroll the list")
            skip("dragging a scrolled list back down scrolls it, and is not a pull")
            skip("swiping a row to the left archives it")
            skip("two fingers to the right leave a message")
        } else if let content, let window = content.window {
            /// A point given in the popover's coordinates (origin at the top left), in the window's.
            func inWindow(_ point: CGPoint) -> NSPoint {
                let local = content.isFlipped ? point : CGPoint(x: point.x, y: content.bounds.height - point.y)
                return content.convert(local, to: nil)
            }
            let frame = model.gestures.listFrame
            let middle = inWindow(CGPoint(x: frame.midX, y: frame.midY))
            let lift = [SyntheticScroll.event(.ended, in: window, at: middle)].compactMap { $0 }

            // The list is where the last message left it (the newsletter is near its end), and
            // a pull starts only at its very top: back there first, the way the scroll bar goes.
            func toTop() async {
                let inSuperview = content.superview?.convert(middle, from: nil) ?? middle
                if let scroll = content.hitTest(inSuperview)?.enclosingScrollView {
                    scroll.contentView.scroll(to: .zero)
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                await pause(0.5)
            }
            await toTop()

            await SyntheticScroll.post(SyntheticScroll.drag(dy: 15, steps: 14, in: window, at: middle))
            await pause(0.3)
            check("pulling the list down arms a refresh", model.gestures.pullOffset > 20 && model.gestures.pullArmed)
            await picture(content, "4c-pull")
            await SyntheticScroll.post(lift)
            await pause(1.2)
            check("letting go refreshes, once", model.gestures.pullCount == 1 && model.gestures.pullOffset == 0)

            // Down a little at the top (a pull), then up without lifting: the list scrolls.
            let reversed = (0..<10).compactMap { _ in SyntheticScroll.event(.changed, dy: -15, in: window, at: middle) }
            await SyntheticScroll.post(SyntheticScroll.drag(dy: 4, steps: 3, in: window, at: middle) + reversed)
            await pause(0.4)
            let pulledBack = model.gestures.pullOffset
            let scrolledAfterPull = model.gestures.listTop
            await SyntheticScroll.post(lift)
            await pause(0.6)
            check("a pull taken back gives the list its scrolling back",
                  pulledBack == 0 && scrolledAfterPull < -60 && model.gestures.pullCount == 1)
            await toTop()

            await SyntheticScroll.post(SyntheticScroll.drag(dy: -15, steps: 10, in: window, at: middle) + lift)
            await pause(0.5)
            let scrolled = model.gestures.listTop
            check("two fingers scroll the list", scrolled < -60 && model.gestures.pullOffset == 0)
            await SyntheticScroll.post(SyntheticScroll.drag(dy: 10, steps: 4, in: window, at: middle))
            await pause(0.3)
            let pulledWhileScrolled = model.gestures.pullOffset
            await SyntheticScroll.post(lift)
            await pause(0.5)
            check("dragging a scrolled list back down scrolls it, and is not a pull",
                  pulledWhileScrolled == 0 && model.gestures.pullCount == 1 && model.gestures.listTop > scrolled)
            // Back to the top, for the rows to be where the next check looks for them.
            await SyntheticScroll.post(SyntheticScroll.drag(dy: 40, steps: 6, in: window, at: middle) + lift)
            await pause(1.5)

            let visible = model.listed.first { row in
                guard let rect = model.gestures.rowFrames[row.id] else { return false }
                return frame.contains(CGPoint(x: rect.midX, y: rect.midY)) && rect.minY > frame.minY + 60
            }
            if let row = visible, let rect = model.gestures.rowFrames[row.id] {
                let onRow = inWindow(CGPoint(x: rect.midX, y: rect.midY))
                let before = model.gestures.pullCount
                await SyntheticScroll.post(SyntheticScroll.drag(dx: -14, steps: 12, in: window, at: onRow))
                await pause(0.3)
                let armed = model.gestures.swipeRowID == row.id && model.gestures.swipeArmed
                await picture(content, "4d-swipe")
                await SyntheticScroll.post([SyntheticScroll.event(.ended, in: window, at: onRow)].compactMap { $0 })
                await pause(0.8)
                check("swiping a row to the left archives it",
                      armed && model.undo.removal?.message.id == row.id && !model.listed.contains { $0.id == row.id })
                model.undoRemoval()
                await pause(0.4)
                check("and Undo puts it back", model.listed.contains { $0.id == row.id } && model.gestures.pullCount >= before)
            } else {
                check("swiping a row to the left archives it", false)
            }

            // In a message, two fingers moving right go back to the list.
            model.open(ada)
            await pause(0.8)
            let opened = model.opened?.id == ada.id
            await SyntheticScroll.post(SyntheticScroll.drag(dx: 14, steps: 12, in: window, at: middle) + lift)
            await pause(0.8)
            check("two fingers to the right leave a message", opened && model.opened == nil)
        }

        // --- Closing and reopening ---------------------------------------------------------
        if screenIsOff() {
            skip("a second click closes the popover")
            skip("and the next one opens it again")
        } else {
            click()
            await pause(0.9)
            check("a second click closes the popover", !popover.isShown)
            click()
            await pause(0.9)
            check("and the next one opens it again", popover.isShown)
        }
        popover.performClose(nil)
        await pause(0.7)

        // --- Right-click menu --------------------------------------------------------------
        let menu = makeContextMenu()
        check("the right-click menu lists All Inboxes and both accounts",
              menu.items.filter { $0.representedObject is String }.count == 3)
        check("every menu command is wired up", menu.items.allSatisfy { $0.isSeparatorItem || ($0.action != nil && $0.target != nil) })

        // --- Windows -----------------------------------------------------------------------
        model.showSettings(.people)
        await pause(0.9)
        check("Settings opens", settingsWindow?.isVisible == true)
        check("on the tab that was asked for", model.settingsTab == .people)
        await picture(settingsWindow?.contentView, "5-settings")
        model.settingsTab = .general
        await pause(0.4)
        await picture(settingsWindow?.contentView, "6-settings-general")
        settingsWindow?.performClose(nil)
        await pause(0.5)
        check("Settings closes", settingsWindow?.isVisible == false)

        showOnboarding()
        await pause(0.9)
        check("the Welcome window opens", onboardingWindow?.isVisible == true)
        await picture(onboardingWindow?.contentView, "7-welcome")
        onboardingWindow?.performClose(nil)
        await pause(0.5)
        check("closing it counts as having seen it", model.prefs.onboardingDone && onboardingWindow?.isVisible == false)

        let total = report.count
        if failures > 0 {
            report.append("\(failures) OF \(total) CHECKS FAILED")
            if screenWentOff {
                report.append("The screen was locked or went to sleep while the test ran: the checks that need it may have failed for that reason alone. Run again with the screen on.")
            }
            if someoneWorked {
                report.append("Someone used the Mac while the test ran: another app may have had the keyboard, or a click outside closed the popover, so the checks that press keys or use gestures may have failed for that reason alone. Run again without touching the Mac.")
            }
        } else if skipped > 0 {
            report.append("\(total - skipped) CHECKS PASSED, \(skipped) SKIPPED: the screen is locked or asleep. Run again with the screen on for those.")
        } else {
            report.append("ALL \(total) CHECKS PASSED")
        }
        let text = report.joined(separator: "\n") + "\n"
        try? text.write(to: folder.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(text, terminator: "")
        exit(failures == 0 ? 0 : 1)
    }
}
