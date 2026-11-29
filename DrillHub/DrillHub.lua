--[[
    Drill Hub  |  지구의 핵까지 드릴링하기 (GameId 9796898051)
    UI: WindUI 1.6.x (Footagesus/WindUI releases/latest)

    Measured on 2026-11-29:
      Lobby place 101906032112547 (placeVersion 152)
      Run place   74507545904779  (placeVersion 190)
      Knit 1.4.6 services at ReplicatedStorage.Packages._Index["sleitnick_knit@1.4.6"].knit.Services

    Tool swing protocol (measured from client Pickaxe/Sword/CustomTool/ToolController, run place v190):
      ToolService.RE.Update:FireServer({ "BeginSwing", ActiveTool.Tool, guid })
      pickaxe: ToolService.RE.Update:FireServer({ "Swing", { ore/npc, ... }, guid })
      sword:   ToolService.RE.Update:FireServer({ "Swing", { npc, ... }, { false, ... }, guid })
      Server checks (measured with Wooden Pickaxe, Range 14, AttackSpeed 1.5):
        - one hit per GetPickaxeInterval (0.667 s); extra packets are ignored
        - ore hit at 14.3 studs from the ore's horizontal surface, ignored at 17.2 and at 513
        - several ores in one packet are allowed by the client code; server side not measured
      Sword packet shape is from the decompiled client, not yet replayed in-game.
    CarryInventoryService.RF.Pickup: server range-checks; works from 3 studs above the item (measured),
      returns false for items past the layer's FinalWall. Exact max range not measured.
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
    GameId = 9796898051,
    LobbyPlaceId = 101906032112547,
    RunPlaceId = 74507545904779,
    KnitServicesPath = { "Packages", "_Index", "sleitnick_knit@1.4.6", "knit", "Services" },
    GroupId = 14469199,          -- UIController group reward check
    FuelStandOffset = 5,         -- studs from FuelTouchPart; drop at 5 refuelled (measured)
    MineStandOffset = 6,         -- studs from the ore's side (remote hits landed up to ~14 from the side)
    SeatTouchTimeout = 4,
    SwingSlack = 0.03,           -- added to the measured swing interval so the server cooldown has passed
    MaxEnemyHealth = 1e7,        -- Mimic_Chest reports ~1e11 HP; anything above this is not a fight target
    HubFile = "DrillHub.lua",
    WindUIUrl = "https://github.com/Footagesus/WindUI/releases/latest/download/main.lua",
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
    KillAura = false, AuraRange = 12, AuraHunt = false, HuntRadius = 120,
    AuraWeapon = "Auto", GunRange = 150, GunSightCheck = true,
    AutoDrive = false, AutoSeat = true,
    MineAura = false, MineAuraRange = 14,
    MeleeAura = false, MeleeAuraRange = 13,
    AutoGrab = false, GrabRange = 10,
    -- lobby
    PartySize = 1, Ranked = false, FriendsOnly = true,
    AutoQuests = false, AutoThanksgiving = false,
    -- player
    SpeedOn = false, WalkSpeed = 40,
    JumpOn = false, JumpPower = 80,
    InfJump = false, Noclip = false,
    Fly = false, FlySpeed = 60,
    AntiAFK = true,
    -- visual
    EspOres = false, EspItems = false, EspEnemies = false, EspPlayers = false, EspChests = false,
    EspDistance = 600, Fullbright = false,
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
    local _, h = getChar()
    if h and (h.Sit or h.SeatPart) then leaveSeat() end
    return rawTeleport(cf)
end

local function notify(title, content, dur)
    if Hub.UI and Hub.UI.Notify then
        pcall(Hub.UI.Notify, Hub.UI, { Title = title, Content = content, Duration = dur or 4, Icon = "info" })
    else
        print("[DrillHub] " .. title .. ": " .. tostring(content))
    end
end

local function fmt(n)
    if not finite(n) then return "?" end
    return string.format("%.0f", n)
end

---------------------------------------------------------------- tools
local function findTool(pred)
    for _, container in ipairs({ LP.Character, LP:FindFirstChildOfClass("Backpack") }) do
        if container then
            for _, t in ipairs(container:GetChildren()) do
                if t:IsA("Tool") and pred(t) then return t end
            end
        end
    end
    return nil
end

local function isPickaxe(t) return t:GetAttribute("Class") == "Pickaxe" end
local function isSword(t) return t:GetAttribute("Class") == "Sword" end
local function isFuelItem(t) return t:GetAttribute("Category") == "Fuel" and type(t:GetAttribute("Fuel")) == "number" end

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

local function swing()
    local at = activeTool()
    if at and type(at.Swing) == "function" then
        local ok = pcall(at.Swing, at)
        return ok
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

-- the Swing call the client would make: remote when available, animated swing otherwise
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
                if t:IsA("Tool") and isFuelItem(t) then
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
    -- re-align: the drill keeps moving while we equip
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

---------------------------------------------------------------- farm: kill aura
local function enemyList()
    local folder = workspace:FindFirstChild("Npc")
    local out = {}
    if not folder then return out end
    for _, m in ipairs(folder:GetChildren()) do
        -- measured in run: VoidCompanion has NpcFaction "FriendlyCompanion", Mimic_Chest has ~1e11 HP
        if m:IsA("Model") and m:GetAttribute("NpcFaction") ~= "FriendlyCompanion" then
            local h = m:FindFirstChildOfClass("Humanoid")
            local leech = (m:GetAttribute("FuelLeechHealth") or 0) > 0
            local sane = not h or (finite(h.MaxHealth) and h.MaxHealth <= CONFIG.MaxEnemyHealth)
            if sane and ((h and h.Health > 0) or leech) then
                local p = posOf(m:FindFirstChild("HumanoidRootPart") or m)
                if p then out[#out + 1] = { model = m, pos = p, hum = h, leech = leech } end
            end
        end
    end
    return out
end

-- Sword.HitAtSlashStart only counts a fuel leech while FuelLeechVulnerable == true
local function meleeHittable(e)
    if e.leech and not (e.hum and e.hum.Health > 0) then
        return e.model:GetAttribute("FuelLeechVulnerable") == true
    end
    return true
end

local function meleeTargetsAround(pos, range)
    local list = {}
    for _, e in ipairs(enemyList()) do
        local d = (e.pos - pos).Magnitude
        if d <= range and meleeHittable(e) then
            e.dist = d
            list[#list + 1] = e
        end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    local models = {}
    for i, e in ipairs(list) do models[i] = e.model end
    return models, list[1]
end

local function nearestEnemy(radius)
    local _, _, r = getChar()
    if not r then return nil end
    local best, bestD
    for _, e in ipairs(enemyList()) do
        local d = (e.pos - r.Position).Magnitude
        if d <= radius and (not bestD or d < bestD) then best, bestD = e, d end
    end
    return best, bestD
end

-- Guns (measured in client modules): Revolver, Rifle, Shotgun aim with CameraController:GetAimRay();
-- RPG and BlackholeGun aim with workspace.CurrentCamera.CFrame.LookVector. All fire through ActiveTool:Shoot().
local GunReserveAttr = {
    Revolver = "Pistol_Ammo", Rifle = "Rifle_Ammo", Shotgun = "Shotgun_Ammo",
    RPG = "Launcher_Ammo", BlackholeGun = "Launcher_Ammo", BlackHoleGun = "Launcher_Ammo",
}
local function isGun(t) return GunReserveAttr[t:GetAttribute("Class")] ~= nil end
local function isMelee(t) return t:GetAttribute("Category") == "Melee" or isSword(t) end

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

local function enemyAimPart(model)
    return model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
end

local function enemyAlive(e)
    if not e.model.Parent then return false end
    if e.hum and e.hum.Health > 0 then return true end
    return (e.model:GetAttribute("FuelLeechHealth") or 0) > 0
end

local function aimOrigin()
    local cam = workspace.CurrentCamera
    local _, _, r = getChar()
    if not (cam and r) then return nil end
    local o = cam.CFrame.Position
    if (o - r.Position).Magnitude > 40 then o = r.Position + Vector3.new(0, 1.5, 0) end
    return o
end

local function hasLineOfSight(origin, target, model)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { LP.Character, workspace.CurrentCamera }
    params.IgnoreWater = true
    local hit = workspace:Raycast(origin, target - origin, params)
    return hit == nil or hit.Instance:IsDescendantOf(model)
end

local function shootAt(targetPos)
    local at = activeTool()
    if not (at and type(at.Shoot) == "function") then return false end
    local cam = workspace.CurrentCamera
    local origin = aimOrigin()
    if not (cam and origin) then return false end
    local dir = targetPos - origin
    if dir.Magnitude < 0.5 then return false end
    local cc = getController("CameraController")
    local hadField = cc ~= nil and rawget(cc, "GetAimRay")
    local aimRay = Ray.new(origin, dir.Unit)
    if hadField then cc.GetAimRay = function() return aimRay end end
    local oldCF = cam.CFrame
    cam.CFrame = CFrame.lookAt(origin, targetPos)
    local ok = pcall(at.Shoot, at)
    if hadField then cc.GetAimRay = hadField end
    cam.CFrame = oldCF
    return ok
end

local function pickTarget(radius, needSight)
    local _, _, r = getChar()
    if not r then return nil end
    local origin = needSight and aimOrigin()
    local best, bestD
    for _, e in ipairs(enemyList()) do
        local d = (e.pos - r.Position).Magnitude
        if d <= radius and (not bestD or d < bestD) and (needSight or meleeHittable(e)) then
            local ok = true
            if needSight and S.GunSightCheck then
                local part = enemyAimPart(e.model)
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
        local part = enemyAimPart(e.model)
        local _, _, r = getChar()
        if not (part and r) then break end
        if (part.Position - r.Position).Magnitude > S.GunRange then break end
        if S.GunSightCheck and not hasLineOfSight(aimOrigin() or r.Position, part.Position, e.model) then break end
        r.CFrame = flatLook(r.Position, part.Position)
        shootAt(part.Position)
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

local function doMelee(weapon, e, dist)
    local _, _, r = getChar()
    if not r then return false end
    if dist > S.AuraRange then
        local stand = standPoint(e.pos, r.Position, math.max(3, S.AuraRange * 0.5), e.pos.Y)
        teleport(flatLook(stand, e.pos))
    else
        r.CFrame = flatLook(r.Position, e.pos)
    end
    if not equip(weapon) then KillRetryAt = os.clock() + 3 return true end
    local t0 = os.clock()
    while Hub.Running and S.KillAura and os.clock() - t0 < 3 do
        if needFuel() or not enemyAlive(e) then break end
        local p = posOf(e.model:FindFirstChild("HumanoidRootPart") or e.model)
        local _, _, rr = getChar()
        if not (p and rr) then break end
        if (p - rr.Position).Magnitude > S.AuraRange then
            if not S.AuraHunt then break end
            teleport(flatLook(standPoint(p, rr.Position, math.max(3, S.AuraRange * 0.5), p.Y), p))
        else
            rr.CFrame = flatLook(rr.Position, p)
        end
        local _, _, r2 = getChar()
        if r2 then
            local models = meleeTargetsAround(r2.Position, S.AuraRange)
            if #models == 0 then models = { e.model } end
            hit(weapon, models, true)
        end
        task.wait(0.05)
    end
    return true
end

local function usableGun() return bestTool(function(t) return isGun(t) and gunUsable(t) end) end

-- same target rules as doKill, without acting; lets long tasks yield to combat
local function killWanted()
    if not (S.KillAura and IsRun) or os.clock() < KillRetryAt then return false end
    if S.AuraWeapon ~= "Melee" and usableGun() and pickTarget(S.GunRange, true) then return true end
    if S.AuraWeapon ~= "Gun" and bestTool(isMelee) and pickTarget(S.AuraRange, false) then return true end
    return false
end

local function doKill()
    if not (S.KillAura and IsRun) or os.clock() < KillRetryAt then return false end
    local mode = S.AuraWeapon
    if mode ~= "Melee" then
        local gun = usableGun()
        if gun then
            local e, dist = pickTarget(S.GunRange, true)
            if not e and S.AuraHunt then
                local far, farD = pickTarget(S.HuntRadius, false)
                if far then
                    local _, _, r = getChar()
                    if r then
                        local keep = math.min(S.GunRange * 0.5, 30)
                        teleport(flatLook(standPoint(far.pos, r.Position, keep, far.pos.Y + 2), far.pos))
                        task.wait(0.1)
                        e, dist = far, math.min(farD, keep)
                    end
                end
            end
            if e then return doGun(gun, e, dist) end
        end
        if mode == "Gun" then return false end
    end
    local weapon = bestTool(isMelee)
    if not weapon then return false end
    local e, dist = pickTarget(S.AuraHunt and S.HuntRadius or S.AuraRange, false)
    if not e then return false end
    return doMelee(weapon, e, dist)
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

-- measured: remote hits landed from 10 studs off the ore centre and from 6..7 studs off its side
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

---------------------------------------------------------------- auras (no teleport)
-- hits whatever is already in reach; swaps tools only while the farm worker is idle
local AuraEquipRetryAt = 0

local function auraEquip(tool)
    if isEquipped(tool) then return true end
    if Hub.Busy or os.clock() < AuraEquipRetryAt then return false end
    if equip(tool) then return true end
    AuraEquipRetryAt = os.clock() + 3
    return false
end

local function auraTick()
    local _, h, r = getChar()
    if not r then return end
    if S.MeleeAura then
        local weapon = bestTool(isMelee)
        if weapon then
            local models, nearest = meleeTargetsAround(r.Position, S.MeleeAuraRange)
            if #models > 0 then
                if auraEquip(weapon) then
                    -- Sword swing bounds sit in front of the character (MeleeSwingBounds.GetSwingCFrame)
                    if not (h.Sit or h.SeatPart) then r.CFrame = flatLook(r.Position, nearest.pos) end
                    remoteSwing(weapon, models, true)
                end
                return
            end
        end
    end
    if S.MineAura then
        local pick = bestTool(isPickaxe)
        if pick then
            local ores = oreTargetsAround(r.Position, S.MineAuraRange)
            if #ores > 0 and auraEquip(pick) then remoteSwing(pick, ores, false) end
        end
    end
end

task.spawn(function()
    while Hub.Running do
        if IsRun and (S.MeleeAura or S.MineAura) and getChar() then
            local ok, err = pcall(auraTick)
            if not ok then warn("[DrillHub] aura: " .. tostring(err)) end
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
    if not Hub.Running then return end
    local c, h = getChar()
    if not c then return end
    if S.Noclip then
        for _, p in ipairs(c:GetDescendants()) do
            if p:IsA("BasePart") and p.CanCollide then
                if NoclipParts[p] == nil then NoclipParts[p] = true end
                p.CanCollide = false
            end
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

---------------------------------------------------------------- visual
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

track(RunService.RenderStepped:Connect(function()
    if Hub.Running and S.Fullbright and LightingSaved then
        if Lighting.ClockTime ~= 14 then Lighting.ClockTime = 14 end
        if Lighting.FogEnd < 1e5 then Lighting.FogEnd = 1e5 end
    end
end))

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
EspRoot.Parent = CoreGui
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
            list[#list + 1] = { key = key, adornee = adornee, text = text .. string.format("  [%dm]", d), color = color, hl = highlight }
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
    if S.EspEnemies then
        for _, e in ipairs(enemyList()) do
            local hp = e.hum and (fmt(e.hum.Health) .. "/" .. fmt(e.hum.MaxHealth)) or "?"
            add(e.model, e.model, e.pos, (e.model:GetAttribute("RealName") or e.model.Name) .. "  " .. hp, Color3.fromRGB(255, 70, 70), true)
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
        local anyOn = S.EspOres or S.EspItems or S.EspEnemies or S.EspPlayers or S.EspChests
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
    if Hub.Window then pcall(function() Hub.Window:Destroy() end) end
    if env.DrillHub == Hub then env.DrillHub = nil end
end

---------------------------------------------------------------- UI
local okUI, WindUI = pcall(function() return loadstring(game:HttpGet(CONFIG.WindUIUrl))() end)
if not okUI or type(WindUI) ~= "table" then
    warn("[DrillHub] WindUI 로드 실패: " .. tostring(WindUI))
    Hub.Unload()
    return
end
Hub.UI = WindUI

local Window = WindUI:CreateWindow({
    Title = "Drill Hub",
    Icon = "drill",
    Author = IsRun and "드릴링 런" or "로비",
    Folder = "DrillHub",
    Size = UDim2.fromOffset(600, 470),
    Transparent = true,
    Theme = "Dark",
    SideBarWidth = 190,
})
Hub.Window = Window

pcall(function()
    Window:EditOpenButton({
        Title = "Drill Hub",
        Icon = "drill",
        CornerRadius = UDim.new(0, 14),
        StrokeThickness = 2,
        Color = ColorSequence.new(Color3.fromHex("FF7A18"), Color3.fromHex("AF002D")),
        Draggable = true,
    })
end)
pcall(function() Window:SetToggleKey(Enum.KeyCode.RightShift) end)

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

------------------------------------------------ tab: farm (run)
local FarmTab = Window:Tab({ Title = "자동 파밍", Icon = "pickaxe" })

local InfoPara = FarmTab:Paragraph({ Title = "드릴 상태", Desc = IsRun and "불러오는 중..." or "로비에서는 런 정보가 없습니다." })

FarmTab:Section({ Title = "연료와 운전" })
FarmTab:Toggle({
    Title = "자동 연료 보충",
    Desc = "연료가 기준 아래면 석탄, 가스통을 용광로에 넣습니다. 태울 게 없으면 연료 아이템 수집과 석탄 채굴을 다른 작업보다 먼저 합니다 (연료 0이면 고블린 웨이브가 옵니다).",
    Value = S.AutoFuel,
    Callback = function(v) S.AutoFuel = v end,
})
FarmTab:Slider({
    Title = "연료 보충 기준 (%)",
    Step = 5,
    Value = { Min = 10, Max = 95, Default = S.FuelThreshold },
    Callback = function(v) S.FuelThreshold = tonumber(v) or S.FuelThreshold end,
})
FarmTab:Toggle({
    Title = "자동 운전 (풀 스로틀)",
    Desc = HookOk and "운전석에 앉아 있으면 스로틀을 항상 최대로 보냅니다." or "이 실행기에서 hookmetamethod를 쓸 수 없어 사용 불가",
    Value = S.AutoDrive,
    Callback = function(v) S.AutoDrive = v and HookOk end,
})
FarmTab:Toggle({
    Title = "운전석 자동 복귀",
    Desc = "자동 운전 중 운전석이 비어 있으면 다시 앉습니다. 다른 작업 후에도 복귀합니다.",
    Value = S.AutoSeat,
    Callback = function(v) S.AutoSeat = v end,
})
FarmTab:Button({
    Title = "운전석에 앉기",
    Callback = function()
        task.spawn(function()
            if takeSeat() then notify("운전", "운전석을 잡았습니다.") else notify("운전", "운전석을 잡지 못했습니다. 다른 플레이어가 운전 중일 수 있습니다.") end
        end)
    end,
})

FarmTab:Section({ Title = "채굴" })
FarmTab:Toggle({
    Title = "자동 채굴",
    Desc = "가장 가까운 광석으로 이동해 곡괭이로 캡니다.",
    Value = S.AutoMine,
    Callback = function(v) S.AutoMine = v end,
})
local OreDrop = FarmTab:Dropdown({
    Title = "광석 종류 (비우면 전부)",
    Values = currentOreTypes(),
    Value = {},
    Multi = true,
    AllowNone = true,
    Callback = function(v) S.MineTypes = multiToSet(v) end,
})
FarmTab:Slider({
    Title = "채굴 탐색 반경",
    Step = 10,
    Value = { Min = 20, Max = 1500, Default = S.MineRadius },
    Callback = function(v) S.MineRadius = tonumber(v) or S.MineRadius end,
})

FarmTab:Section({ Title = "아이템 수집" })
FarmTab:Toggle({
    Title = "자동 수집",
    Desc = "근처 아이템으로 이동해 주워 가방에 넣습니다. 가방이 가득 차면 멈춥니다.",
    Value = S.AutoCollect,
    Callback = function(v) S.AutoCollect = v end,
})
local CatDrop = FarmTab:Dropdown({
    Title = "수집 카테고리 (비우면 전부)",
    Values = currentItemCategories(),
    Value = {},
    Multi = true,
    AllowNone = true,
    Callback = function(v) S.CollectCategories = multiToSet(v) end,
})
FarmTab:Slider({
    Title = "수집 반경",
    Step = 10,
    Value = { Min = 20, Max = 1500, Default = S.CollectRadius },
    Callback = function(v) S.CollectRadius = tonumber(v) or S.CollectRadius end,
})
FarmTab:Button({
    Title = "목록 새로고침",
    Desc = "현재 맵의 광석 종류와 아이템 카테고리를 다시 읽습니다.",
    Callback = function()
        pcall(function() OreDrop:Refresh(currentOreTypes()) end)
        pcall(function() CatDrop:Refresh(currentItemCategories()) end)
    end,
})

FarmTab:Section({ Title = "전투" })
FarmTab:Toggle({
    Title = "킬 아우라",
    Desc = "총(리볼버, 라이플, 샷건, RPG, 블랙홀 건)은 적에게 자동 조준 사격, 근접 무기는 사거리 안에서 휘두릅니다.",
    Value = S.KillAura,
    Callback = function(v) S.KillAura = v end,
})
local WeaponModes = { ["자동 (총 우선)"] = "Auto", ["총만"] = "Gun", ["근접만"] = "Melee" }
FarmTab:Dropdown({
    Title = "무기",
    Values = { "자동 (총 우선)", "총만", "근접만" },
    Value = "자동 (총 우선)",
    Callback = function(v) S.AuraWeapon = WeaponModes[v] or "Auto" end,
})
FarmTab:Slider({
    Title = "총 사거리",
    Step = 10,
    Value = { Min = 20, Max = 500, Default = S.GunRange },
    Callback = function(v) S.GunRange = tonumber(v) or S.GunRange end,
})
FarmTab:Toggle({
    Title = "벽 뒤 적 무시",
    Desc = "조준선이 막힌 적에게는 탄약을 쓰지 않습니다.",
    Value = S.GunSightCheck,
    Callback = function(v) S.GunSightCheck = v end,
})
FarmTab:Slider({
    Title = "근접 사거리",
    Desc = "나무 검 기본 사거리 13",
    Step = 1,
    Value = { Min = 4, Max = 20, Default = S.AuraRange },
    Callback = function(v) S.AuraRange = tonumber(v) or S.AuraRange end,
})
FarmTab:Toggle({
    Title = "적 추적",
    Desc = "추적 반경 안의 적에게 순간이동해서 공격합니다.",
    Value = S.AuraHunt,
    Callback = function(v) S.AuraHunt = v end,
})
FarmTab:Slider({
    Title = "추적 반경",
    Step = 10,
    Value = { Min = 20, Max = 600, Default = S.HuntRadius },
    Callback = function(v) S.HuntRadius = tonumber(v) or S.HuntRadius end,
})

FarmTab:Section({ Title = "아우라 (순간이동 없음, 리모트 직접 전송)" })
FarmTab:Toggle({
    Title = "마이너 아우라",
    Desc = "사거리 안의 광석 전부를 한 번의 스윙 패킷으로 캡니다. 서버 쿨다운(나무 곡괭이 0.667초)마다 1회. 곡괭이를 자동으로 듭니다.",
    Value = S.MineAura,
    Callback = function(v) S.MineAura = v end,
})
FarmTab:Slider({
    Title = "마이너 아우라 사거리 (광석 옆면 기준)",
    Desc = "곡괭이 Range 14에서 14.3은 맞고 17.2는 무시됨 (측정)",
    Step = 1,
    Value = { Min = 8, Max = 20, Default = S.MineAuraRange },
    Callback = function(v) S.MineAuraRange = tonumber(v) or S.MineAuraRange end,
})
FarmTab:Toggle({
    Title = "근접 킬 아우라",
    Desc = "사거리 안의 적 전부를 검 스윙 패킷으로 칩니다. 아군 동료와 미믹은 제외. 앉아 있지 않으면 가장 가까운 적을 바라봅니다.",
    Value = S.MeleeAura,
    Callback = function(v) S.MeleeAura = v end,
})
FarmTab:Slider({
    Title = "근접 킬 아우라 사거리",
    Desc = "나무 검 Range 13. 서버 허용치는 아직 측정 안 됨",
    Step = 1,
    Value = { Min = 4, Max = 25, Default = S.MeleeAuraRange },
    Callback = function(v) S.MeleeAuraRange = tonumber(v) or S.MeleeAuraRange end,
})
FarmTab:Toggle({
    Title = "오토 그랩",
    Desc = "반경 안 아이템을 순간이동 없이 계속 줍기 요청합니다. 수집 카테고리 필터를 같이 씁니다. 층의 최종 벽 너머 아이템은 서버가 거부합니다.",
    Value = S.AutoGrab,
    Callback = function(v) S.AutoGrab = v end,
})
FarmTab:Slider({
    Title = "오토 그랩 반경",
    Desc = "3스터드에서 성공 확인. 서버 최대 거리는 미측정이라 기본 10",
    Step = 1,
    Value = { Min = 3, Max = 40, Default = S.GrabRange },
    Callback = function(v) S.GrabRange = tonumber(v) or S.GrabRange end,
})

------------------------------------------------ tab: teleport
local TpTab = Window:Tab({ Title = "이동", Icon = "map-pin" })
TpTab:Button({
    Title = "드릴로 이동",
    Callback = function()
        local d = getDrill()
        local p = d and posOf(d)
        if p then teleport(CFrame.new(p + Vector3.new(0, 8, 0))) else notify("이동", "드릴이 없습니다.") end
    end,
})
TpTab:Button({
    Title = "가장 가까운 교역소",
    Callback = function()
        local p = nearestNamed("^TradingPost")
        if p then teleport(CFrame.new(p + Vector3.new(0, 6, 0))) else notify("이동", "교역소를 찾지 못했습니다.") end
    end,
})
TpTab:Button({
    Title = "가장 가까운 캠프",
    Callback = function()
        local p = nearestNamed("Camp")
        if p then teleport(CFrame.new(p + Vector3.new(0, 6, 0))) else notify("이동", "캠프를 찾지 못했습니다.") end
    end,
})
local PlayerNames = {}
for _, pl in ipairs(Players:GetPlayers()) do if pl ~= LP then PlayerNames[#PlayerNames + 1] = pl.Name end end
local TpTarget
local PlayerDrop = TpTab:Dropdown({
    Title = "플레이어 선택",
    Values = PlayerNames,
    Value = nil,
    AllowNone = true,
    Callback = function(v) TpTarget = type(v) == "string" and v or nil end,
})
TpTab:Button({
    Title = "선택한 플레이어에게 이동",
    Callback = function()
        local pl = TpTarget and Players:FindFirstChild(TpTarget)
        local p = pl and pl.Character and posOf(pl.Character:FindFirstChild("HumanoidRootPart") or pl.Character)
        if p then teleport(CFrame.new(p + Vector3.new(0, 4, 0))) else notify("이동", "대상을 찾지 못했습니다.") end
    end,
})
TpTab:Button({
    Title = "플레이어 목록 새로고침",
    Callback = function()
        local list = {}
        for _, pl in ipairs(Players:GetPlayers()) do if pl ~= LP then list[#list + 1] = pl.Name end end
        pcall(function() PlayerDrop:Refresh(list) end)
    end,
})
TpTab:Button({
    Title = "로비로 돌아가기",
    Desc = "런이 끝납니다.",
    Callback = function()
        AllowLobbyTeleport = true
        local ok, err = invoke("TeleportManagerService", "TeleportToLobby")
        AllowLobbyTeleport = false
        if not ok then notify("이동", tostring(err)) end
    end,
})

------------------------------------------------ tab: lobby
local LobbyTab = Window:Tab({ Title = "로비", Icon = "house" })
LobbyTab:Paragraph({ Title = "현재 위치", Desc = IsLobby and "로비입니다. 런 시작과 보상 수령을 쓸 수 있습니다." or "런 안입니다. 퀘스트와 이벤트 보상은 여기서도 수령됩니다." })
LobbyTab:Section({ Title = "런 시작" })
LobbyTab:Slider({
    Title = "파티 인원",
    Step = 1,
    Value = { Min = 1, Max = 8, Default = S.PartySize },
    Callback = function(v) S.PartySize = math.clamp(math.floor(tonumber(v) or 1), 1, 8) end,
})
LobbyTab:Toggle({ Title = "랭크 모드", Value = S.Ranked, Callback = function(v) S.Ranked = v end })
LobbyTab:Toggle({ Title = "친구만", Value = S.FriendsOnly, Callback = function(v) S.FriendsOnly = v end })
LobbyTab:Button({
    Title = "런 바로 시작",
    Desc = "빈 출발 구역에 들어가 설정한 옵션으로 즉시 출발합니다.",
    Callback = function()
        task.spawn(function()
            local ok, msg = startSoloRun()
            notify("런 시작", msg)
        end)
    end,
})
LobbyTab:Section({ Title = "보상" })
LobbyTab:Toggle({ Title = "일일 퀘스트 자동 수령", Desc = "60초마다 쉬움, 보통, 어려움 보상을 요청합니다.", Value = S.AutoQuests, Callback = function(v) S.AutoQuests = v end })
LobbyTab:Toggle({ Title = "추수감사절 보상 자동 수령", Desc = "칠면조 다리 단계 보상과 접시 보상을 수령합니다.", Value = S.AutoThanksgiving, Callback = function(v) S.AutoThanksgiving = v end })
LobbyTab:Button({
    Title = "지금 전부 수령",
    Callback = function()
        task.spawn(function()
            local q = claimQuests()
            local t = claimThanksgiving()
            local okR, r = invoke("RankedService", "ClaimRankRewards")
            local vip = false
            if LP:GetAttribute("VIPCoresClaimable") == true then vip = (invoke("MonetizationService", "ClaimVIPCores")) end
            notify("보상", string.format("퀘스트 %d, 이벤트 %d, 랭크 %s, VIP %s", q, t, okR and tostring(r) or "실패", vip and "수령" or "없음"), 6)
        end)
    end,
})
LobbyTab:Button({
    Title = "그룹 보상 수령",
    Desc = "그룹 가입 상태일 때만 됩니다.",
    Callback = function()
        task.spawn(function()
            if LP:GetAttribute("GroupRewardClaimed") then notify("그룹", "이미 수령했습니다.") return end
            local okG, inGroup = pcall(function() return LP:IsInGroupAsync(CONFIG.GroupId) end)
            if not (okG and inGroup) then notify("그룹", "그룹에 가입되어 있지 않습니다.") return end
            local ok, r = invoke("CurrencyService", "ClaimGroupReward", LP)
            notify("그룹", ok and ("결과: " .. tostring(r)) or tostring(r))
        end)
    end,
})
LobbyTab:Button({
    Title = "보유 상자 전부 열기",
    Callback = function()
        task.spawn(function()
            local n = openAllChests()
            notify("상자", n .. "개 열었습니다.")
        end)
    end,
})
LobbyTab:Input({
    Title = "코드 입력",
    Placeholder = "코드를 입력하고 엔터",
    Callback = function(text)
        if type(text) ~= "string" or text == "" then return end
        task.spawn(function()
            local ok, a, b = invoke("CodesService", "Redeem", text)
            notify("코드", ok and (tostring(a) .. " " .. tostring(b or "")) or tostring(a), 6)
        end)
    end,
})

------------------------------------------------ tab: player
local PlayerTab = Window:Tab({ Title = "플레이어", Icon = "user" })
PlayerTab:Toggle({ Title = "이동 속도", Value = S.SpeedOn, Callback = function(v)
    S.SpeedOn = v
    if not v then local _, h = getChar() if h and Defaults.captured then h.WalkSpeed = Defaults.WalkSpeed end end
end })
PlayerTab:Slider({ Title = "속도 값", Desc = "기본 22", Step = 1, Value = { Min = 16, Max = 200, Default = S.WalkSpeed }, Callback = function(v) S.WalkSpeed = tonumber(v) or S.WalkSpeed end })
PlayerTab:Toggle({ Title = "점프력", Value = S.JumpOn, Callback = function(v)
    S.JumpOn = v
    if not v then local _, h = getChar() if h and Defaults.captured then h.JumpPower = Defaults.JumpPower h.UseJumpPower = Defaults.UseJumpPower end end
end })
PlayerTab:Slider({ Title = "점프력 값", Desc = "기본 60", Step = 5, Value = { Min = 30, Max = 300, Default = S.JumpPower }, Callback = function(v) S.JumpPower = tonumber(v) or S.JumpPower end })
PlayerTab:Toggle({ Title = "무한 점프", Value = S.InfJump, Callback = function(v) S.InfJump = v end })
PlayerTab:Toggle({ Title = "노클립", Value = S.Noclip, Callback = function(v)
    S.Noclip = v
    if not v then restoreNoclip() end
end })
PlayerTab:Toggle({ Title = "비행", Desc = "조이스틱으로 카메라 방향 이동, 점프 버튼으로 상승", Value = S.Fly, Callback = function(v)
    S.Fly = v
    if not v then stopFly() end
end })
PlayerTab:Slider({ Title = "비행 속도", Step = 5, Value = { Min = 10, Max = 300, Default = S.FlySpeed }, Callback = function(v) S.FlySpeed = tonumber(v) or S.FlySpeed end })
PlayerTab:Toggle({ Title = "잠수 방지", Desc = "로블록스 20분 킥과 로비의 18분 잠수 이동을 막습니다.", Value = S.AntiAFK, Callback = function(v) S.AntiAFK = v end })

------------------------------------------------ tab: visual
local VisualTab = Window:Tab({ Title = "시각", Icon = "eye" })
VisualTab:Toggle({ Title = "광석 ESP", Value = S.EspOres, Callback = function(v) S.EspOres = v end })
VisualTab:Toggle({ Title = "아이템 ESP", Desc = "희귀도 색상과 판매 가치 표시", Value = S.EspItems, Callback = function(v) S.EspItems = v end })
VisualTab:Toggle({ Title = "적 ESP", Value = S.EspEnemies, Callback = function(v) S.EspEnemies = v end })
VisualTab:Toggle({ Title = "상자 ESP", Desc = "아직 안 연 상자와 보급 상자, 잠김 여부 표시", Value = S.EspChests, Callback = function(v) S.EspChests = v end })
VisualTab:Toggle({ Title = "플레이어 ESP", Value = S.EspPlayers, Callback = function(v) S.EspPlayers = v end })
VisualTab:Slider({ Title = "ESP 거리", Step = 50, Value = { Min = 100, Max = 5000, Default = S.EspDistance }, Callback = function(v) S.EspDistance = tonumber(v) or S.EspDistance end })
VisualTab:Toggle({ Title = "풀브라이트", Desc = "어두운 지하를 밝게 하고 안개를 제거합니다.", Value = S.Fullbright, Callback = function(v)
    S.Fullbright = v
    setFullbright(v)
end })

------------------------------------------------ tab: settings
local SettingsTab = Window:Tab({ Title = "설정", Icon = "settings" })
local themeNames = {}
pcall(function() for name in pairs(WindUI:GetThemes()) do themeNames[#themeNames + 1] = name end end)
table.sort(themeNames)
if #themeNames > 0 then
    SettingsTab:Dropdown({
        Title = "테마",
        Values = themeNames,
        Value = "Dark",
        Callback = function(v) if type(v) == "string" then pcall(WindUI.SetTheme, WindUI, v) end end,
    })
end
SettingsTab:Keybind({
    Title = "메뉴 열기 키 (PC)",
    Value = "RightShift",
    Callback = function(v)
        local key = typeof(v) == "EnumItem" and v or Enum.KeyCode[tostring(v)]
        if key then pcall(function() Window:SetToggleKey(key) end) end
    end,
})
SettingsTab:Toggle({
    Title = "텔레포트 후 자동 재실행",
    Desc = "실행기 workspace 폴더에 " .. CONFIG.HubFile .. " 파일로 저장해 두어야 동작합니다.",
    Value = S.RequeueOnTeleport,
    Callback = function(v) S.RequeueOnTeleport = v end,
})
SettingsTab:Button({
    Title = "허브 종료",
    Desc = "모든 기능을 끄고 원래 상태로 되돌립니다.",
    Callback = function() Hub.Unload() end,
})

track(LP.OnTeleport:Connect(function(state)
    if state ~= Enum.TeleportState.Started then return end
    if S.RequeueOnTeleport and queue_on_teleport and isfile and isfile(CONFIG.HubFile) then
        queue_on_teleport('loadstring(readfile("' .. CONFIG.HubFile .. '"))()')
    end
end))

---------------------------------------------------------------- info loop
task.spawn(function()
    while Hub.Running do
        if IsRun then
            local f, m = drillFuel()
            local d = getDrill()
            local lines = {
                string.format("연료: %s / %s", fmt(f), fmt(m)),
                "깊이: " .. tostring(drillDepthText() or "?"),
                string.format("속도: %s   드릴 중: %s", fmt(d and d:GetAttribute("Speed")), (d and d:GetAttribute("IsDrilling")) and "예" or "아니오"),
                "운전자: " .. (isDriver() and "나" or (d and d:GetAttribute("DriverUserId") and "다른 플레이어" or "없음")),
                string.format("적: %d   광석: %d", #enemyList(), #CS:GetTagged("Ore")),
            }
            pcall(function() InfoPara:SetDesc(table.concat(lines, "\n")) end)
        end
        task.wait(1)
    end
end)

notify("Drill Hub", (IsRun and "런" or "로비") .. "에서 로드됨. 메뉴 버튼이나 RightShift로 여닫을 수 있습니다.", 5)
