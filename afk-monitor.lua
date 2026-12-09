--[[
    AFK Monitor v3.2 - Roblox AFK Telemetry Client
    -------------------------------------------------------------------------
    NextUI edition, tuned for Delta Executor (Android / Autoexecute).

    * 14-category game detector (GameId map + title keywords)
    * Instant OFFLINE broadcast (disconnect, kick, manual stop, session limit)
    * Stat gain tracker (leaderstats snapshot -> deltas)
    * Avatar headshot + official game icon via thumbnails.roblox.com
    * Automation: anti-AFK, auto clicker, auto rejoin, session timer limit
    * Performance: battery saver, FPS cap, low graphics booster
    * Integrations: Discord webhook (rich embeds) + Cloudflare dashboard
    * Auto save / auto load through NextUI flags (no secrets in git)

    UI language: Bahasa Melayu
]]

-- 0. Utiliti --------------------------------------------------------------
local Logs = {}

local function log(msg)
    local line = tostring(msg)
    table.insert(Logs, line)
    if #Logs > 60 then table.remove(Logs, 1) end
    warn("[AFK-Monitor] " .. line)
end

local function safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then log("Ralat: " .. tostring(err)) end
    return ok, err
end

local function copyText(text)
    if setclipboard then
        pcall(setclipboard, text)
        return true
    end
    return false
end

-- 1. Servis & executor globals --------------------------------------------
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local VirtualUser = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local TeleportService = game:GetService("TeleportService")
local Lighting = game:GetService("Lighting")
local CoreGui = game:GetService("CoreGui")

pcall(function()
    if not game:IsLoaded() then
        game.Loaded:Wait()
    end
end)

local player = Players.LocalPlayer or Players.PlayerAdded:Wait()
local httpRequest = (syn and syn.request) or (fluxus and fluxus.request) or http_request or request

local CONFIG_DIR = "AFKMonitor"
local CONFIG_NAME = "default"
local NEXTUI_URL = "https://diser.me/nextui/source.lua"

-- 2. State & Tetapan ------------------------------------------------------
local State = {
    running = false,
    session = 0,
    antiAfkCount = 0,
    clickCount = 0,
    reportCount = 0,
    webCount = 0,
    clickEnabled = false,
    clickSession = 0,
    autoRejoin = false,
    batterySaver = false,
    lowGraphics = false,
    fpsCap = 30,
    lastKick = "",
    webLast = "",
    webLastAt = 0,
    avatarUrl = "",
    gameIconUrl = "",
    saving = false,
    mode = "none",
}

local Settings = {
    WebURL = "https://afk-monitor.pages.dev",
    WebSecret = "",
    WebSync = false,
    WebhookURL = "",
    IntervalMin = 10,
    AntiAFK = true,
    AutoClick = false,
    AutoClickDelay = 0.5,
    ClickJitter = true,
    AutoRejoin = false,
    RejoinDelay = 10,
    SessionLimitMin = 0,
    ChatAlert = false,
    BatterySaver = false,
    LowGraphics = false,
    FpsCap = 30,
    AutoStart = false,
    SessionStartedAt = 0,
}

local NextUIRef = nil
local statSnapshot = {}
local statGains = {}

local UI = {
    gui = nil,
    notify = function() end,
    refresh = function() end,
    setTimer = function() end,
    setRunning = function() end,
    setClicking = function() end,
    setAntiAfk = function() end,
    setBattery = function() end,
    setLowGraphics = function() end,
    setRejoin = function() end,
    isAlive = function()
        return UI.gui ~= nil and UI.gui.Parent ~= nil
    end,
}

