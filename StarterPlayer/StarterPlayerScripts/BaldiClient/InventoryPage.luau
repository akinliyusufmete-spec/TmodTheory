--[[
	InventoryPage (ModuleScript, StarterPlayerScripts.BaldiClient.InventoryPage)

	The shop's Inventory tab. MenuController builds it once and shows it in
	place of the shop's PageScroll while the tab is active.

	  left   AvatarPanel   a ViewportFrame with a copy of your character as it
	                       looks right now (worn shop accessories included, with
	                       a still chain hung from every ChainAnchor). Drag it
	                       to turn the avatar. Below it, what you're wearing.
	  right  OwnedScroll   every cosmetic you own, grouped like the shop (one
	                       section per target, in shop tab order), as shop cards
	                       with EQUIP / EQUIPPED.

	Built entirely in code from the shop's own templates, so it matches
	whatever the ShopFrame looks like in Studio.

	InventoryPage.new(opts) -> page
	  opts.host             ShopFrame (the page is parented here)
	  opts.area             PageScroll: the page takes its position and size,
	                        and OwnedScroll copies its look
	  opts.sectionTemplate  the shop's SectionTemplate (HeaderLabel + Row)
	  opts.buildCard        function(cosmetic, parent, order) -> { refresh }
	  opts.targetLabel      function(target) -> section header text
	  opts.categories       GameConfig.SHOP.CATEGORIES (section order)
	  opts.cosmetics        BaldiShared.Cosmetics
	  opts.cosmeticState    the CosmeticState controller
	  opts.player           the local player
	page:setVisible(bool)   show/hide; rebuilds the preview when shown
	page:refresh()          after the owned/equipped set changed
]]

local UserInputService = game:GetService("UserInputService")

local ChainManager = require(script.Parent:WaitForChild("ChainManager"))

local PANEL_WIDTH = 0.36 -- share of the page the avatar panel takes
local GAP = 0.02
local PAPER = Color3.fromRGB(245, 240, 225)
local PAPER_BORDER = Color3.fromRGB(204, 102, 0)
local INK = Color3.fromRGB(60, 60, 70)
local DRAG_SPEED = 0.012 -- radians per pixel
local FOV = 30

-- copy only what renders: no scripts, sounds or physics
local STRIP = { "Script", "LocalScript", "ModuleScript", "Sound", "ForceField", "BillboardGui", "ProximityPrompt" }

local InventoryPage = {}
InventoryPage.__index = InventoryPage

local function corner(parent)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 10)
	c.Parent = parent
	local stroke = Instance.new("UIStroke")
	stroke.Color = PAPER_BORDER
	stroke.Thickness = 2
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
end

-- A text label styled like the shop's section headers.
local function headerLike(sectionTemplate, text)
	local source = sectionTemplate:FindFirstChild("HeaderLabel")
	local label
	if source and source:IsA("TextLabel") then
		label = source:Clone()
		for _, child in ipairs(label:GetChildren()) do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
	else
		label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.TextColor3 = INK
		label.Font = Enum.Font.GothamBold
	end
	label.Text = text
	label.TextScaled = true
	label.TextWrapped = true
	label.AnchorPoint = Vector2.zero
	return label
end

