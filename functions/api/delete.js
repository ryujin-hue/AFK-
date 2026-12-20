/**
 * DELETE /api/delete?player=<name>  (AFK Monitor v4.1 - Firebase Realtime Database)
 * Header: x-api-key: <API_SECRET>
 *
 * Memadam /players/<kunci> dan menambah peristiwa "dipadam" ke /events.
 */

const DEFAULT_DB_URL = "https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app";
const PLAYERS_PATH = "players";
const EVENTS_PATH = "events";
const EVENTS_MAX = 20;

const json = (body, status) =>
  new Response(JSON.stringify(body), {
    status: status || 200,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
    },
  });

const dbBase = (env) => String(env.FIREBASE_DB_URL || DEFAULT_DB_URL).replace(/\/+$/, "");

async function fb(env, method, path, body) {
  const auth = env.FIREBASE_DB_AUTH ? String(env.FIREBASE_DB_AUTH) : "";
  const query = auth
    ? "?auth=" + encodeURIComponent(auth) + (method === "GET" ? "" : "&print=silent")
    : method === "GET"
      ? ""
      : "?print=silent";

  const res = await fetch(dbBase(env) + "/" + path + ".json" + query, {
    method,
    headers: body === undefined ? undefined : { "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
    cache: "no-store",
  });

  const teks = await res.text();
  if (!res.ok) {
    throw new Error("Firebase HTTP " + res.status + (teks ? ": " + teks.slice(0, 200) : ""));
  }
  if (!teks) return null;
  try {
    return JSON.parse(teks);
  } catch (err) {
    return null;
  }
}

function toList(value) {
  if (Array.isArray(value)) return value.slice();
  if (value && typeof value === "object") {
    return Object.keys(value)
      .sort()
      .map((k) => value[k]);
  }
  return [];
}

function num(value, fallback) {
  const n = Number(value);
  return Number.isFinite(n) ? n : fallback;
}

function playerKey(name) {
  let key = String(name || "")
    .trim()
    .replace(/[.#$\[\]/\u0000-\u001f\u007f]/g, "_")
    .slice(0, 64);
  if (key === "." || key === "..") key = "";
  return key;
}

export async function onRequestDelete(context) {
  const { request, env } = context;

  if (!env.API_SECRET) {
    return json({ ok: false, error: "API_SECRET belum ditetapkan." }, 500);
  }
  if (!env.FIREBASE_DB_AUTH) {
    return json({ ok: false, error: "FIREBASE_DB_AUTH belum ditetapkan." }, 500);
  }

  const apiKey = request.headers.get("x-api-key");
  if (!apiKey || apiKey !== env.API_SECRET) {
    return json({ ok: false, error: "Kunci API tidak sah." }, 401);
  }

  const url = new URL(request.url);
  const player = (url.searchParams.get("player") || "").trim().slice(0, 64);
  if (!player) {
    return json({ ok: false, error: "Parameter 'player' diperlukan." }, 400);
  }

  const key = playerKey(player);
  if (!key) {
    return json({ ok: false, error: "Nama pemain tidak sah." }, 400);
  }

  const path = PLAYERS_PATH + "/" + encodeURIComponent(key);
  const now = Date.now();

  try {
    const existing = await fb(env, "GET", path);
    if (!existing || typeof existing !== "object") {
      return json({ ok: false, error: "Pemain tidak dijumpai." }, 404);
    }

    await fb(env, "DELETE", path);

    try {
      const events = toList(await fb(env, "GET", EVENTS_PATH)).filter((e) => e && typeof e === "object");
      events.push({
        id: now.toString(36) + "-" + Math.random().toString(36).slice(2, 7),
        type: "delete",
        level: "warn",
        player,
        message: player + " dipadam oleh admin",
        at: now,
      });
      events.sort((a, b) => num(a.at, 0) - num(b.at, 0));
      const trimmed = events.slice(-EVENTS_MAX).map((e) => ({
        id: String(e.id || ""),
        type: String(e.type || "info"),
        level: ["info", "warn", "crit"].includes(e.level) ? e.level : "info",
        player: String(e.player || ""),
        message: String(e.message || ""),
        at: Math.round(num(e.at, 0)),
      }));
      await fb(env, "PUT", EVENTS_PATH, trimmed);
    } catch (err) {
      // Rekod pemain sudah dipadam; kegagalan log tidak membatalkan padam.
    }
  } catch (err) {
    return json({ ok: false, error: "Gagal memadam: " + String(err && err.message ? err.message : err) }, 502);
  }

  return json({ ok: true, deleted: player });
}

export async function onRequest(context) {
  if (context.request.method === "DELETE") {
    return onRequestDelete(context);
  }
  return json({ ok: false, error: "Guna DELETE untuk endpoint ini." }, 405);
}
