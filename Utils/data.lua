local _, ns = ...

-- The desktop client writes everything into one global table (Data/db.lua), so
-- nothing collides with the RCLootCouncil module's globals when both are loaded.
local data = {
    timestamp = nil,
    teamID = nil,
    difficulties = {},
    wishlistData = {},
    bonusRollTargets = {},
    trinketPriorities = {},
    softReserveInfo = {}
}
ns.data = data

local function fromSynced(source)
    source = type(source) == "table" and source or {}
    return {
        timestamp = tonumber(source.wowauditTimestamp or source.timestamp),
        teamID = tonumber(source.teamID),
        difficulties = type(source.difficulties) == "table" and source.difficulties or {},
        wishlistData = type(source.wishlistData) == "table" and source.wishlistData or {},
        bonusRollTargets = type(source.bonusRollTargets) == "table" and source.bonusRollTargets or {},
        trinketPriorities = type(source.trinketPriorities) == "table" and source.trinketPriorities or {},
        softReserveInfo = type(source.softReserveInfo) == "table" and source.softReserveInfo or {}
    }
end

local presentDifficulties = {}
local keyIndex

local function rebuildIndexes()
    wipe(presentDifficulties)
    for _, diffs in pairs(data.wishlistData) do
        for difficulty, items in pairs(diffs) do
            if type(items) == "table" and next(items) ~= nil then
                presentDifficulties[difficulty] = true
            end
        end
    end
    keyIndex = nil
end

function ns.SetDataset(payload, origin)
    local incoming = fromSynced(payload)
    for key, value in pairs(incoming) do
        data[key] = value
    end
    rebuildIndexes()
    ns.Fire("DATA_CHANGED", origin)
end

function ns.CurrentPayload()
    return {
        wishlistData = data.wishlistData,
        bonusRollTargets = data.bonusRollTargets,
        trinketPriorities = data.trinketPriorities,
        difficulties = data.difficulties,
        softReserveInfo = data.softReserveInfo,
        timestamp = data.timestamp,
        teamID = data.teamID or 0
    }
end

do
    local synced = fromSynced(GargulWowauditData)
    for key, value in pairs(synced) do
        data[key] = value
    end
    rebuildIndexes()
end

-- Captured once at load, before any shared data is adopted. A source is eligible
-- to share its own desktop dump with the group.
ns.isSource = data.timestamp ~= nil

function ns.DataPresent()
    return data.timestamp ~= nil
end

function ns.SoftReservesActive()
    return data.softReserveInfo and data.softReserveInfo.active == true
end

-- Wishlist keys are "Name-Realm" ("First Last" on Forever), while Gargul names
-- players however the group roster spells them. Match case-insensitively, add our
-- own realm when it's missing, and fall back to a unique bare name.
local function buildKeyIndex()
    keyIndex = {
        full = {},
        short = {}
    }

    local function add(key)
        local lower = strlower(key)
        keyIndex.full[lower] = key
        local short = lower:match("^([^%-]+)")
        if short then
            if keyIndex.short[short] == nil then
                keyIndex.short[short] = key
            elseif keyIndex.short[short] ~= key then
                keyIndex.short[short] = false
            end
        end
    end

    for key in pairs(data.wishlistData) do
        add(key)
    end
    for key in pairs(data.trinketPriorities) do
        add(key)
    end
end

function ns.CharacterKey(name)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    if data.wishlistData[name] or data.trinketPriorities[name] then
        return name
    end
    if not keyIndex then
        buildKeyIndex()
    end

    local lower = strlower(name)
    if keyIndex.full[lower] then
        return keyIndex.full[lower]
    end

    -- Gargul's whisper spelling of a Forever name is "First-Last".
    if ns.isForever then
        local spaced = lower:gsub("%-", " ", 1)
        if keyIndex.full[spaced] then
            return keyIndex.full[spaced]
        end
    end

    if not lower:find("-", 1, true) then
        local realm = GetNormalizedRealmName and GetNormalizedRealmName()
        if realm and keyIndex.full[lower .. "-" .. strlower(realm)] then
            return keyIndex.full[lower .. "-" .. strlower(realm)]
        end
    end

    local short = lower:match("^([^%-]+)")
    if short and keyIndex.short[short] then
        return keyIndex.short[short]
    end

    return name
end

function ns.PlayerName()
    local Gargul = ns.Gargul
    if Gargul and Gargul.User and Gargul.User.fqn then
        return Gargul.User.fqn
    end
    local name, realm = UnitFullName("player")
    if realm and realm ~= "" then
        return name .. "-" .. realm
    end
    return name
end

function ns.PlayerKey()
    return ns.CharacterKey(ns.PlayerName())
end

function ns.IsMe(name)
    if type(name) ~= "string" or name == "" then
        return false
    end
    local Gargul = ns.Gargul
    if Gargul and Gargul.playerNamesMatch and Gargul.User then
        if Gargul:playerNamesMatch(name, Gargul.User.name) or Gargul:playerNamesMatch(name, Gargul.User.fqn) then
            return true
        end
    end
    return Ambiguate(name, "none") == UnitName("player")
end

-- Difficulties --------------------------------------------------------------

local itemContextDifficulties = {
    ["3"] = "N",
    ["4"] = "R",
    ["5"] = "H",
    ["6"] = "M"
}

local difficultyOrder = {"R", "N", "H", "M"}

local function itemLinkField(itemString, index)
    local position = 0
    for field in (itemString .. ":"):gmatch("(.-):") do
        position = position + 1
        if position == index then
            return field
        end
    end
end

