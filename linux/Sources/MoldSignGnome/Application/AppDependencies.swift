import Dispatch
import Foundation
import MoldSignKit

/// Narrow platform seams let tests replace PC/SC monitoring and the Secret Service.
protocol CardMonitoring: AnyObject {
    var onChange: ((ReaderSnapshot) -> Void)? { get set }
    func start(interval: DispatchTimeInterval)
    func stop()
    func refresh()
}

protocol PINStoring: AnyObject {
    func save(_ pin: String, certID: String, holder: String) throws
    func load(certID: String) -> PINLookup
    func hasPIN(certID: String) -> Bool
    @discardableResult func delete(certID: String) -> Bool
    func deleteAll() -> Bool
    func availabilityProblem() -> String?
}

protocol BridgeHosting: AnyObject {
    func forgetCard(certificateSHA1: String)
    var allowsLegacyDesktopClient: Bool { get set }
    var state: BridgeState { get }
    var previewPDFEnabled: (() -> Bool)? { get set }
    var previewPDF: ((BridgeRequest, Data, @escaping (PDFStampDecision) -> Void) -> Void)? { get set }
    var authorize: ((BridgeRequest, @escaping (BridgeDecision) -> Void) -> Void)? { get set }
    var onSignResult: ((BridgeRequest, Error?) -> Void)? { get set }
    var onLocalCardSigned: ((Data) -> Void)? { get set }
    /// The card at a paired phone while the owner signs with it (PS-08): nil when the readers sign, throws
    /// while the phone cannot be asked. Asked on the main loop.
    var remoteCard: (() throws -> MoldSignServer.RemoteCard?)? { get set }
    var onStateChange: (() -> Void)? { get set }
    func start()
    func stop()
}

protocol DocumentVerifying {
    func verify(_ url: URL) -> [SignatureReport]
    func verify(_ url: URL, companions: [URL]) -> [SignatureReport]
}

extension DocumentVerifying {
    func verify(_ url: URL, companions: [URL]) -> [SignatureReport] { verify(url) }
}

// Test bridges can ignore the legacy-client capability; production BridgeHost owns it.
extension BridgeHosting {
    var previewPDFEnabled: (() -> Bool)? { get { nil } set {} }
    var allowsLegacyDesktopClient: Bool { get { false } set {} }
}

extension BridgeHosting {
    var previewPDF: ((BridgeRequest, Data, @escaping (PDFStampDecision) -> Void) -> Void)? { get { nil } set {} }
}
