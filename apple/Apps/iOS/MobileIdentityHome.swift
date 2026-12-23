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
        VStack(spacing: 4) {
            ZStack {
                if nfc, let result {
                    IDCardFace(card: .mobile(result.document, saved: true), reservesDisclosure: true,
                               portrait: result.document.portrait)
                        .privacySensitive()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L10n.text(.identity_preview_source))
                        .overlay { MobileIdentityDisclosure { showingDetails = true } }
                        .padding(4).frame(maxWidth: 400)
                } else {
                    SigningCardIllustration(nfc: nfc)
                        .opacity(nfc ? 1 : 0)
                }
                CardSelector(size: sizeClass == .compact ? .phone : .large,
                             homeDocument: nfc ? nil : result?.document,
                             presentHomeDetails: { showingDetails = true })
                    .frame(maxWidth: 400)
                    .opacity(nfc ? 0 : 1)
                    .allowsHitTesting(!nfc)
                    .accessibilityHidden(nfc)
                    .accessibilityIdentifier("signing.reader.cards")
            }
            if !model.demoMode && result == nil {
                Button { showingDetails = true } label: {
                    if preview.unlocking {
                        HStack { ProgressView(); Text(L10n.text(.identity_preview_progress)) }
                    } else {
                        Label(L10n.text(actionTitle), systemImage: symbol)
                    }
                }
                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                .accessibilityIdentifier("identity.home.open")
                .disabled(preview.unlocking || !eligible)
            }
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

    private var actionTitle: L10n.Key {
        if preview.copy != nil { return .identity_title }
        return preview.accounts.isEmpty ? .card_read_details : .identity_preview_open
    }

    private var symbol: String {
        if preview.copy != nil { return "info.circle" }
        guard !preview.accounts.isEmpty else { return "person.crop.rectangle.stack" }
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return "lock" }
        switch context.biometryType {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        default: return "lock"
        }
    }
}

/// Match the Mac action in the clear space beside the status, with a phone-sized touch target.
struct MobileIdentityDisclosure: View {
    let open: () -> Void
    var body: some View {
        GeometryReader { geo in
            Button(action: open) {
                ViewThatFits(in: .horizontal) {
                    Label(L10n.text(.card_document_view), systemImage: "info.circle").fixedSize()
                    Label(L10n.text(.card_short_view), systemImage: "info.circle").fixedSize()
                    Image(systemName: "info.circle")
                }
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.brand)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Theme.surfaceRaised, in: Capsule())
                .overlay(Capsule().stroke(Theme.brand.opacity(0.3)))
                .frame(width: geo.size.width * 0.35, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("identity.home.view")
            .accessibilityLabel(L10n.text(.card_document_view))
            .accessibilityHint(L10n.text(.card_view_photo_hint))
            .position(x: geo.size.width * 0.78, y: geo.size.height * 0.865)
        }
    }
}
