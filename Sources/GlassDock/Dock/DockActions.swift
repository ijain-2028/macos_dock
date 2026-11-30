import AppKit
import DockCore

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
    }

    static func moveToTrash(_ urls: [URL]) {
        for url in urls { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        NSSound(named: "Funk")?.play()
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
