/**
 * DELETE /api/delete?player=<name-or-user-id>
 * Header: x-api-key: <API_SECRET>
 *
 * Removes /players/<key>.json from Firebase Realtime Database. The key is the
 * canonical Roblox user id, so the endpoint accepts either the user id or the
 * player name and resolves it to the stored key.
 */

import { backendName, deletePlayer, listPlayers, readPlayer, sanitizeKey } from "../_lib/store.js";

const json = (body, status) =>
  new Response(JSON.stringify(body), {
    status: status || 200,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store, no-cache, must-revalidate",
    },
  });

async function resolveKey(env, raw) {
  const value = String(raw || "").trim();
  if (!value) return "";
  if (/^\d+$/.test(value)) return value;

  let players = {};
  try {
    players = await listPlayers(env);
  } catch (err) {
    players = {};
  }

  const wanted = value.toLowerCase();
  const entries = Object.keys(players || {});
  for (const key of entries) {
    const record = players[key];
    if (record && String(record.player || "").toLowerCase() === wanted) return key;
    if (key.toLowerCase() === wanted) return key;
  }
  return sanitizeKey(value);
}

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

  try {
    const key = await resolveKey(env, player);
    const existing = await readPlayer(env, key);
    if (!existing) {
      return json({ ok: false, error: "Player not found." }, 404);
    }
    await deletePlayer(env, key);
    return json({ ok: true, deleted: player, key, backend: backendName(env) });
  } catch (err) {
    return json({ ok: false, error: "Delete failed: " + String(err) }, 502);
  }
}

export async function onRequest(context) {
  if (context.request.method === "DELETE") {
    return onRequestDelete(context);
  }
  return json({ ok: false, error: "Use DELETE for this endpoint." }, 405);
}
