import AppKit
import Observation
import os
import SwiftUI

@main
@MainActor
enum MailBarMain {
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// The app shell: the menu bar item, its popover and menu, the Settings and Welcome windows.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private(set) var model: AppModel!
    private(set) var statusItem: NSStatusItem!
    let popover = NSPopover()
    private let notifier = Notifier()
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var gestureMonitor: Any?
    private(set) var settingsWindow: NSWindow?
    private(set) var onboardingWindow: NSWindow?
    /// When the popover last began to close, to tell "this click closed it" from "open it".
    private var popoverClosing = Date.distantPast
    private let log = Logger(subsystem: Product.bundleID, category: "app")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if DebugSnapshot.runIfRequested() { return }

        // Demo mode: the whole app with made-up mail, for screenshots, recordings and trying
        // the interface without showing anyone's real inbox.
        //     open MailBar.app --args -MailBarDemo list
        // Self-test: demo mode driven by the app itself, see SelfTest.swift.
        //     MailBar.app/Contents/MacOS/MailBar -MailBarSelfTest <folder for the report>
        let selfTestFolder = UserDefaults.standard.string(forKey: "MailBarSelfTest")
        var demo = UserDefaults.standard.string(forKey: "MailBarDemo").map { SampleScene(rawValue: $0) ?? .list }
        if selfTestFolder != nil { demo = .list }
        if let demo {
            model = AppModel(sample: demo)
        } else {
            // A second copy would show a second icon and ask Mail everything twice.
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: Product.bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
            model = AppModel()
        }
        buildMainMenu()
        buildStatusItem()
        buildPopover()
        connect()
        model.start()
        trackStatusItem()
        let shortcut = !model.prefs.hotKeyEnabled ? "off" : (model.hotKeyFailed ? "refused" : "registered")
        log.notice("started \(Product.version, privacy: .public) (\(Product.build, privacy: .public)); status item visible=\(self.statusItem.isVisible) shortcut=\(shortcut, privacy: .public)")

