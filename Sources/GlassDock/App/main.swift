import AppKit

// Entry point. GlassDock is a menu-bar-style "agent" app (LSUIElement in Info.plist): it has no
// Dock icon and no main menu of its own. We start NSApplication by hand instead of using
// SwiftUI's `App` protocol because all of our windows are custom panels managed by controllers.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    // `run()` never returns, so `delegate` stays alive for the app's lifetime.
    withExtendedLifetime(delegate) { app.run() }
}
