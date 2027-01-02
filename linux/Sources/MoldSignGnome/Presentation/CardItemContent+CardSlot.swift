import Foundation
import MoldSignKit

extension CardArt.USBToken {
    init(_ family: TokenFamily) {
        switch family {
        case .ePass2003: self = .ePass2003
        case .idPrime, .safeNetJava: self = .safeNet
        case .cryptoMate64: self = .cryptoMate64
        }
    }
}

extension CardItemContent {
    /// Each field occupies at most one paragraph. Embedded line breaks in a
    /// certificate must not push the issuer or the validity date off the face.
    static func tokenIdentity(holder: String, organization: String?) -> String {
        [holder, organization].compactMap { $0 }
            .map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    init(card: CardSlot, index: Int, count: Int, busy: Bool, changingPIN: Bool = false, selected: Bool, expanded: Bool) {
        let cert = card.certificate
        let token = card.tokenFamily.map(CardArt.USBToken.init)
        let state: CardArt.Face.State
        if cert != nil { state = changingPIN ? .changingPIN : busy ? .busy : .ready }
        else if card.needsCertificateChoice { state = .chooseCertificate }
        else if let problem = card.problem { state = .problem(problem) }
        else { state = .reading }
        face = CardArt.Face(surname: cert?.surname, givenNames: cert?.givenNames,
            validUntil: cert?.notAfter.map(Format.cardDate), issuer: cert?.issuerName,
            state: state, reader: card.reader,
            hueShift: CardArt.hueShift(sha1Hex: cert?.sha1Hex, fallback: card.reader),
            showsReader: true, reservesDisclosure: false, chosen: selected && expanded, token: token,
            tokenHolder: card.isUSBToken ? cert.map { Self.tokenIdentity(holder: $0.holder, organization: $0.organizationName) } : nil,
            tokenCertificateCount: card.isUSBToken ? card.availableCertificates.count : 0)
        face.isRomanian = cert?.country == .romania
        self.selected = selected
        self.expanded = expanded
        disclosureLabel = localized(.linux_choose_card_count, String(count))
        disclosureTooltip = expanded ? L10n.text(.ui_close_list) : disclosureLabel
        if let family = card.tokenFamily {
            var parts = [family.displayName]
            if let cert {
                parts += [card.certificateLabel(cert), cert.issuerName, L10n.text(changingPIN ? .ui_changing_pin : busy ? .ui_signing : .ui_ready_to_sign)]
            } else {
                parts += [L10n.text(.token_signing_certificates) + " " + String(card.certificateChoices.count),
                          L10n.text(.token_choose_certificate)]
            }
            parts.append(card.reader)
            if count > 1 { parts.append(localized(.linux_card_position, String(index + 1), String(count))) }
            label = parts.joined(separator: ", ")
            tooltip = card.reader
            return
        }
        let holder = cert?.holder
        if expanded {
            label = holder.map { localized(.linux_sign_with_holder, $0) } ?? localized(.linux_card_in_reader, card.reader)
            tooltip = selected ? L10n.text(.ui_selected_for_signing) : (holder.map { localized(.linux_sign_with_holder, $0) } ?? "")
            return
        }
        var parts: [String]
        switch state {
        case .ready, .busy, .changingPIN:
            parts = [localized(.linux_identity_holder, holder ?? "—")]
            if let until = cert?.notAfter { parts.append(localized(.linux_valid_until, Format.monthYear(until))) }
            parts.append(state == .changingPIN ? L10n.text(.ui_changing_pin) : state == .busy ? L10n.text(.ui_signing_2) : L10n.text(.ui_ready_to_sign_2))
        case .reading, .chooseCertificate:
            parts = [localized(.linux_identity_in_reader, card.reader), L10n.text(.ui_reading)]
        case .problem(let problem):
            parts = [localized(.linux_identity_in_reader, card.reader), problem, L10n.text(.ui_remove_and_reinsert_the_card)]
        case .away, .saved:
            parts = []   // phone and offline cards have their own presentation
        }
        if count > 1 { parts.append(localized(.linux_card_position, String(index + 1), String(count))) }
        label = parts.joined(separator: ", ")
        tooltip = count > 1 ? L10n.text(.ui_card_details_switches_cards) : L10n.text(.linux_card_details)
    }
}

extension SigningWallet.Page {
    /// Rendering a page uses only an already unlocked copy matching that
    /// exact insertion or a local copy. Phone grants stay on the phone panel.
    func details(in directory: IdentityCards) -> IdentityCards.Preview? {
        guard let account, let copy = directory.preview(account) else { return nil }
        switch self {
        case .reader(let slot):
            guard copy.certificate.der == slot.certificate?.der,
                  copy.source.matches(copy.certificate, cards: [slot], phone: nil) else { return nil }
        case .saved:
            guard case .local = copy.source else { return nil }
        }
        return copy
    }

    func content(index: Int, count: Int, busy: Bool, changingPIN: Bool = false, selected: Bool,
                 details: IdentityCards.Preview?, cei: RomanianCEIImages? = nil) -> CardItemContent {
        switch self {
        case .reader(let slot):
            return CardItemContent(card: slot, index: index, count: count, busy: busy, changingPIN: changingPIN, selected: selected, expanded: false)
        case .saved(let id):
            let suffix = id.suffix(8).uppercased()
            let cert = details?.certificate ?? cei?.certificate
            let face = CardArt.Face(surname: cert?.surname, givenNames: cert?.givenNames,
                validUntil: cert?.notAfter.map(Format.cardDate), issuer: cert?.issuerName,
                state: .saved(suffix), reader: "", hueShift: CardArt.hueShift(sha1Hex: id, fallback: id),
                showsReader: false, reservesDisclosure: false)
            let label = [L10n.text(.linux_wallet_saved), cert?.holder ?? suffix, L10n.text(.linux_wallet_insert),
                         localized(.linux_card_position, String(index + 1), String(count))].joined(separator: ", ")
            return CardItemContent(face: face, selected: selected, expanded: false, disclosureLabel: "",
                                   disclosureTooltip: "", label: label, tooltip: L10n.text(.linux_wallet_insert))
        }
    }
}
