-- 1xyoz Universal Hub v1.0.1 | 게임 미지정 범용 | Delta
-- UI source: 1xyoz/1xyoz-ui main.lua, blob 72f68644cd1963418e011f66cd99323650e404b4.
-- Game-agnostic: every target is found at runtime (Humanoid models, prompts, touch parts, tools).
-- No game remote is fired; per-game remotes go in a game-specific hub after inspection.
local ENV = getgenv and getgenv() or _G
if not game:IsLoaded() then game.Loaded:Wait() end
local Players = game:GetService('Players')
local RunService = game:GetService('RunService')
local HS = game:GetService('HttpService')
local TS = game:GetService('TeleportService')
local TweenService = game:GetService('TweenService')
local VirtualUser = game:GetService('VirtualUser')
local Player = Players.LocalPlayer
assert(Player, '[Universal] LocalPlayer unavailable')

local DIR = '1xyoz-universal'
local SOURCE = DIR .. '/UniversalHub.lua'
local SETTINGS = DIR .. '/settings.json'
local HOPSTATE = DIR .. '/hop.json'
local WAYPOINTS = DIR .. '/waypoints_' .. tostring(game.PlaceId) .. '.json'
local RESUME = ENV.OneXyozUniversalResume
ENV.OneXyozUniversalResume = nil
if ENV.OneXyozUniversal and ENV.OneXyozUniversal.Destroy then
    pcall(function() ENV.OneXyozUniversal:Destroy() end)
end

local DEFAULTS = {
    -- feature switches (restored only when resuming after a server hop)
    AutoFarm=false, StickBehind=false, KillAura=false, AutoBoss=false, AutoRaid=false,
    AutoLoot=false, AutoSell=false, OneShot=false, TouchGod=false, NoCooldown=false, Hitbox=false,
    -- settings
    MobFilter='', IgnoreFilter='', SkipTalkNpc=true, FarmRange=1500, TargetTimeout=60,
    BehindDist=4, BehindHeight=0, MoveMode='teleport', TweenSpeed=300,
    AttackMethod='툴 + 터치', AttackDelay=0.15, AutoEquip=true, Weapon='',
    AuraRange=20, AuraTargets=5, OneShotMode='낙하',
    HitboxSize=12, HitboxShow=true, RetreatHP=0, CooldownGC=false,
    BossKeywords='boss,보스', BossHealth=0, HopNoBoss=false, BossWait=30,
    RaidKeywords='raid,레이드,dungeon,던전',
    LootKeywords='drop,coin,gem,loot,orb,reward,pickup,드롭,코인,보상', LootRange=250,
    SellKeywords='sell,판매,merchant,상인', SellInterval=60,
    HopOrder='빈 서버', HopResume=true, AntiAFK=true, Motion=true,
}
local ACTIVE = {'AutoFarm','StickBehind','KillAura','AutoBoss','AutoRaid','AutoLoot','AutoSell',
    'OneShot','TouchGod','NoCooldown','Hitbox'}
local BOUNDS = {FarmRange={50,10000}, TargetTimeout={10,300}, BehindDist={0,20}, BehindHeight={-10,30},
    TweenSpeed={50,1500}, AttackDelay={0.05,2}, AuraRange={5,100}, AuraTargets={1,20},
    HitboxSize={2,60}, RetreatHP={0,90}, BossHealth={0,1e9}, BossWait={5,300},
    LootRange={20,2000}, SellInterval={10,600}}
local CHOICES = {MoveMode={'teleport','tween'}, AttackMethod={'툴 + 터치','툴 사용','툴 터치','화면 클릭'},
    OneShotMode={'낙하','상태 변경'}, HopOrder={'빈 서버','사람 많은 서버','무작위'}}

local App = { Alive=true, Connections={}, Logs={}, Seen={}, Config={},
    Ignored=setmetatable({}, {__mode='k'}), LootIgnore=setmetatable({}, {__mode='k'}),
    Lock=nil, Target=nil, TargetKind=nil, Busy=false, Retreating=false, SafeSpot=nil,
    Stats={Kills=0, Picked=0, Sells=0, Hops=0, OneShots=0, Raids=0},
    Started=os.time(), LastSell=0, LastBossSeen=os.clock(), QueueReady=false, Hopping=false }
for k, v in pairs(DEFAULTS) do App.Config[k] = v end
local Config = App.Config
ENV.OneXyozUniversal = App
local Library, Window, Labels, LogLabels, Toggles = nil, nil, {}, {}, {}

---------------------------------------------------------------------------------------------------
-- files

local Disk = type(writefile)=='function' and type(readfile)=='function'
    and type(isfile)=='function' and type(makefolder)=='function'
if Disk then
    Disk = pcall(function() if not isfolder or not isfolder(DIR) then makefolder(DIR) end end)
end
local function readJSON(path)
    if not Disk then return nil end
    local ok, value = pcall(function()
        if not isfile(path) then return nil end
        return HS:JSONDecode(readfile(path))
    end)
    return ok and type(value)=='table' and value or nil
end
local function writeJSON(path, value)
    if not Disk then return false end
    return pcall(function() writefile(path, HS:JSONEncode(value)) end)
end

local saved = readJSON(SETTINGS)
if saved and saved.Schema==1 and type(saved.Config)=='table' then
    for k, v in pairs(DEFAULTS) do
        if type(saved.Config[k])==type(v) then Config[k] = saved.Config[k] end
    end
end
for key, b in pairs(BOUNDS) do
    local n = Config[key]
    Config[key] = (n==n) and math.clamp(n, b[1], b[2]) or DEFAULTS[key]
end
for key, list in pairs(CHOICES) do
    if not table.find(list, Config[key]) then Config[key] = list[1] end
end

local hop = readJSON(HOPSTATE)
local resuming = RESUME ~= nil and hop ~= nil and hop.Schema==1 and hop.Pending==true and hop.Nonce==RESUME
    and type(hop.At)=='number' and os.time()-hop.At>=0 and os.time()-hop.At<240
if hop and hop.Schema==1 and type(hop.Seen)=='table' then
    for id, stamp in pairs(hop.Seen) do
        if type(id)=='string' and type(stamp)=='number' and os.time()-stamp<3*3600 then App.Seen[id] = stamp end
    end
end
for _, key in ipairs(ACTIVE) do
    Config[key] = resuming and type(hop.Active)=='table' and hop.Active[key]==true or false
end
if resuming and type(hop.Stats)=='table' then
    for k in pairs(App.Stats) do
        local n = hop.Stats[k]
        if type(n)=='number' and n>=0 and n<1e9 then App.Stats[k] = math.floor(n) end
    end
end
App.Nonce = HS:GenerateGUID(false)

local function saveConfig()
    local copy = {}
    for k, v in pairs(Config) do copy[k] = v end
    for _, key in ipairs(ACTIVE) do copy[key] = false end
    return writeJSON(SETTINGS, {Schema=1, Config=copy})
end
local function saveHop(pending)
    local active, seen = {}, {}
    for _, key in ipairs(ACTIVE) do active[key] = Config[key] == true end
    for id, stamp in pairs(App.Seen) do seen[id] = stamp end
    return writeJSON(HOPSTATE, {Schema=1, Pending=pending==true, Nonce=App.Nonce, At=os.time(),
        Active=active, Seen=seen, Stats=App.Stats})
end

---------------------------------------------------------------------------------------------------
-- log / status

local function setLabel(key, text)
    local l = Labels[key]
    if l then l:SetText(text) end
end
local function log(text)
    text = tostring(text):sub(1, 280)
    table.insert(App.Logs, 1, os.date('%H:%M:%S') .. '  ' .. text)
    while #App.Logs > 80 do table.remove(App.Logs) end
    for i, l in ipairs(LogLabels) do l:SetText(App.Logs[i] or '') end
    print('[1xyoz Universal] ' .. text)
end
local function status(state, detail)
    setLabel('State', '상태: ' .. state)
    setLabel('Detail', detail or '')
end
local function track(signal, fn)
    local c = signal:Connect(fn)
    table.insert(App.Connections, c)
    return c
end

---------------------------------------------------------------------------------------------------
-- text matching

local function norm(s) return (tostring(s or ''):lower():gsub('[%s_%-]', '')) end
local function keywords(s)
    local list = {}
    for w in tostring(s or ''):gmatch('[^,]+') do
        w = norm(w)
        if w ~= '' then table.insert(list, w) end
    end
    return list
