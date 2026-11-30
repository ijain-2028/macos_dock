import Foundation

public struct ValidationIssue: Equatable, Sendable, Identifiable, CustomStringConvertible {
    public enum Severity: String, Sendable { case error, warning }
    public var severity: Severity
    /// JSON-ish path, e.g. `profiles[1].items[4]`.
    public var path: String
    public var message: String
    public var id: String { "\(severity)|\(path)|\(message)" }
    public var description: String { "[\(severity.rawValue)] \(path): \(message)" }

    public init(_ severity: Severity, _ path: String, _ message: String) {
        self.severity = severity; self.path = path; self.message = message
    }
}

/// Lets the validator ask questions about the real machine without DockCore depending on AppKit.
/// The app passes closures backed by NSWorkspace / FileManager; tests pass fakes.
public struct ValidationEnvironment: Sendable {
    public var appExists: @Sendable (String) -> Bool
    public var pathExists: @Sendable (String) -> Bool
    public var symbolExists: @Sendable (String) -> Bool

    public init(appExists: @escaping @Sendable (String) -> Bool,
                pathExists: @escaping @Sendable (String) -> Bool,
                symbolExists: @escaping @Sendable (String) -> Bool) {
        self.appExists = appExists; self.pathExists = pathExists; self.symbolExists = symbolExists
    }

    /// Assumes everything exists (only checks structure).
    public static let permissive = ValidationEnvironment(appExists: { _ in true }, pathExists: { _ in true }, symbolExists: { _ in true })
}

/// Checks a decoded config for problems. Errors block an import, warnings are shown but allowed.
public enum ConfigValidator {
    public static func validate(_ config: DockConfig, environment env: ValidationEnvironment = .permissive) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        func err(_ p: String, _ m: String) { issues.append(.init(.error, p, m)) }
        func warn(_ p: String, _ m: String) { issues.append(.init(.warning, p, m)) }

        if config.schemaVersion > DockSchema.currentVersion {
            err("schemaVersion", "Version \(config.schemaVersion) is newer than supported (\(DockSchema.currentVersion)).")
        }
        if config.profiles.isEmpty { err("profiles", "At least one profile is required.") }
        if !config.profiles.contains(where: { $0.id == config.activeProfileId }) {
            warn("activeProfileId", "\"\(config.activeProfileId)\" doesn't match any profile; the first profile will be used.")
        }
        if let t = config.global.focusTintColor, !HexColor.isValid(t) {
            err("global.focusTintColor", "\"\(t)\" isn't a hex colour like #5E5CE6.")
        }
        if config.global.statsInterval < 0.5 || config.global.statsInterval > 60 {
            warn("global.statsInterval", "Should be between 0.5 and 60 seconds.")
        }

        for (pi, profile) in config.profiles.enumerated() {
            let pp = "profiles[\(pi)]"
            if profile.name.trimmingCharacters(in: .whitespaces).isEmpty { err("\(pp).name", "Profile name can't be empty.") }
            if !env.symbolExists(profile.symbol) { warn("\(pp).symbol", "\"\(profile.symbol)\" isn't an SF Symbol on this Mac.") }
            if let t = profile.tint, !HexColor.isValid(t) { err("\(pp).tint", "\"\(t)\" isn't a hex colour like #7AA2FF.") }
            validateAppearance(profile.appearance, path: "\(pp).appearance", err: err, warn: warn)

            if profile.items.isEmpty { warn("\(pp).items", "This dock is empty.") }
            if config.profiles.count > 1 && !profile.items.contains(where: { $0.kind == .profileSwitcher }) {
                warn("\(pp).items", "No profileSwitcher item: you can still switch with a swipe, a hotkey or the menu bar.")
            }
            if profile.items.filter({ $0.kind == .runningApps }).count > 1 {
                warn("\(pp).items", "More than one runningApps item; only the first is used.")
            }

            for (ii, item) in profile.items.enumerated() {
                let ip = "\(pp).items[\(ii)]"
                switch item.content {
                case .app(let a):
                    if a.bundleId.isEmpty { err(ip, "App items need a bundleId.") }
                    else if !env.appExists(a.bundleId) { warn(ip, "No installed app has bundle id \"\(a.bundleId)\".") }
                case .folder(let f):
                    if f.path.isEmpty { err(ip, "Folder items need a path.") }
                    else if !env.pathExists(f.expandedPath) { warn(ip, "Folder \"\(f.path)\" doesn't exist.") }
                    if f.maxItems < 1 || f.maxItems > 500 { warn(ip, "maxItems should be between 1 and 500.") }
                case .url(let l):
                    if URL(string: l.url)?.scheme == nil { err(ip, "\"\(l.url)\" isn't a valid URL (it needs a scheme like https://).") }
                    if l.label.isEmpty { warn(ip, "Link has no label.") }
                    if let s = l.symbol, !env.symbolExists(s) { warn(ip, "\"\(s)\" isn't an SF Symbol on this Mac.") }
                case .spacer(let s):
                    if let size = s.size, size < 0 || size > 400 { warn(ip, "Spacer size should be between 0 and 400.") }
                case .widget, .profileSwitcher, .separator, .trash, .runningApps:
                    break
                }
            }
        }
        return issues
    }

    static func validateAppearance(_ a: Appearance, path: String,
                                   err: (String, String) -> Void, warn: (String, String) -> Void) {
        if !(24...128).contains(a.iconSize) { err("\(path).iconSize", "Must be between 24 and 128.") }
        if !(1...3).contains(a.magnificationScale) { err("\(path).magnificationScale", "Must be between 1.0 and 3.0.") }
        if !(1...6).contains(a.magnificationRange) { warn("\(path).magnificationRange", "Should be between 1 and 6.") }
        if !(0...40).contains(a.spacing) { warn("\(path).spacing", "Should be between 0 and 40.") }
        if !(0...40).contains(a.padding) { warn("\(path).padding", "Should be between 0 and 40.") }
        if let r = a.cornerRadius, !(0...80).contains(r) { warn("\(path).cornerRadius", "Should be between 0 and 80.") }
        if let t = a.tint, !HexColor.isValid(t) { err("\(path).tint", "\"\(t)\" isn't a hex colour like #7AA2FF.") }
    }
}

/// Hex colour parsing shared by the validator and the app ("#RGB", "#RRGGBB", "#RRGGBBAA").
public enum HexColor {
    public static func isValid(_ s: String) -> Bool { parse(s) != nil }

    /// Returns (r, g, b, a) in 0...1.
    public static func parse(_ s: String) -> (Double, Double, Double, Double)? {
        var hex = s.trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") { hex.removeFirst() }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 || hex.count == 8, let v = UInt64(hex, radix: 16) else { return nil }
        if hex.count == 6 {
            return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255, 1)
        }
        return (Double((v >> 24) & 0xFF) / 255, Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    public static func format(r: Double, g: Double, b: Double) -> String {
        func c(_ x: Double) -> String {
            let v = Int((max(0, min(1, x)) * 255).rounded())
            let s = String(v, radix: 16, uppercase: true)
            return s.count == 1 ? "0" + s : s
        }
        return "#" + c(r) + c(g) + c(b)
    }
}
