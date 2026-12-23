-- OHA v2: human-like reaction times and information.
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
--   * high ground: an enemy hero that only "shows up" for us although every ally unit in range stands
--     below it is treated as unseen (CanBeSeen / lists / last-seen info)
--   * a bot can't attack / chase / cast on an enemy hero it can't see; attack and move orders go to the
--     place where it was last seen instead
--   * decision time: spells on enemy heroes (hex, stuns, ...) go out after a short human-like delay,
--     not the very frame the bot first wanted to cast them
--   * illusions: IsIllusion() on an enemy only says "illusion" once the team has a clue which unit is the
--     real hero (it cast a spell, it was tracked since it was alone, ...)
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
if Cfg.HighGroundVision == nil then Cfg.HighGroundVision = true end
if Cfg.DecisionTime == nil then Cfg.DecisionTime = true end
if Cfg.IllusionGuessing == nil then Cfg.IllusionGuessing = true end
local Jitter = Cfg.Jitter or { -0.05, 0.08 }

local DIFFICULTY_REACTION = {}
if BOT_DIFFICULTY_PASSIVE ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_PASSIVE] = 0.45 end
if BOT_DIFFICULTY_EASY ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_EASY] = 0.45 end
if BOT_DIFFICULTY_MEDIUM ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_MEDIUM] = 0.37 end
if BOT_DIFFICULTY_HARD ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_HARD] = 0.31 end
if BOT_DIFFICULTY_UNFAIR ~= nil then DIFFICULTY_REACTION[BOT_DIFFICULTY_UNFAIR] = 0.26 end

-- raw engine functions (global_overrides exports them before loading us)
local raw_GetLocation = _G.OHA_RawGetLocation or CDOTA_Bot_Script.GetLocation
local raw_HasModifier = _G.OHA_RawHasModifier or CDOTA_Bot_Script.HasModifier
local raw_IsIllusion = _G.OHA_RawIsIllusion or CDOTA_Bot_Script.IsIllusion
local o_CanBeSeen = CDOTA_Bot_Script.CanBeSeen
local o_GetUnitList = GetUnitList

local function Now()
	return GameTime()
end

local function Dist2(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return dx * dx + dy * dy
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
	return 0.35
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

local function IsHeroUnit(unit)
	local ok, isHero = pcall(unit.IsHero, unit)
	return ok and isHero == true
end

local function PlayerId(unit)
	local ok, id = pcall(unit.GetPlayerID, unit)
	if ok and id ~= nil and id >= 0 then return id end
	return nil
end

-- Stable key for an enemy hero. Unit handles are not guaranteed to be the same Lua object between
-- API calls, so key by player id (illusions share it with their owner, which is fine here).
local function HeroKey(unit)
	if unit == nil then return nil end
	if not IsHeroUnit(unit) then return nil end
	local id = PlayerId(unit)
	if id == nil then return nil end
	local okName, name = pcall(unit.GetUnitName, unit)
	return tostring(id)..':'..tostring(okName and name or '')
end

local function RawLoc(unit)
	local ok, loc = pcall(raw_GetLocation, unit)
	if ok then return loc end
	return nil
end

-----------------------------------------------------------------------------------------------
-- High ground vision
-----------------------------------------------------------------------------------------------
-- The engine decides what our team sees. On top of that: if an enemy hero is inside the vision range of
-- some of our units, but every one of those stands on LOWER ground, it can't be seen from there (no
-- flying vision). We only ever hide in that case: an enemy revealed by something we don't model (spell
-- vision, Track, Dust, ...) with no ally unit in range stays visible as the engine says.
local HG_TOUCH = 200 -- right next to an ally unit: never hidden (ramp edges, melee range)
local REVEAL_MODIFIERS = {
	'modifier_bounty_hunter_track',
	'modifier_slardar_amplify_damage',
	'modifier_item_dustofappearance',
	'modifier_truesight',
	'modifier_spirit_breaker_charge_of_darkness_vision',
	'modifier_zuus_thundergodswrath_vision_thinker',
	'modifier_rattletrap_rocket_flare',
}
local FLYING_VISION_MODIFIERS = {
	'modifier_night_stalker_darkness',
	'modifier_batrider_firefly',
	'modifier_phoenix_icarus_dive',
}
local bInternal = false -- our own computations need the engine truth
local tEyes, nEyesTime = {}, -1

