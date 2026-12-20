/**
 * POST /api/update  (AFK Monitor v4.1 - Firebase Realtime Database, Spark plan)
 *
 * Header: x-api-key: <API_SECRET>
 * Body  : payload status pemain dari afk-monitor.lua
 *
 * Aliran:
 *   1. Baca rekod sedia ada di /players/<kunci> dan /events.
 *   2. Gabungkan: status, durationSec, sessionNonce, reset, ping/fps, history,
 *      anti-AFK, CCTV, had sesi, ringkasan harian, 5 sebab putus terakhir,
 *      watchdog laporan.
 *   3. Tulis semula /players/<kunci> (PUT) dan /events (20 peristiwa terakhir).
 *
 * Hanya Cloudflare Pages Function ini yang menulis ke RTDB (FIREBASE_DB_AUTH).
 * Peraturan fail: firebase.rules.json (".write": false).
 */

const DEFAULT_DB_URL = "https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app";
const PLAYERS_PATH = "players";
const EVENTS_PATH = "events";
const HISTORY_MAX = 12;
const EVENTS_MAX = 20;
const REASONS_MAX = 5;
const GAINS_MAX = 6;
const STATUS_SAH = { online: 1, standby: 1, offline: 1 };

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

function text(value, fallback, max) {
  if (typeof value === "string") return value.trim().slice(0, max);
  if (typeof value === "number" && Number.isFinite(value)) return String(value).slice(0, max);
  return fallback;
}

function num(value, fallback) {
  if (value === null || value === undefined || value === "") return fallback;
  const n = Number(value);
  return Number.isFinite(n) ? n : fallback;
}

function clamp(n, lo, hi) {
  return Math.min(hi, Math.max(lo, n));
}

function bool(value) {
  return value === true;
}

