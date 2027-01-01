import SwiftUI
import MoldSignKit

struct CardCountrySettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Toggle(L10n.text(.ro_feature_enabled), isOn: Binding(
            get: { model.romanianIDEnabled }, set: model.setRomanianIDEnabled
        ))
        .disabled(!model.canChangeCardCountry)
        .accessibilityIdentifier("settings.romanianID")
        if model.romanianIDEnabled {
            Picker(L10n.text(.card_country), selection: Binding(get: { model.cardCountry }, set: { value in
                if let value { model.selectCardCountry(value) }
            })) {
                if model.cardCountry == nil { Text(L10n.text(.card_country_choose)).tag(Optional<CardCountry>.none) }
                Text(L10n.text(.card_country_md)).tag(Optional(CardCountry.moldova))
                Text(L10n.text(.card_country_ro)).tag(Optional(CardCountry.romania))
            }
            .disabled(!model.canChangeCardCountry)
            .accessibilityIdentifier("settings.cardCountry")
        }
    }
}