local function IsFlyingEye(u)
	local okC, isCourier = pcall(u.IsCourier, u)
	if okC and isCourier then
		if IsFlyingCourier == nil then return true end
		local okF, fly = pcall(IsFlyingCourier, u)
		return not okF or fly == true
	end
	local okN, name = pcall(u.GetUnitName, u)
	if okN and name ~= nil and not string.find(name, 'npc_dota_hero_') -- Io is npc_dota_hero_wisp
	and (string.find(name, 'hawk') or string.find(name, 'familiar') or string.find(name, 'wisp')) then
		return true
	end
	for _, m in ipairs(FLYING_VISION_MODIFIERS) do
		local okM, has = pcall(raw_HasModifier, u, m)
		if okM and has then return true end
	end
	return false
end

local EYE_LISTS = {
	UNIT_LIST_ALLIES, UNIT_LIST_ALLIED_HEROES, UNIT_LIST_ALLIED_CREEPS,
	UNIT_LIST_ALLIED_WARDS, UNIT_LIST_ALLIED_BUILDINGS, UNIT_LIST_ALLIED_OTHER,
}
-- refreshed every 0.1 s (GetUnitList is expensive; units move < 60 units in that time)
local function AllyEyes()
	local now = Now()
	if now >= nEyesTime and now - nEyesTime < 0.1 then return tEyes end
	nEyesTime = now
	tEyes = {}
	local seen = {}
	for _, nList in pairs(EYE_LISTS) do
		if nList ~= nil then
			for _, u in pairs(o_GetUnitList(nList) or {}) do
				local loc = RawLoc(u)
				if loc ~= nil then
					local key = math.floor(loc.x)..','..math.floor(loc.y)
					if not seen[key] then
						seen[key] = true
						local okR, r = pcall(u.GetCurrentVisionRange, u)
						if okR and r ~= nil and r > 0 then
							local okL, lvl = pcall(GetHeightLevel, loc)
							tEyes[#tEyes + 1] = { loc = loc, r = r, lvl = okL and lvl or nil, fly = IsFlyingEye(u) }
						end
					end
				end
			end
		end
	end
	return tEyes
end

local function HeightVisible(unit)
	local loc = RawLoc(unit)
	if loc == nil then return true end
	for _, m in ipairs(REVEAL_MODIFIERS) do
		local okM, has = pcall(raw_HasModifier, unit, m)
		if okM and has then return true end
	end
	local okL, lvl = pcall(GetHeightLevel, loc)
	if not okL or lvl == nil then return true end
	local bInRange = false
	for _, e in ipairs(AllyEyes()) do
		local d2 = Dist2(loc, e.loc)
		if d2 <= HG_TOUCH * HG_TOUCH then return true end
		local r = e.r + 50
		if d2 <= r * r then
			bInRange = true
			if e.fly or e.lvl == nil or e.lvl >= lvl then return true end
		end
	end
	-- only hide when the one thing in the way is the cliff
	return not bInRange
end

if o_CanBeSeen ~= nil and GetHeightLevel ~= nil then
	CDOTA_Bot_Script.CanBeSeen = function(self)
		local seen = o_CanBeSeen(self)
		if not seen or bInternal or not Cfg.Enable or not Cfg.HighGroundVision or DotaTime() < 0 then
			return seen
		end
		local now = Now()
		if self._ohaHgT == now then return self._ohaHgV end
		local v = true
		if IsHeroUnit(self) and IsEnemy(self) then
			bInternal = true
			local ok, res = pcall(HeightVisible, self)
			bInternal = false
			v = (not ok) or res == true
		end
		self._ohaHgT = now
		self._ohaHgV = v
		return v
	end
end

-- engine-visible but hidden by the cliff
local function IsHiddenByHeight(unit)
	if not Cfg.Enable or not Cfg.HighGroundVision then return false end
	local okRaw, rawSeen = pcall(o_CanBeSeen, unit)
	if not okRaw or not rawSeen then return false end
	local okW, seen = pcall(unit.CanBeSeen, unit)
	return okW and seen == false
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

-- ungated versions, for the illusion clues below
local raw_IsCastingAbility = CDOTA_Bot_Script.IsCastingAbility
local raw_IsUsingAbility = CDOTA_Bot_Script.IsUsingAbility
local raw_IsChanneling = CDOTA_Bot_Script.IsChanneling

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
-- Fog reaction: enemy heroes that just became visible (+ our own "last seen" memory)
-----------------------------------------------------------------------------------------------
local o_GetNearbyHeroes = CDOTA_Bot_Script.GetNearbyHeroes

local tSeen = {} -- hero key -> { first = t, last = t, delay = d }
local tOurSeen = {} -- player id -> { loc, t }: where WE last saw the hero (high ground aware)
local tHeightHidden = {} -- player id -> time it was engine-visible but hidden by the cliff
local VISIBILITY_GAP = 0.6 -- unseen for longer than this => counts as "appearing" again
local BLINK_JUMP = 550     -- position jump (units) between two frames that counts as a blink
local nLastScan = -1
local BeliefScan -- illusion tracking (below); runs with every scan so the hero is followed frame by frame

local function IsSeen(unit)
	if unit.CanBeSeen == nil then return true end
	local ok, seen = pcall(unit.CanBeSeen, unit)
	return not ok or seen ~= false
end

local function Scan()
	local now = Now()
	if now == nLastScan then return end
	nLastScan = now
	if BeliefScan ~= nil and Cfg.IllusionGuessing then
		local okB, errB = pcall(BeliefScan)
		if not okB and IsDebug and log then log('[humanizer] illusion tracking: %s', tostring(errB)) end
	end
	local list = o_GetUnitList(UNIT_LIST_ENEMY_HEROES)
	if list == nil then return end

	-- group by key: illusions, Meepo clones and Tempest Doubles share their owner's key
	local groups = {}
	for _, unit in pairs(list) do
		local key = HeroKey(unit)
		if key ~= nil then
			local id = PlayerId(unit)
			if IsSeen(unit) then
				local g = groups[key]
				if g == nil then g = { n = 0 }; groups[key] = g end
				g.n = g.n + 1
				local loc = RawLoc(unit)
				if g.n == 1 then g.loc = loc end
				if id ~= nil and loc ~= nil then
					local okI, ill = pcall(raw_IsIllusion, unit)
					if not (okI and ill) or tOurSeen[id] == nil or tOurSeen[id].t ~= now then
						tOurSeen[id] = { loc = loc, t = now }
					end
				end
			elseif id ~= nil and IsHiddenByHeight(unit) then
				tHeightHidden[id] = now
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
				if Dist2(g.loc, s.loc) > BLINK_JUMP * BLINK_JUMP then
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

-- drops enemy heroes we can't know about yet: freshly out of the fog, or only "visible" up a cliff
local function FilterKnown(list)
	if list == nil or not Cfg.Enable or DotaTime() < 0 then return list end
	local bFog = Cfg.FogReaction
	local bHeight = Cfg.HighGroundVision
	if not bFog and not bHeight then return list end
	Scan()
	local now = Now()
	local out = nil
	for i, unit in ipairs(list) do
		local drop = false
		if bHeight and IsHiddenByHeight(unit) then
			drop = true
		elseif bFog then
			local key = HeroKey(unit)
			local s = key and tSeen[key]
			drop = s and (now - s.first) < s.delay
		end
		if drop and out == nil then
			out = {}
			for j = 1, i - 1 do out[j] = list[j] end
		elseif not drop and out ~= nil then
			out[#out + 1] = unit
		end
	end
	return out or list
end

function GetUnitList(nListType)
	local res = o_GetUnitList(nListType)
	if nListType == UNIT_LIST_ENEMY_HEROES or nListType == UNIT_LIST_ENEMIES then
		return FilterKnown(res)
	end
	return res
end

if o_GetNearbyHeroes ~= nil then
	CDOTA_Bot_Script.GetNearbyHeroes = function(self, nRadius, bEnemies, nMode)
		local res = o_GetNearbyHeroes(self, nRadius, bEnemies, nMode)
		if bEnemies and res ~= nil and not IsEnemy(self) then
			return FilterKnown(res)
		end
		return res
	end
end

-- last seen info: an enemy that is only "visible" up a cliff was last seen where WE last saw it
local o_GetHeroLastSeenInfo = GetHeroLastSeenInfo
if o_GetHeroLastSeenInfo ~= nil then
	function GetHeroLastSeenInfo(nPlayerID)
		local info = o_GetHeroLastSeenInfo(nPlayerID)
		if not Cfg.Enable or not Cfg.HighGroundVision or nPlayerID == nil then return info end
		local d = info and info[1]
		if d == nil or d.time_since_seen == nil or d.time_since_seen > 0.5 then return info end
		Scan()
		local now = Now()
		if tHeightHidden[nPlayerID] ~= now then return info end
		local s = tOurSeen[nPlayerID]
		if s ~= nil then
			return { { location = s.loc, time_since_seen = now - s.t } }
		end
		return { { location = d.location, time_since_seen = 30 } }
	end
end

-----------------------------------------------------------------------------------------------
-- Illusions: which one is the real hero?
-----------------------------------------------------------------------------------------------
-- The engine tells every bot which unit is an illusion. A human only knows that from clues:
--   * the hero was alone (no copies visible) and has been followed with the eyes since then
--   * it cast a spell / used an item (illusions can't)
-- The track is lost when the hero leaves our vision, blinks / gets shuffled (Doppelganger, Manta), or
-- a fresh copy pops up right next to it (Juxtapose) and we "lose it in the crowd".
-- Until the team knows, every copy looks like the real hero: IsIllusion() returns false for them.
local tBelief = {} -- hero key -> { known, knownAt, loc, last, n }
local nLastBeliefScan = -1
local SHUFFLE_CHANCE = 0.6       -- chance to lose the real one when a copy spawns next to it
local CROWD_CONFUSION = 0.35     -- per second, while a copy overlaps the real one
local SHUFFLE_MODIFIERS = {
	'modifier_phantom_lancer_doppelwalk_phase',
	'modifier_manta_phase',
	'modifier_item_manta_style',
	'modifier_naga_siren_mirror_image',
}

local function IsCastingRaw(u)
	for _, fn in ipairs({ raw_IsCastingAbility, raw_IsUsingAbility, raw_IsChanneling }) do
		if fn ~= nil then
			local ok, res = pcall(fn, u)
			if ok and res then return true end
		end
	end
	return false
end

function BeliefScan()
	local now = Now()
	if now == nLastBeliefScan then return end
	local dt = (nLastBeliefScan > 0) and (now - nLastBeliefScan) or 0
	nLastBeliefScan = now
	local list = o_GetUnitList(UNIT_LIST_ENEMY_HEROES)
	if list == nil then return end

	local groups = {}
	for _, u in pairs(list) do
		local key = HeroKey(u)
		if key ~= nil and IsSeen(u) then
			local loc = RawLoc(u)
			if loc ~= nil then
				local g = groups[key]
				if g == nil then g = { n = 0, reals = {}, ills = {} }; groups[key] = g end
				g.n = g.n + 1
				local okI, ill = pcall(raw_IsIllusion, u)
				if okI and ill then
					g.ills[#g.ills + 1] = { u = u, loc = loc }
				else
					g.reals[#g.reals + 1] = { u = u, loc = loc }
				end
			end
		end
	end

	for key, g in pairs(groups) do
		local b = tBelief[key]
		if b == nil then b = { known = false, knownAt = 0, last = -100, n = 0 }; tBelief[key] = b end
		local gap = now - b.last
		if gap > VISIBILITY_GAP then b.known = false end -- it was out of sight

		local r = nil
		if #g.reals > 0 then
			r = g.reals[1]
			if b.loc ~= nil then
				for _, cand in ipairs(g.reals) do
					if Dist2(cand.loc, b.loc) < Dist2(r.loc, b.loc) then r = cand end
				end
			end
		end

		if r == nil then
			b.known = false -- only copies in sight: nobody can tell
		elseif #g.ills == 0 then
			if not b.known then b.knownAt = now end
			b.known = true
		else
			if b.known and b.loc ~= nil then
				local allowed = 550 * math.max(gap, 0.03) + 200
				if Dist2(r.loc, b.loc) > allowed * allowed then
					b.known = false -- blinked / shuffled
				else
					for _, m in ipairs(SHUFFLE_MODIFIERS) do
						local okM, has = pcall(raw_HasModifier, r.u, m)
						if okM and has then b.known = false; break end
					end
				end
				if b.known and g.n > b.n then
					for _, c in ipairs(g.ills) do
						if Dist2(c.loc, r.loc) < 300 * 300 then
							if math.random() < SHUFFLE_CHANCE then b.known = false end
							break
						end
					end
				end
				if b.known and dt > 0 then
					for _, c in ipairs(g.ills) do
						if Dist2(c.loc, r.loc) < 90 * 90 then
							if math.random() < CROWD_CONFUSION * dt then b.known = false end
							break
						end
					end
				end
			end
			if not b.known and IsCastingRaw(r.u) then
				-- only the real hero casts: found it (after a reaction time)
				b.known = true
				b.knownAt = now + H.RollReaction()
			end
		end
		if r ~= nil then b.loc = r.loc end
		b.last = now
		b.n = g.n
	end
end

-- true only for enemy illusions the team can tell apart from the real hero right now
function H.IsKnownIllusion(unit)
	if not Cfg.Enable or not Cfg.IllusionGuessing then return true end
	BeliefScan()
	local key = HeroKey(unit)
	local b = key and tBelief[key]
	if b == nil or not b.known or b.loc == nil or Now() < b.knownAt then return false end
	local loc = RawLoc(unit)
	if loc == nil then return false end
	return Dist2(loc, b.loc) > 60 * 60
end

local o_IsIllusion = CDOTA_Bot_Script.IsIllusion
CDOTA_Bot_Script.IsIllusion = function(self)
	local real = o_IsIllusion(self)
	if not real or not Cfg.Enable or not Cfg.IllusionGuessing or not IsEnemy(self) then return real end
	return H.IsKnownIllusion(self)
end

-- the illusion modifiers are the same tell
local ILLUSION_MODIFIERS = {
	modifier_illusion = true,
	modifier_phantom_lancer_doppelwalk_illusion = true,
	modifier_phantom_lancer_juxtapose_illusion = true,
	modifier_darkseer_wallofreplica_illusion = true,
	modifier_terrorblade_conjureimage = true,
	modifier_naga_siren_mirror_image = true,
	modifier_item_manta_style_illusion = true,
}
local o_HasModifier = CDOTA_Bot_Script.HasModifier
CDOTA_Bot_Script.HasModifier = function(self, sModifierName)
	local res = o_HasModifier(self, sModifierName)
	if res and ILLUSION_MODIFIERS[sModifierName] and Cfg.Enable and Cfg.IllusionGuessing and IsEnemy(self) then
		return H.IsKnownIllusion(self)
	end
	return res
end

-----------------------------------------------------------------------------------------------
-- Last plain order of every unit
-----------------------------------------------------------------------------------------------
-- The hero spell code calls Fu.SetQueuePtToINT (= Action_ClearActions) right before it queues a cast.
-- When we hold that cast back (decision time, unseen target), the bot would be left without any order
-- and stand still until its mode issues the next one. RestoreOrder gives it back what it was doing.
local ORDER_FUNCS = { 'Action_MoveToLocation', 'Action_MoveDirectly', 'Action_AttackMove', 'Action_AttackUnit', 'Action_MoveToUnit' }
local RESTORE_WINDOW = 1.5
local bRestoring = false

for _, sName in ipairs(ORDER_FUNCS) do
	local original = CDOTA_Bot_Script[sName]
	if original ~= nil then
		CDOTA_Bot_Script[sName] = function(self, arg, ...)
			if not bRestoring and type(self) == 'table' then
				self._ohaLastOrder = { name = sName, arg = arg, n = select('#', ...), a1 = (...), t = Now() }
			end
			return original(self, arg, ...)
		end
	end
end

local function RestoreOrder(self)
	if type(self) ~= 'table' then return end
	local o = self._ohaLastOrder
	if o == nil or Now() - o.t > RESTORE_WINDOW or o.arg == nil then return end
	if type(o.arg) == 'table' then
		local okNull, isNull = pcall(o.arg.IsNull, o.arg)
		local okAlive, alive = pcall(o.arg.IsAlive, o.arg)
		if not okNull or isNull or not okAlive or not alive then return end
	end
	local fn = CDOTA_Bot_Script[o.name] -- outermost: fog rules still apply
	if fn == nil then return end
	bRestoring = true
	if o.n > 0 then pcall(fn, self, o.arg, o.a1) else pcall(fn, self, o.arg) end
	bRestoring = false
end

-----------------------------------------------------------------------------------------------
-- Orders on enemy heroes we can't see
-----------------------------------------------------------------------------------------------
-- The engine accepts attack / move / cast orders on a cached handle of a hero in the fog (or up a
-- cliff) and walks the bot straight to its real position. A human can only go where it was last seen.
local function IsUnseenEnemyHero(unit)
	if unit == nil or type(unit) ~= 'table' or not Cfg.Enable then return false end
	if not IsHeroUnit(unit) or not IsEnemy(unit) then return false end
	return not IsSeen(unit)
end

local function LastSeenLocation(unit)
	local id = PlayerId(unit)
	if id == nil then return nil end
	local info = GetHeroLastSeenInfo(id)
	local d = info and info[1]
	return d and d.location or nil
end

local function WrapUnitOrder(sName, sMoveName)
	local original = CDOTA_Bot_Script[sName]
	local move = CDOTA_Bot_Script[sMoveName]
	if original == nil then return end
	CDOTA_Bot_Script[sName] = function(self, hUnit, ...)
		if IsUnseenEnemyHero(hUnit) then
			local vLoc = LastSeenLocation(hUnit)
			if vLoc ~= nil and move ~= nil then
				return CDOTA_Bot_Script[sMoveName](self, vLoc)
			end
			return
		end
		return original(self, hUnit, ...)
	end
end

for _, prefix in ipairs({ 'Action_', 'ActionPush_', 'ActionQueue_' }) do
	WrapUnitOrder(prefix..'AttackUnit', prefix..'MoveToLocation')
	WrapUnitOrder(prefix..'MoveToUnit', prefix..'MoveToLocation')
end

-----------------------------------------------------------------------------------------------
-- Decision time for spells on enemy heroes
-----------------------------------------------------------------------------------------------
-- Seeing something (reaction above) is not the same as clicking the spell on it. The first time a bot
-- wants to cast X on enemy Y a short decision delay starts; the cast only goes out if the bot still
-- wants it when the delay is over (Consider functions run every think, so that's the normal case).
local tDecision = {}
local nDecisionPrune = 0
local DECISION_GAP = 1.0 -- no request for this long: a later one is a new decision

local function DecisionDelay()
	if type(Cfg.DecisionTime) == 'number' then
		return math.max(0, Cfg.DecisionTime + Jitter[1] + math.random() * (Jitter[2] - Jitter[1]))
	end
	return H.RollReaction()
end

local function DecisionReady(self, hAbility, sTargetKey)
	if not Cfg.Enable or not Cfg.DecisionTime or DotaTime() < 0 then return true end
	local now = Now()
	if now > nDecisionPrune then
		nDecisionPrune = now + 10
		for k, s in pairs(tDecision) do
			if now - s.last > 3 then tDecision[k] = nil end
		end
	end
	local okN, sAbility = pcall(hAbility.GetName, hAbility)
	local k = tostring(PlayerId(self))..'|'..tostring(okN and sAbility or hAbility)..'|'..sTargetKey
	local s = tDecision[k]
	if s == nil or (now - s.last) > DECISION_GAP then
		s = { first = now, last = now, delay = DecisionDelay() }
		tDecision[k] = s
	end
	s.last = now
	return (now - s.first) >= s.delay
end

-- Combos (blink -> echo slam) are queued in one frame, and the later casts often have no target of their own.
-- Holding back only the blink would cast the ultimate on the spot, so a queued sequence is one decision:
-- it goes out completely or not at all. Action_ClearActions starts a new sequence.
local o_ClearActions = CDOTA_Bot_Script.Action_ClearActions
if o_ClearActions ~= nil then
	CDOTA_Bot_Script.Action_ClearActions = function(self, ...)
		if type(self) == 'table' then self._ohaSeq = nil end
		return o_ClearActions(self, ...)
	end
end

local function Sequence(self)
	local now = Now()
	local s = self._ohaSeq
	if s == nil or s.t ~= now then
		s = { t = now, held = false, go = false, queued = false }
		self._ohaSeq = s
	end
	return s
end

local function HoldBack(self, seq, bRestore)
	seq.held = true
	if seq.queued then
		seq.queued = false
		if o_ClearActions ~= nil then o_ClearActions(self, false) end
	end
	if bRestore then RestoreOrder(self) end
end

local function WrapCastOnEntity(prefix)
	local sName = prefix..'UseAbilityOnEntity'
	local original = CDOTA_Bot_Script[sName]
	if original == nil then return end
	local bQueue = prefix == 'ActionQueue_'
	local bRestore = prefix ~= 'ActionPush_' -- a push doesn't clear the current order, nothing to restore
	CDOTA_Bot_Script[sName] = function(self, hAbility, hTarget, ...)
		if not Cfg.Enable then return original(self, hAbility, hTarget, ...) end
		local seq = Sequence(self)
		if bQueue and seq.held then return end
		if hAbility ~= nil and hTarget ~= nil and type(hTarget) == 'table'
		and IsHeroUnit(hTarget) and IsEnemy(hTarget) then
			local key = HeroKey(hTarget)
			if not IsSeen(hTarget)
			or (key ~= nil and not (bQueue and seq.go) and not DecisionReady(self, hAbility, key)) then
				HoldBack(self, seq, bRestore)
				return
			end
			seq.go = true
		end
		if bQueue then seq.queued = true end
		return original(self, hAbility, hTarget, ...)
	end
end

local function WrapCastOnLocation(prefix)
	local sName = prefix..'UseAbilityOnLocation'
	local original = CDOTA_Bot_Script[sName]
	if original == nil then return end
	local bQueue = prefix == 'ActionQueue_'
	local bRestore = prefix ~= 'ActionPush_'
	CDOTA_Bot_Script[sName] = function(self, hAbility, vLoc, ...)
		if not Cfg.Enable then return original(self, hAbility, vLoc, ...) end
		local seq = Sequence(self)
		if bQueue and seq.held then return end
		if vLoc == nil then -- GetLocation / GetExtrapolatedLocation of a target that just went into the fog
			HoldBack(self, seq, bRestore)
			return
		end
		if hAbility ~= nil and Cfg.DecisionTime and not IsEnemy(self) then
			-- aimed at (or next to) an enemy hero we see: same decision time
			local best, bestD2 = nil, 400 * 400
			for _, u in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
				local loc = RawLoc(u)
				if loc ~= nil then
					local d2 = Dist2(loc, vLoc)
					if d2 < bestD2 then best, bestD2 = u, d2 end
				end
			end
			local key = best and HeroKey(best)
			if key ~= nil then
				if not (bQueue and seq.go) and not DecisionReady(self, hAbility, key) then
					HoldBack(self, seq, bRestore)
					return
				end
				seq.go = true
			end
		end
		if bQueue then seq.queued = true end
		return original(self, hAbility, vLoc, ...)
	end
end

for _, prefix in ipairs({ 'Action_', 'ActionPush_', 'ActionQueue_' }) do
	WrapCastOnEntity(prefix)
	WrapCastOnLocation(prefix)
end

for _, sName in ipairs({ 'UseAbility', 'UseAbilityOnTree', 'Delay', 'AttackUnit', 'AttackMove',
	'MoveToLocation', 'MoveDirectly', 'MoveToUnit' }) do
	local original = CDOTA_Bot_Script['ActionQueue_'..sName]
	if original ~= nil then
		CDOTA_Bot_Script['ActionQueue_'..sName] = function(self, ...)
			local seq = Sequence(self)
			if seq.held then return end
			seq.queued = true
			return original(self, ...)
		end
	end
end

H.Config = Cfg
_G.__OHA_V2_HUMANIZER_LOADED = true
_G.__OHA_V2_HUMANIZER = H
return H
