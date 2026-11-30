import AppKit
import DockCore
import SwiftUI

/// The contents of a stack popup.
struct StackView: View {
    let folder: FolderItem
    let stack: FolderStackModel
    let display: FolderDisplay
    let edge: DockPosition
    let dismiss: () -> Void

    @State private var appeared = false

    static let fanIconInset: CGFloat = 46
    static let gridColumns = 5

    static func preferredSize(display: FolderDisplay, count: Int) -> CGSize {
        switch display {
        case .fan, .auto:
            return CGSize(width: 400, height: CGFloat(min(count, 10)) * 58 + 70)
        case .grid:
            let cols = max(1, min(gridColumns, count))
            let rows = max(1, Int(ceil(Double(count) / Double(gridColumns))))
            return CGSize(width: CGFloat(cols) * 92 + 40, height: min(520, CGFloat(rows) * 100 + 96))
        case .list:
            return CGSize(width: 320, height: min(520, CGFloat(max(1, count)) * 34 + 96))
        }
    }

    var body: some View {
        Group {
            switch display {
            case .fan, .auto: fan
            case .grid: panelChrome { grid }
            case .list: panelChrome { list }
            }
        }
        .scaleEffect(appeared ? 1 : 0.6, anchor: anchor)
        .opacity(appeared ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { appeared = true } }
    }

    private var anchor: UnitPoint {
        switch edge {
        case .bottom: display == .fan ? .bottomTrailing : .bottom
        case .left: .leading
        case .right: .trailing
        }
    }

    // MARK: Fan

    /// Items rise from the tile in a gentle arc, newest nearest the dock, with labels on the left.
    private var fan: some View {
        let items = Array(stack.entries.prefix(10))
        return VStack(alignment: .trailing, spacing: 6) {
            Spacer(minLength: 0)
            openInFinderButton
                .padding(.trailing, Self.fanIconInset - 28)
            ForEach(Array(items.enumerated().reversed()), id: \.element.id) { index, entry in
                FanRow(entry: entry, dismiss: dismiss)
                    .modifier(FanArc(index: index, appeared: appeared))
            }
        }
        .padding(.trailing, Self.fanIconInset - 28)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    // MARK: Grid

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 8), count: min(Self.gridColumns, max(1, stack.entries.count))),
                      spacing: 12) {
                ForEach(stack.entries) { entry in
                    GridCell(entry: entry, dismiss: dismiss)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.never)
    }

    // MARK: List

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(stack.entries) { entry in
                    ListRow(entry: entry, dismiss: dismiss)
                }
            }
            .padding(.horizontal, 8)
        }
        .scrollIndicators(.never)
    }

    // MARK: Shared

    private func panelChrome<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text(folder.displayName).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(stack.entries.count) items").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            if stack.entries.isEmpty {
                Text("Empty").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                content()
            }
            openInFinderButton.padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The glass behind grids and lists is an NSGlassEffectView set up by StackPanelController.
    }

    private var openInFinderButton: some View {
        let hidden = display == .fan ? max(0, stack.entries.count - 10) : 0
        return Button {
            DockActions.open(path: folder.expandedPath)
            dismiss()
        } label: {
            Label(hidden > 0 ? "Open in Finder (\(hidden) more)" : "Open in Finder", systemImage: "arrow.up.forward.app")
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
    }
}

// MARK: - Rows

private struct EntryActions: ViewModifier {
    let entry: FolderStackModel.Entry
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                NSWorkspace.shared.open(entry.url)
                dismiss()
            }
            // Drag files straight out of the stack into other apps.
            .onDrag { NSItemProvider(contentsOf: entry.url) ?? NSItemProvider() }
            .contextMenu {
                Button("Open") { NSWorkspace.shared.open(entry.url); dismiss() }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]); dismiss() }
                Divider()
                Button("Move to Trash", role: .destructive) { DockActions.moveToTrash([entry.url]) }
            }
            .help(entry.name)
    }
}

/// Visual for one row of a fan: label capsule on the left, icon on the right. Shared by folder and app stacks.
struct StackFanRow: View {
    let title: String
    let image: NSImage
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 240, alignment: .trailing)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(hover ? AnyShapeStyle(Color.accentColor.opacity(0.85)) : AnyShapeStyle(.regularMaterial), in: Capsule())
                .foregroundStyle(hover ? .white : .primary)
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 52, height: 52)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                .scaleEffect(hover ? 1.08 : 1)
        }
        .onHover { h in withAnimation(.spring(response: 0.2)) { hover = h } }
    }
}

/// Visual for one cell of a grid: icon with a two-line name. Shared by folder and app stacks.
struct StackGridCell: View {
    let title: String
    let image: NSImage
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 56, height: 56)
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            Text(title)
                .font(.system(size: 11))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 28, alignment: .top)
        }
        .frame(width: 84)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(hover ? 0.1 : 0)))
        .onHover { hover = $0 }
    }
}

