import AppKit
import WebKit

/// The web view a message is shown in: a WKWebView with everything taken away that is not
/// reading. It never reloads or goes back, takes no drops, offers no menu item that leaves the
/// message, and becomes first responder only when the user clicks into it.
final class MailWebView: WKWebView {
    /// The menu items that stay: they act on what is already on screen. The list names what
    /// is kept, not what is removed, so an item a later system adds is gone until someone
    /// has looked at it.
    static let keptMenuItems: Set<String> = [
        "WKMenuItemIdentifierCopy", "WKMenuItemIdentifierCopyLink", "WKMenuItemIdentifierCopyImage",
        "WKMenuItemIdentifierLookUp", "WKMenuItemIdentifierSpeechMenu",
    ]

    fileprivate var onResize: (() -> Void)?
    fileprivate var onScroll: (() -> Void)?
    /// Where the mouse button last went down, in the view's coordinates.
    fileprivate var lastPress: NSPoint?
    private var focusRequested = false

    // MARK: Focus

    /// Out of the key view loop: the window never picks this view as its first responder.
    override var canBecomeKeyView: Bool { false }

    /// WebKit asks for the keyboard when a page focuses a field (autofocus is enough). Only a
    /// click of the user, or the app through `takeFocus`, gets it.
    override func becomeFirstResponder() -> Bool {
        if focusRequested { return super.becomeFirstResponder() }
        guard let event = NSApp?.currentEvent, event.window === window,
              event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown else { return false }
        return super.becomeFirstResponder()
    }

    /// Gives the view the keyboard on the app's own request, for instance from a shortcut.
    @discardableResult
    func takeFocus() -> Bool {
        focusRequested = true
        defer { focusRequested = false }
        return window?.makeFirstResponder(self) ?? false
    }

    // MARK: Events

    override func mouseDown(with event: NSEvent) {
        lastPress = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        onScroll?()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.width != frame.width
        super.setFrameSize(newSize)
        if changed { onResize?() }
    }

    // MARK: Menu

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        Self.prune(menu)
    }

    /// Removes every item that is not on the list, then the separators left without neighbours.
    static func prune(_ menu: NSMenu) {
        for item in menu.items where !item.isSeparatorItem {
            if let identifier = item.identifier?.rawValue, keptMenuItems.contains(identifier) { continue }
            menu.removeItem(item)
        }
        var previousWasSeparator = true
        for item in menu.items {
            if item.isSeparatorItem, previousWasSeparator { menu.removeItem(item) }
            previousWasSeparator = item.isSeparatorItem
        }
        if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
    }

    // MARK: Drops

    /// WebKit registers for files and addresses while it is being created; dropping one would
    /// load it in place of the message.
    override func registerForDraggedTypes(_ newTypes: [NSPasteboard.PasteboardType]) {}
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { false }

    // MARK: History

    override func reload() -> WKNavigation? { nil }
    override func reloadFromOrigin() -> WKNavigation? { nil }
    override func goBack() -> WKNavigation? { nil }
    override func goForward() -> WKNavigation? { nil }
    override func go(to item: WKBackForwardListItem) -> WKNavigation? { nil }
    override func reload(_ sender: Any?) {}
    override func reloadFromOrigin(_ sender: Any?) {}
    override func goBack(_ sender: Any?) {}
    override func goForward(_ sender: Any?) {}

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        let refused: [Selector] = [
            #selector(reload(_:)), #selector(reloadFromOrigin(_:)), #selector(goBack(_:)), #selector(goForward(_:)),
        ]
        if let action = item.action, refused.contains(action) { return false }
        return super.validateUserInterfaceItem(item)
    }
}

/// Shows the HTML of one message at a time in a web view that cannot run the message's code,
/// reach the network without leave, open another page or read a file.
///
/// The protections are layered, and each stands without the others:
/// - content JavaScript is off for the view, and the policy forbids it again;
/// - the message is served by the app under an address of its own, with a Content-Security-Policy
///   header that names the only things it may load;
/// - a content rule list blocks every load but those, before WebKit asks anyone;
/// - the markup is filtered as text first, so no link, meta, base or frame element exists;
/// - every navigation is refused except the one the controller starts itself.
/// Before the first message, the controller shows itself in this very web view that the rule
/// list and the policy are in force, and shows nothing when they are not.
@MainActor
final class MailWebController: NSObject {
    enum State: Equatable { case idle, loading, shown, failed }

    /// What User-Agent says, on every Mac and in every version: WebKit's own generic text.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)"

    /// How far a wide message is scaled down before it scrolls sideways instead.
    static let smallestFit: CGFloat = 0.5

    /// What a controller is built with. The app always gets `standard`; the rest exists so
    /// that tests can take one protection away and see the others, or the test itself, fail.
    struct Options {
        fileprivate(set) var scheme = "x-message"
        fileprivate(set) var insecurePictures = false
        fileprivate(set) var sendsPolicy = true
        fileprivate(set) var blocksLoads = true
        fileprivate(set) var rules: String?
        fileprivate(set) var filtersMarkup = true
        fileprivate(set) var contentScriptOff = true
        fileprivate(set) var decidesNavigation = true
        fileprivate(set) var probes = true
        fileprivate(set) var clearsData = true
        fileprivate(set) var tamesPositions = true

        static let standard = Options()
    }

    let webView: WKWebView
    private(set) var state: State = .idle
    var onState: ((State) -> Void)?
    /// Called when the user clicks a link. Only http, https and mailto addresses get here.
    var onLink: ((MailLink) -> Void)?
    /// Called with a link's real destination while the pointer is over it, and with nil when it leaves.
    var onHover: ((URL?) -> Void)?

    var isZoomedIn: Bool { webView.magnification > 1.01 }

    /// True while the page is wider than the view: the user zoomed in, or the message is too
    /// wide to be scaled down to fit. Two fingers moving sideways then move the page.
    var movesSideways: Bool {
        if isZoomedIn { return true }
        guard state == .shown else { return false }
        // A wide table in a box of its own: two fingers move the table.
        if scrollsInside { return true }
        guard let naturalWidth else { return false }
        return naturalWidth * view.pageZoom > max(1, view.bounds.width - scrollBarWidth) + 1
    }

    private let options: Options
    private let view: MailWebView
    private let world: WKContentWorld
    private let rulesHolder: WKUserContentController
    private let script: String
    private let bridge = Bridge()
    private let pointerWatcher = PointerWatcher()
    private let handlersRegistered: Bool

    private struct Message: Equatable {
        var html: String
        var inline: [String: MIMEResource]
        var remote: RemoteContent
    }

    /// One load of a message: its address, the bytes it is answered with, its own pictures.
    private struct Document {
        let token: String
        let url: URL
        let body: Data
        let headers: [String: String]
        let inline: [String: MIMEResource]
        var served = false
    }

    private struct Probe {
        let url: URL
        let body: Data
        let headers: [String: String]
        var requests: [String] = []
    }

    private struct Waiter {
        let generation: Int
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var current: Message?
    private var document: Document?
    /// Counts the messages asked for; what an earlier one still has under way is dropped.
    private var generation = 0
    private var navigation: WKNavigation?
    /// The one address the view may go to next. Empty again as soon as it has gone there.
    private var pendingURL: URL?
    private var waiters: [Waiter] = []

    private var preparation: Task<Bool, Never>?
    private var installed = false
    private var probe: Probe?
    private var probeNavigation: WKNavigation?
    private var probeDone: CheckedContinuation<Bool, Never>?

    /// The width the message needs, in its own pixels; nil while it fits the view as it is.
    private var naturalWidth: CGFloat?
    /// What a scroll bar that is always visible takes from the view's width.
    private var scrollBarWidth: CGFloat = 0
    /// True when a part of the message scrolls sideways by itself.
    private var scrollsInside = false

    private var pointer: NSPoint?
    private var hovered: URL?
    private var hoverBusy = false
    private var hoverStale = false

    #if DEBUG
    /// What the controller did, for tests: documents and pictures served, requests refused.
    private(set) var trace: [String] = []
    #endif

    // MARK: Setting up

    override convenience init() {
        self.init(options: .standard)
    }

    private init(options: Options) {
        self.options = options
        world = WKContentWorld.world(name: "MessageChrome")
        script = Self.scriptSource(tamesPositions: options.tamesPositions)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = !options.contentScriptOff
        // Lockdown mode keeps PNG, JPEG, GIF and WebP pictures, system fonts and layout as they
        // are, and takes away the just-in-time compiler, web fonts and the rarer file formats.
        configuration.defaultWebpagePreferences.isLockdownModeEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsAirPlayForMediaPlayback = false
        // Writing Tools have no business in a stranger's message. The property is declared
        // only for apps that need macOS 15 or later, so it is set by its name where the
        // system has it.
        if #available(macOS 15.0, *), configuration.responds(to: NSSelectorFromString("setWritingToolsBehavior:")) {
            configuration.setValue(NSWritingToolsBehavior.none.rawValue, forKey: "writingToolsBehavior")
        }

        rulesHolder = configuration.userContentController
        rulesHolder.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        rulesHolder.add(bridge, contentWorld: world, name: "mailbar")

        // Registering a scheme WebKit serves itself raises an exception; without the
        // handlers there is nothing to show a message with, and nothing is shown.
        var registered = true
        for scheme in [options.scheme, "cid"] {
            if WKWebView.handlesURLScheme(scheme) {
                registered = false
            } else {
                configuration.setURLSchemeHandler(bridge, forURLScheme: scheme)
            }
        }
        handlersRegistered = registered

        view = MailWebView(frame: NSRect(x: 0, y: 0, width: 440, height: 600), configuration: configuration)
        webView = view
        super.init()

