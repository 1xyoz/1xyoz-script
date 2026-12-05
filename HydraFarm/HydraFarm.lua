-- 1xyoz Hydra Scout / standalone installer
-- Installs a local copy for teleport resume, then opens the controls (stopped).
local payload = [========[
-- 1xyoz Hydra Scout v1.1 | King Legacy | Delta Android
-- UI source: 1xyoz/1xyoz-ui main.lua, blob 72f68644cd1963418e011f66cd99323650e404b4.
-- Standalone build embeds that source. No external code loader is used.
local ENV = getgenv and getgenv() or _G
if not game:IsLoaded() then game.Loaded:Wait() end
local Players = game:GetService('Players')
local RS = game:GetService('ReplicatedStorage')
local CS = game:GetService('CollectionService')
local HS = game:GetService('HttpService')
local TS = game:GetService('TeleportService')
local TweenService = game:GetService('TweenService')
local Player = Players.LocalPlayer
assert(game.GameId == 1451439645, '[Hydra] King Legacy에서 실행하세요.')
assert(Player, '[Hydra] LocalPlayer unavailable')

local DIR = '1xyoz-hydra'
local SOURCE = DIR .. '/HydraFarm.lua'
local STATE = DIR .. '/session.json'
local SETTINGS = DIR .. '/settings.json'
local RESUME = ENV.OneXyozHydraResume
ENV.OneXyozHydraResume = nil
if ENV.OneXyozHydra and ENV.OneXyozHydra.Destroy then
    ENV.OneXyozHydra:Destroy()
end

local App = { Alive = true, Running = false, Generation = 0, Worker = false,
    State = '대기', Detail = '', Target = nil,
    Connections = {}, Logs = {}, Seen = {}, Ignored = setmetatable({}, {__mode='k'}),
    Stats = {Servers=0, Hops=0, Found=0, Attempts=0, Removed=0, Failed=0},
    Started = os.time(), QueueReady = false, LastHop = 0, Busy = false,
    Config = {FastHop=true, ScanWait=15, HopDelay=20, CollectTimeout=15, MoveMode='teleport',
        MoveSpeed=450, StopAfter=false, Motion=true, Order='빈 서버',
        MaxFailures=8, TargetSea='제2해역 (히드라)', AutoSea=true} }
ENV.OneXyozHydra = App
local Library, Window, Labels, LogLabels, Toggle = nil, nil, {}, {}, nil

local function decodeFile(path)
    if type(readfile) ~= 'function' then return nil end
    local ok, value = pcall(function() return HS:JSONDecode(readfile(path)) end)
    return ok and type(value)=='table' and value or nil
end
local Disk = type(writefile)=='function' and type(readfile)=='function'
    and type(isfile)=='function' and type(makefolder)=='function'
if Disk then
    local ok = pcall(function() if not isfolder or not isfolder(DIR) then makefolder(DIR) end end)
    Disk = ok
end
local saved = decodeFile(SETTINGS)
if saved and saved.Schema == 1 and type(saved.Config)=='table' then
    for k,v in pairs(App.Config) do
        if type(saved.Config[k])==type(v) then App.Config[k]=saved.Config[k] end
    end
end
for key,bounds in pairs({ScanWait={5,60},HopDelay={12,90},CollectTimeout={5,45},MoveSpeed={100,1200},MaxFailures={2,15}}) do
    local n = App.Config[key]
    App.Config[key] = n==n and math.clamp(n,bounds[1],bounds[2]) or bounds[1]
end
local function validChoice(key, choices)
    if not table.find(choices,App.Config[key]) then App.Config[key]=choices[1] end
end
local oldMoveNames={['즉시 이동']='teleport',['부드러운 이동']='tween'}
App.Config.MoveMode=oldMoveNames[App.Config.MoveMode] or App.Config.MoveMode
validChoice('MoveMode',{'teleport','tween'})
App.Config.Order=App.Config.Order:gsub(' 우선$','')
validChoice('Order',{'빈 서버','오래된 서버','무작위'})
validChoice('TargetSea',{'제2해역 (히드라)','현재 해역'})
local session = decodeFile(STATE)
local shouldResume = RESUME and session and session.Schema==1 and session.Pending==true
    and session.Nonce==RESUME and type(session.At)=='number'
    and os.time()-session.At>=0 and os.time()-session.At<240
-- Keep visit history across manual reloads too; only the explicit reset clears it.
if session and session.Schema==1 then
    if type(session.Seen)=='table' then
        for id, stamp in pairs(session.Seen) do
            if type(id)=='string' and type(stamp)=='number' then App.Seen[id]=stamp end
        end
    end
end
if shouldResume then
    if type(session.Stats)=='table' then
        for k in pairs(App.Stats) do
            local n=session.Stats[k]
            if type(n)=='number' and n>=0 and n<1e8 then App.Stats[k]=math.floor(n) end
        end
    end
    if type(session.Started)=='number' then App.Started=session.Started end
end
App.Nonce = HS:GenerateGUID(false)
local function writeJSON(path, value)
    if not Disk then return false end
    return pcall(function() writefile(path,HS:JSONEncode(value)) end)
end
local function persist(pending)
    local seen={}
    for id,stamp in pairs(App.Seen) do seen[id]=stamp end
    return writeJSON(STATE,{Schema=1,Pending=pending==true,Nonce=App.Nonce,At=os.time(),
        Seen=seen,Stats=App.Stats,Started=App.Started})
end
local function saveConfig() return writeJSON(SETTINGS,{Schema=1,Config=App.Config}) end
local function setLabel(key,text)
    local l=Labels[key]; if l then l:SetText(text) end
end
local function log(text)
    text=tostring(text):sub(1,280)
    table.insert(App.Logs,1,os.date('%H:%M:%S')..'  '..text)
    while #App.Logs>60 do table.remove(App.Logs) end
    for i,l in ipairs(LogLabels) do l:SetText(App.Logs[i] or '') end
    print('[1xyoz Hydra] '..text)
end
local function status(state,detail)
    App.State,App.Detail=state,detail or ''
    setLabel('State','상태: '..state)
    setLabel('Detail',App.Detail)
end
local function active(gen) return App.Alive and App.Running and gen==App.Generation end
local function waitFor(seconds,gen)
    local deadline=os.clock()+seconds
    repeat
        if not active(gen) then return false end
        task.wait(math.min(0.1,math.max(0,deadline-os.clock())))
    until os.clock()>=deadline
    return active(gen)
end
local function timed(fn,seconds,gen)
    local done,result=false,nil
    local thread=task.spawn(function() result=table.pack(pcall(fn));done=true end)
    local deadline=os.clock()+seconds
    while not done and os.clock()<deadline and (not gen or active(gen)) do task.wait(0.1) end
    if not done then pcall(task.cancel,thread);return false,'timeout / cancelled' end
    return table.unpack(result,1,result.n)
end
local function track(signal,fn)
    local c=signal:Connect(fn);table.insert(App.Connections,c);return c
end
local function rootPart()
    local c=Player.Character
    local h=c and c:FindFirstChildOfClass('Humanoid')
    return c and h and h.Health>0 and c:FindFirstChild('HumanoidRootPart') or nil,h
end
local function position(v)
    if v:IsA('BasePart') then return v.Position end
    if v:IsA('Attachment') then return v.WorldPosition end
    if v:IsA('Model') then local ok,cf=pcall(v.GetPivot,v);if ok then return cf.Position end end
    local p=v:FindFirstChildWhichIsA('BasePart',true)
    return p and p.Position or nil
end
local function lower(v) return tostring(v or ''):lower():gsub('[%s_%-]','') end
local function hydraOrigin(v)
    local n=0
    while v and v~=workspace and n<12 do
        local name=lower(v.Name)
        if name:find('hydraisland',1,true) then return true end
        v=v.Parent;n=n+1
    end
    return false
end
local function identity(v)
    return tostring(v:GetAttribute('Name') or v:GetAttribute('EntityName') or v.Name)
end
local function isHydraChest(v,tagged)
    if not v:IsDescendantOf(workspace) then return false end
    if not (v:IsA('BasePart') or v:IsA('Model')) then return false end
    local id=lower(identity(v)); local name=lower(v.Name)
    if id:find('hd',1,true)==1 and id:find('chest',1,true) then return true end
    if id:find('hydra',1,true) and id:find('chest',1,true) then return true end
    if name:find('hydra',1,true) and name:find('chest',1,true) then return true end
    return hydraOrigin(v) and (tagged or id:match('^t%d')~=nil or name:find('chest',1,true)~=nil)
end
local function collectibleRoot(v)
    -- Tags may be attached to a lid/part; collect the enclosing chest only.
    local p=v.Parent
    if p and p:IsA('Model') and isHydraChest(p,false) then return p end
    return v
end
local function scan()
    local found,seen={},{}
    local function add(v,tagged)
        if isHydraChest(v,tagged) then
            v=collectibleRoot(v)
            if not seen[v] and position(v) and (App.Ignored[v] or 0)<os.clock() then
                seen[v]=true; table.insert(found,v)
            end
        end
    end
    for _,v in ipairs(CS:GetTagged('ChestReward')) do add(v,true) end
    -- Scan known event containers, and top-level event models; exclude Gacha decorations.
    for _,name in ipairs({'SeaMonster','SpawnItem','MOB','Effects'}) do
        local r=workspace:FindFirstChild(name)
        if r then for _,v in ipairs(r:GetDescendants()) do add(v,false) end end
    end
    for _,v in ipairs(workspace:GetChildren()) do
        add(v,false)
        if lower(v.Name):find('hydra',1,true) then
            for _,c in ipairs(v:GetDescendants()) do add(c,false) end
        end
    end
    local root=rootPart()
    table.sort(found,function(a,b)
        if not root then return identity(a)<identity(b) end
        return ((position(a) or root.Position)-root.Position).Magnitude<((position(b) or root.Position)-root.Position).Magnitude
    end)
    setLabel('Targets','발견된 상자: '..#found)
    return found
end
App.Scan=scan
local function stopMovement()
    if App.Tween then App.Tween:Cancel();App.Tween=nil end
end
local function moveTo(target,gen)
    local root,hum=rootPart();if not root then return false,'캐릭터 대기' end
    local pos=position(target);if not pos then return false,'상자 위치 없음' end
    hum.Sit=false
    local dest=CFrame.new(pos+Vector3.new(0,3,0))
    if App.Config.MoveMode=='teleport' then
        root.AssemblyLinearVelocity=Vector3.zero
        root.CFrame=dest
        if not waitFor(0.4,gen) then return false,'중지' end
    else
        local seconds=(root.Position-dest.Position).Magnitude/App.Config.MoveSpeed
        local tween=TweenService:Create(root,TweenInfo.new(math.max(0.1,seconds),Enum.EasingStyle.Linear),{CFrame=dest})
        App.Tween=tween;tween:Play()
        local deadline=os.clock()+seconds+3
        while tween.PlaybackState==Enum.PlaybackState.Playing and os.clock()<deadline and active(gen) and target.Parent and root==rootPart() do task.wait(0.1) end
        tween:Cancel();if App.Tween==tween then App.Tween=nil end
    end
    if not active(gen) then return false,'중지' end
    if root~=rootPart() then return false,'캐릭터 변경' end
    if not target:IsDescendantOf(workspace) then return false,'상자 소멸' end
    return (root.Position-dest.Position).Magnitude<24,'위치 이동 거부 / 장애물'
end
local function collect(target,gen)
    App.Target=target;App.Stats.Attempts=App.Stats.Attempts+1
    status('이동 중',identity(target));log('상자 접근: '..identity(target))
    local moved,why=moveTo(target,gen)
    if not moved then
        App.Target=nil
        if active(gen) then App.Ignored[target]=os.clock()+30;log(why) end
        return false
    end
    status('수집 시도',identity(target))
    local deadline=os.clock()+App.Config.CollectTimeout
    local hadInteraction=false
    repeat
        if not active(gen) then App.Target=nil;return false end
        if not target:IsDescendantOf(workspace) then
            App.Stats.Removed=App.Stats.Removed+1;App.Target=nil
            log('접근 후 상자 소멸 확인 (보상 지급 여부는 게임에서 확인)')
            return true
        end
        local root=rootPart();if not root then App.Target=nil;return false end
        local items={target};for _,v in ipairs(target:GetDescendants()) do table.insert(items,v) end
        for _,v in ipairs(items) do
            if not active(gen) then break end
            if v:IsA('ProximityPrompt') and v.Enabled then
                local at=position(v.Parent)
                if at and (root.Position-at).Magnitude<=v.MaxActivationDistance+2 then
                    hadInteraction=true
                    v:InputHoldBegin()
                    local held=waitFor(math.min(v.HoldDuration,App.Config.CollectTimeout)+0.12,gen)
                    pcall(v.InputHoldEnd,v)
                    if not held then App.Target=nil;return false end
                end
            elseif v:IsA('ClickDetector') and type(fireclickdetector)=='function' then
                local at=position(v.Parent)
                if at and (root.Position-at).Magnitude<=v.MaxActivationDistance then pcall(fireclickdetector,v);hadInteraction=true end
            elseif v:IsA('TouchTransmitter') and v.Parent:IsA('BasePart') then
                hadInteraction=true
                if (root.Position-v.Parent.Position).Magnitude<20 then
                    if type(firetouchinterest)=='function' then
                        pcall(firetouchinterest,root,v.Parent,0)
                        if not waitFor(0.12,gen) then pcall(firetouchinterest,root,v.Parent,1);App.Target=nil;return false end
                        pcall(firetouchinterest,root,v.Parent,1)
                    else root.CFrame=v.Parent.CFrame+Vector3.new(0,1,0) end
                end
            end
        end
        if not hadInteraction then
            local at=position(target)
            if at and (root.Position-at).Magnitude<20 then root.CFrame=CFrame.new(at+Vector3.new(0,1,0)) end
        end
        if not waitFor(0.65,gen) then App.Target=nil;return false end
    until os.clock()>deadline
    App.Target=nil;App.Ignored[target]=os.clock()+45
    log('수집 제한 시간 초과: '..identity(target));return false
end

local function targetPlace()
    if App.Config.TargetSea=='현재 해역' then return game.PlaceId end
    local mod=RS:FindFirstChild('Chest')
    mod=mod and mod:FindFirstChild('Modules');mod=mod and mod:FindFirstChild('WorldsId')
    if mod then
        local ok,worlds=pcall(require,mod)
        if ok and worlds.KingLegacy then return worlds.KingLegacy.SecondSea end
    end
    return 6381829480 -- Read from the live game's WorldsId module on 2026-12-05.
end
local function queueResume()
    if App.QueueReady then return true end
    if not Disk or type(queue_on_teleport)~='function' or not isfile(SOURCE) then
        return false,'자동 재실행에 필요한 파일 또는 queue_on_teleport가 없습니다.'
    end
    if not persist(true) then return false,'세션 저장 실패' end
    local wrapper=string.format([[
        if not game:IsLoaded() then game.Loaded:Wait() end
        if game.GameId~=1451439645 then return end
        local ok,s=pcall(function() return game:GetService('HttpService'):JSONDecode(readfile(%q)) end)
        if not ok or type(s)~='table' or s.Pending~=true or s.Nonce~=%q then return end
        if type(s.At)~='number' or os.time()-s.At<0 or os.time()-s.At>240 then return end
        getgenv().OneXyozHydraResume=s.Nonce
        local fn,err=loadstring(readfile(%q),'1xyoz Hydra Farm')
        if fn then fn() else warn('[Hydra resume] '..tostring(err)) end
    ]],STATE,App.Nonce,SOURCE)
    local ok,err=pcall(queue_on_teleport,wrapper)
    if not ok then persist(false);return false,tostring(err) end
    App.QueueReady=true;return true
end
local function serverList(gen)
    local mod=RS:FindFirstChild('Chest');mod=mod and mod:FindFirstChild('Assets')
    mod=mod and mod:FindFirstChild('Modules');mod=mod and mod:FindFirstChild('Network')
    if mod then
        local ok,rows=timed(function() return require(mod):InvokeServer('GetServerLists') end,12,gen)
        if ok and type(rows)=='table' then return rows end
    end
    -- Public server listing fallback. Data only; never evaluates the response as code.
    local http=request or http_request
    if type(http)~='function' then return nil,'서버 목록 요청 기능 없음' end
    local rows,cursor={},nil
    for _=1,3 do
        if not active(gen) then return nil,'중지' end
        local url='https://games.roblox.com/v1/games/'..tostring(game.PlaceId)..'/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true'
        if cursor then url=url..'&cursor='..HS:UrlEncode(cursor) end
        local ok,response=timed(function() return http({Url=url,Method='GET'}) end,12,gen)
        if not ok or type(response)~='table' or tonumber(response.StatusCode)~=200 then return nil,'공개 서버 목록 요청 실패' end
        local good,data=pcall(HS.JSONDecode,HS,response.Body)
        if not good or type(data)~='table' or type(data.data)~='table' then return nil,'서버 목록 형식 오류' end
        for _,r in ipairs(data.data) do table.insert(rows,{JobId=r.id,PlaceId=game.PlaceId,PlayerCount=r.playing,MaxPlayers=r.maxPlayers}) end
        cursor=data.nextPageCursor
        if type(cursor)~='string' or cursor=='' then break end
        if not waitFor(1,gen) then return nil,'중지' end
    end
    return rows
end
local function chooseServer(rows)
    local choices={};local now=os.time()
    for _,r in pairs(rows) do
        if type(r)=='table' and type(r.JobId)=='string' and r.JobId~=game.JobId
            and (r.PlaceId==nil or r.PlaceId==game.PlaceId)
            and type(r.PlayerCount)=='number' and type(r.MaxPlayers)=='number'
            and r.PlayerCount<r.MaxPlayers and not App.Seen[r.JobId] then
            table.insert(choices,r)
        end
    end
    table.sort(choices,function(a,b)
        if App.Config.Order=='오래된 서버' then
            local aa,bb=tonumber(a.CreatedAt) or now,tonumber(b.CreatedAt) or now
            if aa~=bb then return aa<bb end
        end
        if a.PlayerCount~=b.PlayerCount then return a.PlayerCount<b.PlayerCount end
        return a.JobId<b.JobId
    end)
    if #choices==0 then return nil end
    return choices[App.Config.Order=='무작위' and math.random(1,#choices) or 1]
end
App.ChooseServer=chooseServer
local function teleport(gen,server,sea)
    if not active(gen) then return false,'중지' end
    local ok,err=queueResume();if not ok then return false,err end
    if not persist(true) then return false,'세션 저장 실패' end
    App.TeleportError=nil;App.LastHop=os.clock();App.Stats.Hops=App.Stats.Hops+1
    persist(true)
    status('서버 이동',sea and '제2해역으로 이동 중...' or (server.Name or server.JobId:sub(1,8)))
    log(sea and '히드라 탐색을 위해 제2해역으로 이동' or ('서버 이동: '..(server.Name or server.JobId:sub(1,8))))
    local good,msg=timed(function()
        if sea then
            return RS.Chest.Remotes.Functions.EtcFunction:InvokeServer('TeleportSea',{SeaName='SecondSea'})
        end
        TS:TeleportToPlaceInstance(game.PlaceId,server.JobId,Player)
        return true
    end,12,gen)
    if not good or msg==false then persist(false);return false,tostring(msg) end
    local deadline=os.clock()+35
    while active(gen) and os.clock()<deadline and not App.TeleportError do task.wait(0.2) end
    persist(false)
    return false,App.TeleportError or '서버 이동 시간 초과'
end
local function run(gen)
    App.Stats.Servers=App.Stats.Servers+1;App.Seen[game.JobId]=os.time();persist(false)
    local failures=0
    while active(gen) do
        local root=rootPart()
        if not root then status('캐릭터 대기','리스폰 후 자동으로 다시 탐색합니다.');if not waitFor(1,gen) then break end
        elseif game.PlaceId~=targetPlace() then
            if not App.Config.AutoSea then status('해역 변경 필요','제2해역으로 이동하거나 자동 해역 이동을 켜세요.');break end
            local _,err=teleport(gen,nil,true)
            if active(gen) then log(err);failures=failures+1 end
        else
            local deadline=os.clock()+(App.Config.FastHop and 0 or App.Config.ScanWait)
            local targets={}
            repeat
                status('상자 탐색',App.Config.FastHop and '빠른 확인 · 없으면 즉시 이동' or string.format('현재 서버 확인 중 · %d초',math.max(0,math.ceil(deadline-os.clock()))))
                targets=scan()
                if #targets>0 or App.Config.FastHop or not waitFor(0.7,gen) then break end
            until os.clock()>=deadline
            if not active(gen) then break end
            if #targets>0 then
                App.Stats.Found=App.Stats.Found+#targets
                local processed=false
                for _,target in ipairs(targets) do
                    if not active(gen) then break end
                    processed=collect(target,gen) or processed
                end
                if processed and App.Config.StopAfter then status('상자 확인 후 정지','');break end
                if processed then failures=0 end
            end
            if not active(gen) then break end
            local delay=App.Config.FastHop and 0 or math.max(0,App.Config.HopDelay-(os.clock()-App.LastHop))
            if delay>0 then
                status('이동 대기',string.format('다음 서버 탐색까지 %.0f초',delay))
                if not waitFor(delay,gen) then break end
            end
            -- One more scan immediately before a hop catches late spawns.
            if #scan()==0 then
                status('서버 목록 조회','방문하지 않은 여유 서버를 찾습니다.')
                local rows,err=serverList(gen)
                if not active(gen) then break end
                local choice=rows and chooseServer(rows)
                if choice then
                    App.Seen[choice.JobId]=os.time()
                    local _,why=teleport(gen,choice,false)
                    if active(gen) then log(why);failures=failures+1 end
                else
                    failures=failures+1
                    log(err or '미방문 서버 없음 · 정지 후 방문 기록을 초기화할 수 있습니다.')
                end
            end
        end
        if failures>0 and active(gen) then
            App.Stats.Failed=failures
            if failures>=App.Config.MaxFailures then status('오류로 중지','연속 실패 제한 도달 · 로그를 확인하세요.');break end
            local delay=math.min(90,10*2^(math.min(failures,4)-1))
            status('재시도 대기',string.format('%d초 후 재시도 (%d/%d)',delay,failures,App.Config.MaxFailures))
            if not waitFor(delay,gen) then break end
        end
    end
    if App.Generation==gen then App.Running=false;persist(false);if Toggle then Toggle:SetValue(false) end end
end
function App:Stop()
    self.Running=false;self.Generation=self.Generation+1;self.Target=nil
    stopMovement();persist(false);status('정지','')
    if Toggle and Toggle.Value then Toggle:SetValue(false) end
end
function App:Start()
    if not self.Alive or self.Running then return end
    if self.Worker or self.Busy then status('정리 중','잠시 후 시작을 다시 눌러주세요.');if Toggle then Toggle:SetValue(false) end;return end
    if not Disk or not isfile(SOURCE) or type(queue_on_teleport)~='function' then
        status('설치 필요','전체 스크립트를 파일로 설치한 뒤 다시 시작하세요.')
        if Toggle then Toggle:SetValue(false) end;return
    end
    self.Running=true;self.Worker=true;self.Generation=self.Generation+1
    local gen=self.Generation
    task.spawn(function()
        local ok,err=xpcall(function() run(gen) end,debug.traceback)
        self.Worker=false;stopMovement()
        if not ok and self.Alive and self.Generation==gen then
            self.Running=false;persist(false);status('오류',tostring(err):sub(1,130));log(err)
            if Toggle then Toggle:SetValue(false) end
        end
    end)
end
function App:Destroy()
    if not self.Alive then return end
    self:Stop();self.Alive=false
    for _,c in ipairs(self.Connections) do pcall(c.Disconnect,c) end
    table.clear(self.Connections)
    if Library then Library:Unload() end
    if ENV.OneXyozHydra==self then ENV.OneXyozHydra=nil end
end

-- BUILD_UI inserts the reviewed, unmodified 1xyoz UI source in this function.
local function createLibrary()
    -- 1xyoz UI v2
    -- Linoria-style window (the layout Unnamed Enhancements uses) over an animated 4K wallpaper.
    -- Keeps the v1 API: CreateWindow / AddTab / AddLeftGroupbox / AddRightGroupbox / AddToggle /
    -- AddSlider / AddButton / AddDropdown / AddInput / AddColorPicker / AddLabel / AddDivider,
    -- Toggles / Options, OnChanged, SetValue, Window.Holder / ScreenGui / ToggleButton, Unload.
    
    local Players = game:GetService('Players')
    local UIS = game:GetService('UserInputService')
    local RunService = game:GetService('RunService')
    local TextService = game:GetService('TextService')
    local TweenService = game:GetService('TweenService')
    local GuiService = game:GetService('GuiService')
    local LocalPlayer = Players.LocalPlayer
    assert(LocalPlayer, '[1xyoz UI] Run this on the client')
    
    local ENV = (getgenv and getgenv()) or _G
    local PREVIOUS = ENV.OneXyozUILibrary
    if PREVIOUS and type(PREVIOUS.Unload) == 'function' then
        pcall(function() PREVIOUS:Unload() end)
    end
    
    local ASSET_BASE = 'https://raw.githubusercontent.com/1xyoz/1xyoz-ui/main/assets/'
    
    local CONFIG = {
        Title = '1xyoz HUB',
        Version = '',
        -- Unscaled window size. UE measures 540 x 600 at scale 1.0 on the user's tablet (screenshot
        -- 2026-12-02); the user chose the larger v2 sizing instead: Linoria 550 x 600 scaled to fit.
        Size = Vector2.new(550, 600),
        Font = Enum.Font.Code,
        Theme = {
            Font = Color3.fromRGB(255, 255, 255),
            -- Measured from the same screenshot (flat panel pixels).
            Main = Color3.fromRGB(24, 24, 24),
            Background = Color3.fromRGB(20, 20, 20),
            Outline = Color3.fromRGB(31, 31, 31),
            Accent = Color3.fromRGB(82, 118, 178),      -- checkbox / slider fill
            Risk = Color3.fromRGB(255, 50, 50),         -- Linoria default (not visible in the screenshot)
        },
        -- How see-through each panel is over the wallpaper (BackgroundTransparency).
        Glass = {
            Section = 0.70, Tab = 0.38, TabActive = 0.30, Container = 0.70,
            Group = 0.36, Control = 0.10, Popup = 0.04,
        },
        -- Per-device scale: fit 92% x 90% of the viewport (user's choice; 1.234 on a 1316x823 tablet).
        -- UE itself draws at 1.0 on that tablet.
        Scale = { FitX = 0.92, FitY = 0.90, Min = 0.70, DesktopMax = 1.0, TouchMax = 1.30 },
        -- Screen toggle button, never moves (no drag handling). Measured from the UE screenshot:
        -- 'Toggle UI' accent box at (10.3, 72.0) size 77.1 x 29.7 units, text size 14, left inset 8.
        ToggleButton = { Position = UDim2.fromOffset(10, 72), Size = Vector2.new(77, 30), Text = 'Toggle UI' },
        Background = {
            -- 4000x2250 baseline JPEG converted from wallhaven ogjg3l (https://wallhaven.cc/w/ogjg3l).
            Url = ASSET_BASE .. 'bg_ogjg3l.jpg',
            File = '1xyoz-ui/bg_ogjg3l.jpg',
            Bytes = 2950416,
            Pixels = Vector2.new(4000, 2250),
            Focus = Vector2.new(0.46, 0.50),   -- image fraction kept at the window centre
            Glow = {
                Enabled = false,                 -- lantern flicker; off: only the snow moves
                Url = ASSET_BASE .. 'glow.png',
                File = '1xyoz-ui/glow.png',
                Bytes = 9455,
                At = Vector2.new(0.290, 0.615), -- lantern flame, image fraction
                Size = 0.34,                     -- of the wallpaper width
                Color = Color3.fromRGB(255, 176, 92),
            },
            -- The picture stays still; only the snow falls. Set ZoomMin/ZoomMax, Pan or Parallax to
            -- move the picture itself (Ken Burns / pointer parallax).
            Motion = {
                Enabled = true,
                ZoomMin = 1.0, ZoomMax = 1.0, ZoomPeriod = 28,   -- s
                Pan = 0, PanPeriod = 37,                         -- image fraction, s
                Parallax = 0,                                    -- image fraction at screen edge
                Snow = 280,                                      -- flakes; 0 = off (max 500)
                SnowSize = Vector2.new(2.5, 6.5),                -- min / max flake diameter (units)
            },
        },
    }
    
    do -- optional overrides: getgenv().OneXyozUIOptions = { AssetBase = '...', ToggleButton = {...}, ... }
        local options = ENV.OneXyozUIOptions
        if type(options) == 'table' then
            if type(options.AssetBase) == 'string' then
                CONFIG.Background.Url = options.AssetBase .. 'bg_ogjg3l.jpg'
                CONFIG.Background.Glow.Url = options.AssetBase .. 'glow.png'
            end
            local function merge(into, from)
                for key, value in pairs(from) do
                    if type(value) == 'table' and type(into[key]) == 'table' then
                        merge(into[key], value)
                    elseif into[key] ~= nil and (typeof(into[key]) == typeof(value)) then
                        into[key] = value
                    end
                end
            end
            local copy = {}
            for key, value in pairs(options) do
                if key ~= 'AssetBase' then copy[key] = value end
            end
            merge(CONFIG, copy)
        end
    end
    
    local T = CONFIG.Theme
    local G = CONFIG.Glass
    local FONT = CONFIG.Font
    local BLACK = Color3.new(0, 0, 0)
    local function darker(color)
        local h, s, v = color:ToHSV()
        return Color3.fromHSV(h, s, v / 1.5)
    end
    T.AccentDark = darker(T.Accent)
    
    local Library = {
        Toggles = {}, Options = {}, ScreenGui = nil, Window = nil,
        _connections = {}, _dead = false, _popup = nil,
        MainColor = T.Main, BackgroundColor = T.Background,
        AccentColor = T.Accent, OutlineColor = T.Outline, FontColor = T.Font, RiskColor = T.Risk,
        Font = FONT, Version = '2.0.0',
        ToggleKeybind = nil, -- e.g. Enum.KeyCode.RightShift; off by default (hosts bind their own key)
        MotionEnabled = CONFIG.Background.Motion.Enabled,
        Config = CONFIG,
    }
    ENV.OneXyozUILibrary = Library
    
    ---------------------------------------------------------------------------------------------------
    -- helpers
    
    local function make(class, parent, properties)
        local obj = Instance.new(class)
        for key, value in pairs(properties or {}) do
            obj[key] = value
        end
        obj.Parent = parent
        return obj
    end
    
    local function stroke(obj, color, thickness)
        return make('UIStroke', obj, {
            Color = color, Thickness = thickness or 1,
            ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
            LineJoinMode = Enum.LineJoinMode.Miter,
        })
    end
    
    -- Text with Linoria's 1 px black outline (ApplyTextStroke); the outline keeps it readable on the wallpaper.
    local function label(parent, value, size, extra)
        local props = {
            BackgroundTransparency = 1, BorderSizePixel = 0,
            Text = tostring(value or ''), TextColor3 = T.Font, Font = FONT,
            TextSize = size or 14, TextStrokeTransparency = 1,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Center,
            Size = UDim2.fromScale(1, 1),
        }
        for k, v in pairs(extra or {}) do props[k] = v end
        local obj = make('TextLabel', parent, props)
        make('UIStroke', obj, {
            Color = BLACK, Thickness = 1,
            ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
            LineJoinMode = Enum.LineJoinMode.Miter,
        })
        return obj
    end
    
    local function textWidth(value, size)
        return TextService:GetTextSize(tostring(value), size, FONT, Vector2.new(10000, 10000)).X
    end
    
    -- Linoria control box: 1 px black outer edge, 1 px outline edge, filled inner.
    local function box(parent, size, position, color, glassKey)
        local outer = make('Frame', parent, {
            Name = 'Outer', BackgroundTransparency = 1, BorderSizePixel = 0,
            Size = size, Position = position or UDim2.new(),
        })
        stroke(outer, BLACK)
        local inner = make('Frame', outer, {
            Name = 'Inner', BackgroundColor3 = color or T.Main,
            BackgroundTransparency = G[glassKey or 'Control'], BorderSizePixel = 0,
            Position = UDim2.fromOffset(1, 1), Size = UDim2.new(1, -2, 1, -2),
        })
        local edge = stroke(inner, T.Outline)
        return outer, inner, edge
    end
    
    local function gradient(parent)
        return make('UIGradient', parent, {
            Rotation = 90,
            Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(212, 212, 212)),
        })
    end
    
    local function track(signal, fn)
        local connection = signal:Connect(fn)
        table.insert(Library._connections, connection)
        return connection
    end
    
    local function safeCallback(fn, ...)
        if type(fn) ~= 'function' then return end
        local ok, err = pcall(fn, ...)
        if not ok then warn('[1xyoz UI callback] ' .. tostring(err)) end
    end
    
    local function eventValue(widget, newValue)
        widget.Value = newValue
        safeCallback(widget.Callback, newValue)
        if widget._listeners then
            for _, fn in ipairs(widget._listeners) do safeCallback(fn, newValue) end
        end
    end
    
    local function attachChanges(widget)
        widget._listeners = {}
        function widget:OnChanged(fn)
            if type(fn) == 'function' then table.insert(self._listeners, fn) end
            return self
        end
        return widget
    end
    
    local function hover(target, edge)
        track(target.MouseEnter, function() edge.Color = T.Accent end)
        track(target.MouseLeave, function() edge.Color = T.Outline end)
    end
    
    local function isPress(input)
        return input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch
    end
    
    -- InputObject.Position and AbsolutePosition share one space (both exclude the top-bar inset).
    -- Measured on Delta/Android: toggle at offset y=61 in this IgnoreGuiInset ScreenGui reports
    -- AbsolutePosition y=3 with GetGuiInset().Y = 58.
    local function screenPoint(input)
        return Vector2.new(input.Position.X, input.Position.Y)
    end
    
    -- One active drag at a time (slider, colour map, window). Works for mouse and touch.
    local Drag = { input = nil, move = nil, finish = nil }
    local function beginDrag(input, move, finish)
        Drag.input, Drag.move, Drag.finish = input, move, finish
        if move then move(input) end
    end
    local function endDrag()
        local finish = Drag.finish
        Drag.input, Drag.move, Drag.finish = nil, nil, nil
        if finish then finish() end
    end
    
    local function rootParent()
        local parent
        if type(gethui) == 'function' then
            pcall(function() parent = gethui() end)
        end
        if typeof(parent) ~= 'Instance' then
            pcall(function() parent = game:GetService('CoreGui') end)
        end
        if typeof(parent) ~= 'Instance' then
            parent = LocalPlayer:FindFirstChildOfClass('PlayerGui') or LocalPlayer:WaitForChild('PlayerGui', 10)
        end
        assert(parent, '[1xyoz UI] No usable ScreenGui parent')
        return parent
    end
    
    ---------------------------------------------------------------------------------------------------
    -- popups (dropdown lists, colour pickers) live in a full-screen overlay scaled like the window
    
    local function clearPopup()
        local popup = Library._popup
        Library._popup = nil
        if popup and popup.Parent then popup:Destroy() end
        local window = Library.Window
        if window and window.PopupCatcher then window.PopupCatcher.Visible = false end
    end
    
    local function openPopup(anchor, width, height)
        clearPopup()
        local window = Library.Window
        local s = window.Scale.Scale
        local overlay = window.Overlay
        local view = overlay.AbsoluteSize / s
        -- overlay-local units: the overlay's own AbsolutePosition is (0, -inset) in this ScreenGui
        local at = (anchor.AbsolutePosition - overlay.AbsolutePosition) / s
        local x = at.X
        local y = at.Y + anchor.AbsoluteSize.Y / s + 3
        if x + width > view.X - 4 then x = view.X - width - 4 end
        if y + height > view.Y - 4 then y = at.Y - height - 3 end
        local popup = make('Frame', overlay, {
            Name = 'OneXyozPopup', BackgroundColor3 = T.Main, BackgroundTransparency = G.Popup,
            BorderSizePixel = 0, ZIndex = 5,
            Position = UDim2.fromOffset(math.max(4, x), math.max(4, y)),
            Size = UDim2.fromOffset(width, height), Active = true,
        })
        stroke(popup, T.Outline)
        window.PopupCatcher.Visible = true
        Library._popup = popup
        return popup
    end
    
    ---------------------------------------------------------------------------------------------------
    -- groupbox widgets
    
    local GroupMethods = {}
    
    function GroupMethods:_row(height)
        self._order = self._order + 1
        return make('Frame', self.Body, {
            Name = 'Widget', BackgroundTransparency = 1, BorderSizePixel = 0,
            Size = UDim2.new(1, 0, 0, height), LayoutOrder = self._order,
        })
    end
    
    function GroupMethods:AddBlank(height)
        return self:_row(height or 5)
    end
    
    function GroupMethods:AddLabel(contents, wrap)
        local value = type(contents) == 'table' and (contents.Text or '') or contents
        local row = self:_row(20)
        local display = label(row, value, 14, {
            Size = UDim2.new(1, -4, 0, 15), TextWrapped = wrap == true,
        })
        if wrap == true then
            row.AutomaticSize = Enum.AutomaticSize.Y
            display.AutomaticSize = Enum.AutomaticSize.Y
        end
        local item = { Instance = row, TextLabel = display }
        function item:SetText(value2) display.Text = tostring(value2) end
        return item
    end
    
    function GroupMethods:AddDivider()
        local row = self:_row(16)
        box(row, UDim2.new(1, -4, 0, 5), UDim2.fromOffset(0, 3))
        return row
    end
    
    function GroupMethods:AddToggle(id, options)
        options = options or {}
        id = tostring(id)
        local row = self:_row(20)
        local hit = make('TextButton', row, {
            BackgroundTransparency = 1, BorderSizePixel = 0, Text = '', AutoButtonColor = false,
            Position = UDim2.fromOffset(0, -3), Size = UDim2.new(1, 0, 0, 19), ZIndex = 2,
        })
        local _, inner, edge = box(row, UDim2.fromOffset(13, 13), UDim2.new())
        local lbl = label(row, options.Text or id, 14, {
            Position = UDim2.fromOffset(19, 0), Size = UDim2.new(1, -19, 0, 13),
            TextColor3 = options.Risk and T.Risk or T.Font,
        })
        local color = options.Color or T.Accent
        local widget = attachChanges({
            Type = 'Toggle', Value = false, Callback = options.Callback,
            TextLabel = lbl, Instance = row, Risk = options.Risk == true,
        })
        function widget:Display()
            inner.BackgroundColor3 = self.Value and color or T.Main
            inner.BackgroundTransparency = self.Value and 0 or G.Control
            edge.Color = self.Value and darker(color) or T.Outline
        end
        function widget:SetValue(v)
            v = not not v
            if self.Value == v then self:Display(); return end
            self.Value = v
            self:Display()
            eventValue(self, v)
        end
        track(hit.Activated, function() widget:SetValue(not widget.Value) end)
        track(hit.MouseEnter, function() if not widget.Value then edge.Color = T.Accent end end)
        track(hit.MouseLeave, function() widget:Display() end)
        widget.Value = options.Default == true
        widget:Display()
        Library.Toggles[id] = widget
        return widget
    end
    
    function GroupMethods:AddSlider(id, options)
        options = options or {}
        id = tostring(id)
        local lo = tonumber(options.Min) or 0
        local hi = tonumber(options.Max) or 100
        if hi <= lo then hi = lo + 1 end
        local rounding = math.clamp(math.floor(tonumber(options.Rounding) or 0), 0, 6)
        local factor = 10 ^ rounding
        -- UE style: the name and value sit inside the bar ('radius: 100px'). Compact = false puts the
        -- name above the bar and 'value/max' inside, as in v1.
        local compact = options.Compact ~= false
        local top = compact and 0 or 13
        local row = self:_row(top + 13 + 6)
        if not compact then
            label(row, options.Text or id, 14, { Size = UDim2.new(1, 0, 0, 10) })
        end
        local outer, inner, edge = box(row, UDim2.new(1, -4, 0, 13), UDim2.fromOffset(0, top))
        outer.Active = true
        local fill = make('Frame', inner, {
            BackgroundColor3 = options.Color or T.Accent, BorderSizePixel = 0,
            Size = UDim2.fromScale(0, 1),
        })
        stroke(fill, darker(options.Color or T.Accent))
        local readout = label(inner, '', 14, { TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 2 })
        local widget = attachChanges({
            Type = 'Slider', Value = lo, Min = lo, Max = hi, Callback = options.Callback, Instance = row,
        })
        local function formatted(n)
            return string.format('%.' .. tostring(rounding) .. 'f', n) .. tostring(options.Suffix or '')
        end
        function widget:SetValue(v)
            v = tonumber(v) or lo
            if v ~= v then v = lo end
            v = math.floor(math.clamp(v, lo, hi) * factor + 0.5) / factor
            fill.Size = UDim2.fromScale((v - lo) / (hi - lo), 1)
            fill.Visible = v > lo
            if compact then
                readout.Text = tostring(options.Text or id) .. ': ' .. formatted(v)
            else
                readout.Text = formatted(v) .. '/' .. formatted(hi)
            end
            if self.Value == v then return end
            eventValue(self, v)
        end
        widget.Value = math.huge
        widget:SetValue(options.Default or lo)
    
        local column = self.Column
        local function updateAt(input)
            local width = inner.AbsoluteSize.X
            if width < 1 then return end
            local fraction = math.clamp((input.Position.X - inner.AbsolutePosition.X) / width, 0, 1)
            widget:SetValue(lo + fraction * (hi - lo))
        end
        track(outer.InputBegan, function(input)
            if not isPress(input) then return end
            if column then column.ScrollingEnabled = false end
            beginDrag(input, updateAt, function()
                if column then column.ScrollingEnabled = true end
            end)
        end)
        hover(outer, edge)
        Library.Options[id] = widget
        return widget
    end
    
    function GroupMethods:AddButton(info, callback)
        local tooltipText
        if type(info) == 'table' then
            callback = info.Func or info.Callback
            tooltipText = info.Tooltip
            info = info.Text or 'Button'
        end
        local row = self:_row(25)
        local outer, inner, edge = box(row, UDim2.new(1, -4, 0, 20), UDim2.new())
        gradient(inner)
        local text = label(inner, tostring(info or 'Button'), 14, { TextXAlignment = Enum.TextXAlignment.Center })
        local hit = make('TextButton', outer, {
            BackgroundTransparency = 1, Text = '', AutoButtonColor = false,
            Size = UDim2.fromScale(1, 1), ZIndex = 3,
        })
        hover(hit, edge)
        local widget = { Instance = row, Tooltip = tooltipText }
        function widget:SetText(v) text.Text = tostring(v) end
        function widget:Press() safeCallback(callback) end
        track(hit.Activated, function()
            inner.BackgroundColor3 = T.Background
            task.delay(0.08, function() if inner.Parent then inner.BackgroundColor3 = T.Main end end)
            widget:Press()
        end)
        return widget
    end
    
    function GroupMethods:AddDropdown(id, options)
        options = options or {}
        id = tostring(id)
        local values = options.Values or {}
        local multi = options.Multi == true
        local hasText = options.Text ~= nil or not options.Compact
        local top = hasText and 13 or 0
        local row = self:_row(top + 20 + 5)
        if hasText then
            label(row, options.Text or id, 14, { Size = UDim2.new(1, 0, 0, 10) })
        end
        local outer, inner, edge = box(row, UDim2.new(1, -4, 0, 20), UDim2.fromOffset(0, top))
        gradient(inner)
        local current = label(inner, '', 14, {
            Position = UDim2.fromOffset(5, 0), Size = UDim2.new(1, -24, 1, 0),
            TextTruncate = Enum.TextTruncate.AtEnd,
        })
        local arrow = label(inner, '>', 14, {
            Position = UDim2.new(1, -16, 0, 0), Size = UDim2.fromOffset(12, 18),
            TextXAlignment = Enum.TextXAlignment.Center,
        })
        local hit = make('TextButton', outer, {
            BackgroundTransparency = 1, Text = '', AutoButtonColor = false,
            Size = UDim2.fromScale(1, 1), ZIndex = 3,
        })
        hover(hit, edge)
        local widget = attachChanges({
            Type = 'Dropdown', Value = multi and {} or nil, Values = values, Multi = multi,
            Callback = options.Callback, Instance = row,
        })
        local function valid(v)
            for _, option in ipairs(values) do
                if option == v then return true end
            end
            return false
        end
        function widget:SetValues(newValues)
            values = type(newValues) == 'table' and newValues or {}
            self.Values = values
            self:SetValue(multi and {} or values[1])
        end
        function widget:SetValue(v)
            if multi then
                local chosen = {}
                if type(v) == 'table' then
                    for key, chosenValue in pairs(v) do
                        if type(key) == 'number' then
                            if valid(chosenValue) then chosen[chosenValue] = true end
                        elseif chosenValue == true and valid(key) then
                            chosen[key] = true
                        end
                    end
                end
                local names = {}
                for _, choice in ipairs(values) do
                    if chosen[choice] then table.insert(names, tostring(choice)) end
                end
                current.Text = #names > 0 and table.concat(names, ', ') or '--'
                eventValue(self, chosen)
            else
                if not valid(v) then
                    v = values[tonumber(v) or 1] or values[1]
                end
                current.Text = v ~= nil and tostring(v) or '--'
                if self.Value ~= v then eventValue(self, v) end
            end
        end
        widget:SetValue(options.Default or (multi and {} or values[1]))
    
        local ITEM = 20
        track(hit.Activated, function()
            if Library._popup and Library._popup:GetAttribute('Owner') == id then clearPopup(); return end
            local n = #values
            local height = math.min(n, 8) * ITEM + 2
            local popup = openPopup(inner, math.max(80, inner.AbsoluteSize.X / Library.Window.Scale.Scale), math.max(height, ITEM + 2))
            popup:SetAttribute('Owner', id)
            arrow.Text = 'v'
            popup.Destroying:Connect(function() if arrow.Parent then arrow.Text = '>' end end)
            local list = make('ScrollingFrame', popup, {
                BackgroundTransparency = 1, BorderSizePixel = 0,
                Position = UDim2.fromOffset(1, 1), Size = UDim2.new(1, -2, 1, -2),
                CanvasSize = UDim2.fromOffset(0, n * ITEM), ScrollBarThickness = n > 8 and 3 or 0,
                ScrollBarImageColor3 = T.Accent, ScrollingDirection = Enum.ScrollingDirection.Y,
            })
            make('UIListLayout', list, { SortOrder = Enum.SortOrder.LayoutOrder })
            local rows = {}
            local function paint()
                for choice, entry in pairs(rows) do
                    local selected = multi and widget.Value[choice] == true or (not multi and widget.Value == choice)
                    entry.TextColor3 = selected and T.Accent or T.Font
                end
            end
            for i, choice in ipairs(values) do
                local item = make('TextButton', list, {
                    LayoutOrder = i, BackgroundColor3 = T.Background, BackgroundTransparency = 1,
                    BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, ITEM), Text = '', AutoButtonColor = false,
                })
                local entry = label(item, tostring(choice), 14, {
                    Position = UDim2.fromOffset(6, 0), Size = UDim2.new(1, -8, 1, 0),
                    TextTruncate = Enum.TextTruncate.AtEnd,
                })
                rows[choice] = entry
                item.MouseEnter:Connect(function() item.BackgroundTransparency = 0.4 end)
                item.MouseLeave:Connect(function() item.BackgroundTransparency = 1 end)
                item.Activated:Connect(function()
                    if multi then
                        local nextValues = {}
                        for key, selected in pairs(widget.Value) do
                            if selected then nextValues[key] = true end
                        end
                        nextValues[choice] = not nextValues[choice] or nil
                        widget:SetValue(nextValues)
                        paint()
                    else
                        widget:SetValue(choice)
                        clearPopup()
                    end
                end)
            end
            paint()
        end)
        Library.Options[id] = widget
        return widget
    end
    
    function GroupMethods:AddInput(id, options)
        options = options or {}
        id = tostring(id)
        local row = self:_row(15 + 20 + 5)
        label(row, options.Text or id, 14, { Size = UDim2.new(1, 0, 0, 15) })
        local outer, inner, edge = box(row, UDim2.new(1, -4, 0, 20), UDim2.fromOffset(0, 15))
        gradient(inner)
        local field = make('TextBox', inner, {
            BackgroundTransparency = 1, BorderSizePixel = 0,
            Position = UDim2.fromOffset(5, 0), Size = UDim2.new(1, -10, 1, 0),
            Font = FONT, TextSize = 14, TextColor3 = T.Font,
            PlaceholderText = tostring(options.Placeholder or ''),
            PlaceholderColor3 = Color3.fromRGB(190, 190, 190),
            Text = tostring(options.Default or ''), ClearTextOnFocus = false,
            TextXAlignment = Enum.TextXAlignment.Left, ClipsDescendants = true,
        })
        make('UIStroke', field, {
            Color = BLACK, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
        })
        hover(outer, edge)
        track(field.Focused, function() edge.Color = T.Accent end)
        local widget = attachChanges({
            Type = 'Input', Value = field.Text, Callback = options.Callback, Instance = row,
        })
        function widget:SetValue(v)
            v = tostring(v or '')
            if options.MaxLength and #v > options.MaxLength then v = string.sub(v, 1, options.MaxLength) end
            if options.Numeric and v ~= '' and not tonumber(v) then v = self.Value end
            field.Text = v
            if self.Value ~= v then eventValue(self, v) end
        end
        track(field.FocusLost, function(enterPressed)
            edge.Color = T.Outline
            if options.Finished and not enterPressed then return end
            widget:SetValue(field.Text)
        end)
        Library.Options[id] = widget
        return widget
    end
    
    local HUE_SEQUENCE = (function()
        local keys = {}
        for i = 0, 6 do
            table.insert(keys, ColorSequenceKeypoint.new(i / 6, Color3.fromHSV((i % 6) / 6, 1, 1)))
        end
        return ColorSequence.new(keys)
    end)()
    
    function GroupMethods:AddColorPicker(id, options)
        options = options or {}
        id = tostring(id)
        local row = self:_row(20)
        local color = typeof(options.Default) == 'Color3' and options.Default or T.Accent
        label(row, options.Text or id, 14, { Size = UDim2.new(1, -36, 0, 13) })
        local swatchOuter = make('Frame', row, {
            BackgroundTransparency = 1, BorderSizePixel = 0,
            Position = UDim2.new(1, -32, 0, 0), Size = UDim2.fromOffset(28, 14),
        })
        stroke(swatchOuter, BLACK)
        local swatch = make('Frame', swatchOuter, {
            BackgroundColor3 = color, BorderSizePixel = 0,
            Position = UDim2.fromOffset(1, 1), Size = UDim2.new(1, -2, 1, -2),
        })
        local swatchEdge = stroke(swatch, darker(color))
        local hit = make('TextButton', row, {
            BackgroundTransparency = 1, Text = '', AutoButtonColor = false,
            Position = UDim2.new(1, -40, 0, -3), Size = UDim2.fromOffset(40, 20), ZIndex = 3,
        })
        local widget = attachChanges({
            Type = 'ColorPicker', Value = color, Callback = options.Callback, Instance = row,
            Title = type(options.Title) == 'string' and options.Title or (options.Text or 'Color picker'),
        })
        local refreshPopup
        function widget:SetValue(v)
            if typeof(v) ~= 'Color3' then return end
            swatch.BackgroundColor3 = v
            swatchEdge.Color = darker(v)
            if refreshPopup then refreshPopup(v) end
            if self.Value ~= v then eventValue(self, v) end
        end
        function widget:SetValueRGB(v) self:SetValue(v) end
    
        track(hit.Activated, function()
            if Library._popup and Library._popup:GetAttribute('Owner') == id then clearPopup(); return end
            local popup = openPopup(swatchOuter, 230, 254)
            popup:SetAttribute('Owner', id)
            make('Frame', popup, {
                BackgroundColor3 = T.Accent, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 2),
            })
            label(popup, widget.Title, 14, { Position = UDim2.fromOffset(6, 4), Size = UDim2.new(1, -12, 0, 16) })
            local h, s, v = widget.Value:ToHSV()
    
            local mapOuter, mapInner = box(popup, UDim2.fromOffset(200, 200), UDim2.fromOffset(6, 24), Color3.fromHSV(h, 1, 1))
            mapInner.BackgroundTransparency = 0
            local white = make('Frame', mapInner, { BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, Size = UDim2.fromScale(1, 1) })
            make('UIGradient', white, { Transparency = NumberSequence.new(0, 1) })
            local black = make('Frame', mapInner, { BackgroundColor3 = BLACK, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1) })
            make('UIGradient', black, { Rotation = 90, Transparency = NumberSequence.new(1, 0) })
            local cursor = make('Frame', mapInner, {
                AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1,
                Size = UDim2.fromOffset(6, 6), ZIndex = 3,
            })
            stroke(cursor, Color3.new(1, 1, 1))
    
            local hueOuter, hueInner = box(popup, UDim2.fromOffset(14, 200), UDim2.fromOffset(212, 24), Color3.new(1, 1, 1))
            hueInner.BackgroundTransparency = 0
            make('UIGradient', hueInner, { Rotation = 90, Color = HUE_SEQUENCE })
            local hueCursor = make('Frame', hueInner, {
                AnchorPoint = Vector2.new(0, 0.5), BackgroundColor3 = Color3.new(1, 1, 1),
                BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 2), ZIndex = 3,
            })
            stroke(hueCursor, BLACK)
    
            local _, hexInner = box(popup, UDim2.fromOffset(105, 20), UDim2.fromOffset(6, 230))
            local hexBox = make('TextBox', hexInner, {
                BackgroundTransparency = 1, Size = UDim2.new(1, -8, 1, 0), Position = UDim2.fromOffset(4, 0),
                Font = FONT, TextSize = 14, TextColor3 = T.Font, ClearTextOnFocus = false,
                TextXAlignment = Enum.TextXAlignment.Left, Text = '',
            })
            local _, rgbInner = box(popup, UDim2.fromOffset(107, 20), UDim2.fromOffset(117, 230))
            local rgbBox = make('TextBox', rgbInner, {
                BackgroundTransparency = 1, Size = UDim2.new(1, -8, 1, 0), Position = UDim2.fromOffset(4, 0),
                Font = FONT, TextSize = 14, TextColor3 = T.Font, ClearTextOnFocus = false,
                TextXAlignment = Enum.TextXAlignment.Left, Text = '',
            })
    
            local function show()
                mapInner.BackgroundColor3 = Color3.fromHSV(h, 1, 1)
                cursor.Position = UDim2.fromScale(s, 1 - v)
                hueCursor.Position = UDim2.fromScale(0, h)
                local c = Color3.fromHSV(h, s, v)
                hexBox.Text = '#' .. c:ToHex()
                rgbBox.Text = string.format('%d, %d, %d', math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
            end
            local function commit()
                local c = Color3.fromHSV(h, s, v)
                show()
                local saved = refreshPopup
                refreshPopup = nil
                widget:SetValue(c)
                refreshPopup = saved
            end
            refreshPopup = function(c)
                h, s, v = c:ToHSV()
                show()
            end
            popup.Destroying:Connect(function() refreshPopup = nil end)
            show()
    
            local function mapMove(input)
                local p, size, at = screenPoint(input), mapInner.AbsoluteSize, mapInner.AbsolutePosition
                if size.X < 1 or size.Y < 1 then return end
                s = math.clamp((p.X - at.X) / size.X, 0, 1)
                v = 1 - math.clamp((p.Y - at.Y) / size.Y, 0, 1)
                commit()
            end
            local function hueMove(input)
                local p, size, at = screenPoint(input), hueInner.AbsoluteSize, hueInner.AbsolutePosition
                if size.Y < 1 then return end
                h = math.clamp((p.Y - at.Y) / size.Y, 0, 0.9999)
                commit()
            end
            mapOuter.Active, hueOuter.Active = true, true
            mapOuter.InputBegan:Connect(function(input) if isPress(input) then beginDrag(input, mapMove) end end)
            hueOuter.InputBegan:Connect(function(input) if isPress(input) then beginDrag(input, hueMove) end end)
            hexBox.FocusLost:Connect(function()
                local ok, c = pcall(Color3.fromHex, (string.gsub(hexBox.Text, '#', '')))
                if ok and typeof(c) == 'Color3' then h, s, v = c:ToHSV(); commit() else show() end
            end)
            rgbBox.FocusLost:Connect(function()
                local r, g, b = string.match(rgbBox.Text, '^%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*$')
                if r then
                    local c = Color3.fromRGB(math.clamp(tonumber(r), 0, 255), math.clamp(tonumber(g), 0, 255), math.clamp(tonumber(b), 0, 255))
                    h, s, v = c:ToHSV()
                    commit()
                else
                    show()
                end
            end)
        end)
        Library.Options[id] = widget
        return widget
    end
    
    ---------------------------------------------------------------------------------------------------
    -- tabs and groupboxes
    
    local function createGroup(tab, side, name)
        local column = side == 'Right' and tab.Right or tab.Left
        tab._groups = tab._groups + 1
        local outer = make('Frame', column, {
            Name = tostring(name), LayoutOrder = tab._groups,
            BackgroundColor3 = T.Background, BackgroundTransparency = G.Group, BorderSizePixel = 0,
            Size = UDim2.new(1, -2, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        })
        stroke(outer, T.Outline)
        make('UIPadding', outer, { PaddingBottom = UDim.new(0, 4) })
        -- top edge as measured in UE: outline, black, 1 px accent
        make('Frame', outer, {
            Name = 'Edge', BackgroundColor3 = BLACK, BorderSizePixel = 0,
            Size = UDim2.new(1, 0, 0, 1), ZIndex = 2,
        })
        make('Frame', outer, {
            Name = 'Highlight', BackgroundColor3 = T.Accent, BorderSizePixel = 0,
            Position = UDim2.fromOffset(0, 1), Size = UDim2.new(1, 0, 0, 1), ZIndex = 2,
        })
        label(outer, name, 14, {
            Position = UDim2.fromOffset(4, 2), Size = UDim2.new(1, -8, 0, 18),
            TextXAlignment = Enum.TextXAlignment.Center,
        })
        local body = make('Frame', outer, {
            Name = 'Controls', BackgroundTransparency = 1, BorderSizePixel = 0,
            Position = UDim2.fromOffset(4, 21), Size = UDim2.new(1, -8, 0, 0),
            AutomaticSize = Enum.AutomaticSize.Y,
        })
        make('UIListLayout', body, { SortOrder = Enum.SortOrder.LayoutOrder })
        return setmetatable({ Body = body, Instance = outer, Column = column, Name = tostring(name), _order = 0 },
            { __index = GroupMethods })
    end
    
    local function makeColumn(page, side)
        local column = make('ScrollingFrame', page, {
            Name = side, BackgroundTransparency = 1, BorderSizePixel = 0,
            Position = side == 'Left' and UDim2.fromOffset(7, 7) or UDim2.new(0.5, 5, 0, 7),
            Size = UDim2.new(0.5, -10, 1, -14),
            CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
            ScrollingDirection = Enum.ScrollingDirection.Y, ScrollBarThickness = 0,
            TopImage = '', BottomImage = '', ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
        })
        make('UIListLayout', column, {
            SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8),
            HorizontalAlignment = Enum.HorizontalAlignment.Center,
        })
        make('UIPadding', column, {
            PaddingTop = UDim.new(0, 1), PaddingBottom = UDim.new(0, 4),
        })
        return column
    end
    
    local WindowMethods = {}
    
    function WindowMethods:AddTab(info)
        local name = type(info) == 'table' and (info.Title or info.Name or 'tab') or info
        name = tostring(name or 'tab')
        for _, existing in ipairs(self.Tabs) do
            if existing.Name == name then return existing end
        end
        local width = textWidth(name, 16) + 12
        local button = make('TextButton', self.TabsBar, {
            Name = name .. '_Tab', LayoutOrder = #self.Tabs + 1,
            BackgroundColor3 = T.Background, BackgroundTransparency = G.Tab, BorderSizePixel = 0,
            Size = UDim2.fromOffset(width, 21), Text = '', AutoButtonColor = false,
        })
        stroke(button, T.Outline)
        local text = label(button, name, 16, {
            Size = UDim2.new(1, 0, 1, -1), TextXAlignment = Enum.TextXAlignment.Center,
        })
        -- top edge as measured in UE: outline, black, and a 1 px accent line on the active tab
        make('Frame', button, {
            Name = 'Edge', BackgroundColor3 = BLACK, BorderSizePixel = 0,
            Size = UDim2.new(1, 0, 0, 1), ZIndex = 2,
        })
        local blocker = make('Frame', button, {
            Name = 'ActiveLine', BackgroundColor3 = T.Accent, BorderSizePixel = 0,
            Position = UDim2.fromOffset(0, 1), Size = UDim2.new(1, 0, 0, 1),
            Visible = false, ZIndex = 2,
        })
        local page = make('Frame', self.Pages, {
            Name = name .. '_Page', BackgroundTransparency = 1, BorderSizePixel = 0,
            Size = UDim2.fromScale(1, 1), Visible = false,
        })
        local tab = {
            Name = name, Button = button, Underline = blocker, Label = text,
            Page = page, ParentWindow = self, _groups = 0,
            Left = makeColumn(page, 'Left'), Right = makeColumn(page, 'Right'),
        }
        function tab:AddLeftGroupbox(title) return createGroup(self, 'Left', title) end
        function tab:AddRightGroupbox(title) return createGroup(self, 'Right', title) end
        function tab:AddGroupbox(info)
            info = type(info) == 'table' and info or { Name = tostring(info) }
            return createGroup(self, info.Side == 2 and 'Right' or (info.Side == 'Right' and 'Right' or 'Left'), info.Name or 'Groupbox')
        end
        function tab:ShowTab() self.ParentWindow:ShowTab(self) end
        table.insert(self.Tabs, tab)
        track(button.Activated, function() self:ShowTab(tab) end)
        if #self.Tabs == 1 then self:ShowTab(tab) end
        return tab
    end
    
    function WindowMethods:ShowTab(selected)
        if type(selected) == 'string' then
            for _, tab in ipairs(self.Tabs) do
                if tab.Name == selected then selected = tab; break end
            end
        end
        if type(selected) ~= 'table' then return end
        clearPopup()
        for _, tab in ipairs(self.Tabs) do
            local active = tab == selected
            tab.Page.Visible = active
            tab.Underline.Visible = active
            tab.Button.BackgroundTransparency = active and G.TabActive or G.Tab
            tab.Label.TextColor3 = T.Font
        end
        self.ActiveTab = selected
    end
    
    function WindowMethods:SetVisible(visible)
        clearPopup()
        if Drag.input then endDrag() end
        self.Holder.Visible = not not visible
    end
    function WindowMethods:Toggle()
        self:SetVisible(not self.Holder.Visible)
    end
    function WindowMethods:SetTitle(_)
        -- v1 behaviour: the title is fixed; use SetWindowTitle to change it.
        self.Title.Text = CONFIG.Title
    end
    function WindowMethods:SetWindowTitle(value)
        self.Title.Text = tostring(value or '')
    end
    
    ---------------------------------------------------------------------------------------------------
    -- wallpaper: download once, cache on disk, load with getcustomasset, animate
    
    local JPEG_MAGIC, PNG_MAGIC = '\255\216\255', '\137PNG'
    
    local function httpGet(url)
        local requester = (type(request) == 'function' and request)
            or (type(http_request) == 'function' and http_request)
            or (type(syn) == 'table' and type(syn.request) == 'function' and syn.request)
        if requester then
            local ok, response = pcall(requester, { Url = url, Method = 'GET' })
            if not ok then return nil, tostring(response) end
            if type(response) ~= 'table' or response.StatusCode ~= 200 then
                return nil, 'HTTP ' .. tostring(type(response) == 'table' and response.StatusCode or response)
            end
            return response.Body
        end
        local ok, body = pcall(function() return game:HttpGet(url) end)
        if not ok then return nil, tostring(body) end
        return body
    end
    
    -- Returns an rbxasset:// content id or nil, reason.
    local function cachedAsset(spec)
        if type(getcustomasset) ~= 'function' or type(writefile) ~= 'function'
            or type(readfile) ~= 'function' or type(isfile) ~= 'function' then
            return nil, 'executor has no getcustomasset/file API'
        end
        local function valid(data)
            if type(data) ~= 'string' then return false end
            if spec.Bytes and #data ~= spec.Bytes then return false end
            local head = string.sub(data, 1, 4)
            return string.sub(head, 1, 3) == JPEG_MAGIC or head == PNG_MAGIC
        end
        local okCached, cached = pcall(function() return isfile(spec.File) and readfile(spec.File) end)
        if not (okCached and valid(cached)) then
            local body, err = httpGet(spec.Url)
            if not body then return nil, 'download failed: ' .. tostring(err) end
            if not valid(body) then
                return nil, string.format('unexpected file (%d bytes, want %s)', #body, tostring(spec.Bytes))
            end
            local folder = string.match(spec.File, '^(.*)/[^/]+$')
            if folder and type(isfolder) == 'function' and type(makefolder) == 'function' and not isfolder(folder) then
                pcall(makefolder, folder)
            end
            local okWrite, writeErr = pcall(writefile, spec.File, body)
            if not okWrite then return nil, 'writefile failed: ' .. tostring(writeErr) end
        end
        local okAsset, asset = pcall(getcustomasset, spec.File)
        if not okAsset or type(asset) ~= 'string' or asset == '' then
            return nil, 'getcustomasset failed: ' .. tostring(asset)
        end
        return asset
    end
    
    local function createBackdrop(window, inner)
        local spec = CONFIG.Background
        local motion = spec.Motion
        local backdrop = make('Frame', inner, {
            Name = 'Backdrop', BackgroundTransparency = 1, BorderSizePixel = 0,
            Size = UDim2.fromScale(1, 1), ClipsDescendants = true, ZIndex = 0,
        })
        local wall = make('ImageLabel', backdrop, {
            Name = 'OneXyozWallpaper', BackgroundTransparency = 1, BorderSizePixel = 0,
            -- 0.999, not 1: a fully transparent image is not fetched until it becomes visible.
            Image = '', ImageTransparency = 0.999, ScaleType = Enum.ScaleType.Stretch,
            Size = UDim2.fromScale(1, 1),
        })
        local glow = make('ImageLabel', wall, {
            Name = 'Glow', BackgroundTransparency = 1, BorderSizePixel = 0,
            AnchorPoint = Vector2.new(0.5, 0.5), Image = '', ImageTransparency = 0.999,
            ImageColor3 = spec.Glow.Color,
            Position = UDim2.fromScale(spec.Glow.At.X, spec.Glow.At.Y),
            Size = UDim2.fromScale(spec.Glow.Size, spec.Glow.Size * spec.Pixels.X / spec.Pixels.Y),
        })
        local snowLayer = make('Frame', backdrop, {
            Name = 'Snow', BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1),
            Visible = false,
        })
        local scrim = make('Frame', backdrop, {
            Name = 'Scrim', BackgroundColor3 = BLACK, BackgroundTransparency = 0, BorderSizePixel = 0,
            Size = UDim2.fromScale(1, 1), Visible = false,
        })
        make('UIGradient', scrim, {
            Rotation = 90,
            Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(0.09, 0.80),
                NumberSequenceKeypoint.new(0.5, 0.88), NumberSequenceKeypoint.new(1, 0.62),
            }),
        })
    
        local flakes = {}
        local rng = Random.new()
        local sizeRange = typeof(motion.SnowSize) == 'Vector2' and motion.SnowSize or Vector2.new(2.5, 6.5)
        for i = 1, math.clamp(math.floor(tonumber(motion.Snow) or 0), 0, 500) do
            local depth = rng:NextNumber()
            local size = sizeRange.X + depth * (sizeRange.Y - sizeRange.X)
            local flake = make('Frame', snowLayer, {
                BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0,
                BackgroundTransparency = 0.45 - depth * 0.35, AnchorPoint = Vector2.new(0.5, 0.5),
                Size = UDim2.fromOffset(size, size),
            })
            make('UICorner', flake, { CornerRadius = UDim.new(1, 0) })
            flakes[i] = {
                frame = flake, x = rng:NextNumber(), y = rng:NextNumber(),
                speed = 0.035 + depth * 0.075, sway = 0.004 + depth * 0.010,
                freq = 0.4 + rng:NextNumber() * 0.8, phase = rng:NextNumber() * math.pi * 2,
            }
        end
    
        local cameraMoves = motion.ZoomMax ~= motion.ZoomMin or motion.Pan ~= 0 or motion.Parallax ~= 0
        local state = { ready = false, t0 = os.clock(), px = 0, py = 0, touch = nil, touchAt = 0, connection = nil }
        window.Backdrop = state
    
        local function layout(t, dt)
            local cw, ch = window.W - 2, window.H - 2
            local pixels = spec.Pixels
            local cover = math.max(cw / pixels.X, ch / pixels.Y)
            local zoom = 1
            local panX, panY = 0, 0
            if Library.MotionEnabled then
                local k = 0.5 - 0.5 * math.cos(2 * math.pi * t / motion.ZoomPeriod)
                zoom = motion.ZoomMin + (motion.ZoomMax - motion.ZoomMin) * k
                panX = math.sin(2 * math.pi * t / motion.PanPeriod) * motion.Pan
                panY = math.cos(2 * math.pi * t / (motion.PanPeriod * 1.37)) * motion.Pan * 0.6
                -- parallax toward the pointer (mouse, or the last touch for a few seconds)
                local target
                if state.touch and os.clock() - state.touchAt < 4 then
                    target = state.touch
                elseif UIS.MouseEnabled then
                    target = UIS:GetMouseLocation() - GuiService:GetGuiInset()
                end
                local view = window.ScreenGui.AbsoluteSize
                local tx, ty = 0, 0
                if target and view.X > 0 and view.Y > 0 then
                    tx = math.clamp(target.X / view.X * 2 - 1, -1, 1) * motion.Parallax
                    ty = math.clamp(target.Y / view.Y * 2 - 1, -1, 1) * motion.Parallax
                end
                local a = 1 - math.exp(-(dt or 0) * 3)
                state.px = state.px + (tx - state.px) * a
                state.py = state.py + (ty - state.py) * a
            end
            local iw, ih = pixels.X * cover * zoom, pixels.Y * cover * zoom
            local fx = spec.Focus.X + panX + state.px
            local fy = spec.Focus.Y + panY + state.py
            local x = math.clamp(cw / 2 - fx * iw, cw - iw, 0)
            local y = math.clamp(ch / 2 - fy * ih, ch - ih, 0)
            wall.Size = UDim2.fromOffset(iw, ih)
            wall.Position = UDim2.fromOffset(x, y)
        end
        state.layout = layout
    
        local function step(dt)
            if Library._dead or not state.ready then return end
            if not window.Holder.Visible or not Library.MotionEnabled then return end
            local t = os.clock() - state.t0
            if cameraMoves then layout(t, dt) end
            if spec.Glow.Enabled then
                local flicker = math.sin(t * 7.3) * math.sin(t * 2.17 + 1.3) * 0.10 + math.sin(t * 13.1) * 0.03
                glow.ImageTransparency = math.clamp(0.50 + flicker, 0, 1)
            end
            if snowLayer.Visible then
                for _, f in ipairs(flakes) do
                    f.y = f.y + f.speed * dt
                    if f.y > 1.03 then
                        f.y = -0.03
                        f.x = rng:NextNumber()
                    end
                    f.frame.Position = UDim2.fromScale(f.x + math.sin(t * f.freq + f.phase) * f.sway * 4, f.y)
                end
            end
        end
        state.connection = RunService.RenderStepped:Connect(step)
        table.insert(Library._connections, state.connection)
        track(UIS.InputBegan, function(input)
            if input.UserInputType == Enum.UserInputType.Touch then
                state.touch, state.touchAt = screenPoint(input), os.clock()
            end
        end)
        track(UIS.InputChanged, function(input)
            if input.UserInputType == Enum.UserInputType.Touch then
                state.touch, state.touchAt = screenPoint(input), os.clock()
            end
        end)
    
        function state.apply()
            snowLayer.Visible = Library.MotionEnabled and #flakes > 0
            glow.Visible = spec.Glow.Enabled == true
            if not Library.MotionEnabled then
                glow.ImageTransparency = 0.5
                state.px, state.py = 0, 0
            end
            layout(os.clock() - state.t0, 0)
        end
    
        task.spawn(function()
            local asset, err = cachedAsset(spec)
            if Library._dead or not wall.Parent then return end
            if not asset then
                warn('[1xyoz UI] wallpaper unavailable (' .. tostring(err) .. '); using the plain theme')
                window.WallpaperError = err
                return
            end
            wall.Image = asset
            if spec.Glow.Enabled then
                local glowAsset = cachedAsset(spec.Glow)
                if glowAsset and glow.Parent then glow.Image = glowAsset end
            end
            local started = os.clock()
            while not wall.IsLoaded and os.clock() - started < 20 and not Library._dead and wall.Parent do
                task.wait(0.1)
            end
            if Library._dead or not wall.Parent then return end
            window.WallpaperLoaded = wall.IsLoaded
            window.WallpaperLoadSeconds = os.clock() - started
            scrim.Visible = true
            state.ready = true
            state.apply()
            TweenService:Create(wall, TweenInfo.new(0.6, Enum.EasingStyle.Quad), { ImageTransparency = 0 }):Play()
        end)
        return wall
    end
    
    ---------------------------------------------------------------------------------------------------
    -- window
    
    local function fitScreen(window)
        local screen = window.ScreenGui
        local view = screen.AbsoluteSize
        if view.X < 50 or view.Y < 50 then
            local camera = workspace.CurrentCamera
            view = camera and camera.ViewportSize or Vector2.new(1280, 720)
        end
        local sc = CONFIG.Scale
        local touchOnly = UIS.TouchEnabled and not UIS.KeyboardEnabled
        local maxScale = touchOnly and sc.TouchMax or sc.DesktopMax
        local size = CONFIG.Size
        local s = math.min(view.X * sc.FitX / size.X, view.Y * sc.FitY / size.Y)
        s = math.clamp(s, sc.Min, maxScale)
        window.W = math.floor(math.min(size.X, view.X * sc.FitX / s))
        window.H = math.floor(math.min(size.Y, view.Y * sc.FitY / s))
        window.Holder.Size = UDim2.fromOffset(window.W, window.H)
        window.Scale.Scale = s
        window.OverlayScale.Scale = s
        window.Overlay.Size = UDim2.fromOffset(view.X / s, view.Y / s)
        -- keep the title bar reachable after a resize
        local maxX = math.max(0, view.X / 2 + window.W * s / 2 - 60)
        local maxY = math.max(0, view.Y / 2 - 10)
        window.Offset = Vector2.new(math.clamp(window.Offset.X, -maxX, maxX), math.clamp(window.Offset.Y, -maxY, maxY))
        if window.Holder.Parent == screen then
            window.Holder.Position = UDim2.new(0.5, window.Offset.X, 0.5, window.Offset.Y)
        end
        if window.Backdrop and window.Backdrop.ready then window.Backdrop.layout(os.clock() - window.Backdrop.t0, 0) end
    end
    
    function Library:CreateWindow(_)
        assert(not self._dead, '[1xyoz UI] Library was unloaded')
        if self.Window and self.Window.Holder and self.Window.Holder.Parent then
            self.Window:SetVisible(true)
            return self.Window
        end
        local screen = make('ScreenGui', nil, {
            Name = 'OneXyozStandaloneUI', ResetOnSpawn = false, IgnoreGuiInset = true,
            ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 1000, Enabled = true,
        })
        pcall(function() screen.ScreenInsets = Enum.ScreenInsets.None end)
        if type(protectgui) == 'function' then pcall(protectgui, screen) end
        local okParent, parentErr = pcall(function() screen.Parent = rootParent() end)
        if not okParent or not screen.Parent then
            local fallbackOK = pcall(function() screen.Parent = LocalPlayer:WaitForChild('PlayerGui', 10) end)
            assert(fallbackOK and screen.Parent, '[1xyoz UI] ScreenGui parenting failed: ' .. tostring(parentErr))
        end
        self.ScreenGui = screen
    
        local size = CONFIG.Size
        local holder = make('Frame', screen, {
            Name = 'OneXyozWindow', AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(size.X, size.Y),
            BackgroundTransparency = 1, BorderSizePixel = 0, Visible = true, ZIndex = 1, Active = true,
        })
        stroke(holder, BLACK)
        local fitScale = make('UIScale', holder, { Scale = 1 })
        local inner = make('Frame', holder, {
            Name = 'Inner', BackgroundColor3 = T.Main, BorderSizePixel = 0,
            Position = UDim2.fromOffset(1, 1), Size = UDim2.new(1, -2, 1, -2), ClipsDescendants = true,
        })
        stroke(inner, T.Outline)
    
        local title = label(inner, CONFIG.Title, 16, {
            Name = 'Title', Size = UDim2.new(1, 0, 0, 25), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 2,
        })
        local version = label(inner, CONFIG.Version, 14, {
            Name = 'Version', Position = UDim2.fromOffset(-8, 0), Size = UDim2.new(1, 0, 0, 25),
            TextXAlignment = Enum.TextXAlignment.Right, RichText = true, ZIndex = 2,
        })
        local dragBar = make('Frame', inner, {
            Name = 'DragBar', BackgroundTransparency = 1, BorderSizePixel = 0,
            Size = UDim2.new(1, 0, 0, 25), Active = true, ZIndex = 3,
        })
    
        local section = make('Frame', inner, {
            Name = 'MainSection', BackgroundColor3 = T.Background, BackgroundTransparency = G.Section,
            BorderSizePixel = 0, Position = UDim2.fromOffset(8, 25), Size = UDim2.new(1, -16, 1, -33), ZIndex = 2,
        })
        stroke(section, T.Outline)
        local tabBar = make('ScrollingFrame', section, {
            Name = 'TabBar', BackgroundTransparency = 1, BorderSizePixel = 0,
            Position = UDim2.fromOffset(8, 7), Size = UDim2.new(1, -16, 0, 23), ZIndex = 3,
            CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.X,
            ScrollingDirection = Enum.ScrollingDirection.X, ScrollBarThickness = 0,
            ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
        })
        make('UIListLayout', tabBar, {
            FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder,
            Padding = UDim.new(0, 0),
        })
        make('UIPadding', tabBar, {
            PaddingLeft = UDim.new(0, 1), PaddingRight = UDim.new(0, 1), PaddingTop = UDim.new(0, 1),
        })
        local container = make('Frame', section, {
            Name = 'TabContainer', BackgroundColor3 = T.Main, BackgroundTransparency = G.Container,
            BorderSizePixel = 0, Position = UDim2.fromOffset(8, 30), Size = UDim2.new(1, -16, 1, -38), ZIndex = 2,
        })
        stroke(container, T.Outline)
    
        -- popup layer (same scale as the window) and the click-away catcher behind popups
        local overlay = make('Frame', screen, {
            Name = 'Overlay', BackgroundTransparency = 1, BorderSizePixel = 0,
            Position = UDim2.new(), Size = UDim2.fromScale(1, 1), ZIndex = 50,
        })
        local overlayScale = make('UIScale', overlay, { Scale = 1 })
        local catcher = make('TextButton', overlay, {
            Name = 'PopupCatcher', BackgroundTransparency = 1, Text = '', AutoButtonColor = false,
            Size = UDim2.fromScale(1, 1), Visible = false, ZIndex = 1,
        })
    
        local tb = CONFIG.ToggleButton
        local toggle = make('TextButton', screen, {
            Name = 'ToggleUI', Position = tb.Position, Size = UDim2.fromOffset(tb.Size.X, tb.Size.Y),
            BackgroundTransparency = 1, BorderSizePixel = 0, Text = '', AutoButtonColor = false,
            ZIndex = 60, Active = true,
        })
        stroke(toggle, BLACK)
        local toggleInner = make('Frame', toggle, {
            BackgroundColor3 = T.Background, BorderSizePixel = 0,
            Position = UDim2.fromOffset(1, 1), Size = UDim2.new(1, -2, 1, -2),
        })
        stroke(toggleInner, T.Accent)
        label(toggleInner, tb.Text, 14, { Position = UDim2.fromOffset(7, 0), Size = UDim2.new(1, -7, 1, 0) })
    
        local window = setmetatable({
            ScreenGui = screen, Holder = holder, Inner = inner, Scale = fitScale,
            Title = title, VersionLabel = version, TabsBar = tabBar, Pages = container, Section = section,
            Overlay = overlay, OverlayScale = overlayScale, PopupCatcher = catcher,
            ToggleButton = toggle, Tabs = {}, W = size.X, H = size.Y, Offset = Vector2.new(0, 0),
        }, { __index = WindowMethods })
        self.Window = window
        window.Wallpaper = createBackdrop(window, inner)
    
        track(catcher.Activated, clearPopup)
        track(toggle.Activated, function() window:Toggle() end)
    
        -- window drag by the title bar (mouse and touch). Skipped when a host script re-parented the
        -- holder to move it itself (BaseballHelper's drag anchor).
        track(dragBar.InputBegan, function(input)
            if not isPress(input) or holder.Parent ~= screen then return end
            local startPoint, startOffset = input.Position, window.Offset
            beginDrag(input, function(moved)
                local view = screen.AbsoluteSize
                local s = fitScale.Scale
                local maxX = math.max(0, view.X / 2 + window.W * s / 2 - 60)
                local maxY = math.max(0, view.Y / 2 - 10)
                local delta = moved.Position - startPoint
                window.Offset = Vector2.new(
                    math.clamp(startOffset.X + delta.X, -maxX, maxX),
                    math.clamp(startOffset.Y + delta.Y, -maxY, maxY))
                holder.Position = UDim2.new(0.5, window.Offset.X, 0.5, window.Offset.Y)
            end)
        end)
        track(UIS.InputChanged, function(input)
            local active = Drag.input
            if not active or not Drag.move then return end
            if input == active or (active.UserInputType == Enum.UserInputType.MouseButton1
                and input.UserInputType == Enum.UserInputType.MouseMovement) then
                Drag.move(input)
            end
        end)
        track(UIS.InputEnded, function(input)
            local active = Drag.input
            if active and (input == active or (active.UserInputType == Enum.UserInputType.MouseButton1
                and input.UserInputType == Enum.UserInputType.MouseButton1)) then
                endDrag()
            end
        end)
        track(UIS.InputBegan, function(input, processed)
            if processed or not Library.ToggleKeybind then return end
            if input.KeyCode == Library.ToggleKeybind then window:Toggle() end
        end)
    
        track(screen:GetPropertyChangedSignal('AbsoluteSize'), function()
            if not Library._dead then fitScreen(window) end
        end)
        local cameraConnection
        local function bindViewport()
            if cameraConnection then cameraConnection:Disconnect() end
            local camera = workspace.CurrentCamera
            if camera then
                cameraConnection = camera:GetPropertyChangedSignal('ViewportSize'):Connect(function()
                    if not Library._dead then fitScreen(window) end
                end)
            end
            if not Library._dead then fitScreen(window) end
        end
        track(workspace:GetPropertyChangedSignal('CurrentCamera'), bindViewport)
        table.insert(self._connections, { Disconnect = function()
            if cameraConnection then cameraConnection:Disconnect() end
        end })
        bindViewport()
        task.defer(function()
            if not Library._dead and holder.Parent then fitScreen(window) end
        end)
        return window
    end
    
    function Library:Toggle()
        if self.Window then self.Window:Toggle() end
    end
    
    function Library:SetMotion(enabled)
        self.MotionEnabled = enabled == true
        local window = self.Window
        if window and window.Backdrop and window.Backdrop.ready then window.Backdrop.apply() end
    end
    
    function Library:Unload()
        if self._dead then return end
        self._dead = true
        clearPopup()
        Drag.input, Drag.move, Drag.finish = nil, nil, nil
        for _, connection in ipairs(self._connections) do
            pcall(function() connection:Disconnect() end)
        end
        table.clear(self._connections)
        if self.ScreenGui then
            self.ScreenGui:Destroy()
            self.ScreenGui = nil
        end
        self.Window = nil
        table.clear(self.Options)
        table.clear(self.Toggles)
        if ENV.OneXyozUILibrary == self then ENV.OneXyozUILibrary = nil end
    end
    
    -- Auto-start (v1 behaviour): loading the library alone shows a window with an empty 'main' tab.
    Library:CreateWindow():AddTab('main')
    return Library
    
end
local previousOptions=ENV.OneXyozUIOptions
ENV.OneXyozUIOptions={Title='1xyoz | Hydra',Version='v1.1',
    Font=Enum.Font.Code,Theme={Accent=Color3.fromRGB(112,174,232)},
    Background={Motion={Snow=90,Enabled=App.Config.Motion}}}
Library=createLibrary()
ENV.OneXyozUIOptions=previousOptions
Window=Library:CreateWindow()
local Main=Window:AddTab('main')
Main.Label.Text='main'
local Control=Main:AddLeftGroupbox('파밍')
Toggle=Control:AddToggle('HydraEnabled',{Text='auto farm',Default=false,Callback=function(v) if v then App:Start() elseif App.Running then App:Stop() end end})
Control:AddButton('정지',function() App:Stop() end)
Control:AddButton('현재 서버만 스캔',function()
    local a=scan();log('수동 스캔: '..#a..'개')
    if not App.Running then status('스캔 완료','히드라 상자 '..#a..'개') end
end)
Control:AddToggle('StopAfter',{Text='상자 확인 후 정지',Default=App.Config.StopAfter,Callback=function(v) App.Config.StopAfter=v;saveConfig() end})
local Live=Main:AddRightGroupbox('상태')
Labels.State=Live:AddLabel('상태: 대기',true)
Labels.Detail=Live:AddLabel('',true)
Live:AddDivider()
Labels.Targets=Live:AddLabel('발견된 상자: 0')
Labels.Servers=Live:AddLabel('확인한 서버: 0')
Labels.Hops=Live:AddLabel('이동 시도: 0')
Labels.Attempts=Live:AddLabel('수집 시도: 0')
Labels.Removed=Live:AddLabel('접근 후 소멸: 0')
Labels.Elapsed=Live:AddLabel('실행 시간: 00:00:00')
local World=Main:AddLeftGroupbox('해역')
World:AddDropdown('TargetSea',{Text='탐색 해역',Values={'제2해역 (히드라)','현재 해역'},Default=App.Config.TargetSea,Callback=function(v) App.Config.TargetSea=v;saveConfig() end})
World:AddToggle('AutoSea',{Text='제2해역 자동 이동',Default=App.Config.AutoSea,Callback=function(v) App.Config.AutoSea=v;saveConfig() end})

local Settings=Window:AddTab('설정')
local Timing=Settings:AddLeftGroupbox('서버')
Timing:AddToggle('FastHop',{Text='빠른 이동',Default=App.Config.FastHop,Callback=function(v) App.Config.FastHop=v;saveConfig() end})
for _,s in ipairs({{'ScanWait','서버 확인 시간',5,60,'초'},{'HopDelay','최소 이동 간격',12,90,'초'},
    {'CollectTimeout','상자 수집 제한',5,45,'초'},{'MaxFailures','연속 실패 제한',2,15,'회'}}) do
    local key=s[1]
    Timing:AddSlider(key,{Text=s[2],Min=s[3],Max=s[4],Default=App.Config[key],Rounding=0,Suffix=s[5],Callback=function(v) App.Config[key]=v;saveConfig() end})
end
Timing:AddDropdown('Order',{Text='서버 선택',Values={'빈 서버','오래된 서버','무작위'},Default=App.Config.Order,Callback=function(v) App.Config.Order=v;saveConfig() end})
Timing:AddButton('방문 기록 초기화',function() if App.Running then log('정지 후 기록을 초기화하세요.');return end;App.Seen={[game.JobId]=os.time()};persist(false);log('방문 기록 초기화') end)
local Move=Settings:AddRightGroupbox('이동 / 화면')
Move:AddDropdown('MoveMode',{Text='이동 방식',Values={'teleport','tween'},Default=App.Config.MoveMode,Callback=function(v) App.Config.MoveMode=v;saveConfig() end})
Move:AddSlider('MoveSpeed',{Text='tween 속도',Min=100,Max=1200,Default=App.Config.MoveSpeed,Rounding=0,Callback=function(v) App.Config.MoveSpeed=v;saveConfig() end})
Move:AddToggle('Motion',{Text='배경 눈 효과',Default=App.Config.Motion,Callback=function(v) App.Config.Motion=v;Library:SetMotion(v);saveConfig() end})
Move:AddButton('unload',function() App:Destroy() end)
local LogTab=Window:AddTab('기록')
local LogBox=LogTab:AddLeftGroupbox('로그')
for i=1,12 do LogLabels[i]=LogBox:AddLabel('',true) end
local Info=LogTab:AddRightGroupbox('도구')
Info:AddButton('로그 복사',function() if setclipboard then setclipboard(table.concat(App.Logs,'\n'));log('로그 복사 완료') end end)
Info:AddButton('서버 ID 복사',function() if setclipboard then setclipboard(game.JobId);log('서버 ID 복사 완료') end end)
Window:ShowTab(Main)
Library:SetMotion(App.Config.Motion)
App.Library,App.Window=Library,Window
track(TS.TeleportInitFailed,function(p,result,message)
    if p==Player and App.Running then App.TeleportError=tostring(result)..': '..tostring(message) end
end)
track(Player.OnTeleport,function(state)
    if state==Enum.TeleportState.InProgress then App.Teleporting=true end
end)
track(Library.ScreenGui.Destroying,function() if App.Alive then App:Destroy() end end)
task.spawn(function()
    while App.Alive do
        for _,key in ipairs({'Servers','Hops','Attempts','Removed'}) do
            local names={Servers='확인한 서버',Hops='이동 시도',Attempts='수집 시도',Removed='접근 후 소멸'}
            setLabel(key,names[key]..': '..App.Stats[key])
        end
        local sec=math.max(0,os.time()-App.Started)
        setLabel('Elapsed',string.format('실행 시간: %02d:%02d:%02d',math.floor(sec/3600),math.floor(sec/60)%60,sec%60))
        task.wait(1)
    end
end)
scan();persist(false)
if shouldResume then task.defer(function() if App.Alive then Toggle:SetValue(true) end end) end
return App

]========]
if type(writefile)=='function' and type(makefolder)=='function' then
    local ok,err=pcall(function()
        if not isfolder or not isfolder('1xyoz-hydra') then makefolder('1xyoz-hydra') end
        writefile('1xyoz-hydra/HydraFarm.lua',payload)
    end)
    if not ok then warn('[Hydra install] '..tostring(err)) end
end
local chunk,err=loadstring(payload,'1xyoz Hydra Farm')
assert(chunk,err)
return chunk()
