import Foundation

/// The choice "Show the window when the app starts". Off, a plain start stays in the background, but only
/// where the app can run without a window and be opened again. Pure: `MoldSignApp` says what the activation is.
enum LaunchWindowPolicy {
    /// What an activation of the application is.
    enum Activation: Equatable {
        /// The first activation of a process started plainly (applications list, terminal).
        case launch
        /// The first activation of a process started with `--background` (login startup).
        case backgroundLaunch
        /// Someone asks for the window: the app was started again while it runs, or it runs as a D-Bus service.
        case request
    }

    /// Why a plain start shows the window although the choice is off. The preference row says so.
    enum Obstacle: Equatable {
        /// A hidden app is opened by starting it again, and that reaches it only over the session bus.
        case cannotReopen
        /// Nothing keeps the app running without a window: "Run in the background" is off, or it has no work there.
        case noBackgroundWork
    }

    static func activation(first: Bool, backgroundArgument: Bool, service: Bool) -> Activation {
        guard first else { return .request }
        if backgroundArgument { return .backgroundLaunch }
        return service ? .request : .launch
    }

    /// Whether the activation asks for no window. The answer still passes `ActivationPolicy` (allowed background
    /// work, never before the first presentation), which is all `--background` ever had to pass.
    static func asksForBackground(_ activation: Activation, showWindowAtLaunch: Bool, canReopen: Bool) -> Bool {
        switch activation {
        case .request: return false
        case .backgroundLaunch: return true
        case .launch: return !showWindowAtLaunch && canReopen
        }
    }

    static func obstacle(canReopen: Bool, backgroundAllowed: Bool) -> Obstacle? {
        if !canReopen { return .cannotReopen }
        return backgroundAllowed ? nil : .noBackgroundWork
    }
}
