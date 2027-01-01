import SwiftUI

struct RomanianCardChoice: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L10n.text(.ro_cei_experimental), systemImage: "person.text.rectangle")
                .font(.headline)
            Text(L10n.text(.ro_signing_scope)).font(.callout).foregroundStyle(.secondary)
            Picker(L10n.text(.signing_default_method), selection: Binding(
                get: { model.signingMethod }, set: model.selectSigningMethod
            )) {
                Text(L10n.text(.guided_contactless)).tag(AppModel.SigningMethod.nfc).disabled(!model.nfcAvailable)
                Text(L10n.text(.guided_reader)).tag(AppModel.SigningMethod.reader)
            }
            .disabled(!model.canChangeSigningMethod).accessibilityIdentifier("roSigning.method")
            if model.signingMethod == .nfc {
                Text(L10n.text(.ro_can_hint)).font(.callout)
            } else if let certificate = model.certificate, certificate.country == .romania {
                if model.cards.filter({ $0.certificate?.country == .romania }).count > 1 {
                    Picker(L10n.text(.ui_reader), selection: Binding(
                        get: { model.selectedCard?.reader ?? "" }, set: model.selectCard
                    )) {
                        ForEach(model.cards.filter { $0.certificate?.country == .romania }) { card in
                            Text(card.reader).tag(card.reader)
                        }
                    }.disabled(!model.canChangeSigningMethod).accessibilityIdentifier("roSigning.reader")
                }
                Text(certificate.holder).font(.headline)
                Text(certificate.issuerName).font(.caption).foregroundStyle(.secondary)
            } else {
                Label(model.status.title, systemImage: "creditcard")
                Text(L10n.text(.ro_usb_hint)).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding().background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("roSigning.cardChoice")
    }
}
