import AppKit
import DockCore
import Observation

/// Everything that happens when you click or drop onto a dock tile.
@MainActor
enum DockActions {
    /// Launches the app, or brings it forward if it's running.
    /// `openApplication` also sends the "reopen" event, so an app with no windows opens a new
    /// one, exactly like clicking it in the system Dock.
    static func open(bundleId: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { NSSound.beep(); return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    static func activate(_ app: RunningAppsModel.RunningApp) {
        if let url = app.url {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config)
        } else {
            NSRunningApplication(processIdentifier: app.id)?.activate()
        }
    }

    static func open(files: [URL], withBundleId bundleId: String) {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return }
        NSWorkspace.shared.open(files, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    static func quit(bundleId: String, force: Bool = false) {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleId) {
            _ = force ? app.forceTerminate() : app.terminate()
        }
    }

    /// Brings the app forward and shows all its windows (App Exposé), like Mission Control's
    /// "Application windows". Uses the Dock's private CoreDock notification, falling back to
    /// launching Mission Control with its App Exposé argument.
    static func showAllWindows(bundleId: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first else { return }
        if app.isHidden { app.unhide() }
        app.activate()
        // Exposé acts on the *frontmost* app, so wait for the activation to land.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if let send = CoreDock.sendNotification {
                send("com.apple.expose.front.awake" as CFString, 0)
            } else {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
                p.arguments = ["2"]   // 2 = application windows
                try? p.run()
            }
        }
    }

    static func hide(bundleId: String) {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).forEach { $0.hide() }
    }

    static func revealApp(bundleId: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func reveal(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func open(path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    static func open(link: LinkItem) {
        guard let url = URL(string: link.url) else { NSSound.beep(); return }
        NSWorkspace.shared.open(url)
    }

    static var trashURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash") }

    static func openTrash() {
        // Finder handles the Trash location itself (including per-volume trashes).
        runAppleScript("tell application \"Finder\" to open trash\ntell application \"Finder\" to activate")
    }

    static func emptyTrash() {
        runAppleScript("tell application \"Finder\" to empty trash")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { AppModel.shared?.trash.refresh() }
    }

    static func moveToTrash(_ urls: [URL]) {
        for url in urls { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        NSSound(named: "Funk")?.play()
        AppModel.shared?.trash.refresh()
    }

    /// Moves files into a folder (copies when ⌥ is held, like Finder).
    static func drop(_ urls: [URL], intoFolder folder: String) {
        let copy = NSEvent.modifierFlags.contains(.option)
        let fm = FileManager.default
        for url in urls {
            let dest = URL(fileURLWithPath: folder).appendingPathComponent(url.lastPathComponent)
            if copy { try? fm.copyItem(at: url, to: dest) } else { try? fm.moveItem(at: url, to: dest) }
        }
    }

    static func openActivityMonitor() { open(bundleId: "com.apple.ActivityMonitor") }

    static func openBatterySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    static func openCalendar() { open(bundleId: "com.apple.iCal") }

    private static func runAppleScript(_ source: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
        }
    }
}

/// Whether the Trash has anything in it, so the tile can show the empty or full Trash icon.
///
/// `~/.Trash` is privacy-protected: reading it may be denied (it needs Full Disk Access). When it
/// is, we ask Finder instead (Automation permission, prompted once), off the main thread.
@MainActor
@Observable
final class TrashState {
    private(set) var isFull = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let queue = DispatchQueue(label: "glassdock.trash")

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 1
    }

    func refresh() {
        let path = DockActions.trashURL.path   // read on the main actor, use on the background queue
        queue.async { [weak self] in
            let full: Bool
            if let items = try? FileManager.default.contentsOfDirectory(atPath: path) {
                full = items.contains { $0 != ".DS_Store" && $0 != ".localized" }
            } else {
                var error: NSDictionary?
                let count = NSAppleScript(source: "tell application \"Finder\" to count items of trash")?
                    .executeAndReturnError(&error).int32Value ?? 0
                full = error == nil && count > 0
            }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { if self?.isFull != full { self?.isFull = full } }
            }
        }
    }
}

/// Private Dock SPI, looked up at runtime so a missing symbol can't crash the app.
enum CoreDock {
    typealias SendNotification = @convention(c) (CFString, Int32) -> Void

    static let sendNotification: SendNotification? = {
        let path = "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"
        guard let handle = dlopen(path, RTLD_LAZY), let symbol = dlsym(handle, "CoreDockSendNotification") else { return nil }
        return unsafeBitCast(symbol, to: SendNotification.self)
    }()
}
