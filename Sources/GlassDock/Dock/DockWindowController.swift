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
    private var lastFullscreen: Bool?
    private var watchdog: Timer?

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

        // Safety net: once a second, re-derive hover/reveal state from the real pointer position.
        // SwiftUI hover callbacks can be missed (e.g. the window moved or was ordered out under the
        // pointer), which used to leave the dock stuck shown or stuck hidden.
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncWithPointer() }
        }
        watchdog?.tolerance = 0.3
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
        refreshScreen()

        // Entering or leaving full screen starts from a clean slate: no leftover edge reveal or
        // stale hover from the previous Space.
        let fullscreen = model.fullscreen.isFullscreen
        if lastFullscreen != fullscreen {
            lastFullscreen = fullscreen
            isEdgeRevealed = false
            hideWork?.cancel()
            isHovering = pointerIsOverDock(margin: 4)
        }

        edgeMonitor.edge = rectEdge
        content.position = behavior.position
        content.configure(appearance: profile.appearance, tint: profile.effectiveTint)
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
        isHovering = false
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

    // MARK: - Pointer truth

    /// Keeps `screen` pointing at a live NSScreen (objects are replaced after sleep/display changes).
    private func refreshScreen() {
        if behavior.screen == .primary, let primary = NSScreen.screens.first {
            if primary !== screen { screen = primary }
        } else if let live = NSScreen.screens.first(where: { $0.displayID == screen.displayID }) {
            if live !== screen { screen = live }
        } else if let first = NSScreen.screens.first {
            screen = first
        }
    }

    private func pointerIsOverDock(margin: CGFloat) -> Bool {
        isShown && panel.frame.insetBy(dx: -margin, dy: -margin).contains(NSEvent.mouseLocation)
    }

    /// Re-derives hover/reveal from where the pointer really is.
    private func syncWithPointer() {
        if isHovering && !pointerIsOverDock(margin: 4) {
            setHovering(false)            // a missed "hover ended": collapse and, if edge-revealed, hide
        }
        if isEdgeRevealed && !isHovering && !pointerIsOverDock(margin: 24) {
            scheduleHide()
        }
        if !isShown && isEdgeRevealed { isEdgeRevealed = false }   // revealed flag without a visible dock
    }

    // MARK: - Edge reveal & screen following

    private func setupEdgeMonitor() {
        edgeMonitor.onEdgeDwell = { [weak self] edgeScreen in
            guard let self else { return }
            if self.behavior.screen == .pointer && edgeScreen.displayID != self.screen.displayID {
                // Move the dock to the screen the pointer is pushing against.
                self.screen = edgeScreen
                if self.isShown { self.isShown = false; self.panel.orderOut(nil) }
                self.update(force: true)
                return
            }
            self.refreshScreen()
            // Compare displays by ID: macOS recreates NSScreen objects after sleep or display changes,
            // so comparing the objects themselves can silently stop matching.
            guard edgeScreen.displayID == self.screen.displayID, self.shouldAutohide, !self.isEdgeRevealed else { return }
            self.isEdgeRevealed = true
            self.update()
        }
        edgeMonitor.onMove = { [weak self] p in
            guard let self, self.isEdgeRevealed, !self.isHovering else { return }
            if !self.panel.frame.insetBy(dx: -24, dy: -24).contains(p) { self.scheduleHide() }
        }
        edgeMonitor.start()
    }

    // MARK: - Two-finger swipe along the dock switches profiles

    private func setupSwipe() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.handleScroll(event) }
            return event
        }
    }

    private func handleScroll(_ event: NSEvent) {
        guard event.window === panel, model.config.global.swipeToSwitch else { return }
        // Only real trackpad gestures have phases. Ignore the momentum that follows a swipe.
        guard event.momentumPhase.isEmpty else { return }
        if event.phase == .began { swipeAccumulator = 0; swipeFired = false }
        guard event.phase == .began || event.phase == .changed else { return }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let alongDock = behavior.position == .bottom ? dx : dy
        let across = behavior.position == .bottom ? dy : dx
        guard abs(alongDock) > abs(across) else { return }
        swipeAccumulator += alongDock
        if !swipeFired && abs(swipeAccumulator) > 45 {
            swipeFired = true
            model.switchProfile(by: swipeAccumulator < 0 ? 1 : -1)
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }
}
