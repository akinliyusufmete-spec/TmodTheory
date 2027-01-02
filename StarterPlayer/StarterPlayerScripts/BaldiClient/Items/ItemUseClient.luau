--[[
	ItemUseClient (ModuleScript, StarterPlayerScripts.BaldiClient.Items.ItemUseClient)

	Run items are Tools in Roblox's backpack (server: HeldItems/ItemEconomy).
	  - Hold one from the hotbar (number keys, click/tap its slot, gamepad
	    bumpers), Roblox's own backpack UI.
	  - While holding an item: click / tap / gamepad R2 (the Tool's Activated),
	    or the on-screen USE button on touch, fires UseItem with the held Tool
	    and the camera look direction (only BSODA needs the direction). A click
	    on something clickable in the world (a pickup) is that click only.
	  - With a Use animation (HeldItemClient), UseItem is sent when the
	    animation reaches its event marker, not at the click. Put the item away
	    before that and it isn't used.
	  - Collected notebooks (HoldOnly) can't be used.
	  - E no longer touches items; Q inspects the held one (HeldItemClient).
	  - InventoryChanged lists every carried item id; `slots` mirrors it and
	    has(itemId) answers "am I carrying one?" (the scissors buttons).

	The old two-square HUD bar is hidden: the hotbar replaces it.

	While a minigame is open, clicks belong to it, not the item.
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

	-- HeldItemClient plays the Use animation: play(itemId, tool, activate,
	-- sound) returns false when it has none, and the item is used at once
	local useAnimation = nil
	function self.setUseAnimation(play)
		useAnimation = play
	end

	-- onUsed(itemId): an item was used without a Use animation (HeldItemClient
	-- plays a code motion instead)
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
		for _, name in ipairs({ "SilverMinigame", "ChainMinigame", "NotebookMinigame", "SequenceMinigame", "MathMinigame", "MemoryMinigame", "BeansGumClient" }) do
			local controller = ctx.controllers[name]
			if controller and controller.active then
				return true
			end
		end
		return false
	end
	self.minigameOpen = minigameOpen

	local function once(callback)
		local done = false
		return function()
			if not done then
				done = true
				callback()
			end
		end
	end

	local function useHeld()
		if minigameOpen() then
			return
		end
		local tool = self.heldTool()
		if not tool or tool:GetAttribute("HoldOnly") then
			return
		end
		if os.clock() - lastUse < 0.3 then
			return
		end
		lastUse = os.clock()
		local itemId = tool:GetAttribute("ItemId")
		local activate = once(function()
			-- it may have been put away, or a minigame opened, since the click
			if self.heldTool() ~= tool or minigameOpen() then
				return
			end
			local camera = workspace.CurrentCamera
			local direction = camera and camera.CFrame.LookVector or Vector3.new(0, 0, -1)
			ctx.remotes.UseItem:FireServer(direction, tool)
		end)
		local held = ctx.config.HELD_ITEMS
		local itemCfg = held and held.ITEMS and held.ITEMS[itemId] or {}
		local sound = once(function()
			sounds.play(itemCfg.useSound or "use")
		end)
		if useAnimation and useAnimation(itemId, tool, activate, sound) then
			return
		end
		activate()
		sound()
		for _, callback in ipairs(usedCallbacks) do
			task.spawn(callback, itemId)
		end
	end
	self.useHeld = useHeld

	-- is the click on a pickup (or anything else with a ClickDetector in reach)?
	local mouse = player:GetMouse()
	local function clickingWorldObject()
		local target = mouse.Target
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		while target and target ~= workspace do
			local detector = target:FindFirstChildOfClass("ClickDetector")
			if detector then
				return root ~= nil and (mouse.Hit.Position - root.Position).Magnitude <= detector.MaxActivationDistance
			end
			target = target.Parent
		end
		return false
	end

	-- click / tap while holding: listen only while the Tool is in your hand
	local activated = {} -- [Tool] = connection
	local function unhold(tool)
		if activated[tool] then
			activated[tool]:Disconnect()
			activated[tool] = nil
		end
	end
	local function hold(tool)
		if tool:IsA("Tool") and tool:GetAttribute("ItemId") then
			unhold(tool)
			activated[tool] = tool.Activated:Connect(function()
				if not clickingWorldObject() then
					useHeld()
				end
			end)
		end
	end
	local function watchCharacter(character)
		character.ChildAdded:Connect(hold)
		character.ChildRemoved:Connect(unhold)
		for _, child in ipairs(character:GetChildren()) do
			hold(child)
		end
	end
	if player.Character then
		watchCharacter(player.Character)
	end
	player.CharacterAdded:Connect(watchCharacter)

	-- touch: the USE button uses the held item too; SWAP has nothing to swap
	local mobile = hud.mobile or {}
	if mobile.useButton then
		mobile.useButton.Activated:Connect(useHeld)
	end
	if mobile.swapButton then
		mobile.swapButton.Visible = false
	end

	return self
end

return ItemUseClient
