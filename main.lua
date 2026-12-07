local Runtime = {connections = {}, cleanup = {}, alive = true, assets = setmetatable({}, {__mode = "k"})}
do
	local previous = rawget(_G, "Zoy0mK1borgRuntime")
	if type(previous) == "table" and type(previous.Destroy) == "function" then
		pcall(previous.Destroy)
	end
end
function Runtime.Connect(signal, callback)
	local connection = signal:Connect(function(...)
		if Runtime.alive then return callback(...) end
	end)
	table.insert(Runtime.connections, connection)
	return connection
end
function Runtime.Destroy()
	if not Runtime.alive then return end
	Runtime.alive = false
	for _, connection in ipairs(Runtime.connections) do pcall(function() connection:Disconnect() end) end
	for i = #Runtime.cleanup, 1, -1 do pcall(Runtime.cleanup[i]) end
	table.clear(Runtime.connections)
	table.clear(Runtime.cleanup)
end
function Runtime.Child(parent, name)
	local child = parent:FindFirstChild(name) or parent:WaitForChild(name, 20)
	assert(child, "[hashima|Dc:pipirka0258] Missing game component: " .. name .. ". Wait for MM2 to finish loading.")
	return child
end
function Runtime.Amount(value, fallback)
	local amount = tonumber(value)
	if amount == nil then amount = fallback end
	if type(amount) ~= "number" or amount ~= amount or amount == math.huge or amount == -math.huge then return nil end
	amount = math.floor(amount)
	if amount < 1 then return nil end
	return math.min(amount, 1000000)
end
_G.Zoy0mK1borgRuntime = Runtime


local Players = game:GetService("Players")
-- Сброс зависших фейк-трейдов при перезапуске
getgenv().FakeTradeActive = false
getgenv().FakeTradeChosenName = nil
getgenv().FakeTradeTimestamp = nil
if Config then Config.in_trade = false end
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

print("[Zoy0m/K1borg] BUILD 2026-09-09 | NEON GLOW + Supreme Values | optimized weapon repair v2 | local preview only")

local LastTradePartner = nil
-- Exact weapons given in the most recently completed local fake trade.  This is
-- kept separately from FakeProfileOverrides, because that table can include
-- items from older trades as well.
local LastFakeTradeOffers = {}

-- Forward declarations shared with the wardrobe.  Their implementations are
-- initialized later in the script, before any GUI click can run.
local Values
local PlayerCalcPriceTable
local MM2StaticMeshLoad
local MM2StaticMeshResolve
local normalizeWeaponName
local RebuildValuesIndex
local LookupMarketValueForWeapon
local TriggerWearFakeWeapon
local UseRecentTradePartner
local PickRandomTradePartner
local AddRandomPricedWeapon
local AcceptTheirOfferAction
local ScheduleRandomGodlyPoolRebuild

local function FormatValue(v)
	if v == nil then return "?" end
	if type(v) == "number" then
		local s = tostring(math.floor(v))
		local k
		repeat s, k = string.gsub(s, "^(-?%d+)(%d%d%d)", "%1,%2") until k == 0
		return s
	end
	return tostring(v)
end

-- Restore the caller's identity even when a game module fails to load.
Runtime.modules = {}
do
	local storage = game:GetService("ReplicatedStorage")
	local previousIdentity = nil
	if type(getthreadidentity) == "function" then pcall(function() previousIdentity = getthreadidentity() end) end
	if type(setthreadidentity) == "function" then pcall(setthreadidentity, 2) end
	local ok, err = pcall(function()
		local modules = Runtime.Child(storage, "Modules")
		Runtime.modules.ProfileData = require(Runtime.Child(modules, "ProfileData"))
		Runtime.modules.InventoryModule = require(Runtime.Child(modules, "InventoryModule"))
		Runtime.modules.ItemModule = require(Runtime.Child(modules, "ItemModule"))
		Runtime.modules.Sync = require(Runtime.Child(Runtime.Child(storage, "Database"), "Sync"))
		Runtime.modules.ItemPopupService = require(Runtime.Child(Runtime.Child(storage, "ClientServices"), "ItemPopupService"))
	end)
	if type(setthreadidentity) == "function" then pcall(setthreadidentity, previousIdentity or 8) end
	if not ok then error("[Zoy0m/K1borg] Initialization failed: " .. tostring(err), 0) end
end
local ProfileData = Runtime.modules.ProfileData
local InventoryModule = Runtime.modules.InventoryModule
local ItemModule = Runtime.modules.ItemModule
local Sync = Runtime.modules.Sync
local WeaponData = type(Sync.Weapons) == "table" and next(Sync.Weapons) and Sync.Weapons or Sync.Item or {}
local ItemPopupService = Runtime.modules.ItemPopupService
local TradeRemotes = Runtime.Child(game:GetService("ReplicatedStorage"), "Trade")
local TradeGUI = Runtime.Child(Runtime.Child(Players.LocalPlayer, "PlayerGui"), "TradeGUI")
local TheirOffer = Runtime.Child(Runtime.Child(Runtime.Child(TradeGUI, "Container"), "Trade"), "TheirOffer")
local YourOffer = Runtime.Child(TradeGUI.Container.Trade, "YourOffer")

local SearchTextSignal
local TradeInventory
local PartnerUserBox

local functions = {}

local Config = {
	["item"] = "",
	["in_trade"] = false,
	["player2"] = nil
}

local WeaponCatalog = {}
local WeaponByKey = {}
local WeaponByName = {}
local RareWeaponKeys = {}
local RareRarities = { Godly = true, Ancient = true, Unique = true, Chroma = true, Legendary = true, Classic = true }
do
	local source = WeaponData
	for key, data in pairs(source) do
		if type(data) == "table"
		   and (data.ItemType == "Knife" or data.ItemType == "Gun") then
			local rarity = data.Rarity or "Common"
			local isChroma = data.Chroma == true

			local effectiveRarity = isChroma and "Chroma" or rarity
			local entry = {
				key = key,
				name = data.ItemName or key,
				rarity = effectiveRarity,
				type = data.ItemType,
				chroma = isChroma,
			}
			table.insert(WeaponCatalog, entry)
			WeaponByKey[key] = entry
			WeaponByName[string.lower(entry.name)] = entry
			if RareRarities[effectiveRarity] then
				table.insert(RareWeaponKeys, key)
			end
		end
	end
	local rarityOrder = {
		Chroma = 1, Godly = 2, Ancient = 3, Unique = 4, Legendary = 5, Classic = 6,
		Vintage = 7, Rare = 8, Uncommon = 9, Common = 10,
	}
	table.sort(WeaponCatalog, function(a, b)
		local ra = rarityOrder[a.rarity] or 99
		local rb = rarityOrder[b.rarity] or 99
		if ra ~= rb then return ra < rb end
		if a.type ~= b.type then return a.type < b.type end
		return a.name < b.name
	end)
end

local function CheckForItem(ItemName, Type)
	local category = ProfileData[Type]
	if type(category) ~= "table" or type(category.Owned) ~= "table" then return false, 0 end
	local Owned = category.Owned
	for Index, Value in pairs(Owned) do
		if Index == ItemName then
			return true, Runtime.Amount(Value, 0) or 0
		end
		if Value == ItemName then
			return true, 1
		end
	end
	return false
end

local function CheckForItem2(ItemName, Type)
	return true, math.huge
end

local v18 = {}
local function v22(v19)
	for _, v21 in pairs(v19:GetChildren()) do
		if v21:IsA("Frame") then
			v21.Visible = false
			if v18[v21] then
				v18[v21]:Disconnect()
				v18[v21] = nil
			end
		end
	end
end

local TradeTable = {
	["LastOffer"] = os.time(),
	["Locked"] = false,
	["Player1"] = {
		["Player"] = game.Players.LocalPlayer,
		["Accepted"] = false,
		["Offer"] = {}
	},
	["Player2"] = {
		["Player"] = "...",
		["Accepted"] = false,
		["Offer"] = {}
	},
}

local function SpawnItem(ItemName, Amount, ItemType)
	Amount = Runtime.Amount(Amount, 1)
	if not Amount then return false end
	ItemType = ItemType or "Weapons"
	if type(ProfileData[ItemType]) ~= "table" or type(ProfileData[ItemType].Owned) ~= "table" then return false end
	pcall(function()
		if ProfileData[ItemType].Owned[ItemName] == nil then
			ProfileData[ItemType].Owned[ItemName] = Amount
		else
			ProfileData[ItemType].Owned[ItemName] = ProfileData[ItemType].Owned[ItemName] + Amount
		end
		game.ReplicatedStorage.Remotes.Inventory.InventoryDataChanged:Fire()
	end)
end

local function GiveItem(ItemName, Amount, ItemType)
	Amount = Runtime.Amount(Amount, 1)
	ItemType = ItemType or "Weapons"
	if not Amount or type(ProfileData[ItemType]) ~= "table" or type(ProfileData[ItemType].Owned) ~= "table" then return false end
	pcall(function()
		if ProfileData[ItemType].Owned[ItemName] == nil then
			ProfileData[ItemType].Owned[ItemName] = Amount
		else
			ProfileData[ItemType].Owned[ItemName] = ProfileData[ItemType].Owned[ItemName] + Amount
		end
		ItemPopupService.ItemReceived:Fire(ItemName, ItemType)
		game.ReplicatedStorage.Remotes.Inventory.InventoryDataChanged:Fire()
	end)
end

local function RemoveItem(ItemName, Amount, ItemType)
	Amount = Runtime.Amount(Amount, 1)
	ItemType = ItemType or "Weapons"
	if not Amount or type(ProfileData[ItemType]) ~= "table" or type(ProfileData[ItemType].Owned) ~= "table" then return false end
	pcall(function()
		local owned = ProfileData[ItemType].Owned[ItemName]
		if not owned then
			print("doesn't have the item")
			return
		end
		if owned - Amount > 0 then
			ProfileData[ItemType].Owned[ItemName] = owned - Amount
		else
			ProfileData[ItemType].Owned[ItemName] = nil
		end
		game.ReplicatedStorage.Remotes.Inventory.InventoryDataChanged:Fire()
	end)
end

local FakeProfileOverrides = {}

local function _CloneTable(value, seen)
	if type(value) ~= "table" then return value end
	seen = seen or {}
	if seen[value] then return seen[value] end
	local copy = {}
	seen[value] = copy
	for k, v in pairs(value) do
		copy[_CloneTable(k, seen)] = _CloneTable(v, seen)
	end
	return copy
end

local function _GetFakeBucket(playerName, itemType)
	playerName = tostring(playerName or "")
	itemType = itemType or "Weapons"
	FakeProfileOverrides[playerName] = FakeProfileOverrides[playerName] or {}
	FakeProfileOverrides[playerName][itemType] = FakeProfileOverrides[playerName][itemType] or {}
	return FakeProfileOverrides[playerName][itemType]
end

local function AddFakeProfileItem(playerName, itemName, amount, itemType)
	if not playerName or playerName == "" or not itemName or itemName == "" then return end
	amount = Runtime.Amount(amount, 1)
	if not amount then return end
	local bucket = _GetFakeBucket(playerName, itemType)
	bucket[itemName] = (tonumber(bucket[itemName]) or 0) + amount
	print(("[mm2run/fake-profile] %s -> %s x%d (%s)"):format(
		tostring(playerName), tostring(itemName), amount, tostring(itemType or "Weapons")))
end

local function GetFakeProfileItems(playerName, itemType)
	local bucket = FakeProfileOverrides[tostring(playerName or "")]
	and FakeProfileOverrides[tostring(playerName or "")][itemType or "Weapons"]
	return bucket or {}
end

local function MergeFakeItemsIntoProfile(raw, playerName)
	if type(raw) ~= "table" or not playerName then return raw end
	local profile = _CloneTable(raw)

	for itemType, fakeItems in pairs(FakeProfileOverrides[tostring(playerName)] or {}) do
		if type(fakeItems) == "table" then
			profile[itemType] = type(profile[itemType]) == "table" and profile[itemType] or {}
			local owned = profile[itemType].Owned

			if type(owned) ~= "table" then
				owned = {}
				profile[itemType].Owned = owned
			end

			for itemName, amount in pairs(fakeItems) do
				local current = tonumber(owned[itemName])
				if current ~= nil then
					owned[itemName] = current + amount
				else
					local found = false
					for _, entry in pairs(owned) do
						if type(entry) == "table" then
							local entryName = entry.Name or entry.ItemName or entry.Key or entry.Id
							if entryName == itemName then
								entry.Amount = (tonumber(entry.Amount) or 0) + amount
								found = true
								break
							end
						elseif entry == itemName then
							found = true
							break
						end
					end
					if not found then
						owned[itemName] = amount
					end
				end
			end
		end
	end

	return profile
end

-- Reuse our own hook; never replace unrelated hooks during cleanup.
pcall(function()
	if type(hookmetamethod) ~= "function" or type(getnamecallmethod) ~= "function" or type(newcclosure) ~= "function" then return end
	local dispatcher = rawget(_G, "Zoy0mK1borgInventoryHook")
	if type(dispatcher) ~= "table" or not dispatcher.installed then
		dispatcher = {}
		local remote = game.ReplicatedStorage.Remotes.Extras.GetFullInventory
		local oldNamecall
		oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			if self ~= remote or getnamecallmethod() ~= "InvokeServer" then return oldNamecall(self, ...) end
			local target = ...
			local raw = oldNamecall(self, ...)
			local targetName = typeof(target) == "Instance" and target:IsA("Player") and target.Name
				or (type(target) == "string" and target)
			local merge = dispatcher.merge
			if merge and targetName and type(raw) == "table" then return merge(raw, targetName) end
			return raw
		end))
		dispatcher.installed = true
		_G.Zoy0mK1borgInventoryHook = dispatcher
	end
	-- The Players calculator requests unmodified server data. Other local previews
	-- can still use the fake-profile overlay without contaminating the estimate.
	Runtime.serverReads = Runtime.serverReads or setmetatable({}, {__mode = "k"})
	local merge = function(raw, targetName)
		if Runtime.serverReads[coroutine.running()] then return raw end
		return MergeFakeItemsIntoProfile(raw, targetName)
	end
	dispatcher.merge = merge
	table.insert(Runtime.cleanup, function()
		if dispatcher.merge == merge then dispatcher.merge = nil end
	end)
end)

local function AcceptTrade()
	if not TradeTable or TradeTable.Locked then return end

	if TradeTable["Player1"]["Accepted"] == true and TradeTable["Player2"]["Accepted"] == true then
		TradeTable["Locked"] = true
		local completingTrade = TradeTable
		task.wait(0.2)
		if not Runtime.alive or TradeTable ~= completingTrade or not completingTrade.Locked then return end

		local fakePartner = nil
		if TradeTable.Player2 and TradeTable.Player2.Player then
			fakePartner = TradeTable.Player2.Player
		end

		-- Save what YOU offered as a local-only addition to the partner's profile.
		-- Keep an exact snapshot too: the "Wear fake godly" button uses this
		-- rather than guessing from every fake item accumulated in the profile.
		if fakePartner and fakePartner ~= "" and fakePartner ~= "..." then
			LastFakeTradeOffers[fakePartner] = {}
			for _, item in pairs(TradeTable["Player1"]["Offer"] or {}) do
				local itemName = item[1] or item.ItemID
				local amount = item[2] or item.Amount
				local itemType = item[3] or item.ItemType
				table.insert(LastFakeTradeOffers[fakePartner], {
					itemName = itemName,
					amount = amount,
					itemType = itemType,
				})
				AddFakeProfileItem(fakePartner, itemName, amount, itemType)
			end
		end

		if TradeTable["Player1"]["Offer"] and next(TradeTable["Player1"]["Offer"]) ~= nil then
			for _, item in pairs(TradeTable["Player1"]["Offer"]) do
				local itemName = item[1]
				local amount = item[2]
				local itemType = item[3]
				pcall(function()
					RemoveItem(itemName, amount, itemType)
				end)
			end
		end

		if TradeTable["Player2"]["Offer"] and next(TradeTable["Player2"]["Offer"]) ~= nil then
			for _, item in pairs(TradeTable["Player2"]["Offer"]) do
				local itemName = item[1]
				local amount = item[2]
				local itemType = item[3]
				pcall(function()
					GiveItem(itemName, amount, itemType)
				end)
				pcall(function()
					_G.NewItem(itemName, "You Got...", nil, itemType, amount)
				end)
			end
		end

		pcall(function()
			TradeGUI.Enabled = false
		end)

		local partner = "..."
		if TradeTable.Player2 and TradeTable.Player2.Player then
			partner = TradeTable.Player2.Player
		end

		if partner and partner ~= "" and partner ~= "..." then
			LastTradePartner = partner
			pcall(function()
				if PartnerUserBox then
					PartnerUserBox.Text = partner
				end
			end)
		end

		TradeTable = {
			["LastOffer"] = os.time(),
			["Locked"] = false,
			["Player1"] = {
				["Player"] = game.Players.LocalPlayer,
				["Accepted"] = false,
				["Offer"] = {}
			},
			["Player2"] = {
				["Player"] = partner,
				["Accepted"] = false,
				["Offer"] = {}
			},
		}
		Config.in_trade = false
		getgenv().FakeTradeTimestamp = nil
	end
end

local v84 = false

local function OfferItemLocalPlayer(ItemName,ItemType)
	if not TradeTable then return end
	if TradeTable["Locked"] == true then
		return
	end
	local AlreadyOffered = 0
	for _,Item in pairs(TradeTable["Player1"]["Offer"]) do
		if Item[1] == ItemName and Item[3] == ItemType then
			AlreadyOffered = Item[2]
		end
	end

	local HasItem,Amount = CheckForItem(ItemName,ItemType)
	if HasItem and Amount-AlreadyOffered > 0 then
		if AlreadyOffered == 0 then
			if #TradeTable["Player1"]["Offer"] < 4 then
				table.insert(TradeTable["Player1"]["Offer"], {ItemName,1,ItemType})
			end
		else
			for Index,Item in pairs(TradeTable["Player1"]["Offer"]) do
				if Item[1] == ItemName and Item[3] == ItemType then
					TradeTable["Player1"]["Offer"][Index][2] = TradeTable["Player1"]["Offer"][Index][2] + 1
					break
				end
			end
		end
	end

	TradeTable["LastOffer"] = os.time()
	TradeTable["Player1"]["Accepted"] = false
	TradeTable["Player2"]["Accepted"] = false

	pcall(function()
		functions.UpdateTrade()
	end)
end

local function RemoveItemLocalPlayer(ItemName, ItemType)
	if not TradeTable then return end
	if TradeTable["Locked"] == true then
		return
	end

	if TradeTable["Player1"]["Accepted"] then
		return
	end
	TradeTable["LastOffer"] = os.time()
	TradeTable["Player1"]["Accepted"] = false
	TradeTable["Player2"]["Accepted"] = false
	for Index,Item in pairs(TradeTable["Player1"]["Offer"]) do
		if Item[1] == ItemName and Item[3] == ItemType then
			TradeTable["Player1"]["Offer"][Index][2] = TradeTable["Player1"]["Offer"][Index][2] - 1
			if TradeTable["Player1"]["Offer"][Index][2] <= 0 then
				table.remove(TradeTable["Player1"]["Offer"],Index)
			end
			break
		end
	end
	pcall(function()
		functions.UpdateTrade()
	end)
end

local function FindItemInDatabase(itemName, itemType)
	local database = itemType == "Weapons" and WeaponData or Sync[itemType]
	if type(database) ~= "table" then return nil end
	return database[itemName] and itemName or nil, database[itemName]
end

local function OfferItemAnotherPlayer(ItemName, ItemType)

	if not ItemName or ItemName == "" then
		return false
	end

	if not TradeTable then
		return false
	end

	if TradeTable["Locked"] == true then
		return false
	end

	if #TradeTable["Player2"]["Offer"] >= 4 then

		local foundExisting = false
		for _, Item in pairs(TradeTable["Player2"]["Offer"]) do
			if Item[1] == ItemName and Item[3] == ItemType then
				foundExisting = true
				break
			end
		end
		if not foundExisting then
			return false
		end
	end

	local AlreadyOffered = 0
	for _, Item in pairs(TradeTable["Player2"]["Offer"]) do
		if Item[1] == ItemName and Item[3] == ItemType then
			AlreadyOffered = Item[2]
		end
	end

	if AlreadyOffered == 0 then

		table.insert(TradeTable["Player2"]["Offer"], {ItemName, 1, ItemType})
	else

		for Index, Item in pairs(TradeTable["Player2"]["Offer"]) do
			if Item[1] == ItemName and Item[3] == ItemType then
				TradeTable["Player2"]["Offer"][Index][2] = TradeTable["Player2"]["Offer"][Index][2] + 1
				break
			end
		end
	end

	TradeTable["LastOffer"] = os.time()
	TradeTable["Player1"]["Accepted"] = false
	TradeTable["Player2"]["Accepted"] = false

	pcall(function()
		functions.UpdateTrade()
	end)

	return true
end

local function RemoveItemAnotherPlayer()
	if not TradeTable then return end
	if not TradeTable["Player2"] then return end
	if not TradeTable["Player2"]["Offer"] then return end

	if #TradeTable["Player2"]["Offer"] > 0 then
		if TradeTable["Player2"]["Accepted"] then
			return
		end

		local LastIndex = #TradeTable["Player2"]["Offer"]

		TradeTable["Player2"]["Offer"][LastIndex][2] = TradeTable["Player2"]["Offer"][LastIndex][2] - 1
		if TradeTable["Player2"]["Offer"][LastIndex][2] <= 0 then
			table.remove(TradeTable["Player2"]["Offer"], LastIndex)
		end

		TradeTable["LastOffer"] = os.time()
		TradeTable["Player1"]["Accepted"] = false
		TradeTable["Player2"]["Accepted"] = false

		pcall(function()
			functions.UpdateTrade()
		end)
	end
end

local function v34(v23, v24)
	for v25, v26 in v24 do
		local ItemID = v26[1] or v26.ItemID
		local Amount = v26[2] or v26.Amount
		local ItemType = v26[3] or v26.ItemType

		local v33 = v23.Container["NewItem" .. v25]
		if not v33 then continue end

		local success = pcall(function()
			local database = ItemType == "Weapons" and WeaponData or Sync[ItemType]
			if database and database[ItemID] then
				local v30 = {}
				for v31, v32 in pairs(database[ItemID]) do
					v30[v31] = v32
				end
				v30.DataType = ItemType
				v30.Amount = Amount
				ItemModule.DisplayItem(v33, v30)
			end
		end)

		pcall(function()
			if v18[v33] then
				v18[v33]:Disconnect()
			end
			if v33.Container and v33.Container:FindFirstChild("ActionButton") then
				v18[v33] = v33.Container.ActionButton.MouseButton1Click:Connect(function()
					RemoveItemLocalPlayer(ItemID, ItemType)
				end)
			end
		end)

		v33.Visible = true
	end
end

local v85 = 6
local function ResetCooldown(arg1)
	if arg1 then
		TradeGUI.Container.Trade.Actions.Accept.Cooldown.Visible = false
		v85 = 0
		v84 = false
		return
	else
		TradeGUI.Container.Trade.Actions.Accept.Cooldown.Visible = true
		v85 = 6
		TradeGUI.Container.Trade.Actions.Accept.Cooldown.Title.Text = " Please wait (" .. v85 .. ") before accepting."
		if not v84 then
			TradeGUI.Container.Trade.Actions.Accept.Cooldown.Visible = true
			v84 = true
			repeat
				wait(1)
				v85 = v85 - 1
				TradeGUI.Container.Trade.Actions.Accept.Cooldown.Title.Text = " Please wait (" .. v85 .. ") before accepting."
			until v85 <= 0
			v84 = false
			TradeGUI.Container.Trade.Actions.Accept.Cooldown.Visible = false
			return
		else
			v85 = 6
			return
		end
	end
end

local function UpdateTradeInventory()
	pcall(function()
		if not TradeInventory or not TradeInventory.Data then return end
		local l_Offer_2 = TradeTable["Player1"].Offer
		for v63, v64 in pairs(TradeInventory.Data) do
			for _, v66 in pairs(v64) do
				for v67, v68 in pairs(v66) do
					local l_Frame_0 = v68.Frame
					local l_Amount_0 = v68.Amount
					for _, v72 in pairs(l_Offer_2) do
						local v73 = v72[1] or v72.ItemID
						local v74 = v72[2] or v72.Amount
						local v75 = v72[3] or v72.ItemType
						if v73 == v67 and v75 == v63 then
							l_Amount_0 = l_Amount_0 - v74
						end
					end
					if l_Amount_0 == 1 then
						l_Frame_0.Container.Amount.Text = ""
						l_Frame_0.Visible = true
					elseif l_Amount_0 > 1 then
						l_Frame_0.Container.Amount.Text = "x" .. l_Amount_0
						l_Frame_0.Visible = true
					elseif l_Amount_0 < 1 then
						l_Frame_0.Visible = false
					end
				end
			end
		end
	end)
end

local v35 = "Accept"
functions.UpdateTrade = function()
	pcall(function()
		local Offer1 = TradeTable.Player1.Offer
		local Offer2 = TradeTable.Player2.Offer

		v22(YourOffer.Container)
		v22(TheirOffer.Container)

		v34(YourOffer, Offer1)
		v34(TheirOffer, Offer2)

		v35 = "Accept"

		TradeGUI.Container.Trade.Actions.Accept.Confirm.Visible = false
		TradeGUI.Container.Trade.Actions.Accept.Cancel.Visible = false
		YourOffer.Accepted.Visible = false
		TheirOffer.Accepted.Visible = false

		local l_AddItem_0 = TradeGUI.Container.Trade.Actions.Accept.AddItem
		local v44 = false
		if #Offer1 < 1 then
			v44 = #Offer2 < 1
		end
		l_AddItem_0.Visible = v44
		UpdateTradeInventory()
		l_AddItem_0 = ResetCooldown
		v44 = false
		if #Offer1 < 1 then
			v44 = #Offer2 < 1
		end
		l_AddItem_0(v44)
	end)
end

function DeclineTrade()
	getgenv().FakeTradeActive = false
	getgenv().FakeTradeChosenName = nil
	getgenv().FakeTradeTimestamp = nil
	pcall(function()
		TradeGUI.Enabled = false
	end)

	local partner = "..."
	if TradeTable and TradeTable.Player2 and TradeTable.Player2.Player then
		partner = TradeTable.Player2.Player
	end

	TradeTable = {
		["LastOffer"] = os.time(),
		["Locked"] = false,
		["Player1"] = {
			["Player"] = game.Players.LocalPlayer,
			["Accepted"] = false,
			["Offer"] = {}
		},
		["Player2"] = {
			["Player"] = partner,
			["Accepted"] = false,
			["Offer"] = {}
		},
	}
	Config.in_trade = false

	pcall(function()
		UnConnections()
	end)
end

local v87 = time()

local Connections = {}

function SetupConnections(v76)
	pcall(function()
		if v76 and v76.Data then
			for v77, v78 in pairs(v76.Data) do
				for _, v80 in pairs(v78) do
					for v81, v82 in pairs(v80) do
						local l_Frame_1 = v82.Frame
						if l_Frame_1 then
							table.insert(Connections, l_Frame_1.Container.ActionButton.MouseButton1Click:Connect(function()
								OfferItemLocalPlayer(v81, v77)
							end))
						end
					end
				end
			end
		end
	end)

	pcall(function()
		Connections.Connection1 = TradeGUI.Container.Trade.Actions.Accept.ActionButton.MouseButton1Click:connect(function()
			if v85 <= 0 and v35 == "Accept" then
				v35 = "Confirm"
				v87 = time()
				TradeGUI.Container.Trade.Actions.Accept.Confirm.Visible = true
			end
		end)
	end)

	pcall(function()
		Connections.Connection2 = TradeGUI.Container.Trade.Actions.Accept.Confirm.ActionButton.MouseButton1Click:connect(function()
			if v85 <= 0 and time() - v87 >= 0.4 and v35 == "Confirm" then
				v35 = "Waiting"
				YourOffer.Accepted.Visible = true
				TradeGUI.Container.Trade.Actions.Accept.Cancel.Visible = true
				TradeTable["Player1"]["Accepted"] = true
				AcceptTrade()
			end
		end)
	end)

	pcall(function()
		Connections.Connection3 = TradeGUI.Container.Trade.Actions.Accept.Cancel.ActionButton.MouseButton1Click:connect(function()
			TradeTable["LastOffer"] = os.time()
			TradeTable["Player1"]["Accepted"] = false
			TradeTable["Player2"]["Accepted"] = false
			pcall(function() functions.UpdateTrade() end)
		end)
	end)

	pcall(function()
		Connections.Connection4 = TradeGUI.Container.Trade.Actions.Decline.ActionButton.MouseButton1Click:connect(function()
			DeclineTrade()
		end)
	end)
end

function UnConnections()
	for key, connection in pairs(Connections) do
		pcall(function() connection:Disconnect() end)
		Connections[key] = nil
	end
end

function StartTrade()
	if Config.in_trade == true then
		return
	end
	Config.in_trade = true

	pcall(function()
		for _, v49 in pairs({"Weapons", "Pets"}) do
			for v50, _ in pairs(InventoryModule.CreateBlankTradeInventoryTable()[v49]) do
				TradeGUI.Container.Items.Main:FindFirstChild(v49).Items.Container:FindFirstChild(v50).Container:ClearAllChildren()
			end
		end
	end)

	pcall(function()
		TradeInventory = InventoryModule.GenerateInventory(TradeGUI.Container.Items, ProfileData, "Trading")
	end)

	pcall(function()
		UnConnections()
	end)

	pcall(function()
		if TradeInventory then
			SetupConnections(TradeInventory)
		end
	end)

	pcall(function()
		functions.UpdateTrade(TradeTable)
	end)

	pcall(function()
		TheirOffer.Username.Text = "(" .. tostring(TradeTable.Player2.Player) .. ")"
	end)

	TradeGUI.Enabled = true

	pcall(function()
		if SearchTextSignal then
			SearchTextSignal:disconnect()
		end
		local SearchText = TradeGUI.Container.Items.Tabs.Search.Container.SearchText
		SearchTextSignal = SearchText:GetPropertyChangedSignal("Text"):connect(function()
			local Text = SearchText.Text
			Text = string.lower(tostring(Text or ""))
			for _, v55 in pairs(TradeInventory.Data) do
				for _, v57 in pairs(v55.Current) do
					v57.Frame.Visible = string.find(string.lower(tostring(v57.Name or "")), Text, 1, true) ~= nil
					if v57.Frame.Parent.Parent:IsA("ScrollingFrame") then
						v57.Frame.Parent.Parent.CanvasPosition = Vector2.new(0, 0)
					else
						v57.Frame.Parent.Parent.Parent.Parent.CanvasPosition = Vector2.new(0, 0)
					end
				end
			end
		end)
	end)
end

local function partnerNameFromArgs(...)
	for _, a in ipairs({ ... }) do
		if typeof(a) == "Instance" and a:IsA("Player") then
			return a.Name
		end
		if type(a) == "number" then
			local p = game.Players:GetPlayerByUserId(a)
			if p then return p.Name end
		end
		if type(a) == "string" and a ~= "" and a ~= game.Players.LocalPlayer.Name then
			return a
		end
	end
end

Runtime.Connect(TradeRemotes.StartTrade.OnClientEvent, function(arg1, arg2)

	local name = partnerNameFromArgs(arg1, arg2)
	if name then
		LastTradePartner = name
		pcall(function()
			if PartnerUserBox then PartnerUserBox.Text = name end
			if TradeTable and TradeTable.Player2 then
				TradeTable.Player2.Player = name
			end
		end)
		print("[mm2run] LastTradePartner recorded from StartTrade: " .. name)
	end

	-- Вызываем DeclineTrade ТОЛЬКО если это наш локальный фейк-трейд
	if getgenv().FakeTradeActive then
		DeclineTrade()
	end
end)

pcall(function()
	for _, remote in ipairs(TradeRemotes:GetDescendants()) do
		if remote ~= TradeRemotes.StartTrade and remote:IsA("RemoteEvent") then
			Runtime.Connect(remote.OnClientEvent, function(...)
				local name = partnerNameFromArgs(...)
				if name then
					LastTradePartner = name
					pcall(function()
						if PartnerUserBox then PartnerUserBox.Text = name end
						if TradeTable and TradeTable.Player2 then
							TradeTable.Player2.Player = name
						end
					end)
					print("[mm2run] LastTradePartner updated from " .. remote.Name .. ": " .. name)
				end
			end)
		end
	end
end)

-- BEGIN MANAGED MENU CLEANUP
-- Only remove a menu registered by this version, never unrelated CoreGui UI.
do
	local previous = rawget(_G, "MM2MenuInputController")
	if type(previous) == "table" then
		local oldGui = previous.Gui
		if type(previous.Destroy) == "function" then pcall(previous.Destroy) end
		pcall(function()
			if oldGui and oldGui:IsA("ScreenGui") and oldGui:GetAttribute("MM2ManagedMenu") == true then
				oldGui:Destroy()
			end
		end)
	end
end
-- END MANAGED MENU CLEANUP

local controlGui = Instance.new("ScreenGui")
controlGui.Name = "__MM2ControlMenu"
controlGui:SetAttribute("MM2ManagedMenu", true)
controlGui.ResetOnSpawn = true
controlGui.DisplayOrder = 999999999
controlGui.Enabled = true
do
	local ok = pcall(function() controlGui.Parent = game:GetService("CoreGui") end)
	if not ok then controlGui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui") end
end
table.insert(Runtime.cleanup, function() if controlGui.Parent then controlGui:Destroy() end end)

local mainFrame = Instance.new("Frame")
mainFrame.Size = UDim2.new(0, 200, 0, 510)
mainFrame.Position = UDim2.new(0, 2, 0.43, -210)
mainFrame.BackgroundColor3 = Color3.fromRGB(30, 30, 40)
mainFrame.BorderSizePixel = 0
mainFrame.ZIndex = 1
mainFrame.ClipsDescendants = false
mainFrame.Parent = controlGui

local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 8)
mainCorner.Parent = mainFrame

local mainStroke = Instance.new("UIStroke")
mainStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
mainStroke.Color = Color3.fromRGB(100, 100, 255)
mainStroke.Thickness = 2.5
mainStroke.Parent = mainFrame

-- Layered UI-only glow; no global BloomEffect, external texture, or per-frame loop.
Runtime.neon = {tabs = {}}
function Runtime.AddNeonLayer(target, parent, thickness, transparency, radius)
	local frame = Instance.new("Frame")
	frame.Name = "NeonGlow"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Active = false
	frame.ZIndex = target.ZIndex
	frame.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = frame
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = Color3.fromRGB(0, 155, 255)
	stroke.Thickness = thickness
	stroke.Transparency = transparency
	stroke.Parent = frame
	return frame
end

local titleLabel = Instance.new("TextLabel")
titleLabel.Size = UDim2.new(1, 0, 0, 25)
titleLabel.Position = UDim2.new(0, 0, 0, 2)
titleLabel.BackgroundTransparency = 1
titleLabel.Text = "made by worry"
titleLabel.Font = Enum.Font.FredokaOne
titleLabel.TextSize = 16
titleLabel.TextColor3 = Color3.fromRGB(240, 240, 255)
titleLabel.Parent = mainFrame

local titleStroke = Instance.new("UIStroke")
titleStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
titleStroke.Color = Color3.new(0, 0, 0)
titleStroke.Transparency = 0
titleStroke.Thickness = 1.0
titleStroke.Parent = titleLabel

local Drag = {
	mode = nil,
	corner = nil,
	startInput = nil,
	input = nil,
	startPos = nil,
	startSize = nil,
	min = Vector2.new(200, 220),
}

local Corners = {
	{ key = "tl", text = "\u{25E4}", pos = UDim2.new(0, 0, 0, 0), anchor = Vector2.new(0, 0), rx = -1, ry = -1, mx = 1, my = 1 },
	{ key = "tr", text = "\u{25E5}", pos = UDim2.new(1, 0, 0, 0), anchor = Vector2.new(1, 0), rx =  1, ry = -1, mx = 0, my = 1 },
	{ key = "bl", text = "\u{25E3}", pos = UDim2.new(0, 0, 1, 0), anchor = Vector2.new(0, 1), rx = -1, ry =  1, mx = 1, my = 0 },
	{ key = "br", text = "\u{25E2}", pos = UDim2.new(1, 0, 1, 0), anchor = Vector2.new(1, 1), rx =  1, ry =  1, mx = 0, my = 0 },
}

titleLabel.Active = true
titleLabel.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1
	   or input.UserInputType == Enum.UserInputType.Touch then
		Drag.mode = "move"
		Drag.corner = nil
		Drag.input = input
		Drag.startInput = input.Position
		Drag.startPos = mainFrame.Position
		Drag.startSize = mainFrame.AbsoluteSize
	end
end)

for _, c in ipairs(Corners) do
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(0, 16, 0, 16)
	btn.Position = c.pos
	btn.AnchorPoint = c.anchor
	btn.BackgroundTransparency = 1
	btn.Text = c.text
	btn.Font = Enum.Font.SourceSansBold
	btn.TextSize = 16
	btn.TextColor3 = Color3.fromRGB(180, 180, 230)
	btn.AutoButtonColor = false
	btn.ZIndex = 10
	btn.Parent = mainFrame

	btn.MouseEnter:Connect(function() btn.TextColor3 = Color3.fromRGB(255, 255, 255) end)
	btn.MouseLeave:Connect(function() btn.TextColor3 = Color3.fromRGB(180, 180, 230) end)

	btn.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
		   or input.UserInputType == Enum.UserInputType.Touch then
			Drag.mode = "resize"
			Drag.corner = c
			Drag.input = input
		Drag.startInput = input.Position
			Drag.startPos = mainFrame.Position
			Drag.startSize = mainFrame.AbsoluteSize
		end
	end)
end

Runtime.Connect(UserInputService.InputChanged, function(input)
	if not Drag.mode or not controlGui.Enabled then return end
	if input.UserInputType == Enum.UserInputType.Touch and input ~= Drag.input then return end
	if input.UserInputType ~= Enum.UserInputType.MouseMovement
	   and input.UserInputType ~= Enum.UserInputType.Touch then return end

	local delta = input.Position - Drag.startInput

	if Drag.mode == "move" then
		mainFrame.Position = UDim2.new(
			Drag.startPos.X.Scale, Drag.startPos.X.Offset + delta.X,
			Drag.startPos.Y.Scale, Drag.startPos.Y.Offset + delta.Y)
	elseif Drag.mode == "resize" then
		local c = Drag.corner
		local newW = math.max(Drag.min.X, Drag.startSize.X + delta.X * c.rx)
		local newH = math.max(Drag.min.Y, Drag.startSize.Y + delta.Y * c.ry)
		local appliedDW = newW - Drag.startSize.X
		local appliedDH = newH - Drag.startSize.Y
		mainFrame.Size = UDim2.new(0, newW, 0, newH)
		mainFrame.Position = UDim2.new(
			Drag.startPos.X.Scale, Drag.startPos.X.Offset - appliedDW * c.mx,
			Drag.startPos.Y.Scale, Drag.startPos.Y.Offset - appliedDH * c.my)
	end
end)

Runtime.Connect(UserInputService.InputEnded, function(input)
	if input.UserInputType == Enum.UserInputType.Touch and input ~= Drag.input then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1
	   or input.UserInputType == Enum.UserInputType.Touch then
		Drag.mode = nil
		Drag.corner = nil
	end
end)

local tabContainer = Instance.new("Frame")
tabContainer.Size = UDim2.new(0.94, 0, 0, 30)
tabContainer.Position = UDim2.new(0.03, 0, 0, 30)
tabContainer.BackgroundTransparency = 1
tabContainer.Parent = mainFrame

local tabs = {"Control", "Players", "Items", "Spawner", "Values"}
local currentTab = "Control"
local tabFrames = {}
local tabButtons = {}
local activeTabPulseTween = nil

function setActiveTab(tabName)
	if currentTab == tabName then return end
	if activeTabPulseTween then activeTabPulseTween:Cancel(); activeTabPulseTween = nil end
	currentTab = tabName
	if tabName == "Players" and Runtime.OnPlayersTab then task.defer(Runtime.OnPlayersTab) end
	for name, data in pairs(tabButtons) do
		local isActive = name == tabName
		TweenService:Create(data.button, TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			BackgroundColor3 = isActive and Color3.fromRGB(50, 50, 60) or Color3.fromRGB(40, 40, 50)
		}):Play()
		local targetColor = isActive and Color3.fromRGB(100, 100, 255) or Color3.fromRGB(80, 80, 80)
		local targetThickness = isActive and 1.5 or 1.0
		TweenService:Create(data.stroke, TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Color = targetColor, Thickness = targetThickness
		}):Play()
	end
	for name, frame in pairs(tabFrames) do frame.Visible = name == tabName end
end

for i, tabName in ipairs(tabs) do
	local tabButton = Instance.new("TextButton")
	tabButton.Size = UDim2.new(1/#tabs - 0.02, 0, 1, 0)
	tabButton.Position = UDim2.new((i - 1) * (1/#tabs), (i == 1) and 0 or 0, 0, 0)
	tabButton.BackgroundColor3 = i == 1 and Color3.fromRGB(50, 50, 60) or Color3.fromRGB(40, 40, 50)
	tabButton.BackgroundTransparency = 0.2
	tabButton.Text = tabName
	tabButton.Font = Enum.Font.FredokaOne
	tabButton.TextSize = 10
	tabButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	tabButton.Parent = tabContainer

	local tabCorner = Instance.new("UICorner")
	tabCorner.CornerRadius = UDim.new(0, 5)
	tabCorner.Parent = tabButton

	local tabStroke = Instance.new("UIStroke")
	tabStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	tabStroke.Color = i == 1 and Color3.fromRGB(100, 100, 255) or Color3.fromRGB(80, 80, 80)
	tabStroke.Thickness = i == 1 and 1.5 or 1.0
	tabStroke.Transparency = 0.3
	tabStroke.Parent = tabButton

	tabButtons[tabName] = {button = tabButton, stroke = tabStroke}

	local tabFrame = Instance.new(tabName == "Control" and "ScrollingFrame" or "Frame")
	if tabFrame:IsA("ScrollingFrame") then
		tabFrame.CanvasSize = UDim2.new()
		tabFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
		tabFrame.ScrollBarThickness = 3
		tabFrame.ScrollBarImageColor3 = Color3.fromRGB(100, 100, 255)
		tabFrame.ScrollingDirection = Enum.ScrollingDirection.Y
		tabFrame.BorderSizePixel = 0
	end
	tabFrame.Size = UDim2.new(0.9, 0, 1, -75)
	tabFrame.Position = UDim2.new(0.05, 0, 0, 65)
	tabFrame.BackgroundTransparency = 1
	tabFrame.Visible = i == 1
	tabFrame.Parent = mainFrame

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 3)
	layout.Parent = tabFrame
	local tabPad = Instance.new("UIPadding")
tabPad.PaddingLeft = UDim.new(0, 4)
tabPad.PaddingRight = UDim.new(0, 4)
tabPad.Parent = tabFrame

	tabFrames[tabName] = tabFrame

	tabButton.MouseButton1Click:Connect(function()
		setActiveTab(tabName)
	end)
end

local controlFrame = tabFrames["Control"]
local playersFrame = tabFrames["Players"]
local itemsFrame = tabFrames["Items"]
local spawnerFrame = tabFrames["Spawner"]
local valuesFrame = tabFrames["Values"]

local weaponButtons = {}

local function CreateSpace(Frame)
	local Space = Instance.new("Frame")
	Space.Size = UDim2.new(1, 0, 0, 8)
	Space.BackgroundTransparency = 1
	Space.Parent = Frame
end

local function CreateButton(Frame, Text, Function)
	local Button = Instance.new("TextButton")
	Button.Size = UDim2.new(1, 0, 0, 30)
Button.BackgroundColor3 = Color3.fromRGB(100, 50, 150)
Button.BackgroundTransparency = 0.2
Button.Text = Text
Button.Font = Enum.Font.FredokaOne
Button.TextSize = 14
	Button.TextTruncate = Enum.TextTruncate.AtEnd
	Button.TextColor3 = Color3.fromRGB(255, 255, 255)
	Button.Parent = Frame

	local Corner = Instance.new("UICorner")
	Corner.CornerRadius = UDim.new(0, 5)
	Corner.Parent = Button

	local Stroke = Instance.new("UIStroke")
	Stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
Stroke.Color = Color3.fromRGB(200, 100, 255)
Stroke.Thickness = 1.5
Stroke.Transparency = 0.3
	Stroke.Parent = Button

	Button.MouseButton1Click:Connect(Function)

	return Button
end

local function CreateToggleButton(Frame, Text, Callback)
	local State = false

	local Button = Instance.new("TextButton")
	Button.Size = UDim2.new(1, 0, 0, 30)
Button.BackgroundColor3 = Color3.fromRGB(100, 50, 150)
Button.BackgroundTransparency = 0.2
Button.Text = Text .. ": OFF"
Button.Font = Enum.Font.FredokaOne
Button.TextSize = 14
	Button.TextColor3 = Color3.fromRGB(255, 255, 255)
	Button.Parent = Frame

	local Corner = Instance.new("UICorner")
	Corner.CornerRadius = UDim.new(0, 5)
	Corner.Parent = Button

	local Stroke = Instance.new("UIStroke")
	Stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
Stroke.Color = Color3.fromRGB(200, 100, 255)
Stroke.Thickness = 1.5
Stroke.Transparency = 0.3
	Stroke.Parent = Button

local OnColor = Color3.fromRGB(140, 70, 200)
local OffColor = Color3.fromRGB(100, 50, 150)

	local function UpdateVisual()
		TweenService:Create(Button, TweenInfo.new(0.15), {
			BackgroundColor3 = State and OnColor or OffColor
		}):Play()
		Button.Text = Text .. (State and ": ON" or ": OFF")
	end

	Button.MouseButton1Click:Connect(function()
		State = not State
		UpdateVisual()
		Callback(State)
	end)

	return Button, function() return State end
end

local pulsationTweens = {}

function createSettingRow(labelText, defaultValue, parent)
	local row = Instance.new("Frame")
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 35)
	row.Parent = parent

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 1)
	layout.Parent = row

	local heading = Instance.new("TextLabel")
	heading.Size = UDim2.new(1, 0, 0, 15)
	heading.BackgroundTransparency = 1
	heading.Text = labelText
	heading.Font = Enum.Font.SourceSansSemibold
	heading.TextSize = 12
	heading.TextColor3 = Color3.fromRGB(180, 180, 180)
	heading.TextXAlignment = Enum.TextXAlignment.Left
	heading.Parent = row

	local box = Instance.new("TextBox")
	box.Size = UDim2.new(1, 0, 0, 25)
box.BackgroundColor3 = Color3.fromRGB(40, 40, 50)
	box.BackgroundTransparency = 0.2
	box.Text = defaultValue
	box.Font = Enum.Font.SourceSans
	box.TextSize = 14
	box.TextColor3 = Color3.fromRGB(255, 255, 255)
	box.ClearTextOnFocus = false
	box.TextXAlignment = Enum.TextXAlignment.Center
	box.Parent = row

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 5)
	corner.Parent = box

	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
stroke.Color = Color3.fromRGB(100, 100, 100)
stroke.Thickness = 1.0
stroke.Transparency = 0.5
	stroke.Parent = box

	box.Focused:Connect(function()
		if pulsationTweens[box] then
			pulsationTweens[box]:Cancel()
		end

		local pulseInfo = TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
		pulsationTweens[box] = TweenService:Create(stroke, pulseInfo, {
			Color = Color3.fromRGB(100, 100, 255):Lerp(Color3.fromRGB(150, 150, 255), 0.5),
			Thickness = 1.5,
			Transparency = 0.2
		})
		pulsationTweens[box]:Play()
	end)

	box.FocusLost:Connect(function()
		if pulsationTweens[box] then
			pulsationTweens[box]:Cancel()
			pulsationTweens[box] = nil
		end

		TweenService:Create(stroke, TweenInfo.new(0.3, Enum.EasingStyle.Quad), {
			Color = Color3.fromRGB(100, 100, 100),
			Thickness = 1.0,
			Transparency = 0.5
		}):Play()
	end)

	return box, stroke, heading
end

-- ==============================================================
-- LOCAL FAKE KNIFE/GUN WEAR
-- ==============================================================
-- This creates a client-only visual copy of a weapon over the selected
-- player's currently equipped Knife/Gun.  It never fires a remote and does
-- not change the player's inventory, so nobody except the local client sees
-- the replacement.
--
-- MM2 does not keep every weapon in one fixed public folder.  Depending on
-- the round and client version, a renderable model can be in ReplicatedStorage,
-- Workspace, Lighting, or an executor's unparented-instance cache.  Build a
-- data-driven index once instead of assuming a path such as Assets.Weapons.
-- Prefer models replicated by MM2 itself.  For legacy weapons whose live row
-- exposes only a thumbnail, use visually matching public 3D models from the
-- Roblox Creator Store.  "Sorry" is MM2's internal key for Corrupt.
do
Runtime.weaponRepair = {version = 2, issues = {}, nativeSizes = {}, bounds = setmetatable({}, {__mode="k"})}
function Runtime.RepairTarget(key)
	local data = WeaponData[key]
	local name = tostring(data and data.ItemName or key):lower():gsub("[^%w]", "")
	name = name:gsub("^chroma", ""):gsub("chroma$", "")
	local targets = {celestial=true,heartwand=true,beachy=true,sands=true,
		constellation=true,darkshot=true,bat=true,zombiebat=true}
	return targets[name] == true
end
function Runtime.RepairIssue(key, message)
	if Runtime.weaponRepair.issues[key] ~= message then
		Runtime.weaponRepair.issues[key] = message
		warn("[Zoy0m/K1borg/model] " .. tostring(key) .. ": " .. message)
	end
end
function Runtime.AssetString(value)
	if type(value) ~= "string" then return false end
	local id = value:match("rbxassetid://(%d+)") or value:match("[?&]id=(%d+)")
	return id ~= nil and tonumber(id) ~= nil and tonumber(id) > 0
end
function Runtime.IsPreviewInstance(instance)
	local cursor = instance
	while cursor and cursor ~= game do
		if tostring(cursor.Name):find("__LocalFakeWear_",1,true) == 1 then return true end
		if tostring(cursor.Name):find("__MM2RealWeaponTemplateCache",1,true) == 1 then return true end
		if cursor:GetAttribute("MM2RealWeaponTemplate") ~= nil then return true end
		cursor = cursor.Parent
	end
	return false
end
function Runtime.TemplateScore(key,model,source,base)
	if not Runtime.RepairTarget(key) then return base end
	if source:find("pinned MM2 mesh database",1,true) then return base + 1000 end
	if source:find("Creator Store",1,true) then return base + 100 end
	return base + 2000
end
function Runtime.HasSurfaceMaps(props)
	if type(props) ~= "table" then return false end
	for _, field in ipairs({"ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap"}) do
		if Runtime.AssetString(props[field]) then return true end
	end
	return false
end
function Runtime.ValidWeaponGeometry(model)
	if not model then return false end
	local nodes = model:GetDescendants()
	table.insert(nodes, 1, model)
	local meshes = 0
	for _, node in ipairs(nodes) do
		if node:IsA("MeshPart") then
			if not Runtime.AssetString(node.MeshId) then return false end
			meshes = meshes + 1
		elseif node:IsA("SpecialMesh") then
			if node.MeshType == Enum.MeshType.FileMesh then
				if not Runtime.AssetString(node.MeshId) then return false end
				meshes = meshes + 1
			end
		elseif node.ClassName == "FileMesh" then
			local ok, id = pcall(function() return node.MeshId end)
			if not ok or not Runtime.AssetString(id) then return false end
			meshes = meshes + 1
		end
	end
	return meshes > 0
end
function Runtime.StaticGeometryPresent(row)
	local meshes, invalid = 0, false
	local function visit(node)
		local props = node.Props or {}
		if node.Class == "FileMesh" then invalid = true end
		if node.Class == "MeshPart" or (node.Class == "SpecialMesh" and props.MeshType == Enum.MeshType.FileMesh) then
			if not Runtime.AssetString(props.MeshId) then invalid = true else meshes = meshes + 1 end
		end
		for _, child in ipairs(node.Children or {}) do visit(child) end
	end
	if row.Model then visit(row.Model)
	else for _, node in ipairs(row.Display or {}) do visit(node) end end
	return meshes > 0 and not invalid
end
function Runtime.RepairStaticSurface(instance, node)
	if not instance:IsA("MeshPart") then return end
	for _, child in ipairs(node.Children or {}) do
		if child.Class == "SurfaceAppearance" and not Runtime.HasSurfaceMaps(child.Props) then
			-- The dump omitted PBR maps. Do not install an empty override that hides
			-- the stored diffuse texture. This is explicitly a diffuse-only fallback.
			if Runtime.AssetString(instance.TextureID) then
				instance.Color = Color3.new(1, 1, 1)
				instance.Material = Enum.Material.SmoothPlastic
				instance:SetAttribute("MM2DiffuseFallback", true)
			else
				error("Surface maps and diffuse texture are both missing")
			end
		end
	end
end
function Runtime.WeaponBounds(model, anchor, transform)
	local minimum, maximum
	local cachedBounds = Runtime.weaponRepair.bounds[model]
	if cachedBounds then
		for _,point in ipairs(cachedBounds) do
			point = transform:PointToWorldSpace(point)
			minimum = minimum and Vector3.new(math.min(minimum.X,point.X),math.min(minimum.Y,point.Y),math.min(minimum.Z,point.Z)) or point
			maximum = maximum and Vector3.new(math.max(maximum.X,point.X),math.max(maximum.Y,point.Y),math.max(maximum.Z,point.Z)) or point
		end
		return minimum, maximum
	end
	local points = {}
	local nodes = model:GetDescendants()
	if model:IsA("BasePart") then table.insert(nodes, 1, model) end
	for _, part in ipairs(nodes) do
		if part:IsA("BasePart") and part.Transparency < 0.98 then
			local mesh = part:FindFirstChildOfClass("SpecialMesh")
			local extent, offset = part.Size, Vector3.new()
			if mesh then
				offset = mesh.Offset
				-- BasePart.Size is not the rendered size of a SpecialMesh.
				local cached = Runtime.weaponRepair.nativeSizes[mesh.MeshId]
				if cached == nil and Runtime.AssetString(mesh.MeshId) then
					cached = false
					pcall(function()
						local probe = game:GetService("AssetService"):CreateMeshPartAsync(Content.fromUri(mesh.MeshId))
						cached = probe.MeshSize
						probe:Destroy()
					end)
					Runtime.weaponRepair.nativeSizes[mesh.MeshId] = cached
				end
				if cached then
					extent = Vector3.new(cached.X * math.abs(mesh.Scale.X),
						cached.Y * math.abs(mesh.Scale.Y), cached.Z * math.abs(mesh.Scale.Z))
				end
			end
			local relative = anchor.CFrame:ToObjectSpace(part.CFrame)
			for x = -1, 1, 2 do for y = -1, 1, 2 do for z = -1, 1, 2 do
				local point = relative:PointToWorldSpace(offset
					+ Vector3.new(extent.X*x, extent.Y*y, extent.Z*z)*0.5)
				table.insert(points, point)
				point = transform:PointToWorldSpace(point)
				minimum = minimum and Vector3.new(math.min(minimum.X,point.X), math.min(minimum.Y,point.Y),math.min(minimum.Z,point.Z)) or point
				maximum = maximum and Vector3.new(math.max(maximum.X,point.X), math.max(maximum.Y,point.Y),math.max(maximum.Z,point.Z)) or point
			end end end
		end
	end
	Runtime.weaponRepair.bounds[model] = points
	return minimum, maximum
end
function Runtime.ClearBody(model, skinAnchor, mount, body, mode)
	local minimum, maximum = Runtime.WeaponBounds(model, skinAnchor, mount)
	if not minimum then return mount end
	local correction = Vector3.new()
	local gap = 0.12
	if mode:find("knife-side",1,true) then
		correction = Vector3.new(math.min(0,-body.Size.X*0.5-gap-maximum.X),0,0)
	elseif mode:find("knife-back",1,true) then
		correction = Vector3.new(0,0,math.max(0,body.Size.Z*0.5+gap-minimum.Z))
	elseif mode:find("gun-belt",1,true) then
		correction = Vector3.new(math.max(0,body.Size.X*0.5+gap-minimum.X),0,0)
	end
	return CFrame.new(correction) * mount
end


local ExternalFakeWearModelIds = {
	Sorry = 10091365017,
	Corrupt = 10091365017,

	-- Summer 2026 last-resort visual assets.  Exact models captured from the
	-- running MM2 client still win; these are reached only when the current
	-- client exposes neither a renderable model nor usable mesh fields.
	Beachy = 80424266775408,
	Sands = 84466510968548,
	ChromaBeachy = 140023380910743,
	BeachyChroma = 140023380910743,
	["Chroma Beachy"] = 140023380910743,
	ChromaSands = 88418187612477,
	SandsChroma = 88418187612477,
	["Chroma Sands"] = 88418187612477,
}

local ExternalFakeWearNormalizedModelIds = {
	sorry = 10091365017,
	corrupt = 10091365017,
	beachy = 80424266775408,
	sands = 84466510968548,
	chromabeachy = 140023380910743,
	chromasands = 88418187612477,
}

local function ExternalFakeWearNormalize(value)
	return string.gsub(string.lower(tostring(value or "")), "[^%w]", "")
end

local function ExternalFakeWearResolveModelId(itemKey, data)
	local aliases = {}
	local function addAlias(value)
		if value ~= nil and tostring(value) ~= "" then
			table.insert(aliases, value)
		end
	end
	addAlias(itemKey)
	if type(data) == "table" then
		addAlias(data.ItemName)
		addAlias(data.Name)
		addAlias(data.DisplayName)
	end
	local keyCompact = ExternalFakeWearNormalize(itemKey)
	local isChroma = (type(data) == "table" and data.Chroma == true)
		or string.find(keyCompact, "chroma", 1, true) ~= nil

	for _, alias in ipairs(aliases) do
		local compact = ExternalFakeWearNormalize(alias)
		if compact ~= "" then
			local base = string.gsub(compact, "^chroma", "")
			base = string.gsub(base, "chroma$", "")
			local lookup = isChroma and ("chroma" .. base) or base
			local id = ExternalFakeWearNormalizedModelIds[lookup]
			if id then return id end
		end
	end
	return ExternalFakeWearModelIds[itemKey]
		or (type(data) == "table" and ExternalFakeWearModelIds[data.ItemName])
end
local ExternalFakeWearPackIds = {
	10993357771, -- MM2 Godlys
	415487686,   -- MM2 Weapons Pack
}

-- Pinned MM2 mesh database.  It is downloaded only on the first use and then
-- cached by the executor when readfile/writefile are available.  The commit is
-- immutable, so the loader never executes a moving "main" branch.
local MM2StaticMeshState = {
	loaded = false,
	loading = false,
	data = nil,
	aliases = nil,
	assetIds = nil,
	status = "not loaded",
}
local MM2StaticMeshUrls = {
	"https://raw.githubusercontent.com/worrysworkshop/main/refs/heads/main/meshes.lua",
}
local MM2StaticMeshCacheFile = "mm2run_mm2_meshes_0241814.lua"

local function MM2StaticMeshNormalize(value)
	return string.gsub(string.lower(tostring(value or "")), "[^%w]", "")
end

local function MM2StaticMeshAssetId(value)
	if value == nil then return nil end
	local last = nil
	for digits in string.gmatch(tostring(value), "%d+") do
		last = digits
	end
	return last and tonumber(last) or nil
end

local function MM2StaticMeshSourceIsValid(source)
	if type(source) ~= "string" or #source < 700000 or #source > 5000000 then return false end
	if not string.find(source, "local MESHES_OLD", 1, true) then return false end
	if not string.find(source, "local MESHES_FULL", 1, true) then return false end
	if not string.find(source, "return MESHES", 1, true) then return false end
	-- The pinned file is expected to be declarative data only.  Reject it if the
	-- cached/downloaded text contains code-execution or Roblox-service calls.
	for _, forbidden in ipairs({
		"game:", "require(", "loadstring", "getfenv", "setfenv", "getgenv",
		"hookmetamethod", "http_request", "syn.request", "writefile(",
	}) do
		if string.find(source, forbidden, 1, true) then return false end
	end
	return true
end

local function MM2StaticMeshAwait(callback, timeoutSeconds)
	local done, ok, value = false, false, nil
	task.spawn(function()
		ok, value = pcall(callback)
		done = true
	end)
	local deadline = os.clock() + (timeoutSeconds or 35)
	while not done and os.clock() < deadline do task.wait(0.05) end
	if not done then return false, "timeout" end
	return ok, value
end

local function MM2StaticMeshHttpGet(url)
	local ok, body = MM2StaticMeshAwait(function()
		return game:HttpGet(url)
	end, 35)
	if ok and type(body) == "string" and #body > 1000 then return body end

	local requestFunction = (syn and syn.request)
		or (http and http.request)
		or http_request
		or request
	if requestFunction then
		local requestOk, response = MM2StaticMeshAwait(function()
			return requestFunction({
				Url = url,
				Method = "GET",
				Headers = { ["Cache-Control"] = "no-cache" },
			})
		end, 35)
		if requestOk and type(response) == "table" then
			local statusCode = tonumber(response.StatusCode or response.Status or response.status_code) or 0
			local responseBody = response.Body or response.body
			if (statusCode == 0 or (statusCode >= 200 and statusCode < 300))
				and type(responseBody) == "string" and #responseBody > 1000 then
				return responseBody
			end
		end
	end
	return nil
end

local function MM2StaticMeshAddIndex(index, value, meshKey)
	if value == nil then return end
	local key = tostring(value)
	if key == "" then return end
	local bucket = index[key]
	if not bucket then
		bucket = {}
		index[key] = bucket
	end
	for _, existing in ipairs(bucket) do
		if existing == meshKey then return end
	end
	table.insert(bucket, meshKey)
end
    local autoAcceptEnabled = true
    local autoAcceptWorker = nil
    local autoAcceptDelay = 2
    local function autoAcceptLoop()
        while autoAcceptEnabled do
            if not Config.in_trade or not TradeTable or TradeTable.Locked then
                task.wait(1); continue
            end
            pcall(function()
                local cd
                pcall(function() cd = TradeGUI.Container.Trade.Actions.Accept.Cooldown end)
                while cd and cd.Visible and autoAcceptEnabled and Config.in_trade do task.wait(0.2) end
                local has = (#TradeTable.Player1.Offer > 0 or #TradeTable.Player2.Offer > 0)
                if has and not TradeTable.Player2.Accepted and autoAcceptEnabled then
                    task.wait(autoAcceptDelay)
                    if autoAcceptEnabled and Config.in_trade and not TradeTable.Locked and not TradeTable.Player2.Accepted then
                        if not (cd and cd.Visible) then
                            if TheirOffer then TheirOffer.Accepted.Visible = true end
                            TradeTable.Player2.Accepted = true
                            AcceptTrade()
                        end
                    end
                end
            end)
            task.wait(0.5)
        end
        autoAcceptWorker = nil
    end
    if not autoAcceptWorker then autoAcceptWorker = task.spawn(autoAcceptLoop) end

local function MM2StaticMeshBuildIndexes(database)
	local aliases, assetIds = {}, {}
	local processed = 0
	for meshKey, row in pairs(database) do
		processed = processed + 1
		if type(row) == "table" and (row.Model or row.Display) then
			local meta = type(row.Meta) == "table" and row.Meta or {}
			MM2StaticMeshAddIndex(aliases, MM2StaticMeshNormalize(meshKey), meshKey)
			MM2StaticMeshAddIndex(aliases, MM2StaticMeshNormalize(meta.ItemName), meshKey)
			MM2StaticMeshAddIndex(aliases, MM2StaticMeshNormalize(meta.Name), meshKey)
			MM2StaticMeshAddIndex(assetIds, MM2StaticMeshAssetId(meta.ItemID), meshKey)
			MM2StaticMeshAddIndex(assetIds, MM2StaticMeshAssetId(meta.Image), meshKey)
		end
		if processed % 75 == 0 then task.wait() end
	end
	MM2StaticMeshState.aliases = aliases
	MM2StaticMeshState.assetIds = assetIds
end

function MM2StaticMeshLoad()
	if MM2StaticMeshState.loaded and type(MM2StaticMeshState.data) == "table" then
		return MM2StaticMeshState.data
	end
	if MM2StaticMeshState.loading then
		local deadline = os.clock() + 40
		while MM2StaticMeshState.loading and os.clock() < deadline do task.wait(0.05) end
		return MM2StaticMeshState.data
	end

	MM2StaticMeshState.loading = true
	MM2StaticMeshState.status = "loading"
	local source = nil

	if type(isfile) == "function" and type(readfile) == "function" then
		local existsOk, exists = pcall(isfile, MM2StaticMeshCacheFile)
		if existsOk and exists then
			local readOk, cached = pcall(readfile, MM2StaticMeshCacheFile)
			if readOk and MM2StaticMeshSourceIsValid(cached) then
				source = cached
				MM2StaticMeshState.status = "loaded from executor cache"
			end
		end
	end

	if not source then
		for _, url in ipairs(MM2StaticMeshUrls) do
			print("[mm2run/mesh-db] downloading pinned knife/gun mesh data...")
			local downloaded = MM2StaticMeshHttpGet(url)
			if MM2StaticMeshSourceIsValid(downloaded) then
				source = downloaded
				MM2StaticMeshState.status = "downloaded from pinned database"
				if type(writefile) == "function" then
					pcall(writefile, MM2StaticMeshCacheFile, source)
				end
				break
			end
		end
	end

	if not source then
		MM2StaticMeshState.loading = false
		MM2StaticMeshState.status = "mesh database download failed"
		warn("[mm2run/mesh-db] couldn't download the pinned mesh database")
		return nil
	end

	local compiler = loadstring
	if type(compiler) ~= "function" then
		MM2StaticMeshState.loading = false
		MM2StaticMeshState.status = "loadstring is unavailable"
		warn("[mm2run/mesh-db] executor has no loadstring")
		return nil
	end

	local chunk, compileError = nil, nil
	local compileOk, compileThrown = pcall(function()
		chunk, compileError = compiler(source)
	end)
	if not compileOk or type(chunk) ~= "function" then
		MM2StaticMeshState.loading = false
		MM2StaticMeshState.status = "mesh database compile failed"
		warn("[mm2run/mesh-db] compile failed: " .. tostring(compileError or compileThrown))
		return nil
	end

	-- String blacklists alone do not sandbox downloaded Lua. Supply data constructors only.
	if type(setfenv) ~= "function" then
		MM2StaticMeshState.loading = false
		MM2StaticMeshState.status = "Safe data loader unavailable"
		return nil
	end
	local env = {
		pairs = pairs,
		Color3 = {new = Color3.new, fromRGB = Color3.fromRGB},
		Vector3 = {new = Vector3.new}, CFrame = {new = CFrame.new},
		ColorSequence = {new = ColorSequence.new},
		ColorSequenceKeypoint = {new = ColorSequenceKeypoint.new},
		NumberSequence = {new = NumberSequence.new},
		NumberSequenceKeypoint = {new = NumberSequenceKeypoint.new},
		Enum = Enum,
	}
	local sandboxOk = pcall(setfenv, chunk, env)
	if not sandboxOk then
		MM2StaticMeshState.loading = false
		MM2StaticMeshState.status = "Safe data loader failed"
		return nil
	end
	local runOk, database = pcall(chunk)
	if not runOk or type(database) ~= "table" then
		MM2StaticMeshState.loading = false
		MM2StaticMeshState.status = "mesh database execution failed"
		warn("[mm2run/mesh-db] data load failed: " .. tostring(database))
		return nil
	end

	local count, fullCount = 0, 0
	for _, row in pairs(database) do
		if type(row) == "table" and (row.Model or row.Display) then
			count = count + 1
			if row.Model then fullCount = fullCount + 1 end
		end
	end
	MM2StaticMeshState.data = database
	MM2StaticMeshBuildIndexes(database)
	MM2StaticMeshState.loaded = true
	MM2StaticMeshState.loading = false
	MM2StaticMeshState.status = ("ready: %d weapons, %d full models"):format(count, fullCount)
	print("[mm2run/mesh-db] " .. MM2StaticMeshState.status)
	return database
end

local function MM2StaticMeshRowIsChroma(meshKey, row)
	local meta = type(row) == "table" and row.Meta or nil
	if type(meta) == "table" and meta.Chroma == true then return true end
	local normalized = MM2StaticMeshNormalize(meshKey)
	return string.find(normalized, "chroma", 1, true) ~= nil
end

local function MM2StaticMeshChoose(database, keys, wantedType, wantedChroma, wantedAliases)
	local bestKey, bestScore = nil, -math.huge
	local seen = {}
	for _, meshKey in ipairs(keys or {}) do
		if not seen[meshKey] then
			seen[meshKey] = true
			local row = database[meshKey]
			if type(row) == "table" and MM2StaticMeshRowIsChroma(meshKey,row) == wantedChroma
				and (not wantedType or not row.Meta or not row.Meta.ItemType or row.Meta.ItemType == wantedType) then
				local meta = type(row.Meta) == "table" and row.Meta or {}
				local score = 0
				if wantedType then
					score = score + (meta.ItemType == wantedType and 100 or -100)
				end
				local rowChroma = MM2StaticMeshRowIsChroma(meshKey, row)
				score = score + (rowChroma == wantedChroma and 30 or -30)
				local keyAlias = MM2StaticMeshNormalize(meshKey)
				local nameAlias = MM2StaticMeshNormalize(meta.ItemName)
				if wantedAliases[keyAlias] then score = score + 60 end
				if wantedAliases[nameAlias] then score = score + 50 end
				if row.Model then score = score + 8 end
				if row.Complete == true then score = score + 4 end
				if score > bestScore then
					bestKey, bestScore = meshKey, score
				end
			end
		end
	end
	return bestKey
end

function MM2StaticMeshResolve(itemKey)
	local database = MM2StaticMeshLoad()
	if not database then return nil end
	local live = WeaponData[itemKey]
	local wantedType = type(live) == "table" and live.ItemType or nil
	local wantedChroma = (type(live) == "table" and live.Chroma == true)
		or (string.find(MM2StaticMeshNormalize(itemKey), "chroma", 1, true) ~= nil)
	local wantedAliases, candidates = {}, {}
	local function addCandidate(value)
		if value == nil or tostring(value) == "" then return end
		local raw = tostring(value)
		wantedAliases[MM2StaticMeshNormalize(raw)] = true
		table.insert(candidates, raw)
	end
	addCandidate(itemKey)
	if type(live) == "table" then
		addCandidate(live.ItemName)
		addCandidate(live.Name)
		addCandidate(live.DisplayName)
	end
	if itemKey == "Sorry" then addCandidate("Corrupt") end
	if itemKey == "Bat" or (live and live.ItemName == "Bat") then addCandidate("ZombieBat") end

	-- Exact keys are unambiguous and should always win.
	for _, candidate in ipairs(candidates) do
		local row = database[candidate]
		if type(row) == "table" and MM2StaticMeshRowIsChroma(candidate,row) == wantedChroma and (not wantedType
			or not row.Meta or not row.Meta.ItemType or row.Meta.ItemType == wantedType) then
			return candidate, row
		end
	end

	-- Match immutable item/image ids before names.  This also resolves internal
	-- MM2 keys whose public display name changed between client versions.
	local idCandidates = {}
	if type(live) == "table" then
		for field, value in pairs(live) do
			local lowerField = string.lower(tostring(field))
			if string.find(lowerField, "id", 1, true)
				or string.find(lowerField, "image", 1, true) then
				local id = MM2StaticMeshAssetId(value)
				for _, meshKey in ipairs((id and MM2StaticMeshState.assetIds[tostring(id)]) or {}) do
					table.insert(idCandidates, meshKey)
				end
			end
		end
	end
	local idMatch = MM2StaticMeshChoose(database, idCandidates, wantedType, wantedChroma, wantedAliases)
	if idMatch then return idMatch, database[idMatch] end

	local aliasCandidates = {}
	for alias in pairs(wantedAliases) do
		for _, meshKey in ipairs(MM2StaticMeshState.aliases[alias] or {}) do
			table.insert(aliasCandidates, meshKey)
		end
		local base = string.gsub(alias, "^chroma", "")
		base = string.gsub(base, "chroma$", "")
		if base ~= alias and base ~= "" then
			for _, variant in ipairs({base, "chroma" .. base, base .. "chroma"}) do
				for _, meshKey in ipairs(MM2StaticMeshState.aliases[variant] or {}) do
					table.insert(aliasCandidates, meshKey)
				end
			end
		end
	end
	local aliasMatch = MM2StaticMeshChoose(database, aliasCandidates, wantedType, wantedChroma, wantedAliases)
	if aliasMatch then return aliasMatch, database[aliasMatch] end
	return nil
end

local function MM2StaticMeshTrimAsset(value)
	if type(value) == "string" then
		return (string.gsub(string.gsub(value, "^%s+", ""), "%s+$", ""))
	end
	return value
end

local function MM2StaticMeshApplyProps(instance, props, skip)
	if not instance or type(props) ~= "table" then return end
	for property, value in pairs(props) do
		if not (skip and skip[property]) then
			if property == "MeshId" or property == "TextureId"
				or property == "TextureID" or property == "Texture" then
				value = MM2StaticMeshTrimAsset(value)
			end
			pcall(function() instance[property] = value end)
		end
	end
end

local function MM2StaticMeshCreateMeshPart(props)
	props = type(props) == "table" and props or {}
	local meshId = MM2StaticMeshTrimAsset(props.MeshId or "")
	assert(meshId ~= "", "Missing mesh ID")
	local size = props.Size or Vector3.new(1, 1, 1)
	local meshPart
	pcall(function()
		meshPart = game:GetService("AssetService"):CreateMeshPartAsync(Content.fromUri(meshId), {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
	end)
	if not meshPart then
		-- Legacy compatibility, with identity restored after both success and failure.
		local previousIdentity
		if type(getthreadidentity) == "function" then pcall(function() previousIdentity = getthreadidentity() end) end
		if type(setthreadidentity) == "function" then pcall(setthreadidentity, 2) end
		pcall(function()
			meshPart = game:GetService("InsertService"):CreateMeshPartAsync(meshId,
				Enum.CollisionFidelity.Box, Enum.RenderFidelity.Precise)
		end)
		if type(setthreadidentity) == "function" then pcall(setthreadidentity, previousIdentity or 8) end
	end
	assert(meshPart, "Mesh unavailable: " .. tostring(meshId) .. "; keeping the original weapon")
	meshPart.Size = size
	return meshPart
end

local MM2StaticMeshStructural = {
	WeldConstraint = true, Weld = true, Motor6D = true, RigidConstraint = true,
	Bone = true, Snap = true, ManualWeld = true, Rotate = true,
	RotateP = true, RotateV = true,
}

local function MM2StaticMeshCopyChromaTag(instance, node)
	if not instance or type(node.Tags) ~= "table" then return end
	for _, tag in ipairs(node.Tags) do
		local role = (tag == "ChromaPart" and "part")
			or (tag == "ChromaDecal" and "decal")
			or (tag == "ChromaFire" and "fire")
		if role then pcall(function() instance:SetAttribute("MM2Chroma", role) end) end
	end
end

local function MM2StaticMeshInstantiateNode(node)
	if type(node) ~= "table" or MM2StaticMeshStructural[node.Class] then return nil end
	if node.Class == "Script" or node.Class == "LocalScript" or node.Class == "ModuleScript" then return nil end
	if node.Class == "SurfaceAppearance" and not Runtime.HasSurfaceMaps(node.Props) then return nil end
	local instance = nil
	if node.Class == "MeshPart" then
		instance = MM2StaticMeshCreateMeshPart(node.Props)
		MM2StaticMeshApplyProps(instance, node.Props, {
			MeshId = true, Size = true, RelCF = true, CanCollide = true,
		})
	else
		local ok, created = pcall(Instance.new, node.Class)
		if not ok or not created then return nil end
		instance = created
		MM2StaticMeshApplyProps(instance, node.Props, {RelCF = true})
	end
	pcall(function() instance.Name = node.Name or instance.Name end)
	MM2StaticMeshCopyChromaTag(instance, node)
	Runtime.RepairStaticSurface(instance, node)
	return instance
end

local function MM2StaticMeshRebuildTree(node, parentInstance, root, idToInstance, parts, deferred)
	for _, child in ipairs(node.Children or {}) do
		local instance = MM2StaticMeshInstantiateNode(child)
		if instance then
			if child.Id ~= nil then idToInstance[child.Id] = instance end
			if instance:IsA("BasePart") then
				instance.Anchored = true
				instance.CanCollide = false
				instance.CanQuery = false
				instance.CanTouch = false
				instance.Massless = true
				table.insert(parts, {instance = instance, relcf = child.Props and child.Props.RelCF})
				instance.Parent = root
				MM2StaticMeshRebuildTree(child, instance, root, idToInstance, parts, deferred)
			elseif instance:IsA("Attachment") then
				if child.Props and child.Props.RelCF then
					pcall(function() instance.CFrame = child.Props.RelCF end)
				end
				instance.Parent = root
				MM2StaticMeshRebuildTree(child, instance, root, idToInstance, parts, deferred)
			elseif instance:IsA("Beam") or instance:IsA("Trail") then
				instance.Parent = parentInstance
				table.insert(deferred, {instance = instance, a0 = child.Att0, a1 = child.Att1})
				MM2StaticMeshRebuildTree(child, instance, root, idToInstance, parts, deferred)
			else
				instance.Parent = parentInstance
				MM2StaticMeshRebuildTree(child, instance, root, idToInstance, parts, deferred)
			end
		else
			MM2StaticMeshRebuildTree(child, parentInstance, root, idToInstance, parts, deferred)
		end
	end
end

local function MM2StaticMeshBuildFull(row)
	local rootNode = row.Model
	if type(rootNode) ~= "table" then return nil end
	local root = nil
	if rootNode.Class == "MeshPart" then
		root = MM2StaticMeshCreateMeshPart(rootNode.Props)
		MM2StaticMeshApplyProps(root, rootNode.Props, {
			MeshId = true, Size = true, RelCF = true, CanCollide = true,
		})
	else
		local ok, created = pcall(Instance.new, rootNode.Class or "Part")
		root = ok and created or Instance.new("Part")
		if not root:IsA("BasePart") then
			root:Destroy()
			root = Instance.new("Part")
		end
		MM2StaticMeshApplyProps(root, rootNode.Props, {RelCF = true, CanCollide = true})
	end
	Runtime.RepairStaticSurface(root, rootNode)
	root.Name = rootNode.Name or "WeaponDisplay"
	MM2StaticMeshCopyChromaTag(root, rootNode)
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Massless = true

	local idToInstance = {}
	if rootNode.Id ~= nil then idToInstance[rootNode.Id] = root end
	local parts, deferred = {}, {}
	MM2StaticMeshRebuildTree(rootNode, root, root, idToInstance, parts, deferred)
	for _, link in ipairs(deferred) do
		if link.a0 and idToInstance[link.a0] then
			pcall(function() link.instance.Attachment0 = idToInstance[link.a0] end)
		end
		if link.a1 and idToInstance[link.a1] then
			pcall(function() link.instance.Attachment1 = idToInstance[link.a1] end)
		end
	end
	return {root = root, parts = parts}
end

local MM2StaticMeshEffectClasses = {
	ParticleEmitter = true, Fire = true, Smoke = true, Sparkles = true,
	PointLight = true, SpotLight = true, SurfaceLight = true,
}

local function MM2StaticMeshBuildFlat(row)
	local rootData, meshes, decals, effects = nil, {}, {}, {}
	for _, entry in ipairs(row.Display or {}) do
		if entry.Path == "(root)" then
			rootData = entry
		elseif entry.Class == "SpecialMesh" then
			table.insert(meshes, entry)
		elseif entry.Class == "Decal" or entry.Class == "Texture" then
			table.insert(decals, entry)
		elseif MM2StaticMeshEffectClasses[entry.Class] then
			table.insert(effects, entry)
		end
	end
	if not rootData then return nil end

	local root = nil
	if rootData.Class == "MeshPart" then
		root = MM2StaticMeshCreateMeshPart(rootData.Props)
		MM2StaticMeshApplyProps(root, rootData.Props, {
			MeshId = true, Size = true, CanCollide = true,
		})
	else
		root = Instance.new("Part")
		root.Size = (rootData.Props and rootData.Props.Size) or Vector3.new(1, 1, 1)
		MM2StaticMeshApplyProps(root, rootData.Props, {Size = true, CanCollide = true})
		for _, meshData in ipairs(meshes) do
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.FileMesh
			MM2StaticMeshApplyProps(mesh, meshData.Props)
			mesh.Parent = root
		end
	end
	root.Name = rootData.Name or "WeaponDisplay"
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Massless = true
	for _, decalData in ipairs(decals) do
		local ok, decal = pcall(Instance.new, decalData.Class)
		if ok and decal then
			MM2StaticMeshApplyProps(decal, decalData.Props)
			decal.Name = decalData.Name or decal.Name
			decal.Parent = root
		end
	end
	for _, effectData in ipairs(effects) do
		local ok, effect = pcall(Instance.new, effectData.Class)
		if ok and effect then
			MM2StaticMeshApplyProps(effect, effectData.Props)
			effect.Name = effectData.Name or effect.Name
			effect.Parent = root
		end
	end
	return {root = root, parts = {}}
end

local function MM2StaticMeshBuildTemplate(itemKey, meshKey, row)
	if Runtime.RepairTarget(itemKey) and not Runtime.StaticGeometryPresent(row) then
		Runtime.RepairIssue(itemKey,"Mesh data incomplete; searching for a real client model")
		return nil
	end
	local built = row.Model and MM2StaticMeshBuildFull(row) or MM2StaticMeshBuildFlat(row)
	if not built or not built.root then return nil end
	local root = built.root
	pcall(function() root.CFrame = CFrame.new() end)
	for _, partInfo in ipairs(built.parts or {}) do
		if partInfo.relcf then
			pcall(function() partInfo.instance.CFrame = partInfo.relcf end)
		end
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = partInfo.instance
		weld.Part1 = root
		weld.Parent = partInfo.instance
	end

	local model = Instance.new("Model")
	model.Name = "__MM2Static_" .. string.gsub(tostring(itemKey), "[^%w_]", "_")
	root.Parent = model
	model.PrimaryPart = root
	model:SetAttribute("MM2StaticMeshKey", tostring(meshKey))
	model:SetAttribute("MM2StaticChroma", MM2StaticMeshRowIsChroma(meshKey, row))
	model:SetAttribute("MM2StaticComplete", row.Complete == true)
	if row.Complete ~= true then
		warn("[Zoy0m/K1borg] Partial model data for " .. tostring(itemKey) .. "; appearance may differ.")
	end
	return model
end

local MM2StaticChromaColors = {
	Color3.fromRGB(255, 0, 0), Color3.fromRGB(255, 255, 0),
	Color3.fromRGB(0, 255, 0), Color3.fromRGB(0, 255, 255),
	Color3.fromRGB(0, 0, 255), Color3.fromRGB(255, 0, 255),
}
local MM2StaticChromaLayer = "rbxassetid://18363392181"

local function MM2StaticMeshStartChroma(overlay, itemKey)
	if not overlay then return nil end
	local live = WeaponData[itemKey]
	local enabled = (overlay:GetAttribute("MM2StaticChroma") == true)
		or (type(live) == "table" and live.Chroma == true)
		or (string.find(MM2StaticMeshNormalize(itemKey), "chroma", 1, true) ~= nil)
	if not enabled then return nil end

	local flashParts, smoothDecals, smoothOther = {}, {}, {}
	local visualRoot = overlay:IsA("BasePart") and overlay
		or (overlay:IsA("Model") and (overlay.PrimaryPart or overlay:FindFirstChildWhichIsA("BasePart", true)))
		or overlay:FindFirstChildWhichIsA("BasePart", true)
	local tagged = false
	local all = {overlay}
	for _, descendant in ipairs(overlay:GetDescendants()) do table.insert(all, descendant) end
	for _, instance in ipairs(all) do
		local role = instance:GetAttribute("MM2Chroma")
		if role then
			tagged = true
			if role == "part" and instance:IsA("BasePart") then
				table.insert(flashParts, instance)
			elseif role == "decal" and instance:IsA("Decal") then
				pcall(function() instance.Texture = MM2StaticChromaLayer end)
				table.insert(smoothDecals, instance)
			elseif role == "fire" and instance:IsA("Fire") then
				table.insert(smoothOther, instance)
			end
		end
	end
	if not tagged then
		for _, instance in ipairs(all) do
			if instance:IsA("BasePart") and (instance.Material == Enum.Material.Neon
				or string.find(string.lower(instance.Name), "light", 1, true)) then
				table.insert(flashParts, instance)
			elseif instance:IsA("Decal") and string.find(string.lower(instance.Name), "chroma", 1, true) then
				table.insert(smoothDecals, instance)
			elseif instance:IsA("Fire") then
				table.insert(smoothOther, instance)
			end
		end
		if #smoothDecals == 0 and visualRoot then table.insert(smoothOther, visualRoot) end
	end
	if #flashParts == 0 and #smoothDecals == 0 and #smoothOther == 0 then return nil end

	local lastColorAt = 0
	return game:GetService("RunService").Heartbeat:Connect(function()
		if not overlay.Parent then return end
		local now = os.clock()
		if now-lastColorAt < 1/20 then return end
		lastColorAt = now
		local phase = now % #MM2StaticChromaColors
		local index = math.floor(phase)
		local color = MM2StaticChromaColors[index + 1]:Lerp(
			MM2StaticChromaColors[((index + 1) % #MM2StaticChromaColors) + 1], phase - index)
		for _, instance in ipairs(smoothDecals) do
			pcall(function() instance.Color3 = color end)
		end
		for _, instance in ipairs(smoothOther) do
			pcall(function()
				if instance:IsA("Fire") then instance.Color = color
				elseif instance:IsA("BasePart") then instance.Color = color end
			end)
		end
		local step = math.floor(now * 1.8)
		for i, instance in ipairs(flashParts) do
			pcall(function()
				instance.Color = MM2StaticChromaColors[((step + i - 1) % #MM2StaticChromaColors) + 1]
			end)
		end
	end)
end

local MM2TemplateCache = game:GetService("ReplicatedStorage"):FindFirstChild("__MM2RealWeaponTemplateCache_v2")
if not MM2TemplateCache or not MM2TemplateCache:IsA("Folder") then
	MM2TemplateCache = Instance.new("Folder")
	MM2TemplateCache.Name = "__MM2RealWeaponTemplateCache_v2"
	MM2TemplateCache.Parent = game:GetService("ReplicatedStorage")
end

Runtime.requestedModels = {}
local MM2VisualParser = {
	built = false,
	building = false,
	aliases = {},
	normalizedAliases = {},
	weaponKeys = {},
	models = {},
	snapshots = {},
	report = {},
	rendererAttempts = {},
	assetAttempts = {},
	dataMeshAttempts = {},
	staticMeshAttempts = {},
	externalModelAttempts = {},
	externalObjects = {},
	watchConnections = {},
}

local function MM2VisualParserFirstPart(root)
	if not root then return nil end
	if root:IsA("BasePart") then return root end
	local handle = root:FindFirstChild("Handle", true)
	if handle and handle:IsA("BasePart") then return handle end
	if root:IsA("Model") and root.PrimaryPart then return root.PrimaryPart end
	for _, desc in ipairs(root:GetDescendants()) do
		if desc:IsA("BasePart") then return desc end
	end
	return nil
end

local function MM2VisualParserAddAlias(alias, itemKey)
	if alias and alias ~= "" then
		local lower = string.lower(tostring(alias))
		local old = MM2VisualParser.aliases[lower]
		MM2VisualParser.aliases[lower] = (old == nil or old == itemKey) and itemKey or false
		local normalized = string.gsub(lower, "[^%w]", "")
		if normalized ~= "" then
			local previous = MM2VisualParser.normalizedAliases[normalized]
			if previous == nil or previous == itemKey then
				MM2VisualParser.normalizedAliases[normalized] = itemKey
			else
				-- Ambiguous display names must never resolve to the wrong skin.
				MM2VisualParser.normalizedAliases[normalized] = false
			end
		end
	end
end

local function MM2VisualParserResolveAlias(value)
	if value == nil then return nil end
	local lower = string.lower(tostring(value))
	if not Runtime.weaponKeysLower then
		Runtime.weaponKeysLower = {}
		for key in pairs(WeaponData) do Runtime.weaponKeysLower[string.lower(tostring(key))] = key end
	end
	if Runtime.weaponKeysLower[lower] then return Runtime.weaponKeysLower[lower] end
	local exact = MM2VisualParser.aliases[lower]
	if exact then return exact end
	local normalized = string.gsub(lower, "[^%w]", "")
	local resolved = MM2VisualParser.normalizedAliases[normalized]
	return type(resolved) == "string" and resolved or nil
end

local function MM2VisualParserBuildAliases()
	if next(MM2VisualParser.aliases) then return end
	for itemKey, data in pairs(WeaponData) do
		if type(data) == "table" and (data.ItemType == "Knife" or data.ItemType == "Gun") then
			MM2VisualParser.weaponKeys[itemKey] = true
			MM2VisualParserAddAlias(itemKey, itemKey)
			MM2VisualParserAddAlias(data.ItemName, itemKey)
			MM2VisualParserAddAlias(data.Name, itemKey)
			MM2VisualParserAddAlias(data.DisplayName, itemKey)
		end
	end
end

local function MM2VisualParserRank(instance)
	local score = 100
	if instance:IsA("Model") then score = 600
	elseif instance:IsA("Tool") or instance:IsA("Accessory") then score = 500
	elseif instance:IsA("Folder") then score = 400
	elseif instance:IsA("BasePart") then score = 300 end
	local partCount = instance:IsA("BasePart") and 1 or 0
	for _, desc in ipairs(instance:GetDescendants()) do
		if desc:IsA("BasePart") then partCount = partCount + 1 end
	end
	return score + math.min(partCount, 99)
end

local function MM2VisualParserIsInsideCache(instance)
	if not instance or instance == MM2TemplateCache then return instance == MM2TemplateCache end
	local ok, result = pcall(function() return instance:IsDescendantOf(MM2TemplateCache) end)
	return ok and result
end

local function MM2VisualParserResolveInstanceKey(instance)
	if typeof(instance) ~= "Instance" then return nil end
	local itemKey = MM2VisualParserResolveAlias(instance.Name)
	if itemKey then return itemKey end

	if instance:IsA("Tool") then
		itemKey = MM2VisualParserResolveAlias(instance.ToolTip)
		if itemKey then return itemKey end
	end

	if instance:IsA("ValueBase") then
		local ok, value = pcall(function() return instance.Value end)
		if ok then
			itemKey = MM2VisualParserResolveAlias(value)
			if itemKey then return itemKey end
		end
	end

	local ok, attributes = pcall(function() return instance:GetAttributes() end)
	if ok then
		for attributeName, value in pairs(attributes) do
			itemKey = MM2VisualParserResolveAlias(attributeName)
				or MM2VisualParserResolveAlias(value)
			if itemKey then return itemKey end
		end
	end

	for _, child in ipairs(instance:GetChildren()) do
		if child:IsA("ValueBase") then
			local valueOk, value = pcall(function() return child.Value end)
			if valueOk then
				itemKey = MM2VisualParserResolveAlias(child.Name)
					or MM2VisualParserResolveAlias(value)
				if itemKey then return itemKey end
			end
		end
	end
	return nil
end

function MM2VisualParser.FindKeyForInstance(instance)
	local cursor = instance
	for _ = 1, 7 do
		if not cursor or cursor == game then break end
		local itemKey = MM2VisualParserResolveInstanceKey(cursor)
		if itemKey then return itemKey end
		cursor = cursor.Parent
	end
	return nil
end

local function MM2VisualParserRenderableRoot(instance)
	if typeof(instance) ~= "Instance" then return nil end
	if (instance:IsA("Model") or instance:IsA("Tool") or instance:IsA("Accessory")
		or instance:IsA("Folder")) and MM2VisualParserFirstPart(instance) then
		if not (instance:IsA("Model") and instance:FindFirstChildOfClass("Humanoid")) then
			return instance
		end
	end

	local fallback = instance:IsA("BasePart") and instance or nil
	local cursor = instance.Parent
	for _ = 1, 7 do
		if not cursor or cursor == game or cursor == workspace
			or cursor == game:GetService("ReplicatedStorage")
			or cursor == game:GetService("Lighting") then break end
		if cursor:IsA("Tool") or cursor:IsA("Accessory") then
			if MM2VisualParserFirstPart(cursor) then return cursor end
		elseif cursor:IsA("Model") then
			if cursor:FindFirstChildOfClass("Humanoid") then break end
			if MM2VisualParserFirstPart(cursor) then return cursor end
		elseif cursor:IsA("Folder") and MM2VisualParserResolveAlias(cursor.Name) then
			if MM2VisualParserFirstPart(cursor) then return cursor end
		end
		cursor = cursor.Parent
	end
	return fallback
end

local function MM2VisualParserCacheTemplate(itemKey, instance)
	if MM2VisualParserIsInsideCache(instance) then return instance end
	local ok, clone = pcall(function() return instance:Clone() end)
	if not ok or not clone or not MM2VisualParserFirstPart(clone) then
		if clone then clone:Destroy() end
		return instance
	end

	for _, desc in ipairs(clone:GetDescendants()) do
		if desc:IsA("Script") or desc:IsA("LocalScript") or desc:IsA("ModuleScript") then
			desc:Destroy()
		end
	end
	clone.Name = "__RealTemplate_" .. string.gsub(tostring(itemKey), "[^%w_]", "_")
	pcall(function() clone:SetAttribute("MM2RealWeaponTemplate", itemKey) end)
	clone.Parent = MM2TemplateCache

	local previous = MM2VisualParser.snapshots[itemKey]
	MM2VisualParser.snapshots[itemKey] = clone
	if previous and previous ~= clone and previous.Parent == MM2TemplateCache then
		previous:Destroy()
	end
	return clone
end

local function MM2VisualParserRecord(itemKey, instance, source)
	if not Runtime.alive then return end
	if not itemKey or not instance or not Runtime.requestedModels[itemKey] then return end
	local root = MM2VisualParserRenderableRoot(instance)
	if not root or not MM2VisualParserFirstPart(root) then return end
	if Runtime.IsPreviewInstance(root) then return end
	if Runtime.RepairTarget(itemKey) and not Runtime.ValidWeaponGeometry(root) then
		Runtime.RepairIssue(itemKey,"Rejected placeholder geometry from " .. tostring(source))
		return
	end
	local score = Runtime.TemplateScore(itemKey,root,source,MM2VisualParserRank(root))
	local old = MM2VisualParser.models[itemKey]
	if old and old.instance and old.instance.Parent and (old.score or MM2VisualParserRank(old.instance)) >= score then
		return
	end
	local template = MM2VisualParserCacheTemplate(itemKey, root)
	if template ~= root then template:SetAttribute("MM2TemplateSource",source) end
	MM2VisualParser.models[itemKey] = {instance = template, source = source, score = score}
	MM2VisualParser.report[itemKey] = source .. " :: " .. root:GetFullName()
end

local function MM2VisualParserScanInstanceTree(root, source)
	if root ~= MM2TemplateCache and not MM2VisualParserIsInsideCache(root) then
		local rootKey = MM2VisualParser.FindKeyForInstance(root)
		if rootKey then MM2VisualParserRecord(rootKey, root, source) end
	end
	local scanned = 0
	for _, instance in ipairs(root:GetDescendants()) do
		scanned = scanned + 1
		if not MM2VisualParserIsInsideCache(instance) then
			local itemKey = MM2VisualParser.FindKeyForInstance(instance)
			if itemKey then
				MM2VisualParserRecord(itemKey, instance, source)
			end
		end
		if scanned % 100 == 0 then task.wait() end
	end
end

local function MM2VisualParserScanTables()
	if not getgc then return end
	pcall(function()
		local scanned = 0
		for _, object in ipairs(getgc(true)) do
			scanned = scanned + 1
			if type(object) == "table" then
				for tableKey, value in pairs(object) do
					local itemKey = type(tableKey) == "string"
						and MM2VisualParserResolveAlias(tableKey) or nil
					if itemKey and typeof(value) == "Instance" then
						MM2VisualParserRecord(itemKey, value, "getgc table")
					elseif itemKey and type(value) == "table" then
						for _, field in ipairs({"Model", "model", "Asset", "asset", "Instance", "instance"}) do
							local candidate = rawget(value, field)
							if typeof(candidate) == "Instance" then
								MM2VisualParserRecord(itemKey, candidate, "getgc table." .. field)
							end
						end
					end
				end
			end
			if scanned % 250 == 0 then task.wait() end
		end
	end)
end

function MM2VisualParser.Build(force)
	if MM2VisualParser.building or (MM2VisualParser.built and not force) then return end
	MM2VisualParser.building = true
	MM2VisualParser.aliases = {}
	MM2VisualParser.normalizedAliases = {}
	MM2VisualParser.weaponKeys = {}
	MM2VisualParser.models = {}
	MM2VisualParser.report = {}
	MM2VisualParserBuildAliases()
	for itemKey, snapshot in pairs(MM2VisualParser.snapshots) do
		if snapshot and snapshot.Parent == MM2TemplateCache and MM2VisualParserFirstPart(snapshot) then
			local source = snapshot:GetAttribute("MM2TemplateSource") or "captured real client model"
			MM2VisualParser.models[itemKey] = {
				instance = snapshot,
				source = source,
				score = Runtime.TemplateScore(itemKey,snapshot,source,MM2VisualParserRank(snapshot)),
			}
			MM2VisualParser.report[itemKey] = source .. " :: " .. snapshot:GetFullName()
		else
			MM2VisualParser.snapshots[itemKey] = nil
		end
	end

	local roots = {
		{instance = game:GetService("ReplicatedStorage"), name = "ReplicatedStorage"},
		{instance = workspace, name = "Workspace"},
		{instance = game:GetService("Lighting"), name = "Lighting"},
	}
	for _, root in ipairs(roots) do
		pcall(function() MM2VisualParserScanInstanceTree(root.instance, root.name) end)
	end

	pcall(function()
		if not getnilinstances then return end
		for _, instance in ipairs(getnilinstances()) do
			local itemKey = MM2VisualParser.FindKeyForInstance(instance)
			if itemKey then MM2VisualParserRecord(itemKey, instance, "getnilinstances") end
		end
	end)
	-- No getgc whole-heap scan during normal wardrobe use.

	MM2VisualParser.built = true
	MM2VisualParser.building = false
	local indexed = 0
	for _ in pairs(MM2VisualParser.models) do indexed = indexed + 1 end
	print(("[mm2run/mm2-parse] indexed %d renderable weapon models from the current client"):format(indexed))
end

function MM2VisualParser.StartWatching()
	if not Runtime.alive or #MM2VisualParser.watchConnections > 0 then return end
	MM2VisualParserBuildAliases()
	local pending, pendingCount, draining = {}, 0, false
	local function enqueue(instance, source)
		if not Runtime.alive or pending[instance] or pendingCount >= 256 then return end
		if not (instance:IsA("Model") or instance:IsA("Tool") or instance:IsA("BasePart")
			or instance:IsA("Accessory")) then return end
		if MM2VisualParserIsInsideCache(instance) or Runtime.IsPreviewInstance(instance) then return end
		pending[instance] = source
		pendingCount = pendingCount + 1
		if draining then return end
		draining = true
		task.defer(function()
			local batch = 0
			while Runtime.alive and pendingCount > 0 do
				local node, origin = next(pending)
				if not node then break end
				pending[node] = nil
				pendingCount = pendingCount - 1
				pcall(function()
					if node.Parent and not MM2VisualParserIsInsideCache(node) and not Runtime.IsPreviewInstance(node) then
						local key = MM2VisualParser.FindKeyForInstance(node)
						if key and Runtime.requestedModels[key] then MM2VisualParserRecord(key,node,origin) end
					end
				end)
				batch = batch + 1
				if batch % 24 == 0 then task.wait() end
			end
			table.clear(pending)
			pendingCount, draining = 0, false
		end)
	end
	for _, name in ipairs({"ReplicatedStorage","Workspace","Lighting"}) do
		local root = game:GetService(name)
		table.insert(MM2VisualParser.watchConnections, root.DescendantAdded:Connect(function(instance)
			enqueue(instance, name .. " live")
		end))
	end
end

function MM2VisualParser.Get(itemKey)
	if not Runtime.alive then return nil end
	Runtime.requestedModels[itemKey] = true
	MM2VisualParser.StartWatching()
	local entry = MM2VisualParser.models[itemKey]
	if entry and entry.instance and MM2VisualParserFirstPart(entry.instance) then
		return entry.instance, entry.source
	end
	MM2VisualParser.Build()
	entry = MM2VisualParser.models[itemKey]
	if entry and entry.instance and MM2VisualParserFirstPart(entry.instance) then
		return entry.instance, entry.source
	end
	return nil
end

function MM2VisualParser.Report(itemKey)
	MM2VisualParser.Build()
	local data = WeaponData[itemKey]
	local found = MM2VisualParser.report[itemKey] or "3D model not present in the local client cache"
	print(("[mm2run/mm2-parse] %s | type=%s | %s"):format(
		tostring(itemKey), tostring(data and data.ItemType), found))
	if type(data) == "table" then
		local fields = {}
		for field, value in pairs(data) do
			if type(value) == "string" or type(value) == "number" or type(value) == "boolean" then
				table.insert(fields, tostring(field) .. "=" .. tostring(value))
			end
		end
		table.sort(fields)
		print("[mm2run/mm2-parse] data " .. tostring(itemKey) .. " :: " .. table.concat(fields, " | "))
	end
	return found
end

-- Build an exact client-only weapon from the pinned MM2 mesh database.  This
-- covers the full Knife/Gun catalog represented by the data file, including
-- multi-part models and chroma/effect tags, without changing server inventory.
function MM2VisualParser.TryCreateFromStaticMeshData(itemKey)
	if not itemKey or itemKey == "" then return nil end
	local existing = MM2VisualParser.models[itemKey]
	if existing and existing.instance and existing.instance.Parent
		and MM2VisualParserFirstPart(existing.instance) then
		return existing.instance
	end

	MM2VisualParser.staticMeshAttempts = MM2VisualParser.staticMeshAttempts or {}
	local lastAttempt = MM2VisualParser.staticMeshAttempts[itemKey]
	if type(lastAttempt) == "number" and os.clock() - lastAttempt < 15 then return nil end
	MM2VisualParser.staticMeshAttempts[itemKey] = os.clock()

	local meshKey, row = MM2StaticMeshResolve(itemKey)
	if not meshKey or type(row) ~= "table" then
		print(("[mm2run/mesh-db] no matching 3D row for %s | %s"):format(
			tostring(itemKey), tostring(MM2StaticMeshState.status)))
		return nil
	end

	local buildOk, builtOrError = pcall(function()
		return MM2StaticMeshBuildTemplate(itemKey, meshKey, row)
	end)
	if not buildOk or not builtOrError then
		warn(("[mm2run/mesh-db] couldn't build %s from %s: %s"):format(
			tostring(itemKey), tostring(meshKey), tostring(buildOk and "empty model" or builtOrError)))
		return nil
	end

	local built = builtOrError
	local live = WeaponData[itemKey]
	pcall(function()
		built:SetAttribute("MM2WeaponKey", tostring(itemKey))
		built:SetAttribute("MM2MeshDataKey", tostring(meshKey))
		if type(live) == "table" and live.ItemType then
			built:SetAttribute("ItemType", tostring(live.ItemType))
		elseif type(row.Meta) == "table" and row.Meta.ItemType then
			built:SetAttribute("ItemType", tostring(row.Meta.ItemType))
		end
	end)

	MM2VisualParserRecord(itemKey, built, "pinned MM2 mesh database :: " .. tostring(meshKey))
	pcall(function() built:Destroy() end)

	local entry = MM2VisualParser.models[itemKey]
	if entry and entry.instance and entry.instance.Parent and MM2VisualParserFirstPart(entry.instance) then
		print(("[mm2run/mesh-db] built %s from exact row %s"):format(
			tostring(itemKey), tostring(meshKey)))
		return entry.instance
	end
	return nil
end

function MM2VisualParser.GetStaticMeshStatus()
	return MM2StaticMeshState.status
end
MM2VisualParser.StaticMeshState = MM2StaticMeshState

function MM2VisualParser.TryLoadExternalReplacement(itemKey)
	local attemptedAt = MM2VisualParser.externalModelAttempts[itemKey]
	if attemptedAt and (type(attemptedAt) ~= "number" or os.clock()-attemptedAt < 20) then return nil end
	MM2VisualParser.externalModelAttempts[itemKey] = os.clock()
	MM2VisualParserBuildAliases()

	local data = WeaponData[itemKey]
	local modelId = ExternalFakeWearResolveModelId(itemKey, data)
	if modelId then
		local ok, objects = pcall(function()
			return game:GetObjects("rbxassetid://" .. tostring(modelId))
		end)
		if ok and type(objects) == "table" then
			for _, object in ipairs(objects) do
				MM2VisualParserRecord(itemKey, object, "Creator Store fallback model " .. tostring(modelId))
			end
			local entry = MM2VisualParser.models[itemKey]
			if entry and entry.instance and MM2VisualParserFirstPart(entry.instance) then
				print(("[mm2run/fake-wear] loaded exact %s model %s"):format(
					tostring(itemKey), tostring(modelId)))
				if MM2VisualParser.snapshots[itemKey] then
					for _, object in ipairs(objects) do pcall(function() object:Destroy() end) end
				else
					for _, object in ipairs(objects) do table.insert(MM2VisualParser.externalObjects, object) end
				end
				return entry.instance
			end
			for _, object in ipairs(objects) do pcall(function() object:Destroy() end) end
			print(("[mm2run/fake-wear] model %s has no usable 3D parts for %s"):format(
				tostring(modelId), tostring(itemKey)))
		else
			print(("[mm2run/fake-wear] couldn't load exact model %s for %s"):format(
				tostring(modelId), tostring(itemKey)))
		end
	end

	-- One public pack can cover many older Godlies.  Nothing from the pack is
	-- parented or executed: only a matching renderable descendant is cloned into
	-- the local template cache, and all source objects are destroyed afterwards.
	for _, packId in ipairs(ExternalFakeWearPackIds) do
		local ok, objects = pcall(function()
			return game:GetObjects("rbxassetid://" .. tostring(packId))
		end)
		if ok and type(objects) == "table" then
			for _, object in ipairs(objects) do
				if MM2VisualParser.FindKeyForInstance(object) == itemKey then
					MM2VisualParserRecord(itemKey, object, "Creator Store MM2 pack " .. tostring(packId))
				end
				if not (MM2VisualParser.models[itemKey] and MM2VisualParser.models[itemKey].instance) then
					for _, desc in ipairs(object:GetDescendants()) do
						if MM2VisualParser.FindKeyForInstance(desc) == itemKey then
							MM2VisualParserRecord(itemKey, desc, "Creator Store MM2 pack " .. tostring(packId))
							if MM2VisualParser.models[itemKey] and MM2VisualParser.models[itemKey].instance then break end
						end
					end
				end
			end
			local entry = MM2VisualParser.models[itemKey]
			if entry and entry.instance and MM2VisualParserFirstPart(entry.instance) then
				if MM2VisualParser.snapshots[itemKey] then
					for _, object in ipairs(objects) do pcall(function() object:Destroy() end) end
				else
					for _, object in ipairs(objects) do table.insert(MM2VisualParser.externalObjects, object) end
				end
				print(("[mm2run/fake-wear] loaded %s from MM2 pack %s"):format(
					tostring(itemKey), tostring(packId)))
				return entry.instance
			end
			for _, object in ipairs(objects) do pcall(function() object:Destroy() end) end
		else
			print(("[mm2run/fake-wear] couldn't load MM2 pack %s"):format(tostring(packId)))
		end
	end

	return nil
end

-- Try only asset ids declared by MM2's live item row.  ModelID/AssetID are
-- preferred; ItemID remains a legacy fallback because older rows used it for
-- the insertable object while newer rows often use it only for an icon.
function MM2VisualParser.TryLoadItemAsset(itemKey)
	local attemptedAt = MM2VisualParser.assetAttempts[itemKey]
	if attemptedAt and (type(attemptedAt) ~= "number" or os.clock()-attemptedAt < 20) then return nil end
	MM2VisualParser.assetAttempts[itemKey] = os.clock()

	local data = WeaponData[itemKey]
	if type(data) ~= "table" then return nil end
	local assetIds, seenIds = {}, {}
	for _, field in ipairs({"ModelID", "ModelId", "AssetID", "AssetId", "ItemID"}) do
		local rawId = data[field]
		local itemId = rawId and tonumber(string.match(tostring(rawId), "%d+")) or nil
		if itemId and itemId > 0 and not seenIds[itemId] then
			seenIds[itemId] = true
			table.insert(assetIds, itemId)
		end
	end
	if #assetIds == 0 then return nil end

	for _, itemId in ipairs(assetIds) do
		local ok, objects = pcall(function()
			return game:GetObjects("rbxassetid://" .. tostring(itemId))
		end)
		if ok and type(objects) == "table" then
			local loadedClasses = {}
			for _, object in ipairs(objects) do
				table.insert(loadedClasses, object.ClassName)
				if MM2VisualParserFirstPart(object) then
					MM2VisualParserRecord(itemKey, object, "MM2-declared asset " .. tostring(itemId))
					local entry = MM2VisualParser.models[itemKey]
					if entry and entry.instance then
						print(("[mm2run/mm2-parse] loaded %s from MM2 asset %s as %s"):format(
							tostring(itemKey), tostring(itemId), entry.instance.ClassName))
						return entry.instance
					end
				end
			end
			print(("[mm2run/mm2-parse] asset %s for %s has no 3D model (%s)"):format(
				tostring(itemId), tostring(itemKey), table.concat(loadedClasses, ", ")))
		else
			print(("[mm2run/mm2-parse] couldn't load MM2 asset %s for %s"):format(
				tostring(itemId), tostring(itemKey)))
		end
	end
	return nil
end

local function MM2VisualParserFindDataField(root, wanted, depth, seen)
	if type(root) ~= "table" or depth > 4 then return nil end
	seen = seen or {}
	if seen[root] then return nil end
	seen[root] = true
	for field, value in pairs(root) do
		if wanted[string.lower(tostring(field))] and value ~= nil then return value end
	end
	for _, value in pairs(root) do
		if type(value) == "table" then
			local found = MM2VisualParserFindDataField(value, wanted, depth + 1, seen)
			if found ~= nil then return found end
		end
	end
	return nil
end

local function MM2VisualParserAssetUri(value)
	if value == nil then return nil end
	local id = string.match(tostring(value), "%d+")
	return id and ("rbxassetid://" .. id) or nil
end

-- Some MM2 builds expose the original MeshId/TextureId directly instead of a
-- parent model.  Reconstructing that declared mesh is still the real skin; no
-- replacement geometry and no server request are involved.
function MM2VisualParser.TryCreateFromWeaponData(itemKey)
	local attemptedAt = MM2VisualParser.dataMeshAttempts[itemKey]
	if attemptedAt and (type(attemptedAt) ~= "number" or os.clock()-attemptedAt < 20) then return nil end
	MM2VisualParser.dataMeshAttempts[itemKey] = os.clock()
	local data = WeaponData[itemKey]
	if type(data) ~= "table" then return nil end

	local meshValue = MM2VisualParserFindDataField(data, {
		meshid = true, mesh_id = true, meshassetid = true, mesh = true,
	}, 1)
	local meshUri = MM2VisualParserAssetUri(meshValue)
	if not meshUri then return nil end
	local textureValue = MM2VisualParserFindDataField(data, {
		textureid = true, texture_id = true, textureassetid = true, texture = true,
	}, 1)
	local scaleValue = MM2VisualParserFindDataField(data, {
		meshscale = true, mesh_scale = true, scale = true,
	}, 1)

	if Runtime.RepairTarget(itemKey) and scaleValue == nil then return nil end
	local model = Instance.new("Model")
	model.Name = tostring(itemKey)
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(1, 1, 1)
	handle.Anchored = true
	handle.CanCollide = false
	handle.CanTouch = false
	handle.CanQuery = false
	handle.Parent = model
	model.PrimaryPart = handle
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.FileMesh
	local ok = pcall(function()
		mesh.MeshId = meshUri
		local textureUri = MM2VisualParserAssetUri(textureValue)
		if textureUri then mesh.TextureId = textureUri end
		if typeof(scaleValue) == "Vector3" then
			mesh.Scale = scaleValue
		elseif tonumber(scaleValue) then
			local scalar = tonumber(scaleValue)
			mesh.Scale = Vector3.new(scalar, scalar, scalar)
		end
	end)
	if not ok then
		model:Destroy()
		return nil
	end
	mesh.Parent = handle
	MM2VisualParserRecord(itemKey, model, "MM2 WeaponData MeshId")
	model:Destroy()
	local entry = MM2VisualParser.models[itemKey]
	return entry and entry.instance or nil
end

local MM2RendererFactoryNames = {
	"GetWeaponModel", "GetItemModel", "CreateWeaponModel", "CreateItemModel",
	"CreateWeapon", "CreateItem", "BuildWeapon", "BuildItem", "LoadWeapon",
	"LoadItem", "GetModel", "GetWeapon",
}

local function MM2VisualParserRecordFactoryResult(itemKey, value, source)
	if typeof(value) == "Instance" then
		MM2VisualParserRecord(itemKey, value, source)
		return MM2VisualParser.models[itemKey] and MM2VisualParser.models[itemKey].instance
	end
	if type(value) == "table" then
		for _, field in ipairs({"Model", "model", "Asset", "asset", "Instance", "instance"}) do
			local candidate = rawget(value, field)
			if typeof(candidate) == "Instance" then
				MM2VisualParserRecord(itemKey, candidate, source .. "." .. field)
				return MM2VisualParser.models[itemKey] and MM2VisualParser.models[itemKey].instance
			end
		end
	end
	return nil
end

-- Weapon models which are absent from the instance tree can still be created
-- by an already-loaded client renderer.  Only cached ModuleScripts are used;
-- no server remotes are fired by this probe.
function MM2VisualParser.TryCreateFromLoadedRenderer(itemKey)
	if not getloadedmodules then return nil end
	if MM2VisualParser.rendererAttempts[itemKey] then return nil end
	MM2VisualParser.rendererAttempts[itemKey] = true
	local data = WeaponData[itemKey]
	local attempted = 0

	for _, module in ipairs(getloadedmodules()) do
		local moduleName = string.lower(module.Name)
		local relevant = string.find(moduleName, "item", 1, true)
			or string.find(moduleName, "weapon", 1, true)
			or string.find(moduleName, "knife", 1, true)
			or string.find(moduleName, "gun", 1, true)
		if relevant then
			local ok, exported = pcall(require, module)
			if ok and type(exported) == "table" then
				for _, factoryName in ipairs(MM2RendererFactoryNames) do
					local factory = rawget(exported, factoryName)
					if type(factory) == "function" then
						attempted = attempted + 1
						local success, result = pcall(factory, itemKey)
						local model = success and MM2VisualParserRecordFactoryResult(
							itemKey, result, module:GetFullName() .. "." .. factoryName) or nil
						if not model then
							success, result = pcall(factory, exported, itemKey)
							model = success and MM2VisualParserRecordFactoryResult(
								itemKey, result, module:GetFullName() .. "." .. factoryName .. "(self)") or nil
						end
						if not model and data then
							success, result = pcall(factory, data)
							model = success and MM2VisualParserRecordFactoryResult(
								itemKey, result, module:GetFullName() .. "." .. factoryName .. "(data)") or nil
						end
						if model then
							print(("[mm2run/mm2-parse] created %s via %s"):format(itemKey, module:GetFullName() .. "." .. factoryName))
							return model
						end
					end
				end
			end
		end
	end
	print(("[mm2run/mm2-parse] no local renderer factory created %s (%d factories checked)"):format(itemKey, attempted))
	return nil
end

_G.MM2VisualParser = MM2VisualParser
print("[Zoy0m/K1borg] Models load on demand")

-- Remove a previous wardrobe controller cleanly when the script is re-executed.
pcall(function()
	local previous = rawget(_G, "MM2FakeWearController")
	if type(previous) == "table" and type(previous.ClearAll) == "function" then
		previous.ClearAll()
	end
end)

-- One independent session is kept per player.  Knife/Gun choices, anchors,
-- hidden originals and retry timers are never shared between players.
local FakeWear = {
	sessions = {},
	connection = nil,
	maintenanceRunning = false,
	loopGeneration = 0,
	refreshInterval = 0.5,
	displayRoot = nil,
	displayRootCheckedAt = 0,
	staticRetryDone = {},
}

local FakeWearReplicatedStorage = game:GetService("ReplicatedStorage")
local FakeWearRunService = game:GetService("RunService")

local function FakeWearPlayerKey(player)
	if not player then return nil end
	local userId = nil
	pcall(function() userId = tonumber(player.UserId) end)
	if userId and userId ~= 0 then return "u" .. tostring(userId) end
	return "n" .. string.lower(tostring(player.Name or "unknown"))
end

local function FakeWearSafeName(value)
	local safe = string.gsub(tostring(value or "unknown"), "[^%w_]", "_")
	return safe ~= "" and safe or "unknown"
end

local function FakeWearNameMatches(value, wanted)
	if not value or not wanted then return false end
	return string.lower(tostring(value)) == string.lower(tostring(wanted))
end

local function FakeWearFirstPart(root)
	if not root then return nil end
	if root:IsA("BasePart") then return root end

	local handle = root:FindFirstChild("Handle", true)
	if handle and handle:IsA("BasePart") then return handle end
	if root:IsA("Model") and root.PrimaryPart then return root.PrimaryPart end

	for _, desc in ipairs(root:GetDescendants()) do
		if desc:IsA("BasePart") then return desc end
	end
	return nil
end

local function FakeWearWeaponCandidate(instance, weaponClass)
	if not instance then return false, nil end
	local itemKey = MM2VisualParser.FindKeyForInstance(instance)
	local itemData = itemKey and WeaponData[itemKey] or nil
	if type(itemData) == "table" and itemData.ItemType == weaponClass then
		return true, itemKey
	end
	local name = string.lower(tostring(instance.Name or ""))
	local className = string.lower(tostring(weaponClass or ""))
	return string.find(name, className, 1, true) ~= nil
		or string.find(name, "weapon", 1, true) ~= nil, nil
end

local function FakeWearIsLocalDisplay(instance)
	local cursor = instance
	for _ = 1, 10 do
		if not cursor or cursor == workspace then break end
		if string.find(cursor.Name, "__LocalFakeWear_", 1, true) == 1 then return true end
		cursor = cursor.Parent
	end
	return false
end

-- Only explicit ownership flags count as proof.  A selected radio skin, a
-- gamepass asset id or a generic Radio object exists even for non-owners.
local FakeWearRadioFlagNames = {
	hasradio = true,
	ownsradio = true,
	radioowned = true,
	hasradiogamepass = true,
	ownsradiogamepass = true,
	hasboombox = true,
	ownsboombox = true,
	boomboxowned = true,
}

local function FakeWearCompactName(value)
	return string.gsub(string.lower(tostring(value or "")), "[^%w]", "")
end

local function FakeWearLooksLikeRadioName(value)
	local compact = FakeWearCompactName(value)
	return string.find(compact, "radio", 1, true) ~= nil
		or string.find(compact, "boombox", 1, true) ~= nil
		or string.find(compact, "stereo", 1, true) ~= nil
end

local function FakeWearRadioBoolean(value)
	-- Three states: true, false, or nil (not evidence).  In particular,
	-- "Default", a model Instance and a nonzero asset id are NOT true.
	local kind = typeof(value)
	if kind == "boolean" then return value end
	if kind == "number" then
		if value == 1 then return true end
		if value == 0 then return false end
	elseif kind == "string" then
		local compact = FakeWearCompactName(value)
		if compact == "true" or compact == "1" then return true end
		if compact == "false" or compact == "0" then return false end
	end
	return nil
end

local function FakeWearVisiblePart(root)
	if typeof(root) ~= "Instance" then return nil end
	local function isVisible(part)
		if not part or not part:IsA("BasePart") then return false end
		local transparency, localTransparency = 0, 0
		pcall(function() transparency = tonumber(part.Transparency) or 0 end)
		pcall(function() localTransparency = tonumber(part.LocalTransparencyModifier) or 0 end)
		return transparency < 0.98 and localTransparency < 0.98
	end
	if root:IsA("BasePart") and isVisible(root) then return root end
	for _, desc in ipairs(root:GetDescendants()) do
		if desc:IsA("BasePart") and isVisible(desc) then return desc end
	end
	return nil
end

local function FakeWearReadRadioFlag(root, deep)
	if typeof(root) ~= "Instance" then return nil, nil end
	local knownFalse
	local function read(name, value, container)
		local compact = FakeWearCompactName(name)
		local recognized = FakeWearRadioFlagNames[compact]
		if not recognized and (compact == "radio" or compact == "boombox"
			or compact == "radiogamepass") then
			-- The ambiguous Radio key is accepted only as an actual boolean
			-- inside an explicitly named gamepass-ownership container.
			local parentName = FakeWearCompactName(container and container.Name)
			recognized = typeof(value) == "boolean"
				and (string.find(parentName, "gamepass", 1, true) ~= nil
					or parentName == "passes" or parentName == "ownedpasses")
		end
		if recognized then return FakeWearRadioBoolean(value) end
		return nil
	end
	local function attributes(container)
		local ok, values = pcall(function() return container:GetAttributes() end)
		if ok and type(values) == "table" then
			for name, value in pairs(values) do
				local state = read(name, value, container)
				local evidence = container:GetFullName() .. ".attribute(" .. tostring(name) .. ")"
				if state == true then return true, evidence end
				if state == false then knownFalse = knownFalse or evidence end
			end
		end
	end
	local found, evidence = attributes(root)
	if found then return true, evidence end
	for _, desc in ipairs(deep and root:GetDescendants() or root:GetChildren()) do
		if desc:IsA("ValueBase") and not desc:IsA("ObjectValue") then
			local ok, value = pcall(function() return desc.Value end)
			local state
			if ok then state = read(desc.Name, value, desc.Parent) end
			if state == true then return true, desc:GetFullName() end
			if state == false then knownFalse = knownFalse or desc:GetFullName() end
		elseif deep and (desc:IsA("Folder") or desc:IsA("Configuration")) then
			found, evidence = attributes(desc)
			if found then return true, evidence end
		end
	end
	if knownFalse then return false, knownFalse end
	return nil, nil
end

local function FakeWearDetectVisibleRadio(session)
	if not session then return false, "no session" end
	if session.radioOverride ~= nil then
		return session.radioOverride == true, "manual override"
	end
	local player = session.player
	local character = player and player.Character
	if not player or not character then return false, "no character" end

	local state, evidence = FakeWearReadRadioFlag(player, false)
	if state ~= nil then return state, evidence end
	for _, child in ipairs(player:GetChildren()) do
		local compact = FakeWearCompactName(child.Name)
		local likelyData = string.find(compact, "data", 1, true)
			or string.find(compact, "profile", 1, true)
			or string.find(compact, "gamepass", 1, true)
			or string.find(compact, "passes", 1, true)
		if likelyData and (child:IsA("Folder") or child:IsA("Configuration")) then
			state, evidence = FakeWearReadRadioFlag(child, true)
			if state ~= nil then return state, evidence end
		end
	end
	state, evidence = FakeWearReadRadioFlag(character, true)
	if state ~= nil then return state, evidence end

	-- No ownership flag: only an actually rendered radio attached near this
	-- character's back is evidence.  Do not infer ownership from Backpack,
	-- inventory/config entries, previews, or arbitrary ObjectValues.
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
		or character:FindFirstChild("LowerTorso") or character:FindFirstChild("HumanoidRootPart")
	if not torso or not torso:IsA("BasePart") then return false, "no ownership evidence" end
	local function renderedRadio(root)
		if typeof(root) ~= "Instance" or not root:IsDescendantOf(workspace)
			or FakeWearIsLocalDisplay(root) then return false end
		local part = FakeWearVisiblePart(root)
		if not part then return false end
		local relative = torso.CFrame:PointToObjectSpace(part.Position)
		return relative.Magnitude < 4 and relative.Z > torso.Size.Z * 0.15
			and math.abs(relative.X) < torso.Size.X * 0.65 + 0.3
	end
	for _, desc in ipairs(character:GetDescendants()) do
		local compact = FakeWearCompactName(desc.Name)
		if desc:IsA("ObjectValue") and (compact == "displayrefradio"
			or compact == "displayrefboombox" or compact == "radiodisplayref") then
			if renderedRadio(desc.Value) then return true, desc:GetFullName() .. " (rendered)" end
		elseif (desc:IsA("Accessory") or desc:IsA("Model") or desc:IsA("Tool"))
			and FakeWearLooksLikeRadioName(desc.Name) and renderedRadio(desc) then
			return true, desc:GetFullName() .. " (rendered)"
		end
	end
	return false, "no ownership or rendered-radio evidence"
end

local function FakeWearGetRadioState(session, force)
	if not session then return false, "no session" end
	local now = os.clock()
	if not force and session.hasRadio ~= nil
		and now - (session.radioCheckedAt or 0) < 2 then
		return session.hasRadio, session.radioEvidence
	end

	local previous = session.hasRadio
	local detected, evidence = FakeWearDetectVisibleRadio(session)
	session.radioCheckedAt = now
	session.hasRadio = detected == true
	session.radioEvidence = evidence
	if previous == nil or previous ~= session.hasRadio then
		session.radioRevision = (session.radioRevision or 0) + 1
		if session.worldWeapons then session.worldWeapons.Knife = nil end
		if session.worldSearchAt then session.worldSearchAt["Knife:displays"] = nil end
		if previous ~= nil or session.hasRadio then
			print(("[mm2run/fake-wear/radio] %s radio=%s (%s)"):format(
				tostring(session.targetName), tostring(session.hasRadio), tostring(evidence)))
		end
	end
	return session.hasRadio, session.radioEvidence
end

-- Holstered knives have two explicit mounts, never an interpolated left/back
-- point inside the torso.  Negative X is the avatar's left; positive Z is back.
local function FakeWearNativeKnifeRotation(session, torso, side, candidate, source)
	local character = session and session.player and session.player.Character
	if not character or not candidate or not candidate.Parent
		or FakeWearIsLocalDisplay(candidate) then return nil end
	-- A proximity match in WeaponDisplays can belong to somebody else.
	-- Only an exact DisplayRef or this character's own model is authoritative.
	if source ~= "display-ref" and not candidate:IsDescendantOf(character) then return nil end
	local part = (candidate:IsA("Model") and candidate.PrimaryPart) or FakeWearFirstPart(candidate)
	if not part then return nil end
	local relative = torso.CFrame:ToObjectSpace(part.CFrame)
	local position, up = relative.Position, relative.UpVector
	if position.Magnitude > 4.5 then return nil end
	-- Reject upright/transitional poses and mounts on the wrong surface.
	-- Otherwise reuse the game's real diagonal, instead of inventing a new one.
	if up.Y > -0.15 or up.Y < -0.93 then return nil end
	if side then
		if position.X > -torso.Size.X * 0.3 or math.abs(position.Z) > torso.Size.Z + 0.6
			or math.abs(up.X) > 0.35 or math.abs(up.Z) < 0.25 then return nil end
	else
		if position.Z < torso.Size.Z * 0.2 or math.abs(position.X) > torso.Size.X * 0.6
			or math.abs(up.Z) > 0.35 or math.abs(up.X) < 0.25 then return nil end
	end
	return relative - position
end

local function FakeWearKnifeBodyAnchor(session, candidate, source)
	local player = session and session.player
	local character = player and player.Character
	if not character then return nil end
	local hasRadio = FakeWearGetRadioState(session)
	local names = hasRadio
		and {"LowerTorso", "Torso", "UpperTorso", "HumanoidRootPart"}
		or {"UpperTorso", "Torso", "LowerTorso", "HumanoidRootPart"}
	local torso
	for _, name in ipairs(names) do
		local part = character:FindFirstChild(name)
		if part and part:IsA("BasePart") then torso = part break end
	end
	if not torso then return nil end

	local size = torso.Size
	local gap = 0.12
	local revision = tostring(session.radioRevision or 0)
	if hasRadio then
		local halfWidth = size.X * 0.5
		local upper = character:FindFirstChild("UpperTorso")
		if upper and upper:IsA("BasePart") then
			halfWidth = math.max(halfWidth, upper.Size.X * 0.5)
		end
		local y = -math.min(0.6, size.Y * 0.32)
		local hip = torso:FindFirstChild("LeftHipRigAttachment")
		if hip and hip:IsA("Attachment") then
			-- A hip attachment is inside the pelvis on many R15 bodies.  Only
			-- reuse its height, NOT its inset X/Z coordinates.
			y = hip.Position.Y - 0.32
		elseif torso.Name == "UpperTorso" then
			y = -(size.Y * 0.5 + 0.2)
		end
		local native = FakeWearNativeKnifeRotation(session, torso, true, candidate, source)
		-- In the MM2 skin frame +Y points toward the blade.  The old -10-degree
		-- roll left the blade UP and the handle DOWN (the reported screenshot).
		-- 125 degrees points the blade diagonally DOWN and BACK at the left hip,
		-- with the handle up/front, like the normal Christmas-tree knife mount.
		local rotation = native or CFrame.Angles(0, math.rad(90), math.rad(125))
		local offset = CFrame.new(-halfWidth - gap, y, 0) * rotation
		return torso, true, offset,
			"body:knife-side:" .. revision .. (native and ":native" or ":fallback"), nil
	end

	local y, backZ = 0, size.Z * 0.5
	local back = torso:FindFirstChild("BodyBackAttachment")
	if back and back:IsA("Attachment") then
		y = back.Position.Y
		backZ = math.max(backZ, back.Position.Z)
	end
	-- A trusted live back display is followed directly by the resolver below.
	-- This is ONLY the no-display fallback: blade up/left, handle down/right,
	-- like the original back knife, rather than the inverted side-holster pose.
	local offset = CFrame.new(0, y, backZ + 0.035) * CFrame.Angles(0, 0, math.rad(45))
	return torso, true, offset, "body:knife-back:" .. revision .. ":fallback", nil
end

local function FakeWearKnifeInHand(session, candidate)
	local character = session and session.player and session.player.Character
	if not character or not candidate then return false end
	local cursor = candidate
	while cursor and cursor ~= character and cursor ~= workspace do
		if cursor:IsA("Tool") and cursor.Parent == character then return true end
		cursor = cursor.Parent
	end

	-- Some renderers use a Model welded to the hand instead of a Tool.
	local function belongs(part)
		return part and (part == candidate or part:IsDescendantOf(candidate))
	end
	local function isGrip(joint, hand)
		if not (joint:IsA("JointInstance") or joint:IsA("WeldConstraint")) then return false end
		return (joint.Part0 == hand and belongs(joint.Part1))
			or (joint.Part1 == hand and belongs(joint.Part0))
	end
	for _, name in ipairs({"RightHand", "Right Arm", "RightLowerArm", "RightUpperArm"}) do
		local hand = character:FindFirstChild(name)
		if hand and hand:IsA("BasePart") then
			for _, joint in ipairs(hand:GetDescendants()) do
				if isGrip(joint, hand) then return true end
			end
			for _, joint in ipairs(candidate:GetDescendants()) do
				if isGrip(joint, hand) then return true end
			end
		end
	end
	return false
end

local function FakeWearNativeBackKnifeAnchor(session, candidate, source)
	local character = session and session.player and session.player.Character
	if not character or not candidate or not candidate.Parent
		or FakeWearIsLocalDisplay(candidate) then return nil end
	-- Never borrow another player's nearby WeaponDisplays pose.
	if source ~= "display-ref" and not candidate:IsDescendantOf(character) then return nil end
	local part = (candidate:IsA("Model") and candidate.PrimaryPart) or FakeWearFirstPart(candidate)
	if not part or not part:IsDescendantOf(workspace) then return nil end
	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
		or character:FindFirstChild("LowerTorso") or character:FindFirstChild("HumanoidRootPart")
	if not torso or not torso:IsA("BasePart") then return nil end
	if (part.Position - torso.Position).Magnitude > 4.5 then return nil end
	-- Trust the original renderer's FULL frame.  Do not reject a blade-up
	-- original, strip its translation, or infer orientation from UpVector.
	-- Following this part each render frame also preserves the live animation.
	return part
end

-- v11: a gun's origin is NOT its belt mount.  The supplied native scan uses
-- LowerTorso.GunBelt == GunDisplay.CustomAttachment/Attachment in world space.
-- Different skins have different attachment translations AND rotations.
-- Thus: skinRootWorld = beltWorld * skinRootToMount:Inverse().
local FakeWearGun = {}

function FakeWearGun.Root(model)
	if not model then return nil end
	if model:IsA("BasePart") then return model end
	if model:IsA("Model") and model.PrimaryPart then return model.PrimaryPart end
	local display = model:FindFirstChild("GunDisplay")
	if display and display:IsA("BasePart") then return display end
	return FakeWearFirstPart(model)
end

-- Mount-only fallback from the user's 2026-09-05 native scan.  Indexed by
-- ROOT mesh asset, then gated by captured texture/size/mesh scale below.
-- Live/template attachments win.  These are weapon-local frames, never the
-- scanned avatar's world position, body scale or animation Motor6D.Transform.
FakeWearGun.ScannedMounts = {
	["15374602183"] = CFrame.new(0.129903, 0.000002, 0.075002, 1, 0, 0, 0, 0.707134, 0.707079, 0, -0.707079, 0.707134),
	["4730813852"] = CFrame.new(0, -0.186602, 0.123206, 1, 0, 0, 0, 0.173624, 0.984812, 0, -0.984812, 0.173624),
	["104658283027428"] = CFrame.new(0, 0, 0.089909, 1, 0, 0, 0, 0.642763, 0.766065, 0, -0.766065, 0.642763),
	["135790480817772"] = CFrame.new(0, -0.2, 0.089909, 1, 0, 0, 0, 0.642763, 0.766065, 0, -0.766065, 0.642763),
	["18280999342"] = CFrame.new(0, -0.2, 0.089909, 1, 0, 0, 0, 0.642763, 0.766065, 0, -0.766065, 0.642763),
	["11868991644"] = CFrame.new(0.129903, 0.000002, 0.075002, 0.000021, -0.5, -0.866025, 1, -0.00004, 0.000047, -0.000059, -0.866025, 0.5),
	["77235373292363"] = CFrame.new(0, -0.2, 0.089909, 1, 0, 0, 0, 0.642763, 0.766065, 0, -0.766065, 0.642763),
	["6125828567"] = CFrame.new(),
	["95356090"] = CFrame.new(0.150001, 0.038351, 0.333212, 1, 0, 0, 0, 0, 1, 0, -1, 0),
	["6125843704"] = CFrame.new(),
	["8310911339"] = CFrame.new(),
	["92656610"] = CFrame.new(0.15, 0.054904, 0.204904, 1, 0, 0, 0, 0.173624, 0.984812, 0, -0.984812, 0.173624),
	["130099641"] = CFrame.new(),
	["118269783"] = CFrame.new(0.150001, -0.243558, 0.230608, 1, 0, 0, 0, 0, 1, 0, -1, 0),
}

-- Captured appearances are inserted below.  A mesh ID alone is NOT a skin:
-- trophy variants, chromas and Lugercane can share meshes but use other mounts.
FakeWearGun.ScannedAppearances = {
	["15374602183"] = {
		{texture = 15409041564, size = Vector3.new(0.269705, 1.258154, 4.208714)},
	},
	["4730813852"] = {
		{texture = 4728487789, size = Vector3.new(0.397598, 1.620075, 1.963919)},
		{texture = 4728494788, size = Vector3.new(0.397598, 1.620075, 1.963919)},
	},
	["104658283027428"] = {
		{texture = nil, size = Vector3.new(0.409933, 1.366315, 1.90858)},
	},
	["135790480817772"] = {
		{texture = nil, size = Vector3.new(0.448529, 1.344432, 1.899486)},
	},
	["18280999342"] = {
		{texture = 18281003313, size = Vector3.new(0.447782, 1.3652, 1.999997)},
	},
	["11868991644"] = {
		{texture = 11869075814, size = Vector3.new(2.469394, 0.752634, 2.738354)},
	},
	["77235373292363"] = {
		{texture = 131115493735176, size = Vector3.new(0.436705, 1.488829, 2.149369)},
	},
	["6125828567"] = {
		{texture = 6120563948, size = Vector3.new(0.443201, 1.92998, 1.02381)},
	},
	["95356090"] = {
		{texture = 2674981863, size = Vector3.new(0.51, 1.180002, 1.349997), scale = Vector3.new(1.8, 1.8, 1.8), offset = Vector3.new(0, 0, 0)},
		{texture = 4535479829, size = Vector3.new(0.51, 1.180002, 1.349997), scale = Vector3.new(1.8, 1.8, 1.8), offset = Vector3.new(0, 0, 0)},
	},
	["6125843704"] = {
		{texture = 6125843755, size = Vector3.new(0.751499, 1.799049, 1.175335)},
	},
	["8310911339"] = {
		{texture = 8293539377, size = Vector3.new(0.469, 2.539, 1.1515)},
		{texture = 8320249073, size = Vector3.new(0.469, 2.539, 1.151), scale = Vector3.new(1, 1, 1), offset = Vector3.new(0, 0, 0)},
	},
	["92656610"] = {
		{texture = 386269992, size = Vector3.new(0.2, 1, 1.9), scale = Vector3.new(0.4, 0.45, 0.5), offset = Vector3.new(0, 0, 0)},
	},
	["130099641"] = {
		{texture = 209727730, size = Vector3.new(0.38, 1.340001, 1.880002), scale = Vector3.new(0.5, 0.5, 0.5), offset = Vector3.new(0, 0, 0)},
	},
	["118269783"] = {
		{texture = 203858007, size = Vector3.new(0.2, 1.03, 1.83), scale = Vector3.new(0.3, 0.43, 0.4), offset = Vector3.new(0, 0, 0)},
	},
}

function FakeWearGun.SameVector(a, b)
	return a ~= nil and b ~= nil and math.abs(a.X - b.X) < 0.001
		and math.abs(a.Y - b.Y) < 0.001 and math.abs(a.Z - b.Z) < 0.001
end

function FakeWearGun.MountOffset(model, root)
	root = root or FakeWearGun.Root(model)
	if not root then return nil, "no-root" end
	local key = model:GetAttribute("MM2RealWeaponTemplate") or model:GetAttribute("MM2WeaponKey")
	local data = key and WeaponData[key]
	local beach = data and (data.ItemName == "Sands" or data.ItemName == "Beachy")
	if beach and not root:FindFirstChild("CustomAttachment") then return nil, "unverified-beach-mount" end
	-- Never choose Forward, Up, muzzle, particle or beam attachments.
	for _, name in ipairs({"CustomAttachment", "Attachment"}) do
		local attachment = root:FindFirstChild(name)
		if attachment and attachment:IsA("Attachment") then
			return attachment.CFrame, "template:" .. name
		end
	end
	for _, name in ipairs({"CustomAttachment", "Attachment"}) do
		local attachment = model:FindFirstChild(name, true)
		if attachment and attachment:IsA("Attachment")
			and attachment.Parent and attachment.Parent:IsA("BasePart") then
			return root.CFrame:ToObjectSpace(attachment.Parent.CFrame)
				* attachment.CFrame, "template:nested-" .. name
		end
	end
	local meshId, textureId
	if root:IsA("MeshPart") then meshId, textureId = root.MeshId, root.TextureID end
	local mesh = root:FindFirstChildOfClass("SpecialMesh")
	if mesh then meshId, textureId = mesh.MeshId, mesh.TextureId end
	local assetId = MM2StaticMeshAssetId(meshId)
	local texture = MM2StaticMeshAssetId(textureId)
	for _, appearance in ipairs(assetId and FakeWearGun.ScannedAppearances[tostring(assetId)] or {}) do
		local meshMatches = (mesh ~= nil) == (appearance.scale ~= nil)
		if meshMatches and mesh then
			meshMatches = FakeWearGun.SameVector(mesh.Scale, appearance.scale)
				and FakeWearGun.SameVector(mesh.Offset, appearance.offset)
		end
		if meshMatches and texture == appearance.texture
			and FakeWearGun.SameVector(root.Size, appearance.size) then
			return FakeWearGun.ScannedMounts[tostring(assetId)], "scan:exact-appearance"
		end
	end
	return nil, "missing-mount"
end

function FakeWearGun.Trusted(session, candidate, source)
	local character = session and session.player and session.player.Character
	if not character or not candidate or not candidate.Parent
		or FakeWearIsLocalDisplay(candidate) then return false end
	if candidate:IsDescendantOf(character) then return true end
	-- Recheck the actual reference even for a cached object: source text or
	-- proximity alone is not proof that this gun belongs to this player.
	local ref = character:FindFirstChild("DisplayRefGun", true)
	return ref ~= nil and ref:IsA("ObjectValue") and ref.Value == candidate
end

function FakeWearGun.BodyAnchor(session, candidate)
	local character = session and session.player and session.player.Character
	if not character then return nil end
	for _, name in ipairs({"LowerTorso", "Torso", "UpperTorso"}) do
		local torso = character:FindFirstChild(name)
		if torso and torso:IsA("BasePart") then
			local belt = torso:FindFirstChild("GunBelt")
			if belt and belt:IsA("Attachment") then
				return torso, true, belt.CFrame, "gun-belt", candidate
			end
		end
	end
	-- Older renderers can expose the owned gun but not the named body mount.
	-- Recover beltWorld from ITS attachment, not from its center.
	if candidate then
		local root = FakeWearGun.Root(candidate)
		local mount = FakeWearGun.MountOffset(candidate, root)
		if root and root:IsDescendantOf(workspace) and mount then
			return root, false, mount, "gun-belt-proxy", candidate
		end
	end
	-- Last resort only: outside the RIGHT hip, never on a left arm.  This
	-- heuristic is for absent native mounts, not an exact scanned-avatar pose.
	local torso = character:FindFirstChild("LowerTorso") or character:FindFirstChild("Torso")
		or character:FindFirstChild("UpperTorso") or character:FindFirstChild("HumanoidRootPart")
	if torso and torso:IsA("BasePart") then
		local halfWidth = torso.Size.X * 0.5
		local upper = character:FindFirstChild("UpperTorso")
		if upper and upper:IsA("BasePart") then halfWidth = math.max(halfWidth, upper.Size.X * 0.5) end
		local y = torso.Name == "LowerTorso" and -torso.Size.Y * 0.5 - 0.1
			or -torso.Size.Y * 0.35
		local belt = CFrame.new(halfWidth + 0.25, y, 0) * CFrame.Angles(math.rad(160), 0, 0)
		return torso, true, belt, "gun-belt-fallback", candidate
	end
	return nil
end

function FakeWearGun.PlacementOffset(mount, skinMount)
	return mount * skinMount:Inverse()
end

local function FakeWearResolveWeaponAnchor(session, weaponClass, candidate, source)
	if not candidate then return nil end
	if weaponClass == "Gun" then
		if not FakeWearGun.Trusted(session, candidate, source) then return FakeWearGun.BodyAnchor(session) end
		if FakeWearKnifeInHand(session, candidate) then
			-- Keep an actually drawn weapon in the hand, not at the belt.
			-- The supplied scan covers holsters only, so do not substitute a
			-- holster CustomAttachment for a Tool's hand grip.
			return FakeWearGun.Root(candidate), false, CFrame.new(), "gun-in-hand", candidate
		end
		return FakeWearGun.BodyAnchor(session, candidate)
	end
	if weaponClass == "Knife" and not FakeWearKnifeInHand(session, candidate) then
		-- Сначала ВСЕГДА пытаемся использовать оригинальное положение ножа.
		-- Если оригинал висит на боку (радио), скрипт возьмет его позицию.
		-- Если оригинал висит на спине, скрипт возьмет его позицию.
		local nativePart = FakeWearNativeBackKnifeAnchor(session, candidate, source)
		if nativePart then
			return nativePart, false, CFrame.new(), "knife-native-back", candidate
		end
		
		-- Если оригинальный нож не найден (например, игрок умер или нож скрыт),
		-- включается запасной вариант с определением стороны/спины.
		local anchor, bodyAnchor, offset, mode = FakeWearKnifeBodyAnchor(session, candidate, source)
		if anchor then return anchor, bodyAnchor, offset, mode, candidate end
	end
	return candidate, false, CFrame.new(), source or "weapon", candidate
end

local function FakeWearBodyAnchor(session, weaponClass)
	local player = session and session.player
	local character = player and player.Character
	if not character then return nil end
	if weaponClass == "Knife" then
		return FakeWearKnifeBodyAnchor(session)
	end

	if weaponClass == "Gun" then return FakeWearGun.BodyAnchor(session) end
	return nil
end

local function FakeWearKnifeSkinAnchor(model)
	-- Static MM2 models have a canonical PrimaryPart.  A decorative child
	-- named Handle must not replace that origin when positioning a holster.
	if model:IsA("Model") and model.PrimaryPart then return model.PrimaryPart end
	return FakeWearFirstPart(model)
end

local function FakeWearKnifeBackPlacementOffset(model, skinAnchor, mount)
	-- Fallback only.  Seat the main blade face against the back.  The old
	-- whole-model minimum Z allowed guards, spikes and effect parts to push
	-- the ENTIRE knife away from the body, even with a correct diagonal.
	local main = skinAnchor
	if main.Transparency >= 0.98 then
		local bestArea = -1
		for _, part in ipairs(model:GetDescendants()) do
			if part:IsA("BasePart") and part.Transparency < 0.98 then
				local area = part.Size.Y * math.max(part.Size.X, part.Size.Z)
				if area > bestArea then main, bestArea = part, area end
			end
		end
	end
	local relative = skinAnchor.CFrame:ToObjectSpace(main.CFrame)
	local localRotation = relative - relative.Position
	-- MM2's blade length is along Y; X or Z can be the thin face normal.
	-- Lay the thin axis along the back normal instead of mounting edge-on.
	local thinX = main.Size.X < main.Size.Z
	local faceRotation = thinX and CFrame.Angles(0, math.rad(90), 0) or CFrame.new()
	local rotation = (mount - mount.Position) * faceRotation * localRotation:Inverse()
	local mesh = main:FindFirstChildOfClass("SpecialMesh")
	local meshOffset = mesh and mesh.Offset or Vector3.new()
	local center = rotation:PointToWorldSpace(relative:PointToWorldSpace(meshOffset))
	local halfThickness = (thinX and main.Size.X or main.Size.Z) * 0.5
	local position = mount.Position + Vector3.new(-center.X, -center.Y, halfThickness - center.Z)
	return CFrame.new(position) * rotation
end

local function FakeWearKnifePlacementOffset(model, skinAnchor, mount, mode)
	local side = string.find(mode or "", "body:knife-side:", 1, true) == 1
	local back = string.find(mode or "", "body:knife-back:", 1, true) == 1
	if back then return FakeWearKnifeBackPlacementOffset(model, skinAnchor, mount) end
	if not side then return mount end

	-- Measure the cloned parts in the mount's orientation once on attachment,
	-- not every frame.  Centering just Handle puts asymmetric godlies/scythes
	-- inside the torso.  These bounds also account for SpecialMesh offsets.
	local rotation = mount - mount.Position
	local minimum = Vector3.new(math.huge, math.huge, math.huge)
	local maximum = Vector3.new(-math.huge, -math.huge, -math.huge)
	local measured = false
	local function include(part)
		local relative = rotation * skinAnchor.CFrame:ToObjectSpace(part.CFrame)
		local half = part.Size * 0.5
		local mesh = part:FindFirstChildOfClass("SpecialMesh")
		local meshOffset = mesh and mesh.Offset or Vector3.new()
		for x = -1, 1, 2 do
			for y = -1, 1, 2 do
				for z = -1, 1, 2 do
					local point = relative:PointToWorldSpace(meshOffset
						+ Vector3.new(half.X * x, half.Y * y, half.Z * z))
					minimum = Vector3.new(math.min(minimum.X, point.X),
						math.min(minimum.Y, point.Y), math.min(minimum.Z, point.Z))
					maximum = Vector3.new(math.max(maximum.X, point.X),
						math.max(maximum.Y, point.Y), math.max(maximum.Z, point.Z))
				end
			end
		end
		measured = true
	end
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") and part.Transparency < 0.98 then include(part) end
	end
	if not measured then include(skinAnchor) end
	local center = (minimum + maximum) * 0.5
	local correction = Vector3.new(-maximum.X, -center.Y, -center.Z)
	-- Keep the v8 side placement unchanged.  Back/native mounts no longer
	-- pass through this whole-model displacement.
	return CFrame.new(mount.Position + correction) * rotation
end

local function FakeWearHiddenProperty(instance)
	if not instance then return nil end
	if instance:IsA("BasePart") then
		return "LocalTransparencyModifier", 1
	end
	if instance:IsA("Decal") or instance:IsA("Texture") then
		return "Transparency", 1
	end
	if instance:IsA("ParticleEmitter") or instance:IsA("Trail") or instance:IsA("Beam")
		or instance:IsA("Fire") or instance:IsA("Smoke") or instance:IsA("Sparkles")
		or instance:IsA("PointLight") or instance:IsA("SpotLight")
		or instance:IsA("SurfaceLight") or instance:IsA("Highlight") then
		return "Enabled", false
	end
	return nil
end

local function FakeWearHideObject(instance, hiddenObjects)
	local property, hiddenValue = FakeWearHiddenProperty(instance)
	if not property then return end
	local readOk, originalValue = pcall(function() return instance[property] end)
	if not readOk then return end
	table.insert(hiddenObjects, {
		instance = instance,
		property = property,
		originalValue = originalValue,
		hiddenValue = hiddenValue,
	})
	pcall(function() instance[property] = hiddenValue end)
end

local function FakeWearKeepOriginalHidden(records)
	for _, record in ipairs(records or {}) do
		local instance = record.instance or record.part
		if instance and instance.Parent then
			local property = record.property or "LocalTransparencyModifier"
			local hiddenValue = record.hiddenValue
			if hiddenValue == nil then hiddenValue = 1 end
			pcall(function() instance[property] = hiddenValue end)
		end
	end
end

local function FakeWearClearClass(session, weaponClass)
	if not session or not session.displays then return end
	local display = session.displays[weaponClass]
	if not display then return end

	if display.chromaConnection then
		pcall(function() display.chromaConnection:Disconnect() end)
	end
	for _, original in ipairs(display.hiddenObjects or display.hiddenParts or {}) do
		local instance = original.instance or original.part
		if instance and instance.Parent then
			local property = original.property or "LocalTransparencyModifier"
			local originalValue = original.originalValue
			if originalValue == nil then originalValue = original.transparency end
			pcall(function() instance[property] = originalValue end)
		end
	end

	pcall(function()
		if display.model then display.model:Destroy() end
	end)
	session.displays[weaponClass] = nil
end

local function FakeWearClearSession(session, remove)
	if not session then return end
	local classes = {}
	for weaponClass in pairs(session.displays or {}) do
		table.insert(classes, weaponClass)
	end
	for _, weaponClass in ipairs(classes) do
		FakeWearClearClass(session, weaponClass)
	end
	session.worldWeapons = {}
	session.worldSearchAt = {}
	session.lastTemplateTry = {}
	session.radioCheckedAt = 0
	session.hasRadio = nil
	session.radioEvidence = nil
	session.radioRevision = (session.radioRevision or 0) + 1
	session.lastRadioCorrectionWeapon = nil
	if remove and session.key then
		FakeWear.sessions[session.key] = nil
	end
end

local function FakeWearClearAll()
	local sessions = {}
	for _, session in pairs(FakeWear.sessions) do table.insert(sessions, session) end
	for _, session in ipairs(sessions) do FakeWearClearSession(session, true) end
	if FakeWear.connection then
		pcall(function() FakeWear.connection:Disconnect() end)
		FakeWear.connection = nil
	end
	FakeWear.maintenanceRunning = false
	FakeWear.loopGeneration = FakeWear.loopGeneration + 1
end

local function FakeWearGetDisplayRoot()
	if FakeWear.displayRoot and FakeWear.displayRoot.Parent then
		return FakeWear.displayRoot
	end
	local now = os.clock()
	if now - (FakeWear.displayRootCheckedAt or 0) < 1 then return nil end
	FakeWear.displayRootCheckedAt = now
	local root = workspace:FindFirstChild("WeaponDisplays")
	if not root then
		pcall(function() root = workspace:FindFirstChild("WeaponDisplays", true) end)
	end
	FakeWear.displayRoot = root
	return root
end

-- MM2 exposes the exact world-rendered knife/gun through DisplayRefKnife and
-- DisplayRefGun in many builds.  The cache belongs to this player only.
local function FakeWearFindDisplayRef(session, weaponClass)
	local player = session and session.player
	local character = player and player.Character
	if not character then return nil end
	local reference = character:FindFirstChild("DisplayRef" .. tostring(weaponClass), true)
	if reference and reference:IsA("ObjectValue") then
		local value = reference.Value
		if value and value.Parent and FakeWearFirstPart(value) and not FakeWearIsLocalDisplay(value) then
			session.worldWeapons[weaponClass] = value
			return value
		end
	end
	return nil
end

local function FakeWearFindExternalWeapon(session, weaponClass)
	local player = session and session.player
	local character = player and player.Character
	if not character then return nil end
	local cached = session.worldWeapons[weaponClass]
	if cached and cached.Parent and FakeWearFirstPart(cached) and not FakeWearIsLocalDisplay(cached) then
		return cached
	end

	local scanKey = weaponClass .. ":displays"
	if os.clock() - (session.worldSearchAt[scanKey] or 0) < 1 then return nil end
	session.worldSearchAt[scanKey] = os.clock()
	local rootPart = character:FindFirstChild("HumanoidRootPart")
		or character:FindFirstChild("UpperTorso")
		or character:FindFirstChild("Torso")
	if not rootPart or not rootPart:IsA("BasePart") then return nil end
	local displays = FakeWearGetDisplayRoot()
	if not displays then return nil end

	local closest, closestDistance = nil, 14
	local seenCandidates = {}
	for _, desc in ipairs(displays:GetDescendants()) do
		if (desc:IsA("Model") or desc:IsA("Tool") or desc:IsA("Accessory") or desc:IsA("BasePart"))
			and not FakeWearIsLocalDisplay(desc) then
			local isWeapon, itemKey = FakeWearWeaponCandidate(desc, weaponClass)
			if isWeapon then
				local candidate = itemKey and MM2VisualParserRenderableRoot(desc) or desc
				if candidate and not seenCandidates[candidate] then
					seenCandidates[candidate] = true
					local part = FakeWearFirstPart(candidate)
					if part then
						local distance = (part.Position - rootPart.Position).Magnitude
						if distance < closestDistance then
							closest, closestDistance = candidate, distance
						end
					end
				end
			end
		end
	end
	if closest then
		session.worldWeapons[weaponClass] = closest
		print(("[mm2run/fake-wear] %s uses %s display: %s (%.1f studs)"):format(
			tostring(session.targetName), weaponClass, closest:GetFullName(), closestDistance))
	end
	return closest
end

local function FakeWearFindEquippedWeapon(session, weaponClass)
	local player = session and session.player
	local character = player and player.Character
	if not character then return nil end

	if session.character ~= character then
		session.character = character
		session.worldWeapons = {}
		session.worldSearchAt = {}
		session.radioCheckedAt = 0
		session.hasRadio = nil
		session.radioEvidence = nil
		session.radioRevision = (session.radioRevision or 0) + 1
		session.lastRadioCorrectionWeapon = nil
	end
	FakeWearGetRadioState(session)

	-- Drawn tools take priority over stale holster refs for BOTH classes.
	if weaponClass == "Knife" or weaponClass == "Gun" then
		for _, child in ipairs(character:GetChildren()) do
			if child:IsA("Tool") and not FakeWearIsLocalDisplay(child)
				and FakeWearFirstPart(child) and FakeWearWeaponCandidate(child, weaponClass) then
				return FakeWearResolveWeaponAnchor(session, weaponClass, child, "equipped-tool")
			end
		end
	end

	local displayRef = FakeWearFindDisplayRef(session, weaponClass)
	if displayRef then
		return FakeWearResolveWeaponAnchor(session, weaponClass, displayRef, "display-ref")
	end

	-- No nearest-player gun lookup: it could hide/follow another player's
	-- display.  Prefer this character's own model, then its body mount.

	local exact = character:FindFirstChild(weaponClass, true)
	if exact and FakeWearFirstPart(exact) and not FakeWearIsLocalDisplay(exact) then
		return FakeWearResolveWeaponAnchor(session, weaponClass, exact, "character-exact")
	end

	for _, desc in ipairs(character:GetDescendants()) do
		if (desc:IsA("Tool") or desc:IsA("Model") or desc:IsA("Accessory"))
			and FakeWearFirstPart(desc) and not FakeWearIsLocalDisplay(desc) then
			local isWeapon, itemKey = FakeWearWeaponCandidate(desc, weaponClass)
			if isWeapon then
				local candidate = itemKey and MM2VisualParserRenderableRoot(desc) or desc
				return FakeWearResolveWeaponAnchor(session, weaponClass, candidate, "character-candidate")
			end
		end
	end

	local cached = session.worldWeapons[weaponClass]
	if cached and cached.Parent and FakeWearFirstPart(cached) and not FakeWearIsLocalDisplay(cached) then
		return FakeWearResolveWeaponAnchor(session, weaponClass, cached, "cached-display")
	end

	-- Keeps the selected skin visible through lobby/round/respawn transitions.
	-- Holstered knife: outside the left hip with a radio, centered on the back
	-- without one.  Never use an arm or a point inside the torso as a fallback.
	return FakeWearBodyAnchor(session, weaponClass)
end

local function FakeWearFindTemplate(skinKey)
	local parsedTemplate = MM2VisualParser.Get(skinKey)
	if parsedTemplate and (not Runtime.RepairTarget(skinKey) or Runtime.ValidWeaponGeometry(parsedTemplate)) then return parsedTemplate end
	if parsedTemplate then MM2VisualParser.models[skinKey] = nil end

	-- If the background database finished after an earlier failed attempt, allow
	-- exactly one new static-row resolution for this skin.
	if MM2StaticMeshState.loaded and not FakeWear.staticRetryDone[skinKey] then
		MM2VisualParser.staticMeshAttempts[skinKey] = nil
		FakeWear.staticRetryDone[skinKey] = true
	end

	if Runtime.RepairTarget(skinKey) then
		parsedTemplate = MM2VisualParser.TryLoadItemAsset(skinKey)
		if parsedTemplate then return parsedTemplate end
	end
	parsedTemplate = MM2VisualParser.TryCreateFromStaticMeshData(skinKey)
	if parsedTemplate then return parsedTemplate end
	parsedTemplate = MM2VisualParser.TryCreateFromWeaponData(skinKey)
	if parsedTemplate then return parsedTemplate end
	parsedTemplate = MM2VisualParser.TryLoadItemAsset(skinKey)
	if parsedTemplate then return parsedTemplate end
	parsedTemplate = MM2VisualParser.TryCreateFromLoadedRenderer(skinKey)
	if parsedTemplate then return parsedTemplate end
	parsedTemplate = MM2VisualParser.TryLoadExternalReplacement(skinKey)
	if parsedTemplate then return parsedTemplate end

	MM2VisualParser.fallbackAt = MM2VisualParser.fallbackAt or {}
	local lastScan = MM2VisualParser.fallbackAt[skinKey]
	if lastScan and os.clock() - lastScan < 30 then return nil end
	MM2VisualParser.fallbackAt[skinKey] = os.clock()
	local data = WeaponData[skinKey]
	local displayName = data and data.ItemName or skinKey
	local roots = {FakeWearReplicatedStorage, workspace, game:GetService("Lighting")}
	for _, root in ipairs(roots) do
		local scanned = 0
		for _, desc in ipairs(root:GetDescendants()) do
			scanned = scanned + 1
			if (desc:IsA("Model") or desc:IsA("Tool") or desc:IsA("Accessory")
				or desc:IsA("Folder") or desc:IsA("BasePart"))
				and not FakeWearIsLocalDisplay(desc)
				and (FakeWearNameMatches(desc.Name, skinKey) or FakeWearNameMatches(desc.Name, displayName))
				and FakeWearFirstPart(desc) then
				MM2VisualParserRecord(skinKey, desc, "exact-name fallback scan")
				return MM2VisualParser.Get(skinKey) or desc
			end
			if scanned % 100 == 0 then task.wait() end
		end
	end

	local nilTemplate = nil
	pcall(function()
		if not getnilinstances then return end
		local scanned = 0
		for _, instance in ipairs(getnilinstances()) do
			scanned = scanned + 1
			if (instance:IsA("Model") or instance:IsA("Tool") or instance:IsA("Accessory")
				or instance:IsA("Folder") or instance:IsA("BasePart"))
				and not FakeWearIsLocalDisplay(instance)
				and (FakeWearNameMatches(instance.Name, skinKey) or FakeWearNameMatches(instance.Name, displayName))
				and FakeWearFirstPart(instance) then
				MM2VisualParserRecord(skinKey, instance, "getnilinstances exact-name fallback")
				nilTemplate = MM2VisualParser.Get(skinKey) or instance
				return
			end
			if scanned % 300 == 0 then task.wait() end
		end
	end)
	return nilTemplate
end

function Runtime.AssetsReady(template)
	local state = Runtime.assets[template]
	if state and state.ready then return true end
	if state and (state.loading or os.clock() - state.at < 15) then return false end
	state = {loading = true, at = os.clock(), ready = false}
	Runtime.assets[template] = state
	task.spawn(function()
		local failures = {}
		local ok, err = MM2StaticMeshAwait(function()
			game:GetService("ContentProvider"):PreloadAsync({template}, function(assetId, status)
				if status ~= Enum.AssetFetchStatus.Success then
					table.insert(failures, tostring(assetId))
				end
			end)
		end, 15)
		state.loading = false
		state.ready = Runtime.alive and ok and #failures == 0
		state.at = os.clock()
		if not state.ready and Runtime.alive then
			warn("[hashima|Dc:pipirka0258] Asset preview deferred: " .. tostring(err or table.concat(failures, ", ")))
		end
	end)
	return false
end

local function FakeWearAttach(session, weaponClass, skinKey, weapon, bodyAnchor, anchorOffset, anchorMode, hideWeapon)
	local player = session and session.player
	if not player or player.Parent ~= Players then return false, "player left" end

	if not weapon then
		weapon, bodyAnchor, anchorOffset, anchorMode, hideWeapon = FakeWearFindEquippedWeapon(session, weaponClass)
	end
	if not weapon then return false, "character anchor is not available" end
	anchorOffset = anchorOffset or CFrame.new()

	local template = FakeWearFindTemplate(skinKey)
	if not template then Runtime.RepairIssue(skinKey,"No model available; original retained"); return false,"skin model is not loaded" end
	if Runtime.RepairTarget(skinKey) and not Runtime.ValidWeaponGeometry(template) then
		Runtime.RepairIssue(skinKey,"No valid geometry; original retained")
		return false,"model geometry missing"
	end
	if not Runtime.AssetsReady(template) then return false, "skin assets are loading or unavailable" end
	if not Runtime.alive or player.Parent ~= Players or not weapon.Parent or session.skins[weaponClass] ~= skinKey then return false, "stale preview" end

	local ok, clone = pcall(function() return template:Clone() end)
	if not ok or not clone then return false, "could not clone skin model" end
	if not clone:IsA("Model") then
		local wrapper = Instance.new("Model")
		clone.Parent = wrapper
		if weaponClass == "Gun" and clone:IsA("BasePart") then wrapper.PrimaryPart = clone end
		clone = wrapper
	end

	for _, desc in ipairs(clone:GetDescendants()) do
		if desc:IsA("Script") or desc:IsA("LocalScript") or desc:IsA("ModuleScript") then
			desc:Destroy()
		elseif desc:IsA("JointInstance") or desc:IsA("Constraint") then
			-- A clone of a live display can retain links to the REAL avatar.
			-- All clone parts are anchored and moved by PivotTo; no physics
			-- joints are needed, especially not an external RigidConstraint.
			desc:Destroy()
		elseif desc:IsA("BasePart") then
			desc.Anchored = true
			desc.CanCollide = false
			desc.CanTouch = false
			desc.CanQuery = false
		end
	end

	local weaponAnchor = FakeWearFirstPart(weapon)
	local useKnifeRoot = weaponClass == "Knife"
		and (bodyAnchor == true or anchorMode == "knife-native-back")
	local skinAnchor = weaponClass == "Gun" and FakeWearGun.Root(clone)
		or (useKnifeRoot and FakeWearKnifeSkinAnchor(clone) or FakeWearFirstPart(clone))
	if not weaponAnchor or not skinAnchor then
		clone:Destroy()
		return false, "skin has no visible part"
	end

	local baseAnchorOffset = anchorOffset
	local needsBodyClearance = Runtime.RepairTarget(skinKey) and bodyAnchor == true
	local gunSkinMount, gunMountSource
	if weaponClass == "Gun" and anchorMode ~= "gun-in-hand" then
		gunSkinMount, gunMountSource = FakeWearGun.MountOffset(clone, skinAnchor)
		if not gunSkinMount then
			-- Unknown external assets cannot be calibrated from a different
			-- skin.  Keep a visible fallback but do not call it an exact mount.
			gunSkinMount = CFrame.new()
			warn("[mm2run/fake-wear/gun] " .. tostring(skinKey)
				.. " has no mount data; using unverified default belt alignment")
		end
		anchorOffset = FakeWearGun.PlacementOffset(baseAnchorOffset, gunSkinMount)
	end
	if weaponClass == "Knife" and bodyAnchor == true then
		anchorOffset = FakeWearKnifePlacementOffset(clone, skinAnchor, baseAnchorOffset, anchorMode)
	end

	if needsBodyClearance then
		anchorOffset = Runtime.ClearBody(clone, skinAnchor, anchorOffset, weaponAnchor, anchorMode or "")
	end
	if not Runtime.alive or player.Parent ~= Players or not weaponAnchor.Parent
		or session.skins[weaponClass] ~= skinKey then clone:Destroy(); return false,"stale preview" end
	-- Restore the previous original before recording the new transparency state.
	-- Otherwise a radio/back anchor switch could remember the already-hidden
	-- value as the original one and leave the real weapon invisible on cleanup.
	if session.displays[weaponClass] then FakeWearClearClass(session, weaponClass) end

	local hiddenObjects = {}
	if hideWeapon and hideWeapon.Parent then
		FakeWearHideObject(hideWeapon, hiddenObjects)
		for _, desc in ipairs(hideWeapon:GetDescendants()) do
			FakeWearHideObject(desc, hiddenObjects)
		end
	end

	clone.Name = "__LocalFakeWear_" .. FakeWearSafeName(session.key) .. "_" .. weaponClass
	clone.Parent = workspace
	local pivotToAnchor = clone:GetPivot():ToObjectSpace(skinAnchor.CFrame)
	local display = {
		model = clone,
		weapon = weapon,
		weaponAnchor = weaponAnchor,
		pivotToAnchor = pivotToAnchor,
		skinAnchor = skinAnchor,
		baseAnchorOffset = baseAnchorOffset,
		anchorOffset = anchorOffset,
		gunSkinMount = gunSkinMount,
		gunMountSource = gunMountSource,
		bodyAnchor = bodyAnchor == true,
		anchorMode = anchorMode or "unknown",
		hideWeapon = hideWeapon,
		hiddenObjects = hiddenObjects,
		chromaConnection = nil,
		skinKey = skinKey,
		template = template,
		clearanceBase = baseAnchorOffset,
		clearanceSize = weaponAnchor.Size,
		clearanceMode = anchorMode,
        isWelded = false,
		pivotToAnchorInverse = pivotToAnchor:Inverse(),
	}
	session.displays[weaponClass] = display

	pcall(function()
		clone:PivotTo(weaponAnchor.CFrame * anchorOffset * pivotToAnchor:Inverse())
        -- Определяем часть тела, к которой будет крепиться нож на спине
local weldTarget = weaponAnchor

if weaponClass == "Knife" and bodyAnchor == true then
    local character = player.Character

    weldTarget = character and (
        character:FindFirstChild("UpperTorso")
        or character:FindFirstChild("Torso")
        or character:FindFirstChild("HumanoidRootPart")
    ) or weaponAnchor
end

-- Открепляем детали модели от Anchored и соединяем их между собой
for _, desc in ipairs(clone:GetDescendants()) do
    if desc:IsA("BasePart") then
        desc.Anchored = false
        desc.CanCollide = false
        desc.CanTouch = false
        desc.CanQuery = false
        desc.Massless = true

        if desc ~= skinAnchor then
            local weld = Instance.new("WeldConstraint")
            weld.Name = "FakeWearInternalWeld"
            weld.Part0 = desc
            weld.Part1 = skinAnchor
            weld.Parent = desc
        end
    end
end

-- Прикрепляем основную часть ножа к телу
local bodyWeld = Instance.new("WeldConstraint")
bodyWeld.Name = "FakeWearBackWeld"
bodyWeld.Part0 = skinAnchor
bodyWeld.Part1 = weldTarget
bodyWeld.Parent = skinAnchor

display.welded = true
	end)
	pcall(function()
		display.chromaConnection = MM2StaticMeshStartChroma(clone, skinKey)
	end)
	print(("[mm2run/fake-wear] attached %s to %s | class=%s | mode=%s | anchor=%s | hidden=%s | template=%s"):format(
		tostring(skinKey), tostring(player.Name), tostring(weaponClass), tostring(anchorMode),
		tostring(weapon:GetFullName()), tostring(hideWeapon and hideWeapon:GetFullName() or "none"),
		tostring(template:GetFullName())))
	return true
end

local function FakeWearRefreshImpl(session)
	if not session or not session.player or session.player.Parent ~= Players then return end

	local obsolete = {}
	for weaponClass in pairs(session.displays or {}) do
		if not session.skins[weaponClass] then table.insert(obsolete, weaponClass) end
	end
	for _, weaponClass in ipairs(obsolete) do FakeWearClearClass(session, weaponClass) end

	for weaponClass, skinKey in pairs(session.skins or {}) do
		local display = session.displays[weaponClass]
		local currentWeapon, currentBodyAnchor, currentOffset, currentAnchorMode, currentHideWeapon =
			FakeWearFindEquippedWeapon(session, weaponClass)
		local currentTemplate = MM2VisualParser.models[skinKey]
		local invalid = display and (
			(currentTemplate and display.template and currentTemplate.instance ~= display.template)
			or 			not display.model or not display.model.Parent
			or not display.weaponAnchor or not display.weaponAnchor.Parent
			or display.weapon ~= currentWeapon
			or display.bodyAnchor ~= (currentBodyAnchor == true)
			or display.anchorMode ~= (currentAnchorMode or "unknown")
			or display.hideWeapon ~= currentHideWeapon
			or display.skinKey ~= skinKey
		)
		if invalid then
			FakeWearClearClass(session, weaponClass)
			display = nil
		elseif display and weaponClass == "Knife" and currentBodyAnchor == true
			and display.baseAnchorOffset ~= currentOffset then
			-- Adapt to live avatar resizing without recreating the skin.
			display.baseAnchorOffset = currentOffset
			display.anchorOffset = FakeWearKnifePlacementOffset(display.model,
				display.skinAnchor, currentOffset, currentAnchorMode)
		elseif display and weaponClass == "Gun" and display.gunSkinMount
			and display.baseAnchorOffset ~= currentOffset then
			-- Follow live GunBelt resizing/offset changes without recloning.
			display.baseAnchorOffset = currentOffset
			display.anchorOffset = FakeWearGun.PlacementOffset(currentOffset, display.gunSkinMount)
		end

		if display and Runtime.RepairTarget(skinKey) and currentBodyAnchor == true
			and (display.clearanceBase ~= currentOffset or display.clearanceSize ~= display.weaponAnchor.Size
				or display.clearanceMode ~= currentAnchorMode) then
			local offset = currentOffset or CFrame.new()
			if weaponClass == "Gun" then
				offset = FakeWearGun.PlacementOffset(offset, display.gunSkinMount or CFrame.new())
			else
				offset = FakeWearKnifePlacementOffset(display.model, display.skinAnchor, offset, currentAnchorMode)
			end
			display.anchorOffset = Runtime.ClearBody(display.model, display.skinAnchor, offset,
				display.weaponAnchor, currentAnchorMode or "")
			display.clearanceBase = currentOffset
			display.clearanceSize = display.weaponAnchor.Size
			display.clearanceMode = currentAnchorMode
		end
		if not display and currentWeapon then
			local lastTry = session.lastTemplateTry[weaponClass] or 0
			if os.clock() - lastTry >= 3 then
				session.lastTemplateTry[weaponClass] = os.clock()
				FakeWearAttach(session, weaponClass, skinKey, currentWeapon, currentBodyAnchor, currentOffset,
					currentAnchorMode, currentHideWeapon)
			end
		end
	end
end

local function FakeWearRefresh(session)
	if not Runtime.alive or not session or session.refreshing then return end
	session.refreshing = true
	local ok, err = pcall(FakeWearRefreshImpl, session)
	session.refreshing = false
	if not ok then warn("[Zoy0m/K1borg] Preview refresh: " .. tostring(err)) end
end

local function FakeWearRenderStep()
	local now = os.clock()
	if now - (FakeWear.lastRenderAt or 0) < 1/60 then return end
	FakeWear.lastRenderAt = now
	for _, session in pairs(FakeWear.sessions) do
		for _, display in pairs(session.displays or {}) do
			if display.model and display.model.Parent and display.weaponAnchor and display.weaponAnchor.Parent then
				pcall(function()
					local anchor = display.weaponAnchor.CFrame
					local offset = display.anchorOffset or CFrame.new()
if not display.isWelded then
    if anchor ~= display.lastAnchor or offset ~= display.lastOffset then
        display.model:PivotTo(
            anchor * offset * display.pivotToAnchorInverse
        )

        display.lastAnchor = anchor
        display.lastOffset = offset
    end
end
					if now - (display.hiddenCheckedAt or 0) >= 0.5 then
						FakeWearKeepOriginalHidden(display.hiddenObjects or display.hiddenParts)
						display.hiddenCheckedAt = now
					end
				end)
			end
		end
	end
end

local function FakeWearStartLoops()
	if not Runtime.alive then return end
	if not FakeWear.connection then
		FakeWear.connection = FakeWearRunService.RenderStepped:Connect(FakeWearRenderStep)
	end
	if FakeWear.maintenanceRunning then return end
	FakeWear.maintenanceRunning = true
	FakeWear.loopGeneration = FakeWear.loopGeneration + 1
	local generation = FakeWear.loopGeneration
	task.spawn(function()
		while FakeWear.maintenanceRunning and FakeWear.loopGeneration == generation do
			local sessionKeys = {}
			for key in pairs(FakeWear.sessions) do table.insert(sessionKeys, key) end
			for _, key in ipairs(sessionKeys) do
				if not FakeWear.maintenanceRunning or FakeWear.loopGeneration ~= generation then break end
				local session = FakeWear.sessions[key]
				if session then
					if session.player and session.player.Parent == Players then
						local ok, err = pcall(FakeWearRefresh, session)
						if not ok then
							warn("[mm2run/fake-wear] refresh failed for "
								.. tostring(session.targetName) .. ": " .. tostring(err))
						end
					elseif next(session.displays or {}) then
						FakeWearClearSession(session, false)
					end
				end
				task.wait()
			end
			task.wait(FakeWear.refreshInterval)
		end
	end)
end

local function FakeWearCopySkins(skins)
	local copy = {}
	for weaponClass, skinKey in pairs(skins or {}) do copy[weaponClass] = skinKey end
	return copy
end

local function FakeWearSetSession(player, skins)
	if not Runtime.alive then return nil end
	local key = FakeWearPlayerKey(player)
	if not key then return nil end
	local session = FakeWear.sessions[key]
	if not session then
		session = {
			key = key,
			player = player,
			targetName = player.Name,
			userId = player.UserId,
			skins = {},
			displays = {},
			lastTemplateTry = {},
			worldWeapons = {},
			worldSearchAt = {},
			character = player.Character,
			radioOverride = nil,
			radioCheckedAt = 0,
			hasRadio = nil,
			radioEvidence = nil,
			radioRevision = 0,
			lastRadioCorrectionWeapon = nil,
		}
		FakeWear.sessions[key] = session
	end

	local oldSkins = session.skins or {}
	local toClear = {}
	for weaponClass in pairs(session.displays or {}) do
		if oldSkins[weaponClass] ~= skins[weaponClass] then
			table.insert(toClear, weaponClass)
		end
	end
	for _, weaponClass in ipairs(toClear) do FakeWearClearClass(session, weaponClass) end

	session.player = player
	session.targetName = player.Name
	session.userId = player.UserId
	session.skins = FakeWearCopySkins(skins)
	session.lastTemplateTry = {}
	session.worldWeapons = {}
	session.worldSearchAt = {}
	session.character = player.Character
	session.radioCheckedAt = 0
	session.hasRadio = nil
	session.radioEvidence = nil
	session.radioRevision = (session.radioRevision or 0) + 1
	session.lastRadioCorrectionWeapon = nil
	FakeWearStartLoops()
	FakeWearRefresh(session)
	return session
end

local function FakeWearParseMarketValue(value)
	if type(value) == "number" then return value end
	local cleaned = string.gsub(tostring(value or ""), "[,%s]", "")
	return tonumber(cleaned) or 0
end

local function FakeWearNormalizeValueName(value)
	local text = tostring(value or "")
	if type(normalizeWeaponName) == "function" then
		local ok, normalized = pcall(normalizeWeaponName, text)
		if ok and type(normalized) == "string" then return normalized end
	end
	text = string.lower(text)
	text = string.gsub(text, "^c%.%s*", "chroma ")
	text = string.gsub(text, "['\u{2019}\"]", "")
	text = string.gsub(text, "%s+", " ")
	text = string.gsub(text, "^%s+", "")
	text = string.gsub(text, "%s+$", "")
	return text
end

local function FakeWearValueCandidates(itemKey)
	local out, seen = {}, {}
	local function add(value)
		if value == nil then return end
		local valueText = tostring(value)
		if valueText == "" then return end
		local id = string.lower(valueText)
		if seen[id] then return end
		seen[id] = true
		table.insert(out, valueText)
	end

	local data = WeaponData[itemKey]
	add(itemKey)
	if type(data) == "table" then
		add(data.ItemName)
		add(data.Name)
		add(data.DisplayName)

		-- MM2 often stores Chromas under keys such as DarkbringerChroma while
		-- value APIs expose them as "Chroma Darkbringer" or "C. Darkbringer".
		-- Generate both aliases so a Chroma can never inherit the regular price.
		if data.Chroma == true then
			local function addChromaAliases(value)
				if value == nil then return end
				local base = tostring(value)
				base = string.gsub(base, "^%s+", "")
				base = string.gsub(base, "%s+$", "")
				base = string.gsub(base, "^[Cc][Hh][Rr][Oo][Mm][Aa][%s_%-]*", "")
				base = string.gsub(base, "[%s_%-]*[Cc][Hh][Rr][Oo][Mm][Aa]$", "")
				base = string.gsub(base, "^[Cc]%.%s*", "")
				if base ~= "" then
					add("Chroma " .. base)
					add("C. " .. base)
				end
			end
			addChromaAliases(itemKey)
			addChromaAliases(data.ItemName)
			addChromaAliases(data.Name)
			addChromaAliases(data.DisplayName)
		end
	end
	if itemKey == "Sorry" then add("Corrupt") end
	return out
end

local function FakeWearLookupMarketValue(itemKey)
	if type(Runtime.InventoryUnitValue) ~= "function" then return 0, "loading", tostring(itemKey) end
	local value, source, name = Runtime.InventoryUnitValue(itemKey)
	return value or 0, source, name or tostring(itemKey)
end

LookupMarketValueForWeapon = FakeWearLookupMarketValue

local FakeWearRarityRank = {
	Chroma = 1000, Unique = 900, Ancient = 800, Godly = 700,
	Classic = 600, Vintage = 550, Legendary = 500, Rare = 400,
	Uncommon = 300, Common = 200,
}

local function FakeWearWaitForValueCatalog(maxSeconds)
	if not Values or Values.cache or not Values.fetching then return end
	local deadline = os.clock() + (maxSeconds or 3)
	while Values and Values.fetching and not Values.cache and os.clock() < deadline do
		task.wait(0.05)
	end
end

-- Returns at most one knife and at most one gun.  When several items of the
-- same class were offered, the highest per-item market value wins.
local function GetLastFakeTradeSkins(partnerName)
	local bestByClass = {}
	for offerIndex, item in ipairs(LastFakeTradeOffers[partnerName] or {}) do
		if item.itemType == "Weapons" then
			local data = WeaponData[item.itemName]
			if type(data) == "table" and (data.ItemType == "Knife" or data.ItemType == "Gun") then
				local rarity = data.Chroma == true and "Chroma" or tostring(data.Rarity or "Common")
				local value, valueSource, matchedName = FakeWearLookupMarketValue(item.itemName)
				local candidate = {
					key = item.itemName,
					displayName = data.ItemName or matchedName or item.itemName,
					value = value,
					valueSource = valueSource,
					rarity = rarity,
					rarityRank = FakeWearRarityRank[rarity] or 0,
					offerIndex = offerIndex,
					amount = tonumber(item.amount) or 1,
				}
				local current = bestByClass[data.ItemType]
				local better = not current or candidate.value > current.value
				if current and candidate.value == current.value and candidate.value <= 0 then
					better = candidate.rarityRank > current.rarityRank
				end
				if better then bestByClass[data.ItemType] = candidate end
				print(("[mm2run/fake-wear/value] %s candidate %s = %s (%s)"):format(
					data.ItemType, tostring(candidate.displayName), FormatValue(candidate.value), candidate.valueSource))
			end
		end
	end

	local skins = {}
	for weaponClass, selected in pairs(bestByClass) do
		skins[weaponClass] = selected.key
		print(("[mm2run/fake-wear/value] selected %s for %s: %s = %s (%s)"):format(
			weaponClass, tostring(partnerName), tostring(selected.displayName),
			FormatValue(selected.value), tostring(selected.valueSource)))
	end
	return skins, bestByClass
end

local function FakeWearStoredTargetCount()
	local count = 0
	for _ in pairs(FakeWear.sessions) do count = count + 1 end
	return count
end

local function WearLastFakeTradeWeapons()
	local partnerName = LastTradePartner
	if not partnerName or partnerName == "" then
		return false, "Complete a local trade first"
	end

	local player = Players:FindFirstChild(partnerName)
	if not player then
		return false, "Player is not in this server"
	end

	-- Waiting here does not block rendering: the button invokes this function in
	-- task.spawn.  It only improves the chance that ties are resolved by the full
	-- value catalog instead of the built-in fallback table.
	FakeWearWaitForValueCatalog(3)
	local skins, selected = GetLastFakeTradeSkins(partnerName)
	if not next(skins) then
		return false, "No weapon in the last local trade"
	end

	-- Do not force MM2VisualParser.Build(true) here.  The full scan/database are
	-- warmed in the background, and only the one or two selected templates are
	-- built now.  Yield between them to avoid a long single frame.
	local unavailable = {}
	for _, weaponClass in ipairs({"Knife", "Gun"}) do
		local skinKey = skins[weaponClass]
		if skinKey then
			task.wait()
			if not FakeWearFindTemplate(skinKey) then
				table.insert(unavailable, weaponClass .. ": " .. tostring(skinKey))
			end
		end
	end

	local session = FakeWearSetSession(player, skins)
	if not session then return false, "Could not create preview session" end

	local names = {}
	for _, weaponClass in ipairs({"Knife", "Gun"}) do
		local pick = selected[weaponClass]
		if pick then
			local suffix = pick.value > 0 and (" [" .. FormatValue(pick.value) .. "]") or ""
			table.insert(names, weaponClass .. ": " .. tostring(pick.displayName) .. suffix)
		end
	end

	local missing = {}
	for _, weaponClass in ipairs({"Knife", "Gun"}) do
		if skins[weaponClass] and not session.displays[weaponClass] then
			table.insert(missing, weaponClass .. ": " .. tostring(skins[weaponClass]))
		end
	end
	local saved = FakeWearStoredTargetCount()
	if #missing > 0 then
		local reason = #unavailable > 0 and ("; loading model: " .. table.concat(unavailable, ", "))
			or ("; waiting for character: " .. table.concat(missing, ", "))
		return true, "Saved for " .. tostring(partnerName) .. " — " .. table.concat(names, ", ")
			.. reason .. " | saved players: " .. tostring(saved)
	end
	return true, "Preview on " .. tostring(partnerName) .. " — " .. table.concat(names, ", ")
		.. " | saved players: " .. tostring(saved)
end

-- A saved target survives round respawns and even a leave/rejoin in the same
-- running client.  Only that player's visual instances are temporarily cleared.
Runtime.Connect(Players.PlayerRemoving, function(player)
	local session = FakeWear.sessions[FakeWearPlayerKey(player)]
	if session then
		FakeWearClearSession(session, false)
		session.player = nil
		session.character = nil
		print("[mm2run/fake-wear] saved wardrobe for departed player " .. tostring(player.Name))
	end
end)

Runtime.Connect(Players.PlayerAdded, function(player)
	local session = FakeWear.sessions[FakeWearPlayerKey(player)]
	if session then
		session.player = player
		session.targetName = player.Name
		session.character = player.Character
		session.worldWeapons = {}
		session.worldSearchAt = {}
		session.lastTemplateTry = {}
		session.radioCheckedAt = 0
		session.hasRadio = nil
		session.radioEvidence = nil
		session.radioRevision = (session.radioRevision or 0) + 1
		session.lastRadioCorrectionWeapon = nil
		FakeWearStartLoops()
		print("[mm2run/fake-wear] restored saved wardrobe session for " .. tostring(player.Name))
	end
end)

_G.MM2FakeWearController = {
	Sessions = FakeWear.sessions,
	ClearAll = FakeWearClearAll,
	RefreshAll = function()
		for _, session in pairs(FakeWear.sessions) do
			if session.player and session.player.Parent == Players then
				task.spawn(function() FakeWearRefresh(session) end)
			end
		end
	end,
	-- enabled=true forces the left-side knife holster, false forces the back,
	-- and nil/"auto" returns to automatic radio detection.
	SetRadioSide = function(playerOrName, enabled)
		local player = typeof(playerOrName) == "Instance" and playerOrName
			or Players:FindFirstChild(tostring(playerOrName or ""))
		local key = player and FakeWearPlayerKey(player) or nil
		if not key then
			local wanted = string.lower(tostring(playerOrName or ""))
			for candidateKey, candidate in pairs(FakeWear.sessions) do
				if string.lower(tostring(candidate.targetName or "")) == wanted then
					key = candidateKey
					break
				end
			end
		end
		local session = key and FakeWear.sessions[key] or nil
		if not session then return false, "session not found" end
		if enabled == nil or string.lower(tostring(enabled)) == "auto" then
			session.radioOverride = nil
		elseif type(enabled) == "string" then
			local compact = FakeWearCompactName(enabled)
			session.radioOverride = not (compact == "false" or compact == "0" or compact == "off")
		else
			session.radioOverride = enabled == true
		end
		session.radioCheckedAt = 0
		session.hasRadio = nil
		session.radioEvidence = nil
		session.radioRevision = (session.radioRevision or 0) + 1
		session.worldWeapons.Knife = nil
		session.worldSearchAt["Knife:displays"] = nil
		session.lastRadioCorrectionWeapon = nil
		if session.player and session.player.Parent == Players then
			task.spawn(function() FakeWearRefresh(session) end)
		end
		return true, session.radioOverride
	end,
	RemovePlayer = function(playerOrName)
		local player = typeof(playerOrName) == "Instance" and playerOrName
			or Players:FindFirstChild(tostring(playerOrName or ""))
		local key = player and FakeWearPlayerKey(player) or nil
		if not key then
			local wanted = string.lower(tostring(playerOrName or ""))
			for candidateKey, session in pairs(FakeWear.sessions) do
				if string.lower(tostring(session.targetName or "")) == wanted then key = candidateKey break end
			end
		end
		local session = key and FakeWear.sessions[key] or nil
		if session then FakeWearClearSession(session, true) return true end
		return false
	end,
}

table.insert(Runtime.cleanup, function()
	for _, connection in ipairs(MM2VisualParser.watchConnections) do pcall(function() connection:Disconnect() end) end
	FakeWearClearAll()
end)



PartnerUserBox = createSettingRow("Player username", TradeTable.Player2.Player, controlFrame)
PartnerUserBox.FocusLost:Connect(function()
	TradeTable.Player2.Player = PartnerUserBox.Text
	PartnerUserBox.Text = TradeTable.Player2.Player
end)
PartnerUserBox:GetPropertyChangedSignal("Text"):Connect(function()
	local text = PartnerUserBox.Text
	if text and text ~= "" then
		TradeTable.Player2.Player = text
	end
end)
CreateSpace(controlFrame)

-- ==============================================================
-- SEND FAKE TRADE (С ХУКОМ НА РЕМОУТ)
-- ==============================================================
getgenv().FakeTradeChosenName = PartnerUserBox.Text
getgenv().FakeTradeActive = false

local _cachedTradeRequest
local function getTradeRequest()
    if _cachedTradeRequest and _cachedTradeRequest.Parent then return _cachedTradeRequest end
    local pg = game:GetService("Players").LocalPlayer:FindFirstChild("PlayerGui")
    if not pg then return nil end
    for _, c in ipairs(pg:GetDescendants()) do
        if c.Name == "TradeRequest" then 
            _cachedTradeRequest = c
            return c 
        end
    end
    return nil
end

-- ХУК НА РЕМОУТ (БЕЗОПАСНЫЙ, НЕ ТРОГАЕТ РЕАЛЬНЫЕ ТРЕЙДЫ)
if getgenv().__TradeHookRestore then
    pcall(getgenv().__TradeHookRestore)
    getgenv().__TradeHookRestore = nil
end

if not getgenv().TradeHookInstalled then
    getgenv().TradeHookInstalled = true
    local oldNamecall
    oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
        local method = getnamecallmethod()
        
        if method == "FireServer" or method == "InvokeServer" then
            if self.Name == "SendTradeRequest" or self.Name == "StartTrade" then
                local args = {...}
                local targetName = args[1]
                
                -- Блокируем ТОЛЬКО если это фейк-трейд, который мы только что запустили
                -- и прошло меньше 3 секунд (защита от зависания)
                if getgenv().FakeTradeActive == true
                    and getgenv().FakeTradeTimestamp
                    and (tick() - getgenv().FakeTradeTimestamp) < 3
                    and targetName
                    and getgenv().FakeTradeChosenName
                    and getgenv().FakeTradeChosenName == targetName then
                    
                    task.spawn(function()
                        task.wait(0.1)
                        local tr = getTradeRequest()
                        if tr then
                            local receiving = tr:FindFirstChild("ReceivingRequest")
                            if receiving then
                                local un = receiving:FindFirstChild("Username")
                                if un and un:IsA("TextLabel") then un.Text = targetName end
                                for _, c in pairs(tr:GetChildren()) do
                                    if c:IsA("Frame") then c.Visible = (c.Name == "ReceivingRequest") end
                                end
                                tr.Visible = true
                            end
                        end
                    end)
                    return -- Блокируем ТОЛЬКО фейковый вызов
                end
            end
        end
        return oldNamecall(self, ...)
    end)
    
    getgenv().__TradeHookRestore = function()
        pcall(function()
            hookmetamethod(game, "__namecall", oldNamecall)
        end)
        getgenv().TradeHookInstalled = false
    end
end

PartnerUserBox:GetPropertyChangedSignal("Text"):Connect(function()
    getgenv().FakeTradeChosenName = PartnerUserBox.Text
end)

CreateButton(controlFrame, "Send Fake Trade", function()
    local chosenName = PartnerUserBox.Text
    if not chosenName or chosenName == "" then return end

    getgenv().FakeTradeChosenName = chosenName
    getgenv().FakeTradeActive = true
    getgenv().FakeTradeTimestamp = tick() -- <--- ВАЖНО: ставим время старта
    TradeTable.Player2.Player = chosenName

    local TradeRemotes = game:GetService("ReplicatedStorage"):FindFirstChild("Trade")
    local startTradeRemote = TradeRemotes and TradeRemotes:FindFirstChild("StartTrade")

    if startTradeRemote then
        pcall(function()
            startTradeRemote:FireServer(chosenName)
        end)
    end

    task.spawn(function()
        task.wait(0.3)
        local tr = getTradeRequest()
        if tr then
            local receiving = tr:FindFirstChild("ReceivingRequest")
            if receiving then
                local un = receiving:FindFirstChild("Username")
                if un and un:IsA("TextLabel") then un.Text = chosenName end
                for _, c in pairs(tr:GetChildren()) do
                    if c:IsA("Frame") then c.Visible = (c.Name == "ReceivingRequest") end
                end
                tr.Visible = true

                local acceptBtn = receiving:FindFirstChild("Accept")
                    or receiving:FindFirstChild("AcceptButton")
                    or receiving:FindFirstChild("AcceptButton", true)

                if acceptBtn then
                    local done = false
                    acceptBtn.MouseButton1Click:Connect(function()
                        if done then return end
                        done = true
                        
                        -- СБРАСЫВАЕМ ФЕЙК ПОСЛЕ НАЖАТИЯ ACCEPT
                        getgenv().FakeTradeChosenName = nil
                        getgenv().FakeTradeActive = false
                        getgenv().FakeTradeTimestamp = nil
                        
                        task.wait(0.2)

                        if startTradeRemote then
                            pcall(function()
                                startTradeRemote:FireServer(chosenName)
                            end)
                        end

                        if type(StartTrade) == "function" then
                            pcall(StartTrade, chosenName)
                        end
                    end)
                else
                    warn("[FakeTrade] Кнопка Accept не найдена в ReceivingRequest")
                end
            end
        else
            warn("[FakeTrade] Окно TradeRequest не найдено.")
        end
    end)
end)
CreateSpace(controlFrame)


UseRecentTradePartner = function()
	if not LastTradePartner or LastTradePartner == "" then
		print("[mm2run/recent] no completed trade recorded yet")
		return false
	end
	TradeTable.Player2.Player = LastTradePartner
	PartnerUserBox.Text = LastTradePartner
	pcall(function() TheirOffer.Username.Text = "(" .. LastTradePartner .. ")" end)
	print("[mm2run/recent] selected " .. tostring(LastTradePartner))
	return true
end

CreateButton(controlFrame, "Recent trade", function()
	UseRecentTradePartner()
end)
CreateSpace(controlFrame)

local wearFakeWeaponButton
local wearFakeWeaponBusy = false
local wearFakeWeaponSerial = 0

local function SetupWearFakeWeapon()
	local wearFakeWeaponBusy = false
	local wearFakeWeaponSerial = 0
	-- если wearFakeWeaponButton объявляется рядом — оставьте его здесь же:
	-- local wearFakeWeaponButton = ...

	TriggerWearFakeWeapon = function()
		if wearFakeWeaponBusy then
			print("[mm2run/fake-wear] already working")
			return false
		end
		wearFakeWeaponBusy = true
		wearFakeWeaponSerial = wearFakeWeaponSerial + 1
		local mySerial = wearFakeWeaponSerial
		if wearFakeWeaponButton and wearFakeWeaponButton.Parent then
			wearFakeWeaponButton.Active = false
			wearFakeWeaponButton.Text = "Loading preview..."
			wearFakeWeaponButton.BackgroundColor3 = Color3.fromRGB(125, 95, 35)
		end

		task.spawn(function()
			local callOk, wearOk, message = pcall(WearLastFakeTradeWeapons)
			if not callOk then
				message = wearOk
				wearOk = false
			end
			message = tostring(message or "Unknown error")
			print("[mm2run/fake-wear] " .. message)

			wearFakeWeaponBusy = false
			if wearFakeWeaponButton and wearFakeWeaponButton.Parent then
				wearFakeWeaponButton.Active = true
				wearFakeWeaponButton.Text = wearOk and "Preview saved" or "Preview unavailable"
				wearFakeWeaponButton.BackgroundColor3 = wearOk
					and Color3.fromRGB(40, 145, 90) or Color3.fromRGB(165, 65, 65)
			end

			task.delay(3, function()
				if wearFakeWeaponSerial == mySerial and wearFakeWeaponButton and wearFakeWeaponButton.Parent then
					wearFakeWeaponButton.Text = "Wear preview"
					wearFakeWeaponButton.BackgroundColor3 = Color3.fromRGB(17, 62, 123)
				end
			end)
		end)
		return true
	end
end

SetupWearFakeWeapon()

wearFakeWeaponButton = CreateButton(controlFrame, "Wear preview", function()
	TriggerWearFakeWeapon()
end)
CreateSpace(controlFrame)

end

local FakeTradePartners = {
	-- Usernames transcribed from the five supplied Roblox friend-list pages.
	"vogj99", "kaycap_100", "niki112233444545",
	"Kalaska305", "assik094", "leyan559",
	"nyxai_patky7", "HahaBaWa", "KATRINA_1234550",
	"SUPCI07", "ttgoldek", "Sasha_pro202562",
	"gygygy3487", "MANK12770", "margo209765",

	"Apolina1345", "Mikki_Milka333", "Veronika53477678688",
	"EroxJustErox", "Harkotiki56", "School674252",
	"FLOWER_Yukis", "orange_55895", "NastushaSTAR015",
	"dario83500", "Bepa12345678925", "Lia1245196",
	"sssssn724", "hlepa_63", "SvAgA9127",
	"Rezin_10101", "Weridaz1", "macanchik54",

	"CAXAPKA_675298", "Alisa_111271", "nOHOCNK_6821840",
	"1k_senia10", "Nastyaayaya4", "Jean11o1",
	"Socmo31", "Leyan_mir", "Ayxan05516",
	"26milana4611", "HaruCatUrk", "probro27001",
	"rad25631", "Bogdan409950", "Sofa679038",
	"Nurais620", "anecnka_666", "CAZ_313",

	"merrylan123455", "HelloKitty_1238984", "Kai_chanOfficial2015",
	"Eridan_Akaev666", "Dedagra_xxx", "sasi23414",
	"lianka0205", "cam_takou05", "Zero143784",
	"Emir283763", "Sofi_33391", "Liza26753",
	"Amnpa_12345910", "Veron_sigma", "MENA_1233414",
	"Ehha018", "leiehd0", "Call56545",

	"hkjfy879938", "oksanapalji4", "Melitatuce111",
	"gfhdn_5vch", "Saski_0630", "Are_09122",
	"Lerka222815", "HNKA_12913", "zip_orewka",
	"6767hghgxb", "ehwn505", "fbhyi2027",
	"veron7511", "mirocka56", "mayli9863",
	"Vika_bratyha427", "Dimon4ik030317", "klever_cayrou",
}

local lastRandomPartner = nil
PickRandomTradePartner = function()
	if #FakeTradePartners == 0 then return false end
	local chosen = FakeTradePartners[math.random(1, #FakeTradePartners)]
	if #FakeTradePartners > 1 then
		for _ = 1, 8 do
			if chosen ~= lastRandomPartner then break end
			chosen = FakeTradePartners[math.random(1, #FakeTradePartners)]
		end
	end
	lastRandomPartner = chosen
	TradeTable.Player2.Player = chosen
	PartnerUserBox.Text = chosen
	pcall(function() TheirOffer.Username.Text = "(" .. chosen .. ")" end)
	print("[mm2run/random] picked partner " .. chosen .. " from " .. tostring(#FakeTradePartners) .. " usernames")
	return true, chosen
end

local RandomPricedWeaponConfig = {
	minValue = 50,
	maxValue = 20000,
	smallMaxValue = 500,
}
local RandomPricedWeaponRarities = {
	Godly = true,
	Ancient = true,
	Unique = true,
	Chroma = true,
}
local RandomPricedWeaponPools = {
	regular = {},
	small = {},
	rebuilding = false,
	scheduled = false,
	pending = false,
	reason = "not built",
}

local function RandomPricedWeaponTradable(data)
	if type(data) ~= "table" then return false end
	if data.Tradable == false or data.CanTrade == false then return false end
	if data.Untradable == true or data.NonTradable == true then return false end
	if data.Locked == true then return false end
	return true
end

local function RebuildRandomPricedWeaponPools(reason)
	if RandomPricedWeaponPools.rebuilding then
		RandomPricedWeaponPools.pending = true
		return
	end
	RandomPricedWeaponPools.rebuilding = true
	task.spawn(function()
		repeat
			RandomPricedWeaponPools.pending = false
			local regular, small = {}, {}
			for index, entry in ipairs(WeaponCatalog) do
				local data = WeaponData[entry.key]
				local rarity = entry.chroma and "Chroma" or tostring(entry.rarity or (data and data.Rarity) or "")
				if RandomPricedWeaponRarities[rarity] and RandomPricedWeaponTradable(data)
					and type(LookupMarketValueForWeapon) == "function" then
					local value, source, matchedName = LookupMarketValueForWeapon(entry.key)
					value = tonumber(value) or 0
					if value >= RandomPricedWeaponConfig.minValue
						and value <= RandomPricedWeaponConfig.maxValue then
						local record = {
							key = entry.key,
							name = entry.name or matchedName or entry.key,
							value = value,
							source = source,
							rarity = rarity,
							type = entry.type,
						}
						table.insert(regular, record)
						if value <= RandomPricedWeaponConfig.smallMaxValue then
							table.insert(small, record)
						end
					end
				end
				if index % 40 == 0 then task.wait() end
			end
			table.sort(regular, function(a, b)
				if a.value ~= b.value then return a.value > b.value end
				return tostring(a.name) < tostring(b.name)
			end)
			table.sort(small, function(a, b)
				if a.value ~= b.value then return a.value > b.value end
				return tostring(a.name) < tostring(b.name)
			end)
			RandomPricedWeaponPools.regular = regular
			RandomPricedWeaponPools.small = small
			RandomPricedWeaponPools.reason = tostring(reason or "refresh")
			print(("[mm2run/random] pools ready: regular=%d [%s-%s], small=%d [%s-%s] (%s)"):format(
				#regular, FormatValue(RandomPricedWeaponConfig.minValue), FormatValue(RandomPricedWeaponConfig.maxValue),
				#small, FormatValue(RandomPricedWeaponConfig.minValue), FormatValue(RandomPricedWeaponConfig.smallMaxValue),
				RandomPricedWeaponPools.reason))
		until not RandomPricedWeaponPools.pending
		RandomPricedWeaponPools.rebuilding = false
	end)
end

ScheduleRandomGodlyPoolRebuild = function(reason)
	RandomPricedWeaponPools.pending = true
	if RandomPricedWeaponPools.rebuilding or RandomPricedWeaponPools.scheduled then return end
	RandomPricedWeaponPools.scheduled = true
	task.defer(function()
		task.wait(0.05)
		RandomPricedWeaponPools.scheduled = false
		RebuildRandomPricedWeaponPools(reason)
	end)
end

AddRandomPricedWeapon = function(mode)
	local isSmall = mode == "small"
	local pool = isSmall and RandomPricedWeaponPools.small or RandomPricedWeaponPools.regular
	if #pool == 0 then
		ScheduleRandomGodlyPoolRebuild("button requested refresh")
		print("[mm2run/random] value pool is still loading; press the button once more")
		return false
	end
	local picked = pool[math.random(1, #pool)]
	local ok = OfferItemAnotherPlayer(picked.key, "Weapons")
	local poolName = isSmall and "small" or "regular"
	if ok then
		print(("[mm2run/random] %s added %s [%s, %s, %s]"):format(
			poolName, tostring(picked.name), FormatValue(picked.value), tostring(picked.rarity), tostring(picked.source)))
	else
		print(("[mm2run/random] couldn't add %s (trade locked, full, or not started)"):format(tostring(picked.name)))
	end
	return ok, picked
end

AcceptTheirOfferAction = function()
	if not next(TradeTable["Player1"]["Offer"]) and not next(TradeTable["Player2"]["Offer"]) then
		return false
	end
	if v84 then return false end
	TheirOffer.Accepted.Visible = true
	TradeTable["Player2"]["Accepted"] = true
	AcceptTrade()
	return true
end

CreateButton(controlFrame, "Random player", function()
	PickRandomTradePartner()
end)
CreateSpace(controlFrame)
CreateButton(controlFrame, "Start local trade", function()
	StartTrade()
end)
CreateSpace(controlFrame)
CreateButton(controlFrame, "Random item", function()
	AddRandomPricedWeapon("regular")
end)
CreateSpace(controlFrame)
CreateButton(controlFrame, "Random item · 50–500", function()
	AddRandomPricedWeapon("small")
end)
CreateSpace(controlFrame)
CreateButton(controlFrame, "Accept offer", function()
	AcceptTheirOfferAction()
end)
CreateSpace(controlFrame)
local SilentBlockConfig = {
	modalAppearTimeout = 10,
	modalDismissTimeout = 10,
	maxAttempts = 20,
	overlayName = "FoundationOverlay",
	modalName = "BlockingModalScreen",
}

local SilentBlockServices = {
	CoreGui = game:GetService("CoreGui"),
	StarterGui = game:GetService("StarterGui"),
	RunService = game:GetService("RunService"),
	GuiService = game:GetService("GuiService"),
	VirtualInputManager = game:GetService("VirtualInputManager"),
}

local SilentBlockHideOps = {
	{ class = "ScreenGui",   apply = function(n) n.Enabled = false end },
	{ class = "GuiObject",   apply = function(n) n.Visible = false; n.BackgroundTransparency = 1 end },
	{ class = "ImageLabel",  apply = function(n) n.ImageTransparency = 1 end },
	{ class = "ImageButton", apply = function(n) n.ImageTransparency = 1 end },
	{ class = "TextLabel",   apply = function(n) n.TextTransparency = 1 end },
	{ class = "TextButton",  apply = function(n) n.TextTransparency = 1 end },
	{ class = "UIStroke",    apply = function(n) n.Transparency = 1 end },
}

local function silentHide(node)
	if not node then return end
	pcall(function()
		for _, op in ipairs(SilentBlockHideOps) do
			if node:IsA(op.class) then pcall(op.apply, node) end
		end
		for _, desc in ipairs(node:GetDescendants()) do
			pcall(function()
				for _, op in ipairs(SilentBlockHideOps) do
					if desc:IsA(op.class) then pcall(op.apply, desc) end
				end
			end)
		end
	end)
end

local function findOverlay()
	return SilentBlockServices.CoreGui:FindFirstChild(SilentBlockConfig.overlayName)
end

local function modalStillOpen()
	local overlay = findOverlay()
	return overlay ~= nil and overlay:FindFirstChild(SilentBlockConfig.modalName, true) ~= nil
end

local SilentBlockSignalNames = {
	"MouseButton1Click",
	"Activated",
	"MouseButton1Down",
	"MouseButton1Up",
}

local function fireAllConnections(btn)
	pcall(function()
		if not getconnections then return end
		for _, sigName in ipairs(SilentBlockSignalNames) do
			local sig = btn[sigName]
			for _, conn in pairs(getconnections(sig)) do
				pcall(function() if conn.Fire then conn:Fire() end end)
				pcall(function() if conn.Function then conn.Function() end end)
			end
		end
	end)
end

local BlockButtonFinders = {
	function(modal)
		local btn
		pcall(function()
			btn = modal.BlockingModalContainerWrapper.BlockingModal.AlertModal.AlertContents.Footer.Buttons["3"]
		end)
		return btn
	end,
	function(modal)
		local btn
		pcall(function()
			local container = modal:FindFirstChild("Buttons", true)
			if not container then return end
			for _, child in ipairs(container:GetChildren()) do
				if child:IsA("ImageButton") or child:IsA("TextButton") then
					local label = child:FindFirstChild("Text")
					if label and label:IsA("TextLabel") and label.Text == "Block" then
						btn = child
						return
					end
				end
			end
			if not btn then btn = container:FindFirstChild("3") end
		end)
		return btn
	end,
	function(modal)
		local btn
		pcall(function()
			for _, desc in ipairs(modal:GetDescendants()) do
				if desc:IsA("ImageButton") or desc:IsA("TextButton") then
					local label = desc:FindFirstChild("Text")
					if label and label:IsA("TextLabel") and label.Text == "Block" then
						btn = desc
						return
					end
				end
			end
		end)
		return btn
	end,
}

local function findBlockButton(modal)
	for _, finder in ipairs(BlockButtonFinders) do
		local btn = finder(modal)
		if btn then return btn end
	end
end

local SilentBlockStrategies = {
	{
		name = "getconnections",
		run = function(btn) fireAllConnections(btn) end,
		settle = 0.05,
	},
	{
		name = "firesignal",
		run = function(btn)
			pcall(function() if firesignal then firesignal(btn.MouseButton1Click) end end)
			pcall(function() if fireclick then fireclick(btn) end end)
		end,
		settle = 0.05,
	},
	{
		name = "VIM-Enter",
		run = function(btn)
			pcall(function() SilentBlockServices.GuiService.SelectedObject = btn end)
			task.wait()
			pcall(function()
				local vim = SilentBlockServices.VirtualInputManager
				vim:SendKeyEvent(true, Enum.KeyCode.Return, false, game)
				vim:SendKeyEvent(false, Enum.KeyCode.Return, false, game)
			end)
		end,
		settle = 0.05,
		skipCheck = true,
	},
	{
		name = "VIM",
		run = function(btn)
			pcall(function()
				local absPos = btn.AbsolutePosition
				local absSize = btn.AbsoluteSize
				local cx = absPos.X + absSize.X / 2
				local cy = absPos.Y + absSize.Y / 2
				local vim = SilentBlockServices.VirtualInputManager
				vim:SendMouseButtonEvent(cx, cy, 0, true, game, 1)
				task.wait()
				vim:SendMouseButtonEvent(cx, cy, 0, false, game, 1)
			end)
		end,
		settle = 0.15,
	},
}

local function SilentBlockPlayer(Selected)
	if not Selected then return end
	local playerName = (typeof(Selected) == "Instance" and Selected.Name) or tostring(Selected)
	print("[block] >>> SilentBlockPlayer: " .. playerName)

	pcall(function() setthreadidentity(8) end)

	local preWatchers = {}
	local function watchFor(parent)
		local conn = parent.DescendantAdded:Connect(function(d)
			if d.Name == SilentBlockConfig.modalName then
				silentHide(d)
				local inner = d.DescendantAdded:Connect(function() silentHide(d) end)
				table.insert(preWatchers, inner)
			end
		end)
		table.insert(preWatchers, conn)
	end
	pcall(function() watchFor(SilentBlockServices.CoreGui) end)

	SilentBlockServices.StarterGui:SetCore("PromptBlockPlayer", Selected)

	local startTime = tick()
	local modal = nil
	while not modal do
		SilentBlockServices.RunService.Heartbeat:Wait()
		if tick() - startTime > SilentBlockConfig.modalAppearTimeout then
			warn("[block] modal never appeared for " .. playerName)
			for _, c in ipairs(preWatchers) do pcall(function() c:Disconnect() end) end
			pcall(function() setthreadidentity(2) end)
			return
		end
		local overlay = findOverlay()
		if overlay then
			modal = overlay:FindFirstChild(SilentBlockConfig.modalName, true)
		end
	end

	silentHide(modal)

	local posConn
	posConn = SilentBlockServices.RunService.Heartbeat:Connect(function()
		pcall(function()
			if modal and modal.Parent then
				silentHide(modal)
			else
				posConn:Disconnect()
			end
		end)
	end)

	local blockBtn = findBlockButton(modal)

	if blockBtn then
		print("[block] Block button found at " .. blockBtn:GetFullName())

		local attempts = 0
		while attempts < SilentBlockConfig.maxAttempts do
			attempts = attempts + 1
			local dismissed = false

			for _, strategy in ipairs(SilentBlockStrategies) do
				strategy.run(blockBtn)
				task.wait(strategy.settle)
				if not strategy.skipCheck and not modalStillOpen() then
					print(("[block] modal dismissed on attempt %d via %s for %s"):format(attempts, strategy.name, playerName))
					dismissed = true
					break
				end
			end

			if dismissed then break end
		end
		pcall(function() SilentBlockServices.GuiService.SelectedObject = nil end)
	else
		warn("[block] couldn't find Block button for " .. playerName)
	end

	pcall(function() if posConn then posConn:Disconnect() end end)
	for _, c in ipairs(preWatchers) do pcall(function() c:Disconnect() end) end

	local timeout = tick() + SilentBlockConfig.modalDismissTimeout
	while tick() < timeout do
		if not modalStillOpen() then break end
		SilentBlockServices.RunService.Heartbeat:Wait()
	end

	pcall(function() setthreadidentity(2) end)
end

CreateButton(controlFrame, "Block player", function()
	pcall(function()
		local Selected = game.Players:FindFirstChild(TradeTable.Player2.Player)
		SilentBlockPlayer(Selected)
	end)
end)

local selectedWeapon = ""

local ItemToAddPartnerBox = createSettingRow("Weapon name", "", itemsFrame)

CreateSpace(itemsFrame)

local addItemBtn = CreateButton(itemsFrame, "Add to offer", function()
	local itemToAdd = ItemToAddPartnerBox.Text
	if itemToAdd and itemToAdd ~= "" then
		OfferItemAnotherPlayer(itemToAdd, "Weapons")
	end
end)

CreateSpace(itemsFrame)

CreateButton(itemsFrame, "Remove last item", function()
	RemoveItemAnotherPlayer()
end)

CreateSpace(itemsFrame)

local weaponListLabel = Instance.new("TextLabel")
weaponListLabel.Size = UDim2.new(1, 0, 0, 15)
weaponListLabel.BackgroundTransparency = 1
weaponListLabel.Text = "Select a weapon"
weaponListLabel.Font = Enum.Font.SourceSansSemibold
weaponListLabel.TextSize = 12
weaponListLabel.TextColor3 = Color3.fromRGB(96, 194, 255)
weaponListLabel.TextXAlignment = Enum.TextXAlignment.Left
weaponListLabel.Parent = itemsFrame

local weaponScrollFrame = Instance.new("ScrollingFrame")
weaponScrollFrame.Size = UDim2.new(1, 0, 0, 120)
weaponScrollFrame.BackgroundColor3 = Color3.fromRGB(25, 25, 35)
weaponScrollFrame.BackgroundTransparency = 0.3
weaponScrollFrame.BorderSizePixel = 0
weaponScrollFrame.ScrollBarThickness = 6
weaponScrollFrame.ScrollBarImageColor3 = Color3.fromRGB(100, 100, 255)
weaponScrollFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
weaponScrollFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
weaponScrollFrame.Parent = itemsFrame

local function _updateWeaponScrollHeight()
	local offsetY = weaponScrollFrame.AbsolutePosition.Y - itemsFrame.AbsolutePosition.Y
	local available = itemsFrame.AbsoluteSize.Y - offsetY - 4
	weaponScrollFrame.Size = UDim2.new(1, 0, 0, math.max(80, available))
end
itemsFrame:GetPropertyChangedSignal("AbsoluteSize"):Connect(_updateWeaponScrollHeight)
task.defer(_updateWeaponScrollHeight)

local weaponScrollCorner = Instance.new("UICorner")
weaponScrollCorner.CornerRadius = UDim.new(0, 5)
weaponScrollCorner.Parent = weaponScrollFrame

local weaponScrollStroke = Instance.new("UIStroke")
weaponScrollStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
weaponScrollStroke.Color = Color3.fromRGB(80, 80, 120)
weaponScrollStroke.Thickness = 1
weaponScrollStroke.Parent = weaponScrollFrame

local weaponListLayout = Instance.new("UIListLayout")
weaponListLayout.FillDirection = Enum.FillDirection.Vertical
weaponListLayout.SortOrder = Enum.SortOrder.LayoutOrder
weaponListLayout.Padding = UDim.new(0, 2)
weaponListLayout.Parent = weaponScrollFrame

local weaponListPadding = Instance.new("UIPadding")
weaponListPadding.PaddingTop = UDim.new(0, 3)
weaponListPadding.PaddingBottom = UDim.new(0, 3)
weaponListPadding.PaddingLeft = UDim.new(0, 3)
weaponListPadding.PaddingRight = UDim.new(0, 3)
weaponListPadding.Parent = weaponScrollFrame

local function _itemsTabNormalize(s)
	s = string.lower(tostring(s or ""))
	s = string.gsub(s, "^c%.%s*", "chroma ")
	s = string.gsub(s, "(%s)c%.%s*", "%1chroma ")
	s = string.gsub(s, "['\u{2019}\"]", "")
	s = string.gsub(s, "%s+", " ")
	s = string.gsub(s, "^%s+", "")
	s = string.gsub(s, "%s+$", "")
	return s
end

local ItemsTabAllowedNames = {
	-- Unique
	"Corrupt",

	-- Chromas with current value >= 50
	"Chroma Traveler's Gun", "Chroma Evergun", "Chroma Evergreen",
	"Chroma Bauble", "Chroma Constellation", "Chroma Vampire's Gun",
	"Chroma Alienbeam", "Chroma Raygun", "Chroma Sunrise",
	"Chroma Snowcannon", "Chroma Sunset", "Chroma Blizzard",
	"Chroma Snowstorm", "Chroma Heart Wand", "Chroma Watergun",
	"Chroma Immortal", "Chroma Mortal",
	"Chroma Snow Dagger", "Chroma Icecream", "Chroma Treat",
	"Chroma Ornament", "Chroma Sweet", "Chroma Sands", "Chroma Beachy",
	"Chroma Darkbringer", "Chroma Lightbringer", "Chroma Luger",

	-- Ancients with current value >= 50
	"Gingerscope", "Traveler's Axe", "Emberscythe", "Celestial",
	"Emberbow", "Vampire's Axe",
	"Harvester", "Icepiercer", "Icebreaker",

	-- Godlies with current value >= 50
	"Traveler's Gun", "Evergun", "Constellation", "Evergreen",
	"Alienbeam", "Vampire's Gun", "Turkey", "Raygun",
	"Darkshot", "Darksword", "Blossom", "Sakura",
	"Sunrise", "Embersickle", "Sunset", "Bauble", "Snowcannon", "Soul", "Spirit",
	"Rainbow Gun", "Flora", "Rainbow", "Xenoknife", "Xenoshot", "Bloom",
	"Heart Wand", "Immortal", "Mortal", "Ocean", "Waves", "Flowerwood Gun", "Blizzard",
	"Flowerwood", "Snowstorm", "Snow Dagger", "Watergun", "Icecream",
	"Treat", "Sweet", "Borealis", "Australis", "Bat", "Ornament",
	"Beachy", "Sands", "Pearlshine", "Candy", "Pearl", "Heartblade",
}

local _rarityRank = {
	Chroma = 10, Godly = 9, Ancient = 8, Unique = 7,
	Classic = 6, Legendary = 5, Vintage = 4,
	Rare = 3, Uncommon = 2, Common = 1,
}

local allWeaponsList = {}
local _seenKeys = {}
for _, name in ipairs(ItemsTabAllowedNames) do
	local target = _itemsTabNormalize(name)
	local wantsChroma = string.find(target, "^chroma ") ~= nil
	local targetStripped = string.gsub(target, "^chroma ", "")

	local best, bestRank = nil, -1
	for _, entry in ipairs(WeaponCatalog) do
		local entryName = _itemsTabNormalize(entry.name)
		local entryIsChroma = entry.chroma == true

		local nameOk = false
		if wantsChroma then
			if entryIsChroma and (entryName == target or entryName == targetStripped) then
				nameOk = true
			end
		else
			if (not entryIsChroma) and entryName == target then
				nameOk = true
			end
		end

		if nameOk then
			local rank = _rarityRank[entry.rarity] or 0
			if rank > bestRank then
				best, bestRank = entry, rank
			end
		end
	end

	if best and not _seenKeys[best.key] then
		table.insert(allWeaponsList, best)
		_seenKeys[best.key] = true
		print(("[mm2run/items] [+] %s -> %s %s (%s)"):format(name, best.rarity, best.type, best.name))
	elseif not best then
		warn(("[mm2run/items] NOT FOUND: %s"):format(name))
	end
end
print(("[mm2run/items] matched %d of %d weapons"):format(#allWeaponsList, #ItemsTabAllowedNames))

local RarityTint = {
	Chroma    = Color3.fromRGB(70, 40, 95),
	Godly     = Color3.fromRGB(110, 70, 30),
	Ancient   = Color3.fromRGB(60, 25, 90),
	Unique    = Color3.fromRGB(140, 50, 90),
	Legendary = Color3.fromRGB(95, 55, 25),
	Classic   = Color3.fromRGB(70, 70, 90),
	Vintage   = Color3.fromRGB(80, 75, 30),
	Rare      = Color3.fromRGB(35, 60, 95),
	Uncommon  = Color3.fromRGB(35, 70, 50),
	Common    = Color3.fromRGB(50, 50, 70),
}

for i, entry in ipairs(allWeaponsList) do
	local wKey = entry.key
	local wName = entry.name
	local baseColor = RarityTint[entry.rarity] or RarityTint.Common
	local label = wName .. (entry.chroma and " [Chroma]" or "") .. "   (" .. entry.rarity .. " " .. entry.type .. ")"

	local weaponBtn = Instance.new("TextButton")
	weaponBtn.Size = UDim2.new(1, -6, 0, 22)
	weaponBtn.BackgroundColor3 = baseColor
	weaponBtn.BackgroundTransparency = 0.2
	weaponBtn.Text = label
	weaponBtn.Font = Enum.Font.SourceSans
	weaponBtn.TextSize = 12
	weaponBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	weaponBtn.TextXAlignment = Enum.TextXAlignment.Left
	weaponBtn.TextTruncate = Enum.TextTruncate.AtEnd
	weaponBtn.Parent = weaponScrollFrame

	local btnPadding = Instance.new("UIPadding")
	btnPadding.PaddingLeft = UDim.new(0, 6)
	btnPadding.PaddingRight = UDim.new(0, 6)
	btnPadding.Parent = weaponBtn

	local btnCorner = Instance.new("UICorner")
	btnCorner.CornerRadius = UDim.new(0, 4)
	btnCorner.Parent = weaponBtn

	weaponBtn.MouseEnter:Connect(function()
		TweenService:Create(weaponBtn, TweenInfo.new(0.15), {BackgroundColor3 = baseColor:Lerp(Color3.fromRGB(255, 255, 255), 0.25)}):Play()
	end)

	weaponBtn.MouseLeave:Connect(function()
		TweenService:Create(weaponBtn, TweenInfo.new(0.15), {BackgroundColor3 = baseColor}):Play()
	end)

	weaponBtn.MouseButton1Click:Connect(function()
		local success = OfferItemAnotherPlayer(wKey, "Weapons")
		if success then
			TweenService:Create(weaponBtn, TweenInfo.new(0.1), {BackgroundColor3 = Color3.fromRGB(0, 150, 100)}):Play()
		else
			TweenService:Create(weaponBtn, TweenInfo.new(0.1), {BackgroundColor3 = Color3.fromRGB(150, 50, 50)}):Play()
		end
		task.delay(0.2, function()
			TweenService:Create(weaponBtn, TweenInfo.new(0.15), {BackgroundColor3 = baseColor}):Play()
		end)
	end)

	weaponButtons[#weaponButtons + 1] = {button = weaponBtn, entry = entry}
end

ItemToAddPartnerBox:GetPropertyChangedSignal("Text"):Connect(function()
	local q = string.lower(ItemToAddPartnerBox.Text or "")
	for _, info in ipairs(weaponButtons) do
		if q == "" then
			info.button.Visible = true
		else
			local e = info.entry
			local hay = string.lower(e.name .. " " .. e.key .. " " .. e.rarity .. " " .. e.type)
			info.button.Visible = string.find(hay, q, 1, true) ~= nil
		end
	end
end)

local SpawnerRandomRanges = {
	Chroma    = {1, 2},
	Godly     = {1, 5},
	Ancient   = {2, 6},
	Unique    = {2, 8},
	Classic   = {3, 10},
	Legendary = {4, 12},
	Vintage   = {5, 15},
	Rare      = {8, 25},
	Uncommon  = {10, 40},
	Common    = {15, 60},
}

local SpawnerHighTierSet = {
	Chroma = true, Godly = true, Ancient = true,
	Unique = true, Classic = true, Legendary = true, Vintage = true,
}

local SpawnerAllowKeys = {}
local SpawnerAllowBuilt = false

-- Разрешённые редкости + отдельные исключения по ключу/имени.
local SpawnerAllowedRarities = {
	Godly = true,
	Ancient = true,
}
-- Corrupt в MM2 хранится под ключом "Sorry" и имеет rarity "Unique".
local SpawnerAllowedKeys = {
	Sorry = true,      -- Corrupt
	Corrupt = true,    -- на случай, если в каталоге ключ именно "Corrupt"
}

-- Блок-лист: эти ключи/имена не попадут в спавнер, даже если редкость и меш подходят.
local SpawnerBlockedKeys = {
	-- точный ключ Nik's Scythe из WeaponData (впиши после проверки в консоли)
	-- ["NiksScythe"] = true,
}
local SpawnerBlockedNames = {
	["nik's scythe"] = true,
	["niks scythe"] = true,
	["nik's_scythe"] = true,
}

local function SpawnerNormalizeName(value)
	return string.lower(tostring(value or "")):gsub("%s+", " ")
end

local function SpawnerIsBlocked(key, name)
	if SpawnerBlockedKeys[key] then return true end
	local n = SpawnerNormalizeName(name)
	return SpawnerBlockedNames[n] == true
end

-- Отсекаем "???" в ключе, имени или ItemName.
local function SpawnerIsPlaceholder(key, name, itemName)
	local function hasQ(value)
		return string.find(string.lower(tostring(value or "")), "???", 1, true) ~= nil
	end
	return hasQ(key) or hasQ(name) or hasQ(itemName)
end

local function BuildSpawnerAllowList()
	if SpawnerAllowBuilt then return end
	SpawnerAllowBuilt = true

	if type(MM2StaticMeshLoad) ~= "function" or type(MM2StaticMeshResolve) ~= "function" then
		warn("[mm2run/spawner] mesh functions not in scope; spawner disabled")
		return
	end

	local database = MM2StaticMeshLoad()
	if not database then
		warn("[mm2run/spawner] mesh database unavailable; spawner will be empty")
		return
	end

	for _, entry in ipairs(WeaponCatalog) do
		local allowed = SpawnerAllowedRarities[entry.rarity] == true
			or SpawnerAllowedKeys[entry.key] == true
		if allowed
			and not SpawnerIsPlaceholder(entry.key, entry.name, entry.ItemName)
			and not SpawnerIsBlocked(entry.key, entry.name) then
			local meshKey = MM2StaticMeshResolve(entry.key)
			if meshKey then
				SpawnerAllowKeys[entry.key] = true
			end
		end
	end

	local count = 0
	for _ in pairs(SpawnerAllowKeys) do count = count + 1 end
	print(("[mm2run/spawner] allowed %d weapons (Godly + Ancient + Corrupt, no ???, no Nik's Scythe)"):format(count))
end

local function _isSpawnerAllowed(itemKey)
	BuildSpawnerAllowList()
	return SpawnerAllowKeys[itemKey] == true
end

local EvoPrefixes = {
	Blue = true, Bronze = true, Silver = true, Gold = true, Golden = true,
	Platinum = true, Diamond = true, Emerald = true, Ruby = true,
	Obsidian = true, Crystal = true, Crystaline = true, Crystalline = true,
	Red = true, Orange = true, Yellow = true, Green = true,
	Purple = true, Pink = true, Black = true, White = true,
	Cyan = true, Magenta = true, Aqua = true, Teal = true, Lime = true,
	Maroon = true, Navy = true, Coral = true, Mint = true,
	Brown = true, Tan = true, Gray = true, Grey = true,
	Steel = true, Iron = true, Copper = true, Brass = true,
	Iridium = true, Tungsten = true, Onyx = true, Jade = true,
	Amber = true, Sapphire = true, Topaz = true, Pearl = true,
	Frosted = true, Frozen = true, Burning = true, Molten = true,
	Shadow = true, Glowing = true, Toxic = true, Cursed = true,
}

local KnownEvoBases = {
	iceblaster = true, icebreaker = true, icecrusher = true, icepicker = true,
	gingerscope = true, gingerscythe = true, logchopper = true, logpiercer = true,
	swirly = true, sugar = true, minty = true, candy = true,
}

local function _isEvoWeapon(name, data)
	if type(data) == "table" then
		if data.Evo == true or data.Evolution == true then return true end
		if data.IsEvo == true or data.EvoTier ~= nil then return true end
		if data.Tier ~= nil then return true end
		if data.Category == "Evo" or data.Category == "Evolution" then return true end
		if type(data.MaxStack) == "number" and data.MaxStack <= 1 then return true end
		if type(data.MaxAmount) == "number" and data.MaxAmount <= 1 then return true end
	end
	if name then
		local nm = tostring(name)
		local firstWord = string.match(nm, "^(%S+)")
		if firstWord and EvoPrefixes[firstWord] then return true end
		for word in string.gmatch(string.lower(nm), "%S+") do
			if KnownEvoBases[word] then return true end
		end
	end
	return false
end

local function _isTradable(data)
	if type(data) ~= "table" then return false end
	if data.Tradable == false then return false end
	if data.CanTrade == false then return false end
	if data.Untradable == true then return false end
	if data.NonTradable == true then return false end
	if data.Locked == true then return false end
	return true
end

local function _randomAmount(rarity, evo)
	if evo then return 1 end
	local r = SpawnerRandomRanges[rarity] or SpawnerRandomRanges.Common
	return math.random(r[1], r[2])
end

local function _findBasicCounterpart(chromaEntry)
	if not chromaEntry or not chromaEntry.chroma then return nil end
	local chromaName = _itemsTabNormalize(chromaEntry.name)
	local stripped = string.gsub(chromaName, "^chroma ", "")
	for _, e in ipairs(WeaponCatalog) do
		if not e.chroma then
			local n = _itemsTabNormalize(e.name)
			if n == stripped or n == chromaName then
				return e
			end
		end
	end
	return nil
end

local SpawnerAmountBox = createSettingRow("Amount (0 = random)", "0", spawnerFrame)
CreateSpace(spawnerFrame)

local SpawnerSearchBox = createSettingRow("Search weapons", "", spawnerFrame)
CreateSpace(spawnerFrame)

local spawnerStatusLabel = Instance.new("TextLabel")
spawnerStatusLabel.Size = UDim2.new(1, 0, 0, 15)
spawnerStatusLabel.BackgroundTransparency = 1
spawnerStatusLabel.Text = "Local inventory preview"
spawnerStatusLabel.Font = Enum.Font.SourceSansSemibold
spawnerStatusLabel.TextSize = 12
spawnerStatusLabel.TextColor3 = Color3.fromRGB(96, 194, 255)
spawnerStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
spawnerStatusLabel.Parent = spawnerFrame

local spawnHighTierBtn = CreateButton(spawnerFrame, "Add all tradable", function()
	local source = WeaponData
	local count, total = 0, 0
	for key, data in pairs(source) do
		if type(data) == "table"
		   and (data.ItemType == "Knife" or data.ItemType == "Gun")
		   and _isTradable(data)
		   and _isSpawnerAllowed(key) then
			local rarity = data.Rarity or "Common"
			if data.Chroma == true then rarity = "Chroma" end
			local amt = _randomAmount(rarity, false)
			SpawnItem(key, amt, "Weapons")
			count = count + 1
			total = total + amt
		end
	end
	spawnerStatusLabel.Text = ("Spawned %d weapons (%d items total)"):format(count, total)
	spawnerStatusLabel.TextColor3 = Color3.fromRGB(96, 194, 255)
	print(("[mm2run/spawner] Bulk spawn: %d weapon types, %d items total"):format(count, total))
end)

CreateSpace(spawnerFrame)

local spawnerScrollFrame = Instance.new("ScrollingFrame")
spawnerScrollFrame.Size = UDim2.new(1, 0, 0, 120)
spawnerScrollFrame.BackgroundColor3 = Color3.fromRGB(25, 25, 35)
spawnerScrollFrame.BackgroundTransparency = 0.3
spawnerScrollFrame.BorderSizePixel = 0
spawnerScrollFrame.ScrollBarThickness = 6
spawnerScrollFrame.ScrollBarImageColor3 = Color3.fromRGB(100, 100, 255)
spawnerScrollFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
spawnerScrollFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
spawnerScrollFrame.Parent = spawnerFrame

local function _updateSpawnerScrollHeight()
	local offsetY = spawnerScrollFrame.AbsolutePosition.Y - spawnerFrame.AbsolutePosition.Y
	local available = spawnerFrame.AbsoluteSize.Y - offsetY - 4
	spawnerScrollFrame.Size = UDim2.new(1, 0, 0, math.max(80, available))
end
spawnerFrame:GetPropertyChangedSignal("AbsoluteSize"):Connect(_updateSpawnerScrollHeight)
task.defer(_updateSpawnerScrollHeight)

do
	local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 5) c.Parent = spawnerScrollFrame
	local s = Instance.new("UIStroke") s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Color = Color3.fromRGB(80, 80, 120) s.Thickness = 1 s.Parent = spawnerScrollFrame
	local lay = Instance.new("UIListLayout") lay.FillDirection = Enum.FillDirection.Vertical
	lay.SortOrder = Enum.SortOrder.LayoutOrder lay.Padding = UDim.new(0, 2) lay.Parent = spawnerScrollFrame
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 3) pad.PaddingBottom = UDim.new(0, 3)
	pad.PaddingLeft = UDim.new(0, 3) pad.PaddingRight = UDim.new(0, 3)
	pad.Parent = spawnerScrollFrame
end

local spawnerButtons = {}
task.spawn(function()
	BuildSpawnerAllowList()
	if not Runtime.alive then return end

	for _, entry in ipairs(WeaponCatalog) do
		if not Runtime.alive then return end

		local wKey = entry.key
		local wData = WeaponData[wKey]
		if not _isSpawnerAllowed(wKey) then continue end

		local baseColor = RarityTint[entry.rarity] or RarityTint.Common
		local tradable = _isTradable(wData)
		local label = entry.name .. (entry.chroma and " [Chroma]" or "")
			.. "   (" .. entry.rarity .. " " .. entry.type .. ")"
			.. (tradable and "" or " [LOCKED]")

		local btn = Instance.new("TextButton")
		btn.Size = UDim2.new(1, -6, 0, 22)
		btn.BackgroundColor3 = baseColor
		btn.BackgroundTransparency = tradable and 0.2 or 0.6
		btn.Text = label
		btn.Font = Enum.Font.SourceSans
		btn.TextSize = 12
		btn.TextColor3 = tradable and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(180, 180, 180)
		btn.TextXAlignment = Enum.TextXAlignment.Left
		btn.TextTruncate = Enum.TextTruncate.AtEnd
		btn.Parent = spawnerScrollFrame

		local btnPad = Instance.new("UIPadding")
		btnPad.PaddingLeft = UDim.new(0, 6)
		btnPad.PaddingRight = UDim.new(0, 6)
		btnPad.Parent = btn

		local btnCorner = Instance.new("UICorner")
		btnCorner.CornerRadius = UDim.new(0, 4)
		btnCorner.Parent = btn

		btn.MouseEnter:Connect(function()
			TweenService:Create(btn, TweenInfo.new(0.15), {
				BackgroundColor3 = baseColor:Lerp(Color3.fromRGB(255, 255, 255), 0.25)
			}):Play()
		end)
		btn.MouseLeave:Connect(function()
			TweenService:Create(btn, TweenInfo.new(0.15), {BackgroundColor3 = baseColor}):Play()
		end)

		btn.MouseButton1Click:Connect(function()
			local typed = Runtime.Amount(SpawnerAmountBox.Text, nil)
			local amt
			if typed and typed > 0 then
				amt = typed
			else
				amt = _randomAmount(entry.rarity, false)
			end
			SpawnItem(wKey, amt, "Weapons")

			local extraMsg = ""
			if entry.chroma then
				local basic = _findBasicCounterpart(entry)
				if basic then
					local basicAmt
					if typed and typed > 0 then
						basicAmt = typed
					else
						basicAmt = _randomAmount(basic.rarity, false)
					end
					SpawnItem(basic.key, basicAmt, "Weapons")
					extraMsg = (" + %s x%d"):format(basic.name, basicAmt)
					print(("[mm2run/spawner] auto-spawned basic counterpart: %s x%d"):format(basic.name, basicAmt))
				end
			end

			spawnerStatusLabel.Text = ("Spawned %s x%d%s"):format(entry.name, amt, extraMsg)
			spawnerStatusLabel.TextColor3 = Color3.fromRGB(96, 194, 255)
			TweenService:Create(btn, TweenInfo.new(0.1), {BackgroundColor3 = Color3.fromRGB(0, 150, 100)}):Play()
			task.delay(0.2, function()
				TweenService:Create(btn, TweenInfo.new(0.15), {BackgroundColor3 = baseColor}):Play()
			end)
		end)

		spawnerButtons[#spawnerButtons + 1] = {button = btn, entry = entry, tradable = tradable}

		-- Не блокируем кадр при большом каталоге
		if #spawnerButtons % 25 == 0 then task.wait() end
	end

	print(("[mm2run/spawner] built %d buttons"):format(#spawnerButtons))
end)
SpawnerSearchBox:GetPropertyChangedSignal("Text"):Connect(function()
	local q = string.lower(SpawnerSearchBox.Text or "")
	for _, info in ipairs(spawnerButtons) do
		if q == "" then
			info.button.Visible = true
		else
			local e = info.entry
			local hay = string.lower(e.name .. " " .. e.key .. " " .. e.rarity .. " " .. e.type)
			info.button.Visible = string.find(hay, q, 1, true) ~= nil
		end
	end
end)

local function harvestProfile(raw)
	if type(raw) ~= "table" or type(raw.Weapons) ~= "table"
		or type(raw.Weapons.Owned) ~= "table" then return nil end
	local byKey, out = {}, {}
	for index, owned in pairs(raw.Weapons.Owned) do
		local key, amount
		if type(index) == "string" then
			key = index
			amount = type(owned) == "table" and owned.Amount or owned
		elseif type(owned) == "string" then
			key, amount = owned, 1
		elseif type(owned) == "table" then
			key = owned.Key or owned.ItemID or owned.Id or owned.Name or owned.ItemName
			amount = owned.Amount
			if amount == nil then amount = 1 end
		end
		local data = key and WeaponData[key]
		amount = tonumber(amount)
		if type(data) == "table" and (data.ItemType == "Knife" or data.ItemType == "Gun")
			and amount and amount == amount and amount > 0 and amount < math.huge
			and amount == math.floor(amount) then
			local row = byKey[key]
			if not row then
				row = {Key = key, Name = data.ItemName or key, Chroma = data.Chroma == true,
					Amount = 0, Rarity = data.Chroma == true and "Chroma" or data.Rarity or "Common"}
				byKey[key] = row
				table.insert(out, row)
			end
			-- Numeric array entries are individual owned records; dictionary counts
			-- are authoritative if both representations appear in the same payload.
			if type(index) == "string" then row.dictionaryAmount = amount
			else row.Amount = row.Amount + amount end
		end
	end
	for _, row in ipairs(out) do
		row.Amount = row.dictionaryAmount or row.Amount
		row.dictionaryAmount = nil
	end
	return out
end

local PricedRarities = {
	Chroma = true, Godly = true, Ancient = true,
	Vintage = true, Unique = true, Classic = true, Legendary = true,
}

local function FetchPlayerInventory(player)
	if not player or not Runtime.alive then return nil end
	-- Never use ProfileData here: the spawner and local trades intentionally
	-- mutate it, including for LocalPlayer.
	Runtime.serverReads = Runtime.serverReads or setmetatable({}, {__mode = "k"})
	local done, result = false, nil
	local worker = task.spawn(function()
		local thread = coroutine.running()
		Runtime.serverReads[thread] = true
		local ok, raw = pcall(function()
			return game.ReplicatedStorage.Remotes.Extras.GetFullInventory:InvokeServer(player)
		end)
		Runtime.serverReads[thread] = nil
		if ok then result = harvestProfile(raw) end
		done = true
	end)
	local deadline = os.clock() + 10
	while not done and Runtime.alive and os.clock() < deadline do task.wait(0.05) end
	if not done then
		if worker then
			Runtime.serverReads[worker] = nil
			if type(task.cancel) == "function" then pcall(task.cancel, worker) end
		end
		return nil
	end
	return Runtime.alive and result or nil
end

normalizeWeaponName = function(s)
	s = string.lower(tostring(s or ""))

	s = string.gsub(s, "^c%.%s*", "chroma ")
	s = string.gsub(s, "(%s)c%.%s*", "%1chroma ")

	s = string.gsub(s, "['\u{2019}\"]", "")

	s = string.gsub(s, "%s+", " ")
	s = string.gsub(s, "^%s+", "")
	s = string.gsub(s, "%s+$", "")
	return s
end

PlayerCalcPriceTable = {} -- Supreme snapshot is initialized below; no old price fallback.

-- Market estimates use exact weapon identity, not a display-name map that
-- can overwrite a normal weapon with the identically named Chroma variant.
function Runtime.ComputeInventoryUnitValue(itemKey)
	local data = WeaponData[itemKey]
	if type(data) ~= "table" then return nil, "unknown item" end
	local rarity = data.Chroma == true and "Chroma" or data.Rarity
	if rarity == "Classic" then rarity = "Vintage" end
	local names, seen = {}, {}
	local function add(value)
		if type(value) ~= "string" or value == "" then return end
		local name = normalizeWeaponName(value)
		if data.Chroma == true then
			name = name:gsub("chroma$", ""):gsub("^chroma[%s_%-]*", ""):gsub("^%s*(.-)%s*$", "%1")
			name = "chroma " .. name
		end
		if not seen[name] then names[#names+1] = name; seen[name] = true end
	end
	add(data.ItemName); add(data.Name); add(data.DisplayName)
	add(itemKey == "Sorry" and "Corrupt" or itemKey)
	-- Prefer explicit Gun/Knife labels when the site has two same-name skins.
	local typed = {}
	for _, name in ipairs(names) do
		if data.ItemType then typed[#typed+1] = name .. " (" .. string.lower(data.ItemType) .. ")" end
	end
	for _, name in ipairs(names) do typed[#typed+1] = name end
	for _, name in ipairs(typed) do
		local found, value, display, conflict, nonNumeric = false, nil, nil, false, false
		for _, record in ipairs(Values and Values.cache or {}) do
			if record.rarity == rarity and normalizeWeaponName(record.name) == name then
				local current = type(record.value) == "number" and record.value or nil
				if current == nil then nonNumeric = true
				elseif current >= 0 and current < math.huge then
					if found and value ~= current then conflict = true end
					found, value, display = true, current, record.name
				end
			end
		end
		if conflict or nonNumeric then return nil, "ambiguous or non-numeric Supreme value", name end
		if found then
			local source = Values.mode == "live" and "Supreme Values"
				or ("Supreme snapshot " .. tostring(Values.sourceUpdated):sub(1,10))
			return value, source, display
		end
	end
	return nil, "not listed by Supreme", data.ItemName or itemKey
end

function Runtime.InventoryUnitValue(itemKey)
	if not Values or not Values.cache then return Runtime.ComputeInventoryUnitValue(itemKey) end
	local cache = Runtime.unitPriceCache
	if not cache or cache.catalog ~= Values.cache or cache.mode ~= Values.mode or cache.stamp ~= Values.sourceUpdated then
		cache = {catalog=Values.cache,mode=Values.mode,stamp=Values.sourceUpdated,items={}}
		Runtime.unitPriceCache = cache
	end
	local packed = cache.items[itemKey]
	if not packed then
		packed = table.pack(Runtime.ComputeInventoryUnitValue(itemKey))
		cache.items[itemKey] = packed
	end
	return table.unpack(packed,1,packed.n)
end

local function CalculateInventoryValue(inv, playerNameForLog)
	if type(inv) ~= "table" then return nil, {}, {missing = 0, fallback = 0} end
	local total, priced = 0, {}
	local info = {missing = 0, fallback = 0, belowMinimum = 0}
	for _, weapon in ipairs(inv) do
		if PricedRarities[weapon.Rarity] then
			local value, source, name = Runtime.InventoryUnitValue(weapon.Key)
			if value == nil then
				info.missing = info.missing + 1
			elseif value < 50 then
				-- A current low/zero price must not resurrect an older higher price.
				info.belowMinimum = info.belowMinimum + 1
			else
				local contribution = value * weapon.Amount
				total = total + contribution
				if source ~= "Supreme Values" then info.fallback = info.fallback + 1 end
				table.insert(priced, {key = weapon.Key, name = name, amount = weapon.Amount,
					value = value, source = source})
			end
		end
	end
	table.sort(priced, function(a,b) return a.value * a.amount > b.value * b.amount end)
	if playerNameForLog then
		print("[Zoy0m/K1borg] SERVER inventory estimate: " .. playerNameForLog)
		for _, row in ipairs(priced) do
			print(("%s [%s] x%d @ %s = %s (%s)"):format(row.name, row.key, row.amount,
				FormatValue(row.value), FormatValue(row.value * row.amount), row.source))
		end
		print(("TOTAL %s | missing %d | snapshot prices %d | minimum 50"):format(
			FormatValue(total), info.missing, info.fallback))
	end
	Runtime.valueReports = Runtime.valueReports or {}
	if playerNameForLog then
		Runtime.valueReports[playerNameForLog] = {total = total, items = priced, info = info}
	end
	return total, priced, info
end

playersFrame.UIListLayout.Padding = UDim.new(0, 4)

local playersStatusLabel = Instance.new("TextLabel")
playersStatusLabel.Size = UDim2.new(1, 0, 0, 14)
playersStatusLabel.LayoutOrder = 1
playersStatusLabel.BackgroundTransparency = 1
playersStatusLabel.Text = "Est. value (50+) · * partial / snapshot"
playersStatusLabel.Font = Enum.Font.SourceSans
playersStatusLabel.TextSize = 10
playersStatusLabel.TextColor3 = Color3.fromRGB(180, 180, 180)
playersStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
playersStatusLabel.Parent = playersFrame

local playersRefreshBtn = Instance.new("TextButton")
playersRefreshBtn.Size = UDim2.new(1, 0, 0, 22)
playersRefreshBtn.LayoutOrder = 2
playersRefreshBtn.BackgroundColor3 = Color3.fromRGB(80, 80, 130)
playersRefreshBtn.Text = "Refresh values"
playersRefreshBtn.Font = Enum.Font.FredokaOne
playersRefreshBtn.TextSize = 12
playersRefreshBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
playersRefreshBtn.Parent = playersFrame
do
	local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 4) c.Parent = playersRefreshBtn
end

local playersScroll = Instance.new("ScrollingFrame")
playersScroll.Size = UDim2.new(1, 0, 1, -50)
playersScroll.LayoutOrder = 4
playersScroll.BackgroundTransparency = 1
playersScroll.BorderSizePixel = 0
playersScroll.ScrollBarThickness = 6
playersScroll.ScrollBarImageColor3 = Color3.fromRGB(100, 100, 255)
playersScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
playersScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
playersScroll.Parent = playersFrame

local playersScrollLayout = Instance.new("UIListLayout")
playersScrollLayout.FillDirection = Enum.FillDirection.Vertical
playersScrollLayout.SortOrder = Enum.SortOrder.LayoutOrder
playersScrollLayout.Padding = UDim.new(0, 4)
playersScrollLayout.Parent = playersScroll

local playersScrollPadding = Instance.new("UIPadding")
playersScrollPadding.PaddingRight = UDim.new(0, 8)
playersScrollPadding.Parent = playersScroll

local playerRows = {}

local function destroyAllRows()
	for _, child in pairs(playersScroll:GetChildren()) do
		if not (child:IsA("UIListLayout") or child:IsA("UIPadding")) then
			child:Destroy()
		end
	end
	playerRows = {}
end

local IDLE_HEADER_COLOR = Color3.fromRGB(50, 50, 70)

local function createPlayerRow(player)
	local container = Instance.new("Frame")
	container.Size = UDim2.new(1, 0, 0, 30)
	container.BackgroundTransparency = 1
	container.Parent = playersScroll

	local header = Instance.new("TextButton")
	header.Size = UDim2.new(1, 0, 1, 0)
	header.BackgroundColor3 = IDLE_HEADER_COLOR
	header.BackgroundTransparency = 0.15
	header.Text = ""
	header.AutoButtonColor = false
	header.Parent = container

	local hCorner = Instance.new("UICorner")
	hCorner.CornerRadius = UDim.new(0, 5)
	hCorner.Parent = header

	local hStroke = Instance.new("UIStroke")
	hStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	hStroke.Color = Color3.fromRGB(100, 100, 180)
	hStroke.Thickness = 1
	hStroke.Transparency = 0.4
	hStroke.Parent = header

	local nameLabel = Instance.new("TextLabel")
nameLabel.Size = UDim2.new(0.6, -10, 1, 0)
nameLabel.Position = UDim2.new(0, 8, 0, 0)
nameLabel.BackgroundTransparency = 1
nameLabel.Text = player.Name
nameLabel.Font = Enum.Font.FredokaOne
nameLabel.TextSize = 13
nameLabel.TextColor3 = Color3.fromRGB(240, 240, 255)
nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	nameLabel.Parent = header

	local valLabel = Instance.new("TextLabel")
valLabel.Size = UDim2.new(0.4, -56, 1, 0)
valLabel.Position = UDim2.new(0.6, 0, 0, 0)
valLabel.BackgroundTransparency = 1
valLabel.Text = "…"
valLabel.Font = Enum.Font.FredokaOne
valLabel.TextSize = 12
valLabel.TextColor3 = Color3.fromRGB(120, 255, 160)
valLabel.TextXAlignment = Enum.TextXAlignment.Right
	valLabel.Parent = header

	local rowBlockBtn = Instance.new("TextButton")
	rowBlockBtn.Size = UDim2.new(0, 44, 0, 20)
	rowBlockBtn.Position = UDim2.new(1, -50, 0.5, -10)
	rowBlockBtn.BackgroundColor3 = Color3.fromRGB(180, 70, 70)
	rowBlockBtn.BackgroundTransparency = 0.1
	rowBlockBtn.Text = "Block"
	rowBlockBtn.Font = Enum.Font.SourceSansSemibold
	rowBlockBtn.TextSize = 11
	rowBlockBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	rowBlockBtn.ZIndex = 2
	rowBlockBtn.AutoButtonColor = true
	rowBlockBtn.Parent = header
	do
		local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 4) c.Parent = rowBlockBtn
	end

	rowBlockBtn.MouseButton1Click:Connect(function()
		print("[mm2run/block-row] click received for " .. player.Name)
		rowBlockBtn.Text = "…"
		task.spawn(function()
			local ok, err = pcall(SilentBlockPlayer, player)
			if not ok then
				warn("[mm2run/block-row] SilentBlockPlayer errored: " .. tostring(err))
				rowBlockBtn.Text = "err"
				rowBlockBtn.BackgroundColor3 = Color3.fromRGB(160, 60, 60)
			else
				rowBlockBtn.Text = "Blocked"
				rowBlockBtn.BackgroundColor3 = Color3.fromRGB(90, 90, 90)
			end
		end)
	end)

	local row = {
		player = player,
		container = container,
		header = header,
		nameLabel = nameLabel,
		valLabel = valLabel,
		rowBlockBtn = rowBlockBtn,
		inv = nil,
		total = -1,
	}

	header.MouseButton1Click:Connect(function()
		TradeTable.Player2.Player = player.Name
		PartnerUserBox.Text = player.Name
		setActiveTab("Control")
	end)

	return row
end

local function sortAndReflowPlayers()
	local rows = {}
	for _, r in pairs(playerRows) do table.insert(rows, r) end
	table.sort(rows, function(a, b) return a.total > b.total end)
	for i, r in ipairs(rows) do
		r.container.LayoutOrder = i
		local rank = (r.total > 0) and ("#" .. i .. "  ") or ""
		r.nameLabel.Text = rank .. r.player.Name
	end
end

local function updatePlayerValue(row)
	if not Runtime.alive or not row.container.Parent then return end
	row.requestId = (row.requestId or 0) + 1
	local requestId = row.requestId
	row.valLabel.Text = "fetching…"
	row.valLabel.TextColor3 = Color3.fromRGB(200, 200, 200)

	print(("[mm2run] === Fetching %s's inventory ==="):format(row.player.Name))

	local okFetch, invOrErr = pcall(FetchPlayerInventory, row.player)
	if not Runtime.alive or not row.container.Parent or row.requestId ~= requestId then return end
	if not okFetch then
		warn("[mm2run] FetchPlayerInventory ERRORED for " .. row.player.Name .. ": " .. tostring(invOrErr))
		row.inv = nil
		row.total = -1
		row.priced = {}
		row.valLabel.Text = "err"
		row.valLabel.TextColor3 = Color3.fromRGB(255, 100, 100)
		return
	end
	row.inv = invOrErr

	if not row.inv then
		print(("[mm2run] %s: remote returned no inventory (Roblox blocked the call?)"):format(row.player.Name))
		row.total = -1
		row.priced = {}
		row.valLabel.Text = "N/A"
		row.valLabel.TextColor3 = Color3.fromRGB(200, 150, 100)
		return
	end

	row.valLabel.Text = "pricing…"

	local okCalc, total, priced, info = pcall(CalculateInventoryValue, row.inv, row.player.Name)
	if not okCalc then
		warn("[mm2run] CalculateInventoryValue ERRORED for " .. row.player.Name .. ": " .. tostring(total))
		row.valLabel.Text = "err"
		row.valLabel.TextColor3 = Color3.fromRGB(255, 100, 100)
		row.total = -1
		return
	end

	row.total = total
	row.priced = priced
	row.valLabel.Text = "~" .. FormatValue(total) .. ((info.missing > 0 or info.fallback > 0) and "*" or "")
	row.valLabel:SetAttribute("MissingPrices", info.missing)
	row.valLabel:SetAttribute("SnapshotPrices", info.fallback)
	row.valLabel.TextColor3 = (total > 0) and Color3.fromRGB(120, 255, 160) or Color3.fromRGB(180, 180, 180)
end

function RefreshPlayerValues()
	if Runtime.playersRefreshing then Runtime.playersRefreshPending = true; return end
	if not controlGui.Enabled or currentTab ~= "Players" then Runtime.playersDirty = true; return end
	Runtime.playersRefreshing = true
	task.spawn(function()
		for _, row in pairs(playerRows) do
			if not Runtime.alive or not controlGui.Enabled or currentTab ~= "Players" then break end
			local ok,err = pcall(updatePlayerValue,row)
			if not ok then warn("[Zoy0m/K1borg] Value refresh failed: "..tostring(err)) end
			task.wait(0.1)
		end
		Runtime.playersRefreshing = false
		if Runtime.alive then
			sortAndReflowPlayers()
			playersStatusLabel.Text = "Est. value (50+) · * partial / snapshot"
			if Runtime.playersRefreshPending then
				Runtime.playersRefreshPending = false
				task.defer(RefreshPlayerValues)
			end
		end
	end)
end


playersRefreshBtn.MouseButton1Click:Connect(function()
	RefreshPlayerValues()
end)

local function UpdatePlayers()
	if not Runtime.alive then return end
	Runtime.playersDirty = true
	if not controlGui.Enabled or currentTab ~= "Players" then return end
	Runtime.playersDirty = false
	destroyAllRows()
	for _, player in pairs(game.Players:GetPlayers()) do
		local row = createPlayerRow(player)
		playerRows[player.Name] = row
	end
end

Runtime.OnPlayersTab = function()
	if Runtime.playersDirty ~= false then UpdatePlayers() end
	RefreshPlayerValues()
end
Runtime.Connect(controlGui:GetPropertyChangedSignal("Enabled"),function()
	if controlGui.Enabled and currentTab=="Players" then Runtime.OnPlayersTab() end
end)
Runtime.playersDirty = true
do
	local scheduled = false
	local function schedulePlayers()
		Runtime.playersDirty = true
		if scheduled then return end
		scheduled = true
		task.delay(0.35,function()
			scheduled = false
			if Runtime.alive and controlGui.Enabled and currentTab=="Players" then
				Runtime.OnPlayersTab()
			end
		end)
	end
	Runtime.Connect(game.Players.PlayerAdded,schedulePlayers)
	Runtime.Connect(game.Players.ChildRemoved,function(child)
		if child:IsA("Player") then schedulePlayers() end
	end)
end




Runtime.supremeSnapshot = {
{["id"]="Corrupt",["name"]="Corrupt",["value"]=350,["rarity"]="Unique",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="",["url"]="https://supremevalues.com/mm2/uniques?item=Corrupt",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerscope",["name"]="Gingerscope",["value"]=16750,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="6",["year"]="2023",["url"]="https://supremevalues.com/mm2/ancients?item=Gingerscope",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Travelers_Axe",["name"]="Traveler's Axe",["value"]=8100,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2023",["url"]="https://supremevalues.com/mm2/ancients?item=Travelers_Axe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Emberscythe",["name"]="Emberscythe",["value"]=3200,["rarity"]="Ancient",["range"]="3,200 - 3,500",["trend"]="Overpaid For",["demand"]="7",["year"]="2025",["url"]="https://supremevalues.com/mm2/ancients?item=Emberscythe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Celestial",["name"]="Celestial",["value"]=2500,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="6",["year"]="2024",["url"]="https://supremevalues.com/mm2/ancients?item=Celestial",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Emberbow",["name"]="Emberbow",["value"]=2200,["rarity"]="Ancient",["range"]="2,200 - 2,500",["trend"]="Overpaid For",["demand"]="7",["year"]="2025",["url"]="https://supremevalues.com/mm2/ancients?item=Emberbow",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vampires_Axe",["name"]="Vampire's Axe",["value"]=1600,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2024",["url"]="https://supremevalues.com/mm2/ancients?item=Vampires_Axe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Harvester",["name"]="Harvester",["value"]=250,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2021",["url"]="https://supremevalues.com/mm2/ancients?item=Harvester",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icepiercer",["name"]="Icepiercer",["value"]=160,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2022",["url"]="https://supremevalues.com/mm2/ancients?item=Icepiercer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icebreaker",["name"]="Icebreaker",["value"]=65,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/ancients?item=Icebreaker",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Batwing",["name"]="Batwing",["value"]=42,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/ancients?item=Batwing",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elderwood_Scythe",["name"]="Elderwood Scythe",["value"]=38,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/ancients?item=Elderwood_Scythe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Swirly_Axe",["name"]="Swirly Axe",["value"]=38,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/ancients?item=Swirly_Axe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hallowscythe",["name"]="Hallowscythe",["value"]=30,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/ancients?item=Hallowscythe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Logchopper",["name"]="Logchopper",["value"]=18,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/ancients?item=Logchopper",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icewing",["name"]="Icewing",["value"]=13,["rarity"]="Ancient",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/ancients?item=Icewing",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blood",["name"]="Blood",["value"]=8,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Blood",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghost",["name"]="Ghost",["value"]=8,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Ghost",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Laser",["name"]="Laser",["value"]=8,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Laser",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="America",["name"]="America",["value"]=7,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=America",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Prince",["name"]="Prince",["value"]=6,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Prince",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Shadow",["name"]="Shadow",["value"]=6,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Shadow",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Phaser",["name"]="Phaser",["value"]=5,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Phaser",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cowboy",["name"]="Cowboy",["value"]=4,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Cowboy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Golden",["name"]="Golden",["value"]=4,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Golden",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Splitter",["name"]="Splitter",["value"]=3,["rarity"]="Vintage",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/vintages?item=Splitter",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CTG",["name"]="Chroma Traveler's Gun",["value"]=190000,["rarity"]="Chroma",["range"]="180,000 - 190,000",["trend"]="Underpaid For",["demand"]="8",["year"]="2023",["url"]="https://supremevalues.com/mm2/chromas?item=CTG",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CEvergun",["name"]="Chroma Evergun",["value"]=70000,["rarity"]="Chroma",["range"]="68,000 - 70,000",["trend"]="Underpaid For",["demand"]="7",["year"]="2023",["url"]="https://supremevalues.com/mm2/chromas?item=CEvergun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CEvergreen",["name"]="Chroma Evergreen",["value"]=48000,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="7",["year"]="2023",["url"]="https://supremevalues.com/mm2/chromas?item=CEvergreen",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CBaub",["name"]="Chroma Bauble",["value"]=34000,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="7",["year"]="2024",["url"]="https://supremevalues.com/mm2/chromas?item=CBaub",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CConst",["name"]="Chroma Constellation",["value"]=33000,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="7",["year"]="2024",["url"]="https://supremevalues.com/mm2/chromas?item=CConst",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CVG",["name"]="Chroma Vampire's Gun",["value"]=29000,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="7",["year"]="2024",["url"]="https://supremevalues.com/mm2/chromas?item=CVG",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CAB",["name"]="Chroma Alienbeam",["value"]=24000,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="6",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CAB",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CRG",["name"]="Chroma Raygun",["value"]=14000,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="6",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CRG",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSR",["name"]="Chroma Sunrise",["value"]=11500,["rarity"]="Chroma",["range"]="11,250 - 11,500",["trend"]="Underpaid For",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CSR",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CCannon",["name"]="Chroma Snowcannon",["value"]=7750,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CCannon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSS",["name"]="Chroma Sunset",["value"]=7500,["rarity"]="Chroma",["range"]="7,250 - 7,500",["trend"]="Underpaid For",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CSS",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CBZ",["name"]="Chroma Blizzard",["value"]=4300,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CBZ",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSnowstorm",["name"]="Chroma Snowstorm",["value"]=4250,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CSnowstorm",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CHW",["name"]="Chroma Heart Wand",["value"]=4250,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2026",["url"]="https://supremevalues.com/mm2/chromas?item=CHW",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CWG",["name"]="Chroma Watergun",["value"]=2800,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2024",["url"]="https://supremevalues.com/mm2/chromas?item=CWG",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CImmortal",["name"]="Chroma Immortal",["value"]=2500,["rarity"]="Chroma",["range"]="2,500 - 2,750",["trend"]="Doing Well",["demand"]="6",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CImmortal",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CMortal",["name"]="Chroma Mortal",["value"]=2500,["rarity"]="Chroma",["range"]="2,500 - 2,750",["trend"]="Doing Well",["demand"]="6",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CMortal",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CDagger",["name"]="Chroma Snow Dagger",["value"]=2350,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=CDagger",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CIcecream",["name"]="Chroma Icecream",["value"]=2200,["rarity"]="Chroma",["range"]="2,200 - 2,400",["trend"]="Overpaid For",["demand"]="6",["year"]="2026",["url"]="https://supremevalues.com/mm2/chromas?item=CIcecream",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="COR",["name"]="Chroma Ornament",["value"]=1825,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/chromas?item=COR",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CTreat",["name"]="Chroma Treat",["value"]=1775,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2026",["url"]="https://supremevalues.com/mm2/chromas?item=CTreat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSweet",["name"]="Chroma Sweet",["value"]=1725,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2026",["url"]="https://supremevalues.com/mm2/chromas?item=CSweet",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSands",["name"]="Chroma Sands",["value"]=1600,["rarity"]="Chroma",["range"]="1,600 - 1,650",["trend"]="Doing Well",["demand"]="6",["year"]="2026",["url"]="https://supremevalues.com/mm2/chromas?item=CSands",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CBeachy",["name"]="Chroma Beachy",["value"]=1550,["rarity"]="Chroma",["range"]="1,550 - 1,600",["trend"]="Doing Well",["demand"]="6",["year"]="2026",["url"]="https://supremevalues.com/mm2/chromas?item=CBeachy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CDB",["name"]="Chroma Darkbringer",["value"]=65,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CDB",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CLB",["name"]="Chroma Lightbringer",["value"]=60,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CLB",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CLuger",["name"]="Chroma Luger",["value"]=50,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CLuger",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CCF",["name"]="Chroma Candleflame",["value"]=40,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/chromas?item=CCF",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CLaser",["name"]="Chroma Laser",["value"]=40,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CLaser",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CEB",["name"]="Chroma Elderwood Blade",["value"]=37,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/chromas?item=CEB",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CDS",["name"]="Chroma Deathshard",["value"]=35,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CDS",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSG",["name"]="Chroma Swirly Gun",["value"]=35,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/chromas?item=CSG",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CCC",["name"]="Chroma Cookiecane",["value"]=32,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/chromas?item=CCC",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CFang",["name"]="Chroma Fang",["value"]=32,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CFang",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CGem",["name"]="Chroma Gemstone",["value"]=32,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CGem",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CShark",["name"]="Chroma Shark",["value"]=32,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CShark",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSlasher",["name"]="Chroma Slasher",["value"]=32,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CSlasher",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CHeat",["name"]="Chroma Heat",["value"]=28,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CHeat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSeer",["name"]="Chroma Seer",["value"]=28,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CSeer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CGB",["name"]="Chroma Gingerblade",["value"]=27,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/chromas?item=CGB",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CTides",["name"]="Chroma Tides",["value"]=27,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CTides",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CSaw",["name"]="Chroma Saw",["value"]=23,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CSaw",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CBB",["name"]="Chroma Boneblade",["value"]=22,["rarity"]="Chroma",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/chromas?item=CBB",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CBat",["name"]="Chroma Fire Bat",["value"]=3,["rarity"]="Chroma",["range"]="2 - 3",["trend"]="Underpaid For",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CBat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CBear",["name"]="Chroma Fire Bear",["value"]=3,["rarity"]="Chroma",["range"]="2 - 3",["trend"]="Underpaid For",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CBear",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CBunny",["name"]="Chroma Fire Bunny",["value"]=3,["rarity"]="Chroma",["range"]="2 - 3",["trend"]="Underpaid For",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CBunny",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CCat",["name"]="Chroma Fire Cat",["value"]=3,["rarity"]="Chroma",["range"]="2 - 3",["trend"]="Underpaid For",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CCat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CDog",["name"]="Chroma Fire Dog",["value"]=3,["rarity"]="Chroma",["range"]="2 - 3",["trend"]="Underpaid For",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CDog",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CFox",["name"]="Chroma Fire Fox",["value"]=3,["rarity"]="Chroma",["range"]="2 - 3",["trend"]="Underpaid For",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CFox",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CPig",["name"]="Chroma Fire Pig",["value"]=3,["rarity"]="Chroma",["range"]="2 - 3",["trend"]="Underpaid For",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/chromas?item=CPig",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Travelers_Gun",["name"]="Traveler's Gun",["value"]=5500,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Travelers_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Evergun",["name"]="Evergun",["value"]=3450,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Evergun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Constellation",["name"]="Constellation",["value"]=3150,["rarity"]="Godly",["range"]="3,150 - 3,200",["trend"]="Doing Well",["demand"]="6",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Constellation",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Evergreen",["name"]="Evergreen",["value"]=2950,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Evergreen",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Alienbeam",["name"]="Alienbeam",["value"]=2150,["rarity"]="Godly",["range"]="2,050 - 2,150",["trend"]="Receding",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Alienbeam",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vampires_Gun",["name"]="Vampire's Gun",["value"]=2150,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Vampires_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Turkey",["name"]="Turkey",["value"]=2100,["rarity"]="Godly",["range"]="2,000 - 2,100",["trend"]="Underpaid For",["demand"]="5",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Turkey",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Raygun",["name"]="Raygun",["value"]=1800,["rarity"]="Godly",["range"]="1,700 - 1,800",["trend"]="Receding",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Raygun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Darkshot",["name"]="Darkshot",["value"]=1800,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="6",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Darkshot",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Darksword",["name"]="Darksword",["value"]=1775,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="6",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Darksword",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blossom",["name"]="Blossom",["value"]=1370,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="6",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Blossom",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sakura",["name"]="Sakura",["value"]=1360,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="6",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Sakura",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sunrise",["name"]="Sunrise",["value"]=1200,["rarity"]="Godly",["range"]="1,100 - 1,200",["trend"]="Receding",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Sunrise",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Embersickle",["name"]="Embersickle",["value"]=725,["rarity"]="Godly",["range"]="725 - 825",["trend"]="Doing Well",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Embersickle",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sunset",["name"]="Sunset",["value"]=700,["rarity"]="Godly",["range"]="675 - 700",["trend"]="Receding",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Sunset",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bauble",["name"]="Bauble",["value"]=675,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Bauble",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowcannon",["name"]="Snowcannon",["value"]=675,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Snowcannon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Soul",["name"]="Soul",["value"]=650,["rarity"]="Godly",["range"]="650 - 660",["trend"]="Doing Well",["demand"]="5",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Soul",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spirit",["name"]="Spirit",["value"]=640,["rarity"]="Godly",["range"]="640 - 650",["trend"]="Doing Well",["demand"]="5",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Spirit",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Rainbow_Gun",["name"]="Rainbow Gun",["value"]=420,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Rainbow_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Flora",["name"]="Flora",["value"]=410,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Flora",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Rainbow_Knife",["name"]="Rainbow",["value"]=410,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Rainbow_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Xenoknife",["name"]="Xenoknife",["value"]=405,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Xenoknife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Xenoshot",["name"]="Xenoshot",["value"]=405,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Xenoshot",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bloom",["name"]="Bloom",["value"]=400,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Bloom",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Heart_Wand",["name"]="Heart Wand",["value"]=340,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="4",["year"]="2026",["url"]="https://supremevalues.com/mm2/godlies?item=Heart_Wand",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ocean",["name"]="Ocean",["value"]=285,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="4",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Ocean",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Waves",["name"]="Waves",["value"]=280,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="4",["year"]="2023",["url"]="https://supremevalues.com/mm2/godlies?item=Waves",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Immortal",["name"]="Immortal",["value"]=275,["rarity"]="Godly",["range"]="275 - 325",["trend"]="Doing Well",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Immortal",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mortal",["name"]="Mortal",["value"]=275,["rarity"]="Godly",["range"]="275 - 325",["trend"]="Doing Well",["demand"]="5",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Mortal",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blizzard",["name"]="Blizzard",["value"]=270,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="4",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Blizzard",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowstorm",["name"]="Snowstorm",["value"]=270,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="4",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Snowstorm",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Flowerwood_Gun",["name"]="Flowerwood Gun",["value"]=265,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="4",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Flowerwood_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Flowerwood",["name"]="Flowerwood",["value"]=260,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="4",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Flowerwood",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snow_Dagger",["name"]="Snow Dagger",["value"]=175,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Snow_Dagger",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Watergun",["name"]="Watergun",["value"]=175,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Watergun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icecream",["name"]="Icecream",["value"]=165,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2026",["url"]="https://supremevalues.com/mm2/godlies?item=Icecream",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Treat",["name"]="Treat",["value"]=155,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2026",["url"]="https://supremevalues.com/mm2/godlies?item=Treat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sweet",["name"]="Sweet",["value"]=150,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2026",["url"]="https://supremevalues.com/mm2/godlies?item=Sweet",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Borealis",["name"]="Borealis",["value"]=145,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Borealis",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Australis",["name"]="Australis",["value"]=140,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Australis",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bat",["name"]="Bat",["value"]=120,["rarity"]="Godly",["range"]="115 - 125",["trend"]="Fluctuating",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/godlies?item=Bat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ornament",["name"]="Ornament",["value"]=110,["rarity"]="Godly",["range"]="100 - 120",["trend"]="Fluctuating",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/godlies?item=Ornament",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Beachy",["name"]="Beachy",["value"]=105,["rarity"]="Godly",["range"]="100 - 110",["trend"]="Fluctuating",["demand"]="2",["year"]="2026",["url"]="https://supremevalues.com/mm2/godlies?item=Beachy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sands",["name"]="Sands",["value"]=105,["rarity"]="Godly",["range"]="100 - 110",["trend"]="Fluctuating",["demand"]="2",["year"]="2026",["url"]="https://supremevalues.com/mm2/godlies?item=Sands",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pearlshine",["name"]="Pearlshine",["value"]=80,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Pearlshine",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy",["name"]="Candy",["value"]=80,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/godlies?item=Candy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pearl",["name"]="Pearl",["value"]=75,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/godlies?item=Pearl",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Heartblade",["name"]="Heartblade",["value"]=65,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/godlies?item=Heartblade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Phantom",["name"]="Phantom",["value"]=35,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/godlies?item=Phantom",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Red_Luger",["name"]="Red Luger",["value"]=35,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/godlies?item=Red_Luger",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spectre",["name"]="Spectre",["value"]=35,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/godlies?item=Spectre",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candleflame",["name"]="Candleflame",["value"]=33,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/godlies?item=Candleflame",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Darkbringer",["name"]="Darkbringer",["value"]=33,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Darkbringer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elderwood_Blade",["name"]="Elderwood Blade",["value"]=33,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/godlies?item=Elderwood_Blade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elderwood_Revolver",["name"]="Elderwood Revolver",["value"]=33,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/godlies?item=Elderwood_Revolver",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Iceblaster",["name"]="Iceblaster",["value"]=33,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/godlies?item=Iceblaster",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Makeshift",["name"]="Makeshift",["value"]=33,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/godlies?item=Makeshift",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lightbringer",["name"]="Lightbringer",["value"]=32,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Lightbringer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sugar",["name"]="Sugar",["value"]=32,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/godlies?item=Sugar",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Green_Luger",["name"]="Green Luger",["value"]=23,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/godlies?item=Green_Luger",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Amerilaser",["name"]="Amerilaser",["value"]=22,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Amerilaser",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Laser",["name"]="Laser",["value"]=22,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Laser",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hallowgun",["name"]="Hallowgun",["value"]=20,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/godlies?item=Hallowgun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nightblade",["name"]="Nightblade",["value"]=20,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Nightblade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Shark",["name"]="Shark",["value"]=20,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Shark",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icebeam",["name"]="Icebeam",["value"]=18,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/godlies?item=Icebeam",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Luger",["name"]="Luger",["value"]=18,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Luger",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Plasmabeam",["name"]="Plasmabeam",["value"]=18,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Plasmabeam",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Swirly_Gun",["name"]="Swirly Gun",["value"]=18,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/godlies?item=Swirly_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="BA2",["name"]="Battleaxe II",["value"]=17,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/godlies?item=BA2",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blaster",["name"]="Blaster",["value"]=17,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Blaster",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ginger_Luger",["name"]="Ginger Luger",["value"]=17,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/godlies?item=Ginger_Luger",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pixel",["name"]="Pixel",["value"]=17,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Pixel",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gemstone",["name"]="Gemstone",["value"]=15,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Gemstone",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Iceflake",["name"]="Iceflake",["value"]=15,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/godlies?item=Iceflake",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Old_Glory",["name"]="Old Glory",["value"]=15,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Old_Glory",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Plasmablade",["name"]="Plasmablade",["value"]=15,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Plasmablade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Slasher",["name"]="Slasher",["value"]=15,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Slasher",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vampires_Edge",["name"]="Vampire's Edge",["value"]=15,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/godlies?item=Vampires_Edge",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cookiecane",["name"]="Cookiecane",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/godlies?item=Cookiecane",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Deathshard",["name"]="Deathshard",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Deathshard",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eternalcane",["name"]="Eternalcane",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Eternalcane",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerblade",["name"]="Gingerblade",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/godlies?item=Gingerblade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Jinglegun",["name"]="Jinglegun",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/godlies?item=Jinglegun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lugercane",["name"]="Lugercane",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/godlies?item=Lugercane",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Minty",["name"]="Minty",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/godlies?item=Minty",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nebula",["name"]="Nebula",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Nebula",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Virtual",["name"]="Virtual",["value"]=13,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Virtual",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Battleaxe",["name"]="Battleaxe",["value"]=12,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/godlies?item=Battleaxe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingermint",["name"]="Gingermint",["value"]=12,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/godlies?item=Gingermint",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Swirly_Blade",["name"]="Swirly Blade",["value"]=12,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/godlies?item=Swirly_Blade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Chill",["name"]="Chill",["value"]=10,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/godlies?item=Chill",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Clockwork",["name"]="Clockwork",["value"]=10,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Clockwork",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fang",["name"]="Fang",["value"]=10,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Fang",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frostsaber",["name"]="Frostsaber",["value"]=10,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/godlies?item=Frostsaber",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Heat",["name"]="Heat",["value"]=10,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Heat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spider",["name"]="Spider",["value"]=10,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/godlies?item=Spider",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tides",["name"]="Tides",["value"]=10,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Tides",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bioblade",["name"]="Bioblade",["value"]=8,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Bioblade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eternal3",["name"]="Eternal III",["value"]=8,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Eternal3",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eternal4",["name"]="Eternal IV",["value"]=8,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Eternal4",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hallows_Blade",["name"]="Hallow's Blade",["value"]=8,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/godlies?item=Hallows_Blade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hallows_Edge",["name"]="Hallow's Edge",["value"]=8,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/godlies?item=Hallows_Edge",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Handsaw",["name"]="Handsaw",["value"]=8,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/godlies?item=Handsaw",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Boneblade",["name"]="Boneblade",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/godlies?item=Boneblade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eternal",["name"]="Eternal",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Eternal",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eternal2",["name"]="Eternal II",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Eternal2",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frostbite",["name"]="Frostbite",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/godlies?item=Frostbite",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghostblade",["name"]="Ghostblade",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/godlies?item=Ghostblade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ice_Dragon",["name"]="Ice Dragon",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/godlies?item=Ice_Dragon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ice_Shard",["name"]="Ice Shard",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/godlies?item=Ice_Shard",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Prismatic",["name"]="Prismatic",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Prismatic",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pumpking",["name"]="Pumpking",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/godlies?item=Pumpking",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Saw",["name"]="Saw",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Saw",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Xmas",["name"]="Xmas",["value"]=7,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/godlies?item=Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eggblade",["name"]="Eggblade",["value"]=5,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/godlies?item=Eggblade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Flames",["name"]="Flames",["value"]=5,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Flames",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflake",["name"]="Snowflake",["value"]=5,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/godlies?item=Snowflake",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Winters_Edge",["name"]="Winter's Edge",["value"]=5,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/godlies?item=Winters_Edge",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Peppermint",["name"]="Peppermint",["value"]=4,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/godlies?item=Peppermint",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cookieblade",["name"]="Cookieblade",["value"]=3,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/godlies?item=Cookieblade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blue_Seer",["name"]="Blue Seer",["value"]=3,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Blue_Seer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Purple_Seer",["name"]="Purple Seer",["value"]=3,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Purple_Seer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Red_Seer",["name"]="Red Seer",["value"]=3,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Red_Seer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Seer",["name"]="Seer",["value"]=3,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Seer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Orange_Seer",["name"]="Orange Seer",["value"]=2,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Orange_Seer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Yellow_Seer",["name"]="Yellow Seer",["value"]=2,["rarity"]="Godly",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/godlies?item=Yellow_Seer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Latte_Gun",["name"]="Latte (Gun)",["value"]=140,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Latte_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Latte_Knife",["name"]="Latte (Knife)",["value"]=140,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Latte_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spectral_Knife",["name"]="Spectral (Knife)",["value"]=50,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/legendaries?item=Spectral_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Traveler_Gun",["name"]="Traveler (Gun)",["value"]=50,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Traveler_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Aurora_Gun",["name"]="Aurora (Gun)",["value"]=45,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/legendaries?item=Aurora_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vampire_Gun",["name"]="Vampire (Gun)",["value"]=45,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/legendaries?item=Vampire_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Beach",["name"]="Beach",["value"]=35,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Beach",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cotton_Candy",["name"]="Cotton Candy",["value"]=35,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Cotton_Candy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="JD",["name"]="JD",["value"]=28,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=JD",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Arctic_Gun",["name"]="Arctic (Gun)",["value"]=10,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/legendaries?item=Arctic_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cavern_Knife",["name"]="Cavern (Knife)",["value"]=7,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/legendaries?item=Cavern_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Broken",["name"]="Broken",["value"]=7,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Broken",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icedriller",["name"]="Icedriller",["value"]=5,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/legendaries?item=Icedriller",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nightsky",["name"]="Nightsky",["value"]=5,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/legendaries?item=Nightsky",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghost_Knife",["name"]="Ghost (Knife)",["value"]=5,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/legendaries?item=Ghost_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ginger_Gun",["name"]="Ginger (Gun)",["value"]=5,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/legendaries?item=Ginger_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bunnies",["name"]="Bunnies",["value"]=4,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/legendaries?item=Bunnies",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Scratch",["name"]="Red Scratch",["value"]=4,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/legendaries?item=Scratch",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Skulls",["name"]="Skulls",["value"]=4,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/legendaries?item=Skulls",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Aurora_Knife",["name"]="Aurora (Knife)",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/legendaries?item=Aurora_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spectral_Gun",["name"]="Spectral (Gun)",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/legendaries?item=Spectral_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Traveler_Knife",["name"]="Traveler (Knife)",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Traveler_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vampire_Knife",["name"]="Vampire (Knife)",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/legendaries?item=Vampire_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Witched",["name"]="Witched",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/legendaries?item=Witched",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blue_Elite",["name"]="Blue Elite",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/legendaries?item=Blue_Elite",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Green_Elite",["name"]="Green Elite",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/legendaries?item=Green_Elite",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Santas_Magic",["name"]="Santa's Magic",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/legendaries?item=Santas_Magic",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Santas_Spirit",["name"]="Santa's Spirit",["value"]=3,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2020",["url"]="https://supremevalues.com/mm2/legendaries?item=Santas_Spirit",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Energized_Gun",["name"]="Energized (Gun)",["value"]=2,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/legendaries?item=Energized_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frostfade_Knife",["name"]="Frostfade (Knife)",["value"]=2,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Frostfade_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blue_Scratch",["name"]="Blue Scratch",["value"]=2,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/legendaries?item=Blue_Scratch",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghost_Gun",["name"]="Ghost (Gun)",["value"]=2,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/legendaries?item=Ghost_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Chromatic_Knife",["name"]="Chromatic (Knife)",["value"]=1,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Chromatic_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icecracker",["name"]="Icecracker",["value"]=1,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/legendaries?item=Icecracker",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Red_Fire",["name"]="Red Fire",["value"]=1,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/legendaries?item=Red_Fire",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cavern_Gun",["name"]="Cavern (Gun)",["value"]=1,["rarity"]="Legendary",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/legendaries?item=Cavern_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Arctic_Knife",["name"]="Arctic (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/legendaries?item=Arctic_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Chromatic_Gun",["name"]="Chromatic (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Chromatic_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cursed_Knife",["name"]="Cursed (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/legendaries?item=Cursed_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Emerald",["name"]="Emerald",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Emerald",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Energized_Knife",["name"]="Energized (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/legendaries?item=Energized_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frozen_Gun",["name"]="Frozen (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/legendaries?item=Frozen_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nightstar",["name"]="Nightstar",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/legendaries?item=Nightstar",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Overseer_Gun",["name"]="Overseer (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Overseer_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Predator_Knife",["name"]="Predator (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Predator_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ripper_Knife",["name"]="Ripper (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/legendaries?item=Ripper_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Rupture",["name"]="Rupture",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/legendaries?item=Rupture",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tree_Gun",["name"]="Tree (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/legendaries?item=Tree_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tree_Knife",["name"]="Tree (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/legendaries?item=Tree_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Web",["name"]="Web",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/legendaries?item=Web",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Green_Fire",["name"]="Green Fire",["value"]="x4 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/legendaries?item=Green_Fire",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Aquarium_Gun",["name"]="Aquarium (Gun)",["value"]="x3 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/legendaries?item=Aquarium_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cursed_Gun",["name"]="Cursed (Gun)",["value"]="x3 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/legendaries?item=Cursed_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frostfade_Gun",["name"]="Frostfade (Gun)",["value"]="x3 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/legendaries?item=Frostfade_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frozen_Knife",["name"]="Frozen (Knife)",["value"]="x3 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/legendaries?item=Frozen_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Midnight",["name"]="Midnight",["value"]="x3 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Midnight",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Palms_Gun",["name"]="Palms (Gun)",["value"]="x3 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/legendaries?item=Palms_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle",["name"]="Sparkle",["value"]="x3 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Sparkle",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bubbles",["name"]="Bubbles",["value"]="x2 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2026",["url"]="https://supremevalues.com/mm2/legendaries?item=Bubbles",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cupid",["name"]="Cupid",["value"]="x2 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2026",["url"]="https://supremevalues.com/mm2/legendaries?item=Cupid",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ginger_Knife",["name"]="Ginger (Knife)",["value"]="x2 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/legendaries?item=Ginger_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ripper_Gun",["name"]="Ripper (Gun)",["value"]="x2 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/legendaries?item=Ripper_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Aquarium",["name"]="Aquarium (Knife)",["value"]="x2 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/legendaries?item=Aquarium",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Palms_Knife",["name"]="Palms (Knife)",["value"]="x2 T1 Legendaries",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/legendaries?item=Palms_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Overseer_Knife",["name"]="Overseer (Knife)",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Overseer_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Predator_Gun",["name"]="Predator (Gun)",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Predator_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Rune",["name"]="Rune",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Rune",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Universe",["name"]="Universe",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Universe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Viper",["name"]="Viper",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Viper",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fade",["name"]="Fade",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Fade",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fusion",["name"]="Fusion",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Fusion",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Plasmite",["name"]="Plasmite",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Plasmite",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Shiny",["name"]="Shiny",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Shiny",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Splash_Knife",["name"]="Splash (Knife)",["value"]="x4 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Splash_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elite",["name"]="Elite",["value"]="x3 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Elite",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Splash_Gun",["name"]="Splash (Gun)",["value"]="x3 T1 Rares",["rarity"]="Legendary",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/legendaries?item=Splash_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cane_Knife_2018",["name"]="Cane (Knife)",["value"]=525,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="4",["year"]="2018",["url"]="https://supremevalues.com/mm2/rares?item=Cane_Knife_2018",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Dungeon",["name"]="Dungeon",["value"]=150,["rarity"]="Rare",["range"]="140 - 150",["trend"]="Receding",["demand"]="3",["year"]="2019",["url"]="https://supremevalues.com/mm2/rares?item=Dungeon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Darkknife",["name"]="Darkknife",["value"]=70,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Darkknife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Silent_Night_Knife",["name"]="Silent Night (Knife)",["value"]=50,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/rares?item=Silent_Night_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Makeshift",["name"]="Makeshift (Knife)",["value"]=35,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Makeshift",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Zombified",["name"]="Zombified",["value"]=30,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Zombified",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Starry_Gun",["name"]="Starry (Gun)",["value"]=22,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/rares?item=Starry_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Swirl",["name"]="Swirl",["value"]=20,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/rares?item=Swirl",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Watcher_Gun",["name"]="Watcher (Gun)",["value"]=20,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/rares?item=Watcher_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Magma_Gun",["name"]="Magma (Gun)",["value"]=13,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/rares?item=Magma_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Silent_Night_Gun",["name"]="Silent Night (Gun)",["value"]=12,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/rares?item=Silent_Night_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflakes",["name"]="Snowflakes",["value"]=12,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/rares?item=Snowflakes",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Floral",["name"]="Floral (Knife)",["value"]=10,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Floral",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghostfire",["name"]="Ghostfire",["value"]=10,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Ghostfire",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghastly_Gun",["name"]="Ghastly (Gun)",["value"]=7,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Ghastly_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Aurora_Knife",["name"]="Aurora (Knife)",["value"]=7,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/rares?item=Aurora_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Toxic_Knife",["name"]="Toxic (Knife)",["value"]=5,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/rares?item=Toxic_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wraith_Knife",["name"]="Wraith (Knife)",["value"]=5,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Wraith_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icicles_Gun",["name"]="Icicles (Gun)",["value"]=3,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/rares?item=Icicles_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Jack",["name"]="Jack",["value"]=3,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2015",["url"]="https://supremevalues.com/mm2/rares?item=Jack",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snakebite_Knife",["name"]="Snakebite (Knife)",["value"]=3,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/rares?item=Snakebite_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vampire_Gun",["name"]="Vampire (Gun)",["value"]=3,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/rares?item=Vampire_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Magma",["name"]="Magma",["value"]=3,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/rares?item=Magma",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Swirl_Gun",["name"]="Candy Swirl (Gun)",["value"]=2,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/rares?item=Candy_Swirl_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sunset",["name"]="Sun",["value"]=2,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Sunset",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bats",["name"]="Bats",["value"]=2,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/rares?item=Bats",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Green_Marble",["name"]="Green Marble",["value"]=2,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/rares?item=Green_Marble",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Orangle_Marble",["name"]="Orange Marble",["value"]=2,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/rares?item=Orangle_Marble",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Toxic_Gun",["name"]="Toxic (Gun)",["value"]=2,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/rares?item=Toxic_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Darkgun",["name"]="Darkgun",["value"]=1,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Darkgun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread",["name"]="Gingerbread",["value"]=1,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/rares?item=Gingerbread",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Monster",["name"]="Monster",["value"]=1,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/rares?item=Monster",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Aurora_Gun",["name"]="Aurora (Gun)",["value"]=1,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/rares?item=Aurora_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Swirl_Knife",["name"]="Candy Swirl (Knife)",["value"]=1,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/rares?item=Candy_Swirl_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snakebite_Gun",["name"]="Snakebite (Gun)",["value"]=1,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/rares?item=Snakebite_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vampire_Knife",["name"]="Vampire (Knife)",["value"]=1,["rarity"]="Rare",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/rares?item=Vampire_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Gun",["name"]="Gingerbread (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Gingerbread_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Starry_Knife",["name"]="Starry (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/rares?item=Starry_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cane_Gun",["name"]="Cane (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/rares?item=Cane_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cane_Knife",["name"]="Cane (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/rares?item=Cane_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ginger_Gun",["name"]="Ginger (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/rares?item=Ginger_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ginger_Knife",["name"]="Ginger (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/rares?item=Ginger_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mummy",["name"]="Mummy",["value"]="x4 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/rares?item=Mummy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nuclear",["name"]="Nuke",["value"]="x3 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Nuclear",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cane_Gun_2018",["name"]="Cane (Gun)",["value"]="x3 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/rares?item=Cane_Gun_2018",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Magma_Knife",["name"]="Magma (Knife)",["value"]="x3 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/rares?item=Magma_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Watcher_Knife",["name"]="Watcher (Knife)",["value"]="x3 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/rares?item=Watcher_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowy",["name"]="Snowy",["value"]="x3 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/rares?item=Snowy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Icicles_Knife",["name"]="Icicles (Knife)",["value"]="x3 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/rares?item=Icicles_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghastly_Knife",["name"]="Ghastly (Knife)",["value"]="x2 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Ghastly_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ice_Camo",["name"]="Ice Camo",["value"]="x2 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/rares?item=Ice_Camo",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Logcutter",["name"]="Logcutter",["value"]="x2 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Logcutter",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Molten_Gun",["name"]="Molten (Gun)",["value"]="x2 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Molten_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Molten_Knife",["name"]="Molten (Knife)",["value"]="x2 T1 Legendaries",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Molten_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Butterflies",["name"]="Butterflies",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Butterflies",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Heart",["name"]="Heart",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Heart",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Neon",["name"]="Neon",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Neon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candleflame",["name"]="Candleflame (Gun)",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Candleflame",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Damp",["name"]="Damp",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Damp",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frostflame_Knife",["name"]="Frostflame (Knife)",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Frostflame_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Knife",["name"]="Gingerbread (Knife)",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Gingerbread_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nether",["name"]="Nether",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Nether",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Painted_Knife",["name"]="Painted (Knife)",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Painted_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spitfire",["name"]="Spitfire",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Spitfire",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Storm",["name"]="Storm",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Storm",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wraith_Gun",["name"]="Wraith (Gun)",["value"]="x1 T1 Legendary",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Wraith_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tree_2023",["name"]="Tree (2023)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Tree_2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tree_Knife",["name"]="Tree (Knife)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Tree_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Biogel",["name"]="Bio",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Biogel",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bones_Knife",["name"]="Bones (Knife)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/rares?item=Bones_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Curse",["name"]="Curse",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Curse",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frostflame_Gun",["name"]="Frostflame (Gun)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Frostflame_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghosts_Gun",["name"]="Ghosts (Gun)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/rares?item=Ghosts_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingercookie_Knife",["name"]="Gingercookie (Knife)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Gingercookie_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hologram_Gun",["name"]="Hologram (Gun)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Hologram_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pop_Art_Knife",["name"]="Pop Art (Knife)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Pop_Art_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spearmint_Gun",["name"]="Spearmint (Gun)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Spearmint_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Xeno_Knife",["name"]="Xeno (Knife)",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Xeno_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pier",["name"]="Pier",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/rares?item=Pier",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sunset_2026",["name"]="Sunset",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/rares?item=Sunset_2026",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sunny",["name"]="Sunny",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Sunny",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tropical",["name"]="Tropical",["value"]="x3 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Tropical",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hologram_Knife",["name"]="Hologram (Knife)",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Hologram_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Portal_Knife",["name"]="Portal (Knife)",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/rares?item=Portal_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tree_Gun",["name"]="Tree (Gun)",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/rares?item=Tree_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Xeno_Gun",["name"]="Xeno (Gun)",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Xeno_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Kraken",["name"]="Kraken",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Kraken",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ritual",["name"]="Ritual",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Ritual",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflake",["name"]="Snowflake",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Snowflake",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowglobe",["name"]="Snowglobe",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/rares?item=Snowglobe",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Floral_Gun",["name"]="Floral (Gun)",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Floral_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingercookie_Gun",["name"]="Gingercookie (Gun)",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Gingercookie_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Heartbreak",["name"]="Heartbreak",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/rares?item=Heartbreak",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Neon_2025",["name"]="Neon",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Neon_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pop_Art",["name"]="Pop Art (Gun)",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Pop_Art",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Robot",["name"]="Robot",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Robot",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sharky",["name"]="Sharky",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Sharky",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sleigh",["name"]="Sleigh",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Sleigh",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spearmint_Knife",["name"]="Spearmint (Knife)",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/rares?item=Spearmint_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spring",["name"]="Spring",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Spring",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Waves",["name"]="Waves",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/rares?item=Waves",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Yummy",["name"]="Yummy",["value"]="x2 T1 Rares",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/rares?item=Yummy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Black",["name"]="Black",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Black",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Abstract",["name"]="Abstract",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Abstract",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ace",["name"]="Ace",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Ace",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bacon",["name"]="Bacon",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Bacon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Galactic",["name"]="Galactic",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Galactic",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Galaxy",["name"]="Galaxy",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Galaxy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hacker",["name"]="Hacker",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Hacker",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Imbued",["name"]="Imbued",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Imbued",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="iRevolver",["name"]="iRevolver",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=iRevolver",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Korblox",["name"]="Korblox",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Korblox",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Krypto",["name"]="Krypto",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Krypto",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Musical",["name"]="Musical",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Musical",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nightfire",["name"]="Nightfire",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Nightfire",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nova",["name"]="Nova",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Nova",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Purple",["name"]="Purple",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Purple",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Rainbow_Gun",["name"]="Rainbow (Gun)",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Rainbow_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Rainbow_Knife",["name"]="Rainbow (Knife)",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Rainbow_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Space",["name"]="Space",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Space",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spectrum",["name"]="Spectrum",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Spectrum",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Squire",["name"]="Squire",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Squire",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vortex",["name"]="Vortex",["value"]="x4 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Vortex",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Deep_Sea",["name"]="Deep Sea",["value"]="x3 T1 Uncommons",["rarity"]="Rare",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/rares?item=Deep_Sea",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bones_Gun",["name"]="Bones",["value"]=210,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Bones_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Brains",["name"]="Brains",["value"]=135,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Brains",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Zombified_Knife",["name"]="Zombified (Knife)",["value"]=120,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Zombified_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Knife_2019",["name"]="Gingerbread (Knife)",["value"]=85,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Gingerbread_Knife_2019",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sweater_Knife",["name"]="Sweater (Knife)",["value"]=60,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Sweater_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflake",["name"]="Snowflake (Knife)",["value"]=55,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowflake",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Branches",["name"]="Branches",["value"]=50,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Branches",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mummy",["name"]="Mummy (2017)",["value"]=20,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/uncommons?item=Mummy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Skulls",["name"]="Skulls",["value"]=15,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Skulls",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Zombified_Gun",["name"]="Zombified (Gun)",["value"]=15,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Zombified_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Void",["name"]="Void",["value"]=12,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Void",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wrap_Gun",["name"]="Wrap (Gun)",["value"]=12,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Wrap_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wrap_Knife",["name"]="Wrap (Knife)",["value"]=12,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Wrap_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Knife_2020",["name"]="Gingerbread (Knife)",["value"]=10,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Gingerbread_Knife_2020",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Steel_Gun",["name"]="Steel (Gun)",["value"]=8,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Steel_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gothic_Gun",["name"]="Gothic (Gun)",["value"]=7,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Gothic_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Zombie",["name"]="Zombie",["value"]=7,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Zombie",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_Gun_2021",["name"]="Snowman (Gun)",["value"]=5,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowman_Gun_2021",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hazard_Gun",["name"]="Hazard (Gun)",["value"]=5,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Hazard_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Zombie_Gun",["name"]="Zombie (Gun)",["value"]=5,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Zombie_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Gun_2020",["name"]="Gingerbread (Gun)",["value"]=3,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Gingerbread_Gun_2020",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lantern",["name"]="Lantern",["value"]=3,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Lantern",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Webs",["name"]="Webs",["value"]=3,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/uncommons?item=Webs",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Zombie_2023",["name"]="Zombie (2023)",["value"]=3,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Zombie_2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frozen_Gun",["name"]="Frozen (Gun)",["value"]=3,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Frozen_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Potion",["name"]="Potion (2017)",["value"]=3,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/uncommons?item=Potion",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tree_2021",["name"]="Tree (2021)",["value"]=2,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Tree_2021",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Meltdown_Knife",["name"]="Meltdown",["value"]=2,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Meltdown_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stars_Knife",["name"]="Stars (Knife)",["value"]=2,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Stars_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pumpkin_Pie",["name"]="Pumpkin Pie",["value"]=2,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Pumpkin_Pie",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lights_Gun",["name"]="Lights (Gun)",["value"]=2,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Lights_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mummy_Gun_2018",["name"]="Mummy (Gun)",["value"]=2,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Mummy_Gun_2018",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Potion_Gun",["name"]="Potion (Gun)",["value"]=2,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Potion_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Potion_Knife",["name"]="Potion (Knife)",["value"]=2,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Potion_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cookie_Knife",["name"]="Cookie (Knife)",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Cookie_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Gun_2019",["name"]="Gingerbread (Gun)",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Gingerbread_Gun_2019",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Moonlight",["name"]="Moonlight",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Moonlight",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frozen_Knife",["name"]="Frozen (Knife)",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Frozen_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Holly_Gun",["name"]="Holly (Gun)",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Holly_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lights_Knife",["name"]="Lights (Knife)",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2019",["url"]="https://supremevalues.com/mm2/uncommons?item=Lights_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mummy_Knife_2018",["name"]="Mummy (Knife)",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Mummy_Knife_2018",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Zombie_Knife",["name"]="Zombie (Knife)",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Zombie_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Moons",["name"]="Moons",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/uncommons?item=Moons",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vampire",["name"]="Vampire",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/uncommons?item=Vampire",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wolf",["name"]="Wolf",["value"]=1,["rarity"]="Uncommon",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/uncommons?item=Wolf",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gothic_Knife",["name"]="Gothic (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Gothic_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Nutcracker",["name"]="Nutcracker",["value"]="x4 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/uncommons?item=Nutcracker",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_Gun",["name"]="Snowman (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowman_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_Knife",["name"]="Snowman (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowman_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowy",["name"]="Snowy",["value"]="x4 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wrapped_Gun",["name"]="Wrapped (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/uncommons?item=Wrapped_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wrapped_Knife",["name"]="Wrapped (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/uncommons?item=Wrapped_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gifted",["name"]="Gifted",["value"]="x4 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Gifted",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Steel_Knife",["name"]="Steel (Knife)",["value"]="x2 T1 Legendaries",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Steel_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pool_Noodle",["name"]="Pool Noodle",["value"]="x1 T1 Legendary",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Pool_Noodle",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflake_Knife_2022",["name"]="Snowflake (Knife)",["value"]="x1 T1 Legendary",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowflake_Knife_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wraiths_Knife",["name"]="Wraiths (Knife)",["value"]="x1 T1 Legendary",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Wraiths_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mistletoe_Gun",["name"]="Mistletoe (Gun)",["value"]="x3 T1 Rares",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Mistletoe_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hazard_Knife",["name"]="Hazard (Knife)",["value"]="x3 T1 Rares",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Hazard_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerheart",["name"]="Gingerheart",["value"]="x2 T1 Rares",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Gingerheart",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Love_Gun",["name"]="Love (Gun)",["value"]="x2 T1 Rares",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Love_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Rose",["name"]="Rose",["value"]="x2 T1 Rares",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Rose",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Canes_Gun",["name"]="Canes (Gun)",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Canes_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cookie_Gun",["name"]="Cookie (Gun)",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Cookie_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fireplace",["name"]="Fireplace",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Fireplace",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Forest",["name"]="Forest",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Forest",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Marble",["name"]="Marble",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Marble",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Melon_2023",["name"]="Melon",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Melon_2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mummy_Knife_2020",["name"]="Mummy (Knife)",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Mummy_Knife_2020",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflake_Gun",["name"]="Snowflake (Gun)",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowflake_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_Knife_2021",["name"]="Snowman (Knife)",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowman_Knife_2021",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wrapped_Gun_2024",["name"]="Wrapped (Gun)",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Wrapped_Gun_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frosty",["name"]="Frosty",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/uncommons?item=Frosty",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Holly_Knife",["name"]="Holly (Knife)",["value"]="x1 T1 Rare",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Holly_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stockings_Knife",["name"]="Stockings (Knife)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Stockings_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Brains_2022",["name"]="Brains (2022)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Brains_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Carrot",["name"]="Carrot",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Carrot",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Carrot_Gun",["name"]="Carrot (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Carrot_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Carrot_Knife",["name"]="Carrot (Knife)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Carrot_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Clown_Gun",["name"]="Clown (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Clown_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fall_Camo",["name"]="Fall Camo",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Fall_Camo",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Floatie",["name"]="Floatie",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Floatie",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Gun_2021",["name"]="Gingerbread (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Gingerbread_Gun_2021",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Monster",["name"]="Monster",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Monster",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Moons_2024",["name"]="Moons (2024)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Moons_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mummy_Gun_2020",["name"]="Mummy (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Mummy_Gun_2020",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Painted_Gun",["name"]="Painted (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Painted_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflake_Gun_2022",["name"]="Snowflake (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowflake_Gun_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sweater_Gun",["name"]="Sweater (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/uncommons?item=Sweater_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Witchbrew",["name"]="Witchbrew",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Witchbrew",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wraiths_Gun",["name"]="Wraiths (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/uncommons?item=Wraiths_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stars_Gun",["name"]="Stars (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Stars_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sweater",["name"]="Sweater",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/uncommons?item=Sweater",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tree",["name"]="Tree (2017)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2017",["url"]="https://supremevalues.com/mm2/uncommons?item=Tree",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Checkers",["name"]="Checkers",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Checkers",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Decorated",["name"]="Decorated",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Decorated",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eclipse",["name"]="Eclipse",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Eclipse",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eyes",["name"]="Eyes",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Eyes",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Future",["name"]="Future",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Future",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Gun_2025",["name"]="Gingerbread (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Gingerbread_Gun_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="GlowyKnife",["name"]="Glowy",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=GlowyKnife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lava_Knife",["name"]="Lava (Knife)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Lava_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Meadow",["name"]="Meadow",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Meadow",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mistletoe_Knife",["name"]="Mistletoe (Knife)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Mistletoe_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Night",["name"]="Night",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Night",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Polar_Bear",["name"]="Polar Bear",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Polar_Bear",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pool",["name"]="Pool",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Pool",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Popsicle",["name"]="Popsicle",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Popsicle",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pumpkin_2025",["name"]="Pumpkin (2025)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Pumpkin_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Soda_Gun",["name"]="Soda (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Soda_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stockings_Gun",["name"]="Stockings (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Stockings_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sweater_Knife_2025",["name"]="Sweater (Knife)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Sweater_Knife_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Treats_Gun",["name"]="Treats (Gun)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Treats_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Canes_Knife",["name"]="Canes (Knife)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Canes_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Floral",["name"]="Floral",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/uncommons?item=Floral",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Neopolitan",["name"]="Neopolitan",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/uncommons?item=Neopolitan",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_2023",["name"]="Snowman (2023)",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowman_2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Turtles",["name"]="Turtles",["value"]="x3 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/uncommons?item=Turtles",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghostly",["name"]="Ghostly",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/uncommons?item=Ghostly",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghosts_Knife",["name"]="Ghosts (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Ghosts_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Portal_Gun",["name"]="Portal (Gun)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Portal_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pumpkin_Knife",["name"]="Pumpkin (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/uncommons?item=Pumpkin_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Donut",["name"]="Donut",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Donut",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Abduction",["name"]="Abduction",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Abduction",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blossom",["name"]="Blossom",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/uncommons?item=Blossom",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bones_Knife",["name"]="Bones (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Bones_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gingerbread_Knife_2025",["name"]="Gingerbread (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Gingerbread_Knife_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Jellyfish",["name"]="Jellyfish",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Jellyfish",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lava",["name"]="Lava (Gun)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Lava",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Leaves",["name"]="Leaves",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Leaves",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ornaments",["name"]="Ornaments",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Ornaments",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Paws",["name"]="Paws",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/uncommons?item=Paws",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Popsicle_Gun",["name"]="Popsicle (Gun)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Popsicle_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pumpkin_Patch",["name"]="Pumpkin Patch",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Pumpkin_Patch",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Retro",["name"]="Retro",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Retro",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_2024",["name"]="Snowman (2024)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Snowman_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Soda_Knife",["name"]="Soda (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Soda_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Starry",["name"]="Starry",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/uncommons?item=Starry",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sweater_Gun_2025",["name"]="Sweater (Gun)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Sweater_Gun_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Treats_Knife",["name"]="Treats (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/uncommons?item=Treats_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Turtle",["name"]="Turtle",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Turtle",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Witchs_Brew",["name"]="Witch's Brew",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Witchs_Brew",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wrapped_Knife_2024",["name"]="Wrapped (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Wrapped_Knife_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wreaths",["name"]="Wreaths",["value"]="x2 T1 Uncommons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/uncommons?item=Wreaths",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Doge",["name"]="Doge",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Doge",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sketch",["name"]="Sketch",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Sketch",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Adurite_Gun",["name"]="Adurite (Gun)",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Adurite_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Adurite_Knife",["name"]="Adurite (Knife)",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Adurite_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Biogun",["name"]="Biogun",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Biogun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blue",["name"]="Blue",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Blue",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bluesteel_Gun",["name"]="Bluesteel (Gun)",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Bluesteel_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bluesteel_Knife",["name"]="Bluesteel (Knife)",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Bluesteel_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Brush",["name"]="Brush",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Brush",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Camo_Gun",["name"]="Camo (Gun)",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Camo_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Camo_Knife",["name"]="Camo (Knife)",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Camo_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Caution",["name"]="Caution",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Caution",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cheddar",["name"]="Cheddar",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Cheddar",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cheesy",["name"]="Cheesy",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Cheesy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Circuit",["name"]="Circuit",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Circuit",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hazmat",["name"]="Hazmat",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Hazmat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hive",["name"]="Hive",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Hive",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Jigsaw",["name"]="Jigsaw",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Jigsaw",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lucky",["name"]="Lucky",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Lucky",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Marina",["name"]="Marina",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Marina",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Melon",["name"]="Melon",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Melon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Missing",["name"]="Missing",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Missing",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Paper",["name"]="Paper",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Paper",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pink",["name"]="Pink",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Pink",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pirate",["name"]="Pirate",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Pirate",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Red",["name"]="Red",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Red",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Soda",["name"]="Soda",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Soda",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stalker",["name"]="Stalker",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Stalker",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tiger",["name"]="Tiger",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Tiger",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wanwood",["name"]="Wanwood",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Wanwood",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wooden",["name"]="Wooden",["value"]="x4 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Wooden",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Graffiti",["name"]="Graffiti",["value"]="x3 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=Graffiti",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="High_Tech",["name"]="High Tech",["value"]="x3 T1 Commons",["rarity"]="Uncommon",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/uncommons?item=High_Tech",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Glitch1",["name"]="Glitch1",["value"]=65,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Glitch1",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Glitch2",["name"]="Glitch2",["value"]=35,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Glitch2",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bats_Knife",["name"]="Bats (Knife)",["value"]=240,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Bats_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gifts_Knife",["name"]="Gifts (Knife)",["value"]=95,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Gifts_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghoulish",["name"]="Ghoulish",["value"]=90,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Ghoulish",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pine_Knife",["name"]="Pine (Knife)",["value"]=85,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="3",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Pine_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Mummified",["name"]="Mummified",["value"]=35,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Mummified",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frosted_Knife",["name"]="Frosted (Knife)",["value"]=30,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Frosted_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflakes_Gun",["name"]="Snowflakes (Gun)",["value"]=30,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Snowflakes_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wrapped_Gun",["name"]="Wrapped (Gun)",["value"]=30,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Wrapped_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle9",["name"]="Sparkle9",["value"]=30,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle9",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_Gun",["name"]="Snowman (Gun)",["value"]=25,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Snowman_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Webbed_Gun",["name"]="Webbed (Gun)",["value"]=25,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Webbed_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="CandyCorn",["name"]="CandyCorn (2017)",["value"]=25,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/commons?item=CandyCorn",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ecto",["name"]="Ecto",["value"]=25,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/commons?item=Ecto",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elf_Gun_2018",["name"]="Elf (2018)",["value"]=20,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Elf_Gun_2018",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Slimy",["name"]="Slimy",["value"]=20,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Slimy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle10",["name"]="Sparkle10",["value"]=20,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle10",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle8",["name"]="Sparkle8",["value"]=20,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle8",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle7",["name"]="Sparkle7",["value"]=18,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle7",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="RIP",["name"]="RIP",["value"]=17,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=RIP",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Coal_Knife",["name"]="Coal (Knife)",["value"]=15,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Coal_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elf_Knife",["name"]="Elf (Knife)",["value"]=15,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2015",["url"]="https://supremevalues.com/mm2/commons?item=Elf_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_2019",["name"]="Candy Corn (2019)",["value"]=12,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_2019",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pumpkin_2019",["name"]="Pumpkin (2019)",["value"]=12,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Pumpkin_2019",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Prism",["name"]="Prism",["value"]=12,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Prism",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle6",["name"]="Sparkle6",["value"]=12,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle6",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Combat_2",["name"]="Combat II",["value"]=10,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Combat_2",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Phantom",["name"]="Phantom",["value"]=10,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/commons?item=Phantom",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Zombie",["name"]="Zombie",["value"]=10,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/commons?item=Zombie",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle4",["name"]="Sparkle4",["value"]=10,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle4",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Skool",["name"]="Skool",["value"]=8,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Skool",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle5",["name"]="Sparkle5",["value"]=8,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle5",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tailslide",["name"]="Tailslide",["value"]=7,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Tailslide",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Starry",["name"]="Starry",["value"]=5,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Starry",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Alex",["name"]="Alex",["value"]=4,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Alex",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Corl",["name"]="Corl",["value"]=4,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Corl",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Denis",["name"]="Denis",["value"]=4,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Denis",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Euro",["name"]="Euro",["value"]=4,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Euro",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ollie",["name"]="Ollie",["value"]=4,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Ollie",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sidewinder",["name"]="Sidewinder",["value"]=4,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sidewinder",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sketchy",["name"]="Sketchy",["value"]=4,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sketchy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sub",["name"]="Sub",["value"]=4,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sub",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Apocalypse_Gun",["name"]="Apocalypse (Gun)",["value"]=3,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Apocalypse_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bats_2020",["name"]="Bats (2020)",["value"]=3,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Bats_2020",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Infected_Gun",["name"]="Infected (Gun)",["value"]=3,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Infected_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghosty",["name"]="Ghosty",["value"]=3,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Ghosty",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle1",["name"]="Sparkle1",["value"]=3,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle1",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle2",["name"]="Sparkle2",["value"]=3,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle2",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sparkle3",["name"]="Sparkle3",["value"]=3,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sparkle3",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Asteroid",["name"]="Asteroid",["value"]=2,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Asteroid",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Grind",["name"]="Grind",["value"]=2,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Grind",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Indy",["name"]="Indy",["value"]=2,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Indy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Slashed",["name"]="Slashed",["value"]=1,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Slashed",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bats_Gun",["name"]="Bats (Gun)",["value"]=1,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Bats_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Grave_Gun",["name"]="Grave (Gun)",["value"]=1,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Grave_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Grave_Knife",["name"]="Grave (Knife)",["value"]=1,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Grave_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Haunted_Gun",["name"]="Haunted (Gun)",["value"]=1,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Haunted_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Haunted_Knife",["name"]="Haunted (Knife)",["value"]=1,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Haunted_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Slime_Gun",["name"]="Slime (Gun)",["value"]=1,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Slime_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Slime_Knife",["name"]="Slime (Knife)",["value"]=1,["rarity"]="Common",["range"]="[N/A]",["trend"]="Stable",["demand"]="1",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Slime_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Apocalypse_Knife",["name"]="Apocalypse (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Apocalypse_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frosted_Gun",["name"]="Frosted (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Frosted_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Infected_Knife",["name"]="Infected (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Infected_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Webbed_Knife",["name"]="Webbed (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Webbed_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="2015",["name"]="2015",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=2015",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Blossom",["name"]="Blossom",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Blossom",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bunny",["name"]="Bunny",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Bunny",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Carrot",["name"]="Carrot",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Carrot",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Choco",["name"]="Choco",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Choco",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Egg",["name"]="Egg",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Egg",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elf_Gun",["name"]="Elf (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/commons?item=Elf_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Goo",["name"]="Goo",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Goo",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hearts",["name"]="Hearts",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Hearts",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ornament",["name"]="Ornament",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/commons?item=Ornament",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ornament1",["name"]="Ornament1",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/commons?item=Ornament1",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ornament2_Gun",["name"]="Ornament2 (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/commons?item=Ornament2_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ornament2_Knife",["name"]="Ornament2 (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/commons?item=Ornament2_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Passion",["name"]="Passion",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Passion",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Patrick",["name"]="Patrick",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Patrick",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Reptile",["name"]="Reptile",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Reptile",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Roses",["name"]="Roses",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Roses",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Santa_Gun",["name"]="Santa (Gun)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/commons?item=Santa_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Santa_Knife",["name"]="Santa (Knife)",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2015",["url"]="https://supremevalues.com/mm2/commons?item=Santa_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sweetheart",["name"]="Sweetheart",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Sweetheart",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tulip",["name"]="Tulip",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Tulip",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Valentine",["name"]="Valentine",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Valentine",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bones",["name"]="Bones",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Bones",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Brains",["name"]="Brains",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Brains",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Witch",["name"]="Witch",["value"]="x4 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2016",["url"]="https://supremevalues.com/mm2/commons?item=Witch",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gift_Bag_Knife",["name"]="Gift Bag (Knife)",["value"]="x3 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Gift_Bag_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hunter",["name"]="Hunter",["value"]="x3 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Hunter",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Infected",["name"]="Infected",["value"]="x3 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Infected",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Neon",["name"]="Neon",["value"]="x3 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Neon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="TNL",["name"]="TNL",["value"]="x3 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=TNL",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gifts_Gun",["name"]="Gifts (Gun)",["value"]="x2 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Gifts_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ribbons",["name"]="Ribbons",["value"]="x2 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Ribbons",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowflakes_Knife",["name"]="Snowflakes (Knife)",["value"]="x2 T1 Legendaries",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Snowflakes_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pine_Gun",["name"]="Pine (Gun)",["value"]="x3 T1 Rares",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2019",["url"]="https://supremevalues.com/mm2/commons?item=Pine_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="RB_Knife",["name"]="RB Knife",["value"]="x3 T1 Rares",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=RB_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cane_Gun",["name"]="Cane (Gun)",["value"]="x2 T1 Rares",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Cane_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Etched",["name"]="Etched",["value"]="x1 T1 Rare",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Etched",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ornaments_Gun",["name"]="Ornaments (Gun)",["value"]="x1 T1 Rare",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Ornaments_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Coal_Knife_2021",["name"]="Coal (Knife)",["value"]="x3 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Coal_Knife_2021",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Moon",["name"]="Moon",["value"]="x3 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Moon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Love_2023",["name"]="Love (2023)",["value"]="x3 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Love_2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Scarf",["name"]="Scarf",["value"]="x3 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Scarf",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candied_Knife",["name"]="Candied (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Candied_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cracks_Gun",["name"]="Cracks (Gun)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Cracks_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Darkness_Knife",["name"]="Darkness (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Darkness_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_Gun_2022",["name"]="Snowman (Gun)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Snowman_Gun_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Webs",["name"]="Webs",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Webs",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fragile_Gun",["name"]="Fragile (Gun)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Fragile_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fragile_Knife",["name"]="Fragile (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Fragile_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gift_Bag_Gun",["name"]="Gift Bag (Gun)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Gift_Bag_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ornaments_Knife",["name"]="Ornaments (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Ornaments_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stockings",["name"]="Stockings",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Stockings",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Toy_Knife",["name"]="Toy (Knife)",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Toy_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Trees",["name"]="Trees",["value"]="x2 T1 Uncommons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Trees",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Aliens",["name"]="Aliens",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Aliens",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Coal_Gun",["name"]="Coal (Gun)",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Coal_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghosts",["name"]="Ghosts (2023)",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Ghosts",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pumpkin_2023",["name"]="Pumpkin (2023)",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Pumpkin_2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vines_Knife",["name"]="Vines (Knife)",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Vines_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cats",["name"]="Cat",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Cats",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Coal_Gun_2022",["name"]="Coal (Gun)",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Coal_Gun_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ribbon",["name"]="Ribbon",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Ribbon",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Santa_2023",["name"]="Santa (2023)",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Santa_2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Toy_Gun",["name"]="Toy (Gun)",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Toy_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Penguin",["name"]="Penguin",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Penguin",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Reindeer_2025",["name"]="Reindeer",["value"]="x1 T1 Uncommon",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Reindeer_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candied_Gun",["name"]="Candied (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Candied_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candle",["name"]="Candle",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Candle",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_Gun_2022",["name"]="Candy Corn (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_Gun_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_Knife",["name"]="Candy Corn (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cane_Knife",["name"]="Cane (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Cane_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Carved_Gun",["name"]="Carved (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Carved_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Coal_2017",["name"]="Coal",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/commons?item=Coal_2017",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Coal_Gun_2021",["name"]="Coal (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Coal_Gun_2021",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cracks_Knife",["name"]="Cracks (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Cracks_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Darkness_Gun",["name"]="Darkness (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Darkness_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elf_2017",["name"]="Elf (2017)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/commons?item=Elf_2017",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frozen_Knife",["name"]="Frozen (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Frozen_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Present",["name"]="Present",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/commons?item=Present",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Present_Knife",["name"]="Present (2023)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Present_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Santa_2017",["name"]="Santa",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2017",["url"]="https://supremevalues.com/mm2/commons?item=Santa_2017",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Santa_2018",["name"]="Santa (2018)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Santa_2018",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_Knife",["name"]="Snowman (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Snowman_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Watcher_Gun",["name"]="Watcher (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Watcher_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wrapped_Knife",["name"]="Wrapped (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2018",["url"]="https://supremevalues.com/mm2/commons?item=Wrapped_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Gun_2023_Summer",["name"]="Stickers (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Gun_2023_Summer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Knife_2022_Xmas",["name"]="Stickers (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Knife_2022_Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wavy_Knife",["name"]="Wavy (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Wavy_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bats_Gun_2024",["name"]="Bats (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Bats_Gun_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candles",["name"]="Candles",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Candles",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_Gun_2025",["name"]="Candy Corn (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_Gun_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_Knife_2024",["name"]="Candy Corn (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_Knife_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Carrots",["name"]="Carrots",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Carrots",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bats_2025",["name"]="Cats",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Bats_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Chick",["name"]="Chick",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Chick",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Clownfish_Knife",["name"]="Clownfish (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Clownfish_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Gifts_2024",["name"]="Gifts (2024)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Gifts_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Haunted_2025",["name"]="Haunted (2025)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Haunted_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hot_Chocolate",["name"]="Hot Chocolate",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Hot_Chocolate",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Igloo_Gun",["name"]="Igloo (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Igloo_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="UFOs_Knife",["name"]="UFOs (Knife)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=UFOs_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wavy_Gun",["name"]="Wavy (Gun)",["value"]="x3 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Wavy_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_Gun",["name"]="Candy Corn (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Carved_Knife",["name"]="Carved (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Carved_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Coal_Knife_2022",["name"]="Coal (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Coal_Knife_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="GiftWrap",["name"]="Giftwrap",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=GiftWrap",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Haunted_2021",["name"]="Haunted",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Haunted_2021",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Watcher_Knife",["name"]="Watcher (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="2020",["url"]="https://supremevalues.com/mm2/commons?item=Watcher_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_Knife_2022",["name"]="Candy Corn (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_Knife_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eyeball",["name"]="Eyeball",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Eyeball",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowman_Knife_2022",["name"]="Snowman (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Snowman_Knife_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Gun",["name"]="Stickers (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Gun_Xmas",["name"]="Stickers (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Gun_Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Knife",["name"]="Stickers (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Knife_Xmas",["name"]="Stickers (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2021",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Knife_Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Balloons",["name"]="Balloons",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Balloons",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bats_2024",["name"]="Bats (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Bats_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bells",["name"]="Bells",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Bells",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_Gun_2024",["name"]="Candy Corn (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_Gun_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Candy_Corn_Knife_2025",["name"]="Candy Corn (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Candy_Corn_Knife_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cherries",["name"]="Cherries",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/commons?item=Cherries",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Clownfish_Gun",["name"]="Clownfish (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Clownfish_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Coconut",["name"]="Coconut",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Coconut",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Dolphins",["name"]="Dolphins",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Dolphins",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Duckies",["name"]="Duckies",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/commons?item=Duckies",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Elf_2023",["name"]="Elf (2023)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Elf_2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fall",["name"]="Fall",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Fall",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Frozen_Gun",["name"]="Frozen (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Frozen_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ghosts_2024",["name"]="Ghosts (2024)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Ghosts_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hearts_2026",["name"]="Hearts (2026)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/commons?item=Hearts_2026",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Igloo",["name"]="Igloo (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Igloo",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Leaves",["name"]="Leaves",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Leaves",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Leaves_2025",["name"]="Leaves",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Leaves_2025",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lights_Gun",["name"]="Lights (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Lights_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lights_Knife",["name"]="Lights (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Lights_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Peppermint_Gun",["name"]="Peppermint (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Peppermint_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Peppermint_Knife",["name"]="Peppermint (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Peppermint_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Plaid",["name"]="Plaid",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/commons?item=Plaid",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Reindeer",["name"]="Reindeer",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Reindeer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sand",["name"]="Sand",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/commons?item=Sand",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sandy_Gun",["name"]="Sandy (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Sandy_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Skyline",["name"]="Skyline",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Skyline",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowball_Gun",["name"]="Snowball (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Snowball_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowball_Knife",["name"]="Snowball (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Snowball_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Snowfall",["name"]="Snowfall",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Snowfall",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Spider2023",["name"]="Spider (2023)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Spider2023",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Starfish",["name"]="Starfish (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Starfish",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Starfish_Knife",["name"]="Starfish (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Starfish_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Gun_2024_Hallows",["name"]="Stickers (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Gun_2024_Hallows",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Gun_2025_Summer",["name"]="Stickers (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Gun_2025_Summer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Gun_2022_Xmas",["name"]="Stickers (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Gun_2022_Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Gun_2024_Xmas",["name"]="Stickers (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Gun_2024_Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Gun_2025_Xmas",["name"]="Stickers (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Gun_2025_Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Knife_2024_Hallows",["name"]="Stickers (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Knife_2024_Hallows",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Knife_2023_Summer",["name"]="Stickers (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Knife_2023_Summer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Knife_2025_Summer",["name"]="Stickers (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Knife_2025_Summer",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Knife_2024_Xmas",["name"]="Stickers (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Knife_2024_Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_Knife_2025_Xmas",["name"]="Stickers (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_Knife_2025_Xmas",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hallows_Stickers_2022",["name"]="Stickers",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2022",["url"]="https://supremevalues.com/mm2/commons?item=Hallows_Stickers_2022",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_2025_Hallows",["name"]="Stickers",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_2025_Hallows",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stickers_2025_Thanksgiving",["name"]="Stickers",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Stickers_2025_Thanksgiving",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stockings_2024",["name"]="Stockings (2024)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2024",["url"]="https://supremevalues.com/mm2/commons?item=Stockings_2024",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Strawberries_Gun",["name"]="Strawberries (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/commons?item=Strawberries_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Strawberries_Knife",["name"]="Strawberries (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/commons?item=Strawberries_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Striped_Gun",["name"]="Striped (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Striped_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Striped",["name"]="Striped (Knife)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=Striped",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Tourist",["name"]="Tourist",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2026",["url"]="https://supremevalues.com/mm2/commons?item=Tourist",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="UFOs_Gun",["name"]="UFOs (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2025",["url"]="https://supremevalues.com/mm2/commons?item=UFOs_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Vines_Gun",["name"]="Vines (Gun)",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Vines_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Wood",["name"]="Wood",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="2023",["url"]="https://supremevalues.com/mm2/commons?item=Wood",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Xbox",["name"]="Xbox",["value"]="x2 T1 Commons",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Xbox",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Clown_Gun",["name"]="Clown (Gun)",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Clown_Gun",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Clown_Knife",["name"]="Clown (Knife)",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="2",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Clown_Knife",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="8Bit",["name"]="8Bit",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=8Bit",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Aqua",["name"]="Aqua",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Aqua",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Big_Kill",["name"]="Big Kill",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Big_Kill",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bit",["name"]="Bit",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Bit",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Bleached",["name"]="Bleached",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Bleached",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Borders",["name"]="Borders",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Borders",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Brown",["name"]="Brown",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Brown",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cardboard",["name"]="Cardboard",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Cardboard",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cherry",["name"]="Cherry",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Cherry",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Clan",["name"]="Clan",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Clan",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Cold",["name"]="Cold",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Cold",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Combat",["name"]="Combat",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Combat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Copper",["name"]="Copper",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Copper",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Eco",["name"]="Eco",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Eco",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Engraved",["name"]="Engraved",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Engraved",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Fallout",["name"]="Fallout",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Fallout",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Green",["name"]="Green",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Green",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Hardened",["name"]="Hardened",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Hardened",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="HL2",["name"]="HL2",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=HL2",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Ice",["name"]="Ice",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Ice",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Infiltrator",["name"]="Infiltrator",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Infiltrator",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Iron",["name"]="Iron",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Iron",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Juice",["name"]="Juice",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Juice",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Leaf",["name"]="Leaf",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Leaf",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Linked",["name"]="Linked",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Linked",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Log",["name"]="Log",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Log",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Love",["name"]="Love (Knife)",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Love",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Lovely",["name"]="Lovely",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Lovely",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="News",["name"]="News",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=News",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Oily",["name"]="Oily",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Oily",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Orange",["name"]="Orange",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Orange",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Pea",["name"]="Pea",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Pea",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Sandy",["name"]="Sandy",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Sandy",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Shaded",["name"]="Shaded",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Shaded",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Slate",["name"]="Slate",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Slate",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Splat",["name"]="Splat",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Splat",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Splatter",["name"]="Splatter",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Splatter",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Stainless",["name"]="Stainless",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Stainless",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Star",["name"]="Star",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Star",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Static",["name"]="Static",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Static",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Whiteout",["name"]="Whiteout",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Whiteout",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"},
{["id"]="Yellow",["name"]="Yellow",["value"]="x1 T1 Common",["rarity"]="Common",["range"]="",["trend"]="Stable",["demand"]="1",["year"]="",["url"]="https://supremevalues.com/mm2/commons?item=Yellow",["source"]="Supreme Values",["updatedIso"]="2026-09-07T12:59:23-04:00"}
}
Values = {
	source = "Supreme Values",
	sourceUpdated = "2026-09-07T12:59:23-04:00",
	mode = "snapshot",
	checkedAt = nil,
	lastError = nil,
	cache = Runtime.supremeSnapshot,
	byName = nil,
	byNormalizedName = nil,
	fetchedAt = 0,
	fetching = false,
}

local HttpService = game:GetService("HttpService")

local function urlEncode(s)
	return (tostring(s):gsub("([^%w%-_%.~])", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

local httpRequest = (syn and syn.request)
	or (http and http.request)
	or (fluxus and fluxus.request)
	or http_request
	or request

local function withTimeout(fn, timeoutSeconds)
	local done, status, value = false, nil, nil
	task.spawn(function()
		local ok, res = pcall(fn)
		done = true
		if ok then status, value = "ok", res
		else        status, value = "err", res end
	end)
	local t0 = tick()
	while not done and (tick() - t0) < timeoutSeconds do
		task.wait(0.05)
	end
	if not done then return "timeout", nil end
	return status, value
end

-- Supreme Values HTML adapter. Never executes website JavaScript.
Runtime.Supreme = Runtime.Supreme or {}
function Runtime.Supreme.Clean(text)
	text = tostring(text or ""):gsub("<[^>]->", "")
	text = text:gsub("&nbsp;", " "):gsub("&amp;", "&"):gsub("&quot;", '"')
		:gsub("&#39;", "'"):gsub("&apos;", "'"):gsub("&rsquo;", "'")
		:gsub("&lt;", "<"):gsub("&gt;", ">")
	text = text:gsub("&#(%d+);", function(n)
		n = tonumber(n)
		if n and n > 0 and n <= 0x10FFFF then
			local ok, value = pcall(utf8.char, n)
			if ok then return value end
		end
		return ""
	end)
	return (text:gsub("%s+", " "):gsub("^%s*(.-)%s*$", "%1"))
end
function Runtime.Supreme.Number(text)
	text = Runtime.Supreme.Clean(text):gsub(",", "")
	if not text:match("^%d+%.?%d*$") then return nil end
	local value = tonumber(text)
	return value and value >= 0 and value < math.huge and value or nil
end
function Runtime.Supreme.Parse(html, category)
	if type(html) ~= "string" or #html < 1000 or #html > 6000000 then
		return nil, "Blocked or empty page"
	end
	-- Exclude hidden popup data and script dictionaries, which contain decoy prices.
	local clean = html:gsub("<script[^>]*>.-</script>", ""):gsub("<!--.-%-%->", "")
	local stamp = clean:match('data%-updated%-iso=["\']([^"\']+)')
	if not stamp then return nil, "Source date missing" end
	local blocks, cursor = {}, 1
	while true do
		local first, last, attrs = clean:find('<div([^>]-class=["\']itemcolumn["\'][^>]*)>', cursor)
		if not first then break end
		table.insert(blocks, {first = first, last = last, attrs = attrs})
		cursor = last + 1
	end
	local out, seen = {}, {}
	for index, block in ipairs(blocks) do
		local style = (block.attrs:match('style=["\']([^"\']*)') or ""):lower():gsub("%s", "")
		if not style:find("display:none", 1, true) and not style:find("visibility:hidden", 1, true)
			and not block.attrs:match("%shidden[%s=>]") then
			local body = clean:sub(block.last + 1, blocks[index + 1] and blocks[index + 1].first - 1 or #clean)
			local name = body:match('<div[^>]-class=["\']itemhead["\'][^>]*>(.-)</div>')
			local valueText = body:match('<b[^>]-class=["\']itemvalue[^"\']*["\'][^>]*>(.-)</b>')
			local id = body:match('<div[^>]-class=["\']itemcell["\'][^>]-id=["\']([^"\']+)')
			if name and valueText and id then
				name, valueText = Runtime.Supreme.Clean(name), Runtime.Supreme.Clean(valueText)
				if name ~= "" and valueText ~= "" and not seen[id] then
					seen[id] = true
					if category == "Chroma" then name = name:gsub("^[Cc]%.%s*", "Chroma ") end
					local numeric = Runtime.Supreme.Number(valueText)
					local range = Runtime.Supreme.Clean(body:match('<b[^>]-class=["\']itemrange[^"\']*["\'][^>]*>(.-)</b>'))
					local trend = Runtime.Supreme.Clean(body:match('<b[^>]-class=["\']itemstability[^"\']*["\'][^>]*>(.-)</b>'))
					local demand = Runtime.Supreme.Clean(body:match("Demand%s*%-%s*<b[^>]*>(.-)</b>"))
					table.insert(out, {id = id, name = name, value = numeric or valueText,
						_numericValue = numeric, rarity = category, range = range,
						trend = trend, demand = demand,
						year = block.attrs:match('data%-year=["\']([^"\']*)') or "",
						source = "Supreme Values", updatedIso = stamp})
				end
			end
		end
	end
	if #out == 0 then return nil, "No visible item cards" end
	return out, stamp
end

local function FetchAllValues(onProgress)
	local pages = {
		{"uniques", "Unique"}, {"ancients", "Ancient"}, {"vintages", "Vintage"},
		{"chromas", "Chroma"}, {"godlies", "Godly"}, {"legendaries", "Legendary"},
		{"rares", "Rare"}, {"uncommons", "Uncommon"}, {"commons", "Common"},
	}
	local all, stamp = {}, nil
	for index, page in ipairs(pages) do
		if not Runtime.alive then return nil, false, "Cancelled" end
		local url = "https://supremevalues.com/mm2/" .. page[1]
		local body
		if type(httpRequest) == "function" then
			local status, response = withTimeout(function()
				return httpRequest({Url = url, Method = "GET",
					Headers = {["Accept"] = "text/html", ["Cache-Control"] = "no-cache"}})
			end, 12)
			if status == "ok" and type(response) == "table" then
				local code = tonumber(response.StatusCode or response.Status)
				if code and code >= 200 and code < 300 then body = response.Body or response.body end
			end
		else
			local status, response = withTimeout(function() return game:HttpGet(url) end, 12)
			if status == "ok" then body = response end
		end
		local rows, sourceDate = Runtime.Supreme.Parse(body, page[2])
		if not rows then return nil, false, page[1] .. ": " .. tostring(sourceDate) end
		if stamp and stamp ~= sourceDate then return nil, false, "Site update in progress; retry later" end
		stamp = sourceDate
		for _, row in ipairs(rows) do
			row.url = url .. "?item=" .. urlEncode(row.id)
			table.insert(all, row)
		end
		if onProgress then onProgress(index, #pages) end
	end
	-- Publish only a complete, same-revision catalog. A failed page cannot erase good data.
	return all, true, stamp
end


RebuildValuesIndex = function()
	Values.byName, Values.byNormalizedName = {}, {}
	local conflicts = {}
	for _, item in ipairs(Values.cache or {}) do
		local name = normalizeWeaponName(item.name)
		local key = name .. "|" .. tostring(item.rarity)
		if not conflicts[key] then
			local old = Values.byNormalizedName[key]
			if old and old.value ~= item.value then
				Values.byNormalizedName[key] = nil
				conflicts[key] = true
			else Values.byNormalizedName[key] = item end
		end
	end
	if type(ScheduleRandomGodlyPoolRebuild) == "function" then
		ScheduleRandomGodlyPoolRebuild("Supreme Values catalog")
	end
end
RebuildValuesIndex()

local valueSearchBox = createSettingRow("Search weapons", "", valuesFrame)
CreateSpace(valuesFrame)

local valueStatusLabel = Instance.new("TextLabel")
valueStatusLabel.Size = UDim2.new(1, 0, 0, 46)
valueStatusLabel.TextWrapped = true
valueStatusLabel.BackgroundTransparency = 1
valueStatusLabel.Text = "Supreme Values · Snapshot"
valueStatusLabel.Font = Enum.Font.SourceSans
valueStatusLabel.TextSize = 12
valueStatusLabel.TextColor3 = Color3.fromRGB(200, 200, 200)
valueStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
valueStatusLabel.Parent = valuesFrame

local resultsScroll = Instance.new("ScrollingFrame")
resultsScroll.Size = UDim2.new(1, 0, 0, 200)
resultsScroll.BackgroundColor3 = Color3.fromRGB(25, 25, 35)
resultsScroll.BackgroundTransparency = 0.3
resultsScroll.BorderSizePixel = 0
resultsScroll.ScrollBarThickness = 6
resultsScroll.ScrollBarImageColor3 = Color3.fromRGB(100, 100, 255)
resultsScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
resultsScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
resultsScroll.Parent = valuesFrame

do
	local c = Instance.new("UICorner") c.CornerRadius = UDim.new(0, 5) c.Parent = resultsScroll
	local lay = Instance.new("UIListLayout") lay.FillDirection = Enum.FillDirection.Vertical
	lay.SortOrder = Enum.SortOrder.LayoutOrder lay.Padding = UDim.new(0, 2) lay.Parent = resultsScroll
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 3) pad.PaddingBottom = UDim.new(0, 3)
	pad.PaddingLeft = UDim.new(0, 3) pad.PaddingRight = UDim.new(0, 3)
	pad.Parent = resultsScroll
end

local function _updateValuesScrollHeight()
	local offsetY = resultsScroll.AbsolutePosition.Y - valuesFrame.AbsolutePosition.Y
	local available = valuesFrame.AbsoluteSize.Y - offsetY - 75
	resultsScroll.Size = UDim2.new(1, 0, 0, math.max(80, available))
end
valuesFrame:GetPropertyChangedSignal("AbsoluteSize"):Connect(_updateValuesScrollHeight)
task.defer(_updateValuesScrollHeight)

CreateSpace(valuesFrame)

local function RenderValueResults(items)
	for _, c in ipairs(resultsScroll:GetChildren()) do
		if c:IsA("Frame") then c:Destroy() end
	end
	if not items then return end
	for _, item in ipairs(items) do
		local row = Instance.new("Frame")
row.Size = UDim2.new(1, -6, 0, 40)
row.BackgroundColor3 = Color3.fromRGB(40, 40, 55)
		row.BackgroundTransparency = 0.2
		row.Parent = resultsScroll

		local rowCorner = Instance.new("UICorner")
		rowCorner.CornerRadius = UDim.new(0, 4)
		rowCorner.Parent = row

		local nameLbl = Instance.new("TextLabel")
nameLbl.Size = UDim2.new(0.62, -8, 0, 20)
nameLbl.Position = UDim2.new(0, 8, 0, 2)
nameLbl.BackgroundTransparency = 1
nameLbl.Text = tostring(item.name)
nameLbl.Font = Enum.Font.SourceSansSemibold
nameLbl.TextSize = 13
nameLbl.TextColor3 = Color3.fromRGB(240, 240, 255)
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
		nameLbl.Parent = row

local metaParts = {}
if item.rarity then table.insert(metaParts, tostring(item.rarity)) end
if item.demand then table.insert(metaParts, "Demand " .. tostring(item.demand)) end
if item.trend then table.insert(metaParts, tostring(item.trend)) end
local metaLbl = Instance.new("TextLabel")
metaLbl.Size = UDim2.new(0.62, -8, 0, 16)
metaLbl.Position = UDim2.new(0, 8, 0, 22)
metaLbl.BackgroundTransparency = 1
metaLbl.Text = table.concat(metaParts, " | ")
metaLbl.Font = Enum.Font.SourceSans
metaLbl.TextSize = 11
metaLbl.TextColor3 = Color3.fromRGB(160, 160, 200)
		metaLbl.TextXAlignment = Enum.TextXAlignment.Left
		metaLbl.TextTruncate = Enum.TextTruncate.AtEnd
		metaLbl.Parent = row

		local valLbl = Instance.new("TextLabel")
valLbl.Size = UDim2.new(0.38, -8, 1, 0)
valLbl.Position = UDim2.new(0.62, 0, 0, 0)
valLbl.BackgroundTransparency = 1
valLbl.Text = FormatValue(item.value)
valLbl.Font = Enum.Font.FredokaOne
valLbl.TextSize = 14
valLbl.TextColor3 = Color3.fromRGB(120, 255, 160)
		valLbl.TextXAlignment = Enum.TextXAlignment.Right
		valLbl.Parent = row
	end
end

local function FilterCachedValues(query)
	if not Values.cache then return nil end
	if query == nil or query == "" then return Values.cache end
	local q = string.lower(query)
	local out = {}
	for _, item in ipairs(Values.cache) do
		local name = string.lower(tostring(item.name or ""))
		local rarity = string.lower(tostring(item.rarity or ""))
		if string.find(name .. " " .. tostring(item.year or ""), q, 1, true) or string.find(rarity, q, 1, true) then
			table.insert(out, item)
		end
	end
	return out
end

local function RenderFilteredResults(query)
	local items = FilterCachedValues(query)
	if not items then
		RenderValueResults({})
		return 0, 0
	end
	local total = #items
	local capped = items
	if total > 250 then
		capped = {}
		for i = 1, 250 do capped[i] = items[i] end
	end
	RenderValueResults(capped)
	return #capped, total
end

local function UpdateValuesStatus(query)
	if not Runtime.alive or not Values.cache then return end
	local shown, total = RenderFilteredResults(query)
	local date = tostring(Values.sourceUpdated or "?"):sub(1,10)
	local mode = Values.mode == "live" and "Live" or "Snapshot"
	if Values.lastError then mode = mode .. " · refresh failed" end
	local checked = Values.checkedAt and ("Checked " .. Values.checkedAt .. " UTC") or "Checked 2026-09-09 · bundled"
	valueStatusLabel.Text = ("Supreme · %s · %s\n%s\n%d/%d matches"):format(mode, date, checked, shown, total)
	valueStatusLabel.TextColor3 = Values.lastError and Color3.fromRGB(255, 196, 105) or Color3.fromRGB(115, 225, 255)
end

local function LoadFullCatalog(force)
	if not Runtime.alive or Values.fetching then return end
	if not force and Values.mode == "live" and tick() - Values.fetchedAt < 600 then
		UpdateValuesStatus(valueSearchBox.Text)
		return
	end
	Values.fetching = true
	task.spawn(function()
		local callOk, items, complete, detail = pcall(FetchAllValues, function(page, count)
			if Runtime.alive then valueStatusLabel.Text = ("Supreme · loading %d/%d\nSaved prices remain available"):format(page, count) end
		end)
		Values.fetching = false
		if not Runtime.alive then return end
		if callOk and complete and items and #items > 0 then
			Values.cache = items
			Values.sourceUpdated = detail
			Values.mode = "live"
			Values.lastError = nil
			Values.fetchedAt = tick()
			Values.checkedAt = os.date("!%Y-%m-%d %H:%M")
			RebuildValuesIndex()
			RefreshPlayerValues()
		else
			Values.lastError = tostring(callOk and detail or items)
			Values.mode = "snapshot"
			warn("[Zoy0m/K1borg] Supreme refresh failed; retaining dated snapshot: " .. Values.lastError)
		end
		UpdateValuesStatus(valueSearchBox.Text)
	end)
end
UpdateValuesStatus("")


CreateButton(valuesFrame, "Refresh Supreme", function()
	LoadFullCatalog(true)
end)
CreateButton(valuesFrame, "Copy Supreme link", function()
	if type(setclipboard) == "function" then
		local ok = pcall(setclipboard, "https://supremevalues.com/")
		if not ok then warn("[Zoy0m/K1borg] Clipboard unavailable: https://supremevalues.com/") end
	else
		warn("[Zoy0m/K1borg] Open https://supremevalues.com/ in your browser")
	end
end)

do
	local searchRevision = 0
	valueSearchBox:GetPropertyChangedSignal("Text"):Connect(function()
		searchRevision = searchRevision + 1
		local revision = searchRevision
		task.delay(0.2,function()
			if Runtime.alive and revision == searchRevision and Values.cache then
				UpdateValuesStatus(valueSearchBox.Text)
			end
		end)
	end)
end

-- Supreme snapshot is ready; Refresh Supreme fetches on demand.

-- ======================
-- HOTKEYS
-- ======================

table.insert(Runtime.cleanup, function()
	if getgenv().__TradeHookRestore then
		pcall(getgenv().__TradeHookRestore)
		getgenv().__TradeHookRestore = nil
	end
	UnConnections()
	if SearchTextSignal then SearchTextSignal:Disconnect() end
	for _, connection in pairs(v18) do pcall(function() connection:Disconnect() end) end
	if activeTabPulseTween then activeTabPulseTween:Cancel() end
	for _, tween in pairs(pulsationTweens) do pcall(function() tween:Cancel() end) end
end)

-- BEGIN MM2 MENU INPUT
-- P / LeftControl remains the keyboard toggle. Mobile double-tap removed.
do
	local GuiService = game:GetService("GuiService")
	local controller = {Gui = controlGui, connections = {}, destroyed = false}

	local function connect(signal, callback)
		local connection = signal:Connect(callback)
		table.insert(controller.connections, connection)
		return connection
	end

	function controller.Destroy()
		if controller.destroyed then return end
		controller.destroyed = true
		Runtime.Destroy()
		for _, connection in ipairs(controller.connections) do
			pcall(function() connection:Disconnect() end)
		end
		controller.connections = {}
		if rawget(_G, "MM2MenuInputController") == controller then
			_G.MM2MenuInputController = nil
		end
	end

	local function toggleMenu(reason)
		if controller.destroyed or not controlGui.Parent then return false end
		local visible = not controlGui.Enabled
		controlGui.Enabled = visible
		if not visible then Drag.mode, Drag.corner = nil, nil end
		print("[mm2run] GUI " .. (visible and "shown" or "hidden") .. " (" .. tostring(reason) .. ")")
		return true
	end

	pcall(function() connect(controlGui.Destroying, controller.Destroy) end)

	connect(UserInputService.InputBegan, function(input, gameProcessed)
		if controller.destroyed or gameProcessed or UserInputService:GetFocusedTextBox() then return end
		local key = input.KeyCode

		if key == Enum.KeyCode.LeftControl then
			toggleMenu("LeftControl")

		elseif key == Enum.KeyCode.E then
			local ok, err = pcall(StartTrade)
			print(ok and "[mm2run] trade started (E)" or ("[mm2run] start trade failed: " .. tostring(err)))

		elseif key == Enum.KeyCode.V then
			local ok, err = pcall(function() AddRandomPricedWeapon("regular") end)
			if not ok then warn("[mm2run/random] V failed: " .. tostring(err)) end

		elseif key == Enum.KeyCode.C then
			local ok, err = pcall(function() AddRandomPricedWeapon("small") end)
			if not ok then warn("[mm2run/random] C failed: " .. tostring(err)) end

		elseif key == Enum.KeyCode.R then
			local ok, accepted = pcall(AcceptTheirOfferAction)
			if ok and accepted then print("[mm2run] offer accepted (R)") end

		elseif key == Enum.KeyCode.Z then
			local ok, err = pcall(function()
				local selected = Players:FindFirstChild(tostring(TradeTable.Player2.Player or ""))
				if selected then
					SilentBlockPlayer(selected)
					print("[mm2run] block player (Z): " .. selected.Name)
				else
					print("[mm2run] no online selected player to block")
				end
			end)
			if not ok then warn("[mm2run] Z failed: " .. tostring(err)) end

		elseif key == Enum.KeyCode.X then
			local ok, err = pcall(UseRecentTradePartner)
			if not ok then warn("[mm2run/recent] X failed: " .. tostring(err)) end

		elseif key == Enum.KeyCode.Q then
			local ok, err = pcall(TriggerWearFakeWeapon)
			if not ok then warn("[mm2run/fake-wear] Q failed: " .. tostring(err)) end
		end
	end)

	_G.MM2MenuInputController = controller
end

_G.MM2FakeProfile = {
	Add = AddFakeProfileItem,
	Get = GetFakeProfileItems,
	Merge = MergeFakeItemsIntoProfile,
	Data = FakeProfileOverrides,
	RandomPools = RandomPricedWeaponPools,
	RandomConfig = RandomPricedWeaponConfig,
	Partners = FakeTradePartners,
}