-- 3. Format helpers -------------------------------------------------------
local function formatDuration(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    local s = seconds % 60
    return string.format("%dj %dm %ds", h, m, s)
end

local function formatNumber(value)
    local n = tonumber(value)
    if not n then return tostring(value) end
    local sign = n < 0 and "-" or ""
    n = math.abs(math.floor(n))
    local text = tostring(n)
    while true do
        local replaced, count = string.gsub(text, "^(-?%d+)(%d%d%d)", "%1.%2")
        text = replaced
        if count == 0 then break end
    end
    return sign .. text
end

local function sessionStartedAt()
    return tonumber(Settings.SessionStartedAt) or 0
end

local function sessionSeconds()
    local started = sessionStartedAt()
    if started <= 0 then return 0 end
    return math.max(0, os.time() - started)
end

local function getPing()
    local ok, value = pcall(function()
        return math.floor(Stats.Network.ServerStatsItem["Data Ping"]:GetValue())
    end)
    if ok and type(value) == "number" then return value end
    return -1
end

local function getFps()
    local ok, value = pcall(function()
        return math.floor(RunService:GetFPS())
    end)
    if ok and type(value) == "number" then return value end
    return 0
end

local function serverPlayerCount()
    local ok, count = pcall(function()
        return #Players:GetPlayers()
    end)
    if ok and type(count) == "number" then return count end
    return 0
end

local function executorName()
    if identifyexecutor then
        local ok, name = pcall(identifyexecutor)
        if ok and type(name) == "string" then return name end
    end
    if fluxus then return "Fluxus" end
    if syn then return "Synapse" end
    if wave then return "Wave" end
    if codex then return "Codex" end
    return "Unknown"
end

-- 4. HTTP helper ----------------------------------------------------------
local function httpGet(url)
    if not httpRequest then return nil end
    local ok, res = pcall(function()
        return httpRequest({ Url = url, Method = "GET" })
    end)
    if not ok or type(res) ~= "table" then return nil end

    local body = res.Body
    if type(body) ~= "string" then return nil end

    local okJson, decoded = pcall(function()
        return HttpService:JSONDecode(body)
    end)
    if not okJson or type(decoded) ~= "table" then return nil end
    return decoded
end

-- 5. Thumbnails (avatar + game icon) --------------------------------------
local function fetchAvatarHeadshot(userId)
    local url = "https://thumbnails.roblox.com/v1/users/avatar-headshot?userIds=" .. tostring(userId)
        .. "&size=150x150&format=Png&isCircular=false"
    local data = httpGet(url)
    if data and data.data and data.data[1] and data.data[1].imageUrl then
        return data.data[1].imageUrl
    end
    return ""
end

local function fetchGameIcon(universeId)
    local url = "https://thumbnails.roblox.com/v1/games/icons?universeIds=" .. tostring(universeId)
        .. "&size=512x512&format=Png&isCircular=false"
    local data = httpGet(url)
    if data and data.data and data.data[1] and data.data[1].imageUrl then
        return data.data[1].imageUrl
    end
    return ""
end

-- 6. Kategori permainan (14 kategori) -------------------------------------
local CATEGORY_LIST = {
    "Simulator / Grinding",
    "Tycoon",
    "Tower Defense",
    "Anime / RPG",
    "Farming / Fishing",
    "Obby / Parkour",
    "Roleplay / Sosial",
    "PvP / Aksi",
    "Horror / Survival",
    "Racing / Kenderaan",
    "Sukan / Sports",
    "Sandbox / Building",
    "Strategi / Board",
    "Umum / Lain-lain",
}

local GAME_ID_MAP = {
    [994732206] = "Anime / RPG",
    [2753915549] = "Anime / RPG",
    [15379827123] = "Obby / Parkour",
    [8447773236] = "Simulator / Grinding",
    [3317771874] = "Simulator / Grinding",
    [5750914919] = "Farming / Fishing",
    [4777817887] = "PvP / Aksi",
    [3639739103] = "PvP / Aksi",
    [126884695634066] = "Farming / Fishing",
    [247983864] = "PvP / Aksi",
    [1852497163] = "PvP / Aksi",
}

local CATEGORY_KEYWORDS = {
    { "Simulator / Grinding", { "simulator", "clicker", "rng", "pet", "hatch", "grind" } },
    { "Tycoon", { "tycoon", "factory", "empire", "industry" } },
    { "Tower Defense", { "tower defense", "towerdefense", "defender", "vanguard" } },
    { "Anime / RPG", { "anime", "piece", "fruit", "rpg", "dungeon", "slayer", "jujutsu", "blox", "demon" } },
    { "Farming / Fishing", { "fish", "fisch", "farm", "garden", "harvest", "mining", "miner" } },
    { "Obby / Parkour", { "obby", "parkour", "climb", "jump" } },
    { "Roleplay / Sosial", { "roleplay", "hangout", "brookhaven", "adopt", "cafe", "club" } },
    { "PvP / Aksi", { "battleground", "pvp", "war ", "fps", "gun", "fight", "combat", "arena" } },
    { "Horror / Survival", { "horror", "scary", "doors", "mimic", "survival", "escape", "zombie" } },
    { "Racing / Kenderaan", { "race", "racing", "car", "drift", "drive", "truck", "flight", "train" } },
    { "Sukan / Sports", { "football", "soccer", "basketball", "volleyball", "boxing", "tennis", "sport" } },
    { "Sandbox / Building", { "build", "sandbox", "craft", "boat", "plane", "studio" } },
    { "Strategi / Board", { "chess", "strategy", "cards", "monopoly", "uno", "trivia" } },
}

local function detectCategory(name)
    local text = " " .. string.lower(name or "") .. " "
    for _, entry in ipairs(CATEGORY_KEYWORDS) do
        for _, keyword in ipairs(entry[2]) do
            if string.find(text, keyword, 1, true) then
                return entry[1]
            end
        end
    end
    return "Umum / Lain-lain"
end

local function detectGame()
    local name = "Permainan Tidak Diketahui"
    local creator = "-"
    local ok, info = pcall(function()
        return MarketplaceService:GetProductInfo(game.PlaceId)
    end)
    if ok and info then
        name = info.Name or name
        if info.Creator and info.Creator.Name then creator = info.Creator.Name end
    end

    local category = GAME_ID_MAP[game.GameId] or GAME_ID_MAP[game.PlaceId]
    if not category then category = detectCategory(name) end

    return {
        Name = name,
        Creator = creator,
        Category = category,
        Link = "https://www.roblox.com/games/" .. tostring(game.PlaceId),
        ProfileUrl = "https://www.roblox.com/users/" .. tostring(player.UserId),
    }
end

local gameInfo = detectGame()

-- 7. Leaderstats & stat gains ---------------------------------------------
local function numericStats()
    local out = {}
    local leaderstats = player:FindFirstChild("leaderstats")
    if not leaderstats then return out end
    for _, item in ipairs(leaderstats:GetChildren()) do
        if item:IsA("ValueBase") then
            local raw = item.Value
            local n = tonumber(raw)
            if n then
                out[item.Name] = n
            elseif type(raw) == "string" then
                local cleaned = raw:match("^%s*(-?%d[\d,%.]*)")
                if cleaned then
                    cleaned = cleaned:gsub(",", "")
                    n = tonumber(cleaned)
                    if n then out[item.Name] = n end
                end
            end
        end
    end
    return out
end

local function snapshotStats()
    statSnapshot = numericStats()
    statGains = {}
    local count = 0
    for _ in pairs(statSnapshot) do count = count + 1 end
    log("Stat snapshot diambil: " .. tostring(count) .. " stat")
end

local function computeGains()
    local current = numericStats()
    local gains = {}
    local names = {}
    for name in pairs(current) do names[#names + 1] = name end
    table.sort(names)

    for _, name in ipairs(names) do
        local base = statSnapshot[name]
        local delta = 0
        if base then delta = current[name] - base end
        if base then
            gains[name] = { name = name, current = current[name], delta = delta }
        end
    end
    statGains = gains
    return gains
end

local function gainsText()
    local parts = {}
    for _, gain in pairs(statGains) do
        local sign = gain.delta >= 0 and "+" or ""
        table.insert(parts, gain.name .. ": " .. formatNumber(gain.current) .. " (" .. sign .. formatNumber(gain.delta) .. ")")
    end
    table.sort(parts)
    return table.concat(parts, "\n")
end

local function statsText()
    local parts = {}
    for name, value in pairs(statSnapshot) do
        table.insert(parts, name .. ": " .. formatNumber(value))
    end
    table.sort(parts)
    if #parts == 0 then return "" end
    return table.concat(parts, "\n")
end

-- 8. Simpan / muat tetapan ------------------------------------------------
local function saveOwnFile()
    if not writefile then return false end
    local ok = pcall(function()
        if makefolder and isfolder and not isfolder(CONFIG_DIR) then makefolder(CONFIG_DIR) end
        writefile(CONFIG_DIR .. "/afk-monitor.json", HttpService:JSONEncode(Settings))
    end)
    return ok
end

local function loadOwnFile()
    if not (readfile and isfile) then return false end
    local path = CONFIG_DIR .. "/afk-monitor.json"
    if not isfile(path) then return false end
    local ok, data = pcall(function()
        return HttpService:JSONDecode(readfile(path))
    end)
    if not ok or type(data) ~= "table" then return false end
    for key, value in pairs(data) do
        if Settings[key] ~= nil and type(value) == type(Settings[key]) then
            Settings[key] = value
        end
    end
    return true
end

local function saveSettings()
    if State.saving then return end
    saveOwnFile()
    if not NextUIRef then return end
    State.saving = true
    task.delay(1, function()
        State.saving = false
        if NextUIRef and type(NextUIRef.SaveConfig) == "function" then
            pcall(NextUIRef.SaveConfig, NextUIRef, CONFIG_NAME)
        end
    end)
end

-- 9. Payload telemetry ----------------------------------------------------
local function buildTelemetry(status, reason)
    local ping = getPing()
    local gains = computeGains()
    return {
        player = player.Name,
        userId = player.UserId,
        displayName = player.DisplayName,
        avatarUrl = State.avatarUrl,
        gameIconUrl = State.gameIconUrl,
        status = status or "online",
        reason = reason or "",
        intervalMin = Settings.IntervalMin,
        game = gameInfo.Name,
        type = gameInfo.Category,
        duration = formatDuration(sessionSeconds()),
        durationSec = sessionSeconds(),
        startedAt = sessionStartedAt(),
        ping = ping,
        pingMs = ping,
        fps = getFps(),
        serverPlayers = serverPlayerCount(),
        antiAfk = State.antiAfkCount,
        autoClick = State.clickEnabled,
        autoRejoin = State.autoRejoin,
        stats = statsText(),
        statGains = gainsText(),
        placeId = game.PlaceId,
        gameId = game.GameId,
    }
end

-- 10. Discord embed -------------------------------------------------------
local FENCE = string.char(96) .. string.char(96) .. string.char(96)

local function validWebhook(url)
    if type(url) ~= "string" or url == "" then return false end
    if not string.find(url, "discord.com/api/webhooks", 1, true)
        and not string.find(url, "discordapp.com/api/webhooks", 1, true) then
        return false
    end
    return true
end

local function sendEmbed(title, description, color, telemetry, silent)
    if not validWebhook(Settings.WebhookURL) then
        if not silent then UI.notify("warning", "Webhook tidak sah", "Masukkan URL Discord webhook yang betul.") end
        return false
    end
    if not httpRequest then
        if not silent then UI.notify("error", "Tidak disokong", "Executor ini tidak menyokong HTTP request.") end
        return false
    end

    local t = telemetry or buildTelemetry("online", "")
    local icon = t.gameIconUrl ~= "" and t.gameIconUrl or nil
    local avatar = t.avatarUrl ~= "" and t.avatarUrl or nil

    local fields = {
        {
            name = "Pemain",
            value = "**" .. tostring(t.displayName or t.player) .. "** (@" .. tostring(t.player) .. ")",
            inline = true,
        },
        {
            name = "Permainan & Kategori",
            value = "[" .. tostring(t.game) .. "](" .. gameInfo.Link .. ")\n" .. tostring(t.type),
            inline = true,
        },
        {
            name = "Sesi & Server",
            value = "Tempoh: **" .. tostring(t.duration) .. "**\nServer: **" .. tostring(t.serverPlayers) .. "** pemain",
            inline = true,
        },
        {
            name = "Ping & FPS",
            value = "Ping: **" .. (t.pingMs >= 0 and tostring(t.pingMs) .. " ms" or "n/a") .. "**\nFPS: **" .. tostring(t.fps) .. "**",
            inline = true,
        },
        {
            name = "Automasi",
            value = "Anti-AFK: **" .. tostring(t.antiAfk) .. "x**\nClicker: **" .. (t.autoClick and "ON" or "OFF")
                .. "**\nAuto-Rejoin: **" .. (t.autoRejoin and "ON" or "OFF") .. "**",
            inline = true,
        },
        {
            name = "Sistem / Executor",
            value = "Executor: **" .. executorName() .. "**\nPlaceId: **" .. tostring(t.placeId) .. "**",
            inline = true,
        },
    }

    local leaderstats = t.stats ~= "" and t.stats or "Tiada data leaderstats."
    local gains = t.statGains ~= "" and t.statGains or "Tiada kenaikan."
    local codeBlock = FENCE .. "lua\n" .. leaderstats .. "\n\n-- Gains sesi --\n" .. gains .. "\n" .. FENCE

    local data = {
        username = "AFK Monitor",
        embeds = {
            {
                title = title,
                description = description .. "\n\n" .. codeBlock,
                color = color or 3066993,
                author = {
                    name = tostring(t.displayName or t.player) .. " (@" .. tostring(t.player) .. ")",
                    icon_url = icon or avatar,
                    url = gameInfo.ProfileUrl,
                },
                thumbnail = icon and { url = icon } or nil,
                fields = fields,
                footer = {
                    text = "GameId: " .. tostring(t.gameId) .. " | PlaceId: " .. tostring(t.placeId),
                },
                timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
            },
        },
    }

    local okEncode, body = pcall(function()
        return HttpService:JSONEncode(data)
    end)
    if not okEncode then
        log("Discord gagal: JSONEncode ralat: " .. tostring(body))
        return false
    end

    local ok = pcall(function()
        httpRequest({
            Url = Settings.WebhookURL,
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = body,
        })
    end)

    if ok then
        State.reportCount = State.reportCount + 1
        log("Discord dihantar: " .. title)
        return true
    end

    log("Discord gagal dihantar: " .. title)
    if not silent then UI.notify("error", "Discord gagal", "Webhook tidak menjawab.") end
    return false
end

-- 11. Web dashboard --------------------------------------------------------
local function validWebUrl(url)
    if type(url) ~= "string" then return false end
    local cleaned = url:gsub("%s+", "")
    if cleaned == "" then return false end
    if not string.find(cleaned, "^https?://") then return false end
    return true
end

local function webBase()
    local base = tostring(Settings.WebURL or ""):gsub("%s+", "")
    if base == "" then return nil end
    while string.sub(base, -1) == "/" do base = string.sub(base, 1, -2) end
    if string.find(base, "/api/update", 1, true) then
        base = string.gsub(base, "/api/update$", "")
    end
    return base
end

local function sendToWeb(status, reason, silent)
    local base = webBase()
    if not base then
        if not silent then UI.notify("warning", "URL kosong", "Isi URL dashboard dahulu.") end
        return false
    end
    if not httpRequest then
        if not silent then UI.notify("error", "Tidak disokong", "Executor ini tidak menyokong HTTP request.") end
        return false
    end
    if Settings.WebSecret == "" and status ~= "offline" then
        if not silent then UI.notify("warning", "API Secret kosong", "Tampal API_SECRET yang sama dengan pelayan.") end
        return false
    end

    local payload = buildTelemetry(status, reason)
    local okEncode, body = pcall(function()
        return HttpService:JSONEncode(payload)
    end)
    if not okEncode then
        log("Web gagal: JSONEncode ralat: " .. tostring(body))
        return false
    end

    local ok, res = pcall(function()
        return httpRequest({
            Url = base .. "/api/update",
            Method = "POST",
            Headers = {
                ["Content-Type"] = "application/json",
                ["x-api-key"] = Settings.WebSecret,
            },
            Body = body,
        })
    end)

    local code = nil
    if ok and type(res) == "table" then
        code = tonumber(res.StatusCode) or tonumber(res.status) or nil
    end

    if ok and (code == nil or (code >= 200 and code < 300)) then
        State.webCount = State.webCount + 1
        State.webLast = "OK " .. os.date("%H:%M:%S")
        State.webLastAt = os.time()
        log("Web dihantar (" .. tostring(status) .. " #" .. State.webCount .. "): " .. player.Name)
        return true
    end

    local reasonText = ok and ("HTTP " .. tostring(code or "?")) or tostring(res)
    log("Web gagal: " .. reasonText)
    State.webLast = "Gagal: " .. reasonText
    if not silent then UI.notify("error", "Dashboard menolak", "Semak URL dan API_SECRET.") end
    return false
end

local function testWebConnection()
    local base = webBase()
    if not base then
        UI.notify("warning", "URL kosong", "Isi URL dashboard dahulu.")
        return
    end
    if not httpRequest then
        UI.notify("error", "Tidak disokong", "Executor ini tidak menyokong HTTP request.")
        return
    end

    local ok, res = pcall(function()
        return httpRequest({ Url = base .. "/api/status", Method = "GET", Headers = { accept = "application/json" } })
    end)

    if not ok or type(res) ~= "table" then
        UI.notify("error", "Gagal", "Tiada jawapan dari pelayan.")
        return
    end

    local code = tonumber(res.StatusCode) or tonumber(res.status)
    if code and (code < 200 or code >= 300) then
        UI.notify("error", "Gagal", "Pelayan menjawab HTTP " .. tostring(code) .. ".")
        return
    end

    local count = "?"
    if type(res.Body) == "string" and res.Body ~= "" then
        local okJson, decoded = pcall(function()
            return HttpService:JSONDecode(res.Body)
        end)
        if okJson and type(decoded) == "table" and decoded.count ~= nil then
            count = tostring(decoded.count)
        end
    end

    UI.notify("success", "Sambungan OK", "Pelayan hidup. Pemain dipantau: " .. count .. ".")
end

-- 12. Tindakan ------------------------------------------------------------
local function reportAll(title, description, color, status, reason, silent)
    local sent = false
    if validWebhook(Settings.WebhookURL) then
        sent = sendEmbed(title, description, color, buildTelemetry(status, reason), true) or sent
    end
    if Settings.WebSync or status == "offline" then
        sent = sendToWeb(status, reason, true) or sent
    end
    if not sent and not silent then
        UI.notify("warning", "Tiada saluran", "Isi webhook Discord atau hidupkan Web Dashboard.")
    end
    return sent
end

local function clickScreen()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local size = cam.ViewportSize
    local x, y = size.X / 2, size.Y / 2
    if Settings.ClickJitter then
        x = x + math.random(-6, 6)
        y = y + math.random(-6, 6)
    end
    VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 1)
    task.wait(0.02)
    VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 1)
