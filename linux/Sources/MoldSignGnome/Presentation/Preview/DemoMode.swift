import Foundation
import MoldSignKit

/// Interactive --demo session and Debug screenshot fixtures: fake readers and cards
/// for screenshots and layout work, with no PC/SC, card, keyring or bridge I/O.
///
///     MSIGN_DEMO_CARDS=2 .build/debug/moldsign-gnome
///
/// Values: `1`…`4` cards (all readable) · `0` or `empty` (reader, no card) · `noreader` · `error` (one card that
/// does not answer) · `wallet` (two readers and one disconnected saved card) · `saved` (one reader, and a disconnected saved card already unlocked) · `tokens` (two USB tokens, `DemoTokens`) · `pcscd` (PC/SC service down). Signing and the browser bridge are disabled in this mode.
/// For screenshots: `MSIGN_DEMO_PAGE=sign|verify|activity|card|browser` opens that page, `MSIGN_DEMO_WINDOW=420x760`
/// sets the window size (narrow layouts), `MSIGN_DEMO_SIGNERS=1` shows earlier signatures on queued documents.
struct DemoMode {
    /// Debug capture uses isolated, deterministic fixtures. Interactive demo stays hardware-free.
    static var screenshotCapture: Bool {
        #if MOLDSIGN_DEMO
        return !CommandLine.arguments.contains("--demo") && ProcessInfo.processInfo.environment["MSIGN_SCREENSHOT_CAPTURE"] == "1"
        #else
        return false
        #endif
    }

    static var page: String? {
        #if MOLDSIGN_DEMO
        return DemoScenario.current?.page ?? ProcessInfo.processInfo.environment["MSIGN_DEMO_PAGE"]
        #else
        return nil
        #endif
    }

