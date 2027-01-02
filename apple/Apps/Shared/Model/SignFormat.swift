import SwiftUI
import MoldSignKit

enum SignFormat: String, CaseIterable, Identifiable {
    case padesT, xadesBES, xadesT, xadesC
    var id: String { rawValue }

    var label: String {
        switch self {
        case .padesT: return L10n.text(.format_pdf)
        case .xadesBES: return L10n.text(.format_xml)
        case .xadesT: return L10n.text(.format_xml_time)
        case .xadesC: return L10n.text(.format_xml_data)
        }
    }

    var xades: XAdESSigner.Format? {
        switch self {
        case .padesT: return nil
        case .xadesBES: return .bes
        case .xadesT: return .t
        case .xadesC: return .c
        }
    }

    /// PDF → a signature inside the PDF, anything else → a detached XAdES (docs/10 principle 2). With time
    /// for a Moldovan card; a Romanian card's signatures carry no timestamp (spec/country-profiles.md).
    static func automatic(for url: URL, country: CardCountry = .moldova) -> SignFormat {
        if url.pathExtension.lowercased() == "pdf" { return .padesT }
        return country == .romania ? .xadesBES : .xadesT
    }

    /// What a card of this country signs instead, when it cannot make this form.
    func available(for country: CardCountry) -> SignFormat {
        country == .romania && (self == .xadesT || self == .xadesC) ? .xadesBES : self
    }

    /// PDFs: PAdES-T inside the PDF (default) or a detached XAdES next to it; other files: XAdES only.
    static func choices(for url: URL, country: CardCountry = .moldova) -> [SignFormat] {
        // A Romanian CEI signs the plain forms: the timestamp service and the revocation lists the other
        // two name are the Moldovan authorities'.
        if country == .romania {
            return url.pathExtension.lowercased() == "pdf" ? [.padesT, .xadesBES] : [.xadesBES]
        }
        return url.pathExtension.lowercased() == "pdf" ? [.padesT, .xadesBES, .xadesT, .xadesC] : [.xadesBES, .xadesT, .xadesC]
    }
}
