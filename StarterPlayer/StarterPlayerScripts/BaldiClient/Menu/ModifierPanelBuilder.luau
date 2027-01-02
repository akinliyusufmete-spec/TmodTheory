--[[
	ModifierPanelBuilder (ModuleScript, StarterPlayerScripts.BaldiClient.Menu.ModifierPanelBuilder)

	Builds a ModifiersGui in code, for when StarterGui has no hand-made one.
	It creates exactly the instances MODIFIER_ASSETS.md section 1 lists, with
	the same names, so ModifierMenuController drives it like a hand-built one:

	  ModifiersGui (ScreenGui)
	    Backdrop           dims the screen and eats clicks meant for the menu
	    Panel
	      Heading, Subtitle, RuledLine1.., MarginLine     (decoration)
	      List (ScrollingFrame + UIGridLayout)
	        CardTemplate   Visible = false; the controller clones it per modifier
	        Randomizer     a CardTemplate copy with Minus / Count / Plus added
	      TotalBonus, BackButton, ClearButton, StartButton

	Every card has Icon, Title, Description, Bonus, Selected and Toggle as
	direct children (the controller looks them up with FindFirstChild).

	All colours, fonts, sizes and words come from ModifierPanelTheme. This file
	only decides where things go.

	  build(playerGui) -> ScreenGui   parented to playerGui, Enabled = false
]]

local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModifierConfig = require(ReplicatedStorage:WaitForChild("BaldiShared"):WaitForChild("Config"):WaitForChild("ModifierConfig"))
local Theme = require(script.Parent:WaitForChild("ModifierPanelTheme"))

local ModifierPanelBuilder = {}

local GUI_NAME = "ModifiersGui"

-- z layers inside a card (siblings, ZIndexBehavior.Sibling)
local Z_CONTENT = 1
local Z_SELECTED = 5
local Z_TOGGLE = 10
local Z_STEPPER = 20 -- above Toggle so − and + get their own clicks

local COLORS = Theme.COLORS
local FONTS = Theme.FONTS
local TEXT = Theme.TEXT

-- ---------------------------------------------------------------- helpers

local function make(className, props, children)
	local object = Instance.new(className)
	local parent = props.Parent
	props.Parent = nil
	for key, value in pairs(props) do
		object[key] = value
	end
	for _, childObject in ipairs(children or {}) do
		childObject.Parent = object
	end
	object.Parent = parent
	return object
end

local function corner(px)
	return make("UICorner", { CornerRadius = UDim.new(0, px) })
end

