/**
 * GET /api/status
 * Memulangkan semua pemain dalam AFK_KV, disusun ikut updatedAt terbaharu.
 */

const KV_PREFIX = "player:";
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
    return json({ ok: false, error: "KV binding AFK_KV tidak dijumpai.", players: [] }, 500);
  }

  const players = [];
  let cursor = undefined;

  try {
    for (;;) {
      const page = await env.AFK_KV.list({ prefix: KV_PREFIX, cursor, limit: PAGE_LIMIT });
      const keys = page.keys || [];

      const values = await Promise.all(
        keys.map((item) => env.AFK_KV.get(item.name, "json"))
      );

      for (const value of values) {
        if (value && typeof value === "object" && value.player) {
          players.push(value);
        }
      }

      if (page.list_complete || !page.cursor) break;
      cursor = page.cursor;
    }
  } catch (err) {
    return json({ ok: false, error: "Gagal membaca KV: " + String(err), players: [] }, 500);
  }

  players.sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0));

  return json({
    ok: true,
    count: players.length,
    serverTime: Date.now(),
    players,
  });
}

export async function onRequest(context) {
  if (context.request.method === "GET") {
    return onRequestGet(context);
  }
  return json({ ok: false, error: "Guna GET untuk endpoint ini." }, 405);
}
