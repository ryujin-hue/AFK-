/**
 * POST /api/update
 * Header: x-api-key: <API_SECRET>
 * Body: {
 *   player, userId, game, gameType, type, duration, startedAt,
 *   ping, pingMs, antiAfk, autoClick, stats, extra, placeId, gameId
 * }
 *
 * startedAt  : unix timestamp (seconds) when the AFK session started -> the
 *              dashboard derives the live duration from it, no client clock needed.
 * gameType   : machine key for the detected genre ("rpg", "simulator", ...).
 * extra      : game-specific stats (level, coins, ...) shown as chips.
 *
 * Records live in KV under "player:<name>" with a 24h TTL, and every player is
 * also registered in "index:players" so the dashboard shows new players at once
 * instead of waiting for the (edge-cached) KV key list.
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

/* Game-specific stats are an arbitrary key/value map: keep it small and flat. */
function sanitizeExtra(extra) {
  if (!extra || typeof extra !== "object" || Array.isArray(extra)) return {};
  const out = {};
  let count = 0;
  for (const key of Object.keys(extra)) {
    if (count >= 8) break;
    const name = cleanText(key, "", 32);
    if (!name) continue;
    const value = extra[key];
    const raw =
      typeof value === "number" || typeof value === "boolean"
        ? String(value)
        : cleanText(value, "", 40);
    if (!raw) continue;
    out[name] = raw;
    count += 1;
  }
  return out;
}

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
  const startedAt = toNumber(payload.startedAt, 0);

  let history = [];
  try {
    const existing = await env.AFK_KV.get(key, "json");
    if (existing && Array.isArray(existing.history)) {
      history = existing.history;
    }
  } catch (err) {
    history = [];
  }

  const pingMs = toNumber(payload.pingMs, toNumber(payload.ping, -1));

  history.push({ pingMs, updatedAt: now });
  if (history.length > HISTORY_MAX) {
    history = history.slice(history.length - HISTORY_MAX);
  }

  const record = {
    player,
    userId: toNumber(payload.userId, 0),
    game: cleanText(payload.game, "Unknown game", 80),
    gameType: cleanText(payload.gameType, "other", 32),
    type: cleanText(payload.type, "Other", 48),
    duration: cleanText(payload.duration, "0h 00m 00s", 32),
    startedAt: startedAt > 0 ? Math.floor(startedAt) : 0,
    ping: pingMs,
    pingMs,
    antiAfk: toNumber(payload.antiAfk, 0),
    autoClick: Boolean(payload.autoClick),
    stats: cleanText(payload.stats, "", 160),
    extra: sanitizeExtra(payload.extra),
    placeId: toNumber(payload.placeId, 0),
    gameId: toNumber(payload.gameId, 0),
    updatedAt: now,
    history,
  };

  try {
    await env.AFK_KV.put(key, JSON.stringify(record), {
      expirationTtl: TTL_SECONDS,
    });
  } catch (err) {
    return json({ ok: false, error: "Failed to write to KV: " + String(err) }, 500);
  }

  /* Keep the player index fresh (drops stale entries so it cannot grow forever). */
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

  return json({ ok: true, player, updatedAt: now, historySize: history.length });
}

export async function onRequest(context) {
  if (context.request.method === "POST") {
    return onRequestPost(context);
  }
  return json({ ok: false, error: "Use POST for this endpoint." }, 405);
}
