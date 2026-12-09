/**
 * DELETE /api/delete?player=<name>
 * Header: x-api-key: <API_SECRET>
 *
 * Removes /players/<sanitizedPlayerName> from Firebase Realtime Database.
 */

import { backendName, deletePlayer, readPlayer, sanitizeKey } from "../_lib/store.js";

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

  const key = sanitizeKey(player);

  try {
    const existing = await readPlayer(env, key);
    if (!existing) {
      return json({ ok: false, error: "Player not found." }, 404);
    }
    await deletePlayer(env, key);
  } catch (err) {
    return json({ ok: false, error: "Delete failed: " + String(err) }, 502);
  }

  return json({ ok: true, deleted: player, key, backend: backendName(env) });
}

export async function onRequest(context) {
  if (context.request.method === "DELETE") {
    return onRequestDelete(context);
  }
  return json({ ok: false, error: "Use DELETE for this endpoint." }, 405);
}
