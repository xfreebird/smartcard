import SwiftUI
import MoldSignKit

/// Settings › Sign on a computer: what the phone is ready for, which card it uses and which computers
/// may ask. Day to day nobody needs this screen: keeping the app open is enough.
struct ComputerSigningScreen: View {
    @Environment(AppModel.self) private var model
    @State private var forgetting: PhoneSignerPeer?
    @State private var readingCard = false
    private var signer: PhoneSignerPhone { model.computerSigner }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                status
                group { cardRow }
                if !signer.computers.isEmpty {
                    group {
                        ForEach(Array(signer.computers.enumerated()), id: \.element.id) { index, computer in
                            if index > 0 { Divider().padding(.leading, 56) }
                            computerRow(computer)
                        }
                    }
                }
                steps
            }
            .frame(maxWidth: 560).padding(24).frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(L10n.text(.computer_title))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.computer.page")
        .sheet(isPresented: $readingCard) {
            MobileSettingsSheet(destination: .identity, identitySource: .computer)
        }
        .confirmationDialog(forgetting.map { L10n.text(.phone_menu_forget, $0.name) } ?? "",
                            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            titleVisibility: .visible) {
            Button(L10n.text(.computer_forget), role: .destructive) {
                if let computer = forgetting { signer.forget(computer) }
                forgetting = nil
            }
            Button(L10n.text(.ui_cancel), role: .cancel) { forgetting = nil }
        }
    }

    // MARK: Status

    private struct Status {
        let symbol: String, tint: Color, title: String, detail: String
        var opensSettings = false
    }

    private var current: Status {
        if signer.computers.isEmpty {
            return Status(symbol: "laptopcomputer.and.iphone", tint: Theme.brand,
                          title: L10n.text(.computer_intro_title), detail: L10n.text(.computer_intro_body))
        }
        if signer.advertisingFailed {
            return Status(symbol: "antenna.radiowaves.left.and.right.slash", tint: Theme.warning,
                          title: L10n.text(.phone_pair_failed), detail: L10n.text(.phone_bluetooth_advertising_failed))
        }
        switch signer.availability {
        case .unsupported:
            return Status(symbol: "antenna.radiowaves.left.and.right.slash", tint: Theme.warning,
                          title: L10n.text(.phone_pair_failed), detail: L10n.text(.phone_bluetooth_unsupported))
        case .poweredOff:
            return Status(symbol: "antenna.radiowaves.left.and.right.slash", tint: Theme.warning,
                          title: L10n.text(.phone_bluetooth_off), detail: L10n.text(.computer_bluetooth_hint))
        case .unauthorized:
            return Status(symbol: "antenna.radiowaves.left.and.right.slash", tint: Theme.warning,
                          title: L10n.text(.phone_bluetooth_denied), detail: L10n.text(.computer_bluetooth_denied_hint),
                          opensSettings: true)
        default:
            if let computer = signer.connected {
                return Status(symbol: "checkmark.circle.fill", tint: Theme.success,
                              title: L10n.text(.computer_status_connected, computer.name),
                              detail: L10n.text(.computer_status_ready_hint))
            }
            return Status(symbol: "laptopcomputer.and.iphone", tint: Theme.brand,
                          title: L10n.text(.computer_status_ready), detail: L10n.text(.computer_status_ready_hint))
        }
    }

    private var status: some View {
        let status = current
        return VStack(spacing: 12) {
            Image(systemName: status.symbol)
                .font(.system(size: 34, weight: .medium)).foregroundStyle(status.tint)
                .frame(width: 84, height: 84).background(status.tint.opacity(0.10), in: Circle())
                .accessibilityHidden(true)
            Text(status.title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(status.detail).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if status.opensSettings {
                Button(L10n.text(.phone_open_settings)) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }.nativeButtonStyle(.automatic).tint(Theme.brand)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("computer.status")
    }

    // MARK: Card and computers

    private var cardRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.signingMethod == .reader, let slot = model.selectedCard, slot.isToken {
                tokenRow(slot)
            } else if let certificate = model.signingCertificate {
                row(icon: "person.crop.circle", caption: L10n.text(.computer_section_card),
                    title: certificate.signingLabel, padded: false)
            } else {
                row(icon: "person.crop.circle.badge.questionmark", caption: L10n.text(.computer_section_card),
                    title: L10n.text(.computer_card_none), padded: false)
                Text(L10n.text(model.signingMethod == .nfc ? .computer_card_none_hint : .ui_insert_the_card))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if model.signingMethod != .reader || model.selectedCard?.isToken != true {
                Button { readingCard = true } label: {
                    Label(L10n.text(.computer_card_read), systemImage: "person.text.rectangle")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .nativeButtonStyle(.prominent).tint(Theme.brand)
                .disabled(!model.canReadCardDetails || model.demoMode)
                .accessibilityIdentifier("computer.readCard")
            }
            ForEach(otherTokens) { slot in
                Divider()
                TokenIdentityHeader(family: Self.family(slot), holder: slot.certificate?.holder ?? L10n.text(.token_choose_certificate),
                                    detail: slot.reader)
                Button {
                    model.selectSigningMethod(.reader)
                    model.selectCard(slot.reader)
                } label: {
                    Label(L10n.text(.computer_token_use), systemImage: "cable.connector").frame(maxWidth: .infinity, minHeight: 32)
                }
                .nativeButtonStyle(.automatic).tint(Theme.brand)
                .disabled(!model.canChangeSigningMethod)
                .accessibilityIdentifier("computer.useToken")
            }
        }.padding(16)
    }

    private static func family(_ slot: CardSlot) -> SavedTokenIdentityStore.Entry.Family { slot.isSafeNet ? .idPrime : .ePass2003 }

    /// Tokens plugged into this phone that are not the chosen signer yet, for example while NFC is selected.
    private var otherTokens: [CardSlot] {
        model.cards.filter { $0.isToken && $0.problemText == nil && !(model.signingMethod == .reader && $0 == model.selectedCard) }
    }

    @ViewBuilder private func tokenRow(_ slot: CardSlot) -> some View {
        Text(L10n.text(.computer_token_section)).font(.caption).foregroundStyle(.secondary)
        TokenIdentityHeader(family: Self.family(slot), holder: slot.certificate?.holder ?? L10n.text(.token_choose_certificate),
                            detail: slot.certificate?.signingExpiry ?? slot.reader)
        if slot.tokenCertificates.count > 1 { TokenCertificateMenu(slot: slot) }
        if slot.certificate != nil {
            Label(signer.connected.map { L10n.text(.computer_token_ready, $0.name) } ?? L10n.text(.computer_token_ready_any),
                  systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.medium)).foregroundStyle(Theme.success)
                .accessibilityIdentifier("computer.tokenReady")
        }
    }

    private func computerRow(_ computer: PhoneSignerPeer) -> some View {
        let live = signer.connected?.key == computer.key
        return HStack(spacing: 8) {
            row(icon: "laptopcomputer", caption: live ? L10n.text(.computer_connected_badge)
                    : L10n.text(.computer_paired_on, computer.pairedAt.formatted(date: .abbreviated, time: .omitted)),
                title: computer.name, captionTint: live ? Theme.success : .secondary, captionBelow: true, padded: false)
            Button(L10n.text(.computer_forget), role: .destructive) { forgetting = computer }
                .buttonStyle(.borderless)
                .disabled(!model.canChangeSigningMethod)
                .accessibilityIdentifier("computer.forget")
        }.padding(16)
    }

    private func row(icon: String, caption: String, title: String, captionTint: Color = .secondary,
                     captionBelow: Bool = false, padded: Bool = true) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.brand).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                if !captionBelow { Text(caption).font(.caption).foregroundStyle(captionTint) }
                Text(title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                if captionBelow { Text(caption).font(.caption).foregroundStyle(captionTint) }
            }
            Spacer(minLength: 4)
        }
        .padding(padded ? 16 : 0)
        .frame(minHeight: padded ? 62 : nil)
        .accessibilityElement(children: .combine)
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.04)))
    }

    // MARK: How to connect

    private var steps: some View {
        VStack(alignment: .leading, spacing: 20) {
            step(1, .computer_step_open)
            step(2, .computer_step_scan)
            step(3, .computer_step_confirm)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private func step(_ number: Int, _ text: L10n.Key) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text("\(number)").font(.headline).foregroundStyle(Theme.brand)
                .frame(width: 32, height: 32).background(Theme.brand.opacity(0.1), in: Circle())
            Text(L10n.text(text)).font(.body).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

/// Opened by the Camera from the computer's code: one question, then the digits from the computer's screen.
struct ComputerPairingSheet: View {
    @Environment(AppModel.self) private var model
    @State private var code = ""
    private var signer: PhoneSignerPhone { model.computerSigner }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 20) { content }
                    .padding(.horizontal, 24).padding(.top, 40).padding(.bottom, 16)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            actions.controlSize(.large)
                .frame(maxWidth: 560).padding(.horizontal, 24).padding(.vertical, 12)
                .frame(maxWidth: .infinity)
        }
        // A wrong code starts over with empty boxes.
        .onChange(of: signer.pairing) { _, _ in code = "" }
        .accessibilityIdentifier("computer.pairing")
    }

    @ViewBuilder private var content: some View {
        switch signer.pairing {
        case .confirm(let offer)?:
            hero("laptopcomputer.and.iphone", Theme.brand)
            texts(L10n.text(.computer_pair_title, offer.computerName), L10n.text(.computer_pair_body))
            note(L10n.text(.computer_pair_warning), symbol: "hand.raised", tint: .secondary)
        case .waiting(let name)?:
            ProgressView().controlSize(.large).frame(height: 84)
            texts(L10n.text(.computer_pair_waiting_title), waitingDetail(name))
        case .code(let name, let attemptsLeft)?:
            hero("laptopcomputer.and.iphone", Theme.brand)
            texts(L10n.text(.computer_pair_code_title, name), L10n.text(.computer_pair_code_body))
            PairingCodeField(code: $code) { signer.submitCode($0) }
            if let attemptsLeft {
                note(L10n.text(.phone_pair_code_wrong, String(attemptsLeft)), symbol: "exclamationmark.circle",
                     tint: Theme.danger)
            }
        case .connected(let name)?:
            hero("checkmark.circle.fill", Theme.success)
            texts(L10n.text(.computer_status_connected, name), L10n.text(.computer_pair_done_body))
        case .failed?, nil:
            hero("qrcode", .secondary)
            texts(L10n.text(.phone_pair_failed), L10n.text(.computer_pair_failed_body))
        }
    }

    /// While waiting, a Bluetooth problem is the one thing the owner can fix here.
    private func waitingDetail(_ name: String) -> String {
        if signer.advertisingFailed { return L10n.text(.phone_bluetooth_advertising_failed) }
        switch signer.availability {
        case .unsupported: return L10n.text(.phone_bluetooth_unsupported)
        case .poweredOff: return L10n.text(.phone_bluetooth_off) + ". " + L10n.text(.computer_bluetooth_hint)
        case .unauthorized: return L10n.text(.phone_bluetooth_denied) + ". " + L10n.text(.computer_bluetooth_denied_hint)
        default: return L10n.text(.computer_pair_waiting_body, name)
        }
    }

    @ViewBuilder private var actions: some View {
        switch signer.pairing {
        case .confirm?:
            HStack(spacing: 12) {
                Button(role: .cancel) { signer.endPairing() } label: {
                    Text(L10n.text(.computer_pair_not_now)).frame(maxWidth: .infinity, minHeight: 32)
                }
                .nativeButtonStyle(.automatic)
                .accessibilityIdentifier("computer.pairing.decline")
                Button { signer.acceptPairing() } label: {
                    Text(L10n.text(.phone_pair_connect)).frame(maxWidth: .infinity, minHeight: 32)
                }
                .nativeButtonStyle(.prominent).tint(Theme.brand)
                .accessibilityIdentifier("computer.pairing.connect")
            }
        case .waiting?, .code?:
            Button(role: .cancel) { signer.endPairing() } label: {
                Text(L10n.text(.ui_cancel)).frame(maxWidth: .infinity, minHeight: 32)
            }
            .nativeButtonStyle(.automatic)
            .accessibilityIdentifier("computer.pairing.cancel")
        case .connected?, .failed?, nil:
            Button { signer.endPairing() } label: {
                Text(L10n.text(.ui_done)).frame(maxWidth: .infinity, minHeight: 32)
            }
            .nativeButtonStyle(.prominent).tint(Theme.brand)
            .accessibilityIdentifier("computer.pairing.done")
        }
    }

    private func hero(_ symbol: String, _ tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 34, weight: .medium)).foregroundStyle(tint)
            .frame(width: 84, height: 84).background(tint.opacity(0.10), in: Circle())
            .accessibilityHidden(true)
    }

    private func texts(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(detail).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One quiet line of advice or a problem; it wraps instead of being cut off.
    private func note(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Six boxes for the code on the computer's screen. The number pad opens at once and the code is sent
/// when the last digit is in: nothing to confirm.
private struct PairingCodeField: View {
    @Binding var code: String
    let onComplete: (String) -> Void
    @FocusState private var focused: Bool
    private let length = PhoneSigner.pairingCodeLength

    var body: some View {
        ZStack {
            // The real field: it owns the keyboard and VoiceOver; the boxes draw what it holds.
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .focused($focused)
                .foregroundStyle(.clear).tint(.clear)
                .accessibilityLabel(L10n.text(.phone_pair_qr_label))
                .accessibilityIdentifier("computer.pairing.code")
            HStack(spacing: 8) {
                ForEach(0..<length, id: \.self) { index in
                    if index == length / 2 { Spacer().frame(width: 4) }
                    box(index)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { focused = true }
        .onChange(of: code) { _, value in
            let digits = String(value.unicodeScalars.filter { ("0"..."9").contains($0) }.prefix(length).map(Character.init))
            guard digits == value else { return code = digits }
            if digits.count == length { onComplete(digits) }
        }
    }

    private func box(_ index: Int) -> some View {
        let digits = Array(code)
        let current = focused && index == digits.count
        return Text(index < digits.count ? String(digits[index]) : " ")
            .font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit()
            .frame(minWidth: 30, maxWidth: 48, minHeight: 58)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(current ? Theme.brand : Color.primary.opacity(0.10), lineWidth: current ? 2 : 1))
    }
}

/// No signing action or PIN belongs to this request. Each choice refers to one locked
/// copy by the same short reference shown in Settings › Cards.
struct ComputerPreviewRequestView: View {
    let request: MobileIdentityShare
    let signer: PhoneSignerPhone
    @State private var selected: String?

    private var account: String? { request.accounts.count == 1 ? request.accounts.first : selected }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 32, weight: .medium)).foregroundStyle(Theme.brand)
                        .frame(width: 72, height: 72).background(Theme.brand.opacity(0.10), in: Circle())
                        .accessibilityHidden(true)
                    Text(L10n.text(.computer_preview_title)).font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.text(.computer_preview_body, request.computer))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("computer.preview.recipient")
                    if request.accounts.count > 1 { choices }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
                .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 12) {
                Button {
                    guard let account else { return }
                    signer.answerPreview(request.id, account: account)
                } label: {
                    if signer.unlockingPreview {
                        ProgressView().accessibilityLabel(L10n.text(.identity_preview_progress)).frame(maxWidth: .infinity, minHeight: 32)
                    } else {
                        Label(L10n.text(.computer_preview_share), systemImage: MobileIdentityDisclosure.Action.unlock.symbol)
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                }
                .nativeButtonStyle(.prominent).tint(Theme.brand)
                .disabled(account == nil || signer.unlockingPreview)
                .accessibilityIdentifier("computer.preview.share")
                Button(role: .cancel) {
                    signer.answerPreview(request.id, account: nil)
                } label: {
                    Text(L10n.text(signer.unlockingPreview ? .ui_cancel : .ui_refuse)).frame(maxWidth: .infinity, minHeight: 32)
                }
                .nativeButtonStyle(.automatic)
                .accessibilityIdentifier("computer.preview.decline")
            }
            .multilineTextAlignment(.center)
            .controlSize(.large)
            .frame(maxWidth: 520).padding(.horizontal, 24).padding(.vertical, 12)
        }
        .accessibilityIdentifier("computer.preview")
        .onDisappear {
            if signer.previewRequest?.id == request.id { signer.cancelPreview() }
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text(.nfc_choose_card)).font(.headline)
            ForEach(Array(request.accounts.enumerated()), id: \.element) { index, account in
                if index > 0 { Divider() }
                Button { selected = account } label: {
                    HStack {
                        Image(systemName: selected == account ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(Theme.brand).accessibilityHidden(true)
                        Text(L10n.text(.mobile_identity_card, String(account.suffix(6)).uppercased()))
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected == account ? .isSelected : [])
                .accessibilityIdentifier("computer.preview.card.\(index)")
            }
        }
        .padding(16).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
        .disabled(signer.unlockingPreview)
    }
}

