import AppKit
import SwiftUI
import WebKit

/// Developer aid: draws one of the app's screens with made-up mail into a PNG and exits, so
/// layouts can be checked (and screenshots made) without opening the menu or showing real mail.
///
///     MAILBAR_SNAPSHOT=/tmp/out.png MAILBAR_SNAPSHOT_STATE=list MailBar.app/Contents/MacOS/MailBar
///
/// MAILBAR_SNAPSHOT_STATE is one of the SampleScene names (list, detail, search, snoozed, empty,
/// permission, notrunning, settings-general, …, onboarding). MAILBAR_SNAPSHOT_DARK=1
/// draws in dark mode; MAILBAR_SNAPSHOT_ACCOUNT=a|b picks one sample account;
/// MAILBAR_SNAPSHOT_SCALE=2 draws at twice the size even where no screen is a Retina one. Add
/// `-AppleLanguages "(it)"` to the command to draw in another language.
@MainActor
enum DebugSnapshot {
    private static var window: NSWindow?

    /// Returns true when the process was started to draw a snapshot.
    static func runIfRequested() -> Bool {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MAILBAR_SNAPSHOT"] else { return false }
        let scene = SampleScene(rawValue: environment["MAILBAR_SNAPSHOT_STATE"] ?? "list") ?? .list
        let dark = environment["MAILBAR_SNAPSHOT_DARK"] == "1"
        let scale = environment["MAILBAR_SNAPSHOT_SCALE"].flatMap(Double.init).map { CGFloat($0) }

        // A copy of the app that macOS has not registered shows the generic icon; the
        // welcome screen should show MailBar's own.
        if let icon = Bundle.main.image(forResource: "AppIcon") { NSApp.applicationIconImage = icon }

        let model = AppModel(sample: scene)
        if let account = environment["MAILBAR_SNAPSHOT_ACCOUNT"] { model.prefs.selectedAccountID = account }

        let content: AnyView
        if scene == .onboarding {
            content = AnyView(OnboardingView(model: model) {})
        } else if scene.settingsTab != nil {
            content = AnyView(SettingsView(model: model))
        } else {
            content = AnyView(PopoverView(model: model))
        }
        let host = NSHostingView(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)

        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFrontRegardless()
        self.window = window

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.0))
            guard let rep = await picture(of: host, scale: scale),
                  let png = rep.representation(using: .png, properties: [:]) else { exit(2) }
            do {
                try png.write(to: URL(fileURLWithPath: path))
                exit(0)
            } catch {
                exit(3)
            }
        }
        return true
    }

    /// A picture of a view as it is on screen. A formatted message is drawn by another
    /// process, which the usual way of drawing a view into a bitmap doesn't see: each web view
    /// is asked for its own picture, and that is put where the web view is.
    static func picture(of view: NSView, backdrop: Bool = false, scale: CGFloat? = nil) async -> NSBitmapImageRep? {
        let webViews = descendants(of: view).compactMap { $0 as? WKWebView }.filter { !$0.isHiddenOrHasHiddenAncestor }
        if !webViews.isEmpty {
            // Give the message time to arrive, then a moment to be laid out.
            let deadline = Date().addingTimeInterval(6)
            while webViews.contains(where: { $0.isLoading || $0.url == nil }), Date() < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard let rep = bitmap(for: view, scale: scale) else { return nil }
        if backdrop, let context = NSGraphicsContext(bitmapImageRep: rep) {
            // The backdrop of a popover or window is drawn by the system, outside the view;
            // paint a stand-in first, or light text would end up on a blank background.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                NSRect(origin: .zero, size: view.bounds.size).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        for webView in webViews {
            guard let image = await snapshot(of: webView), let context = NSGraphicsContext(bitmapImageRep: rep) else { continue }
            var frame = webView.convert(webView.bounds, to: view)
            if view.isFlipped { frame.origin.y = view.bounds.height - frame.maxY }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
        }
        return rep
    }

    /// A bitmap for the view at its screen's scale, or at `scale` when one is given.
    private static func bitmap(for view: NSView, scale: CGFloat?) -> NSBitmapImageRep? {
        guard let scale, scale > 0 else { return view.bitmapImageRepForCachingDisplay(in: view.bounds) }
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((size.width * scale).rounded()), pixelsHigh: Int((size.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        return rep
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private static func snapshot(of webView: WKWebView) async -> NSImage? {
        await withCheckedContinuation { (done: CheckedContinuation<NSImage?, Never>) in
            webView.takeSnapshot(with: nil) { image, _ in done.resume(returning: image) }
        }
    }
}
