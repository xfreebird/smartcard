import Foundation
import MoldSignKit

protocol DocumentSigning {
    func sign(_ item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary,
              progress: @escaping (SigningService.Step) -> Void) throws -> URL
}

protocol BatchSigning {
    /// Synchronous work. The caller supplies the execution queue and dispatches UI callbacks.
    func sign(_ items: [SignItem], pin: String, remember: Bool, pinSavePermit: PINSavePermit?, cert: SigningService.CertificateSummary,
              reader: String, progress: @escaping (SigningService.Step) -> Void,
              completed: (SignItem, Result<URL, Error>, Bool) -> Void) -> Error?
}

extension BatchSigning {
    /// Standalone/phone callers have no pending preference action to revoke.
    func sign(_ items: [SignItem], pin: String, remember: Bool, cert: SigningService.CertificateSummary,
              reader: String, progress: @escaping (SigningService.Step) -> Void,
              completed: (SignItem, Result<URL, Error>, Bool) -> Void) -> Error? {
        sign(items, pin: pin, remember: remember, pinSavePermit: nil, cert: cert, reader: reader,
             progress: progress, completed: completed)
    }
}

/// One frozen card identity and PIN for the entire batch. Continues after document failures; card and credential failures stop without retry.
final class BatchSigningService: BatchSigning {
    private let signer: any DocumentSigning
    private let vault: any PINStoring

    init(signer: any DocumentSigning, vault: any PINStoring) {
        self.signer = signer
        self.vault = vault
    }

    func sign(_ items: [SignItem], pin: String, remember: Bool, pinSavePermit: PINSavePermit?, cert: SigningService.CertificateSummary,
              reader: String, progress: @escaping (SigningService.Step) -> Void,
              completed: (SignItem, Result<URL, Error>, Bool) -> Void) -> Error? {
        guard !cert.requiresSingleDocument || items.count == 1 else { return CancellationError() }
        var savedPIN = false
        var triedSavingPIN = false
        for item in items {
            // Forget can leave the current signature to finish, but cannot authorize another PIN use.
            guard !cert.isUSBToken || pinSavePermit?.isCurrent != false else { return CancellationError() }
            do {
                let output = try signer.sign(item, pin: pin, reader: reader, expectedCertificate: cert, progress: progress)
                // Persist only after acceptance by the card, and attempt it at most once per batch.
                if let credentialID = cert.linuxPINCredentialID, remember && !triedSavingPIN {
                    triedSavingPIN = true
                    if let pinSavePermit {
                        savedPIN = pinSavePermit.perform({ [vault = self.vault] in
                            try vault.save(pin, certID: credentialID, holder: cert.holder)
                        }, ifRevoked: { [vault = self.vault] in _ = vault.delete(certID: credentialID) })
                    } else {
                        savedPIN = (try? vault.save(pin, certID: credentialID, holder: cert.holder)) != nil
                    }
                }
                completed(item, .success(output), savedPIN)
            } catch {
                if let credentialID = cert.linuxPINCredentialID, SavedPINFailure.invalidates(error) {
                    vault.delete(certID: credentialID)
                }
                // A failed token operation may have consumed an attempt. Never submit its PIN on a later document.
                if cert.isUSBToken {
                    completed(item, .failure(error), false)
                    return error
                }
                completed(item, .failure(error), false)
                if case CardError.signFailed = error { continue }
                if error is CocoaError || error is TrustServices.NetworkError { continue }
                return error
            }
        }
        return nil
    }
}
