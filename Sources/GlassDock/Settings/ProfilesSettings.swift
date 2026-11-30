import AppKit
import DockCore
import SwiftUI
import UniformTypeIdentifiers

/// Profiles list on the left, the selected profile's details and items on the right.
struct ProfilesSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsRouter.self) private var router

    var body: some View {
        HSplitView {
            profileList
                .frame(minWidth: 200, idealWidth: 220, maxWidth: 280)
            if let id = router.editingProfileId, model.config.profiles.contains(where: { $0.id == id }) {
                ProfileEditor(profile: profileBinding(model: model, id: id))
                    .id(id)
                    .frame(minWidth: 460)
            } else {
                ContentUnavailableView("Select a profile", systemImage: "square.stack.3d.up")
            }
        }
    }

    private var profileList: some View {
        VStack(spacing: 0) {
            List(selection: Binding(get: { router.editingProfileId }, set: { router.editingProfileId = $0 })) {
                ForEach(model.config.profiles) { p in
                    HStack {
                        Image(systemName: p.symbol)
                            .foregroundStyle(p.effectiveTint ?? .accentColor)
                            .frame(width: 22)
                        Text(p.name)
                        Spacer()
                        if p.id == model.activeProfile.id {
                            Text("Active").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(.green.opacity(0.2)))
                        }
                    }
                    .tag(p.id)
                    .contextMenu {
                        Button("Switch to \(p.name)") { model.switchProfile(to: p.id) }
                        Button("Duplicate") { duplicate(p) }
                        Button("Delete", role: .destructive) { delete(p) }.disabled(model.config.profiles.count < 2)
                    }
                }
                .onMove { from, to in model.store.config.profiles.move(fromOffsets: from, toOffset: to) }
            }
            Divider()
            HStack(spacing: 4) {
                Button { addProfile() } label: { Image(systemName: "plus") }
                Button {
                    if let p = model.config.profiles.first(where: { $0.id == router.editingProfileId }) { delete(p) }
                } label: { Image(systemName: "minus") }
                .disabled(model.config.profiles.count < 2)
                Button {
                    if let p = model.config.profiles.first(where: { $0.id == router.editingProfileId }) { duplicate(p) }
                } label: { Image(systemName: "plus.square.on.square") }
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(8)
        }
    }

    private func addProfile() {
        var taken = Set(model.config.profiles.map(\.id))
        let id = uniqueId("profile", &taken)
        let profile = Profile(id: id, name: "New Profile", symbol: "star.fill",
                              items: [.app("com.apple.finder"), .runningApps, .separator, .profileSwitcher, .trash])
        model.store.config.profiles.append(profile)
        router.editingProfileId = id
    }

    private func duplicate(_ p: Profile) {
        var taken = Set(model.config.profiles.map(\.id))
        var copy = p
        copy.id = uniqueId(p.id, &taken)
        copy.name = p.name + " Copy"
        model.store.config.profiles.append(copy)
        router.editingProfileId = copy.id
    }

    private func delete(_ p: Profile) {
        guard model.config.profiles.count > 1 else { return }
        model.store.backup(reason: "delete-profile")
        model.store.config.profiles.removeAll { $0.id == p.id }
        model.store.config = model.store.config.normalized()
        router.editingProfileId = model.activeProfile.id
    }

    private func uniqueId(_ base: String, _ taken: inout Set<String>) -> String {
        var candidate = base, n = 2
        while taken.contains(candidate) { candidate = "\(base)-\(n)"; n += 1 }
        taken.insert(candidate)
        return candidate
    }
}

// MARK: - Profile editor

struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var profile: Profile
    @State private var expandedItem: String?

    static let suggestedSymbols = [
        "house.fill", "briefcase.fill", "gamecontroller.fill", "music.note", "paintbrush.pointed.fill", "terminal.fill",
        "book.fill", "moon.fill", "sun.max.fill", "graduationcap.fill", "camera.fill", "film.fill",
        "chevron.left.forwardslash.chevron.right", "cart.fill", "heart.fill", "star.fill", "bolt.fill", "leaf.fill",
    ]

    var body: some View {
        Form {
            Section("Profile") {
                TextField("Name", text: $profile.name)
                HStack {
                    TextField("SF Symbol", text: $profile.symbol)
                    Image(systemName: profile.symbol).frame(width: 24)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30)), count: 9), spacing: 6) {
                    ForEach(Self.suggestedSymbols, id: \.self) { s in
                        Button { profile.symbol = s } label: {
                            Image(systemName: s)
                                .frame(width: 26, height: 26)
                                .background(RoundedRectangle(cornerRadius: 6).fill(profile.symbol == s ? Color.accentColor.opacity(0.3) : .clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                HexColorPicker(title: "Tint", hex: $profile.tint)
                if profile.id != model.activeProfile.id {
                    Button("Switch Dock to This Profile") { model.switchProfile(to: profile.id) }
                }
            }

            Section {
                ForEach($profile.items) { $item in
                    ItemRow(item: $item, isExpanded: Binding(
                        get: { expandedItem == item.id },
                        set: { expandedItem = $0 ? item.id : nil }
                    )) {
                        profile.items.removeAll { $0.id == item.id }
                    }
                }
                .onMove { from, to in profile.items.move(fromOffsets: from, toOffset: to) }
            } header: {
                HStack {
                    Text("Items (\(profile.items.count))")
                    Spacer()
                    AddItemMenu { newItem in
                        profile.items.append(newItem)
                        profile.items = DockItem.uniquified(profile.items)
                        expandedItem = profile.items.last?.id
                    }
                }
            } footer: {
                Text("Drag rows to reorder. Changes apply to the dock instantly. You can also drag apps and folders straight onto the dock, and right-click items there.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// "+ Add" menu for dock items.
struct AddItemMenu: View {
    let add: (DockItem) -> Void

    var body: some View {
        Menu {
            Button("App…") { if let bid = ItemPickers.chooseApp() { add(.app(bid)) } }
            Button("Folder Stack…") { if let path = ItemPickers.chooseFolder() { add(.folder(path)) } }
            Button("Downloads Stack") { add(.folder("~/Downloads")) }
            Button("Link") { add(.link("https://", label: "New Link")) }
            Menu("Widget") {
                Button("Now Playing") { add(.widget(.nowPlaying)) }
                Button("Battery") { add(.widget(.battery)) }
                Button("CPU") { add(.widget(.cpu)) }
                Button("RAM") { add(.widget(.ram)) }
                Button("Clock") { add(.widget(.clock)) }
            }
            Divider()
            Button("Separator") { add(.separator) }
            Button("Spacer") { add(.spacer()) }
            Button("Running Apps Area") { add(.runningApps) }
            Button("Profile Switcher") { add(.profileSwitcher) }
            Button("Trash") { add(.trash) }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .fixedSize()
    }
}

enum ItemPickers {
    @MainActor static func chooseApp() -> String? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.prompt = "Add to Dock"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }

    @MainActor static func chooseFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Add Stack"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

// MARK: - Item row

struct ItemRow: View {
    @Binding var item: DockItem
    @Binding var isExpanded: Bool
    let onDelete: () -> Void

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            editor.padding(.vertical, 4)
        } label: {
            HStack(spacing: 10) {
                icon.frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Remove")
            }
        }
    }

    @ViewBuilder private var icon: some View {
        switch item.content {
        case .app(let a): Image(nsImage: IconCache.icon(bundleId: a.bundleId)).resizable()
        case .folder(let f): Image(nsImage: IconCache.icon(path: f.expandedPath)).resizable()
        case .url(let l): Image(systemName: l.symbol ?? "globe")
        case .widget(let w): Image(systemName: Self.widgetSymbol(w.kind))
        case .profileSwitcher: Image(systemName: "square.stack.3d.up.fill")
        case .separator: Image(systemName: "line.diagonal")
        case .spacer: Image(systemName: "arrow.left.and.right")
        case .trash: Image(nsImage: IconCache.icon(path: DockActions.trashURL.path)).resizable()
        case .runningApps: Image(systemName: "app.badge.checkmark")
        }
    }

    static func widgetSymbol(_ k: WidgetKind) -> String {
        switch k {
        case .nowPlaying: "music.note"
        case .battery: "battery.75percent"
        case .cpu: "cpu"
        case .ram: "memorychip"
        case .clock: "clock"
        }
    }

    private var title: String {
        switch item.content {
        case .app(let a): a.label ?? IconCache.appName(bundleId: a.bundleId)
        case .folder(let f): f.displayName
        case .url(let l): l.label
        case .widget(let w): "Widget: " + w.kind.rawValue
        case .profileSwitcher: "Profile Switcher"
        case .separator: "Separator"
        case .spacer: "Spacer"
        case .trash: "Trash"
        case .runningApps: "Running Apps"
        }
    }

    private var subtitle: String {
        switch item.content {
        case .app(let a): a.bundleId
        case .folder(let f): "\(f.path) · \(f.display.rawValue) · \(f.sort.rawValue)"
        case .url(let l): l.url
        case .widget(let w): w.style.rawValue
        case .spacer(let s): s.size.map { "\(Int($0)) pt" } ?? "auto"
        case .runningApps: "Unpinned running apps appear here (as a stack or side by side)"
        case .profileSwitcher: "Click to cycle, right-click for the list"
        default: item.id
        }
    }

    @ViewBuilder private var editor: some View {
        switch item.content {
        case .app:
            let app = $item.payload({ if case .app(let a) = $0 { return a }; return nil }, { .app($0) }, fallback: AppItem(bundleId: ""))
            HStack {
                TextField("Bundle ID", text: app.bundleId)
                Button("Choose…") { if let bid = ItemPickers.chooseApp() { app.wrappedValue.bundleId = bid } }
            }
            TextField("Custom label (optional)", text: Binding(get: { app.wrappedValue.label ?? "" },
                                                               set: { app.wrappedValue.label = $0.isEmpty ? nil : $0 }))
        case .folder:
            let f = $item.payload({ if case .folder(let v) = $0 { return v }; return nil }, { .folder($0) }, fallback: FolderItem(path: "~"))
            HStack {
                TextField("Path", text: f.path)
                Button("Choose…") { if let p = ItemPickers.chooseFolder() { f.wrappedValue.path = p } }
            }
            TextField("Custom label (optional)", text: Binding(get: { f.wrappedValue.label ?? "" },
                                                               set: { f.wrappedValue.label = $0.isEmpty ? nil : $0 }))
            Picker("Display", selection: f.display) { ForEach(FolderDisplay.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
            Picker("Sort", selection: f.sort) { ForEach(FolderSort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            Picker("Tile shows", selection: f.preview) { ForEach(FolderPreview.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
            Stepper("Max items: \(f.wrappedValue.maxItems)", value: f.maxItems, in: 5...200, step: 5)
        case .url:
            let l = $item.payload({ if case .url(let v) = $0 { return v }; return nil }, { .url($0) }, fallback: LinkItem(url: "", label: ""))
            TextField("URL", text: l.url)
            TextField("Label", text: l.label)
            TextField("SF Symbol (optional)", text: Binding(get: { l.wrappedValue.symbol ?? "" },
                                                            set: { l.wrappedValue.symbol = $0.isEmpty ? nil : $0 }))
        case .widget:
            let w = $item.payload({ if case .widget(let v) = $0 { return v }; return nil }, { .widget($0) }, fallback: WidgetItem(kind: .clock))
            Picker("Kind", selection: w.kind) { ForEach(WidgetKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            Picker("Style", selection: w.style) { ForEach(WidgetStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) } }
                .pickerStyle(.segmented)
        case .spacer:
            let s = $item.payload({ if case .spacer(let v) = $0 { return v }; return nil }, { .spacer($0) }, fallback: SpacerItem())
            HStack {
                Toggle("Custom width", isOn: Binding(get: { s.wrappedValue.size != nil }, set: { s.wrappedValue.size = $0 ? 24 : nil }))
                if let size = s.wrappedValue.size {
                    Slider(value: Binding(get: { size }, set: { s.wrappedValue.size = $0 }), in: 4...200)
                    Text("\(Int(size)) pt").monospacedDigit().frame(width: 50)
                }
            }
        default:
            Text("No options").foregroundStyle(.secondary)
        }
    }
}
