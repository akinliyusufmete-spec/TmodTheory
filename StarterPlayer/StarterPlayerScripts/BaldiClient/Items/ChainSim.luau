--!strict
--[[
	ChainSim (ModuleScript, StarterPlayerScripts.BaldiClient.Items.ChainSim)

	A small client-only Verlet rope that drives a chain of rigid link parts.
	No Roblox physics: links are anchored, non-colliding copies parented under
	the camera and moved with one workspace:BulkMoveTo per frame.

	  nodes   linkCount + 1 points. Node 1 is pinned to `anchor`; the last one
	          carries the optional `tip`.
	  step    each free node keeps its own motion (pos - old) * damping, plus
	          gravity. Nodes live in world space, so the chain trails behind
	          the character when it moves.
	  solve   `iterations` passes pull neighbours back to `spacing`, weighted by
	          inverse mass (a heavy tip moves less), then push nodes out of the
	          sphere colliders.
	  render  link i sits at the midpoint of nodes i and i+1, its long axis (Y)
	          along that segment, every other link rolled 90 degrees about Y.

	Pure: knows nothing about shops or characters. BaldiClient.Items.ChainManager
	builds one per ChainAnchor attachment.
]]

local ChainSim = {}
ChainSim.__index = ChainSim

local STEP = 1 / 60 -- fixed sim step, independent of frame rate
local MAX_STEPS = 3 -- per frame; a long hitch slows the sim instead of exploding it
local HALF_PI = math.pi / 2
local EPSILON = 1e-5

export type Collider = { part: BasePart, radius: number }

export type Options = {
	anchor: Attachment,
	template: BasePart,
	linkCount: number,
	spacing: number,
	tip: PVInstance?,
	tipWeight: number?, -- > 1 = heavier, swings less
	gravity: Vector3?,
	damping: number?, -- fraction of velocity kept per step
	iterations: number?,
	colliders: { Collider }?,
	fadeSource: BasePart?, -- links copy its LocalTransparencyModifier (first person)
}

type Fields = {
	anchor: Attachment,
	count: number,
	spacing: number,
	tip: PVInstance?,
	gravity: Vector3,
	damping: number,
	iterations: number,
	colliders: { Collider },
	fadeSource: BasePart?,
	fade: number,
	pos: { Vector3 },
	old: { Vector3 },
	invMass: { number },
	links: { BasePart },
	parts: { BasePart }, -- links + every part of the tip, for fading
	cfs: { CFrame },
	acc: number,
	folder: Folder,
}

export type ChainSim = typeof(setmetatable({} :: Fields, ChainSim))

-- visual-only parts: anchored, no collision/touch/query, nothing replicated
local function makeVisual(inst: Instance, into: { BasePart })
	local function prep(part: BasePart)
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
		part.Massless = true
		table.insert(into, part)
	end
	if inst:IsA("BasePart") then
		prep(inst)
	end
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") then
			prep(d)
		end
	end
end

-- A frame at `at` whose Y axis points from -> to, with X kept close to `hint`
-- so the chain doesn't spin around its own axis.
local function segmentFrame(at: Vector3, from: Vector3, to: Vector3, hint: Vector3): CFrame
	local y = to - from
	y = if y.Magnitude > 1e-4 then y.Unit else -Vector3.yAxis
	local x = hint - y * hint:Dot(y)
	x = if x.Magnitude > 1e-4 then x.Unit else Vector3.xAxis
	return CFrame.fromMatrix(at, x, y)
end

