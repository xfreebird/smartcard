import SwiftUI
import MoldSignKit

/// A separate approval for the public authentication certificate in this insertion.
struct HUBLoginSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var computer: String? = nil
    let open: (URL) -> Void
    @State private var byPhone = false
    @State private var reader: String?
    @State private var identity: SigningService.CertificateSummary?
    @State private var pin = ""
    @State private var error: String?
    @State private var operation: Task<Void, Never>?
    @State private var submitted = false
    @State private var nfc = false
    @State private var identifying = false
    @State private var number = ""
    private var slots: [CardSlot] {
        model.cards.filter { $0.certificate?.country == .romania && $0.problemText == nil }
    }
    private var selectedSlot: CardSlot? {
        nfc || byPhone ? nil : slots.first { $0.reader == reader }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let computer {
                        Label(computer, systemImage: "desktopcomputer")
                        Text(L10n.text(.hub_computer_approval)).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(RomanianHUB.authenticationHost)
                    #if os(macOS)
                    if let session = model.phoneSigner.liveSession, session.supportsHUB {
                        Picker(L10n.text(.phone_source_label), selection: $byPhone) {
                            Text(L10n.text(.phone_source_reader)).tag(false)
                            Text(L10n.text(.phone_source_phone)).tag(true)
                        }.pickerStyle(.segmented).disabled(submitted)
                        if byPhone {
                            Label(session.phoneName, systemImage: "iphone")
                            if !submitted {
                                Button(L10n.text(.hub_cei_login)) {
                                    submitted = true
                                    operation = Task {
                                        do {
                                            let destination = try await session.requestHUBLogin()
                                            guard !Task.isCancelled, model.phoneSigner.liveSession === session else { return }
                                            open(destination)
                                        } catch { if !Task.isCancelled { self.error = L10n.text(.hub_failed) } }
                                    }
                                }
                            }
                        }
                    }
                    #endif
                    #if os(iOS)
                    if model.nfcAvailable {
                        Picker(L10n.text(.browser_nfc_method), selection: $nfc) {
                            Text(L10n.text(.signing_method_nfc)).tag(true)
                            Text(L10n.text(.signing_method_reader)).tag(false)
                        }.pickerStyle(.segmented).disabled(identifying || submitted)
                    }
                    #endif
                    if !nfc && !byPhone {
                        Text(L10n.text(.hub_reader_hint)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !nfc && !byPhone && !slots.isEmpty {
                        Picker(L10n.text(.ui_reader), selection: $reader) {
                            ForEach(slots) { slot in
                                Text(slot.reader).tag(Optional(slot.reader))
                            }
                        }
                        .disabled(submitted)
                    }
                }
                #if os(iOS)
                if nfc && identity == nil && !submitted {
                    if identifying {
                        ProgressView(L10n.text(.ui_reading_the_card))
                    } else {
                        RomanianCANEntry(can: $number)
                        Section {
                            Button(L10n.text(.hub_identify)) { identify() }
                                .disabled(!RomanianCEIProfile.acceptsCAN(number))
                                .accessibilityIdentifier("browser.hub.identify")
                        } footer: { Text(L10n.text(.hub_nfc_hint)) }
                    }
                }
                #endif
                if let identity, !submitted, !byPhone {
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
            guard model.canChangeCardCountry else { dismiss(); return }
            model.hubLoginInProgress = true
            reader = model.romanianReaderCard?.reader
            #if os(macOS)
            byPhone = model.phoneSigner.liveSession?.supportsHUB == true && (model.cardIsOnPhone || reader == nil)
            #endif
            #if os(iOS)
            nfc = model.nfcAvailable && (model.signingMethod == .nfc || reader == nil)
            #endif
        }
        .onDisappear {
            operation?.cancel()
            number = ""
            pin = ""
            model.hubLoginInProgress = false
        }
        .onChange(of: slots) { _, slots in
            guard !submitted else { return }
            if !slots.contains(where: { $0.reader == reader }) { reader = slots.first?.reader }
        }
        .onChange(of: nfc) { _, _ in
            identity = nil
            pin = ""
            error = nil
            number = ""
        }
        .task(id: model.hubLoginInProgress ? selectedSlot : nil) {
            guard !submitted else { return }
            identity = nil
            pin = ""
            error = nil
            guard !nfc, let reader = selectedSlot?.reader, model.hubLoginInProgress else { return }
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

    #if os(iOS)
    private func identify() {
        guard nfc, !identifying, model.hubLoginInProgress else { return }
        identifying = true
        error = nil
        let can = number
        operation = Task {
            defer { identifying = false }
            do {
                let result = try await model.presentHUBCard { try RomanianHUB.identifyNFC(on: $0, can: can) }
                if !Task.isCancelled { identity = result }
            } catch {
                if !Task.isCancelled { self.error = L10n.text(.hub_certificate_failed) }
            }
        }
    }
    #endif

    private func authenticate(_ identity: SigningService.CertificateSummary) {
        guard !submitted, model.hubLoginInProgress, nfc || selectedSlot != nil else { return }
        submitted = true
        let service = model.service
        let enteredPIN = pin
        pin = ""
        operation = Task {
            do {
                #if os(iOS)
                if nfc {
                    let can = number
                    let destination = try await model.presentHUBCard {
                        try RomanianHUB.loginNFC(on: $0, can: can, expectedCertificate: identity.der, pin: enteredPIN)
                    }
                    if !Task.isCancelled { open(destination) }
                    return
                }
                #endif
                guard let reader = selectedSlot?.reader else { throw CardError.noCard }
                let worker = Task.detached {
                    try service.loginToHUB(reader: reader, expectedCertificate: identity.der, pin: enteredPIN)
                }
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