local function stroke(color, px, name)
	return make("UIStroke", {
		Name = name or "UIStroke",
		Color = color,
		Thickness = px,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function maxText(px)
	return make("UITextSizeConstraint", { MaxTextSize = px, MinTextSize = 6 })
end

-- a transparent, scaled text label
local function label(props)
	local object = make("TextLabel", {
		Name = props.Name,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = props.Text or "",
		TextColor3 = props.Color,
		FontFace = props.Font,
		TextScaled = true,
		TextWrapped = true,
		TextXAlignment = props.XAlign or Enum.TextXAlignment.Left,
		TextYAlignment = props.YAlign or Enum.TextYAlignment.Center,
		AnchorPoint = props.AnchorPoint or Vector2.zero,
		Position = props.Position,
		Size = props.Size,
		ZIndex = props.ZIndex or Z_CONTENT,
		Parent = props.Parent,
	}, { maxText(props.MaxText) })
	return object
end

-- an image in place of a text button / label, fitted into the same box
local function imageButton(props)
	return make("ImageButton", {
		Name = props.Name,
		AutoButtonColor = true,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Image = props.Image,
		ScaleType = Enum.ScaleType.Fit,
		AnchorPoint = props.AnchorPoint or Vector2.zero,
		Position = props.Position,
		Size = props.Size,
		ZIndex = props.ZIndex or Z_CONTENT,
		Parent = props.Parent,
	})
end

local function button(props)
	if props.Image then
		return imageButton(props)
	end
	return make("TextButton", {
		Name = props.Name,
		AutoButtonColor = true,
		BackgroundColor3 = props.Color,
		BorderSizePixel = 0,
		Text = props.Text,
		TextColor3 = props.TextColor or COLORS.buttonText,
		FontFace = props.Font or FONTS.button,
		TextScaled = true,
		AnchorPoint = props.AnchorPoint or Vector2.zero,
		Position = props.Position,
		Size = props.Size,
		ZIndex = props.ZIndex or Z_CONTENT,
		Parent = props.Parent,
	}, {
		corner(props.Corner or Theme.BUTTONS.CORNER_PX),
		maxText(props.MaxText or Theme.BUTTONS.TEXT_MAX),
		make("UIPadding", {
			PaddingTop = UDim.new(0.12, 0),
			PaddingBottom = UDim.new(0.12, 0),
			PaddingLeft = UDim.new(0, 6),
			PaddingRight = UDim.new(0, 6),
		}),
	})
end

-- ------------------------------------------------------------------ cards

--[[
	Card layout, all in the card's own scale so a clone fits any cell size:

	  +------------------------------------------------+
	  |  +------+  Title                           (✓) |
	  |  | Icon |  Description over two or three       |
	  |  |      |  lines of handwriting                 |
	  |  +------+  Bonus                  [ − ][12][ + ] |
	  +------------------------------------------------+

	The grid keeps every cell at CARD.ASPECT, so the icon's width in card
	scale is ICON_SCALE / CARD_ASPECT (minus the padding it loses).
]]
local CARD = Theme.CARD
local PAD = CARD.PADDING_PX
local ASPECT = Theme.GRID.CARD_ASPECT
local ICON = CARD.ICON_SCALE
local ICON_W = UDim.new(ICON / ASPECT, -2 * ICON * PAD) -- = the icon's pixel height
local TEXT_X = UDim.new(ICON / ASPECT, 2 * PAD - 2 * ICON * PAD)
local TEXT_W = UDim.new(1 - ICON / ASPECT, -3 * PAD + 2 * ICON * PAD)

-- a row of the text column: starts `from` and is `height` of the inner height
local function rowY(from)
	return UDim.new(from, PAD * (1 - 2 * from))
end
local function rowH(height)
	return UDim.new(height, -2 * PAD * height)
end

local TITLE_H = CARD.TITLE_HEIGHT_SCALE
local DESC_H = CARD.DESCRIPTION_HEIGHT_SCALE
local BONUS_H = CARD.BONUS_HEIGHT_SCALE

local function buildCardTemplate()
	local card = make("Frame", {
		Name = "CardTemplate",
		Visible = false,
		BackgroundColor3 = COLORS.card,
		BorderSizePixel = 0,
	}, {
		corner(CARD.CORNER_PX),
		stroke(COLORS.cardBorder, CARD.BORDER_PX, "Border"),
	})

	make("ImageLabel", {
		Name = "Icon",
		BackgroundColor3 = COLORS.iconBackground,
		BorderSizePixel = 0,
		ScaleType = Enum.ScaleType.Fit,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, PAD, 0.5, 0),
		Size = UDim2.new(ICON_W, UDim.new(ICON, -2 * ICON * PAD)),
		ZIndex = Z_CONTENT,
		Parent = card,
	}, { corner(CARD.CORNER_PX - 4) })

	label({
		Name = "Title",
		Color = COLORS.ink,
		Font = FONTS.cardTitle,
		MaxText = CARD.TITLE_TEXT_MAX,
		-- leave room on the right for the tick badge
		Position = UDim2.new(TEXT_X, rowY(0)),
		Size = UDim2.new(TEXT_W - UDim.new(0, CARD.TICK_SIZE_PX), rowH(TITLE_H)),
		Parent = card,
	})
	label({
		Name = "Description",
		Color = COLORS.inkDim,
		Font = FONTS.body,
		MaxText = CARD.DESCRIPTION_TEXT_MAX,
		YAlign = Enum.TextYAlignment.Top,
		Position = UDim2.new(TEXT_X, rowY(TITLE_H)),
		Size = UDim2.new(TEXT_W, rowH(DESC_H)),
		Parent = card,
	})
	label({
		Name = "Bonus",
		Color = COLORS.inkBonus,
		Font = FONTS.bonus,
		MaxText = CARD.BONUS_TEXT_MAX,
		Position = UDim2.new(TEXT_X, rowY(TITLE_H + DESC_H)),
		Size = UDim2.new(TEXT_W, rowH(BONUS_H)),
		Parent = card,
	})

	-- shown while picked: a green wash, a thick outline and a tick badge
	make("Frame", {
		Name = "Selected",
		Visible = false,
		BackgroundColor3 = COLORS.selectedTint,
		BackgroundTransparency = Theme.TRANSPARENCY.selectedTint,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = Z_SELECTED,
		Parent = card,
	}, {
		corner(CARD.CORNER_PX),
		stroke(COLORS.selected, CARD.SELECTED_BORDER_PX),
		make("TextLabel", {
			Name = "Tick",
			BackgroundColor3 = COLORS.selected,
			BorderSizePixel = 0,
			Text = TEXT.tick,
			TextColor3 = COLORS.selectedTick,
			FontFace = FONTS.bonus,
			TextScaled = true,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -PAD / 2, 0, PAD / 2),
			Size = UDim2.fromOffset(CARD.TICK_SIZE_PX, CARD.TICK_SIZE_PX),
		}, { make("UICorner", { CornerRadius = UDim.new(0.5, 0) }) }),
	})

	-- the whole card is the button
	make("TextButton", {
		Name = "Toggle",
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		Size = UDim2.fromScale(1, 1),
		ZIndex = Z_TOGGLE,
		Parent = card,
	})

	return card
