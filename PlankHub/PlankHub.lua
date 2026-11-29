-- 판자 격파 허브 v2.1 (로블록스 "한국 판자 격파하기")
-- 측정 환경: PlaceId 117602209759115, PlaceVersion 682, Delta 1.0.747, 2026-11-30
-- 서버 규칙 (이번 세션 실측):
--   CrashObjectBroken(model): 히트 없이 즉시 보상, 플레이어당 약 1초 1회 (0.3초 간격 5회 중 2회 인정),
--     World 속성과 무관하게 3세계 판자 인정, 판자 Main 5스터드 앞에서 인정
--   TrainingTiming(Id, t): 서버가 t 시점으로 판정. TimingMath로 계산한 Perfect 시점 10초 13회 전부 Perfect
--   TowerRequest("Hit") 0.1초 간격: 15초에 11층
--   Collectible: firetouchinterest 1220스터드 원격 인정 / ProximityPrompt는 근접 필요
--   SecretQuest("Accept"|"Claim", 체인): 원격 인정
--   Climb: Start -> CP_1..CP_5 -> Finish 터치, 15초 이상이면 클리어 (17.4초 기록)
--   WorldTravel("Travel", n): 선장 5스터드 앞에서 인정
--   AbilityUpgrade("Try", 능력, 효과): 원격 인정, 쿨다운 1초

if getgenv().PlankHub and getgenv().PlankHub.Unload then
	pcall(getgenv().PlankHub.Unload)
end

local GAME = {
	PlaceId = 117602209759115,
	MeasuredPlaceVersion = 682,
	BreakInterval = 1.03,
	BreakStandOffset = 5,
	FightHitInterval = 0.1,
	TrainClickGap = 0.26, -- CLICK_COOLDOWN 0.25
	TrainMaxBack = 0.6, -- MAX_LAG 0.75
	TrainAhead = 0.1, -- FUTURE_TOLERANCE 0.15
	ClimbMinTime = 16, -- MIN_TIME 15
	ActivityPing = 14, -- 서버 AFK 판정 300초, 클라 핑 15초
	FILE_MAIN = "PlankHub2.lua",
	FILE_SETTINGS = "PlankHub2_settings.json",
	FILE_LOG = "PlankHub2_log.txt",
	URL_MAIN = "https://raw.githubusercontent.com/1xyoz/1xyoz-script/main/PlankHub/PlankHub.lua",
}
local AUTOEXEC_SRC = [[-- 판자 격파 허브 자동 실행 (PlankHub2)
if game.PlaceId ~= 117602209759115 then return end
task.spawn(function()
	if not game:IsLoaded() then game.Loaded:Wait() end
	task.wait(6)
	if getgenv().PlankHub and getgenv().PlankHub.Running then return end
	local src = isfile("PlankHub2.lua") and readfile("PlankHub2.lua")
	if not src then
		local ok, r = pcall(game.HttpGet, game, "https://raw.githubusercontent.com/1xyoz/1xyoz-script/main/PlankHub/PlankHub.lua")
		if ok then src = r writefile("PlankHub2.lua", r) end
	end
	if src then loadstring(src)() end
end)
]]

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local GuiService = game:GetService("GuiService")
local LP = Players.LocalPlayer

if game.PlaceId ~= GAME.PlaceId then
	warn("[판자 허브] 다른 게임입니다: " .. tostring(game.PlaceId))
	return
end

local Remotes = RS:WaitForChild("Remotes", 30)
local Mods = RS:WaitForChild("Modules", 30)
assert(Remotes and Mods, "[판자 허브] Remotes/Modules 없음")

local function req(inst)
	local ok, m = pcall(require, inst)
	return ok and m or nil
end
local C = Mods.Config
local Cfg = {
	Crash = req(C.CrashObjectConfig),
	World = req(C.WorldConfig),
	Talent = req(C.TalentConfig),
	Aura = req(C.AuraConfig),
	Ability = req(C.AbilityConfig),
	AbilityUp = req(C.AbilityUpgradeConfig),
	Poomsae = req(C.PoomsaeConfig),
	PoomUp = req(C.PoomsaeUpgradeConfig),
	Sky = req(C.SkyShopConfig),
	Space = req(C.SpaceShopConfig),
	Quest = req(C.QuestConfig),
	Golden = req(C.GoldenPlankConfig),
	Giant = req(C.GiantPlankConfig),
	Contest = req(C.ContestConfig),
	Collect = req(C.CollectibleConfig),
	Totem = req(C.TotemConfig),
	WalkSpeed = req(C.WalkSpeedConfig),
	Level = req(C.LevelConfig),
	Belt = req(C.BeltConfig),
	Mastery = req(C.MasteryConfig),
	Puzzle = req(C.PuzzleConfig),
}
for k, v in pairs(Cfg) do
	if not v then warn("[판자 허브] 설정 모듈 로드 실패: " .. k) end
end
local TM = req(Mods.Utils.TimingMath)
local PD = req(Mods.Client.Data.PlayerData)
assert(Cfg.Crash and TM and PD, "[판자 허브] 핵심 모듈 로드 실패")

if game.PlaceVersion ~= GAME.MeasuredPlaceVersion then
	warn(("[판자 허브] 게임 버전 %d (측정 %d). 서버 규칙이 바뀌었을 수 있음"):format(game.PlaceVersion, GAME.MeasuredPlaceVersion))
end

-----------------------------------------------------------------------
-- 허브 상태, 정리
-----------------------------------------------------------------------
local Hub = { Running = true, Conns = {}, Job = "대기", Stats = {} }
getgenv().PlankHub = Hub

local function connect(sig, fn)
	local c = sig:Connect(fn)
	table.insert(Hub.Conns, c)
	return c
end

-----------------------------------------------------------------------
-- 로그
-----------------------------------------------------------------------
local LogLines, logDirty = {}, false
local lastMsg, lastCount = nil, 0
local function log(msg)
	local stamp = os.date("%H:%M:%S")
	if msg == lastMsg and #LogLines > 0 then
		lastCount += 1
		LogLines[#LogLines] = ("%s %s (x%d)"):format(stamp, msg, lastCount)
	else
		lastMsg, lastCount = msg, 1
		table.insert(LogLines, stamp .. " " .. msg)
		while #LogLines > 400 do table.remove(LogLines, 1) end
	end
	logDirty = true
end
Hub.Log = log

-----------------------------------------------------------------------
-- 설정
-----------------------------------------------------------------------
local Defaults = {
	AutoBreak = true, BreakTarget = "auto", AutoWorld = true,
	AutoTrain = true,
	AutoGolden = true, AutoGiant = true, AutoContest = true, AutoMeteor = true, AutoGuardian = true,
	AutoTreasure = true, AutoMysteryBox = true, AutoMerchant = true,
	AutoTower = true, TowerEveryMin = 30,
	AutoClimb = true, AutoCollect = true, AutoPuzzleChests = true,
	AutoMissions = true, AutoBounty = true, AutoDaily = true, AutoQuests = true,
	AutoAbilityUp = true, AbilityUpCashRatio = 20,
	AutoAbilityBuy = true, AutoPoomsae = true, AutoWalkSpeedBuy = true, AutoSkyShop = true,
	AutoTotem = true, AutoBuyTotem = true, StoneReserve = 10,
	AutoStoneBuy = true, AutoTalent = false, TalentTarget = "CosmicWill",
	MasteryFarm = false, MasteryCap = 300, AutoShield = true, AutoPuzzle = true,
	AutoAura = false,
	AntiAfk = true, AutoReexec = true, AutoRejoin = false,
	SpeedOn = false, Speed = 60, JumpOn = false, Jump = 80, Noclip = false, InfJump = false, Fly = false, FlySpeed = 80,
	HideOthers = false, NoRender = false, FpsCap = 60,
	Minimized = false,
}
local S = {}
for k, v in pairs(Defaults) do S[k] = v end
pcall(function()
	if isfile and isfile(GAME.FILE_SETTINGS) then
		local saved = HttpService:JSONDecode(readfile(GAME.FILE_SETTINGS))
		for k, v in pairs(saved) do
			if Defaults[k] ~= nil and type(v) == type(Defaults[k]) then S[k] = v end
		end
	end
end)
local saveAt = 0
local function save() saveAt = os.clock() + 1 end
Hub.Settings = S

-----------------------------------------------------------------------
-- 플레이어 데이터 (Replica)
-----------------------------------------------------------------------
local Replica
local function findReplica()
	local getup = debug.getupvalues or getupvalues
	if not getup then return nil end
	for _, f in pairs(PD) do
		if type(f) == "function" then
			local ok, ups = pcall(getup, f)
			if ok then
				for _, u in pairs(ups) do
					if type(u) == "table" and rawget(u, "Data") and rawget(u, "Tags") then return u end
				end
			end
		end
	end
end
local function D(key, default)
	if not Replica then Replica = findReplica() end
	local v
	if Replica then v = Replica.Data[key] else
		local ok, r = pcall(PD.Get, key)
		v = ok and r or nil
	end
	if v == nil then return default end
	return v
end
Hub.D = D

-----------------------------------------------------------------------
-- 공통 유틸
-----------------------------------------------------------------------
local function now() return workspace:GetServerTimeNow() end
local function today() return math.floor((now() + 9 * 3600) / 86400) end

local function hrp()
	local ch = LP.Character
	local h = ch and ch:FindFirstChildOfClass("Humanoid")
	local r = ch and ch:FindFirstChild("HumanoidRootPart")
	if h and r and h.Health > 0 then return r, h, ch end
end

local function tp(cf)
	local r = hrp()
	if not r then return false end
	r.CFrame = cf
	r.AssemblyLinearVelocity = Vector3.zero
	return true
end

local function fire(name, ...)
	local r = Remotes:FindFirstChild(name)
	if not r then log("리모트 없음: " .. name) return false end
	local ok, e = pcall(r.FireServer, r, ...)
	if not ok then log(name .. " 전송 실패: " .. tostring(e)) end
	return ok
end

local function partOf(inst)
	if not inst then return nil end
	if inst:IsA("BasePart") then return inst end
	if inst:IsA("Model") then return inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true) end
	return inst:FindFirstChildWhichIsA("BasePart", true)
end

local function touch(part)
	local r = hrp()
	if not (r and part and part:IsA("BasePart")) then return end
	pcall(firetouchinterest, r, part, 0)
	task.wait(0.05)
	pcall(firetouchinterest, r, part, 1)
end

local function firePromptNear(prompt, offset)
	local p = prompt and prompt.Parent
	local part = partOf(p)
	if not part then return false end
	tp(part.CFrame * CFrame.new(0, 2, offset or 4))
	task.wait(0.35)
	local ok = pcall(fireproximityprompt, prompt)
	return ok
end

local function pathFind(root, list)
	local cur = root
	for _, n in ipairs(list) do
		cur = cur and cur:FindFirstChild(n)
	end
	return cur
end

local function fmt(n)
	if type(n) ~= "number" then return tostring(n) end
	if n ~= n or n == math.huge then return "?" end
	local a = math.abs(n)
	if a < 1e4 then return tostring(math.floor(n)) end
	local units = { { 1e20, "해" }, { 1e16, "경" }, { 1e12, "조" }, { 1e8, "억" }, { 1e4, "만" } }
	if a >= 1e24 then return ("%.2e"):format(n) end
	for _, u in ipairs(units) do
		if a >= u[1] then return ("%.2f%s"):format(n / u[1], u[2]) end
	end
	return tostring(n)
