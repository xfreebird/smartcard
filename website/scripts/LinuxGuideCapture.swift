// Compiled only into the disposable copy that capture-linux-guide.py builds inside the test VM.
// Puts the app's real pages and dialogs into one state and draws the window into a picture with the window's own
// renderer, so no desktop, pointer or other window can be in it. Nothing is read from a card or signed.
#if MOLDSIGN_DEMO
import CAdwaita
import Foundation
import MoldSignKit

enum GuideCapture {
    static let environment = ProcessInfo.processInfo.environment
    static var scene: String? { environment["MSIGN_GUIDE_SCENE"] }
    private static var files: DemoDocuments!
    private static var tries = 0

    static func run(_ window: MainWindow, _ controller: AppController) {
        guard let scene, controller.isDemo, DemoMode.screenshotCapture else { fatalError("Guide pictures need the isolated demo.") }
        // GNOME opens a window that nearly fills the screen maximized.
        after(milliseconds: 500) { gtk_window_unmaximize(window.window) }
        after(milliseconds: 1000) { gtk_window_set_default_size(window.window, 1280, 860) }
        after(milliseconds: 1500) {
            files = try! DemoDocuments()
            stage(scene, window, controller)
            controller.guideChanged()
            after(milliseconds: 2500) { finish(scene, window) }
        }
    }

