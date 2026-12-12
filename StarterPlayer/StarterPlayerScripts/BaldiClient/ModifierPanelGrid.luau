--[[
	ModifierPanelGrid (ModuleScript, StarterPlayerScripts.BaldiClient.ModifierPanelGrid)

	Sizes the Modifier panel's cards in pixels from the width of Panel.List.
	A UIGridLayout inside a ScrollingFrame can't use scale cell sizes (scale is
	measured against the canvas, which grows with the cards, so they collapse
	to nothing), so the cell size is worked out here and kept up to date when
	the window resizes.

	Tune it from Studio with attributes on Panel.List's UIGridLayout (each one
	falls back to ModifierPanelTheme.GRID when it isn't set):
	  Columns         cards per row                  (GRID.COLUMNS)
	  NarrowColumns   cards per row on narrow lists  (GRID.NARROW_COLUMNS)
	  NarrowBelowPx   list width that counts as narrow (GRID.NARROW_BELOW_PX)
	  CardAspect      card width / height            (GRID.CARD_ASPECT)
	The gap between cards is the layout's own CellPadding.

	  attach(list)   start sizing; safe to call more than once
]]

local Theme = require(script.Parent:WaitForChild("ModifierPanelTheme"))

local ModifierPanelGrid = {}

local attached = setmetatable({}, { __mode = "k" })

local function attribute(layout, name, fallback)
	local value = layout:GetAttribute(name)
	if type(value) == "number" and value > 0 then
		return value
	end
	return fallback
end

function ModifierPanelGrid.attach(list)
	if not list or attached[list] then
		return
	end
	local layout = list:FindFirstChildWhichIsA("UIGridLayout")
	if not layout then
		return
	end
	attached[list] = true

	-- an aspect constraint inside the layout would fight the pixel sizes
	for _, child in ipairs(layout:GetChildren()) do
		if child:IsA("UIAspectRatioConstraint") then
			child:Destroy()
		end
	end

	local grid = Theme.GRID
	local function resize()
		local width = list.AbsoluteSize.X
		if width <= 0 then
			return
		end
		local padding = list:FindFirstChildWhichIsA("UIPadding")
		if padding then
			width -= padding.PaddingLeft.Offset + padding.PaddingRight.Offset
		end
		if list:IsA("ScrollingFrame") then
			width -= list.ScrollBarThickness
		end
		local narrowBelow = attribute(layout, "NarrowBelowPx", grid.NARROW_BELOW_PX)
		local columns = math.floor(width < narrowBelow and attribute(layout, "NarrowColumns", grid.NARROW_COLUMNS)
			or attribute(layout, "Columns", grid.COLUMNS))
		columns = math.max(columns, 1)
		local gap = layout.CellPadding.X.Offset
		local cellW = math.floor((width - gap * (columns - 1)) / columns)
		local aspect = attribute(layout, "CardAspect", grid.CARD_ASPECT)
		layout.CellSize = UDim2.fromOffset(math.max(cellW, 1), math.max(math.floor(cellW / aspect), 1))
	end
	list:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	layout:GetAttributeChangedSignal("Columns"):Connect(resize)
	layout:GetAttributeChangedSignal("NarrowColumns"):Connect(resize)
	layout:GetAttributeChangedSignal("CardAspect"):Connect(resize)
	resize()
end

return ModifierPanelGrid
