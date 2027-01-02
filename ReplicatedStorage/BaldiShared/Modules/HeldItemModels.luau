--[[
	HeldItemModels (ModuleScript, ReplicatedStorage.BaldiShared.Modules.HeldItemModels)

	Builds the 3D model of an item the player is HOLDING. The same model is used
	twice: the client's first-person viewmodel (HeldItemClient) and the
	third-person copy in the character's hand that other players see
	(ServerScriptService.BaldiGame.Items.HeldItems).

	build(itemId, look) returns a Model whose PrimaryPart is an invisible
	"Handle" sitting exactly at the grip point, with every visible part welded
	to it (WeldConstraints) and set non-colliding, non-queryable, massless and
	shadowless. The Handle frame is the HOLD frame:
	    -Z  points away from the player (forward)
	    +Y  points up
	    +Z  faces the player's eyes (the "label" side)

	Where the model comes from (first match wins):
	  1. ReplicatedStorage/BaldiAssets/HeldItems/<ID>   a model made for holding
	  2. ReplicatedStorage/BaldiAssets/Items/<ID>       the world pickup model
	  3. a code-built placeholder (soda can, candy bar, scissors, alarm clock,
	     notebook)
	A model with no visible part (e.g. an invisible part carrying a picture on
	a BillboardGui) isn't 3D, so it is skipped.
	The collected notebooks (id NOTEBOOK) also accept a model named "Notebook".
	BaldiAssets may also sit at ReplicatedStorage/BaldiShared/BaldiAssets.

	Your own models (1 or 2):
	  - put an Attachment named "Grip" where the hand holds it, oriented like the
	    hold frame above (-Z forward, +Y up). Without one, the model's pivot is
	    the grip.
	  - they are auto-scaled so their longest side is GameConfig.HELD_ITEMS
	    .ITEMS[id].size studs. Set the attribute KeepScale = true on the model to
	    keep its own size.
	  - they are NOT recolored by skins (your art is the look). Placeholders are
	    tinted with the equipped skin color and wear its image as a label.

	look = { color = Color3?, image = string? } (the equipped skin; optional)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(script.Parent.Parent.Config.GameConfig)

local HeldItemModels = {}

-- the first-person arms and item are in this collision group; it collides with
-- nothing (registered by ServerScriptService.BaldiGame.Items.HeldItems)
HeldItemModels.NO_COLLIDE_GROUP = "HeldItemViewmodel"

local METAL = Color3.fromRGB(200, 200, 210)

local function itemCfg(itemId)
	local held = GameConfig.HELD_ITEMS
	return held and held.ITEMS and held.ITEMS[itemId] or {}
end

local function assetsRoot()
	local root = ReplicatedStorage:FindFirstChild("BaldiAssets")
	if root then
		return root
	end
	local shared = ReplicatedStorage:FindFirstChild("BaldiShared")
	return shared and shared:FindFirstChild("BaldiAssets") or nil
end

local function usable(template)
	if not template then
		return false
	end
	if template:IsA("BasePart") and template.Transparency < 1 then
		return true
	end
	for _, d in ipairs(template:GetDescendants()) do
		if d:IsA("BasePart") and d.Transparency < 1 then
			return true
		end
	end
	return false
end

-- the Studio model for an item, or nil
function HeldItemModels.template(itemId)
	local root = assetsRoot()
	if not root then
		return nil
	end
	for _, folderName in ipairs({ "HeldItems", "Items" }) do
		local folder = root:FindFirstChild(folderName)
		local template = folder and (folder:FindFirstChild(itemId)
			or (itemId == "NOTEBOOK" and folder:FindFirstChild("Notebook")))
		if usable(template) then
			return template
		end
	end
	return nil
end

-- ---------- placeholder parts ----------

local function part(model, name, size, color, cframe, shape)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if shape then
		p.Shape = shape
	end
	p.CFrame = cframe
	p.Parent = model
	return p
end

-- a flat label carrying the skin image, facing the player (+Z)
local function label(model, image, size, cframe)
	if not image or image == "" then
		return
	end
	local card = part(model, "Label", size, Color3.new(1, 1, 1), cframe)
	card.Transparency = 1
	local decal = Instance.new("Decal")
	decal.Name = "SkinImage"
	decal.Face = Enum.NormalId.Back -- +Z: toward the player's eyes
	decal.Texture = image
	decal.Parent = card
end

-- Cylinder parts run along their X axis; this stands one up along Y.
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

local PLACEHOLDERS = {}

-- soda can
function PLACEHOLDERS.BSODA(model, color, image)
	part(model, "Can", Vector3.new(1.1, 0.62, 0.62), color, UPRIGHT, Enum.PartType.Cylinder)
	part(model, "Lid", Vector3.new(0.06, 0.56, 0.56), METAL, CFrame.new(0, 0.57, 0) * UPRIGHT, Enum.PartType.Cylinder)
	part(model, "Tab", Vector3.new(0.18, 0.03, 0.1), METAL, CFrame.new(0, 0.61, 0.08))
	label(model, image, Vector3.new(0.5, 0.5, 0.05), CFrame.new(0, 0, 0.3))
end

-- candy bar
function PLACEHOLDERS.ZESTY(model, color, image)
	part(model, "Wrapper", Vector3.new(0.55, 1.05, 0.14), color, CFrame.new())
	part(model, "CrimpTop", Vector3.new(0.6, 0.08, 0.05), color:Lerp(Color3.new(1, 1, 1), 0.3), CFrame.new(0, 0.55, 0))
	part(model, "CrimpBottom", Vector3.new(0.6, 0.08, 0.05), color:Lerp(Color3.new(1, 1, 1), 0.3), CFrame.new(0, -0.55, 0))
	label(model, image, Vector3.new(0.5, 0.9, 0.05), CFrame.new(0, 0, 0.08))
end

-- safety scissors, blades pointing forward
function PLACEHOLDERS.SCISSORS(model, color)
	part(model, "BladeA", Vector3.new(0.07, 0.03, 0.85), METAL, CFrame.new(0.03, 0, -0.45) * CFrame.Angles(0, math.rad(6), 0))
	part(model, "BladeB", Vector3.new(0.07, 0.03, 0.85), METAL, CFrame.new(-0.03, 0.02, -0.45) * CFrame.Angles(0, math.rad(-6), 0))
	part(model, "Pivot", Vector3.new(0.06, 0.1, 0.1), METAL, CFrame.new(0, 0.03, -0.1) * CFrame.Angles(0, 0, math.rad(90)), Enum.PartType.Cylinder)
	part(model, "HandleA", Vector3.new(0.08, 0.26, 0.26), color, CFrame.new(0.13, 0, 0.12) * CFrame.Angles(0, 0, math.rad(90)), Enum.PartType.Cylinder)
	part(model, "HandleB", Vector3.new(0.08, 0.26, 0.26), color, CFrame.new(-0.13, 0, 0.12) * CFrame.Angles(0, 0, math.rad(90)), Enum.PartType.Cylinder)
end

-- alarm clock: body, white face toward the player, two bells
function PLACEHOLDERS.ALARM(model, color, image)
	part(model, "Body", Vector3.new(0.3, 0.7, 0.7), color, CFrame.Angles(0, math.rad(90), 0), Enum.PartType.Cylinder)
	part(model, "Face", Vector3.new(0.04, 0.6, 0.6), Color3.new(1, 1, 1), CFrame.new(0, 0, 0.15) * CFrame.Angles(0, math.rad(90), 0), Enum.PartType.Cylinder)
	part(model, "BellL", Vector3.new(0.22, 0.22, 0.22), METAL, CFrame.new(-0.22, 0.38, 0), Enum.PartType.Ball)
	part(model, "BellR", Vector3.new(0.22, 0.22, 0.22), METAL, CFrame.new(0.22, 0.38, 0), Enum.PartType.Ball)
	label(model, image, Vector3.new(0.42, 0.42, 0.05), CFrame.new(0, 0, 0.18))
end

-- notebook: cover toward the player, page block behind it, spine on the left
function PLACEHOLDERS.NOTEBOOK(model, color, image)
	part(model, "Cover", Vector3.new(0.95, 1.25, 0.05), color, CFrame.new(0, 0, 0.1))
	part(model, "Pages", Vector3.new(0.88, 1.17, 0.15), Color3.fromRGB(245, 245, 235), CFrame.new(0.02, 0, 0))
	part(model, "CoverBack", Vector3.new(0.95, 1.25, 0.05), color, CFrame.new(0, 0, -0.1))
	part(model, "CoverSpine", Vector3.new(0.06, 1.25, 0.25), color:Lerp(Color3.new(0, 0, 0), 0.25), CFrame.new(-0.47, 0, 0))
	if image and image ~= "" then
		label(model, image, Vector3.new(0.75, 0.75, 0.05), CFrame.new(0.02, 0, 0.11))
	else
		part(model, "TitleCard", Vector3.new(0.6, 0.28, 0.02), Color3.fromRGB(245, 245, 235), CFrame.new(0.02, 0.25, 0.13))
	end
end

-- Color a notebook's cover (parts named Cover / CoverBack / NotebookBase).
function HeldItemModels.tintCover(model, color)
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") and (d.Name == "Cover" or d.Name == "CoverBack" or d.Name == "NotebookBase") then
			d.Color = color
		end
	end
end

local function genericPlaceholder(model, color, image)
	part(model, "Body", Vector3.new(0.6, 0.6, 0.6), color, CFrame.new())
	label(model, image, Vector3.new(0.5, 0.5, 0.05), CFrame.new(0, 0, 0.31))
end

local function defaultColor(itemId)
	local def = GameConfig.ITEMS[itemId]
	if def and def.color then
		return Color3.fromRGB(def.color[1], def.color[2], def.color[3])
	end
	return Color3.fromRGB(200, 200, 200)
end

-- ---------- assembly ----------

local function prepare(model)
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BaseScript") or d:IsA("ModuleScript") or d:IsA("ProximityPrompt")
			or d:IsA("ClickDetector") or d:IsA("JointInstance") or d:IsA("WeldConstraint") then
			d:Destroy()
		end
	end
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
			d.Massless = true
		end
	end
end

-- longest side of everything visible, in studs
local function longestSide(model)
	local size = model:GetExtentsSize()
	return math.max(size.X, size.Y, size.Z)
end

-- Move the model so its grip sits at the origin with the hold orientation.
local function gripFrame(model, cfg)
	local grip = model:FindFirstChild("Grip", true)
	local frame
	if grip and grip:IsA("Attachment") then
		frame = grip.WorldCFrame
	else
		frame = model:GetPivot()
	end
	-- optional fix-up rotation for your own model (degrees, around the grip)
	local r = cfg.modelRotation
	if r then
		frame = frame * CFrame.Angles(math.rad(r[1] or 0), math.rad(r[2] or 0), math.rad(r[3] or 0))
	end
	return frame
end

function HeldItemModels.build(itemId, look)
	look = look or {}
	local cfg = itemCfg(itemId)
	local model = Instance.new("Model")
	model.Name = "Held_" .. itemId

	local template = HeldItemModels.template(itemId)
	if template then
		local clone = template:Clone()
		if clone:IsA("BasePart") then
			clone.Parent = model
			model.WorldPivot = clone.CFrame
		else
			local pivot = clone.WorldPivot
			for _, child in ipairs(clone:GetChildren()) do
				child.Parent = model
			end
			model:SetAttribute("KeepScale", clone:GetAttribute("KeepScale"))
			model.WorldPivot = pivot
			clone:Destroy()
		end
	else
		local builder = PLACEHOLDERS[itemId] or genericPlaceholder
		builder(model, look.color or defaultColor(itemId), look.image)
		model.WorldPivot = CFrame.new()
	end
	prepare(model)
	if itemId == "NOTEBOOK" and look.color then
		HeldItemModels.tintCover(model, look.color)
	end

	-- bring the grip to the origin
	model:PivotTo(gripFrame(model, cfg):Inverse() * model:GetPivot())
	model.WorldPivot = CFrame.new()

	-- fit to the configured size
	local target = cfg.size
	if target and not model:GetAttribute("KeepScale") then
		local longest = longestSide(model)
		if longest > 0.01 then
			model:ScaleTo(model:GetScale() * (target / longest))
		end
	end

	-- the invisible Handle at the grip; everything else welds to it
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.2, 0.2, 0.2)
	handle.Transparency = 1
	handle.Anchored = true
	handle.CanCollide = false
	handle.CanQuery = false
	handle.CanTouch = false
	handle.CastShadow = false
	handle.Massless = true
	handle.CFrame = CFrame.new()
	handle.Parent = model
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") and d ~= handle then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = handle
			weld.Part1 = d
			weld.Parent = d
		end
	end
	model.PrimaryPart = handle
	model:SetAttribute("ItemId", itemId)
	return model
end

-- Unanchor every part (for a model that hangs off a character by welds).
function HeldItemModels.unanchor(model)
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = false
		end
	end
end

return HeldItemModels
