import SwiftUI
import WebKit

/// One message, read inside the popover, with the actions you'd expect from a mail client:
/// shown the way its sender formatted it, and answered right here.
struct MessageDetailView: View {
    let model: AppModel
    let message: MailMessage

    @State private var detail: MailDetail?
    @State private var main = AttributedString()
    @State private var quoted: AttributedString?
    @State private var showQuoted = false
    @State private var loadError: String?
    /// For this message only: true shows it formatted, false as plain text, whatever the
    /// setting says.
    @State private var formatChoice: Bool?
    /// The user asked to see this message's pictures from the internet.
    @State private var remoteAllowed = false
    /// The web view of a formatted message, and what it reports: whether the message is on
    /// screen, what it says as drawn, the link under the pointer, a link waiting for a yes.
    @State private var web = WebHolder()
    /// What the formatted message says, worked out from its HTML, for the moment before it
    /// is drawn.
    @State private var htmlText: String?

    /// The message as the store knows it now (its read and flag state change while it's open).
    private var current: MailMessage { model.current(message) }

    /// The formatted version is shown when the message has one, the user wants it, and it
    /// could be drawn.
    private var showsFormatted: Bool {
        guard let detail, detail.html != nil, web.state != .failed else { return false }
        if let formatChoice { return formatChoice }
        // Junk is read as plain text: no pictures, and no layout to dress it up.
        return !detail.isJunk && model.prefs.showFormatted
    }

    private var remoteContent: RemoteContent {
        guard let detail, !detail.isJunk else { return .blocked }
        if remoteAllowed || model.prefs.loadRemoteContent { return .allowed }
        // Pictures of a trusted sender load by themselves only when the mail provider says
        // the message really is theirs: the From line alone is whatever its writer typed.
        guard let sender = model.vouchedSender(of: message, detail: detail) else { return .blocked }
        return model.people.isTrusted(sender) ? .allowed : .blocked
    }

    /// What a reply quotes: the message as it was read. When it is shown formatted, that is
    /// the text on screen, not the plain version the message may carry beside it (the two
    /// don't have to say the same).
    private var quoteSource: String? {
        showsFormatted ? (web.shownText ?? htmlText) : nil
    }

    /// Changes whenever the web view has to draw something else.
    private var renderToken: String {
        "\(detail == nil ? 0 : 1)\(showsFormatted ? 1 : 0)\(remoteContent == .allowed ? 1 : 0)"
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if showsFormatted {
                formattedMessage
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        headerBlock
                        Divider()
                        bodyBlock
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // An address in plain text is asked about like a link in a formatted message.
                .environment(\.openURL, OpenURLAction { [weak web] url in
                    web?.follow(MailLink(url: url, text: ""))
                    return .handled
                })
            }
            if let error = model.actionError {
                Divider()
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let link = web.doubtfulLink {
                Divider()
                doubtfulLinkBar(link)
            }
            replyArea
        }
        .task(id: message.id) { await load() }
        .task(id: renderToken) { render() }
        .onAppear { connectGestures() }
        .onChange(of: showsFormatted) { connectGestures() }
        .onDisappear {
            guard model.gestures.messageOwner == message.id else { return }
            model.gestures.messageOwner = nil
            model.gestures.allowsBackSwipe = { true }
            model.gestures.pinchScalesText = false
            model.dismissMessageQuestion = { false }
        }
    }

    // MARK: The formatted message

    /// The header stays put and the message scrolls under it, in its own web view: mail is
    /// laid out for a page, and a page inside a page scrolls badly.
    private var formattedMessage: some View {
        VStack(spacing: 0) {
            headerBlock
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)
            if let detail, detail.hasRemoteContent, !detail.isJunk, remoteContent == .blocked {
                remoteBanner
            }
            Divider()
            MailWebHost(controller: web.controller)
                .overlay {
                    if web.state == .idle || web.state == .loading {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let link = web.hoveredLink { linkStatus(link) }
                }
                .accessibilityLabel(L("Message"))
        }
    }

