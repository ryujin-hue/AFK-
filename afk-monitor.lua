--[[
    AFK Monitor v5 - Delta Executor (Android / Autoexecute) / NextUI
    -------------------------------------------------------------------------
    * Live AFK session tracking (the dashboard counts up in real time)
    * Web dashboard sync (Cloudflare Pages + KV) with game-specific stats
    * Discord webhook reports
    * Anti-AFK (Idled) + auto clicker with jitter
    * Battery saver (3D rendering off)
    * Auto save / auto load (own config file + NextUI "default" config)
    * Premium fallback UI when NextUI cannot be loaded

    UI language: English
]]

-- 0. Utilities ------------------------------------------------------------
local Logs = {}

local function log(msg)
    local line = tostring(msg)
    table.insert(Logs, line)
    if #Logs > 60 then table.remove(Logs, 1) end
    warn("[AFK-Monitor] " .. line)
end

local function safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then log("Error: " .. tostring(err)) end
    return ok, err
end

local function copyToClipboard(text)
    if setclipboard then
        pcall(setclipboard, text)
        return true
    end
    return false
end

-- 0b. Services ------------------------------------------------------------
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local VirtualUser = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local CoreGui = game:GetService("CoreGui")

pcall(function()
    if not game:IsLoaded() then game.Loaded:Wait() end
end)

local player = Players.LocalPlayer or Players.PlayerAdded:Wait()
local httpRequest = (syn and syn.request) or (fluxus and fluxus.request) or http_request or request

local CONFIG_DIR = "AFKMonitor"
local CONFIG_FILE = CONFIG_DIR .. "/afk-monitor.json"
local CONFIG_NAME = "default"

-- 1. State & settings -----------------------------------------------------
local State = {
    running = false,
    session = 0,
    antiAfkCount = 0,
    clickCount = 0,
    reportCount = 0,
    webCount = 0,
    clickEnabled = false,
    clickSession = 0,
    batterySaver = false,
    lastKick = "",
    webLast = "",
    webLastAt = 0,
    saving = false,
    mode = "none", -- "nextui" | "fallback"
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
    BatterySaver = false,
    AutoStart = false,
    SessionStartedAt = 0, -- unix seconds, survives re-running the script
}

local NextUIRef = nil

local UI = {
    gui = nil,
    notify = function() end,
    refresh = function() end,
    setDuration = function() end,
    setRunning = function() end,
    setClicking = function() end,
    setAntiAfk = function() end,
    setBattery = function() end,
    isAlive = function()
        return UI.gui ~= nil and UI.gui.Parent ~= nil
    end,
}

