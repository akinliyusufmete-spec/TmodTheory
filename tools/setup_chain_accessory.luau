--[[
	One-time Studio setup for the shop's Chain accessory (not synced by Rojo).
	Paste into Studio's Command Bar (Edit mode, not playtest) and press Enter.
	Ctrl+Z undoes it. Safe to run again after you change the source model.

	Source: a Model or Accessory named SOURCE_NAME anywhere in the place, made
	of N identical link MeshParts (every other one rolled 90 degrees), an
	optional hanging item below them (any other parts), and optionally a Handle
	with a ChainAnchor Attachment.

	It builds, in ReplicatedStorage.BaldiShared.BaldiAssets:
	  BaldiAssets.Accessories.<SHOP_NAME>  Accessory the server puts on the
	      character: an invisible Handle with ChainAnchor (attributes Links,
	      Spacing, Tip) and a <WEAR_ATTACHMENT> at the anchor. The static links
	      and tip are removed from it; the client simulates them instead.
	  BaldiAssets.ChainLink                one link, joints removed
	  BaldiAssets.ChainTips.<TIP_NAME>     the hanging item, if any, its
	      pivot at the point where it hangs from the last link
	The source is moved to ServerStorage so it doesn't sit in the map (and get
	its own chain) during play.

	Afterwards you can move ChainAnchor (the chain's top) and tune its
	attributes; the wear attachment decides where on the body that point sits.
]]

local SOURCE_NAME = "chainaccessory"
local SHOP_NAME = "Chain" -- GameConfig accessory_chain.accessory
local TIP_NAME = SHOP_NAME .. "Tip"
-- the character attachment the chain's top hangs from (R15 and R6 both have it)
local WEAR_ATTACHMENT = "WaistFrontAttachment"

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local chainAssets = ReplicatedStorage.BaldiShared.BaldiAssets
local ChangeHistoryService = game:GetService("ChangeHistoryService")

local SOURCE = nil
for _, d in ipairs(game:GetDescendants()) do
	if d.Name == SOURCE_NAME and (d:IsA("Model") or d:IsA("Accessory"))
		and not d:IsDescendantOf(ReplicatedStorage) then
		SOURCE = d
		break
	end
end
assert(SOURCE, "No Model or Accessory named " .. SOURCE_NAME .. " found; set SOURCE_NAME")

local recording = ChangeHistoryService:TryBeginRecording("Setup chain accessory")

local function folder(parent, name)
	local f = parent:FindFirstChild(name)
	if not f then
		f = Instance.new("Folder")
		f.Name = name
		f.Parent = parent
	end
	return f
end

local function replace(parent, name, inst)
	local old = parent:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	inst.Name = name
	inst.Parent = parent
	return inst
end

-- a loose visual copy: no joints, no attachments
local function stripped(part)
	local copy = part:Clone()
	for _, d in ipairs(copy:GetDescendants()) do
		if d:IsA("JointInstance") or d:IsA("WeldConstraint") or d:IsA("Attachment") then
			d:Destroy()
		end
	end
	copy.Anchored = true
	copy.CanCollide = false
	return copy
end

-- 1. the shop copy, always an Accessory
local copy = SOURCE:Clone()
local accessory = copy
if not copy:IsA("Accessory") then
	accessory = Instance.new("Accessory")
	for _, child in ipairs(copy:GetChildren()) do
		child.Parent = accessory
	end
	copy:Destroy()
end

-- 2. sort the parts: links share one shape (sizes match up to the 90 degree
--    roll); everything else except the Handle is the hanging tip
local handle = accessory:FindFirstChild("Handle")
local function shapeKey(part)
	local s = part.Size
	local a = { s.X, s.Z }
	table.sort(a)
	return ("%.3f|%.3f|%.3f"):format(a[1], s.Y, a[2])
end
local byShape = {}
for _, d in ipairs(accessory:GetDescendants()) do
	if d:IsA("MeshPart") and d ~= handle then
		local key = shapeKey(d)
		byShape[key] = byShape[key] or {}
		table.insert(byShape[key], d)
	end
end
local links = {}
for _, group in pairs(byShape) do
	if #group > #links then
		links = group
	end
end
if #links == 0 and handle and handle:IsA("MeshPart") then
	links = { handle } -- the Handle is the only link
end
assert(#links > 0, "No link MeshParts found in " .. SOURCE_NAME)
table.sort(links, function(a, b)
	return a.Position.Y > b.Position.Y
end)
local isLink = {}
for _, link in ipairs(links) do
	isLink[link] = true
end
local tipParts = {}
for _, d in ipairs(accessory:GetDescendants()) do
	if d:IsA("BasePart") and d ~= handle and not isLink[d] then
		table.insert(tipParts, d)
	end
end

local spacing = 0.6
if #links > 1 then
	local total = 0
	for i = 1, #links - 1 do
		total += (links[i].Position - links[i + 1].Position).Magnitude
	end
	spacing = math.floor(total / (#links - 1) * 1000 + 0.5) / 1000
end
local top = links[1].Position + Vector3.yAxis * spacing / 2
local bottom = links[#links].Position - Vector3.yAxis * spacing / 2

-- 3. the link template
replace(chainAssets, "ChainLink", stripped(links[1])).Transparency = 0

-- 4. the tip, pivoted where it hangs from the last link
local tips = folder(chainAssets, "ChainTips")
local tipName = ""
if #tipParts > 0 then
	local model = Instance.new("Model")
	local primary
	for _, part in ipairs(tipParts) do
		local c = stripped(part)
		c.Parent = model
		if not primary or c.Size.Magnitude > primary.Size.Magnitude then
			primary = c
		end
	end
	model.PrimaryPart = primary
	primary.PivotOffset = primary.CFrame:ToObjectSpace(CFrame.new(bottom))
	replace(tips, TIP_NAME, model)
	tipName = TIP_NAME
end

-- 5. an invisible Handle (a new one if the Handle was a link mesh)
if not handle or isLink[handle] then
	if handle then
		handle.Name = "OldHandle"
	end
	handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.2, 0.2, 0.2)
	handle.CFrame = CFrame.new(top)
	handle.Parent = accessory
end
handle.Transparency = 1
handle.Anchored = false
handle.CanCollide = false

-- 6. drop the static chain; the client draws it
for _, part in ipairs(links) do
	if part ~= handle then
		part:Destroy()
	end
end
for _, part in ipairs(tipParts) do
	part:Destroy()
end

-- 7. the anchor (kept where you put it) and the wear point at the same spot
local anchor = handle:FindFirstChild("ChainAnchor")
if not anchor then
	anchor = Instance.new("Attachment")
	anchor.Name = "ChainAnchor"
	anchor.Parent = handle
	anchor.WorldPosition = top
end
anchor:SetAttribute("Links", #links)
anchor:SetAttribute("Spacing", spacing)
anchor:SetAttribute("Tip", tipName)
local wear = handle:FindFirstChild(WEAR_ATTACHMENT) or Instance.new("Attachment")
wear.Name = WEAR_ATTACHMENT
wear.Parent = handle
wear.CFrame = CFrame.new(anchor.Position)

replace(folder(chainAssets, "Accessories"), SHOP_NAME, accessory)

-- 8. park the source outside the map
if not SOURCE:IsDescendantOf(ServerStorage) then
	SOURCE.Parent = ServerStorage
end

if recording then
	ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
end
print(("[ChainSetup] %s ready: %d links, spacing %.3f, tip %q, worn at %s. Source moved to %s."):format(
	accessory:GetFullName(), #links, spacing, tipName, WEAR_ATTACHMENT, SOURCE:GetFullName()))
