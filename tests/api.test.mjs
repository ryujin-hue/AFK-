import test, { after } from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";
import { startMockRtdb } from "./mock-rtdb.mjs";
import { startMockGoogle } from "./mock-google.mjs";
import { onRequestPost } from "../functions/api/update.js";
import { onRequestGet } from "../functions/api/status.js";
import { onRequestDelete } from "../functions/api/delete.js";

const API_SECRET = "unit-test-secret";
const RTDB_SCOPE = "https://www.googleapis.com/auth/firebase.database";

const openServers = [];
after(async () => {
  for (const server of openServers) await server.stop();
});

function makeServiceAccount() {
  const pair = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
  return {
    client_email: "afk-monitor@tgsa-d6585.iam.gserviceaccount.com",
    private_key: pair.privateKey.export({ type: "pkcs8", format: "pem" }),
    project_id: "tgsa-d6585",
  };
}

function makeKv(initial) {
  const map = new Map(Object.entries(initial || {}));
  return {
    map,
    async get(key) { return map.has(key) ? map.get(key) : null; },
    async put(key, value) { map.set(key, JSON.parse(value)); },
    async delete(key) { map.delete(key); },
    async list(opts) {
      const prefix = (opts && opts.prefix) || "";
      const keys = [];
      for (const key of map.keys()) if (key.startsWith(prefix)) keys.push({ name: key });
      return { keys, list_complete: true, cursor: null };
    },
  };
}

async function setup() {
  const rtdb = await startMockRtdb({ secret: "test-secret" });
  const google = await startMockGoogle({ onToken: (token) => rtdb.state.validTokens.add(token) });
  const base = {
    API_SECRET,
    FIREBASE_DB_URL: rtdb.url,
    FIREBASE_SERVICE_ACCOUNT: JSON.stringify(makeServiceAccount()),
    FIREBASE_OAUTH_ENDPOINT: google.url + "/token",
    FIREBASE_IDENTITY_ENDPOINT: google.url + "/identity",
  };
  openServers.push(rtdb, google);
  return { rtdb, google, base };
}

function postRequest(body, key) {
  return new Request("https://example.test/api/update", {
    method: "POST",
    headers: { "content-type": "application/json", "x-api-key": key || API_SECRET },
    body: JSON.stringify(body),
  });
}

function deleteRequest(name) {
  return new Request("https://example.test/api/delete?player=" + encodeURIComponent(name), {
    method: "DELETE",
    headers: { "x-api-key": API_SECRET },
  });
}

test("legacy database secret authenticates through the query string", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_SERVICE_ACCOUNT: "", FIREBASE_DB_AUTH: "test-secret" });

  const res = await onRequestPost({
    request: postRequest({ player: "Aiman", userId: 111222333, status: "online", durationSec: 120, duration: "2j 0m 0s", intervalMin: 10 }),
    env,
  });
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.backend, "firebase");
  assert.equal(body.key, "111222333");

  const call = rtdb.state.calls.find((c) => c.path.indexOf("/players/") === 0);
  assert.ok(call);
  assert.ok(call.query.indexOf("auth=test-secret") !== -1);

  const status = await onRequestGet({ env });
  const data = await status.json();
  assert.equal(data.count, 1);
  assert.equal(data.players[0].player, "Aiman");
  assert.equal(data.effective, "firebase");
  assert.equal(data.degraded, false);

  await rtdb.stop();
});

test("service account alone mints an OAuth2 access token", async () => {
  const { rtdb, google, base } = await setup();

  const res = await onRequestPost({
    request: postRequest({ player: "Zaki", userId: 444, status: "online", durationSec: 60, intervalMin: 10 }),
    env: base,
  });
  assert.equal((await res.json()).ok, true);

  assert.equal(google.state.tokens.length, 1);
  assert.equal(google.state.tokens[0].payload.scope, RTDB_SCOPE);
  assert.equal(google.state.tokens[0].grant, "urn:ietf:params:oauth:grant-type:jwt-bearer");
  assert.equal(google.state.identities.length, 0);

  const call = rtdb.state.calls.find((c) => c.path.indexOf("/players/") === 0);
  assert.ok(call.header.indexOf("Bearer ya29.") === 0);

  await rtdb.stop();
});

