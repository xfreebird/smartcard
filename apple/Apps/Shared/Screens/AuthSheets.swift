import SwiftUI
import MoldSignKit
#if os(iOS)
import UIKit
#endif

/// The eID uses digit boxes. USB tokens keep their original password and PIN role.
struct PinEntryView: View {
    let request: PinRequest
    /// PIN, whether to keep it, and the card access number when the sheet asked for one.
    let onSubmit: (String, Bool, String?) -> Void
    let onCancel: () -> Void

    @State private var pin = L10n.text(.ui_)
    @State private var number = ""
    @State private var remember: Bool
    @State private var documentsExpanded = false
    @State private var shown = false
    #if os(iOS)
    @State private var scanningNumber = false
    #endif
    @FocusState private var numberFocused: Bool
    init(request: PinRequest, initialPIN: String? = nil,
         onSubmit: @escaping (String, Bool, String?) -> Void, onCancel: @escaping () -> Void) {
        if let initialPIN { _pin = State(initialValue: initialPIN) }
        self.request = request
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        _remember = State(initialValue: request.savePINSelectedByDefault)
    }
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    private var shortViewport: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }
    @FocusState private var focused: Bool

    private var numberValid: Bool { !request.asksAccessNumber || RomanianCEIProfile.acceptsCAN(number) }
    private var valid: Bool { request.accepts(pin) && numberValid }
    private func focusFirstField() {
        if request.asksAccessNumber && !numberValid { numberFocused = true } else { focused = true }
    }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            // Only scroll the context if a long identity, URL or batch exceeds the available space.
            // Keep a single secure field and the action row mounted as input changes.
            ViewThatFits(in: .vertical) {
                context.fixedSize(horizontal: false, vertical: true)
                ScrollView { context }
            }
            .frame(maxHeight: 238, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            entry.padding(.top, 18)
            Divider().padding(.top, 18)
            actions.padding(.top, 14)
        }
        .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 18)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { focusFirstField() }
        #else
        ScrollView {
            VStack(alignment: .leading, spacing: shortViewport ? 10 : 20) {
                context
                entry
            }
            .padding(shortViewport ? 12 : 20)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actions
                .controlSize(.large)
                .frame(maxWidth: 480)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
        .onAppear { focusFirstField() }
        .fullScreenCover(isPresented: $scanningNumber) {
            RomanianCANCamera { code, _ in
                scanningNumber = false
                if RomanianCEIProfile.acceptsCAN(code) { number = code; focused = true } else { numberFocused = true }
            }
        }
        #endif
    }

    private var context: some View {
        VStack(alignment: .leading, spacing: shortViewport ? 8 : 14) {
            PINIdentityHeader(holder: request.holder, identity: request.identity, compact: shortViewport,
                              family: request.tokenPIN?.family)
            if let origin = request.origin {
                Label {
                    Text(verbatim: origin).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("pin.origin")
                } icon: {
                    Image(systemName: "globe").foregroundStyle(Theme.brand)
                }
                if request.usesIDPrimeMPassProvider {
                    Text(L10n.text(.token_safenet_mpass_pin_context))
                        .font(.caption.weight(.semibold))
                        .accessibilityIdentifier("pin.safeNetMPassProvider")
                }
            }
            if !request.documentNames.isEmpty { documents }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// With the access-number row the sheet has two fields: the file names fold away so both stay in view.
    private var foldsDocuments: Bool { shortViewport || (request.asksAccessNumber && request.documentNames.count > 1) }

    private var documents: some View {
        VStack(alignment: .leading, spacing: 8) {
            if foldsDocuments {
                Button { documentsExpanded.toggle() } label: {
                    Label(L10n.text(.ui_pin_documents_selected_count, request.documentNames.count),
                          systemImage: documentsExpanded ? "chevron.up" : "chevron.down")
                }
                .nativeButtonStyle(.automatic)
            } else if request.documentNames.count > 1 {
                Text(L10n.text(.ui_pin_documents_selected_count, request.documentNames.count))
                    .font(.subheadline.weight(.semibold))
            }
            if !foldsDocuments || documentsExpanded {
                if request.documentNames.count == 1, let name = request.documentNames.first {
                    documentRow(name)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(request.documentNames.enumerated()), id: \.offset) { _, name in
                                documentRow(name)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: min(100, CGFloat(request.documentNames.count) * 28))
                    .scrollIndicators(.visible)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
    }

    private func documentRow(_ name: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(verbatim: name).lineLimit(2).truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .help(Text(verbatim: name))
        }
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let kind = request.tokenPIN {
                tokenPIN(kind)
            } else {
                if request.asksAccessNumber { accessNumber }
                if request.country == .romania {
                    PINFieldHeading(title: .ro_pin_title, format: .ro_pin_format)
                } else {
                    PINFieldHeading(title: .ui_qscd_pin, format: .card_pin_format)
                }
                HStack { Spacer(); PINShowButton(shown: $shown) }.padding(.vertical, -6)
                cardPIN.frame(maxWidth: .infinity)
                if cardFormatError {
                    Label(L10n.text(request.country == .romania ? .ro_pin_format : .card_pin_format), systemImage: "exclamationmark.circle.fill")
                        .font(.callout).foregroundStyle(Theme.danger)
                }
            }
            if let left = request.attemptsLeft {
                Label(L10n.text(.ui_attempts_left_count, left), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(left <= 2 ? Theme.warning : .secondary)
                    .font(.subheadline.weight(.medium))
            }
            if request.canRemember {
                Toggle(isOn: $remember) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text(.token_pin_remember))
                        #if os(macOS)
                        Text(L10n.text(.pin_save_mac_help)).font(.caption).foregroundStyle(.secondary)
                        #else
                        Text(L10n.text(.pin_storage_line)).font(.caption).foregroundStyle(.secondary)
                        #endif
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("pin.remember")
            }
        }
    }

    private func tokenPIN(_ kind: USBTokenPIN) -> some View {
        let title = request.usesIDPrimeMPassProvider ? L10n.Key.token_mpass_sac_pin_label : kind.entryLabel
        let instructions = request.usesIDPrimeMPassProvider ? L10n.Key.token_mpass_sac_pin_hint : kind.instructions
        let error = kind.formatError(pin, editing: focused)
        let notice: L10n.Key = request.usesIDPrimeMPassProvider ? .pin_mpass_notice :
            kind == .safeNetSignature ? .pin_signature_notice : .pin_attempt_notice
        return VStack(alignment: .leading, spacing: 8) {
            PINFieldHeading(title: request.usesIDPrimeMPassProvider ? .ui_pin : title, format: kind.formatLabel)
            // Keep paste and editing native. Never normalize a credential. It is visible only on request.
            RevealablePINField(text: $pin, shown: shown)
                .focused($focused)
                .signingPINField(kind: kind, focused: focused, invalid: error != nil)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .accessibilityLabel(L10n.text(title))
                .accessibilityIdentifier("pin.input")
                .accessibilityHint(L10n.text(error ?? instructions))
                .onSubmit { submit() }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if error != nil {
                    Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
                }
                Text(L10n.text(error ?? notice)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                PINShowButton(shown: $shown)
            }
            .font(.callout)
            .foregroundStyle(error != nil ? Theme.danger : Color.secondary)

        }
    }

    private var cardFormatError: Bool {
        !pin.isEmpty && !request.accepts(pin) &&
            (!focused || pin.utf8.count > (request.takesLetters ? RomanianCEIProfile.PINRole.maximumLength : 8) ||
                !pin.utf8.allSatisfy { request.takesLetters ? (0x20...0x7E).contains($0) : (48...57).contains($0) })
    }

    /// The six digits printed on a Romanian CEI. They open the card's NFC channel and are not a secret
    /// of the holder, so they are shown as typed. Asked for once: the saved card keeps them.
    private var accessNumber: some View {
        VStack(alignment: .leading, spacing: 8) {
            PINFieldHeading(title: .ro_access_number, format: .ro_access_number_format)
            HStack(spacing: 10) {
                ZStack {
                    TextField(L10n.text(.ui_), text: $number)
                        .focused($numberFocused)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .textFieldStyle(.plain)
                        .focusEffectDisabled()
                        .foregroundStyle(.clear)
                        .tint(.clear)
                        .frame(maxWidth: 280, minHeight: 44, maxHeight: 44)
                        .accessibilityLabel(L10n.text(.ro_access_number))
                        .accessibilityHint(L10n.text(.ro_access_number_format))
                        .accessibilityIdentifier("pin.accessNumber")
                        .onChange(of: number) { _, value in
                            let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                            if digits != value { number = digits }
                            if digits.count == 6 && numberFocused { focused = true }
                        }
                    HStack(spacing: 6) {
                        ForEach(0..<6, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(i == number.count && numberFocused ? Theme.brand : .secondary.opacity(0.4), lineWidth: 1.5)
                                .frame(maxWidth: 40, minHeight: 44, maxHeight: 44)
                                .overlay {
                                    if i < number.count {
                                        Text(verbatim: String(Array(number)[i])).font(.title3.monospacedDigit()).accessibilityHidden(true)
                                    }
                                }
                        }
                    }
                    .frame(maxWidth: 280)
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onTapGesture { numberFocused = true }
                #if os(iOS)
                Button { numberFocused = false; focused = false; scanningNumber = true } label: {
                    Image(systemName: "camera").frame(width: 44, height: 44)
                }
                .nativeButtonStyle(.automatic)
                .accessibilityLabel(L10n.text(.ro_can_scan))
                .accessibilityIdentifier("pin.accessNumber.scan")
                #endif
                Spacer(minLength: 0)
            }
            Text(L10n.text(.ro_access_number_kept)).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 6)
    }

    private var cardPIN: some View {
        ZStack {
            // Native secure input remains accessible and tappable; the boxes render its masked value.
            SecureField(L10n.text(.ui_), text: $pin)
                .focused($focused)
                #if os(iOS)
                // Digits first for everyone; the key that brings the letters is there for a changed Romanian PIN.
                .keyboardType(request.takesLetters ? .numbersAndPunctuation : .numberPad)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(maxWidth: 376, minHeight: 48, maxHeight: 48)
                .accessibilityLabel(L10n.text(request.country == .romania ? .ro_pin_title : .ui_qscd_pin))
                .accessibilityHint(L10n.text(request.country == .romania ? .ro_pin_format : .card_pin_format))
                .accessibilityIdentifier("pin.input")
                .onSubmit { submit() }
            HStack(spacing: 6) {
                ForEach(0..<request.boxes(typed: pin.count), id: \.self) { i in
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(cardFormatError ? Theme.danger : i == pin.count && focused ? Theme.brand : .secondary.opacity(0.4), lineWidth: 1.5)
                        .frame(maxWidth: 40, minHeight: 48, maxHeight: 48)
                        .overlay {
                            if i < pin.count {
                                if shown { Text(verbatim: String(Array(pin)[i])).font(.title3.monospacedDigit()).accessibilityHidden(true) }
                                else { Circle().frame(width: 8, height: 8) }
                            }
                        }
                }
            }
            .frame(maxWidth: request.boxes(typed: pin.count) == 6 ? 280 : 376)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            #if os(macOS)
            Spacer()
            #endif
            Button(L10n.text(.ui_cancel), role: .cancel) { focused = false; onCancel() }
                .nativeButtonStyle(.automatic)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("pin.cancel")
            #if os(iOS)
            Spacer()
            #endif
            Button(L10n.text(.ui_sign)) { submit() }
                .nativeButtonStyle(.prominent)
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
                .accessibilityIdentifier("pin.submit")
        }
    }

    private func submit() {
        guard valid else { return }
        focused = false
        numberFocused = false
        shown = false
        onSubmit(pin, remember && request.canRemember, request.asksAccessNumber ? number : nil)
    }
}

struct PINIdentityHeader: View {
    let holder: String
    let identity: PINPromptIdentity?
    var compact = false
    var family: SavedTokenIdentityStore.Entry.Family? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let family, !compact {
                TokenDeviceArtwork(family: family)
            } else if !compact {
                Image(systemName: "person.text.rectangle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.brand)
                    .frame(width: 42, height: 42)
                    .background(Theme.brandSoft, in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let family { Text(verbatim: family.productName).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                Text(verbatim: identity?.holder ?? holder)
                    .font(.title3.weight(.semibold))
                if let identity {
                    if let organization = identity.organization { Text(verbatim: organization) }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            Text(verbatim: identity.expiry)
                            Text(verbatim: "·").accessibilityHidden(true)
                            Text(verbatim: identity.fingerprint).monospaced()
                        }.fixedSize()
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: identity.expiry)
                            Text(verbatim: identity.fingerprint).monospaced()
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}

struct PINFieldHeading: View {
    let title: L10n.Key
    let format: L10n.Key
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.text(title)).font(.headline).fixedSize()
                Spacer(minLength: 8)
                Text(L10n.text(format)).font(.subheadline).foregroundStyle(.secondary).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.text(title)).font(.headline)
                Text(L10n.text(format)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true) // The secure control announces its own role and format.
    }
}

extension View {
    /// `letters`: a Romanian signing PIN, which may hold letters; digits stay first on its keyboard.
    func signingPINField(kind: USBTokenPIN?, focused: Bool, invalid: Bool, letters: Bool = false) -> some View {
        let color: Color = invalid ? Theme.danger : focused ? Theme.brand : .secondary.opacity(0.45)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        return self
            #if os(iOS)
            .keyboardType(kind == .ePass2003 ? .asciiCapable : letters ? .numbersAndPunctuation : .asciiCapableNumberPad)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            #endif
            .textFieldStyle(.plain)
            .focusEffectDisabled()
            .font(.system(.title3, design: .monospaced))
            .multilineTextAlignment(.leading)
            .padding(.leading, 38).padding(.trailing, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Theme.surfaceRaised, in: shape)
            .overlay(alignment: .leading) {
                Image(systemName: "lock.fill").foregroundStyle(focused ? Theme.brand : Color.secondary)
                    .padding(.leading, 14).accessibilityHidden(true).allowsHitTesting(false)
            }
            .overlay { shape.strokeBorder(color, lineWidth: focused || invalid ? 1.8 : 1).allowsHitTesting(false) }
            .privacySensitive()
    }
}

enum PINSaveField: Hashable { case pin, confirmation }

/// The owner can check the identity and confirm the value before placing it in the vault.
/// This form never tests a PIN against the token.
struct PINSaveFields: View {
    let kind: USBTokenPIN?
    /// The card's own PIN rule and its name: a Romanian CEI signs with its signing PIN.
    var country: CardCountry = .moldova
    @Binding var pin: String
    @Binding var confirmation: String
    @Binding var saveFailed: Bool
    let validPIN: Bool
    var focus: FocusState<PINSaveField?>.Binding
    let save: () -> Void
    @State private var shown = false

    private var inputError: L10n.Key? {
        if let kind { return kind.formatError(pin, editing: focus.wrappedValue == .pin) }
        let least = romanian ? RomanianCEIProfile.PINRole.signing.minimumLength : 4
        return !pin.isEmpty && !validPIN && (pin.count >= least || focus.wrappedValue != .pin) ? format : nil
    }

    private var romanian: Bool { kind == nil && country == .romania }
    private var title: L10n.Key { kind?.entryLabel ?? (romanian ? .ro_pin_title : .ui_pin) }
    private var format: L10n.Key { kind?.formatLabel ?? (romanian ? .ro_pin_format : .card_pin_format) }

    private var mismatch: Bool {
        validPIN && !confirmation.isEmpty && confirmation != pin &&
            (confirmation.utf8.count >= pin.utf8.count || focus.wrappedValue != .confirmation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PINFieldHeading(title: title, format: format)
            RevealablePINField(text: $pin, shown: shown)
                .focused(focus, equals: .pin)
                .signingPINField(kind: kind, focused: focus.wrappedValue == .pin, invalid: inputError != nil, letters: romanian)
                .contentShape(Rectangle())
                .onTapGesture { focus.wrappedValue = .pin }
                .accessibilityLabel(L10n.text(title))
                .accessibilityHint(L10n.text(format))
                .accessibilityIdentifier("card.pin.input")
                .submitLabel(.next)
                .onSubmit { if validPIN { focus.wrappedValue = .confirmation } }
                .onChange(of: pin) { _, value in
                    confirmation = ""
                    if !value.isEmpty { saveFailed = false }
                }
            HStack {
                Text(L10n.text(.card_pin_confirm)).font(.headline).accessibilityHidden(true)
                Spacer(minLength: 8)
                PINShowButton(shown: $shown)
            }.padding(.top, 4)
            RevealablePINField(text: $confirmation, shown: shown)
                .focused(focus, equals: .confirmation)
                .signingPINField(kind: kind, focused: focus.wrappedValue == .confirmation, invalid: mismatch, letters: romanian)
                .contentShape(Rectangle())
                .onTapGesture { focus.wrappedValue = .confirmation }
                .accessibilityLabel(L10n.text(.card_pin_confirm))
                .accessibilityIdentifier("card.pin.confirm")
                .onSubmit { save() }
            if let message = saveFailed ? L10n.Key.card_pin_save_failed : inputError ?? (mismatch ? .card_pin_mismatch : nil) {
                Label(L10n.text(message), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.danger).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// docs/10 §4.3 consent sheet for a bridge request (SEC-02).
struct ConsentView: View {
    let consent: ConsentRequest
    let onAnswer: (_ approved: Bool, _ trust: Bool) -> Void
    @State private var trust = false

    private var showsPaths: Bool { !consent.request.inputPaths.isEmpty || consent.request.outputPath != nil }

    private var filePaths: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Label(L10n.text(.ui_documents), systemImage: "doc.richtext").fontWeight(.semibold)
                ForEach(Array(consent.documentNames.enumerated()), id: \.offset) { _, path in
                    Text(verbatim: path).fixedSize(horizontal: false, vertical: true)
                }
                if let output = consent.request.outputPath {
                    Divider()
                    Label(L10n.text(.bridge_output_path), systemImage: "folder").fontWeight(.semibold)
                    Text(verbatim: output).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .frame(height: 176)
        .scrollIndicators(.visible)
    }

    private var documentNames: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(consent.documentNames.enumerated()), id: \.offset) { _, name in
                    Label(name, systemImage: "doc.richtext")
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: min(132, CGFloat(consent.documentNames.count) * 34))
        .scrollIndicators(.visible)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack(spacing: Theme.Space.m) {
                Image(systemName: "globe").font(.system(size: 26)).foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: consent.request.origin ?? consent.originHost).font(.title3.weight(.semibold))
                    Text(L10n.text(.ui_requests_a_signature)).foregroundStyle(.secondary)
                }
            }
            CardSurface(padding: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    if showsPaths { filePaths } else { documentNames }
                    Label(consent.contentSummary, systemImage: "doc.on.doc")
                        .foregroundStyle(.secondary)
                    if let digest = consent.request.contentSHA256 {
                        Text(verbatim: "SHA-256  \(digest)")
                            .font(.caption.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if let format = consent.request.format {
                        Label(signatureLabels(format), systemImage: "signature")
                    }
                    Label(L10n.text(.ui_value_mdqsign, consent.holder), systemImage: "person.text.rectangle")
                    if consent.request.usesIDPrimeMPassProvider {
                        Label(L10n.text(.token_safenet_mpass_approval), systemImage: "lock.shield")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("consent.safeNetMPassProvider")
                    }
                    if consent.request.remoteCard {
                        Label(L10n.text(.phone_pin_on_phone), systemImage: "iphone")
                    }
                }
                .font(.subheadline)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            #if os(iOS)
            ScrollView { summary }.scrollBounceBehavior(.basedOnSize)
            #else
            summary
            #endif
            if consent.canTrust && !consent.request.isUSBToken {
                Toggle(L10n.text(.ui_trust_this_site_for_10_minutes), isOn: $trust)
                    .accessibilityIdentifier("consent.trust")
            }
            HStack {
                Button(L10n.text(.ui_refuse), role: .cancel) { onAnswer(false, false) }
                    .nativeButtonStyle(.automatic)
                    .accessibilityIdentifier("consent.refuse")
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    onAnswer(true, consent.canTrust && !consent.request.isUSBToken && trust)
                } label: {
                    Label(L10n.text(.ui_sign), systemImage: consent.hasStoredPIN ? "touchid" : "lock")
                }
                .nativeButtonStyle(.prominent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Space.xl)
        #if os(macOS)
        .frame(width: showsPaths ? 520 : 380)
        #endif
    }
}
