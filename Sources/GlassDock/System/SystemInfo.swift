import AppKit
import DockCore
import ServiceManagement

/// Launch at login via the modern ServiceManagement API (macOS 13+). No helper app needed.
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("GlassDock: launch at login change failed: \(error)")
        }
    }
}

/// Finds installed apps (for the Agent Kit, validation and the "Add App" picker).
enum InstalledApps {
    static func scan() -> [InstalledApp] {
        let fm = FileManager.default
        let roots = [
            "/Applications", "/Applications/Utilities", "/System/Applications",
            "/System/Applications/Utilities", NSHomeDirectory() + "/Applications",
        ]
        var seen = Set<String>()
        var result: [InstalledApp] = []
        for root in roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in names where name.hasSuffix(".app") {
                let url = URL(fileURLWithPath: root).appendingPathComponent(name)
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !seen.contains(id) else { continue }
                seen.insert(id)
                let display = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                result.append(InstalledApp(name: display, bundleId: id))
            }
        }
        // Finder lives in /System/Library/CoreServices.
        if !seen.contains("com.apple.finder") { result.append(InstalledApp(name: "Finder", bundleId: "com.apple.finder")) }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

/// Reads the user's current system Dock layout so the first GlassDock profile matches it.
enum SystemDockImporter {
    static func pinnedBundleIds() -> [String] {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        guard let apps = CFPreferencesCopyAppValue("persistent-apps" as CFString, "com.apple.dock" as CFString) as? [[String: Any]] else {
            return []
        }
        return apps.compactMap { entry in
            (entry["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
        }
    }
}

/// Validation hooks backed by the real machine.
extension ValidationEnvironment {
    static let live = ValidationEnvironment(
        appExists: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
        pathExists: { FileManager.default.fileExists(atPath: $0) },
        symbolExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
    )
}
