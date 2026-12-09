/**
 * Unified player store.
 *
 * Primary backend: Firebase Realtime Database (Spark / no-cost plan).
 * Temporary fallback: Cloudflare KV (env.AFK_KV) so an existing deployment keeps
 * working until FIREBASE_DB_URL / FIREBASE_DB_AUTH are configured. Set
 * FIREBASE_STRICT=true to forbid the fallback and fail loudly instead.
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

export function usingFirebase(env) {
  if (!firebaseConfigured(env)) return false;
  if (String(env.FIREBASE_STRICT || "").toLowerCase() === "true") return true;
  return true;
}

export function strictMode(env) {
  return String((env && env.FIREBASE_STRICT) || "").toLowerCase() === "true";
}

export function backendName(env) {
  return usingFirebase(env) ? "firebase" : "cloudflare-kv";
}

const KV_PREFIX = "player:";

export async function readPlayer(env, playerName) {
  const key = sanitizeKey(playerName);
  if (usingFirebase(env)) {
    return firebaseGetPlayer(env, key);
  }
  if (!env.AFK_KV) return null;
  const record = await env.AFK_KV.get(KV_PREFIX + key, "json");
  return record && typeof record === "object" ? record : null;
}

export async function writePlayer(env, playerName, record) {
  const key = sanitizeKey(playerName);
  if (usingFirebase(env)) {
    return firebasePatchPlayer(env, key, record);
  }
  if (!env.AFK_KV) throw new Error("Tiada FIREBASE_DB_URL dan tiada AFK_KV binding.");
  await env.AFK_KV.put(KV_PREFIX + key, JSON.stringify(record), { expirationTtl: 86400 });
  return record;
}

export async function deletePlayer(env, playerName) {
  const key = sanitizeKey(playerName);
  if (usingFirebase(env)) {
    return firebaseDeletePlayer(env, key);
  }
  if (!env.AFK_KV) throw new Error("Tiada FIREBASE_DB_URL dan tiada AFK_KV binding.");
  await env.AFK_KV.delete(KV_PREFIX + key);
  return true;
}

export async function listPlayers(env) {
  if (usingFirebase(env)) {
    return firebaseListPlayers(env);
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
