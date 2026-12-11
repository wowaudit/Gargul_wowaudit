local _, ns = ...

local Gargul = ns.Gargul

-- /gwa test: fills the open Gargul roll-off with rolls from characters in the
-- wishlist data, so the wowaudit notes and panel can be checked without a raid.
local TestSession = ns.addon:NewModule("TestSession")

local DEFAULT_COUNT = 8
local MAX_COUNT = 40

local CLASSES = {"warrior", "paladin", "hunter", "rogue", "priest", "shaman", "mage", "warlock", "druid"}

local FALLBACK_BRACKETS = {{"MS", 1, 100, 2}, {"OS", 1, 99, 3}}

local function rollClass(character)
    local class = ns.data.softReserveInfo.classes and ns.data.softReserveInfo.classes[character]
    if type(class) == "string" then
        return strlower((class:gsub("%s", "")))
    end
    return CLASSES[math.random(#CLASSES)]
end

local function brackets()
    local configured = Gargul.Settings and Gargul.Settings:get("RollTracking.Brackets")
    local usable = {}
    for _, bracket in pairs(type(configured) == "table" and configured or {}) do
        if tonumber(bracket[2]) and tonumber(bracket[3]) then
            tinsert(usable, bracket)
        end
    end
    if #usable == 0 then
        return FALLBACK_BRACKETS
    end
    table.sort(usable, function(a, b)
        return (tonumber(a[4]) or 99) < (tonumber(b[4]) or 99)
    end)
    return usable
end

local function candidates(link, count, existing)
    local picked = {}
    local seen = {}
    for _, roll in ipairs(existing) do
        local key = ns.CharacterKey(roll.player)
        if key then
            seen[key] = true
        end
    end

    local function add(character, wishes)
        if #picked < count and not seen[character] then
            seen[character] = true
            tinsert(picked, {
                name = character,
                wishes = wishes
            })
        end
    end

    for _, entry in ipairs(ns.CharactersWishingFor(link)) do
        add(entry.name, #entry.wishes > 0 or entry.priority ~= nil)
    end

    local others = {}
    for character in pairs(ns.data.wishlistData) do
        if not seen[character] then
            tinsert(others, character)
        end
    end
    while #others > 0 and #picked < count do
        add(table.remove(others, math.random(#others)), false)
    end
    return picked
end

local LOAD_TIMEOUT = 3

-- Item links for items the player doesn't own only exist once the client has
-- loaded the item, which can take a moment for anything not seen this session.
function TestSession:WithItemLink(itemID, callback)
    local _, link = ns.GetItemInfo(itemID)
    if link then
        callback(link)
        return
    end

    self.pending = {
        itemID = itemID,
        callback = callback
    }
    ns.RequestItem(itemID)
    C_Timer.After(LOAD_TIMEOUT, function()
        if self.pending and self.pending.itemID == itemID then
            self.pending = nil
            ns.Print(("Item %d doesn't exist in this version of the game."):format(itemID))
        end
    end)
end

-- Opens Gargul's roll window with an item the player doesn't have to own or link.
function TestSession:OpenRoll(argument)
    local itemID = ns.ItemID(tonumber(argument) or argument)
    if not itemID then
        ns.Print("Usage: /gwa roll <item id or item link>")
        return
    end
    if not ns.GargulHas("MasterLooterUI.draw") then
        ns.Print("This Gargul version has no roll window to open.")
        return
    end

    self:WithItemLink(itemID, function(link)
        Gargul.MasterLooterUI:draw(link)
    end)
end

-- Awards an item through Gargul without a roll, so the loot history upload can be
-- checked solo. Without a name it goes to whoever wants the item most.
function TestSession:Award(argument)
    local itemArgument, name = (argument or ""):match("^%s*(%S+)%s*(.-)%s*$")
    local itemID = ns.ItemID(tonumber(itemArgument) or itemArgument)
    if not itemID then
        ns.Print("Usage: /gwa award <item id> [character name]")
        return
    end
    if not ns.GargulHas("AwardedLoot.addWinner") then
        ns.Print("This Gargul version can't award items.")
        return
    end

    self:WithItemLink(itemID, function(link)
        local winner = name ~= "" and ns.CharacterKey(name) or nil
        if not winner then
            local top = ns.CharactersWishingFor(link)[1]
            winner = top and top.name
        end
        if not winner then
            ns.Print("Nobody wishes for that item. Add a name: /gwa award <item id> <character name>")
            return
        end

        Gargul.AwardedLoot:addWinner({
            winner = winner,
            itemLink = link,
            announce = false
        })
        ns.Print(("Awarded %s to %s. /reload to save it for the desktop client."):format(link, ns.ShortName(winner)))
    end)
end

function TestSession:OnInitialize()
    ns.On("ITEM_LOADED", function(itemID)
        local pending = TestSession.pending
        if not pending or pending.itemID ~= itemID then
            return
        end
        local _, link = ns.GetItemInfo(itemID)
        if link then
            TestSession.pending = nil
            pending.callback(link)
        end
    end)
end

function TestSession:Run(count)
    count = math.max(1, math.min(MAX_COUNT, tonumber(count) or DEFAULT_COUNT))

    local RollOff = Gargul.RollOff
    local current = RollOff and RollOff.CurrentRollOff
    if not current or not current.itemLink or current.itemLink == "" or not current.itemID or
        type(current.Rolls) ~= "table" then
        ns.Print("Start a roll-off in Gargul first (/gl roll with an item), then run /gwa test again.")
        return
    end
    if not ns.DataPresent() then
        ns.Print("No wishlist data to take names from. Run the wowaudit desktop client first.")
        return
    end

    local available = brackets()
    local picked = candidates(current.itemLink, count, current.Rolls)
    if #picked == 0 then
        ns.Print("Everyone in the wishlist data has already rolled.")
        return
    end

    for _, candidate in ipairs(picked) do
        local bracket = candidate.wishes and available[1] or available[math.random(#available)]
        local low, high = tonumber(bracket[2]), tonumber(bracket[3])
        tinsert(current.Rolls, {
            player = candidate.name,
            class = rollClass(candidate.name),
            amount = math.random(low, high),
            min = low,
            max = high,
            time = GetServerTime(),
            classification = bracket[1],
            priority = bracket[4]
        })
    end

    if type(RollOff.refreshRollsTable) == "function" then
        RollOff:refreshRollsTable()
    end
    ns.Print(("Added %d test rolls to the current roll-off."):format(#picked))
end