end

-- Randomizer: a template copy plus a − count + stepper at the bottom right
local function buildRandomizerCard(template)
	local card = template:Clone()
	card.Name = "Randomizer"
	card.Visible = true
	card.LayoutOrder = table.find(ModifierConfig.ORDER, "Randomizer") or 0

	local width = Theme.STEPPER.WIDTH_SCALE
	local third = width / 3
	local y = rowY(TITLE_H + DESC_H)
	local h = rowH(BONUS_H)
	local right = -PAD

	-- the bonus text stops where the stepper starts
	local bonus = card:FindFirstChild("Bonus")
	bonus.Size = UDim2.new(TEXT_W - UDim.new(width, 0), h)

	button({
		Name = "Minus",
		Text = TEXT.minus,
		Color = COLORS.stepperButton,
		TextColor = COLORS.stepperText,
		MaxText = Theme.STEPPER.BUTTON_TEXT_MAX,
		Corner = Theme.STEPPER.CORNER_PX,
		Position = UDim2.new(UDim.new(1 - width, right), y),
		Size = UDim2.new(UDim.new(third, 0), h),
		ZIndex = Z_STEPPER,
		Parent = card,
	})
	label({
		Name = "Count",
		Text = "1",
		Color = COLORS.stepperCount,
		Font = FONTS.bonus,
		MaxText = Theme.STEPPER.COUNT_TEXT_MAX,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.new(UDim.new(1 - 2 * third, right), y),
		Size = UDim2.new(UDim.new(third, 0), h),
		ZIndex = Z_STEPPER,
		Parent = card,
	})
	button({
		Name = "Plus",
		Text = TEXT.plus,
		Color = COLORS.stepperButton,
		TextColor = COLORS.stepperText,
		MaxText = Theme.STEPPER.BUTTON_TEXT_MAX,
		Corner = Theme.STEPPER.CORNER_PX,
		Position = UDim2.new(UDim.new(1 - third, right), y),
		Size = UDim2.new(UDim.new(third, 0), h),
		ZIndex = Z_STEPPER,
		Parent = card,
	})
	return card
end

-- border lights up while the mouse is over a card or the gamepad is on it
local function hookHover(card)
	local toggle = card:FindFirstChild("Toggle")
	local border = card:FindFirstChild("Border")
	if not (toggle and border and toggle:IsA("GuiButton")) then
		return
	end
	local info = TweenInfo.new(CARD.HOVER_SECONDS)
	local function set(color)
		TweenService:Create(border, info, { Color = color }):Play()
	end
	toggle.MouseEnter:Connect(function()
		set(COLORS.cardHoverBorder)
	end)
	toggle.MouseLeave:Connect(function()
		set(COLORS.cardBorder)
	end)
	toggle.SelectionGained:Connect(function()
		set(COLORS.cardHoverBorder)
	end)
	toggle.SelectionLost:Connect(function()
		set(COLORS.cardBorder)
	end)
