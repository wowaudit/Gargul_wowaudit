local _, ns = ...

local data = ns.data

-- Manual picks (Huge/Big/Small/Tiny) always sort below numeric wishes. Numeric
-- wishes compare among themselves in the active display (sim value or %).
local WISH_LEVEL_RANK = {
    huge = 4,
    big = 3,
    small = 2,
    tiny = 1
}

local DEFAULT_WISH_LABELS = {
    huge = "Huge",
    big = "Big",
    small = "Small",
    tiny = "Tiny"
}

-- Hex rather than |cn global colour names, which older classic clients lack.
local COLORS = {
    huge = "da3734",
    big = "fa8900",
    small = "238636",
    tiny = "a1a1b6",
    b = "19ff19", -- best in slot
    n = "ffff78", -- not best in slot
    o = "e33030", -- outdated
    m = "ffffff", -- manual %
    w = "f2bf33", -- warning
    dim = "6b6f7a"
}

local ALREADY_EQUIPPED_PREFIX = "Already equipped"
local NUMERIC_SORT_BASE = 1000000000

function ns.WithColor(text, colorKey)
    local hex = COLORS[colorKey]
    if not hex then
        return text or ""
    end
    return "|cff" .. hex .. tostring(text or "error") .. "|r"
end

function ns.TransformWish(wish)
    wish.spec = wish.sp or wish.spec
    wish.status = wish.s or wish.status
    wish.value = wish.v or wish.value
    wish.percent = wish.p or wish.percent
    wish.comment = wish.c or wish.comment
    wish.bonus = wish.b or wish.bonus
    local level = wish.l or wish.level
    wish.level = type(level) == "string" and strlower(level) or level
    return wish
end

local function wishLevelKey(raw)
    if type(raw) ~= "string" or raw == "" then
        return nil
    end
    local key = strlower(raw)
    if WISH_LEVEL_RANK[key] then
        return key
    end
    for canon, label in pairs(DEFAULT_WISH_LABELS) do
        if strlower(label) == key then
            return canon
        end
    end
end

-- Custom percentages are stored as "14.0%"; Lua's tonumber stops at the %.
local function numericValue(raw)
    if type(raw) == "number" then
        return raw
    end
    if type(raw) ~= "string" then
        return nil
    end
    return tonumber((string.gsub(raw, "%%", "")))
end

function ns.WishSortValue(wish)
    if not wish then
        return 0
    end
    wish = ns.TransformWish(wish)
    local raw = ns.Setting("valueDisplay") == "VALUE" and wish.value or wish.percent
    local numeric = numericValue(raw)
    if numeric then
        return NUMERIC_SORT_BASE + numeric
    end
    local level = wish.level or wishLevelKey(raw) or wishLevelKey(wish.value) or wishLevelKey(wish.percent)
    return level and WISH_LEVEL_RANK[level] or 0
end

function ns.HighestWishValue(wishes)
    local highest = 0
    for _, wish in ipairs(wishes or {}) do
        local value = ns.WishSortValue(wish)
        if value > highest then
            highest = value
        end
    end
    return highest
end

local function isManualPercent(wish)
    local function hasPercent(raw)
        return type(raw) == "string" and raw:find("%", 1, true)
    end
    if hasPercent(wish.percent) or hasPercent(wish.value) then
        return true
    end
    return type(wish.value) == "string" and numericValue(wish.value) and not wishLevelKey(wish.value)
end

local function wishDisplayColor(wish)
    local level = wish.level or wishLevelKey(wish.value) or wishLevelKey(wish.percent)
    if level and COLORS[level] then
        return level
    end
    if isManualPercent(wish) then
        return "m"
    end
    return wish.status
end
ns.WishDisplayColor = wishDisplayColor

function ns.SpecIcon(specID, size)
    if not specID or not GetSpecializationInfoByID then
        return ""
    end
    local icon = select(4, GetSpecializationInfoByID(specID))
    if not icon then
        return ""
    end
    return "|T" .. icon .. ":" .. size .. ":" .. size .. ":0:0:64:64:4:60:4:60|t"
end

-- Plain text, no spec icon: Gargul's note column and chat-sized spaces.
-- `both` shows the sim value and percentage together, for places without the
-- value/percentage toggle; manual picks still show their label.
function ns.WishValueText(wish, both)
    wish = ns.TransformWish(wish)

    local level = wish.level or wishLevelKey(wish.value) or wishLevelKey(wish.percent)
    local displayValue
    if level then
        if type(wish.value) == "string" and not numericValue(wish.value) then
            displayValue = wish.value
        else
            displayValue = DEFAULT_WISH_LABELS[level] or wish.percent
        end
    elseif both and not isManualPercent(wish) and tonumber(wish.value) then
        displayValue = wish.value .. " DPS"
        if tonumber(wish.percent) then
            displayValue = displayValue .. " / " .. wish.percent .. "%"
        end
    elseif ns.Setting("valueDisplay") == "VALUE" then
        displayValue = wish.value
    elseif tonumber(wish.percent) then
        displayValue = wish.percent .. "%"
    else
        displayValue = wish.percent
    end

    return ns.WithColor(displayValue, wishDisplayColor(wish))
