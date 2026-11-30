import AppKit
import ApplicationServices

/// Keeps other apps' windows out of the area the dock occupies, which is the part most dock
/// replacements get wrong.
///
/// Why it's needed: with the system Dock on autohide, macOS reports the *whole* screen as usable
/// (`NSScreen.visibleFrame`). Zooming a window (green button, double-clicking the title bar,
/// window tiling) or opening a new one would put it underneath our dock.
///
/// How it works:
///  1. Every running app gets an `AXObserver`, which is a callback the system calls when that app's
///     windows are created, moved or resized.
///  2. When a window ends up overlapping the reserved strip, we shrink or move it so it fits
///     above the dock (or beside it, for a left or right dock).
///  3. Like the real Dock, we *don't* fight the user: while a mouse button is held down (the user
///     is dragging or resizing), we leave the window alone. Only programmatic changes (zoom, tile,
///     new windows) are corrected.
@MainActor
final class WindowAvoidanceManager {
    struct Reservation: Equatable {
        var edge: NSRectEdge
        /// Thickness of the reserved strip in points, measured from the screen edge.
        var thickness: CGFloat
        /// The screen the dock is on, in AppKit coordinates.
        var screenFrame: CGRect
    }

    var isEnabled = false { didSet { isEnabled ? start() : stop() } }
    var excludedBundleIds: Set<String> = []

    private(set) var reservation: Reservation?
    private var observers: [pid_t: AXObserver] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []
    private var lastAdjusted: [CFHashCode: Date] = [:]

    func setReservation(_ new: Reservation?) {
        guard new != reservation else { return }
        reservation = new
        if isEnabled { adjustAllWindows() }
    }

    // MARK: - Lifecycle

    private func start() {
        guard AX.isTrusted else { return }
        for app in NSWorkspace.shared.runningApplications { observe(app) }
        let nc = NSWorkspace.shared.notificationCenter
        workspaceTokens = [
            nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { self?.observe(app) }
            },
            nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { self?.unobserve(app.processIdentifier) }
            },
        ]
        adjustAllWindows()
    }

    private func stop() {
        workspaceTokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceTokens = []
        for pid in observers.keys { unobserve(pid) }
    }

    /// Re-check permissions (e.g. after the user grants Accessibility in onboarding).
    func restartIfNeeded() {
        guard isEnabled else { return }
        stop()
        start()
    }

    // MARK: - Observers

    private func observe(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard app.activationPolicy == .regular, pid != getpid(), observers[pid] == nil else { return }

        var observer: AXObserver?
        // The callback is a C function pointer, so it can't capture `self`. We pass `self` through
        // the `refcon` pointer instead and turn it back into an object inside.
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon else { return }
            let manager = Unmanaged<WindowAvoidanceManager>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            MainActor.assumeIsolated {
                manager.handle(element: element, notification: name)
            }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXWindowCreatedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification,
                  kAXWindowDeminiaturizedNotification] {
            AXObserverAddNotification(observer, appElement, n as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func unobserve(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    private func handle(element: AXUIElement, notification: String) {
        // The user is dragging/resizing by hand. Respect it, the same way the system Dock does.
        if NSEvent.pressedMouseButtons != 0 { return }
        if notification == (kAXWindowCreatedNotification as String) {
            // New windows often position themselves a moment after creation.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.adjust(element) }
        } else {
            adjust(element)
        }
    }

    // MARK: - Adjusting

    func adjustAllWindows() {
        guard isEnabled, AX.isTrusted else { return }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != getpid() {
            for window in AX.windows(pid: app.processIdentifier) { adjust(window, onlyIfFullyOnScreen: true) }
        }
    }

    /// The part of the dock's screen that windows may use, in AX coordinates.
    private func usableRect(for r: Reservation) -> CGRect {
        var usable = r.screenFrame
        // Respect the menu bar (visibleFrame's top inset), but ignore the hidden system Dock.
        if let screen = NSScreen.screens.first(where: { $0.frame == r.screenFrame }) {
            usable.size.height = screen.visibleFrame.maxY - usable.minY
        }
        switch r.edge {
        case .minY: usable.origin.y += r.thickness; usable.size.height -= r.thickness
        case .minX: usable.origin.x += r.thickness; usable.size.width -= r.thickness
        case .maxX: usable.size.width -= r.thickness
        default: break
        }
        return AX.axRect(fromScreenRect: usable)
    }

    private func adjust(_ window: AXUIElement, onlyIfFullyOnScreen: Bool = false) {
        guard let r = reservation else { return }
        guard (AX.attribute(window, kAXSubroleAttribute, as: String.self)) == (kAXStandardWindowSubrole as String) else { return }
        guard !AX.isFullScreen(window) else { return }
        if (AX.attribute(window, kAXMinimizedAttribute, as: NSNumber.self))?.boolValue == true { return }

        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        if let bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, excludedBundleIds.contains(bid) { return }

        // Debounce: our own move/resize triggers another notification for the same window.
        let key = CFHash(window)
        if let last = lastAdjusted[key], Date().timeIntervalSince(last) < 0.25 { return }

        guard let frame = AX.frame(window) else { return }
        let screenAX = AX.axRect(fromScreenRect: r.screenFrame)
        guard frame.intersects(screenAX) else { return }   // window is on another screen
        // When re-applying after the dock changes size, leave windows that the user parked
        // partly off-screen alone.
        if onlyIfFullyOnScreen && !screenAX.insetBy(dx: -1, dy: -1).contains(frame) { return }

        let usable = usableRect(for: r)
        var newFrame = frame
        let tolerance: CGFloat = 1

        switch r.edge {
        case .minY:
            guard frame.maxY > usable.maxY + tolerance else { return }
            if frame.height <= usable.height {
                newFrame.origin.y = max(usable.minY, usable.maxY - frame.height)
            } else {
                newFrame.origin.y = usable.minY
                newFrame.size.height = usable.height
            }
        case .minX:
            guard frame.minX < usable.minX - tolerance else { return }
            newFrame.origin.x = usable.minX
            if frame.width > usable.width { newFrame.size.width = usable.width }
        case .maxX:
            guard frame.maxX > usable.maxX + tolerance else { return }
            if frame.width <= usable.width {
                newFrame.origin.x = max(usable.minX, usable.maxX - frame.width)
            } else {
                newFrame.origin.x = usable.minX
                newFrame.size.width = usable.width
            }
        default:
            return
        }

        lastAdjusted[key] = Date()
        // Order matters: shrink first, then move. Otherwise some apps clamp the move to keep the
        // old (too large) size on screen.
        if newFrame.size != frame.size { AX.setSize(window, newFrame.size) }
        if newFrame.origin != frame.origin { AX.setPosition(window, newFrame.origin) }
        if lastAdjusted.count > 500 { lastAdjusted = lastAdjusted.filter { Date().timeIntervalSince($0.value) < 5 } }
    }
}
