--[[
    AFK Monitor v3 - Delta Executor (Android / Autoexecute)
    --------------------------------------------------------
    Ciri:
      * Laporan Discord (embed) + laporan manual + kiraan laporan
      * Anti-AFK (Idled) + kiraan + amaran kick
      * Auto Clicker dengan jitter + kiraan klik
      * Mod jimat bateri (3D off)
      * Status langsung di dalam UI
      * Simpan/muat tetapan sendiri (tak bergantung pada NextUI)
      * UI sandaran penuh jika NextUI gagal dimuat
      * Salin ringkasan sesi / pautan server
]]

-- 0. Utiliti asas
local function log(msg)
    warn("[AFK-Monitor] " .. tostring(msg))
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
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer or Players.PlayerAdded:Wait()

local httpRequest = (syn and syn.request) or (fluxus and fluxus.request) or http_request or request

local CONFIG_DIR = "AFKMonitor"
local CONFIG_FILE = CONFIG_DIR .. "/afk-monitor.json"

-- 1. Keadaan & tetapan
local State = {
    running = false,
    session = 0,
    startedAt = 0,
    antiAfkCount = 0,
    clickCount = 0,
    reportCount = 0,
    clickEnabled = false,
    clickSession = 0,
    batterySaver = false,
    lastKick = "",
    mode = "none" -- "nextui" | "fallback"
}

local Settings = {
    WebhookURL = "",
    IntervalMinit = 10,
    AntiAFK = true,
    AutoStart = false,
    AutoClick = false,
    AutoClickDelay = 0.5,
    ClickJitter = true,
    BatterySaver = false
}

local UI
UI = {
    gui = nil,
    notify = function() end,
    refresh = function() end,
    setRunning = function() end,
    setClicking = function() end,
    setAntiAfk = function() end,
    isAlive = function()
        return UI.gui ~= nil and UI.gui.Parent ~= nil
    end
}

-- 2. Pembantu
local function formatMasa(saat)
    saat = math.max(0, math.floor(saat))
    local j = math.floor(saat / 3600)
    local m = math.floor((saat % 3600) / 60)
    local s = saat % 60
    return string.format("%dj %dm %ds", j, m, s)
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

-- 3. Simpan / muat tetapan (fail sendiri, tak bergantung pada NextUI)
local function simpanTetapan()
    if not writefile then return false end
    local ok = pcall(function()
        if makefolder and isfolder and not isfolder(CONFIG_DIR) then
            makefolder(CONFIG_DIR)
        end
        writefile(CONFIG_FILE, HttpService:JSONEncode(Settings))
    end)
    return ok
end

local function muatTetapan()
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

-- 4. Discord
local function webhookSah(url)
    if type(url) ~= "string" or url == "" then return false end
    if not string.find(url, "discord.com/api/webhooks", 1, true) and
        not string.find(url, "discordapp.com/api/webhooks", 1, true) then
        return false
    end
    return true
end

