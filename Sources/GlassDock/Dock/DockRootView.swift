import DockCore
import SwiftUI

/// The root SwiftUI view inside the dock window. It positions the bar against the screen edge,
/// tracks the pointer for magnification, and shows the profile HUD.
struct DockRootView: View {
    @Environment(AppModel.self) private var model
    /// Tells the window controller when the pointer enters or leaves (so it can grow the window
    /// to make room for magnified icons, and auto-hide when the pointer leaves).
    let onHoverChange: (Bool) -> Void
    /// Reports the bar's laid-out size so the AppKit glass behind it can match.
    let onBarSize: (CGSize) -> Void

    @State private var pointer: CGFloat?

    var body: some View {
        let profile = model.activeProfile
        let position = profile.behavior.position

        GeometryReader { geo in
            // The bar's glass is drawn by AppKit underneath this view (see DockContentView).
            ZStack {
                DockBarView(profile: profile, pointer: pointer)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { onBarSize($0) }
                    .overlay(alignment: hudAlignment(position)) {
                        if model.showProfileHUD {
                            ProfileHUD()
                                .fixedSize()
                                .offset(hudOffset(position, profile.appearance))
                                .transition(.scale(scale: 0.8).combined(with: .opacity))
                        }
                    }
                    .padding(edge(position), DockMetrics.margin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: rootAlignment(position))
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p):
                    pointer = axisOffset(p, size: geo.size, profile: profile)
                    onHoverChange(true)
                case .ended:
                    pointer = nil
                    onHoverChange(false)
                }
            }
        }
    }

    /// Converts the pointer location into "distance along the dock from its centre", or nil when
    /// the pointer is too far from the bar to magnify anything.
    private func axisOffset(_ p: CGPoint, size: CGSize, profile: Profile) -> CGFloat? {
        let a = profile.appearance
        let reach = DockMetrics.margin + DockMetrics.thickness(a) +
            (a.magnification ? CGFloat(a.iconSize * (a.magnificationScale - 1)) * 0.8 : 0)
        switch profile.behavior.position {
        case .bottom: return size.height - p.y <= reach ? p.x - size.width / 2 : nil
        case .left: return p.x <= reach ? p.y - size.height / 2 : nil
        case .right: return size.width - p.x <= reach ? p.y - size.height / 2 : nil
        }
    }

    private func edge(_ p: DockPosition) -> Edge.Set {
        switch p { case .bottom: .bottom; case .left: .leading; case .right: .trailing }
    }

    private func rootAlignment(_ p: DockPosition) -> Alignment {
        switch p { case .bottom: .bottom; case .left: .leading; case .right: .trailing }
    }

    private func hudAlignment(_ p: DockPosition) -> Alignment {
        switch p { case .bottom: .top; case .left: .trailing; case .right: .leading }
    }

    private func hudOffset(_ p: DockPosition, _ a: Appearance) -> CGSize {
        switch p {
        case .bottom: CGSize(width: 0, height: -34)
        case .left: CGSize(width: 110, height: 0)
        case .right: CGSize(width: -110, height: 0)
        }
    }
}
