from pathlib import Path
import hashlib

root = Path(__file__).resolve().parent
ui = (root / 'ui.lua').read_text()
controller = (root / 'controller.lua').read_text()
assert controller.count('-- EMBED_UI') == 1
payload = controller.replace('    -- EMBED_UI', '\n'.join('    ' + line for line in ui.splitlines()))
delimiter = '=' * 8
assert f']{delimiter}]' not in payload
artifact = f'''-- 1xyoz Hydra Scout / standalone installer
-- Installs a local copy for teleport resume, then opens the controls (stopped).
local payload = [{delimiter}[
{payload}
]{delimiter}]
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
'''
(root / 'HydraFarm.lua').write_text(artifact)
(root / 'payload.lua').write_text(payload)
print(f'HydraFarm.lua: {len(artifact.encode())} bytes; SHA256 {hashlib.sha256(artifact.encode()).hexdigest()}')
