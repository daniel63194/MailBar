import AppKit
import SwiftUI

/// The window shown on first launch: what MailBar does, the one permission it needs, and the
/// two choices worth making up front.
struct OnboardingView: View {
    let model: AppModel
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 76, height: 76)
                Text(L("Welcome to MailBar"))
                    .font(.title.weight(.semibold))
                Text(L("Your Mail inbox, one click away in the menu bar."))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 26)
            .padding(.bottom, 18)

            VStack(alignment: .leading, spacing: 13) {
                feature("envelope.open", L("Read and act without opening Mail"),
                        L("Open a message, reply, archive, flag or trash it from the menu bar."))
                feature("number.square", L("Verification codes in one click"),
                        L("When a sign-in code arrives, MailBar finds it and offers to copy it."))
                feature("clock", L("Remind me later"),
                        L("Hide a message until this evening, tomorrow or next week."))
                feature("star", L("VIPs, muted senders and quiet hours"),
                        L("Decide whose mail stands out, whose stays out of the way, and when you are not to be disturbed."))
            }
            .padding(.horizontal, 34)

            Divider()
                .padding(.vertical, 18)

            VStack(alignment: .leading, spacing: 12) {
                connection
                Toggle(L("Open MailBar at login"), isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }))
                Picker(L("Notify me about"), selection: Binding(
                    get: { model.prefs.notifyMode },
                    set: { model.setNotifyMode($0) })
                ) {
                    ForEach(NotifyMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .fixedSize()
                if model.prefs.hotKeyEnabled, !model.hotKeyFailed {
                    Text(L("Tip: press %@ in any app to open MailBar.", model.prefs.hotKey.display))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 34)

            HStack {
                Spacer()
                Button(L("Start Using MailBar"), action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
            .padding(.horizontal, 34)
            .padding(.top, 20)
            .padding(.bottom, 22)
        }
        .frame(width: 540)
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 19))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Where the connection to Mail stands, with the one thing to do about it.
    @ViewBuilder
    private var connection: some View {
        switch model.store.phase {
        case .loaded:
            Label(
                model.store.accounts.count == 1
                    ? L("Connected to Mail: 1 account")
                    : L("Connected to Mail: %d accounts", model.store.accounts.count),
                systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .needsPermission:
            HStack {
                Label(L("MailBar needs your permission to read Mail."), systemImage: "lock")
                Spacer()
                Button(L("Open Privacy Settings")) { model.store.openAutomationSettings() }
                Button(L("Try Again")) { Task { await model.store.refresh("welcome", userInitiated: true) } }
            }
        case .mailNotRunning:
            HStack {
                Label(L("Mail isn't open."), systemImage: "envelope")
                Spacer()
                Button(L("Open Mail")) { model.store.openMail() }
            }
        case .failed(let message):
            HStack {
                Label(message, systemImage: "exclamationmark.triangle")
                    .lineLimit(2)
                Spacer()
                Button(L("Try Again")) { Task { await model.store.refresh("welcome", userInitiated: true) } }
            }
        case .loading:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(L("Connecting to Mail… If macOS asks, choose Allow."))
            }
        }
    }
}
