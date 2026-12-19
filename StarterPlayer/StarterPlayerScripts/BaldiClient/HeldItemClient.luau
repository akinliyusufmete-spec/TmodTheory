--[[
	HeldItemClient (ModuleScript, StarterPlayerScripts.BaldiClient.HeldItemClient)

	The FIRST-PERSON half of holding items, FPS style: the item in slot 1 is a
	3D viewmodel at the bottom right of the screen.
	  - raises in when you pick up / swap to an item, lowers out when it leaves
	  - bobs while you walk (more while sprinting), sways when you turn
	  - plays a motion when you use it (GameConfig.HELD_ITEMS.ITEMS[id].use):
	      spray  BSODA: kicks back like a shot
	      eat    Zesty: lifted to your mouth
	      drop   Alarm: lowered to the floor
	      snip   Scissors: a quick snip
	  - plays the arm-out hold animation on your character, so other players
	    see you holding it (the model in your hand is welded on by the server,
	    HeldItems; this client hides that copy while you're in first person)

	Only shown in first person (camera within FIRST_PERSON_DISTANCE of the
	head). Everything here is cosmetic; the server still decides what you hold
	and what using it does.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local HeldItemModels = require(ReplicatedStorage:WaitForChild("BaldiShared"):WaitForChild("HeldItemModels"))

local HeldItemClient = {}

local USE_MOTIONS = {
	-- [kind] = { duration, function(t 0..1) -> CFrame (unscaled studs) }
	spray = {
		duration = 0.35,
		pose = function(t)
			local p = math.sin(math.pi * t) * (1 - t * 0.5)
			return CFrame.new(0, 0.1 * p, 0.35 * p) * CFrame.Angles(math.rad(22) * p, 0, math.rad(-6) * p)
		end,
	},
	eat = {
		duration = 0.55,
		pose = function(t)
			local p = math.sin(math.pi * t)
			return CFrame.new(-0.6 * p, 0.5 * p, 0.55 * p) * CFrame.Angles(math.rad(35) * p, math.rad(15) * p, math.rad(10) * p)
		end,
	},
	drop = {
		duration = 0.4,
		pose = function(t)
			return CFrame.new(-0.2 * t, -1.4 * t * t, -0.3 * t) * CFrame.Angles(math.rad(-40) * t, 0, 0)
		end,
	},
	snip = {
		duration = 0.3,
		pose = function(t)
			local p = math.sin(math.pi * t)
			return CFrame.new(0, 0, -0.25 * p) * CFrame.Angles(0, math.rad(10) * math.sin(t * math.pi * 4), 0)
		end,
	},
}

local function lerp(a, b, alpha)
	return a + (b - a) * alpha
end

function HeldItemClient.init(ctx)
	local self = {}
	local cfg = ctx.config.HELD_ITEMS or {}
	if cfg.ENABLED == false then
		return self
	end
	local player = Players.LocalPlayer
	local itemUse = ctx.controllers.ItemUseClient
	local cosmetics = ctx.controllers.CosmeticState

	local SCALE = cfg.VIEW_SCALE or 0.4
	local EQUIP_TIME = math.max(cfg.EQUIP_TIME or 0.2, 0.01)
	local BOB = cfg.BOB or 1
	local SWAY = cfg.SWAY or 1
	local FP_DISTANCE = cfg.FIRST_PERSON_DISTANCE or 1.5

	local shown = nil -- { itemId, skin, model }
	local raise = 0 -- 0 = lowered out of view, 1 = held up
	local action = nil -- { motion, started }
	local bobTime, bobAmount = 0, 0
	local sway = Vector2.zero
	local lastCamera = nil
	local holdTrack, holdHumanoid = nil, nil
	local hiddenModel, hiddenParts = nil, {}

	local function itemCfg(itemId)
		return cfg.ITEMS and cfg.ITEMS[itemId] or {}
	end

	local function skinOf(itemId)
		return cosmetics and cosmetics.getEquippedId(itemId) or ""
	end

	local function lookOf(itemId)
		if not cosmetics then
			return {}
		end
		return { color = cosmetics.getColor(itemId), image = cosmetics.getImage(itemId) }
	end

	-- a simple hand + forearm gripping the item, in the item's (unscaled) space
	local function addArm(model)
		local character = player.Character
		local limb = character and (character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm"))
		local skin = limb and limb.Color or Color3.fromRGB(234, 184, 146)
		local handle = model.PrimaryPart
		local function armPart(name, size, cframe)
			local p = Instance.new("Part")
			p.Name = name
			p.Size = size
			p.Color = skin
			p.Material = Enum.Material.SmoothPlastic
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.CastShadow = false
			p.Massless = true
			p.CFrame = cframe
			p.Parent = model
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = handle
			weld.Part1 = p
			weld.Parent = p
		end
		armPart("ViewHand", Vector3.new(0.42, 0.42, 0.5), CFrame.new(0.22, -0.2, 0.12))
		armPart("ViewForearm", Vector3.new(0.4, 0.4, 1.4), CFrame.new(0.32, -0.42, 0.95) * CFrame.Angles(math.rad(12), math.rad(-8), 0))
	end

	local function buildViewmodel(itemId)
		local model = HeldItemModels.build(itemId, lookOf(itemId))
		model.Name = "HeldItemViewmodel"
		if cfg.SHOW_ARM ~= false then
			addArm(model)
		end
		model:ScaleTo(model:GetScale() * SCALE) -- around the grip; offsets are scaled to match
		return model
	end

	local function viewFrame(itemId)
		local v = itemCfg(itemId).view or { 1.0, -0.95, -2.2, 0, -20, 0 }
		local position = CFrame.new((v[1] or 0) * SCALE, (v[2] or 0) * SCALE, (v[3] or 0) * SCALE)
		local rotation = CFrame.Angles(math.rad(v[4] or 0), math.rad(v[5] or 0), math.rad(v[6] or 0))
		return position, rotation
	end

	-- a motion CFrame in unscaled studs -> viewmodel scale
	local function scaled(cframe)
		return cframe - cframe.Position + cframe.Position * SCALE
	end

	-- ---------- third person: arm pose + hiding your own hand copy ----------

	local function stopHold()
		if holdTrack then
			holdTrack:Stop(0.2)
			holdTrack = nil
		end
		holdHumanoid = nil
	end

	local function updateHold(humanoid, holding)
		if not holding or not humanoid then
			stopHold()
			return
		end
		if holdTrack and holdHumanoid == humanoid then
			return
		end
		stopHold()
		holdHumanoid = humanoid -- set even on failure, so we don't retry every frame
		local animator = humanoid:FindFirstChildOfClass("Animator")
		local id = humanoid.RigType == Enum.HumanoidRigType.R15 and cfg.HOLD_ANIMATION_R15 or cfg.HOLD_ANIMATION_R6
		if not animator or not id or id == "" then
			return
		end
		local animation = Instance.new("Animation")
		animation.AnimationId = id
		local ok, track = pcall(animator.LoadAnimation, animator, animation)
		if ok and track then
			track.Looped = true
			track.Priority = Enum.AnimationPriority.Action
			track:Play(0.2)
			holdTrack = track
		end
	end

	-- the server's copy in your hand would float in front of the camera in
	-- first person: hide it locally
	local function hideOwnCopy(character, hide)
		local model = character and character:FindFirstChild("HeldItem")
		if model ~= hiddenModel then
			hiddenModel = model
			hiddenParts = {}
			if model then
				for _, d in ipairs(model:GetDescendants()) do
					if d:IsA("BasePart") or d:IsA("Decal") then
						table.insert(hiddenParts, d)
					end
				end
			end
		end
		local value = hide and 1 or 0
		for _, p in ipairs(hiddenParts) do
			p.LocalTransparencyModifier = value
		end
	end

	-- ---------- events ----------

	if itemUse then
		itemUse.onUsed(function(itemId)
			if not shown or shown.itemId ~= itemId or raise < 0.5 then
				return
			end
			local motion = USE_MOTIONS[itemCfg(itemId).use or ""]
			if motion then
				action = { motion = motion, started = os.clock() }
			end
		end)
	end

	-- ---------- per frame ----------

	local function isFirstPerson(camera, character)
		local head = character and character:FindFirstChild("Head")
		return head ~= nil and (camera.CFrame.Position - head.Position).Magnitude < FP_DISTANCE
	end

	local function step(dt)
		local camera = workspace.CurrentCamera
		if not camera then
			return
		end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local alive = humanoid ~= nil and humanoid.Health > 0
		-- what you hold = the model the server put in your hand (slot 1, only
		-- during a live round); the viewmodel is built locally from it
		local handModel = character and character:FindFirstChild("HeldItem")
		local wanted = handModel and handModel:GetAttribute("ItemId")
		local desired = alive and wanted or nil
		local desiredSkin = desired and skinOf(desired) or nil
		local firstPerson = alive and isFirstPerson(camera, character)

		updateHold(humanoid, desired ~= nil)
		hideOwnCopy(character, firstPerson)

		-- a use motion plays out before the next item comes up
		local now = os.clock()
		local busy = false
		if action then
			if now - action.started >= action.motion.duration then
				action = nil
			else
				busy = true
			end
		end

		local changed = (shown == nil and desired ~= nil)
			or (shown ~= nil and (shown.itemId ~= desired or shown.skin ~= desiredSkin))
		if changed and not busy then
			if shown and raise > 0 then
				raise = math.max(0, raise - dt / EQUIP_TIME) -- lower the old one first
			else
				if shown then
					shown.model:Destroy()
					shown = nil
				end
				if desired then
					shown = { itemId = desired, skin = desiredSkin, model = buildViewmodel(desired) }
					raise = 0
				end
			end
		elseif shown then
			raise = math.min(1, raise + dt / EQUIP_TIME)
		end

		if not shown then
			lastCamera = camera.CFrame
			return
		end

		local model = shown.model
		if not firstPerson then
			model.Parent = nil
			lastCamera = camera.CFrame
			return
		end
		if model.Parent ~= camera then
			model.Parent = camera
		end

		-- walk bob
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local speed = 0
		if root then
			local v = root.AssemblyLinearVelocity
			speed = Vector3.new(v.X, 0, v.Z).Magnitude
		end
		local grounded = humanoid and humanoid.FloorMaterial ~= Enum.Material.Air
		local targetBob = grounded and math.clamp(speed / 16, 0, 1.6) or 0
		bobAmount = lerp(bobAmount, targetBob, math.min(1, dt * 8))
		bobTime = bobTime + dt * (5 + speed * 0.4)
		local breathe = math.sin(now * 1.6) * 0.012
		local bob = CFrame.new(
			math.sin(bobTime) * 0.05 * bobAmount * BOB,
			(-math.abs(math.cos(bobTime)) * 0.06 * bobAmount + breathe) * BOB,
			0
		) * CFrame.Angles(0, 0, math.sin(bobTime) * 0.03 * bobAmount * BOB)

		-- turn sway: the item lags behind the camera a little
		local targetSway = Vector2.zero
		if lastCamera and dt > 0 then
			local rx, ry = lastCamera:ToObjectSpace(camera.CFrame):ToEulerAnglesYXZ()
			targetSway = Vector2.new(
				math.clamp(-ry / dt * 0.02 * SWAY, -0.14, 0.14),
				math.clamp(-rx / dt * 0.02 * SWAY, -0.1, 0.1)
			)
		end
		lastCamera = camera.CFrame
		sway = sway:Lerp(targetSway, math.min(1, dt * 12))
		local swayFrame = CFrame.Angles(sway.Y, sway.X, sway.X * 0.6)

		-- raise / lower
		local eased = 1 - (1 - raise) ^ 3
		local lowered = 1 - eased
		local lower = CFrame.new(0, -1.3 * lowered, 0.3 * lowered) * CFrame.Angles(math.rad(-35) * lowered, 0, 0)

		local use = CFrame.new()
		if action then
			use = action.motion.pose(math.clamp((now - action.started) / action.motion.duration, 0, 1))
		end

		local position, rotation = viewFrame(shown.itemId)
		model:PivotTo(camera.CFrame * position * swayFrame * scaled(bob * lower * use) * rotation)
	end

	RunService:BindToRenderStep("HeldItemViewmodel", Enum.RenderPriority.Camera.Value + 1, step)

	return self
end

return HeldItemClient
