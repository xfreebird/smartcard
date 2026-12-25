#if os(macOS) || os(Linux)
import Foundation

/// The installed client owns the card connection. Each operation resolves the exact
/// reader again. The provider must bind the DER to a unique key ID before login.
protocol SafeNetClientProvider {
    /// Opaque process-local comparison value from successful PKCS#11 discovery.
    var tokenBinding: Int? { get }
    func certificates(reader: String) throws -> [Data]
    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data
}

extension SafeNetClientProvider {
    // The macOS SafeNet provider uses CryptoTokenKit's own identity binding.
    var tokenBinding: Int? { nil }
}

final class SafeNetClientCard {
    let family: TokenFamily
    let certificates: [Data]
    let tokenBinding: Int?
    private let reader: String
    private let atr: Data
    private let provider: SafeNetClientProvider
    private let signingEnabled: () -> Bool
    private let currentATR: (String) -> Data?
    private let state = NSLock()
    private var consumed = false

    private static func installedProvider(for family: TokenFamily) throws -> SafeNetClientProvider {
        switch family {
        case .cryptoMate64: return ACSClient()
        case .safeNetJava:
            #if os(macOS)
            return MacSafeNetClient()
            #else
            return LinuxSafeNetClient()
            #endif
        case .idPrime, .ePass2003: throw UnsupportedTokenError(family: family)
        }
    }

    init(transport: CardTransport, family: TokenFamily = .safeNetJava, eligible: (Data) throws -> Bool,
         signingEnabled: @escaping () -> Bool, provider: SafeNetClientProvider? = nil,
         currentATR: @escaping (String) -> Data? = PCSCTransport.atr(reader:)) throws {
        let reader = transport.readerName, initial = transport.atr
        transport.disconnect()
        try Task.checkCancellation()
        guard family.usesInstalledClient, signingEnabled(), let atr = initial, TokenRecognizer.family(atr: atr) == family else {
            throw UnsupportedTokenError(family: family)
        }
        guard !reader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !reader.utf8.contains(0), currentATR(reader) == atr else { throw CardError.cardChanged }
        let client = try provider ?? Self.installedProvider(for: family)
        self.family = family
        self.reader = reader
        self.atr = atr
        self.provider = client
        self.signingEnabled = signingEnabled
        self.currentATR = currentATR
        certificates = try Self.discover(client, reader: reader).filter {
            try IDPrimeIdentity.signingKeyBytes($0) != nil && X509Validity($0).isCurrent && eligible($0)
        }
        tokenBinding = client.tokenBinding
        #if os(macOS)
        guard family == .safeNetJava || tokenBinding != nil else { throw CardError.cardChanged }
        #else
        guard tokenBinding != nil else { throw CardError.cardChanged }
        #endif
        guard !certificates.isEmpty else {
            throw CardError.signFailed("No current MDQSign signing certificate on this \(family.displayName)")
        }
        try checkLive()
    }

    private static func discover(_ provider: SafeNetClientProvider, reader: String) throws -> [Data] {
        let candidates = try provider.certificates(reader: reader)
        guard candidates.count <= 32, candidates.allSatisfy({ (1...8192).contains($0.count) }),
              Set(candidates).count == candidates.count else { throw CardError.cardChanged }
        return candidates
    }

    private func checkLive() throws {
        try Task.checkCancellation()
        guard signingEnabled() else { throw UnsupportedTokenError(family: family) }
        guard currentATR(reader) == atr, provider.tokenBinding == tokenBinding else { throw CardError.cardChanged }
    }

    func sign(_ info: Data, certificate: Data, askingPIN: () throws -> String,
              progress: ((SigningService.Step) -> Void)? = nil) throws -> Data {
        try state.withLock {
            guard !consumed else { throw CardError.cardChanged }
            consumed = true
        }
        guard PhoneSignerDigestPolicy.algorithm(of: info) == .sha256 else {
            throw CardError.signFailed("\(family.displayName) requires SHA-256")
        }
        guard certificates.contains(certificate), let size = try IDPrimeIdentity.signingKeyBytes(certificate),
              try X509Validity(certificate).isCurrent else { throw CardError.cardChanged }
        try checkLive()
        let pin = try askingPIN()
        guard family.acceptsPIN(pin) else {
            let credential = family == .cryptoMate64 ? "CryptoMate64 PIN" : "SafeNet Token Password"
            throw CardError.signFailed("Unsupported \(credential) format")
        }
        progress?(.verifyingPIN)
        try checkLive()
        guard try Self.discover(provider, reader: reader).contains(certificate),
              try X509Validity(certificate).isCurrent else { throw CardError.cardChanged }
        try checkLive()
        let signature: Data
        do {
            signature = try provider.sign(digestInfo: info, certificate: certificate, pin: pin, reader: reader)
        } catch let error as CardError { throw error }
        catch let error as UnsupportedTokenError { throw error }
        catch is CancellationError { throw CancellationError() }
        catch {
            let name = family == .cryptoMate64 ? "CryptoMate64" : "SafeNet"
            throw CardError.signFailed("\(name) PIN outcome unknown. Stop and check the token before another attempt.")
        }
        progress?(.signing)
        guard signature.count == size,
              PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: certificate)
        else { throw CardError.signFailed("\(family.displayName) signature did not verify") }
        return signature
    }
}
#endif
