import Foundation

// MARK: - Overview
//
// This file is the *schema* of GlassDock: every setting the app understands lives in one of
// these Codable structs. The JSON file on disk, the Settings UI, and configs written by an AI
// agent all go through these types, so they are the single source of truth.
//
// Design choices worth knowing about:
//  * Every field has a default. Decoding uses `decodeIfPresent(...) ?? default`, so a config only
//    needs the fields it wants to change. That makes agent-written configs far less brittle.
//  * Dock items are a tagged union: `{"type": "app", "bundleId": "..."}`. In Swift that's an enum
//    with associated values (`DockItem.Content`), which is the idiomatic way to model "one of N
//    shapes". The custom Codable code below maps between the two.
//  * Everything is a value type (struct/enum). Copying a config is cheap and safe, which makes
//    things like "preview this import before applying it" trivial.

public enum DockSchema {
    /// Bump this when the JSON format changes in a non-backwards-compatible way, and add a
    /// migration step in `ConfigMigrator`.
    public static let currentVersion = 2
}

// MARK: - Root

public struct DockConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    /// The profile currently shown in the dock.
    public var activeProfileId: String
    public var global: GlobalSettings
    /// Each profile is a complete, separate dock (its own items, look and behaviour).
    public var profiles: [Profile]

    public init(
        schemaVersion: Int = DockSchema.currentVersion,
        activeProfileId: String,
        global: GlobalSettings = GlobalSettings(),
        profiles: [Profile]
    ) {
        self.schemaVersion = schemaVersion
        self.activeProfileId = activeProfileId
        self.global = global
        self.profiles = profiles
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, activeProfileId, global, profiles }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.value(.schemaVersion, DockSchema.currentVersion)
        // Use a local: an autoclosure can't capture `self` before every property is initialised.
        let decodedProfiles = Profile.uniquified(try c.decode([Profile].self, forKey: .profiles))
        profiles = decodedProfiles
        activeProfileId = try c.value(.activeProfileId, decodedProfiles.first?.id ?? "")
        global = try c.value(.global, GlobalSettings())
    }

    /// The profile the dock should display. Falls back to the first profile if
    /// `activeProfileId` is stale (e.g. the profile was deleted).
    public var activeProfile: Profile? {
        profiles.first { $0.id == activeProfileId } ?? profiles.first
    }

    public var activeProfileIndex: Int? {
        profiles.firstIndex { $0.id == activeProfileId } ?? (profiles.isEmpty ? nil : 0)
    }

    /// Repairs things that would otherwise leave the app in a broken state.
    public func normalized() -> DockConfig {
        var copy = self
        if copy.profiles.isEmpty { copy.profiles = [Profile(id: "main", name: "Main", items: [])] }
        copy.profiles = Profile.uniquified(copy.profiles)
        if !copy.profiles.contains(where: { $0.id == copy.activeProfileId }) {
            copy.activeProfileId = copy.profiles[0].id
        }
        copy.schemaVersion = DockSchema.currentVersion
        return copy
    }
}

// MARK: - Global settings (shared by every profile)

public struct GlobalSettings: Codable, Equatable, Sendable {
    /// Hide the system Dock (autohide with a huge delay) while GlassDock runs.
    public var hideSystemDock: Bool = true
    /// Put the system Dock back exactly as it was when GlassDock quits.
    public var restoreSystemDockOnQuit: Bool = true
    /// Keep the system Dock from popping up over full-screen apps (macOS ignores the autohide delay
    /// there). Works by nudging the pointer off the screen's last pixel row. Needs Accessibility.
    public var blockSystemDockInFullscreen: Bool = true
    /// Two-finger horizontal swipe over the dock switches profiles.
    public var swipeToSwitch: Bool = true
    /// ⌃⌥⌘← / ⌃⌥⌘→ cycle profiles, ⌃⌥⌘1…9 jump to a profile.
    public var profileHotkeys: Bool = true
    public var launchAtLogin: Bool = false
    public var showMenuBarIcon: Bool = true
    /// Mirror notification badges (e.g. unread counts) from the hidden system Dock.
    public var showBadges: Bool = true
    /// Scroll on an app icon: up shows all its windows (App Exposé), down hides the app.
    public var scrollAppActions: Bool = true
    /// Tint the dock's glass while a Focus (Do Not Disturb, Work, Sleep...) is on.
    public var focusTint: Bool = true
    /// Hex colour for the Focus tint. nil = match the active Focus (indigo for Do Not Disturb, etc.).
    public var focusTintColor: String?
    /// Seconds between CPU/RAM samples.
    public var statsInterval: Double = 2
    /// Apps whose windows should never be moved out of the dock's way.
    public var avoidanceExcludedBundleIds: [String] = []

