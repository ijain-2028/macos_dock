import AppKit

/// Stops the *system* Dock from appearing over full-screen apps.
///
/// The autohide-delay trick (see SystemDockController) doesn't apply in full-screen spaces: there,
/// macOS shows its Dock whenever the pointer rests against the screen edge the Dock lives on.
/// No public API turns that off, so we keep the pointer from resting on that last row of pixels.
/// When it reaches the edge, we move it back by 1 point. GlassDock's own edge reveal triggers within
/// 2 points of the edge, so our dock still slides in.
///
/// Rules, to stay out of the way:
///  * only while an app is full screen and the system Dock is hidden by us,
///  * never while a mouse button is held (so dragging files to the edge still works),
///  * never within 6 points of a corner (so hot corners keep working).
///
/// Moving the pointer is done by posting a mouse-moved event, which needs Accessibility. Unlike
/// `CGWarpMouseCursorPosition`, it doesn't briefly freeze the cursor.
@MainActor
final class FullscreenEdgeGuard {
    /// Whether the guard should act right now (decided by the app's state).
    var isActive: () -> Bool = { false }
    /// The edge the system Dock lives on.
    var edge: () -> NSRectEdge = { .minY }

    private var monitors: [Any] = []

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in
            MainActor.assumeIsolated { self.handle(NSEvent.mouseLocation) }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            MainActor.assumeIsolated { self.handle(NSEvent.mouseLocation) }
            return event
        }) { monitors.append(l) }
    }

    private func handle(_ p: NSPoint) {
        guard NSEvent.pressedMouseButtons == 0, AX.isTrusted, isActive() else { return }
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else { return }
        let f = screen.frame
        let corner: CGFloat = 6
        var target = p

        switch edge() {
        case .minY:
            guard p.y < f.minY + 1, p.x > f.minX + corner, p.x < f.maxX - corner else { return }
            target.y = f.minY + 1.5
        case .minX:
            guard p.x < f.minX + 1, p.y > f.minY + corner, p.y < f.maxY - corner else { return }
            target.x = f.minX + 1.5
        case .maxX:
            guard p.x > f.maxX - 2, p.y > f.minY + corner, p.y < f.maxY - corner else { return }
            target.x = f.maxX - 2.5
        default:
            return
        }

        // CoreGraphics uses a top-left origin on the primary screen; AppKit uses bottom-left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? f.height
        let cgPoint = CGPoint(x: target.x, y: primaryHeight - target.y)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: cgPoint, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }
}
