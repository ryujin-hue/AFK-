import test from "node:test";
import assert from "node:assert/strict";

import { onRequestPost, onRequest as updateRequest } from "../functions/api/update.js";
import { onRequestGet, onRequest as statusRequest } from "../functions/api/status.js";
import { onRequestDelete, onRequest as deleteRequest } from "../functions/api/delete.js";

/**
 * v4.1 API tests. The Firebase Realtime Database REST endpoint is replaced by
 * an in-memory tree, so these run offline with `npm test`.
 */

const DB_BASE = "https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app";
const ENV = { API_SECRET: "unit-test-secret", FIREBASE_DB_AUTH: "db-secret" };
const realFetch = globalThis.fetch;

function mockFirebase() {
  const tree = {};
  let writes = 0;
  let fail = false;

  const getPath = (path) => {
    let cur = tree;
    for (const part of path.split("/")) {
      if (cur == null || typeof cur !== "object") return undefined;
      cur = cur[part];
    }
    return cur;
  };
  const putPath = (path, value) => {
    const parts = path.split("/");
    let cur = tree;
    for (let i = 0; i < parts.length - 1; i += 1) {
      if (typeof cur[parts[i]] !== "object" || cur[parts[i]] === null) cur[parts[i]] = {};
      cur = cur[parts[i]];
    }
    const last = parts[parts.length - 1];
    if (value === undefined) delete cur[last];
    else cur[last] = value;
  };

  globalThis.fetch = async (url, opts = {}) => {
    if (fail) return new Response("down", { status: 503 });
    const u = new URL(url);
    assert.equal(u.origin, DB_BASE);
    const path = u.pathname.replace(/^\/|\.json$/g, "");
    const method = opts.method || "GET";
    const auth = u.searchParams.get("auth");
    if (auth && auth !== "db-secret") return new Response("Permission denied", { status: 401 });
    if (method !== "GET" && auth !== "db-secret") return new Response("Permission denied", { status: 401 });

    if (method === "GET") {
      const val = getPath(path);
      return new Response(val === undefined ? "null" : JSON.stringify(val), { status: 200 });
    }
    if (method === "PUT") {
      putPath(path, JSON.parse(opts.body || "null"));
      writes += 1;
      return new Response(u.searchParams.get("print") === "silent" ? "" : "null", { status: 200 });
    }
    if (method === "DELETE") {
      putPath(path, undefined);
      return new Response("null", { status: 200 });
    }
    return new Response("bad method", { status: 405 });
  };

  return {
    getPath,
    putPath,
    writes: () => writes,
    setFail: (v) => { fail = v; },
    restore: () => { globalThis.fetch = realFetch; }
  };
}

function call(fn, method, body, key, query = "", env = ENV) {
  const headers = {};
  if (key) headers["x-api-key"] = key;
  const request = new Request("https://afk.pages.dev/api/x" + query, {
    method,
    headers,
    body: body === undefined ? undefined : (typeof body === "string" ? body : JSON.stringify(body))
  });
  return fn({ request, env });
}

function payload(over = {}) {
  return Object.assign({
    player: "Aina", userId: 123, game: "Blox Fruits", type: "RPG / Grinding", creator: "Gamer",
    placeId: 2753915549, gameId: 994732206, jobId: "job-1", gameIcon: "https://x/icon.png",
    status: "online", durationSec: 0, reset: false, sessionNonce: "n1",
    pingMs: 82, fps: 59, antiAfkCount: 0, lastAntiAfkAt: 0, lastAntiAfkStatus: "",
    autoClick: false, autoClickDelay: 0.5, batterySaver: false,
    cctvActive: false, cctvTarget: "", cctvMode: "server", standbyReason: "", disconnectReason: "",
    stats: "Level: 2400 | Beli: 120", gains: { Beli: 15 },
    sessionLimitMin: 0, sessionLimitReached: false,
    daily: { date: "2026-12-20", seconds: 10, reports: 0, antiAfk: 0, disconnects: 0 },
    reportIntervalSec: 600, report: false
  }, over);
}

const post = (body, key = ENV.API_SECRET, env = ENV) => call(onRequestPost, "POST", body, key, "", env);
const getStatus = () => call(onRequestGet, "GET", undefined, undefined, "");
const del = (name, key = ENV.API_SECRET) => call(onRequestDelete, "DELETE", undefined, key, "?player=" + encodeURIComponent(name));

