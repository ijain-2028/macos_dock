import AppKit
import Observation

/// Hides and restores the *system* Dock.
///
/// macOS has no API to disable the Dock, so every replacement uses the same trick:
/// turn on autohide and set the autohide delay to something enormous (1000 s). The system Dock
/// still exists (which is useful: we read notification badges from it) but never appears.
///
/// We save the user's original values before touching anything and put them back on quit.
/// The saved values double as a crash marker: if they're still there at launch, the last run
/// didn't exit cleanly.
///
/// After writing, we read the values back to *verify* that the Dock really is hidden, and
/// publish any failure in `lastError` (shown in Settings › General).
@MainActor
@Observable
final class SystemDockController {
    @ObservationIgnored private let savedKey = "SavedSystemDockPreferences"
    @ObservationIgnored private let keys = ["autohide", "autohide-delay"]
    private static let domain = "com.apple.dock"

    /// Human-readable description of the last failure, or nil.
    private(set) var lastError: String?
    /// Whether the system Dock's preferences currently say "hidden" (re-read on every apply).
    private(set) var isSystemDockHidden = false

    var isHiddenByUs: Bool { UserDefaults.standard.dictionary(forKey: savedKey) != nil }

    /// The screen edge the system Dock lives on ("orientation" in its preferences).
    var edge: NSRectEdge {
        switch Self.read("orientation") as? String {
        case "left": .minX
        case "right": .maxX
        default: .minY
        }
    }

    init() { isSystemDockHidden = Self.readIsHidden() }

    /// Makes the system Dock state match the config. Safe to call repeatedly.
    func apply(hide: Bool) {
        if hide { hideSystemDock() } else if isHiddenByUs { restoreSystemDock() }
        isSystemDockHidden = Self.readIsHidden()
    }

    func hideSystemDock() {
        if !isHiddenByUs {
            // Snapshot the current values. Missing keys are stored as a marker so we delete them on restore.
            var snapshot: [String: Any] = [:]
            for key in keys {
                snapshot[key] = Self.read(key) ?? "__missing__"
            }
            UserDefaults.standard.set(snapshot, forKey: savedKey)
        }
        if Self.readIsHidden() { lastError = nil; return }

        var failures: [String] = []
        if let e = defaults(["write", Self.domain, "autohide", "-bool", "true"]) { failures.append(e) }
        if let e = defaults(["write", Self.domain, "autohide-delay", "-float", "1000"]) { failures.append(e) }
        restartDock()

        // Verify. cfprefsd can take a moment to publish the new values, so check again shortly after.
        verify(failures: failures)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.verify(failures: []) }
    }

    func restoreSystemDock() {
        guard let snapshot = UserDefaults.standard.dictionary(forKey: savedKey) else { return }
        for key in keys {
            switch snapshot[key] {
            case let n as NSNumber where key == "autohide":
                _ = defaults(["write", Self.domain, key, "-bool", n.boolValue ? "true" : "false"])
            case let n as NSNumber:
                _ = defaults(["write", Self.domain, key, "-float", "\(n.doubleValue)"])
            default:
                _ = defaults(["delete", Self.domain, key])
            }
        }
        UserDefaults.standard.removeObject(forKey: savedKey)
        restartDock()
        isSystemDockHidden = Self.readIsHidden()
        lastError = nil
    }

    // MARK: - Helpers

    private func verify(failures: [String]) {
        isSystemDockHidden = Self.readIsHidden()
        if isSystemDockHidden {
            lastError = nil
        } else {
            let detail = failures.isEmpty ? "the Dock preferences didn't change" : failures.joined(separator: "; ")
            lastError = "Couldn't hide the macOS Dock (\(detail)). Try: defaults write com.apple.dock autohide-delay -float 1000; killall Dock"
            NSLog("GlassDock: %@", lastError ?? "")
        }
    }

    private static func read(_ key: String) -> Any? {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }

    private static func readIsHidden() -> Bool {
        let autohide = (read("autohide") as? NSNumber)?.boolValue ?? false
        let delay = (read("autohide-delay") as? NSNumber)?.doubleValue ?? 0
        return autohide && delay >= 999
    }

    /// We shell out to `defaults` (the same tool you'd use in Terminal) because it's the most
    /// reliable way to write another app's preferences and have cfprefsd pick them up.
    /// Returns an error description, or nil on success.
    private func defaults(_ args: [String]) -> String? {
        let (status, err) = run("/usr/bin/defaults", args)
        if status == 0 { return nil }
        let message = "defaults \(args.joined(separator: " ")) failed (\(status)): \(err)"
        NSLog("GlassDock: %@", message)
        return message
    }

    private func restartDock() {
        _ = run("/usr/bin/killall", ["Dock"])
    }

    private func run(_ path: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let errPipe = Pipe()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = errPipe
        do {
            try p.run()
            p.waitUntilExit()
            let err = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return (p.terminationStatus, err.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
