--[[
	PlayerProfiles (ModuleScript, ServerScriptService.BaldiGame.PlayerProfiles)

	Persistence for everything the menus show:
	  - wins        -> special modes unlock after the FIRST win
	  - bestTime    -> fastest escape (also pushed to a global leaderboard)
	  - bestGrade   -> best report card ("best score")
	  - recent      -> the last 5 escape times
	  - binds       -> custom keybinds from the Options page
	  - modifierLoadout -> the last modifier panel picks ({ [id] = true, Randomizer = n })

	Every DataStore call is pcall-wrapped: in Studio without API access the
	game still runs, profiles just live for the session. Changes are
	batched and flushed by an autosave loop, on leave, and on server close.
	A profile that failed to load is never saved, so stored data is never
	overwritten with a blank one.

	Session lock: a profile is read and written with UpdateAsync and carries
	_lock = { id = this server, time }. Another server that finds a fresh
	lock waits (up to LOCK_WAIT_SECONDS) for the owner to save and let go,
	so hopping Hub <-> match can't load stale data and save it over newer
	data. The autosave loop refreshes the lock; a lock older than
	LOCK_STALE_SECONDS belongs to a crashed server and is taken over. A
	server that finds its lock taken stops saving that profile.

	Leaderboard: an OrderedDataStore of best times (milliseconds), fetched
	at most once a minute and cached.
]]

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Cosmetics = require(ReplicatedStorage:WaitForChild("BaldiShared"):WaitForChild("Cosmetics"))
local ModifierConfig = require(ReplicatedStorage:WaitForChild("BaldiShared"):WaitForChild("ModifierConfig"))

local PlayerProfiles = {}

local GRADE_LADDER = { "A+", "A", "B", "C", "D", "F" }

