--[[
	ServerFeatures (ModuleScript, ServerScriptService.BaldiGame.Core.ServerFeatures)

	Answers "does this server need it?" for the features that can be switched
	off, so Main only loads the ones in use. Everything follows GameConfig:
	turn a feature on there and it loads again.
]]

local RunService = game:GetService("RunService")

local ServerFeatures = {}

-- A reserved server launched from the Hub, or a Studio playtest with
-- GameConfig.MATCH.STUDIO_TEST on.
function ServerFeatures.isMatchServer(config)
	if RunService:IsStudio() then
		return config.MATCH ~= nil and config.MATCH.STUDIO_TEST == true
	end
	return game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0
end

-- Can a round of this mode start here? (the same rules GameManager applies)
local function canPlay(config, mode)
	if mode.USES_MATCHMAP then
		return ServerFeatures.isMatchServer(config)
	end
	return not mode.CLOSED
end

-- Is this character in the cast of any mode that can be played here?
function ServerFeatures.needsNpc(config, name)
	for _, mode in pairs(config.MODES) do
		if mode.NPCS and mode.NPCS[name] and canPlay(config, mode) then
			return true
		end
	end
	return false
end

-- Is any mode played in the generated maze open?
function ServerFeatures.needsMaze(config)
	for _, mode in pairs(config.MODES) do
		if mode.USES_MAZE and canPlay(config, mode) then
			return true
		end
	end
	return false
end

return ServerFeatures
