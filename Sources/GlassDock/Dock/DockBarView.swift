import AppKit
import DockCore
import SwiftUI
import UniformTypeIdentifiers

/// The glass bar and its row (or column) of tiles.
struct DockBarView: View {
    @Environment(AppModel.self) private var model
    let profile: Profile
    /// Pointer position along the dock's main axis, relative to the bar's centre. nil = not hovering.
    let pointer: CGFloat?

    private var a: Appearance { profile.appearance }
    private var position: DockPosition { profile.behavior.position }
    private var isVertical: Bool { position != .bottom }

    var body: some View {
        let tiles = DockLayout.tiles(for: profile, running: model.running)
        let extents = tiles.map { DockLayout.extent($0, a) }
        let scales = DockLayout.scales(tiles: tiles, extents: extents, pointer: pointer, a)
        let hovered = hoveredIndex(extents: extents)

        // AnyLayout lets us switch between a row and a column without duplicating the content.
        let layout: AnyLayout = switch position {
        case .bottom: AnyLayout(HStackLayout(alignment: .bottom, spacing: a.spacing))
        case .left: AnyLayout(VStackLayout(alignment: .leading, spacing: a.spacing))
        case .right: AnyLayout(VStackLayout(alignment: .trailing, spacing: a.spacing))
        }

        layout {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                DockTileView(
                    tile: tile,
                    profile: profile,
                    baseExtent: extents[index],
                    scale: scales[index],
                    isHovered: hovered == index
                )
                .transition(.scale(scale: 0.2, anchor: anchor).combined(with: .opacity))
            }
        }
        // Profile switch: the old tiles fade and slide out while the new ones slide in. The glass
        // bar below isn't re-created, so its size animates smoothly between the two docks.
        .id(profile.id)
        .transition(.asymmetric(
            insertion: .offset(x: isVertical ? 0 : slide, y: isVertical ? slide : 0).combined(with: .opacity).combined(with: .scale(scale: 0.92)),
            // A quick removal so the old dock leaves the layout fast and doesn't hold the bar open.
            removal: .offset(x: isVertical ? 0 : -slide, y: isVertical ? -slide : 0).combined(with: .opacity)
                .animation(.easeOut(duration: 0.16))
        ))
        .padding(a.padding)
        // The glass slab is an NSGlassEffectView *behind* this view (DockContentView).
        // contentShape keeps the empty parts of the bar clickable for the context menu and drops.
        .contentShape(RoundedRectangle(cornerRadius: DockMetrics.cornerRadius(a), style: .continuous))
        // Pointer-driven magnification uses a quick, slightly bouncy spring for a fluid feel.
        .animation(.interpolatingSpring(stiffness: 420, damping: 32), value: pointer)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: tiles.map(\.id))
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            Drops.loadURLs(providers) { urls in handleBarDrop(urls) }
            return true
        }
        .contextMenu { BarContextMenu() }
        // Tell the window controller which app is under the pointer, for scroll actions.
        .onChange(of: hovered.flatMap { tiles[$0].bundleId }, initial: true) { _, bundleId in
            model.hoveredBundleId = bundleId
        }
    }

    private var slide: CGFloat { model.switchForward ? 60 : -60 }

    private var anchor: UnitPoint {
        switch position { case .bottom: .bottom; case .left: .leading; case .right: .trailing }
    }


    private func hoveredIndex(extents: [CGFloat]) -> Int? {
        guard let pointer else { return nil }
        let centers = DockLayout.centers(extents: extents, spacing: CGFloat(a.spacing))
        guard let i = centers.indices.min(by: { abs(centers[$0] - pointer) < abs(centers[$1] - pointer) }) else { return nil }
        return abs(centers[i] - pointer) <= extents[i] / 2 + CGFloat(a.spacing) ? i : nil
    }

    /// Dropping an app onto the bar pins it. Dropping a folder adds it as a stack.
    private func handleBarDrop(_ urls: [URL]) {
        for url in urls {
            if url.pathExtension == "app", let bid = Bundle(url: url)?.bundleIdentifier {
                model.pin(bundleId: bid)
            } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                let trash = model.activeProfile.items.firstIndex { $0.kind == .trash }
                model.addItem(DockItem(.folder(FolderItem(path: url.path))), at: trash)
            }
        }
    }
}

