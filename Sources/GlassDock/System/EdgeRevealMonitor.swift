import AppKit

/// Watches the pointer globally and reports when it is pushed against a screen edge.
///
/// Used for two things:
///  * revealing a hidden dock (autohide, or over full-screen apps), and
///  * the "follow the pointer" screen mode: holding the pointer at the bottom of another
///    display moves the dock there, the same way the system Dock does.
///
/// `NSEvent.addGlobalMonitorForEvents` sees events going to *other* apps. The local monitor
/// covers events going to our own windows.
@MainActor
final class EdgeRevealMonitor {
    /// Called with the screen whose edge the pointer is resting on, after `dwell` seconds.
    var onEdgeDwell: ((NSScreen) -> Void)?
    /// Called on every pointer move (screen coordinates), used to decide when to hide again.
    var onMove: ((NSPoint) -> Void)?

    var edge: NSRectEdge = .minY
    var dwell: TimeInterval = 0.12

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var dwellWork: DispatchWorkItem?
    private var dwellScreen: NSScreen?

    func start() {
        guard globalMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(NSEvent.mouseLocation) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(NSEvent.mouseLocation) }
            return event
        }
    }

    func stop() {
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        globalMonitor = nil
        localMonitor = nil
    }

    private func handle(_ p: NSPoint) {
        onMove?(p)
        // Grow each screen by a point when matching: a pointer pinned to the very edge can sit exactly
        // on the frame's boundary, which a strict containment test treats as "on no screen".
        guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }) else { return }
        let f = screen.frame
        // A generous zone (4 pt): the pointer can't always reach the last pixel exactly, and
        // floating-point positions right on a boundary made a 2 pt zone fire unreliably.
        let zone: CGFloat = 4
        let atEdge: Bool = switch edge {
        case .minY: p.y <= f.minY + zone
        case .minX: p.x <= f.minX + zone
        case .maxX: p.x >= f.maxX - zone
        default: false
        }
        if atEdge {
            // Start the dwell timer on the first event in the zone. A pointer pressed against the edge
            // produces no further events, so this pending work item is what reveals the dock. Small
            // movements inside the zone don't restart it.
            if dwellWork == nil || dwellScreen != screen {
                dwellWork?.cancel()
                dwellScreen = screen
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.dwellWork = nil
                        self.onEdgeDwell?(screen)
                    }
                }
                dwellWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + dwell, execute: work)
            }
        } else {
            dwellWork?.cancel()
            dwellWork = nil
            dwellScreen = nil
        }
    }
}
