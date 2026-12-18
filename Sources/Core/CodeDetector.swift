import Foundation

/// Finds a one-time verification code ("Your code is 482913") in the subject and the first
/// lines of a message, so it can be copied with one click.
///
/// It is deliberately cautious: a number only counts when the text talks about a code, and
/// order numbers, prices, dates, years and phone numbers are left alone.
enum CodeDetector {
    static func code(subject: String, text: String) -> String? {
        // A subject is as long as its sender likes; a code stands at the front of one.
        let haystack = String(subject.prefix(300)) + "\n" + String(text.prefix(700))
        let ns = haystack as NSString
        let whole = NSRange(location: 0, length: ns.length)

        let strong = strongKeyword.matches(in: haystack, range: whole).map(\.range)
        let weak = weakKeyword.matches(in: haystack, range: whole).map(\.range)
        guard !strong.isEmpty || !weak.isEmpty else { return nil }

        var best: (distance: Int, code: String)?
        for match in candidate.matches(in: haystack, range: whole) {
            let range = match.range(at: 1)
            let digits = ns.substring(with: range).filter(\.isNumber)

            // "order 12345678", "tel. 0549 123456": a number introduced as something else.
            let leadStart = max(0, range.location - 28)
            let lead = ns.substring(with: NSRange(location: leadStart, length: range.location - leadStart))
            if notACode.firstMatch(in: lead, range: NSRange(location: 0, length: (lead as NSString).length)) != nil {
                continue
            }

            var distance = Int.max
            for keyword in strong {
                distance = min(distance, gap(from: keyword, to: range, maxBefore: 120, maxAfter: 60))
            }
            for keyword in weak {
                distance = min(distance, gap(from: keyword, to: range, maxBefore: 30, maxAfter: 30))
            }
            guard distance != Int.max else { continue }

            // A year is only a code when the text says so right before it ("code: 2024").
            if digits.count == 4, let year = Int(digits), (1990...2039).contains(year), distance > 12 {
                continue
            }
            if best == nil || distance < best!.distance {
                best = (distance, digits)
            }
        }
        return best?.code
    }

    /// Characters between a keyword and a candidate; a keyword that follows the number counts
    /// as a little further away than one that introduces it. Int.max when out of reach.
    private static func gap(from keyword: NSRange, to candidate: NSRange, maxBefore: Int, maxAfter: Int) -> Int {
        let keywordEnd = keyword.location + keyword.length
        let candidateEnd = candidate.location + candidate.length
        if keywordEnd <= candidate.location {
            let distance = candidate.location - keywordEnd
            return distance <= maxBefore ? distance : Int.max
        }
        if candidateEnd <= keyword.location {
            let distance = keyword.location - candidateEnd
            return distance <= maxAfter ? distance + 15 : Int.max
        }
        return Int.max
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants; a failure here is a programming error caught by the tests.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    /// Words that only ever introduce a one-time code.
    private static let strongKeyword = regex(
        #"\b(verification|verifica|verify|verifizierung|bestätigungscode|vérification|verificación|one[- ]time|otp|passcode|pass code|security code|codice di (?:sicurezza|accesso|conferma|autenticazione|controllo)|código de (?:verificación|seguridad|acceso)|2fa|two[- ]factor|due fattori|authenticat\w*|autenticazione|login code|sign[- ]in code|access code|confirmation code|codice temporaneo|password temporanea|temporary password)\b"#)

    /// Words that count only when they stand right next to the number.
    private static let weakKeyword = regex(#"\b(code|codice|código|kode|pin)\b"#)

    private static let notACode = regex(
        #"\b(promo\w*|discount|sconto|coupon|voucher|zip|postal|cap|order|ordine|bestellung|commande|invoice|fattura|rechnung|facture|tracking|spedizione|ticket|pratica|booking|prenotazione|tel|phone|telefono|cell|fax|iban|iva|vat)\b"#)

    /// 4 to 8 digits, or two groups of three ("123 456", "123-456"), not glued to letters,
    /// other digits, currency signs, or the separators of dates, times and decimals.
    private static let candidate = regex(
        #"(?<![\p{L}\d#/.,€$£+])(?<!\d[ -])(\d{3}[ -]\d{3}(?![ -]?\d)|\d{4,8}(?![ -]\d{3}))(?![\p{L}\d%€$£]|[/.,:-]\d)"#)
}
