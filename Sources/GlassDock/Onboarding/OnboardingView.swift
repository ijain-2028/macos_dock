import AppKit
import DockCore
import SwiftUI

@MainActor
final class OnboardingWindowController {
    private let model: AppModel
    private let onFinish: () -> Void
    private var window: NSWindow?
    private var closeToken: NSObjectProtocol?
    private var finished = false

    init(model: AppModel, onFinish: @escaping () -> Void) {
        self.model = model
        self.onFinish = onFinish
    }

    func show() {
        let view = OnboardingView { [weak self] in self?.finish() }.environment(model)
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.center()
        window = w
        // Closing the window with the red button counts as finishing (choices are applied live).
        closeToken = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        if let closeToken { NotificationCenter.default.removeObserver(closeToken) }
        window?.close()
        window = nil
        onFinish()
    }
}

/// First-run setup: permissions, system Dock, starting layout.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    let done: () -> Void
    @State private var step = 0
    @State private var hideSystemDock = true
    @State private var launchAtLogin = true

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch step {
                case 0: welcome.transition(.push(from: .trailing))
                case 1: accessibility.transition(.push(from: .trailing))
                case 2: systemDock.transition(.push(from: .trailing))
                default: finish.transition(.push(from: .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(32)

            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<4) { i in
                        Capsule().fill(.primary.opacity(i == step ? 0.8 : 0.2)).frame(width: i == step ? 18 : 7, height: 7)
                    }
                }
                Spacer()
                if step > 0 && step < 3 { Button("Back") { go(step - 1) } }
                Button(step == 3 ? "Start Using GlassDock" : "Continue") { step == 3 ? complete() : go(step + 1) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 560, height: 460)
        .animation(.spring(response: 0.3), value: step)
    }

    private func go(_ s: Int) { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { step = s } }

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(systemName: "dock.rectangle")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(.tint)
                .symbolEffect(.bounce, value: step)
            Text("Welcome to GlassDock").font(.largeTitle.bold())
            Text("A Liquid Glass dock with profiles, stacks and live indicators. It replaces the macOS Dock properly: windows stay out of its way, and it gets out of the way of full-screen apps.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text("We imported your current Dock layout as the **Main** profile.")
                .font(.callout)
        }
    }

    private var accessibility: some View {
        VStack(spacing: 16) {
            Image(systemName: "hand.raised.square.on.square.fill").font(.system(size: 54)).foregroundStyle(.orange)
            Text("Allow Accessibility").font(.title.bold())
            Text("macOS reserves the space above the real Dock automatically, but not for replacements. With Accessibility access, GlassDock moves zoomed and new windows above itself, detects full-screen apps, and shows notification badges.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            PermissionRow(title: "Accessibility", detail: "System Settings › Privacy & Security › Accessibility",
                          granted: model.isAccessibilityTrusted) {
                AX.requestTrust()
                AX.openAccessibilitySettings()
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(0.05)))
            Text("You can skip this and grant it later in Settings › Permissions.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var systemDock: some View {
        VStack(spacing: 16) {
            Image(systemName: "rectangle.bottomhalf.inset.filled").font(.system(size: 54)).foregroundStyle(.tint)
            Text("Replace the macOS Dock").font(.title.bold())
            Text("GlassDock hides the system Dock by making it auto-hide with a very long delay. Your original settings are saved and restored when you quit GlassDock.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Toggle("Hide the macOS Dock", isOn: $hideSystemDock)
                .toggleStyle(.switch)
                .onChange(of: hideSystemDock) { _, hide in
                    model.store.config.global.hideSystemDock = hide
                    model.systemDock.apply(hide: hide)
                }
            if let error = model.systemDock.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
            Text("If GlassDock ever crashes, relaunch it or run `defaults delete com.apple.dock autohide-delay; killall Dock` in Terminal.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private var finish: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles").font(.system(size: 54)).foregroundStyle(.tint)
            Text("You're set").font(.title.bold())
            VStack(alignment: .leading, spacing: 8) {
                Label("Swipe with two fingers on the dock, or press ⌃⌥⌘←/→, to switch profiles", systemImage: "hand.draw")
                Label("Right-click anything on the dock for options", systemImage: "cursorarrow.click.2")
                Label("Drag apps or folders onto the dock to add them", systemImage: "plus.app")
                Label("Settings › Agent & Import lets an AI design your dock", systemImage: "wand.and.stars")
            }
            .font(.callout)
            Toggle("Launch GlassDock at login", isOn: $launchAtLogin).toggleStyle(.switch).padding(.top, 8)
        }
    }

    private func complete() {
        model.store.config.global.hideSystemDock = hideSystemDock
        model.store.config.global.launchAtLogin = launchAtLogin
        model.systemDock.apply(hide: hideSystemDock)
        done()
    }
}
