/**
 * GET /api/status
 * Memulangkan semua pemain dalam AFK_KV, disusun ikut updatedAt terbaharu.
 *
 * Nama pemain diambil daripada indeks (index:players) dan digabungkan dengan
 * senarai KV supaya pemain baharu dipaparkan serta-merta walaupun senarai KV
 * masih cached di edge.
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
    return json({ ok: false, error: "KV binding AFK_KV tidak dijumpai.", players: [] }, 500);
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
    /* indeks optional; senarai KV di bawah tetap digunakan */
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
    return json({ ok: false, error: "Gagal membaca KV: " + String(err), players: [] }, 500);
  }

  const players = [];
  const list = Array.from(names);

  try {
    const values = await Promise.all(
      list.map((name) => env.AFK_KV.get(KV_PREFIX + name, "json"))
    );

    for (const value of values) {
      if (value && typeof value === "object" && value.player) {
        players.push(value);
      }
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
