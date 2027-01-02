--[[
	HeldItemClient (ModuleScript, StarterPlayerScripts.BaldiClient.Items.HeldItemClient)

	The FIRST-PERSON half of holding items, FPS style: your own R6 arms hold
	the item you picked from the hotbar (the rig is built by ViewmodelRig).
	  - your animations: GameConfig.HELD_ITEMS.ITEMS[id].animations
	      Equip    once, when the item comes up
	      Hold     loops while you hold it (none: Equip's last frame stays)
	      Use      on click. The item takes effect at the event marker named in
	               useMarkers.activate and its sound plays at useMarkers.sound
	      Inspect  once, on the SWAP key (Q / gamepad Y); using or switching
	               items stops it, and it is off while a minigame is open
	  - an item with no animations is held in a raised arm and plays a code
	    motion when used (ITEMS[id].use):
	      spray  kicks back like a shot        eat   lifted to your mouth
	      drop   lowered to the floor          snip  a quick snip
	  - walk bob and turn sway are always added on top
	  - the held Tool's own model (what other players see in your hand) is
	    hidden locally while you're in first person

	Only shown in first person (camera within FIRST_PERSON_DISTANCE of the
	head). The server still decides what you hold and what using it does.
]]

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local ViewmodelRig = require(script.Parent:WaitForChild("ViewmodelRig"))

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

local FADE = 0.12 -- seconds to blend between two animations
local LAST_FRAME = 0.05 -- a track is held this far before its end
local ACCEPT_TIME = 0.6 -- after Use, wait this long for the server to take the item
local LOAD_TIME = 1.5 -- an animation still missing after this: use the raised arm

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

	local shown = nil -- { itemId, key, rig, model, since, raised, tool }
	local raise = 0 -- 0 = lowered out of view, 1 = held up
	local action = nil -- code motion: { motion, started }
	local using = nil -- Use animation: { track, activate, sound, tool, frozenAt }
	local visible = false -- drawn this frame (first person, in the world)
	local bobTime, bobAmount = 0, 0
	local sway = Vector2.zero
	local lastCamera = nil
	local hiddenModel, hiddenParts = nil, {}

	local function itemCfg(itemId)
		return cfg.ITEMS and cfg.ITEMS[itemId] or {}
	end

	local function skinOf(itemId)
		return cosmetics and cosmetics.getEquippedId(itemId) or ""
	end

	-- tint: the collected notebook's own cover color
	local function lookOf(itemId, tint)
		if not cosmetics then
			return { color = tint }
		end
		return { color = tint or cosmetics.getColor(itemId), image = cosmetics.getImage(itemId) }
	end

	-- ---------- animations ----------

	-- fetch every animation now, so the first equip and use don't wait for it
	task.spawn(function()
		local list = {}
		for _, item in pairs(cfg.ITEMS or {}) do
			for _, id in pairs(item.animations or {}) do
				local url = ViewmodelRig.assetId(id)
				if url then
					local animation = Instance.new("Animation")
					animation.AnimationId = url
					table.insert(list, animation)
				end
			end
		end
		pcall(ContentProvider.PreloadAsync, ContentProvider, list)
	end)

	-- the item's track, only once its animation has really loaded
	local function ready(name)
		local track = shown and shown.rig.tracks[name]
		return track and track.Length > 0 and track or nil
	end

	local function playing(name)
		local track = ready(name)
		return track ~= nil and track.IsPlaying
	end

	local function stop(name)
		local track = shown and shown.rig.tracks[name]
		if track and track.IsPlaying then
			track:Stop(FADE)
		end
	end

	-- Equip and Hold: called every frame, so a late-loading animation still starts
	local function keepHolding()
		local equip, hold = ready("Equip"), ready("Hold")
		if equip and not shown.equipped then
			shown.equipped = true
			equip:Play(0)
		end
		if hold then
			if not hold.IsPlaying then
				hold:Play(0) -- underneath: Equip, Use and Inspect have a higher priority
			end
		elseif equip and equip.IsPlaying and equip.TimePosition >= equip.Length - LAST_FRAME then
			equip:AdjustSpeed(0)
		elseif equip and not equip.IsPlaying and not using and not playing("Inspect") then
			equip:Play(FADE) -- back to its last frame after Use or Inspect
			equip.TimePosition = equip.Length - LAST_FRAME
		end
		local raised = not equip and not hold
			and (shown.still or os.clock() - shown.since > LOAD_TIME)
		if raised ~= shown.raised then
			shown.raised = raised
			shown.rig.setRaised(raised)
		end
	end

	local function removeShown()
		if using then
			using.cancelled = true
			using = nil
		end
		if shown then
			shown.model:Destroy()
			shown = nil
		end
	end

	local function show(itemId, key, tool, tint, character, camera)
		local rig = ViewmodelRig.build(itemId, lookOf(itemId, tint), character, cfg)
		rig.model:PivotTo(camera.CFrame * CFrame.new(0, -50, 0)) -- out of view until placed
		rig.model.Parent = camera
		rig.loadTracks()
		shown = {
			itemId = itemId,
			key = key,
			tool = tool,
			rig = rig,
			model = rig.model,
			since = os.clock(),
			raised = false,
			still = rig.tracks.Equip == nil and rig.tracks.Hold == nil,
			fromHead = rig.head.CFrame:ToObjectSpace(rig.model:GetPivot()),
		}
		raise = rig.tracks.Equip and 1 or 0 -- Equip brings the item up by itself
	end

	-- ItemUseClient asks for the Use animation. Returns false when there is
	-- none to play (the item then takes effect at once). activate() and
	-- sound() may be called more than once; only the first call counts.
	local function playUse(itemId, tool, activate, sound)
		if using then
			return true -- one use at a time
		end
		if not visible or not shown or shown.itemId ~= itemId or shown.tool ~= tool then
			return false
		end
		local track = ready("Use")
		if not track then
			return false
		end
		stop("Inspect")
		stop("Equip")
		local current = { track = track, activate = activate, sound = sound, tool = tool }
		using = current
		local markers = itemCfg(itemId).useMarkers or {}
		local function onMarker(name, callback)
			if name then
				track:GetMarkerReachedSignal(name):Once(function()
					if not current.cancelled then
						callback()
					end
				end)
			end
		end
		onMarker(markers.sound, sound)
		onMarker(markers.activate, function()
			current.activated = true
			activate()
		end)
		track:Play(FADE)
		track:AdjustSpeed(1)
		return true
	end

	-- the Use animation reached its end, or was stopped
	local function updateUse(now, heldTool)
		local current = using
		local track = current.track
		if heldTool ~= current.tool and not current.activated then
			-- switched away (or lost the item) before it took effect
			current.cancelled = true
			using = nil
			track:Stop(FADE)
			return
		end
		if not current.frozenAt then
			if track.IsPlaying and track.TimePosition < track.Length - LAST_FRAME then
				return
			end
			if track.IsPlaying then
				track:AdjustSpeed(0)
			end
			current.frozenAt = now
			-- an animation without the markers still uses the item
			current.sound()
			if not current.activated then
				current.activated = true
				current.activate()
			end
		end
		-- stay on the last frame until the server has taken the item, so a used
		-- item never pops back into your hand
		if heldTool ~= current.tool then
			using = nil
		elseif now - current.frozenAt > ACCEPT_TIME then
			using = nil
			track:Stop(FADE)
		end
	end

	local function inspect()
		if not visible or not shown or using or action or itemUse.minigameOpen() then
			return
		end
		local track = ready("Inspect")
		if track and not track.IsPlaying and not playing("Equip") then
			track:Play(FADE)
		end
	end

	-- where the rig's head sits relative to the camera (studs)
	local function offsetOf(itemId)
		local v = itemCfg(itemId).offset or {}
		return CFrame.new((v[1] or 0) * SCALE, ((v[2] or 0) + (cfg.ARM_HEIGHT or 0)) * SCALE, (v[3] or 0) * SCALE)
	end

	-- a motion CFrame in unscaled studs -> viewmodel scale
	local function scaled(cframe)
		return cframe - cframe.Position + cframe.Position * SCALE
	end

	-- ---------- third person: hiding your own hand copy ----------

	-- the held Tool in your hand would float in front of the camera in first
	-- person (Roblox keeps tools visible there): hide it locally
	local function hideOwnCopy(model, hide)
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
		itemUse.setUseAnimation(playUse)
		ctx.controllers.InputHandler.onSwap(inspect)
		-- used without an animation: the code motion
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
		-- what you hold = the item Tool in your hand (picked from the hotbar);
		-- the viewmodel is built locally from it
		local heldTool = itemUse and itemUse.heldTool() or nil
		local wanted = heldTool and heldTool:GetAttribute("ItemId")
		local desired = alive and wanted or nil
		local tint = heldTool and heldTool:GetAttribute("LookColor") or nil
		local key = desired and table.concat({
			desired,
			skinOf(desired),
			tint and tint:ToHex() or "",
			ViewmodelRig.lookKey(character),
		}, "/") or nil
		local firstPerson = alive and isFirstPerson(camera, character)

		hideOwnCopy(heldTool, firstPerson)

		-- a use plays out before the next item comes up
		local now = os.clock()
		if using then
			updateUse(now, heldTool)
		end
		if action and now - action.started >= action.motion.duration then
			action = nil
		end
		local busy = using ~= nil or action ~= nil

		local changed = (shown == nil and desired ~= nil)
			or (shown ~= nil and (shown.key ~= key or shown.tool ~= heldTool))
		if changed and not busy then
			if shown and raise > 0 and firstPerson then
				raise = math.max(0, raise - dt / EQUIP_TIME) -- lower the old one first
			else
				removeShown()
				if desired then
					show(desired, key, heldTool, tint, character, camera)
				end
			end
		elseif shown then
			raise = math.min(1, raise + dt / EQUIP_TIME)
		end

		visible = shown ~= nil and firstPerson
		if not shown then
			lastCamera = camera.CFrame
			return
		end

		local model = shown.model
		if model.Parent ~= camera then
			model.Parent = camera
		end
		if not changed then
			keepHolding()
		end
		if not firstPerson then
			model:PivotTo(camera.CFrame * CFrame.new(0, -50, 0))
			lastCamera = camera.CFrame
			return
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

		model:PivotTo(camera.CFrame * offsetOf(shown.itemId) * swayFrame * scaled(bob * lower * use) * shown.fromHead)
	end

	RunService:BindToRenderStep("HeldItemViewmodel", Enum.RenderPriority.Camera.Value + 1, step)

	return self
end

return HeldItemClient
