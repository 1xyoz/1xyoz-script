--[[
	RuneHub - 룬테리아 RPG [사막 업데이트!!]
	PlaceId 136684640112902 / GameId 7795923282
	측정 빌드: placeVersion 7100, Delta 1.0.747.1486, 2026-12-01

	게임 연동 근거 (모두 위 빌드에서 실측)
	- 네트워크: ReplicatedStorage.Blink.Client (require 가능, 함수형 API)
	- 데이터: PlayerGui.__PlayerData.<UserId> (Stats, Items, Quests, Points, Attributes ...)
	- 공격: 장착한 Tool:Activate() -> 게임 자체 Melee 스크립트가 히트박스 판정 후 DamageEntity 전송
	        (DamageEntity 직접 호출은 서버가 스윙 쿨다운으로 막음)
	- 스킬: CustomCAS 바인드 + VirtualInputManager 키 입력
	- 퀘스트: QuestStart.Invoke(이름) / TalkToNPC.Fire(NPC) / QuestComplete.Invoke(이름), NPC 근처 필요
	- 스탯: AllocatePoints.Invoke(스탯, 개수)
	- 장비: Humanoid:EquipTool / EquipArmor.Invoke(이름) / EquipAccessory.Invoke(이름, 슬롯)
	- 매크로 검사: PlayerGui.__MacroCheck 의 Code 속성으로 감지만 함 (입력은 사람이 직접)
	- 잠수 이동: 15분 입력 없음 -> AFK 장소로 텔레포트 (입력 이벤트로 리셋됨)
]]

local PLACE_ID = 136684640112902
local MEASURED_PLACE_VERSION = 7100

local genv = (getgenv and getgenv()) or _G
if genv.RuneHub and type(genv.RuneHub.Unload) == "function" then
	pcall(genv.RuneHub.Unload)
end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local Lighting = game:GetService("Lighting")
local CollectionService = game:GetService("CollectionService")
local VIM = (function()
	local ok, s = pcall(function() return game:GetService("VirtualInputManager") end)
	return ok and s or nil
end)()
local VirtualUser = (function()
	local ok, s = pcall(function() return game:GetService("VirtualUser") end)
	return ok and s or nil
end)()

local LP = Players.LocalPlayer

if game.PlaceId ~= PLACE_ID then
	warn("[RuneHub] 다른 게임입니다. PlaceId " .. game.PlaceId .. " (대상 " .. PLACE_ID .. ")")
	return
end
local buildWarning = nil
if game.PlaceVersion ~= MEASURED_PLACE_VERSION then
	buildWarning = ("빌드 변경됨: placeVersion %d (측정 %d). 일부 기능이 안 될 수 있음"):format(game.PlaceVersion, MEASURED_PLACE_VERSION)
	warn("[RuneHub] " .. buildWarning)
end

---------------------------------------------------------------------
-- 게임 모듈 연결
---------------------------------------------------------------------
local function safeRequire(inst)
	if not inst then return nil end
	local ok, m = pcall(require, inst)
	if ok then return m end
	return nil
end

local Net = safeRequire(RS:WaitForChild("Blink", 15) and RS.Blink:WaitForChild("Client", 15))
if type(Net) ~= "table" then
	warn("[RuneHub] Blink.Client 를 불러오지 못함. 중단")
	return
end

local Remote = {}
local RemoteKind = {}
local missingRemotes = {}
do
	local REMOTE_SPEC = {
		DamageEntity = "Fire", TalkToNPC = "Fire", QuestStart = "Invoke", QuestComplete = "Invoke",
		AllocatePoints = "Invoke", EquipArmor = "Invoke", EquipAccessory = "Invoke", BuyItem = "Invoke",
		RedeemCode = "Invoke", ClaimIndexReward = "Invoke", ClaimMobIndexReward = "Invoke",
		HotbarItemChanged = "Fire", CraftItem = "Invoke",
	}
	for name, kind in pairs(REMOTE_SPEC) do
		local ev = Net[name]
		if type(ev) == "table" and type(ev[kind]) == "function" then
			Remote[name] = ev[kind]
			RemoteKind[name] = kind
		else
			table.insert(missingRemotes, name)
		end
	end
end
if #missingRemotes > 0 then
	warn("[RuneHub] 없는 리모트: " .. table.concat(missingRemotes, ", "))
end

-- RemoteFunction(Invoke) 은 서버가 처리할 게 없으면 아예 응답을 안 하는 경우가 있다.
-- 실측: ClaimIndexReward, ClaimMobIndexReward, 완료 조건이 안 된 QuestComplete 가 12초 넘게 무응답.
-- 그 자리에서 기다리면 호출한 흐름이 영구히 멈추므로 Invoke 는 전부 제한 시간을 둔다.
local REMOTE_TIMEOUT = 5
local function callRemote(name, ...)
	local f = Remote[name]
	if not f then return false, "missing " .. name end
	if RemoteKind[name] ~= "Invoke" then return pcall(f, ...) end
	local args = table.pack(...)
	local done, ok, res, extra = false, false, nil, nil
	task.spawn(function()
		local a, b, c = pcall(f, table.unpack(args, 1, args.n))
		ok, res, extra = a, b, c
		done = true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < REMOTE_TIMEOUT do task.wait(0.05) end
	if not done then return false, "timeout" end
	return ok, res, extra
end

-- 응답을 기다릴 필요가 없는 호출 (도감 보상 등) 은 던져만 둔다
local function callRemoteAsync(name, ...)
	local args = table.pack(...)
	task.spawn(function() callRemote(name, table.unpack(args, 1, args.n)) end)
end

local PlayerGui = LP:WaitForChild("PlayerGui")
local DataRoot = PlayerGui:WaitForChild("__PlayerData", 30)
DataRoot = DataRoot and DataRoot:WaitForChild(tostring(LP.UserId), 30)
if not DataRoot then
	warn("[RuneHub] 플레이어 데이터 폴더를 찾지 못함. 중단")
	return
end

local Shared = RS:WaitForChild("Modules"):WaitForChild("Shared")
local QuestLib = safeRequire(Shared:FindFirstChild("QuestLibrary"))
local XPCurve = safeRequire(Shared:FindFirstChild("XPCurve"))
local Content = safeRequire(Shared:FindFirstChild("ContentLibrary"))
local GameConfig = safeRequire(RS:FindFirstChild("GameConfig"))
local CAS = safeRequire(RS.Modules:FindFirstChild("Client") and RS.Modules.Client:FindFirstChild("CustomCAS"))

local MobsFolder = workspace:WaitForChild("Mobs", 15)
local NPCFolder = workspace:FindFirstChild("NPCs")
local TeleportsFolder = workspace:FindFirstChild("Teleports")

---------------------------------------------------------------------
-- 정리용
---------------------------------------------------------------------
local Hub = { Running = true, Conns = {}, Cleanup = {}, Lock = 0 }

-- 퀘스트, 상점처럼 순간이동이 필요한 작업 중에는 사냥 루프가 위치를 덮어쓰지 않게 잠금
local function withLock(fn, ...)
	Hub.Lock += 1
	local res = table.pack(pcall(fn, ...))
	Hub.Lock -= 1
	if not res[1] then warn("[RuneHub] " .. tostring(res[2])) return nil end
	return table.unpack(res, 2, res.n)
end
genv.RuneHub = Hub

local function bind(conn)
	table.insert(Hub.Conns, conn)
	return conn
end

---------------------------------------------------------------------
-- 데이터 접근
---------------------------------------------------------------------
local function dval(path)
	local node = DataRoot
	for part in string.gmatch(path, "[^%.]+") do
		node = node and node:FindFirstChild(part)
	end
	if node and node:IsA("ValueBase") then return node.Value end
	return nil
end

local function myLevel() return tonumber(dval("Stats.Level")) or 1 end
local function myXP() return tonumber(dval("Stats.XP")) or 0 end
local function myGold() return tonumber(dval("Stats.Gold")) or 0 end
local function myKills() return tonumber(dval("Stats.Kills")) or 0 end
local function myPoints() return tonumber(dval("Points")) or 0 end

local function xpNeed(level)
	if XPCurve and type(XPCurve.Level) == "function" then
		local ok, v = pcall(XPCurve.Level, level)
		if ok and type(v) == "number" then return v end
	end
	return nil
end

local function ownedItems(category)
	local folder = DataRoot:FindFirstChild("Items")
	folder = folder and folder:FindFirstChild(category)
	local out = {}
	if folder then
		for _, v in ipairs(folder:GetChildren()) do
			if v:IsA("ValueBase") and (tonumber(v.Value) or 0) > 0 then
				out[v.Name] = tonumber(v.Value)
			end
		end
	end
	return out
end

local function contentCfg(category, name)
	if type(Content) ~= "table" then return nil end
	local cat = rawget(Content, category)
	local e = type(cat) == "table" and cat[name]
	return type(e) == "table" and type(e.Config) == "table" and e.Config or nil
end

---------------------------------------------------------------------
-- 캐릭터
---------------------------------------------------------------------
local function getChar() return LP.Character end
local function getHum()
	local c = getChar()
	return c and c:FindFirstChildOfClass("Humanoid")
end
local function getRoot()
	local c = getChar()
	return c and c:FindFirstChild("HumanoidRootPart")
end
local function isAlive()
	local h = getHum()
	return h ~= nil and h.Health > 0 and getRoot() ~= nil
end
local function hpPercent()
	local h = getHum()
	if not h or h.MaxHealth <= 0 then return 0 end
	return h.Health / h.MaxHealth * 100
end

local function finiteVec(v)
	return v.X == v.X and v.Y == v.Y and v.Z == v.Z and math.abs(v.X) < 1e6 and math.abs(v.Y) < 1e6 and math.abs(v.Z) < 1e6
end

local function teleport(target)
	local r = getRoot()
	if not r then return false end
	local cf = typeof(target) == "Vector3" and CFrame.new(target) or target
	if typeof(cf) ~= "CFrame" or not finiteVec(cf.Position) then return false end
	if (cf.Position - r.Position).Magnitude > 300 then
		local pos = cf.Position
		task.spawn(pcall, function() LP:RequestStreamAroundAsync(pos, 3) end)
	end
	Hub.HoldCF = nil
	r.CFrame = cf
	r.AssemblyLinearVelocity = Vector3.zero
	r.AssemblyAngularVelocity = Vector3.zero
	return true
end

---------------------------------------------------------------------
-- 몹 정보 (ReplicatedStorage.MobPublic JSON)
---------------------------------------------------------------------
local function unwrap(v)
	if type(v) == "table" then
		if v.__d ~= nil then return unwrap(v.__d) end
		local r = {}
		for k, x in pairs(v) do r[k] = unwrap(x) end
		return r
	end
	return v
end

local MobDB = {}
do
	local pub = RS:FindFirstChild("MobPublic")
	if pub then
		for _, sv in ipairs(pub:GetChildren()) do
			if sv:IsA("StringValue") then
				local ok, d = pcall(HttpService.JSONDecode, HttpService, sv.Value)
				if ok and type(d) == "table" then
					d = unwrap(d)
					local lv = type(d.Level) == "table" and tonumber(d.Level[1]) or tonumber(d.Level) or 1
					local def = type(d.Defense) == "table" and tonumber(d.Defense[1]) or tonumber(d.Defense) or 0
					local boss = type(d.BossData) == "table" and d.BossData.Type or "None"
					MobDB[sv.Name] = {
						Name = sv.Name, Level = lv, Health = tonumber(d.Health) or 100,
						Defense = math.clamp(def, 0, 0.95), Boss = boss, Respawn = tonumber(d.RespawnTime) or 5,
					}
				end
			end
		end
	end
end

local function mobKey(m) return m:GetAttribute("MobConfigKey") or m.Name end
local function mobHum(m) return m:FindFirstChild("Enemy") or m:FindFirstChildOfClass("Humanoid") end
local function mobRoot(m) return m:FindFirstChild("HumanoidRootPart") or m.PrimaryPart end
local function mobAlive(m)
	if not m or not m.Parent or m.Parent ~= MobsFolder then return false end
	local h, r = mobHum(m), mobRoot(m)
	if not h or not r then return false end
	local hp = h.Health
	return hp == hp and hp > 0 and finiteVec(r.Position)
end
local function mobUsable(m)
	local k = mobKey(m)
	if k == "Dummy" or CollectionService:HasTag(m, "TutorialDummy") then return false end
	local cfg = MobDB[k]
	if cfg and cfg.Health >= 1e6 then return false end
	return true
end

-- 몹 위치 기록: 처음 값은 위 빌드에서 측정한 스폰 좌표, 실행 중 SpawnCFrame 속성으로 갱신
local Atlas = {
	["Grass Monster"] = Vector3.new(22.8, 3.7, 429.0),
	["Spike Grass Monster"] = Vector3.new(-164.7, 3.6, 508.3),
	["Grass Rune Monster"] = Vector3.new(-151.6, 4.1, 317.4),
	["Enchanted Grass Monster"] = Vector3.new(286.8, 5.1, 495.4),
	["Enchanted Spike Monster"] = Vector3.new(600.4, 7.0, 787.8),
	["Dark Grass Monster"] = Vector3.new(-68.6, 10.8, 20.4),
	["Dark Spike Grass Monster"] = Vector3.new(-27.4, 4.5, -57.2),
	["Dark Rune Monster"] = Vector3.new(-225.7, 10.2, -72.2),
	["Enchanted Dark Grass Monster"] = Vector3.new(-493.2, 5.3, -86.0),
	["Enchanted Dark Spike Monster"] = Vector3.new(-595.2, 6.6, -294.7),
	["Cursed Grass Monster"] = Vector3.new(270.2, 6.0, -234.7),
	["Cursed Grass Knight"] = Vector3.new(640.4, 36.2, -666.7),
	["Cursed World Tree Guardian"] = Vector3.new(544.7, 24.8, -532.7),
	["Cursed World Tree"] = Vector3.new(303.7, 15.7, -518.3),
	["Masked Bandit"] = Vector3.new(692.6, 9.6, 106.0),
	["Bandit Sandcaller"] = Vector3.new(731.5, 9.7, 184.9),
	["Bandit Chief"] = Vector3.new(882.0, 9.8, 369.8),
	["Axe Wood Monster"] = Vector3.new(1194.7, 30.9, 188.8),
	["Ancient Weapon: D01"] = Vector3.new(961.3, -53.2, 704.2),
	["Ancient Weapon: D02"] = Vector3.new(993.5, -53.2, 971.6),
	["Ancient Weapon: Razakron"] = Vector3.new(841.8, -57.0, 971.1),
	["Ancient Weapon: Orpheon"] = Vector3.new(1150.3, -59.9, 1319.2),
}
local function recordAtlas(m)
	local cf = m:GetAttribute("SpawnCFrame")
	local k = mobKey(m)
	if typeof(cf) == "CFrame" and finiteVec(cf.Position) then
		Atlas[k] = cf.Position + Vector3.new(0, 3, 0)
	elseif not Atlas[k] then
		local r = mobRoot(m)
		if r then Atlas[k] = r.Position end
	end
end
if MobsFolder then
	for _, m in ipairs(MobsFolder:GetChildren()) do pcall(recordAtlas, m) end
	bind(MobsFolder.ChildAdded:Connect(function(m) task.defer(pcall, recordAtlas, m) end))
end

local SAFE_SPOT = Vector3.new(15.1, 18.8, 818.1) -- 룬테리아 포탈 TP 좌표(측정) + 3

-- 회복 분수: Heal 파트 위에 서면 서버가 즉시 회복(실측 423 -> 520, 0.5초), 모델 속성 Timer = 30초 쿨다운.
-- 쿨다운 이벤트는 게임 UI 가 쓰는 Blink 리스너라 건드리지 않고, 직접 써 본 결과로 쿨다운을 추적함.
local Fountains = {
	["-14,3,441"] = { Pos = Vector3.new(-14.0, 2.7, 441.1), Timer = 30, ReadyAt = 0 }, -- 숲 분수 Heal 파트(측정)
}
local function fountainKey(p) return ("%d,%d,%d"):format(math.floor(p.X + 0.5), math.floor(p.Y + 0.5), math.floor(p.Z + 0.5)) end
local function trackFountain(f)
	local heal = f:FindFirstChild("Heal", true)
	if heal and heal:IsA("BasePart") then
		local k = fountainKey(heal.Position)
		local e = Fountains[k] or { ReadyAt = 0 }
		e.Pos, e.Timer = heal.Position, tonumber(f:GetAttribute("Timer")) or 30
		Fountains[k] = e
	end
end
for _, f in ipairs(CollectionService:GetTagged("Fountain")) do pcall(trackFountain, f) end
bind(CollectionService:GetInstanceAddedSignal("Fountain"):Connect(function(f) task.defer(pcall, trackFountain, f) end))
local function readyFountain()
	for _, e in pairs(Fountains) do
		if os.clock() >= e.ReadyAt then return e end
	end
	return nil
end

---------------------------------------------------------------------
-- 설정
---------------------------------------------------------------------
local Flags = {
	AutoFarm = false, FarmMobs = {}, FarmBoss = false, FarmDistance = 5.5, FarmHeight = 3, MoveSpeed = 0,
	AutoDistance = true, SmartPos = true, AITopUp = 60,
	KillAura = false, AutoSkill = false, AutoEquip = false,
	AutoStats = false, StatMode = "AI 최적",
	AutoQuest = false, AutoClaim = false,
	AntiMacro = true, AntiAFK = true,
	WalkSpeedOn = false, WalkSpeed = 40, JumpOn = false, JumpPower = 80,
	InfJump = false, Noclip = false, Fly = false, FlySpeed = 70,
	MobESP = false, PlayerESP = false, ESPRange = 400,
	FPSCap = 60, LowGfx = false,
	AI = false, AIRetreat = 35, AIResume = 85, AIBoss = false, AIMargin = 0,
	AIQuests = true, AIStats = true, AIGear = true, AIShop = true, AISkill = true, AICraft = true, AIExplore = true,
}
local Elements = {}

local CONFIG_DIR = "RuneHub"
local CONFIG_FILE = CONFIG_DIR .. "/config.json"
local AI_FILE = CONFIG_DIR .. "/ai_memory.json"
local canFS = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function"
if canFS and type(makefolder) == "function" then
	pcall(function()
		if type(isfolder) ~= "function" or not isfolder(CONFIG_DIR) then makefolder(CONFIG_DIR) end
	end)
end
local function saveJSON(path, tbl)
	if not canFS then return false end
	return pcall(function() writefile(path, HttpService:JSONEncode(tbl)) end)
end
local function loadJSON(path)
	if not canFS then return nil end
	local ok, res = pcall(function()
		if not isfile(path) then return nil end
		return HttpService:JSONDecode(readfile(path))
	end)
	return ok and res or nil
end

---------------------------------------------------------------------
-- UI 라이브러리 (외부 의존 없음, 터치 지원)
---------------------------------------------------------------------
local Theme = {
	Bg = Color3.fromRGB(12, 16, 27), Panel = Color3.fromRGB(18, 24, 39), Elem = Color3.fromRGB(26, 33, 52),
	Elem2 = Color3.fromRGB(34, 43, 66), Accent = Color3.fromRGB(232, 190, 96), Text = Color3.fromRGB(236, 230, 214),
	Dim = Color3.fromRGB(150, 152, 168), On = Color3.fromRGB(92, 196, 138), Off = Color3.fromRGB(64, 70, 92),
	Bad = Color3.fromRGB(220, 90, 90),
}
local FONT = Enum.Font.GothamMedium
local FONT_B = Enum.Font.GothamBold

local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	if parent then o.Parent = parent end
	return o
end
local function corner(o, r) return new("UICorner", { CornerRadius = UDim.new(0, r or 6) }, o) end
local function stroke(o, c, t, tr)
	return new("UIStroke", { Color = c or Theme.Accent, Thickness = t or 1, Transparency = tr or 0.65, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, o)
end
local function isPress(i)
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end
local function isMove(i)
	return i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch
end

local guiParent
do
	local ok, h = pcall(function() return gethui and gethui() end)
	guiParent = (ok and h) or nil
	if not guiParent then
		local ok2 = pcall(function() local _ = game:GetService("CoreGui").Name end)
		guiParent = ok2 and game:GetService("CoreGui") or PlayerGui
	end
end

local Screen = new("ScreenGui", {
	Name = "RuneHub", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	IgnoreGuiInset = true, DisplayOrder = 1000,
})
if not pcall(function() Screen.Parent = guiParent end) then Screen.Parent = PlayerGui end
table.insert(Hub.Cleanup, function() Screen:Destroy() end)

local Scale = new("UIScale", { Scale = 1 }, Screen)
local function updateScale()
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	Scale.Scale = math.clamp(math.min(vp.X / 640, vp.Y / 430), 0.55, 1.15)
end
updateScale()
if workspace.CurrentCamera then
	bind(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale))
end

local function makeDraggable(handle, target, onClick)
	local dragging, moved, startPos, startInput, activeInput = false, false, nil, nil, nil
	bind(handle.InputBegan:Connect(function(i)
		if isPress(i) then
			dragging, moved, startInput, startPos, activeInput = true, false, i.Position, target.Position, i
		end
	end))
	bind(UIS.InputChanged:Connect(function(i)
		if not dragging or not isMove(i) then return end
		if i.UserInputType == Enum.UserInputType.Touch and activeInput and activeInput.UserInputType ~= Enum.UserInputType.Touch then return end
		local d = i.Position - startInput
		if d.Magnitude > 6 then moved = true end
		local s = Scale.Scale
		target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X / s, startPos.Y.Scale, startPos.Y.Offset + d.Y / s)
	end))
	bind(UIS.InputEnded:Connect(function(i)
		if dragging and isPress(i) then
			dragging = false
			if not moved and onClick then onClick() end
		end
	end))
