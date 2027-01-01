import SwiftUI
import MoldSignKit

/// A separate approval for the public authentication certificate in this insertion.
struct HUBLoginSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let open: (URL) -> Void
    @State private var reader: String?
    @State private var identity: SigningService.CertificateSummary?
    @State private var pin = ""
    @State private var error: String?
    @State private var operation: Task<Void, Never>?
    @State private var submitted = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(RomanianHUB.authenticationHost)
                    Text(L10n.text(.hub_reader_hint)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !model.cards.isEmpty {
                        Picker(L10n.text(.ui_reader), selection: $reader) {
                            ForEach(model.cards) { slot in
                                Text(slot.reader).tag(Optional(slot.reader))
                            }
                        }
                        .disabled(submitted)
                    }
                }
                if let identity, !submitted {
                    Section {
                        Text(identity.holder)
                        Text(identity.fullFingerprint).font(.caption.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                        #if os(macOS)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.text(.hub_pin)).font(.headline)
                            SecureField(L10n.text(.hub_pin), text: $pin)
                                .labelsHidden().textFieldStyle(.roundedBorder)
                                .accessibilityIdentifier("browser.hub.pin")
                        }
                        #else
                        SecureField(L10n.text(.hub_pin), text: $pin)
                            .keyboardType(.numberPad).textContentType(.none)
                            .accessibilityIdentifier("browser.hub.pin")
                        #endif
                    } footer: {
                        Text(L10n.text(.hub_pin_hint)).fixedSize(horizontal: false, vertical: true)
                    }
                    Button(L10n.text(.hub_cei_login)) { authenticate(identity) }
                        .disabled(!RomanianCEIProfile.PINRole.authentication.accepts(pin))
                        .accessibilityIdentifier("browser.hub.submit")
                }
                if let error { Text(error).foregroundStyle(.red) }
                if submitted && error == nil { ProgressView() }
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle(RomanianHUB.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.ui_cancel)) { dismiss() }
                }
            }
        }
        .onAppear {
            guard model.canChangeCardCountry, model.cardCountry == .romania else { dismiss(); return }
            model.hubLoginInProgress = true
            reader = model.selectedCard?.reader
        }
        .onDisappear {
            operation?.cancel()
            pin = ""
            model.hubLoginInProgress = false
        }
        .onChange(of: model.cards) { _, slots in
            guard !submitted else { return }
            if !slots.contains(where: { $0.reader == reader }) { reader = slots.first?.reader }
        }
        .task(id: model.hubLoginInProgress ? model.cards.first { $0.reader == reader } : nil) {
            guard !submitted else { return }
            identity = nil
            pin = ""
            error = nil
            guard let reader, model.hubLoginInProgress, model.cards.contains(where: { $0.reader == reader }) else { return }
            let service = model.service
            let worker = Task.detached { try service.readHUBIdentity(reader: reader) }
            do {
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled else { return }
                identity = result
            } catch {
                if !Task.isCancelled { self.error = L10n.text(.hub_certificate_failed) }
            }
        }
    }

    private func authenticate(_ identity: SigningService.CertificateSummary) {
        guard let reader, !submitted, model.hubLoginInProgress, model.cardCountry == .romania else { return }
        submitted = true
        let service = model.service
        let enteredPIN = pin
        pin = ""
        operation = Task {
            let worker = Task.detached {
                try service.loginToHUB(reader: reader, expectedCertificate: identity.der, pin: enteredPIN)
            }
            do {
                let destination = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                if !Task.isCancelled { open(destination) }
            } catch {
                guard !Task.isCancelled else { return }
                switch error {
                case CardError.wrongPIN:
                    let message = AppModel.describe(error)
                    self.error = [message.message, message.recovery].joined(separator: " ")
                case CardError.pinBlocked:
                    self.error = L10n.text(.hub_pin_blocked)
                default:
                    self.error = L10n.text(.hub_failed)
                }
            }
        }
    }
}
