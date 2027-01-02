import CAdwaita
import MoldSignKit

/// A click is permission for the action shown on this particular connection.
/// A stale View or Unlock button must never become a request to a phone.
struct PhoneCardSelection: Equatable {
    let session: PhoneSignerComputerSession
    let certificate: IdentityCards.Certificate
    let supportsImport: Bool
    let action: CardIdentityOverlay.Action?

    init?(_ controller: AppController) {
        // A USB token has no identity document to show, import or save.
        guard controller.phone.tokenFamily == nil, let session = controller.identitySession,
              let certificate = controller.phone.certificate else { return nil }
        self.session = session
        self.certificate = certificate
        supportsImport = session.supportsPreview
        let cards = controller.identityCards
        if cards.ceiImages?.certificate.der == certificate.der || cards.shared(on: session) != nil || cards.preview(certificate.sha1Hex)?.certificate.der == certificate.der {
            action = .view
        } else if certificate.country == .romania ? cards.hasCeiCopies(certificate.sha1Hex) : cards.hasSaved(for: certificate.sha1Hex) {
            action = .unlock
        } else {
            action = supportsImport ? .importPhone : nil
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.session === rhs.session && lhs.certificate.der == rhs.certificate.der &&
            lhs.supportsImport == rhs.supportsImport && lhs.action == rhs.action
    }

    func canOpen(_ controller: AppController) -> Bool {
        !controller.isSigning && !controller.bridgeSigning && !controller.identityCards.busy &&
            controller.phone.stage == nil && PhoneCardSelection(controller) == self
    }
}

extension CardIdentityOverlay {
    /// Lookup only. Rendering a signing screen never reads the chip or opens the keyring.
    func display(_ controller: AppController, id: String?, selected: Bool) {
        let cards = controller.identityCards
        var action: Action?
        if let id, selected {
            if cards.hasDetails(for: id) {
                action = .view
            } else {
                action = cards.hasSaved(for: id) ? .unlock : .read
            }
        }
        let portrait = id.flatMap { cards.portrait(for: $0) }
        show(action: action, portrait: portrait, enabled: !cards.busy && !controller.isSigning && !controller.bridgeSigning,
             decode: identityTexture)
    }
}