test("auth, validation and method guards", async () => {
  const fb = mockFirebase();
  try {
    assert.equal((await post(payload(), "wrong")).status, 401);
    assert.equal((await post("{bad")).status, 400);
    assert.equal((await post({})).status, 400);
    assert.equal((await post(payload(), ENV.API_SECRET, { API_SECRET: "unit-test-secret" })).status, 500);
    assert.equal((await call(updateRequest, "GET", undefined, undefined)).status, 405);
    assert.equal((await call(statusRequest, "POST", undefined, undefined)).status, 405);
    assert.equal((await call(deleteRequest, "GET", undefined, undefined)).status, 405);
  } finally {
    fb.restore();
  }
});

test("update creates the record, keeps zero values and trims history to 12", async () => {
  const fb = mockFirebase();
  try {
    const res = await post(payload());
    const body = await res.json();
    assert.equal(res.status, 200);
    assert.equal(body.ok, true);
    assert.equal(body.key, "Aina");
    assert.equal(res.headers.get("cache-control"), "no-store");

    let rec = fb.getPath("players/Aina");
    assert.equal(rec.status, "online");
    assert.equal(rec.durationSec, 0);
    assert.equal(rec.reset, false);
    assert.equal(rec.pingMs, 82);
    assert.equal(rec.fps, 59);
    assert.equal(rec.history.length, 1);
    assert.equal(rec.gains.Beli, 15);
    assert.equal(fb.getPath("events").length, 1);
    assert.equal(fb.getPath("events")[0].type, "start");

    await post(payload({ pingMs: 0, fps: 0, durationSec: 0, antiAfkCount: 0 }));
    rec = fb.getPath("players/Aina");
    assert.equal(rec.pingMs, 0);
    assert.equal(rec.fps, 0);
    assert.equal(rec.durationSec, 0);

    for (let i = 0; i < 15; i += 1) {
      await post(payload({ pingMs: 50 + i, fps: 40 + i, sessionNonce: "n1" }));
    }
    rec = fb.getPath("players/Aina");
    assert.equal(rec.history.length, 12);
    assert.equal(rec.history[0].pingMs, 53);
    assert.equal(rec.history[11].pingMs, 64);
  } finally {
    fb.restore();
  }
});

test("report=true advances the watchdog clock; an overdue report marks degraded", async () => {
  const fb = mockFirebase();
  try {
    await post(payload({ sessionNonce: "n1" }));
    await post(payload({ sessionNonce: "n1", report: true }));
    let rec = fb.getPath("players/Aina");
    assert.equal(rec.reportCount, 1);
    assert.ok(rec.lastReportAt > 0);
    assert.equal(rec.nextReportAt, rec.lastReportAt + 600000);

    rec.lastReportAt = Date.now() - 900000;
    rec.nextReportAt = rec.lastReportAt + 600000;
    rec.watchdog = "ok";
    rec.status = "online";
    fb.putPath("players/Aina", rec);

    await post(payload({ sessionNonce: "n1" }));
    rec = fb.getPath("players/Aina");
    assert.equal(rec.watchdog, "degraded");
    assert.ok(fb.getPath("events").some((e) => e.type === "degraded"));

    await post(payload({ sessionNonce: "n1", report: true }));
    assert.equal(fb.getPath("players/Aina").watchdog, "ok");
  } finally {
    fb.restore();
  }
});

test("standby, online and offline transitions create events and clear reasons", async () => {
  const fb = mockFirebase();
  try {
    await post(payload({ sessionNonce: "n1" }));
    await post(payload({ status: "standby", standbyReason: "CCTV: sasaran Budak tidak aktif", sessionNonce: "n1" }));
    let rec = fb.getPath("players/Aina");
    assert.equal(rec.status, "standby");
    assert.ok(rec.standbyReason.startsWith("CCTV"));
    assert.ok(fb.getPath("events").some((e) => e.type === "standby" && e.level === "warn"));

    await post(payload({ status: "online", sessionNonce: "n1" }));
    rec = fb.getPath("players/Aina");
    assert.equal(rec.status, "online");
    assert.equal(rec.standbyReason, "");
    assert.ok(fb.getPath("events").some((e) => e.type === "online"));

    await post(payload({ status: "offline", durationSec: 3600, sessionNonce: "n1" }));
    assert.equal(fb.getPath("players/Aina").status, "offline");
    assert.ok(fb.getPath("events").some((e) => e.type === "offline" && e.level === "crit"));
  } finally {
    fb.restore();
  }
});

test("reset snaps duration to 0, clears the flag, and a new nonce logs a session event", async () => {
  const fb = mockFirebase();
  try {
    await post(payload({ durationSec: 300, sessionNonce: "n1" }));
    await post(payload({ reset: true, durationSec: 0, sessionNonce: "n2" }));
    let rec = fb.getPath("players/Aina");
    assert.equal(rec.reset, true);
    assert.equal(rec.durationSec, 0);
    assert.equal(rec.sessionNonce, "n2");
    assert.ok(fb.getPath("events").some((e) => e.type === "reset"));

    await post(payload({ reset: false, durationSec: 5, sessionNonce: "n2" }));
    rec = fb.getPath("players/Aina");
    assert.equal(rec.reset, false);
    assert.equal(rec.durationSec, 5);

    await post(payload({ durationSec: 8, sessionNonce: "n3" }));
    assert.ok(fb.getPath("events").some((e) => e.type === "session"));
  } finally {
    fb.restore();
  }
});

