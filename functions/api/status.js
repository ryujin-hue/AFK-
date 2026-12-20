/**
 * GET /api/status  (AFK Monitor v4.1 - Firebase Realtime Database, Spark plan)
 *
 * Memulangkan semua pemain di /players dan 20 peristiwa terakhir di /events.
 * Papan pemantau membaca Firebase terus melalui Web SDK (onValue); endpoint ini
 * menjadi fallback (polling /api/status?t=<masa>) dan sumber serverTime.
 */

const DEFAULT_DB_URL = "https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app";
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

async function fb(env, path) {
  // /players and /events are intentionally public-read in firebase.rules.json.
  // Do not attach FIREBASE_DB_AUTH here: a stale/invalid token causes HTTP 401
  // even when public read rules allow this request.
  const auth = "";
  const res = await fetch(dbBase(env) + "/" + path + ".json" + auth, {
    method: "GET",
    headers: { accept: "application/json" },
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

function normalizePlayer(raw) {
  if (!raw || typeof raw !== "object" || !raw.player) return null;
  const history = toList(raw.history)
    .filter((h) => h && typeof h === "object")
    .map((h) => ({ pingMs: Math.round(num(h.pingMs, -1)), fps: Math.round(num(h.fps, 0)), at: Math.round(num(h.at, 0)) }));

  const reasons = toList(raw.disconnectReasons)
    .filter((r) => r && typeof r === "object" && typeof r.reason === "string")
    .map((r) => ({ reason: r.reason, at: Math.round(num(r.at, 0)) }));

  const gains = {};
  if (raw.gains && typeof raw.gains === "object" && !Array.isArray(raw.gains)) {
    for (const k of Object.keys(raw.gains)) {
      const v = num(raw.gains[k], NaN);
      if (Number.isFinite(v)) gains[k] = v;
    }
  }

  const dailyRaw = raw.daily && typeof raw.daily === "object" ? raw.daily : null;
  const daily = dailyRaw
    ? {
        date: String(dailyRaw.date || ""),
        seconds: Math.max(0, num(dailyRaw.seconds, 0)),
        reports: Math.max(0, num(dailyRaw.reports, 0)),
        antiAfk: Math.max(0, num(dailyRaw.antiAfk, 0)),
        disconnects: Math.max(0, num(dailyRaw.disconnects, 0)),
      }
    : null;

  const status = raw.status === "standby" || raw.status === "offline" ? raw.status : "online";

  return {
    player: String(raw.player),
    userId: num(raw.userId, 0),
    game: String(raw.game || "Tidak Diketahui"),
    type: String(raw.type || "Umum / Lain-lain"),
    creator: String(raw.creator || ""),
    placeId: num(raw.placeId, 0),
    gameId: num(raw.gameId, 0),
    jobId: String(raw.jobId || ""),
    gameIcon: String(raw.gameIcon || ""),

    status,
    durationSec: Math.max(0, num(raw.durationSec, 0)),
    reset: raw.reset === true,
    sessionNonce: String(raw.sessionNonce || ""),
    sessionStartedAt: num(raw.sessionStartedAt, 0),

    pingMs: num(raw.pingMs, -1),
    fps: Math.max(0, num(raw.fps, 0)),
    antiAfkCount: Math.max(0, num(raw.antiAfkCount, 0)),
    lastAntiAfkAt: num(raw.lastAntiAfkAt, 0),
    lastAntiAfkStatus: String(raw.lastAntiAfkStatus || ""),
    autoClick: raw.autoClick === true,
    autoClickDelay: num(raw.autoClickDelay, 0.5),
    batterySaver: raw.batterySaver === true,

    cctvActive: raw.cctvActive === true,
    cctvTarget: String(raw.cctvTarget || ""),
    cctvMode: raw.cctvMode === "presence" ? "presence" : "server",
    standbyReason: String(raw.standbyReason || ""),
    disconnectReason: String(raw.disconnectReason || ""),
    disconnectReasons: reasons,

    stats: String(raw.stats || ""),
    gains,

    sessionLimitMin: Math.max(0, num(raw.sessionLimitMin, 0)),
    sessionLimitSec: Math.max(0, num(raw.sessionLimitSec, 0)),
    sessionLimitReached: raw.sessionLimitReached === true,

    daily,

    reportIntervalSec: Math.max(30, num(raw.reportIntervalSec, 600)),
    reportCount: Math.max(0, num(raw.reportCount, 0)),
    lastReportAt: num(raw.lastReportAt, 0),
    nextReportAt: num(raw.nextReportAt, 0),
    watchdog: raw.watchdog === "degraded" ? "degraded" : "ok",

    history,
    firstSeenAt: num(raw.firstSeenAt, 0),
    updatedAt: num(raw.updatedAt, 0),
  };
}

export async function onRequestGet(context) {
  const { env } = context;

  let playersRaw = null;
  let eventsRaw = null;
  try {
    const [p, ev] = await Promise.all([fb(env, "players"), fb(env, "events")]);
    playersRaw = p;
    eventsRaw = ev;
  } catch (err) {
    return json(
      {
        ok: false,
        error: "Gagal membaca Firebase: " + String(err && err.message ? err.message : err),
        players: [],
        events: [],
      },
      502
    );
  }

  const players = toList(playersRaw)
    .map(normalizePlayer)
    .filter(Boolean)
    .sort((a, b) => b.updatedAt - a.updatedAt);

  const events = toList(eventsRaw)
    .filter((e) => e && typeof e === "object")
    .map((e) => ({
      id: String(e.id || ""),
      type: String(e.type || "info"),
      level: ["info", "warn", "crit"].includes(e.level) ? e.level : "info",
      player: String(e.player || ""),
      message: String(e.message || ""),
      at: num(e.at, 0),
    }))
    .sort((a, b) => b.at - a.at)
    .slice(0, EVENTS_MAX);

  return json({
    ok: true,
    count: players.length,
    serverTime: Date.now(),
    players,
    events,
  });
}

export async function onRequest(context) {
  if (context.request.method === "GET") {
    return onRequestGet(context);
  }
  return json({ ok: false, error: "Guna GET untuk endpoint ini." }, 405);
}