end
local function matchAny(text, list)
    if #list == 0 then return false end
    text = norm(text)
    for _, w in ipairs(list) do
        if text:find(w, 1, true) then return true end
    end
    return false
end
local KW = {}
local function refreshKeywords()
    KW.Filter = keywords(Config.MobFilter)
    KW.Ignore = keywords(Config.IgnoreFilter)
    KW.Boss = keywords(Config.BossKeywords)
    KW.Raid = keywords(Config.RaidKeywords)
    KW.Loot = keywords(Config.LootKeywords)
    KW.Sell = keywords(Config.SellKeywords)
end
refreshKeywords()
local PICKUP_WORDS = keywords('pick,pickup,collect,loot,grab,take,claim,줍,획득,수집,받기')
local SELL_ALL_WORDS = keywords('sell all,sellall,sell everything,모두 판매,전부 판매,일괄 판매,전체 판매')
local START_WORDS = keywords('start,enter,join,begin,ready,시작,입장,참가,준비')

---------------------------------------------------------------------------------------------------
-- world caches (built once, then kept current by DescendantAdded / Removing)

local Mobs = {}          -- [Model] = Humanoid
local Interactables = {} -- [ProximityPrompt | ClickDetector | TouchTransmitter | Tool] = true
local function consider(v)
    if v:IsA('Humanoid') then
        local m = v.Parent
        if m and m:IsA('Model') then Mobs[m] = v end
    elseif v:IsA('ProximityPrompt') or v:IsA('ClickDetector') or v:IsA('TouchTransmitter') or v:IsA('Tool') then
        Interactables[v] = true
    end
end
track(workspace.DescendantAdded, consider)
track(workspace.DescendantRemoving, function(v)
    if v:IsA('Humanoid') then
        local m = v.Parent
        if m and Mobs[m] == v then Mobs[m] = nil end
    elseif Interactables[v] then
        Interactables[v] = nil
    end
end)
task.spawn(function()
    local all = workspace:GetDescendants()
    for i, v in ipairs(all) do
        if not App.Alive then return end
        consider(v)
        if i % 4000 == 0 then task.wait() end
    end
end)

---------------------------------------------------------------------------------------------------
-- character / geometry

local function finite(n) return type(n)=='number' and n==n and n>-1e6 and n<1e6 end
local function validPos(p) return p ~= nil and finite(p.X) and finite(p.Y) and finite(p.Z) end
local function rootPart()
    local c = Player.Character
    local h = c and c:FindFirstChildOfClass('Humanoid')
    local r = c and c:FindFirstChild('HumanoidRootPart')
    if r and h and h.Health > 0 then return r, h end
    return nil, h
end
local function position(v)
    if not v then return nil end
    if v:IsA('BasePart') then return v.Position end
    if v:IsA('Attachment') then return v.WorldPosition end
    if v:IsA('Model') then
        local ok, cf = pcall(v.GetPivot, v)
        if ok then return cf.Position end
    end
    local p = v:FindFirstChildWhichIsA('BasePart', true)
    return p and p.Position or nil
end
-- includeMobs: also reject parts of Humanoid NPC models (their touch parts usually deal damage).
local function insideCharacterOrMob(v, includeMobs)
    local a, n = v, 0
    while a and a ~= workspace and n < 12 do
        if a:IsA('Model') and ((includeMobs ~= false and Mobs[a]) or Players:GetPlayerFromCharacter(a)) then return true end
        a = a.Parent; n = n + 1
    end
    return false
end
-- Humanoid models with a prompt / click / dialog are treated as talk, shop or quest NPCs, not mobs.
local NpcCache = setmetatable({}, {__mode='k'})
local function isTalkNpc(m)
    local c = NpcCache[m]
    if c and c.At > os.clock() then return c.Value end
    local v = m:FindFirstChildWhichIsA('ProximityPrompt', true) ~= nil
        or m:FindFirstChildWhichIsA('ClickDetector', true) ~= nil
        or m:FindFirstChildWhichIsA('Dialog', true) ~= nil
    NpcCache[m] = {Value=v, At=os.clock() + 10}
    return v
end
local function mobRoot(m)
    return m:FindFirstChild('HumanoidRootPart') or m.PrimaryPart or m:FindFirstChild('Torso')
        or m:FindFirstChild('UpperTorso') or m:FindFirstChildWhichIsA('BasePart')
end
local function mobAlive(m)
    local h = m and Mobs[m]
    if not h or h.Parent ~= m or not m:IsDescendantOf(workspace) then return false end
    if m == Player.Character or Players:GetPlayerFromCharacter(m) then return false end
    local hp, max = h.Health, h.MaxHealth
    if not finite(hp) or not finite(max) or hp <= 0 then return false end
    if h:GetState() == Enum.HumanoidStateType.Dead then return false end
    if Config.SkipTalkNpc and isTalkNpc(m) then return false end
    local r = mobRoot(m)
    if not r or not validPos(r.Position) then return false end
    return true, h, r
end
local function ignored(m) return (App.Ignored[m] or 0) > os.clock() end
local function wanted(m)
    if matchAny(m.Name, KW.Ignore) then return false end
    if #KW.Filter > 0 then return matchAny(m.Name, KW.Filter) end
    return true
end
local function isBoss(m, h)
    if m:GetAttribute('Boss') == true or m:GetAttribute('IsBoss') == true then return true end
    if matchAny(m.Name, KW.Boss) then return true end
    return Config.BossHealth > 0 and h.MaxHealth >= Config.BossHealth
end
local function inRaid(m)
    if matchAny(m.Name, KW.Raid) then return true end
    local a = m.Parent
    for _ = 1, 8 do
        if not a or a == workspace then break end
        if matchAny(a.Name, KW.Raid) then return true end
        a = a.Parent
    end
    return false
end
local function behindCF(mr)
    local pos = (mr.CFrame * CFrame.new(0, Config.BehindHeight, Config.BehindDist)).Position
    local look = Vector3.new(mr.Position.X, pos.Y, mr.Position.Z)
    if (look - pos).Magnitude < 0.05 then return CFrame.new(pos) end
    return CFrame.lookAt(pos, look)
end
local function rawTeleport(cf)
    local root, hum = rootPart()
    if not root or not validPos(cf.Position) then return false end
    if hum then hum.Sit = false end
    root.AssemblyLinearVelocity = Vector3.zero
    root.AssemblyAngularVelocity = Vector3.zero
    root.CFrame = cf
    return true
end
local function moveTo(cf)
    local root = rootPart()
    if not root or not validPos(cf.Position) then return false end
    local dist = (root.Position - cf.Position).Magnitude
    if Config.MoveMode ~= 'tween' or dist < 30 then return rawTeleport(cf) end
    local wasBusy = App.Busy
    App.Busy = true
    local seconds = dist / Config.TweenSpeed
    local tween = TweenService:Create(root, TweenInfo.new(math.max(0.1, seconds), Enum.EasingStyle.Linear), {CFrame=cf})
    tween:Play()
    local deadline = os.clock() + seconds + 3
    while App.Alive and tween.PlaybackState == Enum.PlaybackState.Playing and os.clock() < deadline
        and root == rootPart() do
        root.AssemblyLinearVelocity = Vector3.zero
        task.wait()
    end
    tween:Cancel()
    App.Busy = wasBusy
    return root == rootPart() and (root.Position - cf.Position).Magnitude < 15
end

---------------------------------------------------------------------------------------------------
-- interaction helpers

local function isVisibleGui(g)
    local a = g
    while a do
        if a:IsA('GuiObject') and not a.Visible then return false end
        if a:IsA('LayerCollector') then return a.Enabled end
        a = a.Parent
    end
    return false
end
local function guiText(b)
    local t = b:IsA('TextButton') and b.Text or ''
    if t == '' then
        local lbl = b:FindFirstChildWhichIsA('TextLabel', true)
        t = lbl and lbl.Text or ''
    end
    return t .. ' ' .. b.Name
