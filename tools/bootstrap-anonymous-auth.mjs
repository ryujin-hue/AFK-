#!/usr/bin/env node
/**
 * Bootstrap an anonymous Firebase session for the backend.
 *
 * Requires: Identity Platform enabled with the Anonymous sign-in provider
 * (Firebase console -> Authentication -> Sign-in method -> Anonymous -> Enable).
 *
 * Usage:
 *   node tools/bootstrap-anonymous-auth.mjs --api-key <WEB-API-KEY>
 *   FIREBASE_API_KEY=<WEB-API-KEY> node tools/bootstrap-anonymous-auth.mjs
 *
 * It creates one anonymous session, proves it can talk to Realtime Database,
 * and prints the refresh token to store as FIREBASE_AUTH_REFRESH_TOKEN.
 * The refresh token renews the ID token forever, so no extra account is made.
 */

const IDENTITY = "https://identitytoolkit.googleapis.com/v1/accounts:";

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
const apiKey = args["api-key"] || process.env.FIREBASE_API_KEY;
if (!apiKey) {
  console.error("Ralat: perlukan --api-key <WEB-API-KEY> atau env FIREBASE_API_KEY.");
  process.exit(1);
}

const project = args.project || "tgsa-d6585";
const region = args.region || "asia-southeast1";
const dbUrl =
  args.url ||
  process.env.FIREBASE_DB_URL ||
  "https://" + project + "-default-rtdb." + region + ".firebasedatabase.app";

console.log("1. Mencipta sesi anonim ...");
const signUp = await fetch(IDENTITY + "signUp?key=" + encodeURIComponent(apiKey), {
  method: "POST",
  headers: { "content-type": "application/json" },
  body: JSON.stringify({ returnSecureToken: true }),
});

const signUpRaw = await signUp.text();
let signUpBody = {};
try {
  signUpBody = JSON.parse(signUpRaw);
} catch (err) {
  signUpBody = { raw: signUpRaw };
}
if (!signUp.ok || !signUpBody.idToken) {
  console.error("Gagal (HTTP " + signUp.status + "): " + (signUpRaw || "(empty body)").slice(0, 400));
  console.error("");
  console.error("Kemungkinan punca:");
  console.error("  - Identity Platform belum diaktifkan (Firebase console -> Authentication).");
  console.error("  - Provider Anonymous belum dihidupkan (Sign-in method -> Anonymous).");
  process.exit(1);
}

const idToken = String(signUpBody.idToken);
const refreshToken = String(signUpBody.refreshToken || "");
console.log("   OK. idToken diperoleh.");
console.log("   uid: " + (signUpBody.localId || "?"));

console.log("2. Uji baca /players.json dengan idToken ...");
const read = await fetch(dbUrl + "/players.json?auth=" + encodeURIComponent(idToken));
const readText = await read.text();
console.log("   HTTP " + read.status + " " + readText.slice(0, 120));

console.log("3. Uji tulis /players/__probe.json ...");
const write = await fetch(dbUrl + "/players/__probe.json?auth=" + encodeURIComponent(idToken), {
  method: "PUT",
  headers: { "content-type": "application/json" },
  body: JSON.stringify({ player: "__probe", status: "online", updatedAt: Date.now() }),
});
console.log("   HTTP " + write.status + " " + (await write.text()).slice(0, 120));

const cleanup = await fetch(dbUrl + "/players/__probe.json?auth=" + encodeURIComponent(idToken), {
  method: "DELETE",
});
console.log("4. Bersihkan probe: HTTP " + cleanup.status);

console.log("");
console.log("Simpan dua rahsia ini dalam Cloudflare Pages (Settings -> Environment variables):");
console.log("");
console.log("  FIREBASE_API_KEY          = " + apiKey);
console.log("  FIREBASE_AUTH_REFRESH_TOKEN = " + refreshToken);
console.log("");
console.log("Atau melalui CLI:");
console.log("  npx wrangler pages secret put FIREBASE_API_KEY --project-name afk-monitor");
console.log("  npx wrangler pages secret put FIREBASE_AUTH_REFRESH_TOKEN --project-name afk-monitor");
console.log("");
console.log("Kemudian deploy semula (push ke main akan trigger CI).");
