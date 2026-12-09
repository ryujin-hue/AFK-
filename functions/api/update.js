/**
 * POST /api/update
 * Header: x-api-key: <API_SECRET>
 *
 * Body: {
 *   player, userId, avatarUrl, gameIconUrl, status, reason, intervalMin,
 *   game, type, duration, durationSec, ping, pingMs, fps, serverPlayers,
 *   serverMaxPlayers, antiAfk, autoClick, autoRejoin, stats, statGains,
 *   lastDisconnect, disconnects, reset, placeId, gameId
 * }
 *
 * status     : "online" | "offline". "offline" freezes the record and stamps endedAt.
 * reason     : why the client went offline (kick, disconnect, manual stop...).
 * durationSec: session length in seconds. 0 is a valid value (session reset) and is
 *              NEVER replaced by a previously stored duration.
 * reset      : true when the user pressed Reset - the record is zeroed and closed.
 *
 * Records live in KV under "player:<name>" with a 24h TTL, and every player is
 * also registered in "index:players" so a new card shows up immediately.
 */

const KV_PREFIX = "player:";
const INDEX_KEY = "index:players";
const HISTORY_MAX = 10;
const TTL_SECONDS = 86400;

const json = (body, status) =>
  new Response(JSON.stringify(body), {
    status: status || 200,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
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

/* Only trust image URLs from Roblox CDNs. */
const safeImageUrl = (value) => {
  const url = String(value == null ? "" : value).trim();
  if (!url) return "";
  if (!/^https:\/\//i.test(url)) return "";
  if (!/(thumbnails\.roblox\.com|tr\.rbxcdn\.com|www\.roblox\.com|rbxcdn\.com)/i.test(url)) return "";
  return url.slice(0, 500);
};

async function readIndex(env) {
  try {
    const data = await env.AFK_KV.get(INDEX_KEY, "json");
    if (!Array.isArray(data)) return [];
    return data.filter((entry) => entry && typeof entry.name === "string");
  } catch (err) {
    return [];
  }
}

async function writeIndex(env, entries) {
  await env.AFK_KV.put(INDEX_KEY, JSON.stringify(entries), {
    expirationTtl: TTL_SECONDS,
  });
}

export async function onRequestPost(context) {
  const { request, env } = context;

  if (!env.AFK_KV) {
    return json({ ok: false, error: "KV binding AFK_KV is missing." }, 500);
  }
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

  const key = KV_PREFIX + player;
  const now = Date.now();
  const isReset = payload.reset === true || payload.reset === "true";

  let previous = null;
  try {
    previous = await env.AFK_KV.get(key, "json");
  } catch (err) {
    previous = null;
  }

  const status = isReset ? "offline" : payload.status === "offline" ? "offline" : "online";
  const reason = cleanText(payload.reason, "", 200);

  /* durationSec 0 is meaningful (reset) - never fall back to the stored value. */
  let durationSec = Math.max(0, Math.floor(toNumber(payload.durationSec, 0)));
  let duration = cleanText(payload.duration, "0j 0m 0s", 32);
  let startedAt = toNumber(payload.startedAt, 0);

  if (isReset) {
    durationSec = 0;
    duration = "0j 0m 0s";
    startedAt = 0;
  } else if (payload.durationSec === undefined || payload.durationSec === null) {
    /* Older clients do not send durationSec: keep whatever was stored. */
    durationSec = previous && typeof previous.durationSec === "number" ? previous.durationSec : 0;
    duration = previous && previous.duration ? previous.duration : duration;
    startedAt = previous && previous.startedAt ? previous.startedAt : startedAt;
  }

  let history = [];
  if (previous && Array.isArray(previous.history)) {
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
    statGains: cleanText(payload.statGains, "", 400),
    lastDisconnect: cleanText(payload.lastDisconnect, "", 240),
    disconnects: Math.max(0, Math.floor(toNumber(payload.disconnects, 0))),
    reset: isReset,
    placeId: toNumber(payload.placeId, 0),
    gameId: toNumber(payload.gameId, 0),
    updatedAt: now,
    endedAt: status === "offline" ? now : 0,
    history,
  };

  /* Jimpat write KV jika tiada apa-apa yang berubah (hemat 1,000 write/hari). */
  if (previous && !isReset) {
    const same =
      previous.status === record.status &&
      previous.reason === record.reason &&
      previous.durationSec === record.durationSec &&
      previous.pingMs === record.pingMs &&
      previous.fps === record.fps &&
      previous.antiAfk === record.antiAfk;
    if (same) {
      previous.updatedAt = now;
      previous.history = history;
      return json({
        ok: true,
        player,
        status,
        updatedAt: now,
        skipped: true,
        note: "Tiada perubahan - write KV dilangkau.",
      });
    }
  }

  try {
    await env.AFK_KV.put(key, JSON.stringify(record), {
      expirationTtl: TTL_SECONDS,
    });
  } catch (err) {
    return json({ ok: false, error: "Failed to write to KV: " + String(err) }, 500);
  }

  try {
    const index = await readIndex(env);
    const fresh = index.filter(
      (entry) => entry.name !== player && Number(entry.updatedAt || 0) > now - TTL_SECONDS * 1000
    );
    fresh.push({ name: player, updatedAt: now });
    await writeIndex(env, fresh);
  } catch (err) {
    /* The index is only an accelerator: the KV key list still works without it. */
  }

  return json({
    ok: true,
    player,
    status,
    reset: isReset,
    updatedAt: now,
    endedAt: record.endedAt,
    historySize: history.length,
  });
}

export async function onRequest(context) {
  if (context.request.method === "POST") {
    return onRequestPost(context);
  }
  return json({ ok: false, error: "Use POST for this endpoint." }, 405);
}
