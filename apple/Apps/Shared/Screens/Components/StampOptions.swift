import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit
#if os(iOS)
import CoreTransferable
import PhotosUI
#endif

/// The last choices for the signature's reason and the stamp's look, in the app's preferences
/// (`StampLookStore` holds the rules).
enum StampPreferences {
    private static var store: StampLookStore { StampLookStore(defaults: AppPreferencesStore.defaults) }

    /// Written into every PDF signature made in the app, with or without a stamp.
    static var reason: PDFSignatureReason {
        get { store.reason }
        set { store.reason = newValue }
    }

    static var customPicture: PDFStampEmblem? { store.customPicture }
    static func removeCustomPicture() { store.removeCustomPicture() }

    static var emblem: PDFStampEmblem {
        get { store.emblem }
        set { store.emblem = newValue }
    }

    static var showsAppName: Bool {
        get { store.showsAppName }
        set { store.showsAppName = newValue }
    }

    /// A new stamp made in the app starts from the last choices.
    static func apply(to placement: inout PDFStampPlacement) { store.apply(to: &placement) }

    /// The stamp a website's request starts with: the last picture and app line, no reason of its own.
    static var requestStamp: PDFStampPlacement { store.requestStamp }

    static let editorDidApply = Notification.Name("StampPreferences.editorDidApply")

    static func remember(_ placement: PDFStampPlacement) {
        store.remember(placement)
        NotificationCenter.default.post(name: editorDidApply, object: nil)
    }
}

/// Standard, Approved, Endorsed, or the person's own words.
struct SignatureReasonPicker: View {
    @Binding var reason: PDFSignatureReason
    @State private var ownWords = ""

    private var kind: Binding<Int> {
        Binding(get: {
            switch reason {
            case .standard: return 0
            case .approved: return 1
            case .endorsed: return 2
            case .custom: return 3
            }
        }, set: { value in
            switch value {
            case 1: reason = .approved
            case 2: reason = .endorsed
            case 3: reason = .custom(ownWords)
            default: reason = .standard
            }
        })
    }

    var body: some View {
        Picker(L10n.text(.stamp_reason), selection: kind) {
            Text(L10n.text(.reason_standard)).tag(0)
            Text(L10n.text(.reason_approved)).tag(1)
            Text(L10n.text(.reason_endorsed)).tag(2)
            Text(L10n.text(.reason_custom)).tag(3)
        }
        .accessibilityIdentifier("reason.kind")
        .onAppear { if case .custom(let text) = reason { ownWords = text } }
        if case .custom = reason {
            TextField(L10n.text(.reason_custom_field), text: Binding(get: { ownWords }, set: { text in
                ownWords = String(text.prefix(PDFSignatureReason.maximumLength))
                reason = .custom(ownWords)
            })).accessibilityIdentifier("reason.text")
        }
    }
}

#if os(iOS)
/// The system picker grants access to the single selected photo.
private struct StampPhoto: Transferable {
    let emblem: PDFStampEmblem

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { item in
            guard let image = StampPictureImport.picture(at: item.file, svg: false) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return StampPhoto(emblem: image)
        }
    }
}
#endif

/// Used by Settings and the per-document editor. Only Settings can delete the saved image.
struct StampPicturePicker: View {
    @Binding var emblem: PDFStampEmblem
    var romanian = false
    var inSettings = false
    @State private var choosing = false
    @State private var file: URL?
    @State private var refused = false
    #if os(iOS)
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    #endif

    private var title: L10n.Key {
        switch emblem {
        case .coatOfArms: return .stamp_picture_arms
        case .none: return .stamp_picture_none
        case .svg, .raster: return .stamp_picture_file
        }
    }

    private func option(_ value: PDFStampEmblem, _ name: L10n.Key) -> some View {
        Button {
            refused = false
            emblem = value
        } label: {
            if emblem == value { Label(L10n.text(name), systemImage: "checkmark") }
            else { Text(L10n.text(name)) }
        }
    }

    private var pictureMenu: some View {
        Menu {
            if !romanian { option(.coatOfArms, .stamp_picture_arms) }
            option(.none, .stamp_picture_none)
            if let saved = StampPreferences.customPicture {
                option(saved, .stamp_picture_file)
            }
            Divider()
            Button { choosing = true } label: {
                Label(L10n.text(.stamp_picture_choose), systemImage: "folder")
            }.accessibilityIdentifier("stamp.picture.choose")
            #if os(iOS)
            Button { choosingPhoto = true } label: {
                Label(L10n.text(.identity_choose), systemImage: "photo")
            }.accessibilityIdentifier("stamp.picture.photo")
            #endif
            if inSettings, StampPreferences.customPicture != nil {
                Divider()
                Button(role: .destructive) {
                    StampPreferences.removeCustomPicture()
                    emblem = StampPreferences.emblem
                    refused = false
                } label: {
                    Label(L10n.text(.stamp_picture_remove), systemImage: "trash")
                }.accessibilityIdentifier("stamp.picture.remove")
            }
        } label: {
            #if os(iOS)
            HStack(spacing: 6) {
                Text(L10n.text(.stamp_picture)).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(L10n.text(title)).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            .contentShape(Rectangle())
            #else
            Text(L10n.text(title))
            #endif
        }
        .accessibilityIdentifier("stamp.picture")
        .accessibilityLabel(L10n.text(.stamp_picture))
        .accessibilityValue(L10n.text(title))
        .disabled(file != nil)
        #if os(iOS)
        .disabled(photo != nil)
        #endif
    }

    var body: some View {
        Group {
            #if os(iOS)
            pictureMenu
            #else
            LabeledContent(L10n.text(.stamp_picture)) { pictureMenu }
            #endif
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.svg, .png, .jpeg]) { result in
            switch result {
            case .success(let url): file = url
            case .failure(let error): refused = (error as? CocoaError)?.code != .userCancelled
            }
        }
        .task(id: file) {
            guard let file else { return }
            let image = await Task.detached(priority: .userInitiated) {
                StampPictureImport.picture(at: file, svg: file.pathExtension.lowercased() == "svg")
            }.value
            guard !Task.isCancelled, self.file == file else { return }
            accept(image)
            self.file = nil
        }
        #if os(iOS)
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images,
                      preferredItemEncoding: .compatible)
        .task(id: photo) {
            guard let photo else { return }
            let imported = try? await photo.loadTransferable(type: StampPhoto.self)
            guard !Task.isCancelled, self.photo == photo else { return }
            accept(imported?.emblem)
            self.photo = nil
        }
        #endif
        if refused {
            Text(L10n.text(.stamp_picture_invalid)).font(.footnote).foregroundStyle(.red)
                .accessibilityIdentifier("stamp.picture.refused")
        }
    }

    private func accept(_ image: PDFStampEmblem?) {
        refused = image == nil
        if let image { emblem = image }
    }
}

