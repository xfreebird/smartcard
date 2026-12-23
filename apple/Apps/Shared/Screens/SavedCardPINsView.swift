import SwiftUI

/// Manage the same certificate identity across NFC and USB, including disconnected cards.
struct SavedCardPINsView: View {
    @Environment(AppModel.self) private var model

    #if os(macOS)
    @State private var removalFailed = false
    #endif

    var body: some View {
        let accounts = model.savedPINAccounts
        let known = model.knownSigningCertificates.map(\.sha1Hex)
        #if os(macOS)
        let previews = model.savedPreviewAccounts
        let access = model.savedAccessAccounts
        // A preview-only card may be disconnected, with no public certificate saved.
        let otherCards = Set(known + previews + access).subtracting(accounts).sorted()
        #else
        let otherCards = known.filter { !accounts.contains($0) }
        #endif
        Form {
            Section {
                if accounts.isEmpty {
                    Text(L10n.text(.ui_no_saved_pins)).foregroundStyle(.secondary)
                }
                ForEach(accounts, id: \.self) { account in
                    accountRow(account)
                }
                #if os(macOS)
                if !accounts.isEmpty {
                    Button(role: .destructive) {
                        for account in accounts where !model.deleteSavedPIN(certID: account) { removalFailed = true }
                    } label: { Label(L10n.text(.ui_delete_all_pins), systemImage: "trash") }
                }
                #endif
            } header: {
                Text(L10n.text(.ui_saved_pins))
            } footer: {
                #if os(macOS)
                Text(L10n.text(.identity_forget_hint))
                #else
                Text(L10n.text(.card_forget_hint))
                #endif
            }
            #if os(macOS)
            if !previews.isEmpty {
                Section(L10n.text(.identity_preview_heading)) {
                    ForEach(previews, id: \.self) { account in
                        HStack {
                            accountLabel(account)
                            Spacer()
                            Button(L10n.text(.identity_preview_delete), role: .destructive) {
                                removalFailed = !model.forgetIdentityPreview(certID: account)
                            }
                            .accessibilityIdentifier("savedPreview.delete.\(account)")
                        }
                    }
                }
            }
            if !access.isEmpty {
                Section(L10n.text(.identity_access_heading)) {
                    ForEach(access, id: \.self) { account in
                        HStack {
                            accountLabel(account)
                            Spacer()
                            Button(L10n.text(.identity_access_forget), role: .destructive) {
                                removalFailed = !model.forgetIdentityAccess(certID: account)
                            }
                        }
                    }
                }
            }
            #endif
            if !otherCards.isEmpty {
                Section(L10n.text(.card_without_pin)) {
                    ForEach(otherCards, id: \.self) { account in
                        accountRow(account)
                    }
                }
            }
        }
        .formStyle(.grouped)
        #if os(macOS)
        .alert(L10n.text(.identity_access_delete_failed), isPresented: $removalFailed) {}
        #endif
        .disabled(!model.canChangeSigningMethod)
        .navigationTitle(L10n.text(.card_saved_identities_title))
    }

    private func accountLabel(_ account: String) -> some View {
        let holder = model.knownSigningCertificates.first { $0.sha1Hex == account }?.holder
            ?? model.cards.compactMap(\.certificate).first { $0.sha1Hex == account }?.holder
        return VStack(alignment: .leading, spacing: 4) {
            Text(holder ?? L10n.text(.ui_identity_card))
            Text(String(account.suffix(8))).font(.caption.monospaced()).foregroundStyle(.secondary)
                .help(account)
        }
    }

    private func accountRow(_ account: String) -> some View {
        HStack {
            accountLabel(account)
            Spacer()
            Button(role: .destructive) {
                #if os(macOS)
                removalFailed = !model.forgetCard(certID: account)
                #else
                model.forgetCard(certID: account)
                #endif
            } label: {
                Label(L10n.text(.card_forget), systemImage: "trash")
            }
            .accessibilityIdentifier("savedPIN.delete.\(account)")
        }
    }
}
