import AppKit
import SwiftUI

extension SettingsTab {
    var title: String {
        switch self {
        case .general: return L("General")
        case .messages: return L("Messages")
        case .notifications: return L("Notifications")
        case .people: return L("People")
        case .about: return L("About")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .messages: return "envelope.open"
        case .notifications: return "bell"
        case .people: return "person.2"
        case .about: return "info.circle"
        }
    }
}

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    tabButton(tab)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 8)
            Divider()
            Group {
                switch model.settingsTab {
                case .general: GeneralSettings(model: model, prefs: model.prefs)
                case .messages: MessageSettings(model: model, prefs: model.prefs)
                case .notifications: NotificationSettings(model: model, prefs: model.prefs)
                case .people: PeopleSettings(model: model)
                case .about: AboutSettings(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 580, height: 620)
    }

    /// One tab of the bar at the top, in the style of a Mac preferences window.
    private func tabButton(_ tab: SettingsTab) -> some View {
        let selected = model.settingsTab == tab
        return Button {
            model.settingsTab = tab
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 18))
                    .frame(height: 22)
                Text(tab.title)
                    .font(.system(size: 11))
                    .lineLimit(1)
            }
            .frame(width: 90, height: 48)
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.primary.opacity(0.08) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

// MARK: - General

private struct GeneralSettings: View {
    let model: AppModel
    @Bindable var prefs: Preferences

