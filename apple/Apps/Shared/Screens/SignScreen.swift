import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import QuickLook

extension EnvironmentValues {
    /// Sign's review, help and detail sheets follow the card on the document.
    /// Settings and Browser keep their independent, shared selection.
    @Entry var documentSigningWorkspace = false
}
#endif

/// Mobile signing progresses from document choice to review and PIN, with one primary action.
struct SignScreen: View {
    var onOpenDocuments: () -> Void = {}
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var shortcutPDFOnly = false
    @State private var activeShortcutSelection: ShortcutNavigation.PDFSelection?
    @State private var shortcutNavigation = ShortcutNavigation.shared
    @State private var dropTargeted = false
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var windowSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var batchExpansion: Bool?
    @State private var hasVerticalRoom = false
    private var stackExpanded: Bool { batchExpansion ?? (windowSize == .regular && hasVerticalRoom) }
    @State private var batchStamp: SignItem?
    @State private var presentedSetting: MobileSettingsDestination?
    @State private var signedCertificate: Data?
    @State private var addDetailsFor: CardRecord?
    private var groupedFiles: Bool { model.signItems.count > 1 }
    private var signingHint: String {
        if model.signingMethod == .nfc { return L10n.text(.guided_next_nfc) }
        if model.waitingForHomeCard { return model.homeReaderInstruction }
        return model.status.canSign ? L10n.text(.guided_next_reader) : model.status.title
    }
    #else
    private var groupedFiles: Bool { false }
    #endif

    private func chooseDocuments() {
        if model.demoNotices.simulatedResults {
            model.addDemoInputs()
        } else {
            shortcutPDFOnly = false
            importing = true
        }
    }

