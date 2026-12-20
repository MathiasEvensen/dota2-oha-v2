-- Offline test for Fu.GetIgnorableIllusions, Fu.IsLocNearOurBuilding and Fu.GetDefendPriority
-- (bots/funclib/general_utils/bot_mode.lua) with a mocked bot API.
-- Run from repo root:  luajit tools/test_illusions_defend.lua
package.path = './?.lua;' .. package.path

BOT_MODE_ATTACK, BOT_MODE_FARM = 2, 3
UNIT_LIST_ALLIED_HEROES = 1
DAMAGE_TYPE_PHYSICAL = 1
local TEAM, ENEMY = 2, 3
function GetTeam() return TEAM end
function GetOpposingTeam() return ENEMY end
function DotaTime() return 900 end

local function dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
local function loc(u) return { x = u.x, y = u.y } end
function GetUnitToUnitDistance(a, b) return dist(a, b) end
function GetUnitToLocationDistance(a, v) return dist(a, v) end

local function Unit(t)
	t.alive = t.alive ~= false
	function t:IsNull() return false end
	function t:IsAlive() return self.alive end
	function t:GetLocation() return loc(self) end
	function t:IsIllusion() return self.illusion == true end
	function t:HasModifier(m) return self.mods ~= nil and self.mods[m] == true end
	function t:GetActiveMode() return self.mode or BOT_MODE_FARM end
	function t:GetAttackTarget() return self.target end
	function t:GetHealth() return self.hp or 1000 end
	function t:GetMaxHealth() return self.maxHp or 1000 end
	function t:GetHealthRegen() return 0 end
	function t:GetActualIncomingDamage(n) return n end
	return t
end

-- world
local allies, illusions, realEnemies, lastSeen = {}, {}, {}, {}
local towers, barracks, ancient = {}, {}, nil
function GetTower(team, i) return team == TEAM and towers[i] or nil end
function GetBarracks(team, i) return team == TEAM and barracks[i] or nil end
function GetAncient(team) return team == TEAM and ancient or nil end
function GetTeamPlayers(team) return team == ENEMY and { 10, 11 } or { 0, 1 } end
function IsHeroAlive() return true end
function GetHeroLastSeenInfo(id) return lastSeen[id] and { lastSeen[id] } or nil end
function GetUnitList(t) return t == UNIT_LIST_ALLIED_HEROES and allies or {} end

local Fu = { Customize = {} }
dofile('bots/funclib/general_utils/bot_mode.lua')(Fu)
local function near(list, v, r)
	local out = {}
	for _, u in ipairs(list) do if dist(u, v) <= r then table.insert(out, u) end end
	return out
end
function Fu.GetIllusionsNearLoc(v, r) return near(illusions, v, r) end
function Fu.GetAlliesNearLoc() error('LAN-unsafe GetTeamMember path must not be used') end
function Fu.GetEnemiesNearLoc(v, r) return near(realEnemies, v, r) end
function Fu.GetLocationToLocationDistance(a, b) return dist(a, b) end
function Fu.GetUnitListTotalAttackDamage(_, list, t)
	local n = 0
	for _, u in ipairs(list) do n = n + (u.dps or 20) * t end
	return n
end

local fails = 0
local function check(c, m) print((c and 'ok:   ' or 'FAIL: ') .. m); if not c then fails = fails + 1 end end

local bot = Unit { x = 0, y = 0, hp = 1000 }
allies = { bot }
local illu = Unit { x = 300, y = 0, illusion = true }
illusions = { illu }

