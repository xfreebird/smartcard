/// Keep the user's chosen reader while the operating system temporarily reports no card in it.
/// The UI can use the first available card as a fallback until the preferred reader returns.
enum ReaderSelectionPolicy {
    static func preferredReader(previous: String?, available: [String]) -> String? {
        previous ?? available.first
    }

    static func activeReader(preferred: String?, available: [String]) -> String? {
        if let preferred, available.contains(preferred) { return preferred }
        return available.first
    }
}

#if os(macOS)
/// Only a probing → valid pair inside the same PC/SC reset belongs to the original insertion.
/// Removed, mute, unannounced replacement and missing readers always end the exemption.
struct ReaderResetWindow {
    private var reader: String?
    private var probing = false

    mutating func begin(_ name: String) {
        reader = name
        probing = false
    }

    mutating func observeProbe(_ name: String) -> Bool {
        guard name == reader else { return false }
        probing = true
        return true
    }

    /// A valid state without an observed probe is an ordinary reader event.
    mutating func restored(_ name: String) -> Bool {
        guard name == reader, probing else { return false }
        _ = end(name)
        return true
    }

    /// An unresolved probe must be published as soon as the operation returns.
    @discardableResult mutating func end(_ name: String) -> Bool {
        guard reader == name else { return false }
        reader = nil
        defer { probing = false }
        return probing
    }
}
#endif