end
local function clickGui(b)
    local fired = false
    for _, name in ipairs({'Activated', 'MouseButton1Click'}) do
        local ok, sig = pcall(function() return b[name] end)
        if ok and sig then
            if type(firesignal) == 'function' then
                fired = pcall(firesignal, sig) or fired
            elseif type(getconnections) == 'function' then
                local good, list = pcall(getconnections, sig)
                if good and type(list) == 'table' then
                    for _, c in ipairs(list) do fired = pcall(function() c:Fire() end) or fired end
                end
            end
        end
        if fired then break end
    end
    return fired
end
local function visibleButtons()
    local list = {}
    local pg = Player:FindFirstChildOfClass('PlayerGui')
    if not pg then return list end
    for _, b in ipairs(pg:GetDescendants()) do
        if (b:IsA('TextButton') or b:IsA('ImageButton')) and isVisibleGui(b) then list[b] = true end
    end
    return list
end
local function setRootTouch(root, on)
    local ok = pcall(function() root.CanTouch = on end)
    return ok
end
local function touchPart(root, part)
    if type(firetouchinterest) ~= 'function' then return false end
    local old = root.CanTouch
    setRootTouch(root, true)
    pcall(firetouchinterest, root, part, 0)
    task.wait(0.08)
    pcall(firetouchinterest, root, part, 1)
    setRootTouch(root, old)
    return true
end
local function triggerPrompt(p)
    if not p.Enabled then return false end
    if type(fireproximityprompt) == 'function' then
        return (pcall(fireproximityprompt, p))
    end
    p:InputHoldBegin()
    task.wait(math.min(p.HoldDuration, 10) + 0.12)
    pcall(p.InputHoldEnd, p)
    return true
end
-- Runs one interaction at the object, then returns to where the character stood (unless stay).
local function visitAndUse(inst, kind, stay)
    local root = rootPart()
    if not root then return false end
    local target = kind == 'touch' and inst.Parent or (inst:IsA('Tool') and inst:FindFirstChild('Handle')) or inst.Parent
    local at = position(target)
    if not validPos(at) then return false end
    local origin = root.CFrame
    local wasBusy = App.Busy
    App.Busy = true
    local lock = App.Lock
    App.Lock = nil
    local ok = moveTo(CFrame.new(at + Vector3.new(0, 3, 0)))
    if ok then
        task.wait(0.15)
        root = rootPart()
        if root then
            if kind == 'touch' and target:IsA('BasePart') then
                ok = touchPart(root, target)
            elseif kind == 'tool' and target and target:IsA('BasePart') then
                ok = touchPart(root, target)
                if not ok then rawTeleport(target.CFrame) end
            elseif kind == 'prompt' then
                ok = triggerPrompt(inst)
            elseif kind == 'click' and type(fireclickdetector) == 'function' then
                ok = (pcall(fireclickdetector, inst))
            end
            task.wait(0.2)
        end
    end
    if not stay then rawTeleport(origin) end
    App.Lock = lock
    App.Busy = wasBusy
    return ok
end
local function interactableText(v)
    local t = v.Name
    if v:IsA('ProximityPrompt') then t = t .. ' ' .. v.ActionText .. ' ' .. v.ObjectText end
    local a = v.Parent
    for _ = 1, 3 do
        if not a or a == workspace then break end
        t = t .. ' ' .. a.Name
        a = a.Parent
    end
    return t
end
local function kindOf(v)
    if v:IsA('ProximityPrompt') then return 'prompt' end
    if v:IsA('ClickDetector') then return 'click' end
    if v:IsA('TouchTransmitter') then return 'touch' end
    if v:IsA('Tool') then return 'tool' end
end
local function findInteractables(words, range, extraWords)
    local root = rootPart()
    if not root then return {} end
    local found = {}
    for v in pairs(Interactables) do
        local kind = v.Parent and kindOf(v)
        if kind and v:IsDescendantOf(workspace)
            and not insideCharacterOrMob(v, kind == 'touch' or kind == 'tool') then
            local text = interactableText(v)
            local hit = matchAny(text, words) or (extraWords and kind == 'prompt' and matchAny(text, extraWords))
            if kind == 'tool' then hit = v:FindFirstChild('Handle') ~= nil and (hit or v.Parent == workspace) end
            if hit and (kind ~= 'prompt' or v.Enabled) then
                local at = position(kind == 'tool' and v:FindFirstChild('Handle') or v.Parent)
                if validPos(at) then
                    local d = (at - root.Position).Magnitude
                    if not range or d <= range then table.insert(found, {inst=v, kind=kind, dist=d}) end
                end
            end
        end
    end
    table.sort(found, function(a, b) return a.dist < b.dist end)
    return found
end

---------------------------------------------------------------------------------------------------
-- combat

local function currentTool()
    local c = Player.Character
    return c and c:FindFirstChildOfClass('Tool')
end
local function equipWeapon(hum)
    local tool = currentTool()
    if tool and (Config.Weapon == '' or tool.Name == Config.Weapon) then return tool end
    if not Config.AutoEquip then return tool end
    local bp = Player:FindFirstChildOfClass('Backpack')
    if not bp then return tool end
    for _, t in ipairs(bp:GetChildren()) do
        if t:IsA('Tool') and (Config.Weapon == '' or t.Name == Config.Weapon) then
            pcall(hum.EquipTool, hum, t)
            return t
        end
    end
    return tool
end
local function toolTouchParts(tool)
    local list = {}
    if not tool then return list end
    for _, v in ipairs(tool:GetDescendants()) do
        if v:IsA('BasePart') and v:FindFirstChildOfClass('TouchTransmitter') then table.insert(list, v) end
    end
    if #list == 0 then
        local h = tool:FindFirstChild('Handle')
        if h and h:IsA('BasePart') then list[1] = h end
    end
    return list
end
local function touchMobs(parts, mobs)
    if type(firetouchinterest) ~= 'function' or #parts == 0 then return false end
    local pairsList = {}
    for _, m in ipairs(mobs) do
        local n = 0
        for _, p in ipairs(m:GetChildren()) do
            if p:IsA('BasePart') then
                for _, a in ipairs(parts) do
                    pcall(firetouchinterest, a, p, 0)
                    table.insert(pairsList, {a, p})
                end
                n = n + 1
                if n >= 3 then break end
            end
        end
    end
    task.delay(0.05, function()
        for _, pr in ipairs(pairsList) do pcall(firetouchinterest, pr[1], pr[2], 1) end
    end)
    return true
end
local function clickScreen()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local vp = cam.ViewportSize
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton1(Vector2.new(vp.X * 0.5, vp.Y * 0.5), cam.CFrame)
    end)
end
local function attack(mobs, hum)
    local tool = equipWeapon(hum)
    local method = Config.AttackMethod
    if (method == '툴 사용' or method == '툴 + 터치') and tool then pcall(tool.Activate, tool) end
    if method == '화면 클릭' then clickScreen() end
    if method == '툴 터치' or method == '툴 + 터치' then touchMobs(toolTouchParts(tool), mobs) end
end
local function ownsPart(p)
    if type(isnetworkowner) == 'function' then
        local ok, v = pcall(isnetworkowner, p)
        if ok then return v == true end
    end
    local ok, age = pcall(function() return p.ReceiveAge end)
    return ok and age == 0 and not p.Anchored
end
-- Works only on mobs whose physics this client simulates (network owner); otherwise a no-op.
-- 낙하: the owner's position replicates, the server deletes parts below FallenPartsDestroyHeight.
-- 상태 변경: Dead state on an owned humanoid; Health is never written locally, so a mob the
-- server keeps alive still shows its real health and stays targetable.
local OneShotTried = setmetatable({}, {__mode='k'})
local function oneShot(m, h, r)
    if (OneShotTried[m] or 0) > os.clock() or not ownsPart(r) then return false end
    OneShotTried[m] = os.clock() + 2
    if Config.OneShotMode == '상태 변경' then
        pcall(function() h:ChangeState(Enum.HumanoidStateType.Dead) end)
    else
        pcall(function()
            r.CFrame = CFrame.new(r.Position.X, workspace.FallenPartsDestroyHeight - 50, r.Position.Z)
        end)
    end
    App.Stats.OneShots = App.Stats.OneShots + 1
    return true