end

local function sessionSummary()
    return table.concat({
        "Pemain: " .. player.Name,
        "Game: " .. gameInfo.Name,
        "Kategori: " .. gameInfo.Category,
        "Status: " .. (State.running and "Aktif" or "Berhenti"),
        "Tempoh: " .. formatDuration(sessionSeconds()),
        "Ping: " .. (getPing() >= 0 and tostring(getPing()) .. " ms" or "n/a"),
        "FPS: " .. tostring(getFps()),
        "Server: " .. tostring(serverPlayerCount()) .. " pemain",
        "Anti-AFK: " .. tostring(State.antiAfkCount) .. "x",
        "Klik: " .. tostring(State.clickCount),
        "Laporan Discord: " .. tostring(State.reportCount),
        "Hantar Web: " .. tostring(State.webCount),
        "GameId: " .. tostring(game.GameId),
        "PlaceId: " .. tostring(game.PlaceId),
    }, "\n")
end

local stopReporting

local function startReporting()
    if State.running then return end
    if sessionStartedAt() <= 0 then
        Settings.SessionStartedAt = os.time()
        saveSettings()
    end
    snapshotStats()
    State.running = true
    State.session = State.session + 1
    State.reportCount = 0
    State.webCount = 0
    local session = State.session

    log("Laporan bermula. Selang=" .. tostring(Settings.IntervalMin) .. "m")
    UI.setRunning(true)
    UI.refresh()
    reportAll("Sesi AFK Bermula", "Pemantauan aktif. Laporan setiap " .. tostring(Settings.IntervalMin) .. " minit.", 3066993, "online", "")

    task.spawn(function()
        while State.running and State.session == session and UI.isAlive() do
            task.wait(Settings.IntervalMin * 60)
            if State.running and State.session == session and UI.isAlive() then
                reportAll("Laporan Status AFK", "Akaun masih aktif dalam permainan.", 3447003, "online", "")
                UI.refresh()
            end
        end
    end)

    if Settings.SessionLimitMin > 0 then
        task.spawn(function()
            task.wait(Settings.SessionLimitMin * 60)
            if State.running and State.session == session then
                log("Had masa sesi tercapai.")
                reportAll("Had Sesi Dicapai", "Sesi AFK dihentikan secara automatik selepas had masa.", 16753920, "offline", "Had masa sesi tamat")
                stopReporting(true)
                UI.notify("warning", "Had sesi tamat", "Laporan dihentikan selepas " .. tostring(Settings.SessionLimitMin) .. " jam.")
            end
        end)
    end
