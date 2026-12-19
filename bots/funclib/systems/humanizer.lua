-- OHA v2: human-like reaction times.
--
-- The Valve bot API hands the scripts perfect information the instant it changes: the frame an enemy
-- starts a cast animation `IsCastingAbility()` is already true, and the frame an enemy walks out of the
-- fog it is already in `GetNearbyHeroes()`. With bot think rates of ~30 Hz this lets bots silence / hex
-- a hero *during the cast point* of a spell, which no human can do.
--
-- This module wraps the relevant engine methods for ENEMY units only, so information becomes available
-- to the bot logic after a reaction delay instead of instantly:
--   * IsCastingAbility / IsUsingAbility / IsChanneling / GetCurrentActiveAbility
--   * enemy heroes that just became visible are hidden from GetNearbyHeroes / GetUnitList for the delay
--
-- The delay depends on the lobby bot difficulty (or Customize.Humanize.ReactionTime) plus jitter, and is
-- rolled per event, so it is neither instant nor perfectly regular. Channels (TP, Black Hole, ...) are
-- still interruptible because they last much longer than the reaction delay.
--
-- Loaded once per Lua VM from global_overrides.lua, after its own wrappers, so it chains on top of them.

if _G.__OHA_V2_HUMANIZER_LOADED then return _G.__OHA_V2_HUMANIZER end

local H = {}

local okCfg, Customize = pcall(require, GetScriptDirectory()..'/funclib/systems/custom_loader')
local Cfg = (okCfg and type(Customize) == 'table' and Customize.Humanize) or {}
if Cfg.Enable == nil then Cfg.Enable = true end
if Cfg.FogReaction == nil then Cfg.FogReaction = true end
local Jitter = Cfg.Jitter or { -0.05, 0.08 }

local DIFFICULTY_REACTION = {}
if BOT_DIFFICULTY_PASSIVE ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_PASSIVE] = 0.40 end
if BOT_DIFFICULTY_EASY ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_EASY] = 0.40 end
if BOT_DIFFICULTY_MEDIUM ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_MEDIUM] = 0.32 end
if BOT_DIFFICULTY_HARD ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_HARD] = 0.26 end
if BOT_DIFFICULTY_UNFAIR ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_UNFAIR] = 0.21 end

local function Now()
	return GameTime()
end

-- Base reaction of the bot that is currently thinking
local function BaseReaction()
	if type(Cfg.ReactionTime) == 'number' then return Cfg.ReactionTime end
	local bot = GetBot()
	if bot ~= nil and bot.GetDifficulty ~= nil then
		local ok, diff = pcall(bot.GetDifficulty, bot)
		if ok and diff ~= nil and DIFFICULTY_REACTION[diff] ~= nil then
			return DIFFICULTY_REACTION[diff]
		end
	end
	return 0.30
end

function H.RollReaction()
	local r = BaseReaction() + Jitter[1] + math.random() * (Jitter[2] - Jitter[1])
	if r < 0.08 then r = 0.08 end
	return r
end

local function IsEnemy(unit)
	if unit == nil then return false end
	local ok, team = pcall(unit.GetTeam, unit)
	return ok and team ~= nil and team ~= GetTeam()
end

-- Stable key for an enemy hero. Unit handles are not guaranteed to be the same Lua object between
-- API calls, so key by player id (illusions share it with their owner, which is fine here).
local function HeroKey(unit)
	if unit == nil then return nil end
	local okHero, isHero = pcall(unit.IsHero, unit)
	if not okHero or not isHero then return nil end
	local okId, id = pcall(unit.GetPlayerID, unit)
	if not okId or id == nil or id < 0 then return nil end
	local okName, name = pcall(unit.GetUnitName, unit)
	return tostring(id)..':'..tostring(okName and name or '')
end

-----------------------------------------------------------------------------------------------
-- Cast / channel reaction
-----------------------------------------------------------------------------------------------
-- per enemy hero key, per method: { start = t, lastTrue = t, delay = d }
-- Illusions / Meepo clones / Tempest Double share the key of their owner, so the state must not be
-- reset by a "false" sample from another unit with the same key. A cast is therefore treated as one
-- continuous event as long as "true" samples keep coming in less than CAST_POLL_GAP apart.
local tCastState = {}
local CAST_POLL_GAP = 0.35

local function StateFor(unitKey, key)
	local t = tCastState[key]
	if t == nil then t = {}; tCastState[key] = t end
	local s = t[unitKey]
	if s == nil then s = { start = 0, lastTrue = -100, delay = 0.3 }; t[unitKey] = s end
	return s
end

-- `real` is known to be true here; returns true once it has been true for the reaction delay
local function Gate(unit, key)
	local unitKey = HeroKey(unit)
	if unitKey == nil then return true end -- only enemy heroes are humanized
	local s = StateFor(unitKey, key)
	local now = Now()
	if (now - s.lastTrue) > CAST_POLL_GAP then
		s.start = now
		s.delay = H.RollReaction()
	end
	s.lastTrue = now
	return (now - s.start) >= s.delay