-- 2. Helpers --------------------------------------------------------------
local function formatDuration(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    local s = seconds % 60
    return string.format("%dh %dm %ds", h, m, s)
end

local function formatClock(seconds)
    seconds = math.max(0, math.floor(seconds or 0))
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    return string.format("%dh %02dm", h, m)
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

local function pingText()
    local ping = getPing()
    return ping >= 0 and (tostring(ping) .. " ms") or "--"
end

-- 3. Game detection + game-specific stats --------------------------------
-- genre keys drive the dashboard colours and the game filter
local GAME_REGISTRY = {
    [994732206] = { key = "rpg", label = "RPG / Grinding (Blox Fruits)", stats = { "Level", "Fruits", "Mastery", "Money", "Bounty" } },
    [2753915549] = { key = "rpg", label = "RPG / Grinding (Blox Fruits)", stats = { "Level", "Fruits", "Mastery", "Money", "Bounty" } },
    [8447773236] = { key = "simulator", label = "Pet / Simulator (Pet Simulator X)", stats = { "Coins", "Gems", "Diamonds", "Pets", "Rebirths" } },
    [3317771874] = { key = "simulator", label = "Pet / Simulator (Pet Simulator 99)", stats = { "Coins", "Gems", "Pets", "Rebirths" } },
    [5750914919] = { key = "farming", label = "Fishing / Grinding (Fisch)", stats = { "Coins", "Weight", "Fish", "Level" } },
    [4777817887] = { key = "action", label = "Action / Simulator (Blade Ball)", stats = { "Wins", "Rank", "Coins", "Level" } },
    [3639739103] = { key = "action", label = "Action / PvP (Dead Roblox)", stats = { "Cash", "Kills", "Rebirths", "Level" } },
    [15379827123] = { key = "obby", label = "Obby / Parkour", stats = { "Coins", "Gems", "Level", "Wins" } },
    [126884695634066] = { key = "farming", label = "Farming / Garden", stats = { "Coins", "Carrots", "Sheep", "Level" } },
}

local function detectGenre(name)
    local t = string.lower(name or "")
    if string.find(t, "simulator", 1, true) or string.find(t, "clicker", 1, true)
        or string.find(t, "rng", 1, true) or string.find(t, "pet", 1, true) then
        return "simulator", "Simulator / Grinding"
    elseif string.find(t, "tycoon", 1, true) then
        return "tycoon", "Tycoon"
    elseif string.find(t, "tower defense", 1, true) or string.find(t, "defenders", 1, true) then
        return "tower defense", "Tower Defense"
    elseif string.find(t, "anime", 1, true) or string.find(t, "fruit", 1, true)
        or string.find(t, "rpg", 1, true) or string.find(t, "blade", 1, true) then
        return "rpg", "RPG / Grinding"
    elseif string.find(t, "fish", 1, true) or string.find(t, "farm", 1, true)
        or string.find(t, "garden", 1, true) then
        return "farming", "Farming / Fishing"
    elseif string.find(t, "obby", 1, true) or string.find(t, "parkour", 1, true) then
        return "obby", "Obby / Parkour"
    elseif string.find(t, "roleplay", 1, true) or string.find(t, "brookhaven", 1, true) then
        return "roleplay", "Roleplay / Social"
    elseif string.find(t, "battleground", 1, true) or string.find(t, "pvp", 1, true)
        or string.find(t, "dead", 1, true) then
        return "pvp", "PvP / Action"
    elseif string.find(t, "arsenal", 1, true) or string.find(t, "shooter", 1, true) then
        return "shooter", "Shooter / PvP"
    else
        return "other", "Other / Misc"
    end
end

local function detectGame()
    local name = "Unknown Game"
    local creator = "-"
    local ok, info = pcall(function()
        return MarketplaceService:GetProductInfo(game.PlaceId)
    end)
    if ok and info then
        name = info.Name or name
        if info.Creator and info.Creator.Name then creator = info.Creator.Name end
    end

    local entry = GAME_REGISTRY[game.GameId] or GAME_REGISTRY[game.PlaceId]
    local key, label
    if entry then
        key, label = entry.key, entry.label
    else
        key, label = detectGenre(name)
    end

    return {
        Name = name,
        Creator = creator,
        Key = key,
        Label = label,
        Stats = entry and entry.stats or nil,
    }
end

local gameInfo = detectGame()

-- Game-specific stats: preferred leaderstats for this game, then a generic pass.
local function collectStats()
    local extra = {}
    local leaderstats = player:FindFirstChild("leaderstats")

    local function push(name, value)
        if #extra >= 8 then return end
        if extra[name] ~= nil then return end
        local text = tostring(value)
        if text == "" or text == "nil" then return end
        extra[name] = text
    end

    if leaderstats then
        local preferred = gameInfo.Stats
        if preferred then
            for _, wanted in ipairs(preferred) do
                local item = leaderstats:FindFirstChild(wanted)
                if item and item:IsA("ValueBase") then
                    push(wanted, item.Value)
                end
            end
        end
        for _, item in ipairs(leaderstats:GetChildren()) do
            if item:IsA("ValueBase") then
                push(item.Name, item.Value)
            end
            if #extra >= 6 then break end
        end
    end

    -- A few games keep numbers in plain folders instead of leaderstats.
    if #extra < 3 then
        for _, folderName in ipairs({ "Data", "Stats", "DataStore" }) do
            local folder = player:FindFirstChild(folderName)
            if folder and folder:IsA("Folder") then
                for _, item in ipairs(folder:GetChildren()) do
                    if item:IsA("ValueBase") then push(item.Name, item.Value) end
                    if #extra >= 6 then break end
                end
            end
        end
    end

    return extra
end

local function statsText()
    local extra = collectStats()
    local parts = {}
    for name, value in pairs(extra) do
        table.insert(parts, name .. ": " .. value)
        if #parts >= 4 then break end
    end
    if #parts == 0 then return "" end
    return table.concat(parts, " | ")
end

-- 4. Settings persistence --------------------------------------------------
local function saveOwnFile()
    if not writefile then return false end
    local ok = pcall(function()
        if makefolder and isfolder and not isfolder(CONFIG_DIR) then makefolder(CONFIG_DIR) end
        writefile(CONFIG_FILE, HttpService:JSONEncode(Settings))
    end)
    return ok
end

local function loadOwnFile()
    if not (readfile and isfile) then return false end
    if not isfile(CONFIG_FILE) then return false end
    local ok, data = pcall(function()
        return HttpService:JSONDecode(readfile(CONFIG_FILE))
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

-- 5. Discord --------------------------------------------------------------
local function validWebhook(url)
    if type(url) ~= "string" or url == "" then return false end
    if not string.find(url, "discord.com/api/webhooks", 1, true)
        and not string.find(url, "discordapp.com/api/webhooks", 1, true) then
        return false
    end
    return true
end

local function sendEmbed(title, description, color, silent)
    if not validWebhook(Settings.WebhookURL) then
        log("Embed skipped: webhook is not valid.")
        if not silent then
            UI.notify("warning", "Invalid webhook", "Paste a Discord webhook URL in Settings.")
        end
        return false
    end
    if not httpRequest then
        log("Embed skipped: no httpRequest in this executor.")
        if not silent then UI.notify("error", "Not supported", "This executor cannot make HTTP requests.") end
        return false
    end

    local duration = sessionSeconds()
    local fields = {
        { name = "Player", value = player.Name, inline = true },
        { name = "Game", value = gameInfo.Name, inline = true },
        { name = "Genre", value = gameInfo.Label, inline = true },
        { name = "AFK for", value = formatDuration(duration), inline = true },
        { name = "Anti-AFK", value = tostring(State.antiAfkCount) .. "x", inline = true },
        {
            name = "Auto click",
            value = State.clickEnabled
                and (tostring(Settings.AutoClickDelay) .. "s | " .. tostring(State.clickCount) .. " clicks")
                or "Off",
            inline = true,
        },
        { name = "Ping", value = pingText(), inline = true },
        { name = "Reports", value = "#" .. tostring(State.reportCount), inline = true },
    }

    local stats = statsText()
    if stats ~= "" then
        table.insert(fields, { name = "Stats", value = stats, inline = false })
    end
    if gameInfo.Creator ~= "-" then
        table.insert(fields, { name = "Creator", value = gameInfo.Creator, inline = false })
    end
    if State.lastKick ~= "" then
        table.insert(fields, { name = "Last warning", value = State.lastKick, inline = false })
    end

    local data = {
        embeds = {
            {
                title = title,
                description = description,
                color = color,
                fields = fields,
                footer = { text = "PlaceId: " .. tostring(game.PlaceId) .. " | Server: " .. tostring(game.JobId) },
                timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
            },
        },
    }

    local body = HttpService:JSONEncode(data)

    for attempt = 1, 2 do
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
            log("Embed sent (#" .. State.reportCount .. "): " .. title)
            return true
        end
        log("Embed attempt " .. attempt .. " failed.")
        task.wait(1.5)
    end

    if not silent then
        UI.notify("error", "Discord failed", "The webhook did not answer. Check the URL and your connection.")
    end
    return false
end

-- 6. Web dashboard --------------------------------------------------------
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

local function sendToWeb(silent)
    if not Settings.WebSync then
        if not silent then UI.notify("warning", "Web sync is off", "Enable 'Send to Web Dashboard' first.") end
        return false
    end
    if not validWebUrl(Settings.WebURL) then
        log("Web skipped: invalid URL.")
        if not silent then UI.notify("warning", "Invalid URL", "Enter the dashboard URL (https://...).") end
        return false
    end
    if Settings.WebSecret == "" then
        log("Web skipped: empty API secret.")
        if not silent then UI.notify("warning", "Missing API secret", "Paste the same API_SECRET as the server.") end
        return false
    end
    if not httpRequest then
        if not silent then UI.notify("error", "Not supported", "This executor cannot make HTTP requests.") end
        return false
    end

    local base = webBase()
    if not base then return false end

    local ping = getPing()
    local started = sessionStartedAt()

    local data = {
        player = player.Name,
        userId = player.UserId,
        game = gameInfo.Name,
        gameType = gameInfo.Key,
        type = gameInfo.Label,
        duration = formatDuration(sessionSeconds()),
        startedAt = started,
        ping = ping,
        pingMs = ping,
        antiAfk = State.antiAfkCount,
        autoClick = State.clickEnabled,
        stats = statsText(),
        extra = collectStats(),
        placeId = game.PlaceId,
        gameId = game.GameId,
    }

    local encoded, body = pcall(function()
        return HttpService:JSONEncode(data)
    end)
    if not encoded then
        log("Web failed: JSONEncode error: " .. tostring(body))
        return false
    end

    for attempt = 1, 2 do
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
            log("Web sent (#" .. State.webCount .. "): " .. player.Name)
            return true
        end

        local reason = ok and ("HTTP " .. tostring(code or "?")) or tostring(res)
        log("Web attempt " .. attempt .. " failed: " .. reason)
        State.webLast = "Failed: " .. reason
        if code == 401 then break end
        task.wait(1.5)
    end

    if not silent then
        UI.notify("error", "Dashboard rejected it", "Check the URL and API_SECRET, then try again.")
    end
    return false
end

local function testWebConnection()
    local base = webBase()
    if not base then
        UI.notify("warning", "URL is empty", "Enter the dashboard URL first.")
        return
    end
    if not httpRequest then
        UI.notify("error", "Not supported", "This executor cannot make HTTP requests.")
        return
    end

    local ok, res = pcall(function()
        return httpRequest({ Url = base .. "/api/status", Method = "GET", Headers = { accept = "application/json" } })
    end)

    if not ok or type(res) ~= "table" then
        log("Web test failed: " .. tostring(res))
        UI.notify("error", "Failed", "No answer from the server.")
        return
    end

    local code = tonumber(res.StatusCode) or tonumber(res.status)
    if code and (code < 200 or code >= 300) then
        log("Web test HTTP " .. tostring(code))
        UI.notify("error", "Failed", "The server answered HTTP " .. tostring(code) .. ".")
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

    log("Web test ok. Players=" .. count)
    UI.notify("success", "Connected", "Server is live. Players on the board: " .. count .. ".")
end

local function reportAll(title, description, color, silent)
    local discord = false
    local web = false
    if validWebhook(Settings.WebhookURL) then
        discord = sendEmbed(title, description, color, true)
    end
    if Settings.WebSync then
        web = sendToWeb(true)
    end
    if not discord and not web and not silent then
        UI.notify("warning", "No channel configured", "Add a Discord webhook or enable the web dashboard.")
    end
    return discord or web
end

-- 7. Actions --------------------------------------------------------------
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
        "Player: " .. player.Name,
        "Game: " .. gameInfo.Name,
        "Creator: " .. gameInfo.Creator,
        "Genre: " .. gameInfo.Label,
        "Status: " .. (State.running and "Running" or "Stopped"),
        "AFK for: " .. formatDuration(sessionSeconds()),
        "Anti-AFK: " .. State.antiAfkCount .. "x",
        "Clicks: " .. State.clickCount,
        "Discord reports: " .. State.reportCount,
        "Web pushes: " .. State.webCount .. " (" .. (State.webLast ~= "" and State.webLast or "none") .. ")",
        "PlaceId: " .. tostring(game.PlaceId),
        "JobId: " .. tostring(game.JobId),
    }, "\n")
