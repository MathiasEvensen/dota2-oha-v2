-- Hero role, position, and team member queries
local function Init(Fu)

function Fu.IsCore(bot)
	return Fu.GetPosition(bot) <= 3
end

local PosXHuman = {}
function Fu.IsPosxHuman(x)
	if PosXHuman[x] then return true end
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES))
	do
		if Fu.IsValidHero(ally) and Fu.GetPosition(ally) == x and not ally:IsBot()
		then
			PosXHuman[x] = DotaTime() > 0 -- `!pos` can still change it before the horn
			return true
		end
	end
	return false
end

-- returns 1, 2, 3, 4, or 5 as the position of the hero in the team
function Fu.GetPosition(bot)
	if bot.isBear then
		return Fu.GetPosition(Fu.Utils.GetLoneDruid(bot).hero)
	end
	local role = Fu.Role.GetPosition(bot)
	if role == nil then
		role = 2
	end
	return role
end

-- Stable lane derivation that matches mode_laning_generic.
-- LAN: trust engine GetAssignedLane (sandbox !pos swaps propagate there).
-- Online: position-based (Valve's dynamic balancer can flip GetAssignedLane
-- mid-game, causing defend/push to TP bots to the wrong lane during laning).
function Fu.GetExpectedLane(bot)
	if IsLanMode and IsLanMode() then
		local assigned = bot:GetAssignedLane()
		if assigned == LANE_TOP or assigned == LANE_MID or assigned == LANE_BOT then
			return assigned
		end
	end
	local pos = Fu.GetPosition(bot)
	local team = bot:GetTeam()
	if team == TEAM_RADIANT then
		if pos == 2 then return LANE_MID
		elseif pos == 1 or pos == 5 then return LANE_BOT
		elseif pos == 3 or pos == 4 then return LANE_TOP
		end
	else
		if pos == 2 then return LANE_MID
		elseif pos == 1 or pos == 5 then return LANE_TOP
		elseif pos == 3 or pos == 4 then return LANE_BOT
		end
	end
	return bot:GetAssignedLane() or LANE_MID
end

function Fu.IsNotSelf(bot, ally)
	if bot:GetUnitName() ~= ally:GetUnitName()
	then
		return true
	end
	return false
end

function Fu.IsThereNonSelfCoreNearby(nRadius)
	local selfBot = GetBot()
    local nAllyHeroes = Fu.GetNearbyHeroes(selfBot, nRadius, false, BOT_MODE_NONE)
    for _, ally in pairs(nAllyHeroes) do
        if Fu.IsCore(ally) and selfBot ~= ally
        then
            return true
        end
    end
    return false
end

function Fu.IsThereCoreNearby(nRadius)
	for i = 1, #GetTeamPlayers( GetTeam() )
	do
		local allyHero = GetTeamMember(i)
		if allyHero ~= nil
		and allyHero ~= GetBot()
		and Fu.IsCore(allyHero)
		and Fu.IsInRange(GetBot(), allyHero, nRadius)
		then
			return true
		end
	end
    return false
end

-- OHA v2: support last-hit etiquette.
-- A pos 4/5 leaves a last hit to a core (pos 1-3, bot or human) that is next to it and can reach the creep.
-- It is relaxed, not zero: the support still takes the hits the core can't get (core too far from the creep,
-- or the core is busy killing another creep at the same moment), plus a random share of the rest
-- (Customize.Support_LastHit_Share, default 0.2; 0 = none next to a core, 1 = no yielding at all).
local YIELD_CORE_RADIUS = 1600 -- a core this close to the support counts as being in the lane with it
local YIELD_CORE_REACH = 650   -- creep within the core's attack range + this = the core can take it
                               -- (was 350: an offlaner standing a bit back lost its creeps to the pos 4)
local DEFAULT_SUPPORT_LH_SHARE = 0.2
-- the support's share is handed out as "free" last hits on a timer instead of a dice roll per creep
-- (per-creep rolls got re-rolled whenever the engine handed out a new handle for the same creep, so a
-- support that waited long enough near a dying creep took it almost every time). About 8 last hits per
-- minute in a lane -> one free one every 7.5 / share seconds.
local FREE_LH_WINDOW = 1.2 -- seconds the support may finish the creep it got

function Fu.GetSupportLastHitShare()
	local share = Fu.Customize and Fu.Customize.Support_LastHit_Share
	if type(share) ~= 'number' then return DEFAULT_SUPPORT_LH_SHARE end
	return math.max(0, math.min(1, share))
end