/// Reason, picture and the app's line: the part of a stamp that is the same on every page.
struct StampLookOptions: View {
    @Binding var placement: PDFStampPlacement

    var body: some View {
        Section {
            SignatureReasonPicker(reason: Binding(get: { placement.reason ?? .standard }, set: { placement.reason = $0 }))
        }
        Section {
            StampPicturePicker(emblem: $placement.emblem, romanian: placement.country == .romania)
            Toggle(L10n.text(.stamp_app_line), isOn: $placement.showsAppName).accessibilityIdentifier("stamp.appLine")
        }
    }
}

/// Settings uses the same artwork and preferences as the PDF editor. No card or document is needed.
struct StampSettings: View {
    @AppStorage("browserStampsEnabled", store: AppPreferencesStore.defaults) private var website = false
    @AppStorage("appLanguage", store: AppPreferencesStore.defaults) private var language = "system"
    @State private var reason = StampPreferences.reason
    @State private var emblem = StampPreferences.emblem
    @State private var showsAppName = StampPreferences.showsAppName
    @State private var artwork: Image?

    private var sample: PDFStampPlacement {
        var stamp = PDFStampPlacement()
        stamp.emblem = emblem
        stamp.showsAppName = showsAppName
        stamp.reason = reason
        stamp.language = PDFStampLanguage(localeIdentifier: language == "system" ? (Locale.preferredLanguages.first ?? "ro") : language)
        return stamp
    }

    private var preview: some View {
        let stamp = sample
        let signer = L10n.text(.stamp_sample_signer)
        return Color.white.aspectRatio(2.5, contentMode: .fit)
            .overlay { artwork?.resizable().scaledToFit() }
            .frame(maxWidth: 270)
            .padding(12)
            .background(.white, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.16)))
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.text(.stamp_sample))
            .accessibilityIdentifier("stamp.sample")
            .task(id: StampPreview.key(stamp, holder: signer)) {
                let result = await Task.detached(priority: .userInitiated) {
                    StampPreview.bitmap(stamp, holder: signer)
                }.value
                guard !Task.isCancelled else { return }
                artwork = result.map { Image(decorative: $0.image, scale: 4) }
            }
    }

    var body: some View {
        Section {
            preview
            StampPicturePicker(emblem: Binding(get: { emblem }, set: {
                emblem = $0
                StampPreferences.emblem = $0
            }), inSettings: true)
            SignatureReasonPicker(reason: Binding(get: { reason }, set: {
                reason = $0
                StampPreferences.reason = $0
            }))
            Toggle(L10n.text(.stamp_app_line), isOn: Binding(get: { showsAppName }, set: {
                showsAppName = $0
                StampPreferences.showsAppName = $0
            })).accessibilityIdentifier("stamp.appLine")
            Toggle(L10n.text(.stamp_browser), isOn: $website)
                .accessibilityIdentifier("stamp.browser")
        } header: {
            #if os(iOS)
            Text(L10n.text(.settings_stamp))
            #endif
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text(.reason_setting_detail))
                if website { Text(L10n.text(.stamp_batch_hint)) }
            }.font(.caption).foregroundStyle(.secondary)
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: StampPreferences.editorDidApply)) { _ in refresh() }
    }

    private func refresh() {
        reason = StampPreferences.reason
        emblem = StampPreferences.emblem
        showsAppName = StampPreferences.showsAppName
    }
}

/// The stamp as the signing code draws it, for the editor: text, box, picture.
enum StampPreview {
    /// What changes the drawing. Position and size do not.
    static func key(_ placement: PDFStampPlacement, holder: String) -> String {
        let picture: String
        switch placement.emblem {
        case .coatOfArms: picture = "arms"
        case .none: picture = "none"
        case .raster(let data): picture = "png\(data.count)-\(data.hashValue)"
        case .svg(let data): picture = "svg\(data.count)-\(data.hashValue)"
        }
        return [placement.reason?.storedValue ?? "", picture, String(placement.handwritingPreviewKey ?? 0), placement.showsAppName ? "1" : "0",
                placement.language.rawValue, placement.country.rawValue, holder].joined(separator: "|")
    }

    /// A bitmap may cross threads; the image view is made from it on the main one.
    struct Bitmap: @unchecked Sendable { let image: CGImage }

    /// Four pixels per point, transparent where the stamp is.
    static func bitmap(_ placement: PDFStampPlacement, holder: String) -> Bitmap? {
        guard let data = try? placement.preview(holder: holder), let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider), let page = document.page(at: 1),
              let context = CGContext(data: nil, width: 960, height: 384, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: 4, y: 4)
        context.drawPDFPage(page)
        return context.makeImage().map(Bitmap.init)
    }
}
