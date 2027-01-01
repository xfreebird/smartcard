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

#if os(iOS) || os(macOS)
import Security
import CEICrypto

extension RomanianHUB {
    private static func authority(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: "RO-CEI-" + name, withExtension: "der") else {
            throw RomanianCEIError.unavailable
        }
        return try Data(contentsOf: url)
    }

    static func validateClient(_ leaf: Data) throws {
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
    }

    private final class Session {
        let card: RomanianCEICard
        let certificate: Data
        let pin: String
        let serverAnchor: SecCertificate?
        var chain: [SecCertificate] = []
        var failure: Error?

        init(card: RomanianCEICard, certificate: Data, pin: String, serverAnchor: SecCertificate?) {
            self.card = card
            self.certificate = certificate
            self.pin = pin
            self.serverAnchor = serverAnchor
        }

        func checkServer(_ bytes: UnsafePointer<UInt8>?, length: Int, last: Bool) -> Int32 {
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

    static func login(card: RomanianCEICard, certificate: Data, pin: String) throws -> URL {
        try validateClient(certificate)
        return try exchange(card: card, certificate: certificate, pin: pin, issuer: authority("sub"),
                            socket: -1, serverAnchor: nil)
    }

    // The local test peer supplies a connected socket and an isolated CA. Production always
    // validates the MAI identity above and uses the system's web trust policy.
    static func exchange(card: RomanianCEICard, certificate: Data, pin: String, issuer: Data,
                         socket: Int32, serverAnchor: SecCertificate?) throws -> URL {
        let session = Session(card: card, certificate: certificate, pin: pin, serverAnchor: serverAnchor)
        var headers = [UInt8](repeating: 0, count: 32768)
        let capacity = headers.count
        let count = certificate.withUnsafeBytes { leaf in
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
                }, &headers, capacity, socket)
            }
        }
        try Task.checkCancellation()
        if let error = session.failure { throw error }
        guard count > 0 else { throw RomanianCEIError.unavailable }
        return try redirect(Data(headers.prefix(count)))
    }
}
#endif
