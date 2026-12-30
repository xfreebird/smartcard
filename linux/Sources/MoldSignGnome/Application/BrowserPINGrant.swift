import MoldSignKit

/// One local USB approval. The credential exists only in memory until the matching verified result.
final class BrowserPINGrant {
    let request: BridgeRequest
    let certificate: SigningService.CertificateSummary
    let account: String
    let permit: PINSavePermit
    var entry: PinEntry?
    var approved = false

    init(request: BridgeRequest, certificate: SigningService.CertificateSummary, account: String, permit: PINSavePermit) {
        self.request = request
        self.certificate = certificate
        self.account = account
        self.permit = permit
    }

    func matches(_ other: BridgeRequest) -> Bool {
        request.origin == other.origin && request.operation == other.operation && request.format == other.format &&
        request.algorithm == other.algorithm && request.documentName == other.documentName &&
        request.documentNames == other.documentNames && request.contentBytes == other.contentBytes &&
        request.contentSHA256 == other.contentSHA256 && request.inputPaths == other.inputPaths &&
        request.outputPath == other.outputPath && request.batchSession == other.batchSession &&
        request.tokenReader == other.tokenReader && request.tokenCertificateDER == other.tokenCertificateDER &&
        request.certificateSHA1 == other.certificateSHA1 && request.usesSignaturePIN == other.usesSignaturePIN &&
        request.isEPass2003 == other.isEPass2003 && request.isIDPrime == other.isIDPrime &&
        request.isSafeNetClient == other.isSafeNetClient && request.isCryptoMateClient == other.isCryptoMateClient &&
        request.usesNativeIDPrimeMPass == other.usesNativeIDPrimeMPass &&
        request.usesIDPrimeMPassProvider == other.usesIDPrimeMPassProvider && !other.remoteCard && !other.contactlessCard
    }
}
