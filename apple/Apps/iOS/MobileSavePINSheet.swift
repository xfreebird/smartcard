import MoldSignKit
import SwiftUI

struct MobilePINRequest: Identifiable {
    let certificate: SigningService.CertificateSummary
    var enrolling = false
    var id: String { certificate.sha1Hex }
}

/// Save against the certificate shown here, independent of the current signing selection.
struct MobileSavePINSheet: View {
    let certificate: SigningService.CertificateSummary
    var enrolling = false
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var saveFailed = false
    @State private var closing = false
    @FocusState private var focus: Field?

    private enum Field { case pin, confirmation }

    private var available: Bool {
        phase == .active && UIApplication.shared.isProtectedDataAvailable &&
        model.canSaveMobilePIN(for: certificate, enrolling: enrolling)
    }

    private var validPIN: Bool {
        (4...8).contains(pin.utf8.count) && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: certificate.holder).font(.headline)
                            Text(L10n.text(.card_reference, String(certificate.sha1Hex.suffix(8)).uppercased()))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    } icon: {
                        Image(systemName: "person.text.rectangle").font(.title2).foregroundStyle(Theme.brand)
                    }
                } footer: {
                    Text(L10n.text(.mobile_pin_save_hint))
                }
                Section {
                    SecureField(L10n.text(.ui_pin), text: $pin)
                        .focused($focus, equals: .pin)
                        .accessibilityHint(L10n.text(.card_pin_format))
                        .accessibilityIdentifier("card.pin.input")
                        .submitLabel(.next)
                        .onSubmit { if validPIN { focus = .confirmation } }
                        .onChange(of: pin) { _, value in
                            confirmation = ""
                            if !value.isEmpty { saveFailed = false }
                        }
                    SecureField(L10n.text(.card_pin_confirm), text: $confirmation)
                        .focused($focus, equals: .confirmation)
                        .accessibilityIdentifier("card.pin.confirm")
                        .onSubmit { save() }
                } footer: {
                    if saveFailed {
                        warning(.card_pin_save_failed)
                    } else if !pin.isEmpty && !validPIN && (pin.utf8.count >= 4 || focus != .pin) {
                        warning(.card_pin_format)
                    } else if validPIN && !confirmation.isEmpty && confirmation != pin &&
                                (confirmation.utf8.count >= pin.utf8.count || focus != .confirmation) {
                        warning(.card_pin_mismatch)
                    } else {
                        Text(L10n.text(.card_pin_format))
                    }
                }
                .keyboardType(.asciiCapableNumberPad)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.text(.ui_pin))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.ui_cancel), role: .cancel) { close() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    if focus == .pin {
                        Button(L10n.text(.mobile_entry_next)) { focus = .confirmation }.disabled(!validPIN)
                    }
                    Button(L10n.text(.ui_done)) { focus = nil }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: save) {
                    Label(L10n.text(.mobile_pin_set), systemImage: "key")
                        .font(.headline).frame(maxWidth: .infinity)
                }
                .nativeButtonStyle(.prominent).controlSize(.large)
                .disabled(!available || !validPIN || pin != confirmation)
                .accessibilityIdentifier("card.pin.submit")
                .frame(maxWidth: 480).padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
        .tint(Theme.brand)
        .presentationDragIndicator(.visible)
        .appPreferences()
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .onAppear { if available { focus = .pin } }
        .onChange(of: certificate.der) { _, _ in close() }
        .onChange(of: available, initial: true) { _, ready in if !ready { close() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            close()
        }
        .onDisappear { clear() }
    }

    private func warning(_ key: L10n.Key) -> some View {
        Label(L10n.text(key), systemImage: "exclamationmark.triangle").foregroundStyle(Theme.danger)
    }

    private func save() {
        guard !closing, available else { return close() }
        guard validPIN, pin == confirmation else { return }
        do {
            try model.saveMobilePIN(pin, for: certificate, enrolling: enrolling)
            close()
        } catch {
            clear()
            saveFailed = true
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
