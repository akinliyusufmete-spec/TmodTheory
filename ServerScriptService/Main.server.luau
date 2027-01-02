--[[
	Main (Script, ServerScriptService.Main)

	Server bootstrap — SHARED by the solo place AND the dedicated Multiplayer
	match place (both Rojo projects map this same file). It lives OUTSIDE the
	BaldiGame module folder on purpose: that folder is now pure ModuleScripts, so
	each place's project can share the whole engine by $path-ing BaldiGame while
	supplying its OWN auto-running bootstrap. (If the bootstrap lived inside
	BaldiGame, every place that shared the folder would also run it.)

	Builds the shared context table and initializes every system in dependency
	order:
	  prepare -> config/assets -> remotes -> map -> NPCs -> economy/detention/
	  notebooks/exit -> GameManager (last) -> MatchServer -> HubTravel

	Features that are switched off (multiplayer, the maze mode, Chain and Beans)
	aren't loaded at all: see ServerFeatures.

	Same build, two behaviors at runtime: on a normal/public server it runs the
	solo game; on a reserved server (the match place, launched by the Hub)
	MatchServer detects it and runs the synchronized multiplayer match.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

local shared = ReplicatedStorage:WaitForChild("BaldiShared")
local GameConfig = require(shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local AssetConfig = require(shared:WaitForChild("Config"):WaitForChild("AssetConfig"))

-- the shared engine: a sibling folder of this bootstrap (was script.Parent when
-- this Script lived inside BaldiGame; now resolve it by name)
local engine = script.Parent:WaitForChild("BaldiGame")

-- lift the screens out of their StarterGui folders and drop editor-only content;
-- before anything else, so the first player already gets the finished StarterGui
require(engine.Core.PrepareServer).run()

local ServerFeatures = require(engine.Core.ServerFeatures)
local isMatchServer = ServerFeatures.isMatchServer(GameConfig)
local usesChain = ServerFeatures.needsNpc(GameConfig, "Chain")
local usesBeans = ServerFeatures.needsNpc(GameConfig, "Beans")
-- the client's Main reads these to skip the two minigames that go with them
ReplicatedStorage:SetAttribute("UsesChain", usesChain)
ReplicatedStorage:SetAttribute("UsesBeans", usesBeans)
for screenName, used in pairs({ ChainShackleGui = usesChain, BeansGumGui = usesBeans }) do
	local screen = StarterGui:FindFirstChild(screenName)
	if screen and not used then
		screen:Destroy()
	end
end

-- Core
local RemoteSetup = require(engine.Core.RemoteSetup)
local PlayerProfiles = require(engine.Core.PlayerProfiles)
local GameManager = require(engine.Core.GameManager)
local Badges = require(engine.Core.Badges)
-- Map
local MapResolver = require(engine.Map.MapResolver)
local DoorService = require(engine.Map.DoorService)
local ExitDoorManager = require(engine.Map.ExitDoorManager)
-- Npcs
local VoicelineService = require(engine.Npcs.VoicelineService)
local DetentionSystem = require(engine.Npcs.DetentionSystem)
local ChatReviveAI = require(engine.Npcs.ChatReviveAI)
local LpAI = require(engine.Npcs.LpAI)
local FrostyAI = require(engine.Npcs.FrostyAI)
local SilverAI = require(engine.Npcs.SilverAI)
local SweeperAI = require(engine.Npcs.SweeperAI)
local GuyAI = require(engine.Npcs.GuyAI)
-- Items
local ItemEconomy = require(engine.Items.ItemEconomy)
local HeldItems = require(engine.Items.HeldItems)
local NotebookSpawner = require(engine.Items.NotebookSpawner)
local AvatarAccessories = require(engine.Items.AvatarAccessories)
-- Modifiers
local ModifierService = require(engine.Modifiers.ModifierService)

local ctx = {
	config = GameConfig,
	assets = AssetConfig, -- your image/sound ids (NPC sounds read these)
	remotes = nil, -- RemoteSetup
	map = nil, -- MapResolver (your BaldiMap, or the placeholder school)
	npcs = {}, -- ChatReviveAI / LpAI / FrostyAI register themselves
	manager = nil, -- GameManager
	economy = nil, -- ItemEconomy
	heldItems = nil, -- HeldItems (slot 1 shown in the player's hand)
	detention = nil, -- DetentionSystem
	notebookSpawner = nil, -- NotebookSpawner
	exitDoor = nil, -- ExitDoorManager
	voicelines = nil, -- VoicelineService (NPC lines from CharacterConfig)
	modifiers = nil, -- ModifierService (the run's modifiers; nil-safe everywhere)
	accessories = nil, -- AvatarAccessories (wears equipped shop accessories)
}

RemoteSetup.init(ctx)
VoicelineService.init(ctx) -- before the NPCs, which talk through it
MapResolver.resolve(ctx)
DoorService.init(ctx) -- syncs tagged doors' CanQuery to their "Open" attribute (sight blocking)
if ServerFeatures.needsMaze(GameConfig) then
	require(engine.Multiplayer.MazeArena).init(ctx) -- the Multiplied arena (built lazily on first use)
end
if isMatchServer or workspace:FindFirstChild(GameConfig.MATCH.MAP_NAME) then
	-- the big multiplayer map (parked in ServerStorage until a match)
	require(engine.Multiplayer.MatchMap).init(ctx)
end
PlayerProfiles.init(ctx) -- persistence: wins, unlocks, times, binds
AvatarAccessories.init(ctx) -- wears equipped shop accessories (reads ctx.profiles)

-- Give the navmesh a moment to bake over freshly generated geometry
-- before the first paths are computed (paths fail gracefully anyway).
task.wait(1)

DetentionSystem.init(ctx) -- before LpAI/SilverAI, which read ctx.detention

ChatReviveAI.init(ctx)
LpAI.init(ctx)
FrostyAI.init(ctx)
SilverAI.init(ctx)
SweeperAI.init(ctx) -- Guidelines + Sai
GuyAI.init(ctx) -- the mimic
-- Chain (the shackler) and Beans (the gum-spitter) are only in the multiplayer
-- match: a server that can't play it doesn't spawn them
if usesChain then
	require(engine.Npcs.ChainAI).init(ctx)
end
if usesBeans then
	require(engine.Npcs.BeansAI).init(ctx)
end

HeldItems.init(ctx) -- the item in your hand (third person); before ItemEconomy, which drives it
ItemEconomy.init(ctx)
NotebookSpawner.init(ctx)
ModifierService.init(ctx) -- after the NPCs/economy its features hook into; before GameManager drives it
ExitDoorManager.init(ctx)
GameManager.init(ctx)
if isMatchServer then
	require(engine.Multiplayer.MatchServer).init(ctx) -- after GameManager: seats a Hub-launched party (synced start)
end
if GameConfig.MULTIPLAYER_ENABLED ~= false then
	require(engine.Multiplayer.HubTravel).init(ctx) -- the menu's MULTIPLAYER button: teleport solo players to the Hub
end
Badges.init(ctx) -- awards the badges (GameConfig.BADGES); last, it reads profiles + the round


