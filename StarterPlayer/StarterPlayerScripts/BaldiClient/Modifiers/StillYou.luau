--[[
	StillYou (ModuleScript, StarterPlayerScripts.BaldiClient.Modifiers.StillYou)

	"It's still you." — fully client-side. While active, every frame records
	the local character's HumanoidRootPart CFrame and its playing animation
	tracks into a short history (DELAY + 1 seconds). After the first notebook
	the doppelganger (your model, see MODEL_NAMES in ModifierConfig; without
	one, an inverted-colour copy of the character) replays that history DELAY
	seconds behind you. Walking into it (HIT_DISTANCE) despawns it, inverts
	your movement for INVERT_SECONDS and brings it back RESPAWN_SECONDS later
	(still DELAY behind: it just resumes replaying the history).

	Your doppelganger model keeps its own colours (INVERT_MODEL = false), is
	lined up so its feet are where yours were, and animates with its own
	Animations folder (Idle / Walk / Run), or replays your animations if it's
	the same rig type (R6 / R15) as you.

	The clone:
	  - a Clone() of that model or the live character, named StillYouClone, on this client
	    only (nothing replicates). Where it lives:
	      * normally inside BaldiClient.Modifiers.MaskedView: a full-screen
	        ViewportFrame lined up with the world camera, lit by its own
	        VIEW_AMBIENT / VIEW_LIGHT_COLOR / VIEW_LIGHT_DIRECTION and never
	        touched by Lighting post effects. Walls still hide it, per pixel,
	        through ViewportFrame masking: every world part between the
	        camera and the clone gets a 0-alpha copy of the MaskCube mesh
	        (BaldiAssets.Modifiers.StillYou.MaskCube) that cuts the clone
	        away where the wall is in front of it. See MaskedView.
	      * in workspace, if there is no MaskCube yet or USE_VIEWPORT is false
	  - every script, sound, ForceField and prompt stripped
	  - the Humanoid is KEPT (Shirt / Pants / BodyColors only render on a
	    model with a Humanoid, and its Animator plays the replayed tracks) but
	    its state machine is switched off, so it never walks, falls or dies
	  - only the HumanoidRootPart is anchored. Every other part stays
	    unanchored but jointed (Motor6D / welds) to it, so the whole assembly
	    is anchored all the same, yet the Animator can still move the limbs.
	    Anchoring every part would freeze the Motor6Ds and the replayed
	    animations would show nothing. A stray part that isn't jointed to the
	    root is anchored on its own so it can't fall away.
	  - CanCollide / CanTouch / CanQuery off (the camera never pops on it)
	  - colours inverted with BaldiShared.Modules.ColorInverter: every BasePart and
	    BodyColors, including parts that load in later. Clothing, decals,
	    SurfaceAppearance and textured MeshParts keep their colours (their
	    tints multiply with a texture, so inverting white would make them
	    black). Works for any character model.
	    With Color Inversion also on, the world is already a negative. In
	    workspace the clone gets inverted twice and comes out in your real
	    colours, which is what makes it the odd one out. The ViewportFrame
	    isn't touched by post effects, so there the clone's own inversion
	    is switched off while Lighting has the TmodWorldInverted attribute,
	    for the same result.
	  - optional "negative" outline (NEGATIVE_OUTLINE in ModifierConfig): a
	    Highlight with an inverted outline drawn on top of everything, so it
	    also shows the clone through walls

	Movement inversion wraps the default PlayerModule's ControlModule:
	  1. ControlModule.moveFunction(player, moveVector, relativeToCamera) is
	     replaced by a wrapper that negates moveVector, and put back after.
	  2. If that field is missing but GetMoveVector exists, a render step
	     right after the ControlModule's (RenderPriority.Input + 1) calls
	     humanoid:Move(-moveVector, true), overriding its move each frame.
	  3. If the PlayerModule can't be found at all, WASD / arrows / the left
	     thumbstick are sunk with ContextActionService and the negated vector
	     is fed to humanoid:Move each frame.
	The camera is never inverted.
]]

local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Lighting = game:GetService("Lighting")

local ColorInverter = require(ReplicatedStorage:WaitForChild("BaldiShared"):WaitForChild("Modules"):WaitForChild("ColorInverter"))
local MaskedView = require(script.Parent:WaitForChild("MaskedView"))

