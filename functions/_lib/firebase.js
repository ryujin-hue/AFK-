/**
 * Firebase Realtime Database REST helper for Cloudflare Pages Functions.
 *
 * The browser never talks to Firebase directly. Every read and write goes through
 * these Pages Functions, which hold the credentials in environment variables:
 *
 *   FIREBASE_DB_URL            https://<project>-default-rtdb.<region>.firebasedatabase.app
 *   FIREBASE_DB_AUTH           legacy database secret, OAuth2 access token or Firebase ID token
 *   FIREBASE_SERVICE_ACCOUNT   service account JSON, minified to one line
 *   FIREBASE_API_KEY           Web API key, only used by the ID token path
 *
 * Three credential shapes are supported:
 *   1. legacy database secret  -> ?auth=<secret>          (rules enforced)
 *   2. service account + key   -> Bearer <ID token>       (rules enforced, uid afk-monitor)
 *   3. service account only    -> Bearer <OAuth2 token>   (admin access, rules bypassed)
 *
 * Path 3 exists because newer Spark projects no longer expose a database secret.
 * The credential never leaves the Pages Function in any path.
 */

const REQUEST_TIMEOUT_MS = 8000;
const TOKEN_TTL_MS = 50 * 60 * 1000;

const OAUTH_ENDPOINT = "https://oauth2.googleapis.com/token";
const IDENTITY_ENDPOINT =
  "https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken";
const RTDB_SCOPE = "https://www.googleapis.com/auth/firebase.database";
const ANON_REFRESH_ENDPOINT = "https://securetoken.googleapis.com/v1/token";
const CUSTOM_TOKEN_AUDIENCE =
  "https://identitytoolkit.googleapis.com/google.identity.identitytoolkit.v1.IdentityToolkit";

const tokenCache = {
  /* ID tokens are cached per source so a service account token can never be
     handed to an anonymous session (or the other way round). */
  id: { service: { value: "", expiresAt: 0 }, anon: { value: "", expiresAt: 0 } },
  access: { value: "", scope: "", expiresAt: 0 },
};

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
  if (!value) return false;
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

function encodeSegment(obj) {
  return base64Url(new TextEncoder().encode(JSON.stringify(obj)));
}

function parseServiceAccount(raw) {
  if (!raw) return null;
  let value = raw;
  if (typeof raw === "string") {
    const trimmed = raw.trim();
    if (!trimmed.startsWith("{")) return null;
    try {
      value = JSON.parse(trimmed);
    } catch (err) {
      return null;
    }
  }
  if (!value || !value.client_email || !value.private_key) return null;
  return value;
}

async function rsaSign(service, unsigned) {
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(service.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned)
  );
  return new Uint8Array(signature);
}

/**
 * Mint a Google OAuth2 access token from a service account (JWT bearer flow).
 * Used for Realtime Database admin access and for the Firebase Rules API.
 */
