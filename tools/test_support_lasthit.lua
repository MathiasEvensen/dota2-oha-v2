-- Offline test for Fu.ShouldYieldLastHitToCore (bots/funclib/general_utils/hero_info.lua) with a mocked bot API.
-- Run from repo root:  luajit tools/test_support_lasthit.lua
package.path = './?.lua;' .. package.path

UNIT_LIST_ALLIED_HEROES = 1
local allies = {}
function GetUnitList() return allies end
function GetUnitToUnitDistance(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
local nextRoll = 1.0
function RandomFloat() return nextRoll end
local now = 100
function DotaTime() return now end

local function Unit(t)
	t.alive = t.alive ~= false
	function t:IsNull() return false end
	function t:CanBeSeen() return true end
	function t:IsAlive() return self.alive end
	function t:IsBuilding() return false end
	function t:IsIllusion() return self.illusion == true end
	function t:IsCreep() return self.creep == true end
	function t:GetAttackRange() return self.range or 150 end
	function t:GetAttackDamage() return self.damage or 60 end
	function t:GetAttackTarget() return self.target end
	function t:GetHealth() return self.hp or 500 end
	return t
end

local Fu = { Customize = {} }
dofile('bots/funclib/general_utils/hero_info.lua')(Fu)
-- replace the engine-backed helpers the rule uses
function Fu.GetPosition(u) return u.pos end
function Fu.IsValid(u) return u ~= nil and u:IsAlive() end
function Fu.IsValidHero(u) return u ~= nil and u:IsAlive() and u.hero == true end

local fails = 0
local function check(c, m) print((c and 'ok:   ' or 'FAIL: ') .. m); if not c then fails = fails + 1 end end

local support = Unit { pos = 5, hero = true, x = 0, y = 0 }
local carry = Unit { pos = 1, hero = true, x = 100, y = 0, range = 150 }
local pos4 = Unit { pos = 4, hero = true, x = 50, y = 50 }
local creep = Unit { creep = true, x = 300, y = 0, hp = 40 }
allies = { support, carry, pos4 }

-- share 0.2: one free last hit every 7.5 / 0.2 = 37.5 s (first one after 0.5-1.0 x that)
check(Fu.ShouldYieldLastHitToCore(support, creep) == true, 'support next to carry leaves the creep')
check(Fu.ShouldYieldLastHitToCore(carry, creep) == false, 'cores never yield')
now = 120
check(Fu.ShouldYieldLastHitToCore(support, creep) == true, 'still no free last hit after 20 s')
now = 138
local creep2 = Unit { creep = true, x = 300, y = 0, hp = 40 }
check(Fu.ShouldYieldLastHitToCore(support, creep2) == false, 'after ~37 s the support gets one')
now = 138.8
check(Fu.ShouldYieldLastHitToCore(support, creep2) == false, 'and may finish it (no flicker)')
now = 139.5
check(Fu.ShouldYieldLastHitToCore(support, creep) == true, 'then it yields again')
local nTaken = 0
for t = 140, 440, 0.5 do
	now = t
	if not Fu.ShouldYieldLastHitToCore(support, creep) then nTaken = nTaken + 1 end
end
check(nTaken >= 8 * 2 and nTaken <= 10 * 3, 'about 8 free windows in 5 minutes (' .. nTaken .. ' frames)')
now = 1000
-- rest of the test: no free last hit due
support._supportLhNext = 1e9
support._supportLhFreeUntil = nil

local farCreep = Unit { creep = true, x = -900, y = 0 }
check(Fu.ShouldYieldLastHitToCore(support, farCreep) == false, 'creep out of the core reach: support takes it')

carry.x = 1800
local c3 = Unit { creep = true, x = 1600, y = 0 }
check(Fu.ShouldYieldLastHitToCore(support, c3) == false, 'core farther than 1600 from the support: no yielding')
carry.x = 1400
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 700, y = 0 }) == true,
	'offlaner standing back (700 from the creep) still gets it')
carry.x = 100

carry.alive = false
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 300, y = 0 }) == false, 'dead core: support takes it')
carry.alive = true

carry.target = Unit { creep = true, x = 200, y = 0, hp = 50 }
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 300, y = 0 }) == false, 'core busy last-hitting another creep: support helps')
carry.target = Unit { creep = true, x = 200, y = 0, hp = 400 }
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 300, y = 0 }) == true, 'core hitting a healthy creep is not busy')
carry.target = nil

allies = { support, pos4 }
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 300, y = 0 }) == false, 'only another support nearby: no yielding')
allies = { support, Unit { pos = 1, hero = true, illusion = true, x = 100, y = 0 } }
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 300, y = 0 }) == false, 'core illusion does not count')
local human3 = Unit { pos = 3, hero = true, x = 100, y = 0, range = 600 }
allies = { support, human3 }
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 1300, y = 0 }) == true, 'ranged pos 3 reach uses its attack range')

Fu.Customize.Support_LastHit_Share = 0
nextRoll = 0.0
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 300, y = 0 }) == true, 'share 0: always yields next to a core')
Fu.Customize.Support_LastHit_Share = 1
check(Fu.ShouldYieldLastHitToCore(support, Unit { creep = true, x = 300, y = 0 }) == false, 'share 1: feature off')
Fu.Customize.Support_LastHit_Share = 'x'
check(Fu.GetSupportLastHitShare() == 0.2, 'bad setting falls back to 0.2')
Fu.Customize.Support_LastHit_Share = 5
check(Fu.GetSupportLastHitShare() == 1, 'setting is clamped to 0..1')

print(fails == 0 and 'ALL PASSED' or (fails .. ' FAILED')); os.exit(fails)
