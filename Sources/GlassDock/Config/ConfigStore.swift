import AppKit
import DockCore
import Observation

/// Owns the config: loads it, saves it on every change (debounced), backs it up, and hot-reloads
/// it when the file is edited outside the app (by you in a text editor, or by an agent with file access).
///
/// File: ~/Library/Application Support/GlassDock/config.json
@MainActor
@Observable
final class ConfigStore {
    var config: DockConfig {
        didSet { if !isApplyingExternalChange { scheduleSave() } }
    }
    private(set) var lastError: String?

    @ObservationIgnored let directoryURL: URL
    @ObservationIgnored let fileURL: URL
    @ObservationIgnored let backupsURL: URL
    @ObservationIgnored private var isApplyingExternalChange = false
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private var lastWrittenData: Data?
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var reloadWork: DispatchWorkItem?

    /// True when there was no config file yet (first launch), so onboarding should run.
    @ObservationIgnored private(set) var isFirstLaunch = false

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directoryURL = support.appendingPathComponent("GlassDock", isDirectory: true)
        fileURL = directoryURL.appendingPathComponent("config.json")
        backupsURL = directoryURL.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: backupsURL, withIntermediateDirectories: true)

        // Work out the initial values in locals first: Swift doesn't allow touching `self`'s
        // properties (other than assigning them) until every stored property has a value.
        var initial: DockConfig
        var error: String?
        var written: Data?
        var firstLaunch = false
        if let data = try? Data(contentsOf: fileURL) {
            do {
                initial = try ConfigCodec.decode(data).normalized()
                written = data
            } catch let decodeError {
                // Don't destroy a config we can't read: keep a copy and start from defaults.
                let broken = directoryURL.appendingPathComponent("config.broken-\(Self.stamp()).json")
                try? FileManager.default.copyItem(at: fileURL, to: broken)
                error = "Your config couldn't be read (\(ConfigCodec.describe(decodeError))). A copy was saved as \(broken.lastPathComponent)."
                initial = Self.makeFirstRunConfig()
            }
        } else {
            firstLaunch = true
            initial = Self.makeFirstRunConfig()
        }
        config = initial
        lastError = error
        lastWrittenData = written
        isFirstLaunch = firstLaunch
        saveNow()
        startWatching()
    }

    static func makeFirstRunConfig() -> DockConfig {
        let imported = SystemDockImporter.pinnedBundleIds().filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
        return DockConfig.makeDefault(pinnedBundleIds: imported.isEmpty ? DockConfig.fallbackApps : imported)
    }

    // MARK: - Mutation helpers

    /// Edit the profile currently on screen: `store.updateActiveProfile { $0.items.append(...) }`.
    func updateActiveProfile(_ change: (inout Profile) -> Void) {
        guard let i = config.activeProfileIndex else { return }
        change(&config.profiles[i])
    }

    func updateProfile(id: String, _ change: (inout Profile) -> Void) {
        guard let i = config.profiles.firstIndex(where: { $0.id == id }) else { return }
        change(&config.profiles[i])
    }

    /// Replace the whole config (imports, reset). Always backs up first.
    func replace(with new: DockConfig) {
        backup(reason: "before-import")
        config = new.normalized()
    }

    // MARK: - Saving

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.saveNow() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        do {
            let data = try ConfigCodec.encode(config)
            guard data != lastWrittenData else { return }
            try data.write(to: fileURL, options: .atomic)
            lastWrittenData = data
            lastError = nil
        } catch {
            lastError = "Couldn't save config: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func backup(reason: String) -> URL? {
        let url = backupsURL.appendingPathComponent("config-\(Self.stamp())-\(reason).json")
        guard let data = try? ConfigCodec.encode(config), (try? data.write(to: url)) != nil else { return nil }
        pruneBackups(keep: 30)
        return url
    }

    private func pruneBackups(keep: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: backupsURL, includingPropertiesForKeys: [.creationDateKey]) else { return }
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return a > b
        }
        for old in sorted.dropFirst(keep) { try? fm.removeItem(at: old) }
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    // MARK: - Hot reload

    /// Watches the *directory*: editors and `Data.write(options: .atomic)` replace the file
    /// (write a temp file, then rename), which would orphan a watcher on the file itself.
    private func startWatching() {
        let fd = open(directoryURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.reloadFromDisk() } }
        reloadWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func reloadFromDisk() {
        guard let data = try? Data(contentsOf: fileURL), data != lastWrittenData else { return }
        do {
            let new = try ConfigCodec.decode(data).normalized()
            lastWrittenData = data
            isApplyingExternalChange = true
            config = new
            isApplyingExternalChange = false
            lastError = nil
        } catch {
            lastError = "config.json was edited but is invalid: \(ConfigCodec.describe(error)). Keeping the previous config."
        }
    }
}
