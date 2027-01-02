--[[
	DoorService (ModuleScript, ServerScriptService.BaldiGame.Map.DoorService)

	Runs every door tagged "BaldiDoor". When a player touches one (or clicks it,
	if it has a ClickDetector) it opens: its Open sound plays, its textures swap
	from closed to open and it stops being solid. After OPEN_SECONDS it shuts
	again, once no player is standing in it.

	SETUP (in Studio): put the CollectionService tag "BaldiDoor" on the door's
	Model. What it needs is found by name anywhere inside the door:
	  - a Sound named "Open", and optionally one named "Close"
	  - Textures/Decals with "Closed" in the name (shown while shut) and with
	    "Open" in the name (shown while open)
	Tag only the door, not the wall around it.

	The door's "Open" attribute is its state, and everything follows it. Use
	DoorService.open(door) to open one from another script.

	NPC SIGHT: raycasts hit a part based on CanQuery, not CanCollide, so the door
	blocks the NPC sight rays (NpcBase:canSee / walkableLine) while it's shut and
	lets them through while it's open. Only parts that start out solid ever
	change collision; a walk-through door stays walk-through.
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")

local DOOR_TAG = "BaldiDoor"
local OPEN_SECONDS = 4 -- how long a door stays open
local RECHECK_SECONDS = 0.25 -- while someone is standing in the doorway
local DOORWAY_MARGIN = Vector3.new(0.5, 0, 3) -- the panels are paper-thin

local DoorService = {}

local tracked = {} -- [door] = { connections }

local function playerFrom(hit)
	local character = hit:FindFirstAncestorOfClass("Model")
	while character do
		local player = Players:GetPlayerFromCharacter(character)
		if player then
			return player
		end
		character = character:FindFirstAncestorOfClass("Model")
	end
	return nil
end

-- the door itself (when it's a single part) and everything in it
local function piecesOf(door)
	local pieces = door:GetDescendants()
	table.insert(pieces, door)
	return pieces
end

local function applyState(door)
	local open = door:GetAttribute("Open") == true
	for _, piece in ipairs(piecesOf(door)) do
		if piece:IsA("BasePart") then
			if piece:GetAttribute("SolidWhenShut") then
				piece.CanCollide = not open
			end
			piece.CanQuery = not open
		elseif piece:IsA("Decal") then -- Textures are Decals too
			if string.find(piece.Name, "Closed", 1, true) then
				piece.Transparency = if open then 1 else 0
			elseif string.find(piece.Name, "Open", 1, true) then
				piece.Transparency = if open then 0 else 1
			end
		end
	end
end

local function playSound(door, name)
	for _, piece in ipairs(door:GetDescendants()) do
		if piece:IsA("Sound") and piece.Name == name then
			piece:Play()
			return
		end
	end
end

local function isOccupied(door)
	for _, piece in ipairs(piecesOf(door)) do
		if piece:IsA("BasePart") then
			for _, hit in ipairs(workspace:GetPartBoundsInBox(piece.CFrame, piece.Size + DOORWAY_MARGIN)) do
				if playerFrom(hit) then
					return true
				end
			end
		end
	end
	return false
end

function DoorService.open(door)
	if door:GetAttribute("Open") then
		return
	end
	door:SetAttribute("Open", true)
	task.delay(OPEN_SECONDS, function()
		while tracked[door] and isOccupied(door) do
			task.wait(RECHECK_SECONDS)
		end
		door:SetAttribute("Open", false)
	end)
end

local function track(door)
	if tracked[door] then
		return
	end
	local connections = {}
	tracked[door] = connections

	for _, piece in ipairs(piecesOf(door)) do
		if piece:IsA("BasePart") then
			if piece.CanCollide then
				piece:SetAttribute("SolidWhenShut", true)
			end
			table.insert(connections, piece.Touched:Connect(function(hit)
				if playerFrom(hit) then
					DoorService.open(door)
				end
			end))
		elseif piece:IsA("ClickDetector") then
			table.insert(connections, piece.MouseClick:Connect(function()
				DoorService.open(door)
			end))
		end
	end

	applyState(door)
	table.insert(connections, door:GetAttributeChangedSignal("Open"):Connect(function()
		applyState(door)
		playSound(door, if door:GetAttribute("Open") then "Open" else "Close")
	end))
end

local function untrack(door)
	for _, connection in ipairs(tracked[door] or {}) do
		connection:Disconnect()
	end
	tracked[door] = nil
end

function DoorService.init(ctx)
	CollectionService:GetInstanceAddedSignal(DOOR_TAG):Connect(track)
	CollectionService:GetInstanceRemovedSignal(DOOR_TAG):Connect(untrack)
	for _, door in ipairs(CollectionService:GetTagged(DOOR_TAG)) do
		track(door)
	end
	ctx.doors = DoorService
	return DoorService
end

return DoorService
