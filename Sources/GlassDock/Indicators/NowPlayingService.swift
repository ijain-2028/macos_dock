import AppKit
import Observation

/// "Now Playing" info for any app (Music, Spotify, browsers, podcasts...).
///
/// Background: the system-wide now-playing data lives in Apple's private MediaRemote framework.
/// Since macOS 15.4, MediaRemote only answers processes with a special Apple entitlement, so
/// third-party apps can't call it directly any more. The community workaround is
/// `mediaremote-adapter` (github.com/ungive/mediaremote-adapter, BSD-3). It loads a small helper
/// framework into `/usr/bin/perl`, which *is* entitled, and streams JSON lines on stdout.
///
/// Strategy:
///  1. If the adapter was bundled (`scripts/bundle.sh --with-nowplaying`), stream from it. This covers every app.
///  2. Otherwise, fall back to AppleScript for Music and Spotify. macOS asks for Automation permission once.
@MainActor
@Observable
final class NowPlayingService {
    struct Track: Equatable {
        var title: String
        var artist: String
        var album: String
        var isPlaying: Bool
        var duration: Double?
        var elapsed: Double?
        /// When `elapsed` was measured, so progress can be extrapolated smoothly.
        var timestamp: Date
        var artwork: NSImage?
        var bundleId: String?

        static func == (a: Track, b: Track) -> Bool {
            a.title == b.title && a.artist == b.artist && a.album == b.album && a.isPlaying == b.isPlaying &&
                a.duration == b.duration && a.elapsed == b.elapsed && a.bundleId == b.bundleId && (a.artwork === b.artwork)
        }

        func progress(at now: Date = Date()) -> Double? {
            guard let duration, duration > 0, let elapsed else { return nil }
            let live = isPlaying ? elapsed + now.timeIntervalSince(timestamp) : elapsed
            return min(1, max(0, live / duration))
        }
    }

    enum Source: String { case none = "None", adapter = "MediaRemote adapter", appleScript = "AppleScript (Music & Spotify)" }

    private(set) var track: Track?
    private(set) var source: Source = .none

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var buffer = Data()
    @ObservationIgnored private var payload: [String: Any] = [:]
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private let scriptQueue = DispatchQueue(label: "glassdock.nowplaying.applescript")
    @ObservationIgnored private var restartDelay: TimeInterval = 1

    // MARK: - Lifecycle