end

local function WrapBool(methodName)
	local original = CDOTA_Bot_Script[methodName]
	if original == nil then return end
	CDOTA_Bot_Script[methodName] = function(self, ...)
		local real = original(self, ...)
		if not real or not Cfg.Enable or not IsEnemy(self) then
			return real
		end
		return Gate(self, methodName)
	end
end

WrapBool('IsCastingAbility')
WrapBool('IsUsingAbility')
WrapBool('IsChanneling')

local o_GetCurrentActiveAbility = CDOTA_Bot_Script.GetCurrentActiveAbility
if o_GetCurrentActiveAbility ~= nil then
	CDOTA_Bot_Script.GetCurrentActiveAbility = function(self, ...)
		local ability = o_GetCurrentActiveAbility(self, ...)
		if ability == nil or not Cfg.Enable or not IsEnemy(self) then return ability end
		if Gate(self, 'GetCurrentActiveAbility') then return ability end
		return nil
	end
end

-----------------------------------------------------------------------------------------------
-- Fog reaction: enemy heroes that just became visible
-----------------------------------------------------------------------------------------------
local o_GetUnitList = GetUnitList
local o_GetNearbyHeroes = CDOTA_Bot_Script.GetNearbyHeroes

local tSeen = {} -- hero key -> { first = t, last = t, delay = d }
local VISIBILITY_GAP = 0.6 -- unseen for longer than this => counts as "appearing" again
local BLINK_JUMP = 550     -- position jump (units) between two frames that counts as a blink
local nLastScan = -1

local function Scan()
	local now = Now()
	if now == nLastScan then return end
	nLastScan = now
	local list = o_GetUnitList(UNIT_LIST_ENEMY_HEROES)
	if list == nil then return end

	-- group by key: illusions, Meepo clones and Tempest Doubles share their owner's key
	local groups = {}
	for _, unit in pairs(list) do
		local key = HeroKey(unit)
		if key ~= nil then
			local g = groups[key]
			if g == nil then g = { n = 0 }; groups[key] = g end
			g.n = g.n + 1
			if g.n == 1 then
				local okLoc, loc = pcall(unit.GetLocation, unit)
				g.loc = okLoc and loc or nil
			end
		end
	end

	for key, g in pairs(groups) do
		local s = tSeen[key]
		if s == nil or (now - s.last) > VISIBILITY_GAP then
			tSeen[key] = { first = now, last = now, delay = H.RollReaction(), loc = g.loc, n = g.n }
		else
			-- blink / teleport inside our vision also needs a reaction time. Only meaningful when exactly
			-- one unit carries this key (otherwise the "jump" is just a different illusion / clone).
			if g.n == 1 and s.n == 1 and g.loc ~= nil and s.loc ~= nil and (now - s.last) < 0.5 then
				local dx, dy = g.loc.x - s.loc.x, g.loc.y - s.loc.y
				if dx * dx + dy * dy > BLINK_JUMP * BLINK_JUMP then
					s.first = now
					s.delay = H.RollReaction()
				end
			end
			s.last = now
			s.loc = g.loc
			s.n = g.n
		end
	end
end

-- true if `unit` is an enemy hero that became visible less than a reaction time ago
function H.IsFreshlySeen(unit)
	if not Cfg.Enable or not Cfg.FogReaction or unit == nil then return false end
	-- game hasn't started yet / pre-horn: no point
	if DotaTime() < 0 then return false end
	Scan()
	local key = HeroKey(unit)
	local s = key and tSeen[key]
	if not s then return false end
	return (Now() - s.first) < s.delay
end

local function FilterFresh(list)
	if list == nil or not Cfg.Enable or not Cfg.FogReaction or DotaTime() < 0 then return list end
	Scan()
	local now = Now()
	local out = nil
	for i, unit in ipairs(list) do
		local key = HeroKey(unit)
		local s = key and tSeen[key]
		local fresh = s and (now - s.first) < s.delay
		if fresh and out == nil then
			out = {}
			for j = 1, i - 1 do out[j] = list[j] end
		elseif not fresh and out ~= nil then
			out[#out + 1] = unit
		end
	end
	return out or list
end

function GetUnitList(nListType)
	local res = o_GetUnitList(nListType)
	if nListType == UNIT_LIST_ENEMY_HEROES then
		return FilterFresh(res)
	end
	return res
end

if o_GetNearbyHeroes ~= nil then
	CDOTA_Bot_Script.GetNearbyHeroes = function(self, nRadius, bEnemies, nMode)
		local res = o_GetNearbyHeroes(self, nRadius, bEnemies, nMode)
		if bEnemies and res ~= nil and not IsEnemy(self) then
			return FilterFresh(res)
		end
		return res
	end
end

H.Config = Cfg
_G.__OHA_V2_HUMANIZER_LOADED = true
_G.__OHA_V2_HUMANIZER = H
return H
