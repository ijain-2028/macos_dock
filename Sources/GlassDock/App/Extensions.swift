import AppKit
import DockCore
import SwiftUI

extension DockItem {
    var appBundleId: String? {
        if case .app(let a) = content { return a.bundleId }
        return nil
    }
}

extension Color {
    /// Builds a Color from a "#RRGGBB" string (nil if it isn't valid).
    init?(hex: String?) {
        guard let hex, let c = HexColor.parse(hex) else { return nil }
        self.init(.sRGB, red: c.0, green: c.1, blue: c.2, opacity: c.3)
    }

    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return HexColor.format(r: ns.redComponent, g: ns.greenComponent, b: ns.blueComponent)
    }
}

extension Profile {
    /// The colour used to tint this profile's glass: appearance tint, then profile tint.
    var effectiveTint: Color? { Color(hex: appearance.tint) ?? Color(hex: tint) }
}

/// (Named `observeChanges`, not `observe`: NSObject subclasses already have a KVO method called
/// `observe`, which would shadow a global function of the same name.)
/// Re-runs `onChange` whenever any @Observable property read inside `read` changes.
/// `withObservationTracking` fires only once, so we re-arm it after every change.
@MainActor
func observeChanges(_ read: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
    withObservationTracking {
        read()
    } onChange: {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                onChange()
                observeChanges(read, onChange: onChange)
            }
        }
    }
}

/// Icon lookups are surprisingly expensive, so cache them.
@MainActor
enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(bundleId: String) -> NSImage {
        if let hit = cache[bundleId] { return hit }
        let image: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: "questionmark.app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        cache[bundleId] = image
        return image
    }

    static func icon(path: String) -> NSImage {
        if let hit = cache[path] { return hit }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }

    /// The system Trash icons (the same ones the macOS Dock uses).
    static func trashIcon(full: Bool) -> NSImage {
        NSImage(named: full ? NSImage.trashFullName : NSImage.trashEmptyName)
            ?? NSImage(systemSymbolName: full ? "trash.fill" : "trash", accessibilityDescription: "Trash")
            ?? NSImage()
    }

    static func appName(bundleId: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleId
    }
}

extension NSScreen {
    /// Stable identifier for the physical display. NSScreen objects themselves are recreated
    /// after sleep/wake and display changes, so compare these instead of the objects.
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