test("service account plus API key mints an ID token so the rules still apply", async () => {
  const { rtdb, google, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_API_KEY: "test-web-key" });

  const res = await onRequestPost({
    request: postRequest({ player: "Siti", userId: 555, status: "online", durationSec: 60, intervalMin: 10 }),
    env,
  });
  assert.equal((await res.json()).ok, true);

  assert.equal(google.state.identities.length, 1);
  assert.equal(google.state.identities[0].payload.uid, "afk-monitor");
  assert.equal(google.state.identities[0].key, "test-web-key");
  assert.equal(google.state.tokens.length, 0);

  const call = rtdb.state.calls.find((c) => c.path.indexOf("/players/") === 0);
  assert.ok(call.query.indexOf("auth=mock-id-") !== -1);
  assert.equal(call.header, "");

  await rtdb.stop();
});

test("an anonymous refresh token renews the ID token without a service account", async () => {
  const { rtdb, google, base } = await setup();
  const env = Object.assign({}, base, {
    FIREBASE_SERVICE_ACCOUNT: "",
    FIREBASE_API_KEY: "test-web-key",
    FIREBASE_AUTH_REFRESH_TOKEN: "mock-refresh-token",
    FIREBASE_SECURETOKEN_ENDPOINT: google.url + "/refresh",
  });

  const res = await onRequestPost({
    request: postRequest({ player: "Anon", userId: 4242, status: "online", durationSec: 30, intervalMin: 10 }),
    env,
  });
  assert.equal((await res.json()).ok, true);

  assert.equal(google.state.refreshes.length, 1);
  assert.equal(google.state.refreshes[0].refreshToken, "mock-refresh-token");
  assert.equal(google.state.refreshes[0].grant, "refresh_token");
  assert.equal(google.state.tokens.length, 0);
  assert.equal(google.state.identities.length, 0);

  const call = rtdb.state.calls.find((c) => c.path.indexOf("/players/") === 0);
  assert.ok(call.query.indexOf("auth=mock-anon-id-") !== -1);
  assert.equal(call.header, "");

  await rtdb.stop();
});

test("records are keyed by the Roblox user id", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  await onRequestPost({
    request: postRequest({ player: "Hafiz", userId: 9653685660, status: "online", durationSec: 90, intervalMin: 10 }),
    env,
  });

  assert.equal(rtdb.state.data.has("9653685660"), true);
  assert.equal(rtdb.state.data.has("Hafiz"), false);
  assert.equal(rtdb.state.data.get("9653685660").player, "Hafiz");
  assert.equal(rtdb.state.data.get("9653685660").key, "9653685660");

  await rtdb.stop();
});

test("the sanitized player name is only a fallback when the user id is missing", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  await onRequestPost({
    request: postRequest({ player: "Bad.Name#1[2]/x", status: "online", durationSec: 5, intervalMin: 10 }),
    env,
  });

  assert.equal(rtdb.state.data.has("Bad_Name_1_2__x"), true);
  assert.equal(rtdb.state.data.get("Bad_Name_1_2__x").player, "Bad.Name#1[2]/x");

  await rtdb.stop();
});

test("reset zeroes the session, restarts the anchor and clears the gains", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  await onRequestPost({
    request: postRequest({
      player: "Hafiz", userId: 777, status: "online", durationSec: 5400, duration: "1j 30m 0s",
      startedAt: 1700000000, statGains: "Level: 10 (+2)", intervalMin: 10,
    }),
    env,
  });

  await onRequestPost({
    request: postRequest({
      player: "Hafiz", userId: 777, status: "offline", reason: "Reset sesi", reset: true,
      durationSec: 0, duration: "0j 0m 0s", sessionNonce: "1700000001", statGains: "Level: 10 (+2)", intervalMin: 10,
    }),
    env,
  });

  const stored = rtdb.state.data.get("777");
  assert.equal(stored.durationSec, 0);
  assert.equal(stored.duration, "0j 0m 0s");
  assert.equal(stored.statGains, "");
  assert.equal(stored.status, "offline");
  assert.equal(stored.sessionNonce, "1700000001");
  assert.equal(stored.history.length, 1);
  assert.ok(stored.endedAt > 0);
  assert.ok(Math.abs(stored.startedAt - Math.floor(Date.now() / 1000)) <= 10);

  await rtdb.stop();
});

