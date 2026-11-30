import AppKit
import ApplicationServices

/// Small, typed helpers over the C Accessibility (AX) API.
///
/// The AX API lets one app inspect and control another app's UI: read window frames, move and
/// resize windows, check full-screen state, and so on. It needs the user to grant permission in
/// System Settings → Privacy & Security → Accessibility.
enum AX {
    /// Whether Accessibility actually works for us right now.
    ///
    /// `AXIsProcessTrusted()` alone can report false while the permission works, for example when
    /// System Settings holds an entry for an older build alongside the current one. So when it says
    /// no, we also make a real Accessibility request (ask the Dock process for its role).
    /// If that request succeeds, the API is usable (untrusted processes get `.apiDisabled`).
    static var isTrusted: Bool {
        if AXIsProcessTrusted() { return true }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return false }
        let element = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.2)
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        return result == .success
    }

    /// Shows the system prompt that sends the user to the Accessibility settings pane.
    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func attribute<T>(_ element: AXUIElement, _ name: String, as _: T.Type = T.self) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success, let value else { return nil }
        return value as? T
    }

    static func elements(_ element: AXUIElement, _ name: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
              let array = value as? [AnyObject] else { return [] }
        // swiftlint:disable:next force_cast
        return array.map { $0 as! AXUIElement }
    }

    static func position(_ element: AXUIElement) -> CGPoint? {
        guard let v: AXValue = attribute(element, kAXPositionAttribute) else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v, .cgPoint, &p) ? p : nil
    }

    static func size(_ element: AXUIElement) -> CGSize? {
        guard let v: AXValue = attribute(element, kAXSizeAttribute) else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v, .cgSize, &s) ? s : nil
    }

    /// Window frame in AX coordinates (origin at the *top-left* of the primary screen, y grows downwards).
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = position(element), let s = size(element) else { return nil }
        return CGRect(origin: p, size: s)
    }

    @discardableResult
    static func setPosition(_ element: AXUIElement, _ point: CGPoint) -> Bool {
        var p = point
        guard let v = AXValueCreate(.cgPoint, &p) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, v) == .success
    }

    @discardableResult
    static func setSize(_ element: AXUIElement, _ size: CGSize) -> Bool {
        var s = size
        guard let v = AXValueCreate(.cgSize, &s) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, v) == .success
    }

    static func isFullScreen(_ window: AXUIElement) -> Bool {
        (attribute(window, "AXFullScreen", as: NSNumber.self))?.boolValue ?? false
    }

    static func focusedWindow(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        guard let value: AnyObject = attribute(app, kAXFocusedWindowAttribute) else { return nil }
        // swiftlint:disable:next force_cast
        return (value as! AXUIElement)
    }

    static func windows(pid: pid_t) -> [AXUIElement] {
        elements(AXUIElementCreateApplication(pid), kAXWindowsAttribute)
    }

    /// Converts an AppKit screen rect (origin bottom-left) into AX coordinates (origin top-left).
    static func axRect(fromScreenRect r: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
}
