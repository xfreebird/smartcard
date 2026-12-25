#if os(macOS) || os(Linux)
import Foundation

/// The installed client owns the card connection. Each operation resolves the exact
/// reader again. The provider must bind the DER to a unique key ID before login.
protocol SafeNetClientProvider {
    func certificates(reader: String) throws -> [Data]
    func sign(digestInfo: Data, certificate: Data, pin: String, reader: String) throws -> Data
}

final class SafeNetClientCard {
    let certificates: [Data]
    private let reader: String
    private let atr: Data
    private let provider: SafeNetClientProvider
    private let signingEnabled: () -> Bool
    private let currentATR: (String) -> Data?
    private let state = NSLock()
    private var consumed = false

    convenience init(transport: CardTransport, eligible: (Data) throws -> Bool,
                     signingEnabled: @escaping () -> Bool) throws {
        #if os(macOS)
        let provider = MacSafeNetClient()
        #else
        let provider = LinuxSafeNetClient()
        #endif
        try self.init(transport: transport, eligible: eligible, signingEnabled: signingEnabled,
                      provider: provider, currentATR: PCSCTransport.atr(reader:))
    }

    init(transport: CardTransport, eligible: (Data) throws -> Bool, signingEnabled: @escaping () -> Bool,
         provider: SafeNetClientProvider, currentATR: @escaping (String) -> Data?) throws {
        let reader = transport.readerName, initial = transport.atr
        transport.disconnect()
        try Task.checkCancellation()
        guard signingEnabled(), let atr = initial, TokenRecognizer.family(atr: atr) == .safeNetJava else {
            throw UnsupportedTokenError(family: .safeNetJava)
        }
        guard !reader.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !reader.utf8.contains(0), currentATR(reader) == atr else { throw CardError.cardChanged }
        self.reader = reader
        self.atr = atr
        self.provider = provider
        self.signingEnabled = signingEnabled
        self.currentATR = currentATR
        certificates = try Self.discover(provider, reader: reader).filter {
            try IDPrimeIdentity.signingKeyBytes($0) != nil && X509Validity($0).isCurrent && eligible($0)
        }
        guard !certificates.isEmpty else {
            throw CardError.signFailed("No current MDQSign signing certificate on this SafeNet eToken")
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
        guard signingEnabled() else { throw UnsupportedTokenError(family: .safeNetJava) }
        guard currentATR(reader) == atr else { throw CardError.cardChanged }
    }

    func sign(_ info: Data, certificate: Data, askingPIN: () throws -> String,
              progress: ((SigningService.Step) -> Void)? = nil) throws -> Data {
        try state.withLock {
            guard !consumed else { throw CardError.cardChanged }
            consumed = true
        }
        guard PhoneSignerDigestPolicy.algorithm(of: info) == .sha256 else {
            throw CardError.signFailed("SafeNet eToken requires SHA-256")
        }
        guard certificates.contains(certificate), let size = try IDPrimeIdentity.signingKeyBytes(certificate),
              try X509Validity(certificate).isCurrent else { throw CardError.cardChanged }
        try checkLive()
        let pin = try askingPIN()
        guard ExperimentalTokens.acceptsSafeNetClientPIN(pin) else {
            throw CardError.signFailed("Unsupported SafeNet Token Password format")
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
            throw CardError.signFailed("SafeNet PIN outcome unknown. Stop and check the token before another attempt.")
        }
        progress?(.signing)
        guard signature.count == size,
              PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: info, certificateDER: certificate)
        else { throw CardError.signFailed("SafeNet eToken signature did not verify") }
        return signature
    }
}
#endif