end

function ns.DisplayWish(wish, both)
    wish = ns.TransformWish(wish)
    return ns.SpecIcon(wish.spec, 12) .. ns.WishValueText(wish, both)
end

function ns.WishColorLegend()
    return "Wish colours", ns.WithColor("Manual", "m"), ns.WithColor("Best in slot", "b"),
        ns.WithColor("Not best in slot", "n"), ns.WithColor("Outdated", "o")
end

function ns.PriorityLabel(rank)
    if not rank then
        return nil
    end
    local prefix = (ns.isForever or ns.SoftReservesActive()) and "SR" or "P"
    return ns.WithColor(prefix .. rank, "b")
end

function ns.PriorityFor(itemID, character)
    local priorities = character and data.trinketPriorities[character]
    if not priorities or not itemID then
        return nil
    end
    return priorities[tonumber(itemID)] or priorities[tostring(itemID)]
end

function ns.CharacterHasWishes(character)
    local diffs = character and data.wishlistData[character]
    if not diffs then
        return false
    end
    for _, items in pairs(diffs) do
        if type(items) == "table" and next(items) ~= nil then
            return true
        end
    end
    return false
end

local function characterDataForDifficulty(itemID, character, difficulty, initial, originalDifficulty)
    local wishes = {}
    local diffs = data.wishlistData[character]
    if not diffs then
        return wishes
    end

    local list = diffs[difficulty]
    if list == nil or next(list) == nil then
        local match = ns.Setting("difficultyMatch")
        if match == "STRICT" then
            return wishes
        end
        local nextDifficulty = ns.NextDifficulty(difficulty)
        if initial and nextDifficulty then
            return characterDataForDifficulty(itemID, character, nextDifficulty, match == "ANY", originalDifficulty)
        end
        return wishes
    end

    for _, item in ipairs(list) do
        if tonumber(item.id) == tonumber(itemID) then
            -- Copy so the difficulty tag never leaks onto the synced table.
            local tagged = {}
            for key, value in pairs(item) do
                tagged[key] = value
            end
            tagged.difficulty = (originalDifficulty and originalDifficulty ~= difficulty) and difficulty or nil
            tinsert(wishes, tagged)
        end
    end
    return wishes
end

-- The character's wishes for one item, honouring the difficulty leniency setting.
function ns.WishesFor(itemID, itemString, character, difficultyOverride)
    local difficulty = difficultyOverride or ns.DifficultyForItem(itemString)
    if not difficulty or not character then
        return {}
    end
    return characterDataForDifficulty(itemID, character, difficulty, true, difficulty)
end

-- Other items the character has wishes for in the same slot, best value first.
function ns.SameSlotWishes(character, itemID, difficulty)
    local slot = ns.SlotForItem(itemID)
    local resolved = ns.EffectiveDifficulty(character, difficulty)
    if not slot or not resolved then
        return {}
    end

    local results = {}
    local byItem = {}
    for _, wish in ipairs(data.wishlistData[character][resolved]) do
        if tonumber(wish.id) ~= tonumber(itemID) and ns.SlotForItem(wish.id) == slot then
            if not byItem[wish.id] then
                byItem[wish.id] = {}
                tinsert(results, {
                    id = wish.id,
                    bonus = wish.b or wish.bonus,
                    wishes = byItem[wish.id],
                    difficulty = (resolved ~= difficulty) and resolved or nil,
                    priority = ns.PriorityFor(wish.id, character)
                })
            end
            tinsert(byItem[wish.id], wish)
        end
    end

    for _, entry in ipairs(results) do
        entry.value = ns.HighestWishValue(entry.wishes)
    end
    table.sort(results, function(a, b)
        if a.value == b.value then
            return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
        end
        return a.value > b.value
    end)
    return results
end

