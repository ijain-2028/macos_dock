import AppKit
import DockCore
import Observation
import SwiftUI

/// The app's shared state, passed into SwiftUI through the environment.
///
/// It owns every service (running apps, stats, battery, now playing...) and offers the actions
/// the UI calls (switch profile, pin, remove...). Views read `model.something` and SwiftUI
/// re-renders them automatically when that property changes. That's what `@Observable` does.
@MainActor
@Observable
final class AppModel {
    let store = ConfigStore()
    let running = RunningAppsModel()
    let stats = SystemStatsService()
    let battery = BatteryService()
    let nowPlaying = NowPlayingService()
    let badges = DockBadgeReader()
    let fullscreen = FullscreenDetector()
    let stacks = FolderStackRegistry()
    let trash = TrashState()
    let focus = FocusService()
    /// Bundle id of the app tile under the pointer (for scroll actions). Set by DockBarView.
    @ObservationIgnored var hoveredBundleId: String?
    /// Status of the full-screen edge guard, for Settings. Provided by AppDelegate.
    @ObservationIgnored var edgeGuardStatus: () -> String = { "Unknown" }

    /// The app's single model, for the few non-view helpers (like DockActions) that need it.
    static weak var shared: AppModel?
    let systemDock = SystemDockController()
    @ObservationIgnored let avoidance = WindowAvoidanceManager()

    /// Direction of the last profile switch, used to slide the new dock in from the correct side.
    var switchForward = true
    /// Briefly true after a switch to show the page dots and profile name.
    var showProfileHUD = false
    /// Accessibility permission state (re-checked periodically, since it can change any time).
    var isAccessibilityTrusted = AX.isTrusted

    /// Id of the dock item currently being dragged (for live reordering).
    @ObservationIgnored var draggingItemId: String?
    /// The dock window's frame on screen. Provided by DockWindowController.
    @ObservationIgnored var dockWindowFrame: () -> CGRect = { .zero }

    @ObservationIgnored private var hudWork: DispatchWorkItem?

    /// Converts a SwiftUI `.global` rect inside the dock window (origin top-left) into AppKit
    /// screen coordinates (origin bottom-left).
    func screenRect(fromDockGlobal r: CGRect) -> CGRect {
        let w = dockWindowFrame()
        return CGRect(x: w.minX + r.minX, y: w.maxY - r.maxY, width: r.width, height: r.height)
    }

    // Hooks set by AppDelegate so views can open windows without knowing about AppKit controllers.
    @ObservationIgnored var openSettings: (SettingsSection?) -> Void = { _ in }
    @ObservationIgnored var openStack: (FolderItem, CGRect) -> Void = { _, _ in }
    @ObservationIgnored var openRunningStack: (CGRect) -> Void = { _ in }

    var config: DockConfig { store.config }
    var activeProfile: Profile { store.config.activeProfile ?? Profile(id: "main", name: "Main", items: []) }

    // MARK: - Profiles

    func switchProfile(by offset: Int) {
        let profiles = store.config.profiles
        guard profiles.count > 1, let index = store.config.activeProfileIndex else { return }
        let next = (index + offset + profiles.count) % profiles.count
        switchProfile(to: profiles[next].id, forward: offset > 0)
    }

    func switchProfile(to id: String, forward: Bool? = nil) {
        guard id != store.config.activeProfileId,
              let newIndex = store.config.profiles.firstIndex(where: { $0.id == id }) else { return }
        let oldIndex = store.config.activeProfileIndex ?? 0
        switchForward = forward ?? (newIndex > oldIndex)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
            store.config.activeProfileId = id
        }
        flashProfileHUD()
    }

    private func flashProfileHUD() {
        withAnimation(.easeOut(duration: 0.2)) { showProfileHUD = true }
        hudWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                withAnimation(.easeIn(duration: 0.35)) { self?.showProfileHUD = false }
            }
        }
        hudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }

    // MARK: - Items

    func isPinned(_ bundleId: String) -> Bool {
        activeProfile.items.contains { $0.appBundleId == bundleId }
    }

    func pin(bundleId: String) {
        guard !isPinned(bundleId) else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            store.updateActiveProfile { profile in
                // Insert after the last app (before runningApps/separator), like the system Dock.
                let lastApp = profile.items.lastIndex { $0.kind == .app } ?? -1
                profile.items.insert(.app(bundleId), at: lastApp + 1)
                profile.items = DockItem.uniquified(profile.items)
            }
        }
    }

    func addItem(_ item: DockItem, at index: Int? = nil) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            store.updateActiveProfile { profile in
                let i = min(index ?? profile.items.count, profile.items.count)
                profile.items.insert(item, at: i)
                profile.items = DockItem.uniquified(profile.items)
            }
        }
    }

    func removeItem(id: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            store.updateActiveProfile { $0.items.removeAll { $0.id == id } }
        }
    }

    func moveItem(id: String, before targetId: String) {
        store.updateActiveProfile { profile in
            guard let from = profile.items.firstIndex(where: { $0.id == id }),
                  let to = profile.items.firstIndex(where: { $0.id == targetId }), from != to else { return }
            let item = profile.items.remove(at: from)
            profile.items.insert(item, at: to)
        }
    }

    func updateItem(id: String, _ change: (inout DockItem) -> Void) {
        store.updateActiveProfile { profile in
            guard let i = profile.items.firstIndex(where: { $0.id == id }) else { return }
            change(&profile.items[i])
        }
    }

    // MARK: - Import

    /// Applies an imported config (from the Agent flow) after the user confirmed the preview.
    func applyImport(_ incoming: DockConfig, mode: ImportMode) {
        let merged = ConfigMerge.apply(incoming, to: store.config, mode: mode)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
            store.replace(with: merged)
        }
    }
}

/// Settings sidebar sections (also used to deep-link from the dock's menus).
enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case profiles = "Profiles & Items"
    case appearance = "Appearance"
    case behavior = "Behavior"
    case general = "General"
    case agent = "Agent & Import"
    case permissions = "Permissions"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .profiles: "square.stack.3d.up.fill"
        case .appearance: "paintpalette.fill"
        case .behavior: "dock.rectangle"
        case .general: "gearshape.fill"
        case .agent: "sparkles"
        case .permissions: "lock.shield.fill"
        }
    }
}