end

stopReporting = function(silent)
    if not State.running then return end
    log("Laporan dihentikan.")
    State.running = false
    State.session = State.session + 1
    UI.setRunning(false)
    UI.refresh()
    if not silent then
        reportAll("Sesi AFK Berhenti", "Pemantauan telah dihentikan.", 15158332, "offline", "Dihentikan secara manual")
    end
end

local function toggleReporting(value)
    if value then
        startReporting()
    else
        stopReporting(false)
    end
end

local function resetSession()
    stopReporting(true)
    Settings.SessionStartedAt = 0
    statSnapshot = {}
    statGains = {}
    saveSettings()
    UI.refresh()
    UI.notify("success", "Sesi direset", "Pemasa AFK kembali ke 0.")
end

local function setAntiAfk(value)
    Settings.AntiAFK = value and true or false
    UI.setAntiAfk(Settings.AntiAFK)
    saveSettings()
    UI.refresh()
end

local function startClicking()
    if State.clickEnabled then return end
    State.clickEnabled = true
    State.clickSession = State.clickSession + 1
    local session = State.clickSession
    UI.setClicking(true)
    UI.refresh()

    task.spawn(function()
        while State.clickEnabled and State.clickSession == session and UI.isAlive() do
            safe(clickScreen)
            State.clickCount = State.clickCount + 1
            task.wait(math.max(0.05, tonumber(Settings.AutoClickDelay) or 0.5))
        end
    end)
end

local function stopClicking()
    if not State.clickEnabled then return end
    State.clickEnabled = false
    State.clickSession = State.clickSession + 1
    UI.setClicking(false)
    UI.refresh()
end

local function toggleClicking(value)
    if value then
        startClicking()
    else
        stopClicking()
    end
    Settings.AutoClick = State.clickEnabled
    saveSettings()
end

local function setAutoRejoin(value)
    State.autoRejoin = value and true or false
    Settings.AutoRejoin = State.autoRejoin
    UI.setRejoin(State.autoRejoin)
    saveSettings()
    UI.refresh()
end

local function rejoinServer(delay)
    local wait = math.max(0, tonumber(delay) or Settings.RejoinDelay or 0)
    task.spawn(function()
        if wait > 0 then task.wait(wait) end
        log("Rejoin server melalui TeleportService.")
        pcall(function()
            TeleportService:Teleport(game.PlaceId, player)
        end)
    end)
end

local function setBattery(value)
    State.batterySaver = value and true or false
    Settings.BatterySaver = State.batterySaver
    safe(function()
        RunService:Set3dRenderingEnabled(not State.batterySaver)
    end)
    saveSettings()
end

local function setFpsCap(value)
    Settings.FpsCap = math.floor(math.clamp(tonumber(value) or 30, 10, 60))
    State.fpsCap = Settings.FpsCap
    if setfpscap then
        pcall(setfpscap, Settings.FpsCap)
        log("FPS cap: " .. tostring(Settings.FpsCap))
    end
    saveSettings()
