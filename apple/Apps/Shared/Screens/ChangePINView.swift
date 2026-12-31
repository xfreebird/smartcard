import SwiftUI
import MoldSignKit

#if os(iOS)
extension View {
    /// Keep the captured insertion and the destination alive even when the reader
    /// becomes busy and the button that opened the form disappears.
    func pinChangeDestination(_ target: Binding<CardSlot?>) -> some View {
        navigationDestination(isPresented: Binding(
            get: { target.wrappedValue != nil },
            set: { if !$0 { target.wrappedValue = nil } }
        )) {
            if let card = target.wrappedValue { ChangePINView(card: card) }
        }
    }
}
#endif

/// What the sheet shows when a change ended, for a card and for a token.
private struct PINChangeResultText {
    let lines: [String]
    let succeeded: Bool
    let isFinal: Bool

    init(_ outcome: PINChangeOutcome) {
        lines = outcome.lines
        succeeded = outcome.succeeded
        isFinal = outcome.isFinal
    }

    init(_ report: TokenPINChangeReport) {
        var lines: [String]
        switch report.end {
        case .changed(let checked):
            lines = [L10n.text(.pin_change_done)] + (checked ? [] : [L10n.text(.token_change_postcheck)])
            (succeeded, isFinal) = (true, true)
        case .wrongCurrent:
            // The count the token reported is shown under its name.
            lines = [L10n.text(.token_change_wrong)]
            (succeeded, isFinal) = (false, false)
        case .blocked:
            lines = [L10n.text(.token_change_blocked), L10n.text(.token_change_blocked_help)]
            (succeeded, isFinal) = (false, true)
        case .unknown:
            lines = [L10n.text(.token_change_unknown)]
            (succeeded, isFinal) = (false, true)
        case .refused:
            lines = [L10n.text(.token_change_refused)]
            (succeeded, isFinal) = (false, false)
        case .notSent(let next):
            lines = [L10n.text(.token_change_not_sent), L10n.text(next)]
            (succeeded, isFinal) = (false, false)
        case .cancelled:
            lines = [L10n.text(.token_change_not_sent)]
            (succeeded, isFinal) = (false, false)
        case .unavailable:
            lines = [L10n.text(.token_change_not_sent), L10n.text(.token_change_other_token)]
            (succeeded, isFinal) = (false, true)
        }
        if report.removedSavedPIN { lines.append(L10n.text(.token_change_saved_removed)) }
        self.lines = lines
    }
}

#if DEBUG
/// Staged states for previews and hosted fixtures. The digits are fictional and nothing is submitted.
enum PINChangePreview: String, CaseIterable {
    case form, typed, few, progress, changed, wrong, blocked, unknown

    var report: TokenPINChangeReport? {
        switch self {
        case .changed: return .init(.changed(checked: true), removedSavedPIN: true)
        case .wrong: return .init(.wrongCurrent(4), removedSavedPIN: true)
        case .blocked: return .init(.blocked, removedSavedPIN: true)
        case .unknown: return .init(.unknown, removedSavedPIN: true)
        default: return nil
        }
    }
}
#endif

/// Change the PIN of the card or USB token in the reader: the current PIN, the new one twice, then the device's own
/// steps. The PINs live only in this view while it is open.
struct ChangePINView: View {
    let card: CardSlot
    #if DEBUG
    var preview: PINChangePreview? = nil
    #endif
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var repeated = ""
    @State private var shown = false
    @State private var running = false
    @State private var outcome: PINChangeResultText?
    @State private var attempts: TokenPINAttempts?
    @State private var newPINSaved = false
    @State private var saveFailed = false
    @State private var saveAuthority: AppModel.PINSaveAuthority?
    @FocusState private var focus: Field?
    private enum Field { case current, new, repeated }

    private var token: USBTokenPIN? { card.certificate?.tokenPIN }

    /// What keeps the change from starting, once enough was typed to say so.
    private var hint: String? {
        if token == nil, !current.isEmpty, current.count < CardPINRules.length, !new.isEmpty {
            return L10n.text(.pin_change_current_length)
        }
        if let token, let error = token.formatError(current, editing: focus == .current) { return L10n.text(error) }
        return nil
    }

    private var targetIsReady: Bool {
        token == nil ? model.canChangeCardPIN(for: card) : model.canChangeTokenPIN(for: card)
    }

    private var pinsAreValid: Bool {
        if let token { return model.tokenPINInputIssue(token, current: current, new: new, repeated: repeated) == nil }
        return CardPINRules.isChangeableCurrent(current) && CardPINRules.isValidNew(new) && new == repeated && new != current
    }

    private var canSubmit: Bool {
        !running && authorityIsCurrent && targetIsReady && pinsAreValid && attempts?.tooFew != true
    }

    private var authorityIsCurrent: Bool {
        saveAuthority.map { model.pinSaveAuthorityIsCurrent($0, for: card.certificate) } ?? false
    }

    private var title: String { L10n.text(token == nil ? .pin_change_title : .token_change_pin) }

