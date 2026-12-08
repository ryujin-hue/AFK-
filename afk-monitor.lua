--[[
	AFK Monitor (Delta / Android / Mobile)
	- Discord Webhook + Anti-AFK + Live Timer
	- NextUI dimuat dengan pcall + log konsol penuh
	- Fallback UI ringkas jika NextUI gagal
]]

local PREFIX = "[AFK-Monitor]"

local function log(msg)
	print(PREFIX .. " " .. tostring(msg))
end

local function logwarn(msg)
	warn(PREFIX .. " " .. tostring(msg))
end

log("Skrip dimulakan.")

-- ============================================================
-- 1. PERSEDIAAN AWAL (selamat untuk Autoexecute)
-- ============================================================
if not game:IsLoaded() then
	log("Menunggu permainan selesai dimuat...")
	local tunggu = 0
	while not game:IsLoaded() and tunggu < 60 do
		task.wait(0.25)
		tunggu = tunggu + 0.25
	end
end
log("Permainan sedia (IsLoaded = " .. tostring(game:IsLoaded()) .. ").")

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local VirtualUser = game:GetService("VirtualUser")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
while not player do
	task.wait(0.1)
	player = Players.LocalPlayer
end
log("LocalPlayer: " .. tostring(player.Name))

local httpRequest = (syn and syn.request) or (http and http.request) or http_request or request
log("HTTP request tersedia: " .. tostring(httpRequest ~= nil))

local NEXTUI_URL = "https://diser.me/nextui/source.lua"
local CONFIG_NAME = "default"
local FALLBACK_CONFIG = "AFKMonitor/fallback.json"

-- ============================================================
-- 2. KEADAAN (STATE) & UTILITI TERAS
-- ============================================================
local state = {
	running = false,
	startTime = 0,
	session = 0,
	antiAfkCount = 0,
	interval = 10,
	webhook = "",
	antiAfk = true,
	autoStart = false,
	destroyed = false,
}

-- UI hook: diisi oleh NextUI atau fallback
local ui = {
	notify = nil, -- function(kind, title, content)
	render = nil, -- function()
}

local function notify(kind, title, content)
	if ui.notify then
		pcall(ui.notify, kind, title, content)
	end
end

local function render()
	if ui.render then
		pcall(ui.render)
	end
end

local function formatTime(saat)
	local j = math.floor(saat / 3600)
	local m = math.floor((saat % 3600) / 60)
	local s = saat % 60
	return string.format("%dj %dm %ds", j, m, s)
end

local function elapsed()
	if not state.running then
		return 0
	end
	return math.max(0, os.time() - state.startTime)
end

local function isValidWebhook(url)
	if type(url) ~= "string" or url == "" then
		return false
	end
	return string.find(url, "discord.com/api/webhooks", 1, true) ~= nil
		or string.find(url, "discordapp.com/api/webhooks", 1, true) ~= nil
end

local function sendToDiscord(tajuk, keterangan, warna, senyap)
	if not isValidWebhook(state.webhook) then
		if not senyap then
			notify("Warning", "Webhook Tidak Sah", "Sila masukkan URL Discord Webhook terlebih dahulu.")
		end
		return false
	end
	if not httpRequest then
		if not senyap then
			notify("Error", "Tidak Disokong", "Executor ini tidak menyokong HTTP request.")
		end
		return false
	end

	local statusAntiAfk = state.antiAfk and ("Aktif (" .. state.antiAfkCount .. " kali)") or "Tidak Aktif"
	local data = {
		embeds = {{
			title = tajuk,
			description = keterangan,
			color = warna,
			fields = {
				{ name = "Pemain", value = tostring(player.Name), inline = true },
				{ name = "Place ID", value = tostring(game.PlaceId), inline = true },
				{ name = "Tempoh AFK", value = formatTime(elapsed()), inline = true },
				{ name = "Anti-AFK", value = statusAntiAfk, inline = true },
			},
			timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
		}},
	}

	local ok, hasil = pcall(httpRequest, {
		Url = state.webhook,
		Method = "POST",
		Headers = { ["Content-Type"] = "application/json" },
		Body = HttpService:JSONEncode(data),
	})
	if not ok then
		logwarn("HTTP request gagal: " .. tostring(hasil))
		if not senyap then
			notify("Error", "Ralat HTTP", tostring(hasil))
		end
		return false
	end
	return true
