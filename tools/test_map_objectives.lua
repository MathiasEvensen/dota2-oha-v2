-- Offline test for bots/funclib/systems/map_objectives.lua (wisdom shrines / watchers). Mocked API.
-- Run from repo root:  luajit tools/test_map_objectives.lua
package.path = './?.lua;' .. package.path

local now = 0
function DotaTime() return now end
function GameTime() return now end
function GetTeam() return 2 end
function GetOpposingTeam() return 3 end
function GetScriptDirectory() return 'bots' end
IsDebug = false
UNIT_LIST_ALL = 0
UNIT_LIST_ALLIED_HEROES = 2
BOT_MODE_RETREAT, BOT_MODE_ATTACK, BOT_MODE_ROSHAN, BOT_MODE_DEFEND_ALLY, BOT_MODE_EVASIVE_MANEUVERS = 4, 2, 20, 18, 19
BOT_MODE_DEFEND_TOWER_TOP, BOT_MODE_DEFEND_TOWER_MID, BOT_MODE_DEFEND_TOWER_BOT = 11, 12, 13
BOT_MODE_LANING, BOT_MODE_FARM = 1, 17
TOWER_TOP_1, TOWER_MID_1, TOWER_BOT_1, TOWER_TOP_2, TOWER_MID_2, TOWER_BOT_2 = 0, 1, 2, 3, 4, 5

