#!/usr/bin/env node
/**
 * End-to-end check of the Firebase Realtime Database connection:
 * mint a token, read /players.json, write a probe record, clean it up.
 *
 * Usage:
 *   node tools/verify-firebase.mjs --api-key <KEY> --refresh-token <TOKEN>
 *   node tools/verify-firebase.mjs            # reads ./.firebase_auth
 *
 * Options:
 *   --api-key <key>        Web API key (or FIREBASE_API_KEY)
 *   --refresh-token <t>    Refresh token (or FIREBASE_AUTH_REFRESH_TOKEN / .firebase_auth)
 *   --secret <s>           Legacy database secret (or FIREBASE_DB_AUTH) - alternative auth
 *   --url <url>            Database URL (default: tgsa-d6585 asia-southeast1)
 */

import fs from "node:fs";
import path from "node:path";
import { firebaseRequest, mintAnonymousIdToken } from "../functions/_lib/firebase.js";

function parseArgs(argv) {
  const out = {};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (!arg.startsWith("--")) continue;
    const key = arg.slice(2);
    const value = argv[i + 1];
    if (value !== undefined) {
      out[key] = value;
      i += 1;
    }
  }
  return out;
}

const args = parseArgs(process.argv.slice(2));
const project = args.project || "tgsa-d6585";
const region = args.region || "asia-southeast1";
const url =
  args.url ||
  process.env.FIREBASE_DB_URL ||
  "https://" + project + "-default-rtdb." + region + ".firebasedatabase.app";

const apiKey = args["api-key"] || process.env.FIREBASE_API_KEY || "";
let refreshToken = args["refresh-token"] || process.env.FIREBASE_AUTH_REFRESH_TOKEN || "";
if (!refreshToken) {
  const file = path.resolve(process.cwd(), ".firebase_auth");
  if (fs.existsSync(file)) refreshToken = fs.readFileSync(file, "utf8").trim();
}
const secret = args.secret || process.env.FIREBASE_DB_AUTH || "";

const env = { FIREBASE_DB_URL: url };
if (apiKey) env.FIREBASE_API_KEY = apiKey;
if (refreshToken) env.FIREBASE_AUTH_REFRESH_TOKEN = refreshToken;
if (secret) env.FIREBASE_DB_AUTH = secret;

console.log("URL   : " + url);
console.log("Auth  : " + (secret ? "database secret" : apiKey && refreshToken ? "anonymous refresh token" : "tiada"));

if (apiKey && refreshToken) {
  const token = await mintAnonymousIdToken(env);
  console.log("Token : " + (token ? "OK (" + token.slice(0, 24) + "...)" : "GAGAL"));
  if (!token) {
    console.log("      Semak: provider Anonymous diaktifkan, refresh token sah.");
    process.exit(1);
  }
}

let failed = false;

try {
  const players = await firebaseRequest(env, "GET", "/players.json");
  const count = Object.keys(players || {}).length;
  console.log("Baca  : OK, " + count + " rekod pemain");
} catch (err) {
  failed = true;
  console.log("Baca  : GAGAL - " + String(err));
}

try {
  await firebaseRequest(env, "PUT", "/players/__probe.json", {
    player: "__probe",
    status: "online",
    updatedAt: Date.now(),
  });
  console.log("Tulis : OK");
  try {
    await firebaseRequest(env, "DELETE", "/players/__probe.json");
    console.log("Padam : OK (probe dibuang)");
  } catch (err) {
    console.log("Padam : " + String(err));
  }
} catch (err) {
  failed = true;
  console.log("Tulis : GAGAL - " + String(err));
}

if (failed) {
  console.log("");
  console.log("Jika ralatnya 'Permission denied', rules belum diterbitkan.");
  console.log("Publish firebase.rules.json di Firebase console -> Realtime Database -> Rules.");
  process.exit(1);
}
console.log("");
console.log("Semua OK. Backend Pages boleh menulis ke Realtime Database.");
