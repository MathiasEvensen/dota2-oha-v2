-- Offline test for bots/funclib/systems/update_check.lua with mocked Dota vscript HTTP / GameRules APIs.
-- Run from repo root:  luajit tools/test_update_check.lua
package.path = './?.lua;' .. package.path
local NOW_STATE = 2
DOTA_GAMERULES_STATE_PRE_GAME = 7
local said, thinks, requests = {}, {}, {}
package.loaded['bots.funclib.systems.custom_loader'] = {} -- don't touch game/customize_v2
GameRules = {
  SendCustomMessage = function(_, m) table.insert(said, m) end,
  State_Get = function() return NOW_STATE end,
  GetGameModeEntity = function() return { SetContextThink = function(_, name, fn, d) thinks[name] = fn end } end,
}
function GetScriptDirectory() return 'bots' end
local REPLIES = {}
CreateHTTPRequestScriptVM = function(method, url)
  local r = { url = url }
  function r:SetHTTPRequestHeaderValue() end
  function r:SetHTTPRequestAbsoluteTimeoutMS() end
  function r:Send(cb) table.insert(requests, url); local rep = REPLIES[url:match('api.github') and 'api' or 'raw']; cb(rep) end
  return r
end
local function fresh(rawBody, apiBody, rawStatus)
  OHA_V2_UpdateCheckStarted = nil; said = {}; thinks = {}; requests = {}
  REPLIES.raw = { StatusCode = rawStatus or 200, Body = rawBody }
  REPLIES.api = { StatusCode = 200, Body = apiBody }
  package.loaded['bots.funclib.systems.update_check'] = nil
  return require('bots.funclib.systems.update_check')
end
local function tick() local f = thinks.OHA_V2_UpdateCheckThink; if f then local r = f(); if r == nil then thinks.OHA_V2_UpdateCheckThink = nil end end end
local fails = 0
local function check(c, m) print((c and 'ok:   ' or 'FAIL: ') .. m); if not c then fails = fails + 1 end end

local B = require('bots.funclib.systems.build')
local UC = fresh("return {\n\tbuild = " .. (B.build + 2) .. ",\n\tdate = '2027-01-02',\n}\n",
  '[{"commit":{"message":"Better <b>warding</b>\\n\\nbody"}},{"commit":{"message":"Fix lane"}},{"commit":{"message":"extra"}}]')
check(UC.ParseBuild("  build = 12,\n date = 'x'") == 12, 'ParseBuild')
do
	local f = io.open('bots/funclib/systems/build.lua'); local real = f:read('*a'); f:close()
	local b, d = UC.ParseBuild("-- mentions build = N and date = '...'\r\n" .. real)
	check(b == B.build and d == B.date, 'ParseBuild ignores comments, handles CRLF (got ' .. tostring(b) .. ', ' .. tostring(d) .. ')')
end
UC.Start()
check(#requests == 2 and requests[2]:find('per_page=2', 1, true), 'fetches build + 2 commit titles')
tick(); check(#said == 0, 'waits for pre-game')
NOW_STATE = 7; tick()
check(#said == 4, 'prints header + 2 titles + how-to (' .. #said .. ')')
check(said[1] and said[1]:find('build ' .. (B.build + 2), 1, true), 'header has remote build')
check(said[2] and said[2]:find('Better &lt;b&gt;warding&lt;/b&gt;', 1, true) and not said[2]:find('body'), 'title escaped, first line only')
check(thinks.OHA_V2_UpdateCheckThink == nil, 'think stops after printing')
UC.Start(); check(#requests == 2, 'second Start is a no-op')

NOW_STATE = 7
UC = fresh("build = " .. B.build); UC.Start(); tick()
check(#requests == 1 and #said == 0 and thinks.OHA_V2_UpdateCheckThink == nil, 'same build: one request, silent')
UC = fresh("nope", nil, 404); UC.Start(); tick()
check(#said == 0 and thinks.OHA_V2_UpdateCheckThink == nil, 'HTTP error: silent')
UC = fresh("build = 999", "not json"); UC.Start(); tick()
check(#said == 2, 'bad commits JSON still prints notice without titles')
-- opt out
package.loaded['bots.funclib.systems.custom_loader'] = { Check_For_Updates = false }
UC = fresh("build = 999", "[]"); UC.Start(); tick()
check(#requests == 0 and #said == 0, 'Customize.Check_For_Updates = false disables it')
package.loaded['bots.funclib.systems.custom_loader'] = {}
UC = fresh("build = 999", "[]"); UC.Start(); tick()
check(#requests == 2, 'missing setting counts as enabled')
CreateHTTPRequestScriptVM = nil
UC = fresh("build = 999", "[]"); UC.Start()
check(#requests == 0 and thinks.OHA_V2_UpdateCheckThink == nil, 'no HTTP API: no-op')
print(fails == 0 and 'ALL PASSED' or (fails .. ' FAILED')); os.exit(fails)
