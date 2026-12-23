-- Dependencies
 -- global debug flag
require 'bots.fretbots.debug'
 -- Other Flags
require 'bots.fretbots.flags'
 -- Utilities
require 'bots.fretbots.utilities'
-- DataTables
require 'bots.fretbots.datatables'

-- local debug flag
local thisDebug = false;
local isDebug = Debug.IsDebug() and thisDebug;
GameState = nil

-- Other local variables
-- the expectation for the building table is that we'll poll OnEntityKilled
-- for the building name, and if we find it, add this many points to the
-- team that killed it (well, not actually, since they could be denied.
-- The other team, anyway).  As such, there is no need for these to be
-- named, we'll just iterate ipairs over the whole table in OnEntityKilled.
local radiantBuildings 	= require('bots.fretbots.radiantbuildings')
local direBuildings		= require('bots.fretbots.direbuildings')
local RADIANT			= 2
local DIRE				= 3

-- For now we'll just calculate this internally and apply it in the bonus methods.
-- Later on we'll consider making it more granular.
-- Yes, I am getting lazier over time.
local throttle 			= 0
local botLead			= 0
-- This determines when we want to start throttling the bots
-- (They are this far ahead)
local throttleThreshold	= 10
-- throttle value is (Max - Lead) / (Max - Threshold)
local throttleMax		= 20

-- Instantiate ourself
if GameState == nil then
	GameState = {}
end

-- Updates the game state.  This is to be called from OnEntityKilled(),
-- but it checks for IsTower and IsVictim, so we know we're getting a
-- building.  Still, safe to check.
function GameState:Update(building)
	-- Drop out if the other method was an idiot
	if not building:IsTower() and not building:IsBuilding() then
		return
	end
	if building:GetClassname() == "npc_dota_fort" then
		Utilities.LosingTeam = building:GetTeamNumber()
	end
	-- get team
	local team = building:GetTeam()
	local name = building:GetName()
	local msg = name..' destroyed: bot lead is '
	-- Compare for the right team
	if team == RADIANT then
		for _, comparison in ipairs(radiantBuildings) do
			if comparison.name == building:GetName() then
				GameState:IncrementBotLead(comparison.value, team)
			end
		end
	elseif team == DIRE then
		for _, comparison in ipairs(direBuildings) do
			if comparison.name == building:GetName() then
				GameState:IncrementBotLead(comparison.value, team)
			end
		end
	end
	msg = msg..botLead
	Debug:Print(msg)
end

-- Returns the current throttle value (making its global accessability moot!)
-- or nil if Throttle is <= 0
-- Also returns the team to which the throttle applies
function GameState:GetThrottle()
	if BotTeam == 0 then return nil end
	-- if not above threshold, return nil
	if botLead <= throttleThreshold then return nil end
	-- else return the throttle
	throttle = (throttleMax - botLead) / (throttleMax - throttleThreshold)
	-- sanity check!
	if throttle < 0 then
		throttle = 0
	elseif throttle > 1 then
		throttle = 1
	end
	-- OHA v2: the building lead alone used to cut every bonus to zero for the rest of the game (all T1 + T2
	-- + one high ground lane = 18 of 20 points), even when the humans had long caught up in farm. The bots
	-- then fell off a cliff late. Only throttle while the bots are also ahead in net worth: full bonuses up
	-- to a 5% net worth lead, none from a 30% lead.
	-- (Customize.Scaling = 'previous' / 'original': buildings only, like before)
	local bNetWorthAware = Settings == nil or Settings.scalingPreset == nil or Settings.scalingPreset == 'current'
	local okNW, nBot, nHuman = false, nil, nil
	if bNetWorthAware then
		okNW, nBot, nHuman = pcall(function()
			return DataTables:GetTeamNetWorth(BotTeam), DataTables:GetTeamNetWorth(HumanTeam)
		end)
	end
	if okNW and nHuman ~= nil and nHuman > 0 then
		local ratio = nBot / nHuman
		local netWorthThrottle = 1 - (ratio - 1.05) / 0.25
		if netWorthThrottle < 0 then netWorthThrottle = 0 elseif netWorthThrottle > 1 then netWorthThrottle = 1 end
		if netWorthThrottle > throttle then throttle = netWorthThrottle end
	end
	if throttle >= 1 then return nil end
	return throttle, BotTeam
end

-- Increments the botLead variable based on points and the team that scored them
-- Note that the team here is the owner of the dead building, so logic is inverted
function GameState:IncrementBotLead(points, team)
	if BotTeam == 0 then return end
	if team ~= BotTeam then
		botLead = botLead + points
	else
		botLead = botLead - points
	end
end


