--[[
    Drill Hub v3  |  지구의 핵까지 드릴링하기 (GameId 9796898051)
    UI: Obsidian (deividcomsono/Obsidian main) + ThemeManager / SaveManager

    Measured (Delta, 2026-11-29 / 2026-11-30):
      Lobby place 101906032112547 (placeVersion 152)
      Run place   74507545904779  (placeVersion 190)
      Knit 1.4.6 services at ReplicatedStorage.Packages._Index["sleitnick_knit@1.4.6"].knit.Services

    Swing protocol (captured):
      ToolService.RE.Update:FireServer({ "BeginSwing", ActiveTool.Tool, guid })
      pickaxe: { "Swing", { ore/npc, ... }, guid }
      sword:   { "Swing", { npc, ... }, { false, ... }, guid }   -- shape from Sword.HitAtSlashStart
      Wooden Pickaxe: one hit per 0.667 s, ore hit at 14.3 studs off its side, ignored at 17.2.

    Melee geometry (decompiled Sword.HitAtSlashStart + Shared.MeleeSwingBounds, run v190):
      center = pivot * CFrame.new(0, 0, -Range / 4) + (0, 2, 0)
      hit if  |hitPos - center| <= Range  and  hitPos.Y >= pivot.Y - 2   (fuel leech: +10 Y slack)
      so a target straight ahead counts up to 1.25 * Range from the root (Wooden Sword 13 -> 16.25).
      Server (measured 2026-11-30, Wooden Sword vs Goblin2): hit at 16.7 studs, ignored at 21.0 and 30.0.
      Blink (teleport, wait, swing, return): 0.13 s wait -> 5/5 ignored, 0.25 s wait -> 3/4 hit.

    Guns (decompiled, run v190):
      Revolver / Rifle / Shotgun aim with CameraController:GetAimRay() (a plain function field, patchable),
      then GunRaycast.TraceFromAim from the muzzle. RPG / BlackholeGun aim with CurrentCamera.CFrame.LookVector.
      Hits are raycasts on the client; BulletSpeed 300 is only the visual tracer.
      Measured 2026-11-30 (Revolver, camera aimed 77 degrees away): 3/3 silent shots hit a Goblin_Brute for 80 each
      (250 -> 170 -> 90 -> 10). Shots at goblins standing in the tutorial dungeon cells never did damage even with the
      body facing them; the packet still named their Head, so the server blocks those (cell), not the silent aim.
]]

local env = (getgenv and getgenv()) or _G
if env.DrillHub and type(env.DrillHub.Unload) == "function" then
    pcall(env.DrillHub.Unload)
end

local cloneref = cloneref or function(x) return x end
local Players = cloneref(game:GetService("Players"))
local RS = cloneref(game:GetService("ReplicatedStorage"))
local RunService = cloneref(game:GetService("RunService"))
local UIS = cloneref(game:GetService("UserInputService"))
local CS = cloneref(game:GetService("CollectionService"))
local Lighting = cloneref(game:GetService("Lighting"))
local VirtualUser = cloneref(game:GetService("VirtualUser"))
local CoreGui = cloneref(game:GetService("CoreGui"))
local HttpService = cloneref(game:GetService("HttpService"))
local LP = Players.LocalPlayer

local CONFIG = {
    Version = "3.4",
    GameId = 9796898051,
    LobbyPlaceId = 101906032112547,
    RunPlaceId = 74507545904779,
    KnitServicesPath = { "Packages", "_Index", "sleitnick_knit@1.4.6", "knit", "Services" },
    GroupId = 14469199,
    FuelStandOffset = 5,         -- studs from FuelTouchPart; drop at 5 refuelled (measured)
    MineStandOffset = 6,         -- studs from the ore's side
    SeatTouchTimeout = 4,
    SwingSlack = 0.03,           -- added to the client swing interval so the server cooldown has passed
    MaxEnemyHealth = 1e7,        -- Mimic_Chest reports ~1e11 HP (measured); not a fight target
    DefaultSwordRange = 13,      -- Wooden Sword Range attribute (measured)
    HubFile = "DrillHub.lua",
    ObsidianRepo = "https://raw.githubusercontent.com/deividcomsono/Obsidian/main/",
    ConfigFolder = "DrillHub",
}

if game.GameId ~= CONFIG.GameId then
    warn("[DrillHub] 다른 게임입니다. GameId=" .. tostring(game.GameId))
    return
end

---------------------------------------------------------------- state
local Hub = { Running = true }
env.DrillHub = Hub

local S = {
    -- farm
    AutoMine = false, MineRadius = 250, MineTypes = {},
    AutoCollect = false, CollectRadius = 200, CollectCategories = {},
    AutoFuel = false, FuelThreshold = 60,
    AutoDrive = false, AutoSeat = true,
    MineAura = false, MineAuraRange = 14,
    AutoGrab = false, GrabRange = 10,
    AutoChest = false, ChestRadius = 400, ChestAura = false,
    -- farm combat (teleports)
    KillAura = false, AuraWeapon = "Auto", AuraHunt = false, HuntRadius = 120,
    GunRange = 250, GunSightCheck = true,
    -- melee aura (no farm teleports)
    MeleeAura = false, ReachBonus = 0, MeleeFace = true,
    MeleeBlink = false, BlinkRange = 80, BlinkDelay = 0.3, BlinkReturn = true,
    MeleePriority = "Nearest",
    RangeProbe = true,
    -- silent aim
    SilentAim = false, SilentFov = 20, SilentPart = "Head", SilentWallCheck = true,
    SilentMaxDist = 600, SilentHitChance = 100, SilentPriority = "Crosshair",
    ShowFov = true, FovColor = Color3.fromRGB(255, 122, 24), ShowTargetLine = true,
    TriggerBot = false, AutoReload = true,
    -- lobby
    PartySize = 1, Ranked = false, FriendsOnly = true,
    AutoQuests = false, AutoThanksgiving = false, AutoOpenOwned = false,
    -- player
    SpeedOn = false, WalkSpeed = 40,
    JumpOn = false, JumpPower = 80,
    InfJump = false, Noclip = false,
    Fly = false, FlySpeed = 60,
    AntiAFK = true,
    -- visual
    EspOres = false, EspItems = false, EspChests = false, EspPlayers = false,
    EspDistance = 600, Fullbright = false,
    EnemyEsp = false, EnemyBox = true, EnemyName = true, EnemyHealth = true, EnemyTracer = false,
    EnemyEspDistance = 800, EnemyColor = Color3.fromRGB(255, 70, 70),
    -- settings
    RequeueOnTeleport = false,
}
Hub.State = S

