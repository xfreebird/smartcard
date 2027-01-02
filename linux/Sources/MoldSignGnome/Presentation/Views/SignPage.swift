import CAdwaita
import Foundation
import MoldSignKit

/// docs/10 §4.2 + §0 "Semnează": card wallet on top (status first, the cards are the selector), drop →
/// automatic format chips → one primary button; the action bar carries the status light (LNX-09, UX-01/02/07).
final class SignPage {
    var onShowSignatures: ((String) -> Void)?
    var onShowDocuments: (() -> Void)?
    let root: Widget
    private let controller: AppController
    private let window: () -> UnsafeMutablePointer<GtkWindow>?

    private let dropZone: Widget
    private let dropTitle: Widget
    private let dropHint: Widget
    private let dropIcon: Widget
    private let filesGroup: Widget
    private let filesList: Widget
    private let stepsBox: Widget
    private let errorGroup: Widget
    private let errorRow: Widget
    private let offlineHelp: Widget
    private let resultGroup: Widget
    private let resultList: Widget
    private let clearResults: Widget
    private let readerStatus = ReaderStatusIndicator()
    private let signButton: Widget
    private let footer: Widget
    let wallet: CardWallet
    /// In the wallet's place while the card is on a paired phone (PS-12).
    let phonePanel: PhonePanel

    /// Reads the signatures a queued PDF already has.
    var inspectSignatures: (Data) throws -> [SignatureReport] = { try PDFSignatureInspection.inspect($0).map { SignatureReport($0) } }
    /// Documents whose whole list of signatures was asked for.
    private var allSignatures: Set<UUID> = []
    private struct SignaturePreview { let version: String; let reports: [SignatureReport]? }
    private var signaturePreviews: [UUID: SignaturePreview] = [:]
    private var signatureRevision = 0
    private var inspectingSignatures = false
    private var signatureTimer: guint = 0
    private var rootAlive = true
    private var filesKey = ""
    private var resultKey = ""