local StillYou = {}

local CLONE_NAME = "StillYouClone"
local OVERRIDE_BIND = "TmodStillYouInvert"
local SINK_ACTION = "TmodStillYouSink"
local PLAYER_MODULE_WAIT = 10 -- seconds; never wait forever for the PlayerModule
local TELEPORT_STUDS = 20 -- a jump bigger than this between two samples is a teleport: don't sweep across it
local REBUILD_RETRY = 1 -- seconds between attempts if a clone couldn't be built

-- the ControlModule (resolved once, in the background)
local controls = nil

-- everything a run changes; nil while inactive. Background tasks compare
-- against their own copy so they never act on a run that has stopped.
local state = nil

-- ---------- helpers ----------

local function characterParts(player)
	local character = player.Character
	if not character then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not root or not root:IsA("BasePart") or not humanoid then
		return nil
	end
	return character, root, humanoid
end

local function resolveControls(player)
	local playerScripts = player:FindFirstChild("PlayerScripts") or player:WaitForChild("PlayerScripts", 5)
	if not playerScripts then
		return nil
	end
	local moduleScript = playerScripts:WaitForChild("PlayerModule", PLAYER_MODULE_WAIT)
	if not moduleScript or not moduleScript:IsA("ModuleScript") then
		return nil
	end
	local ok, playerModule = pcall(require, moduleScript)
	if not ok or type(playerModule) ~= "table" or type(playerModule.GetControls) ~= "function" then
		return nil
	end
	local gotControls, result = pcall(playerModule.GetControls, playerModule)
	if gotControls and type(result) == "table" then
		return result
	end
	return nil
end

-- ---------- recording ----------

-- { [AnimationId] = { time, speed, weight } } for what the character plays now
local function snapshotTracks(humanoid)
	local tracks = {}
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		return tracks
	end
	for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
		local animation = track.Animation
		local id = animation and animation.AnimationId
		if id and id ~= "" then
			local weight = track.WeightCurrent
			local existing = tracks[id]
			if not existing or existing.weight < weight then
				tracks[id] = { time = track.TimePosition, speed = track.Speed, weight = weight }
			end
		end
	end
	return tracks
end

-- the CFrame at time t, the sample at/before t, and seconds since that sample
local function sampleAt(buffer, t)
	local count = #buffer
	if count == 0 or buffer[1].t > t then
		return nil -- not DELAY seconds of history yet
	end
	local index = 1
	while index < count and buffer[index + 1].t <= t do
		index += 1
	end
	local a = buffer[index]
	local b = buffer[index + 1]
	if not b or b.t <= a.t or (b.cf.Position - a.cf.Position).Magnitude > TELEPORT_STUDS then
		return a.cf, a, t - a.t
	end
	local alpha = math.clamp((t - a.t) / (b.t - a.t), 0, 1)
	return a.cf:Lerp(b.cf, alpha), a, t - a.t
end

-- ---------- the clone ----------

local function destroyClone(s)
	local clone = s.clone
	if not clone then
		return
	end
	s.clone = nil
	for _, track in pairs(clone.tracks) do
		if track then
			pcall(function()
				track:Stop(0)
				track:Destroy()
			end)
		end
	end
	for _, animation in pairs(clone.animations) do
		animation:Destroy()
	end
	if clone.uninvert then
		clone.uninvert()
	end
	clone.model:Destroy()
	if clone.view then
		clone.view:destroy()
	end
end

-- Color Inversion (or anything else) has turned the whole world negative
local function worldInverted()
	return Lighting:GetAttribute("TmodWorldInverted") == true
end

-- the clone is inverted unless it sits in the ViewportFrame while the world
-- itself is inverted (see the header). Re-checked every frame.
local function updateInversion(clone)
	local want = clone.invertible and not (clone.view and worldInverted())
	if want and not clone.uninvert then
		clone.uninvert = ColorInverter.bind(clone.model)
	elseif not want and clone.uninvert then
		clone.uninvert()
		clone.uninvert = nil
	end
end

