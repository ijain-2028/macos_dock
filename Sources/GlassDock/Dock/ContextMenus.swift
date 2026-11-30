import AppKit
import DockCore
import SwiftUI

/// Right-click menu for a tile. SwiftUI builds it when the menu opens, so the window list is fresh.
struct TileContextMenu: View {
    @Environment(AppModel.self) private var model
    let tile: DockTile

    var body: some View {
        switch tile.kind {
        case .running(let app):
            appMenu(bundleId: app.bundleId, pid: app.id, pinnedItemId: nil)
        case .runningStack(let apps):
            ForEach(apps) { app in
                Button { DockActions.activate(app) } label: {
                    Label { Text(app.name) } icon: { Image(nsImage: app.url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage()) }
                }
            }
            Divider()
            Button("Keep All in Dock") { apps.compactMap(\.bundleId).forEach { model.pin(bundleId: $0) } }
            Button("Hide All") { apps.compactMap(\.bundleId).forEach { DockActions.hide(bundleId: $0) } }
            Divider()
            RunningAppsDisplayPicker()
        case .item(let item):
            switch item.content {
            case .app(let a):
                appMenu(bundleId: a.bundleId, pid: model.running.app(for: a.bundleId)?.id, pinnedItemId: item.id)
            case .folder(let f):
                folderMenu(item: item, folder: f)
            case .url(let l):
                Button("Open \(l.label)") { DockActions.open(link: l) }
                Divider()
                removeButton(item.id)
            case .widget(let w):
                widgetMenu(item: item, widget: w)
            case .profileSwitcher:
                ProfilesMenuItems()
                Divider()
                Button("Edit Profiles…") { model.openSettings(.profiles) }
                removeButton(item.id)
            case .trash:
                Button("Open Trash") { DockActions.openTrash() }
                Button("Empty Trash…") { confirmEmptyTrash() }
            case .separator, .spacer, .runningApps:
                removeButton(item.id)
            }
        }
    }

    @ViewBuilder
    private func appMenu(bundleId: String?, pid: pid_t?, pinnedItemId: String?) -> some View {
        if let pid {
            let windows = WindowList.windows(for: pid)
            if !windows.isEmpty {
                ForEach(windows) { w in
                    Button(w.isMinimized ? "◇ \(w.title)" : w.title) { WindowList.raise(w, pid: pid) }
                }
                Divider()
            }
        }
        if let bundleId {
            if let pinnedItemId {
                Button("Remove from Dock") { model.removeItem(id: pinnedItemId) }
            } else {
                Button("Keep in Dock") { model.pin(bundleId: bundleId) }
            }
            Menu("Add to Profile") {
                ForEach(model.config.profiles.filter { $0.id != model.activeProfile.id }) { profile in
                    Button(profile.name) {
                        model.store.updateProfile(id: profile.id) { p in
                            if !p.items.contains(where: { $0.appBundleId == bundleId }) {
                                let lastApp = p.items.lastIndex { $0.kind == .app } ?? -1
                                p.items.insert(.app(bundleId), at: lastApp + 1)
                                p.items = DockItem.uniquified(p.items)
                            }
                        }
                    }
                }
            }
            Button("Show in Finder") { DockActions.revealApp(bundleId: bundleId) }
            if pid != nil {
                Divider()
                Button("Hide") { DockActions.hide(bundleId: bundleId) }
                if bundleId != "com.apple.finder" {
                    Button("Quit") { DockActions.quit(bundleId: bundleId) }
                    Button("Force Quit") { DockActions.quit(bundleId: bundleId, force: true) }
                }
            }
        }
    }

    @ViewBuilder
    private func folderMenu(item: DockItem, folder: FolderItem) -> some View {
        Button("Open \"\(folder.displayName)\"") { DockActions.open(path: folder.expandedPath) }
        Button("Show in Finder") { DockActions.reveal(path: folder.expandedPath) }
        Divider()
        Picker("Sort By", selection: folderBinding(item.id, \.sort, folder.sort)) {
            Text("Date Added").tag(FolderSort.dateAdded)
            Text("Date Modified").tag(FolderSort.dateModified)
            Text("Name").tag(FolderSort.name)
            Text("Kind").tag(FolderSort.kind)
        }
        Picker("Display As", selection: folderBinding(item.id, \.display, folder.display)) {
            Text("Automatic").tag(FolderDisplay.auto)
            Text("Fan").tag(FolderDisplay.fan)
            Text("Grid").tag(FolderDisplay.grid)
            Text("List").tag(FolderDisplay.list)
        }
        Picker("Show As", selection: folderBinding(item.id, \.preview, folder.preview)) {
            Text("Stack").tag(FolderPreview.stack)
            Text("Folder").tag(FolderPreview.icon)
        }
        Divider()
        removeButton(item.id)
    }