end
local function nearbyMobs(root, range, limit, useFilter)
    local list = {}
    for m in pairs(Mobs) do
        local ok, h, r = mobAlive(m)
        local pass = false
        if ok and not ignored(m) then
            if useFilter then pass = wanted(m) else pass = not matchAny(m.Name, KW.Ignore) end
        end
        if pass then
            local d = (r.Position - root.Position).Magnitude
            if d <= range then table.insert(list, {m=m, h=h, r=r, d=d}) end
        end
    end
    table.sort(list, function(a, b) return a.d < b.d end)
    while limit and #list > limit do table.remove(list) end
    return list
end
local function pickTarget(root)
    local best = {}
    local function consider2(kind, m, d)
        if not best[kind] or d < best[kind].d then best[kind] = {m=m, d=d} end
    end
    for m in pairs(Mobs) do
        if not ignored(m) then
            local ok, h, r = mobAlive(m)
            if ok and not matchAny(m.Name, KW.Ignore) then
                local d = (r.Position - root.Position).Magnitude
                if Config.AutoBoss and isBoss(m, h) then consider2('boss', m, d)
                elseif Config.AutoRaid and inRaid(m) then consider2('raid', m, d)
                elseif Config.AutoFarm and d <= Config.FarmRange and wanted(m) then consider2('farm', m, d) end
            end
        end
    end
    for _, kind in ipairs({'boss', 'raid', 'farm'}) do
        if best[kind] then return best[kind].m, kind end
    end
    return nil
end
local function stillWanted(kind)
    if kind == 'boss' then return Config.AutoBoss end
    if kind == 'raid' then return Config.AutoRaid end
    return Config.AutoFarm
end
local function needRetreat(hum)
    return Config.RetreatHP > 0 and hum and hum.MaxHealth > 0 and hum.Health / hum.MaxHealth * 100 < Config.RetreatHP
end
local function retreat()
    local root, hum = rootPart()
    if not root then return end
    App.Retreating = true
    App.Lock = nil
    local spot = App.SafeSpot or (root.CFrame + Vector3.new(0, 250, 0))
    rawTeleport(spot)
    pcall(function() root.Anchored = true end)
    status('후퇴', '체력 회복 대기 (95%까지, 최대 90초)')
    log(string.format('체력 %.0f%% · 후퇴', hum.Health / hum.MaxHealth * 100))
    local deadline = os.clock() + 90
    while App.Alive and root.Parent and hum.Health > 0 and os.clock() < deadline
        and hum.Health / hum.MaxHealth * 100 < 95 and Config.RetreatHP > 0 do
        task.wait(0.5)
    end
    if root.Parent then pcall(function() root.Anchored = false end) end
    App.Retreating = false
end
local KIND_LABEL = {boss='보스', raid='레이드', farm='오토 팜'}
local function fight(m, kind)
    local ok, h, r = mobAlive(m)
    local root, hum = rootPart()
    if not ok or not root then return end
    App.Target, App.TargetKind = m, kind
    status(KIND_LABEL[kind] .. ' 전투', m.Name)
    setLabel('Target', '대상: ' .. m.Name)
    if (r.Position - root.Position).Magnitude > 12 and not moveTo(behindCF(r)) then
        App.Ignored[m] = os.clock() + 20
        log('이동 실패, 20초 제외: ' .. m.Name)
        App.Target = nil
        return
    end
    local lastHealth, lastProgress = h.Health, os.clock()
    local deadline = os.clock() + Config.TargetTimeout
    local stall = math.min(15, Config.TargetTimeout)
    local damaged = false
    while App.Alive and stillWanted(kind) and not App.Hopping do
        ok, h, r = mobAlive(m)
        if not ok then break end
        root, hum = rootPart()
        if not root or needRetreat(hum) then break end
        if Config.StickBehind then
            App.Lock = m
        else
            App.Lock = nil
            local want = behindCF(r)
            if (root.Position - want.Position).Magnitude > 8 then rawTeleport(want) end
        end
        attack({m}, hum)
        if Config.OneShot then oneShot(m, h, r) end
        if h.Health < lastHealth then lastHealth, lastProgress, damaged = h.Health, os.clock(), true end
        if os.clock() > deadline or os.clock() - lastProgress > stall then
            App.Ignored[m] = os.clock() + 30
            log(string.format('%s: %d초 동안 체력 변화 없음, 30초 제외', m.Name, math.floor(os.clock() - lastProgress)))
            break
        end
        task.wait(Config.AttackDelay)
    end
    App.Lock = nil
    if not mobAlive(m) and (damaged or not m:IsDescendantOf(workspace)) then
        App.Stats.Kills = App.Stats.Kills + 1
        if kind == 'boss' then log('보스 처치/소멸: ' .. m.Name) end
    end
    App.Target, App.TargetKind = nil, nil
    setLabel('Target', '대상: -')
end

---------------------------------------------------------------------------------------------------
-- loot / sell / raid entry

local function collectLoot()
    local list = findInteractables(KW.Loot, Config.LootRange, PICKUP_WORDS)
    local n = 0
    for _, e in ipairs(list) do
        if not App.Alive or not Config.AutoLoot or App.Hopping then break end
        if (App.LootIgnore[e.inst] or 0) < os.clock() then
            App.LootIgnore[e.inst] = os.clock() + 8
            status('드롭 회수', e.inst.Parent and e.inst.Parent.Name or e.inst.Name)
            if visitAndUse(e.inst, e.kind) then
                n = n + 1
                App.Stats.Picked = App.Stats.Picked + 1
            end
            if n >= 12 then break end
        end
    end
    return n
end
local function doSell()
    App.LastSell = os.clock()
    local list = findInteractables(KW.Sell, nil, nil)
    local entry
    for _, e in ipairs(list) do
        if e.kind == 'prompt' or e.kind == 'click' then entry = e; break end
    end
    if not entry then
        log('판매 대상(프롬프트/클릭) 없음. 판매 키워드를 확인하세요.')
        return false
    end
    status('자동 판매', interactableText(entry.inst))
    local before = visibleButtons()
    local root = rootPart()
    local origin = root and root.CFrame
    local ok = visitAndUse(entry.inst, entry.kind, true)
    local clicked = 0
    if ok then
        local deadline = os.clock() + 3
        repeat
            task.wait(0.3)
            local fresh = {}
            for b in pairs(visibleButtons()) do
                if not before[b] then table.insert(fresh, b) end
            end
            local allBtn, sellBtn
            for _, b in ipairs(fresh) do
                local t = guiText(b)
                if matchAny(t, SELL_ALL_WORDS) then allBtn = b; break end
                if not sellBtn and matchAny(t, KW.Sell) then sellBtn = b end
            end
            local b = allBtn or sellBtn
            if b and clickGui(b) then clicked = clicked + 1; break end
        until os.clock() > deadline
    end
    if origin then rawTeleport(origin) end
    App.Stats.Sells = App.Stats.Sells + 1
    log(clicked > 0 and '판매 버튼 실행 (결과는 게임에서 확인)' or (ok and '판매 상호작용 실행 (버튼 없음)' or '판매 상호작용 실패'))
    return ok
end

local queueResume -- defined with server hop
local function enterRaid()
    local list = findInteractables(KW.Raid, nil, nil)
    for _, e in ipairs(list) do
        if (App.LootIgnore[e.inst] or 0) < os.clock() and e.kind ~= 'tool' then
            App.LootIgnore[e.inst] = os.clock() + 25
            status('레이드 입장 시도', interactableText(e.inst))
            log('레이드 입장 시도: ' .. interactableText(e.inst):sub(1, 80))
            if Config.HopResume then queueResume() end
            local before = visibleButtons()
            local ok = visitAndUse(e.inst, e.kind, true)
            if ok then
                App.Stats.Raids = App.Stats.Raids + 1
                local deadline = os.clock() + 4
                repeat
                    task.wait(0.4)
                    for b in pairs(visibleButtons()) do
                        if not before[b] then
                            local t = guiText(b)
                            if matchAny(t, START_WORDS) or matchAny(t, KW.Raid) then
                                if clickGui(b) then log('레이드 버튼: ' .. t:sub(1, 40)) end
                                before[b] = true
                            end
                        end
                    end
                until os.clock() > deadline
            end
            return true
        end
    end
    return false
end

---------------------------------------------------------------------------------------------------
-- server hop

