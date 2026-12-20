-- Bot mode checks and team activity queries
local function Init(Fu)


function Fu.IsInTeamFight( bot, nRadius )
	if not Fu.IsUnitValid(bot) then return false end

	if nRadius == nil or nRadius > 1600 then nRadius = 1600 end

	-- Bounded key: per-bot, single radius value (always 1200 in practice)
	if bot._tfCache and DotaTime() - bot._tfCache[1] <= 0.2 then
		return bot._tfCache[2]
	end

	local attackModeAllyList = Fu.GetNearbyHeroes(bot, nRadius, false, BOT_MODE_ATTACK )
	local result = #attackModeAllyList >= 2
	bot._tfCache = { DotaTime(), result }
	return result

end


function Fu.IsRetreating( bot )
	if not Fu.IsUnitValid(bot) then return false end

	local mode = bot:GetActiveMode()
	local modeDesire = bot:GetActiveModeDesire()
	local bDamagedByAnyHero = bot:WasRecentlyDamagedByAnyHero( 2.0 )

	return ( mode == BOT_MODE_RETREAT and modeDesire > BOT_MODE_DESIRE_MODERATE and bot:DistanceFromFountain() > 0 )
		 or ( mode == BOT_MODE_EVASIVE_MANEUVERS and bDamagedByAnyHero )
		 or ( bot:HasModifier( 'modifier_bloodseeker_rupture' ) and bDamagedByAnyHero )
		 or ( mode == BOT_MODE_FARM and modeDesire > BOT_MODE_DESIRE_ABSOLUTE )
		
end



function Fu.IsGoingOnSomeone( bot )
	if not Fu.IsUnitValid(bot) then return false end

	local mode = bot:GetActiveMode()

	return mode == BOT_MODE_ROAM
		or mode == BOT_MODE_TEAM_ROAM
		or mode == BOT_MODE_GANK
		or mode == BOT_MODE_ATTACK
		or mode == BOT_MODE_DEFEND_ALLY

end


function Fu.IsDefending( bot )
	if not Fu.IsUnitValid(bot) then return false end

	local mode = bot:GetActiveMode()

	return mode == BOT_MODE_DEFEND_TOWER_TOP
		or mode == BOT_MODE_DEFEND_TOWER_MID
		or mode == BOT_MODE_DEFEND_TOWER_BOT

end


function Fu.IsPushing( bot )
	if not Fu.IsUnitValid(bot) then return false end

	local mode = bot:GetActiveMode()

	return mode == BOT_MODE_PUSH_TOWER_TOP
		or mode == BOT_MODE_PUSH_TOWER_MID
		or mode == BOT_MODE_PUSH_TOWER_BOT

end


function Fu.IsLaning( bot )
	if not Fu.IsUnitValid(bot) then return false end
	local mode = bot:GetActiveMode()

	return mode == BOT_MODE_LANING

end


function Fu.IsDoingRoshan( bot )
	if not Fu.IsUnitValid(bot) then return false end

	return bot:GetActiveMode() == BOT_MODE_ROSHAN

end




function Fu.IsFarming( bot )
	if not Fu.IsUnitValid(bot) then return false end

	local mode = bot:GetActiveMode()
	local nTarget = Fu.GetProperTarget( bot )

	return mode == BOT_MODE_FARM
			or ( nTarget ~= nil
					and nTarget:IsAlive()
					and nTarget:GetTeam() == TEAM_NEUTRAL
					and not Fu.IsRoshan( nTarget ) )
end




function Fu.IsTeamActivityCount( bot, nCount )

	local numPlayer = GetTeamPlayers( GetTeam() )
	for i = 1, #numPlayer
	do
		local member = GetTeamMember( i )
		if member ~= nil and member:IsAlive()
		then
			if Fu.GetAllyCount( member, 1600 ) >= nCount
			then
				return true
			end
		end
	end

	return false

end




function Fu.GetSpecialModeAllies( bot, nDistance, nMode )
	if not Fu.IsUnitValid(bot) then return {} end

	local allyList = {}
	local numPlayer = GetTeamPlayers( GetTeam() )
	for i = 1, #numPlayer
	do
		local member = GetTeamMember( i )
		if member ~= nil and member:IsAlive()
		then
			if member:GetActiveMode() == nMode
				and GetUnitToUnitDistance( member, bot ) <= nDistance
			then
				table.insert( allyList, member )
			end
		end
	end

	return allyList

end




function Fu.GetSpecialModeAlliesCount( nMode )

	local allyList = Fu.GetSpecialModeAllies( GetBot(), 99999, nMode )

	return #allyList

end




function Fu.GetTeamFightLocation( bot )
	if not Fu.IsUnitValid(bot) then return nil end

	local targetLocation = nil
	local numPlayer = GetTeamPlayers( GetTeam() )

	for i = 1, #numPlayer
	do
		local member = GetTeamMember( i )
		if member ~= nil and member:IsAlive()
			and Fu.IsInTeamFight( member, 1500 )
			and Fu.GetEnemyCount( member, 1400 ) >= 2
		then
			local allyList = Fu.GetSpecialModeAllies( member, 1400, BOT_MODE_ATTACK )
			targetLocation = Fu.GetCenterOfUnits( allyList )
			break
		end
	end

	return targetLocation

end