-- the 0-alpha cube that masks walls in the ViewportFrame, or nil
local function maskTemplate(env)
	if env.def.USE_VIEWPORT == false then
		return nil
	end
	local template = env.assets.find("StillYou", "MaskCube")
	if template and template:IsA("BasePart") then
		return template
	end
	return nil
end

local function strip(model, root)
	for _, item in ipairs(model:GetDescendants()) do
		if
			item:IsA("LuaSourceContainer")
			or item:IsA("Sound")
			or item:IsA("ForceField")
			or item:IsA("ProximityPrompt")
			or item:IsA("ClickDetector")
		then
			item:Destroy()
		elseif item:IsA("BasePart") then
			item.Anchored = item == root
			item.CanCollide = false
			item.CanTouch = false
			item.CanQuery = false
			item.Massless = true
		end
	end
end

-- the player's own doppelganger model, or nil. Looked up quietly: having none
-- is fine (the clone is then a copy of the character).
local function doppelganger(env)
	local folder = env.assets.folder("StillYou")
	for _, name in ipairs(env.def.MODEL_NAMES or {}) do
		local model = (folder and folder:FindFirstChild(name)) or workspace:FindFirstChild(name)
		if model and model:IsA("Model") and model:FindFirstChildWhichIsA("BasePart", true) then
			return model
		end
	end
	return nil
end

-- how far below the root's centre the soles of a standing character are
local function standingHeight(character, root, humanoid)
	local height = humanoid.HipHeight + root.Size.Y / 2
	if humanoid.RigType == Enum.HumanoidRigType.R6 then
		local leg = character:FindFirstChild("Left Leg") or character:FindFirstChild("Right Leg")
		height += leg and leg.Size.Y or 2
	end
	return height
end

-- same for any model, measured: its lowest visible point under the root
local function measuredHeight(model, root)
	local lowest = 0
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") and part.Transparency < 1 then
			local cf = root.CFrame:ToObjectSpace(part.CFrame)
			local half = part.Size / 2
			local reach = math.abs(cf.RightVector.Y) * half.X
				+ math.abs(cf.UpVector.Y) * half.Y
				+ math.abs(cf.LookVector.Y) * half.Z
			lowest = math.min(lowest, cf.Position.Y - reach)
		end
	end
	return -lowest
end

-- the model's own Idle / Walk / Run animations, looping, or nil if it has none
local function ownTracks(model, animator)
	local folder = model:FindFirstChild("Animations", true)
	if not folder then
		return nil
	end
	local tracks = {}
	for _, name in ipairs({ "Idle", "Walk", "Run" }) do
		local animation = folder:FindFirstChild(name)
		if animation and animation:IsA("Animation") and animation.AnimationId ~= "" then
			local ok, track = pcall(function()
				return animator:LoadAnimation(animation)
			end)
			if ok and track then
				track.Looped = true
				tracks[name] = track
			end
		end
	end
	return next(tracks) and tracks or nil
end

