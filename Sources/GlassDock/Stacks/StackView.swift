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
                let t = CGFloat(index) / 9
                FanRow(entry: entry, dismiss: dismiss)
                    // The arc: higher items drift right and tilt slightly, like the system Dock's fan.
                    .offset(x: t * t * 34)
                    .rotationEffect(.degrees(Double(t) * 4), anchor: .trailing)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : CGFloat(index + 1) * 12)
                    .animation(.spring(response: 0.42, dampingFraction: 0.78).delay(Double(index) * 0.018), value: appeared)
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
        Button {
            DockActions.open(path: folder.expandedPath)
            dismiss()
        } label: {
            Label("Open in Finder", systemImage: "arrow.up.forward.app")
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

private struct FanRow: View {
    let entry: FolderStackModel.Entry
    let dismiss: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Text(entry.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 240, alignment: .trailing)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(hover ? AnyShapeStyle(Color.accentColor.opacity(0.85)) : AnyShapeStyle(.regularMaterial), in: Capsule())
                .foregroundStyle(hover ? .white : .primary)
            Image(nsImage: entry.thumbnail ?? entry.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 52, height: 52)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                .scaleEffect(hover ? 1.08 : 1)
        }
        .onHover { h in withAnimation(.spring(response: 0.2)) { hover = h } }
        .modifier(EntryActions(entry: entry, dismiss: dismiss))
    }
}

private struct GridCell: View {
    let entry: FolderStackModel.Entry
    let dismiss: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: entry.thumbnail ?? entry.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 56, height: 56)
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
            Text(entry.name)
                .font(.system(size: 11))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 28, alignment: .top)
        }
        .frame(width: 84)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(hover ? 0.1 : 0)))
        .onHover { hover = $0 }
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