function InventoryPage.new(opts)
	local self = setmetatable({
		opts = opts,
		visible = false,
		cards = {},
		sections = {},
		ownedKey = nil,
		yaw = 0,
		character = nil,
		rebuildQueued = false,
		connections = {},
	}, InventoryPage)

	local area = opts.area
	local page = Instance.new("Frame")
	page.Name = "InventoryPage"
	page.BackgroundTransparency = 1
	page.AnchorPoint = area.AnchorPoint
	page.Position = area.Position
	page.Size = area.Size
	page.ZIndex = area.ZIndex
	page.LayoutOrder = area.LayoutOrder
	page.Visible = false
	page.Parent = opts.host
	self.page = page

	-- ---------- left: the avatar ----------
	local panel = Instance.new("Frame")
	panel.Name = "AvatarPanel"
	panel.BackgroundTransparency = 1
	panel.Size = UDim2.fromScale(PANEL_WIDTH, 1)
	panel.ZIndex = page.ZIndex
	panel.Parent = page

	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "AvatarViewport"
	viewport.Size = UDim2.fromScale(1, 0.84)
	viewport.BackgroundColor3 = PAPER
	viewport.Ambient = Color3.fromRGB(170, 170, 170)
	viewport.LightColor = Color3.fromRGB(255, 250, 240)
	viewport.LightDirection = Vector3.new(-1, -1, -1)
	viewport.ZIndex = page.ZIndex
	viewport.Parent = panel
	corner(viewport)
	local camera = Instance.new("Camera")
	camera.FieldOfView = FOV
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	local world = Instance.new("WorldModel")
	world.Parent = viewport
	self.viewport, self.camera, self.world = viewport, camera, world

	local emptyLabel = headerLike(opts.sectionTemplate, "Your character will show up here")
	emptyLabel.Name = "EmptyLabel"
	emptyLabel.Size = UDim2.fromScale(0.8, 0.12)
	emptyLabel.Position = UDim2.fromScale(0.1, 0.44)
	emptyLabel.ZIndex = page.ZIndex + 1
	emptyLabel.Visible = false
	emptyLabel.Parent = viewport
	self.emptyLabel = emptyLabel

	local wearing = headerLike(opts.sectionTemplate, "")
	wearing.Name = "WearingLabel"
	wearing.Size = UDim2.fromScale(1, 0.12)
	wearing.Position = UDim2.fromScale(0, 0.87)
	wearing.ZIndex = page.ZIndex
	wearing.Parent = panel
	self.wearingLabel = wearing

	-- drag to turn the avatar
	local dragging = nil
	viewport.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = input.Position
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			self.yaw += (input.Position.X - dragging.X) * DRAG_SPEED
			dragging = input.Position
			self:_placeAvatar()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = nil
		end
	end)

	-- ---------- right: what you own ----------
	local scroll = area:Clone()
	for _, child in ipairs(scroll:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	scroll.Name = "OwnedScroll"
	scroll.AnchorPoint = Vector2.zero
	scroll.Position = UDim2.fromScale(PANEL_WIDTH + GAP, 0)
	scroll.Size = UDim2.fromScale(1 - PANEL_WIDTH - GAP, 1)
	scroll.Visible = true
	scroll.Parent = page
	self.scroll = scroll

	-- re-dress the preview whenever the character or what it wears changes
	local function watchCharacter(character)
		for _, c in ipairs(self.connections) do
			c:Disconnect()
		end
		self.connections = {}
		self.character = character
		if character then
			local function onChild(child)
				if child:IsA("Accessory") then
					self:_queueAvatar()
				end
			end
			table.insert(self.connections, character.ChildAdded:Connect(onChild))
			table.insert(self.connections, character.ChildRemoved:Connect(onChild))
		end
		self:_queueAvatar()
	end
	opts.player.CharacterAdded:Connect(watchCharacter)
	watchCharacter(opts.player.Character)

	self:refresh()
	return self
end

function InventoryPage:setVisible(visible)
	self.visible = visible
	self.page.Visible = visible
	if visible then
		self.scroll.CanvasPosition = Vector2.zero
		self:_buildAvatar()
	end
end

-- ---------- avatar preview ----------

function InventoryPage:_queueAvatar()
	if self.rebuildQueued or not self.visible then
		return
	end
	self.rebuildQueued = true
	task.defer(function()
		self.rebuildQueued = false
		if self.visible then
			self:_buildAvatar()
		end
	end)
end

function InventoryPage:_buildAvatar()
	self.world:ClearAllChildren()
	self.model = nil
	local character = self.character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then
		self.emptyLabel.Visible = true
		self:_refreshWearing()
		return
	end

	local archivable = character.Archivable
	character.Archivable = true
	local copy = character:Clone()
	character.Archivable = archivable
	if not copy then
		self.emptyLabel.Visible = true
		return
	end
	self.emptyLabel.Visible = false

	for _, d in ipairs(copy:GetDescendants()) do
		for _, className in ipairs(STRIP) do
			if d:IsA(className) then
				d:Destroy()
				break
			end
		end
	end
	for _, d in ipairs(copy:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.LocalTransparencyModifier = 0 -- first person fades the real body
		end
	end
	local humanoid = copy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.PlatformStand = true
	end

	-- stand it at the origin facing the camera, then hang the chains on it
	copy.PrimaryPart = copy:FindFirstChild("HumanoidRootPart")
	copy:PivotTo(CFrame.new())
	ChainManager.dress(copy)
	copy.Parent = self.world
	self.model = copy

	local cf, size = copy:GetBoundingBox()
	self.center = cf.Position
	-- fit the taller of height and width into the view
	local extent = math.max(size.Y, size.X * 1.2) / 2
	self.distance = extent / math.tan(math.rad(FOV / 2)) * 1.15
	self:_placeAvatar()
	self:_refreshWearing()
end

function InventoryPage:_placeAvatar()
	if not self.model then
		return
	end
	self.model:PivotTo(CFrame.Angles(0, self.yaw, 0))
	-- the character faces -Z; look at its front
	local target = self.center or Vector3.zero
	self.camera.CFrame = CFrame.lookAt(target + Vector3.new(0, 0, -(self.distance or 8)), target)
end

function InventoryPage:_refreshWearing()
	local opts = self.opts
	local names = {}
	for _, target in ipairs(opts.cosmetics.accessoryTargets()) do
		local id = opts.cosmeticState.getEquippedId(target)
		local cosmetic = id and opts.cosmetics.byId(id)
		if cosmetic and cosmetic.accessory then
			table.insert(names, cosmetic.displayName)
		end
	end
	self.wearingLabel.Text = #names > 0 and ("Wearing: " .. table.concat(names, ", ")) or "No accessories equipped"
end

-- ---------- owned list ----------

function InventoryPage:refresh()
	local opts = self.opts
	-- what's owned, in shop order: category, then target, then config order
	local groups = {}
	local keyParts = {}
	local seenTarget = {}
	for _, category in ipairs(opts.categories) do
		for _, target in ipairs(category.targets or {}) do
			if not seenTarget[target] then
				seenTarget[target] = true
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
			section.Parent = self.scroll
			for index, cosmetic in ipairs(group.owned) do
				table.insert(self.cards, opts.buildCard(cosmetic, section.Row, index))
			end
			table.insert(self.sections, section)
		end
	end
	for _, card in ipairs(self.cards) do
		card.refresh()
	end
	self:_refreshWearing()
end

return InventoryPage
