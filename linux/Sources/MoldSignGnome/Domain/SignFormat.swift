import Foundation
import MoldSignKit

enum SignFormat: String, CaseIterable, Codable {
    case padesT, padesB, xadesBES, xadesT, xadesC

    var label: String {
        switch self {
        case .padesT: return L10n.text(.format_pdf)
        case .padesB: return L10n.text(.ro_pdf_baseline)
        case .xadesBES: return L10n.text(.format_xml)
        case .xadesT: return L10n.text(.format_xml_time)
        case .xadesC: return L10n.text(.format_xml_data)
        }
    }

    var xades: XAdESSigner.Format? {
        switch self {
        case .padesT, .padesB: return nil
        case .xadesBES: return .bes
        case .xadesT: return .t
        case .xadesC: return .c
        }
    }

    var outputExtension: String { xades == nil ? "pdf" : "xml" }

    /// PDF → PAdES-T, anything else → XAdES-T detached (docs/10 principle 2).
    static func automatic(for url: URL) -> SignFormat {
        url.pathExtension.lowercased() == "pdf" ? .padesT : .xadesT
    }

    /// Choices offered for a file. A PDF can also get a detached XAdES over its bytes (`<name>-semnat.xml`);
    /// other files pick an XAdES level.
    static func choices(for url: URL, romanian: Bool = false) -> [SignFormat] {
        if romanian { return url.pathExtension.lowercased() == "pdf" ? [.padesB] : [] }
        return url.pathExtension.lowercased() == "pdf" ? [.padesT, .xadesBES, .xadesT, .xadesC] : [.xadesBES, .xadesT, .xadesC]
    }
}
