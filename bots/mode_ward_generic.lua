if GetBot():IsInvulnerable() or not GetBot():IsHero() or not string.find(GetBot():GetUnitName(), "hero") or  GetBot():IsIllusion() then
	return
end

local X = {}

local bot = GetBot()
local Fu = require(GetScriptDirectory()..'/funclib/func_utils')
local W = require(GetScriptDirectory() ..'/funclib/systems/ward')
local Customize = require(GetScriptDirectory()..'/funclib/systems/custom_loader')
Customize.ThinkLess = Customize.Enable and Customize.ThinkLess or 1

local nObserverWardCastRange = 500
local nSentryWardCastRange = 500

local ObserverWard = nil
local SentryWard = nil

local hTargetSpot = nil
local sTargetType = nil -- v2: 'obs' or 'sentry' - which ward the chosen spot is for
local fLastWardPlantTime = -math.huge

-- v2: unreachable ward spot detection (7.42 terrain changes moved trees/cliffs around mid and the
-- twin gates; a spot that cannot be reached would otherwise keep the support walking into a wall).
local tBlockedSpots = {}
local tProgress = { key = nil, start = 0, bestDist = math.huge, lastImprove = 0 }
local function SpotKey(v) return tostring(math.floor(v.x / 50))..':'..tostring(math.floor(v.y / 50)) end
local function IsSpotBlocked(spot)
	if spot == nil then return true end
	local t = tBlockedSpots[SpotKey(spot.location)]
	return t ~= nil and DotaTime() < t
end
local function FilterBlocked(spots)
	local out = {}
	for _, spot in pairs(spots or {}) do
		-- (no IsLocationPassable check: many ward spots are on cliffs/next to trees and are planted from
		--  up to 500 range; unreachable ones are caught by TrackProgress instead)
		if not IsSpotBlocked(spot) then
			table.insert(out, spot)
		end
	end
	return out
end
-- returns false (and blacklists the spot for 3 min) when we stopped getting closer to it
local function TrackProgress(spot)
	local key = SpotKey(spot.location)
	local dist = GetUnitToLocationDistance(bot, spot.location)
	local now = DotaTime()
	-- new spot, or the mode was inactive for a while (progress tracking must restart then)
	if tProgress.key ~= key or now - (tProgress.lastCall or -100) > 1.5 then
		tProgress.key = key; tProgress.start = now; tProgress.bestDist = dist; tProgress.lastImprove = now
		tProgress.lastCall = now
		return true
	end
	tProgress.lastCall = now
	if dist < tProgress.bestDist - 150 then
		tProgress.bestDist = dist; tProgress.lastImprove = now
	end
	if now - tProgress.lastImprove > 6 then
		tBlockedSpots[key] = now + 180
		tProgress.key = nil
		return false
	end
	return true
end

function GetDesire()
	if ShouldSkipBotThink(GetBot()) then return 0 end
	if Fu.GetPosition(bot) <= 3 then return BOT_MODE_DESIRE_NONE end
	-- local cacheKey = 'GetWardDesire'..tostring(bot:GetPlayerID())
	-- local cachedVar = Fu.Utils.GetCachedVars(cacheKey, 0.6 * (1 + Customize.ThinkLess))
	-- if DotaTime() > 30 and cachedVar ~= nil then return cachedVar end
	local res = GetDesireHelper()
	-- Fu.Utils.SetCachedVars(cacheKey, res)
	-- v2: this used to be RemapValClamped(HP * res, 0, 1, 0, res) = HP * res * res, i.e. at most 0.36,
	-- which lost against laning / farm / team roam nearly always -> supports almost never warded.
	if res <= 0 then return BOT_MODE_DESIRE_NONE end
	return res * RemapValClamped(Fu.GetHP(bot), 0.3, 0.8, 0.3, 1.0)
