#!/usr/bin/env node
/**
 * Copy the existing player records into Firebase Realtime Database, keeping
 * every field (history included) and re-keying them by Roblox user id.
 *
 * Usage:
 *   node tools/migrate-to-firebase.mjs --secret <database-secret> \
 *     --source https://afk-monitor.pages.dev/api/status
 *   node tools/migrate-to-firebase.mjs --service-account ./sa.json \
 *     --source https://afk-monitor.pages.dev/api/status
 *
 * Options:
 *   --project <id>          Firebase project id (default: tgsa-d6585)
 *   --region <region>       Database region (default: asia-southeast1)
 *   --source <url|file>     Where the current records come from (default: live /api/status)
 *   --secret <value>        Legacy database secret (or use FIREBASE_DB_AUTH)
 *   --service-account <f>   Service account JSON (or use FIREBASE_SERVICE_ACCOUNT)
 *   --dry-run               List what would be written without writing
 *   --cleanup               Delete the legacy name-keyed entries after the copy
 *
 * The records are written with PUT so the whole object lands in one go.
 */

import fs from "node:fs";
import path from "node:path";
import {
  firebaseDeletePlayer,
  firebasePutPlayer,
  sanitizeKey,
} from "../functions/_lib/firebase.js";
import { canonicalKey } from "../functions/_lib/store.js";

function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--dry-run" || arg === "--cleanup") {
      out[arg.slice(2)] = true;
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

const projectId = args.project || "tgsa-d6585";
const region = args.region || process.env.FIREBASE_REGION || "asia-southeast1";
const dbUrl =
  process.env.FIREBASE_DB_URL ||
  "https://" + projectId + "-default-rtdb." + region + ".firebasedatabase.app";

const env = { FIREBASE_DB_URL: dbUrl };

if (args.secret) env.FIREBASE_DB_AUTH = args.secret;
else if (process.env.FIREBASE_DB_AUTH) env.FIREBASE_DB_AUTH = process.env.FIREBASE_DB_AUTH;

if (args["api-key"]) env.FIREBASE_API_KEY = args["api-key"];
else if (process.env.FIREBASE_API_KEY) env.FIREBASE_API_KEY = process.env.FIREBASE_API_KEY;

if (args["refresh-token"]) {
  env.FIREBASE_AUTH_REFRESH_TOKEN = args["refresh-token"];
} else if (process.env.FIREBASE_AUTH_REFRESH_TOKEN) {
  env.FIREBASE_AUTH_REFRESH_TOKEN = process.env.FIREBASE_AUTH_REFRESH_TOKEN;
} else {
  const authFile = path.resolve(process.cwd(), ".firebase_auth");
  if (fs.existsSync(authFile)) {
    env.FIREBASE_AUTH_REFRESH_TOKEN = fs.readFileSync(authFile, "utf8").trim();
  }
}

if (args["service-account"]) {
  const file = path.resolve(process.cwd(), args["service-account"]);
  if (!fs.existsSync(file)) fail("Fail service account tidak dijumpai: " + file);
  env.FIREBASE_SERVICE_ACCOUNT = JSON.stringify(JSON.parse(fs.readFileSync(file, "utf8")));
} else if (process.env.FIREBASE_SERVICE_ACCOUNT) {
  env.FIREBASE_SERVICE_ACCOUNT = process.env.FIREBASE_SERVICE_ACCOUNT;
}

if (!env.FIREBASE_DB_AUTH && !env.FIREBASE_SERVICE_ACCOUNT && !env.FIREBASE_AUTH_REFRESH_TOKEN) {
  fail("Sediakan --secret <database secret>, --service-account <fail> atau --refresh-token <token>.");
}
if (process.env.FIREBASE_API_KEY) env.FIREBASE_API_KEY = process.env.FIREBASE_API_KEY;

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

const records = Array.isArray(payload)
  ? payload
  : Array.isArray(payload.players)
    ? payload.players
    : Object.keys(payload || {}).map((k) => payload[k]);

if (!records.length) {
  console.log("Tiada rekod untuk dipindahkan.");
  process.exit(0);
}

let ok = 0;
let failed = 0;

for (const record of records) {
  if (!record || !record.player) continue;
  const key = canonicalKey(record.userId, record.player);
  const legacyKey = sanitizeKey(record.player);
  const body = Object.assign({}, record, { key });

  if (args["dry-run"]) {
    console.log("[DRY] " + key + " <- " + record.player + " (" + record.duration + ")");
    ok += 1;
    continue;
  }

  try {
    await firebasePutPlayer(env, key, body);
    console.log("[OK] " + key + " <- " + record.player + " (" + record.duration + ")");
    ok += 1;

    if (args.cleanup && legacyKey !== key) {
      try {
        await firebaseDeletePlayer(env, legacyKey);
        console.log("     legacy key " + legacyKey + " dibuang");
      } catch (err) {
        console.log("     legacy key " + legacyKey + " tiada (dibaiki)");
      }
    }
  } catch (err) {
    console.error("[GAGAL] " + key + ": " + String(err));
    failed += 1;
  }
}

console.log("");
console.log("Selesai: " + ok + " berjaya, " + failed + " gagal.");
if (failed > 0) process.exit(1);
