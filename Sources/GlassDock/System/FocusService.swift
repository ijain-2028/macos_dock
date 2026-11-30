import AppKit
import Observation
import SwiftUI

/// Whether a Focus (Do Not Disturb, Work, Sleep, …) is on, so the dock's glass can tint itself.
///
/// macOS has no public API for this. Apple's `INFocusStatusCenter` needs a Communication
/// Notifications entitlement that an ad-hoc-signed app can't have. Instead, like community tools
/// (getfocus, focus-cli, the JXA "current Focus" scripts), we read the Focus database:
///
///   ~/Library/DoNotDisturb/DB/Assertions.json
///   { "data": [ { "storeAssertionRecords": [ { "assertionDetails": {
///       "assertionDetailsModeIdentifier": "com.apple.focus.work", … } } ] } ] }
///
/// The record list is empty when no Focus is on. Reading the file may require Full Disk Access on
/// some setups. `canRead` reports that so Settings can say so.
///
/// Limitation: Focuses turned on by a schedule or automation don't always write an assertion, so
/// they may not be detected.
@MainActor
@Observable
final class FocusService {
    private(set) var isActive = false
    /// e.g. "com.apple.donotdisturb.mode.default", "com.apple.focus.work"
    private(set) var modeIdentifier: String?
    private(set) var canRead = true

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private let queue = DispatchQueue(label: "glassdock.focus")

    static let dbDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/DoNotDisturb/DB", isDirectory: true)
    static let assertionsURL = dbDirectory.appendingPathComponent("Assertions.json")

    func start() {
        refresh()
        // Watch the folder for instant updates; poll as a safety net (the file is rewritten atomically).
        let fd = open(Self.dbDirectory.path, O_EVTONLY)
        if fd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
            src.setCancelHandler { close(fd) }
            src.resume()
            watcher = src
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 1
    }

    func refresh() {
        let url = Self.assertionsURL
        queue.async { [weak self] in
            let result = Self.read(url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.canRead != result.readable { self.canRead = result.readable }
                    if self.isActive != (result.mode != nil) || self.modeIdentifier != result.mode {
                        withAnimation(.easeInOut(duration: 0.6)) {
                            self.isActive = result.mode != nil
                            self.modeIdentifier = result.mode
                        }
                    }
                }
            }
        }
    }

    nonisolated private static func read(_ url: URL) -> (readable: Bool, mode: String?) {
        guard let data = try? Data(contentsOf: url) else {
            // A missing file just means Focus was never used; an unreadable one means no permission.
            let exists = FileManager.default.fileExists(atPath: url.path)
            return (!exists, nil)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = obj["data"] as? [[String: Any]] else { return (true, nil) }
        for entry in entries {
            guard let records = entry["storeAssertionRecords"] as? [[String: Any]], let record = records.last else { continue }
            let details = record["assertionDetails"] as? [String: Any]
            return (true, details?["assertionDetailsModeIdentifier"] as? String ?? "com.apple.donotdisturb.mode.default")
        }
        return (true, nil)
    }

    /// The tint for the active Focus, roughly matching the colours macOS uses for each Focus.
    func tint(override hex: String?) -> Color? {
        guard isActive else { return nil }
        if let custom = Color(hex: hex) { return custom }
        let id = modeIdentifier ?? ""
        let hexColor: String = switch true {
        case id.contains("sleep"): "#30B0C7"        // teal
        case id.contains("work"): "#64D2FF"         // light blue
        case id.contains("personal"): "#BF5AF2"     // purple
        case id.contains("driving"): "#FF9F0A"      // orange
        case id.contains("fitness"): "#30D158"      // green
        case id.contains("gaming"): "#0A84FF"       // blue
        case id.contains("mindfulness"): "#66D4CF"  // mint
        case id.contains("reading"): "#FF9F0A"      // orange
        default: "#5E5CE6"                          // Do Not Disturb indigo
        }
        return Color(hex: hexColor)
    }

    /// A short human name for Settings ("Work", "Do Not Disturb", …).
    var modeName: String {
        guard let id = modeIdentifier else { return "Off" }
        if id.hasSuffix("mode.default") { return "Do Not Disturb" }
        return id.split(separator: ".").last.map { $0.replacingOccurrences(of: "-mode", with: "").capitalized } ?? "On"
    }
}