    public init() {}

    enum CodingKeys: String, CodingKey {
        case hideSystemDock, restoreSystemDockOnQuit, blockSystemDockInFullscreen, swipeToSwitch, profileHotkeys, launchAtLogin
        case showMenuBarIcon, showBadges, statsInterval, avoidanceExcludedBundleIds
        case scrollAppActions, focusTint, focusTintColor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GlobalSettings()
        hideSystemDock = try c.value(.hideSystemDock, d.hideSystemDock)
        restoreSystemDockOnQuit = try c.value(.restoreSystemDockOnQuit, d.restoreSystemDockOnQuit)
        blockSystemDockInFullscreen = try c.value(.blockSystemDockInFullscreen, d.blockSystemDockInFullscreen)
        swipeToSwitch = try c.value(.swipeToSwitch, d.swipeToSwitch)
        profileHotkeys = try c.value(.profileHotkeys, d.profileHotkeys)
        launchAtLogin = try c.value(.launchAtLogin, d.launchAtLogin)
        showMenuBarIcon = try c.value(.showMenuBarIcon, d.showMenuBarIcon)
        showBadges = try c.value(.showBadges, d.showBadges)
        statsInterval = try c.value(.statsInterval, d.statsInterval)
        avoidanceExcludedBundleIds = try c.value(.avoidanceExcludedBundleIds, d.avoidanceExcludedBundleIds)
        scrollAppActions = try c.value(.scrollAppActions, d.scrollAppActions)
        focusTint = try c.value(.focusTint, d.focusTint)
        focusTintColor = try c.decodeIfPresent(String.self, forKey: .focusTintColor)
    }
}

// MARK: - Profile (one separate dock)

public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// SF Symbol name shown on the profile switcher, e.g. "briefcase.fill".
    public var symbol: String
    /// Optional accent colour as hex ("#7AA2FF"). Tints the glass and the switcher.
    public var tint: String?
    public var items: [DockItem]
    public var appearance: Appearance
    public var behavior: Behavior

    public init(
        id: String,
        name: String,
        symbol: String = "dock.rectangle",
        tint: String? = nil,
        items: [DockItem],
        appearance: Appearance = Appearance(),
        behavior: Behavior = Behavior()
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.tint = tint
        self.items = DockItem.uniquified(items)
        self.appearance = appearance
        self.behavior = behavior
    }

    enum CodingKeys: String, CodingKey { case id, name, symbol, tint, items, appearance, behavior }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.value(.name, "Profile")
        self.name = name
        id = try c.value(.id, Slug.make(name))
        symbol = try c.value(.symbol, "dock.rectangle")
        tint = try c.decodeIfPresent(String.self, forKey: .tint)
        items = DockItem.uniquified(try c.value(.items, [DockItem]()))
        appearance = try c.value(.appearance, Appearance())
        behavior = try c.value(.behavior, Behavior())
    }

    /// Ensures profile ids are unique by suffixing duplicates ("work", "work-2", ...).
    public static func uniquified(_ profiles: [Profile]) -> [Profile] {
        var seen = Set<String>()
        return profiles.map { p in
            var p = p
            p.id = Slug.unique(p.id.isEmpty ? Slug.make(p.name) : p.id, taken: &seen)
            return p
        }
    }
}

// MARK: - Appearance

public enum GlassStyle: String, Codable, CaseIterable, Sendable { case regular, clear }
public enum LabelMode: String, Codable, CaseIterable, Sendable { case hover, always, never }
public enum IndicatorStyle: String, Codable, CaseIterable, Sendable { case dot, bar, none }