function ns.DifficultyForItem(itemString)
    -- Every Forever wish is synced as Normal.
    if ns.isForever then
        return "N"
    end

    if itemString then
        local raw = tostring(itemString)
        local itemPart = raw:match("item:[%d:%-]+") or raw
        local difficulty
        for property in string.gmatch(itemPart, "([^:]+)") do
            if data.difficulties[property] then
                difficulty = data.difficulties[property]
            end
        end
        -- Journal links carry an itemContext (field 13) instead of bonus IDs.
        difficulty = difficulty or itemContextDifficulties[itemLinkField(itemPart, 13) or ""]
        if difficulty then
            return difficulty
        end
    end

    -- Versions without raid difficulties sync a single one.
    local only
    for difficulty in pairs(presentDifficulties) do
        if only then
            return nil
        end
        only = difficulty
    end
    return only
end

function ns.NextDifficulty(currentDifficulty)
    for index, difficulty in ipairs(difficultyOrder) do
        if difficulty == currentDifficulty then
            local nextDifficulty = difficultyOrder[index + 1]
            if not nextDifficulty then
                return nil
            end
            if presentDifficulties[nextDifficulty] then
                return nextDifficulty
            end
            return ns.NextDifficulty(nextDifficulty)
        end
    end
end

-- The difficulty whose wishes we should read for a character: STRICT never looks
-- further, LENIENT allows a single hop up, ANY keeps climbing.
function ns.EffectiveDifficulty(character, difficulty)
    local wishes = character and data.wishlistData[character]
    if not difficulty or not wishes then
        return nil
    end

    local match = ns.Setting("difficultyMatch")
    local mayClimb = match ~= "STRICT"
    local current = difficulty

    while current do
        local list = wishes[current]
        if type(list) == "table" and next(list) ~= nil then
            return current
        end
        if not mayClimb then
            return nil
        end
        mayClimb = match == "ANY"
        current = ns.NextDifficulty(current)
    end
end

-- Items ---------------------------------------------------------------------

local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
local RequestLoadItemDataByID = C_Item and C_Item.RequestLoadItemDataByID

ns.GetItemInfoInstant = GetItemInfoInstant
ns.GetItemInfo = GetItemInfo

function ns.ItemID(linkOrID)
    if not linkOrID then
        return nil
    end
    if type(linkOrID) == "number" then
        return linkOrID
    end
    local id = GetItemInfoInstant(linkOrID)
    if id then
        return id
    end
    return tonumber(tostring(linkOrID):match("item:(%d+)"))
end

local uncached = {}

-- Returns true when the item still has to load. GET_ITEM_INFO_RECEIVED fires
-- ITEM_LOADED for anything requested through here.
function ns.RequestItem(linkOrID)
    local itemID = ns.ItemID(linkOrID)
    if not itemID or GetItemInfo(linkOrID) then
        return false
    end
    uncached[itemID] = true
    if RequestLoadItemDataByID then
        RequestLoadItemDataByID(itemID)
    end
    return true
end

local itemFrame = CreateFrame("Frame")
itemFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
itemFrame:SetScript("OnEvent", function(_, _, itemID)
    if itemID and uncached[itemID] then
        uncached[itemID] = nil
        ns.Fire("ITEM_LOADED", itemID)
    end
end)

-- item:ID:...:numBonusIDs:bonus1:bonus2 (bonus IDs start at field 15)
function ns.WishItemLink(itemID, bonusString)
    if not itemID then
        return nil
    end
    if not bonusString or bonusString == "" then
        return itemID
    end

    local ids = {}
    for id in tostring(bonusString):gmatch("%d+") do
        tinsert(ids, id)
    end
    if #ids == 0 then
        return itemID
    end

    return "item:" .. itemID .. string.rep(":", 12) .. #ids .. ":" .. table.concat(ids, ":")
end

local slotByEquipLoc = {
    INVTYPE_HEAD = "head",
    INVTYPE_NECK = "neck",
    INVTYPE_SHOULDER = "shoulder",
    INVTYPE_CLOAK = "back",
    INVTYPE_CHEST = "chest",
    INVTYPE_ROBE = "chest",
    INVTYPE_WRIST = "wrist",
    INVTYPE_HAND = "hands",
    INVTYPE_WAIST = "waist",
    INVTYPE_LEGS = "legs",
    INVTYPE_FEET = "feet",
    INVTYPE_FINGER = "finger",
    INVTYPE_TRINKET = "trinket",
    INVTYPE_WEAPON = "weapon",
    INVTYPE_WEAPONMAINHAND = "weapon",
    INVTYPE_WEAPONOFFHAND = "weapon",
    INVTYPE_2HWEAPON = "weapon",
    INVTYPE_RANGED = "weapon",
    INVTYPE_RANGEDRIGHT = "weapon",
    INVTYPE_THROWN = "weapon",
    INVTYPE_RELIC = "relic",
    INVTYPE_SHIELD = "offhand",
    INVTYPE_HOLDABLE = "offhand"
}

local slotCache = {}

function ns.SlotForItem(itemID)
    if not itemID then
        return nil
    end
    local cached = slotCache[itemID]
    if cached ~= nil then
        return cached or nil
    end
    local _, _, _, equipLoc = GetItemInfoInstant(itemID)
    local slot = equipLoc and slotByEquipLoc[equipLoc] or nil
    slotCache[itemID] = slot or false
    return slot
end

local equippedSlots = {1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18}

function ns.PlayerEquippedLinks()
    local links = {}
    for _, slot in ipairs(equippedSlots) do
        local link = GetInventoryItemLink("player", slot)
        if link then
            tinsert(links, link)
        end
    end
    return links
end
