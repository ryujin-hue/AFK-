/**
 * DELETE /api/delete?player=<name>
 * Header: x-api-key: <API_SECRET>
 */

const KV_PREFIX = "player:";
const INDEX_KEY = "index:players";

const json = (body, status) =>
  new Response(JSON.stringify(body), {
    status: status || 200,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
    },
  });

export async function onRequestDelete(context) {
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

  const url = new URL(request.url);
  const player = String(url.searchParams.get("player") || "").trim();
  if (!player) {
    return json({ ok: false, error: "Query parameter 'player' is required." }, 400);
  }

  const key = KV_PREFIX + player;

  try {
    const existing = await env.AFK_KV.get(key, "json");
    if (!existing) {
      return json({ ok: false, error: "Player not found." }, 404);
    }
    await env.AFK_KV.delete(key);
  } catch (err) {
    return json({ ok: false, error: "Failed to delete: " + String(err) }, 500);
  }

  try {
    const index = await env.AFK_KV.get(INDEX_KEY, "json");
    if (Array.isArray(index)) {
      const next = index.filter((entry) => !(entry && entry.name === player));
      await env.AFK_KV.put(INDEX_KEY, JSON.stringify(next), {
        expirationTtl: 86400,
      });
    }
  } catch (err) {
    /* index is optional */
  }

  return json({ ok: true, deleted: player });
}

export async function onRequest(context) {
  if (context.request.method === "DELETE") {
    return onRequestDelete(context);
  }
  return json({ ok: false, error: "Use DELETE for this endpoint." }, 405);
}
