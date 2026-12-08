-- Tunggu permainan siap dimuat (penting untuk Delta Autoexecute)
if not game:IsLoaded() then
    game.Loaded:Wait()
end

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local VirtualUser = game:GetService("VirtualUser")

local player = Players.LocalPlayer or Players.PlayerAdded:Wait()
local httpRequest = (syn and syn.request) or http_request or request

-- Muat turun NextUI
local NextUI = loadstring(game:HttpGet("https://diser.me/nextui/source.lua"))()
NextUI.ConfigFolder = "AFKMonitor"

-- Pemboleh ubah keadaan
local isLoaded = false
local isRunning = false
local sessionId = 0
local masaMula = 0
local antiAfkCount = 0

local function getWebhook()
    return NextUI.Flags.WebhookURL or ""
end

local function getInterval()
    return tonumber(NextUI.Flags.IntervalMinit) or 10
end

local function isAntiAfkOn()
    if NextUI.Flags.AntiAFK == nil then return true end
    return NextUI.Flags.AntiAFK
end

local function simpanAuto()
    if isLoaded then
        pcall(function() NextUI:SaveConfig("default") end)
    end
end

local function formatMasa(saat)
    local j = math.floor(saat / 3600)
    local m = math.floor((saat % 3600) / 60)
    local s = saat % 60
    return string.format("%dj %dm %ds", j, m, s)
end

local function hantarKeDiscord(tajuk, keterangan, warna)
    local url = getWebhook()
    if url == "" or not string.find(url, "discord.com/api/webhooks") then
        NextUI:Warning("Webhook Tidak Sah", "Sila masukkan URL Discord Webhook terlebih dahulu.")
        return false
    end
    if not httpRequest then
        NextUI:Error("Tidak Disokong", "Executor tidak menyokong HTTP request.")
        return false
    end

    local tempoh = isRunning and formatMasa(os.time() - masaMula) or "0j 0m 0s"
    local statusAntiAfk = isAntiAfkOn() and ("Aktif (" .. antiAfkCount .. " kali)") or "Tidak Aktif"

    local data = {
        embeds = {{
            title = tajuk,
            description = keterangan,
            color = warna,
            fields = {
                { name = "Pemain", value = player.Name, inline = true },
                { name = "Place ID", value = tostring(game.PlaceId), inline = true },
                { name = "Tempoh AFK", value = tempoh, inline = true },
                { name = "Anti-AFK", value = statusAntiAfk, inline = true }
            },
            timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ")
        }}
    }

    local berjaya = pcall(function()
        httpRequest({
            Url = url,
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = HttpService:JSONEncode(data)
        })
    end)
    return berjaya
end

-- Bina Tetingkap NextUI
local Window = NextUI:CreateWindow({
    Title = "AFK Monitor",
    SubTitle = "Discord Webhook & Anti-AFK",
    Theme = "Dark",
    Size = Vector2.new(720, 440),
    MobileButton = "Auto"
})

-- Tab Utama
local MainTab = Window:AddTab({ Title = "Utama", Icon = "activity" })
local WebhookSec = MainTab:AddSection({ Title = "Discord Webhook", Icon = "send", Side = "Left" })
local AfkSec = MainTab:AddSection({ Title = "Anti-AFK & Status", Icon = "shield", Side = "Right" })

-- Bahagian Kiri: Webhook & Selang Masa
WebhookSec:AddTextbox({
    Title = "Webhook URL",
    Description = "Disimpan secara automatik di peranti",
    Placeholder = "https://discord.com/api/webhooks/...",
    Flag = "WebhookURL",
    Finished = false,
    Callback = function()
        simpanAuto()
    end
})

WebhookSec:AddSlider({
    Title = "Selang Laporan",
    Description = "Kekerapan laporan dihantar ke Discord",
    Min = 1,
    Max = 60,
    Default = 10,
    Increment = 1,
    Suffix = " min",
    Flag = "IntervalMinit",
    Callback = function()
        simpanAuto()
    end
})