-- minimal Vector
local VMT = {}
VMT.__index = VMT
function Vector(x, y) return setmetatable({ x = x, y = y }, VMT) end
VMT.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y) end
VMT.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y) end
VMT.__mul = function(a, k) return Vector(a.x * k, a.y * k) end
function VMT:Normalized() local l = math.sqrt(self.x ^ 2 + self.y ^ 2); return Vector(self.x / l, self.y / l) end
local function D(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

local Fu = {}
function Fu.GetTeamFountain() return Vector(-7000, -7000) end
function Fu.GetEnemyFountain() return Vector(7000, 7000) end
function Fu.GetEnemiesNearLoc() return {} end
function Fu.GetPosition(h) return h.pos end
function Fu.IsInLaningPhase() return false end
function Fu.IsMeepoClone(h) return h.clone == true end
package.loaded['bots/funclib/func_utils'] = Fu

local enemyTowers = {}
function GetTower(team, t) return enemyTowers[t] end
function GetTeamPlayers() return {} end
function IsHeroAlive() return true end
function GetHeroLastSeenInfo() return nil end

local Unit = {}
Unit.__index = Unit
local function New(t) return setmetatable(t, Unit) end
function Unit:GetLocation() return self.loc end
function Unit:GetUnitName() return self.name end
function Unit:GetTeam() return self.team or 2 end
function Unit:IsNull() return false end
function Unit:IsAlive() return true end
function Unit:IsIllusion() return false end
function Unit:IsBot() return not self.human end
function Unit:GetHealth() return 900 end
function Unit:GetMaxHealth() return 1000 end
function Unit:GetActiveMode() return self.mode or BOT_MODE_FARM end
function Unit:HasModifier() return false end
function Unit:GetPlayerID() return self.id end
function Unit:GetLevel() return self.level or 8 end
function Unit:GetXPNeededToLevel() return self.xpNeeded or 500 end
function Unit:IsChanneling() return self.channel == true end
function Unit:GetAbilityByName(n) if n == 'ability_lamp_use' then return { name = n } end return nil end
function Unit:Action_MoveToLocation(v) self.order = { 'move', v } end
function Unit:Action_UseAbilityOnEntity(a, t) self.order = { 'cast', t } end
function GetUnitToLocationDistance(u, v) return D(u.loc, v) end

-- the real 7.42 spots (also known to the module without seeing the units)
local shrineOur = New({ name = 'npc_dota_xp_fountain', loc = Vector(-8088, 768) })
local shrineTheirs = New({ name = 'npc_dota_xp_fountain', loc = Vector(8167, -1142) })
local lantern = New({ name = 'npc_dota_lantern', loc = Vector(-4000, -1000), team = 4 })
local support = New({ id = 1, pos = 5, loc = Vector(-7000, -200) })
local carry = New({ id = 2, pos = 1, loc = Vector(-7500, 300) })
local all = { shrineOur, shrineTheirs, lantern, support, carry }
function GetUnitList(t)
	if t == UNIT_LIST_ALL then return all end
	if t == UNIT_LIST_ALLIED_HEROES then return { support, carry } end
	return {}
end

local M = dofile('bots/funclib/systems/map_objectives.lua')
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; print('FAIL: ' .. msg) else print('ok:   ' .. msg) end end

-- shrines in the fog: not in the unit list, the module still knows where they are
local allSaved = all
all = { lantern, support, carry }
now = 300
check(M.GetDesire(support) == 0, 'no shrine before 7:00 (lantern too far)')
now = 421
local dSup = M.GetDesire(support)
local dCarry = M.GetDesire(carry)
check(dSup > 0.5, 'support goes for our shrine at 7:00 (' .. dSup .. ')')
check(dCarry == 0, 'only one bot goes (carry stays)')
all = allSaved
check(M.Think(support) and support.order[1] == 'move', 'support walks to the shrine')
check(D(support.order[2], shrineOur.loc) < 200, 'to the shrine on our side')
-- arrives
support.loc = shrineOur.loc + Vector(-100, -100)
now = 440; check(M.GetDesire(support) > 0.6, 'higher desire while counting down')
M.Think(support)
now = 442; M.GetDesire(support); M.Think(support)
support.xpNeeded = 250 -- got the XP
now = 443; M.GetDesire(support); M.Think(support)
check(M.GetDesire(support) == 0 and M.GetDesire(carry) == 0, 'shrine done for this window')
now = 845
support.xpNeeded = 500
check(M.GetDesire(support) > 0, 'next window (14:00) available again')
-- enemy at the shrine: abort
Fu.GetEnemiesNearLoc = function(loc) if D(loc, shrineOur.loc) < 1000 then return { {} } end return {} end
check(M.GetDesire(support) == 0, 'enemy at the shrine -> abort')
Fu.GetEnemiesNearLoc = function() return {} end

-- watcher
now = 900
local lampBot = New({ id = 3, pos = 4, loc = Vector(-4500, -1500) })
all[#all + 1] = lampBot
-- shrine claimed by the support -> lampBot takes the watcher
local dl = M.GetDesire(lampBot)
check(dl > 0 and dl < 0.6, 'support close to a watcher goes for it (' .. dl .. ')')
M.Think(lampBot); check(lampBot.order[1] == 'move', 'walks to the watcher')
lampBot.loc = lantern.loc + Vector(100, 0)
M.GetDesire(lampBot); M.Think(lampBot)
check(lampBot.order[1] == 'cast' and lampBot.order[2] == lantern, 'channels the watcher')
lampBot.channel = true; now = 900.1; M.GetDesire(lampBot); M.Think(lampBot)
now = 901.2; M.GetDesire(lampBot); M.Think(lampBot)
lampBot.channel = false; now = 901.3; M.GetDesire(lampBot); M.Think(lampBot)
now = 902; check(M.GetDesire(lampBot) == 0, 'watcher taken: not again')

-- a human team mate takes the shrine in the next window (21:00)
local human = New({ id = 4, pos = 3, human = true, loc = shrineOur.loc + Vector(100, 0) })
function GetUnitList(t) return t == UNIT_LIST_ALL and all or { support, carry, human } end
support.loc = Vector(-7000, -200)
now = 1262
check(M.GetDesire(support) > 0, 'shrine is up again at 21:00')
now = 1264; M.GetDesire(support)
now = 1266
check(M.GetDesire(support) == 0 and M.GetDesire(carry) == 0, 'a human took the shrine: bots stay away')
human.loc = Vector(0, 0)
now = 1690
check(M.GetDesire(support) > 0, 'and it is available to bots again in the next window')

print(fails == 0 and 'ALL PASSED' or (fails .. ' FAILED'))
os.exit(fails == 0 and 0 or 1)
