import AppKit
import Observation

/// Mirrors notification badges (Mail's unread count, Messages, etc.) from the hidden system Dock.
///
/// Badges are set by apps through `NSApp.dockTile.badgeLabel`, and only the system Dock receives
/// them. There's no public API to read another app's badge. But the system Dock keeps running
/// while hidden, and its Accessibility tree exposes each tile's badge as `AXStatusLabel`. So we
/// poll that tree every couple of seconds.
@MainActor
@Observable
final class DockBadgeReader {
    /// bundleId -> badge text
    private(set) var badges: [String: String] = [:]
    @ObservationIgnored private var timer: Timer?

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        badges = [:]
    }

    private func poll() {
        guard AX.isTrusted,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)   // never let a busy Dock stall our UI

        var result: [String: String] = [:]
        for list in AX.elements(app, kAXChildrenAttribute) where AX.attribute(list, kAXRoleAttribute, as: String.self) == (kAXListRole as String) {
            for tile in AX.elements(list, kAXChildrenAttribute) {
                guard let label: String = AX.attribute(tile, "AXStatusLabel"), !label.isEmpty else { continue }
                // Tiles expose their file URL. Map it to a bundle id so badges follow the app, not the title.
                if let url: URL = AX.attribute(tile, kAXURLAttribute), let bid = Bundle(url: url)?.bundleIdentifier {
                    result[bid] = label
                } else if let title: String = AX.attribute(tile, kAXTitleAttribute),
                          let bid = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == title })?.bundleIdentifier {
                    result[bid] = label
                }
            }
        }
        if result != badges { badges = result }
    }
}

/// Lists and raises an app's windows (used in the app tile's context menu).
enum WindowList {
    struct Entry: Identifiable {
        let id = UUID()
        let title: String
        let isMinimized: Bool
        let element: AXUIElement
    }

    static func windows(for pid: pid_t) -> [Entry] {
        guard AX.isTrusted else { return [] }
        return AX.windows(pid: pid).compactMap { w in
            guard AX.attribute(w, kAXSubroleAttribute, as: String.self) == (kAXStandardWindowSubrole as String) else { return nil }
            let title: String = AX.attribute(w, kAXTitleAttribute) ?? ""
            let minimized = (AX.attribute(w, kAXMinimizedAttribute, as: NSNumber.self))?.boolValue ?? false
            return Entry(title: title.isEmpty ? "Untitled" : title, isMinimized: minimized, element: w)
        }
    }

    static func raise(_ entry: Entry, pid: pid_t) {
        if entry.isMinimized {
            AXUIElementSetAttributeValue(entry.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementPerformAction(entry.element, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: pid)?.activate()
    }
}