end

local Main = new("Frame", {
	Name = "Main", Size = UDim2.fromOffset(580, 380), Position = UDim2.new(0.5, -290, 0.5, -190),
	BackgroundColor3 = Theme.Bg, BorderSizePixel = 0, Active = true,
}, Screen)
corner(Main, 10)
stroke(Main, Theme.Accent, 1.2, 0.45)

local TitleBar = new("Frame", { Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = Theme.Panel, BorderSizePixel = 0, Active = true }, Main)
corner(TitleBar, 10)
new("TextLabel", {
	Size = UDim2.new(1, -110, 1, 0), Position = UDim2.fromOffset(14, 0), BackgroundTransparency = 1,
	Text = "RuneHub  ·  룬테리아 RPG", TextColor3 = Theme.Accent, Font = FONT_B, TextSize = 16, TextXAlignment = Enum.TextXAlignment.Left,
}, TitleBar)
local MinBtn = new("TextButton", {
	Size = UDim2.fromOffset(30, 26), Position = UDim2.new(1, -72, 0, 5), BackgroundColor3 = Theme.Elem,
	Text = "–", TextColor3 = Theme.Text, Font = FONT_B, TextSize = 18, AutoButtonColor = true,
}, TitleBar)
corner(MinBtn, 6)
local CloseBtn = new("TextButton", {
	Size = UDim2.fromOffset(30, 26), Position = UDim2.new(1, -38, 0, 5), BackgroundColor3 = Theme.Elem,
	Text = "×", TextColor3 = Theme.Bad, Font = FONT_B, TextSize = 18, AutoButtonColor = true,
}, TitleBar)
corner(CloseBtn, 6)
makeDraggable(TitleBar, Main)

local TabBar = new("ScrollingFrame", {
	Size = UDim2.new(0, 118, 1, -44), Position = UDim2.fromOffset(6, 40), BackgroundColor3 = Theme.Panel,
	BorderSizePixel = 0, ScrollBarThickness = 2, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
}, Main)
corner(TabBar, 8)
new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, TabBar)
new("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }, TabBar)

local PageHolder = new("Frame", {
	Size = UDim2.new(1, -136, 1, -44), Position = UDim2.fromOffset(130, 40), BackgroundTransparency = 1,
}, Main)

local Toggler = new("TextButton", {
	Size = UDim2.fromOffset(48, 48), Position = UDim2.new(0, 12, 0.35, 0), BackgroundColor3 = Theme.Panel,
	Text = "R", TextColor3 = Theme.Accent, Font = FONT_B, TextSize = 22, AutoButtonColor = false, Active = true,
}, Screen)
corner(Toggler, 24)
stroke(Toggler, Theme.Accent, 1.5, 0.3)
makeDraggable(Toggler, Toggler, function() Main.Visible = not Main.Visible end)
bind(MinBtn.MouseButton1Click:Connect(function() Main.Visible = false end))

local Tabs = {}
local currentPage

local function selectTab(tab)
	for _, t in ipairs(Tabs) do
		t.Page.Visible = (t == tab)
		t.TabButton.BackgroundColor3 = (t == tab) and Theme.Elem2 or Theme.Elem
		t.TabButton.TextColor3 = (t == tab) and Theme.Accent or Theme.Text
	end
	currentPage = tab.Page
end

local TabAPI = {}
TabAPI.__index = TabAPI

local function addTab(name)
	local btn = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = Theme.Elem, Text = name, TextColor3 = Theme.Text,
		Font = FONT, TextSize = 14, AutoButtonColor = true, LayoutOrder = #Tabs + 1,
	}, TabBar)
	corner(btn, 6)
	local page = new("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3,
		ScrollBarImageColor3 = Theme.Accent, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
	}, PageHolder)
	new("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, page)
	new("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 8), PaddingTop = UDim.new(0, 2) }, page)
	local tab = setmetatable({ TabButton = btn, Page = page, Order = 0 }, TabAPI)
	table.insert(Tabs, tab)
	bind(btn.MouseButton1Click:Connect(function() selectTab(tab) end))
	if #Tabs == 1 then selectTab(tab) end
	return tab
end

function TabAPI:_row(height)
	self.Order += 1
	local f = new("Frame", {
		Size = UDim2.new(1, 0, 0, height or 34), BackgroundColor3 = Theme.Elem, BorderSizePixel = 0, LayoutOrder = self.Order,
	}, self.Page)
	corner(f, 6)
	return f
end

function TabAPI:Section(text)
	self.Order += 1
	return new("TextLabel", {
		Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, Text = "  " .. text, TextColor3 = Theme.Accent,
		Font = FONT_B, TextSize = 14, TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = self.Order,
	}, self.Page)
end

function TabAPI:Label(text)
	self.Order += 1
	local l = new("TextLabel", {
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Theme.Panel, BorderSizePixel = 0,
		Text = text, TextColor3 = Theme.Dim, Font = FONT, TextSize = 13, TextWrapped = true, RichText = true,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, LayoutOrder = self.Order,
	}, self.Page)
	corner(l, 6)
	new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, l)
	return function(t) l.Text = t end
end

function TabAPI:Toggle(id, text, cb)
	local row = self:_row(34)
	new("TextLabel", {
		Size = UDim2.new(1, -64, 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1, Text = text,
		TextColor3 = Theme.Text, Font = FONT, TextSize = 14, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
	}, row)
	local sw = new("Frame", { Size = UDim2.fromOffset(42, 20), Position = UDim2.new(1, -52, 0.5, -10), BackgroundColor3 = Theme.Off, BorderSizePixel = 0 }, row)
	corner(sw, 10)
	local knob = new("Frame", { Size = UDim2.fromOffset(16, 16), Position = UDim2.fromOffset(2, 2), BackgroundColor3 = Theme.Text, BorderSizePixel = 0 }, sw)
	corner(knob, 8)
	local hit = new("TextButton", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" }, row)
	local el = {}
	function el.Set(v, silent)
		v = v and true or false
		Flags[id] = v
		sw.BackgroundColor3 = v and Theme.On or Theme.Off
		knob.Position = v and UDim2.fromOffset(24, 2) or UDim2.fromOffset(2, 2)
		if cb and not silent then task.spawn(cb, v) end
	end
	bind(hit.MouseButton1Click:Connect(function() el.Set(not Flags[id]) end))
	el.Set(Flags[id], true)
	Elements[id] = el
	return el
end

function TabAPI:Slider(id, text, min, max, step, cb)
	local row = self:_row(48)
	local label = new("TextLabel", {
		Size = UDim2.new(1, -20, 0, 22), Position = UDim2.fromOffset(10, 2), BackgroundTransparency = 1, Text = text,
		TextColor3 = Theme.Text, Font = FONT, TextSize = 14, TextXAlignment = Enum.TextXAlignment.Left,
	}, row)
	local bar = new("Frame", { Size = UDim2.new(1, -20, 0, 8), Position = UDim2.new(0, 10, 0, 30), BackgroundColor3 = Theme.Off, BorderSizePixel = 0 }, row)
	corner(bar, 4)
	local fill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Theme.Accent, BorderSizePixel = 0 }, bar)
	corner(fill, 4)
	local hit = new("TextButton", { Size = UDim2.new(1, 0, 0, 26), Position = UDim2.new(0, 0, 0, 22), BackgroundTransparency = 1, Text = "" }, row)
	local el = {}
	function el.Set(v, silent)
		v = tonumber(v) or min
		v = math.clamp(math.floor((v - min) / step + 0.5) * step + min, min, max)
		Flags[id] = v
		fill.Size = UDim2.fromScale((v - min) / math.max(max - min, 1e-9), 1)
		label.Text = ("%s: %s"):format(text, (step < 1) and string.format("%.1f", v) or tostring(math.floor(v)))
		if cb and not silent then task.spawn(cb, v) end
	end
	local sliding = false
	local function apply(x)
		local rel = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
		el.Set(min + rel * (max - min))
	end
	bind(hit.InputBegan:Connect(function(i) if isPress(i) then sliding = true apply(i.Position.X) end end))
	bind(UIS.InputChanged:Connect(function(i) if sliding and isMove(i) then apply(i.Position.X) end end))
	bind(UIS.InputEnded:Connect(function(i) if isPress(i) then sliding = false end end))
	el.Set(Flags[id], true)
	Elements[id] = el
	return el
end

function TabAPI:Button(text, cb)
	self.Order += 1
	local b = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = Theme.Elem2, Text = text, TextColor3 = Theme.Text,
		Font = FONT, TextSize = 14, AutoButtonColor = true, LayoutOrder = self.Order,
	}, self.Page)
	corner(b, 6)
	bind(b.MouseButton1Click:Connect(function() if cb then task.spawn(cb) end end))
	return b
