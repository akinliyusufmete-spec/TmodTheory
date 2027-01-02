--[[
	PrepareServer (ModuleScript, ServerScriptService.BaldiGame.Core.PrepareServer)

	Runs once, first thing in Main, on the RUNNING server only. Nothing here
	changes the place you edit in Studio.

	1. Flattens StarterGui. The screens sit in folders (Menus, Hud, Minigames,
	   Characters, Transitions) so they're easy to find while editing, but the
	   game needs them directly under StarterGui: scripts find a screen by name
	   in PlayerGui, and Roblox re-creates a folder on every respawn, which would
	   reset the HUD even on screens with ResetOnSpawn off.
	2. Drops what only the editor needs (the archive, the animation editors'
	   saves, the prop gallery), so live servers don't hold it in memory and
	   players don't download it.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local StarterGui = game:GetService("StarterGui")

local PrepareServer = {}

-- editor-only folders in ServerStorage
local EDITOR_ONLY = { "Archive", "Eclipse Animator Saves" }
-- the prop gallery: loose parts in Workspace to copy props from
local GALLERY = { "Assets", "Baseplate", "BsodaCan" }
-- studs from the world's center; the school and the menu rooms are well inside
-- it. A gallery piece you dragged into the school but left in Assets stays.
local GALLERY_DISTANCE = 1200

local function flatten(parent)
	for _, folder in ipairs(parent:GetChildren()) do
		if folder:IsA("Folder") and folder:FindFirstChildWhichIsA("ScreenGui", true) then
			for _, screen in ipairs(folder:GetDescendants()) do
				if screen:IsA("ScreenGui") then
					screen.Parent = parent
				end
			end
			folder:Destroy()
		end
	end
end

local function isFar(instance)
	local position = nil
	if instance:IsA("PVInstance") then
		position = instance:GetPivot().Position
	else
		local part = instance:FindFirstChildWhichIsA("BasePart", true)
		position = part and part.Position
	end
	return position ~= nil and position.Magnitude > GALLERY_DISTANCE
end

function PrepareServer.run()
	flatten(StarterGui)
	for _, player in ipairs(Players:GetPlayers()) do
		-- already spawned before this ran (Studio can be that quick)
		local playerGui = player:FindFirstChildOfClass("PlayerGui")
		if playerGui then
			flatten(playerGui)
		end
	end

	for _, name in ipairs(EDITOR_ONLY) do
		local folder = ServerStorage:FindFirstChild(name)
		if folder then
			folder:Destroy()
		end
	end

	-- the animation editor keeps its saves inside the rigs
	for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
		if d.Name == "AnimSaves" then
			d:Destroy()
		end
	end

	for _, name in ipairs(GALLERY) do
		local item = workspace:FindFirstChild(name)
		if item and item:IsA("Folder") then
			for _, piece in ipairs(item:GetChildren()) do
				if isFar(piece) then
					piece:Destroy()
				end
			end
		elseif item and isFar(item) then
			item:Destroy()
		end
	end
end

return PrepareServer