end

local function startReporting()
    if State.running then return end
    if sessionStartedAt() <= 0 then
        Settings.SessionStartedAt = os.time()
        saveSettings()
    end
    log("Reporting started. Interval=" .. tostring(Settings.IntervalMin) .. "m")
    State.running = true
    State.session = State.session + 1
    State.reportCount = 0
    State.webCount = 0
    local session = State.session

    UI.setRunning(true)
    UI.refresh()
    reportAll("AFK session started", "Monitoring is live. Reporting every " .. tostring(Settings.IntervalMin) .. " minutes.", 3066993)

    task.spawn(function()
        while State.running and State.session == session and UI.isAlive() do
            task.wait(Settings.IntervalMin * 60)
            if State.running and State.session == session and UI.isAlive() then
                reportAll("AFK status", "Account is still active in game.", 3447003)
                UI.refresh()
            end
        end
    end)
end

local function stopReporting(silent)
    if not State.running then return end
    log("Reporting stopped.")
    State.running = false
    State.session = State.session + 1
    UI.setRunning(false)
    UI.refresh()
    if not silent then
        reportAll("AFK stopped", "Monitoring has been stopped.", 15158332, true)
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
    saveSettings()
    UI.refresh()
    UI.notify("success", "Session reset", "The AFK timer is back to zero.")
end

local function setAntiAfk(value)
    Settings.AntiAFK = value and true or false
    UI.setAntiAfk(Settings.AntiAFK)
    saveSettings()
    UI.refresh()
end

local function startClicking()
    if State.clickEnabled then return end
    log("Auto click started. Delay=" .. tostring(Settings.AutoClickDelay) .. "s")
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
    log("Auto click stopped. Clicks=" .. State.clickCount)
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

local function setBattery(value)
    State.batterySaver = value and true or false
    Settings.BatterySaver = State.batterySaver
    safe(function()
        RunService:Set3dRenderingEnabled(not State.batterySaver)
    end)
    saveSettings()
end

local function statusLines()
    local webState = "Off"
    if Settings.WebSync then
        webState = validWebUrl(Settings.WebURL) and "On" or "URL missing"
    end
    return string.format(
        "Game: %s\nGenre: %s\nPing: %s\nStatus: %s\nAFK for: %s\nAnti-AFK: %d x\nAuto click: %s (%d clicks)\nDiscord webhook: %s\nDashboard: %s (%d pushes)",
        gameInfo.Name,
        gameInfo.Label,
        pingText(),
        State.running and ("Running every " .. tostring(Settings.IntervalMin) .. "m") or "Stopped",
        formatDuration(sessionSeconds()),
        State.antiAfkCount,
        State.clickEnabled and (tostring(Settings.AutoClickDelay) .. "s") or "Off",
        State.clickCount,
        validWebhook(Settings.WebhookURL) and "Ready" or "Not set",
        webState,
        State.webCount
    )
