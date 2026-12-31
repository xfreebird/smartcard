// Compiled only in the capture script's disposable copy of the Debug target.
// Host the real views without starting the menu agent, listeners or foreground window.
#if os(macOS) && DEBUG
import SwiftUI
import PDFKit
import MoldSignKit
import CryptoKit

@MainActor
private final class GuideWindow: NSWindow {
    // Show the normal focused appearance without activating the app or taking focus.
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

@main @MainActor
enum MacGuideCapture {
    static func main() {
        let env = ProcessInfo.processInfo.environment
        guard env["MSIGN_QA_NO_HARDWARE"] == "1", env["MSIGN_SCREENSHOT_CAPTURE"] == "1",
              let suite = env["MSIGN_DEMO_PREFERENCES_SUITE"], suite.hasPrefix("md.esemnbun.qa.guide."),
              let scene = env["MSIGN_GUIDE_SCENE"], let scratch = env["TMPDIR"],
              env["MSIGN_DEMO_CARDS"] != nil || scene == "diagnostics" else { exit(2) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let defaults = AppPreferencesStore.defaults
        defaults.set(true, forKey: "didPresentMainWindow")
        defaults.set(true, forKey: "didCompleteOnboarding")
        app.appearance = NSAppearance(named: defaults.string(forKey: "appTheme") == "dark" ? .darkAqua : .aqua)
        if scene == "sign-phone" { defaults.set("phone", forKey: "signingSource") }
        let model = AppModel()
        if scene == "diagnostics" {
            // The public report controls are hidden in demo mode. This static
            // settings page needs only the isolated offline model, never start().
            guard !model.demoMode else { exit(3) }
        } else {
            guard model.demoMode, model.isScreenshotCapture else { exit(3) }
            model.start()
        }
        let window = render(scene, model)
        window.isRestorable = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        window.center()
        window.animationBehavior = .none
        window.appearance = app.appearance
        window.order(.below, relativeTo: 0)
        IdentityDisplayPrivacy.shared.trackMenuWindow(window)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            if let root = window.contentView { prepareBackground(root) }
            window.display()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) {
            // Ask AppKit for our own native window only. This also works without
            // Screen Recording permission and cannot include another app.
            guard let view = window.contentView?.superview,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(5) }
            // The sidebar has the focus: a blue selected row, and no focus ring on other controls.
            if let list = sidebar(view) { window.makeFirstResponder(list) }
            // Typed text without the highlight of a field that has just got the focus.
            if let editor = window.firstResponder as? NSTextView {
                editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
            }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                view.cacheDisplay(in: view.bounds, to: bitmap)
            }
            let output = URL(fileURLWithPath: scratch, isDirectory: true).appendingPathComponent("mac-window.png")
            guard let png = bitmap.representation(using: .png, properties: [:]),
                  (try? png.write(to: output, options: .atomic)) != nil else { exit(6) }
            let frame = window.frame
            let info: [String: Any] = ["title": window.title,
                "windowSize": [Int(frame.width.rounded()), Int(frame.height.rounded())]]
            let data = try! JSONSerialization.data(withJSONObject: info)
            FileHandle.standardOutput.write(Data("GUIDE_WINDOW ".utf8) + data + Data("\n".utf8))
            defaults.removePersistentDomain(forName: suite)
            exit(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { exit(4) }
        app.run()
    }

