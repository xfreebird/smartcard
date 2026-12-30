import SwiftUI
import MoldSignKit

struct PresentedError: Equatable {
    let messageText: PresentationText
    let recoveryText: PresentationText
    var message: String { messageText.text }
    var recovery: String { recoveryText.text }
    /// The document got no timestamp: the Sign page also explains signing without internet.
    var needsInternet: Bool { messageText == .localized(.timestamp_failed) }
}