local function hantarEmbed(tajuk, keterangan, warna)
    if not webhookSah(Settings.WebhookURL) then
        UI.notify("warning", "Webhook Tidak Sah", "Masukkan URL Discord Webhook yang betul.")
        return false
    end
    if not httpRequest then
        UI.notify("error", "Tidak Disokong", "Executor ini tidak menyokong HTTP request.")
        return false
    end

    local tempoh = State.running and formatMasa(os.time() - State.startedAt) or "0j 0m 0s"
    local fields = {
        { name = "Pemain", value = player.Name, inline = true },
        { name = "Permainan", value = infoGame.Nama, inline = true },
        { name = "Jenis", value = infoGame.Jenis, inline = true },
        { name = "Tempoh AFK", value = tempoh, inline = true },
        { name = "Anti-AFK", value = ("%d kali"):format(State.antiAfkCount), inline = true },
        { name = "Auto Click", value = State.clickEnabled and (Settings.AutoClickDelay .. "s | " .. State.clickCount .. " klik") or "Tidak Aktif", inline = true },
        { name = "Ping", value = teksPing(), inline = true },
        { name = "Laporan", value = "#" .. tostring(State.reportCount), inline = true }
    }

    local stats = ambilLeaderstats()
    if stats ~= "Tiada" then
        table.insert(fields, { name = "Leaderstats", value = stats, inline = false })
    end
    if State.lastKick ~= "" then
        table.insert(fields, { name = "Amaran Terakhir", value = State.lastKick, inline = false })
    end

    local data = {
        embeds = {{
            title = tajuk,
            description = keterangan,
            color = warna,
            fields = fields,
            footer = { text = "PlaceId: " .. tostring(game.PlaceId) .. " | Server: " .. tostring(game.JobId) },
            timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ")
        }}
    }

    local body = HttpService:JSONEncode(data)

    for cubaan = 1, 2 do
        local ok = pcall(function()
            httpRequest({
                Url = Settings.WebhookURL,
                Method = "POST",
                Headers = { ["Content-Type"] = "application/json" },
                Body = body
            })
        end)
        if ok then
            State.reportCount = State.reportCount + 1
            return true
        end
        task.wait(1.5)
    end

    UI.notify("error", "Gagal Hantar", "Webhook tidak menjawab. Semak URL dan internet.")
    return false
end

-- 5. Tindakan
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

local function ringkasanSesi()
    return table.concat({
        "Pemain: " .. player.Name,
        "Game: " .. infoGame.Nama,
        "Jenis: " .. infoGame.Jenis,
        "Status: " .. (State.running and "Aktif" or "Tidak Aktif"),
        "Tempoh: " .. (State.running and formatMasa(os.time() - State.startedAt) or "0j 0m 0s"),
        "Anti-AFK: " .. State.antiAfkCount .. " kali",
        "Klik: " .. State.clickCount .. " kali",
        "Laporan: " .. State.reportCount
    }, "\n")
end

local function mulaLaporan()
    if State.running then return end
    State.running = true
    State.session = State.session + 1
    State.startedAt = os.time()
    State.reportCount = 0
    local sesi = State.session

    UI.setRunning(true)
    UI.refresh()
    hantarEmbed("AFK Bermula", "Pemantauan AFK aktif. Laporan setiap " .. Settings.IntervalMinit .. " minit.", 3066993)

    task.spawn(function()
        while State.running and State.session == sesi and UI.isAlive() do
            task.wait(Settings.IntervalMinit * 60)
            if State.running and State.session == sesi and UI.isAlive() then
                hantarEmbed("Laporan Status AFK", "Akaun masih aktif dalam permainan.", 3447003)
                UI.refresh()
            end
        end
    end)
end

local function hentiLaporan(diam)
    if not State.running then return end
    State.running = false
    State.session = State.session + 1
    UI.setRunning(false)
    UI.refresh()
    if not diam then
        hantarEmbed("AFK Dihentikan", "Pemantauan AFK telah dihentikan.", 15158332)
    end
end

local function tukarLaporan(nilai)
    if nilai then
        mulaLaporan()
    else
        hentiLaporan(false)
    end
end

local function setAntiAfk(nilai)
    Settings.AntiAFK = nilai and true or false
    UI.setAntiAfk(Settings.AntiAFK)
    simpanTetapan()
    UI.refresh()
end

local function mulaKlik()
    if State.clickEnabled then return end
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

local function setBateri(nilai)
    State.batterySaver = nilai and true or false
    Settings.BatterySaver = State.batterySaver
    selamat(function()
        RunService:Set3dRenderingEnabled(not State.batterySaver)
    end)
    simpanTetapan()
end

