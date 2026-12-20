# AFK MONITOR v4.1 - Roblox + Firebase Realtime Database (Spark) + Cloudflare Pages

Papan pemantau AFK Roblox masa nyata. Skrip Luau menghantar status ke Cloudflare Pages Function (`/api/update`), Function menulis ke Firebase Realtime Database, dan papan pemantau membaca `/players` + `/events` terus melalui Firebase Web SDK (`onValue`).

Semua ciri boleh guna pelan **Spark (percuma)**: tiada Cloud Run, tiada Docker, tiada Firestore, tiada bil.

## Struktur projek

```
public/index.html          Papan pemantau (Stealth Obsidian Command Deck, Bahasa Melayu)
functions/api/update.js    POST   /api/update   (x-api-key) -> tulis /players + /events
functions/api/status.js    GET    /api/status   (fallback polling + serverTime)
functions/api/delete.js    DELETE /api/delete   (x-api-key)
firebase.rules.json        Peraturan RTDB: baca awam, tulis false (hanya Function menulis)
afk-monitor.lua            Skrip Roblox v4.1 (Delta Executor / NextUI + UI sandaran)
.dev.vars.example          Contoh env untuk `wrangler pages dev` ( tempatan sahaja )
```

## 1. Firebase (Spark / No-Cost)

