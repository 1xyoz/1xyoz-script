from pathlib import Path
import hashlib

root = Path(__file__).resolve().parent
ui = (root / 'ui.lua').read_text()
controller = (root / 'controller.lua').read_text()
assert controller.count('-- EMBED_UI') == 1
payload = controller.replace('    -- EMBED_UI', '\n'.join('    ' + line for line in ui.splitlines()))
delimiter = '=' * 8
assert f']{delimiter}]' not in payload
artifact = f'''-- 1xyoz Universal Hub / standalone installer
-- Installs a local copy for server-hop resume, then opens the controls (all features off).
local payload = [{delimiter}[
{payload}
]{delimiter}]
if type(writefile)=='function' and type(makefolder)=='function' then
    local ok,err=pcall(function()
        if not isfolder or not isfolder('1xyoz-universal') then makefolder('1xyoz-universal') end
        writefile('1xyoz-universal/UniversalHub.lua',payload)
    end)
    if not ok then warn('[Universal install] '..tostring(err)) end
end
local chunk,err=loadstring(payload,'1xyoz Universal Hub')
assert(chunk,err)
return chunk()
'''
(root / 'UniversalHub.lua').write_text(artifact)
print(f'UniversalHub.lua: {len(artifact.encode())} bytes; SHA256 {hashlib.sha256(artifact.encode()).hexdigest()}')
