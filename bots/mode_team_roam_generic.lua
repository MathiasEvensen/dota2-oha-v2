local bot = GetBot()
local botName = bot:GetUnitName()
if bot == nil or bot:IsInvulnerable() or not bot:IsHero() or not bot:IsAlive() or not string.find(botName, "hero") or bot:IsIllusion() then return end

local Utils = require(GetScriptDirectory()..'/funclib/systems/utils')
local EnemyRoles = require(GetScriptDirectory()..'/funclib/hero/enemy_role_estimation')
local Localization = require(GetScriptDirectory()..'/funclib/systems/localization')
local Customize = require(GetScriptDirectory()..'/funclib/systems/custom_loader')
Customize.ThinkLess = Customize.Enable and Customize.ThinkLess or 1
local Fu = require(GetScriptDirectory()..'/funclib/func_utils')
local Item = require(GetScriptDirectory()..'/funclib/systems/item')
local Roles = require(GetScriptDirectory()..'/funclib/systems/role')
local AttackSpecialUnit = require(GetScriptDirectory()..'/funclib/hero/special_units')

local X = {}
local team = GetTeam()

-- ==============================
-- Runtime state
-- ==============================
local targetUnit = nil
local towerCreepMode, towerCreep = false, nil
local towerTime, towerCreepTime = 0, 0
local nTpSolt = 15

local beInitDone, IsSupport, IsHeroCore, bePvNMode = false, false, false, false
local ShouldAttackSpecialUnit = false
local lastIdleStateCheck, isInIdleState = -1, false
local ShouldHelpAlly, ShouldHelpWhenCoreIsTargeted = false, false
local ShouldFollowAlly = false
local followAllyTarget = nil
local nearbyAllies, nearbyEnemies
local ShouldPullBackFromTower = false
local pullBackLocation = nil
local pullBackUntil = 0
local PULL_BACK_HOLD = 3 -- seconds to keep pulling back after trigger

-- Pickup / swap timers
local PickedItem = nil
local ObjectiveLootItem = nil -- v2: Tormentor horn / Roshan banner lying on the ground
local bHelping = false -- v2: the current desire comes from helping an ally or core
local minPickItemCost = 200
local ignorePickupList, tryPickCount = {}, 0
local ConsiderDroppedTime = -90
local SwappedCheeseTime   = -90
local SwappedClarityTime  = -90
local SwappedFlaskTime    = -90
local SwappedSmokeTime    = -90
local SwappedRefresherShardTime = -90
local SwappedMoonshardTime = -90
local lastCheckBotToDropTime = 0

local IsAvoidingAbilityZone = false
local bTowerDanger = false -- set in GetDesire, used in Think
local fTowerDangerUntil = 0 -- sticky timer to prevent oscillation
local TOWER_DANGER_HOLD = 2 -- seconds to keep pulling back after trigger
local vTowerDangerAwayLoc = nil

local hTargetCreep = nil
-- v2: alone with only enemy illusions around (Fu.GetIgnorableIllusions): set in GetDesire, used in Think
local tIgnoredIllusions = nil
local fLastIgnoreIllusions = -90
local IGNORE_ILLUSIONS_DESIRE = 0.68 -- above Valve's attack mode (0.65), below a maxed retreat (0.7)

-- Target stickiness + desire clamp
local TARGET_LOCK_SEC = 1.2
local targetLockUntil = -90

local function SetStickyTarget(t)
    if t == nil then return end
    -- Don't switch targets too fast
    if targetUnit ~= nil and targetUnit ~= t and DotaTime() < targetLockUntil then
        return
    end
    targetUnit = t
    bot:SetTarget(t)
    targetLockUntil = DotaTime() + TARGET_LOCK_SEC
end

-- ==============================
-- v2: movement watchdog
-- Detects bots that keep trying to walk somewhere without getting anywhere (unreachable target after
-- the 7.42 terrain changes, blocked by trees/cliffs, or flip-flopping between two modes) and walks
-- them to a sensible place for a few seconds.
-- ==============================
local STUCK_WINDOW = 7          -- seconds of history inspected
local STUCK_MIN_TRAVEL = 250    -- must have made this much net progress in the window
local STUCK_RECOVER_TIME = 4

local function GetStuckRecoveryLocation()
    -- 1. group of allies (2+) that is not where we are
    local bestLoc, bestCount = nil, 1
    for i = 1, #GetTeamPlayers(GetTeam()) do
        local ally = GetTeamMember(i)
        if ally ~= nil and ally ~= bot and ally:IsAlive() and GetUnitToUnitDistance(bot, ally) > 800 then
            local n = #Fu.GetAlliesNearLoc(ally:GetLocation(), 1500)
            if n > bestCount and GetUnitToUnitDistance(bot, ally) < 7000 then
                bestCount = n
                bestLoc = ally:GetLocation()
            end
        end
    end
    if bestLoc ~= nil then return bestLoc end

    -- 2. assigned lane front, slightly on our side of the wave
    local lane = bot:GetAssignedLane()
    if lane == nil or lane == LANE_NONE then lane = LANE_MID end
    local laneFront = GetLaneFrontLocation(GetTeam(), lane, -500)
    if GetUnitToLocationDistance(bot, laneFront) > 1200 then return laneFront end

    -- 3. closest living allied tower
    local best, bestDist = nil, math.huge
    for _, t in pairs({TOWER_TOP_1, TOWER_MID_1, TOWER_BOT_1, TOWER_TOP_2, TOWER_MID_2, TOWER_BOT_2, TOWER_TOP_3, TOWER_MID_3, TOWER_BOT_3}) do
        local tower = GetTower(GetTeam(), t)
        if tower ~= nil and tower:IsAlive() then
            local d = GetUnitToUnitDistance(bot, tower)
            if d > 600 and d < bestDist then best, bestDist = tower:GetLocation(), d end
        end
    end
    return best or Fu.GetTeamFountain()
end

local function CheckMovementStuck()
    local now = DotaTime()
    if now < 0 or not bot:IsAlive() then bot._v2Mv = nil; return 0 end

    -- still recovering
    if bot._v2StuckUntil ~= nil and now < bot._v2StuckUntil then
        if #(bot:GetNearbyHeroes(1000, true, BOT_MODE_NONE) or {}) > 0 then
            bot._v2StuckUntil = nil
            return 0
        end
        return 0.9
    end

    local mv = bot._v2Mv
    if mv == nil then
        mv = { samples = {}, lastSample = -100, modes = {}, lastMode = bot:GetActiveMode() }
        bot._v2Mv = mv
    end

    -- mode flip-flop tracking
    local mode = bot:GetActiveMode()
    if mode ~= mv.lastMode then
        table.insert(mv.modes, now)
        mv.lastMode = mode
    end
    while #mv.modes > 0 and now - mv.modes[1] > 10 do table.remove(mv.modes, 1) end

    if now - mv.lastSample < 1 then return 0 end
    mv.lastSample = now
    local loc = bot:GetLocation()
    if loc == nil then return 0 end
    -- where does the bot currently want to go? (recorded by the Action_Move* wrappers)
    local vWant = nil
    if bot._v2MoveTarget ~= nil and bot._v2MoveTime ~= nil and now - bot._v2MoveTime < 1.5 then
        vWant = bot._v2MoveTarget
    end
    table.insert(mv.samples, { t = now, loc = loc, want = vWant })
    while #mv.samples > 0 and now - mv.samples[1].t > STUCK_WINDOW do table.remove(mv.samples, 1) end
    if #mv.samples < STUCK_WINDOW - 1 then return 0 end

    -- situations where standing still is legit
    local action = bot:GetCurrentActionType()
    if bot:IsChanneling() or bot:IsUsingAbility() or bot:IsCastingAbility()
    or Fu.IsDisabled(bot) or bot:IsRooted()
    or bot:DistanceFromFountain() < 1200
    or action == BOT_ACTION_TYPE_ATTACK or action == BOT_ACTION_TYPE_USE_ABILITY
    or #(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) > 0
    or mode == BOT_MODE_ROSHAN or mode == BOT_MODE_SECRET_SHOP or mode == BOT_MODE_ASSEMBLE
    or mode == BOT_MODE_RUNE or mode == BOT_MODE_WARD -- ward mode has its own unreachable-spot handling
    or Fu.IsDoingTormentor(bot) -- tormentor mode reports SIDE_SHOP / WATCHER since 7.41
    or (BOT_MODE_OUTPOST and mode == BOT_MODE_OUTPOST)
    or bot:HasModifier('modifier_teleporting')
    then
        return 0
    end

    local first = mv.samples[1].loc
    local maxDisp = 0
    for _, sample in ipairs(mv.samples) do
        local d = Fu.GetDistance(first, sample.loc)
        if d > maxDisp then maxDisp = d end
    end

    -- "wants to move": every sample in the window had a move order to a point that is still far
    -- away (> 500) and roughly the same point (within 600 of the first one)
    local bWantsToMove = true
    local firstWant = mv.samples[1].want
    for _, sample in ipairs(mv.samples) do
        if sample.want == nil or firstWant == nil
        or Fu.GetDistance(sample.loc, sample.want) < 500
        or Fu.GetDistance(sample.want, firstWant) > 600
        then
            bWantsToMove = false
            break
        end
    end
    local bFlipFlop = #mv.modes >= 8

    if (bWantsToMove and maxDisp < STUCK_MIN_TRAVEL) or (bFlipFlop and maxDisp < 400) then
        bot._v2StuckUntil = now + STUCK_RECOVER_TIME
        local target = GetStuckRecoveryLocation()
        if bot._v2LastStuck ~= nil and now - bot._v2LastStuck < 30 then
            -- stuck again right after a recovery: try a different direction
            target = Fu.GetTeamFountain()
        end
        bot._v2StuckTarget = target + RandomVector(150)
        bot._v2LastStuck = now
        mv.samples = {}
        mv.modes = {}
        if IsDebug then log('[STUCK] %s action=%s mode=%s flip=%s disp=%.0f', botName, tostring(action), tostring(mode), tostring(bFlipFlop), maxDisp) end
        return 0.9
    end
    return 0
end

-- the item handle stays valid after somebody picked it up, so ask the engine what is still on the ground
local function IsLootOnGround(loot)
    if loot == nil or loot.item == nil or loot.item:IsNull() then return false end
    local sName = loot.item:GetName()
    for _, d in pairs(GetDroppedItemList()) do
        if d ~= nil and d.item ~= nil and not d.item:IsNull() and d.item:GetName() == sName
        and Fu.GetDistance(d.location, loot.location) < 50 then
            return true
        end
    end
    return false
end

-- Once a bot helps, its active mode is team_roam: that must not count as "busy with another fight",
-- or the help desire drops to 0 on the next evaluation and the bot flip-flops between two modes.
local function IsBusyFighting()
    return Fu.IsGoingOnSomeone(bot) and bot:GetActiveMode() ~= BOT_MODE_TEAM_ROAM
end

-- Humans have no bot mode, so go by what they attack.
local function IsAttackingHero(ally, enemy)
    if ally:IsBot() then
        return Fu.IsGoingOnSomeone(ally) and Fu.GetProperTarget(ally) == enemy
    end
    return ally:GetAttackTarget() == enemy
end

-- Think handles these before the help target, so they must not survive the switch to helping
local function StartHelping()
    bHelping = true
    towerTime, towerCreepMode = 0, false
    bTowerDanger = false
    bot._ldItemTransfer = false
end

local function CapForLanePush(desire)
    -- Help desires already fall off with distance; capping the > 0.6 ones made close fights lose to push
    -- while farther ones (0.53 - 0.6) won.
    if bHelping then return desire end
    -- Keep team roam from overpowering pushing — pushing with team is often more important
    -- than roaming to help one ally
    if Fu.IsPushing(bot) then
        if desire > 0.6 then return 0.5 end
    end
    if Fu.IsInLaningPhase() then
        if desire > 0.9 then return 0.72 end
    end
    return desire
end

function GetDesire()
    tIgnoredIllusions = nil -- set again by GetDesireHelper; early returns below must not leave a stale list
    -- Unstuck: if bot is in a Valve-only mode for too long, take over.
    -- This MUST be before ShouldSkipBotThink — critical recovery logic.
    -- Returns RAW desire (not adjusted) to outbid Valve's mode (e.g. wisdom shrine 0.75).
    local activeMode = bot:GetActiveMode()
    -- Pre-horn shopping is normal — never preempt it. This unstuck mechanism
    -- must not fire before DotaTime > 0 or it will yank bots out of the shop.
    local bObjectiveMode = (BOT_MODE_WISDOM_SHRINE and activeMode == BOT_MODE_WISDOM_SHRINE)
        or (BOT_MODE_LOTUS_POOL and activeMode == BOT_MODE_LOTUS_POOL)
    if DotaTime() > 0 and (activeMode == BOT_MODE_ITEM or bObjectiveMode) then
        local now = DotaTime()
        if bot._stuckModeTime == nil then
            bot._stuckModeTime = now
            bot._stuckModeLoc = bot:GetLocation()
            bot._stuckModeMoveTime = now
        end
        local bStuck
        if bObjectiveMode then
            -- v2: walking to a wisdom shrine / lotus pool takes far longer than 5 s (that cut-off pulled
            -- every bot back to lane before it got there). Stuck = not moving for 8 s, or 60 s in total.
            local vLoc = bot:GetLocation()
            if bot._stuckModeLoc == nil or vLoc == nil or bot:IsChanneling()
            or Fu.GetDistance(vLoc, bot._stuckModeLoc) > 150 then
                bot._stuckModeLoc = vLoc
                bot._stuckModeMoveTime = now
            end
            bStuck = (now - bot._stuckModeMoveTime > 8) or (now - bot._stuckModeTime > 60)
        else
            bStuck = now - bot._stuckModeTime > 5
        end
        if bStuck then
            bot._stuckUnsticking = true
            local enemies = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}
            if #enemies > 0 then
                return 0.85 -- Raw, outbids wisdom shrine 0.75
            end
            return 0.8
        end
    else
        bot._stuckModeTime = nil
        bot._stuckUnsticking = false
    end

	if ShouldSkipBotThink(GetBot()) then return 0 end

    -- v2: movement watchdog (stuck / flip-flopping bots)
    local nStuckDesire = CheckMovementStuck()
    if nStuckDesire > 0 then return nStuckDesire end

    -- Suppress team_roam when our ancient is under threat — defend takes priority
    if Fu.GetEnemiesAroundAncient(bot, 3200) > 0 then return BOT_MODE_DESIRE_NONE end

    -- Yield to retreat when on enemy HG taking tower damage
    -- Prevents 0.7 team_roam vs 0.7 retreat oscillation that kills bots
    if bot:WasRecentlyDamagedByTower(3.0) then
        local hEnemyAnc = GetAncient(GetOpposingTeam())
        if hEnemyAnc ~= nil and GetUnitToUnitDistance(bot, hEnemyAnc) < 3000 then
            return BOT_MODE_DESIRE_NONE
        end
    end

    local res = GetDesireHelper()
    -- the push cap (0.5) would hand the bot straight back to Valve's attack mode and the illusions
    if tIgnoredIllusions == nil then
        res = CapForLanePush(res)
    end

    -- Fu.Utils.SetCachedVars(cacheKey, res)
    return res