WebhookSec:AddToggle({
    Title = "Auto-Mula Bila Masuk Game",
    Description = "Terus aktifkan laporan semasa Autoexecute",
    Style = "Switch",
    Default = false,
    Flag = "AutoStart",
    Callback = function()
        simpanAuto()
    end
})

WebhookSec:AddButton({
    Title = "Uji Webhook",
    Description = "Hantar mesej ujian ke Discord",
    Callback = function()
        if hantarKeDiscord("🔔 Ujian Webhook", "Sambungan dari Delta ke Discord berjaya!", 5793266) then
            NextUI:Success("Berjaya", "Mesej ujian telah dihantar.")
        end
    end
})

-- Bahagian Kanan: Status & Kawalan
local statusPara = AfkSec:AddParagraph({
    Title = "Status Semasa",
    Content = "Laporan: Tidak Aktif
Tempoh AFK: 0j 0m 0s
Anti-AFK Dielak: 0 kali"
})

local function kemasKiniStatus()
    local statusTxt = isRunning and ("Aktif (Setiap " .. getInterval() .. "m)") or "Tidak Aktif"
    local tempohTxt = isRunning and formatMasa(os.time() - masaMula) or "0j 0m 0s"
    statusPara:Set("Status Semasa", string.format(
        "Laporan: %s
Tempoh AFK: %s
Anti-AFK Dielak: %d kali",
        statusTxt, tempohTxt, antiAfkCount
    ))
end

AfkSec:AddToggle({
    Title = "Aktifkan Anti-AFK",
    Description = "Elak kena kick selepas 20 minit idle",
    Style = "Switch",
    Default = true,
    Flag = "AntiAFK",
    Callback = function()
        simpanAuto()
    end
})

local reportToggle = AfkSec:AddToggle({
    Title = "Mula Laporan Discord",
    Description = "Hantar laporan AFK secara berkala",
    Style = "Switch",
    Default = false,
    Callback = function(state)
        isRunning = state
        sessionId += 1
        local currentSession = sessionId

        if isRunning then
            masaMula = os.time()
            local okSend = hantarKeDiscord("🟢 AFK Bermula", "Pemantauan AFK & Anti-AFK kini aktif.", 3066993)
            if okSend then
                NextUI:Info("AFK Bermula", "Laporan dihantar setiap " .. getInterval() .. " minit.")
            end

            task.spawn(function()
                while isRunning and sessionId == currentSession and Window.Gui.Parent do
                    kemasKiniStatus()
                    task.wait(1)
                end
            end)

            task.spawn(function()
                while isRunning and sessionId == currentSession and Window.Gui.Parent do
                    task.wait(getInterval() * 60)
                    if isRunning and sessionId == currentSession and Window.Gui.Parent then
                        hantarKeDiscord("⏱️ Laporan Status AFK", "Akaun masih aktif dalam permainan.", 3447003)
                    end
                end
            end)
        else
            if masaMula > 0 then
                hantarKeDiscord("🔴 AFK Dihentikan", "Pemantauan AFK telah dihentikan.", 15158332)
            end
            kemasKiniStatus()
        end
    end
})

-- Tab Tetapan (Pengurus Konfigurasi)
local ConfigTab = Window:AddTab({ Title = "Tetapan", Icon = "settings" })
local ConfigSec = ConfigTab:AddSection({ Title = "Pengurus Konfigurasi", Icon = "save", Side = "Full" })
ConfigSec:AddConfigManager({})

-- Logik Anti-AFK & Pembersihan
local idleConn = player.Idled:Connect(function()
    if not isAntiAfkOn() then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
    antiAfkCount += 1
    kemasKiniStatus()
end)

Window.Gui.AncestryChanged:Connect(function(_, parent)
    if not parent then
        isRunning = false
        sessionId += 1
        if idleConn then idleConn:Disconnect() end
    end
end)

-- Auto-Load Konfigurasi & Auto-Mula
if NextUI:LoadConfig("default") then
    NextUI:Info("Tetapan Dipulihkan", "Konfigurasi terakhir telah dimuat.")
end
isLoaded = true
kemasKiniStatus()

if NextUI.Flags.AutoStart and getWebhook() ~= "" then
    reportToggle:Set(true)
end