end

-- ============================================================
-- 3. SESI LAPORAN + ANTI-AFK (berkongsi semua UI)
-- ============================================================
local function startSession()
	if state.running or state.destroyed then
		return
	end
	state.running = true
	state.startTime = os.time()
	state.session = state.session + 1
	local sesi = state.session

	sendToDiscord("🟢 AFK Bermula", "Pemantauan AFK & Anti-AFK kini aktif.", 3066993, true)
	notify("Info", "AFK Bermula", "Laporan dihantar setiap " .. state.interval .. " minit.")
	render()

	task.spawn(function()
		local laporanSeterusnya = os.clock() + (state.interval * 60)
		while state.running and state.session == sesi and not state.destroyed do
			render()
			if os.clock() >= laporanSeterusnya then
				sendToDiscord("⏱️ Laporan Status AFK", "Akaun masih aktif dalam permainan.", 3447003, true)
				laporanSeterusnya = os.clock() + (state.interval * 60)
			end
			task.wait(1)
		end
	end)
end

local function stopSession(hantarLaporan)
	if not state.running then
		render()
		return
	end
	state.running = false
	state.session = state.session + 1
	if hantarLaporan and state.startTime > 0 then
		sendToDiscord("🔴 AFK Dihentikan", "Pemantauan AFK telah dihentikan.", 15158332, true)
	end
	render()
end

local idleConn = nil

local function ensureIdleConnection()
	if idleConn and idleConn.Connected then
		return
	end
	idleConn = player.Idled:Connect(function()
		if not state.antiAfk then
			return
		end
		local ok = pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
		if ok then
			state.antiAfkCount = state.antiAfkCount + 1
			log("Anti-AFK dielak (" .. state.antiAfkCount .. " kali).")
		else
			logwarn("Anti-AFK gagal dijalankan.")
		end
		render()
	end)
	log("Anti-AFK disambungkan.")
end

local function shutdown()
	log("UI dimusnahkan - membersihkan sambungan.")
	state.destroyed = true
	stopSession(false)
	if idleConn then
		pcall(function()
			idleConn:Disconnect()
		end)
		idleConn = nil
	end
end

-- ============================================================
-- 4. PEMASANGAN GUI (gethui -> CoreGui -> PlayerGui)
-- ============================================================
local function parentGui(gui)
	local candidates = {}

	local okHui, hui = pcall(function()
		return gethui and gethui() or nil
	end)
	if okHui and hui then
		table.insert(candidates, hui)
	end
	-- PlayerGui didahulukan daripada CoreGui: lebih terjamin kelihatan pada Delta
	table.insert(candidates, player:WaitForChild("PlayerGui", 10))
	table.insert(candidates, game:GetService("CoreGui"))
	for _, parent in ipairs(candidates) do
		if parent then
			local ok = pcall(function()
				gui.Parent = parent
			end)
			if ok and gui.Parent then
				log("GUI dipasang ke: " .. tostring(parent.Name))
				return true
			end
		end
	end
	logwarn("Semua cubaan memasang GUI gagal.")
	return false
end

local function hookGuiLifecycle(gui)
	local sudahTutup = false
	local function tutup()
		if sudahTutup then
			return
		end
		sudahTutup = true
		shutdown()
	end
	pcall(function()
		gui.Destroying:Connect(tutup)
	end)
	pcall(function()
		gui.AncestryChanged:Connect(function(_, parent)
			if not parent then
				tutup()
			end
		end)
	end)
end

-- ============================================================
-- 5. MUAT TURUN & LANCAR NextUI (pcall + log berperingkat)
-- ============================================================
local function httpGet(url)
	local ok, body = pcall(function()
		return game:HttpGet(url, true)
	end)
	if ok and type(body) == "string" and #body > 0 then
		return body
	end
	ok, body = pcall(function()
		return game:HttpGet(url)
	end)
	if ok and type(body) == "string" and #body > 0 then
		return body
	end
	return nil, tostring(body)