// MARK: - Tile

struct DockTileView: View {
    @Environment(AppModel.self) private var model
    let tile: DockTile
    let profile: Profile
    let baseExtent: CGFloat
    let scale: CGFloat
    let isHovered: Bool

    @State private var globalFrame: CGRect = .zero
    @State private var isDropTarget = false

    private var a: Appearance { profile.appearance }
    private var position: DockPosition { profile.behavior.position }
    private var isVertical: Bool { position != .bottom }
    private var icon: CGFloat { CGFloat(a.iconSize) }

    /// Tiles grow *away* from the screen edge, so the frame is aligned to that edge.
    private var edgeAlignment: Alignment {
        switch position { case .bottom: .bottom; case .left: .leading; case .right: .trailing }
    }

    var body: some View {
        let main = baseExtent * scale
        let thickness = icon * (scale > 1 && isIconLike ? scale : 1)

        content(main: main)
            .frame(width: isVertical ? thickness : main, height: isVertical ? main : thickness, alignment: edgeAlignment)
            .frame(width: isVertical ? icon : main, height: isVertical ? main : icon, alignment: edgeAlignment)
            .overlay(alignment: labelAlignment) { hoverLabel(main: main) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { globalFrame = $0 }
            .onDrop(of: [.fileURL, .plainText], delegate: TileDropDelegate(tile: tile, model: model, isTargeted: $isDropTarget))
            .onDrag(dragProvider)
            .contextMenu { TileContextMenu(tile: tile) }
            .help(label ?? "")
    }

    private var isIconLike: Bool {
        guard case .item(let item) = tile.kind else { return true }
        switch item.content {
        case .separator, .spacer, .widget: return false
        default: return true
        }
    }

    // MARK: Content per tile type

    @ViewBuilder
    private func content(main: CGFloat) -> some View {
        switch tile.kind {
        case .running(let app):
            iconButton(image: app.url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(), size: main,
                       bundleId: app.bundleId, isRunning: true) { DockActions.activate(app) }

        case .runningStack(let apps):
            Button { model.openRunningStack(screenRect) } label: {
                RunningStackTile(apps: apps, size: main)
                    .overlay(alignment: indicatorAlignment) { runningIndicator(isRunning: true) }
            }
            .buttonStyle(DockPressStyle())

        case .item(let item):
            switch item.content {
            case .app(let appItem):
                iconButton(image: IconCache.icon(bundleId: appItem.bundleId), size: main,
                           bundleId: appItem.bundleId, isRunning: model.running.isRunning(appItem.bundleId)) {
                    if profile.behavior.bounceOnLaunch { model.running.markLaunching(appItem.bundleId) }
                    DockActions.open(bundleId: appItem.bundleId)
                }

            case .folder(let folder):
                Button { model.openStack(folder, screenRect) } label: {
                    FolderTileView(folder: folder, size: main)
                }
                .buttonStyle(DockPressStyle())

            case .url(let link):
                Button { DockActions.open(link: link) } label: {
                    LinkTileView(link: link, size: main, tint: profile.effectiveTint)
                }
                .buttonStyle(DockPressStyle())

            case .widget(let widget):
                WidgetView(widget: widget, iconSize: icon, width: main, scale: scale)

            case .profileSwitcher:
                Button { model.switchProfile(by: 1) } label: {
                    ProfileSwitcherTile(size: main)
                }
                .buttonStyle(DockPressStyle())

            case .trash:
                Button { DockActions.openTrash() } label: {
                    Image(nsImage: IconCache.trashIcon(full: model.trash.isFull))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: main, height: main)
                        .scaleEffect(isDropTarget ? 1.12 : 1)
                }
                .buttonStyle(DockPressStyle())

            case .separator:
                RoundedRectangle(cornerRadius: 0.5)
                    .fill(.primary.opacity(0.25))
                    .frame(width: isVertical ? icon * 0.75 : 1, height: isVertical ? 1 : icon * 0.75)
                    .frame(width: isVertical ? icon : main, height: isVertical ? main : icon)

            case .spacer:
                Color.clear.frame(width: isVertical ? icon : main, height: isVertical ? main : icon)

            case .runningApps:
                EmptyView()
            }
        }
    }