function ns.IsAlreadyEquippedMessage(message)
    return type(message) == "string" and message:sub(1, #ALREADY_EQUIPPED_PREFIX) == ALREADY_EQUIPPED_PREFIX
end

function ns.EmptySlotMessage(character, wishes, sameSlot, itemID, equippedLinks)
    for _, link in ipairs(equippedLinks or {}) do
        if ns.ItemID(link) == tonumber(itemID) then
            return ALREADY_EQUIPPED_PREFIX
        end
    end
    if not ns.CharacterHasWishes(character) then
        return "No wishlist data found"
    end
    if (not wishes or #wishes == 0) and #(sameSlot or {}) == 0 then
        return "No wishes in this slot"
    end
end

-- The dropped item and the character's other wishes for that slot, ranked
-- together by wish value. A drop that is not on the list sorts last, unranked.
function ns.RankedSlotWishes(itemID, link, sameSlot, wishes, priority, maxCount)
    maxCount = maxCount or 5

    local bonus
    for _, wish in ipairs(wishes or {}) do
        bonus = wish.b or wish.bonus
        if bonus then
            break
        end
    end

    local onWishlist = wishes and #wishes > 0
    local ranked = {{
        id = itemID,
        bonus = bonus,
        wishes = wishes,
        isDropped = true,
        link = (not onWishlist) and link or nil,
        priority = priority
    }}
    for _, alternative in ipairs(sameSlot or {}) do
        tinsert(ranked, alternative)
    end

    for _, item in ipairs(ranked) do
        item.value = ns.HighestWishValue(item.wishes)
        item.onWishlist = item.wishes and #item.wishes > 0
    end

    table.sort(ranked, function(a, b)
        if a.onWishlist ~= b.onWishlist then
            return a.onWishlist
        end
        if a.value == b.value then
            if a.isDropped ~= b.isDropped then
                return a.isDropped
            end
            return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
        end
        return a.value > b.value
    end)

    while #ranked > maxCount do
        local removed = false
        for index = #ranked, 1, -1 do
            if not ranked[index].isDropped then
                table.remove(ranked, index)
                removed = true
                break
            end
        end
        if not removed then
            table.remove(ranked)
        end
    end

    local rank = 0
    for _, item in ipairs(ranked) do
        if item.onWishlist then
            rank = rank + 1
            item.rank = rank
        else
            item.rank = nil
        end
    end
    return ranked
end

-- Everything one character needs for a dropped item: wishes, slot ranking and
-- the message to show instead when there is nothing to rank.
function ns.WishDataFor(character, itemLink, equippedLinks)
    local itemID = ns.ItemID(itemLink)
    if not itemID then
        return {
            name = character,
            emptySlotMessage = ns.DataPresent() and "No wishes in this slot" or "No wishlist data found"
        }
    end

    local difficulty = ns.DifficultyForItem(itemLink)
    local wishes = ns.WishesFor(itemID, itemLink, character)
    local sameSlot = ns.SameSlotWishes(character, itemID, difficulty)
    local priority = ns.PriorityFor(itemID, character)
    local emptySlotMessage = ns.EmptySlotMessage(character, wishes, sameSlot, itemID, equippedLinks)
    local slotWishes = {}

    if not emptySlotMessage then
        slotWishes = ns.RankedSlotWishes(itemID, itemLink, sameSlot, wishes, priority)
    end

    return {
        name = character,
        itemID = itemID,
        wishes = wishes,
        priority = priority,
        slotWishes = slotWishes,
        emptySlotMessage = (not priority) and emptySlotMessage or nil
    }
end

-- One short line, e.g. "#2 14.0%" or "SR1 not on wishlist".
function ns.CompactSummary(info, both)
    local priority = info and info.priority and (ns.PriorityLabel(info.priority) .. " ") or ""

    if info and ns.IsAlreadyEquippedMessage(info.emptySlotMessage) then
        return priority .. ns.WithColor(info.emptySlotMessage, "w")
    end
    if not info or info.emptySlotMessage then
        if not ns.DataPresent() or (info and info.emptySlotMessage == "No wishlist data found") then
            return priority .. ns.WithColor("no wowaudit data", "o")
        end
        return priority .. "not on wishlist"
    end

    for _, wish in ipairs(info.slotWishes or {}) do
        if wish.isDropped then
            if not wish.rank then
                return priority .. "not on wishlist"
            end
            local values = {}
            for index, entry in ipairs(wish.wishes or {}) do
                if index > 2 then
                    break
                end
                tinsert(values, ns.WishValueText(entry, both))
            end
            return priority .. "#" .. wish.rank .. " " .. table.concat(values, both and ", " or " ")
        end
    end

    if info.priority then
        return priority .. "not on wishlist"
    end
    return "not on wishlist"
end

-- Every character with a wish or reserve for the item, best first.
function ns.CharactersWishingFor(itemLink)
    local itemID = ns.ItemID(itemLink)
    local results = {}
    if not itemID then
        return results
    end

    local seen = {}
    for character in pairs(data.wishlistData) do
        local wishes = ns.WishesFor(itemID, itemLink, character)
        local priority = ns.PriorityFor(itemID, character)
        if #wishes > 0 or priority then
            seen[character] = true
            tinsert(results, {
                name = character,
                wishes = wishes,
                priority = priority,
                value = ns.HighestWishValue(wishes)
            })
        end
    end
    for character in pairs(data.trinketPriorities) do
        local priority = not seen[character] and ns.PriorityFor(itemID, character)
        if priority then
            tinsert(results, {
                name = character,
                wishes = {},
                priority = priority,
                value = 0
            })
        end
    end

    table.sort(results, function(a, b)
        if (a.priority ~= nil) ~= (b.priority ~= nil) then
            return a.priority ~= nil
        end
        if a.priority and b.priority and a.priority ~= b.priority then
            return a.priority < b.priority
        end
        if a.value ~= b.value then
            return a.value > b.value
        end
        return a.name < b.name
    end)
    return results
end
