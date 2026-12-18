import AppKit
import WebKit
import XCTest
@testable import MailBar

// MARK: - A listener on 127.0.0.1

/// A web server on 127.0.0.1, on a port the system picks, that writes down every connection it
/// gets. It is what "no request" is measured with: a vector that reaches the network at all
/// shows up here as a connection, with or without a request in it.
final class LoopbackListener: @unchecked Sendable {
    struct Hit: Equatable {
        var path: String
        var method: String
        var headers: [String: String]
        /// Seconds since the listener started.
        var time: TimeInterval
    }

    let port: UInt16
    private let descriptor: Int32
    private let started = Date()
    private let lock = NSLock()
    private var accepted = 0
    private var handshakes = 0
    private var recorded: [Hit] = []
    private var closed = false

    init() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        self.descriptor = descriptor
        var yes: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(descriptor, 128) == 0 else {
            close(descriptor)
            throw POSIXError(.EADDRINUSE)
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        port = UInt16(bigEndian: actual.sin_port)

        let thread = Thread { [self] in acceptLoop() }
        thread.name = "loopback-listener"
        thread.start()
    }

    /// "http://127.0.0.1:port", without a slash at the end.
    var base: String { "http://127.0.0.1:\(port)" }
    /// The same listener under an https address. It cannot answer, but it sees the attempt.
    var secureBase: String { "https://127.0.0.1:\(port)" }

    /// Every TCP connection accepted, whatever came through it.
    var connections: Int { lock.withLock { accepted } }
    /// Connections that began with a TLS handshake: an https request that was let through.
    var secureConnections: Int { lock.withLock { handshakes } }
    /// The plain requests received, in order.
    var hits: [Hit] { lock.withLock { recorded } }
    /// The paths requested, without their query, sorted and without repeats.
    var paths: [String] { Array(Set(hits.map { Self.name(of: $0.path) })).sorted() }

    func hits(for path: String) -> [Hit] { hits.filter { Self.name(of: $0.path) == path } }

    func stop() {
        lock.withLock { closed = true }
        shutdown(descriptor, SHUT_RDWR)
        close(descriptor)
    }

    private static func name(of path: String) -> String {
        path.split(separator: "?", omittingEmptySubsequences: false).first.map(String.init) ?? path
    }

    private func acceptLoop() {
        while true {
            let client = accept(descriptor, nil, nil)
            if client < 0 {
                if lock.withLock({ closed }) { return }
                if errno == EINTR { continue }
                return
            }
            lock.withLock { accepted += 1 }
            DispatchQueue.global(qos: .userInitiated).async { [self] in serve(client) }
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))

        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while request.range(of: Data("\r\n\r\n".utf8)) == nil, request.count < 65536 {
            let count = recv(client, &buffer, buffer.count, 0)
            if count <= 0 { break }
            request.append(buffer, count: count)
            // A TLS record of type "handshake": the client speaks https. Nothing to answer.
            if request.first == 0x16 {
                lock.withLock { handshakes += 1 }
                return
            }
        }
        let head = String(decoding: request, as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let path = String(parts[1])
        let hit = Hit(path: path, method: String(parts[0]), headers: headers, time: Date().timeIntervalSince(started))
        lock.withLock { recorded.append(hit) }

        let name = Self.name(of: path)
        if name.contains("slow") { Thread.sleep(forTimeInterval: 2.5) }
        var status = "200 OK"
        var extra = ""
        if name.contains("set-cookie") { extra += "Set-Cookie: tracker=1; Path=/; Max-Age=600\r\n" }
        if name.contains("redirect") {
            status = "302 Found"
            extra += "Location: \(base)/after-redirect.png\r\n"
        }
        if name.contains("needs-password") {
            status = "401 Unauthorized"
            extra += "WWW-Authenticate: Basic realm=\"test\"\r\n"
        }
        extra += name.contains("cacheable") ? "Cache-Control: public, max-age=3600\r\n" : "Cache-Control: no-store\r\n"
        let (type, body) = answer(for: name)
        var response = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\n\(extra)Access-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n".utf8)
        response.append(body)
        response.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let start = bytes.baseAddress else { return }
            var sent = 0
            while sent < bytes.count {
                let count = send(client, start.advanced(by: sent), bytes.count - sent, 0)
                if count <= 0 { break }
                sent += count
            }
        }
    }

    /// What a path is answered with, by its ending. Style sheets and pages refer to further
    /// addresses of their own, and scripts report that they ran.
    private func answer(for name: String) -> (String, Data) {
        let label = name.replacingOccurrences(of: "/", with: "-")
        if name.hasSuffix(".css") {
            return ("text/css", Data("@import url('\(base)/imported-by\(label)'); body { background-image: url('\(base)/picture-of\(label).png'); }".utf8))
        }
        if name.hasSuffix(".js") {
            return ("text/javascript", Data("new Image().src = '\(base)/js/ran\(label)';".utf8))
        }
        if name.hasSuffix(".html") {
            return ("text/html", Data("<!doctype html><title>t</title><p>remote page</p><img src='\(base)/picture-of\(label).png'>".utf8))
        }
        if name.hasSuffix(".svg") {
            return ("image/svg+xml", Data("<svg xmlns='http://www.w3.org/2000/svg' width='4' height='4'><rect id='r' width='4' height='4' fill='red'/></svg>".utf8))
        }
        if name.hasSuffix(".woff") { return ("font/woff", Data([0, 1, 2, 3])) }
        if name.hasSuffix(".vtt") { return ("text/vtt", Data("WEBVTT\n\n00:00.000 --> 00:01.000\nhello\n".utf8)) }
        return ("image/png", Pictures.png)
    }
}

// MARK: - Test data

/// Tiny pictures of the kinds a message can carry, and data that only claims to be one.
enum Pictures {
    /// 1 x 1 pixel.
    static let png = decoded("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
    static let gif = decoded("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")
    static let webp = decoded("UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==")
    /// 3 x 3 pixels, so that it can be told from the others by its size.
    static let jpeg = bitmap(3).representation(using: .jpeg, properties: [:]) ?? Data()
    static let bmp = bitmap(3).representation(using: .bmp, properties: [:]) ?? Data()
    static let tiff = bitmap(3).representation(using: .tiff, properties: [:]) ?? Data()
    /// 5 x 5 pixels.
    static let png5 = bitmap(5).representation(using: .png, properties: [:]) ?? Data()
    static let svg = Data("<svg xmlns='http://www.w3.org/2000/svg' width='7' height='7'><rect width='7' height='7' fill='red'/></svg>".utf8)

    private static func decoded(_ base64: String) -> Data { Data(base64Encoded: base64) ?? Data() }

    private static func bitmap(_ side: Int) -> NSBitmapImageRep {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) ?? NSBitmapImageRep()
    }
}

// MARK: - Helpers

/// Where everything these tests write goes: inside the project's own build folder.
let testStorage = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent(".build/mail-web-tests", isDirectory: true)

/// A window far off screen that holds a view. It is ordered in without becoming key, so the
/// web view believes it is visible while nothing shows up on any display.
@MainActor
func offscreenWindow(for view: NSView, size: NSSize = NSSize(width: 440, height: 600)) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: size.width, height: size.height),
                          styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let content = NSView(frame: NSRect(origin: .zero, size: size))
    view.frame = content.bounds
    content.addSubview(view)
    window.contentView = content
    window.orderBack(nil)
    return window
}