end

local function loadNextUI()
	log("Memuat turun NextUI: " .. NEXTUI_URL)
	local sumber, ralat = httpGet(NEXTUI_URL)
	if not sumber then
		return nil, "Muat turun gagal (" .. tostring(ralat) .. ")"
	end
	log("NextUI dimuat turun: " .. #sumber .. " bait.")
	if #sumber < 1000 or not string.find(sumber, "NextUI", 1, true) then
		return nil, "Kandungan tidak sah (bukan sumber NextUI)."
	end

	local chunk, err = loadstring(sumber, "=NextUI")
	if not chunk then
		return nil, "Ralat sintaks: " .. tostring(err)
	end
	log("Sumber NextUI berjaya dikompil.")

	local ok, lib = pcall(chunk)
	if not ok then
		return nil, "Ralat laksana: " .. tostring(lib)
	end
	if type(lib) ~= "table" or type(lib.CreateWindow) ~= "function" then
		return nil, "Perpustakaan tidak sah (CreateWindow tiada)."
	end
	log("NextUI v" .. tostring(lib.Version or "?") .. " sedia digunakan.")
	return lib
end

-- ============================================================
-- 6. UI UTAMA (NextUI)
-- ============================================================
local isConfigReady = false
local saveConfig -- diisytiharkan awal; digunakan oleh callback di bawah

local function syncFromFlags(NextUI)
	local f = NextUI.Flags or {}
	state.webhook = tostring(f.WebhookURL or "")
	local iv = tonumber(f.IntervalMinit) or 10
	if iv < 1 then
		iv = 1
	elseif iv > 60 then
		iv = 60
	end
	state.interval = iv
	state.antiAfk = f.AntiAFK ~= false
	state.autoStart = f.AutoStart == true

	-- Tulis semula nilai yang telah dinormalisasi supaya konsisten
	f.WebhookURL = state.webhook
	f.IntervalMinit = state.interval
	f.AntiAFK = state.antiAfk
	f.AutoStart = state.autoStart

	log(string.format(
		"Flags disegerakkan: webhook=%s interval=%d antiAfk=%s autoStart=%s",
		state.webhook ~= "" and "ada" or "kosong",
		state.interval,
		tostring(state.antiAfk),
		tostring(state.autoStart)
	))
end

local function mountNextUI()
	state.destroyed = false
	isConfigReady = false
	local NextUI, ralat = loadNextUI()
	if not NextUI then
		return nil, ralat
	end

	NextUI.ConfigFolder = "AFKMonitor"

	local okCreate, Window = pcall(function()
		return NextUI:CreateWindow({
			Title = "AFK Monitor",
			SubTitle = "Discord Webhook & Anti-AFK",
			Theme = "Dark",
			Size = Vector2.new(620, 420),
			MobileButton = true, -- Android: papu butang toggle walau KeyboardEnabled = true
		})
	end)
	if not okCreate or type(Window) ~= "table" or not Window.Gui then
		return nil, "CreateWindow gagal: " .. tostring(Window)
	end
	log("Tetingkap NextUI dicipta.")

	-- Pastikan GUI benar-benar terpasang (Delta kadang-kadang senyap gagal)
	local gui = Window.Gui
	local coreGui = game:GetService("CoreGui")
	if gui.Parent == coreGui and not (syn and syn.protect_gui) then
		logwarn("GUI berada di CoreGui tanpa protect_gui - memindahkan ke parent selamat.")
		parentGui(gui)
	end
	if not gui.Parent then
		logwarn("GUI tidak mempunyai parent - cuba memasang semula.")
		if not parentGui(gui) then
			pcall(function()
				gui:Destroy()
			end)
			return nil, "Tidak dapat memasang GUI ke gethui/CoreGui/PlayerGui."
		end
	end
	hookGuiLifecycle(gui)

	-- Tab & kawalan
	local okBuild, buildErr = pcall(function()
		local MainTab = Window:AddTab({ Title = "Utama", Icon = "activity" })
		local WebhookSec = MainTab:AddSection({ Title = "Discord Webhook", Icon = "send", Side = "Left" })
		local AfkSec = MainTab:AddSection({ Title = "Anti-AFK & Status", Icon = "shield", Side = "Right" })

		local webhookBox = WebhookSec:AddTextbox({
			Title = "Webhook URL",
			Description = "Disimpan secara automatik di peranti",
			Placeholder = "https://discord.com/api/webhooks/...",
			Flag = "WebhookURL",
			Finished = false,
			Callback = function(value)
				state.webhook = tostring(value or "")
				saveConfig()
			end,
		})

		local intervalSlider = WebhookSec:AddSlider({
			Title = "Selang Laporan",
			Description = "Kekerapan laporan dihantar ke Discord",
			Min = 1,
			Max = 60,
			Default = 10,
			Increment = 1,
			Suffix = " min",
			Flag = "IntervalMinit",
			Callback = function()
				syncFromFlags(NextUI)
				saveConfig()
				render()
			end,
		})

		WebhookSec:AddToggle({
			Title = "Auto-Mula Bila Masuk Game",
			Description = "Terus aktifkan laporan semasa Autoexecute",
			Style = "Switch",
			Default = false,
			Flag = "AutoStart",
			Callback = function(value)
				state.autoStart = value == true
				saveConfig()
			end,
		})

		WebhookSec:AddButton({
			Title = "Uji Webhook",
			Description = "Hantar mesej ujian ke Discord",
			Callback = function()
				if sendToDiscord("🔔 Ujian Webhook", "Sambungan dari Delta ke Discord berjaya!", 5793266) then
					notify("Success", "Berjaya", "Mesej ujian telah dihantar.")
				end
			end,
		})

		local statusPara = AfkSec:AddParagraph({
			Title = "Status Semasa",
			Content = "Laporan: Tidak Aktif\nTempoh AFK: 0j 0m 0s\nAnti-AFK Dielak: 0 kali",
		})

		local antiAfkToggle = AfkSec:AddToggle({
			Title = "Aktifkan Anti-AFK",
			Description = "Elak kena kick selepas 20 minit idle",
			Style = "Switch",
			Default = true,
			Flag = "AntiAFK",
			Callback = function(value)
				state.antiAfk = value == true
				saveConfig()
				render()
			end,
		})

		local reportToggle = AfkSec:AddToggle({
			Title = "Mula Laporan Discord",
			Description = "Hantar laporan AFK secara berkala",
			Style = "Switch",
			Default = false,
			Callback = function(value)
				if value then
					startSession()
				else
					stopSession(true)
				end
			end,
		})

		local ConfigTab = Window:AddTab({ Title = "Tetapan", Icon = "settings" })
		local ConfigSec = ConfigTab:AddSection({ Title = "Pengurus Konfigurasi", Icon = "save", Side = "Full" })
		ConfigSec:AddConfigManager({})

		ui.notify = function(kind, tajuk, kandungan)
			local fn = NextUI[kind] or NextUI.Info
			if type(fn) == "function" then
				fn(NextUI, tajuk, kandungan)
			end
		end

		-- Auto-load konfigurasi (dijaga pcall)
		if type(NextUI.LoadConfig) == "function" and readfile and isfile then
			local okLoad, hasil = pcall(function()
				return NextUI:LoadConfig(CONFIG_NAME)
			end)
			if not okLoad then
				logwarn("LoadConfig gagal: " .. tostring(hasil))
			elseif hasil then
				log("Konfigurasi '" .. CONFIG_NAME .. "' dimuat.")
				notify("Info", "Tetapan Dipulihkan", "Konfigurasi terakhir telah dimuat.")
			else
				log("Tiada konfigurasi disimpan lagi.")
			end
		else
			log("Auto-load tidak disokong executor ini.")
		end

		syncFromFlags(NextUI)

		-- Paparkan nilai yang dimuat pada kawalan
		pcall(function()
			webhookBox:Set(state.webhook)
		end)
		pcall(function()
			intervalSlider:Set(state.interval, true)
		end)
		pcall(function()
			antiAfkToggle:Set(state.antiAfk, true)
		end)

		isConfigReady = true

		ui.render = function()
			local statusTxt = state.running and ("Aktif (Setiap " .. state.interval .. "m)") or "Tidak Aktif"
			pcall(function()
				statusPara:Set("Status Semasa", string.format(
					"Laporan: %s\nTempoh AFK: %s\nAnti-AFK Dielak: %d kali",
					statusTxt, formatTime(elapsed()), state.antiAfkCount
				))
			end)
		end

		-- Auto-Start selepas konfigurasi dimuat
		if state.autoStart and isValidWebhook(state.webhook) then
			log("Auto-Start diaktifkan.")
			pcall(function()
				reportToggle:Set(true)
			end)
			if not state.running then
				startSession()
			end
		end

	end)

	if not okBuild then
		logwarn("Pembinaan kawalan UI gagal: " .. tostring(buildErr))
		pcall(function()
			gui:Destroy()
		end)
		return nil, "Kawalan UI gagal dibina: " .. tostring(buildErr)
	end

	render()
	ensureIdleConnection()

	-- NextUI memainkan intro ~6 saat dan hanya memaparkan tetingkap jika
	-- gui.Parent masih wujud. Paksa paparan jika intro terlalu lama.
	task.spawn(function()
		local mula = os.clock()
		while Window._intro and (os.clock() - mula) < 12 and gui.Parent do
			task.wait(0.1)
		end
		if Window._intro then
			logwarn("Intro NextUI terlalu lama - memaksa paparan tetingkap.")
			Window._queued = true
			Window._intro = nil
		end
		if not gui.Parent then
			return
		end
		pcall(function()
			Window:Toggle(true)
		end)
		pcall(function()
			if Window._main then
				Window._main.Visible = true
			end
			Window.Visible = true
			if Window.MobileButton then
				Window.MobileButton.Visible = true
			end
		end)
		log("Tetingkap NextUI dipaparkan (Visible=" .. tostring(Window.Visible) .. ").")
	end)

	return Window
end

-- ============================================================
-- 7. FALLBACK UI (jika NextUI gagal dimuat)
-- ============================================================
local function saveFallbackConfig()
	local ok = pcall(function()
		if makefolder and isfolder and not isfolder("AFKMonitor") then
			makefolder("AFKMonitor")
		end
		writefile(FALLBACK_CONFIG, HttpService:JSONEncode({
			WebhookURL = state.webhook,
			IntervalMinit = state.interval,
			AntiAFK = state.antiAfk,
			AutoStart = state.autoStart,
		}))
	end)
	if not ok then
		logwarn("Simpan konfigurasi fallback gagal.")
	end
end

local function loadFallbackConfig()
	if not (readfile and isfile) then
		return
	end
	local ok, data = pcall(function()
		if not isfile(FALLBACK_CONFIG) then
			return nil
		end
		return HttpService:JSONDecode(readfile(FALLBACK_CONFIG))
	end)
	if ok and type(data) == "table" then
		state.webhook = tostring(data.WebhookURL or "")
		local iv = tonumber(data.IntervalMinit) or 10
		state.interval = math.clamp(iv, 1, 60)
		state.antiAfk = data.AntiAFK ~= false
		state.autoStart = data.AutoStart == true
		log("Konfigurasi fallback dimuat.")
	end
end

local function buildFallback(reason)
	state.destroyed = false
	loadFallbackConfig()

	local gui = Instance.new("ScreenGui")
	gui.Name = "AFKMonitorFallback"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 2147483647
	gui.IgnoreGuiInset = true
	pcall(function()
		if syn and syn.protect_gui then
			syn.protect_gui(gui)
		end
	end)
	if not parentGui(gui) then
		pcall(function()
			gui.Parent = player:WaitForChild("PlayerGui")
		end)
	end
	hookGuiLifecycle(gui)

	local main = Instance.new("Frame")
	main.Name = "Main"
	main.Size = UDim2.fromOffset(330, 400)
	main.Position = UDim2.new(0.5, -165, 0.5, -200)
	main.BackgroundColor3 = Color3.fromRGB(24, 24, 28)
	main.BorderSizePixel = 0
	main.Active = true
	main.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = main

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(60, 60, 70)
	stroke.Thickness = 1
	stroke.Parent = main

	local header = Instance.new("Frame")
	header.Size = UDim2.new(1, 0, 0, 44)
	header.BackgroundColor3 = Color3.fromRGB(32, 32, 38)
	header.BorderSizePixel = 0
	header.Parent = main
	local headerCorner = Instance.new("UICorner")
	headerCorner.CornerRadius = UDim.new(0, 10)
	headerCorner.Parent = header

	local title = Instance.new("TextLabel")
	title.Position = UDim2.fromOffset(14, 6)
	title.Size = UDim2.new(1, -50, 0, 18)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 14
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Color3.fromRGB(240, 240, 245)
	title.Text = "AFK Monitor"
	title.Parent = header

	local sub = Instance.new("TextLabel")
	sub.Position = UDim2.fromOffset(14, 23)
	sub.Size = UDim2.new(1, -50, 0, 14)
	sub.BackgroundTransparency = 1
	sub.Font = Enum.Font.Gotham
	sub.TextSize = 11
	sub.TextXAlignment = Enum.TextXAlignment.Left
	sub.TextColor3 = Color3.fromRGB(150, 150, 160)
	sub.Text = "Mod ringkas (NextUI gagal dimuat)"
	sub.Parent = header

	local close = Instance.new("TextButton")
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, -10, 0, 12)
	close.Size = UDim2.fromOffset(22, 22)
	close.BackgroundColor3 = Color3.fromRGB(60, 60, 70)
	close.Text = "X"
	close.Font = Enum.Font.GothamBold
	close.TextSize = 12
	close.TextColor3 = Color3.fromRGB(240, 240, 245)
	close.AutoButtonColor = true
	close.Parent = header
	local closeCorner = Instance.new("UICorner")
	closeCorner.CornerRadius = UDim.new(0, 6)
	closeCorner.Parent = close
	close.MouseButton1Click:Connect(function()
		gui:Destroy()
	end)

	local reasonLabel = Instance.new("TextLabel")
	reasonLabel.Position = UDim2.fromOffset(14, 52)
	reasonLabel.Size = UDim2.new(1, -28, 0, 46)
	reasonLabel.BackgroundTransparency = 1
	reasonLabel.Font = Enum.Font.Gotham
	reasonLabel.TextSize = 11
	reasonLabel.TextWrapped = true
	reasonLabel.TextYAlignment = Enum.TextYAlignment.Top
	reasonLabel.TextXAlignment = Enum.TextXAlignment.Left
	reasonLabel.TextColor3 = Color3.fromRGB(255, 150, 150)
	reasonLabel.Text = "Punca: " .. tostring(reason or "tidak diketahui")
	reasonLabel.Parent = main

	local statusLabel = Instance.new("TextLabel")
	statusLabel.Position = UDim2.fromOffset(14, 104)
	statusLabel.Size = UDim2.new(1, -28, 0, 48)
	statusLabel.BackgroundColor3 = Color3.fromRGB(32, 32, 38)
	statusLabel.BorderSizePixel = 0
	statusLabel.Font = Enum.Font.Gotham
	statusLabel.TextSize = 12
	statusLabel.TextWrapped = true
	statusLabel.TextXAlignment = Enum.TextXAlignment.Left
	statusLabel.TextColor3 = Color3.fromRGB(220, 220, 230)
	statusLabel.Text = "Status: Tidak Aktif"
	statusLabel.Parent = main
	local statusCorner = Instance.new("UICorner")
	statusCorner.CornerRadius = UDim.new(0, 6)
	statusCorner.Parent = statusLabel

	local webhookBox = Instance.new("TextBox")
	webhookBox.Position = UDim2.fromOffset(14, 160)
	webhookBox.Size = UDim2.new(1, -28, 0, 30)
	webhookBox.BackgroundColor3 = Color3.fromRGB(32, 32, 38)
	webhookBox.BorderSizePixel = 0
	webhookBox.Font = Enum.Font.Gotham
	webhookBox.TextSize = 11
	webhookBox.TextXAlignment = Enum.TextXAlignment.Left
	webhookBox.TextColor3 = Color3.fromRGB(235, 235, 240)
	webhookBox.PlaceholderText = "URL Discord Webhook"
	webhookBox.PlaceholderColor3 = Color3.fromRGB(130, 130, 140)
	webhookBox.Text = state.webhook
	webhookBox.ClearTextOnFocus = false
	webhookBox.Parent = main
	local webhookCorner = Instance.new("UICorner")
	webhookCorner.CornerRadius = UDim.new(0, 6)
	webhookCorner.Parent = webhookBox

	local intervalBox = Instance.new("TextBox")
	intervalBox.Position = UDim2.fromOffset(14, 196)
	intervalBox.Size = UDim2.fromOffset(80, 30)
	intervalBox.BackgroundColor3 = Color3.fromRGB(32, 32, 38)
	intervalBox.BorderSizePixel = 0
	intervalBox.Font = Enum.Font.Gotham
	intervalBox.TextSize = 12
	intervalBox.TextColor3 = Color3.fromRGB(235, 235, 240)
	intervalBox.Text = tostring(state.interval)
	intervalBox.PlaceholderText = "minit"
	intervalBox.ClearTextOnFocus = false
	intervalBox.Parent = main
	local intervalCorner = Instance.new("UICorner")
	intervalCorner.CornerRadius = UDim.new(0, 6)
	intervalCorner.Parent = intervalBox

	local intervalLabel = Instance.new("TextLabel")
	intervalLabel.Position = UDim2.fromOffset(102, 196)
	intervalLabel.Size = UDim2.new(1, -116, 0, 30)
	intervalLabel.BackgroundTransparency = 1
	intervalLabel.Font = Enum.Font.Gotham
	intervalLabel.TextSize = 11
	intervalLabel.TextXAlignment = Enum.TextXAlignment.Left
	intervalLabel.TextColor3 = Color3.fromRGB(150, 150, 160)
	intervalLabel.Text = "Selang laporan (1-60 minit)"
	intervalLabel.Parent = main

	local function makeButton(text, x, y, w, h, warna)
		local btn = Instance.new("TextButton")
		btn.Position = UDim2.fromOffset(x, y)
		btn.Size = UDim2.fromOffset(w, h)
		btn.BackgroundColor3 = warna
		btn.BorderSizePixel = 0
		btn.Font = Enum.Font.GothamBold
		btn.TextSize = 12
		btn.TextColor3 = Color3.fromRGB(240, 240, 245)
		btn.Text = text
		btn.AutoButtonColor = true
		btn.Parent = main
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 6)
		c.Parent = btn
		return btn
	end

	local startBtn = makeButton("Mula Laporan", 14, 236, 145, 32, Color3.fromRGB(60, 130, 90))
	local afkBtn = makeButton("Anti-AFK: Aktif", 171, 236, 145, 32, Color3.fromRGB(70, 70, 82))
	local testBtn = makeButton("Uji Webhook", 14, 276, 145, 32, Color3.fromRGB(70, 70, 82))
	local retryBtn = makeButton("Muat NextUI Semula", 171, 276, 145, 32, Color3.fromRGB(70, 70, 82))

	local logLabel = Instance.new("TextLabel")
	logLabel.Position = UDim2.fromOffset(14, 320)
	logLabel.Size = UDim2.new(1, -28, 0, 66)
	logLabel.BackgroundTransparency = 1
	logLabel.Font = Enum.Font.Gotham
	logLabel.TextSize = 11
	logLabel.TextWrapped = true
	logLabel.TextXAlignment = Enum.TextXAlignment.Left
	logLabel.TextYAlignment = Enum.TextYAlignment.Top
	logLabel.TextColor3 = Color3.fromRGB(150, 150, 160)
	logLabel.Text = "Sedia. Masukkan webhook untuk mula."
	logLabel.Parent = main

	-- Dragging (mobile + desktop)
	local dragging, dragInput, dragStart, startPos = false, nil, nil, nil
	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = main.Position
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
				end
			end)
		end
	end)
	header.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			dragInput = input
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and input == dragInput and dragStart and startPos then
			local delta = input.Position - dragStart
			main.Position = UDim2.new(
				startPos.X.Scale,
				startPos.X.Offset + delta.X,
				startPos.Y.Scale,
				startPos.Y.Offset + delta.Y
			)
		end
	end)

	webhookBox.FocusLost:Connect(function()
		state.webhook = webhookBox.Text
		saveFallbackConfig()
		logLabel.Text = "Webhook disimpan."
	end)

	intervalBox.FocusLost:Connect(function()
		local iv = tonumber(intervalBox.Text) or state.interval
		state.interval = math.clamp(iv, 1, 60)
		intervalBox.Text = tostring(state.interval)
		saveFallbackConfig()
		render()
	end)

	startBtn.MouseButton1Click:Connect(function()
		if state.running then
			stopSession(true)
		else
			state.webhook = webhookBox.Text
			if not isValidWebhook(state.webhook) then
				logLabel.Text = "Webhook tidak sah - isi URL Discord dahulu."
				return
			end
			saveFallbackConfig()
			startSession()
		end
	end)

	afkBtn.MouseButton1Click:Connect(function()
		state.antiAfk = not state.antiAfk
		saveFallbackConfig()
		render()
	end)

	testBtn.MouseButton1Click:Connect(function()
		state.webhook = webhookBox.Text
		if sendToDiscord("🔔 Ujian Webhook", "Sambungan dari Delta ke Discord berjaya!", 5793266, false) then
			logLabel.Text = "Mesej ujian dihantar."
		end
	end)

	retryBtn.MouseButton1Click:Connect(function()
		logLabel.Text = "Cuba memuat NextUI semula..."
		stopSession(false)
		pcall(function()
			gui:Destroy()
		end)
		task.defer(function()
			local win, err = mountNextUI()
			if not win then
				buildFallback(err or "NextUI masih gagal dimuat")
			end
		end)
	end)

	ui.notify = function(kind, tajuk, kandungan)
		logLabel.Text = tostring(tajuk) .. ": " .. tostring(kandungan)
	end

	ui.render = function()
		local statusTxt = state.running and "Aktif" or "Tidak Aktif"
		statusLabel.Text = string.format(
			"Status: %s | Tempoh: %s\nAnti-AFK dielak: %d kali | Selang: %d min",
			statusTxt, formatTime(elapsed()), state.antiAfkCount, state.interval
		)
		startBtn.Text = state.running and "Henti Laporan" or "Mula Laporan"
		startBtn.BackgroundColor3 = state.running and Color3.fromRGB(140, 60, 60) or Color3.fromRGB(60, 130, 90)
		afkBtn.Text = state.antiAfk and "Anti-AFK: Aktif" or "Anti-AFK: Mati"
	end

	ensureIdleConnection()
	render()

	if state.autoStart and isValidWebhook(state.webhook) then
		log("Auto-Start (fallback) diaktifkan.")
		startSession()
	end

	log("Fallback UI dipaparkan.")
	return gui