    static func render(_ scene: String, _ model: AppModel) -> NSWindow {
        func host<V: View>(_ view: V, title: String = "", main: Bool = false) -> NSWindow {
            let dark = AppPreferencesStore.defaults.string(forKey: "appTheme") == "dark"
            let content = view.environment(model).appPreferences().environment(\.controlActiveState, .key)
                .environment(\.colorScheme, dark ? .dark : .light)
            // Sheets have no title bar in the app; without this their last row is pushed out of the window.
            let controller = NSHostingController(rootView: content.ignoresSafeArea(.container, edges: title.isEmpty && !main ? .top : []))
            let window = GuideWindow(contentViewController: controller)
            window.title = title
            if main {
                window.toolbarStyle = .unified
            } else if title.isEmpty {
                window.styleMask = [.titled, .fullSizeContentView]
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    window.standardWindowButton(button)?.isHidden = true
                }
            }
            return window
        }
        if scene == "sign-phone", let certificate = model.cards.first?.certificate {
            // A paired phone without Bluetooth, the keychain or a session.
            model.phoneSigner.showForScreenTest(certificate, token: nil, connected: true)
        }
        let holder = model.certificate?.holder ?? ""
        switch scene {
        case "onboarding": return host(OnboardingView(completion: {}).fixedSize(horizontal: false, vertical: true))
        case "menu-bar": return host(MenuBarPopover())
        case "consent": return host(ConsentView(consent: model.consentRequest!, onAnswer: { _, _ in }))
        case "pin": return host(PinEntryView(request: model.pinRequest!, onSubmit: { _, _ in }, onCancel: {}).fixedSize())
        case "details":
            return host(SavedDocumentDetails(url: model.savedDocuments.first!.fileURL!), title: L10n.text(.saved_details))
        case "identity":
            return host(MacDemoDocumentSheet(account: model.certificate!.sha1Hex))
        case "phone":
            return host(PhoneSignerPanel(placement: .addCard).frame(width: 392).padding(24))
        case "phone-scan", "phone-code":
            return host(PhonePairingSheet())
        case "pin-change", "pin-changed":
            let card = model.cards.last!
            model.selectCard(card.reader)
            let preview = PINChangePreview(rawValue: scene == "pin-changed" ? "changed" : "typed")
            return host(ChangePINView(card: card, preview: preview))
        case "signers":
            return host(ExistingSignaturesView(reports: ScreenshotFixtures.reports("documents-valid-multiple"),
                                               certificate: model.documentCertificate).frame(width: 460).fixedSize().padding(24))
        case "tokens":
            return host(NavigationStack { USBTokenSettingsView() }.frame(width: 560, height: 640),
                        title: L10n.text(.settings_cards_tokens))
        case "saved-cards":
            return host(MacSavedCardsView().frame(width: 560, height: 490), title: L10n.text(.card_saved_identities_title))
        case "stamp-settings":
            return host(Form { StampSettings() }.formStyle(.grouped).frame(width: 560, height: 430),
                        title: L10n.text(.settings_stamp))
        case "bridge-settings":
            return host(BridgeSettings().frame(width: 560, height: 198), title: L10n.text(.ui_browser_connection))
        case "settings", "export-folder", "diagnostics":
            let window = host(GeneralSettings().frame(width: 560, height: 648), title: L10n.text(.ui_general))
            if scene != "settings" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
                    scrollSettings(window.contentView!, fraction: scene == "diagnostics" ? 1 : 0.45)
                }
            }
            return window
        case "stamp":
            return host(PDFStampEditor(url: model.signItems.first!.url, initial: nil, holder: holder, save: { _ in }, onBatch: { _ in }))
        case "mcp": return host(MacMCPSettings())
        case "mcp-client": return host(MacMCPAddClient())
        case "mcp-review":
            let url = model.signItems.first!.url
            let bytes = try! Data(contentsOf: url)
            let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            return MacMCPReview(document: PDFDocument(data: bytes)!, filename: url.lastPathComponent,
                client: "Claude Code", holder: holder, documentHash: hash,
                certificateHash: String(repeating: "AB", count: 32), phone: nil,
                stampedPDF: (bytes, PDFStampPlacement()))
        case _ where scene.hasPrefix("protect-"):
            return host(FileProtectionScreen().frame(width: 560, height: 680), title: L10n.text(.protect_title))
        default:
            let section = MainWindowView.Section(rawValue: AppPreferencesStore.defaults.string(forKey: "mainSection") ?? "sign")!
            return host(MainWindowView().frame(width: 1120, height: 770), title: section.title, main: true)
        }
    }

    private static func sidebar(_ view: NSView) -> NSTableView? {
        // The leftmost list of the window; a page may have a list of its own.
        let lists = view.subviews.compactMap(sidebar) + [view as? NSTableView].compactMap { $0 }
        return lists.min { $0.convert(NSPoint.zero, to: nil).x < $1.convert(NSPoint.zero, to: nil).x }
    }

    private static func prepareBackground(_ view: NSView) {
        // AppKit's behind-window vibrancy needs the window server. Composite
        // within the window instead so a private bitmap includes the sidebar.
        if let effect = view as? NSVisualEffectView {
            effect.blendingMode = .withinWindow
            effect.state = .active
            effect.appearance = NSApp.appearance
        }
        for child in view.subviews { prepareBackground(child) }
    }

    private static func scrollSettings(_ view: NSView, fraction: CGFloat) {
        if let scroll = view as? NSScrollView, let document = scroll.documentView, document.frame.height > 530 {
            document.scroll(NSPoint(x: 0, y: max(0, (document.frame.height - scroll.contentSize.height) * fraction)))
        } else {
            for child in view.subviews { scrollSettings(child, fraction: fraction) }
        }
    }
}
#endif
