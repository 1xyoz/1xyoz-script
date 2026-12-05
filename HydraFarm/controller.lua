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
    -- EMBED_UI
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
