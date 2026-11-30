import AppKit
import Observation

/// Publishes whether an app is full screen on the dock's screen.
///
/// macOS has no single "a full-screen space is active" notification, so we combine:
///  * space changes and frontmost-app changes, which are the instant triggers, and
///  * a light polling timer as a safety net (e.g. a video player entering full screen without a
///    space change notification reaching us).
///
/// First, two direct "what kind of Space is this?" checks (see SpaceInfo.swift):
///  A. The window server's Space type for the dock's display (what Ice and AltTab use). When it
///     gives a definite answer, that answer wins.
///  B. A public-API probe window that can't enter full-screen Spaces.
///
/// Then, if neither is available, three checks on the frontmost app; any one of them counts:
///  1. Accessibility: *any* window of the frontmost app has `AXFullScreen` = true. Only checking the
///     focused window misses apps whose focused element is a panel or sheet.
///  2. Window list: a normal-level window of the frontmost app spans the screen's full width and
///     nearly all of its height. "Nearly", because on notched MacBooks full-screen windows usually
///     stop below the camera housing, so an exact-size match fails.
///  3. Menu bar: in a full-screen space the menu bar window is off screen (until the pointer reaches
///     the top), so the window list has no "Menubar" window on that display. This is used only to
///     confirm check 2, which stops zoomed (non-full-screen) windows from counting.
@MainActor
@Observable
final class FullscreenDetector {
    private(set) var isFullscreen = false
    /// Human-readable explanation of the last result (shown in Settings › Permissions for debugging).
    private(set) var reason = "Not checked yet"

    @ObservationIgnored var screenProvider: () -> NSScreen? = { NSScreen.screens.first }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var probe: FullscreenProbe?

    func start() {
        probe = FullscreenProbe()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            tokens.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.check()
                    // Full-screen transitions animate for ~0.7 s; check again once they settle.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self?.check() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { self?.check() }
                }
            })
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }

    func check() {
        let (value, why) = compute()
        if why != reason { reason = why }
        if value != isFullscreen {
            isFullscreen = value
            NSLog("GlassDock: full screen = %@ (%@)", value ? "yes" : "no", why)
        }
    }

    private func compute() -> (Bool, String) {
        guard let screen = screenProvider() else { return (false, "No screen") }

        // A + B: ask what kind of Space is showing.
        probe?.place(on: screen)
        let probeSays = probe?.indicatesFullscreen ?? false
        switch SpaceInfo.currentSpaceKind(on: screen) {
        case .fullscreen?:
            return (true, "Full-screen Space (window server) · probe: \(probeSays ? "full screen" : "normal")")
        case .user?, .system?:
            // A definite "normal Space" answer. The probe can still override it, in case a future
            // macOS changes the raw type values.
            if probeSays { return (true, "Full-screen Space (probe window excluded from this Space)") }
            return (false, "Normal Space (window server)")
        case .unknown(let raw)?:
            if probeSays { return (true, "Full-screen Space (probe; window server type \(raw))") }
        case nil:
            if probeSays { return (true, "Full-screen Space (probe; window server unavailable)") }
        }

        guard let front = NSWorkspace.shared.frontmostApplication else { return (false, "No frontmost app") }
        if front.processIdentifier == getpid() { return (isFullscreen, "GlassDock is frontmost (keeping last state)") }
        let name = front.localizedName ?? "frontmost app"
        let screenAX = AX.axRect(fromScreenRect: screen.frame)

        // 1. Accessibility
        if AX.isTrusted {
            for window in AX.windows(pid: front.processIdentifier) where AX.isFullScreen(window) {
                if let frame = AX.frame(window), !frame.intersects(screenAX) { continue }   // other display
                return (true, "\(name) reports a full-screen window · Accessibility: granted")
            }
        }

        // 2. + 3. Window list, confirmed by the hidden menu bar
        if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
            let menuBarLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
            // Identify the menu bar by owner, level and shape, not by window name: other apps'
            // window names are only readable with Screen Recording permission.
            let menuBarVisible = list.contains { info in
                guard (info[kCGWindowOwnerName as String] as? String) == "Window Server",
                      (info[kCGWindowLayer as String] as? Int) == menuBarLevel,
                      let d = info[kCGWindowBounds as String] as? [String: Any],
                      let b = CGRect(dictionaryRepresentation: d as CFDictionary) else { return false }
                return abs(b.minY - screenAX.minY) < 2 && b.height < 80 && b.width >= screenAX.width - 1
                    && abs(b.minX - screenAX.minX) < 2
            }
            let menuBarHidden = !menuBarVisible
            for info in list {
                guard (info[kCGWindowOwnerPID as String] as? pid_t) == front.processIdentifier,
                      (info[kCGWindowLayer as String] as? Int) == 0,
                      let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                      let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { continue }
                let coversWidth = abs(bounds.minX - screenAX.minX) < 1 && abs(bounds.width - screenAX.width) < 1
                let coversHeight = bounds.height >= screenAX.height * 0.9 && abs(bounds.maxY - screenAX.maxY) < 1
                if coversWidth && coversHeight && menuBarHidden {
                    return (true, "\(name) has a window covering the screen with the menu bar hidden · Accessibility: \(AX.isTrusted ? "granted" : "MISSING")")
                }
            }
        }

        return (false, AX.isTrusted ? "\(name) isn't full screen · Accessibility: granted"
                                    : "\(name) isn't full screen · Accessibility: MISSING (using the window list only)")
    }
}
