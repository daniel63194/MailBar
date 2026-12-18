import AppKit

/// Makes SwiftUI let go of a message that was closed.
///
/// SwiftUI remembers the view that had the keyboard last, and with it everything around it.
/// A reply that was written under a message and put away leaves such a memory behind: after
/// the message is closed its whole view stays in memory, with the web view that drew it and
/// the process behind that, until the keyboard goes somewhere else. In an app that sits in the
/// menu bar for weeks that can be a long time.
///
/// What ends it is the keyboard changing hands once, after the message's view is gone. So the
/// popover's own view takes it for an instant and gives it up again: nobody is typing at that
/// moment, and nothing on screen changes. (Measured on macOS 27; `MessageViewLifetimeTests`
/// fails if this stops working, and says so too if it is no longer needed.)
@MainActor
enum KeyboardFocus {
    /// How long after a message closes: whoever takes the keyboard next has it by then.
    static let settleDelay: TimeInterval = 0.25

    /// Passes the keyboard through `view` and gives it up. Does nothing while somebody is
    /// typing: the search field or a reply keeps the keyboard, and taking it is itself the
    /// change that was needed.
    static func passThrough(_ view: NSView) {
        guard let window = view.window, !(window.firstResponder is NSText) else { return }
        guard window.makeFirstResponder(view) else { return }
        window.makeFirstResponder(nil)
    }
}
