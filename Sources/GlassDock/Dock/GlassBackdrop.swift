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
    func configure(appearance a: Appearance, tint: Color?) {
        glass.cornerRadius = DockMetrics.cornerRadius(a)
        glass.style = a.glass == .clear ? .clear : .regular
        glass.tintColor = tint.map { NSColor($0).withAlphaComponent(0.35) }
    }

    /// Called whenever SwiftUI lays the bar out at a new size (magnification, profile switch...).
    func setBarSize(_ size: CGSize) {
        guard size != barSize else { return }
        let wasEmpty = barSize == .zero
        barSize = size
        if wasEmpty {
            glass.frame = glassFrame()
            return
        }
        // Follow SwiftUI's spring with a short ease so the slab doesn't jump.
        isAnimating = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.9, 0.35, 1)
            ctx.allowsImplicitAnimation = true
            glass.animator().frame = glassFrame()
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.isAnimating = false }
        })
    }

    override func layout() {
        super.layout()
        // Window resizes (hover expand/collapse) must not animate: the bar itself doesn't move on screen.
        if !isAnimating { glass.frame = glassFrame() }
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