end
function GetDesireHelper()
	local nBotHP = Fu.GetHP(bot)
    ShouldFollowAlly = false
    followAllyTarget = nil
    ShouldPullBackFromTower = false
    ShouldAttackSpecialUnit = false
    tIgnoredIllusions = nil
    bHelping = false
    hTargetCreep = nil -- Think attacks it before anything else, so it must not outlive this evaluation

    if bot:IsInvulnerable() or not bot:IsHero() or not bot:IsAlive() or not string.find(botName, "hero") or bot:IsIllusion() then
        return BOT_MODE_DESIRE_NONE
    end

    -- Pull back from enemy tower during laning: don't let bot walk past T1 into watcher mode
    -- Uses a sticky timer so bot stays back for PULL_BACK_HOLD seconds
    if Fu.IsInLaningPhase() then
        -- Check if still within hold period
        if DotaTime() < pullBackUntil and pullBackLocation ~= nil then
            ShouldPullBackFromTower = true
            return bot:GetActiveModeDesire() + 0.05
        end

        if bot:GetActiveMode() == BOT_MODE_WATCHER then
            local enemyTowers = bot:GetNearbyTowers(1000, true)
            if Fu.IsValidBuilding(enemyTowers[1]) then
                local distToTower = GetUnitToUnitDistance(bot, enemyTowers[1])
                if distToTower < 1200 then
                    ShouldPullBackFromTower = true
                    pullBackLocation = Fu.AdjustLocationWithOffsetTowardsFountain(enemyTowers[1]:GetLocation(), 1200)
                    pullBackUntil = DotaTime() + PULL_BACK_HOLD
                    return bot:GetActiveModeDesire() + 0.05
                end
            end
        end
    end

    Utils.SetFrameProcessTime(bot)
    EnemyRoles.UpdateEnemyHeroPositions()

    IsAvoidingAbilityZone = false

    bot.laneToPush   = Fu.GetMostPushLaneDesire()
    bot.laneToDefend = Fu.GetMostDefendLaneDesire()

    if DotaTime() - lastIdleStateCheck >= 1 or isInIdleState then
        isInIdleState = Fu.CheckBotIdleState()
        lastIdleStateCheck = DotaTime()
    end

    if not beInitDone then
        beInitDone = true
        bePvNMode = Fu.Role.IsPvNMode()
        IsHeroCore = Fu.IsCore(bot)
        IsSupport  = not IsHeroCore
    end

    -- v2: objective loot persists between the 2s dropped-item scans until it is picked up / gone
    if ObjectiveLootItem ~= nil and (not IsLootOnGround(ObjectiveLootItem)
        or Fu.Item.GetEmptyInventoryAmount(bot) == 0
        or GetUnitToLocationDistance(bot, ObjectiveLootItem.location) > 2000) then
        ObjectiveLootItem = nil
    end
    ItemOpsDesire()
    if ObjectiveLootItem ~= nil
    and #(bot:GetNearbyHeroes(1000, true, BOT_MODE_NONE) or {}) == 0 then
        return RemapValClamped(GetUnitToLocationDistance(bot, ObjectiveLootItem.location), 1600, 0, BOT_MODE_DESIRE_HIGH, BOT_MODE_DESIRE_VERYHIGH)
    end

    -- Help ally: disabled during laning phase (causes bots to
    -- chase enemies and miss last hits). Only active post-laning.
    local target
    if not Fu.IsInLaningPhase() then
        local bCoreAtHome
        target, ShouldHelpWhenCoreIsTargeted, bCoreAtHome = X.ConsiderHelpWhenCoreIsTargeted()
        if ShouldHelpWhenCoreIsTargeted and Fu.IsValidHero(target) then
            local distToTarget = GetUnitToUnitDistance(bot, target)
            local nMaxDist = bCoreAtHome and 3300 or 2500
            if distToTarget < nMaxDist or Fu.GetHP(target) < 0.3 then
                SetStickyTarget(target)
                targetUnit = target
                -- v2 (calmer): was 0.85 -> 0.4 over 1000-4000. Protecting a core is still worth a bit more than
                -- a generic help-ally (0.65 max), but no longer overrides almost every other mode.
                -- Defending our own building: 0.69 -> 0.55, so even the far end beats push (0.525).
                local helpDesire = bCoreAtHome and RemapValClamped(distToTarget, 1000, 3300, 0.69, 0.55)
                    or RemapValClamped(distToTarget, 1000, 2500, 0.68, 0.4)
                StartHelping()
                -- Scale by bot HP: heavily suppress below 50%, zero below 25%
                return RemapValClamped(nBotHP, 0.25, 0.7, BOT_MODE_DESIRE_NONE, helpDesire)
            end
        end
    end

    nearbyAllies = Fu.GetAlliesNearLoc(bot:GetLocation(), 2200)
    nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 2000)

    if not Fu.IsInLaningPhase() then
        local nHelpDist, bAllyAtHome
        target, ShouldHelpAlly, nHelpDist, bAllyAtHome = ConsiderHelpAlly()
        if ShouldHelpAlly then
            SetStickyTarget(target)
            targetUnit = target
            -- v2: was a flat 0.4, which lost against farm (0.6) and push (0.525), so bots kept farming
            -- next to their dying team mates. Close fights beat farm/push (but stay at Valve's attack
            -- level, 0.65), far ones drop below push/farm so bots don't cross the map for every skirmish.
            -- Defending our own building: 0.68 -> 0.55 over 1000-3300 (beats push even from far away).
            local helpDesire = bAllyAtHome and RemapValClamped(nHelpDist or 3300, 1000, 3300, 0.68, 0.55)
                or RemapValClamped(nHelpDist or 2500, 1000, 2500, 0.65, 0.4)
            StartHelping()
            -- Scale by bot HP: suppress below 50%, zero below 30%
            return RemapValClamped(nBotHP, 0.3, 0.7, BOT_MODE_DESIRE_NONE, helpDesire)
        end
    end

	-- Tower danger: boost desire above Valve's attack (0.65) so our Think can pull bot back
	-- at 1200 units from tower where it still dies
	bTowerDanger = false
	if Fu.IsLaning(bot) then
		if DotaTime() < fTowerDangerUntil and vTowerDangerAwayLoc ~= nil then
			bTowerDanger = true
			return 0.7
		end
		local eTowersDesire = bot:GetNearbyTowers(900, true)
		if Fu.IsValidBuilding(eTowersDesire[1]) then
			local towerTarget = eTowersDesire[1]:GetAttackTarget()
			local allyCreeps = bot:GetNearbyLaneCreeps(900, false)
			local btTarget = Fu.GetProperTarget(bot)
			if towerTarget == bot
			or (#allyCreeps == 0 and (bot:WasRecentlyDamagedByTower(2.0) or (Fu.IsValidHero(btTarget) and Fu.IsRecklesslyDivingTower(bot, btTarget))))
			then
				bTowerDanger = true
				vTowerDangerAwayLoc = Fu.AdjustLocationWithOffsetTowardsFountain(eTowersDesire[1]:GetLocation(), 1200)
				fTowerDangerUntil = DotaTime() + TOWER_DANGER_HOLD
				return 0.7 -- beats Valve attack (0.65), Think will move bot away
			end
		end
	end

	-- Last-hit nearby creep at absolute priority, but not when low HP (let retreat win)
	if nBotHP > 0.3 then
		hTargetCreep = X.GetLastHitCreep()
		if Fu.IsValid(hTargetCreep) and Fu.CanBeAttacked(hTargetCreep) then
			return BOT_DESIRE_OVERRIDE * 1.5
		end
	end

    if not bot:IsAlive() or bot:GetCurrentActionType() == BOT_ACTION_TYPE_DELAY then
        return BOT_MODE_DESIRE_NONE
    end

    -- v2: alone with only enemy illusions around -> stop trading hits with them until they expire,
    -- keep farming / walk on instead (Think: X.IgnoreIllusionsThink). Kept up while it was on in the last second.
    if not bot.isBear then
        tIgnoredIllusions = Fu.GetIgnorableIllusions(bot, DotaTime() - fLastIgnoreIllusions <= 1.0)
        if tIgnoredIllusions ~= nil then
            fLastIgnoreIllusions = DotaTime()
            return IGNORE_ILLUSIONS_DESIRE
        end
    end

    -- Lone Druid item transfer desire (hero or bear)
    -- Peaceful time: no enemies nearby, not in fountain, not fighting
    if (botName == 'npc_dota_hero_lone_druid' or (bot.isBear and botName == 'npc_dota_hero_lone_druid_bear')) then
        local ld = Utils.GetLoneDruid(bot)
        local bearItemsMap = ld and ld.bearItemsMap
        if bearItemsMap and ld.hero and ld.bear
        and Fu.IsValidHero(ld.hero) and ld.hero:IsAlive()
        and Fu.IsValidHero(ld.bear) and ld.bear:IsAlive()
        and bot:DistanceFromFountain() > 3000
        then
            local enemies = Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}
            if #enemies == 0 and not Fu.IsInTeamFight(bot, 1200) then
                -- Check if hero has items for bear
                local needsTransfer = false
                for i = 0, 8 do
                    local item = ld.hero:GetItemInSlot(i)
                    if item ~= nil and bearItemsMap[item:GetName()]
                    and ld.bear:FindItemSlot(item:GetName()) < 0 then
                        needsTransfer = true
                        break
                    end
                end
                -- Also check for dropped items from hero
                if not needsTransfer then
                    for _, d in pairs(GetDroppedItemList()) do
                        if d and d.item and d.owner == ld.hero
                        and not string.find(d.item:GetName(), 'token') then
                            needsTransfer = true
                            break
                        end
                    end
                end
                if needsTransfer then
                    bot._ldItemTransfer = true
                    return 0.6  -- moderate desire, beats laning/farm but not fight/defend
                end
            end
        end
        bot._ldItemTransfer = false
    end

    -- Lone Druid BEAR: leash enforcement and hero following.
    if bot.isBear or botName == 'npc_dota_hero_lone_druid_bear' then
        bot._bearFollowHero = false -- reset every tick
        local ld = Utils.GetLoneDruid(bot)
        local hasScepter = bot:HasModifier('modifier_item_ultimate_scepter_consumed')
            or bot:FindItemSlot('item_ultimate_scepter') >= 0

        -- Hero dead: bear is free (especially with scepter)
        if not ld or not ld.hero or not Fu.IsValidHero(ld.hero) or not ld.hero:IsAlive() then
            -- No hero to follow. Bear acts independently.
        -- Has scepter: check if hero has items to transfer, otherwise fully free
        elseif hasScepter then
            local bearItemsMap = ld.bearItemsMap
            local hasItemForBear = false
            if bearItemsMap then
                for i = 0, 8 do
                    local item = ld.hero:GetItemInSlot(i)
                    if item ~= nil and bearItemsMap[item:GetName()]
                    and bot:FindItemSlot(item:GetName()) < 0 then
                        hasItemForBear = true
                        break
                    end
                end
            end
            -- Only follow for item transfer, otherwise independent
            if hasItemForBear then
                local heroDist = GetUnitToUnitDistance(bot, ld.hero)
                if heroDist > 700 then
                    bot._bearFollowHero = true
                    return 0.5
                end
            end
        -- No scepter: enforce leash (but not when bear needs to retreat to heal)
        else
            local heroDist = GetUnitToUnitDistance(bot, ld.hero)
            local bearHP = Fu.GetHP(bot)
            -- Don't enforce leash when bear is low HP — let retreat win
            if bearHP < 0.3 then
                bot._bearFollowHero = false
            -- Emergency: at leash limit
            elseif heroDist > 990 then
                bot._bearFollowHero = true
                return 0.6
            end
            -- Hero farming/rosh: bear can't go there alone
            local heroMode = ld.hero:GetActiveMode()
            if (heroMode == BOT_MODE_FARM or heroMode == BOT_MODE_ROSHAN or heroMode == BOT_MODE_SIDE_SHOP or heroMode == BOT_MODE_WATCHER)
            and heroDist > 700 then
                bot._bearFollowHero = true
                return 0.5
            end
        end
    end

    local nDesire = AttackSpecialUnit.GetDesire(bot)
    if nDesire > 0 then
        ShouldAttackSpecialUnit = true
        return RemapValClamped(nBotHP, 0.1, 0.8, BOT_MODE_DESIRE_NONE, nDesire)
    end

    if Fu.IsInLaningPhase() and bot:HasModifier('modifier_warlock_upheaval') then
        IsAvoidingAbilityZone = true
        return BOT_ACTION_DESIRE_VERYHIGH + 0.1
    end

    if HasModifierThatNeedToAvoidEffects() then
        IsAvoidingAbilityZone = true
        return RemapValClamped(nBotHP, 0.3, 1, BOT_ACTION_DESIRE_VERYHIGH, BOT_ACTION_DESIRE_NONE)
    end

    -- BOT_MODE_LANING is intentionally excluded from this allow-list — laning mode
    -- owns last-hit/deny, team_roam shouldn't compete during the laning phase.
    if not Fu.IsFarming(bot) and not Fu.IsPushing(bot) and not Fu.IsDefending(bot)
    and not Fu.IsDoingRoshan(bot) and not Fu.IsDoingTormentor(bot)
    and bot:GetActiveMode() ~= BOT_MODE_RUNE
    and bot:GetActiveMode() ~= BOT_MODE_SECRET_SHOP
    and bot:GetActiveMode() ~= BOT_MODE_OUTPOST
    and bot:GetActiveMode() ~= BOT_MODE_WARD
    and bot:GetActiveMode() ~= BOT_MODE_ATTACK
    and bot:GetActiveMode() ~= BOT_MODE_DEFEND_ALLY
    and bot:GetActiveMode() ~= BOT_MODE_ROAM then
        return BOT_ACTION_DESIRE_NONE
    elseif #nearbyAllies >= #nearbyEnemies then
        -- Clamp Carry/Support find-target returns to VERYHIGH+0.04 (=0.64) so
        -- override values like BOT_DESIRE_OVERRIDE * 1.5 don't escape this branch.
        local kFindTargetCap = BOT_MODE_DESIRE_VERYHIGH + 0.04
        if IsHeroCore then
            local botTarget, targetDesire = X.CarryFindTarget()
            if botTarget ~= nil then
                targetUnit = botTarget
                bot:SetTarget(botTarget)
                local d = RemapValClamped(nBotHP, 0, 0.4, BOT_MODE_DESIRE_NONE, targetDesire)
                return Clamp(d, 0, kFindTargetCap)
            end
        end
        if IsSupport then
            local botTarget, targetDesire = X.SupportFindTarget()
            if botTarget ~= nil then
                targetUnit = botTarget
                bot:SetTarget(botTarget)
                local d = RemapValClamped(nBotHP, 0, 0.4, BOT_MODE_DESIRE_NONE, targetDesire)
                return Clamp(d, 0, kFindTargetCap)
            end
        end

        if bot:IsAlive() and bot:DistanceFromFountain() > 4600 then
            if towerTime ~= 0 and X.IsValid(towerCreep) and DotaTime() < towerTime + towerCreepTime then
                return BOT_MODE_DESIRE_VERYHIGH
            else
                towerTime, towerCreepMode = 0, false
            end

            towerCreepTime, towerCreep = X.ShouldAttackTowerCreep(bot)
            if towerCreepTime ~= 0 and towerCreep ~= nil then
                if towerTime == 0 then
                    towerTime = DotaTime()
                    towerCreepMode = true
                end
                bot:SetTarget(towerCreep)
                return BOT_MODE_DESIRE_VERYHIGH
            end
        end
    end

    -- Fallback: if bot has nothing to do, find the nearest ally that IS busy
    -- and follow them. This is the universal catch-all for low-desire states.
    -- if bot:IsAlive() and DotaTime() > 0 then
    --     local bestAlly = nil
    --     local bestDist = 99999
    --     for i = 1, 5 do
    --         local ally = GetTeamMember(i)
    --         if ally ~= nil and ally ~= bot
    --         and Fu.IsValidHero(ally) and ally:IsAlive()
    --         and not ally:IsIllusion()
    --         then
    --             local allyDesire = ally:GetActiveModeDesire()
    --             local allyMode = ally:GetActiveMode()
    --             -- Follow any ally with meaningful desire (> 0.1)
    --             -- Skip allies that are retreating/shopping/idle
    --             if allyDesire > 0.1
    --             and allyMode ~= BOT_MODE_RETREAT
    --             and allyMode ~= BOT_MODE_SECRET_SHOP
    --             and allyMode ~= BOT_MODE_SIDE_SHOP
    --             and allyMode ~= BOT_MODE_WATCHER
    --             then
    --                 local dist = GetUnitToUnitDistance(bot, ally)
    --                 if dist < bestDist then
    --                     bestDist = dist
    --                     bestAlly = ally
    --                 end
    --             end
    --         end
    --     end
    --     if bestAlly ~= nil then
    --         ShouldFollowAlly = true
    --         followAllyTarget = bestAlly
    --         -- Higher desire than any garbage mode (0.3 pre-adjust = 0.21 post)
    --         -- This must beat push minimum floor (0.15 * 0.7 = 0.105)
    --         return IsSupport and 0.35 or 0.3
    --     end

    --     -- No ally doing anything useful — go to the best push lane front
    --     ShouldFollowAlly = true
    --     followAllyTarget = nil
    --     return IsSupport and 0.3 or 0.25
    -- end

    return 0.0
