import AppKit
import Observation

/// Publishes whether the frontmost app is full screen on a given screen.
///
/// macOS has no single "a full-screen space is active" notification, so we combine:
///  * space changes and frontmost-app changes, which are the instant triggers, and
///  * a light 1-second poll as a safety net (e.g. a video player entering full screen without a
///    space change notification reaching us).
/// The check itself asks the focused window for its `AXFullScreen` attribute, and falls back to
/// "a normal-level window covers the whole screen" when Accessibility isn't granted.
@MainActor
@Observable
final class FullscreenDetector {
    private(set) var isFullscreen = false

    @ObservationIgnored var screenProvider: () -> NSScreen? = { NSScreen.screens.first }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            tokens.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.check()
                    // Full-screen transitions animate for ~0.7 s; check again once they settle.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.check() }
                }
            })
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }

    func check() {
        let value = computeIsFullscreen()
        if value != isFullscreen { isFullscreen = value }
    }

    private func computeIsFullscreen() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid(),
              let screen = screenProvider() else { return false }

        if AX.isTrusted {
            guard let window = AX.focusedWindow(pid: front.processIdentifier) else { return false }
            guard AX.isFullScreen(window) else { return false }
            // Only count it if the full-screen window is on the dock's screen.
            if let frame = AX.frame(window) {
                return frame.intersects(AX.axRect(fromScreenRect: screen.frame))
            }
            return true
        }

        // Fallback without Accessibility: look for a layer-0 window of the frontmost app that
        // covers the entire screen.
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let target = AX.axRect(fromScreenRect: screen.frame)
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == front.processIdentifier,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { continue }
            if abs(bounds.width - target.width) < 1 && abs(bounds.height - target.height) < 1 && bounds.origin == target.origin {
                return true
            }
        }
        return false
    }
}
