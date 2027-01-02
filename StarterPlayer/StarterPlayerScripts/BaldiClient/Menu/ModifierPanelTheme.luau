--[[
	ModifierPanelTheme (ModuleScript, StarterPlayerScripts.BaldiClient.Menu.ModifierPanelTheme)

	EVERY look-and-feel value of the code-built Modifier panel lives here:
	colours, fonts, sizes, corner radii, strokes, wording and layout. Change a
	value, save, and the panel picks it up on the next playtest. Nothing in
	ModifierPanelBuilder hard-codes a colour, font or string.

	The panel is only built when StarterGui has no hand-made ModifiersGui. If
	you'd rather hand-build it in Studio, copy the built one out of PlayerGui
	during a playtest, paste it into StarterGui and restyle it there: from then
	on your copy is used and this file is ignored (see MODIFIER_ASSETS.md).

	Sizes:
	  - numbers ending in _SCALE are fractions of the parent (0..1)
	  - numbers ending in _PX are pixels
	  - text uses TextScaled, capped by the *_TEXT_MAX values (pixels)

	The default look is a sheet of notebook paper on a dimmed screen: cream
	paper, orange border and dark ink, matching the report cards in the menu.
]]

local Theme = {}

-- Build the panel in code when StarterGui has no ModifiersGui. Set to false
-- to go back to "no hand-made panel = Play starts a normal run".
Theme.BUILD_IF_MISSING = true

-- above the main menu (which uses the default 0) so it covers it
Theme.DISPLAY_ORDER = 20

-- ---------------------------------------------------------------- colours

Theme.COLORS = {
	backdrop = Color3.fromRGB(0, 0, 0),
	paper = Color3.fromRGB(255, 250, 235),
	paperBorder = Color3.fromRGB(204, 102, 0), -- same orange as the report cards
	ruledLine = Color3.fromRGB(170, 200, 235), -- the blue notebook lines on the header
	marginLine = Color3.fromRGB(230, 120, 120), -- the red margin line

	ink = Color3.fromRGB(30, 30, 40), -- titles
	inkDim = Color3.fromRGB(95, 95, 105), -- descriptions, subtitle
	inkBonus = Color3.fromRGB(20, 140, 40), -- "+10%"

	card = Color3.fromRGB(255, 255, 255),
	cardBorder = Color3.fromRGB(210, 200, 180),
	cardHoverBorder = Color3.fromRGB(204, 102, 0),
	iconBackground = Color3.fromRGB(240, 235, 220),

	selected = Color3.fromRGB(20, 140, 40), -- outline + tick on a picked card
	selectedTint = Color3.fromRGB(20, 140, 40), -- wash over a picked card
	selectedTick = Color3.fromRGB(255, 255, 255),

	stepperButton = Color3.fromRGB(204, 102, 0),
	stepperText = Color3.fromRGB(255, 255, 255),
	stepperCount = Color3.fromRGB(30, 30, 40),

	startButton = Color3.fromRGB(40, 170, 70),
	clearButton = Color3.fromRGB(215, 185, 30),
	backButton = Color3.fromRGB(200, 60, 50),
	buttonText = Color3.fromRGB(255, 255, 255),
	buttonStroke = Color3.fromRGB(30, 30, 40),

	scrollBar = Color3.fromRGB(204, 102, 0),
}

Theme.TRANSPARENCY = {
	backdrop = 0.45, -- 0 = solid black, 1 = invisible
	selectedTint = 0.88, -- wash over a picked card
	ruledLine = 0.2,
}

-- ------------------------------------------------------------------ fonts

Theme.FONTS = {
	heading = Font.fromEnum(Enum.Font.FredokaOne),
	cardTitle = Font.fromEnum(Enum.Font.FredokaOne),
	body = Font.fromEnum(Enum.Font.PatrickHand), -- handwriting, like notes on paper
	bonus = Font.fromEnum(Enum.Font.FredokaOne),
	button = Font.fromEnum(Enum.Font.FredokaOne),
}

-- ----------------------------------------------------------------- wording

Theme.TEXT = {
	title = "MODIFIERS",
	subtitle = "Pick any mix before the bell rings. Each one adds to your Curriculum bonus.",
	start = "START",
	clear = "CLEAR",
	back = "BACK",
	minus = "−",
	plus = "+",
	tick = "✓",
}

-- ----------------------------------------------------------------- images
-- Set an id to use an image instead of text (the image is fitted into the
-- same box, keeping its proportions). Set it to nil to go back to text.
-- Use the Image id, not the Decal id: a Decal id shows up blank.

Theme.IMAGES = {
	title = "rbxassetid://117526261024190", -- "Modifiers" heading
	start = "rbxassetid://91287384003326",
	clear = "rbxassetid://106448962364112",
	back = "rbxassetid://119394385280841",
}

-- ----------------------------------------------------------------- layout

Theme.PANEL = {
	SIZE_SCALE = Vector2.new(0.86, 0.88), -- of the screen
	ASPECT = 1.55, -- width / height; keeps it from going too wide on ultrawide
	CORNER_PX = 18,
	BORDER_PX = 4,
	PADDING_PX = 18,

	HEADER_SCALE = 0.15, -- of the panel height
	FOOTER_SCALE = 0.12,
	TITLE_TEXT_MAX = 56,
	SUBTITLE_TEXT_MAX = 26,
	RULED_LINES = 2, -- blue lines under the header (0 = none)
	MARGIN_LINE = true, -- red line down the left edge
}

Theme.GRID = {
	COLUMNS = 3, -- cards per row on a wide screen
	NARROW_COLUMNS = 2, -- ...and on a narrow one (phones in portrait, small windows)
	NARROW_BELOW_PX = 640, -- list width that counts as narrow
	CARD_ASPECT = 2.3, -- card width / height
	GAP_PX = 12,
	SCROLLBAR_PX = 8,
}

Theme.CARD = {
	CORNER_PX = 12,
	BORDER_PX = 2,
	SELECTED_BORDER_PX = 4,
	PADDING_PX = 10,

	ICON_SCALE = 0.85, -- icon height, as a fraction of the card's inner height (it stays square)
	TITLE_HEIGHT_SCALE = 0.3,
	DESCRIPTION_HEIGHT_SCALE = 0.48,
	BONUS_HEIGHT_SCALE = 0.22,
	TITLE_TEXT_MAX = 26,
	DESCRIPTION_TEXT_MAX = 20,
	BONUS_TEXT_MAX = 22,

	TICK_SIZE_PX = 30, -- the round badge in the corner of a picked card
	HOVER_SECONDS = 0.12,
}

Theme.STEPPER = { -- Randomizer's  −  12  +  (bottom-right of its card)
	WIDTH_SCALE = 0.3, -- of the card width; split evenly between − count +
	BUTTON_TEXT_MAX = 28,
	COUNT_TEXT_MAX = 26,
	CORNER_PX = 8,
}

Theme.BUTTONS = {
	HEIGHT_SCALE = 0.8, -- of the footer
	WIDTH_SCALE = 0.15, -- of the panel width, each
	CORNER_PX = 12,
	STROKE_PX = 2,
	TEXT_MAX = 30,
	GAP_PX = 12,
	TOTAL_BONUS_TEXT_MAX = 30,
}

return Theme