function ChainSim.new(o: Options): ChainSim
	local n = o.linkCount + 1
	local self = setmetatable({
		anchor = o.anchor,
		count = o.linkCount,
		spacing = o.spacing,
		tip = o.tip,
		gravity = o.gravity or Vector3.new(0, -60, 0),
		damping = o.damping or 0.98,
		iterations = o.iterations or 8,
		colliders = o.colliders or {},
		fadeSource = o.fadeSource,
		fade = 0,
		pos = table.create(n),
		old = table.create(n),
		invMass = table.create(n),
		links = table.create(o.linkCount),
		parts = {},
		cfs = table.create(o.linkCount),
		acc = 0,
		folder = Instance.new("Folder"),
	} :: Fields, ChainSim)

	for i = 1, n do
		self.invMass[i] = if i == 1 then 0 elseif i == n then 1 / (o.tipWeight or 1) else 1
	end

	self.folder.Name = "ChainLinks"
	for i = 1, o.linkCount do
		local link = o.template:Clone()
		makeVisual(link, self.parts)
		link.Parent = self.folder
		self.links[i] = link
	end
	if o.tip then
		makeVisual(o.tip, self.parts)
		o.tip.Parent = self.folder
	end
	self.folder.Parent = workspace.CurrentCamera

	self:Reset()
	self:_render() -- in place from the start, even while out of LOD range
	return self
end

-- Hang the chain straight down from the anchor, at rest.
function ChainSim.Reset(self: ChainSim)
	local origin = self.anchor.WorldPosition
	for i = 1, self.count + 1 do
		local p = origin - Vector3.yAxis * self.spacing * (i - 1)
		self.pos[i], self.old[i] = p, p
	end
	self.acc = 0
end

function ChainSim._step(self: ChainSim)
	local pos, old, invMass, n = self.pos, self.old, self.invMass, self.count + 1
	local g, damp, spacing = self.gravity * STEP * STEP, self.damping, self.spacing
	local root = self.anchor.WorldPosition

	for i = 2, n do -- integrate
		local p = pos[i]
		pos[i] = p + (p - old[i]) * damp + g
		old[i] = p
	end

	for _ = 1, self.iterations do
		pos[1] = root
		for i = 1, n - 1 do -- distance constraints
			local d = pos[i + 1] - pos[i]
			local m = d.Magnitude
			if m > EPSILON then
				local wa, wb = invMass[i], invMass[i + 1]
				local k = (m - spacing) / m / (wa + wb)
				pos[i] += d * k * wa
				pos[i + 1] -= d * k * wb
			end
		end
		for _, c in self.colliders do -- push nodes out of body spheres
			local center = c.part.Position
			for i = 2, n do
				local off = pos[i] - center
				local m = off.Magnitude
				if m < c.radius and m > EPSILON then
					pos[i] = center + off / m * c.radius
				end
			end
		end
	end
	pos[1], old[1] = root, root
end

function ChainSim._render(self: ChainSim)
	local pos, n = self.pos, self.count + 1
	local hint = self.anchor.WorldCFrame.RightVector

	for i = 1, self.count do
		local a, b = pos[i], pos[i + 1]
		self.cfs[i] = segmentFrame((a + b) / 2, a, b, hint) * CFrame.Angles(0, (i % 2) * HALF_PI, 0)
	end
	workspace:BulkMoveTo(self.links, self.cfs, Enum.BulkMoveMode.FireCFrameChanged)

	if self.tip then
		-- Y up along the last segment, so a tip modelled hanging below its pivot hangs the same way
		self.tip:PivotTo(segmentFrame(pos[n], pos[n], pos[n - 1], hint))
	end

	-- follow the character's first-person fade (the camera fades the Handle)
	local source = self.fadeSource
	local fade = if source then source.LocalTransparencyModifier else 0
	if fade ~= self.fade then
		self.fade = fade
		for _, part in self.parts do
			part.LocalTransparencyModifier = fade
		end
	end
end

function ChainSim.Update(self: ChainSim, dt: number)
	-- teleport guard: a jump of more than twice the chain length snaps it back
	if (self.pos[1] - self.anchor.WorldPosition).Magnitude > self.spacing * self.count * 2 then
		self:Reset()
	end
	self.acc = math.min(self.acc + dt, STEP * MAX_STEPS)
	while self.acc >= STEP do
		self.acc -= STEP
		self:_step()
	end
	self:_render()
end

function ChainSim.Destroy(self: ChainSim)
	self.folder:Destroy()
end

return ChainSim
