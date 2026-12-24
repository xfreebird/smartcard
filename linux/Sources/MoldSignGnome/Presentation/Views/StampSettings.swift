import CAdwaita
import Foundation
import MoldSignKit

/// The same defaults feed the app editor and the previews for incoming signing requests.
final class StampSettings {
    // A combo row reserves most of its width for the subtitle. Keep this guidance
    // above the controls so even long translations leave room for the selected reason.
    let group = preferencesGroup(title: L10n.text(.linux_stamp), description: L10n.text(.reason_setting_detail))
    private let reason: SignatureReasonRows
    private let picture = comboRow(title: L10n.text(.stamp_picture),
                                   labels: [L10n.text(.stamp_picture_arms), L10n.text(.stamp_picture_none),
                                            L10n.text(.linux_stamp_custom)])
    private let choose = actionRow(title: L10n.text(.stamp_picture_choose), icon: "document-open-symbolic")
    private let appLine = adw_switch_row_new()!
    private let controller: AppController
    private let parent: Widget
    private let say: (String) -> Void
    private var syncing = false

    init(parent: Widget, controller: AppController, say: @escaping (String) -> Void) {
        self.controller = controller
        self.parent = parent
        self.say = say
        reason = SignatureReasonRows(controller.signatureReason)
        reason.changed = { controller.setSignatureReason($0) }
        gtk_list_box_row_set_activatable(choose.cast(), 1)
        adw_preferences_row_set_title(appLine.cast(), L10n.text(.stamp_app_line))
        for row in [reason.kind, reason.words, picture, choose, appLine] { groupAdd(group, row) }
        refresh()
        onSignal(picture, "notify::selected") { [weak self] _ in self?.changePicture() }
        onSignal(choose, "activated") { [weak self] in self?.choosePicture() }
        onSignal(appLine, "notify::active") { [weak self] _ in
            guard let self, !self.syncing else { return }
            var stamp = self.controller.requestStamp
            stamp.showsAppName = adw_switch_row_get_active(self.appLine.opaque) != 0
            self.controller.rememberStamp(stamp)
        }
    }

    func refresh() {
        syncing = true
        defer { syncing = false }
        if reason.reason != controller.signatureReason { reason.show(controller.signatureReason) }
        let settings = controller.settings
        let custom = ["svg", "raster"].contains(settings.stampPicture)
        adw_combo_row_set_selected(picture.cast(), custom ? 2 : settings.stampPicture == "none" ? 1 : 0)
        setVisible(choose, custom)
        adw_switch_row_set_active(appLine.opaque, settings.stampShowsAppName ? 1 : 0)
    }

    private func changePicture() {
        guard !syncing else { return }
        var stamp = controller.requestStamp
        switch adw_combo_row_get_selected(picture.cast()) {
        case 1: stamp.emblem = .none
        case 2:
            guard let saved = controller.stampMemory.picture.flatMap(StampPicture.usable) else {
                choosePicture()
                return
            }
            stamp.emblem = StampPicture.emblem(saved)
        default: stamp.emblem = .coatOfArms
        }
        controller.rememberStamp(stamp)
    }

    private func choosePicture() {
        chooseFiles(parent: parent.cast(), title: L10n.text(.linux_stamp_custom), multiple: false,
                    filters: StampPicture.filters) { [weak self] paths in
            guard let self else { return }
            defer { self.refresh() }
            guard let path = paths.first else { return }
            guard let data = StampPicture.usable(at: URL(fileURLWithPath: path)) else {
                self.say(L10n.text(.linux_stamp_invalid))
                return
            }
            var stamp = self.controller.requestStamp
            stamp.emblem = StampPicture.emblem(data)
            self.controller.rememberStamp(stamp)
        }
    }
}