    private func iconButton(image: NSImage, size: CGFloat, bundleId: String?, isRunning: Bool,
                            action: @escaping () -> Void) -> some View {
        let isLaunching = bundleId.map { model.running.launching.contains($0) } ?? false
        return Button(action: action) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .scaleEffect(isDropTarget ? 1.1 : 1)
                .overlay(alignment: .topTrailing) { badge(for: bundleId, size: size) }
                .modifier(BounceModifier(active: isLaunching, height: icon * 0.45, edge: position))
                .overlay(alignment: indicatorAlignment) { runningIndicator(isRunning: isRunning) }
        }
        .buttonStyle(DockPressStyle())
    }

    // MARK: Decorations

    @ViewBuilder
    private func badge(for bundleId: String?, size: CGFloat) -> some View {
        if model.config.global.showBadges, let bundleId, let text = model.badges.badges[bundleId] {
            Text(text.count > 4 ? "•" : text)
                .font(.system(size: max(10, size * 0.22), weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, size * 0.08)
                .frame(minWidth: size * 0.36, minHeight: size * 0.36)
                .background(Capsule().fill(.red.gradient))
                .offset(x: size * 0.08, y: -size * 0.06)
                .transition(.scale.combined(with: .opacity))
        }
    }

    private var indicatorAlignment: Alignment {
        switch position { case .bottom: .bottom; case .left: .leading; case .right: .trailing }
    }

    @ViewBuilder
    private func runningIndicator(isRunning: Bool) -> some View {
        if isRunning && a.indicator != .none {
            let gap = CGFloat(a.padding) / 2 + 1
            let shape: AnyShape = a.indicator == .dot ? AnyShape(Circle()) : AnyShape(Capsule())
            let long: CGFloat = a.indicator == .dot ? 4 : icon * 0.32
            shape
                .fill(.primary.opacity(0.75))
                .frame(width: isVertical ? 4 : long, height: isVertical ? long : 4)
                .offset(x: position == .left ? -gap - 2 : position == .right ? gap + 2 : 0,
                        y: position == .bottom ? gap + 2 : 0)
                .transition(.scale.combined(with: .opacity))
        }
    }

    private var labelAlignment: Alignment {
        switch position { case .bottom: .top; case .left: .leading; case .right: .trailing }
    }

    @ViewBuilder
    private func hoverLabel(main: CGFloat) -> some View {
        if let label, (a.labels == .hover && isHovered) || a.labels == .always {
            let lift = main * (isIconLike ? 1 : 0) - icon
            Text(label)
                .font(.system(size: a.labels == .always ? 10 : 13, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, a.labels == .always ? 6 : 10)
                .padding(.vertical, a.labels == .always ? 2 : 5)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
                .offset(x: position == .left ? icon + max(0, lift) + 14 : position == .right ? -(icon + max(0, lift) + 14) : 0,
                        y: position == .bottom ? -(max(0, lift) + (a.labels == .always ? 18 : 40)) : 0)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .bottom)))
        }
    }

    private var label: String? {
        switch tile.kind {
        case .running(let app): return app.name
        case .runningStack(let apps): return "Open Apps (\(apps.count))"
        case .item(let item):
            switch item.content {
            case .app(let a): return a.label ?? IconCache.appName(bundleId: a.bundleId)
            case .folder(let f): return f.displayName
            case .url(let l): return l.label
            case .trash: return "Trash"
            case .profileSwitcher: return "Profile: \(profile.name)"
            case .widget, .separator, .spacer, .runningApps: return nil
            }
        }
    }

    /// The tile's rectangle in screen coordinates (used to anchor stack popups).
    private var screenRect: CGRect { model.screenRect(fromDockGlobal: globalFrame) }

    private func dragProvider() -> NSItemProvider {
        guard case .item(let item) = tile.kind else {
            // Running apps can be dragged onto the bar to pin them.
            if case .running(let app) = tile.kind, let url = app.url { return NSItemProvider(object: url as NSURL) }
            return NSItemProvider()
        }
        model.draggingItemId = item.id
        return NSItemProvider(object: "glassdock-item:\(item.id)" as NSString)
    }
}

