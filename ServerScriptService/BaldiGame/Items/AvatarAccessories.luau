--[[
	AvatarAccessories (ModuleScript, ServerScriptService.BaldiGame.Items.AvatarAccessories)

	Puts each player's equipped shop accessories (GameConfig.COSMETICS entries
	with an `accessory` field) on their character. The server owns this so the
	accessory replicates and every player sees it.

	The Accessory instances live in ReplicatedStorage.BaldiShared.BaldiAssets.<SHOP.ACCESSORY_FOLDER>
	(default "Accessories"), named by the cosmetic's `accessory` field. Each
	worn copy is tagged with the attribute ShopAccessory = <cosmetic id>, so a
	refresh only adds what's missing and removes what's no longer equipped; it
	never touches the player's own Roblox avatar accessories.

	Anything visual beyond "wear this" happens on the clients: an accessory
	with a ChainAnchor Attachment gets a simulated chain from
	BaldiClient.Items.ChainManager. The equipped CHARM is passed to it as the
	anchor's Charm attribute, which ChainManager rebuilds the chain from.

	API (ctx.accessories):
	  refresh(player)   re-sync the character with the equipped set; called on
	                    spawn and by PlayerProfiles after an equip
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Cosmetics = require(ReplicatedStorage:WaitForChild("BaldiShared"):WaitForChild("Modules"):WaitForChild("Cosmetics"))

local TAG = "ShopAccessory"

local AvatarAccessories = {}

-- worn copies are pure visuals: no collisions, touches, raycasts or mass
local function makeCosmetic(accessory)
	for _, d in ipairs(accessory:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = false -- an anchored Handle would pin the character in place
			d.CanCollide = false
			d.CanTouch = false
			d.CanQuery = false
			d.Massless = true
		end
	end
end

function AvatarAccessories.init(ctx)
	local self = {}
	local folderName = (ctx.config.SHOP and ctx.config.SHOP.ACCESSORY_FOLDER) or "Accessories"
	local assets = ReplicatedStorage:WaitForChild("BaldiShared"):WaitForChild("BaldiAssets")
	local warned = {}

	local function templateFor(cosmetic)
		local folder = assets:FindFirstChild(folderName)
		local template = folder and folder:FindFirstChild(cosmetic.accessory)
		if template and template:IsA("Accessory") then
			return template
		end
		if not warned[cosmetic.id] then
			warned[cosmetic.id] = true
			warn(("[AvatarAccessories] %s: no Accessory named %q in BaldiAssets.%s"):format(
				cosmetic.id, cosmetic.accessory, folderName))
		end
		return nil
	end

	function self.refresh(player)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not humanoid or not ctx.profiles then
			return
		end
		local profile = ctx.profiles.get(player)
		if player.Character ~= character then
			return -- respawned while the profile loaded; that spawn refreshes itself
		end

		local wanted = {}
		for _, cosmetic in ipairs(Cosmetics.wornAccessories(profile.equippedCosmetics, profile.ownedCosmetics)) do
			wanted[cosmetic.id] = cosmetic
		end

		-- drop copies that are no longer equipped; remember the ones still worn
		for _, child in ipairs(character:GetChildren()) do
			local id = child:IsA("Accessory") and child:GetAttribute(TAG)
			if id then
				if wanted[id] then
					wanted[id] = nil
				else
					child:Destroy()
				end
			end
		end

		for id, cosmetic in pairs(wanted) do
			local template = templateFor(cosmetic)
			if template then
				local accessory = template:Clone()
				accessory:SetAttribute(TAG, id)
				makeCosmetic(accessory)
				humanoid:AddAccessory(accessory)
			end
		end

		-- hang the equipped charm on every worn chain
		local charm = Cosmetics.charmModel(profile.equippedCosmetics, profile.ownedCosmetics)
		local charmImage = Cosmetics.canvasWorn(profile.equippedCosmetics, profile.ownedCosmetics)
				and (profile.charmImage or 0)
			or 0
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Accessory") and child:GetAttribute(TAG) then
				for _, d in ipairs(child:GetDescendants()) do
					if d:IsA("Attachment") and d.Name == "ChainAnchor" then
						if d:GetAttribute("Charm") ~= charm then
							d:SetAttribute("Charm", charm)
						end
						if d:GetAttribute("CharmImage") ~= charmImage then
							d:SetAttribute("CharmImage", charmImage)
						end
					end
				end
			end
		end
	end

	local function watch(player)
		player.CharacterAdded:Connect(function()
			self.refresh(player)
		end)
		-- the avatar's own appearance can land after CharacterAdded; refresh is
		-- a diff, so running it again is a no-op when nothing was removed
		player.CharacterAppearanceLoaded:Connect(function()
			self.refresh(player)
		end)
		if player.Character then
			task.spawn(self.refresh, player)
		end
	end

	Players.PlayerAdded:Connect(watch)
	for _, player in ipairs(Players:GetPlayers()) do
		watch(player)
	end

	ctx.accessories = self
	return self
end

return AvatarAccessories
