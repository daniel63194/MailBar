import Foundation

/// A part of a message that its HTML can show, such as an inline image.
struct MIMEResource: Equatable, Sendable {
    var mimeType: String
    var data: Data
}

/// A file attached to a message.
struct MIMEAttachment: Equatable, Sendable {
    /// The file's name as the sender gave it; empty when the part has none.
    var name: String
    var mimeType: String
    var byteCount: Int
}

/// One header line of a message, with its value decoded and unfolded.
struct MIMEHeader: Equatable, Sendable {
    var name: String
    var value: String
}

/// What a message's source holds, ready to show.
struct ParsedMail: Equatable, Sendable {
    /// The message's own header block exactly as it is in the source, folded lines included.
    var rawHeaders = ""
    /// The message's own headers in order, decoded.
    var headers: [MIMEHeader] = []
    /// The HTML body as text; nil when the message has none.
    var html: String?
    /// The plain-text body; nil when the message has none.
    var text: String?
    /// Parts the HTML refers to with cid: addresses, by content id (no angle brackets, lowercased).
    var inline: [String: MIMEResource] = [:]
    var attachments: [MIMEAttachment] = []
    /// True when parsing stopped early because the message was too deep or had too many parts.
    var isPartial = false
    /// True when the message, or a part of it, is encrypted (S/MIME or PGP). MailBar cannot read
    /// such a part, and must never quote its decrypted text into an unencrypted reply.
    var isEncrypted = false
    /// True when the message carries a signature (S/MIME or PGP). MailBar does not check signatures.
    var isSigned = false

    /// The first header with this name, whatever its capitalisation.
    func header(_ name: String) -> String? {
        let wanted = name.lowercased()
        return headers.first { $0.name.lowercased() == wanted }?.value
    }
}
