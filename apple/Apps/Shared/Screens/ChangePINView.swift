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

/// Change the PIN of the card in the reader: the current PIN, the new one twice, then the card's own steps.
/// The PINs live only in this view while it is open.
struct ChangePINView: View {
    let card: CardSlot
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var repeated = ""
    @State private var running = false
    @State private var outcome: PINChangeOutcome?
    @State private var saveAuthority: AppModel.PINSaveAuthority?
    @FocusState private var focus: Field?
    private enum Field { case current, new, repeated }

    /// What keeps the change from starting, once enough was typed to say so.
    private var hint: String? {
        if new.count == CardPINRules.length, new == current { return L10n.text(.pin_change_same) }
        if !repeated.isEmpty, repeated.count >= new.count, repeated != new { return L10n.text(.pin_change_mismatch) }
        if !current.isEmpty, current.count < CardPINRules.length, !new.isEmpty { return L10n.text(.pin_change_current_length) }
        return nil
    }

    private var canSubmit: Bool {
        !running && authorityIsCurrent && model.canChangeCardPIN(for: card) && CardPINRules.isChangeableCurrent(current) &&
            CardPINRules.isValidNew(new) && new == repeated && new != current
    }

    private var authorityIsCurrent: Bool {
        saveAuthority.map { model.pinSaveAuthorityIsCurrent($0, for: card.certificate) } ?? false
    }

    var body: some View {
        #if os(iOS)
        content
            .navigationTitle(L10n.text(.pin_change_title))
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
                }
            }
            .interactiveDismissDisabled(running)
        #else
        VStack(spacing: 0) {
            Text(L10n.text(.pin_change_title)).font(.headline).padding(.top, Theme.Space.l)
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
        .frame(width: 440)
        .interactiveDismissDisabled(running)
        #endif
    }

    private var content: some View {
        Form {
            if let outcome, outcome.isFinal {
                Section { result(outcome) }
            } else {
                if let outcome { Section { result(outcome) } }
                Section {
                    field(.pin_change_current, text: $current, field: .current, digitsOnly: false, id: "pinChange.current")
                    field(.pin_change_new, text: $new, field: .new, digitsOnly: true, id: "pinChange.new")
                    field(.pin_change_repeat, text: $repeated, field: .repeated, digitsOnly: true, id: "pinChange.repeat")
                } header: {
                    Text(L10n.text(.pin_change_intro)).textCase(nil)
                } footer: {
                    if let hint { Text(hint).foregroundStyle(Theme.warning).accessibilityIdentifier("pinChange.hint") }
                }
                .disabled(running)
                if running {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text((model.pinChangeStep ?? .checkingCard).text)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("pinChange.progress")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if saveAuthority == nil { saveAuthority = model.pinSaveAuthority(for: card.certificate) }
            focus = .current
        }
        .onChange(of: !running && (model.pinChangeCard != card || (saveAuthority != nil && !authorityIsCurrent)), initial: true) { _, stale in
            // The operation itself makes the reader busy. Keep its result visible.
            guard stale else { return }
            focus = nil
            current = ""; new = ""; repeated = ""
            if outcome == nil { outcome = .unavailable }
        }
    }

    private func field(_ title: L10n.Key, text: Binding<String>, field: Field, digitsOnly: Bool, id: String) -> some View {
        SecureField(L10n.text(title), text: text)
            .focused($focus, equals: field)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .onChange(of: text.wrappedValue) { _, value in
                let kept = value.filter { digitsOnly ? ("0"..."9").contains($0) : $0.isASCII && !$0.isWhitespace }
                text.wrappedValue = String(kept.prefix(CardPINRules.length))
            }
            .onSubmit { advance(from: field) }
            .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func result(_ outcome: PINChangeOutcome) -> some View {
        let lines = outcome.lines
        Label {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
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

    private var cancelButton: some View {
        Button(L10n.text(.ui_cancel), role: .cancel) {
            focus = nil
            dismiss()
        }
        .disabled(running)
        .accessibilityIdentifier("pinChange.cancel")
    }

    private var submitButton: some View {
        Button(L10n.text(.pin_change_title)) { submit() }
            .disabled(!canSubmit)
            .accessibilityIdentifier("pinChange.submit")
    }

    private var doneButton: some View {
        Button(L10n.text(.ui_done)) { dismiss() }.accessibilityIdentifier("pinChange.close")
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
        running = true
        outcome = nil
        Task {
            let result = await model.changeCardPIN(for: card, current: current, new: new, authority: saveAuthority,
                onPINStorageAuthorityChanged: { self.saveAuthority = $0 })
            running = false
            outcome = result
            if result.isFinal {
                current = ""; new = ""; repeated = ""
            } else if case .stopped(.wrongPIN, _) = result {
                // The typed current PIN was refused: it is typed again, never sent again as it is.
                current = ""
                focus = .current
            }
        }
    }
}
