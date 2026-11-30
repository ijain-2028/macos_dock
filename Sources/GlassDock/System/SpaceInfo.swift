import AppKit
import CoreGraphics

/// "Is the current Space on this display a full-screen Space?", asked directly of the window server.
///
/// This is how tools like Ice and AltTab do it. macOS has no public API for Space types, but these
/// window-server (CGS/SkyLight) functions are exported by CoreGraphics and have been stable for
/// years. They need no permissions.
///
/// Pitfall (from Ice's bug tracker): `CGSSpaceGetType` returns a raw `uint32_t`. Declaring the
/// return as a Swift enum makes Swift read it as a case *index*, which misclassifies Spaces, so we
/// keep it as `UInt32` and compare against the raw values.
enum SpaceInfo {
    enum Kind: Equatable {
        case user, system, fullscreen, unknown(UInt32)
    }

    /// Raw values used by the window server.
    private static let userType: UInt32 = 0
    private static let systemType: UInt32 = 2
    private static let fullscreenType: UInt32 = 4

    /// The type of the Space currently shown on `screen`, or nil if it couldn't be determined.
    static func currentSpaceKind(on screen: NSScreen) -> Kind? {
        let cid = CGSMainConnectionID()
        var space: UInt64 = 0
        // With "Displays have separate Spaces" on (the default), each display is identified by its UUID.
        if let uuid = displayUUID(for: screen) {
            space = CGSManagedDisplayGetCurrentSpace(cid, uuid as CFString)
        }
        // With it off, there's one managed display called "Main".
        if space == 0 { space = CGSManagedDisplayGetCurrentSpace(cid, "Main" as CFString) }
        // Last resort: the active Space of the display with keyboard focus.
        if space == 0 { space = CGSGetActiveSpace(cid) }
        guard space != 0 else { return nil }

        switch CGSSpaceGetType(cid, space) {
        case userType: return .user
        case systemType: return .system
        case fullscreenType: return .fullscreen
        case let other: return .unknown(other)
        }
    }

    private static func displayUUID(for screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number.uint32Value))?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}

// MARK: - Private window-server functions (exported by CoreGraphics / SkyLight)

@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32

@_silgen_name("CGSManagedDisplayGetCurrentSpace")
private func CGSManagedDisplayGetCurrentSpace(_ cid: Int32, _ display: CFString) -> UInt64

@_silgen_name("CGSGetActiveSpace")
private func CGSGetActiveSpace(_ cid: Int32) -> UInt64

@_silgen_name("CGSSpaceGetType")
private func CGSSpaceGetType(_ cid: Int32, _ space: UInt64) -> UInt32

// MARK: - Public-API probe

/// A 1×1 invisible window that joins every Space *except* full-screen ones. Without
/// `.fullScreenAuxiliary`, macOS keeps it out of full-screen Spaces. So when it isn't on the
/// active Space, a full-screen app is showing on its display. Uses only public API, so it's a good
/// cross-check for `SpaceInfo`.
@MainActor
final class FullscreenProbe {
    private let window: NSWindow

    init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]   // deliberately no .fullScreenAuxiliary
        window.orderFrontRegardless()
    }

    /// Moves the probe to `screen` (it must sit on the display we're asking about).
    func place(on screen: NSScreen) {
        let origin = NSPoint(x: screen.frame.minX, y: screen.frame.maxY - 1)
        if window.frame.origin != origin { window.setFrameOrigin(origin) }
        if !window.isVisible { window.orderFrontRegardless() }
    }

    /// True when the probe is excluded from the active Space, which means that Space is full screen.
    var indicatesFullscreen: Bool { window.isVisible && !window.isOnActiveSpace }
}
