--[[
	ChainManager (ModuleScript, StarterPlayerScripts.BaldiClient.Items.ChainManager)

	Gives every ChainAnchor Attachment in the workspace a swinging chain. Each
	client simulates every chain it can see on its own (ChainSim), so nothing
	is physically simulated or replicated: the server only puts the accessory
	on the character (AvatarAccessories), and the chain appears for everyone.

	Instances it reads, in ReplicatedStorage.BaldiShared.BaldiAssets (kept in
	the place, not in Rojo):
	  ChainLink                      MeshPart  one link; pivot at its center, long axis Y
	  ChainTips                      Folder    optional hanging items (Models with a
	                                           PrimaryPart, pivot at the connection point)
	  ChainCharms                    Folder    charms (Models) that hang below a tip
	  <Accessory>.Handle.ChainAnchor Attachment where the chain hangs from

	ChainAnchor attributes (all optional, tune them live in Studio):
	  Links (6)  Spacing (0.6)  Tip ("")  TipWeight (3)
	  Damping (0.98)  Iterations (8)  Gravity (60, studs/s^2 downwards)
	  Charm ("")  a model in ChainCharms, set by the server from the equipped
	              CHARM. Its PinPlacementAttachment snaps onto the tip's
	              PinPlacementAttachment, and it swings as part of the tip.

	A chain more than LOD_DISTANCE studs from the camera freezes until you get
	close again.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local ChainSim = require(script.Parent:WaitForChild("ChainSim"))
local shared = ReplicatedStorage:WaitForChild("BaldiShared")
local chainAssets = shared:WaitForChild("BaldiAssets")
local GameConfig = require(shared:WaitForChild("Config"):WaitForChild("GameConfig"))

local ANCHOR_NAME = "ChainAnchor"
local LINK_TEMPLATE = "ChainLink"
local TIPS_FOLDER = "ChainTips"
local CHARMS_FOLDER = "ChainCharms"
local HOOK_NAME = "PinPlacementAttachment" -- on the tip, and on every charm
local LOD_DISTANCE = 150

local DEFAULTS = {
	Links = 6,
	Spacing = 0.6,
	TipWeight = 3,
	Damping = 0.98,
	Iterations = 8,
	Gravity = 60,
}

-- body spheres that keep the chain out of the torso (R15 and R6)
local BODY_RADII = { UpperTorso = 1.1, LowerTorso = 0.9, Torso = 1.2 }

local ChainManager = {}

local function attr(anchor, name)
	local value = anchor:GetAttribute(name)
	if type(value) == "number" then
		return value
	end
	return DEFAULTS[name]
end

-- A sphere never reaches past the anchor: anchors sit on the body's surface
-- (an R6 WaistFrontAttachment is ~1.1 studs from the Torso's center), and a
-- sphere around the anchor would shove the whole chain out sideways.
local function collidersFor(character, anchor)
	local list = {}
	for name, radius in pairs(BODY_RADII) do
		local part = character:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			local reach = (anchor.WorldPosition - part.Position).Magnitude * 0.9
			table.insert(list, { part = part, radius = math.min(radius, reach) })
		end
	end
	return list
end

local warnedNoLink = false
local function linkTemplate()
	local template = chainAssets:FindFirstChild(LINK_TEMPLATE)
	if template and template:IsA("BasePart") then
		return template
	end
	if not warnedNoLink then
		warnedNoLink = true
		warn("[ChainManager] BaldiAssets." .. LINK_TEMPLATE .. " (a MeshPart) is missing; chains are hidden")
	end
	return nil
end

local function findHook(root)
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("Attachment") and d.Name == HOOK_NAME then
			return d
		end
	end
	return nil
end

local function cloneFrom(folderName, name)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	local folder = chainAssets:FindFirstChild(folderName)
	local source = folder and folder:FindFirstChild(name)
	if source and source:IsA("PVInstance") then
		return source:Clone()
	end
	warn(("[ChainManager] no %q in BaldiAssets.%s"):format(name, folderName))
	return nil
end

-- Hang the anchor's charm on the tip: the charm's own hook goes where the
-- tip's hook is, and the charm becomes part of the tip so it swings with it.
local function addCharm(anchor, tip)
	local charm = cloneFrom(CHARMS_FOLDER, anchor:GetAttribute("Charm"))
	if not charm then
		return
	end
	local hook, own = findHook(tip), findHook(charm)
	if not (hook and own and tip:IsA("Model")) then
		warn(("[ChainManager] charm %q needs a %s on both the tip Model and the charm"):format(charm.Name, HOOK_NAME))
		charm:Destroy()
		return
	end
	charm:PivotTo(hook.WorldCFrame * own.WorldCFrame:Inverse() * charm:GetPivot())
	-- a Canvas charm shows the player's picked image on its ImageLabels
	local imageId = tonumber(anchor:GetAttribute("CharmImage")) or 0
	if imageId > 0 then
		local cfg = GameConfig.CANVAS_CHARM or {}
		local image = (cfg.IMAGE_FORMAT or "rbxthumb://type=Asset&id=%d&w=420&h=420"):format(imageId)
		for _, d in ipairs(charm:GetDescendants()) do
			if d:IsA("ImageLabel") and d:FindFirstAncestorOfClass("SurfaceGui") then
				d.Image = image
			end
		end
	end
	charm.Parent = tip
end

local function tipFor(anchor)
	local tip = cloneFrom(TIPS_FOLDER, anchor:GetAttribute("Tip"))
	if tip then
		addCharm(anchor, tip)
	end
	return tip
end

function ChainManager.init(_ctx)
	local self = {}
	local sims = {} -- [Attachment] = ChainSim

	local function untrack(anchor)
		local sim = sims[anchor]
		if sim then
			sims[anchor] = nil
			sim:Destroy()
		end
	end

	-- (re)build the chain for an anchor from its current attributes
	local function build(anchor)
		local template = linkTemplate()
		if not template then
			return
		end
		-- an Accessory isn't a Model, so this finds the character it's worn on
		local character = anchor:FindFirstAncestorOfClass("Model")

		sims[anchor] = ChainSim.new({
			anchor = anchor,
			template = template,
			linkCount = math.max(1, math.floor(attr(anchor, "Links"))),
			spacing = attr(anchor, "Spacing"),
			tip = tipFor(anchor),
			tipWeight = attr(anchor, "TipWeight"),
			damping = attr(anchor, "Damping"),
			iterations = attr(anchor, "Iterations"),
			gravity = Vector3.new(0, -attr(anchor, "Gravity"), 0),
			colliders = character and collidersFor(character, anchor) or {},
			-- no fadeSource: runs are locked first person, and players should
			-- see their own chain when they look down
		})
	end

	local function track(anchor)
		if sims[anchor] or not anchor:IsA("Attachment") or anchor.Name ~= ANCHOR_NAME then
			return
		end
		build(anchor)
		if not sims[anchor] then
			return
		end

		local connections = {}
		-- tuning live in Studio: rebuild with the new attributes
		table.insert(connections, anchor.AttributeChanged:Connect(function()
			untrack(anchor)
			build(anchor)
		end))
		-- gone from the world (unequipped, died, left): drop the chain
		table.insert(connections, anchor.AncestryChanged:Connect(function()
			if not anchor:IsDescendantOf(workspace) then
				for _, connection in ipairs(connections) do
					connection:Disconnect()
				end
				untrack(anchor)
			end
		end))
	end

	workspace.DescendantAdded:Connect(track)
	for _, descendant in ipairs(workspace:GetDescendants()) do
		track(descendant)
	end

	RunService:BindToRenderStep("ChainSim", Enum.RenderPriority.Character.Value + 1, function(dt)
		local camPos = workspace.CurrentCamera.CFrame.Position
		for anchor, sim in pairs(sims) do
			if (anchor.WorldPosition - camPos).Magnitude < LOD_DISTANCE then
				sim:Update(dt)
			end
		end
	end)

	-- how many chains are running (handy from the command bar while tuning)
	function self.count()
		local n = 0
		for _ in pairs(sims) do
			n += 1
		end
		return n
	end

	return self
end

return ChainManager
