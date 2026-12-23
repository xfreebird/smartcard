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
    @State private var showingDetails = false
    @State private var visible = false
    @State private var protected = UIApplication.shared.isProtectedDataAvailable
    let nfc: Bool
    let idle: Bool

    private var eligible: Bool {
        visible && protected && idle && !showingDetails && !model.demoMode &&
        model.signItems.isEmpty && model.lastSigned.isEmpty && model.canChangeSigningMethod &&
        model.pinRequest == nil && model.computerSigner.pairing == nil
    }
    private var unlocked: MobileIdentityVault.Copy? {
        guard visible, protected, phase == .active, !model.demoMode else { return nil }
        let certificate = model.signingCertificate
        return preview.matching(requiresHolder: !nfc || certificate != nil,
                                holder: certificate?.subjectSerialNumber)
    }

    var body: some View {
        let result = unlocked
        let details = disclosure(viewing: result != nil)
        ZStack {
            if nfc {
                if let result {
                    IDCardFace(card: .mobile(result.document, saved: true), reservesDisclosure: true,
                               portrait: result.document.portrait)
                        .privacySensitive()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L10n.text(.identity_preview_source))
                        .overlay { details?.onCard }
                        .padding(4).frame(maxWidth: 400)
                } else if model.demoMode {
                    SigningCardIllustration()
                } else {
                    ContactlessCardArtwork()
                        .overlay { details?.onCardWithRoom }
                        .padding(4).frame(maxWidth: 400)
                }
            }
            // Reserve the same space for both methods and keep reader paging stable.
            CardSelector(size: sizeClass == .compact ? .phone : .large,
                         homeDocument: nfc ? nil : result?.document,
                         homeDetails: nfc ? nil : details)
                .frame(maxWidth: 400)
                .opacity(nfc ? 0 : 1)
                .allowsHitTesting(!nfc)
                .accessibilityHidden(nfc)
                .accessibilityIdentifier("signing.reader.cards")
        }
        .sheet(isPresented: $showingDetails) {
            MobileSettingsSheet(destination: .identity, showPreview: true)
        }
        .onAppear { visible = true }
        .onDisappear { visible = false; preview.cancel() }
        .onChange(of: eligible) { _, ready in if !ready { preview.cancel() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            protected = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            protected = true
        }
        // Do not cancel a running authentication when its own system sheet makes us inactive.
        .task(id: eligible && phase == .active) {
            guard eligible, phase == .active else { return }
            // Give inbound URLs, the share extension and shortcuts priority on launch.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard eligible, phase == .active, UIApplication.shared.isProtectedDataAvailable else { return }
            if model.identityOffline {
                #if DEBUG && targetEnvironment(simulator)
                if model.identitySample == "home", let sample = try? MobileIdentitySample.copy(0) {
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
            let vault = MobileIdentityVault()
            preview.check(saved: vault.accounts()) { account in
                try await vault.load(account: account, reason: L10n.text(.mobile_identity_unlock))
            }
        }
    }

    private func disclosure(viewing: Bool) -> MobileIdentityDisclosure? {
        guard !model.demoMode, preview.checkedAccounts else { return nil }
        let action: MobileIdentityDisclosure.Action
        if viewing { action = .view }
        else if preview.unlocking { action = .unlocking }
        else if preview.copy != nil || preview.accounts.count > 1 { action = .choose }
        else { action = preview.accounts.isEmpty ? .add : .unlock }
        return MobileIdentityDisclosure(action: action, enabled: eligible) { showingDetails = true }
    }
}

/// The action belongs to the card, independent of signing and of the saved PIN.
struct MobileIdentityDisclosure: View {
    enum Action {
        case add, unlock, unlocking, choose, view

        var title: L10n.Key {
            switch self {
            case .add: .mobile_identity_add
            case .unlock: .identity_preview_open
            case .unlocking: .identity_preview_progress
            case .choose: .nfc_choose_card
            case .view: .card_document_view
            }
        }

        var shortTitle: L10n.Key {
            switch self {
            case .add: .mobile_identity_add_short
            case .unlock: .card_short_unlock
            case .view: .card_short_view
            case .choose, .unlocking: title
            }
        }

        var hint: String {
            switch self {
            case .add: L10n.text(.card_document_start)
            case .unlock: L10n.text(.mobile_identity_unlock_hint)
            case .choose: L10n.text(.mobile_identity_saved)
            case .view: L10n.text(.card_view_photo_hint)
            case .unlocking: ""
            }
        }

        var symbol: String {
            switch self {
            case .add: return "text.viewfinder"
            case .choose: return "rectangle.stack"
            case .view: return "info.circle"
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
    let open: () -> Void

    /// Reserve the space beside the status for a short verb. On the blue
    /// illustration the same control can use the entire width of the lower row.
    var onCard: some View { positioned(widthFraction: 0.35) }
    var onCardWithRoom: some View { positioned(widthFraction: 0.85) }

    private func positioned(widthFraction: CGFloat) -> some View {
        GeometryReader { geo in
            self.frame(width: geo.size.width * widthFraction, alignment: .trailing)
                .position(x: geo.size.width * (0.955 - widthFraction / 2), y: geo.size.height * 0.865)
        }
    }

    var body: some View {
        Button(action: open) {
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

/// No personal fields are visible on the NFC card before the saved copy is unlocked.
private struct ContactlessCardArtwork: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let shape = RoundedRectangle(cornerRadius: w * IDCardFace.cornerRatio, style: .continuous)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(rgb: 0x325FE5), Color(rgb: 0x193BAE)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Canvas { context, size in
                    for i in 0..<24 {
                        let t = CGFloat(i) / 23
                        var wave = Path()
                        wave.move(to: CGPoint(x: 0, y: h * (0.72 + t * 0.42)))
                        wave.addCurve(to: CGPoint(x: w, y: h * (0.12 + t * 0.55)),
                                      control1: CGPoint(x: w * 0.5, y: h * (1.48 - t * 0.68)),
                                      control2: CGPoint(x: w * 0.55, y: h * (0.06 + t * 0.86)))
                        context.stroke(wave, with: .color(.white.opacity(0.16)), lineWidth: 0.7)
                    }
                }
                Image(systemName: "person.fill")
                    .font(.system(size: w * 0.15))
                    .frame(width: w * 0.21, height: h * 0.44)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: w * 0.03))
                    .offset(x: w * 0.065, y: h * 0.16)
                VStack(alignment: .leading, spacing: h * 0.065) {
                    Capsule().frame(width: w * 0.32, height: h * 0.046)
                    Capsule().frame(width: w * 0.23, height: h * 0.04).opacity(0.65)
                    Capsule().frame(width: w * 0.28, height: h * 0.04).opacity(0.5)
                }
                .offset(x: w * 0.34, y: h * 0.25)
                Image(systemName: "wave.3.right")
                    .font(.system(size: w * 0.08, weight: .medium))
                    .offset(x: w * 0.85, y: h * 0.11)
            }
            .foregroundStyle(.white.opacity(0.93))
            .clipShape(shape)
            .shadow(color: Theme.brand.opacity(0.18), radius: 5, y: 3)
        }
        .aspectRatio(IDCardFace.ratio, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
