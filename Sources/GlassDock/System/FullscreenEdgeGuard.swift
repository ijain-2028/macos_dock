import AppKit

/// Stops the *system* Dock from appearing over full-screen apps.
///
/// The autohide-delay trick (see SystemDockController) doesn't apply in full-screen spaces: there,
/// macOS shows its Dock as soon as the pointer presses against the screen edge the Dock lives on.
/// No public API turns that off.
///
/// What works, and what DockLock, DockAnchor, lockDock and Dlock do to stop the Dock moving
/// between displays, is an **event tap at the HID level**. It sees every mouse-moved event *before*
/// the window server and the Dock act on it, and rewrites the event's location so the pointer
/// stops 1.5 points short of the edge. The Dock never sees the pointer touch the edge. Our own
/// dock's edge reveal triggers within 2 points, so GlassDock still slides in.
///
/// (An earlier version watched events *after* delivery and posted a corrective move. By then the
/// Dock had already seen the edge, so it lost the race. DockPin's issue tracker reports the same:
/// warping stalls the cursor, while setting the event location works.)
///
/// Rules, to stay out of the way:
///  * only while an app is full screen on the dock's display and the system Dock is hidden by us,
///  * mouse *moves* only, never drags, so dragging files to the edge still works,
///  * never within 6 points of a corner, so hot corners keep working.
///
/// Requires Accessibility (creating the tap fails without it; we retry when it's granted).
@MainActor
final class FullscreenEdgeGuard {
    /// Whether the guard should act right now (decided by the app's state).
    var isActive: () -> Bool = { false }
    /// The edge the system Dock lives on.
    var edge: () -> NSRectEdge = { .minY }
    /// The display to protect (the one GlassDock is on).
    var screen: () -> NSScreen? = { NSScreen.screens.first }

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var stateTimer: Timer?

    /// State the tap callback reads. The callback runs on the main run loop, but must be quick,
    /// so it reads these cached values rather than asking the model each time.
    fileprivate var active = false
    fileprivate var clampEdge: NSRectEdge = .minY
    /// The protected display's frame in CoreGraphics coordinates (origin top-left of the primary display).
    fileprivate var screenCG: CGRect = .zero

    /// For Settings › Permissions.
    var statusDescription: String {
        if tap == nil { return "Not running (needs Accessibility)" }
        return active ? "Active: holding the pointer off the system Dock's edge" : "Standing by (no full-screen app on this display)"
    }

    func start() {
        installTapIfPossible()
        stateTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshState() }
        }
        refreshState()
    }

    private func refreshState() {
        if tap == nil { installTapIfPossible() }   // e.g. Accessibility was just granted
        active = tap != nil && isActive()
        clampEdge = edge()
        if let s = screen() {
            let primaryHeight = NSScreen.screens.first?.frame.height ?? s.frame.height
            screenCG = CGRect(x: s.frame.minX, y: primaryHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height)
        }
    }

    private func installTapIfPossible() {
        guard AX.isTrusted, tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cghidEventTap,          // before the window server routes the event
            place: .headInsertEventTap,
            options: .defaultTap,         // active tap: we may modify events
            eventsOfInterest: mask,
            callback: edgeGuardCallback,
            userInfo: refcon
        ) else {
            NSLog("GlassDock: couldn't create the edge-guard event tap (Accessibility?)")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        runLoopSource = source
    }

    /// Returns the location the pointer should be moved to, or nil to leave the event alone.
    fileprivate func clamped(_ p: CGPoint) -> CGPoint? {
        guard active, screenCG.contains(p) || screenCG.insetBy(dx: 0, dy: -1).contains(p) else { return nil }
        let f = screenCG
        let corner: CGFloat = 6
        let inset: CGFloat = 1.5
        switch clampEdge {
        case .minY:   // bottom of the screen = largest y in CoreGraphics coordinates
            guard p.y > f.maxY - inset, p.x > f.minX + corner, p.x < f.maxX - corner else { return nil }
            return CGPoint(x: p.x, y: f.maxY - inset - 0.5)
        case .minX:
            guard p.x < f.minX + inset, p.y > f.minY + corner, p.y < f.maxY - corner else { return nil }
            return CGPoint(x: f.minX + inset + 0.5, y: p.y)
        case .maxX:
            guard p.x > f.maxX - inset, p.y > f.minY + corner, p.y < f.maxY - corner else { return nil }
            return CGPoint(x: f.maxX - inset - 0.5, y: p.y)
        default:
            return nil
        }
    }

    fileprivate func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }
}

/// The event-tap callback. A C function, so `self` arrives through the `refcon` pointer.
private func edgeGuardCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                               refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let guardian = Unmanaged<FullscreenEdgeGuard>.fromOpaque(refcon).takeUnretainedValue()
    // The tap is on the main run loop, so we really are on the main actor here.
    // macOS disables taps that are slow or when the user types a password. Turn it back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { guardian.reenable() }
        return Unmanaged.passUnretained(event)
    }
    if type == .mouseMoved {
        let location = event.location
        let target: CGPoint? = MainActor.assumeIsolated { guardian.clamped(location) }
        if let target { event.location = target }   // the pointer simply stops short of the edge
    }
    return Unmanaged.passUnretained(event)
}
