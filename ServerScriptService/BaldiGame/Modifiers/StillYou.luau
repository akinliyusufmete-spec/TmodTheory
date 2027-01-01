--[[
	StillYou (ModuleScript, ServerScriptService.BaldiGame.Modifiers.StillYou)

	"It's still you." runs on each client (BaldiClient.Modifiers.StillYou).
	The server only makes the doppelganger model reachable: if it stands in
	Workspace (where it's built), it is moved to BaldiAssets.Modifiers.StillYou
	at server start, so it isn't standing in the map and every client has it.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StillYou = {}

local function child(parent, name)
	local found = parent:FindFirstChild(name)
	if not found then
		found = Instance.new("Folder")
		found.Name = name
		found.Parent = parent
	end
	return found
end

function StillYou.init(env)
	local root = ReplicatedStorage:FindFirstChild("BaldiAssets")
		or child(ReplicatedStorage:WaitForChild("BaldiShared"), "BaldiAssets")
	local folder = child(child(root, "Modifiers"), "StillYou")
	for _, name in ipairs(env.def.MODEL_NAMES or {}) do
		local model = workspace:FindFirstChild(name)
		if model and model:IsA("Model") then
			if folder:FindFirstChild(name) then
				model:Destroy() -- the stored one wins; don't leave a statue in the map
			else
				model.Parent = folder
			end
		end
	end
end

return StillYou