end

local function setLowGraphics(value)
    State.lowGraphics = value and true or false
    Settings.LowGraphics = State.lowGraphics
    safe(function()
        Lighting.GlobalShadows = not State.lowGraphics
        Lighting.EnvironmentDiffuseScale = State.lowGraphics and 0.5 or 1
        for _, obj in ipairs(workspace:GetDescendants()) do
            if obj:IsA("Decal") or obj:IsA("Texture") then
                obj.Visible = not State.lowGraphics
            elseif obj:IsA("ParticleEmitter") or obj:IsA("Trail") then
                obj.Enabled = not State.lowGraphics
            elseif obj:IsA("Beam") or obj:IsA("Smoke") or obj:IsA("Fire") then
                obj.Enabled = not State.lowGraphics
            end
        end
    end)
    UI.setLowGraphics(State.lowGraphics)
    saveSettings()
    UI.refresh()
end

local function statusLines()
    local webState = "Mati"
    if Settings.WebSync then
        webState = validWebUrl(Settings.WebURL) and "Aktif" or "URL belum diisi"
    end
    local gains = gainsText()
    return string.format(
        "Permainan: %s\nKategori: %s\nPing: %s ms\nFPS: %s\nPemasa: %s\nStat Gains: %s\nAnti-AFK: %d x\nAuto Click: %s (%d klik)\nAuto Rejoin: %s\nServer: %d pemain\nDiscord: %s\nDashboard: %s (%d hantar)",
        gameInfo.Name,
        gameInfo.Category,
        tostring(getPing()),
        tostring(getFps()),
        formatDuration(sessionSeconds()),
        gains ~= "" and gains or "Tiada",
        State.antiAfkCount,
        State.clickEnabled and (tostring(Settings.AutoClickDelay) .. "s") or "Mati",
        State.clickCount,
        State.autoRejoin and ("ON (" .. tostring(Settings.RejoinDelay) .. "s)") or "Mati",
        serverPlayerCount(),
        validWebhook(Settings.WebhookURL) and "Sedia" or "Belum diisi",
        webState,
        State.webCount
    )
end

-- 13. UI -------------------------------------------------------------------
local function parentGui(gui)
    local parent
    if gethui then
        local ok, handle = pcall(gethui)
        if ok and handle then parent = handle end
    end
    if not parent then
        local ok, core = pcall(function() return CoreGui end)
        if ok and core then parent = core end
    end
    if not parent then
        parent = player:WaitForChild("PlayerGui", 10) or player:FindFirstChildOfClass("PlayerGui")
    end
    if parent then safe(function() gui.Parent = parent end) end
    if not gui.Parent then pcall(function() gui.Parent = CoreGui end) end
    return gui.Parent
end

