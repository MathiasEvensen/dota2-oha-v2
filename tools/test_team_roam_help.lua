-- Offline test for the help / loot desires of bots/mode_team_roam_generic.lua with a mocked bot API.
-- Run from repo root:  luajit tools/test_team_roam_help.lua
local now = 1500
function DotaTime() return now end
function GameTime() return now end
function GetTeam() return 2 end
function GetOpposingTeam() return 3 end
function GetScriptDirectory() return 'bots' end
function GetTeamPlayers() return { 0, 1 } end
function GetAncient() return nil end
function GetItemCost() return 0 end
function RandomVector() return { 0, 0 } end
function ShouldSkipBotThink() return false end
function Clamp(v, a, b) return math.max(a, math.min(b, v)) end
function RemapValClamped(v, a, b, c, d) return c + (d - c) * Clamp((v - a) / (b - a), 0, 1) end

BOT_MODE_NONE, BOT_MODE_ATTACK, BOT_MODE_FARM, BOT_MODE_TEAM_ROAM, BOT_MODE_PUSH_TOWER_MID = 0, 2, 17, 21, 9
BOT_MODE_ITEM, BOT_MODE_WATCHER, BOT_MODE_RUNE, BOT_MODE_SECRET_SHOP, BOT_MODE_OUTPOST = 30, 31, 32, 33, 34
BOT_MODE_WARD, BOT_MODE_DEFEND_ALLY, BOT_MODE_ROAM, BOT_MODE_ROSHAN, BOT_MODE_ASSEMBLE = 35, 36, 37, 38, 39
BOT_MODE_DESIRE_NONE, BOT_MODE_DESIRE_HIGH, BOT_MODE_DESIRE_VERYHIGH = 0, 0.525, 0.6
BOT_ACTION_DESIRE_NONE, BOT_ACTION_DESIRE_MODERATE, BOT_ACTION_DESIRE_VERYHIGH = 0, 0.35, 0.6
BOT_DESIRE_OVERRIDE = 1
DAMAGE_TYPE_PHYSICAL, LANE_NONE, LANE_MID = 1, 0, 2

local function dist(a, b) return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2) end
function GetUnitToUnitDistance(a, b) return dist(a.loc, b.loc) end
function GetUnitToLocationDistance(a, v) return dist(a.loc, v) end

-- every API call a unit doesn't define itself answers nil / false
local function Unit(t)
	function t:GetLocation() return self.loc end
	function t:IsAlive() return true end
	function t:IsHero() return true end
	function t:IsBot() return not self.human end
	function t:CanBeSeen() return true end
	function t:GetTeam() return self.team or 2 end
	function t:IsNull() return false end
	function t:GetUnitName() return 'npc_dota_hero_test' end
	function t:GetActiveMode() return self.mode end
	function t:GetActiveModeDesire() return 0.5 end
	function t:GetAttackTarget() return self.target end
	function t:GetAttackRange() return 150 end
	function t:GetAttackDamage() return 100 end
	function t:GetNearbyHeroes() return {} end
	function t:GetNearbyLaneCreeps() return {} end
	function t:GetNearbyTowers() return {} end
	function t:GetNearbyCreeps() return self.creeps or {} end
	function t:DistanceFromFountain() return 8000 end
	function t:Action_AttackUnit(u) self.order = u end
	function t:Action_MoveToLocation(v) self.order = v end
	function t:Action_PickUpItem(i) self.order = i end
	return setmetatable(t, { __index = function(_, k)
		if type(k) == 'string' and k:match('^%u') then return function() end end
	end })
end

local bot = Unit({ loc = { 0, 0 }, mode = BOT_MODE_FARM, hp = 1 })
local ally = Unit({ loc = { 500, 0 }, mode = BOT_MODE_ATTACK, hp = 0.5 })
local enemy = Unit({ team = 3, loc = { 600, 0 }, mode = BOT_MODE_ATTACK, hp = 1, target = ally })
local enemies, atHome, dropped, emptySlots = { enemy }, false, {}, 3
function GetBot() return bot end
function GetTeamMember(i) return ({ bot, ally })[i] end
function GetDroppedItemList() return dropped end

