--[[
    AFK MONITOR v4.1 - Delta Executor (Android / Autoexecute)
    ----------------------------------------------------------
    Ciri utama:
      * Logo skrip (SCRIPT_LOGO_ID) + emblem geometri terbina dalam
      * Butang terapung mudah alih (cincin status: hijau / amber / merah + timer)
      * Splash toast 1.5s semasa mula + logo pada header NextUI
      * 4 tab NextUI: Utama, Automasi & CCTV, Prestasi, Webhook & Web
      * Firebase Realtime Database (Spark) melalui /api/update (Cloudflare Pages)
      * Anti-AFK: player.Idled + VirtualUser + cooldown + bukti langsung
      * Mod CCTV: sasaran Server / Presence, auto-standby dan auto-sambung
      * Had sesi + Auto-Rejoin pintar + Watchdog laporan (Degraded)
      * Jimat bateri (3D off + laporan 2x perlahan), FPS cap, Low GFX, profil game
      * Discord Webhook: logo game/avatar, Live Edit (PATCH), ping kritikal,
        penapis peristiwa, pengawal HTTP 429
      * Web Dashboard: URL + API Secret + selang kongsi
      * Auto-Save / Auto-Load: AFKMonitor/afk-monitor.json + config NextUI
      * UI sandaran penuh jika NextUI gagal dimuat
]]

local VERSION = "v4.1"

-- Tukar kepada asset ID anda sendiri, contoh: "rbxassetid://1234567890"
-- Kosongkan ("") untuk guna emblem geometri terbina dalam.
local SCRIPT_LOGO_ID = ""

-- 0. Utiliti asas
local Logs = {}

local function log(msg)
    local line = tostring(msg)
    table.insert(Logs, line)
    if #Logs > 80 then table.remove(Logs, 1) end
    warn("[AFK-Monitor] " .. line)
end

