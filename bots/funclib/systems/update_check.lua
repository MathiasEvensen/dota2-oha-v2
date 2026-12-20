--[[
  OHA v2 update check. Runs only from FretBots / Buff (script_reload_code); the plain bot scripts cannot make
  HTTP requests.

  Downloads bots/funclib/systems/build.lua from GitHub (main). If its build number is higher than the local
  one, the titles of the newest commits that touched bots/ are fetched as well, and a chat message is printed
  once the game reaches pre-game (or right away if it is already past that).

  Privacy: two anonymous GET requests (raw.githubusercontent.com + api.github.com). Nothing is sent and
  nothing changes gameplay. Turn it off with Customize.Check_For_Updates = false.
--]]
local Build = require('bots.funclib.systems.build')
local json = require('bots.ts_libs.utils.json')

local UpdateCheck = {}

local REPO = 'MathiasEvensen/dota2-oha-v2'
local BRANCH = 'main'
local REPO_URL = 'https://github.com/' .. REPO
local BUILD_URL = 'https://raw.githubusercontent.com/' .. REPO .. '/' .. BRANCH .. '/bots/funclib/systems/build.lua'
local COMMITS_URL = 'https://api.github.com/repos/' .. REPO .. '/commits?sha=' .. BRANCH .. '&path=bots&per_page=%d'
local MAX_TITLES = 5
local MAX_TITLE_LEN = 110
local GIVE_UP_AFTER = 600 -- seconds to wait for GitHub to answer

local COLOR_HEAD = '#fbff00'
local COLOR_TEXT = '#1ce8b5'

local function Log(fmt, ...)
	local msg = '[OHA v2][UpdateCheck] ' .. string.format(fmt, ...)
	if log then log('%s', msg) else print(msg) end
end

local function IsEnabled()
	local ok, Customize = pcall(require, 'bots.funclib.systems.custom_loader')
	-- opt-out: a missing setting (e.g. an older game/customize_v2 override) counts as enabled
	return not (ok and type(Customize) == 'table' and Customize.Check_For_Updates == false)
end

-- Exposed for tests. Returns build number (or nil) and date string (or nil).
-- Only real assignments at the start of a line count (comments may mention `build = N`).
function UpdateCheck.ParseBuild(text)
	if type(text) ~= 'string' then return nil, nil end
	local build, date = nil, nil
	for line in (text .. '\n'):gmatch('([^\r\n]*)\r?\n') do
		build = build or tonumber(line:match('^%s*build%s*=%s*(%d+)'))
		date = date or line:match("^%s*date%s*=%s*'([^']*)'")
	end
	return build, date
end

local function Escape(s)
	return (s:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'))
end

local function Color(s, c) return '<font color="' .. c .. '">' .. s .. '</font>' end

local function HttpGet(url, onDone)
	local create = CreateHTTPRequestScriptVM or CreateHTTPRequest
	if not create then return false end
	local req = create('GET', url)
	if not req then return false end
	pcall(function() req:SetHTTPRequestHeaderValue('User-Agent', 'OHA-v2-update-check') end)
	pcall(function() req:SetHTTPRequestAbsoluteTimeoutMS(15000) end)
	req:Send(function(res)
		local ok, err = pcall(onDone, res and res.StatusCode, res and res.Body)
		if not ok then Log('error handling %s: %s', url, tostring(err)) end
	end)
	return true
end

local function Say(msg)
	GameRules:SendCustomMessage(msg, 0, 0)
end

local function PrintNotice(remoteBuild, remoteDate, titles)
	Say(Color(string.format('OHA v2 update available: build %d (%s). You are on build %d (%s).',
		remoteBuild, remoteDate or '?', Build.build, Build.date or '?'), COLOR_HEAD))
	for _, t in ipairs(titles) do
		Say(Color('- ' .. Escape(t), COLOR_TEXT))
	end
	Say(Color('Update: run "git pull" in your OHA v2 folder (copy installs: then "oha-v2 sync"), or download '
		.. REPO_URL .. '. It takes effect in the next lobby.', COLOR_TEXT))
end

-- Starts the check once per server VM. Safe to call from both FretBots and Buff, and on script reloads.
function UpdateCheck.Start()
	if OHA_V2_UpdateCheckStarted then return end
	OHA_V2_UpdateCheckStarted = true

	if not IsEnabled() then
		Log('disabled (Customize.Check_For_Updates = false)')
		return
	end

	local notice = nil -- set once we know an update exists
	local finished = false

	local sent = HttpGet(BUILD_URL, function(status, body)
		if status ~= 200 then
			Log('could not read the GitHub build file (HTTP %s)', tostring(status))
			finished = true
			return
		end
		local remoteBuild, remoteDate = UpdateCheck.ParseBuild(body)
		if not remoteBuild then
			Log('GitHub build file has no build number')
			finished = true
			return
		end
		if remoteBuild <= Build.build then
			Log('up to date (local build %d, GitHub build %d)', Build.build, remoteBuild)
			finished = true
			return
		end
		Log('update available: build %d (%s), local build %d', remoteBuild, tostring(remoteDate), Build.build)
		-- every bots/ commit bumps the build once, so the difference is roughly the number of new commits
		local count = math.min(remoteBuild - Build.build, MAX_TITLES)
		local requested = HttpGet(string.format(COMMITS_URL, count), function(cStatus, cBody)
			local titles = {}
			if cStatus == 200 then
				local ok, commits = pcall(json.decode, cBody)
				if ok and type(commits) == 'table' then
					for i = 1, math.min(#commits, count) do
						local msg = commits[i] and commits[i].commit and commits[i].commit.message
						if type(msg) == 'string' then
							local title = msg:match('^[^\r\n]*')
							if #title > MAX_TITLE_LEN then title = title:sub(1, MAX_TITLE_LEN - 3) .. '...' end
							table.insert(titles, title)
						end
					end
				end
			else
				Log('could not read commit titles (HTTP %s)', tostring(cStatus))
			end
			notice = { build = remoteBuild, date = remoteDate, titles = titles }
		end)
		if not requested then notice = { build = remoteBuild, date = remoteDate, titles = {} } end
	end)
	if not sent then
		Log('HTTP requests are not available here; skipping')
		return
	end

	-- print once the reply is in and the players are in the game (chat during hero selection is easy to miss)
	local waited = 0
	GameRules:GetGameModeEntity():SetContextThink('OHA_V2_UpdateCheckThink', function()
		waited = waited + 1
		if notice and GameRules:State_Get() >= DOTA_GAMERULES_STATE_PRE_GAME then
			local ok, err = pcall(PrintNotice, notice.build, notice.date, notice.titles)
			if not ok then Log('could not print notice: %s', tostring(err)) end
			return nil
		end
		if finished or (not notice and waited > GIVE_UP_AFTER) then return nil end
		return 1
	end, 1)
end

return UpdateCheck
