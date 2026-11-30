import AppKit
import DockCore
import SwiftUI

/// The dock's window: a borderless, non-activating panel at the system Dock's window level.
///
/// - Non-activating: clicking the dock never steals focus from the app you're using.
/// - `.canJoinAllSpaces` + `.stationary`: on every desktop, and it doesn't move with Mission Control.
/// - `.fullScreenAuxiliary`: allowed to appear over full-screen apps (when revealed at the edge).
final class DockPanel: NSPanel {
    // A *convenience* init: defining a designated init would force us to also implement
    // NSWindow's required `init?(coder:)`.
    convenience init() {
        self.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isFloatingPanel = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Positions, sizes, shows and hides the dock window, and keeps windows out of its way.
///
/// Sizing strategy: when the pointer is away, the window hugs the bar exactly, so the transparent
/// area never blocks clicks on windows behind it. When the pointer enters, the window grows
/// (upwards and sideways, keeping the bar fixed) to make room for magnified icons and labels.
@MainActor
final class DockWindowController {
    private let model: AppModel
    let panel = DockPanel()
    private let edgeMonitor = EdgeRevealMonitor()
    private var content: DockContentView!
    private var lastProfileId: String?

    private var screen: NSScreen = NSScreen.screens.first ?? NSScreen.main!
    private var isHovering = false
    private var isExpanded = false
    private var isShown = false
    /// True while the dock is temporarily revealed by touching the screen edge in an autohide mode.
    private var isEdgeRevealed = false

    private var collapseWork: DispatchWorkItem?
    private var shrinkWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var scrollMonitor: Any?
    private var swipeAccumulator: CGFloat = 0
    private var swipeFired = false
    private var lastAppliedFrame: CGRect = .zero

    init(model: AppModel) {
        self.model = model
        // Build the views first, then hook up the bar-size callback (it needs `content`).
        var reportSize: (CGSize) -> Void = { _ in }
        let root = DockRootView(
            onHoverChange: { [weak self] hovering in self?.setHovering(hovering) },
            onBarSize: { size in reportSize(size) }
        )
        .environment(model)
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []          // we size the window ourselves
        let content = DockContentView(host: host)
        self.content = content
        panel.contentView = content
        reportSize = { [weak content] size in content?.setBarSize(size) }

        model.dockWindowFrame = { [weak self] in self?.panel.frame ?? .zero }
        model.fullscreen.screenProvider = { [weak self] in self?.screen }

        // Re-layout whenever anything that affects size, position or visibility changes.
        observeChanges({ [weak self] in
            guard let self else { return }
            _ = self.model.activeProfile
            _ = self.model.running.apps
            _ = self.model.fullscreen.isFullscreen
            _ = self.model.showProfileHUD
            _ = self.model.isAccessibilityTrusted
            _ = self.model.focus.isActive
            _ = self.model.focus.modeIdentifier
        }, onChange: { [weak self] in self?.update() })

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !NSScreen.screens.contains(self.screen) { self.screen = NSScreen.screens.first ?? self.screen }
                self.update(force: true)
            }
        }

        setupEdgeMonitor()
        setupSwipe()
        update(force: true)
    }

    private var profile: Profile { model.activeProfile }
    private var behavior: Behavior { profile.behavior }

    // MARK: - Visibility

    private var shouldAutohide: Bool {
        switch behavior.autohide {
        case .never: false
        case .always: true
        case .fullscreenOnly: model.fullscreen.isFullscreen
        }
    }

    func update(force: Bool = false) {
        if behavior.screen == .primary, let primary = NSScreen.screens.first, primary != screen { screen = primary }
        edgeMonitor.edge = rectEdge
        content.position = behavior.position
        // While a Focus is on, its tint replaces the profile's tint (a status cue without a widget).
        let g = model.config.global
        let focusTint = g.focusTint ? model.focus.tint(override: g.focusTintColor) : nil
        content.configure(appearance: profile.appearance, tint: focusTint ?? profile.effectiveTint,
                          strongTint: focusTint != nil)
        updateReservation()

        let wantsShown = !shouldAutohide || isEdgeRevealed || isHovering || model.showProfileHUD
        if model.showProfileHUD { setExpanded(true) }
        else if !isHovering && isExpanded { scheduleCollapse() }

        if wantsShown {
            if !isShown { reveal() } else { applyFrame(animated: !force) }
        } else if isShown {
            hide()
        }

        // Profile switched: move the glass to the new dock's size right away (after the window
        // frame above is updated, so the slab is centred correctly).
        if profile.id != lastProfileId {
            let isFirst = lastProfileId == nil
            lastProfileId = profile.id
            if !isFirst { content.animateToBarSize(computedBarSize(), duration: 0.42) }
        }
    }