end

function TabAPI:Input(text, placeholder, cb)
	local row = self:_row(34)
	local box = new("TextBox", {
		Size = UDim2.new(1, -90, 0, 26), Position = UDim2.fromOffset(6, 4), BackgroundColor3 = Theme.Panel, Text = "",
		PlaceholderText = placeholder or "", PlaceholderColor3 = Theme.Dim, TextColor3 = Theme.Text, Font = FONT, TextSize = 14,
		ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left,
	}, row)
	corner(box, 5)
	new("UIPadding", { PaddingLeft = UDim.new(0, 6) }, box)
	local go = new("TextButton", {
		Size = UDim2.fromOffset(76, 26), Position = UDim2.new(1, -82, 0, 4), BackgroundColor3 = Theme.Elem2, Text = text,
		TextColor3 = Theme.Accent, Font = FONT_B, TextSize = 13,
	}, row)
	corner(go, 5)
	bind(go.MouseButton1Click:Connect(function() if cb then task.spawn(cb, box.Text) end end))
	return box
end

-- getOptions(): { {value=..., label=...}, ... }
function TabAPI:Dropdown(id, text, getOptions, multi, cb)
	local row = self:_row(34)
	row.AutomaticSize = Enum.AutomaticSize.Y
	row.Size = UDim2.new(1, 0, 0, 34)
	local head = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, Text = "", AutoButtonColor = false,
	}, row)
	local headLabel = new("TextLabel", {
		Size = UDim2.new(1, -40, 0, 34), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1, Text = text,
		TextColor3 = Theme.Text, Font = FONT, TextSize = 14, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
	}, head)
	local arrow = new("TextLabel", {
		Size = UDim2.fromOffset(24, 34), Position = UDim2.new(1, -30, 0, 0), BackgroundTransparency = 1, Text = "▼",
		TextColor3 = Theme.Accent, Font = FONT_B, TextSize = 12,
	}, head)
	local list = new("Frame", {
		Size = UDim2.new(1, -12, 0, 0), Position = UDim2.fromOffset(6, 36), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, Visible = false,
	}, row)
	new("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, list)
	new("UIPadding", { PaddingBottom = UDim.new(0, 6) }, list)

	local el = { Options = {} }
	if multi and type(Flags[id]) ~= "table" then Flags[id] = {} end

	local function summary()
		if multi then
			local n, first = 0, nil
			for k, on in pairs(Flags[id]) do if on then n += 1 first = first or k end end
			if n == 0 then return "없음" elseif n == 1 then return tostring(first) end
			return n .. "개 선택"
		end
		for _, o in ipairs(el.Options) do if o.value == Flags[id] then return o.label end end
		return Flags[id] ~= nil and tostring(Flags[id]) or "선택"
	end
	local function paint()
		headLabel.Text = text .. ": " .. summary()
		for _, c in ipairs(list:GetChildren()) do
			if c:IsA("TextButton") then
				local v = c:GetAttribute("v")
				local on = multi and Flags[id][v] or (not multi and Flags[id] == v)
				c.BackgroundColor3 = on and Theme.Elem2 or Theme.Panel
				c.TextColor3 = on and Theme.Accent or Theme.Text
			end
		end
	end
	function el.Refresh()
		local ok, opts = pcall(getOptions)
		el.Options = ok and type(opts) == "table" and opts or {}
		for _, c in ipairs(list:GetChildren()) do if c:IsA("TextButton") then c:Destroy() end end
		for i, o in ipairs(el.Options) do
			local b = new("TextButton", {
				Size = UDim2.new(1, 0, 0, 28), BackgroundColor3 = Theme.Panel, Text = o.label, TextColor3 = Theme.Text,
				Font = FONT, TextSize = 13, LayoutOrder = i, AutoButtonColor = true, TextTruncate = Enum.TextTruncate.AtEnd,
			}, list)
			corner(b, 5)
			b:SetAttribute("v", o.value)
			bind(b.MouseButton1Click:Connect(function()
				if multi then
					Flags[id][o.value] = not Flags[id][o.value] or nil
				else
					Flags[id] = o.value
					list.Visible = false
					arrow.Text = "▼"
				end
				paint()
				if cb then task.spawn(cb, Flags[id]) end
			end))
		end
		paint()
	end
	function el.Set(v, silent)
		if multi then
			Flags[id] = {}
			if type(v) == "table" then for k, on in pairs(v) do if on then Flags[id][k] = true end end end
		else
			Flags[id] = v
		end
		paint()
		if cb and not silent then task.spawn(cb, Flags[id]) end
	end
	bind(head.MouseButton1Click:Connect(function()
		list.Visible = not list.Visible
		arrow.Text = list.Visible and "▲" or "▼"
		if list.Visible then el.Refresh() end
	end))
	el.Refresh()
	Elements[id] = el
	return el
end

local notifyHolder = new("Frame", {
	Size = UDim2.fromOffset(280, 0), Position = UDim2.new(1, -290, 0, 10), BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.Y,
}, Screen)
new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Top }, notifyHolder)
local function notify(text, dur)
	local f = new("TextLabel", {
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Theme.Panel, Text = text,
		TextColor3 = Theme.Text, Font = FONT, TextSize = 13, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
	}, notifyHolder)
	corner(f, 6)
	stroke(f, Theme.Accent, 1, 0.5)
	new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, f)
	task.delay(dur or 4, function() if f then f:Destroy() end end)
end

---------------------------------------------------------------------
-- 무기, 장비
---------------------------------------------------------------------
local function toolDPS(name)
	local cfg = contentCfg("Tool", name)
	if not cfg then return nil end
	local dmg = cfg.Damage
	local avg = type(dmg) == "table" and ((tonumber(dmg[1]) or 0) + (tonumber(dmg[2] or dmg[1]) or 0)) / 2 or tonumber(dmg) or 0
	local cd = math.max(tonumber(cfg.Cooldown) or 1, 0.1)
	return avg / cd, tonumber(cfg.Level) or 1
end

local function bestOwnedTool()
	local lv = myLevel()
	local bestName, bestScore = nil, -1
	for name in pairs(ownedItems("Tool")) do
		local dps, req = toolDPS(name)
		if dps and req <= lv and dps > bestScore then bestName, bestScore = name, dps end
	end
	return bestName
end

local function heldWeapon()
	local c = getChar()
	if not c then return nil end
	for _, t in ipairs(c:GetChildren()) do
		if t:IsA("Tool") and contentCfg("Tool", t.Name) then return t end
	end
	return nil
end

local function equipWeapon(preferBest)
	local h = getHum()
	if not h or h.Health <= 0 then return nil end
	local held = heldWeapon()
	local want = preferBest and bestOwnedTool() or nil
	if held and (not want or held.Name == want) then return held end
	local cand = want and LP.Backpack:FindFirstChild(want)
	if not cand and not held then
		for _, t in ipairs(LP.Backpack:GetChildren()) do
			if t:IsA("Tool") and contentCfg("Tool", t.Name) then cand = t break end
		end
	end
	if cand then
		pcall(h.EquipTool, h, cand)
		return cand
	end
	return held
end

local lastGearCheck = 0
local function equipBestGear()
	if os.clock() - lastGearCheck < 4 then return end
	lastGearCheck = os.clock()
	local lv = myLevel()
	-- 무기
	equipWeapon(true)
	-- 룬(방어구)
	local bestArmor, bestLv, bestHp = nil, -1, -1
	for name in pairs(ownedItems("Armor")) do
		local cfg = contentCfg("Armor", name)
		local req = cfg and tonumber(cfg.Level) or 1
		local hp = cfg and tonumber(cfg.Health) or 0
		if req <= lv and (req > bestLv or (req == bestLv and hp > bestHp)) then
			bestArmor, bestLv, bestHp = name, req, hp
		end
	end
	if bestArmor and dval("ActiveArmor") ~= bestArmor then
		callRemote("EquipArmor", bestArmor)
	end
	-- 액세서리 (빈 슬롯만 채움)
	local slots = DataRoot:FindFirstChild("EquippedSlots")
	local maxAcc = GameConfig and tonumber(GameConfig.EquippedAccessoryMax) or 2
	if slots then
		local equipped = {}
		for _, s in ipairs(slots:GetChildren()) do if s.Value ~= "" then equipped[s.Value] = true end end
		local pool = {}
		for name in pairs(ownedItems("Accessory")) do
			local cfg = contentCfg("Accessory", name)
			local req = cfg and tonumber(cfg.Level) or 1
			if req <= lv and not equipped[name] then table.insert(pool, { name, req }) end
		end
		table.sort(pool, function(a, b) return a[2] > b[2] end)
		for i = 1, maxAcc do
			local s = slots:FindFirstChild(tostring(i))
			if s and s.Value == "" and #pool > 0 then
				local pick = table.remove(pool, 1)
				callRemote("EquipAccessory", pick[1], i)
				task.wait(0.3)
			end
		end
	end
end

---------------------------------------------------------------------
-- 스킬 (CustomCAS 바인드 -> 가상 키 입력)
---------------------------------------------------------------------
local SkillBinds = {}
local lastSkillScan = 0
local function scanSkills()
	lastSkillScan = os.clock()
	local found = {}
	if CAS and type(CAS.StartContextInput) == "function" and type(getupvalues) == "function" then
		local ok, ups = pcall(getupvalues, CAS.StartContextInput)
		if ok and type(ups) == "table" then
			for _, up in pairs(ups) do
				if type(up) == "table" then
					local shapeOk = false
					for key, e in pairs(up) do
						if type(e) == "table" and type(e[1]) == "string" then
							shapeOk = true
							local name = e[1]
							local cd = tonumber(e[2])
							if cd and name ~= "Dash" and name ~= "Sprint" and not name:find("^WeaponBlock") then
								local kc = typeof(key) == "EnumItem" and key or nil
								if not kc and type(key) == "string" then
									local okk, v = pcall(function() return Enum.KeyCode[key] end)
									kc = okk and v or nil
								end
								if kc then table.insert(found, { Key = kc, Name = name, Cooldown = cd }) end
							end
						end
					end
					if shapeOk then break end
				end
			end
		end
	end
	local prev = {}
	for _, s in ipairs(SkillBinds) do prev[s.Name] = s.Last end
	for _, s in ipairs(found) do s.Last = prev[s.Name] or 0 end
	SkillBinds = found
end

local function pressKey(kc)
	if not VIM then return end
	pcall(VIM.SendKeyEvent, VIM, true, kc, false, game)
	task.wait(0.06)
	pcall(VIM.SendKeyEvent, VIM, false, kc, false, game)
end

local function castSkills()
	if os.clock() - lastSkillScan > 5 then scanSkills() end
	if UIS:GetFocusedTextBox() then return end
	for _, s in ipairs(SkillBinds) do
		if os.clock() - s.Last >= s.Cooldown + 0.4 then
			s.Last = os.clock()
			task.spawn(pressKey, s.Key)
			return
		end
	end
end

---------------------------------------------------------------------
-- 전투 코어
---------------------------------------------------------------------
local Combat = { Target = nil, LastHP = nil, LastProgress = 0, Blacklist = {}, DmgDone = 0, CombatTime = 0, DPS = 0 }

-- 게임 Melee 스크립트: HRP 기준 XZ 원(반지름 = 무기 Tool 속성 HitRadius) 안에 걸친 몹을 전부 때리고,
-- 세로 판정은 HRP+0.5 기준 높이 6 상자라 몹보다 조금 위에 있어도 맞음.
-- 실측 (Dark Grass Monster, Lv39~40, 45초): 같은 높이에서는 초당 약 0.5회 피격(회당 60),
-- 수평 5.5~6.1 + 높이 4.5 에서는 45초에 1~2회 피격, 처치 수는 비슷(9~10).
-- 그래서 사거리 끝 + 머리 위에 서고, 주변 몹이 많이 걸리는 방향을 고름.
local function hitRadius()
	local t = heldWeapon()
	local r = t and tonumber(t:GetAttribute("HitRadius"))
	if r and r > 2 and r < 40 then return r end
	return 5.5
end
local function mobHalf(m)
	local hb = m:FindFirstChild("Hitbox")
	if hb and hb:IsA("BasePart") then return math.min(hb.Size.X, hb.Size.Z) / 2 end
	return 1
end
local function flat(v) return Vector3.new(v.X, 0, v.Z) end

local function standoff(m)
	if not Flags.AutoDistance then return Flags.FarmDistance end
	return math.clamp(hitRadius() + mobHalf(m) - 1.1, 2.5, 20)
end
-- 높이 한계는 게임 히트박스가 정함: HRP+0.5 를 중심으로 높이 6 상자라서 위로 약 3.5 까지만 닿는다.
-- 실측 (Dark Spike Grass Monster, GetPartBoundsInBox 재현): 높이 3 에서 몹 파트 9개가 상자 안,
-- 높이 4.5 에서는 0개. 즉 4.5 는 아예 안 맞고 몹이 점프할 때만 우연히 맞았다.
local MAX_STAND_HEIGHT = 3
local function standHeight(m)
	if not Flags.AutoDistance then return math.min(Flags.FarmHeight, MAX_STAND_HEIGHT) end
	return MAX_STAND_HEIGHT
end

local MELEE_DANGER = 4.2
local posCache = { Target = nil, Angle = nil, At = 0 }
local function attackCFrame(m)
	local root = mobRoot(m)
	local p = root.Position
	local d = standoff(m)
	if posCache.Target ~= m or os.clock() - posCache.At > 0.35 then
		local keep = posCache.Target == m and posCache.Angle or nil
		posCache.Target, posCache.At = m, os.clock()
		if Flags.SmartPos and MobsFolder then
			local R = hitRadius()
			local near = {}
			local fp = flat(p)
			for _, o in ipairs(MobsFolder:GetChildren()) do
				if o ~= m and mobAlive(o) and mobUsable(o) then
					local op = flat(mobRoot(o).Position)
					if (op - fp).Magnitude < d + R + 4 then table.insert(near, { op, mobHalf(o) }) end
				end
			end
			local best, bestScore = keep, -math.huge
			for i = 0, 15 do
				local a = i * math.pi / 8
				local pt = fp + Vector3.new(math.cos(a), 0, math.sin(a)) * d
				local s = 0
				for _, n in ipairs(near) do
					local dist = (n[1] - pt).Magnitude
					if dist - n[2] <= R - 0.4 then s += 1 end
					if dist < MELEE_DANGER then s -= 1.5 end
				end
				if keep and math.abs(a - keep) < 0.01 then s += 0.3 end
				if s > bestScore then best, bestScore = a, s end
			end
			posCache.Angle = best
		else
			local look = flat(root.CFrame.LookVector)
			posCache.Angle = look.Magnitude > 0.1 and math.atan2(-look.Z, -look.X) or 0
		end
	end
	local a = posCache.Angle or 0
	local pos = p + Vector3.new(math.cos(a), 0, math.sin(a)) * d + Vector3.new(0, standHeight(m), 0)
	return CFrame.lookAt(pos, Vector3.new(p.X, pos.Y, p.Z))
