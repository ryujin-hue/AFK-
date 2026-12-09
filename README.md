# AFK Monitor — Telemetry HUD

**A tactical, installable dashboard for Roblox AFK sessions** — live session timers, ping/FPS telemetry, stat gains and instant offline detection, driven by a NextUI client built for Delta Executor on mobile.

[![Live demo](https://img.shields.io/badge/live-https%3A%2F%2Fafk--monitor.pages.dev-B8FF3B?style=flat-square)](https://afk-monitor.pages.dev)
[![Stack](https://img.shields.io/badge/Cloudflare_Pages-F38020?style=flat-square&logo=cloudflare)](https://pages.cloudflare.com)
[![KV](https://img.shields.io/badge/Workers_KV-a855f7?style=flat-square)](https://developers.cloudflare.com/kv/)
[![PWA](https://img.shields.io/badge/PWA-installable-38BDF8?style=flat-square)](https://afk-monitor.pages.dev)
[![Version](https://img.shields.io/badge/client-v3.2-FFB020?style=flat-square)](#)

---

## Preview

### Web — Tactical Bento Telemetry HUD

Matte carbon surface, slate cards, 1px hairlines and four signal colours: **Signal Lime**, **Warning Amber**, **Alert Crimson**, **Telemetry Ice**. Numbers use a monospaced face so a column of metrics stays readable at a glance.

| Surface | Contents |
| --- | --- |
| **Bento KPI strip** | Jumlah akaun, Aktif, Offline, Purata ping, Purata FPS |
| **Toolbar** | Instant search, category filter (14 categories), status pills (Semua / Aktif / Offline), sort menu, live refresh countdown |
| **Player card** | Roblox headshot + official game icon, category badge, live radar, monospaced metrics, inline SVG ping sparkline, leaderstats with green gain badges, **Buka Game** button, admin delete |
| **Offline card** | Crimson disconnect banner with the client's own reason, timer frozen on the final duration, state pill flipped to OFFLINE |
| **Extras** | 15s auto-refresh with countdown and pause, Web Audio alert beep, JSON + CSV export, PWA install, admin key in `localStorage` |

### In-game — NextUI client

Five tabs, tuned for a phone screen:

| Tab | Contents |
| --- | --- |
| **Utama** | Live telemetry paragraph, AFK timer, start/stop toggle, copy GameId, webhook test, 1-click rejoin, server hop |
| **Automasi** | Anti-AFK (counter), auto clicker (+ delay, jitter), auto-rejoin on disconnect (+ delay), AFK session timer limit (0 = unlimited), chat mention alert |
| **Prestasi** | Battery saver (3D off), FPS cap (10–60), low graphics booster, executor capability readout |
| **Integrasi** | Discord webhook, report interval, auto-start, web dashboard toggle, endpoint URL, API secret |
| **Tetapan** | Storage info, reset session, copy console log, close UI, config manager |

The client falls back to a lightweight panel with anti-AFK only if `diser.me` cannot be reached.

---

## Key features

- **Instant offline detection** — disconnect, kick, manual stop, session-limit reached and UI close all broadcast `status: "offline"` with a reason, so the board never shows a ghost account counting upwards.
- **Frozen timers for offline accounts** — the dashboard stops the clock the moment an account goes offline and shows its final duration plus the disconnect reason.
- **Real-time duration** — the client sends the session start time; the dashboard derives the counter, so it stays correct between reports.
- **Stat gain tracking** — numeric leaderstats are snapshotted when the session starts and reported as deltas (`Coins: 1,200,000 (+48,000)`) in the UI, in Discord embeds and in the web payload.
- **14 game categories** — detected from the universe id first, then title keywords, each with its own colour and filter entry.
- **Rich Discord embeds** — game icon as thumbnail and author icon, headshot, clickable game link, six inline fields, a leaderstats code block with session gains, and GameId/PlaceId in the footer.
- **Automation that helps on mobile** — anti-AFK, auto clicker, auto-rejoin, session limit, chat mention alerts, FPS cap, low graphics mode.
- **Telemetry you can act on** — ping and FPS sparkline, high-ping and disconnect beeps.
- **Installable PWA** — app shell, offline launch, home-screen icon, iOS/Android meta tags.

---

## Quick start

```bash
git clone https://github.com/ryujin-hue/AFK-.git
cd AFK-
npm install
export CLOUDFLARE_API_TOKEN=...
export CLOUDFLARE_ACCOUNT_ID=...
npx wrangler pages deploy --project-name afk-monitor --branch main
```

Then in Roblox: paste `afk-monitor.lua` into your executor → **Integrasi** tab → paste the API secret → enable **Hantar ke Web Dashboard** → **Utama** tab → **Mula Laporan**.

The first card lands within seconds.

---

## Full setup

### 1. Cloudflare Pages project

Create a Pages project (preset **None**, output directory `public`) and connect it to this repository, or deploy straight from the CLI:

```bash
npm install
npx wrangler pages deploy --project-name afk-monitor --branch main
```

### 2. KV namespace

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

Use a long random string (32+ characters). It is the only credential the client needs.

### 4. Verify

```bash
curl -s https://afk-monitor.pages.dev/api/status
```

```json
{ "ok": true, "count": 0, "online": 0, "offline": 0, "serverTime": 1757390000000, "players": [] }
```

### 5. Continuous deployment (optional)

`.github/workflows/deploy.yml` deploys on every push to `main`. Add these repository secrets:

| Secret | Value |
| --- | --- |
| `CLOUDFLARE_API_TOKEN` | Cloudflare API token (Pages + Workers KV + Workers Scripts edit) |
| `CLOUDFLARE_ACCOUNT_ID` | Account id from the Cloudflare dashboard |

---

## Using the Roblox script

1. Copy `afk-monitor.lua` into Delta Executor, Autoexecute, or any executor supporting `http_request` and `writefile`.
2. **Integrasi** tab: keep the endpoint URL, paste the API secret, enable **Hantar ke Web Dashboard**, add a Discord webhook if you want embeds.
3. **Utama** tab: **Mula Laporan** starts the session and the AFK timer. **Hantar Laporan Sekarang** pushes an update immediately.
4. **Automasi** tab: turn on anti-AFK, auto clicker, auto-rejoin or a session time limit.
5. **Prestasi** tab: on mobile, set an FPS cap and enable low graphics before leaving the game.

The session start time is stored on-device, so re-running the script keeps the same streak; **Reset Sesi AFK** zeroes it.

| Where | What is stored |
| --- | --- |
| NextUI config `default` | Flag values (auto-save / auto-load) |
| `AFKMonitor/afk-monitor.json` | Own settings file on the executor filesystem |

Secrets are never committed to the repository.

---

## API reference

### `POST /api/update`

Header `x-api-key: <API_SECRET>` — required, otherwise `401`.

```json
{
  "player": "RyuDev",
  "userId": 1234567,
  "displayName": "RyuDev",
  "avatarUrl": "https://tr.rbxcdn.com/.../AvatarHeadshot/Png/noFilter",
  "gameIconUrl": "https://tr.rbxcdn.com/.../Image/Png/noFilter",
  "status": "online",
  "reason": "",
  "intervalMin": 10,
  "game": "Blox Fruits",
  "type": "Anime / RPG",
  "duration": "1j 20m 05s",
  "durationSec": 4805,
  "startedAt": 1757385000,
  "ping": 82,
  "pingMs": 82,
  "fps": 58,
  "serverPlayers": 14,
  "antiAfk": 6,
  "autoClick": true,
  "autoRejoin": false,
  "stats": "Level: 2400\nFruits: 12400",
  "statGains": "Level: 2400 (+12)\nFruits: 12400 (+1240)",
  "placeId": 2753915549,
  "gameId": 994732206
}
```

Stores `player:<name>` with a 24 h TTL, keeps the last 10 `{ pingMs, fps, updatedAt }` history points, and stamps `endedAt` when `status` is `"offline"`. Image URLs are only accepted from Roblox CDNs.

### `GET /api/status`

`Cache-Control: no-store`. Returns every tracked player, online accounts first, then by most recent report.

### `DELETE /api/delete?player=<name>`

Header `x-api-key: <API_SECRET>` — removes one account.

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
  index.html            Tactical Bento Telemetry HUD (vanilla HTML/CSS/JS)
  manifest.webmanifest  PWA manifest
  sw.js                 Service worker (app shell cache, /api never cached)
  icons/                App icons (192, 512, maskable, apple-touch, favicon)
functions/api/
  update.js             POST /api/update   (x-api-key)
  status.js             GET  /api/status
  delete.js             DELETE /api/delete (x-api-key)
afk-monitor.lua         Roblox client (NextUI + lightweight fallback)
wrangler.jsonc          Pages config: output dir, KV binding
.github/workflows/      Continuous deployment to Cloudflare Pages
tools/seal-secret.mjs   Set GitHub Actions secrets (libsodium sealed box)
```

---

## Technical notes

**Offline rule.** An account is offline when the client sent `status: "offline"` **or** when it has been silent for longer than `max(3, intervalMin × 1.5 + 1)` minutes. The API and the dashboard use the same formula, so the KPI counters and the cards always agree. Legacy clients that predate the `status` field are therefore detected by silence alone.

**Countdown anchor.** Online timers are derived from the session start time (or `durationSec + updatedAt` for older clients) and tick every second. Offline cards are frozen on their final duration and never tick again.

**Indexing.** `/api/status` merges the `index:players` key with the KV key list. Cloudflare caches key lists at the edge for up to ~60 s, which would hide a brand-new account; the index is written with the record so cards appear immediately, and the list remains as a fallback for a lost index entry.

**TTL and expiry.** Player records live for 24 h, so an account that stops reporting disappears on its own. The index carries the same TTL and prunes entries older than 24 h on every write.

**Security.** The API secret is a Pages secret, never in the repo. `POST /api/update` and `DELETE /api/delete` require the `x-api-key` header; `GET /api/status` is public because it only returns display data. The dashboard's admin key lives in the browser's `localStorage` only. Every rendered value is HTML-escaped and image URLs are restricted to Roblox CDNs.

**PWA.** The service worker precaches the app shell and serves it stale-while-revalidate; `/api/*` is always network-first and never cached, so live data can never be stale.

**Audio.** The Web Audio beep needs a user gesture before the browser allows sound; the first click on the page unlocks it.

---

## Roadmap

- [ ] Durable Object per account for strictly ordered sessions
- [ ] Discord slash command to pause/resume a session remotely
- [ ] Historical PNG export for session length
- [ ] Multi-account grouping by device or executor
- [ ] Telegram channel in addition to Discord

---

## License

MIT — see [LICENSE](LICENSE).
