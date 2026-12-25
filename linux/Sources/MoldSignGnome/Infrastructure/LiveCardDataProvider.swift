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
                let certificates = try service.readCertificates(reader: reader)
                let hasPIN = certificates.count == 1 && !certificates[0].isEPass2003
                    && vault.hasPIN(certID: certificates[0].sha1Hex)
                result = CardReadResult(certificates: certificates, hasStoredPIN: hasPIN)
            } catch {
                result = CardReadResult(problem: UserFacingError.describe(error).message)
            }
            onMain { completion(result) }
        }
    }
}