end

local function moveTo(cf, dt)
	local r = getRoot()
	if not r then return end
	local speed = Flags.MoveSpeed
	local final = cf
	if speed <= 0 then
		r.CFrame = cf
	else
		local delta = cf.Position - r.Position
		local stepLen = speed * math.max(dt, 1 / 60)
		if delta.Magnitude <= stepLen then
			r.CFrame = cf
		else
			final = CFrame.new(r.Position + delta.Unit * stepLen) * cf.Rotation
			r.CFrame = final
		end
	end
	-- 사냥 틱(0.1초) 사이에 공중에서 떨어지지 않게 매 프레임 고정할 위치
	Hub.HoldCF, Hub.HoldAt = final, os.clock()
	r.AssemblyLinearVelocity = Vector3.zero
	r.AssemblyAngularVelocity = Vector3.zero
end

local function blacklisted(m)
	local t = Combat.Blacklist[m]
	return t ~= nil and os.clock() < t
end

local function engage(m, dt)
	if not mobAlive(m) or not isAlive() then return false end
	local cf = attackCFrame(m)
	moveTo(cf, dt)
	local r = getRoot()
	local h = mobHum(m)
	local inRange = r and (r.Position - cf.Position).Magnitude < 5
	if inRange then
		local tool = equipWeapon(Flags.AutoEquip or Flags.AI)
		if tool and tool.Parent == getChar() then pcall(tool.Activate, tool) end
	end
	-- 진행 감지, DPS 추정
	if Combat.Target ~= m then
		Combat.Target, Combat.LastHP, Combat.LastProgress = m, h.Health, os.clock()
	elseif h.Health < (Combat.LastHP or h.Health) then
		Combat.DmgDone += (Combat.LastHP - h.Health)
		Combat.LastHP, Combat.LastProgress = h.Health, os.clock()
	elseif h.Health > (Combat.LastHP or 0) then
		Combat.LastHP = h.Health
	end
	if inRange then Combat.CombatTime += dt end
	if Combat.CombatTime > 3 then
		local inst = Combat.DmgDone / Combat.CombatTime
		Combat.DPS = Combat.DPS > 0 and (Combat.DPS * 0.8 + inst * 0.2) or inst
		Combat.DmgDone, Combat.CombatTime = 0, 0
	end
	if inRange and os.clock() - Combat.LastProgress > 7 then
		Combat.Blacklist[m] = os.clock() + 25
		Combat.Target = nil
		return false
	end
	return true
end

local function nearestMob(filter, origin)
	origin = origin or (getRoot() and getRoot().Position)
	if not origin or not MobsFolder then return nil end
	local best, bd = nil, math.huge
	for _, m in ipairs(MobsFolder:GetChildren()) do
		if mobAlive(m) and mobUsable(m) and not blacklisted(m) and (not filter or filter(m)) then
			local d = (mobRoot(m).Position - origin).Magnitude
			if d < bd then best, bd = m, d end
		end
	end
	return best, bd
end

---------------------------------------------------------------------
-- 수동 자동사냥 / 킬 아우라
---------------------------------------------------------------------
local function farmFilter(m)
	local k = mobKey(m)
	local cfg = MobDB[k]
	if Flags.FarmBoss and cfg and cfg.Boss ~= "None" and cfg.Level <= myLevel() then return true end
	return Flags.FarmMobs[k] == true
end

local function manualFarmStep(dt)
	local t = Combat.Target
	if not (t and mobAlive(t) and farmFilter(t) and not blacklisted(t)) then
		t = nearestMob(farmFilter)
		Combat.Target = nil
	end
	if t then
		engage(t, dt)
		if Flags.AutoSkill and (mobRoot(t).Position - getRoot().Position).Magnitude < 15 then castSkills() end
	end
end

local function killAuraStep()
	local r = getRoot()
	if not r then return end
	local m, d = nearestMob(nil, r.Position)
	if m and d <= hitRadius() + mobHalf(m) then
		local p = mobRoot(m).Position
		r.CFrame = CFrame.lookAt(r.Position, Vector3.new(p.X, r.Position.Y, p.Z))
		local tool = equipWeapon(false)
		if tool and tool.Parent == getChar() then pcall(tool.Activate, tool) end
		if Flags.AutoSkill then castSkills() end
	end
end

---------------------------------------------------------------------
-- 스탯 자동 분배
---------------------------------------------------------------------
local STAT_CAPS = { Strength = 400, Constitution = 400, Dexterity = 75, Experience = 400 }
if GameConfig and type(GameConfig.Attributes) == "table" then
	for k, v in pairs(GameConfig.Attributes) do
		if type(v) == "table" and tonumber(v.MaxAllocated) then STAT_CAPS[k] = tonumber(v.MaxAllocated) end
	end
end
local STAT_MODES = {
	["균형"] = { Strength = 0.5, Experience = 0.25, Constitution = 0.15, Dexterity = 0.1 },
	["공격"] = { Strength = 0.75, Dexterity = 0.25 },
	["경험치"] = { Experience = 0.6, Strength = 0.4 },
	["탱커"] = { Constitution = 0.55, Strength = 0.45 },
}
-- 순서 모드: 앞 스탯을 상한까지 다 채우고 다음으로 넘어감
-- GameConfig.Attributes 실측 근거: Dexterity 는 상한이 75 뿐인데 25/75 마일스톤에서
-- AttackCooldown -5%씩, 그리고 상한에서 치명타 확률 x1.5, 치명타 배수 1.5 -> 2.5 (CriticalMultiplierMax).
-- Experience 는 포인트당 XP +0.1% 에 25/100/250/300/400 에서 XPDoubleChance 누적 +10%.
-- Strength 는 포인트당 데미지 +0.02% 뿐이라 같은 포인트에서 가장 약함 (관통 마일스톤이 주 가치).
local STAT_ORDERS = {
	["AI 최적"] = { "Dexterity", "Experience", "Strength" },
}
local function allocateStats(mode)
	local pts = myPoints()
	if pts <= 0 then return 0 end
	local order = STAT_ORDERS[mode]
	if order then
		local cur, plan = {}, {}
		for stat in pairs(STAT_CAPS) do cur[stat] = tonumber(dval("Attributes." .. stat)) or 0 end
		local left = pts
		for _, stat in ipairs(order) do
			if left <= 0 then break end
			local room = STAT_CAPS[stat] - cur[stat]
			if room > 0 then
				local n = math.min(room, left)
				plan[stat] = n
				left -= n
			end
		end
		local spent = 0
		for stat, n in pairs(plan) do
			local ok, res = callRemote("AllocatePoints", stat, n)
			if ok and res then spent += n end
			task.wait(0.35)
		end
		return spent
	end
	local w = STAT_MODES[mode] or STAT_MODES["균형"]
	local cur, plan = {}, {}
	for stat in pairs(STAT_CAPS) do cur[stat] = tonumber(dval("Attributes." .. stat)) or 0 end
	for _ = 1, pts do
		local pick, pickScore = nil, math.huge
		for stat, weight in pairs(w) do
			if weight > 0 and cur[stat] < STAT_CAPS[stat] then
				local s = cur[stat] / weight
				if s < pickScore then pick, pickScore = stat, s end
			end
		end
		if not pick then
			for stat, cap in pairs(STAT_CAPS) do
				if cur[stat] < cap then pick = stat break end
			end
		end
		if not pick then break end
		cur[pick] += 1
		plan[pick] = (plan[pick] or 0) + 1
	end
	local spent = 0
	for stat, n in pairs(plan) do
		local ok, res = callRemote("AllocatePoints", stat, n)
		if ok and res then spent += n end
		task.wait(0.35)
	end
	return spent
end

---------------------------------------------------------------------
-- 퀘스트
---------------------------------------------------------------------
local SUPPORTED_REQ = { Mobs = true, Talk = true, Statistics = true, Loot = true }
local questCooldown = {}

local function questsFolder(kind)
	local q = DataRoot:FindFirstChild("Quests")
	return q and q:FindFirstChild(kind)
end
local function questDone(name)
	local c = questsFolder("Completed")
	return c ~= nil and c:FindFirstChild(name) ~= nil
end
local function questActive(name)
	local a = questsFolder("Active")
	return a and a:FindFirstChild(name)
end

local function questDef(name)
	return type(QuestLib) == "table" and QuestLib[name] or nil
end

-- def.Position 은 NPC 위치가 아니라 목표 지점(가이드 빔)이라 NPC 피벗을 먼저 씀
local function npcPosition(def)
	local npc = def.NPCInstance
	if typeof(npc) == "Instance" and npc:IsA("Model") then
		local ok, p = pcall(function() return npc:GetPivot().Position end)
		if ok and finiteVec(p) and p.Magnitude > 1 then return p end
	end
	if typeof(def.Position) == "Vector3" then return def.Position end
	return nil
end

local function questReqSupported(def)
	if type(def.Requirements) ~= "table" then return false end
	for kind in pairs(def.Requirements) do
		if not SUPPORTED_REQ[kind] then return false end
	end
	return true
end

-- 실제로 끝낼 수 있는지: 몹은 정보와 위치를 알아야 하고, 대화 대상은 월드에 있어야 함
local function questFeasible(def)
	if not questReqSupported(def) then return false end
	local lv = myLevel()
	for _, req in ipairs(def.Requirements.Mobs or {}) do
		local cfg = MobDB[req[1]]
		if not cfg or cfg.Level > lv or not Atlas[req[1]] then return false end
	end
	for _, req in ipairs(def.Requirements.Loot or {}) do
		local okAny = false
		for _, mob in ipairs(type(req.Mobs) == "table" and req.Mobs or {}) do
			local cfg = MobDB[mob]
			if cfg and cfg.Level <= lv and Atlas[mob] then okAny = true end
		end
		if not okAny then return false end
	end
	for _, req in ipairs(def.Requirements.Talk or {}) do
		if not (NPCFolder and NPCFolder:FindFirstChild(tostring(req[1]))) then return false end
	end
	return true
end

-- true: 완료 가능, false: 미완, nil: 판정 불가
local function questReady(name)
	local def, act = questDef(name), questActive(name)
	if not def or not act or type(def.Requirements) ~= "table" then return nil end
	local unknown = false
	for kind, list in pairs(def.Requirements) do
		if type(list) == "table" then
			for _, req in ipairs(list) do
				local key, need = req[1], tonumber(req[2]) or 1
				if kind == "Statistics" then
					if key == "Level" and myLevel() < need then return false end
				else
					local folder = act:FindFirstChild(kind)
					local v = folder and folder:FindFirstChild(tostring(key))
					if v and v:IsA("ValueBase") then
						if (tonumber(v.Value) or 0) < need then return false end
					else
						unknown = true
					end
				end
			end
		end
	end
	if unknown then return nil end
	return true
end

local function questRewardXP(def)
	local xp = 0
	local rw = type(def.Rewards) == "table" and def.Rewards.Statistics
	for _, s in ipairs(type(rw) == "table" and rw or {}) do
		if s[1] == "XP" then xp += tonumber(s[2]) or 0 end
	end
	return xp
end

-- 진행 중 퀘스트가 원하는 몹: [몹] = { Left = 남은 처치 수(추정), Reward = 걸린 퀘스트 XP 합 }
local function questMobNeeds()
	local needs = {}
	local act = questsFolder("Active")
	if not act then return needs end
	local function add(mob, left, reward)
		local n = needs[mob] or { Left = 0, Reward = 0 }
		n.Left += left
		n.Reward += reward
		needs[mob] = n
	end
	for _, q in ipairs(act:GetChildren()) do
		local def = questDef(q.Name)
		if def and type(def.Requirements) == "table" then
			local reward = questRewardXP(def)
			for _, req in ipairs(def.Requirements.Mobs or {}) do
				local folder = q:FindFirstChild("Mobs")
				local v = folder and folder:FindFirstChild(tostring(req[1]))
				local left = (tonumber(req[2]) or 1) - (v and tonumber(v.Value) or 0)
				if left > 0 then add(req[1], left, reward) end
			end
			for _, req in ipairs(def.Requirements.Loot or {}) do
				local folder = q:FindFirstChild("Loot")
				local v = folder and folder:FindFirstChild(tostring(req[1]))
				local left = (tonumber(req[2]) or 1) - (v and tonumber(v.Value) or 0)
				if left > 0 then
					-- 드랍 확률을 모르니 전리품 1개당 처치 3번으로 잡음
					for _, mob in ipairs(type(req.Mobs) == "table" and req.Mobs or {}) do add(mob, left * 3, reward) end
				end
			end
		end
	end
	return needs
end

local function talkTo(npc)
	if typeof(npc) ~= "Instance" then return false end
	local pos
	if npc:IsDescendantOf(workspace) then pos = npc:GetPivot().Position end
	if not pos then return false end
	teleport(CFrame.new(pos + Vector3.new(0, 2, 4), pos))
	task.wait(0.35)
	return callRemote("TalkToNPC", npc)
end

local function tryAcceptQuest(name, def)
	if questCooldown[name] and os.clock() < questCooldown[name] then return false end
	local pos = npcPosition(def)
	if not pos then questCooldown[name] = os.clock() + 300 return false end
	local back = getRoot() and getRoot().CFrame
	teleport(CFrame.new(pos + Vector3.new(0, 3, 4), pos))
	task.wait(0.45)
	if typeof(def.NPCInstance) == "Instance" then callRemote("TalkToNPC", def.NPCInstance) task.wait(0.25) end
	local ok, res = callRemote("QuestStart", name)
	task.wait(0.4)
	local started = questActive(name) ~= nil
	if not started then questCooldown[name] = os.clock() + 180 end
	return started, back
end

