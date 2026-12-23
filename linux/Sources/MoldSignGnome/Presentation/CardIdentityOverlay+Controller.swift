import CAdwaita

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
