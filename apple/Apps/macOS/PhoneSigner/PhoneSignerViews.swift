import SwiftUI
import CoreImage.CIFilterBuiltins
import MoldSignKit

extension AppModel.SigningSource {
    var title: String { L10n.text(self == .phone ? .phone_source_phone : .phone_source_reader) }
    var symbol: String { self == .phone ? "iphone" : "creditcard" }
}

extension AppModel {
    func phoneDetailsAction(for card: PhoneIdentityPreview.Card) -> CardDetailsAction? {
        guard livePhoneCard == card else { return nil }
        if card.certificate.country == .romania {
            let der = card.certificate.der
            if romanianImages?.certificate.der == der { return .view }
            if hasRomanianCopy(.details, der) || hasRomanianCopy(.signature, der) { return .unlock }
        } else {
            if phoneSigner.preview.document != nil { return .view }
            if hasStoredIdentityPreview(certID: card.certificate.sha1Hex) { return .unlock }
        }
        return card.supportsImport ? .importPhone : nil
    }
}

/// "Card reader / Phone" in the toolbar of the screens that show the card (Sign, Card) and in the popover's
/// header: where the card is, chosen like a view mode. The content below it is then only the card.
struct SigningSourcePicker: View {
    @Environment(AppModel.self) private var model
    var identityOnly = false
    var onSelect: ((AppModel.SigningSource) -> Void)?