end

-- ============================================================
-- 8. PERSISTENSI KONFIGURASI (NextUI)
-- ============================================================
saveConfig = function()
	if not isConfigReady then
		return
	end
	local NextUI = (getgenv and getgenv().NextUI) or nil
	if not NextUI then
		return
	end
	-- Pastikan flag mencerminkan state semasa sebelum menulis ke fail
	local f = NextUI.Flags
	if type(f) == "table" then
		f.WebhookURL = state.webhook
		f.IntervalMinit = state.interval
		f.AntiAFK = state.antiAfk
		f.AutoStart = state.autoStart
	end
	local ok, hasil = pcall(function()
		return NextUI:SaveConfig(CONFIG_NAME)
	end)
	if not ok then
		logwarn("SaveConfig gagal: " .. tostring(hasil))
	end
end

-- ============================================================
-- 9. MULA
-- ============================================================
state.destroyed = false
local okMount, window, ralat = pcall(function()
	local win, err = mountNextUI()
	return win, err
end)

if not okMount then
	ralat = tostring(window)
	window = nil
	logwarn("Ralat semasa memasang NextUI: " .. tostring(ralat))
end

if not window then
	logwarn("NextUI tidak dapat digunakan: " .. tostring(ralat))
	buildFallback(ralat or "tidak diketahui")
else
	log("AFK Monitor sedia digunakan.")
end
