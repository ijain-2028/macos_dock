import AppKit
import DockCore
import SwiftUI

/// Shows a folder stack (fan, grid or list) in its own floating, transparent panel next to the tile.
///
/// A custom panel instead of a SwiftUI `.popover` gives full control: no arrow chrome, a true
/// "fan" with no background, our own glass, and spring animations from the tile.
@MainActor
final class StackPanelController {
    private var panel: NSPanel?
    private var monitors: [Any] = []
    private var currentPath: String?
    private let model: AppModel

    init(model: AppModel) { self.model = model }

    func toggle(folder: FolderItem, anchor: CGRect) {
        if currentPath == folder.expandedPath { close(); return }
        close()
        show(folder: folder, anchor: anchor)
    }

    private func show(folder: FolderItem, anchor: CGRect) {
        let stack = model.stacks.model(for: folder)
        let position = model.activeProfile.behavior.position
        let display: FolderDisplay = folder.display == .auto
            ? (stack.entries.count <= 10 && position == .bottom ? .fan : .grid)
            : (folder.display == .fan && position != .bottom ? .list : folder.display)

        let size = StackView.preferredSize(display: display, count: stack.entries.count)
        let gap: CGFloat = 10
        var frame: CGRect
        switch position {
        case .bottom:
            // Fans grow upwards from the tile with the icons over it. Grids and lists are centred on it.
            let x = display == .fan ? anchor.midX - (size.width - StackView.fanIconInset) : anchor.midX - size.width / 2
            frame = CGRect(x: x, y: anchor.maxY + gap, width: size.width, height: size.height)
        case .left:
            frame = CGRect(x: anchor.maxX + gap, y: anchor.midY - size.height / 2, width: size.width, height: size.height)
        case .right:
            frame = CGRect(x: anchor.minX - gap - size.width, y: anchor.midY - size.height / 2, width: size.width, height: size.height)
        }
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) {
            let vf = screen.frame.insetBy(dx: 8, dy: 8)
            frame.origin.x = min(max(frame.minX, vf.minX), vf.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, vf.minY), vf.maxY - frame.height)
        }

        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false

        let root = StackView(folder: folder, stack: stack, display: display, edge: position) { [weak self] in self?.close() }
            .environment(model)
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []
        if display == .fan {
            panel.contentView = host            // fans float with no background
        } else {
            // Grids and lists sit on a Liquid Glass panel. NSGlassEffectView draws its
            // contentView on top of the glass.
            let glass = NSGlassEffectView()
            glass.cornerRadius = 22
            glass.contentView = host
            panel.contentView = glass
        }
        panel.orderFrontRegardless()
        self.panel = panel
        currentPath = folder.expandedPath

        // Close when clicking anywhere else, in another app or in our dock.
        let outside: (NSPoint) -> Void = { [weak self] p in
            guard let self, let panel = self.panel, !panel.frame.contains(p) else { return }
            if anchor.insetBy(dx: -2, dy: -2).contains(p) { return }   // the tile itself toggles
            self.close()
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { outside(NSEvent.mouseLocation) }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { event in
            MainActor.assumeIsolated {
                if event.type == .keyDown && event.keyCode == 53 { self.close() }   // Esc
                else if event.type != .keyDown && event.window !== self.panel { outside(NSEvent.mouseLocation) }
            }
            return event
        }) { monitors.append(l) }
    }

    func close() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        currentPath = nil
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.orderOut(nil) })
    }
}

/// Hosting view that reacts to the first click even when its window isn't focused.
/// Without this, the first click on a non-activating panel is swallowed.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
