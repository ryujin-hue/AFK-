/**
 * Firebase Realtime Database REST helper for Cloudflare Pages Functions.
 *
 * The browser never talks to Firebase directly. Every read/write goes through
 * these Pages Functions, which hold the credentials in environment variables:
 *
 *   FIREBASE_DB_URL      https://<project>-default-rtdb.<region>.firebasedatabase.app
 *   FIREBASE_DB_AUTH     legacy database secret, OAuth2 access token or ID token
 *   FIREBASE_SERVICE_ACCOUNT  (optional) service account JSON -> ID token minted here
 *   FIREBASE_API_KEY     (optional) only needed with FIREBASE_SERVICE_ACCOUNT
 *
 * A legacy database secret is sent as ?auth=<secret>. A Google token
 * (ya29.* or a JWT) is sent as Authorization: Bearer <token>. With a service
 * account JSON we mint a short lived ID token ourselves (no npm dependency).
 */

const REQUEST_TIMEOUT_MS = 8000;
const ID_TOKEN_TTL_MS = 50 * 60 * 1000;

let cachedToken = { value: "", expiresAt: 0 };

export function firebaseConfigured(env) {
  return !!(env && env.FIREBASE_DB_URL && String(env.FIREBASE_DB_URL).trim() !== "");
}

export function sanitizeKey(name) {
  const cleaned = String(name == null ? "" : name)
    .replace(/[.#$\[\]\/]/g, "_")
    .trim();
  return cleaned.slice(0, 120) || "_";
}

function baseUrl(env) {
  return String(env.FIREBASE_DB_URL || "").replace(/\/+$/, "");
}

function looksLikeToken(value) {
  if (value.startsWith("ya29.")) return true;
  const parts = value.split(".");
  return parts.length === 3 && parts[0].startsWith("ey");
}

function pemToDer(pem) {
  const body = String(pem)
    .replace(/-----BEGIN [^-]+-----/g, "")
    .replace(/-----END [^-]+-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(body);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function base64Url(bytes) {
  let binary = "";
  const arr = new Uint8Array(bytes);
  for (let i = 0; i < arr.length; i++) binary += String.fromCharCode(arr[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function mintIdToken(env) {
  const raw = String(env.FIREBASE_SERVICE_ACCOUNT || "").trim();
  if (!raw) return "";

  let service = null;
  try {
    service = JSON.parse(raw);
  } catch (err) {
    return "";
  }
  if (!service || !service.client_email || !service.private_key) return "";

  const apiKey = String(env.FIREBASE_API_KEY || "").trim();
  if (!apiKey) return "";

  if (cachedToken.value && Date.now() < cachedToken.expiresAt) return cachedToken.value;

  const issuedAt = Math.floor(Date.now() / 1000);
  const header = { alg: "RS256", typ: "JWT" };
  const payload = {
    iss: service.client_email,
    sub: service.client_email,
    aud: "https://identitytoolkit.googleapis.com/google.identity.identitytoolkit.v1.IdentityToolkit",
    iat: issuedAt,
    exp: issuedAt + 3600,
    uid: "afk-monitor",
  };

  const encode = (obj) => base64Url(new TextEncoder().encode(JSON.stringify(obj)));
  const unsigned = encode(header) + "." + encode(payload);

  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(service.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const customToken = unsigned + "." + base64Url(new Uint8Array(signature));

  const response = await fetch(
    "https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=" + encodeURIComponent(apiKey),
    {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ token: customToken, returnSecureToken: true }),
    }
  );
  if (!response.ok) return "";
  const body = await response.json().catch(() => ({}));
  const token = body && body.idToken ? String(body.idToken) : "";
  if (token) {
    cachedToken = { value: token, expiresAt: Date.now() + ID_TOKEN_TTL_MS };
  }
  return token;
}

async function authFor(env) {
  const raw = String((env && env.FIREBASE_DB_AUTH) || "").trim();
  if (raw) {
    if (raw.startsWith("{")) {
      const minted = await mintIdToken(env);
      if (minted) return { headers: { Authorization: "Bearer " + minted }, query: "" };
    }
    if (looksLikeToken(raw)) {
      return { headers: { Authorization: "Bearer " + raw }, query: "" };
    }
    return { headers: {}, query: "?auth=" + encodeURIComponent(raw) };
  }

  const minted = await mintIdToken(env);
  if (minted) return { headers: { Authorization: "Bearer " + minted }, query: "" };
  return { headers: {}, query: "" };
}

export async function firebaseRequest(env, method, path, body) {
  const auth = await authFor(env);
  const url = baseUrl(env) + path + auth.query;

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const init = {
      method,
      headers: Object.assign({ "content-type": "application/json" }, auth.headers),
      signal: controller.signal,
    };
    if (body !== undefined) init.body = JSON.stringify(body);

    const response = await fetch(url, init);
    const text = await response.text();
    let parsed = null;
    if (text) {
      try {
        parsed = JSON.parse(text);
      } catch (err) {
        parsed = text;
      }
    }
    if (!response.ok) {
      const message =
        parsed && typeof parsed === "object" && parsed.error
          ? parsed.error
          : "HTTP " + response.status;
      throw new Error("Firebase RTDB: " + message);
    }
    return parsed;
  } finally {
    clearTimeout(timer);
  }
}

export async function firebaseGetPlayer(env, key) {
  const data = await firebaseRequest(env, "GET", "/players/" + encodeURIComponent(key) + ".json");
  return data && typeof data === "object" ? data : null;
}

export async function firebasePatchPlayer(env, key, patch) {
  return firebaseRequest(env, "PATCH", "/players/" + encodeURIComponent(key) + ".json", patch);
}

export async function firebaseDeletePlayer(env, key) {
  return firebaseRequest(env, "DELETE", "/players/" + encodeURIComponent(key) + ".json");
}

export async function firebaseListPlayers(env) {
  const data = await firebaseRequest(env, "GET", "/players.json");
  if (!data || typeof data !== "object" || Array.isArray(data)) return {};
  return data;
}
