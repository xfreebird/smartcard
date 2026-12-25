import SwiftUI
import MoldSignKit

/// What the PIN sheet shows. `attemptsLeft` comes from the last 63Cx.
struct PinRequest: Identifiable {
    let id = UUID()
    let holder: String
    let attemptsLeft: Int?
    let canRemember: Bool
    let isEPass2003: Bool
    let documentNames: [String]
    let origin: String?

    init(holder: String, attemptsLeft: Int?, canRemember: Bool, documentNames: [String] = [],
         isEPass2003: Bool = false, origin: String? = nil) {
        self.holder = holder
        self.attemptsLeft = attemptsLeft
        self.isEPass2003 = isEPass2003
        self.canRemember = canRemember && !isEPass2003
        self.documentNames = documentNames
        self.origin = origin
    }

    func accepts(_ pin: String) -> Bool {
        if isEPass2003 { return ExperimentalTokens.acceptsPIN(pin) }
        return (4...8).contains(pin.count) && pin.allSatisfy(\.isNumber)
    }
}
