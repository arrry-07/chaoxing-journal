// Compare two JSON files emitted by l9_catalog.sql. No database connection.
import { readFileSync } from "node:fs";
import { isDeepStrictEqual } from "node:util";

const hashes = ["md5", "source_md5"];
const roles = ["anon", "authenticated", "service_role", "public"];

function readCatalog(path) {
  const data = JSON.parse(readFileSync(path, "utf8"));
  function requireField(ok, field) {
    if (!ok) throw new Error(`${path}: invalid or missing ${field}`);
  }
  requireField(data?.fingerprint_format === "md5-crlf-to-lf-v1", "fingerprint_format");
  requireField(typeof data.pg_version === "string" && data.pg_version.length > 0, "pg_version");
  requireField(data.read_only === "on", "read_only");
  requireField(data.search_path === "pg_catalog, public", "search_path (expected pg_catalog, public; recapture this snapshot)");
  requireField(data.pgcrypto_schema === "extensions", "pgcrypto_schema");
  requireField(data.ledger === false, "ledger");
  requireField(typeof data.recent_hashes === "boolean", "recent_hashes");
  requireField(Array.isArray(data.checks) && data.checks.every(check =>
    typeof check?.name === "string" && typeof check.definition === "string" &&
    typeof check.validated === "boolean"), "checks");
  requireField(Array.isArray(data.objects) && data.objects.length > 0, "objects");
  const functions = new Map();
  for (const row of data.objects) {
    requireField(typeof row?.name === "string" && row.name && typeof row.args === "string", "function signature");
    const signature = `${row.name}(${row.args})`;
    requireField(!functions.has(signature), `duplicate signature ${signature}`);
    for (const field of hashes) {
      requireField(typeof row[field] === "string" && /^[a-f0-9]{32}$/.test(row[field]), `${signature} ${field}`);
    }
    for (const field of [...roles, "has_crlf"]) {
      requireField(typeof row[field] === "boolean", `${signature} ${field}`);
    }
    functions.set(signature, row);
  }
  return { functions, checks: data.checks, recent_hashes: data.recent_hashes };
}

function compare(reference, actual) {
  const differences = [];
  for (const signature of new Set([...reference.functions.keys(), ...actual.functions.keys()])) {
    const expected = reference.functions.get(signature);
    const observed = actual.functions.get(signature);
    if (!expected || !observed) {
      differences.push(`${signature}: ${expected ? "missing" : "unexpected"}`);
      continue;
    }
    for (const field of [...hashes, ...roles]) {
      if (expected[field] !== observed[field]) differences.push(`${signature}: ${field}`);
    }
  }
  for (const field of ["checks", "recent_hashes"]) {
    if (!isDeepStrictEqual(reference[field], actual[field])) differences.push(field);
  }
  return differences;
}

try {
  const paths = process.argv.slice(2);
  if (paths.length !== 2) throw new Error("usage: node scripts/compare_l9_catalog.mjs reference.json actual.json");
  const [reference, actual] = paths.map(readCatalog);
  const differences = compare(reference, actual);
  if (differences.length) throw new Error(differences.join("\n"));
  console.log(`PASS: ${reference.functions.size} function signatures, fingerprints, permissions and catalog checks matched`);
} catch (error) {
  console.error("BLOCK:", error.message);
  process.exitCode = 1;
}
