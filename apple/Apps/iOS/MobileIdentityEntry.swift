#if os(iOS)
import CoreTransferable
import MoldSignKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Kept only by the current setup session while the user scans or edits the fields.
@MainActor @Observable
final class MobileIdentityDraft {
    fileprivate var editing = false
    fileprivate var scanned: IdentityDocumentScan.Fields?
    fileprivate var holder: String?
    fileprivate var number = ""
    fileprivate var birth = ""
    fileprivate var expiry = ""
    fileprivate var fromSaved = false

    func clearSavedFields() {
        // Even an edited prefill can still contain fields from the unlocked copy.
        if fromSaved { clear() }
    }

    func clear(keepingReader: Bool = false) {
        if !keepingReader { holder = nil }
        editing = false
        scanned = nil
        number = ""
        birth = ""
        expiry = ""
        fromSaved = false
    }
}

/// Collect the printed access fields independently of the signing flow. Only the final
/// explicit button passes data to a reader. Nothing here opens an NFC session or saves a scan.
struct MobileIdentityEntry: View {
    let expectedHolderID: String?
    let isNFC: Bool
    let ready: Bool
    let read: (IdentityDocumentScan.Fields) -> Void
    let savedDocument: IdentityDocument?
    @Bindable var draft: MobileIdentityDraft

    private enum Field: Int { case number = 1, birth, expiry }
    @FocusState private var focus: Field?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var camera = false
    @State private var candidate: String?
    @State private var reviewingCAN = false
    private var newCard: Bool {
        isNFC && model.signingMethod == .nfc && model.documentNFCCertificate == nil &&
            expectedHolderID == nil && draft.holder == nil && savedDocument == nil
    }
    private func receiveCAN(_ value: String) {
        guard camera && newCard else { return }
        candidate = value
        camera = false
    }
    @State private var photo: PhotosPickerItem?
    @State private var message: L10n.Key?

    var body: some View {
        VStack(spacing: 16) {
            if draft.editing {
                review
            } else {
                choices
            }
            if let message {
                Label(L10n.text(message), systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("identity.entry.error")
            }
        }
        .frame(maxWidth: .infinity)
        .privacySensitive()
        .onChange(of: savedDocument?.documentReference, initial: true) { previous, reference in
            if reference == nil || previous != reference { draft.clearSavedFields() }
            // Linking an already unlocked copy should not require a second scan
            // of its printed fields. The Read button still starts the chip session.
            guard !draft.editing, reference != nil, let document = savedDocument,
                  let id = document.personalNumber else { return }
            review(.init(documentNumber: document.documentNumber, birthDate: document.birthDate,
                         expiryDate: document.expiryDate, holderID: id), fromSaved: true)
        }
        .onChange(of: expectedHolderID, initial: true) { _, id in
            // The same card may leave the reader briefly to show its back to the camera.
            guard let id else { return }
            if let previous = draft.holder ?? draft.scanned?.holderID, previous != id {
                clear()
                message = .mobile_entry_mismatch
            }
            draft.holder = id
        }
        .onChange(of: isNFC) { _, nfc in
            // Only an unchanged scan carries a holder ID that we can check against
            // a new reader. A different holder still clears the form above.
            if let scanned = draft.scanned, validated == scanned {
                focus = nil
                if nfc { draft.holder = nil }
            } else {
                clear()
                draft.holder = expectedHolderID
            }
        }
        .onChange(of: focus) { previous, _ in
            // Format after editing ends. Rewriting the binding while the keypad
            // is inserting digits can move the cursor on a separator boundary.
            if previous == .birth { draft.birth = Self.printedDate(draft.birth) }
            if previous == .expiry { draft.expiry = Self.printedDate(draft.expiry) }
        }
        .sheet(isPresented: $reviewingCAN, onDismiss: {
            candidate = nil
            if model.romanianImages != nil { dismiss() }
        }) {
            RomanianImagesSheet(registration: true, scannedNumber: candidate)
        }
        .fullScreenCover(isPresented: $camera, onDismiss: {
            if candidate != nil && newCard { reviewingCAN = true }
        }) {
            MobileIdentityCamera(expectedHolderID: expectedHolderID ?? draft.holder,
                                 onCAN: newCard ? receiveCAN : nil) { result in
                guard camera else { return }
                camera = false
                if let result { review(result) }
            }
        }
        .task(id: photo) {
            guard let photo else { return }
            do {
                if newCard {
                    let imported = try await photo.loadTransferable(type: NewCardPhoto.self)
                    guard !Task.isCancelled, self.photo == photo else { return }
                    guard newCard else { self.photo = nil; return }
                    if let code = imported?.can {
                        message = nil
                        candidate = code
                        reviewingCAN = true
                    } else if let fields = imported?.fields {
                        review(fields)
                    } else { throw IdentityDocumentScan.Failure.unreadableRows }
                } else {
                    let imported = try await photo.loadTransferable(type: PrintedRows.self)
                    try Task.checkCancellation()
                    guard self.photo == photo, let imported else { throw IdentityDocumentScan.Failure.unreadableRows }
                    review(imported.fields)
                }
            } catch {
                guard !Task.isCancelled, self.photo == photo else { return }
                message = newCard ? .identity_scan_either : .identity_scan_failed
            }
            self.photo = nil
        }
        .task(id: photo) {
            guard let photo else { return }
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard self.photo == photo else { return }
            self.photo = nil
            message = newCard ? .identity_scan_either : .identity_scan_failed
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if let focus {
                    Spacer()
                    if focus != .expiry {
                        Button(L10n.text(.mobile_entry_next)) { self.focus = focus == .number ? .birth : .expiry }
                    }
                    Button(L10n.text(.ui_done)) { self.focus = nil }
                }
            }
        }
    }

