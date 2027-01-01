import Dispatch
import Foundation
import MoldSignKit

final class LiveCardDataProvider: CardDataProviding {
    private let service: SigningService
    private let vault: any PINStoring
    private let queue = DispatchQueue(label: "md.moldsign.reader")

    init(service: SigningService, vault: any PINStoring) {
        self.service = service
        self.vault = vault
    }

    func read(reader: String, completion: @escaping (CardReadResult) -> Void) {
        queue.async { [service, vault] in
            let result: CardReadResult
            do {
                let certificates = try service.selectedEIDCountry == .romania
                    ? [service.readRomanianCertificate(reader: reader)] : service.readCertificates(reader: reader)
                let stored = Set(certificates.flatMap(\.linuxPINCredentialIDs).filter { vault.hasPIN(certID: $0) })
                result = CardReadResult(certificates: certificates, storedPINCredentialIDs: stored)
            } catch {
                result = CardReadResult(problem: UserFacingError.describe(error).message)
            }
            onMain { completion(result) }
        }
    }
}