-- 퀘스트 한 번 처리: 완료 -> 대화 목표 -> 새 퀘스트 수락
-- 반환: 무언가 했으면 true
local function questTickRaw(log)
	local did = false
	local act = questsFolder("Active")
	if act then
		for _, q in ipairs(act:GetChildren()) do
			local ready = questReady(q.Name)
			local key = "c:" .. q.Name
			if ready == true or (ready == nil and (not questCooldown[key] or os.clock() > questCooldown[key])) then
				local ok, res = callRemote("QuestComplete", q.Name)
				task.wait(0.4)
				if questDone(q.Name) or not questActive(q.Name) then
					if log then log("퀘스트 완료: " .. q.Name) end
					did = true
				elseif ready == nil then
					questCooldown[key] = os.clock() + 30
				end
			end
		end
		-- 대화 목표
		for _, q in ipairs(act:GetChildren()) do
			local talk = q:FindFirstChild("Talk")
			if talk then
				for _, v in ipairs(talk:GetChildren()) do
					local def = questDef(q.Name)
					local need = 1
					if def and def.Requirements and def.Requirements.Talk then
						for _, r in ipairs(def.Requirements.Talk) do if r[1] == v.Name then need = tonumber(r[2]) or 1 end end
					end
					local npc = NPCFolder and NPCFolder:FindFirstChild(v.Name)
					local tk = "t:" .. q.Name .. ":" .. v.Name
					if (tonumber(v.Value) or 0) < need and npc and (not questCooldown[tk] or os.clock() > questCooldown[tk]) then
						talkTo(npc)
						task.wait(0.4)
						if (tonumber(v.Value) or 0) < need then questCooldown[tk] = os.clock() + 60 end
						did = true
					end
				end
			end
		end
	end
	-- 새 퀘스트
	if type(QuestLib) == "table" then
		local lv = myLevel()
		local list = {}
		for name, def in pairs(QuestLib) do
			if type(def) == "table" and not def.__Locked and not def.GrantOnly and not questActive(name)
				and (def.Repeatable or not questDone(name)) and (tonumber(def.Level) or 1) <= lv and questFeasible(def) then
				local reqOk = true
				for _, r in ipairs(type(def.Requires) == "table" and def.Requires or {}) do
					if not questDone(r) then reqOk = false break end
				end
				if reqOk then table.insert(list, { name, def }) end
			end
		end
		table.sort(list, function(a, b) return (tonumber(a[2].Level) or 1) > (tonumber(b[2].Level) or 1) end)
		local activeCount = act and #act:GetChildren() or 0
		for _, e in ipairs(list) do
			if activeCount >= 4 then break end
			local started = tryAcceptQuest(e[1], e[2])
			if started then
				activeCount += 1
				did = true
				if log then log("퀘스트 수락: " .. e[1]) end
			end
		end
	end
	return did
end

local function questTick(log)
	return withLock(function()
		local back = getRoot() and getRoot().CFrame
		local did = questTickRaw(log)
		if did and back then teleport(back) end
		return did
	end)
end

---------------------------------------------------------------------
-- 상점 (숲 상점 NPC 근처 필요)
---------------------------------------------------------------------
local function shopItems()
	local out = {}
	local sv = RS:FindFirstChild("NPCPublic") and RS.NPCPublic:FindFirstChild("Shop")
	if not sv then return out end
	local ok, d = pcall(HttpService.JSONDecode, HttpService, sv.Value)
	if not ok then return out end
	d = unwrap(d)
	for _, it in ipairs(type(d.Items) == "table" and d.Items or {}) do
		local cfg = contentCfg(it[1], it[2])
		local cost = cfg and type(cfg.Cost) == "table" and cfg.Cost
		table.insert(out, {
			Type = it[1], Name = it[2], Level = cfg and tonumber(cfg.Level) or 1,
			Gold = cost and cost[2] == "Gold" and tonumber(cost[3]) or nil,
		})
	end
	return out
end

local function buyFromShop(itemType, itemName, amount)
	local npc = NPCFolder and NPCFolder:FindFirstChild("Shop")
	if not npc then return false, "상점 NPC 없음" end
	return withLock(function()
		local back = getRoot() and getRoot().CFrame
		local pos = npc:GetPivot().Position
		teleport(CFrame.new(pos + Vector3.new(0, 3, 5), pos))
		task.wait(0.5)
		local ok, res, msg = callRemote("BuyItem", itemType, itemName, amount or 1)
		task.wait(0.3)
		if back then teleport(back) end
		return ok and res, msg
	end)
end

local function autoShopUpgrade(log)
	local lv, gold = myLevel(), myGold()
	local ownedT, ownedA = ownedItems("Tool"), ownedItems("Armor")
	local bestTool = bestOwnedTool()
	local bestDps = bestTool and toolDPS(bestTool) or 0
	for _, it in ipairs(shopItems()) do
		if it.Gold and it.Gold <= gold and it.Level <= lv then
			if it.Type == "Tool" and not ownedT[it.Name] and (toolDPS(it.Name) or 0) > bestDps then
				local ok = buyFromShop("Tool", it.Name, 1)
				if log then log(("상점 구매 %s: %s"):format(it.Name, ok and "성공" or "실패")) end
				return
			elseif it.Type == "Armor" and not ownedA[it.Name] then
				local cfgA = contentCfg("Armor", it.Name)
				local better = true
				for name in pairs(ownedA) do
					local c = contentCfg("Armor", name)
					if c and (tonumber(c.Level) or 0) >= (tonumber(cfgA and cfgA.Level) or 0) then better = false end
				end
				if better then
					local ok = buyFromShop("Armor", it.Name, 1)
					if log then log(("상점 구매 %s: %s"):format(it.Name, ok and "성공" or "실패")) end
					return
				end
			end
		end
	end
end

---------------------------------------------------------------------
-- 매크로 검사 자동 입력, 잠수 방지
---------------------------------------------------------------------
-- 매크로 검사 알림만 한다. 이 검사는 사람이 직접 하라고 있는 장치라 코드 입력은 자동화하지 않는다.
local macroNotified = nil
local function solveMacro()
	local g = PlayerGui:FindFirstChild("__MacroCheck")
	if not g then return end
	local code = g:GetAttribute("Code")
	if type(code) ~= "string" or code == "" then
		macroNotified = nil
		return
	end
	if code == macroNotified then return end
	macroNotified = code
	if Flags.AI then Elements.AI.Set(false) end
	if Flags.AutoFarm then Elements.AutoFarm.Set(false) end
	notify("매크로 검사가 떴습니다. 직접 코드를 입력하세요.\n입력 전까지 XP 와 드랍이 막히므로 자동 사냥을 껐습니다.", 20)
end

local function antiAfkPulse()
	if VIM then
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(800, 600)
		pcall(VIM.SendMouseMoveEvent, VIM, vp.X / 2 + math.random(-4, 4), vp.Y / 2 + math.random(-4, 4), game)
	end
end
bind(LP.Idled:Connect(function()
	if not Flags.AntiAFK then return end
	if VirtualUser then
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end
	antiAfkPulse()
end))

---------------------------------------------------------------------
-- 이동 (속도, 점프, 무한 점프, 노클립, 비행)
---------------------------------------------------------------------
bind(UIS.JumpRequest:Connect(function()
	if Flags.InfJump then
		local h = getHum()
		if h then h:ChangeState(Enum.HumanoidStateType.Jumping) end
	end
end))

local noclipTouched = {}
-- 매 프레임 GetDescendants 를 돌지 않도록 캐릭터 파트 목록을 2초마다 갱신
local charParts, partsOf, partsAt = {}, nil, 0
local function getCharParts(c)
	if c ~= partsOf or os.clock() - partsAt > 2 then
		partsOf, partsAt = c, os.clock()
		table.clear(charParts)
		for _, p in ipairs(c:GetDescendants()) do
			if p:IsA("BasePart") then table.insert(charParts, p) end
		end
	end
	return charParts
end
bind(RunService.Stepped:Connect(function()
	if not Hub.Running then return end
	local c = getChar()
	if not c then return end
	local farming = Flags.AutoFarm or Flags.AI
	if Flags.Noclip or farming or Flags.Fly then
		for _, p in ipairs(getCharParts(c)) do
			if p.Parent and p.CanCollide then
				p.CanCollide = false
				noclipTouched[p] = true
			end
		end
	elseif next(noclipTouched) then
		for p in pairs(noclipTouched) do
			if p.Parent and (p.Name == "HumanoidRootPart" or p.Name == "Torso" or p.Name == "UpperTorso" or p.Name == "LowerTorso" or p.Name == "Head") then
				p.CanCollide = true
			end
		end
		table.clear(noclipTouched)
	end
	local h = getHum()
	if h then
		if Flags.WalkSpeedOn then h.WalkSpeed = Flags.WalkSpeed end
		if Flags.JumpOn then h.UseJumpPower = true h.JumpPower = Flags.JumpPower end
	end
end))

bind(RunService.Heartbeat:Connect(function()
	if not Hub.Running or not Flags.Fly or Flags.AI or Flags.AutoFarm then return end
	local r, h = getRoot(), getHum()
	local cam = workspace.CurrentCamera
	if not r or not h or not cam then return end
	local md = h.MoveDirection
	local vel = Vector3.zero
	if md.Magnitude > 0.05 then
		local look = cam.CFrame.LookVector
		local flatLook = Vector3.new(look.X, 0, look.Z)
		local forwardness = flatLook.Magnitude > 0.01 and md:Dot(flatLook.Unit) or 0
		vel = md * Flags.FlySpeed + Vector3.new(0, look.Y * Flags.FlySpeed * forwardness, 0)
	end
	if UIS:IsKeyDown(Enum.KeyCode.Space) then vel += Vector3.new(0, Flags.FlySpeed, 0) end
	if UIS:IsKeyDown(Enum.KeyCode.LeftControl) then vel -= Vector3.new(0, Flags.FlySpeed, 0) end
	r.AssemblyLinearVelocity = vel
end))

-- 사냥 중 위치 고정 (공중 체공)
bind(RunService.Heartbeat:Connect(function()
	if not Hub.Running or Hub.Lock > 0 or not (Flags.AutoFarm or Flags.AI) then return end
	local cf = Hub.HoldCF
	if not cf or os.clock() - (Hub.HoldAt or 0) > 0.3 then return end
	local r = getRoot()
	if r then
		r.CFrame = cf
		r.AssemblyLinearVelocity = Vector3.zero
	end
end))

---------------------------------------------------------------------
-- ESP
---------------------------------------------------------------------
local ESPFolder = new("Folder", { Name = "RuneHubESP" }, Screen)
local espMap = {}
local function clearESP(target)
	local e = espMap[target]
	if e then
		for _, o in pairs(e) do pcall(function() o:Destroy() end) end
		espMap[target] = nil
	end
end
local function makeBillboard(adornee, color)
	local bb = new("BillboardGui", {
		Adornee = adornee, Size = UDim2.fromOffset(180, 34), StudsOffset = Vector3.new(0, 3.2, 0), AlwaysOnTop = true,
		MaxDistance = 2000, ResetOnSpawn = false,
	}, ESPFolder)
	local t = new("TextLabel", {
		Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, TextColor3 = color, Font = FONT_B, TextSize = 13,
		TextStrokeTransparency = 0.4, Text = "",
	}, bb)
	return bb, t
end
local function updateESP()
	local r = getRoot()
	local origin = r and r.Position or Vector3.zero
	local seen = {}
	if Flags.MobESP and MobsFolder then
		local lv = myLevel()
		local hl = 0
		for _, m in ipairs(MobsFolder:GetChildren()) do
			if mobAlive(m) then
				local root = mobRoot(m)
				local dist = (root.Position - origin).Magnitude
				if dist <= Flags.ESPRange then
					seen[m] = true
					local cfg = MobDB[mobKey(m)]
					local e = espMap[m]
					if not e then
						local color = (cfg and cfg.Level > lv) and Theme.Bad or (cfg and cfg.Boss ~= "None") and Theme.Accent or Theme.On
						local bb, t = makeBillboard(root, color)
						e = { bb = bb, t = t }
						if hl < 30 then
							e.hl = new("Highlight", { Adornee = m, FillTransparency = 0.75, OutlineColor = color, FillColor = color, DepthMode = Enum.HighlightDepthMode.AlwaysOnTop }, ESPFolder)
							hl += 1
						end
						espMap[m] = e
					elseif e.hl then
						hl += 1
					end
					local h = mobHum(m)
					e.t.Text = ("%s [Lv%s]\n%d/%d  %dm"):format(mobKey(m), cfg and cfg.Level or "?", math.floor(h.Health), math.floor(h.MaxHealth), math.floor(dist))
				end
			end
		end
	end
	if Flags.PlayerESP then
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= LP and p.Character and p.Character:FindFirstChild("HumanoidRootPart") then
				local root = p.Character.HumanoidRootPart
				local dist = (root.Position - origin).Magnitude
				seen[p] = true
				local e = espMap[p]
				if not e or e.bb.Adornee ~= root then
					clearESP(p)
					local bb, t = makeBillboard(root, Color3.fromRGB(120, 180, 255))
					e = { bb = bb, t = t }
					espMap[p] = e
				end
				local ls = p:FindFirstChild("leaderstats")
				local lvv = ls and ls:FindFirstChild("Level")
				e.t.Text = ("%s [Lv%s]  %dm"):format(p.DisplayName, lvv and tostring(lvv.Value) or "?", math.floor(dist))
			end
		end
	end
	for k in pairs(espMap) do
		if not seen[k] then clearESP(k) end
	end
end

---------------------------------------------------------------------
-- 그래픽
---------------------------------------------------------------------
local savedGfx = nil
local function setLowGfx(on)
	if on then
		savedGfx = savedGfx or { Shadows = Lighting.GlobalShadows, Fog = Lighting.FogEnd }
		Lighting.GlobalShadows = false
		Lighting.FogEnd = 1e6
		pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
		for _, d in ipairs(workspace:GetDescendants()) do
			if d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam") then d.Enabled = false end
		end
	elseif savedGfx then
		Lighting.GlobalShadows = savedGfx.Shadows
		Lighting.FogEnd = savedGfx.Fog
		pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Automatic end)
	end
end

---------------------------------------------------------------------
-- 세션 통계 (XP 증가량은 레벨업을 XPCurve 로 환산한 추정치)
---------------------------------------------------------------------
local Session = { Start = os.clock(), XP = 0, Kills0 = myKills(), Gold0 = myGold(), Level0 = myLevel() }
local pollXP
do
	local lastLv, lastXp = myLevel(), myXP()
	function pollXP()
		local lv, x = myLevel(), myXP()
		local gained = 0
		if lv == lastLv then
			gained = x - lastXp
		elseif lv > lastLv then
			local need = xpNeed(lastLv)
			gained = (need and math.max(need - lastXp, 0) or 0) + x
			for l = lastLv + 1, lv - 1 do gained += (xpNeed(l) or 0) end
		end
		lastLv, lastXp = lv, x
		gained = math.max(gained, 0)
		Session.XP += gained
		return gained
	end
end

local function fmtNum(n)
	n = tonumber(n) or 0
	if n >= 1e9 then return string.format("%.2fB", n / 1e9) end
	if n >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if n >= 1e3 then return string.format("%.1fK", n / 1e3) end
	return tostring(math.floor(n))