local function buildClone(character, env)
	local def = env.def
	local template = doppelganger(env)
	local source = template or character
	local wasArchivable = source.Archivable
	source.Archivable = true
	local ok, model = pcall(function()
		return source:Clone()
	end)
	source.Archivable = wasArchivable
	if not ok or not model then
		return nil
	end

	local root = model:FindFirstChild("HumanoidRootPart")
	if template and not (root and root:IsA("BasePart")) then
		root = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not root or not root:IsA("BasePart") or not (humanoid or template) then
		model:Destroy()
		return nil
	end

	-- stand it where you stood, whatever its size
	local rootOffset = CFrame.new()
	local liveRoot = character:FindFirstChild("HumanoidRootPart")
	local liveHumanoid = character:FindFirstChildOfClass("Humanoid")
	if template and liveRoot and liveHumanoid then
		rootOffset = CFrame.new(0, measuredHeight(model, root) - standingHeight(character, liveRoot, liveHumanoid), 0)
	end
	-- your animations only fit the same kind of rig
	local canReplay = not template
		or (
			humanoid ~= nil
			and liveHumanoid ~= nil
			and humanoid.RigType == liveHumanoid.RigType
			and model:FindFirstChild(humanoid.RigType == Enum.HumanoidRigType.R6 and "Torso" or "UpperTorso") ~= nil
		)

	strip(model, root)
	if def.NEGATIVE_OUTLINE then
		ColorInverter.highlight(model) -- destroyed with the model
	end

	-- keep the Humanoid for clothing + Animator, but make it inert
	if humanoid then
		pcall(function()
			humanoid.EvaluateStateMachine = false
		end)
		humanoid.BreakJointsOnDeath = false
		humanoid.RequiresNeck = false
		humanoid:SetStateEnabled(Enum.HumanoidStateType.Dead, false)
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end

	local animatorOwner = humanoid or model:FindFirstChildOfClass("AnimationController")
	if not animatorOwner then
		animatorOwner = Instance.new("AnimationController")
		animatorOwner.Parent = model
	end
	local animator = animatorOwner:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = animatorOwner
	end

	model.Name = CLONE_NAME
	model.PrimaryPart = root
	-- where the model's pivot sits relative to the root, so PivotTo can
	-- place the ROOT exactly on the recorded HumanoidRootPart CFrame
	local pivotOffset = rootOffset * root.CFrame:ToObjectSpace(model:GetPivot())

	local view = nil
	local mask = maskTemplate(env)
	if mask then
		view = MaskedView.new({
			playerGui = env.playerGui,
			name = "StillYouView",
			maskTemplate = mask,
			ambient = def.VIEW_AMBIENT,
			lightColor = def.VIEW_LIGHT_COLOR,
			lightDirection = def.VIEW_LIGHT_DIRECTION,
			ignore = { character },
		})
		model.Parent = view.world
		view:setSubject(model)
	else
		model.Parent = workspace
	end

	-- a part with no joint to the root would drop out of the model: anchor it
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") and not part.Anchored and part.AssemblyRootPart ~= root then
			part.Anchored = true
		end
	end

	return {
		model = model,
		root = root,
		view = view, -- MaskedView, or nil when the clone is in workspace
		container = model.Parent,
		uninvert = nil, -- set by updateInversion
		invertible = template == nil or def.INVERT_MODEL == true,
		canReplay = canReplay,
		own = template and ownTracks(model, animator) or nil, -- { Idle, Walk, Run } tracks
		ownState = nil, -- name of the one playing
		lastCf = nil, -- where it was last frame, for its speed
		speed = 0,
		animator = animator,
		pivotOffset = pivotOffset,
		tracks = {}, -- [AnimationId] = AnimationTrack, or false if it failed to load
		animations = {}, -- [AnimationId] = Animation
	}
end

-- mirror the recorded tracks: same ids, time position (advanced by the
-- recorded speed since the sample), weight. Speed is held at 0 and the time
-- is set every frame, so the clone never drifts from the recording.
local function driveTracks(clone, frame, elapsed)
	local seen = {}
	for id, info in pairs(frame.tracks) do
		local track = clone.tracks[id]
		if track == nil then
			local animation = Instance.new("Animation")
			animation.AnimationId = id
			clone.animations[id] = animation
			local ok, loaded = pcall(function()
				return clone.animator:LoadAnimation(animation)
			end)
			track = (ok and loaded) or false
			clone.tracks[id] = track
		end
		if track then
			seen[id] = true
			if not track.IsPlaying then
				track:Play(0.1, info.weight, 0)
			end
			track:AdjustSpeed(0)
			track:AdjustWeight(info.weight, 0)
			local position = info.time + elapsed * info.speed
			local length = track.Length
			if length > 0 then
				if track.Looped then
					position = position % length
				else
					position = math.clamp(position, 0, length)
				end
			end
			track.TimePosition = math.max(position, 0)
		end
	end
	for id, track in pairs(clone.tracks) do
		if track and not seen[id] and track.IsPlaying then
			track:Stop(0.15)
		end
	end
end

