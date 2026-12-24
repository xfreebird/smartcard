import Foundation

/// Portal access defaults to fully qualified HTTPS origins on the published list.
/// Legacy portals require an explicit entry in both the vendor list and the host configuration.
public struct BridgeOriginPolicy {
    public let patterns: [String]
    private let hosts: Set<String>
    private let suffixes: [String]
    private let legacyOrigins: Set<String>

    public init(patterns: [String], legacyOrigins: [String] = []) {
        self.patterns = patterns
        let secure = patterns.compactMap { pattern -> String? in
            if pattern.hasPrefix("https://") { return String(pattern.dropFirst(8)).lowercased() }
            return pattern.hasPrefix("*.") ? pattern.lowercased() : nil
        }
        hosts = Set(secure.filter { !$0.hasPrefix("*.") })
        // A suffix always begins with the dot separating complete host labels.
        suffixes = secure.filter { $0.hasPrefix("*.") }.map { String($0.dropFirst()) }
        // Never expand a wildcard for HTTP or a single-label site. A restricted host
        // policy can further narrow the eligible vendor entries.
        let requested = legacyOrigins.filter { $0.utf8.allSatisfy { $0 < 128 } }.map { $0.lowercased() }
        self.legacyOrigins = Set(Self.vendorPatterns).intersection(patterns).intersection(requested)
    }

    /// Parses `key=value` lines (vendor `allowedURL.properties` format). All values count, even duplicate keys.
    public init(propertiesText: String) {
        self.init(patterns: propertiesText.split(whereSeparator: \.isNewline).compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { return nil }
            return String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        })
    }

    /// The desktop header cannot grant portal access. Keep the argument for existing callers.
    public func allows(origin: String?, moldSignHeader _: String? = nil) -> Bool {
        guard let origin else { return false }
        return access(for: origin) != .denied
    }

    /// These grants require fresh consent and cannot use a trusted site or a retained batch.
    public func isLegacyOrigin(_ origin: String) -> Bool {
        access(for: origin) == .legacy
    }

    private enum Access { case denied, standard, legacy }

    private func access(for origin: String) -> Access {
        guard origin.utf8.count <= 261, origin.utf8.allSatisfy({ $0 < 128 }) else { return .denied }
        let https = origin.hasPrefix("https://")
        guard https || origin.hasPrefix("http://") else { return .denied }
        // Browsers omit the default port. Only a DNS name may follow the scheme.
        let host = origin.dropFirst(https ? 8 : 7).lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, labels.allSatisfy({ label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }) else { return .denied }
        guard https, labels.count >= 2 else {
            return legacyOrigins.contains(origin.lowercased()) ? .legacy : .denied
        }
        let allowed = hosts.contains(host) || suffixes.contains { host.hasSuffix($0) }
        return allowed ? .standard : .denied
    }

    public static let vendorDefault = vendorPolicy(environment: ProcessInfo.processInfo.environment)

    static func vendorPolicy(environment: [String: String]) -> BridgeOriginPolicy {
        let legacy = (environment["MSIGN_LEGACY_BRIDGE_ORIGINS"] ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return BridgeOriginPolicy(patterns: vendorPatterns, legacyOrigins: legacy)
    }

    /// Vendor list, kept identical to `spec/bridge/allowed-origins.properties` (a test enforces it).
    static let vendorPatterns = [
        "*.cts.md",
        "*.infosec.md",
        "*.itsec.md",
        "http://localhost",
        "*.pki.md",
        "https://msign.gov.md",
        "https://testmsign.gov.md",
        "http://siaas.gov.md",
        "https://mpass.gov.md",
        "https://testmpass.gov.md",
        "http://moldlislocal",
        "*.cadastru.md",
        "https://smaedc.cadastru.md",
        "http://bic.infodebit.md",
        "https://bic.infodebit.md",
        "http://test.infodebit.md/",
        "https://online.energbank.com",
        "http://ent2.bicr.md",
        "http://tst.bicr.md",
        "http://bkp.bicr.md",
        "http://sigun.bicr.md",
        "http://dev.bicr.md",
        "*.bicr.md",
        "http://moldlis.asp.gov.md",
        "https://moldlis.asp.gov.md",
        "http://moldlis-test.asp.gov.md",
        "https://moldlis-test.asp.gov.md",
        "https://delivery-moldlis.sinergise.com",
        "http://docker1.moldlis.mda.sinergise.com",
        "http://dms",
        "http://dms.moldovagaz.md",
        "http://dev-dms.moldovagaz.md",
        "http://dev-dms",
        "https://dms",
        "https://dms.moldovagaz.md",
        "https://dev-dms.moldovagaz.md",
        "https://dev-dms",
        "http://teaming.lan.bnm.md",
        "http://sged.lan.bnm.md",
        "https://sged.lan.bnm.md",
        "http://sgedtest.lan.bnm.md",
        "https://sgedtest.lan.bnm.md",
        "https://crmapp.lan.bnm.md",
        "https://crmdev1.lan.bnm.md",
        "https://mpass.staging.egov.md",
        "https://msign.staging.egov.md",
        "https://docsign.esempla.ml",
        "https://isign.w.mcb.md",
        "https://sgre.w.mcb.md",
        "https://sgre-test.w.mcb.md",
        "https://sgre.micb.md",
        "https://*.micb.md",
        "https://*.mcb.md",
        "https://sgret.micb.md",
        "https://sgre-dev.mcb.md",
        "https://sgre.mcb.md",
        "https://elo-test.w.mcb.md",
        "https://elo.w.mcb.md",
        "https://test-yoda.maib.md",
        "https://yoda.maib.md",
        "https://bussiness.maib.md",
        "https://*.maib.md",
        "*.comertbank.md",
        "*.fgdsb.md",
        "https://my.e-cont.md",
        "https://efactura.e-cont.md",
        "*.edocs.gov.md",
        "https://edocs.gov.md",
        "*.gov.md",
        "https://patrimoniu-gov.md",
        "https://dms.md",
        "*.lan.bnm.md",
        "*.bnm.md"
    ]
}

/// Parse security-sensitive headers once. Ambiguous or malformed fields must not
/// turn a browser request into a native desktop request.
struct BridgeRequestSource {
    private(set) var origin: String?
    private(set) var moldSignHeader: String?
    private(set) var hasFetchMetadata = false

    init?(headers: ArraySlice<Substring>, port: UInt16) {
        var foundHost = false
        for header in headers {
            guard let colon = header.firstIndex(of: ":") else { return nil }
            let name = header[..<colon]
            guard !name.isEmpty, name.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
                  !header.utf8.contains(10), !header.utf8.contains(13) else { return nil }
            let key = name.lowercased()
            if key.hasPrefix("sec-fetch-") { hasFetchMetadata = true }
            guard key == "host" || key == "origin" || key == "moldsign" else { continue }
            let raw = header[header.index(after: colon)...]
            guard raw.utf8.allSatisfy({ $0 < 128 }) else { return nil }
            let value = raw.trimmingCharacters(in: .whitespaces)
            if key == "host" {
                let host = value.lowercased()
                guard !foundHost, ["127.0.0.1", "localhost", "localhost.cts.md"].contains(where: {
                    host == "\($0):\(port)"
                }) else { return nil }
                foundHost = true
            } else if key == "moldsign" {
                guard moldSignHeader == nil else { return nil }
                moldSignHeader = value
            } else {
                guard origin == nil else { return nil }
                origin = value
            }
        }
        guard foundHost else { return nil }
    }
}