local function selamat(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        log("Ralat: " .. tostring(err))
    end
    return ok, err
end

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local VirtualUser = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local CoreGui = game:GetService("CoreGui")
local TeleportService = game:GetService("TeleportService")
local UserInputService = game:GetService("UserInputService")

-- 0b. Tunggu permainan siap (perlu untuk Autoexecute Delta)
pcall(function()
    if not game:IsLoaded() then
        game.Loaded:Wait()
    end
end)

local player = Players.LocalPlayer or Players.PlayerAdded:Wait()
local httpRequest = (syn and syn.request) or (fluxus and fluxus.request) or http_request or request

local CONFIG_DIR = "AFKMonitor"
local CONFIG_FILE = CONFIG_DIR .. "/afk-monitor.json"
local CONFIG_NAME = "default"
local ANTI_AFK_COOLDOWN_DEFAULT = 60
local HEARTBEAT_SEC = 15

-- Warna jenama (Discord embed dan UI)
local WARNA_EMERALD = 3462041  -- #34D399
local WARNA_AMBER = 16096779 -- #F59E0B
local WARNA_CRIMSON = 16007006 -- #F43F5E
local WARNA_CYAN = 2282478 -- #22D3EE

-- 1. Keadaan & tetapan
local State = {
    running = false,
    session = 0,
    startedAt = 0,
    hentiPada = 0,
    nonce = "",
    resetFlag = false,
    sessionLimitHit = false,
    antiAfkCount = 0,
    lastAntiAfkAt = 0,
    lastAntiAfkStatus = "",
    clickCount = 0,
    reportCount = 0,
    webCount = 0,
    webLast = "",
    lastWebOk = 0,
    clickEnabled = false,
    clickSession = 0,
    batterySaver = false,
    lowGfxAktif = false,
    kualitiAsal = nil,
    fps = 0,
    fpsCapOk = true,
    degraded = false,
    lastKick = "",
    disconnectReason = "",
    putusList = {},
    harian = { tarikh = "", saat = 0, laporan = 0, antiAfk = 0, putus = 0 },
    cctvStandby = false,
    cctvReason = "",
    presenceUid = {},
    cctvLog = {},
    games = {},
    gameIconUrl = "",
    prevStats = {},
    perluHantar = false,
    laporanSeterusnya = 0,
    webhookMsgId = "",
    webhookSekat = 0,
    lastWebhookOk = "",
    memuatConfig = false,
    simpanMenunggu = false,
    pingBuruk = 0,
    amaranPing = false,
    mode = "none",
    float = nil,
    idleConn = nil,
    errorConn = nil
}

local Settings = {
    WebhookURL = "",
    IntervalMinit = 10,
    AntiAFK = true,
    AntiAfkCooldown = ANTI_AFK_COOLDOWN_DEFAULT,
    AutoStart = false,
    AutoClick = false,
    AutoClickDelay = 0.5,
    ClickJitter = true,
    BatterySaver = false,
    SessionLimitMin = 0,
    AutoRejoin = false,
    CctvEnabled = false,
    CctvTarget = "",
    CctvMode = "server",
    FpsCap = 0,
    LowGfx = false,
    ProfilAuto = false,
    Profil = {},
    BrandLogoURL = "",
    LiveEdit = true,
    PingId = "",
    FilterStart = true,
    FilterReport = true,
    FilterWarn = true,
    FilterCritical = true,
    LastDisconnects = {},
    WebSync = false,
    WebURL = "",
    WebSecret = ""
}

local NextUIRef = nil

local UI
UI = {
    gui = nil,
    ctl = {},
    notify = function() end,
    refresh = function() end,
    syncControls = function() end,
    setRunning = function() end,
    setClicking = function() end,
    setAntiAfk = function() end,
    setBattery = function() end,
    setCctv = function() end,
    setLowGfx = function() end,
    toggleWindow = nil,
    isAlive = function()
        return UI.gui ~= nil and UI.gui.Parent ~= nil
    end
}

-- 2. Pembantu umum
local function formatMasa(saat)
    saat = math.max(0, math.floor(tonumber(saat) or 0))
    local j = math.floor(saat / 3600)
    local m = math.floor((saat % 3600) / 60)
    local s = saat % 60
    return string.format("%dj %dm %ds", j, m, s)
end

local function formatMasaPendek(saat)
    saat = math.max(0, math.floor(tonumber(saat) or 0))
    local j = math.floor(saat / 3600)
    local m = math.floor((saat % 3600) / 60)
    local s = saat % 60
    return string.format("%02d:%02d:%02d", j, m, s)
end

local function hariIni()
    return os.date("%Y-%m-%d")
end

local function semakHarian()
    local t = hariIni()
    if State.harian.tarikh ~= t then
        State.harian = { tarikh = t, saat = 0, laporan = 0, antiAfk = 0, putus = 0 }
    end
end

local function ambilPing()
    local ok, val = pcall(function()
        return math.floor(Stats.Network.ServerStatsItem["Data Ping"]:GetValue())
    end)
    if ok and type(val) == "number" then
        return val
    end
    return -1
end

local function teksPing()
    local p = ambilPing()
    return p >= 0 and (tostring(p) .. " ms") or "-"
end

local function ambilLeaderstatsMap()
    local peta = {}
    local ls = player:FindFirstChild("leaderstats")
    if not ls then return peta end
    for _, item in ipairs(ls:GetChildren()) do
        if item:IsA("ValueBase") and type(item.Value) == "number" then
            peta[item.Name] = item.Value
        end
    end
    return peta
end

local function ambilLeaderstats()
    local ls = player:FindFirstChild("leaderstats")
    if not ls then return "Tiada" end
    local senarai = {}
    for _, item in ipairs(ls:GetChildren()) do
        if item:IsA("ValueBase") then
            table.insert(senarai, item.Name .. ": " .. tostring(item.Value))
            if #senarai >= 4 then break end
        end
    end
    if #senarai == 0 then return "Tiada" end
    return table.concat(senarai, " | ")
end

local function ambilGain()
    local now = ambilLeaderstatsMap()
    local out = {}
    local count = 0
    for name, val in pairs(now) do
        local prev = State.prevStats[name]
        if type(prev) == "number" and type(val) == "number" and val > prev and count < 4 then
            out[name] = val - prev
            count = count + 1
        end
    end
    State.prevStats = now
    return out
end

local function kesanInfoGame()
    local namaGame = "Tidak Diketahui"
    local pencipta = "-"

    local okInfo, info = pcall(function()
        return MarketplaceService:GetProductInfo(game.PlaceId)
    end)
    if okInfo and info then
        namaGame = info.Name or namaGame
        if info.Creator and info.Creator.Name then
            pencipta = info.Creator.Name
        end
    end

    local petaKhusus = {
        [994732206] = "RPG / Grinding (Blox Fruits)",
        [3317771874] = "Pet / Simulator (Pet Simulator 99)",
        [5750914919] = "Fishing / Grinding (Fisch)",
        [4777817887] = "Action / Simulator (Blade Ball)"
    }

    local jenisGame = petaKhusus[game.GameId]
    if not jenisGame then
        local t = string.lower(namaGame)
        if string.find(t, "simulator", 1, true) or string.find(t, "clicker", 1, true) or string.find(t, "rng", 1, true) then
            jenisGame = "Simulator / Grinding"
        elseif string.find(t, "tycoon", 1, true) then
            jenisGame = "Tycoon"
        elseif string.find(t, "tower defense", 1, true) or string.find(t, "defenders", 1, true) then
            jenisGame = "Tower Defense"
        elseif string.find(t, "anime", 1, true) or string.find(t, "fruit", 1, true) or string.find(t, "rpg", 1, true) then
            jenisGame = "Anime / RPG"
        elseif string.find(t, "fish", 1, true) or string.find(t, "farm", 1, true) or string.find(t, "garden", 1, true) then
            jenisGame = "Farming / Fishing"
        elseif string.find(t, "obby", 1, true) or string.find(t, "parkour", 1, true) then
            jenisGame = "Obby / Parkour"
        elseif string.find(t, "roleplay", 1, true) or string.find(t, "brookhaven", 1, true) then
            jenisGame = "Roleplay / Sosial"
        elseif string.find(t, "battleground", 1, true) or string.find(t, "pvp", 1, true) then
            jenisGame = "PvP / Aksi"
        else
            jenisGame = "Umum / Lain-lain"
        end
    end

    return { Nama = namaGame, Jenis = jenisGame, Pencipta = pencipta }
end

local infoGame = kesanInfoGame()

local function urlHttpSah(url)
    if type(url) ~= "string" then return false end
    local u = url:gsub("%s+", "")
    if u == "" then return false end
    return string.find(u, "^https?://") ~= nil
end

local function asasWeb()
    local base = tostring(Settings.WebURL or ""):gsub("%s+", "")
    if base == "" then return nil end
    while string.sub(base, -1) == "/" do
        base = string.sub(base, 1, -2)
    end
    if string.find(base, "/api/update", 1, true) then
        base = string.gsub(base, "/api/update$", "")
    end
    return base
end

local function statusSemasa()
    if not State.running then
        return "offline", (State.disconnectReason ~= "" and State.disconnectReason or "")
    end
    if State.cctvStandby then
        return "standby", (State.cctvReason ~= "" and State.cctvReason or "CCTV standby")
    end
    return "online", ""
end

local function statusTeks()
    local s = statusSemasa()
    if s == "online" then return "Online" end
    if s == "standby" then return "CCTV Standby" end
    return "Offline"
end

local function intervalSaat()
    local minit = math.max(1, tonumber(Settings.IntervalMinit) or 10)
    local saat = minit * 60
    if State.batterySaver then
        saat = saat * 2
    end
    return saat
end

-- 3. Simpan / muat tetapan (fail sendiri, tak bergantung pada NextUI)
local function simpanFail()
    if not writefile then return false end
    local ok = pcall(function()
        if makefolder and isfolder and not isfolder(CONFIG_DIR) then
            makefolder(CONFIG_DIR)
        end
        writefile(CONFIG_FILE, HttpService:JSONEncode(Settings))
    end)
    return ok
end

local function muatFail()
    if not (readfile and isfile) then return false end
    if not isfile(CONFIG_FILE) then return false end
    local ok, data = pcall(function()
        return HttpService:JSONDecode(readfile(CONFIG_FILE))
    end)
    if not ok or type(data) ~= "table" then return false end
    for k, v in pairs(data) do
        if Settings[k] ~= nil and type(v) == type(Settings[k]) then
            Settings[k] = v
        end
    end
    return true
end

-- Simpan ke fail sendiri + config NextUI (jika ada), dengan had 1 kali sesaat
local function simpanTetapan()
    if State.memuatConfig then return end
    simpanFail()
    if not NextUIRef then return end
    if State.simpanMenunggu then return end
    State.simpanMenunggu = true
    task.delay(1, function()
        State.simpanMenunggu = false
        if NextUIRef and type(NextUIRef.SaveConfig) == "function" then
            pcall(NextUIRef.SaveConfig, NextUIRef, CONFIG_NAME)
        end
    end)
end

-- 4. Sistem logo & jenama dalam permainan
local function idAsetSah(id)
    if type(id) ~= "string" then return false end
    return string.match(id, "^rbxassetid://%d+$") ~= nil
end

local function buatEmblem(induk, saiz)
    local akar = Instance.new("Frame")
    akar.Name = "Emblem"
    akar.Size = UDim2.fromOffset(saiz, saiz)
    akar.BackgroundTransparency = 1
    akar.BorderSizePixel = 0
    akar.Active = false
    akar.Parent = induk

    local luar = Instance.new("Frame")
    luar.Name = "Outer"
    luar.AnchorPoint = Vector2.new(0.5, 0.5)
    luar.Position = UDim2.fromScale(0.5, 0.5)
    luar.Size = UDim2.fromOffset(math.floor(saiz * 0.62), math.floor(saiz * 0.62))
    luar.BackgroundColor3 = Color3.fromRGB(11, 14, 20)
    luar.BorderSizePixel = 0
    luar.Rotation = 45
    luar.Parent = akar
    local c1 = Instance.new("UICorner")
    c1.CornerRadius = UDim.new(0, math.max(2, math.floor(saiz * 0.1)))
    c1.Parent = luar
    local s1 = Instance.new("UIStroke")
    s1.Color = Color3.fromRGB(34, 211, 238)
    s1.Thickness = math.max(1, saiz * 0.035)
    s1.Parent = luar

    local dalam = Instance.new("Frame")
    dalam.Name = "Inner"
    dalam.AnchorPoint = Vector2.new(0.5, 0.5)
    dalam.Position = UDim2.fromScale(0.5, 0.5)
    dalam.Size = UDim2.fromOffset(math.floor(saiz * 0.36), math.floor(saiz * 0.36))
    dalam.BackgroundColor3 = Color3.fromRGB(7, 8, 11)
    dalam.BorderSizePixel = 0
    dalam.Rotation = 45
    dalam.Parent = akar
    local c2 = Instance.new("UICorner")
    c2.CornerRadius = UDim.new(0, math.max(2, math.floor(saiz * 0.06)))
    c2.Parent = dalam
    local s2 = Instance.new("UIStroke")
    s2.Color = Color3.fromRGB(52, 211, 153)
    s2.Thickness = math.max(1, saiz * 0.03)
    s2.Parent = dalam

    local titik = Instance.new("Frame")
    titik.Name = "Core"
    titik.AnchorPoint = Vector2.new(0.5, 0.5)
    titik.Position = UDim2.fromScale(0.5, 0.5)
    titik.Size = UDim2.fromOffset(math.max(3, math.floor(saiz * 0.14)), math.max(3, math.floor(saiz * 0.14)))
    titik.BackgroundColor3 = Color3.fromRGB(52, 211, 153)
    titik.BorderSizePixel = 0
    titik.Parent = akar
    local c3 = Instance.new("UICorner")
    c3.CornerRadius = UDim.new(1, 0)
    c3.Parent = titik
    local s3 = Instance.new("UIStroke")
    s3.Color = Color3.fromRGB(34, 211, 238)
    s3.Thickness = 1
    s3.Transparency = 0.4
    s3.Parent = titik

    return akar
end

-- Logo: guna SCRIPT_LOGO_ID jika sah; jika gagal dimuat, emblem kekal.
local function buatLogo(induk, saiz)
    local wadah = Instance.new("Frame")
    wadah.Name = "LogoWrap"
    wadah.Size = UDim2.fromOffset(saiz, saiz)
    wadah.BackgroundTransparency = 1
    wadah.BorderSizePixel = 0
    wadah.Active = false
    wadah.Parent = induk

    local emblem = buatEmblem(wadah, saiz)

    if idAsetSah(SCRIPT_LOGO_ID) then
        local img = Instance.new("ImageLabel")
        img.Name = "LogoImage"
        img.Size = UDim2.fromScale(1, 1)
        img.BackgroundTransparency = 1
        img.BorderSizePixel = 0
        img.Image = SCRIPT_LOGO_ID
        img.ScaleType = Enum.ScaleType.Fit
        img.ZIndex = 3
        img.Parent = wadah
        task.spawn(function()
            for _ = 1, 30 do
                task.wait(0.1)
                if not img.Parent then break end
                local loaded = false
                pcall(function() loaded = img.IsLoaded end)
                if loaded then
                    pcall(function() emblem:Destroy() end)
                    break
                end
            end
        end)
    end

    return wadah
end

-- 5. Profil setiap game
local function kunciProfil()
    return tostring(game.PlaceId)
end

local function teksProfil()
    local senarai = {}
    if type(Settings.Profil) == "table" then
        for placeId, p in pairs(Settings.Profil) do
            if type(p) == "table" then
                table.insert(senarai, string.format(
                    "%s (%s): selang %s min | cooldown %ss | klik %ss | had %s min | FPS %s",
                    tostring(p.Nama or placeId),
                    tostring(placeId),
                    tostring(p.IntervalMinit or "-"),
                    tostring(p.AntiAfkCooldown or "-"),
                    tostring(p.AutoClickDelay or "-"),
                    tostring(p.SessionLimitMin or 0),
                    tostring(p.FpsCap or 0)
                ))
            end
        end
    end
    if #senarai == 0 then return "Belum ada profil game disimpan." end
    return table.concat(senarai, "\n")
end

-- 6. Kawalan prestasi (bateri, FPS, GFX)
local function aplikasiFpsCap()
    local cap = math.clamp(math.floor(tonumber(Settings.FpsCap) or 0), 0, 120)
    local setCap = setfpscap or set_fps_cap or setfpslimit
    if type(setCap) == "function" then
        local nilai = cap
        if nilai <= 0 then nilai = 9999 end
        local ok = pcall(setCap, nilai)
        State.fpsCapOk = ok
        return ok
    end
    State.fpsCapOk = false
    return false
end

local function setBateri(nilai)
    State.batterySaver = nilai and true or false
    Settings.BatterySaver = State.batterySaver
    selamat(function()
        RunService:Set3dRenderingEnabled(not State.batterySaver)
    end)
    if State.batterySaver then
        State.laporanSeterusnya = math.max(State.laporanSeterusnya, os.time() + intervalSaat())
    elseif State.running then
        State.laporanSeterusnya = math.min(State.laporanSeterusnya, os.time() + intervalSaat())
    end
    simpanTetapan()
    UI.setBattery(State.batterySaver)
    UI.refresh()
end

local function setLowGfx(nilai)
    Settings.LowGfx = nilai and true or false
    if Settings.LowGfx then
        if State.kualitiAsal == nil then
            local okQ, v = pcall(function()
                local us = UserSettings():GetService("UserGameSettings")
                return us.SavedQualityLevel
            end)
            State.kualitiAsal = okQ and v or false
        end
        local ok = pcall(function()
            local us = UserSettings():GetService("UserGameSettings")
            us.SavedQualityLevel = Enum.SavedQualitySetting.QualityLevel1
        end)
        if not ok then
            pcall(function()
                settings().Rendering.QualityLevel = Enum.QualityLevel.Level01
            end)
        end
        State.lowGfxAktif = true
    else
        local ok = pcall(function()
            local us = UserSettings():GetService("UserGameSettings")
            if State.kualitiAsal and State.kualitiAsal ~= false then
                us.SavedQualityLevel = State.kualitiAsal
            else
                us.SavedQualityLevel = Enum.SavedQualitySetting.Automatic
            end
        end)
        if not ok then
            pcall(function()
                settings().Rendering.QualityLevel = Enum.QualityLevel.Automatic
            end)
        end
        State.lowGfxAktif = false
    end
    simpanTetapan()
    UI.setLowGfx(Settings.LowGfx)
    UI.refresh()
end

-- 7. Discord Webhook
local function webhookSah(url)
    if type(url) ~= "string" or url == "" then return false end
    if not string.find(url, "discord.com/api/webhooks", 1, true) and
        not string.find(url, "discordapp.com/api/webhooks", 1, true) then
        return false
    end
    return true
end

local function bolehHantarDiscord(kategori)
    if kategori == "start" then return Settings.FilterStart ~= false end
    if kategori == "report" then return Settings.FilterReport ~= false end
    if kategori == "crit" then return Settings.FilterCritical ~= false end
    return Settings.FilterWarn ~= false
end

local function avatarPemainUrl()
    return "https://www.roblox.com/headshot-thumbnail/image?userId=" .. tostring(player.UserId) .. "&width=150&height=150&format=png"
end

local function logoDiscordUrl()
    local u = tostring(Settings.BrandLogoURL or "")
    if u ~= "" and string.find(u, "^https?://") then
        return u
    end
    if State.gameIconUrl ~= "" then
        return State.gameIconUrl
    end
    return ""
end

local function ambilGameIcon(placeId)
    if not httpRequest then return "" end
    local url = "https://thumbnails.roblox.com/v1/places/gameicons?placeIds=" .. tostring(placeId) ..
        "&returnPolicy=PlaceHolder&size=150x150&format=Png&isCircular=false"
    local ok, res = pcall(function()
        return httpRequest({ Url = url, Method = "GET" })
    end)
    if not ok or type(res) ~= "table" or type(res.Body) ~= "string" then return "" end
    local okJ, data = pcall(function()
        return HttpService:JSONDecode(res.Body)
    end)
    if okJ and type(data) == "table" and type(data.data) == "table" and data.data[1] and data.data[1].imageUrl then
        return tostring(data.data[1].imageUrl)
    end
    return ""
end

local function medanEmbed()
    local status, sebab = statusSemasa()
    local tempoh = 0
    if State.running then
        tempoh = math.max(0, os.time() - State.startedAt)
    elseif State.startedAt > 0 and State.hentiPada >= State.startedAt then
        tempoh = State.hentiPada - State.startedAt
    end

    local nilaiStatus = statusTeks()
    if status == "standby" and sebab ~= "" then
        nilaiStatus = "Standby: " .. sebab
    end

    local fields = {
        { name = "Status", value = nilaiStatus, inline = true },
        { name = "Tempoh AFK", value = formatMasa(tempoh), inline = true },
        { name = "Ping", value = teksPing(), inline = true },
        { name = "FPS", value = tostring(State.fps or 0), inline = true },
        { name = "Anti-AFK", value = ("%d kali"):format(State.antiAfkCount), inline = true },
        { name = "Auto Click", value = State.clickEnabled and (tostring(Settings.AutoClickDelay) .. "s | " .. tostring(State.clickCount) .. " klik") or "Tidak Aktif", inline = true },
        { name = "CCTV", value = Settings.CctvEnabled and ((Settings.CctvMode == "presence" and "Presence" or "Server") .. " | " .. tostring(Settings.CctvTarget)) or "Mati", inline = true },
        { name = "Laporan", value = "#" .. tostring(State.reportCount), inline = true }
    }

    local stats = ambilLeaderstats()
    if stats ~= "Tiada" then
        table.insert(fields, { name = "Leaderstats", value = stats, inline = false })
    end

    table.insert(fields, {
        name = "Ringkasan Hari Ini",
        value = string.format("%s AFK | %d laporan | %d anti-AFK | %d putus", formatMasa(State.harian.saat), State.harian.laporan, State.harian.antiAfk, State.harian.putus),
        inline = false
    })

    if State.putusList[1] then
        local senarai = {}
        for i = 1, math.min(5, #State.putusList) do
            table.insert(senarai, "- " .. tostring(State.putusList[i].reason))
        end
        table.insert(fields, { name = "5 Sebab Putus Terakhir", value = table.concat(senarai, "\n"):sub(1, 1000), inline = false })
    end

    return fields
end

-- Discord HTTP dengan pengawal 429. Pulangkan ok, kod, badan, retrySelepas.
local function discordHttp(method, url, body)
    local ok, res = pcall(function()
        return httpRequest({
            Url = url,
            Method = method,
            Headers = { ["Content-Type"] = "application/json" },
            Body = body
        })
    end)
    if not ok or type(res) ~= "table" then
        return false, nil, "", 0
    end
    local kod = tonumber(res.StatusCode) or tonumber(res.status) or nil
    local teks = type(res.Body) == "string" and res.Body or ""
    local retry = 0
    if kod == 429 then
        if type(res.Headers) == "table" then
            local h = res.Headers["retry-after"] or res.Headers["Retry-After"]
            retry = tonumber(h) or 0
        end
        if retry == 0 and teks ~= "" then
            local okJ, jd = pcall(function()
                return HttpService:JSONDecode(teks)
            end)
            if okJ and type(jd) == "table" and tonumber(jd.retry_after) then
                retry = tonumber(jd.retry_after)
            end
        end
        if retry == 0 then retry = 5 end
    end
    return true, kod, teks, retry
end

local function hantarEmbed(tajuk, keterangan, warna, kritikal, diam)
    if not webhookSah(Settings.WebhookURL) then
        log("Embed dibatalkan: webhook tidak sah.")
        if not diam then
            UI.notify("warning", "Webhook Tidak Sah", "Masukkan URL Discord Webhook yang betul.")
        end
        return false
    end
    if not httpRequest then
        log("Embed dibatalkan: tiada httpRequest.")
        if not diam then
            UI.notify("error", "Tidak Disokong", "Executor ini tidak menyokong HTTP request.")
        end
        return false
    end

    local now = os.time()
    if State.webhookSekat > now then
        log("Webhook dijeda (had kadar 429). Tunggu " .. tostring(State.webhookSekat - now) .. "s.")
        return false
    end

    local mention = ""
    local pingId = tostring(Settings.PingId or ""):gsub("%D", "")
    if kritikal and pingId ~= "" then
        mention = "<@" .. pingId .. ">\n"
    end

    local embed = {
        title = tajuk,
        description = mention .. keterangan,
        color = warna,
        fields = medanEmbed(),
        author = { name = player.Name .. " - " .. infoGame.Nama, icon_url = avatarPemainUrl() },
        footer = {
            text = "AFK MONITOR " .. VERSION .. " - " .. infoGame.Jenis .. " - PlaceId " .. tostring(game.PlaceId)
        },
        timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ")
    }

    local logo = logoDiscordUrl()
    if logo ~= "" then
        embed.thumbnail = { url = logo }
        embed.footer.icon_url = logo
    end

    local allowed
    if mention ~= "" then
        allowed = { parse = { "users" } }
    else
        allowed = { parse = {} }
    end

    -- Live Edit: kemas kini mesej yang sama melalui PATCH
    if Settings.LiveEdit and State.webhookMsgId ~= "" then
        local bodyEdit = HttpService:JSONEncode({ embeds = { embed }, allowed_mentions = allowed })
        local okE, kodE, teksE, retryE = discordHttp("PATCH", Settings.WebhookURL .. "/messages/" .. State.webhookMsgId, bodyEdit)
        if okE and (kodE == nil or (kodE >= 200 and kodE < 300)) then
            State.reportCount = State.reportCount + 1
            State.lastWebhookOk = os.date("%H:%M:%S")
            log("Embed dikemas kini (PATCH, #" .. State.reportCount .. "): " .. tajuk)
            return true
        end
        if kodE == 429 then
            local jeda = math.clamp(math.ceil(retryE), 1, 300)
            State.webhookSekat = os.time() + jeda
            log("Webhook 429 (PATCH): jeda " .. tostring(jeda) .. "s.")
            return false
        end
        log("Live Edit gagal (HTTP " .. tostring(kodE or "?") .. "). Hantar mesej baharu.")
        State.webhookMsgId = ""
        if okE and kodE == nil then
            if not diam then
                UI.notify("error", "Gagal Hantar", "Webhook tidak menjawab. Semak URL dan internet.")
            end
            return false
        end
    end

    local data = {
        username = "AFK Monitor " .. VERSION,
        embeds = { embed },
        allowed_mentions = allowed
    }
    if logo ~= "" then
        data.avatar_url = logo
    end
    local body = HttpService:JSONEncode(data)
    local urlPost = Settings.WebhookURL .. (string.find(Settings.WebhookURL, "?", 1, true) and "&" or "?") .. "wait=true"

    for cubaan = 1, 2 do
        local ok, kod, teks, retry = discordHttp("POST", urlPost, body)
        if ok and (kod == nil or (kod >= 200 and kod < 300)) then
            State.reportCount = State.reportCount + 1
            State.lastWebhookOk = os.date("%H:%M:%S")
            if Settings.LiveEdit and teks ~= "" then
                local okJ, jd = pcall(function()
                    return HttpService:JSONDecode(teks)
                end)
                if okJ and type(jd) == "table" and jd.id then
                    State.webhookMsgId = tostring(jd.id)
                end
            end
            log("Embed dihantar (#" .. State.reportCount .. "): " .. tajuk)
            return true
        end

        if kod == 429 then
            local jeda = math.clamp(math.ceil(retry), 1, 300)
            State.webhookSekat = os.time() + jeda
            log("Webhook 429: had kadar. Jeda " .. tostring(jeda) .. "s.")
            break
        end

        log("Embed cubaan " .. tostring(cubaan) .. " gagal: " .. (ok and ("HTTP " .. tostring(kod or "?")) or "tiada jawapan"))
        if kod == 401 or kod == 404 or kod == 400 then break end
        task.wait(1.5)
    end

    if not diam then
        UI.notify("error", "Gagal Hantar", "Webhook tidak menjawab. Semak URL dan internet.")
    end
    return false
end

-- 8. Web Dashboard (Cloudflare Pages -> Firebase Realtime Database)
local function binaPayload(adalahLaporan)
    semakHarian()
    local status, sebab = statusSemasa()
    local tempoh = 0
    if State.running then
        tempoh = math.max(0, os.time() - State.startedAt)
    elseif State.startedAt > 0 and State.hentiPada >= State.startedAt then
        tempoh = State.hentiPada - State.startedAt
    end
    if State.resetFlag then tempoh = 0 end

    local gains = ambilGain()
    local ping = ambilPing()

    return {
        player = player.Name,
        userId = player.UserId,
        game = infoGame.Nama,
        type = infoGame.Jenis,
        creator = infoGame.Pencipta,
        placeId = game.PlaceId,
        gameId = game.GameId,
        jobId = tostring(game.JobId or ""),
        gameIcon = State.gameIconUrl or "",

        status = status,
        durationSec = tempoh,
        reset = State.resetFlag == true,
        sessionNonce = State.nonce,

        pingMs = ping,
        fps = State.fps or 0,
        antiAfkCount = State.antiAfkCount,
        lastAntiAfkAt = State.lastAntiAfkAt,
        lastAntiAfkStatus = State.lastAntiAfkStatus or "",
        autoClick = State.clickEnabled,
        autoClickDelay = tonumber(Settings.AutoClickDelay) or 0.5,
        batterySaver = State.batterySaver == true,

        cctvActive = Settings.CctvEnabled == true,
        cctvTarget = tostring(Settings.CctvTarget or ""),
        cctvMode = Settings.CctvMode or "server",
        standbyReason = status == "standby" and (sebab or "") or "",
        disconnectReason = State.disconnectReason or "",

        stats = ambilLeaderstats(),
        gains = (next(gains) ~= nil) and gains or nil,

        sessionLimitMin = math.floor(tonumber(Settings.SessionLimitMin) or 0),
        sessionLimitReached = State.sessionLimitHit == true,

        daily = {
            date = State.harian.tarikh,
            seconds = State.harian.saat,
            reports = State.harian.laporan,
            antiAfk = State.harian.antiAfk,
            disconnects = State.harian.putus
        },

        reportIntervalSec = intervalSaat(),
        report = adalahLaporan == true
    }
end

local function hantarWeb(diam, adalahLaporan)
    if not Settings.WebSync then
        if not diam then
            UI.notify("warning", "Web Sync Mati", "Hidupkan 'Hantar ke Web Dashboard' dahulu.")
        end
        return false
    end
    if not urlHttpSah(Settings.WebURL) then
        log("Web dibatalkan: URL tidak sah.")
        if not diam then
            UI.notify("warning", "URL Tidak Sah", "Masukkan URL Web Dashboard (https://...).")
        end
        return false
    end
    if Settings.WebSecret == "" then
        log("Web dibatalkan: API Secret kosong.")
        if not diam then
            UI.notify("warning", "API Secret Kosong", "Isi API Secret yang sama dengan pelayan Cloudflare.")
        end
        return false
    end
    if not httpRequest then
        if not diam then
            UI.notify("error", "Tidak Disokong", "Executor ini tidak menyokong HTTP request.")
        end
        return false
    end

    local base = asasWeb()
    if not base then return false end
    local url = base .. "/api/update"
    local resetSnap = State.resetFlag == true

    local okEncode, body = pcall(function()
        return HttpService:JSONEncode(binaPayload(adalahLaporan == true))
    end)
    if not okEncode then
        log("Web gagal: JSONEncode ralat: " .. tostring(body))
        return false
    end

    for cubaan = 1, 2 do
        local ok, res = pcall(function()
            return httpRequest({
                Url = url,
                Method = "POST",
                Headers = {
                    ["Content-Type"] = "application/json",
                    ["x-api-key"] = Settings.WebSecret
                },
                Body = body
            })
        end)

        local kod = nil
        local responseBody = ""
        local responseData = nil
        if ok and type(res) == "table" then
            kod = tonumber(res.StatusCode) or tonumber(res.statusCode) or tonumber(res.status) or nil
            responseBody = type(res.Body) == "string" and res.Body
                or (type(res.body) == "string" and res.body or "")
            if responseBody ~= "" then
                local okJson, decoded = pcall(function()
                    return HttpService:JSONDecode(responseBody)
                end)
                if okJson and type(decoded) == "table" then
                    responseData = decoded
                end
            end
        end

        -- Jangan anggap respons tanpa kod HTTP sebagai berjaya kecuali
        -- pelayan benar-benar memulangkan JSON { ok: true }.
        local berjaya = ok and (
            (kod ~= nil and kod >= 200 and kod < 300)
            or (kod == nil and responseData and responseData.ok == true)
        )

        if berjaya then
            State.webCount = State.webCount + 1
            State.webLast = "OK " .. os.date("%H:%M:%S")
            State.lastWebOk = os.time()
            State.perluHantar = false
            if resetSnap and State.resetFlag then
                State.resetFlag = false
            end
            log("Web dihantar (#" .. State.webCount .. "): " .. player.Name .. " [" .. statusSemasa() .. "] HTTP " .. tostring(kod or "OK"))
            return true
        end

        local sebab
        if not ok then
            sebab = "Ralat request: " .. tostring(res)
        elseif kod then
            sebab = "HTTP " .. tostring(kod)
        else
            sebab = "Respons tidak dikenali (tiada kod HTTP/JSON ok:true)"
        end
        if responseBody ~= "" then
            sebab = sebab .. " | " .. string.sub(responseBody:gsub("[%s]+", " "), 1, 220)
        end
        log("Web cubaan " .. tostring(cubaan) .. " gagal: " .. sebab)
        State.webLast = "Gagal: " .. sebab
        if kod == 401 or kod == 400 then break end
        task.wait(1.5)
    end

    if not diam then
        UI.notify("error", "Web Gagal", "Pelayan tidak menerima data. Semak URL dan API Secret.")
    end
    return false
end

local function ujiSambunganWeb()
    local base = asasWeb()
    if not base then
        UI.notify("warning", "URL Kosong", "Isi URL Web Dashboard dahulu.")
        return
    end
    if not httpRequest then
        UI.notify("error", "Tidak Disokong", "Executor ini tidak menyokong HTTP request.")
        return
    end

    local ok, res = pcall(function()
        return httpRequest({ Url = base .. "/api/status", Method = "GET", Headers = { accept = "application/json" } })
    end)

    if not ok or type(res) ~= "table" then
        log("Uji web gagal: tiada jawapan.")
        UI.notify("error", "Gagal", "Tiada jawapan dari pelayan.")
        return
    end

    local kod = tonumber(res.StatusCode) or tonumber(res.status)
    if kod and (kod < 200 or kod >= 300) then
        log("Uji web HTTP " .. tostring(kod))
        UI.notify("error", "Gagal", "Pelayan menjawab HTTP " .. tostring(kod) .. ".")
        return
    end

    local jumlah = "?"
    if type(res.Body) == "string" and res.Body ~= "" then
        local okJ, data = pcall(function()
            return HttpService:JSONDecode(res.Body)
        end)
        if okJ and type(data) == "table" and data.count ~= nil then
            jumlah = tostring(data.count)
        end
    end

    log("Uji web berjaya. Pemain=" .. jumlah)
    UI.notify("success", "Sambungan OK", "Pelayan hidup. Akaun dipantau: " .. jumlah .. ".")
end

local function hantarLaporanPenuh(tajuk, keterangan, warna, kategori, kritikal, diam, adalahLaporan)
    local okD = false
    local okW = false
    if webhookSah(Settings.WebhookURL) and bolehHantarDiscord(kategori) then
        okD = hantarEmbed(tajuk, keterangan, warna, kritikal == true, diam == true)
    end
    if Settings.WebSync and urlHttpSah(Settings.WebURL) and Settings.WebSecret ~= "" then
        okW = hantarWeb(diam == true, adalahLaporan == true)
    end
    if not okD and not okW and not diam then
        UI.notify("warning", "Tiada Saluran", "Isi Webhook URL atau hidupkan Web Dashboard.")
    end
    return okD or okW
end

-- 9. Tindakan
local function cubaRejoin(kongsi)
    if not TeleportService then
        UI.notify("warning", "Tidak Disokong", "TeleportService tidak tersedia.")
        return
    end
    log(kongsi and "Rejoin: teleport ke server semasa." or "Server hop: teleport ke server baharu.")
    task.spawn(function()
        task.wait(1.5)
        local ok = pcall(function()
            if kongsi and game.JobId and game.JobId ~= "" then
                TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, player)
            else
                TeleportService:Teleport(game.PlaceId, player)
            end
        end)
        if not ok then
            local ok2 = pcall(function()
                TeleportService:Teleport(game.PlaceId, player)
            end)
            if not ok2 then
                log("Teleport gagal.")
                UI.notify("error", "Teleport Gagal", "Game ini mungkin menyekat teleport.")
            end
        end
    end)
end

local function salinTeks(teks, mesej)
    if setclipboard then
        pcall(setclipboard, teks)
        UI.notify("success", "Disalin", mesej or "Disalin.")
    else
        UI.notify("warning", "Tidak Disokong", teks)
    end
end

local function ringkasanSesi()
    local tempoh = 0
    if State.running then
        tempoh = math.max(0, os.time() - State.startedAt)
    elseif State.startedAt > 0 and State.hentiPada >= State.startedAt then
        tempoh = State.hentiPada - State.startedAt
    end
    local baris = {
        "AFK MONITOR " .. VERSION,
        "Pemain: " .. player.Name,
        "Game: " .. infoGame.Nama,
        "Pencipta: " .. infoGame.Pencipta,
        "Jenis: " .. infoGame.Jenis,
        "Status: " .. statusTeks() .. " | Tempoh: " .. formatMasa(tempoh),
        "Ping: " .. teksPing() .. " | FPS: " .. tostring(State.fps or 0),
        "Anti-AFK: " .. State.antiAfkCount .. " kali | Auto Click: " .. (State.clickEnabled and (tostring(State.clickCount) .. " klik") or "Mati"),
        "Laporan Discord: " .. State.reportCount .. " | Hantar Web: " .. State.webCount,
        "Had sesi: " .. (Settings.SessionLimitMin > 0 and (tostring(Settings.SessionLimitMin) .. " min") or "Tiada"),
        "PlaceId: " .. tostring(game.PlaceId),
        "GameId: " .. tostring(game.GameId),
        "JobId: " .. tostring(game.JobId)
    }
    return table.concat(baris, "\n")
end

local function klikSkrin()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local saiz = cam.ViewportSize
    local x, y = saiz.X / 2, saiz.Y / 2
    if Settings.ClickJitter then
        x = x + math.random(-6, 6)
        y = y + math.random(-6, 6)
    end
    VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 1)
    task.wait(0.02)
    VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 1)
