import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit

/// The last choices for the signature's reason and the stamp's look. Preferences, not secrets.
enum StampPreferences {
    private static let reasonKey = "signatureReason"
    private static let emblemKey = "stampEmblem"
    private static let emblemFileKey = "stampEmblemSVG"
    private static let hidesAppLineKey = "stampHidesAppLine"
    private static var defaults: UserDefaults { AppPreferencesStore.defaults }

    /// Written into every PDF signature made in the app, with or without a stamp.
    static var reason: PDFSignatureReason {
        get { PDFSignatureReason(storedValue: defaults.string(forKey: reasonKey)) }
        set { defaults.set(newValue.storedValue, forKey: reasonKey) }
    }

    /// The SVG file chosen last, kept so that the choice survives the next stamp.
    static var pictureFile: Data? { defaults.data(forKey: emblemFileKey) }

    static var emblem: PDFStampEmblem {
        get {
            switch defaults.string(forKey: emblemKey) {
            case "none": return .none
            case "svg": return pictureFile.map { .svg($0) } ?? .coatOfArms
            default: return .coatOfArms
            }
        }
        set {
            switch newValue {
            case .coatOfArms: defaults.set("coat-of-arms", forKey: emblemKey)
            case .none: defaults.set("none", forKey: emblemKey)
            case .svg(let data):
                defaults.set("svg", forKey: emblemKey)
                defaults.set(data, forKey: emblemFileKey)
            }
        }
    }

    static var showsAppName: Bool {
        get { !defaults.bool(forKey: hidesAppLineKey) }
        set { defaults.set(!newValue, forKey: hidesAppLineKey) }
    }

    /// A new stamp starts from the last choices.
    static func apply(to placement: inout PDFStampPlacement) {
        placement.reason = reason
        placement.emblem = emblem
        placement.showsAppName = showsAppName
    }

    static func remember(_ placement: PDFStampPlacement) {
        if let chosen = placement.reason { reason = chosen }
        emblem = placement.emblem
        showsAppName = placement.showsAppName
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

/// The coat of arms, nothing, or an SVG file of the person's own.
struct StampPicturePicker: View {
    @Binding var emblem: PDFStampEmblem
    @State private var choosing = false
    @State private var refused = false

    private var kind: Binding<Int> {
        Binding(get: {
            switch emblem {
            case .coatOfArms: return 0
            case .none: return 1
            case .svg: return 2
            }
        }, set: { value in
            refused = false
            switch value {
            case 1: emblem = .none
            case 2:
                if let saved = StampPreferences.pictureFile, PDFStampEmblem.canUse(svg: saved) { emblem = .svg(saved) }
                else { choosing = true }
            default: emblem = .coatOfArms
            }
        })
    }

    var body: some View {
        Picker(L10n.text(.stamp_picture), selection: kind) {
            Text(L10n.text(.stamp_picture_arms)).tag(0)
            Text(L10n.text(.stamp_picture_none)).tag(1)
            Text(L10n.text(.stamp_picture_file)).tag(2)
        }
        .accessibilityIdentifier("stamp.picture")
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.svg]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // The size is checked before the file is read into memory.
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? .max
            guard size <= 512 * 1024, let data = try? Data(contentsOf: url), PDFStampEmblem.canUse(svg: data) else {
                refused = true
                return
            }
            refused = false
            emblem = .svg(data)
        }
        if case .svg = emblem {
            Button(L10n.text(.stamp_picture_choose)) { choosing = true }.accessibilityIdentifier("stamp.picture.choose")
        }
        if refused {
            Text(L10n.text(.stamp_picture_invalid)).font(.footnote).foregroundStyle(.red)
                .accessibilityIdentifier("stamp.picture.refused")
        }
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
            StampPicturePicker(emblem: $placement.emblem)
            Toggle(L10n.text(.stamp_app_line), isOn: $placement.showsAppName).accessibilityIdentifier("stamp.appLine")
        }
    }
}

/// The reason for signatures made without opening the stamp editor (Settings).
struct SignatureReasonSettings: View {
    @State private var reason = StampPreferences.reason

    var body: some View {
        Section {
            SignatureReasonPicker(reason: Binding(get: { reason }, set: { reason = $0; StampPreferences.reason = $0 }))
        } header: {
            Text(L10n.text(.reason_setting))
        } footer: {
            Text(L10n.text(.reason_setting_detail)).font(.caption).foregroundStyle(.secondary)
        }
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
        case .svg(let data): picture = "svg\(data.count)-\(data.hashValue)"
        }
        return [placement.reason?.storedValue ?? "", picture, placement.showsAppName ? "1" : "0",
                placement.language.rawValue, holder].joined(separator: "|")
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