function playerKey(name, userId) {
  let key = String(name || "")
    .trim()
    .replace(/[.#$\[\]/\u0000-\u001f\u007f]/g, "_")
    .slice(0, 64);
  if (!key || key === "." || key === "..") key = "uid_" + String(num(userId, 0));
  return key;
}

function todayMY(now) {
  return new Date(now + 8 * 3600 * 1000).toISOString().slice(0, 10);
}

function cleanHistory(raw) {
  const list = toList(raw);
  const out = [];
  for (const item of list) {
    if (!item || typeof item !== "object") continue;
    out.push({
      pingMs: Math.round(num(item.pingMs, -1)),
      fps: Math.round(num(item.fps, 0)),
      at: Math.round(num(item.at, 0)),
    });
  }
  if (out.length > HISTORY_MAX) return out.slice(out.length - HISTORY_MAX);
  return out;
}

function cleanReasons(raw) {
  const list = toList(raw);
  const out = [];
  for (const item of list) {
    if (!item || typeof item !== "object") continue;
    const reason = text(item.reason, "", 160);
    if (!reason) continue;
    out.push({ reason, at: Math.round(num(item.at, 0)) });
  }
  if (out.length > REASONS_MAX) return out.slice(0, REASONS_MAX);
  return out;
}

function cleanGains(raw) {
  const out = {};
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return out;
  let count = 0;
  for (const name of Object.keys(raw)) {
    if (count >= GAINS_MAX) break;
    const key = String(name)
      .replace(/[.#$\[\]/\u0000-\u001f\u007f]/g, "_")
      .trim()
      .slice(0, 24);
    const value = num(raw[name], NaN);
    if (!key || !Number.isFinite(value) || value === 0) continue;
    out[key] = Math.round(value * 100) / 100;
    count += 1;
  }
  return out;
}

function cleanDaily(raw, existing, now) {
  const source = raw && typeof raw === "object" && !Array.isArray(raw) ? raw : existing && typeof existing === "object" ? existing : {};
  let date = text(source.date, "", 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) date = todayMY(now);
  return {
    date,
    seconds: Math.max(0, Math.round(num(source.seconds, 0))),
    reports: Math.max(0, Math.round(num(source.reports, 0))),
    antiAfk: Math.max(0, Math.round(num(source.antiAfk, 0))),
    disconnects: Math.max(0, Math.round(num(source.disconnects, 0))),
  };
}

export async function onRequestPost(context) {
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

  let payload;
  try {
    payload = await request.json();
  } catch (err) {
    return json({ ok: false, error: "Body bukan JSON yang sah." }, 400);
  }
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return json({ ok: false, error: "Payload kosong." }, 400);
  }

  const player = text(payload.player, "", 64);
  if (!player) {
    return json({ ok: false, error: "Medan 'player' diperlukan." }, 400);
  }

  const key = playerKey(player, payload.userId);
  const now = Date.now();

  let existing = null;
  let events = [];
  try {
    const [p, ev] = await Promise.all([
      fb(env, "GET", PLAYERS_PATH + "/" + encodeURIComponent(key)),
      fb(env, "GET", EVENTS_PATH),
    ]);
    existing = p && typeof p === "object" && !Array.isArray(p) ? p : null;
    events = toList(ev).filter((e) => e && typeof e === "object");
  } catch (err) {
    return json({ ok: false, error: "Gagal membaca Firebase: " + String(err && err.message ? err.message : err) }, 502);
  }

  // ---- Status asas ----
  const status = STATUS_SAH[payload.status] ? payload.status : "online";
  const reset = payload.reset === true;
  const prevStatus = existing ? text(existing.status, "", 16) : "";
  const prevNonce = existing ? text(existing.sessionNonce, "", 64) : "";
  const sessionNonce = text(payload.sessionNonce, prevNonce, 64) || "s" + now;
  const nonceChanged = sessionNonce !== prevNonce;

  const firstSeenAt = existing ? Math.round(num(existing.firstSeenAt, now)) : now;

  const incomingDuration = Math.max(0, Math.round(num(payload.durationSec, existing ? num(existing.durationSec, 0) : 0)));
  // Untuk nonce yang sama, tempoh sesi tidak boleh bergerak ke belakang akibat
  // heartbeat/request yang tiba tidak mengikut turutan.
  let durationSec = existing && !nonceChanged && !reset
    ? Math.max(incomingDuration, Math.max(0, Math.round(num(existing.durationSec, 0))))
    : incomingDuration;
  if (reset) durationSec = 0;

  let sessionStartedAt = existing ? Math.round(num(existing.sessionStartedAt, firstSeenAt)) : now - durationSec * 1000;
  if (!existing || nonceChanged) sessionStartedAt = now - durationSec * 1000;

  // ---- Laporan & watchdog ----
  const reportIntervalSec = clamp(
    Math.round(num(payload.reportIntervalSec, existing ? num(existing.reportIntervalSec, 600) : 600)),
    30,
    3600
  );
  const isReport = payload.report === true;
  const newSession = !existing || nonceChanged;
  const prevLastReportAt = existing ? Math.round(num(existing.lastReportAt, 0)) : 0;
  const lastReportAt = isReport || newSession ? now : prevLastReportAt > 0 ? prevLastReportAt : firstSeenAt;
  const nextReportAt = lastReportAt + reportIntervalSec * 1000;
  const graceMs = Math.max(120000, Math.round(reportIntervalSec * 250));
  const watchdog = status !== "offline" && now > nextReportAt + graceMs ? "degraded" : "ok";

  let reportCount = existing ? Math.max(0, Math.round(num(existing.reportCount, 0))) : 0;
  if (isReport) {
    const fromClient = Math.round(num(payload.reportCount, 0));
    reportCount = Math.max(reportCount + 1, fromClient);
  }

  // ---- Sebab putus (5 terakhir) ----
  const disconnectReason = text(payload.disconnectReason, "", 160);
  const prevReasons = existing ? cleanReasons(existing.disconnectReasons) : [];
  const disconnectReasons = prevReasons.slice();
  const prevLatestReason = prevReasons.length > 0 ? prevReasons[0].reason : "";
  const newDisconnect = disconnectReason !== "" && disconnectReason !== prevLatestReason;
  if (newDisconnect) {
    disconnectReasons.unshift({ reason: disconnectReason, at: now });
    if (disconnectReasons.length > REASONS_MAX) disconnectReasons.length = REASONS_MAX;
  }

  // ---- Telemetri lain ----
  const pingMs = Math.round(num(payload.pingMs, existing ? num(existing.pingMs, -1) : -1));
  const fps = Math.max(0, Math.round(num(payload.fps, existing ? num(existing.fps, 0) : 0)));
  const antiAfkCount = Math.max(
    0,
    Math.round(num(payload.antiAfkCount, existing ? num(existing.antiAfkCount, 0) : 0))
  );
  const lastAntiAfkAt = Math.round(num(payload.lastAntiAfkAt, existing ? num(existing.lastAntiAfkAt, 0) : 0));
  const lastAntiAfkStatus = text(payload.lastAntiAfkStatus, existing ? text(existing.lastAntiAfkStatus, "", 120) : "", 120);
  const cctvMode = payload.cctvMode === "presence" ? "presence" : "server";
  const standbyReason = status === "standby" ? text(payload.standbyReason, "", 160) : "";
  const sessionLimitMin = clamp(Math.round(num(payload.sessionLimitMin, existing ? num(existing.sessionLimitMin, 0) : 0)), 0, 1440);
  const sessionLimitReached = bool(payload.sessionLimitReached);
  const daily = cleanDaily(payload.daily, existing ? existing.daily : null, now);

  // ---- History (12 titik terakhir untuk sparkline) ----
  const history = cleanHistory(existing ? existing.history : null);
  history.push({ pingMs, fps, at: now });
  if (history.length > HISTORY_MAX) history.splice(0, history.length - HISTORY_MAX);

  const record = {
    player,
    userId: Math.round(num(payload.userId, existing ? num(existing.userId, 0) : 0)),
    game: text(payload.game, existing ? text(existing.game, "Tidak Diketahui", 120) : "Tidak Diketahui", 120),
    type: text(payload.type, existing ? text(existing.type, "Umum / Lain-lain", 80) : "Umum / Lain-lain", 80),
    creator: text(payload.creator, existing ? text(existing.creator, "", 80) : "", 80),
    placeId: Math.round(num(payload.placeId, existing ? num(existing.placeId, 0) : 0)),
    gameId: Math.round(num(payload.gameId, existing ? num(existing.gameId, 0) : 0)),
    jobId: text(payload.jobId, existing ? text(existing.jobId, "", 64) : "", 64),
    gameIcon: text(payload.gameIcon, existing ? text(existing.gameIcon, "", 400) : "", 400),

    status,
    durationSec,
    reset,
    sessionNonce,
    sessionStartedAt,

    pingMs,
    fps,
    antiAfkCount,
    lastAntiAfkAt,
    lastAntiAfkStatus,
    autoClick: bool(payload.autoClick),
    autoClickDelay: Math.round(num(payload.autoClickDelay, existing ? num(existing.autoClickDelay, 0.5) : 0.5) * 100) / 100,
    batterySaver: bool(payload.batterySaver),

    cctvActive: bool(payload.cctvActive),
    cctvTarget: text(payload.cctvTarget, existing ? text(existing.cctvTarget, "", 64) : "", 64),
    cctvMode,
    standbyReason,
    disconnectReason,
    disconnectReasons,

    stats: text(payload.stats, existing ? text(existing.stats, "", 240) : "", 240),
    gains: cleanGains(payload.gains),

    sessionLimitMin,
    sessionLimitSec: sessionLimitMin * 60,
    sessionLimitReached,

    daily,

    reportIntervalSec,
    reportCount,
    lastReportAt,
    nextReportAt,
    watchdog,

    history,
    firstSeenAt,
    updatedAt: now,
  };

  // ---- Peristiwa (20 terakhir) ----
  const newEvents = [];
  // Sambungan semula dalam 10 saat dianggap pemulihan ringkas, bukan
  // offline/online berasingan yang mengelirukan pada feed.
  const quickResume = !!(existing && prevStatus === "offline" && status === "online" &&
    now - Math.round(num(existing.updatedAt, 0)) >= 0 &&
    now - Math.round(num(existing.updatedAt, 0)) <= 10000);
  if (quickResume) {
    for (let i = events.length - 1; i >= 0; i--) {
      const e = events[i];
      if (e.player === player && e.type === "offline" && now - num(e.at, 0) <= 10000) {
        events.splice(i, 1);
        break;
      }
    }
  }
  const addEvent = (type, level, message) => {
    newEvents.push({
      id: now.toString(36) + "-" + Math.random().toString(36).slice(2, 7),
      type,
      level,
      player,
      message: message.slice(0, 180),
      at: now,
    });
  };

  const gameLabel = record.game;
  if (!existing) {
    addEvent("start", "info", player + " mula dipantau · " + gameLabel);
  }
  if (reset) {
    addEvent("reset", "info", player + " set semula timer AFK ke 0j 0m 0s");
  } else if (existing && nonceChanged) {
    addEvent("session", "info", player + " memulakan sesi AFK baharu");
  }

  if (existing && prevStatus !== "" && prevStatus !== status) {
    if (status === "online") {
      if (quickResume) {
        addEvent("resume", "info", player + " menyambung semula pemantauan");
      } else {
        addEvent("online", "info", player + " kembali online");
      }
    } else if (status === "standby") {
      addEvent("standby", "warn", player + " masuk standby" + (standbyReason ? ": " + standbyReason : ""));
    } else {
      addEvent("offline", "crit", player + " offline" + (disconnectReason ? ": " + disconnectReason : " · AFK dihentikan"));
    }
  }

  if (newDisconnect && status !== "offline") {
    addEvent("disconnect", "warn", "Putus: " + player + " · " + disconnectReason);
  }

  if (existing && existing.watchdog !== "degraded" && watchdog === "degraded") {
    addEvent("degraded", "warn", player + ": laporan lewat (watchdog)");
  }

  if (sessionLimitReached && !(existing && existing.sessionLimitReached === true)) {
    addEvent("sessionlimit", "crit", player + ": had sesi " + sessionLimitMin + " minit dicapai");
  }

  // Deduplicate hanya event pertukaran sesi yang boleh dihantar semula
  // akibat retry. Peralihan status biasa (online/standby) mesti dikekalkan.
  const orderedEvents = events.concat(newEvents).sort((a, b) => num(a.at, 0) - num(b.at, 0));
  const allEvents = [];
  const lastSessionEventAt = new Map();
  for (const event of orderedEvents) {
    if (event.type === "session") {
      const key = String(event.player || "") + "|" + String(event.type);
      const previousAt = lastSessionEventAt.get(key);
      const eventAt = num(event.at, 0);
      if (previousAt !== undefined && eventAt - previousAt >= 0 && eventAt - previousAt <= 10000) continue;
      lastSessionEventAt.set(key, eventAt);
    }
    allEvents.push(event);
  }
  const trimmed = allEvents.slice(-EVENTS_MAX).map((e) => ({
    id: text(e.id, now.toString(36), 40),
    type: text(e.type, "info", 24),
    level: ["info", "warn", "crit"].includes(e.level) ? e.level : "info",
    player: text(e.player, "", 64),
    message: text(e.message, "", 180),
    at: Math.round(num(e.at, 0)),
  }));

  try {
    await Promise.all([
      fb(env, "PUT", PLAYERS_PATH + "/" + encodeURIComponent(key), record),
      fb(env, "PUT", EVENTS_PATH, trimmed),
    ]);
  } catch (err) {
    return json({ ok: false, error: "Gagal menulis ke Firebase: " + String(err && err.message ? err.message : err) }, 502);
  }

  return json({
    ok: true,
    key,
    player,
    status,
    updatedAt: now,
    serverTime: now,
    durationSec,
    watchdog,
    historySize: history.length,
    eventsAdded: newEvents.length,
  });
}

export async function onRequest(context) {
  if (context.request.method === "POST") {
    return onRequestPost(context);
  }
  return json({ ok: false, error: "Guna POST untuk endpoint ini." }, 405);
}