end
function GetDesireHelper()
    if not X.IsSuitableToWard() then
        return BOT_MODE_DESIRE_NONE
    end

	-- Don't leave team when pushing or defending together
	if Fu.Utils.IsTeamPushingSecondTierOrHighGround(bot) then
		return BOT_MODE_DESIRE_NONE
	end
	local enemiesAtAncient = Fu.Utils.CountEnemyHeroesNear(GetAncient(GetTeam()):GetLocation(), 3200)
    if enemiesAtAncient >= 1 then
        return BOT_MODE_DESIRE_NONE
    end
    local _wardEnemiesOnHG = Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 2
	-- v2: never keep a handle to a ward stack that was already used up / moved
	ObserverWard = nil
	SentryWard = nil
	hTargetSpot = nil
	sTargetType = nil

    for i = 0, 5 do
        local hItem = bot:GetItemInSlot(i)
        if hItem then
            local sItemName = hItem:GetName()
            if sItemName == 'item_ward_observer' or sItemName == 'item_ward_dispenser' then
                ObserverWard = hItem
				break
            end
        end
    end

    -- Observer
    if Fu.CanCastAbility(ObserverWard) then
        local hAvailabeObserverWardSpots = FilterBlocked(W.GetAvailabeObserverWardSpots(bot))
        hTargetSpot = W.GetClosestObserverWardSpot(bot, hAvailabeObserverWardSpots)
		if hTargetSpot and (not X.IsEnemyCloserToWardLocation(hTargetSpot.location) or Fu.IsRealInvisible(bot)) then
			-- Enemies on our HG: only allow warding if spot is defensive (near base HG) or already close to bot.
			local _skipForHG = _wardEnemiesOnHG and not X.IsWardSpotDefensiveOrNearby(hTargetSpot.location)
			if _skipForHG then
				-- fall through, don't ward for this spot
			elseif DotaTime() > 0 and GetUnitToLocationDistance(bot, hTargetSpot.location) > 4000 then
				-- Too far from ward spot, don't walk across the map
			elseif DotaTime() < 0 and DotaTime() > (Fu.IsModeTurbo() and -45 or -60) then
				sTargetType = 'obs'
				return BOT_MODE_DESIRE_ABSOLUTE
			elseif DotaTime() > fLastWardPlantTime + 1.0 then
				sTargetType = 'obs'
				return BOT_MODE_DESIRE_VERYHIGH
			end
		end
    end

	for i = 0, 5 do
        local hItem = bot:GetItemInSlot(i)
        if hItem then
            local sItemName = hItem:GetName()
            if sItemName == 'item_ward_sentry' or sItemName == 'item_ward_dispenser' then
                SentryWard = hItem
				break
            end
        end
    end

    -- Sentry
    if Fu.CanCastAbility(SentryWard) then
        local hPossibleSentryWardSpots = FilterBlocked(W.GetPossibleSentryWardSpots(bot))
        -- v2: nothing to protect? go deward the enemy's favourite spots on our side
        if #hPossibleSentryWardSpots == 0 and W.GetProactiveSentrySpots then
            hPossibleSentryWardSpots = FilterBlocked(W.GetProactiveSentrySpots(bot))
        end
        hTargetSpot = W.GetClosestSentryWardSpot(bot, hPossibleSentryWardSpots)
		if hTargetSpot and (not X.IsEnemyCloserToWardLocation(hTargetSpot.location) or Fu.IsRealInvisible(bot)) then
			local _skipForHG = _wardEnemiesOnHG and not X.IsWardSpotDefensiveOrNearby(hTargetSpot.location)
			if _skipForHG then
				-- fall through
			elseif DotaTime() > 0 and GetUnitToLocationDistance(bot, hTargetSpot.location) > 4000 then
				-- Too far from ward spot, don't walk across the map
			elseif DotaTime() > fLastWardPlantTime + 1.0 then
				sTargetType = 'sentry'
				return BOT_MODE_DESIRE_VERYHIGH
			end
		end
    end

	hTargetSpot = nil
	return BOT_MODE_DESIRE_NONE
end

