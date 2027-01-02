import Foundation

/// Display data only: certificates and reader models are mapped outside the design system.
struct IdentityCardContent: Equatable {
    let reader: String
    let surname: String?
    let givenNames: String?
    let validUntil: String?
    let issuer: String?
    let hasIdentity: Bool
    let problem: String?
    let hueShift: Double
    let accessibilityLabel: String
    let labels: IdentityCardLabels
    var isRomanian = false

    /// Read-only card dates use spaces. Review fields keep their editable format.
    static func documentBirthDate(_ text: String) -> String {
        printedDate(text, separator: " ")
    }

    static func documentExpiryDate(_ text: String) -> String {
        printedDate(text, expiry: true, separator: " ")
    }

    /// Certificate dates follow the same day-month-year presentation as the card.
    static func certificateExpiryDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd MM yyyy"
        return formatter.string(from: date)
    }

    /// DG11 supplies YYYYMMDD when available. For a YYMMDD birth date from the printed rows or DG1,
    /// use the most recent matching birthday that is not in the future. Keep the card's calendar day.
    static func printedDate(_ text: String, expiry: Bool = false, separator: String = ".", today: Date = Date()) -> String {
        guard text.count == 6 || text.count == 8, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return text }
        let day = String(text.suffix(2)), month = String(text.suffix(4).prefix(2))
        var year = String(text.dropLast(4))
        if text.count == 6 {
            if expiry {
                year = "20" + year
            } else if let yy = Int(year), let mm = Int(month), let dd = Int(day) {
                let calendar = Calendar(identifier: .gregorian)
                let now = calendar.component(.year, from: today)
                var candidate = now - now % 100 + yy
                if (candidate, mm, dd) > (now, calendar.component(.month, from: today), calendar.component(.day, from: today)) {
                    candidate -= 100
                }
                // A century year can have a leap day only when it is a multiple of 400.
                if yy == 0, mm == 2, dd == 29 { candidate -= candidate % 400 }
                year = String(candidate)
            }
        }
        return [day, month, year].joined(separator: separator)
    }
}