local function gradeRank(grade)
	return table.find(GRADE_LADDER, grade) or (#GRADE_LADDER + 1)
end

-- A modifier panel selection as stored: only real modifier ids set to true,
-- plus Randomizer as a whole roll count (1..RANDOMIZER_MAX). Returns nil
-- for anything that isn't a table. Used for both load and save, so a stale
-- id (a removed modifier) or a forged value never sticks.
local function sanitizeLoadout(selection)
	if type(selection) ~= "table" then
		return nil
	end
	local clean = {}
	for id, value in pairs(selection) do
		if type(id) == "string" and ModifierConfig.LIST[id] then
			if id == "Randomizer" then
				local n = tonumber(value)
				if n and n == n then -- n == n: not NaN
					clean.Randomizer = math.clamp(math.floor(n), 1, ModifierConfig.RANDOMIZER_MAX)
				end
			elseif value == true or (type(value) == "number" and value > 0) then
				clean[id] = true -- resolve() also takes a count; stored as plain true
			end
		end
	end
	return clean
end

function PlayerProfiles.init(ctx)
	local self = {}
	local profiles = {} -- [player] = profile table
	local loading = {} -- [player] = true while their first load is in flight
	local loadFailed = {} -- [player] = true: never save over data we couldn't read
	local dirty = {} -- [player] = true: unsaved changes (flushed by the autosave loop)
	local bestDirty = {} -- [player] = true: best time improved since the last leaderboard write
	local AUTOSAVE_INTERVAL = 20 -- seconds; well clear of the 6s per-key write cooldown
	local LOCK_STALE_SECONDS = 150 -- a lock not refreshed for this long is a crashed server's
	local LOCK_REFRESH_SECONDS = 60 -- autosave re-stamps the lock at least this often
	local LOCK_WAIT_SECONDS = 30 -- how long a join waits for another server to let go
	local SESSION_ID = (game.JobId ~= "" and game.JobId) or ("studio-" .. HttpService:GenerateGUID(false))
	local lockedAt = {} -- [player] = os.clock() of our last successful write (lock refresh)
	local FINAL_SAVE_ATTEMPTS = 3 -- leaving is the last chance to save: retry it
	local closing = setmetatable({}, { __mode = "k" }) -- [profile] = true: its final save has started
	local closed = setmetatable({}, { __mode = "k" }) -- [profile] = true: its final save landed
	local finalSaves = {} -- [userId] = final saves in flight; a quick rejoin waits for them
	local profileStore, timeStore
	pcall(function()
		profileStore = DataStoreService:GetDataStore("TmodProfiles_v1")
		timeStore = DataStoreService:GetOrderedDataStore("TmodBestTimes_v1")
	end)

	local DEFAULT_BINDS = { USE = "E", SWAP = "Q", SPRINT = "LeftShift", CANCEL = "F" }

	local function freshProfile()
		return {
			wins = 0,
			curriculums = 0, -- earned currency balance
			bestTime = nil, -- seconds
			bestGrade = nil,
			recent = {}, -- newest-first escape times, capped at 5
			binds = nil, -- nil = defaults
			hudLayout = nil, -- nil = default mobile button layout
			settings = nil, -- nil = config DEFAULT_SETTINGS (stopwatch, sfxVolume)
			ownedCosmetics = {}, -- set of purchased cosmetic ids { [id] = true }
			equippedCosmetics = {}, -- [target] = cosmetic id currently worn
			charmImage = 0, -- the Canvas charm's image/decal id (0 = none)
			modifierLoadout = nil, -- nil = nothing picked yet (see sanitizeLoadout)
		}
	end

	-- ---------- load / save ----------

	local function profileKey(userId)
		return "p" .. userId
	end

	local function lockedByOther(stored)
		if type(stored) ~= "table" or type(stored._lock) ~= "table" then
			return false
		end
		local lock = stored._lock
		if RunService:IsStudio() and type(lock.id) == "string" and lock.id:sub(1, 7) == "studio-" then
			return false -- a stopped Studio playtest never gets to let go: don't wait on it
		end
		return lock.id ~= SESSION_ID
			and os.time() - (tonumber(lock.time) or 0) < LOCK_STALE_SECONDS
	end

	-- Read the stored profile AND take its session lock in one UpdateAsync.
	-- Returns ok, stored. ok = false: couldn't read it, or another server
	-- still holds it after LOCK_WAIT_SECONDS.
	local function fetchStored(player)
		local key = profileKey(player.UserId)
		while finalSaves[player.UserId] and player.Parent do
			task.wait(0.1) -- rejoined this server while the last visit is still saving
		end
		local deadline = os.clock() + LOCK_WAIT_SECONDS
		local errors = 0
		while player.Parent do
			local busy = false
			local ok, result = pcall(function()
				return profileStore:UpdateAsync(key, function(stored)
					busy = lockedByOther(stored)
					if busy then
						return nil -- leave it untouched; try again shortly
					end
					stored = type(stored) == "table" and stored or {}
					stored._lock = { id = SESSION_ID, time = os.time() }
					return stored
				end)
			end)
			if ok and not busy then
				return true, result
			end
			if ok then
				-- another server still owns the profile (it is saving the
				-- player out right now, usually): give it time
				if os.clock() > deadline then
					warn(string.format("[Tmod] %s's profile is still locked by another server.", player.Name))
					return false, nil
				end
				task.wait(3)
			else
				-- Studio without API access fails the same way every time: don't stall
				local message = tostring(result)
				if message:find("403") or message:lower():find("not allowed") then
					return false, nil
				end
				errors += 1
				if errors >= 3 then
					return false, nil
				end
				task.wait(errors * 2) -- one failed call must not cost a player their data
			end
		end
		return false, nil
	end

	-- Give a lock back without writing a profile (the player left mid-load).
	local function releaseLockOnly(userId)
		pcall(function()
			profileStore:UpdateAsync(profileKey(userId), function(stored)
				if type(stored) ~= "table" or type(stored._lock) ~= "table" or stored._lock.id ~= SESSION_ID then
					return nil
				end
				stored._lock = nil
				return stored
			end)
		end)
	end

	local function load(player)
		local profile = freshProfile()
		if profileStore then
			local ok, stored = fetchStored(player)
			if not ok then
				loadFailed[player] = true
				warn(string.format(
					"[Tmod] Couldn't load %s's profile — playing on a session-only profile and NOT saving, so their stored data is never overwritten.",
					player.Name))
			end
			pcall(function()
				if type(stored) == "table" then
					profile.wins = tonumber(stored.wins) or 0
					profile.curriculums = tonumber(stored.curriculums) or 0
					profile.bestTime = tonumber(stored.bestTime)
					profile.bestGrade = type(stored.bestGrade) == "string" and stored.bestGrade or nil
					if type(stored.recent) == "table" then
						for index = 1, math.min(5, #stored.recent) do
							local t = tonumber(stored.recent[index])
							if t then
								table.insert(profile.recent, t)
							end
						end
					end
					if type(stored.binds) == "table" then
						profile.binds = stored.binds
					end
					if type(stored.hudLayout) == "table" then
						profile.hudLayout = stored.hudLayout
					end
					if type(stored.settings) == "table" then
						profile.settings = stored.settings
					end
					if type(stored.ownedCosmetics) == "table" then
						for id, owned in pairs(stored.ownedCosmetics) do
							-- keep ids this server doesn't know (bought on a newer
							-- version): dropping them here would erase a purchase
							if owned == true and type(id) == "string" then
								profile.ownedCosmetics[id] = true
							end
						end
					end
					profile.modifierLoadout = sanitizeLoadout(stored.modifierLoadout)
					local charmImage = tonumber(stored.charmImage)
					if charmImage and charmImage >= 0 and charmImage == math.floor(charmImage) then
						profile.charmImage = charmImage
					end
					if type(stored.equippedCosmetics) == "table" then
						for target, id in pairs(stored.equippedCosmetics) do
							local cosmetic = Cosmetics.byId(id)
							if cosmetic and cosmetic.target == target then
								profile.equippedCosmetics[target] = id
							end
						end
					end
				end
			end)
		end
		return profile
	end

	-- What gets stored. Built inside UpdateAsync, in one go, so a purchase made
	-- while a save is in flight is stored whole (balance AND item) or not at all.
	local function buildRecord(profile, keepLock)
		return {
			wins = profile.wins,
			curriculums = profile.curriculums,
			bestTime = profile.bestTime,
			bestGrade = profile.bestGrade,
			recent = profile.recent,
			binds = profile.binds,
			hudLayout = profile.hudLayout,
			settings = profile.settings,
			ownedCosmetics = profile.ownedCosmetics,
			equippedCosmetics = profile.equippedCosmetics,
			charmImage = profile.charmImage,
			modifierLoadout = profile.modifierLoadout,
			_lock = keepLock and { id = SESSION_ID, time = os.time() } or nil,
		}
	end

	-- Write the profile. final = this server is done with it (leaving or
	-- shutting down): the lock is dropped so the next server loads at once.
	-- Once a final save starts, any autosave still in flight writes nothing.
	local function save(player, final)
		local profile = profiles[player]
		if not profile or not profileStore or loadFailed[player] or closed[profile] then
			return
		end
		local userId = player.UserId
		if final then
			closing[profile] = true
			finalSaves[userId] = (finalSaves[userId] or 0) + 1
		end
		dirty[player] = nil
		local stolen, ok, err
		local attempts = final and FINAL_SAVE_ATTEMPTS or 1 -- autosaves retry on the next pass
		for attempt = 1, attempts do
			ok, err = pcall(function()
				profileStore:UpdateAsync(profileKey(userId), function(stored)
					stolen = type(stored) == "table" and type(stored._lock) == "table"
						and stored._lock.id ~= SESSION_ID
					if stolen then
						return nil -- another server owns this profile now: never overwrite it
					end
					if closed[profile] or (closing[profile] and not final) then
						return nil -- a late save: the final one has it covered
					end
					return buildRecord(profile, not final)
				end)
			end)
			if ok then
				break
			end
			if attempt < attempts then
				task.wait(attempt)
			end
		end
		if final then
			if ok then
				closed[profile] = true
			end
			finalSaves[userId] = finalSaves[userId] > 1 and finalSaves[userId] - 1 or nil
		end
		if ok and stolen then
			loadFailed[player] = true -- stop saving: the other server's copy wins
			warn("[Tmod] " .. player.Name .. "'s profile was taken over by another server; no longer saving it here.")
		elseif ok then
			lockedAt[player] = os.clock()
		else
			dirty[player] = true -- retry on the next autosave pass
			warn("[Tmod] Profile save failed for " .. player.Name .. ": " .. tostring(err))
		end
		-- the leaderboard only needs a write when the best time actually improved
		if bestDirty[player] and profile.bestTime and timeStore then
			bestDirty[player] = nil
			local okBest = pcall(function()
				-- ascending leaderboard: store milliseconds
				timeStore:SetAsync(tostring(userId), math.floor(profile.bestTime * 1000))
			end)
			if not okBest then
				bestDirty[player] = true
			end
		end
	end

	-- Changes are batched: mark dirty here, the autosave loop (and leaving /
	-- server close) writes. Saving on every click would burn the DataStore
	-- budget and trip the per-key write cooldown.
	local function markDirty(player)
		dirty[player] = true
	end

	-- One load per player, ever: concurrent callers wait for the first load
	-- instead of racing a second GetAsync whose result could clobber the first.
	function self.get(player)
		local profile = profiles[player]
		if profile then
			return profile
		end
		if loading[player] then
			while loading[player] and player.Parent do
				task.wait()
			end
			return profiles[player] or freshProfile()
		end
		loading[player] = true
		profile = load(player)
		loading[player] = nil
		if player.Parent then
			profiles[player] = profile
			lockedAt[player] = os.clock()
		else
			-- left while loading: PlayerRemoving already ran, so drop what the
			-- load recorded and hand back the lock it may have taken
			local failed = loadFailed[player]
			loadFailed[player] = nil
			if profileStore and not failed then
				task.spawn(releaseLockOnly, player.UserId)
			end
		end
		return profile
	end

	function self.isUnlocked(player)
		return self.get(player).wins > 0
	end

	-- ---------- round results ----------

	-- Returns true when this was the player's FIRST win (modes just unlocked).
	-- opts.modified: the run had modifiers on. It still counts as a win (and
	-- for recent times / best grade) but never sets the best time.
	function self.recordWin(player, elapsed, grade, opts)
		local profile = self.get(player)
		local firstWin = profile.wins == 0
		profile.wins = profile.wins + 1
		table.insert(profile.recent, 1, elapsed)
		while #profile.recent > 5 do
			table.remove(profile.recent)
		end
		local modified = opts ~= nil and opts.modified == true
		if not modified and (not profile.bestTime or elapsed < profile.bestTime) then
			profile.bestTime = elapsed
			bestDirty[player] = true
		end
		if grade and gradeRank(grade) < gradeRank(profile.bestGrade) then
			profile.bestGrade = grade
		end
		markDirty(player)
		return firstWin
	end

	-- Add (or subtract) currency; returns the new balance.
	function self.addCurrency(player, amount)
		local profile = self.get(player)
		profile.curriculums = math.max(0, (profile.curriculums or 0) + (amount or 0))
		markDirty(player)
		return profile.curriculums
	end

	function self.getCurrency(player)
		return self.get(player).curriculums or 0
	end

	-- ---------- cosmetics ----------

	-- the { owned, equipped } snapshot the client needs to render shop + HUD
	local function cosmeticPayload(profile)
		local owned = {}
		for id in pairs(profile.ownedCosmetics or {}) do
			owned[id] = true
		end
		local equipped = {}
		for target, id in pairs(profile.equippedCosmetics or {}) do
			equipped[target] = id
		end
		return { owned = owned, equipped = equipped, charmImage = profile.charmImage or 0 }
	end

	function self.getCosmetics(player)
		return cosmeticPayload(self.get(player))
	end

	-- The Color3 a target (item id / "NICKEL") should render with for this
	-- player — used server-side for the BSODA spray tint.
	function self.getEquippedColor(player, target)
		local profile = self.get(player)
		return Cosmetics.colorFor(target, profile.equippedCosmetics, profile.ownedCosmetics)
	end

	-- tint for the BSODA spray billboard (the skin's sprayColor, falling back to its color)
	function self.getEquippedSprayColor(player, target)
		local profile = self.get(player)
		return Cosmetics.sprayColorFor(target, profile.equippedCosmetics, profile.ownedCosmetics)
	end

	-- Buy a cosmetic. Returns ok, message. Server-authoritative: validates the
	-- id, that it isn't already owned, and that the balance covers the price.
	function self.buyCosmetic(player, id)
		local cosmetic = Cosmetics.byId(id)
		if not cosmetic then
			return false, "Unknown item"
		end
		local profile = self.get(player)
		if Cosmetics.isOwned(cosmetic, profile.ownedCosmetics) then
			return false, "Already owned"
		end
		if cosmetic.badge then
			return false, cosmetic.unlock or "Unlocked by a badge"
		end
		local price = cosmetic.price or 0
		if (profile.curriculums or 0) < price then
			return false, "Not enough " .. ((ctx.config.CURRENCY and ctx.config.CURRENCY.NAME) or "Curriculums")
		end
		profile.curriculums = profile.curriculums - price
		profile.ownedCosmetics[id] = true
		markDirty(player)
		return true, "Purchased " .. cosmetic.displayName .. "!"
	end

	-- Equip an owned cosmetic for its target. Returns ok, message.
	function self.equipCosmetic(player, id)
		local cosmetic = Cosmetics.byId(id)
		if not cosmetic then
			return false, "Unknown item"
		end
		local profile = self.get(player)
		if not Cosmetics.isOwned(cosmetic, profile.ownedCosmetics) then
			return false, "You don't own that"
		end
		if cosmetic.charm and not Cosmetics.charmHolder(profile.equippedCosmetics, profile.ownedCosmetics) then
			return false, "Equip a chain first"
		end
		profile.equippedCosmetics[cosmetic.target] = id
		markDirty(player)
		return true, "Equipped " .. cosmetic.displayName
	end

	-- Give a cosmetic for free (a badge unlocked it). Returns true if it's new.
	function self.grantCosmetic(player, id)
		local cosmetic = Cosmetics.byId(id)
		if not cosmetic then
			return false
		end
		local profile = self.get(player)
		if Cosmetics.isOwned(cosmetic, profile.ownedCosmetics) then
			return false
		end
		profile.ownedCosmetics[id] = true
		markDirty(player)
		return true
	end

	-- Set the Canvas charm's picture. `text` is what the player typed: a bare
	-- id, rbxassetid://id, or a catalog/library link; the first long run of
	-- digits is the id. "" clears it. Returns ok, message.
	local charmImageCooldown = {} -- [player] = next allowed change time
	function self.setCharmImage(player, text)
		if type(text) ~= "string" or #text > 200 then
			return false, "That isn't an image id"
		end
		if (charmImageCooldown[player] or 0) > os.clock() then
			return false, "Wait a moment before changing it again"
		end
		local id = 0
		if text:match("%S") then
			local digits = text:match("%d%d%d%d%d+")
			id = digits and #digits <= 20 and tonumber(digits) or nil
			if not id then
				return false, "That isn't an image id"
			end
		end
		local cfg = ctx.config.CANVAS_CHARM or {}
		charmImageCooldown[player] = os.clock() + (cfg.COOLDOWN or 3)
		local profile = self.get(player)
		profile.charmImage = id
		markDirty(player)
		return true, id == 0 and "Canvas cleared" or "Canvas image set"
	end

	-- ---------- keybinds ----------

	local VALID_ACTIONS = { USE = true, SWAP = true, SPRINT = true, CANCEL = true }

	function self.saveBinds(player, binds)
		if type(binds) ~= "table" then
			return false
		end
		local clean = {}
		for action, keyName in pairs(binds) do
			if VALID_ACTIONS[action] and type(keyName) == "string" then
				local ok = pcall(function()
					return Enum.KeyCode[keyName]
				end)
				if ok then
					clean[action] = keyName
				end
			end
		end
		local profile = self.get(player)
		profile.binds = clean
		markDirty(player)
		return true
	end

	-- ---------- modifier loadout ----------

	-- remember the player's modifier panel picks (GameManager, on a modified start)
	function self.saveModifierLoadout(player, selection)
		local clean = sanitizeLoadout(selection)
		if not clean then
			return false
		end
		local profile = self.get(player)
		profile.modifierLoadout = clean
		markDirty(player)
		return true
	end

	-- ---------- mobile HUD layout ----------

	local HUD_KEYS = { sprint = true, use = true, swap = true }

	function self.saveHudLayout(player, layout)
		if type(layout) ~= "table" then
			return false
		end
		local cfg = ctx.config.MOBILE_HUD or {}
		local minScale = cfg.MIN_SCALE or 0.6
		local maxScale = cfg.MAX_SCALE or 1.7
		local clean = {}
		for key, entry in pairs(layout) do
			if HUD_KEYS[key] and type(entry) == "table" then
				local x, y, scale = tonumber(entry.x), tonumber(entry.y), tonumber(entry.scale)
				-- n == n: not NaN, which a DataStore can't store (every save would fail)
				if x and y and scale and x == x and y == y and scale == scale then
					clean[key] = {
						x = math.clamp(x, 0, 1),
						y = math.clamp(y, 0, 1),
						scale = math.clamp(scale, minScale, maxScale),
					}
				end
			end
		end
		local profile = self.get(player)
		profile.hudLayout = clean
		markDirty(player)
		return true
	end

	-- ---------- client settings (stopwatch toggle, SFX volume) ----------

	function self.saveSettings(player, settings)
		if type(settings) ~= "table" then
			return false
		end
		local defaults = ctx.config.DEFAULT_SETTINGS or {}
		local clean = {}
		if settings.stopwatch == nil then
			clean.stopwatch = defaults.stopwatch ~= false
		else
			clean.stopwatch = settings.stopwatch == true
		end
		local vol = tonumber(settings.sfxVolume)
		clean.sfxVolume = vol and vol == vol and math.clamp(vol, 0, 1) or (defaults.sfxVolume or 1)
		local profile = self.get(player)
		profile.settings = clean
		markDirty(player)
		return true
	end

	-- ---------- leaderboard ----------

	local leaderboardCache = {} -- { { name, time } } sorted fastest first
	local leaderboardFetchedAt = 0
	local nameCache = {} -- [userId] = display name

	local function lookupName(userId)
		if nameCache[userId] then
			return nameCache[userId]
		end
		local inServer = Players:GetPlayerByUserId(userId)
		local name = inServer and inServer.DisplayName or nil
		if not name then
			pcall(function()
				name = Players:GetNameFromUserIdAsync(userId)
			end)
		end
		name = name or ("Player " .. userId)
		nameCache[userId] = name
		return name
	end

	local function refreshLeaderboard()
		if not timeStore or os.clock() - leaderboardFetchedAt < 60 then
			return
		end
		leaderboardFetchedAt = os.clock()
		pcall(function()
			local page = timeStore:GetSortedAsync(true, 10):GetCurrentPage()
			local fresh = {}
			for _, entry in ipairs(page) do
				local userId = tonumber(entry.key)
				if userId then
					table.insert(fresh, {
						name = lookupName(userId),
						time = entry.value / 1000,
					})
				end
			end
			leaderboardCache = fresh
		end)
	end

	-- ---------- stats payload for the menus ----------

	function self.sendStats(player)
		local profile = self.get(player)
		ctx.remotes.StatsData:FireClient(player, {
			wins = profile.wins,
			curriculums = profile.curriculums or 0,
			unlocked = profile.wins > 0,
			bestTime = profile.bestTime,
			bestGrade = profile.bestGrade,
			recent = profile.recent,
			binds = profile.binds or DEFAULT_BINDS,
			hudLayout = profile.hudLayout,
			settings = profile.settings or ctx.config.DEFAULT_SETTINGS,
			cosmetics = cosmeticPayload(profile),
			leaderboard = leaderboardCache,
			-- the modifier panel: may the player use it, and what they picked last
			modifiersUnlocked = ctx.modifiers and ctx.modifiers.isUnlocked(player) or false,
			modifierLoadout = profile.modifierLoadout,
		})
	end

	-- ---------- wiring ----------

	local statsDebounce = {} -- [player] = next allowed StatsRequest time
	ctx.remotes.StatsRequest.OnServerEvent:Connect(function(player)
		if (statsDebounce[player] or 0) > os.clock() then
			return
		end
		statsDebounce[player] = os.clock() + 1
		task.spawn(function()
			refreshLeaderboard()
			self.sendStats(player)
		end)
	end)

	ctx.remotes.SaveBinds.OnServerEvent:Connect(function(player, binds)
		self.saveBinds(player, binds)
	end)

	ctx.remotes.SaveHudLayout.OnServerEvent:Connect(function(player, layout)
		self.saveHudLayout(player, layout)
	end)

	ctx.remotes.SaveSettings.OnServerEvent:Connect(function(player, settings)
		self.saveSettings(player, settings)
	end)

	-- Shop requests rebuild worn accessories for everyone and send a full
	-- stats payload back, so each player gets a budget: SHOP_BURST at once,
	-- refilling at SHOP_RATE a second. Past it, requests are dropped.
	local SHOP_RATE, SHOP_BURST = 4, 8
	local shopBudget = {} -- [player] = { tokens, at }
	local function allowShopRequest(player)
		local now = os.clock()
		local budget = shopBudget[player]
		if not budget then
			budget = { tokens = SHOP_BURST, at = now }
			shopBudget[player] = budget
		end
		budget.tokens = math.min(SHOP_BURST, budget.tokens + (now - budget.at) * SHOP_RATE)
		budget.at = now
		if budget.tokens < 1 then
			return false
		end
		budget.tokens -= 1
		return true
	end

	ctx.remotes.BuyCosmetic.OnServerEvent:Connect(function(player, id)
		if type(id) ~= "string" or not allowShopRequest(player) then
			return
		end
		local ok, message = self.buyCosmetic(player, id)
		if ok and ctx.badges then
			ctx.badges.checkCosmetics(player, self.get(player).ownedCosmetics)
		end
		ctx.remotes.CosmeticResult:FireClient(player, ok, message, id, "buy")
		self.sendStats(player) -- refresh balance + owned set on the client
	end)

	ctx.remotes.EquipCosmetic.OnServerEvent:Connect(function(player, id)
		if type(id) ~= "string" or not allowShopRequest(player) then
			return
		end
		local ok, message = self.equipCosmetic(player, id)
		if ok and ctx.accessories then
			ctx.accessories.refresh(player) -- wear/swap a shop accessory right away
		end
		ctx.remotes.CosmeticResult:FireClient(player, ok, message, id, "equip")
		self.sendStats(player) -- refresh equipped set on the client
	end)

	ctx.remotes.SetCharmImage.OnServerEvent:Connect(function(player, text)
		if not allowShopRequest(player) then
			return
		end
		local ok, message = self.setCharmImage(player, text)
		if ok and ctx.accessories then
			ctx.accessories.refresh(player) -- show the new picture on the worn chain
		end
		ctx.remotes.CosmeticResult:FireClient(player, ok, message, nil, "image")
		self.sendStats(player)
	end)

	Players.PlayerAdded:Connect(function(player)
		task.spawn(function()
			self.get(player)
			refreshLeaderboard()
			self.sendStats(player)
		end)
	end)
	for _, player in ipairs(Players:GetPlayers()) do
		task.spawn(function()
			self.get(player)
			refreshLeaderboard()
			self.sendStats(player)
		end)
	end

	Players.PlayerRemoving:Connect(function(player)
		-- always write on leave (even with nothing new) to release the lock
		save(player, true)
		profiles[player] = nil
		dirty[player] = nil
		bestDirty[player] = nil
		loadFailed[player] = nil
		lockedAt[player] = nil
		statsDebounce[player] = nil
		shopBudget[player] = nil
		charmImageCooldown[player] = nil
	end)

	-- autosave: flush unsaved changes, and re-stamp every held lock before it
	-- could look stale to another server
	task.spawn(function()
		while true do
			task.wait(AUTOSAVE_INTERVAL)
			local now = os.clock()
			for player in pairs(profiles) do
				if player.Parent and (dirty[player] or bestDirty[player]
					or now - (lockedAt[player] or 0) > LOCK_REFRESH_SECONDS) then
					task.spawn(save, player)
				end
			end
		end
	end)

	if not RunService:IsStudio() then
		game:BindToClose(function()
			-- save everyone in parallel, then wait (BindToClose allows ~30s)
			local pending = 0
			for _, player in ipairs(Players:GetPlayers()) do
				if profiles[player] then
					pending += 1
					task.spawn(function()
						save(player, true) -- also lets go of the lock
						pending -= 1
					end)
				end
			end
			local deadline = os.clock() + 25
			while pending > 0 and os.clock() < deadline do
				task.wait(0.1)
			end
		end)
	end

	ctx.profiles = self
	return self
end

return PlayerProfiles
