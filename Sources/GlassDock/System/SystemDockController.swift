import AppKit

/// Hides and restores the *system* Dock.
///
/// macOS has no API to disable the Dock, so every replacement uses the same trick:
/// turn on autohide and set the autohide delay to something enormous (1000 s). The system Dock
/// still exists (which is useful: we read notification badges from it) but never appears.
///
/// We save the user's original values before touching anything and put them back on quit.
/// The saved values double as a crash marker: if they're still there at launch, the last run
/// didn't exit cleanly.
@MainActor
final class SystemDockController {
    private let savedKey = "SavedSystemDockPreferences"
    private let keys = ["autohide", "autohide-delay"]

    var isHiddenByUs: Bool { UserDefaults.standard.dictionary(forKey: savedKey) != nil }

    /// Call at launch. Makes the system Dock state match the config.
    func apply(hide: Bool) {
        if hide { hideSystemDock() } else if isHiddenByUs { restoreSystemDock() }
    }

    func hideSystemDock() {
        if !isHiddenByUs {
            // Snapshot the current values. Missing keys are stored as NSNull so we can delete them on restore.
            var snapshot: [String: Any] = [:]
            for key in keys {
                snapshot[key] = CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) ?? NSNull()
            }
            UserDefaults.standard.set(snapshot.mapValues { $0 is NSNull ? "__missing__" : $0 }, forKey: savedKey)
        }
        let alreadyHidden = (readBool("autohide") == true) && ((readDouble("autohide-delay") ?? 0) >= 999)
        guard !alreadyHidden else { return }
        defaults(["write", "com.apple.dock", "autohide", "-bool", "true"])
        defaults(["write", "com.apple.dock", "autohide-delay", "-float", "1000"])
        restartDock()
    }

    func restoreSystemDock() {
        guard let snapshot = UserDefaults.standard.dictionary(forKey: savedKey) else { return }
        for key in keys {
            switch snapshot[key] {
            case let b as Bool where key == "autohide":
                defaults(["write", "com.apple.dock", key, "-bool", b ? "true" : "false"])
            case let n as NSNumber where key == "autohide":
                defaults(["write", "com.apple.dock", key, "-bool", n.boolValue ? "true" : "false"])
            case let n as NSNumber:
                defaults(["write", "com.apple.dock", key, "-float", "\(n.doubleValue)"])
            default:
                defaults(["delete", "com.apple.dock", key])
            }
        }
        UserDefaults.standard.removeObject(forKey: savedKey)
        restartDock()
    }

    // MARK: - Helpers

    private func readBool(_ key: String) -> Bool? {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        return (CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? NSNumber)?.boolValue
    }

    private func readDouble(_ key: String) -> Double? {
        (CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? NSNumber)?.doubleValue
    }

    /// We shell out to `defaults` (the same tool you'd use in Terminal) because it's the most
    /// reliable way to write another app's preferences and have cfprefsd pick them up.
    private func defaults(_ args: [String]) {
        run("/usr/bin/defaults", args)
    }

    private func restartDock() {
        run("/usr/bin/killall", ["Dock"])
    }

    @discardableResult
    private func run(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return -1 }
    }
}
