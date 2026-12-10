-- Run from this directory with: texlua test_startup.lua (Lua 5.3).
-- These are loader mocks, not a Roblox rendering or Luau compatibility test.
local function read(path)
    local file = assert(io.open(path, 'rb'))
    local contents = file:read('*a')
    file:close()
    return contents
end
local controller, artifact = read('controller.lua'), read('UniversalHub.lua')
local first = assert(controller:find('local function createLibrary()', 1, true))
local last = assert(controller:find('\nLibrary = createLibrary()', first, true))
local factory = controller:sub(first, last - 1) .. '\nreturn createLibrary()'
local tests = 0
local function test(name, fn)
    fn()
    tests = tests + 1
    print('PASS ' .. name)
end
local function ui()
    return {CreateWindow=function() end, SetMotion=function() end,
        Unload=function(self) self.Unloaded=true end}
end
local function fixture(options)
    options = options or {}
    local previous = {Title='previous options'}
    local state = {Clock=0, Fallbacks=0, RemoteLoads=0, Warnings={}, App={}}
    local globals = {OneXyozUIOptions=previous}
    local environment = setmetatable({
        ENV=globals, App=state.App, Config={Motion=true}, Enum={Font={Code='Code'}},
        os={clock=function() return state.Clock end},
        task={spawn=function(fn)
            if options.Timeout then state.Pending=fn else fn() end
        end, wait=function(dt) state.Clock=state.Clock+dt end},
        game={HttpGet=function(_, url)
            assert(url=='https://raw.githubusercontent.com/1xyoz/1xyoz-ui/main/main.lua')
            if options.FetchError then error('network unavailable') end
            return options.Body or 'remote ui'
        end},
        warn=function(message) table.insert(state.Warnings, message) end,
        loadstring=function(body, name)
            assert(name=='1xyoz-ui/main.lua')
            if options.CompileError then return nil, 'invalid syntax' end
            return function()
                state.RemoteLoads=state.RemoteLoads+1
                state.Remote=ui()
                globals.OneXyozUILibrary=state.Remote
                if options.RuntimeError then error('UI init failed') end
                return options.Incompatible and {} or state.Remote
            end
        end,
        bundledLibrary=function()
            state.Fallbacks=state.Fallbacks+1
            if options.FallbackError then error('bundled UI init failed') end
            state.Bundled=ui()
            globals.OneXyozUILibrary=state.Bundled
            return state.Bundled
        end,
    }, {__index=_G})
    local ok, result = pcall(assert(load(factory, 'UI loader', 't', environment)))
    assert(globals.OneXyozUIOptions==previous, 'host UI options must be restored')
    return ok, result, state, globals
end
test('GitHub UI is preferred', function()
    local ok, result, state = fixture()
    assert(ok and result==state.Remote and state.Fallbacks==0)
    assert(state.App.UISource:find('1xyoz/1xyoz-ui/main/main.lua', 1, true))
end)
for _, options in ipairs({{FetchError=true}, {CompileError=true}, {Body='   '},
    {RuntimeError=true}, {Incompatible=true}}) do
    test('failed GitHub UI uses bundled UI: ' .. next(options), function()
        local ok, result, state = fixture(options)
        assert(ok and result==state.Bundled and state.Fallbacks==1)
        assert(#state.Warnings==1)
        if state.Remote then assert(state.Remote.Unloaded) end
    end)
end
test('timeout falls back; late download cannot open another UI', function()
    local ok, result, state = fixture({Timeout=true})
    assert(ok and result==state.Bundled and state.Clock>=8 and state.Clock<8.1)
    state.Pending()
    assert(state.RemoteLoads==0 and state.Fallbacks==1)
end)
test('both UI sources failing propagates a useful error', function()
    local ok, result = fixture({FetchError=true, FallbackError=true})
    assert(not ok and result:find('bundled UI init failed', 1, true))
end)

local payload = assert(artifact:match('local payload = %[%=+%[\n(.-)%]%=+%]'))
assert(load(payload, 'installed payload'))
local tailStart = assert(payload:find('\nend\nlocal env = ', 1, true))
local startupTail = payload:sub(tailStart)
test('installed payload reports startup failure and cleans up', function()
    local globals, notified, warnings, disconnected, unloaded = {}, false, 0, false, false
    local environment = setmetatable({
        getgenv=function() return globals end,
        warn=function() warnings=warnings+1 end,
        game={GetService=function(_, name)
            assert(name=='StarterGui')
            return {SetCore=function(_, method, data)
                assert(method=='SendNotification' and data.Title=='Universal Hub 로드 실패')
                notified=true
            end}
        end},
        failInit=function()
            globals.OneXyozUniversal={Alive=true, Connections={{Disconnect=function() disconnected=true end}}}
            globals.OneXyozUILibrary={Unload=function() unloaded=true end}
            error('test startup failure')
        end,
    }, {__index=_G})
    local chunk = assert(load('local function startHub() failInit()' .. startupTail,
        'failing startup', 't', environment))
    local ok, err = pcall(chunk)
    assert(not ok and err:find('[Universal startup]', 1, true))
    assert(warnings==1 and notified and disconnected and unloaded)
    assert(globals.OneXyozUniversal==nil)
end)
test('successful startup returns the app', function()
    local app = {}
    local environment = setmetatable({getgenv=function() return {} end, resultApp=app}, {__index=_G})
    local chunk = assert(load('local function startHub() return resultApp' .. startupTail,
        'successful startup', 't', environment))
    assert(chunk()==app)
end)
test('installer compiles before replacing the local cache', function()
    local compiled, saved, ran = false, nil, false
    local environment = setmetatable({
        loadstring=function(source)
            assert(source==payload)
            compiled=true
            return function() ran=true; return 'app' end
        end,
        isfolder=function() return true end,
        makefolder=function() error('existing directory must not be created') end,
        writefile=function(path, source)
            assert(compiled and path=='1xyoz-universal/UniversalHub.lua')
            saved=source
        end,
    }, {__index=_G})
    assert(assert(load(artifact, 'installer', 't', environment))()=='app')
    assert(saved==payload and ran)
    saved=nil
    environment.loadstring=function() return nil, 'compile failure' end
    local ok = pcall(assert(load(artifact, 'installer compile failure', 't', environment)))
    assert(not ok and saved==nil)
end)
print(tests .. ' loader/startup tests passed')