end

-- ------------------------------------------------------------------- list

local function buildList(panel, top, bottom)
	local grid = Theme.GRID
	local list = make("ScrollingFrame", {
		Name = "List",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.new(0, Theme.PANEL.PADDING_PX, top, 0),
		Size = UDim2.new(1, -2 * Theme.PANEL.PADDING_PX, 1 - top - bottom, 0),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = grid.SCROLLBAR_PX,
		ScrollBarImageColor3 = COLORS.scrollBar,
		VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
		Parent = panel,
	}, {
		make("UIPadding", {
			PaddingTop = UDim.new(0, grid.GAP_PX / 2),
			PaddingBottom = UDim.new(0, grid.GAP_PX),
			PaddingLeft = UDim.new(0, 2), -- room for the hover outline
			PaddingRight = UDim.new(0, 2),
		}),
	})
	local layout = make("UIGridLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		CellPadding = UDim2.fromOffset(grid.GAP_PX, grid.GAP_PX),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Parent = list,
	})

	-- cells are a fraction of the list's width, and the UIAspectRatioConstraint
	-- inside the grid keeps every card at CARD_ASPECT. Both are plain
	-- properties, so a copy of this GUI saved into StarterGui keeps working.
	make("UIAspectRatioConstraint", {
		AspectRatio = ASPECT,
		AspectType = Enum.AspectType.ScaleWithParentSize, -- the default (FitWithinMaxSize) squashes cells to 0
		DominantAxis = Enum.DominantAxis.Width,
		Parent = layout,
	})
	local function setColumns(columns)
		local gap = grid.GAP_PX * (columns - 1) / columns
		layout.CellSize = UDim2.new(1 / columns, -math.ceil(gap), 0, 0)
	end
	setColumns(grid.COLUMNS)
	-- narrow screens get fewer columns (only while this builder's copy is live)
	list:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		local width = list.AbsoluteSize.X
		if width > 0 then
			setColumns(width < grid.NARROW_BELOW_PX and grid.NARROW_COLUMNS or grid.COLUMNS)
		end
	end)

	-- cards the controller clones in later get the hover outline too
	list.ChildAdded:Connect(function(object)
		if object:IsA("GuiObject") then
			hookHover(object)
		end
	end)

	local template = buildCardTemplate()
	template.Parent = list
	buildRandomizerCard(template).Parent = list
	return list
end

-- ----------------------------------------------------------------- header

local function buildHeader(panel, height)
	local pad = Theme.PANEL.PADDING_PX
	if Theme.IMAGES.title then
		make("ImageLabel", {
			Name = "Heading",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Image = Theme.IMAGES.title,
			ScaleType = Enum.ScaleType.Fit,
			Position = UDim2.new(0, pad * 2, 0, pad / 2),
			Size = UDim2.new(1, -pad * 4, height * 0.55, -pad / 2),
			Parent = panel,
		})
	else
		label({
			Name = "Heading",
			Text = TEXT.title,
			Color = COLORS.ink,
			Font = FONTS.heading,
			MaxText = Theme.PANEL.TITLE_TEXT_MAX,
			Position = UDim2.new(0, pad * 2, 0, pad / 2),
			Size = UDim2.new(1, -pad * 4, height * 0.55, -pad / 2),
			Parent = panel,
		})
	end
	label({
		Name = "Subtitle",
		Text = TEXT.subtitle,
		Color = COLORS.inkDim,
		Font = FONTS.body,
		MaxText = Theme.PANEL.SUBTITLE_TEXT_MAX,
		Position = UDim2.new(0, pad * 2, height * 0.55, 0),
		Size = UDim2.new(1, -pad * 4, height * 0.4, 0),
		Parent = panel,
	})
	-- notebook decoration: blue ruled lines under the header, red margin line
	for i = 1, Theme.PANEL.RULED_LINES do
		make("Frame", {
			Name = "RuledLine" .. i,
			BackgroundColor3 = COLORS.ruledLine,
			BackgroundTransparency = Theme.TRANSPARENCY.ruledLine,
			BorderSizePixel = 0,
			Position = UDim2.new(0, 0, height, (i - 1) * 4),
			Size = UDim2.new(1, 0, 0, 2),
			Parent = panel,
		})
	end
	if Theme.PANEL.MARGIN_LINE then
		make("Frame", {
			Name = "MarginLine",
			BackgroundColor3 = COLORS.marginLine,
			BorderSizePixel = 0,
			Position = UDim2.new(0, pad * 1.25, 0, 0),
			Size = UDim2.new(0, 2, height, 0),
			Parent = panel,
		})
	end
