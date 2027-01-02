--[[
	ColorInverter (ModuleScript, ReplicatedStorage.BaldiShared.Modules.ColorInverter)

	Inverts the colours of a model in the world: every BasePart.Color becomes
	Color3.new(1 - r, 1 - g, 1 - b). Real screen-space inversion isn't
	possible in Roblox (Highlights have no blend modes, and a ViewportFrame
	can't invert what's behind it), so this works on the parts themselves.

	Works from a LocalScript (only that client sees it) or a server script
	(replicates to everyone): it just sets properties.

	  local ColorInverter = require(ReplicatedStorage.BaldiShared.Modules.ColorInverter)

	  local undo = ColorInverter.bind(model)
	  -- every BasePart under model is inverted now, and so is any part that
	  -- loads later (accessories, a late R15 limb...)
	  undo() -- stop listening and put every original colour back

	  local removeHighlight = ColorInverter.highlight(model)  -- optional extra
	  removeHighlight()

	  ColorInverter.invertColor(color) -> Color3   the maths, on its own

	What is skipped, on purpose: Decal, Texture, Shirt, Pants, ShirtGraphic,
	SurfaceAppearance, and the Color of a MeshPart that has a TextureID. Those
	colours are tints that MULTIPLY with a texture, so inverting a white tint
	would turn the whole texture black.

	BodyColors IS inverted (and restored): on a character it re-applies the
	skin colours to the limbs, so leaving it alone could undo the inversion.

	Originals live in a weak-keyed table, so a part is never inverted twice
	(even if two binds cover it) and a destroyed part is simply forgotten.
]]

local ColorInverter = {}

-- [Instance] = original colour (Color3), or { property = Color3 } for BodyColors
local originals = setmetatable({}, { __mode = "k" })

local BODY_COLOR_PROPERTIES = {
	"HeadColor3",
	"TorsoColor3",
	"LeftArmColor3",
	"RightArmColor3",
	"LeftLegColor3",
	"RightLegColor3",
}

function ColorInverter.invertColor(color: Color3): Color3
	return Color3.new(1 - color.R, 1 - color.G, 1 - color.B)
end

local invertColor = ColorInverter.invertColor

-- a MeshPart's Color tints its texture: leave those alone
local function isTexturedMesh(part: BasePart): boolean
	return part:IsA("MeshPart") and part.TextureID ~= ""
end

-- invert one instance if it's something we handle and it isn't inverted yet.
-- Returns true if it is now inverted by us.
local function invert(item: Instance): boolean
	if originals[item] then
		return false -- already inverted: never twice
	end
	if item:IsA("BasePart") then
		if isTexturedMesh(item) then
			return false
		end
		originals[item] = item.Color
		item.Color = invertColor(item.Color)
		return true
	elseif item:IsA("BodyColors") then
		local saved = {}
		for _, property in ipairs(BODY_COLOR_PROPERTIES) do
			saved[property] = item[property]
			item[property] = invertColor(item[property])
		end
		originals[item] = saved
		return true
	end
	return false
end

local function restore(item: Instance)
	local saved = originals[item]
	if saved == nil then
		return
	end
	originals[item] = nil
	if item:IsA("BodyColors") then
		for property, color in pairs(saved) do
			item[property] = color
		end
	else
		(item :: BasePart).Color = saved
	end
end

--[[
	bind(model) -> undo()
	Inverts every BasePart (and BodyColors) under `model` now and as they're
	added. undo() disconnects and restores exactly what this bind inverted.
	Calling undo() more than once is harmless.
]]
function ColorInverter.bind(model: Instance): () -> ()
	local mine = setmetatable({}, { __mode = "k" }) -- what THIS bind inverted

	local function take(item: Instance)
		if invert(item) then
			mine[item] = true
		end
	end

	take(model)
	for _, item in ipairs(model:GetDescendants()) do
		take(item)
	end
	local connection = model.DescendantAdded:Connect(take)

	local undone = false
	return function()
		if undone then
			return
		end
		undone = true
		connection:Disconnect()
		for item in pairs(mine) do
			restore(item)
		end
		table.clear(mine)
	end
end

--[[
	highlight(model, options?) -> remove()
	Optional stylised "negative" look: a Highlight with no fill and an
	inverted outline that draws on top of everything (so it also shows
	through walls). options:
	  color         Color3 to invert for the outline (default white -> black)
	  transparency  OutlineTransparency (default 0)
	remove() destroys it.
]]
function ColorInverter.highlight(model: Instance, options: { color: Color3?, transparency: number? }?): () -> ()
	local opts = options or {}
	local highlight = Instance.new("Highlight")
	highlight.Name = "ColorInverterHighlight"
	highlight.FillTransparency = 1
	highlight.OutlineColor = invertColor(opts.color or Color3.new(1, 1, 1))
	highlight.OutlineTransparency = opts.transparency or 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Adornee = if model:IsA("Model") or model:IsA("BasePart") then model else nil
	highlight.Parent = model

	return function()
		highlight:Destroy()
	end
end

return ColorInverter
