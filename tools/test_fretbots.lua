-- Runs the real bots/fretbots.lua through simulated matches with a mocked server API.
-- Run from repo root:  luajit tools/test_fretbots.lua
-- Each scenario needs a fresh Lua state (FretBots keeps everything in globals), so the script calls itself.
package.path = './?.lua;' .. package.path
io.stdout:setvbuf('no')
local print = print -- FretBots replaces the global one

if arg[1] == nil then
	local bFailed = false
	for _, s in ipairs({ 'humans_vs_bots', 'late_vote', 'mixed_team', 'three_humans', 'both_sides', 'no_vote', 'high_difficulty' }) do
		print('== ' .. s)
		if os.execute((arg[-1] or 'luajit') .. ' ' .. arg[0] .. ' ' .. s) ~= 0 then bFailed = true end
	end
	print(bFailed and 'FAILED' or 'ALL PASSED')
	os.exit(bFailed and 1 or 0)
end
local SCENARIO = arg[1]

---------------------------------------------------------------- engine
math.randomseed(42)
local now, state, started, thinker = 0, 3, nil, nil
local listeners, errors, chat, entities = {}, {}, {}, {}

DOTA_GAMERULES_STATE_HERO_SELECTION, DOTA_GAMERULES_STATE_PRE_GAME = 3, 8
DOTA_GAMERULES_STATE_GAME_IN_PROGRESS, DOTA_GAMERULES_STATE_POST_GAME, DOTA_GAMERULES_STATE_DISCONNECT = 10, 11, 12
DOTA_TEAM_GOODGUYS, DOTA_TEAM_BADGUYS, DOTA_MAX_PLAYERS = 2, 3, 64
DOTA_UNIT_TARGET_HERO, DOTA_UNIT_TARGET_BUILDING, FIND_UNITS_EVERYWHERE, FIND_ANY_ORDER = 1, 4, -1, 0
DOTA_ModifyGold_HeroKill = 12
GetScriptDirectory = nil