    static var windowSize: (width: Int32, height: Int32)? {
        guard let value = ProcessInfo.processInfo.environment["MSIGN_DEMO_WINDOW"] else { return nil }
        let parts = value.lowercased().split(separator: "x").compactMap { Int32($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }

    let snapshot: ReaderSnapshot
    /// Reader → certificate (nil: the read fails with `failure`).
    let certificates: [String: SigningService.CertificateSummary]
    /// Tokens whose PIN the demo lists as saved (`tokens`): the connected ones and one that is not connected.
    private(set) var savedTokens: [SigningService.CertificateSummary] = []
    let failure = L10n.text(.ui_the_card_does_not_respond)

    static let current: DemoMode? = {
        if CommandLine.arguments.contains("--demo") { return DemoMode("2") }
        #if MOLDSIGN_DEMO
        let environment = ProcessInfo.processInfo.environment
        guard let value = (environment["MSIGN_DEMO_CARDS"] ?? (environment["MSIGN_DEMO_SCENARIO"] != nil ? "1" : nil))?.lowercased(),
              !value.isEmpty else { return nil }
        _ = DemoScenario.current // validate before any possibility of hardware mode
        let demo = DemoMode(value)
        logInfo("demo mode (MSIGN_DEMO_CARDS=\(value)): fake cards, no card or bridge I/O")
        return demo
        #else
        return nil
        #endif
    }()

    static let readers = [
        "Bit4id miniLector POCKET EVO 00 00",
        "Bit4id miniLector POCKET EVO 01 00",
        "Alcor Micro AU9540 02 00",
        "Generic Smart Card Reader 03 00",
    ]

    /// `value`: an `MSIGN_DEMO_CARDS` value. Internal so tests can build a preview session without the environment.
    init(_ value: String) {
        switch value {
        case "noreader":
            snapshot = ReaderSnapshot(slots: [], serviceAvailable: true)
            certificates = [:]
        case "pcscd":
            snapshot = ReaderSnapshot(slots: [], serviceAvailable: false)
            certificates = [:]
        case "0", "empty":
            snapshot = ReaderSnapshot(slots: [.init(name: Self.readers[0], state: .empty, generation: 0)])
            certificates = [:]
        case "tokens":
            snapshot = ReaderSnapshot(slots: DemoTokens.readers.map { .init(name: $0, state: .card, generation: 1) })
            let ders = Self.certificatesBase64.prefix(3).compactMap { Data(base64Encoded: $0) }
            guard ders.count == 3 else { certificates = [:]; return }
            let safeNet = SigningService.CertificateSummary(der: ders[0], isIDPrime: true)
            let ePass = SigningService.CertificateSummary(der: ders[1], isEPass2003: true)
            certificates = [DemoTokens.readers[0]: safeNet, DemoTokens.readers[1]: ePass]
            savedTokens = [SigningService.CertificateSummary(der: ders[2], isEPass2003: true), safeNet]
        case "error":
            snapshot = ReaderSnapshot(slots: [.init(name: Self.readers[0], state: .card, generation: 1)])
            certificates = [:]
        default:
            let count = value == "wallet" ? 3 : min(max(Int(value) ?? 2, 1), Self.readers.count)
            let inserted: [Int]
            switch value {
            case "wallet": inserted = [1, 0]
            case "saved": inserted = [1]
            default: inserted = Array(0..<count)
            }
            snapshot = ReaderSnapshot(slots: inserted.map { .init(name: Self.readers[$0], state: .card, generation: 1) })
            var certificates: [String: SigningService.CertificateSummary] = [:]
            for index in 0..<count {
                if let der = Data(base64Encoded: Self.certificatesBase64[index]) {
                    certificates[Self.readers[index]] = SigningService.CertificateSummary(der: der)
                }
            }
            self.certificates = certificates
        }
    }

    // The same fictional holders and dates are used in both sets. No signing keys are retained.
    private static var certificatesBase64: [String] {
        #if MOLDSIGN_DEMO
        if screenshotCapture { return captureCertificates }
        #endif
        return sampleCertificates
    }

    // User-facing demo cards identify their issuer as DEMO ONLY in the DER itself.
    private static let sampleCertificates = [
        // POPESCU ION, until 03/2030
        "MIIBkTCCATigAwIBAgICB9EwCgYIKoZIzj0EAwIwQTELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTESMBAGA1UEAwwJREVNTyBPTkxZMB4XDTI2MTAyNTEwNDkxNFoXDTMwMDMxMzEwNDkxNFowYzELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTEQMA4GA1UEBAwHUE9QRVNDVTEMMAoGA1UEKgwDSU9OMRQwEgYDVQQDDAtQT1BFU0NVIElPTjBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABISFgUpG89yiXU8SrcbrMYj1UUvOiD3v8djRTiicNlc1IF2B3WOw1ulXcHiY8dHO+hU23RQ7PDGsCKhTTbaZp08wCgYIKoZIzj0EAwIDRwAwRAIgDM6MGMRN1HFw2Meo0bMm2VfT+vNZCC1om21PbI1H3TUCIBedt9tGAZ9CObOu5/YIistzY3m/fyknr3ZyN+Cuxlsk",
        // RUSU ANA, until 05/2030
        "MIIBjTCCATKgAwIBAgICB9IwCgYIKoZIzj0EAwIwQTELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTESMBAGA1UEAwwJREVNTyBPTkxZMB4XDTI1MDUxMzAwMDAwMFoXDTMwMDUxMzAwMDAwMFowXTELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTENMAsGA1UEBAwEUlVTVTEMMAoGA1UEKgwDQU5BMREwDwYDVQQDDAhSVVNVIEFOQTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABMgxKvRLvJ//Enx5nTDHVYwxXOuUXKJ+CdEhRnAkHQAkWTeQGhK8OS9MrpoAaPPTVjniqG4s4jIUjrO6gPNeEA8wCgYIKoZIzj0EAwIDSQAwRgIhAPlCPj4WGojAneNFEM0PWgTOYIyYi5sDW62UQQ/r3ejCAiEAmZbzWEcm5xwJX+GKEp/5g5vMPl2AKWFaiKkn1kBXWsk=",
        // ROTARU ANDREI, until 06/2028
        "MIIBlTCCATygAwIBAgICB9MwCgYIKoZIzj0EAwIwQTELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTESMBAGA1UEAwwJREVNTyBPTkxZMB4XDTI2MTAyNTEwNDkxNFoXDTI4MDYxOTEwNDkxNFowZzELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTEPMA0GA1UEBAwGUk9UQVJVMQ8wDQYDVQQqDAZBTkRSRUkxFjAUBgNVBAMMDVJPVEFSVSBBTkRSRUkwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQdLr7YOvVKJY47RKy7bHNW51da2wTJT9lPG2kGEBuJWJFCUUVA3CAcA0OI8JM6JDfhSycCB+sxWRGH/pHa2N/XMAoGCCqGSM49BAMCA0cAMEQCIGrv2WemDqIDnEKonfGt11ePkEoe3I1cbYtgun5i9l6mAiBKGiLU2jYImFaTMbirvkMPlKfptraMHc8AiURLhLW9Qg==",
        // MÎNDRU ȘTEFAN, until 01/2031
        "MIIBmzCCAUCgAwIBAgICB9QwCgYIKoZIzj0EAwIwQTELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTESMBAGA1UEAwwJREVNTyBPTkxZMB4XDTI2MTAyNTEwNTc0M1oXDTMxMDExNDEwNTc0M1owazELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTEQMA4GA1UEBAwHTcOOTkRSVTEQMA4GA1UEKgwHyJhURUZBTjEYMBYGA1UEAwwPTcOOTkRSVSDImFRFRkFOMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEps6266sFt+XQpnHeXfqnqNsVLRbCaZs/Xu3Y28sd1zHVWhCDkeXCCBUyndSLscS+y+OmUIhT3FooHIQM9/zkOzAKBggqhkjOPQQDAgNJADBGAiEA3lzSgqZ8DYCexwVwpCVHiRSfjMRKw0avFwVPn58oBiACIQCsydU7/ucmHLi6AYWDBnk4ddY5WdfDfUJA6bedNvwfyA==",
    ]

    #if MOLDSIGN_DEMO
    // Isolated documentation captures use a realistic issuer label without connecting to a reader.
    private static let captureCertificates = [
        // POPESCU ION, until 03/2030
        "MIIB1DCCAXqgAwIBAgICB9EwCgYIKoZIzj0EAwIwPzELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTEQMA4GA1UEAwwHTURRU2lnbjAeFw0yNjEwMjUxMDQ5MTRaFw0zMDAzMTMxMDQ5MTRaMGMxCzAJBgNVBAYTAk1EMR4wHAYDVQQKDBVlU2VtbkJ1biBkZW1vIGZpeHR1cmUxEDAOBgNVBAQMB1BPUEVTQ1UxDDAKBgNVBCoMA0lPTjEUMBIGA1UEAwwLUE9QRVNDVSBJT04wWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARb95LczMX4VaPY3d+hhZmLYpuWORDu3mFzLjrmeeqb8nQqxP498gokDzm21mXq58xudDr5nJwoOMtzLxCRamJAo0IwQDAdBgNVHQ4EFgQUNRE15d77e4WIg/H7zZMr5yfvngowHwYDVR0jBBgwFoAUF66O4wWUqCdodQ2sroinBQQSJ9owCgYIKoZIzj0EAwIDSAAwRQIgZUyF9mIHYQ5IEDogdzGGGvjoiTsmsrtlzJGB568K1DgCIQDLV3tNEMy+mdOrgUrTL51xChH0u1n9Uq9Vg0RU9o2bpA==",
        // RUSU ANA, until 05/2030
        "MIIBzjCCAXSgAwIBAgICB9IwCgYIKoZIzj0EAwIwPzELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTEQMA4GA1UEAwwHTURRU2lnbjAeFw0yNTA1MTMwMDAwMDBaFw0zMDA1MTMwMDAwMDBaMF0xCzAJBgNVBAYTAk1EMR4wHAYDVQQKDBVlU2VtbkJ1biBkZW1vIGZpeHR1cmUxDTALBgNVBAQMBFJVU1UxDDAKBgNVBCoMA0FOQTERMA8GA1UEAwwIUlVTVSBBTkEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQkgzcshmaAx9aCcGh51QhLL23ReK1dHtSYFfFJ7bslCBepuRtwFIO/9AetZLc+pbHAeDWMOEZQ+0L6VTEjnuBho0IwQDAdBgNVHQ4EFgQUbIBOM+VwUYlZOg7ptfEbk9KqsM8wHwYDVR0jBBgwFoAUaunT0WJOMh1GO2jVC4o9GlZDVeMwCgYIKoZIzj0EAwIDSAAwRQIgWDwqtpvNgkmFUtvPK1OLDJNn0L/CmDG/aoYnwiCxvWMCIQDRNZ52rKY8H0qTqmibbbPG8xVct/DZOMc8xaWPd8JFQg==",
        // ROTARU ANDREI, until 06/2028
        "MIIB2DCCAX6gAwIBAgICB9MwCgYIKoZIzj0EAwIwPzELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTEQMA4GA1UEAwwHTURRU2lnbjAeFw0yNjEwMjUxMDQ5MTRaFw0yODA2MTkxMDQ5MTRaMGcxCzAJBgNVBAYTAk1EMR4wHAYDVQQKDBVlU2VtbkJ1biBkZW1vIGZpeHR1cmUxDzANBgNVBAQMBlJPVEFSVTEPMA0GA1UEKgwGQU5EUkVJMRYwFAYDVQQDDA1ST1RBUlUgQU5EUkVJMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEH0L1lXi1fqJigZvjmPWbKfYT7nSxPj/csX1oOGYPKDvHZPXOIUNKK8BC4pd0aS9d8r8/5cvDLTigTRxK9xz4rKNCMEAwHQYDVR0OBBYEFNo4vcf8aRXTLTfMk3k/Xz6l5M6NMB8GA1UdIwQYMBaAFBeujuMFlKgnaHUNrK6IpwUEEifaMAoGCCqGSM49BAMCA0gAMEUCIQCUc4T/oGfOxBbiEVvQfq5Mh89xF9VxRAwso7NWTjUBlAIgCWwWqg8avyDMtNDSqvLh+ZewGGSkooKRJAm6bEur88U=",
        // MÎNDRU ȘTEFAN, until 01/2031
        "MIIB2zCCAYKgAwIBAgICB9QwCgYIKoZIzj0EAwIwPzELMAkGA1UEBhMCTUQxHjAcBgNVBAoMFWVTZW1uQnVuIGRlbW8gZml4dHVyZTEQMA4GA1UEAwwHTURRU2lnbjAeFw0yNjEwMjUxMDU3NDNaFw0zMTAxMTQxMDU3NDNaMGsxCzAJBgNVBAYTAk1EMR4wHAYDVQQKDBVlU2VtbkJ1biBkZW1vIGZpeHR1cmUxEDAOBgNVBAQMB03Djk5EUlUxEDAOBgNVBCoMB8iYVEVGQU4xGDAWBgNVBAMMD03Djk5EUlUgyJhURUZBTjBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABKGfiD8oWDHd3yNUy8oX+nbarKEQ+IFp5KfkG2bGpvIc8+PtMGRiHupk3uDs2XJOwisDd74PwugcqWlKQdc6+GSjQjBAMB0GA1UdDgQWBBTpx5ufVV6QvSv/z7UJwzkMig0GeDAfBgNVHSMEGDAWgBQwBq4FMpeN/41slktiRMNyorYQZzAKBggqhkjOPQQDAgNHADBEAiA1v+PKvjw+utszYzYD8v5iGbWasnFeuGiomA+kDq4XvwIgC03ggPaf2cBPWcdimJNL/A+KfQStJybrkehktCubkk4=",
    ]
    #endif
}