public struct Appearance: Codable, Equatable, Sendable {
    /// Base icon size in points (24–128).
    public var iconSize: Double = 52
    public var magnification: Bool = true
    /// Maximum scale of the icon under the pointer (1.0–3.0).
    public var magnificationScale: Double = 1.6
    /// How many neighbouring icons are affected by magnification (1–6).
    public var magnificationRange: Double = 3
    public var glass: GlassStyle = .regular
    /// Hex colour tint applied to the glass. Overrides the profile tint if set.
    public var tint: String?
    /// nil = automatic (follows icon size).
    public var cornerRadius: Double?
    /// Gap between items, in points.
    public var spacing: Double = 6
    /// Padding inside the glass bar, in points.
    public var padding: Double = 8
    public var labels: LabelMode = .hover
    public var indicator: IndicatorStyle = .dot

    public init() {}

    enum CodingKeys: String, CodingKey {
        case iconSize, magnification, magnificationScale, magnificationRange, glass, tint
        case cornerRadius, spacing, padding, labels, indicator
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Appearance()
        iconSize = try c.value(.iconSize, d.iconSize)
        magnification = try c.value(.magnification, d.magnification)
        magnificationScale = try c.value(.magnificationScale, d.magnificationScale)
        magnificationRange = try c.value(.magnificationRange, d.magnificationRange)
        glass = try c.value(.glass, d.glass)
        tint = try c.decodeIfPresent(String.self, forKey: .tint)
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius)
        spacing = try c.value(.spacing, d.spacing)
        padding = try c.value(.padding, d.padding)
        labels = try c.value(.labels, d.labels)
        indicator = try c.value(.indicator, d.indicator)
    }
}

// MARK: - Behavior

public enum DockPosition: String, Codable, CaseIterable, Sendable { case bottom, left, right }

public enum AutohideMode: String, Codable, CaseIterable, Sendable {
    /// Always visible, windows are pushed out of the way. Hidden only for full-screen apps.
    case fullscreenOnly
    /// Always visible, even over full-screen apps.
    case never
    /// Hidden until the pointer touches the screen edge.
    case always
}

public enum RunningAppsDisplay: String, Codable, CaseIterable, Sendable {
    /// All running-but-unpinned apps are collected into one stack tile (opens as a fan or grid).
    case stack
    /// Each running-but-unpinned app gets its own tile, like the system Dock.
    case inline
}

public enum ScreenChoice: String, Codable, CaseIterable, Sendable {
    /// The screen with the menu bar.
    case primary
    /// Follows the pointer: push the pointer against the edge of another screen to move it there.
    case pointer
}

public struct Behavior: Codable, Equatable, Sendable {
    public var position: DockPosition = .bottom
    public var autohide: AutohideMode = .fullscreenOnly
    /// Move/resize other apps' windows so they never sit under the dock.
    public var pushWindows: Bool = true
    /// Show running apps that aren't pinned (at the `runningApps` item, or after the last app).
    public var showRunningApps: Bool = true
    /// How running-but-unpinned apps are shown: in one stack, or side by side.
    public var runningAppsDisplay: RunningAppsDisplay = .stack
    public var bounceOnLaunch: Bool = true
    public var screen: ScreenChoice = .primary

    public init() {}

    enum CodingKeys: String, CodingKey { case position, autohide, pushWindows, showRunningApps, runningAppsDisplay, bounceOnLaunch, screen }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Behavior()
        position = try c.value(.position, d.position)
        autohide = try c.value(.autohide, d.autohide)
        pushWindows = try c.value(.pushWindows, d.pushWindows)
        showRunningApps = try c.value(.showRunningApps, d.showRunningApps)
        runningAppsDisplay = try c.value(.runningAppsDisplay, d.runningAppsDisplay)
        bounceOnLaunch = try c.value(.bounceOnLaunch, d.bounceOnLaunch)
        screen = try c.value(.screen, d.screen)
    }
}

// MARK: - Dock items

