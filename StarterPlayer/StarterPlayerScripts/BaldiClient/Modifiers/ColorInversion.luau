--[[
	ColorInversion (ModuleScript, StarterPlayerScripts.BaldiClient.Modifiers.ColorInversion)

	Client half of the Color Inversion modifier: the whole 3D view turns
	into a photo negative while the modifier is active. UI is never touched
	(post effects only apply to the 3D world).

	How: a ColorCorrectionEffect with Contrast = -2. Contrast scales every
	channel around mid grey, roughly c' = (c - 0.5) * (1 + Contrast) + 0.5,
	so -2 gives c' = 1 - c: a true per-pixel inversion of everything on
	screen, textures, clothing, lighting and sky included. That is the only
	way Roblox can invert pixels; changing part colours can't invert
	textures or light.

	Every PostEffect you put in BaldiAssets.Modifiers.ColorInversion (see
	MODIFIER_ASSETS.md) is cloned into Lighting as before. If none of them is
	a ColorCorrectionEffect, the default one above is built here, so the
	modifier works with an empty folder. Clones and the default are destroyed
	when it clears. The originals are never touched.

	While active, Lighting gets the attribute TmodWorldInverted = true
	(client only) so other effects can react: "It's still you." uses it to
	keep its clone the opposite of the world.
]]

local Lighting = game:GetService("Lighting")

local ColorInversion = {}

local WORLD_INVERTED = "TmodWorldInverted"

local clones = {}

function ColorInversion.stop(_env)
	for _, clone in ipairs(clones) do
		clone:Destroy()
	end
	clones = {}
	Lighting:SetAttribute(WORLD_INVERTED, nil)
end

function ColorInversion.start(env)
	ColorInversion.stop(env) -- never leave a second set behind
	clones = env.assets.cloneEffects("ColorInversion", Lighting)

	local hasColorCorrection = false
	for _, clone in ipairs(clones) do
		if clone:IsA("ColorCorrectionEffect") then
			hasColorCorrection = true
			break
		end
	end
	if not hasColorCorrection then
		local effect = Instance.new("ColorCorrectionEffect")
		effect.Name = "Modifier_ColorInversion_Default"
		effect.Contrast = -2 -- c' = 1 - c
		effect.Brightness = 0
		effect.Saturation = 0
		effect.TintColor = Color3.new(1, 1, 1)
		effect.Enabled = true
		effect.Parent = Lighting
		table.insert(clones, effect)
	end
	Lighting:SetAttribute(WORLD_INVERTED, true)
end

return ColorInversion
