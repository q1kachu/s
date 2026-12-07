if not game:IsLoaded() then
	game.Loaded:Wait()
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualUser = game:GetService("VirtualUser")
local LocalPlayer = Players.LocalPlayer or Players:GetPropertyChangedSignal("LocalPlayer"):Wait()

-- Anti-AFK
pcall(function()
	LocalPlayer.Idled:Connect(function()
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end)
end)

local GC = {}
local env = getgenv and getgenv() or {}
if env.AutoAchievements and env.AutoAchievements.Stop then
	pcall(env.AutoAchievements.Stop)
end
local running = true

GC.LogFolder = "AutoAchievements"
GC.EGG_ID = "cracked_egg"
GC.EGG_PRICE = 350
GC.MAX_PET_AGE = 6
GC.AUTO_BUY_EGG = true
GC.LOCK_SINGLE_PET_FOREVER = true -- drzi jednoho peta i po max age, dokud je v inventari

-- Pet Pen konfigurace
GC.PEN_ENABLED = true
GC.CRYSTAL_MODE = false
GC.PEN_SLOTS = 4
GC.PEN_CYCLE_SECONDS = 15
GC.PEN_COMMIT_FIRST = true
GC.PEN_USE_RECYCLER_FIRST = true
GC.PEN_TICKET_RESERVE = 0
GC.PEN_KEEP_BUCKS = 0
GC.PEN_CRACKED_PRICE = 350
GC.PEN_CRACKED_EGG = "cracked_egg"
GC.PEN_RECYCLER_EGG = "pet_recycler_2025_basic_egg"
GC.PEN_PRIORITY_EGGS = {
	"pet_recycler_2025_basic_egg",
	"cracked_egg",
}
GC.CRYSTAL_PEN_FALLBACK = {
	"ant",
	"mouse",
}

GC.NOISE = {
	["PetAPI/ReplicateActivePerformances"] = true,
	["PetAPI/ReplicatePerformanceModifiers"] = true,
	["PetAPI/ReplicateActiveReactions"] = true,
	["DownloadsAPI/Download"] = true,
	received_remote_event = true,
	setMemory = true,
	setMisc = true,
}

local writeLine = function() end
local logRing = {}
do
	local toFile = writeLine
	writeLine = function(level, message)
		table.insert(logRing, os.date("%H:%M:%S") .. " [" .. tostring(level) .. "] " .. string.sub(tostring(message), 1, 300))
		if #logRing > 150 then
			table.remove(logRing, 1)
		end
		toFile(level, message)
	end
end
local function log(level, message)
	writeLine(level, message)
end

local status = { now = "Ready", goal = "Farming pets", penGoal = "Pet Pen idle", queue = {} }
local function setNow(text)
	status.now = text or ""
end
local function setPenGoal(text)
	status.penGoal = text or ""
end
local function say(text, level)
	writeLine(level and string.upper(tostring(level)) or "SAY", text)
	setNow(text)
end

local clientData
do
	local ok, result = pcall(function()
		return require(ReplicatedStorage:WaitForChild("ClientModules", 15):WaitForChild("Core", 15):WaitForChild("ClientData", 15))
	end)
	if not ok or type(result) ~= "table" or type(result.get_data) ~= "function" then
		log("ERROR", "ClientData not usable: " .. tostring(result))
		return
	end
	clientData = result
end

local function getPlayerData()
	local ok, all = pcall(clientData.get_data)
	local mine = ok and type(all) == "table" and all[LocalPlayer.Name]
	return type(mine) == "table" and mine or nil
end

local function getKey(key)
	local mine = getPlayerData()
	return type(mine) == "table" and mine[key] or nil
end

local function currentPlace()
	local interior = getKey("house_interior")
	if type(interior) ~= "table" then
		return nil
	end
	if type(interior.interior_name) == "string" then
		return interior.interior_name
	end
	return interior.house_pos ~= nil and "housing" or nil
end

local function waitUntil(predicate, seconds)
	local deadline = os.clock() + seconds
	while os.clock() < deadline and running do
		local ok, result = pcall(predicate)
		if ok and result then
			return true
		end
		task.wait(0.1)
	end
	return false
end

GC.PLACE_NAMES = {
	HatShop = "the Accessory Shop", AutoShop = "the Dealership", ToyShop = "the Toy Shop",
	housing = "your house", MainMap = "town", PizzaShop = "the Pizza Place", Nursery = "the Nursery", School = "the School",
	Salon = "the Salon", Hospital = "the Hospital", CatCafe = "the Cat Cafe", Neighborhood = "the neighborhood",
}

local function placeName(place)
	return GC.PLACE_NAMES[place] or tostring(place)
end

local function prettyKind(kind)
	local s = tostring(kind or ""):gsub("_", " ")
	return (s:gsub("(%a)([%w']*)", function(first, rest)
		return string.upper(first) .. string.lower(rest)
	end))
end

GC.RemoteTimeout = 10
local api = ReplicatedStorage:WaitForChild("API", 15)