end

-- 서버 이벤트 수신 공통
local Ev = {}
local lastRun = {}
local function onRemote(name, fn)
	local r = Remotes:FindFirstChild(name)
	if r and r:IsA("RemoteEvent") then connect(r.OnClientEvent, fn) end
end

-----------------------------------------------------------------------
-- 세계 이동
-----------------------------------------------------------------------
local function myWorld() return LP:GetAttribute("World") or 1 end
local function captain(world)
	if world == 1 then return pathFind(workspace, { "NPC", "Captain", "HumanoidRootPart" }) end
	return pathFind(workspace, { "World" .. world, "NPC", "Captain", "HumanoidRootPart" })
end
local function travel(target)
	if myWorld() == target then return true end
	local cap = captain(myWorld())
	if not cap then log("선장 없음: " .. myWorld() .. "세계") return false end
	tp(cap.CFrame * CFrame.new(0, 0, -5))
	task.wait(0.6)
	fire("WorldTravel", "Travel", target)
	local t0 = os.clock()
	while myWorld() ~= target and os.clock() - t0 < 5 do task.wait(0.1) end
	if myWorld() == target then log(target .. "세계로 이동") return true end
	log(target .. "세계 이동 실패")
	return false
end

-----------------------------------------------------------------------
-- 격파
-----------------------------------------------------------------------
local CO = workspace:WaitForChild("CrashObjects", 30)
local nextBreak = 0
-- 숙련도: 판자마다 50/300/1500번 격파에 별 1개, 별 1개당 돈 +1%, 별 수 마일스톤에 재능석
-- 훈련 경험치는 격파 대상과 무관하니 다음 별이 가장 가까운 판자를 깬다 (같은 세계 우선)
local function masteryTarget()
	if not Cfg.Mastery then return nil end
	local M = D(Cfg.Mastery.DATA_KEY, {})
	local lvl = D("Level", 1)
	local w = LP:GetAttribute("World") or 1
	local best, bestScore
	for name, o in pairs(Cfg.Crash.Objects) do
		if o.RequiredLevel <= lvl and CO:FindFirstChild(name) then
			local n = M[name] or 0
			local nxt = Cfg.Mastery.GetNext(n)
			if nxt and nxt <= S.MasteryCap then
				local score = (nxt - n) + (((o.World or 1) ~= w) and 1e6 or 0)
				if not bestScore or score < bestScore then best, bestScore = name, score end
			end
		end
	end
	return best
end

local function bestPlankName(ignoreMastery)
	if S.BreakTarget ~= "auto" and Cfg.Crash.Objects[S.BreakTarget] then return S.BreakTarget end
	if S.MasteryFarm and not ignoreMastery then
		local m = masteryTarget()
		if m then return m end
	end
	local lvl = D("Level", 1)
	local best, bestR
	for name, o in pairs(Cfg.Crash.Objects) do
		if o.RequiredLevel <= lvl and (not bestR or o.CashReward > bestR) and CO:FindFirstChild(name) then
			best, bestR = name, o.CashReward
		end
	end
	return best
end
Hub.BestPlank = bestPlankName

local function standAt(model)
	local main = model and model:FindFirstChild("Main")
	if not main then return nil end
	return main.CFrame * CFrame.new(0, 0, GAME.BreakStandOffset)
end

local function breakOnce(model)
	if not model or not model.Parent then return false end
	if os.clock() < nextBreak then return false end
	local r = hrp()
	if not r then return false end
	local stand = standAt(model)
	if not stand then return false end
	if (r.Position - stand.Position).Magnitude > 6 then
		tp(stand)
		task.wait(0.15)
	end
	nextBreak = os.clock() + GAME.BreakInterval
	return fire("CrashObjectBroken", model)
end

-- 황금/대회 판자는 프롬프트로 세션을 시작하고 히트 수 x 쿨다운이 지나야 인정 (추정, 프롬프트 없이 15회 전송 전부 실패 실측)
local PlankSession = req(Mods.Client.Plank.PlankSession)
local function sessionStart(model)
	local main = model and model:FindFirstChild("Main")
	local prompt = main and main:FindFirstChildWhichIsA("ProximityPrompt")
	local stand = standAt(model)
	if not (prompt and stand) then return nil end
	tp(stand)
	task.wait(0.25)
	local wasEnabled = prompt.Enabled
	prompt.Enabled = true
	pcall(fireproximityprompt, prompt)
	prompt.Enabled = wasEnabled
	return os.clock()
end
local function sessionStop()
	if PlankSession and PlankSession.IsActive and PlankSession.IsActive() then pcall(PlankSession.Stop) end
end

local farmPlank
local function farmStep()
	if not S.AutoBreak then return end
	local name = bestPlankName()
	if not name then return end
	if S.AutoWorld and os.clock() - (lastRun.farmTravel or -1e9) > 30 then
		local w = Cfg.Crash.GetWorld and Cfg.Crash.GetWorld(name) or 1
		if myWorld() ~= w then
			lastRun.farmTravel = os.clock()
			travel(w)
		end
	end
	farmPlank = CO:FindFirstChild(name)
	breakOnce(farmPlank)
end

-----------------------------------------------------------------------
-- 훈련 (Perfect 자동)
-----------------------------------------------------------------------
local Train = { st = nil, perfect = 0, sent = 0, golden = 0, paused = false }
onRemote("TrainingTimingState", function(s)
	if type(s) == "table" and type(s.Id) == "number" then
		local ok, st = pcall(TM.FromSnapshot, s)
		if ok then Train.st = st end
	end
end)
onRemote("TrainingGolden", function(g) if g == true then Train.golden += 1 end end)

local TOOL_TRAIN = "훈련"
local function ensureTrainTool()
	local r, hum, ch = hrp()
	if not r then return false end
	if ch:FindFirstChild(TOOL_TRAIN) then return true end
	local tool = LP.Backpack:FindFirstChild(TOOL_TRAIN)
	if tool then
		Train.st = nil
		hum:EquipTool(tool)
		return true
	end
	return false
end

local function nextPerfect(st, after)
	local best
	for _, p in ipairs({ st.Zone, 2 - st.Zone }) do
		local base = st.AnchorTime + ((p - st.AnchorPhase) % 2) * st.Swing
		local k = math.ceil((after - base) / (2 * st.Swing))
		local t = base + 2 * k * st.Swing
		if not best or t < best then best = t end
	end
	return best
end

task.spawn(function()
	while Hub.Running do
		local waitFor = 0.1
		if S.AutoTrain and not Train.paused then
			local ok, e = pcall(function()
				if not ensureTrainTool() then return end
				local st = Train.st
				if not st then return end
				local t0 = now()
				local after = math.max(st.AnchorTime + GAME.TrainClickGap, t0 - GAME.TrainMaxBack)
				local t = nextPerfect(st, after)
				if t <= t0 + GAME.TrainAhead then
					local j = TM.Judge(st, t)
					local id = st.Id
					TM.Advance(st, t, j)
					if fire("TrainingTiming", id, t) then
						Train.sent += 1
						if j == "Perfect" then Train.perfect += 1 end
					end
					waitFor = 0.03
				else
					waitFor = math.clamp(t - t0 - GAME.TrainAhead, 0.02, 0.1)
				end
			end)
			if not ok then log("훈련 오류: " .. tostring(e)) waitFor = 1 end
		end
		task.wait(waitFor)
	end
end)

-----------------------------------------------------------------------
-- 서버 전투 공용 (탑, 대왕 판자, 유성, 수호자)
-----------------------------------------------------------------------
local function hitLoop(remoteName, untilFn, maxTime)
	local t0 = os.clock()
	local hits = 0
	while Hub.Running and os.clock() - t0 < maxTime and not untilFn() do
		fire(remoteName, "Hit")
		hits += 1
		task.wait(GAME.FightHitInterval)
	end
	return hits
end

-----------------------------------------------------------------------
-- 이벤트 상태 수신
-----------------------------------------------------------------------
Ev.golden = { doneTarget = nil, won = false }
onRemote("GoldenPlank", function(uid)
	if uid == LP.UserId then Ev.golden.won = true log("황금 판자 획득!") end
end)

Ev.giant = { joined = false, ret = false }
onRemote("GiantPlank", function(kind)
	if kind == "Joined" then Ev.giant.joined = true end
	if kind == "Return" or kind == "Failed" then Ev.giant.ret = true end
end)

Ev.contest = { invite = nil, joined = nil, ended = true }
onRemote("Contest", function(kind, a1)
	if kind == "Invite" then
		Ev.contest.invite = os.clock()
		if S.AutoContest then fire("Contest", "Join") log("대회 참가 요청: " .. tostring(a1)) end
	elseif kind == "Joined" then
		Ev.contest.joined = os.clock()
		Ev.contest.ended = false
	elseif kind == "End" or kind == "Left" or kind == "Cancel" then
		Ev.contest.ended = true
	elseif kind == "Reward" then
		log("대회 보상: " .. tostring(a1))
	end
end)

local function worldFightState(name)
	local st = { endAt = 0, joined = false, done = false }
	onRemote(name, function(kind, a1)
		if kind == "Appeared" then st.endAt = tonumber(a1) or (now() + 60) st.done = false st.joined = false
		elseif kind == "Joined" then st.joined = true
		elseif kind == "Rewarded" then st.done = true log(name .. " 보상 +" .. fmt(a1))
		elseif kind == "Return" then st.done = true
		elseif kind == "Ended" then st.endAt = 0 st.done = true end
	end)
	return st
end
Ev.meteor = worldFightState("Meteor")
Ev.guardian = worldFightState("Guardian")

Ev.treasure = { endAt = 0 }
onRemote("Treasure", function(kind, a1)
	if kind == "Appeared" then Ev.treasure.endAt = (tonumber(a1) and a1 > 1e9) and a1 or (now() + 90)
	elseif kind == "Ended" then Ev.treasure.endAt = 0
	elseif kind == "Opened" then Hub.Stats.chests = (Hub.Stats.chests or 0) + 1 end
end)

Ev.box = { opened = false }
onRemote("MysteryBox", function(kind, a1, a2, a3)
	-- Opened(상자, 보상 종류, 양, 추가값)
	if kind == "Appeared" then Ev.box.opened = false
	elseif kind == "Opened" then Ev.box.opened = true log(("미스터리 상자: %s %s"):format(tostring(a2), fmt(a3))) end
end)

Ev.tower = { done = true, floor = 0 }
onRemote("TowerRequest", function(kind, a1)
	if kind == "Floor" then Ev.tower.floor = tonumber(a1) or Ev.tower.floor
	elseif kind == "Failed" or kind == "Return" or kind == "Locked" or kind == "Full" then Ev.tower.done = true end
end)

onRemote("Totem", function(kind) Ev.totemReply = kind end)

Ev.climb = { finished = false }
onRemote("Climb", function(kind) if kind == "Finished" then Ev.climb.finished = true end end)