-- your model's own animations: Idle / Walk / Run by how fast it's moving
local RUN_SPEED = 28 -- between the player's walk (24) and sprint (32)
local function driveOwnTracks(clone, cf, dt)
	if clone.lastCf and dt > 0 then
		local moved = cf.Position - clone.lastCf.Position
		local speed = Vector3.new(moved.X, 0, moved.Z).Magnitude / dt
		clone.speed += (math.min(speed, 100) - clone.speed) * math.min(1, dt * 10)
	end
	clone.lastCf = cf
	local own = clone.own
	local wanted = "Idle"
	if clone.speed > RUN_SPEED and own.Run then
		wanted = "Run"
	elseif clone.speed > 1 then
		wanted = own.Walk and "Walk" or "Run"
	end
	if wanted ~= clone.ownState then
		local old = clone.ownState and own[clone.ownState]
		if old then
			old:Stop(0.2)
		end
		if own[wanted] then
			own[wanted]:Play(0.2)
		end
		clone.ownState = wanted
	end
end

-- ---------- movement inversion ----------

local MOVE_KEYS = {
	[Enum.KeyCode.W] = Vector3.new(0, 0, -1),
	[Enum.KeyCode.Up] = Vector3.new(0, 0, -1),
	[Enum.KeyCode.S] = Vector3.new(0, 0, 1),
	[Enum.KeyCode.Down] = Vector3.new(0, 0, 1),
	[Enum.KeyCode.A] = Vector3.new(-1, 0, 0),
	[Enum.KeyCode.Left] = Vector3.new(-1, 0, 0),
	[Enum.KeyCode.D] = Vector3.new(1, 0, 0),
	[Enum.KeyCode.Right] = Vector3.new(1, 0, 0),
}
local STICK_DEADZONE = 0.2

local function beginInvert(s, player)
	if s.invert then
		return
	end
	local invert = {}
	s.invert = invert

	if controls and type(controls.moveFunction) == "function" then
		-- 1. wrap ControlModule.moveFunction. The wrapper checks a flag
		-- rather than relying only on being swapped out, so if something
		-- else wrapped it on top of ours, ours still turns into a pass-through.
		local original = controls.moveFunction
		local wrapper
		wrapper = function(who, moveVector, ...)
			if invert.active and typeof(moveVector) == "Vector3" then
				return original(who, -moveVector, ...)
			end
			return original(who, moveVector, ...)
		end
		invert.mode = "wrap"
		invert.active = true
		invert.original = original
		invert.wrapper = wrapper
		controls.moveFunction = wrapper
		return
	end

	local function humanoidNow()
		local _, _, humanoid = characterParts(player)
		return humanoid
	end

	if controls and type(controls.GetMoveVector) == "function" then
		-- 2. override the ControlModule's move right after it runs
		invert.mode = "override"
		RunService:BindToRenderStep(OVERRIDE_BIND, Enum.RenderPriority.Input.Value + 1, function()
			local humanoid = humanoidNow()
			if not humanoid then
				return
			end
			local ok, moveVector = pcall(controls.GetMoveVector, controls)
			if ok and typeof(moveVector) == "Vector3" then
				humanoid:Move(-moveVector, true)
			end
		end)
		return
	end

	-- 3. no PlayerModule: take the movement keys ourselves
	invert.mode = "sink"
	local held = {}
	local stick = Vector3.zero
	local keys = { Enum.KeyCode.Thumbstick1 }
	for keyCode in pairs(MOVE_KEYS) do
		table.insert(keys, keyCode)
	end
	ContextActionService:BindActionAtPriority(SINK_ACTION, function(_, inputState, input)
		local ended = inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel
		if input.KeyCode == Enum.KeyCode.Thumbstick1 then
			local p = input.Position
			if ended or Vector2.new(p.X, p.Y).Magnitude < STICK_DEADZONE then
				stick = Vector3.zero
			else
				stick = Vector3.new(p.X, 0, -p.Y)
			end
		else
			held[input.KeyCode] = not ended
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, table.unpack(keys))
	RunService:BindToRenderStep(OVERRIDE_BIND, Enum.RenderPriority.Input.Value + 1, function()
		local humanoid = humanoidNow()
		if not humanoid then
			return
		end
		local moveVector = stick
		for keyCode, isHeld in pairs(held) do
			if isHeld then
				moveVector += MOVE_KEYS[keyCode]
			end
		end
		if moveVector.Magnitude > 1 then
			moveVector = moveVector.Unit
		end
		humanoid:Move(-moveVector, true)
	end)
end