// MARK: - Helpers

/// Darkens a tile while it's pressed, like the system Dock.
struct DockPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.25 : 0)
            .contentShape(Rectangle())
    }
}

/// The classic "app is launching" bounce. Only active tiles run the animation, so idle tiles cost nothing.
struct BounceModifier: ViewModifier {
    let active: Bool
    let height: CGFloat
    let edge: DockPosition

    func body(content: Content) -> some View {
        if active {
            content.phaseAnimator([false, true]) { view, up in
                view.offset(x: edge == .left ? (up ? height : 0) : edge == .right ? (up ? -height : 0) : 0,
                            y: edge == .bottom ? (up ? -height : 0) : 0)
            } animation: { up in
                up ? .easeOut(duration: 0.28) : .easeIn(duration: 0.28)
            }
        } else {
            content
        }
    }
}

enum Drops {
    /// Loads file URLs from drag providers and calls back on the main thread.
    static func loadURLs(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers where provider.canLoadObject(ofClass: NSURL.self) {
            group.enter()
            _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                if let url = object as? URL { lock.lock(); urls.append(url); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) { MainActor.assumeIsolated { completion(urls) } }
    }
}

/// Handles drops onto a tile: reordering dock items, opening files with an app, moving files into
/// a folder stack, or trashing them.
struct TileDropDelegate: DropDelegate {
    let tile: DockTile
    let model: AppModel
    @Binding var isTargeted: Bool

    private var isInternalReorder: Bool { model.draggingItemId != nil }

    func validateDrop(info: DropInfo) -> Bool {
        isInternalReorder ? info.hasItemsConforming(to: [.plainText]) : info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        if let dragging = model.draggingItemId, info.hasItemsConforming(to: [.plainText]),
           !info.hasItemsConforming(to: [.fileURL]), case .item(let target) = tile.kind, dragging != target.id {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.moveItem(id: dragging, before: target.id) }
        } else if acceptsFiles {
            withAnimation(.spring(response: 0.25)) { isTargeted = true }
        }
    }

    func dropExited(info: DropInfo) { withAnimation(.spring(response: 0.25)) { isTargeted = false } }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: isInternalReorder ? .move : (acceptsFiles ? .copy : .forbidden))
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        if isInternalReorder { model.draggingItemId = nil; return true }
        guard acceptsFiles else { return false }
        let providers = info.itemProviders(for: [.fileURL])
        let tile = tile
        Drops.loadURLs(providers) { urls in
            guard !urls.isEmpty else { return }
            switch tile.kind {
            case .running(let app):
                if let bid = app.bundleId { DockActions.open(files: urls, withBundleId: bid) }
            case .runningStack:
                break
            case .item(let item):
                switch item.content {
                case .app(let a): DockActions.open(files: urls, withBundleId: a.bundleId)
                case .folder(let f): DockActions.drop(urls, intoFolder: f.expandedPath)
                case .trash: DockActions.moveToTrash(urls)
                default: break
                }
            }
        }
        return true
    }

    private var acceptsFiles: Bool {
        switch tile.kind {
        case .running: return true
        case .runningStack: return false
        case .item(let item):
            switch item.content {
            case .app, .folder, .trash: return true
            default: return false
            }
        }
    }
}
