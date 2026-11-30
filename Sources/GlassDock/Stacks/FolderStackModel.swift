import AppKit
import DockCore
import Observation
import QuickLookThumbnailing

/// Live contents of one folder (e.g. ~/Downloads), kept up to date with a file-system watcher.
@MainActor
@Observable
final class FolderStackModel {
    struct Entry: Identifiable, Equatable {
        var id: URL { url }
        let url: URL
        let name: String
        let dateAdded: Date
        let dateModified: Date
        let kind: String
        let isDirectory: Bool
        var icon: NSImage
        var thumbnail: NSImage?

        static func == (a: Entry, b: Entry) -> Bool {
            a.url == b.url && a.dateModified == b.dateModified && (a.thumbnail === b.thumbnail)
        }
    }

    let path: String
    private(set) var entries: [Entry] = []
    var sort: FolderSort = .dateAdded { didSet { if oldValue != sort { reload() } } }
    var maxItems: Int = 40 { didSet { if oldValue != maxItems { reload() } } }

    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var reloadWork: DispatchWorkItem?
    @ObservationIgnored private var generation = 0

    init(path: String) {
        self.path = path
        reload()
        watch()
    }

    // MARK: - Loading

    func reload() {
        generation += 1
        let gen = generation, path = path, sort = sort, maxItems = maxItems
        // Directory listing happens off the main thread so a huge Downloads folder never stutters the dock.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let raw = FolderStackModel.list(path: path, sort: sort, limit: maxItems)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, gen == self.generation else { return }
                    let old = Dictionary(self.entries.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
                    self.entries = raw.map { r in
                        var e = Entry(url: r.url, name: r.name, dateAdded: r.added, dateModified: r.modified, kind: r.kind,
                                      isDirectory: r.isDir, icon: NSWorkspace.shared.icon(forFile: r.url.path), thumbnail: nil)
                        if let prev = old[r.url], prev.dateModified == r.modified { e.thumbnail = prev.thumbnail }
                        return e
                    }
                    self.generateThumbnails()
                }
            }
        }
    }

    private struct RawEntry: Sendable { let url: URL; let name: String; let added: Date; let modified: Date; let kind: String; let isDir: Bool }

    nonisolated private static func list(path: String, sort: FolderSort, limit: Int) -> [RawEntry] {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey, .localizedTypeDescriptionKey,
                                      .isDirectoryKey, .isPackageKey, .localizedNameKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }

        var entries: [RawEntry] = urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            // Skip in-progress downloads.
            if ["download", "crdownload", "part"].contains(url.pathExtension) { return nil }
            let isFolder = (v.isDirectory ?? false) && !(v.isPackage ?? false)
            return RawEntry(url: url, name: v.localizedName ?? url.lastPathComponent,
                            added: v.addedToDirectoryDate ?? v.contentModificationDate ?? .distantPast,
                            modified: v.contentModificationDate ?? .distantPast,
                            kind: v.localizedTypeDescription ?? "", isDir: isFolder)
        }
        switch sort {
        case .dateAdded: entries.sort { $0.added > $1.added }
        case .dateModified: entries.sort { $0.modified > $1.modified }
        case .name: entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .kind: entries.sort { ($0.kind, $0.name) < ($1.kind, $1.name) }
        }
        return Array(entries.prefix(limit))
    }

    /// Real previews (images, PDFs, videos) via QuickLook. Falls back to the file icon.
    private func generateThumbnails() {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        for entry in entries.prefix(24) where entry.thumbnail == nil && !entry.isDirectory {
            let request = QLThumbnailGenerator.Request(fileAt: entry.url, size: CGSize(width: 128, height: 128),
                                                       scale: scale, representationTypes: .thumbnail)
            let url = entry.url
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
                guard let image = rep?.nsImage else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let i = self.entries.firstIndex(where: { $0.url == url }) else { return }
                        self.entries[i].thumbnail = image
                    }
                }
            }
        }
    }

    // MARK: - Watching

    private func watch() {
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                // Downloads write many events in a burst; coalesce them.
                self?.reloadWork?.cancel()
                let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.reload() } }
                self?.reloadWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    deinit { source?.cancel() }
}

/// Shares one FolderStackModel per folder path (the dock tile and the popup use the same instance).
@MainActor
final class FolderStackRegistry {
    private var models: [String: FolderStackModel] = [:]

    func model(for folder: FolderItem) -> FolderStackModel {
        let path = folder.expandedPath
        let model = models[path] ?? {
            let m = FolderStackModel(path: path)
            models[path] = m
            return m
        }()
        if model.sort != folder.sort { model.sort = folder.sort }
        if model.maxItems != folder.maxItems { model.maxItems = folder.maxItems }
        return model
    }
}
