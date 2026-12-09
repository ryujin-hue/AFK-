# AFK Monitor — Telemetry HUD (Firebase RTDB)

**A tactical, installable dashboard for Roblox AFK sessions** — live session timers, ping/FPS telemetry, stat gains, instant offline detection and a rich Discord telemetry feed, driven by a NextUI client built for Delta Executor on mobile.

[![Live demo](https://img.shields.io/badge/live-https%3A%2F%2Fafk--monitor.pages.dev-B8FF3B?style=flat-square)](https://afk-monitor.pages.dev)
[![Database](https://img.shields.io/badge/Firebase_RTDB-Spark_plan-FFCA28?style=flat-square&logo=firebase)](https://firebase.google.com/docs/database)
[![Stack](https://img.shields.io/badge/Cloudflare_Pages-F38020?style=flat-square&logo=cloudflare)](https://pages.cloudflare.com)
[![PWA](https://img.shields.io/badge/PWA-installable-38BDF8?style=flat-square)](https://afk-monitor.pages.dev)
[![Version](https://img.shields.io/badge/client-v3.3-FFB020?style=flat-square)](#)

> **Storage moved to Firebase Realtime Database (Spark / no-cost).** The browser never talks to Firebase. Every read and write goes through the Cloudflare Pages Functions, so no credential is ever exposed to the client or to the public repository.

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
| `functions/_lib/firebase.js` | Firebase REST client + auth (legacy secret, OAuth2 token or service account → ID token) |
| `functions/_lib/store.js` | Unified store: Firebase primary, Cloudflare KV fallback for the migration window |
| `functions/api/*.js` | The three endpoints the client and dashboard talk to |
| `firebase.rules.json` | Spark-safe RTDB rules: nothing is public, writes require auth |

---

## Part 1 — Firebase Realtime Database on the Spark (no-cost) plan

### 1.1 Create the project

1. Open [console.firebase.google.com](https://console.firebase.google.com) → **Add project**.
2. Project name: `afk-monitor` (any name works). Analytics **off** (not needed, and it keeps you inside the Spark plan).
3. After the project is ready: **Build → Realtime Database → Create Database**.
   - Location: pick the one closest to your players (for Malaysia/Singapore: `asia-southeast1`).
   - Security rules: **Start in locked mode**.
4. Copy the **Database URL** shown on the Data tab:
   - New projects: `https://<project>-default-rtdb.asia-southeast1.firebasedatabase.app`
   - Older projects: `https://<project>.firebaseio.com`

### 1.2 Lock down the rules

**Realtime Database → Rules tab** → paste the contents of `firebase.rules.json` → **Publish**.

Every read and write requires an authenticated request (`"auth != null"`), so the database is never public. Your dashboard still works because the Pages Function authenticates server-side.

### 1.3 Get credentials

Pick **one** of the two paths:

**Path A — service account (recommended, works for every new Spark project)**

1. **Project settings → Service accounts → Generate new private key** (downloads a JSON file).
2. **Project settings → General → Web API Key** → copy the key.
3. Keep the JSON file safe. Its three fields are used: `client_email`, `private_key`, `project_id`.

The backend mints a short-lived ID token itself (RS256 custom token → Identity Toolkit) and caches it for 50 minutes — no npm dependency, no admin SDK.

**Path B — legacy database secret (older projects only)**

Realtime Database → **Secret** tab → copy the secret. Newer projects no longer show this tab, so use Path A if the secret is missing.

### 1.4 Cloudflare Pages environment variables

**Workers & Pages → afk-monitor → Settings → Environment variables** (Production):

| Variable | Type | Value |
| --- | --- | --- |
| `API_SECRET` | Secret | your existing 32+ character secret |
| `FIREBASE_DB_URL` | Text | `https://<project>-default-rtdb.<region>.firebasedatabase.app` |
| `FIREBASE_DB_AUTH` | Secret | legacy database secret (Path B) **or** an OAuth2 access token (`ya29.…`) |
| `FIREBASE_SERVICE_ACCOUNT` | Secret | service account JSON, minified to one line (Path A) |
| `FIREBASE_API_KEY` | Secret | Web API key — only needed with Path A |
| `FIREBASE_STRICT` | Text | `true` to forbid the KV fallback |

Service account JSON on one line (minified, no newlines):

```bash
node -e "const j=require('./service-account.json');console.log(JSON.stringify(j))"
```

From the CLI instead:

```bash
npx wrangler pages secret put FIREBASE_DB_AUTH --project-name afk-monitor
npx wrangler pages secret put FIREBASE_SERVICE_ACCOUNT --project-name afk-monitor
npx wrangler pages secret put FIREBASE_API_KEY --project-name afk-monitor
```

Then **redeploy** so the new variables are picked up:

```bash
npx wrangler pages deploy --project-name afk-monitor --branch main
```

### 1.5 Verify

```bash
curl -s https://afk-monitor.pages.dev/api/status
```

The response carries `"backend": "firebase"` once the variables are active. The dashboard toolbar shows the same badge (**Firebase RTDB** in lime, **Cloudflare KV** in amber) so you always know which store is live.

### 1.6 Spark limits and how this design stays inside them

| Spark limit | How the design stays under it |
| --- | --- |
| 1 GB storage | One small object per player (`/players/<name>`), typically < 1 KB each |
| 10 GB / month download | The Pages Function polls Firebase server-side; the browser never downloads the database directly. Dashboard polling is the only driver |
| 100 simultaneous connections | Zero browser connections to Firebase — only the Pages Functions talk to RTDB, so a hundred dashboards still use one connection at a time |
| Write cost | Every report is one write; identical payloads are skipped server-side |

If you run many dashboards, raise the dashboard refresh interval (10 s → 15–30 s) to cut download traffic.

### 1.7 Migration note (KV fallback)

The store uses Firebase whenever `FIREBASE_DB_URL` is set. Until then it falls back to the old Cloudflare KV binding so an existing deployment keeps working with no downtime. Set `FIREBASE_STRICT=true` (or remove the KV binding) once Firebase is verified to make the switch final.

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

Header `x-api-key: <API_SECRET>`. Writes `/players/<sanitizedName>` on Firebase (read → patch).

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
- Player names are sanitized for Firebase keys (`. # $ [ ] /` → `_`); the original name is kept in `player`.

### `GET /api/status`

`Cache-Control: no-store`. Reads `/players.json`, drops records older than 24 h, sorts online first then by latest `updatedAt`, and reports `online` / `offline` / `disconnects` / `expired` / `backend`.

### `DELETE /api/delete?player=<name>`

Header `x-api-key: <API_SECRET>`. Deletes `/players/<sanitizedName>`.

---

## Tuning guide

**`ANTI_AFK_COOLDOWN` (default 60 s).** The cooldown is the whole fix for the disconnects. Start at **60 s**; raise to **120–180 s** if you still get kicked; drop to **30 s** if you never do. Slider: **Automasi → Cooldown Anti-AFK**.

**Report interval vs Firebase.** One report = one RTDB write. At a 10-minute interval a single account writes ~144 times/day. Three accounts ≈ 432 writes/day — fine for RTDB, and the free Spark plan is far more generous than the old KV write cap. Still, enable **Battery Saver** (doubles the interval) on mobile.

**Dashboard refresh interval.** The dashboard polls the Pages Function every 10 s (`REFRESH_MS` in `public/index.html`). Raise it to 15–30 s if you run many dashboards — that is what drives Firebase download traffic.

**Webhook live-edit mode.** Turn **Edit Mesej Status (Anti-Spam)** on when the channel gets noisy: the first periodic report posts a message and remembers its id, later periodic reports `PATCH@@ that message, and critical events always post a new message so push notifications still fire.

**Ping warning.** Fires above **250 ms** with a 5-minute cooldown. The Discord ping id is attached **only** to critical alerts.

---

## Testing checklist (Delta Android + Firebase + Discord + Pages)

1. **Integrasi** → paste the API secret, enable the dashboard toggle. **Utama → Mula Laporan** → the card appears in seconds.
2. Toolbar badge shows **Firebase RTDB** once `FIREBASE_DB_URL` is set (it shows **Cloudflare KV** while the fallback is active).
3. **Utama → Reset Sesi** → the dashboard timer snaps to `0j 00m 00s` immediately.
4. Idle ~2 minutes → the anti-AFK counter rises by **1**, not several (cooldown proven).
5. Get kicked → the dashboard flips OFFLINE within seconds with the **real Roblox message** and the rotation counter increases.
6. **Uji Webhook Discord** → the toast shows the exact HTTP status (`200`/`204` or the raw error code).
7. **Edit Mesej Status** on → the first periodic report creates a message, the next one edits it, a disconnect creates a new one.
8. **Server Hop** → the client joins another public server of the same game.
9. Stop the session → the daily summary shows total time, anti-AFK count and disconnects.
10. Block the network → after three reports the UI shows **Degraded** and an amber embed is sent.
11. Firebase console → **Realtime Database → Data** shows `/players/<name>` updating live, and the rules reject an unauthenticated read.

---

## License

MIT — see [LICENSE](LICENSE).