local function barisStatus()
    local status = State.running and ("Aktif (setiap " .. Settings.IntervalMinit .. "m)") or "Tidak Aktif"
    local click = State.clickEnabled and ("Aktif (" .. Settings.AutoClickDelay .. "s)") or "Mati"
    return string.format(
        "Game: %s\nJenis: %s\nPing: %s\nLaporan: %s\nTempoh: %s\nAnti-AFK: %d kali\nAuto Click: %s (%d klik)\nWebhook: %s",
        infoGame.Nama,
        infoGame.Jenis,
        teksPing(),
        status,
        State.running and formatMasa(os.time() - State.startedAt) or "0j 0m 0s",
        State.antiAfkCount,
        click,
        State.clickCount,
        webhookSah(Settings.WebhookURL) and "Sedia" or "Belum diisi"
    )
end

-- 6. Pasang GUI: NextUI dahulu, UI sandaran jika gagal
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

local function buatUI()
    local okUI, NextUI = pcall(function()
        return loadstring(game:HttpGet("https://diser.me/nextui/source.lua"))()
    end)

    if okUI and type(NextUI) == "table" and NextUI.CreateWindow then
        log("NextUI dimuatkan.")
        NextUI.ConfigFolder = CONFIG_DIR

        local okWin, Window = pcall(function()
            return NextUI:CreateWindow({
                Title = "AFK Monitor v3",
                SubTitle = infoGame.Nama,
                Theme = "Dark",
                Size = Vector2.new(720, 480),
                MobileButton = true
            })
        end)

        if okWin and Window and Window.Gui then
            State.mode = "nextui"
            UI.gui = Window.Gui
            local gui = Window.Gui

            task.spawn(function()
                task.wait(2)
                pcall(function()
                    if Window._intro then Window._intro = nil end
                    if not Window.Visible then Window:Toggle(true) end
                    if Window.MobileButton then Window.MobileButton.Visible = true end
                end)
                log("Tetingkap dipaparkan (Visible=" .. tostring(Window.Visible) .. ", Parent=" .. tostring(gui.Parent and gui.Parent.Name) .. ").")
            end)

            UI.notify = function(kind, title, content)
                local fn = NextUI.Info
                if kind == "success" then fn = NextUI.Success
                elseif kind == "warning" then fn = NextUI.Warning
                elseif kind == "error" then fn = NextUI.Error end
                pcall(fn, NextUI, title, content)
            end

            local StatusTab = Window:AddTab({ Title = "Status", Icon = "activity" })
            local SetTab = Window:AddTab({ Title = "Tetapan", Icon = "settings" })
            local AlatTab = Window:AddTab({ Title = "Alat", Icon = "zap" })

            local StatusSec = StatusTab:AddSection({ Title = "Status Langsung", Icon = "activity", Side = "Full" })
            local statusPara = StatusSec:AddParagraph({ Title = "Ringkasan", Content = "Memuat..." })

            local status = StatusSec:AddParagraph({ Title = "Status", Content = barisStatus() })
            local reportToggle = StatusSec:AddToggle({
                Title = "Mula Laporan Discord",
                Description = "Hantar laporan berkala dan amaran kick",
                Style = "Switch",
                Default = false,
                Callback = function(state)
                    tukarLaporan(state)
                end
            })

            StatusSec:AddButton({
                Title = "Hantar Laporan Sekarang",
                Description = "Hantar satu laporan tanpa mengubah jadual",
                Callback = function()
                    if hantarEmbed("Laporan Manual", "Laporan dihantar secara manual.", 3447003) then
                        UI.notify("success", "Berjaya", "Laporan dihantar.")
                        UI.refresh()
                    end
                end
            })

            local WebSec = SetTab:AddSection({ Title = "Discord", Icon = "send", Side = "Left" })
            local AfkSec = SetTab:AddSection({ Title = "Anti-AFK & Klik", Icon = "shield", Side = "Right" })

            local webBox = WebSec:AddTextbox({
                Title = "Webhook URL",
                Description = "Disimpan automatik",
                Placeholder = "https://discord.com/api/webhooks/...",
                Default = Settings.WebhookURL,
                Finished = false,
                Callback = function(text)
                    Settings.WebhookURL = text
                    simpanTetapan()
                    UI.refresh()
                end
            })

            WebSec:AddSlider({
                Title = "Selang Laporan",
                Description = "Kekerapan laporan dihantar",
                Min = 1,
                Max = 60,
                Default = Settings.IntervalMinit,
                Increment = 1,
                Suffix = " min",
                Callback = function(v)
                    Settings.IntervalMinit = math.floor(v)
                    simpanTetapan()
                    UI.refresh()
                end
            })

            WebSec:AddToggle({
                Title = "Auto-Mula",
                Description = "Mulakan laporan bila skrip dimuatkan",
                Style = "Switch",
                Default = Settings.AutoStart,
                Callback = function(v)
                    Settings.AutoStart = v
                    simpanTetapan()
                end
            })

            local antiToggle = AfkSec:AddToggle({
                Title = "Anti-AFK",
                Description = "Elak kick selepas 20 minit idle",
                Style = "Switch",
                Default = Settings.AntiAFK,
                Callback = function(v)
                    setAntiAfk(v)
                end
            })

            local clickToggle = AfkSec:AddToggle({
                Title = "Auto Clicker",
                Description = "Klik automatik di tengah skrin",
                Style = "Switch",
                Default = Settings.AutoClick,
                Callback = function(v)
                    tukarKlik(v)
                end
            })

            AfkSec:AddSlider({
                Title = "Kelajuan Klik",
                Description = "Jarak masa setiap klik",
                Min = 0.1,
                Max = 5,
                Default = Settings.AutoClickDelay,
                Increment = 0.1,
                Suffix = " s",
                Callback = function(v)
                    Settings.AutoClickDelay = v
                    simpanTetapan()
                    UI.refresh()
                end
            })

            AfkSec:AddToggle({
                Title = "Jitter Klik",
                Description = "Ubah sedikit posisi klik",
                Style = "Switch",
                Default = Settings.ClickJitter,
                Callback = function(v)
                    Settings.ClickJitter = v
                    simpanTetapan()
                end
            })

            local bateriToggle = AfkSec:AddToggle({
                Title = "Jimat Bateri (3D Off)",
                Description = "Matikan render 3D semasa AFK",
                Style = "Switch",
                Default = Settings.BatterySaver,
                Callback = function(v)
                    setBateri(v)
                end
            })

            AlatTab:AddButton({
                Title = "Uji Webhook",
                Description = "Hantar mesej ujian ke Discord",
                Callback = function()
                    if hantarEmbed("Ujian Webhook", "Sambungan AFK Monitor v3 berjaya!", 5793266) then
                        UI.notify("success", "Berjaya", "Mesej ujian dihantar.")
                    end
                end
            })

            AlatTab:AddButton({
                Title = "Salin Ringkasan Sesi",
                Description = "Salin status terkini ke clipboard",
                Callback = function()
                    if setclipboard then
                        setclipboard(ringkasanSesi())
                        UI.notify("success", "Disalin", "Ringkasan sesi disalin.")
                    else
                        UI.notify("warning", "Tidak Disokong", ringkasanSesi())
                    end
                end
            })

            AlatTab:AddButton({
                Title = "Salin Pautan Server",
                Description = "Buka semula server yang sama",
                Callback = function()
                    local link = "roblox://experiences/start?placeId=" .. tostring(game.PlaceId) ..
                        "&gameInstanceId=" .. tostring(game.JobId)
                    if setclipboard then
                        setclipboard(link)
                        UI.notify("success", "Disalin", "Pautan server disalin.")
                    else
                        UI.notify("warning", "Tidak Disokong", link)
                    end
                end
            })

            AlatTab:AddConfigManager({})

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
                pcall(function() bateriToggle:Set(on and true or false, true) end)
            end
            UI.refresh = function()
                pcall(function() status:Set("Status", barisStatus()) end)
                pcall(function()
                    statusPara:Set("Ringkasan", "Laporan #" .. State.reportCount ..
                        " | Sesi " .. State.session ..
                        "\nButang sembunyi: RightShift atau Insert")
                end)
            end

            gui.AncestryChanged:Connect(function(_, parent)
                if not parent then
                    State.running = false
                    State.clickEnabled = false
                    State.session = State.session + 1
                    State.clickSession = State.clickSession + 1
                    if State.batterySaver then
                        pcall(function() RunService:Set3dRenderingEnabled(true) end)
                    end
                end
            end)

            UI.refresh()
            if Settings.AutoStart and webhookSah(Settings.WebhookURL) then
                pcall(function() reportToggle:Set(true) end)
            end
            return
        end

        log("CreateWindow gagal: " .. tostring(Window))
    else
        log("NextUI gagal dimuat: " .. tostring(NextUI))
    end

    -- UI sandaran ringkas tetapi berfungsi
    State.mode = "fallback"
    local gui = Instance.new("ScreenGui")
    gui.Name = "AFKMonitorFallback"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 9999
    gui.IgnoreGuiInset = true
    parentGui(gui)
    UI.gui = gui

    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0, 300, 0, 360)
    frame.Position = UDim2.new(0, 16, 0.3, 0)
    frame.BackgroundColor3 = Color3.fromRGB(28, 30, 38)
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Draggable = true
    frame.Parent = gui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 8)
    corner.Parent = frame

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -16, 0, 28)
    title.Position = UDim2.new(0, 8, 0, 6)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 13
    title.TextColor3 = Color3.fromRGB(255, 210, 100)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "AFK Monitor v3 (Sandaran)"
    title.Parent = frame

    local statusLbl = Instance.new("TextLabel")
    statusLbl.Size = UDim2.new(1, -16, 0, 130)
    statusLbl.Position = UDim2.new(0, 8, 0, 36)
    statusLbl.BackgroundTransparency = 1
    statusLbl.Font = Enum.Font.Gotham
    statusLbl.TextSize = 11
    statusLbl.TextColor3 = Color3.fromRGB(210, 214, 224)
    statusLbl.TextXAlignment = Enum.TextXAlignment.Left
    statusLbl.TextYAlignment = Enum.TextYAlignment.Top
    statusLbl.TextWrapped = true
    statusLbl.Text = barisStatus()
    statusLbl.Parent = frame

    local box = Instance.new("TextBox")
    box.Size = UDim2.new(1, -16, 0, 26)
    box.Position = UDim2.new(0, 8, 0, 170)
    box.BackgroundColor3 = Color3.fromRGB(42, 45, 56)
    box.BorderSizePixel = 0
    box.ClearTextOnFocus = false
    box.Font = Enum.Font.Gotham
    box.TextSize = 11
    box.TextColor3 = Color3.fromRGB(235, 235, 240)
    box.PlaceholderText = "https://discord.com/api/webhooks/..."
    box.Text = Settings.WebhookURL
    box.Parent = frame

    local function btn(text, y, callback)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(0.5, -12, 0, 30)
        b.Position = UDim2.new(0, 8, 0, y)
        b.BackgroundColor3 = Color3.fromRGB(52, 120, 246)
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamBold
        b.TextSize = 12
        b.TextColor3 = Color3.new(1, 1, 1)
        b.Text = text
        b.Parent = frame
        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, 6)
        c.Parent = b
        b.MouseButton1Click:Connect(callback)
        return b
    end

    local startBtn = btn("Mula Laporan", 206, function()
        tukarLaporan(not State.running)
    end)

    local clickBtn = btn("Auto Click", 206, function()
        tukarKlik(not State.clickEnabled)
    end)
    clickBtn.Position = UDim2.new(0.5, 4, 0, 206)

    local antiBtn = btn("Anti-AFK", 244, function()
        setAntiAfk(not Settings.AntiAFK)
    end)

    local testBtn = btn("Uji Webhook", 244, function()
        hantarEmbed("Ujian Webhook", "UI sandaran berjaya dihubungkan.", 5793266)
    end)
    testBtn.Position = UDim2.new(0.5, 4, 0, 244)

    local closeBtn = btn("Tutup UI", 282, function()
        hentiKlik()
        hentiLaporan(true)
        if State.batterySaver then
            pcall(function() RunService:Set3dRenderingEnabled(true) end)
        end
        gui:Destroy()
    end)

    local refreshBtn = btn("Muat Semula", 282, function()
        statusLbl.Text = barisStatus()
    end)
    refreshBtn.Position = UDim2.new(0.5, 4, 0, 282)

    box.FocusLost:Connect(function()
        Settings.WebhookURL = box.Text
        simpanTetapan()
        statusLbl.Text = barisStatus()
    end)

    UI.notify = function(kind, ttl, content)
        statusLbl.Text = "[" .. kind:upper() .. "] " .. ttl .. "\n" .. tostring(content or "") .. "\n\n" .. barisStatus()
    end
    UI.refresh = function()
        statusLbl.Text = barisStatus()
        startBtn.Text = State.running and "Henti Laporan" or "Mula Laporan"
        clickBtn.Text = State.clickEnabled and "Henti Klik" or "Auto Click"
        antiBtn.Text = Settings.AntiAFK and "Anti-AFK: ON" or "Anti-AFK: OFF"
        startBtn.BackgroundColor3 = State.running and Color3.fromRGB(210, 70, 70) or Color3.fromRGB(52, 120, 246)
        clickBtn.BackgroundColor3 = State.clickEnabled and Color3.fromRGB(210, 70, 70) or Color3.fromRGB(52, 120, 246)
    end
    UI.setRunning = function() end
    UI.setClicking = function() end
    UI.setAntiAfk = function(on)
        Settings.AntiAFK = on
    end
    UI.setBattery = function() end

    UI.refresh()
