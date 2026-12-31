import SwiftUI
import MoldSignKit

/// A native secure field that can show its digits. The control stays secure in both states, so the value never
/// reaches accessibility; the visible digits are a picture drawn over it.
struct RevealablePINField: View {
    @Binding var text: String
    let shown: Bool

    var body: some View {
        SecureField("", text: $text)
            .labelsHidden() // A Form would otherwise reserve its label column and push the digits to the right.
            .foregroundStyle(shown ? Color.clear : Color.primary)
            .overlay(alignment: .leading) {
                if shown {
                    Text(verbatim: text).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(Color.primary)
                        .accessibilityHidden(true).allowsHitTesting(false)
                }
            }
    }
}

struct PINShowButton: View {
    @Binding var shown: Bool

    var body: some View {
        Button { shown.toggle() } label: {
            Label(L10n.text(shown ? .pin_hide : .pin_show), systemImage: shown ? "eye.slash" : "eye")
                .font(.subheadline.weight(.medium)).foregroundStyle(Theme.brand)
                .fixedSize()
                #if os(iOS)
                .frame(minHeight: 36)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pin.show")
    }
}

/// The token's picture, product name, holder and where it is connected.
struct TokenIdentityHeader: View {
    let family: SavedTokenIdentityStore.Entry.Family
    let holder: String
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            TokenDeviceArtwork(family: family)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: family.productName).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(verbatim: holder).font(.headline).lineLimit(2).foregroundStyle(Color.primary)
                if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What a new PIN must satisfy. `met` stays nil until there is something to judge.
struct PINChangeRule: Identifiable, Equatable {
    let title: L10n.Key
    let met: Bool?
    var id: String { title.rawValue }

    static func rules(current: String, new: String, repeated: String, token: Bool) -> [PINChangeRule] {
        let digits = new.utf8.allSatisfy { (48...57).contains($0) }
        let length = token ? 8...16 : CardPINRules.length...CardPINRules.length
        return [
            .init(title: token ? .pin_rule_length_token : .pin_rule_length_card,
                  met: new.isEmpty ? nil : digits && length.contains(new.utf8.count)),
            .init(title: .pin_rule_different, met: new.isEmpty || current.isEmpty ? nil : new != current),
            .init(title: .pin_rule_match, met: new.isEmpty || repeated.isEmpty ? nil : new == repeated)
        ]
    }
}

struct PINRuleList: View {
    let rules: [PINChangeRule]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rules) { rule in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: rule.met == nil ? "circle" : rule.met == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(rule.met == nil ? Color.secondary : rule.met == true ? Theme.success : Theme.warning)
                        .accessibilityHidden(true)
                    Text(L10n.text(rule.title)).foregroundStyle(rule.met == nil ? Color.secondary : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
                .accessibilityValue(rule.met.map { L10n.text($0 ? .pin_rule_met : .pin_rule_unmet) } ?? "")
            }
        }
        .accessibilityIdentifier("pinChange.rules")
    }
}

/// The same disabled entry wherever a PIN can be changed.
struct NewPINWithPUKStub: View {
    var body: some View {
        Button {} label: { Label(L10n.text(.pin_new_with_puk_stub), systemImage: "lock.open.rotation") }
            .disabled(true)
            .accessibilityIdentifier("pin.newWithPUK.unavailable")
    }
}