    init(controller: AppController, window: @escaping () -> UnsafeMutablePointer<GtkWindow>?) {
        self.controller = controller
        self.window = window

        let content = vbox(spacing: 18)
        margins(content, 24)
        gtk_widget_set_margin_top(content, 6)

        // Card wallet: which card signs, and whether it can (docs/10 §0.2); full width above the clamp
        wallet = CardWallet(controller: controller)
        gtk_widget_set_margin_top(wallet.root, 12)
        phonePanel = PhonePanel(controller: controller)
        setVisible(phonePanel.root, false)
        let cardArea = vbox(spacing: 0, [wallet.root, phonePanel.root])

        // Documents: the list of added files, then the drop zone (large while empty, compact under the list after)
        filesGroup = preferencesGroup(title: L10n.text(.ui_documents))
        filesList = boxedList()
        groupAdd(filesGroup, filesList)
        append(content, filesGroup)

        dropIcon = image("folder-documents-symbolic", size: 48, classes: ["dim-label"])
        dropTitle = label(L10n.text(.ui_drop_documents_here), classes: ["title-3"], xalign: 0.5, wrap: true)
        dropHint = label(L10n.text(.ui_pdf_pades_t_other_files_xades_t_change_the_format_on_each_row),
                         classes: ["dim-label"], xalign: 0.5, wrap: true)
        gtk_label_set_justify(dropHint.opaque, GTK_JUSTIFY_CENTER)
        let choose = button(L10n.text(.ui_choose_files_2), classes: ["pill"]) {}
        gtk_widget_set_halign(choose, GTK_ALIGN_CENTER)
        dropZone = vbox(spacing: 8, classes: ["dropzone"], [dropIcon, dropTitle, dropHint, choose])
        append(content, dropZone)

        // StepProgress
        stepsBox = hbox(spacing: 10, classes: ["steps"])
        gtk_widget_set_halign(stepsBox, GTK_ALIGN_CENTER)
        append(content, stepsBox)

        // Error (stays until the next attempt; the toast is the transient copy)
        errorGroup = preferencesGroup(title: nil)
        errorRow = actionRow(title: "", icon: "dialog-error-symbolic")
        addClasses(errorRow, ["error"])
        offlineHelp = button(L10n.text(.offline_help_action), classes: ["flat"]) {
            if let parent = window()?.widget { presentOfflineHelp(parent: parent) }
        }
        gtk_widget_set_valign(offlineHelp, GTK_ALIGN_CENTER)
        adw_action_row_add_suffix(errorRow.cast(), offlineHelp)
        let errorList = boxedList()
        gtk_list_box_append(errorList.opaque, errorRow)
        groupAdd(errorGroup, errorList)
        append(content, errorGroup)

        // Result
        let resultTitle = label(L10n.text(.linux_signed_documents), classes: ["heading"])
        gtk_widget_set_hexpand(resultTitle, 1)
        clearResults = iconButton("window-close-symbolic", tooltip: L10n.text(.results_clear), classes: ["flat", "circular"]) {
            // Not from inside the button that goes away with the box.
            onMain { controller.clearSignedResults() }
        }
        let resultHeader = hbox(spacing: 8, [image("object-select-symbolic", classes: ["success"]), resultTitle, clearResults])
        resultList = boxedList()
        let resultHint = label(L10n.text(.results_hint), classes: ["dim-label", "caption"], wrap: true)
        gtk_widget_set_hexpand(resultHint, 1)
        let showDocuments = button(L10n.text(.results_documents), classes: ["flat"]) {}
        let resultFooter = hbox(spacing: 8, [resultHint, showDocuments])
        resultGroup = vbox(spacing: 8, classes: ["signed-results"], [resultHeader, resultList, resultFooter])
        append(content, resultGroup)
        gtk_box_reorder_child_after(content.cast(), resultGroup, nil)

        // Footer: status light + the one primary button (docs/10 §4.2, §0.1)
        signButton = button(L10n.text(.ui_sign), classes: ["suggested-action", "pill"]) {
            // While the phone is asked, the one button withdraws the request.
            if controller.canCancelSigning { controller.cancelPhoneSigning() } else { controller.signAll() }
        }
        footer = hbox(spacing: 8)
        let actionBar = footer
        margins(actionBar, 8)
        let statusBox = readerStatus.root
        gtk_widget_set_hexpand(statusBox, 1)
        gtk_widget_set_margin_start(statusBox, 6)
        gtk_widget_set_margin_end(signButton, 6)
        for w in [statusBox, signButton] {
            gtk_widget_set_margin_top(w, 6)
            gtk_widget_set_margin_bottom(w, 6)
        }
        append(actionBar, statusBox)
        append(actionBar, signButton)

        root = vbox(spacing: 0, classes: ["drop-page"], [scrolledPage(content, top: cardArea), actionBar])
        phonePanel.onConnect = { [weak self] in
            presentPhonePairing(parent: self?.window()?.widget, controller: controller)
        }

        onSignal(choose, "clicked") { [weak self] in self?.pickFiles() }
        onSignal(showDocuments, "clicked") { [weak self] in self?.onShowDocuments?() }
        addFileDropTarget(root) { paths in controller.addFiles(paths) }
        controller.observe { [weak self] in self?.render() }
        if !controller.isDemo {
            signatureTimer = every(seconds: 2) { [weak self] in
                guard let self, self.rootAlive else { return false }
                self.renderFiles()
                return self.rootAlive
            }
        }
        onSignal(root, "destroy") { [weak self] in
            guard let self else { return }
            self.rootAlive = false
            if self.signatureTimer != 0 {
                g_source_remove(self.signatureTimer)
                self.signatureTimer = 0
            }
        }
    }

    deinit { if signatureTimer != 0 { g_source_remove(signatureTimer) } }

