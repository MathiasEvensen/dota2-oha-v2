-- Offline test for bots/funclib/systems/humanizer.lua with a mocked Dota bot API.
-- Run from repo root:  luajit tools/test_humanizer.lua
package.path = './?.lua;' .. package.path

local now = 0
function GameTime() return now end
function DotaTime() return now end
function GetTeam() return 2 end
function GetScriptDirectory() return 'bots' end
BOT_DIFFICULTY_HARD = 3
UNIT_LIST_ENEMY_HEROES = 7
UNIT_LIST_ALLIES = 1

local function Unit(team, id, name)
	return { team = team, id = id, name = name, casting = false, channel = false, visible = true, pos = { x = 0, y = 0 } }
end
CDOTA_Bot_Script = {}
function CDOTA_Bot_Script.GetTeam(u) return u.team end
function CDOTA_Bot_Script.IsHero(u) return true end
function CDOTA_Bot_Script.GetPlayerID(u) return u.id end
function CDOTA_Bot_Script.GetUnitName(u) return u.name end
function CDOTA_Bot_Script.IsCastingAbility(u) return u.casting end
function CDOTA_Bot_Script.IsUsingAbility(u) return u.casting end
function CDOTA_Bot_Script.IsChanneling(u) return u.channel end
function CDOTA_Bot_Script.GetCurrentActiveAbility(u) return u.casting and { name = 'spell' } or nil end
function CDOTA_Bot_Script.GetDifficulty(u) return BOT_DIFFICULTY_HARD end
function CDOTA_Bot_Script.GetLocation(u) return u.pos end
local mt = { __index = CDOTA_Bot_Script }

local me = setmetatable(Unit(2, 0, 'npc_dota_hero_lion'), mt)
local enemy = setmetatable(Unit(3, 5, 'npc_dota_hero_lina'), mt)
local ally = setmetatable(Unit(2, 1, 'npc_dota_hero_axe'), mt)
function GetBot() return me end

local enemyList = {}
function GetUnitList(t) if t == UNIT_LIST_ENEMY_HEROES then return enemyList end return {} end
function CDOTA_Bot_Script.GetNearbyHeroes(self, r, bEnemies) if bEnemies then return enemyList end return { ally } end

-- custom loader stub
package.loaded['bots/funclib/systems/custom_loader'] = { Humanize = { Enable = true, ReactionTime = 0.25, Jitter = { 0, 0 } } }
local H = dofile('bots/funclib/systems/humanizer.lua')

local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; print('FAIL: ' .. msg) else print('ok:   ' .. msg) end end

-- cast gating
now = 10
check(enemy:IsCastingAbility() == false, 'not casting -> false')
-- illusions share the owner's key and must not reset anything
local illu = setmetatable(Unit(3, 5, 'npc_dota_hero_lina'), mt)
enemy.casting = true
check(enemy:IsCastingAbility() == false, 'cast just started -> hidden')
now = 10.1; check(enemy:IsCastingAbility() == false, '0.1s into cast -> hidden')
check(enemy:GetCurrentActiveAbility() == nil, 'active ability hidden early')
now = 10.26; check(enemy:IsCastingAbility() == true, '0.26s into cast -> visible')
now = 10.4; check(enemy:GetCurrentActiveAbility() ~= nil, 'active ability visible later')
enemy.casting = false; now = 10.5; check(enemy:IsCastingAbility() == false, 'cast ended')
enemy.casting = true; now = 10.9; check(enemy:IsCastingAbility() == false, 'new cast resets the timer')
now = 10.95; check(illu:IsCastingAbility() == false, 'illusion not casting')
now = 11.0; check(enemy:IsCastingAbility() == false, 'still hidden, illusion poll did not reset')
now = 11.2; check(enemy:IsCastingAbility() == true, 'visible after delay despite illusion polls')
-- allies are never delayed
ally.casting = true; check(ally:IsCastingAbility() == true, 'ally casting is instant')

-- fog reaction
now = 20
enemyList = {}
check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 0, 'empty list')
enemyList = { enemy }; now = 20.01 -- next frame
check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 0, 'freshly visible enemy hidden')
check(#me:GetNearbyHeroes(1200, true) == 0, 'freshly visible enemy hidden from GetNearbyHeroes')
now = 20.27
check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 1, 'visible after reaction time')
check(#me:GetNearbyHeroes(1200, true) == 1, 'nearby after reaction time')
now = 20.5; check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 1, 'still visible')
enemyList = {}; now = 21.5; GetUnitList(UNIT_LIST_ENEMY_HEROES)
enemyList = { enemy }; now = 21.6
check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 0, 'reappearing from fog is hidden again')
check(#me:GetNearbyHeroes(1200, false) == 1, 'allies unaffected')

-- blink inside vision
for t = 30, 31, 0.03 do now = t; GetUnitList(UNIT_LIST_ENEMY_HEROES) end
now = 31; check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 1, 'visible for a while')
enemy.pos = { x = 1000, y = 0 }; now = 31.03
check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 0, 'blink hides the hero for a reaction time')
now = 31.3; check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 1, 'visible again after reaction time')
enemy.pos = { x = 1100, y = 0 }; now = 31.33
check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 1, 'normal movement does not hide')

-- illusion far away from the real hero must not make the hero permanently "fresh"
illu.pos = { x = 5000, y = 0 }
enemyList = { enemy, illu }
for t = 40, 41, 0.03 do now = t; GetUnitList(UNIT_LIST_ENEMY_HEROES) end
now = 41.0; check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 2, 'hero + far illusion stay visible')

print(fails == 0 and 'ALL PASSED' or (fails .. ' FAILED'))
os.exit(fails == 0 and 0 or 1)
