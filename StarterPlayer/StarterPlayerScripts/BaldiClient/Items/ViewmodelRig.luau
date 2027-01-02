--[[
	ViewmodelRig (ModuleScript, StarterPlayerScripts.BaldiClient.Items.ViewmodelRig)

	Builds the first-person R6 body that HeldItemClient shows: only the arms
	(your skin colour and shirt) and the held item are visible.

	Where the rig comes from:
	  BaldiAssets/ViewmodelRigs/<ID>   a copy of the rig the item's animations
	      were made on. Its item, joint names and joint offsets are kept as they
	      are, so an animation plays the same here as in the editor. Re-copy it
	      here if you change the rig.
	  no rig there                     a plain R6 body holding the item's model
	      from HeldItemModels, with the right arm raised.

	build(itemId, look, character, cfg) returns
	  { model, head, tracks = { Equip, Hold, Use, Inspect }, setRaised(bool) }
	tracks holds only the animations that have an id in
	GameConfig.HELD_ITEMS.ITEMS[id].animations.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local shared = ReplicatedStorage:WaitForChild("BaldiShared")
local HeldItemModels = require(shared:WaitForChild("Modules"):WaitForChild("HeldItemModels"))

local ViewmodelRig = {}

local ARMS = { ["Left Arm"] = true, ["Right Arm"] = true }
local HIDDEN = { Torso = true, Head = true, HumanoidRootPart = true }
local LEGS = { "Left Leg", "Right Leg" }

-- arm held forward and slightly inward, in the torso's space
local RAISED = CFrame.Angles(0, math.rad(12), 0) * CFrame.Angles(math.rad(82), 0, 0)

local function assetId(id)
	id = tostring(id or "")
	if id == "" then
		return nil
	end
	return id:match("^%d+$") and ("rbxassetid://" .. id) or id
end
ViewmodelRig.assetId = assetId

local function joint(name, part0, part1, c0, c1)
	local motor = Instance.new("Motor6D")
	motor.Name = name
	motor.Part0 = part0
	motor.Part1 = part1
	motor.C0 = c0
	motor.C1 = c1
	motor.Parent = part0
	return motor
end

-- a plain R6 body (no legs) holding the item, for items without their own rig
local function plainRig(itemId, look)
	local model = Instance.new("Model")
	local function limb(name, size)
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = model
		return p
	end
	local root = limb("HumanoidRootPart", Vector3.new(2, 2, 1))
	local torso = limb("Torso", Vector3.new(2, 2, 1))
	local head = limb("Head", Vector3.new(2, 1, 1))
	local right = limb("Right Arm", Vector3.new(1, 2, 1))
	local left = limb("Left Arm", Vector3.new(1, 2, 1))

	-- the standard R6 joint frames
	local upright = CFrame.new(0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 1, 0)
	local toRight = CFrame.Angles(0, math.rad(90), 0)
	local toLeft = CFrame.Angles(0, math.rad(-90), 0)
	joint("RootJoint", root, torso, upright, upright)
	joint("Neck", torso, head, CFrame.new(0, 1, 0) * upright, CFrame.new(0, -0.5, 0) * upright)
	joint("Right Shoulder", torso, right, CFrame.new(1, 0.5, 0) * toRight, CFrame.new(-0.5, 0.5, 0) * toRight)
	joint("Left Shoulder", torso, left, CFrame.new(-1, 0.5, 0) * toLeft, CFrame.new(0.5, 0.5, 0) * toLeft)

	local item = HeldItemModels.build(itemId, look)
	item.Name = "Item"
	item.Parent = model
	-- turned like a Tool in an R6 hand, a little past the fist so it shows
	joint("Item", right, item.PrimaryPart, CFrame.new(0, -1.25, 0) * CFrame.Angles(math.rad(-90), 0, 0), CFrame.new())
	Instance.new("Humanoid").Parent = model
	return model
end

local function rigTemplate(itemId)
	local root = shared:FindFirstChild("BaldiAssets") or ReplicatedStorage:FindFirstChild("BaldiAssets")
	local folder = root and root:FindFirstChild("ViewmodelRigs")
	local template = folder and folder:FindFirstChild(itemId)
	if template and template:FindFirstChild("HumanoidRootPart") and template:FindFirstChild("Head")
		and template:FindFirstChildOfClass("Humanoid") then
		return template
	end
	return nil
end

-- keep only what the viewmodel needs from a copied rig
local function strip(model)
	for _, name in ipairs(LEGS) do
		local leg = model:FindFirstChild(name)
		if leg then
			leg:Destroy()
		end
	end
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("LuaSourceContainer") or d:IsA("Clothing") or d:IsA("ShirtGraphic") or d:IsA("BodyColors")
			or d:IsA("CharacterMesh") or d:IsA("HumanoidDescription") or d.Name == "AnimSaves" then
			d:Destroy()
		elseif d:IsA("JointInstance") and not d:IsA("Motor6D") then
			-- leftover surface welds would lock the limbs together; the
			-- item's own welds stay
			local a, b = d.Part0, d.Part1
			if not a or not b or (a.Parent == model and b.Parent == model) then
				d:Destroy()
			end
		end
	end
end

-- your skin colour, shirt and R6 package arms
local function wearLook(model, character)
	for name in pairs(ARMS) do
		local arm = model:FindFirstChild(name)
		local own = character:FindFirstChild(name)
			or character:FindFirstChild(name == "Left Arm" and "LeftHand" or "RightHand")
		if arm and own then
			arm.Color = own.Color
			arm.Material = own.Material
		end
	end
	local shirt = character:FindFirstChildOfClass("Shirt")
	if shirt then
		shirt:Clone().Parent = model
	end
	for _, child in ipairs(character:GetChildren()) do
		if child:IsA("CharacterMesh")
			and (child.BodyPart == Enum.BodyPart.LeftArm or child.BodyPart == Enum.BodyPart.RightArm) then
			child:Clone().Parent = model
		end
	end
end

-- changes whenever the arms would look different (respawn, new shirt or skin)
function ViewmodelRig.lookKey(character)
	local shirt = character:FindFirstChildOfClass("Shirt")
	local arm = character:FindFirstChild("Right Arm") or character:FindFirstChild("RightHand")
	return (shirt and shirt.ShirtTemplate or "") .. "|" .. (arm and arm.Color:ToHex() or "")
end

function ViewmodelRig.build(itemId, look, character, cfg)
	local itemCfg = cfg.ITEMS and cfg.ITEMS[itemId] or {}
	local template = rigTemplate(itemId)
	local model
	if template then
		model = template:Clone()
		strip(model)
		if itemId == "NOTEBOOK" and look.color then
			HeldItemModels.tintCover(model, look.color)
		end
	else
		model = plainRig(itemId, look)
	end
	model.Name = "HeldItemViewmodel"
	wearLook(model, character)

	-- a touch slimmer than real R6 arms; the length and joints stay the same,
	-- so the animations still line up
	local thickness = cfg.ARM_THICKNESS or 1
	for name in pairs(ARMS) do
		local arm = model:FindFirstChild(name)
		if arm then
			arm.Size = arm.Size * Vector3.new(thickness, 1, thickness)
		end
	end

	local root = model:FindFirstChild("HumanoidRootPart")
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = d == root
			-- a Humanoid turns CanCollide back on for its own body parts, which
			-- would shove your character around: the collision group (made by
			-- the server in HeldItems) touches nothing, whatever it does
			d.CanCollide = false
			d.CollisionGroup = HeldItemModels.NO_COLLIDE_GROUP
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
			d.Massless = true
			if d.Parent == model and (HIDDEN[d.Name] or (ARMS[d.Name] and cfg.SHOW_ARM == false)) then
				d.Transparency = 1
			end
		elseif d:IsA("Decal") and d.Parent.Name == "Head" then
			d:Destroy()
		end
	end
	model.PrimaryPart = root

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	humanoid.RequiresNeck = false
	humanoid.BreakJointsOnDeath = false
	humanoid.EvaluateStateMachine = false -- it only wears the shirt and plays animations
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end

	model:ScaleTo(cfg.VIEW_SCALE or 0.4)

	local shoulder = model.Torso:FindFirstChild("Right Shoulder")
	local lowC0 = shoulder.C0
	local raisedC0 = CFrame.new(lowC0.Position) * RAISED * lowC0.Rotation

	local rig = { model = model, head = model.Head, animator = animator, tracks = {} }

	function rig.setRaised(raised)
		shoulder.C0 = raised and raisedC0 or lowC0
	end

	-- tracks can only be loaded once the model is in the world
	function rig.loadTracks()
		for name, id in pairs(itemCfg.animations or {}) do
			local url = assetId(id)
			if url then
				local animation = Instance.new("Animation")
				animation.AnimationId = url
				local ok, track = pcall(animator.LoadAnimation, animator, animation)
				if ok then
					track.Looped = name == "Hold"
					rig.tracks[name] = track
				end
			end
		end
	end

	return rig
end

return ViewmodelRig
