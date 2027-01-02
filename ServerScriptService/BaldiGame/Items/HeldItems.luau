--[[
	HeldItems (ModuleScript, ServerScriptService.BaldiGame.Items.HeldItems)

	Run items live in Roblox's own backpack: every item a player carries is a
	Tool in their Backpack (the hotbar at the bottom of the screen). Press its
	number or click its slot to hold it; while held, click / tap to use it. ItemEconomy decides what you may carry and what
	using an item does; this module only makes and finds the Tools.

	Holding: the Tool's Handle is the item's 3D model, so other players see it
	in your hand with Roblox's arm-out tool pose. The first-person viewmodel
	(item at the bottom right of the screen, bob, sway, use motions) is
	client-side: HeldItemClient.

	Collected notebooks are one extra Tool (ItemId "NOTEBOOK", HoldOnly) that
	counts up with addNotebook. It can only be held, so tools() / equipped()
	leave it out and it never counts toward the carry limit.

	Models come from ReplicatedStorage.BaldiShared.Modules.HeldItemModels (your model
	in BaldiAssets/HeldItems or BaldiAssets/Items, else a placeholder tinted
	with the player's equipped skin). The hotbar icon is the equipped skin's
	image, else AssetConfig.IMAGES.ITEMS[id].
]]

local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("BaldiShared")
local HeldItemModels = require(shared:WaitForChild("Modules"):WaitForChild("HeldItemModels"))
local Cosmetics = require(shared:WaitForChild("Modules"):WaitForChild("Cosmetics"))

local HeldItems = {}

-- the client puts its first-person arms in this group (see ViewmodelRig)
local function registerNoCollideGroup()
	local group = HeldItemModels.NO_COLLIDE_GROUP
	if not PhysicsService:IsCollisionGroupRegistered(group) then
		PhysicsService:RegisterCollisionGroup(group)
	end
	for _, other in ipairs(PhysicsService:GetRegisteredCollisionGroups()) do
		PhysicsService:CollisionGroupSetCollidable(group, other.name, false)
	end
end

local function cfgFrame(list)
	if type(list) ~= "table" then
		return CFrame.new()
	end
	return CFrame.new(list[1] or 0, list[2] or 0, list[3] or 0)
		* CFrame.Angles(math.rad(list[4] or 0), math.rad(list[5] or 0), math.rad(list[6] or 0))
end

function HeldItems.init(ctx)
	registerNoCollideGroup()
	local self = {}
	local config = ctx.config
	local heldCfg = config.HELD_ITEMS or {}

	-- the player's equipped skin for an item (color + image), or the default
	-- look while their profile is still loading. This must never wait: item
	-- limits and prices are checked just before the Tool is made, and a wait
	-- in between would let several pickups or purchases pass the same check.
	local function lookFor(player, itemId)
		local profiles = ctx.profiles
		if not profiles then
			return {}
		end
		local profile = profiles.peek(player)
		if not profile then
			return {}
		end
		return {
			color = Cosmetics.colorFor(itemId, profile.equippedCosmetics, profile.ownedCosmetics),
			image = Cosmetics.imageFor(itemId, profile.equippedCosmetics, profile.ownedCosmetics),
		}
	end

	local function iconFor(itemId, look)
		if look.image then
			return look.image
		end
		local images = ctx.assets and ctx.assets.IMAGES
		return images and images.ITEMS and images.ITEMS[itemId] or ""
	end

	-- A ready-to-use Tool for itemId (not parented).
	-- color (optional) replaces the skin's color.
	function self.makeTool(player, itemId, color)
		local def = config.ITEMS[itemId] or {}
		local look = lookFor(player, itemId)
		look.color = color or look.color
		local model = HeldItemModels.build(itemId, look)

		local tool = Instance.new("Tool")
		tool.Name = def.displayName or itemId
		tool.ToolTip = def.description or ""
		tool.TextureId = iconFor(itemId, look)
		tool.CanBeDropped = false
		tool.RequiresHandle = true
		tool.ManualActivationOnly = false
		tool:SetAttribute("ItemId", itemId)
		local itemCfg = heldCfg.ITEMS and heldCfg.ITEMS[itemId] or {}
		-- Tool.Grip is the handle's frame in the hand, inverted
		tool.Grip = cfgFrame(itemCfg.grip):Inverse()

		for _, child in ipairs(model:GetChildren()) do
			child.Parent = tool
		end
		model:Destroy()
		HeldItemModels.unanchor(tool)
		return tool
	end

	-- Put a new itemId Tool in the player's backpack.
	function self.give(player, itemId)
		local backpack = player:FindFirstChildOfClass("Backpack")
		if not backpack then
			return nil
		end
		local tool = self.makeTool(player, itemId)
		tool.Parent = backpack
		return tool
	end

	-- every Tool of ours the player has: held (in the character) first, then
	-- the backpack
	local function allTools(player)
		local list = {}
		local containers = {}
		if player.Character then
			table.insert(containers, player.Character)
		end
		local backpack = player:FindFirstChildOfClass("Backpack")
		if backpack then
			table.insert(containers, backpack)
		end
		for _, container in ipairs(containers) do
			for _, child in ipairs(container:GetChildren()) do
				if child:IsA("Tool") and child:GetAttribute("ItemId") then
					table.insert(list, child)
				end
			end
		end
		return list
	end

	-- Every usable item Tool the player carries, held one first (not the
	-- collected notebooks, which can only be held).
	function self.tools(player)
		local list = {}
		for _, tool in ipairs(allTools(player)) do
			if not tool:GetAttribute("HoldOnly") then
				table.insert(list, tool)
			end
		end
		return list
	end

	-- true if the player has any Tool of ours, collected notebooks included
	function self.hasAny(player)
		return #allTools(player) > 0
	end

	-- One more collected notebook: adds the player's notebook Tool, or counts
	-- it up. color = the cover color of the notebook they just collected.
	function self.addNotebook(player, color)
		local tool = nil
		for _, other in ipairs(allTools(player)) do
			if other:GetAttribute("ItemId") == "NOTEBOOK" then
				tool = other
				break
			end
		end
		if not tool then
			local backpack = player:FindFirstChildOfClass("Backpack")
			if not backpack then
				return
			end
			tool = self.makeTool(player, "NOTEBOOK", color)
			tool:SetAttribute("HoldOnly", true)
			tool:SetAttribute("Count", 0)
			tool.ToolTip = "The notebooks you've collected this run."
			tool.Parent = backpack
		end
		local count = (tool:GetAttribute("Count") or 0) + 1
		tool:SetAttribute("Count", count)
		tool.Name = count == 1 and "Notebook" or ("Notebooks x" .. count)
		if color then
			tool:SetAttribute("LookColor", color)
			HeldItemModels.tintCover(tool, color)
		end
	end

	-- the usable item Tool in the player's hand, or nil
	function self.equipped(player)
		local character = player.Character
		if not character then
			return nil
		end
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") and child:GetAttribute("ItemId") and not child:GetAttribute("HoldOnly") then
				return child
			end
		end
		return nil
	end

	function self.clear(player)
		for _, tool in ipairs(allTools(player)) do
			tool:Destroy()
		end
	end

	ctx.heldItems = self
	return self
end

return HeldItems
