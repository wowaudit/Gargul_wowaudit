local _, ns = ...

local Gargul = ns.Gargul

-- Feeds wowaudit soft reserves into Gargul's own soft-reserve list, so Gargul's
-- SR markers, !sr whisper and roll priorities all work off the website's data.
local SoftReserves = ns.addon:NewModule("SoftReserves", "AceEvent-3.0", "AceTimer-3.0")

local ID_PREFIX = "wowaudit-"
local LOGIN_DELAY = 8

local function realmSuffix()
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    return realm and realm ~= "" and ("-" .. realm) or nil
end

-- softres.it names carry no realm; Gargul matches them against group members.
local function softResName(character)
    if ns.isForever then
        return character
    end
    local suffix = realmSuffix()
    if suffix and character:sub(-#suffix) == suffix then
        return character:sub(1, -#suffix - 1)
    end
    return character
end

local function gargulClass(class)
    if type(class) ~= "string" then
        return nil
    end
    class = strlower(class)
    if class == "deathknight" then
        return "death knight"
    elseif class == "demonhunter" then
        return "demon hunter"
    end
    return class
end

function SoftReserves:ExportID()
    return ("%s%s-%s"):format(ID_PREFIX, tostring(ns.data.teamID or 0), tostring(ns.data.timestamp or 0))
end

function SoftReserves:BuildExport()
    local classes = ns.data.softReserveInfo.classes or {}
    local entries = {}

    for character, priorities in pairs(ns.data.trinketPriorities) do
        local ranked = {}
        for itemID, rank in pairs(priorities) do
            local id = tonumber(itemID)
            if id then
                tinsert(ranked, {
                    id = id,
                    rank = tonumber(rank) or 99
                })
            end
        end
        table.sort(ranked, function(a, b)
            if a.rank == b.rank then
                return a.id < b.id
            end
            return a.rank < b.rank
        end)

        local class = gargulClass(classes[character])
        if #ranked > 0 and class then
            local items = {}
            for _, item in ipairs(ranked) do
                tinsert(items, {
                    id = item.id
                })
            end
            tinsert(entries, {
                name = softResName(character),
                class = class,
                note = "",
                plusOnes = 0,
                items = items
            })
        end
    end

    if #entries == 0 then
        return nil
    end

    return {
        metadata = {
            id = self:ExportID(),
            createdAt = ns.data.timestamp,
            updatedAt = ns.data.timestamp,
            hidden = false,
            url = "https://wowaudit.com"
        },
        softreserves = entries,
        hardreserves = {},
        bonusrolls = {}
    }
end

function SoftReserves:Encode(export)
    local LibDeflate = LibStub("LibDeflate")
    local json = Gargul.JSON:encode(export)
    local compressed = LibDeflate:CompressZlib(json)
    return Gargul.Base64.encode(compressed)
end

function SoftReserves:GargulListID()
    if not ns.GargulHas("SoftRes.available") then
        return nil
    end
    local ok, available = pcall(Gargul.SoftRes.available, Gargul.SoftRes)
    if not ok or not available then
        return nil
    end
    local reserves = Gargul.DB:get("SoftRes.SoftReserves")
    if type(reserves) ~= "table" or next(reserves) == nil then
        return nil
    end
    return tostring(Gargul.DB:get("SoftRes.MetaData.id") or "")
end

-- Only overwrite a list that's empty or one we loaded ourselves; a softres.it
-- import is the raid leader's call.
function SoftReserves:MayReplace()
    local id = self:GargulListID()
    return id == nil or id:sub(1, #ID_PREFIX) == ID_PREFIX
end

function SoftReserves:Import(force)
    if not ns.GargulHas("SoftRes.import") or not Gargul.Base64 or not Gargul.JSON then
        if force then
            ns.Print("This Gargul version can't import soft reserves.")
        end
        return false
    end
    if not ns.SoftReservesActive() then
        if force then
            ns.Print("Soft reserves are not enabled for this team on wowaudit.")
        end
        return false
    end
    if not force and self:GargulListID() == self:ExportID() then
        return false
    end

    local export = self:BuildExport()
    if not export then
        if force then
            ns.Print("Nobody has soft-reserved anything on wowaudit yet.")
        end
        return false
    end

    local encoded = self:Encode(export)
    local ok, result = pcall(Gargul.SoftRes.import, Gargul.SoftRes, encoded, force == true)
    if not ok or not result then
        ns.Print("Couldn't load the wowaudit soft reserves into Gargul.")
        if not ok then
            geterrorhandler()(result)
        end
        return false
    end

    ns.Print(("Loaded %d wowaudit soft reserves into Gargul."):format(#export.softreserves))
    return true
end

function SoftReserves:AutoImport()
    if not ns.Setting("autoSoftReserves") or not ns.SoftReservesActive() then
        return
    end
    if self:MayReplace() then
        self:Import(false)
    elseif not self.noticeShown then
        self.noticeShown = true
        ns.Print("Gargul already has soft reserves from elsewhere. Type /gwa sr to replace them with wowaudit's.")
    end
end

function SoftReserves:OnEnable()
    self:RegisterEvent("PLAYER_ENTERING_WORLD", function(_, isLogin, isReload)
        if isLogin or isReload then
            self:ScheduleTimer("AutoImport", LOGIN_DELAY)
        end
    end)
    ns.On("DATA_CHANGED", function()
        SoftReserves:AutoImport()
    end)
end