1. Buka [Firebase Console](https://console.firebase.google.com/) dan pilih projek `tgsa-d6585`.
2. **Build** -> **Realtime Database**. Jika belum ada, tekan **Create Database**, pilih lokasi `asia-southeast1`, mod **Locked**.
3. Salin URL pangkalan data (sudah ditetapkan sebagai lalai dalam kod):
   `https://tgsa-d6585-default-rtdb.asia-southeast1.firebasedatabase.app`
4. Tab **Rules** -> tampal kandungan `firebase.rules.json` -> **Publish**.

   ```json
   {
     "rules": {
       ".read": false,
       ".write": false,
       "players": { ".read": true, ".write": false, "$player": { ".read": true, ".write": false } },
       "events": { ".read": true, ".write": false }
     }
   }
   ```

   Papan pemantau boleh membaca `/players` dan `/events` tanpa log masuk. Tiada sesiapa boleh menulis dari luar. Hanya Cloudflare Pages Function (dengan `FIREBASE_DB_AUTH`) boleh menulis.

5. Dapatkan **auth pangkalan data** untuk Function: Firebase Console -> **Project settings** (gear) -> **Service accounts** -> **Database secrets** -> tunjuk/salin kunci. Kunci ini menjadi nilai `FIREBASE_DB_AUTH` di Cloudflare. Jangan simpan dalam repo.

## 2. Cloudflare Pages

1. Cloudflare Dashboard -> **Workers & Pages** -> **Create** -> **Pages** -> **Connect to Git** -> pilih repo ini.
2. Tetapan binaan:
   - Framework preset: **None**
   - Build command: kosong
   - Build output directory: `public`
3. **Settings** -> **Variables and Secrets** -> **Add** (dua-dua jenis **Secret**):

   | Nama | Nilai |
   | --- | --- |
   | `API_SECRET` | kata laluan panjang rawak pilihan anda (contoh 32+ aksara) |
   | `FIREBASE_DB_AUTH` | Database secret Firebase dari langkah 1.5 |

   Pilihan: `FIREBASE_DB_URL` jika guna pangkalan data lain (lalai sudah URL `tgsa-d6585`).
4. **Save** dan **Deploy semula** supaya nilai baru digunakan.
5. Tidak perlu KV binding `AFK_KV` lagi (v4.1 guna Firebase).

Uji selepas deploy:

```bash
curl -s https://NAMA-PROJEK.pages.dev/api/status
```

Jawapan `{"ok":true,"count":0,"serverTime":...,"players":[],"events":[]}` bermakna Function dan Firebase sudah bersambung.

## 3. Guna skrip Roblox

1. Salin `afk-monitor.lua` ke Delta Executor (Autoexecute atau manual).
2. Dalam tetingkap **AFK MONITOR v4.1**, buka tab **Webhook & Web**:
   - **URL Web Dashboard**: `https://NAMA-PROJEK.pages.dev`
   - **API Secret**: nilai `API_SECRET` yang sama
   - Hidupkan **Hantar ke Web Dashboard**
   - **Webhook URL** (Discord) di bahagian atas tab yang sama
3. Tab **Utama** -> hidupkan **Mula Laporan AFK** (atau tekan butang terapung untuk buka/tutup tetingkap).
4. Tetapan disimpan di peranti dalam `AFKMonitor/afk-monitor.json` dan config NextUI `AFKMonitor/default.json`.

### Tab UI

| Tab | Kandungan |
| --- | --- |
| **Utama** | Kad status langsung, Mula/Henti, Hantar Laporan, Reset, Copy GameId, Rejoin, Server Hop, salin ringkasan/log |
| **Automasi & CCTV** | Anti-AFK + cooldown + bukti, Auto Clicker, Had Sesi, Auto-Rejoin, Mod CCTV (Server / Presence) |
| **Prestasi** | Jimat Bateri (3D off + laporan 2x perlahan), FPS Cap, Low GFX, Profil Setiap Game |
| **Webhook & Web** | Webhook URL, Brand Logo URL, Live Edit (PATCH), Ping ID kritikal, penapis peristiwa, Uji Webhook, Web Dashboard, Config Manager |

## 4. Logo skrip (`SCRIPT_LOGO_ID`)

Baris pertama fail `afk-monitor.lua`:

```lua
local SCRIPT_LOGO_ID = ""
```

1. Muat naik gambar logo (PNG 256x256, latar lutsinar) ke Roblox: **Creator Dashboard -> Development Items -> Decals -> Upload**.
2. Buka halaman Decal, salin nombor ID dari URL:
   `https://www.roblox.com/library/DECAL_ID/...` -> atau buka **Image** yang berkaitan dan salin ID aset gambar.
3. Isi: `local SCRIPT_LOGO_ID = "rbxassetid://ID_ANDA"`.
4. Simpan dan jalankan semula skrip. Logo dipaparkan pada:
   - butang terapung mudah alih (cincin status: hijau = online, amber = standby CCTV, merah = offline, dengan timer),
   - header NextUI di sebelah `AFK MONITOR v4.1`,
   - splash toast 1.5 saat semasa mula.
5. Jika ID kosong, salah, atau gambar gagal dimuat, emblem geometri terbina dalam digunakan secara automatik.

Untuk Discord: isi **Custom Brand Logo URL** dengan pautan gambar `https://...` (avatar bot + ikon footer). Jika kosong, skrip guna ikon game rasmi dari Roblox.

## 5. Data yang dihantar (`/api/update`)

```json
{
  "player": "Aina",
  "userId": 1234567,
  "game": "Blox Fruits",
  "type": "RPG / Grinding (Blox Fruits)",
  "creator": "Gamer",
  "placeId": 2753915549,
  "gameId": 994732206,
  "jobId": "abc-123",
  "gameIcon": "https://tr.rbxcdn.com/...",
  "status": "online",
  "durationSec": 4805,
  "reset": false,
  "sessionNonce": "4-1797770000-4821",
  "pingMs": 82,
  "fps": 59,
  "antiAfkCount": 6,
  "lastAntiAfkAt": 1797770000,
  "lastAntiAfkStatus": "OK (VirtualUser)",
  "autoClick": true,
  "autoClickDelay": 0.5,
  "batterySaver": false,
  "cctvActive": true,
  "cctvTarget": "Budak",
  "cctvMode": "presence",
  "standbyReason": "",
  "disconnectReason": "",
  "stats": "Level: 2400 | Beli: 120",
  "gains": { "Beli": 15 },
  "sessionLimitMin": 120,
  "sessionLimitReached": false,
  "daily": { "date": "2026-12-20", "seconds": 5200, "reports": 9, "antiAfk": 6, "disconnects": 1 },
  "reportIntervalSec": 600,
  "report": false
}
```

Function menyimpan:
- `/players/<nama>`: rekod penuh + `history` (12 titik ping/FPS terakhir) + `disconnectReasons` (5 terakhir) + `watchdog` (`ok` / `degraded`).
- `/events`: 20 peristiwa terakhir (mula, sesi, reset, online, standby, offline, putus, degraded, had sesi, padam).

Masa nyata: papan pemantau guna `onValue` pada `/players` dan `/events` (kemas kini < 1 saat). Jika SDK gagal dimuat, ia jatuh ke `GET /api/status?t=<masa>` setiap 15 saat.

## 6. Nota

- **Timer**: hanya berdetak bila `status === "online"`. Beku serta-merta bila standby / offline / tiada isyarat (> 150 saat tanpa heartbeat). Snapshot `0j 0m 0s` bila `reset === true`, `durationSec === 0`, atau `sessionNonce` baharu.
- **Heartbeat**: skrip menghantar kemas kini setiap 45 saat. Laporan Discord/Web ikut **Selang Laporan** (berganda bila Jimat Bateri ON).
- **Padam**: butang tong sampah pada kad memerlukan `API_SECRET`; ia disimpan dalam `localStorage` penyemak imbas sahaja.
- **Keselamatan**: `API_SECRET` dan `FIREBASE_DB_AUTH` hanya di Cloudflare (Secret). `firebase.rules.json` mengunci semua tulisan dari luar.
- **Tempatan**: salin `.dev.vars.example` -> `.dev.vars`, isi nilai, kemudian `npx wrangler pages dev public`.
- 