/// A paired computer asks for a signature. Same shape as the browser consent sheet: who asks, what is
/// signed, with which card, and two answers.
struct ComputerRequestView: View {
    let request: AppModel.ComputerSignRequest
    let contactless: Bool
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: "laptopcomputer").font(.system(size: 26)).foregroundStyle(Theme.brand)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(request.computer).font(.title3.weight(.semibold))
                    Text(L10n.text(.ui_requests_a_signature)).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            CardSurface(padding: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(request.documents.enumerated()), id: \.offset) { _, name in
                                Label(name, systemImage: "doc.richtext").lineLimit(2).truncationMode(.middle)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: min(132, CGFloat(request.documents.count) * 34))
                    .scrollIndicators(.visible)
                    if let origin = request.origin {
                        Label(origin, systemImage: "globe").foregroundStyle(.secondary)
                    }
                    Label(L10n.text(.ui_value_mdqsign, request.holder), systemImage: "person.text.rectangle")
                }
                .font(.subheadline)
            }
            if contactless {
                Label(L10n.text(.computer_request_hint_nfc), systemImage: "wave.3.right")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack {
                Button(L10n.text(.ui_refuse), role: .cancel) { onAnswer(false) }
                    .nativeButtonStyle(.automatic)
                    .accessibilityIdentifier("computer.refuse")
                Spacer()
                Button { onAnswer(true) } label: {
                    Label(L10n.text(.ui_sign), systemImage: request.hasStoredPIN ? "faceid" : "lock")
                        .frame(minWidth: 96, minHeight: 32)
                }
                .nativeButtonStyle(.prominent).tint(Theme.brand)
                .accessibilityIdentifier("computer.sign")
            }
            .controlSize(.large)
        }
        .padding(Theme.Space.xl)
        .accessibilityIdentifier("computer.request")
    }
}