local Connections = {}
local function track(c) Connections[#Connections + 1] = c return c end

---------------------------------------------------------------- resolvers
local function resolvePath(root, path)
    local node = root
    for _, name in ipairs(path) do
        if not node then return nil end
        node = node:FindFirstChild(name)
    end
    return node
end

local ServicesFolder = resolvePath(RS, CONFIG.KnitServicesPath)
if not ServicesFolder then
    warn("[DrillHub] Knit Services 폴더를 찾지 못했습니다. 게임 업데이트로 경로가 바뀌었을 수 있습니다.")
end

local function remote(svc, kind, name)
    local s = ServicesFolder and ServicesFolder:FindFirstChild(svc)
    local f = s and s:FindFirstChild(kind)
    return f and f:FindFirstChild(name)
end

local function invoke(svc, name, ...)
    local r = remote(svc, "RF", name)
    if not r then return false, "missing " .. svc .. ".RF." .. name end
    return pcall(r.InvokeServer, r, ...)
end

local Knit
do
    local pkg = RS:FindFirstChild("Packages")
    local mod = pkg and pkg:FindFirstChild("Knit")
    if mod then
        local ok, k = pcall(require, mod)
        if ok then Knit = k end
    end
end

local function getController(name)
    if not Knit then return nil end
    local ok, c = pcall(Knit.GetController, name)
    return ok and c or nil
end

local function requireShared(name)
    local shared = RS:FindFirstChild("Shared")
    local m = shared and shared:FindFirstChild(name)
    if not (m and m:IsA("ModuleScript")) then return nil end
    local ok, r = pcall(require, m)
    return ok and type(r) == "table" and r or nil
end
local AttackSpeedMod = requireShared("AttackSpeed")
local ClassResolverMod = requireShared("ClassResolver")
local DarknessUtilMod = requireShared("DarknessUtil")
local SwingBoundsMod = requireShared("MeleeSwingBounds")
local FuelLeechCfg = requireShared("FuelLeechConfig")

local IsRun = workspace:FindFirstChild("Drill") ~= nil
local IsLobby = (game.PlaceId == CONFIG.LobbyPlaceId) or (not IsRun and workspace:FindFirstChild("Lobby") ~= nil)

---------------------------------------------------------------- helpers
local function finite(n) return type(n) == "number" and n == n and n > -math.huge and n < math.huge end
local function validPos(p)
    return typeof(p) == "Vector3" and finite(p.X) and finite(p.Y) and finite(p.Z) and p.Magnitude < 1e6
end

local function getChar()
    local c = LP.Character
    if not c then return nil end
    local h = c:FindFirstChildOfClass("Humanoid")
    local r = c:FindFirstChild("HumanoidRootPart")
    if h and r and h.Health > 0 then return c, h, r end
    return nil
end

local function posOf(inst)
    if not inst or not inst.Parent then return nil end
    local ok, p
    if inst:IsA("BasePart") then
        ok, p = true, inst.Position
    elseif inst:IsA("Model") then
        ok, p = pcall(function() return inst:GetPivot().Position end)
    else
        return nil
    end
    if ok and validPos(p) then return p end
    return nil
end

local function flatLook(from, to)
    local target = Vector3.new(to.X, from.Y, to.Z)
    if (target - from).Magnitude < 0.05 then return CFrame.new(from) end
    return CFrame.lookAt(from, target)
end

-- point `offset` studs away from `target` on the horizontal line toward `from`
local function standPoint(target, from, offset, y)
    local d = (from - target) * Vector3.new(1, 0, 1)
    if d.Magnitude < 0.05 then d = Vector3.new(1, 0, 0) end
    local p = target + d.Unit * offset
    return Vector3.new(p.X, y or from.Y, p.Z)
end

local function rawTeleport(cf)
    local _, _, r = getChar()
    if not r or not validPos(cf.Position) then return false end
    r.AssemblyLinearVelocity = Vector3.zero
    r.CFrame = cf
    return true
end

local function isSeated()
    local _, h = getChar()
    return h ~= nil and (h.Sit or h.SeatPart ~= nil)
end

-- the drill seat keeps Humanoid.Sit = true while we are the driver; teleports do nothing until released
local function leaveSeat()
    local _, h = getChar()
    if not h then return end
    local d = workspace:FindFirstChild("Drill")
    local driving = d ~= nil and d:GetAttribute("DriverUserId") == LP.UserId
    if driving then invoke("DrillService", "StopDriving") end
    if driving or h.Sit or h.SeatPart then
        h.Sit = false
        task.wait(0.2)
    end
end

local function teleport(cf)
    if isSeated() then leaveSeat() end
    return rawTeleport(cf)
end

local Library -- Obsidian, set after load
local function notify(title, content, dur)
    if Library and Library.Notify then
        pcall(Library.Notify, Library, { Title = title, Description = tostring(content), Time = dur or 4 })
    else
        print("[DrillHub] " .. title .. ": " .. tostring(content))
    end
end

local function fmt(n)
    if not finite(n) then return "?" end
    return string.format("%.0f", n)
end

local function heartbeats(n)
    for _ = 1, math.max(1, n) do RunService.Heartbeat:Wait() end
end

---------------------------------------------------------------- tools
local function isPickaxe(t) return t:GetAttribute("Class") == "Pickaxe" end
local function isSword(t) return t:GetAttribute("Class") == "Sword" end
local function isFuelItem(t) return t:GetAttribute("Category") == "Fuel" and type(t:GetAttribute("Fuel")) == "number" end

-- Guns (client modules): Revolver, Rifle, Shotgun aim with CameraController:GetAimRay();
-- RPG and BlackholeGun aim with workspace.CurrentCamera.CFrame.LookVector. All fire through ActiveTool:Shoot().
local GunReserveAttr = {
    Revolver = "Pistol_Ammo", Rifle = "Rifle_Ammo", Shotgun = "Shotgun_Ammo",
    RPG = "Launcher_Ammo", BlackholeGun = "Launcher_Ammo", BlackHoleGun = "Launcher_Ammo",
}
local function isGun(t) return GunReserveAttr[t:GetAttribute("Class")] ~= nil end
local function isMelee(t) return t:GetAttribute("Category") == "Melee" or isSword(t) end

local function activeTool()
    local tc = getController("ToolController")
    return tc and tc.ActiveTool or nil
end

-- ActiveTool.Tool is the client display Model with the tool's name, not the Tool instance (measured)
local function isEquipped(tool)
    if tool.Parent ~= LP.Character then return false end
    local at = activeTool()
    return at ~= nil and at.Tool ~= nil and at.Tool.Name == tool.Name
end

local function equip(tool)
    if not tool then return false end
    if isEquipped(tool) then return true end
    if tool.Parent ~= LP.Character then
        invoke("ToolService", "EquipTool", tool)
    end
    local t0 = os.clock()
    while os.clock() - t0 < 2 and Hub.Running do
        if isEquipped(tool) then return true end
        task.wait(0.05)
    end
    return false
end

local function bestTool(pred)
    local best, bestDmg
    for _, container in ipairs({ LP.Character, LP:FindFirstChildOfClass("Backpack") }) do
        if container then
            for _, t in ipairs(container:GetChildren()) do
                if t:IsA("Tool") and pred(t) then
                    local dmg = tonumber(t:GetAttribute("Damage")) or 0
                    if not bestDmg or dmg > bestDmg then best, bestDmg = t, dmg end
                end
            end
        end
    end
    return best
end

local function swing()
    local at = activeTool()
    if at and type(at.Swing) == "function" then
        return (pcall(at.Swing, at))
    end
    return false
end

-- same functions the client tools use (Pickaxe.Swing -> AttackSpeed.GetPickaxeInterval, Sword -> DarknessUtil.GetMeleeAttackInterval)
local function swingInterval(tool)
    local as = tonumber(tool:GetAttribute("AttackSpeed")) or 1
    local passives
    if ClassResolverMod and ClassResolverMod.ResolvePlayerPassives then
        local ok, p = pcall(ClassResolverMod.ResolvePlayerPassives, LP, workspace)
        if ok then passives = p end
    end
    local ok, v = false, nil
    if isPickaxe(tool) then
        if AttackSpeedMod and AttackSpeedMod.GetPickaxeInterval then ok, v = pcall(AttackSpeedMod.GetPickaxeInterval, as, passives, LP) end
    elseif DarknessUtilMod and DarknessUtilMod.GetMeleeAttackInterval then
        ok, v = pcall(DarknessUtilMod.GetMeleeAttackInterval, as, passives, LP)
    end
    if ok and finite(v) and v > 0.05 and v < 10 then return v end
    return as > 0 and math.clamp(1 / as, 0.1, 5) or 1
end

local ToolUpdateRE = remote("ToolService", "RE", "Update")
local NextSwingAt = {}

local function swingReady(tool)
    return (NextSwingAt[tool.Name] or 0) <= os.clock()
end

-- one server hit on every target in the list, without the client animation; shared cooldown per tool name
local function remoteSwing(tool, targets, melee)
    if not (ToolUpdateRE and tool and #targets > 0) then return false end
    local at = activeTool()
    if not (at and at.Tool and at.Tool.Name == tool.Name) then return false end
    local now = os.clock()
    if (NextSwingAt[tool.Name] or 0) > now then return false end
    NextSwingAt[tool.Name] = now + swingInterval(tool) + CONFIG.SwingSlack
    local id = HttpService:GenerateGUID(false)
    pcall(ToolUpdateRE.FireServer, ToolUpdateRE, { "BeginSwing", at.Tool, id })
    if melee then
        pcall(ToolUpdateRE.FireServer, ToolUpdateRE, { "Swing", targets, table.create(#targets, false), id })
    else
        pcall(ToolUpdateRE.FireServer, ToolUpdateRE, { "Swing", targets, id })
    end
    return true
end

local function hit(tool, targets, melee)
    if ToolUpdateRE then return remoteSwing(tool, targets, melee) end
    return swing()
end

---------------------------------------------------------------- drill
local function getDrill() return workspace:FindFirstChild("Drill") end

local function drillFuel()
    local d = getDrill()
    if not d then return nil end
    local f, m = d:GetAttribute("Fuel"), d:GetAttribute("MaxFuel")
    if finite(f) and finite(m) and m > 0 then return f, m end
    return nil
end

local function isDriver()
    local d = getDrill()
    return d ~= nil and d:GetAttribute("DriverUserId") == LP.UserId
end

local function takeSeat()
    local d = getDrill()
    local seat = d and d:FindFirstChild("LocalDriverSeat")
    local _, _, r = getChar()
    if not (seat and r) then return false end
    local owner = d:GetAttribute("DriverUserId")
    if owner ~= nil and owner ~= LP.UserId then return false end
    if owner == LP.UserId then return true end
    rawTeleport(seat.CFrame + Vector3.new(0, 3, 0))
    task.wait(0.1)
    if firetouchinterest then
        pcall(firetouchinterest, r, seat, 0)
        task.wait()
        pcall(firetouchinterest, r, seat, 1)
    end
    local t0 = os.clock()
    while os.clock() - t0 < CONFIG.SeatTouchTimeout do
        if d:GetAttribute("DriverUserId") == LP.UserId then return true end
        task.wait(0.1)
    end
    return false
end

local function drillDepthText()
    local d = getDrill()
    if not d then return nil end
    for _, t in ipairs(CS:GetTagged("DepthText")) do
        if t:IsDescendantOf(d) and t:IsA("TextLabel") then return t.Text end
    end
    return nil
end

---------------------------------------------------------------- namecall hook (auto drive + anti afk)
local ThrottleRF = remote("DrillService", "RF", "UpdateDriverThrottle")
local LobbyTeleportRF = remote("TeleportManagerService", "RF", "TeleportToLobby")
local OldNamecall
local HookOk = false
local AllowLobbyTeleport = false

if hookmetamethod and getnamecallmethod and newcclosure then
    local ok = pcall(function()
        OldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
            if Hub.Running and (self == ThrottleRF or self == LobbyTeleportRF) and getnamecallmethod() == "InvokeServer" then
                local mine = checkcaller and checkcaller()
                if self == ThrottleRF and S.AutoDrive and not mine then
                    return OldNamecall(self, 1)
                end
                if self == LobbyTeleportRF and S.AntiAFK and IsLobby and not mine and not AllowLobbyTeleport then
                    -- lobby AFKController calls this after 1080 s without input
                    return nil
                end
            end
            return OldNamecall(self, ...)
        end))
    end)
    HookOk = ok and OldNamecall ~= nil
end

---------------------------------------------------------------- enemies (cached 10x per second)
local function isLeech(m)
    if FuelLeechCfg and FuelLeechCfg.IsFuelLeech then
        local ok, r = pcall(FuelLeechCfg.IsFuelLeech, m:GetAttribute("RealName"))
        if ok then return r == true end
    end
    return (m:GetAttribute("FuelLeechHealth") or 0) > 0
end

local EnemyCache = { t = 0, list = {} }

local function scanEnemies()
    local folder = workspace:FindFirstChild("Npc")
    local out = {}
    if not folder then return out end
    for _, m in ipairs(folder:GetChildren()) do
        -- measured: VoidCompanion has NpcFaction "FriendlyCompanion", Mimic_Chest has ~1e11 HP
        if m:IsA("Model") and m:GetAttribute("NpcFaction") ~= "FriendlyCompanion" then
            local h = m:FindFirstChildOfClass("Humanoid")
            local leech = isLeech(m) and (m:GetAttribute("FuelLeechHealth") or 0) > 0
            local sane = not h or (finite(h.MaxHealth) and h.MaxHealth <= CONFIG.MaxEnemyHealth)
            if sane and ((h and h.Health > 0) or leech) then
                local root = m:FindFirstChild("HumanoidRootPart") or m:FindFirstChild("RootPart") or m.PrimaryPart
                local p = posOf(root or m)
                if p then out[#out + 1] = { model = m, pos = p, hum = h, leech = leech, root = root } end
            end
        end
    end
    return out
end

local function enemyList()
    local now = os.clock()
    if now - EnemyCache.t > 0.1 then
        EnemyCache.t = now
        EnemyCache.list = scanEnemies()
    end
    return EnemyCache.list
end

local function enemyAlive(e)
    if not e.model.Parent then return false end
    if e.hum and e.hum.Health > 0 then return true end
    return (e.model:GetAttribute("FuelLeechHealth") or 0) > 0
end

local function enemyHealth(e)
    if e.hum then return e.hum.Health, e.hum.MaxHealth end
    local h = e.model:GetAttribute("FuelLeechHealth")
    return h, h
end

local function enemyLivePos(e)
    return posOf(e.root or e.model) or e.pos
end

-- Sword.HitAtSlashStart only counts a fuel leech while FuelLeechVulnerable == true
local function meleeHittable(e)
    if e.leech and not (e.hum and e.hum.Health > 0) then
        return e.model:GetAttribute("FuelLeechVulnerable") == true
    end
    return true
end

local AimPartNames = {
    Head = { "Head", "HumanoidRootPart", "UpperTorso", "Torso" },
    Body = { "UpperTorso", "Torso", "HumanoidRootPart", "Head" },
    Root = { "HumanoidRootPart", "RootPart", "UpperTorso", "Torso" },
}

local function enemyAimPart(model, mode)
    if isLeech(model) then
        local hb = model:FindFirstChild("FuelLeechHitbox", true)
        if hb and hb:IsA("BasePart") then return hb end
    end
    for _, n in ipairs(AimPartNames[mode or "Head"] or AimPartNames.Head) do
        local p = model:FindFirstChild(n)
        if p and p:IsA("BasePart") then return p end
    end
    return model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart")
end

local function viewModels()
    local list = { LP.Character, workspace.CurrentCamera }
    local at = activeTool()
    if at and typeof(at.ViewModel) == "Instance" then list[#list + 1] = at.ViewModel end
    for _, vm in ipairs(CS:GetTagged("LocalPlayerToolViewModel")) do list[#list + 1] = vm end
    return list
end

local LosCache = { t = 0, params = nil }
local function losParams()
    local now = os.clock()
    if not LosCache.params or now - LosCache.t > 0.25 then
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = viewModels()
        params.IgnoreWater = true
        LosCache.params, LosCache.t = params, now
    end
    return LosCache.params
end

local function hasLineOfSight(origin, target, model)
    local res = workspace:Raycast(origin, target - origin, losParams())
    return res == nil or res.Instance:IsDescendantOf(model)
end

---------------------------------------------------------------- silent aim
-- CameraController.GetAimRay is a plain field on the controller table (measured: rawget -> function).
-- Replacing it bends every Revolver / Rifle / Shotgun shot toward the chosen point; the game still does its own
-- muzzle raycast, so walls between the gun and the target still block.
local CamCtrl = getController("CameraController")
local Orig = env.__DrillHubOrig or {}
env.__DrillHubOrig = Orig
if CamCtrl and not Orig.GetAimRay then Orig.GetAimRay = rawget(CamCtrl, "GetAimRay") end

local SA = { Point = nil, Target = nil, Forced = nil, Angle = nil }
Hub.SilentAim = SA

local function baseAimRay()
    if CamCtrl and Orig.GetAimRay then
        local ok, ray = pcall(Orig.GetAimRay, CamCtrl)
        if ok and typeof(ray) == "Ray" then return ray end
    end
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local v = cam.ViewportSize * 0.5
    return cam:ViewportPointToRay(v.X, v.Y)
end

local function currentAimPoint()
    if SA.Forced then return SA.Forced end
    if S.SilentAim and SA.Point then
        if S.SilentHitChance >= 100 or math.random(1, 100) <= S.SilentHitChance then return SA.Point end
    end
    return nil
end

local SilentHookOk = false
if CamCtrl and type(Orig.GetAimRay) == "function" then
    local orig = Orig.GetAimRay
    SilentHookOk = pcall(function()
        CamCtrl.GetAimRay = function(self, ...)
            local ray = orig(self, ...)
            if not Hub.Running or typeof(ray) ~= "Ray" then return ray end
            local p = currentAimPoint()
            if p then
                local d = p - ray.Origin
                if d.Magnitude > 0.1 then return Ray.new(ray.Origin, d.Unit) end
            end
            return ray
        end
    end)
end

-- RPG / BlackholeGun read CurrentCamera.CFrame inside Shoot; turn the camera for that one call.
-- Patched on the live tool's class table (its metatable) when one is equipped, not through require:
-- measured 2026-11-30, after an idle disconnect (error 278) LocalPlayer.PlayerScripts was gone and require(RPG) failed.
local CamAimClasses = { RPG = true, BlackholeGun = true, BlackHoleGun = true }
Orig.ShootByClass = Orig.ShootByClass or {}

local function wrapCamShoot(cls)
    if Orig.ShootByClass[cls] or type(rawget(cls, "Shoot")) ~= "function" then return end
    local orig = rawget(cls, "Shoot")
    local ok = pcall(function()
        cls.Shoot = function(self, ...)
            local p = Hub.Running and currentAimPoint()
            local cam = workspace.CurrentCamera
            if not (p and cam) then return orig(self, ...) end
            local old = cam.CFrame
            cam.CFrame = CFrame.lookAt(old.Position, p)
            local res = table.pack(pcall(orig, self, ...))
            cam.CFrame = old
            if not res[1] then error(res[2], 0) end
            return table.unpack(res, 2, res.n)
        end
    end)
    if ok then Orig.ShootByClass[cls] = orig end
end

local function isCamAimTool(at)
    local id = type(at.ToolId) == "string" and at.ToolId or ""
    local c = LP.Character
    local tool = at.DisplayTool or (c and id ~= "" and c:FindFirstChild(id))
    local class = tool and tool:GetAttribute("Class")
    return CamAimClasses[class or ""] == true or id:find("RPG", 1, true) ~= nil or id:lower():find("blackhole", 1, true) ~= nil
end

local function patchActiveCamGun()
    local tc = getController("ToolController")
    local at = tc and tc.ActiveTool
    if not at then return end
    local cls = getmetatable(at)
    if type(cls) == "table" and not Orig.ShootByClass[cls] and isCamAimTool(at) then wrapCamShoot(cls) end
end

local function angleTo(ray, point)
    local d = point - ray.Origin
    if d.Magnitude < 0.01 then return 0 end
    local c = math.clamp(ray.Direction.Unit:Dot(d.Unit), -1, 1)
    return math.deg(math.acos(c))
end

local function pickSilentTarget()
    local ray = baseAimRay()
    local _, _, r = getChar()
    if not (ray and r) then return nil end
    local best, bestScore, bestPart, bestAngle
    for _, e in ipairs(enemyList()) do
        if enemyAlive(e) then
            local part = enemyAimPart(e.model, S.SilentPart)
            if part then
                local p = part.Position
                local dist = (p - r.Position).Magnitude
                if dist <= S.SilentMaxDist then
                    local ang = angleTo(ray, p)
                    if ang <= S.SilentFov and (not S.SilentWallCheck or hasLineOfSight(ray.Origin, p, e.model)) then
                        local score
                        if S.SilentPriority == "Distance" then score = dist
                        elseif S.SilentPriority == "Health" then score = (enemyHealth(e)) or math.huge
                        else score = ang end
                        if not bestScore or score < bestScore then best, bestScore, bestPart, bestAngle = e, score, part, ang end
                    end
                end
            end
        end
    end
    return best, bestPart, bestAngle
end

local function equippedGun()
    local at = activeTool()
    if at and type(at.Shoot) == "function" then return at end
    return nil
end

local function gunAmmo(at)
    local tool = at and at.DisplayTool
    if not tool then
        local c = LP.Character
        tool = c and c:FindFirstChild(at and at.ToolId or "")
    end
    local mag = tool and tool:GetAttribute("Ammo")
    local reserve = tool and LP:GetAttribute(GunReserveAttr[tool:GetAttribute("Class")] or "")
    return mag, reserve
end

local function fireAt(at, point)
    SA.Forced = point
    local ok = pcall(at.Shoot, at)
    SA.Forced = nil
    return ok
end

local LastReloadAt = 0
local function autoReload(at)
    if not (S.AutoReload and at and type(at.Reload) == "function") then return end
    local mag, reserve = gunAmmo(at)
    if type(mag) == "number" and mag <= 0 and type(reserve) == "number" and reserve > 0 and os.clock() - LastReloadAt > 1 then
        LastReloadAt = os.clock()
        pcall(at.Reload, at)
    end
end

---------------------------------------------------------------- melee aura (exact client swing bounds)
local Probe = { maxHit = nil, minMiss = nil, hits = 0, misses = 0 }
Hub.RangeProbe = Probe

local function meleeHitPos(model, center)
    if SwingBoundsMod and SwingBoundsMod.GetModelHitPosition then
        local ok, p = pcall(SwingBoundsMod.GetModelHitPosition, model, center)
        if ok and validPos(p) then return p end
    end
    return posOf(model:FindFirstChild("HumanoidRootPart") or model)
end

local function inSwingBounds(pivot, center, hp, range, leech)
    if not hp then return false end
    if SwingBoundsMod then
        local fn = leech and SwingBoundsMod.IsPointInSwingBoundsWithExtraY or SwingBoundsMod.IsPointInSwingBounds
        if fn then
            local ok, res
            if leech then ok, res = pcall(fn, pivot, center, hp, range, 10)
            else ok, res = pcall(fn, pivot, center, hp, range) end
            if ok then return res == true end
        end
    end
    return hp.Y >= pivot.Position.Y - 2 and (hp - center.Position).Magnitude <= range
end

local function swingCenter(pivot, range)
    if SwingBoundsMod and SwingBoundsMod.GetSwingCFrame then
        local ok, c = pcall(SwingBoundsMod.GetSwingCFrame, pivot, -range / 4)
        if ok and typeof(c) == "CFrame" then return c end
    end
    return pivot * CFrame.new(0, 0, -range / 4) + Vector3.new(0, 2, 0)
end

local function toolRange(tool)
    local r = tonumber(tool and tool:GetAttribute("Range"))
    return (finite(r) and r > 0) and r or CONFIG.DefaultSwordRange
end

-- every hittable enemy for a swing from `pivot` (CFrame), sorted by priority
local function meleeTargetsFrom(pivot, range)
    local center = swingCenter(pivot, range)
    local list = {}
    for _, e in ipairs(enemyList()) do
        if enemyAlive(e) and meleeHittable(e) then
            local hp = meleeHitPos(e.model, center)
            if inSwingBounds(pivot, center, hp, range, e.leech) then
                e.dist = (enemyLivePos(e) - pivot.Position).Magnitude
                list[#list + 1] = e
            end
        end
    end
    if S.MeleePriority == "Health" then
        table.sort(list, function(a, b) return ((enemyHealth(a)) or 0) < ((enemyHealth(b)) or 0) end)
    else
        table.sort(list, function(a, b) return a.dist < b.dist end)
    end
    return list
end

local function nearestEnemyTo(pos, radius, filter)
    local best, bestD
    for _, e in ipairs(enemyList()) do
        if enemyAlive(e) and (not filter or filter(e)) then
            local d = (enemyLivePos(e) - pos).Magnitude
            if d <= radius and (not bestD or d < bestD) then best, bestD = e, d end
        end
    end
    return best, bestD
end

local function probeAfterSwing(list, rootPos)
    if not S.RangeProbe or #list == 0 then return end
    local snap = {}
    for i = 1, math.min(#list, 6) do
        local e = list[i]
        local hp = enemyHealth(e)
        if finite(hp) then snap[#snap + 1] = { e = e, hp = hp, d = (enemyLivePos(e) - rootPos).Magnitude } end
    end
    task.delay(0.45, function()
        for _, s in ipairs(snap) do
            local now = enemyHealth(s.e)
            if not s.e.model.Parent or (finite(now) and now < s.hp) then
                Probe.hits += 1
                if not Probe.maxHit or s.d > Probe.maxHit then Probe.maxHit = s.d end
            elseif finite(now) and now >= s.hp then
                Probe.misses += 1
                if not Probe.minMiss or s.d < Probe.minMiss then Probe.minMiss = s.d end
            end
        end
    end)
end

local AuraEquipRetryAt = 0
local function auraEquip(tool)
    if isEquipped(tool) then return true end
    if Hub.Busy or os.clock() < AuraEquipRetryAt then return false end
    if equip(tool) then return true end
    AuraEquipRetryAt = os.clock() + 3
    return false
end

-- teleport next to the target for a few frames so the server sees us in range, swing, go back
local function blinkSwing(weapon, e, range)
    local _, _, r = getChar()
    if not r or isSeated() or Hub.Busy then return false end
    local home = r.CFrame
    local tp = enemyLivePos(e)
    local stand = standPoint(tp, r.Position, math.max(2.5, range * 0.45), tp.Y)
    rawTeleport(flatLook(stand, tp))
    local waitFrom = os.clock()
    repeat RunService.Heartbeat:Wait() until os.clock() - waitFrom >= S.BlinkDelay or not Hub.Running
    local _, _, r2 = getChar()
    if not r2 then return false end
    local list = meleeTargetsFrom(flatLook(r2.Position, enemyLivePos(e)), range)
    if #list == 0 then list = { e } end
    local models = {}
    for i, x in ipairs(list) do models[i] = x.model end
    local sent = remoteSwing(weapon, models, true)
    if sent then probeAfterSwing(list, r2.Position) end
    heartbeats(1)
    if S.BlinkReturn then rawTeleport(home) end
    return sent
end

local function meleeAuraTick()
    local _, h, r = getChar()
    if not r then return false end
    local weapon = bestTool(isMelee)
    if not weapon then return false end
    local range = toolRange(weapon) + S.ReachBonus
    local seated = h.Sit or h.SeatPart ~= nil
    -- face the nearest enemy that could be in reach (straight ahead reaches 1.25 * range)
    local near = nearestEnemyTo(r.Position, range * 1.25 + 6, meleeHittable)
    local pivot = r.CFrame
    if near and S.MeleeFace and not seated then pivot = flatLook(r.Position, enemyLivePos(near)) end
    local list = meleeTargetsFrom(pivot, range)
    if #list > 0 then
        if not swingReady(weapon) then return true end
        if not auraEquip(weapon) then return true end
        if S.MeleeFace and not seated then r.CFrame = pivot end
        local models = {}
        for i, e in ipairs(list) do models[i] = e.model end
        if remoteSwing(weapon, models, true) then probeAfterSwing(list, r.Position) end
        return true
    end
    if S.MeleeBlink and not seated then
        local far = nearestEnemyTo(r.Position, S.BlinkRange, meleeHittable)
        if far and swingReady(weapon) and auraEquip(weapon) then
            blinkSwing(weapon, far, range)
            return true
        end
    end
    return false
end

---------------------------------------------------------------- farm: fuel
-- one Drop puts the whole stacked tool into the furnace (measured: 6 coal burned at once, capped at MaxFuel)
local function fuelValue(t)
    local per = tonumber(t:GetAttribute("Fuel")) or 0
    local count = math.max(1, tonumber(t:GetAttribute("MedicalStackCount")) or 1)
    return per * count
end

local function pickFuelTool(deficit, emergency)
    local bestFit, bestFitV, smallest, smallestV
    for _, container in ipairs({ LP.Character, LP:FindFirstChildOfClass("Backpack") }) do
        if container then
            for _, t in ipairs(container:GetChildren()) do
                if t:IsA("Tool") and isFuelItem(t) and not isMelee(t) then
                    local v = fuelValue(t)
                    if v > 0 then
                        if v <= deficit and (not bestFitV or v > bestFitV) then bestFit, bestFitV = t, v end
                        if not smallestV or v < smallestV then smallest, smallestV = t, v end
                    end
                end
            end
        end
    end
    if bestFit then return bestFit end
    if emergency then return smallest end
    return nil
end

local function needFuel()
    if not (S.AutoFuel and IsRun) then return false end
    local f, m = drillFuel()
    if not f then return false end
    local pct = f / m * 100
    if pct > S.FuelThreshold then return false end
    local tool = pickFuelTool(m - f, pct <= 25)
    if not tool then return false end
    return true, tool, f, m
end

-- drill at or under the threshold and nothing burnable carried: collect and mine fuel before anything else
-- (measured: fuel drains about 1 per second at full throttle; at 0 a goblin wave reached the drill)
local function fuelHungry()
    if not (S.AutoFuel and IsRun) then return false end
    local f, m = drillFuel()
    if not f or f / m * 100 > S.FuelThreshold then return false end
    return pickFuelTool(math.huge, true) == nil
end

local function doFuel()
    local need, tool, f0 = needFuel()
    if not need then return false end
    local d = getDrill()
    local ftp = d and d:FindFirstChild("FuelTouchPart")
    local _, _, r = getChar()
    if not (ftp and r) then return false end
    local stand = standPoint(ftp.Position, r.Position, CONFIG.FuelStandOffset, ftp.Position.Y)
    teleport(flatLook(stand, ftp.Position))
    if not equip(tool) then return true end
    stand = standPoint(ftp.Position, stand, CONFIG.FuelStandOffset, ftp.Position.Y)
    teleport(flatLook(stand, ftp.Position))
    invoke("ToolService", "Drop")
    local t0 = os.clock()
    while os.clock() - t0 < 1.5 do
        local f = drillFuel()
        if f and f > f0 + 0.5 then break end
        task.wait(0.1)
    end
    return true
end

---------------------------------------------------------------- farm: kill (teleports)
local GunEmptyUntil = setmetatable({}, { __mode = "k" })
local function gunUsable(t)
    if (GunEmptyUntil[t] or 0) > os.clock() then return false end
    local mag = t:GetAttribute("Ammo")
    if type(mag) == "number" and mag <= 0 then
        local reserve = LP:GetAttribute(GunReserveAttr[t:GetAttribute("Class")])
        if type(reserve) == "number" and reserve <= 0 then return false end
    end
    return true
end
local function usableGun() return bestTool(function(t) return isGun(t) and gunUsable(t) end) end

local function aimOrigin()
    local ray = baseAimRay()
    local _, _, r = getChar()
    if not r then return nil end
    local o = ray and ray.Origin or r.Position
    if (o - r.Position).Magnitude > 40 then o = r.Position + Vector3.new(0, 1.5, 0) end
    return o
end

local function pickTarget(radius, needSight)
    local _, _, r = getChar()
    if not r then return nil end
    local origin = needSight and aimOrigin()
    local best, bestD
    for _, e in ipairs(enemyList()) do
        local d = (enemyLivePos(e) - r.Position).Magnitude
        if enemyAlive(e) and d <= radius and (not bestD or d < bestD) and (needSight or meleeHittable(e)) then
            local ok = true
            if needSight and S.GunSightCheck then
                local part = enemyAimPart(e.model, S.SilentPart)
                ok = origin ~= nil and part ~= nil and hasLineOfSight(origin, part.Position, e.model)
            end
            if ok then best, bestD = e, d end
        end
    end
    return best, bestD
end

local KillRetryAt = 0

local function doGun(gun, e)
    if not equip(gun) then KillRetryAt = os.clock() + 3 return true end
    local t0 = os.clock()
    local emptySince
    while Hub.Running and S.KillAura and os.clock() - t0 < 3 do
        if needFuel() or not enemyAlive(e) then break end
        local part = enemyAimPart(e.model, S.SilentPart)
        local _, _, r = getChar()
        if not (part and r) then break end
        if (part.Position - r.Position).Magnitude > S.GunRange then break end
        if S.GunSightCheck and not hasLineOfSight(aimOrigin() or r.Position, part.Position, e.model) then break end
        local at = equippedGun()
        if not at then break end
        autoReload(at)
        fireAt(at, part.Position)
        local mag = gun:GetAttribute("Ammo")
        if type(mag) == "number" and mag <= 0 then
            emptySince = emptySince or os.clock()
            if os.clock() - emptySince > 4 then
                GunEmptyUntil[gun] = os.clock() + 20
                break
            end
        else
            emptySince = nil
        end
        task.wait(0.05)
    end
    return true
end

local function doMelee(weapon, e)
    local _, _, r = getChar()
    if not r then return false end
    local range = toolRange(weapon) + S.ReachBonus
    local p = enemyLivePos(e)
    if (p - r.Position).Magnitude > range then
        teleport(flatLook(standPoint(p, r.Position, math.max(3, range * 0.5), p.Y), p))
    end
    if not equip(weapon) then KillRetryAt = os.clock() + 3 return true end
    local t0 = os.clock()
    while Hub.Running and S.KillAura and os.clock() - t0 < 3 do
        if needFuel() or not enemyAlive(e) then break end
        local _, _, rr = getChar()
        if not rr then break end
        p = enemyLivePos(e)
        if (p - rr.Position).Magnitude > range * 1.2 then
            if not S.AuraHunt then break end
            teleport(flatLook(standPoint(p, rr.Position, math.max(3, range * 0.5), p.Y), p))
        else
            rr.CFrame = flatLook(rr.Position, p)
        end
        local _, _, r2 = getChar()
        if r2 then
            local list = meleeTargetsFrom(r2.CFrame, range)
            local models = {}
            for i, x in ipairs(list) do models[i] = x.model end
            if #models == 0 then models = { e.model } end
            if hit(weapon, models, true) then probeAfterSwing(#list > 0 and list or { e }, r2.Position) end
        end
        task.wait(0.05)
    end
    return true
end

-- same target rules as doKill, without acting; lets long tasks yield to combat
local function killWanted()
    if not (S.KillAura and IsRun) or os.clock() < KillRetryAt then return false end
    if S.AuraWeapon ~= "Melee" and usableGun() and pickTarget(S.GunRange, true) then return true end
    if S.AuraWeapon ~= "Gun" and bestTool(isMelee) and pickTarget(S.AuraHunt and S.HuntRadius or 20, false) then return true end
    return false
end

local function doKill()
    if not (S.KillAura and IsRun) or os.clock() < KillRetryAt then return false end
    local mode = S.AuraWeapon
    if mode ~= "Melee" then
        local gun = usableGun()
        if gun then
            local e = pickTarget(S.GunRange, true)
            if not e and S.AuraHunt then
                local far = pickTarget(S.HuntRadius, false)
                if far then
                    local _, _, r = getChar()
                    if r then
                        local keep = math.min(S.GunRange * 0.5, 30)
                        local fp = enemyLivePos(far)
                        teleport(flatLook(standPoint(fp, r.Position, keep, fp.Y + 2), fp))
                        task.wait(0.1)
                        e = far
                    end
                end
            end
            if e then return doGun(gun, e) end
        end
        if mode == "Gun" then return false end
    end
    local weapon = bestTool(isMelee)
    if not weapon then return false end
    local e = pickTarget(S.AuraHunt and S.HuntRadius or toolRange(weapon) * 1.25 + S.ReachBonus, false)
    if not e then return false end
    return doMelee(weapon, e)
end

---------------------------------------------------------------- farm: collect
local FailedItems = setmetatable({}, { __mode = "k" })

local function itemCategory(it) return it:GetAttribute("Category") or "?" end

local function collectCandidate()
    local folder = workspace:FindFirstChild("Items")
    local _, _, r = getChar()
    if not (folder and r) then return nil end
    local hungry = fuelHungry()
    local filter = next(S.CollectCategories) ~= nil
    local best, bestD
    for _, it in ipairs(folder:GetChildren()) do
        if it:GetAttribute("ItemDatabaseId") and not (FailedItems[it] and FailedItems[it] > os.clock()) then
            local wanted
            if hungry then wanted = itemCategory(it) == "Fuel" else wanted = not filter or S.CollectCategories[itemCategory(it)] end
            if wanted then
                local p = posOf(it)
                if p then
                    local d = (p - r.Position).Magnitude
                    if d <= S.CollectRadius and (not bestD or d < bestD) then best, bestD = it, d end
                end
            end
        end
    end
    return best
end

local InvCache = { t = 0, full = false }
local function inventoryFull()
    -- LocalPlayer CarryUsage / CarryCapacity attributes follow pickups live (measured 2 -> 3)
    local u, c = LP:GetAttribute("CarryUsage"), LP:GetAttribute("CarryCapacity")
    if finite(u) and finite(c) and c > 0 then return u >= c end
    if os.clock() - InvCache.t < 3 then return InvCache.full end
    InvCache.t = os.clock()
    local ok, inv = invoke("CarryInventoryService", "GetInventory")
    if ok and type(inv) == "table" and finite(inv.Usage) and finite(inv.Capacity) then
        InvCache.full = inv.Usage >= inv.Capacity
    end
    return InvCache.full
end

local function doCollect()
    if not IsRun or not (S.AutoCollect or fuelHungry()) then return false end
    if inventoryFull() then return false end
    local it = collectCandidate()
    if not it then return false end
    local p = posOf(it)
    local _, _, r = getChar()
    if not (p and r) then return false end
    teleport(flatLook(p + Vector3.new(0, 3, 0), p + (r.Position - p) * Vector3.new(1, 0, 1)))
    task.wait(0.12)
    local ok, res = invoke("CarryInventoryService", "Pickup", it)
    if not (ok and res == true) then
        FailedItems[it] = os.clock() + 20
    else
        InvCache.t = 0
    end
    return true
end

---------------------------------------------------------------- farm: chests
-- ChestNode parts (tag) carry a ProximityPrompt "Interact" (MaxActivationDistance 12, hold 0.5). Measured 2026-11-30:
-- fireproximityprompt from 5 studs opened a TutorialCommonChest, the node lost its tag and the loot dropped into
-- workspace.Items (GoldBar, Rusty_Helmet). Locked chests are skipped.
local Chest = { retryAt = setmetatable({}, { __mode = "k" }) }

function Chest.prompt(node)
    for _, d in ipairs(node:GetDescendants()) do
        if d:IsA("ProximityPrompt") and d.Enabled then return d end
    end
    return nil
end

function Chest.promptPos(prompt, node)
    local p = prompt.Parent
    if p and p:IsA("Attachment") then return p.WorldPosition end
    if p and p:IsA("BasePart") then return p.Position end
    return node.Position
end

function Chest.openable(node)
    if not (node:IsA("BasePart") and node:IsDescendantOf(workspace)) then return nil end
    local state = node:GetAttribute("ChestOpenState")
    if state ~= nil and state ~= "Idle" then return nil end
    if node:GetAttribute("Locked") == true then return nil end
    if (Chest.retryAt[node] or 0) > os.clock() then return nil end
    return Chest.prompt(node)
end

function Chest.list(origin, radius)
    local list = {}
    for _, node in ipairs(CS:GetTagged("ChestNode")) do
        local prompt = Chest.openable(node)
        if prompt then
            local pos = Chest.promptPos(prompt, node)
            local d = (pos - origin).Magnitude
            if d <= radius then list[#list + 1] = { node = node, prompt = prompt, pos = pos, d = d } end
        end
    end
    table.sort(list, function(a, b) return a.d < b.d end)
    return list
end

function Chest.fire(c)
    Chest.retryAt[c.node] = os.clock() + 15
    if not fireproximityprompt then return false end
    return (pcall(fireproximityprompt, c.prompt))
end

-- farm worker step: teleport next to the nearest closed chest and open it
local function doChest()
    if not (IsRun and S.AutoChest and fireproximityprompt) then return false end
    local _, _, r = getChar()
    if not r then return false end
    local c = Chest.list(r.Position, S.ChestRadius)[1]
    if not c then return false end
    teleport(flatLook(standPoint(c.pos, r.Position, 5, c.pos.Y + 1), c.pos))
    task.wait(0.3)
    Chest.fire(c)
    local t0 = os.clock()
    while os.clock() - t0 < 2 and c.prompt.Parent and c.node:HasTag("ChestNode") do task.wait(0.1) end
    return true
end

---------------------------------------------------------------- farm: mine
local function oreHealth(o)
    local h = o:FindFirstChild("Health")
    if h and h:IsA("ValueBase") and finite(h.Value) then return h.Value end
    return nil
end

-- horizontal distance from `pos` to the ore's side; the server range check matched this (14.3 hit, 17.2 miss at Range 14)
local function oreSurfaceDist(o, pos)
    local half = math.max(o.Size.X, o.Size.Z) * 0.5
    local d = (o.Position - pos) * Vector3.new(1, 0, 1)
    return math.max(0, d.Magnitude - half)
end

local function oreWanted(o, filter, coalOnly)
    if not (o:IsA("BasePart") and o:IsDescendantOf(workspace) and o:GetAttribute("OreLoaded")) then return false end
    local hp = oreHealth(o)
    if not (hp and hp > 0) then return false end
    local kind = o:GetAttribute("SessionOreType") or "?"
    if coalOnly then return kind == "Coal" end
    return not filter or S.MineTypes[kind] == true
end

local function oreTargetsAround(pos, range)
    local filter = next(S.MineTypes) ~= nil
    local list = {}
    for _, o in ipairs(CS:GetTagged("Ore")) do
        if oreWanted(o, filter, false) and oreSurfaceDist(o, pos) <= range then list[#list + 1] = o end
    end
    return list
end

local function nearestOre()
    local _, _, r = getChar()
    if not r then return nil end
    local filter = next(S.MineTypes) ~= nil
    local coalOnly = fuelHungry()
    local best, bestD
    for _, o in ipairs(CS:GetTagged("Ore")) do
        if oreWanted(o, filter, coalOnly) then
            local d = (o.Position - r.Position).Magnitude
            if d <= S.MineRadius and (not bestD or d < bestD) then best, bestD = o, d end
        end
    end
    return best
end

local function mineStand(ore, from)
    local half = math.max(ore.Size.X, ore.Size.Z) * 0.5
    return standPoint(ore.Position, from, half + CONFIG.MineStandOffset, ore.Position.Y + 2)
end

local function doMine()
    if not IsRun or not (S.AutoMine or fuelHungry()) then return false end
    local ore = nearestOre()
    if not ore then return false end
    local pick = bestTool(isPickaxe)
    if not pick then return false end
    local _, _, r = getChar()
    if not r then return false end
    teleport(flatLook(mineStand(ore, r.Position), ore.Position))
    if not equip(pick) then return true end
    local t0 = os.clock()
    while Hub.Running and (S.AutoMine or fuelHungry()) and os.clock() - t0 < 20 do
        local hp = oreHealth(ore)
        if not ore.Parent or not hp or hp <= 0 then break end
        if needFuel() then break end
        if killWanted() then break end
        local _, _, rr = getChar()
        if not rr then break end
        if oreSurfaceDist(ore, rr.Position) > S.MineAuraRange - 1 then
            teleport(flatLook(mineStand(ore, rr.Position), ore.Position))
        else
            rr.CFrame = flatLook(rr.Position, ore.Position)
        end
        local _, _, r2 = getChar()
        if r2 then
            local list = oreTargetsAround(r2.Position, S.MineAuraRange)
            if not table.find(list, ore) then table.insert(list, 1, ore) end
            hit(pick, list, false)
        end
        task.wait(0.05)
    end
    return true
end

---------------------------------------------------------------- worker
task.spawn(function()
    while Hub.Running do
        local did = false
        if IsRun and getChar() then
            Hub.Busy = true
            local ok, err = pcall(function()
                did = doFuel()
                if not did then did = doKill() end
                if not did then did = doChest() end
                if not did then did = doCollect() end
                if not did then did = doMine() end
                if S.AutoDrive and S.AutoSeat and not isDriver() then
                    local d = getDrill()
                    if d and d:GetAttribute("DriverUserId") == nil then takeSeat() end
                end
            end)
            Hub.Busy = false
            if not ok then warn("[DrillHub] worker: " .. tostring(err)) end
        end
        task.wait(did and 0.05 or 0.25)
    end
end)

---------------------------------------------------------------- auras loop (melee + miner)
local function minerAuraTick()
    local _, _, r = getChar()
    if not r then return end
    local pick = bestTool(isPickaxe)
    if not pick then return end
    local ores = oreTargetsAround(r.Position, S.MineAuraRange)
    if #ores > 0 and swingReady(pick) and auraEquip(pick) then remoteSwing(pick, ores, false) end
end

task.spawn(function()
    while Hub.Running do
        if IsRun and getChar() then
            local busyMelee = false
            if S.MeleeAura then
                local ok, res = pcall(meleeAuraTick)
                if not ok then warn("[DrillHub] melee aura: " .. tostring(res)) else busyMelee = res end
            end
            if S.MineAura and not busyMelee then
                local ok, err = pcall(minerAuraTick)
                if not ok then warn("[DrillHub] miner aura: " .. tostring(err)) end
            end
        end
        task.wait(0.05)
    end
end)

---------------------------------------------------------------- auto grab (no teleport)
local GrabRetryAt = setmetatable({}, { __mode = "k" })
local GrabInFlight = 0

local function grabTick()
    if inventoryFull() then return end
    local folder = workspace:FindFirstChild("Items")
    local _, _, r = getChar()
    if not (folder and r) then return end
    local filter = next(S.CollectCategories) ~= nil
    local now = os.clock()
    local list = {}
    for _, it in ipairs(folder:GetChildren()) do
        if it:GetAttribute("ItemDatabaseId") and (GrabRetryAt[it] or 0) <= now
            and (not filter or S.CollectCategories[itemCategory(it)]) then
            local p = posOf(it)
            if p then
                local d = (p - r.Position).Magnitude
                if d <= S.GrabRange then list[#list + 1] = { it = it, d = d } end
            end
        end
    end
    table.sort(list, function(a, b) return a.d < b.d end)
    for i = 1, math.min(#list, 4) do
        if GrabInFlight >= 4 then break end
        local it = list[i].it
        GrabRetryAt[it] = now + 1.5
        GrabInFlight += 1
        task.spawn(function()
            local ok, res = invoke("CarryInventoryService", "Pickup", it)
            GrabInFlight -= 1
            if ok and res == true then InvCache.t = 0 else GrabRetryAt[it] = os.clock() + 4 end
        end)
    end
end

task.spawn(function()
    while Hub.Running do
        if IsRun and S.AutoGrab and getChar() then
            local ok, err = pcall(grabTick)
            if not ok then warn("[DrillHub] grab: " .. tostring(err)) end
        end
        task.wait(0.2)
    end
end)

---------------------------------------------------------------- chest aura (no teleport)
task.spawn(function()
    while Hub.Running do
        if IsRun and S.ChestAura and fireproximityprompt then
            local _, _, r = getChar()
            if r then
                for _, c in ipairs(Chest.list(r.Position, 11)) do pcall(Chest.fire, c) end
            end
        end
        task.wait(0.5)
    end
end)

---------------------------------------------------------------- lobby
local function startSoloRun()
    if not IsLobby then return false, "로비에서만 가능합니다" end
    local zone
    for _, z in ipairs(CS:GetTagged("PartyZone")) do
        if (z:GetAttribute("PlayerCount") or 0) == 0 and (z:GetAttribute("State") or 0) == 0 and z:IsA("BasePart") then
            zone = z
            break
        end
    end
    if not zone then return false, "빈 출발 구역이 없습니다" end
    local re = remote("TeleportManagerService", "RE", "CreateZone")
    if not re then return false, "CreateZone 리모트 없음" end
    local got
    local conn = re.OnClientEvent:Connect(function(z) got = z end)
    teleport(zone.CFrame + Vector3.new(0, 3, 0))
    task.wait(0.3)
    invoke("TeleportManagerService", "TouchedZone", zone)
    local t0 = os.clock()
    while not got and os.clock() - t0 < 6 do task.wait(0.1) end
    conn:Disconnect()
    if not got then return false, "구역 생성 신호가 오지 않았습니다" end
    local ok, res = invoke("TeleportManagerService", "CreatedZone", got, S.PartySize, "Earth", S.Ranked, S.FriendsOnly)
    if ok and res then return true, "출발 준비 완료. 곧 텔레포트됩니다" end
    return false, "서버가 거절했습니다: " .. tostring(res)
end

local QuestTiers = { "Easy", "Medium", "Hard" }
local function claimQuests()
    local n = 0
    for _, tier in ipairs(QuestTiers) do
        local ok, res = invoke("QuestService", "ClaimQuestReward", tier)
        if ok and res then n += 1 end
    end
    return n
end

local function claimThanksgiving()
    local ok, st = invoke("ThanksgivingService", "GetState")
    if not (ok and type(st) == "table" and st.Active) then return 0 end
    local n = 0
    local earned = tonumber(st.TotalEarned) or 0
    local claimed = tonumber(st.ClaimedTierCount) or 0
    if type(st.Tiers) == "table" then
        for i, tier in ipairs(st.Tiers) do
            if i > claimed and type(tier) == "table" and earned >= (tonumber(tier.TurkeyLegs) or math.huge) then
                local ok2, res = invoke("ThanksgivingService", "ClaimReward", "Tier:" .. i)
                if ok2 and res then n += 1 end
            end
        end
    end
    if type(st.PendingRewards) == "table" then
        for _, pr in ipairs(st.PendingRewards) do
            if type(pr) == "table" and pr.Plate and pr.Id then
                local ok2, res = invoke("ThanksgivingService", "ClaimReward", pr.Id)
                if ok2 and res then n += 1 end
            end
        end
    end
    return n
end

local function openAllChests()
    local ok, owned = invoke("ArmoryChestService", "GetOwnedChests")
    if not (ok and type(owned) == "table") then return 0 end
    local n = 0
    for name, count in pairs(owned) do
        count = math.clamp(tonumber(count) or 0, 0, 200)
        for _ = 1, count do
            if not Hub.Running then return n end
            local ok2 = invoke("ArmoryChestService", "OpenChest", name)
            if ok2 then n += 1 end
            task.wait(0.6)
        end
    end
    return n
end

task.spawn(function()
    while Hub.Running do
        if S.AutoQuests then pcall(claimQuests) end
        if S.AutoThanksgiving then pcall(claimThanksgiving) end
        if S.AutoOpenOwned then pcall(openAllChests) end
        for _ = 1, 60 do
            if not Hub.Running then break end
            task.wait(1)
        end
    end
end)

---------------------------------------------------------------- player
local Defaults = {}
local function captureDefaults(h)
    if h and not Defaults.captured then
        Defaults.WalkSpeed = h.WalkSpeed
        Defaults.JumpPower = h.JumpPower
        Defaults.UseJumpPower = h.UseJumpPower
        Defaults.captured = true
    end
end

local NoclipParts = {}
local FlyBV, FlyBG

local function stopFly()
    if FlyBV then FlyBV:Destroy() FlyBV = nil end
    if FlyBG then FlyBG:Destroy() FlyBG = nil end
    local _, h = getChar()
    if h then h.PlatformStand = false end
end

local function restoreNoclip()
    for part, cc in pairs(NoclipParts) do
        if part.Parent then part.CanCollide = cc end
    end
    table.clear(NoclipParts)
end

track(RunService.Stepped:Connect(function()
    if not Hub.Running or not S.Noclip then return end
    local c = getChar()
    if not c then return end
    for _, p in ipairs(c:GetDescendants()) do
        if p:IsA("BasePart") and p.CanCollide then
            if NoclipParts[p] == nil then NoclipParts[p] = true end
            p.CanCollide = false
        end
    end
end))

track(RunService.Heartbeat:Connect(function()
    if not Hub.Running then return end
    local _, h, r = getChar()
    if not h then return end
    captureDefaults(h)
    if S.SpeedOn and h.WalkSpeed ~= S.WalkSpeed then h.WalkSpeed = S.WalkSpeed end
    if S.JumpOn then
        h.UseJumpPower = true
        if h.JumpPower ~= S.JumpPower then h.JumpPower = S.JumpPower end
    end
    if S.Fly then
        if not FlyBV or FlyBV.Parent ~= r then
            stopFly()
            FlyBV = Instance.new("BodyVelocity")
            FlyBV.MaxForce = Vector3.new(1e9, 1e9, 1e9)
            FlyBV.Velocity = Vector3.zero
            FlyBV.Parent = r
            FlyBG = Instance.new("BodyGyro")
            FlyBG.MaxTorque = Vector3.new(1e9, 1e9, 1e9)
            FlyBG.P = 9e4
            FlyBG.Parent = r
        end
        h.PlatformStand = true
        local cam = workspace.CurrentCamera
        local look = cam.CFrame.LookVector
        local right = cam.CFrame.RightVector
        local md = h.MoveDirection
        local flatF = Vector3.new(look.X, 0, look.Z)
        local flatR = Vector3.new(right.X, 0, right.Z)
        local fwd = flatF.Magnitude > 0 and md:Dot(flatF.Unit) or 0
        local side = flatR.Magnitude > 0 and md:Dot(flatR.Unit) or 0
        local vel = look * fwd + right * side
        if UIS:IsKeyDown(Enum.KeyCode.Space) or h.Jump then vel += Vector3.new(0, 1, 0) end
        if UIS:IsKeyDown(Enum.KeyCode.LeftControl) then vel -= Vector3.new(0, 1, 0) end
        if vel.Magnitude > 1 then vel = vel.Unit end
        FlyBV.Velocity = vel * S.FlySpeed
        FlyBG.CFrame = cam.CFrame
    elseif FlyBV then
        stopFly()
    end
end))

track(UIS.JumpRequest:Connect(function()
    if not (Hub.Running and S.InfJump) then return end
    local _, h = getChar()
    if h then h:ChangeState(Enum.HumanoidStateType.Jumping) end
end))

track(LP.Idled:Connect(function()
    if not (Hub.Running and S.AntiAFK) then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end))

track(LP.CharacterAdded:Connect(function()
    Defaults.captured = false
    table.clear(NoclipParts)
    FlyBV, FlyBG = nil, nil
end))

---------------------------------------------------------------- visual: lighting
local LightingSaved
local function setFullbright(on)
    if on then
        if not LightingSaved then
            LightingSaved = {
                Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime, FogEnd = Lighting.FogEnd,
                GlobalShadows = Lighting.GlobalShadows, Ambient = Lighting.Ambient, OutdoorAmbient = Lighting.OutdoorAmbient,
                Atmos = {},
            }
            for _, a in ipairs(Lighting:GetChildren()) do
                if a:IsA("Atmosphere") then LightingSaved.Atmos[a] = a.Density end
            end
        end
        Lighting.Brightness = 2
        Lighting.ClockTime = 14
        Lighting.FogEnd = 1e5
        Lighting.GlobalShadows = false
        Lighting.Ambient = Color3.fromRGB(178, 178, 178)
        Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
        for a in pairs(LightingSaved.Atmos) do if a.Parent then a.Density = 0 end end
    elseif LightingSaved then
        for k, v in pairs(LightingSaved) do
            if k ~= "Atmos" then pcall(function() Lighting[k] = v end) end
        end
        for a, d in pairs(LightingSaved.Atmos) do if a.Parent then a.Density = d end end
        LightingSaved = nil
    end
end

---------------------------------------------------------------- visual: billboard ESP (ores, items, chests, players)
local RarityColor = {
    Common = Color3.fromRGB(200, 200, 200), Uncommon = Color3.fromRGB(90, 220, 110),
    Rare = Color3.fromRGB(70, 150, 255), Epic = Color3.fromRGB(180, 90, 255),
    Legendary = Color3.fromRGB(255, 170, 40), Mythic = Color3.fromRGB(255, 60, 80),
}

local function chestColor(model)
    local m = model:lower()
    if m:find("void") or m:find("mythic") then return RarityColor.Mythic end
    if m:find("legend") or m:find("diamond") then return RarityColor.Legendary end
    if m:find("epic") then return RarityColor.Epic end
    if m:find("gold") or m:find("rare") then return Color3.fromRGB(255, 215, 0) end
    if m:find("uncommon") then return RarityColor.Uncommon end
    return Color3.fromRGB(255, 190, 120)
end

local EspRoot = Instance.new("Folder")
EspRoot.Name = "DrillHubESP"
EspRoot.Parent = (gethui and gethui()) or CoreGui
local EspObjects = {}

local function makeBillboard(adornee, color)
    local bb = Instance.new("BillboardGui")
    bb.AlwaysOnTop = true
    bb.Size = UDim2.fromOffset(200, 36)
    bb.StudsOffset = Vector3.new(0, 3, 0)
    bb.LightInfluence = 0
    bb.Adornee = adornee
    local lbl = Instance.new("TextLabel")
    lbl.BackgroundTransparency = 1
    lbl.Size = UDim2.fromScale(1, 1)
    lbl.Font = Enum.Font.GothamBold
    lbl.TextSize = 13
    lbl.TextColor3 = color
    lbl.TextStrokeTransparency = 0.35
    lbl.Parent = bb
    bb.Parent = EspRoot
    return bb, lbl
end

local function espTargets()
    local list = {}
    local _, _, r = getChar()
    local cam = workspace.CurrentCamera
    local origin = r and r.Position or (cam and cam.CFrame.Position) or Vector3.zero
    local function add(key, adornee, pos, text, color, highlight)
        if #list >= 200 then return end
        local d = (pos - origin).Magnitude
        if d <= S.EspDistance then
            list[#list + 1] = { key = key, adornee = adornee, text = text .. string.format("  [%dm]", math.floor(d)), color = color, hl = highlight }
        end
    end
    if S.EspOres then
        for _, o in ipairs(CS:GetTagged("Ore")) do
            local hp = oreHealth(o)
            if o:IsA("BasePart") and hp and hp > 0 then
                add(o, o, o.Position, (o:GetAttribute("SessionOreType") or "Ore") .. "  " .. fmt(hp) .. " HP", Color3.fromRGB(255, 220, 120))
            end
        end
    end
    if S.EspItems then
        local f = workspace:FindFirstChild("Items")
        if f then
            for _, it in ipairs(f:GetChildren()) do
                local p = posOf(it)
                if p and it:GetAttribute("ItemDatabaseId") then
                    local name = it:GetAttribute("DisplayName") or it.Name
                    local val = it:GetAttribute("Value")
                    add(it, it, p, name .. (finite(val) and ("  $" .. fmt(val)) or ""), RarityColor[it:GetAttribute("Rarity")] or Color3.new(1, 1, 1))
                end
            end
        end
    end
    if S.EspChests then
        -- ChestNode parts carry SessionChestSelectedModel / ChestOpenState / Locked (measured)
        for _, node in ipairs(CS:GetTagged("ChestNode")) do
            if node:IsA("BasePart") and node:IsDescendantOf(workspace) then
                local state = node:GetAttribute("ChestOpenState")
                if state == nil or state == "Idle" then
                    local model = tostring(node:GetAttribute("SessionChestSelectedModel") or "Chest")
                    local label = model:gsub("Chest$", ""):gsub("(%l)(%u)", "%1 %2")
                    local lock = node:GetAttribute("Locked") == true and "  (잠김)" or ""
                    add(node, node, node.Position, "상자 " .. label .. lock, chestColor(model))
                end
            end
        end
        for _, crate in ipairs(CS:GetTagged("SupplyCrate")) do
            local p = posOf(crate)
            if p then add(crate, crate, p, "보급 상자", Color3.fromRGB(120, 255, 200)) end
        end
    end
    if S.EspPlayers then
        for _, pl in ipairs(Players:GetPlayers()) do
            if pl ~= LP and pl.Character then
                local p = posOf(pl.Character:FindFirstChild("HumanoidRootPart") or pl.Character)
                if p then add(pl.Character, pl.Character, p, pl.DisplayName, Color3.fromRGB(110, 200, 255), true) end
            end
        end
    end
    return list
end

local HighlightCount = 0
local function clearEsp()
    for key, o in pairs(EspObjects) do
        if o.bb then o.bb:Destroy() end
        if o.hl then o.hl:Destroy() end
        EspObjects[key] = nil
    end
    HighlightCount = 0
end

task.spawn(function()
    while Hub.Running do
        local anyOn = S.EspOres or S.EspItems or S.EspPlayers or S.EspChests
        if anyOn then
            local ok, list = pcall(espTargets)
            if ok then
                local seen = {}
                for _, t in ipairs(list) do
                    seen[t.key] = true
                    local o = EspObjects[t.key]
                    if not o then
                        local bb, lbl = makeBillboard(t.adornee, t.color)
                        o = { bb = bb, lbl = lbl }
                        if t.hl and HighlightCount < 28 then
                            local hl = Instance.new("Highlight")
                            hl.Adornee = t.adornee
                            hl.FillColor = t.color
                            hl.FillTransparency = 0.7
                            hl.OutlineColor = t.color
                            hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                            hl.Parent = EspRoot
                            o.hl = hl
                            HighlightCount += 1
                        end
                        EspObjects[t.key] = o
                    end
                    o.lbl.Text = t.text
                end
                for key, o in pairs(EspObjects) do
                    if not seen[key] then
                        if o.bb then o.bb:Destroy() end
                        if o.hl then o.hl:Destroy() HighlightCount -= 1 end
                        EspObjects[key] = nil
                    end
                end
            end
        elseif next(EspObjects) then
            clearEsp()
        end
        task.wait(0.5)
    end
end)

---------------------------------------------------------------- visual: Drawing layer (FOV, target line, enemy boxes)
local HasDrawing = type(Drawing) == "table" and type(Drawing.new) == "function"
local Drawings = {}
local function newDrawing(kind, props)
    if not HasDrawing then return nil end
    local ok, d = pcall(Drawing.new, kind)
    if not ok or not d then return nil end
    for k, v in pairs(props or {}) do pcall(function() d[k] = v end) end
    Drawings[#Drawings + 1] = d
    return d
end

local FovCircle = newDrawing("Circle", { Thickness = 1.5, NumSides = 64, Filled = false, Transparency = 1, Visible = false })
local TargetLine = newDrawing("Line", { Thickness = 1.5, Transparency = 1, Visible = false })
local TargetDot = newDrawing("Circle", { Thickness = 1, NumSides = 16, Filled = true, Radius = 4, Transparency = 1, Visible = false })

local EnemyDraw = {} -- model -> drawing set
local function enemyDrawSet(model)
    local set = EnemyDraw[model]
    if set then return set end
    set = {
        box = newDrawing("Square", { Thickness = 1.5, Filled = false, Transparency = 1, Visible = false }),
        boxOutline = newDrawing("Square", { Thickness = 3, Filled = false, Transparency = 0.6, Color = Color3.new(0, 0, 0), Visible = false }),
        name = newDrawing("Text", { Size = 13, Center = true, Outline = true, Transparency = 1, Visible = false }),
        hpBack = newDrawing("Line", { Thickness = 4, Transparency = 0.7, Color = Color3.new(0, 0, 0), Visible = false }),
        hpBar = newDrawing("Line", { Thickness = 2, Transparency = 1, Visible = false }),
        tracer = newDrawing("Line", { Thickness = 1, Transparency = 0.8, Visible = false }),
    }
    EnemyDraw[model] = set
    return set
end

local function hideSet(set)
    for _, d in pairs(set) do pcall(function() d.Visible = false end) end
end

local function removeSet(model)
    local set = EnemyDraw[model]
    if not set then return end
    for _, d in pairs(set) do
        pcall(function() d.Visible = false end)
        pcall(function() d:Remove() end)
        local i = table.find(Drawings, d)
        if i then table.remove(Drawings, i) end
    end
    EnemyDraw[model] = nil
end

local HeightCache = setmetatable({}, { __mode = "k" })
local function modelHeight(model)
    local h = HeightCache[model]
    if h then return h end
    local ok, size = pcall(function() return model:GetExtentsSize() end)
    h = (ok and finite(size.Y) and size.Y > 0.5 and size.Y < 80) and size.Y or 5
    HeightCache[model] = h
    return h
end

local function drawEnemies(cam, rootPos)
    local seen = {}
    if S.EnemyEsp and HasDrawing then
        local vp = cam.ViewportSize
        for _, e in ipairs(enemyList()) do
            local pos = enemyLivePos(e)
            local dist = (pos - rootPos).Magnitude
            if dist <= S.EnemyEspDistance and enemyAlive(e) then
                seen[e.model] = true
                local set = enemyDrawSet(e.model)
                local h = modelHeight(e.model)
                local top, onTop = cam:WorldToViewportPoint(pos + Vector3.new(0, h * 0.5, 0))
                local bot, onBot = cam:WorldToViewportPoint(pos - Vector3.new(0, h * 0.5, 0))
                if onTop and onBot and top.Z > 0 then
                    local height = math.max(4, math.abs(bot.Y - top.Y))
                    local width = height * 0.6
                    local x, y = top.X - width / 2, top.Y
                    local col = S.EnemyColor
                    if SA.Target == e then col = S.FovColor end
                    if S.EnemyBox then
                        set.boxOutline.Position = Vector2.new(x, y) set.boxOutline.Size = Vector2.new(width, height) set.boxOutline.Visible = true
                        set.box.Position = Vector2.new(x, y) set.box.Size = Vector2.new(width, height) set.box.Color = col set.box.Visible = true
                    else
                        set.box.Visible = false set.boxOutline.Visible = false
                    end
                    if S.EnemyName then
                        local hp, mhp = enemyHealth(e)
                        local name = e.model:GetAttribute("RealName") or e.model.Name
                        set.name.Text = string.format("%s  %s/%s  %dm", tostring(name), fmt(hp), fmt(mhp), math.floor(dist))
                        set.name.Position = Vector2.new(top.X, y - 16)
                        set.name.Color = col
                        set.name.Visible = true
                    else
                        set.name.Visible = false
                    end
                    if S.EnemyHealth then
                        local hp, mhp = enemyHealth(e)
                        local frac = (finite(hp) and finite(mhp) and mhp > 0) and math.clamp(hp / mhp, 0, 1) or 1
                        set.hpBack.From = Vector2.new(x - 5, y + height) set.hpBack.To = Vector2.new(x - 5, y) set.hpBack.Visible = true
                        set.hpBar.From = Vector2.new(x - 5, y + height) set.hpBar.To = Vector2.new(x - 5, y + height - height * frac)
                        set.hpBar.Color = Color3.fromRGB(255, 60, 60):Lerp(Color3.fromRGB(80, 255, 110), frac)
                        set.hpBar.Visible = true
                    else
                        set.hpBack.Visible = false set.hpBar.Visible = false
                    end
                    if S.EnemyTracer then
                        set.tracer.From = Vector2.new(vp.X / 2, vp.Y) set.tracer.To = Vector2.new(top.X, bot.Y)
                        set.tracer.Color = col set.tracer.Visible = true
                    else
                        set.tracer.Visible = false
                    end
                else
                    hideSet(set)
                end
            end
        end
    end
    for model in pairs(EnemyDraw) do
        if not seen[model] then
            if model.Parent then hideSet(EnemyDraw[model]) else removeSet(model) end
        end
    end
end

local LastTrigger = 0
track(RunService.RenderStepped:Connect(function()
    if not Hub.Running then return end
    local cam = workspace.CurrentCamera
    local _, _, r = getChar()
    if not cam then return end

    -- silent aim target
    if (S.SilentAim or S.TriggerBot) and r then
        local e, part, ang = pickSilentTarget()
        SA.Target, SA.Angle = e, ang
        SA.Point = part and part.Position or nil
    else
        SA.Target, SA.Point, SA.Angle = nil, nil, nil
    end

    -- fov circle + target line
    local ray = (S.ShowFov or S.ShowTargetLine) and S.SilentAim and baseAimRay()
    if FovCircle then
        if ray and S.ShowFov then
            local c = cam:WorldToViewportPoint(ray.Origin + ray.Direction * 100)
            local half = math.rad(cam.FieldOfView / 2)
            local px = math.tan(math.rad(math.min(S.SilentFov, 89))) / math.tan(half) * (cam.ViewportSize.Y / 2)
            FovCircle.Position = Vector2.new(c.X, c.Y)
            FovCircle.Radius = math.clamp(px, 2, 4000)
            FovCircle.Color = S.FovColor
            FovCircle.Visible = true
        else
            FovCircle.Visible = false
        end
    end
    if TargetLine and TargetDot then
        if ray and S.ShowTargetLine and SA.Point then
            local c = cam:WorldToViewportPoint(ray.Origin + ray.Direction * 100)
            local t, on = cam:WorldToViewportPoint(SA.Point)
            if on then
                TargetLine.From = Vector2.new(c.X, c.Y) TargetLine.To = Vector2.new(t.X, t.Y) TargetLine.Color = S.FovColor TargetLine.Visible = true
                TargetDot.Position = Vector2.new(t.X, t.Y) TargetDot.Color = S.FovColor TargetDot.Visible = true
            else
                TargetLine.Visible = false TargetDot.Visible = false
            end
        else
            TargetLine.Visible = false TargetDot.Visible = false
        end
    end

    if S.SilentAim or S.TriggerBot or S.KillAura then pcall(patchActiveCamGun) end

    -- trigger bot + auto reload on whatever gun is in hand
    local at = (S.TriggerBot or S.AutoReload) and equippedGun()
    if at then
        autoReload(at)
        if S.TriggerBot and SA.Point and os.clock() - LastTrigger > 0.05 then
            LastTrigger = os.clock()
            fireAt(at, SA.Point)
        end
    end

    if r and (S.EnemyEsp or next(EnemyDraw)) then
        local ok, err = pcall(drawEnemies, cam, r.Position)
        if not ok and not Hub.DrawWarned then Hub.DrawWarned = true warn("[DrillHub] esp: " .. tostring(err)) end
    end
end))

---------------------------------------------------------------- teleports
local function nearestNamed(pattern)
    local _, _, r = getChar()
    if not r then return nil end
    local best, bestD
    for _, m in ipairs(workspace:GetChildren()) do
        if m:IsA("Model") and m.Name:find(pattern) then
            local p = posOf(m)
            if p then
                local d = (p - r.Position).Magnitude
                if not bestD or d < bestD then best, bestD = p, d end
            end
        end
    end
    return best
end

---------------------------------------------------------------- unload
function Hub.Unload()
    if not Hub.Running then return end
    Hub.Running = false
    for _, c in ipairs(Connections) do pcall(function() c:Disconnect() end) end
    table.clear(Connections)
    if HookOk and OldNamecall then pcall(hookmetamethod, game, "__namecall", OldNamecall) end
    if CamCtrl and Orig.GetAimRay then pcall(function() CamCtrl.GetAimRay = Orig.GetAimRay end) end
    for cls, fn in pairs(Orig.ShootByClass or {}) do
        pcall(function() cls.Shoot = fn end)
        Orig.ShootByClass[cls] = nil
    end
    for _, d in ipairs(Drawings) do
        pcall(function() d.Visible = false end)
        pcall(function() d:Remove() end)
    end
    table.clear(Drawings)
    table.clear(EnemyDraw)
    clearEsp()
    pcall(function() EspRoot:Destroy() end)
    setFullbright(false)
    stopFly()
    restoreNoclip()
    local _, h = getChar()
    if h and Defaults.captured then
        h.WalkSpeed = Defaults.WalkSpeed
        h.JumpPower = Defaults.JumpPower
        h.UseJumpPower = Defaults.UseJumpPower
    end
    if Library and not Library.Unloaded then pcall(function() Library:Unload() end) end
    if env.DrillHub == Hub then env.DrillHub = nil end
end

---------------------------------------------------------------- UI (Obsidian)
local function loadRemote(path)
    local ok, res = pcall(function() return loadstring(game:HttpGet(CONFIG.ObsidianRepo .. path))() end)
    if ok and type(res) == "table" then return res end
    warn("[DrillHub] " .. path .. " 로드 실패: " .. tostring(res))
    return nil
end

-- built inside a function so its locals do not count against the main chunk's 200-register limit
local function buildUI()
    Library = loadRemote("Library.lua")
    if not Library then
        Hub.Unload()
        return false
    end
    local ThemeManager = loadRemote("addons/ThemeManager.lua")
    local SaveManager = loadRemote("addons/SaveManager.lua")
    local Toggles, Options = Library.Toggles, Library.Options
    Hub.Library = Library

    Library.ForceCheckbox = false
    Library.ShowToggleFrameInKeybinds = true

    local Window = Library:CreateWindow({
        Title = "Drill Hub",
        Footer = "v" .. CONFIG.Version .. "  |  " .. (IsRun and "드릴링 런" or "로비") .. "  |  지구의 핵까지 드릴링하기",
        Icon = "drill",
        NotifySide = "Right",
        ShowCustomCursor = not UIS.TouchEnabled,
        Center = true,
        AutoShow = true,
        Resizable = true,
        ToggleKeybind = Enum.KeyCode.RightShift,
    })
    Hub.Window = Window

    local Tabs = {
        Combat = Window:AddTab("전투", "swords"),
        Farm = Window:AddTab("파밍", "pickaxe"),
        Visual = Window:AddTab("시각", "eye"),
        Player = Window:AddTab("플레이어", "user"),
        Move = Window:AddTab("이동", "map-pin"),
        Lobby = Window:AddTab("로비", "house"),
        Settings = Window:AddTab("설정", "settings"),
    }

    -- small helpers so every element writes straight into S
    local function toggle(box, key, text, tip, after, risky)
        return box:AddToggle("DH_" .. key, {
            Text = text, Default = S[key], Tooltip = tip, Risky = risky == true,
            Callback = function(v) S[key] = v if after then after(v) end end,
        })
    end
    local function slider(box, key, text, min, max, rounding, suffix, tip)
        return box:AddSlider("DH_" .. key, {
            Text = text, Default = S[key], Min = min, Max = max, Rounding = rounding or 0, Suffix = suffix or "",
            Tooltip = tip,
            Callback = function(v) S[key] = tonumber(v) or S[key] end,
        })
    end
    local function choice(box, key, text, labels, values, tip)
        local default = labels[1]
        for i, v in ipairs(values) do if v == S[key] then default = labels[i] end end
        return box:AddDropdown("DH_" .. key, {
            Text = text, Values = labels, Default = default, Tooltip = tip,
            Callback = function(v)
                local i = table.find(labels, v)
                if i then S[key] = values[i] end
            end,
        })
    end
    local function multiToSet(v)
        local set = {}
        if type(v) == "table" then
            for k, x in pairs(v) do
                if type(k) == "number" and type(x) == "string" then set[x] = true
                elseif type(k) == "string" and x == true then set[k] = true end
            end
        end
        return set
    end
    local function keybind(toggleObj, id, text)
        if toggleObj and toggleObj.AddKeyPicker then
            pcall(function()
                toggleObj:AddKeyPicker("DH_Key_" .. id, { Default = "None", SyncToggleState = true, Mode = "Toggle", Text = text })
            end)
        end
    end

    ------------------------------------------------ tab: combat
    do
        local Silent = Tabs.Combat:AddGroupbox({ Side = "Left", Name = "사일런트 에임", IconName = "crosshair" })
        if not SilentHookOk then
            Silent:AddLabel("CameraController.GetAimRay를 찾지 못해 사일런트 에임을 쓸 수 없습니다. 게임 업데이트로 구조가 바뀌었을 수 있습니다.", true)
        end
        local t = toggle(Silent, "SilentAim", "사일런트 에임",
            "리볼버, 라이플, 샷건은 조준 광선을, RPG와 블랙홀 건은 발사 순간의 카메라 방향을 FOV 안 적에게 돌립니다. 총구에서 적까지 벽이 있으면 게임이 막습니다.")
        keybind(t, "SilentAim", "사일런트 에임")
        slider(Silent, "SilentFov", "FOV (조준점 기준 각도)", 1, 180, 0, "°")
        choice(Silent, "SilentPart", "조준 부위", { "머리", "몸통", "중심(루트)" }, { "Head", "Body", "Root" },
            "연료 거머리는 항상 FuelLeechHitbox를 노립니다.")
        choice(Silent, "SilentPriority", "대상 우선순위", { "조준점에 가까운 순", "거리 순", "낮은 체력 순" }, { "Crosshair", "Distance", "Health" })
        toggle(Silent, "SilentWallCheck", "벽 체크", "카메라에서 보이지 않는 적은 고르지 않습니다.")
        slider(Silent, "SilentMaxDist", "최대 거리", 20, 1000, 0, " 스터드", "게임의 총 광선 최대 길이는 1000입니다 (GunRaycast).")
        slider(Silent, "SilentHitChance", "명중 확률", 1, 100, 0, "%")
        local tb = toggle(Silent, "TriggerBot", "트리거봇 (자동 사격)", "손에 든 총으로 FOV 안 대상에게 자동 사격합니다. 연사 간격은 게임의 FireRate를 그대로 따릅니다.")
        keybind(tb, "TriggerBot", "트리거봇")
        toggle(Silent, "AutoReload", "자동 재장전", "탄창이 비고 예비 탄약이 있으면 재장전합니다.")
        toggle(Silent, "ShowFov", "FOV 원 표시")
        Silent:AddLabel("FOV 색"):AddColorPicker("DH_FovColor", {
            Default = S.FovColor, Title = "FOV / 대상 색",
            Callback = function(v) S.FovColor = v end,
        })
        toggle(Silent, "ShowTargetLine", "대상 선 표시")
        if not HasDrawing then Silent:AddLabel("이 실행기에 Drawing이 없어 FOV 원은 표시되지 않습니다.", true) end

        local Melee = Tabs.Combat:AddGroupbox({ Side = "Right", Name = "근접 킬 아우라", IconName = "sword" })
        local mt = toggle(Melee, "MeleeAura", "근접 킬 아우라",
            "게임의 검 판정식(MeleeSwingBounds)을 그대로 써서 범위 안 적 전부를 스윙 패킷 하나로 칩니다. 아군 동료와 미믹은 제외. 검을 자동으로 듭니다.")
        keybind(mt, "MeleeAura", "근접 킬 아우라")
        toggle(Melee, "MeleeFace", "가장 가까운 적 바라보기",
            "판정 중심이 캐릭터 앞쪽 Range/4 지점이라 적을 바라보면 사거리가 Range의 1.25배까지 늘어납니다 (나무 검 13 → 16.25).")
        slider(Melee, "ReachBonus", "추가 사거리", 0, 5, 1, " 스터드",
            "판정 반경에 더해서 대상을 고릅니다. 측정: 서버는 16.7스터드 스윙은 맞히고 21, 30스터드는 무시했습니다. 무시된 스윙도 쿨다운을 쓰므로 0 권장.")
        choice(Melee, "MeleePriority", "대상 정렬", { "가까운 순", "낮은 체력 순" }, { "Nearest", "Health" })
        Melee:AddDivider()
        local bt = toggle(Melee, "MeleeBlink", "블링크 히트 (사거리 확장)",
            "사거리 밖 적 옆으로 순간이동해 잠깐 머문 뒤 휘두르고 제자리로 돌아옵니다. 60스터드 밖 고블린에게 적중 확인. 운전석에 앉아 있을 때와 오토팜이 이동 중일 때는 쉽니다.", nil, true)
        keybind(bt, "MeleeBlink", "블링크 히트")
        slider(Melee, "BlinkRange", "블링크 최대 거리", 10, 200, 0, " 스터드")
        slider(Melee, "BlinkDelay", "블링크 대기 시간", 0.1, 1, 2, "초",
            "서버가 새 위치를 받을 시간입니다. 측정: 0.13초는 전부 무시, 0.25초는 4번 중 3번 적중. 기본 0.3초.")
        toggle(Melee, "BlinkReturn", "휘두른 뒤 제자리로 복귀")
        Melee:AddDivider()
        toggle(Melee, "RangeProbe", "사거리 측정 기록", "스윙 0.45초 뒤 적 체력이 줄었는지 보고, 맞은 최대 거리와 무시된 최소 거리를 기록합니다.")
        Melee:AddLabel("측정: 아직 스윙 없음", true, "DH_ProbeLabel")
        Melee:AddButton({ Text = "측정값 초기화", Func = function()
            Probe.maxHit, Probe.minMiss, Probe.hits, Probe.misses = nil, nil, 0, 0
        end })

        local Status = Tabs.Combat:AddGroupbox({ Side = "Left", Name = "현재 대상", IconName = "target" })
        Status:AddLabel("대상 없음", true, "DH_TargetLabel")
    end

    ------------------------------------------------ tab: farm
    local OreDrop, CatDrop
    local function currentOreTypes()
        local seen, list = {}, {}
        for _, o in ipairs(CS:GetTagged("Ore")) do
            local k = o:GetAttribute("SessionOreType")
            if type(k) == "string" and not seen[k] then seen[k] = true list[#list + 1] = k end
        end
        table.sort(list)
        return list
    end

    local function currentItemCategories()
        local seen, list = { Fuel = true, Scrap = true, Consumable = true }, { "Fuel", "Scrap", "Consumable" }
        local f = workspace:FindFirstChild("Items")
        if f then
            for _, it in ipairs(f:GetChildren()) do
                local k = it:GetAttribute("Category")
                if type(k) == "string" and not seen[k] then seen[k] = true list[#list + 1] = k end
            end
        end
        table.sort(list)
        return list
    end

    do
        local Info = Tabs.Farm:AddGroupbox({ Side = "Left", Name = "드릴 상태", IconName = "gauge" })
        Info:AddLabel(IsRun and "불러오는 중..." or "로비에서는 런 정보가 없습니다.", true, "DH_InfoLabel")

        local Fuel = Tabs.Farm:AddGroupbox({ Side = "Left", Name = "연료와 운전", IconName = "fuel" })
        toggle(Fuel, "AutoFuel", "자동 연료 보충",
            "연료가 기준 아래면 석탄, 가스통을 용광로에 넣습니다. 태울 게 없으면 연료 아이템 수집과 석탄 채굴을 먼저 합니다 (연료 0이면 고블린 웨이브가 옵니다).")
        slider(Fuel, "FuelThreshold", "연료 보충 기준", 10, 95, 0, "%")
        local driveTip = HookOk and "운전석에 앉아 있으면 스로틀을 항상 최대로 보냅니다." or "이 실행기에서 hookmetamethod를 쓸 수 없어 사용 불가"
        Fuel:AddToggle("DH_AutoDrive", {
            Text = "자동 운전 (풀 스로틀)", Default = S.AutoDrive, Tooltip = driveTip, Disabled = not HookOk,
            Callback = function(v) S.AutoDrive = v and HookOk end,
        })
        toggle(Fuel, "AutoSeat", "운전석 자동 복귀", "자동 운전 중 운전석이 비어 있으면 다시 앉습니다.")
        Fuel:AddButton({ Text = "운전석에 앉기", Func = function()
            task.spawn(function()
                if takeSeat() then notify("운전", "운전석을 잡았습니다.") else notify("운전", "운전석을 잡지 못했습니다. 다른 플레이어가 운전 중일 수 있습니다.") end
            end)
        end })

        local Combat = Tabs.Farm:AddGroupbox({ Side = "Left", Name = "오토팜 전투 (순간이동)", IconName = "skull" })
        toggle(Combat, "KillAura", "적 자동 처치",
            "총이 있으면 사일런트 에임 방식으로 조준 사격하고, 없으면 근접 무기로 붙어서 칩니다. 오토팜 작업 순서: 연료 → 전투 → 수집 → 채굴.")
        choice(Combat, "AuraWeapon", "무기", { "자동 (총 우선)", "총만", "근접만" }, { "Auto", "Gun", "Melee" })
        slider(Combat, "GunRange", "총 교전 거리", 20, 1000, 0, " 스터드")
        toggle(Combat, "GunSightCheck", "벽 뒤 적 무시", "조준선이 막힌 적에게는 탄약을 쓰지 않습니다.")
        toggle(Combat, "AuraHunt", "적 추적", "추적 반경 안의 적에게 순간이동해서 공격합니다.")
        slider(Combat, "HuntRadius", "추적 반경", 20, 600, 0, " 스터드")

        local Mine = Tabs.Farm:AddGroupbox({ Side = "Right", Name = "채굴", IconName = "pickaxe" })
        toggle(Mine, "AutoMine", "자동 채굴", "가장 가까운 광석으로 이동해 곡괭이로 캡니다.")
        OreDrop = Mine:AddDropdown("DH_MineTypes", {
            Text = "광석 종류 (비우면 전부)", Values = currentOreTypes(), Multi = true, AllowNull = true,
            Callback = function(v) S.MineTypes = multiToSet(v) end,
        })
        slider(Mine, "MineRadius", "채굴 탐색 반경", 20, 1500, 0, " 스터드")
        toggle(Mine, "MineAura", "마이너 아우라 (순간이동 없음)",
            "사거리 안 광석 전부를 스윙 패킷 하나로 캡니다. 서버 쿨다운(나무 곡괭이 0.667초)마다 1회.")
        slider(Mine, "MineAuraRange", "마이너 아우라 사거리 (광석 옆면 기준)", 8, 20, 0, " 스터드",
            "곡괭이 Range 14에서 14.3은 맞고 17.2는 무시됨 (측정)")

        local Items = Tabs.Farm:AddGroupbox({ Side = "Right", Name = "아이템", IconName = "package" })
        toggle(Items, "AutoCollect", "자동 수집", "근처 아이템으로 이동해 주워 가방에 넣습니다. 가방이 가득 차면 멈춥니다.")
        CatDrop = Items:AddDropdown("DH_CollectCategories", {
            Text = "수집 카테고리 (비우면 전부)", Values = currentItemCategories(), Multi = true, AllowNull = true,
            Callback = function(v) S.CollectCategories = multiToSet(v) end,
        })
        slider(Items, "CollectRadius", "수집 반경", 20, 1500, 0, " 스터드")
        toggle(Items, "AutoGrab", "오토 그랩 (순간이동 없음)",
            "반경 안 아이템을 계속 줍기 요청합니다. 수집 카테고리 필터를 같이 씁니다. 층의 최종 벽 너머 아이템은 서버가 거부합니다.")
        slider(Items, "GrabRange", "오토 그랩 반경", 3, 40, 0, " 스터드", "3스터드에서 성공 확인. 서버 최대 거리는 미측정")
        Items:AddDivider()
        toggle(Items, "AutoChest", "자동 상자 열기 (순간이동)",
            "반경 안 닫힌 상자로 순간이동해 엽니다. 잠긴 상자는 건너뜁니다. 오토팜 순서: 연료 → 전투 → 상자 → 수집 → 채굴. 나온 아이템은 자동 수집이나 오토 그랩이 줍습니다.")
        slider(Items, "ChestRadius", "상자 탐색 반경", 20, 3000, 0, " 스터드")
        toggle(Items, "ChestAura", "상자 아우라 (순간이동 없음)", "12스터드 안에 들어온 상자를 바로 엽니다.")
        Items:AddButton({ Text = "목록 새로고침", Func = function()
            pcall(function() OreDrop:SetValues(currentOreTypes()) end)
            pcall(function() CatDrop:SetValues(currentItemCategories()) end)
        end })
    end

    ------------------------------------------------ tab: visual
    do
        local Enemy = Tabs.Visual:AddGroupbox({ Side = "Left", Name = "적 ESP", IconName = "scan-eye" })
        if not HasDrawing then Enemy:AddLabel("이 실행기에 Drawing이 없어 적 ESP를 그릴 수 없습니다.", true) end
        toggle(Enemy, "EnemyEsp", "적 ESP")
        toggle(Enemy, "EnemyBox", "박스")
        toggle(Enemy, "EnemyName", "이름, 체력, 거리")
        toggle(Enemy, "EnemyHealth", "체력 바")
        toggle(Enemy, "EnemyTracer", "트레이서")
        slider(Enemy, "EnemyEspDistance", "적 ESP 거리", 50, 3000, 0, " 스터드")
        Enemy:AddLabel("적 색 (사일런트 대상은 FOV 색)"):AddColorPicker("DH_EnemyColor", {
            Default = S.EnemyColor, Title = "적 ESP 색",
            Callback = function(v) S.EnemyColor = v end,
        })

        local World = Tabs.Visual:AddGroupbox({ Side = "Right", Name = "월드 ESP", IconName = "gem" })
        toggle(World, "EspOres", "광석 ESP")
        toggle(World, "EspItems", "아이템 ESP", "희귀도 색상과 판매 가치 표시")
        toggle(World, "EspChests", "상자 ESP", "아직 안 연 상자와 보급 상자, 잠김 여부 표시")
        toggle(World, "EspPlayers", "플레이어 ESP")
        slider(World, "EspDistance", "월드 ESP 거리", 100, 5000, 0, " 스터드")

        local Light = Tabs.Visual:AddGroupbox({ Side = "Right", Name = "조명", IconName = "sun" })
        toggle(Light, "Fullbright", "풀브라이트", "어두운 지하를 밝게 하고 안개를 제거합니다.", setFullbright)
    end

    ------------------------------------------------ tab: player
    do
        local Move = Tabs.Player:AddGroupbox({ Side = "Left", Name = "이동", IconName = "footprints" })
        toggle(Move, "SpeedOn", "이동 속도", nil, function(v)
            if not v then local _, h = getChar() if h and Defaults.captured then h.WalkSpeed = Defaults.WalkSpeed end end
        end)
        slider(Move, "WalkSpeed", "속도 값 (기본 22)", 16, 200, 0)
        toggle(Move, "JumpOn", "점프력", nil, function(v)
            if not v then local _, h = getChar() if h and Defaults.captured then h.JumpPower = Defaults.JumpPower h.UseJumpPower = Defaults.UseJumpPower end end
        end)
        slider(Move, "JumpPower", "점프력 값 (기본 60)", 30, 300, 0)
        toggle(Move, "InfJump", "무한 점프")

        local Fly = Tabs.Player:AddGroupbox({ Side = "Right", Name = "비행과 노클립", IconName = "plane" })
        local ft = toggle(Fly, "Fly", "비행", "조이스틱으로 카메라 방향 이동, 점프 버튼으로 상승 (PC: Space / LeftCtrl)", function(v) if not v then stopFly() end end)
        keybind(ft, "Fly", "비행")
        slider(Fly, "FlySpeed", "비행 속도", 10, 300, 0)
        local nt = toggle(Fly, "Noclip", "노클립", nil, function(v) if not v then restoreNoclip() end end)
        keybind(nt, "Noclip", "노클립")

        local Misc = Tabs.Player:AddGroupbox({ Side = "Left", Name = "기타", IconName = "shield" })
        toggle(Misc, "AntiAFK", "잠수 방지", "로블록스 20분 킥과 로비의 18분 잠수 이동을 막습니다.")
    end

    ------------------------------------------------ tab: teleport
    do
        local Places = Tabs.Move:AddGroupbox({ Side = "Left", Name = "장소", IconName = "map" })
        Places:AddButton({ Text = "드릴로 이동", Func = function()
            local d = getDrill()
            local p = d and posOf(d)
            if p then teleport(CFrame.new(p + Vector3.new(0, 8, 0))) else notify("이동", "드릴이 없습니다.") end
        end })
        Places:AddButton({ Text = "가장 가까운 교역소", Func = function()
            local p = nearestNamed("^TradingPost")
            if p then teleport(CFrame.new(p + Vector3.new(0, 6, 0))) else notify("이동", "교역소를 찾지 못했습니다.") end
        end })
        Places:AddButton({ Text = "가장 가까운 캠프", Func = function()
            local p = nearestNamed("Camp")
            if p then teleport(CFrame.new(p + Vector3.new(0, 6, 0))) else notify("이동", "캠프를 찾지 못했습니다.") end
        end })
        Places:AddButton({ Text = "가장 가까운 적에게", Func = function()
            local _, _, r = getChar()
            local e = r and nearestEnemyTo(r.Position, 5000)
            if e then
                local p = enemyLivePos(e)
                teleport(flatLook(standPoint(p, r.Position, 8, p.Y), p))
            else
                notify("이동", "적이 없습니다.")
            end
        end })
        Places:AddButton({ Text = "로비로 돌아가기", DoubleClick = true, Tooltip = "두 번 누르세요. 런이 끝납니다.", Func = function()
            AllowLobbyTeleport = true
            local ok, err = invoke("TeleportManagerService", "TeleportToLobby")
            AllowLobbyTeleport = false
            if not ok then notify("이동", tostring(err)) end
        end })

        local People = Tabs.Move:AddGroupbox({ Side = "Right", Name = "플레이어", IconName = "users" })
        People:AddDropdown("DH_TpPlayer", { Text = "플레이어 선택", SpecialType = "Player", ExcludeLocalPlayer = true })
        People:AddButton({ Text = "선택한 플레이어에게 이동", Func = function()
            local v = Options.DH_TpPlayer and Options.DH_TpPlayer.Value
            local pl = typeof(v) == "Instance" and v or (type(v) == "string" and Players:FindFirstChild(v))
            local p = pl and pl.Character and posOf(pl.Character:FindFirstChild("HumanoidRootPart") or pl.Character)
            if p then teleport(CFrame.new(p + Vector3.new(0, 4, 0))) else notify("이동", "대상을 찾지 못했습니다.") end
        end })
    end

    ------------------------------------------------ tab: lobby
    do
        local Run = Tabs.Lobby:AddGroupbox({ Side = "Left", Name = "런 시작", IconName = "rocket" })
        Run:AddLabel(IsLobby and "로비입니다. 런 시작과 보상 수령을 쓸 수 있습니다." or "런 안입니다. 퀘스트와 이벤트 보상은 여기서도 수령됩니다.", true)
        slider(Run, "PartySize", "파티 인원", 1, 8, 0)
        toggle(Run, "Ranked", "랭크 모드")
        toggle(Run, "FriendsOnly", "친구만")
        Run:AddButton({ Text = "런 바로 시작", Func = function()
            task.spawn(function()
                local _, msg = startSoloRun()
                notify("런 시작", msg)
            end)
        end })

        local Rewards = Tabs.Lobby:AddGroupbox({ Side = "Right", Name = "보상", IconName = "gift" })
        toggle(Rewards, "AutoQuests", "일일 퀘스트 자동 수령", "60초마다 쉬움, 보통, 어려움 보상을 요청합니다.")
        toggle(Rewards, "AutoThanksgiving", "추수감사절 보상 자동 수령", "칠면조 다리 단계 보상과 접시 보상을 수령합니다.")
        toggle(Rewards, "AutoOpenOwned", "보유 상자 자동 열기", "60초마다 무기고 상자(일반, 골드, 다이아, 보이드)를 전부 엽니다.")
        Rewards:AddButton({ Text = "지금 전부 수령", Func = function()
            task.spawn(function()
                local q = claimQuests()
                local t = claimThanksgiving()
                local okR, r = invoke("RankedService", "ClaimRankRewards")
                local vip = false
                if LP:GetAttribute("VIPCoresClaimable") == true then vip = (invoke("MonetizationService", "ClaimVIPCores")) end
                notify("보상", string.format("퀘스트 %d, 이벤트 %d, 랭크 %s, VIP %s", q, t, okR and tostring(r) or "실패", vip and "수령" or "없음"), 6)
            end)
        end })
        Rewards:AddButton({ Text = "그룹 보상 수령", Func = function()
            task.spawn(function()
                if LP:GetAttribute("GroupRewardClaimed") then notify("그룹", "이미 수령했습니다.") return end
                local okG, inGroup = pcall(function() return LP:IsInGroupAsync(CONFIG.GroupId) end)
                if not (okG and inGroup) then notify("그룹", "그룹에 가입되어 있지 않습니다.") return end
                local ok, r = invoke("CurrencyService", "ClaimGroupReward", LP)
                notify("그룹", ok and ("결과: " .. tostring(r)) or tostring(r))
            end)
        end })
        Rewards:AddButton({ Text = "보유 상자 전부 열기", Func = function()
            task.spawn(function()
                local n = openAllChests()
                notify("상자", n .. "개 열었습니다.")
            end)
        end })
        Rewards:AddInput("DH_Code", {
            Text = "코드 입력", Placeholder = "코드를 입력하고 엔터", Finished = true, ClearTextOnFocus = true,
            Callback = function(text)
                if type(text) ~= "string" or text == "" then return end
                task.spawn(function()
                    local ok, a, b = invoke("CodesService", "Redeem", text)
                    notify("코드", ok and (tostring(a) .. " " .. tostring(b or "")) or tostring(a), 6)
                end)
            end,
        })
    end

    ------------------------------------------------ tab: settings
    do
        local Menu = Tabs.Settings:AddGroupbox({ Side = "Left", Name = "메뉴", IconName = "wrench" })
        Menu:AddToggle("DH_KeybindMenu", {
            Text = "키바인드 목록 보기", Default = false,
            Callback = function(v) if Library.KeybindFrame then Library.KeybindFrame.Visible = v end end,
        })
        Menu:AddDropdown("DH_DPI", {
            Text = "UI 크기", Values = { "75%", "90%", "100%", "110%", "125%" }, Default = "100%",
            Callback = function(v) local n = tonumber((v:gsub("%%", ""))) if n then pcall(Library.SetDPIScale, Library, n) end end,
        })
        Menu:AddLabel("메뉴 열기 키 (PC)"):AddKeyPicker("DH_MenuKeybind", { Default = "RightShift", NoUI = true, Text = "메뉴" })
        Library.ToggleKeybind = Options.DH_MenuKeybind
        toggle(Menu, "RequeueOnTeleport", "텔레포트 후 자동 재실행",
            "실행기 workspace 폴더에 " .. CONFIG.HubFile .. " 파일로 저장해 두어야 동작합니다.")
        Menu:AddButton({ Text = "허브 종료", DoubleClick = true, Tooltip = "두 번 누르면 모든 기능을 끄고 원래 상태로 되돌립니다.", Func = function() Hub.Unload() end })

        local About = Tabs.Settings:AddGroupbox({ Side = "Left", Name = "상태", IconName = "info" })
        About:AddLabel(string.format("사일런트 훅: %s\nRPG/블랙홀: 장착할 때 패치\n자동 운전 훅: %s\nDrawing: %s\n검 판정 모듈: %s",
            SilentHookOk and "정상" or "없음",
            HookOk and "정상" or "없음",
            HasDrawing and "있음" or "없음",
            SwingBoundsMod and "MeleeSwingBounds" or "대체 계산"), true)
    end

    Library:OnUnload(function()
        if Hub.Running then Hub.Unload() end
    end)

    if ThemeManager and SaveManager then
        ThemeManager:SetLibrary(Library)
        SaveManager:SetLibrary(Library)
        SaveManager:IgnoreThemeSettings()
        SaveManager:SetIgnoreIndexes({ "DH_MenuKeybind", "DH_TpPlayer", "DH_Code", "DH_KeybindMenu" })
        ThemeManager:SetFolder(CONFIG.ConfigFolder)
        SaveManager:SetFolder(CONFIG.ConfigFolder .. "/earth")
        pcall(function() SaveManager:BuildConfigSection(Tabs.Settings) end)
        pcall(function() ThemeManager:ApplyToTab(Tabs.Settings) end)
        pcall(function() SaveManager:LoadAutoloadConfig() end)
    end

    track(LP.OnTeleport:Connect(function(state)
        if state ~= Enum.TeleportState.Started then return end
        if S.RequeueOnTeleport and queue_on_teleport and isfile and isfile(CONFIG.HubFile) then
            queue_on_teleport('loadstring(readfile("' .. CONFIG.HubFile .. '"))()')
        end
    end))

    ---------------------------------------------------------------- info loop
    local function setLabel(id, text)
        local l = Library.Labels and Library.Labels[id]
        if l and l.SetText then pcall(l.SetText, l, text) end
    end

    task.spawn(function()
        while Hub.Running do
            if IsRun then
                local f, m = drillFuel()
                local d = getDrill()
                setLabel("DH_InfoLabel", table.concat({
                    string.format("연료: %s / %s", fmt(f), fmt(m)),
                    "깊이: " .. tostring(drillDepthText() or "?"),
                    string.format("속도: %s   드릴 중: %s", fmt(d and d:GetAttribute("Speed")), (d and d:GetAttribute("IsDrilling")) and "예" or "아니오"),
                    "운전자: " .. (isDriver() and "나" or (d and d:GetAttribute("DriverUserId") and "다른 플레이어" or "없음")),
                    string.format("적: %d   광석: %d   가방: %s/%s", #enemyList(), #CS:GetTagged("Ore"),
                        fmt(LP:GetAttribute("CarryUsage")), fmt(LP:GetAttribute("CarryCapacity"))),
                }, "\n"))
            end
            local sword = bestTool(isMelee)
            local base = sword and toolRange(sword) or CONFIG.DefaultSwordRange
            setLabel("DH_ProbeLabel", string.format(
                "검 Range %s, 정면 판정 %.1f 스터드 (+추가 %.1f)\n맞음 %d회, 최대 거리 %s\n무시 %d회, 최소 거리 %s",
                fmt(base), base * 1.25, S.ReachBonus,
                Probe.hits, Probe.maxHit and string.format("%.1f", Probe.maxHit) or "-",
                Probe.misses, Probe.minMiss and string.format("%.1f", Probe.minMiss) or "-"))
            local e = SA.Target
            if e and e.model.Parent then
                local hp, mhp = enemyHealth(e)
                local _, _, r = getChar()
                local dist = r and (enemyLivePos(e) - r.Position).Magnitude or 0
                setLabel("DH_TargetLabel", string.format("%s\n체력 %s / %s   거리 %d   각도 %.1f°",
                    tostring(e.model:GetAttribute("RealName") or e.model.Name), fmt(hp), fmt(mhp), math.floor(dist), SA.Angle or 0))
            else
                setLabel("DH_TargetLabel", (S.SilentAim or S.TriggerBot) and "FOV 안에 대상 없음" or "사일런트 에임 꺼짐")
            end
            task.wait(0.5)
        end
    end)
    return true
end

if not buildUI() then return end

notify("Drill Hub v" .. CONFIG.Version, (IsRun and "런" or "로비") .. "에서 로드됨. 모바일은 화면 버튼, PC는 RightShift로 여닫습니다.", 5)
