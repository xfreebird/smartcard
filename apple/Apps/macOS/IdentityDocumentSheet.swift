import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit

/// An optional, local read. Selecting a file only fills the form. A separate action talks to the card.
struct IdentityDocumentSheet: View {
    let card: CardSlot
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.controlActiveState) private var activeState
    @State private var closing = false
    @State private var choosing = false
    @State private var camera = false
    @State private var entering = false
    @State private var scanned = false
    @State private var number = ""
    @State private var birth = ""
    @State private var expiry = ""
    @State private var message: L10n.Key?
    @State private var job: Task<Void, Never>?
    @State private var reading = false
    @State private var rememberAccess = false
    @State private var usingSavedAccess = false
    @State private var scanID: UUID?
    @FocusState private var focus: PrintedField?

    private var fields: IdentityDocumentScan.Fields? {
        IdentityDocumentScan.manual(documentNumber: number, birthDate: birth, expiryDate: expiry)
    }

    // Setup may span removal so the owner can show the back to the camera. A new
    // insertion must present the original certificate before Read card becomes available.
    private var inserted: CardSlot? {
        guard let selected = model.selectedCard, !model.cardIsOnPhone,
              selected.reader == card.reader, let certificate = card.certificate,
              selected.certificate?.der == certificate.der else { return nil }
        return selected
    }

    private var savedAccess: Bool {
        guard let id = card.certificate?.sha1Hex else { return false }
        return model.hasStoredIdentityAccess(certID: id)
    }

    private var canRead: Bool {
        guard let inserted else { return false }
        return model.canReadIdentityDocument(for: inserted)
    }

    var body: some View {
        let document = inserted.flatMap { model.identityDocument(for: $0) }
        VStack(alignment: .leading, spacing: 18) {
            Label(L10n.text(document == nil ? .identity_title : .identity_details),
                  systemImage: "person.text.rectangle")
                .font(.title2.weight(.semibold))
            if let document {
                details(document)
                accessControls
            } else if camera {
                IdentityCamera(expectedHolderID: card.certificate?.subjectSerialNumber) { result in
                    guard camera, !closing else { return }
                    camera = false
                    review(result)
                } capture: { frame in
                    guard camera, !closing else { return }
                    camera = false
                    scan { try await IdentityDocumentScan.scan(frame) }
                } failed: { error in
                    guard camera, !closing else { return }
                    camera = false
                    message = error
                }
            } else if job != nil {
                HStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    Text(L10n.text(usingSavedAccess ? .identity_saved_reading : (reading ? .identity_reading : .identity_scanning)))
                }.frame(maxWidth: .infinity, minHeight: 110)
            } else if entering {
                entry
                if !savedAccess {
                    Toggle(L10n.text(.identity_remember), isOn: $rememberAccess)
                        .accessibilityIdentifier("identity.remember")
                }
            } else if savedAccess {
                Label(L10n.text(.identity_access_intro), systemImage: "touchid")
                    .fixedSize(horizontal: false, vertical: true)
                accessControls
            } else {
                introduction
            }
            if let message {
                Label(L10n.text(message), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("identity.error")
            }
            if (entering || savedAccess) && inserted == nil && !reading && !camera {
                Label(L10n.text(.identity_reinsert), systemImage: "creditcard")
                    .foregroundStyle(Theme.brand)
            }
            if job == nil && !camera && (!entering || inserted != nil) {
                Label(L10n.text(.identity_private), systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            actions(hasDocument: document != nil)
        }
        .padding(24).frame(width: 582, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .privacySensitive()
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.jpeg, .heic, .heif, .png, .tiff]) { result in
            guard job == nil, !camera else { return }
            switch result {
            case .success(let url): scan { try await IdentityDocumentScan.scan(url) }
            case .failure: message = .identity_scan_failed
            }
        }
        .task(id: scanID) {
            guard let id = scanID else { return }
            // A cold accurate model can spend minutes compiling. Cap the entire scan, including fallback.
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard scanID == id else { return }
            reset()
            message = .identity_scan_failed
        }
        .onChange(of: document != nil) { old, present in if old && !present { close() } }
        .onChange(of: model.cardIsOnPhone) { _, phone in if phone { close() } }
        .onChange(of: model.selectedCard) { _, selected in
            guard let selected, let certificate = selected.certificate else { return }
            // A second reader can become the fallback while the original card is in front of the camera.
            if selected.reader == card.reader && certificate.der != card.certificate?.der { close() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in close() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in close() }
        .onDisappear { reset() }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text(.identity_introduction)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 22) {
                CardGuide(back: true).frame(width: 194)
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.text(.identity_back)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        if IdentityCamera.available {
                            Button {
                                message = nil
                                camera = true
                            } label: {
                                Label(L10n.text(.identity_camera), systemImage: "camera")
                            }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("identity.camera")
                        }
                        Button(L10n.text(.identity_choose)) { choosing = true }
                            .accessibilityIdentifier("identity.choose")
                    }.controlSize(.large)
                    if message == .identity_camera_denied {
                        Button(L10n.text(.identity_camera_settings)) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                NSWorkspace.shared.open(url)
                            }
                        }.buttonStyle(.link)
                    }
                }
            }
        }
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text(scanned ? .identity_review : .identity_front)).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 22) {
                VStack(spacing: 8) {
                    CardGuide(back: false, focus: focus) { focus = $0 }
                        .frame(width: 288)
                    Text(L10n.text(.identity_example)).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 10) {
                    field(.number, value: $number)
                    field(.birth, value: $birth)
                    field(.expiry, value: $expiry)
                }
                .opacity(activeState == .inactive ? 0 : 1)
            }
            if let focus {
                Text(L10n.text(focus.hint)).foregroundStyle(.secondary)
            }
            if fields == nil && !number.isEmpty && !birth.isEmpty && !expiry.isEmpty && message == nil {
                Text(L10n.text(.identity_invalid)).foregroundStyle(.secondary)
            }
        }
    }

    private func field(_ item: PrintedField, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L10n.text(item.title), systemImage: "\(item.rawValue).circle.fill")
                .font(.body.weight(.medium)).foregroundStyle(focus == item ? Theme.brand : .primary)
            TextField(item == .number ? "E12345678" : L10n.text(.identity_date_hint), text: value)
                .textFieldStyle(.roundedBorder).controlSize(.large).autocorrectionDisabled()
                .focused($focus, equals: item)
                .accessibilityLabel(L10n.text(item.title)).accessibilityHint(L10n.text(item.hint))
                .accessibilityIdentifier("identity.field.\(item.rawValue)")
                .onChange(of: value.wrappedValue) { _, text in
                    message = nil
                    if text.count > 32 { value.wrappedValue = String(text.prefix(32)) }
                }
        }
    }

    private func actions(hasDocument: Bool) -> some View {
        HStack(spacing: 12) {
            if hasDocument {
                Button(L10n.text(.identity_clear), role: .destructive) {
                    model.clearIdentityDocument()
                    close()
                }.accessibilityIdentifier("identity.clear")
                Spacer()
                Button(L10n.text(.ui_done)) { close() }.keyboardShortcut(.defaultAction)
            } else {
                if !reading {
                    Button(L10n.text(entering || camera ? .ui_back : .identity_manual)) {
                        let manual = !entering && !camera
                        reset()
                        entering = manual
                        focus = manual ? .number : nil
                    }.buttonStyle(.link).accessibilityIdentifier("identity.method")
                }
                Spacer()
                Button(L10n.text(.ui_cancel)) { close() }.keyboardShortcut(.cancelAction)
                if savedAccess && !entering && !camera && job == nil {
                    Button(L10n.text(.identity_read)) { read(saved: true) }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .disabled(!canRead).accessibilityIdentifier("identity.readSaved")
                } else if entering && job == nil {
                    Button(L10n.text(.identity_read)) { read() }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .disabled(fields == nil || !canRead)
                        .accessibilityIdentifier("identity.read")
                }
            }
        }
    }

    @ViewBuilder private var accessControls: some View {
        if let id = card.certificate?.sha1Hex {
            VStack(alignment: .leading, spacing: 6) {
                if savedAccess {
                    HStack {
                        Label(L10n.text(.identity_access_saved), systemImage: "key.fill")
                        Spacer()
                        Button(L10n.text(.identity_access_forget), role: .destructive) {
                            message = model.forgetIdentityAccess(certID: id) ? nil : .identity_access_delete_failed
                        }
                        .disabled(!model.canChangeSigningMethod).accessibilityIdentifier("identity.forget")
                    }
                    Text(L10n.text(.identity_access_explain)).font(.callout).foregroundStyle(.secondary)
                } else if let inserted {
                    Button(L10n.text(.identity_access_save)) { saveAccess(for: inserted) }
                        .disabled(!model.canChangeSigningMethod).accessibilityIdentifier("identity.save")
                        .help(L10n.text(.identity_access_explain))
                    Text(L10n.text(.identity_access_explain)).font(.callout).foregroundStyle(.secondary)
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveAccess(for selected: CardSlot) {
        do {
            try model.saveIdentityAccess(for: selected)
            message = nil
        } catch { message = .identity_access_error }
    }

    private func details(_ doc: IdentityDocument) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L10n.text(.identity_chip), systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.brand)
            HStack(alignment: .top, spacing: 22) {
                DocumentPortrait(data: doc.portrait)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                    detail(.identity_name, doc.fullName ?? [doc.surname, doc.givenNames].joined(separator: " "))
                    detail(.identity_number, doc.documentNumber)
                    detail(.identity_personal, doc.personalNumber)
                    detail(.identity_birth, IdentityCardContent.printedDate(doc.fullBirthDate ?? doc.birthDate))
                    detail(.identity_expiry, IdentityCardContent.printedDate(doc.expiryDate, expiry: true))
                    detail(.identity_sex, doc.sex == "<" ? nil : doc.sex)
                    detail(.identity_nationality, doc.nationality)
                    detail(.identity_state, doc.issuingState)
                    detail(.identity_place, doc.birthPlace)
                    detail(.identity_address, doc.address)
                }
            }
            .opacity(activeState == .inactive ? 0 : 1)
            .accessibilityIdentifier("identity.document")
            if let until = card.certificate?.notAfter {
                Divider()
                Label(L10n.text(.ui_certificate_valid_until_value, until.formatted(date: .long, time: .omitted)),
                      systemImage: "signature")
                    .foregroundStyle(.secondary).accessibilityIdentifier("identity.signingExpiry")
            }
        }
    }

    @ViewBuilder private func detail(_ key: L10n.Key, _ text: String?) -> some View {
        if let text, !text.isEmpty {
            GridRow {
                Text(L10n.text(key)).foregroundStyle(.secondary)
                Text(verbatim: text).fontWeight(.medium)
            }.accessibilityElement(children: .combine)
        }
    }

    private func review(_ result: IdentityDocumentScan.Fields) {
        message = nil
        guard let id = result.holderID, id == card.certificate?.subjectSerialNumber else {
            message = .identity_mismatch
            return
        }
        number = String(result.documentNumber.prefix { $0 != "<" })
        birth = IdentityCardContent.printedDate(result.birthDate)
        expiry = IdentityCardContent.printedDate(result.expiryDate, expiry: true)
        scanned = true
        entering = true
    }

    private func scan(_ operation: @escaping () async throws -> IdentityDocumentScan.Fields) {
        message = nil
        let id = UUID()
        scanID = id
        job = Task { @MainActor in
            defer {
                if scanID == id {
                    scanID = nil
                    job = nil
                }
            }
            do {
                let result = try await operation()
                guard !Task.isCancelled, scanID == id else { return }
                review(result)
            } catch {
                if !Task.isCancelled, scanID == id { message = .identity_scan_failed }
            }
        }
    }

    private func read(saved: Bool = false) {
        let input = fields
        guard let inserted, job == nil, canRead, saved ? savedAccess : input != nil else { return }
        focus = nil
        message = nil
        reading = true
        usingSavedAccess = saved
        job = Task { @MainActor in
            defer { job = nil; reading = false; usingSavedAccess = false }
            do {
                if saved {
                    try await model.readUsingSavedAccess(for: inserted)
                } else if let input {
                    try await model.readIdentityDocument(for: inserted, documentNumber: input.documentNumber,
                                                         birthDate: input.birthDate, expiryDate: input.expiryDate)
                } else { return }
                guard !Task.isCancelled else { return }
                if rememberAccess && !saved { saveAccess(for: inserted) }
                clearFields()
            } catch is CancellationError {
                if !Task.isCancelled && !saved { message = .identity_failed }
            } catch let error as AppModel.CardStorageError {
                if !Task.isCancelled {
                    switch error {
                    case .invalidAccess: message = .identity_access_invalid
                    case .unavailable: message = .identity_failed
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                switch error as? TravelDocumentReader.Failure {
                case .wrongCard: message = .identity_mismatch
                case .authenticationFailed, .invalidInput: message = .identity_auth_failed
                case .readerBusy: message = .identity_reader_busy
                case .applicationUnavailable: message = .identity_unavailable
                case .fileUnavailable: message = .identity_missing_data
                case .integrityFailed, .invalidDocument, .invalidResponse: message = .identity_integrity
                default: message = .identity_failed
                }
            }
        }
    }

    private func reset() {
        camera = false
        scanID = nil
        job?.cancel()
        job = nil
        clearFields()
        message = nil
    }

    private func clearFields() {
        number = ""
        birth = ""
        expiry = ""
        entering = false
        scanned = false
        rememberAccess = false
        focus = nil
    }

    private func close() {
        guard !closing else { return }
        closing = true
        reset()
        dismiss()
    }
}

/// Decode with the same size and type limits as the card face.
private struct DocumentPortrait: View {
    let data: Data
    @State private var thumbnail: CGImage?
    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        ZStack {
            if let thumbnail, redaction.isEmpty {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "person.crop.rectangle").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .frame(width: 102, height: 136)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: data) {
            thumbnail = nil
            let bytes = data
            let decoded = await Task.detached(priority: .userInitiated) { IDCardFace.thumbnail(bytes) }.value
            if !Task.isCancelled { thumbnail = decoded }
        }
        .onDisappear { thumbnail = nil }
    }
}