local function Stub(t) return setmetatable(t, { __index = function() return function() end end }) end
local Fu = Stub({ Customize = {}, Role = Stub({}), Item = Stub({ GetEmptyInventoryAmount = function() return emptySlots end }) })
Fu.Utils = Stub({ IsValidUnit = function(u) return u ~= nil end })
function Fu.GetHP(u) return u.hp end
function Fu.IsValid(u) return u ~= nil end
function Fu.IsValidHero(u) return u ~= nil end
function Fu.CanBeAttacked(u) return u ~= nil end
function Fu.IsInRange() return true end
function Fu.WillKillTarget() return true end
function Fu.GetPosition() return 1 end
function Fu.IsCore() return true end
function Fu.GetSupportLastHitShare() return 0 end
function Fu.GetDefendPriority() return 1 end
function Fu.IsLocNearOurBuilding() return atHome end
function Fu.GetEnemiesAroundAncient() return 0 end
function Fu.GetAlliesNearLoc() return { ally } end
function Fu.GetEnemiesNearLoc() return enemies end
function Fu.GetNearbyHeroes() return {} end
function Fu.GetDistance(a, b) return dist(a, b) end
function Fu.IsPushing(b) return b.mode == BOT_MODE_PUSH_TOWER_MID end
function Fu.IsFarming(b) return b.mode == BOT_MODE_FARM end
function Fu.GetProperTarget(b) return b.target end
function Fu.IsGoingOnSomeone(b) return b.mode == BOT_MODE_ATTACK or b.mode == BOT_MODE_TEAM_ROAM end

for name, mod in pairs({
	['funclib/func_utils'] = Fu, ['funclib/systems/utils'] = Fu.Utils, ['funclib/systems/item'] = Fu.Item,
	['funclib/systems/custom_loader'] = {}, ['funclib/hero/enemy_role_estimation'] = Stub({}),
	['funclib/systems/localization'] = Stub({}), ['funclib/systems/role'] = Stub({}),
	['funclib/hero/special_units'] = { GetDesire = function() return 0 end },
}) do package.loaded['bots/' .. name] = mod end

dofile('bots/mode_team_roam_generic.lua')
for _, name in ipairs({ 'TrySellOrDropItem', 'SwapSmokeSupport', 'TrySwapInvItemForCheese', 'TrySwapInvItemForRefresherShard',
	'TrySwapInvItemForClarity', 'TrySwapInvItemForFlask', 'TrySwapInvItemForSmoke', 'TrySwapInvItemForMoonshard' }) do
	_G[name] = function() end
end

local fails = 0
local function check(ok, what)
	print((ok and 'ok    ' or 'FAIL  ') .. what)
	if not ok then fails = fails + 1 end
end
local function desire(mode, x)
	now = now + 3
	bot.mode, bot.order = mode, nil
	ally.loc, enemy.loc = { x, 0 }, { x + 100, 0 }
	return GetDesire()
end

check(desire(BOT_MODE_FARM, 500) > 0.6, 'close ally in a fight: help beats farm')
check(desire(BOT_MODE_TEAM_ROAM, 500) > 0.6, 'help desire holds once team_roam is the active mode')
Think()
check(bot.order == enemy, 'Think attacks the enemy on the ally')
check(desire(BOT_MODE_ATTACK, 500) == 0, 'a bot in its own fight (attack mode) is not pulled away')
check(desire(BOT_MODE_PUSH_TOWER_MID, 500) > 0.525, 'close fight beats push')
check(desire(BOT_MODE_PUSH_TOWER_MID, 1950) < 0.525, 'far fight loses to push')
atHome = true
check(desire(BOT_MODE_PUSH_TOWER_MID, 2700) > 0.525, 'far fight at our own building beats push')
atHome = false

-- a human team mate starts the fight: nobody hits them back yet and they have no bot mode
ally.human, ally.mode, ally.hp, enemy.target = true, BOT_MODE_NONE, 1, nil
check(desire(BOT_MODE_FARM, 500) == 0, 'human ally not fighting: no help')
ally.target = enemy
check(desire(BOT_MODE_FARM, 500) > 0.6, 'human ally attacks a hero close by: join')
check(desire(BOT_MODE_FARM, 1900) == 0, 'but not from far away')
ally.human, ally.mode, ally.hp, ally.target, enemy.target = nil, BOT_MODE_ATTACK, 0.5, nil, ally

local creep = Unit({ loc = { 100, 0 }, hp = 0.1 })
enemies, bot.creeps = {}, { creep }
check(desire(BOT_MODE_FARM, 500) == 1.5, 'last hit wins without a fight')
enemies = { enemy }
desire(BOT_MODE_FARM, 500); Think()
check(bot.order == enemy, 'a remembered last-hit creep does not replace the help target')
enemies, bot.creeps = {}, nil

local horn = { GetName = function() return 'item_horn_of_battle_greater' end, IsNull = function() return false end }
dropped = { { item = horn, location = { 300, 0 } } }
check(desire(BOT_MODE_FARM, 5000) > 0.525, 'objective loot on the ground is wanted')
dropped = {}
check(desire(BOT_MODE_TEAM_ROAM, 5000) == 0, 'picked up (handle still valid): the loot desire ends')
dropped = { { item = horn, location = { 300, 0 } } }
desire(BOT_MODE_FARM, 5000); emptySlots = 0
check(desire(BOT_MODE_TEAM_ROAM, 5000) == 0, 'inventory full: the loot desire ends')

print(fails == 0 and 'ALL PASSED' or fails .. ' FAILED')
os.exit(fails == 0 and 0 or 1)
