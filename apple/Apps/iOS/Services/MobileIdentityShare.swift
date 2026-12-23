import Foundation
import MoldSignKit

/// A single computer request. Only opaque Keychain references are available to the
/// consent sheet. An already unlocked home-screen copy cannot satisfy the request.
struct MobileIdentityShare: Identifiable {
    let id = UUID()
    let computer: String
    let accounts: [String]

    @MainActor
    func payload(for der: Data, currentCertificate: () throws -> Data?,
                 approve: () async -> String?,
                 unlock: (String) async throws -> MobileIdentityVault.Copy?) async throws -> Data {
        func checkSelection() throws {
            try Task.checkCancellation()
            guard try currentCertificate() == der else { throw PhoneSignerFailure(.cardChanged) }
        }

        try checkSelection()
        guard !accounts.isEmpty else { throw PhoneSignerFailure(.noCard) }
        guard SigningService.CertificateSummary(der: der).subjectSerialNumber != nil else {
            throw PhoneSignerFailure(.cardChanged)
        }
        let selected = await approve()
        try checkSelection()
        guard let selected else { throw PhoneSignerFailure(.declined) }
        guard accounts.contains(selected) else { throw PhoneSignerFailure(.invalidRequest) }

        let copy = try await unlock(selected)
        try checkSelection()
        guard let copy else { throw PhoneSignerFailure(.noCard) }
        guard copy.account == selected, copy.certificateDER == nil || copy.certificateDER == der,
              copy.document.matchesSigningCertificate(der) else {
            throw PhoneSignerFailure(.cardChanged)
        }
        return try copy.document.savedPreview(certificateDER: der)
    }
}