    private static func stage(_ scene: String, _ window: MainWindow, _ controller: AppController) {
        let parent = window.window.widget
        let contract = SignItem(url: files.input)
        controller.guidePreferences {
            $0.bridgeEnabled = true
            $0.launchAtLogin = true
            $0.runInBackground = true
        }
        if scene == "documents" || scene == "details" || scene.hasPrefix("protect-") {
            controller.signedDocuments = files.saved.enumerated().map { offset, url in
                ActivityItem(kind: .signed, title: url.lastPathComponent, subtitle: url.pathExtension == "pdf" ? "PAdES-T" : "XAdES-T", ok: true,
                             date: Date(timeIntervalSince1970: 1_798_532_460 - Double(offset) * 84_300), filePath: url.path)
            }
        }
        switch scene {
        case "connect", "sign-empty": break
        case "phone-scan", "phone-code": presentPhonePairing(parent: parent, controller: controller)
        case "sign", "sign-signers", "sign-token", "sign-phone": controller.signItems = [contract]
        case "stamp":
            controller.signItems = [contract]
            presentPDFStampEditor(parent: window.window, item: contract, holder: controller.signingHolder,
                                  memory: controller.stampMemory, applyQueue: { _ in }) { _ in }
        case "pin":
            controller.signItems = [contract]
            let holder = controller.certificate!.holder
            controller.askPIN?(PinRequest(holder: holder, purpose: holder + "\ncontract.pdf → \(contract.format.label)", attemptsLeft: nil,
                                          canRemember: true, vaultProblem: nil)) { _ in }
            after(milliseconds: 800) {
                guard let entry = find(dialog(of: window)!, where: { isKind($0, gtk_password_entry_get_type()) }) else { fatalError("no PIN field") }
                gtk_editable_set_text(entry.opaque, "135724")   // made-up digits, seen as dots
                gtk_editable_set_position(entry.opaque, -1)
            }
        case "progress":
            controller.signItems = [contract]
            controller.isSigning = true
            controller.currentStep = .signature
            controller.status = .busy(reader: controller.selectedCard!.reader, holder: controller.certificate!.holder)
        case "success": controller.lastSigned = [files.result]
        case "sign-failure":
            controller.signItems = [contract]
            controller.signItems[0].error = UserFacingError.describe(CardError.signFailed("TSA")).message
        case "verify-empty": window.show(page: "verify")
        case "verify", "verify-details", "verify-invalid":
            window.show(page: "verify")
            controller.verifyFile = files.result
            controller.verifyReports = [report(valid: scene != "verify-invalid")]
            if scene == "verify-details" {
                after(milliseconds: 700) {
                    guard let row = find(window.verifyPage.root, where: { isKind($0, adw_expander_row_get_type()) }) else { fatalError("no details") }
                    adw_expander_row_set_expanded(row.cast(), 1)
                    after(milliseconds: 700) { reveal(row, atTop: false) }
                }
            }
        case "documents", "details":
            window.show(page: "activity")
            if scene == "details" { after(milliseconds: 500) { window.activityPage.presentDetails(files.result.path) } }
        case "browser": window.show(page: "browser")
        case "browser-consent":
            window.show(page: "browser")
            controller.askConsent?(ConsentRequest(request: BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "contract.pdf",
                format: "PAdES-T", pinIncluded: false), holder: controller.certificate!.holder, hasStoredPIN: false)) { _ in }
        case "cards":
            for card in controller.cards { controller.identityCards.register(card.certificate!.sha1Hex, pin: true) }
            showSavedCards(parent: parent, controller: controller)
        case "card-details":
            controller.identityCards.register(controller.certificate!.sha1Hex, pin: true)
            showIdentityDetails(parent: parent, controller: controller, usingPhone: false)
        case "tokens": presentUSBTokenSettings(parent: parent, controller: controller)
        case "pin-change", "pin-changed":
            showChangePIN(controller: controller, target: controller.pinChangeTarget!, parent: parent)
            after(milliseconds: 600) {
                let entries = all(dialog(of: window)!, where: { isKind($0, adw_password_entry_row_get_type()) })
                for (entry, value) in zip(entries, ["24681357", "13572468", "13572468"]) { gtk_editable_set_text(entry.opaque, value) }
                gtk_window_set_focus(window.window, nil)
                guard scene == "pin-changed" else { return }
                let title = L10n.text(.token_change_pin)
                let change = all(dialog(of: window)!, where: { isKind($0, gtk_button_get_type()) })
                    .last { gtk_button_get_label($0.cast()).map { String(cString: $0) } == title }!
                g_signal_emit_by_name_clicked(change)
            }
        case "protect-password": window.activityPage.showProtection(operation: 0, source: files.input); window.show(page: "activity")
        case "protect-decrypt": window.show(page: "activity")   // the page opens the dialog named by MSIGN_CAPTURE_DIALOG
        case "protect-remove": window.activityPage.showProtection(operation: 2, source: files.input); window.show(page: "activity")
        case "settings", "browser-settings", "stamp-settings":
            presentPreferences(parent: parent, controller: controller)
            guard scene != "settings" else { return }
            let title = L10n.text(scene == "browser-settings" ? .ui_browser_connection : .linux_stamp)
            after(milliseconds: 700) {
                guard let group = find(dialog(of: window)!, where: {
                    isKind($0, adw_preferences_group_get_type()) && adw_preferences_group_get_title($0.cast()).map { String(cString: $0) } == title
                }) else { fatalError("no group " + title) }
                reveal(group, atTop: true)
            }
        case "mcp":
            controller.guidePreferences {
                $0.mcp.selection = .init(path: "/home/user/Documents", device: 1, inode: 1)
                $0.mcp.clients = [try! MCPClient.issue(name: MCPConfig.antigravity.title).0]
                $0.mcp.enabled = true
            }
            presentMCPSettings(parent: parent, controller: controller)
        case "mcp-review":   // the question that decides; the stamp editor comes before it
            let cert = controller.certificate!
            let hash = try! Data(contentsOf: files.input).sha256().hexString
            controller.askAgentApproval?(localized(.automation_mcp_from, MCPConfig.antigravity.title) + " · contract.pdf",
                                         localized(.automation_mcp_approval, "contract.pdf", controller.selectedCard?.approvalIdentity(cert) ?? cert.holder,
                                                   hash, Format.fingerprint(cert.der.sha256().hexString)),
                                         L10n.text(.automation_approve)) { _ in }
        default: fatalError("Unknown scene " + scene)
        }
    }

    static func report(valid: Bool) -> SignatureReport {
        var report = DemoScenario.verifyValid.report()
        report.contentIntact = valid
        report.signingTime = "2026-12-29T07:41:00Z"
        report.timestampTime = "2026-12-29T07:41:02Z"
        report.certificateDetails["Serial number"] = "4B E1 7C 02"
        report.certificateDetails["Public key"] = "RSA 4096"
        return report
    }

    // MARK: - The picture

    private static func finish(_ scene: String, _ main: MainWindow) {
        var shown = main.window
        if scene == "stamp" {
            var entry = gtk_window_list_toplevels()
            while let current = entry {
                let window = current.pointee.data.assumingMemoryBound(to: GtkWindow.self)
                if window != main.window, gtk_widget_get_mapped(window.widget) != 0 { shown = window }
                entry = current.pointee.next
            }
            if shown == main.window { fatalError("no editor window") }
        }
        if gtk_window_is_maximized(main.window) != 0 { gtk_window_unmaximize(main.window) }
        if gtk_widget_get_width(main.window.widget) != 1280 { gtk_window_set_default_size(main.window, 1280, 860) }
        guard gtk_window_is_active(shown) != 0, gtk_widget_get_width(main.window.widget) == 1280 else {
            tries += 1
            if tries > 20 { fatalError("the window did not become active in the asked size") }
            gtk_window_present(shown)
            after(milliseconds: 500) { finish(scene, main) }
            return
        }
        let widget = shown.widget, scale: Float = 2
        let width = Float(gtk_widget_get_width(widget)), height = Float(gtk_widget_get_height(widget))
        let paintable = gtk_widget_paintable_new(widget)!
        let snapshot = gtk_snapshot_new()!
        gtk_snapshot_scale(snapshot.guide(), scale, scale)
        gdk_paintable_snapshot(paintable.guide(), snapshot.guide(), Double(width), Double(height))
        guard let node = gtk_snapshot_free_to_node(snapshot.guide()) else { fatalError("nothing drawn") }
        var area = graphene_rect_t()
        graphene_rect_init(&area, 0, 0, width * scale, height * scale)
        guard let renderer = gtk_native_get_renderer(widget.opaque),
              let texture = gsk_renderer_render_texture(renderer, node, &area) else { fatalError("not rendered") }
        let output = environment["MSIGN_GUIDE_OUTPUT"]!
        guard gdk_texture_save_to_png(texture, output + ".png") != 0 else { fatalError("not saved") }
        let top = shown == main.window ? dialog(of: main) ?? widget : widget
        var labels = [[String: Any]]()
        collect(top, in: widget, clip: (0, 0, Double(width), Double(height)), size: (Double(width), Double(height)), into: &labels)
        let data = try! JSONSerialization.data(withJSONObject: ["Scene": scene, "Labels": labels], options: [.sortedKeys])
        try! data.write(to: URL(fileURLWithPath: output + ".json"), options: .atomic)
        files = nil   // removes the scratch documents
        exit(0)
    }

    private typealias Box = (x: Double, y: Double, right: Double, bottom: Double)

    private static func box(_ widget: Widget, in root: Widget) -> Box? {
        var rect = graphene_rect_t()
        guard gtk_widget_compute_bounds(widget, root, &rect) != 0 else { return nil }
        let x = Double(rect.origin.x), y = Double(rect.origin.y)
        return (x, y, x + Double(rect.size.width), y + Double(rect.size.height))
    }

    /// Every text on screen with its box in percent of the picture. Behind a dialog the page is dimmed and is left out.
    private static func collect(_ widget: Widget, in root: Widget, clip: Box, size: (Double, Double), into found: inout [[String: Any]]) {
        guard gtk_widget_get_mapped(widget) != 0, let own = box(widget, in: root) else { return }
        var clip = clip
        if isKind(widget, gtk_scrolled_window_get_type()) {
            clip = (max(clip.x, own.x), max(clip.y, own.y), min(clip.right, own.right), min(clip.bottom, own.bottom))
        }
        if isKind(widget, gtk_label_get_type()) {
            let text = String(cString: gtk_label_get_text(widget.opaque))
            let x = max(clip.x, own.x), y = max(clip.y, own.y), right = min(clip.right, own.right), bottom = min(clip.bottom, own.bottom)
            if right - x > 1, bottom - y > 4, text.contains(where: { $0.isLetter || $0.isNumber }) {
                func percent(_ value: Double, _ whole: Double) -> Double { (value / whole * 10_000).rounded() / 100 }
                found.append(["text": text, "x": percent(x, size.0), "y": percent(y, size.1),
                              "width": percent(right - x, size.0), "height": percent(bottom - y, size.1)])
            }
        }
        var child = gtk_widget_get_first_child(widget)
        while let current = child {
            collect(current, in: root, clip: clip, size: size, into: &found)
            child = gtk_widget_get_next_sibling(current)
        }
    }

    // MARK: - Widgets

    private static func dialog(of window: MainWindow) -> Widget? { adw_application_window_get_visible_dialog(window.window.cast())?.widget }

    private static func isKind(_ widget: Widget, _ type: GType) -> Bool {
        g_type_check_instance_is_a(widget.cast(GTypeInstance.self), type) != 0
    }

    private static func all(_ root: Widget, where matches: (Widget) -> Bool) -> [Widget] {
        var result = matches(root) ? [root] : []
        var child = gtk_widget_get_first_child(root)
        while let current = child {
            result += all(current, where: matches)
            child = gtk_widget_get_next_sibling(current)
        }
        return result
    }

    private static func find(_ root: Widget, where matches: (Widget) -> Bool) -> Widget? { all(root, where: matches).first }

    /// Scrolls the page around the widget: its top near the top of the view, or its bottom near the bottom.
    private static func reveal(_ widget: Widget, atTop: Bool) {
        var ancestor = gtk_widget_get_parent(widget)
        while let current = ancestor, !isKind(current, gtk_scrolled_window_get_type()) { ancestor = gtk_widget_get_parent(current) }
        guard let view = ancestor, let place = box(widget, in: view), let adjustment = gtk_scrolled_window_get_vadjustment(view.opaque) else { return }
        let offset = atTop ? place.y - 18 : place.bottom + 24 - Double(gtk_widget_get_height(view))
        gtk_adjustment_set_value(adjustment, gtk_adjustment_get_value(adjustment) + offset)
    }

    private static func g_signal_emit_by_name_clicked(_ button: Widget) { _ = gtk_widget_activate(button) }
}

extension AppController {
    func guideChanged() { changed() }
    func guidePreferences(_ edit: (inout AppSettings) -> Void) { preferences.update(edit) }
}

// GTK's C types reach Swift as opaque or typed pointers depending on the headers' version.
extension GPointer {
    func guide<T>() -> UnsafeMutablePointer<T> { raw.assumingMemoryBound(to: T.self) }
    func guide() -> OpaquePointer { OpaquePointer(raw) }
}
#endif