    var body: some View {
        #if os(iOS)
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                if outcome?.isFinal == true {
                    ToolbarItem(placement: .confirmationAction) { doneButton }
                } else {
                    ToolbarItem(placement: .cancellationAction) { cancelButton }
                    ToolbarItem(placement: .confirmationAction) { submitButton }
                    // A number pad has no return key and covers the lower fields.
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        if focus == .repeated {
                            Button(L10n.text(.ui_done)) { focus = nil }.accessibilityIdentifier("pinChange.hideKeyboard")
                        } else {
                            Button(L10n.text(.mobile_entry_next)) { focus = focus == .current ? .new : .repeated }
                                .accessibilityIdentifier("pinChange.next")
                        }
                    }
                }
            }
            .interactiveDismissDisabled(running)
        #else
        VStack(spacing: 0) {
            Text(title).font(.headline).padding(.top, Theme.Space.l)
            content
            HStack {
                if outcome?.isFinal == true {
                    Spacer()
                    doneButton.keyboardShortcut(.defaultAction)
                } else {
                    cancelButton.keyboardShortcut(.cancelAction)
                    Spacer()
                    submitButton.keyboardShortcut(.defaultAction)
                }
            }
            .padding(Theme.Space.l)
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(running)
        #endif
    }

    private var content: some View {
        Form {
            if let certificate = card.certificate, let token {
                Section {
                    TokenIdentityHeader(family: token.family, holder: certificate.holder, detail: card.reader)
                        .accessibilityIdentifier("pinChange.token")
                    if let attempts, outcome?.isFinal != true {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(attempts.text).font(.callout)
                            if attempts.tooFew {
                                Text(L10n.text(.token_attempts_low)).font(.callout).foregroundStyle(Theme.danger)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("pinChange.attempts")
                    }
                }
            }
            if let outcome {
                Section {
                    result(outcome)
                    if token != nil && outcome.succeeded { saveNewPIN }
                }
            }
            if outcome?.isFinal != true {
                Section {
                    field(token == nil ? .pin_change_current : .token_change_current, text: $current, field: .current, id: "pinChange.current")
                    field(token == nil ? .pin_change_new : .token_change_new, text: $new, field: .new, id: "pinChange.new")
                    field(token == nil ? .pin_change_repeat : .token_change_repeat, text: $repeated, field: .repeated, id: "pinChange.repeat")
                    PINRuleList(rules: PINChangeRule.rules(current: current, new: new, repeated: repeated, token: token != nil))
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        if token == nil { Text(L10n.text(.pin_change_intro)).textCase(nil) }
                        Spacer(minLength: 8)
                        PINShowButton(shown: $shown).textCase(nil)
                    }
                } footer: {
                    if token != nil {
                        Text(L10n.text(.token_change_note)).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("pinChange.note")
                    }
                }
                .disabled(running)
                if running {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(token == nil ? (model.pinChangeStep ?? .checkingCard).text
                                              : (model.tokenPINChangeStep ?? .checkingCard).text)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("pinChange.progress")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .privacySensitive()
        .onAppear {
            if saveAuthority == nil { saveAuthority = model.pinSaveAuthority(for: card.certificate) }
            #if DEBUG
            if let preview = preview ?? stagedPreview { stage(preview); return }
            #endif
            focus = .current
        }
        .task {
            guard token != nil, attempts == nil else { return }
            let status = await model.readTokenPINAttempts(for: card)
            if attempts == nil { attempts = status }
        }
        .onDisappear {
            wipe()
            // Nobody is left to read the result. Too late once the PIN is sent, and then it does nothing.
            if token != nil, running { model.cancelTokenPINChange() }
        }
        .onChange(of: !running && !targetIsCurrent, initial: true) { _, stale in
            // The operation itself makes the reader busy. Keep its result visible.
            guard stale else { return }
            focus = nil
            wipe()
            if outcome == nil {
                outcome = token == nil ? PINChangeResultText(PINChangeOutcome.unavailable) : PINChangeResultText(TokenPINChangeReport(.unavailable))
            }
        }
    }

    private var targetIsCurrent: Bool {
        (token == nil ? model.pinChangeCard : model.tokenPINChangeCard) == card && (saveAuthority == nil || authorityIsCurrent)
    }

    private func wipe() {
        current = ""; new = ""; repeated = ""
        shown = false
    }

    private func field(_ title: L10n.Key, text: Binding<String>, field: Field, id: String) -> some View {
        let digitsOnly = field != .current
        let invalid = field == .current && hint != nil
        return VStack(alignment: .leading, spacing: 5) {
            Text(L10n.text(title)).font(.subheadline.weight(.medium)).accessibilityHidden(true)
            RevealablePINField(text: text, shown: shown)
                .focused($focus, equals: field)
                .signingPINField(kind: field == .current ? token : nil, focused: focus == field, invalid: invalid)
                .contentShape(Rectangle())
                .onTapGesture { focus = field }
                .accessibilityLabel(L10n.text(title))
                .accessibilityIdentifier(id)
                .onChange(of: text.wrappedValue) { _, value in
                    // A token's PIN is never shortened or cleaned up: the checklist and the hint say what is wrong.
                    guard token == nil else { return }
                    let kept = value.filter { digitsOnly ? ("0"..."9").contains($0) : $0.isASCII && !$0.isWhitespace }
                    text.wrappedValue = String(kept.prefix(CardPINRules.length))
                }
                .onSubmit { advance(from: field) }
            if invalid, let hint {
                Text(hint).font(.callout).foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pinChange.hint")
            }
        }
        #if os(iOS)
        .listRowSeparator(.hidden)
        #endif
    }

    private func result(_ outcome: PINChangeResultText) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(outcome.lines.enumerated()), id: \.offset) { index, line in
                    Text(line).font(index == 0 ? .body.weight(.semibold) : .callout)
                        .foregroundStyle(index == 0 ? .primary : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } icon: {
            Image(systemName: outcome.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(outcome.succeeded ? Theme.success : Theme.warning)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(outcome.succeeded ? "pinChange.done" : "pinChange.stopped")
    }

    @ViewBuilder private var saveNewPIN: some View {
        if newPINSaved {
            Label(L10n.text(.token_change_new_saved), systemImage: "lock.fill")
                .foregroundStyle(Theme.success).accessibilityIdentifier("pinChange.newPINSaved")
        } else if !new.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button { saveNew() } label: {
                    Label(L10n.text(.token_change_save_new), systemImage: "key").foregroundStyle(Theme.brand)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("pinChange.saveNew")
                Text(L10n.text(.pin_storage_line)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if saveFailed {
            Label(L10n.text(.card_pin_save_failed), systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(Theme.danger)
        }
    }

    private var cancelButton: some View {
        Button(L10n.text(.ui_cancel), role: .cancel) {
            // Refused once the PIN is on its way: the sheet then stays for the result.
            if running, !model.cancelTokenPINChange() { return }
            focus = nil
            wipe()
            dismiss()
        }
        .disabled(running && !(token != nil && model.canCancelTokenPINChange))
        .accessibilityIdentifier("pinChange.cancel")
    }

    private var submitButton: some View {
        Button(title) { submit() }
            .disabled(!canSubmit)
            .accessibilityIdentifier("pinChange.submit")
    }

    private var doneButton: some View {
        Button(L10n.text(.ui_done)) { wipe(); dismiss() }.accessibilityIdentifier("pinChange.close")
    }

    private func advance(from field: Field) {
        switch field {
        case .current: focus = .new
        case .new: focus = .repeated
        case .repeated: submit()
        }
    }

    private func submit() {
        guard canSubmit, let saveAuthority else { return }
        focus = nil
        shown = false
        running = true
        outcome = nil
        Task {
            if token == nil { await changeCard(saveAuthority) } else { await changeToken(saveAuthority) }
        }
    }

    private func changeCard(_ authority: AppModel.PINSaveAuthority) async {
        let result = await model.changeCardPIN(for: card, current: current, new: new, authority: authority,
            onPINStorageAuthorityChanged: { self.saveAuthority = $0 })
        running = false
        outcome = PINChangeResultText(result)
        if result.isFinal {
            wipe()
        } else if case .stopped(.wrongPIN, _) = result {
            // The typed current PIN was refused: it is typed again, never sent again as it is.
            current = ""
            focus = .current
        }
    }

    private func changeToken(_ authority: AppModel.PINSaveAuthority) async {
        let report = await model.changeTokenPIN(for: card, current: current, new: new, repeated: repeated, authority: authority,
            onPINStorageAuthorityChanged: { self.saveAuthority = $0 })
        running = false
        let text = PINChangeResultText(report)
        outcome = text
        if let left = report.attempts { attempts = left }
        if case .changed = report.end {
            // Only the new PIN stays, for the separate choice to save it, until the sheet closes.
            current = ""; repeated = ""
        } else if text.isFinal {
            wipe()
        } else if case .wrongCurrent = report.end {
            current = ""
            focus = .current
        }
    }

    private func saveNew() {
        guard let saveAuthority else { return }
        newPINSaved = model.saveChangedTokenPIN(new, for: card, authority: saveAuthority)
        saveFailed = !newPINSaved
        new = ""
    }

    #if DEBUG
    private var stagedPreview: PINChangePreview? {
        guard model.isScreenshotCapture, let sheet = ProcessInfo.processInfo.environment["MSIGN_CAPTURE_SHEET"],
              sheet.hasPrefix("tokenPIN-") else { return nil }
        return PINChangePreview(rawValue: String(sheet.dropFirst(9)))
    }

    private func stage(_ preview: PINChangePreview) {
        switch preview {
        case .form: break
        case .few: attempts = .remaining(1)
        case .typed, .progress: current = "12345678"; new = "87654321"; repeated = preview == .typed ? "8765" : new
        case .wrong: new = "87654321"; repeated = new; attempts = .remaining(4)
        case .changed: new = "87654321"
        case .blocked, .unknown: break
        }
        running = preview == .progress
        outcome = preview.report.map { PINChangeResultText($0) }
    }
    #endif
}