queueResume = function()
    if not Disk or type(queue_on_teleport) ~= 'function' or not isfile(SOURCE) then
        return false, '자동 재실행 불가: 설치 파일 또는 queue_on_teleport 없음'
    end
    if not saveHop(true) then return false, '세션 저장 실패' end
    if App.QueueReady then return true end
    local wrapper = string.format([[
        if not game:IsLoaded() then game.Loaded:Wait() end
        local ok,s=pcall(function() return game:GetService('HttpService'):JSONDecode(readfile(%q)) end)
        if not ok or type(s)~='table' or s.Pending~=true or s.Nonce~=%q then return end
        if type(s.At)~='number' or os.time()-s.At<0 or os.time()-s.At>240 then return end
        getgenv().OneXyozUniversalResume=s.Nonce
        local fn,err=loadstring(readfile(%q),'1xyoz Universal Hub')
        if fn then fn() else warn('[Universal resume] '..tostring(err)) end
    ]], HOPSTATE, App.Nonce, SOURCE)
    local ok, err = pcall(queue_on_teleport, wrapper)
    if not ok then return false, tostring(err) end
    App.QueueReady = true
    return true
end
local function serverList()
    local http = (type(request) == 'function' and request) or (type(http_request) == 'function' and http_request)
    if not http then return nil, '서버 목록 요청 기능(request) 없음' end
    local rows, cursor = {}, nil
    for _ = 1, 3 do
        local url = 'https://games.roblox.com/v1/games/' .. tostring(game.PlaceId)
            .. '/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true'
        if cursor then url = url .. '&cursor=' .. HS:UrlEncode(cursor) end
        local ok, response = pcall(http, {Url=url, Method='GET'})
        if not ok or type(response) ~= 'table' or tonumber(response.StatusCode) ~= 200 then
            return #rows > 0 and rows or nil, '공개 서버 목록 요청 실패'
        end
        local good, data = pcall(HS.JSONDecode, HS, response.Body)
        if not good or type(data) ~= 'table' or type(data.data) ~= 'table' then return nil, '서버 목록 형식 오류' end
        for _, r in ipairs(data.data) do
            if type(r) == 'table' and type(r.id) == 'string' and type(r.playing) == 'number' and type(r.maxPlayers) == 'number' then
                table.insert(rows, {JobId=r.id, Playing=r.playing, Max=r.maxPlayers})
            end
        end
        cursor = data.nextPageCursor
        if type(cursor) ~= 'string' or cursor == '' then break end
        task.wait(0.5)
    end
    return rows
