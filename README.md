# AFK Monitor — Roblox + Cloudflare Pages

Papan pemantau AFK untuk Roblox. Skrip Luau menghantar status ke Cloudflare Pages, dan papan pemantau memaparkannya secara langsung.

## Struktur projek

```
public/index.html          Papan pemantau (Bahasa Melayu, Glass Neon Gaming)
functions/api/update.js    POST   /api/update   (x-api-key)
functions/api/status.js    GET    /api/status
functions/api/delete.js    DELETE /api/delete   (x-api-key)
afk-monitor.lua            Skrip Roblox (Delta Executor / NextUI)
```

## 1. Letak kod di GitHub

```bash
git add .
git commit -m "AFK Monitor: papan pemantau + skrip Roblox"
git push
```

## 2. Sambung ke Cloudflare Pages

1. Buka Cloudflare Dashboard → **Workers & Pages** → **Create** → **Pages** → **Connect to Git**.
2. Pilih repositori ini.
3. Tetapan binaan:
   - Framework preset: **None**
   - Build command: kosong
   - Build output directory: `public`
4. Tekan **Save and Deploy**.

## 3. Cipta KV binding `AFK_KV`

1. Cloudflare Dashboard → **Storage & Databases** → **KV** → **Create namespace**.
2. Nama: `AFK_KV`.
3. Balik ke projek Pages → **Settings** → **Functions** → **KV namespace bindings** → **Add binding**.
4. Variable name: `AFK_KV` (mesti sama) → pilih namespace tadi → **Save**.

## 4. Tetapkan `API_SECRET`

1. Projek Pages → **Settings** → **Variables and Secrets** → **Add**.
2. Type: **Secret**. Nama: `API_SECRET`. Nilai: kata laluan panjang rawak (contoh 32 aksara).
3. Tekan **Save** dan **deploy semula** supaya nilai baru digunakan.

Selepas deploy, uji:

```bash
curl -s https://NAMA-PROJEK.pages.dev/api/status
```

## 5. Guna skrip Roblox

1. Buka `afk-monitor.lua` dan salin ke executor (Delta Executor, Autoexecute atau manual).
2. Dalam tetingkap **AFK Monitor v3** buka tab **Web Dashboard**:
   - **URL Web**: `https://NAMA-PROJEK.pages.dev`
   - **API Secret**: nilai `API_SECRET` yang sama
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

`/api/update` menyimpan rekod di `player:<nama>` dengan TTL 24 jam dan menyimpan 10 titik `history` terakhir untuk graf ping.

## Nota

- Rekod hilang sendiri selepas 24 jam tanpa laporan baru.
- Butang **Padam** pada kad memerlukan `API_SECRET`; ia disimpan dalam `localStorage` penyemak imbas sahaja.
- Papan pemantau memuat semula setiap 15 saat. Butang **Jeda** menghentikan muat semula automatik.