end

-- ----------------------------------------------------------------- footer

local function buildFooter(panel, height)
	local b = Theme.BUTTONS
	local pad = Theme.PANEL.PADDING_PX
	local buttonH = UDim.new(height * b.HEIGHT_SCALE, 0)
	local centreY = UDim.new(1 - height / 2, -pad / 2)

	-- right to left: Start, Clear, Back
	local order = {
		{ name = "StartButton", text = TEXT.start, color = COLORS.startButton, image = Theme.IMAGES.start },
		{ name = "ClearButton", text = TEXT.clear, color = COLORS.clearButton, image = Theme.IMAGES.clear },
		{ name = "BackButton", text = TEXT.back, color = COLORS.backButton, image = Theme.IMAGES.back },
	}
	for i, spec in ipairs(order) do
		local step = i - 1
		local made = button({
			Name = spec.name,
			Text = spec.text,
			Color = spec.color,
			Image = spec.image,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(UDim.new(1 - step * b.WIDTH_SCALE, -pad - step * b.GAP_PX), centreY),
			Size = UDim2.new(UDim.new(b.WIDTH_SCALE, 0), buttonH),
			Parent = panel,
		})
		if not spec.image then
			stroke(COLORS.buttonStroke, b.STROKE_PX).Parent = made
		end
	end

	-- TotalBonus fills what's left of the row, left of the buttons
	local buttonsWidth = UDim.new(#order * b.WIDTH_SCALE, (#order - 1) * b.GAP_PX)
	label({
		Name = "TotalBonus",
		Text = "Total bonus +0%",
		Color = COLORS.inkBonus,
		Font = FONTS.bonus,
		MaxText = b.TOTAL_BONUS_TEXT_MAX,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(UDim.new(0, pad * 2), centreY),
		Size = UDim2.new(UDim.new(1, -pad * 4) - buttonsWidth, buttonH),
		Parent = panel,
	})
end

-- ------------------------------------------------------------------ build

function ModifierPanelBuilder.build(playerGui)
	local p = Theme.PANEL

	local gui = make("ScreenGui", {
		Name = GUI_NAME,
		ResetOnSpawn = false,
		Enabled = false,
		IgnoreGuiInset = true,
		DisplayOrder = Theme.DISPLAY_ORDER,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	})

	-- a button, not a Frame, so it swallows clicks aimed at the menu under it
	make("TextButton", {
		Name = "Backdrop",
		AutoButtonColor = false,
		Selectable = false,
		Text = "",
		BackgroundColor3 = COLORS.backdrop,
		BackgroundTransparency = Theme.TRANSPARENCY.backdrop,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Parent = gui,
	})

	local panel = make("Frame", {
		Name = "Panel",
		BackgroundColor3 = COLORS.paper,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(p.SIZE_SCALE.X, p.SIZE_SCALE.Y),
		ZIndex = 2,
		Parent = gui,
	}, {
		corner(p.CORNER_PX),
		stroke(COLORS.paperBorder, p.BORDER_PX),
		make("UIAspectRatioConstraint", {
			AspectRatio = p.ASPECT,
			AspectType = Enum.AspectType.FitWithinMaxSize,
		}),
	})

	buildHeader(panel, p.HEADER_SCALE)
	buildList(panel, p.HEADER_SCALE + 0.015, p.FOOTER_SCALE)
	buildFooter(panel, p.FOOTER_SCALE)

	gui.Parent = playerGui
	return gui
end

return ModifierPanelBuilder
