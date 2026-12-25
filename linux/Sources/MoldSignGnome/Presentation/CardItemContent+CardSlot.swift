import Foundation
import MoldSignKit

extension CardItemContent {
    init(card: CardSlot, index: Int, count: Int, busy: Bool, selected: Bool, expanded: Bool) {
        let cert = card.certificate
        let tokenName = card.isEPass2003 ? TokenFamily.ePass2003.displayName : nil
        let state: CardArt.Face.State
        if cert != nil { state = busy ? .busy : .ready }
        else if card.needsCertificateChoice { state = .chooseCertificate }
        else if let problem = card.problem { state = .problem(problem) }
        else { state = .reading }
        face = CardArt.Face(surname: cert?.surname, givenNames: cert?.givenNames,
            validUntil: cert?.notAfter.map(card.isEPass2003 ? Format.tokenDate : Format.cardDate), issuer: cert?.issuerName,
            state: state, reader: card.reader,
            hueShift: CardArt.hueShift(sha1Hex: cert?.sha1Hex, fallback: card.reader),
            showsReader: true, reservesDisclosure: false, chosen: selected && expanded, tokenName: tokenName,
            tokenHolder: card.isEPass2003 ? cert?.holder : nil,
            tokenCertificateCount: card.isEPass2003 ? card.availableCertificates.count : 0)
        self.selected = selected
        self.expanded = expanded
        disclosureLabel = localized(.linux_choose_card_count, String(count))
        disclosureTooltip = expanded ? L10n.text(.ui_close_list) : disclosureLabel
        if let tokenName {
            var parts = [tokenName]
            if let cert {
                parts += [card.certificateLabel(cert), cert.issuerName, L10n.text(busy ? .ui_signing : .ui_ready_to_sign)]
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
        case .ready, .busy:
            parts = [localized(.linux_identity_holder, holder ?? "—")]
            if let until = cert?.notAfter { parts.append(localized(.linux_valid_until, Format.monthYear(until))) }
            parts.append(state == .busy ? L10n.text(.ui_signing_2) : L10n.text(.ui_ready_to_sign_2))
        case .reading, .chooseCertificate:
            parts = [localized(.linux_identity_in_reader, card.reader), L10n.text(.ui_reading)]
        case .problem(let problem):
            parts = [localized(.linux_identity_in_reader, card.reader), problem, L10n.text(.ui_remove_and_reinsert_the_card)]
        case .away:
            parts = []   // a card in a reader is never "away": that is the phone's card (PhonePanelContent)
        }
        if count > 1 { parts.append(localized(.linux_card_position, String(index + 1), String(count))) }
        label = parts.joined(separator: ", ")
        tooltip = count > 1 ? L10n.text(.ui_card_details_switches_cards) : L10n.text(.linux_card_details)
    }
}
