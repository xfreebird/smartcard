import MoldSignKit

/// Presentation data copied from the verifier. Keeping this value separate permits offline UI scenarios
/// without constructing a core verifier result or pretending the fixture was cryptographically checked.
struct SignatureReport {
    var kind = ""
    var name = ""
    var signer = ""
    var missingDetachedReferences: [String] = []
    var contentIntact = false
    var signatureValid = false
    var chainTrusted = false
    var usesLegacySHA1 = false
    var signingTime = ""
    var timestampTime: String?
    var level = ""
    var summary = ""
    var certificateDetails: [String: String] = [:]
    /// The signature itself is good, and only what was added after it was not signed.
    var extendedAfterSigning = false

    var trustConfirmed: Bool { contentIntact && signatureValid && chainTrusted && !usesLegacySHA1 }
    /// The signer's 13-digit personal number.
    var signerIDNP: String? {
        guard let value = certificateDetails["Subject · Personal identifier"], value.count == 13,
              value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return value
    }

    init() {}
    init(_ report: Validator.Report) {
        certificateDetails = report.certificateDetails
        extendedAfterSigning = report.unsignedAddition != nil && report.signatureValid && report.chainTrusted && !report.usesLegacySHA1
        kind = report.kind
        name = report.name
        signer = report.signer
        missingDetachedReferences = report.missingDetachedReferences
        contentIntact = report.contentIntact
        signatureValid = report.signatureValid
        chainTrusted = report.chainTrusted
        usesLegacySHA1 = report.usesLegacySHA1
        signingTime = report.signingTime
        timestampTime = report.timestampTime
        level = report.level
        summary = report.summary
    }
}
