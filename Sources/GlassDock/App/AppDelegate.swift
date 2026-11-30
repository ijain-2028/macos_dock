import AppKit
import DockCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var model: AppModel!
    private var dock: DockWindowController!
    private var stacks: StackPanelController!
    private var settings: SettingsWindowController!
    private var onboarding: OnboardingWindowController?
    private var statusItem: NSStatusItem?
    private var permissionTimer: Timer?
    private let edgeGuard = FullscreenEdgeGuard()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel()
        self.model = model
        AppModel.shared = model
        stacks = StackPanelController(model: model)
        settings = SettingsWindowController(model: model)
        model.openSettings = { [weak self] section in self?.settings.show(section: section) }
        model.openStack = { [weak self] folder, rect in self?.stacks.toggle(folder: folder, anchor: rect) }
        model.openRunningStack = { [weak self] rect in self?.stacks.toggleRunningApps(anchor: rect) }

        // Start the live services.
        model.running.start()
        model.stats.start(interval: model.config.global.statsInterval)
        model.battery.start()
        model.trash.start()
        model.focus.start()
        model.nowPlaying.start()
        model.fullscreen.start()

        // Keep the system Dock from popping up over full-screen apps.
        edgeGuard.isActive = { [weak self] in
            guard let model = self?.model else { return false }
            let g = model.config.global
            return g.blockSystemDockInFullscreen && g.hideSystemDock && model.systemDock.isSystemDockHidden
                && model.fullscreen.isFullscreen
        }
        edgeGuard.edge = { [weak self] in self?.model.systemDock.edge ?? .minY }
        edgeGuard.screen = { [weak self] in self?.model.fullscreen.screenProvider() }
        edgeGuard.start()
        model.edgeGuardStatus = { [weak self] in self?.edgeGuard.statusDescription ?? "Unknown" }
        if model.config.global.showBadges { model.badges.start() }

        dock = DockWindowController(model: model)

        // Always make the system Dock match the config at launch (it's on by default), whether
        // or not onboarding has been finished. Onboarding can still turn it off.
        model.systemDock.apply(hide: model.config.global.hideSystemDock)
        if model.store.isFirstLaunch || !UserDefaults.standard.bool(forKey: "OnboardingComplete") {
            showOnboarding()
        }

        applyGlobalSettings()
        // React to global setting changes made in Settings, by an import, or by editing config.json.
        observeChanges({ [weak self] in _ = self?.model.config.global }, onChange: { [weak self] in self?.applyGlobalSettings() })

        // Accessibility can be granted (or revoked) at any time in System Settings, so poll it.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let trusted = AX.isTrusted
                if trusted != self.model.isAccessibilityTrusted {
                    self.model.isAccessibilityTrusted = trusted
                    self.model.avoidance.restartIfNeeded()
                    self.updateStatusIcon()
                }
            }
        }

        // A missing Accessibility grant silently breaks full-screen hiding, blocking the system Dock,
        // window pushing and badges, so say so loudly (once per launch).
        if UserDefaults.standard.bool(forKey: "OnboardingComplete") && !AX.isTrusted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.warnAboutAccessibility() }
        }
    }

    private func warnAboutAccessibility() {
        guard !AX.isTrusted else { return }
        let alert = NSAlert()
        alert.messageText = "GlassDock needs Accessibility permission"
        alert.informativeText = """
        Without it, GlassDock can't hide over full-screen apps, keep the macOS Dock from appearing there, \
        move windows out of its way, or show badges.

        If GlassDock is already listed in Privacy & Security › Accessibility, that entry probably \
        belongs to an older build. Remove it with the − button, then add GlassDock again (or turn it \
        back on when prompted).
        """
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Later")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            AX.requestTrust()
            AX.openAccessibilitySettings()
        }
    }

    /// The menu bar icon shows a warning while Accessibility is missing.
    private func updateStatusIcon() {
        let symbol = model.isAccessibilityTrusted ? "dock.rectangle" : "exclamationmark.triangle"
        statusItem?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "GlassDock")
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.store.saveNow()
        if model.config.global.restoreSystemDockOnQuit { model.systemDock.restoreSystemDock() }
    }

    /// Reopening the app (e.g. double-clicking it in Finder while running) opens Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show(section: nil)
        return true
    }

    // MARK: - Global settings

    private var appliedGlobal: GlobalSettings?

    private func applyGlobalSettings() {
        let g = model.config.global
        defer { appliedGlobal = g }
        let old = appliedGlobal

        if old?.statsInterval != g.statsInterval && old != nil { model.stats.start(interval: g.statsInterval) }
        if g.showBadges { model.badges.start() } else { model.badges.stop() }
        if old?.launchAtLogin != g.launchAtLogin && LaunchAtLogin.isEnabled != g.launchAtLogin { LaunchAtLogin.set(g.launchAtLogin) }
        if let old, old.hideSystemDock != g.hideSystemDock { model.systemDock.apply(hide: g.hideSystemDock) }
        if old?.showMenuBarIcon != g.showMenuBarIcon { updateStatusItem(visible: g.showMenuBarIcon) }
        if old?.profileHotkeys != g.profileHotkeys { registerHotkeys(enabled: g.profileHotkeys) }
        model.avoidance.excludedBundleIds = Set(g.avoidanceExcludedBundleIds)
    }

    private func registerHotkeys(enabled: Bool) {
        let center = HotKeyCenter.shared
        center.unregisterAll()
        guard enabled else { return }
        center.register(keyCode: 0x7B) { [weak self] in self?.model.switchProfile(by: -1) }   // ←
        center.register(keyCode: 0x7C) { [weak self] in self?.model.switchProfile(by: 1) }    // →
        for (index, code) in HotKeyCenter.digitKeyCodes.enumerated() {
            center.register(keyCode: code) { [weak self] in
                guard let self, index < self.model.config.profiles.count else { return }
                self.model.switchProfile(to: self.model.config.profiles[index].id)
            }
        }
    }

    // MARK: - Menu bar item

    private func updateStatusItem(visible: Bool) {
        if !visible {
            if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateStatusIcon()
    }

    // MARK: - Onboarding

    private func showOnboarding() {
        let controller = OnboardingWindowController(model: model) { [weak self] in
            UserDefaults.standard.set(true, forKey: "OnboardingComplete")
            self?.onboarding = nil
        }
        onboarding = controller
        controller.show()
    }

    @objc func rerunOnboarding() { showOnboarding() }
}