    private static func fileVersion(_ url: URL) -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return "unavailable" }
        return [attributes[.size], attributes[.modificationDate], attributes[.systemFileNumber]].map { String(describing: $0) }.joined(separator: "|")
    }

    private func refreshExistingSignatures() {
        #if MOLDSIGN_DEMO
        if controller.isDemo, ProcessInfo.processInfo.environment["MSIGN_DEMO_SIGNERS"] == "1" {
            for item in controller.signItems where item.url.pathExtension.lowercased() == "pdf" {
                signaturePreviews[item.id] = SignaturePreview(version: "demo", reports: DemoScenario.earlierSignatures)
            }
            return
        }
        #endif
        let items = controller.isDemo ? [] : controller.signItems.filter { $0.url.pathExtension.lowercased() == "pdf" }
        let ids = Set(items.map(\.id))
        signaturePreviews = signaturePreviews.filter { ids.contains($0.key) }
        allSignatures.formIntersection(ids)
        guard !inspectingSignatures, let item = items.first(where: { signaturePreviews[$0.id]?.version != Self.fileVersion($0.url) }) else { return }
        let version = Self.fileVersion(item.url)
        signaturePreviews[item.id] = SignaturePreview(version: version, reports: nil)
        signatureRevision += 1
        inspectingSignatures = true
        let inspect = inspectSignatures
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let reports: [SignatureReport]?
            do {
                let size = try item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
                reports = try inspect(Data(contentsOf: item.url))
            } catch { reports = nil }
            onMain { [weak self] in
                guard let self, self.rootAlive else { return }
                self.inspectingSignatures = false
                if self.controller.signItems.contains(where: { $0.id == item.id }), Self.fileVersion(item.url) == version {
                    self.signaturePreviews[item.id] = SignaturePreview(version: version, reports: reports)
                    self.signatureRevision += 1
                } else { self.signaturePreviews[item.id] = nil }
                self.renderFiles()
            }
        }
    }

    func setCompact(_ compact: Bool) {
        phonePanel.setCompact(compact)
        gtk_orientable_set_orientation(footer.opaque, compact ? GTK_ORIENTATION_VERTICAL : GTK_ORIENTATION_HORIZONTAL)
    }

    /// "Alege fișiere" / Ctrl+O.
    func pickFiles() {
        chooseFiles(parent: window(), title: L10n.text(.ui_choose_documents_to_sign), multiple: true) { [weak self] paths in
            self?.controller.addFiles(paths)
        }
    }

    private func render() {
        guard rootAlive else { return }
        let c = controller
        let hasFiles = !c.signItems.isEmpty

        // The drop zone stays once files exist, compact, under the list.
        setClass(dropZone, "compact", hasFiles)
        setVisible(dropIcon, !hasFiles)
        setLabel(dropTitle, hasFiles ? L10n.text(.linux_drop_more_documents) : L10n.text(.ui_drop_documents_here))
        setVisible(dropHint, !hasFiles)

        renderFiles()
        renderSteps()

        let error = c.needsSingleDocument ? (message: L10n.text(.token_safenet_signature_pin_single), recovery: "") : c.lastError
        setVisible(errorGroup, error != nil && !c.isSigning && (c.needsSingleDocument || !c.signItems.contains { $0.error != nil }))
        if let error {
            adw_preferences_row_set_title(errorRow.cast(), escapeMarkup(error.message))
            adw_action_row_set_subtitle(errorRow.cast(), escapeMarkup(error.recovery))
            setVisible(offlineHelp, UserFacingError.explainsOffline(error.message))
        }
        renderResults()

        // Where the card is: the wallet (reader) or the phone's card
        let onlyResults = c.showsOnlyResults
        setVisible(wallet.root, !c.usesPhone && !onlyResults)
        setVisible(phonePanel.root, c.usesPhone && !onlyResults)
        setVisible(dropZone, !onlyResults)
        setVisible(footer, !onlyResults)

        // Footer: the status light, never color alone (the label says the same)
        readerStatus.update(c.signStatusLight)
        if c.canCancelSigning {
            gtk_button_set_label(signButton.cast(), L10n.text(.ui_cancel))
            setSensitive(signButton, true)
            setClass(signButton, "suggested-action", false)
            gtk_widget_set_tooltip_text(signButton, nil)
            return
        }
        let count = c.signItems.count
        gtk_button_set_label(signButton.cast(), count > 1 ? localized(.ui_sign_value_documents, String(count)) : L10n.text(.ui_sign))
        setSensitive(signButton, c.canSign)
        // a disabled primary action must look plainly disabled, not like a pale suggested action
        setClass(signButton, "suggested-action", c.canSign)
        gtk_widget_set_tooltip_text(signButton, c.canSign ? "Ctrl+Enter" : signHint)
    }

    /// Why "Semnează" is disabled (tooltip).
    private var signHint: String {
        let c = controller
        if c.isChangingPIN { return L10n.text(.ui_changing_pin) }
        if c.isSigning { return L10n.text(.ui_signing) }
        if c.signItems.isEmpty { return L10n.text(.ui_add_documents_first) }
        if c.needsSingleDocument { return L10n.text(.token_safenet_signature_pin_single) }
        return c.signStatusLight.text
    }

    private func renderFiles() {
        guard rootAlive else { return }
        let c = controller
        refreshExistingSignatures()
        // Step by step: Swift 6.2 cannot type-check this as one expression.
        var parts: [String] = [String(signatureRevision), String(c.isSigning), c.signingCertificate?.sha1Hex ?? ""]
        // What a row offers follows the card: its country, and whether its handwritten signature can be had now.
        let country = c.cardCountry
        let phone = c.usesPhone ? PhoneCardSelection(c) : nil
        let account = c.usesPhone ? phone?.certificate.sha1Hex : c.signingWallet.selected?.account
        let handwritingCopy = account.map { c.identityCards.hasCei($0, .signature) } == true
        let handwritingOpen = account != nil && c.identityCards.ceiImages?.certificate.sha1Hex == account
            && c.identityCards.ceiImages?.handwriting != nil
        let offersHandwriting = country == .romania && (!c.usesPhone || phone != nil)
        let canRead = c.usesPhone ? phone?.supportsImport == true : c.canReadRomanianImages()
        parts.append(country.rawValue)
        // Reading changes the stamp editor's custom-image action even when the read button stays enabled.
        parts.append(contentsOf: [offersHandwriting, handwritingCopy, handwritingOpen, canRead].map { String($0) })
        for item in c.signItems {
            parts.append("\(item.id)\(item.format.rawValue)\(item.error ?? "")")
            parts.append(item.stamp?.isHandwritten == true ? "handwriting" : String(describing: item.stamp))
            if allSignatures.contains(item.id) { parts.append("all") }
        }
        let key = parts.joined(separator: "|")
        setVisible(filesGroup, !c.signItems.isEmpty)
        guard key != filesKey else { return }
        filesKey = key
        clearList(filesList)
        for item in c.signItems {
            let choices = SignFormat.choices(for: item.url, country: country)
            let menu = gtk_menu_button_new()!
            gtk_menu_button_set_icon_name(menu.opaque, "view-more-symbolic")
            setAccessibleLabel(menu, L10n.text(.file_options))
            let popover = gtk_popover_new()!
            let actions = vbox(spacing: 4); margins(actions, 8)
            gtk_popover_set_child(popover.cast(), actions)
            gtk_menu_button_set_popover(menu.opaque, popover.cast())
            append(actions, label(L10n.text(.file_signing_type), classes: ["dim-label"]))
            for choice in choices {
                append(actions, button("\(choice == item.format ? "✓  " : "")\(choice.label)") { [weak self] in
                    gtk_popover_popdown(popover.cast())
                    self?.controller.setFormat(choice, for: item.id)
                })
            }
            setSensitive(menu, !c.isSigning)
            let id = item.id
            let remove = iconButton("window-close-symbolic", tooltip: localized(.linux_remove_file, item.url.lastPathComponent)) { [weak self] in
                self?.controller.remove(id)
            }
            setSensitive(remove, !c.isSigning)
            let stampSummary = StampPageChoice.summary(item.stamp)
            let formatTag = hbox(spacing: 4, [image("x-office-document-symbolic"), label(item.format.label)])
            addClasses(formatTag, ["file-tag", "format-tag"])
            let tags = vbox(spacing: 6, [formatTag]); gtk_widget_set_halign(tags, GTK_ALIGN_START)
            if item.format == .padesT {
                // One stamp per PDF: the text stamp of every card, or the handwritten signature a Romanian
                // card carries. Both are opened from here.
                let handwritten = item.stamp?.isHandwritten == true
                let stampTag = hbox(spacing: 4, [image("document-edit-symbolic"),
                                                 label(handwritten ? L10n.text(.ro_handwriting) : stampSummary)])
                addClasses(stampTag, ["file-tag", item.stamp == nil ? "stamp-off-tag" : "stamp-tag"])
                append(tags, stampTag)
                let stampTitle: L10n.Key = handwritten ? .ro_position_handwriting : item.stamp == nil ? .stamp_add : .stamp_edit
                let stamp = button(L10n.text(stampTitle)) { [weak self] in
                    guard let self else { return }
                    gtk_popover_popdown(popover.cast())
                    var draft = item
                    draft.signerCountry = self.controller.cardCountry
                    if handwritten {
                        presentPDFStampEditor(parent: self.window(), item: draft, holder: item.stamp?.handwrittenHolder ?? "") {
                            self.controller.setStamp($0, for: id)
                        }
                        return
                    }
                    let customImage: (() -> Void)? = offersHandwriting && (handwritingOpen || handwritingCopy) ? { [weak self] in
                        guard let self, let parent = self.window() else { return }
                        self.openCustomImage(item, parent: parent)
                    } : nil
                    presentPDFStampEditor(parent: self.window(), item: draft, holder: self.controller.signingHolder,
                                          memory: self.controller.stampMemory, applyQueue: { value in
                        // Another document: not bound to this one's bytes, and only the pages it has.
                        self.controller.setStampForQueue(value, madeOn: id)
                    }, customImage: customImage) { value in self.controller.setStamp(value, for: id) }
                }
                setSensitive(stamp, !c.isSigning)
                append(actions, stamp)
                if offersHandwriting {
                    let read = button(L10n.text(.ro_handwriting_from_card)) { [weak self] in
                        guard let self, let parent = self.window() else { return }
                        gtk_popover_popdown(popover.cast())
                        self.openCustomImage(item, parent: parent)
                    }
                    setSensitive(read, !c.isSigning && (handwritingCopy || handwritingOpen || canRead))
                    append(actions, read)
                }
            }
            append(actions, button(L10n.text(.file_remove)) { [weak self] in gtk_popover_popdown(popover.cast()); self?.controller.remove(id) })
            let title = label(item.url.lastPathComponent, wrap: true)
            let details = vbox(spacing: 4, [title, tags]); gtk_widget_set_hexpand(details, 1)
            if let error = item.error {
                append(details, label(error, classes: ["error"], wrap: true))
                if UserFacingError.explainsOffline(error) {
                    let help = button(L10n.text(.offline_help_action), classes: ["flat"]) { [weak self] in
                        if let parent = self?.window()?.widget { presentOfflineHelp(parent: parent) }
                    }
                    gtk_widget_set_halign(help, GTK_ALIGN_START)
                    append(details, help)
                }
            }
            let body = vbox(spacing: 8, [hbox(spacing: 8, [details, menu, remove])]); margins(body, 12)
            // After the choices for the new signature, so they are not read as part of an old one.
            if let reports = signaturePreviews[item.id]?.reports {
                append(body, existingSignatures(reports, certificate: c.signingCertificate, all: allSignatures.contains(id),
                                                showAll: { [weak self] in
                    self?.allSignatures.insert(id)
                    // Not from inside the button that the new list replaces.
                    onMain { self?.renderFiles() }
                }, open: { [weak self] index in
                    presentSignatureDetails(parent: self?.window()?.widget, report: reports[index], index: index, file: item.url)
                }))
            }
            let row = gtk_list_box_row_new()!; gtk_list_box_row_set_child(row.cast(), body)
            addClasses(row, ["file-row"])
            gtk_list_box_append(filesList.opaque, row)
        }
    }

    private func openCustomImage(_ item: SignItem, parent: UnsafeMutablePointer<GtkWindow>) {
        let directory = self.controller.identityCards
        guard let card = self.controller.signingCertificate else { return }
        func edit(_ images: RomanianCEIImages?) {
            guard let images, images.certificate.der == card.der,
                  self.controller.signingCertificate?.der == card.der,
                  let placement = try? images.signaturePlacement() else { return }
            var draft = item
            draft.signerCountry = .romania
            draft.stamp = placement
            presentPDFStampEditor(parent: parent, item: draft, holder: images.holder) {
                self.controller.setStamp($0, for: item.id, handwritingFrom: card.sha1Hex)
            }
        }
        if let images = directory.ceiImages, images.certificate.der == card.der, images.handwriting != nil {
            edit(images)
        } else if directory.hasCei(card.sha1Hex, .signature) {
            directory.unlockCei(card.sha1Hex, expected: card.der, completion: edit)
        } else {
            presentRomanianImages(parent: parent, controller: self.controller, account: card.sha1Hex)
        }
    }

    private func renderSteps() {
        clearBox(stepsBox)
        guard let current = controller.currentStep else {
            setVisible(stepsBox, false)
            return
        }
        setVisible(stepsBox, true)
        // The card that signs decides the steps: a Romanian card's strip has no timestamp.
        for step in UIStep.shown(for: controller.cardCountry) {
            let marker: Widget
            let state: String
            if step.rawValue < current.rawValue {
                marker = image("object-select-symbolic", classes: ["success"])
                state = "done"
            } else if step == current {
                marker = gtk_spinner_new()!
                gtk_spinner_start(marker.opaque)
                state = "active"
            } else {
                marker = image("radio-symbolic")
                state = "pending"
            }
            append(stepsBox, hbox(spacing: 6, classes: ["step", state], [marker, label(step.label)]))
            if step != .save { append(stepsBox, label(L10n.text(.ui_), classes: ["dim-label"])) }
        }
    }

    private func renderResults() {
        let signed = controller.lastSigned
        setVisible(resultGroup, !signed.isEmpty)
        setSensitive(clearResults, !controller.isSigning)
        let key = signed.map(\.path).joined(separator: "\n")
        guard key != resultKey else { return }
        resultKey = key
        clearList(resultList)
        for url in signed {
            let actions = DocumentActions(path: url.path, parent: window) { [weak self] in
                self?.onShowSignatures?(url.path)
            }
            let row = actionRow(title: url.lastPathComponent, subtitle: url.pathExtension.uppercased(),
                                icon: "object-select-symbolic", iconClasses: ["success"], suffix: [actions.controls])
            gtk_widget_set_tooltip_text(row, url.path)
            adw_action_row_set_activatable_widget(row.cast(), actions.reveal)
            gtk_list_box_row_set_activatable(row.cast(), 1)
            gtk_list_box_append(resultList.opaque, row)
        }
    }
}
