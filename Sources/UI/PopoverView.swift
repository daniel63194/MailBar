import SwiftUI

struct PopoverView: View {
    @Bindable var model: AppModel
    @State private var confirmMarkAll = false

    var body: some View {
        ZStack(alignment: .bottom) {
            screen
            NoticeStack(model: model)
                .padding(.bottom, 46)
        }
        .frame(width: model.viewSize.width, height: model.viewSize.height)
        .coordinateSpace(name: GestureSpace.popover)
        .onChange(of: model.opened?.id) { old, _ in
            // The view of a message has just gone away.
            if old != nil { model.settleKeyboard() }
        }
    }

    /// The list stays where it is under an open message: a swipe to the right moves the
    /// message aside and shows it, and it is still scrolled to the same place afterwards.
    private var screen: some View {
        ZStack {
            listScreen
                .opacity(model.opened == nil || model.gestures.isMovingBack ? 1 : 0)
                .allowsHitTesting(model.opened == nil)
                .accessibilityHidden(model.opened != nil)
            if let opened = model.opened {
                BackSwipeContainer(gestures: model.gestures) {
                    MessageDetailView(model: model, message: opened)
                        .id(opened.id)
                }
            }
        }
    }

    private var listScreen: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ReplyProblemBar(model: model)
            PullToRefresh(gestures: model.gestures) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(GeometryReader { proxy in
                Color.clear.preference(key: ListFrameKey.self, value: proxy.frame(in: .named(GestureSpace.popover)))
            })
            .onPreferenceChange(ListFrameKey.self) { model.gestures.listFrame = $0 }
            Divider()
            footer
        }
        .confirmationDialog(
            model.unreadListed.count == 1
                ? L("Mark 1 message as read?")
                : L("Mark %d messages as read?", model.unreadListed.count),
            isPresented: $confirmMarkAll
        ) {
            Button(L("Mark as Read")) { model.markAllRead() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("This marks the unread messages in this list as read in Mail."))
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    accountPicker
                    if listIsShown {
                        Text(model.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                headerButton("square.and.pencil", help: L("New Message")) { model.newMessage() }
                Button {
                    Task { await model.store.refresh("refresh button", userInitiated: true) }
                } label: {
                    ZStack {
                        Image(systemName: "arrow.clockwise")
                            .opacity(model.store.isRefreshing ? 0 : 1)
                        if model.store.isRefreshing {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(model.store.isRefreshing)
                .help(L("Refresh"))
                .accessibilityLabel(L("Refresh"))
            }
            if listIsShown {
                SearchField(text: $model.searchText, focusTick: model.searchFocusTick)
                FilterChips(model: model)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 9)
    }

    private func headerButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }

    /// The title doubles as the account switcher when Mail has more than one account.
    @ViewBuilder
    private var accountPicker: some View {
        @Bindable var prefs = model.prefs
        if model.store.accounts.count > 1 {
            Menu {
                Picker(L("Account"), selection: $prefs.selectedAccountID) {
                    Text(L("All Inboxes")).tag("")
                    ForEach(model.store.accounts) { account in
                        Text(account.unread > 0 ? "\(account.name) (\(account.unread.formatted()))" : account.name)
                            .tag(account.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(model.store.selectedAccount?.name ?? L("All Inboxes"))
                        .font(.headline)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("Choose which account to show"))
        } else {
            Text(model.store.accounts.first?.name ?? L("Inbox"))
                .font(.headline)
                .lineLimit(1)
        }
    }

    // MARK: Content

    /// False while the popover shows a status (Mail closed, no permission, first load) in
    /// place of messages.
    private var listIsShown: Bool {
        switch model.store.phase {
        case .mailNotRunning, .needsPermission: return false
        case .failed, .loading: return !model.store.messages.isEmpty
        case .loaded: return true
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.store.phase {
        case .mailNotRunning:
            StatusView(
                symbol: "envelope",
                title: L("Mail isn't open"),
                detail: L("MailBar shows the messages from the Mail app. Open Mail to see them here."),
                primary: (L("Open Mail"), { model.store.openMail() }))
        case .needsPermission:
            StatusView(
                symbol: "lock",
                title: L("Permission needed"),
                detail: L("Allow MailBar to control Mail in System Settings › Privacy & Security › Automation, then try again."),
                primary: (L("Open Privacy Settings"), { model.store.openAutomationSettings() }),
                secondary: (L("Try Again"), { Task { await model.store.refresh("try again", userInitiated: true) } }))
        case .failed(let message) where model.store.messages.isEmpty:
            StatusView(
                symbol: "exclamationmark.triangle",
                title: L("Couldn't read your mail"),
                detail: message,
                primary: (L("Try Again"), { Task { await model.store.refresh("try again", userInitiated: true) } }))
        case .loading where model.store.messages.isEmpty:
            VStack(spacing: 10) {
                ProgressView()
                Text(L("Loading your mail…"))
                    .font(.callout)
                Text(L("If macOS asks, allow MailBar to control Mail."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
        default:
            messageList
        }
    }

    @ViewBuilder
    private var messageList: some View {
        let rows = model.listed
        if rows.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    // Says how far the list is scrolled: only at its very top does pulling
                    // it down refresh.
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: ListTopKey.self, value: Double(geometry.frame(in: .named(GestureSpace.list)).minY))
                    }
                    .frame(height: 0)
                    LazyVStack(spacing: 1) {
                        ForEach(rows) { message in
                            MessageRow(model: model, message: message, showsAccount: showsAccountName(of: message))
                                .id(message.id)
                        }
                        if model.prefs.filter != .drafts, model.prefs.filter != .snoozed {
                            Text(L("These are your most recent messages. Older ones are in Mail."))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                                .padding(.bottom, 4)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                }
                .coordinateSpace(name: GestureSpace.list)
                .onPreferenceChange(ListTopKey.self) { model.gestures.listTop = $0 ?? 0 }
                .onPreferenceChange(RowFramesKey.self) { model.gestures.rowFrames = $0 }
                .onDisappear {
                    model.gestures.listTop = 0
                    model.gestures.rowFrames = [:]
                }
                .onChange(of: model.highlightedID) { _, target in
                    if let target { proxy.scrollTo(target) }
                }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            StatusView(
                symbol: "magnifyingglass",
                title: L("No results"),
                detail: L("Nothing among your recent messages matches “%@”. Search in Mail for older mail.", model.searchText))
        } else {
            switch model.prefs.filter {
            case .all:
                StatusView(symbol: "tray", title: L("No messages"), detail: L("This inbox is empty."))
            case .unread:
                StatusView(
                    symbol: "checkmark.circle", title: L("No unread messages"),
                    detail: L("Nothing unread among your recent mail."))
            case .vip:
                StatusView(
                    symbol: "star", title: L("No VIP messages"),
                    detail: L("Right-click a message and choose Add Sender to VIPs. Their mail will collect here."))
            case .flagged:
                StatusView(
                    symbol: "flag", title: L("No flagged messages"),
                    detail: L("Messages you flag here or in Mail show up in this list."))
            case .snoozed:
                StatusView(
                    symbol: "clock", title: L("Nothing snoozed"),
                    detail: L("Use Remind Me on a message to hide it until a better time."))
            case .drafts:
                StatusView(
                    symbol: "pencil.line", title: L("No drafts"),
                    detail: L("A reply you begin here and don't send is kept with its message, and listed here."))
            }
        }
    }

    /// Every row says its account when all of them are shown; with one account chosen, only
    /// a row from another one does (a draft listed there because it holds up a reply).
    private func showsAccountName(of message: MailMessage) -> Bool {
        let selected = model.prefs.selectedAccountID
        return selected.isEmpty ? model.store.accounts.count > 1 : message.accountID != selected
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button(L("Open Mail")) { model.store.openMail() }
                .buttonStyle(.borderless)

            Spacer()

            footerStatus

            Menu {
                Button(L("Settings…")) { model.showSettings(model.settingsTab) }
                    .keyboardShortcut(",")
                Divider()
                Button(L("Mark All as Read…")) { confirmMarkAll = true }
                    .disabled(model.unreadListed.isEmpty)
                if model.prefs.notifyMode != .off {
                    Button(model.prefs.isPaused ? L("Resume Notifications") : L("Pause Notifications for 1 Hour")) {
                        model.setNotificationsPaused(!model.prefs.isPaused)
                    }
                }
                Divider()
                Button(L("About MailBar")) { model.showSettings(.about) }
                Button(L("Quit MailBar")) { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "gearshape")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("Settings and more"))
            .accessibilityLabel(L("Settings and more"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var footerStatus: some View {
        if let error = model.actionError {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .help(error)
        } else if let updated = model.store.lastUpdated {
            Text(L("Updated %@", updated.formatted(date: .omitted, time: .shortened)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
