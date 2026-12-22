import Foundation

/// A typed catalog key keeps translated sentence order separate from user/card data.
/// A number (`%1$d`) is passed as its text, like every other argument.
func localized(_ key: L10n.Key, _ arguments: String...) -> String {
    let format = L10n.text(key).replacingOccurrences(of: #"%(\d+)\$[sd]"#, with: "%$1$@", options: .regularExpression)
    return String(format: format, arguments: arguments)
}
