-- OHA v2: Wisdom Shrines and Watchers.
--
-- Valve has built-in modes for both (BOT_MODE_WISDOM_SHRINE = 29, BOT_MODE_WATCHER = 28), but in
-- practice the bots hardly ever used them. This module drives the bots there from our own outpost /
-- roam mode (mode_outpost_generic.lua) as well; whichever mode wins, the bot walks to the same spot.
--
-- Wisdom Shrine (npc_dota_xp_fountain): one per side, in the offlane-side jungles. A new charge every
-- 7:00 (like the old Wisdom Runes). A hero standing within 300 for a 3 s countdown activates it; the
-- countdown runs backwards while an enemy hero is in the area. One bot per team goes, supports first.
--
-- Watcher (npc_dota_lantern): channel `ability_lamp_use` (1 s, range 200) for vision. Taken by a bot
-- that is close and not busy.
--
-- Team-wide state lives in one table per team (all bots of a team share the Lua VM).

local Fu = require(GetScriptDirectory()..'/funclib/func_utils')

local M = {}

local SHRINE_INTERVAL = 420
local SHRINE_STAND = 170      -- stand this far from the shrine center (radius is 300)
local SHRINE_HOLD = 4.5       -- countdown is 3 s; stand a bit longer before calling it done
local SHRINE_GIVE_UP = 75     -- one trip may take at most this long
local LANTERN_RANGE = 500     -- issue the channel order from here; the engine walks into the 200 cast range
local LANTERN_HOLD = 400      -- we assume a watcher we took stays ours this long
local CLAIM_TTL = 3

local TEAM = GetTeam()
_G.__OHA_V2_OBJECTIVES = _G.__OHA_V2_OBJECTIVES or {}
local S = _G.__OHA_V2_OBJECTIVES[TEAM]
if S == nil then
	S = { shrines = {}, lanterns = {}, nextScan = -1000, scans = 0, claims = {}, loggedNames = false }
	_G.__OHA_V2_OBJECTIVES[TEAM] = S
end

local function Now() return DotaTime() end

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

local function Lower(s) return string.lower(tostring(s or '')) end

local function KindOf(unit)
	local okN, name = pcall(unit.GetUnitName, unit)
	local n = Lower(okN and name)
	if string.find(n, 'xp_fountain') or string.find(n, 'wisdom') or string.find(n, 'xp_shrine') then
		return 'shrine'
	end
	if string.find(n, 'lantern') or string.find(n, 'watcher') then
		return 'lantern'
	end
	return nil
end

local function KeyOf(loc) return math.floor(loc.x / 50)..','..math.floor(loc.y / 50) end

-- Positions from the map (maps/dota.vpk, entities/default_ents, 7.42). The shrines sit at the far west and
-- east edge, usually in the fog, so bots must know where they are without seeing them: activating a shrine
-- only needs standing next to it, no unit handle. Watchers need their handle for the channel; their known
-- spots let a scan match them up as soon as a bot sees one.
local KNOWN_SHRINES = {
	Vector(-8088, 768, 39),
	Vector(8167, -1142, 38),
}
local KNOWN_LANTERNS = {
	Vector(7918, -1524, 21), Vector(-6464, 6656, 151), Vector(2718, -657, 256), Vector(-3484, 34, 256),
	Vector(1032, -4260, 256), Vector(6528, -6592, 138), Vector(768, -7648, 128), Vector(-671, 7130, 128),
	Vector(-1527, 3926, 256), Vector(-7808, 1056, 17),
}

local function NewEntry(kind, loc)
	local e = { key = KeyOf(loc), kind = kind, loc = loc, takenWindow = 0, holdUntil = -1000, failUntil = -1000 }
	e.ourSide = Dist(loc, Fu.GetTeamFountain()) < Dist(loc, Fu.GetEnemyFountain())
	return e
end

-- the entry at (about) this spot, or a new one
local function EntryAt(tbl, kind, loc)
	for _, e in pairs(tbl) do
		if Dist(e.loc, loc) < 300 then return e end
	end
	local e = NewEntry(kind, loc)
	tbl[e.key] = e
	return e