-- true when `bot` (a pos 4/5) should leave the last hit on `creep` to a nearby core
function Fu.ShouldYieldLastHitToCore(bot, creep)
	if bot == nil or bot.isBear or not Fu.IsValid(creep) then return false end
	local pos = Fu.GetPosition(bot)
	if pos ~= 4 and pos ~= 5 then return false end
	local share = Fu.GetSupportLastHitShare()
	if share >= 1 then return false end

	-- GetUnitList instead of GetTeamMember: it also sees humans and works in LAN per-bot sandboxes
	local bCoreCanTakeIt = false
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
		if ally ~= bot
		and Fu.IsValidHero(ally)
		and not ally:IsIllusion()
		and Fu.IsCore(ally)
		and GetUnitToUnitDistance(bot, ally) <= YIELD_CORE_RADIUS
		and GetUnitToUnitDistance(ally, creep) <= ally:GetAttackRange() + YIELD_CORE_REACH
		then
			-- core is already last-hitting a different creep that dies right now: take this one
			local coreTarget = ally:GetAttackTarget()
			local bCoreBusy = coreTarget ~= nil and coreTarget ~= creep
				and Fu.IsValid(coreTarget) and coreTarget:IsCreep()
				and coreTarget:GetHealth() <= ally:GetAttackDamage() * 1.5
			if not bCoreBusy then
				bCoreCanTakeIt = true
				break
			end
		end
	end
	if not bCoreCanTakeIt then return false end
	if share <= 0 then return true end

	local now = DotaTime()
	if bot._supportLhFreeUntil ~= nil and now < bot._supportLhFreeUntil then return false end
	if bot._supportLhNext == nil then
		bot._supportLhNext = now + (7.5 / share) * RandomFloat(0.5, 1.0)
	end
	if now >= bot._supportLhNext then
		bot._supportLhFreeUntil = now + FREE_LH_WINDOW
		bot._supportLhNext = now + (7.5 / share) * RandomFloat(0.7, 1.3)
		return false
	end
	return true
end

-- OHA v2: used to test Fu.IsCore(bot) instead of the member and return the first member in range,
-- so core bots treated every ally as "a core" and supports never found one.
function Fu.GetClosestCore(bot, nRadius)
	local closest, closestDist = nil, math.huge
	for i = 1, #GetTeamPlayers( GetTeam() )
	do
		local member = GetTeamMember(i)
		if  member ~= nil
		and member:IsAlive()
		and member ~= bot
		and Fu.IsCore(member)
		and not Fu.IsSuspiciousIllusion(member)
		then
			local dist = GetUnitToUnitDistance(bot, member)
			if dist <= nRadius and dist < closestDist then
				closest, closestDist = member, dist
			end
		end
	end
	return closest
end

function Fu.GetClosestAlly(bot, nRadius)
	for i = 1, #GetTeamPlayers( GetTeam() )
	do
		local member = GetTeamMember(i)
		if member ~= nil
		and member:IsAlive()
		and member ~= bot
		and GetUnitToUnitDistance(bot, member) <= nRadius
		and not Fu.IsSuspiciousIllusion(member)
		then
			return member
		end
	end
	return nil
end

function Fu.GetLanePartner(bot)
	if bot:GetAssignedLane() == LANE_MID
	then
		return nil
	end
	for i = 1, #GetTeamPlayers( GetTeam() )
	do
		local member = GetTeamMember(i)
		if member ~= nil
		and member:IsAlive()
		and member ~= bot
		and member:GetAssignedLane() == bot:GetAssignedLane()
		then
			return member
		end
	end
	return nil
end

function Fu.GetFirstBotInTeam()
	for i = 1, #GetTeamPlayers( GetTeam() )
	do
		local ally = GetTeamMember(i)
		if ally ~= nil
		and ally:IsBot()
		then
			return ally
		end
	end
end

function Fu.GetClosestTeamLane(unit)
	local v_top_lane = GetLocationAlongLane(LANE_TOP, GetLaneFrontAmount(GetTeam(), LANE_TOP, false))
	local v_mid_lane = GetLocationAlongLane(LANE_MID, GetLaneFrontAmount(GetTeam(), LANE_MID, false))
	local v_bot_lane = GetLocationAlongLane(LANE_BOT, GetLaneFrontAmount(GetTeam(), LANE_BOT, false))
	local dist_from_top = GetUnitToLocationDistance(unit, v_top_lane)
	local dist_from_mid = GetUnitToLocationDistance(unit, v_mid_lane)
	local dist_from_bot = GetUnitToLocationDistance(unit, v_bot_lane)
	if dist_from_top < dist_from_mid and dist_from_top < dist_from_bot
	then
		return v_top_lane
	elseif dist_from_mid < dist_from_top and dist_from_mid < dist_from_bot
	then
		return v_mid_lane
	elseif dist_from_bot < dist_from_top and dist_from_bot < dist_from_mid
	then
		return v_bot_lane
	end
	return v_mid_lane
end