    var body: some View {
        Form {
            Section(L("Startup")) {
                Toggle(L("Open MailBar at login"), isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                if let error = model.launchAtLoginError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle(L("Open Mail in the background when it isn't running"), isOn: $prefs.keepMailRunning)
            }

            Section(L("Inbox")) {
                Picker(L("Check for new mail"), selection: $prefs.refreshInterval) {
                    Text(L("Every 30 seconds")).tag(30)
                    Text(L("Every minute")).tag(60)
                    Text(L("Every 5 minutes")).tag(300)
                    Text(L("Every 15 minutes")).tag(900)
                }
                Picker(L("Messages per account"), selection: $prefs.maxMessages) {
                    ForEach([10, 20, 30, 50], id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                Toggle(L("Show a preview of each message"), isOn: $prefs.showPreviews)
                Toggle(L("Mark messages as read when I open them here"), isOn: $prefs.markReadOnOpen)
            }

            Section(L("Menu bar")) {
                Picker(L("Number next to the icon"), selection: $prefs.badgeMode) {
                    ForEach(BadgeMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                LabeledContent(L("Shortcut to open MailBar")) {
                    HStack(spacing: 8) {
                        HotKeyRecorder(model: model)
                            .disabled(!prefs.hotKeyEnabled)
                        Toggle(L("On"), isOn: $prefs.hotKeyEnabled)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                    }
                }
                if model.hotKeyFailed {
                    Label(L("This shortcut is used by another app. Choose a different one."), systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Messages

/// Reading, replying and the trackpad.
private struct MessageSettings: View {
    let model: AppModel
    @Bindable var prefs: Preferences

    var body: some View {
        Form {
            Section(L("Reading")) {
                Picker(L("Show messages"), selection: $prefs.showFormatted) {
                    Text(L("As the sender formatted them")).tag(true)
                    Text(L("As plain text")).tag(false)
                }
                Toggle(L("Load pictures from the internet"), isOn: $prefs.loadRemoteContent)
                Text(L("When this is off, a message shows only the pictures it carries. Loading the others tells the sender that you opened the message, when, and roughly where you are."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.people.trusted.isEmpty {
                    LabeledContent(model.people.trusted.count == 1
                        ? L("1 sender always loads pictures")
                        : L("%d senders always load pictures", model.people.trusted.count)) {
                        Button(L("Forget Them")) { model.people.clearTrusted() }
                    }
                }
                Picker(L("Size of the MailBar window"), selection: $prefs.popoverSize) {
                    ForEach(PopoverSize.allCases, id: \.self) { size in
                        Text(size.title).tag(size)
                    }
                }
            }

            Section(L("Replying")) {
                Picker(L("After Send, wait"), selection: $prefs.sendDelay) {
                    Text(L("Don't wait")).tag(0)
                    Text(L("5 seconds")).tag(5)
                    Text(L("10 seconds")).tag(10)
                    Text(L("30 seconds")).tag(30)
                }
                Text(L("While MailBar waits, Undo takes the reply back. Mail sends it from the account that received the message."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(L("Include the original message in replies"), isOn: $prefs.quoteOriginal)
                Text(L("Replies are sent as plain text. A few mail programs show them indented, or with “>” before each line. For formatting or attachments, use Continue in Mail."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section(L("Trackpad")) {
                Picker(L("Swipe a message to the right"), selection: $prefs.swipeRightAction) {
                    ForEach(SwipeAction.allCases, id: \.self) { action in
                        Text(action.title).tag(action)
                    }
                }
                Picker(L("Swipe a message to the left"), selection: $prefs.swipeLeftAction) {
                    ForEach(SwipeAction.allCases, id: \.self) { action in
                        Text(action.title).tag(action)
                    }
                }
                Text(L("Pull the list down to check for new mail. In a message, swipe right to go back to the list, and pinch or press ⌘+ and ⌘− to zoom."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Notifications

private struct NotificationSettings: View {
    let model: AppModel
    @Bindable var prefs: Preferences

    var body: some View {
        Form {
            Section {
                Picker(L("Notify me about"), selection: Binding(
                    get: { prefs.notifyMode },
                    set: { model.setNotifyMode($0) })
                ) {
                    ForEach(NotifyMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                if prefs.notifyMode != .off, model.notificationsAllowed == false {
                    HStack {
                        Label(L("Notifications for MailBar are turned off in System Settings."), systemImage: "exclamationmark.triangle")
                            .font(.caption)
                        Spacer()
                        Button(L("Open Settings")) { model.openNotificationSettings() }
                            .controlSize(.small)
                    }
                }
                Toggle(L("Play a sound"), isOn: $prefs.notifySound)
                    .disabled(prefs.notifyMode == .off)
            } footer: {
                Text(L("Mail shows its own notifications as well. To avoid seeing each message twice, turn off Mail's in System Settings › Notifications › Mail."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                Toggle(L("Quiet hours"), isOn: $prefs.quietEnabled)
                if prefs.quietEnabled {
                    DatePicker(L("From"), selection: time(\.quietStart), displayedComponents: .hourAndMinute)
                    DatePicker(L("To"), selection: time(\.quietEnd), displayedComponents: .hourAndMinute)
                }
            } footer: {
                Text(L("During quiet hours only verification codes come through. Reminders you set always do."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(prefs.notifyMode == .off)

            Section(L("Verification codes")) {
                Toggle(L("Copy codes to the clipboard as soon as they arrive"), isOn: $prefs.autoCopyCodes)
            }
        }
        .formStyle(.grouped)
    }

    /// Presents a minutes-after-midnight setting as a time of day.
    private func time(_ keyPath: ReferenceWritableKeyPath<Preferences, Int>) -> Binding<Date> {
        Binding(
            get: {
                let minutes = prefs[keyPath: keyPath]
                return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                prefs[keyPath: keyPath] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }
}

// MARK: - People

private struct PeopleSettings: View {
    let model: AppModel

    var body: some View {
        Form {
            SenderList(
                title: L("VIPs"),
                explanation: L("Mail from these senders gets a star, its own filter, and can be the only mail you are notified about."),
                entries: model.people.vips,
                add: { model.people.setVIP($0, true) },
                remove: { model.people.setVIP($0, false) })
            SenderList(
                title: L("Muted"),
                explanation: L("Mail from these senders is hidden in MailBar. It stays untouched in Mail."),
                entries: model.people.muted,
                add: { model.people.setMuted($0, true) },
                remove: { model.people.setMuted($0, false) })
        }
        .formStyle(.grouped)
    }
}

private struct SenderList: View {
    let title: String
    let explanation: String
    let entries: [String]
    let add: (String) -> Bool
    let remove: (String) -> Void

    @State private var draft = ""
    @State private var rejected = false

    var body: some View {
        Section {
            ForEach(entries, id: \.self) { entry in
                HStack {
                    Text(entry)
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        remove(entry)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help(L("Remove"))
                    .accessibilityLabel(L("Remove %@", entry))
                }
            }
            HStack {
                TextField("", text: $draft, prompt: Text(L("name@example.com or @example.com")))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .accessibilityLabel(L("Address or domain to add"))
                    .onSubmit(submit)
                Button(L("Add"), action: submit)
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if rejected {
                Text(L("Enter a full address, or @ and a domain for everyone at that domain."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(title)
        } footer: {
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func submit() {
        rejected = !add(draft)
        if !rejected { draft = "" }
    }
}

// MARK: - About

private struct AboutSettings: View {
    let model: AppModel
    @State private var copied = false
    @State private var confirmDeleteDrafts = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Product.name)
                            .font(.title2.weight(.semibold))
                        Text(L("Version %@ (%@)", Product.version, Product.build))
                            .foregroundStyle(.secondary)
                        if !Product.copyright.isEmpty {
                            Text(Product.copyright)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section(L("Privacy")) {
                Text(L("MailBar reads your mail from the Mail app on this Mac and shows it to you. It has no server and no account, collects no analytics, and sends your mail nowhere. A reply you write here is handed to Mail, and Mail sends it. Sender, subject and a short preview of your most recent messages are kept on this Mac so the list opens instantly."))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Clear Stored Messages and Previews")) { model.clearCaches() }
                Text(L("A reply you begin in MailBar and don't send is kept on this Mac as well, until you send or discard it."))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if model.drafts.hasUnreadableCopies {
                    // Somebody's unsent words: say that they exist and where, instead of
                    // leaving them in a file nobody knows about.
                    HStack(alignment: .firstTextBaseline) {
                        Label(L("MailBar couldn't read some of the drafts it had saved. They are kept in a file on this Mac; Delete Drafts removes that file too."),
                              systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if let copy = model.drafts.newestUnreadableCopy {
                            Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([copy]) }
                        }
                    }
                }
                Button(model.drafts.keys.count > 1
                    ? L("Delete %d Drafts…", model.drafts.keys.count)
                    : L("Delete Drafts…")) { confirmDeleteDrafts = true }
                    .disabled(model.drafts.keys.isEmpty && !model.drafts.hasUnreadableCopies)
                    .confirmationDialog(L("Delete every reply you began and didn't send?"), isPresented: $confirmDeleteDrafts) {
                        Button(L("Delete Drafts"), role: .destructive) { model.deleteDrafts() }
                        Button(L("Cancel"), role: .cancel) {}
                    } message: {
                        Text(model.drafts.hasUnreadableCopies
                            ? L("This can't be undone. The file with the drafts MailBar couldn't read is deleted too.")
                            : L("This can't be undone."))
                    }
            }

            Section(L("Help")) {
                HStack {
                    if let website = Product.websiteURL {
                        Button(L("Website")) { NSWorkspace.shared.open(website) }
                    }
                    if let email = Product.supportEmail, let url = URL(string: "mailto:\(email)") {
                        Button(L("Contact Support")) { NSWorkspace.shared.open(url) }
                    }
                    Button(copied ? L("Copied") : L("Copy Diagnostics")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(model.diagnostics, forType: .string)
                        copied = true
                    }
                    .help(L("Technical details for a support request. No mail content is included."))
                }
                if Product.updateFeedURL != nil {
                    HStack {
                        Button(L("Check for Updates")) { model.checkForUpdates() }
                        if let status = model.updateStatus {
                            Text(status)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        if let update = model.availableUpdate {
                            Button(L("Download")) { NSWorkspace.shared.open(update.url) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
