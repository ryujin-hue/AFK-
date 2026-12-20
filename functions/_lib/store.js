/**
 * Unified player store.
 *
 * Primary backend: Firebase Realtime Database (Spark / no-cost plan).
 * Fallback: Cloudflare KV (env.AFK_KV). The fallback keeps an existing
 * deployment alive while the Firebase credentials are being set up, and keeps
 * the dashboard alive during a short Firebase outage. Set FIREBASE_STRICT=true
 * to forbid the fallback and fail loudly instead.
 *
 * When Firebase is configured and healthy it is always the source of truth:
 * a record that is missing from Firebase is missing, even if an older copy
 * still sits in KV.
 */

import {
  firebaseConfigured,
  firebaseDeletePlayer,
  firebaseGetPlayer,
  firebaseListPlayers,
  firebasePatchPlayer,
  sanitizeKey,
} from "./firebase.js";

export { sanitizeKey };

const KV_PREFIX = "player:";

let lastError = null;

/**
 * Canonical storage key for a player: the Roblox user id when the client
 * reports one, the sanitized player name only as a fallback.
 */
export function canonicalKey(userId, playerName) {
  const id = Number(userId);
  if (Number.isFinite(id) && id > 0) return String(Math.floor(id));
  return sanitizeKey(playerName);
}

export function usingFirebase(env) {
  return firebaseConfigured(env);
}

export function strictMode(env) {
  return String((env && env.FIREBASE_STRICT) || "").toLowerCase() === "true";
}

export function backendName(env) {
  return usingFirebase(env) ? "firebase" : "cloudflare-kv";
}

/**
 * Health of the storage layer, reported by /api/status so the dashboard can
 * show which store actually answered the request.
 */
export function storageHealth(env) {
  const configured = usingFirebase(env);
  const degraded = !!(configured && lastError && !strictMode(env));
  return {
    backend: configured ? "firebase" : "cloudflare-kv",
    effective: degraded ? "cloudflare-kv" : configured ? "firebase" : "cloudflare-kv",
    degraded,
    lastError: lastError ? lastError.message : null,
    lastErrorAt: lastError ? lastError.at : 0,
  };
}

function noteError(op, err) {
  lastError = { op, message: String((err && err.message) || err), at: Date.now() };
}

function clearError() {
  lastError = null;
}

export async function readPlayer(env, playerName) {
  const key = sanitizeKey(playerName);
  if (usingFirebase(env)) {
    try {
      const record = await firebaseGetPlayer(env, key);
      clearError();
      return record;
    } catch (err) {
      noteError("read", err);
      if (strictMode(env)) throw err;
    }
  }
  if (!env.AFK_KV) return null;
  const record = await env.AFK_KV.get(KV_PREFIX + key, "json");
  return record && typeof record === "object" ? record : null;
}

export async function writePlayer(env, playerName, record) {
  const key = sanitizeKey(playerName);
  if (usingFirebase(env)) {
    try {
      const written = await firebasePatchPlayer(env, key, record);
      clearError();
      return written;
    } catch (err) {
      noteError("write", err);
      if (strictMode(env)) throw err;
    }
  }
  if (!env.AFK_KV) throw new Error("Tiada FIREBASE_DB_URL dan tiada AFK_KV binding.");
  await env.AFK_KV.put(KV_PREFIX + key, JSON.stringify(record), { expirationTtl: 86400 });
  return record;
}

export async function deletePlayer(env, playerName) {
  const key = sanitizeKey(playerName);
  if (usingFirebase(env)) {
    try {
      await firebaseDeletePlayer(env, key);
      clearError();
      return true;
    } catch (err) {
      noteError("delete", err);
      if (strictMode(env)) throw err;
    }
  }
  if (!env.AFK_KV) throw new Error("Tiada FIREBASE_DB_URL dan tiada AFK_KV binding.");
  await env.AFK_KV.delete(KV_PREFIX + key);
  return true;
}

export async function listPlayers(env) {
  if (usingFirebase(env)) {
    try {
      const players = await firebaseListPlayers(env);
      clearError();
      return players;
    } catch (err) {
      noteError("list", err);
      if (strictMode(env)) throw err;
    }
  }
  if (!env.AFK_KV) return {};
  const out = {};
  let cursor = undefined;
  for (;;) {
    const page = await env.AFK_KV.list({ prefix: KV_PREFIX, cursor, limit: 1000 });
    for (const item of page.keys || []) {
      const value = await env.AFK_KV.get(item.name, "json");
      if (value && typeof value === "object") {
        out[String(item.name).slice(KV_PREFIX.length)] = value;
      }
    }
    if (page.list_complete || !page.cursor) break;
    cursor = page.cursor;
  }
  return out;
}