    /// Where a link leads, shown while the pointer is on it, the way a browser does: what a
    /// link says and where it goes are two things.
    private func linkStatus(_ url: URL) -> some View {
        // The host comes first and is never cut at its end: the end says whose site it is.
        (Text(HTMLMail.shortHost(HTMLMail.displayHost(of: url), limit: 40)).fontWeight(.semibold)
            + Text("  " + HTMLMail.legible(url.absoluteString)))
            .font(.caption2)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
            .padding(5)
            .frame(maxWidth: 380, alignment: .leading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func doubtfulLinkBar(_ link: MailLink) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
            Text(web.doubtfulWarning)
                .font(.caption)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            Button(L("Cancel")) { web.doubtfulLink = nil }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
            Button(L("Open Anyway")) {
                NSWorkspace.shared.open(link.url)
                web.doubtfulLink = nil
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }

    private var remoteBanner: some View {
        // Who the provider says sent this; nil when it does not say.
        let vouched = model.vouchedSender(of: message, detail: detail)
        let verified = vouched != nil
        let trusted = model.people.isTrusted(vouched ?? (detail?.fromAddress.isEmpty == false ? detail?.fromAddress ?? "" : message.senderAddress))
        return HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(trusted && !verified
                ? L("Pictures are hidden: your mail provider doesn't confirm that this message really is from the sender you trust.")
                : L("Pictures from the internet are hidden, so the sender can't tell that you opened this."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Menu(L("Load Pictures")) {
                Button(L("In This Message")) { remoteAllowed = true }
                // Remembering a sender is only worth something when it is known who sent it.
                if let vouched, !trusted {
                    Button(L("Always from %@", vouched)) {
                        model.people.setTrusted(vouched, true)
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .font(.caption)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.05))
    }

    private func render() {
        guard showsFormatted, let detail, let html = detail.html else { return }
        // What the web view reports goes to the holder, never to a closure made here: a
        // closure of this view kept by the controller would keep the view's state, and with
        // it the controller itself, long after the message was closed.
        let controller = web.controller
        model.shownWeb = controller
        controller.show(html: html, inline: detail.inline, remoteContent: remoteContent)
    }

    /// Tells the trackpad gestures what this message can do with them: a swipe to the right
    /// leaves the message unless the page is wider than the popover, zoomed in or too wide to
    /// fit (then it moves the page), and a pinch resizes plain text (the web view zooms by
    /// itself).
    private func connectGestures() {
        let formatted = showsFormatted
        model.gestures.messageOwner = message.id
        model.dismissMessageQuestion = { [weak holder = web] in
            guard let holder, holder.doubtfulLink != nil else { return false }
            holder.doubtfulLink = nil
            return true
        }
        model.gestures.pinchScalesText = !formatted
        model.gestures.allowsBackSwipe = { [weak holder = web] in
            guard NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return false }
            return !(formatted && (holder?.movesSideways ?? false))
        }
    }

    // MARK: Replying

    @ViewBuilder
    private var replyArea: some View {
        if model.isComposing(under: message) {
            Divider()
            ComposerView(model: model, message: current, detail: detail, shownText: quoteSource)
        } else if model.hasDraft(for: message), model.undo.send?.draft.messageKey != message.stableKey {
            Divider()
            DraftBar(model: model, message: current, detail: detail)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 1) {
            Button {
                model.back()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text(L("Inbox"))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(L("Back to the list (Esc)"))

            toolbarButton("chevron.up", help: L("Previous Message")) {
                if let previous = model.neighbour(of: message, offset: -1) { model.open(previous) }
            }
            .disabled(model.neighbour(of: message, offset: -1) == nil)
            .padding(.leading, 6)
            toolbarButton("chevron.down", help: L("Next Message")) {
                if let next = model.neighbour(of: message, offset: 1) { model.open(next) }
            }
            .disabled(model.neighbour(of: message, offset: 1) == nil)

            Spacer()

            if model.isBusy {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 6)
            }

            toolbarButton("arrowshape.turn.up.left", help: L("Reply")) { model.compose(.reply, for: current) }
            toolbarButton("arrowshape.turn.up.left.2", help: L("Reply All")) { model.compose(.replyAll, for: current) }
            toolbarButton("arrowshape.turn.up.right", help: L("Forward")) { model.compose(.forward, for: current) }
            toolbarButton("archivebox", help: L("Archive")) { model.remove(current, archive: true) }
            toolbarButton("trash", help: L("Move to Trash")) { model.remove(current, archive: false) }

            Menu {
                SnoozeMenuItems(model: model, message: current)
            } label: {
                toolbarIcon("clock")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("Remind Me"))
            .accessibilityLabel(L("Remind Me"))

            Menu {
                Button(current.isRead ? L("Mark as Unread") : L("Mark as Read")) { model.toggleRead(current) }
                Button(current.isFlagged ? L("Remove Flag") : L("Flag")) { model.toggleFlag(current) }
                Divider()
                if !current.senderAddress.isEmpty {
                    Button(model.people.isVIP(current.senderAddress) ? L("Remove Sender from VIPs") : L("Add Sender to VIPs")) {
                        model.toggleVIP(current)
                    }
                    Button(L("Mute Sender in MailBar")) { model.mute(current) }
                    Button(L("Copy Sender's Address")) {
                        model.copy(current.senderAddress, confirmation: L("Address copied"))
                    }
                    Divider()
                }
                Button(L("Copy Message Text")) {
                    model.copy(detail?.body ?? "", confirmation: L("Message text copied"))
                }
                .disabled(detail == nil)
                if detail?.html != nil, web.state != .failed {
                    Button(showsFormatted ? L("Show as Plain Text") : L("Show Formatted")) {
                        formatChoice = !showsFormatted
                    }
                }
                Divider()
                // The same as pinching; the keys are answered by the popover's own key
                // handling first, the shortcuts here only show them.
                Button(L("Zoom In")) { model.zoomMessage(1) }
                    .keyboardShortcut("+", modifiers: .command)
                Button(L("Zoom Out")) { model.zoomMessage(-1) }
                    .keyboardShortcut("-", modifiers: .command)
                Button(L("Actual Size")) { model.zoomMessage(0) }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
                Button(L("Open in Mail")) { model.openInMail(current) }
            } label: {
                toolbarIcon("ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("More"))
            .accessibilityLabel(L("More"))
        }
        .disabled(model.isBusy)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 14))
            .frame(width: 27, height: 24)
            .contentShape(Rectangle())
    }

    private func toolbarButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { toolbarIcon(symbol) }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }

    // MARK: Header

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // A subject is as long as its sender likes; the message needs the room.
                Text(message.displaySubject)
                    .font(.system(size: 15, weight: .semibold))
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(String(message.displaySubject.prefix(600)))
                if current.isFlagged {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
            }

            HStack(alignment: .top, spacing: 10) {
                AvatarView(
                    initials: message.senderInitials,
                    seed: message.senderAddress.isEmpty ? message.senderName : message.senderAddress,
                    size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(message.senderName)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        if model.people.isVIP(message.senderAddress) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.yellow)
                        }
                        if detail?.wasRepliedTo == true {
                            Image(systemName: "arrowshape.turn.up.left.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .help(L("You replied to this message"))
                                .accessibilityLabel(L("You replied to this message"))
                        }
                        Spacer(minLength: 4)
                        Text(message.date == .distantPast ? "" : message.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !message.senderAddress.isEmpty, message.senderAddress != message.senderName.lowercased() {
                        // Cut at the front when it is too long: the end says whose address it is.
                        Text(message.senderAddress)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .help(message.senderAddress)
                    }
                    if let detail, !detail.to.isEmpty {
                        Text(L("To: %@", detail.to))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    if let detail, !detail.cc.isEmpty {
                        Text(L("Cc: %@", detail.cc))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }

            extras
        }
    }

    /// What is special about how this message arrived: encrypted, signed, held for junk.
    private var marks: [(symbol: String, text: String)] {
        guard let detail else { return [] }
        var marks: [(String, String)] = []
        if detail.isJunk {
            marks.append(("exclamationmark.octagon", L("Mail marked this message as junk. It is shown as plain text, without pictures.")))
        }
        if detail.isEncrypted {
            marks.append(("lock.fill", L("Encrypted. This is the text as Mail decrypted it.")))
        }
        if detail.isSigned {
            marks.append(("signature", L("Signed. MailBar doesn't check signatures: open the message in Mail to see whether this one is valid.")))
        }
        return marks
    }

    /// Verification code, attachments and unsubscribe link, when the message has them.
    @ViewBuilder
    private var extras: some View {
        let code = model.code(for: current) ?? detail.flatMap { CodeDetector.code(subject: message.subject, text: $0.body) }
        let marks = self.marks
        if code != nil || detail?.attachments.isEmpty == false || detail?.unsubscribe != nil || !marks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(marks, id: \.text) { mark in
                    Label(mark.text, systemImage: mark.symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let code {
                    Button {
                        model.copyCode(code)
                    } label: {
                        Label(L("Copy Code %@", code), systemImage: "doc.on.doc")
                            .monospacedDigit()
                    }
                    .controlSize(.small)
                }
                if let detail, !detail.attachments.isEmpty {
                    Button {
                        model.openInMail(current)
                    } label: {
                        Label(attachmentSummary(detail.attachments), systemImage: "paperclip")
                            .font(.caption)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.borderless)
                    .help(L("Open in Mail to view or save the attachments"))
                }
                if let unsubscribe = detail?.unsubscribe {
                    Button {
                        NSWorkspace.shared.open(unsubscribe)
                    } label: {
                        Label(L("Unsubscribe from this mailing list"), systemImage: "minus.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help(unsubscribe.scheme == "mailto"
                        ? L("Opens a message to the list's unsubscribe address")
                        : L("Opens %@ in your browser", unsubscribe.host ?? ""))
                }
            }
        }
    }

    private func attachmentSummary(_ names: [String]) -> String {
        let shown = names.prefix(3).joined(separator: ", ")
        let rest = names.count - 3
        let list = rest == 1 ? L("%@ and 1 more", shown) : rest > 1 ? L("%@ and %d more", shown, rest) : shown
        return L("%@ · open in Mail to view", list)
    }

    // MARK: Body

    @ViewBuilder
    private var bodyBlock: some View {
        if let detail {
            if detail.body.isEmpty {
                Text(L("This message has no text. Open it in Mail to see it."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                if detail.html != nil, web.state == .failed {
                    Text(L("This message couldn't be shown the way it was formatted. This is its text."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(main)
                    .font(.system(size: 13 * model.prefs.textScale))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let quoted {
                    Button {
                        showQuoted.toggle()
                    } label: {
                        Label(
                            showQuoted ? L("Hide Earlier Messages") : L("Show Earlier Messages"),
                            systemImage: showQuoted ? "chevron.down" : "chevron.right")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    if showQuoted {
                        Text(quoted)
                            .font(.system(size: 12.5 * model.prefs.textScale))
                            .lineSpacing(2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) {
                                Rectangle()
                                    .fill(Color.secondary.opacity(0.35))
                                    .frame(width: 2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if detail.isTruncated {
                    Button(L("Message shortened · open in Mail for the rest")) {
                        model.openInMail(current)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
        } else if let loadError {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Couldn't load this message"))
                    .font(.callout.weight(.medium))
                Text(loadError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button(L("Try Again")) {
                        Task { await load() }
                    }
                    if model.snoozes.item(for: message.stableKey) != nil {
                        Button(L("Cancel Reminder")) {
                            model.unsnooze(message)
                            model.back()
                        }
                    }
                }
            }
        } else {
            HStack {
                Spacer()
                ProgressView()
                    .controlSize(.small)
                Spacer()
            }
            .padding(.top, 40)
        }
    }

    private func load() async {
        detail = nil
        loadError = nil
        quoted = nil
        showQuoted = false
        web.reset()
        htmlText = nil
        do {
            let loaded = try await model.loadDetail(for: message)
            let parts = BodyFormatter.splitQuoted(loaded.body)
            main = BodyFormatter.linkified(parts.main)
            quoted = parts.quoted.map(BodyFormatter.linkified)
            detail = loaded
            if let html = loaded.html {
                htmlText = await Task.detached(priority: .utility) { HTMLText.plainText(from: html) }.value
            }
        } catch {
            loadError = model.store.describe(error)
        }
    }
}

/// Keeps one web view for as long as a message is open, makes it only when the message turns
/// out to need one, and holds what it reports for the views to read.
///
/// The web view's controller keeps the closures it reports through. They are made here and
/// hold this object weakly: nothing the controller keeps may keep the controller, or the web
/// view of every message ever opened would stay, with the process that draws it.
@MainActor
@Observable
final class WebHolder {
    private(set) var state: MailWebController.State = .idle
    /// What the formatted message says, as it is drawn on screen.
    private(set) var shownText: String?
    /// Where the link under the pointer leads.
    private(set) var hoveredLink: URL?
    /// A link that names one site and opens another, waiting for a yes.
    var doubtfulLink: MailLink?
    /// What the bar above that link says: worked out once, not each time the bar is drawn.
    private(set) var doubtfulWarning = ""

    @ObservationIgnored private var made: MailWebController?

    var controller: MailWebController {
        if let made { return made }
        let controller = MailWebController()
        controller.onState = { [weak self, weak controller] state in
            guard let self else { return }
            self.state = state
            if state == .shown {
                Task { @MainActor [weak self] in
                    let text = await controller?.visibleText()
                    self?.shownText = text
                }
            }
        }
        controller.onLink = { [weak self] in self?.follow($0) }
        controller.onHover = { [weak self] in self?.hoveredLink = $0 }
        made = controller
        return controller
    }

    /// True while two fingers moving sideways move the page itself.
    var movesSideways: Bool { made?.movesSideways ?? false }

    /// Opens a link the reader clicked, or asks first when it names one site and leads to
    /// another.
    func follow(_ link: MailLink) {
        if HTMLMail.isDeceptive(link) {
            doubtfulWarning = HTMLMail.warning(for: link)
            doubtfulLink = link
        } else {
            NSWorkspace.shared.open(link.url)
        }
    }

    /// Before another message is read into the same view.
    func reset() {
        state = made?.state ?? .idle
        shownText = nil
        hoveredLink = nil
        doubtfulLink = nil
    }
}

/// Puts a message's web view into the SwiftUI layout.
struct MailWebHost: NSViewRepresentable {
    let controller: MailWebController

    func makeNSView(context: Context) -> WKWebView { controller.webView }

    func updateNSView(_ view: WKWebView, context: Context) {}
}
