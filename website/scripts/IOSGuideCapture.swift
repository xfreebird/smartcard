// Compiled only in the capture script's disposable copy of the Debug iOS target.
// Opens the page or sheet of one guide scene, which a person reaches by tapping.
#if os(iOS) && DEBUG && targetEnvironment(simulator)
import SwiftUI

enum GuideCapture {
    static let scene = ProcessInfo.processInfo.environment["MSIGN_GUIDE_SCENE"] ?? ""
    /// The stamp preview shows the time of the status bar; saved documents the day of their signature.
    static let clock = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: Date()) ?? Date()
    static let signedAt = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 7, hour: 10, minute: 15)) ?? Date()

    /// Stamp settings are the second section of Settings: bring its heading right under the title bar.
    @MainActor static func showStampSettings() async {
        guard scene == "stamp-settings" else { return }
        // The first move folds the large title, which moves the rows once more.
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(500))
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            guard let list = windows.lazy.compactMap({ settingsList(in: $0) }).first,
                  let first = list.layoutAttributesForItem(at: IndexPath(item: 0, section: 1)) else { continue }
            let heading: CGFloat = 48
            let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            list.setContentOffset(CGPoint(x: 0, y: min(end, first.frame.minY - heading - list.adjustedContentInset.top)), animated: false)
        }
    }

    /// A form in a small iPad sheet ends below its edge: scroll just enough to show the last field or rule of a section.
    @MainActor static func reveal(section: Int, clearance: CGFloat) async {
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(500))
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            guard let list = windows.lazy.compactMap({ sheetList(in: $0, sections: section + 1) }).first,
                  let last = list.layoutAttributesForItem(at: IndexPath(item: list.numberOfItems(inSection: section) - 1, section: section))
            else { continue }
            let end = last.frame.maxY + clearance - (list.bounds.height - list.adjustedContentInset.bottom)
            if end > list.contentOffset.y { list.setContentOffset(CGPoint(x: 0, y: end), animated: false) }
        }
    }

    /// The front sheet comes last in the window.
    @MainActor private static func sheetList(in view: UIView, sections: Int) -> UICollectionView? {
        for child in view.subviews.reversed() {
            if let found = sheetList(in: child, sections: sections) { return found }
        }
        guard let list = view as? UICollectionView, list.numberOfSections >= sections else { return nil }
        return list
    }

    @MainActor private static func settingsList(in view: UIView) -> UICollectionView? {
        if let list = view as? UICollectionView, list.numberOfSections > 3, list.window != nil { return list }
        return view.subviews.lazy.compactMap { settingsList(in: $0) }.first
    }

    /// The sample contract under the names a person's own signed documents could have.
    static func documents(in directory: URL) -> [URL] {
        let env = ProcessInfo.processInfo.environment
        let sample = env["MSIGN_GUIDE_CONTRACT"].flatMap { FileManager.default.contents(atPath: $0) } ?? Data()
        return (env["MSIGN_GUIDE_NAMES"] ?? "").split(separator: ":").map { name in
            let url = directory.appendingPathComponent(String(name))
            try? sample.write(to: url)
            return url
        }
    }
}

/// Pushes the scene's page once the page before it is on screen, so the Back button is the real one.
private struct GuideRoute<Destination: View>: ViewModifier {
    let scenes: Set<String>
    @ViewBuilder let destination: () -> Destination
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: $shown, destination: destination)
            .task {
                guard scenes.contains(GuideCapture.scene), !shown else { return }
                try? await Task.sleep(for: .milliseconds(300))
                shown = true
            }
    }
}

private struct GuideSettingsPage: View {
    var body: some View {
        switch GuideCapture.scene {
        case "cards", "card-details": SavedCardPINsView()
        default: USBTokenSettingsView()
        }
    }
}

private struct GuideCardPage: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let card = model.registeredCards.first { RegisteredMobileCardView(id: card.id) }
    }
}

extension View {
    func guideSettingsRoute() -> some View {
        modifier(GuideRoute(scenes: ["cards", "card-details", "tokens", "pin-change", "pin-changed"]) { GuideSettingsPage() })
    }

    func guideCardRoute() -> some View {
        modifier(GuideRoute(scenes: ["card-details"]) { GuideCardPage() })
    }
}
#endif
