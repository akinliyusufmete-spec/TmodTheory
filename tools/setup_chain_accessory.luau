--[[
	One-time Studio setup for the shop's Chain accessory (not synced by Rojo).
	Paste into Studio's Command Bar (Edit mode, not playtest) and press Enter.
	Ctrl+Z undoes it.

	It does steps 2 to 4 of the chain guide:
	  - copies the accessory to ReplicatedStorage.Accessories.<SHOP_NAME>
	    (the name GameConfig's accessory_chain `accessory` field points at)
	  - copies one link MeshPart to ReplicatedStorage.ChainLink, joints removed
	  - creates ReplicatedStorage.ChainTips (empty) if it's missing
	  - hides the Handle and the static link meshes in the shop copy
	  - adds Handle.ChainAnchor with Links / Spacing measured from the model

	The shop copy is named "Chain" (GameConfig accessory_chain.accessory).

	Afterwards: move ChainAnchor to where the chain should hang from, check the
	ChainLink's long axis is Y (the printout shows its size), and tune Spacing.
]]

-- your chain Accessory, searched across the whole place (Workspace, ServerStorage, ...)
local SOURCE_NAME = "chainaccessory"
local SOURCE = nil
for _, d in ipairs(game:GetDescendants()) do
	if d.Name == SOURCE_NAME and d:IsA("Accessory") and not d:IsDescendantOf(game:GetService("ReplicatedStorage")) then
		SOURCE = d
		break
	end
end
local SHOP_NAME = "Chain"

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ChangeHistoryService = game:GetService("ChangeHistoryService")

assert(SOURCE, "No Accessory named " .. SOURCE_NAME .. " found; set SOURCE_NAME")
local recording = ChangeHistoryService:TryBeginRecording("Setup chain accessory")

local function folder(name)
	local f = ReplicatedStorage:FindFirstChild(name)
	if not f then
		f = Instance.new("Folder")
		f.Name = name
		f.Parent = ReplicatedStorage
	end
	return f
end

-- 1. the shop copy
local accessories = folder("Accessories")
local existing = accessories:FindFirstChild(SHOP_NAME)
if existing then
	existing:Destroy()
end
local accessory = SOURCE:Clone()
accessory.Name = SHOP_NAME
accessory.Parent = accessories
local handle = accessory:FindFirstChild("Handle")
assert(handle and handle:IsA("BasePart"), "The accessory has no Handle part")
-- a copy taken off a worn accessory still holds the weld to that character
local oldWeld = handle:FindFirstChild("AccessoryWeld")
if oldWeld then
	oldWeld:Destroy()
end

-- 2. the static links, top to bottom
local links = {}
for _, d in ipairs(accessory:GetDescendants()) do
	if d:IsA("MeshPart") and d ~= handle then
		table.insert(links, d)
	end
end
if #links == 0 and handle:IsA("MeshPart") then
	links = { handle } -- the Handle itself is the only link mesh
end
assert(#links > 0, "No link MeshParts found in the accessory")
table.sort(links, function(a, b)
	return a.Position.Y > b.Position.Y
end)

local spacing = 0.6
if #links > 1 then
	local total = 0
	for i = 1, #links - 1 do
		total += (links[i].Position - links[i + 1].Position).Magnitude
	end
	spacing = math.floor(total / (#links - 1) * 1000 + 0.5) / 1000
end

-- 3. the link template
local oldTemplate = ReplicatedStorage:FindFirstChild("ChainLink")
if oldTemplate then
	oldTemplate:Destroy()
end
local template = links[1]:Clone()
template.Name = "ChainLink"
for _, d in ipairs(template:GetDescendants()) do
	if d:IsA("JointInstance") or d:IsA("WeldConstraint") or d:IsA("Attachment") then
		d:Destroy()
	end
end
template.Transparency = 0
template.Anchored = true
template.Parent = ReplicatedStorage
folder("ChainTips")

-- 4. hide the static chain, add the anchor
handle.Transparency = 1
for _, link in ipairs(links) do
	link.Transparency = 1
end
local anchor = handle:FindFirstChild("ChainAnchor") or Instance.new("Attachment")
anchor.Name = "ChainAnchor"
anchor.Parent = handle
-- half a link above the top link's center: the sim puts link 1 between nodes 1 and 2
anchor.WorldPosition = links[1].Position + Vector3.yAxis * spacing / 2
anchor:SetAttribute("Links", #links)
anchor:SetAttribute("Spacing", spacing)
anchor:SetAttribute("Tip", anchor:GetAttribute("Tip") or "")

if recording then
	ChangeHistoryService:FinishRecording(recording, Enum.FinishRecordingOperation.Commit)
end
print(("[ChainSetup] %s ready: %d links, spacing %.3f. ChainLink size %s (long axis should be Y)."):format(
	accessory:GetFullName(), #links, spacing, tostring(template.Size)))