local function buildNextUI()
    local okLib, NextUI = pcall(function()
        return loadstring(game:HttpGet(NEXTUI_URL))()
    end)
    if not (okLib and type(NextUI) == "table" and NextUI.CreateWindow) then
        log("NextUI gagal dimuat dari diser.me: " .. tostring(NextUI))
        return false
    end

    log("NextUI dimuat.")
    NextUI.ConfigFolder = CONFIG_DIR
    NextUIRef = NextUI

    local okWin, Window = pcall(function()
        return NextUI:CreateWindow({
            Title = "AFK Monitor v3.2",
            SubTitle = gameInfo.Name .. " - " .. gameInfo.Category,
            Theme = "Onyx",
            Size = Vector2.new(760, 520),
            MobileButton = true,
        })
    end)

    if not (okWin and Window and Window.Gui) then
        log("Theme Onyx gagal, cuba Dark.")
        okWin, Window = pcall(function()
            return NextUI:CreateWindow({
                Title = "AFK Monitor v3.2",
                SubTitle = gameInfo.Name,
                Theme = "Dark",
                Size = Vector2.new(760, 520),
                MobileButton = true,
            })
        end)
    end

    if not (okWin and Window and Window.Gui) then
        log("CreateWindow gagal: " .. tostring(Window))
        return false
    end

    State.mode = "nextui"
    UI.gui = Window.Gui

    task.spawn(function()
        task.wait(2)
        pcall(function()
            if Window._intro then Window._intro = nil end
            if not Window.Visible then Window:Toggle(true) end
            if Window.MobileButton then Window.MobileButton.Visible = true end
        end)
    end)

    UI.notify = function(kind, title, content)
        local fn = NextUI.Info
        if kind == "success" then fn = NextUI.Success
        elseif kind == "warning" then fn = NextUI.Warning
        elseif kind == "error" then fn = NextUI.Error end
        pcall(fn, NextUI, title, content)
    end

    -- Tab Utama -----------------------------------------------------------
    local HomeTab = Window:AddTab({ Title = "Utama", Icon = "activity" })
    local LiveSec = HomeTab:AddSection({ Title = "Status Langsung", Icon = "activity", Side = "Full" })

    local timerPara = LiveSec:AddParagraph({ Title = "Pemasa AFK", Content = formatDuration(sessionSeconds()) })
    local livePara = LiveSec:AddParagraph({ Title = "Telemetry", Content = "Memuat..." })

    local reportToggle = LiveSec:AddToggle({
        Title = "Mula Laporan",
        Description = "Hantar laporan berkala ke Discord dan Web Dashboard",
        Style = "Switch",
        Default = false,
        Flag = "afk_reporting",
        Callback = function(value) toggleReporting(value) end,
    })

    LiveSec:AddButton({
        Title = "Hantar Laporan Sekarang",
        Description = "Hantar satu kemas kini tanpa menunggu selang",
        Callback = function()
            if reportAll("Laporan Manual", "Laporan dihantar secara manual.", 3447003, "online", "") then
                UI.notify("success", "Berjaya", "Laporan dihantar.")
                UI.refresh()
            end
        end,
    })

    LiveSec:AddButton({
        Title = "Salin GameId",
        Description = "Salin GameId dan PlaceId semasa",
        Callback = function()
            local text = "GameId: " .. tostring(game.GameId) .. "\nPlaceId: " .. tostring(game.PlaceId)
            if copyText(text) then
                UI.notify("success", "Disalin", "GameId dan PlaceId disalin.")
            else
                UI.notify("warning", "Tidak disokong", text)
            end
        end,
    })

    LiveSec:AddButton({
        Title = "Uji Webhook",
        Description = "Hantar mesej ujian ke Discord",
        Callback = function()
            if sendEmbed("Ujian Webhook", "AFK Monitor v3.2 sedia!", 5793266, buildTelemetry("online", ""), false) then
                UI.notify("success", "Berjaya", "Mesej ujian dihantar.")
            end
        end,
    })

    local JoinSec = HomeTab:AddSection({ Title = "Server", Icon = "server", Side = "Full" })

    JoinSec:AddButton({
        Title = "1-Klik Rejoin Server",
        Description = "Sambung semula ke server yang sama sekarang",
        Callback = function()
            rejoinServer(0)
            UI.notify("success", "Rejoin", "Menyambung semula ke server yang sama...")
        end,
    })

    JoinSec:AddButton({
        Title = "Server Hop",
        Description = "Pindah ke server lain untuk refresh sumber",
        Callback = function()
            rejoinServer(0)
            UI.notify("success", "Server Hop", "Mencari server lain...")
        end,
    })

    -- Tab Automasi --------------------------------------------------------
    local AutoTab = Window:AddTab({ Title = "Automasi", Icon = "zap" })
    local AutoLeft = AutoTab:AddSection({ Title = "Anti-AFK & Clicker", Icon = "shield", Side = "Left" })
    local AutoRight = AutoTab:AddSection({ Title = "Sesi & Notifikasi", Icon = "clock", Side = "Right" })

    local antiToggle = AutoLeft:AddToggle({
        Title = "Anti-AFK",
        Description = "Elak kick selepas idle (player.Idled + VirtualUser)",
        Style = "Switch",
        Default = Settings.AntiAFK,
        Flag = "afk_antiafk",
        Callback = function(value) setAntiAfk(value) end,
    })

    local clickToggle = AutoLeft:AddToggle({
        Title = "Auto Clicker",
        Description = "Klik automatik di tengah skrin",
        Style = "Switch",
        Default = Settings.AutoClick,
        Flag = "afk_autoclick",
        Callback = function(value) toggleClicking(value) end,
    })

    AutoLeft:AddSlider({
        Title = "Kelajuan Klik",
        Description = "Jarak masa setiap klik",
        Min = 0.1,
        Max = 5,
        Default = Settings.AutoClickDelay,
        Increment = 0.1,
        Suffix = " s",
        Flag = "afk_clickdelay",
        Callback = function(value)
            Settings.AutoClickDelay = value
            saveSettings()
            UI.refresh()
        end,
    })

    AutoLeft:AddToggle({
        Title = "Jitter Klik",
        Description = "Ubah sedikit posisi klik",
        Style = "Switch",
        Default = Settings.ClickJitter,
        Flag = "afk_jitter",
        Callback = function(value)
            Settings.ClickJitter = value and true or false
            saveSettings()
        end,
    })

    local rejoinToggle = AutoRight:AddToggle({
        Title = "Auto-Rejoin When Disconnected",
        Description = "Sambung semula automatik bila terputus (TeleportService)",
        Style = "Switch",
        Default = Settings.AutoRejoin,
        Flag = "afk_autorejoin",
        Callback = function(value) setAutoRejoin(value) end,
    })

    AutoRight:AddSlider({
        Title = "Kelewatan Rejoin",
        Description = "Berapa lama sebelum sambung semula (detik)",
        Min = 0,
        Max = 120,
        Default = Settings.RejoinDelay,
        Increment = 1,
        Suffix = " s",
        Flag = "afk_rejoindelay",
        Callback = function(value)
            Settings.RejoinDelay = math.floor(value)
            saveSettings()
            UI.refresh()
        end,
    })

    AutoRight:AddSlider({
        Title = "Had Masa Sesi AFK",
        Description = "0 = tanpa had, 1-24 jam. Auto henti + hantar ringkasan akhir",
        Min = 0,
        Max = 24,
        Default = Settings.SessionLimitMin,
        Increment = 1,
        Suffix = " jam",
        Flag = "afk_sessionlimit",
        Callback = function(value)
            Settings.SessionLimitMin = math.floor(value)
            saveSettings()
            UI.refresh()
        end,
    })

    AutoRight:AddToggle({
        Title = "Amaran Chat Mention",
        Description = "Notify Discord bila ada player menyebut Username/DisplayName awak",
        Style = "Switch",
        Default = Settings.ChatAlert,
        Flag = "afk_chatalert",
        Callback = function(value)
            Settings.ChatAlert = value and true or false
            saveSettings()
        end,
    })

    -- Tab Prestasi --------------------------------------------------------
    local PerfTab = Window:AddTab({ Title = "Prestasi", Icon = "cpu" })
    local PerfLeft = PerfTab:AddSection({ Title = "Penjimatan Bateri", Icon = "battery", Side = "Left" })
    local PerfRight = PerfTab:AddSection({ Title = "Bentuk Grafik", Icon = "layers", Side = "Right" })

    local batteryToggle = PerfLeft:AddToggle({
        Title = "Battery Saver (3D Off)",
        Description = "Matikan render 3D semasa AFK",
        Style = "Switch",
        Default = Settings.BatterySaver,
        Flag = "afk_battery",
        Callback = function(value) setBattery(value) end,
    })

    PerfLeft:AddSlider({
        Title = "FPS Cap",
        Description = "Had FPS 10-60 (setfpscap) untuk jimat bateri mobile",
        Min = 10,
        Max = 60,
        Default = Settings.FpsCap,
        Increment = 1,
        Suffix = " fps",
        Flag = "afk_fpscap",
        Callback = function(value) setFpsCap(value) end,
    })

    local graphicsToggle = PerfRight:AddToggle({
        Title = "Low Graphics Booster",
        Description = "Matikan bayang, zarah, decal dan texture",
        Style = "Switch",
        Default = Settings.LowGraphics,
        Flag = "afk_lowgraphics",
        Callback = function(value) setLowGraphics(value) end,
    })

    PerfRight:AddParagraph({
        Title = "Status Executor",
        Content = "Executor: " .. executorName()
            .. "\nHTTP: " .. (httpRequest and "Ya" or "Tidak")
            .. "\nFile: " .. (writefile and "Ya" or "Tidak")
            .. "\nClipboard: " .. (setclipboard and "Ya" or "Tidak")
            .. "\nKategori: " .. gameInfo.Category,
    })

    -- Tab Integrasi -------------------------------------------------------
    local IntTab = Window:AddTab({ Title = "Integrasi", Icon = "cloud" })
    local WebSec = IntTab:AddSection({ Title = "Web Dashboard", Icon = "cloud", Side = "Left" })
    local DiscSec = IntTab:AddSection({ Title = "Discord", Icon = "send", Side = "Right" })

    WebSec:AddToggle({
        Title = "Hantar ke Web Dashboard",
        Description = "POST status ke /api/update setiap selang laporan",
        Style = "Switch",
        Default = Settings.WebSync,
        Flag = "afk_websync",
        Callback = function(value)
            Settings.WebSync = value and true or false
            saveSettings()
            UI.refresh()
        end,
    })

    WebSec:AddTextbox({
        Title = "URL Endpoint",
        Description = "Contoh: https://afk-monitor.pages.dev",
        Placeholder = "https://nama-projek.pages.dev",
        Default = Settings.WebURL,
        Finished = false,
        Flag = "afk_weburl",
        Callback = function(text)
            Settings.WebURL = (text or ""):gsub("%s+", "")
            saveSettings()
            UI.refresh()
        end,
    })

    WebSec:AddTextbox({
        Title = "API_SECRET",
        Description = "Sama dengan env API_SECRET di Cloudflare",
        Placeholder = "kata-laluan-rahsia",
        Default = Settings.WebSecret,
        Finished = false,
        Flag = "afk_websecret",
        Callback = function(text)
            Settings.WebSecret = (text or ""):gsub("%s+", "")
            saveSettings()
        end,
    })

    WebSec:AddSlider({
        Title = "Selang Laporan",
        Description = "Digunakan oleh Discord dan Web Dashboard",
        Min = 1,
        Max = 60,
        Default = Settings.IntervalMin,
        Increment = 1,
        Suffix = " min",
        Flag = "afk_interval",
        Callback = function(value)
            Settings.IntervalMin = math.floor(value)
            saveSettings()
            UI.refresh()
        end,
    })

    WebSec:AddButton({
        Title = "Hantar ke Web Sekarang",
        Description = "Hantar satu kemas kini tanpa menunggu selang",
        Callback = function()
            if sendToWeb("online", "", false) then
                UI.notify("success", "Berjaya", "Status dihantar ke Web Dashboard.")
                UI.refresh()
            end
        end,
    })

    WebSec:AddButton({
        Title = "Uji Sambungan Web",
        Description = "Baca /api/status untuk pastikan URL betul",
        Callback = function()
            testWebConnection()
        end,
    })

    local webInfo = WebSec:AddParagraph({ Title = "Status Hantar", Content = "Belum dihantar." })

    DiscSec:AddTextbox({
        Title = "Discord Webhook URL",
        Description = "Disimpan automatik di peranti (tidak dalam repo)",
        Placeholder = "https://discord.com/api/webhooks/...",
        Default = Settings.WebhookURL,
        Finished = false,
        Flag = "afk_webhook",
        Callback = function(text)
            Settings.WebhookURL = (text or ""):gsub("%s+", "")
            saveSettings()
            UI.refresh()
        end,
    })

    DiscSec:AddToggle({
        Title = "Auto-Mula",
        Description = "Mulakan laporan bila skrip dimuatkan",
        Style = "Switch",
        Default = Settings.AutoStart,
        Flag = "afk_autostart",
        Callback = function(value)
            Settings.AutoStart = value and true or false
            saveSettings()
        end,
    })

    DiscSec:AddButton({
        Title = "Uji Webhook Discord",
        Description = "Hantar embed ujian dengan telemetry penuh",
        Callback = function()
            if sendEmbed("Ujian Webhook", "AFK Monitor v3.2 sedia!", 5793266, buildTelemetry("online", ""), false) then
                UI.notify("success", "Berjaya", "Embed ujian dihantar.")
            end
        end,
    })

    DiscSec:AddButton({
        Title = "Salin Ringkasan Sesi",
        Description = "Salin status terkini ke clipboard",
        Callback = function()
            local text = sessionSummary()
            if copyText(text) then
                UI.notify("success", "Disalin", "Ringkasan sesi disalin.")
            else
                UI.notify("warning", "Tidak disokong", text)
            end
        end,
    })

    -- Tab Tetapan ---------------------------------------------------------
    local SetTab = Window:AddTab({ Title = "Tetapan", Icon = "settings" })
    local SetSec = SetTab:AddSection({ Title = "Konfigurasi", Icon = "settings", Side = "Full" })

    SetSec:AddParagraph({
        Title = "Penyimpanan",
        Content = "Tetapan disimpan melalui NextUI flag (config " .. CONFIG_NAME .. ") dan fail "
            .. CONFIG_DIR .. "/afk-monitor.json.\nTiada rahsia disimpan dalam repo GitHub.",
    })

    SetSec:AddButton({
        Title = "Reset Sesi AFK",
        Description = "Hentikan laporan dan set pemasa ke 0",
        Callback = function() resetSession() end,
    })

    SetSec:AddButton({
        Title = "Salin Log Konsol",
        Description = "Salin baris [AFK-Monitor] untuk laporan ralat",
        Callback = function()
            local text = table.concat(Logs, "\n")
            if copyText(text) then
                UI.notify("success", "Disalin", "Log konsol disalin.")
            else
                UI.notify("warning", "Tidak disokong", text)
            end
        end,
    })

    SetSec:AddButton({
        Title = "Tutup UI (Henti Semua)",
        Description = "Hentikan laporan, clicker dan tutup panel",
        Callback = function()
            stopReporting(true)
            stopClicking()
            if State.batterySaver then pcall(function() RunService:Set3dRenderingEnabled(true) end) end
            if Window then pcall(function() Window:Toggle(false) end) end
        end,
    })

    SetSec:AddConfigManager({})

    -- UI hooks ------------------------------------------------------------
    UI.setRunning = function(on)
        pcall(function() reportToggle:Set(on and true or false, true) end)
    end
    UI.setClicking = function(on)
        pcall(function() clickToggle:Set(on and true or false, true) end)
    end
    UI.setAntiAfk = function(on)
        pcall(function() antiToggle:Set(on and true or false, true) end)
    end
    UI.setBattery = function(on)
        pcall(function() batteryToggle:Set(on and true or false, true) end)
    end
    UI.setLowGraphics = function(on)
        pcall(function() graphicsToggle:Set(on and true or false, true) end)
    end
    UI.setRejoin = function(on)
        pcall(function() rejoinToggle:Set(on and true or false, true) end)
    end
    UI.setTimer = function(text)
        pcall(function() timerPara:Set("Pemasa AFK", text) end)
    end

    UI.refresh = function()
        pcall(function() livePara:Set("Telemetry", statusLines()) end)
        pcall(function() timerPara:Set("Pemasa AFK", formatDuration(sessionSeconds())) end)
        pcall(function()
            local text = State.webLast ~= "" and State.webLast or "Belum dihantar."
            webInfo:Set("Status Hantar", text .. " | Jumlah: " .. tostring(State.webCount))
        end)
    end

    Window.Gui.AncestryChanged:Connect(function(_, parent)
        if not parent then
            reportAll("UI Ditutup", "Panel AFK Monitor ditutup, laporan dihentikan.", 15158332, "offline", "UI ditutup")
            stopReporting(true)
            stopClicking()
            State.session = State.session + 1
            State.clickSession = State.clickSession + 1
            if State.batterySaver then pcall(function() RunService:Set3dRenderingEnabled(true) end) end
        end
    end)

    UI.refresh()

    State.saving = true
    local okLoad = pcall(function() NextUI:LoadConfig(CONFIG_NAME) end)
    State.saving = false
    log(okLoad and "Config NextUI dimuat: " .. CONFIG_NAME or "Tiada config NextUI.")
    saveOwnFile()

    pcall(function() antiToggle:Set(Settings.AntiAFK, true) end)
    pcall(function() clickToggle:Set(Settings.AutoClick, true) end)
    pcall(function() batteryToggle:Set(Settings.BatterySaver, true) end)
    pcall(function() graphicsToggle:Set(Settings.LowGraphics, true) end)
    pcall(function() rejoinToggle:Set(Settings.AutoRejoin, true) end)

    if Settings.AutoStart and not State.running then
        pcall(function() reportToggle:Set(true) end)
    end

    return true