end
local function fmtTime(s)
	if not s or s ~= s or s == math.huge or s < 0 then return "-" end
	s = math.floor(s)
	if s >= 3600 then return string.format("%d시간 %d분", s // 3600, (s % 3600) // 60) end
	if s >= 60 then return string.format("%d분 %d초", s // 60, s % 60) end
	return s .. "초"
end

---------------------------------------------------------------------
-- AI 스마트 오토팜
--  - 몹 종류별 실제 XP/초를 측정해 학습(지수 이동 평균), 파일에 저장해 다음 실행에도 사용
--  - 측정 전 몹은 레벨, 체력, 방어, 내 DPS 로 휴리스틱 점수를 만들고, 측정된 몹과의 비율로 보정
--  - 퀘스트 목표 몹 가중치, 위험(후퇴 유발) 감점, 탐색 보너스, 전환 히스테리시스
--  - 체력 낮으면 마을로 후퇴 후 회복, 사망 시 재장착, 매크로 검사 자동 통과
--  - 정비: 스탯 분배, 최고 장비 장착, 도감 보상, 상점 업그레이드, 퀘스트 수락/대화/완료
---------------------------------------------------------------------
local AI = {
	State = "꺼짐", Focus = nil, FocusSince = 0, Target = nil,
	Rates = {}, Danger = {}, DangerT = {}, Absent = {}, Zone = {},
	WinXP = 0, WinStart = 0, LastMaint = 0, LastQuest = 0, LastSave = 0, LastCraft = 0, LastExplore = 0, LastClaim = 0, BusySince = 0, Logs = {},
}
do
	local mem = loadJSON(AI_FILE)
	if type(mem) == "table" then
		if type(mem.Rates) == "table" then
			for k, v in pairs(mem.Rates) do
				if type(v) == "table" and tonumber(v.ema) and tonumber(v.n) then
					AI.Rates[k] = { ema = tonumber(v.ema), n = tonumber(v.n), Lv = tonumber(v.Lv) }
				end
			end
		end
		if type(mem.Danger) == "table" then
			for k, v in pairs(mem.Danger) do AI.Danger[k] = tonumber(v) or 0 AI.DangerT[k] = os.clock() end
		end
		if type(mem.Zone) == "table" then
			for k, v in pairs(mem.Zone) do if type(v) == "string" then AI.Zone[k] = v end end
		end
		if tonumber(mem.DPS) then Combat.DPS = tonumber(mem.DPS) end
	end
end

-- Zone 별 XP 상한 (GameConfig.OverLevelXP). 내 레벨이 상한을 넘으면 그 지역 XP 가 Rate 배로 깎임.
-- 실측 (레벨 50): Forest(상한 30) Grass Monster 1 XP/킬, Spike Grass Monster 2.8 XP/킬.
-- 같은 시점 Dark Forest(상한 80) Dark Grass Monster 61 XP/킬, Dark Spike 202 XP/킬.
local ZONE_CAPS, OVER_RATE = {}, 0.05
do
	local o = GameConfig and GameConfig.OverLevelXP
	if type(o) == "table" then
		if type(o.Zones) == "table" then for k, v in pairs(o.Zones) do ZONE_CAPS[k] = tonumber(v) end end
		OVER_RATE = tonumber(o.Rate) or 0.05
		if o.Enabled == false then OVER_RATE = 1 end
	end
end
local function zoneFactor(key)
	local z = AI.Zone[key]
	local cap = z and ZONE_CAPS[z]
	if cap and myLevel() > cap then return OVER_RATE end
	return 1
end
-- 사냥 중 서 있는 지역을 그 몹의 지역으로 기록 (게임이 넣어주는 LocalZone 속성)
local function noteZone(key)
	local z = LP:GetAttribute("LocalZone")
	if type(z) == "string" and z ~= "" and AI.Zone[key] ~= z then AI.Zone[key] = z end
end

local function aiLog(msg)
	table.insert(AI.Logs, 1, os.date("%H:%M:%S ") .. msg)
	while #AI.Logs > 7 do table.remove(AI.Logs) end
end

local function aiSave()
	saveJSON(AI_FILE, { Rates = AI.Rates, Danger = AI.Danger, Zone = AI.Zone, DPS = Combat.DPS, Saved = os.time() })
end

-- 처치당 XP 는 몹 체력에 거의 비례함 (실측, 레벨 49~50, Dark Forest):
--   Dark Grass Monster 체력 150 -> 61 XP, Dark Spike Grass Monster 체력 350 -> 160~202 XP.
-- 그래서 체력당 0.5 XP 로 보고, 처치 시간에 재탐색 간접비 1.3초를 더해 초당 XP 를 추정함.
-- 이 모델은 체력 큰 몹을 더 높게 보고, 실측과 방향이 같음 (24.3 vs 65.5 XP/초).
local XP_PER_HP, KILL_OVERHEAD = 0.5, 1.3
local function heuristic(cfg)
	local dps = math.max(Combat.DPS, 1)
	local ttk = cfg.Health * (1 - cfg.Defense) / dps
	return (XP_PER_HP * cfg.Health) / (ttk + KILL_OVERHEAD), ttk
end

local function calibration()
	local ratios = {}
	for k, r in pairs(AI.Rates) do
		local cfg = MobDB[k]
		if cfg and r.n >= 1 and r.ema > 0 then
			local h = heuristic(cfg)
			if h > 0 then table.insert(ratios, r.ema / h) end
		end
	end
	if #ratios == 0 then return nil end
	table.sort(ratios)
	return ratios[math.ceil(#ratios / 2)]
end

local function aiCandidates()
	local lv = myLevel()
	local present = {}
	if MobsFolder then
		for _, m in ipairs(MobsFolder:GetChildren()) do
			if mobAlive(m) and mobUsable(m) then
				local k = mobKey(m)
				present[k] = (present[k] or 0) + 1
			end
		end
	end
	local out = {}
	for k, cfg in pairs(MobDB) do
		local allowedBoss = cfg.Boss == "None" or Flags.AIBoss
		if allowedBoss and cfg.Level <= lv + Flags.AIMargin and cfg.Health < 1e6 and k ~= "Dummy" then
			local absent = AI.Absent[k] and os.clock() < AI.Absent[k]
			if not absent and ((present[k] or 0) > 0 or Atlas[k]) then
				table.insert(out, { Key = k, Cfg = cfg, Count = present[k] or 0 })
			end
		end
	end
	return out
end

local STALE_LEVELS = 15
local function aiScore(c, calib, questNeeds)
	local r = AI.Rates[c.Key]
	local h, ttk = heuristic(c.Cfg)
	local est = calib and h * calib or h
	local base
	if r and r.n >= 1 then
		-- 측정 당시와 레벨이 많이 다르면 그 값은 못 믿음 (무기 교체, 지역 XP 상한으로 효율이 바뀜)
		local gap = math.abs(myLevel() - (r.Lv or myLevel()))
		base = gap > STALE_LEVELS and (r.ema * 0.4 + est * 0.6) or r.ema
	else
		base = est * 1.15
	end
	base *= zoneFactor(c.Key)
	if c.Cfg.Boss ~= "None" and ttk > 60 then base *= 0.3 end
	if c.Count == 0 then base *= 0.7 end
	if c.Count >= 3 then base *= 1.1 end
	-- 퀘스트 가치: 보상 XP / (남은 처치 수 x 처치당 예상 시간), 다음 퀘스트 해금 가치로 1.25배
	local need = questNeeds[c.Key]
	if need and need.Left > 0 then
		local secsPerKill = ttk + 1.2
		base += need.Reward * 1.25 / math.max(need.Left * secsPerKill, 1)
	end
	base /= (1 + (AI.Danger[c.Key] or 0)) ^ 1.5
	return base
end

local function aiCommitWindow(force)
	if not AI.Focus then return end
	local elapsed = os.clock() - AI.WinStart
	if elapsed < 12 and not force then return end
	if elapsed >= 6 then
		local rate = AI.WinXP / elapsed
		local r = AI.Rates[AI.Focus]
		local lv = myLevel()
		if r then
			local gap = math.abs(lv - (r.Lv or lv))
			-- 레벨이 많이 바뀌었으면 옛 평균을 끌고 가지 않고 새 값으로 갈아끼움
			r.ema = gap > STALE_LEVELS and rate or (r.ema * 0.65 + rate * 0.35)
			r.n = gap > STALE_LEVELS and 1 or (r.n + 1)
			r.Lv = lv
		else
			AI.Rates[AI.Focus] = { ema = rate, n = 1, Lv = lv }
		end
	end
	AI.WinXP, AI.WinStart = 0, os.clock()
end

local function aiChooseFocus()
	local cands = aiCandidates()
	if #cands == 0 then return nil end
	local calib = calibration()
	local needs = Flags.AIQuests and questMobNeeds() or {}
	local best, bestScore, curScore = nil, -1, nil
	for _, c in ipairs(cands) do
		local s = aiScore(c, calib, needs)
		c.Score = s
		if c.Key == AI.Focus then curScore = s end
		if s > bestScore then best, bestScore = c, s end
	end
	AI.LastCands = cands
	-- 탐색: 아직 한 번도 안 재 본 후보가 있으면 주기적으로 한 창만 직접 재 본다.
	-- (추정만 믿으면 실제로 더 좋은 몹을 영원히 안 건드림)
	if Flags.AIExplore and os.clock() - (AI.LastExplore or 0) > 45 then
		local pick, pickScore = nil, -1
		for _, c in ipairs(cands) do
			local r = AI.Rates[c.Key]
			if (not r or r.n < 1) and (c.Score or 0) > pickScore and zoneFactor(c.Key) >= 1 then
				pick, pickScore = c.Key, c.Score or 0
			end
		end
		if pick and pick ~= AI.Focus then
			AI.LastExplore = os.clock()
			aiLog("탐색: " .. pick .. " 측정")
			return pick
		end
	end
	-- 전환 히스테리시스: 최소 25초 머물고, 15% 이상 좋아야 바꿈
	if AI.Focus and curScore and os.clock() - AI.FocusSince < 25 then return AI.Focus end
	if AI.Focus and curScore and bestScore < curScore * 1.15 then return AI.Focus end
	return best.Key
end

local function aiSetFocus(k)
	if k == AI.Focus then return end
	aiCommitWindow(true)
	AI.Focus, AI.FocusSince = k, os.clock()
	AI.WinXP, AI.WinStart = 0, os.clock()
	Combat.Target = nil
	local cfg = MobDB[k]
	aiLog(("목표 변경: %s (Lv%s)"):format(tostring(k), cfg and cfg.Level or "?"))
end

---------------------------------------------------------------------
-- 자동 제작
-- 제작 NPC 는 "Smithery" 태그가 붙은 Workspace.NPCs 모델이고, 레시피는
-- ReplicatedStorage.NPCPublic.<NPC이름> 의 JSON 안 Smithery 목록에 들어 있음.
-- 호출 형태는 게임 UI 와 같게 CraftItem.Invoke({분류, 이름}, NPC인스턴스, 개수).
-- 실측: Crafting NPC 에서 Wood Rune, Grass Rune 제작 성공. 다른 NPC 로 보내면
-- 서버가 "Item does not exist" 로 거부하므로 레시피를 가진 NPC 로 가야 함.
---------------------------------------------------------------------
local smitheryList, autoCraft
do
	function smitheryList()
		local out = {}
		for _, npc in ipairs(CollectionService:GetTagged("Smithery")) do
			if npc:IsA("Model") and npc:IsDescendantOf(workspace) then
				local sv = RS:FindFirstChild("NPCPublic") and RS.NPCPublic:FindFirstChild(npc.Name)
				if sv and sv:IsA("StringValue") then
					local ok, d = pcall(HttpService.JSONDecode, HttpService, sv.Value)
					if ok and type(d) == "table" then
						d = unwrap(d)
						if type(d.Smithery) == "table" then table.insert(out, { NPC = npc, Recipes = d.Smithery }) end
					end
				end
			end
		end
		return out
	end

	local function haveCount(cat, name)
		if cat == "Statistics" then return tonumber(dval("Stats." .. name)) or 0 end
		local f = DataRoot:FindFirstChild("Items")
		f = f and f:FindFirstChild(cat)
		local v = f and f:FindFirstChild(name)
		return v and tonumber(v.Value) or 0
	end

	-- 레시피를 만들 재료가 다 있는지. 쓰고 있는 최고 장비를 소모해 없애지 않도록 1개는 남김
	local function recipeAffordable(rec)
		if type(rec.Recipe) ~= "table" then return false end
		local bestTool = bestOwnedTool()
		for cat, list in pairs(rec.Recipe) do
			if type(list) == "table" then
				for _, need in ipairs(list) do
					local name, n = need[1], tonumber(need[2]) or 0
					local have = haveCount(cat, name)
					local keep = 0
					if cat == "Tool" and name == bestTool then keep = 1 end
					if cat == "Armor" and name == dval("ActiveArmor") then keep = 1 end
					if have - keep < n then return false end
				end
			end
		end
		return true
	end

	-- 결과물이 지금 것보다 좋은지. 무기는 DPS, 방어구와 액세서리는 체력 기준
	local function craftWorthIt(cat, name)
		local cfg = contentCfg(cat, name)
		if not cfg then return false end
		local lv = myLevel()
		if (tonumber(cfg.Level) or 1) > lv then return false end
		if haveCount(cat, name) > 0 then return false end
		if cat == "Tool" then
			local dps = toolDPS(name)
			local best = bestOwnedTool()
			return dps ~= nil and dps > (best and toolDPS(best) or 0)
		elseif cat == "Armor" then
			local hp = tonumber(cfg.Health) or 0
			local bestHp = 0
			for owned in pairs(ownedItems("Armor")) do
				local c = contentCfg("Armor", owned)
				local ohp = c and tonumber(c.Health) or 0
				if c and (tonumber(c.Level) or 1) <= lv and ohp > bestHp then bestHp = ohp end
			end
			return hp > bestHp
		elseif cat == "Accessory" then
			local hp = tonumber(cfg.Health) or 0
			local bestHp = 0
			for owned in pairs(ownedItems("Accessory")) do
				local c = contentCfg("Accessory", owned)
				local ohp = c and tonumber(c.Health) or 0
				if c and (tonumber(c.Level) or 1) <= lv and ohp > bestHp then bestHp = ohp end
			end
			return hp > bestHp
		end
		return false
	end

	local craftCooldown = {}
	function autoCraft(log)
		local made = 0
		for _, s in ipairs(smitheryList()) do
			for _, rec in ipairs(s.Recipes) do
				local item = rec.Item
				if type(item) == "table" and type(item[1]) == "string" and type(item[2]) == "string" then
					local cat, name = item[1], item[2]
					local key = cat .. "/" .. name
					local cd = craftCooldown[key]
					if (not cd or os.clock() > cd) and (tonumber(rec.Level) or 1) <= myLevel()
						and craftWorthIt(cat, name) and recipeAffordable(rec) then
						local done = withLock(function()
							local back = getRoot() and getRoot().CFrame
							local p = s.NPC:GetPivot().Position
							teleport(CFrame.new(p + Vector3.new(0, 3, 5), p))
							task.wait(0.9)
							local ok, res, msg = callRemote("CraftItem", { cat, name }, s.NPC, 1)
							task.wait(0.8)
							if back then teleport(back) end
							return ok and res == true, msg
						end)
						if done then
							made += 1
							if log then log("제작 완료: " .. name) end
							lastGearCheck = 0
							equipBestGear()
						else
							craftCooldown[key] = os.clock() + 120
						end
					end
				end
			end
		end
		return made
	end
end

local function aiMaintenance()
	AI.State = "정비"
	if Flags.AIStats or Flags.AutoStats then
		local n = allocateStats(Flags.StatMode)
		if n > 0 then aiLog("스탯 " .. n .. "포인트 분배") end
	end
	if Flags.AIGear then
		lastGearCheck = 0
		equipBestGear()
		if Flags.AIShop then autoShopUpgrade(aiLog) end
	end
	if Flags.AICraft and os.clock() - AI.LastCraft > 45 then
		AI.LastCraft = os.clock()
		AI.State = "제작"
		autoCraft(aiLog)
	end
	if os.clock() - (AI.LastClaim or 0) > 120 then
		AI.LastClaim = os.clock()
		callRemoteAsync("ClaimIndexReward", "*", "*")
		callRemoteAsync("ClaimMobIndexReward", "*")
	end
end

local retreatSince = nil
local function aiStep(dt)
	if not isAlive() then
		AI.State = "부활 대기"
		Combat.Target = nil
		return
	end
	-- 후퇴: 쿨다운 끝난 분수가 있으면 분수로(즉시 회복), 없으면 마을에서 자연 회복
	local hp = hpPercent()
	if retreatSince then
		AI.State = ("회복 (HP %d%%)"):format(math.floor(hp))
		local r = getRoot()
		local ft = AI.FountainTry
		if not ft then
			local f = readyFountain()
			if f then
				ft = { F = f, T = os.clock(), HP = hp }
				AI.FountainTry = ft
				teleport(f.Pos + Vector3.new(0, 3, 0))
			end
		end
		if ft then
			if hp >= ft.HP + 15 or hp >= Flags.AIResume then
				ft.F.ReadyAt = os.clock() + (ft.F.Timer or 30) + 1
				AI.FountainTry = nil
				ft = nil
			elseif os.clock() - ft.T > 1.8 then
				-- 회복이 안 됨: 쿨다운 중이거나 다른 사람이 썼음
				ft.F.ReadyAt = os.clock() + 12
				AI.FountainTry = nil
				ft = nil
			elseif r and (r.Position - ft.F.Pos).Magnitude > 8 then
				teleport(ft.F.Pos + Vector3.new(0, 3, 0))
			end
		end
		if not ft and AI.TopUp then
			-- 보충만 하러 왔는데 분수를 못 쓰면 바로 사냥으로 복귀
			retreatSince, AI.TopUp = nil, false
			return
		end
		if not ft and hp < Flags.AIResume and r and (r.Position - SAFE_SPOT).Magnitude > 30 then teleport(SAFE_SPOT) end
		if hp >= Flags.AIResume or os.clock() - retreatSince > 75 then
			retreatSince, AI.TopUp = nil, false
			AI.FountainTry = nil
			aiLog(("회복 완료 (%.1f초), 사냥 재개"):format(os.clock() - AI.RetreatStart))
		end
		return
	elseif hp > 0 and hp < Flags.AITopUp and hp >= Flags.AIRetreat and readyFountain() then
		-- 위험하진 않지만 분수가 준비돼 있으면 잠깐 채우고 옴 (위험도 변화 없음)
		retreatSince, AI.RetreatStart, AI.TopUp = os.clock(), os.clock(), true
		return
	elseif hp > 0 and hp < Flags.AIRetreat then
		retreatSince, AI.RetreatStart, AI.TopUp = os.clock(), os.clock(), false
		local fk = AI.Focus
		if fk then
			AI.Danger[fk] = (AI.Danger[fk] or 0) + 1
			AI.DangerT[fk] = os.clock()
			-- 같은 몹에게 두 번 밀리면 3분 동안 후보에서 뺌
			if AI.Danger[fk] >= 2 then
				AI.Absent[fk] = os.clock() + 180
				AI.Focus = nil
				aiLog(fk .. " 위험, 3분 제외")
			end
		end
		aiLog(("HP %d%% -> 후퇴 (%s 위험도 +1)"):format(math.floor(hp), tostring(fk)))
		return
	end
	-- 사냥
	local k = AI.Focus
	if not k then return end
	local t = Combat.Target
	if not (t and mobAlive(t) and mobKey(t) == k and not blacklisted(t)) then
		t = nearestMob(function(m) return mobKey(m) == k end)
		Combat.Target = nil
	end
	if t then
		AI.State = "사냥"
		AI.MissingSince = nil
		noteZone(k)
		engage(t, dt)
		if (Flags.AISkill or Flags.AutoSkill) and getRoot() and (mobRoot(t).Position - getRoot().Position).Magnitude < 15 then castSkills() end
	else
		AI.State = "이동/탐색"
		AI.MissingSince = AI.MissingSince or os.clock()
		local pos = Atlas[k]
		local r = getRoot()
		if pos and r and (r.Position - pos).Magnitude > 40 then
			teleport(pos + Vector3.new(0, 3, 0))
		end
		if os.clock() - AI.MissingSince > 8 then
			AI.Absent[k] = os.clock() + 90
			AI.MissingSince = nil
			aiLog(k .. " 없음, 90초 제외")
			AI.Focus = nil
		end
	end
end

local aiBusy = false
local function aiPlanner()
	-- 워치독: 어떤 호출이 응답을 안 해 계획 스레드가 묶여도 사냥은 계속하게 풀어준다
	if aiBusy then
		if os.clock() - (AI.BusySince or 0) > 25 then
			aiBusy = false
			aiLog("정비가 응답 없음, 건너뜀")
		else
			return
		end
	end
	aiBusy = true
	AI.BusySince = os.clock()
	local ok, err = pcall(function()
		if retreatSince or not isAlive() then return end
		-- 위험도는 10분마다 1씩 회복
		for k, t in pairs(AI.DangerT) do
			if os.clock() - t > 600 and (AI.Danger[k] or 0) > 0 then
				AI.Danger[k] -= 1
				AI.DangerT[k] = os.clock()
			end
		end
		if os.clock() - AI.LastMaint > 20 then
			AI.LastMaint = os.clock()
			aiMaintenance()
		end
		if Flags.AIQuests and os.clock() - AI.LastQuest > 25 then
			AI.LastQuest = os.clock()
			AI.State = "퀘스트"
			local did = questTick(aiLog)
			-- 퀘스트 보상 XP 는 사냥 효율 측정에서 뺌
			if did then pollXP() AI.WinXP = 0 AI.WinStart = os.clock() end
		end
		local nk = aiChooseFocus()
		if nk then aiSetFocus(nk) end
		aiCommitWindow(false)
		if os.clock() - AI.LastSave > 60 then
			AI.LastSave = os.clock()
			aiSave()
		end
	end)
	if not ok then aiLog("오류: " .. tostring(err):sub(1, 80)) end
	aiBusy = false
end

---------------------------------------------------------------------
-- 메인 루프
---------------------------------------------------------------------
-- 레벨이 오르면 새 무기, 방어구, 몹이 풀리므로 바로 다시 판단하게 만듦
-- (레벨 50 에 Dark Grass Scythe 를 갖고 있는데도 레벨 30 검을 계속 들고 있던 문제)
do
	local lvNode = DataRoot:FindFirstChild("Stats")
	lvNode = lvNode and lvNode:FindFirstChild("Level")
	if lvNode then
		bind(lvNode.Changed:Connect(function()
			lastGearCheck = 0
			table.clear(AI.Absent)
			AI.LastMaint, AI.LastCraft = 0, 0
			if Flags.AI or Flags.AutoEquip then task.spawn(pcall, equipBestGear) end
		end))
	end
end

do
	local tickAcc, plannerAcc, slowAcc, espAcc, afkAcc = 0, 0, 0, 0, 0
	local questBusy, maintBusy = false, false

	bind(RunService.Heartbeat:Connect(function(dt)
		if not Hub.Running then return end
		tickAcc += dt
		plannerAcc += dt
		slowAcc += dt
		espAcc += dt
		afkAcc += dt

		local gained = 0
		if tickAcc >= 0.1 then
			local step = tickAcc
			tickAcc = 0
			gained = pollXP()
			if Hub.Lock > 0 then
				-- 퀘스트, 상점 이동 중
			elseif Flags.AI then
				AI.WinXP += gained
				if not aiBusy then
					local ok, err = pcall(aiStep, step)
					if not ok then aiLog("step 오류: " .. tostring(err):sub(1, 60)) end
				end
			elseif Flags.AutoFarm and isAlive() then
				pcall(manualFarmStep, step)
			elseif Flags.KillAura and isAlive() then
				pcall(killAuraStep)
			end
			if Flags.AntiMacro then pcall(solveMacro) end
		end

		if Flags.AI and plannerAcc >= 1.5 then
			plannerAcc = 0
			task.spawn(aiPlanner)
		end

		if slowAcc >= 5 then
			slowAcc = 0
			if not Flags.AI then
				if Flags.AutoEquip and isAlive() then task.spawn(pcall, equipBestGear) end
				if Flags.AutoStats and not maintBusy then
					maintBusy = true
					task.spawn(function() pcall(allocateStats, Flags.StatMode) maintBusy = false end)
				end
				if Flags.AutoQuest and not questBusy then
					questBusy = true
					task.spawn(function()
						questTick(function(m) notify(m) end)
						task.wait(10)
						questBusy = false
					end)
				end
			end
			if Flags.AutoClaim and os.clock() - (AI.LastClaim or 0) > 120 then
				AI.LastClaim = os.clock()
				callRemoteAsync("ClaimIndexReward", "*", "*")
				callRemoteAsync("ClaimMobIndexReward", "*")
			end
		end

		if espAcc >= 0.25 then
			espAcc = 0
			if Flags.MobESP or Flags.PlayerESP or next(espMap) then pcall(updateESP) end
		end

		if Flags.AntiAFK and afkAcc >= 50 then
			afkAcc = 0
			antiAfkPulse()
		end
	end))
end

bind(LP.CharacterAdded:Connect(function(c)
	Combat.Target = nil
	retreatSince = nil
	table.clear(noclipTouched)
	task.wait(1.5)
	if Flags.AI or Flags.AutoEquip or Flags.AutoFarm then
		lastGearCheck = 0
		pcall(equipBestGear)
	end
end))

---------------------------------------------------------------------
-- 탭 구성
---------------------------------------------------------------------
local L = {}
-- 탭 구성은 별도 함수로 분리 (메인 청크 로컬 레지스터 200개 제한)
;(function()
	local function mobOptions()
		local list = {}
		for k, cfg in pairs(MobDB) do
			if k ~= "Dummy" and cfg.Health < 1e6 then
				table.insert(list, { value = k, label = ("%s  Lv%d%s"):format(k, cfg.Level, cfg.Boss ~= "None" and "  [보스]" or ""), lv = cfg.Level })
			end
		end
		table.sort(list, function(a, b) if a.lv ~= b.lv then return a.lv < b.lv end return a.value < b.value end)
		return list
	end

	-- 정보
	local tInfo = addTab("정보")
	tInfo:Section("캐릭터")
	L.Info = tInfo:Label("불러오는 중")
	tInfo:Section("세션")
	L.Session = tInfo:Label("")
	if buildWarning or #missingRemotes > 0 then
		tInfo:Section("경고")
		tInfo:Label(table.concat({ buildWarning or "", #missingRemotes > 0 and ("없는 리모트: " .. table.concat(missingRemotes, ", ")) or "" }, "\n"))
	end

	-- 전투
	local tCombat = addTab("전투")
	tCombat:Section("자동 사냥")
	tCombat:Dropdown("FarmMobs", "사냥할 몹", mobOptions, true)
	tCombat:Toggle("FarmBoss", "내 레벨 이하 보스 포함")
	tCombat:Toggle("AutoFarm", "자동 사냥", function(v)
		if v and Flags.AI then Elements.AI.Set(false) end
		Combat.Target = nil
	end)
	tCombat:Toggle("AutoDistance", "자동 위치 (사거리 끝 + 머리 위, 피격 대폭 감소)")
	tCombat:Toggle("SmartPos", "스마트 위치 (여러 마리 동시 타격)")
	tCombat:Slider("FarmDistance", "수동 거리 (자동 위치 꺼짐일 때)", 1.5, 10, 0.5)
	tCombat:Slider("FarmHeight", "수동 높이 (자동 위치 꺼짐일 때, 3 초과는 안 닿음)", -3, 3, 0.5)
	tCombat:Slider("MoveSpeed", "이동 속도 (0 = 순간이동)", 0, 300, 10)
	tCombat:Section("전투 보조")
	tCombat:Toggle("KillAura", "킬 아우라 (근처 몹 자동 공격, 이동 없음)")
	tCombat:Toggle("AutoSkill", "자동 룬 스킬")
	tCombat:Toggle("AutoEquip", "최고 장비 자동 장착")
	tCombat:Button("지금 최고 장비 장착", function() lastGearCheck = 0 equipBestGear() notify("장비 확인 완료") end)
	L.SkillInfo = tCombat:Label("스킬: 스캔 전")
	tCombat:Button("스킬 다시 스캔", function()
		scanSkills()
		local names = {}
		for _, s in ipairs(SkillBinds) do table.insert(names, ("%s [%s, %.1fs]"):format(s.Name, s.Key.Name, s.Cooldown)) end
		L.SkillInfo("스킬: " .. (#names > 0 and table.concat(names, ", ") or "없음"))
	end)

	-- 퀘스트
	local tQuest = addTab("퀘스트")
	tQuest:Toggle("AutoQuest", "자동 퀘스트 (수락, 대화, 완료)")
	tQuest:Label("지원 목표: 몹 처치, 대화, 레벨, 전리품(몹 사냥). 아이템 제출, 오브젝트 상호작용 퀘스트는 건너뜀")
	tQuest:Button("지금 한 번 처리", function()
		local did = questTick(function(m) notify(m) end)
		if not did then notify("처리할 퀘스트 없음") end
	end)
	L.QuestInfo = tQuest:Label("")
	tQuest:Button("퀘스트 목록 새로고침", function()
		local lines = {}
		local act = questsFolder("Active")
		for _, q in ipairs(act and act:GetChildren() or {}) do
			local r = questReady(q.Name)
			table.insert(lines, ("진행: %s %s"):format(q.Name, r == true and "[완료 가능]" or r == nil and "[판정 불가]" or ""))
		end
		if type(QuestLib) == "table" then
			local lv = myLevel()
			for name, def in pairs(QuestLib) do
				if type(def) == "table" and not questActive(name) and not questDone(name) then
					table.insert(lines, ("가능: %s (Lv%s)%s"):format(name, tostring(def.Level), (tonumber(def.Level) or 1) > lv and " 레벨 부족" or (questReqSupported(def) and "" or " 미지원")))
				end
			end
		end
		L.QuestInfo(#lines > 0 and table.concat(lines, "\n") or "없음")
	end)

	-- 스탯
	local tStats = addTab("스탯")
	tStats:Dropdown("StatMode", "자동 분배 방식", function()
		return { { value = "AI 최적", label = "AI 최적 (민첩75 -> 경험 -> 힘)" },
			{ value = "균형", label = "균형 (힘50 경험25 체력15 민첩10)" }, { value = "공격", label = "공격 (힘75 민첩25)" },
			{ value = "경험치", label = "경험치 (경험60 힘40)" }, { value = "탱커", label = "탱커 (체력55 힘45)" } }
	end, false)
	tStats:Toggle("AutoStats", "스탯 자동 분배")
	L.StatInfo = tStats:Label("")
	for _, stat in ipairs({ "Strength", "Constitution", "Dexterity", "Experience" }) do
		tStats:Button(stat .. " +1", function() callRemote("AllocatePoints", stat, 1) end)
		tStats:Button(stat .. " +10", function() callRemote("AllocatePoints", stat, math.min(10, myPoints())) end)
	end

	-- 이동
	local tMove = addTab("이동")
	tMove:Toggle("WalkSpeedOn", "이동 속도 고정")
	tMove:Slider("WalkSpeed", "이동 속도", 16, 200, 1)
	tMove:Toggle("JumpOn", "점프력 고정")
	tMove:Slider("JumpPower", "점프력", 50, 300, 5)
	tMove:Toggle("InfJump", "무한 점프")
	tMove:Toggle("Noclip", "노클립")
	tMove:Toggle("Fly", "비행 (조이스틱 방향 + 카메라 각도로 상하)")
	tMove:Slider("FlySpeed", "비행 속도", 20, 300, 5)

	-- 텔레포트
	local tTP = addTab("텔레포트")
	local zoneCache = {}
	local function zoneOptions()
		local out = {}
		table.clear(zoneCache)
		for _, t in ipairs(TeleportsFolder and TeleportsFolder:GetChildren() or {}) do
			local cfgMod = t:FindFirstChild("Config")
			local cfg = cfgMod and safeRequire(cfgMod)
			if type(cfg) == "table" and typeof(cfg.TP) == "Vector3" then
				zoneCache[t.Name] = cfg.TP
				table.insert(out, { value = t.Name, label = ("%s (%s)%s"):format(cfg.NameKR or t.Name, t.Name, cfg.Level and ("  Lv" .. tostring(cfg.Level)) or ""), lv = tonumber(cfg.Level) or 0 })
			end
		end
		table.sort(out, function(a, b) return a.lv < b.lv end)
		return out
	end
	tTP:Dropdown("ZonePick", "지역", zoneOptions, false)
	tTP:Button("지역으로 이동", function()
		local p = zoneCache[Flags.ZonePick]
		if p then teleport(p + Vector3.new(0, 3, 0)) else notify("지역을 먼저 고르세요") end
	end)
	local function npcOptions()
		local out = {}
		for _, n in ipairs(NPCFolder and NPCFolder:GetChildren() or {}) do
			if n:IsA("Model") then table.insert(out, { value = n.Name, label = n.Name }) end
		end
		table.sort(out, function(a, b) return a.value < b.value end)
		return out
	end
	tTP:Dropdown("NPCPick", "NPC", npcOptions, false)
	tTP:Button("NPC 로 이동", function()
		local n = NPCFolder and NPCFolder:FindFirstChild(tostring(Flags.NPCPick))
		if n then local p = n:GetPivot().Position teleport(CFrame.new(p + Vector3.new(0, 3, 5), p)) else notify("NPC 를 먼저 고르세요") end
	end)
	tTP:Dropdown("MobPick", "몹 스폰 지점", mobOptions, false)
	tTP:Button("몹 지점으로 이동", function()
		local p = Atlas[Flags.MobPick]
		if p then teleport(p + Vector3.new(0, 4, 0)) else notify("이 몹 위치를 아직 모름") end
	end)
	tTP:Button("마을 (안전 지점)", function() teleport(SAFE_SPOT) end)
	tTP:Button("회복 분수", function()
		for _, e in pairs(Fountains) do teleport(e.Pos + Vector3.new(0, 3, 0)) return end
	end)

	-- 상점
	local tShop = addTab("상점")
	tShop:Label("숲 상점 NPC 앞으로 잠깐 이동해서 사고 원래 자리로 돌아옴")
	local function shopOptions()
		local out = {}
		for _, it in ipairs(shopItems()) do
			table.insert(out, { value = it.Type .. "|" .. it.Name, label = ("%s  %s골드  Lv%d"):format(it.Name, it.Gold and fmtNum(it.Gold) or "?", it.Level) })
		end
		return out
	end
	tShop:Dropdown("ShopPick", "상품", shopOptions, false)
	tShop:Button("1개 구매", function()
		local v = Flags.ShopPick
		if type(v) ~= "string" then notify("상품을 먼저 고르세요") return end
		local typ, name = v:match("^(.-)|(.+)$")
		local ok, msg = buyFromShop(typ, name, 1)
		notify(("구매 %s: %s %s"):format(name, ok and "성공" or "실패", msg and tostring(msg) or ""))
	end)

	-- 기타
	local tMisc = addTab("기타")
	tMisc:Toggle("AntiMacro", "매크로 검사 뜨면 알리고 사냥 정지")
	tMisc:Toggle("AntiAFK", "잠수 이동 방지")
	tMisc:Toggle("AutoClaim", "도감 보상 자동 수령")
	tMisc:Input("입력", "코드 입력", function(code)
		if code == "" then return end
		local ok, res = callRemote("RedeemCode", code)
		local msg = type(res) == "table" and (res.Key or (res.Ok and "성공")) or tostring(res)
		notify("코드 " .. code .. ": " .. tostring(msg))
	end)
	tMisc:Toggle("MobESP", "몹 ESP")
	tMisc:Toggle("PlayerESP", "플레이어 ESP")
	tMisc:Slider("ESPRange", "ESP 거리", 50, 2000, 50)
	tMisc:Toggle("LowGfx", "저사양 그래픽", function(v) setLowGfx(v) end)
	tMisc:Slider("FPSCap", "FPS 제한", 15, 240, 5, function(v) if setfpscap then pcall(setfpscap, v) end end)
	tMisc:Button("재접속", function() TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LP) end)
	tMisc:Button("현재 좌표 복사", function()
		local r = getRoot()
		if r and setclipboard then
			local p = r.Position
			setclipboard(("Vector3.new(%.1f, %.1f, %.1f)"):format(p.X, p.Y, p.Z))
			notify("복사됨")
		end
	end)
	tMisc:Button("설정 저장", function() notify(saveJSON(CONFIG_FILE, Flags) and "저장됨" or "저장 실패 (파일 함수 없음)") end)
	tMisc:Button("설정 불러오기", function()
		local d = loadJSON(CONFIG_FILE)
		if type(d) ~= "table" then notify("저장된 설정 없음") return end
		for k, v in pairs(d) do
			if k ~= "AI" and k ~= "AutoFarm" and Elements[k] then Elements[k].Set(v) elseif Flags[k] ~= nil and type(Flags[k]) == type(v) then Flags[k] = v end
		end
		notify("불러옴 (자동 사냥, AI 는 꺼진 상태로 유지)")
	end)
	tMisc:Button("스크립트 종료", function() Hub.Unload() end)

	-- AI (마지막)
	local tAI = addTab("AI 오토팜")
	tAI:Label("<b>AI 스마트 오토팜</b>\n몹마다 실제 XP/초를 재서 가장 효율 좋은 사냥터를 스스로 고르고, 퀘스트, 스탯, 장비, 상점, 회복, 매크로 검사까지 알아서 처리. 학습 기록은 RuneHub/ai_memory.json 에 저장")
	tAI:Toggle("AI", "AI 오토팜 켜기", function(v)
		if v then
			if Flags.AutoFarm then Elements.AutoFarm.Set(false) end
			AI.State, AI.Focus, AI.LastMaint, AI.LastQuest = "시작", nil, 0, 0
			retreatSince = nil
			aiLog("AI 시작 (Lv" .. myLevel() .. ")")
		else
			aiCommitWindow(true)
			aiSave()
			AI.State = "꺼짐"
			Combat.Target = nil
		end
	end)
	L.AI = tAI:Label("")
	L.AIRank = tAI:Label("")
	L.AILog = tAI:Label("")
	tAI:Section("세부 설정")
	tAI:Toggle("AIQuests", "퀘스트 자동 진행")
	tAI:Toggle("AIStats", "스탯 자동 분배 (스탯 탭 방식)")
	tAI:Toggle("AIGear", "최고 장비 자동 장착")
	tAI:Toggle("AIShop", "상점 업그레이드 자동 구매")
	tAI:Toggle("AICraft", "룬, 무기 자동 제작")
	tAI:Toggle("AIExplore", "새 몹 효율 탐색")
	tAI:Toggle("AISkill", "룬 스킬 사용")
	tAI:Toggle("AIBoss", "보스 포함")
	tAI:Slider("AIMargin", "레벨 여유 (내 레벨 + n 까지 사냥)", 0, 20, 1)
	tAI:Slider("AIRetreat", "후퇴 HP %", 10, 70, 5)
	tAI:Slider("AIResume", "재개 HP %", 50, 100, 5)
	tAI:Slider("AITopUp", "분수 보충 HP % (0 = 안 함)", 0, 95, 5)
	tAI:Button("지금 제작 시도", function()
		local n = autoCraft(function(m) notify(m) end)
		notify(n > 0 and ("제작 " .. n .. "개") or "제작할 게 없음 (재료 부족 또는 이미 더 좋은 장비)")
	end)
	tAI:Button("학습 기록 초기화", function()
		table.clear(AI.Rates)
		table.clear(AI.Danger)
		aiSave()
		notify("AI 학습 기록 초기화")
	end)
end)()

---------------------------------------------------------------------
-- UI 갱신
---------------------------------------------------------------------
task.spawn(function()
	scanSkills()
	while Hub.Running do
		pcall(function()
			local h = getHum()
			local lv, xp = myLevel(), myXP()
			local need = xpNeed(lv)
			L.Info(("레벨 %d   XP %s / %s\n골드 %s   처치 %s   포인트 %d\n룬 %s   무기 %s\nHP %s"):format(
				lv, fmtNum(xp), need and fmtNum(need) or "?", fmtNum(myGold()), fmtNum(myKills()), myPoints(),
				tostring(dval("ActiveArmor")), heldWeapon() and heldWeapon().Name or "-",
				h and ("%d / %d"):format(math.floor(h.Health), math.floor(h.MaxHealth)) or "-"))
			local el = os.clock() - Session.Start
			local xph = Session.XP / math.max(el, 1) * 3600
			local eta = need and xph > 0 and (need - xp) / (xph / 3600) or nil
			L.Session(("경과 %s\n획득 XP %s (%s/시간)\n처치 %d   골드 +%s   레벨 +%d\n다음 레벨까지 %s"):format(
				fmtTime(el), fmtNum(Session.XP), fmtNum(xph), myKills() - Session.Kills0, fmtNum(myGold() - Session.Gold0),
				lv - Session.Level0, fmtTime(eta)))
			L.StatInfo(("남은 포인트 %d\n힘 %s/%d  체력 %s/%d  민첩 %s/%d  경험 %s/%d"):format(myPoints(),
				tostring(dval("Attributes.Strength")), STAT_CAPS.Strength, tostring(dval("Attributes.Constitution")), STAT_CAPS.Constitution,
				tostring(dval("Attributes.Dexterity")), STAT_CAPS.Dexterity, tostring(dval("Attributes.Experience")), STAT_CAPS.Experience))
			local fcfg = AI.Focus and MobDB[AI.Focus]
			local fr = AI.Focus and AI.Rates[AI.Focus]
			L.AI(("상태: %s\n목표: %s%s\n측정 XP/초: %s   내 DPS: %.1f\n세션 %s XP/시간, 다음 레벨 %s"):format(
				AI.State, tostring(AI.Focus or "-"), fcfg and (" (Lv" .. fcfg.Level .. ")") or "",
				fr and string.format("%.1f (%d회)", fr.ema, fr.n) or "측정 중", Combat.DPS, fmtNum(xph), fmtTime(eta)))
			if AI.LastCands then
				table.sort(AI.LastCands, function(a, b) return (a.Score or 0) > (b.Score or 0) end)
				local lines = { "후보 순위" }
				for i = 1, math.min(5, #AI.LastCands) do
					local c = AI.LastCands[i]
					local r = AI.Rates[c.Key]
					table.insert(lines, ("%d. %s Lv%d  점수 %.1f%s"):format(i, c.Key, c.Cfg.Level, c.Score or 0, r and (" 실측 " .. string.format("%.1f", r.ema)) or " 추정"))
				end
				L.AIRank(table.concat(lines, "\n"))
			end
			L.AILog(#AI.Logs > 0 and table.concat(AI.Logs, "\n") or "기록 없음")
		end)
		task.wait(0.5)
	end
end)

---------------------------------------------------------------------
-- 종료
---------------------------------------------------------------------
function Hub.Unload()
	if not Hub.Running then return end
	Hub.Running = false
	for k in pairs(Flags) do if type(Flags[k]) == "boolean" then Flags[k] = false end end
	pcall(aiSave)
	for _, c in ipairs(Hub.Conns) do pcall(function() c:Disconnect() end) end
	table.clear(Hub.Conns)
	for p in pairs(noclipTouched) do
		if p.Parent and (p.Name == "HumanoidRootPart" or p.Name == "Torso" or p.Name == "Head") then p.CanCollide = true end
	end
	for k in pairs(espMap) do clearESP(k) end
	setLowGfx(false)
	for _, f in ipairs(Hub.Cleanup) do pcall(f) end
	if genv.RuneHub == Hub then genv.RuneHub = nil end
end
bind(CloseBtn.MouseButton1Click:Connect(function() Main.Visible = false notify("숨김. 왼쪽 R 버튼으로 다시 열기, 종료는 기타 탭") end))

-- 다른 스크립트나 콘솔에서 상태 확인, 토글 조작용
Hub.Flags, Hub.Elements, Hub.AI, Hub.Combat, Hub.Session, Hub.MobDB, Hub.Atlas = Flags, Elements, AI, Combat, Session, MobDB, Atlas
Hub.Api = {
	QuestTick = questTick, Allocate = allocateStats, EquipBest = function() lastGearCheck = 0 equipBestGear() end,
	ScanSkills = function() scanSkills() return SkillBinds end, Teleport = teleport, Notify = notify,
	Candidates = function() return aiCandidates() end,
	Craft = autoCraft, Smithery = smitheryList, ZoneCaps = ZONE_CAPS,
}

notify("RuneHub 로드 완료" .. (buildWarning and ("\n" .. buildWarning) or ""), 6)