test("durationSec 0 is honoured and never inherits the stored duration", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  await onRequestPost({
    request: postRequest({ player: "Ravi", userId: 888, status: "online", durationSec: 3600, duration: "1j 0m 0s", statGains: "Coins: 5 (+1)", intervalMin: 10 }),
    env,
  });
  await onRequestPost({
    request: postRequest({ player: "Ravi", userId: 888, status: "online", durationSec: 0, duration: "0j 0m 0s", intervalMin: 10 }),
    env,
  });

  const stored = rtdb.state.data.get("888");
  assert.equal(stored.durationSec, 0);
  assert.equal(stored.duration, "0j 0m 0s");
  assert.equal(stored.statGains, "");

  await rtdb.stop();
});

test("a Firebase outage degrades to KV instead of taking the dashboard down", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, {
    FIREBASE_DB_AUTH: "test-secret",
    AFK_KV: makeKv({
      "player:Lina": { player: "Lina", status: "offline", durationSec: 60, updatedAt: Date.now(), intervalMin: 10 },
    }),
  });

  rtdb.setFail(500);
  const res = await onRequestGet({ env });
  const data = await res.json();

  assert.equal(data.ok, true);
  assert.equal(data.backend, "firebase");
  assert.equal(data.effective, "cloudflare-kv");
  assert.equal(data.degraded, true);
  assert.ok(data.lastError);
  assert.equal(data.players[0].player, "Lina");

  await rtdb.stop();
});

test("FIREBASE_STRICT turns the outage into an error instead of a silent fallback", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, {
    FIREBASE_DB_AUTH: "test-secret",
    FIREBASE_STRICT: "true",
    AFK_KV: makeKv({
      "player:Lina": { player: "Lina", status: "offline", durationSec: 60, updatedAt: Date.now(), intervalMin: 10 },
    }),
  });

  rtdb.setFail(500);
  const res = await onRequestGet({ env });
  const data = await res.json();

  assert.equal(res.status, 502);
  assert.equal(data.ok, false);
  assert.equal(data.players.length, 0);

  await rtdb.stop();
});

test("delete resolves a player name to the canonical user id key", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  await onRequestPost({
    request: postRequest({ player: "Ravi", userId: 999, status: "online", durationSec: 10, intervalMin: 10 }),
    env,
  });
  assert.equal(rtdb.state.data.has("999"), true);

  const res = await onRequestDelete({ request: deleteRequest("Ravi"), env });
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.key, "999");
  assert.equal(rtdb.state.data.has("999"), false);

  await rtdb.stop();
});

test("records older than 24 hours are dropped and online records sort first", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  rtdb.seed("Lama", { player: "Lama", status: "online", updatedAt: Date.now() - 48 * 3600 * 1000, intervalMin: 10 });
  rtdb.seed("Offline", { player: "Offline", status: "offline", updatedAt: Date.now(), intervalMin: 10 });
  rtdb.seed("Online", { player: "Online", status: "online", updatedAt: Date.now(), intervalMin: 10 });

  const res = await onRequestGet({ env });
  const data = await res.json();

  assert.equal(data.expired, 1);
  assert.equal(data.count, 2);
  assert.equal(data.players[0].player, "Online");
  assert.equal(data.online, 1);
  assert.equal(data.offline, 1);
  assert.equal(res.headers.get("cache-control"), "no-store, no-cache, must-revalidate");

  await rtdb.stop();
});

test("the API rejects a wrong key", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  const res = await onRequestPost({
    request: postRequest({ player: "Hacker", userId: 1, status: "online", durationSec: 5, intervalMin: 10 }, "wrong-key"),
    env,
  });
  assert.equal(res.status, 401);
  assert.equal(rtdb.state.data.size, 0);

  await rtdb.stop();
});