end
local function chooseServer(rows)
    local choices = {}
    for _, r in ipairs(rows) do
        if r.JobId ~= game.JobId and r.Playing < r.Max and not App.Seen[r.JobId] then table.insert(choices, r) end
    end
    if #choices == 0 then return nil end
    if Config.HopOrder == '무작위' then return choices[math.random(1, #choices)] end
    table.sort(choices, function(a, b)
        if a.Playing ~= b.Playing then
            if Config.HopOrder == '사람 많은 서버' then return a.Playing > b.Playing end
            return a.Playing < b.Playing
        end
        return a.JobId < b.JobId
    end)
    return choices[1]
end
local function serverHop(reason)
    if App.Hopping then return false end
    App.Hopping = true
    App.Lock = nil
    status('서버 호핑', reason or '')
    log('서버 호핑: ' .. tostring(reason or '수동'))
    local rows, err = serverList()
    local choice = rows and chooseServer(rows)
    if not choice then
        App.Hopping = false
        log(err or '미방문 여유 서버 없음 (방문 기록 초기화 가능)')
        status('대기', '')
        return false
    end
    App.Seen[choice.JobId] = os.time()
    App.Stats.Hops = App.Stats.Hops + 1
    if Config.HopResume then
        local ok, why = queueResume()
        if not ok then log(why) end
    else
        saveHop(false)
    end
    App.TeleportError = nil
    local ok, msg = pcall(function() TS:TeleportToPlaceInstance(game.PlaceId, choice.JobId, Player) end)
    if not ok then
        App.Hopping = false
        log('텔레포트 호출 실패: ' .. tostring(msg))
        return false
    end
    local deadline = os.clock() + 30
    while App.Alive and os.clock() < deadline and not App.TeleportError do task.wait(0.2) end
    App.Hopping = false
    log(App.TeleportError or '서버 이동 시간 초과')
    saveHop(false)
    return false
end
local function rejoin()
    if Config.HopResume then queueResume() end
    local ok = pcall(function() TS:TeleportToPlaceInstance(game.PlaceId, game.JobId, Player) end)
    if not ok then pcall(function() TS:Teleport(game.PlaceId, Player) end) end
end

---------------------------------------------------------------------------------------------------
-- background systems

local HitboxOrig = {}
local function updateHitboxes()
    local on = Config.Hitbox and App.Alive
    if on then
        local root = rootPart()
        local s = Config.HitboxSize
        local size = Vector3.new(s, s, s)
        for m in pairs(Mobs) do
            local ok, _, r = mobAlive(m)
            if ok and r.Name == 'HumanoidRootPart' and not matchAny(m.Name, KW.Ignore)
                and (not root or (r.Position - root.Position).Magnitude < 800) then
                if not HitboxOrig[r] then
                    HitboxOrig[r] = {Size=r.Size, Transparency=r.Transparency, CanCollide=r.CanCollide, Massless=r.Massless}
                end
                if r.Size ~= size then r.Size = size end
                r.Transparency = Config.HitboxShow and 0.75 or 1
                r.CanCollide = false
                r.Massless = true
            end
        end
    end
    for p, o in pairs(HitboxOrig) do
        if not on or not p.Parent then
            if p.Parent then
                pcall(function()
                    p.Size, p.Transparency, p.CanCollide, p.Massless = o.Size, o.Transparency, o.CanCollide, o.Massless
                end)
            end
            HitboxOrig[p] = nil
        end
    end
end

local TouchOrig = setmetatable({}, {__mode='k'})
local function updateTouchGod()
    local c = Player.Character
    if Config.TouchGod and App.Alive and c then
        for _, p in ipairs(c:GetDescendants()) do
            if p:IsA('BasePart') and not p:FindFirstAncestorOfClass('Tool') then
                if TouchOrig[p] == nil then TouchOrig[p] = p.CanTouch end
                if p.CanTouch then p.CanTouch = false end
            end
        end
    else
        for p, old in pairs(TouchOrig) do
            if p.Parent then pcall(function() p.CanTouch = old end) end
            TouchOrig[p] = nil
        end
    end
end

local function cooldownName(name)
    local n = norm(name)
    return n:find('cooldown', 1, true) ~= nil or n:find('debounce', 1, true) ~= nil or n == 'cd'
        or n:find('oncd', 1, true) == 1
end
local function clearValueCooldowns()
    local roots = {Player.Character, Player:FindFirstChildOfClass('Backpack')}
    for _, root in ipairs(roots) do
        if root then
            local items = root:GetDescendants()
            table.insert(items, root)
            for _, v in ipairs(items) do
                if v:IsA('NumberValue') or v:IsA('IntValue') then
                    if cooldownName(v.Name) and v.Value > 0 then pcall(function() v.Value = 0 end) end
                elseif v:IsA('BoolValue') then
                    if cooldownName(v.Name) and v.Value then pcall(function() v.Value = false end) end
                end
                if v:IsA('Tool') or v:IsA('Model') or v:IsA('Folder') or v:IsA('Configuration') then
                    for name, value in pairs(v:GetAttributes()) do
                        if cooldownName(name) then
                            if type(value) == 'number' and value > 0 then pcall(v.SetAttribute, v, name, 0)
                            elseif value == true then pcall(v.SetAttribute, v, name, false) end
                        end
                    end
                end
            end
        end
    end
end
local GC_KEYS = {'Cooldown','CoolDown','cooldown','CD','Cd','AttackCooldown','SwingCooldown',
    'SkillCooldown','AbilityCooldown','AttackCD','SkillCD'}
local GcOrig = setmetatable({}, {__mode='k'})
local function patchGcCooldowns()
    if type(getgc) ~= 'function' then return 0 end
    local ok, all = pcall(getgc, true)
    if not ok or type(all) ~= 'table' then return 0 end
    local patched = 0
    for i, t in ipairs(all) do
        if not Config.CooldownGC or not App.Alive then break end
        if type(t) == 'table' then
            for _, key in ipairs(GC_KEYS) do
                local v = rawget(t, key)
                if type(v) == 'number' and v > 0 and v <= 600 then
                    local orig = GcOrig[t] or {}
                    if orig[key] == nil then orig[key] = v end
                    GcOrig[t] = orig
                    if pcall(rawset, t, key, 0) then patched = patched + 1 end
                end
            end
        end
        if i % 5000 == 0 then task.wait() end
    end
    return patched
end
local function restoreGcCooldowns()
    for t, orig in pairs(GcOrig) do
        for key, v in pairs(orig) do pcall(rawset, t, key, v) end
        GcOrig[t] = nil
    end
end

-- Per-frame lock behind the current mob.
track(RunService.Heartbeat, function()
    local m = App.Lock
    if not m or App.Busy or App.Retreating or App.Hopping then return end
    local ok, _, mr = mobAlive(m)
    if not ok then return end
    local root = rootPart()
    if not root then return end
    root.AssemblyLinearVelocity = Vector3.zero
    root.CFrame = behindCF(mr)
end)

-- Manual "몹 뒤 고정" when no farm target owns the lock.
task.spawn(function()
    while App.Alive do
        if Config.StickBehind and not App.Target and not App.Busy and not App.Retreating then
            local root = rootPart()
            local cur = App.Lock
            if root and not (cur and mobAlive(cur) and not ignored(cur)) then
                local list = nearbyMobs(root, Config.FarmRange, 1, true)
                App.Lock = list[1] and list[1].m or nil
            end
        elseif not Config.StickBehind and not App.Target then
            App.Lock = nil
        end
        task.wait(0.3)
    end
end)

-- Kill aura.
task.spawn(function()
    while App.Alive do
        if Config.KillAura and not App.Busy and not App.Hopping then
            local root, hum = rootPart()
            if root then
                local list = nearbyMobs(root, Config.AuraRange, Config.AuraTargets, false)
                if #list > 0 then
                    local mobs = {}
                    for _, e in ipairs(list) do
                        table.insert(mobs, e.m)
                        if Config.OneShot then oneShot(e.m, e.h, e.r) end
                    end
                    if not App.Lock and not App.Target then
                        local p = list[1].r.Position
                        local look = Vector3.new(p.X, root.Position.Y, p.Z)
                        if (look - root.Position).Magnitude > 0.1 then
                            root.CFrame = CFrame.lookAt(root.Position, look)
                        end
                    end
                    -- The farm loop already attacks its own target; avoid double tool activation then.
                    if App.Target then
                        touchMobs(toolTouchParts(currentTool()), mobs)
                    else
                        attack(mobs, hum)
                    end
                end
            end
        end
        task.wait(Config.AttackDelay)
    end
end)

-- One-shot on whatever mob is locked even without farm; simulation radius request.
task.spawn(function()
    while App.Alive do
        if Config.OneShot then
            if type(sethiddenproperty) == 'function' then
                pcall(sethiddenproperty, Player, 'SimulationRadius', 1000)
            end
            local m = App.Lock
            if m and not App.Target then
                local ok, h, r = mobAlive(m)
                if ok then oneShot(m, h, r) end
            end
        end
        task.wait(0.25)
    end
end)

-- Hitbox, touch god, cooldown values.
task.spawn(function()
    local lastGc = 0
    while App.Alive do
        pcall(updateHitboxes)
        pcall(updateTouchGod)
        if Config.NoCooldown then
            pcall(clearValueCooldowns)
            if Config.CooldownGC and os.clock() - lastGc > 5 then
                lastGc = os.clock()
                local ok, n = pcall(patchGcCooldowns)
                if ok and n > 0 then log('GC 쿨타임 필드 ' .. n .. '개 0으로 설정') end
            end
        end
        task.wait(0.25)
    end
end)

-- Main worker: retreat → sell → loot → boss/raid/farm target → raid entry → boss hop.
task.spawn(function()
    while App.Alive do
        local ok, err = pcall(function()
            local root, hum = rootPart()
            if App.Hopping then task.wait(0.5); return end
            if not root then
                if Config.AutoFarm or Config.AutoBoss or Config.AutoRaid then status('캐릭터 대기', '') end
                task.wait(0.5)
                return
            end
            if needRetreat(hum) then retreat(); return end
            if Config.AutoSell and os.clock() - App.LastSell >= Config.SellInterval then doSell() end
            if Config.AutoLoot then collectLoot() end
            local target, kind = pickTarget(root)
            if kind == 'boss' then App.LastBossSeen = os.clock() end
            if target then
                fight(target, kind)
                return
            end
            if Config.AutoRaid and enterRaid() then task.wait(3); return end
            if Config.AutoBoss and Config.HopNoBoss and os.clock() - App.LastBossSeen > Config.BossWait then
                App.LastBossSeen = os.clock()
                serverHop(string.format('보스 %d초 동안 없음', Config.BossWait))
                return
            end
            if Config.AutoFarm or Config.AutoBoss or Config.AutoRaid then
                status('대상 탐색', Config.AutoBoss and string.format('보스 대기 %d초', math.floor(os.clock() - App.LastBossSeen)) or '')
            elseif not Config.AutoLoot and not Config.AutoSell then
                status('대기', '')
            end
            task.wait(0.4)
        end)
        if not ok then
            App.Busy, App.Lock, App.Target = false, nil, nil
            log('오류: ' .. tostring(err))
            task.wait(1)
        end
    end
end)

---------------------------------------------------------------------------------------------------
-- teleport helpers

local Waypoints = readJSON(WAYPOINTS) or {}
local function waypointNames()
    local names = {}
    for name, v in pairs(Waypoints) do
        if type(v) == 'table' and finite(v[1]) and finite(v[2]) and finite(v[3]) then table.insert(names, name) end
    end
    table.sort(names)
    return names
end
local function playerNames()
    local names = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= Player then table.insert(names, p.Name) end
    end
    table.sort(names)
    return names
end
local function searchWorld(text)
    local words = keywords(text)
    if #words == 0 then return nil end
    local root = rootPart()
    local best, bestD
    for _, v in ipairs(workspace:GetDescendants()) do
        if (v:IsA('BasePart') or v:IsA('Model')) and matchAny(v.Name, words) and not insideCharacterOrMob(v) then
            local p = position(v)
            if validPos(p) then
                local d = root and (p - root.Position).Magnitude or 0
                if not bestD or d < bestD then best, bestD = v, d end
            end
        end
    end
    return best
end

---------------------------------------------------------------------------------------------------
-- lifecycle

function App:Destroy()
    if not self.Alive then return end
    self.Alive = false
    for _, key in ipairs(ACTIVE) do Config[key] = false end
    self.Lock, self.Target = nil, nil
    pcall(updateHitboxes)
    pcall(updateTouchGod)
    pcall(restoreGcCooldowns)
    local root = rootPart()
    if root then pcall(function() root.Anchored = false end) end
    for _, c in ipairs(self.Connections) do pcall(c.Disconnect, c) end
    table.clear(self.Connections)
    if Library then pcall(function() Library:Unload() end) end
    if ENV.OneXyozUniversal == self then ENV.OneXyozUniversal = nil end
end

-- Offline fallback: the same UI from 1xyoz/1xyoz-ui, bundled by build.py.
local function bundledLibrary()
    -- EMBED_UI
end
local function createLibrary()
    local url = 'https://raw.githubusercontent.com/1xyoz/1xyoz-ui/main/main.lua'
    local previousOptions = ENV.OneXyozUIOptions
    local previousLibrary = ENV.OneXyozUILibrary
    ENV.OneXyozUIOptions = {Title='1xyoz | Universal', Version='v1.0.1', Font=Enum.Font.Code,
        Background={Motion={Snow=90, Enabled=Config.Motion}}}
    local function valid(lib)
        return type(lib)=='table' and type(lib.CreateWindow)=='function'
            and type(lib.SetMotion)=='function' and type(lib.Unload)=='function'
    end
    local function discardPartialUI()
        local partial = ENV.OneXyozUILibrary
        if partial ~= previousLibrary and type(partial)=='table' and type(partial.Unload)=='function' then
            pcall(function() partial:Unload() end)
        end
    end
    local ok, result = pcall(function()
        -- Only fetch in the worker: a late response must never create a second window.
        local finished, fetched, body = false, false, nil
        task.spawn(function()
            fetched, body = pcall(function() return game:HttpGet(url) end)
            finished = true
        end)
        local deadline = os.clock() + 8
        while not finished and os.clock() < deadline do task.wait(0.05) end
        local reason = 'UI download timed out'
        if finished then
            if fetched and type(body)=='string' and body:find('%S') then
                local chunk, compileError = loadstring(body, '1xyoz-ui/main.lua')
                if chunk then
                    local loaded, lib = pcall(chunk)
                    if loaded and valid(lib) then
                        App.UISource = url
                        return lib
                    end
                    reason = loaded and 'UI returned an incompatible library' or tostring(lib)
                else
                    reason = tostring(compileError)
                end
            else
                reason = fetched and 'UI download was empty' or tostring(body)
            end
        end
        warn('[Universal UI] ' .. reason .. '; using bundled 1xyoz UI')
        discardPartialUI()
        local lib = bundledLibrary()
        assert(valid(lib), '[Universal UI] Bundled UI returned an incompatible library')
        App.UISource = 'bundled 1xyoz-ui/main.lua'
        return lib
    end)
    ENV.OneXyozUIOptions = previousOptions
    if not ok then
        discardPartialUI()
        error('[Universal UI] ' .. tostring(result), 0)
    end
    return result
end
Library = createLibrary()
Window = Library:CreateWindow()
Window:SetVisible(true)

local function bindToggle(group, key, text, extra)
    local t = group:AddToggle(key, {Text=text, Default=Config[key], Risk=extra and extra.Risk, Callback=function(v)
        Config[key] = v
        if extra and extra.OnChange then extra.OnChange(v) end
        log(text .. (v and ' 켜짐' or ' 꺼짐'))
    end})
    Toggles[key] = t
    return t
end
local function bindSlider(group, key, text, lo, hi, rounding, suffix)
    return group:AddSlider(key, {Text=text, Min=lo, Max=hi, Default=Config[key], Rounding=rounding or 0,
        Suffix=suffix, Callback=function(v) Config[key] = v; saveConfig() end})
end
local function bindInput(group, key, text, placeholder)
    return group:AddInput(key, {Text=text, Default=Config[key], Placeholder=placeholder, Callback=function(v)
        Config[key] = v; refreshKeywords(); saveConfig()
    end})
end
local function bindDropdown(group, key, text)
    return group:AddDropdown(key, {Text=text, Values=CHOICES[key], Default=Config[key], Callback=function(v)
        if v then Config[key] = v; saveConfig() end
    end})
end

-- main
local Main = Window:AddTab('main')
local Farm = Main:AddLeftGroupbox('파밍')
bindToggle(Farm, 'AutoFarm', '오토 팜')
bindToggle(Farm, 'StickBehind', '몹 뒤 고정', {OnChange=function(v) if not v and not App.Target then App.Lock = nil end end})
bindToggle(Farm, 'KillAura', '킬 오라')
bindToggle(Farm, 'AutoBoss', '오토 보스', {OnChange=function() App.LastBossSeen = os.clock() end})
bindToggle(Farm, 'AutoRaid', '오토 레이드')
Farm:AddDivider()
bindInput(Farm, 'MobFilter', '몹 이름 필터 (쉼표 구분, 비우면 전체)', 'goblin, slime')
bindInput(Farm, 'IgnoreFilter', '제외할 이름', 'npc, dummy')
Farm:AddToggle('SkipTalkNpc', {Text='대화/상점 NPC 제외', Default=Config.SkipTalkNpc,
    Callback=function(v) Config.SkipTalkNpc = v; saveConfig() end})
bindSlider(Farm, 'FarmRange', '탐색 범위', 50, 10000, 0, ' studs')
bindSlider(Farm, 'BehindDist', '뒤 거리', 0, 20, 1)
bindSlider(Farm, 'BehindHeight', '높이', -10, 30, 1)
Farm:AddButton('현재 목록 새로고침 / 제외 초기화', function()
    App.Ignored = setmetatable({}, {__mode='k'})
    local n = 0
    for m in pairs(Mobs) do if mobAlive(m) then n = n + 1 end end
    log('살아있는 Humanoid 모델 ' .. n .. '개, 제외 목록 초기화')
end)
local Live = Main:AddRightGroupbox('상태')
Labels.State = Live:AddLabel('상태: 대기', true)
Labels.Detail = Live:AddLabel('', true)
Labels.Target = Live:AddLabel('대상: -', true)
Live:AddDivider()
Labels.Kills = Live:AddLabel('처치: 0')
Labels.Picked = Live:AddLabel('회수: 0')
Labels.Sells = Live:AddLabel('판매 시도: 0')
Labels.OneShots = Live:AddLabel('한방컷 시도: 0')
Labels.Mobs = Live:AddLabel('주변 몹: 0')
Labels.Elapsed = Live:AddLabel('실행 시간: 00:00:00')
local BossBox = Main:AddRightGroupbox('보스 / 레이드')
bindInput(BossBox, 'BossKeywords', '보스 키워드', 'boss, 보스')
bindSlider(BossBox, 'BossHealth', '보스 판정 최대체력 (0=끔)', 0, 1000000, 0)
bindToggle(BossBox, 'HopNoBoss', '보스 없으면 서버 이동')
bindSlider(BossBox, 'BossWait', '보스 대기', 5, 300, 0, '초')
bindInput(BossBox, 'RaidKeywords', '레이드 키워드', 'raid, 던전')

-- combat
local Combat = Window:AddTab('전투')
local Power = Combat:AddLeftGroupbox('강화')
bindToggle(Power, 'OneShot', '한방컷', {Risk=true})
bindDropdown(Power, 'OneShotMode', '한방컷 방식')
bindToggle(Power, 'TouchGod', '무적 (터치 데미지 차단)')
bindSlider(Power, 'RetreatHP', '체력 이하 시 후퇴 (0=끔)', 0, 90, 0, '%')
bindToggle(Power, 'NoCooldown', '쿨타임 제거')
Power:AddToggle('CooldownGC', {Text='쿨타임 제거: 스크립트 테이블까지', Default=Config.CooldownGC, Risk=true,
    Callback=function(v) Config.CooldownGC = v; saveConfig(); if not v then restoreGcCooldowns() end end})
bindToggle(Power, 'Hitbox', '히트박스 확대')
bindSlider(Power, 'HitboxSize', '히트박스 크기', 2, 60, 0)
Power:AddToggle('HitboxShow', {Text='히트박스 표시', Default=Config.HitboxShow, Callback=function(v) Config.HitboxShow = v; saveConfig() end})
local AttackBox = Combat:AddRightGroupbox('공격')
bindDropdown(AttackBox, 'AttackMethod', '공격 방식')
bindSlider(AttackBox, 'AttackDelay', '공격 간격', 0.05, 2, 2, '초')
bindSlider(AttackBox, 'AuraRange', '킬 오라 범위', 5, 100, 0, ' studs')
bindSlider(AttackBox, 'AuraTargets', '킬 오라 최대 대상', 1, 20, 0)
bindSlider(AttackBox, 'TargetTimeout', '대상 제한 시간', 10, 300, 0, '초')
AttackBox:AddToggle('AutoEquip', {Text='무기 자동 장착', Default=Config.AutoEquip, Callback=function(v) Config.AutoEquip = v; saveConfig() end})
local weaponValues = {'(자동)'}
if Config.Weapon ~= '' then table.insert(weaponValues, Config.Weapon) end
local WeaponDrop = AttackBox:AddDropdown('WeaponPick', {Text='무기 (자동=첫 번째 툴)', Values=weaponValues,
    Default=Config.Weapon ~= '' and Config.Weapon or '(자동)',
    Callback=function(v) if v then Config.Weapon = v == '(자동)' and '' or v; saveConfig() end end})
AttackBox:AddButton('무기 목록 새로고침', function()
    local keep = Config.Weapon
    local names = {'(자동)'}
    local seen = {}
    for _, root in ipairs({Player:FindFirstChildOfClass('Backpack'), Player.Character}) do
        if root then
            for _, t in ipairs(root:GetChildren()) do
                if t:IsA('Tool') and not seen[t.Name] then seen[t.Name] = true; table.insert(names, t.Name) end
            end
        end
    end
    if keep ~= '' and not seen[keep] then table.insert(names, keep) end
    WeaponDrop:SetValues(names)
    WeaponDrop:SetValue(keep ~= '' and keep or '(자동)')
    log('무기 ' .. (#names - 1) .. '개')
end)

-- items
local Items = Window:AddTab('아이템')
local LootBox = Items:AddLeftGroupbox('드롭 자동 회수')
bindToggle(LootBox, 'AutoLoot', '드롭 자동 회수')
bindSlider(LootBox, 'LootRange', '회수 범위', 20, 2000, 0, ' studs')
bindInput(LootBox, 'LootKeywords', '드롭 키워드', 'coin, drop')
LootBox:AddButton('지금 한 번 회수', function()
    task.spawn(function()
        local was = Config.AutoLoot
        Config.AutoLoot = true
        local n = collectLoot()
        Config.AutoLoot = was
        log('수동 회수: ' .. n .. '개 상호작용')
    end)
end)
local SellBox = Items:AddRightGroupbox('자동 판매')
bindToggle(SellBox, 'AutoSell', '자동 판매')
bindSlider(SellBox, 'SellInterval', '판매 간격', 10, 600, 0, '초')
bindInput(SellBox, 'SellKeywords', '판매 키워드', 'sell, 판매')
SellBox:AddButton('지금 판매', function() task.spawn(doSell) end)
SellBox:AddLabel('판매 NPC의 프롬프트/클릭 → 새로 뜬 "모두 판매" 또는 "판매" 버튼 순서로 실행합니다.', true)

-- teleport
local Move = Window:AddTab('이동')
local WpBox = Move:AddLeftGroupbox('위치 텔레포트')
local wpName = WpBox:AddInput('WpName', {Text='위치 이름', Placeholder='상점, 보스방'})
local wpDrop = WpBox:AddDropdown('WpList', {Text='저장된 위치', Values=waypointNames()})
WpBox:AddButton('현재 위치 저장', function()
    local root = rootPart()
    local name = tostring(wpName.Value or ''):gsub('^%s+', ''):gsub('%s+$', '')
    if not root or name == '' then log('캐릭터 또는 이름이 없습니다.'); return end
    local p = root.Position
    Waypoints[name] = {p.X, p.Y, p.Z}
    writeJSON(WAYPOINTS, Waypoints)
    wpDrop:SetValues(waypointNames())
    wpDrop:SetValue(name)
    log('위치 저장: ' .. name)
end)
WpBox:AddButton('선택 위치로 이동', function()
    local v = Waypoints[wpDrop.Value or '']
    if type(v) == 'table' then task.spawn(moveTo, CFrame.new(v[1], v[2] + 3, v[3])) end
end)
WpBox:AddButton('선택 위치 삭제', function()
    local name = wpDrop.Value
    if name and Waypoints[name] then
        Waypoints[name] = nil
        writeJSON(WAYPOINTS, Waypoints)
        wpDrop:SetValues(waypointNames())
        log('위치 삭제: ' .. name)
    end
end)
WpBox:AddDivider()
WpBox:AddButton('현재 위치를 후퇴 지점으로', function()
    local root = rootPart()
    if root then App.SafeSpot = root.CFrame; log('후퇴 지점 설정') end
end)
local search = WpBox:AddInput('SearchName', {Text='이름으로 찾기', Placeholder='Spawn, Shop, Boss'})
WpBox:AddButton('찾아서 이동', function()
    task.spawn(function()
        local v = searchWorld(search.Value)
        if not v then log('찾지 못함: ' .. tostring(search.Value)); return end
        local p = position(v)
        log('이동: ' .. v:GetFullName():sub(1, 120))
        moveTo(CFrame.new(p + Vector3.new(0, 4, 0)))
    end)
end)
local PlayerBox = Move:AddRightGroupbox('플레이어 / 이동 방식')
local playerDrop = PlayerBox:AddDropdown('PlayerList', {Text='플레이어', Values=playerNames()})
PlayerBox:AddButton('플레이어 목록 새로고침', function() playerDrop:SetValues(playerNames()) end)
PlayerBox:AddButton('플레이어에게 이동', function()
    local p = Players:FindFirstChild(playerDrop.Value or '')
    local r = p and p.Character and p.Character:FindFirstChild('HumanoidRootPart')
    if r then task.spawn(moveTo, r.CFrame * CFrame.new(0, 0, 3)) end
end)
bindDropdown(PlayerBox, 'MoveMode', '이동 방식')
bindSlider(PlayerBox, 'TweenSpeed', 'tween 속도', 50, 1500, 0)
local HopBox = Move:AddRightGroupbox('서버')
bindDropdown(HopBox, 'HopOrder', '서버 선택')
HopBox:AddToggle('HopResume', {Text='이동 후 자동 재실행 / 기능 유지', Default=Config.HopResume,
    Callback=function(v) Config.HopResume = v; saveConfig() end})
HopBox:AddButton('서버 호핑', function() task.spawn(serverHop, '수동') end)
HopBox:AddButton('같은 서버 재접속', function() task.spawn(rejoin) end)
HopBox:AddButton('방문 기록 초기화', function()
    App.Seen = {[game.JobId]=os.time()}
    saveHop(false)
    log('방문 기록 초기화')
end)

-- settings / log
local SetTab = Window:AddTab('설정')
local LogBox = SetTab:AddLeftGroupbox('로그')
for i = 1, 14 do LogLabels[i] = LogBox:AddLabel('', true) end
local Tools = SetTab:AddRightGroupbox('도구')
Tools:AddToggle('AntiAFK', {Text='잠수 방지', Default=Config.AntiAFK, Callback=function(v) Config.AntiAFK = v; saveConfig() end})
Tools:AddToggle('Motion', {Text='배경 눈 효과', Default=Config.Motion,
    Callback=function(v) Config.Motion = v; Library:SetMotion(v); saveConfig() end})
Tools:AddButton('리모트 목록 복사', function()
    local lines = {}
    for _, v in ipairs(game:GetDescendants()) do
        if v:IsA('RemoteEvent') or v:IsA('RemoteFunction') or v:IsA('UnreliableRemoteEvent') then
            table.insert(lines, v.ClassName .. '  ' .. v:GetFullName())
        end
    end
    table.sort(lines)
    if setclipboard then setclipboard(table.concat(lines, '\n')) end
    log('리모트 ' .. #lines .. '개 ' .. (setclipboard and '복사' or '(setclipboard 없음)'))
end)
Tools:AddButton('로그 복사', function()
    if setclipboard then setclipboard(table.concat(App.Logs, '\n')); log('로그 복사 완료') end
end)
Tools:AddButton('게임 정보 복사', function()
    local text = string.format('PlaceId %d  GameId %d  PlaceVersion %d  JobId %s',
        game.PlaceId, game.GameId, game.PlaceVersion, game.JobId)
    if setclipboard then setclipboard(text) end
    log(text)
end)
Tools:AddButton('unload', function() App:Destroy() end)

Window:ShowTab(Main)
Library:SetMotion(Config.Motion)
App.Library, App.Window = Library, Window

track(TS.TeleportInitFailed, function(p, result, message)
    if p == Player then App.TeleportError = tostring(result) .. ': ' .. tostring(message) end
end)
track(Player.Idled, function()
    if not Config.AntiAFK then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end)
track(Library.ScreenGui.Destroying, function() if App.Alive then App:Destroy() end end)

task.spawn(function()
    local names = {Kills='처치', Picked='회수', Sells='판매 시도', OneShots='한방컷 시도'}
    while App.Alive do
        for key, name in pairs(names) do setLabel(key, name .. ': ' .. App.Stats[key]) end
        local root = rootPart()
        setLabel('Mobs', '주변 몹: ' .. (root and #nearbyMobs(root, Config.FarmRange, nil, true) or 0))
        local sec = math.max(0, os.time() - App.Started)
        setLabel('Elapsed', string.format('실행 시간: %02d:%02d:%02d', math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60))
        task.wait(1)
    end
end)

App.Seen[game.JobId] = os.time()
saveHop(false)
saveConfig()
if resuming then
    local on = {}
    for _, key in ipairs(ACTIVE) do if Config[key] then table.insert(on, key) end end
    log('서버 이동 후 재개: ' .. (#on > 0 and table.concat(on, ', ') or '없음'))
else
    log('로드 완료 · PlaceId ' .. game.PlaceId)
end
log('UI: ' .. App.UISource)
return App

