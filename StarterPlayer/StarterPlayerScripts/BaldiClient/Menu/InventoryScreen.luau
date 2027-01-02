--[[
	InventoryScreen (ModuleScript, StarterPlayerScripts.BaldiClient.Menu.InventoryScreen)

	The Inventory screen, opened from the mode menu's INVENTORY button. The
	camera moves to the 3D InventoryRoom, where the PlayerCharacterModel rig
	wears your look (clothes, body colours, face, avatar accessories and the
	shop accessories you have equipped; a worn chain swings there too, from
	ChainManager). A panel on the right lists everything you own, grouped like
	the shop, with EQUIP / EQUIPPED.

	Instances it reads (kept in the place, not in Rojo), names from
	GameConfig.INVENTORY:
	  Workspace.Menu...<RIG_NAME>       a Humanoid rig, dressed on this client only
	  Workspace.Menu...<CAMERA_PART>    the camera's spot; the shot is slid
	                                    sideways so the rig sits at
	                                    SUBJECT_SCREEN_X, clear of the panel

	UI (built in Studio, edit it there):
	  MainMenuGui.InventoryFrame        TitleLabel, BackButton, ToastLabel and
	                                    OwnedScroll (the list; its children are
	                                    previews, cleared at runtime)
	  ModeChoosingFrame.InventoryButton opens it
	  InventoryFrame.CanvasBox          shown while a Canvas charm is worn:
	                                    IdBox (TextBox), ApplyButton, Preview
	                                    (ImageLabel); built here if missing
	If InventoryFrame is missing, one is made from the ShopFrame instead.

	MenuController uses it in two steps:
	  InventoryScreen.makeFrame(shopFrame, gui) -> Frame
	      early, beside the other screens: MainMenuGui.InventoryFrame, or a
	      copy of the ShopFrame's chrome without its chalkboard backdrop
	  InventoryScreen.new(opts) -> screen, once the shop's cards exist
	      opts: frame, config, player, cosmetics, cosmeticState, buildCard,
	            sectionTemplate, targetLabel, categories
	  screen:setVisible(bool)   dresses the rig when shown
	  screen:refresh()          after the owned/equipped set changed
	  screen:cameraCFrame()     for MenuController's camera hold (nil if the
	                            room isn't there)
]]

local Workspace = game:GetService("Workspace")

local InventoryScreen = {}
InventoryScreen.__index = InventoryScreen

-- what makes a character look like itself, copied onto the rig
local APPEARANCE = { "Accessory", "Shirt", "Pants", "ShirtGraphic", "BodyColors", "CharacterMesh" }

local function isAppearance(inst)
	for _, className in ipairs(APPEARANCE) do
		if inst:IsA(className) then
			return true
		end
	end
	return false
end

local function cloneOf(inst)
	local archivable = inst.Archivable
	inst.Archivable = true
	local copy = inst:Clone()
	inst.Archivable = archivable
	return copy
end

