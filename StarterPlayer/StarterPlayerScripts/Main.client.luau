--[[
	Main (LocalScript, StarterPlayerScripts.Main) — the SOLO client bootstrap.

	Lives OUTSIDE the BaldiClient controller folder so each place's Rojo project
	can share every controller ModuleScript while supplying its own auto-running
	client. The dedicated Multiplayer place uses match-src/.../MatchMain.client
	instead of this one (loading screen, no main menu).

	Waits for the shared config + remotes, then initializes every controller in
	dependency order: sound/input first, HUD next, then everything that draws on
	it, and the menu last since it orchestrates all of them.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

-- Guard: never let a duplicate/stale client bootstrap double-init the
-- controllers — that would create TWO of every minigame + menu (stateful ones
-- desync: "2 bars", "no progress", a second escape screen behind the first).
local _pg = Players.LocalPlayer:WaitForChild("PlayerGui")
if _pg:FindFirstChild("BaldiClientLoaded") then
	return
end
do
	local marker = Instance.new("BoolValue")
	marker.Name = "BaldiClientLoaded"
	marker.Parent = _pg
end

local shared = ReplicatedStorage:WaitForChild("BaldiShared")
local config = require(shared:WaitForChild("Config"):WaitForChild("GameConfig"))
local assets = require(shared:WaitForChild("Config"):WaitForChild("AssetConfig"))

local remotesFolder = ReplicatedStorage:WaitForChild(config.REMOTES_FOLDER)
local remotes = {}
for _, name in ipairs(config.REMOTE_NAMES) do
	remotes[name] = remotesFolder:WaitForChild(name)
end

local ctx = {
	player = Players.LocalPlayer,
	config = config,
	assets = assets, -- your image/sound ids from AssetConfig
	remotes = remotes,
	controllers = {},
}

-- the shared controllers: a sibling folder of this bootstrap
local BaldiClient = script.Parent:WaitForChild("BaldiClient")

-- Folder.Module inside BaldiClient; controllers are registered by module name.
-- UiFx first: every controller below drives a StarterGui screen through it
local INIT_ORDER = {
	"Core.UiFx",
	"Core.SoundController",
	"Core.InputHandler",
	"Core.DeviceUi", -- sizes every screen for this device (+ gamepad menus); before anything animates
	"Effects.NpcAnimatorClient",
	"Items.CosmeticState",
	"Items.ChainManager", -- swinging chains on every ChainAnchor (shop accessories)
	"Items.NotebookSkinner",
	"Hud.HudController",
	"Hud.StaminaController",
	"Items.ItemUseClient",
	"Items.HeldItemClient", -- the 3D item in your hands (first-person viewmodel + arm pose); after ItemUseClient
	"Hud.VendingMachineUI",
	"Hud.DetentionOverlay",
	"Hud.FrostyVignette",
	"Minigames.SilverMinigame",
	"Minigames.ChainMinigame",
	"Minigames.BeansGumClient",
	"Minigames.NotebookMinigame",
	"Minigames.SequenceMinigame",
	"Minigames.MathMinigame",
	"Minigames.MemoryMinigame",
	"Effects.ChaseTension",
	"Effects.GuyRevealFlash",
	"Hud.VoicelineController", -- NPC subtitles (HyperText); after NpcAnimatorClient for line emotes
	"Modifiers.ModifierClient", -- in-run modifier effects (camera passes, PostEffects); after the HUD/stamina it touches
	"Hud.KeystrokesController",
	"Menu.ModifierMenuController", -- the pre-run modifier panel; MenuController's Play opens it
	"Menu.MenuController",
}

-- Minigames of characters that aren't on every server: the server's Main sets
-- these attributes before it creates the remotes awaited above
local NEEDS = { ChainMinigame = "UsesChain", BeansGumClient = "UsesBeans" }

for _, path in ipairs(INIT_ORDER) do
	local folderName, moduleName = string.match(path, "^(%w+)%.(%w+)$")
	local need = NEEDS[moduleName]
	if not need or ReplicatedStorage:GetAttribute(need) ~= false then
		local module = require(BaldiClient:WaitForChild(folderName):WaitForChild(moduleName))
		ctx.controllers[moduleName] = module.init(ctx)
	end
end

print("[Tmod] Client ready.")