    @ViewBuilder private var choices: some View {
        MobileCardGuide(back: true).frame(maxWidth: 216)
        Text(L10n.text(newCard ? .identity_scan_either : .mobile_entry_intro))
            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        if photo == nil {
            Button { message = nil; camera = true } label: {
                Label(L10n.text(.mobile_entry_scan), systemImage: "viewfinder")
                    .font(.headline).frame(maxWidth: .infinity)
            }
            .nativeButtonStyle(.prominent).controlSize(.large)
            .accessibilityIdentifier("identity.entry.camera")
            if newCard {
                Button { candidate = nil; reviewingCAN = true } label: {
                    Label(L10n.text(.ro_access_number), systemImage: "number")
                        .font(.headline).frame(maxWidth: .infinity)
                }.nativeButtonStyle().controlSize(.large)
            }
            VStack(spacing: 6) {
                PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
                    Label(L10n.text(.identity_choose), systemImage: "photo")
                        .font(.headline).frame(maxWidth: .infinity)
                }
                .nativeButtonStyle().controlSize(.large)
                .accessibilityIdentifier("identity.entry.photo")
                Text(L10n.text(.mobile_entry_photo_privacy))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                message = nil
                draft.editing = true
            } label: {
                Label(L10n.text(.identity_manual), systemImage: "keyboard")
                    .font(.headline).frame(maxWidth: .infinity)
            }
            .nativeButtonStyle().controlSize(.large)
            .accessibilityIdentifier("identity.entry.manual")
        } else {
            ProgressView(L10n.text(.mobile_entry_scanning))
            Button(L10n.text(.ui_cancel), role: .cancel) { photo = nil }
        }
    }

    @ViewBuilder private var review: some View {
        if draft.scanned == nil {
            MobileCardGuide(back: false, focus: focus?.rawValue).frame(maxWidth: 236)
        }
        Text(L10n.text(draft.scanned == nil ? .mobile_entry_front : .mobile_entry_review))
            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        VStack(spacing: 12) {
            field(.number, .identity_number, .identity_number_hint, value: $draft.number)
            field(.birth, .identity_birth, .identity_birth_hint, value: $draft.birth)
            field(.expiry, .identity_expiry, .identity_expiry_hint, value: $draft.expiry)
        }
        Button {
            focus = nil
            guard ready else { return }
            guard let fields = validated else { message = .identity_invalid; return }
            if let scanned = draft.scanned, let expected = expectedHolderID ?? draft.holder,
               scanned.holderID != expected {
                message = .mobile_entry_mismatch
                return
            }
            message = nil
            read(fields)
        } label: {
            Label(L10n.text(isNFC ? .mobile_entry_nfc : .mobile_entry_reader),
                  systemImage: isNFC ? "wave.3.right.circle" : "creditcard")
                .font(.headline).frame(maxWidth: .infinity)
        }
        .nativeButtonStyle(.prominent).controlSize(.large)
        .disabled(!ready || validated == nil)
        .accessibilityIdentifier("identity.entry.read")
        if !draft.number.isEmpty, !draft.birth.isEmpty, !draft.expiry.isEmpty, validated == nil, focus == nil {
            Text(L10n.text(.identity_invalid)).font(.callout).foregroundStyle(Theme.danger)
        }
        Text(L10n.text(.mobile_entry_no_pin)).font(.footnote).foregroundStyle(.secondary)
        Button(L10n.text(.mobile_entry_change)) { clear() }
            .frame(minHeight: 44)
    }

    private func field(_ field: Field, _ title: L10n.Key, _ hint: L10n.Key, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(L10n.text(title), systemImage: "\(field.rawValue).circle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.brand)
            TextField(field == .number ? "E12345678" : L10n.text(.identity_date_hint),
                      text: value)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospacedDigit())
                .keyboardType(field == .number ? .asciiCapable : .numberPad)
                .autocorrectionDisabled().textInputAutocapitalization(.characters)
                .focused($focus, equals: field)
                .submitLabel(.next)
                .onSubmit { focus = field == .number ? .birth : .expiry }
                .accessibilityLabel(L10n.text(title))
                .accessibilityHint(L10n.text(hint))
                .accessibilityIdentifier("identity.entry.\(title.rawValue)")
            if focus == field {
                Text(L10n.text(hint)).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private static func printedDate(_ text: String) -> String {
        guard text.utf8.count == 8, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return text }
        return "\(text.prefix(2)) \(text.dropFirst(2).prefix(2)) \(text.suffix(4))"
    }

    private var validated: IdentityDocumentScan.Fields? {
        guard let result = IdentityDocumentScan.manual(documentNumber: draft.number, birthDate: draft.birth,
                                                       expiryDate: draft.expiry) else { return nil }
        if let scanned = draft.scanned, scanned.documentNumber == result.documentNumber,
           scanned.birthDate == result.birthDate, scanned.expiryDate == result.expiryDate { return scanned }
        return result
    }

    private func review(_ result: IdentityDocumentScan.Fields, fromSaved: Bool = false) {
        guard let id = result.holderID, (expectedHolderID ?? draft.holder).map({ $0 == id }) ?? true else {
            message = .mobile_entry_mismatch
            return
        }
        message = nil
        draft.fromSaved = fromSaved
        draft.scanned = result
        draft.number = result.documentNumber
        draft.birth = IdentityCardContent.printedDate(result.birthDate)
        draft.expiry = IdentityCardContent.printedDate(result.expiryDate, expiry: true)
        draft.editing = true
    }

    private func clear() {
        focus = nil
        camera = false
        photo = nil
        message = nil
        draft.clear(keepingReader: true)
    }
}

