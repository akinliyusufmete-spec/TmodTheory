--[[
	MaskedView (ModuleScript, StarterPlayerScripts.BaldiClient.Modifiers.MaskedView)

	A full-screen ViewportFrame that draws extra models on top of the world,
	lined up with the world camera, and still hidden correctly behind walls.

	Why a ViewportFrame: whatever is inside it is lit by the ViewportFrame's
	own Ambient / LightColor / LightDirection instead of the place's lighting,
	and Lighting post effects (ColorCorrection, Bloom...) never touch it. So a
	model in here keeps exactly the colours you give it, even in a dark room
	or while the Color Inversion modifier has turned the world negative.

	The problem with that: a ViewportFrame is UI, so it draws over the world
	and a wall can't hide what's in it. The fix is ViewportFrame masking
	(https://devforum.roblox.com/t/viewportframe-masking/2964839):
	  * a mesh whose vertex colours have alpha 0 draws NOTHING inside a
	    ViewportFrame, but it still writes depth, so it erases whatever in the
	    ViewportFrame is behind it and the real world shows through that hole
	  * so for every world part standing between the camera and the subject,
	    a copy of that 0-alpha mesh is put in the ViewportFrame with the same
	    CFrame and Size. Where the wall is in front of the subject, the
	    subject is cut away and you see the real wall; where the subject is
	    in front of the wall, the subject wins the depth test and is drawn.
	    It is per pixel, so a clone half behind a door frame is half hidden.
	The mask mesh is an asset (a 1x1x1 cube with vertex alpha 0, made in
	Blender, see MODIFIER_ASSETS.md / tools/make_mask_cube.py). A MeshPart's
	mesh stretches with its Size, so one cube covers every block wall. Parts
	that aren't blocks (wedges, balls, meshes, unions) are masked by their
	bounding box, which can hide the subject a little early around them.

	  local view = MaskedView.new({
	      playerGui = playerGui,
	      name = "StillYouView",          -- ScreenGui name
	      maskTemplate = meshPartOrNil,   -- nil: no masking (draws through walls)
	      ambient = Color3, lightColor = Color3, lightDirection = Vector3,
	      ignore = { character },         -- never masked (optional)
	  })
	  model.Parent = view.world           -- a WorldModel: Animators play here
	  view:setSubject(model)              -- what masks are gathered around
	  view:setVisible(bool)
	  view:destroy()

	Every frame (RenderPriority.Last, after every camera script and the
	modifier camera pass) the ViewportFrame's camera copies the world camera
	and every mask follows its world part. Which parts need a mask is worked
	out REFRESH_SECONDS apart with one GetPartBoundsInBox: a box from the
	camera to the subject, as wide as the subject.
]]

local RunService = game:GetService("RunService")

local MaskedView = {}
MaskedView.__index = MaskedView

local REFRESH_SECONDS = 0.1 -- how often the set of masked world parts is rebuilt
local PADDING = 2 -- studs added around the subject when gathering occluders
local MAX_OCCLUDERS = 256
local SEE_THROUGH = 0.5 -- a part at least this transparent doesn't hide the subject

local nextId = 0

function MaskedView.new(opts)
	nextId += 1
	local self = setmetatable({}, MaskedView)
	self.bindName = "TmodMaskedView" .. nextId
	self.template = opts.maskTemplate
	self.ignore = opts.ignore or {}
	self.subject = nil
	self.masks = {} -- [world BasePart] = mask MeshPart
	self.nextRefresh = 0

	local gui = Instance.new("ScreenGui")
	gui.Name = opts.name or "MaskedView"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true -- must cover the whole screen to line up with the world
	pcall(function()
		gui.ScreenInsets = Enum.ScreenInsets.None
	end)
	gui.DisplayOrder = opts.displayOrder or -10 -- under every HUD
	gui:SetAttribute("NoDeviceScale", true)

	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "View"
	viewport.Size = UDim2.fromScale(1, 1)
	viewport.BackgroundTransparency = 1
	viewport.BorderSizePixel = 0
	viewport.Active = false
	viewport.Ambient = opts.ambient or Color3.fromRGB(200, 200, 200)
	viewport.LightColor = opts.lightColor or Color3.fromRGB(140, 140, 140)
	viewport.LightDirection = opts.lightDirection or Vector3.new(-1, -1, -1)
	viewport.Parent = gui

	local camera = Instance.new("Camera")
	camera.Name = "ViewCamera"
	camera.Parent = viewport
	viewport.CurrentCamera = camera

	local world = Instance.new("WorldModel") -- the Animator only plays inside a WorldModel
	world.Parent = viewport

	local maskFolder = Instance.new("Folder")
	maskFolder.Name = "Masks"
	maskFolder.Parent = viewport

	self.gui = gui
	self.viewport = viewport
	self.camera = camera
	self.world = world
	self.maskFolder = maskFolder

	self.overlap = OverlapParams.new()
	self.overlap.FilterType = Enum.RaycastFilterType.Exclude
	self.overlap.MaxParts = MAX_OCCLUDERS

	gui.Parent = opts.playerGui
	RunService:BindToRenderStep(self.bindName, Enum.RenderPriority.Last.Value, function()
		self:_frame()
	end)
	return self
end

function MaskedView:setSubject(model)
	self.subject = model
	self.nextRefresh = 0
end

function MaskedView:setVisible(visible)
	self.viewport.Visible = visible
end

function MaskedView:_clearMasks()
	for part, mask in pairs(self.masks) do
		mask:Destroy()
		self.masks[part] = nil
	end
end

function MaskedView:destroy()
	if self.destroyed then
		return
	end
	self.destroyed = true
	pcall(function()
		RunService:UnbindFromRenderStep(self.bindName)
	end)
	self:_clearMasks()
	self.gui:Destroy()
end

local function blocksView(part)
	if part:IsA("Terrain") then
		return false
	end
	return part.Transparency < SEE_THROUGH and part.LocalTransparencyModifier < SEE_THROUGH
end

function MaskedView:_newMask(part)
	local mask = self.template:Clone()
	mask.Name = "Mask"
	mask.Anchored = true
	mask.CanCollide = false
	mask.CanQuery = false
	mask.CanTouch = false
	mask.CastShadow = false
	mask.Size = part.Size
	mask.CFrame = part.CFrame
	mask.Parent = self.maskFolder
	return mask
end

function MaskedView:_refresh(cameraCFrame)
	local subject = self.subject
	if not subject or not subject.Parent then
		self:_clearMasks()
		return
	end
	local ok, boxCFrame, boxSize = pcall(subject.GetBoundingBox, subject)
	if not ok then
		return
	end
	local origin = cameraCFrame.Position
	local target = boxCFrame.Position
	local offset = target - origin
	local distance = offset.Magnitude
	if distance < 0.05 then
		return
	end

	-- a box from the camera to the far side of the subject, as wide as the
	-- subject: everything that could stand in front of it is inside
	local width = boxSize.Magnitude + PADDING
	local length = distance + width
	local center = origin + offset.Unit * (length / 2)
	local exclude = { workspace.CurrentCamera }
	for _, item in ipairs(self.ignore) do
		if item and item.Parent then
			table.insert(exclude, item)
		end
	end
	self.overlap.FilterDescendantsInstances = exclude
	local parts =
		workspace:GetPartBoundsInBox(CFrame.lookAt(center, target), Vector3.new(width, width, length), self.overlap)

	local wanted = {}
	for _, part in ipairs(parts) do
		if blocksView(part) then
			wanted[part] = true
			if not self.masks[part] then
				self.masks[part] = self:_newMask(part)
			end
		end
	end
	for part, mask in pairs(self.masks) do
		if not wanted[part] then
			mask:Destroy()
			self.masks[part] = nil
		end
	end
end

function MaskedView:_frame()
	local worldCamera = workspace.CurrentCamera
	if not worldCamera then
		return
	end
	local cameraCFrame = worldCamera.CFrame
	self.camera.FieldOfView = worldCamera.FieldOfView
	self.camera.CFrame = cameraCFrame

	if not self.template then
		return
	end
	local now = os.clock()
	if now >= self.nextRefresh then
		self.nextRefresh = now + REFRESH_SECONDS
		self:_refresh(cameraCFrame)
	end
	-- masks follow their parts (doors swing, things move)
	for part, mask in pairs(self.masks) do
		if not part.Parent then
			mask:Destroy()
			self.masks[part] = nil
		else
			if mask.CFrame ~= part.CFrame then
				mask.CFrame = part.CFrame
			end
			if mask.Size ~= part.Size then
				mask.Size = part.Size
			end
		end
	end
end

return MaskedView