-----------------------------------------------------------------------
-- 작업 (위치를 쓰는 일은 한 번에 하나)
-----------------------------------------------------------------------
local Jobs = {}
local function job(name, prio, want, run)
	table.insert(Jobs, { name = name, prio = prio, want = want, run = run })
	table.sort(Jobs, function(a, b) return a.prio < b.prio end)
end

-- 1. 대왕 판자
job("대왕 판자", 1, function()
	if not S.AutoGiant or not Cfg.Giant then return false end
	local active = RS:GetAttribute(Cfg.Giant.ATTRIBUTE_ACTIVE)
	local inviteEnd = RS:GetAttribute(Cfg.Giant.ATTRIBUTE_INVITE_END) or 0
	return active == true and now() < inviteEnd and not Ev.giant.joined
end, function()
	Ev.giant.joined, Ev.giant.ret = false, false
	fire("GiantPlank", "Join")
	local t0 = os.clock()
	while not Ev.giant.joined and os.clock() - t0 < 5 do task.wait(0.1) end
	if not Ev.giant.joined then log("대왕 판자 참가 응답 없음") return end
	log("대왕 판자 참가")
	local hits = hitLoop("GiantPlank", function()
		return Ev.giant.ret or RS:GetAttribute(Cfg.Giant.ATTRIBUTE_ACTIVE) ~= true
	end, (Cfg.Giant.INVITE_TIME or 30) + (Cfg.Giant.FIGHT_TIME or 180) + (Cfg.Giant.CUTSCENE_TIME or 10) + 10)
	log(("대왕 판자 종료 (Hit %d)"):format(hits))
	Ev.giant.joined = false
end)

-- 2. 황금 판자
job("황금 판자", 2, function()
	if not S.AutoGolden or not Cfg.Golden then return false end
	local t = RS:GetAttribute(Cfg.Golden.ATTRIBUTE_TARGET) or ""
	local e = RS:GetAttribute(Cfg.Golden.ATTRIBUTE_END) or 0
	return t ~= "" and now() < e and Ev.golden.doneTarget ~= (t .. e)
end, function()
	local t = RS:GetAttribute(Cfg.Golden.ATTRIBUTE_TARGET) or ""
	local e = RS:GetAttribute(Cfg.Golden.ATTRIBUTE_END) or 0
	local model = CO:FindFirstChild(t)
	Ev.golden.won = false
	log("황금 판자 등장: " .. t)
	local cash0 = D("Cash", 0)
	local sends = 0
	local holdFor = (Cfg.Golden.REQUIRED_HITS or 100) * (Cfg.Crash.ATTACK_COOLDOWN or 0.08) + 0.5
	local started = sessionStart(model)
	while Hub.Running and model and now() < e + 1 and not Ev.golden.won and (RS:GetAttribute(Cfg.Golden.ATTRIBUTE_TARGET) or "") == t do
		if started and os.clock() - started >= holdFor and breakOnce(model) then sends += 1 end
		task.wait(0.05)
	end
	sessionStop()
	Ev.golden.doneTarget = t .. e
	log(("황금 판자 %s: %s, 전송 %d, 돈 +%s"):format(t, Ev.golden.won and "획득" or "놓침", sends, fmt(D("Cash", 0) - cash0)))
end)

-- 3. 대회 (격파형)
local function contestKind()
	local key = Cfg.Contest and RS:GetAttribute(Cfg.Contest.ATTRIBUTE_KEY) or ""
	local c = Cfg.Contest and Cfg.Contest.Contests[key]
	return key, c
end
job("대회", 3, function()
	if not S.AutoContest or not Cfg.Contest then return false end
	if Ev.contest.ended or not Ev.contest.joined then return false end
	local key, c = contestKind()
	local e = RS:GetAttribute(Cfg.Contest.ATTRIBUTE_END) or 0
	return c ~= nil and c.Stat == "Break" and now() < e
end, function()
	local key = contestKind()
	local e = RS:GetAttribute(Cfg.Contest.ATTRIBUTE_END) or 0
	log("격파 대회 진행: " .. key)
	local arena = workspace:FindFirstChild(Cfg.Contest.ARENA_NAME)
	local planks = arena and arena:FindFirstChild("Planks")
	local sends = 0
	local idx = 0
	while Hub.Running and not Ev.contest.ended and now() < e and planks do
		local list = planks:GetChildren()
		if #list == 0 then break end
		idx = idx % #list + 1
		local holdFor = ((Cfg.Contest.PLANK_HITS or 12) * (Cfg.Crash.ATTACK_COOLDOWN or 0.08)) + 0.3
		local started = sessionStart(list[idx])
		while started and os.clock() - started < holdFor do task.wait(0.05) end
		nextBreak = 0
		if breakOnce(list[idx]) then sends += 1 end
		task.wait(0.05)
	end
	sessionStop()
	log(("격파 대회 끝 (전송 %d)"):format(sends))
	Ev.contest.ended = true
end)

-- 4. 천공 수호자 / 5. 유성
local function worldFightJob(name, label, world, path, st, prio, setting)
	job(label, prio, function()
		return S[setting] and st.endAt > now() and not st.done
	end, function()
		if not travel(world) then st.done = true return end
		local main = pathFind(workspace, path)
		local prompt = main and main:FindFirstChildWhichIsA("ProximityPrompt", true)
		if not prompt then log(label .. " 프롬프트 없음") st.done = true return end
		st.joined = false
		for _ = 1, 3 do
			firePromptNear(prompt, 6)
			local t0 = os.clock()
			while not st.joined and os.clock() - t0 < 2 do task.wait(0.1) end
			if st.joined then break end
		end
		if not st.joined then log(label .. " 참가 실패") st.done = true return end
		log(label .. " 참가")
		local hits = hitLoop(name, function() return st.done or st.endAt <= now() end, 200)
		log(("%s 끝 (Hit %d)"):format(label, hits))
		st.done = true
	end)
end
worldFightJob("Guardian", "천공 수호자", 3, { "World3", "Guardian", "Main" }, Ev.guardian, 4, "AutoGuardian")
worldFightJob("Meteor", "유성", 2, { "World2", "Meteor", "Main" }, Ev.meteor, 5, "AutoMeteor")

-- 6. 보물섬 상자
-- 실측: 연 뒤에도 Enabled로 남는 프롬프트가 있어 같은 상자를 17번 재시도함 -> 프롬프트당 2번까지만
local treasureTried = setmetatable({}, { __mode = "k" })
local function treasurePrompts()
	local list = {}
	for _, inst in ipairs(workspace:GetChildren()) do
		if inst.Name:find("TreasureIsland") then
			for _, d in ipairs(inst:GetDescendants()) do
				if d:IsA("ProximityPrompt") and d.Enabled and (treasureTried[d] or 0) < 2 then table.insert(list, d) end
			end
		end
	end
	return list
