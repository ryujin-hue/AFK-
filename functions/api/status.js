/**
 * GET /api/status
 * Cache-Control: no-store
 *
 * Reads /players.json from Firebase Realtime Database, drops records older than
 * 24 hours, and sorts online accounts first, then by the most recent report.
 * The offline rule matches the dashboard exactly:
 *   offline = status === "offline" OR silent for more than
 *             max(3, intervalMin * 1.5 + 1) minutes.
 */

import { backendName, listPlayers, storageHealth } from "../_lib/store.js";

const MAX_AGE_MS = 24 * 60 * 60 * 1000;

const json = (body, status) =>
  new Response(JSON.stringify(body), {
    status: status || 200,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store, no-cache, must-revalidate",
    },
  });

export async function onRequestGet(context) {
  const { env } = context;

  let raw = {};
  try {
    raw = await listPlayers(env);
  } catch (err) {
    const health = storageHealth(env);
    return json(
      {
        ok: false,
        error: "Read failed: " + String(err),
        backend: health.backend,
        effective: health.effective,
        degraded: health.degraded,
        lastError: health.lastError,
        players: [],
      },
      502
    );
  }

  const now = Date.now();
  const players = [];
  let expired = 0;

  for (const value of Object.values(raw || {})) {
    if (!value || typeof value !== "object" || !value.player) continue;
    const updatedAt = Number(value.updatedAt) || 0;
    if (updatedAt && now - updatedAt > MAX_AGE_MS) {
      expired += 1;
      continue;
    }
    players.push(value);
  }

  const isOffline = (p) => {
    if (!p) return true;
    if (p.status === "offline") return true;
    const interval = Number(p.intervalMin || 10);
    const limitMinutes = Math.max(3, interval * 1.5 + 1);
    return (now - (p.updatedAt || 0)) / 60000 > limitMinutes;
  };

  players.sort((a, b) => {
    const aOnline = isOffline(a) ? 1 : 0;
    const bOnline = isOffline(b) ? 1 : 0;
    if (aOnline !== bOnline) return aOnline - bOnline;
    return (b.updatedAt || 0) - (a.updatedAt || 0);
  });

  const health = storageHealth(env);

  return json({
    ok: true,
    count: players.length,
    online: players.filter((p) => !isOffline(p)).length,
    offline: players.filter((p) => isOffline(p)).length,
    disconnects: players.reduce((sum, p) => sum + (Number(p.disconnects) || 0), 0),
    expired,
    backend: health.backend,
    effective: health.effective,
    degraded: health.degraded,
    lastError: health.lastError,
    serverTime: now,
    players,
  });
}

export async function onRequest(context) {
  if (context.request.method === "GET") {
    return onRequestGet(context);
  }
  return json({ ok: false, error: "Use GET for this endpoint." }, 405);
}