local function endInvert(s)
	local invert = s.invert
	if not invert then
		return
	end
	s.invert = nil
	invert.active = false
	if invert.mode == "wrap" then
		if controls and controls.moveFunction == invert.wrapper then
			controls.moveFunction = invert.original
		end
	else
		pcall(function()
			RunService:UnbindFromRenderStep(OVERRIDE_BIND)
		end)
		if invert.mode == "sink" then
			ContextActionService:UnbindAction(SINK_ACTION)
		end
	end
end

-- ---------- feature ----------

function StillYou.init(env)
	-- PlayerModule is required once in the background: it can take a moment
	-- to appear on join and must never hold up the controller
	task.spawn(function()
		controls = resolveControls(env.player)
		if not controls then
			warn("[Tmod] StillYou: PlayerModule controls not found; movement inversion falls back to key sinking.")
		end
	end)
end

function StillYou.start(env, _count)
	if state then
		StillYou.stop(env)
	end
	local s = {
		buffer = {}, -- { t, cf, tracks }, oldest first
		clone = nil,
		armed = false, -- true once the first notebook is in
		armedAt = math.huge, -- os.clock() it armed: only history after this is replayed
		respawnAt = 0, -- os.clock() before which the clone stays away
		nextBuildAt = 0,
		invert = nil,
		invertUntil = 0,
	}
	state = s

	local function readNotebooks()
		local collected = workspace:GetAttribute("NotebooksCollected")
		local wasArmed = s.armed
		s.armed = type(collected) == "number" and collected >= 1
		if s.armed and not wasArmed then
			-- the last few seconds of history are you standing at the notebook
			-- (minigame): replaying them would hit you the instant it arms
			s.armedAt = os.clock()
		end
		if not s.armed then
			s.armedAt = math.huge
			destroyClone(s) -- a fresh run reset the count
		end
	end
	s.notebookConnection = workspace:GetAttributeChangedSignal("NotebooksCollected"):Connect(readNotebooks)
	readNotebooks()
end

function StillYou.stop(_env)
	local s = state
	if not s then
		return
	end
	state = nil
	if s.notebookConnection then
		s.notebookConnection:Disconnect()
		s.notebookConnection = nil
	end
	destroyClone(s)
	endInvert(s)
	table.clear(s.buffer)
end

function StillYou.step(env, dt)
	local s = state
	if not s then
		return
	end
	local def = env.def
	local now = os.clock()
	local character, root, humanoid = characterParts(env.player)

	-- record this frame, then drop what's older than DELAY + 1 seconds
	-- (always keeping one sample at/before the replay time to lerp from)
	local buffer = s.buffer
	if root then
		table.insert(buffer, { t = now, cf = root.CFrame, tracks = snapshotTracks(humanoid) })
	end
	local cutoff = now - def.DELAY - 1
	while #buffer >= 2 and buffer[2].t <= cutoff do
		table.remove(buffer, 1)
	end

	if s.invert and now >= s.invertUntil then
		endInvert(s)
	end

	if not s.armed or now < s.respawnAt then
		return
	end
	if now - def.DELAY < s.armedAt then
		destroyClone(s) -- still replaying pre-arming history: stay out of the way
		return
	end

	local cf, frame, elapsed = sampleAt(buffer, now - def.DELAY)
	if not cf then
		destroyClone(s) -- not enough history: stay out of the way
		return
	end

	if s.clone and not s.clone.model:IsDescendantOf(s.clone.container) then
		destroyClone(s) -- something removed it; rebuild
	end
	if not s.clone then
		if not character or now < s.nextBuildAt then
			return
		end
		s.clone = buildClone(character, env)
		if not s.clone then
			s.nextBuildAt = now + REBUILD_RETRY
			return
		end
	end

	local clone = s.clone
	updateInversion(clone)
	clone.model:PivotTo(cf * clone.pivotOffset)
	if clone.own then
		driveOwnTracks(clone, cf, dt)
	elseif clone.canReplay then
		driveTracks(clone, frame, elapsed)
	end

	if root and humanoid.Health > 0 and (cf.Position - root.Position).Magnitude <= def.HIT_DISTANCE then
		destroyClone(s)
		s.respawnAt = now + def.RESPAWN_SECONDS
		s.invertUntil = now + def.INVERT_SECONDS
		beginInvert(s, env.player)
	end
end

return StillYou