-- not busy with it yet
check(Fu.GetIgnorableIllusions(bot, false) == nil, 'bot farming, illusion just standing there: nothing to do')
bot.target = illu
local t = Fu.GetIgnorableIllusions(bot, false)
check(t ~= nil and #t == 1, 'alone and hitting an illusion: ignore it')
bot.target = nil
check(Fu.GetIgnorableIllusions(bot, true) ~= nil, 'already ignoring: stays on while we are no longer hitting it')
bot.mode = BOT_MODE_ATTACK
check(Fu.GetIgnorableIllusions(bot, false) ~= nil, 'attack mode with only illusions around counts as busy')
bot.mode = nil

-- not alone
local ally = Unit { x = 800, y = 0 }
allies = { bot, ally }
check(Fu.GetIgnorableIllusions(bot, true) == nil, 'an ally hero within 1200: fight normally')
ally.x = 2000
check(Fu.GetIgnorableIllusions(bot, true) ~= nil, 'ally far away: still alone')
local allyIllu = Unit { x = 200, y = 0, illusion = true }
allies = { bot, allyIllu }
check(Fu.GetIgnorableIllusions(bot, true) ~= nil, 'our own illusion next to us does not count as company')
allies = { bot }

-- hurt bot
bot.hp = 300
check(Fu.GetIgnorableIllusions(bot, true) == nil, 'below 35% HP: leave it to retreat')
bot.hp = 1000

-- a real enemy hero around
realEnemies = { Unit { x = 1500, y = 0 } }
check(Fu.GetIgnorableIllusions(bot, true) == nil, 'real enemy hero visible within 1600: fight normally')
realEnemies = {}
lastSeen[10] = { time_since_seen = 1.2, location = { x = 600, y = 0 } }
check(Fu.GetIgnorableIllusions(bot, true) == nil, 'real hero vanished next to us 1.2 s ago: fight normally')
lastSeen[10] = { time_since_seen = 0.0, location = { x = 300, y = 0 } }
check(Fu.GetIgnorableIllusions(bot, true) ~= nil, 'last-seen "now" (illusion with the same id) does not block')
lastSeen[10] = { time_since_seen = 4.0, location = { x = 600, y = 0 } }
check(Fu.GetIgnorableIllusions(bot, true) ~= nil, 'seen 4 s ago: old news')
lastSeen[10] = nil

-- dangerous illusions
illu.dps = 80 -- 400 in 5 s = 40% of 1000 HP
check(Fu.GetIgnorableIllusions(bot, true) == nil, 'illusions dealing > 35% HP in 5 s: deal with them')
illu.dps = nil

-- Tempest Double is a real hero
illu.mods = { modifier_arc_warden_tempest_double = true }
check(Fu.GetIgnorableIllusions(bot, true) == nil, 'Tempest Double is never ignored')
illu.mods = nil

illusions = {}
check(Fu.GetIgnorableIllusions(bot, true) == nil, 'no illusions: nothing to ignore')

-- buildings
towers[0] = Unit { x = 5000, y = 0 }
check(Fu.IsLocNearOurBuilding({ x = 5800, y = 0 }, 1000) == true, 'fight 800 from our tower is at our building')
check(Fu.IsLocNearOurBuilding({ x = 6500, y = 0 }, 1000) == false, '1500 away is not')
towers[0].alive = false
check(Fu.IsLocNearOurBuilding({ x = 5800, y = 0 }, 1000) == false, 'dead tower does not count')
ancient = Unit { x = -5000, y = 0 }
check(Fu.IsLocNearOurBuilding({ x = -4500, y = 0 }, 1000) == true, 'ancient counts')
barracks[3] = Unit { x = 0, y = 5000 }
check(Fu.IsLocNearOurBuilding({ x = 0, y = 4500 }, 1000) == true, 'barracks count')

-- setting
check(Fu.GetDefendPriority() == 1, 'Defend_Priority defaults to 1')
Fu.Customize.TeamPlay = { Defend_Priority = 0 }
check(Fu.GetDefendPriority() == 0, 'Defend_Priority 0 = off')
Fu.Customize.TeamPlay = { Defend_Priority = 7 }
check(Fu.GetDefendPriority() == 2, 'Defend_Priority clamped to 2')

print(fails == 0 and 'ALL PASSED' or (fails .. ' FAILED'))
os.exit(fails == 0 and 0 or 1)
