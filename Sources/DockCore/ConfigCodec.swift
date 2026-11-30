import Foundation

/// Reading and writing config JSON, including "messy" input such as an AI agent's reply that
/// wraps the JSON in Markdown.
public enum ConfigCodec {
    public static func encode(_ config: DockConfig) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        return try encoder.encode(config)
    }

    public static func encodeString(_ config: DockConfig) throws -> String {
        String(decoding: try encode(config), as: UTF8.self)
    }

    /// Migrates (older schema versions, bare profiles) and then decodes.
    public static func decode(_ data: Data) throws -> DockConfig {
        let migrated = try ConfigMigrator.migrate(data)
        return try JSONDecoder().decode(DockConfig.self, from: migrated)
    }

    /// Accepts raw JSON *or* text containing JSON (e.g. Markdown with a ```json block).
    public static func decode(text: String) throws -> DockConfig {
        guard let json = extractJSON(from: text) else { throw ImportError.noJSONFound }
        return try decode(Data(json.utf8))
    }

    public enum ImportError: Error, LocalizedError, Equatable {
        case noJSONFound
        public var errorDescription: String? {
            switch self {
            case .noJSONFound: "No JSON config was found. Paste the agent's whole reply or a .json file."
            }
        }
    }

    /// Finds the config JSON inside arbitrary text.
    /// Priority: the largest fenced code block that looks like a config, then the whole text,
    /// then the span from the first "{" to the last "}".
    public static func extractJSON(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return trimmed }

        let blocks = fencedBlocks(in: text)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("{") || $0.hasPrefix("[") }
        // A real config has "profiles" (or, for a bare profile, "items") at the *top level*.
        // Checking the parsed keys rather than the raw text skips e.g. a JSON Schema block that
        // merely mentions "profiles" inside "properties".
        let configLike = blocks.filter { looksLikeConfig($0) }
        if let best = configLike.max(by: { $0.count < $1.count }) ?? blocks.max(by: { $0.count < $1.count }) {
            return best
        }

        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
            return String(text[start...end])
        }
        return nil
    }

    static func looksLikeConfig(_ json: String) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return false }
        if obj is [Any] { return true }
        guard let dict = obj as? [String: Any] else { return false }
        return dict["profiles"] != nil || (dict["items"] != nil && dict["name"] != nil)
    }

    /// Contents of every ``` fenced block (the language tag line is dropped).
    static func fencedBlocks(in text: String) -> [String] {
        var blocks: [String] = []
        var current: [Substring]?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if let c = current { blocks.append(c.joined(separator: "\n")); current = nil }
                else { current = [] }
            } else {
                current?.append(line)
            }
        }
        return blocks
    }

    /// Turns Swift's `DecodingError` into something a person (or agent) can act on, with a
    /// JSON path such as `profiles[0].items[3].kind`.
    public static func describe(_ error: Error) -> String {
        guard let error = error as? DecodingError else {
            return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
        func path(_ keys: [CodingKey]) -> String {
            var s = ""
            for k in keys {
                if let i = k.intValue { s += "[\(i)]" } else { s += s.isEmpty ? k.stringValue : ".\(k.stringValue)" }
            }
            return s.isEmpty ? "(root)" : s
        }
        switch error {
        case .keyNotFound(let key, let ctx):
            return "Missing required field \"\(key.stringValue)\" at \(path(ctx.codingPath))."
        case .typeMismatch(let type, let ctx):
            return "Wrong type at \(path(ctx.codingPath)): expected \(type). \(ctx.debugDescription)"
        case .valueNotFound(let type, let ctx):
            return "Missing value at \(path(ctx.codingPath)): expected \(type)."
        case .dataCorrupted(let ctx):
            return "Invalid value at \(path(ctx.codingPath)): \(ctx.debugDescription)"
        @unknown default:
            return String(describing: error)
        }
    }
}