end

-- 7. Acara permainan
local idleConn = player.Idled:Connect(function()
    if not Settings.AntiAFK then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
    pcall(function()
        if mousemoverel then
            mousemoverel(math.random(-2, 2), math.random(-2, 2))
        end
    end)
    State.antiAfkCount = State.antiAfkCount + 1
    UI.refresh()
end)

local errorConn = GuiService.ErrorMessageChanged:Connect(function(msg)
    if msg and msg ~= "" then
        State.lastKick = tostring(msg)
        if State.running then
            hantarEmbed("Amaran Kick", "Mesej Roblox: " .. tostring(msg), 16753920)
        end
        UI.refresh()
    end
end)

-- 8. Mulakan
muatTetapan()
buatUI()

if not UI.isAlive() then
    log("GUI tidak dipasang. Skrip berhenti.")
    if idleConn then idleConn:Disconnect() end
    if errorConn then errorConn:Disconnect() end
    return
end

log("GUI dipasang (mod: " .. State.mode .. ", parent: " .. tostring(UI.gui.Parent and UI.gui.Parent.Name) .. ").")

-- Jam status: kemas kini setiap saat walaupun tiada laporan
task.spawn(function()
    while UI.isAlive() do
        pcall(UI.refresh)
        task.wait(1)
    end
    log("GUI ditutup. Semua gelung berhenti.")
    State.running = false
    State.clickEnabled = false
    State.session = State.session + 1
    State.clickSession = State.clickSession + 1
    if State.batterySaver then
        pcall(function() RunService:Set3dRenderingEnabled(true) end)
    end
    if idleConn then idleConn:Disconnect() end
    if errorConn then errorConn:Disconnect() end
end)

if Settings.AutoClick then
    tukarKlik(true)
end
