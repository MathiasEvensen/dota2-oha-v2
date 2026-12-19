local X             = {}
local bot           = GetBot()

local Fu             = require( GetScriptDirectory()..'/funclib/func_utils' )
local AbilityCtx = require(GetScriptDirectory()..'/funclib/systems/ability_context')
local Minion        = require( GetScriptDirectory()..'/funclib/hero/minion' )
local sTalentList   = Fu.Skill.GetTalentList( bot )
local sAbilityList  = Fu.Skill.GetAbilityList( bot )
local sRole   = Fu.Item.GetRoleItemsBuyList( bot )

local tTalentTreeList = {
						{--pos2
                            ['t25'] = {0, 10},
                            ['t20'] = {0, 10},
                            ['t15'] = {0, 10},
                            ['t10'] = {10, 0},
                        },
                        {--pos3
                            ['t25'] = {0, 10},
                            ['t20'] = {0, 10},
                            ['t15'] = {0, 10},
                            ['t10'] = {10, 0},
                        }
}

local tAllAbilityBuildList = {
						{1,2,1,2,1,6,2,2,1,3,6,3,3,3,6},--pos2
                        {2,1,2,3,2,6,2,1,1,1,6,3,3,3,6},--pos3
}

local nAbilityBuildList
local nTalentBuildList

if sRole == "pos_2"
then
    nAbilityBuildList   = tAllAbilityBuildList[1]
    nTalentBuildList    = Fu.Skill.GetTalentBuild(tTalentTreeList[1])
else
    nAbilityBuildList   = tAllAbilityBuildList[2]
    nTalentBuildList    = Fu.Skill.GetTalentBuild(tTalentTreeList[2])
end

