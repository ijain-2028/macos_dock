// Embeds the JSON Schema and example configs into Swift source so the app doesn't need
// SwiftPM resource bundles (which are awkward to ship inside a hand-built .app).
// Re-run after editing schema/ or examples/:  node tools/schema-check/generate.mjs
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const schema = readFileSync(join(root, "schema", "dock-config.schema.json"), "utf8").trimEnd();
const examples = readdirSync(join(root, "examples"))
  .filter((f) => f.endsWith(".json"))
  .sort()
  .map((f) => ({ name: f, json: readFileSync(join(root, "examples", f), "utf8").trimEnd() }));

// Swift raw strings: #"""..."""# lets the JSON contain quotes and backslashes untouched.
const raw = (s) => {
  if (s.includes('"""#')) throw new Error("content would terminate the raw string");
  return `#"""\n${s}\n"""#`;
};

const out = `// GENERATED FILE. Do not edit by hand.
// Source: schema/dock-config.schema.json and examples/*.json
// Regenerate with: node tools/schema-check/generate.mjs

public enum Embedded {
    public static let schemaJSON: String = ${raw(schema)}

    public static let examples: [(name: String, json: String)] = [
${examples.map((e) => `        (name: ${JSON.stringify(e.name)}, json: ${raw(e.json)}),`).join("\n")}
    ]
}
`;
writeFileSync(join(root, "Sources", "DockCore", "Generated", "Embedded.swift"), out);
console.log(`wrote Embedded.swift (${examples.length} examples)`);
