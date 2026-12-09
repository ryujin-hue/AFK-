/**
 * GET /api/status
 * Cache-Control: no-store
 *
 * Returns every tracked player. Online accounts come first, then the most
 * recent report. Names come from the "index:players" index merged with the KV
 * key list, so a player that just reported appears immediately.
 */

const KV_PREFIX = "player:";
const INDEX_KEY = "index:players";
const PAGE_LIMIT = 1000;

const json = (body, status) =>
  new Response(JSON.stringify(body), {
    status: status || 200,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
    },
  });

export async function onRequestGet(context) {
  const { env } = context;

  if (!env.AFK_KV) {
    return json({ ok: false, error: "KV binding AFK_KV is missing.", players: [] }, 500);
  }

  const names = new Set();

  try {
    const index = await env.AFK_KV.get(INDEX_KEY, "json");
    if (Array.isArray(index)) {
      for (const entry of index) {
        if (entry && typeof entry.name === "string" && entry.name) {
          names.add(entry.name);
        }
      }
    }
  } catch (err) {
    /* index is optional; the KV key list below still works without it */
  }

  try {
    let cursor = undefined;
    for (;;) {
      const page = await env.AFK_KV.list({ prefix: KV_PREFIX, cursor, limit: PAGE_LIMIT });
      const keys = page.keys || [];

      for (const item of keys) {
        names.add(String(item.name).slice(KV_PREFIX.length));
      }

      if (page.list_complete || !page.cursor) break;
      cursor = page.cursor;
    }
  } catch (err) {
    return json({ ok: false, error: "Failed to read KV: " + String(err), players: [] }, 500);
  }

  const players = [];

  try {
    const values = await Promise.all(
      Array.from(names).map((name) => env.AFK_KV.get(KV_PREFIX + name, "json"))
    );

    for (const value of values) {
      if (value && typeof value === "object" && value.player) {
        players.push(value);
      }
    }
  } catch (err) {
    return json({ ok: false, error: "Failed to read KV: " + String(err), players: [] }, 500);
  }

  /* Same rule as the dashboard: an account is offline when the client said so,
   * or when it has been silent for longer than its reporting interval allows. */
  const isOffline = (p, now) => {
    if (!p) return true;
    if (p.status === "offline") return true;
    const interval = Number(p.intervalMin || 10);
    const limitMinutes = Math.max(3, interval * 1.5 + 1);
    return (now - (p.updatedAt || 0)) / 60000 > limitMinutes;
  };

  const now = Date.now();

  players.sort((a, b) => {
    const aOnline = isOffline(a, now) ? 1 : 0;
    const bOnline = isOffline(b, now) ? 1 : 0;
    if (aOnline !== bOnline) return aOnline - bOnline;
    return (b.updatedAt || 0) - (a.updatedAt || 0);
  });

  return json({
    ok: true,
    count: players.length,
    online: players.filter((p) => !isOffline(p, now)).length,
    offline: players.filter((p) => isOffline(p, now)).length,
    serverTime: Date.now(),
    players,
  });
}

export async function onRequest(context) {
  if (context.request.method === "GET") {
    return onRequestGet(context);
  }
  return json({ ok: false, error: "Use GET for this endpoint." }, 405);
}