    func start() {
        if let adapter = Self.adapterPaths() {
            source = .adapter
            startAdapter(script: adapter.script, framework: adapter.framework)
        } else {
            source = .appleScript
            pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pollAppleScript() }
            }
            pollAppleScript()
        }
    }

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
        pollTimer?.invalidate()
    }

    // MARK: - Controls

    func togglePlayPause() { send(adapterCommand: 2, script: "playpause") }
    func next() { send(adapterCommand: 4, script: "next track") }
    func previous() { send(adapterCommand: 5, script: "previous track") }

    /// Opens the app that's playing.
    func openSourceApp() {
        guard let bid = track?.bundleId, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    private func send(adapterCommand: Int, script command: String) {
        // Optimistic UI: flip the play state immediately so the button feels instant.
        if adapterCommand == 2, var t = track { t.isPlaying.toggle(); track = t }
        switch source {
        case .adapter:
            guard let paths = Self.adapterPaths() else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            p.arguments = [paths.script, paths.framework, "send", String(adapterCommand)]
            try? p.run()
        case .appleScript:
            guard let app = appleScriptTarget() else { return }
            runAppleScript("tell application \"\(app)\" to \(command)") { _ in }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.pollAppleScript() }
        case .none:
            break
        }
    }

    // MARK: - Adapter (all apps)

    static func adapterPaths() -> (script: String, framework: String)? {
        guard let resources = Bundle.main.resourceURL?.appendingPathComponent("mediaremote-adapter") else { return nil }
        let script = resources.appendingPathComponent("mediaremote-adapter.pl").path
        let framework = resources.appendingPathComponent("MediaRemoteAdapter.framework").path
        let fm = FileManager.default
        return fm.fileExists(atPath: script) && fm.fileExists(atPath: framework) ? (script, framework) : nil
    }

    private func startAdapter(script: String, framework: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script, framework, "stream"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.consume(data) } }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // Restart with exponential backoff if the helper dies.
                    let delay = self.restartDelay
                    self.restartDelay = min(self.restartDelay * 2, 60)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.startAdapter(script: script, framework: framework)
                    }
                }
            }
        }
        do { try p.run(); process = p } catch { source = .none }
    }

    /// The adapter writes one JSON object per line: `{"type":"data","diff":bool,"payload":{...}}`.
    /// With `diff: true` the payload only contains the keys that changed.
    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            restartDelay = 1
            let incoming = obj["payload"] as? [String: Any] ?? obj
            let isDiff = obj["diff"] as? Bool ?? false
            if isDiff { payload.merge(incoming) { _, new in new } } else { payload = incoming }
            applyPayload()
        }
    }

    private func applyPayload() {
        guard let title = payload["title"] as? String, !title.isEmpty else { track = nil; return }
        var artwork = track?.artwork
        if let b64 = payload["artworkData"] as? String {
            artwork = Data(base64Encoded: b64).flatMap { NSImage(data: $0) }
        } else if payload["artworkData"] is NSNull {
            artwork = nil
        }
        let timestamp: Date = {
            if let s = payload["timestamp"] as? String, let d = ISO8601DateFormatter().date(from: s) { return d }
            if let n = payload["timestamp"] as? Double { return Date(timeIntervalSince1970: n > 1e12 ? n / 1e6 : n) }
            return Date()
        }()
        track = Track(
            title: title,
            artist: payload["artist"] as? String ?? "",
            album: payload["album"] as? String ?? "",
            isPlaying: payload["playing"] as? Bool ?? false,
            duration: payload["duration"] as? Double,
            elapsed: payload["elapsedTime"] as? Double,
            timestamp: timestamp,
            artwork: artwork,
            bundleId: payload["bundleIdentifier"] as? String ?? payload["parentApplicationBundleIdentifier"] as? String
        )
    }

    // MARK: - AppleScript fallback (Music & Spotify)

    private func appleScriptTarget() -> String? {
        if let bid = track?.bundleId { return bid == "com.spotify.client" ? "Spotify" : "Music" }
        return nil
    }

    private func pollAppleScript() {
        // `application "X" is running` doesn't launch the app, unlike `tell application "X"`.
        let script = """
        set out to ""
        if application "Spotify" is running then
            tell application "Spotify"
                if player state is playing or player state is paused then
                    set out to "com.spotify.client|||" & (player state as string) & "|||" & name of current track & "|||" & artist of current track & "|||" & album of current track & "|||" & ((duration of current track) / 1000) & "|||" & player position
                end if
            end tell
        end if
        if out is "" and application "Music" is running then
            tell application "Music"
                if player state is playing or player state is paused then
                    set out to "com.apple.Music|||" & (player state as string) & "|||" & name of current track & "|||" & artist of current track & "|||" & album of current track & "|||" & duration of current track & "|||" & player position
                end if
            end tell
        end if
        return out
        """
        runAppleScript(script) { [weak self] result in
            guard let self else { return }
            guard let result, !result.isEmpty else { self.track = nil; return }
            let parts = result.components(separatedBy: "|||")
            guard parts.count >= 7 else { return }
            let bid = parts[0]
            var artwork = self.track?.title == parts[2] ? self.track?.artwork : nil
            if artwork == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                artwork = NSWorkspace.shared.icon(forFile: url.path)
            }
            let newTrack = Track(
                title: parts[2], artist: parts[3], album: parts[4],
                isPlaying: parts[1] == "playing",
                duration: Double(parts[5].replacingOccurrences(of: ",", with: ".")),
                elapsed: Double(parts[6].replacingOccurrences(of: ",", with: ".")),
                timestamp: Date(), artwork: artwork, bundleId: bid
            )
            if newTrack != self.track { self.track = newTrack }
        }
    }

    /// NSAppleScript isn't thread-safe, so every script runs on one serial background queue.
    private func runAppleScript(_ source: String, completion: @escaping @MainActor (String?) -> Void) {
        scriptQueue.async {
            var error: NSDictionary?
            let output = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(error == nil ? output : nil) } }
        }
    }
}
