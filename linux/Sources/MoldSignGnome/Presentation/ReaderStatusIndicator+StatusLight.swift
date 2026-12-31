/// The footer indicator lives in the design system, which knows nothing of the app's status light.
extension ReaderStatusIndicator {
    func update(_ status: StatusLight) {
        update(text: status.headline ?? status.text, tone: Tone(rawValue: status.light.rawValue),
               detail: status.detail, count: status.countText, accessibleText: status.text)
    }
}
