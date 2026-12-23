import SwiftUI
import PDFKit
import MoldSignKit

/// Reads a private in-memory copy; never writes or flattens the source PDF.
struct PDFStampEditor: View {
    let url: URL
    let initial: PDFStampPlacement?
    let holder: String
    let save: (PDFStampPlacement?) -> Void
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
        L10n.text(stampsSeveralPages && editing.ownPlaces ? .stamp_own_place_hint : .stamp_move_hint)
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
    private var pageWorkedOn: Int { editing.pageWorkedOn(listed: listsPages ? chosenPages : nil) }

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

    private var canSave: Bool { !enabled || (document != nil && (!listsPages || chosenPages != nil)) }

    private func finish() {
        answered = true
        var value: PDFStampPlacement?
        if enabled {
            let stamp = editing.saved(listed: listsPages ? chosenPages : nil)
            StampPreferences.remember(stamp)
            value = stamp
        }
        save(value)
        if applyToQueue { onBatch?(value) }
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
            desktopEditor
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
                    }.padding(.horizontal, 20).padding(.bottom, 8).background(.regularMaterial)
                } else if let error { Text(error).foregroundStyle(.red).padding() }
                else { ProgressView() }
            }
            .navigationTitle(L10n.text(.stamp_title))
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
                    Form { StampLookOptions(placement: $editing.placement) }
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
        }
        .onDisappear { if !answered { onCancel?() } }
        .task {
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
            let preference = AppPreferencesStore.defaults.string(forKey: "appLanguage") ?? "system"
            placement.language = PDFStampLanguage(localeIdentifier: preference == "system" ? (Locale.preferredLanguages.first ?? "ro") : preference)
            visiblePage = placement.page
            enabled = true
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                placement = placement.bound(to: data)
                document = pdf
            } catch { self.error = error.localizedDescription }
        }
    }

    #if os(macOS)
    private var desktopEditor: some View {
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
                        LabeledContent(L10n.text(.stamp_title)) {
                            Toggle(L10n.text(.stamp_visible), isOn: $enabled).labelsHidden().toggleStyle(.switch)
                        }
                        LabeledContent(L10n.text(.ui_document)) {
                            Text(url.lastPathComponent).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(L10n.text(.stamp_scope))
                            Picker(L10n.text(.stamp_scope), selection: Binding(
                                get: { placement.allPages ? 1 : chosen ? 2 : 0 },
                                set: { mode in
                                    placement.allPages = mode == 1
                                    chosen = mode == 2
                                    if mode == 0 { editing.keepOnePage() }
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
                        if onBatch != nil {
                            Toggle(L10n.text(.stamp_queue), isOn: $applyToQueue).toggleStyle(.switch)
                        }
                    } footer: {
                        Text(moveHint)
                    }
                    if enabled { StampLookOptions(placement: $editing.placement) }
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

    private var pageRatio: Double {
        guard let page = document?.page(at: placement.page) else { return 0.707 }
        let box = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? box.width / box.height : box.height / box.width
    }

    @ViewBuilder private var stampArtwork: some View {
        if let artwork {
            artwork.resizable().accessibilityHidden(true)
        } else {
            stampText
        }
    }

    /// The lines alone, until the stamp is drawn.
    private var stampText: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / 240
            let vertical = geometry.size.height / 96
            let lines = placement.language.lines(holder: holder, date: Date())
            ZStack(alignment: .topLeading) {
                Rectangle().stroke(.gray.opacity(0.65), lineWidth: 0.5 * scale)
                    .frame(width: 174 * scale, height: 21 * vertical)
                    .offset(x: 0.5 * scale, y: 65 * vertical)
                ForEach(0..<6, id: \.self) { index in
                    Text(verbatim: lines[index])
                        .font(.custom("TimesNewRomanPSMT", size: (index == 5 ? 7 : 13) * scale))
                        .foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.01)
                        .frame(width: (index == 4 ? 164 : 228) * scale, alignment: .leading)
                        .offset(x: (index == 4 ? 5 : 0) * scale, y: [2, 17, 32, 47, 68, 87][index] * vertical)
                }
            }
        }.accessibilityHidden(true)
    }

    private func preview(_ page: PDFPage, pageIndex: Int? = nil) -> some View {
        let box = page.bounds(for: .cropBox)
        let rotated = page.rotation % 180 != 0
        let ratio = rotated ? box.height / box.width : box.width / box.height
        // The page this preview shows, and the stamp's place on it.
        let shown = pageIndex ?? placement.page
        let place = editing.place(on: shown)
        return GeometryReader { proxy in
            let width = min(proxy.size.width, proxy.size.height * ratio)
            let height = width / ratio
            ZStack(alignment: .topLeading) {
                #if os(macOS)
                Image(nsImage: page.thumbnail(of: CGSize(width: 1400, height: 1800), for: .cropBox)).resizable()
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
                                if moveStart == nil { moveStart = editing.place(on: shown) }
                                guard let start = moveStart else { return }
                                editing.set(start.moved(toX: start.x + event.translation.width / width,
                                                        y: start.y + event.translation.height / height), on: shown)
                            }.onEnded { _ in moveStart = nil })
                        .offset(x: width * place.x, y: height * place.y)
                    ForEach(0..<4, id: \.self) { corner in
                        let right = corner % 2 == 1, bottom = corner >= 2
                        Circle().fill(Color.accentColor)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(.white, lineWidth: 1.5))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                            .offset(x: width * (place.x + (right ? place.width : 0)) - 22,
                                    y: height * (place.y + (bottom ? place.height : 0)) - 22)
                            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .onChanged { event in
                                    if let pageIndex { focus(pageIndex) }
                                    if resizeStart == nil { resizeStart = editing.place(on: shown) }
                                    guard let start = resizeStart else { return }
                                    editing.set(start.resized(corner: corner, dx: event.translation.width / width,
                                                              dy: event.translation.height / height), on: shown)
                                }.onEnded { _ in resizeStart = nil })
                            .accessibilityLabel(L10n.text(.stamp_size))
                            .accessibilityValue("\(Int(place.width * 100))%")
                            .accessibilityAdjustableAction { direction in
                                let amount = direction == .increment ? 0.02 : -0.02
                                if let pageIndex { focus(pageIndex) }
                                editing.set(editing.place(on: shown).resized(corner: corner, dx: right ? amount : -amount, dy: 0), on: shown)
                            }
                    }

                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                guard enabled, resizeStart == nil else { return }
                if let pageIndex { focus(pageIndex) }
                let current = editing.place(on: shown)
                editing.set(current.moved(toX: location.x / width - current.width / 2, y: location.y / height - current.height / 2), on: shown)
            }
            .accessibilityLabel(moveHint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
