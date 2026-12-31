import SwiftUI

/// A failed signature in the Sign list. Without a timestamp it also explains why internet is
/// needed and what can be signed without it.
struct SigningErrorNotice: View {
    let message: String
    let needsInternet: Bool
    var identifier: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier ?? "sign.error")
            if needsInternet { OfflineSigningHelpButton() }
        }
    }
}

struct OfflineSigningHelpButton: View {
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Label(L10n.text(.offline_help_action), systemImage: "wifi.slash")
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .contentShape(Rectangle())
        }
        #if os(macOS)
        .buttonStyle(.link)
        #else
        .buttonStyle(.borderless)
        #endif
        .accessibilityIdentifier("sign.offlineHelp")
        .sheet(isPresented: $showing) { OfflineSigningHelpSheet().appPreferences() }
    }
}

struct OfflineSigningHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text(.offline_help_title)).font(.title2.bold())
            explanation
            HStack {
                Spacer()
                done.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 460)
        #else
        NavigationStack {
            ScrollView { explanation.padding(24).frame(maxWidth: .infinity, alignment: .leading) }
                .navigationTitle(L10n.text(.offline_help_title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { done } }
        }
        .presentationDetents([.medium, .large])
        #endif
    }

    private var done: some View {
        Button(L10n.text(.ui_done)) { dismiss() }.accessibilityIdentifier("sign.offlineHelp.done")
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text(.offline_help_why))
            VStack(alignment: .leading, spacing: 6) {
                Label(L10n.text(.offline_help_action), systemImage: "wifi.slash").font(.headline)
                Text(L10n.text(.offline_help_how))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sign.offlineHelp.text")
    }
}