/// The system owns the temporary file. Consume it inside the transfer callback with the
/// shared reader's byte and pixel limits. Only the validated fields leave this scope.
private struct NewCardPhoto: Transferable {
    let fields: IdentityDocumentScan.Fields?
    let can: String?
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { item in
            let input = try await IdentityDocumentScan.scanNewCardPhoto(item.file)
            return NewCardPhoto(fields: input.fields, can: input.can)
        }
    }
}

private struct PrintedRows: Transferable {
    let fields: IdentityDocumentScan.Fields
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { item in
            try await PrintedRows(fields: IdentityDocumentScan.scan(item.file))
        }
    }
}

/// Fictional card front and back. The numbered front markers correspond to the input labels.
private struct MobileCardGuide: View {
    let back: Bool
    var focus: Int?
    private let ink = Color(rgb: 0x254174)
    private let blue = Color(rgb: 0x2350D8)

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            let shape = RoundedRectangle(cornerRadius: w * 0.065)
            ZStack(alignment: .topLeading) {
                shape.fill(LinearGradient(colors: [Color(rgb: 0xFAEAF2), Color(rgb: 0xE0EAFC), Color(rgb: 0xFAF5E9)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                if back {
                    Image(systemName: "cpu").font(.system(size: 0.16 * w)).foregroundStyle(ink)
                        .offset(x: 0.08 * w, y: 0.14 * h)
                    ForEach(0..<4, id: \.self) { row in
                        Capsule().fill(ink.opacity(0.25)).frame(width: w * (row == 2 ? 0.38 : 0.55), height: 4)
                            .offset(x: w * 0.32, y: h * (0.13 + CGFloat(row) * 0.09))
                    }
                    VStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { _ in
                            Text(verbatim: String(repeating: "<", count: 30))
                                .font(.system(size: w * 0.042, weight: .bold, design: .monospaced))
                        }
                    }
                    .frame(width: w * 0.88, height: h * 0.33).foregroundStyle(blue)
                    .background(.white, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(blue, lineWidth: 2))
                    .offset(x: w * 0.06, y: h * 0.56)
                } else {
                    Capsule().fill(ink.opacity(0.25)).frame(width: 0.87 * w, height: 6)
                        .offset(x: w * 0.06, y: h * 0.10)
                    Image(systemName: "person.crop.square.fill")
                        .font(.system(size: w * 0.24)).foregroundStyle(ink.opacity(0.6))
                        .offset(x: 0.06 * w, y: 0.26 * h)
                    ForEach(0..<3, id: \.self) { row in
                        Capsule().fill(ink.opacity(0.22)).frame(width: w * (row == 0 ? 0.42 : 0.27), height: 4)
                            .offset(x: w * 0.36, y: h * (0.25 + CGFloat(row) * 0.11))
                    }
                    marker(1, "E12345678", w).offset(x: w * 0.33, y: h * 0.57)
                    marker(2, "14 06 1990", w).offset(x: w * 0.63, y: h * 0.4)
                    marker(3, "25 11 2035", w).offset(x: w * 0.33, y: h * 0.77)
                }
                shape.strokeBorder(ink.opacity(0.18))
            }
        }
        .aspectRatio(1.586, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func marker(_ number: Int, _ value: String, _ w: CGFloat) -> some View {
        let highlighted = focus == number
        return HStack(spacing: 2) {
            Image(systemName: "\(number).circle.fill")
            Text(verbatim: value)
        }
        .font(.system(size: w * 0.039, weight: .semibold, design: .monospaced))
        .frame(width: w * 0.345, height: w * 0.096)
        .foregroundStyle(highlighted ? .white : blue)
        .background(highlighted ? blue : Color.white, in: RoundedRectangle(cornerRadius: 5))
    }
}
#endif
