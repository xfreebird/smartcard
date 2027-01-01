import Foundation
import MoldSignKit

enum SignFormat: String, CaseIterable, Codable {
    case padesT, xadesBES, xadesT, xadesC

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

    var outputExtension: String { xades == nil ? "pdf" : "xml" }

    /// PDF → a signature inside the PDF, anything else → a detached XAdES (docs/10 principle 2): PAdES-T and
    /// XAdES-T for a Moldovan card. A Romanian card's signatures carry no timestamp (spec/country-profiles.md
    /// "No timestamp"): its PDF signature is the same choice, written without one by the core, and its other
    /// files get the plain XAdES.
    static func automatic(for url: URL, country: CardCountry = .moldova) -> SignFormat {
        if url.pathExtension.lowercased() == "pdf" { return .padesT }
        return country == .romania ? .xadesBES : .xadesT
    }

    /// Choices offered for a file. A PDF can also get a detached XAdES over its bytes (`<name>-semnat.xml`);
    /// other files pick an XAdES level. A Romanian card signs the plain XAdES only: the timestamp service and
    /// the revocation lists the other two levels name are the Moldovan authorities' (spec/country-profiles.md).
    static func choices(for url: URL, country: CardCountry = .moldova) -> [SignFormat] {
        var levels: [SignFormat] = [.xadesBES]
        if country == .moldova {
            levels.append(.xadesT)
            levels.append(.xadesC)
        }
        return url.pathExtension.lowercased() == "pdf" ? [.padesT] + levels : levels
    }

    /// What a card of this country signs in place of this format: the nearest thing it can. For a Romanian
    /// card "XAdES with time" and "XAdES with validation data" are the plain XAdES.
    func adjusted(for country: CardCountry) -> SignFormat {
        guard country == .romania else { return self }
        return self == .xadesT || self == .xadesC ? .xadesBES : self
    }
}