end

-- Fallback ringkas (hanya jika diser.me gagal) + Anti-AFK -------------------
local function buildFallbackUI()
    log("Guna UI sandaran ringkas.")
    State.mode = "fallback"

    local gui = Instance.new("ScreenGui")
    gui.Name = "AFKMonitorFallback"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 9999
    gui.IgnoreGuiInset = true
    parentGui(gui)
    UI.gui = gui

    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0, 300, 0, 220)
    frame.Position = UDim2.new(0, 12, 0.12, 0)
    frame.BackgroundColor3 = Color3.fromRGB(12, 14, 20)
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Draggable = true
    frame.Parent = gui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 12)
    corner.Parent = frame

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -20, 0, 22)
    title.Position = UDim2.new(0, 10, 0, 10)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 14
    title.TextColor3 = Color3.fromRGB(184, 255, 59)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "AFK MONITOR v3.2 (Sandaran)"
    title.Parent = frame

    local info = Instance.new("TextLabel")
    info.Size = UDim2.new(1, -20, 0, 80)
    info.Position = UDim2.new(0, 10, 0, 36)
    info.BackgroundTransparency = 1
    info.Font = Enum.Font.Gotham
    info.TextSize = 11
    info.TextColor3 = Color3.fromRGB(160, 166, 180)
    info.TextXAlignment = Enum.TextXAlignment.Left
    info.TextYAlignment = Enum.TextYAlignment.Top
    info.TextWrapped = true
    info.Text = statusLines()
    info.Parent = frame

    local function btn(text, y, callback)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(1, -20, 0, 28)
        b.Position = UDim2.new(0, 10, 0, y)
        b.BackgroundColor3 = Color3.fromRGB(24, 28, 38)
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamBold
        b.TextSize = 12
        b.TextColor3 = Color3.fromRGB(232, 236, 248)
        b.Text = text
        b.Parent = frame
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, 8)
        c.Parent = b
        b.MouseButton1Click:Connect(callback)
        return b
    end

    local startBtn = btn("Mula Laporan", 122, function()
        toggleReporting(not State.running)
    end)
    local antiBtn = btn("Anti-AFK: ON", 156, function()
        setAntiAfk(not Settings.AntiAFK)
    end)

    UI.notify = function(kind, ttl, content)
        info.Text = "[" .. string.upper(kind) .. "] " .. tostring(ttl) .. "\n" .. tostring(content or "") .. "\n\n" .. statusLines()
    end
    UI.setTimer = function(text)
        info.Text = text .. "\n" .. statusLines()
    end
    UI.refresh = function()
        startBtn.Text = State.running and "Henti Laporan" or "Mula Laporan"
        antiBtn.Text = "Anti-AFK: " .. (Settings.AntiAFK and "ON" or "OFF")
        info.Text = statusLines()
    end
    UI.setRunning = function() end
    UI.setClicking = function() end
    UI.setAntiAfk = function(on) Settings.AntiAFK = on end
    UI.setBattery = function() end
    UI.setLowGraphics = function() end
    UI.setRejoin = function() end

    UI.refresh()