// The status menu is rebuilt each time it opens, so the profile list is always current.
extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !AX.isTrusted {
            menu.addItem(withTitle: "⚠︎ Accessibility permission needed…", action: #selector(fixAccessibility), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        let header = NSMenuItem(title: "Profiles", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for (index, profile) in model.config.profiles.enumerated() {
            let item = NSMenuItem(title: profile.name, action: #selector(selectProfile(_:)), keyEquivalent: index < 9 ? "\(index + 1)" : "")
            item.keyEquivalentModifierMask = [.control, .option, .command]
            item.target = self
            item.representedObject = profile.id
            item.image = NSImage(systemSymbolName: profile.symbol, accessibilityDescription: nil)
            item.state = profile.id == model.activeProfile.id ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Agent Kit & Import…", action: #selector(openAgent), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let dockTitle = model.systemDock.isHiddenByUs ? "Show System Dock" : "Hide System Dock"
        menu.addItem(withTitle: dockTitle, action: #selector(toggleSystemDock), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit GlassDock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { model.switchProfile(to: id) }
    }

    @objc private func openSettings() { settings.show(section: nil) }
    @objc private func fixAccessibility() { AX.requestTrust(); AX.openAccessibilitySettings() }
    @objc private func openAgent() { settings.show(section: .agent) }

    @objc private func toggleSystemDock() {
        let hide = !model.systemDock.isHiddenByUs
        model.store.config.global.hideSystemDock = hide
        model.systemDock.apply(hide: hide)
    }
}
