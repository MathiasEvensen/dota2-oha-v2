-- Offline test for the v2 parts of bots/funclib/systems/humanizer.lua: high ground vision, orders on
-- unseen heroes, decision time and illusion guessing. Mocked Dota bot API.
-- Run from repo root:  luajit tools/test_humanizer_v2.lua
package.path = './?.lua;' .. package.path

local now = 0
function GameTime() return now end
function DotaTime() return now end
function GetTeam() return 2 end
function GetScriptDirectory() return 'bots' end
BOT_DIFFICULTY_HARD = 3
UNIT_LIST_ALLIES = 1
UNIT_LIST_ENEMIES = 7
UNIT_LIST_ENEMY_HEROES = 8

local function V(x, y, h) return { x = x, y = y, h = h or 1 } end
function GetHeightLevel(loc) return loc.h end

local function Unit(team, id, name, pos)
	return { team = team, id = id, name = name, pos = pos or V(0, 0), visible = true, ill = false, mods = {},
		vision = 1200, hero = true, casting = false }
end
CDOTA_Bot_Script = {}
local S = CDOTA_Bot_Script
function S.GetTeam(u) return u.team end
function S.IsHero(u) return u.hero end
function S.GetPlayerID(u) return u.id end
function S.GetUnitName(u) return u.name end
function S.IsCastingAbility(u) return u.casting end
function S.IsUsingAbility(u) return false end
function S.IsChanneling(u) return false end
function S.GetDifficulty(u) return BOT_DIFFICULTY_HARD end
function S.GetLocation(u) return u.pos end
function S.CanBeSeen(u) return u.visible end
function S.IsIllusion(u) return u.ill end
function S.HasModifier(u, m) return u.mods[m] == true end
function S.GetCurrentVisionRange(u) return u.vision end
function S.IsCourier(u) return false end
local orders = {}
function S.Action_MoveToLocation(u, loc) orders[#orders + 1] = { 'move', loc } end
function S.Action_AttackUnit(u, t) orders[#orders + 1] = { 'attack', t } end
function S.Action_UseAbilityOnEntity(u, a, t) orders[#orders + 1] = { 'cast', t } end
function S.Action_UseAbilityOnLocation(u, a, loc) orders[#orders + 1] = { 'castloc', loc } end
function S.ActionQueue_UseAbilityOnEntity(u, a, t) orders[#orders + 1] = { 'qcast', t } end
function S.ActionQueue_UseAbilityOnLocation(u, a, loc) orders[#orders + 1] = { 'qcastloc', loc } end
function S.ActionQueue_UseAbility(u, a) orders[#orders + 1] = { 'qself', a } end
function S.ActionQueue_Delay(u, t) orders[#orders + 1] = { 'qdelay', t } end
function S.Action_ClearActions(u) orders[#orders + 1] = { 'clear' } end
function S.IsNull(u) return false end
function S.IsAlive(u) return true end
local mt = { __index = S }
local function New(...) return setmetatable(Unit(...), mt) end

local me = New(2, 0, 'npc_dota_hero_lion', V(0, 0, 1))
function GetBot() return me end
local allies = { me }
local enemies = {}
function GetUnitList(t)
	if t == UNIT_LIST_ENEMY_HEROES or t == UNIT_LIST_ENEMIES then return enemies end
	if t == UNIT_LIST_ALLIES then return allies end
	return {}
end
function S.GetNearbyHeroes(self, r, bEnemies) if bEnemies then return enemies end return allies end
local lastSeen = {}
function GetHeroLastSeenInfo(id) return lastSeen[id] end

package.loaded['bots/funclib/systems/custom_loader'] = { Humanize = { Enable = true, ReactionTime = 0.25, Jitter = { 0, 0 }, FogReaction = false } }
local H = dofile('bots/funclib/systems/humanizer.lua')

local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; print('FAIL: ' .. msg) else print('ok:   ' .. msg) end end
local function tick(dt) now = now + (dt or 0.03) end

---------------------------------------------------------------- high ground
now = 10
local sniper = New(3, 5, 'npc_dota_hero_sniper', V(700, 0, 2))
enemies = { sniper }
lastSeen[5] = { { location = sniper.pos, time_since_seen = 0 } }
check(sniper:CanBeSeen() == false, 'enemy up a cliff, only lower ally in range -> unseen')
check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 0, 'not in the enemy hero list')
check(#me:GetNearbyHeroes(1200, true) == 0, 'not in GetNearbyHeroes')
check(me:CanBeSeen() == true, 'allies always seen')
sniper.pos = V(700, 0, 1); tick()
check(sniper:CanBeSeen() == true, 'same level -> seen')
check(#GetUnitList(UNIT_LIST_ENEMY_HEROES) == 1, 'back in the list')
sniper.pos = V(150, 0, 2); tick()
check(sniper:CanBeSeen() == true, 'right next to an ally -> seen')
sniper.pos = V(5000, 0, 2); tick()
check(sniper:CanBeSeen() == true, 'no ally in range: engine reveal (spell vision) is trusted')
sniper.pos = V(700, 0, 2); tick(0.2)
local ward = New(2, -1, 'npc_dota_observer_wards', V(900, 300, 2)); ward.hero = false
allies = { me, ward }; tick(0.2)
check(sniper:CanBeSeen() == true, 'ward on the high ground sees it')
allies = { me }; tick(0.2)
check(sniper:CanBeSeen() == false, 'ward gone -> unseen again')
sniper.mods['modifier_item_dustofappearance'] = true; tick()
check(sniper:CanBeSeen() == true, 'revealed by dust')
sniper.mods['modifier_item_dustofappearance'] = nil; tick()
sniper.visible = false; tick()
check(sniper:CanBeSeen() == false, 'engine says unseen -> unseen')
sniper.visible = true

-- last seen: seen at level 1 spot, then walks up
sniper.pos = V(600, 0, 1); tick(); GetUnitList(UNIT_LIST_ENEMY_HEROES)
local tSeenAt = now
sniper.pos = V(700, 0, 2); tick(1.0); GetUnitList(UNIT_LIST_ENEMY_HEROES)
lastSeen[5] = { { location = sniper.pos, time_since_seen = 0 } }
local info = GetHeroLastSeenInfo(5)
check(info[1].location.x == 600 and math.abs(info[1].time_since_seen - (now - tSeenAt)) < 0.01,
	'last seen info = where we last saw it, not up the cliff')

---------------------------------------------------------------- orders on unseen heroes
orders = {}
me:Action_AttackUnit(sniper)
check(orders[1] and orders[1][1] == 'move' and orders[1][2].x == 600, 'attack on hidden hero -> walk to last seen spot')
orders = {}
local ability = { GetName = function() return 'shadow_shaman_voodoo' end }
me:Action_UseAbilityOnEntity(ability, sniper)
check(#orders == 0, 'no cast on a hero we cannot see')

---------------------------------------------------------------- decision time
local lina = New(3, 6, 'npc_dota_hero_lina', V(500, 200, 1))
enemies = { lina }
now = 50; orders = {}
me:Action_UseAbilityOnEntity(ability, lina)
check(#orders == 0, 'hex not on the first frame')
for _ = 1, 7 do tick(); me:Action_UseAbilityOnEntity(ability, lina) end
check(#orders == 0, 'hex not before the decision time (0.21s)')
tick(0.03); tick(0.03); me:Action_UseAbilityOnEntity(ability, lina)
check(#orders == 1, 'hex after the decision time (0.27s)')
tick(1.5); orders = {}
me:Action_UseAbilityOnEntity(ability, lina)
check(#orders == 0, 'a new decision after a pause starts over')
orders = {}
me:Action_UseAbilityOnLocation(ability, V(520, 220, 1))
check(#orders == 0, 'skillshot at an enemy also waits')
me:Action_UseAbilityOnLocation(ability, V(3000, 3000, 1))
check(#orders == 1, 'location away from enemies (escape) is instant')
local creep = New(3, -1, 'npc_dota_creep_badguys_melee', V(400, 0, 1)); creep.hero = false
orders = {}; me:Action_UseAbilityOnEntity(ability, creep)
check(#orders == 1, 'creeps: no delay')

-- the spell code clears the bot's order before queueing the cast: a held-back cast must not freeze it
now = 60; orders = {}
me:Action_AttackUnit(creep) -- mode: last-hitting a creep
tick()
me:Action_ClearActions(false) -- Fu.SetQueuePtToINT
me:ActionQueue_UseAbilityOnEntity(ability, lina) -- held back
check(orders[#orders][1] == 'attack' and orders[#orders][2] == creep, 'held-back cast gives the bot its last order back')
now = 70; orders = {}
me:Action_ClearActions(false); me:ActionQueue_UseAbilityOnEntity(ability, lina)
check(orders[#orders][1] == 'clear', 'old orders (> 1.5 s) are not replayed')

-- combos: a held-back blink must take the rest of the queue with it (no echo slam on the spot)
now = 80
local blink, echo, bkb = { GetName = function() return 'item_blink' end }, { GetName = function() return 'echo' end },
	{ GetName = function() return 'item_black_king_bar' end }
local function Combo(vLoc)
	orders = {}
	me:Action_ClearActions(false)
	me:ActionQueue_UseAbility(bkb)
	me:ActionQueue_UseAbilityOnLocation(blink, vLoc)
	me:ActionQueue_Delay(0.1)
	me:ActionQueue_UseAbility(echo)
	me:ActionQueue_UseAbilityOnEntity(ability, lina)
	local t = {}
	for _, o in ipairs(orders) do t[#t + 1] = o[1] end
	return table.concat(t, ' ')
end
check(Combo(V(520, 220, 1)) == 'clear qself clear', 'combo held back as a whole: BKB cleared, no ultimate without the blink')
for _ = 1, 10 do tick(); Combo(V(520, 220, 1)) end
check(Combo(V(520, 220, 1)) == 'clear qself qcastloc qdelay qself qcast', 'combo goes out as a whole after one decision time')
check(Combo(nil) == 'clear qself clear', 'target lost (nil location): the whole combo is dropped')
me:Action_ClearActions(false); orders = {}
me:ActionQueue_UseAbility(echo)
check(#orders == 1, 'ClearActions starts a new sequence in the same frame')

---------------------------------------------------------------- illusions
now = 100
local pl = New(3, 7, 'npc_dota_hero_phantom_lancer', V(0, 800, 1))
enemies = { pl }
for _ = 1, 10 do tick(); pl.pos = V(pl.pos.x + 10, 800, 1); GetUnitList(UNIT_LIST_ENEMY_HEROES) end
local i1 = New(3, 7, 'npc_dota_hero_phantom_lancer', V(900, 800, 1)); i1.ill = true; i1.mods['modifier_illusion'] = true
local i2 = New(3, 7, 'npc_dota_hero_phantom_lancer', V(-900, 800, 1)); i2.ill = true
enemies = { pl, i1, i2 }; tick()
check(pl:IsIllusion() == false, 'real PL is never called an illusion')
check(i1:IsIllusion() == true and i2:IsIllusion() == true, 'tracked since it was alone: copies far away are known')
check(i1:HasModifier('modifier_illusion') == true, 'modifier follows what we know')
-- shuffle: the real one jumps (Doppelganger)
tick(); pl.pos = V(-1500, 1500, 1)
check(i1:IsIllusion() == false and i2:IsIllusion() == false, 'after a shuffle nobody knows')
check(i1:HasModifier('modifier_illusion') == false, 'illusion modifier hidden while unknown')
tick(); check(i1:IsIllusion() == false, 'still unknown a frame later')
-- the real one casts: clue
pl.casting = true; tick(); i1:IsIllusion()
pl.casting = false
tick(0.1); check(i1:IsIllusion() == false, 'needs a reaction time after the cast')
tick(0.3); check(i1:IsIllusion() == true, 'real one found by its cast')
-- leaves vision: forgotten
enemies = {}; tick(1.0); GetUnitList(UNIT_LIST_ENEMY_HEROES)
enemies = { pl, i1, i2 }; tick()
check(i1:IsIllusion() == false, 'back from the fog with copies: unknown again')
-- only a copy is in sight
enemies = { i1 }; tick(1.0); i1:IsIllusion(); tick()
check(i1:IsIllusion() == false, 'a lone copy looks like the hero')
-- allies
local myIllu = New(2, 0, 'npc_dota_hero_lion', V(0, 0, 1)); myIllu.ill = true
check(myIllu:IsIllusion() == true, 'own illusions are always known')

print(fails == 0 and 'ALL PASSED' or (fails .. ' FAILED'))
os.exit(fails == 0 and 0 or 1)