    var body: some View {
        Picker(L10n.text(.phone_source_label), selection: Binding(get: { model.signingSource }, set: { source in
            guard model.signingSource != source else { return }
            model.selectSigningSource(source)
            if model.signingSource == source { onSelect?(source) }
        })) {
            ForEach(AppModel.SigningSource.allCases, id: \.self) { source in
                Text(identityOnly && source == .reader ? L10n.text(.mobile_identity_reader) : source.title).tag(source)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .disabled(!model.canChangeSigningMethod)
        .help(L10n.text(.phone_source_label))
        .accessibilityIdentifier("signing.source")
    }
}

/// The same choice where the switch has no room (the sidebar, the Browser toolbar): a pull-down that always
/// names the source in use, so no screen leaves it to memory which card will sign (PS-13).
struct SigningSourceMenu: View {
    var sidebar = false
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Picker(L10n.text(.phone_source_label), selection: Binding(get: { model.signingSource },
                                                                       set: { model.selectSigningSource($0) })) {
                ForEach(AppModel.SigningSource.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            if sidebar, !model.cardIsOnPhone {
                if let card = model.selectedCard {
                    Label(card.isToken ? USBTokenContent(slot: card).title : L10n.text(.mobile_identity_reader),
                          systemImage: card.isToken ? "key.horizontal" : "creditcard")
                } else {
                    Label(L10n.text(.sidebar_source_usb), systemImage: "cable.connector")
                }
            } else {
                Label(model.signingSource.title, systemImage: model.signingSource.symbol)
            }
        }
        .disabled(!model.canChangeSigningMethod)
        .help(L10n.text(.phone_source_label))
        .accessibilityLabel("\(L10n.text(.phone_source_label)): \(model.signingSource.title)")
    }
}

/// The foot of the sidebar, under every section: where the card is, then what it is doing.
struct SidebarCardStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ready = model.light == .ready && !model.cardIsOnPhone
        let holder = ready ? model.certificate?.holder : nil
        let count = model.cards.lazy.filter { $0.certificate != nil }.count
        VStack(alignment: .leading, spacing: 7) {
            Divider().padding(.bottom, 3)
            if model.offersSigningSource {
                SigningSourceMenu(sidebar: true)
                    .labelStyle(.titleAndIcon)
                    .menuStyle(.borderlessButton)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("sidebar.source")
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    StatusLightView(light: model.light)
                    Text(ready ? L10n.text(.sidebar_ready) : model.lightLabel)
                        .font(.callout.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    if ready && count > 1 {
                        Spacer(minLength: 0)
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack")
                            Text(verbatim: String(count))
                        }
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .fixedSize()
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(L10n.text(.sidebar_connected_count, count))
                            .help(L10n.text(.sidebar_connected_count, count))
                    }
                }
                if let holder, !holder.isEmpty {
                    Text(verbatim: holder)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 16)
                        .help(holder)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("sidebar.signerStatus")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}

/// The card area of the Sign screen when the card is with a phone: the card it signs with and one line
/// that always says what to do next. No PIN field: the PIN is typed on the phone.
struct PhoneSignerPanel: View {
    enum Placement { case main, settings, addCard }
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmsForget = false
    private struct DetailsRequest: Identifiable {
        let card: PhoneIdentityPreview.Card
        let action: CardDetailsAction
        var id: UUID { card.id }
    }
    @State private var detailsFor: DetailsRequest?
    @Environment(\.controlActiveState) private var controlState
    private var phone: PhoneSignerComputer { model.phoneSigner }
    var cardWidth: CGFloat = 392
    var placement: Placement = .main
    /// Set where a connection code has no room (the menu-bar popover): "Connect a phone…" goes there instead,
    /// and the panel only shows the card and its status.
    var connectElsewhere: (() -> Void)?
    private var cardHeight: CGFloat { cardWidth / IDCardFace.ratio }

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            if let device = phone.phone {
                card(device)
                statusLine(device)
            } else {
                introduction
            }
        }
        .frame(maxWidth: cardWidth)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: phone.connection)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: phone.stage)
        .sheet(isPresented: Binding(get: { ownsPairing && phone.pairing != nil },
                                    set: { if !$0 && ownsPairing && phone.pairing != nil { phone.endPairing() } })) {
            PhonePairingSheet().environment(model).appPreferences()
        }
        .sheet(item: $detailsFor) { request in
            let slot = CardSlot(reader: phone.phone?.name ?? "", generation: 0, certificate: request.card.certificate)
            Group {
                if request.card.certificate.country == .romania {
                    RomanianImagesSheet(automaticUnlock: request.action == .unlock)
                        .onChange(of: model.livePhoneCard, initial: true) { _, live in
                            if live != request.card { detailsFor = nil }
                        }
                }
                else { IdentityDocumentSheet(card: slot, phoneCard: request.card, phoneAction: request.action) }
            }.environment(model).appPreferences()
        }
        .onChange(of: automaticUnlock, initial: true) { _, candidate in
            // Only a visible, idle main window may offer a local unlock. The
            // popover, signing and reconnecting with a cached name never ask.
            guard let candidate else { return }
            Task { @MainActor in
                guard automaticUnlock == candidate else { return }
                try? await model.openPhoneDetails(candidate, from: .keychain)
            }
        }
        .accessibilityIdentifier("signing.phone")
    }

    // MARK: Not connected yet

    private var ownsPairing: Bool {
        connectElsewhere == nil && phone.pairingInSettings == (placement != .main)
    }

    private var introduction: some View {
        let compact = placement == .addCard
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        return VStack(spacing: compact ? Theme.Space.s : Theme.Space.m) {
            Image(systemName: "iphone.radiowaves.left.and.right")
                .font(.system(size: compact ? 26 : 32)).foregroundStyle(Theme.brand).accessibilityHidden(true)
            Text(L10n.text(compact ? .card_phone_title : .phone_intro_title))
                .font(.headline).multilineTextAlignment(.center)
            Text(L10n.text(compact ? .card_phone_intro : .phone_intro_body))
                .font(compact ? .caption : .callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(L10n.text(.phone_connect_action)) {
                if let connectElsewhere { connectElsewhere() } else { phone.beginPairing(inSettings: placement != .main) }
            }
                .nativeButtonStyle(.prominent)
                .disabled(!model.canChangeSigningMethod)
                .controlSize(compact ? .regular : .large)
                .padding(.top, Theme.Space.xs)
                .accessibilityIdentifier("phone.connect")
        }
        .padding(compact ? Theme.Space.m : Theme.Space.xl)
        .frame(maxWidth: .infinity, minHeight: cardHeight)
        .background(Theme.brandSoft.opacity(0.55), in: shape)
        .overlay(shape.strokeBorder(Theme.brand.opacity(0.18)))
    }

    // MARK: Connected phone

    private var automaticUnlock: PhoneIdentityPreview.Card? {
        guard placement == .main, connectElsewhere == nil, controlState == .key, detailsFor == nil,
              model.signItems.isEmpty, phone.preview.shouldAutoUnlock,
              let selected = model.livePhoneCard, model.canOpenPhoneDetails(selected),
              model.hasStoredIdentityPreview(certID: selected.certificate.sha1Hex) else { return nil }
        return selected
    }

    private func disclosure(_ card: PhoneIdentityPreview.Card?) -> CardDetailsAction? {
        guard placement != .addCard, connectElsewhere == nil, let card else { return nil }
        return model.phoneDetailsAction(for: card)
    }

    @ViewBuilder private func card(_ device: PhoneSignerPeer) -> some View {
        if let hint {
            EmptyCardFace(content: hint) {
                PhoneBluetoothIssue(phone.connection)?.openSettings()
            }
                .frame(maxWidth: .infinity, minHeight: cardHeight)
                .fixedSize(horizontal: false, vertical: true)
        } else if let certificate = phone.certificate, let family = phone.tokenFamily {
            USBTokenFace(token: .init(certificate: certificate, family: family, reader: device.name, count: 1,
                                      busy: phone.stage == .signing, away: phone.connection != .connected), width: cardWidth)
                .opacity(phone.connection == .connected ? 1 : 0.5)
        } else if let certificate = phone.certificate {
            let slot = CardSlot(reader: device.name, generation: 0, certificate: certificate)
            let selected = model.livePhoneCard
            let document = selected.flatMap { card -> IdentityDocument? in
                guard placement != .addCard else { return nil }
                if card.certificate.country == .romania {
                    guard model.romanianImages?.certificate.der == card.certificate.der else { return nil }
                    return model.romanianImages?.document
                }
                return phone.preview.document
            }
            let action = disclosure(selected)
            let content = IdentityCardContent(card: slot, documentExpiry: document?.expiryDate)
            IDCardFace(card: content, busy: phone.stage == .signing,
                       disclosureWidth: action == nil ? 0 : CardDetailsLabel.width(for: cardWidth),
                       portrait: IdentityDisplayPrivacy.shared.isActive ? document?.portrait : nil)
                .frame(width: cardWidth, height: cardHeight)
                .opacity(phone.connection == .connected ? 1 : 0.5)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(content.accessibilityLabel)
                .overlay(alignment: .bottomTrailing) {
                    if let action, let selected {
                        Button { detailsFor = DetailsRequest(card: selected, action: action) } label: {
                            CardDetailsLabel(action: action, cardWidth: cardWidth)
                        }
                        .buttonStyle(.plain)
                        .disabled(!model.canOpenPhoneDetails(selected))
                        .accessibilityLabel(L10n.text(action.title))
                        .accessibilityHint(L10n.text(action.hint))
                        .accessibilityIdentifier("phone.identity")
                        .help(L10n.text(action.hint))
                        .padding(.trailing, cardWidth * 0.045)
                        .padding(.bottom, max(0, cardHeight * 0.132 - 17))
                    }
                }
        }
    }

    /// What replaces the card when there is nothing to show on it.
    private var hint: EmptyCardContent? {
        let name = phone.phone?.name ?? ""
        if let issue = PhoneBluetoothIssue(phone.connection) {
            return EmptyCardContent(title: L10n.text(issue.title), subtitle: L10n.text(issue.hint),
                                    symbol: "antenna.radiowaves.left.and.right.slash", isError: false, isReading: false,
                                    actionTitle: issue.settings == nil ? nil : L10n.text(.phone_open_settings))
        }
        switch phone.connection {
        case .connected where phone.certificate == nil:
            return EmptyCardContent(title: L10n.text(.phone_status_no_card), subtitle: L10n.text(.phone_status_no_card_hint),
                                    symbol: "creditcard", isError: false, isReading: false, actionTitle: nil)
        case .searching where phone.certificate == nil, .off where phone.certificate == nil:
            return EmptyCardContent(title: L10n.text(.phone_status_searching, name),
                                    subtitle: L10n.text(.phone_status_searching_hint),
                                    symbol: "iphone.radiowaves.left.and.right", isError: false, isReading: true,
                                    actionTitle: nil)
        default:
            return nil
        }
    }

    private func statusLine(_ device: PhoneSignerPeer) -> some View {
        HStack(spacing: Theme.Space.s) {
            if let stage = phone.stage {
                ProgressView().controlSize(.small)
                Text(Self.text(stage, token: phone.tokenFamily)).font(.callout.weight(.semibold))
            } else if phone.connection == .connected {
                Circle().fill(Theme.success).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(L10n.text(.phone_status_connected, device.name)).font(.callout).foregroundStyle(.secondary)
            } else if phone.connection == .searching {
                ProgressView().controlSize(.small)
                Text(L10n.text(.phone_status_searching, device.name)).font(.callout).foregroundStyle(.secondary)
            } else {
                Circle().fill(Theme.warning).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(device.name).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: Theme.Space.s)
            if connectElsewhere == nil {
                Menu {
                    Button(L10n.text(.phone_menu_another)) { phone.beginPairing(inSettings: placement != .main) }
                    Button(L10n.text(.phone_menu_forget, device.name), role: .destructive) { confirmsForget = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!model.canChangeSigningMethod)
                .accessibilityLabel(L10n.text(.phone_options))
                .accessibilityIdentifier("phone.options")
            }
        }
        .lineLimit(2)
        .frame(minHeight: 28)
        .accessibilityElement(children: .contain)
        .confirmationDialog(L10n.text(.phone_menu_forget, device.name), isPresented: $confirmsForget) {
            Button(L10n.text(.phone_menu_forget, device.name), role: .destructive) { phone.forget(device) }
            Button(L10n.text(.ui_cancel), role: .cancel) {}
        }
    }

    /// A token stays plugged in: there is no card to hold to the phone.
    static func text(_ stage: PhoneSignerStage, token: TokenFamily?) -> String {
        switch stage {
        case .waitingForCard where token != nil, .signing where token != nil: return L10n.text(.phone_stage_token)
        case .waitingForApproval: return L10n.text(.phone_stage_approval)
        case .waitingForCard: return L10n.text(.phone_stage_card)
        case .signing: return L10n.text(.phone_stage_signing)
        }
    }
}

/// Bluetooth may be unavailable on the first pairing, before there is a saved phone.
/// Share the explanation and destination with the previously paired phone's card.
struct PhoneBluetoothIssue {
    let title: L10n.Key
    let hint: L10n.Key
    let settings: URL?

    init?(_ connection: PhoneSignerComputer.Connection) {
        switch connection {
        case .bluetoothOff:
            title = .phone_bluetooth_off
            hint = .phone_bluetooth_off_hint
            settings = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")
        case .bluetoothDenied:
            title = .phone_bluetooth_denied
            hint = .phone_bluetooth_denied_hint
            settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
        case .unsupported:
            title = .phone_bluetooth_unsupported
            hint = .phone_bluetooth_off_hint
            settings = nil
        case .off, .searching, .connected:
            return nil
        }
    }

    @MainActor func openSettings() {
        guard let url = settings else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Show the QR code only when the phone can reach this Mac. A change in System
/// Settings updates the existing sheet without creating another pairing request.
struct PhonePairingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var phone: PhoneSignerComputer { model.phoneSigner }

    var body: some View {
        VStack(spacing: Theme.Space.xl) {
            switch phone.pairing?.stage {
            case .waiting?:
                if let issue = PhoneBluetoothIssue(phone.connection) {
                    PhonePairingUnavailable(issue: issue)
                } else {
                    scan
                }
            case .code(let name, let code, let attemptsLeft)?: typeCode(name, code, attemptsLeft)
            case .connected(let name)?: connected(name)
            case .expired?: problem(.phone_pair_expired)
            case .failed?, nil: problem(.phone_pair_failed)
            }
        }
        .padding(Theme.Space.xl)
        .frame(width: 540)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: phone.pairing?.stage)
        .task(id: phone.pairing?.stage) {
            // Success needs no button: show it, then get out of the way.
            guard case .connected? = phone.pairing?.stage else { return }
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { phone.endPairing() }
        }
        .accessibilityIdentifier("phone.pairing")
    }

    @ViewBuilder private var scan: some View {
        HStack(alignment: .center, spacing: Theme.Space.xl) {
            QRCode(text: phone.pairing?.url?.absoluteString ?? "")
                .frame(width: 188, height: 188)
                .padding(Theme.Space.m)
                .background(.white, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(.black.opacity(0.08)))
                .accessibilityLabel(L10n.text(.phone_pair_qr_label))
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                Text(L10n.text(.phone_pair_title)).font(.title2.bold())
                step(1, .phone_pair_step_camera)
                step(2, .phone_pair_step_scan)
                step(3, .phone_pair_step_confirm)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        Divider()
        HStack(spacing: Theme.Space.s) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text(.phone_pair_waiting))
                Text(L10n.text(.phone_pair_privacy)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(L10n.text(.ui_cancel), role: .cancel) { phone.endPairing() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("phone.pairing.cancel")
        }
    }

    /// The phone scanned the code. Its owner now types these digits there; nothing to click here.
    @ViewBuilder private func typeCode(_ name: String, _ code: String, _ attemptsLeft: Int?) -> some View {
        Image(systemName: "iphone").font(.system(size: 40)).foregroundStyle(Theme.brand).accessibilityHidden(true)
        VStack(spacing: Theme.Space.m) {
            Text(L10n.text(.phone_pair_code_title, name)).font(.title2.bold()).multilineTextAlignment(.center)
            Text(Self.grouped(code))
                .font(.system(size: 46, weight: .semibold, design: .rounded)).monospacedDigit()
                .padding(.horizontal, Theme.Space.xl).padding(.vertical, Theme.Space.m)
                .background(Theme.brandSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .accessibilityLabel(code.map(String.init).joined(separator: " "))
                .accessibilityIdentifier("phone.pairing.code")
            if let attemptsLeft {
                Label(L10n.text(.phone_pair_code_wrong, String(attemptsLeft)), systemImage: "exclamationmark.circle")
                    .foregroundStyle(Theme.danger)
            } else {
                Text(L10n.text(.phone_pair_code_body)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack {
            ProgressView().controlSize(.small)
            Text(L10n.text(.phone_pair_waiting)).foregroundStyle(.secondary)
            Spacer()
            Button(L10n.text(.ui_cancel), role: .cancel) { phone.endPairing() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("phone.pairing.cancel")
        }
    }

    /// "482 913": two groups read and type more easily than six digits in a row.
    private static func grouped(_ code: String) -> String {
        let half = code.count / 2
        return String(code.prefix(half)) + "\u{2009}\u{2009}" + String(code.dropFirst(half))
    }

    @ViewBuilder private func connected(_ name: String) -> some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(Theme.success)
            .accessibilityHidden(true)
        Text(L10n.text(.phone_status_connected, name)).font(.title2.bold()).multilineTextAlignment(.center)
    }

    @ViewBuilder private func problem(_ title: L10n.Key) -> some View {
        Image(systemName: "qrcode").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
        Text(L10n.text(title)).font(.title3.weight(.semibold))
        HStack {
            Button(L10n.text(.ui_cancel), role: .cancel) { phone.endPairing() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button(L10n.text(.phone_pair_new_code)) { phone.beginPairing(inSettings: phone.pairingInSettings) }
                .nativeButtonStyle(.prominent)
                .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
    }

    private func step(_ number: Int, _ text: L10n.Key) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Text("\(number)").font(.callout.weight(.semibold)).foregroundStyle(Theme.brand)
                .frame(width: 24, height: 24).background(Theme.brandSoft, in: Circle())
            Text(L10n.text(text)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct PhonePairingUnavailable: View {
    @Environment(AppModel.self) private var model
    let issue: PhoneBluetoothIssue

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(L10n.text(issue.title)).font(.title2.bold())
            Text(L10n.text(issue.hint)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("phone.pairing.bluetooth")
        HStack {
            Button(L10n.text(.ui_cancel), role: .cancel) { model.phoneSigner.endPairing() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("phone.pairing.cancel")
            Spacer()
            if issue.settings != nil {
                Button(L10n.text(.phone_open_settings)) { issue.openSettings() }
                    .nativeButtonStyle(.prominent)
                    .accessibilityIdentifier("phone.pairing.settings")
            } else {
                Button(L10n.text(.card_switch_reader)) {
                    model.phoneSigner.endPairing()
                    model.selectSigningSource(.reader)
                }
                .nativeButtonStyle(.prominent)
                .accessibilityIdentifier("phone.pairing.reader")
            }
        }
        .controlSize(.large)
    }
}

/// The pairing link as a code the phone's Camera reads. Always dark on white, whatever the appearance.
private struct QRCode: View {
    let text: String

    var body: some View {
        if let image = Self.image(text) {
            Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
        } else {
            Color.clear
        }
    }

    private static func image(_ text: String) -> CGImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// Settings: the connected phone, and the way to disconnect it for good.
struct PhoneSignerSettingsRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let device = model.phoneSigner.phone {
            LabeledContent(L10n.text(.phone_settings_title)) {
                HStack(spacing: Theme.Space.s) {
                    Text(device.name).foregroundStyle(.secondary)
                    Button(L10n.text(.computer_forget)) { model.phoneSigner.forget(device) }
                        .disabled(!model.canChangeSigningMethod)
                        .accessibilityIdentifier("settings.phone.forget")
                }
            }
        }
    }
}
