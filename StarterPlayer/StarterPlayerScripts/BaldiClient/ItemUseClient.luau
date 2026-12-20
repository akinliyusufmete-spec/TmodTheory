--[[
	ItemUseClient (ModuleScript, StarterPlayerScripts.BaldiClient.ItemUseClient)

	Run items are Tools in Roblox's backpack (server: HeldItems/ItemEconomy).
	  - Hold one from the hotbar (number keys, click/tap its slot, gamepad
	    bumpers), Roblox's own backpack UI.
	  - While holding an item: click / tap (the Tool's Activated) or press Q
	    (the SWAP bind, or mobile SWAP / gamepad Y) fires UseItem with the held
	    Tool and the camera look direction (only BSODA needs the direction).
	  - InventoryChanged lists every carried item id; `slots` mirrors it and
	    has(itemId) answers "am I carrying one?" (the scissors buttons).

	The old two-square HUD bar is hidden: the hotbar replaces it.

	Q is also a minigame key (chain tug, gum, sequence lock, notebook): while
	one is open the press belongs to it, not the item.
]]

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")

local ItemUseClient = {}

function ItemUseClient.init(ctx)
	local self = { slots = {} }
	local hud = ctx.controllers.HudController
	local sounds = ctx.controllers.SoundController
	local player = Players.LocalPlayer
	local lastUse = 0
	local usedCallbacks = {}

	-- the backpack hotbar IS the inventory now
	task.spawn(function()
		for _ = 1, 10 do
			local ok = pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.Backpack, true)
			if ok then
				break
			end
			task.wait(1)
		end
	end)
	if hud.hideItemSlots then
		hud.hideItemSlots()
	end

	-- HeldItemClient listens here: onUsed(itemId) right after a use is sent
	-- (it plays the item's use motion on the first-person viewmodel)
	function self.onUsed(callback)
		table.insert(usedCallbacks, callback)
	end

	function self.has(itemId)
		for _, id in ipairs(self.slots) do
			if id == itemId then
				return true
			end
		end
		return false
	end

	-- the item Tool in your hand, or nil
	function self.heldTool()
		local character = player.Character
		if not character then
			return nil
		end
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") and child:GetAttribute("ItemId") then
				return child
			end
		end
		return nil
	end

	ctx.remotes.InventoryChanged.OnClientEvent:Connect(function(...)
		self.slots = { ... }
	end)

	local function minigameOpen()
		for _, name in ipairs({ "SilverMinigame", "ChainMinigame", "NotebookMinigame", "SequenceMinigame", "BeansGumClient" }) do
			local controller = ctx.controllers[name]
			if controller and controller.active then
				return true
			end
		end
		return false
	end

	local function useHeld()
		if minigameOpen() then
			return
		end
		local tool = self.heldTool()
		if not tool then
			return
		end
		if os.clock() - lastUse < 0.3 then
			return
		end
		lastUse = os.clock()
		local camera = workspace.CurrentCamera
		local direction = camera and camera.CFrame.LookVector or Vector3.new(0, 0, -1)
		ctx.remotes.UseItem:FireServer(direction, tool)
		sounds.play("use")
		local itemId = tool:GetAttribute("ItemId")
		for _, callback in ipairs(usedCallbacks) do
			task.spawn(callback, itemId)
		end
	end
	self.useHeld = useHeld

	-- click / tap while holding
	local wired = setmetatable({}, { __mode = "k" }) -- each Tool wired once, however often it's re-held
	local function watchCharacter(character)
		character.ChildAdded:Connect(function(child)
			if child:IsA("Tool") and child:GetAttribute("ItemId") and not wired[child] then
				wired[child] = true
				child.Activated:Connect(useHeld)
			end
		end)
	end
	if player.Character then
		watchCharacter(player.Character)
	end
	player.CharacterAdded:Connect(watchCharacter)

	-- Q (SWAP) while holding
	ctx.controllers.InputHandler.onSwap(useHeld)

	return self
end

return ItemUseClient