public enum FolderDisplay: String, Codable, CaseIterable, Sendable { case auto, fan, grid, list }
public enum FolderSort: String, Codable, CaseIterable, Sendable { case dateAdded, dateModified, name, kind }
public enum FolderPreview: String, Codable, CaseIterable, Sendable {
    /// Shows the newest files stacked on top of each other (like the macOS Downloads stack).
    case stack
    /// Shows the folder's own icon.
    case icon
}
public enum WidgetKind: String, Codable, CaseIterable, Sendable { case nowPlaying, battery, cpu, ram, clock }
public enum WidgetStyle: String, Codable, CaseIterable, Sendable { case compact, expanded }

public struct AppItem: Codable, Equatable, Sendable {
    public var bundleId: String
    /// Optional custom label (defaults to the app's name).
    public var label: String?
    public init(bundleId: String, label: String? = nil) { self.bundleId = bundleId; self.label = label }
}

public struct FolderItem: Codable, Equatable, Sendable {
    /// Absolute path or "~/..." path.
    public var path: String
    public var label: String?
    public var display: FolderDisplay = .auto
    public var sort: FolderSort = .dateAdded
    public var preview: FolderPreview = .icon
    /// Maximum number of entries shown in the popup.
    public var maxItems: Int = 40

    public init(path: String, label: String? = nil, display: FolderDisplay = .auto, sort: FolderSort = .dateAdded,
                preview: FolderPreview = .icon, maxItems: Int = 40) {
        self.path = path; self.label = label; self.display = display; self.sort = sort
        self.preview = preview; self.maxItems = maxItems
    }

    enum CodingKeys: String, CodingKey { case path, label, display, sort, preview, maxItems }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        display = try c.value(.display, .auto)
        sort = try c.value(.sort, .dateAdded)
        preview = try c.value(.preview, .icon)
        maxItems = try c.value(.maxItems, 40)
    }

    /// `~/Downloads` -> `/Users/you/Downloads`.
    public var expandedPath: String { NSString(string: path).expandingTildeInPath }
    public var displayName: String { label ?? (expandedPath as NSString).lastPathComponent }
}

public struct LinkItem: Codable, Equatable, Sendable {
    /// Any URL: https://, mailto:, file://, or an app URL scheme like "raycast://".
    public var url: String
    public var label: String
    /// Optional SF Symbol. If omitted the site's favicon or a globe is used.
    public var symbol: String?
    public init(url: String, label: String, symbol: String? = nil) { self.url = url; self.label = label; self.symbol = symbol }
}

public struct WidgetItem: Codable, Equatable, Sendable {
    public var kind: WidgetKind
    public var style: WidgetStyle = .compact
    public init(kind: WidgetKind, style: WidgetStyle = .compact) { self.kind = kind; self.style = style }

    enum CodingKeys: String, CodingKey { case kind, style }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(WidgetKind.self, forKey: .kind)
        style = try c.value(.style, .compact)
    }
}

public struct SpacerItem: Codable, Equatable, Sendable {
    /// Width in points. nil = half an icon.
    public var size: Double?
    public init(size: Double? = nil) { self.size = size }
}