local sUtility = {"item_crimson_guard", "item_pipe", "item_lotus_orb", "item_heavens_halberd"}
local nUtility = sUtility[RandomInt(1, #sUtility)]

local sRoleItemsBuyList = {}

sRoleItemsBuyList['pos_2'] = {
    "item_tango",
    "item_double_branches",
    "item_quelling_blade",
    "item_magic_stick",

    "item_bottle",
    "item_magic_wand",
    "item_helm_of_iron_will",
    "item_boots",
    "item_phase_boots",
    "item_shivas_guard",--
    "item_blink",
    "item_black_king_bar",--
    "item_octarine_core",--
    "item_travel_boots",
    "item_aghanims_shard",
    "item_overwhelming_blink",--
    "item_refresher",--
    "item_travel_boots_2",--
    "item_ultimate_scepter_2",
    "item_moon_shard",
}

sRoleItemsBuyList['pos_3'] = {
    "item_tango",
    "item_double_branches",
    "item_quelling_blade",
    "item_magic_stick",
    "item_enchanted_mango",

    "item_magic_wand",
    "item_helm_of_iron_will",
    "item_boots",
    "item_phase_boots",
    "item_shivas_guard",--
    "item_blink",
    "item_black_king_bar",--
    "item_octarine_core",--
    nUtility,--
    "item_aghanims_shard",
    "item_overwhelming_blink",--
    "item_refresher",--
    "item_ultimate_scepter_2",
    "item_moon_shard",
}

sRoleItemsBuyList['pos_1'] = sRoleItemsBuyList['pos_3']

sRoleItemsBuyList['pos_4'] = sRoleItemsBuyList['pos_3']

sRoleItemsBuyList['pos_5'] = sRoleItemsBuyList['pos_3']

X['sBuyList'] = sRoleItemsBuyList[sRole]

X['sSellList'] = {

	"item_power_treads",
	"item_quelling_blade",

}

if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then X['sBuyList'], X['sSellList'] = { 'PvN_antimage' }, {} end

nAbilityBuildList, nTalentBuildList, X['sBuyList'], X['sSellList'] = Fu.SetUserHeroInit( nAbilityBuildList, nTalentBuildList, X['sBuyList'], X['sSellList'] )

X['sSkillList'] = Fu.Skill.GetSkillList( sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList )

X['bDeafaultAbility'] = false
X['bDeafaultItem'] = false

function X.MinionThink(hMinionUnit)
    Minion.MinionThink(hMinionUnit)
end

local Devour        = SafeAbility(bot:GetAbilityByName('doom_bringer_devour'), 'doom_bringer_devour', 'doom_bringer')
local ScorchedEarth = SafeAbility(bot:GetAbilityByName('doom_bringer_scorched_earth'), 'doom_bringer_scorched_earth', 'doom_bringer')
local InfernalBlade = SafeAbility(bot:GetAbilityByName('doom_bringer_infernal_blade'), 'doom_bringer_infernal_blade', 'doom_bringer')
local Doom          = SafeAbility(bot:GetAbilityByName('doom_bringer_doom'), 'doom_bringer_doom', 'doom_bringer')

local DevourAbility1 = SafeAbility(bot:GetAbilityByName('doom_bringer_empty1'), 'doom_bringer_empty1', 'doom_bringer')
local DevourAbility2 = SafeAbility(bot:GetAbilityByName('doom_bringer_empty2'), 'doom_bringer_empty2', 'doom_bringer')

local DevourAncientTalent = SafeAbility(bot:GetAbilityByName('special_bonus_unique_doom_2'), 'special_bonus_unique_doom_2', 'doom_bringer')

local DevourDesire, DevourTarget
local ScorchedEarthDesire
local InfernalBladeDesire, InfernalBladeTarget
local DoomDesire, DoomTarget

local DevourAbility1Desire, DevourAbility1TargetLocation
local DevourAbility2Desire, DevourAbility2TargetLocation

local botTarget

local bGoingOnSomeone
local bRetreating
local bAttacking
function X.SkillsComplement()
	if Fu.CanNotUseAbility(bot) then return end

	local ctx = AbilityCtx.Build(bot)
	bGoingOnSomeone = ctx.isEngaging
	bRetreating = ctx.isRetreating
	bAttacking = Fu.IsAttacking(bot)

    botTarget = ctx.target

    DoomDesire, DoomTarget = X.ConsiderDoom()
    if DoomDesire > 0
    then
        bot:Action_UseAbilityOnEntity(Doom, DoomTarget)
        return
    end

    InfernalBladeDesire, InfernalBladeTarget = X.ConsiderInfernalBlade()
    if InfernalBladeDesire > 0
    then
        bot:Action_UseAbilityOnEntity(InfernalBlade, InfernalBladeTarget)
        return
    end

    ScorchedEarthDesire = X.ConsiderScorchedEarth()
    if ScorchedEarthDesire > 0
    then
        bot:Action_UseAbility(ScorchedEarth)
        return
    end

    DevourDesire, DevourTarget = X.ConsiderDevour()
    if DevourDesire > 0
    then
        bot:Action_UseAbilityOnEntity(Devour, DevourTarget)
        return
    end

    -- DevourAbility1Desire, DevourAbility1TargetLocation, TargetType = X.ConsiderDevourAbility(DevourAbility1)
    -- if DevourAbility1Desire > 0
    -- then
    --     if TargetType == 'unit'
    --     then
    --         bot:Action_UseAbilityOnEntity(DevourAbility1, DevourAbility1TargetLocation)
    --     elseif TargetType == 'loc'
    --     then
    --         bot:Action_UseAbilityOnLocation(DevourAbility1, DevourAbility1TargetLocation)
    --     else
    --         bot:Action_UseAbility(DevourAbility1)
    --     end

    --     return
    -- end

    -- DevourAbility2Desire, DevourAbility2TargetLocation, TargetType = X.ConsiderDevourAbility(DevourAbility2)
    -- if DevourAbility2Desire > 0
    -- then
    --     if TargetType == 'unit'
    --     then
    --         bot:Action_UseAbilityOnEntity(DevourAbility2, DevourAbility2TargetLocation)
    --     elseif TargetType == 'loc'
    --     then
    --         bot:Action_UseAbilityOnLocation(DevourAbility2, DevourAbility2TargetLocation)
    --     else
    --         bot:Action_UseAbility(DevourAbility2)
    --     end

    --     return
    -- end
end

function X.ConsiderDevour()
    if not Devour:IsFullyCastable()
    then
        return BOT_ACTION_DESIRE_NONE, nil
    end

	local nMaxLevel = Devour:GetSpecialValueInt('creep_level')
    local nCreeps = bot:GetNearbyCreeps(1200, true)

    -- local nGoodCreep = {
    --     'npc_dota_neutral_ghost',
    --     'npc_dota_neutral_centaur_khan',
    --     'npc_dota_neutral_satyr_hellcaller',
    --     'npc_dota_neutral_mud_golem',
    --     'npc_dota_neutral_enraged_wildkin',
    --     'npc_dota_neutral_dark_troll_warlord',
    --     'npc_dota_neutral_warpine_raider',
    --     'npc_dota_neutral_polar_furbolg_ursa_warrior',
    -- }

    if not bRetreating
    then
        -- if nMaxLevel < 5
        -- then
        --     for _, creep in pairs(nNeutralCreeps)
        --     do
        --         if Fu.IsValid(creep)
        --         and Fu.CanBeAttacked(creep)
        --         then
        --             return BOT_ACTION_DESIRE_HIGH, creep
        --         end
        --     end
        -- else
        --     for _, creep in pairs(nNeutralCreeps)
        --     do
        --         if Fu.IsValid(creep)
        --         and Fu.CanBeAttacked(creep)
        --         and creep:GetLevel() <= nMaxLevel
        --         then
        --             if creep:IsAncientCreep()
        --             and creep:GetUnitName() == 'npc_dota_neutral_black_dragon'
        --             and DevourAncientTalent:IsTrained()
        --             then
        --                 return BOT_ACTION_DESIRE_HIGH, creep
        --             end

        --             for _, gCreep in pairs(nGoodCreep)
        --             do
        --                 if creep:GetUnitName() == gCreep
        --                 then
        --                     return BOT_ACTION_DESIRE_HIGH, creep
        --                 end
        --             end
        --         end
        --     end
        -- end

        local nEnemyTowers = bot:GetNearbyTowers(1600, true)
        local nCreepTarget = X.GetRangedOrSiegeCreep(nCreeps, nMaxLevel)

        if nCreepTarget ~= nil
        then
            if Fu.IsLaning(bot)
            and nEnemyTowers ~= nil
            and (#nEnemyTowers == 0
                or #nEnemyTowers >= 1
                    and Fu.IsValidBuilding(nEnemyTowers[1])
                    and GetUnitToUnitDistance(nCreepTarget, nEnemyTowers[1]) > 700)
            then
                return BOT_ACTION_DESIRE_HIGH, nCreepTarget
            end
        end

        for _, creep in pairs(nCreeps)
        do
            if Fu.IsValid(creep)
            and Fu.CanBeAttacked(creep)
            and creep:GetLevel() <= nMaxLevel
            and not Fu.IsRoshan(creep)
            and not Fu.IsTormentor(creep)
            then
                if Fu.IsInLaningPhase()
                and creep:GetTeam() ~= bot:GetTeam()
                and creep:GetTeam() ~= TEAM_NEUTRAL
                and nEnemyTowers ~= nil
                and (#nEnemyTowers == 0
                    or #nEnemyTowers >= 1
                        and Fu.IsValidBuilding(nEnemyTowers[1])
                        and GetUnitToUnitDistance(creep, nEnemyTowers[1]) > 700)
                then
                    return BOT_ACTION_DESIRE_HIGH, creep
                end

                nCreepTarget = nil
                if creep
                and creep:GetTeam() == TEAM_NEUTRAL
                then
                    nCreepTarget = Fu.GetMostHpUnit(nCreeps)
                end

                if nCreepTarget ~= nil
                then
                    if nCreepTarget:IsAncientCreep()
                    and DevourAncientTalent:IsTrained()
                    then
                        return BOT_ACTION_DESIRE_HIGH, nCreepTarget
                    end

                    if not nCreepTarget:IsAncientCreep()
                    then
                        return BOT_ACTION_DESIRE_HIGH, nCreepTarget
                    end
                end

                if not creep:IsAncientCreep()
                then
                    return BOT_ACTION_DESIRE_HIGH, creep
                end
            end
        end
    end

    return BOT_ACTION_DESIRE_NONE, nil
end

function X.ConsiderScorchedEarth()
    if not ScorchedEarth:IsFullyCastable()
    then
        return BOT_ACTION_DESIRE_NONE
    end

    local nRadius = ScorchedEarth:GetSpecialValueInt('radius')

    if bGoingOnSomeone
	then
		if Fu.IsValidTarget(botTarget)
        and Fu.CanCastOnNonMagicImmune(botTarget)
        and Fu.IsInRange(bot, botTarget, nRadius + 150)
        and not Fu.IsSuspiciousIllusion(botTarget)
        and not botTarget:HasModifier('modifier_necrolyte_reapers_scythe')
        and not botTarget:HasModifier('modifier_skeleton_king_reincarnation_scepter_active')
		then
            local nInRangeAlly = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
            local nInRangeEnemy = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)

            if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
            and #nInRangeAlly >= #nInRangeEnemy
            then
                return BOT_ACTION_DESIRE_HIGH
            end
		end
	end

    if bRetreating
    and bot:GetActiveModeDesire() >= 0.75
	then
        local nInRangeEnemy = Fu.GetNearbyHeroes(bot,nRadius + 200, true, BOT_MODE_NONE)
        for _, enemyHero in pairs(nInRangeEnemy)
        do
            if Fu.IsValidHero(enemyHero)
            and Fu.CanCastOnNonMagicImmune(enemyHero)
            and Fu.IsChasingTarget(enemyHero, bot)
            and not Fu.IsSuspiciousIllusion(enemyHero)
            and not Fu.IsDisabled(enemyHero)
            and not enemyHero:HasModifier('modifier_necrolyte_reapers_scythe')
            then
                local nInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
                local nTargetInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)

                if nInRangeAlly ~= nil and nTargetInRangeAlly ~= nil
                and ((#nTargetInRangeAlly > #nInRangeAlly + 1)
                    or bot:WasRecentlyDamagedByAnyHero(2))
                then
                    return BOT_ACTION_DESIRE_HIGH
                end
            end
        end
	end

    if Fu.IsFarming(bot)
	then
		local nCreeps = bot:GetNearbyCreeps(nRadius, true)
        if nEnemyLaneCreeps ~= nil
        and (#nCreeps >= 3 or (#nCreeps >= 2 and nCreeps[1]:IsAncientCreep()))
        and Fu.CanBeAttacked(nCreeps[1])
        and bAttacking
        and Fu.GetManaAfter(ScorchedEarth:GetManaCost()) * bot:GetMana() > Doom:GetManaCost() * 1.75
        then
            return BOT_ACTION_DESIRE_HIGH
        end
	end

    if Fu.IsDoingRoshan(bot)
	then
		if Fu.IsRoshan(botTarget)
        and Fu.CanCastOnNonMagicImmune(botTarget)
        and Fu.IsInRange(bot, botTarget, nRadius)
        and bAttacking
        and Fu.GetManaAfter(ScorchedEarth:GetManaCost()) * bot:GetMana() > Doom:GetManaCost() * 2
		then
			return BOT_ACTION_DESIRE_HIGH
		end
	end

    if Fu.IsDoingTormentor(bot)
    then
        if Fu.IsTormentor(botTarget)
        and Fu.IsInRange(bot, botTarget, nRadius)
        and bAttacking
        and Fu.GetManaAfter(ScorchedEarth:GetManaCost()) * bot:GetMana() > Doom:GetManaCost() * 2
        then
            return BOT_ACTION_DESIRE_HIGH
        end
    end

    return BOT_ACTION_DESIRE_NONE
end

function X.ConsiderInfernalBlade()
    if not InfernalBlade:IsFullyCastable()
    then
        return BOT_ACTION_DESIRE_NONE, nil
    end

	local nCastRange = InfernalBlade:GetCastRange()
    local nBurnDamage = InfernalBlade:GetSpecialValueInt('burn_damage')
    local nDamagePct = InfernalBlade:GetSpecialValueInt('burn_damage_pct') / 100
    local nDuration = InfernalBlade:GetSpecialValueInt('burn_duration')

	local nEnemyHeroes = Fu.GetNearbyHeroes(bot,700, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(nEnemyHeroes)
	do
		if Fu.IsValidHero(enemyHero)
        and Fu.CanCastOnNonMagicImmune(enemyHero)
        and Fu.CanCastOnTargetAdvanced(enemyHero)
        and not Fu.IsSuspiciousIllusion(enemyHero)
		then
            local nEnemyTowers = enemyHero:GetNearbyTowers(700, false)
            if enemyHero:IsChanneling()
            then
                if Fu.IsInLaningPhase()
                then
                    if nEnemyTowers ~= nil and #nEnemyTowers == 0
                    then
                        return BOT_ACTION_DESIRE_HIGH, enemyHero
                    end
                else
                    return BOT_ACTION_DESIRE_HIGH, enemyHero
                end
            end

            if Fu.WillKillTarget(enemyHero, nBurnDamage + enemyHero:GetMaxHealth() * nDamagePct, DAMAGE_TYPE_MAGICAL, nDuration)
            and not enemyHero:HasModifier('modifier_abaddon_borrowed_time')
            and not enemyHero:HasModifier('modifier_dazzle_shallow_grave')
            and not enemyHero:HasModifier('modifier_necrolyte_reapers_scythe')
            and not enemyHero:HasModifier('modifier_oracle_false_promise_timer')
            and not enemyHero:HasModifier('modifier_skeleton_king_reincarnation_scepter_active')
            and not enemyHero:HasModifier('modifier_templar_assassin_refraction_absorb')
            then
                if Fu.IsInLaningPhase()
                then
                    if nEnemyTowers ~= nil and #nEnemyTowers == 0
                    then
                        return BOT_ACTION_DESIRE_HIGH, enemyHero
                    end
                else
                    return BOT_ACTION_DESIRE_HIGH, enemyHero
                end
            end
		end
	end

    if bGoingOnSomeone
	then
		if Fu.IsValidTarget(botTarget)
        and Fu.CanCastOnNonMagicImmune(botTarget)
        and Fu.CanCastOnTargetAdvanced(botTarget)
        and Fu.IsInRange(bot, botTarget, nCastRange + 150)
        and not Fu.IsSuspiciousIllusion(botTarget)
        and not Fu.IsDisabled(botTarget)
        and not botTarget:HasModifier('modifier_enigma_black_hole_pull')
        and not botTarget:HasModifier('modifier_faceless_void_chronosphere_freeze')
        and not botTarget:HasModifier('modifier_necrolyte_reapers_scythe')
        and not botTarget:HasModifier('modifier_skeleton_king_reincarnation_scepter_active')
		then
            local nInRangeAlly = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
            local nInRangeEnemy = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)

            if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
            and #nInRangeAlly >= #nInRangeEnemy
            then
                return BOT_ACTION_DESIRE_HIGH, botTarget
            end
		end
	end

    if bRetreating
	then
        local nInRangeEnemy = Fu.GetNearbyHeroes(bot,nCastRange, true, BOT_MODE_NONE)
        for _, enemyHero in pairs(nInRangeEnemy)
        do
            if Fu.IsValidHero(enemyHero)
            and Fu.CanCastOnNonMagicImmune(enemyHero)
            and Fu.CanCastOnTargetAdvanced(enemyHero)
            and Fu.IsChasingTarget(enemyHero, bot)
            and not Fu.IsSuspiciousIllusion(enemyHero)
            and not Fu.IsDisabled(enemyHero)
            and not enemyHero:HasModifier('modifier_necrolyte_reapers_scythe')
            then
                local nInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
                local nTargetInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)

                if nInRangeAlly ~= nil and nTargetInRangeAlly ~= nil
                and ((#nTargetInRangeAlly > #nInRangeAlly)
                    or bot:WasRecentlyDamagedByAnyHero(2))
                then
                    return BOT_ACTION_DESIRE_HIGH, enemyHero
                end
            end
        end
	end

	if Fu.IsFarming(bot)
	then
		local nNeutralCreeps = bot:GetNearbyNeutralCreeps(nCastRange + 150)
        if nNeutralCreeps ~= nil and #nNeutralCreeps >= 1
        then
            local targetCreep = Fu.GetMostHpUnit(nNeutralCreeps)
            if Fu.IsValid(targetCreep)
            and Fu.GetManaAfter(ScorchedEarth:GetManaCost()) * bot:GetMana() > Doom:GetManaCost()
            and not Fu.IsOtherAllysTarget(targetCreep)
            then
                return BOT_ACTION_DESIRE_HIGH, targetCreep
            end
        end
	end

    if Fu.IsLaning(bot)
	then
		local nEnemyLaneCreeps = bot:GetNearbyLaneCreeps(nCastRange + 75, true)
		for _, creep in pairs(nEnemyLaneCreeps)
		do
			if Fu.IsValid(creep)
            and Fu.CanBeAttacked(creep)
			and (Fu.IsKeyWordUnit('ranged', creep) or Fu.IsKeyWordUnit('siege', creep) or Fu.IsKeyWordUnit('flagbearer', creep))
			and creep:GetHealth() <= nBurnDamage
			then
				local nCreepInRangeHero = Fu.GetNearbyHeroes(bot,1600, true, BOT_MODE_NONE)

				if nCreepInRangeHero ~= nil and #nCreepInRangeHero >= 1
                and GetUnitToUnitDistance(creep, nCreepInRangeHero[1]) < 500
				then
					return BOT_ACTION_DESIRE_HIGH, creep
				end
			end
		end
	end

	if Fu.IsDoingRoshan(bot)
	then
        -- Remove Spell Block
		if Fu.IsRoshan(botTarget)
        and Fu.IsInRange(bot, botTarget, nCastRange)
        and bAttacking
		then
			return BOT_ACTION_DESIRE_HIGH, botTarget
		end
	end

    if Fu.IsDoingTormentor(bot)
    then
        if Fu.IsTormentor(botTarget)
        and Fu.IsInRange(bot, botTarget, nCastRange)
        and bAttacking
        then
            return BOT_ACTION_DESIRE_HIGH, botTarget
        end
    end

    return BOT_ACTION_DESIRE_NONE, nil
end

function X.ConsiderDoom()
	if not Doom:IsFullyCastable()
    then
		return BOT_ACTION_DESIRE_NONE, nil
	end

    local nDuration = Doom:GetSpecialValueInt('duration')

    if bGoingOnSomeone
	then
		local target = nil
		local dmg = 0
        local nEnemyHeroes = Fu.GetNearbyHeroes(bot,1000, true, BOT_MODE_NONE)

		for _, enemyHero in pairs(nEnemyHeroes)
		do
			if Fu.IsValid(enemyHero)
            and Fu.CanCastOnMagicImmune(enemyHero)
            and Fu.CanCastOnTargetAdvanced(enemyHero)
            and not Fu.IsSuspiciousIllusion(enemyHero)
            and not Fu.IsDisabled(enemyHero)
            and not Fu.IsHaveAegis(enemyHero)
            and not enemyHero:HasModifier('modifier_doom_bringer_doom')
            and not enemyHero:HasModifier('modifier_enigma_black_hole_pull')
            and not enemyHero:HasModifier('modifier_faceless_void_chronosphere_freeze')
            and not enemyHero:HasModifier('modifier_necrolyte_reapers_scythe')
            and not enemyHero:HasModifier('modifier_oracle_false_promise_timer')
            and not enemyHero:HasModifier('modifier_skeleton_king_reincarnation_scepter_active')
			then
                local nInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1600, true, BOT_MODE_NONE)
                local nInRangeEnemy = Fu.GetNearbyHeroes(enemyHero, 1600, false, BOT_MODE_NONE)

                if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
                and #nInRangeAlly >= #nInRangeEnemy
                then
                    local estDmg = enemyHero:GetEstimatedDamageToTarget(false, bot, 3.0, DAMAGE_TYPE_ALL)
                    if dmg < estDmg
                    then
                        dmg = estDmg
                        target = enemyHero
                    end
                end
			end
		end

		if target ~= nil
		then
            local nInRangeAlly = Fu.GetNearbyHeroes(target, 1600, true, BOT_MODE_NONE)
            local nInRangeEnemy = Fu.GetNearbyHeroes(target, 1600, false, BOT_MODE_NONE)

            if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
            then
                if Fu.IsInLaningPhase()
                then
                    if not (#nInRangeAlly >= #nInRangeEnemy + 2)
                    and Fu.IsAttacking(target)
                    then
                        if target:GetHealth() <= bot:GetEstimatedDamageToTarget(true, target, nDuration, DAMAGE_TYPE_ALL)
                        then
                            return BOT_ACTION_DESIRE_HIGH, target
                        end
                    end
                else
                    if not (#nInRangeAlly >= #nInRangeEnemy + 2)
                    then
                        return BOT_ACTION_DESIRE_HIGH, target
                    end
                end
            end
		end
	end

	return BOT_ACTION_DESIRE_NONE, nil
end

-- Thought it was gonna work
-- Wasted my fu- time debugging..
function X.ConsiderDevourAbility(DevouredAbility)
    if DevouredAbility:IsPassive()
    or not DevouredAbility:IsFullyCastable()
    then
        return BOT_ACTION_DESIRE_NONE, nil, ''
    end

    local nCastRange = 0
    local nRadius = 0
    local nDamage = 0

    -- -- Tornado
    -- if DevouredAbility:GetName() == 'enraged_wildkin_tornado'
    -- -- Hurricane
    -- if DevouredAbility:GetName() == 'enraged_wildkin_hurricane'

    -- -- Thunder Clap
    -- if DevouredAbility:GetName() == 'polar_furbolg_ursa_warrior_thunder_clap'

    -- -- Ogre Smash!
    -- if DevouredAbility:GetName() == 'ogre_bruiser_ogre_smash'
    -- -- Ice Armor
    -- if DevouredAbility:GetName() == 'ogre_magi_frost_armor'

    -- -- Ensnare
    -- if DevouredAbility:GetName() == 'dark_troll_warlord_ensnare'
    -- -- Raise Dead
    -- if DevouredAbility:GetName() == 'dark_troll_warlord_raise_dead'

    -- -- Hurl Boulder
    -- if DevouredAbility:GetName() == 'mud_golem_hurl_boulder'

    -- -- Slam
    -- if DevouredAbility:GetName() == 'big_thunder_lizard_slam'
    -- -- Frenzy
    -- if DevouredAbility:GetName() == 'big_thunder_lizard_frenzy'

    -- -- Ice Fire Bomb
    -- if DevouredAbility:GetName() == 'ice_shaman_incendiary_bomb'

    -- -- Fireball
    -- if DevouredAbility:GetName() == 'black_dragon_fireball'

    -- -- Seed Shot
    -- if DevouredAbility:GetName() == 'warpine_raider_seed_shot'

    -- Vex
    if DevouredAbility:GetName() == 'fel_beast_haunt'
    then
        nCastRange = 600

        if bGoingOnSomeone
        then
            if Fu.IsValidTarget(botTarget)
            and Fu.CanCastOnNonMagicImmune(botTarget)
            and Fu.CanCastOnTargetAdvanced(botTarget)
            and Fu.IsInRange(bot, botTarget, nCastRange)
            and not Fu.IsSuspiciousIllusion(botTarget)
            and not Fu.IsDisabled(botTarget)
            and not botTarget:HasModifier('modifier_necrolyte_reapers_scythe')
            and not botTarget:HasModifier('modifier_skeleton_king_reincarnation_scepter_active')
            then
                local nInRangeAlly = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
                local nInRangeEnemy = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)

                if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
                and #nInRangeAlly >= #nInRangeEnemy
                then
                    return BOT_ACTION_DESIRE_HIGH, botTarget, 'unit'
                end
            end
        end

        if bRetreating
        and bot:GetActiveModeDesire() > 0.5
        then
            local nInRangeEnemy = Fu.GetNearbyHeroes(bot,nCastRange, true, BOT_MODE_NONE)
            for _, enemyHero in pairs(nInRangeEnemy)
            do
                if Fu.IsValidHero(enemyHero)
                and Fu.CanCastOnNonMagicImmune(enemyHero)
                and Fu.CanCastOnTargetAdvanced(enemyHero)
                and Fu.IsChasingTarget(enemyHero, bot)
                and not Fu.IsSuspiciousIllusion(enemyHero)
                and not Fu.IsDisabled(enemyHero)
                and not enemyHero:HasModifier('modifier_necrolyte_reapers_scythe')
                and not enemyHero:HasModifier('modifier_skeleton_king_reincarnation_scepter_active')
                then
                    local nInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
                    local nTargetInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)

                    if nInRangeAlly ~= nil and nTargetInRangeAlly ~= nil
                    and ((#nTargetInRangeAlly > #nInRangeAlly)
                        or bot:WasRecentlyDamagedByAnyHero(2))
                    then
                        return BOT_ACTION_DESIRE_HIGH, enemyHero, 'unit'
                    end
                end
            end
        end
    end

    -- Take Off
    if DevouredAbility:GetName() == 'harpy_scout_take_off'
    then
        if Fu.IsStuck(bot)
        then
            if DevouredAbility:GetToggleState() == false
            then
                return BOT_ACTION_DESIRE_HIGH
            else
                return BOT_ACTION_DESIRE_NONE
            end
        end

        if DevouredAbility:GetToggleState() == true
        then
            return BOT_ACTION_DESIRE_HIGH
        end
    end

    -- Chain Lightning
    if DevouredAbility:GetName() == 'harpy_storm_chain_lightning'
    then
        nCastRange = Fu.GetProperCastRange(false, bot, DevouredAbility:GetCastRange())
        nDamage = DevouredAbility:GetSpecialValueInt('initial_damage')
        local nJumpDist = DevouredAbility:GetSpecialValueInt('jump_range')

        local nEnemyHeroes = Fu.GetNearbyHeroes(bot,nCastRange, true, BOT_MODE_NONE)
        for _, enemyHero in pairs(nEnemyHeroes)
        do
            if Fu.IsValidHero(enemyHero)
            and Fu.CanCastOnNonMagicImmune(enemyHero)
            and Fu.CanCastOnTargetAdvanced(enemyHero)
            and Fu.CanKillTarget(enemyHero, nDamage, DAMAGE_TYPE_MAGICAL)
            and not Fu.IsSuspiciousIllusion(enemyHero)
            and not enemyHero:HasModifier('modifier_abaddon_borrowed_time')
            and not enemyHero:HasModifier('modifier_dazzle_shallow_grave')
            and not enemyHero:HasModifier('modifier_necrolyte_reapers_scythe')
            and not enemyHero:HasModifier('modifier_oracle_false_promise_timer')
            and not enemyHero:HasModifier('modifier_templar_assassin_refraction_absorb')
            then
                return BOT_ACTION_DESIRE_HIGH, enemyHero, 'unit'
            end
        end

        if bGoingOnSomeone
        then
            if Fu.IsValidTarget(botTarget)
            and Fu.CanCastOnNonMagicImmune(botTarget)
            and Fu.CanCastOnTargetAdvanced(botTarget)
            and Fu.IsInRange(bot, botTarget, nCastRange)
            and not Fu.IsSuspiciousIllusion(botTarget)
            and not Fu.IsDisabled(botTarget)
            and not botTarget:HasModifier('modifier_necrolyte_reapers_scythe')
            and not botTarget:HasModifier('modifier_templar_assassin_refraction_absorb')
            then
                local nInRangeAlly = Fu.GetNearbyHeroes(bot,1200, false, BOT_MODE_NONE)
                local nInRangeEnemy = Fu.GetNearbyHeroes(bot,1200, true, BOT_MODE_NONE)

                if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
                and #nInRangeAlly >= #nInRangeEnemy
                then
                    return BOT_ACTION_DESIRE_HIGH, botTarget, 'unit'
                end
            end
        end

        if bRetreating
        then
            local nInRangeEnemy = Fu.GetNearbyHeroes(bot,nCastRange, true, BOT_MODE_NONE)
            for _, enemyHero in pairs(nInRangeEnemy)
            do
                if Fu.IsValidHero(enemyHero)
                and Fu.CanCastOnNonMagicImmune(enemyHero)
                and Fu.IsChasingTarget(enemyHero, bot)
                and not Fu.IsSuspiciousIllusion(enemyHero)
                and not Fu.IsDisabled(enemyHero)
                then
                    local nInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
                    local nTargetInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)

                    if nInRangeAlly ~= nil and nTargetInRangeAlly ~= nil
                    and ((#nTargetInRangeAlly > #nInRangeAlly)
                        or bot:WasRecentlyDamagedByAnyHero(2))
                    then
                        return BOT_ACTION_DESIRE_HIGH, enemyHero, 'unit'
                    end
                end
            end
        end

        if Fu.IsFarming(bot)
        and Fu.GetManaAfter(DevouredAbility:GetManaCost()) * bot:GetMana() > Doom:GetManaCost() * 2
        then
            local nCreeps = bot:GetNearbyCreeps(1600, true)
            if nCreeps ~= nil
            and ((#nCreeps >= 3)
                or (#nCreeps >= 2 and nCreeps[1]:IsAncientCreep()))
            and bAttacking
            then
                for _, creep in pairs(nCreeps)
                do
                    if Fu.IsValid(creep)
                    and Fu.CanBeAttacked(creep)
                    then
                        local nCreepCountAround = Fu.GetNearbyAroundLocationUnitCount(true, false, nJumpDist, creep:GetLocation())
                        if nCreepCountAround >= 2
                        then
                            return BOT_ACTION_DESIRE_HIGH, creep, 'unit'
                        end
                    end
                end
            end
        end

        if Fu.IsDoingRoshan(bot)
        then
            -- Remove Spell Block
            if Fu.IsRoshan(botTarget)
            and Fu.CanCastOnNonMagicImmune(botTarget)
            and Fu.IsInRange(bot, botTarget, nCastRange)
            and bAttacking
            then
                return BOT_ACTION_DESIRE_HIGH, botTarget, 'unit'
            end
        end

        if Fu.IsDoingTormentor(bot)
        then
            if Fu.IsTormentor(botTarget)
            and Fu.IsInRange(bot, botTarget, nCastRange)
            and bAttacking
            then
                return BOT_ACTION_DESIRE_HIGH, botTarget, 'unit'
            end
        end
    end

    -- War Stomp
    if DevouredAbility:GetName() == 'centaur_khan_war_stomp'
    then
        nDamage = DevouredAbility:GetAbilityDamage()
        nRadius = DevouredAbility:GetSpecialValueInt('radius')

        local nEnemyHeroes = Fu.GetNearbyHeroes(bot,nRadius, true, BOT_MODE_NONE)
        for _, enemyHero in pairs(nEnemyHeroes)
        do
            if Fu.IsValidHero(enemyHero)
            and Fu.CanCastOnNonMagicImmune(enemyHero)
            and not Fu.IsSuspiciousIllusion(enemyHero)
            then
                if enemyHero:IsChanneling()
                then
                    return BOT_ACTION_DESIRE_HIGH, nil, ''
                end

                if Fu.CanKillTarget(enemyHero, nDamage, DAMAGE_TYPE_MAGICAL)
                and not enemyHero:HasModifier('modifier_abaddon_borrowed_time')
                and not enemyHero:HasModifier('modifier_dazzle_shallow_grave')
                and not enemyHero:HasModifier('modifier_necrolyte_reapers_scythe')
                and not enemyHero:HasModifier('modifier_oracle_false_promise_timer')
                and not enemyHero:HasModifier('modifier_skeleton_king_reincarnation_scepter_active')
                and not enemyHero:HasModifier('modifier_templar_assassin_refraction_absorb')
                then
                    return BOT_ACTION_DESIRE_HIGH, nil, ''
                end
            end
        end

        if bGoingOnSomeone
        then
            if Fu.IsValidTarget(botTarget)
            and Fu.CanCastOnNonMagicImmune(botTarget)
            and Fu.IsInRange(bot, botTarget, nRadius)
            and not Fu.IsSuspiciousIllusion(botTarget)
            and not Fu.IsDisabled(botTarget)
            and not botTarget:HasModifier('modifier_enigma_black_hole_pull')
            and not botTarget:HasModifier('modifier_faceless_void_chronosphere_freeze')
            and not botTarget:HasModifier('modifier_necrolyte_reapers_scythe')
            and not botTarget:HasModifier('modifier_skeleton_king_reincarnation_scepter_active')
            then
                local nInRangeAlly = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
                local nInRangeEnemy = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)

                if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
                and #nInRangeAlly >= #nInRangeEnemy
                then
                    return BOT_ACTION_DESIRE_HIGH, nil, ''
                end
            end
        end

        if bRetreating
        then
            local nInRangeAlly = Fu.GetNearbyHeroes(bot,1200, false, BOT_MODE_NONE)
            local nInRangeEnemy = Fu.GetNearbyHeroes(bot,1200, true, BOT_MODE_NONE)

            if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
            and Fu.IsValidHero(nInRangeEnemy[1])
            and Fu.CanCastOnNonMagicImmune(nInRangeEnemy[1])
            and Fu.IsInRange(bot, nInRangeEnemy[1], nRadius)
            and Fu.IsChasingTarget(nInRangeEnemy[1], bot)
            and not Fu.IsSuspiciousIllusion(nInRangeEnemy[1])
            and not Fu.IsDisabled(nInRangeEnemy[1])
            and not nInRangeEnemy[1]:HasModifier('modifier_necrolyte_reapers_scythe')
            then
                local nTargetInRangeAlly = Fu.GetNearbyHeroes(nInRangeEnemy[1], 1200, false, BOT_MODE_NONE)

                if nTargetInRangeAlly ~= nil
                and ((#nTargetInRangeAlly > #nInRangeAlly)
                    or (bot:WasRecentlyDamagedByAnyHero(2)))
                then
                    return BOT_ACTION_DESIRE_HIGH, nil, ''
                end
            end
        end

        if Fu.IsDoingRoshan(bot)
        then
            if Fu.IsRoshan(botTarget)
            and Fu.CanCastOnNonMagicImmune(botTarget)
            and Fu.IsInRange(bot, botTarget, nRadius)
            and bAttacking
            and not Fu.IsDisabled(botTarget)
            then
                return BOT_ACTION_DESIRE_HIGH, nil, ''
            end
        end

        if Fu.IsDoingTormentor(bot)
        then
            if Fu.IsTormentor(botTarget)
            and Fu.IsInRange(bot, botTarget, nRadius)
            and bAttacking
            then
                return BOT_ACTION_DESIRE_HIGH, nil, ''
            end
        end
    end

    -- Intimidate
    if DevouredAbility:GetName() == 'giant_wolf_intimidate'
    then
        nRadius = DevouredAbility:GetSpecialValueInt('radius')

        if bGoingOnSomeone
        then
            if Fu.IsValidTarget(botTarget)
            and Fu.IsInRange(bot, botTarget, nRadius)
            and not Fu.IsSuspiciousIllusion(botTarget)
            and not Fu.IsDisabled(botTarget)
            and not botTarget:HasModifier('modifier_necrolyte_reapers_scythe')
            then
                local nInRangeAlly = Fu.GetNearbyHeroes(bot,1200, false, BOT_MODE_NONE)
                local nInRangeEnemy = Fu.GetNearbyHeroes(bot,1200, true, BOT_MODE_NONE)

                if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
                and #nInRangeAlly >= #nInRangeEnemy
                then
                    return BOT_ACTION_DESIRE_HIGH, nil, ''
                end
            end
        end

        if bRetreating
        then
            local nInRangeAlly = Fu.GetNearbyHeroes(bot,1200, false, BOT_MODE_NONE)
            local nInRangeEnemy = Fu.GetNearbyHeroes(bot,1200, true, BOT_MODE_NONE)

            if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
            and Fu.IsValidHero(nInRangeEnemy[1])
            and Fu.IsInRange(bot, nInRangeEnemy[1], nRadius)
            and Fu.IsChasingTarget(nInRangeEnemy[1], bot)
            and Fu.IsAttacking(nInRangeEnemy[1])
            and not Fu.IsSuspiciousIllusion(nInRangeEnemy[1])
            and not Fu.IsDisabled(nInRangeEnemy[1])
            and not nInRangeEnemy[1]:HasModifier('modifier_necrolyte_reapers_scythe')
            then
                local nTargetInRangeAlly = Fu.GetNearbyHeroes(nInRangeEnemy[1], 1200, false, BOT_MODE_NONE)

                if nTargetInRangeAlly ~= nil
                and ((#nTargetInRangeAlly > #nInRangeAlly)
                    or (bot:WasRecentlyDamagedByAnyHero(1.5)))
                then
                    return BOT_ACTION_DESIRE_HIGH, nil, ''
                end
            end
        end

        if Fu.IsDoingRoshan(bot)
        then
            if Fu.IsRoshan(botTarget)
            and Fu.IsInRange(bot, botTarget, nRadius)
            and bAttacking
            and not Fu.IsDisabled(botTarget)
            then
                return BOT_ACTION_DESIRE_HIGH, nil, ''
            end
        end

        if Fu.IsDoingTormentor(bot)
        then
            if Fu.IsTormentor(botTarget)
            and Fu.IsInRange(bot, botTarget, nRadius)
            and bAttacking
            then
                return BOT_ACTION_DESIRE_HIGH, nil, ''
            end
        end
    end

    -- Purge
    if DevouredAbility:GetName() == 'satyr_trickster_purge'
    then
        nCastRange = Fu.GetProperCastRange(false, bot, DevouredAbility:GetCastRange())

        if not bot:IsMagicImmune()
		and not bot:IsInvulnerable()
        then
            if Fu.IsDisabled(bot)
            or bot:HasModifier('modifier_bounty_hunter_track')
            -- more here...
            then
                return BOT_ACTION_DESIRE_HIGH, bot, 'unit'
            end
        end

        local nAllyHeroes = Fu.GetNearbyHeroes(bot,nCastRange, false, BOT_MODE_NONE)
        for _, allyHero in pairs(nAllyHeroes)
        do
            if Fu.IsValidHero(allyHero)
            and not allyHero:IsMagicImmune()
            and not allyHero:IsInvulnerable()
            and not Fu.IsSuspiciousIllusion(allyHero)
            then
                if Fu.IsDisabled(allyHero)
                or allyHero:HasModifier('modifier_bounty_hunter_track')
                -- more here...
                then
                    return BOT_ACTION_DESIRE_HIGH, bot, 'unit'
                end
                return BOT_ACTION_DESIRE_HIGH, allyHero, 'unit'
            end
        end

        local nEnemyHeroes = Fu.GetNearbyHeroes(bot,nCastRange, true, BOT_MODE_NONE)
        for _, enemyHero in pairs(nEnemyHeroes)
        do
            if Fu.IsValidHero(enemyHero)
            and not Fu.IsDisabled(enemyHero)
            and not enemyHero:IsMagicImmune()
            and not enemyHero:IsInvulnerable()
            and not Fu.IsSuspiciousIllusion(enemyHero)
            then
                if enemyHero:HasModifier('modifier_item_satanic_unholy')
                or enemyHero:HasModifier('modifier_rune_doubledamage')
                -- more here...
                then
                    return BOT_ACTION_DESIRE_HIGH, enemyHero, 'unit'
                end
            end
        end

        if bGoingOnSomeone
        then
            if Fu.IsValidTarget(botTarget)
            and Fu.CanCastOnNonMagicImmune(botTarget)
            and Fu.CanCastOnTargetAdvanced(botTarget)
            and Fu.IsInRange(bot, botTarget, nCastRange)
            and Fu.IsChasingTarget(bot, botTarget)
            and botTarget:GetCurrentMovementSpeed() > bot:GetCurrentMovementSpeed()
            and not Fu.IsSuspiciousIllusion(botTarget)
            and not Fu.IsDisabled(botTarget)
            and not botTarget:HasModifier('modifier_necrolyte_reapers_scythe')
            then
                local nInRangeAlly = Fu.GetNearbyHeroes(bot,1200, false, BOT_MODE_NONE)
                local nInRangeEnemy = Fu.GetNearbyHeroes(bot,1200, true, BOT_MODE_NONE)

                if nInRangeAlly ~= nil and nInRangeEnemy ~= nil
                and #nInRangeAlly >= #nInRangeEnemy
                then
                    return BOT_ACTION_DESIRE_HIGH, botTarget, 'unit'
                end
            end
        end

        if bRetreating
        then
            local nInRangeEnemy = Fu.GetNearbyHeroes(bot,nCastRange, true, BOT_MODE_NONE)
            for _, enemyHero in pairs(nInRangeEnemy)
            do
                if Fu.IsValidHero(enemyHero)
                and Fu.CanCastOnNonMagicImmune(enemyHero)
                and Fu.CanCastOnTargetAdvanced(enemyHero)
                and Fu.IsChasingTarget(enemyHero, bot)
                and not Fu.IsSuspiciousIllusion(enemyHero)
                and not Fu.IsDisabled(enemyHero)
                then
                    local nInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, true, BOT_MODE_NONE)
                    local nTargetInRangeAlly = Fu.GetNearbyHeroes(enemyHero, 1200, false, BOT_MODE_NONE)

                    if nInRangeAlly ~= nil and nTargetInRangeAlly ~= nil
                    and ((#nTargetInRangeAlly > #nInRangeAlly)
                        or bot:WasRecentlyDamagedByAnyHero(2))
                    and enemyHero:GetCurrentMovementSpeed() > bot:GetCurrentMovementSpeed()
                    then
                        return BOT_ACTION_DESIRE_HIGH, enemyHero, 'unit'
                    end
                end
            end
        end
    end

    -- -- Mana Burn
    -- if DevouredAbility:GetName() == 'satyr_soulstealer_mana_burn'
    -- -- Shock Wave
    -- if DevouredAbility:GetName() == 'satyr_hellcaller_shockwave'

    return BOT_ACTION_DESIRE_HIGH, nil, ''
end

function X.GetRangedOrSiegeCreep(nCreeps, lvl)
	for _, creep in pairs(nCreeps)
	do
		if Fu.IsValid(creep)
        and Fu.CanBeAttacked(creep)
        and creep:GetLevel() <= lvl
        and (Fu.IsKeyWordUnit('siege', creep) or Fu.IsKeyWordUnit('ranged', creep))
        and not Fu.IsRoshan(creep)
        and not Fu.IsTormentor(creep)
		then
			return creep
		end
	end

	return nil
end

return X