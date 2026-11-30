import AppKit
import DockCore
import SwiftUI

struct AppearanceSettings: View {
    @Binding var profile: Profile

    var body: some View {
        Form {
            Section("Size") {
                LabeledSlider(title: "Icon size", value: $profile.appearance.iconSize, range: 24...128, unit: "pt")
                LabeledSlider(title: "Spacing", value: $profile.appearance.spacing, range: 0...30, unit: "pt")
                LabeledSlider(title: "Padding", value: $profile.appearance.padding, range: 0...30, unit: "pt")
                HStack {
                    Toggle("Custom corner radius", isOn: Binding(
                        get: { profile.appearance.cornerRadius != nil },
                        set: { profile.appearance.cornerRadius = $0 ? 24 : nil }))
                    if profile.appearance.cornerRadius != nil {
                        Slider(value: Binding(get: { profile.appearance.cornerRadius ?? 24 },
                                              set: { profile.appearance.cornerRadius = $0 }), in: 0...60)
                    }
                }
            }
            Section("Magnification") {
                Toggle("Magnify icons under the pointer", isOn: $profile.appearance.magnification)
                LabeledSlider(title: "Maximum scale", value: $profile.appearance.magnificationScale, range: 1...2.5, unit: "×", decimals: 2)
                    .disabled(!profile.appearance.magnification)
                LabeledSlider(title: "Range (icons)", value: $profile.appearance.magnificationRange, range: 1...6, unit: "", decimals: 1)
                    .disabled(!profile.appearance.magnification)
            }
            Section("Glass") {
                Picker("Material", selection: $profile.appearance.glass) {
                    Text("Frosted (regular)").tag(GlassStyle.regular)
                    Text("Clear").tag(GlassStyle.clear)
                }
                .pickerStyle(.segmented)
                HexColorPicker(title: "Glass tint (overrides profile tint)", hex: $profile.appearance.tint)
            }
            Section("Labels & indicators") {
                Picker("App names", selection: $profile.appearance.labels) {
                    Text("On hover").tag(LabelMode.hover)
                    Text("Always").tag(LabelMode.always)
                    Text("Never").tag(LabelMode.never)
                }
                Picker("Running indicator", selection: $profile.appearance.indicator) {
                    Text("Dot").tag(IndicatorStyle.dot)
                    Text("Bar").tag(IndicatorStyle.bar)
                    Text("None").tag(IndicatorStyle.none)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String
    var decimals = 0

    var body: some View {
        HStack {
            Text(title)
            Slider(value: $value, in: range)
            Text(String(format: "%.\(decimals)f%@", value, unit))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .trailing)
        }
    }
}

struct BehaviorSettings: View {
    @Environment(AppModel.self) private var model
    @Binding var profile: Profile

    var body: some View {
        Form {
            Section("Placement") {
                Picker("Position on screen", selection: $profile.behavior.position) {
                    Text("Bottom").tag(DockPosition.bottom)
                    Text("Left").tag(DockPosition.left)
                    Text("Right").tag(DockPosition.right)
                }
                .pickerStyle(.segmented)
                Picker("Display", selection: $profile.behavior.screen) {
                    Text("Main display (with menu bar)").tag(ScreenChoice.primary)
                    Text("Follow the pointer").tag(ScreenChoice.pointer)
                }
            }
            Section {
                Picker("Hiding", selection: $profile.behavior.autohide) {
                    Text("Only over full-screen apps").tag(AutohideMode.fullscreenOnly)
                    Text("Always hide").tag(AutohideMode.always)
                    Text("Never hide").tag(AutohideMode.never)
                }
                Toggle("Move windows out of the dock's way", isOn: $profile.behavior.pushWindows)
                if profile.behavior.pushWindows && !model.isAccessibilityTrusted {
                    Label("Needs Accessibility permission", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                }
            } header: {
                Text("Visibility")
            } footer: {
                Text("“Only over full-screen apps” behaves like the system Dock with autohide off. The dock is always visible and zoomed or new windows stop above it. In full screen it hides completely and slides in when you push the pointer against the edge.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Apps") {
                Toggle("Show running apps that aren't pinned", isOn: $profile.behavior.showRunningApps)
                Picker("Unpinned running apps", selection: $profile.behavior.runningAppsDisplay) {
                    Text("In a stack").tag(RunningAppsDisplay.stack)
                    Text("Side by side").tag(RunningAppsDisplay.inline)
                }
                .pickerStyle(.segmented)
                .disabled(!profile.behavior.showRunningApps)
                Toggle("Bounce apps while they launch", isOn: $profile.behavior.bounceOnLaunch)
            }
        }
        .formStyle(.grouped)
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var newExclusion = ""

    var body: some View {
        @Bindable var store = model.store
        Form {
            Section("System Dock") {
                Toggle("Hide the macOS Dock while GlassDock runs", isOn: $store.config.global.hideSystemDock)
                Toggle("Restore the macOS Dock when quitting", isOn: $store.config.global.restoreSystemDockOnQuit)
                Toggle("Block the macOS Dock over full-screen apps", isOn: $store.config.global.blockSystemDockInFullscreen)
                    .help("macOS ignores the autohide delay in full screen. This keeps the pointer off the screen's last pixel row (corners excluded) so only GlassDock appears. Needs Accessibility.")
                LabeledContent("macOS Dock is currently", value: model.systemDock.isSystemDockHidden ? "Hidden" : "Visible")
                if let error = model.systemDock.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                }
                HStack {
                    Button("Hide Now") {
                        model.store.config.global.hideSystemDock = true
                        model.systemDock.apply(hide: true)
                    }
                    Button("Restore System Dock Now") {
                        model.store.config.global.hideSystemDock = false
                        model.systemDock.restoreSystemDock()
                    }
                }
            }
            Section {
                Toggle("Scroll on an app: up shows its windows, down hides it", isOn: $store.config.global.scrollAppActions)
            } header: {
                Text("Gestures")
            } footer: {
                Text("Swipe two fingers up over a running app's icon for App Exposé (all its windows), and down to hide the app. With a mouse, one wheel notch does the same.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Tint the dock while a Focus is on", isOn: $store.config.global.focusTint)
                HexColorPicker(title: "Custom colour (otherwise matches the Focus)", hex: $store.config.global.focusTintColor)
                    .disabled(!model.config.global.focusTint)
                LabeledContent("Focus right now", value: model.focus.canRead ? model.focus.modeName : "Can't read Focus status")
                if !model.focus.canRead {
                    Label("macOS blocked reading the Focus database. Give GlassDock Full Disk Access in System Settings › Privacy & Security.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                    Button("Open Full Disk Access Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                    }
                }
            } header: {
                Text("Focus")
            } footer: {
                Text("A status cue without a widget: the glass takes on the Focus colour (indigo for Do Not Disturb, teal for Sleep…). Focuses started by a schedule may not be detected.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Switching profiles") {
                Toggle("Two-finger swipe on the dock", isOn: $store.config.global.swipeToSwitch)
                Toggle("Hotkeys: ⌃⌥⌘← / ⌃⌥⌘→ and ⌃⌥⌘1…9", isOn: $store.config.global.profileHotkeys)
            }
            Section("General") {
                Toggle("Launch at login", isOn: $store.config.global.launchAtLogin)
                Toggle("Show menu bar icon", isOn: $store.config.global.showMenuBarIcon)
                Toggle("Show notification badges", isOn: $store.config.global.showBadges)
                LabeledSlider(title: "CPU/RAM sample interval", value: $store.config.global.statsInterval, range: 0.5...10, unit: " s", decimals: 1)
            }
            Section {
                ForEach(model.config.global.avoidanceExcludedBundleIds, id: \.self) { bid in
                    HStack {
                        Image(nsImage: IconCache.icon(bundleId: bid)).resizable().frame(width: 18, height: 18)
                        Text(IconCache.appName(bundleId: bid))
                        Text(bid).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button { model.store.config.global.avoidanceExcludedBundleIds.removeAll { $0 == bid } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add App…") {
                    if let bid = ItemPickers.chooseApp(), !model.config.global.avoidanceExcludedBundleIds.contains(bid) {
                        model.store.config.global.avoidanceExcludedBundleIds.append(bid)
                    }
                }
            } header: {
                Text("Never move windows of these apps")
            } footer: {
                Text("Useful for apps that manage their own window sizes (games, some creative tools).").font(.caption).foregroundStyle(.secondary)
            }
            Section("Config file") {
                LabeledContent("Location", value: model.store.fileURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.fileURL]) }
                    Button("Open Backups") { NSWorkspace.shared.open(model.store.backupsURL) }
                    Button("Back Up Now") { model.store.backup(reason: "manual") }
                }
                Text("config.json is watched: edit it in any editor (or let an agent edit it) and the dock updates on save.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Reset to Defaults…", role: .destructive) {
                    let alert = NSAlert()
                    alert.messageText = "Reset GlassDock to its default profiles?"
                    alert.informativeText = "Your current config is backed up first."
                    alert.addButton(withTitle: "Reset")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() == .alertFirstButtonReturn {
                        model.store.replace(with: ConfigStore.makeFirstRunConfig())
                    }
                }
            }
            Section {
                Button("Run Setup Again") { NSApp.sendAction(#selector(AppDelegate.rerunOnboarding), to: nil, from: nil) }
                Button("Quit GlassDock") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
    }
}

struct PermissionsSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                PermissionRow(
                    title: "Accessibility",
                    detail: "Needed to move windows out of the dock's way, detect full-screen apps reliably, list an app's windows and mirror notification badges.",
                    granted: model.isAccessibilityTrusted,
                    action: { AX.requestTrust(); AX.openAccessibilitySettings() }
                )
            }
            Section("Asked for automatically when needed") {
                LabeledContent("Downloads / Documents / Desktop", value: "When a stack shows that folder")
                LabeledContent("Automation (Music, Spotify, Finder)", value: "Now Playing fallback, Trash")
            }
            Section("Full-screen detection") {
                LabeledContent("Right now", value: model.fullscreen.isFullscreen ? "Full screen" : "Not full screen")
                Text(model.fullscreen.reason).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                // Re-read whenever full-screen state changes (the guard itself isn't observable).
                LabeledContent("System Dock blocker", value: model.fullscreen.isFullscreen ? model.edgeGuardStatus() : model.edgeGuardStatus())
            }
            Section("Now Playing source") {
                LabeledContent("Using", value: model.nowPlaying.source.rawValue)
                if model.nowPlaying.source != .adapter {
                    Text("To show media from every app (browsers, podcasts…), build with `scripts/bundle.sh --with-nowplaying`. It bundles the open-source mediaremote-adapter.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Tip") {
                Text("Rebuilding with an ad-hoc signature changes the app's identity, so macOS may ask for Accessibility again. Signing with a stable certificate (see README) avoids this.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(granted ? .green : .orange)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted { Button("Grant…", action: action).buttonStyle(.borderedProminent) }
            else { Text("Granted").foregroundStyle(.green) }
        }
        .padding(.vertical, 4)
    }
}
