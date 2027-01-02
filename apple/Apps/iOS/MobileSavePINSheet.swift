import MoldSignKit
import SwiftUI

struct MobilePINRequest: Identifiable {
    let certificate: SigningService.CertificateSummary
    var replacing = false
    var id: String { (certificate.savedPINCredentialID ?? certificate.sha1Hex) + (replacing ? ":replace" : "") }
}

/// Save against the certificate shown here, independent of the current signing selection.
struct MobileSavePINSheet: View {
    let certificate: SigningService.CertificateSummary
    /// Replaces the PIN already saved for this certificate.
    var replacing = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var saveFailed = false
    @State private var writeFailed = false
    @State private var closing = false
    @State private var saveAuthority: AppModel.PINSaveAuthority?
    @FocusState private var focus: PINSaveField?

    private var available: Bool {
        phase == .active && UIApplication.shared.isProtectedDataAvailable &&
        canStore &&
        (saveAuthority.map { model.pinSaveAuthorityIsCurrent($0, for: certificate) } ?? true)
    }

    private var canStore: Bool {
        guard replacing else { return model.canSaveMobilePIN(for: certificate) }
        // A failed write may have removed the old value. The form stays open for another try.
        return writeFailed ? model.canWriteSavedPIN(for: certificate) : model.canReplaceSavedPIN(for: certificate)
    }

    private var validPIN: Bool {
        certificate.acceptsSigningPIN(pin)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if certificate.isUSBToken {
                        PINIdentityHeader(holder: certificate.holder, identity: certificate.pinPromptIdentity,
                                          family: certificate.tokenPIN?.family)
                    } else {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: certificate.holder).font(.headline)
                                Text(L10n.text(.card_reference, String(certificate.sha1Hex.suffix(8)).uppercased()))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "person.text.rectangle").font(.title2).foregroundStyle(Theme.brand)
                        }
                    }
                } footer: {
                    Text(L10n.text(certificate.isUSBToken ? .token_pin_save_hint : .mobile_pin_save_hint))
                }
                Section {
                    PINSaveFields(kind: certificate.tokenPIN, country: certificate.country, pin: $pin, confirmation: $confirmation,
                                  saveFailed: $saveFailed, validPIN: validPIN, focus: $focus, save: save)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.text(replacing ? .saved_pin_change : .card_pin_save))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.ui_cancel), role: .cancel) { close() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                // A number pad has no Return key and covers the second field, and a keyboard toolbar does not
                // always appear in this sheet: the button above the keyboard leads on, then saves.
                Group {
                    if focus == .pin {
                        Button { focus = .confirmation } label: {
                            Text(L10n.text(.mobile_entry_next)).font(.headline).frame(maxWidth: .infinity)
                        }
                        .disabled(!validPIN)
                        .accessibilityIdentifier("card.pin.next")
                    } else {
                        Button(action: save) {
                            Label(L10n.text(.mobile_pin_set), systemImage: "key")
                                .font(.headline).frame(maxWidth: .infinity)
                        }
                        .disabled(!available || !validPIN || pin != confirmation)
                        .accessibilityIdentifier("card.pin.submit")
                    }
                }
                .nativeButtonStyle(.prominent).controlSize(.large)
                .frame(maxWidth: 480).padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .tint(Theme.brand)
        .presentationDragIndicator(.visible)
        .appPreferences()
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .onAppear {
            if saveAuthority == nil { saveAuthority = model.pinSaveAuthority(for: certificate) }
            if available { focus = .pin }
        }
        .onChange(of: certificate.der) { _, _ in close() }
        .onChange(of: available, initial: true) { _, ready in if !ready { close() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            close()
        }
        .onDisappear { clear() }
    }

    private func save() {
        guard !closing, available, let saveAuthority else { return close() }
        guard validPIN, pin == confirmation else { return }
        do {
            if replacing { try model.replaceSavedPIN(pin, for: certificate, authority: saveAuthority) }
            else { try model.saveMobilePIN(pin, for: certificate, authority: saveAuthority) }
            close()
        } catch {
            saveFailed = true
            writeFailed = true
            clear()
            focus = .pin
            AccessibilityNotification.Announcement(L10n.text(.card_pin_save_failed)).post()
        }
    }

    private func clear() {
        focus = nil
        pin = ""
        confirmation = ""
    }

    private func close() {
        guard !closing else { return }
        closing = true
        clear()
        dismiss()
    }
}
