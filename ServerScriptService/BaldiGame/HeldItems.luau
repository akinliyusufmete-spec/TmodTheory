--[[
	HeldItems (ModuleScript, ServerScriptService.BaldiGame.HeldItems)

	The THIRD-PERSON half of holding items: whatever is in a player's slot 1
	is welded into their right hand as a 3D model (named "HeldItem" under the
	character), so other players see what you're holding. ItemEconomy calls
	update() every time a player's inventory changes.

	Only while the player is in a live round. The arm pose (arm out in front, like holding a tool) is played by the
	owning client (HeldItemClient) with GameConfig.HELD_ITEMS.HOLD_ANIMATION;
	animations the client plays on its own character replicate to everyone.

	The first-person view (the item in front of the camera, with bob, sway and
	use motions) is entirely client-side: HeldItemClient.

	Models come from ReplicatedStorage.BaldiShared.HeldItemModels (your model
	in BaldiAssets/HeldItems or BaldiAssets/Items, else a placeholder tinted
	with the player's equipped skin).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("BaldiShared")
local HeldItemModels = require(shared:WaitForChild("HeldItemModels"))
local Cosmetics = require(shared:WaitForChild("Cosmetics"))

local HeldItems = {}

local MODEL_NAME = "HeldItem"

local function cfgFrame(list)
	if type(list) ~= "table" then
		return CFrame.new()
	end
	return CFrame.new(list[1] or 0, list[2] or 0, list[3] or 0)
		* CFrame.Angles(math.rad(list[4] or 0), math.rad(list[5] or 0), math.rad(list[6] or 0))
end

function HeldItems.init(ctx)
	local self = {}
	local config = ctx.config
	local heldCfg = config.HELD_ITEMS or {}
	local current = {} -- [player] = itemId or nil
	local version = {} -- [player] = n, so a stale async build never wins

	-- the player's equipped skin for an item (color + image)
	local function lookFor(player, itemId)
		local profiles = ctx.profiles
		if not profiles then
			return {}
		end
		local ok, profile = pcall(profiles.get, player)
		if not ok or type(profile) ~= "table" then
			return {}
		end
		return {
			color = Cosmetics.colorFor(itemId, profile.equippedCosmetics, profile.ownedCosmetics),
			image = Cosmetics.imageFor(itemId, profile.equippedCosmetics, profile.ownedCosmetics),
		}
	end

	local function clear(character)
		if not character then
			return
		end
		local old = character:FindFirstChild(MODEL_NAME)
		while old do
			old:Destroy()
			old = character:FindFirstChild(MODEL_NAME)
		end
	end

	local function rightHand(character)
		return character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
	end

	local function attach(player, itemId, look)
		local character = player.Character
		if not character then
			return
		end
		clear(character)
		if not itemId then
			return
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local hand = rightHand(character)
		if not hand or not humanoid or humanoid.Health <= 0 then
			return
		end

		local model = HeldItemModels.build(itemId, look)
		model.Name = MODEL_NAME
		local itemCfg = heldCfg.ITEMS and heldCfg.ITEMS[itemId] or {}
		local gripAttachment = hand:FindFirstChild("RightGripAttachment")
		local gripBase = gripAttachment and gripAttachment.CFrame or CFrame.new(0, -hand.Size.Y / 2, 0) * CFrame.Angles(math.rad(-90), 0, 0)
		local c0 = gripBase * cfgFrame(itemCfg.grip)

		model:PivotTo(hand.CFrame * c0)
		HeldItemModels.unanchor(model)
		local weld = Instance.new("Weld")
		weld.Name = "HeldItemGrip"
		weld.Part0 = hand
		weld.Part1 = model.PrimaryPart
		weld.C0 = c0
		weld.C1 = CFrame.new()
		weld.Parent = model.PrimaryPart
		model.Parent = character
	end

	local displayed = {} -- [player] = itemId currently in their hand (or being built)

	-- only in a live round you're playing in: items left in your slots after
	-- the round (back in the lobby/menu) stay out of your hand
	local function inRound(player)
		local manager = ctx.manager
		return manager ~= nil and manager.isRoundActive() and manager.isParticipant(player)
	end

	local function refresh(player, force)
		local itemId = current[player]
		if heldCfg.ENABLED == false or not inRound(player) then
			itemId = nil
		end
		local character = player.Character
		local present = character and character:FindFirstChild(MODEL_NAME)
		if not force and displayed[player] == itemId and (itemId == nil or present) then
			return
		end
		displayed[player] = itemId
		version[player] = (version[player] or 0) + 1
		local myVersion = version[player]
		if not itemId then
			clear(character)
			return
		end
		task.spawn(function()
			local look = lookFor(player, itemId) -- may wait for the profile to load
			if version[player] ~= myVersion or not player.Parent then
				return
			end
			attach(player, itemId, look)
		end)
	end

	-- Slot 1 changed: show itemId (nil = empty hands) in the player's hand.
	function self.update(player, itemId)
		current[player] = itemId
		refresh(player, true)
	end

	function self.forget(player)
		current[player] = nil
		displayed[player] = nil
		version[player] = nil
	end

	-- round start/end and respawns: keep every hand in step
	task.spawn(function()
		while true do
			task.wait(0.25)
			for player in pairs(current) do
				if player.Parent then
					refresh(player, false)
				end
			end
		end
	end)

	Players.PlayerRemoving:Connect(self.forget)

	ctx.heldItems = self
	return self
end

return HeldItems