end
job("보물섬", 6, function()
	return S.AutoTreasure and Ev.treasure.endAt > now() and #treasurePrompts() > 0
end, function()
	if myWorld() ~= 3 then travel(3) end
	local opened = 0
	for _, pr in ipairs(treasurePrompts()) do
		if not Hub.Running or Ev.treasure.endAt <= now() then break end
		if pr.Parent and pr.Enabled then
			treasureTried[pr] = (treasureTried[pr] or 0) + 1
			firePromptNear(pr, 3)
			opened += 1
			task.wait(0.4)
		end
	end
	log(("보물섬 상자 시도 %d"):format(opened))
	if #treasurePrompts() > 0 then task.wait(1) end
	Ev.treasure.endAt = math.min(Ev.treasure.endAt, now() + (#treasurePrompts() > 0 and 30 or 0))
end)

-- 7. 미스터리 상자
local function mysteryPrompt()
	local box = workspace:FindFirstChild("MysteryBox")
	if not box then return nil end
	for _, d in ipairs(box:GetDescendants()) do
		if d:IsA("ProximityPrompt") and d.Enabled then return d end
	end
end
job("미스터리 상자", 7, function()
	return S.AutoMysteryBox and not Ev.box.opened and mysteryPrompt() ~= nil
end, function()
	local pr = mysteryPrompt()
	for _ = 1, 3 do
		if Ev.box.opened then break end
		firePromptNear(pr, 4)
		task.wait(1)
	end
	if not Ev.box.opened then log("미스터리 상자 열기 실패") end
	Ev.box.opened = true
end)

-- 8. 우주 상인
local merchantDone = 0
job("우주 상인", 8, function()
	if not S.AutoMerchant or not Cfg.Space then return false end
	local e = RS:GetAttribute(Cfg.Space.ATTRIBUTE_END) or 0
	return e > now() and merchantDone ~= e
end, function()
	local e = RS:GetAttribute(Cfg.Space.ATTRIBUTE_END) or 0
	merchantDone = e
	travel(Cfg.Space.WORLD or 2)
	local m = workspace:FindFirstChild(Cfg.Space.TEMPLATE_NAME, true)
	local part = partOf(m)
	if part then tp(part.CFrame * CFrame.new(0, 0, -5)) task.wait(0.5) end
	local bought = 0
	for item, info in pairs(Cfg.Space.Items) do
		for _ = 1, info.Limit or 1 do
			fire("SpaceShop", "Buy", item)
			bought += 1
			task.wait(0.4)
		end
	end
	log(("우주 상인 구매 요청 %d"):format(bought))
end)

-- 9. 무한의 탑
job("무한의 탑", 9, function()
	if not S.AutoTower then return false end
	return os.clock() - (lastRun.tower or -1e9) >= S.TowerEveryMin * 60
end, function()
	lastRun.tower = os.clock()
	local entrance = pathFind(workspace, { "Tower", "Entrance" })
	local prompt = entrance and entrance:FindFirstChildWhichIsA("ProximityPrompt", true)
	if not prompt then log("탑 입구 없음") return end
	local best0 = D("TowerBest", 0)
	Ev.tower.done = false
	firePromptNear(prompt, 4)
	task.wait(1.5)
	local hits = hitLoop("TowerRequest", function()
		if Ev.tower.done then return true end
		-- 보상이 큰 이벤트가 열리면 중단
		for _, j in ipairs(Jobs) do
			if j.prio < 9 and j.want() then return true end
		end
		return false
	end, 1800)
	if not Ev.tower.done then fire("TowerRequest", "Leave") end
	log(("무한의 탑: 최고 %d -> %d층 (Hit %d)"):format(best0, D("TowerBest", 0), hits))
end)

-- 실측: 탑 도중에는 훈련 경험치가 거의 안 들어와서 (30초 1.4e9, 평소 5e10) 시작 직후 바로 돌지 않음
lastRun.tower = os.clock()

-- 10. 정상 등반 (하루 1회 보상)
job("정상 등반", 10, function()
	if not S.AutoClimb then return false end
	if os.clock() - (lastRun.climb or -1e9) < 600 then return false end
	return D("ClimbLastDay", 0) < today() or D("ClimbClears", 0) == 0
end, function()
	lastRun.climb = os.clock()
	local climb = pathFind(workspace, { "World3", "Climb" })
	if not climb then log("등반 맵 없음") return end
	travel(3)
	local seq = { climb:FindFirstChild("Start") }
	for i = 1, 5 do table.insert(seq, pathFind(climb, { "Checkpoints", "CP_" .. i })) end
	local finish = climb:FindFirstChild("Finish")
	for _, p in ipairs(seq) do if not p then log("등반 체크포인트 누락") return end end
	Ev.climb.finished = false
	local clears0 = D("ClimbClears", 0)
	local t0 = os.clock()
	for i, p in ipairs(seq) do
		local part = partOf(p)
		tp(part.CFrame * CFrame.new(0, 3.5, 0))
		touch(part)
		task.wait(i == 1 and 1 or 2.6)
	end
	while os.clock() - t0 < GAME.ClimbMinTime do task.wait(0.2) end
	local fp = partOf(finish)
	for _ = 1, 3 do
		tp(fp.CFrame * CFrame.new(0, 3.5, 0))
		touch(fp)
		task.wait(1)
		if D("ClimbClears", 0) > clears0 or Ev.climb.finished then break end
	end
	log(("정상 등반: %s (기록 %.1f초)"):format(D("ClimbClears", 0) > clears0 and "성공" or "실패", (D("ClimbBest", 0) or 0) / 100))
end)

-- 11. 퍼즐섬 보물상자
local function puzzleChestsLeft()
	local left = {}
	local chests = pathFind(workspace, { "PuzzleIsland", "Chests" })
	local done = D("PuzzleIsland", {})
	if not chests then return left end
	for _, c in ipairs(chests:GetChildren()) do
		if not done[c.Name] then
			local pr = c:FindFirstChildWhichIsA("ProximityPrompt", true)
			if pr then table.insert(left, pr) end
		end
	end
	return left
end
job("퍼즐섬 상자", 11, function()
	return S.AutoPuzzleChests and os.clock() - (lastRun.puzzle or -1e9) > 300 and #puzzleChestsLeft() > 0
end, function()
	lastRun.puzzle = os.clock()
	local n = 0
	for _, pr in ipairs(puzzleChestsLeft()) do
		if not Hub.Running then break end
		firePromptNear(pr, 3)
		task.wait(0.8)
		n += 1
	end
	log(("퍼즐섬 상자 %d개 시도, 남은 상자 %d"):format(n, #puzzleChestsLeft()))
end)

-- 11-2. 퍼즐섬 봉인 4개 + 성소 (실측: 거울/소코반은 게임 모듈로 해를 구해 전송, 기억은 서버가 준 순서 그대로,
-- 사라지는 다리는 Checkpoint -> 발판 -> Goal 터치. 전부 해당 방 근처에서만 인정)
local function solveMirror()
	local LB = req(Mods.Puzzle.LightBeam)
	if not (LB and Cfg.Puzzle and Cfg.Puzzle.Mirror) then return nil end
	local out = {}
	for si, st in ipairs(Cfg.Puzzle.Mirror.Stages) do
		local n = #st.Mirrors
		if n > 16 then return nil end
		for mask = 0, 2 ^ n - 1 do
			local shapes = {}
			for i = 1, n do shapes[i] = bit32.extract(mask, i - 1) == 1 and "/" or "\\" end
			if LB.IsSolved(st, shapes) then out[si] = shapes break end
		end
		if not out[si] then return nil end
	end
	return out
end
local function solveSokoban()
	local SK = req(Mods.Puzzle.Sokoban)
	if not (SK and Cfg.Puzzle and Cfg.Puzzle.Sokoban) then return nil end
	local out = {}
	for si, st in ipairs(Cfg.Puzzle.Sokoban.Stages) do
		local map = st.Map or st
		local P = SK.Parse(map)
		local function key(boxes) local t = {} for i, b in ipairs(boxes) do t[i] = b.X .. "," .. b.Y end return table.concat(t, ";") end
		local q, head = { { table.clone(P.Boxes), {} } }, 1
		local seen = { [key(P.Boxes)] = true }
		while head <= #q and head < 100000 do
			local boxes, path = q[head][1], q[head][2]
			head += 1
			if SK.IsSolved(P, boxes) then out[si] = path break end
			for bi = 1, #boxes do
				for d, v in pairs(SK.DIRS) do
					local behind, front = boxes[bi] - v, boxes[bi] + v
					local ok = P.Floors[SK.Key(behind)] and P.Floors[SK.Key(front)]
					if ok then for _, b in ipairs(boxes) do if b == behind or b == front then ok = false break end end end
					if ok then
						local nb = table.clone(boxes)
						nb[bi] = front
						local k = key(nb)
						if not seen[k] then
							seen[k] = true
							local np = table.clone(path)
							table.insert(np, { bi, d })
							table.insert(q, { nb, np })
						end
					end
				end
			end
			if head % 2000 == 0 then task.wait() end
		end
		if not out[si] or not SK.Check(map, out[si]) then return nil end
	end
	return out
end

Ev.puzzle = { memory = nil, last = nil }
onRemote("Puzzle", function(kind, a1)
	Ev.puzzle.last = kind
	if kind == "Memory" then Ev.puzzle.memory = a1 end
	if kind == "Cleared" then log("퍼즐 봉인 해제: " .. tostring(a1)) end
	if kind == "Final" then log("퍼즐섬 성소 보상 획득") end
end)

job("퍼즐섬 봉인", 11.5, function()
	if not S.AutoPuzzle or not Cfg.Puzzle then return false end
	if os.clock() - (lastRun.puzzleSeal or -1e9) < 600 then return false end
	return not D(Cfg.Puzzle.DATA_KEY, {}).Done
end, function()
	lastRun.puzzleSeal = os.clock()
	local PI = workspace:FindFirstChild(Cfg.Puzzle.FOLDER_NAME)
	if not PI then log("퍼즐섬 없음") return end
	local done = function() return D(Cfg.Puzzle.DATA_KEY, {}) end
	local function near(inst, up)
		local p = partOf(inst)
		if p then tp(p.CFrame * CFrame.new(0, up or 4, 0)) task.wait(0.8) end
		return p
	end
	if not done().Mirror then
		local sol = solveMirror()
		if sol and near(pathFind(PI, { "Mirror", "Grid1" })) then fire("Puzzle", "Solve", "Mirror", sol) task.wait(1.5) end
	end
	if not done().Sokoban then
		local sol = solveSokoban()
		if sol and near(pathFind(PI, { "Sokoban", "Grid1" })) then fire("Puzzle", "Solve", "Sokoban", sol) task.wait(1.5) end
	end
	if not done().Memory then
		local tablet = PI:FindFirstChild("Memory") and PI.Memory:FindFirstChild("Tablet", true)
		local tp0 = partOf(tablet)
		if tp0 then
			tp(tp0.CFrame * CFrame.new(0, 2, 4))
			task.wait(0.8)
			Ev.puzzle.memory = nil
			fire("Puzzle", "MemoryStart", "Memory")
			local t0 = os.clock()
			while not Ev.puzzle.memory and os.clock() - t0 < 5 do task.wait(0.1) end
			if Ev.puzzle.memory then fire("Puzzle", "Solve", "Memory", Ev.puzzle.memory) task.wait(1.5) end
		end
	end
	if not done().Platforms then
		local pl = PI:FindFirstChild("Platforms")
		local cp, goal = pl and pl:FindFirstChild("Checkpoint"), pl and pl:FindFirstChild("Goal")
		if cp and goal then
			tp(cp.CFrame * CFrame.new(0, 3.5, 0)) task.wait(0.5) touch(cp) task.wait(0.8)
			local steps = {}
			for _, d in ipairs(pl:FindFirstChild("Steps") and pl.Steps:GetDescendants() or {}) do
				if d:IsA("BasePart") then table.insert(steps, d) end
			end
			table.sort(steps, function(a, b) return (a.Position - cp.Position).Magnitude < (b.Position - cp.Position).Magnitude end)
			for _, sp in ipairs(steps) do tp(sp.CFrame * CFrame.new(0, 3.5, 0)) task.wait(0.25) end
			tp(goal.CFrame * CFrame.new(0, 3.5, 0)) task.wait(0.5) touch(goal) task.wait(2)
		end
	end
	local d = done()
	if d.Mirror and d.Sokoban and d.Memory and d.Platforms and not d.Done then
		local altar = pathFind(PI, { "Center", "Altar" })
		local pr = altar and altar:FindFirstChildWhichIsA("ProximityPrompt", true)
		if pr then firePromptNear(pr, 5) task.wait(2) end
	end
	d = done()
	log(("퍼즐섬: 거울 %s, 소코반 %s, 기억 %s, 다리 %s, 성소 %s"):format(tostring(d.Mirror == true), tostring(d.Sokoban == true), tostring(d.Memory == true), tostring(d.Platforms == true), tostring(d.Done == true)))
end)

-- 12. 토템 (구매 + 설치)
local function myTotemActive()
	local folder = workspace:FindFirstChild(Cfg.Totem and Cfg.Totem.FOLDER_NAME or "Totems")
	if not folder then return nil end
	-- 실측: 속성은 모델이 아니라 Base 파트에 있고, 주인은 플레이어 이름
	for _, t in ipairs(folder:GetChildren()) do
		local base = t:FindFirstChild("Base") or t
		local owner = base:GetAttribute(Cfg.Totem.ATTRIBUTE_OWNER)
		if (owner == LP.Name or owner == LP.UserId) and (base:GetAttribute(Cfg.Totem.ATTRIBUTE_END) or 0) > now() then
			return base
		end
	end
end
local function totemTool()
	return LP.Backpack:FindFirstChild(Cfg.Totem.TOOL_NAME) or (LP.Character and LP.Character:FindFirstChild(Cfg.Totem.TOOL_NAME))
end
job("토템", 12, function()
	if not Cfg.Totem or not S.AutoTotem then return false end
	if os.clock() - (lastRun.totem or -1e9) < 20 then return false end
	if myTotemActive() then return false end
	if totemTool() or D("Totems", 0) > 0 then return true end
	return S.AutoBuyTotem and D("TalentStones", 0) >= S.StoneReserve + Cfg.Totem.PRICE_STONES
end, function()
	lastRun.totem = os.clock()
	local name = bestPlankName(true)
	local model = name and CO:FindFirstChild(name)
	if not totemTool() and D("Totems", 0) <= 0 then
		local shop = pathFind(workspace, { Cfg.Totem.SHOPS_FOLDER, "Shop_World" .. myWorld() })
		local pr = shop and shop:FindFirstChildWhichIsA("ProximityPrompt", true)
		if not pr then log("토템 상점 없음") return end
		firePromptNear(pr, 4)
		task.wait(1)
		log("경험치 토템 구매 (재능석 " .. Cfg.Totem.PRICE_STONES .. ")")
	end
	local tool = totemTool()
	if not tool then
		local t0 = os.clock()
		while not totemTool() and os.clock() - t0 < 3 do task.wait(0.1) end
		tool = totemTool()
	end
	if not tool then log("토템 도구 없음") return end
	local stand = standAt(model)
	if stand then
		-- 실측: 공중이나 이동 직후에 설치하면 서버가 이전 위치에 설치함. 지면 위로 내려서 1.5초 대기
		local rp = RaycastParams.new()
		rp.FilterDescendantsInstances = { LP.Character }
		rp.FilterType = Enum.RaycastFilterType.Exclude
		local hit = workspace:Raycast(stand.Position + Vector3.new(0, 5, 0), Vector3.new(0, -60, 0), rp)
		if hit then stand = CFrame.new(hit.Position + Vector3.new(0, 3, 0)) * (stand - stand.Position) end
		tp(stand)
		task.wait(1.5)
	end
	Ev.totemReply = nil
	Train.paused = true
	local _, hum = hrp()
	if hum then hum:EquipTool(tool) end
	task.wait(0.4)
	fire("Totem", "Place")
	local t0 = os.clock()
	while not Ev.totemReply and os.clock() - t0 < 3 do task.wait(0.1) end
	Train.paused = false
	-- Limit: 내 토템이 이미 있음 (스트리밍으로 안 보일 수 있음) -> 5분 뒤 재시도
	if Ev.totemReply == "Limit" then lastRun.totem = os.clock() + 280 end
	log("경험치 토템 설치 응답: " .. tostring(Ev.totemReply or "없음"))
end)

-- 13. 별 조각/숨은 보물 (원격 터치)
job("수집품", 13, function()
	if not S.AutoCollect or not Cfg.Collect then return false end
	return os.clock() - (lastRun.collect or -1e9) > 120
end, function()
	lastRun.collect = os.clock()
	local got = 0
	for _, set in pairs(Cfg.Collect.Sets) do
		local have = D(set.DataKey, {})
		local folder = pathFind(workspace, set.Path)
		if folder then
			for _, item in ipairs(folder:GetChildren()) do
				local idx = tonumber(item.Name:match("%d+"))
				if idx and not have[idx] and not have[tostring(idx)] then
					local hb = item:FindFirstChild(Cfg.Collect.HITBOX_NAME, true) or partOf(item)
					if hb then touch(hb) got += 1 task.wait(0.3) end
				end
			end
		end
	end
	if got > 0 then log(("수집품 원격 터치 %d"):format(got)) end
end)

-- 작업 루프
task.spawn(function()
	while Hub.Running do
		local ran = false
		for _, j in ipairs(Jobs) do
			local okW, want = pcall(j.want)
			if okW and want then
				Hub.Job = j.name
				local ok, e = pcall(j.run)
				if not ok then log(j.name .. " 오류: " .. tostring(e)) end
				Train.paused = false
				ran = true
				break
			end
		end
		if not ran then
			Hub.Job = S.AutoBreak and "격파" or "대기"
			local ok, e = pcall(farmStep)
			if not ok then log("격파 오류: " .. tostring(e)) end
		end
		task.wait(0.05)
	end
end)

-----------------------------------------------------------------------
-- 관리 루프 (위치와 무관한 것)
-----------------------------------------------------------------------
local function every(key, sec)
	if os.clock() - (lastRun[key] or -1e9) >= sec then lastRun[key] = os.clock() return true end
	return false
end

local Talent = { result = nil }
onRemote("Talent", function(kind, a1)
	if kind == "Result" then Talent.result = a1 fire("Talent", "Revealed")
	elseif kind == "Limit" then Talent.limitDay = today() end
end)
onRemote("Aura", function(kind) if kind == "Result" then fire("Aura", "Revealed") end end)

local function rarityOrder(name)
	local t = Cfg.Talent and Cfg.Talent.Talents[name]
	local r = t and Cfg.Talent.Rarities[t.Rarity]
	return r and r.Order or 0
end

local function manage()
	-- 미션, 하늘 의뢰
	if S.AutoMissions and every("missions", 20) then
		local m = D("Missions", {})
		for i = 1, 3 do if not (m.Claimed and m.Claimed[i]) then fire("Missions", "Claim", i) end end
		if not m.AllClaimed then fire("Missions", "AllClear") end
	end
	if S.AutoBounty and every("bounty", 20) then
		local m = D("SkyBounty", {})
		for i = 1, 3 do if not (m.Claimed and m.Claimed[i]) then fire("SkyBounty", "Claim", i) end end
		if not m.AllClaimed then fire("SkyBounty", "AllClear") end
	end
	if S.AutoDaily and every("daily", 300) then
		if D("DailyLastDay", 0) < today() then fire("DailyReward") end
	end
	-- 퀘스트 체인
	if S.AutoQuests and Cfg.Quest and every("quests", 15) then
		for chain in pairs(Cfg.Quest.Chains) do
			fire("SecretQuest", "Claim", chain)
			fire("SecretQuest", "Accept", chain)
		end
	end
	local cash = D("Cash", 0)
	-- 능력 강화
	if S.AutoAbilityUp and Cfg.AbilityUp and every("abilityUp", 1.1) then
		local ab = D("EquippedAbility", "")
		if ab ~= "" and Cfg.Ability.Abilities[ab] then
			local ups = (D("AbilityUpgrades", {}))[ab] or {}
			-- 5단계부터 실패(하락) 확률이 성공보다 높음 (Chances 실측 설정값).
			-- 경험치 효과는 보호막을 사서 하락을 막고 10단계까지, 나머지 효과는 위험 구간 전까지만
			for _, eff in ipairs({ "Exp", "Damage", "CritChance" }) do
				local lv = ups[eff] or 0
				local ch = Cfg.AbilityUp.Chances[lv + 1]
				local risky = ch ~= nil and ch.Fail > ch.Success
				local useShield = risky and eff == "Exp" and S.AutoShield
				if lv < Cfg.AbilityUp.MAX_LEVEL and (not risky or useShield) then
					local ok, price = pcall(Cfg.AbilityUp.GetPrice, ab, lv + 1)
					if ok and type(price) == "number" and cash >= price * S.AbilityUpCashRatio then
						if useShield then
							if D("UpgradeShieldOn", false) ~= true then fire("AbilityUpgrade", "ShieldToggle", true) end
							if D("UpgradeShields", 0) < 1 then
								local okS, sp = pcall(Cfg.AbilityUp.GetShieldPrice, D("Level", 1), cash)
								if okS and type(sp) == "number" and cash >= sp * 10 then fire("AbilityUpgrade", "BuyShield") end
							else
								fire("AbilityUpgrade", "Try", ab, eff)
							end
						else
							fire("AbilityUpgrade", "Try", ab, eff)
						end
					end
					break
				end
			end
		end
	end
	-- 능력 구매/장착 (레벨 조건 충족, 레전드/게임패스 제외, 경험치 배율 최고)
	if S.AutoAbilityBuy and Cfg.Ability and every("abilityBuy", 5) then
		local owned = D("Abilities", {})
		local lvl = D("Level", 1)
		local best, bestM
		for name, a in pairs(Cfg.Ability.Abilities) do
			if not a.GamePass and not a.Legend and (a.Level or 0) <= lvl then
				local m = a.ExpMultiplier or 0
				if owned[name] or cash >= (a.Price or math.huge) then
					if not bestM or m > bestM then best, bestM = name, m end
				end
			end
		end
		if best then
			if not owned[best] then fire("AbilityRequest", "Buy", best) log("능력 구매: " .. best)
			elseif D("EquippedAbility", "") ~= best then
				local cur = Cfg.Ability.Abilities[D("EquippedAbility", "")]
				if not cur or (cur.ExpMultiplier or 0) < bestM then fire("AbilityRequest", "Equip", best) log("능력 장착: " .. best) end
			end
		end
	end
	-- 품새 구매/장착/강화
	if S.AutoPoomsae and Cfg.Poomsae and every("poomsae", 3) then
		local owned = D("PoomsaeOwned", {})
		local best, bestB
		for name, p in pairs(Cfg.Poomsae.Styles) do
			if not p.Quest or owned[name] then
				if owned[name] or (p.Price or 0) <= cash then
					if not bestB or (p.ExpBonus or 1) > bestB then best, bestB = name, p.ExpBonus or 1 end
				end
			end
		end
		if best and not owned[best] and (Cfg.Poomsae.Styles[best].Price or 0) > 0 then fire("PoomsaeRequest", "Buy", best) log("품새 구매: " .. best)
		elseif best and D("EquippedPoomsae", "") ~= best then fire("PoomsaeRequest", "Equip", best) log("품새 장착: " .. best) end
		local eq = D("EquippedPoomsae", "")
		local lv = (D("PoomsaeUpgrades", {}))[eq] or 0
		if Cfg.PoomUp and eq ~= "" and lv < (Cfg.PoomUp.MAX_LEVEL or 10) then
			local ok, price = pcall(Cfg.PoomUp.GetPrice, eq, lv + 1)
			if ok and type(price) == "number" and cash >= price * 1e3 then fire("PoomsaeUpgrade", "Try", eq) end
		end
	end
	-- 이동속도 업그레이드
	if S.AutoWalkSpeedBuy and Cfg.WalkSpeed and every("walkspeed", 5) then
		local ok, price = pcall(Cfg.WalkSpeed.GetNextPrice, D("WalkSpeedLevel", 0))
		if ok and type(price) == "number" and cash >= price * 10 then fire("WalkSpeedRequest", "Buy") end
	end
	-- 하늘 상점
	if S.AutoSkyShop and Cfg.Sky and every("sky", 2) then
		local ups = D(Cfg.Sky.UPGRADE_KEY, {})
		local shards = D(Cfg.Sky.SHARD_KEY, 0)
		local bought = false
		for _, key in ipairs({ "Exp", "Cash", "Damage" }) do
			local u = Cfg.Sky.Upgrades[key]
			local lv = ups[key] or 0
			if u and lv < u.MaxLevel then
				local cost = Cfg.Sky.GetCost(u, lv)
				if shards >= cost then fire("SkyShop", "Upgrade", key) bought = true end
				break
			end
		end
		if not bought and shards >= (Cfg.Sky.TITLE_COST or 300) and not (D("Titles", {}))[Cfg.Sky.TITLE_KEY] then
			local allMax = true
			for key, u in pairs(Cfg.Sky.Upgrades) do if (ups[key] or 0) < u.MaxLevel then allMax = false end end
			if allMax then fire("SkyShop", "Title") end
		end
	end
	-- 재능석 구매 (하루 50개 한도)
	if S.AutoStoneBuy and Cfg.Talent and every("stoneBuy", 1.2) and Talent.limitDay ~= today() then
		local b = D(Cfg.Talent.BUY_KEY, {})
		local count = (b.Day == today()) and (b.Count or 0) or 0
		if count < (Cfg.Talent.DAILY_BUY_LIMIT or 50) then
			local ok, price = pcall(Cfg.Talent.GetPrice, D("Level", 1), cash)
			if ok and type(price) == "number" and cash >= price * 5 then fire("Talent", "Buy") end
		end
	end
	-- 재능 뽑기 (목표 재능까지, 10연차만)
	if S.AutoTalent and Cfg.Talent and every("talent", (Cfg.Talent.ROLL_COOLDOWN or 1.5) + 0.5) then
		local cur = D(Cfg.Talent.DATA_KEY, "")
		local target = S.TalentTarget
		local stones = D(Cfg.Talent.STONE_KEY, 0)
		local reserve = S.AutoTotem and S.StoneReserve or 0
		if cur ~= target and rarityOrder(cur) <= rarityOrder(target) and stones - reserve >= 10 then
			Talent.result = nil
			fire("Talent", "Roll", 10)
			log(("재능 10연차 (현재 %s)"):format(cur))
		end
	end
	-- 오라 뽑기 + 경험치 오라 장착
	if S.AutoAura and Cfg.Aura and every("aura", (Cfg.Aura.ROLL_COOLDOWN or 5.5) + 0.5) then
		local ok, price = pcall(Cfg.Aura.GetPrice, D("Level", 1))
		if ok and type(price) == "number" and cash >= price * 3 then fire("Aura", "Roll") end
		local owned = D("Auras", {})
		local best, bestB
		for name in pairs(owned) do
			local a = Cfg.Aura.Auras[name]
			local tier = a and Cfg.Aura.Tiers[a.Rarity]
			if a and a.Effect == "Exp" and tier and (not bestB or tier.Bonus > bestB) then best, bestB = name, tier.Bonus end
		end
		if best and D("Aura", "") ~= best then fire("Aura", "Equip", best) end
	end
	-- 잠수 방지
	if S.AntiAfk and every("afk", GAME.ActivityPing) then fire("Activity") end
end

task.spawn(function()
	while Hub.Running do
		local ok, e = pcall(manage)
		if not ok then log("관리 오류: " .. tostring(e)) end
		task.wait(0.25)
	end
end)

-- 잠수 킥 방지
pcall(function()
	local VU = game:GetService("VirtualUser")
	connect(LP.Idled, function()
		if not S.AntiAfk then return end
		VU:CaptureController()
		VU:ClickButton2(Vector2.new())
	end)
end)

-----------------------------------------------------------------------
-- 이동/화면
-----------------------------------------------------------------------
local origSpeed, origJump
local flyBV, flyBG
connect(RunService.Heartbeat, function()
	local r, hum, ch = hrp()
	if not r then return end
	if S.SpeedOn then
		origSpeed = origSpeed or hum.WalkSpeed
		hum.WalkSpeed = S.Speed
	elseif origSpeed then
		hum.WalkSpeed = D("WalkSpeed", origSpeed) or origSpeed
		origSpeed = nil
	end
	if S.JumpOn then
		origJump = origJump or hum.JumpPower
		hum.UseJumpPower = true
		hum.JumpPower = S.Jump
	elseif origJump then
		hum.JumpPower = origJump
		origJump = nil
	end
	if S.Fly then
		if not flyBV or flyBV.Parent ~= r then
			flyBV = Instance.new("BodyVelocity")
			flyBV.MaxForce = Vector3.new(1e9, 1e9, 1e9)
			flyBV.Parent = r
			flyBG = Instance.new("BodyGyro")
			flyBG.MaxTorque = Vector3.new(1e9, 1e9, 1e9)
			flyBG.P = 9e4
			flyBG.Parent = r
		end
		local cam = workspace.CurrentCamera
		local dir = hum.MoveDirection
		local v = dir * S.FlySpeed
		if UIS:IsKeyDown(Enum.KeyCode.Space) or hum.Jump then v += Vector3.new(0, S.FlySpeed * 0.6, 0) end
		if UIS:IsKeyDown(Enum.KeyCode.LeftControl) then v -= Vector3.new(0, S.FlySpeed * 0.6, 0) end
		flyBV.Velocity = v
		flyBG.CFrame = cam.CFrame
	elseif flyBV then
		flyBV:Destroy() flyBG:Destroy() flyBV, flyBG = nil, nil
	end
end)
connect(RunService.Stepped, function()
	if not S.Noclip then return end
	local ch = LP.Character
	if not ch then return end
	for _, p in ipairs(ch:GetDescendants()) do
		if p:IsA("BasePart") and p.CanCollide then p.CanCollide = false end
	end
end)
connect(UIS.JumpRequest, function()
	if not S.InfJump then return end
	local _, hum = hrp()
	if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
end)

local hidden = {}
local function applyHideOthers()
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LP and p.Character then
			for _, d in ipairs(p.Character:GetDescendants()) do
				if d:IsA("BasePart") or d:IsA("Decal") then
					if S.HideOthers then
						if hidden[d] == nil then hidden[d] = d.LocalTransparencyModifier end
						d.LocalTransparencyModifier = 1
					elseif hidden[d] ~= nil then
						d.LocalTransparencyModifier = hidden[d]
						hidden[d] = nil
					end
				end
			end
		end
	end
end
task.spawn(function()
	while Hub.Running do
		pcall(applyHideOthers)
		pcall(function() RunService:Set3dRenderingEnabled(not S.NoRender) end)
		pcall(function() if setfpscap then setfpscap(S.FpsCap) end end)
		task.wait(1)
	end
end)

-----------------------------------------------------------------------
-- 재실행 / 재접속
-----------------------------------------------------------------------
local queued = false
local function queueReexec()
	if queued or not S.AutoReexec then return end
	local q = queue_on_teleport or queueonteleport
	if q then
		queued = true
		pcall(q, ('if isfile("%s") then loadstring(readfile("%s"))() end'):format(GAME.FILE_MAIN, GAME.FILE_MAIN))
	end
end
-- 게임을 켤 때마다 자동 실행되도록 Delta autoexec에 로더 등록 (설정의 "텔레포트 후 자동 재실행"과 같이 켜짐)
if S.AutoReexec then
	pcall(function()
		if not isfile("autoexec/PlankHub2_autoexec.lua") then
			pcall(makefolder, "autoexec")
			writefile("autoexec/PlankHub2_autoexec.lua", AUTOEXEC_SRC)
		end
	end)
end
connect(LP.OnTeleport, function(state)
	if state == Enum.TeleportState.Started then queueReexec() end
end)
pcall(function()
	connect(GuiService.ErrorMessageChanged, function()
		if not S.AutoRejoin then return end
		queueReexec()
		task.wait(3)
		pcall(TeleportService.Teleport, TeleportService, GAME.PlaceId, LP)
	end)
end)

-----------------------------------------------------------------------
-- UI
-----------------------------------------------------------------------
local Col = {
	Bg = Color3.fromRGB(22, 24, 30), Panel = Color3.fromRGB(32, 35, 44), Row = Color3.fromRGB(42, 46, 58),
	Accent = Color3.fromRGB(255, 176, 58), Text = Color3.fromRGB(235, 237, 242), Dim = Color3.fromRGB(150, 156, 170),
	On = Color3.fromRGB(80, 200, 120), Off = Color3.fromRGB(90, 94, 108),
}
local function new(class, props, children)
	local i = Instance.new(class)
	for k, v in pairs(props or {}) do if k ~= "Parent" then i[k] = v end end
	for _, c in ipairs(children or {}) do c.Parent = i end
	if props and props.Parent then i.Parent = props.Parent end
	return i
end
local function corner(r) return new("UICorner", { CornerRadius = UDim.new(0, r) }) end
local function setProp(inst, prop, value)
	if pcall(function() inst[prop] = value end) then return end
	task.defer(function() pcall(function() inst[prop] = value end) end)
end

local guiParent = (gethui and gethui()) or game:GetService("CoreGui")
local old = guiParent:FindFirstChild("PlankHub2Gui")
if old then old:Destroy() end
local Gui = new("ScreenGui", { Name = "PlankHub2Gui", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, IgnoreGuiInset = true })
Gui.Parent = guiParent

local Window = new("Frame", {
	Size = UDim2.fromOffset(340, 420), Position = UDim2.new(0.5, -170, 0.5, -210),
	BackgroundColor3 = Col.Bg, BorderSizePixel = 0, Parent = Gui,
}, { corner(10), new("UIStroke", { Color = Col.Accent, Transparency = 0.55, Thickness = 1 }) })

local TitleBar = new("Frame", { Size = UDim2.new(1, 0, 0, 36), BackgroundTransparency = 1, Parent = Window })
new("TextLabel", {
	Size = UDim2.new(1, -90, 1, 0), Position = UDim2.fromOffset(12, 0), BackgroundTransparency = 1,
	Text = "판자 격파 허브 v2.1", TextColor3 = Col.Accent, Font = Enum.Font.GothamBold, TextSize = 15,
	TextXAlignment = Enum.TextXAlignment.Left, Parent = TitleBar,
})
local MinBtn = new("TextButton", {
	Size = UDim2.fromOffset(30, 26), Position = UDim2.new(1, -70, 0, 5), BackgroundColor3 = Col.Row, Text = "-",
	TextColor3 = Col.Text, Font = Enum.Font.GothamBold, TextSize = 18, Parent = TitleBar,
}, { corner(6) })
local CloseBtn = new("TextButton", {
	Size = UDim2.fromOffset(30, 26), Position = UDim2.new(1, -36, 0, 5), BackgroundColor3 = Color3.fromRGB(150, 60, 60), Text = "X",
	TextColor3 = Col.Text, Font = Enum.Font.GothamBold, TextSize = 14, Parent = TitleBar,
}, { corner(6) })

local TabBar = new("ScrollingFrame", {
	Size = UDim2.new(1, -16, 0, 28), Position = UDim2.fromOffset(8, 38), BackgroundTransparency = 1, BorderSizePixel = 0,
	ScrollBarThickness = 0, ScrollingDirection = Enum.ScrollingDirection.X, AutomaticCanvasSize = Enum.AutomaticSize.X,
	CanvasSize = UDim2.new(), Parent = Window,
}, { new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }) })
local Pages = new("Frame", { Size = UDim2.new(1, -16, 1, -76), Position = UDim2.fromOffset(8, 70), BackgroundTransparency = 1, Parent = Window })

local function drag(handle, target, onTap)
	local dragging, startInput, startPos, moved
	connect(handle.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging, moved = true, 0
			startInput, startPos = input.Position, target.Position
			local ended
			ended = input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
					ended:Disconnect()
					if onTap and moved < 8 then onTap() end
				end
			end)
		end
	end)
	connect(UIS.InputChanged, function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d = input.Position - startInput
			moved = math.max(moved, d.Magnitude)
			target.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end)
end
drag(TitleBar, Window)

local Bubble = new("TextButton", {
	Size = UDim2.fromOffset(54, 54), Position = UDim2.new(0, 20, 0.5, -27), BackgroundColor3 = Col.Accent,
	Text = "격파", TextColor3 = Col.Bg, Font = Enum.Font.GothamBold, TextSize = 14, Visible = false, AutoButtonColor = false, Parent = Gui,
}, { corner(27) })
local function setMin(v)
	S.Minimized = v save()
	Window.Visible = not v
	Bubble.Visible = v
end
drag(Bubble, Bubble, function() setMin(false) end)
connect(MinBtn.MouseButton1Click, function() setMin(true) end)

local UI = { tabs = {}, order = 0 }
function UI.tab(name)
	UI.order += 1
	local btn = new("TextButton", {
		Size = UDim2.fromOffset(0, 26), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Col.Row, Text = "  " .. name .. "  ",
		TextColor3 = Col.Dim, Font = Enum.Font.GothamMedium, TextSize = 13, LayoutOrder = UI.order, Parent = TabBar,
	}, { corner(6) })
	local page = new("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3,
		AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), Visible = false, Parent = Pages,
	}, {
		new("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }),
		new("UIPadding", { PaddingRight = UDim.new(0, 5) }),
	})
	local t = { btn = btn, page = page, n = 0 }
	table.insert(UI.tabs, t)
	connect(btn.MouseButton1Click, function()
		for _, o in ipairs(UI.tabs) do
			o.page.Visible = o == t
			o.btn.TextColor3 = o == t and Col.Accent or Col.Dim
		end
	end)
	if #UI.tabs == 1 then page.Visible = true btn.TextColor3 = Col.Accent end
	return t
