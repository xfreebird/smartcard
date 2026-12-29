import Foundation
import MoldSignKit

enum ConsentAnswer: Equatable { case deny, sign, signAndTrust }

/// A browser or local application asking for a signature (SEC-02).
struct ConsentRequest {
    let request: BridgeRequest
    let holder: String
    let hasStoredPIN: Bool
    /// Only a certificate matched to a connected reader qualifies for temporary trust.
    var localCertificateID: String?

    var trustOrigin: String? {
        guard let localCertificateID, !localCertificateID.isEmpty,
              request.certificateSHA1 == nil || request.certificateSHA1 == localCertificateID,
              !request.requiresNativePIN, !request.remoteCard, !request.contactlessCard, !request.isUSBToken,
              !request.usesIDPrimeMPassProvider,
              request.operation == .signData, request.batchSession == nil,
              request.inputPaths.isEmpty, request.outputPath == nil,
              let origin = request.origin,
              BridgeOriginPolicy.vendorDefault.allows(origin: origin, moldSignHeader: nil) else { return nil }
        return origin
    }

    var originHost: String {
        request.origin.flatMap { URL(string: $0)?.host } ?? L10n.text(.ui_a_local_application)
    }

    var documentNames: [String] {
        if !request.inputPaths.isEmpty { return request.inputPaths }
        if !request.documentNames.isEmpty { return request.documentNames }
        return [request.documentName ?? L10n.text(.linux_data_to_sign)]
    }

    var usesPagePIN: Bool {
        request.pinIncluded && !request.remoteCard && !request.requiresNativePIN && !request.isUSBToken &&
            !request.usesIDPrimeMPassProvider && request.inputPaths.isEmpty
    }
}