-- v2: Customize.TeamPlay.Defend_Priority (0 = old behaviour, 1 = default, 2 = more eager), clamped to 0..2
function Fu.GetDefendPriority()
	local tp = Fu.Customize and Fu.Customize.TeamPlay
	local n = tp and tp.Defend_Priority
	if type(n) ~= 'number' then return 1 end
	return math.max(0, math.min(2, n))
end


-- v2: true when vLoc is within nRadius of one of our own living towers, barracks or the ancient.
-- A fight there is a defence: the building shoots for us and losing it costs the game.
function Fu.IsLocNearOurBuilding( vLoc, nRadius )
	if vLoc == nil then return false end
	local nTeam = GetTeam()
	local function near(b)
		return b ~= nil and not b:IsNull() and b:IsAlive()
			and GetUnitToLocationDistance(b, vLoc) <= nRadius
	end
	for i = 0, 10 do -- TOWER_TOP_1 .. TOWER_BASE_2
		if near(GetTower(nTeam, i)) then return true end
	end
	for i = 0, 5 do -- BARRACKS_TOP_MELEE .. BARRACKS_BOT_RANGED
		if near(GetBarracks(nTeam, i)) then return true end
	end
	return near(GetAncient(nTeam))
end


-- v2: a bot that is alone (no allied hero within 1200, HP >= 35%) with only enemy illusions around it (no real enemy hero
-- visible within 1600, and none that just slipped into the fog within 1200) should not stand there hitting them
-- until they time out. Returns the illusions to ignore, or nil when the bot should fight as usual:
--   * the illusions are dangerous (> 35% of our HP within 5 s), or
--   * we're not busy with them yet (bAlreadyIgnoring false and the bot is neither attacking one nor in attack mode).
-- Tempest Double and Meepo clones are real heroes and never ignored.
function Fu.GetIgnorableIllusions( bot, bAlreadyIgnoring )
	if bot == nil or bot:IsNull() or not bot:IsAlive() then return nil end
	-- hurt: leave it to retreat / Valve, don't keep the bot out farming next to the illusions
	if bot:GetHealth() < bot:GetMaxHealth() * 0.35 then return nil end
	local vLoc = bot:GetLocation()
	if vLoc == nil then return nil end

	local tIllusions = {}
	for _, u in pairs(Fu.GetIllusionsNearLoc(vLoc, 1200)) do
		if not u:HasModifier('modifier_arc_warden_tempest_double') then
			table.insert(tIllusions, u)
		end
	end
	if #tIllusions == 0 then return nil end

	-- GetUnitList, not GetTeamMember: the latter can return only the bot itself in LAN sandboxes
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if ally ~= bot and ally:IsAlive() and not ally:IsIllusion()
		and GetUnitToLocationDistance(ally, vLoc) <= 1200 then
			return nil
		end
	end

	if #Fu.GetEnemiesNearLoc(vLoc, 1600) > 0 then return nil end
	for _, id in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(id) then
			local info = GetHeroLastSeenInfo(id)
			local d = info ~= nil and info[1] or nil
			-- >= 0.5 s: not just "visible right now" (that is an illusion sharing the player id, or a real hero
			-- already covered above); < 3 s: it vanished next to us a moment ago (smoke / invis / juke)
			if d ~= nil and d.time_since_seen >= 0.5 and d.time_since_seen < 3.0
			and Fu.GetLocationToLocationDistance(vLoc, d.location) <= 1200 then
				return nil
			end
		end
	end

	local nDamage = Fu.GetUnitListTotalAttackDamage(bot, tIllusions, 5.0)
	local nTaken = bot:GetActualIncomingDamage(nDamage, DAMAGE_TYPE_PHYSICAL) - bot:GetHealthRegen() * 5.0
	if nTaken > bot:GetHealth() * 0.35 then return nil end

	if not bAlreadyIgnoring then
		local bBusy = bot:GetActiveMode() == BOT_MODE_ATTACK
		local hTarget = bot:GetAttackTarget()
		for _, u in pairs(tIllusions) do
			if hTarget == u then bBusy = true break end
		end
		if not bBusy then return nil end
	end

	return tIllusions
end


function Fu.GetTeamFightAlliesCount( bot )
	if not Fu.IsUnitValid(bot) then return 0 end

	local numPlayer = GetTeamPlayers( GetTeam() )
	local nCount = 0
	for i = 1, #numPlayer
	do
		local member = GetTeamMember( i )
		if member ~= nil and member:IsAlive()
			and Fu.IsInTeamFight( member, 1200 )
			and Fu.GetEnemyCount( member, 1400 ) >= 2
		then
			nCount = Fu.GetSpecialModeAlliesCount( BOT_MODE_ATTACK )
			break
		end
	end

	return nCount

end



function Fu.IsDoingTormentor(bot)
	if not Fu.IsUnitValid(bot) then return false end
	local mode = bot:GetActiveMode()
	return mode == BOT_MODE_SIDE_SHOP or mode == BOT_MODE_WATCHER
end


function Fu.IsAnyAllyDefending(bot, lane)
	for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES))
	do
		if Fu.IsValidHero(allyHero)
		and Fu.IsNotSelf(bot, allyHero)
		then
			local mode = allyHero:GetActiveMode()
			if (mode == BOT_MODE_DEFEND_TOWER_TOP and lane == LANE_TOP)
			or (mode == BOT_MODE_DEFEND_TOWER_MID and lane == LANE_MID)
			or (mode == BOT_MODE_DEFEND_TOWER_BOT and lane == LANE_BOT)
			then
				return true
			end
		end
	end
	return false
end

end

return Init
