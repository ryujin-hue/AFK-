#!/usr/bin/env node
/**
 * One-shot: set the Cloudflare Pages environment variables, deploy, verify.
 *
 * Usage:
 *   CLOUDFLARE_API_TOKEN=<token> CLOUDFLARE_ACCOUNT_ID=<id> \
 *     node tools/connect-pages.mjs
 *
 * It needs a Cloudflare API token with "Cloudflare Pages: Edit" permission
 * (Workers & Pages -> afk-monitor -> Settings -> API Tokens).
 */

import fs from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const PROJECT = process.env.PAGES_PROJECT || "afk-monitor";
const BRANCH = process.env.PAGES_BRANCH || "main";
const DB_URL =
  process.env.FIREBASE_DB_URL ||
  "https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app";

function readLocal(name) {
  const file = path.resolve(process.cwd(), name);
  return fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim() : "";
}

const apiKey = process.env.FIREBASE_API_KEY || "";
const refreshToken =
  process.env.FIREBASE_AUTH_REFRESH_TOKEN || readLocal(".firebase_auth");

if (!apiKey) {
  console.error("Ralat: FIREBASE_API_KEY tidak ditetapkan.");
  process.exit(1);
}
if (!refreshToken) {
  console.error("Ralat: FIREBASE_AUTH_REFRESH_TOKEN tidak ditetapkan (atau .firebase_auth hilang).");
  process.exit(1);
}
if (!process.env.CLOUDFLARE_API_TOKEN) {
  console.error("Ralat: CLOUDFLARE_API_TOKEN tidak ditetapkan.");
  process.exit(1);
}

const secrets = [
  { name: "FIREBASE_DB_URL", value: DB_URL },
  { name: "FIREBASE_API_KEY", value: apiKey },
  { name: "FIREBASE_AUTH_REFRESH_TOKEN", value: refreshToken },
];

for (const secret of secrets) {
  console.log("Set secret " + secret.name + " ...");
  const result = spawnSync(
    "npx",
    ["wrangler", "pages", "secret", "put", secret.name, "--project-name", PROJECT],
    { cwd: ROOT, input: secret.value + "\n", encoding: "utf8" }
  );
  if (result.status !== 0) {
    console.error((result.stderr || result.stdout || "").slice(-600));
    console.error("Gagal set " + secret.name);
    process.exit(1);
  }
  console.log("   OK");
}

console.log("Deploy...");
const deploy = spawnSync(
  "npx",
  [
    "wrangler",
    "pages",
    "deploy",
    "--project-name",
    PROJECT,
    "--branch",
    BRANCH,
    "--commit-dirty=true",
  ],
  { cwd: ROOT, encoding: "utf8" }
);
console.log((deploy.stdout || "").slice(-800));
if (deploy.status !== 0) {
  console.error((deploy.stderr || "").slice(-800));
  process.exit(1);
}

console.log("");
console.log("Verify https://" + PROJECT + ".pages.dev/api/status ...");
const res = await fetch("https://" + PROJECT + ".pages.dev/api/status?t=" + Date.now(), {
  headers: { accept: "application/json" },
  cache: "no-store",
});
const data = await res.json().catch(() => ({}));
console.log("backend  : " + data.backend);
console.log("effective: " + data.effective);
console.log("degraded : " + data.degraded);
console.log("pemain   : " + data.count + " (" + data.online + " online / " + data.offline + " offline)");