    /// The bar's unmagnified size for the current profile, from the same maths SwiftUI's layout uses.
    private func computedBarSize() -> CGSize {
        let tiles = DockLayout.tiles(for: profile, running: model.running)
        let base = DockLayout.baseSize(tiles: tiles, profile.appearance)
        return behavior.position == .bottom
            ? CGSize(width: base.length, height: base.thickness)
            : CGSize(width: base.thickness, height: base.length)
    }

    private func reveal() {
        isShown = true
        let target = targetFrame()
        panel.setFrame(offscreen(target), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)   // fast out, soft landing
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        lastAppliedFrame = target
    }

    private func hide() {
        isShown = false
        isEdgeRevealed = false
        let target = offscreen(panel.frame)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown else { return }
                self.panel.orderOut(nil)
            }
        })
    }

    /// The same frame pushed past the screen edge (used for slide-in/out).
    private func offscreen(_ f: CGRect) -> CGRect {
        switch behavior.position {
        case .bottom: f.offsetBy(dx: 0, dy: -f.height)
        case .left: f.offsetBy(dx: -f.width, dy: 0)
        case .right: f.offsetBy(dx: f.width, dy: 0)
        }
    }

    // MARK: - Hover & expansion

    private func setHovering(_ hovering: Bool) {
        isHovering = hovering
        if hovering {
            collapseWork?.cancel()
            hideWork?.cancel()
            setExpanded(true)
        } else {
            scheduleCollapse()
            if isEdgeRevealed { scheduleHide() }
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        applyFrame(animated: false)
    }

    private func scheduleCollapse() {
        collapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isHovering, !self.model.showProfileHUD else { return }
                self.setExpanded(false)
            }
        }
        collapseWork = work
        // Wait for the de-magnify animation to finish before shrinking the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isHovering else { return }
                self.isEdgeRevealed = false
                self.update()
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: - Geometry

    private var rectEdge: NSRectEdge {
        switch behavior.position { case .bottom: .minY; case .left: .minX; case .right: .maxX }
    }

    private func targetFrame() -> CGRect {
        let a = profile.appearance
        let tiles = DockLayout.tiles(for: profile, running: model.running)
        let base = DockLayout.baseSize(tiles: tiles, a)
        let extraLength = isExpanded ? DockLayout.maxMagnifiedExtra(tiles: tiles, a) + 160 : 0
        let extraThickness = isExpanded ? DockMetrics.headroom(a) : 0
        let s = screen.frame
        let maxLength = behavior.position == .bottom ? s.width : s.height
        let length = min(maxLength, base.length + extraLength + 4)
        let thickness = base.thickness + DockMetrics.margin + extraThickness + 2

        switch behavior.position {
        case .bottom: return CGRect(x: s.midX - length / 2, y: s.minY, width: length, height: thickness)
        case .left: return CGRect(x: s.minX, y: s.midY - length / 2, width: thickness, height: length)
        case .right: return CGRect(x: s.maxX - thickness, y: s.midY - length / 2, width: thickness, height: length)
        }
    }

    /// Grows immediately, but delays shrinking so the bar's own resize animation isn't clipped.
    private func applyFrame(animated: Bool) {
        guard isShown else { return }
        let target = targetFrame()
        guard target != lastAppliedFrame else { return }
        let shrinking = target.width < lastAppliedFrame.width || target.height < lastAppliedFrame.height
        shrinkWork?.cancel()
        if shrinking && animated && !isExpanded {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.panel.setFrame(self.targetFrame(), display: true)
                    self.lastAppliedFrame = self.panel.frame
                }
            }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        } else {
            panel.setFrame(target, display: true)
            lastAppliedFrame = target
        }
    }

    /// Tells the window-avoidance manager how much of the screen edge to keep clear.
    private func updateReservation() {
        let avoid = model.avoidance
        avoid.excludedBundleIds = Set(model.config.global.avoidanceExcludedBundleIds)
        let enabled = behavior.pushWindows && behavior.autohide != .always && model.isAccessibilityTrusted
        if avoid.isEnabled != enabled { avoid.isEnabled = enabled }
        guard enabled else { avoid.setReservation(nil); return }
        let a = profile.appearance
        let thickness = DockMetrics.thickness(a) + DockMetrics.margin * 2
        avoid.setReservation(.init(edge: rectEdge, thickness: thickness, screenFrame: screen.frame))
    }

    // MARK: - Edge reveal & screen following

    private func setupEdgeMonitor() {
        edgeMonitor.onEdgeDwell = { [weak self] edgeScreen in
            guard let self else { return }
            if self.behavior.screen == .pointer && edgeScreen != self.screen {
                // Move the dock to the screen the pointer is pushing against.
                self.screen = edgeScreen
                if self.isShown { self.isShown = false; self.panel.orderOut(nil) }
                self.update(force: true)
                return
            }
            guard edgeScreen == self.screen, self.shouldAutohide, !self.isEdgeRevealed else { return }
            self.isEdgeRevealed = true
            self.update()
        }
        edgeMonitor.onMove = { [weak self] p in
            guard let self, self.isEdgeRevealed, !self.isHovering else { return }
            if !self.panel.frame.insetBy(dx: -24, dy: -24).contains(p) { self.scheduleHide() }
        }
        edgeMonitor.start()
    }

    // MARK: - Scrolling: swipe along the dock = switch profile; scroll across an app = windows / hide

    private var appScrollAccumulator: CGFloat = 0
    private var appScrollFired = false
    private var lastWheelAction = Date.distantPast

    private func setupSwipe() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.handleScroll(event) }
            return event
        }
    }

    private func handleScroll(_ event: NSEvent) {
        guard event.window === panel else { return }
        // Ignore the momentum that follows a trackpad gesture, so one flick = one action.
        guard event.momentumPhase.isEmpty else { return }
        let isTrackpad = !event.phase.isEmpty
        if event.phase == .began {
            swipeAccumulator = 0; swipeFired = false
            appScrollAccumulator = 0; appScrollFired = false
        }
        if isTrackpad && !(event.phase == .began || event.phase == .changed) { return }

        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let alongDock = behavior.position == .bottom ? dx : dy
        let across = behavior.position == .bottom ? dy : dx

        if abs(alongDock) > abs(across) {
            // Two-finger swipe along the dock switches profiles (trackpads only).
            guard isTrackpad, model.config.global.swipeToSwitch else { return }
            swipeAccumulator += alongDock
            if !swipeFired && abs(swipeAccumulator) > 45 {
                swipeFired = true
                model.switchProfile(by: swipeAccumulator < 0 ? 1 : -1)
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
            return
        }

        // Scroll across the dock while over an app: "up" shows all its windows, "down" hides it.
        guard model.config.global.scrollAppActions, let bundleId = model.hoveredBundleId else { return }
        // Normalise to the direction the fingers (or wheel) moved, whatever the "natural scrolling" setting.
        let towardsUp = event.isDirectionInvertedFromDevice ? -across : across
        if isTrackpad {
            appScrollAccumulator += towardsUp
            guard !appScrollFired, abs(appScrollAccumulator) > 18 else { return }
            appScrollFired = true
            performScrollAction(up: appScrollAccumulator > 0, bundleId: bundleId)
        } else {
            // Mouse wheels have no gesture phases: act on the first notch, then ignore the rest of the spin.
            guard Date().timeIntervalSince(lastWheelAction) > 0.5, abs(towardsUp) > 0.5 else { return }
            lastWheelAction = Date()
            performScrollAction(up: towardsUp > 0, bundleId: bundleId)
        }
    }

    private func performScrollAction(up: Bool, bundleId: String) {
        guard model.running.isRunning(bundleId) else { return }
        if up { DockActions.showAllWindows(bundleId: bundleId) } else { DockActions.hide(bundleId: bundleId) }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
