// Validates every examples/*.json file against schema/dock-config.schema.json.
// Usage: node check.mjs [extra-file.json ...]
import Ajv from "ajv";
import { readFileSync, readdirSync } from "node:fs";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const schema = JSON.parse(readFileSync(join(root, "schema", "dock-config.schema.json"), "utf8"));
const ajv = new Ajv({ allErrors: true, strict: false });
const validate = ajv.compile(schema);

const files = [
  ...readdirSync(join(root, "examples")).filter((f) => f.endsWith(".json")).map((f) => join(root, "examples", f)),
  ...process.argv.slice(2),
];

let failed = 0;
for (const file of files) {
  const data = JSON.parse(readFileSync(file, "utf8"));
  if (validate(data)) {
    console.log(`ok    ${file.replace(root + "/", "")}`);
  } else {
    failed++;
    console.log(`FAIL  ${file.replace(root + "/", "")}`);
    for (const e of validate.errors) console.log(`      ${e.instancePath || "(root)"} ${e.message} ${JSON.stringify(e.params)}`);
  }
}
process.exit(failed ? 1 : 0);
