# AFK Monitor — Roblox + Cloudflare Pages

Papan pemantau AFK untuk Roblox. Skrip Luau menghantar status ke Cloudflare Pages, dan papan pemantau memaparkannya secara langsung.

**Laman langsung:** https://afk-monitor.pages.dev

## Struktur projek

```
public/index.html          Papan pemantau (Bahasa Melayu, Glass Neon Gaming)
functions/api/update.js    POST   /api/update   (x-api-key)
functions/api/status.js    GET    /api/status
functions/api/delete.js    DELETE /api/delete   (x-api-key)
afk-monitor.lua            Skrip Roblox (Delta Executor / NextUI)
wrangler.jsonc             Konfigurasi Cloudflare Pages (nama projek + binding KV)
tools/seal-secret.mjs      Utiliti set_repository_secret GitHub Actions (libsodium sealed box)
```

## Keadaan deploy semasa

| Item | Nilai |
| --- | --- |
| Pages project | `afk-monitor` |
| URL | https://afk-monitor.pages.dev |
| KV namespace | `AFK_KV` (id `e725a74aaec945cdb22f3fa285f72068`) |
| Binding | `AFK_KV` → env `AFK_KV` |
| Secret | `API_SECRET` (secret Pages, bukan dalam repo) |
| CI | `.github/workflows/deploy.yml` — deploy automatik bila push ke `main` |

## 1. Letak kod di GitHub

```bash
git add .
git commit -m "AFK Monitor: papan pemantau + skrip Roblox"
git push
```

## 2. Sambung ke Cloudflare Pages

### Cara A — CI (disyorkan)

Repo ini sudah ada workflow `deploy.yml`. Secret repo (`Settings → Secrets and variables → Actions`):

- `CLOUDFLARE_API_TOKEN`
- `CLOUDFLARE_ACCOUNT_ID`

Setiap push ke `main` akan deploy automatik ke `https://afk-monitor.pages.dev`.

### Cara B — Wrangler CLI (lokal)

```bash
npm install
export CLOUDFLARE_API_TOKEN=...        # token Cloudflare
export CLOUDFLARE_ACCOUNT_ID=...       # id akaun Cloudflare
npx wrangler pages deploy --project-name afk-monitor --branch main
```

Untuk uji secara lokal:

```bash
npx wrangler pages dev public
```

## 3. Cipta KV binding `AFK_KV`

Sudah dicipta. Untuk buat semula:

```bash
npx wrangler kv namespace create AFK_KV
```

then bind it in `wrangler.jsonc`:

```jsonc
"kv_namespaces": [
  { "binding": "AFK_KV", "id": "<id namespace>" }
]
```

## 4. Tetapkan `API_SECRET`

```bash
npx wrangler pages secret put API_SECRET --project-name afk-monitor
```

Nilai ini ialah kata laluan rawak 32 aksara. Ia **tidak** pernah ditulis dalam repo.

Selepas set secret, deploy semula supaya nilai baru digunakan.

## 5. Guna skrip Roblox

1. Buka `afk-monitor.lua` dan salin ke executor (Delta Executor, Autoexecute atau manual).
2. Dalam tetingkap **AFK Monitor v3` buka tab **Web Dashboard**:
   - **URL Web**: sudah diisi automatik dengan `https://afk-monitor.pages.dev`
   - **API Secret**: tampal nilai `API_SECRET` yang sama (tanpa `https://`)
   - Hidupkan **Hantar ke Web Dashboard**
3. Isi **Webhook URL** dalam tab **Tetapan** jika mahu laporan Discord.
4. Tekan **Mula Laporan** dalam tab **Status**.

Tetapan disimpan di peranti dalam `AFKMonitor/afk-monitor.json` dan `AFKMonitor/default.json` (NextUI). Nilai rahsia tidak pernah ditulis dalam repo.

## Data yang dihantar

```json
{
  "player": "NamaPemain",
  "userId": 1234567,
  "game": "Blox Fruits",
  "type": "RPG / Grinding (Blox Fruits)",
  "duration": "1j 20m 5s",
  "ping": 82,
  "pingMs": 82,
  "antiAfk": 6,
  "autoClick": true,
  "stats": "Level: 2400 | Beli: 120",
  "placeId": 2753915549,
  "gameId": 994732206
}
```

`/api/update` menyimpan rekod di `player:<nama>` dengan TTL 24 jam dan menyimpan 10 titik `history` terakhir untuk graf ping. Rekod turut didaftarkan dalam `index:players` supaya papan pemantau tidak menunggu cache senarai KV.

## Ujian API

```bash
# status (tanpa kunci)
curl -s https://afk-monitor.pages.dev/api/status

# hantar report (dengan kunci)
curl -s -X POST https://afk-monitor.pages.dev/api/update \
  -H "x-api-key: $API_SECRET" -H "content-type: application/json" \
  -d '{"player":"NamaPemain","userId":1234567,"game":"Blox Fruits","ping":82,"pingMs":82}'

# padam rekod (dengan kunci)
curl -s -X DELETE "https://afk-monitor.pages.dev/api/delete?player=NamaPemain" \
  -H "x-api-key: $API_SECRET"
```

## Nota

- Rekod hilang sendiri selepas 24 jam tanpa laporan baru.
- Butang **Padam** pada kad memerlukan `API_SECRET`; ia disimpan dalam `localStorage` penyemak imbas sahaja.
- Papan pemantau memuat semula setiap 15 saat. Butang **Jeda** menghentikan muat semula automatik.
- KV bersifat *eventually consistent* — supaya itu setiap laporan turut menyimpan indeks `index:players`; papan pemantau menggabungkan indeks dengan senarai KV, jadi pemain baharu dipaparkan serta-merta.