/// One entry in a dock. Encoded as a flat JSON object with a `type` discriminator:
/// `{"id": "safari", "type": "app", "bundleId": "com.apple.Safari"}`.
public struct DockItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var content: Content

    public enum Content: Equatable, Sendable {
        case app(AppItem)
        case folder(FolderItem)
        case url(LinkItem)
        case widget(WidgetItem)
        /// Shows the current profile; click to cycle, right-click for the list.
        case profileSwitcher
        case separator
        case spacer(SpacerItem)
        case trash
        /// Placeholder where running-but-unpinned apps appear.
        case runningApps
    }

    public enum Kind: String, Codable, CaseIterable, Sendable {
        case app, folder, url, widget, profileSwitcher, separator, spacer, trash, runningApps
    }

    public init(id: String? = nil, _ content: Content) {
        self.content = content
        self.id = id ?? DockItem.defaultId(for: content)
    }

    public var kind: Kind {
        switch content {
        case .app: .app
        case .folder: .folder
        case .url: .url
        case .widget: .widget
        case .profileSwitcher: .profileSwitcher
        case .separator: .separator
        case .spacer: .spacer
        case .trash: .trash
        case .runningApps: .runningApps
        }
    }

    // Convenience constructors make default configs and tests readable.
    public static func app(_ bundleId: String, label: String? = nil) -> DockItem { DockItem(.app(AppItem(bundleId: bundleId, label: label))) }
    public static func folder(_ path: String, display: FolderDisplay = .auto, sort: FolderSort = .dateAdded) -> DockItem {
        DockItem(.folder(FolderItem(path: path, display: display, sort: sort)))
    }
    public static func link(_ url: String, label: String, symbol: String? = nil) -> DockItem { DockItem(.url(LinkItem(url: url, label: label, symbol: symbol))) }
    public static func widget(_ kind: WidgetKind, style: WidgetStyle = .compact) -> DockItem { DockItem(.widget(WidgetItem(kind: kind, style: style))) }
    public static let separator = DockItem(.separator)
    public static let trash = DockItem(.trash)
    public static let profileSwitcher = DockItem(.profileSwitcher)
    public static let runningApps = DockItem(.runningApps)
    public static func spacer(_ size: Double? = nil) -> DockItem { DockItem(.spacer(SpacerItem(size: size))) }

    static func defaultId(for content: Content) -> String {
        switch content {
        case .app(let a): a.bundleId
        case .folder(let f): "folder-" + Slug.make((f.path as NSString).lastPathComponent)
        case .url(let l): "link-" + Slug.make(l.label)
        case .widget(let w): "widget-" + w.kind.rawValue
        case .profileSwitcher: "profile-switcher"
        case .separator: "separator"
        case .spacer: "spacer"
        case .trash: "trash"
        case .runningApps: "running-apps"
        }
    }

    /// Item ids must be unique within a profile (SwiftUI uses them for identity and animation).
    /// Duplicates, which are common with separators, get "-2", "-3", ... suffixes.
    public static func uniquified(_ items: [DockItem]) -> [DockItem] {
        var seen = Set<String>()
        return items.map { item in
            var item = item
            item.id = Slug.unique(item.id.isEmpty ? defaultId(for: item.content) : item.id, taken: &seen)
            return item
        }
    }

    // MARK: Codable (flat object + "type" discriminator)

    enum CodingKeys: String, CodingKey { case id, type }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(Kind.self, forKey: .type)
        // The payload fields live in the *same* JSON object, so we decode them from the same decoder.
        let content: Content
        switch kind {
        case .app: content = .app(try AppItem(from: decoder))
        case .folder: content = .folder(try FolderItem(from: decoder))
        case .url: content = .url(try LinkItem(from: decoder))
        case .widget: content = .widget(try WidgetItem(from: decoder))
        case .profileSwitcher: content = .profileSwitcher
        case .separator: content = .separator
        case .spacer: content = .spacer(try SpacerItem(from: decoder))
        case .trash: content = .trash
        case .runningApps: content = .runningApps
        }
        self.content = content
        self.id = try c.decodeIfPresent(String.self, forKey: .id) ?? DockItem.defaultId(for: content)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .type)
        switch content {
        case .app(let v): try v.encode(to: encoder)
        case .folder(let v): try v.encode(to: encoder)
        case .url(let v): try v.encode(to: encoder)
        case .widget(let v): try v.encode(to: encoder)
        case .spacer(let v): try v.encode(to: encoder)
        case .profileSwitcher, .separator, .trash, .runningApps: break
        }
    }
}

// MARK: - Helpers

public enum Slug {
    /// "My Work Profile!" -> "my-work-profile"
    public static func make(_ s: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789")
        var out = ""
        var lastDash = false
        for ch in s.lowercased() {
            if allowed.contains(ch) { out.append(ch); lastDash = false }
            else if !lastDash && !out.isEmpty { out.append("-"); lastDash = true }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "item" : out
    }

    static func unique(_ base: String, taken: inout Set<String>) -> String {
        var candidate = base
        var n = 2
        while taken.contains(candidate) { candidate = "\(base)-\(n)"; n += 1 }
        taken.insert(candidate)
        return candidate
    }
}

extension KeyedDecodingContainer {
    /// `decodeIfPresent` with a fallback. Keeps the init(from:) implementations above short.
    func value<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback()
    }
}
