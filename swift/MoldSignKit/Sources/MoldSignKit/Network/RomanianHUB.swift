import Foundation

public enum RomanianHUB {
    public static let title = "HUB MAI"
    public static let loginPage = URL(string: "https://hub.mai.gov.ro/site/login")!
    public static let authenticationHost = "cei-auth-hub.mai.gov.ro"

    public static func offersLogin(at url: URL?) -> Bool {
        guard let url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, parts.query == nil else { return false }
        switch (parts.host, parts.percentEncodedPath) {
        case ("hub.mai.gov.ro", "/site/login"), ("hub.mai.gov.ro", "/site/about-cei"),
             (authenticationHost, "/index.php/site/about-cei"): return true
        default: return false
        }
    }

    /// A sheet belongs to the tab that presented it. Navigation, dismissal and timeout invalidate it.
    public struct Attempt: Identifiable, Sendable {
        public let id = UUID()
        private let page: URL
        public let expiry: ContinuousClock.Instant

        public init?(page: URL?, now: ContinuousClock.Instant = .now) {
            guard let page, RomanianHUB.offersLogin(at: page) else { return nil }
            self.page = page
            expiry = now.advanced(by: .seconds(300))
        }

        public func matches(_ active: Attempt?, page: URL?, now: ContinuousClock.Instant = .now) -> Bool {
            active?.id == id && page == self.page && now < expiry
        }
    }

    /// The paired device can only return a bounded HTTPS continuation on the main HUB origin.
    public static func phoneDestination(_ value: String) -> URL? {
        guard value.utf8.count <= 8192,
              value.hasPrefix("https://hub.mai.gov.ro/") || value.hasPrefix("https://hub.mai.gov.ro:443/"),
              value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 92 }),
              let parts = URLComponents(string: value), parts.host == loginPage.host,
              let url = parts.url, url.absoluteString == value else { return nil }
        return url
    }

    // The unauthenticated endpoint redirects back to its own help page. Only a direct
    // HTTPS redirect to the main HUB is eligible for a browser handoff.
    static func redirect(_ headers: Data) throws -> URL {
        guard headers.count <= 32768, headers.suffix(4) == Data([13, 10, 13, 10]),
              let text = String(data: headers, encoding: .ascii) else { throw RomanianCEIError.invalidResponse }
        let lines = text.components(separatedBy: "\r\n")
        let status = lines[0].split(separator: " ")
        guard status.count >= 2, status[0] == "HTTP/1.1", ["302", "303"].contains(status[1]) else {
            throw RomanianCEIError.invalidResponse
        }
        guard lines.dropFirst().dropLast(2).allSatisfy({ !$0.isEmpty && $0.first?.isWhitespace == false }) else {
            throw RomanianCEIError.invalidResponse
        }
        let locations = lines.dropFirst().filter { $0.lowercased().hasPrefix("location:") }
        guard locations.count == 1 else { throw RomanianCEIError.invalidResponse }
        let value = locations[0].dropFirst(9).trimmingCharacters(in: .whitespaces)
        guard value.utf8.allSatisfy({ (33...126).contains($0) && $0 != 92 }),
              let parts = URLComponents(string: value), parts.scheme == "https", parts.host == loginPage.host,
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              let url = parts.url, url.absoluteString == value else { throw RomanianCEIError.invalidResponse }
        return url
    }
}

import CEICrypto
#if canImport(Security)
import Security
typealias HUBServerAnchor = SecCertificate
#else
typealias HUBServerAnchor = Data
#endif