end

local function setAntiAfk(nilai)
    Settings.AntiAFK = nilai and true or false
    UI.setAntiAfk(Settings.AntiAFK)
    simpanTetapan()
    UI.refresh()
end

local function mulaKlik()
    if State.clickEnabled then return end
    log("Auto click dimulakan. Delay=" .. tostring(Settings.AutoClickDelay) .. "s")
    State.clickEnabled = true
    State.clickSession = State.clickSession + 1
    local sesi = State.clickSession
    UI.setClicking(true)
    UI.refresh()

    task.spawn(function()
        while State.clickEnabled and State.clickSession == sesi and UI.isAlive() do
            pcall(klikSkrin)
            State.clickCount = State.clickCount + 1
            task.wait(math.max(0.05, tonumber(Settings.AutoClickDelay) or 0.5))
        end
    end)
end

local function hentiKlik()
    if not State.clickEnabled then return end
    log("Auto click dihentikan. Jumlah klik=" .. State.clickCount)
    State.clickEnabled = false
    State.clickSession = State.clickSession + 1
    UI.setClicking(false)
    UI.refresh()
end

local function tukarKlik(nilai)
    if nilai then
        mulaKlik()
    else
        hentiKlik()
    end
    Settings.AutoClick = State.clickEnabled
    simpanTetapan()
end

-- mulaLaporan / hentiLaporan / resetTimer / laporManual / hadSesiDicapai / semakCctv
-- didefinisikan selepas ini; tukarLaporan memanggil dua yang pertama.
local mulaLaporan, hentiLaporan, resetTimer, laporManual, hadSesiDicapai, semakCctv

local function tukarLaporan(nilai)
    if nilai then
        mulaLaporan()
    else
        hentiLaporan(false, false)
    end
end