function Fu.GetCoresAverageNetworth()
	-- Bounded key: 1 value per bot
	local bot = GetBot()
	if bot._coreNWCache and DotaTime() - bot._coreNWCache[1] <= 2.0 then
		return bot._coreNWCache[2]
	end

	local totalNetWorth = 0
	local coreCount = 0
	for i = 1, #GetTeamPlayers( GetTeam() )
	do
		local member = GetTeamMember(i)
		if Fu.IsValidHero(member)
		and Fu.IsCore(member)
		then
			totalNetWorth = totalNetWorth + member:GetNetWorth()
			coreCount = coreCount + 1
		end
	end
	local result = totalNetWorth / coreCount
	bot._coreNWCache = { DotaTime(), result }
	return result
end

function Fu.IsHaveAegis( bot )
	return bot:FindItemSlot( "item_aegis" ) >= 0
end

function Fu.DoesTeamHaveAegis()
	-- Bounded key: 1 value per bot
	local bot = GetBot()
	if bot._aegisCache and DotaTime() - bot._aegisCache[1] <= 2.0 then
		return bot._aegisCache[2]
	end

	local numPlayer = GetTeamPlayers( GetTeam() )
	for i = 1, #numPlayer
	do
		local member = GetTeamMember(i)
		if Fu.IsValidHero(member)
		and Fu.IsHaveAegis(member)
		then
			bot._aegisCache = { DotaTime(), true }
			return true
		end
	end
	bot._aegisCache = { DotaTime(), false }
	return false
end

function Fu.IsOtherAllysTarget( unit )
	local bot = GetBot()
	local hAllyList = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_NONE )
	if #hAllyList <= 1 then return false end
	for _, ally in pairs( hAllyList )
	do
		if Fu.IsValid( ally )
			and ally ~= bot
			and not ally:IsIllusion()
			and ( Fu.GetProperTarget( ally ) == unit
					or ( not ally:IsBot() and ally:IsFacingLocation( unit:GetLocation(), 20 ) ) )
		then
			return true
		end
	end
	return false
end

function Fu.IsAllysTarget( unit )
	local bot = GetBot()
	local hAllyList = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_NONE )
	for _, ally in pairs( hAllyList )
	do
		if Fu.IsValid( ally )
			and not ally:IsIllusion()
			and ( Fu.GetProperTarget( ally ) == unit
					or ( not ally:IsBot() and ally:IsFacingLocation( unit:GetLocation(), 12 ) ) )
		then
			return true
		end
	end
	return false
end

function Fu.IsEnemyFacingUnit( bot, nRadius, nDegrees )
	local nLoc = bot:GetLocation()
	if nRadius > 1600 then nRadius = 1600 end
	local nEnemyHeroes = Fu.GetNearbyHeroes(bot, nRadius, true, BOT_MODE_NONE )
	for _, enemy in pairs( nEnemyHeroes )
	do
		if Fu.IsValid( enemy )
			and enemy:IsFacingLocation( nLoc, nDegrees )
		then
			return true
		end
	end
	return false
end

function Fu.IsEnemyTargetUnit( nUnit, nRadius )
	if nRadius > 1600 then nRadius = 1600 end
	local nEnemyHeroes = Fu.GetNearbyHeroes(GetBot(), nRadius, true, BOT_MODE_NONE )
	for _, enemy in pairs( nEnemyHeroes )
	do
		if Fu.IsValid( enemy )
			and Fu.GetProperTarget( enemy ) == nUnit
		then
			return true
		end
	end
	return false
end

function Fu.CheckLoneDruid()
	local ld = {hero=nil,bear=nil}
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALL)) do
		if Fu.IsValid(unit) and not Fu.IsSuspiciousIllusion(unit) then
			local unitName = unit:GetUnitName()
			if unitName == 'npc_dota_hero_lone_druid' then
				ld.hero = unit
			elseif unitName == 'npc_dota_hero_lone_druid_bear' then
				ld.bear = unit
			end
		end
	end
	return ld
end

function Fu.GetHumanPing()
	local ping = nil
	for i = 1, #GetTeamPlayers( GetTeam() )
	do
		local member = GetTeamMember(i)
		if  member ~= nil
		and not member:IsBot()
		then
			return member, member:GetMostRecentPing()
		end
	end
	return nil, ping
end

function Fu.FindEnemyUnit(name)
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES))
	do
		if Fu.IsValid(unit)
		then
			if string.find(unit:GetUnitName(), name) then
				return unit
			end
		end
	end
	return nil
end

function Fu.HasEnemyIceSpireNearby(bot, nRange)
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMIES)) do
        if Fu.IsValid(enemy)
		and enemy:GetUnitName() == "npc_dota_lich_ice_spire"
		and Fu.IsInRange(bot, enemy, nRange) then
			return enemy
		end
	end
	return false
end

function Fu.AnyAllyAffectedByChainFrost(bot, nRange)
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIES))
	do
        if Fu.IsValid(ally)
        and Fu.IsInRange(bot, ally, nRange)
		and ally ~= bot
        and ally:HasModifier('modifier_lich_chainfrost_slow') then
            return true
        end
    end
	return false
end

end

return Init