end

if not S.seeded then
	S.seeded = true
	for _, v in ipairs(KNOWN_SHRINES) do EntryAt(S.shrines, 'shrine', v) end
	for _, v in ipairs(KNOWN_LANTERNS) do EntryAt(S.lanterns, 'lantern', v) end
end

-- Match the shrine / watcher units we can see with the entries (handles stay usable once seen).
local function Scan()
	local now = Now()
	if now < S.nextScan then return end
	S.scans = S.scans + 1
	local nShrineUnits, nLanternUnits = 0, 0
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALL) or {}) do
		local kind = KindOf(unit)
		if kind ~= nil then
			local okL, loc = pcall(unit.GetLocation, unit)
			if okL and loc ~= nil then
				local e = EntryAt((kind == 'shrine') and S.shrines or S.lanterns, kind, loc)
				e.unit = unit
				e.loc = loc
			end
		end
	end
	for _, e in pairs(S.shrines) do if e.unit ~= nil then nShrineUnits = nShrineUnits + 1 end end
	for _, e in pairs(S.lanterns) do if e.unit ~= nil then nLanternUnits = nLanternUnits + 1 end end
	-- watchers we haven't seen yet: look again soon (a bot walking past one makes it visible)
	S.nextScan = now + ((nLanternUnits >= #KNOWN_LANTERNS) and 60 or 3)
	if IsDebug and not S.loggedNames and S.scans >= 10 then
		S.loggedNames = true
		log('[OBJ] team %d sees %d wisdom shrine units, %d watcher units', TEAM, nShrineUnits, nLanternUnits)
		if nShrineUnits == 0 or nLanternUnits == 0 then
			-- help find the right names if Valve renames the units
			local names = {}
			for _, unit in pairs(GetUnitList(UNIT_LIST_ALL) or {}) do
				local okB, b = pcall(unit.IsBuilding, unit)
				local okH, h = pcall(unit.IsHero, unit)
				local okN, n = pcall(unit.GetUnitName, unit)
				if okN and n and not (okH and h) and (okB and b or not string.find(n, 'creep')) then names[n] = true end
			end
			local list = {}
			for n in pairs(names) do list[#list + 1] = n end
			log('[OBJ] unit names on the map: %s', table.concat(list, ', '))
		end
	end
end

local function ShrineWindow()
	return math.floor(Now() / SHRINE_INTERVAL)
end

local function EnemyTowerNear(loc, nRadius)
	for _, t in ipairs({ TOWER_TOP_1, TOWER_MID_1, TOWER_BOT_1, TOWER_TOP_2, TOWER_MID_2, TOWER_BOT_2 }) do
		local tower = GetTower(GetOpposingTeam(), t)
		if tower ~= nil and tower:IsAlive() and Dist(tower:GetLocation(), loc) < nRadius then return true end
	end
	return false
end

local function EnemiesNear(loc, nRadius)
	return #Fu.GetEnemiesNearLoc(loc, nRadius) > 0
end

-- recently seen enemies around a spot (they may be standing in the fog there)
local function EnemiesLastSeenNear(loc, nRadius, fWithin)
	for _, id in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(id) then
			local info = GetHeroLastSeenInfo(id)
			local d = info and info[1]
			if d ~= nil and d.time_since_seen < fWithin and Dist(d.location, loc) < nRadius then return true end
		end
	end
	return false
end

-- Can this hero go for an objective right now? (cheap check that also works for team mates)
local function IsFree(hero, fMinHP)
	if hero == nil or not hero:IsAlive() or hero:IsIllusion() then return false end
	if hero:GetHealth() < hero:GetMaxHealth() * fMinHP then return false end
	local mode = hero:GetActiveMode()
	if mode == BOT_MODE_RETREAT or mode == BOT_MODE_ATTACK or mode == BOT_MODE_ROSHAN
	or mode == BOT_MODE_DEFEND_ALLY or mode == BOT_MODE_EVASIVE_MANEUVERS
	or mode == BOT_MODE_DEFEND_TOWER_TOP or mode == BOT_MODE_DEFEND_TOWER_MID or mode == BOT_MODE_DEFEND_TOWER_BOT
	then
		return false
	end
	if hero:HasModifier('modifier_teleporting') then return false end
	return true
end

-- lower = better suited. Supports and the offlaner first; cores in the laning phase only if close.
local function Cost(hero, loc)
	local d = GetUnitToLocationDistance(hero, loc)
	local pos = Fu.GetPosition(hero)
	if pos >= 4 then
		d = d * 0.6
	elseif pos == 3 then
		d = d * 0.85
	elseif Fu.IsInLaningPhase() then
		d = d + 2500
	else
		d = d * 1.4 -- carry / mid: their farm is worth more
	end
	return d
end

-- bots are compared by player id (unit handles of the same hero are not guaranteed to be equal)
local function Pid(hero) return hero:GetPlayerID() end

local function ClaimedByOther(e, bot)
	local c = S.claims[e.key]
	if c == nil or Now() - c.t > CLAIM_TTL then return false end
	return c.pid ~= Pid(bot)
end

local function Claim(e, bot)
	S.claims[e.key] = { pid = Pid(bot), t = Now() }
end

local function Release(e, bot)
	local c = S.claims[e.key]
	if c ~= nil and c.pid == Pid(bot) then S.claims[e.key] = nil end
end

S.shrineSkip = S.shrineSkip or {} -- player id -> window this bot gave up on

local function BestBotFor(e, fMinHP, fMaxCost)
	local best, bestCost = nil, fMaxCost
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		local bSkip = S.shrineSkip[Pid(ally)] == ShrineWindow()
		if ally:IsBot() and not bSkip and IsFree(ally, fMinHP) then
			local c = Cost(ally, e.loc)
			if c < bestCost then best, bestCost = Pid(ally), c end
		end
	end
	return best
end

--------------------------------------------------------------------------------------------------
-- Wisdom Shrine
--------------------------------------------------------------------------------------------------
local function ShrineAvailable(e)
	local w = ShrineWindow()
	return w >= 1 and e.takenWindow < w
end

-- a human team mate who stands at a shrine long enough took it: bots don't walk there again in this window
local function NoteHumansAtShrines()
	local w = ShrineWindow()
	if w < 1 then return end
	for _, e in pairs(S.shrines) do
		if ShrineAvailable(e) then
			local bHuman = false
			for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
				if not ally:IsBot() and ally:IsAlive() and not ally:IsIllusion()
				and GetUnitToLocationDistance(ally, e.loc) <= 300 then
					bHuman = true
					break
				end
			end
			if not bHuman or EnemiesNear(e.loc, 600) then
				e.humanSince = nil
			elseif e.humanSince == nil or e.humanWindow ~= w then
				e.humanSince, e.humanWindow = Now(), w
			elseif Now() - e.humanSince >= 3 then
				e.takenWindow = w
			end
		end
	end
end

local function ConsiderShrine(bot, st)
	local w = ShrineWindow()
	if w < 1 then return 0, nil end
	local botLoc = bot:GetLocation()

	-- keep going for the one we're on
	local e = st.shrine
	if e ~= nil then
		local tooLong = Now() - st.shrineStart > SHRINE_GIVE_UP
		if not ShrineAvailable(e) or tooLong or not IsFree(bot, 0.4)
		or EnemiesNear(botLoc, 1000) or EnemiesNear(e.loc, 900)
		then
			if tooLong then S.shrineSkip[Pid(bot)] = w end -- this bot couldn't make it; let another one try
			Release(e, bot)
			st.shrine = nil
			st.shrineArrive = nil
			return 0, nil
		end
	else
		-- pick one: our side first; the enemy one only when close and quiet
		local best, bestD = nil, math.huge
		for _, cand in pairs(S.shrines) do
			if ShrineAvailable(cand) and not ClaimedByOther(cand, bot) then
				local d = GetUnitToLocationDistance(bot, cand.loc)
				local ok = cand.ourSide or (d < 2500 and not EnemiesLastSeenNear(cand.loc, 2000, 8))
				if ok and not EnemyTowerNear(cand.loc, 800)
				and not EnemiesNear(cand.loc, 1200) and not EnemiesLastSeenNear(cand.loc, 1200, 4)
				and d < bestD then
					best, bestD = cand, d
				end
			end
		end
		if best == nil or S.shrineSkip[Pid(bot)] == w then return 0, nil end
		if not IsFree(bot, 0.5) or EnemiesNear(botLoc, 1200) then return 0, nil end
		-- only the best suited bot of the team goes
		if BestBotFor(best, 0.5, 9000) ~= Pid(bot) then return 0, nil end
		e = best
		st.shrine = e
		st.shrineStart = Now()
		st.shrineArrive = nil
		st.shrineXP = nil
	end

	Claim(e, bot)
	local d = GetUnitToLocationDistance(bot, e.loc)
	if d < 300 then
		return 0.64, e -- counting down: don't wander off for a creep
	elseif d < 1500 then
		return 0.6, e
	end
	return 0.55, e
end

local function ThinkShrine(bot, st, e)
	local botLoc = bot:GetLocation()
	local dir = (botLoc - e.loc)
	if Dist(botLoc, e.loc) < 1 then dir = Fu.GetTeamFountain() - e.loc end
	local vStand = e.loc + dir:Normalized() * SHRINE_STAND
	local d = GetUnitToLocationDistance(bot, e.loc)

	if d <= 280 then
		local now = Now()
		if st.shrineArrive == nil then
			st.shrineArrive = now
			st.shrineXP = bot:GetXPNeededToLevel()
			st.shrineLevel = bot:GetLevel()
		end
		-- got the XP (or stood long enough): done for this window
		local xpNow = bot:GetXPNeededToLevel()
		local bGotXP = bot:GetLevel() > (st.shrineLevel or 0)
			or (st.shrineXP ~= nil and xpNow ~= nil and xpNow >= 0 and st.shrineXP - xpNow >= 150)
		if bGotXP or now - st.shrineArrive > SHRINE_HOLD then
			e.takenWindow = ShrineWindow()
			if IsDebug then log('[OBJ] %s wisdom shrine done (xp=%s)', bot:GetUnitName(), tostring(bGotXP)) end
			Release(e, bot)
			st.shrine = nil
			st.shrineArrive = nil
		end
		-- hold the spot (a move order to where we stand keeps the bot there)
		bot:Action_MoveToLocation(vStand)
		return
	end
	st.shrineArrive = nil
	bot:Action_MoveToLocation(vStand)
end

--------------------------------------------------------------------------------------------------
-- Watchers
--------------------------------------------------------------------------------------------------
local function LanternAvailable(e, bot)
	local now = Now()
	if now < e.holdUntil or now < e.failUntil then return false end
	if e.unit == nil then return false end
	local okNull, isNull = pcall(e.unit.IsNull, e.unit)
	if not okNull or isNull then return false end
	local okT, team = pcall(e.unit.GetTeam, e.unit)
	if okT and team == TEAM then return false end
	return true
end

local function ConsiderLantern(bot, st)
	if DotaTime() < 0 then return 0, nil end
	local hLamp = bot:GetAbilityByName('ability_lamp_use')
	if hLamp == nil then return 0, nil end
	local botLoc = bot:GetLocation()

	local e = st.lantern
	if e ~= nil then
		if not LanternAvailable(e, bot) or not IsFree(bot, 0.35) or EnemiesNear(botLoc, 1000)
		or Now() - st.lanternStart > 25 then
			if Now() - st.lanternStart > 25 then e.failUntil = Now() + 60 end
			Release(e, bot)
			st.lantern = nil
			return 0, nil
		end
	else
		local pos = Fu.GetPosition(bot)
		local nRange = 1400
		if Fu.IsInLaningPhase() then
			nRange = (pos >= 4) and 1400 or 700
		elseif pos >= 4 then
			nRange = 2200
		end
		local best, bestD = nil, nRange
		for _, cand in pairs(S.lanterns) do
			if LanternAvailable(cand, bot) and not ClaimedByOther(cand, bot) then
				local d = GetUnitToLocationDistance(bot, cand.loc)
				if d < bestD and not EnemyTowerNear(cand.loc, 900) and not EnemiesNear(cand.loc, 1200) then
					best, bestD = cand, d
				end
			end
		end
		if best == nil then return 0, nil end
		if not IsFree(bot, 0.5) or EnemiesNear(botLoc, 1200) then return 0, nil end
		e = best
		st.lantern = e
		st.lanternStart = Now()
		st.lanternCasts = 0
		st.lanternChannelSince = nil
	end

	Claim(e, bot)
	if GetUnitToLocationDistance(bot, e.loc) < 400 then return 0.56, e end
	return 0.5, e
end

local function ThinkLantern(bot, st, e)
	local now = Now()
	if bot:IsChanneling() then
		if st.lanternChannelSince == nil then st.lanternChannelSince = now end
		return -- channeling: any order would cancel it
	end
	if st.lanternChannelSince ~= nil then
		-- the channel ended
		if now - st.lanternChannelSince >= 0.8 then
			e.holdUntil = now + LANTERN_HOLD
			if IsDebug then log('[OBJ] %s took a watcher', bot:GetUnitName()) end
		else
			st.lanternCasts = (st.lanternCasts or 0) + 1
		end
		st.lanternChannelSince = nil
		if now >= e.holdUntil and (st.lanternCasts or 0) >= 3 then e.failUntil = now + 120 end
		Release(e, bot)
		st.lantern = nil
		bot:Action_MoveToLocation(bot:GetLocation())
		return
	end

	if GetUnitToLocationDistance(bot, e.loc) > LANTERN_RANGE then
		bot:Action_MoveToLocation(e.loc)
		return
	end
	local hLamp = bot:GetAbilityByName('ability_lamp_use')
	if hLamp ~= nil and e.unit ~= nil then
		if (st.lanternCastTime == nil or now - st.lanternCastTime > 1.5) then
			st.lanternCastTime = now
			st.lanternCasts = (st.lanternCasts or 0) + 1
			if st.lanternCasts > 4 then
				e.failUntil = now + 120 -- can't be used right now (inactive / cooldown)
				Release(e, bot)
				st.lantern = nil
			end
		end
		bot:Action_UseAbilityOnEntity(hLamp, e.unit)
		return
	end
	e.failUntil = now + 120
	Release(e, bot)
	st.lantern = nil
	bot:Action_MoveToLocation(bot:GetLocation())
end

--------------------------------------------------------------------------------------------------
-- API for the mode
--------------------------------------------------------------------------------------------------
-- returns desire (0 = nothing to do). Call from GetDesire, then M.Think from Think.
function M.GetDesire(bot)
	if bot == nil or not bot:IsAlive() or bot:IsIllusion() then return 0 end
	-- clones share the PlayerID, so a claim would send all of them
	if Fu.IsMeepoClone(bot) then return 0 end
	Scan()
	bot._ohaObj = bot._ohaObj or {}
	local st = bot._ohaObj
	st.active = nil
	NoteHumansAtShrines()

	local nShrine, eShrine = ConsiderShrine(bot, st)
	if nShrine > 0 then
		st.active = 'shrine'
		return nShrine
	end
	local nLamp, eLamp = ConsiderLantern(bot, st)
	if nLamp > 0 then
		st.active = 'lantern'
		return nLamp
	end
	return 0
end

-- true if it issued an action
function M.Think(bot)
	local st = bot._ohaObj
	if st == nil or st.active == nil then return false end
	if st.active == 'shrine' and st.shrine ~= nil then
		ThinkShrine(bot, st, st.shrine)
		return true
	end
	if st.active == 'lantern' and st.lantern ~= nil then
		ThinkLantern(bot, st, st.lantern)
		return true
	end
	return false
end

function M.OnEnd(bot)
	local st = bot._ohaObj
	if st == nil then return end
	-- keep st.shrine / st.lantern: another mode may only take over for a moment. The claim expires on
	-- its own (CLAIM_TTL) if we don't come back to it.
	st.active = nil
end

return M
