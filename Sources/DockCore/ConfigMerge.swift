import Foundation

/// How an imported config is combined with the current one.
public enum ImportMode: String, CaseIterable, Sendable, Identifiable {
    /// The imported config replaces everything (profiles and global settings).
    case replaceAll
    /// The imported profiles are appended. Global settings are kept.
    case addProfiles
    /// The imported config's first or active profile replaces the profile currently shown.
    case replaceActiveProfile

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .replaceAll: "Replace everything"
        case .addProfiles: "Add as new profile(s)"
        case .replaceActiveProfile: "Replace current profile"
        }
    }
}

public enum ConfigMerge {
    public static func apply(_ incoming: DockConfig, to current: DockConfig, mode: ImportMode) -> DockConfig {
        switch mode {
        case .replaceAll:
            return incoming.normalized()

        case .addProfiles:
            var result = current
            var taken = Set(current.profiles.map(\.id))
            for var p in incoming.profiles {
                p.id = Slug.unique(p.id, taken: &taken)
                result.profiles.append(p)
            }
            // Jump to the first newly added profile so the user sees the result immediately.
            if let first = result.profiles.dropFirst(current.profiles.count).first { result.activeProfileId = first.id }
            return result.normalized()

        case .replaceActiveProfile:
            guard var replacement = incoming.activeProfile, let index = current.activeProfileIndex else {
                return current
            }
            var result = current
            replacement.id = current.profiles[index].id   // keep the id so hotkeys/order stay stable
            result.profiles[index] = replacement
            return result.normalized()
        }
    }
}

/// Human-readable summary of what an import will change (shown in the import preview).
public enum ConfigDiff {
    public static func summarize(from old: DockConfig, to new: DockConfig) -> [String] {
        var lines: [String] = []
        let oldById = Dictionary(old.profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newIds = Set(new.profiles.map(\.id))

        for p in new.profiles {
            guard let before = oldById[p.id] else {
                lines.append("+ New profile \"\(p.name)\" (\(p.items.count) items)")
                continue
            }
            if before == p { continue }
            var parts: [String] = []
            let beforeIds = Set(before.items.map(\.id)), afterIds = Set(p.items.map(\.id))
            let added = afterIds.subtracting(beforeIds).count, removed = beforeIds.subtracting(afterIds).count
            if added > 0 { parts.append("\(added) added") }
            if removed > 0 { parts.append("\(removed) removed") }
            if added == 0 && removed == 0 && before.items != p.items { parts.append("items reordered/edited") }
            if before.appearance != p.appearance { parts.append("appearance") }
            if before.behavior != p.behavior { parts.append("behaviour") }
            if before.name != p.name || before.symbol != p.symbol || before.tint != p.tint { parts.append("name/icon") }
            lines.append("~ \"\(p.name)\": " + parts.joined(separator: ", "))
        }
        for p in old.profiles where !newIds.contains(p.id) {
            lines.append("- Removed profile \"\(p.name)\"")
        }
        if old.global != new.global { lines.append("~ Global settings changed") }
        if lines.isEmpty { lines.append("No changes") }
        return lines
    }
}
