import AppKit
import DockCore
import Observation
import SwiftUI

@MainActor
@Observable
final class SettingsRouter {
    var section: SettingsSection = .profiles
    /// The profile being edited in the profile-specific sections (defaults to the active one).
    var editingProfileId: String?
}

@MainActor
final class SettingsWindowController {
    private let model: AppModel
    private let router = SettingsRouter()
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show(section: SettingsSection?) {
        if let section { router.section = section }
        if router.editingProfileId == nil || !model.config.profiles.contains(where: { $0.id == router.editingProfileId }) {
            router.editingProfileId = model.activeProfile.id
        }
        if window == nil {
            let root = SettingsView().environment(model).environment(router)
            let w = NSWindow(contentViewController: NSHostingController(rootView: root))
            w.title = "GlassDock Settings"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.setContentSize(NSSize(width: 960, height: 660))
            w.minSize = NSSize(width: 820, height: 540)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsRouter.self) private var router

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: Binding(get: { router.section }, set: { if let s = $0 { router.section = s } })) { section in
                Label(section.rawValue, systemImage: section.symbol).tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            VStack(spacing: 0) {
                if let error = model.store.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.1))
                }
                switch router.section {
                case .profiles: ProfilesSettings()
                case .appearance: ProfileScoped { AppearanceSettings(profile: $0) }
                case .behavior: ProfileScoped { BehaviorSettings(profile: $0) }
                case .general: GeneralSettings()
                case .agent: AgentSettings()
                case .permissions: PermissionsSettings()
                }
            }
            .navigationTitle(router.section.rawValue)
        }
    }
}

/// Wraps a profile-specific settings page with a picker for which profile to edit.
struct ProfileScoped<Content: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsRouter.self) private var router
    @ViewBuilder let content: (Binding<Profile>) -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Editing profile").foregroundStyle(.secondary)
                Picker("", selection: Binding(
                    get: { router.editingProfileId ?? model.activeProfile.id },
                    set: { router.editingProfileId = $0 }
                )) {
                    ForEach(model.config.profiles) { p in
                        Label(p.name, systemImage: p.symbol).tag(p.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                Text("Changes apply live").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Divider()
            content(profileBinding(model: model, id: router.editingProfileId ?? model.activeProfile.id))
        }
    }
}

/// A two-way binding to one profile in the store. Setting it writes through to the config,
/// which saves to disk and updates the dock live.
@MainActor
func profileBinding(model: AppModel, id: String) -> Binding<Profile> {
    Binding(
        get: { model.config.profiles.first { $0.id == id } ?? model.activeProfile },
        set: { newValue in model.store.updateProfile(id: id) { $0 = newValue } }
    )
}

/// Builds a Binding to one field of a `DockItem.Content` case, e.g. the FolderItem inside `.folder`.
extension Binding where Value == DockItem {
    func payload<T>(_ extract: @escaping (DockItem.Content) -> T?, _ embed: @escaping (T) -> DockItem.Content, fallback: T) -> Binding<T> {
        Binding<T>(
            get: { extract(wrappedValue.content) ?? fallback },
            set: { wrappedValue.content = embed($0) }
        )
    }
}

/// A colour picker bound to an optional hex string, with a "none" option.
struct HexColorPicker: View {
    let title: String
    @Binding var hex: String?

    var body: some View {
        HStack {
            Toggle(title, isOn: Binding(get: { hex != nil }, set: { hex = $0 ? (hex ?? "#7AA2FF") : nil }))
            if hex != nil {
                ColorPicker("", selection: Binding(
                    get: { Color(hex: hex) ?? .accentColor },
                    set: { hex = $0.hexString }
                ), supportsOpacity: false)
                .labelsHidden()
                Text(hex ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
    }
}
