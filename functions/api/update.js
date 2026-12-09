/**
 * POST /api/update
 * Header: x-api-key: <API_SECRET>
 *
 * Body: {
 *   player, userId, displayName, avatarUrl, gameIconUrl, status, reason,
 *   intervalMin, game, type, duration, durationSec, startedAt, ping, pingMs,
 *   fps, serverPlayers, serverMaxPlayers, antiAfk, autoClick, autoRejoin,
 *   stats, statGains, lastDisconnect, disconnects, reset, sessionNonce,
 *   placeId, gameId
 * }
 *
 * Storage: Firebase Realtime Database (Spark plan) under /players/<key>.json,
 * where <key> is the canonical Roblox user id and the sanitized player name
 * is only used when the client cannot report a user id.
 *
 * The record is read first, then patched, so a "reset" can zero the session
 * without inheriting the previous duration.
 */

import { backendName, canonicalKey, readPlayer, writePlayer } from "../_lib/store.js";

const HISTORY_MAX = 10;

const json = (body, status) =>
  new Response(JSON.stringify(body), {
    status: status || 200,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store, no-cache, must-revalidate",
    },
  });

const toNumber = (value, fallback) => {
  const n = Number(value);
  return Number.isFinite(n) ? n : fallback;
};

const cleanText = (value, fallback, maxLength) => {
  const text = String(value == null ? "" : value).trim();
  if (!text) return fallback;
  return text.slice(0, maxLength || 200);
};

const safeImageUrl = (value) => {
  const url = String(value == null ? "" : value).trim();
  if (!url) return "";
  if (!/^https:\/\//i.test(url)) return "";
  if (!/(thumbnails\.roblox\.com|tr\.rbxcdn\.com|www\.roblox\.com|rbxcdn\.com)/i.test(url)) return "";
  return url.slice(0, 300);
};

export async function onRequestPost(context) {
  const { request, env } = context;

  if (!env.API_SECRET) {
    return json({ ok: false, error: "API_SECRET is not set." }, 500);
  }

  const apiKey = request.headers.get("x-api-key");
  if (!apiKey || apiKey !== env.API_SECRET) {
    return json({ ok: false, error: "Invalid API key." }, 401);
  }

  let payload;
  try {
    payload = await request.json();
  } catch (err) {
    return json({ ok: false, error: "Body is not valid JSON." }, 400);
  }
  if (!payload || typeof payload !== "object") {
    return json({ ok: false, error: "Empty payload." }, 400);
  }

  const player = cleanText(payload.player, "", 64);
  if (!player) {
    return json({ ok: false, error: "Field 'player' is required." }, 400);
  }

  /* Canonical key: the Roblox user id when the client knows it, the sanitized
     player name only as a fallback. */
  const key = canonicalKey(payload.userId, player);
  const now = Date.now();
  const nowSec = Math.floor(now / 1000);

  const isReset = payload.reset === true || payload.reset === "true";
  const hasDuration = payload.durationSec !== undefined && payload.durationSec !== null;
  /* durationSec === 0 is a real value (a fresh or reset session), never a
     "missing" value, so it must never fall back to the stored duration. */
  const zeroSession = isReset || (hasDuration && Math.floor(toNumber(payload.durationSec, -1)) === 0);

  let previous = null;
  try {
    previous = await readPlayer(env, key);
  } catch (err) {
    return json({ ok: false, error: "Read failed: " + String(err) }, 502);
  }

  const status = payload.status === "offline" ? "offline" : "online";
  const reason = cleanText(payload.reason, "", 200);

  let durationSec = Math.max(0, Math.floor(toNumber(payload.durationSec, 0)));
  let duration = cleanText(payload.duration, "0j 0m 0s", 32);
  let startedAt = toNumber(payload.startedAt, 0);
  let statGains = cleanText(payload.statGains, "", 400);
  let history = [];

  if (zeroSession) {
    /* New or reset session: zero the clock, clear the gains, restart the
       rolling history and anchor the session to right now. */
    durationSec = 0;
    duration = "0j 0m 0s";
    startedAt = nowSec;
    statGains = "";
  } else if (!hasDuration) {
    durationSec = previous && typeof previous.durationSec === "number" ? previous.durationSec : 0;
    duration = previous && previous.duration ? previous.duration : duration;
    startedAt = previous && previous.startedAt ? previous.startedAt : startedAt;
    statGains = previous && previous.statGains ? previous.statGains : statGains;
  }

  if (!zeroSession && previous && Array.isArray(previous.history)) {
    history = previous.history;
  }

  const pingMs = toNumber(payload.pingMs, toNumber(payload.ping, -1));
  const fps = toNumber(payload.fps, 0);

  history.push({ pingMs, fps, updatedAt: now });
  if (history.length > HISTORY_MAX) {
    history = history.slice(history.length - HISTORY_MAX);
  }

  const record = {
    player,
    key,
    userId: toNumber(payload.userId, 0),
    displayName: cleanText(payload.displayName, player, 64),
    avatarUrl: safeImageUrl(payload.avatarUrl),
    gameIconUrl: safeImageUrl(payload.gameIconUrl),
    status,
    reason,
    intervalMin: Math.max(1, Math.floor(toNumber(payload.intervalMin, 10))),
    game: cleanText(payload.game, "Unknown game", 96),
    type: cleanText(payload.type, "Umum / Lain-lain", 48),
    duration,
    durationSec,
    startedAt: startedAt > 0 ? Math.floor(startedAt) : 0,
    ping: pingMs,
    pingMs,
    fps,
    serverPlayers: toNumber(payload.serverPlayers, 0),
    serverMaxPlayers: toNumber(payload.serverMaxPlayers, 0),
    antiAfk: toNumber(payload.antiAfk, 0),
    autoClick: Boolean(payload.autoClick),
    autoRejoin: Boolean(payload.autoRejoin),
    stats: cleanText(payload.stats, "", 400),
    statGains,
    lastDisconnect: cleanText(payload.lastDisconnect, "", 240),
    disconnects: Math.max(0, Math.floor(toNumber(payload.disconnects, 0))),
    reset: isReset,
    sessionNonce: cleanText(payload.sessionNonce, "", 40),
    placeId: toNumber(payload.placeId, 0),
    gameId: toNumber(payload.gameId, 0),
    updatedAt: now,
    endedAt: status === "offline" ? now : 0,
    history,
  };

  /* Skip the write when nothing changed - protects write budgets. */
  if (previous && !zeroSession) {
    const same =
      previous.status === record.status &&
      previous.reason === record.reason &&
      previous.durationSec === record.durationSec &&
      previous.pingMs === record.pingMs &&
      previous.fps === record.fps &&
      previous.antiAfk === record.antiAfk;
    if (same) {
      return json({
        ok: true,
        player,
        key,
        status,
        updatedAt: now,
        skipped: true,
        backend: backendName(env),
      });
    }
  }

  try {
    await writePlayer(env, key, record);
  } catch (err) {
    return json({ ok: false, error: "Write failed: " + String(err) }, 502);
  }

  return json({
    ok: true,
    player,
    key,
    status,
    reset: isReset,
    updatedAt: now,
    endedAt: record.endedAt,
    historySize: history.length,
    backend: backendName(env),
  });
}

export async function onRequest(context) {
  if (context.request.method === "POST") {
    return onRequestPost(context);
  }
  return json({ ok: false, error: "Use POST for this endpoint." }, 405);
}
