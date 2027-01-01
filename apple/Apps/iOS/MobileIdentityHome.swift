import SwiftUI
import LocalAuthentication
import MoldSignKit

/// The empty workspace can show a saved copy. Document review, signing, the browser
/// and computer requests don't mount this view and never ask for document access.
struct MobileIdentityHome: View {
    @Environment(AppModel.self) private var model
    @Environment(MobileIdentityPreview.self) private var preview
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Only the already displayed face survives for the switcher. The full unlocked
    /// document is still cleared by the scene when it goes into the background.
    private struct NFCFace: Equatable {
        let content: IdentityCardContent
        let portrait: Data
    }

    @State private var switcherFace: NFCFace?
    @State private var actionWidth: CGFloat?
    @State private var demoSample: MobileDemoCard?
    /// The sheet and what it opens travel together: a separate flag could present it with the previous source.
    private struct Details: Identifiable {
        let id = UUID()
        let source: MobileIdentitySource
    }
    @State private var details: Details?
    @State private var showingCEI = false
    private var showingDetails: Bool { details != nil }
    @State private var visible = false
    @State private var protected = UIApplication.shared.isProtectedDataAvailable
    let nfc: Bool
    let idle: Bool

    /// A saved NFC copy never makes an empty or still-reading slot available.
    private var readerCard: CardSlot? {
        guard !nfc, !model.waitingForHomeCard, case .ready = model.status, let card = model.selectedCard,
              card.certificate?.isUSBToken == false, card.problemText == nil, model.cards.contains(card) else { return nil }
        return card
    }

    private var canOfferDetails: Bool {
        (nfc || readerCard != nil) && visible && protected && idle && !model.demoMode &&
        model.signItems.isEmpty && model.lastSigned.isEmpty && model.canChangeSigningMethod &&
        model.pinRequest == nil && model.computerSigner.pairing == nil
    }
    // Presenting the sheet pauses automatic unlock and repeat taps without dimming the badge.
    private var eligible: Bool { canOfferDetails && !showingDetails }
    private var certificate: SigningService.CertificateSummary? {
        nfc ? model.documentNFCCertificate : readerCard?.certificate
    }
    private var anotherCard: Bool { nfc && model.documentUsesAnotherCard }
    /// What the saved page in front may show without its card: only the document linked to exactly that certificate.
    private var savedDocument: MobileIdentityVault.Copy? {
        guard visible, protected, phase == .active, !model.demoMode, !nfc,
              case .saved(let cert) = model.homeReaderPage, let account = linkedAccount(cert),
              let copy = preview.cachedCopy(account: account),
              copy.certificateDER == nil || copy.certificateDER == cert.der,
              let holder = cert.subjectSerialNumber, copy.document.personalNumber == holder else { return nil }
        return copy
    }
    private func linkedAccount(_ certificate: SigningService.CertificateSummary) -> String? {
        preview.accounts.first { preview.index.confirmsLink(account: $0, certificate: certificate.der) }
    }
    private var unlocked: MobileIdentityVault.Copy? {
        guard visible, protected, phase == .active, !model.demoMode, !anotherCard,
              nfc || readerCard != nil else { return nil }
        return preview.matching(requiresHolder: !nfc || certificate != nil,
                                holder: certificate?.subjectSerialNumber, certificate: certificate?.der)
    }

