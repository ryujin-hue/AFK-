# AFK Monitor — Telemetry HUD

**A tactical, installable dashboard for Roblox AFK sessions** — live session timers, ping/FPS telemetry, stat gains, instant offline detection and a rich Discord telemetry feed, driven by a NextUI client built for Delta Executor on mobile.

[![Live demo](https://img.shields.io/badge/live-https%3A%2F%2Fafk--monitor.pages.dev-B8FF3B?style=flat-square)](https://afk-monitor.pages.dev)
[![Stack](https://img.shields.io/badge/Cloudflare_Pages-F38020?style=flat-square&logo=cloudflare)](https://pages.cloudflare.com)
[![KV](https://img.shields.io/badge/Workers_KV-a855f7?style=flat-square)](https://developers.cloudflare.com/kv/)
[![PWA](https://img.shields.io/badge/PWA-installable-38BDF8?style=flat-square)](https://afk-monitor.pages.dev)
[![Version](https://img.shields.io/badge/client-v3.3-FFB020?style=flat-square)](#)

---

## What v3.3 fixes

| Symptom | Root cause | Fix |
| --- | --- | --- |
| Account disconnects after ~3 idle kicks | Anti-AFK fired on **every** `Idled` event, so the client spammed the idle button and looked like automation | **Cooldown gate** (default 60 s). Duplicate events inside the window are ignored, `mousemoverel` is gone, the counter only advances when the action really ran |
| Dashboard shows OFFLINE with reason "tidak diketahui" | The client never sent a reason with the offline status | Every exit path now sends an explicit reason: real Roblox error text, "Keluar daripada permainan / Disconnect", "Dihentikan manual / UI ditutup" |
| Reset does not sync to the dashboard | `durationSec = 0` was swallowed by a fallback to the stored value | Reset POSTs `durationSec: 0, duration: "0j 0m 0s", reset: true`; the API honours `0` and never replaces it with the old duration |

---

## Preview

### Web — Tactical Bento Telemetry HUD

Matte carbon surface, slate cards, 1px hairlines and four signal colours: **Signal Lime**, **Warning Amber**, **Alert Crimson**, **Telemetry Ice**.

| Surface | Contents |
| --- | --- |
| **Bento KPI strip** | Jumlah akaun, Aktif, Offline, Purata ping, Purata FPS, Putaran (disconnect count) |
| **Toolbar** | Instant search, category filter (14 categories), status pills (Semua / Aktif / Offline), sort menu, live refresh countdown |
| **Player card** | Roblox headshot + official game icon, category badge, live radar, monospaced metrics, inline SVG ping sparkline, leaderstats with green gain badges, **Buka Game**, admin delete |
| **Offline card** | Crimson disconnect banner with the reason plus the previous reason and the rotation count, timer frozen on the final duration, state pill OFFLINE |
| **Extras** | 15s auto-refresh with countdown and pause, Web Audio alert beep, JSON + CSV export, PWA install, admin key in `localStorage` |

### In-game — NextUI client

| Tab | Contents |
| --- | --- |
| **Utama** | Live telemetry, AFK timer, start/stop, reset (posts 0 seconds), webhook test with exact HTTP status, copy GameId, 1-click rejoin, server hop |
| **Automasi** | Anti-AFK + cooldown slider, auto clicker (+ delay, jitter), auto-rejoin (+ delay, max attempts), hop-on-kick, session timer limit, chat mention alert |
| **Prestasi** | Battery saver, battery report throttling, FPS cap, low graphics booster, per-game profile |
| **Integrasi** | Discord webhook, ping id, live-edit toggle, five event filters, interval, auto-start, dashboard URL + API secret |
| **Tetapan** | Storage info, daily summary, disconnect history, copy log, close UI, config manager |

---

## Key features

- **Rate-limited anti-AFK** — one idle action per cooldown window, no cursor movement, counter and log per real trigger.
- **Explicit offline reasons** — kick, disconnect, manual stop, UI close and session limit all arrive with a readable reason.
- **Instant reset sync** — the dashboard counter drops to zero in the same second.
- **Session timer limit** — auto-stop after X hours (0 = unlimited) plus a final summary.
- **Smart auto-rejoin** — retry delay plus a maximum attempt count.
- **Disconnect history** — the last 5 reasons with timestamps are stored on-device and the latest one is shown on the dashboard.
- **Per-game profile** — optional separate settings per `game.PlaceId`.
- **Battery throttling** — Battery Saver doubles the report interval (Anti-AFK is never throttled).
- **1-tap server hop** — public servers are fetched from the Roblox Games API and the client hops to another one.
- **Daily summary + watchdog** — per-day totals (time, anti-AFK, disconnects) and a Degraded flag after three failed reports in a row.
- **Discord telemetry** — cached logos, dynamic colours per event, live message editing, critical ping, granular filters, 429 guard.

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

---

## Full setup

### 1. Pages project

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

### 4. Continuous deployment

`.github/workflows/deploy.yml` deploys on every push to `main` with the repository secrets `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID`.

---

## API reference

### `POST /api/update`

Header `x-api-key: <API_SECRET>`. New in v3.3: `reset`, `lastDisconnect`, `disconnects`, `serverMaxPlayers`.

```json
{
  "player": "RyuDev", "userId": 1234567, "displayName": "RyuDev",
  "avatarUrl": "https://tr.rbxcdn.com/.../AvatarHeadshot/Png/noFilter",
  "gameIconUrl": "https://tr.rbxcdn.com/.../Image/Png/noFilter",
  "status": "offline",
  "reason": "Kick / disconnect: You have been kicked",
  "intervalMin": 10,
  "game": "Blox Fruits", "type": "Anime / RPG",
  "duration": "1j 20m 05s", "durationSec": 4805, "startedAt": 1757385000,
  "ping": 82, "pingMs": 82, "fps": 58, "serverPlayers": 14, "serverMaxPlayers": 40,
  "antiAfk": 6, "autoClick": true, "autoRejoin": true,
  "stats": "Level: 2400", "statGains": "Level: 2400 (+12)",
  "lastDisconnect": "Keluar daripada permainan / Disconnect (2026-12-09 22:14:03 UTC)",
  "disconnects": 4,
  "reset": false,
  "placeId": 2753915549, "gameId": 994732206
}
```

- `durationSec: 0` is honoured exactly — it is never replaced by the stored duration.
- `reset: true` zeroes the record, closes it (`endedAt`) and stores the reason.
- Identical payloads **skip the KV write** and answer with `"skipped": true`, which protects the 1,000 writes/day free-tier budget.
- Image URLs are accepted only from Roblox CDNs.

### `GET /api/status`

`Cache-Control: no-store`. Online accounts first, then by most recent report. Adds a `disconnects` total.

### `DELETE /api/delete?player=<name>`

Header `x-api-key: <API_SECRET>`.

---

## Tuning guide

**`ANTI_AFK_COOLDOWN` (default 60 s).** The cooldown is the whole fix for the disconnects. Roblox raises `Idled` once per idle period, but an executor that reacts to every event can end up pressing the idle button many times per minute. Start at **60 s**; if your game still kicks, raise it to **120–180 s**. If you never get kicked, you can drop to **30 s**. It is a slider in **Automasi → Cooldown Anti-AFK**, so you can tune it live on the phone.

**Report interval vs KV free tier.** Cloudflare KV allows **1,000 writes/day** on the free plan, and every report is one write. With a 10-minute interval one account writes ~144 times/day — fine. Two accounts at 10 minutes ≈ 288 writes/day. Three or more accounts need **15–30 minutes**, or enable **Battery Saver** (which doubles the interval automatically) and the API's duplicate-write skip. If you are near the limit, raise **Selang Laporan** and switch off reports you do not need.

**Webhook live-edit mode.** Turn **Edit Mesej Status (Anti-Spam)** on when the channel gets noisy: the first periodic report posts a message and remembers its id, every later periodic report `PATCH@@es that same message, and critical events (disconnect, kick, daily summary) always post a new message so push notifications still fire. Leave it off if you want a full audit trail in the channel.

**Ping warning.** The ping warning fires above **250 ms** with a 5-minute cooldown so a bad server does not flood the channel. Raise both thresholds for mobile data, or turn **Amaran Ping Tinggi** off.

**Critical ping id.** The Discord ping id field accepts a raw user id (`123456789012345678`) or a role id (`<@&123456789012345678>`). It is attached **only** to critical alerts — disconnect, kick, watchdog degraded.

---

## Technical notes

**Offline rule.** An account is offline when the client sent `status: "offline"` or when it has been silent for more than `max(3, intervalMin × 1.5 + 1)` minutes. API and dashboard use the same formula.

**Countdown anchor.** Online timers come from the session start time (or `durationSec + updatedAt` for older clients) and tick every second. Offline cards are frozen on their final duration.

**Indexing.** `/api/status` merges `index:players` with the KV key list, so new accounts appear immediately instead of waiting for the edge-cached list.

**Security.** The API secret is a Pages secret, never in the repo. Mutating endpoints require the `x-api-key` header. The dashboard admin key lives in the browser's `localStorage` only. Every rendered value is HTML-escaped and image URLs are restricted to Roblox CDNs.

**No anti-cheat bypass.** The client only keeps the avatar idle and reports telemetry. It does not hook, patch or evade any detection.

---

## Testing checklist (Delta Android)

1. Paste the client, open **Integrasi**, paste the API secret, enable the dashboard toggle.
2. **Utama → Mula Laporan**: the card appears in seconds and the counter ticks.
3. **Utama → Reset Sesi**: the dashboard counter drops to 0 immediately and the card shows the reset reason.
4. Leave the game idle for ~2 minutes: the anti-AFK counter rises by **1**, not by several (cooldown works).
5. Get kicked / disconnect: the dashboard flips to OFFLINE within seconds, the banner shows the real Roblox message and the rotation counter increases.
6. **Uji Webhook Discord**: the toast reports the exact HTTP status (`200` for a normal webhook, `204` when Discord answers without a body, the raw error code otherwise).
7. Enable **Edit Mesej Status**: the first periodic report creates a message, the next one edits it (check the message timestamp), a disconnect always creates a new message.
8. **Automasi → Server Hop**: the client joins another public server of the same game.
9. Stop the session: the daily summary shows the total time, anti-AFK count and disconnects.
10. Watchdog: block the network, wait for three reports → the UI shows **Degraded** and an amber embed is sent.

---

## License

MIT — see [LICENSE](LICENSE).
