--[[ OHA v2 fork of Open Hyper AI (based on upstream 0.7.41 - 2026/04/16) ]]
local Build = require((GetScriptDirectory and GetScriptDirectory() or 'bots')..'/funclib/systems/build')
local ____exports = {}
____exports.number = "0.7.42a-v2 - 2026/12/19"
____exports.recentChangeLogs = {"OHA v2: patch 7.42a, human reaction times, team play, wards, gentle FretBots low difficulty"}
-- the one line shown in chat at the start of a match
____exports.intro = 'Open Hyper AI v2 (build '..Build.build..'), based on Open Hyper AI by forest0xia'
return ____exports
