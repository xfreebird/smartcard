import SwiftUI
import PDFKit
import MoldSignKit

/// Reads a private in-memory copy; never writes or flattens the source PDF.
struct PDFStampEditor: View {
    private enum Source {
        case file(URL, save: (PDFStampPlacement?) -> Void)
        #if os(macOS)
        case review(Data, filename: String, changed: (Bool, PDFStampPlacement?) -> Void)
        #endif
    }
    private let source: Source
    let initial: PDFStampPlacement?
    let holder: String
    let country: CardCountry
    private var ceiModel: AppModel?
    @State private var askingForImages = false
    @State private var previousLook: PDFStampPlacement?
    var onCancel: (() -> Void)? = nil
    var requester: String? = nil
    var onBatch: ((PDFStampPlacement?) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    /// The placement and where the stamp stands on each page (`StampEditing` holds the rules).
    @State private var editing = StampEditing()
    @State private var document: PDFDocument?
    @State private var error: String?
    @State private var enabled = true
    @State private var answered = false
    @State private var applyToQueue = false
    @State private var resizeStart: PDFStampRect?
    @State private var moveStart: PDFStampRect?
    @State private var visiblePage: Int? = 0
    /// "Chosen pages": a list like 1, 3, 5-7 instead of one page or all of them.
    @State private var chosen = false
    @State private var pagesText = ""
    /// The stamp as the signing code draws it; nil until drawn, or when the picture cannot be used.
    @State private var artwork: Image?
    @State private var showsLook = false

    init(url: URL, initial: PDFStampPlacement?, holder: String, save: @escaping (PDFStampPlacement?) -> Void,
         onCancel: (() -> Void)? = nil, requester: String? = nil, onBatch: ((PDFStampPlacement?) -> Void)? = nil,
         country: CardCountry = .moldova, ceiModel: AppModel? = nil) {
        self.ceiModel = ceiModel
        source = .file(url, save: save)
        self.initial = initial
        self.holder = holder
        self.country = country
        self.onCancel = onCancel
        self.requester = requester
        self.onBatch = onBatch
    }

    #if os(macOS)
    @State private var reviewImage: Image?
    @State private var renderedKey: String?
    @State private var zoom: CGFloat = 1

    init(reviewData: Data, filename: String, initial: PDFStampPlacement, holder: String, stampEnabled: Bool = true,
         country: CardCountry = .moldova, onReviewChange: @escaping (Bool, PDFStampPlacement?) -> Void) {
        source = .review(reviewData, filename: filename, changed: onReviewChange)
        self.initial = initial
        self.holder = holder
        self.country = country
        _enabled = State(initialValue: stampEnabled)
        _editing = State(initialValue: StampEditing(initial))
    }
    #endif

    private var placement: PDFStampPlacement {
        get { editing.placement }
        nonmutating set { editing.placement = newValue }
    }
    private var pageCount: Int { document?.pageCount ?? 0 }
    private var chosenPages: [Int]? { PDFStampPages.parse(pagesText, pageCount: pageCount) }
    private var listsPages: Bool { enabled && chosen && !placement.allPages }
    /// The stamp is on more than one page, so each page can have a place of its own.
    private var stampsSeveralPages: Bool {
        enabled && editing.stampsSeveralPages(listed: listsPages ? chosenPages : nil, pageCount: pageCount)
    }
    private var samePlace: Binding<Bool> {
        Binding(get: { !editing.ownPlaces }, set: { editing.setSamePlace($0, pageInView: pageWorkedOn) })
    }
    private var moveHint: String {
        if placement.isHandwritten { return L10n.text(.ro_move_handwriting) }
        return L10n.text(stampsSeveralPages && editing.ownPlaces ? .stamp_own_place_hint : .stamp_move_hint)
    }

    @ViewBuilder private var samePlaceSwitch: some View {
        if stampsSeveralPages {
            Toggle(L10n.text(.stamp_same_place), isOn: samePlace)
                #if os(macOS)
                .toggleStyle(.switch)
                #else
                .font(.subheadline).frame(minHeight: 44)
                #endif
                .accessibilityIdentifier("stamp.samePlace")
            #if os(macOS)
            // Every page is in the window's scroll, and the page worked on last can be out of sight: the
            // switch says whose place it will give to every page before it is turned on.
            if editing.ownPlaces {
                Text(L10n.text(.stamp_same_place_source, pageWorkedOn + 1)).font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("stamp.samePlaceSource")
            }
            #endif
        }
    }

    /// The page whose place every page takes when they share one again: the page worked on, or the first
    /// page of the list when that one is not in it.
    private var pageWorkedOn: Int {
        #if os(macOS)
        // Reviewing a page never moves a stamp. An explicit request to share its place does.
        if case .review = source, let visiblePage, shows(visiblePage) { return visiblePage }
        #endif
        return editing.pageWorkedOn(listed: listsPages ? chosenPages : nil)
    }

    private func shows(_ index: Int) -> Bool {
        if placement.allPages { return true }
        if chosen { return chosenPages?.contains(index) == true }
        return index == placement.page
    }

    /// The page being worked on. With a list of pages, touching a page that is not in it adds it.
    private func focus(_ index: Int) {
        placement.page = index
        guard listsPages, var pages = chosenPages, !pages.contains(index) else { return }
        pages.append(index)
        pagesText = PDFStampPages.text(pages)
    }

    /// Brings the page of the stamp into view once the pages are laid out.
    private func showSavedPage(_ scroll: ScrollViewProxy) {
        let page = min(max(placement.page, 0), max(pageCount - 1, 0))
        DispatchQueue.main.async {
            scroll.scrollTo(page, anchor: .top)
            visiblePage = page
        }
    }

    private var availableInk: RomanianCEIImages? {
        guard let model = ceiModel, let card = model.romanianCard, let images = model.romanianImages,
              images.certificate.der == card.der, images.handwriting != nil else { return nil }
        return images
    }

    @ViewBuilder private var customImages: some View {
        if country == .romania, let model = ceiModel, let card = model.romanianCard {
            if placement.isHandwritten {
                Button(L10n.text(.stamp_title)) {
                    var normal = previousLook ?? PDFStampPlacement(emblem: .none)
                    normal.country = .romania
                    normal.language = editorLanguage
                    normal.page = placement.page
                    normal.documentSHA256 = placement.documentSHA256
                    editing = StampEditing(normal)
                }.buttonStyle(.borderless)
            } else {
                Button {
                    if let availableInk { useInk(availableInk) }
                    else {
                        showsLook = false
                        askingForImages = true
                    }
                } label: {
                    Label(L10n.text(.ro_handwriting), systemImage: "signature")
                }.buttonStyle(.borderless)
                    .disabled(availableInk == nil && !model.hasRomanianCopy(.signature, card.der) && !model.canReadRomanianImages)
                    .accessibilityIdentifier("stamp.handwriting")
            }
        }
    }

    private func useInk(_ images: RomanianCEIImages) {
        guard var ink = try? images.signaturePlacement(), document != nil else { return }
        previousLook = placement
        ink.page = placement.page
        ink.place = placement.place(on: placement.page)
        ink.language = editorLanguage
        ink.documentSHA256 = placement.documentSHA256
        editing = StampEditing(ink)
        chosen = false
        applyToQueue = false
        showsLook = false
    }

    private var canSave: Bool {
        !enabled || (document != nil && (!listsPages || chosenPages != nil) && (!placement.isHandwritten || (artwork != nil && availableInk != nil)))
    }

    private func finish() {
        guard case .file(_, let save) = source else { return }
        answered = true
        var value: PDFStampPlacement?
        if enabled {
            let stamp = editing.saved(listed: listsPages ? chosenPages : nil)
            // The signature image of a card belongs to one document. It is never the remembered look.
            if !stamp.isHandwritten { StampPreferences.remember(stamp) }
            value = stamp
        }
        save(value)
        if applyToQueue && value?.isHandwritten != true { onBatch?(value) }
        dismiss()
    }

    @ViewBuilder private var pagesField: some View {
        TextField(L10n.text(.stamp_pages_hint), text: $pagesText)
            .textFieldStyle(.roundedBorder)
            #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
            #endif
            .accessibilityLabel(L10n.text(.stamp_chosen_pages))
            .accessibilityIdentifier("stamp.pages")
        if chosenPages == nil {
            Text(L10n.text(.stamp_pages_invalid, pageCount)).font(.footnote).foregroundStyle(.red)
                .accessibilityIdentifier("stamp.pages.invalid")
        }
    }

    var body: some View {
        Group {
        #if os(macOS)
            switch source {
            case .file(let url, _): desktopEditor(url: url)
            case .review(let data, let filename, let changed):
                reviewEditor(filename: filename)
                    .onChange(of: reviewState, initial: true) { _, state in
                        changed(state.ready, state.ready && enabled ? editing.saved(listed: listsPages ? chosenPages : nil) : nil)
                    }
                    .task { await loadReview(data) }
            }
        #else
        NavigationStack {
            VStack(spacing: 0) {
                if let requester { Text(requester).font(.callout).foregroundStyle(.secondary).padding(.horizontal) }
                if let document, document.pageCount > 0 {
                    GeometryReader { geometry in
                        ScrollViewReader { scroll in
                            ScrollView(.vertical) {
                                LazyVStack(spacing: 0) {
                                    ForEach(0..<document.pageCount, id: \.self) { index in
                                        if let page = document.page(at: index) {
                                            preview(page, pageIndex: index)
                                                .padding(12)
                                                .frame(width: geometry.size.width, height: geometry.size.height)
                                                .id(index)
                                        }
                                    }
                                }.scrollTargetLayout()
                            }
                            .scrollTargetBehavior(.paging)
                            .scrollPosition(id: $visiblePage)
                            .onChange(of: visiblePage) { _, page in
                                if let page { placement.page = page }
                            }
                            // The list appears at its first page whatever `visiblePage` already says: a stamp
                            // saved on page 2 opened on page 1, which has no stamp, under the words "Page 2".
                            .onAppear { showSavedPage(scroll) }
                        }
                    }.background(.gray.opacity(0.06))
                    VStack(spacing: 4) {
                        HStack(spacing: 24) {
                            Button { withAnimation { visiblePage = max(0, placement.page - 1) } } label: {
                                #if os(iOS)
                                Image(systemName: "chevron.left").font(.title3.weight(.semibold)).nativeButtonIconFrame(legacySize: 48)
                                #else
                                Image(systemName: "chevron.left").font(.title3.weight(.semibold)).frame(width: 48, height: 48)
                                    .background(placement.page == 0 ? Color.secondary.opacity(0.12) : Color.accentColor.opacity(0.12), in: Circle())
                                #endif
                            }.disabled(placement.page == 0).accessibilityLabel(L10n.text(.stamp_previous_page))
                            Text("\(L10n.text(.stamp_page_label)) \(placement.page + 1) / \(document.pageCount)").monospacedDigit()
                            Button { withAnimation { visiblePage = min(document.pageCount - 1, placement.page + 1) } } label: {
                                #if os(iOS)
                                Image(systemName: "chevron.right").font(.title3.weight(.semibold)).nativeButtonIconFrame(legacySize: 48)
                                #else
                                Image(systemName: "chevron.right").font(.title3.weight(.semibold)).frame(width: 48, height: 48)
                                    .background(placement.page + 1 >= document.pageCount ? Color.secondary.opacity(0.12) : Color.accentColor.opacity(0.12), in: Circle())
                                #endif
                            }.disabled(placement.page + 1 >= document.pageCount).accessibilityLabel(L10n.text(.stamp_next_page))
                        }
                            #if os(iOS)
                            .nativeButtonStyle(.borderless).buttonBorderShape(.circle).controlSize(.large)
                            #else
                            .buttonStyle(.plain)
                            #endif
                            .frame(maxWidth: .infinity).padding(.top, 12)
                        if placement.isHandwritten {
                            Toggle(L10n.text(.ro_handwriting), isOn: $enabled)
                            customImages
                        } else {
                            Picker(L10n.text(.stamp_visible), selection: Binding(
                                get: { !enabled ? 0 : placement.allPages ? 2 : chosen ? 3 : 1 },
                                set: { mode in
                                    enabled = mode != 0
                                    guard mode != 0 else { return }
                                    placement.allPages = mode == 2
                                    chosen = mode == 3
                                    if mode == 1 { editing.keepOnePage() }
                                    if chosen, chosenPages == nil { pagesText = "\(placement.page + 1)" }
                                }
                            )) {
                                Text(L10n.text(.stamp_off)).tag(0)
                                Text(L10n.text(.stamp_single)).tag(1)
                                Text(L10n.text(.stamp_every)).tag(2)
                                Text(L10n.text(.stamp_chosen)).tag(3)
                            }.pickerStyle(.segmented).padding(.vertical, 8).accessibilityIdentifier("stamp.mode")
                            if listsPages { pagesField }
                            samePlaceSwitch
                            if stampsSeveralPages, editing.ownPlaces {
                                Text(moveHint).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityIdentifier("stamp.ownPlaceHint")
                            }
                            if enabled {
                                Button { showsLook = true } label: {
                                    Label(L10n.text(.stamp_options), systemImage: "slider.horizontal.3").frame(maxWidth: .infinity, minHeight: 44)
                                }.accessibilityIdentifier("stamp.look")
                            }
                            if onBatch != nil {
                                Divider()
                                Toggle(L10n.text(.stamp_queue), isOn: $applyToQueue).font(.subheadline).frame(minHeight: 44)
                            }
                        }
                    }.padding(.horizontal, 20).padding(.bottom, 8).background(.regularMaterial)
                } else if let error { Text(error).foregroundStyle(.red).padding() }
                else { ProgressView() }
            }
            .navigationTitle(L10n.text(placement.isHandwritten ? .ui_signature : .stamp_title))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L10n.text(.ui_cancel)) { answered = true; onCancel?(); dismiss() }.accessibilityIdentifier("stamp.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(.stamp_save)) { finish() }.disabled(!canSave)
                }
            }
            .sheet(isPresented: $showsLook) {
                NavigationStack {
                    Form {
                        if country == .romania && ceiModel != nil {
                            Section(L10n.text(.ro_custom)) { customImages }
                        }
                        StampLookOptions(placement: $editing.placement)
                    }
                        .navigationTitle(L10n.text(.stamp_options))
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(L10n.text(.ui_done)) { showsLook = false }.accessibilityIdentifier("stamp.look.done")
                            }
                        }
                }.presentationDetents([.medium, .large])
            }
        }
        #endif
        }
        .task(id: StampPreview.key(placement, holder: holder)) {
            // Drawn off the main thread: the font and the picture make it a few hundred kilobytes.
            let current = placement, name = holder
            let bitmap = await Task.detached(priority: .userInitiated) { StampPreview.bitmap(current, holder: name) }.value
            guard !Task.isCancelled else { return }
            artwork = bitmap.map { Image(decorative: $0.image, scale: 4) }
            #if os(macOS)
            if case .review = source { renderedKey = StampPreview.key(current, holder: name) }
            #endif
        }
        .sheet(isPresented: $askingForImages, onDismiss: {
            if let availableInk { useInk(availableInk) }
        }) {
            if let ceiModel { RomanianImagesSheet(automaticUnlock: true).environment(ceiModel) }
        }
        .onChange(of: availableInk?.handwriting) { _, ink in
            if ink == nil && placement.isHandwritten { dismiss() }
        }
        .onDisappear { if !answered { onCancel?() } }
        .task {
            guard case .file(let url, _) = source else { return }
            if let initial {
                editing = StampEditing(initial)
                if !initial.allPages, !initial.otherPages.isEmpty {
                    chosen = true
                    pagesText = PDFStampPages.text(initial.stampedPages(pageCount: 0))
                }
            } else {
                var fresh = PDFStampPlacement()
                StampPreferences.apply(to: &fresh)
                placement = fresh
            }
            placement.language = editorLanguage
            placement.country = country
            if country == .romania {
                if placement.emblem == .coatOfArms { placement.emblem = .none }
                placement.reason = (placement.reason ?? .standard).forCountry(.romania, language: editorLanguage)
            }
            visiblePage = placement.page
            enabled = true
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                // Keep a width-based template for single pages, copies and batch reuse.
                placement.preservesArtworkAspectRatio = true
                placement = placement.bound(to: data)
                document = pdf
            } catch { self.error = error.localizedDescription }
        }
    }

    private var editorLanguage: PDFStampLanguage {
        let preference = AppPreferencesStore.defaults.string(forKey: "appLanguage") ?? "system"
        return PDFStampLanguage(localeIdentifier: preference == "system" ? (Locale.preferredLanguages.first ?? "ro") : preference)
    }

    #if os(macOS)
    /// The request owns its bytes and decision. Neither a pending drawing nor an invalid list can
    /// leave the previous placement approved. An explicit "off" still requires a readable preview.
    private struct ReviewState: Equatable {
        let ready: Bool
        let enabled: Bool
        let editing: StampEditing
        let chosen: Bool
        let pagesText: String
    }

    private var currentArtwork: Bool { renderedKey == StampPreview.key(placement, holder: holder) }

    private var reviewState: ReviewState {
        let readable = document != nil && error == nil && reviewImage != nil
        let ready = readable && (!enabled || (canSave && currentArtwork && artwork != nil))
        return ReviewState(ready: ready, enabled: enabled, editing: editing, chosen: chosen, pagesText: pagesText)
    }

    private static func displayedSize(_ page: PDFPage) -> CGSize {
        let size = page.bounds(for: .cropBox).size
        return page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    /// Reject discrepancies rather than moving a proposed signature onto a different page.
    private func loadReview(_ data: Data) async {
        guard let initial else { return }
        let (sizes, bound) = await Task.detached(priority: .userInitiated) {
            (PDFStampDocument.pageSizes(data), initial.bound(to: data))
        }.value
        guard !Task.isCancelled else { return }
        guard let sizes, !sizes.isEmpty, let pdf = PDFDocument(data: data), !pdf.isLocked,
              sizes.count == pdf.pageCount, initial.documentSHA256 == nil || initial.documentSHA256 == bound.documentSHA256,
              sizes.indices.contains(initial.page), initial.otherPages.allSatisfy(sizes.indices.contains),
              Self.fitsPage(initial.place),
              initial.pagePlaces.allSatisfy({ sizes.indices.contains($0.key) && Self.fitsPage($0.value) }) else {
            error = L10n.text(.stamp_unavailable)
            return
        }
        for (index, expected) in sizes.enumerated() {
            if index.isMultiple(of: 32) { await Task.yield() }
            guard !Task.isCancelled else { return }
            guard let page = pdf.page(at: index), page.rotation.isMultiple(of: 90),
                  Self.matches(Self.displayedSize(page), expected) else {
                error = L10n.text(.stamp_unavailable)
                return
            }
        }
        editing = StampEditing(bound)
        placement.language = editorLanguage
        placement.preservesArtworkAspectRatio = true
        chosen = !bound.allPages && !bound.otherPages.isEmpty
        if chosen { pagesText = PDFStampPages.text(bound.stampedPages(pageCount: sizes.count)) }
        document = pdf
        showReviewPage(bound.page)
    }

    private static func fitsPage(_ box: PDFStampRect) -> Bool {
        box.x >= 0 && box.y >= 0 && box.width > 0 && box.height > 0 &&
            box.x + box.width <= 1.000001 && box.y + box.height <= 1.000001
    }

    private static func matches(_ size: CGSize, _ expected: (width: Double, height: Double)) -> Bool {
        func matches(_ value: Double, _ target: Double) -> Bool {
            value.isFinite && target.isFinite && value > 0 && target > 0 &&
                abs(value - target) <= min(0.01, target * 0.0001)
        }
        return matches(size.width, expected.width) && matches(size.height, expected.height)
            && bitmapSize(size) != nil
    }

    private static func bitmapSize(_ size: CGSize) -> CGSize? {
        let scale = 2048 / max(size.width, size.height)
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        guard scale.isFinite, target.width >= 1, target.height >= 1 else { return nil }
        return target
    }

    /// Keep one bounded page bitmap. Changing position or resizing the window only redraws the overlay.
    private func showReviewPage(_ index: Int) {
        guard let page = document?.page(at: index), let target = Self.bitmapSize(Self.displayedSize(page)) else {
            error = L10n.text(.stamp_unavailable)
            return
        }
        let image = page.thumbnail(of: target, for: .cropBox)
        guard image.isValid else { error = L10n.text(.stamp_unavailable); return }
        reviewImage = Image(nsImage: image)
        visiblePage = index
    }

    @ViewBuilder private func reviewEditor(filename: String) -> some View {
        if let error {
            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let document, let index = visiblePage, let image = reviewImage, let page = document.page(at: index) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    GeometryReader { proxy in
                        let size = Self.displayedSize(page)
                        let fit = min(max(1, proxy.size.width - 32) / size.width,
                                      max(1, proxy.size.height - 32) / size.height)
                        ScrollView([.horizontal, .vertical]) {
                            preview(page, pageIndex: index, image: image)
                                .frame(width: size.width * fit * zoom, height: size.height * fit * zoom)
                                .background(.white).shadow(color: .black.opacity(0.14), radius: 4, y: 1)
                                .padding(16)
                                .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                        }
                        .defaultScrollAnchor(.center)
                        .id(index)
                        .accessibilityLabel(filename)
                    }.background(.quaternary.opacity(0.55))
                    Divider()
                    reviewNavigation(index: index)
                }
                Divider()
                reviewInspector.frame(width: 360)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func reviewNavigation(index: Int) -> some View {
        HStack(spacing: 10) {
            if pageCount > 1 {
                control(.stamp_previous_page, "chevron.left", "previous") { showReviewPage(index - 1) }
                    .disabled(index == 0)
            }
            Text(L10n.text(.automation_mcp_pages, Int64(index + 1), Int64(pageCount))).monospacedDigit()
            if pageCount > 1 {
                control(.stamp_next_page, "chevron.right", "next") { showReviewPage(index + 1) }
                    .disabled(index + 1 >= pageCount)
            }
            if enabled && shows(index) {
                Image(systemName: "seal").foregroundStyle(Color.accentColor)
                    .accessibilityLabel(L10n.text(.stamp_title))
            }
            Spacer()
            control(.automation_mcp_zoom_out, "minus.magnifyingglass", "zoomOut") { zoom = max(0.5, zoom / 1.25) }
                .disabled(zoom <= 0.5)
            control(.automation_mcp_zoom_in, "plus.magnifyingglass", "zoomIn") { zoom = min(4, zoom * 1.25) }
                .disabled(zoom >= 4)
            control(.automation_mcp_fit, "arrow.up.left.and.arrow.down.right", "fit") { zoom = 1 }
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
    }

    private func control(_ key: L10n.Key, _ symbol: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).accessibilityLabel(L10n.text(key)).help(L10n.text(key))
        .accessibilityIdentifier("mcp.review.\(id)")
    }

    private var reviewInspector: some View {
        Form {
            Toggle(L10n.text(.stamp_visible), isOn: $enabled)
                .toggleStyle(.switch).accessibilityIdentifier("stamp.visible")
            if enabled {
                Section {
                    desktopScope
                    if !placement.allPages && !chosen && visiblePage != placement.page {
                        Button { showReviewPage(placement.page) } label: {
                            Label("\(L10n.text(.stamp_page_label)) \(placement.page + 1)", systemImage: "arrow.uturn.backward")
                        }
                    }
                } footer: {
                    Text(moveHint)
                }
                Section {
                    SignatureReasonPicker(reason: Binding(get: { (placement.reason ?? .standard).forCountry(country, language: editorLanguage) },
                                                          set: { placement.reason = $0.forCountry(country, language: editorLanguage) }))
                    // Only local, in-memory choices. No file picker, saved-image edits or preference writes.
                    Picker(L10n.text(.stamp_picture), selection: Binding(get: {
                        switch placement.emblem {
                        case .coatOfArms: return 0
                        case .none: return 1
                        default: return 2
                        }
                    }, set: { value in
                        if value == 0 { placement.emblem = .coatOfArms }
                        else if value == 1 { placement.emblem = .none }
                        else if let initial { placement.emblem = initial.emblem }
                    })) {
                        if country == .moldova { Text(L10n.text(.stamp_picture_arms)).tag(0) }
                        Text(L10n.text(.stamp_picture_none)).tag(1)
                        if let initial, initial.emblem != .coatOfArms && initial.emblem != .none {
                            Text(L10n.text(.stamp_picture_file)).tag(2)
                        }
                    }.accessibilityIdentifier("stamp.picture")
                    Toggle(L10n.text(.stamp_app_line), isOn: $editing.placement.showsAppName)
                        .accessibilityIdentifier("stamp.appLine")
                    if currentArtwork && artwork == nil {
                        Text(L10n.text(.stamp_unavailable)).foregroundStyle(.red)
                    }
                }
            }
        }.formStyle(.grouped)
    }

    @ViewBuilder private var desktopScope: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text(.stamp_scope))
            Picker(L10n.text(.stamp_scope), selection: Binding(
                get: { placement.allPages ? 1 : chosen ? 2 : 0 },
                set: { mode in
                    placement.allPages = mode == 1
                    chosen = mode == 2
                    if mode == 0 {
                        if case .review = source, let visiblePage { placement.page = visiblePage }
                        editing.keepOnePage()
                    }
                    if chosen, chosenPages == nil { pagesText = "\(placement.page + 1)" }
                }
            )) {
                Text(L10n.text(.stamp_selected_page)).tag(0)
                Text(L10n.text(.stamp_all_pages)).tag(1)
                Text(L10n.text(.stamp_chosen_pages)).tag(2)
            }.labelsHidden().pickerStyle(.radioGroup).disabled(!enabled).accessibilityIdentifier("stamp.mode")
            if listsPages { pagesField }
        }.padding(.vertical, 4)
        samePlaceSwitch
    }

    private func desktopEditor(url: URL) -> some View {
        HStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 16) {
                        if let document {
                            ForEach(0..<document.pageCount, id: \.self) { index in
                                if let page = document.page(at: index) {
                                    let box = page.bounds(for: .cropBox)
                                    let ratio = page.rotation % 180 == 0 ? box.width/box.height : box.height/box.width
                                    preview(page, pageIndex: index)
                                        .frame(width: 288, height: 288/ratio)
                                        .background(.white)
                                        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                        .overlay(alignment: .bottom) {
                                            HStack(spacing: 6) {
                                                if shows(index) {
                                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                                                }
                                                Text("\(index + 1) / \(document.pageCount)").monospacedDigit()
                                            }.font(.callout).padding(.horizontal, 12).padding(.vertical, 6)
                                                .background(.regularMaterial, in: Capsule()).padding(.bottom, 8)
                                                .allowsHitTesting(false)
                                        }
                                        .id(index)
                                }
                            }
                        } else if let error { Text(error).foregroundStyle(.red).padding() }
                        else { ProgressView().padding(40) }
                    }.padding(16)
                }.onChange(of: document?.pageCount) { _, _ in
                    // The page the stamp is on: the first one for a new stamp, the saved one otherwise.
                    showSavedPage(scroll)
                }
            }.frame(width: 320).background(.quaternary.opacity(0.4))
            Divider()
            VStack(spacing: 0) {
                Form {
                    Section {
                        LabeledContent(L10n.text(placement.isHandwritten ? .ro_handwriting : .stamp_title)) {
                            Toggle(L10n.text(.stamp_visible), isOn: $enabled).labelsHidden().toggleStyle(.switch)
                        }
                        LabeledContent(L10n.text(.ui_document)) {
                            Text(url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Section {
                        if !placement.isHandwritten { desktopScope }
                        if !placement.isHandwritten, onBatch != nil {
                            Toggle(L10n.text(.stamp_queue), isOn: $applyToQueue).toggleStyle(.switch)
                        }
                    } footer: {
                        Text(moveHint)
                    }
                    if enabled && country == .romania && ceiModel != nil {
                        Section(L10n.text(.ro_custom)) { customImages }
                    }
                    if enabled && !placement.isHandwritten { StampLookOptions(placement: $editing.placement) }
                    if let requester {
                        Section { Text(requester).font(.callout).foregroundStyle(.secondary) }
                    }
                }.formStyle(.grouped)
                HStack(spacing: 12) {
                    Spacer()
                    Button { answered = true; onCancel?(); dismiss() } label: {
                        Text(L10n.text(.ui_cancel)).frame(minWidth: 64)
                    }.accessibilityIdentifier("stamp.cancel").keyboardShortcut(.cancelAction)
                    Button { finish() } label: { Text(L10n.text(.stamp_save)).frame(minWidth: 64) }
                        .keyboardShortcut(.defaultAction).disabled(!canSave)
                }.controlSize(.regular).padding(20)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(width: 820, height: 620)
    }
    #endif

    @ViewBuilder private var stampArtwork: some View {
        if placement.isHandwritten {
            if let artwork { artwork.resizable().accessibilityHidden(true) }
        } else {
            #if os(macOS)
            if case .review = source {
                if currentArtwork, let artwork { artwork.resizable().accessibilityHidden(true) }
            } else if let artwork {
                artwork.resizable().accessibilityHidden(true)
            } else {
                stampText
            }
            #else
            if let artwork {
                artwork.resizable().accessibilityHidden(true)
            } else {
                stampText
            }
            #endif
        }
    }

    /// The lines alone, until the stamp is drawn.
    private var stampText: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / 240
            let vertical = geometry.size.height / 96
            let lines = placement.language.lines(holder: holder, date: Date(), country: placement.country)
            ZStack(alignment: .topLeading) {
                Rectangle().stroke(.gray.opacity(0.65), lineWidth: 0.5 * scale)
                    .frame(width: 174 * scale, height: 21 * vertical)
                    .offset(x: 0.5 * scale, y: 65 * vertical)
                ForEach(lines.indices, id: \.self) { index in
                    Text(verbatim: lines[index])
                        .font(.custom("TimesNewRomanPSMT", size: (index == lines.count - 1 ? 7 : 13) * scale))
                        .foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.01)
                        .frame(width: (index == 4 ? 164 : 228) * scale, alignment: .leading)
                        .offset(x: (index == 4 ? 5 : 0) * scale, y: [2, 17, 32, 47, 68, 87][index] * vertical)
                }
            }
        }.accessibilityHidden(true)
    }

    private func preview(_ page: PDFPage, pageIndex: Int? = nil, image: Image? = nil) -> some View {
        let box = page.bounds(for: .cropBox)
        let rotated = page.rotation % 180 != 0
        let size = (width: Double(rotated ? box.height : box.width), height: Double(rotated ? box.width : box.height))
        let ratio = size.width / size.height
        // The page this preview shows, and the stamp's place on it.
        let shown = pageIndex ?? placement.page
        let place = placement.place(on: shown, displayedSize: size)
        return GeometryReader { proxy in
            let width = min(proxy.size.width, proxy.size.height * ratio)
            let height = width / ratio
            ZStack(alignment: .topLeading) {
                #if os(macOS)
                (image ?? Image(nsImage: page.thumbnail(of: CGSize(width: 1400, height: 1800), for: .cropBox))).resizable()
                #else
                Image(uiImage: page.thumbnail(of: CGSize(width: 1400, height: 1800), for: .cropBox)).resizable()
                #endif
                if enabled && (pageIndex.map(shows) ?? true) {
                    stampArtwork
                        .frame(width: width * place.width, height: height * place.height)
                        .overlay(Rectangle().stroke(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { event in
                                if let pageIndex { focus(pageIndex) }
                                if moveStart == nil { moveStart = place }
                                guard let start = moveStart else { return }
                                editing.set(start.moved(toX: start.x + event.translation.width / width,
                                                        y: start.y + event.translation.height / height), on: shown)
                            }.onEnded { _ in moveStart = nil })
                        .offset(x: width * place.x, y: height * place.y)
                    ForEach(0..<4, id: \.self) { corner in
                        let right = corner % 2 == 1, bottom = corner >= 2
                        // A small signature in the fitted review still needs room to drag between handles.
                        let target: CGFloat = image == nil ? 44 : 20
                        Circle().fill(Color.accentColor)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.white, lineWidth: 1.5))
                            .frame(width: target, height: target).contentShape(Rectangle())
                            .offset(x: width * (place.x + (right ? place.width : 0)) - target / 2,
                                    y: height * (place.y + (bottom ? place.height : 0)) - target / 2)
                            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .onChanged { event in
                                    if let pageIndex { focus(pageIndex) }
                                    if resizeStart == nil { resizeStart = place }
                                    guard let start = resizeStart else { return }
                                    editing.set(start.resized(corner: corner, dx: event.translation.width / width,
                                                              dy: event.translation.height / height), on: shown)
                                }.onEnded { _ in resizeStart = nil })
                            .accessibilityLabel(L10n.text(.stamp_size))
                            .accessibilityValue("\(Int(place.width * 100))%")
                            .accessibilityAdjustableAction { direction in
                                let amount = direction == .increment ? 0.02 : -0.02
                                if let pageIndex { focus(pageIndex) }
                                editing.set(place.resized(corner: corner, dx: right ? amount : -amount, dy: 0), on: shown)
                            }
                    }

                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                guard enabled, resizeStart == nil else { return }
                if let pageIndex { focus(pageIndex) }
                editing.set(place.moved(toX: location.x / width - place.width / 2, y: location.y / height - place.height / 2), on: shown)
            }
            .accessibilityLabel(moveHint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
