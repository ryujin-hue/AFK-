#!/usr/bin/env node
/**
 * Copy the existing player records from the live dashboard into Firebase
 * Realtime Database, preserving every field (history included).
 *
 * Usage:
 *   node tools/migrate-to-firebase.mjs --project tgsa-d6585 --service-account ./sa.json \
 *     --source https://afk-monitor.pages.dev/api/status
 *
 * Options:
 *   --project <id>          Firebase project id (default: from the service account JSON)
 *   --service-account <f>   Path to the service account JSON (or FIREBASE_SERVICE_ACCOUNT)
 *   --source <url|file>     Where the current records come from (default: the live /api/status)
 *   --dry-run               List what would be written without writing
 *
 * The records are written with PUT so the whole object lands in one go.
 */

import fs from "node:fs";
import path from "node:path";
import { firebasePutPlayer, sanitizeKey } from "../functions/_lib/firebase.js";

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

const source = args.source || "https://afk-monitor.pages.dev/api/status";
let payload;
if (/^https?:/i.test(source)) {
  const response = await fetch(source);
  if (!response.ok) fail("Gagal membaca sumber (" + response.status + "): " + source);
  payload = await response.json();
} else {
  const file = path.resolve(process.cwd(), source);
  if (!fs.existsSync(file)) fail("Fail sumber tidak dijumpai: " + file);
  payload = JSON.parse(fs.readFileSync(file, "utf8"));
}

const records = Array.isArray(payload) ? payload : Array.isArray(payload.players) ? payload.players : [];
if (!records.length) {
  console.log("Tiada rekod untuk dipindahkan.");
  process.exit(0);
}

const env = {
  FIREBASE_DB_URL:
    "https://" + projectId + "-default-rtdb." + (process.env.FIREBASE_REGION || "asia-southeast1") + ".firebasedatabase.app",
  FIREBASE_SERVICE_ACCOUNT: JSON.stringify(serviceAccount),
};
if (process.env.FIREBASE_API_KEY) env.FIREBASE_API_KEY = process.env.FIREBASE_API_KEY;
if (process.env.FIREBASE_DB_URL) env.FIREBASE_DB_URL = process.env.FIREBASE_DB_URL;

let ok = 0;
let failed = 0;

for (const record of records) {
  if (!record || !record.player) continue;
  const key = sanitizeKey(record.player);
  const payloadRecord = Object.assign({}, record, { key });
  if (args.dryRun) {
    console.log("[DRY] " + key + " (" + record.player + ") " + record.status + " " + record.duration);
    ok += 1;
    continue;
  }
  try {
    await firebasePutPlayer(env, key, payloadRecord);
    console.log("[OK] " + key + " <- " + record.player + " (" + record.duration + ")");
    ok += 1;
  } catch (err) {
    console.error("[GAGAL] " + key + ": " + String(err));
    failed += 1;
  }
}

console.log("");
console.log("Selesai: " + ok + " berjaya, " + failed + " gagal.");
if (failed > 0) process.exit(1);
