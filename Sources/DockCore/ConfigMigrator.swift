import Foundation

/// Upgrades older config JSON to the current schema *before* decoding.
///
/// Working on the untyped JSON (`[String: Any]`) means old field names can be renamed or
/// restructured without keeping old Swift types around. Each schema bump adds one `step`.
public enum ConfigMigrator {
    public enum MigrationError: Error, LocalizedError, Equatable {
        case notAnObject
        case newerThanSupported(Int)

        public var errorDescription: String? {
            switch self {
            case .notAnObject:
                "The config must be a JSON object with a \"profiles\" array."
            case .newerThanSupported(let v):
                "This config uses schemaVersion \(v), but this GlassDock build only understands up to \(DockSchema.currentVersion). Update the app."
            }
        }
    }

    public static func migrate(_ data: Data) throws -> Data {
        let raw = try JSONSerialization.jsonObject(with: data)
        var obj = try normalizeShape(raw)

        var version = (obj["schemaVersion"] as? Int) ?? 1
        if version > DockSchema.currentVersion { throw MigrationError.newerThanSupported(version) }
        while version < DockSchema.currentVersion {
            obj = step(from: version, obj)
            version += 1
        }
        obj["schemaVersion"] = DockSchema.currentVersion
        return try JSONSerialization.data(withJSONObject: obj)
    }

    /// Agents sometimes return a single profile or a bare array of profiles. Accept both by
    /// wrapping them into a full config.
    static func normalizeShape(_ raw: Any) throws -> [String: Any] {
        if let array = raw as? [Any] { return ["profiles": array] }
        guard let obj = raw as? [String: Any] else { throw MigrationError.notAnObject }
        if obj["profiles"] == nil, obj["items"] != nil { return ["profiles": [obj]] }
        if obj["profiles"] == nil { throw MigrationError.notAnObject }
        return obj
    }

    /// One migration step per schema version: `step(from: 1, ...)` turns a v1 config into v2.
    static func step(from version: Int, _ obj: [String: Any]) -> [String: Any] {
        switch version {
        case 1:
            // v2: folder stacks show the folder's own icon by default (Downloads arrow, etc.)
            // instead of a pile of the newest files. Configs saved by v1 wrote "stack" explicitly,
            // so switch those over.
            return mapFolderItems(obj) { item in
                var item = item
                if (item["preview"] as? String ?? "stack") == "stack" { item["preview"] = "icon" }
                return item
            }
        default:
            return obj
        }
    }

    /// Applies `transform` to every `{"type": "folder"}` item in every profile.
    static func mapFolderItems(_ obj: [String: Any], _ transform: ([String: Any]) -> [String: Any]) -> [String: Any] {
        var obj = obj
        guard let profiles = obj["profiles"] as? [[String: Any]] else { return obj }
        obj["profiles"] = profiles.map { profile -> [String: Any] in
            var profile = profile
            if let items = profile["items"] as? [[String: Any]] {
                profile["items"] = items.map { ($0["type"] as? String) == "folder" ? transform($0) : $0 }
            }
            return profile
        }
        return obj
    }
}