end

-- 8. UI: NextUI first, premium fallback second ----------------------------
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
        return loadstring(game:HttpGet("https://diser.me/nextui/source.lua"))()
    end)

    if not (okLib and type(NextUI) == "table" and NextUI.CreateWindow) then
        log("NextUI could not be loaded: " .. tostring(NextUI))
        return false
    end

    log("NextUI loaded.")
    NextUI.ConfigFolder = CONFIG_DIR
    NextUIRef = NextUI

    local okWin, Window = pcall(function()
        return NextUI:CreateWindow({
            Title = "AFK Monitor v5",
            SubTitle = gameInfo.Name,
            Theme = "Dark",
            Size = Vector2.new(720, 480),
            MobileButton = true,
        })
    end)

    if not (okWin and Window and Window.Gui) then
        log("CreateWindow failed: " .. tostring(Window))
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

    -- Status tab -----------------------------------------------------------
    local StatusTab = Window:AddTab({ Title = "Status", Icon = "activity" })
    local StatusSec = StatusTab:AddSection({ Title = "Command center", Icon = "activity", Side = "Full" })

    local durationPara = StatusSec:AddParagraph({
        Title = "AFK FOR",
        Content = formatDuration(sessionSeconds()),
    })

    local statePara = StatusSec:AddParagraph({ Title = "Status", Content = statusLines() })

    local reportToggle = StatusSec:AddToggle({
        Title = "Start reporting",
        Description = "Send a report every interval to Discord and the dashboard",
        Style = "Switch",
        Default = false,
        Flag = "afk_reporting",
        Callback = function(value) toggleReporting(value) end,
    })

    StatusSec:AddButton({
        Title = "Report now",
        Description = "Push an update immediately, without waiting for the interval",
        Callback = function()
            if reportAll("Manual report", "Report sent manually.", 3447003) then
                UI.notify("success", "Sent", "Report delivered.")
                UI.refresh()
            end
        end,
    })

    StatusSec:AddButton({
        Title = "Reset session",
        Description = "Stop reporting and set the AFK timer back to zero",
        Callback = function() resetSession() end,
    })

    local clickToggle = StatusSec:AddToggle({
        Title = "Auto clicker",
        Description = "Click the centre of the screen on a fixed interval",
        Style = "Switch",
        Default = Settings.AutoClick,
        Flag = "afk_autoclick",
        Callback = function(value) toggleClicking(value) end,
    })

    local antiToggle = StatusSec:AddToggle({
        Title = "Anti-AFK",
        Description = "Block the idle kick (fires on Idled)",
        Style = "Switch",
        Default = Settings.AntiAFK,
        Flag = "afk_antiafk",
        Callback = function(value) setAntiAfk(value) end,
    })

    -- Web tab --------------------------------------------------------------
    local WebTab = Window:AddTab({ Title = "Web", Icon = "cloud" })
    local WebSec = WebTab:AddSection({ Title = "Dashboard connection", Icon = "cloud", Side = "Full" })

    WebSec:AddToggle({
        Title = "Send to Web Dashboard",
        Description = "POST the session to /api/update on every report",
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
        Title = "Dashboard URL",
        Description = "Example: https://afk-monitor.pages.dev",
        Placeholder = "https://your-project.pages.dev",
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
        Title = "API secret",
        Description = "Must match the API_SECRET environment variable on Cloudflare",
        Placeholder = "your-secret-here",
        Default = Settings.WebSecret,
        Finished = false,
        Flag = "afk_websecret",
        Callback = function(text)
            Settings.WebSecret = (text or ""):gsub("%s+", "")
            saveSettings()
        end,
    })

    WebSec:AddSlider({
        Title = "Report interval",
        Description = "Used by Discord and the web dashboard",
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
        Title = "Push to dashboard now",
        Description = "Send one update without waiting for the interval",
        Callback = function()
            if sendToWeb(false) then
                UI.notify("success", "Sent", "Session pushed to the dashboard.")
                UI.refresh()
            end
        end,
    })

    WebSec:AddButton({
        Title = "Test connection",
        Description = "Reads /api/status to verify URL and server",
        Callback = function() testWebConnection() end,
    })

    local webInfo = WebSec:AddParagraph({ Title = "Last push", Content = "Nothing sent yet." })

    -- Settings tab ---------------------------------------------------------
    local SetTab = Window:AddTab({ Title = "Settings", Icon = "settings" })
    local DiscSec = SetTab:AddSection({ Title = "Discord", Icon = "send", Side = "Left" })
    local ToolSec = SetTab:AddSection({ Title = "Tools & extras", Icon = "zap", Side = "Right" })

    DiscSec:AddTextbox({
        Title = "Webhook URL",
        Description = "Stored on your device only",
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
        Title = "Auto start",
        Description = "Start reporting as soon as the script is loaded",
        Style = "Switch",
        Default = Settings.AutoStart,
        Flag = "afk_autostart",
        Callback = function(value)
            Settings.AutoStart = value and true or false
            saveSettings()
        end,
    })

    DiscSec:AddButton({
        Title = "Test webhook",
        Description = "Send a test embed to Discord",
        Callback = function()
            if sendEmbed("Test", "AFK Monitor v5 is connected.", 5793266) then
                UI.notify("success", "Sent", "Test embed delivered.")
            end
        end,
    })

    local delaySlider = DiscSec:AddSlider({
        Title = "Click delay",
        Description = "Time between two automatic clicks",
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

    local jitterToggle = DiscSec:AddToggle({
        Title = "Click jitter",
        Description = "Randomise the click position slightly",
        Style = "Switch",
        Default = Settings.ClickJitter,
        Flag = "afk_jitter",
        Callback = function(value)
            Settings.ClickJitter = value and true or false
            saveSettings()
        end,
    })

    local batteryToggle = DiscSec:AddToggle({
        Title = "Battery saver (3D off)",
        Description = "Disable 3D rendering while AFK",
        Style = "Switch",
        Default = Settings.BatterySaver,
        Flag = "afk_battery",
        Callback = function(value) setBattery(value) end,
    })

    ToolSec:AddButton({
        Title = "Copy session summary",
        Description = "Copy the current session to the clipboard",
        Callback = function()
            local text = sessionSummary()
            if copyToClipboard(text) then
                UI.notify("success", "Copied", "Session summary is on your clipboard.")
            else
                UI.notify("warning", "Not supported", text)
            end
        end,
    })

    ToolSec:AddButton({
        Title = "Copy game ids",
        Description = "Copy GameId and PlaceId",
        Callback = function()
            local text = "GameId: " .. tostring(game.GameId) .. "\nPlaceId: " .. tostring(game.PlaceId)
            if copyToClipboard(text) then
                UI.notify("success", "Copied", "Game ids are on your clipboard.")
            else
                UI.notify("warning", "Not supported", text)
            end
        end,
    })

    ToolSec:AddButton({
        Title = "Copy server link",
        Description = "Rejoin the same server later",
        Callback = function()
            local link = "roblox://experiences/start?placeId=" .. tostring(game.PlaceId)
                .. "&gameInstanceId=" .. tostring(game.JobId)
            if copyToClipboard(link) then
                UI.notify("success", "Copied", "Server link is on your clipboard.")
            else
                UI.notify("warning", "Not supported", link)
            end
        end,
    })

    ToolSec:AddButton({
        Title = "Copy console log",
        Description = "Copy the [AFK-Monitor] lines for bug reports",
        Callback = function()
            local text = table.concat(Logs, "\n")
            if copyToClipboard(text) then
                UI.notify("success", "Copied", "Console log is on your clipboard.")
            else
                UI.notify("warning", "Not supported", text)
            end
        end,
    })

    ToolSec:AddConfigManager({})

    -- Shared UI hooks ------------------------------------------------------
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

    UI.setDuration = function(text)
        pcall(function() durationPara:Set("AFK FOR", text) end)
    end

    UI.refresh = function()
        pcall(function() statePara:Set("Status", statusLines()) end)
        pcall(function()
            durationPara:Set("AFK FOR", formatDuration(sessionSeconds()))
        end)
        pcall(function()
            local text = State.webLast ~= "" and State.webLast or "Nothing sent yet."
            webInfo:Set("Last push", text .. " | Total: " .. tostring(State.webCount))
        end)
    end

    Window.Gui.AncestryChanged:Connect(function(_, parent)
        if not parent then
            State.running = false
            State.clickEnabled = false
            State.session = State.session + 1
            State.clickSession = State.clickSession + 1
            if State.batterySaver then pcall(function() RunService:Set3dRenderingEnabled(true) end) end
        end
    end)

    UI.refresh()

    State.saving = true
    local okLoad = pcall(function() NextUI:LoadConfig(CONFIG_NAME) end)
    State.saving = false
    log(okLoad and "NextUI config loaded: " .. CONFIG_NAME or "No NextUI config, using own settings file.")
    saveOwnFile()

    pcall(function() antiToggle:Set(Settings.AntiAFK, true) end)
    pcall(function() clickToggle:Set(Settings.AutoClick, true) end)
    pcall(function() batteryToggle:Set(Settings.BatterySaver, true) end)

    if Settings.AutoStart and not State.running then
        pcall(function() reportToggle:Set(true) end)
    end

    return true
end

-- Premium fallback UI ------------------------------------------------------
local function buildFallbackUI()
    log("Using fallback UI.")
    State.mode = "fallback"

    local gui = Instance.new("ScreenGui")
    gui.Name = "AFKMonitorFallback"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 9999
    gui.IgnoreGuiInset = true
    parentGui(gui)
    UI.gui = gui

    local BG = Color3.fromRGB(7, 9, 19)
    local PANEL = Color3.fromRGB(16, 22, 40)
    local CARD = Color3.fromRGB(23, 30, 52)
    local CYAN = Color3.fromRGB(0, 245, 255)
    local PURPLE = Color3.fromRGB(168, 85, 247)
    local EMERALD = Color3.fromRGB(34, 197, 94)
    local AMBER = Color3.fromRGB(245, 158, 11)
    local TEXT = Color3.fromRGB(233, 237, 249)
    local MUTED = Color3.fromRGB(148, 163, 184)

    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0, 330, 0, 500)
    frame.Position = UDim2.new(0, 14, 0.1, 0)
    frame.BackgroundColor3 = PANEL
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Draggable = true
    frame.ClipsDescendants = true
    frame.Parent = gui

    local frameCorner = Instance.new("UICorner")
    frameCorner.CornerRadius = UDim.new(0, 16)
    frameCorner.Parent = frame

    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(0, 245, 255)
    stroke.Transparency = 0.75
    stroke.Thickness = 1
    stroke.Parent = frame

    local function round(parent, radius)
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, radius or 10)
        c.Parent = parent
    end

    -- Header
    local header = Instance.new("Frame")
    header.Size = UDim2.new(1, 0, 0, 62)
    header.BackgroundColor3 = Color3.fromRGB(11, 15, 30)
    header.BorderSizePixel = 0
    header.Parent = frame
    round(header, 16)

    local headerLine = Instance.new("Frame")
    headerLine.Size = UDim2.new(1, 0, 0, 2)
    headerLine.BackgroundColor3 = CYAN
    headerLine.BackgroundTransparency = 0.45
    headerLine.BorderSizePixel = 0
    headerLine.Position = UDim2.new(0, 0, 1, -2)
    headerLine.Parent = header

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -20, 0, 20)
    title.Position = UDim2.new(0, 14, 0, 10)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 15
    title.TextColor3 = TEXT
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "AFK MONITOR"
    title.Parent = header

    local subtitle = Instance.new("TextLabel")
    subtitle.Size = UDim2.new(1, -20, 0, 16)
    subtitle.Position = UDim2.new(0, 14, 0, 30)
    subtitle.BackgroundTransparency = 1
    subtitle.Font = Enum.Font.Gotham
    subtitle.TextSize = 11
    subtitle.TextColor3 = MUTED
    subtitle.TextXAlignment = Enum.TextXAlignment.Left
    subtitle.Text = gameInfo.Name
    subtitle.Parent = header

    local statusPill = Instance.new("TextLabel")
    statusPill.Size = UDim2.new(0, 92, 0, 22)
    statusPill.Position = UDim2.new(1, -106, 0, 18)
    statusPill.BackgroundColor3 = CARD
    statusPill.BackgroundTransparency = 0.2
    statusPill.BorderSizePixel = 0
    statusPill.Font = Enum.Font.GothamBold
    statusPill.TextSize = 10
    statusPill.TextColor3 = AMBER
    statusPill.Text = "STOPPED"
    statusPill.Parent = header
    round(statusPill, 11)

    -- Big duration
    local durationCard = Instance.new("Frame")
    durationCard.Size = UDim2.new(1, -28, 0, 64)
    durationCard.Position = UDim2.new(0, 14, 0, 74)
    durationCard.BackgroundColor3 = Color3.fromRGB(0, 245, 255)
    durationCard.BackgroundTransparency = 0.9
    durationCard.BorderSizePixel = 0
    durationCard.Parent = frame
    round(durationCard, 12)

    local durationLabel = Instance.new("TextLabel")
    durationLabel.Size = UDim2.new(1, -24, 0, 14)
    durationLabel.Position = UDim2.new(0, 12, 0, 9)
    durationLabel.BackgroundTransparency = 1
    durationLabel.Font = Enum.Font.GothamBold
    durationLabel.TextSize = 9
    durationLabel.TextColor3 = MUTED
    durationLabel.TextXAlignment = Enum.TextXAlignment.Left
    durationLabel.Text = "AFK FOR"
    durationLabel.Parent = durationCard

    local durationValue = Instance.new("TextLabel")
    durationValue.Size = UDim2.new(1, -24, 0, 34)
    durationValue.Position = UDim2.new(0, 12, 0, 24)
    durationValue.BackgroundTransparency = 1
    durationValue.Font = Enum.Font.GothamBold
    durationValue.TextSize = 24
    durationValue.TextColor3 = CYAN
    durationValue.TextXAlignment = Enum.TextXAlignment.Left
    durationValue.Text = "0h 00m 00s"
    durationValue.Parent = durationCard

    -- Tabs
    local tabNames = { "Status", "Web", "Settings" }
    local tabButtons = {}
    local panels = {}

    local tabBar = Instance.new("Frame")
    tabBar.Size = UDim2.new(1, -28, 0, 34)
    tabBar.Position = UDim2.new(0, 14, 0, 148)
    tabBar.BackgroundTransparency = 1
    tabBar.Parent = frame

    local tabLayout = Instance.new("UIListLayout")
    tabLayout.FillDirection = Enum.FillDirection.Horizontal
    tabLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
    tabLayout.SortOrder = Enum.SortOrder.LayoutOrder
    tabLayout.Padding = UDim.new(0, 6)
    tabLayout.Parent = tabBar

    local function makePanel(name)
        local panel = Instance.new("Frame")
        panel.Size = UDim2.new(1, -28, 1, -190)
        panel.Position = UDim2.new(0, 14, 0, 186)
        panel.BackgroundTransparency = 1
        panel.Visible = false
        panel.Parent = frame
        panels[name] = panel
        return panel
    end

    local function makeButton(parent, text, y, width, callback, accent)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0, width or 148, 0, 30)
        b.Position = UDim2.new(0, 0, 0, y)
        b.BackgroundColor3 = accent and CYAN or CARD
        b.BackgroundTransparency = accent and 0.85 or 0
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamBold
        b.TextSize = 12
        b.TextColor3 = accent and CYAN or TEXT
        b.Text = text
        b.AutoButtonColor = false
        b.Parent = parent
        round(b, 9)
        b.MouseButton1Click:Connect(callback)
        return b
    end

    local function makeBox(parent, placeholder, value, y)
        local box = Instance.new("TextBox")
        box.Size = UDim2.new(1, 0, 0, 28)
        box.Position = UDim2.new(0, 0, 0, y)
        box.BackgroundColor3 = CARD
        box.BorderSizePixel = 0
        box.ClearTextOnFocus = false
        box.Font = Enum.Font.Gotham
        box.TextSize = 11
        box.TextColor3 = TEXT
        box.PlaceholderText = placeholder
        box.PlaceholderColor3 = MUTED
        box.Text = value
        box.Parent = parent
        round(box, 9)
        return box
    end

    local function makeToggle(parent, text, y, value, callback)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(1, 0, 0, 28)
        b.Position = UDim2.new(0, 0, 0, y)
        b.BackgroundColor3 = CARD
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamBold
        b.TextSize = 11
        b.TextColor3 = value and EMERALD or MUTED
        b.Text = (value and "ON  " or "OFF ") .. text
        b.AutoButtonColor = false
        b.Parent = parent
        round(b, 9)
        b.MouseButton1Click:Connect(callback)
        return b
    end

    -- Status panel
    local statusPanel = makePanel("Status")
    local statusInfo = Instance.new("TextLabel")
    statusInfo.Size = UDim2.new(1, 0, 0, 104)
    statusInfo.Position = UDim2.new(0, 0, 0, 0)
    statusInfo.BackgroundTransparency = 1
    statusInfo.Font = Enum.Font.Gotham
    statusInfo.TextSize = 11
    statusInfo.TextColor3 = MUTED
    statusInfo.TextXAlignment = Enum.TextXAlignment.Left
    statusInfo.TextYAlignment = Enum.TextYAlignment.Top
    statusInfo.TextWrapped = true
    statusInfo.Text = statusLines()
    statusInfo.Parent = statusPanel

    local startBtn = makeButton(statusPanel, "Start reporting", 112, 148, function()
        toggleReporting(not State.running)
    end, true)

    local reportBtn = makeButton(statusPanel, "Report now", 112, 148, function()
        if reportAll("Manual report", "Report sent manually.", 3447003) then
            UI.notify("success", "Sent", "Report delivered.")
            UI.refresh()
        end
    end, false)
    reportBtn.Position = UDim2.new(1, -148, 0, 112)

    local clickBtn = makeButton(statusPanel, "Auto click: OFF", 150, 148, function()
        toggleClicking(not State.clickEnabled)
    end, false)

    local antiBtn = makeButton(statusPanel, "Anti-AFK: ON", 150, 148, function()
        setAntiAfk(not Settings.AntiAFK)
    end, false)
    antiBtn.Position = UDim2.new(1, -148, 0, 150)

    local resetBtn = makeButton(statusPanel, "Reset session timer", 188, 148, function()
        resetSession()
    end, false)

    local pushBtn = makeButton(statusPanel, "Push to dashboard", 188, 148, function()
        if sendToWeb(false) then
            UI.notify("success", "Sent", "Session pushed to the dashboard.")
        end
    end, false)
    pushBtn.Position = UDim2.new(1, -148, 0, 188)

    local webStatus = Instance.new("TextLabel")
    webStatus.Size = UDim2.new(1, 0, 0, 44)
    webStatus.Position = UDim2.new(0, 0, 0, 226)
    webStatus.BackgroundTransparency = 1
    webStatus.Font = Enum.Font.Gotham
    webStatus.TextSize = 10
    webStatus.TextColor3 = MUTED
    webStatus.TextXAlignment = Enum.TextXAlignment.Left
    webStatus.TextYAlignment = Enum.TextYAlignment.Top
    webStatus.TextWrapped = true
    webStatus.Text = ""
    webStatus.Parent = statusPanel

    -- Web panel
    local webPanel = makePanel("Web")
    local webUrlBox = makeBox(webPanel, "https://your-project.pages.dev", Settings.WebURL, 0)
    local webSecretBox = makeBox(webPanel, "API secret", Settings.WebSecret, 34)
    local webToggle = makeToggle(webPanel, "Send to dashboard", 70, Settings.WebSync, function()
        Settings.WebSync = not Settings.WebSync
        saveSettings()
        UI.refresh()
    end)
    local webPushBtn = makeButton(webPanel, "Push now", 106, 148, function()
        if sendToWeb(false) then
            UI.notify("success", "Sent", "Session pushed to the dashboard.")
        end
    end, true)
    local webTestBtn = makeButton(webPanel, "Test connection", 106, 148, function()
        testWebConnection()
    end, false)
    webTestBtn.Position = UDim2.new(1, -148, 0, 106)
    local webInfoLabel = Instance.new("TextLabel")
    webInfoLabel.Size = UDim2.new(1, 0, 0, 60)
    webInfoLabel.Position = UDim2.new(0, 0, 0, 144)
    webInfoLabel.BackgroundTransparency = 1
    webInfoLabel.Font = Enum.Font.Gotham
    webInfoLabel.TextSize = 10
    webInfoLabel.TextColor3 = MUTED
    webInfoLabel.TextXAlignment = Enum.TextXAlignment.Left
    webInfoLabel.TextYAlignment = Enum.TextYAlignment.Top
    webInfoLabel.TextWrapped = true
    webInfoLabel.Text = ""
    webInfoLabel.Parent = webPanel

    -- Settings panel
    local setPanel = makePanel("Settings")
    local webhookBox = makeBox(setPanel, "https://discord.com/api/webhooks/...", Settings.WebhookURL, 0)
    local intervalLabel = Instance.new("TextLabel")
    intervalLabel.Size = UDim2.new(1, 0, 0, 18)
    intervalLabel.Position = UDim2.new(0, 0, 0, 34)
    intervalLabel.BackgroundTransparency = 1
    intervalLabel.Font = Enum.Font.GothamBold
    intervalLabel.TextSize = 11
    intervalLabel.TextColor3 = TEXT
    intervalLabel.TextXAlignment = Enum.TextXAlignment.Left
    intervalLabel.Text = "Report interval: " .. tostring(Settings.IntervalMin) .. " min"
    intervalLabel.Parent = setPanel

    local intervalDown = makeButton(setPanel, "-", 58, 40, function()
        Settings.IntervalMin = math.max(1, Settings.IntervalMin - 1)
        saveSettings()
        UI.refresh()
    end, false)
    local intervalUp = makeButton(setPanel, "+", 58, 40, function()
        Settings.IntervalMin = math.min(60, Settings.IntervalMin + 1)
        saveSettings()
        UI.refresh()
    end, false)
    intervalUp.Position = UDim2.new(0, 46, 0, 58)

    local batteryBtn = makeToggle(setPanel, "Battery saver", 96, Settings.BatterySaver, function()
        setBattery(not Settings.batterySaver)
    end)
    local jitterBtn = makeToggle(setPanel, "Click jitter", 130, Settings.ClickJitter, function()
        Settings.ClickJitter = not Settings.ClickJitter
        saveSettings()
        UI.refresh()
    end)
    local copyBtn = makeButton(setPanel, "Copy session summary", 164, 148, function()
        local text = sessionSummary()
        if copyToClipboard(text) then
            UI.notify("success", "Copied", "Session summary is on your clipboard.")
        else
            UI.notify("warning", "Not supported", text)
        end
    end, false)
    local closeBtn = makeButton(setPanel, "Close UI", 164, 148, function()
        stopClicking()
        stopReporting(true)
        if State.batterySaver then pcall(function() RunService:Set3dRenderingEnabled(true) end) end
        gui:Destroy()
    end, false)
    closeBtn.Position = UDim2.new(1, -148, 0, 164)

    -- Tab buttons
    for index, name in ipairs(tabNames) do
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0, 92, 0, 28)
        b.LayoutOrder = index
        b.BackgroundColor3 = CARD
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamBold
        b.TextSize = 11
        b.TextColor3 = MUTED
        b.Text = name
        b.AutoButtonColor = false
        b.Parent = tabBar
        round(b, 9)
        tabButtons[name] = b
        b.MouseButton1Click:Connect(function()
            for tabName, button in pairs(tabButtons) do
                local active = tabName == name
                button.TextColor3 = active and CYAN or MUTED
                button.BackgroundColor3 = active and Color3.fromRGB(0, 245, 255) or CARD
                button.BackgroundTransparency = active and 0.88 or 0
                panels[tabName].Visible = active
            end
        end)
    end

    local function selectTab(name)
        for tabName, button in pairs(tabButtons) do
            local active = tabName == name
            button.TextColor3 = active and CYAN or MUTED
            button.BackgroundColor3 = active and Color3.fromRGB(0, 245, 255) or CARD
            button.BackgroundTransparency = active and 0.88 or 0
            panels[tabName].Visible = active
        end
    end
    selectTab("Status")

    local toast = Instance.new("TextLabel")
    toast.Size = UDim2.new(1, -28, 0, 34)
    toast.Position = UDim2.new(0, 14, 1, -44)
    toast.BackgroundTransparency = 1
    toast.Font = Enum.Font.GothamBold
    toast.TextSize = 11
    toast.TextColor3 = CYAN
    toast.TextXAlignment = Enum.TextXAlignment.Left
    toast.TextYAlignment = Enum.TextYAlignment.Top
    toast.TextWrapped = true
    toast.Text = ""
    toast.Parent = frame

    -- Shared UI hooks
    UI.notify = function(kind, title, content)
        local color = CYAN
        if kind == "success" then color = EMERALD
        elseif kind == "warning" then color = AMBER
        elseif kind == "error" then color = Color3.fromRGB(251, 113, 133) end
        toast.TextColor3 = color
        toast.Text = "[" .. string.upper(kind) .. "] " .. tostring(title) .. "\n" .. tostring(content or "")
        task.delay(4, function() if toast.Text:find(tostring(title), 1, true) then toast.Text = "" end end)
    end

    UI.setDuration = function(text)
        durationValue.Text = text
    end

    UI.refresh = function()
        statusInfo.Text = statusLines()
        statusPill.Text = State.running and "RUNNING" or "STOPPED"
        statusPill.TextColor3 = State.running and EMERALD or AMBER
        durationValue.Text = formatDuration(sessionSeconds())
        startBtn.Text = State.running and "Stop reporting" or "Start reporting"
        startBtn.TextColor3 = State.running and Color3.fromRGB(251, 113, 133) or CYAN
        clickBtn.Text = "Auto click: " .. (State.clickEnabled and "ON" or "OFF")
        antiBtn.Text = "Anti-AFK: " .. (Settings.AntiAFK and "ON" or "OFF")
        webToggle.Text = (Settings.WebSync and "ON  " or "OFF ") .. "Send to dashboard"
        webToggle.TextColor3 = Settings.WebSync and EMERALD or MUTED
        batteryBtn.Text = (Settings.BatterySaver and "ON  " or "OFF ") .. "Battery saver"
        batteryBtn.TextColor3 = Settings.BatterySaver and EMERALD or MUTED
        jitterBtn.Text = (Settings.ClickJitter and "ON  " or "OFF ") .. "Click jitter"
        jitterBtn.TextColor3 = Settings.ClickJitter and EMERALD or MUTED
        intervalLabel.Text = "Report interval: " .. tostring(Settings.IntervalMin) .. " min"
        webStatus.Text = "Discord reports: #" .. tostring(State.reportCount)
            .. " | Dashboard pushes: " .. tostring(State.webCount)
            .. (State.webLast ~= "" and ("\nLast push: " .. State.webLast) or "")
        webInfoLabel.Text = "Dashboard: " .. (webUrlBox.Text or "")
            .. "\nSecret: " .. ((webSecretBox.Text or "") ~= "" and "set" or "not set")
            .. "\n" .. (State.webLast ~= "" and State.webLast or "Nothing sent yet.")
    end

    UI.setRunning = function() end
    UI.setClicking = function() end
    UI.setAntiAfk = function(on) Settings.AntiAFK = on end
    UI.setBattery = function(on) Settings.BatterySaver = on end

    local function syncBoxes()
        Settings.WebURL = (webUrlBox.Text or ""):gsub("%s+", "")
        Settings.WebSecret = (webSecretBox.Text or ""):gsub("%s+", "")
        Settings.WebhookURL = (webhookBox.Text or ""):gsub("%s+", "")
        saveSettings()
        UI.refresh()
    end

    webUrlBox.FocusLost:Connect(syncBoxes)
    webSecretBox.FocusLost:Connect(syncBoxes)
    webhookBox.FocusLost:Connect(syncBoxes)

    UI.refresh()