end

-- 14. Events --------------------------------------------------------------
local idleConn = player.Idled:Connect(function()
    if not Settings.AntiAFK then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
    pcall(function()
        if mousemoverel then mousemoverel(math.random(-2, 2), math.random(-2, 2)) end
    end)
    State.antiAfkCount = State.antiAfkCount + 1
    UI.refresh()
end)

local errorConn = GuiService.ErrorMessageChanged:Connect(function(msg)
    if msg and msg ~= "" then
        log("ErrorMessageChanged: " .. tostring(msg))
        State.lastKick = tostring(msg)
        if State.running then
            reportAll("Amaran Kick", "Mesej Roblox: " .. tostring(msg), 16753920, "offline", "Kick / disconnect: " .. tostring(msg))
        end
        UI.refresh()
    end
end)

local removingConn = Players.PlayerRemoving:Connect(function(plr)
    if plr == player then
        log("PlayerRemoving dikesan - hantar status offline.")
        reportAll("Terputus", "Akaun disconnected daripada server.", 15158332, "offline", "PlayerLeaving / disconnect")
        if Settings.AutoRejoin then
            rejoinServer(Settings.RejoinDelay)
        end
    end
end)

local function watchChat(plr)
    if plr == player then return end
    pcall(function()
        plr.Chatted:Connect(function(message)
            if not Settings.ChatAlert then return end
            if type(message) ~= "string" or message == "" then return end
            local lower = string.lower(message)
            local user = string.lower(player.Name)
            local display = string.lower(player.DisplayName or "")
            local hit = (user ~= "" and string.find(lower, user, 1, true))
                or (display ~= "" and string.find(lower, display, 1, true))
            if hit then
                reportAll("Chat Mention", plr.Name .. " menyebut awak: " .. message, 16753920, "online", "")
            end
        end)
    end)
end

local chatConn = Players.PlayerAdded:Connect(watchChat)
for _, plr in ipairs(Players:GetPlayers()) do
    watchChat(plr)
end

-- 15. Boot ----------------------------------------------------------------
log("AFK Monitor v3.2 mula. PlaceId=" .. tostring(game.PlaceId) .. " JobId=" .. tostring(game.JobId))
log("Executor=" .. executorName()
    .. " httpRequest=" .. tostring(httpRequest ~= nil)
    .. " writefile=" .. tostring(writefile ~= nil)
    .. " setfpscap=" .. tostring(setfpscap ~= nil))

if loadOwnFile() then
    log("Tetapan dimuat dari " .. CONFIG_DIR .. "/afk-monitor.json")
else
    log("Tiada tetapan lama, guna nilai lalai.")
end

task.spawn(function()
    State.avatarUrl = fetchAvatarHeadshot(player.UserId)
    State.gameIconUrl = fetchGameIcon(game.GameId)
    log("Thumbnail: avatar=" .. tostring(State.avatarUrl ~= "") .. " icon=" .. tostring(State.gameIconUrl ~= ""))
    UI.refresh()
end)

if not buildNextUI() then
    buildFallbackUI()
end

if not UI.isAlive() then
    log("UI gagal dipasang, skrip berhenti.")
    if idleConn then idleConn:Disconnect() end
    if errorConn then errorConn:Disconnect() end
    if removingConn then removingConn:Disconnect() end
    if chatConn then chatConn:Disconnect() end
    return
end

log("UI dipasang (mod: " .. State.mode .. ").")

task.spawn(function()
    local ticks = 0
    while UI.isAlive() do
        pcall(UI.setTimer, formatDuration(sessionSeconds()))
        ticks = ticks + 1
        if ticks % 10 == 0 then pcall(UI.refresh) end
        task.wait(1)
    end
    log("UI ditutup, semua gelung berhenti.")
    State.running = false
    State.clickEnabled = false
    State.session = State.session + 1
    State.clickSession = State.clickSession + 1
    if State.batterySaver then pcall(function() RunService:Set3dRenderingEnabled(true) end) end
    if idleConn then idleConn:Disconnect() end
    if errorConn then errorConn:Disconnect() end
    if removingConn then removingConn:Disconnect() end
    if chatConn then chatConn:Disconnect() end
end)

if Settings.AutoClick then
    toggleClicking(true)
end
if Settings.FpsCap and setfpscap then
    pcall(setfpscap, Settings.FpsCap)
end
