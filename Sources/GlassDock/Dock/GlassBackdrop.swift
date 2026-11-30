import AppKit
import DockCore
import SwiftUI

/// The dock window's root AppKit view: a Liquid Glass slab *behind* the SwiftUI content.
///
/// Why AppKit for the glass? SwiftUI's `.glassEffect` drew over its own content inside our
/// borderless, transparent, non-activating panel, hiding the icons. `NSGlassEffectView` is a
/// plain view, so ordering is explicit: the glass is a sibling *below* the hosting view, and the
/// icons are always drawn on top.
///
/// SwiftUI reports the bar's size. This view positions the glass against the configured screen
/// edge, which keeps it anchored correctly when the window grows on hover.
@MainActor
final class DockContentView: NSView {
    let glass = NSGlassEffectView()
    private(set) var host: NSView

    var position: DockPosition = .bottom { didSet { needsLayout = true } }
    private var barSize: CGSize = .zero
    private var isAnimating = false
    /// While a profile switch animates, SwiftUI's measured size is misleading (the old dock's tiles
    /// stay in the layout until their fade-out ends), so measurements are held until this time.
    private var measurementsLockedUntil = Date.distantPast
    private var pendingMeasurement: CGSize?
    private var unlockWork: DispatchWorkItem?

    init(host: NSView) {
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(glass)
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)   // added last = drawn on top of the glass
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Applies the profile's look to the glass.
    func configure(appearance a: Appearance, tint: Color?, strongTint: Bool = false) {
        glass.cornerRadius = DockMetrics.cornerRadius(a)
        glass.style = a.glass == .clear ? .clear : .regular
        let newTint = tint.map { NSColor($0).withAlphaComponent(strongTint ? 0.45 : 0.35) }
        guard newTint != glass.tintColor else { return }
        // Cross-fade colour changes (e.g. Focus turning on) instead of snapping.
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.6
        glass.wantsLayer = true
        glass.layer?.add(fade, forKey: "tint")
        glass.tintColor = newTint
    }

    /// Called whenever SwiftUI lays the bar out at a new size (magnification, tiles added/removed...).
    func setBarSize(_ size: CGSize) {
        if Date() < measurementsLockedUntil {
            pendingMeasurement = size   // applied when the profile-switch animation finishes
            return
        }
        guard size != barSize else { return }
        let wasEmpty = barSize == .zero
        barSize = size
        if wasEmpty {
            glass.frame = glassFrame()
            return
        }
        // Follow SwiftUI's spring with a short ease so the slab doesn't jump.
        animateGlass(duration: 0.2)
    }

    /// Profile switch: jump straight to the new dock's (computed) size, in step with the icons'
    /// spring, instead of waiting for SwiftUI's layout to settle.
    func animateToBarSize(_ size: CGSize, duration: TimeInterval) {
        unlockWork?.cancel()
        measurementsLockedUntil = Date().addingTimeInterval(duration)
        pendingMeasurement = nil
        if barSize == .zero { barSize = size; glass.frame = glassFrame(); return }
        barSize = size
        animateGlass(duration: duration)

        // Afterwards, adopt the latest real measurement (e.g. if the pointer is magnifying icons).
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.measurementsLockedUntil = .distantPast
                if let pending = self.pendingMeasurement { self.pendingMeasurement = nil; self.setBarSize(pending) }
            }
        }
        unlockWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func animateGlass(duration: TimeInterval) {
        isAnimating = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            // Fast start, soft landing: close to SwiftUI's spring(response: 0.45, dampingFraction: 0.82).
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            ctx.allowsImplicitAnimation = true
            glass.animator().frame = glassFrame()
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.isAnimating = false }
        })
    }

    override func layout() {
        super.layout()
        // Window resizes (hover expand/collapse) must not animate: the bar itself doesn't move on screen.
        // If the window resized mid-animation, retarget so the slab stays centred on the bar.
        if isAnimating { glass.animator().frame = glassFrame() } else { glass.frame = glassFrame() }
    }

    private func glassFrame() -> CGRect {
        let m = DockMetrics.margin
        let w = barSize.width, h = barSize.height
        switch position {
        case .bottom: return CGRect(x: (bounds.width - w) / 2, y: m, width: w, height: h)
        case .left: return CGRect(x: m, y: (bounds.height - h) / 2, width: w, height: h)
        case .right: return CGRect(x: bounds.width - m - w, y: (bounds.height - h) / 2, width: w, height: h)
        }
    }
}