    var body: some View {
        Group {
            #if os(iOS)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    resultContent
                    if model.signItems.isEmpty {
                        if model.lastSigned.isEmpty {
                            SigningCardChoice(signing: true, homeIdle: !importing && presentedSetting == nil &&
                                               shortcutNavigation.pendingPDFSelection == nil && shortcutNavigation.request == nil,
                                              shortWorkspace: windowSize == .regular && !hasVerticalRoom)
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.text(.guided_ready)).font(.largeTitle.bold())
                            Text(L10n.text(.guided_ready_body)).font(.body).foregroundStyle(.secondary)
                        }.accessibilityIdentifier("signing.nextStep")
                        documentContent
                        SigningCardChoice(compact: true, signing: true).frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: 560).padding(24).frame(maxWidth: .infinity)
            }
            .modifier(SignWorkspaceAlignment(centered: windowSize == .regular &&
                model.signItems.isEmpty && model.lastSigned.isEmpty))
            // A wide, short window (including Duo opened sideways) still needs
            // room for the method and card above the sticky Continue button.
            .onGeometryChange(for: Bool.self) { $0.size.height >= 720 } action: { hasVerticalRoom = $0 }
            .accessibilityIdentifier("signing.compactWorkspace")
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.signItems.isEmpty)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 10) {
                    if model.signItems.isEmpty {
                        Button { chooseDocuments() } label: {
                            Text(L10n.text(.guided_choose)).font(.headline).frame(maxWidth: .infinity, minHeight: 32)
                        }.buttonStyle(.borderedProminent).accessibilityIdentifier("sign.pickFiles")
                    } else {
                        Text(signingHint)
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        signButton
                    }
                }.controlSize(.large).buttonBorderShape(.capsule).tint(Theme.brand)
                    .frame(maxWidth: 560).padding(.horizontal, 24).padding(.vertical, 12)
                    .frame(maxWidth: .infinity).background(Color(uiColor: .systemGroupedBackground))
            }
            // Home has no text input. A keyboard inset left by another screen must
            // not lift the document button over the card when the iPad rotates.
            .ignoresSafeArea(.keyboard, edges: model.signItems.isEmpty && model.lastSigned.isEmpty ? .bottom : [])
            .background { Color(uiColor: .systemGroupedBackground).ignoresSafeArea() }
            #else
            ScrollView {
                VStack(spacing: 24) {
                    // The card is in a reader on this Mac or with a paired phone; the toolbar chooses (PS-05).
                    if !model.showsOnlySignedDocuments {
                        if model.cardIsOnPhone {
                            PhoneSignerPanel()
                        } else {
                            CardSelector(size: .large, home: true)
                        }
                    }
                    resultContent
                    if !model.showsOnlySignedDocuments { documentContent }
                }
                .frame(maxWidth: 680)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("signing.workspace")
            .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                if !model.signItems.isEmpty {
                    signButton
                        .controlSize(.large)
                        .buttonBorderShape(.capsule)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                }
            }
            #endif
        }
        #if os(iOS)
        // Keep the workspace height stable on short and landscape displays.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(model.signItems.isEmpty ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !model.signItems.isEmpty, model.documentCertificate != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { presentedSetting = .details } label: {
                        Label(L10n.text(.ui_signing_certificate), systemImage: "checkmark.seal")
                    }
                    .accessibilityLabel(L10n.text(model.documentCertificate?.isUSBToken == true ? .token_details : .card_details_title))
                    .accessibilityIdentifier("sign.cardDetails")
                }
            }
        }
        .sheet(item: $presentedSetting) { MobileSettingsSheet(destination: $0, identitySource: .nfc) }
        .sheet(item: $addDetailsFor) { card in
            MobileSettingsSheet(destination: .identity, identitySource: .read(expected: card.id))
        }
        #else
        .navigationTitle(L10n.text(.ui_sign))
        #endif
        #if os(iOS)
        .environment(\.documentSigningWorkspace, true)
        #endif
        .onDrop(of: [.fileURL, .pdf, .xml, .data, .item], isTargeted: $dropTargeted) { providers in
            guard !model.demoMode else { model.rejectDemoInput(); return false }
            Task { model.addFiles(await DroppedDocumentLoader.load(providers)) }
            return !providers.isEmpty
        }
        .task(id: "\(shortcutNavigation.pendingPDFSelection?.id.uuidString ?? "none")-\(importing)") {
            guard !importing else { return }
            guard shortcutNavigation.pendingPDFSelection?.purpose == .prepareSigning else { return }
            // Present after the destination is mounted, including a cold Siri launch.
            await Task.yield()
            guard !Task.isCancelled, !importing,
                  shortcutNavigation.pendingPDFSelection?.purpose == .prepareSigning else { return }
            activeShortcutSelection = shortcutNavigation.pendingPDFSelection
            shortcutPDFOnly = true
            importing = true
            shortcutNavigation.pendingPDFSelection = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: shortcutPDFOnly ? [.pdf] : [.item], allowsMultipleSelection: !shortcutPDFOnly, onCompletion: { result in
            let selection = activeShortcutSelection
            activeShortcutSelection = nil
            if let selection, selection.waitsForIntent {
                let selectedURL = result.flatMap { urls -> Result<URL, Error> in
                    guard let url = urls.first else { return .failure(CancellationError()) }
                    return .success(url)
                }
                shortcutNavigation.finishPDFSelection(id: selection.id, result: selectedURL)
                return
            }
            if let selection, !shortcutNavigation.isCurrentSelection(selection.id) { return }
            if case .success(let urls) = result { model.addFiles(urls) }
        }, onCancellation: {
            if let selection = activeShortcutSelection, selection.waitsForIntent {
                shortcutNavigation.finishPDFSelection(id: selection.id, result: .failure(CancellationError()))
            }
            activeShortcutSelection = nil
        })
    }

    private var shortViewport: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    private var visibleFiles: [SignItem] {
        #if os(iOS)
        if groupedFiles && !stackExpanded && !model.signItems.contains(where: { $0.signingError != nil }) { return [] }
        #endif
        return model.signItems
    }

    #if os(iOS)
    private func removeFileGroup() {
        guard model.currentStep == nil else { return }
        batchStamp = nil
        model.signItems.removeAll()
        batchExpansion = nil
    }

    private var fileStackHeader: some View {
        SwipeFileRow(onRemove: removeFileGroup, removeLabel: L10n.text(.batch_remove), enabled: model.currentStep == nil) {
            fileStackContent
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .background {
            RoundedRectangle(cornerRadius: 12).fill(.quaternary).padding(.horizontal, 6).offset(y: 6)
        }
        .padding(.bottom, 6)
    }

    private var fileStackContent: some View {
        HStack(spacing: 12) {
            Button { withAnimation { batchExpansion = !stackExpanded } } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc.on.doc").font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(model.signItems.count) \(L10n.text(.batch_files))").font(.headline)
                        Text(Set(model.signItems.map { $0.format.available(for: model.cardCountry) }).count == 1
                             ? model.signItems[0].format.available(for: model.cardCountry).label : L10n.text(.batch_mixed))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(L10n.text(stackExpanded ? .batch_collapse : .batch_expand)).font(.caption)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: stackExpanded ? "chevron.up" : "chevron.down").font(.caption)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text(stackExpanded ? .batch_collapse : .batch_expand))
            .accessibilityIdentifier("sign.expandBatch")
            Menu {
                Button { chooseDocuments() } label: {
                    Label(L10n.text(.guided_add), systemImage: "plus")
                }.accessibilityIdentifier("sign.addFiles")
                Divider()
                Section(L10n.text(.batch_options)) {
                    Button(L10n.text(.batch_automatic)) {
                        for i in model.signItems.indices { model.signItems[i].format = .automatic(for: model.signItems[i].url, country: model.cardCountry) }
                    }
                    ForEach(SignFormat.allCases.filter { format in model.signItems.allSatisfy { SignFormat.choices(for: $0.url, country: model.cardCountry).contains(format) } }) { format in
                        Button(format.label) {
                            for i in model.signItems.indices { model.signItems[i].format = format }
                        }.accessibilityIdentifier("sign.format." + format.rawValue)
                    }
                }
                if let source = model.signItems.first(where: { $0.format.xades == nil }) {
                    Button { batchStamp = source } label: { Label(L10n.text(.batch_stamp), systemImage: "signature") }
                }
                Divider()
                Button(L10n.text(.batch_remove), role: .destructive, action: removeFileGroup)
            } label: {
                #if os(iOS)
                Image(systemName: "ellipsis").nativeButtonIconFrame()
                #else
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                #endif
            }
                #if os(iOS)
                .nativeButtonStyle(.automatic)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                #endif
                .accessibilityLabel(L10n.text(.batch_options))
                .accessibilityIdentifier("sign.batchOptions")
                .disabled(model.currentStep != nil)
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.22)))
        .sheet(item: $batchStamp) { source in
            PDFStampEditor(url: source.url, initial: source.stamp, holder: model.documentCertificate?.holder ?? "", save: { value in
                guard model.currentStep == nil else { return }
                model.signItems.stampEveryPDF(value, placedOn: source.id)
            }, requester: L10n.text(.batch_stamp))
        }
    }
    #endif

    /// Shared hierarchy for desktop and wide mobile: selected documents, then a standalone drop target.
    /// Explicit pane padding makes the divider gutter equal to the outer gutter on foldable displays.
    private var documentContent: some View {
        return VStack(alignment: .leading, spacing: shortViewport ? 8 : 16) {
            if !model.signItems.isEmpty {
                #if os(macOS)
                if !shortViewport { Text(L10n.text(.ui_documents)).font(.headline).foregroundStyle(.secondary) }
                #endif
                #if os(iOS)
                if groupedFiles { fileStackHeader }
                #endif
                VStack(spacing: 8) {
                    ForEach(visibleFiles) { item in
                        #if os(iOS)
                        SwipeFileRow(onRemove: { if model.currentStep == nil { model.remove(item) } }) {
                            DocumentRow(item: item, onAddDocument: { chooseDocuments() }).padding(12)
                        }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.22), lineWidth: 1))
                        #else
                        DocumentRow(item: item).padding(12)
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.22), lineWidth: 1))
                        #endif
                    }
                }
            }
            #if os(macOS)
            DropZone(compact: !model.signItems.isEmpty || shortViewport, short: shortViewport, targeted: dropTargeted) { chooseDocuments() }
            #endif
            #if os(macOS)
            if !model.signItems.isEmpty {
                Text(L10n.text(.ui_pades_signs_inside_the_pdf_xades_creates_a_separate_xml_file_sha_256_algorithm))
                    .font(.caption).foregroundStyle(.secondary)
            }
            #endif
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var resultContent: some View {
        if let step = model.currentStep { StepProgressView(current: step).frame(maxWidth: .infinity) }
        if let error = model.lastError, !model.signItems.contains(where: { $0.signingError == error.message }) {
            Label {
                VStack(alignment: .leading) {
                    Text(error.message).fontWeight(.semibold)
                    if !error.recovery.isEmpty { Text(error.recovery).font(.callout).foregroundStyle(.secondary) }
                    if error.needsInternet { OfflineSigningHelpButton() }
                }
            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
        }
        if !model.lastSigned.isEmpty {
            #if os(iOS)
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label(L10n.text(model.demoNotices.simulatedResults ? .demo_simulation_complete : .saved_signed), systemImage: "checkmark.circle.fill")
                        .font(.headline).foregroundStyle(.green)
                    Spacer(minLength: 8)
                    Button {
                        signedCertificate = nil
                        model.lastSigned = []
                    } label: {
                        #if os(iOS)
                        Image(systemName: "xmark").nativeButtonIconFrame()
                        #else
                        Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary).frame(width: 44, height: 44)
                        #endif
                    }
                        #if os(iOS)
                        .nativeButtonStyle()
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        #endif
                        .accessibilityLabel(L10n.text(.results_clear))
                        .accessibilityIdentifier("sign.clearResults")
                        .disabled(model.currentStep != nil)
                }
                ForEach(model.lastSigned, id: \.self) { url in
                    SignedRow(url: url)
                        .padding(12)
                        .background(.background, in: RoundedRectangle(cornerRadius: 12))
                }
                Text(L10n.text(.results_hint)).font(.footnote).foregroundStyle(.secondary)
                Button(action: onOpenDocuments) {
                    Label(L10n.text(.results_documents), systemImage: "folder")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }.nativeButtonStyle()
                if let card = signedCardWithoutDetails {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.text(.mobile_signed_card_hint))
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { addDetailsFor = card } label: {
                            Text(L10n.text(.mobile_signed_card_add))
                                .font(.subheadline.weight(.medium))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("sign.addCardDetails")
                    }
                }
            }
            .padding(16)
            .background(Color.green.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.green.opacity(0.18)))
            #else
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(L10n.text(model.demoNotices.simulatedResults ? .demo_simulation_complete : .saved_signed), systemImage: "checkmark.circle.fill")
                        .font(.headline).foregroundStyle(Theme.success)
                    Spacer(minLength: 8)
                    Button { model.lastSigned = [] } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .background(.primary.opacity(0.07), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.text(.results_clear))
                    .accessibilityLabel(L10n.text(.results_clear))
                    .accessibilityIdentifier("sign.clearResults")
                    .disabled(model.currentStep != nil)
                }
                ForEach(model.lastSigned, id: \.self) { url in SignedRow(url: url) }
                HStack {
                    Text(L10n.text(.results_hint)).font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button(action: onOpenDocuments) {
                        Label(L10n.text(.results_documents), systemImage: "folder")
                    }
                    .accessibilityIdentifier("sign.openDocuments")
                }
            }
            .padding(16)
            .background(Theme.success.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.success.opacity(0.2)))
            #endif
        }
    }

    private var canSign: Bool { model.canSignDocuments }

    #if os(iOS)
    private var signedCardWithoutDetails: CardRecord? {
        guard let signedCertificate, !model.demoMode, !model.identityOffline,
              model.documentCertificate?.der == signedCertificate,
              model.signItems.isEmpty, model.lastError == nil, model.canChangeSigningMethod else { return nil }
        return model.registeredCards.first { $0.certificateDER == signedCertificate && $0.documentAccounts.isEmpty }
    }
    #endif

    private var signActionTitle: String {
        model.signItems.count > 1 ? L10n.text(.ui_sign_count_documents, model.signItems.count) : L10n.text(.ui_sign)
    }

    @ViewBuilder private var signButton: some View {
        let button = Button {
            Task {
                #if os(iOS)
                signedCertificate = nil
                let requestedCount = canSign && !model.demoMode ? model.signItems.count : 0
                let method = model.signingMethod
                let selectedCertificate = model.documentCertificate?.der
                #endif
                await model.signAll()
                #if os(iOS)
                // NFC may identify a new card while signing. A reader can instead
                // switch to another card when pending device changes are applied.
                if requestedCount > 0, model.lastSigned.count == requestedCount,
                   model.signItems.isEmpty, model.lastError == nil, model.signingMethod == method,
                   let certificate = model.documentCertificate?.der,
                   method == .nfc || selectedCertificate == certificate {
                    signedCertificate = certificate
                }
                #endif
            }
        } label: {
            #if os(iOS)
            Label(L10n.text(.guided_continue), systemImage: "arrow.right")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 32)
            #else
            Label(signActionTitle, systemImage: "signature")
                .labelStyle(.titleAndIcon)
                .frame(minWidth: 120, minHeight: 32)
            #endif
        }
        // One native style owns enabled, pressed and disabled rendering on each platform.
        styled(button.nativeButtonStyle(.prominent))
    }

    private func styled(_ button: some View) -> some View {
        button.accessibilityIdentifier("sign.submit")
            #if os(iOS)
            .accessibilityLabel(L10n.text(.guided_continue))
            .accessibilityValue(signActionTitle)
            #else
            .accessibilityLabel(signActionTitle)
            #endif
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSign)
            .help(Text(L10n.text(.ui_sign_the_documents_with_the_selected_card)))
    }
}


#if os(iOS)
/// Center the starting card in tall windows. Keep the top of a long form
/// reachable when the user resizes the window or increases the text size.
private struct SignWorkspaceAlignment: ViewModifier {
    let centered: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.defaultScrollAnchor(centered ? .center : .top, for: .alignment)
        } else {
            content
        }
    }
}
#endif
