from pathlib import Path
import hashlib

root = Path(__file__).resolve().parent
ui = (root / 'ui.lua').read_text(encoding='utf-8')
controller = (root / 'controller.lua').read_text(encoding='utf-8')
assert controller.count('-- EMBED_UI') == 1
controller = controller.replace('    -- EMBED_UI', '\n'.join('    ' + line for line in ui.splitlines()))
# The installed local copy needs the same diagnostics as the GitHub installer.
payload = '''local function startHub()
''' + controller + '''
end
local env = (getgenv and getgenv()) or _G
local previousApp, previousUI = env.OneXyozUniversal, env.OneXyozUILibrary
local ok, result = xpcall(startHub, function(err)
    return debug and debug.traceback and debug.traceback(tostring(err), 2) or tostring(err)
end)
if not ok then
    local app = env.OneXyozUniversal
    if type(app)=='table' and app ~= previousApp then
        if type(app.Destroy)=='function' then pcall(function() app:Destroy() end) end
        app.Alive = false
        for _, connection in ipairs(app.Connections or {}) do
            pcall(function() connection:Disconnect() end)
        end
        if env.OneXyozUniversal == app then env.OneXyozUniversal = nil end
    end
    local ui = env.OneXyozUILibrary
    if ui ~= previousUI and type(ui)=='table' and type(ui.Unload)=='function' then
        pcall(function() ui:Unload() end)
    end
    local message = '[Universal startup] ' .. tostring(result)
    warn(message)
    pcall(function()
        game:GetService('StarterGui'):SetCore('SendNotification', {
            Title='Universal Hub 로드 실패', Text=tostring(result):sub(1, 180), Duration=15,
        })
    end)
    error(message, 0)
end
return result
'''
delimiter = '=' * 8
assert f']{delimiter}]' not in payload
artifact = f'''-- 1xyoz Universal Hub / standalone installer
-- Installs a local copy for server-hop resume, then opens the controls (all features off).
local payload = [{delimiter}[
{payload}
]{delimiter}]
assert(type(loadstring)=='function', '[Universal] This executor does not support loadstring')
local chunk,err=loadstring(payload,'1xyoz Universal Hub')
assert(chunk, '[Universal compile] '..tostring(err))
if type(writefile)=='function' and type(makefolder)=='function' then
    local ok,err=pcall(function()
        if not isfolder or not isfolder('1xyoz-universal') then makefolder('1xyoz-universal') end
        writefile('1xyoz-universal/UniversalHub.lua',payload)
    end)
    if not ok then warn('[Universal install] '..tostring(err)) end
end
return chunk()
'''
(root / 'UniversalHub.lua').write_text(artifact, encoding='utf-8')
print(f'UniversalHub.lua: {len(artifact.encode())} bytes; SHA256 {hashlib.sha256(artifact.encode()).hexdigest()}')