extension RomanianHUB {
    private static func authority(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: "RO-CEI-" + name, withExtension: "der") else {
            throw RomanianCEIError.unavailable
        }
        return try Data(contentsOf: url)
    }

    static func validateClient(_ leaf: Data) throws {
        #if os(Linux)
        try validateClient(leaf, issuer: authority("sub"), root: authority("root"))
        #else
        guard let client = SecCertificateCreateWithData(nil, leaf as CFData),
              let issuer = SecCertificateCreateWithData(nil, try authority("sub") as CFData),
              let root = SecCertificateCreateWithData(nil, try authority("root") as CFData) else {
            throw RomanianCEIError.identityMismatch
        }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates([client, issuer] as CFArray, SecPolicyCreateSSL(false, nil), &trust) == errSecSuccess,
              let trust, SecTrustSetAnchorCertificates(trust, [root] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else { throw RomanianCEIError.identityMismatch }
        #endif
    }

    #if os(Linux)
    static func validateClient(_ leaf: Data, issuer: Data, root: Data) throws {
        let trusted = leaf.withUnsafeBytes { client in
            issuer.withUnsafeBytes { sub in
                root.withUnsafeBytes { ca in
                    esb_hub_client_trusted(client.bindMemory(to: UInt8.self).baseAddress, leaf.count,
                                           sub.bindMemory(to: UInt8.self).baseAddress, issuer.count,
                                           ca.bindMemory(to: UInt8.self).baseAddress, root.count)
                }
            }
        }
        guard trusted == 1 else { throw RomanianCEIError.identityMismatch }
    }
    #endif

    private final class Session {
        let card: RomanianCEICard
        let certificate: Data
        let pin: String
        let serverAnchor: HUBServerAnchor?
        #if canImport(Security)
        var chain: [SecCertificate] = []
        #endif
        var failure: Error?

        init(card: RomanianCEICard, certificate: Data, pin: String, serverAnchor: HUBServerAnchor?) {
            self.card = card
            self.certificate = certificate
            self.pin = pin
            self.serverAnchor = serverAnchor
        }

        func checkServer(_ bytes: UnsafePointer<UInt8>?, length: Int, last: Bool) -> Int32 {
            #if os(Linux)
            // OpenSSL verifies the chain in its original X509_STORE_CTX on Linux.
            return 0
            #else
            guard !Task.isCancelled else { return 0 }
            if !last {
                guard let bytes, let cert = SecCertificateCreateWithData(nil, Data(bytes: bytes, count: length) as CFData) else {
                    return 0
                }
                chain.append(cert)
                return 1
            }
            defer { chain.removeAll() }
            let policy = SecPolicyCreateSSL(true, RomanianHUB.authenticationHost as CFString)
            var trust: SecTrust?
            guard SecTrustCreateWithCertificates(chain as CFArray, policy, &trust) == errSecSuccess,
                  let trust else { return 0 }
            if let serverAnchor {
                guard SecTrustSetAnchorCertificates(trust, [serverAnchor] as CFArray) == errSecSuccess,
                      SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
                      SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess else { return 0 }
            }
            return SecTrustEvaluateWithError(trust, nil) ? 1 : 0
            #endif
        }

        func sign(_ bytes: UnsafePointer<UInt8>, length: Int, output: UnsafeMutablePointer<UInt8>) -> Int {
            do {
                try Task.checkCancellation()
                let signature = try card.authenticateHUB(digest: Data(bytes: bytes, count: length),
                                                         expectedCertificate: certificate, pin: pin)
                signature.copyBytes(to: output, count: signature.count)
                return signature.count
            } catch {
                failure = error
                return 0
            }
        }
    }

    /// First presentation reads only the public authentication identity. The holder must review it.
    public static func identifyNFC(on transport: CardTransport, can: String) throws -> SigningService.CertificateSummary {
        let card = try RomanianCEICard.open(transport: transport, access: .nfc, can: can)
        defer { card.endContactlessAccess() }
        let der = try card.readCertificate(.authentication)
        try validateClient(der)
        return .init(der: der, country: .romania)
    }

    /// One user-approved presentation. Recheck the same certificate before connecting and before VERIFY.
    public static func loginNFC(on transport: CardTransport, can: String, expectedCertificate: Data, pin: String) throws -> URL {
        guard RomanianCEIProfile.PINRole.authentication.accepts(pin) else { throw RomanianCEIError.invalidInput }
        try validateClient(expectedCertificate)
        let card = try RomanianCEICard.open(transport: transport, access: .nfc, can: can)
        defer { card.endContactlessAccess() }
        guard try card.readCertificate(.authentication) == expectedCertificate else { throw RomanianCEIError.identityMismatch }
        try Task.checkCancellation()
        return try exchange(card: card, certificate: expectedCertificate, pin: pin, issuer: authority("sub"),
                            socket: -1, serverAnchor: nil)
    }

    static func login(card: RomanianCEICard, certificate: Data, pin: String) throws -> URL {
        try validateClient(certificate)
        return try exchange(card: card, certificate: certificate, pin: pin, issuer: authority("sub"),
                            socket: -1, serverAnchor: nil)
    }

    // The local test peer supplies a connected socket and an isolated CA. Production always
    // validates the MAI identity above and uses the system's web trust policy.
    static func exchange(card: RomanianCEICard, certificate: Data, pin: String, issuer: Data,
                         socket: Int32, serverAnchor: HUBServerAnchor?) throws -> URL {
        let session = Session(card: card, certificate: certificate, pin: pin, serverAnchor: serverAnchor)
        var headers = [UInt8](repeating: 0, count: 32768)
        let capacity = headers.count
        #if os(Linux)
        _ = POSIXSocket.ignoreSIGPIPE
        let testCA = serverAnchor ?? Data()
        #else
        let testCA = Data()
        #endif
        let count = testCA.withUnsafeBytes { anchor in
            certificate.withUnsafeBytes { leaf in
                issuer.withUnsafeBytes { sub in
                    esb_hub_login(leaf.bindMemory(to: UInt8.self).baseAddress, certificate.count,
                                  sub.bindMemory(to: UInt8.self).baseAddress, issuer.count,
                                  Unmanaged.passUnretained(session).toOpaque(), { context, bytes, size, last in
                        guard let context else { return 0 }
                        return Unmanaged<Session>.fromOpaque(context).takeUnretainedValue()
                            .checkServer(bytes, length: size, last: last != 0)
                    }, { context, digest, size, output in
                        guard let context, let digest, let output else { return 0 }
                        return Unmanaged<Session>.fromOpaque(context).takeUnretainedValue()
                            .sign(digest, length: size, output: output)
                    }, &headers, capacity, socket, anchor.bindMemory(to: UInt8.self).baseAddress, testCA.count)
                }
            }
        }
        try Task.checkCancellation()
        if let error = session.failure { throw error }
        guard count > 0 else { throw RomanianCEIError.unavailable }
        return try redirect(Data(headers.prefix(count)))
    }
}
