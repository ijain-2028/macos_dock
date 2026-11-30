import CoreGraphics
import DockCore
import Foundation

/// One visible slot in the dock: either a configured item or a running app that isn't pinned.
struct DockTile: Identifiable, Equatable {
    enum Kind: Equatable {
        case item(DockItem)
        case running(RunningAppsModel.RunningApp)
        /// All running-but-unpinned apps collected into one stack tile.
        case runningStack([RunningAppsModel.RunningApp])
    }

    /// Stable id so the stack tile animates in/out instead of being re-created.
    static let runningStackId = "running-apps-stack"
    var id: String
    var kind: Kind

    var bundleId: String? {
        switch kind {
        case .item(let item): item.appBundleId
        case .running(let app): app.bundleId
        case .runningStack: nil
        }
    }
}

/// Shared sizing constants.
enum DockMetrics {
    /// Gap between the bar and the screen edge.
    static let margin: CGFloat = 6
    /// Space reserved above the bar for magnified icons and the hover label.
    static func headroom(_ a: Appearance) -> CGFloat {
        let magnified = a.magnification ? CGFloat(a.iconSize) * CGFloat(a.magnificationScale - 1) : 0
        return magnified + 44
    }
    static func cornerRadius(_ a: Appearance) -> CGFloat {
        CGFloat(a.cornerRadius ?? (a.iconSize * 0.42 + a.padding))
    }
    /// Thickness of the bar (perpendicular to the screen edge).
    static func thickness(_ a: Appearance) -> CGFloat { CGFloat(a.iconSize + a.padding * 2) }
}

/// Pure layout logic. No views here, so it's easy to reason about and reuse in the window controller.
enum DockLayout {
    /// Expands the profile's items into visible tiles, inserting running apps.
    @MainActor
    static func tiles(for profile: Profile, running: RunningAppsModel) -> [DockTile] {
        var tiles: [DockTile] = []
        let unpinnedApps = unpinnedApps(for: profile, running: running)
        // Either one tile per app, or a single stack tile holding them all (only if there are any).
        let unpinned: [DockTile] = switch profile.behavior.runningAppsDisplay {
        case .inline: unpinnedApps.map { DockTile(id: "running-\($0.id)", kind: .running($0)) }
        case .stack: unpinnedApps.isEmpty ? [] : [DockTile(id: DockTile.runningStackId, kind: .runningStack(unpinnedApps))]
        }

        let hasPlaceholder = profile.items.contains { $0.kind == .runningApps }
        // Without an explicit placeholder, running apps go after the last pinned app.
        let implicitIndex = hasPlaceholder ? nil : profile.items.lastIndex { $0.kind == .app }
        var insertedRunning = false

        for (index, item) in profile.items.enumerated() {
            if item.kind == .runningApps {
                if profile.behavior.showRunningApps && !insertedRunning { tiles += unpinned; insertedRunning = true }
                continue
            }
            tiles.append(DockTile(id: item.id, kind: .item(item)))
            if index == implicitIndex && profile.behavior.showRunningApps && !insertedRunning {
                tiles += unpinned
                insertedRunning = true
            }
        }
        if profile.behavior.showRunningApps && !insertedRunning && !hasPlaceholder { tiles = unpinned + tiles }
        return tiles
    }

    /// Running apps that aren't pinned in this profile, in launch order.
    @MainActor
    static func unpinnedApps(for profile: Profile, running: RunningAppsModel) -> [RunningAppsModel.RunningApp] {
        let pinned = Set(profile.items.compactMap(\.appBundleId))
        return running.apps.filter { app in app.bundleId.map { !pinned.contains($0) } ?? true }
    }

    /// Size of a tile along the dock's main axis, before magnification.
    static func extent(_ tile: DockTile, _ a: Appearance) -> CGFloat {
        let icon = CGFloat(a.iconSize)
        guard case .item(let item) = tile.kind else { return icon }
        switch item.content {
        case .separator: return max(CGFloat(a.spacing) * 2, 10)
        case .spacer(let s): return CGFloat(s.size ?? a.iconSize / 2)
        case .widget(let w): return WidgetMetrics.width(w.kind, w.style, icon: icon)
        default: return icon
        }
    }

