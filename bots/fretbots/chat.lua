local json = require('bots.ts_libs.utils.json')
local Version = require 'bots.funclib.systems.version'
local Utils = require 'bots.funclib.systems.utils'
local teamNames = require 'bots.funclib.data.team_names'
local Localization = require 'bots/funclib/systems/localization'
require 'bots.fretbots.utilities'
require 'bots.fretbots.timers'

local Chat = { }

local recordedMessages = {}
local maxpromptsLength = 3
local countErrorMsg = 0
local chatUpdateTimerName = "chatUpdate"
local chatVersionDetermineTime = -45

function Chat:SendMessageToBackend(inputText, playerInfo)
    local inputContent
    if playerInfo ~= nil then
        inputContent = {player = playerInfo, said = inputText}
    end
    local inputData = ConstructChatBotRequest(json.encode(inputContent))
    Chat:SendHttpRequest('chat', inputData)
end

-- OHA v2: all network traffic removed.
-- Upstream POSTed player names, Steam IDs, difficulty and chat to an external server here
-- (game start / end / AI chat replies), and the reply could cap the allowed difficulty.
-- v2 never sends anything; callbacks are simply never invoked.
function Chat:SendHttpRequest(api, inputData, callback)
    return nil
end

function Chat.StartCallback(resJsonObj)
	if resJsonObj.updates_behind and resJsonObj.updates_behind > 0 then
        log('Script is out of date.')
        Timers:CreateTimer(chatUpdateTimerName, {endTime = 1, callback = Chat['NotifyUpdate']} )
    end
end

function Chat:NotifyUpdate()
	local gameTime = Utilities:GetAbsoluteTime()
	if GameRules:State_Get() == DOTA_GAMERULES_STATE_PRE_GAME and gameTime > chatVersionDetermineTime then
        Utilities:Print(Localization.Get('newer_version'), MSG_WARNING)
		Timers:RemoveTimer(chatUpdateTimerName)
        return nil
    end
	return 1
end

local function getFormattedGameTime()
    local gameTime = Utilities:GetTime()
    local minutes = math.floor(gameTime / 60)
    local seconds = math.floor(gameTime % 60)
    return string.format("%dm:%ds", minutes, seconds)
end

function ConstructChatBotRequest(inputContent)
    local contentStruct = {
        all_heroes_in_game = Utilities:HeroStatsInGame(AllUnits),
        current_game_time = getFormattedGameTime(),
        locale_language_code = Localization.GetLocale(),
    }
    table.insert(recordedMessages, 1, { role = "user", content = json.encode(contentStruct)})
    table.insert(recordedMessages, { role = "user", content = inputContent })

    -- Initialize data table
    local data = { prompts = {}, version = Version.number, scriptID = Utils.ScriptID, nameSuffix = teamNames.defaultPostfix }

    -- Copy global messages into data.prompts
    for _, message in ipairs(recordedMessages) do
        table.insert(data.prompts, message)
    end

    if #data.prompts > maxpromptsLength then
        for i = 1, #data.prompts - maxpromptsLength - 1 do
            table.remove(data.prompts, 2)
        end
    end

    return data
end

local function getRandomBot()
    local val
	for team = 2, 3 do
    local temp = math.random(1, #AllBots[team])
    for idx, value in pairs(AllBots[team]) do
        val = value
        if idx == temp then
            return value
        end
    end
    end
    return val
end

local function splitHeroNameFromMessage(message)
    local hero_pattern = "(npc_dota_hero_[%w_]+)" 
    local before_hero, hero_name, _ = message:match("^(.-)(" .. hero_pattern .. ")(.*)$")
    if before_hero and hero_name then
        return before_hero, hero_name
    else
        return message, nil  -- If no hero name is found, return the original message and nil
    end
end

function Chat:HandleFailMessage(message, isBotSay)
    -- log("API Failure: " .. message)
    countErrorMsg = countErrorMsg + 1
    if countErrorMsg <= 3 then
        if isBotSay then
            local aBot = getRandomBot()
            if aBot ~= nil then
                Say(aBot, message, false)
            end
        else
            Utilities:Print(message, MSG_WARNING)
        end
    else
        log("[ERROR] Cannot get valid repsonse from Chat server. Hide the errors to avoid spams.")
    end
    if countErrorMsg >= 6 then
        -- Reset count every 5 times so users can get re-notified about the error.
        countErrorMsg = 0
    end
end

function Chat:HandleResponseMessage(inputText, message)
    -- log("API Response: " .. message)
    local foundBot = false
    local aiText, heroHame = splitHeroNameFromMessage(message)
    if heroHame then
        for team = 2, 3 do
            for _, bot in ipairs(AllBots[team]) do
                if bot.stats.isBot and bot.stats.internalName == heroHame then
                    Say(bot, aiText, false)
                    foundBot = true
                end
            end
        end
    end
    if not foundBot then
        local aBot = getRandomBot()
        if aBot ~= nil then
            Say(aBot, aiText, false)
        end
    end
    if not heroHame then
        return
    end
    table.insert(recordedMessages, { role = "assistant", content = message })
end

return Chat