/// This approval is independent of document signing and never asks for a signing PIN.
struct ComputerCEIImagesView: View {
    @Environment(AppModel.self) private var model
    let request: PhoneSignerPhone.ImageRequest
    @State private var can = ""
    @State private var busy = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(request.computer, systemImage: "desktopcomputer").font(.headline)
                    Text(L10n.text(.ro_phone_share))
                }
                RomanianCANEntry(can: $can)
                if failed { Text(L10n.text(.ro_operation_failed)).foregroundStyle(.red) }
                Button { busy = true } label: {
                    Text(L10n.text(.computer_preview_share)).frame(maxWidth: .infinity)
                }
                .disabled(!RomanianCEIProfile.acceptsCAN(can) || !model.canReadRomanianImages(forPhone: true) || busy)
            }
            .navigationTitle(L10n.text(.ro_images_title))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.ui_cancel)) { model.computerSigner.answerImages(request, payload: nil) }
                }
            }
        }
        .privacySensitive()
        .task { can = model.accessNumbers.number(for: request.certificate) ?? "" }
        .task(id: busy) {
            guard busy else { return }
            do {
                let images = try await model.readRomanianImages(can: can, forPhone: true)
                try Task.checkCancellation()
                guard images.certificate.der == request.certificate else { throw RomanianCEIError.identityMismatch }
                model.computerSigner.answerImages(request, payload: images.phonePayload)
            } catch {
                failed = true
                busy = false
            }
        }
    }
}
