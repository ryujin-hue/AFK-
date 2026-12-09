/**
 * DELETE /api/delete?player=<name>
 * Header: x-api-key: <API_SECRET>
 */

const KV_PREFIX = "player:";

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
    return json({ ok: false, error: "KV binding AFK_KV tidak dijumpai." }, 500);
  }
  if (!env.API_SECRET) {
    return json({ ok: false, error: "API_SECRET belum ditetapkan." }, 500);
  }

  const apiKey = request.headers.get("x-api-key");
  if (!apiKey || apiKey !== env.API_SECRET) {
    return json({ ok: false, error: "Kunci API tidak sah." }, 401);
  }

  const url = new URL(request.url);
  const player = (url.searchParams.get("player") || "").trim();
  if (!player) {
    return json({ ok: false, error: "Parameter 'player' diperlukan." }, 400);
  }

  const key = KV_PREFIX + player;

  try {
    const existing = await env.AFK_KV.get(key, "json");
    if (!existing) {
      return json({ ok: false, error: "Pemain tidak dijumpai." }, 404);
    }
    await env.AFK_KV.delete(key);
  } catch (err) {
    return json({ ok: false, error: "Gagal memadam: " + String(err) }, 500);
  }

  return json({ ok: true, deleted: player });
}

export async function onRequest(context) {
  if (context.request.method === "DELETE") {
    return onRequestDelete(context);
  }
  return json({ ok: false, error: "Guna DELETE untuk endpoint ini." }, 405);
}