    /// Whether a tile grows under the pointer. Widgets grow a little, spacers and separators don't.
    static func magnificationWeight(_ tile: DockTile) -> CGFloat {
        guard case .item(let item) = tile.kind else { return 1 }
        switch item.content {
        case .separator, .spacer: return 0
        case .widget: return 0.25
        default: return 1
        }
    }

    /// Bar length (main axis) and thickness without magnification.
    static func baseSize(tiles: [DockTile], _ a: Appearance) -> (length: CGFloat, thickness: CGFloat) {
        let items = tiles.map { extent($0, a) }.reduce(0, +)
        let gaps = CGFloat(max(0, tiles.count - 1)) * CGFloat(a.spacing)
        return (items + gaps + CGFloat(a.padding) * 2, DockMetrics.thickness(a))
    }

    /// Centres of each tile along the main axis, relative to the bar's centre (unmagnified).
    static func centers(extents: [CGFloat], spacing: CGFloat) -> [CGFloat] {
        let total = extents.reduce(0, +) + CGFloat(max(0, extents.count - 1)) * spacing
        var x = -total / 2
        return extents.map { e in
            defer { x += e + spacing }
            return x + e / 2
        }
    }

    /// Per-tile scale for a pointer position (relative to the bar's centre), or all 1s with no pointer.
    static func scales(tiles: [DockTile], extents: [CGFloat], pointer: CGFloat?, _ a: Appearance) -> [CGFloat] {
        guard a.magnification, let pointer else { return Array(repeating: 1, count: tiles.count) }
        let centers = centers(extents: extents, spacing: CGFloat(a.spacing))
        return zip(tiles, centers).map { tile, c in
            let s = Magnification.scale(distance: abs(pointer - c), iconSize: CGFloat(a.iconSize),
                                        spacing: CGFloat(a.spacing), maxScale: CGFloat(a.magnificationScale),
                                        range: CGFloat(a.magnificationRange))
            return 1 + (s - 1) * magnificationWeight(tile)
        }
    }

    /// The most the bar can grow while magnifying. Found by sampling pointer positions across the bar,
    /// which is cheap and always matches the real curve.
    static func maxMagnifiedExtra(tiles: [DockTile], _ a: Appearance) -> CGFloat {
        guard a.magnification, !tiles.isEmpty else { return 0 }
        let extents = tiles.map { extent($0, a) }
        let half = baseSize(tiles: tiles, a).length / 2
        var best: CGFloat = 0
        for step in 0...40 {
            let p = -half + CGFloat(step) / 40 * half * 2
            let s = scales(tiles: tiles, extents: extents, pointer: p, a)
            best = max(best, zip(extents, s).map { $0 * ($1 - 1) }.reduce(0, +))
        }
        return best
    }
}

/// The magnification curve: a cosine bump centred on the pointer.
/// Scale is `maxScale` directly under the pointer and falls smoothly to 1 at `radius`.
enum Magnification {
    static func scale(distance: CGFloat, iconSize: CGFloat, spacing: CGFloat, maxScale: CGFloat, range: CGFloat) -> CGFloat {
        let radius = (iconSize + spacing) * range * 0.8
        guard radius > 0, distance < radius else { return 1 }
        let t = distance / radius
        return 1 + (maxScale - 1) * (cos(t * .pi) + 1) / 2
    }
}

enum WidgetMetrics {
    static func width(_ kind: WidgetKind, _ style: WidgetStyle, icon: CGFloat) -> CGFloat {
        switch (kind, style) {
        case (.nowPlaying, .compact): icon * 2.9
        case (.nowPlaying, .expanded): icon * 4.6
        case (_, .compact): icon
        case (_, .expanded): icon * 2
        }
    }
}