end

-- v2: the bot is alone and only enemy illusions are around (tIgnoredIllusions). Always issues an action.
function X.IgnoreIllusionsThink()
    local nRange = bot:GetAttackRange()
    local nAttackTime = bot:GetSecondsPerAttack()
    local bLaning = Fu.IsInLaningPhase()

    -- 1) an illusion that dies in about two hits and is right here: take it (illusions take extra damage)
    for _, illu in pairs(tIgnoredIllusions) do
        if Fu.IsValidHero(illu) and Fu.CanBeAttacked(illu)
        and GetUnitToUnitDistance(bot, illu) <= nRange + 150
        and bot:GetEstimatedDamageToTarget(true, illu, nAttackTime * 2, DAMAGE_TYPE_PHYSICAL) >= illu:GetHealth()
        then
            bot:Action_AttackUnit(illu, true)
            return
        end
    end

    -- 2) keep doing something useful: the weakest creep close by (lane creeps; after laning also the camp
    --    being farmed). During laning only last hits, so the bot doesn't push its lane.
    local tCreeps = {}
    for _, c in pairs(bot:GetNearbyLaneCreeps(900, true) or {}) do table.insert(tCreeps, c) end
    if not bLaning then
        for _, c in pairs(bot:GetNearbyNeutralCreeps(700) or {}) do table.insert(tCreeps, c) end
    end
    local hCreep, nBestHP = nil, math.huge
    for _, c in pairs(tCreeps) do
        if Fu.IsValid(c) and Fu.CanBeAttacked(c) and c:GetHealth() < nBestHP
        and (not bLaning
            or (bot:GetEstimatedDamageToTarget(true, c, nAttackTime, DAMAGE_TYPE_PHYSICAL) >= c:GetHealth()
                and not Fu.ShouldYieldLastHitToCore(bot, c)))
        then
            hCreep, nBestHP = c, c:GetHealth()
        end
    end
    if hCreep ~= nil then
        bot:Action_AttackUnit(hCreep, true)
        return
    end

    -- 3) nothing to hit: walk away from the illusions, to the closest ally hero or back to our lane front
    local vGoal, nBest = nil, 6000
    for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
        if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() and not ally.isBear then
            local d = GetUnitToUnitDistance(bot, ally)
            if d < nBest then vGoal, nBest = ally:GetLocation(), d end
        end
    end
    if vGoal == nil then
        local nLane = bot:GetAssignedLane()
        if nLane == nil or nLane == LANE_NONE then nLane = LANE_MID end
        vGoal = GetLaneFrontLocation(GetTeam(), nLane, -300)
    end
    if GetUnitToLocationDistance(bot, vGoal) > 400 then
        bot:Action_MoveToLocation(vGoal + RandomVector(100))
        return
    end

    -- 4) already there and still nothing better to do: hitting the closest illusion costs nothing
    local hClosest, nClosest = nil, math.huge
    for _, illu in pairs(tIgnoredIllusions) do
        if Fu.IsValidHero(illu) and Fu.CanBeAttacked(illu) and GetUnitToUnitDistance(bot, illu) < nClosest then
            hClosest, nClosest = illu, GetUnitToUnitDistance(bot, illu)
        end
    end
    if hClosest ~= nil then
        bot:Action_AttackUnit(hClosest, false)
    else
        bot:Action_MoveToLocation(vGoal + RandomVector(150))
    end
end