private enum PrintedField: Int, CaseIterable {
    case number = 1, birth, expiry
    var title: L10n.Key {
        switch self {
        case .number: .identity_number
        case .birth: .identity_birth
        case .expiry: .identity_expiry
        }
    }
    var hint: L10n.Key {
        switch self {
        case .number: .identity_number_hint
        case .birth: .identity_birth_hint
        case .expiry: .identity_expiry_hint
        }
    }
}

/// Schematic of the Moldovan ID. Only the three locations needed for access are interactive.
/// The examples never change to reflect a person's data.
private struct CardGuide: View {
    let back: Bool
    var focus: PrintedField? = nil
    var select: (PrintedField) -> Void = { _ in }
    private let ink = Color(rgb: 0x273A70)
    private let blue = Color(rgb: 0x214CCD)

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            let shape = RoundedRectangle(cornerRadius: 0.055 * w)
            ZStack(alignment: .topLeading) {
                shape.fill(LinearGradient(colors: [Color(rgb: 0xF6EAF1), Color(rgb: 0xE6EDFC), Color(rgb: 0xF8F4E9)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                if back {
                    Image(systemName: "cpu").font(.system(size: w * 0.15)).foregroundStyle(ink)
                        .offset(x: w * 0.08, y: h * 0.14)
                    ForEach(0..<4, id: \.self) { row in
                        line(w * (row == 2 ? 0.36 : 0.52)).offset(x: w * 0.34, y: h * (0.13 + Double(row) * 0.09))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(0..<3, id: \.self) { _ in
                            Text(verbatim: "‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹")
                                .font(.system(size: w * 0.043, weight: .bold, design: .monospaced))
                        }
                    }
                    .foregroundStyle(blue).frame(width: w * 0.89, height: h * 0.33)
                    .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(blue, lineWidth: 2))
                    .offset(x: w * 0.055, y: h * 0.58)
                } else {
                    HStack {
                        Text(verbatim: "REPUBLICA MOLDOVA")
                        Spacer()
                        Text(verbatim: "CARTE DE IDENTITATE")
                    }.font(.system(size: w * 0.033, weight: .bold)).foregroundStyle(ink)
                        .frame(width: w * 0.88).offset(x: w * 0.06, y: h * 0.09)
                    Image(systemName: "person.fill").resizable().scaledToFit()
                        .foregroundStyle(ink.opacity(0.42)).frame(width: w * 0.19, height: h * 0.42, alignment: .bottom)
                        .padding(.horizontal, w * 0.02).background(ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                        .offset(x: w * 0.07, y: h * 0.26)
                    line(w * 0.32).offset(x: w * 0.36, y: h * 0.26)
                    line(w * 0.25).offset(x: w * 0.36, y: h * 0.38)
                    line(w * 0.055).offset(x: w * 0.36, y: h * 0.54)
                    line(w * 0.11).offset(x: w * 0.48, y: h * 0.54)
                    marker(.number, "E12345678").offset(x: w * 0.35, y: h * 0.62)
                    marker(.birth, "14 06 1990").offset(x: w * 0.65, y: h * 0.46)
                    marker(.expiry, "25 11 2035").offset(x: w * 0.35, y: h * 0.78)
                    Image(systemName: "signature").font(.system(size: 19)).foregroundStyle(ink.opacity(0.5))
                        .offset(x: w * 0.75, y: h * 0.78)
                }
                shape.strokeBorder(ink.opacity(0.18)).allowsHitTesting(false)
            }
        }.aspectRatio(1.586, contentMode: .fit).accessibilityHidden(true)
    }

    private func line(_ width: CGFloat) -> some View {
        Capsule().fill(ink.opacity(0.26)).frame(width: width, height: 5)
    }

    private func marker(_ field: PrintedField, _ example: String) -> some View {
        let selected = focus == field
        return Button { select(field) } label: {
            HStack(spacing: 3) {
                Image(systemName: "\(field.rawValue).circle.fill").font(.system(size: 14))
                Text(verbatim: example).font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            }.frame(width: 90, height: 23)
                .foregroundStyle(selected ? .white : blue)
                .background(selected ? blue : Color.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(blue, lineWidth: selected ? 2 : 1))
        }.buttonStyle(.plain).focusable(false).help(L10n.text(field.title))
    }
}
