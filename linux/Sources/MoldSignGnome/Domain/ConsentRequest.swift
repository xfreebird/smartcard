import Foundation
import MoldSignKit

/// A browser or local application asking for a signature (SEC-02).
struct ConsentRequest {
    let request: BridgeRequest
    let holder: String
    let hasStoredPIN: Bool

    var originHost: String {
        request.origin.flatMap { URL(string: $0)?.host } ?? L10n.text(.ui_a_local_application)
    }

    var documentNames: [String] {
        if !request.inputPaths.isEmpty { return request.inputPaths }
        if !request.documentNames.isEmpty { return request.documentNames }
        return [request.documentName ?? L10n.text(.linux_data_to_sign)]
    }

    var usesPagePIN: Bool {
        request.pinIncluded && !request.remoteCard && !request.requiresNativePIN && request.inputPaths.isEmpty
    }
}