local function serialize(value, depth)
	local t = typeof(value)
	if t == "string" then
		return string.format("%q", #value > 150 and string.sub(value, 1, 150) .. "..." or value)
	elseif t == "Instance" then
		local ok, name = pcall(function() return value:GetFullName() end)
		return "<" .. value.ClassName .. " " .. (ok and name or "?") .. ">"
	elseif t == "table" then
		if depth >= 3 then
			return "{...}"
		end
		local parts, n = {}, 0
		for k, v in pairs(value) do
			n += 1
			if n > 15 then
				table.insert(parts, "...")
				break
			end
			table.insert(parts, "[" .. serialize(k, depth + 1) .. "]=" .. serialize(v, depth + 1))
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return tostring(value)
end

local function fire(remote, remoteName, timeout, ...)
	if not remote then
		log("ERROR", remoteName .. " not found")
		return false
	end
	local args = table.pack(...)
	if not GC.NOISE[remoteName] then
		local parts = {}
		for i = 1, args.n do
			parts[i] = serialize(args[i], 0)
		end
		log("SEND", remoteName .. "(" .. table.concat(parts, ", ") .. ")")
	end
	if not remote:IsA("RemoteFunction") then
		local ok, err = pcall(function() remote:FireServer(table.unpack(args, 1, args.n)) end)
		if not ok then
			log("ERROR", remoteName .. ": " .. tostring(err))
		end
		return ok
	end
	local finished, ok, result = false, nil, nil
	task.spawn(function()
		ok, result = pcall(function() return remote:InvokeServer(table.unpack(args, 1, args.n)) end)
		finished = true
	end)
	if timeout > 0 then
		waitUntil(function() return finished end, timeout)
	end
	if not finished then
		if timeout > 0 then
			log("WARN", remoteName .. ": no answer after " .. timeout .. " s")
		end
		return true
	end
	return ok, result
end

local function send(remoteName, ...)
	return fire(api and api:FindFirstChild(remoteName), remoteName, GC.RemoteTimeout, ...)
end
local function sendNoWait(remoteName, ...)
	return fire(api and api:FindFirstChild(remoteName), remoteName, 0, ...)
end

GC.ArrivalTimeout = 35
GC.DOORS = {
	MainMap = "Neighborhood/MainDoor", housing = "MainDoor",
	Nursery = "MainDoor", Hospital = "MainDoor", PizzaShop = "MainDoor", Salon = "MainDoor", School = "MainDoor",
	HatShop = "MainDoor", AutoShop = "MainDoor", ToyShop = "MainDoor", CatCafe = "MainDoor",
	Neighborhood = "MainDoor",
}
local interiorsM

local function isAt(place)
	local now = currentPlace()
	return type(now) == "string" and string.sub(now, 1, #place) == place
end
local function goTo(place)
	if not place or isAt(place) then
		return true
	end
	if not GC.DOORS[place] then
		return false, "no route to " .. place
	end
	if not interiorsM then
		local ok, module = pcall(function() return require(ReplicatedStorage.ClientModules.Core.InteriorsM.InteriorsM) end)
		if not ok or type(module) ~= "table" or type(module.enter) ~= "function" then
			return false, "InteriorsM not usable"
		end
		interiorsM = module
	end
	say("Heading to " .. placeName(place) .. "...")
	local options = place == "housing" and { house_owner = LocalPlayer } or {}
	task.spawn(pcall, interiorsM.enter, place, GC.DOORS[place], options)
	if waitUntil(function() return isAt(place) end, GC.ArrivalTimeout) then
		task.wait(0.5)
		return true
	end
	return false, "still in " .. tostring(currentPlace())
end

local function money()
	return tonumber(getKey("money")) or 0
end

local function canAfford(price)
	return money() >= (tonumber(price) or 0)
end

local function penTickets()
	local data = getPlayerData()
	if type(data) ~= "table" then
		return 0
	end
	for _, k in ipairs({ "tickets", "event_tickets", "recycler_tickets", "currency" }) do
		local val = data[k]
		if type(val) == "number" then
			return val
		elseif type(val) == "table" and type(val.tickets) == "number" then
			return val.tickets
		end
	end
	return 0
end

local function itemsOf(category, wanted)
	local inventory = getKey("inventory")
	local items = type(inventory) == "table" and type(inventory[category]) == "table" and inventory[category] or {}
	local list = {}
	for key, item in pairs(items) do
		if type(item) == "table" then
			local id = tostring(item.id)
			if wanted == nil or (type(wanted) == "function" and wanted(id)) or (type(wanted) == "table" and wanted[id]) then
				table.insert(list, { unique = tostring(item.unique or key), id = id, properties = item.properties })
			end
		end
	end
	table.sort(list, function(a, b) return a.unique < b.unique end)
	return list
end

local function findPetByUnique(unique)
	if not unique then
		return nil
	end
	for _, pet in ipairs(itemsOf("pets", nil)) do
		if pet.unique == unique then
			return pet
		end
	end
	return nil
end

local function firstOf(category, ids)
	for _, id in ipairs(ids) do
		local found = itemsOf(category, { [id] = true })[1]
		if found then
			return found
		end
	end
	return nil
end

local function equippedPets()
	local equip = getKey("equip_manager")
	local list = {}
	for _, pet in pairs(type(equip) == "table" and type(equip.pets) == "table" and equip.pets or {}) do
		if type(pet) == "table" and type(pet.unique) == "string" then
			table.insert(list, pet)
		end
	end
	return list
end

local function isEquipped(unique)
	for _, pet in ipairs(equippedPets()) do
		if pet.unique == unique then
			return true
		end
	end
	return false
end

local function isInPen(unique)
	local ipm = getKey("idle_progression_manager")
	local active = type(ipm) == "table" and type(ipm.active_pets) == "table" and ipm.active_pets or nil
	return active ~= nil and active[unique] ~= nil
end

local function petWrapper(unique)
	local wrappers = getKey("pet_char_wrappers_raw")
	for _, wrapper in pairs(type(wrappers) == "table" and wrappers or {}) do
		if type(wrapper) == "table" and wrapper.pet_unique == unique then
			return wrapper
		end
	end
	return nil
end

local function petStreamingId(unique)
	local wrapper = petWrapper(unique)
	return wrapper and type(wrapper.char) == "string" and wrapper.char or nil
end

local function petModel(unique)
	local streamingId = petStreamingId(unique)
	local folder = workspace:FindFirstChild("Pets")
	if not (streamingId and folder) then
		return nil
	end
	for _, model in ipairs(folder:GetChildren()) do
		local ok, value = pcall(function() return model:GetAttribute("StreamingId") end)
		if ok and value == streamingId then
			return model
		end
	end
	return nil
end

local inventoryDB
local function dbEntry(kind)
	if inventoryDB == nil then
		local ok, db = pcall(function()
			return require(ReplicatedStorage:WaitForChild("Fsys", 10)).load("InventoryDB")
		end)
		inventoryDB = ok and type(db) == "table" and db or false
	end
	local entry = inventoryDB and type(inventoryDB.pets) == "table" and inventoryDB.pets[tostring(kind or "")]
	return type(entry) == "table" and entry or nil
end

local function isEgg(kind)
	local entry = dbEntry(kind)
	if entry and entry.is_egg ~= nil then
		return entry.is_egg == true
	end
	return string.sub(tostring(kind or ""), -4) == "_egg"
end

local function isTemporary(kind)
	local entry = dbEntry(kind)
	return entry ~= nil and entry.temporary == true
end

local function getPetAge(pet)
	return type(pet.properties) == "table" and (tonumber(pet.properties.age) or tonumber(pet.properties.friendship_level)) or 1
end

local function allPetsMaxAge()
	local hasRealPet = false
	for _, pet in ipairs(itemsOf("pets", nil)) do
		if not isTemporary(pet.id) and not isEgg(pet.id) and not isInPen(pet.unique) then
			hasRealPet = true
			if getPetAge(pet) < GC.MAX_PET_AGE then
				return false
			end
		end
	end
	return hasRealPet
end

local function findEgg()
	for _, pet in ipairs(itemsOf("pets", nil)) do
		if not isTemporary(pet.id) and isEgg(pet.id) and not isInPen(pet.unique) then
			return pet
		end
	end
	return nil
end

local function unanchorEggModel()
	task.wait(1)
	local petsFolder = workspace:FindFirstChild("Pets")
	local eggModel = petsFolder and petsFolder:FindFirstChild("Cracked Egg")
	if eggModel then
		sendNoWait("PetAPI/UnanchorPetPostSpawn", eggModel)
	end
end

local sessionPet = nil

local buyingMainEgg = false
local function autoBuyEggIfNeeded()
	if not GC.AUTO_BUY_EGG then
		return false
	end
	-- Pokud uz mame zamceneho peta v inventari, nekupujeme nove vajicko a nemenime peta
	if sessionPet and findPetByUnique(sessionPet.unique) then
		return false
	end
	if not allPetsMaxAge() then
		return false
	end
	if findEgg() ~= nil then
		return false
	end
	if money() < GC.EGG_PRICE then
		return false
	end
	buyingMainEgg = true
	local ok = false
	local before = #itemsOf("pets", nil)
	say("All pets full grown -> buying " .. GC.EGG_ID)
	send("ShopAPI/BuyItem", "pets", GC.EGG_ID, { buy_count = 1 })
	unanchorEggModel()
	if waitUntil(function() return #itemsOf("pets", nil) > before end, 8) then
		local egg = findEgg()
		if egg then
			send("ToolAPI/Equip", egg.unique, { equip_as_last = false, use_sound_delay = true })
			waitUntil(function() return isEquipped(egg.unique) end, 6)
		end
		ok = true
	end
	buyingMainEgg = false
	return ok
end

local function choosePet()
	-- Pokud uz mame zvoleneho peta a porad je v inventari, nikdy ho nezmenime
	if sessionPet then
		local existing = findPetByUnique(sessionPet.unique)
		if existing then
			sessionPet.kind = existing.id
			if GC.LOCK_SINGLE_PET_FOREVER or getPetAge(existing) < GC.MAX_PET_AGE then
				return sessionPet
			end
		end
		-- Vybrany pet uz v inventari neni (napr. byl pouzit/vymenen) -> vybere se novy jednou
		sessionPet = nil
	end

	local maxAge = allPetsMaxAge()
	local egg = findEgg()

	-- 1. Nejdrive vsechny ne-egg pety mimo pen, ktere nejsou na max age (nejnizsi age prvni)
	local lowestPet, lowestAge = nil, math.huge
	local anyMaxPet, highestMaxAge = nil, -math.huge
	for _, pet in ipairs(itemsOf("pets", nil)) do
		if not isTemporary(pet.id) and not isEgg(pet.id) and not isInPen(pet.unique) then
			local age = getPetAge(pet)
			if age < GC.MAX_PET_AGE then
				if age < lowestAge then
					lowestAge = age
					lowestPet = { unique = pet.unique, kind = pet.id }
				end
			else
				if age > highestMaxAge then
					highestMaxAge = age
					anyMaxPet = { unique = pet.unique, kind = pet.id }
				end
			end
		end
	end

	if lowestPet then
		sessionPet = lowestPet
		say("Locked single farm pet: " .. prettyKind(sessionPet.kind), "info")
		return sessionPet
	end

	-- 2. Az kdyz jsou vsichni reali peti na max age, otevirame vajicko mimo pen
	if maxAge and egg then
		sessionPet = { unique = egg.unique, kind = egg.id }
		say("Locked single farm egg: " .. prettyKind(sessionPet.kind), "info")
		return sessionPet
	end

	-- 3. Fallback kdyz nemame zadneho peta pod max age ani vajicko
	sessionPet = anyMaxPet or egg
	if sessionPet then
		say("Locked single farm pet: " .. prettyKind(sessionPet.kind), "info")
	end
	return sessionPet
end

local function firstPet()
	local pet = choosePet()
	if not pet then
		return nil
	end
	for _, equipped in ipairs(equippedPets()) do
		if equipped.unique == pet.unique then
			return pet
		end
	end
	send("ToolAPI/Equip", pet.unique, { equip_as_last = false, use_sound_delay = true })
	waitUntil(function() return isEquipped(pet.unique) end, 6)
	return pet
end

local function ensureModel(pet)
	local model = petModel(pet.unique)
	if model then
		return model
	end
	firstPet()
	waitUntil(function()
		model = petModel(pet.unique)
		return model ~= nil
	end, 10)
	return model
end

local function houseFurnitureKeys()
	local interior = getKey("house_interior")
	local keys = {}
	for key in pairs(type(interior) == "table" and type(interior.furniture) == "table" and interior.furniture or {}) do
		keys[key] = true
	end
	return keys
end

local function buyFurniture(kind, x, z)
	local before = houseFurnitureKeys()
	send("HousingAPI/BuyFurnitures", { { properties = { cframe = CFrame.new(x, 0, z) }, kind = kind } })
	local newKey
	waitUntil(function()
		for key in pairs(houseFurnitureKeys()) do
			if not before[key] then
				newKey = key
				return true
			end
		end
		return false
	end, 6)
	return newKey
end

GC.PLACE_SPOTS = { { 39.1, -13.2 }, { 38.5, -8.5 }, { 14.5, -31 }, { 10.6, -19.6 }, { 12.4, -24 } }
local function placeFurniture(kind)
	local ok, why = goTo("housing")
	if not ok then
		return nil, why
	end
	for _, spot in ipairs(GC.PLACE_SPOTS) do
		local key = buyFurniture(kind, spot[1], spot[2])
		if key then
			return key
		end
	end
	return nil, "no spot for " .. kind
end

local function character()
	return LocalPlayer.Character
end

GC.BuyFood = true
local function needsOf(unique)
	local managerData = getKey("ailments_manager")
	local ailments = type(managerData) == "table" and type(managerData.ailments) == "table" and managerData.ailments[unique]
	local list = {}
	for key, raw in pairs(type(ailments) == "table" and ailments or {}) do
		local kind = tostring((type(raw) == "table" and (raw.kind or raw.ailment_key or raw.name)) or key)
		local rate = type(raw) == "table" and tonumber(raw.rate) or 0
		list[kind] = {
			kind = kind,
			rate = rate,
			started = rate > 0,
			progress = type(raw) == "table" and tonumber(raw.progress) or 0,
			raw = raw,
		}
	end
	return list
end

local function needGone(pet, kind)
	return function()
		return needsOf(pet.unique)[kind] == nil
	end
end

local function needStarted(pet, kind)
	return function()
		local entry = needsOf(pet.unique)[kind]
		return entry == nil or entry.started
	end
end

local function waitNeedDone(pet, kind, extra)
	local entry = needsOf(pet.unique)[kind]
	local expected = (entry and entry.rate > 0) and (1 / entry.rate) or 30
	return waitUntil(needGone(pet, kind), math.min(expected + (extra or 20), 200))
end

local function isSitting()
	local sm = getKey("state_manager_raw")
	return type(sm) == "table" and sm.is_sitting == true
end

local function standUp()
	if isSitting() then
		send("AdoptAPI/ExitSeatStates")
		waitUntil(function() return not isSitting() end, 4)
	end
end

local function petOnFurniture(pet)
	local streamingId = petStreamingId(pet.unique)
	local interior = getKey("house_interior")
	for _, piece in pairs(type(interior) == "table" and type(interior.furniture) == "table" and interior.furniture or {}) do
		if type(piece) == "table" and type(piece.occupied) == "table" then
			for _, who in pairs(piece.occupied) do
				if who == streamingId then
					return true
				end
			end
		end
	end
	return false
end

local function petOff(pet)
	if petOnFurniture(pet) then
		send("PetAPI/ExitFurnitureUseStates", pet.unique)
		waitUntil(function() return not petOnFurniture(pet) end, 4)
	end
end

GC.NEED_PLACE = {
	salon = "Salon", bored = "MainMap", cat_cafe = "CatCafe", pizza_party = "PizzaShop",
	school = "School", sick = "Hospital", camping = "MainMap", beach_party = "MainMap",
}
GC.NEED_SPOT = {
	camping = { -18.443, 37.204, -1046.005 },
	beach_party = { -579.456, 25.634, -1496.408 },
	bored = { -401.629, 29.779, -1760.047 },
}
GC.NEED_FURNITURE = {
	sleepy = { "basicbed" },
	dirty = { "cheap_pet_bathtub", "stylishshower", "modernshower", "cheap_pet_bathtub_tutorial" },
	toilet = { "toilet" },
}
GC.USE_BLOCK = {
	modernshower = "UseBlock", cheap_pet_bathtub_tutorial = "UseBlock",
	ailments_refresh_2024_cheap_food_bowl = "UseBlock", cheap_pet_bathtub = "UseBlock",
	basicbed = "Seat1", stylishshower = "UseBlock", toilet = "Seat1",
}
GC.FOOD_BOWLS = { "ailments_refresh_2024_cheap_food_bowl" }
GC.NEED_ITEMS = { hungry = { "sandwich-default", "cheese", "hotdog" }, thirsty = { "water", "chocolate_milk" } }
GC.NEED_BUY = { hungry = { id = "hotdog", options = { buy_count = 1 } }, thirsty = { id = "water", options = {} } }
GC.FOOD_CREATOR = "__Enum_PetObjectCreatorType_2"
GC.TOY_CREATOR = "__Enum_PetObjectCreatorType_1"

local function pivotTo(position)
	local char = character()
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then
		return false
	end
	local streamed = false
	task.spawn(function()
		pcall(function() LocalPlayer:RequestStreamAroundAsync(position, 15) end)
		streamed = true
	end)
	waitUntil(function() return streamed end, 3)
	local y = position.Y + 2
	pcall(function()
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { char }
		local hit = workspace:Raycast(position + Vector3.new(0, 60, 0), Vector3.new(0, -200, 0), params)
		if hit then
			y = hit.Position.Y + 3
		end
	end)
	for _ = 1, 3 do
		pcall(function() char:PivotTo(CFrame.new(position.X, y, position.Z)) end)
		task.wait(2)
		local p = root.Position
		if math.abs(p.X - position.X) < 25 and math.abs(p.Z - position.Z) < 25 then
			return true
		end
	end
	return false
end

local function talkToDoctor()
	local interior = getKey("house_interior")
	for key, piece in pairs(type(interior) == "table" and type(interior.furniture) == "table" and interior.furniture or {}) do
		if type(piece) == "table" and piece.id == "doctor" then
			send("HousingAPI/ActivateInteriorFurniture", key, "UseBlock", "Yes", character())
			return true
		end
	end
	return false
end

local function locationNeed(pet, kind)
	local entry = needsOf(pet.unique)[kind]
	if entry and not entry.started then
		standUp()
		local ok, why = goTo(GC.NEED_PLACE[kind])
		if not ok then
			return false, why
		end
		firstPet()
		local spot = GC.NEED_SPOT[kind]
		if spot and not waitUntil(needStarted(pet, kind), 3) then
			pivotTo(Vector3.new(spot[1], spot[2], spot[3]))
		end
		if kind == "sick" and not waitUntil(needStarted(pet, kind), 4) then
			talkToDoctor()
		end
		if not waitUntil(needStarted(pet, kind), 20) then
			return false, "need did not start"
		end
	end
	if waitNeedDone(pet, kind, 20) then
		return true
	end
	return false, kind .. " did not finish"
end

local function furnitureSpots(kinds)
	if not isAt("housing") then
		return {}, "not at home"
	end
	local rank = {}
	for i, kind in ipairs(kinds) do
		rank[kind] = i
	end
	local interior = getKey("house_interior")
	local candidates = {}
	for key, piece in pairs(type(interior) == "table" and type(interior.furniture) == "table" and interior.furniture or {}) do
		if type(piece) == "table" and rank[piece.id] then
			table.insert(candidates, { key = tostring(key), kind = piece.id })
		end
	end
	if #candidates == 0 then
		return {}, "no furniture"
	end
	table.sort(candidates, function(a, b)
		if rank[a.kind] ~= rank[b.kind] then
			return rank[a.kind] < rank[b.kind]
		end
		return a.key < b.key
	end)
	local folder = workspace:FindFirstChild("HouseInteriors")
	folder = folder and folder:FindFirstChild("furniture")
	local prefix = LocalPlayer.Name .. "/"
	local spots = {}
	for _, candidate in ipairs(candidates) do
		local suffix = "/" .. candidate.key
		for _, holder in ipairs(folder and folder:GetChildren() or {}) do
			local name = holder.Name
			if string.sub(name, 1, #prefix) == prefix and string.sub(name, -#suffix) == suffix then
				for _, model in ipairs(holder:GetChildren()) do
					if model:IsA("Model") and model:GetAttribute("furniture_unique") == candidate.key then
						local useName = GC.USE_BLOCK[candidate.kind]
						local blocks = model:FindFirstChild("UseBlocks")
						local part = blocks and useName and blocks:FindFirstChild(useName)
						if part then
							table.insert(spots, {
								key = candidate.key, kind = candidate.kind, useName = useName,
								cframe = part.CFrame * CFrame.new(0, part.Size.Y / 2, 0),
							})
						end
					end
				end
			end
		end
	end
	return spots, #spots == 0 and "not loaded" or nil
end

GC.FREE_FURNITURE = { dirty = "cheap_pet_bathtub" }
local placedFree = {}
local function useFurniture(pet, kind, kinds)
	standUp()
	local ok, why = goTo("housing")
	if not ok then
		return false, why
	end
	local tried = {}
	for _ = 1, 2 do
		local spots, reason = {}, nil
		waitUntil(function()
			spots, reason = furnitureSpots(kinds)
			return #spots > 0 or string.sub(tostring(reason), 1, 3) == "no "
		end, 10)
		local entry = needsOf(pet.unique)[kind]
		if not entry or entry.started then
			break
		end
		local model = ensureModel(pet)
		if not model then
			return false, "no pet model"
		end
		for _, spot in ipairs(spots) do
			if not tried[spot.key] then
				tried[spot.key] = true
				petOff(pet)
				sendNoWait("HousingAPI/ActivateFurniture", LocalPlayer, spot.key, spot.useName, { cframe = spot.cframe }, model)
				if waitUntil(needStarted(pet, kind), 6) then
					break
				end
			end
		end
		if waitUntil(needStarted(pet, kind), 0.5) then
			break
		end
		local free = GC.FREE_FURNITURE[kind]
		if not free or placedFree[kind] then
			petOff(pet)
			return false, "no furniture started need"
		end
		placedFree[kind] = true
		placeFurniture(free)
	end
	if not waitUntil(needStarted(pet, kind), 0.5) then
		petOff(pet)
		return false, "no furniture started need"
	end
	local done = waitNeedDone(pet, kind, 15)
	petOff(pet)
	return done, (not done) and (kind .. " did not finish") or nil
end

local function furnitureNeed(pet, kind)
	return useFurniture(pet, kind, GC.NEED_FURNITURE[kind])
end

local function petObjects()
	local folder = workspace:FindFirstChild("PetObjects")
	local set = {}
	for _, child in ipairs(folder and folder:GetChildren() or {}) do
		set[child] = true
	end
	return set
end

local function newPetObject(before)
	local folder = workspace:FindFirstChild("PetObjects")
	for _, child in ipairs(folder and folder:GetChildren() or {}) do
		if not before[child] then
			return child
		end
	end
	return nil
end

local function giveItem(pet, item, done)
	local model = ensureModel(pet)
	if not model then
		return false, "no pet model"
	end
	local before = petObjects()
	send("ToolAPI/Equip", item.unique, { equip_as_last = false, use_sound_delay = true })
	task.wait(0.5)
	send("AdoptAPI/FocusPet", model)
	send("ToolAPI/ServerUseTool", item.unique, "START")
	send("PetObjectAPI/CreatePetObject", GC.FOOD_CREATOR, { additional_consume_uniques = {}, pet_unique = pet.unique, unique_id = item.unique })
	send("ToolAPI/Unequip", item.unique, nil)
	send("AdoptAPI/UnfocusPet", model)
	if waitUntil(done, 10) then
		return true
	end
	local object = newPetObject(before)
	if not object then
		return false, "no object"
	end
	send("PetObjectAPI/GrabPetObject", model, object)
	task.wait(1)
	send("PetAPI/ConsumeFoodObject", object, pet.unique)
	local ok = waitUntil(done, 6)
	return ok, (not ok) and "not consumed" or nil
end

local function feedNeed(pet, kind)
	standUp()
	local done = needGone(pet, kind)
	for _ = 1, 3 do
		if done() then
			return true
		end
		local item = firstOf("food", GC.NEED_ITEMS[kind])
		if not item and kind == "hungry" and (isAt("housing") or not GC.BuyFood) then
			local ok = useFurniture(pet, kind, GC.FOOD_BOWLS)
			if ok or done() then
				return true
			end
		end
		if not item and GC.BuyFood then
			local buy = GC.NEED_BUY[kind]
			send("ShopAPI/BuyItem", "food", buy.id, buy.options)
			waitUntil(function()
				item = firstOf("food", { buy.id })
				return item ~= nil
			end, 6)
		end
		if not item then
			return false, "no item"
		end
		if giveItem(pet, item, done) then
			return true
		end
	end
	return done(), "still " .. kind
end

local function playNeed(pet)
	local toy = firstOf("toys", { "squeaky_bone_default" })
	if not toy then
		return false, "no bone"
	end
	local model = ensureModel(pet)
	if not model then
		return false, "no pet model"
	end
	local holding = false
	for _ = 1, 6 do
		local entry = needsOf(pet.unique).play
		if not entry then
			return true
		end
		local progressBefore = entry.progress
		local before = petObjects()
		send("ToolAPI/Equip", toy.unique, {})
		if holding then
			send("PetObjectAPI/DropPetObject", model)
			holding = false
		end
		task.wait(0.5)
		send("ToolAPI/ServerUseTool", toy.unique, "START")
		send("PetObjectAPI/CreatePetObject", GC.TOY_CREATOR, { reaction_name = "ThrowToyReaction", unique_id = toy.unique })
		send("ToolAPI/Unequip", toy.unique, { from_throw_toy = true })
		send("ToolAPI/ServerUseTool", toy.unique, "END", nil)
		local function caught()
			local now = needsOf(pet.unique).play
			return now == nil or now.progress > progressBefore
		end
		if not waitUntil(caught, 6) then
			local object = newPetObject(before)
			if object then
				send("PetObjectAPI/GrabPetObject", model, object, nil)
			end
			if not waitUntil(caught, 4) then
				break
			end
		end
		holding = true
		task.wait(1)
	end
	if holding then
		send("ToolAPI/Equip", toy.unique, {})
		send("PetObjectAPI/DropPetObject", model)
		send("ToolAPI/Unequip", toy.unique, nil)
	end
	return needsOf(pet.unique).play == nil
end

local function walkAround(seconds, done, tick)
	local char = character()
	local humanoid = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not (humanoid and root) then
		return false
	end
	local start = root.Position
	local fx, fz = 0, -1
	pcall(function()
		local look = root.CFrame.LookVector
		local length = math.sqrt(look.X * look.X + look.Z * look.Z)
		if length > 0.1 then
			fx, fz = look.X / length, look.Z / length
		end
	end)
	local rx, rz = -fz, fx
	local points = {
		Vector3.new(start.X + (fx - rx) * 30, start.Y, start.Z + (fz - rz) * 30),
		Vector3.new(start.X + (fx + rx) * 30, start.Y, start.Z + (fz + rz) * 30),
		start,
	}
	local elapsed, index = 0, 0
	while elapsed < seconds and running do
		index = index % #points + 1
		local target = points[index]
		local legTime, still, last = 0, 0, root.Position
		while legTime < 5 and elapsed < seconds and running do
			humanoid:MoveTo(target)
			task.wait(0.5)
			legTime += 0.5
			elapsed += 0.5
			if tick then
				tick(start)
			end
			if done() then
				return true
			end
			local p = root.Position
			if math.sqrt((p.X - target.X) ^ 2 + (p.Z - target.Z) ^ 2) < 4 then
				break
			end
			if math.sqrt((p.X - last.X) ^ 2 + (p.Z - last.Z) ^ 2) < 0.5 then
				still += 0.5
				if still >= 2.5 then
					break
				end
			else
				still = 0
			end
			last = p
		end
	end
	return done()
end

local function movingNeed(pet, kind)
	standUp()
	if not isAt("MainMap") then
		local ok, why = goTo("MainMap")
		if not ok then
			return false, why
		end
		task.wait(2)
	end
	firstPet()
	local stroller
	if kind == "walk" then
		send("ToolAPI/Unequip", pet.unique, nil)
		waitUntil(function() return not isEquipped(pet.unique) end, 4)
		task.wait(1)
		send("ToolAPI/Equip", pet.unique, { equip_as_last = true })
		waitUntil(function() return isEquipped(pet.unique) end, 6)
	else
		stroller = firstOf("strollers", { "stroller-default" }) or itemsOf("strollers", nil)[1]
		if not stroller then
			return false, "no stroller"
		end
		local model = ensureModel(pet)
		local wrapper = petWrapper(pet.unique)
		if not (model and wrapper) then
			return false, "no pet model"
		end
		local sit = table.clone(wrapper)
		sit.char, sit.controller, sit.entity_controller, sit.player = model, LocalPlayer, LocalPlayer, LocalPlayer
		send("ToolAPI/Equip", stroller.unique, { chars_to_sit = { sit } })
		task.wait(1)
	end
	local lastUse, ticks = 0, 0
	local done = needGone(pet, kind)
	walkAround(150, done, function(start)
		ticks += 1
		local char = character()
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if stroller and os.clock() - lastUse > 2 then
			lastUse = os.clock()
			sendNoWait("ToolAPI/ServerUseTool", stroller.unique, "START")
			sendNoWait("ToolAPI/ServerUseTool", stroller.unique, "END", nil)
		end
		if stroller and ticks % 4 == 1 then
			pcall(function()
				for _, holder in ipairs(char:GetChildren()) do
					if holder:IsA("Tool") or holder:IsA("Model") then
						for _, part in ipairs(holder:GetDescendants()) do
							if part:IsA("BasePart") then
								part.CanCollide = false
							end
						end
					end
				end
			end)
		end
		if root and (root.Position - start).Magnitude > 400 then
			pcall(function()
				root.AssemblyLinearVelocity = Vector3.zero
				char:PivotTo(CFrame.new(start + Vector3.new(0, 3, 0)))
			end)
		end
	end)
	if stroller then
		send("AdoptAPI/UnequipStroller")
		send("ToolAPI/Unequip", stroller.unique, nil)
	end
	return done(), kind .. " did not finish"
end

local function petMeNeed(pet)
	local model = ensureModel(pet)
	if not model then
		return false, "no pet model"
	end
	send("AdoptAPI/FocusPet", model)
	task.wait(1)
	send("PetAPI/ReplicateActivePerformances", model, { FocusPet = true, Petting = true })
	task.wait(2)
	send("PetAPI/ReplicateActivePerformances", model, { FocusPet = true, PettingHappy = true })
	task.wait(1)
	send("PetAPI/ReplicateActivePerformances", model, { FocusPet = true })
	send("PetAPI/PetPetted", pet.unique, LocalPlayer)
	send("AilmentsAPI/ProgressPetMeAilment", pet.unique)
	task.wait(1)
	send("AdoptAPI/UnfocusPet", model)
	return waitUntil(needGone(pet, "pet_me"), 6)
end

local NEED_DO = {
	pet_me = petMeNeed,
	hungry = feedNeed,
	thirsty = feedNeed,
	play = playNeed,
	walk = movingNeed,
	ride = movingNeed,
}
for kind in pairs(GC.NEED_PLACE) do
	NEED_DO[kind] = locationNeed
end
for kind in pairs(GC.NEED_FURNITURE) do
	NEED_DO[kind] = furnitureNeed
end

GC.NEED_ORDER = {
	"pet_me", "hungry", "thirsty", "play", "sleepy", "dirty", "toilet", "sick",
	"salon", "school", "cat_cafe", "pizza_party", "camping", "beach_party", "bored", "walk", "ride",
}

local failedNeed, failCount = {}, {}
local function needReady(kind, needs)
	return needs[kind] ~= nil and NEED_DO[kind] ~= nil and os.clock() - (failedNeed[kind] or -1000) > 90
end

local function careStep()
	pcall(autoBuyEggIfNeeded)
	local pet = firstPet()
	if not pet then
		task.wait(2)
		return false
	end
	local needs = needsOf(pet.unique)
	for _, kind in ipairs(GC.NEED_ORDER) do
		if needReady(kind, needs) then
			local ok = pcall(NEED_DO[kind], pet, kind)
			if not ok then
				failCount[kind] = (failCount[kind] or 0) + 1
				failedNeed[kind] = os.clock() + (failCount[kind] >= 3 and 510 or 90)
			else
				failCount[kind] = 0
			end
			return true
		end
	end
	task.wait(5)
	return true
end

-- ==================================================================
-- PET PEN SYSTEM (Priorita: 1. NEON, 2. NORMAL, 3. EGGS, 4. NAKUP EGGS)
-- ==================================================================
local penPrioritySet = {}
for _, v in ipairs(GC.PEN_PRIORITY_EGGS) do
	penPrioritySet[string.lower(tostring(v))] = true
end

local crystalFallbackSet = {}
for _, v in ipairs(GC.CRYSTAL_PEN_FALLBACK) do
	crystalFallbackSet[string.lower(tostring(v))] = true
end

local function doNeonFusion()
	local data = getPlayerData()
	local pets = data and data.inventory and data.inventory.pets
	if type(pets) ~= "table" then
		return 0
	end

	local groups = {}
	for uniqueId, petData in pairs(pets) do
		if type(petData) == "table" and type(petData.id) == "string" then
			local props = type(petData.properties) == "table" and petData.properties or {}
			local age = tonumber(props.age) or 0
			local isNeon = props.neon == true
			local isMega = props.mega_neon == true
			if age >= 6 and not isNeon and not isMega and not isInPen(uniqueId) then
				groups[petData.id] = groups[petData.id] or {}
				table.insert(groups[petData.id], uniqueId)
			end
		end
	end

	local fusions = 0
	for _, list in pairs(groups) do
		while #list >= 4 and running and GC.PEN_ENABLED do
			local batch = {
				table.remove(list, 1),
				table.remove(list, 1),
				table.remove(list, 1),
				table.remove(list, 1),
			}
			local ok = send("PetAPI/DoNeonFusion", { batch[1], batch[2], batch[3], batch[4] })
			if ok then
				fusions += 1
				say("Fused 4x age-6 pets into Neon", "ok")
				task.wait(2)
			else
				break
			end
		end
	end
	return fusions
end

local function penSnapshot()
	local data = getPlayerData()
	if not data or not data.idle_progression_manager or type(data.idle_progression_manager.active_pets) ~= "table" then
		return {}
	end
	local snapshot = {}
	local petsInv = data.inventory and data.inventory.pets or {}
	for uniqueId, _ in pairs(data.idle_progression_manager.active_pets) do
		local pet = petsInv[uniqueId]
		if type(pet) == "table" then
			local props = type(pet.properties) == "table" and pet.properties or {}
			table.insert(snapshot, {
				unique_id = tostring(uniqueId),
				name = tostring(pet.id or ""),
				age = tonumber(props.age) or 0,
				neon = props.neon == true,
			})
		end
	end
	return snapshot
end

local function penAddPet(uniqueId)
	return send("IdleProgressionAPI/AddPet", uniqueId)
end

local function penRemovePet(uniqueId)
	return send("IdleProgressionAPI/RemovePet", uniqueId)
end

local function penPurgeTrash()
	local data = getPlayerData()
	if not data or not data.idle_progression_manager or type(data.idle_progression_manager.active_pets) ~= "table" then
		return 0
	end
	local removed = 0
	local activePets = data.idle_progression_manager.active_pets
	local petsInv = data.inventory and data.inventory.pets or {}

	local swapBudget = 0
	if GC.CRYSTAL_MODE then
		for uniqueId, petData in pairs(petsInv) do
			local age = tonumber(petData.properties and petData.properties.age) or 0
			if string.lower(tostring(petData.id or "")) == string.lower(GC.PEN_CRACKED_EGG) and age < 6 and not activePets[uniqueId] then
				swapBudget += 1
			end
		end
		swapBudget += math.max(0, math.floor((money() - GC.PEN_KEEP_BUCKS) / GC.PEN_CRACKED_PRICE))
	end

	for uniqueId, _ in pairs(activePets) do
		local pet = petsInv[uniqueId]
		if type(pet) == "table" and pet.id and type(pet.properties) == "table" then
			local cleanName = string.lower(tostring(pet.id))
			local age = tonumber(pet.properties.age) or 0
			local isAllowedPet = (not isTemporary(pet.id)) and (age < GC.MAX_PET_AGE)
			local isTrash
			if GC.CRYSTAL_MODE then
				if cleanName == string.lower(GC.PEN_CRACKED_EGG) then
					isTrash = false
				elseif crystalFallbackSet[cleanName] and swapBudget <= 0 then
					isTrash = false
				else
					isTrash = true
					if crystalFallbackSet[cleanName] then
						swapBudget -= 1
					end
				end
			else
				isTrash = not isAllowedPet and not penPrioritySet[cleanName]
			end
			if isTrash then
				say("Purging from pen: " .. prettyKind(pet.id), "info")
				penRemovePet(uniqueId)
				removed += 1
				task.wait(0.7)
			end
		end
	end
	return removed
end

local function penBuyOneEgg()
	local tickets = penTickets()

	-- Recycler egg za tikety (pokud nejsou v Crystal režimu a tikety jsou nad rezervou)
	if GC.PEN_USE_RECYCLER_FIRST and not GC.CRYSTAL_MODE and tickets > GC.PEN_TICKET_RESERVE then
		say("Buying a recycler egg with tickets (" .. tickets .. " left)", "info")
		local before = #itemsOf("pets", nil)
		send("ShopAPI/BuyItem", "pets", GC.PEN_RECYCLER_EGG, { buy_count = 1 })
		if waitUntil(function() return #itemsOf("pets", nil) > before end, 8) then
			return GC.PEN_RECYCLER_EGG
		end
		send("RecyclerAPI/BuyEgg", GC.PEN_RECYCLER_EGG, { buy_count = 1 })
		if waitUntil(function() return #itemsOf("pets", nil) > before end, 5) then
			return GC.PEN_RECYCLER_EGG
		end
		say("Recycler purchase failed, falling back to cracked egg", "warn")
	end

	-- Cracked egg za Bucks
	if canAfford(GC.PEN_CRACKED_PRICE) then
		say("Buying a Cracked Egg (" .. GC.PEN_CRACKED_PRICE .. " Bucks)", "info")
		local before = #itemsOf("pets", nil)
		send("ShopAPI/BuyItem", "pets", GC.PEN_CRACKED_EGG, { buy_count = 1 })
		if waitUntil(function() return #itemsOf("pets", nil) > before end, 8) then
			return GC.PEN_CRACKED_EGG
		end
		return nil
	end

	return nil
end

local function penAddPriorityPets(snapshot)
	if buyingMainEgg then
		return 0
	end
	local data = getPlayerData()
	if not data or not data.inventory or type(data.inventory.pets) ~= "table" then
		return 0
	end
	local slotsOpen = GC.PEN_SLOTS - #snapshot
	if slotsOpen <= 0 then
		return 0
	end

	local inPen = {}
	for _, pet in ipairs(snapshot) do
		inPen[pet.unique_id] = true
	end

	local added = 0
	local addedSet = {}
	local crystalOnly = GC.CRYSTAL_MODE

	local function canAddCandidate(uniqueId, petData)
		if type(petData) ~= "table" or inPen[uniqueId] or isEquipped(uniqueId) or addedSet[uniqueId] or added >= slotsOpen then
			return false
		end
		if isTemporary(petData.id) then
			return false
		end
		local props = type(petData.properties) == "table" and petData.properties or {}
		local petAge = tonumber(props.age) or 0
		return petAge < GC.MAX_PET_AGE
	end

	local function tryInsert(uniqueId, petData, tag)
		local props = type(petData.properties) == "table" and petData.properties or {}
		local petAge = tonumber(props.age) or 0
		if penAddPet(uniqueId) then
			say("Added " .. tag .. " to pen: " .. prettyKind(petData.id) .. " (Age " .. petAge .. ")", "ok")
			added += 1
			addedSet[uniqueId] = true
			inPen[uniqueId] = true
			task.wait(0.6)
			return true
		end
		return false
	end

	if crystalOnly then
		for uniqueId, petData in pairs(data.inventory.pets) do
			if string.lower(tostring(petData.id or "")) == string.lower(GC.PEN_CRACKED_EGG) and canAddCandidate(uniqueId, petData) then
				tryInsert(uniqueId, petData, "EGG")
			end
		end
	else
		-- 1. NEON mazlíčci (ne-egg, neon == true, age < MAX_PET_AGE)
		local neonCandidates = {}
		for uniqueId, petData in pairs(data.inventory.pets) do
			local props = type(petData.properties) == "table" and petData.properties or {}
			if not isEgg(petData.id) and props.neon == true and canAddCandidate(uniqueId, petData) then
				table.insert(neonCandidates, {
					unique = uniqueId,
					data = petData,
					age = tonumber(props.age) or 0,
				})
			end
		end
		table.sort(neonCandidates, function(a, b)
			if a.age ~= b.age then
				return a.age < b.age
			end
			return tostring(a.unique) < tostring(b.unique)
		end)
		for _, cand in ipairs(neonCandidates) do
			if added >= slotsOpen then
				break
			end
			tryInsert(cand.unique, cand.data, "NEON")
		end

		-- 2. NORMAL mazlíčci (ne-egg, ne-neon, age < MAX_PET_AGE)
		if added < slotsOpen then
			local normalCandidates = {}
			for uniqueId, petData in pairs(data.inventory.pets) do
				local props = type(petData.properties) == "table" and petData.properties or {}
				if not isEgg(petData.id) and props.neon ~= true and canAddCandidate(uniqueId, petData) then
					table.insert(normalCandidates, {
						unique = uniqueId,
						data = petData,
						age = tonumber(props.age) or 0,
					})
				end
			end
			table.sort(normalCandidates, function(a, b)
				if a.age ~= b.age then
					return a.age < b.age
				end
				return tostring(a.unique) < tostring(b.unique)
			end)
			for _, cand in ipairs(normalCandidates) do
				if added >= slotsOpen then
					break
				end
				tryInsert(cand.unique, cand.data, "NORMAL")
			end
		end

		-- 3. EGGS v inventáři (nejdřív z PEN_PRIORITY_EGGS, pak ostatní vajíčka)
		if added < slotsOpen then
			for _, eggName in ipairs(GC.PEN_PRIORITY_EGGS) do
				if added >= slotsOpen then
					break
				end
				for uniqueId, petData in pairs(data.inventory.pets) do
					if string.lower(tostring(petData.id or "")) == string.lower(tostring(eggName)) and canAddCandidate(uniqueId, petData) then
						tryInsert(uniqueId, petData, "EGG")
						if added >= slotsOpen then
							break
						end
					end
				end
			end
		end
		if added < slotsOpen then
			for uniqueId, petData in pairs(data.inventory.pets) do
				if added >= slotsOpen then
					break
				end
				if isEgg(petData.id) and canAddCandidate(uniqueId, petData) then
					tryInsert(uniqueId, petData, "EGG")
				end
			end
		end
	end

	-- 4. NAKUP EGGS do zbývajících volných slotů
	while added < slotsOpen and running and GC.PEN_ENABLED do
		local eggKind = penBuyOneEgg()
		if not eggKind then
			say("No tickets and not enough Bucks (" .. money() .. ") - can't buy more eggs", "warn")
			break
		end

		task.wait(3)
		local newData = getPlayerData()
		if not (newData and newData.inventory and type(newData.inventory.pets) == "table") then
			break
		end

		local foundEgg = false
		for uniqueId, petData in pairs(newData.inventory.pets) do
			if string.lower(tostring(petData.id or "")) == string.lower(tostring(eggKind)) and canAddCandidate(uniqueId, petData) then
				tryInsert(uniqueId, petData, "BOUGHT_EGG")
				foundEgg = true
				break
			end
		end
		if not foundEgg then
			say("Bought egg but couldn't find it in inventory - stopping auto-buy", "warn")
			break
		end
	end

	-- Fallback pro CRYSTAL režim, pokud nejsou Bucks na cracked egg
	if crystalOnly and added < slotsOpen and running and GC.PEN_ENABLED then
		local fbData = getPlayerData()
		local fbPets = fbData and fbData.inventory and fbData.inventory.pets or {}
		for _, eggName in ipairs(GC.CRYSTAL_PEN_FALLBACK) do
			for uniqueId, petData in pairs(fbPets) do
				if string.lower(tostring(petData.id or "")) == string.lower(tostring(eggName)) and canAddCandidate(uniqueId, petData) then
					tryInsert(uniqueId, petData, "FALLBACK")
				end
			end
		end
	end

	say("Pen refill: added " .. added .. " pet(s) this cycle", "info")
	return added
end

local function startPenFiller()
	say("Pet Pen started (NEON -> NORMAL -> EGGS -> BUY EGGS)", "ok")
	while running and GC.PEN_ENABLED do
		local snapshot = penSnapshot()
		setPenGoal(string.format("Pet Pen %d/%d  (tickets %d, bucks %d)",
			#snapshot, GC.PEN_SLOTS, penTickets(), money()))

		-- 0. Commit progression pro aktualizaci věku mazlíčků
		if GC.PEN_COMMIT_FIRST then
			send("IdleProgressionAPI/CommitAllProgression")
			say("Committed progression to refresh age data", "info")
			task.wait(3)
		end

		-- 1. Neon fusion pass (4x age-6 ne-neon stejného druhu)
		local fusions = doNeonFusion()
		if fusions > 0 then
			task.wait(5)
		end

		-- 2. Vyčištění penu od neprioritních věcí
		penPurgeTrash()
		task.wait(2)

		-- 3. Odebrání dospělých (age >= MAX_PET_AGE) mazlíčků z penu
		snapshot = penSnapshot()
		for _, pet in ipairs(snapshot) do
			if pet.age >= GC.MAX_PET_AGE then
				say("Removing aged pet from pen: " .. prettyKind(pet.name) .. " (Age " .. pet.age .. ")", "info")
				penRemovePet(pet.unique_id)
				task.wait(0.7)
			end
		end

		-- 4. Doplnění prázdných slotů podle priority NEON -> NORMAL -> EGGS -> NAKUP EGGS
		task.wait(2)
		snapshot = penSnapshot()
		penAddPriorityPets(snapshot)

		setPenGoal(string.format("Pet Pen %d/%d  (tickets %d, bucks %d)",
			#penSnapshot(), GC.PEN_SLOTS, penTickets(), money()))
		task.wait(GC.PEN_CYCLE_SECONDS)
	end
	say("Pet Pen stopped", "warn")
end

env.AutoAchievements = {
	Stop = function() running = false end,
}

task.spawn(function()
	if not waitUntil(function() return getKey("loaded_in") == true end, 120) then
		log("WARN", "loaded_in timeout")
		return
	end

	if GC.PEN_ENABLED then
		task.spawn(function()
			while running and GC.PEN_ENABLED do
				local ok, err = pcall(startPenFiller)
				if not ok then
					log("ERROR", "Pet Pen loop error: " .. tostring(err))
					task.wait(5)
				end
			end
		end)
	end

	while running do
		if not LocalPlayer.Parent then
			break
		end
		pcall(careStep)
		task.wait(1)
	end
end)
