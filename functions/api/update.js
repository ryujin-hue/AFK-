/**
 * POST /api/update
 * Header: x-api-key: <API_SECRET>
 * Body: { player, userId, game, type, duration, ping, pingMs, antiAfk, autoClick,
 *         stats, placeId, gameId }
 *
 * Menyimpan status pemain di KV (AFK_KV) dengan TTL 24 jam.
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

/* Indeks pemain: KV list() boleh cached di edge sehingga ~60 saat, jadi senarai
 * pemain baharu kadangkala tidak muncul serta-merta. Indeks ini ditulis bersama
 * rekod supaya papan pemantau boleh terus memaparkannya. */
async function bacaIndeks(env) {
  try {
    const data = await env.AFK_KV.get(INDEX_KEY, "json");
    if (!Array.isArray(data)) return [];
    return data.filter((e) => e && typeof e.name === "string");
  } catch (err) {
    return [];
  }
}

async function tulisIndeks(env, entries) {
  await env.AFK_KV.put(INDEX_KEY, JSON.stringify(entries), {
    expirationTtl: TTL_SECONDS,
  });
}

export async function onRequestPost(context) {
  const { request, env } = context;

  if (!env.AFK_KV) {
    return json({ ok: false, error: "KV binding AFK_KV tidak dijumpai." }, 500);
  }

  if (!env.API_SECRET) {
    return json({ ok: false, error: "API_SECRET belum ditetapkan." }, 500);
  }

  const apiKey = request.headers.get("x-api-key");
  if (!apiKey || apiKey !== env.API_SECRET) {
    return json({ ok: false, error: "Kunci API tidak sah." }, 401);
  }

  let payload;
  try {
    payload = await request.json();
  } catch (err) {
    return json({ ok: false, error: "Body bukan JSON yang sah." }, 400);
  }

  if (!payload || typeof payload !== "object") {
    return json({ ok: false, error: "Payload kosong." }, 400);
  }

  const player = String(payload.player || "").trim();
  if (!player) {
    return json({ ok: false, error: "Medan 'player' diperlukan." }, 400);
  }

  const key = KV_PREFIX + player;
  const now = Date.now();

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
    game: String(payload.game || "Tidak Diketahui"),
    type: String(payload.type || "Umum / Lain-lain"),
    duration: String(payload.duration || "0j 0m 0s"),
    ping: pingMs,
    pingMs,
    antiAfk: toNumber(payload.antiAfk, 0),
    autoClick: Boolean(payload.autoClick),
    stats: typeof payload.stats === "string" ? payload.stats : "",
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
    return json({ ok: false, error: "Gagal menulis ke KV: " + String(err) }, 500);
  }

  /* Kemas kini indeks pemain (buang entri lama supaya indeks tidak membesar). */
  try {
    const index = await bacaIndeks(env);
    const fresh = index.filter(
      (e) => e.name !== player && Number(e.updatedAt || 0) > now - TTL_SECONDS * 1000
    );
    fresh.push({ name: player, updatedAt: now });
    await tulisIndeks(env, fresh);
  } catch (err) {
    /* Indeks hanya pembantu: senarai KV masih berfungsi tanpa ia. */
  }

  return json({ ok: true, player, updatedAt: now, historySize: history.length });
}

export async function onRequest(context) {
  if (context.request.method === "POST") {
    return onRequestPost(context);
  }
  return json({ ok: false, error: "Guna POST untuk endpoint ini." }, 405);
}