function X.GetLastHitCreep()
	local nPos = Fu.GetPosition(bot)
	-- pos 4/5 decide per creep below (Fu.ShouldYieldLastHitToCore). With Support_LastHit_Share = 1 they
	-- keep the old blanket rule (no last hits at all with a core within 800).
	local bSupport = (nPos == 4 or nPos == 5) and Fu.GetSupportLastHitShare() < 1
	if Fu.IsRetreating(bot)
	or (not bSupport and not Fu.IsCore(bot) and Fu.IsThereCoreNearby(800))
	or Fu.IsInTeamFight(bot, 1200)
	then
		return nil
	end

	local nEnemyTowers = bot:GetNearbyTowers(1000, true)
	local nEnemyCreeps = bot:GetNearbyCreeps(1200, true)
	for _, creep in pairs(nEnemyCreeps) do
		if Fu.IsValid(creep)
		and Fu.CanBeAttacked(creep)
		and Fu.IsInRange(bot, creep, bot:GetAttackRange() + 300)
		and not Fu.IsRoshan(creep)
		and not Fu.IsTormentor(creep)
		then
			local nDelay = Fu.GetAttackProDelayTime(bot, creep)
			if Fu.WillKillTarget(creep, bot:GetAttackDamage()-1, DAMAGE_TYPE_PHYSICAL, nDelay)
			and not (bSupport and Fu.ShouldYieldLastHitToCore(bot, creep))
			and (#nEnemyTowers == 0 or (Fu.IsValidBuilding(nEnemyTowers[1]) and not Fu.IsInRange(creep, nEnemyTowers[1], 750)))
			then
				local nInRangeAlly = Fu.GetAlliesNearLoc(creep:GetLocation(), 1000)
				local nInRangeEnemy = Fu.GetEnemiesNearLoc(creep:GetLocation(), 1000)
				if #nInRangeAlly >= #nInRangeEnemy then
					return creep
				end
			end
		end
	end

	return nil
end

-- ==============================
-- Avoid zones
-- ==============================
function HasModifierThatNeedToAvoidEffects()
    return bot:HasModifier('modifier_jakiro_macropyre_burn')
        or bot:HasModifier('modifier_dark_seer_wall_slow')
        or ((bot:HasModifier('modifier_sandking_sand_storm_slow') or bot:HasModifier('modifier_sand_king_epicenter_slow'))
            and (not bot:HasModifier("modifier_black_king_bar_immune")
                or not bot:HasModifier("modifier_magic_immune")
                or not bot:HasModifier("modifier_omniknight_repel")))
end

-- ==============================
-- Desire Helpers
-- ==============================
-- v2: look at every ally in range (not just the closest one) and join the fight of the ally that is
-- actually being hit. Returns enemyTarget, shouldHelp, distanceToAlly.
function ConsiderHelpAlly()
    -- Don't help if we're too low — we'll just feed
    if Fu.GetHP(bot) < 0.45 then return nil, false end
    if bot:WasRecentlyDamagedByAnyHero(2.0) and Fu.GetHP(bot) < 0.6 then return nil, false end

    local tp = Customize.TeamPlay or {}
    local nJoin = tp.TeamFight_Join or 1
    if nJoin <= 0 then return nil, false end

    -- v2 (calmer): 2500 for supports, 2000 for cores (1600 in lane), +800 per TeamFight_Join step above 1
    local nRadius = (Fu.IsCore(bot) and 2000 or 2500) + 800 * math.max(0, nJoin - 1)
    if Fu.IsCore(bot) and Fu.IsInLaningPhase() then nRadius = 1600 end
    -- v2 Defend_Priority: fights at our own buildings are defences, joined from further away
    local nDefPrio = Fu.IsInLaningPhase() and 0 or Fu.GetDefendPriority()
    local nHomeRadius = nRadius + 800 * nDefPrio
    local nModeDesire = bot:GetActiveModeDesire()
    if IsBusyFighting() or (Fu.IsRetreating(bot) and nModeDesire > 0.7) then
        return nil, false
    end

    local bestEnemy, bestAllyDist, bBestAtHome = nil, math.huge, false
    for i = 1, #GetTeamPlayers(GetTeam()) do
        local ally = GetTeamMember(i)
        local nDistToAlly = ally ~= nil and GetUnitToUnitDistance(bot, ally) or math.huge
        local bAtHome = false
        if ally ~= nil and ally ~= bot and Fu.IsValidHero(ally) and ally:IsAlive()
        and nDistToAlly <= nHomeRadius
        then
            bAtHome = nDefPrio > 0 and Fu.IsLocNearOurBuilding(ally:GetLocation(), 1000)
        end
        if ally ~= nil and ally ~= bot and Fu.IsValidHero(ally) and ally:IsAlive()
        and (nDistToAlly <= nRadius or (bAtHome and nDistToAlly <= nHomeRadius))
        then
            local nHome = bAtHome and 1 or 0 -- the building fights with us
            local nInRangeAlly = Fu.GetAlliesNearLoc(ally:GetLocation(), 1200)
            local nInRangeEnemy = Fu.GetEnemiesNearLoc(ally:GetLocation(), 1600)
            -- Risk check: with us joining, the fight must not be hopeless
            local bWorthIt = #nInRangeEnemy > 0 and #nInRangeEnemy <= #nInRangeAlly + 1 + nHome
            -- Already covered: enough allies are there, don't send everyone from far away
            if bWorthIt and nDistToAlly > 1600 and #nInRangeAlly >= #nInRangeEnemy + 2 + nHome then
                bWorthIt = false
            end
            -- A real fight, not a poke: the ally is hurt, or several enemies are on it.
            -- At our own building any hit on the ally counts (the enemy is sieging).
            local bRealFight = bAtHome or Fu.GetHP(ally) < 0.7 or #nInRangeEnemy >= 2
            local nFollowDist = bAtHome and 2500 or 1600
            if bWorthIt then
                for _, enemyHero in pairs(nInRangeEnemy) do
                    if Fu.IsValidHero(enemyHero)
                    and GetUnitToUnitDistance(enemyHero, ally) <= 1600
                    and ((bRealFight
                            and (enemyHero:GetAttackTarget() == ally
                                or Fu.IsChasingTarget(enemyHero, ally)
                                or ally:WasRecentlyDamagedByHero(enemyHero, 2.0)))
                        -- follow an ally's own initiation only when we're close by
                        or (nDistToAlly <= nFollowDist and IsAttackingHero(ally, enemyHero)))
                    then
                        local d = GetUnitToUnitDistance(bot, ally)
                        if d < bestAllyDist then
                            bestAllyDist = d
                            bestEnemy = enemyHero
                            bBestAtHome = bAtHome
                        end
                    end
                end
            end
        end
    end

    if bestEnemy ~= nil then
        return bestEnemy, true, bestAllyDist, bBestAtHome
    end
    return nil, false
end

-- ==============================
-- Lifecycle
-- ==============================
function OnStart() end

function OnEnd()
    towerTime = 0
    towerCreepMode = false
    PickedItem = nil
    ObjectiveLootItem = nil
    ShouldFollowAlly = false
    followAllyTarget = nil
end

-- ==============================
-- Think
-- ==============================
function Think()
    -- Unstuck action: if we took over from a stuck Valve mode, do something useful
    -- This MUST be before any skip/guard checks since it's critical recovery logic
    if bot._stuckUnsticking then
        local enemies = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}
        if #enemies > 0 and Fu.IsValidHero(enemies[1]) and Fu.CanBeAttacked(enemies[1]) then
            bot:Action_AttackUnit(enemies[1], false)
            bot._stuckModeTime = nil
            bot._stuckUnsticking = false
            return
        end
        -- No enemies — move to lane
        local lane = bot:GetAssignedLane()
        if lane == nil or lane == LANE_NONE then lane = LANE_MID end
        bot:Action_MoveToLocation(GetLaneFrontLocation(GetTeam(), lane, 0))
        bot._stuckModeTime = nil
        bot._stuckUnsticking = false
        return
    end

    if Fu.CanNotUseAction(bot) then return end

    -- v2: stuck recovery walk
    if bot._v2StuckUntil ~= nil and DotaTime() < bot._v2StuckUntil and bot._v2StuckTarget ~= nil then
        bot:Action_MoveToLocation(bot._v2StuckTarget)
        return
    end

    -- Pull back from enemy tower during laning (flag set by GetDesire)
    if ShouldPullBackFromTower and pullBackLocation ~= nil then
        bot:Action_MoveToLocation(pullBackLocation + RandomVector(50))
        return
    end

    -- Bear: follow hero, mirror hero's target
    if bot._bearFollowHero then
        local ld = Utils.GetLoneDruid(bot)
        if ld and ld.hero and Fu.IsValidHero(ld.hero) and ld.hero:IsAlive() then
            -- Mirror hero's target if available and within leash
            local heroTarget = Fu.GetProperTarget(ld.hero)
            if Fu.IsValid(heroTarget) and Fu.CanBeAttacked(heroTarget) then
                local distToTarget = GetUnitToUnitDistance(bot, heroTarget)
                local distToHero = GetUnitToUnitDistance(bot, ld.hero)
                -- Only attack if staying within leash range of hero
                if distToTarget < 1000 and distToHero < 900 then
                    bot:Action_AttackUnit(heroTarget, true)
                    return
                end
            end
            -- No target or too far: walk to hero
            bot:Action_MoveToLocation(ld.hero:GetLocation())
            return
        end
    end

    -- v2: pick up objective loot (Greater Horn of Battle / Roshan's Banner)
    if ObjectiveLootItem ~= nil and ObjectiveLootItem.item ~= nil and not ObjectiveLootItem.item:IsNull() then
        local dist = GetUnitToLocationDistance(bot, ObjectiveLootItem.location)
        if dist > 100 then
            bot:Action_MoveToLocation(ObjectiveLootItem.location)
        else
            bot:Action_PickUpItem(ObjectiveLootItem.item)
        end
        return
    end

    ItemOpsThink()

	if Fu.IsValid(hTargetCreep) then
		bot:Action_AttackUnit(hTargetCreep, true)
		return
	end

	if tIgnoredIllusions ~= nil then
		X.IgnoreIllusionsThink()
		return
	end

	-- Validity guard only (no leash check — the desire layer chose this target,
	-- so let Think follow through and attack it).
	if targetUnit ~= nil then
		if (not Fu.Utils.IsValidUnit(targetUnit)) or (not X.CanBeAttacked(targetUnit)) then
			targetUnit = nil
		end
	end

    if IsAvoidingAbilityZone then
        bot:Action_MoveToLocation(Utils.GetOffsetLocationTowardsTargetLocation(bot:GetLocation(), Fu.GetTeamFountain(), 600) + RandomVector(200))
        return
    end

    -- Tower pull-back: flag set by GetDesire, just act on it here
    if bTowerDanger then
        if vTowerDangerAwayLoc ~= nil then
            bot:Action_MoveToLocation(vTowerDangerAwayLoc)
            return
        end
        local eTowersNearby = bot:GetNearbyTowers(900, true)
        if Fu.IsValidBuilding(eTowersNearby[1]) then
            bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(eTowersNearby[1]:GetLocation(), 900))
            return
        end
    end

    -- Lone Druid item transfer (desire was set in GetDesireHelper)
    if bot._ldItemTransfer then
        local ld = Utils.GetLoneDruid(bot)
        local bearItemsMap = ld and ld.bearItemsMap

        if bearItemsMap and ld.hero and ld.bear
        and Fu.IsValidHero(ld.hero) and Fu.IsValidHero(ld.bear) then
            -- BEAR side: pick up dropped items, walk toward hero
            if bot.isBear then
                -- Check for dropped items first
                for _, d in pairs(GetDroppedItemList()) do
                    if d and d.item and d.owner == ld.hero
                    and not string.find(d.item:GetName(), 'token') then
                        local dist = GetUnitToLocationDistance(bot, d.location)
                        if dist <= 100 then
                            bot:Action_PickUpItem(d.item)
                            return
                        elseif dist < 800 then
                            bot:Action_MoveToLocation(d.location)
                            return
                        end
                    end
                end
                -- No dropped items — walk toward hero
                local heroDist = GetUnitToUnitDistance(bot, ld.hero)
                if heroDist > 250 then
                    bot:Action_MoveToLocation(ld.hero:GetLocation())
                    return
                end
            -- HERO side: walk to bear and drop items
            else
                local bearDist = GetUnitToUnitDistance(bot, ld.bear)
                if bearDist > 400 then
                    bot:Action_MoveToLocation(ld.bear:GetLocation())
                    return
                end
                -- Adjacent — drop one item
                for i = 0, 8 do
                    local item = bot:GetItemInSlot(i)
                    if item ~= nil and bearItemsMap[item:GetName()]
                    and ld.bear:FindItemSlot(item:GetName()) < 0 then
                        bot:Action_DropItem(item, ld.bear:GetLocation())
                        return
                    end
                end
            end
        end
    end

    if ShouldAttackSpecialUnit then
        if Fu.IsValid(bot.special_unit_target) then
            bot:Action_AttackUnit(bot.special_unit_target, false)
            return
        end
    end

    if towerCreepMode then
        bot:Action_AttackUnit(towerCreep, false)
        return
    end

    if isInIdleState then
        isInIdleState = Fu.CheckBotIdleState()
    end

    -- Attack target (HP/risk gating handled by GetDesire — ConsiderHelp* functions
    -- reject low-HP and outnumbered scenarios, so Think trusts the desire)
    if Fu.Utils.IsValidUnit(targetUnit) and (ShouldHelpAlly or IsHeroCore or IsSupport) then
        local dist = GetUnitToUnitDistance(bot, targetUnit)
        local attackRange = bot:GetAttackRange()

        -- Ranged hero: maintain attack range distance instead of walking into melee
        if attackRange >= 400 and dist > attackRange + 100 then
            local approachLoc = Fu.VectorTowards(targetUnit:GetLocation(), bot:GetLocation(), attackRange - 50)
            bot:Action_MoveToLocation(approachLoc)
        else
            bot:Action_AttackUnit(targetUnit, false)
        end
        return
    end

    -- Follow-ally fallback: move toward mission rally point or nearest ally
    -- if ShouldFollowAlly then
    --     if followAllyTarget ~= nil and Fu.IsValidHero(followAllyTarget) and followAllyTarget:IsAlive() then
    --         local dist = GetUnitToUnitDistance(bot, followAllyTarget)
    --         if dist > 400 then
    --             bot:Action_MoveToLocation(followAllyTarget:GetLocation())
    --         end
    --     else
    --         local lane = bot:GetAssignedLane() or LANE_MID
    --         bot:Action_MoveToLocation(GetLaneFrontLocation(GetTeam(), lane, 0))
    --     end
    --     return
    -- end
end

-- ==============================
-- Support / Carry target selection
-- (guarded by emergency retreat)
-- ==============================
function X.SupportFindTarget()
	local nBotHP = Fu.GetHP(bot)
    if X.CanNotUseAttack(bot) or DotaTime() < 0 then return nil, 0 end

    -- Tower dive prevention: don't chase heroes under tower if team can't guarantee kill
    local nEnemyTowersNearby = bot:GetNearbyTowers(800, true)
    if Fu.IsValidBuilding(nEnemyTowersNearby[1]) then
        local currentTarget = Fu.GetProperTarget(bot)
        if Fu.IsValidHero(currentTarget) and Fu.IsRecklesslyDivingTower(bot, currentTarget) then
            return nil, 0
        end
    end

    local IsModeSuitHit = X.IsModeSuitToHitCreep(bot)
    local nAttackRange = math.min(bot:GetAttackRange() + 50, 1200)

    local nTarget = Fu.GetProperTarget(bot)
    local botMode = bot:GetActiveMode()
    local botLV   = bot:GetLevel()
    local botAD   = bot:GetAttackDamage()
    local botBAD  = X.GetAttackDamageToCreep(bot) - 1

    -- v2: during laning a support doesn't keep right-clicking an enemy creep that its core can take
    if X.CanBeAttacked(nTarget) and nTarget == targetUnit and GetUnitToUnitDistance(bot, nTarget) <= 1600
    and not (Fu.IsInLaningPhase() and not nTarget:IsHero() and nTarget:GetTeam() ~= bot:GetTeam()
        and Fu.ShouldYieldLastHitToCore(bot, nTarget)) then
        if nTarget:GetTeam() == bot:GetTeam() then
            if nTarget:GetHealth() > X.GetLastHitHealth(bot, nTarget) then
                return nTarget, BOT_MODE_DESIRE_VERYHIGH * 1.08
            end
            return nTarget, BOT_MODE_DESIRE_VERYHIGH * 1.04
        end
        if nTarget:IsCourier()
        and GetUnitToUnitDistance(bot, nTarget) <= nAttackRange + 300
        and nBotHP > 0.3 and not Fu.IsRetreating(bot) then
            return nTarget, BOT_DESIRE_OVERRIDE * 1.5
        end
        if nTarget:IsHero() and not Fu.IsInLaningPhase() and (bot:GetCurrentMovementSpeed() < 300 or botLV >= 25) then
            return nTarget, BOT_DESIRE_OVERRIDE * 1.2
        end
        if Fu.IsPushing(bot) and not nTarget:IsHero() then return nil, 0 end
        if not nTarget:IsHero() and GetUnitToUnitDistance(bot, nTarget) < nAttackRange + 50 then
            return nTarget, BOT_DESIRE_OVERRIDE * 0.98
        end
        if not nTarget:IsHero() and GetUnitToUnitDistance(bot, nTarget) > nAttackRange + 300 then
            return nTarget, BOT_DESIRE_OVERRIDE * 0.7
        end
        return nTarget, BOT_DESIRE_OVERRIDE * 0.96
    end

	-- Avoid derailing laning/pushing for courier hunts
	if not Fu.IsInLaningPhase() and not Fu.IsPushing(bot) then
		local enemyCourier = X.GetEnemyCourier(bot, nAttackRange + botLV * 2 + 20)  -- or +30 in carry version
		if enemyCourier ~= nil and not enemyCourier:IsAttackImmune() and not enemyCourier:IsInvulnerable()
		and nBotHP > 0.3 and not Fu.IsRetreating(bot) then
			return enemyCourier, BOT_DESIRE_OVERRIDE * 1.2
		end
	end

    if botMode == BOT_MODE_RETREAT and botLV > 9 and not X.CanBeInVisible(bot) and X.ShouldNotRetreat(bot) then
        nTarget = Fu.GetAttackableWeakestUnit(bot, nAttackRange + 50, true, true)
        if nTarget ~= nil then return nTarget, BOT_DESIRE_OVERRIDE * 1.09 end
    end

    local attackDamage = botBAD - 1
    if IsModeSuitHit and not X.HasHumanAlly(bot) and (nBotHP > 0.5 or not bot:WasRecentlyDamagedByAnyHero(2.0)) then
        local nBonusRange = botLV > 20 and 200 or (botLV > 12 and 300 or 400)
        nTarget = X.GetNearbyLastHitCreep(false, true, attackDamage, nAttackRange + nBonusRange, bot)
        -- v2: same etiquette as laning (this path runs in roam / ward / rune / ... modes next to the lane)
        if nTarget ~= nil and not Fu.ShouldYieldLastHitToCore(bot, nTarget) then
            return nTarget, BOT_MODE_DESIRE_ABSOLUTE
        end

        local nEnemyTowers = bot:GetNearbyTowers(nAttackRange + 150, true)
        if X.CanBeAttacked(nEnemyTowers[1]) and Fu.IsWithoutTarget(bot) and X.IsLastHitCreep(nEnemyTowers[1], botAD * 2) then
            return nEnemyTowers[1], BOT_MODE_DESIRE_ABSOLUTE
        end

        local nNeutrals = bot:GetNearbyNeutralCreeps(nAttackRange + 150)
        local nAllies = Fu.GetNearbyHeroes(bot, 1300, false, BOT_MODE_NONE)
        if Fu.IsWithoutTarget(bot) and botMode ~= BOT_MODE_FARM and #nNeutrals > 0 and #nAllies <= 1 then
            for i = 1, #nNeutrals do
                if X.CanBeAttacked(nNeutrals[i]) and not X.IsAllysTarget(nNeutrals[i])
                and not Fu.IsTormentor(nNeutrals[i]) and not Fu.IsRoshan(nNeutrals[i])
                and X.IsLastHitCreep(nNeutrals[i], attackDamage) then
                    return nNeutrals[i], BOT_MODE_DESIRE_ABSOLUTE
                end
            end
        end
    end

    local denyDamage = botAD + 3
    local nNearbyEnemyHeroes = Fu.GetNearbyHeroes(bot, 750, true, BOT_MODE_NONE)
    if IsModeSuitHit and bot:GetLevel() <= 8
    and bot:GetNetWorth() < 13998
    and (nBotHP > 0.38 or not bot:WasRecentlyDamagedByAnyHero(3.0))
    and (nNearbyEnemyHeroes[1] == nil or nNearbyEnemyHeroes[1]:GetLevel() < 10)
    and bot:DistanceFromFountain() > 3800
    and Fu.GetDistanceFromEnemyFountain(bot) > 5000 then

        local nWillAttackCreeps = X.GetExceptRangeLastHitCreep(true, attackDamage * 1.1, 0, nAttackRange + 60, bot)
        if nWillAttackCreeps == nil or denyDamage > 130 or not X.IsOthersTarget(nWillAttackCreeps) or not X.IsMostAttackDamage(bot) then
            nTarget = X.GetNearbyLastHitCreep(false, false, denyDamage, nAttackRange + 300, bot)
            if nTarget ~= nil then return nTarget, BOT_DESIRE_OVERRIDE * 0.97 end
        end

        local nAllyTowers = bot:GetNearbyTowers(nAttackRange + 300, false)
        if Fu.IsWithoutTarget(bot) and #nAllyTowers > 0 then
            if X.CanBeAttacked(nAllyTowers[1]) and Fu.GetHP(nAllyTowers[1]) < 0.08 and X.IsLastHitCreep(nAllyTowers[1], denyDamage * 3) then
                return nAllyTowers[1], BOT_MODE_DESIRE_ABSOLUTE
            end
        end
    end

    return nil, 0