test("five disconnect reasons are kept, deduplicated, and session limits log once", async () => {
  const fb = mockFirebase();
  try {
    await post(payload({ sessionNonce: "n1" }));
    const reasons = ["Kicked: idle", "Lost connection", "Server shutdown", "Timed out", "Removed from game", "Ban message"];
    for (const reason of reasons) {
      await post(payload({ disconnectReason: reason, status: "online", sessionNonce: "n1" }));
    }
    await post(payload({ disconnectReason: "Ban message", status: "online", sessionNonce: "n1" }));
    const rec = fb.getPath("players/Aina");
    assert.equal(rec.disconnectReasons.length, 5);
    assert.equal(rec.disconnectReasons[0].reason, "Ban message");
    assert.equal(rec.disconnectReasons[4].reason, "Lost connection");
    assert.equal(rec.disconnectReason, "Ban message");

    await post(payload({ sessionLimitMin: 60, sessionLimitReached: true, status: "offline", durationSec: 3600, sessionNonce: "n1" }));
    const rec2 = fb.getPath("players/Aina");
    assert.equal(rec2.sessionLimitMin, 60);
    assert.equal(rec2.sessionLimitSec, 3600);
    assert.equal(rec2.sessionLimitReached, true);
    assert.ok(fb.getPath("events").some((e) => e.type === "sessionlimit" && e.level === "crit"));
  } finally {
    fb.restore();
  }
});

test("events are trimmed to the last 20", async () => {
  const fb = mockFirebase();
  try {
    await post(payload({ sessionNonce: "n1" }));
    for (let i = 0; i < 30; i += 1) {
      await post(payload({ status: i % 2 ? "online" : "standby", standbyReason: "CCTV", sessionNonce: "n1" }));
    }
    const events = fb.getPath("events");
    assert.equal(events.length, 20);
    for (let i = 1; i < events.length; i += 1) assert.ok(events[i].at >= events[i - 1].at);
  } finally {
    fb.restore();
  }
});

test("status returns sorted players, newest events, history and no-store", async () => {
  const fb = mockFirebase();
  try {
    await post(payload({ player: "Aina", userId: 111, pingMs: 82, sessionNonce: "n1" }));
    await post(payload({ player: "Ryujin", userId: 222, game: "Fisch", pingMs: 120, fps: 30, sessionNonce: "m1", report: true }));
    const res = await getStatus();
    const body = await res.json();
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("cache-control"), "no-store");
    assert.equal(body.ok, true);
    assert.equal(body.count, 2);
    assert.ok(body.players[0].updatedAt >= body.players[1].updatedAt);
    assert.ok(body.players[0].history.length >= 1);
    assert.ok(body.events.length > 0);
    assert.ok(body.events[0].at >= body.events[body.events.length - 1].at);
    assert.equal(typeof body.serverTime, "number");
    assert.ok(body.players.some((p) => p.player === "Ryujin" && p.pingMs === 120 && p.game === "Fisch"));
  } finally {
    fb.restore();
  }
});

test("delete requires the key, returns 404 for unknown players, and logs an event", async () => {
  const fb = mockFirebase();
  try {
    await post(payload({ player: "Aina", sessionNonce: "n1" }));
    await post(payload({ player: "Ryujin", userId: 456, sessionNonce: "m1" }));

    assert.equal((await del("Aina", "wrong")).status, 401);
    assert.equal((await del("TiadaSesiapa")).status, 404);

    const res = await del("Ryujin");
    const body = await res.json();
    assert.equal(res.status, 200);
    assert.equal(body.ok, true);
    assert.equal(body.deleted, "Ryujin");
    assert.equal(fb.getPath("players/Ryujin"), undefined);
    assert.ok(fb.getPath("players/Aina"));
    assert.ok(fb.getPath("events").some((e) => e.type === "delete"));
  } finally {
    fb.restore();
  }
});

test("a Firebase outage returns 502 for update and status", async () => {
  const fb = mockFirebase();
  try {
    fb.setFail(true);
    assert.equal((await post(payload({ player: "Down" }))).status, 502);
    const res = await getStatus();
    assert.equal(res.status, 502);
    const body = await res.json();
    assert.equal(body.ok, false);
    assert.deepEqual(body.players, []);
  } finally {
    fb.restore();
  }
});