function hentiLaporan(diam, hadSesi)
    if not State.running then return end
    State.hentiPada = os.time()
    State.running = false
    State.session = State.session + 1
    State.sessionLimitHit = hadSesi == true
    State.perluHantar = false
    if State.cctvStandby then
        State.cctvStandby = false
        State.cctvReason = ""
    end
    log(hadSesi and "Laporan dihentikan: had sesi dicapai." or "Laporan dihentikan.")
    UI.setRunning(false)
    UI.refresh()
    if not diam then
        local tajuk = hadSesi and "Had Sesi Dicapai" or "AFK Dihentikan"
        local ket = hadSesi
            and ("Had sesi AFK " .. tostring(Settings.SessionLimitMin) .. " minit telah dicapai. Laporan dihentikan.")
            or "Pemantauan AFK telah dihentikan."
        hantarLaporanPenuh(tajuk, ket, hadSesi and WARNA_AMBER or WARNA_CRIMSON, hadSesi and "crit" or "warn", hadSesi == true, false, false)
    end
end

function mulaLaporan()
    if State.running then return end
    semakHarian()
    State.running = true
    State.session = State.session + 1
    State.startedAt = os.time()
    State.hentiPada = 0
    State.resetFlag = false
    State.sessionLimitHit = false
    State.disconnectReason = ""
    State.degraded = false
    State.amaranPing = false
    State.pingBuruk = 0
    State.reportCount = 0
    State.webCount = 0
    State.nonce = tostring(State.session) .. "-" .. tostring(os.time()) .. "-" .. tostring(math.random(1000, 9999))
    State.laporanSeterusnya = os.time() + intervalSaat()
    log("Laporan dimulakan. Selang=" .. tostring(intervalSaat()) .. "s. Nonce=" .. State.nonce)

    UI.setRunning(true)
    UI.refresh()

    local sesi = State.session
    task.spawn(function()
        hantarLaporanPenuh(
            "AFK Bermula",
            "Pemantauan AFK aktif. Laporan setiap " .. tostring(Settings.IntervalMinit) .. " minit.",
            WARNA_EMERALD,
            "start",
            false,
            false,
            false
        )
        UI.refresh()
    end)

    task.spawn(function()
        while UI.isAlive() and State.running and State.session == sesi do
            task.wait(1)
            if not (UI.isAlive() and State.running and State.session == sesi) then break end
            local now = os.time()
            if now >= State.laporanSeterusnya then
                local ket = "Akaun masih aktif dalam permainan."
                if State.cctvStandby then
                    ket = ket .. " Status: CCTV standby."
                end
                local ok = hantarLaporanPenuh("Laporan Status AFK", ket, WARNA_CYAN, "report", false, true, true)
                if ok then
                    State.degraded = false
                    State.harian.laporan = State.harian.laporan + 1
                    State.laporanSeterusnya = now + intervalSaat()
                else
                    if not State.degraded then
                        State.degraded = true
                        log("Watchdog: laporan gagal dihantar. Cuba lagi dalam 15s.")
                        State.perluHantar = true
                    end
                    State.laporanSeterusnya = now + 15
                end
                UI.refresh()
            end
        end
    end)
end

function resetTimer()
    if not State.running then
        State.startedAt = 0
        State.hentiPada = 0
        State.resetFlag = false
        UI.notify("info", "Reset", "Timer sudah 0j 0m 0s.")
        return
    end
    State.startedAt = os.time()
    State.hentiPada = 0
    State.resetFlag = true
    State.nonce = tostring(os.time()) .. "-" .. tostring(State.session) .. "-" .. tostring(math.random(1000, 9999))
    State.laporanSeterusnya = os.time() + intervalSaat()
    log("Timer AFK direset. Nonce=" .. State.nonce)
    UI.notify("success", "Timer Direset", "Timer AFK bermula semula dari 0j 0m 0s.")
    task.spawn(function()
        hantarWeb(false, false)
        UI.refresh()
    end)
    UI.refresh()
end

function laporManual()
    local ok = hantarLaporanPenuh("Laporan Manual", "Laporan dihantar secara manual.", WARNA_CYAN, "report", false, false, true)
    if ok then
        semakHarian()
        State.harian.laporan = State.harian.laporan + 1
        State.laporanSeterusnya = os.time() + intervalSaat()
        UI.notify("success", "Berjaya", "Laporan dihantar.")
        UI.refresh()
    end
    return ok
end

function hadSesiDicapai()
    if State.sessionLimitHit then return end
    log("Had sesi dicapai: " .. tostring(Settings.SessionLimitMin) .. " minit.")
    hentiLaporan(false, true)
    if Settings.AutoRejoin then
        cubaRejoin(true)
    end
end

-- 10. Mod CCTV
local function presenceOnline(nama)
    if not httpRequest then return nil end
    local uid = State.presenceUid[nama]
    if not uid then
        local ok, v = pcall(function()
            return Players:GetUserIdFromNameAsync(nama)
        end)
        if ok and type(v) == "number" and v > 0 then
            uid = v
            State.presenceUid[nama] = v
        else
            return nil
        end
    end
    local ok, res = pcall(function()
        return httpRequest({
            Url = "https://presence.roblox.com/v1/presence/users",
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode({ userIds = { uid } })
        })
    end)
    if not ok or type(res) ~= "table" or type(res.Body) ~= "string" then return nil end
    local okJ, data = pcall(function()
        return HttpService:JSONDecode(res.Body)
    end)
    if not okJ or type(data) ~= "table" or type(data.userPresences) ~= "table" then return nil end
    local pertama = data.userPresences[1]
    if not pertama then return nil end
    local jenis = tonumber(pertama.userPresenceType) or 0
    return jenis >= 2
end

local function tukarCctv(baru, sebab)
    if State.cctvStandby == baru and (State.cctvReason or "") == (sebab or "") then return end
    State.cctvStandby = baru
    State.cctvReason = sebab or ""
    State.perluHantar = true
    log(baru and ("CCTV standby: " .. tostring(sebab)) or "CCTV: sasaran kembali aktif.")
    if State.running then
        if baru then
            hantarLaporanPenuh(
                "CCTV Standby",
                "Sasaran " .. tostring(Settings.CctvTarget) .. " tidak aktif. Status ditukar ke standby.",
                WARNA_AMBER,
                "warn",
                false,
                true,
                false
            )
        else
            hantarLaporanPenuh(
                "CCTV Aktif Semula",
                "Sasaran " .. tostring(Settings.CctvTarget) .. " kembali aktif. AFK disambung.",
                WARNA_EMERALD,
                "start",
                false,
                true,
                false
            )
        end
    else
        hantarWeb(true, false)
    end
    UI.refresh()
end

function semakCctv()
    local target = tostring(Settings.CctvTarget or ""):match("^%s*(.-)%s*$")
    if not Settings.CctvEnabled or target == "" then
        if State.cctvStandby then
            tukarCctv(false, "")
        end
        return
    end

    local online
    if Settings.CctvMode == "presence" then
        if httpRequest then
            online = presenceOnline(target)
        else
            online = Players:FindFirstChild(target) ~= nil
        end
    else
        online = Players:FindFirstChild(target) ~= nil
    end

    if online == nil then
        return
    end
    if online and State.cctvStandby then
        tukarCctv(false, "")
    elseif not online and not State.cctvStandby then
        tukarCctv(true, "CCTV: sasaran " .. target .. " tidak aktif")
    end
end

-- 11. Rekod sebab putus (5 terakhir)
local function mesejPutus(msg)
    local t = string.lower(tostring(msg))
    return string.find(t, "kick", 1, true) ~= nil
        or string.find(t, "disconnect", 1, true) ~= nil
        or string.find(t, "lost connection", 1, true) ~= nil
        or string.find(t, "timed out", 1, true) ~= nil
        or string.find(t, "shutdown", 1, true) ~= nil
        or string.find(t, "removed from", 1, true) ~= nil
        or string.find(t, "banned", 1, true) ~= nil
        or string.find(t, "game closed", 1, true) ~= nil
end

local function rekodPutus(reason)
    local teks = tostring(reason):sub(1, 160)
    table.insert(State.putusList, 1, { reason = teks, at = os.time() })
    while #State.putusList > 5 do
        table.remove(State.putusList)
    end
    Settings.LastDisconnects = State.putusList
    State.disconnectReason = teks
    semakHarian()
    State.harian.putus = State.harian.putus + 1
    simpanTetapan()
end

local function antiAfkHandler()
    if not Settings.AntiAFK then return end
    local now = os.time()
    local cooldown = math.max(5, tonumber(Settings.AntiAfkCooldown) or ANTI_AFK_COOLDOWN_DEFAULT)
    if State.lastAntiAfkAt > 0 and (now - State.lastAntiAfkAt) < cooldown then
        return
    end

    local ok, err = pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)

    State.lastAntiAfkAt = now
    if ok then
        State.antiAfkCount = State.antiAfkCount + 1
        State.lastAntiAfkStatus = "OK (VirtualUser)"
        semakHarian()
        State.harian.antiAfk = State.harian.antiAfk + 1
    else
        State.lastAntiAfkStatus = "Gagal: " .. tostring(err):sub(1, 100)
    end
    log("Anti-AFK #" .. tostring(State.antiAfkCount) .. ": " .. State.lastAntiAfkStatus)
    UI.refresh()
end

-- 12. Profil game: simpan / guna
local function simpanProfilGame()
    if type(Settings.Profil) ~= "table" then
        Settings.Profil = {}
    end
    Settings.Profil[kunciProfil()] = {
        Nama = infoGame.Nama,
        IntervalMinit = Settings.IntervalMinit,
        AntiAfkCooldown = Settings.AntiAfkCooldown,
        AutoClickDelay = Settings.AutoClickDelay,
        SessionLimitMin = Settings.SessionLimitMin,
        FpsCap = Settings.FpsCap,
        BatterySaver = Settings.BatterySaver,
        LowGfx = Settings.LowGfx,
        AntiAFK = Settings.AntiAFK
    }
    simpanTetapan()
    log("Profil game disimpan untuk " .. infoGame.Nama .. " (" .. kunciProfil() .. ").")
    UI.notify("success", "Profil Disimpan", "Profil untuk " .. infoGame.Nama .. " disimpan.")
    UI.refresh()
end

local function gunaProfilGame(diam)
    local p = type(Settings.Profil) == "table" and Settings.Profil[kunciProfil()] or nil
    if type(p) ~= "table" then
        if not diam then
            UI.notify("warning", "Tiada Profil", "Belum ada profil untuk game ini. Tekan Simpan Profil Game Ini dahulu.")
        end
        return false
    end
    if type(p.IntervalMinit) == "number" then
        Settings.IntervalMinit = math.clamp(math.floor(p.IntervalMinit), 1, 60)
    end
    if type(p.AntiAfkCooldown) == "number" then
        Settings.AntiAfkCooldown = math.clamp(math.floor(p.AntiAfkCooldown), 10, 300)
    end
    if type(p.AutoClickDelay) == "number" then
        Settings.AutoClickDelay = math.clamp(p.AutoClickDelay, 0.1, 5)
    end
    if type(p.SessionLimitMin) == "number" then
        Settings.SessionLimitMin = math.clamp(math.floor(p.SessionLimitMin), 0, 720)
    end
    if type(p.FpsCap) == "number" then
        Settings.FpsCap = math.clamp(math.floor(p.FpsCap), 0, 120)
    end
    if type(p.AntiAFK) == "boolean" then
        Settings.AntiAFK = p.AntiAFK
    end
    if type(p.BatterySaver) == "boolean" and p.BatterySaver ~= State.batterySaver then
        setBateri(p.BatterySaver)
    end
    if type(p.LowGfx) == "boolean" and p.LowGfx ~= State.lowGfxAktif then
        setLowGfx(p.LowGfx)
    end
    aplikasiFpsCap()
    simpanTetapan()
    UI.syncControls()
    UI.refresh()
    log("Profil game digunakan untuk " .. infoGame.Nama .. ".")
    if not diam then
        UI.notify("success", "Profil Digunakan", "Tetapan profil " .. infoGame.Nama .. " telah dimuatkan.")
    end
    return true
end

-- 13. Butang terapung mudah alih + splash
local function parentGui(gui)
    local parent
    if gethui then
        local ok, h = pcall(gethui)
        if ok and h then parent = h end
    end
    if not parent then
        local ok, cg = pcall(function() return CoreGui end)
        if ok and cg then parent = cg end
    end
    if not parent then
        parent = player:WaitForChild("PlayerGui", 10) or player:FindFirstChildOfClass("PlayerGui")
    end
    if parent then
        selamat(function() gui.Parent = parent end)
    end
    if not gui.Parent then
        pcall(function() gui.Parent = CoreGui end)
    end
    return gui.Parent
end

local FLOAT_WARNA = {
    online = Color3.fromRGB(52, 211, 153),
    standby = Color3.fromRGB(245, 158, 11),
    offline = Color3.fromRGB(244, 63, 94)
}

local function kemasKiniTerasap()
    local f = State.float
    if not f then return end
    local ok = pcall(function()
        if f.gui.Parent == nil then
            State.float = nil
            return
        end
        local status = statusSemasa()
        local warna = FLOAT_WARNA[status] or FLOAT_WARNA.offline
        f.stroke.Color = warna
        f.dot.BackgroundColor3 = warna
        local tempoh = 0
        if State.running then
            tempoh = math.max(0, os.time() - State.startedAt)
        end
        f.timer.Text = formatMasaPendek(tempoh)
        f.timer.TextColor3 = warna
        if status == "standby" then
            f.title.Text = "CCTV STANDBY"
        elseif status == "online" then
            f.title.Text = "AFK MONITOR"
        else
            f.title.Text = "AFK OFF"
        end
    end)
    if not ok then
        State.float = nil
    end
end

