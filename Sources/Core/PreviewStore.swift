import Foundation
import Observation

/// The first lines of each message, shown under the subject and searched by the search field.
///
/// Reading a message's text is the slowest thing Mail does for us (about a second for a
/// newsletter), so previews are read a few at a time, only for messages that are actually on
/// screen, and kept on disk so each message is read once.
@MainActor
@Observable
final class PreviewStore {
    typealias Loader = ([String: [Int]]) async throws -> [(accountID: String, mailID: Int, text: String?)]

    /// Cleaned snippet per message key.
    private(set) var entries: [String: String]

    @ObservationIgnored private var codes: [String: String] = [:]
    @ObservationIgnored private var codeChecked: Set<String> = []
    /// Messages whose text couldn't be read; not asked again until the next launch.
    @ObservationIgnored private var failed: Set<String> = []
    @ObservationIgnored private var queue: [MailMessage] = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private let loader: Loader
    @ObservationIgnored var isEnabled = true
    /// True while something more urgent is talking to Mail. Mail answers one request at a
    /// time, and the state of the list matters more than the snippets under it.
    @ObservationIgnored var shouldYield: () -> Bool = { false }

    static let batchSize = 3
    static let maxStored = 600

    init(fileURL: URL?, loader: @escaping Loader) {
        self.fileURL = fileURL
        self.loader = loader
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            entries = saved
        } else {
            entries = [:]
        }
    }

    func text(for message: MailMessage) -> String? {
        let text = entries[message.stableKey]
        return text?.isEmpty == false ? text : nil
    }

    /// A verification code found in the subject or the preview, if any.
    func code(for message: MailMessage) -> String? {
        let key = message.stableKey
        let hasPreview = entries[key] != nil
        // Checked again once the preview arrives, since the code is usually in the text.
        let checkKey = hasPreview ? key + "#p" : key
        if !codeChecked.contains(checkKey) {
            codeChecked.insert(checkKey)
            codes[key] = CodeDetector.code(subject: message.subject, text: entries[key] ?? "")
        }
        return codes[key]
    }

    /// Asks for the preview of a message that came on screen.
    func request(_ message: MailMessage) {
        guard isEnabled, needsLoading(message), !queue.contains(where: { $0.id == message.id }) else { return }
        queue.append(message)
        startWorker()
    }

    /// Reads the previews of `messages` now and returns when they are in.
    func load(_ messages: [MailMessage]) async {
        let wanted = messages.filter(needsLoading)
        guard !wanted.isEmpty else { return }
        await fetch(wanted)
    }

    /// Puts previews in directly, for the sample scenes.
    func seed(_ texts: [String: String]) {
        entries.merge(texts) { _, new in new }
    }

    func clear() {
        entries = [:]
        codes = [:]
        codeChecked = []
        failed = []
        queue = []
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    /// Drops previews of messages that are no longer shown anywhere, keeping the file small.
    func prune(keeping keys: Set<String>) {
        guard entries.count > Self.maxStored else { return }
        entries = entries.filter { keys.contains($0.key) }
        scheduleSave()
    }

    private func needsLoading(_ message: MailMessage) -> Bool {
        entries[message.stableKey] == nil && !failed.contains(message.stableKey)
    }

    private func startWorker() {
        guard worker == nil else { return }
        worker = Task { [weak self] in
            // Let a burst of rows appearing settle into one batch.
            try? await Task.sleep(for: .milliseconds(250))
            while let self, !Task.isCancelled {
                // Newest requests first: they are what the user is looking at now.
                var waits = 0
                while self.shouldYield(), waits < 150 {
                    try? await Task.sleep(for: .milliseconds(200))
                    waits += 1
                }
                let batch = Array(self.queue.suffix(Self.batchSize))
                guard !batch.isEmpty else { break }
                self.queue.removeLast(batch.count)
                await self.fetch(batch.filter(self.needsLoading))
            }
            self?.worker = nil
        }
    }

    private func fetch(_ messages: [MailMessage]) async {
        guard !messages.isEmpty else { return }
        var ids: [String: [Int]] = [:]
        for message in messages { ids[message.accountID, default: []].append(message.mailID) }
        do {
            let rows = try await loader(ids)
            var texts: [String: String?] = [:]
            for row in rows { texts["\(row.accountID)#\(row.mailID)"] = row.text }
            for message in messages {
                if let text = texts[message.id] ?? nil {
                    entries[message.stableKey] = PreviewText.clean(text)
                } else {
                    failed.insert(message.stableKey)
                }
            }
            scheduleSave()
        } catch {
            // Mail is busy or closed; these messages are asked for again when they reappear.
        }
    }

    private func scheduleSave() {
        guard let fileURL, saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            self.saveTask = nil
            guard let data = try? JSONEncoder().encode(self.entries) else { return }
            try? data.write(to: fileURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }
    }
}
