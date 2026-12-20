#!/usr/bin/env node
/**
 * Publish firebase.rules.json to a Firebase Realtime Database project.
 *
 * Usage:
 *   node tools/publish-firebase-rules.mjs --project tgsa-d6585 --service-account ./service-account.json
 *   FIREBASE_SERVICE_ACCOUNT="$(cat service-account.json)" node tools/publish-firebase-rules.mjs --project tgsa-d6585
 *
 * Options:
 *   --project <id>          Firebase project id (default: taken from the service account JSON)
 *   --service-account <f>   Path to the service account JSON (or use FIREBASE_SERVICE_ACCOUNT)
 *   --rules <file>          Rules file (default: firebase.rules.json)
 *   --dry-run               Print what would be published without calling the API
 *
 * The service account needs the "Firebase Rules Admin" role (Owner/Editor of the
 * project already has it). Rules are published as an immutable ruleset and then
 * released to the "firebase" release name, which is the one Realtime Database reads.
 */

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { mintServiceAccessToken } from "../functions/_lib/firebase.js";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, "..");
const RULES_API = "https://firebaserules.googleapis.com/v1";
const SCOPE = "https://www.googleapis.com/auth/cloud-platform";

function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--dry-run") {
      out.dryRun = true;
      continue;
    }
    if (arg.startsWith("--")) {
      const key = arg.slice(2);
      const value = argv[i + 1];
      if (value !== undefined) {
        out[key] = value;
        i += 1;
      }
    }
  }
  return out;
}

function fail(message) {
  console.error("Ralat: " + message);
  process.exit(1);
}

const args = parseArgs(process.argv.slice(2));

let serviceAccount = {};
if (args["service-account"]) {
  const file = path.resolve(process.cwd(), args["service-account"]);
  if (!fs.existsSync(file)) fail("Fail service account tidak dijumpai: " + file);
  serviceAccount = JSON.parse(fs.readFileSync(file, "utf8"));
} else if (process.env.FIREBASE_SERVICE_ACCOUNT) {
  serviceAccount = JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);
} else {
  fail("Sediakan --service-account <fail> atau env FIREBASE_SERVICE_ACCOUNT.");
}

const projectId = args.project || serviceAccount.project_id || serviceAccount.projectId;
if (!projectId) fail("Project id tidak diketahui. Guna --project <id>.");

const rulesFile = path.resolve(process.cwd(), args.rules || path.join(ROOT, "firebase.rules.json"));
if (!fs.existsSync(rulesFile)) fail("Fail rules tidak dijumpai: " + rulesFile);
const rulesText = fs.readFileSync(rulesFile, "utf8");

JSON.parse(rulesText);

if (args.dryRun) {
  console.log("DRY RUN - tidak memanggil API");
  console.log("Projek     : " + projectId);
  console.log("Rules      : " + rulesFile);
  console.log("Kandungan  :");
  console.log(rulesText);
  process.exit(0);
}

const token = await mintServiceAccessToken(
  { FIREBASE_SERVICE_ACCOUNT: JSON.stringify(serviceAccount) },
  SCOPE
);
if (!token) fail("Gagal memperoleh token OAuth2 daripada service account.");

const headers = {
  authorization: "Bearer " + token,
  "content-type": "application/json",
};

const releaseName = "projects/" + projectId + "/releases/firebase";

const current = await fetch(RULES_API + "/projects/" + projectId + "/releases/firebase", { headers });
if (current.ok) {
  const body = await current.json();
  console.log("Ruleset semasa : " + (body.rulesetName || "tiada"));
} else {
  console.log("Ruleset semasa : belum ada (tiada release)");
}

const created = await fetch(RULES_API + "/projects/" + projectId + "/rulesets", {
  method: "POST",
  headers,
  body: JSON.stringify({
    source: { files: [{ name: "firebase.rules.json", content: rulesText }] },
  }),
});

if (!created.ok) {
  const body = await created.text();
  fail("Gagal mencipta ruleset (" + created.status + "): " + body);
}

const ruleset = await created.json();
const rulesetId = String(ruleset.name || "").split("/").pop();
console.log("Ruleset baharu : " + ruleset.name);

const released = await fetch(
  RULES_API + "/projects/" + projectId + "/rulesets/" + rulesetId + ":release",
  {
    method: "POST",
    headers,
    body: JSON.stringify({ name: releaseName }),
  }
);

if (!released.ok) {
  const body = await released.text();
  fail("Gagal menerbitkan release (" + released.status + "): " + body);
}

const release = await released.json();
console.log("Release        : " + (release.name || releaseName));
console.log("OK - rules diterbitkan untuk projek " + projectId + ".");
