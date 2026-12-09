# AFK Monitor — Telemetry HUD (Firebase RTDB)

**A tactical, installable dashboard for Roblox AFK sessions** — live session timers, ping/FPS telemetry, stat gains, instant offline detection and a rich Discord telemetry feed, driven by a NextUI client built for Delta Executor on mobile.

[![Live demo](https://img.shields.io/badge/live-https%3A%2F%2Fafk--monitor.pages.dev-B8FF3B?style=flat-square)](https://afk-monitor.pages.dev)
[![Database](https://img.shields.io/badge/Firebase_RTDB-Spark_plan-FFCA28?style=flat-square&logo=firebase)](https://firebase.google.com/docs/database)
[![Stack](https://img.shields.io/badge/Cloudflare_Pages-F38020?style=flat-square&logo=cloudflare)](https://pages.cloudflare.com)
[![PWA](https://img.shields.io/badge/PWA-installable-38BDF8?style=flat-square)](https://afk-monitor.pages.dev)
[![Version](https://img.shields.io/badge/client-v3.3-FFB020?style=flat-square)](#)

> **Storage moved to Firebase Realtime Database (Spark / no-cost).** The browser never talks to Firebase. Every read and write goes through the Cloudflare Pages Functions, so no credential is ever exposed to the client or to the public repository.

> **Live status:** Firebase RTDB is **active** on `tgsa-d6585` (region `asia-southeast1`). The dashboard answers `"backend": "firebase"` with `"degraded": false`; records live at `/players/<robloxUserId>`; the database stays private (unauthenticated reads return *Permission denied*).

---

## Architecture

```
Roblox client (afk-monitor.lua)
        |  POST /api/update   (x-api-key: API_SECRET)
        v
Cloudflare Pages Functions  ──►  Firebase Realtime Database
        |  GET  /api/status        /players/<sanitizedName>
        |  DELETE /api/delete       /players.json
        v
Dashboard (public/index.html) polls /api/status every 10 s (cache: no-store)
```

| Piece | Role |
| --- | --- |
| `functions/_lib/firebase.js` | Firebase REST client + three auth modes: legacy secret, service account → OAuth2 token (admin) or service account + Web API key → ID token (rules enforced) |
| `functions/_lib/store.js` | Unified store: Firebase primary, Cloudflare KV fallback, canonical `userId` keys |
| `functions/api/*.js` | The three endpoints the client and dashboard talk to |
| `firebase.rules.json` | Spark-safe RTDB rules: nothing is public, writes require auth |
| `tools/` | Publish rules, migrate players, verify the connection, bootstrap an anonymous session, connect Pages |

---

## Part 1 — Firebase Realtime Database on the Spark (no-cost) plan

### 1.0 This project, ready to connect

| Item | Value |
| --- | --- |
| Firebase project id | `tgsa-d6585` |
| Database instance | `tgsa-d6585-default-rtdb` |
| Region | `asia-southeast1` |
| Database URL | `https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app` |
| Storage path | `/players/<robloxUserId>.json` — sanitized player name only as a fallback |
| Rules file | `firebase.rules.json` |

```
https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app
```

> The short alias `https://tgsa-d6585-default-rtdb.firebaseio.com` is **not** the address of this database. It answers `404` with a `correctUrl` hint, because the instance lives in `asia-southeast1`. Always use the `.firebasedatabase.app` host.

> **Identity Platform is not enabled on this project** — `accounts:signUp` answers `CONFIGURATION_NOT_FOUND`. The **legacy database secret** and the **service account admin token** need neither. The **ID token** paths (B and C) need the Anonymous provider enabled first, which is one toggle in the console.

### 1.1 Create the project (skip if the project already exists)

1. Open [console.firebase.google.com](https://console.firebase.google.com) → **Add project**.
2. Analytics **off** (not needed, and it keeps you inside the Spark plan).
3. **Build → Realtime Database → Create Database**: location closest to your players
   (Malaysia/Singapore → `asia-southeast1`), security rules **Start in locked mode**.
4. Copy the **Database URL** from the Data tab — it always ends in
   `.firebasedatabase.app` for the region you picked.

### 1.2 Lock down the rules

**Console route:** Realtime Database → **Rules tab** → paste the contents of
`firebase.rules.json` → **Publish**.

**Script route** (needs a service account, see 1.3):

```
node tools/publish-firebase-rules.mjs --project tgsa-d6585 --service-account ./service-account.json
```

**Firebase CLI route** (log in once with the browser, then publish):

```
firebase login --non-interactive --no-localhost   # prints a URL + session id
firebase login <authorizationCode>              # completes the login
firebase deploy --only database --project tgsa-d6585
```

The CLI token carries the `firebase` and `cloud-platform` scopes, so it can publish
the rules and read the database directly. `firebase.json` in the repo root points the CLI at
`firebase.rules.json`.

What the rules actually enforce:

| Rule | Effect |
| --- | --- |
| root `".read": false` / `".write": false` | anonymous traffic can neither read nor write anything |
| `players` → `"auth != null"` | only an authenticated request (the Pages Function with the database secret, or a service-account admin token) may read or write the player records |
| per-field `.validate` | types and maximum lengths are checked, unknown fields are rejected, so a malformed payload cannot bloat the database |
| `.indexOn` | `updatedAt` and `status` are indexed, so the status query stays cheap |

### 1.3 Get credentials

**Path A — legacy database secret (this project)**

Realtime Database → **Secret** tab, or **Project settings → Service accounts → Database secrets**.
Copy the secret → `FIREBASE_DB_AUTH`. It is sent as `?auth=<secret>` and the rules see
`auth != null`, so the rules are enforced.

**Path B — service account (any project, no secret tab needed)**

**Project settings → Service accounts → Generate new private key** (downloads a JSON file) →
`FIREBASE_SERVICE_ACCOUNT`. The Pages Function mints a short lived OAuth2 access token
from it (RS256 JWT bearer flow) and caches it for 50 minutes — no npm dependency, no admin SDK.

**Path C — anonymous session (Web API key only, no secret tab, no service account)**

1. **Authentication → Sign-in method → Anonymous → Enable** (one toggle, free on Spark).
2. `node tools/bootstrap-anonymous-auth.mjs --api-key <WEB-API-KEY>` → it creates one anonymous
   session, proves it can read and write the database, and prints the refresh token.
3. Store `FIREBASE_API_KEY` + `FIREBASE_AUTH_REFRESH_TOKEN` in the Pages env.

The refresh token renews the ID token forever, so no extra account is created and the rules
still apply (`auth != null`).

> **Transport note:** Realtime Database accepts a Firebase **ID token only as `?auth=<token>`** — putting it in an `Authorization: Bearer` header answers *401 Unauthorized request*. Only an OAuth2 access token (the service-account admin token, `ya29.…`) belongs in the Bearer header. The backend handles both automatically.

| Credential in the Pages env | Auth sent to RTDB | Rules |
| --- | --- | --- |
| `FIREBASE_DB_AUTH` = legacy secret | `?auth=<secret>` | enforced |
| `FIREBASE_SERVICE_ACCOUNT` + `FIREBASE_API_KEY` | `Bearer <ID token>` | enforced |
| `FIREBASE_API_KEY` + `FIREBASE_AUTH_REFRESH_TOKEN` | `Bearer <ID token>` | enforced |
| `FIREBASE_SERVICE_ACCOUNT` only | `Bearer <OAuth2 token>` | admin access (rules bypassed, still private) |

### 1.4 Cloudflare Pages environment variables

**Workers & Pages → afk-monitor → Settings → Environment variables** (Production):

| Variable | Type | Value |
| --- | --- | --- |
| `API_SECRET` | Secret | your existing 32+ character secret |
| `FIREBASE_DB_URL` | Text | `https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app` |
| `FIREBASE_DB_AUTH` | Secret | legacy database secret (Path A) |
| `FIREBASE_SERVICE_ACCOUNT` | Secret | service account JSON, minified to one line (Path B, optional) |
| `FIREBASE_API_KEY` | Secret | Web API key (Path B or C, optional) |
| `FIREBASE_AUTH_REFRESH_TOKEN` | Secret | anonymous refresh token (Path C, optional) |
| `FIREBASE_STRICT` | Text | `true` to forbid the KV fallback |

Service account JSON on one line (minified, no newlines):

```
node -e "const j=require('./service-account.json');console.log(JSON.stringify(j))"
```

From the CLI instead (needs a Cloudflare API token):

```
npx wrangler pages secret put FIREBASE_DB_AUTH --project-name afk-monitor
npx wrangler pages secret put FIREBASE_SERVICE_ACCOUNT --project-name afk-monitor
npx wrangler pages secret put FIREBASE_API_KEY --project-name afk-monitor
```

`FIREBASE_DB_URL` is plain text and can be typed straight into the dashboard, or set with
`npx wrangler pages secret put FIREBASE_DB_URL --project-name afk-monitor`.

Then **redeploy** so the new variables are picked up — a push to `main` does it through
GitHub Actions, or:

```
npx wrangler pages deploy --project-name afk-monitor --branch main
```

### 1.5 Move the existing players over

The store is empty on day one, so the players that live in Cloudflare KV today are copied
across with the migration script. It writes each record with PUT (history included) and
re-keys it by Roblox user id:

```
node tools/migrate-to-firebase.mjs --secret "<database secret>" \
  --source https://afk-monitor.pages.dev/api/status
```

Add `--cleanup` to also drop the old name-keyed entries, and `--dry-run` to preview
the list first.

### 1.6 Verify

```
curl -s https://afk-monitor.pages.dev/api/status
```

The response carries `"backend": "firebase"` once the variables are active, plus
`"effective"` and `"degraded"`. The dashboard toolbar shows the same badge
(**Firebase RTDB** in lime, **Firebase RTDB (KV fallback)** in red during a Firebase outage,
**Cloudflare KV** in amber while the fallback is active).

The database itself stays private — no credential, no access:

```
curl -s https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app/players.json
# {"error":"Permission denied"}
```

### 1.7 Spark limits and how this design stays inside them

| Spark limit | How the design stays under it |
| --- | --- |
| 1 GB storage | One small object per player (`/players/<userId>`), typically < 1 KB each |
| 10 GB / month download | The Pages Function polls Firebase server-side; the browser never downloads the database directly. Dashboard polling is the only driver |
| 100 simultaneous connections | Zero browser connections to Firebase — only the Pages Functions talk to RTDB, so a hundred dashboards still use one connection at a time |
| Write cost | Every report is one write; identical payloads are skipped server-side |

If you run many dashboards, raise the dashboard refresh interval (10 s → 15–30 s) to cut download traffic.

### 1.8 The KV fallback (and when to switch it off)

The store uses Firebase whenever `FIREBASE_DB_URL` is set, and falls back to the old
Cloudflare KV binding in two situations:

1. **Migration window** — the variables are not set yet, so an existing deployment keeps working
   with no downtime.
2. **Short Firebase outage** — if a Firebase call fails, the same request is served from KV and
   the dashboard badge turns red. Nothing goes dark while Firebase recovers.

Set `FIREBASE_STRICT=true` to remove the fallback entirely: a Firebase error then becomes a
visible error instead of a silent fallback. Remove the KV binding in
`wrangler.jsonc` once Firebase is verified and you want the switch to be final.


---

## What v3.3 fixes on the client

| Symptom | Root cause | Fix |
| --- | --- | --- |
| Account disconnects after ~3 idle kicks | Anti-AFK fired on **every** `Idled` event, and used `mousemoverel` | **Cooldown gate** (default 60 s), `mousemoverel` removed, counter only advances when the action really ran |
| Dashboard shows OFFLINE with reason "tidak diketahui" | The client never sent a reason | Every exit path sends an explicit reason (Roblox error text, disconnect, manual stop, UI close, session limit) |
| Reset does not sync back to 0j 0m 0s | `durationSec = 0` was swallowed by a fallback to the stored value | Reset POSTs `durationSec: 0, duration: "0j 0m 0s", reset: true, sessionNonce`; the API honours `0` and the dashboard snaps the timer to zero |

---

## Key features

- **Rate-limited anti-AFK** — one idle action per cooldown window, no cursor movement, one log line per real trigger.
- **Explicit offline reasons** — kick, disconnect, manual stop, UI close and session limit all arrive with a readable reason.
- **Instant reset sync** — the dashboard counter drops to zero in the same second.
- **Session timer limit** — auto-stop after X hours (0 = unlimited) plus a final summary.
- **Smart auto-rejoin** — retry delay plus a maximum attempt count.
- **Disconnect history** — the last 5 reasons with timestamps are stored on-device; the latest one is shown on the dashboard.
- **Per-game profile** — optional separate settings per `game.PlaceId`.
- **Battery throttling** — Battery Saver doubles the report interval (Anti-AFK is never throttled).
- **1-tap server hop** — public servers come from the Roblox Games API, then the client hops to another one.
- **Daily summary + watchdog** — per-day totals and a Degraded flag after three failed reports in a row.
- **Discord telemetry** — cached logos, dynamic colours, live message editing, critical ping, granular filters, 429 guard.
- **PWA** — app shell, offline launch, home-screen icon.

---

## Setup

### Cloudflare Pages project

```bash
git clone https://github.com/ryujin-hue/AFK-.git
cd AFK-
npm install
npm test        # 10 unit tests against a mock Realtime Database
export CLOUDFLARE_API_TOKEN=...
export CLOUDFLARE_ACCOUNT_ID=...
npx wrangler pages deploy --project-name afk-monitor --branch main
```

### Using the Roblox script

1. Copy `afk-monitor.lua` into Delta Executor, Autoexecute, or any executor supporting `http_request` and `writefile`.
2. **Integrasi** tab → paste the API secret, enable **Hantar ke Web Dashboard**.
3. **Utama** tab → **Mula Laporan**.

Settings live in the NextUI config `default` and in `AFKMonitor/afk-monitor.json` on the device. Secrets are never committed.

---

## API reference

### `POST /api/update`

Header `x-api-key: <API_SECRET>`. Writes `/players/<userId>` on Firebase (read → patch). The Roblox user id is the canonical key; the sanitized player name is only a fallback when the client cannot report a user id.

```json
{
  "player": "RyuDev", "userId": 1234567, "displayName": "RyuDev",
  "avatarUrl": "https://tr.rbxcdn.com/.../AvatarHeadshot/Png/noFilter",
  "gameIconUrl": "https://tr.rbxcdn.com/.../Image/Png/noFilter",
  "status": "offline", "reason": "Kick / disconnect: You have been kicked",
  "intervalMin": 10, "game": "Blox Fruits", "type": "Anime / RPG",
  "duration": "1j 20m 05s", "durationSec": 4805, "startedAt": 1757385000,
  "ping": 82, "pingMs": 82, "fps": 58, "serverPlayers": 14, "serverMaxPlayers": 40,
  "antiAfk": 6, "autoClick": true, "autoRejoin": true,
  "stats": "Level: 2400", "statGains": "Level: 2400 (+12)",
  "lastDisconnect": "Keluar daripada permainan / Disconnect (2026-12-09 22:14:03 UTC)",
  "disconnects": 4, "reset": false, "sessionNonce": "1757385000",
  "placeId": 2753915549, "gameId": 994732206
}
```

- `durationSec: 0` is honoured exactly — never replaced by the stored duration.
- `reset: true` zeroes the record, clears gains, closes it (`endedAt`) and stores the reason.
- Identical payloads **skip the write** and answer with `"skipped": true`.
- The key is the Roblox `userId`; without one the player name is sanitized (`. # $ [ ] /` → `_`). The original name always stays in `player`.

### `GET /api/status`

`Cache-Control: no-store, no-cache, must-revalidate`. Reads `/players.json`, drops records older than 24 h, sorts online first then by latest `updatedAt`, and reports `online` / `offline` / `disconnects` / `expired` / `backend` plus `effective` / `degraded` / `lastError` — the last three tell you whether Firebase answered or the KV fallback did.

### `DELETE /api/delete?player=<name>`

Header `x-api-key: <API_SECRET>`. Deletes `/players/<sanitizedName>`.

---

## Tuning guide

**`ANTI_AFK_COOLDOWN` (default 60 s).** The cooldown is the whole fix for the disconnects. Start at **60 s**; raise to **120–180 s** if you still get kicked; drop to **30 s** if you never do. Slider: **Automasi → Cooldown Anti-AFK**.

**Report interval vs Firebase.** One report = one RTDB write. At a 10-minute interval a single account writes ~144 times/day. Three accounts ≈ 432 writes/day — fine for RTDB, and the free Spark plan is far more generous than the old KV write cap. Still, enable **Battery Saver** (doubles the interval) on mobile.

**Dashboard refresh interval.** The dashboard polls the Pages Function every 10 s (`REFRESH_MS` in `public/index.html`). Raise it to 15–30 s if you run many dashboards — that is what drives Firebase download traffic.

**Webhook live-edit mode.** Turn **Edit Mesej Status (Anti-Spam)** on when the channel gets noisy: the first periodic report posts a message and remembers its id, later periodic reports `PATCH` that message, and critical events always post a new message so push notifications still fire.

**Ping warning.** Fires above **250 ms** with a 5-minute cooldown. The Discord ping id is attached **only** to critical alerts.

---

## Testing checklist (Delta Android + Firebase + Discord + Pages)

**Backend first (no game needed):**

1. `npm test` → 10/10 green (mock Realtime Database + mock Google token endpoints).
2. Publish the rules: console → Realtime Database → Rules → paste `firebase.rules.json` → Publish (or `node tools/publish-firebase-rules.mjs --service-account ./sa.json`).
3. `node tools/migrate-to-firebase.mjs --secret "<database secret>"` → the existing player shows up in the Firebase console under `/players/<userId>`.
4. `curl -s https://afk-monitor.pages.dev/api/status | head -c 200` → `"backend":"firebase"` and `"degraded":false`.
5. `curl -s https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app/players.json` → *Permission denied* — the database stays private without a credential.

**On the device (Delta Android):**

6. **Integrasi** → paste the API secret, enable the dashboard toggle. **Utama → Mula Laporan** → the card appears in seconds.
7. Toolbar badge shows **Firebase RTDB** (lime). It turns red **Firebase RTDB (KV fallback)** only while Firebase itself is failing.
8. **Utama → Reset Sesi** → the dashboard timer snaps to `0j 00m 00s` immediately.
9. Idle ~2 minutes → the anti-AFK counter rises by **1**, not several (cooldown proven).
10. Get kicked → the dashboard flips OFFLINE within seconds with the **real Roblox message** and the rotation counter increases.
11. **Uji Webhook Discord** → the toast shows the exact HTTP status (`200`/`204` or the raw error code).
12. **Edit Mesej Status** on → the first periodic report creates a message, the next one edits it, a disconnect creates a new one.
13. **Server Hop** → the client joins another public server of the same game.
14. Stop the session → the daily summary shows total time, anti-AFK count and disconnects.
15. Block the network → after three reports the UI shows **Degraded** and an amber embed is sent.
16. Firebase console → **Realtime Database → Data** shows `/players/<userId>` updating live, and the rules reject an unauthenticated read (`Permission denied`).

---

## License

MIT — see [LICENSE](LICENSE).
