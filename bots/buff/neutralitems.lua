if NeutralItems == nil
then
    NeutralItems = {}
end

local DOTA_ITEM_NEUTRAL_SLOT = 16

-- Derive tier lists from FretBots/SettingsNeutralItemTable (single source of truth).
-- No more maintaining two separate item lists.
local ok, settingsTable = pcall(require, 'bots.fretbots.settingsneutralitemtable')
if not ok then settingsTable = {} end
-- SettingsNeutralItemTable returns { items = {...}, enhancements = {...} }.
-- Fall back to treating the value itself as the item list for older layouts.
local neutralItemList = (settingsTable and settingsTable.items) or settingsTable or {}

local function ExtractTierNames(tier)
    local names = {}
    for _, item in ipairs(neutralItemList) do
        if item.tier == tier then
            table.insert(names, item.name)
        end
    end
    return names
end

-- 7.42: 4 neutral tiers. Default unlock times (minutes): 0 / 15 / 30 / 50, turbo halves them.
local TIER_TIMES = { 0, 15, 30, 50 }
local TierNeutralItems = {}
local isTierDone = {}
for tier = 1, #TIER_TIMES do
    TierNeutralItems[tier] = ExtractTierNames(tier)
    isTierDone[tier] = false
end

local enhancementList = (settingsTable and settingsTable.enhancements) or {}

function NeutralItems:GetRandomEnhanByTier(tier, hero)
    local filtered = {}
    local attr = nil
    if hero ~= nil and hero.GetPrimaryAttribute ~= nil then attr = hero:GetPrimaryAttribute() end
    if settingsTable and settingsTable.GetEnhancementsFor then
        filtered = settingsTable.GetEnhancementsFor(tier, attr)
    else
        for _, enh in ipairs(enhancementList) do
            if enh.tier == tier then
                table.insert(filtered, enh)
            end
        end
    end

    if #filtered == 0 then
        return nil  -- No enhancement found for this tier
    end

    -- Return a random enhancement from the filtered list.
    return filtered[math.random(#filtered)]
end


-- Just give out random for now.
-- Will work out a decent algorithm later to better assign suitable items.
function NeutralItems.GiveNeutralItems(TeamRadiant, TeamDire)
    local isTurboMode = Helper.IsTurboMode()
    local now = Helper.DotaTime()

    for tier = 1, #TIER_TIMES do
        local unlock = TIER_TIMES[tier] * 60
        if isTurboMode then unlock = unlock / 2 end
        if now >= unlock and not isTierDone[tier] then
            local items = TierNeutralItems[tier]
            if #items > 0 then
                GameRules:SendCustomMessage('Bots receiving Tier '..tier..' Neutral Items...', 0, 0)
                local replace = tier > 1 and isTierDone[tier - 1]
                for _, h in pairs(TeamRadiant) do
                    NeutralItems.GiveItem(items[RandomInt(1, #items)], h, replace, tier)
                end
                for _, h in pairs(TeamDire) do
                    NeutralItems.GiveItem(items[RandomInt(1, #items)], h, replace, tier)
                end
            end
            isTierDone[tier] = true
        end
    end
end

function NeutralItems.GiveItem(itemName, hero, isTierDone, nTier)
    if itemName == nil then
        log('[Buff][NeutralItems] tier %s: nil itemName (empty tier list?)', tostring(nTier))
        return
    end
    NeutralItems:RemoveEnhan(hero)
    if hero:HasRoomForItem(itemName, true, true)
    then
        local item = CreateItem(itemName, hero, hero)
        if item == nil then
            log('[Buff][NeutralItems] tier %s: CreateItem("%s") returned nil -- invalid/renamed in this patch', tostring(nTier), tostring(itemName))
            return
        end
        item:SetPurchaseTime(0)

        if NeutralItems.HasNeutralItem(hero)
        and isTierDone
        then
            hero:RemoveItem(hero:GetItemInSlot(DOTA_ITEM_NEUTRAL_SLOT))
            NeutralItems:RemoveEnhan(hero)
            hero:AddItem(item)
        else
            hero:AddItem(item)
        end
        local enhancement = NeutralItems:GetRandomEnhanByTier(nTier, hero)
        if enhancement then
            local enha = CreateItem(enhancement.name, hero, hero)
            if enha == nil then
                log('[Buff][NeutralItems] tier %s: CreateItem enhancement "%s" returned nil', tostring(nTier), tostring(enhancement.name))
            else
                enha:SetPurchaseTime(0)
                if (enhancement.level or 1) > 1 then enha:SetLevel(enhancement.level) end
                hero:AddItem(enha)
            end
        end
    end
end

function NeutralItems:RemoveEnhan(unit)
	for idx = 1, 20 do
		local currentItem = unit:GetItemInSlot(idx)
		if currentItem ~= nil then
			if string.find(currentItem:GetName(), "item_enhancement") then
				unit:RemoveItem(currentItem)
				-- return
			end
		end
	end
end

function NeutralItems.HasNeutralItem(hero)
    if not hero then
        return false
    end

    local item = hero:GetItemInSlot(DOTA_ITEM_NEUTRAL_SLOT)
    if item then
        return true
    end

    return false
end

return NeutralItems