export async function mintServiceAccessToken(env, scope) {
  const service = parseServiceAccount((env && env.FIREBASE_SERVICE_ACCOUNT) || "");
  if (!service) return "";
  const wanted = scope || RTDB_SCOPE;
  const cached = tokenCache.access;
  if (cached.value && cached.scope === wanted && Date.now() < cached.expiresAt) {
    return cached.value;
  }

  const issuedAt = Math.floor(Date.now() / 1000);
  const header = { alg: "RS256", typ: "JWT" };
  const payload = {
    iss: service.client_email,
    sub: service.client_email,
    aud: "https://oauth2.googleapis.com/token",
    scope: wanted,
    iat: issuedAt,
    exp: issuedAt + 3600,
  };
  const unsigned = encodeSegment(header) + "." + encodeSegment(payload);
  const signature = await rsaSign(service, unsigned);
  const assertion = unsigned + "." + base64Url(signature);

  const endpoint = String((env && env.FIREBASE_OAUTH_ENDPOINT) || OAUTH_ENDPOINT);
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const response = await fetch(endpoint, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body:
        "grant_type=" +
        encodeURIComponent("urn:ietf:params:oauth:grant-type:jwt-bearer") +
        "&assertion=" +
        encodeURIComponent(assertion),
      signal: controller.signal,
    });
    if (!response.ok) return "";
    const body = await response.json().catch(() => ({}));
    const token = body && body.access_token ? String(body.access_token) : "";
    if (token) {
      tokenCache.access = { value: token, scope: wanted, expiresAt: Date.now() + TOKEN_TTL_MS };
    }
    return token;
  } catch (err) {
    return "";
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Mint a Firebase ID token for the service account user (uid afk-monitor).
 * The rules engine sees a normal authenticated user, so security rules apply.
 */
export async function mintIdToken(env) {
  const service = parseServiceAccount((env && env.FIREBASE_SERVICE_ACCOUNT) || "");
  if (!service) return "";
  const apiKey = String((env && env.FIREBASE_API_KEY) || "").trim();
  if (!apiKey) return "";

  const cached = tokenCache.id.service;
  if (cached.value && Date.now() < cached.expiresAt) return cached.value;

  const issuedAt = Math.floor(Date.now() / 1000);
  const header = { alg: "RS256", typ: "JWT" };
  const payload = {
    iss: service.client_email,
    sub: service.client_email,
    aud: CUSTOM_TOKEN_AUDIENCE,
    iat: issuedAt,
    exp: issuedAt + 3600,
    uid: "afk-monitor",
  };
  const unsigned = encodeSegment(header) + "." + encodeSegment(payload);
  const signature = await rsaSign(service, unsigned);
  const customToken = unsigned + "." + base64Url(signature);

  const endpoint = String((env && env.FIREBASE_IDENTITY_ENDPOINT) || IDENTITY_ENDPOINT);
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const response = await fetch(endpoint + "?key=" + encodeURIComponent(apiKey), {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ token: customToken, returnSecureToken: true }),
      signal: controller.signal,
    });
    if (!response.ok) return "";
    const body = await response.json().catch(() => ({}));
    const token = body && body.idToken ? String(body.idToken) : "";
    if (token) tokenCache.id.service = { value: token, expiresAt: Date.now() + TOKEN_TTL_MS };
    return token;
  } catch (err) {
    return "";
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Refresh an anonymous Firebase ID token from a stored refresh token.
 * No new account is created, so the refresh token can stay valid for months.
 */
export async function mintAnonymousIdToken(env) {
  const apiKey = String((env && env.FIREBASE_API_KEY) || "").trim();
  const refresh = String((env && env.FIREBASE_AUTH_REFRESH_TOKEN) || "").trim();
  if (!apiKey || !refresh) return "";

  const cached = tokenCache.id.anon;
  if (cached.value && Date.now() < cached.expiresAt) return cached.value;

  const endpoint = String((env && env.FIREBASE_SECURETOKEN_ENDPOINT) || ANON_REFRESH_ENDPOINT);
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const response = await fetch(endpoint + "?key=" + encodeURIComponent(apiKey), {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ grant_type: "refresh_token", refresh_token: refresh }),
      signal: controller.signal,
    });
    if (!response.ok) return "";
    const body = await response.json().catch(() => ({}));
    const token = body && (body.id_token || body.access_token) ? String(body.id_token || body.access_token) : "";
    if (token) tokenCache.id.anon = { value: token, expiresAt: Date.now() + TOKEN_TTL_MS };
    return token;
  } catch (err) {
    return "";
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Work out how to authenticate against Realtime Database.
 * mode: secret | token | id | admin | none
 */
export async function resolveAuth(env) {
  const raw = String((env && env.FIREBASE_DB_AUTH) || "").trim();
  if (raw) {
    if (raw.startsWith("{")) {
      const scoped = Object.assign({}, env, { FIREBASE_SERVICE_ACCOUNT: raw });
      const id = await mintIdToken(scoped);
      if (id) return { headers: {}, query: "?auth=" + encodeURIComponent(id), mode: "id" };
      const access = await mintServiceAccessToken(scoped, RTDB_SCOPE);
      if (access) return { headers: { Authorization: "Bearer " + access }, query: "", mode: "admin" };
      return { headers: {}, query: "", mode: "none" };
    }
    /* Realtime Database accepts a Firebase ID token only as ?auth=<token>.
       An OAuth2 access token (ya29.*) is sent as "Authorization: Bearer". */
    if (raw.startsWith("ya29.")) {
      return { headers: { Authorization: "Bearer " + raw }, query: "", mode: "token" };
    }
    if (looksLikeToken(raw)) {
      return { headers: {}, query: "?auth=" + encodeURIComponent(raw), mode: "token" };
    }
    return { headers: {}, query: "?auth=" + encodeURIComponent(raw), mode: "secret" };
  }

  if (parseServiceAccount((env && env.FIREBASE_SERVICE_ACCOUNT) || "")) {
    const id = await mintIdToken(env);
    if (id) return { headers: {}, query: "?auth=" + encodeURIComponent(id), mode: "id" };
    const access = await mintServiceAccessToken(env, RTDB_SCOPE);
    if (access) return { headers: { Authorization: "Bearer " + access }, query: "", mode: "admin" };
  }

  /* Anonymous session: the refresh token is renewed, no new account is made. */
  const anon = await mintAnonymousIdToken(env);
  if (anon) return { headers: {}, query: "?auth=" + encodeURIComponent(anon), mode: "id" };

  return { headers: {}, query: "", mode: "none" };
}

async function perform(env, auth, method, path, body) {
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
    return { ok: response.ok, status: response.status, parsed };
  } finally {
    clearTimeout(timer);
  }
}

export async function firebaseRequest(env, method, path, body) {
  let auth = await resolveAuth(env);
  let result = await perform(env, auth, method, path, body);

  /* A 401/403 with a database secret usually means the secret rotated.
     If a service account is available, retry once with an admin token. */
  if ((result.status === 401 || result.status === 403) && auth.mode !== "admin") {
    const access = await mintServiceAccessToken(env, RTDB_SCOPE);
    if (access) {
      auth = { headers: { Authorization: "Bearer " + access }, query: "", mode: "admin" };
      result = await perform(env, auth, method, path, body);
    }
  }

  if (!result.ok) {
    const message =
      result.parsed && typeof result.parsed === "object" && result.parsed.error
        ? result.parsed.error
        : "HTTP " + result.status;
    throw new Error("Firebase RTDB: " + message);
  }
  return result.parsed;
}

export async function firebaseGetPlayer(env, key) {
  const data = await firebaseRequest(env, "GET", "/players/" + encodeURIComponent(key) + ".json");
  return data && typeof data === "object" ? data : null;
}

export async function firebasePatchPlayer(env, key, patch) {
  return firebaseRequest(env, "PATCH", "/players/" + encodeURIComponent(key) + ".json", patch);
}

export async function firebasePutPlayer(env, key, record) {
  return firebaseRequest(env, "PUT", "/players/" + encodeURIComponent(key) + ".json", record);
}

export async function firebaseDeletePlayer(env, key) {
  return firebaseRequest(env, "DELETE", "/players/" + encodeURIComponent(key) + ".json");
}

export async function firebaseListPlayers(env) {
  const data = await firebaseRequest(env, "GET", "/players.json");
  if (!data || typeof data !== "object" || Array.isArray(data)) return {};
  return data;
}