function RandomInt(a, b) return math.random(a, b) end
function RandomFloat(a, b) return a + math.random() * (b - a) end
function class(t) t.__index = t; return t end
function Vector(x, y) return { x = x, y = y } end
function Time() return now end
function GetSystemTime() return '12:34:56' end
function DoUniqueString(s) DoUniqueCount = (DoUniqueCount or 0) + 1; return s .. DoUniqueCount end
function Dynamic_Wrap(o, name) return o[name] end
function ListenToGameEvent(name, fn, ctx) listeners[name] = listeners[name] or {}; table.insert(listeners[name], { fn, ctx }) end
function SpawnEntityFromTableSynchronous() return { SetThink = function(_, fn, ctx) thinker = function() ctx[fn](ctx) end end } end
function EntIndexToHScript(i) return entities[i] end
function EmitGlobalSound() end
function DeepPrintTable() end
function CreateHTTPRequest() return nil end
function CalcDistanceBetweenEntityOBB(a, b) return math.sqrt((a.pos.x - b.pos.x) ^ 2 + (a.pos.y - b.pos.y) ^ 2) end
Entities = { FindByName = function() return { GetMoveSpeedModifier = function() return 290 end, GetBaseMoveSpeed = function() return 290 end } end }
GameRules = {
	State_Get = function() return state end,
	GetGameTime = function() return now end,
	GetDOTATime = function(_, _, bNegative)
		local t = started and now - started or -60
		return (bNegative or t > 0) and t or 0
	end,
	SendCustomMessage = function(_, m) chat[#chat + 1] = m end,
	PlayerHasCustomGameHostPrivileges = function(_, p) return p.id == HostID() end,
}
local function Fire(name, event)
	for _, l in ipairs(listeners[name] or {}) do
		local ok, err = xpcall(function() l[1](l[2], event) end, debug.traceback)
		if not ok then errors[#errors + 1] = name .. ': ' .. err end
	end
end

---------------------------------------------------------------- players
local players, kills = {}, { [2] = 0, [3] = 0 }
local function minutes() return math.max(1 / 60, (started and now - started or 0) / 60) end
local Hero = {}
Hero.__index = Hero
for name, v in pairs({ IsHero = true, IsRealHero = true, IsIllusion = false, IsClone = false, IsAlive = true, IsTower = false,
	IsBuilding = false, HasModifier = false, HasRoomForItem = true, GetBaseStrength = 20, GetBaseAgility = 20, GetAgility = 20,
	GetBaseIntellect = 20, GetPhysicalArmorBaseValue = 3, GetBaseMagicalResistanceValue = 25, GetStrengthGain = 2,
	GetAgilityGain = 2, GetIntellectGain = 2, GetBaseHealthRegen = 1, GetPrimaryAttribute = 0, GetDeathXP = 100,
	GetBaseAttackRange = 150, GetLevel = 5, GetCurrentXP = 2000 }) do
	Hero[name] = function() return v end
end
for _, name in ipairs({ 'ModifyStrength', 'ModifyAgility', 'ModifyIntellect', 'SetPhysicalArmorBaseValue', 'SetBaseHealthRegen',
	'SetBaseMagicalResistanceValue', 'AddExperience', 'AddNewModifier', 'RemoveModifierByName', 'SetCustomDeathXP' }) do
	Hero[name] = function() end
end
function Hero:GetName() return self.name end
Hero.GetUnitName = Hero.GetName
function Hero:GetPlayerID() return self.id end
Hero.GetMainControllingPlayer = Hero.GetPlayerID
function Hero:GetTeam() return self.team end
function Hero:GetBaseManaRegen() return self.manaRegen or 0.5 end
function Hero:SetBaseManaRegen(v) self.manaRegen = v end
function Hero:GetGold() return 0 end
function Hero:ModifyGold() end
function Hero:GetItemInSlot(i) return self.items[i] end
function Hero:RemoveItem(it) for i, v in pairs(self.items) do if v == it then self.items[i] = nil end end end
function Hero:AddItem(it) self.items[string.find(it.name, 'enhancement') and 17 or 16] = it end
function CreateItem(name)
	return { name = name, level = 1, SetPurchaseTime = function() end, GetName = function(s) return s.name end,
		SetLevel = function(s, l) s.level = l end }
end

function HostID() for _, p in ipairs(players) do if p.human then return p.id end end end
local function OnTeam(team) local t = {}; for _, p in ipairs(players) do if p.team == team then t[#t + 1] = p end end; return t end
local function P(id) return players[id + 1] end
PlayerResource = {
	GetSteamID = function(_, id) return P(id) and P(id).human and 'steam' .. id or 'none' end,
	GetSteamAccountID = function(_, id) return P(id) and P(id).human and 1000 + id or 0 end,
	GetPlayerCount = function() return #players end,
	GetPlayerCountForTeam = function(_, team) return #OnTeam(team) end,
	GetNthPlayerIDOnTeam = function(_, team, n) local p = OnTeam(team)[n + (INDEX_FROM_ZERO and 1 or 0)]; return p and p.id or -1 end,
	GetPlayer = function(_, id) 
		if not P(id) or (BOTS_WITHOUT_PLAYER and not P(id).human) then return nil end
		return { id = id, GetAssignedHero = function() return not P(id).loading and P(id).hero or nil end }
	end,
	GetSelectedHeroEntity = function(_, id) return P(id) and not P(id).loading and P(id).hero or nil end,
	GetTeam = function(_, id) return P(id).team end,
	GetPlayerName = function(_, id) return 'Player' .. id end,
	GetTeamKills = function(_, team) return kills[team] or 0 end,
	GetKills = function() return 0 end, GetDeaths = function() return 1 end, GetAssists = function() return 0 end,
	GetLevel = function() return 5 end,
	GetNetWorth = function(_, id) return P(id).gpm * minutes() + P(id).bonus end,
	GetGoldPerMin = function(_, id) return P(id).gpm + P(id).bonus / minutes() end,
	GetXPPerMin = function(_, id) return P(id).gpm end,
	ModifyGold = function(_, id, n) P(id).bonus = P(id).bonus + n end,
	GetConnectionState = function() return 0 end,
}
function FindUnitsInRadius(_, _, _, _, _, what)
	local t = {}
	if what == DOTA_UNIT_TARGET_HERO then
		for _, p in ipairs(players) do if not p.loading then t[#t + 1] = p.hero end end
	else
		for _, side in ipairs({ { 2, 'dota_goodguys_tower1_', -1 }, { 3, 'dota_badguys_tower1_', 1 } }) do
			for lane, pos in pairs({ top = { -6000, 6000 }, mid = { 500, 500 }, bot = { 6000, -6000 } }) do
				t[#t + 1] = { pos = { x = pos[1] + side[3] * 500, y = pos[2] + side[3] * 500 },
					GetTeam = function() return side[1] end, GetName = function() return side[2] .. lane end }
			end
		end
	end
	return t
end

-- lanes: Radiant safe lane = bot, Dire safe lane = top
local LANE_POS = { top = Vector(-6000, 6000), mid = Vector(0, 0), bot = Vector(6000, -6000) }
local HEROES = { [2] = { { 'antimage', 'bot' }, { 'lina', 'mid' }, { 'axe', 'top' }, { 'earthshaker', 'top' }, { 'witch_doctor', 'bot' } },
	[3] = { { 'juggernaut', 'top' }, { 'zuus', 'mid' }, { 'tidehunter', 'bot' }, { 'lion', 'bot' }, { 'crystal_maiden', 'top' } } }
local function AddTeam(team, humanPos)
	for pos = 1, 5 do
		local p = { id = #players, team = team, human = humanPos[pos] == true, gpm = humanPos[pos] and 450 or 380, bonus = 0, pos = pos }
		p.hero = setmetatable({ name = 'npc_dota_hero_' .. HEROES[team][pos][1], id = p.id, team = team, items = {}, idx = p.id + 100,
			pos = LANE_POS[HEROES[team][pos][2]] }, Hero)
		players[#players + 1] = p
		entities[p.id + 100] = p.hero
	end
end

---------------------------------------------------------------- match control
local function Run(seconds)
	for _ = 1, seconds do now = now + 1; thinker() end
end
local function SetState(s) state = s; if s == 10 then started = now end; Fire('game_rules_state_change', {}) end
local function Say_(id, text) Fire('player_chat', { playerid = id, text = text, teamonly = 0 }) end
local function Kill(victim, killer)
	kills[killer.team] = kills[killer.team] + 1
	Fire('entity_killed', { entindex_killed = victim.hero.idx, entindex_attacker = killer.hero.idx })
end
local function Destroy(name, team)
	entities[999] = { IsTower = function() return true end, IsBuilding = function() return true end, IsHero = function() return false end,
		GetClassname = function() return 'npc_dota_tower' end, GetTeam = function() return team end,
		GetTeamNumber = function() return team end, GetName = function() return name end }
	Fire('entity_killed', { entindex_killed = 999 })
end

local fails = 0
local function check(ok, what)
	print((ok and 'ok    ' or 'FAIL  ') .. what)
	if not ok then fails = fails + 1 end
end
local function Start(vote, onPreGame)
	dofile('bots/fretbots.lua')
	Timers.HandleEventError = function(_, _, name, err) errors[#errors + 1] = 'timer ' .. tostring(name) .. ': ' .. tostring(err) end
	Run(10)
	if vote then Say_(HostID(), vote) end
	Run(80)
	SetState(DOTA_GAMERULES_STATE_PRE_GAME)
	if onPreGame then onPreGame() end
	Run(90)
	SetState(DOTA_GAMERULES_STATE_GAME_IN_PROGRESS)
end
local function Bonus(team) local n = 0; for _, p in ipairs(OnTeam(team)) do if not p.human then n = n + p.bonus end end; return n end
local function Roles(team)
	local t = {}
	for i, b in ipairs(AllBots[team]) do t[i] = b.name:gsub('npc_dota_hero_', '') .. b.stats.role end
	return table.concat(t, ' ')
end
local ALL = { true, true, true, true, true }

---------------------------------------------------------------- scenarios
if SCENARIO == 'humans_vs_bots' then
	AddTeam(2, ALL); AddTeam(3, {})
	Start('2')
	check(Settings.difficulty == 2 and Flags.isSettingsFinalized, 'the chat vote sets the difficulty')
	check(BotTeam == 3 and HumanTeam == 2, 'bot and human team are known')
	check(Bonus(3) > 0, 'start gold given')
	Run(61)
	check(players[6].hero.manaRegen >= 0.5, 'mana regen stays at or above the hero\'s own')
	Run(60)
	check(Roles(3) == 'juggernaut1 zuus2 tidehunter3 lion4 crystal_maiden5', 'roles by lane and hero: ' .. Roles(3))
	Run(8 * 60)
	check(players[6].hero.items[16] ~= nil and players[6].hero.items[17] ~= nil, 'tier 1 neutral item and enhancement given')
	local offset = Settings.gpm.offset
	for _ = 1, 15 do Kill(players[6], players[1]) end
	check(players[6].hero.stats.humanKillAdvantage == 15, 'kill advantage is counted')
	check(Settings.gpm.offset > offset, 'rubber band: humans far ahead in kills raise the GPM target')
	Run(43 * 60)
	local bAll, bLevel = true, true
	for i = 6, 10 do
		if players[i].hero.stats.neutralsFound ~= 4 then bAll = false end
	end
	check(bAll, 'every bot has a tier 4 neutral item at 53 min')
	check(GameState:GetThrottle() == nil, 'no throttle without a building lead')
	for _, lane in ipairs({ 'top', 'mid', 'bot' }) do for tier = 1, 3 do Destroy('dota_goodguys_tower' .. tier .. '_' .. lane, 2) end end
	for i = 6, 10 do players[i].gpm = 450 - players[i].bonus / minutes() end
	check(GameState:GetThrottle() == nil, 'building lead but even net worth: still full bonuses')
	for i = 6, 10 do players[i].gpm = 900 end
	local throttle, team = GameState:GetThrottle()
	check(throttle ~= nil and throttle < 1 and team == 3, 'building and net worth lead: bonuses are throttled for the bot team')

elseif SCENARIO == 'late_vote' then
	-- FretBots loaded right before pre-game: the stats tables are built before the vote is over
	AddTeam(2, ALL); AddTeam(3, {})
	dofile('bots/fretbots.lua')
	SetState(DOTA_GAMERULES_STATE_PRE_GAME)
	Run(10); Say_(0, '1'); Run(60)
	SetState(DOTA_GAMERULES_STATE_GAME_IN_PROGRESS)
	local stats = players[6].hero.stats
	check(Settings.difficulty == 1, 'vote counted')
	check(math.abs(stats.chance.levels - 0.06) < 1e-6, 'death award chances follow the vote: ' .. stats.chance.levels)
	Run(6 * 60)
	check(stats.neutralsFound == 1, 'tier 1 found')
	Say_(0, '!set difficulty 8')
	check(Settings.difficulty == 8 and stats.neutralsFound == 1, 'difficulty changed mid-game, found tiers are kept')
	check(math.abs(stats.chance.levels - 0.1) < 1e-6 and Settings.deathBonus.maxAwards > 2, 'award chances and count follow')
	Say_(0, '!diff 7')
	check(Settings.difficulty == 7, '!diff works')
	Run(45 * 60)
	check(stats.neutralsFound == 4, 'bots still get all later neutral tiers')
	check(players[6].hero.items[17].level == 1, 'tier 4 enhancement has level 1')

elseif SCENARIO == 'mixed_team' then
	-- three humans with a carry and a hard support bot against five bots
	AddTeam(2, { false, true, true, true, false }); AddTeam(3, {})
	Start('5')
	check(BotTeam == 3 and HumanTeam == 2, 'bot and human team are known')
	check(Settings.allyScaleTeam == 2 and Settings.allyScale == 0.5, 'ally scale applies to the bots next to the humans')
	check(#chat <= 9, 'only the necessary chat lines before the horn: ' .. #chat)
	-- the bots print their own commands (!sp)
	local botLine = require('bots/funclib/systems/localization').Get('commands')
	local text, missing = botLine .. table.concat(chat, '\n'), {}
	local notListed = { goodsound = 1, badsound = 1, playsound = 1, difficulty = 1, speak = 1, disablegpt = 1 } -- long names; no AI chat in v2
	local list = io.open('bots/fretbots/settings.lua'):read('*a'):match('local chatCommands =%s*(%b{})'):gsub('%-%-[^\n]*', '')
	for command in list:gmatch("'(%w+)'") do
		if not notListed[command] and not text:find('!' .. command .. '%f[%W]') then missing[#missing + 1] = command end
	end
	check(#missing == 0, 'the command list is complete ' .. table.concat(missing, ' '))
	Run(120)
	check(Roles(2) == 'antimage1 witch_doctor5', 'both ally bots are kept with their roles: ' .. Roles(2))
	for _ = 1, 20 do Kill(players[6], players[2]) end
	local ally, enemy = players[1].hero, players[6].hero
	check(DynamicDifficulty:SettingsFor(enemy, 'gpm').offset > DynamicDifficulty:SettingsFor(ally, 'gpm').offset,
		'the rubber band only helps the bot team')
	Run(16 * 60)
	local level = ally.items[17] and ally.items[17].level
	check(ally.stats.neutralsFound == 2 and (level == 1 or level == 2), 'ally bots get neutral items')

elseif SCENARIO == 'three_humans' then
	-- three humans + two bots against five bots: argument = side of the humans and the two bot positions
	if arg[2] == nil then
		for _, side in ipairs({ 2, 3 }) do
			for a = 1, 4 do
				for b = a + 1, 5 do
					local bOk = true
					for base = 0, 1 do -- first index of GetNthPlayerIDOnTeam: undocumented
						bOk = os.execute(string.format('%s %s three_humans %d %d %d %d', arg[-1] or 'luajit', arg[0], side, a, b, base)) == 0 and bOk
					end
					check(bOk, string.format('humans %s, ally bots pos %d and %d', side == 2 and 'Radiant' or 'Dire', a, b))
				end
			end
		end
		os.exit(fails == 0 and 0 or 1)
	end
	local verbose = check
	check = function(ok, what) if not ok then verbose(ok, what) end end
	BOTS_WITHOUT_PLAYER, INDEX_FROM_ZERO = true, arg[5] == '0'
	local side, a, b = tonumber(arg[2]), tonumber(arg[3]), tonumber(arg[4])
	local humanPos = { true, true, true, true, true }
	humanPos[a], humanPos[b] = false, false
	AddTeam(2, side == 2 and humanPos or {}); AddTeam(3, side == 3 and humanPos or {})
	local GPM = { 600, 560, 450, 330, 270 }
	for _, p in ipairs(players) do p.gpm = GPM[p.pos] end
	-- one of the humans loads slowly
	local slow
	for _, p in ipairs(players) do if p.human then slow = p end end
	slow.loading = true
	Start('2', function() Run(8); slow.loading = false end)
	check(#AllHumanPlayers == 3, 'all three humans are known')
	local enemySide = 5 - side
	check(HumanTeam == side and BotTeam == enemySide, 'teams are known')
	check(Settings.allyScaleTeam == side and Settings.allyScale == 0.5, 'ally scale is on the side of the humans')
	Run(30)
	check(#AllBots[side] == 2 and AllBots[side][1].stats.role == a and AllBots[side][2].stats.role == b, 'ally bots: ' .. Roles(side))
	check(#AllBots[enemySide] == 5, 'enemy bots: ' .. Roles(enemySide))
	local gpm = DataTables:GetPerMinuteTables()
	for pos = 1, 5 do
		local r = gpm[pos] / GPM[pos]
		check(r > 0.9 and r < 1.1, string.format('pos %d bots are measured against pos %d income, got %.0f', pos, pos, gpm[pos]))
	end
	Run(53 * 60)
	for team = 2, 3 do
		for _, bot in ipairs(AllBots[team]) do
			check(bot.stats.neutralsFound == 4 and bot.items[16] ~= nil, bot.name .. ' has all neutral tiers')
		end
	end

elseif SCENARIO == 'both_sides' then
	AddTeam(2, { false, true, false, false, false }); AddTeam(3, { false, true, false, false, false })
	Start('5')
	check(BotTeam == 0 and Settings.allyScaleTeam == nil, 'one human on each side: no bot team, no ally penalty')
	Run(10 * 60)
	local r, d = Bonus(2), Bonus(3)
	check(r > 0 and d > 0 and math.max(r, d) / math.min(r, d) < 1.5, string.format('similar bonuses on both sides (%d / %d)', r, d))
	for _ = 1, 20 do Kill(players[6], players[2]) end
	check(Settings.gpm.offset == 0 and GameState:GetThrottle() == nil, 'neither side gets a rubber band or throttle')

elseif SCENARIO == 'no_vote' then
	package.loaded['game/customize_v2/general'] = dofile('bots/customize/general.lua')
	package.loaded['game/customize_v2/general'].Fretbots.Allow_To_Vote = false
	package.loaded['game/customize_v2/general'].Fretbots.Rubber_Band = false
	AddTeam(2, { true, true, false, false, false }); AddTeam(3, {})
	Start(nil)
	check(Settings.difficulty == 2, 'default difficulty without a vote')
	check(Settings.allyScaleTeam == 2, 'Default_Ally_Scale also applies without a vote')
	for _ = 1, 20 do Kill(players[6], players[1]) end
	check(Settings.gpm.offset == 0, 'Rubber_Band = false turns the rubber band off')
	Run(30 * 60)

elseif SCENARIO == 'high_difficulty' then
	AddTeam(2, ALL); AddTeam(3, {})
	Start('10')
	check(Settings.difficultyScale == 2 and Settings.lowDifficultyFactor == 1, 'difficulty 10 keeps the original tuning')
	check(Settings.deathBonus.maxAwards == 5, 'more awards per death from difficulty 5 up')
	for m = 1, 40 do Run(60); if m % 3 == 0 then Kill(players[6 + m % 5], players[1 + m % 5]) end end
	check(Bonus(3) > 5000, 'bots keep getting catch-up gold: ' .. Bonus(3))
end

for i = 1, math.min(#errors, 5) do print('      ' .. errors[i]) end
check(#errors == 0, 'no script errors (' .. #errors .. ')')
os.exit(fails == 0 and 0 or 1)