end

-- 9. Game events ----------------------------------------------------------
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
            reportAll("Kick warning", "Roblox message: " .. tostring(msg), 16753920, true)
        end
        UI.refresh()
    end
end)

-- 10. Boot -----------------------------------------------------------------
log("AFK Monitor v5 starting. PlaceId=" .. tostring(game.PlaceId) .. " JobId=" .. tostring(game.JobId))
log("Executor: httpRequest=" .. tostring(httpRequest ~= nil)
    .. " writefile=" .. tostring(writefile ~= nil)
    .. " gethui=" .. tostring(gethui ~= nil)
    .. " setclipboard=" .. tostring(setclipboard ~= nil))

if loadOwnFile() then
    log("Settings loaded from " .. CONFIG_FILE)
else
    log("No previous settings, using defaults.")
end

if not buildNextUI() then
    buildFallbackUI()
end

if not UI.isAlive() then
    log("UI failed to attach, stopping.")
    if idleConn then idleConn:Disconnect() end
    if errorConn then errorConn:Disconnect() end
    return
end

log("UI attached (mode: " .. State.mode .. ").")

-- Live clock: one second tick drives the counter in both UIs.
task.spawn(function()
    local ticks = 0
    while UI.isAlive() do
        pcall(UI.setDuration, formatDuration(sessionSeconds()))
        ticks = ticks + 1
        if ticks % 10 == 0 then pcall(UI.refresh) end
        task.wait(1)
    end
    log("UI closed, stopping every loop.")
    State.running = false
    State.clickEnabled = false
    State.session = State.session + 1
    State.clickSession = State.clickSession + 1
    if State.batterySaver then pcall(function() RunService:Set3dRenderingEnabled(true) end) end
    if idleConn then idleConn:Disconnect() end
    if errorConn then errorConn:Disconnect() end
end)

if Settings.AutoClick then
    toggleClicking(true)
end