local function clearGuiChildren(inst)
	for _, child in ipairs(inst:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

function InventoryScreen.makeFrame(shopFrame, gui)
	local built = gui:FindFirstChild("InventoryFrame")
	if built then
		built.Visible = false
		local list = built:FindFirstChild("OwnedScroll")
		if list then
			clearGuiChildren(list) -- Studio previews
		end
		local toast = built:FindFirstChild("ToastLabel")
		if toast and toast:IsA("TextLabel") then
			toast.TextTransparency = 1
		end
		return built
	end

	local frame = shopFrame:Clone()
	frame.Name = "InventoryFrame"
	frame.Visible = false
	-- the 3D room is the backdrop; the shop-only parts go
	for _, name in ipairs({ "Chalkboard", "TabBar", "BalanceLabel", "Templates" }) do
		local child = frame:FindFirstChild(name)
		if child then
			child:Destroy()
		end
	end
	local title = frame:FindFirstChild("TitleLabel")
	if title then
		title.Text = "INVENTORY"
		-- the room behind it is bright: outline the chalk-white title
		if not title:FindFirstChildWhichIsA("UIStroke") then
			local stroke = Instance.new("UIStroke")
			stroke.Color = Color3.fromRGB(30, 40, 35)
			stroke.Thickness = 2
			stroke.Parent = title
		end
	end
	local toast = frame:FindFirstChild("ToastLabel")
	if toast and toast:IsA("TextLabel") then
		toast.TextTransparency = 1 -- the Studio preview text stays hidden
	end
	local list = frame:FindFirstChild("PageScroll")
	if list then
		clearGuiChildren(list)
		list.Name = "OwnedScroll"
		list.AnchorPoint = Vector2.new(1, 0)
		list.Position = UDim2.fromScale(0.97, 0.22)
		list.Size = UDim2.fromScale(0.44, 0.72)
	end
	frame.Parent = gui
	return frame
end

function InventoryScreen.new(opts)
	local cfg = opts.config.INVENTORY or {}
	local self = setmetatable({
		opts = opts,
		cfg = cfg,
		frame = opts.frame,
		list = opts.frame:FindFirstChild("OwnedScroll"),
		visible = false,
		cards = {},
		sections = {},
		ownedKey = nil,
		dressQueued = false,
		charConnections = {},
	}, InventoryScreen)

	-- re-dress the rig when your character or what it wears changes
	local function watchCharacter(character)
		for _, c in ipairs(self.charConnections) do
			c:Disconnect()
		end
		self.charConnections = {}
		if character then
			local function onChild(child)
				if isAppearance(child) then
					self:_queueDress()
				end
			end
			table.insert(self.charConnections, character.ChildAdded:Connect(onChild))
			table.insert(self.charConnections, character.ChildRemoved:Connect(onChild))
		end
		self:_queueDress()
	end
	opts.player.CharacterAdded:Connect(watchCharacter)
	watchCharacter(opts.player.Character)

	self:_setupCanvasBox()
	self:refresh()
	return self
end

function InventoryScreen:setVisible(visible)
	self.visible = visible
	self:_refreshCanvasBox()
	if visible then
		if self.list then
			self.list.CanvasPosition = Vector2.zero
		end
		self:_dress()
	end
end

-- ---------- the room ----------

local function findInRoom(name)
	local menu = Workspace:FindFirstChild("Menu")
	return (menu and menu:FindFirstChild(name, true)) or Workspace:FindFirstChild(name, true)
end

function InventoryScreen:_rig()
	local rig = self.rigCache
	if rig and rig:IsDescendantOf(Workspace) then
		return rig
	end
	rig = findInRoom(self.cfg.RIG_NAME or "PlayerCharacterModel")
	self.rigCache = rig and rig:IsA("Model") and rig:FindFirstChildOfClass("Humanoid") and rig or nil
	return self.rigCache
end

function InventoryScreen:cameraCFrame()
	local part = self.cameraPart
	if not (part and part:IsDescendantOf(Workspace)) then
		part = findInRoom(self.cfg.CAMERA_PART or "MODELPREVIEW_CAMERA")
		self.cameraPart = part
	end
	if not (part and part:IsA("BasePart")) then
		return nil
	end
	local shot = part.CFrame
	local rig = self:_rig()
	local camera = Workspace.CurrentCamera
	if not (rig and camera) then
		return shot
	end
	-- slide the shot sideways so the rig sits at SUBJECT_SCREEN_X instead of
	-- the middle, where the list panel would cover it
	local depth = math.max((rig:GetPivot().Position - shot.Position):Dot(shot.LookVector), 1)
	local halfWidth = depth * math.tan(math.rad(camera.FieldOfView / 2))
		* camera.ViewportSize.X / math.max(camera.ViewportSize.Y, 1)
	local screenX = self.cfg.SUBJECT_SCREEN_X or 0.3
	return shot * CFrame.new((0.5 - screenX) * 2 * halfWidth, 0, 0)
end

function InventoryScreen:_queueDress()
	if self.dressQueued or not self.visible then
		return
	end
	self.dressQueued = true
	task.defer(function()
		self.dressQueued = false
		if self.visible then
			self:_dress()
		end
	end)
end

-- Put a copy of one of your accessories on the rig where it sits on you:
-- same offset from the same-named body part. The rig needn't have matching
-- attachments, and nothing relies on Humanoid:AddAccessory from a client.
local function wearCopy(rig, original, copy)
	local handle, realHandle = copy:FindFirstChild("Handle"), original:FindFirstChild("Handle")
	local weld = realHandle and realHandle:FindFirstChild("AccessoryWeld")
	local realPart = weld and ((weld.Part0 == realHandle and weld.Part1) or weld.Part0)
	local rigPart = realPart and rig:FindFirstChild(realPart.Name)
	if not (handle and handle:IsA("BasePart") and rigPart and rigPart:IsA("BasePart")) then
		copy:Destroy()
		return
	end
	for _, d in ipairs(copy:GetDescendants()) do
		if d:IsA("JointInstance") or d:IsA("WeldConstraint") then
			d:Destroy() -- still welded to the real character
		elseif d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CanTouch = false
			d.CanQuery = false
			d.Massless = true
		end
	end
	handle.CFrame = rigPart.CFrame * realPart.CFrame:ToObjectSpace(realHandle.CFrame)
	local joint = Instance.new("WeldConstraint")
	joint.Name = "AccessoryWeld"
	joint.Part0 = handle
	joint.Part1 = rigPart
	joint.Parent = handle
	copy.Parent = rig
end

-- Make the rig look like your character. Local to this client: the server's
-- rig is untouched and other players never see it.
function InventoryScreen:_dress()
	local rig = self:_rig()
	local character = self.opts.player.Character
	local humanoid = rig and rig:FindFirstChildOfClass("Humanoid")
	if not (humanoid and character) then
		return
	end

	for _, child in ipairs(rig:GetChildren()) do
		if isAppearance(child) then
			child:Destroy()
		end
	end
	for _, child in ipairs(character:GetChildren()) do
		if isAppearance(child) then
			local copy = cloneOf(child)
			if copy and copy:IsA("Accessory") then
				wearCopy(rig, child, copy)
			elseif copy then
				copy.Parent = rig
			end
		end
	end

	-- head shape and face
	local head, realHead = rig:FindFirstChild("Head"), character:FindFirstChild("Head")
	if head and realHead then
		for _, className in ipairs({ "SpecialMesh", "Decal" }) do
			for _, child in ipairs(head:GetChildren()) do
				if child.ClassName == className then
					child:Destroy()
				end
			end
			for _, child in ipairs(realHead:GetChildren()) do
				if child.ClassName == className then
					local copy = cloneOf(child)
					if copy then
						copy.Parent = head
					end
				end
			end
		end
	end
end

-- ---------- owned list ----------

function InventoryScreen:refresh()
	local opts = self.opts
	if not self.list then
		return
	end
	-- what's owned, in shop order: category, then target, then config order
	local groups, keyParts, seen = {}, {}, {}
	for _, category in ipairs(opts.categories) do
		for _, target in ipairs(category.targets or {}) do
			if not seen[target] then
				seen[target] = true
				local owned = {}
				for _, cosmetic in ipairs(opts.cosmetics.all()) do
					if cosmetic.target == target and opts.cosmeticState.isOwned(cosmetic.id) then
						table.insert(owned, cosmetic)
						table.insert(keyParts, cosmetic.id)
					end
				end
				if #owned > 0 then
					table.insert(groups, { target = target, owned = owned })
				end
			end
		end
	end

	-- rebuild the cards only when the owned set changed; otherwise just
	-- repaint EQUIP / EQUIPPED
	local key = table.concat(keyParts, "|")
	if key ~= self.ownedKey then
		self.ownedKey = key
		for _, section in ipairs(self.sections) do
			section:Destroy()
		end
		self.sections, self.cards = {}, {}
		for order, group in ipairs(groups) do
			local section = opts.sectionTemplate:Clone()
			section.Name = "Owned_" .. group.target
			section.LayoutOrder = order
			section.Visible = true
			section.HeaderLabel.Text = opts.targetLabel(group.target)
			section.Parent = self.list
			for index, cosmetic in ipairs(group.owned) do
				table.insert(self.cards, opts.buildCard(cosmetic, section.Row, index))
			end
			table.insert(self.sections, section)
		end
	end
	for _, card in ipairs(self.cards) do
		card.refresh()
	end
	self:_refreshCanvasBox()
end

-- ---------- Canvas charm picture ----------

local function canvasImage(cfg, id)
	if not id or id <= 0 then
		return ""
	end
	return (cfg.IMAGE_FORMAT or "rbxthumb://type=Asset&id=%d&w=420&h=420"):format(id)
end

-- a plain fallback, only used when the place has no InventoryFrame.CanvasBox
local function buildCanvasBox(frame)
	local box = Instance.new("Frame")
	box.Name = "CanvasBox"
	box.AnchorPoint = Vector2.new(0.5, 1)
	box.Position = UDim2.fromScale(0.3, 0.95)
	box.Size = UDim2.fromScale(0.34, 0.12)
	box.BackgroundColor3 = Color3.fromRGB(30, 30, 34)
	box.BackgroundTransparency = 0.2
	Instance.new("UICorner", box).CornerRadius = UDim.new(0.15, 0)

	local preview = Instance.new("ImageLabel")
	preview.Name = "Preview"
	preview.AnchorPoint = Vector2.new(0, 0.5)
	preview.Position = UDim2.fromScale(0.03, 0.5)
	preview.Size = UDim2.fromScale(0.8, 0.8)
	preview.SizeConstraint = Enum.SizeConstraint.RelativeYY
	preview.BackgroundColor3 = Color3.fromRGB(235, 225, 200)
	preview.ScaleType = Enum.ScaleType.Fit
	preview.Parent = box

	local idBox = Instance.new("TextBox")
	idBox.Name = "IdBox"
	idBox.AnchorPoint = Vector2.new(0, 0.5)
	idBox.Position = UDim2.fromScale(0.25, 0.5)
	idBox.Size = UDim2.fromScale(0.45, 0.6)
	idBox.BackgroundColor3 = Color3.fromRGB(245, 245, 240)
	idBox.TextColor3 = Color3.fromRGB(30, 30, 34)
	idBox.PlaceholderText = "Image or decal ID"
	idBox.Text = ""
	idBox.ClearTextOnFocus = false
	idBox.TextScaled = true
	idBox.Font = Enum.Font.Kalam
	Instance.new("UICorner", idBox).CornerRadius = UDim.new(0.2, 0)
	idBox.Parent = box

	local apply = Instance.new("TextButton")
	apply.Name = "ApplyButton"
	apply.AnchorPoint = Vector2.new(1, 0.5)
	apply.Position = UDim2.fromScale(0.97, 0.5)
	apply.Size = UDim2.fromScale(0.24, 0.6)
	apply.BackgroundColor3 = Color3.fromRGB(240, 150, 40)
	apply.TextColor3 = Color3.fromRGB(255, 255, 255)
	apply.Text = "APPLY"
	apply.TextScaled = true
	apply.Font = Enum.Font.Kalam
	Instance.new("UICorner", apply).CornerRadius = UDim.new(0.2, 0)
	apply.Parent = box

	box.Parent = frame
	return box
end

function InventoryScreen:_setupCanvasBox()
	local box = self.frame:FindFirstChild("CanvasBox") or buildCanvasBox(self.frame)
	local idBox = box:FindFirstChild("IdBox", true)
	local apply = box:FindFirstChild("ApplyButton", true)
	if not (idBox and idBox:IsA("TextBox")) then
		warn("[InventoryScreen] CanvasBox needs a TextBox named IdBox")
		return
	end
	self.canvasBox, self.canvasIdBox = box, idBox
	self.canvasPreview = box:FindFirstChild("Preview", true)
	box.Visible = false

	local function submit()
		self.opts.cosmeticState.requestCharmImage(idBox.Text)
	end
	idBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then
			submit()
		end
	end)
	if apply and apply:IsA("GuiButton") then
		apply.Activated:Connect(submit)
	end
end

function InventoryScreen:_refreshCanvasBox()
	if not self.canvasBox then
		return
	end
	local state = self.opts.cosmeticState
	self.canvasBox.Visible = self.visible and state.canvasWorn()
	local id = state.getCharmImage()
	if not self.canvasIdBox:IsFocused() then
		self.canvasIdBox.Text = id > 0 and tostring(id) or ""
	end
	if self.canvasPreview and self.canvasPreview:IsA("ImageLabel") then
		self.canvasPreview.Image = canvasImage(self.opts.config.CANVAS_CHARM or {}, id)
	end
end

return InventoryScreen