function Think()
	if Fu.CanNotUseAction(bot) then return end
	-- if Fu.Utils.IsBotThinkingMeaningfulAction(bot, Customize.ThinkLess, "ward") then return end
	if hTargetSpot then
		if sTargetType == 'obs' and ObserverWard and Fu.CanCastAbility(ObserverWard) then
			if GetUnitToLocationDistance(bot, hTargetSpot.location) <= nObserverWardCastRange then
				if ObserverWard:GetName() == 'item_ward_observer' then
					bot:Action_UseAbilityOnLocation(ObserverWard, hTargetSpot.location)
				else
					if ObserverWard:GetToggleState() == false then
						bot:Action_UseAbilityOnEntity(ObserverWard, bot)
						return
					else
						bot:Action_UseAbilityOnLocation(ObserverWard, hTargetSpot.location)
					end
				end

				hTargetSpot.plant_time_obs = DotaTime()
				return
			else
				if not TrackProgress(hTargetSpot) then hTargetSpot = nil; return end
				bot:Action_MoveToLocation(hTargetSpot.location)
				return
			end
		end

		if sTargetType == 'sentry' and SentryWard and Fu.CanCastAbility(SentryWard) then
			if GetUnitToLocationDistance(bot, hTargetSpot.location) <= nSentryWardCastRange then
				local fLength = 0
				if W.IsOtherWardClose(hTargetSpot.location, 'npc_dota_observer_wards', 300, true, false) then
					fLength = 30
				end

				if SentryWard:GetName() == 'item_ward_sentry' then
					bot:Action_UseAbilityOnLocation(SentryWard, hTargetSpot.location + RandomVector(fLength))
				else
					if SentryWard:GetToggleState() == true then
						bot:Action_UseAbilityOnEntity(SentryWard, bot)
						return
					else
						bot:Action_UseAbilityOnLocation(SentryWard, hTargetSpot.location + RandomVector(fLength))
					end
				end

				hTargetSpot.plant_time_sentry = DotaTime()
				return
			else
				if not TrackProgress(hTargetSpot) then hTargetSpot = nil; return end
				bot:Action_MoveToLocation(hTargetSpot.location)
				return
			end
		end
	end
end

function X.IsSuitableToWard()
	local nEnemyHeroes = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE)

	local botActiveMode = bot:GetActiveMode()
    local botActiveModeDesire = bot:GetActiveModeDesire()

	if (Fu.IsRetreating(bot) and botActiveModeDesire > 0.75)
	or (botActiveMode == BOT_MODE_RUNE and DotaTime() > 0)
	or (botActiveMode == BOT_MODE_DEFEND_ALLY)
	or (nEnemyHeroes ~= nil and #nEnemyHeroes >= 1 and X.IsIBecameTheTarget(nEnemyHeroes))
    or Fu.IsDefending(bot)
	or Fu.IsGoingOnSomeone(bot)
	or bot:WasRecentlyDamagedByAnyHero(5.0)
	then
		return false
	end

	return true
end

function X.IsIBecameTheTarget(unitList)
	for _, unit in pairs(unitList) do
		if Fu.IsValid(unit)
        and not Fu.IsSuspiciousIllusion(unit)
		and unit:GetAttackTarget() == bot
		then
			return true
		end
	end

	return false
end

-- Allow warding during HG pressure if the spot is near our base HG or close to bot
function X.IsWardSpotDefensiveOrNearby(vLocation)
	-- Near bot: quick drop, no walking required
	if GetUnitToLocationDistance(bot, vLocation) <= 1500 then
		return true
	end
	-- Near our ancient / base area: defensive ward that helps the teamfight
	local ancient = GetAncient(GetTeam())
	if ancient and ancient:IsAlive() then
		local dist = Fu.GetDistance(ancient:GetLocation(), vLocation)
		if dist <= 3500 then
			return true
		end
	end
	return false
end

function X.IsEnemyCloserToWardLocation(vLocation)
	for _, id in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(id) then
			local info = GetHeroLastSeenInfo(id)
			if info ~= nil then
				local dInfo = info[1]
				if  dInfo ~= nil
				and dInfo.time_since_seen < 3.0
				and Fu.GetDistance(dInfo.location, vLocation) < GetUnitToLocationDistance(bot, vLocation)
				then
					local nAllyHeroes = Fu.GetAlliesNearLoc(vLocation, 1200)
					local nEnemyHeroes = Fu.GetEnemiesNearLoc(vLocation, 1200)
					if #nEnemyHeroes > #nAllyHeroes then
						return true
					end
				end
			end
		end
	end

	return false
end
-- SafeCall wrapping for error protection
if SafeCall then
  local _origGetDesire = GetDesire
  local _origThink = Think
  if _origGetDesire then GetDesire = SafeCall(_origGetDesire, 0, 'WARD_GetDesire') end
  if _origThink then Think = SafeCall(_origThink, nil, 'WARD_Think') end
end