local function buatButangTerasap()
    local ok = pcall(function()
        local gui = Instance.new("ScreenGui")
        gui.Name = "AFKMonitorFloat"
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 2147483002
        gui.IgnoreGuiInset = true
        gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

        local pil = Instance.new("TextButton")
        pil.Name = "FloatToggle"
        pil.Size = UDim2.fromOffset(166, 56)
        pil.Position = UDim2.new(1, -180, 0, 96)
        pil.BackgroundColor3 = Color3.fromRGB(13, 15, 21)
        pil.BackgroundTransparency = 0.04
        pil.AutoButtonColor = false
        pil.Text = ""
        pil.Active = true
        pil.Parent = gui

        local sudut = Instance.new("UICorner")
        sudut.CornerRadius = UDim.new(1, 0)
        sudut.Parent = pil
        local cincin = Instance.new("UIStroke")
        cincin.Color = Color3.fromRGB(244, 63, 94)
        cincin.Thickness = 2
        cincin.Transparency = 0.1
        cincin.Parent = pil

        local logo = buatLogo(pil, 38)
        logo.Position = UDim2.fromOffset(9, 9)
        logo.ZIndex = 2

        local titik = Instance.new("Frame")
        titik.Name = "StatusDot"
        titik.Size = UDim2.fromOffset(11, 11)
        titik.Position = UDim2.fromOffset(37, 37)
        titik.BackgroundColor3 = Color3.fromRGB(244, 63, 94)
        titik.BorderSizePixel = 0
        titik.ZIndex = 5
        titik.Parent = pil
        local sudutTitik = Instance.new("UICorner")
        sudutTitik.CornerRadius = UDim.new(1, 0)
        sudutTitik.Parent = titik
        local bingkaiTitik = Instance.new("UIStroke")
        bingkaiTitik.Color = Color3.fromRGB(13, 15, 21)
        bingkaiTitik.Thickness = 2
        bingkaiTitik.Parent = titik

        local tajuk = Instance.new("TextLabel")
        tajuk.BackgroundTransparency = 1
        tajuk.Position = UDim2.fromOffset(56, 9)
        tajuk.Size = UDim2.fromOffset(104, 14)
        tajuk.Font = Enum.Font.GothamBold
        tajuk.TextSize = 10
        tajuk.TextXAlignment = Enum.TextXAlignment.Left
        tajuk.TextColor3 = Color3.fromRGB(231, 234, 242)
        tajuk.Text = "AFK MONITOR"
        tajuk.ZIndex = 3
        tajuk.Parent = pil

        local timer = Instance.new("TextLabel")
        timer.BackgroundTransparency = 1
        timer.Position = UDim2.fromOffset(56, 24)
        timer.Size = UDim2.fromOffset(104, 24)
        timer.Font = Enum.Font.Code
        timer.TextSize = 18
        timer.TextXAlignment = Enum.TextXAlignment.Left
        timer.TextColor3 = Color3.fromRGB(244, 63, 94)
        timer.Text = "00:00:00"
        timer.ZIndex = 3
        timer.Parent = pil

        parentGui(gui)
        State.float = { gui = gui, pil = pil, stroke = cincin, dot = titik, title = tajuk, timer = timer }

        local dragging = false
        local moved = false
        local dragStart = nil
        local startPos = nil

        pil.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = true
                moved = false
                dragStart = input.Position
                startPos = pil.Position
            end
        end)

        UserInputService.InputChanged:Connect(function(input)
            if not dragging then return end
            if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
                local d = input.Position - dragStart
                if math.abs(d.X) > 6 or math.abs(d.Y) > 6 then
                    moved = true
                end
                if moved then
                    pil.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
                end
            end
        end)

        UserInputService.InputEnded:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                dragging = false
            end
        end)

        pil.Activated:Connect(function()
            if moved then return end
            if UI.toggleWindow then
                pcall(UI.toggleWindow)
            end
        end)

        kemasKiniTerasap()
        log("Butang terapung mudah alih dipasang.")
    end)
    if not ok then
        log("Butang terapung tidak dapat dipasang.")
    end
end

local function tunjukSplash()
    local ok = pcall(function()
        local gui = Instance.new("ScreenGui")
        gui.Name = "AFKMonitorSplash"
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 2147483001
        gui.IgnoreGuiInset = true
        gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

        local kad = Instance.new("Frame")
        kad.Name = "Splash"
        kad.AnchorPoint = Vector2.new(0.5, 0)
        kad.Position = UDim2.new(0.5, 0, 0, 18)
        kad.Size = UDim2.new(0, 320, 0, 64)
        kad.BackgroundColor3 = Color3.fromRGB(16, 18, 24)
        kad.BackgroundTransparency = 0.04
        kad.BorderSizePixel = 0
        kad.Parent = gui

        local sudut = Instance.new("UICorner")
        sudut.CornerRadius = UDim.new(0, 16)
        sudut.Parent = kad
        local bingkai = Instance.new("UIStroke")
        bingkai.Color = Color3.fromRGB(52, 211, 153)
        bingkai.Thickness = 1.5
        bingkai.Transparency = 0.35
        bingkai.Parent = kad

        local logo = buatLogo(kad, 46)
        logo.Position = UDim2.fromOffset(10, 9)

        local tajuk = Instance.new("TextLabel")
        tajuk.BackgroundTransparency = 1
        tajuk.Position = UDim2.fromOffset(66, 10)
        tajuk.Size = UDim2.new(1, -76, 0, 20)
        tajuk.Font = Enum.Font.GothamBold
        tajuk.TextSize = 14
        tajuk.TextXAlignment = Enum.TextXAlignment.Left
        tajuk.TextColor3 = Color3.fromRGB(236, 240, 248)
        tajuk.Text = "AFK MONITOR " .. VERSION
        tajuk.Parent = kad

        local sub = Instance.new("TextLabel")
        sub.BackgroundTransparency = 1
        sub.Position = UDim2.fromOffset(66, 32)
        sub.Size = UDim2.new(1, -76, 0, 22)
        sub.Font = Enum.Font.Code
        sub.TextSize = 12
        sub.TextXAlignment = Enum.TextXAlignment.Left
        sub.TextTruncate = Enum.TextTruncate.AtEnd
        sub.TextColor3 = Color3.fromRGB(52, 211, 153)
        sub.Text = "Permainan dikesan: " .. infoGame.Nama
        sub.Parent = kad

        parentGui(gui)
        task.delay(1.5, function()
            pcall(function() gui:Destroy() end)
        end)
    end)
    if not ok then
        log("Splash tidak dapat dipaparkan.")
    end
end

-- 14. Teks status untuk UI
local function teksAntiAfk()
    local terakhir = State.lastAntiAfkAt > 0 and ("terakhir " .. os.date("%H:%M:%S", State.lastAntiAfkAt)) or "belum ada"
    return string.format(
        "Jumlah: %d kali | %s\nStatus akhir: %s\nMod: player.Idled + VirtualUser (tanpa mousemoverel) | Cooldown: %ds",
        State.antiAfkCount,
        terakhir,
        State.lastAntiAfkStatus ~= "" and State.lastAntiAfkStatus or "-",
        math.floor(tonumber(Settings.AntiAfkCooldown) or ANTI_AFK_COOLDOWN_DEFAULT)
    )
end

local function teksKlik()
    return string.format(
        "Jumlah klik: %d | Status: %s | Delay: %ss | Jitter: %s",
        State.clickCount,
        State.clickEnabled and "Aktif" or "Mati",
        tostring(Settings.AutoClickDelay),
        Settings.ClickJitter and "ON" or "OFF"
    )
end

local function teksSesi()
    if (tonumber(Settings.SessionLimitMin) or 0) <= 0 then
        return "Had sesi: Tiada (0 = tanpa had).\nAuto-Rejoin: " .. (Settings.AutoRejoin and "ON" or "OFF")
    end
    local tempoh = 0
    if State.running then
        tempoh = math.max(0, os.time() - State.startedAt)
    end
    local baki = math.max(0, Settings.SessionLimitMin * 60 - tempoh)
    return string.format(
        "Had sesi: %s | Baki: %s\nAuto-Rejoin: %s",
        tostring(Settings.SessionLimitMin) .. " min",
        formatMasa(baki),
        Settings.AutoRejoin and "ON" or "OFF"
    )
end

local function teksCctv()
    if not Settings.CctvEnabled then
        return "Mod CCTV: Mati. Hidupkan dan isi nama sasaran."
    end
    local target = tostring(Settings.CctvTarget or "")
    if target == "" then
        return "Mod CCTV: Aktif tetapi nama sasaran kosong."
    end
    local mod = Settings.CctvMode == "presence" and "Presence (Roblox API)" or "Server (server semasa)"
    local status = State.cctvStandby and ("STANDBY - " .. tostring(State.cctvReason)) or "Sasaran aktif / AFK berjalan"
    return string.format("Sasaran: %s | Mod: %s\nStatus: %s", target, mod, status)
end

local function teksGrafik()
    local cap = tostring(Settings.FpsCap or 0)
    if (tonumber(Settings.FpsCap) or 0) > 0 and not State.fpsCapOk then
        cap = cap .. " (tidak disokong executor)"
    end
    return string.format(
        "FPS semasa: %d | FPS cap: %s\nLow GFX: %s | Jimat bateri: %s",
        State.fps or 0,
        cap,
        Settings.LowGfx and "ON" or "OFF",
        State.batterySaver and "ON (laporan 2x perlahan)" or "OFF"
    )
end

local function teksHook()
    local baris = {}
    table.insert(baris, "Webhook: " .. (webhookSah(Settings.WebhookURL) and "Sedia" or "Belum diisi"))
    table.insert(baris, "Live Edit: " .. (Settings.LiveEdit and "ON (PATCH)" or "OFF (POST baharu)"))
    table.insert(baris, "Logo Discord: " .. (urlHttpSah(Settings.BrandLogoURL) and Settings.BrandLogoURL or (State.gameIconUrl ~= "" and "Ikon game (auto)" or "Emblem lalai")))
    table.insert(baris, "Ping kritikal: " .. (tostring(Settings.PingId) ~= "" and ("<@" .. tostring(Settings.PingId) .. ">") or "Tiada"))
    table.insert(baris, "Penapis: Mula/Henti " .. (Settings.FilterStart and "ON" or "OFF") ..
        " | Laporan " .. (Settings.FilterReport and "ON" or "OFF") ..
        " | Amaran " .. (Settings.FilterWarn and "ON" or "OFF") ..
        " | Kritikal " .. (Settings.FilterCritical and "ON" or "OFF"))
    table.insert(baris, "Penghantaran terakhir: " .. (State.lastWebhookOk ~= "" and State.lastWebhookOk or "belum") ..
        (State.webhookMsgId ~= "" and (" | Msg ID: " .. State.webhookMsgId) or ""))
    return table.concat(baris, "\n")
end

local function teksWeb()
    local arah = State.webLast ~= "" and State.webLast or "Belum dihantar."
    return string.format(
        "Status: %s | Jumlah: %d | Watchdog: %s\nEndpoint: %s",
        arah,
        State.webCount,
        State.degraded and "DEGRADED" or "OK",
        (asasWeb() or "(URL belum diisi)") .. "/api/update"
    )
end

local function ringkasanStatus()
    local tempoh = 0
    if State.running then
        tempoh = math.max(0, os.time() - State.startedAt)
    elseif State.startedAt > 0 and State.hentiPada >= State.startedAt then
        tempoh = State.hentiPada - State.startedAt
    end
    local baris = {
        "Status: " .. statusTeks() .. " | Tempoh: " .. formatMasa(tempoh),
        "Ping: " .. teksPing() .. " | FPS: " .. tostring(State.fps or 0) .. " | Sesi #" .. tostring(State.session),
        "Laporan Discord: #" .. tostring(State.reportCount) .. " | Web: #" .. tostring(State.webCount) .. " (" .. (State.webLast ~= "" and State.webLast or "belum") .. ")",
        "Anti-AFK: " .. tostring(State.antiAfkCount) .. " kali | Auto Click: " .. (State.clickEnabled and (tostring(Settings.AutoClickDelay) .. "s | " .. tostring(State.clickCount) .. " klik") or "Mati"),
        "Had sesi: " .. ((tonumber(Settings.SessionLimitMin) or 0) > 0 and (formatMasa(math.max(0, Settings.SessionLimitMin * 60 - tempoh)) .. " lagi") or "Tiada") .. " | Watchdog: " .. (State.degraded and "DEGRADED" or "OK"),
        "Hari ini: " .. formatMasa(State.harian.saat) .. " AFK | " .. tostring(State.harian.laporan) .. " laporan | " .. tostring(State.harian.antiAfk) .. " anti-AFK",
        "Game: " .. infoGame.Nama .. " | " .. infoGame.Jenis
    }
    return table.concat(baris, "\n")
end

local function refreshNextUI()
    local ctl = UI.ctl
    if not ctl then return end
    pcall(function() if ctl.status then ctl.status:Set("AFK MONITOR " .. VERSION, ringkasanStatus()) end end)
    pcall(function() if ctl.antiPara then ctl.antiPara:Set("Bukti Anti-AFK", teksAntiAfk()) end end)
    pcall(function() if ctl.clickPara then ctl.clickPara:Set("Statistik Klik", teksKlik()) end end)
    pcall(function() if ctl.sesiPara then ctl.sesiPara:Set("Status Had Sesi", teksSesi()) end end)
    pcall(function() if ctl.cctvPara then ctl.cctvPara:Set("Status CCTV", teksCctv()) end end)
    pcall(function() if ctl.grafikPara then ctl.grafikPara:Set("Telemetri Prestasi", teksGrafik()) end end)
    pcall(function() if ctl.profilPara then ctl.profilPara:Set("Profil Tersimpan", teksProfil()) end end)
    pcall(function() if ctl.hookPara then ctl.hookPara:Set("Status Webhook", teksHook()) end end)
    pcall(function() if ctl.webPara then ctl.webPara:Set("Status Penghantaran Web", teksWeb()) end end)
    pcall(function()
        if ctl.configPara then
            ctl.configPara:Set("Fail Tetapan", "Auto-save: " .. CONFIG_FILE .. " | Config NextUI: " .. CONFIG_NAME .. " | Mod UI: NextUI")
        end
    end)
end

-- 15. Pasang Logo pada header NextUI
local function pasangLogoHeader(gui, judul)
    local ok, hasil = pcall(function()
        for _, d in ipairs(gui:GetDescendants()) do
            if d:IsA("TextLabel") and d.Text == judul then
                local klip = d.Parent
                if klip and klip:IsA("GuiObject") then
                    local logo = buatLogo(klip, 40)
                    logo.AnchorPoint = Vector2.new(0, 0.5)
                    logo.Position = UDim2.new(0, 8, 0.5, 0)
                    logo.ZIndex = 5
                    d.Position = UDim2.fromOffset(54, 0)
                    d.Size = UDim2.new(1, -60, 1, 0)
                    pcall(function() d.TextSize = 14 end)
                    pcall(function() d.TextTruncate = Enum.TextTruncate.AtEnd end)
                    return true
                end
            end
        end
        return false
    end)
    if ok and hasil then
        log("Logo dipasang pada header NextUI.")
    else
        log("Logo header tidak dapat dipasang; logo kekal di splash, butang terapung dan banner Utama.")
    end