/// Places the row at `index` (0 = nearest the dock) on the fan's arc, with a staggered entrance.
struct FanArc: ViewModifier {
    let index: Int
    let appeared: Bool

    func body(content: Content) -> some View {
        let t = CGFloat(index) / 9
        content
            // The arc: higher items drift right and tilt slightly, like the system Dock's fan.
            .offset(x: t * t * 34)
            .rotationEffect(.degrees(Double(t) * 4), anchor: .trailing)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : CGFloat(index + 1) * 12)
            .animation(.spring(response: 0.42, dampingFraction: 0.78).delay(Double(index) * 0.018), value: appeared)
    }
}

private struct FanRow: View {
    let entry: FolderStackModel.Entry
    let dismiss: () -> Void

    var body: some View {
        StackFanRow(title: entry.name, image: entry.thumbnail ?? entry.icon)
            .modifier(EntryActions(entry: entry, dismiss: dismiss))
    }
}

private struct GridCell: View {
    let entry: FolderStackModel.Entry
    let dismiss: () -> Void

    var body: some View {
        StackGridCell(title: entry.name, image: entry.thumbnail ?? entry.icon)
            .modifier(EntryActions(entry: entry, dismiss: dismiss))
    }
}

private struct ListRow: View {
    let entry: FolderStackModel.Entry
    let dismiss: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: entry.thumbnail ?? entry.icon).resizable().aspectRatio(contentMode: .fit).frame(width: 22, height: 22)
            Text(entry.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(entry.dateAdded, format: .relative(presentation: .named))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(hover ? 0.1 : 0)))
        .onHover { hover = $0 }
        .modifier(EntryActions(entry: entry, dismiss: dismiss))
    }
}

// MARK: - Running apps stack

/// The "Open Apps" popup: running apps that aren't pinned in the current profile.
/// It reads the live list, so it updates while open and closes itself when the last app quits.
struct RunningAppsStackView: View {
    @Environment(AppModel.self) private var model
    let display: FolderDisplay
    let edge: DockPosition
    let dismiss: () -> Void
    @State private var appeared = false

    private var unpinnedApps: [RunningAppsModel.RunningApp] {
        DockLayout.unpinnedApps(for: model.activeProfile, running: model.running)
    }

    var body: some View {
        let apps = unpinnedApps
        Group {
            if display == .fan {
                VStack(alignment: .trailing, spacing: 6) {
                    Spacer(minLength: 0)
                    // Newest app nearest the dock.
                    ForEach(Array(apps.reversed().prefix(10).enumerated().reversed()), id: \.element.id) { index, app in
                        StackFanRow(title: app.name, image: icon(app))
                            .modifier(AppActions(app: app, dismiss: dismiss))
                            .modifier(FanArc(index: index, appeared: appeared))
                    }
                }
                .padding(.trailing, StackView.fanIconInset - 28)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            } else {
                VStack(spacing: 8) {
                    HStack {
                        Text("Open Apps").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text("\(apps.count) running").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 8),
                                                 count: min(StackView.gridColumns, max(1, apps.count))), spacing: 12) {
                            ForEach(apps) { app in
                                StackGridCell(title: app.name, image: icon(app))
                                    .modifier(AppActions(app: app, dismiss: dismiss))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.never)
                }
            }
        }
        .scaleEffect(appeared ? 1 : 0.6, anchor: edge == .bottom ? (display == .fan ? .bottomTrailing : .bottom) : (edge == .left ? .leading : .trailing))
        .opacity(appeared ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { appeared = true } }
        .onChange(of: apps.isEmpty) { _, empty in if empty { dismiss() } }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: apps.map(\.id))
    }

    private func icon(_ app: RunningAppsModel.RunningApp) -> NSImage {
        app.url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage()
    }
}

/// Click to switch to the app; right-click for the usual app actions.
private struct AppActions: ViewModifier {
    @Environment(AppModel.self) private var model
    let app: RunningAppsModel.RunningApp
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                DockActions.activate(app)
                dismiss()
            }
            .contextMenu {
                Button("Show") { DockActions.activate(app); dismiss() }
                if let bid = app.bundleId {
                    Button("Keep in Dock") { model.pin(bundleId: bid) }
                    Divider()
                    Button("Hide") { DockActions.hide(bundleId: bid) }
                    if bid != "com.apple.finder" {
                        Button("Quit") { DockActions.quit(bundleId: bid) }
                        Button("Force Quit") { DockActions.quit(bundleId: bid, force: true) }
                    }
                }
            }
            .help(app.name)
    }
}