end

function X.CarryFindTarget()
	local nBotHP = Fu.GetHP(bot)
    if X.CanNotUseAttack(bot) or DotaTime() < 0 then return nil, 0 end

    -- Tower dive prevention: don't chase heroes under tower if team can't guarantee kill
    local nEnemyTowersNearby = bot:GetNearbyTowers(800, true)
    if Fu.IsValidBuilding(nEnemyTowersNearby[1]) then
        local currentTarget = Fu.GetProperTarget(bot)
        if Fu.IsValidHero(currentTarget) and Fu.IsRecklesslyDivingTower(bot, currentTarget) then
            return nil, 0
        end
    end

    local IsModeSuitHit = X.IsModeSuitToHitCreep(bot)
    local nAttackRange = math.min(bot:GetAttackRange() + 50, 1170)
    if botName == "npc_dota_hero_templar_assassin" then nAttackRange = nAttackRange + 100 end

	local nTarget = Fu.GetProperTarget(bot);	
	local botHP   = bot:GetHealth()/bot:GetMaxHealth();
	local botMode = bot:GetActiveMode();
	local botLV   = bot:GetLevel();
    local botAD   = bot:GetAttackDamage() - 0.8
    local botBAD  = X.GetAttackDamageToCreep(bot) - 1.2

    if X.CanBeAttacked(nTarget) and nTarget == targetUnit and GetUnitToUnitDistance(bot, nTarget) <= 1600 then
        if nTarget:GetTeam() == bot:GetTeam() then
            if nTarget:GetHealth() > X.GetLastHitHealth(bot, nTarget) then
                return nTarget, BOT_MODE_DESIRE_VERYHIGH * 1.08
            end
            return nTarget, BOT_MODE_DESIRE_VERYHIGH * 1.04
        end
        if nTarget:IsCourier()
        and GetUnitToUnitDistance(bot, nTarget) <= nAttackRange + 300
        and nBotHP > 0.3 and not Fu.IsRetreating(bot) then
            return nTarget, BOT_DESIRE_OVERRIDE * 1.5
        end
        if nTarget:IsHero() and not Fu.IsInLaningPhase() and (bot:GetCurrentMovementSpeed() < 300 or botLV >= 25) then
            if botName == "npc_dota_hero_antimage" then
                local bAbility = bot:GetAbilityByName("antimage_blink")
                if bAbility ~= nil and bAbility:IsFullyCastable() then return nil, BOT_MODE_DESIRE_NONE end
            end
            return nTarget, BOT_DESIRE_OVERRIDE * 1.2
        end
        if Fu.IsPushing(bot) and not nTarget:IsHero() then return nil, 0 end
        if not nTarget:IsHero() and GetUnitToUnitDistance(bot, nTarget) < nAttackRange + 50 then
            return nTarget, BOT_DESIRE_OVERRIDE * 0.98
        end
        if not nTarget:IsHero() and GetUnitToUnitDistance(bot, nTarget) > nAttackRange + 300 then
            return nTarget, BOT_DESIRE_OVERRIDE * 0.7
        end
        return nTarget, BOT_DESIRE_OVERRIDE * 0.96
    end

    if bot:HasModifier('modifier_phantom_lancer_phantom_edge_boost') then
        return nil, 0
    end

	-- Avoid derailing laning/pushing for courier hunts
	if not Fu.IsInLaningPhase() and not Fu.IsPushing(bot) then
		local enemyCourier = X.GetEnemyCourier(bot, nAttackRange + botLV * 2 + 20)  -- or +30 in carry version
		if enemyCourier ~= nil and not enemyCourier:IsAttackImmune() and not enemyCourier:IsInvulnerable()
		and nBotHP > 0.3 and not Fu.IsRetreating(bot) then
			return enemyCourier, BOT_DESIRE_OVERRIDE * 1.2
		end
	end

    if botMode == BOT_MODE_RETREAT
    and botName ~= "npc_dota_hero_bristleback"
    and botLV > 9
    and not X.CanBeInVisible(bot)
    and X.ShouldNotRetreat(bot) then
        nTarget = Fu.GetAttackableWeakestUnit(bot, nAttackRange + 50, true, true)
        if nTarget ~= nil then return nTarget, BOT_DESIRE_OVERRIDE * 1.09 end
    end

    local cItem = Fu.IsItemAvailable("item_echo_sabre")
    if  cItem ~= nil and (cItem:IsFullyCastable() or cItem:GetCooldownTimeRemaining() < bot:GetAttackPoint() +0.8)
		and IsModeSuitHit
		and (botHP > 0.35 or not bot:WasRecentlyDamagedByAnyHero(1.0))
	then
		local echoDamage = botBAD *2;
		if (cItem:IsFullyCastable() or cItem:GetCooldownTimeRemaining() <  bot:GetAttackPoint())
		then
			nTarget = X.GetNearbyLastHitCreep(true, true, echoDamage, 350, bot);
			if nTarget ~= nil then return nTarget,BOT_MODE_DESIRE_ABSOLUTE *0.98; end
		end
		local nEnemyTowers = bot:GetNearbyTowers(1000,true);			
		if (cItem:IsFullyCastable() or cItem:GetCooldownTimeRemaining() <  bot:GetAttackPoint() +0.8)
			and #nEnemyTowers == 0
		then
			for i=400, 580, 60 do
				nTarget = X.GetExceptRangeLastHitCreep(true, echoDamage, 350, i, bot);
				if nTarget ~= nil 
				   then return nTarget,BOT_MODE_DESIRE_HIGH; end
			end
		end
	end

	local attackDamage = botBAD;
	if  IsModeSuitHit
		and not X.HasHumanAlly( bot )
		and ( botHP > 0.5 or not bot:WasRecentlyDamagedByAnyHero(2.0))
	then
		local nBonusRange = 430;
		if botLV > 12 then nBonusRange = 380; end
		if botLV > 20 then nBonusRange = 330; end

		nTarget = X.GetNearbyLastHitCreep(true, true, attackDamage, nAttackRange + nBonusRange, bot);
		if nTarget ~= nil
		then
			return nTarget,BOT_MODE_DESIRE_ABSOLUTE;
		end
	end

	local denyDamage = botAD + 3
	local nNearbyEnemyHeroes = bot:GetNearbyHeroes(650,true,BOT_MODE_NONE);
	if  IsModeSuitHit 
		and ( botHP > 0.38 or not bot:WasRecentlyDamagedByAnyHero(3.0))
		and (nNearbyEnemyHeroes[1] == nil or nNearbyEnemyHeroes[1]:GetLevel() < 12)
		and bot:DistanceFromFountain() > 3800
		and Fu.GetDistanceFromEnemyFountain(bot) > 5000
	then
		if bot:GetLevel() <= 8
		then
			local nWillAttackCreeps = X.GetExceptRangeLastHitCreep(true, attackDamage *1.5, 0, nAttackRange +60, bot);
			if nWillAttackCreeps == nil
				or denyDamage > 130
				or not X.IsOthersTarget(nWillAttackCreeps)
				or not X.IsMostAttackDamage(bot)
			then
				nTarget = X.GetNearbyLastHitCreep(false, false, denyDamage, nAttackRange +300, bot);
				if nTarget ~= nil then
					return nTarget,BOT_MODE_DESIRE_ABSOLUTE *0.97;
				end
			end
		end

		local nAllyTowers = bot:GetNearbyTowers(nAttackRange + 300, false);
		if Fu.IsWithoutTarget(bot)
		   and #nAllyTowers > 0
		then
			if X.CanBeAttacked(nAllyTowers[1])
			   and Fu.GetHP(nAllyTowers[1]) < 0.05
			   and X.IsLastHitCreep(nAllyTowers[1],denyDamage * 3)
			then
				return nAllyTowers[1],BOT_MODE_DESIRE_ABSOLUTE;
			end
		end
	end

	if  IsModeSuitHit
		and bot:GetLevel() <= 8
		and X.CanAttackTogether(bot)
		and (nNearbyEnemyHeroes[1] == nil or nNearbyEnemyHeroes[1]:GetLevel() < 12)
		and bot:DistanceFromFountain() > 3800
		and Fu.GetDistanceFromEnemyFountain(bot) > 5000
	 then
	     local nAllies = bot:GetNearbyHeroes(1200,false,BOT_MODE_NONE);
		 local nNum = X.GetCanTogetherCount(nAllies)
		 local centerAlly = X.GetMostDamageUnit(nAllies);
		 if centerAlly ~= nil and nNum >= 2
		 then
			local nTowerCreeps = centerAlly:GetNearbyLaneCreeps(1600,true);
			local nAllyTower = bot:GetNearbyTowers(1400,false);
			if(nAllyTower[1] ~= nil and nAllyTower[1]:GetAttackTarget() ~= nil)
			then
				local nTowerDamage = nAllyTower[1]:GetAttackDamage();
				local nTowerTarget = nAllyTower[1]:GetAttackTarget();
				for _,creep in pairs(nTowerCreeps)
				do
					if  nTowerTarget == creep
						and X.CanBeAttacked(creep)
						and creep:GetHealth() < X.GetLastHitHealth(nAllyTower[1],creep)
						and creep:GetHealth() > X.GetLastHitHealth(bot,creep)
					then
						local togetherDamage = 0;
						local togetherCount = 0;
						for _,ally in pairs(nAllies)
						do
							if X.CanAttackTogether(ally)
								and GetUnitToUnitDistance(ally,creep) <= ally:GetAttackRange() +50
							then
								togetherDamage = ally:GetAttackDamage() + togetherDamage;
								togetherCount =  togetherCount +1;
							end
						end
						if X.IsLastHitCreep(creep,togetherDamage)
						   and togetherCount >= 2
						   and GetUnitToUnitDistance(bot,creep) <= bot:GetAttackRange() +50
						then
							return creep,BOT_MODE_DESIRE_ABSOLUTE;
						end
					end
				end
		    end

			local nWillAttackCreeps = X.GetExceptRangeLastHitCreep(true, centerAlly:GetAttackDamage() *1.2, 0, 800, centerAlly);
			if nWillAttackCreeps == nil 
				or not X.IsOthersTarget(nWillAttackCreeps)
			then
				local nDenyCreeps = centerAlly:GetNearbyCreeps(1600,false);
				for _,creep in pairs(nDenyCreeps)
				do
					if X.CanBeAttacked(creep)
					and creep:GetHealth()/creep:GetMaxHealth() < 0.5
					and not X.IsLastHitCreep(creep,denyDamage)
					and not Fu.IsTormentor(creep)
					and not Fu.IsRoshan(creep)
					then
						local togetherDamage = 0;
						local togetherCount = 0;
						for _,ally in pairs(nAllies)
						do
							if X.CanAttackTogether(ally)
								and GetUnitToUnitDistance(ally,creep) <= ally:GetAttackRange() + 150 
							then
								togetherDamage = ally:GetAttackDamage() + togetherDamage;
								togetherCount = togetherCount +1;
							end
						end
						if X.IsLastHitCreep(creep,togetherDamage)
						   and togetherCount >= 2
						   and GetUnitToUnitDistance(bot,creep) <= bot:GetAttackRange() + 150
						then
							return creep,BOT_MODE_DESIRE_HIGH;
						end
					end
				end
			end
		end

	end

	local nNearbyEnemyHeroes = bot:GetNearbyHeroes(1600,true,BOT_MODE_NONE);
	local nEnemyLaneCreep = bot:GetNearbyLaneCreeps(1200, true);
	local nWillAttackCreeps = X.GetExceptRangeLastHitCreep(true, attackDamage *1.2, 0, nAttackRange + 120, bot);
	if  IsModeSuitHit
		and botLV >= 8
		and nNearbyEnemyHeroes[1] == nil
		and ( attackDamage > 118 or bot:GetSecondsPerAttack() < 0.7 )
		and ( nWillAttackCreeps == nil or not X.IsMostAttackDamage(bot) or not X.IsOthersTarget(nWillAttackCreeps))
	then
		local nEnemyTowers = bot:GetNearbyTowers(900,true);
		if botName ~= "npc_dota_hero_templar_assassin"
		then
			local nTwoHitCreeps = bot:GetNearbyLaneCreeps(nAttackRange +150, true);
			for _,creep in pairs(nTwoHitCreeps)
			do
				if X.CanBeAttacked(creep)
				   and not X.IsLastHitCreep(creep,attackDamage *1.2)
				   and not X.IsOthersTarget(creep)
				then
					local nAllyLaneCreep = bot:GetNearbyLaneCreeps(600, false);
					if X.IsLastHitCreep(creep,attackDamage *2)
					then
						return creep,BOT_MODE_DESIRE_ABSOLUTE;
					elseif X.IsLastHitCreep(creep,attackDamage *3 - 5) 
							and #nAllyLaneCreep == 0 and botLV >= 3						
						then
							return creep,BOT_MODE_DESIRE_ABSOLUTE *0.9;
					end
				end
			end
		end

		if  bot:DistanceFromFountain() > 3800 
			and not bePvNMode and bot:GetLevel() <= 6
			and Fu.GetDistanceFromEnemyFountain(bot) > 5000
			and nEnemyTowers[1] == nil
			and bot:GetNetWorth() < 19800
			and denyDamage > 110
		then
			local nTwoHitDenyCreeps = bot:GetNearbyCreeps(nAttackRange +120, false);
			for _,creep in pairs(nTwoHitDenyCreeps)
			do
				if X.CanBeAttacked(creep)
				and creep:GetHealth()/creep:GetMaxHealth() < 0.5
				and X.IsLastHitCreep(creep,denyDamage *2)
				and ( not X.IsLastHitCreep(creep,denyDamage *1.2) or #nEnemyLaneCreep == 0 )
				and not X.IsOthersTarget(creep)
				and not Fu.IsTormentor(creep)
				and not Fu.IsRoshan(creep)
				then
					return creep,BOT_MODE_DESIRE_ABSOLUTE;
				end
			end
		end

		local nEnemysCreeps = bot:GetNearbyCreeps(1600,true)
		local nAttackAlly = Fu.GetSpecialModeAllies(bot, 2500, BOT_MODE_ATTACK);
		local nTeamFightLocation = Fu.GetTeamFightLocation(bot);
		local nDefendLane,nDefendDesire = Fu.GetMostDefendLaneDesire();
		if  X.CanBeAttacked(nEnemysCreeps[1])
		and bot:GetHealth() > 300
		and not X.IsAllysTarget(nEnemysCreeps[1])
		and not Fu.IsRoshan(nEnemysCreeps[1])
		and (nEnemysCreeps[1]:GetTeam() == TEAM_NEUTRAL or attackDamage > 110)
		and ( not nEnemysCreeps[1]:IsAncientCreep() or attackDamage > 150 )
		and ( not Fu.IsKeyWordUnit("warlock", nEnemysCreeps[1]) or nBotHP > 0.58 )		
		and ( nTeamFightLocation == nil or GetUnitToLocationDistance(bot,nTeamFightLocation) >= 3000 )
		and ( nDefendDesire <= 0.8 )
		and botMode ~= BOT_MODE_FARM
		and botMode ~= BOT_MODE_RUNE
		and botMode ~= BOT_MODE_LANING
		and botMode ~= BOT_MODE_ASSEMBLE
		and botMode ~= BOT_MODE_SECRET_SHOP
		and botMode ~= BOT_MODE_SIDE_SHOP
		and botMode ~= BOT_MODE_WATCHER
		and botMode ~= BOT_MODE_WARD
		and GetRoshanDesire() < BOT_MODE_DESIRE_HIGH	
		and not bot:WasRecentlyDamagedByAnyHero(2.0)
		and bot:GetAttackTarget() == nil
		and botLV >= 10
		and #nAttackAlly == 0
		and #nEnemyTowers == 0
		and not Fu.IsTormentor(nEnemysCreeps[1])
		and not Fu.IsRoshan(nEnemysCreeps[1])
		then
			if nEnemysCreeps[1]:GetTeam() == TEAM_NEUTRAL 
			   and Fu.IsInRange(bot, nEnemysCreeps[1], nAttackRange + 100)
			   and ( #nEnemysCreeps <= 2 
			         or attackDamage > 220 
					 or botName == "npc_dota_hero_antimage" )
			then
				Fu.Role['availableCampTable'] = X.UpdateCommonCamp(nEnemysCreeps[1], Fu.Role['availableCampTable']);
			end
			return nEnemysCreeps[1],BOT_MODE_DESIRE_ABSOLUTE;
		end

		if bot:GetHealth() > 160 
		   and Fu.IsWithoutTarget(bot)
		then
			local nNeutrals = bot:GetNearbyNeutralCreeps(nAttackRange + 150);
			if #nNeutrals > 0
			   and botMode ~= BOT_MODE_FARM
			then
				for i = 1,#nNeutrals
				do
					if X.CanBeAttacked(nNeutrals[i])
						and not X.IsAllysTarget(nNeutrals[i])
						and not Fu.IsTormentor(nNeutrals[i])
						and not Fu.IsRoshan(nNeutrals[i])
						and X.IsLastHitCreep(nNeutrals[i],attackDamage * 2)
					then
						return nNeutrals[i],BOT_MODE_DESIRE_ABSOLUTE; 
					end
				end
			end
		end
	end
    return nil,0;
end

local bHumanAlly = nil
function X.HasHumanAlly( bot )
	if bHumanAlly == false then return false end
	if bHumanAlly == nil
	then
		local teamPlayerIDList = GetTeamPlayers( GetTeam() )
		for i = 1, #teamPlayerIDList
		do
			if not IsPlayerBot( teamPlayerIDList[i] )
			then
				bHumanAlly = true
				break
			end
		end	
		if bHumanAlly ~= true then bHumanAlly = false end
	end
	local allyHeroList = bot:GetNearbyHeroes( 900, false, BOT_MODE_NONE )
	for _, npcAlly in pairs( allyHeroList )
	do
		if not npcAlly:IsBot()
		then
			return true
		end
	end
	return false
end

function X.IsCreepTarget(nUnit)
	local bot = GetBot();
	local nCreeps = bot:GetNearbyCreeps(1200,true);
	for _,creep in pairs(nCreeps)
	do
		if  X.IsValid(creep)
		and creep:GetAttackTarget() == nUnit
		and not Fu.IsTormentor(creep)
		and not Fu.IsRoshan(creep)
		then
			return true;
		end
	end
	
	local nCreeps = bot:GetNearbyCreeps(1200,false);
	for _,creep in pairs(nCreeps)
	do
		if X.IsValid(creep)
		and creep:GetAttackTarget() == nUnit
		and not Fu.IsTormentor(creep)
		and not Fu.IsRoshan(creep)
		then
			return true;
		end
	end

	return false;
end

-- ==============================
-- Generic utils (many of yours kept)
-- ==============================
function X.IsValid(u) return u ~= nil and not u:IsNull() and u:IsAlive() and u:CanBeSeen() end

function X.GetAttackDamageToCreep( bot )
	if bot:GetItemSlotType(bot:FindItemSlot("item_quelling_blade")) == ITEM_SLOT_TYPE_MAIN
	then
		if bot:GetAttackRange() > 310 or bot:GetUnitName() == "npc_dota_hero_templar_assassin"
		then
			return bot:GetAttackDamage() + 4;
		else
			return bot:GetAttackDamage() + 8;
		end
	end
	if bot:FindItemSlot("item_bfury") >= 0
	then
		return bot:GetAttackDamage() + 15;
	end
	return bot:GetAttackDamage();
end

function X.CanNotUseAttack(b)
    return not b:IsAlive() or Fu.HasQueuedAction(b) or b:IsInvulnerable() or b:IsCastingAbility()
        or b:IsUsingAbility() or b:IsChanneling() or b:IsStunned() or b:IsDisarmed()
        or b:IsHexed() or b:IsRooted() or X.WillBreakInvisible(b)
end

function X.WillBreakInvisible(b)
    local invis = {
        ["npc_dota_hero_riki"] = true,
        ["npc_dota_hero_phantom_assassin"] = true,
        ["npc_dota_hero_templar_assassin"] = true,
        ["npc_dota_hero_bounty_hunter"] = true,
    }
    if b:IsInvisible() and not invis[b:GetUnitName()] then return true end
    return false
end

function X.CanBeAttacked(unit)
    return unit ~= nil and unit:IsAlive() and unit:CanBeSeen() and not unit:IsNull()
        and not unit:IsAttackImmune() and not unit:IsInvulnerable()
        and not unit:HasModifier("modifier_fountain_glyph")
        and (unit:GetTeam() == team or not unit:HasModifier("modifier_crystal_maiden_frostbite"))
        and (unit:GetTeam() ~= team or (unit:GetUnitName() ~= "npc_dota_wraith_king_skeleton_warrior"
            and unit:GetHealth()/unit:GetMaxHealth() < 0.5))
end

-- Courier scan (unchanged)
local courierFindCD, lastFindTime = 0.1, -90
function X.GetEnemyCourier(b, nRadius)
    if GetGameMode() == 23 then return nil end
    if Fu.GetDistanceFromEnemyFountain(b) < 1400 then return nil end
    if DotaTime() > lastFindTime + courierFindCD then
        lastFindTime = DotaTime()
        for _,u in pairs(GetUnitList(UNIT_LIST_ENEMIES)) do
            if u and u:IsCourier() and u:IsAlive()
            and GetUnitToUnitDistance(b, u) <= nRadius
            and not u:IsInvulnerable() and not u:IsAttackImmune()
            and not u:HasModifier('modifier_fountain_aura') then
                return u
            end
        end
    end
    return nil
end

function X.WeakestUnitExceptRangeCanBeAttacked(bHero, bEnemy, nRange, nRadius, bot)
	local units = {};
	local weakest = nil;
	local weakestHP = 4999;
	local realHP = 0;
	if nRadius > 1600 then nRadius = 1600 end;
	
	if bHero then
		units = bot:GetNearbyHeroes(nRadius, bEnemy, BOT_MODE_NONE);
	else	
		units = bot:GetNearbyLaneCreeps(nRadius, bEnemy);
	end
	
	for _,u in pairs(units) do
		if  X.IsValid(u)
		and GetUnitToUnitDistance(bot,u) > nRange 
		and X.CanBeAttacked(u)
		and not u:HasModifier("modifier_crystal_maiden_frostbite")
		then
			realHP = u:GetHealth() / 1;
			
			if realHP < weakestHP
			then
				weakest = u;
				weakestHP = realHP;
			end			
		end
	end
	return weakest;
end

function X.GetNearbyLastHitCreep(ignorAlly, bEnemy, nDamage, nRadius, bot)

	if nRadius > 1600 then nRadius = 1600 end;
	local nNearbyCreeps = bot:GetNearbyLaneCreeps(nRadius, bEnemy);
	local nDamageType = DAMAGE_TYPE_PHYSICAL;
	local botName = bot:GetUnitName();


	if  bEnemy 
		and botName == "npc_dota_hero_templar_assassin" --V bug
		and bot:HasModifier("modifier_templar_assassin_refraction_damage")
	then
		local cAbility = bot:GetAbilityByName( "templar_assassin_refraction" );
		local bonusDamage = cAbility:GetSpecialValueInt( 'bonus_damage' );
		nDamage = nDamage + bonusDamage;
	end

	if  bEnemy
		and botName == "npc_dota_hero_kunkka"
	then
		local cAbility = bot:GetAbilityByName( "kunkka_tidebringer" );
		if cAbility:IsFullyCastable() 
		then
			local bonusDamage = cAbility:GetSpecialValueInt( 'damage_bonus' );
			nDamage = nDamage + bonusDamage;
		end
	end


	for _,nCreep in pairs(nNearbyCreeps)
	do
		if X.CanBeAttacked(nCreep) and nCreep:GetHealth() < ( nDamage + 256 )
		and ( ignorAlly or not X.IsAllysTarget(nCreep) )
		then
		
			local nAttackProDelayTime = Fu.GetAttackProDelayTime(bot,nCreep) ;
			
			if bEnemy and botName == "npc_dota_hero_antimage"
				and Fu.IsKeyWordUnit("ranged",nCreep)
			then
				local cAbility = bot:GetAbilityByName( "antimage_mana_break" );
				if cAbility:IsTrained()
				then
					local bonusDamage = 0.5 * cAbility:GetSpecialValueInt( 'mana_per_hit' );
					nDamage = nDamage + bonusDamage;
				end
			end
		
			
			local nRealDamage = nDamage * 1
				
			if Fu.WillKillTarget(nCreep,nRealDamage,nDamageType,nAttackProDelayTime)
			then
				return nCreep;
			end
		
		end
	end
	return nil;
end

function X.GetExceptRangeLastHitCreep(bEnemy,nDamage,nRange,nRadius,bot)
	
	local nCreep = X.WeakestUnitExceptRangeCanBeAttacked(false, bEnemy, nRange, nRadius, bot);
	local nDamageType = DAMAGE_TYPE_PHYSICAL;

	if X.IsValid(nCreep)
	then
		if not bEnemy and nCreep:GetHealth()/nCreep:GetMaxHealth() >= 0.5
		then return nil end	
	
		nDamage = nDamage * 1 ;

		local nAttackProDelayTime = Fu.GetAttackProDelayTime(bot,nCreep);
		
		if Fu.WillKillTarget(nCreep,nDamage,nDamageType,nAttackProDelayTime)
		then		
			return nCreep;
		end

	end

	return nil;
end

function X.IsLastHitCreep(nCreep,nDamage)
	
	if X.CanBeAttacked(nCreep)
	then
		
		nDamage = nDamage * 1;
		
		if nCreep:GetActualIncomingDamage(nDamage, DAMAGE_TYPE_PHYSICAL) + Fu.GetCreepAttackProjectileWillRealDamage(nCreep,0.66) > nCreep:GetHealth() +1
		then 
		    return true;
		end
		
	end
	 
	return false;
	
end


function X.GetLastHitHealth(bot,nCreep)
	
	if X.CanBeAttacked(nCreep)
	then
	   
       local nDamage = X.GetAttackDamageToCreep(bot) * 1
		
	   return nCreep:GetActualIncomingDamage(nDamage, DAMAGE_TYPE_PHYSICAL);
	end
	 
	return bot:GetAttackDamage();

end


function X.IsAllysTarget(unit)
	local bot = GetBot();
	local allies = bot:GetNearbyHeroes(1000,false,BOT_MODE_NONE);
	if #allies < 2 then return false end;
	
	for _,ally in pairs(allies) 
	do
		if  ally ~= bot
			and not ally:IsIllusion()
			and ( ally:GetTarget() == unit or ally:GetAttackTarget() == unit )
		then
			return true;
		end
	end
	return false;
end


function X.IsEnemysTarget(unit)
	local bot = GetBot();
	local enemys = bot:GetNearbyHeroes(1600,true,BOT_MODE_NONE);
	for _,enemy in pairs(enemys) 
	do
		if  X.IsValid(enemy) and Fu.GetProperTarget(enemy) == unit 
		then
			return true;
		end
	end
	return false;
end


function X.CanAttackTogether(bot)
   
   local allies = bot:GetNearbyHeroes(1200,false,BOT_MODE_NONE);
   local nNearbyEnemyHeroes = bot:GetNearbyHeroes(600,true,BOT_MODE_NONE);
   
   return bot ~= nil and bot:IsAlive()
		  and not bot:IsIllusion()
		  and Fu.GetProperTarget(bot) == nil
	      and #allies >= 2
		  and (nNearbyEnemyHeroes[1] == nil or nNearbyEnemyHeroes[1]:GetLevel() < 10)
   
end


function X.GetMostDamageUnit(nUnits)
	
	local mostAttackDamage = 0;
	local mostUnit = nil;
	for _,unit in pairs(nUnits)
	do
		if unit ~= nil and unit:IsAlive()
			and Fu.GetProperTarget(unit) == nil
			and unit:GetAttackDamage() > mostAttackDamage
		then
			mostAttackDamage = unit:GetAttackDamage();
			mostUnit = unit;
		end
	end
	
	return mostUnit;

end


function X.GetCanTogetherCount(nAllies)
	
	local nNum = 0;
	for _,ally in pairs(nAllies)
	do
		if X.IsValid(ally) and X.CanAttackTogether(ally)
		then
			nNum = nNum +1;
		end
	end
	
	return nNum;

end

function X.IsOthersTarget(nUnit)
	local bot = GetBot();

	if X.IsValid(nUnit)
	then
		if X.IsAllysTarget(nUnit)
		then
			return true;
		end
		
		if X.IsEnemysTarget(nUnit)
		then
			return true;
		end
		
		if X.IsCreepTarget(nUnit)
		then
			return true
		end
		
		local nTowers = bot:GetNearbyTowers(1600,true);
		for _,tower in pairs(nTowers)
		do
			if Fu.IsValidBuilding(tower)
			   and tower:GetAttackTarget() == nUnit
			then
				return true;
			end
		end
		
		local nTowers = bot:GetNearbyTowers(1600,false);
		for _,tower in pairs(nTowers)
		do
			if Fu.IsValidBuilding(tower)
			   and tower:GetAttackTarget() == nUnit
			then
				return true;
			end
		end
	end
	
	return false;

end

function X.CanBeInVisible(bot)

	local nEnemyTowers = bot:GetNearbyTowers(800,true);
	if #nEnemyTowers > 0 
	   or bot:HasModifier("modifier_item_dustofappearance")
	then 
		return false;
	end

	if bot:IsInvisible()
	then
		return true;
	end

	local glimer = Fu.IsItemAvailable("item_glimmer_cape");
	if glimer ~= nil and glimer:IsFullyCastable() 
	then
		return true;			
	end
	
	local invissword = Fu.IsItemAvailable("item_invis_sword");
	if invissword ~= nil and invissword:IsFullyCastable() 
	then
		return true;			
	end
	
	local silveredge = Fu.IsItemAvailable("item_silver_edge");
	if silveredge ~= nil and silveredge:IsFullyCastable() 
	then
		return true;			
	end

	return false;
end

local lastUpdateTime = 0
function X.UpdateCommonCamp(creep, AvailableCamp)
	if lastUpdateTime < DotaTime() - 3.0
	then
		lastUpdateTime = DotaTime();
		for i = 1, #AvailableCamp
		do
			if GetUnitToLocationDistance(creep,AvailableCamp[i].cattr.location) < 500 then
				table.remove(AvailableCamp, i);
				return AvailableCamp;
			end
		end
	end
	return AvailableCamp;
end

-- ==============================
-- Help when core targeted (unchanged)
-- ==============================
function X.ConsiderHelpWhenCoreIsTargeted()
    -- Don't help cores if we're low HP ourselves
    if Fu.GetHP(bot) < 0.4 then return nil, false end
    if bot:WasRecentlyDamagedByAnyHero(2.0) and Fu.GetHP(bot) < 0.55 then return nil, false end

    local tp = Customize.TeamPlay or {}
    local nJoin = tp.TeamFight_Join or 1
    if nJoin <= 0 then return nil, false end
    -- v2 (calmer): was 3500 for everyone; same radius as help-ally now
    local nRadius = (Fu.IsCore(bot) and 2000 or 2500) + 800 * math.max(0, nJoin - 1)
    local nModeDesire = bot:GetActiveModeDesire()
    -- v2 Defend_Priority: a core fighting at our own building is helped from further away
    local nDefPrio = Fu.IsInLaningPhase() and 0 or Fu.GetDefendPriority()
    local nClosestCore = Fu.GetClosestCore(bot, nRadius + 800 * nDefPrio)
    local bAtHome = nClosestCore ~= nil and nDefPrio > 0 and Fu.IsLocNearOurBuilding(nClosestCore:GetLocation(), 1000)
    if nClosestCore ~= nil and not bAtHome and GetUnitToUnitDistance(bot, nClosestCore) > nRadius then
        nClosestCore = nil
    end
    local nHome = bAtHome and 1 or 0 -- the building fights with us

    if  nClosestCore ~= nil
    and Fu.GetHP(nClosestCore) > 0.2
    and (not Fu.IsCore(bot) or bot.isBear or (Fu.IsCore(bot) and (not Fu.IsInLaningPhase() or Fu.IsInRange(bot, nClosestCore, 1600))))
    and not IsBusyFighting()
    and not (Fu.IsRetreating(bot) and nModeDesire > 0.8) then
        local nInRangeAlly = Fu.GetAlliesNearLoc(nClosestCore:GetLocation(), 1200)
        local nInRangeEnemy = Fu.GetEnemiesNearLoc(nClosestCore:GetLocation(), 1600)

        -- Risk check: don't walk into outnumbered fights
        if #nInRangeEnemy > #nInRangeAlly + 1 + nHome then return nil, false end
        -- v2: a poke on a healthy core is not a fight (except at our own building: that's a siege); and if
        -- the core already has plenty of company, bots that are far away keep doing what they're doing
        if not bAtHome and Fu.GetHP(nClosestCore) >= 0.7 and #nInRangeEnemy < 2 then return nil, false end
        if GetUnitToUnitDistance(bot, nClosestCore) > 1600 and #nInRangeAlly >= #nInRangeEnemy + 2 + nHome then return nil, false end

        for _, enemyHero in pairs(nInRangeEnemy) do
            if  Fu.IsValidHero(enemyHero)
            and GetUnitToUnitDistance(enemyHero, nClosestCore) <= 1600
            and (#nInRangeAlly + 1 + nHome >= #nInRangeEnemy) then
                if (enemyHero:GetAttackTarget() == nClosestCore or Fu.IsChasingTarget(enemyHero, nClosestCore))
                or nClosestCore:WasRecentlyDamagedByHero(enemyHero, 2.5) then
                    return enemyHero, true, bAtHome
                end
            end
        end
    end

    return nil, false
end

function X.IsModeSuitToHitCreep(b)
    local botMode = b:GetActiveMode()
    local nEnemyHeroes = Fu.GetEnemyList(b, 750)
    if #nEnemyHeroes >= 3 or (nEnemyHeroes[1] ~= nil and nEnemyHeroes[1]:GetLevel() >= 8) then
        return false
    end
    if b:HasModifier("modifier_axe_battle_hunger") then
        if #b:GetNearbyLaneCreeps(b:GetAttackRange() + 180, true) > 0 then return true end
    end
    if b:GetLevel() <= 3 and botMode ~= BOT_MODE_EVASIVE_MANEUVERS
    and (botMode ~= BOT_MODE_RETREAT or (botMode == BOT_MODE_RETREAT and b:GetActiveModeDesire() < 0.78)) then
        return true
    end
    return botMode ~= BOT_MODE_ATTACK
        and botMode ~= BOT_MODE_EVASIVE_MANEUVERS
        and (botMode ~= BOT_MODE_RETREAT or (botMode == BOT_MODE_RETREAT and b:GetActiveModeDesire() < 0.68))
end

function X.IsMostAttackDamage(b)
    for _,ally in pairs(Fu.GetNearbyHeroes(b, 800, false, BOT_MODE_NONE)) do
        if ally ~= b and not X.CanNotUseAttack(ally) and ally:GetAttackDamage() > b:GetAttackDamage() then
            return false
        end
    end
    return true
end

-- ==============================
-- Retreat logic hardening
-- ==============================
function X.ShouldNotRetreat(b)
    do
        local a = Fu.GetAlliesNearLoc(b:GetLocation(), 1000)
        local e = Fu.GetEnemiesNearLoc(b:GetLocation(), 1000)
        local losing = (#a < #e) or not Fu.WeAreStronger(b, 1000)
        if (b:WasRecentlyDamagedByAnyHero(1.2) or b:WasRecentlyDamagedByTower(1.2)) and losing then
            return false
        end
    end

    if b:HasModifier("modifier_item_satanic_unholy")
       or b:HasModifier("modifier_abaddon_borrowed_time")
       or (b:GetCurrentMovementSpeed() < 240 and not b:HasModifier("modifier_arc_warden_spark_wraith_purge")) then
        return true
    end

    local nAttackAlly = Fu.GetNearbyHeroes(b, 1000, false, BOT_MODE_ATTACK)
    if (b:HasModifier("modifier_item_mask_of_madness_berserk") or Fu.CanIgnoreLowHp(b))
    and (#nAttackAlly >= 1 or Fu.GetHP(b) > 0.6)
    and (b:WasRecentlyDamagedByAnyHero(1) or b:WasRecentlyDamagedByTower(1)) then
        return true
    end

    local nAllies = Fu.GetAllyList(b, 800)
    if #nAllies <= 1 then return false end

    if (botName == "npc_dota_hero_medusa" or b:FindItemSlot("item_abyssal_blade") >= 0)
       or b:HasModifier('modifier_muerta_pierce_the_veil_buff')
    and (b:WasRecentlyDamagedByAnyHero(1) or Fu.GetHP(b) > 0.2 or b:WasRecentlyDamagedByTower(1))
    and #nAllies >= 3 and #nAttackAlly >= 1 then
        return true
    end

    if botName == "npc_dota_hero_skeleton_king" and b:GetLevel() >= 6 and #nAttackAlly >= 1 then
        local abilityR = b:GetAbilityByName("skeleton_king_reincarnation")
        if abilityR and abilityR:GetCooldownTimeRemaining() <= 1.0 and b:GetMana() >= 160 then
            return true
        end
    end

    for _,ally in pairs(nAllies) do
        if Fu.IsValid(ally) then
            if Fu.GetHP(b) >= 0.3 and (
                (Fu.GetHP(ally) > 0.88 and ally:GetLevel() >= 12 and ally:GetActiveMode() ~= BOT_MODE_RETREAT)
                or ally:HasModifier("modifier_black_king_bar_immune") or ally:IsMagicImmune()
                or (ally:HasModifier("modifier_item_mask_of_madness_berserk") and ally:GetAttackTarget() ~= nil)
                or ally:HasModifier("modifier_abaddon_borrowed_time")
                or ally:HasModifier("modifier_item_satanic_unholy")
                or Fu.CanIgnoreLowHp(ally)
            ) then
                return true
            end
        end
    end

    return false
end

-- ==============================
-- Tower creep targeting (guarded)
-- ==============================
local fLastReturnTime = 0
function X.ShouldAttackTowerCreep(b)
    if X.CanNotUseAttack(b) then return 0 end

    if b:GetLevel() > 2
    and b:GetAnimActivity() == 1502
    and b:GetTarget() == nil and b:GetAttackTarget() == nil
    and X.IsModeSuitToHitCreep(b)
    and Fu.GetHP(b) > 0.38
    and not b:WasRecentlyDamagedByAnyHero(2.0) then
        local nRange = math.min(b:GetAttackRange() + 150, 1250)
        local allyCreeps = b:GetNearbyLaneCreeps(800, false)
        local enemyCreeps = b:GetNearbyLaneCreeps(800, true)
        local attackTime = b:GetSecondsPerAttack() * 0.75
        local attackTarget = nil
        local nEnemyTowers = b:GetNearbyTowers(nRange, true)
        local bMS = b:GetCurrentMovementSpeed()

        if X.CanBeAttacked(nEnemyTowers[1])
        and (nEnemyTowers[1]:GetAttackTarget() ~= b or Fu.GetHP(b) > 0.8)
        and #allyCreeps > 0
        and fLastReturnTime < DotaTime() - 1.0 then
            attackTarget = nEnemyTowers[1]
            local nDist = GetUnitToUnitDistance(b, attackTarget) - b:GetAttackRange()
            if nDist > 0 then attackTime = attackTime + nDist / bMS end
            fLastReturnTime = DotaTime()
            return attackTime, attackTarget
        end

        local nEnemyBarracks = b:GetNearbyBarracks(nRange, true)
        if X.CanBeAttacked(nEnemyBarracks[1]) and #allyCreeps > 0 then
            attackTarget = nEnemyBarracks[1]
            local nDist = GetUnitToUnitDistance(b, attackTarget) - b:GetAttackRange()
            if nDist > 0 then attackTime = attackTime + nDist / bMS end
            return attackTime, attackTarget
        end

        local nEnemyAncient = GetAncient(GetOpposingTeam())
        if Fu.IsInRange(b, nEnemyAncient, nRange + 80)
        and X.CanBeAttacked(nEnemyAncient) and #enemyCreeps == 0 then
            attackTarget = nEnemyAncient
            local nDist = GetUnitToUnitDistance(b, attackTarget) - b:GetAttackRange()
            if nDist > 0 then attackTime = attackTime + nDist / bMS end
            return attackTime, attackTarget
        end
    end

    local nTowers = b:GetNearbyTowers(1600, false)
    if nTowers[1] == nil or not X.IsMostAttackDamage(b) or b:GetLevel() > 12 then
        return 0, nil
    end

    if nTowers[1] ~= nil and nTowers[1]:GetAttackTarget() ~= nil then
        local towerTarget = nTowers[1]:GetAttackTarget()
        local hAllyCreepList = b:GetNearbyLaneCreeps(500, false)
        if not towerTarget:IsHero() and X.CanBeAttacked(towerTarget)
        and #hAllyCreepList == 0 and not X.IsCreepTarget(towerTarget)
        and GetUnitToUnitDistance(b, towerTarget) < b:GetAttackRange() + 100 then
            local towerRealDamage = X.GetLastHitHealth(nTowers[1], towerTarget)
            local botRealDamage   = X.GetLastHitHealth(b, towerTarget)
            local attackTime      = b:GetSecondsPerAttack() - 0.3
            local towerTargetHealth = towerTarget:GetHealth()
            if towerRealDamage > botRealDamage
            and towerTargetHealth > towerRealDamage
            and towerTargetHealth % towerRealDamage > botRealDamage then
                return attackTime, towerTarget
            end
        end
    end

    return 0, nil
end

-- ==============================
-- Items & pick/drops (unchanged logic; minor cleanup)
-- ==============================
function ItemOpsDesire()
    if DotaTime() >= ConsiderDroppedTime + 2.0 then
        for _, droppedItem in pairs(GetDroppedItemList()) do
            if droppedItem ~= nil then
                local itemName = droppedItem.item:GetName()
                if not Fu.Utils.SetContains(itemName) and not Fu.Utils.HasValue(Item['tEarlyConsumableItem'], itemName) then
                    if itemName == 'item_aegis' and Fu.GetPosition(bot) <= 3 and not Fu.HasItem(bot, 'item_aegis') then
                        if Fu.Item.GetEmptyNonBackpackInventoryAmount(bot) == 0 then
                            local lessValItem = Fu.Item.GetMainInvLessValItemSlot(bot)
                            local emptySlot = Fu.Item.GetEmptyBackpackSlot(bot)
                            if lessValItem ~= -1 and emptySlot ~= -1 then
                                bot:ActionImmediate_SwapItems(emptySlot, lessValItem)
                            end
                        end
                        PickedItem = droppedItem
                    end
                    if itemName == 'item_cheese' and Fu.GetPosition(bot) <= 3 and not Fu.HasItem(bot, 'item_aegis') then
                        PickedItem = droppedItem
                    end
                    if itemName == 'item_refresher_shard' then
                        local mostCDHero = Fu.GetMostUltimateCDUnit()
                        if mostCDHero ~= nil and mostCDHero:IsBot() and bot == mostCDHero then
                            PickedItem = droppedItem
                        end
                    end
                    local nDropOwner = droppedItem.owner
                    if nDropOwner ~= nil and nDropOwner == bot and not string.find(itemName, 'token') then
                        PickedItem = droppedItem
                    end
                    -- 7.42: Tormentor drops a Greater Horn of Battle (free, cost 0) - grab it if we are the closest bot
                    if (itemName == 'item_horn_of_battle_greater' or itemName == 'item_roshans_banner')
                    and Fu.Item.GetEmptyInventoryAmount(bot) > 0 then
                        local dist = GetUnitToLocationDistance(bot, droppedItem.location)
                        local closest = true
                        for i = 1, 5 do
                            local ally = GetTeamMember(i)
                            if ally ~= nil and ally ~= bot and ally:IsAlive() and ally:IsBot()
                            and GetUnitToLocationDistance(ally, droppedItem.location) < dist then
                                closest = false
                            end
                        end
                        if closest and dist < 1600 then
                            ObjectiveLootItem = droppedItem
                            return RemapValClamped(dist, 1600, 0, BOT_ACTION_DESIRE_MODERATE, BOT_ACTION_DESIRE_VERYHIGH)
                        end
                    end
                    if PickedItem ~= nil and GetItemCost(itemName) > minPickItemCost then
                        return RemapValClamped(Fu.Utils.GetLocationToLocationDistance(droppedItem.location, bot:GetLocation()),
                            5000, 0, BOT_ACTION_DESIRE_NONE, BOT_ACTION_DESIRE_VERYHIGH)
                    end
                end
            end
        end
        ConsiderDroppedTime = DotaTime()
    end

    TrySellOrDropItem()
    SwapSmokeSupport()
    TrySwapInvItemForCheese()
    TrySwapInvItemForRefresherShard()
    TrySwapInvItemForClarity()
    TrySwapInvItemForFlask()
    TrySwapInvItemForSmoke()
    TrySwapInvItemForMoonshard()
end

function ItemOpsThink()
    if PickedItem ~= nil then
        if Fu.Item.GetEmptyInventoryAmount(bot) > 0 and not PickedItem.item:IsNull() then
            local itemName = PickedItem.item:GetName()
            if tryPickCount >= 3 and not Utils.SetContains(itemName) then
                tryPickCount = 0
                Utils.AddToSet(ignorePickupList, PickedItem.item)
            end
            if not Utils.SetContains(itemName) and not Utils.HasValue(Item['tEarlyConsumableItem'], itemName) then
                if itemName == 'item_aegis' or itemName == 'item_cheese' then
                    if Fu.GetPosition(bot) <= 3 and not Fu.HasItem(bot, 'item_aegis') then
                        GoPickUpItem(PickedItem)
                    end
                else
                    GoPickUpItem(PickedItem)
                end
            end
        end
    end
end

function GoPickUpItem(goPickItem)
    local distance = GetUnitToLocationDistance(bot, goPickItem.location)
    if distance > 200 and distance < 2000 then
        bot:Action_MoveToLocation(goPickItem.location)
    elseif distance <= 100 then
        tryPickCount = tryPickCount + 1
        bot:Action_PickUpItem(goPickItem.item)
        return
    end
end

-- Swap smoke after killing Roshan
function SwapSmokeSupport()
	if Fu.IsDoingRoshan(bot)
	then
		local botTarget = bot:GetAttackTarget()

		if Fu.IsRoshan(botTarget)
		and Fu.IsAttacking(bot)
		then
			local smokeSlot = bot:FindItemSlot('item_smoke_of_deceit')

			if bot:GetItemSlotType(smokeSlot) == ITEM_SLOT_TYPE_BACKPACK
			then
				local leastCostItem = Fu.FindLeastExpensiveItemSlot()
	
				if leastCostItem ~= -1
				then
					bot:ActionImmediate_SwapItems(smokeSlot, leastCostItem)
				end
			end
		end
	end
end
-- Swap Items for healing
function TrySwapInvItemForClarity()
	if 	DotaTime() >= SwappedClarityTime + 6.3
	and bot:GetActiveMode() ~= BOT_MODE_WARD
	then
		local cSlot = bot:FindItemSlot('item_clarity')
		if cSlot and bot:GetItemSlotType(cSlot) == ITEM_SLOT_TYPE_BACKPACK
		then
			local lessValItem = Fu.Item.GetMainInvLessValItemSlot(bot)

			if lessValItem ~= -1
			then
				bot:ActionImmediate_SwapItems(cSlot, lessValItem)
			end
		end

		SwappedClarityTime = DotaTime()
	end
end
function TrySwapInvItemForFlask()
	if 	DotaTime() >= SwappedFlaskTime + 6.2
	and bot:GetActiveMode() ~= BOT_MODE_WARD
	then
		local cSlot = bot:FindItemSlot('item_flask')
		if cSlot and bot:GetItemSlotType(cSlot) == ITEM_SLOT_TYPE_BACKPACK
		then
			local lessValItem = Fu.Item.GetMainInvLessValItemSlot(bot)

			if lessValItem ~= -1
			then
				bot:ActionImmediate_SwapItems(cSlot, lessValItem)
			end
		end

		SwappedFlaskTime = DotaTime()
	end
end

function TrySwapInvItemForSmoke()
	if 	DotaTime() >= SwappedSmokeTime + 15
	then
		local cSlot = bot:FindItemSlot('item_smoke_of_deceit')
		if cSlot and bot:GetItemSlotType(cSlot) == ITEM_SLOT_TYPE_BACKPACK
		then
			local lessValItem = Fu.Item.GetMainInvLessValItemSlot(bot)

			if lessValItem ~= -1
			then
				bot:ActionImmediate_SwapItems(cSlot, lessValItem)
			end
		end

		SwappedSmokeTime = DotaTime()
	end
end

-- Swap Items for moonshard
function TrySwapInvItemForMoonshard()
	if DotaTime() >= SwappedMoonshardTime + 10.0
	and bot:GetActiveMode() ~= BOT_MODE_WARD
	then
		local cSlot = bot:FindItemSlot('item_moon_shard')
		if cSlot and bot:GetItemSlotType(cSlot) == ITEM_SLOT_TYPE_BACKPACK
		then
			local lessValItem = Fu.Item.GetMainInvLessValItemSlot(bot)

			if lessValItem ~= -1
			then
				bot:ActionImmediate_SwapItems(cSlot, lessValItem)
			end
		end
		SwappedMoonshardTime = DotaTime()
	end
end

-- Swap Items for Cheese
function TrySwapInvItemForCheese()
	if 	DotaTime() >= SwappedCheeseTime + 2.3
	and bot:GetActiveMode() ~= BOT_MODE_WARD
	then
		local cSlot = bot:FindItemSlot('item_cheese')

		if bot:GetItemSlotType(cSlot) == ITEM_SLOT_TYPE_BACKPACK
		then
			local lessValItem = Fu.Item.GetMainInvLessValItemSlot(bot)

			if lessValItem ~= -1
			then
				bot:ActionImmediate_SwapItems(cSlot, lessValItem)
			end
		end

		SwappedCheeseTime = DotaTime()
	end
end

-- Swap Items for Refresher Shard
function TrySwapInvItemForRefresherShard()
	if 	DotaTime() >= SwappedRefresherShardTime + 2.2
	and bot:GetActiveMode() ~= BOT_MODE_WARD
	then
		local rSlot = bot:FindItemSlot('item_refresher_shard')

		if bot:GetItemSlotType(rSlot) == ITEM_SLOT_TYPE_BACKPACK
		then
			local lessValItem = Fu.Item.GetMainInvLessValItemSlot(bot)

			if lessValItem ~= -1
			then
				bot:ActionImmediate_SwapItems(rSlot, lessValItem)
			end
		end

		SwappedRefresherShardTime = DotaTime()
	end
end

function TrySellOrDropItem()
	if DotaTime() > 0 and DotaTime() - lastCheckBotToDropTime > 3
	then
		lastCheckBotToDropTime = DotaTime()

		-- 再尝试丢/卖掉
		if bot:GetLevel() >= 6 and bot:GetNetWorth() >= 14000 and Utils.CountBackpackEmptySpace(bot) <= 1 then
			for i = 1, #Item['tEarlyConsumableItem']
			do
				local itemName = Item['tEarlyConsumableItem'][i]
				local itemSlot = bot:FindItemSlot( itemName )
				if itemSlot >= 6 and itemSlot <= 8
				then
					local distance = bot:DistanceFromFountain()
					if distance <= 300 then
						bot:ActionImmediate_SellItem( bot:GetItemInSlot( itemSlot ))
					elseif distance >= 3000 then
						bot:Action_DropItem( bot:GetItemInSlot( itemSlot ), bot:GetLocation() )
					end
				end
			end
		end
	end
end

function Fu.FindLeastExpensiveItemSlot()
	local minCost = 100000
	local idx = -1

	for i = 0, 5
	do
		if bot:GetItemInSlot(i) ~= nil
		and bot:GetItemInSlot(i):GetName() ~= 'item_aegis'
		and bot:GetItemInSlot(i):GetName() ~= 'item_rapier'
		then
			local item = bot:GetItemInSlot(i):GetName()

			if GetItemCost(item) < minCost
			and not (item == 'item_ward_observer' or item == 'item_ward_sentry')
			then
				minCost = GetItemCost(item)
				idx = i
			end
		end
	end

	return idx
end

if SafeCall then
  local _origGetDesire = GetDesire
  local _origThink = Think
  if _origGetDesire then GetDesire = SafeCall(_origGetDesire, 0, 'TEAM_ROAM_GetDesire') end
  if _origThink then Think = SafeCall(_origThink, nil, 'TEAM_ROAM_Think') end
end

X.GetDesire = GetDesire
X.Think = Think

return X
