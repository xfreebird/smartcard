import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The eID uses digit boxes. USB tokens need an unmodified password and manual entry.
struct PinEntryView: View {
    let request: PinRequest
    let onSubmit: (String, Bool) -> Void
    let onCancel: () -> Void

    @State private var pin = L10n.text(.ui_)
    @State private var remember = true
    @State private var documentsExpanded = false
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

    private var valid: Bool { request.accepts(pin) }

    var body: some View {
        ScrollView {
            VStack(spacing: shortViewport ? 8 : Theme.Space.l) {
                if !shortViewport { Image(systemName: "lock.fill").font(.system(size: 28)).foregroundStyle(Theme.brand) }
                if shortViewport {
                    HStack {
                        Text(L10n.text(request.isUSBToken ? .ui_pin : .ui_qscd_pin)).font(.headline)
                        Text(L10n.text(.ui_for_value, request.holder)).foregroundStyle(.secondary)
                    }.font(.subheadline)
                } else {
                    VStack(spacing: 4) {
                        Text(L10n.text(request.isUSBToken ? .ui_pin : .ui_qscd_pin)).font(.title3.weight(.semibold))
                        Text(L10n.text(.ui_for_value, request.holder)).foregroundStyle(.secondary)
                    }
                }
                if let origin = request.origin {
                    Text(verbatim: origin)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("pin.origin")
                }
                if !request.documentNames.isEmpty {
                    VStack(alignment: .center, spacing: 6) {
                        if shortViewport {
                            Button { documentsExpanded.toggle() } label: {
                                Label(L10n.text(.ui_pin_documents_selected_count, request.documentNames.count),
                                      systemImage: documentsExpanded ? "chevron.up" : "chevron.down")
                            }
                            .nativeButtonStyle(.automatic)
                        } else {
                            Text(L10n.text(.ui_pin_documents_selected_count, request.documentNames.count))
                                .font(.subheadline.weight(.semibold))
                        }
                        if !shortViewport || documentsExpanded {
                            ScrollView {
                                VStack(alignment: .center, spacing: 4) {
                                    ForEach(Array(request.documentNames.enumerated()), id: \.offset) { _, name in
                                        Label(name, systemImage: "doc").lineLimit(2).truncationMode(.middle)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .center)
                            }
                            // A batch can contain more rows than fit in the sheet.  The count
                            // remains visible and the scroll indicator makes the rest explicit.
                            .frame(maxHeight: min(132, CGFloat(request.documentNames.count) * 32))
                            .scrollIndicators(.visible)
                        }
                    }
                    .font(.caption)
                }
                if let kind = request.tokenPIN {
                    tokenPIN(kind)
                } else {
                    cardPIN
                }

                if request.canRemember {
                    Toggle(isOn: $remember) {
                        Text(L10n.text(.ui_remember_pin_touch_id_face_id))
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                }
                if let left = request.attemptsLeft {
                    Label(L10n.text(.ui_attempts_left_count, left), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(left <= 2 ? Theme.warning : .secondary)
                        .font(.subheadline)
                }
                #if os(macOS)
                actions
                #endif
            }
            .multilineTextAlignment(.center)
            .padding(shortViewport ? 12 : Theme.Space.xl)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        #if os(macOS)
        .frame(minWidth: 340, idealHeight: 440)
        #else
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
        #endif
        .onAppear { focused = true }
    }

    private func tokenPIN(_ kind: USBTokenPIN) -> some View {
        VStack(spacing: 8) {
            // Never truncate or filter a pasted password into a different, valid PIN.
            SecureField(L10n.text(kind.hint), text: $pin)
                .focused($focused)
                #if os(iOS)
                .keyboardType(kind == .ePass2003 ? .asciiCapable : .asciiCapableNumberPad)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .frame(maxWidth: 376)
                .accessibilityIdentifier("pin.input")
                .onSubmit { submit() }
            Text(L10n.text(kind.instructions))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var cardPIN: some View {
        ZStack {
            // Native secure input remains accessible and tappable; the boxes render its masked value.
            SecureField(L10n.text(.ui_), text: $pin)
                .focused($focused)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(maxWidth: 376, minHeight: 48, maxHeight: 48)
                .accessibilityLabel(L10n.text(.ui_pin))
                .accessibilityIdentifier("pin.input")
                .onChange(of: pin) { _, value in pin = String(value.filter(\.isNumber).prefix(8)) }
                .onSubmit { submit() }
            HStack(spacing: 6) {
                ForEach(0..<8, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(i == pin.count && focused ? Theme.brand : .secondary.opacity(0.4), lineWidth: 1.5)
                        .frame(maxWidth: 40, minHeight: 48, maxHeight: 48)
                        .overlay { if i < pin.count { Circle().frame(width: 8, height: 8) } }
                }
            }
            .frame(maxWidth: 376)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    private var actions: some View {
        HStack {
            Button(L10n.text(.ui_cancel), role: .cancel) { focused = false; onCancel() }
                .nativeButtonStyle(.automatic)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("pin.cancel")
            Spacer()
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
        onSubmit(pin, remember && request.canRemember)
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