    @ViewBuilder
    private func widgetMenu(item: DockItem, widget: WidgetItem) -> some View {
        Picker("Style", selection: Binding(
            get: { widget.style },
            set: { style in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    model.updateItem(id: item.id) { $0.content = .widget(WidgetItem(kind: widget.kind, style: style)) }
                }
            }
        )) {
            Text("Compact").tag(WidgetStyle.compact)
            Text("Expanded").tag(WidgetStyle.expanded)
        }
        if widget.kind == .nowPlaying, model.nowPlaying.track != nil {
            Divider()
            Button("Play/Pause") { model.nowPlaying.togglePlayPause() }
            Button("Next Track") { model.nowPlaying.next() }
            Button("Previous Track") { model.nowPlaying.previous() }
            Button("Open Player") { model.nowPlaying.openSourceApp() }
        }
        Divider()
        removeButton(item.id)
    }

    private func removeButton(_ id: String) -> some View {
        Button("Remove from Dock", role: .destructive) { model.removeItem(id: id) }
    }

    /// A Binding that edits one field of a folder item in the active profile.
    private func folderBinding<T>(_ id: String, _ keyPath: WritableKeyPath<FolderItem, T>, _ current: T) -> Binding<T> {
        Binding(
            get: { current },
            set: { value in
                model.updateItem(id: id) { item in
                    if case .folder(var f) = item.content { f[keyPath: keyPath] = value; item.content = .folder(f) }
                }
            }
        )
    }

    private func confirmEmptyTrash() {
        let alert = NSAlert()
        alert.messageText = "Are you sure you want to permanently erase the items in the Trash?"
        alert.informativeText = "You can't undo this action."
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { DockActions.emptyTrash() }
    }
}

/// Right-click menu on the empty part of the bar.
struct BarContextMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ProfilesMenuItems()
        Divider()
        let a = model.activeProfile.appearance
        Toggle("Magnification", isOn: Binding(
            get: { a.magnification },
            set: { v in model.store.updateActiveProfile { $0.appearance.magnification = v } }
        ))
        Picker("Position on Screen", selection: Binding(
            get: { model.activeProfile.behavior.position },
            set: { v in model.store.updateActiveProfile { $0.behavior.position = v } }
        )) {
            Text("Bottom").tag(DockPosition.bottom)
            Text("Left").tag(DockPosition.left)
            Text("Right").tag(DockPosition.right)
        }
        RunningAppsDisplayPicker()
        Picker("Hiding", selection: Binding(
            get: { model.activeProfile.behavior.autohide },
            set: { v in model.store.updateActiveProfile { $0.behavior.autohide = v } }
        )) {
            Text("Only over full-screen apps").tag(AutohideMode.fullscreenOnly)
            Text("Always hide").tag(AutohideMode.always)
            Text("Never hide").tag(AutohideMode.never)
        }
        Divider()
        Button("Dock Settings…") { model.openSettings(nil) }
        Button("Agent Kit & Import…") { model.openSettings(.agent) }
    }
}

/// "Switch to profile" items, reused by several menus.
struct ProfilesMenuItems: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(Array(model.config.profiles.enumerated()), id: \.element.id) { index, profile in
            Toggle(isOn: Binding(
                get: { profile.id == model.activeProfile.id },
                set: { _ in model.switchProfile(to: profile.id) }
            )) {
                Label(profile.name, systemImage: profile.symbol)
            }
            .keyboardShortcut(index < 9
                ? KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.control, .option, .command])
                : nil)
        }
    }
}

/// "Stack vs side by side" for unpinned running apps, used in a couple of menus.
struct RunningAppsDisplayPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Picker("Open Apps", selection: Binding(
            get: { model.activeProfile.behavior.runningAppsDisplay },
            set: { v in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                    model.store.updateActiveProfile { $0.behavior.runningAppsDisplay = v }
                }
            }
        )) {
            Text("In a Stack").tag(RunningAppsDisplay.stack)
            Text("Side by Side").tag(RunningAppsDisplay.inline)
        }
    }
}
