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
  const google = await startMockGoogle();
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
    request: postRequest({ player: "Aiman", status: "online", durationSec: 120, duration: "2j 0m 0s", intervalMin: 10 }),
    env,
  });
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.backend, "firebase");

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
    request: postRequest({ player: "Zaki", status: "online", durationSec: 60, intervalMin: 10 }),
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
    request: postRequest({ player: "Siti", status: "online", durationSec: 60, intervalMin: 10 }),
    env,
  });
  assert.equal((await res.json()).ok, true);

  assert.equal(google.state.identities.length, 1);
  assert.equal(google.state.identities[0].payload.uid, "afk-monitor");
  assert.equal(google.state.identities[0].key, "test-web-key");
  assert.equal(google.state.tokens.length, 0);

  const call = rtdb.state.calls.find((c) => c.path.indexOf("/players/") === 0);
  assert.ok(call.header.indexOf("Bearer mock-id-") === 0);

  await rtdb.stop();
});

test("reset zeroes the session and never inherits the stored duration", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  await onRequestPost({
    request: postRequest({ player: "Hafiz", status: "online", durationSec: 5400, duration: "1j 30m 0s", startedAt: 1700000000, intervalMin: 10 }),
    env,
  });
  await onRequestPost({
    request: postRequest({ player: "Hafiz", reset: true, durationSec: 0, duration: "0j 0m 0s", sessionNonce: "1700000001", intervalMin: 10 }),
    env,
  });

  const stored = rtdb.state.data.get("Hafiz");
  assert.equal(stored.durationSec, 0);
  assert.equal(stored.duration, "0j 0m 0s");
  assert.equal(stored.startedAt, 0);
  assert.equal(stored.status, "offline");
  assert.equal(stored.sessionNonce, "1700000001");
  assert.ok(stored.history.length >= 1);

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

test("delete removes the player from Firebase", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  await onRequestPost({
    request: postRequest({ player: "Ravi", status: "online", durationSec: 10, intervalMin: 10 }),
    env,
  });
  assert.equal(rtdb.state.data.has("Ravi"), true);

  const res = await onRequestDelete({ request: deleteRequest("Ravi"), env });
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(rtdb.state.data.has("Ravi"), false);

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

  await rtdb.stop();
});

test("player names are sanitized into safe Firebase keys", async () => {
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

test("the API rejects a wrong key", async () => {
  const { rtdb, base } = await setup();
  const env = Object.assign({}, base, { FIREBASE_DB_AUTH: "test-secret" });

  const res = await onRequestPost({
    request: postRequest({ player: "Hacker", status: "online", durationSec: 5, intervalMin: 10 }, "wrong-key"),
    env,
  });
  assert.equal(res.status, 401);
  assert.equal(rtdb.state.data.size, 0);

  await rtdb.stop();
});