end

-- 16. Pasang GUI: NextUI dahulu, UI sandaran jika gagal
local function buatUI()
    local okUI, NextUI = pcall(function()
        return loadstring(game:HttpGet("https://diser.me/nextui/source.lua"))()
    end)

    if okUI and type(NextUI) == "table" and NextUI.CreateWindow then
        log("NextUI dimuatkan.")
        NextUI.ConfigFolder = CONFIG_DIR
        NextUIRef = NextUI
        local judulTetingkap = "AFK MONITOR " .. VERSION

        local okWin, Window = pcall(function()
            return NextUI:CreateWindow({
                Title = judulTetingkap,
                SubTitle = infoGame.Nama,
                Theme = "Dark",
                Size = Vector2.new(720, 500),
                MobileButton = false
            })
        end)

        if okWin and Window and Window.Gui then
            State.mode = "nextui"
            local gui = Window.Gui
            UI.gui = gui
            if Window.MobileButton then
                pcall(function() Window.MobileButton.Visible = false end)
            end

            task.spawn(function()
                task.wait(2)
                pcall(function()
                    if Window._intro then Window._intro = nil end
                    if not Window.Visible then Window:Toggle(true) end
                end)
                log("Tetingkap dipaparkan (Visible=" .. tostring(Window.Visible) .. ", Parent=" .. tostring(gui.Parent and gui.Parent.Name) .. ").")
            end)

            UI.toggleWindow = function()
                pcall(function() Window:Toggle() end)
            end

            pcall(function() pasangLogoHeader(gui, judulTetingkap) end)

            UI.notify = function(kind, title, content)
                local fn = NextUI.Info
                if kind == "success" then fn = NextUI.Success
                elseif kind == "warning" then fn = NextUI.Warning
                elseif kind == "error" then fn = NextUI.Error end
                pcall(fn, NextUI, title, content)
            end

            local ctl = {}
            UI.ctl = ctl

            -- ===== TAB 1: UTAMA =====
            local UtamaTab = Window:AddTab({ Title = "Utama", Icon = "home" })
            local SecStatus = UtamaTab:AddSection({ Title = "Status Langsung - " .. judulTetingkap, Icon = "activity", Side = "Full" })

            ctl.status = SecStatus:AddParagraph({ Title = judulTetingkap, Content = "Memuatkan..." })

            ctl.report = SecStatus:AddToggle({
                Title = "Mula Laporan AFK",
                Description = "Hantar laporan berkala ke Discord dan Web Dashboard",
                Style = "Switch",
                Default = false,
                Callback = function(state)
                    tukarLaporan(state)
                end
            })

            SecStatus:AddButton({
                Title = "Hantar Laporan Sekarang",
                Description = "Hantar satu laporan tanpa mengubah jadual",
                Callback = function()
                    laporManual()
                end
            })

            SecStatus:AddButton({
                Title = "Set Semula Timer (Reset)",
                Description = "Snap timer AFK ke 0j 0m 0s di Web Dashboard",
                Callback = function()
                    resetTimer()
                end
            })

            local SecAlat = UtamaTab:AddSection({ Title = "Alat Pantas", Icon = "zap", Side = "Full" })

            SecAlat:AddButton({
                Title = "Salin GameId",
                Description = "Salin GameId, PlaceId dan JobId semasa",
                Callback = function()
                    local text = "GameId: " .. tostring(game.GameId) .. "\nPlaceId: " .. tostring(game.PlaceId) .. "\nJobId: " .. tostring(game.JobId)
                    salinTeks(text, "GameId, PlaceId dan JobId disalin.")
                end
            })

            SecAlat:AddButton({
                Title = "Rejoin Server Ini",
                Description = "Teleport semula ke server yang sama",
                Callback = function()
                    cubaRejoin(true)
                end
            })

            SecAlat:AddButton({
                Title = "Server Hop",
                Description = "Teleport ke server baharu dalam game yang sama",
                Callback = function()
                    cubaRejoin(false)
                end
            })

            SecAlat:AddButton({
                Title = "Salin Pautan Server",
                Description = "Salin pautan roblox:// untuk server semasa",
                Callback = function()
                    local link = "roblox://experiences/start?placeId=" .. tostring(game.PlaceId) .. "&gameInstanceId=" .. tostring(game.JobId)
                    salinTeks(link, "Pautan server disalin.")
                end
            })

            SecAlat:AddButton({
                Title = "Salin Ringkasan Sesi",
                Description = "Salin status terkini ke clipboard",
                Callback = function()
                    salinTeks(ringkasanSesi(), "Ringkasan sesi disalin.")
                end
            })

            SecAlat:AddButton({
                Title = "Salin Log Konsol",
                Description = "Salin baris [AFK-Monitor] untuk laporan ralat",
                Callback = function()
                    salinTeks(table.concat(Logs, "\n"), "Log konsol disalin.")
                end
            })

            -- ===== TAB 2: AUTOMASI & CCTV =====
            local AutoTab = Window:AddTab({ Title = "Automasi & CCTV", Icon = "shield" })

            local SecAnti = AutoTab:AddSection({ Title = "Anti-AFK Pintar", Icon = "shield", Side = "Full" })
            ctl.anti = SecAnti:AddToggle({
                Title = "Hidupkan Anti-AFK",
                Description = "player.Idled + VirtualUser (selamat untuk mudah alih)",
                Style = "Switch",
                Default = Settings.AntiAFK,
                Callback = function(v)
                    setAntiAfk(v)
                end
            })
            ctl.antiCooldown = SecAnti:AddSlider({
                Title = "Jeda Anti-AFK (Cooldown)",
                Description = "Jarak masa minimum antara tindakan anti-AFK",
                Min = 10,
                Max = 300,
                Default = Settings.AntiAfkCooldown,
                Increment = 5,
                Suffix = " s",
                Flag = "afk_anticooldown",
                Callback = function(v)
                    Settings.AntiAfkCooldown = math.floor(v)
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.antiPara = SecAnti:AddParagraph({ Title = "Bukti Anti-AFK", Content = teksAntiAfk() })

            local SecKlik = AutoTab:AddSection({ Title = "Auto Clicker", Icon = "zap", Side = "Full" })
            ctl.click = SecKlik:AddToggle({
                Title = "Auto Clicker",
                Description = "Klik automatik di tengah skrin",
                Style = "Switch",
                Default = Settings.AutoClick,
                Callback = function(v)
                    tukarKlik(v)
                end
            })
            ctl.clickDelay = SecKlik:AddSlider({
                Title = "Kelajuan Klik",
                Description = "Jarak masa setiap klik",
                Min = 0.1,
                Max = 5,
                Default = Settings.AutoClickDelay,
                Increment = 0.1,
                Suffix = " s",
                Flag = "afk_clickdelay",
                Callback = function(v)
                    Settings.AutoClickDelay = v
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.jitter = SecKlik:AddToggle({
                Title = "Jitter Klik",
                Description = "Ubah sedikit posisi klik",
                Style = "Switch",
                Default = Settings.ClickJitter,
                Flag = "afk_jitter",
                Callback = function(v)
                    Settings.ClickJitter = v and true or false
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.clickPara = SecKlik:AddParagraph({ Title = "Statistik Klik", Content = teksKlik() })

            local SecSesi = AutoTab:AddSection({ Title = "Had Sesi & Auto-Rejoin", Icon = "timer", Side = "Full" })
            ctl.sessionLimit = SecSesi:AddSlider({
                Title = "Had Sesi AFK",
                Description = "0 = tanpa had. Laporan berhenti bila had dicapai.",
                Min = 0,
                Max = 720,
                Default = Settings.SessionLimitMin,
                Increment = 5,
                Suffix = " min",
                Flag = "afk_sessionlimit",
                Callback = function(v)
                    Settings.SessionLimitMin = math.floor(v)
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.autoRejoin = SecSesi:AddToggle({
                Title = "Auto-Rejoin Pintar",
                Description = "Teleport semula bila had sesi atau kick dikesan",
                Style = "Switch",
                Default = Settings.AutoRejoin,
                Callback = function(v)
                    Settings.AutoRejoin = v and true or false
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.sesiPara = SecSesi:AddParagraph({ Title = "Status Had Sesi", Content = teksSesi() })

            local SecCctv = AutoTab:AddSection({ Title = "Mod CCTV (Sasaran)", Icon = "eye", Side = "Full" })
            ctl.cctv = SecCctv:AddToggle({
                Title = "Hidupkan Mod CCTV",
                Description = "Standby bila sasaran luar talian, sambung bila sasaran kembali",
                Style = "Switch",
                Default = Settings.CctvEnabled,
                Callback = function(v)
                    Settings.CctvEnabled = v and true or false
                    simpanTetapan()
                    task.spawn(function() pcall(semakCctv) end)
                    UI.refresh()
                end
            })
            ctl.cctvTarget = SecCctv:AddTextbox({
                Title = "Nama Sasaran (Username Roblox)",
                Description = "Pemain yang dipantau oleh Mod CCTV",
                Placeholder = "NamaSasaran",
                Default = Settings.CctvTarget,
                Finished = false,
                Flag = "afk_cctvtarget",
                Callback = function(text)
                    Settings.CctvTarget = (text or ""):match("^%s*(.-)%s*$")
                    simpanTetapan()
                    task.spawn(function() pcall(semakCctv) end)
                    UI.refresh()
                end
            })
            ctl.cctvMode = SecCctv:AddDropdown({
                Title = "Mod Semakan Sasaran",
                Description = "Server = dalam server semasa | Presence = status Roblox",
                Values = { "Server", "Presence" },
                Default = Settings.CctvMode == "presence" and "Presence" or "Server",
                Flag = "afk_cctvmode",
                Callback = function(v)
                    Settings.CctvMode = (v == "Presence") and "presence" or "server"
                    simpanTetapan()
                    task.spawn(function() pcall(semakCctv) end)
                    UI.refresh()
                end
            })
            ctl.cctvPara = SecCctv:AddParagraph({ Title = "Status CCTV", Content = teksCctv() })

            -- ===== TAB 3: PRESTASI =====
            local PrefTab = Window:AddTab({ Title = "Prestasi", Icon = "zap" })

            local SecBateri = PrefTab:AddSection({ Title = "Jimat Bateri & Laporan", Icon = "battery-charging", Side = "Full" })
            ctl.battery = SecBateri:AddToggle({
                Title = "Jimat Bateri (3D Off + Laporan 2x Perlahan)",
                Description = "Matikan render 3D dan lambatkan selang laporan 2 kali",
                Style = "Switch",
                Default = Settings.BatterySaver,
                Callback = function(v)
                    setBateri(v)
                end
            })
            SecBateri:AddParagraph({
                Title = "Cara Ia Berfungsi",
                Content = "Render 3D dimatikan melalui RunService:Set3dRenderingEnabled(false). Selang laporan Discord dan Web berganda (contoh 10 min menjadi 20 min) untuk menjimatkan bateri dan kuota."
            })
            SecBateri:AddButton({
                Title = "Hantar ke Web Sekarang",
                Description = "Hantar kemas kini tanpa menunggu selang",
                Callback = function()
                    if hantarWeb(false, false) then
                        UI.notify("success", "Berjaya", "Status dihantar ke Web Dashboard.")
                        UI.refresh()
                    end
                end
            })

            local SecGrafik = PrefTab:AddSection({ Title = "Grafik & FPS", Icon = "gauge", Side = "Full" })
            ctl.fpsCap = SecGrafik:AddSlider({
                Title = "Had FPS (FPS Cap)",
                Description = "0 = tanpa had. Guna setfpscap executor jika ada.",
                Min = 0,
                Max = 120,
                Default = Settings.FpsCap,
                Increment = 5,
                Suffix = " FPS",
                Flag = "afk_fpscap",
                Callback = function(v)
                    Settings.FpsCap = math.floor(v)
                    aplikasiFpsCap()
                    if Settings.FpsCap > 0 and not State.fpsCapOk then
                        log("FPS cap tidak disokong oleh executor ini.")
                    end
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.lowGfx = SecGrafik:AddToggle({
                Title = "Low GFX Booster",
                Description = "Turunkan kualiti grafik ke tahap 1 (boleh dipulihkan)",
                Style = "Switch",
                Default = Settings.LowGfx,
                Callback = function(v)
                    setLowGfx(v)
                end
            })
            ctl.grafikPara = SecGrafik:AddParagraph({ Title = "Telemetri Prestasi", Content = teksGrafik() })

            local SecProfil = PrefTab:AddSection({ Title = "Profil Setiap Game", Icon = "layers", Side = "Full" })
            ctl.profileAuto = SecProfil:AddToggle({
                Title = "Auto Guna Profil Game",
                Description = "Guna tetapan tersimpan mengikut PlaceId semasa mula",
                Style = "Switch",
                Default = Settings.ProfilAuto,
                Flag = "afk_profileauto",
                Callback = function(v)
                    Settings.ProfilAuto = v and true or false
                    simpanTetapan()
                    UI.refresh()
                end
            })
            SecProfil:AddButton({
                Title = "Simpan Profil Game Ini",
                Description = "Simpan selang, cooldown, klik, had sesi, FPS cap, bateri dan Low GFX untuk game ini",
                Callback = function()
                    simpanProfilGame()
                end
            })
            SecProfil:AddButton({
                Title = "Guna Profil Game Ini",
                Description = "Guna semula tetapan yang disimpan untuk game ini",
                Callback = function()
                    gunaProfilGame(false)
                end
            })
            ctl.profilPara = SecProfil:AddParagraph({ Title = "Profil Tersimpan", Content = teksProfil() })

            -- ===== TAB 4: WEBHOOK & WEB =====
            local HookTab = Window:AddTab({ Title = "Webhook & Web", Icon = "globe" })

            local SecDiscord = HookTab:AddSection({ Title = "Discord Webhook", Icon = "send", Side = "Full" })
            ctl.webhook = SecDiscord:AddTextbox({
                Title = "Webhook URL",
                Description = "URL Discord Webhook. Disimpan automatik di peranti.",
                Placeholder = "https://discord.com/api/webhooks/...",
                Default = Settings.WebhookURL,
                Finished = false,
                Flag = "afk_webhook",
                Callback = function(text)
                    local baru = (text or ""):gsub("%s+", "")
                    if baru ~= Settings.WebhookURL then
                        State.webhookMsgId = ""
                    end
                    Settings.WebhookURL = baru
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.brandLogo = SecDiscord:AddTextbox({
                Title = "Custom Brand Logo URL",
                Description = "Avatar bot dan ikon footer Discord. Kosong = ikon game rasmi.",
                Placeholder = "https://contoh.com/logo.png",
                Default = Settings.BrandLogoURL,
                Finished = false,
                Flag = "afk_brandlogo",
                Callback = function(text)
                    Settings.BrandLogoURL = (text or ""):gsub("%s+", "")
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.liveEdit = SecDiscord:AddToggle({
                Title = "Live Edit (PATCH)",
                Description = "Kemas kini embed yang sama untuk laporan seterusnya",
                Style = "Switch",
                Default = Settings.LiveEdit,
                Flag = "afk_liveedit",
                Callback = function(v)
                    Settings.LiveEdit = v and true or false
                    if not Settings.LiveEdit then
                        State.webhookMsgId = ""
                    end
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.pingId = SecDiscord:AddTextbox({
                Title = "Critical Alert Ping ID",
                Description = "ID Discord untuk <@ID> bila amaran kritikal (kick / had sesi)",
                Placeholder = "123456789012345678",
                Default = Settings.PingId,
                Finished = false,
                Flag = "afk_pingid",
                Callback = function(text)
                    Settings.PingId = (text or ""):gsub("%D", "")
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.filterStart = SecDiscord:AddToggle({
                Title = "Penapis: Mula / Henti / CCTV",
                Description = "Hantar embed untuk peristiwa mula, henti dan CCTV",
                Style = "Switch",
                Default = Settings.FilterStart,
                Flag = "afk_filterstart",
                Callback = function(v)
                    Settings.FilterStart = v and true or false
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.filterReport = SecDiscord:AddToggle({
                Title = "Penapis: Laporan Berkala",
                Description = "Hantar embed laporan status berkala",
                Style = "Switch",
                Default = Settings.FilterReport,
                Flag = "afk_filterreport",
                Callback = function(v)
                    Settings.FilterReport = v and true or false
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.filterWarn = SecDiscord:AddToggle({
                Title = "Penapis: Amaran & Standby",
                Description = "Hantar embed amaran, standby dan laporan lewat",
                Style = "Switch",
                Default = Settings.FilterWarn,
                Flag = "afk_filterwarn",
                Callback = function(v)
                    Settings.FilterWarn = v and true or false
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.filterCritical = SecDiscord:AddToggle({
                Title = "Penapis: Kritikal",
                Description = "Hantar embed kick dan had sesi",
                Style = "Switch",
                Default = Settings.FilterCritical,
                Flag = "afk_filtercrit",
                Callback = function(v)
                    Settings.FilterCritical = v and true or false
                    simpanTetapan()
                    UI.refresh()
                end
            })
            SecDiscord:AddButton({
                Title = "Uji Webhook (1 Ketuk)",
                Description = "Hantar mesej ujian ke Discord",
                Callback = function()
                    if hantarEmbed("Ujian Webhook", "Sambungan AFK MONITOR " .. VERSION .. " berjaya! Game: " .. infoGame.Nama, WARNA_CYAN, false, false) then
                        UI.notify("success", "Berjaya", "Mesej ujian dihantar.")
                        UI.refresh()
                    end
                end
            })
            ctl.hookPara = SecDiscord:AddParagraph({ Title = "Status Webhook", Content = teksHook() })

            local SecWeb = HookTab:AddSection({ Title = "Web Dashboard (Firebase)", Icon = "cloud", Side = "Full" })
            ctl.webSync = SecWeb:AddToggle({
                Title = "Hantar ke Web Dashboard",
                Description = "Hantar status ke /api/update (Firebase Realtime Database)",
                Style = "Switch",
                Default = Settings.WebSync,
                Flag = "afk_websync",
                Callback = function(v)
                    Settings.WebSync = v and true or false
                    simpanTetapan()
                    if Settings.WebSync then
                        State.perluHantar = true
                    end
                    UI.refresh()
                end
            })
            ctl.webUrl = SecWeb:AddTextbox({
                Title = "URL Web Dashboard",
                Description = "Contoh: https://afk-monitor.pages.dev",
                Placeholder = "https://nama-projek.pages.dev",
                Default = Settings.WebURL,
                Finished = false,
                Flag = "afk_weburl",
                Callback = function(text)
                    Settings.WebURL = (text or ""):gsub("%s+", "")
                    simpanTetapan()
                    UI.refresh()
                end
            })
            ctl.webSecret = SecWeb:AddTextbox({
                Title = "API Secret",
                Description = "Sama dengan env API_SECRET di Cloudflare",
                Placeholder = "kata-laluan-rahsia",
                Default = Settings.WebSecret,
                Finished = false,
                Flag = "afk_websecret",
                Callback = function(text)
                    Settings.WebSecret = (text or ""):gsub("%s+", "")
                    simpanTetapan()
                end
            })
            ctl.interval = SecWeb:AddSlider({
                Title = "Selang Laporan",
                Description = "Dikongsi oleh Discord dan Web Dashboard (berganda bila Jimat Bateri ON)",
                Min = 1,
                Max = 60,
                Default = Settings.IntervalMinit,
                Increment = 1,
                Suffix = " min",
                Flag = "afk_interval",
                Callback = function(v)
                    Settings.IntervalMinit = math.floor(v)
                    State.laporanSeterusnya = os.time() + intervalSaat()
                    simpanTetapan()
                    UI.refresh()
                end
            })
            SecWeb:AddButton({
                Title = "Hantar ke Web Sekarang",
                Description = "Hantar satu kemas kini tanpa menunggu selang",
                Callback = function()
                    if hantarWeb(false, false) then
                        UI.notify("success", "Berjaya", "Status dihantar ke Web Dashboard.")
                        UI.refresh()
                    end
                end
            })
            SecWeb:AddButton({
                Title = "Uji Sambungan Web",
                Description = "Baca /api/status untuk pastikan URL dan Firebase betul",
                Callback = function()
                    ujiSambunganWeb()
                end
            })
            ctl.webPara = SecWeb:AddParagraph({ Title = "Status Penghantaran Web", Content = teksWeb() })

            local SecConfig = HookTab:AddSection({ Title = "Konfigurasi", Icon = "settings", Side = "Full" })
            ctl.autoStart = SecConfig:AddToggle({
                Title = "Auto-Mula Laporan",
                Description = "Mulakan laporan bila skrip dimuatkan",
                Style = "Switch",
                Default = Settings.AutoStart,
                Flag = "afk_autostart",
                Callback = function(v)
                    Settings.AutoStart = v and true or false
                    simpanTetapan()
                end
            })
            ctl.configPara = SecConfig:AddParagraph({ Title = "Fail Tetapan", Content = "Auto-save: " .. CONFIG_FILE })
            HookTab:AddConfigManager({ Title = "Config NextUI", Description = "Simpan / muat config NextUI ke folder AFKMonitor" })

            -- Setter & sinkronisasi kawalan
            local function setCtl(key, value, silent)
                local obj = ctl[key]
                if not obj then return end
                pcall(function() obj:Set(value, silent) end)
            end

            UI.syncControls = function()
                setCtl("anti", Settings.AntiAFK, true)
                setCtl("antiCooldown", Settings.AntiAfkCooldown, true)
                setCtl("click", State.clickEnabled, true)
                setCtl("clickDelay", Settings.AutoClickDelay, true)
                setCtl("jitter", Settings.ClickJitter, true)
                setCtl("sessionLimit", Settings.SessionLimitMin, true)
                setCtl("autoRejoin", Settings.AutoRejoin, true)
                setCtl("cctv", Settings.CctvEnabled, true)
                setCtl("cctvTarget", Settings.CctvTarget)
                setCtl("cctvMode", Settings.CctvMode == "presence" and "Presence" or "Server", true)
                setCtl("battery", State.batterySaver, true)
                setCtl("fpsCap", Settings.FpsCap, true)
                setCtl("lowGfx", Settings.LowGfx, true)
                setCtl("profileAuto", Settings.ProfilAuto, true)
                setCtl("webhook", Settings.WebhookURL)
                setCtl("brandLogo", Settings.BrandLogoURL)
                setCtl("liveEdit", Settings.LiveEdit, true)
                setCtl("pingId", Settings.PingId)
                setCtl("filterStart", Settings.FilterStart, true)
                setCtl("filterReport", Settings.FilterReport, true)
                setCtl("filterWarn", Settings.FilterWarn, true)
                setCtl("filterCritical", Settings.FilterCritical, true)
                setCtl("webSync", Settings.WebSync, true)
                setCtl("webUrl", Settings.WebURL)
                setCtl("webSecret", Settings.WebSecret)
                setCtl("interval", Settings.IntervalMinit, true)
                setCtl("autoStart", Settings.AutoStart, true)
                setCtl("report", State.running, true)
            end

            UI.setRunning = function(on)
                setCtl("report", on and true or false, true)
            end
            UI.setClicking = function(on)
                setCtl("click", on and true or false, true)
            end
            UI.setAntiAfk = function(on)
                setCtl("anti", on and true or false, true)
            end
            UI.setBattery = function(on)
                setCtl("battery", on and true or false, true)
            end
            UI.setCctv = function(on)
                setCtl("cctv", on and true or false, true)
            end
            UI.setLowGfx = function(on)
                setCtl("lowGfx", on and true or false, true)
            end
            UI.refresh = refreshNextUI

            gui.AncestryChanged:Connect(function(_, parent)
                if not parent then
                    log("Tetingkap ditutup. Membersihkan gelung...")
                    State.running = false
                    State.clickEnabled = false
                    State.session = State.session + 1
                    State.clickSession = State.clickSession + 1
                    if State.batterySaver then
                        pcall(function() RunService:Set3dRenderingEnabled(true) end)
                    end
                    if State.float and State.float.gui then
                        pcall(function() State.float.gui:Destroy() end)
                    end
                end
            end)

            -- Auto-Load: NextUI config "default" (nilai Flag sahaja)
            State.memuatConfig = true
            local okLoad, loaded = pcall(function()
                return NextUI:LoadConfig(CONFIG_NAME)
            end)
            State.memuatConfig = false
            if okLoad and loaded then
                log("Config NextUI dimuatkan: " .. CONFIG_NAME)
            else
                log("Tiada config NextUI. Guna tetapan fail sendiri.")
            end
            simpanFail()
            UI.syncControls()
            UI.refresh()
            return
        end

        log("CreateWindow gagal: " .. tostring(Window))
    else
        log("NextUI gagal dimuat: " .. tostring(NextUI))
    end

    -- ===== UI SANDARAN (ringan tetapi lengkap) =====
    log("Mod sandaran digunakan.")
    State.mode = "fallback"
    local gui = Instance.new("ScreenGui")
    gui.Name = "AFKMonitorFallback"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 2147483000
    gui.IgnoreGuiInset = true
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    parentGui(gui)
    UI.gui = gui

    local frame = Instance.new("Frame")
    frame.Name = "Panel"
    frame.Size = UDim2.fromOffset(336, 604)
    frame.Position = UDim2.new(0, 16, 0.5, -302)
    frame.BackgroundColor3 = Color3.fromRGB(16, 18, 24)
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Draggable = true
    frame.Parent = gui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 16)
    corner.Parent = frame
    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(36, 41, 56)
    stroke.Thickness = 1
    stroke.Parent = frame

    local logoKecil = buatLogo(frame, 34)
    logoKecil.Position = UDim2.fromOffset(12, 12)

    local title = Instance.new("TextLabel")
    title.BackgroundTransparency = 1
    title.Position = UDim2.fromOffset(54, 11)
    title.Size = UDim2.new(1, -66, 0, 20)
    title.Font = Enum.Font.GothamBold
    title.TextSize = 14
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.TextColor3 = Color3.fromRGB(236, 240, 248)
    title.Text = "AFK MONITOR " .. VERSION
    title.Parent = frame

    local subTitle = Instance.new("TextLabel")
    subTitle.BackgroundTransparency = 1
    subTitle.Position = UDim2.fromOffset(54, 29)
    subTitle.Size = UDim2.new(1, -66, 0, 16)
    subTitle.Font = Enum.Font.Code
    subTitle.TextSize = 11
    subTitle.TextXAlignment = Enum.TextXAlignment.Left
    subTitle.TextTruncate = Enum.TextTruncate.AtEnd
    subTitle.TextColor3 = Color3.fromRGB(52, 211, 153)
    subTitle.Text = infoGame.Nama .. " | " .. infoGame.Jenis
    subTitle.Parent = frame

    local statusLbl = Instance.new("TextLabel")
    statusLbl.Size = UDim2.new(1, -24, 0, 120)
    statusLbl.Position = UDim2.fromOffset(12, 52)
    statusLbl.BackgroundColor3 = Color3.fromRGB(11, 13, 19)
    statusLbl.BorderSizePixel = 0
    statusLbl.Font = Enum.Font.Code
    statusLbl.TextSize = 11
    statusLbl.TextColor3 = Color3.fromRGB(210, 216, 230)
    statusLbl.TextXAlignment = Enum.TextXAlignment.Left
    statusLbl.TextYAlignment = Enum.TextYAlignment.Top
    statusLbl.TextWrapped = true
    statusLbl.Text = "Memuatkan..."
    statusLbl.Parent = frame
    local statusCorner = Instance.new("UICorner")
    statusCorner.CornerRadius = UDim.new(0, 8)
    statusCorner.Parent = statusLbl
    local statusPad = Instance.new("UIPadding")
    statusPad.PaddingTop = UDim.new(0, 8)
    statusPad.PaddingBottom = UDim.new(0, 8)
    statusPad.PaddingLeft = UDim.new(0, 8)
    statusPad.PaddingRight = UDim.new(0, 8)
    statusPad.Parent = statusLbl

    local function buatKotak(y, placeholder, nilai)
        local box = Instance.new("TextBox")
        box.Size = UDim2.new(1, -24, 0, 26)
        box.Position = UDim2.fromOffset(12, y)
        box.BackgroundColor3 = Color3.fromRGB(22, 25, 34)
        box.BorderSizePixel = 0
        box.ClearTextOnFocus = false
        box.Font = Enum.Font.Code
        box.TextSize = 11
        box.TextColor3 = Color3.fromRGB(236, 240, 248)
        box.PlaceholderColor3 = Color3.fromRGB(110, 118, 136)
        box.PlaceholderText = placeholder
        box.Text = nilai
        box.Parent = frame
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, 7)
        c.Parent = box
        return box
    end

    local boxWebhook = buatKotak(182, "https://discord.com/api/webhooks/...", Settings.WebhookURL)
    local boxWeb = buatKotak(212, "https://nama-projek.pages.dev", Settings.WebURL)
    local boxSecret = buatKotak(242, "API Secret", Settings.WebSecret)
    local boxBrand = buatKotak(272, "Brand Logo URL (kosong = ikon game)", Settings.BrandLogoURL)
    local boxCctv = buatKotak(302, "Nama sasaran CCTV", Settings.CctvTarget)

    local function btn(text, y, callback, kanan)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0.5, -18, 0, 30)
        b.Position = kanan and UDim2.new(0.5, 6, 0, y) or UDim2.fromOffset(12, y)
        b.BackgroundColor3 = Color3.fromRGB(24, 28, 38)
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamBold
        b.TextSize = 11
        b.TextColor3 = Color3.fromRGB(230, 235, 245)
        b.Text = text
        b.Parent = frame
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, 8)
        c.Parent = b
        local s = Instance.new("UIStroke")
        s.Color = Color3.fromRGB(36, 41, 56)
        s.Thickness = 1
        s.Parent = b
        b.MouseButton1Click:Connect(callback)
        return b
    end

    local startBtn = btn("Mula Laporan", 338, function()
        tukarLaporan(not State.running)
    end)
    local resetBtn = btn("Set Semula", 338, function()
        resetTimer()
    end, true)
    local clickBtn = btn("Auto Click", 372, function()
        tukarKlik(not State.clickEnabled)
    end)
    local antiBtn = btn("Anti-AFK: ON", 372, function()
        setAntiAfk(not Settings.AntiAFK)
    end, true)
    local cctvBtn = btn("CCTV: OFF", 406, function()
        Settings.CctvEnabled = not Settings.CctvEnabled
        simpanTetapan()
        task.spawn(function() pcall(semakCctv) end)
        UI.refresh()
    end)
    local webBtn = btn("Web: OFF", 406, function()
        Settings.WebSync = not Settings.WebSync
        simpanTetapan()
        State.perluHantar = Settings.WebSync
        UI.refresh()
    end, true)
    local testBtn = btn("Uji Webhook", 440, function()
        hantarEmbed("Ujian Webhook", "UI sandaran AFK MONITOR " .. VERSION .. " berjaya dihubungkan.", WARNA_CYAN, false, false)
    end)
    local webTestBtn = btn("Hantar Web", 440, function()
        if hantarWeb(false, false) then
            UI.notify("success", "Berjaya", "Status dihantar ke Web Dashboard.")
        end
    end, true)
    local rejoinBtn = btn("Rejoin Server", 474, function()
        cubaRejoin(true)
    end)
    local hopBtn = btn("Server Hop", 474, function()
        cubaRejoin(false)
    end, true)
    local hideBtn = btn("Sembunyi UI", 508, function()
        frame.Visible = not frame.Visible
    end)
    local closeBtn = btn("Tutup UI", 508, function()
        gui:Destroy()
    end, true)

    local nota = Instance.new("TextLabel")
    nota.Size = UDim2.new(1, -24, 0, 36)
    nota.Position = UDim2.fromOffset(12, 550)
    nota.BackgroundTransparency = 1
    nota.Font = Enum.Font.Code
    nota.TextSize = 10
    nota.TextColor3 = Color3.fromRGB(140, 148, 164)
    nota.TextWrapped = true
    nota.TextXAlignment = Enum.TextXAlignment.Left
    nota.TextYAlignment = Enum.TextYAlignment.Top
    nota.Text = "Isi Webhook dan URL Web, kemudian tekan Mula Laporan. Ketuk butang terapung untuk tunjuk atau sembunyi panel ini."
    nota.Parent = frame

    local function simpanKotak()
        local webhookBaru = (boxWebhook.Text or ""):gsub("%s+", "")
        if webhookBaru ~= Settings.WebhookURL then
            State.webhookMsgId = ""
        end
        Settings.WebhookURL = webhookBaru
        Settings.WebURL = (boxWeb.Text or ""):gsub("%s+", "")
        Settings.WebSecret = (boxSecret.Text or ""):gsub("%s+", "")
        Settings.BrandLogoURL = (boxBrand.Text or ""):gsub("%s+", "")
        local targetBaru = (boxCctv.Text or ""):match("^%s*(.-)%s*$")
        if targetBaru ~= Settings.CctvTarget then
            Settings.CctvTarget = targetBaru
            task.spawn(function() pcall(semakCctv) end)
        end
        simpanTetapan()
        UI.refresh()
    end

    boxWebhook.FocusLost:Connect(simpanKotak)
    boxWeb.FocusLost:Connect(simpanKotak)
    boxSecret.FocusLost:Connect(simpanKotak)
    boxBrand.FocusLost:Connect(simpanKotak)
    boxCctv.FocusLost:Connect(simpanKotak)

    UI.ctl = {}
    UI.syncControls = function()
        pcall(function() boxWebhook.Text = Settings.WebhookURL end)
        pcall(function() boxWeb.Text = Settings.WebURL end)
        pcall(function() boxSecret.Text = Settings.WebSecret end)
        pcall(function() boxBrand.Text = Settings.BrandLogoURL end)
        pcall(function() boxCctv.Text = Settings.CctvTarget end)
    end

    local notifyText = ""
    local notifyUntil = 0

    UI.notify = function(kind, ttl, content)
        notifyText = "[" .. string.upper(tostring(kind)) .. "] " .. tostring(ttl) .. " - " .. tostring(content or "")
        notifyUntil = os.time() + 4
    end

    UI.toggleWindow = function()
        pcall(function()
            if frame.Parent then
                frame.Visible = not frame.Visible
            end
        end)
    end

    UI.refresh = function()
        if os.time() > notifyUntil then
            notifyText = ""
        end
        local teks = ringkasanStatus()
        if notifyText ~= "" then
            teks = notifyText .. "\n\n" .. teks
        end
        statusLbl.Text = teks
        startBtn.Text = State.running and "Henti Laporan" or "Mula Laporan"
        clickBtn.Text = State.clickEnabled and "Henti Klik" or "Auto Click"
        antiBtn.Text = Settings.AntiAFK and "Anti-AFK: ON" or "Anti-AFK: OFF"
        cctvBtn.Text = Settings.CctvEnabled and "CCTV: ON" or "CCTV: OFF"
        webBtn.Text = Settings.WebSync and "Web: ON" or "Web: OFF"
        startBtn.BackgroundColor3 = State.running and Color3.fromRGB(120, 28, 45) or Color3.fromRGB(22, 90, 66)
        startBtn.TextColor3 = State.running and Color3.fromRGB(255, 200, 210) or Color3.fromRGB(190, 250, 225)
        cctvBtn.BackgroundColor3 = Settings.CctvEnabled and Color3.fromRGB(92, 62, 12) or Color3.fromRGB(24, 28, 38)
        webBtn.BackgroundColor3 = Settings.WebSync and Color3.fromRGB(16, 70, 82) or Color3.fromRGB(24, 28, 38)
        resetBtn.Text = "Set Semula"
        resetBtn.Visible = true
        hopBtn.Text = "Server Hop"
        hideBtn.Text = frame.Visible and "Sembunyi UI" or "Tunjuk UI"
        closeBtn.Text = "Tutup UI"
    end
    UI.setRunning = function() end
    UI.setClicking = function() end
    UI.setAntiAfk = function(on)
        Settings.AntiAFK = on
    end
    UI.setBattery = function() end
    UI.setCctv = function() end
    UI.setLowGfx = function() end

    UI.refresh()
end

-- 17. Acara permainan
local function sambungAcara()
    State.idleConn = player.Idled:Connect(function()
        antiAfkHandler()
    end)

    State.errorConn = GuiService.ErrorMessageChanged:Connect(function(msg)
        if not msg or msg == "" then return end
        log("ErrorMessageChanged: " .. tostring(msg))
        if not mesejPutus(msg) then return end
        State.lastKick = tostring(msg)
        rekodPutus(msg)
        if State.running then
            hantarLaporanPenuh("Amaran Kritikal", "Mesej Roblox: " .. tostring(msg), WARNA_CRIMSON, "crit", true, false, false)
        end
        if Settings.AutoRejoin then
            cubaRejoin(true)
        end
        UI.refresh()
    end)
end

-- 18. Mulakan
local function logAwal()
    log("Mula " .. VERSION .. ". PlaceId=" .. tostring(game.PlaceId) .. " JobId=" .. tostring(game.JobId))
    log("Executor: httpRequest=" .. tostring(httpRequest ~= nil) ..
        " writefile=" .. tostring(writefile ~= nil) ..
        " gethui=" .. tostring(gethui ~= nil) ..
        " setclipboard=" .. tostring(setclipboard ~= nil) ..
        " setfpscap=" .. tostring((setfpscap or set_fps_cap or setfpslimit) ~= nil))
end

logAwal()
if muatFail() then
    log("Tetapan dimuatkan dari " .. CONFIG_FILE)
else
    log("Tiada tetapan lama. Guna nilai lalai.")
end
if type(Settings.LastDisconnects) == "table" then
    State.putusList = Settings.LastDisconnects
    while #State.putusList > 5 do
        table.remove(State.putusList)
    end
end
semakHarian()

buatUI()

if not UI.isAlive() then
    log("GUI tidak dipasang. Skrip berhenti.")
    if State.idleConn then State.idleConn:Disconnect() end
    if State.errorConn then State.errorConn:Disconnect() end
    return
end

log("GUI dipasang (mod: " .. State.mode .. ", parent: " .. tostring(UI.gui.Parent and UI.gui.Parent.Name) .. ").")

-- Logo game untuk Discord (jika BRAND_LOGO_URL kosong)
task.spawn(function()
    pcall(function()
        State.gameIconUrl = ambilGameIcon(game.PlaceId) or ""
    end)
    if State.gameIconUrl ~= "" then
        log("Ikon game diperoleh untuk Discord.")
    end
end)

-- Sambung acara permainan
sambungAcara()

-- Guna profil game jika diaktifkan (sebelum AutoStart)
if Settings.ProfilAuto then
    gunaProfilGame(true)
end
if Settings.LowGfx then
    setLowGfx(true)
end
if Settings.BatterySaver then
    setBateri(true)
end
aplikasiFpsCap()
if Settings.AutoClick then
    tukarKlik(true)
end
UI.refresh()

-- Butang terapung + splash
buatButangTerasap()
tunjukSplash()

-- FPS: kira frame setiap saat melalui RenderStepped
local frameCount = 0
local fpsConn = RunService.RenderStepped:Connect(function()
    frameCount = frameCount + 1
end)

-- Jam status: 1 saat (FPS, harian, had sesi, heartbeat, watchdog, butang terapung)
task.spawn(function()
    local lastBeat = 0
    while UI.isAlive() do
        task.wait(1)
        State.fps = frameCount
        frameCount = 0
        semakHarian()
        local now = os.time()

        local status = statusSemasa()
        if State.running and status == "online" then
            State.harian.saat = State.harian.saat + 1
        end

        -- Had sesi
        if State.running and (tonumber(Settings.SessionLimitMin) or 0) > 0 then
            if (now - State.startedAt) >= (Settings.SessionLimitMin * 60) then
                hadSesiDicapai()
            end
        end

        -- Connection Health Guard
        if State.running then
            local ping = ambilPing()
            if ping > 1000 then
                State.pingBuruk = State.pingBuruk + 1
            else
                State.pingBuruk = 0
            end
            if State.pingBuruk >= 3 and not State.amaranPing then
                State.amaranPing = true
                log("Connection Health Guard: ping > 1000 ms selama 3 semakan.")
                task.spawn(function()
                    hantarLaporanPenuh("Sambungan Tidak Stabil", "Ping melebihi 1000 ms selama 3 semakan berturut-turut. Laporan mungkin lewat.", WARNA_AMBER, "warn", false, true, false)
                end)
            elseif State.pingBuruk == 0 and State.amaranPing then
                State.amaranPing = false
                log("Connection Health Guard: ping pulih.")
            end
        end

        -- Heartbeat Web: kemas kini ping/telemetri setiap 15s selagi Web Sync aktif.
        -- Ini tetap menghantar telemetri walaupun laporan AFK dihentikan.
        if Settings.WebSync and (State.perluHantar or (now - lastBeat) >= HEARTBEAT_SEC) then
            lastBeat = now
            task.spawn(function()
                hantarWeb(true, false)
            end)
        elseif not Settings.WebSync then
            State.perluHantar = false
        end

        UI.refresh()
        kemasKiniTerasap()
    end

    log("GUI ditutup. Semua gelung berhenti.")
    State.running = false
    State.clickEnabled = false
    State.session = State.session + 1
    State.clickSession = State.clickSession + 1
    if State.batterySaver then
        pcall(function() RunService:Set3dRenderingEnabled(true) end)
    end
    if State.lowGfxAktif then
        pcall(function()
            local us = UserSettings():GetService("UserGameSettings")
            us.SavedQualityLevel = Enum.SavedQualitySetting.Automatic
        end)
    end
    if fpsConn then pcall(function() fpsConn:Disconnect() end) end
    if State.idleConn then State.idleConn:Disconnect() end
    if State.errorConn then State.errorConn:Disconnect() end
    if State.float and State.float.gui then pcall(function() State.float.gui:Destroy() end) end
end)

-- Gelung Mod CCTV (semak setiap 15 saat)
task.spawn(function()
    while UI.isAlive() do
        task.wait(15)
        if Settings.CctvEnabled then
            pcall(semakCctv)
        end
    end
end)

-- Auto-Mula
if Settings.AutoStart and not State.running then
    task.delay(2, function()
        if UI.isAlive() and not State.running then
            tukarLaporan(true)
        end
    end)
end