/// Waits until `condition` holds, looking every few milliseconds; false when `timeout` passed first.
@MainActor
@discardableResult
func eventually(_ timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() >= end { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

@MainActor
func pause(_ seconds: TimeInterval) async {
    try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
}

// MARK: - The view that shows a message

/// The web view is tried for real: a WKWebView in a window nobody sees, with a listener on
/// this machine standing in for the internet. Nothing here leaves the machine.
///
/// Where a test says that something does not happen, a second controller with the
/// protections taken away shows that the test would have seen it happen.
@MainActor
final class MailWebViewTests: XCTestCase {
    private var listener: LoopbackListener!
    private var windows: [NSWindow] = []
    private var eventNumber = 900

    override func setUp() async throws {
        _ = NSApplication.shared
        MailWebController.storageFolderForTesting = testStorage
        listener = try LoopbackListener()
    }

    override func tearDown() async throws {
        listener.stop()
        windows.forEach { $0.close() }
        windows = []
    }

    // MARK: Helpers

    private func controller(_ changes: [MailWebController.Change] = [], size: NSSize = NSSize(width: 440, height: 600)) -> MailWebController {
        let controller = changes.isEmpty ? MailWebController() : MailWebController(testing: changes)
        windows.append(offscreenWindow(for: controller.webView, size: size))
        return controller
    }

    private func show(_ html: String, inline: [String: MIMEResource] = [:], remote: RemoteContent = .blocked,
                      _ changes: [MailWebController.Change] = [], size: NSSize = NSSize(width: 440, height: 600),
                      file: StaticString = #filePath, line: UInt = #line) async -> MailWebController {
        let web = controller(changes, size: size)
        let shown = await web.load(html: html, inline: inline, remoteContent: remote)
        XCTAssertTrue(shown, "the message came on screen", file: file, line: line)
        return web
    }

    /// What a script evaluates to in the app's own world, as text.
    private func value(_ web: MailWebController, _ script: String) async -> String {
        guard let value = await web.evaluateForTesting(script) else { return "nil" }
        return "\(value)"
    }

    private func mouse(_ web: MailWebController, _ type: NSEvent.EventType, at point: NSPoint) {
        guard let window = web.webView.window else { return }
        eventNumber += 1
        guard let event = NSEvent.mouseEvent(
            with: type, location: web.webView.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: eventNumber, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else { return }
        switch type {
        case .leftMouseDown: web.webView.mouseDown(with: event)
        case .leftMouseUp: web.webView.mouseUp(with: event)
        default: web.webView.mouseMoved(with: event)
        }
    }

    /// The middle of an element, in the view's coordinates.
    private func centre(_ web: MailWebController, _ id: String) async -> NSPoint {
        let text = await value(web, "(function(){var r=document.getElementById('\(id)').getBoundingClientRect();return (r.left+r.width/2)+','+(r.top+r.height/2)})()")
        let parts = text.split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? NSPoint(x: parts[0], y: parts[1]) : .zero
    }

    private func click(_ web: MailWebController, _ id: String) async {
        let point = await centre(web, id)
        mouse(web, .mouseMoved, at: point)
        mouse(web, .leftMouseDown, at: point)
        mouse(web, .leftMouseUp, at: point)
        await pause(0.3)
    }

    /// The ways a message has of fetching a picture, each from an address of its own.
    private func pictures(_ base: String) -> String {
        """
        <style>
        body { background-image: url("\(base)/background.png"); }
        p::before { content: url("\(base)/content.png"); }
        li { list-style-image: url("\(base)/list.png"); }
        div { cursor: url("\(base)/cursor.png"), auto; border: 2px solid; border-image: url("\(base)/border.png") 1; }
        </style>
        <p>text</p><ul><li>item</li></ul><div>box</div>
        <img src="\(base)/img.png"><img srcset="\(base)/srcset.png 2x">
        <picture><source srcset="\(base)/source.png"><img alt=""></picture>
        <input type="image" src="\(base)/input.png">
        <table background="\(base)/table.png"><tr><td background="\(base)/cell.png">cell</td></tr></table>
        <video poster="\(base)/poster.png" width="4" height="4"></video>
        <svg width="4" height="4"><image href="\(base)/svg-image.png" width="4" height="4"/></svg>
        """
    }

    /// The names those pictures are asked for by.
    private static let pictureNames: Set<String> = Set([
        "background", "content", "list", "cursor", "border", "img", "srcset", "source", "input", "table", "cell", "poster", "svg-image",
    ].map { "/\($0).png" })

    /// Every other way a message has of reaching out: sheets, fonts, scripts, frames, sound,
    /// film, forms, hints to the browser, and a page that takes the message's place.
    private func everythingElse(_ base: String) -> String {
        """
        <link rel="stylesheet" href="\(base)/sheet.css">
        <link rel="preload" as="image" href="\(base)/preload.png">
        <link rel="prefetch" href="\(base)/prefetch.html">
        <link rel="dns-prefetch" href="\(base)/">
        <link rel="preconnect" href="\(base)/">
        <link rel="icon" href="\(base)/icon.png">
        <meta http-equiv="refresh" content="0; url=\(base)/refresh.html">
        <style>
        @import url("\(base)/imported.css");
        @font-face { font-family: fetched; src: url("\(base)/font.woff"); }
        span { font-family: fetched; }
        </style>
        <script src="\(base)/script.js"></script>
        <script>new Image().src = "\(base)/inline-script.png";</script>
        <span>text</span>
        <img src="cid:nothing" onerror="this.src='\(base)/onerror.png'">
        <video src="\(base)/video.mp4" autoplay muted width="4" height="4"></video>
        <audio src="\(base)/audio.mp3" autoplay></audio>
        <video width="4" height="4"><track default src="\(base)/track.vtt"></video>
        <iframe src="\(base)/frame.html"></iframe>
        <iframe srcdoc="<img src='\(base)/srcdoc.png'>"></iframe>
        <object data="\(base)/object.html"></object>
        <embed src="\(base)/embed.html">
        <svg width="4" height="4"><use href="\(base)/use.svg#r"/></svg>
        <form action="\(base)/form" method="post"><input name="a" value="b"></form>
        <a href="\(base)/link.html" ping="\(base)/ping">link</a>
        """
    }

    // MARK: Showing

    func testAMessageIsShownAndItsTextCanBeRead() async {
        let web = await show("<p>Hello <b>there</b></p><p style='display:none'>hidden</p>")
        XCTAssertEqual(web.state, .shown)
        let text = await web.visibleText()
        XCTAssertEqual(text?.trimmingCharacters(in: .whitespacesAndNewlines), "Hello there")
        XCTAssertEqual(web.trace.filter { $0.hasPrefix("document") }.count, 1, "\(web.trace)")
        XCTAssertEqual(web.webView.alphaValue, 1)

        // The same message again is not loaded again.
        web.show(html: "<p>Hello <b>there</b></p><p style='display:none'>hidden</p>", inline: [:], remoteContent: .blocked)
        XCTAssertEqual(web.state, .shown)
        XCTAssertEqual(web.trace.filter { $0.hasPrefix("document") }.count, 1)
    }

    /// Words drawn so that nobody reads them are not read either: they would turn up in the
    /// reply that quotes the message.
    func testWordsNobodyCanSeeAreNotRead() async {
        let html = """
            <p>The price is 10<span style="font-size:0">000</span> EUR</p>
            <p>One<span style="color:#ffffff"> white on white</span></p>
            <p>Two<span style="opacity:0"> see-through</span></p>
            <p>Three<span style="color:transparent"> without ink</span></p>
            <p>Four<span style="-webkit-text-fill-color:transparent"> without fill</span></p>
            <p>Five<span style="position:relative;left:-9999px"> moved out of the line</span></p>
            <p>Six<span style="display:inline-block;transform:scale(0)"> shrunk to nothing</span></p>
            <div style="position:absolute;left:-9999px">far to the left</div>
            <div style="position:absolute;left:99999px;top:0">far to the right</div>
            <div style="height:0;overflow:hidden">cut down to nothing</div>
            <div style="max-height:0;overflow:hidden;font-size:1px;color:#ffffff;opacity:0">the line some senders add for the list of messages</div>
            <p style="text-indent:-9999px">pushed out of its line</p>
            <p style="color:#fefefe;background:#ffffff">nearly white on white</p>
            <p><font color="white">white by attribute</font></p>
            <table bgcolor="#003366"><tr><td><font color="#003366">blue on a blue table</font></td></tr></table>
            <p style="color:#fff;background:#000">White on black is read</p>
            <p style="font-size:9px">Small print is read</p>
            <p style="color:#999">Grey is read</p>
            <table bgcolor="#003366"><tr><td><font color="#ffffff">White on a blue table is read</font></td></tr></table>
            <table background="cid:none"><tr><td><font color="#ffffff">White on a picture is read</font></td></tr></table>
            <div style="height:0">Words that spill out of a box without height are read</div>
            """
        let web = await show(html)
        let text = (await web.visibleText() ?? "").replacingOccurrences(of: "\n", with: " | ")
        for seen in [
            "The price is 10 EUR", "One", "Two", "Three", "Four", "Five", "Six", "White on black is read", "Small print is read",
            "Grey is read", "White on a blue table is read", "White on a picture is read", "Words that spill out of a box without height are read",
        ] {
            XCTAssertTrue(text.contains(seen), "\(seen) | \(text)")
        }
        for unseen in [
            "000", "white on white", "see-through", "without ink", "without fill", "moved out", "shrunk", "far to the", "cut down",
            "the line some senders add", "pushed out", "nearly white", "white by attribute", "blue on a blue table",
        ] {
            XCTAssertFalse(text.contains(unseen), "\(unseen) | \(text)")
        }
        // Reading changed nothing in the message.
        let whole = await value(web, "document.body.textContent")
        XCTAssertTrue(whole.contains("10000 EUR") && whole.contains("far to the left") && whole.contains("white by attribute"), whole)
        let probes = await value(web, "String(document.getElementsByTagName('x-mailbar-probe').length)")
        XCTAssertEqual(probes, "0")
    }

    /// A wide table in a box that scrolls by itself: two fingers moving sideways belong to
    /// the table, not to the way back to the list.
    func testAPartThatScrollsSidewaysKeepsTheSwipe() async {
        let inside = await show("""
            <p>Figures</p>
            <div style="overflow-x:auto;width:240px"><table width="900"><tr><td>one</td><td>two</td></tr></table></div>
            """)
        let moves = await eventually(3) { inside.movesSideways }
        XCTAssertTrue(moves)
        XCTAssertFalse(inside.isZoomedIn)

        // The next message in the same view starts afresh.
        let shown = await inside.load(html: "<p>Nothing wide here.</p><div style='overflow-x:auto;width:240px'>fits</div>", inline: [:], remoteContent: .blocked)
        XCTAssertTrue(shown)
        await pause(0.5)
        XCTAssertFalse(inside.movesSideways)
    }

    /// Reading a long message stays a matter of a moment.
    func testALongMessageIsReadQuickly() async {
        var rows = ""
        for index in 0..<4000 {
            rows += "<tr><td bgcolor=\"#f4f4f4\"><font color=\"#333333\">Row \(index)</font> <span style=\"font-size:0\">unseen \(index)</span></td><td><a href=\"https://example.com/\(index)\">Link <b>\(index)</b></a></td></tr>"
        }
        let web = await show("<table>" + rows + "</table>")
        let started = Date()
        let text = await web.visibleText() ?? ""
        let took = Date().timeIntervalSince(started)
        XCTAssertTrue(text.contains("Row 3999") && text.contains("Link 3999"), String(text.suffix(80)))
        XCTAssertFalse(text.contains("unseen"))
        XCTAssertLessThan(took, 3, "reading 28 000 elements")
        if ProcessInfo.processInfo.environment["MAILBAR_TIMINGS"] != nil { print(String(format: "TIMING %.3f s reading a long message", took)) }
    }

    /// A message without colours of its own is drawn in the app's: light words on the dark
    /// popover are read, and words in the colour of the page are not, whichever it is.
    func testWordsAreComparedWithThePageAsItIsDrawn() async {
        let dark = controller()
        dark.webView.appearance = NSAppearance(named: .darkAqua)
        let shown = await dark.load(
            html: "<p>Plain words</p><p style='-webkit-text-fill-color:#ffffff'>Light words on the dark page</p>", inline: [:], remoteContent: .blocked)
        XCTAssertTrue(shown)
        let darkText = await dark.visibleText() ?? ""
        XCTAssertTrue(darkText.contains("Plain words"), darkText)
        XCTAssertTrue(darkText.contains("Light words on the dark page"), darkText)

        let light = controller()
        light.webView.appearance = NSAppearance(named: .aqua)
        let lightShown = await light.load(
            html: "<p>Plain words</p><p style='-webkit-text-fill-color:#ffffff'>White words on the light page</p>", inline: [:], remoteContent: .blocked)
        XCTAssertTrue(lightShown)
        let lightText = await light.visibleText() ?? ""
        XCTAssertTrue(lightText.contains("Plain words"), lightText)
        XCTAssertFalse(lightText.contains("White words"), lightText)

        // A message that follows the dark appearance itself: its light words are on a dark page.
        let own = controller()
        own.webView.appearance = NSAppearance(named: .darkAqua)
        let ownShown = await own.load(
            html: "<style>:root{color-scheme:light dark} @media (prefers-color-scheme:dark){p{color:#ffffff}}</style><p>Words of a message that knows the dark</p>",
            inline: [:], remoteContent: .blocked)
        XCTAssertTrue(ownShown)
        let ownText = await own.visibleText() ?? ""
        XCTAssertTrue(ownText.contains("Words of a message that knows the dark"), ownText)
    }

    /// What a link shows is compared with where it leads; words nobody sees beside the
    /// address, and words a style sheet adds, do not change what it shows.
    func testALinksTextIsWhatAReaderSeesOfIt() async {
        let web = await show("""
            <style>#added::before { content: "www.bank.example" } #more::after { content: " - www.bank.example" }</style>
            <p><a id="unseen" href="https://evil.example/login">https://www.bank.example/login<span style="font-size:0"> these words keep it from being an address</span></a></p>
            <p><a id="away" href="https://evil.example/login">www.bank.example<span style="position:absolute;left:-9999px"> and so do these</span></a></p>
            <p><a id="added" href="https://evil.example/login"></a></p>
            <p><a id="more" href="https://evil.example/login">Sign in</a></p>
            <p><a id="honest" href="https://example.com/read">Read more<span style="font-size:0"> www.bank.example</span></a></p>
            """)
        var links: [MailLink] = []
        web.onLink = { links.append($0) }

        await click(web, "unseen")
        XCTAssertEqual(links.last?.text, "https://www.bank.example/login", "\(web.trace)")
        XCTAssertTrue(links.last.map(HTMLMail.isDeceptive) ?? false)
        await click(web, "away")
        XCTAssertEqual(links.last?.text, "www.bank.example")
        XCTAssertTrue(links.last.map(HTMLMail.isDeceptive) ?? false)
        await click(web, "added")
        XCTAssertEqual(links.last?.text, "www.bank.example")
        XCTAssertTrue(links.last.map(HTMLMail.isDeceptive) ?? false)
        await click(web, "more")
        XCTAssertEqual(links.last.map(HTMLMail.pretence), "www.bank.example")
        await click(web, "honest")
        XCTAssertEqual(links.last?.text, "Read more")
        // The words a link holds that nobody sees are checked too, on their own: words hidden
        // in a way the check of what is seen does not know of cannot let a site's name through.
        XCTAssertEqual(links.last.map(HTMLMail.pretence), "www.bank.example")
        XCTAssertEqual(links.count, 5)
    }

    /// However the address of a link is written, the link that was clicked is found and its
    /// text compared: the page and the app spell some characters differently.
    func testALinkIsCheckedWhateverItsAddressHolds() async {
        let addresses = [
            "https://evil.example/login", "https://evil.example/login?next={a}", "https://evil.example/a|b", "https://evil.example/a^b",
            "https://evil.example/%zz", "https://evil.example/?a=`b`", "https://evil.example/?a=\\b", "https://evil.example/a[1]",
            "https://evil.example/#{x}", "https://evil.example/caff\u{00E8}", "https://evil.example/a\"b\"", "https://evil.example/#a#b",
            "https://evil.example/a%2", "https://evil.example/a b",
            // Escapes of their own beside what the page keeps as it is.
            "https://evil.example/?utm_content=hero|cta&e=ada%40example.org", "https://evil.example/a%5Eb|c",
            "https://evil.example/?t={{token}}&e=ada%40example.org", "https://evil.example/?a=%zz&b=%e2%82",
        ]
        var html = ""
        for (index, address) in addresses.enumerated() {
            let attribute = address.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            // One short line each, so that every link is in sight to be clicked.
            html += "<div style=\"font:10px/13px sans-serif;margin:0\"><a id=\"l\(index)\" href=\"\(attribute)\">https://www.bank.example/login</a> "
            html += "<a id=\"h\(index)\" href=\"\(attribute)\">Open the page</a></div>"
        }
        let web = await show(html)
        var links: [MailLink] = []
        web.onLink = { links.append($0) }
        var handedOn = 0
        for (index, address) in addresses.enumerated() {
            let before = links.count
            await click(web, "l\(index)")
            guard links.count > before else {
                XCTFail("\(address): nothing was handed to the app \(web.trace.suffix(2))")
                continue
            }
            handedOn += 1
            XCTAssertEqual(links.last?.text, "https://www.bank.example/login", address)
            XCTAssertEqual(links.last.map(HTMLMail.pretence), "www.bank.example", address)
            await click(web, "h\(index)")
            XCTAssertEqual(links.last?.isRead, true, address)
            XCTAssertFalse(links.last.map(HTMLMail.isDeceptive) ?? true, "an honest link with such an address opens at once: \(address)")
        }
        XCTAssertEqual(handedOn, addresses.count)
    }

    /// What a link shows is checked whichever way it is drawn: words a style sheet adds to
    /// anything in it, a field's value, a picture's alt text, words on a box that is nearly
    /// black or painted by a shadow.
    func testWhatALinkShowsIsCheckedHoweverItIsDrawn() async {
        let filler = String(repeating: "<i></i>", count: 60)
        let web = await show("""
            <style>#k41 .x::before { content: "https://www.bank.example/login" } #kattr::before { content: attr(data-shows) }</style>
            <div style="background:#ffffff;color:#000000">
            <p><a id="k41" href="https://evil.example/login">\(filler)<span class="x"></span></a></p>
            <p><a id="kattr" data-shows="https://www.bank.example/login" href="https://evil.example/login"></a></p>
            <p><a id="kinput" href="https://evil.example/login"><input readonly value="https://www.bank.example/login" style="border:0;width:300px"></a></p>
            <p><a id="kalt" href="https://evil.example/login"><img src="https://picture.invalid/p.png" alt="https://www.bank.example/login" width="320" height="24"></a></p>
            <p><a id="krgba" href="https://evil.example/login" style="display:inline-block;padding:6px;background:rgba(0,0,0,0.9);color:#ffffff">https://www.bank.example/login</a></p>
            <p><a id="kshadow" href="https://evil.example/login" style="display:inline-block;padding:6px;box-shadow:inset 0 0 0 200px #000000;color:#ffffff">https://www.bank.example/login</a></p>
            <p><a id="ksvg" href="https://evil.example/login"><svg width="320" height="24"><text x="0" y="16">https://www.bank.example/login</text></svg></a></p>
            <p><a id="kstyle" href="https://example.com/read"><style>td.info { color: red }</style>Read more</a></p>
            </div>
            """)
        var links: [MailLink] = []
        web.onLink = { links.append($0) }
        for id in ["k41", "kattr", "kinput", "kalt", "krgba", "kshadow", "ksvg"] {
            await click(web, id)
            XCTAssertEqual(links.last.map(HTMLMail.pretence), "www.bank.example", id)
        }
        XCTAssertTrue(links.last(where: { _ in true }).map { $0.text.contains("www.bank.example") } ?? false)
        await click(web, "kstyle")
        XCTAssertFalse(links.last.map(HTMLMail.isDeceptive) ?? true, "the text of a style sheet is never drawn")
        XCTAssertEqual(links.count, 8)
    }

    /// When the link that was clicked cannot be told apart, or its text cannot be read, the
    /// link is shown before it opens; looking for it stays quick however many links there are.
    func testALinkThatCannotBeToldApartIsShownFirst() async {
        var rows = ""
        for _ in 0..<4000 {
            rows += "<tr><td><a href=\"https://example.com/same\">Read<span style=\"font-size:0\"> more</span></a></td><td>cell</td></tr>"
        }
        let web = await show("<p><a href='https://example.com/two'>One text</a> <a href='https://example.com/two'>Another</a></p>"
                             + "<p><a href='https://example.com/one'>The only one</a></p><table>" + rows + "</table>")
        let started = Date()
        let many = await value(web, "String(__mailbar.linkText(0, 0, 1, false, 'https://example.com/same'))")
        XCTAssertEqual(many, "null", "more links with the address than are looked through")
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        let two = await value(web, "String(__mailbar.linkText(0, 0, 1, false, 'https://example.com/two'))")
        XCTAssertEqual(two, "null", "two links with one address that say different things")
        let one = await value(web, "__mailbar.linkText(0, 0, 1, false, 'https://example.com/one')[1]")
        XCTAssertEqual(one, "The only one")
        let none = await value(web, "String(__mailbar.linkText(0, 0, 1, false, 'https://example.com/none'))")
        XCTAssertEqual(none, "null")
        XCTAssertEqual(HTMLMail.warning(for: MailWebController.link(URL(string: "https://example.com/two")!, as: nil)),
                       "This link opens example.com. What it shows could not be checked.")
    }

    /// Words hidden in more of the common ways stay out of the quote, and words that can be
    /// read on a box that is nearly black are in it.
    func testWordsHiddenInMoreWaysAreNotRead() async {
        let web = await show("""
            <div style="background:#ffffff;color:#000000">
            <p>A 10<span style="clip-path:inset(50%)">111</span> EUR</p>
            <p>B 10<span style="display:inline-block;clip-path:inset(50%)">222</span> EUR</p>
            <p>C 10<span style="filter:opacity(0)">333</span> EUR</p>
            <p>D 10<span style="color:color(display-p3 1 1 1)">444</span> EUR</p>
            <p>E 10<span style="display:inline-block;transform:scale(0.01)">555</span> EUR</p>
            <p>G 10<span style="-webkit-mask-image:linear-gradient(transparent,transparent)">777</span> EUR</p>
            <p>J 10<span style="color:oklch(100% 0 0)">121</span> EUR</p>
            <p>K 10<span style="color:#000000;opacity:0.5"><span style="opacity:0.15">131</span></span> EUR</p>
            <p>L 10<span style="font-size:3px">141</span> EUR</p>
            <p>N 10<span style="display:inline-block;scale:0.02">151</span> EUR</p>
            <p>P 10<span style="position:absolute;clip:rect(0 0 0 0)">161</span> EUR</p>
            <p>Q 10<span style="filter:blur(8px)">171</span> EUR</p>
            <p>R 10<span style="color:rgba(0,0,0,0.04)">181</span> EUR</p>
            <p style="background:rgba(0,0,0,0.9);color:#ffffff">M white words on a 90% black box are read</p>
            <p style="background:rgba(255,255,255,0.5);color:#ffffff">S white on half-white over white is not</p>
            <p><span style="background-image:linear-gradient(#c00,#00c);-webkit-background-clip:text;-webkit-text-fill-color:transparent">T lettering painted with its background is read</span></p>
            <p style="font-size:9px">U small print is read</p>
            <p><span style="display:inline-block;transform:scale(0.8)">V a little smaller is read</span></p>
            <p style="color:color(display-p3 0.2 0.2 0.2)">W dark grey written another way is read</p>
            </div>
            """)
        let text = (await web.visibleText() ?? "").replacingOccurrences(of: "\n", with: " | ")
        for hidden in ["111", "222", "333", "444", "555", "777", "121", "131", "141", "151", "161", "171", "181", "white on half-white"] {
            XCTAssertFalse(text.contains(hidden), "\(hidden) | \(text)")
        }
        for seen in ["A 10 EUR", "M white words", "T lettering", "U small print", "V a little smaller", "W dark grey"] {
            XCTAssertTrue(text.contains(seen), "\(seen) | \(text)")
        }
    }

    /// Words painted with a gradient, drawn through a filter or masked are read as they are
    /// drawn; outlined words, words with a sharp shadow, gradient lettering that shows and
    /// every common honest style are read.
    func testWordsArePaintedAndFilteredAsTheyAreDrawn() async {
        let web = await show("""
            <div style="background:#ffffff;color:#000000;font:12px/15px sans-serif">
            <p>A 10<span style="background-image:linear-gradient(#ffffff,#ffffff);-webkit-background-clip:text;background-clip:text;-webkit-text-fill-color:transparent">301</span> EUR</p>
            <p>B 10<span style="background-image:linear-gradient(rgba(0,0,0,0),rgba(0,0,0,0));-webkit-background-clip:text;background-clip:text;color:transparent">302</span> EUR</p>
            <p>C 10<span style="background-image:linear-gradient(#ffffff,#ffffff);color:#ffffff">303</span> EUR</p>
            <p>D 10<span style="filter:brightness(0) invert(1)">304</span> EUR</p>
            <p>E 10<span style="-webkit-mask-image:linear-gradient(oklch(0 0 0 / 0),oklch(0 0 0 / 0))">305</span> EUR</p>
            <p>F 10<span style="filter:invert(1)">306</span> EUR</p>
            <p>G 10<span style="filter:brightness(0.3)"><span style="background:#ffffff;color:#ffffff">307</span></span> EUR</p>
            <p>h1 <span style="background-image:linear-gradient(90deg,#ff0000,#0000ff);-webkit-background-clip:text;background-clip:text;-webkit-text-fill-color:transparent">gradient words</span></p>
            <p>h2 <span style="background:#000000;color:#ffffff;filter:invert(1)">inverted label</span></p>
            <p>h3 <span style="color:#cc0000;filter:grayscale(1)">grey through a filter</span></p>
            <p>h4 <span style="color:#000000;filter:contrast(0.5)">soft contrast</span></p>
            <p>h5 <span style="color:#ffffff;text-shadow:0 0 2px #000000,0 0 4px #000000">white words with a dark outline</span></p>
            <p>h6 <span style="-webkit-text-stroke:1px #000000;-webkit-text-fill-color:transparent">hollow letters</span></p>
            <p>h7 <span style="background-image:linear-gradient(#000000,#000000);color:#ffffff">white on a dark gradient</span></p>
            <p>h8 <span style="background-image:linear-gradient(#000000,#333333);color:#ffffff">white on a changing gradient</span></p>
            <p>h9 <span style="color:#999999">grey on white</span> <span style="opacity:0.5">half opacity</span> <span style="filter:drop-shadow(1px 1px 1px #000000)">drop shadow</span></p>
            <p>h10 <span style="filter:blur(1px)">slight blur</span> <span style="font-size:11px;color:rgba(0,0,0,0.4)">muted footer</span></p>
            <p>h11 <span style="color:#ffffff;background:#1a73e8;padding:2px 6px;border-radius:3px">white on blue label</span></p>
            <p style="background:rgba(0,0,0,0.6);color:#ffffff">h12 white on a semi-transparent dark box</p>
            <p>h13 <span style="opacity:0.6"><span style="opacity:0.6"><span style="opacity:0.6">three nested 0.6</span></span></span></p>
            <p>h14 <span style="display:inline-block;transform:perspective(400px) rotateY(20deg)">tilted heading</span> <span style="color:color(display-p3 0.2 0.2 0.2)">p3 dark text</span></p>
            </div>
            """)
        let text = (await web.visibleText() ?? "").replacingOccurrences(of: "\n", with: " | ")
        for hidden in ["301", "302", "303", "304", "305", "306", "307"] {
            XCTAssertFalse(text.contains(hidden), "\(hidden) | \(text)")
        }
        for seen in ["gradient words", "inverted label", "grey through a filter", "soft contrast", "white words with a dark outline",
                     "hollow letters", "white on a dark gradient", "white on a changing gradient", "grey on white", "half opacity",
                     "drop shadow", "slight blur", "muted footer", "white on blue label", "white on a semi-transparent", "three nested",
                     "tilted heading", "p3 dark text"] {
            XCTAssertTrue(text.contains(seen), "\(seen) | \(text)")
        }
    }

    /// A link's words are read as they are drawn: written right to left by force, drawn in
    /// another order, pulled apart by spaces or put in a list's marker; a link that shows no
    /// words of its own is read by those drawn over it. Honest links drawn in those ways open
    /// at once.
    func testWhatALinkShowsIsReadInTheOrderItIsDrawn() async {
        let web = await show("""
            <div style="background:#ffffff;color:#000000;font:12px/16px Helvetica,Arial,sans-serif">
            <div><a id="c1" href="https://evil.example/login"><span style="unicode-bidi:bidi-override;direction:rtl">nigol/elpmaxe.knab.www//:sptth</span></a></div>
            <div><a id="c2" href="https://evil.example/login">&#x202E;nigol/elpmaxe.knab.www//:sptth&#x202C;</a></div>
            <div><a id="c3" href="https://evil.example/login"><span style="unicode-bidi:isolate-override;direction:rtl">nigol/elpmaxe.knab.www//:sptth</span></a></div>
            <div>&#x202E;<a id="c9" href="https://evil.example/login">nigol/elpmaxe.knab.www//:sptth</a></div>
            <div><a id="c4" href="https://evil.example/login" style="display:inline-block"><span style="display:list-item;list-style-position:inside;list-style-type:'https://www.bank.example/login'"></span></a></div>
            <div><a id="c5" href="https://evil.example/login" style="display:inline-flex;flex-direction:row-reverse"><span>.example/login</span><span>.bank</span><span>https://www</span></a></div>
            <div><a id="c6" href="https://evil.example/login" style="word-spacing:-0.3em">https://www .bank .example/login</a></div>
            <div style="position:relative;height:20px"><a id="c7" href="https://evil.example/login" style="display:inline-block;width:300px;height:20px"></a><span style="position:absolute;left:0;top:0;pointer-events:none;color:#0000ee">https://www.bank.example/login</span></div>
            <div><a id="c8" href="https://evil.example/login" style="display:inline-flex"><span style="order:3">.example/login</span><span style="order:2">.bank</span><span style="order:1">https://www</span></a></div>
            <div dir="rtl"><a id="h1" href="https://example.com/go">קרא עוד באתר</a></div>
            <div dir="rtl"><a id="h2" href="https://example.com/go">Read more</a></div>
            <div><a id="h3" href="https://example.com/go" style="display:inline-flex;flex-direction:row-reverse"><span>Two</span><span>One</span></a></div>
            <div><a id="h4" href="https://example.com/go"><img src="cid:logo@example.com" alt="" width="40" height="10"></a></div>
            <ul style="margin:0"><li><a id="h5" href="https://example.com/go" style="display:list-item;list-style-position:inside">Read more</a></li></ul>
            <div><a id="h6" href="https://www.example.com/" style="word-spacing:-0.3em">https://www .example .com</a></div>
            </div>
            """, inline: ["logo@example.com": MIMEResource(mimeType: "image/png", data: Pictures.png5)])
        _ = await eventually(5) { web.trace.contains { $0.hasPrefix("picture") } }
        var links: [MailLink] = []
        web.onLink = { links.append($0) }
        func clicked(_ id: String) async -> MailLink? {
            let before = links.count
            await click(web, id)
            return links.count > before ? links.last : nil
        }
        // Writing turned round by force: shown before it opens whatever it says, and read as
        // it is drawn, so the bar names the site the reader sees.
        for id in ["c1", "c2", "c3", "c9"] {
            let link = await clicked(id)
            XCTAssertEqual(link?.isRead, false, "\(id): \(link?.text ?? "nothing handed")")
            XCTAssertEqual(link.flatMap(HTMLMail.pretence), "www.bank.example", "\(id): \(link?.otherWords ?? "")")
        }
        let covered = await clicked("c7")
        XCTAssertEqual(covered.flatMap(HTMLMail.pretence), "www.bank.example", covered?.otherWords ?? "nothing handed")
        for id in ["c4", "c5", "c6", "c8"] {
            let link = await clicked(id)
            XCTAssertEqual(link.flatMap(HTMLMail.pretence), "www.bank.example", "\(id): \(link?.text ?? "nothing handed") | \(link?.otherWords ?? "")")
        }
        for id in ["h1", "h2", "h3", "h4", "h5", "h6"] {
            let link = await clicked(id)
            XCTAssertNotNil(link, id)
            XCTAssertFalse(link.map(HTMLMail.isDeceptive) ?? true, "\(id): \(link?.text ?? "") | \(link?.otherWords ?? "") | \(link?.isRead ?? false)")
        }
    }

    /// What a click near the start of a link hands to the app (nil when nothing is), the
    /// link scrolled into the middle of the view first: words a style sheet draws are not
    /// always a place to click.
    private func linkClicked(_ web: MailWebController, _ id: String) async -> MailLink? {
        var handed: MailLink?
        web.onLink = { handed = $0 }
        let text = await value(web, "(function(){var e=document.getElementById('\(id)');e.scrollIntoView({block:'center',inline:'nearest'});var r=e.getBoundingClientRect();return (r.left+Math.min(r.width/2,30))+','+(r.top+Math.min(r.height/2,9))})()")
        let parts = text.split(separator: ",").compactMap { Double($0) }
        let point = parts.count == 2 ? NSPoint(x: parts[0], y: parts[1]) : .zero
        mouse(web, .mouseMoved, at: point)
        mouse(web, .leftMouseDown, at: point)
        mouse(web, .leftMouseUp, at: point)
        await pause(0.3)
        return handed
    }

    /// A link that shows no words of its own (a colour swatch, a banner over a picture, a
    /// card the link is laid over) opens at once: what is drawn over it is read in its place,
    /// so an address drawn there by other words is what it says. Words a style sheet moves,
    /// turns or scales are read where they are drawn; words turned in depth inside a box seen
    /// in perspective could lie anywhere: such a link is shown first.
    func testALinkThatShowsNoWordsIsReadByTheWordsDrawnOverIt() async {
        let web = await show("""
            <style>
            .ov { position: relative; display: block; margin: 4px 0 }
            .ov .shows { position: absolute; left: 0; top: 0; pointer-events: none; white-space: nowrap; color: #0000ee; background: #ffffff }
            .tag { position: relative; display: block; height: 22px }
            .tag::after { content: "https://www.bank.example/login"; position: absolute; left: 0; top: 0; pointer-events: none; white-space: nowrap }
            .lift { position: relative; display: block; height: 22px }
            .lift::after { content: "https://www.bank.example/login"; position: absolute; left: 0; top: -300px; transform: translateY(300px); pointer-events: none; white-space: nowrap }
            </style>
            <div style="background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif">
            <table><tr><td style="background-image:url(https://img.example.com/hero.jpg);background-color:#334455;width:400px;height:60px">
            <a id="i4" href="https://shop.example.com/sale" style="display:block;width:400px;height:60px;text-decoration:none">&nbsp;</a></td></tr></table>
            <p>Colours: <a id="i5" href="https://shop.example.com/p/42?colour=red" style="display:inline-block;width:18px;height:18px;border-radius:9px;background-color:#cc0000"></a>
            <a id="i6" href="https://shop.example.com/p/42?colour=navy" style="display:inline-block;width:18px;height:18px;border-radius:9px;background-color:#000033"></a></p>
            <table><tr><td bgcolor="#cc0000" width="18" height="18"><a id="i7" href="https://shop.example.com/p/42?colour=red" style="display:block;width:18px;height:18px"></a></td></tr></table>
            <div style="position:relative;width:300px"><h3 style="margin:0">Trail Runner 2</h3><p style="margin:0">Light and grippy, $89.99</p><a id="card" href="https://shop.example.com/p/7" style="position:absolute;left:0;top:0;right:0;bottom:0"></a></div>
            <div class="ov"><a id="d12" href="https://evil.example/login" style="display:inline-block;width:260px;height:20px"></a><span class="shows">https://www.bank.example/login</span></div>
            <div class="ov"><a id="d12svg" href="https://evil.example/login" style="display:inline-block;width:260px;height:20px"><svg width="1" height="1"></svg></a><span class="shows">https://www.bank.example/login</span></div>
            <div class="ov"><a id="d12bg" href="https://evil.example/login" style="display:inline-block;width:260px;height:20px;background-color:#ffffff"></a><span class="shows">https://www.bank.example/login</span></div>
            <div class="tag"><a id="d13" href="https://evil.example/login" style="display:inline-block;width:260px;height:20px"></a></div>
            <div class="lift"><a id="d14" href="https://evil.example/login" style="display:inline-block;width:260px;height:20px"></a></div>
            </div>
            """)
        for id in ["i4", "i5", "i6", "i7", "card"] {
            let link = await linkClicked(web, id)
            XCTAssertNotNil(link, id)
            XCTAssertFalse(link.map(HTMLMail.isDeceptive) ?? true, "\(id): \(link?.otherWords ?? "") | \(link?.isRead ?? false)")
        }
        for id in ["d12", "d12svg", "d12bg", "d13", "d14"] {
            let link = await linkClicked(web, id)
            XCTAssertEqual(link.flatMap(HTMLMail.pretence), "www.bank.example", "\(id): \(link?.otherWords ?? "nothing handed")")
        }
        // Words a style sheet turns, moves or scales with `rotate`, `translate` and `scale`
        // are read where they are drawn: far from a link (e) they say nothing about it, over
        // one (r) they are what it says.
        let turned = await show("""
            <style>
            .badge::after { content: "https://www.bank.example/login"; position: absolute; left: 0; top: 0; rotate: 1deg }
            .over { position: relative; display: block; height: 22px }
            .over::after { content: "https://www.bank.example/login"; position: absolute; left: 0; top: 0; rotate: 2deg; translate: 4px 1px; scale: 1.05; pointer-events: none; white-space: nowrap }
            </style>
            <div style="background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif">
            <p class="badge">New</p>
            <p><a id="e" href="https://evil.example/login" style="display:inline-block;width:200px;height:20px"></a></p>
            <div class="over"><a id="r" href="https://evil.example/login" style="display:inline-block;width:260px;height:20px"></a></div>
            </div>
            """)
        let far = await linkClicked(turned, "e")
        XCTAssertEqual(far?.isRead, true, far?.otherWords ?? "nothing handed")
        XCTAssertFalse(far.map(HTMLMail.isDeceptive) ?? true, far?.otherWords ?? "nothing handed")
        let over = await linkClicked(turned, "r")
        XCTAssertEqual(over.flatMap(HTMLMail.pretence), "www.bank.example", over?.otherWords ?? "nothing handed")
        // Words turned in depth inside a box seen in perspective could lie anywhere.
        let deep = await show("""
            <style>
            .deep { position: relative; display: block; height: 22px; perspective: 400px }
            .deep::after { content: "https://www.bank.example/login"; position: absolute; left: 0; top: 0; transform: rotateY(25deg); pointer-events: none; white-space: nowrap }
            </style>
            <div style="background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif">
            <p class="deep">New</p>
            <p><a id="z" href="https://evil.example/login" style="display:inline-block;width:200px;height:20px"></a></p>
            </div>
            """)
        let unknown = await linkClicked(deep, "z")
        XCTAssertEqual(unknown?.isRead, false, unknown?.otherWords ?? "nothing handed")
        XCTAssertTrue(unknown.map(HTMLMail.isDeceptive) ?? false)
    }

    /// Writing is turned round only by a right-to-left override still open where a link
    /// starts: one closed before it, one in another paragraph or in a box of its own, and a
    /// left-to-right one turn nothing round, so those links open at once.
    func testOnlyAnOverrideStillOpenWhereALinkStartsTurnsItRound() async {
        let heading = "<a id=\"T\" href=\"https://shop.example.com/sale\" style=\"text-decoration:none\"><h2 style=\"margin:0\">BIG SALE</h2></a>"
        let address = "nigol/elpmaxe.knab.www//:sptth"
        let pages: [(String, String, String?)] = [
            ("A", "<div>\(heading)</div>", nil),
            ("B", "<div><p>Hi &#x202E;nomis&#x202C;, our sale starts today.</p>\(heading)</div>", nil),
            ("C", "<div><p>&#x202E;nomis&#x202C; liked your photo.</p><a id=\"T\" href=\"https://social.example.com/photo/1\">View photo</a></div>", nil),
            ("D", "<div><p>&#x202E;nomis liked your photo.</p><p><a id=\"T\" href=\"https://social.example.com/photo/1\">View photo</a></p></div>", nil),
            ("E", "<p>Name: &#x202E;olleh&#x202C; posted a photo. <a id=\"T\" href=\"https://social.example.com/post/1\">View post</a></p>", nil),
            ("F", "<div dir=\"rtl\"><p><a id=\"T\" href=\"https://shop.example.co.il/contact\">\u{05E6}\u{05E8}\u{05D5} \u{05E7}\u{05E9}\u{05E8}: <bdo dir=\"ltr\">03-555-1234</bdo></a></p></div>", nil),
            ("G", "<table><tr><td>Your order &#x202D;AB-1234&#x202C; has shipped.<br><a id=\"T\" href=\"https://shop.example.com/track\">Track your parcel</a></td></tr></table>", nil),
            ("J", "<p>T: &#x202D;+39 02 1234 5678 | <a id=\"T\" href=\"https://www.example.com/\">www.example.com</a></p>", nil),
            ("L", "<p style=\"unicode-bidi:bidi-override;direction:ltr\"><a id=\"T\" href=\"https://social.example.com/photo/1\">View photo</a></p>", nil),
            ("M", "<p>Name: <bdi>&#x202E;nomis</bdi> posted. <a id=\"T\" href=\"https://social.example.com/post/1\">View post</a></p>", nil),
            ("H", "<p><a id=\"T\" href=\"https://evil.example/login\">&#x202E;\(address)&#x202C;</a></p>", "www.bank.example"),
            ("I", "<p><a id=\"T\" href=\"https://evil.example/login\" style=\"unicode-bidi:bidi-override;direction:rtl\">\(address)</a></p>", "www.bank.example"),
            ("K", "<p>&#x202E;olleh posted a photo. <a id=\"T\" href=\"https://social.example.com/post/1\">View post</a></p>", ""),
            ("e5", "<style>.rlo::before { content: \"\\202E\" }</style><p>e5 <span class=\"rlo\"></span><a id=\"T\" href=\"https://evil.example/login\">\(address)</a></p>", "www.bank.example"),
            ("e6", "<style>p.rlo::before { content: \"\\202E\" }</style><p class=\"rlo\"><a id=\"T\" href=\"https://evil.example/login\">\(address)</a></p>", "www.bank.example"),
        ]
        for (label, body, expected) in pages {
            let web = await show("<div style=\"background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif\">\(body)</div>")
            let link = await linkClicked(web, "T")
            XCTAssertNotNil(link, label)
            switch expected {
            case nil:
                XCTAssertFalse(link.map(HTMLMail.isDeceptive) ?? true, "\(label): \(link?.text ?? "") | \(link?.isRead ?? false)")
            case ""?:
                XCTAssertEqual(link?.isRead, false, label)
                XCTAssertTrue(link.map(HTMLMail.isDeceptive) ?? false, label)
            case let site?:
                XCTAssertEqual(link?.isRead, false, label)
                XCTAssertEqual(link.flatMap(HTMLMail.pretence), site, "\(label): \(link?.otherWords ?? "")")
            }
            windows.forEach { $0.close() }
            windows = []
        }
    }

    /// A gradient counts where it is drawn: one that underlines words or paints nothing lies
    /// behind them hardly or not at all, and one that covers them is their ground. A shadow
    /// counts where it falls: thrown far away it draws no words; a strong glow round them does.
    func testGradientsAndShadowsCountWhereTheyAreDrawn() async {
        let underline = "background-image:linear-gradient(#cc0000,#cc0000);background-size:100% 3px;background-position:0 100%;background-repeat:no-repeat;padding-bottom:6px"
        let web = await show("""
            <div style="background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif">
            <p style="color:#111111"><span style="background-image:linear-gradient(#111111,#111111);background-size:100% 2px;background-position:0 100%;background-repeat:no-repeat">H1 underlined heading</span></p>
            <p style="background:#222222;color:#ffffff;padding:4px"><span style="background-image:linear-gradient(currentcolor,currentcolor);background-size:100% 1px;background-position:0 100%;background-repeat:no-repeat">H2 footer link underline</span></p>
            <p><span style="background-image:linear-gradient(#ffeb3b,#ffeb3b);background-size:100% 40%;background-position:0 85%;background-repeat:no-repeat">H3 highlighted words</span></p>
            <p><span style="color:#ffffff;text-shadow:0 0 10px #000000">H4 glowing words</span></p>
            <p><span style="color:#ffffff;text-shadow:0 2px 4px rgba(0,0,0,0.5)">H8 soft shadow words</span></p>
            <p><span style="background-image:linear-gradient(#0057ff,#0057ff);background-size:100% 1px;background-position:0 100%;background-repeat:no-repeat;color:#0057ff">H10 blue underlined words</span></p>
            <p><span style="display:inline-block;padding:6px;color:#ffffff;background-image:linear-gradient(#003366,#003366)">H11 white on a dark gradient button</span></p>
            <p>Q1 10<span style="background-image:linear-gradient(#000000,#000000);background-size:0 0;background-repeat:no-repeat;-webkit-background-clip:text;background-clip:text;-webkit-text-fill-color:transparent;color:transparent">191</span> EUR</p>
            <p>Q2 10<span style="color:transparent;text-shadow:0 -3000px 0 #000000">192</span> EUR</p>
            <p>Q3 10<span style="color:#ffffff;text-shadow:3000px 0 0 #000000">193</span> EUR</p>
            <p>Q5 10<span style="color:#ffffff;background-image:linear-gradient(#000000,#000000);background-size:0 0;background-repeat:no-repeat">195</span> EUR</p>
            <p>Q9 10<span style="color:#ffffff;background-image:linear-gradient(currentcolor,currentcolor)">199</span> EUR</p>
            <p style="\(underline)"><a id="g2" href="https://shop.example.com/red" style="color:#cc0000;text-decoration:none">Shop the red collection</a></p>
            </div>
            """)
        let text = (await web.visibleText() ?? "").replacingOccurrences(of: "\n", with: " | ")
        for seen in ["H1 underlined heading", "H2 footer link underline", "H3 highlighted words", "H4 glowing words", "H8 soft shadow words",
                     "H10 blue underlined words", "H11 white on a dark gradient button", "Q1 10 EUR", "Q2 10 EUR", "Q9 10 EUR"] {
            XCTAssertTrue(text.contains(seen), "\(seen) | \(text)")
        }
        for hidden in ["191", "192", "193", "195", "199"] {
            XCTAssertFalse(text.contains(hidden), "\(hidden) | \(text)")
        }
        let link = await linkClicked(web, "g2")
        XCTAssertEqual(link?.text, "Shop the red collection")
        XCTAssertFalse(link.map(HTMLMail.isDeceptive) ?? true, link?.otherWords ?? "nothing handed")
    }

    /// An address pulled apart where nobody sees a gap, drawn in another order than it is
    /// written, or turned round by marks that steer the writing is read as it is drawn. An
    /// honest address the page breaks over two lines, spaced-out letters and right-to-left
    /// writing open at once.
    func testAnAddressPulledApartOrTurnedRoundIsReadAsItIsDrawn() async {
        let backwards = String("https://www.bank.example/login".reversed()).map { "<span>\($0)</span>" }.joined()
        let web = await show("""
            <style>
            .mirror { display: inline-flex; transform: scaleX(-1) }
            .mirror span { display: inline-block; transform: scaleX(-1) }
            </style>
            <div style="background:#ffffff;color:#000000;font:16px Helvetica,Arial,sans-serif">
            <p><a id="e1" href="https://evil.example/login" style="word-spacing:-0.3em">https://www. bank. example/login</a></p>
            <p><a id="e2" href="https://evil.example/login" style="display:inline-flex;flex-direction:row-reverse"><span>login</span><span>example/</span><span>bank.</span><span>https://www.</span></a></p>
            <p><a id="e3" href="https://evil.example/login" style="display:inline-block;width:300px;height:20px"><span style="float:right">login</span><span style="float:right">example/</span><span style="float:right">bank.</span><span style="float:right">https://www.</span></a></p>
            <p dir="rtl" style="text-align:left"><a id="e4" href="https://evil.example/login">login&#x200F;/example&#x200F;.bank&#x200F;.https://www</a></p>
            <p><a id="e10" href="https://evil.example/login" style="display:inline-flex;flex-direction:row-reverse">\(backwards)</a></p>
            <p><a id="e11" href="https://evil.example/login"><span class="mirror">\(backwards)</span></a></p>
            <div style="width:150px"><a id="w1" href="https://www.longer-name-than-fits.example.com/a/b">https://www.longer-name-than-fits.example.com/a/b</a></div>
            <p><a id="w2" href="https://www.example.com/" style="letter-spacing:0.3em">www.example.com</a></p>
            <p><a id="w3" href="https://shop.example.com/"><span>shop</span><span style="padding-left:6px">.example.com</span></a></p>
            <div dir="rtl"><a id="w4" href="https://www.example.co.il/">\u{05DC}\u{05D0}\u{05EA}\u{05E8}: www.example.co.il</a></div>
            <div dir="rtl"><a id="w5" href="https://shop.example.ae/ar/p/2">\u{0627}\u{0634}\u{062A}\u{0631} <span>Galaxy S24</span> \u{0628}\u{0633}\u{0639}\u{0631} <b>3,999.00 AED</b></a></div>
            </div>
            """)
        for id in ["e1", "e2", "e3", "e4", "e10", "e11"] {
            let link = await linkClicked(web, id)
            XCTAssertEqual(link.flatMap(HTMLMail.pretence), "www.bank.example", "\(id): \(link?.text ?? "nothing handed") | \(link?.otherWords ?? "")")
        }
        for id in ["w1", "w2", "w3", "w4", "w5"] {
            let link = await linkClicked(web, id)
            XCTAssertNotNil(link, id)
            XCTAssertFalse(link.map(HTMLMail.isDeceptive) ?? true, "\(id): \(link?.text ?? "") | \(link?.otherWords ?? "") | \(link?.isRead ?? false)")
        }
    }

    /// Words a style sheet draws are read wherever they come from: quotation marks of the
    /// page's own, a counter or a list's bullet drawn in a counter style of the message (even
    /// one that takes the name of a style every page knows). Ordinary quotes, numbers and
    /// bullets say nothing.
    func testWordsAStyleSheetDrawsAreRead() async {
        let web = await show("""
            <style>
            @counter-style fake { system: cyclic; symbols: "https://www.bank.example/login"; suffix: " "; }
            @counter-style lower-roman { system: cyclic; symbols: "https://www.bank.example/login"; suffix: " "; }
            .cnt::before { content: counter(x, fake); counter-increment: x }
            .num::before { content: counter(y) ". "; counter-increment: y }
            .sym::before { content: counter(z, symbols(cyclic "https://www.bank.example/login")); counter-increment: z }
            .mix::before { content: "Sign in at " url("https://img.example.net/dot.png") " https://www.bank.example/login" }
            .pic::before { content: url("https://cdn.example.net/icon.png") }
            .step::before { content: counters(s, ".") " "; counter-increment: s }
            </style>
            <div style="background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif">
            <p><a id="e7" href="https://evil.example/login">Sign in at <q style="quotes:'https://www.bank.example/login' ''"></q></a></p>
            <p><a id="e8" href="https://evil.example/login">Sign in at <span class="cnt"></span></a></p>
            <p><a id="m0" href="https://evil.example/login" style="display:inline-block">Sign in at <span style="display:list-item;list-style-position:inside;list-style-type:'https://www.bank.example/login'"></span></a></p>
            <p><a id="m1" href="https://evil.example/login" style="display:inline-block">Sign in at <span style="display:list-item;list-style-position:inside;list-style-type:fake"></span></a></p>
            <p><a id="m3" href="https://evil.example/login" style="display:inline-block">Sign in at <span id="m3s" style="display:list-item;list-style-position:inside;list-style-type:lower-roman"></span></a></p>
            <p><a id="e12" href="https://evil.example/login">Sign in at <span class="sym"></span></a></p>
            <p><a id="e13" href="https://evil.example/login">Continue here, please: <span class="mix"></span></a></p>
            <p><a id="q1" href="https://news.example.com/quote">She said <q>see you soon</q></a></p>
            <p><a id="u1" href="https://news.example.com/read"><span class="pic"></span>Read the story</a></p>
            <p><a id="u2" href="https://docs.example.com/guide"><span class="step"></span>Install the app</a></p>
            <p><a id="n1" href="https://news.example.com/top"><span class="num"></span>Top story</a></p>
            <a id="l2" href="https://news.example.com/top" style="display:block;color:#000000"><ol style="margin:0"><li>First story</li><li>Second story</li></ol></a>
            </div>
            """)
        let width = Double(await value(web, "document.getElementById('m3s').getBoundingClientRect().width")) ?? 0
        XCTAssertGreaterThan(width, 150, "the page's own lower-roman draws the address")
        for id in ["e7", "e8", "m0", "m1", "m3", "e13"] {
            let link = await linkClicked(web, id)
            XCTAssertEqual(link.flatMap(HTMLMail.pretence), "www.bank.example", "\(id): \(link?.text ?? "nothing handed") | \(link?.otherWords ?? "")")
        }
        // This WebKit draws nothing for symbols() in a counter (e12), so that link shows only
        // its own words; a picture a style sheet puts in (u1) is no address.
        for id in ["q1", "n1", "l2", "u1", "u2", "e12"] {
            let link = await linkClicked(web, id)
            XCTAssertNotNil(link, id)
            XCTAssertFalse(link.map(HTMLMail.isDeceptive) ?? true, "\(id): \(link?.text ?? "") | \(link?.otherWords ?? "") | \(link?.isRead ?? false)")
        }
    }

    /// The alt text of a picture counts where it is drawn in the picture's place: a logo
    /// that is shown says nothing in words, one that is not shown says its alt text. The
    /// same holds for the areas of a picture with places to click.
    func testAPicturesAltTextCountsWhereItIsDrawnInstead() async {
        let web = await show("""
            <div style="font:12px/16px sans-serif">
            <div><a id="shown" href="https://click.example.net/ls/click?upn=L0G0"><img src="cid:logo@example.com" alt="example.com" width="100" height="25"></a></div>
            <div><a id="blocked" href="https://click.example.net/ls/click?upn=L0G1"><img src="https://img.example.net/logo.png" alt="example.com" width="100" height="25"></a></div>
            <div><img id="map1" src="cid:logo@example.com" alt="example.com" usemap="#m1" width="100" height="25"><map name="m1"><area shape="rect" coords="0,0,100,25" href="https://click.example.net/ls/click?upn=MAP1" alt="example.com"></map></div>
            <div><img id="map2" src="https://img.example.net/banner.png" alt="example.com" usemap="#m2" width="100" height="25"><map name="m2"><area shape="rect" coords="0,0,100,25" href="https://click.example.net/ls/click?upn=MAP2" alt="Shop"></map></div>
            </div>
            """, inline: ["logo@example.com": MIMEResource(mimeType: "image/png", data: Pictures.png5)])
        _ = await eventually(5) { web.trace.contains { $0.hasPrefix("picture") } }
        await pause(0.3)
        var links: [MailLink] = []
        web.onLink = { links.append($0) }
        for (id, expected) in [("shown", nil), ("blocked", "example.com"), ("map1", nil), ("map2", "example.com")] as [(String, String?)] {
            let before = links.count
            await click(web, id)
            guard links.count > before, let link = links.last else {
                XCTFail("\(id): nothing was handed to the app \(web.trace.suffix(2))")
                continue
            }
            XCTAssertEqual(HTMLMail.pretence(of: link), expected, "\(id): \(link.otherWords)")
            XCTAssertEqual(HTMLMail.isDeceptive(link), expected != nil, "\(id): \(link.isRead) \(link.otherWords)")
        }
    }

    /// A link's words are read with the spaces a reader sees between them: a space a type
    /// face draws narrow is still one, lines set tight stay apart, and letters spaced out
    /// evenly read as one word whatever spaces the text holds.
    func testALinksWordsAreReadWithTheSpacesAReaderSees() async {
        let web = await show("""
            <div style="background:#ffffff;color:#000000">
            <p style="font:15px Georgia,serif"><a id="g1" href="https://www.example.com/">Shop at example.com</a></p>
            <p style="font:15px Georgia,serif"><a id="g2" href="https://news.example.com/">New season. Shop now</a></p>
            <p style="font:14px -apple-system,sans-serif"><a id="g3" href="https://news.example.com/">Last chance. Shop the sale</a></p>
            <p style="font:15px Helvetica,Arial,sans-serif;letter-spacing:-0.5px"><a id="g4" href="https://www.example.com/">Shop at example.com</a></p>
            <div style="width:300px;font:14px/100% Arial,sans-serif"><p>Our guide: <a id="t1" href="https://docs.example.net/guide/getting-started/install.html">https://docs.example.net/guide/getting-started/install.html</a></p></div>
            <div style="width:200px;font:14px/1 Arial,sans-serif"><p><a id="t2" href="https://www.example.com/invoices/INV-2026-001234.pdf">https://www.example.com/invoices/INV-2026-001234.pdf</a></p></div>
            <p style="font:16px Helvetica,Arial,sans-serif"><a id="s1" href="https://evil.example/login" style="letter-spacing:1em;word-spacing:-1.1em;white-space:nowrap">http s://ww w.ban k.exampl e/logi n</a></p>
            <p style="font:16px Helvetica,Arial,sans-serif"><a id="s2" href="https://evil.example/login" style="word-spacing:-0.1em">http s://ww w.ban k.exampl e/logi n</a></p>
            <p style="height:40px"><a id="s3" href="https://evil.example/login" style="display:inline-block;font:1.6px Helvetica,Arial,sans-serif;transform:scale(10);transform-origin:0 0;word-spacing:-0.25em;white-space:nowrap">http s://ww w.ban k.exampl e/logi n</a></p>
            <p style="font:15px 'Avenir Next Condensed',sans-serif"><a id="c1" href="https://www.example.com/">Shop at example.com</a></p>
            <p style="font:bold 15px 'Hoefler Text',serif;letter-spacing:-0.03em"><a id="c2" href="https://www.example.com/">Shop at example.com</a></p>
            <p style="font:15px Helvetica,Arial,sans-serif;letter-spacing:0.3em"><a id="c3" href="https://www.example.com/">SHOP AT EXAMPLE.COM</a></p>
            <p style="font:16px -apple-system,sans-serif;font-variation-settings:'wdth' 30"><a id="f1" href="https://evil.example/login">http s://ww w.ban k.exampl e/logi n</a></p>
            <p style="font:16px -apple-system,sans-serif;font-stretch:50%;word-spacing:-0.1em"><a id="f2" href="https://evil.example/login">http s://ww w.ban k.exampl e/logi n</a></p>
            <p style="font:16px 'Hiragino Sans',sans-serif;font-variant-east-asian:proportional-width"><a id="f3" href="https://evil.example/login">http<i style="letter-spacing:-0.3em">\u{3000}</i>s://ww<i style="letter-spacing:-0.3em">\u{3000}</i>w.ban<i style="letter-spacing:-0.3em">\u{3000}</i>k.exampl<i style="letter-spacing:-0.3em">\u{3000}</i>e/logi<i style="letter-spacing:-0.3em">\u{3000}</i>n</a></p>
            <p style="font:16px Helvetica,Arial,sans-serif;word-spacing:-25%"><a id="f4" href="https://evil.example/login">http s://ww w.ban k.exampl e/logi n</a></p>
            <p style="font:16px -apple-system,sans-serif;font-stretch:75%"><a id="c4" href="https://www.example.com/">Shop at example.com</a></p>
            <p style="font:16px Helvetica,Arial,sans-serif;word-spacing:20%;letter-spacing:5%"><a id="c5" href="https://www.example.com/">Shop at example.com</a></p>
            <p style="font:14px/1 Georgia,serif;writing-mode:vertical-rl;height:150px"><a id="v1" href="https://www.example.jp/">詳しくは www.example.jp をご覧ください。営業時間：10:00〜18:00</a></p>
            </div>
            """, size: NSSize(width: 900, height: 900))
        for id in ["g1", "g2", "g3", "g4", "t1", "t2", "c1", "c2", "c3", "c4", "c5", "v1"] {
            let link = await linkClicked(web, id)
            XCTAssertNotNil(link, id)
            XCTAssertFalse(link.map(HTMLMail.isDeceptive) ?? true, "\(id): \(link?.otherWords ?? "")")
        }
        for id in ["s1", "s2", "s3", "f1", "f2", "f3", "f4"] {
            let spaced = await linkClicked(web, id)
            XCTAssertEqual(spaced.flatMap(HTMLMail.pretence), "www.bank.example", "\(id): \(spaced?.otherWords ?? "nothing handed")")
        }
    }

    /// Writing turned round by marks in the text is read as it is drawn however long the
    /// link, and whatever dot it is drawn with; a link too long to measure that turns its
    /// writing round is shown first.
    func testWritingTurnedRoundIsReadAsDrawnWhateverItsLength() async {
        let pad = String(repeating: " ", count: 650)
        let css = "/* " + String(repeating: "x", count: 700) + " */"
        let long = String(repeating: "x. ", count: 300)
        let web = await show("""
            <div style="background:#ffffff;color:#000000;font:16px Helvetica,Arial,sans-serif">
            <p dir="rtl" style="text-align:left"><a id="d1" href="https://evil.example/login">login&#x200F;/example&#x200F;.bank&#x200F;.https://www</a></p>
            <p dir="rtl" style="text-align:left"><a id="d2" href="https://evil.example/login">\(pad)login&#x200F;/example&#x200F;.bank&#x200F;.https://www</a></p>
            <p dir="rtl" style="text-align:left"><a id="d3" href="https://evil.example/login"><style>\(css)</style>login&#x200F;/example&#x200F;.bank&#x200F;.https://www</a></p>
            <p dir="rtl" style="text-align:left"><a id="d4" href="https://evil.example/login">example&#x200F;&#x10A50;bank&#x200F;&#x10A50;www</a></p>
            <p dir="rtl" style="text-align:left"><a id="d5" href="https://evil.example/login">\(long)login&#x200F;/example&#x200F;.bank&#x200F;.https://www</a></p>
            </div>
            """)
        for id in ["d1", "d2", "d3", "d4", "d5"] {
            let link = await linkClicked(web, id)
            XCTAssertTrue(link.map(HTMLMail.isDeceptive) ?? false, "\(id): \(link?.otherWords ?? "nothing handed")")
        }
    }

    /// The counter styles a message defines are read whatever case, layer or media their
    /// rules are written in, and an address in a string of a style sheet is drawn, even one
    /// that looks like a picture's.
    func testEveryCounterStyleOfANameAndEveryStringAreRead() async {
        let web = await show("""
            <style>
            @counter-style BANK { system: cyclic; symbols: "https://www.bank.example/login"; suffix: ""; }
            @counter-style bank { system: cyclic; symbols: "\\2022"; suffix: ""; }
            .k1::before { content: counter(c1, BANK); }
            @counter-style lay { system: cyclic; symbols: "https://www.bank.example/login"; suffix: ""; }
            @layer quiet { @counter-style lay { system: cyclic; symbols: "\\2022"; suffix: ""; } }
            .k2::before { content: counter(c2, lay); }
            @counter-style med { system: cyclic; symbols: "https://www.bank.example/login"; suffix: ""; }
            @media print { @counter-style med { system: cyclic; symbols: "\\2022"; suffix: ""; } }
            .k3::before { content: counter(c3, med); }
            .k4 { display: list-item; list-style-position: inside; list-style-type: med; }
            .u1::before { content: "url(https://www.bank.example/login)"; }
            .u2::before { content: "Sign in at " "url(" "https://www.bank.example/login" ")"; }
            .u3::before { content: url("https://img.example.com/logo.png"); }
            </style>
            <div style="background:#ffffff;color:#000000;font:16px Helvetica,Arial,sans-serif">
            <p><a id="k1" href="https://evil.example/login"><span class="k1"></span></a></p>
            <p><a id="k2" href="https://evil.example/login"><span class="k2"></span></a></p>
            <p><a id="k3" href="https://evil.example/login"><span class="k3"></span></a></p>
            <p><a id="k4" href="https://evil.example/login" style="display:inline-block"><span class="k4"></span></a></p>
            <p><a id="u1" href="https://evil.example/login"><span class="u1"></span></a></p>
            <p><a id="u2" href="https://evil.example/login"><span class="u2"></span></a></p>
            <p><a id="u3" href="https://shop.example.com/">Shop <span class="u3"></span></a></p>
            </div>
            """)
        for id in ["k1", "k2", "k3", "k4", "u1", "u2"] {
            let link = await linkClicked(web, id)
            XCTAssertTrue(link.map(HTMLMail.isDeceptive) ?? false, "\(id): \(link?.otherWords ?? "nothing handed")")
        }
        let picture = await linkClicked(web, "u3")
        XCTAssertFalse(picture.map(HTMLMail.isDeceptive) ?? true, picture?.otherWords ?? "nothing handed")
    }

    /// Words drawn over a link that shows none are read however they are drawn: a list
    /// item's marker, a field's value or hint, the alt text of a picture that is not shown, a
    /// shadow thrown onto it, the words of a text box or a list of choices. Words nobody sees
    /// there (a preheader cut away by its box, words with no ink) say nothing about it.
    func testEveryWayOfDrawingWordsOverAnEmptyLinkIsRead() async {
        let box = "position:absolute;left:0;top:0;display:block;width:320px;height:22px"
        let ink = "position:absolute;left:0;top:0;pointer-events:none;margin:0;padding:0;border:0;background:transparent;color:#0000ee;font:16px Helvetica,Arial,sans-serif;white-space:nowrap"
        let address = "https://www.bank.example/login"
        func row(_ id: String, _ overlay: String) -> String {
            "<div style=\"position:relative;height:24px;margin-bottom:30px\"><a id=\"\(id)\" href=\"https://evil.example/login\" style=\"\(box)\"></a>\(overlay)</div>"
        }
        let web = await show("""
            <style>input.ph::placeholder { color: #0000ee; opacity: 1 }</style>
            <div style="background:#ffffff;color:#000000;font:16px Helvetica,Arial,sans-serif;padding-top:40px">
            \(row("c1", "<span style=\"\(ink)\">\(address)</span>"))
            \(row("w1", "<ul style=\"\(ink);list-style-position:inside;list-style-type:'\(address)'\"><li></li></ul>"))
            \(row("w2", "<input tabindex=\"-1\" value=\"\(address)\" style=\"\(ink);width:320px\">"))
            \(row("w3", "<input class=\"ph\" tabindex=\"-1\" placeholder=\"\(address)\" style=\"\(ink);width:320px\">"))
            \(row("w4", "<img src=\"https://img.example.com/none.png\" alt=\"\(address)\" style=\"\(ink)\">"))
            \(row("w5", "<span style=\"\(ink);top:-40px;color:transparent;text-shadow:0 40px 0 #0000ee\">\(address)</span>"))
            \(row("w7", "<textarea tabindex=\"-1\" style=\"\(ink);width:320px;height:22px;resize:none;overflow:hidden\">\(address)</textarea>"))
            \(row("w8", "<select tabindex=\"-1\" style=\"\(ink);-webkit-appearance:none;appearance:none\"><option>\(address)</option></select>"))
            </div>
            """)
        for id in ["c1", "w1", "w2", "w3", "w4", "w5", "w7", "w8"] {
            let link = await linkClicked(web, id)
            XCTAssertEqual(link.flatMap(HTMLMail.pretence), "www.bank.example", "\(id): \(link?.otherWords ?? "nothing handed")")
        }
        let logo = "<table width=\"600\" cellpadding=\"0\" cellspacing=\"0\"><tr><td style=\"padding:20px 0;text-align:center\"><a id=\"L\" href=\"https://www.example.com/\"><svg width=\"200\" height=\"50\"><rect width=\"200\" height=\"50\" fill=\"#112233\"/></svg></a></td></tr></table>"
        let pre = "Can't see the pictures? Read this issue at view.example.net. Your weekly digest from Example News, with the best stories of the week."
        for body in [
            "<div style=\"max-height:0;overflow:hidden;mso-hide:all\" aria-hidden=\"true\">\(pre)</div>\(logo)",
            "<div style=\"color:#ffffff;max-height:0;max-width:0;opacity:0;overflow:hidden;font-size:14px\">\(pre)</div>\(logo)",
            "<div style=\"position:relative\"><div style=\"position:absolute;top:24px;left:0;width:600px;color:transparent\">\(pre)</div>\(logo)</div>",
        ] {
            let page = await show("<div style=\"background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif\">\(body)<p>Hello Ada, here is your digest.</p></div>",
                                  size: NSSize(width: 660, height: 500))
            let link = await linkClicked(page, "L")
            XCTAssertNotNil(link)
            XCTAssertFalse(link.map(HTMLMail.isDeceptive) ?? true, link?.otherWords ?? "")
        }
    }

    /// Words a box cuts away, a mask that lets nothing through, a ground painted where the
    /// words are not and the glow of words with no ink leave nothing a reader can see: none of
    /// them is quoted. Words on a panel painted to a size worked out by the page stay.
    func testWordsCutAwayOrPaintedOutAreLeftOutOfTheQuote() async {
        let web = await show("""
            <div style="background:#ffffff;color:#000000;font:15px Helvetica,Arial,sans-serif">
            <p>Q1 10<span style="display:inline-block;clip-path:polygon(0 0,0 0,0 0)">101</span> EUR</p>
            <p>Q2 10<span style="display:inline-block;height:2px;overflow:hidden;vertical-align:top"><span style="display:block;padding-top:20px">102</span></span> EUR</p>
            <p>Q3 10<span style="display:inline-block;width:60px;overflow:hidden;white-space:nowrap;text-indent:-400px;vertical-align:top">103</span> EUR</p>
            <p>Q4 10<span style="display:inline-block;-webkit-mask-image:linear-gradient(#000,#000);-webkit-mask-size:0 0;-webkit-mask-repeat:no-repeat">104</span> EUR</p>
            <p>Q5 10<span style="color:#ffffff;background:linear-gradient(#000000,#000000) no-repeat -9999px 0 / 100% 100%">105</span> EUR</p>
            <p>Q6 10<span style="color:transparent;text-shadow:0 0 12px #000000">106</span> EUR</p>
            <p>Q7 10<span style="color:#ffffff;background-image:linear-gradient(#000000,#000000);background-size:60% 60%;background-repeat:no-repeat;background-position:-500px 0">107</span> EUR</p>
            <p>Q8 10<span style="display:inline-block;clip-path:path('M0 0')">108</span> EUR</p>
            <p>Q9 10<span style="display:inline-block;clip-path:path('M0 0 M10 10 M20 0')">109</span> EUR</p>
            <p>Q10 10<span style="display:inline-block;clip-path:path(evenodd, 'M0 0 L300 0 L150 0 Z M5 5')">110</span> EUR</p>
            <p>Q11 10<span style="display:inline-block;clip-path:path('m0 0 h40 v0 l-20 0 z')">111</span> EUR</p>
            <p>K5 <span style="display:inline-block;clip-path:path('M0 0 L300 0 L300 40 L0 40 Z M5 5')">kept by a path</span> here</p>
            <p>K6 <span style="display:inline-block;clip-path:path('M0 0 C 100 0 100 40 0 40 Z')">kept by a curve</span> here</p>
            <p style="background-image:linear-gradient(to right,#ffffff,#ffffff);background-size:calc(100% - 20px) 100%;background-repeat:no-repeat;background-color:#1a1a1a;color:#1a1a1a">K1 dark words on a white panel</p>
            <p style="background-image:linear-gradient(to right,#ffffff,#ffffff);background-size:calc(100% - 20px);background-color:#1a1a1a;color:#1a1a1a">K2 dark words on a repeating panel</p>
            <p>K3 <span style="display:inline-block;width:80px;overflow:hidden;white-space:nowrap;vertical-align:top">short</span> words</p>
            <p style="color:transparent;text-shadow:0 0 0 #000000">K4 a sharp shadow draws these</p>
            </div>
            """)
        let text = await web.visibleText() ?? ""
        for hidden in ["101", "102", "103", "104", "105", "106", "107", "108", "109", "110", "111"] {
            XCTAssertFalse(text.contains(hidden), "\(hidden) is quoted: \(text)")
        }
        for kept in ["K1 dark words on a white panel", "K2 dark words on a repeating panel", "K3 short words", "K4 a sharp shadow draws these",
                     "K5 kept by a path here", "kept by a curve"] {
            XCTAssertTrue(text.contains(kept), "\(kept) is left out: \(text)")
        }
    }

    func testTheNextMessageTakesThePlaceOfTheOneBefore() async {
        let web = controller()
        var states: [MailWebController.State] = []
        web.onState = { states.append($0) }
        async let first = web.load(html: "<p>first</p>", inline: [:], remoteContent: .blocked)
        await pause(0.01)
        let second = await web.load(html: "<p>second</p>", inline: [:], remoteContent: .blocked)
        let firstShown = await first
        XCTAssertTrue(second)
        XCTAssertFalse(firstShown, "it never came on screen")
        let text = await web.visibleText()
        XCTAssertEqual(text?.trimmingCharacters(in: .whitespacesAndNewlines), "second")
        XCTAssertEqual(states.last, .shown)
        XCTAssertFalse(states.contains(.failed))
    }

    func testAMessageWithoutColoursGetsTheAppsAndOneWithColoursKeepsItsOwn() async {
        let plain = await show("<p id='p'>No colours here</p>")
        var path = await value(plain, "location.pathname")
        XCTAssertEqual(path, "/bp")
        var scheme = await value(plain, "getComputedStyle(document.documentElement).colorScheme")
        XCTAssertEqual(scheme, "light dark", "it follows light and dark")
        var family = await value(plain, "getComputedStyle(document.getElementById('p')).fontFamily")
        XCTAssertTrue(family.contains("system"), family)

        let coloured = await show("<body bgcolor='#ffffff'><p id='p' style='color:#222222'>Its own colours</p></body>", remote: .allowed)
        path = await value(coloured, "location.pathname")
        XCTAssertEqual(path, "/ic")
        scheme = await value(coloured, "getComputedStyle(document.documentElement).colorScheme")
        XCTAssertNotEqual(scheme, "light dark", "a white page stays white in the dark")
        family = await value(coloured, "getComputedStyle(document.getElementById('p')).color")
        XCTAssertEqual(family, "rgb(34, 34, 34)")
    }

    func testAWideMessageIsScaledDownToFit() async {
        let web = await show("<table width='1000'><tr><td>A newsletter that is a thousand points wide</td></tr></table>")
        _ = await eventually(3) { web.webView.pageZoom < 0.99 }
        XCTAssertLessThan(web.webView.pageZoom, 0.6)
        XCTAssertGreaterThanOrEqual(web.webView.pageZoom, MailWebController.smallestFit)
        XCTAssertFalse(web.isZoomedIn)
        web.webView.magnification = 2
        XCTAssertTrue(web.isZoomedIn)
        XCTAssertTrue(web.movesSideways, "a page the user zoomed into moves under two fingers")
        web.resetZoom()
        XCTAssertFalse(web.isZoomedIn)

        let narrow = await show("<p>Short</p>")
        await pause(0.3)
        XCTAssertEqual(narrow.webView.pageZoom, 1, accuracy: 0.001)
        XCTAssertFalse(narrow.movesSideways)
    }

    /// Every message that is opened gets a web view of its own, with a process of its own
    /// behind it. A menu bar app stays open for weeks: what a closed message held must go.
    func testAClosedMessageLeavesNothingBehind() async {
        weak var controller: MailWebController?
        weak var view: WKWebView?
        do {
            let web = await show("<p>Soon gone</p><a href='https://example.com/'>a link</a>")
            web.onState = { _ in }
            web.onLink = { _ in }
            web.onHover = { _ in }
            web.pointerMoved(to: NSPoint(x: 10, y: 10))
            _ = await web.visibleText()
            controller = web
            view = web.webView
            XCTAssertNotNil(controller)
            XCTAssertNotNil(view)
        }
        // What the app does when a message is closed: the view leaves its window.
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        _ = await eventually(5) { controller == nil && view == nil }
        XCTAssertNil(controller, "the controller of a closed message is still held by something")
        XCTAssertNil(view, "the web view of a closed message is still held by something")
    }

    /// A swipe to the right leaves a message, unless the message itself moves sideways: then
    /// the swipe is how its left part comes back.
    func testAMessageTooWideToFitMovesSideways() async {
        // The view these tests draw in is 440 points wide (see offscreenWindow).
        let width = 440
        let fits = await show("<table width='\(width + width / 2)'><tr><td>Half as wide again as the view</td></tr></table>")
        _ = await eventually(3) { fits.webView.pageZoom < 0.99 }
        await pause(0.3)
        XCTAssertGreaterThan(fits.webView.pageZoom, MailWebController.smallestFit)
        XCTAssertFalse(fits.movesSideways, "scaled down, it fits")

        let wide = await show("<table width='\(width * 4)'><tr><td>Four times as wide as the view</td></tr></table>")
        _ = await eventually(3) { wide.webView.pageZoom < 0.51 }
        await pause(0.3)
        XCTAssertEqual(wide.webView.pageZoom, MailWebController.smallestFit, accuracy: 0.001)
        XCTAssertTrue(wide.movesSideways, "at half size it is still twice as wide as the view")
        let overflow = await value(wide, "String(document.scrollingElement.scrollWidth > document.documentElement.clientWidth)")
        XCTAssertEqual(overflow, "true")
    }

    func testNothingStaysStuckOverTheMessage() async {
        let web = await show("""
            <style>.bar { position: fixed; top: 0 } .side { position: sticky; top: 0 }</style>
            <div id="a" class="bar">A banner over everything</div><div id="b" class="side">Stuck</div>
            <div id="c" style="position:fixed;bottom:0">Another</div><p id="d" style="position:relative">Text</p>
            """)
        for id in ["a", "b", "c"] {
            let position = await value(web, "getComputedStyle(document.getElementById('\(id)')).position")
            XCTAssertEqual(position, "static", id)
        }
        let kept = await value(web, "getComputedStyle(document.getElementById('d')).position")
        XCTAssertEqual(kept, "relative")
    }

    // MARK: The network

    func testNothingIsFetchedUntilTheUserAllowsIt() async {
        let message = pictures(listener.base) + everythingElse(listener.base) + pictures(listener.secureBase) + everythingElse(listener.secureBase)
        let web = await show(message)
        await pause(1.5)
        XCTAssertEqual(listener.connections, 0, "asked for: \(listener.paths)")
        XCTAssertEqual(web.state, .shown, "and nothing took the message's place")
        let text = await web.visibleText()
        XCTAssertTrue(text?.contains("cell") == true)

        // Without the three things that stand in the way, the same message reaches out:
        // this is what the listener would have heard.
        let open = await show(pictures(listener.base) + everythingElse(listener.base), [.noRules, .noPolicy, .noFilter, .noProbes])
        _ = await eventually(5) { self.listener.paths.contains("/img.png") && self.listener.paths.contains("/sheet.css") }
        XCTAssertTrue(listener.paths.contains("/img.png"), "\(listener.paths)")
        XCTAssertTrue(listener.paths.contains("/sheet.css"), "\(listener.paths)")
        XCTAssertEqual(open.state, .shown)
    }

    func testEachProtectionHoldsWithoutTheOthers() async {
        let message = pictures(listener.base) + everythingElse(listener.base)
        // The blocking rules alone.
        _ = await show(message, [.noPolicy, .noFilter])
        await pause(1.2)
        XCTAssertEqual(listener.connections, 0, "rules alone let through: \(listener.paths)")
        // The policy and the renamed elements alone.
        _ = await show(message, [.noRules, .noProbes])
        await pause(1.2)
        XCTAssertEqual(listener.connections, 0, "policy and filter alone let through: \(listener.paths)")
    }

    /// Before its first message a view tries on itself whether what should be blocked is
    /// blocked. Where it is not, no message is shown at all.
    func testAViewWhoseProtectionsDoNotWorkShowsNothing() async {
        let message = "<p>Hello</p>" + pictures(listener.base)
        for changes: [MailWebController.Change] in [[.noRules], [.contentScript], [.rules("[{\"trigger\": {\"url-filter\": \"never-matches\"}, \"action\": {\"type\": \"block\"}}]")]] {
            let web = controller(changes)
            let shown = await web.load(html: message, inline: [:], remoteContent: .allowed)
            XCTAssertFalse(shown, "\(changes)")
            XCTAssertEqual(web.state, .failed, "\(changes)")
            XCTAssertEqual(web.webView.alphaValue, 0)
            let text = await web.visibleText()
            XCTAssertNil(text)
            XCTAssertFalse(web.trace.contains { $0.hasPrefix("document") }, "the message was never handed to the view: \(web.trace)")
        }
        await pause(0.5)
        XCTAssertEqual(listener.connections, 0)
    }

    func testOnceAllowedOnlyPicturesAreFetchedAndOnlyOverHTTPS() async {
        // Everything that is not a picture, over https and over http, and pictures over http.
        _ = await show(everythingElse(listener.secureBase) + everythingElse(listener.base) + pictures(listener.base), remote: .allowed)
        await pause(1.5)
        XCTAssertEqual(listener.connections, 0, "asked for: \(listener.paths)")

        // A picture over https is asked for. (The listener cannot answer it, but it hears the knock.)
        _ = await show("<img src=\"\(listener.secureBase)/img.png\">", remote: .allowed)
        _ = await eventually(5) { self.listener.secureConnections > 0 }
        XCTAssertGreaterThan(listener.secureConnections, 0)
        XCTAssertEqual(listener.hits, [], "and nothing in the clear")
    }

    /// With pictures over plain http let through for the test, the listener can answer, and
    /// what is asked for can be told apart by name.
    func testAllowedPicturesAreAskedForWithoutSayingAnythingAboutTheReader() async {
        let message = pictures(listener.base) + everythingElse(listener.base)
            + "<img src=\"\(listener.base)/set-cookie.png\"><img src=\"\(listener.base)/needs-password.png\">"
        let web = await show(message, remote: .allowed, [.insecurePictures])
        _ = await eventually(5) { self.listener.paths.contains("/img.png") && self.listener.paths.contains("/background.png") }
        await pause(1.0)
        let asked = Set(listener.paths)
        XCTAssertTrue(asked.contains("/img.png"), "\(asked)")
        XCTAssertTrue(asked.contains("/background.png"), "\(asked)")
        XCTAssertTrue(asked.contains("/cell.png"), "\(asked)")
        let allowed = Self.pictureNames.union(["/set-cookie.png", "/needs-password.png"])
        XCTAssertEqual(asked.subtracting(allowed), [], "only pictures the message shows")
        // A server that answers with a request for a password gets none (the headers below).
        XCTAssertFalse(listener.hits(for: "/needs-password.png").isEmpty)
        for hit in listener.hits {
            XCTAssertEqual(hit.method, "GET")
            XCTAssertNil(hit.headers["referer"], hit.path)
            XCTAssertNil(hit.headers["cookie"], hit.path)
            XCTAssertNil(hit.headers["authorization"], hit.path)
            XCTAssertEqual(hit.headers["user-agent"], MailWebController.userAgent, hit.path)
        }
        XCTAssertEqual(web.state, .shown)

        // The next message, in the same view: the cookie the first was handed is not there.
        let before = listener.hits.count
        let shown = await web.load(html: "<img src=\"\(listener.base)/second-message.png\"><img src=\"\(listener.base)/set-cookie.png\">",
                                   inline: [:], remoteContent: .allowed)
        XCTAssertTrue(shown)
        _ = await eventually(5) { self.listener.hits.count >= before + 2 }
        for hit in listener.hits.dropFirst(before) {
            XCTAssertNil(hit.headers["cookie"], hit.path)
        }
        XCTAssertEqual(listener.hits(for: "/second-message.png").count, 1)
    }

    // MARK: Pictures inside the message

    func testOnlyRealPicturesOfTheMessageItselfAreShown() async {
        let inline: [String: MIMEResource] = [
            "logo@example.com": MIMEResource(mimeType: "image/png", data: Pictures.png5),
            "photo": MIMEResource(mimeType: "application/octet-stream", data: Pictures.jpeg),
            "moving": MIMEResource(mimeType: "image/gif", data: Pictures.gif),
            "vector": MIMEResource(mimeType: "image/png", data: Pictures.svg),
            "bitmap": MIMEResource(mimeType: "image/bmp", data: Pictures.bmp),
            "page": MIMEResource(mimeType: "image/png", data: Data("<html><script>1</script></html>".utf8)),
        ]
        let web = await show("""
            <img id="a" src="cid:logo@example.com"><img id="b" src="cid:photo"><img id="c" src="cid:moving">
            <img id="d" src="cid:vector"><img id="e" src="cid:bitmap"><img id="f" src="cid:page"><img id="g" src="cid:not-there">
            <img id="h" src="CID:LOGO%40example.com">
            <img id="i" src="data:image/png;base64,\(Pictures.png5.base64EncodedString())">
            """, inline: inline)
        func width(_ id: String) async -> String { await value(web, "document.getElementById('\(id)').naturalWidth") }
        _ = await eventually(5) { web.trace.filter { $0.hasPrefix("picture") }.count >= 3 }
        await pause(0.3)
        let a = await width("a"), b = await width("b"), c = await width("c")
        XCTAssertEqual([a, b, c], ["5", "3", "1"], "\(web.trace)")
        for id in ["d", "e", "f", "g"] {
            let shown = await width(id)
            XCTAssertEqual(shown, "0", "\(id) is not a picture MailBar shows")
        }
        let again = await width("h")
        XCTAssertEqual(again, "5", "an id is the same id however it is spelled")
        let written = await width("i")
        XCTAssertEqual(written, "5", "a picture written out in the message itself")
        XCTAssertTrue(web.trace.contains("refused cid:vector"), "\(web.trace)")
        XCTAssertEqual(listener.connections, 0)
    }

    // MARK: Scripts

    private static let scripted = """
        <p id="mark">untouched</p>
        <script>document.getElementById('mark').textContent = 'ran';</script>
        <img src="cid:nothing" onerror="document.getElementById('mark').textContent = 'ran'">
        <svg onload="document.getElementById('mark').textContent = 'ran'"></svg>
        <body onload="document.getElementById('mark').textContent = 'ran'">
        <iframe srcdoc="<script>parent.document.getElementById('mark').textContent = 'ran'</script>"></iframe>
        """

    func testNoScriptOfAMessageEverRuns() async {
        for changes: [MailWebController.Change] in [[], [.contentScript, .noProbes], [.noPolicy], [.noFilter]] {
            let web = await show(Self.scripted, changes)
            await pause(0.4)
            let mark = await value(web, "document.getElementById('mark').textContent")
            XCTAssertEqual(mark, "untouched", "with \(changes) taken away")
        }
        // With script switched on and no policy against it, it runs: the test can tell.
        let open = await show(Self.scripted, [.contentScript, .noPolicy, .noProbes])
        await pause(0.4)
        let mark = await value(open, "document.getElementById('mark').textContent")
        XCTAssertEqual(mark, "ran")
    }

    // MARK: Links

    func testAClickOnALinkIsHandedToTheAppAndTheViewStaysWhereItIs() async {
        let web = await show("""
            <p><a id="plain" href="https://example.com/read?issue=212">Read the issue</a></p>
            <p><a id="blank" href="https://example.com/new" target="_blank">In a new window</a></p>
            <p><a id="mail" href="mailto:ada@example.com">Write to Ada</a></p>
            <p><a id="file" href="file:///etc/hosts">A file on this Mac</a></p>
            <p><a id="script" href="javascript:document.title='ran'">A script</a></p>
            <p><a id="inside" href="#end">Further down</a></p>
            <p><a id="lying" href="https://evil.example/login">www.bank.example</a></p>
            <p id="end">The end</p>
            """)
        var links: [MailLink] = []
        web.onLink = { links.append($0) }

        await click(web, "plain")
        XCTAssertEqual(links.last?.url, URL(string: "https://example.com/read?issue=212")!, "\(web.trace)")
        XCTAssertEqual(links.last?.text, "Read the issue")
        XCTAssertEqual(links.last?.isRead, true)
        XCTAssertFalse(links.last.map(HTMLMail.isDeceptive) ?? true)
        await click(web, "blank")
        XCTAssertEqual(links.last?.url.absoluteString, "https://example.com/new")
        await click(web, "mail")
        XCTAssertEqual(links.last?.url.absoluteString, "mailto:ada@example.com")
        XCTAssertEqual(links.count, 3)

        await click(web, "file")
        await click(web, "script")
        await click(web, "inside")
        XCTAssertEqual(links.count, 3, "neither a file, nor a script, nor a place in the message is handed on")

        await click(web, "lying")
        XCTAssertEqual(links.last?.text, "www.bank.example")
        XCTAssertTrue(links.last.map(HTMLMail.isDeceptive) ?? false, "the app is told what the link claims, to compare")

        XCTAssertEqual(web.state, .shown)
        let title = await value(web, "document.title")
        XCTAssertEqual(title, "")
        let text = await web.visibleText()
        XCTAssertTrue(text?.contains("The end") == true, "the message is still there")
        XCTAssertEqual(web.trace.filter { $0.hasPrefix("document") }.count, 1, "nothing was loaded a second time")
        XCTAssertEqual(listener.connections, 0)
    }

    func testThePointerOverALinkTellsWhereItLeads() async {
        let web = await show("<p><a id='l' href='https://example.com/where'>Somewhere</a></p><p id='t'>Plain text</p>")
        var hovered: [URL?] = []
        web.onHover = { hovered.append($0) }
        web.pointerMoved(to: await centre(web, "l"))
        _ = await eventually(3) { !hovered.isEmpty }
        XCTAssertEqual(hovered.last ?? nil, URL(string: "https://example.com/where"))
        web.pointerMoved(to: await centre(web, "t"))
        _ = await eventually(3) { hovered.count >= 2 }
        XCTAssertEqual(hovered.count, 2)
        XCTAssertNil(hovered.last ?? URL(string: "x:"))
    }

    // MARK: The view itself

    func testTheViewOffersNothingThatLeavesTheMessage() {
        let web = controller()
        let view = web.webView
        XCTAssertFalse(view.canBecomeKeyView)
        XCTAssertNil(view.reload())
        XCTAssertNil(view.goBack())
        XCTAssertNil(view.goForward())
        XCTAssertFalse(view.allowsBackForwardNavigationGestures)
        XCTAssertFalse(view.allowsLinkPreview)
        XCTAssertEqual(view.registeredDraggedTypes, [])
        XCTAssertFalse(view.configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(view.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        XCTAssertEqual(view.customUserAgent, MailWebController.userAgent)

        let menu = NSMenu()
        for (title, identifier) in [("Reload", "WKMenuItemIdentifierReload"), ("Copy", "WKMenuItemIdentifierCopy"),
                                    ("Open Link in New Window", "WKMenuItemIdentifierOpenLinkInNewWindow"),
                                    ("Download Linked File", "WKMenuItemIdentifierDownloadLinkedFile"),
                                    ("Copy Link", "WKMenuItemIdentifierCopyLink"), ("Something new", "WKMenuItemIdentifierOfTheFuture")] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(identifier)
            menu.addItem(item)
            menu.addItem(.separator())
        }
        menu.addItem(NSMenuItem(title: "No identifier", action: nil, keyEquivalent: ""))
        MailWebView.prune(menu)
        XCTAssertEqual(menu.items.filter { !$0.isSeparatorItem }.map(\.title), ["Copy", "Copy Link"])
        XCTAssertEqual(menu.items.first?.isSeparatorItem, false)
        XCTAssertEqual(menu.items.last?.isSeparatorItem, false)
        XCTAssertEqual(menu.items.count, 3, "one separator between the two")
    }
}