end
local function nextOrder(t) t.n += 1 return t.n end
function UI.label(t, text)
	return new("TextLabel", {
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Text = text,
		TextColor3 = Col.Text, Font = Enum.Font.Gotham, TextSize = 12, TextWrapped = true, RichText = false,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, LayoutOrder = nextOrder(t), Parent = t.page,
	})
end
function UI.section(t, text)
	new("TextLabel", {
		Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, Text = text, TextColor3 = Col.Accent,
		Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = nextOrder(t), Parent = t.page,
	})
end
function UI.toggle(t, text, key, onChange)
	local row = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = Col.Row, Text = "", AutoButtonColor = false, LayoutOrder = nextOrder(t), Parent = t.page,
	}, { corner(6) })
	new("TextLabel", {
		Size = UDim2.new(1, -56, 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1, Text = text,
		TextColor3 = Col.Text, Font = Enum.Font.Gotham, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true, Parent = row,
	})
	local sw = new("Frame", { Size = UDim2.fromOffset(38, 18), Position = UDim2.new(1, -46, 0.5, -9), BackgroundColor3 = Col.Off, Parent = row }, { corner(9) })
	local knob = new("Frame", { Size = UDim2.fromOffset(14, 14), Position = UDim2.fromOffset(2, 2), BackgroundColor3 = Col.Text, Parent = sw }, { corner(7) })
	local function render()
		sw.BackgroundColor3 = S[key] and Col.On or Col.Off
		knob.Position = S[key] and UDim2.fromOffset(22, 2) or UDim2.fromOffset(2, 2)
	end
	render()
	connect(row.MouseButton1Click, function()
		S[key] = not S[key]
		save()
		render()
		if onChange then pcall(onChange, S[key]) end
	end)
end
function UI.button(t, text, fn)
	local b = new("TextButton", {
		Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = Col.Panel, Text = text, TextColor3 = Col.Text,
		Font = Enum.Font.GothamMedium, TextSize = 12, LayoutOrder = nextOrder(t), Parent = t.page,
	}, { corner(6), new("UIStroke", { Color = Col.Accent, Transparency = 0.7 }) })
	connect(b.MouseButton1Click, function()
		task.spawn(function()
			local ok, e = pcall(fn)
			if not ok then log(text .. " 오류: " .. tostring(e)) end
		end)
	end)
	return b
end
function UI.number(t, text, key, min, max, step)
	local row = new("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = Col.Row, LayoutOrder = nextOrder(t), Parent = t.page }, { corner(6) })
	new("TextLabel", {
		Size = UDim2.new(1, -120, 1, 0), Position = UDim2.fromOffset(10, 0), BackgroundTransparency = 1, Text = text,
		TextColor3 = Col.Text, Font = Enum.Font.Gotham, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true, Parent = row,
	})
	local val = new("TextLabel", {
		Size = UDim2.fromOffset(44, 30), Position = UDim2.new(1, -78, 0, 0), BackgroundTransparency = 1, Text = tostring(S[key]),
		TextColor3 = Col.Accent, Font = Enum.Font.GothamBold, TextSize = 12, Parent = row,
	})
	local function mk(txt, x, d)
		local b = new("TextButton", {
			Size = UDim2.fromOffset(26, 22), Position = UDim2.new(1, x, 0.5, -11), BackgroundColor3 = Col.Panel, Text = txt,
			TextColor3 = Col.Text, Font = Enum.Font.GothamBold, TextSize = 14, Parent = row,
		}, { corner(5) })
		connect(b.MouseButton1Click, function()
			S[key] = math.clamp(S[key] + d, min, max)
			val.Text = tostring(S[key])
			save()
		end)
	end
	mk("-", -110, -step)
	mk("+", -32, step)
end
function UI.choice(t, text, key, options)
	local b = UI.button(t, "", function() end)
	local function label()
		local shown = S[key]
		for _, o in ipairs(options) do if o[1] == S[key] then shown = o[2] end end
		b.Text = text .. ": " .. tostring(shown)
	end
	label()
	connect(b.MouseButton1Click, function()
		local idx = 1
		for i, o in ipairs(options) do if o[1] == S[key] then idx = i end end
		S[key] = options[idx % #options + 1][1]
		save()
		label()
	end)
end

-- 메인 탭
local tMain = UI.tab("상태")
local statusLabel = UI.label(tMain, "")
UI.section(tMain, "최근 기록")
local logLabel = UI.label(tMain, "")

-- 파밍 탭
local tFarm = UI.tab("파밍")
UI.section(tFarm, "격파")
UI.toggle(tFarm, "자동 격파 (레벨 최고 보상 판자, 1초 1회)", "AutoBreak")
UI.toggle(tFarm, "판자 세계로 자동 이동 (3세계 의뢰 진행)", "AutoWorld")
do
	local opts = { { "auto", "자동 (최고 보상)" } }
	local names = {}
	for name, o in pairs(Cfg.Crash.Objects) do table.insert(names, { name, o.RequiredLevel, o.DisplayName }) end
	table.sort(names, function(a, b) return a[2] > b[2] end)
	for i = 1, math.min(12, #names) do table.insert(opts, { names[i][1], names[i][3] .. " (Lv" .. names[i][2] .. ")" }) end
	UI.choice(tFarm, "대상 판자", "BreakTarget", opts)
end
UI.section(tFarm, "훈련")
UI.toggle(tFarm, "자동 훈련 + 항상 Perfect", "AutoTrain")
UI.section(tFarm, "경험치 토템")
UI.toggle(tFarm, "토템 자동 설치 (격파 자리, 경험치 x2)", "AutoTotem")
UI.toggle(tFarm, "토템 자동 구매 (재능석 5개)", "AutoBuyTotem")
UI.number(tFarm, "남겨둘 재능석", "StoneReserve", 0, 100, 5)
UI.section(tFarm, "무한의 탑 / 등반")
UI.toggle(tFarm, "무한의 탑 자동 도전", "AutoTower")
UI.number(tFarm, "탑 도전 간격 (분)", "TowerEveryMin", 1, 120, 5)
UI.toggle(tFarm, "정상 등반 자동 (하루 보상)", "AutoClimb")
UI.section(tFarm, "숙련도 별")
UI.toggle(tFarm, "숙련도 별 파밍 (별 1개당 돈 +1%, 토템 범위 밖이 됨)", "MasteryFarm")
UI.number(tFarm, "숙련도 목표 (판자당 격파 수)", "MasteryCap", 50, 1500, 250)
UI.button(tFarm, "무한의 탑 지금 도전", function() lastRun.tower = -1e9 end)

-- 이벤트 탭
local tEvent = UI.tab("이벤트")
local eventLabel = UI.label(tEvent, "")
UI.toggle(tEvent, "황금 판자", "AutoGolden")
UI.toggle(tEvent, "대왕 판자", "AutoGiant")
UI.toggle(tEvent, "격파 대회 / 팀 대결 참가", "AutoContest")
UI.toggle(tEvent, "유성 (2세계)", "AutoMeteor")
UI.toggle(tEvent, "천공 수호자 (3세계)", "AutoGuardian")
UI.toggle(tEvent, "보물섬 상자 (3세계)", "AutoTreasure")
UI.toggle(tEvent, "미스터리 상자", "AutoMysteryBox")
UI.toggle(tEvent, "우주 상인 (재능석, 물약 구매)", "AutoMerchant")
UI.section(tEvent, "보상 수령")
UI.toggle(tEvent, "일일 미션 보상", "AutoMissions")
UI.toggle(tEvent, "하늘 의뢰 보상", "AutoBounty")
UI.toggle(tEvent, "일일 출석 보상", "AutoDaily")
UI.toggle(tEvent, "NPC 퀘스트 자동 수락/완료", "AutoQuests")
UI.toggle(tEvent, "별 조각 / 숨은 보물 원격 수집", "AutoCollect")
UI.toggle(tEvent, "퍼즐섬 보물상자", "AutoPuzzleChests")
UI.toggle(tEvent, "퍼즐섬 봉인 4개 + 성소 자동 풀이", "AutoPuzzle")

-- 성장 탭
local tGrow = UI.tab("성장")
local growLabel = UI.label(tGrow, "")
UI.toggle(tGrow, "능력 강화 자동 (경험치 -> 격파 힘 -> 크리티컬)", "AutoAbilityUp")
UI.number(tGrow, "강화: 돈이 가격의 몇 배일 때", "AbilityUpCashRatio", 1, 1000, 5)
UI.toggle(tGrow, "경험치 강화 5단계부터 보호막 구매 (돈의 1%)", "AutoShield")
UI.toggle(tGrow, "능력 구매/장착 (경험치 배율 최고)", "AutoAbilityBuy")
UI.toggle(tGrow, "품새 구매/장착/강화", "AutoPoomsae")
UI.toggle(tGrow, "이동속도 업그레이드 구매", "AutoWalkSpeedBuy")
UI.toggle(tGrow, "하늘 상점 강화 (경험치 -> 돈 -> 힘 -> 칭호)", "AutoSkyShop")

-- 뽑기 탭
local tGacha = UI.tab("뽑기")
local gachaLabel = UI.label(tGacha, "")
UI.toggle(tGacha, "재능석 자동 구매 (하루 50개)", "AutoStoneBuy")
UI.toggle(tGacha, "재능 자동 뽑기 (10연차, 목표까지)", "AutoTalent")
do
	local opts = {}
	for name, t in pairs(Cfg.Talent and Cfg.Talent.Talents or {}) do
		local r = Cfg.Talent.Rarities[t.Rarity]
		if r and r.Order >= 5 then table.insert(opts, { name, t.DisplayName .. " (" .. r.Name .. ")", r.Order }) end
	end
	table.sort(opts, function(a, b) return a[3] > b[3] end)
	if #opts > 0 then UI.choice(tGacha, "목표 재능", "TalentTarget", opts) end
end
UI.label(tGacha, "재능은 뽑을 때마다 현재 재능을 덮어씁니다. 목표 재능이 되면 멈추고, 지금 재능보다 높은 등급을 목표로 할 때만 뽑습니다.")
UI.toggle(tGacha, "오라 자동 뽑기 + 경험치 오라 장착", "AutoAura")

-- 플레이어 탭
local tPlayer = UI.tab("플레이어")
UI.toggle(tPlayer, "이동속도 고정", "SpeedOn")
UI.number(tPlayer, "이동속도", "Speed", 16, 300, 10)
UI.toggle(tPlayer, "점프력 고정", "JumpOn")
UI.number(tPlayer, "점프력", "Jump", 50, 300, 10)
UI.toggle(tPlayer, "무한 점프", "InfJump")
UI.toggle(tPlayer, "노클립", "Noclip")
UI.toggle(tPlayer, "비행 (점프 버튼 = 상승)", "Fly")
UI.number(tPlayer, "비행 속도", "FlySpeed", 20, 400, 20)
UI.toggle(tPlayer, "다른 플레이어 숨기기", "HideOthers")
UI.toggle(tPlayer, "화면 렌더링 끄기 (배터리 절약)", "NoRender")
UI.number(tPlayer, "FPS 제한", "FpsCap", 5, 240, 5)
UI.toggle(tPlayer, "잠수 방지", "AntiAfk")

-- 이동 탭
local tTp = UI.tab("이동")
UI.button(tTp, "1세계로", function() travel(1) end)
UI.button(tTp, "2세계로", function() travel(2) end)
UI.button(tTp, "3세계로", function() travel(3) end)
local tpTargets = {
	{ "최고 보상 판자", function() local n = bestPlankName(true) return n and standAt(CO:FindFirstChild(n)) end },
	{ "무한의 탑 입구", function() local p = partOf(pathFind(workspace, { "Tower", "Entrance" })) return p and p.CFrame * CFrame.new(0, 2, 4) end },
	{ "재능 신전 제단", function() local p = partOf(pathFind(workspace, { "TalentTemple", "Altar" })) return p and p.CFrame * CFrame.new(0, 3, 5) end },
	{ "오라 기계 (1세계)", function() local p = partOf(pathFind(workspace, { "AuraMachines", "AuraMachine_World1" })) return p and p.CFrame * CFrame.new(0, 3, 6) end },
	{ "퍼즐섬 광장", function() local p = partOf(pathFind(workspace, { "PuzzleIsland", "Plaza" })) return p and p.CFrame * CFrame.new(0, 4, 0) end },
	{ "전설의 섬 입구", function() local p = partOf(pathFind(workspace, { "LegendIsland", "Entrance" })) return p and p.CFrame * CFrame.new(0, 3, 5) end },
	{ "대회 경기장", function() local p = partOf(pathFind(workspace, { "ContestArena" })) return p and p.CFrame * CFrame.new(0, 5, 0) end },
	{ "하늘 의뢰 게시판 (3세계)", function() local p = partOf(pathFind(workspace, { "World3", "BountyBoard" })) return p and p.CFrame * CFrame.new(0, 2, 5) end },
	{ "등반 시작 (3세계)", function() local p = partOf(pathFind(workspace, { "World3", "Climb", "Start" })) return p and p.CFrame * CFrame.new(0, 4, 0) end },
	{ "도장 관장", function() local p = partOf(pathFind(workspace, { "NPC", "DojoMaster" })) return p and p.CFrame * CFrame.new(0, 0, -5) end },
}
for _, e in ipairs(tpTargets) do
	UI.button(tTp, e[1], function()
		local cf = e[2]()
		if cf then tp(cf) else log(e[1] .. " 위치 없음") end
	end)
end

-- 설정 탭
local tSet = UI.tab("설정")
UI.toggle(tSet, "텔레포트 후 자동 재실행", "AutoReexec")
UI.toggle(tSet, "연결 끊기면 자동 재접속", "AutoRejoin")
UI.button(tSet, "로그 파일 저장", function()
	writefile(GAME.FILE_LOG, table.concat(LogLines, "\n"))
	log("로그 저장: " .. GAME.FILE_LOG)
end)
UI.button(tSet, "깃헙 최신본으로 업데이트", function()
	local ok, src = pcall(game.HttpGet, game, GAME.URL_MAIN .. "?t=" .. tostring(os.time()))
	if not ok or type(src) ~= "string" or #src < 10000 then log("업데이트 실패: " .. tostring(src):sub(1, 80)) return end
	local f, err = loadstring(src)
	if not f then log("업데이트 컴파일 실패: " .. tostring(err)) return end
	writefile(GAME.FILE_MAIN, src)
	log(("업데이트 받음 (%d바이트), 다시 시작"):format(#src))
	task.delay(0.5, f)
end)
UI.button(tSet, "자동 실행 등록 (Delta autoexec)", function()
	local path = "autoexec/PlankHub2_autoexec.lua"
	pcall(makefolder, "autoexec")
	writefile(path, AUTOEXEC_SRC)
	log("자동 실행 등록: " .. path)
end)
UI.button(tSet, "서버 이동 (사람 적은 서버)", function()
	local ok, body = pcall(game.HttpGet, game, ("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100"):format(GAME.PlaceId))
	if not ok then log("서버 목록 실패") return end
	local okJ, data = pcall(HttpService.JSONDecode, HttpService, body)
	if not okJ or type(data) ~= "table" or type(data.data) ~= "table" then log("서버 목록 해석 실패") return end
	local pick
	for _, sv in ipairs(data.data) do
		if sv.id ~= game.JobId and type(sv.playing) == "number" and sv.playing < (sv.maxPlayers or 0) and sv.playing >= 1 then pick = sv break end
	end
	if not pick then log("옮길 서버 없음") return end
	log(("서버 이동: %d/%d명"):format(pick.playing, pick.maxPlayers))
	queueReexec()
	TeleportService:TeleportToPlaceInstance(GAME.PlaceId, pick.id, LP)
end)
UI.button(tSet, "허브 끄기", function() Hub.Unload() end)
UI.label(tSet, ("측정 빌드 %d / 현재 빌드 %d"):format(GAME.MeasuredPlaceVersion, game.PlaceVersion))

connect(CloseBtn.MouseButton1Click, function() Hub.Unload() end)
if S.Minimized then setMin(true) end

-----------------------------------------------------------------------
-- 상태 표시
-----------------------------------------------------------------------
local rate = { t = os.clock(), cash = nil, exp = nil, lvl = nil, cashRate = 0, expRate = 0 }
local function updateRates()
	local cash, lvl, exp = D("Cash", 0), D("Level", 1), D("Exp", 0)
	local t = os.clock()
	if rate.cash then
		local dt = t - rate.t
		if dt >= 10 then
			local dExp = exp - rate.exp
			if lvl ~= rate.lvl and Cfg.Level then
				local ok, v = pcall(Cfg.Level.ExpBetween, rate.lvl, rate.exp, lvl, exp)
				if ok then dExp = v end
			end
			rate.cashRate = (cash - rate.cash) / dt * 60
			rate.expRate = dExp / dt * 60
			rate.t, rate.cash, rate.exp, rate.lvl = t, cash, exp, lvl
		end
	else
		rate.t, rate.cash, rate.exp, rate.lvl = t, cash, exp, lvl
	end
end

local function evLine(label, active, extra)
	return ("%s: %s%s"):format(label, active and "진행 중" or "없음", extra or "")
end

task.spawn(function()
	while Hub.Running do
		pcall(updateRates)
		pcall(function()
			local lvl, exp = D("Level", 1), D("Exp", 0)
			local need = Cfg.Level and Cfg.Level.GetRequiredExp(lvl) or 1
			local plank = bestPlankName() or "?"
			local po = Cfg.Crash.Objects[plank]
			local totem = myTotemActive()
			setProp(statusLabel, "Text", table.concat({
				("레벨 %d (%.1f%%)   세계 %d"):format(lvl, exp / need * 100, myWorld()),
				("돈 %s"):format(fmt(D("Cash", 0))),
				("분당 돈 %s / 분당 경험치 %s"):format(fmt(rate.cashRate), fmt(rate.expRate)),
				("작업: %s"):format(Hub.Job),
				("격파 대상: %s (Lv%d)"):format(po and po.DisplayName or plank, po and po.RequiredLevel or 0),
				("훈련 Perfect %d / 전송 %d / 황금 %d"):format(Train.perfect, Train.sent, Train.golden),
				("재능석 %d   토템 %s   탑 최고 %d층"):format(D("TalentStones", 0), totem and (math.floor(((totem:GetAttribute(Cfg.Totem.ATTRIBUTE_END) or 0) - now()) / 60) .. "분 남음") or "없음", D("TowerBest", 0)),
			}, "\n"))
			local lines = {}
			for i = math.max(1, #LogLines - 11), #LogLines do table.insert(lines, LogLines[i]) end
			setProp(logLabel, "Text", table.concat(lines, "\n"))
			local g = RS:GetAttribute("GoldenPlank_Target") or ""
			local ck = RS:GetAttribute("Contest_Key") or ""
			setProp(eventLabel, "Text", table.concat({
				evLine("황금 판자", g ~= "", g ~= "" and (" (" .. g .. ")") or ""),
				evLine("대왕 판자", RS:GetAttribute("GiantPlank_Active") == true),
				evLine("대회", ck ~= "", ck ~= "" and (" (" .. ck .. ")") or ""),
				evLine("유성", Ev.meteor.endAt > now()),
				evLine("천공 수호자", Ev.guardian.endAt > now()),
				evLine("보물섬", Ev.treasure.endAt > now()),
				evLine("우주 상인", (RS:GetAttribute("SpaceMerchantEnd") or 0) > now()),
			}, "\n"))
			local ab = D("EquippedAbility", "")
			local ups = (D("AbilityUpgrades", {}))[ab] or {}
			local sky = D("SkyUpgrades", {})
			setProp(growLabel, "Text", ("능력 %s  강화 경험치 %d / 힘 %d / 크리 %d\n품새 %s +%d\n하늘 조각 %d  (경험치 %d, 돈 %d, 힘 %d)"):format(
				ab, ups.Exp or 0, ups.Damage or 0, ups.CritChance or 0,
				D("EquippedPoomsae", "?"), (D("PoomsaeUpgrades", {}))[D("EquippedPoomsae", "")] or 0,
				D("SkyShards", 0), sky.Exp or 0, sky.Cash or 0, sky.Damage or 0))
			local tal = D("Talent", "")
			local td = Cfg.Talent and Cfg.Talent.Talents[tal]
			local b = D("TalentStoneBuys", {})
			setProp(gachaLabel, "Text", ("현재 재능: %s\n재능석 %d, 오늘 구매 %d/50\n오라: %s"):format(
				td and (td.DisplayName .. " (" .. (Cfg.Talent.Rarities[td.Rarity] and Cfg.Talent.Rarities[td.Rarity].Name or td.Rarity) .. ")") or tal,
				D("TalentStones", 0), (b.Day == today()) and (b.Count or 0) or 0, D("Aura", "")))
		end)
		if saveAt > 0 and os.clock() >= saveAt then
			saveAt = 0
			pcall(writefile, GAME.FILE_SETTINGS, HttpService:JSONEncode(S))
		end
		if logDirty and every("logfile", 15) then
			logDirty = false
			pcall(writefile, GAME.FILE_LOG, table.concat(LogLines, "\n"))
		end
		task.wait(1)
	end
end)

-----------------------------------------------------------------------
-- 종료
-----------------------------------------------------------------------
function Hub.Unload()
	if not Hub.Running then return end
	Hub.Running = false
	for _, c in ipairs(Hub.Conns) do pcall(function() c:Disconnect() end) end
	if flyBV then pcall(function() flyBV:Destroy() flyBG:Destroy() end) end
	S.HideOthers = false
	pcall(applyHideOthers)
	pcall(function() RunService:Set3dRenderingEnabled(true) end)
	local _, hum = hrp()
	if hum then
		if origSpeed then hum.WalkSpeed = origSpeed end
		if origJump then hum.JumpPower = origJump end
	end
	pcall(function() Gui:Destroy() end)
	if getgenv().PlankHub == Hub then getgenv().PlankHub = nil end
end

log(("허브 시작: 레벨 %d, 세계 %d, 최고 판자 %s"):format(D("Level", 1), myWorld(), tostring(bestPlankName())))
return Hub