    var body: some View {
        let result = unlocked
        let sample = MobileDemoCard(certificate, model: model)
        let document = result?.document ?? sample?.document
        let liveFace = nfc ? document.map {
            NFCFace(content: .mobile($0, saved: true, sample: sample != nil), portrait: $0.portrait)
        } : nil
        let face = phase == .active ? liveFace : (nfc && eligible ? switcherFace : nil)
        let action = sample.map { item in
            MobileIdentityDisclosure(action: .view, enabled: idle && model.canChangeSigningMethod,
                                     width: $actionWidth) { demoSample = item }
        } ?? disclosure(viewing: face != nil || result != nil)
        ZStack(alignment: .top) {
            if nfc {
                nfcWallet(face: face, sample: sample, details: action)
            }
            // Keep the height stable when toggling methods. A hidden reader
            // can't offer an action or affect the NFC selection.
            CardSelector(size: sizeClass == .compact ? .phone : .large, home: true,
                         homeDocument: nfc ? nil : (savedDocument?.document ?? document),
                         homeDetails: nfc ? nil : (savedDetails ?? action))
                .opacity(nfc ? 0 : 1)
                .allowsHitTesting(!nfc)
                .accessibilityElement(children: .contain)
                .accessibilityHidden(nfc)
                .accessibilityIdentifier("signing.reader.cards")
                // Shown again after being hidden, the same scroll view stays unavailable to accessibility until
                // it scrolls. A new one for each method doesn't.
                .id(nfc)
        }
        // The background clears the index together with the unlocked copies; read it again on return.
        .task(id: phase == .active && !nfc && model.waitingForHomeCard && !model.demoMode ? model.mobileIdentityRevision : nil) {
            if phase == .active && !nfc && model.waitingForHomeCard && !model.demoMode {
                preview.refresh(model.mobileIdentityIndex())
            }
        }
        .sheet(item: $demoSample) { MobileDemoCardSheet(sample: $0) }
        .sheet(item: $details) {
            MobileSettingsSheet(destination: .identity, identitySource: $0.source)
        }
        .sheet(isPresented: $showingCEI) { RomanianImagesSheet(item: model.signItems.first, automaticUnlock: true) }
        .onAppear { visible = true }
        .onDisappear { visible = false; switcherFace = nil; preview.cancel() }
        .onChange(of: eligible) { _, ready in if !ready { preview.cancel() } }
        .onChange(of: eligible && nfc ? liveFace : nil, initial: true) { _, face in
            if phase == .active { switcherFace = face }
        }
        .onChange(of: phase) { _, next in
            // Never use the switcher image to skip authentication on return.
            if next == .active { switcherFace = eligible ? liveFace : nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            switcherFace = nil
            protected = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            protected = true
        }
        // Do not cancel a running authentication when its own system sheet makes us inactive.
        .task(id: eligible && phase == .active && !anotherCard ? (certificate?.sha1Hex ?? "any") : nil) {
            guard eligible, phase == .active, !anotherCard else { return }
            // Give inbound URLs, the share extension and shortcuts priority on launch.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard eligible, phase == .active, UIApplication.shared.isProtectedDataAvailable else { return }
            if model.identityOffline {
                #if DEBUG && targetEnvironment(simulator)
                if let mode = model.identitySample,
                   ["home", "home-reader-other", "home-reader-saved", "home-no-reader", "home-empty-reader"].contains(mode),
                   let sample = try? MobileIdentitySample.copy(0) {
                    preview.check(saved: [sample.account]) { _ in sample }
                } else if model.identitySample == "home-locked", let sample = try? MobileIdentitySample.copy(0) {
                    preview.check(saved: [sample.account]) { _ in nil }
                } else if model.identitySample == "home-multiple" {
                    preview.refresh((0...1).compactMap { try? MobileIdentitySample.copy($0).account })
                } else {
                    preview.refresh([])
                }
                #endif
                return
            }
            // A swipe only selects an identity. Don't start authentication for it.
            if nfc && model.hasHomeNFCChoice {
                preview.refresh(model.mobileIdentityIndex())
                return
            }
            let vault = MobileIdentityVault()
            preview.check(model.mobileIdentityIndex(), certificate: certificate?.der) { account in
                let result = try await preview.load(account: account) {
                    try await vault.loadAll(account: account, reason: L10n.text(.mobile_identity_unlock))
                }
                try Task.checkCancellation()
                guard vault.accounts().contains(account) else { return nil }
                if let result { model.registerMobileIdentity(result) }
                return result
            }
        }
    }

    private var savedDetails: MobileIdentityDisclosure? {
        guard !nfc, case .saved(let cert) = model.homeReaderPage else { return nil }
        if let sample = MobileDemoCard(cert, model: model) {
            return MobileIdentityDisclosure(action: .view, enabled: idle, width: $actionWidth) {
                demoSample = sample
            }
        }
        // Only an exact, previously saved link may open a disconnected document.
        guard let account = linkedAccount(cert) else { return nil }
        return MobileIdentityDisclosure(action: savedDocument == nil ? .unlock : .view, enabled: idle && protected && model.canChangeSigningMethod,
                                        width: $actionWidth) {
            self.details = Details(source: .saved(account))
        }
    }

    @ViewBuilder private func nfcWallet(face: NFCFace?, sample: MobileDemoCard?, details: MobileIdentityDisclosure?) -> some View {
        let cards = model.knownSigningCertificates
        let selected = certificate?.sha1Hex ?? "another"
        if cards.isEmpty {
            nfcFace(face, sample: sample, details: details)
                .padding(4).frame(maxWidth: 400)
        } else {
            HomeCardPager(ids: ["another"] + cards.map(\.sha1Hex), selected: selected,
                          enabled: model.canChangeSigningMethod && idle && !showingDetails,
                          label: { id in
                cards.first { $0.sha1Hex == id }?.holder ?? L10n.text(.nfc_use_another_card)
            }, select: { id in
                preview.cancel()
                model.selectHomeNFCCard(cards.first { $0.sha1Hex == id })
            }) { id, width in
                if id == selected, face != nil {
                    nfcFace(face, sample: sample, details: details)
                } else if let card = cards.first(where: { $0.sha1Hex == id }) {
                    let content = IdentityCardContent(certificate: card)
                    IDCardFace(card: content, disclosureWidth: id == selected ? (details?.width ?? 0) : 0,
                               savedStatus: L10n.text(.home_card_saved),
                               illustration: id == selected && phase == .active && protected &&
                                   model.romanianImages?.certificate.der == card.der ? model.romanianThumbnail : nil)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(content.accessibilityLabel + ", " + L10n.text(.home_card_saved))
                        .overlay { if id == selected { details?.onCard } }
                } else {
                    nfcFace(nil, sample: nil, details: id == selected ? details : nil)
                        .accessibilityLabel(L10n.text(.nfc_use_another_card))
                }
            }
        }
    }

    @ViewBuilder private func nfcFace(_ face: NFCFace?, sample: MobileDemoCard?, details: MobileIdentityDisclosure?) -> some View {
        if let face {
            IDCardFace(card: face.content, disclosureWidth: details?.width ?? 0,
                       portrait: sample?.illustration == nil ? face.portrait : nil,
                       illustration: sample?.illustration, allowsSwitcherPreview: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(face.content.accessibilityLabel)
                .overlay { details?.onCard }
        } else if let details {
            SigningCardIllustration().withBadge { details.nfcBadge }
        } else {
            SigningCardIllustration()
        }
    }

    private func disclosure(viewing: Bool) -> MobileIdentityDisclosure? {
        // A Romanian CEI shows its photo and handwritten signature from the same badge. It opens with
        // the card's access number, not with the lines a Moldovan card is scanned for.
        if nfc, !anotherCard, !model.demoMode, let certificate, certificate.country == .romania {
            let shown = model.romanianImages?.certificate.der == certificate.der
            let saved = model.hasRomanianCopy(.details, certificate.der) || model.hasRomanianCopy(.signature, certificate.der)
            return MobileIdentityDisclosure(action: shown ? .view : saved ? .unlock : .scan,
                                            enabled: idle && model.canChangeSigningMethod, width: $actionWidth) {
                showingCEI = true
            }
        }
        guard !model.demoMode, preview.checkedAccounts || anotherCard, nfc || readerCard != nil else { return nil }
        let action: MobileIdentityDisclosure.Action
        let candidates = preview.index.candidates(for: certificate?.der)
        if anotherCard { action = .scan }
        else if viewing { action = .view }
        else if preview.unlocking { action = .unlocking }
        else if !nfc {
            // An unlocked copy for another holder cannot stand in for the inserted card.
            action = candidates.isEmpty || (candidates.count == 1 && candidates.first == preview.copy?.account)
                ? .scan : .unlock
        } else if candidates.isEmpty { action = .scan }
        else if candidates.count > 1 || candidates.first == preview.copy?.account { action = .choose }
        else { action = .unlock }
        return MobileIdentityDisclosure(action: action, enabled: canOfferDetails, width: $actionWidth) {
            guard eligible else { return }
            if anotherCard { self.details = Details(source: .read(expected: nil)) }
            else if nfc { self.details = Details(source: .nfc) }
            else if let card = readerCard { self.details = Details(source: .reader(card)) }
        }
    }
}

/// The action belongs to the card, independent of signing and of the saved PIN.
struct MobileIdentityDisclosure: View {
    enum Action {
        case scan, unlock, unlocking, choose, view

        var title: L10n.Key {
            switch self {
            case .scan: .identity_read
            case .unlock: .identity_preview_open
            case .unlocking: .identity_preview_progress
            case .choose: .nfc_choose_card
            case .view: .card_document_view
            }
        }

        var shortTitle: L10n.Key {
            switch self {
            case .choose: .mobile_identity_cards
            case .unlock: .card_short_unlock
            case .view: .card_short_view
            case .scan: .card_short_read
            case .unlocking: title
            }
        }

        var hint: String {
            switch self {
            case .scan: L10n.text(.card_document_start)
            case .unlock: L10n.text(.mobile_identity_unlock_hint)
            case .choose: L10n.text(.mobile_identity_saved)
            case .view: L10n.text(.card_view_photo_hint)
            case .unlocking: ""
            }
        }

        var symbol: String {
            switch self {
            case .scan: return "text.viewfinder"
            case .choose: return "rectangle.stack"
            case .view: return "person.text.rectangle"
            case .unlock, .unlocking:
                let context = LAContext()
                guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return "lock.fill" }
                switch context.biometryType {
                case .faceID: return "faceid"
                case .touchID: return "touchid"
                default: return "lock.fill"
                }
            }
        }
    }

    let action: Action
    let enabled: Bool
    @Binding var width: CGFloat?
    let open: () -> Void

    var onCard: some View {
        GeometryReader { geo in
            // Measure before the outer frame so a short localized action gives
            // unused space back to the status, without reducing the tap target.
            let available = geo.size.width * 0.27
            self.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .frame(width: available, alignment: .trailing)
                .position(x: geo.size.width * 0.955 - available / 2, y: geo.size.height * 0.865)
        }
    }

    var nfcBadge: some View {
        button {
            VStack(spacing: 6) {
                Group {
                    if action == .unlocking {
                        ProgressView()
                    } else {
                        Image(systemName: action == .scan ? "wave.3.right" : action.symbol)
                            .font(.system(size: 27, weight: .medium))
                    }
                }
                .frame(width: 64, height: 64)
                .background(Theme.surfaceRaised, in: Circle())
                .shadow(color: .black.opacity(0.09), radius: 12, y: 5)
                if action != .unlocking {
                    Text(L10n.text(action == .scan ? .identity_read : action.shortTitle))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.76)
                        .frame(maxWidth: 122)
                }
            }
            .foregroundStyle(enabled ? Theme.brand : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(NFCBadgePressStyle())
        // Anchor the circle to the artwork. The caption extends below the card
        // and belongs to the same button, including the space between the two.
        .alignmentGuide(.trailing) { $0.width / 2 + 32 }
        .alignmentGuide(.bottom) { _ in 64 }
    }

    var body: some View {
        button {
            Group {
                if action == .unlocking {
                    ProgressView().controlSize(.small)
                } else {
                    let icon = Image(systemName: action.symbol).font(.system(size: 15, weight: .medium))
                    ViewThatFits(in: .horizontal) {
                        label(action.title, icon: icon)
                        label(action.shortTitle, icon: icon)
                        icon.frame(width: 30)
                    }
                }
            }
            .foregroundStyle(Theme.brand)
            .frame(minWidth: 32, minHeight: 30)
            .background(Theme.surfaceRaised, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.brand.opacity(0.32)))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func button<Content: View>(@ViewBuilder label: () -> Content) -> some View {
        Button(action: open, label: label)
            .disabled(!enabled || action == .unlocking)
            .accessibilityIdentifier(action == .view ? "identity.home.view" : "identity.home.open")
            .accessibilityLabel(L10n.text(action.title))
            .accessibilityHint(action.hint)
    }

    private func label(_ key: L10n.Key, icon: some View) -> some View {
        HStack(spacing: 5) {
            icon
            Text(L10n.text(key)).font(.caption.weight(.semibold)).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 5).fixedSize()
    }
}

/// The artwork sits behind the button. Keep the circle and its caption opaque on touch.
private struct NFCBadgePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .brightness(configuration.isPressed && reduceMotion ? -0.08 : 0)
    }
}