        bridge.owner = self
        pointerWatcher.owner = self
        view.navigationDelegate = self
        view.uiDelegate = self
        view.customUserAgent = Self.userAgent
        view.allowsLinkPreview = false
        view.allowsMagnification = true
        view.allowsBackForwardNavigationGestures = false
        view.underPageBackgroundColor = .clear
        view.alphaValue = 0
        view.unregisterDraggedTypes()
        setDrawsBackground(false)
        view.onResize = { [weak self] in self?.viewResized() }
        view.onScroll = { [weak self] in self?.refreshHover() }
        view.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: pointerWatcher, userInfo: nil))
    }

    /// The one folder this component writes to: WebKit keeps the compiled blocking rules in it.
    static var storageFolder: URL {
        #if DEBUG
        if let storageFolderForTesting { return storageFolderForTesting }
        #endif
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return caches.appendingPathComponent(Product.bundleID, isDirectory: true)
            .appendingPathComponent("MessageView", isDirectory: true)
    }

    private static var compiledRules: [String: WKContentRuleList] = [:]

    /// The rule list for these rules, compiled afresh once in the life of the app: a file an
    /// earlier version left behind is never trusted.
    private static func ruleList(for rules: String, standard: Bool) async -> WKContentRuleList? {
        if let list = compiledRules[rules] { return list }
        let folder = storageFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store: WKContentRuleListStore? = WKContentRuleListStore(url: folder)
        let stamp = rules.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }
        let name = standard ? "message" : "message-test-\(stamp)"
        guard let store, let list = try? await store.compileContentRuleList(forIdentifier: name, encodedContentRuleList: rules) else {
            return nil
        }
        compiledRules[rules] = list
        return list
    }

    /// True once everything that guards a message is in place and has been seen to work.
    private func prepared() async -> Bool {
        if let preparation { return await preparation.value }
        let task = Task { @MainActor [weak self] in await self?.setUp() ?? false }
        preparation = task
        let ready = await task.value
        // A failure is not remembered: the next message tries again from the start.
        if !ready, preparation == task { preparation = nil }
        return ready
    }

    private func setUp() async -> Bool {
        guard handlersRegistered else { return false }
        if !installed {
            await view.configuration.websiteDataStore.httpCookieStore.setCookiePolicy(.disallow)
            if options.blocksLoads {
                let rules = options.rules ?? HTMLMail.blockingRules(scheme: options.scheme, insecurePictures: options.insecurePictures)
                let standard = options.rules == nil && !options.insecurePictures && options.scheme == Options.standard.scheme
                guard let list = await Self.ruleList(for: rules, standard: standard) else { return false }
                rulesHolder.add(list)
            }
            installed = true
        }
        return options.probes ? await protectionsWork() : true
    }

    // MARK: Liveness

    /// Shows, in this web view, that what should be blocked is blocked. A rule list can be
    /// installed and match nothing, and a header can be ignored, without any error.
    ///
    /// The first page carries no policy, so only the rule list stands between it and its
    /// canary, an address the app serves itself; a script that would ask for a second one;
    /// and a control that is allowed, to show that the page did ask. The second page has a
    /// policy that forbids its only picture, which the rule list allows.
    private func protectionsWork() async -> Bool {
        let first = await requests(of: """
            <!doctype html><img src="\(options.scheme)://0/canary">\
            <script>document.write('<img src="cid:probe-script">')</script><img src="cid:probe-control">
            """, policy: nil)
        guard first == ["cid:probe-control"] else { return false }
        let second = await requests(of: "<!doctype html><img src=\"cid:probe-canary\">", policy: "default-src 'none'")
        return second == []
    }

    /// Loads a probe page and returns what it asked the app for; nil when it did not load.
    private func requests(of markup: String, policy: String?) async -> [String]? {
        guard let url = URL(string: "\(options.scheme)://\(Self.randomToken())/probe") else { return nil }
        var headers = ["Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store"]
        if let policy { headers["Content-Security-Policy"] = policy }
        probe = Probe(url: url, body: Data(markup.utf8), headers: headers)
        pendingURL = url
        let loaded = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            probeDone = continuation
            probeNavigation = view.load(URLRequest(url: url))
            if probeNavigation == nil { finishProbe(loaded: false) }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if self?.probe?.url == url { self?.finishProbe(loaded: false) }
            }
        }
        let seen = probe?.requests
        probe = nil
        return loaded ? seen : nil
    }

    private func finishProbe(loaded: Bool) {
        probeNavigation = nil
        probeDone?.resume(returning: loaded)
        probeDone = nil
    }

    // MARK: Showing a message

    /// Replaces whatever is shown with this message. Does nothing when exactly this message
    /// (same html, inline and remoteContent) is already shown or loading: the app calls it often.
    func show(html: String, inline: [String: MIMEResource], remoteContent: RemoteContent) {
        let message = Message(html: html, inline: inline, remote: remoteContent)
        if message == current, state == .loading || state == .shown { return }

        generation += 1
        let generation = self.generation
        current = message
        document = nil
        navigation = nil
        naturalWidth = nil
        scrollsInside = false
        settle(upTo: generation - 1, with: false)
        view.alphaValue = 0
        // A probe that is under way belongs to this message as much as to the one before.
        if probe == nil { view.stopLoading() }
        report(hover: nil)
        set(.loading)

        Task { @MainActor [weak self] in await self?.load(message, generation) }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, self.generation == generation, self.state == .loading else { return }
            self.fail(generation)
        }
    }

    /// The same for callers that wait: true once the message is on screen, false when it failed
    /// or another message took its place.
    func load(html: String, inline: [String: MIMEResource], remoteContent: RemoteContent) async -> Bool {
        show(html: html, inline: inline, remoteContent: remoteContent)
        switch state {
        case .shown: return true
        case .idle, .failed: return false
        case .loading:
            let generation = self.generation
            return await withCheckedContinuation { waiters.append(Waiter(generation: generation, continuation: $0)) }
        }
    }

    private func load(_ message: Message, _ generation: Int) async {
        guard await prepared() else {
            fail(generation)
            return
        }
        guard generation == self.generation else { return }
        if options.clearsData {
            // Nothing the message before this one left in a cache is there for this one.
            await view.configuration.websiteDataStore.removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            guard generation == self.generation else { return }
        }

        let coloured = HTMLMail.declaresColours(message.html)
        let token = Self.randomToken()
        guard let url = URL(string: "\(options.scheme)://\(token)\(HTMLMail.documentPath(message.remote, coloured: coloured))") else {
            fail(generation)
            return
        }
        let body = Data((options.filtersMarkup ? HTMLMail.neutralised(message.html) : message.html).utf8)
        var headers = HTMLMail.documentHeaders(message.remote, insecurePictures: options.insecurePictures, byteCount: body.count)
        if !options.sendsPolicy { headers["Content-Security-Policy"] = nil }
        var inline: [String: MIMEResource] = [:]
        for (id, part) in message.inline { inline[HTMLMail.contentID(id)] = part }
        document = Document(token: token, url: url, body: body, headers: headers, inline: inline)

        view.pageZoom = 1
        view.magnification = 1
        // A message with colours of its own gets the white page WebKit draws; the others are
        // drawn on nothing, so the popover shows through in light and in dark.
        setDrawsBackground(coloured)
        pendingURL = url
        navigation = view.load(URLRequest(url: url))
        if navigation == nil { fail(generation) }
    }

    /// The document is parsed and the app's script has made it ready: fit it and show it.
    private func present(scrollWidth: CGFloat, clientWidth: CGFloat) {
        guard state == .loading else { return }
        scrollBarWidth = max(0, view.bounds.width - clientWidth * view.pageZoom)
        naturalWidth = scrollWidth > clientWidth + 1 ? scrollWidth : nil
        applyFit()
        view.alphaValue = 1
        set(.shown)
        checkFit(rounds: 3)
        refreshHover()
    }

    /// Looks again for a part of the message that scrolls sideways by itself. Asked whenever
    /// the page may have changed: when it is shown, when the last picture has arrived, when
    /// the view changes width and after every change of scale.
    private func recheckSideways() {
        let generation = self.generation
        Task { @MainActor [weak self] in
            guard let self, let answer = await self.numbers("return [__mailbar.scrollsInside()]"),
                  generation == self.generation, self.state == .shown else { return }
            self.scrollsInside = answer.first == 1
        }
    }

    private func fail(_ generation: Int) {
        guard generation == self.generation, state != .failed else { return }
        document = nil
        pendingURL = nil
        view.alphaValue = 0
        report(hover: nil)
        set(.failed)
    }

    private func set(_ new: State) {
        guard new != state else { return }
        state = new
        onState?(new)
        if new == .shown || new == .failed { settle(upTo: generation, with: new == .shown) }
    }

    /// Answers the callers of `load` that waited for this message or an earlier one. Those
    /// that waited for an earlier one are told no: it never came on screen.
    private func settle(upTo generation: Int, with shown: Bool) {
        let due = waiters.filter { $0.generation <= generation }
        waiters.removeAll { $0.generation <= generation }
        for waiter in due { waiter.continuation.resume(returning: shown && waiter.generation == generation) }
    }

    private func setDrawsBackground(_ draws: Bool) {
        // Not in the headers, and the only way AppKit has to make a web view see-through.
        // Without it the view keeps its own background, which is dark in dark appearance.
        guard view.responds(to: NSSelectorFromString("_setDrawsBackground:")) else { return }
        view.setValue(draws, forKey: "drawsBackground")
    }

    private static func randomToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<2).map { _ in String(UInt64.random(in: .min ... .max, using: &generator), radix: 16) }
            .map { String(repeating: "0", count: 16 - $0.count) + $0 }.joined()
    }

    // MARK: Fit and zoom

    /// Back to the fitted size after the user zoomed.
    func resetZoom() {
        view.magnification = 1
    }

    /// ⌘+ ⌘− ⌘0 and the ⋯ menu: zooms the message as pinching does, around the middle of
    /// what is on screen. 0 goes back to the fitted size.
    func zoom(_ step: Int) {
        guard state == .shown else { return }
        let target = step == 0 ? 1 : min(max(view.magnification * pow(1.25, CGFloat(step)), 1), 3)
        guard abs(target - view.magnification) > 0.001 else { return }
        view.setMagnification(target, centeredAt: NSPoint(x: view.bounds.midX, y: view.bounds.midY))
    }

    private func applyFit() {
        let usable = max(1, view.bounds.width - scrollBarWidth)
        var factor: CGFloat = 1
        if let naturalWidth, naturalWidth > usable {
            // Rounded down, so that the last pixel does not bring the scroll bar back.
            factor = max(Self.smallestFit, (usable / naturalWidth * 1000).rounded(.down) / 1000)
        }
        if abs(view.pageZoom - factor) > 0.0005 { view.pageZoom = factor }
    }

    /// Measures the page as it is now and scales it down further when it still overflows:
    /// a picture that arrived late, or content that grows with the room it is given.
    private func checkFit(rounds: Int) {
        guard rounds > 0, state == .shown else { return }
        recheckSideways()
        let generation = self.generation
        Task { @MainActor [weak self] in
            guard let self, let size = await self.numbers("return __mailbar.measure()"), size.count == 2,
                  generation == self.generation, self.state == .shown else { return }
            let zoom = self.view.pageZoom
            self.scrollBarWidth = max(0, self.view.bounds.width - size[1] * zoom)
            guard size[0] > size[1] + 1 else { return }
            self.naturalWidth = size[0]
            self.applyFit()
            if abs(self.view.pageZoom - zoom) > 0.0005 { self.checkFit(rounds: rounds - 1) }
        }
    }

    private func viewResized() {
        guard state == .shown else { return }
        applyFit()
        checkFit(rounds: 3)
    }

    // MARK: Reading the page

    /// The text of the message as it is rendered now: what a reader sees, in reading order,
    /// without hidden elements. nil when nothing is shown or it cannot be read.
    func visibleText() async -> String? {
        guard state == .shown else { return nil }
        return await text("return __mailbar.text()")
    }

    private func evaluate(_ body: String, _ arguments: [String: Any], _ done: @escaping @MainActor (Any?) -> Void) {
        view.callAsyncJavaScript(body, arguments: arguments, in: nil, in: world) { result in
            done(try? result.get())
        }
    }

    private func text(_ body: String, _ arguments: [String: Any] = [:]) async -> String? {
        await withCheckedContinuation { continuation in
            evaluate(body, arguments) { continuation.resume(returning: $0 as? String) }
        }
    }

    private func numbers(_ body: String, _ arguments: [String: Any] = [:]) async -> [CGFloat]? {
        await withCheckedContinuation { continuation in
            evaluate(body, arguments) { continuation.resume(returning: ($0 as? [Double])?.map { CGFloat($0) }) }
        }
    }

    // MARK: Links

    /// Where the pointer is, in the view's coordinates; nil when it has left the view.
    func pointerMoved(to point: NSPoint?) {
        pointer = point
        refreshHover()
    }

    /// Asks the page which link lies under the pointer. One question at a time: while one is
    /// out, the pointer's latest place is remembered and asked about next.
    private func refreshHover() {
        guard state == .shown, let point = pointer else {
            report(hover: nil)
            return
        }
        if hoverBusy {
            hoverStale = true
            return
        }
        hoverBusy = true
        let generation = self.generation
        Task { @MainActor [weak self] in
            guard let self else { return }
            let found = await self.text("return __mailbar.linkAt(x, y, zoom)",
                                        ["x": point.x, "y": point.y, "zoom": self.view.pageZoom])
            self.hoverBusy = false
            if self.hoverStale || generation != self.generation {
                self.hoverStale = false
                self.refreshHover()
            } else {
                self.report(hover: found.flatMap { self.destination($0) })
            }
        }
    }

    private func report(hover url: URL?) {
        guard url != hovered else { return }
        hovered = url
        onHover?(url)
    }

    /// An address the page gave as a URL; nil for the message's own address, which a link
    /// without a real destination resolves to.
    private func destination(_ address: String) -> URL? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme != options.scheme, scheme != "about" else { return nil }
        return url
    }

    /// A click on a link, after its navigation was refused.
    private func clicked(_ url: URL) {
        guard let document, let scheme = url.scheme?.lowercased() else { return }
        if scheme == options.scheme {
            // A link to a place in the message itself: scroll there, load nothing.
            if url.host == document.url.host, url.path == document.url.path, let name = url.fragment(percentEncoded: false) {
                evaluate("__mailbar.reveal(name)", ["name": name]) { _ in }
            }
            return
        }
        guard scheme == "http" || scheme == "https" || scheme == "mailto" else { return }
        var arguments: [String: Any] = ["href": url.absoluteString, "zoom": view.pageZoom, "x": 0, "y": 0, "pressed": false]
        if let press = view.lastPress {
            arguments["x"] = press.x
            arguments["y"] = press.y
            arguments["pressed"] = true
        }
        evaluate("return __mailbar.linkText(x, y, zoom, pressed, href)", arguments) { [weak self] found in
            self?.onLink?(Self.link(url, as: found))
        }
    }

    /// A clicked link with what the page says it shows: [its address as the page spells it,
    /// the words a reader sees of it, every other word it holds, 1 when what is drawn may not
    /// be what was read]. The address is checked once
    /// more in this side's own spelling: a link the page could not tell, or told of another
    /// address, is one whose text could not be read.
    nonisolated static func link(_ url: URL, as found: Any?) -> MailLink {
        guard let parts = found as? [Any], parts.count == 3 || parts.count == 4,
              let address = parts[0] as? String, let shown = parts[1] as? String, let others = parts[2] as? String,
              address == url.absoluteString || appSpelling(address) == url.absoluteString else {
            return MailLink(url: url, text: "", isRead: false)
        }
        // What is drawn may not be what was read (writing turned round, nothing shown): the
        // words still count against the link, never for it.
        let doubtful = parts.count == 4 && (parts[3] as? NSNumber)?.intValue != 0
        return MailLink(url: url, text: shown.trimmingCharacters(in: .whitespacesAndNewlines), otherWords: others, isRead: !doubtful)
    }

    /// An address as the page spells it, written the way this side is handed it: after the
    /// part that names the site, what the page keeps as it is and this side escapes is
    /// escaped ({ } | ^ ` \ [ ] " < >, blanks and controls, anything that is not ASCII, a %
    /// that begins no escape, every # after the first); the rest, escapes included, stays.
    /// The same rule as the script's appSpelling. (Reading the page's spelling as a URL
    /// instead would escape the % of its escapes as well, once it holds one of those.)
    nonisolated static func appSpelling(_ address: String) -> String {
        let start: String.Index
        if let scheme = address.range(of: "://") {
            start = address[scheme.upperBound...].firstIndex(where: { "/?#".contains($0) }) ?? address.endIndex
        } else if let colon = address.firstIndex(of: ":") {
            start = address.index(after: colon)
        } else {
            return address
        }
        var out = String(address[..<start])
        let rest = Array(address[start...].unicodeScalars)
        let kept = Set("{}|^`\\[]\"<> ".unicodeScalars)
        var hashes = 0
        for (index, scalar) in rest.enumerated() {
            if scalar == "%" {
                let isEscape = index + 2 < rest.count
                    && rest[index + 1].properties.isASCIIHexDigit && rest[index + 2].properties.isASCIIHexDigit
                out += isEscape ? "%" : "%25"
            } else if scalar == "#" {
                out += hashes == 0 ? "#" : "%23"
                hashes += 1
            } else if kept.contains(scalar) || scalar.value < 33 || scalar.value > 126 {
                for byte in String(scalar).utf8 { out += String(format: "%%%02X", byte) }
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    // MARK: The app's script

    /// The script that runs in the app's own world of every page, where the message's markup
    /// can neither see nor change it. Content JavaScript is off, so the app only ever asks:
    /// nothing in here waits for an event.
    private static func scriptSource(tamesPositions: Bool) -> String {
        let css = """
            @layer mailbar-base {\
            :where(html){color-scheme:light dark}\
            :where(body){color:CanvasText;color:-apple-system-label;font-family:-apple-system,system-ui,sans-serif;font-size:13px;overflow-wrap:anywhere}\
            :where(body:not([marginwidth],[marginheight],[leftmargin],[topmargin],[rightmargin],[bottommargin])){margin:12px}\
            :where(table){font-size:inherit;color:inherit}\
            :where(pre){white-space:pre-wrap}\
            :where(a:any-link){color:\(cssColour(.linkColor, .aqua))}\
            @media (prefers-color-scheme:dark){:where(a:any-link){color:\(cssColour(.linkColor, .darkAqua))}}\
            }
            """
        return scriptTemplate
            .replacingOccurrences(of: "%CSS%", with: css)
            .replacingOccurrences(of: "%TAMES%", with: tamesPositions ? "true" : "false")
            .replacingOccurrences(of: "%DOTS%", with: dotPattern)
    }

    /// The characters an address is written with (".", "/", ":") and those drawn like its dots
    /// (HTMLMail.lookAlikeDots), as a pattern of the page's script: one list for both sides.
    private static let dotPattern: String = {
        var single = #".\/:"#
        var pairs: [String] = []
        for value in HTMLMail.lookAlikeDots.sorted() {
            if value < 0x10000 {
                single += String(format: #"\u%04X"#, value)
            } else {
                let offset = value - 0x10000
                pairs.append(String(format: #"\u%04X\u%04X"#, 0xD800 + (offset >> 10), 0xDC00 + (offset & 0x3FF)))
            }
        }
        return (["[" + single + "]"] + pairs).joined(separator: "|")
    }()

    /// A system colour as CSS, the way it looks in one appearance.
    private static func cssColour(_ colour: NSColor, _ appearance: NSAppearance.Name) -> String {
        var css = "LinkText"
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            guard let rgb = colour.usingColorSpace(.sRGB) else { return }
            let parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()) }
            css = "rgb(\(parts[0]) \(parts[1]) \(parts[2]) / \(Int((rgb.alphaComponent * 100).rounded()))%)"
        }
        return css
    }

    /// The styles go into a cascade layer, behind zero-specificity selectors, in a style
    /// element that comes before everything the message has: any rule of the message wins.
    /// Position fixed and sticky are rewritten where they are declared, in every rule of every
    /// sheet and every style attribute, so they stay harmless whatever state the rule waits for.
    private static let scriptTemplate = """
        (function () {
          'use strict';
          var port = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mailbar;
          if (!window.__mailbar) {
            var api = {};
            var size = null;
            var harmless = /^(static|relative|absolute|inherit|initial|unset)$/i;
            var scrolling = /^(scroll|local)(\\s*,\\s*(scroll|local))*$/i;

            function tame(style) {
              if (!style) { return; }
              var position = style.getPropertyValue('position');
              if (position && !harmless.test(position.trim())) {
                style.setProperty('position', 'static', style.getPropertyPriority('position'));
              }
              var attachment = style.getPropertyValue('background-attachment');
              if (attachment && !scrolling.test(attachment.trim())) {
                style.setProperty('background-attachment', 'scroll', style.getPropertyPriority('background-attachment'));
              }
            }

            function tameRules(rules) {
              for (var i = 0; i < rules.length; i++) {
                var rule = rules[i];
                if (rule.style) { tame(rule.style); }
                if (rule.cssRules) { tameRules(rule.cssRules); }
                if (rule.styleSheet) { tameRules(rule.styleSheet.cssRules); }
              }
            }

            function tameAll(own) {
              var i;
              var popovers = document.querySelectorAll('[popover]');
              for (i = 0; i < popovers.length; i++) { popovers[i].removeAttribute('popover'); }
              var sheets = document.styleSheets;
              for (i = 0; i < sheets.length; i++) {
                if (sheets[i] === own) { continue; }
                try { tameRules(sheets[i].cssRules); } catch (error) { sheets[i].disabled = true; }
              }
              var styled = document.querySelectorAll('[style]');
              for (i = 0; i < styled.length; i++) { tame(styled[i].style); }
              var all = document.querySelectorAll('*');
              for (i = 0; i < all.length; i++) {
                var position = getComputedStyle(all[i]).position;
                if (position === 'fixed' || position === 'sticky' || position === '-webkit-sticky') {
                  all[i].style.setProperty('position', 'static', 'important');
                }
              }
            }

            function anchorOf(node) {
              while (node && node.nodeType === 1) {
                if ((node.localName === 'a' || node.localName === 'area') && hrefOf(node)) { return node; }
                node = node.parentNode;
              }
              return null;
            }

            function hrefOf(anchor) {
              var value = anchor.href;
              if (value && typeof value === 'object') {
                try { value = new URL(value.baseVal, document.baseURI).href; } catch (error) { return null; }
              }
              return typeof value === 'string' && value ? value : null;
            }

            // What colour a computed value names: red, green, blue (0 to 255) and how solid it
            // is. The engine spells most colours "rgb(1, 2, 3)" or "rgba(1, 2, 3, 0.5)"; any
            // other spelling (color(display-p3 …), oklch(…), lab(…)) is painted once and read
            // back. null for what is no colour.
            var painter = null;
            function colourOf(text) {
              if (typeof text !== 'string' || !text) { return null; }
              if (text === 'transparent') { return [0, 0, 0, 0]; }
              if (text.indexOf('rgb') === 0) {
                var open = text.indexOf('(');
                var close = text.lastIndexOf(')');
                if (open < 0 || close < open) { return null; }
                var parts = text.substring(open + 1, close).split(/[\\s,\\/]+/).filter(function (part) { return part; });
                if (parts.length < 3) { return null; }
                var numbers = [];
                for (var i = 0; i < parts.length; i++) {
                  numbers.push(parts[i].charAt(parts[i].length - 1) === '%' && i === 3 ? parseFloat(parts[i]) / 100 : parseFloat(parts[i]));
                }
                if (isNaN(numbers[0]) || isNaN(numbers[1]) || isNaN(numbers[2])) { return null; }
                return [numbers[0], numbers[1], numbers[2], numbers.length > 3 && !isNaN(numbers[3]) ? numbers[3] : 1];
              }
              try {
                if (!painter) {
                  var canvas = document.createElement('canvas');
                  canvas.width = 1;
                  canvas.height = 1;
                  painter = canvas.getContext('2d', { willReadFrequently: true });
                }
                if (!painter) { return null; }
                painter.fillStyle = '#000000';
                painter.fillStyle = text;
                var first = painter.fillStyle;
                painter.fillStyle = '#ffffff';
                painter.fillStyle = text;
                if (painter.fillStyle !== first) { return null; }
                painter.clearRect(0, 0, 1, 1);
                painter.fillRect(0, 0, 1, 1);
                var dot = painter.getImageData(0, 0, 1, 1).data;
                return [dot[0], dot[1], dot[2], dot[3] / 255];
              } catch (error) {
                return null;
              }
            }

            // The colour of the page where nothing is painted on it: white, or the dark of a
            // page that follows the dark appearance. Worked out once for each question the app
            // asks: the probe it takes changes the page.
            var page = null;
            function pageColour() {
              if (page) { return page; }
              var probe = document.createElement('x-mailbar-probe');
              probe.style.cssText = 'display:none !important;color:Canvas !important';
              var colour = null;
              try {
                document.documentElement.appendChild(probe);
                colour = colourOf(getComputedStyle(probe).color);
              } finally {
                if (probe.parentNode) { probe.parentNode.removeChild(probe); }
              }
              page = colour || [255, 255, 255, 1];
              return page;
            }

            // What lies behind an element's words: the colour it paints itself, laid over what
            // lay behind its parent where it lets that show through. null where a picture, or a
            // shadow painted inside the box, lies behind them: pictures may be switched off, and
            // what either shows is not known here.
            function groundOf(style, inherited, element) {
              if (style.boxShadow && style.boxShadow.indexOf('inset') >= 0) { return null; }
              var ground = laidOver(colourOf(style.backgroundColor), inherited);
              var image = style.backgroundImage;
              if (!image || image === 'none') { return ground; }
              // Layer by layer, from the one painted first (the last listed). A gradient of one
              // colour that covers the box is that colour. One that covers little of it (a line
              // under the words, a dot) or nothing lies behind the words hardly or not at all.
              // Colours that change, a picture, or a layer over a good part of the box that
              // changes the colour there: what shows behind the words is not known here.
              var layers = layersOf(image);
              for (var i = layers.length - 1; i >= 0; i--) {
                if (layers[i] === 'none') { continue; }
                var stops = coloursIn(layers[i], style);
                if (!stops) { return null; }
                var share = coverOf(style, i, element);
                if (share < 0.25) { continue; }
                for (var s = 1; s < stops.length; s++) {
                  if (Math.abs(stops[s][3] - stops[0][3]) > 0.1 || !sameColour(stops[s], stops[0])) { return null; }
                }
                var over = laidOver(stops[0], ground);
                if (share < 0.99 && (!over || !ground || !sameColour(over, ground))) { return null; }
                ground = over;
              }
              return ground;
            }

            // The layers of a list of backgrounds (a comma inside brackets belongs to one).
            function layersOf(value) {
              var layers = [];
              var depth = 0, start = 0;
              for (var i = 0; i < value.length; i++) {
                var c = value.charAt(i);
                if (c === '(') { depth++; } else if (c === ')') { depth--; } else if (c === ',' && depth === 0) {
                  layers.push(value.substring(start, i).trim());
                  start = i + 1;
                }
              }
              layers.push(value.substring(start).trim());
              return layers;
            }

            // How much of an element's box its background layer `index` covers, from 0 to 1, by
            // the size it is given, where it is placed and whether it repeats: a gradient has no
            // size of its own and fills what it is given, and a layer that repeats fills the box
            // along that side. One half where that depends on a size or a place not known here.
            // The same for a layer of its mask (`mask`).
            function coverOf(style, index, element, mask) {
              var sizes = layersOf((mask ? style.webkitMaskSize || style.maskSize : style.backgroundSize) || 'auto');
              var repeats = layersOf((mask ? style.webkitMaskRepeat || style.maskRepeat : style.backgroundRepeat) || 'repeat');
              var size = sizes[index % sizes.length] || 'auto';
              var repeat = (repeats[index % repeats.length] || 'repeat').split(/\\s+/);
              if (repeat[0] === 'repeat-x') { repeat = ['repeat', 'no-repeat']; }
              else if (repeat[0] === 'repeat-y') { repeat = ['no-repeat', 'repeat']; }
              else if (repeat.length < 2) { repeat = [repeat[0], repeat[0]]; }
              var sides = size === 'cover' || size === 'contain' ? ['auto', 'auto'] : partsOf(size);
              if (sides.length < 2) { sides.push('auto'); }
              var places = mask ? [style.webkitMaskPositionX || style.maskPositionX, style.webkitMaskPositionY || style.maskPositionY]
                : [style.backgroundPositionX, style.backgroundPositionY];
              var box = null;
              var share = 1;
              for (var axis = 0; axis < 2; axis++) {
                var side = sides[axis];
                var known = side === 'auto' || /^-?[0-9.]+(px|%)$/.test(side);
                var amount = parseFloat(side);
                // A layer given no size paints nothing, however often it repeats.
                if (known && side !== 'auto' && amount <= 0) { return 0; }
                if (repeat[axis] !== 'no-repeat') { continue; }
                if (!known) { share *= 0.5; continue; }
                if (!box && element) { box = element.getBoundingClientRect(); }
                var whole = box ? (axis === 0 ? box.width : box.height) : 0;
                if (!(whole > 0)) {
                  // No box to measure it against: the share of it the size gives.
                  if (side !== 'auto') { share *= side.indexOf('%') > 0 ? Math.min(1, amount / 100) : (amount <= 2 ? 0.01 : 0.5); }
                  continue;
                }
                var length = side === 'auto' ? whole : side.indexOf('%') > 0 ? whole * amount / 100 : amount;
                var at = placeOf(layersOf(places[axis] || '0%'), index, whole - length);
                if (at === null) { share *= 0.5; continue; }
                share *= Math.max(0, Math.min(at + length, whole) - Math.max(at, 0)) / whole;
              }
              return share;
            }

            // The parts of a value parted by spaces (a space inside brackets belongs to one).
            function partsOf(value) {
              var parts = [];
              var depth = 0, start = 0;
              for (var i = 0; i <= value.length; i++) {
                var c = i < value.length ? value.charAt(i) : ' ';
                if (c === '(') { depth++; } else if (c === ')') { depth--; } else if (depth === 0 && /\\s/.test(c)) {
                  if (i > start) { parts.push(value.substring(start, i)); }
                  start = i + 1;
                }
              }
              return parts.length ? parts : ['auto'];
            }

            // Where a layer lies along one side of its box: how far from the start, given the
            // room left beside it. null when that is not known here.
            function placeOf(list, index, room) {
              var place = String(list[index % list.length] || '0%').trim();
              if (/^-?[0-9.]+px$/.test(place)) { return parseFloat(place); }
              if (/^-?[0-9.]+%$/.test(place)) { return room * parseFloat(place) / 100; }
              if (place === 'left' || place === 'top') { return 0; }
              if (place === 'center') { return room / 2; }
              if (place === 'right' || place === 'bottom') { return room; }
              return null;
            }

            // `colour` laid over `below`: what shows of the two. null when some of `below` shows
            // through and that is not known.
            function laidOver(colour, below) {
              if (!colour || colour[3] < 0.05) { return below; }
              if (colour[3] > 0.95) { return [colour[0], colour[1], colour[2], 1]; }
              if (!below) { return null; }
              var a = colour[3];
              return [colour[0] * a + below[0] * (1 - a), colour[1] * a + below[1] * (1 - a), colour[2] * a + below[2] * (1 - a), 1];
            }

            function sameColour(one, other) {
              return Math.abs(one[0] - other[0]) + Math.abs(one[1] - other[1]) + Math.abs(one[2] - other[2]) < 24;
            }

            // The colours a gradient, or a list of them, is painted with, whatever their
            // spelling; null when it holds anything else that paints (a picture) or a colour
            // that cannot be read.
            function coloursIn(value, style) {
              if (!value || value === 'none' || !/gradient\\(/.test(value)) { return null; }
              if (/url\\(|image|cross-fade|element\\(|paint\\(|color-mix|var\\(|env\\(/i.test(value)) { return null; }
              var tokens = value.match(/(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch|color)\\([^()]*\\)|transparent|currentcolor|#[0-9a-fA-F]{3,8}\\b/gi);
              if (!tokens) { return null; }
              var colours = [];
              for (var i = 0; i < tokens.length; i++) {
                var colour = /^currentcolor$/i.test(tokens[i]) ? colourOf(style.color) : colourOf(tokens[i]);
                if (!colour) { return null; }
                colours.push(colour);
              }
              return colours;
            }

            // True when an element's words are painted with its background (gradient
            // lettering): that background is then in the words, not behind them.
            function paintsText(style) {
              return style.webkitBackgroundClip === 'text' || style.backgroundClip === 'text';
            }

            // The filters that change the colours an element and what it holds are drawn in:
            // [name, amount] in the order they act. null when one changes them in a way not
            // worked out here (sepia, hue-rotate, saturate, a filter of the page's own).
            function colourFiltersOf(style) {
              var filter = style.filter || style.webkitFilter || '';
              if (!filter || filter === 'none') { return []; }
              filter = filter.replace(/drop-shadow\\((?:[^()]|\\([^()]*\\))*\\)/g, ' ');
              var found = [];
              var pattern = /([a-z-]+)\\(([^()]*)\\)/g;
              var part;
              while ((part = pattern.exec(filter))) {
                var name = part[1];
                if (name === 'opacity' || name === 'blur') { continue; }
                if (name !== 'brightness' && name !== 'contrast' && name !== 'invert' && name !== 'grayscale') { return null; }
                var amount = parseFloat(part[2]);
                if (isNaN(amount)) { amount = 1; }
                if (part[2].indexOf('%') >= 0) { amount /= 100; }
                found.push([name, amount]);
              }
              if (/url\\(/.test(filter)) { return null; }
              return found;
            }

            // A colour as `filters` draw it (CSS's formulas for each).
            function filtered(colour, filters) {
              if (!colour || !filters || !filters.length) { return colour; }
              function clamp(value) { return Math.min(1, Math.max(0, value)); }
              var c = [colour[0] / 255, colour[1] / 255, colour[2] / 255];
              for (var i = 0; i < filters.length; i++) {
                var name = filters[i][0], a = filters[i][1];
                if (name === 'brightness') {
                  c = [c[0] * a, c[1] * a, c[2] * a];
                } else if (name === 'contrast') {
                  c = [(c[0] - 0.5) * a + 0.5, (c[1] - 0.5) * a + 0.5, (c[2] - 0.5) * a + 0.5];
                } else if (name === 'invert') {
                  a = clamp(a);
                  c = [c[0] + a * (1 - 2 * c[0]), c[1] + a * (1 - 2 * c[1]), c[2] + a * (1 - 2 * c[2])];
                } else if (name === 'grayscale') {
                  var k = 1 - clamp(a);
                  c = [(0.2126 + 0.7874 * k) * c[0] + (0.7152 - 0.7152 * k) * c[1] + (0.0722 - 0.0722 * k) * c[2],
                       (0.2126 - 0.2126 * k) * c[0] + (0.7152 + 0.2848 * k) * c[1] + (0.0722 - 0.0722 * k) * c[2],
                       (0.2126 - 0.2126 * k) * c[0] + (0.7152 - 0.7152 * k) * c[1] + (0.0722 + 0.9278 * k) * c[2]];
                }
                c = [clamp(c[0]), clamp(c[1]), clamp(c[2])];
              }
              return [c[0] * 255, c[1] * 255, c[2] * 255, colour[3]];
            }

            // Where an element starts out: what lies behind it, the filters it is drawn
            // through, and whether that ground was itself painted through one of them.
            function startOf(element) {
              var chain = [];
              for (var node = element.parentNode; node && node.nodeType === 1; node = node.parentNode) { chain.push(node); }
              var start = { ground: pageColour(), filters: [], underFilter: false, clip: null, placedClip: null, fixedClip: null, blend: null };
              for (var i = chain.length - 1; i >= 0; i--) { start = stepInto(getComputedStyle(chain[i]), start, chain[i]); }
              return start;
            }

            // What an element passes on to what it holds (see startOf): what lies behind it,
            // the filters it is drawn through, the part of the screen it can be seen in (see
            // clipsOf) and how it is blended into what lies behind it.
            function stepInto(style, outer, element) {
              var own = colourFiltersOf(style);
              var filters = own === null || outer.filters === null ? null : own.concat(outer.filters);
              var ground;
              if (!paintsText(style)) {
                ground = groundOf(style, outer.ground, element);
              } else {
                ground = style.boxShadow && style.boxShadow.indexOf('inset') >= 0 ? null : outer.ground;
              }
              var paints = ground !== outer.ground;
              var clips = clipsOf(style, outer, element);
              return { ground: ground, filters: filters, underFilter: outer.underFilter || (paints && filters !== null && filters.length > 0),
                clip: clips.clip, placedClip: clips.placedClip, fixedClip: clips.fixedClip,
                blend: style.mixBlendMode && style.mixBlendMode !== 'normal' ? style.mixBlendMode : outer.blend || null };
            }

            // The part of the screen what an element holds can be seen in: nothing that lies
            // outside an element whose overflow is hidden or clipped, or whose paint is
            // contained, is drawn (what overflows one that scrolls can be scrolled to). A box
            // placed on its own is cut only by those that hold the box it is placed in
            // (absolutely: the nearest one placed, transformed or contained; `fixed`: the nearest
            // one transformed or contained), and they pass on what they cut to boxes placed in
            // them. null where nothing is cut.
            function clipsOf(style, outer, element) {
              var clip = (style.position === 'absolute' ? outer.placedClip : style.position === 'fixed' ? outer.fixedClip : outer.clip) || null;
              var contained = /paint|strict|content/.test(style.contain || '');
              var across = contained || /^(hidden|clip)$/.test(style.overflowX), down = contained || /^(hidden|clip)$/.test(style.overflowY);
              if (element && (across || down) && style.display !== 'inline' && style.display !== 'contents'
                  && element !== document.documentElement && element !== document.body) {
                var box = element.getBoundingClientRect();
                var inside = {
                  left: across ? box.left + (parseFloat(style.borderLeftWidth) || 0) : -Infinity,
                  right: across ? box.right - (parseFloat(style.borderRightWidth) || 0) : Infinity,
                  top: down ? box.top + (parseFloat(style.borderTopWidth) || 0) : -Infinity,
                  bottom: down ? box.bottom - (parseFloat(style.borderBottomWidth) || 0) : Infinity
                };
                clip = !clip ? inside : { left: Math.max(clip.left, inside.left), right: Math.min(clip.right, inside.right),
                  top: Math.max(clip.top, inside.top), bottom: Math.min(clip.bottom, inside.bottom) };
              }
              var holds = (style.transform && style.transform !== 'none') || (style.filter && style.filter !== 'none')
                || (style.perspective && style.perspective !== 'none') || (style.translate && style.translate !== 'none')
                || (style.rotate && style.rotate !== 'none') || (style.scale && style.scale !== 'none')
                || /paint|layout|strict|content/.test(style.contain || '');
              return { clip: clip, placedClip: holds || style.position !== 'static' ? clip : outer.placedClip || null,
                fixedClip: holds ? clip : outer.fixedClip || null };
            }

            // As much of a box as lies inside `clip` (all of it where nothing is cut); null when
            // none of it does.
            function within(rect, clip) {
              if (!clip) { return rect; }
              var cut = { left: Math.max(rect.left, clip.left), right: Math.min(rect.right, clip.right),
                top: Math.max(rect.top, clip.top), bottom: Math.min(rect.bottom, clip.bottom) };
              return cut.right - cut.left > 1 && cut.bottom - cut.top > 1 ? cut : null;
            }

            // How solid an element is drawn over what is behind it: its opacity, and the
            // opacity() of its filter.
            function solidityOf(style) {
              var factor = parseFloat(style.opacity);
              if (isNaN(factor)) { factor = 1; }
              var filter = style.filter || style.webkitFilter || '';
              var pattern = /opacity\\(\\s*([0-9.]+)(%?)\\s*\\)/g;
              var found;
              while ((found = pattern.exec(filter))) {
                var value = parseFloat(found[1]);
                if (!isNaN(value)) { factor *= found[2] ? value / 100 : value; }
              }
              return factor;
            }

            // How much an element's own transform, scale and zoom shrink what it holds: 1 when
            // they do not, 0.01 for scale(0.01).
            function shrinkOf(style) {
              var factor = 1;
              var transform = style.transform;
              if (transform && transform !== 'none') {
                var m = transform.substring(transform.indexOf('(') + 1, transform.lastIndexOf(')')).split(',').map(parseFloat);
                if (transform.indexOf('matrix3d(') === 0 && m.length === 16) {
                  factor *= Math.sqrt(Math.abs(m[0] * m[5] - m[1] * m[4]));
                } else if (transform.indexOf('matrix(') === 0 && m.length === 6) {
                  factor *= Math.sqrt(Math.abs(m[0] * m[3] - m[1] * m[2]));
                }
              }
              var scale = style.scale;
              if (scale && scale !== 'none') {
                var s = scale.trim().split(/\\s+/).map(parseFloat);
                if (!isNaN(s[0])) { factor *= Math.sqrt(Math.abs(s[0] * (s.length > 1 && !isNaN(s[1]) ? s[1] : s[0]))); }
              }
              var zoom = parseFloat(style.zoom);
              if (zoom > 0) { factor *= zoom; }
              return isNaN(factor) ? 1 : factor;
            }

            // True when the words an element holds itself are drawn so that nobody reads
            // them: too small, without ink, pushed out of their line, in the colour of what
            // lies behind them or blended into it.
            function ownTextUnreadable(style, place, solidity, scale) {
              if (parseFloat(style.fontSize) * scale < 5) { return true; }
              if (parseFloat(style.textIndent) < -500) { return true; }
              // Words blended into a ground they cannot change (lightened into white, darkened
              // into black) leave it as it is.
              var blend = place.blend, under = place.ground;
              if (blend && under && ((/^(screen|lighten|color-dodge|plus-lighter)$/.test(blend) && under[0] >= 250 && under[1] >= 250 && under[2] >= 250)
                  || (/^(multiply|darken|color-burn)$/.test(blend) && under[0] <= 5 && under[1] <= 5 && under[2] <= 5))) { return true; }
              var ink = colourOf(style.webkitTextFillColor) || colourOf(style.color);
              if (!ink || inkShows(ink, place, solidity)) { return false; }
              // Outlined letters show where their outline does, and letters with a sharp
              // shadow where the shadow does.
              if (parseFloat(style.webkitTextStrokeWidth) >= 0.5) {
                var outline = colourOf(style.webkitTextStrokeColor);
                if (!outline || inkShows(outline, place, solidity)) { return false; }
              }
              if (shadowShows(style, place, solidity)) { return false; }
              // Words painted with their background (gradient lettering) show where one of its
              // colours does; painted with a picture, that is not known here. A layer given no
              // size paints no letter.
              if (!paintsText(style)) { return true; }
              var paints = [];
              if (style.backgroundImage && style.backgroundImage !== 'none') {
                var layers = layersOf(style.backgroundImage);
                for (var l = 0; l < layers.length; l++) {
                  if (layers[l] === 'none') { continue; }
                  var colours = coloursIn(layers[l], style);
                  if (!colours) { return false; }
                  if (coverOf(style, l, null) > 0) { paints = paints.concat(colours); }
                }
              }
              var fill = colourOf(style.backgroundColor);
              if (fill) { paints.push(fill); }
              for (var i = 0; i < paints.length; i++) {
                if (inkShows(paints[i], place, solidity)) { return false; }
              }
              return true;
            }

            // The shadows of an element's words: where each is thrown, how far it is blurred,
            // its colour.
            function shadowsOf(style) {
              var shadow = style.textShadow;
              if (!shadow || shadow === 'none') { return []; }
              var list = shadow.split(/,(?![^(]*\\))/);
              var found = [];
              for (var i = 0; i < list.length; i++) {
                var named = list[i].match(/(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch|color)\\([^()]*\\)|#[0-9a-fA-F]{3,8}\\b|transparent|currentcolor/i);
                var shade = named && !/^currentcolor$/i.test(named[0]) ? colourOf(named[0]) : colourOf(style.color);
                var lengths = (named ? list[i].replace(named[0], ' ') : list[i]).match(/-?[0-9.]+px/g) || [];
                found.push({ x: lengths.length > 0 ? parseFloat(lengths[0]) : 0, y: lengths.length > 1 ? parseFloat(lengths[1]) : 0,
                  blur: lengths.length > 2 ? parseFloat(lengths[2]) : 0, shade: shade });
              }
              return found;
            }

            // True when an element's words are drawn with no ink at all.
            function inkless(style) {
              var ink = colourOf(style.webkitTextFillColor) || colourOf(style.color);
              return !!ink && ink[3] < 0.004;
            }

            // True when one of the shadows of an element's words is sharp enough to draw them,
            // lies on or near them, and shows where it is drawn. A shadow thrown far away (out
            // of the message) draws none of them where they are read. A strong glow that lies
            // right round the words (no offset to speak of) draws them too, even a soft one.
            // Words drawn with no ink at all throw sharp shadows only: the engine blurs none.
            function shadowShows(style, place, solidity) {
              var shadows = shadowsOf(style);
              var size = parseFloat(style.fontSize) || 16;
              var reach = Math.max(size, 40);
              var clear = shadows.length > 0 && inkless(style);
              for (var i = 0; i < shadows.length; i++) {
                var x = shadows[i].x, y = shadows[i].y, blur = shadows[i].blur, shade = shadows[i].shade;
                if (Math.abs(x) > reach + blur || Math.abs(y) > reach + blur) { continue; }
                if (clear && blur > 0) { continue; }
                var glow = Math.abs(x) <= 2 && Math.abs(y) <= 2 && blur <= Math.max(12, size * 0.75) && !!shade && shade[3] >= 0.6;
                if (shade && (blur <= 6 || glow) && inkShows(shade, place, solidity)) { return true; }
              }
              return false;
            }

            // True when ink of this colour shows where it is drawn (see startOf); when that
            // is not known, it may.
            function inkShows(ink, place, solidity) {
              var a = ink[3] * solidity;
              if (a < 0.1) { return false; }
              var ground = place.ground;
              if (!ground) { return true; }
              // Filters the app cannot follow are left out, as if they changed no colour.
              var filters = place.filters || [];
              function over(colour, below) {
                return [colour[0] * a + below[0] * (1 - a), colour[1] * a + below[1] * (1 - a), colour[2] * a + below[2] * (1 - a), 1];
              }
              // Over a ground painted outside the filters, only the words go through them;
              // over one painted inside, both do.
              if (place.underFilter) { return !sameColour(filtered(over(ink, ground), filters), filtered(ground, filters)); }
              return !sameColour(over(filtered(ink, filters), ground), ground);
            }

            function lengthOf(side, size) {
              return side.indexOf('%') > 0 ? parseFloat(side) * size / 100 : parseFloat(side);
            }

            // True when the box is cut down to nothing: clip-path inset() whose sides meet (or
            // leave less than a point), a circle or an ellipse of no size, a polygon whose corners
            // all lie on one line or beyond one side of the box, a path whose corners all lie on
            // one line (or that only moves), a clip path of the message that holds nothing, a clip
            // rectangle with no inside.
            function cutToNothing(style, box) {
              var path = style.clipPath;
              if (path && path !== 'none') {
                var inset = /^inset\\(([^)]*)\\)/.exec(path);
                if (inset) {
                  var sides = inset[1].split(/\\sround\\s/)[0].trim().split(/\\s+/);
                  var top = sides[0], right = sides[1] || top, bottom = sides[2] || top, left = sides[3] || right;
                  if (lengthOf(top, box.height) + lengthOf(bottom, box.height) > box.height - 1
                      || lengthOf(left, box.width) + lengthOf(right, box.width) > box.width - 1) { return true; }
                } else if (/^(circle|ellipse)\\(\\s*0(px|%)?[\\s)]/.test(path)) {
                  return true;
                } else if (/^polygon\\(/.test(path)) {
                  if (flatPolygon(path, box)) { return true; }
                } else if (/^path\\(/.test(path)) {
                  if (flatPath(path)) { return true; }
                } else if (/^url\\(/.test(path)) {
                  if (emptyReference(path, 'clipPath')) { return true; }
                }
              }
              var clip = style.clip;
              if (clip && clip.indexOf('rect(') === 0 && (style.position === 'absolute' || style.position === 'fixed')) {
                var edges = clip.substring(5, clip.lastIndexOf(')')).split(/[\\s,]+/).map(parseFloat);
                if (edges.length === 4 && (edges[1] <= edges[3] || edges[2] <= edges[0])) { return true; }
              }
              return false;
            }

            // True when the corners of a clip-path polygon() all lie on one line (or on one
            // point), or beyond one side of the box: it has no inside there. false when they
            // cannot be read here.
            function flatPolygon(path, box) {
              var inner = path.substring(path.indexOf('(') + 1, path.lastIndexOf(')'));
              var points = [];
              var pairs = inner.split(',');
              for (var i = 0; i < pairs.length; i++) {
                var pair = pairs[i].trim();
                if (/^(nonzero|evenodd)$/.test(pair)) { continue; }
                var sides = pair.split(/\\s+/);
                if (sides.length !== 2 || !/^-?[0-9.]+(px|%)?$/.test(sides[0]) || !/^-?[0-9.]+(px|%)?$/.test(sides[1])) { return false; }
                points.push([lengthOf(sides[0], box.width), lengthOf(sides[1], box.height)]);
              }
              return points.length > 0 && (flatPoints(points) || outside(points, box));
            }

            // True when all the corners of a shape lie beyond one side of the box: it cuts all of
            // the box away.
            function outside(points, box) {
              var xs = points.map(function (point) { return point[0]; }), ys = points.map(function (point) { return point[1]; });
              return Math.max.apply(null, xs) <= 0 || Math.min.apply(null, xs) >= box.width
                || Math.max.apply(null, ys) <= 0 || Math.min.apply(null, ys) >= box.height;
            }

            // True when a style refers to an element of the message (url(#name)) of that kind
            // that holds nothing: an empty clip path or mask lets nothing through.
            function emptyReference(value, kind) {
              var name = /url\\(\\s*["']?[^"')#]*#([^"')\\s]+)["']?\\s*\\)/.exec(value || '');
              var target = name ? document.getElementById(name[1]) : null;
              return !!target && target.localName === kind && !target.firstElementChild;
            }

            // True when a filter of the message (url(#name)) draws nothing: it has no steps, or
            // its last one floods the box with no colour.
            function filteredAway(value) {
              var name = /url\\(\\s*["']?[^"')#]*#([^"')\\s]+)["']?\\s*\\)/.exec(value || '');
              var target = name ? document.getElementById(name[1]) : null;
              if (!target || target.localName !== 'filter') { return false; }
              var last = target.lastElementChild;
              if (!last) { return true; }
              if (last.localName !== 'feFlood') { return false; }
              var opacity = parseFloat(getComputedStyle(last).floodOpacity);
              if (isNaN(opacity)) { opacity = parseFloat(last.getAttribute('flood-opacity')); }
              return !isNaN(opacity) && opacity <= 0.01;
            }

            // True when points all lie on one line, or on one point.
            function flatPoints(points) {
              if (!points.length) { return true; }
              var far = points[0], reach = 0;
              for (var p = 1; p < points.length; p++) {
                var distance = Math.hypot(points[p][0] - points[0][0], points[p][1] - points[0][1]);
                if (distance > reach) { reach = distance; far = points[p]; }
              }
              if (reach < 1) { return true; }
              for (var q = 1; q < points.length; q++) {
                var across = (far[0] - points[0][0]) * (points[q][1] - points[0][1]) - (far[1] - points[0][1]) * (points[q][0] - points[0][0]);
                if (Math.abs(across) / reach >= 1) { return false; }
              }
              return true;
            }

            // True when a clip-path path() has no inside: each of its parts only moves, or all
            // its corners lie on one line. false when it cannot be read here (it has curves).
            function flatPath(path) {
              var data = /^path\\(\\s*(?:(?:nonzero|evenodd)\\s*,\\s*)?["']([^"']*)["']\\s*\\)$/.exec(path);
              if (!data) { return false; }
              var tokens = data[1].match(/[A-Za-z]|[-+]?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+)(?:[eE][-+]?[0-9]+)?/g) || [];
              var part = [], x = 0, y = 0, startX = 0, startY = 0, command = '';
              for (var i = 0; i < tokens.length;) {
                if (/^[A-Za-z]$/.test(tokens[i])) {
                  command = tokens[i++];
                  if (command === 'Z' || command === 'z') { x = startX; y = startY; continue; }
                }
                if (!/^[MmLlHhVv]$/.test(command)) { return false; }
                var relative = command !== command.toUpperCase();
                var kind = command.toUpperCase();
                if (kind === 'H' || kind === 'V') {
                  var to = parseFloat(tokens[i++]);
                  if (isNaN(to)) { return false; }
                  if (kind === 'H') { x = relative ? x + to : to; } else { y = relative ? y + to : to; }
                } else {
                  var a = parseFloat(tokens[i++]), b = parseFloat(tokens[i++]);
                  if (isNaN(a) || isNaN(b)) { return false; }
                  x = relative ? x + a : a;
                  y = relative ? y + b : b;
                }
                if (kind === 'M') {
                  // A new part: the one before has no inside unless its corners spread out.
                  if (!flatPoints(part)) { return false; }
                  part = [];
                  startX = x;
                  startY = y;
                  command = relative ? 'l' : 'L';
                }
                part.push([x, y]);
              }
              return flatPoints(part);
            }

            // True when a mask lets nothing through: layers that cover none of the box (given
            // no size, or placed outside it), gradients of see-through colours only (or of dark
            // ones, read by their brightness), a mask of the message that holds nothing, or a box
            // image mask of see-through colours.
            function maskedOut(style, element) {
              var frame = style.webkitMaskBoxImageSource || '';
              if (frame && frame !== 'none') {
                var framing = coloursIn(frame, style);
                if (framing && framing.every(function (colour) { return colour[3] < 0.1; })) { return true; }
              }
              var mask = style.webkitMaskImage || style.maskImage;
              if (!mask || mask === 'none') { return false; }
              if (emptyReference(mask, 'mask')) { return true; }
              var layers = layersOf(mask);
              var drawn = 0, covering = 0;
              for (var l = 0; l < layers.length; l++) {
                if (layers[l] === 'none') { continue; }
                drawn++;
                if (coverOf(style, l, element, true) > 0) { covering++; }
              }
              if (drawn > 0 && covering === 0) { return true; }
              if (mask.indexOf('url(') >= 0) { return false; }
              var colours = coloursIn(mask, style);
              if (!colours) { return false; }
              // A mask read by its brightness lets through as much as its colours are light.
              var bright = /luminance/.test((style.maskMode || '') + ' ' + (style.webkitMaskSourceType || ''));
              for (var i = 0; i < colours.length; i++) {
                var through = colours[i][3] * (bright ? (0.2126 * colours[i][0] + 0.7152 * colours[i][1] + 0.0722 * colours[i][2]) / 255 : 1);
                if (through >= 0.1) { return false; }
              }
              return true;
            }

            // True when an element and everything in it is out of sight: see-through, shrunk,
            // blurred or filtered away, masked or cut down to nothing, or moved off the page to
            // where no reader scrolls.
            function outOfSight(element, style, solidity, scale) {
              if (solidity < 0.1 || scale < 0.01) { return true; }
              if (style.display === 'contents') { return false; }
              var blur = /blur\\(\\s*([0-9.]+)px\\s*\\)/.exec(style.filter || style.webkitFilter || '');
              if (blur && parseFloat(blur[1]) >= 4) { return true; }
              if (filteredAway(style.filter || style.webkitFilter || '')) { return true; }
              if (maskedOut(style, element)) { return true; }
              var box = element.getBoundingClientRect();
              if (cutToNothing(style, box)) { return true; }
              if (style.display !== 'inline') {
                var cuts = style.overflowX !== 'visible' || style.overflowY !== 'visible'
                  || (style.clip && style.clip !== 'auto') || (style.clipPath && style.clipPath !== 'none');
                if (cuts && (box.width < 2 || box.height < 2)) { return true; }
              }
              if (box.width <= 0 && box.height <= 0) { return false; }
              var left = box.left + window.scrollX, top = box.top + window.scrollY;
              return left + box.width <= 0 || top + box.height <= 0 || left > 20000 || top > 400000;
            }

            // True when none of a text's words lie inside the part of the screen it can be seen
            // in (see clipsOf).
            var cutRange = null;
            function cutAway(node, clip) {
              if (!clip || !/\\S/.test(node.data)) { return false; }
              if (!cutRange) { cutRange = document.createRange(); }
              cutRange.selectNodeContents(node);
              var rects = cutRange.getClientRects();
              if (!rects.length) { return false; }
              for (var i = 0; i < rects.length; i++) {
                if (within(rects[i], clip)) { return false; }
              }
              return true;
            }

            // What a reader can see of an element, in reading order. The engine's own answer
            // (innerText) leaves out what is not drawn at all; a message can also draw words
            // so that nobody reads them, and have them turn up in the reply that quotes it.
            // Those words are found first, then emptied, the engine is asked, and they are put
            // back, all before anything is drawn again. It knows the common ways of hiding
            // words, not every one there is (words under a box painted over them, for one).
            // The engine leaves out all that a box which cuts off what overflows it holds when
            // the box has no room inside for any, though words in its padding are seen: such a
            // box is opened while the engine is asked, and the words that lie outside it are
            // emptied as the others are.
            function readableText(root) {
              var unread = [];
              var opened = [];
              function shut(element, style) {
                if (style.display === 'inline' || style.display === 'contents') { return false; }
                if (style.overflowX === 'visible' && style.overflowY === 'visible' && !/paint|strict|content/.test(style.contain || '')) { return false; }
                return element.clientWidth - (parseFloat(style.paddingLeft) || 0) - (parseFloat(style.paddingRight) || 0) <= 0
                  || element.clientHeight - (parseFloat(style.paddingTop) || 0) - (parseFloat(style.paddingBottom) || 0) <= 0;
              }
              for (var above = root.parentElement; above; above = above.parentElement) {
                var held = getComputedStyle(above);
                if (held && shut(above, held)) { opened.push(above); }
              }
              function visit(element, hidden, outer, solidity, scale) {
                var style = getComputedStyle(element);
                if (!style || style.display === 'none') { return; }
                var seen = solidity * solidityOf(style);
                var size = scale * shrinkOf(style);
                var all = hidden || outOfSight(element, style, seen, size);
                if (!all && shut(element, style)) { opened.push(element); }
                var inner = stepInto(style, outer, element);
                var own = all || ownTextUnreadable(style, inner, seen, size);
                for (var child = element.firstChild; child; child = child.nextSibling) {
                  if (child.nodeType === 3) {
                    if (child.data && (own || cutAway(child, inner.clip))) { unread.push(child); }
                  } else if (child.nodeType === 1) {
                    visit(child, all, inner, seen, size);
                  }
                }
              }
              var text = null;
              var kept = [];
              var styles = [];
              try {
                visit(root, false, startOf(root), 1, 1);
                for (var i = 0; i < unread.length; i++) { kept.push(unread[i].data); unread[i].data = ''; }
                for (var o = 0; o < opened.length; o++) {
                  styles.push(opened[o].getAttribute('style'));
                  opened[o].style.setProperty('overflow', 'visible', 'important');
                  opened[o].style.setProperty('contain', 'none', 'important');
                }
                text = root.innerText;
              } finally {
                for (var k = 0; k < kept.length; k++) { unread[k].data = kept[k]; }
                for (var s = 0; s < styles.length; s++) {
                  if (styles[s] === null) { opened[s].removeAttribute('style'); } else { opened[s].setAttribute('style', styles[s]); }
                }
              }
              return typeof text === 'string' ? text : null;
            }

            // Words a style sheet draws before or after an element, or as a list item's marker:
            // they are on screen, and no text of the document holds them. Its strings, the
            // attributes it shows, the quotation marks it draws, and what a counter draws in a
            // counter style of the message. `wordsUnknown` is set when it may draw words that
            // cannot be read here.
            var wordsUnknown = false;
            function generatedWords(element, which) {
              var style = getComputedStyle(element, which);
              var content = style ? style.content : '';
              if (!content || content === 'none' || content === 'normal') { return ''; }
              content = withoutPictures(content);
              var words = '';
              var pattern = /"((?:[^"\\\\]|\\\\[\\s\\S])*)"|attr\\(\\s*([^)\\s,]+)[^)]*\\)|(counters?)\\(((?:[^()"]|"(?:[^"\\\\]|\\\\[\\s\\S])*"|\\((?:[^()"]|"(?:[^"\\\\]|\\\\[\\s\\S])*")*\\))*)\\)|(open-quote|close-quote)/g;
              var part;
              while ((part = pattern.exec(content))) {
                if (part[1] !== undefined) { words += unescaped(part[1]); }
                else if (part[2]) { words += element.getAttribute(part[2]) || ''; }
                else if (part[3]) { words += ' ' + counterWords(part[3], part[4]) + ' '; }
                else if (part[5]) { words += quoteWords(style); }
              }
              return words;
            }

            // A value of a style sheet without the pictures in it (url(), image-set(), gradients):
            // they draw no words, and an address in one is not shown. Its strings stay as they
            // are, whatever they hold: they are drawn.
            function withoutPictures(text) {
              return (text || '').replace(/("(?:[^"\\\\]|\\\\[\\s\\S])*"|'(?:[^'\\\\]|\\\\[\\s\\S])*')|(?<![\\w-])(?:-webkit-)?(?:url|image-set|image|cross-fade|element|(?:repeating-)?(?:linear|radial|conic)-gradient)\\((?:[^()"']|"(?:[^"\\\\]|\\\\[\\s\\S])*"|'(?:[^'\\\\]|\\\\[\\s\\S])*'|\\((?:[^()"']|"(?:[^"\\\\]|\\\\[\\s\\S])*"|'(?:[^'\\\\]|\\\\[\\s\\S])*')*\\))*\\)/gi,
                function (match, string) { return string !== undefined ? string : ' '; });
            }

            // A string as a style sheet writes it, with its escapes undone.
            function unescaped(text) {
              return text.replace(/\\\\([0-9a-fA-F]{1,6})\\s?|\\\\([\\s\\S])/g, function (match, hex, character) {
                if (!hex) { return character; }
                var code = parseInt(hex, 16);
                return code > 0 && code <= 0x10FFFF ? String.fromCodePoint(code) : '\\uFFFD';
              });
            }

            // The strings of a value (symbols, quotation marks), run together as they are drawn
            // side by side and also apart, and any bare words in it.
            function unescapedStrings(text) {
              text = withoutPictures(text);
              var strings = [];
              var pattern = /"((?:[^"\\\\]|\\\\[\\s\\S])*)"|'((?:[^'\\\\]|\\\\[\\s\\S])*)'/g;
              var part;
              while ((part = pattern.exec(text || ''))) { strings.push(unescaped(part[1] !== undefined ? part[1] : part[2])); }
              var bare = (text || '').replace(pattern, ' ').replace(/symbols\\(|[()]/g, ' ').trim();
              return strings.join('') + ' ' + strings.join(' ') + (bare ? ' ' + bare : '');
            }

            // The quotation marks an element's own quotes draw (the page's usual ones are no
            // words).
            function quoteWords(style) {
              var quotes = style.quotes || '';
              if (!quotes || quotes === 'auto' || quotes === 'none') { return ''; }
              return unescapedStrings(quotes);
            }

            // What counter() or counters() draws besides a number: the joining string, and the
            // symbols of the counter style it names.
            function counterWords(kind, args) {
              // Its strings: the joining string of counters(), the symbols of a symbols() style.
              var quoted = /"(?:[^"\\\\]|\\\\[\\s\\S])*"|'(?:[^'\\\\]|\\\\[\\s\\S])*'/g;
              var strings = (args.match(quoted) || []).map(function (text) { return unescaped(text.substring(1, text.length - 1)); });
              // The name of the style it draws in, after the counter's own name.
              var names = args.replace(quoted, ' ').replace(/symbols\\([^)]*\\)/gi, ' ').split(',')
                .map(function (name) { return name.trim(); }).filter(function (name) { return name; });
              return strings.join('') + ' ' + strings.join(' ') + ' ' + counterStyleWords(names[1] ? unescaped(names[1]) : 'decimal', 0);
            }

            // The counter styles every page knows: they draw numbers, letters and bullets.
            var predefinedCounters = /^(none|disc|circle|square|disclosure-open|disclosure-closed|decimal|decimal-leading-zero|arabic-indic|armenian|upper-armenian|lower-armenian|bengali|cambodian|khmer|cjk-decimal|devanagari|georgian|gujarati|gurmukhi|hebrew|kannada|lao|malayalam|mongolian|myanmar|oriya|persian|lower-roman|upper-roman|tamil|telugu|thai|tibetan|lower-alpha|lower-latin|upper-alpha|upper-latin|lower-greek|upper-greek|hiragana|hiragana-iroha|katakana|katakana-iroha|cjk-earthly-branch|cjk-heavenly-stem|cjk-ideographic|japanese-informal|japanese-formal|korean-hangul-formal|korean-hanja-informal|korean-hanja-formal|simp-chinese-informal|simp-chinese-formal|trad-chinese-informal|trad-chinese-formal|ethiopic-numeric|binary|octal|lower-hexadecimal|upper-hexadecimal|lower-norwegian|upper-norwegian|asterisks|footnotes|urdu|afar|amharic|amharic-abegede|ethiopic|ethiopic-abegede|ethiopic-halehame[a-z-]*|oromo|sidama|somali|tigre|tigrinya-er|tigrinya-er-abegede|tigrinya-et|tigrinya-et-abegede|hangul|hangul-consonant)$/;

            // The words a counter style draws, when the message defines it (with those of the
            // styles it borrows from): a message may define its own, and give its own symbols
            // to most of those every page knows. Its name is read with its escapes undone. ''
            // for one it does not define (it draws numbers, letters or bullets); one that no
            // page knows either sets `wordsUnknown`.
            function counterStyleWords(name, depth) {
              var key = (name || '').toLowerCase();
              if (!key || /^(none|decimal|disc|circle|square|disclosure-open|disclosure-closed)$/.test(key)) { return ''; }
              var styles = counterStylesOfPage();
              if (styles === null) {
                if (!predefinedCounters.test(key)) { wordsUnknown = true; }
                return '';
              }
              var found = styles[key];
              if (!found) {
                if (!predefinedCounters.test(key)) { wordsUnknown = true; }
                return '';
              }
              if (found.unknown) { wordsUnknown = true; }
              var words = found.words;
              for (var i = 0; depth < 4 && i < found.others.length; i++) { words += ' ' + counterStyleWords(found.others[i], depth + 1); }
              return words;
            }

            // The counter styles the message defines, by name: the words of every rule of one
            // name together, whatever the case it is written in, the layer it is in or the
            // media it is for. Which of them a counter is drawn in is not worked out here, and
            // reading all of them is the safe way round. null when one of its style sheets
            // cannot be read.
            var counterStyles;
            function counterStylesOfPage() {
              if (counterStyles !== undefined) { return counterStyles; }
              var found = Object.create(null);
              function read(rules) {
                for (var i = 0; i < rules.length; i++) {
                  var rule = rules[i];
                  if (rule.type === 11 || typeof rule.symbols === 'string') {
                    var name = String(rule.name || '').toLowerCase();
                    var entry = found[name] || (found[name] = { words: '', others: [], unknown: false });
                    if (typeof rule.symbols !== 'string') { entry.unknown = true; continue; }
                    var extended = /^extends\\s+(\\S+)/.exec(rule.system || '');
                    if (extended) { entry.others.push(extended[1]); }
                    if (rule.fallback) { entry.others.push(rule.fallback); }
                    entry.words += ' ' + unescapedStrings([rule.symbols, rule.additiveSymbols, rule.prefix, rule.suffix, rule.negative, rule.pad].join(' '));
                  } else if (rule.cssRules) {
                    read(rule.cssRules);
                  } else if (rule.styleSheet) {
                    read(rule.styleSheet.cssRules);
                  }
                }
              }
              try {
                for (var s = 0; s < document.styleSheets.length; s++) { read(document.styleSheets[s].cssRules); }
              } catch (error) {
                found = null;
              }
              counterStyles = found;
              return found;
            }

            // Words a list item's marker draws in place of its bullet.
            function markerWords(element) {
              var style = getComputedStyle(element);
              if (!style || style.display.indexOf('list-item') < 0) { return ''; }
              var words = generatedWords(element, '::marker');
              var type = style.listStyleType || '';
              if (/^["']/.test(type) || /^symbols\\(/.test(type)) {
                words += ' ' + unescapedStrings(type);
              } else {
                words += ' ' + counterStyleWords(unescaped(type), 0);
              }
              return words.trim();
            }

            // How many elements the links of one question may hold together: a message with
            // thousands of links to one address must not keep the page busy.
            var elementBudget = Infinity;

            // What a reader sees of a link: its words, and those style sheets draw before and
            // after it and everything in it. null when it holds too much to look through.
            function textOf(anchor) {
              var inside = anchor.querySelectorAll('*');
              if (inside.length > 20000 || inside.length > elementBudget) { return null; }
              elementBudget -= inside.length;
              var text = readableText(anchor);
              if (text === null) { text = anchor.textContent || ''; }
              var parts = [generatedWords(anchor, '::before'), markerWords(anchor), text];
              for (var i = 0; i < inside.length; i++) {
                parts.push(generatedWords(inside[i], '::before'));
                parts.push(generatedWords(inside[i], '::after'));
                parts.push(markerWords(inside[i]));
              }
              parts.push(generatedWords(anchor, '::after'));
              return parts.join(' ').trim();
            }

            // True when a picture is drawn: its alt text is then not on the screen.
            function drawnPicture(picture) {
              return !!picture && picture.complete === true && picture.naturalWidth > 0;
            }

            // The pictures an area of an image map lies on.
            function picturesOf(area) {
              var map = area.parentElement;
              while (map && map.localName !== 'map') { map = map.parentElement; }
              var name = map ? (map.getAttribute('name') || map.id || '') : '';
              if (!name) { return []; }
              var found = [];
              var all = document.querySelectorAll('img[usemap], object[usemap]');
              for (var i = 0; i < all.length; i++) {
                if ((all[i].getAttribute('usemap') || '').replace(/^#/, '') === name) { found.push(all[i]); }
              }
              return found;
            }

            // Every other word a link holds, seen or not: all of its text (not that of style
            // sheets in it, which is never drawn), the alt text of its pictures where that is
            // drawn in their place (pictures are off, or one did not come), and the values of
            // its fields.
            function otherWordsOf(anchor) {
              var parts = [];
              var walker = document.createTreeWalker(anchor, NodeFilter.SHOW_TEXT);
              for (var node = walker.nextNode(); node; node = walker.nextNode()) {
                var parent = node.parentNode ? node.parentNode.localName : '';
                if (parent !== 'style' && parent !== 'script' && parent !== 'title') { parts.push(node.data); }
              }
              if (anchor.localName === 'area') {
                var pictures = picturesOf(anchor);
                var drawn = false;
                for (var p = 0; p < pictures.length; p++) {
                  if (drawnPicture(pictures[p])) { drawn = true; } else { parts.push(pictures[p].getAttribute('alt') || ''); }
                }
                if (!drawn) { parts.push(anchor.getAttribute('alt') || ''); }
              }
              var inside = anchor.querySelectorAll('img, input, textarea');
              for (var i = 0; i < inside.length; i++) {
                var element = inside[i];
                if (element.localName === 'img') {
                  if (!drawnPicture(element)) { parts.push(element.getAttribute('alt') || ''); }
                } else {
                  if (element.localName === 'input') { parts.push(element.getAttribute('alt') || ''); }
                  parts.push(String(element.value || ''), element.getAttribute('placeholder') || '');
                }
              }
              return parts.join(' ');
            }

            // The words drawn on the page, each with where it is drawn: worked out once for each
            // question. Words a style sheet draws come with the boxes they lie in (see
            // pseudoBoxes), and so do a list item's marker, a field's words and the alt text of
            // a picture that is not drawn (see drawnWordsOf); a shadow thrown away from words
            // draws them again where it falls, and a reflection beside the element. Whether a reader can see them is asked only of
            // those that lie on a link (see wordsOver). null when the page holds too much to
            // look through in good time.
            var wordsOnPage;
            function placedWords() {
              if (wordsOnPage !== undefined) { return wordsOnPage; }
              var found = [];
              var range = document.createRange();
              var seen = 0;
              var started = Date.now();
              function visit(element) {
                if (found === null) { return; }
                if (++seen > 150000 || (seen % 256 === 0 && Date.now() - started > 600)) { found = null; return; }
                var style = getComputedStyle(element);
                if (!style || style.display === 'none') { return; }
                var pseudo = ['::before', '::after'];
                for (var p = 0; p < pseudo.length; p++) {
                  var drawn = getComputedStyle(element, pseudo[p]);
                  var content = drawn ? drawn.content : '';
                  if (!content || content === 'none' || content === 'normal' || drawn.display === 'none') { continue; }
                  var words = generatedWords(element, pseudo[p]);
                  if (!/[\\p{L}\\p{N}]/u.test(words) && !/counter|attr|quote/.test(content)) { continue; }
                  found.push({ element: element, words: words, which: pseudo[p], boxes: pseudoBoxes(element, drawn), moved: drawn.position !== 'static' });
                }
                var own = drawnWordsOf(element, style);
                if (own) { found.push(own); }
                // A reflection draws the element's words again beside it.
                var reflect = style.webkitBoxReflect || style.getPropertyValue('-webkit-box-reflect') || '';
                if (reflect && reflect !== 'none' && /\\S/.test(element.textContent || '')) {
                  found.push({ element: element, words: (element.textContent || '').substring(0, 4000), boxes: reflectionOf(element, reflect), moved: true, reflected: true });
                }
                var shows = style.visibility !== 'hidden' && style.visibility !== 'collapse';
                var thrown = !shows ? [] : shadowsOf(style).filter(function (shadow) { return Math.abs(shadow.x) > 2 || Math.abs(shadow.y) > 2; });
                for (var child = element.firstChild; child && found !== null; child = child.nextSibling) {
                  if (child.nodeType === 3) {
                    if (!shows || !/\\S/.test(child.data)) { continue; }
                    range.selectNodeContents(child);
                    var rects = range.getClientRects();
                    for (var r = 0; r < rects.length; r++) {
                      var rect = rects[r];
                      if (!(rect.width > 0 && rect.height > 0)) { continue; }
                      found.push({ node: child, rect: rect });
                      for (var s = 0; s < thrown.length; s++) {
                        var t = thrown[s];
                        found.push({ node: child, shadow: t, rect: { left: rect.left + t.x - t.blur, right: rect.right + t.x + t.blur,
                          top: rect.top + t.y - t.blur, bottom: rect.bottom + t.y + t.blur } });
                      }
                    }
                  } else if (child.nodeType === 1 && !/^(style|script|title|template)$/.test(child.localName)) {
                    visit(child);
                  }
                }
              }
              visit(document.body || document.documentElement);
              wordsOnPage = found;
              return found;
            }

            // Words an element draws that no text of the page holds, with the boxes they lie
            // in: a field's value (or the hint it shows while empty), the choices a list of them
            // shows, the alt text a picture that is not drawn shows in its place, a list item's
            // marker. null for none.
            function drawnWordsOf(element, style) {
              var name = element.localName;
              var words = '';
              if (name === 'input') {
                var type = (element.getAttribute('type') || 'text').toLowerCase();
                if (/^(hidden|checkbox|radio|range|color|file|password)$/.test(type)) { return null; }
                words = type === 'image' ? element.getAttribute('alt') || '' : String(element.value || '') || element.getAttribute('placeholder') || '';
              } else if (name === 'textarea') {
                words = String(element.value || '') || element.getAttribute('placeholder') || '';
              } else if (name === 'select') {
                var options = element.options || [];
                var all = element.multiple || element.size > 1;
                for (var o = 0; o < options.length && o < 200; o++) {
                  if (all || o === element.selectedIndex) { words += ' ' + (options[o].label || options[o].text); }
                }
              } else if (name === 'img') {
                words = drawnPicture(element) ? '' : element.getAttribute('alt') || '';
              }
              if (/[\\p{L}\\p{N}]/u.test(words)) { return { element: element, words: words, boxes: [element.getBoundingClientRect()], moved: true }; }
              if (style.display.indexOf('list-item') < 0) { return null; }
              var marker = markerWords(element);
              if (!/[\\p{L}\\p{N}]/u.test(marker)) { return null; }
              var rects = element.getClientRects();
              if (!rects.length) { return null; }
              var first = rects[0];
              var size = parseFloat(style.fontSize) || 16;
              // A marker outside the item is drawn beside its first line.
              var reach = style.listStylePosition === 'inside' ? 0 : Math.max(2 * size, marker.length * 0.6 * size);
              var rtl = style.direction === 'rtl';
              return { element: element, words: marker, moved: false, boxes: [{ left: rtl ? first.left : first.left - reach,
                right: rtl ? first.right + reach : first.right, top: first.top, bottom: Math.min(first.bottom, first.top + 1.5 * size) }] };
            }

            // The box words placed on their own (absolutely, or `fixed`) in an element are
            // measured from: the nearest element that holds such boxes, or the page. Worked out
            // once for each element of a question.
            var holders = null;
            function holderOf(element, fixed) {
              if (!holders) { holders = { placed: new Map(), fixed: new Map() }; }
              var known = fixed ? holders.fixed : holders.placed;
              var passed = [];
              var origin = null;
              for (var node = element; node && node.nodeType === 1; node = node.parentElement) {
                if (known.has(node)) { origin = known.get(node); break; }
                passed.push(node);
                var style = getComputedStyle(node);
                if (style.transform !== 'none' || style.filter !== 'none' || style.perspective !== 'none'
                    || (style.translate && style.translate !== 'none') || (style.rotate && style.rotate !== 'none')
                    || (style.scale && style.scale !== 'none') || /paint|layout|strict|content/.test(style.contain || '')
                    || (!fixed && style.position !== 'static')) {
                  var corner = node.getBoundingClientRect();
                  origin = { left: corner.left + (parseFloat(style.borderLeftWidth) || 0), top: corner.top + (parseFloat(style.borderTopWidth) || 0) };
                  break;
                }
              }
              if (!origin) { origin = fixed ? { left: 0, top: 0 } : { left: -window.scrollX, top: -window.scrollY }; }
              for (var p = 0; p < passed.length; p++) { known.set(passed[p], origin); }
              return origin;
            }

            // Where words a style sheet draws before or after an element lie: in the element's
            // own boxes, widened by as far as the words are moved out of them; words placed on
            // their own (absolutely) lie in the box their offsets and size give them; a
            // transform moves either. null when that cannot be told (a size not known, a depth
            // seen through a perspective).
            function pseudoBoxes(element, drawn) {
              function px(value) { var number = parseFloat(value); return isNaN(number) ? 0 : number; }
              var boxes = [];
              if (drawn.position === 'absolute' || drawn.position === 'fixed') {
                var left = parseFloat(drawn.left), top = parseFloat(drawn.top);
                var width = parseFloat(drawn.width), height = parseFloat(drawn.height);
                if (isNaN(left) || isNaN(top) || isNaN(width) || isNaN(height)) { return null; }
                var origin = holderOf(element, drawn.position === 'fixed');
                var x = origin.left + left + px(drawn.marginLeft);
                var y = origin.top + top + px(drawn.marginTop);
                var wide = width, high = height;
                if (drawn.boxSizing !== 'border-box') {
                  wide += px(drawn.paddingLeft) + px(drawn.paddingRight) + px(drawn.borderLeftWidth) + px(drawn.borderRightWidth);
                  high += px(drawn.paddingTop) + px(drawn.paddingBottom) + px(drawn.borderTopWidth) + px(drawn.borderBottomWidth);
                }
                boxes.push({ left: x, top: y, right: x + wide, bottom: y + high });
                return transformed(boxes, drawn, element);
              }
              var reach = Math.abs(px(drawn.textIndent));
              var margins = [drawn.marginLeft, drawn.marginRight, drawn.marginTop, drawn.marginBottom];
              for (var m = 0; m < margins.length; m++) { reach = Math.max(reach, -px(margins[m])); }
              if (drawn.position === 'relative' || drawn.position === 'sticky') {
                var offsets = [drawn.left, drawn.right, drawn.top, drawn.bottom];
                for (var o = 0; o < offsets.length; o++) { reach = Math.max(reach, Math.abs(px(offsets[o]))); }
              }
              var rects = element.getClientRects();
              for (var r = 0; r < rects.length; r++) {
                boxes.push({ left: rects[r].left - reach, top: rects[r].top - reach, right: rects[r].right + reach, bottom: rects[r].bottom + reach });
              }
              return transformed(boxes, drawn, element);
            }

            // The transform a box is drawn with, its translate, rotate and scale first, as a
            // matrix (a share of the box measured against `box`): undefined for none, null when
            // it cannot be read here.
            function matrixOf(drawn, box) {
              var parts = [];
              function length(value, whole) { return /%$/.test(value) ? parseFloat(value) * whole / 100 + 'px' : value; }
              if (drawn.translate && drawn.translate !== 'none') {
                var t = drawn.translate.trim().split(/\\s+/);
                parts.push('translate3d(' + length(t[0], box.right - box.left) + ', ' + length(t[1] || '0px', box.bottom - box.top) + ', ' + (t[2] || '0px') + ')');
              }
              if (drawn.rotate && drawn.rotate !== 'none') {
                var r = drawn.rotate.trim().split(/\\s+/);
                if (r.length === 1) { parts.push('rotate(' + r[0] + ')'); }
                else if (r.length === 2 && /^[xyz]$/i.test(r[0])) { parts.push('rotate' + r[0].toUpperCase() + '(' + r[1] + ')'); }
                else if (r.length === 4) { parts.push('rotate3d(' + r.join(', ') + ')'); }
                else { return null; }
              }
              if (drawn.scale && drawn.scale !== 'none') {
                var s = drawn.scale.trim().split(/\\s+/);
                parts.push(s.length === 3 ? 'scale3d(' + s.join(', ') + ')' : 'scale(' + s[0] + ', ' + (s[1] || s[0]) + ')');
              }
              if (drawn.transform && drawn.transform !== 'none') { parts.push(drawn.transform); }
              if (!parts.length) { return undefined; }
              if (typeof DOMMatrix === 'undefined' || typeof DOMPoint === 'undefined') { return null; }
              try { return new DOMMatrix(parts.join(' ')); } catch (error) { return null; }
            }

            // Boxes as a transform draws them: the box round each one's corners, moved, turned
            // and scaled about the transform's origin, seen in depth where the transform gives
            // one. null where that is not known here (a depth seen through the perspective of
            // something that holds them, or corners drawn behind the reader).
            function transformed(boxes, drawn, element) {
              if (!boxes.length) { return boxes; }
              var matrix = matrixOf(drawn, boxes[0]);
              if (matrix === undefined) { return boxes; }
              if (matrix === null) { return null; }
              if (!matrix.is2D) {
                for (var up = element; up && up.nodeType === 1; up = up.parentElement) {
                  var held = getComputedStyle(up);
                  if (held && held.perspective && held.perspective !== 'none') { return null; }
                }
              }
              var origin = (drawn.transformOrigin || '').split(/\\s+/).map(parseFloat);
              var mapped = [];
              for (var b = 0; b < boxes.length; b++) {
                var box = boxes[b];
                var ox = box.left + (origin[0] || 0), oy = box.top + (origin[1] || 0), oz = origin[2] || 0;
                var corners = [[box.left, box.top], [box.right, box.top], [box.left, box.bottom], [box.right, box.bottom]];
                var xs = [], ys = [];
                for (var c = 0; c < corners.length; c++) {
                  var point = matrix.transformPoint(new DOMPoint(corners[c][0] - ox, corners[c][1] - oy, -oz, 1));
                  if (!(point.w > 0.0001)) { return null; }
                  xs.push(ox + point.x / point.w);
                  ys.push(oy + point.y / point.w);
                }
                mapped.push({ left: Math.min.apply(null, xs), right: Math.max.apply(null, xs), top: Math.min.apply(null, ys), bottom: Math.max.apply(null, ys) });
              }
              return mapped;
            }

            // How an element is seen: whether it and all it holds is out of sight (see
            // outOfSight), what lies behind its words and where it is cut (see stepInto), how
            // solid and how large it is drawn. Worked out down from the page, once for each
            // element of a question (`memo`). gone: it is not drawn at all.
            function sightOf(element, memo) {
              var passed = [];
              var node = element;
              while (node && node.nodeType === 1 && !memo.has(node)) { passed.push(node); node = node.parentNode; }
              var sight = node && node.nodeType === 1 ? memo.get(node)
                : { gone: false, hidden: false, place: { ground: pageColour(), filters: [], underFilter: false, clip: null, placedClip: null, fixedClip: null, blend: null },
                  solidity: 1, scale: 1, style: null };
              for (var i = passed.length - 1; i >= 0; i--) {
                var style = sight.gone ? null : getComputedStyle(passed[i]);
                if (!style || style.display === 'none') {
                  sight = { gone: true };
                } else {
                  var solidity = sight.solidity * solidityOf(style);
                  var scale = sight.scale * shrinkOf(style);
                  sight = { gone: false, hidden: sight.hidden || outOfSight(passed[i], style, solidity, scale),
                    place: stepInto(style, sight.place, passed[i]), solidity: solidity, scale: scale, style: style };
                }
                memo.set(passed[i], sight);
              }
              return sight;
            }

            // True when a shadow thrown away from words draws them where it falls: sharp, and
            // of a colour that shows (words with no ink at all throw sharp shadows only).
            function shadowDrawn(shadow, sight) {
              if (shadow.blur > 6 || (shadow.blur > 0 && inkless(sight.style))) { return false; }
              return !!shadow.shade && shadow.shade[3] * sight.solidity >= 0.1;
            }

            // Words from elsewhere in the message drawn over a link that shows none of its own,
            // where a reader can see them: what the reader clicks on is what those words say.
            // Words lie over it when they cover a fair part of it, or it of them: the box of a
            // line of words reaches a little into the lines next to it. They are read as they
            // are written and, where that differs, as they are drawn (line by line, along each
            // line, run together where their boxes touch). '' when there are none; null when
            // that cannot be told (too much to look through in good time, or words a reader can
            // see whose place cannot be told: they could lie anywhere).
            function wordsOver(anchor) {
              var own = [];
              var inside = anchor.querySelectorAll('*');
              if (inside.length > 5000) { return null; }
              var boxes = [anchor].concat(Array.prototype.slice.call(inside));
              for (var b = 0; b < boxes.length; b++) {
                var rects = boxes[b].getClientRects();
                for (var r = 0; r < rects.length; r++) {
                  if (rects[r].width > 1 && rects[r].height > 1) { own.push(rects[r]); }
                }
              }
              if (!own.length) { return ''; }
              function overlaps(rect) {
                if (!rect) { return false; }
                for (var o = 0; o < own.length; o++) {
                  var wide = Math.min(rect.right, own[o].right) - Math.max(rect.left, own[o].left);
                  var high = Math.min(rect.bottom, own[o].bottom) - Math.max(rect.top, own[o].top);
                  if (wide > 1 && high > 1 && wide >= 0.25 * Math.min(rect.right - rect.left, own[o].width)
                      && high >= 0.34 * Math.min(rect.bottom - rect.top, own[o].height)) { return true; }
                }
                return false;
              }
              var started = Date.now();
              var words = placedWords();
              if (words === null) { return null; }
              var sights = new Map();
              function seen(element) {
                var sight = sightOf(element, sights);
                return sight.gone || sight.hidden ? null : sight;
              }
              // A reflection is drawn where it falls, wherever the element lies: it shows when what
              // holds the element shows and the element is not see-through.
              function reflectionSeen(element) {
                var holder = element.parentElement ? seen(element.parentElement) : null;
                if (!holder) { return null; }
                var style = getComputedStyle(element);
                return style.display !== 'none' && style.visibility !== 'hidden' && holder.solidity * solidityOf(style) >= 0.1 ? holder : null;
              }
              var over = [];
              var taken = new Set();
              for (var i = 0; i < words.length; i++) {
                if (i % 512 === 0 && Date.now() - started > 500) { return null; }
                var entry = words[i];
                if (entry.node) {
                  if (anchor.contains(entry.node) || taken.has(entry.node) || !overlaps(entry.rect)) { continue; }
                  var sight = seen(entry.node.parentNode);
                  var shown = sight ? within(entry.rect, sight.place.clip) : null;
                  if (!shown || !overlaps(shown)) { continue; }
                  if (entry.shadow ? shadowDrawn(entry.shadow, sight) : !ownTextUnreadable(sight.style, sight.place, sight.solidity, sight.scale)) {
                    taken.add(entry.node);
                    over.push({ words: entry.node.data, rect: shown });
                  }
                  continue;
                }
                if (entry.element === anchor || anchor.contains(entry.element)) { continue; }
                // Words drawn before or after what holds the link, where they were put, lie in
                // its first or last lines.
                var lying = !entry.moved && entry.element.contains(anchor) ? bandOf(entry.element, entry.which, entry.words || '') : entry.boxes;
                var shows = entry.reflected ? reflectionSeen : seen;
                if (lying === null) {
                  if (shows(entry.element)) { return null; }
                  continue;
                }
                for (var e = 0; e < lying.length; e++) {
                  if (overlaps(lying[e])) {
                    if (shows(entry.element)) { over.push({ words: entry.words || '', rect: lying[e] }); }
                    break;
                  }
                }
              }
              if (!over.length) { return ''; }
              var written = over.map(function (item) { return item.words; }).join(' ');
              var drawn = inOrder(over);
              return drawn.replace(/\\s+/g, ' ') === written.replace(/\\s+/g, ' ').trim() ? written : written + ' \\u00B6 ' + drawn;
            }

            // Words drawn over a link, read as they are drawn: line by line from the top, along
            // each line from the left, run together where their boxes touch.
            function inOrder(items) {
              var sorted = items.slice().sort(function (a, b) { return (a.rect.top + a.rect.bottom) - (b.rect.top + b.rect.bottom) || a.rect.left - b.rect.left; });
              var lines = [];
              for (var i = 0; i < sorted.length; i++) {
                var item = sorted[i];
                var line = lines.length ? lines[lines.length - 1] : null;
                if (line && (item.rect.top + item.rect.bottom) / 2 < line.bottom) {
                  line.items.push(item);
                  line.bottom = Math.max(line.bottom, item.rect.bottom);
                } else {
                  lines.push({ bottom: item.rect.bottom, items: [item] });
                }
              }
              var out = [];
              for (var l = 0; l < lines.length; l++) {
                var row = lines[l].items.sort(function (a, b) { return a.rect.left - b.rect.left; });
                var text = '';
                for (var k = 0; k < row.length; k++) {
                  var high = Math.min(row[k].rect.bottom - row[k].rect.top, k ? row[k - 1].rect.bottom - row[k - 1].rect.top : Infinity);
                  text += (k && row[k].rect.left - row[k - 1].rect.right > 0.2 * high ? ' ' : '') + row[k].words.trim();
                }
                out.push(text);
              }
              return out.join(' ');
            }

            // Where words a style sheet draws before (or after) the words of an element that
            // holds a link lie, near enough: in the first (or last) lines of its box, as many
            // as they fill, and as far as a negative margin or an offset of theirs moves them.
            function bandOf(element, which, words) {
              var drawn = getComputedStyle(element, which);
              var rects = element.getClientRects();
              if (!drawn || !rects.length) { return []; }
              var box = which === '::after' ? rects[rects.length - 1] : rects[0];
              var size = parseFloat(drawn.fontSize) || 16;
              var line = parseFloat(drawn.lineHeight) || 1.3 * size;
              var lines = Math.max(1, Math.ceil(words.length * 0.6 * size / Math.max(1, box.width)));
              var high = Math.min(box.height, lines * line);
              var reach = Math.abs(parseFloat(drawn.textIndent) || 0);
              var margins = [drawn.marginLeft, drawn.marginRight, drawn.marginTop, drawn.marginBottom];
              for (var m = 0; m < margins.length; m++) { reach = Math.max(reach, -(parseFloat(margins[m]) || 0)); }
              if (drawn.position === 'relative' || drawn.position === 'sticky') {
                var offsets = [drawn.left, drawn.right, drawn.top, drawn.bottom];
                for (var o = 0; o < offsets.length; o++) { reach = Math.max(reach, Math.abs(parseFloat(offsets[o]) || 0)); }
              }
              var top = which === '::after' ? box.bottom - high : box.top;
              return transformed([{ left: box.left - reach, right: box.right + reach, top: top - reach, bottom: top + high + reach }], drawn, element);
            }

            // Where a reflection of an element is drawn (-webkit-box-reflect): its box mirrored
            // to one side, as far off as the reflection says. null when that cannot be read.
            function reflectionOf(element, reflect) {
              var parts = reflect.trim().split(/\\s+/);
              var off = parts.length < 2 || !/^-?[0-9.]/.test(parts[1]) ? 0 : /^-?[0-9.]+px$/.test(parts[1]) ? parseFloat(parts[1]) : NaN;
              if (isNaN(off)) { return null; }
              var box = element.getBoundingClientRect();
              var wide = box.right - box.left, high = box.bottom - box.top;
              if (parts[0] === 'right') { return [{ left: box.right + off, right: box.right + off + wide, top: box.top, bottom: box.bottom }]; }
              if (parts[0] === 'left') { return [{ left: box.left - off - wide, right: box.left - off, top: box.top, bottom: box.bottom }]; }
              if (parts[0] === 'below') { return [{ left: box.left, right: box.right, top: box.bottom + off, bottom: box.bottom + off + high }]; }
              if (parts[0] === 'above') { return [{ left: box.left, right: box.right, top: box.top - off - high, bottom: box.top - off }]; }
              return null;
            }

            // True when the writing of a link's words may be turned round, so that what is
            // drawn is not what is read: a right-to-left override (U+202E, or bidi-override in a
            // style sheet with the direction right to left) in the link, inside it, around it,
            // or still open where the link starts in its paragraph. A left-to-right override
            // draws words in the order they are read, and writing from right to left alone turns
            // no Latin letters round: neither is a reason.
            function turnedRound(anchor, words) {
              if (/\\u202E/.test(words)) { return true; }
              function reverses(element) {
                var style = getComputedStyle(element);
                return !!style && (style.unicodeBidi === 'bidi-override' || style.unicodeBidi === 'isolate-override') && style.direction === 'rtl';
              }
              for (var element = anchor; element && element.nodeType === 1; element = element.parentElement) {
                if (reverses(element)) { return true; }
              }
              var inside = anchor.querySelectorAll('*');
              for (var i = 0; i < inside.length; i++) {
                if (reverses(inside[i])) { return true; }
              }
              return overrideOpenBefore(anchor);
            }

            // True when a right-to-left override is in force where a link starts: its paragraph
            // is read from the start up to the link, words drawn by style sheets included, with
            // the embeddings and isolates that characters and boxes open and close. One that
            // was closed, one in a box of its own (another paragraph, an isolate) and one after
            // the link turn none of its words round.
            function overrideOpenBefore(anchor) {
              var block = anchor;
              for (var depth = 0; block.parentElement && depth < 64; depth++) {
                var display = getComputedStyle(block).display;
                if (display !== 'inline' && display !== 'contents') { break; }
                block = block.parentElement;
              }
              if (block === anchor) { return false; }
              var ISOLATE = 0x2066, PDF = 0x202C, LRO = 0x202D, RLO = 0x202E, EMBEDDING = 0x202B;
              var stack = [];
              var steps = 0, reached = false, unsure = false;
              function feed(text) {
                for (var i = 0; i < text.length; i++) {
                  var c = text.charCodeAt(i);
                  if (c === 0x202A || c === 0x202B || c === LRO || c === RLO) { stack.push(c); }
                  else if (c === PDF) { if (stack.length && stack[stack.length - 1] !== ISOLATE) { stack.pop(); } }
                  else if (c === 0x2066 || c === 0x2067 || c === 0x2068) { stack.push(ISOLATE); }
                  else if (c === 0x2069) { var at = stack.lastIndexOf(ISOLATE); if (at >= 0) { stack.length = at; } }
                }
              }
              function drawn(element, which) {
                var content = getComputedStyle(element, which).content || '';
                return content === 'none' || content === 'normal' ? '' : unescaped(content);
              }
              function walk(node, top) {
                if (reached || unsure) { return; }
                if (++steps > 5000) { unsure = true; return; }
                if (node === anchor) { reached = true; return; }
                if (node.nodeType === 3) { feed(node.data); return; }
                if (node.nodeType !== 1 || /^(style|script|title|template)$/.test(node.localName)) { return; }
                var style = getComputedStyle(node);
                if (!style || style.display === 'none') { return; }
                // A box of its own (a block, an inline block, a cell) is a paragraph apart.
                if (!top && style.display !== 'inline' && style.display !== 'contents' && !node.contains(anchor)) { return; }
                var depthBefore = stack.length;
                var bidi = top ? 'normal' : style.unicodeBidi;
                var isolates = /isolate|plaintext/.test(bidi);
                if (isolates) { stack.push(ISOLATE); }
                if (bidi === 'embed') { stack.push(EMBEDDING); }
                if (/override/.test(bidi)) { stack.push(style.direction === 'rtl' ? RLO : LRO); }
                feed(drawn(node, '::before'));
                if (style.display.indexOf('list-item') >= 0) { feed(drawn(node, '::marker')); }
                for (var child = node.firstChild; child && !reached && !unsure; child = child.nextSibling) { walk(child, false); }
                if (reached || unsure) { return; }
                feed(drawn(node, '::after'));
                if (isolates) {
                  stack.length = Math.min(stack.length, depthBefore);
                } else if (bidi === 'embed' || bidi === 'bidi-override') {
                  feed(String.fromCharCode(PDF));
                }
              }
              walk(block, true);
              if (unsure) { return /\\u202E/.test(block.textContent || ''); }
              return stack.length > 0 && stack[stack.length - 1] === RLO;
            }

            function same(one, other) {
              if (one === other) { return true; }
              try { return new URL(one).href === new URL(other).href; } catch (error) { return false; }
            }

            // An address spelled the way the app is handed it: the page keeps as they are some
            // characters that the app's side escapes ({ } | ^ ` \\ [ ] " < >, a space, a % that
            // begins no escape, a second #). The app checks the match again in its own spelling.
            function appSpelling(address) {
              var start = address.indexOf('://');
              if (start < 0) {
                start = address.indexOf(':') + 1;
              } else {
                var end = address.substring(start + 3).search(/[\\/?#]/);
                start = end < 0 ? address.length : start + 3 + end;
              }
              if (start <= 0) { return address; }
              var out = address.substring(0, start);
              var hashes = 0;
              for (var i = start; i < address.length; i++) {
                var c = address.charAt(i);
                var code = address.charCodeAt(i);
                if (c === '%' && !/^[0-9a-fA-F]{2}$/.test(address.substr(i + 1, 2))) {
                  out += '%25';
                } else if (c === '#') {
                  out += hashes++ ? '%23' : '#';
                } else if ('{}|^`\\\\[]"<> '.indexOf(c) >= 0 || code < 33 || code > 126) {
                  try { out += encodeURIComponent(c); } catch (error) { out += c; }
                } else {
                  out += c;
                }
              }
              return out;
            }

            function leadsTo(anchor, href) {
              var address = anchor ? hrefOf(anchor) : null;
              return !!address && (address === href || same(address, href) || appSpelling(address) === href);
            }

            // How many letters and words the links of one question may have measured one by one.
            var letterBudget = Infinity;
            var wordBudget = Infinity;
            var graphemes = null;
            // The characters an address is written with, and those drawn like its dots (those
            // HTMLMail.withPlainDots reads as dots; it also reads text in its compatibility form,
            // where a few more turn into them).
            var dotLike = /%DOTS%/;
            // Letters written from right to left, and marks that steer the writing: where they
            // are, letters may be drawn in another order than they are written.
            var steersWriting = /[\\u0590-\\u08FF\\u200E\\u200F\\u061C\\u202A-\\u202E\\u2066-\\u2069\\uFB1D-\\uFDFF\\uFE70-\\uFEFC]|[\\uD802\\uD803\\uD83A\\uD83B][\\uDC00-\\uDFFF]/;
            // A canvas to measure white space with: the page's own boxes of letters are rounded
            // out to whole points, too coarse to tell a narrow space from a full one. false
            // where there is none. What it measured, by type face and text.
            var ruler = null;
            var measured = new Map();

            // Word or letter spacing in points. This WebKit reads a share in percent as a share
            // of the size of the type.
            function spacingOf(value, style) {
              var amount = parseFloat(value);
              if (isNaN(amount)) { return 0; }
              return /%$/.test(value) ? amount * (parseFloat(style.fontSize) || 0) / 100 : amount;
            }

            // Whether a canvas measures text as the page draws it: a canvas draws with the type
            // face, its weight, slant and size alone, not with a narrower or wider cut of it,
            // other widths of its letters, a size adjusted to its letters or letters changed
            // into others.
            function measuresAsDrawn(style) {
              return /^(normal|100%)$/.test(style.fontStretch || 'normal')
                && (style.fontVariationSettings || 'normal') === 'normal'
                && !/wid|pal|hal/.test(style.fontFeatureSettings || 'normal')
                && (style.fontVariantEastAsian || 'normal') === 'normal'
                && (style.fontVariantPosition || 'normal') === 'normal'
                && (style.fontSizeAdjust || 'none') === 'none'
                && !/full/.test(style.textTransform || 'none');
            }

            // The type face of a style, as a canvas is told it.
            function fontOf(style) {
              return [/italic|oblique/.test(style.fontStyle) ? 'italic' : 'normal', style.fontWeight, style.fontSize, style.fontFamily].join(' ');
            }

            // How a canvas draws text in the type face of a style: how wide, without word or
            // letter spacing, and how high the face's box of letters is (the page's boxes of
            // letters are as high). null where there is no canvas, or it does not know the face.
            function canvasText(text, style) {
              var font = fontOf(style);
              var key = font + '|' + text;
              if (measured.has(key)) { return measured.get(key); }
              if (ruler === null) {
                try { ruler = document.createElement('canvas').getContext('2d') || false; } catch (error) { ruler = false; }
              }
              var found = null;
              if (ruler) {
                ruler.font = '10px serif';
                ruler.font = font;
                if (ruler.font !== '10px serif' || style.fontSize === '10px') {
                  var metrics = ruler.measureText(text);
                  found = { width: metrics.width, high: (metrics.fontBoundingBoxAscent || 0) + (metrics.fontBoundingBoxDescent || 0) };
                }
              }
              measured.set(key, found);
              return found;
            }

            // A word in the case a style sheet sets.
            function cased(word, style) {
              var transform = style.textTransform || 'none';
              if (/uppercase/.test(transform)) { return word.toUpperCase(); }
              if (/lowercase/.test(transform)) { return word.toLowerCase(); }
              if (/capitalize/.test(transform)) { return word.charAt(0).toUpperCase() + word.substring(1); }
              return word;
            }

            // How wide white space is drawn, in the units of the page before any transform: as
            // its type face draws it (natural), with the room word and letter spacing add or take
            // away (drawn), and one space of it with its spacing (single). Where a canvas cannot
            // draw the face as the page does (a narrower cut of it, other widths of its letters),
            // `ratio` is how much narrower or wider than the canvas the page draws the words
            // around it: when they agree, the canvas is right; when the page draws them
            // narrower, white space shrinks with them, and more than they do. null when that
            // cannot be told.
            function spaceWidth(text, style, ratio) {
              if (!style) { return null; }
              var factor = measuresAsDrawn(style) || Math.abs(ratio - 1) <= 0.03 ? 1 : ratio > 0 ? Math.min(1, ratio * ratio) : 0;
              if (!factor) { return null; }
              if (!/^(pre|pre-wrap|break-spaces)$/.test(style.whiteSpace)) { text = text.replace(/[ \\t\\n\\r\\f]+/g, ' '); }
              text = text.replace(/[\\t\\n\\r\\f]/g, ' ');
              var measure = canvasText(text, style);
              if (!measure) { return null; }
              var natural = measure.width * factor;
              var characters = Array.from(text).length;
              var separators = (text.match(/[ \\u00A0]/g) || []).length;
              var words = spacingOf(style.wordSpacing, style), letters = spacingOf(style.letterSpacing, style);
              return { natural: natural, drawn: natural + separators * words + characters * letters,
                single: natural / Math.max(1, characters) + (separators ? words : 0) + letters };
            }

            // The words of a link as they are drawn: line by line from the top (column by
            // column in writing set from top to bottom), along each line from its start, with a
            // space where a reader sees one (two where the room is two spaces wide) and none
            // where letters touch. A reader reads what is drawn, and that may not be what the
            // link holds: a flex box turned round, an order of its own, boxes moved about, a
            // space drawn with no width or pulled shut, writing turned round. A word that runs on
            // from one line to the next (a long address the page breaks where it must) is read as
            // one word; one with a dot in it that a space at the end of a line parts from the next
            // is also read joined to it. Text is measured word by word, and words whose letters
            // may be drawn in another order (right-to-left writing, marks that steer it) letter
            // by letter, up to some thousands of each. Text too long to measure that could hold
            // an address, writing set another way inside the link and a space whose width cannot
            // be told set `wordsUnknown`. '' when it reads as it is written.
            function drawnOrder(anchor) {
              var pieces = [];
              var range = document.createRange();
              var count = 0;
              // Writing set in columns: 1 when they follow each other from left to right, -1
              // from right to left, 0 for lines; boxes are read as if the columns were lines.
              var mode = String(getComputedStyle(anchor).writingMode || '').toLowerCase();
              var vertical = /^(vertical-lr|sideways-lr|tb-lr)$/.test(mode) ? 1 : /^(vertical-rl|sideways-rl|tb-rl|tb)$/.test(mode) ? -1 : 0;
              var upward = mode === 'sideways-lr';
              function along(rect) {
                if (!vertical) { return rect; }
                var start = upward ? -rect.bottom : rect.top, end = upward ? -rect.top : rect.bottom;
                return vertical > 0 ? { top: rect.left, bottom: rect.right, left: start, right: end, width: end - start, height: rect.width }
                  : { top: -rect.right, bottom: -rect.left, left: start, right: end, width: end - start, height: rect.width };
              }
              // The page's boxes of letters are rounded out to whole pixels of the screen, before a
              // transform scales them: the room between two may show up to two pixels narrower
              // than it is drawn.
              var unit = 1 / (window.devicePixelRatio > 0 ? window.devicePixelRatio : 1);
              // How much a zoom of the message's own enlarges what an element holds: unlike a
              // transform, it lays it out at that size and rounds it there.
              var zooms = new Map();
              function zoomOf(element) {
                var passed = [];
                var zoom = 1;
                for (var node = element; node && node.nodeType === 1; node = node.parentElement) {
                  if (zooms.has(node)) { zoom = zooms.get(node); break; }
                  passed.push(node);
                }
                for (var i = passed.length - 1; i >= 0; i--) {
                  var own = parseFloat(getComputedStyle(passed[i]).zoom);
                  zoom *= own > 0 ? own : 1;
                  zooms.set(passed[i], zoom);
                }
                return zoom;
              }
              function px(value) { return parseFloat(value) || 0; }
              // The words as they are written, and what lies between the piece placed last and
              // the next one: whether white space or a box of its own does (apart); the widest
              // box of white space; how many spaces of the text are drawn there; that white space
              // as its type face draws it (see spaceWidth: natural -1 when that is not known); the
              // room the boxes passed on the way add or take away (see passing); whether one of
              // them is placed in a way not worked out here.
              var read = '';
              var apart = true;
              var space = 0, gaps = 0, face = -1, natural = -1, single = -1, blind = false, shift = 0, unsure = false;
              // How much narrower or wider than a canvas the page draws the words of the text
              // being measured (see spaceWidth); -1 when not known.
              var ratio = -1;
              function place(words, rect, style, size, holder) {
                if (!/\\S/.test(words) || !rect || (rect.width <= 0 && rect.height <= 0)) { return; }
                var box = along(rect);
                var high = box.bottom - box.top;
                var measure = style ? canvasText('x', style) : null;
                var tall = measure && measure.high > 0 ? measure.high : 1.15 * size;
                // How much larger or smaller than its own size the piece is drawn, and how much
                // of that a transform does (it scales the rounding too).
                var scale = high > 0 && size > 0 ? Math.min(50, Math.max(0.02, high / tall)) : 1;
                var lens = Math.max(1, scale / (holder ? zoomOf(holder) : 1));
                var spacing = style ? spacingOf(style.letterSpacing, style) : 0;
                var known = !blind && natural >= 0;
                pieces.push({ words: words, letters: Array.from(words.trim()).length, top: box.top, bottom: box.bottom, left: box.left, right: box.right, size: size * scale,
                  scale: scale, lens: lens, spacing: spacing * scale, index: pieces.length, apart: apart, space: space, gaps: gaps,
                  face: known ? face * scale : -1, natural: known ? natural * scale : -1, single: known ? single * scale : -1,
                  shift: shift * scale, unsure: unsure });
                apart = false;
                space = 0; gaps = 0; face = -1; natural = -1; single = -1; blind = false; shift = 0; unsure = false;
              }
              function spaces(node, start, end, style) {
                apart = true;
                if (end <= start) { return; }
                range.setStart(node, start);
                range.setEnd(node, end);
                var boxes = range.getClientRects();
                // White space the page does not draw (run into the space before it, between the
                // boxes of a flex box) makes no gap.
                var wide = 0;
                for (var b = 0; b < boxes.length; b++) {
                  var turned = along(boxes[b]);
                  wide = Math.max(wide, turned.right - turned.left);
                }
                if (!(wide > 0)) { return; }
                space = Math.max(space, wide);
                var text = node.data.substring(start, end);
                gaps += Array.from(style && /^(pre|pre-wrap|break-spaces)$/.test(style.whiteSpace) ? text : text.replace(/[ \\t\\n\\r\\f]+/g, ' ')).length;
                var width = spaceWidth(text, style, ratio);
                if (width === null) { blind = true; return; }
                face = Math.max(0, face) + width.drawn;
                natural = Math.max(natural, width.natural);
                single = Math.max(single, width.single);
              }
              function added(words) {
                if (!/\\S/.test(words)) { return false; }
                read += ' ' + words + ' ';
                apart = true;
                return true;
              }
              // Whether the letters of a word may be drawn in another order than they are
              // written, where it matters: it holds letters written from right to left or marks
              // that steer the writing, or a right-to-left override is in force where it stands
              // (`turns`: in a style sheet around it, or still open where the link starts), and
              // it holds something an address is written with.
              function turnable(word, turns) {
                return (turns || steersWriting.test(word)) && (dotLike.test(word) || /[A-Za-z0-9]/.test(word)
                  || (/[^\\x00-\\x7F]/.test(word) && /[.\\/:]/.test(word.normalize('NFKC'))));
              }
              var openBefore = overrideOpenBefore(anchor);
              var reversing = new Map();
              function reversed(element) {
                var passed = [];
                var found = false;
                for (var node = element; node && node.nodeType === 1; node = node.parentElement) {
                  if (reversing.has(node)) { found = reversing.get(node); break; }
                  passed.push(node);
                }
                for (var i = passed.length - 1; i >= 0; i--) {
                  var style = getComputedStyle(passed[i]);
                  found = found || (!!style && (style.unicodeBidi === 'bidi-override' || style.unicodeBidi === 'isolate-override') && style.direction === 'rtl');
                  reversing.set(passed[i], found);
                }
                return found;
              }
              function letters(node, from, to, style, size, holder) {
                if (!graphemes && typeof Intl !== 'undefined' && Intl.Segmenter) { graphemes = new Intl.Segmenter(undefined, { granularity: 'grapheme' }); }
                var data = node.data.substring(from, to);
                var parts = graphemes ? Array.from(graphemes.segment(data)) : null;
                var at = 0;
                for (var p = 0; parts ? p < parts.length : at < data.length; p++) {
                  var letter = parts ? parts[p].segment : String.fromCodePoint(data.codePointAt(at));
                  var start = parts ? parts[p].index : at;
                  at = start + letter.length;
                  range.setStart(node, from + start);
                  range.setEnd(node, from + start + letter.length);
                  var boxes = range.getClientRects();
                  // A letter drawn with no width (a mark that steers the writing) draws nothing.
                  if (!boxes.length || boxes[0].width <= 0 || boxes[0].height <= 0) { continue; }
                  place(letter, boxes[0], style, size, holder);
                }
              }
              // A text, word by word: first where its words are drawn (how wide the page draws
              // them says how it draws the white space between them where a canvas cannot), then
              // its words and white space in the order they are written.
              function text(node, style, size) {
                var data = node.data;
                var holder = node.parentNode;
                var tokens = data.match(/\\s+|\\S+/g) || [];
                var exact = !style || measuresAsDrawn(style);
                var turns = openBefore || (holder && holder.nodeType === 1 && reversed(holder));
                var words = [];
                var at = 0, drawnWidth = 0, canvasWidth = 0, tall = 0;
                for (var t = 0; t < tokens.length; t++) {
                  var token = tokens[t];
                  var entry = { start: at, end: at + token.length, token: token, blank: /^\\s/.test(token), rects: null };
                  at = entry.end;
                  words.push(entry);
                  if (entry.blank || turnable(token, turns) || --wordBudget < 0) { continue; }
                  range.setStart(node, entry.start);
                  range.setEnd(node, entry.end);
                  entry.rects = range.getClientRects();
                  if (!exact && entry.rects.length === 1) {
                    var measure = canvasText(cased(token, style), style);
                    if (measure) {
                      var turned = along(entry.rects[0]);
                      drawnWidth += Math.max(0, turned.right - turned.left - unit);
                      canvasWidth += measure.width + Array.from(token).length * spacingOf(style.letterSpacing, style);
                      if (!tall) { tall = (turned.bottom - turned.top) / (measure.high > 0 ? measure.high : 1.15 * size); }
                    }
                  }
                }
                ratio = exact ? 1 : canvasWidth * tall >= 20 ? drawnWidth / (canvasWidth * tall) : -1;
                for (var w = 0; w < words.length; w++) {
                  var word = words[w];
                  if (word.blank) { spaces(node, word.start, word.end, style); continue; }
                  if (turnable(word.token, turns)) {
                    var many = Array.from(word.token).length;
                    if (many <= letterBudget) {
                      letterBudget -= many;
                      letters(node, word.start, word.end, style, size, holder);
                      continue;
                    }
                    wordsUnknown = true;
                  }
                  if (word.rects === null) {
                    // Too much to measure: the rest of the text in one piece, as it is written.
                    var rest = data.substring(word.start);
                    if (dotLike.test(rest) || steersWriting.test(rest)) { wordsUnknown = true; }
                    range.setStart(node, word.start);
                    range.setEnd(node, data.length);
                    var boxes = range.getClientRects();
                    if (boxes.length) { place(rest.trim(), boxes[0], style, size, holder); }
                    apart = /\\s$/.test(data);
                    break;
                  }
                  if (word.rects.length) { place(word.token, word.rects[0], style, size, holder); }
                }
                ratio = -1;
              }
              // Where words a style sheet draws before or after an element lie, near enough: at
              // the start of its first line, or at the end of its last.
              function beside(box, style, size, inline, end) {
                if (inline) {
                  var x = end ? box.right + 0.5 : box.left - 0.5;
                  return { top: box.top, bottom: box.bottom, left: x, right: x, width: 1, height: box.height };
                }
                var top = end ? box.bottom - px(style.borderBottomWidth) - px(style.paddingBottom) - 1.2 * size
                  : box.top + px(style.borderTopWidth) + px(style.paddingTop);
                var left = end ? box.right - px(style.borderRightWidth) - px(style.paddingRight) + 0.5
                  : box.left + px(style.borderLeftWidth) + px(style.paddingLeft) - 0.5;
                return { top: top, bottom: top + 1.2 * size, left: left, right: left, width: 1, height: 1.2 * size };
              }
              // The room a box passed on the way from one piece to the next adds on its side of
              // the line (a negative margin takes room away): its margin, border and padding
              // there, an offset of its own along the line and, for a box that draws no words of
              // its own (a picture, a field), its width. A box placed in a way not worked out
              // here (on its own, floated, not on the line, transformed) leaves the room unknown.
              function passing(element, style, entering) {
                var display = style.display;
                if (display === 'contents') { return; }
                if (!/^inline/.test(display) || style.position === 'absolute' || style.position === 'fixed' || style.position === 'sticky'
                    || style.float !== 'none' || (display !== 'inline' && ((style.transform && style.transform !== 'none')
                      || (style.translate && style.translate !== 'none') || (style.rotate && style.rotate !== 'none')
                      || (style.scale && style.scale !== 'none')))) {
                  unsure = true;
                  return;
                }
                var rtl = style.direction === 'rtl';
                var sides = vertical ? ['Top', 'Bottom'] : rtl ? ['Right', 'Left'] : ['Left', 'Right'];
                var side = sides[entering ? 0 : 1];
                shift += px(style['margin' + side]) + px(style['border' + side + 'Width']) + px(style['padding' + side]);
                if (style.position === 'relative') {
                  var offset = vertical ? (style.top !== 'auto' ? px(style.top) : -px(style.bottom)) : (style.left !== 'auto' ? px(style.left) : -px(style.right));
                  shift += (entering ? 1 : -1) * (rtl && !vertical ? -1 : 1) * offset;
                }
                if (!entering && /^(img|svg|video|canvas|input|select|textarea|object|embed|iframe|meter|progress)$/.test(element.localName)) {
                  var box = along(element.getBoundingClientRect());
                  shift += Math.max(0, box.right - box.left - px(style['border' + sides[0] + 'Width']) - px(style['padding' + sides[0]])
                    - px(style['border' + sides[1] + 'Width']) - px(style['padding' + sides[1]]));
                }
              }
              // The room a box a style sheet draws before or after an element's words takes on
              // the line (its words, if any, are read as a piece of their own).
              function generated(element, which) {
                var drawn = getComputedStyle(element, which);
                if (!drawn || !drawn.content || drawn.content === 'none' || drawn.content === 'normal' || drawn.display === 'none'
                    || drawn.position === 'absolute' || drawn.position === 'fixed' || drawn.float !== 'none') { return; }
                var sides = vertical ? ['Top', 'Bottom'] : ['Left', 'Right'];
                for (var s = 0; s < 2; s++) {
                  shift += px(drawn['margin' + sides[s]]) + px(drawn['border' + sides[s] + 'Width']) + px(drawn['padding' + sides[s]]);
                }
                if (drawn.display !== 'inline') { shift += px(vertical ? drawn.height : drawn.width); }
                if (drawn.position !== 'static' || (drawn.transform && drawn.transform !== 'none')) { unsure = true; }
              }
              function walk(node) {
                if (node.nodeType !== 1 && node.nodeType !== 3) { return; }
                if (++count > 60000) { wordsUnknown = true; return; }
                if (node.nodeType === 3) {
                  read += node.data;
                  if (!node.data) { return; }
                  var holder = node.parentNode;
                  var held = holder && holder.nodeType === 1 ? getComputedStyle(holder) : null;
                  if (!/\\S/.test(node.data)) { spaces(node, 0, node.data.length, held); return; }
                  text(node, held, (held && parseFloat(held.fontSize)) || 16);
                  return;
                }
                if (/^(style|script|title)$/.test(node.localName)) { return; }
                var style = getComputedStyle(node);
                if (!style || style.display === 'none') { return; }
                // Writing set another way inside the link is not read here.
                if (String(style.writingMode || '').toLowerCase() !== mode) { wordsUnknown = true; }
                // A box of its own, or a line break, ends the word before it.
                var inline = style.display === 'inline' || style.display === 'contents';
                if (!inline || node.localName === 'br') { read += ' '; apart = true; }
                passing(node, style, true);
                var own = parseFloat(style.fontSize) || 16;
                var boxes = node.getClientRects();
                var before = generatedWords(node, '::before') + ' ' + markerWords(node);
                generated(node, '::before');
                if (added(before) && boxes.length) { place(before, beside(boxes[0], style, own, inline, false), style, own, node); apart = true; }
                for (var child = node.firstChild; child; child = child.nextSibling) { walk(child); }
                var after = generatedWords(node, '::after');
                generated(node, '::after');
                if (added(after) && boxes.length) { place(after, beside(boxes[boxes.length - 1], style, own, inline, true), style, own, node); apart = true; }
                passing(node, style, false);
                if (!inline) { read += ' '; apart = true; }
              }
              walk(anchor);
              // Lines, from the top down: a piece is on a line when its middle lies within the
              // letters found on it so far (letters set tight reach into the next line, so
              // reaching into it is not enough).
              var sorted = pieces.slice().sort(function (a, b) { return (a.top + a.bottom) - (b.top + b.bottom) || a.index - b.index; });
              var lines = [];
              for (var i = 0; i < sorted.length; i++) {
                var piece = sorted[i];
                var reach = piece.top + Math.min(piece.bottom - piece.top, 2 * piece.size);
                var line = lines.length ? lines[lines.length - 1] : null;
                if (line && (piece.top + piece.bottom) / 2 < line.bottom) {
                  line.pieces.push(piece);
                  line.bottom = Math.max(line.bottom, reach);
                } else {
                  lines.push({ bottom: reach, pieces: [piece] });
                }
              }
              function laterOf(one, other) {
                return other.index === one.index + 1 ? other : one.index === other.index + 1 ? one : null;
              }
              // Whether a reader sees a space between two pieces drawn side by side. White
              // space the text holds between them counts when it is drawn about as wide as its
              // type face draws a space (narrow type faces have narrow ones), wider than a sliver
              // and, between letters spaced out, clearly wider than the room between them: as
              // wide as the type face draws it, with the room the boxes passed on the way add or
              // take away (a negative margin pulls it shut). The gap the page's rounded boxes show
              // can only rule out a space they show far narrower than that (a style of the first
              // line is not read here); where a box passed is placed in a way not worked out here,
              // they decide, unless they are rounded too coarsely to tell, and the space is not
              // known. Where the type face cannot be measured, by the gap between the letters
              // around it and the box of the white space. Where there is none, a gap counts when it
              // is wider than a sliver beyond the room between the letters on one side of it.
              function spaced(one, other) {
                var size = Math.min(one.size, other.size);
                var gap = other.left - one.right;
                var later = laterOf(one, other);
                var round = 2 * unit * Math.max(one.lens, other.lens);
                var even = one.letters > 1 && other.letters > 1 ? Math.min(one.spacing, other.spacing)
                  : one.letters > 1 ? one.spacing : other.letters > 1 ? other.spacing
                  : one.spacing > 0 && other.spacing > 0 ? Math.min(one.spacing, other.spacing) : 0;
                even = Math.max(0, even);
                if (later && later.natural >= 0) {
                  var drawn = later.face + (later.unsure ? 0 : later.shift) + Math.min(0, one.spacing);
                  if (drawn < 0.66 * later.natural || drawn < 0.12 * size || drawn < 0.5 * Math.max(0, one.spacing)) { return false; }
                  if (!later.unsure) { return gap > Math.min(drawn - round - 0.5 * unit, 0.5 * drawn); }
                  if (drawn - round < 0.4 * drawn) { wordsUnknown = true; return false; }
                  return gap > drawn - round;
                }
                if (later && later.space > 0) {
                  return gap - even + 0.5 * round >= 0.17 * size && gap > later.space + Math.min(0, one.spacing) - 2 * round;
                }
                // A letter spaced out leaves its room after itself, inside its box: the room after the
                // last letter of a piece is blank. It reads as a space when it is clearly wider than
                // the room between the letters on one side of it.
                return gap + Math.max(0, one.spacing) - even + 0.5 * round > 0.15 * size;
              }
              // Whether the space a reader sees between two pieces is two spaces wide or more, as
              // two spaces of the text are drawn: by how wide its type face draws the white space
              // there, or else by how many spaces the text holds there.
              function wide(one, other) {
                var later = laterOf(one, other);
                if (!later) { return false; }
                if (later.natural >= 0) { return later.single > 0 && later.face + (later.unsure ? 0 : later.shift) >= 1.6 * later.single; }
                return later.gaps >= 2;
              }
              var moved = false;
              var drawn = '';
              var joined = '';
              var next = 0;
              var previous = null;
              for (var l = 0; l < lines.length; l++) {
                var row = lines[l].pieces.sort(function (a, b) { return a.left - b.left || a.index - b.index; });
                for (var k = 0; k < row.length; k++) {
                  if (row[k].index !== next++) { moved = true; }
                  if (k === 0) {
                    // A new line: the word goes on when the line broke inside it.
                    if (previous && (row[k].apart || row[k].index !== previous.index + 1)) {
                      drawn += ' ';
                      // A space at the end of a line is not drawn: a word with a dot in it that
                      // it parts from the next ("www.bank.ex" over "ample") reads as one.
                      var follows = row[k].index === previous.index + 1 && /[A-Za-z0-9-]\\.[A-Za-z0-9-]*[A-Za-z0-9]$/.test(joined) && /^[A-Za-z0-9]/.test(row[k].words);
                      if (!follows) { joined += ' '; }
                    }
                  } else if (spaced(row[k - 1], row[k])) {
                    var gap = wide(row[k - 1], row[k]) ? '  ' : ' ';
                    drawn += gap;
                    joined += gap;
                  }
                  drawn += row[k].words;
                  joined += row[k].words;
                  previous = row[k];
                }
              }
              // White space as a reader sees it: one space, or two where two or more are drawn.
              function plain(text) {
                return text.replace(/\\s{2,}/g, '  ').replace(/\\s/g, ' ').trim();
              }
              drawn = plain(drawn);
              joined = plain(joined);
              var written = plain(read.replace(/[ \\t\\n\\r\\f]+/g, ' '));
              var own = moved || drawn !== written ? drawn : '';
              return joined !== drawn ? (own ? own + ' \\u00B6 ' : '') + joined : own;
            }

            // What a link shows: [its address as the page spells it, what a reader sees of it,
            // every other word it holds (and those of what it shows, as they are drawn, and
            // those drawn over it when it shows none), 1 when what is drawn may not be what is
            // read (its writing may be turned round; words may be drawn over it from where
            // that cannot be told; a style sheet draws words in it that cannot be read here)];
            // null when it cannot be read.
            function describe(anchor) {
              wordsUnknown = false;
              var shown = textOf(anchor);
              if (shown === null) { return null; }
              var others = otherWordsOf(anchor);
              var drawn = drawnOrder(anchor);
              if (drawn) { others += ' \\u00B6 ' + drawn; }
              var doubtful = wordsUnknown || turnedRound(anchor, shown + ' ' + others);
              if (!/\\S/.test(shown)) {
                var over = wordsOver(anchor);
                if (over === null) { doubtful = true; } else if (/\\S/.test(over)) { others += ' \\u00B6 ' + over; }
              }
              return [hrefOf(anchor), shown, others, doubtful ? 1 : 0];
            }

            function elementAt(x, y, zoom) {
              var view = window.visualViewport;
              var scale = zoom * (view ? view.scale : 1);
              return document.elementFromPoint((view ? view.offsetLeft : 0) + x / scale, (view ? view.offsetTop : 0) + y / scale);
            }

            api.measure = function () {
              var element = document.scrollingElement || document.documentElement;
              return element ? [element.scrollWidth, element.clientWidth] : [0, 0];
            };

            api.prepare = function () {
              if (size) { return size; }
              var root = document.documentElement;
              var own = null;
              if (root && /p$/.test(location.pathname)) {
                var style = document.createElement('style');
                style.textContent = '%CSS%';
                root.insertBefore(style, root.firstChild);
                own = style.sheet;
              }
              if (%TAMES%) { tameAll(own); }
              size = api.measure();
              return size;
            };

            api.text = function () {
              page = null;
              counterStyles = undefined;
              return document.body ? readableText(document.body) : null;
            };

            // 1 when something inside the page scrolls sideways by itself.
            api.scrollsInside = function () {
              var all = document.body ? document.body.querySelectorAll('*') : [];
              for (var i = 0; i < all.length; i++) {
                var element = all[i];
                // A box that can be aimed at and hides more than a sliver: a few pixels of
                // overflow, or a box nobody sees, must not take the swipe away.
                if (element.clientWidth < 24 || element.clientHeight < 12) { continue; }
                if (element.scrollWidth <= element.clientWidth + 8) { continue; }
                var style = getComputedStyle(element);
                if (style.overflowX !== 'auto' && style.overflowX !== 'scroll') { continue; }
                if (style.visibility === 'hidden' || element.getClientRects().length === 0) { continue; }
                return 1;
              }
              return 0;
            };

            api.linkAt = function (x, y, zoom) {
              var anchor = anchorOf(elementAt(x, y, zoom));
              return anchor ? hrefOf(anchor) : null;
            };

            // What the clicked link shows (see describe): the link under the pointer, or the
            // one the keyboard is on; else the links with that address, when they all say the
            // same and are few. null when it cannot be told: the app then asks before opening.
            api.linkText = function (x, y, zoom, pressed, href) {
              page = null;
              elementBudget = 40000;
              letterBudget = 4000;
              wordBudget = 30000;
              wordsOnPage = undefined;
              counterStyles = undefined;
              holders = null;
              var near = [pressed ? anchorOf(elementAt(x, y, zoom)) : null, anchorOf(document.activeElement)];
              for (var n = 0; n < near.length; n++) {
                if (leadsTo(near[n], href)) { return describe(near[n]); }
              }
              var found = null;
              var count = 0;
              var anchors = document.querySelectorAll('a, area');
              for (var i = 0; i < anchors.length; i++) {
                if (!leadsTo(anchors[i], href)) { continue; }
                if (++count > 20) { return null; }
                var described = describe(anchors[i]);
                if (described === null) { return null; }
                if (found !== null && (found[1] !== described[1] || found[2] !== described[2] || found[3] !== described[3])) { return null; }
                found = described;
              }
              return found;
            };

            api.reveal = function (name) {
              var target = document.getElementById(name);
              if (!target) {
                var named = document.getElementsByName(name);
                target = named.length ? named[0] : null;
              }
              if (target) { target.scrollIntoView(); }
            };

            window.__mailbar = api;
          }
          var report = { token: location.host };
          try { report.size = window.__mailbar.prepare(); } catch (error) { report.error = String(error); }
          if (port) { port.postMessage(report); }
        })();
        """

    // MARK: For tests

    #if DEBUG
    /// Where tests keep the compiled rules, so that they write nowhere else.
    static var storageFolderForTesting: URL?

    /// The parts a test can take away or change. None of this is compiled into the app.
    enum Change {
        case insecurePictures, noPolicy, noRules, rules(String), noFilter, contentScript, anyNavigation, noProbes
        case keepsData, untamedPositions, scheme(String)
    }

    convenience init(testing changes: [Change]) {
        var options = Options.standard
        for change in changes {
            switch change {
            case .insecurePictures: options.insecurePictures = true
            case .noPolicy: options.sendsPolicy = false
            case .noRules: options.blocksLoads = false
            case .rules(let rules): options.rules = rules
            case .noFilter: options.filtersMarkup = false
            case .contentScript: options.contentScriptOff = false
            case .anyNavigation: options.decidesNavigation = false
            case .noProbes: options.probes = false
            case .keepsData: options.clearsData = false
            case .untamedPositions: options.tamesPositions = false
            case .scheme(let scheme): options.scheme = scheme
            }
        }
        self.init(options: options)
    }

    /// Runs a script in the app's world and returns what it evaluates to.
    func evaluateForTesting(_ source: String) async -> Any? {
        await withCheckedContinuation { continuation in
            view.evaluateJavaScript(source, in: nil, in: world) { result in
                nonisolated(unsafe) let value = try? result.get()
                continuation.resume(returning: value)
            }
        }
    }
    #endif

    private func note(_ event: @autoclosure () -> String) {
        #if DEBUG
        trace.append(event())
        #endif
    }
}

// MARK: - Serving the message

/// Stands between WebKit, which keeps its handlers alive for as long as the configuration
/// lives, and the controller, which must be free to go.
private final class Bridge: NSObject, WKURLSchemeHandler, WKScriptMessageHandler {
    weak var owner: MailWebController?

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        if let owner {
            owner.answer(urlSchemeTask)
        } else {
            urlSchemeTask.didFailWithError(URLError(.resourceUnavailable))
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.received(message)
    }
}

/// Receives the pointer's movements over the web view, next to WebKit's own tracking.
private final class PointerWatcher: NSObject {
    weak var owner: MailWebController?

    @objc func mouseEntered(with event: NSEvent) { moved(event) }
    @objc func mouseMoved(with event: NSEvent) { moved(event) }

    @objc func mouseExited(with event: NSEvent) {
        MainActor.assumeIsolated { owner?.pointerMoved(to: nil) }
    }

    private func moved(_ event: NSEvent) {
        MainActor.assumeIsolated {
            guard let owner else { return }
            owner.pointerMoved(to: owner.webView.convert(event.locationInWindow, from: nil))
        }
    }
}

extension MailWebController {
    /// Answers a request for one of the app's own addresses. Every answer is given at once,
    /// and only for the message being shown: its document, once, and its own pictures.
    fileprivate func answer(_ task: WKURLSchemeTask) {
        let request = task.request
        guard let url = request.url else {
            refuse(task)
            return
        }
        if let probe {
            if url == probe.url {
                serve(task, probe.body, probe.headers)
            } else {
                if request.mainDocumentURL == probe.url { self.probe?.requests.append(url.absoluteString) }
                refuse(task)
            }
            return
        }
        guard let document, request.mainDocumentURL == document.url else {
            refuse(task)
            return
        }
        if url == document.url, !document.served {
            self.document?.served = true
            note("document \(url.path)")
            serve(task, document.body, document.headers)
        } else if url.scheme?.lowercased() == "cid", let answer = HTMLMail.inlineAnswer(to: url.absoluteString, from: document.inline) {
            note("picture \(url.absoluteString)")
            serve(task, answer.data, answer.headers)
        } else {
            refuse(task)
        }
    }

    private func serve(_ task: WKURLSchemeTask, _ data: Data, _ headers: [String: String]) {
        guard let url = task.request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            refuse(task)
            return
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private func refuse(_ task: WKURLSchemeTask) {
        note("refused \(task.request.url?.absoluteString ?? "")")
        task.didFailWithError(URLError(.resourceUnavailable))
    }

    /// The app's script reports that the page is parsed and prepared.
    fileprivate func received(_ message: WKScriptMessage) {
        guard message.world == world, message.frameInfo.isMainFrame, state == .loading,
              let body = message.body as? [String: Any], let document, body["token"] as? String == document.token else { return }
        guard let size = body["size"] as? [Double], size.count == 2 else {
            // Without the script nothing was made harmless on the page: it is not shown.
            fail(generation)
            return
        }
        present(scrollWidth: size[0], clientWidth: size[1])
    }
}

// MARK: - Navigation

extension MailWebController: WKNavigationDelegate {
    /// The view goes to one address only: the one the controller has just asked for. A click
    /// on a link is handed to the app; everything else ends here without a trace.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.allowsContentJavaScript = !options.contentScriptOff
        preferences.isLockdownModeEnabled = true
        let url = navigationAction.request.url
        if !options.decidesNavigation {
            decisionHandler(.allow, preferences)
            return
        }
        if let url, url == pendingURL, navigationAction.navigationType == .other, navigationAction.targetFrame?.isMainFrame == true {
            decisionHandler(.allow, preferences)
            return
        }
        note("cancelled \(url?.scheme ?? "")")
        decisionHandler(.cancel, preferences)
        if let url, navigationAction.navigationType == .linkActivated { clicked(url) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        if !options.decidesNavigation {
            decisionHandler(.allow)
            return
        }
        let url = navigationResponse.response.url
        let own = url != nil && (url == document?.url || url == probe?.url)
        decisionHandler(navigationResponse.isForMainFrame && own ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        pendingURL = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let probeNavigation, navigation === probeNavigation {
            finishProbe(loaded: true)
            return
        }
        guard let current = self.navigation, navigation === current else { return }
        if state == .shown {
            checkFit(rounds: 3)
        } else if state == .loading {
            // The script did not report by itself; run it once more, by hand. Its report, or
            // its absence when the watchdog comes round, decides.
            let generation = self.generation
            view.evaluateJavaScript(script, in: nil, in: world) { [weak self] result in
                if case .failure = result { self?.fail(generation) }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(navigation)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationFailed(navigation)
    }

    private func navigationFailed(_ navigation: WKNavigation?) {
        if let probeNavigation, navigation === probeNavigation {
            finishProbe(loaded: false)
        } else if let current = self.navigation, navigation === current {
            fail(generation)
        }
    }

    /// A web content process that died took the page with it. Nothing is loaded again by
    /// itself, and the next message has to prove the protections anew.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        note("terminated")
        preparation = nil
        if probeDone != nil { finishProbe(loaded: false) }
        fail(generation)
    }

    /// Only the ordinary check of a server's certificate goes ahead. No password, no client
    /// certificate and nothing from the keychain is ever offered.
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            note("challenge cancelled")
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func webView(_ webView: WKWebView, authenticationChallenge challenge: URLAuthenticationChallenge,
                 shouldAllowDeprecatedTLS decisionHandler: @escaping @MainActor (Bool) -> Void) {
        decisionHandler(false)
    }
}

// MARK: - Windows, panels, permissions

extension MailWebController: WKUIDelegate {
    /// No second web view, ever.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        note("window refused")
        return nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        completionHandler(nil)
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor () -> Void) {
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (Bool) -> Void) {
        completionHandler(false)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        completionHandler(nil)
    }
}
