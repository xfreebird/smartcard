/// Simulated outputs are labelled on the files themselves. Interactive sessions show a
/// sample-specific result title and keep the portal offline. Isolated Debug screenshots
/// use presentation fixtures for both screens.
struct DemoNotices: Equatable {
    let simulatedResults: Bool
    let replacesBrowser: Bool

    init(demoMode: Bool, screenshotCapture: Bool) {
        simulatedResults = demoMode && !screenshotCapture
        replacesBrowser = demoMode && !screenshotCapture
    }
}
