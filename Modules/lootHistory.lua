local _, ns = ...

local Gargul = ns.Gargul

-- Gargul's award history has no room for our data, so we keep it next to it,
-- keyed by Gargul's checksum. The desktop client joins the two.
local LootHistory = ns.addon:NewModule("LootHistory")

local RETENTION_SECONDS = 180 * 24 * 60 * 60
local WISH_FIELDS = {"id", "v", "p", "sp", "s", "b", "c", "l", "difficulty"}

local function sanitiseWishes(wishes)
    local result = {}
    for _, wish in ipairs(wishes or {}) do
        local copy = {}
        for _, field in ipairs(WISH_FIELDS) do
            copy[field] = wish[field]
        end
        copy.v = copy.v or wish.value
        copy.p = copy.p or wish.percent
        copy.sp = copy.sp or wish.spec
        copy.s = copy.s or wish.status
        copy.b = copy.b or wish.bonus
        copy.c = copy.c or wish.comment
        copy.l = copy.l or wish.level
        tinsert(result, copy)
    end
    return result
end

local function sameResponseAmount(entry)
    local rolls = entry.Rolls
    if type(rolls) ~= "table" or #rolls == 0 then
        return nil
    end

    local classification = entry.winningRollType
    if not classification then
        for _, roll in ipairs(rolls) do
            if Gargul:playerNamesMatch(roll.player, entry.awardedTo) then
                classification = roll.classification
                break
            end
        end
    end
    if not classification then
        return nil
    end

    local players = {}
    local count = 0
    for _, roll in ipairs(rolls) do
        if roll.classification == classification and roll.player and not players[roll.player] then
            players[roll.player] = true
            count = count + 1
        end
    end
    return count > 0 and count or nil
end

local function itemString(link)
    return type(link) == "string" and link:match("item:[%-%d:]+") or nil
end

local function winnerGear(entry)
    if not ns.GargulHas("RollOff.getRelevantGearForPlayer") then
        return nil, nil
    end
    local ok, gear = pcall(Gargul.RollOff.getRelevantGearForPlayer, Gargul.RollOff, entry.awardedTo, entry.itemLink)
    if not ok or type(gear) ~= "table" then
        return nil, nil
    end
    return itemString(gear[1]), itemString(gear[2])
end

function LootHistory:Record(entry, isEdit)
    if type(entry) ~= "table" or not entry.checksum or entry.isBonusLoot then
        return
    end
    if entry.awardedTo == Gargul.Exporter.disenchantedItemIdentifier or not ns.IsMe(entry.awardedBy) then
        return
    end

    local awards = ns.DB().awards
    local existing = awards[entry.checksum]
    local character = ns.CharacterKey(entry.awardedTo)
    local info = ns.WishDataFor(character, entry.itemLink)

    -- An edit can move the item to someone else; their gear isn't known then.
    local gear1, gear2 = winnerGear(entry)
    if isEdit and existing and existing.winner == entry.awardedTo then
        gear1, gear2 = existing.gear1, existing.gear2
    end

    local difficultyID = existing and existing.difficultyID
    if not difficultyID then
        local _, instanceType, instanceDifficulty = GetInstanceInfo()
        difficultyID = instanceType == "raid" and instanceDifficulty or nil
    end

    awards[entry.checksum] = {
        at = entry.timestamp or GetServerTime(),
        winner = entry.awardedTo,
        character = character,
        wishes = sanitiseWishes(info.wishes),
        priority = info.priority,
        sameResponseAmount = sameResponseAmount(entry) or (existing and existing.sameResponseAmount),
        difficultyID = difficultyID,
        gear1 = gear1,
        gear2 = gear2
    }
end

function LootHistory:Remove(entry)
    local awards = ns.DB().awards
    if type(entry) == "table" and entry.checksum then
        awards[entry.checksum] = nil
        return
    end

    -- Bulk deletes come without a payload; drop whatever Gargul no longer has.
    local history = Gargul.DB and Gargul.DB.AwardHistory or {}
    for checksum in pairs(awards) do
        if not history[checksum] then
            awards[checksum] = nil
        end
    end
end

function LootHistory:Prune()
    local cutoff = GetServerTime() - RETENTION_SECONDS
    local awards = ns.DB().awards
    for checksum, award in pairs(awards) do
        if type(award) ~= "table" or (award.at or 0) < cutoff then
            awards[checksum] = nil
        end
    end
end

local function guarded(method, ...)
    local ok, err = pcall(method, LootHistory, ...)
    if not ok then
        geterrorhandler()(err)
    end
end

function LootHistory:OnInitialize()
    self:Prune()

    if not ns.GargulHas("Events.register") then
        return
    end
    Gargul.Events:register("GargulWowauditItemAwarded", "GL.ITEM_AWARDED", function(_, entry)
        guarded(LootHistory.Record, entry, false)
    end)
    Gargul.Events:register("GargulWowauditItemAwardEdited", "GL.ITEM_AWARD_EDITED", function(_, entry)
        guarded(LootHistory.Record, entry, true)
    end)
    Gargul.Events:register("GargulWowauditItemUnawarded", "GL.ITEM_UNAWARDED", function(_, entry)
        guarded(LootHistory.Remove, entry)
    end)
end
