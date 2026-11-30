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

    /// One migration step per schema version. There's only v1 so far; when v2 arrives:
    /// `case 1: obj = renameSomething(obj)`.
    static func step(from version: Int, _ obj: [String: Any]) -> [String: Any] {
        switch version {
        default: return obj
        }
    }
}
