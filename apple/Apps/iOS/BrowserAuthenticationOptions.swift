import SwiftUI

/// The browser uses the same signing method and card as the Sign screen.
struct BrowserAuthenticationOptions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let readCard: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                if model.cardCountry != .moldova {
                    Section { Text(L10n.text(.ro_other_features_pending)).foregroundStyle(.secondary) }
                }
                Section {
                    Label(L10n.text(model.bridgeState == .running ? .ui_browser_connection_on : .ui_browser_connection_off),
                          systemImage: model.bridgeState == .running ? "checkmark.circle" : "exclamationmark.circle")
                        .foregroundStyle(model.bridgeState == .running ? Theme.success : Theme.warning)
                }
                Section {
                    Picker(L10n.text(.browser_authentication_method), selection: Binding(
                        get: { model.signingMethod }, set: model.selectSigningMethod
                    )) {
                        Text(L10n.text(.browser_nfc_method)).tag(AppModel.SigningMethod.nfc).disabled(!model.nfcAvailable)
                        Text(L10n.text(.browser_nfc_reader)).tag(AppModel.SigningMethod.reader)
                    }.pickerStyle(.inline)
                    .accessibilityIdentifier("browser.signingMethod")
                }
                if model.signingMethod == .nfc {
                    Section(L10n.text(.ui_card)) {
                        if model.nfcCertificate != nil {
                            Text(L10n.text(.browser_nfc_ready)).font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(model.knownSigningCertificates, id: \.sha1Hex) { card in
                            Button {
                                model.selectNFCCard(card.sha1Hex)
                            } label: {
                                HStack {
                                    Text("\(card.holder) · \(card.sha1Hex.suffix(8).uppercased())")
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                    if model.nfcCertificate?.sha1Hex == card.sha1Hex && model.nfcCertificate?.der == card.der {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            .accessibilityIdentifier("browser.nfc.identity.\(card.sha1Hex)")
                        }
                        Button(L10n.text(.browser_nfc_read), action: readCard)
                            .disabled(!model.nfcAvailable || model.demoMode)
                    }
                    if let error = model.browserNFC.error {
                        Section { Text(error).foregroundStyle(.red) }
                    }
                } else if model.status != .unavailable && !model.cards.isEmpty {
                    Section(L10n.text(.ui_card)) {
                        ForEach(model.cards) { card in
                            Button {
                                guard model.cards.contains(card) else { return }
                                model.selectCard(card.reader)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        if let certificate = card.certificate { Text(certificate.holder) }
                                        Text(card.reader).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if model.selectedCard == card { Image(systemName: "checkmark") }
                                }
                            }.disabled(card.certificate == nil || card.problemText != nil)
                            if card.tokenCertificates.count > 1 {
                                TokenCertificateMenu(slot: card)
                            }
                        }
                    }
                } else {
                    Section {
                        Label(model.status.title, systemImage: "exclamationmark.circle")
                            .foregroundStyle(Theme.warning)
                    } footer: { Text(model.status.subtitle) }
                }
            }
            .disabled(!model.canChangeSigningMethod || model.cardCountry != .moldova)
            .navigationTitle(L10n.text(.browser_authentication_method))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(.ui_done)) { dismiss() }
                }
            }
        }
    }
}
