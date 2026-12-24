import SwiftUI

@MainActor @Observable
final class BrowserBookmarks {
    private let repository: BookmarkRepository
    private(set) var items: [BrowserBookmark]

    init() {
        let preferences = AppPreferencesStore.defaults
        // Dedicated screenshot/test domains must never read or overwrite the user's iCloud library.
        let cloud = preferences === UserDefaults.standard ? NSUbiquitousKeyValueStore.default : nil
        repository = BookmarkRepository(preferences: preferences, cloud: cloud)
        items = repository.load(defaults: PortalService.all.map {
            BrowserBookmark(id: $0.id, title: $0.title, url: $0.url, icon: "globe", assetName: $0.imageName)
        })
        repository.observeChanges { [weak self] synced in self?.items = synced }
    }

    func item(for url: URL?) -> BrowserBookmark? {
        guard let url else { return nil }
        return items.first { $0.links(to: url) }
    }

    func save(_ item: BrowserBookmark) {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
        else { items.append(item) }
        repository.save(items)
    }

    func remove(_ item: BrowserBookmark) {
        items.removeAll { $0.id == item.id }
        repository.save(items)
    }
}

struct BookmarkIcon: View {
    let bookmark: BrowserBookmark
    var size: CGFloat = 20

    var body: some View {
        Group {
            if let asset = bookmark.assetName {
                Image(asset).renderingMode(.original).resizable().scaledToFit()
            } else {
                Image(systemName: bookmark.symbol).resizable().scaledToFit()
                    .padding(size * 0.12).foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct BookmarkTiles: View {
    let bookmarks: BrowserBookmarks
    let open: (URL) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if bookmarks.items.isEmpty {
            Text(L10n.text(.browser_bookmark_empty)).foregroundStyle(.secondary)
        } else {
            // Cells hang from the top of their row: a name on two lines never moves an icon. Every name keeps
            // room for two lines, so rows stay the same distance apart whatever the names are.
            let column = GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 120 : 70), spacing: 12, alignment: .top)
            LazyVGrid(columns: [column], alignment: .center, spacing: typeSize.isAccessibilitySize ? 22 : 14) {
                ForEach(bookmarks.items) { item in
                    Button { open(item.url) } label: {
                        VStack(spacing: 7) {
                            BookmarkIcon(bookmark: item, size: 64)
                                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            let title = Text(item.title).font(.subheadline).multilineTextAlignment(.center)
                            if typeSize.isAccessibilitySize { title } else { title.lineLimit(2, reservesSpace: true) }
                        }
                        .frame(maxWidth: .infinity, alignment: .top).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityHint(item.url.host ?? item.url.absoluteString)
                    .accessibilityIdentifier("browser.tile.\(item.id)")
                }
            }
        }
    }
}

enum BookmarkSheet: Identifiable {
    case manage
    case add(title: String?, url: URL?)
    case edit(BrowserBookmark)

    var id: String {
        switch self {
        case .manage: return "manage"
        case .add: return "add"
        case let .edit(item): return "edit.\(item.id)"
        }
    }
}

struct BookmarkMenuContent: View {
    let bookmarks: BrowserBookmarks
    let pageURL: URL?
    let pageTitle: String?
    let open: (URL) -> Void
    let present: (BookmarkSheet) -> Void
    let showHome: (() -> Void)?

    var body: some View {
        if let url = pageURL.flatMap({ BrowserBookmark.webURL($0.absoluteString) }) {
            if let saved = bookmarks.item(for: url) {
                Button { present(.edit(saved)) } label: {
                    Label(L10n.text(.browser_edit_current), systemImage: "pencil")
                }.accessibilityIdentifier("bookmark.editCurrent")
            } else {
                Button { present(.add(title: pageTitle, url: url)) } label: {
                    Label(L10n.text(.browser_save_page), systemImage: "bookmark")
                }.accessibilityIdentifier("bookmark.savePage")
            }
        } else {
            Button { present(.add(title: nil, url: nil)) } label: {
                Label(L10n.text(.browser_bookmark_add), systemImage: "plus")
            }.accessibilityIdentifier("bookmark.add")
        }
        Divider()
        ForEach(bookmarks.items) { item in
            Button { open(item.url) } label: {
                Label { Text(item.title) } icon: { BookmarkIcon(bookmark: item) }
            }.accessibilityIdentifier("bookmark.open.\(item.id)")
        }
        Divider()
        Button { present(.manage) } label: {
            Label(L10n.text(.browser_bookmark_manage), systemImage: "list.bullet")
        }.accessibilityIdentifier("bookmark.manage")
        if let showHome {
            Button(action: showHome) { Label(L10n.text(.browser_home), systemImage: "square.grid.2x2") }
                .accessibilityIdentifier("browser.home")
        }
    }
}

struct BookmarkSheetView: View {
    let route: BookmarkSheet
    let bookmarks: BrowserBookmarks
    @Environment(\.dismiss) private var dismiss
    @State private var nestedEditor: BookmarkSheet?

    var body: some View {
        switch route {
        case .manage:
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L10n.text(.browser_bookmark_manage)).font(.title2.bold())
                    Spacer()
                    Button(L10n.text(.ui_done)) { dismiss() }
                }
                Button { nestedEditor = .add(title: nil, url: nil) } label: {
                    Label(L10n.text(.browser_bookmark_add), systemImage: "plus")
                }.accessibilityIdentifier("bookmark.add")
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if bookmarks.items.isEmpty {
                            Text(L10n.text(.browser_bookmark_empty)).foregroundStyle(.secondary)
                        }
                        ForEach(bookmarks.items) { item in
                            Button { nestedEditor = .edit(item) } label: {
                                HStack(spacing: 12) {
                                    BookmarkIcon(bookmark: item, size: 24)
                                    VStack(alignment: .leading) {
                                        Text(item.title).fontWeight(.medium)
                                        Text(item.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Image(systemName: "pencil").foregroundStyle(.secondary)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("bookmark.edit.\(item.id)")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(20)
            #if os(macOS)
            .frame(minWidth: 400, idealWidth: 480, minHeight: 320, idealHeight: 440)
            #endif
            .sheet(item: $nestedEditor) { BookmarkSheetView(route: $0, bookmarks: bookmarks).appPreferences() }
        case let .add(title, url):
            BookmarkEditor(bookmarks: bookmarks, title: title, url: url, existing: nil)
        case let .edit(item):
            BookmarkEditor(bookmarks: bookmarks, title: item.title, url: item.url, existing: item)
        }
    }
}

private struct BookmarkEditor: View {
    let bookmarks: BrowserBookmarks
    let existing: BrowserBookmark?
    let websiteAsset: String?
    let itemID: String
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var address: String
    @State private var icon: String
    @State private var selectedAsset: String?
    @State private var confirmRemoval = false

    init(bookmarks: BrowserBookmarks, title: String?, url: URL?, existing: BrowserBookmark?) {
        self.bookmarks = bookmarks
        self.existing = existing
        itemID = existing?.id ?? UUID().uuidString
        let asset = existing?.assetName ?? PortalService.all.first { $0.url.host == url?.host }?.imageName
        websiteAsset = asset
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        _title = State(initialValue: name.isEmpty ? url?.host ?? "" : name)
        _address = State(initialValue: url?.absoluteString ?? "")
        _icon = State(initialValue: existing?.icon ?? "globe")
        _selectedAsset = State(initialValue: existing == nil ? asset : existing?.assetName)
    }

    private var candidate: BrowserBookmark? {
        guard var item = BrowserBookmark.make(id: itemID, title: title, address: address, icon: icon) else { return nil }
        item.assetName = selectedAsset
        return item
    }

    private var duplicate: Bool {
        guard let candidate else { return false }
        return bookmarks.items.contains { $0.id != candidate.id && $0.links(to: candidate.url) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text(existing == nil ? .browser_bookmark_add : .browser_bookmark_edit)).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField(L10n.text(.browser_bookmark_title), text: $title).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("bookmark.title")
                    TextField(L10n.text(.browser_enter_address), text: $address).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("bookmark.url")
                        #if os(iOS)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        #endif
                    Text(L10n.text(.browser_bookmark_icon)).font(.callout)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 52))], alignment: .leading) {
                        if let asset = websiteAsset {
                            iconButton(label: L10n.text(.browser_website_icon), selected: selectedAsset != nil) {
                                selectedAsset = asset
                            } image: { Image(asset).renderingMode(.original).resizable().scaledToFit().frame(width: 23, height: 23) }
                        }
                        ForEach(BrowserBookmark.icons, id: \.self) { value in
                            iconButton(label: iconTitle(value), selected: icon == value && selectedAsset == nil) {
                                icon = value
                                selectedAsset = nil
                            } image: { Image(systemName: BrowserBookmark.symbol(for: value)) }
                        }
                    }
                    if duplicate {
                        Text(L10n.text(.browser_bookmark_duplicate)).font(.callout).foregroundStyle(.secondary)
                    } else if candidate == nil && (!title.isEmpty || !address.isEmpty) {
                        Text(L10n.text(.browser_bookmark_invalid)).font(.callout).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if let existing {
                    Button(role: .destructive) { confirmRemoval = true } label: { Image(systemName: "trash") }
                        .accessibilityLabel(L10n.text(.ui_delete))
                        .accessibilityIdentifier("bookmark.remove")
                        .alert(L10n.text(.browser_remove_bookmark), isPresented: $confirmRemoval) {
                            Button(L10n.text(.ui_delete), role: .destructive) { bookmarks.remove(existing); dismiss() }
                            Button(L10n.text(.ui_cancel), role: .cancel) {}
                        } message: { Text(existing.title) }
                }
                Spacer()
                Button(L10n.text(.ui_cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.text(.browser_bookmark_save)) {
                    guard let candidate, !duplicate else { return }
                    bookmarks.save(candidate)
                    dismiss()
                }
                .nativeButtonStyle(.prominent).keyboardShortcut(.defaultAction)
                .disabled(candidate == nil || duplicate)
                .accessibilityIdentifier("bookmark.save")
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(minWidth: 390, idealWidth: 460, minHeight: 285, idealHeight: 340)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func iconButton<Content: View>(label: String, selected: Bool, action: @escaping () -> Void,
                                          @ViewBuilder image: () -> Content) -> some View {
        Button(action: action) {
            image().font(.title3).frame(width: 44, height: 44)
                .background(selected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor : Color.clear))
        }.buttonStyle(.plain).help(label).accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func iconTitle(_ icon: String) -> String {
        switch icon {
        case "bookmark": return L10n.text(.browser_bookmark_icon_bookmark)
        case "document": return L10n.text(.browser_bookmark_icon_document)
        case "person": return L10n.text(.browser_bookmark_icon_person)
        case "building": return L10n.text(.browser_bookmark_icon_building)
        case "star": return L10n.text(.browser_bookmark_icon_star)
        default: return L10n.text(.browser_bookmark_icon_globe)
        }
    }
}