        if let selfTestFolder {
            Task { await runSelfTest(reportingTo: URL(fileURLWithPath: selfTestFolder, isDirectory: true)) }
        } else if let demo {
            if demo == .onboarding { showOnboarding() }
            if demo.settingsTab != nil { showSettings(model.settingsTab) }
        } else if !model.prefs.onboardingDone {
            showOnboarding()
        }
    }

    private func connect() {
        model.notifier = notifier
        model.showSettings = { [weak self] tab in self?.showSettings(tab) }
        model.closePopover = { [weak self] in self?.popover.performClose(nil) }
        model.releaseKeyboard = { [weak self] in
            guard let self, self.popover.isShown else { return }
            self.popover.contentViewController?.view.window?.makeFirstResponder(nil)
        }
        model.settleKeyboard = { [weak self] in
            // A moment later: whoever takes the keyboard next (the search field, a reply to
            // the next message) has it by then, and is left alone.
            DispatchQueue.main.asyncAfter(deadline: .now() + KeyboardFocus.settleDelay) {
                guard let self, self.popover.isShown, let view = self.popover.contentViewController?.view else { return }
                KeyboardFocus.passThrough(view)
            }
        }

        notifier.configure()
        notifier.onOpen = { [weak self] mail in self?.openMessage(mail) }
        notifier.onMarkRead = { [weak self] mail in
            self?.model.markRead(messageKey: mail.key, id: mail.id, received: mail.received, sender: mail.sender, subject: mail.subject)
        }
        notifier.onCopyCode = { [weak self] code in self?.model.copyCode(code) }
        notifier.onRemindLater = { [weak self] mail in
            self?.model.remindLater(messageKey: mail.key, id: mail.id, received: mail.received, sender: mail.sender, subject: mail.subject)
        }

        HotKeyCenter.shared.handler = { [weak self] in self?.togglePopover() }

        // A reply that is waiting out its undo time must not go out when the Mac wakes up
        // again, hours later.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.systemWillSleep() }
        }
    }

    // MARK: Menu bar item

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = model.isSample ? "MailBarDemoStatusItem" : "MailBarStatusItem"
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    /// Redraws the menu bar item now and again whenever anything it shows changes.
    private func trackStatusItem() {
        withObservationTracking {
            updateStatusItem()
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackStatusItem() }
        }
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let badge = model.badgeText
        let symbol = model.needsAttention ? "envelope.badge" : "envelope"
        // A reply that did not go out is the one thing here that can't wait for the user to
        // open the popover by chance.
        let problem = model.hasReplyProblem
        let image = (problem ? Self.markedImage(symbol) : nil)
            ?? NSImage(systemSymbolName: symbol, accessibilityDescription: Product.name)
        image?.isTemplate = true
        button.image = image
        button.title = badge.isEmpty ? "" : " " + badge
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let summary = problem ? L("A reply was not sent") + " · " + model.summary : model.summary
        button.toolTip = "\(Product.name): \(summary)"
        button.setAccessibilityLabel("\(Product.name), \(summary)")
    }

    /// The menu bar icon with a warning sign beside it.
    static func markedImage(_ symbol: String) -> NSImage? {
        guard let envelope = NSImage(systemSymbolName: symbol, accessibilityDescription: nil),
              let warning = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)) else { return nil }
        let gap = 2.0
        let size = NSSize(
            width: envelope.size.width + gap + warning.size.width,
            height: max(envelope.size.height, warning.size.height))
        let image = NSImage(size: size, flipped: false) { _ in
            envelope.draw(
                at: NSPoint(x: 0, y: (size.height - envelope.size.height) / 2),
                from: .zero, operation: .sourceOver, fraction: 1)
            warning.draw(
                at: NSPoint(x: envelope.size.width + gap, y: (size.height - warning.size.height) / 2),
                from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = Product.name
        return image
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showContextMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else if Date().timeIntervalSince(popoverClosing) > 0.35 {
            // A click on the icon while the popover is open closes it on the way down; without
            // this check the same click would open it again on the way up.
            showPopover()
        }
    }

    // MARK: Popover

    private func buildPopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = model.viewSize
        popover.contentViewController = NSHostingController(rootView: PopoverView(model: model))
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        model.viewSize = sizeThatFits(model.prefs.popoverSize.size, on: button.window?.screen ?? NSScreen.main)
        popover.contentSize = model.viewSize
        model.popoverWillOpen()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if let window = popover.contentViewController?.view.window {
            window.makeKey()
            // Keys go to the list first; the search field takes them when asked (⌘F or /).
            window.makeFirstResponder(nil)
        }
        // A reply that was being written is where the popover opens, cursor in the text.
        if model.composer.messageKey != nil { model.composer.focusTick += 1 }
        installMonitors()
    }

    /// The chosen size, or as much of it as the screen has room for under the menu bar.
    private func sizeThatFits(_ wanted: CGSize, on screen: NSScreen?) -> CGSize {
        guard let visible = screen?.visibleFrame else { return wanted }
        return CGSize(
            width: min(wanted.width, max(360, visible.width - 24)),
            height: min(wanted.height, max(420, visible.height - 40)))
    }

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popover.isShown,
                  let window = self.popover.contentViewController?.view.window, event.window === window else {
                return event
            }
            let editing = window.firstResponder is NSTextView
            return self.model.handleKey(event, isEditingText: editing) ? nil : event
        }
        // Two fingers on the trackpad: pulling the list down, swiping a row or a message
        // aside, pinching. What is plain scrolling is passed on untouched.
        gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] event in
            guard let self else { return event }
            return self.handleGesture(event) ? nil : event
        }
        // A click in another app closes the popover even when this app isn't the active one.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.popover.performClose(nil) }
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let gestureMonitor { NSEvent.removeMonitor(gestureMonitor) }
        keyMonitor = nil
        clickMonitor = nil
        gestureMonitor = nil
    }

    /// Hands a trackpad event that is aimed at the popover to the gestures. Returns true when
    /// they used it up and nothing else should see it.
    func handleGesture(_ event: NSEvent) -> Bool {
        guard popover.isShown, let view = popover.contentViewController?.view,
              let window = view.window, event.window === window else { return false }
        switch event.type {
        case .scrollWheel:
            guard let sample = ScrollSample(event) else { return false }
            let point = Self.point(of: event, in: view)
            if model.opened == nil, model.gestures.listFrame.contains(point), let top = Self.listTop(under: event, in: view) {
                // Asked at this very moment: what the views report arrives one update later,
                // and a pull must not start because of where the list was a moment ago.
                model.gestures.listTop = top
            }
            return model.handleScroll(sample, at: point)
        case .magnify:
            return model.handleMagnify(Double(event.magnification))
        case .smartMagnify:
            return model.handleSmartMagnify()
        default:
            return false
        }
    }

    /// How far the scroll view under the pointer is from its top: 0 at rest, negative once it
    /// is scrolled down, positive while it is stretched beyond its top.
    static func listTop(under event: NSEvent, in view: NSView) -> Double? {
        let point = view.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let scroll = view.hitTest(point)?.enclosingScrollView else { return nil }
        return -Double(scroll.contentView.bounds.origin.y)
    }

    /// Where the pointer is, measured from the top left corner of the popover's content, which
    /// is how the views report where they are.
    static func point(of event: NSEvent, in view: NSView) -> CGPoint {
        let point = view.convert(event.locationInWindow, from: nil)
        return view.isFlipped ? point : CGPoint(x: point.x, y: view.bounds.height - point.y)
    }

    func popoverWillClose(_ notification: Notification) {
        popoverClosing = Date()
    }

    func popoverDidClose(_ notification: Notification) {
        removeMonitors()
        model.popoverDidClose()
        hideIfIdle()
    }

    /// With nothing of ours left on screen, hand the keyboard back to the app the user was in.
    private func hideIfIdle() {
        let hasWindows = NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
        if !hasWindows, !popover.isShown, NSApp.isActive { NSApp.hide(nil) }
    }

    /// Quitting waits for what the user already asked for: a message archived a moment ago
    /// is archived, a reply that Mail already has is seen through. A reply that is still
    /// inside its undo time is another matter: sending it now is not what "quit" says, and
    /// neither is dropping it, so the user is asked. When it is the system that quits the
    /// apps (logging out, restarting), nobody is asked and it stays a draft.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = self.model else { return .terminateNow }
        let bySystem = Self.systemIsQuittingApps
        guard model.hasPendingWork else {
            if model.drafts.flush() { return .terminateNow }
            // What was written is not on disk (a full disk, a folder that is gone), and
            // after quitting nothing would try again.
            Task {
                let quits = await self.savesDraftsOrAsks(model, bySystem: bySystem)
                NSApp.reply(toApplicationShouldTerminate: quits)
            }
            return .terminateLater
        }
        var sendWaitingReply = false
        if let waiting = model.undo.send, !waiting.isSending, !bySystem, !model.isSample {
            // The clock stops while the question is on the screen.
            model.pauseWaitingSend()
            switch askAboutWaitingReply(waiting) {
            case .send:
                sendWaitingReply = true
            case .keep:
                sendWaitingReply = false
            case .stay:
                model.resumeWaitingSend()
                return .terminateCancel
            }
        }
        // Nobody was asked when the system quits the apps: Send was pressed and the reply
        // does not go out, so its draft says so the next time MailBar opens.
        let unasked = bySystem ? L("MailBar was closed before this reply was sent, so it wasn't sent.") : nil
        Task {
            await model.flushPendingWork(sendWaitingReply: sendWaitingReply, keeping: unasked, limit: bySystem ? 8 : 25)
            let quits = await self.savesDraftsOrAsks(model, bySystem: bySystem)
            NSApp.reply(toApplicationShouldTerminate: quits)
        }
        return .terminateLater
    }

    /// True when the app may quit: the drafts are on disk, or the user gives up what could
    /// not be saved. When the system quits the apps nobody can be asked.
    private func savesDraftsOrAsks(_ model: AppModel, bySystem: Bool) async -> Bool {
        if await model.drafts.flushPatiently(tries: bySystem ? 2 : 3) { return true }
        guard !bySystem, !model.isSample else {
            NSLog("MailBar: %d reply draft(s) could not be saved before quitting", model.drafts.count)
            return true
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("MailBar can't save your reply drafts.")
        alert.informativeText = L("What you wrote since the last save would be lost. The disk may be full: free some space and quit again, or quit anyway.")
        alert.addButton(withTitle: L("Don't Quit"))
        alert.addButton(withTitle: L("Quit Anyway"))
        popover.performClose(nil)
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }

    private enum WaitingReplyAnswer {
        case send, keep, stay
    }

    private func askAboutWaitingReply(_ waiting: OutgoingReply) -> WaitingReplyAnswer {
        let alert = NSAlert()
        alert.messageText = waiting.recipientForText.map { L("Your reply to %@ has not been sent yet.", $0) }
            ?? L("Your reply to %d people has not been sent yet.", waiting.expected.count)
        alert.informativeText = L("MailBar was still waiting, so that you could take it back. As a draft it stays under its message, to be sent later.")
        alert.addButton(withTitle: L("Send Now"))
        alert.addButton(withTitle: L("Keep as Draft"))
        // Esc stays where you were, as it does in every question of the system.
        alert.addButton(withTitle: L("Don't Quit")).keyEquivalent = "\u{1b}"
        popover.performClose(nil)
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .send
        case .alertSecondButtonReturn: return .keep
        default: return .stay
        }
    }

    /// True when the app is being quit because the user is logging out, restarting or
    /// shutting down: the quit request then carries its reason.
    private static var systemIsQuittingApps: Bool {
        func code(_ text: String) -> FourCharCode {
            text.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
        }
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == code("aevt"), event.eventID == code("quit"),
              let reason = event.attributeDescriptor(forKeyword: code("why?")) else { return false }
        let why = reason.typeCodeValue != 0 ? reason.typeCodeValue : reason.enumCodeValue
        return ["logo", "rlgo", "rest", "rrst", "shut", "rsdn"].map(code).contains(why)
    }

    private func openMessage(_ mail: NotifiedMail) {
        model.open(messageKey: mail.key, id: mail.id, received: mail.received, sender: mail.sender, subject: mail.subject)
        showPopover()
    }

    // MARK: Right-click menu

    private func showContextMenu() {
        statusItem.menu = makeContextMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item(L("Open MailBar"), #selector(openPopoverFromMenu)))
        menu.addItem(item(L("Refresh Now"), #selector(refreshNow)))
        menu.addItem(item(L("Open Mail"), #selector(openMail)))

        if model.store.accounts.count > 1 {
            menu.addItem(.separator())
            let all = item(L("All Inboxes"), #selector(selectAccount(_:)))
            all.representedObject = ""
            all.state = model.prefs.selectedAccountID.isEmpty ? .on : .off
            menu.addItem(all)
            for account in model.store.accounts {
                let entry = item(account.name, #selector(selectAccount(_:)))
                entry.representedObject = account.id
                entry.state = model.prefs.selectedAccountID == account.id ? .on : .off
                menu.addItem(entry)
            }
        }

        if model.prefs.notifyMode != .off {
            menu.addItem(.separator())
            let paused = model.prefs.isPaused
            menu.addItem(item(
                paused ? L("Resume Notifications") : L("Pause Notifications for 1 Hour"),
                #selector(toggleNotificationPause)))
        }

        menu.addItem(.separator())
        menu.addItem(item(L("Settings…"), #selector(openSettings), key: ","))
        menu.addItem(item(L("About MailBar"), #selector(showAbout)))
        menu.addItem(.separator())
        menu.addItem(item(L("Quit MailBar"), #selector(quit), key: "q"))
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func openPopoverFromMenu() { showPopover() }
    @objc private func refreshNow() { Task { await model.store.refresh("menu", userInitiated: true) } }
    @objc private func openMail() { model.store.openMail() }
    @objc private func openSettings() { showSettings(model.settingsTab) }
    @objc private func showAbout() { showSettings(.about) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func toggleNotificationPause() { model.setNotificationsPaused(!model.prefs.isPaused) }

    @objc private func selectAccount(_ sender: NSMenuItem) {
        model.prefs.selectedAccountID = sender.representedObject as? String ?? ""
    }

    // MARK: Main menu

    /// The app has no visible menu bar of its own, but its key equivalents still work while
    /// one of its windows has the keyboard. Without an Edit menu, ⌘C and ⌘V wouldn't work in a reply.
    private func buildMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(item(L("About MailBar"), #selector(showAbout)))
        appMenu.addItem(.separator())
        appMenu.addItem(item(L("Settings…"), #selector(openSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(item(L("Quit MailBar"), #selector(quit), key: "q"))
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        main.addItem(appItem)

        let edit = NSMenu(title: L("Edit"))
        edit.addItem(NSMenuItem(title: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)

        let window = NSMenu(title: L("Window"))
        window.addItem(NSMenuItem(title: L("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        window.addItem(NSMenuItem(title: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        let windowItem = NSMenuItem()
        windowItem.submenu = window
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }

    // MARK: Windows

    private func showSettings(_ tab: SettingsTab) {
        popover.performClose(nil)
        model.settingsTab = tab
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = L("MailBar Settings")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        Task { await model.refreshNotificationStatus() }
        present(settingsWindow)
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(model: model) { [weak self] in
                self?.model.prefs.onboardingDone = true
                self?.onboardingWindow?.close()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = L("Welcome to MailBar")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            onboardingWindow = window
        }
        present(onboardingWindow)
    }

    private func present(_ window: NSWindow?) {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === onboardingWindow {
            // Closing the welcome window with its close button also counts as having seen it.
            model.prefs.onboardingDone = true
        }
        // The window is still on screen at this point; look again once it is gone.
        DispatchQueue.main.async { [weak self] in self?.hideIfIdle() }
    }
}
