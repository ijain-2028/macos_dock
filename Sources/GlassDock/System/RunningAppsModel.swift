import AppKit
import Observation

/// Live list of running GUI apps (the ones that would appear in the Dock).
@MainActor
@Observable
final class RunningAppsModel {
    struct RunningApp: Identifiable, Equatable {
        var id: pid_t
        var bundleId: String?
        var name: String
        var url: URL?
        var isActive: Bool
        var isHidden: Bool
    }

    private(set) var apps: [RunningApp] = []
    /// Bundle ids the user just clicked that haven't finished launching (drives the bounce).
    private(set) var launching: Set<String> = []
    /// Bundle ids that are running (fast lookup for indicator dots).
    private(set) var runningBundleIds: Set<String> = []

    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var kvo: NSKeyValueObservation?

    func start() {
        refresh()
        // KVO on runningApplications covers launches and quits. Notifications cover activation and hiding.
        kvo = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        let nc = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
        ]
        for name in names {
            tokens.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if name == NSWorkspace.didLaunchApplicationNotification,
                       let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                       let bid = app.bundleIdentifier {
                        self?.launching.remove(bid)
                    }
                    self?.refresh()
                }
            })
        }
    }

    func refresh() {
        let new = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .map {
                RunningApp(id: $0.processIdentifier, bundleId: $0.bundleIdentifier,
                           name: $0.localizedName ?? $0.bundleIdentifier ?? "App",
                           url: $0.bundleURL, isActive: $0.isActive, isHidden: $0.isHidden)
            }
        if new != apps {
            apps = new
            runningBundleIds = Set(new.compactMap(\.bundleId))
        }
    }

    func isRunning(_ bundleId: String) -> Bool { runningBundleIds.contains(bundleId) }
    func app(for bundleId: String) -> RunningApp? { apps.first { $0.bundleId == bundleId } }

    func markLaunching(_ bundleId: String) {
        guard !isRunning(bundleId) else { return }
        launching.insert(bundleId)
        // Safety net in case we never see the launch notification (e.g. the app failed to open).
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.launching.remove(bundleId) }
    }
}
