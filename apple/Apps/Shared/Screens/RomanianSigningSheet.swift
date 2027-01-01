import SwiftUI
import MoldSignKit

struct RomanianSigningSheet: View {
    let request: RomanianSigningRequest
    let submit: (RomanianSigningCredentials?) -> Void
    @State private var can = ""
    @State private var pin = ""
    private var credentials: RomanianSigningCredentials {
        .init(can: request.contactless ? can : nil, pin: pin)
    }
    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 18) {
            Label(L10n.text(.ro_signing_title), systemImage: "person.text.rectangle")
                .font(.title2.bold())
            if let holder = request.holder { Text(holder).font(.headline) }
            Label(request.name, systemImage: "doc").lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
            Text(L10n.text(.ro_signing_pin)).font(.headline)
            SecureField(L10n.text(.ro_signing_pin), text: $pin)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("roSigning.pin")
            Text(L10n.text(.ro_pin_hint)).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L10n.text(.ui_cancel)) { submit(nil) }.keyboardShortcut(.cancelAction)
                Button(L10n.text(.ui_sign)) { submit(credentials) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!request.accepts(credentials)).accessibilityIdentifier("roSigning.submit")
            }
        }
        .padding(28).frame(width: 430)
        .accessibilityIdentifier("roSigning.sheet")
        .onDisappear { pin = "" }
        #else
        NavigationStack {
            Form {
                Section {
                    Text(request.name).textSelection(.enabled)
                    if let holder = request.holder { Text(holder) }
                }
                if request.contactless {
                    RomanianCANEntry(can: $can)
                }
                if !request.contactless || RomanianCEIProfile.acceptsCAN(can) {
                    Section {
                        SecureField(L10n.text(.ro_signing_pin), text: $pin)
                            .keyboardType(.numberPad).textContentType(.none)
                            .accessibilityIdentifier("roSigning.pin")
                    } footer: { Text(L10n.text(.ro_pin_hint)) }
                }
                Section { Text(L10n.text(.ro_signing_scope)).foregroundStyle(.secondary) }
                Section {
                    Button(L10n.text(.ui_sign)) { submit(credentials) }
                        .disabled(!request.accepts(credentials)).accessibilityIdentifier("roSigning.submit")
                }
            }
            .navigationTitle(L10n.text(.ro_signing_title))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.ui_cancel)) { submit(nil) }.accessibilityIdentifier("roSigning.cancel")
                }
            }
        }.accessibilityIdentifier("roSigning.sheet")
            .onChange(of: can) { _, _ in pin = "" }
            .onDisappear { can = ""; pin = "" }
        #endif
    }
}
