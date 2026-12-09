# AFK Monitor

**Live dashboard for Roblox AFK sessions** — see how long every account has been AFK, in real time, from any device.

[![Live demo](https://img.shields.io/badge/live-https%3A%2F%2Fafk--monitor.pages.dev-00f5ff?style=flat-square)](https://afk-monitor.pages.dev)
[![Stack](https://img.shields.io/badge/Cloudflare_Pages-F38020?style=flat-square&logo=cloudflare)](https://pages.cloudflare.com)
[![KV](https://img.shields.io/badge/Workers_KV-a855f7?style=flat-square)](https://developers.cloudflare.com/kv/)
[![PWA](https://img.shields.io/badge/PWA-installable-22c55e?style=flat-square)](https://afk-monitor.pages.dev)
[![License](https://img.shields.io/badge/license-MIT-0ea5e9?style=flat-square)](LICENSE)

---

## Preview

The dashboard is a dark, installable PWA with a KPI row, a live player grid and per-game filtering.

| Area | What you get |
| --- | --- |
| **Top bar** | Brand, live/offline indicator, pause auto-refresh, install as app, export (JSON + CSV), admin key |
| **KPI row** | Tracked players, active now, silent (>15 min), average ping, longest session |
| **Player card** | Live AFK counter (ticks every second), ping, anti-AFK count, auto-click state, report age, game stat chips |
| **Toolbar** | Instant search, game-type filter chips, sort (latest / longest / ping / name), active-only toggle |
| **Empty state** | Actionable setup steps instead of a blank screen |

The in-game client mirrors the same idea: a **Status** command center with a big live timer and one-tap controls, a **Web** tab for the dashboard connection, and a **Settings** tab.

---

## Key features

- **Real-time duration** — the client sends `startedAt` (unix seconds); the dashboard derives the counter itself, so it stays correct even between reports and never depends on a client clock.
- **Game-aware stats** — the client detects the genre (RPG, simulator, farming, tycoon, obby, PvP…) and ships the matching leaderboard values as chips, colour-coded per genre.
- **Instant player list** — every report also updates a player index, so a new card appears in seconds instead of waiting for the edge-cached KV key list.
- **Installable PWA** — app shell, offline launch, home-screen icon, iOS/Android meta tags.
- **Zero friction** — one toggle starts reporting, one click pushes a manual report, one field clears a mistake.
- **Two reporting channels** — Discord webhook embeds and the web dashboard, on the same interval.
- **Anti-AFK + auto click** — idle-kick protection and an optional jittered auto clicker.
- **Durable by design** — records expire after 24 h; the client stores its settings on-device (or in the NextUI config).

---

## Quick start

```bash
git clone https://github.com/ryujin-hue/AFK-.git
cd AFK-
npm install
export CLOUDFLARE_API_TOKEN=...      # from Cloudflare → My Profile → API Tokens
export CLOUDFLARE_ACCOUNT_ID=...
npx wrangler pages deploy --project-name afk-monitor --branch main
```

Then in Roblox: paste `afk-monitor.lua` into your executor → **Web** tab → paste the API secret → enable **Send to Web Dashboard** → **Status** tab → **Start reporting**.

That is the whole setup. The first card shows up within seconds.

---

## Full setup

### 1. Cloudflare Pages project

Create a Pages project (framework preset **None**, output directory `public`) and connect it to this repository, or deploy from the CLI.

```bash
npm install
npx wrangler pages deploy --project-name afk-monitor --branch main
```

### 2. KV namespace

The dashboard stores player records in Workers KV.

```bash
npx wrangler kv namespace create AFK_KV
```

Bind it in `wrangler.jsonc` — the variable name **must** be `AFK_KV`:

```jsonc
"kv_namespaces": [
  { "binding": "AFK_KV", "id": "<your namespace id>" }
]
```

### 3. API secret

```bash
npx wrangler pages secret put API_SECRET --project-name afk-monitor
```

Use a long random string (32+ characters). This is the only credential the client needs.

### 4. Deploy and verify

```bash
curl -s https://afk-monitor.pages.dev/api/status
```

```json
{ "ok": true, "count": 0, "serverTime": 1757390000000, "players": [] }
```

### 5. Continuous deployment (optional)

`.github/workflows/deploy.yml` deploys on every push to `main`. Add these repository secrets:

| Secret | Value |
| --- | --- |
| `CLOUDFLARE_API_TOKEN` | Cloudflare API token (Pages + Workers KV + Workers Scripts edit) |
| `CLOUDFLARE_ACCOUNT_ID` | Account id shown in the Cloudflare dashboard |

---

## Using the Roblox script

1. Copy `afk-monitor.lua` into Delta Executor, Autoexecute, or any executor that supports `http_request` and `writefile`.
2. Open the **Web** tab:
   - **Dashboard URL** — prefilled with `https://afk-monitor.pages.dev`; change it if you host your own copy.
   - **API secret** — the same `API_SECRET` you set on Cloudflare.
   - **Send to Web Dashboard** — turn it on.
3. Open the **Status** tab:
   - **Start reporting** — starts the session; the AFK timer starts counting.
   - **Report now** — pushes an update immediately.
   - **Reset session** — stops reporting and zeroes the timer.
4. Optional: **Settings** tab → Discord webhook URL, report interval, click delay, jitter, battery saver.

The session timer is stored on-device, so re-running the script keeps the same AFK streak. Use **Reset session** to start over.

| Where | What is stored |
| --- | --- |
| `AFKMonitor/afk-monitor.json` | Own settings file (executor filesystem) |
| NextUI config `default` | Flag values, when NextUI is available |

---

## API reference

All endpoints live in `functions/api/` and talk to the `AFK_KV` namespace.

### `POST /api/update`

Header `x-api-key: <API_SECRET>` — required, otherwise `401`.

```json
{
  "player": "Ginalylia9",
  "userId": 9653685660,
  "game": "[NOW!] Race Clicker",
  "gameType": "simulator",
  "type": "Simulator / Grinding",
  "duration": "0h 20m 02s",
  "startedAt": 1757390000,
  "ping": 38,
  "pingMs": 38,
  "antiAfk": 8,
  "autoClick": false,
  "stats": "Wins: 3,95K | Rebirths: 0",
  "extra": { "Wins": "3,95K", "Rebirths": "0" },
  "placeId": 9285238704,
  "gameId": 3476371299
}
```

Stores `player:<name>` (24 h TTL) and refreshes the player index.

### `GET /api/status`

Returns every tracked player, newest report first. No key required.

### `DELETE /api/delete?player=<name>`

Header `x-api-key: <API_SECRET>` — removes one player record.

| Code | Meaning |
| --- | --- |
| `200` | Stored / deleted |
| `400` | Missing `player` field or invalid JSON body |
| `401` | Missing or wrong API key |
| `404` | Player not found (delete only) |
| `500` | KV binding or secret missing |

---

## Project structure

```
public/
  index.html            Dashboard (vanilla HTML/CSS/JS, no build step)
  manifest.webmanifest  PWA manifest
  sw.js                 Service worker (app shell cache, /api never cached)
  icons/                App icons (192, 512, maskable, apple-touch)
functions/api/
  update.js             POST /api/update   (x-api-key)
  status.js             GET  /api/status
  delete.js             DELETE /api/delete (x-api-key)
afk-monitor.lua         Roblox client (NextUI + premium fallback UI)
wrangler.jsonc          Pages config: output dir, KV binding
.github/workflows/      Continuous deployment to Cloudflare Pages
tools/seal-secret.mjs   Set GitHub Actions secrets (libsodium sealed box)
```

---

## Technical notes

**TTL and expiry.** Player records use a 24 h TTL, so an account that stops reporting disappears on its own. The player index carries the same TTL and drops entries older than 24 h on every write.

**Indexing.** `/api/status` reads two sources: the `index:players` key and the KV key list. Cloudflare caches key lists at the edge for up to ~60 s, which would hide a brand-new player; the index is written together with the record, so new cards appear immediately. The list is still merged in as a fallback, which also covers a lost index entry if two clients write at the same time.

**Security.** The API secret is a Pages secret (never in the repo). `POST /api/update` and `DELETE /api/delete` require the `x-api-key` header; `GET /api/status` is public because it only returns display data. The admin key used by the dashboard's *remove* button lives in the browser's `localStorage` only. Secrets are never written to the repository — the client keeps them in its own on-device config.

**PWA.** The service worker precaches the app shell and serves it stale-while-revalidate; `/api/*` is always network-first and never cached, so live data can never be stale.

**Clock.** The dashboard computes the live counter from `startedAt` plus the browser clock, which keeps ticking between reports. `duration` is kept as a fallback for records written by older clients.

---

## Roadmap

- [ ] Push-to-Durable-Object for strictly ordered player sessions
- [ ] Discord slash command to pause/resume a session remotely
- [ ] Historical sparkline export (PNG) for session length
- [ ] Multi-account grouping by device or executor
- [ ] Optional Telegram channel in addition to Discord

---

## License

MIT — see [LICENSE](LICENSE).
