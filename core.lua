local addonName, ns = ...

local GW = LibStub("AceAddon-3.0"):NewAddon(addonName, "AceConsole-3.0", "AceEvent-3.0", "AceTimer-3.0")
ns.addon = GW
ns.Gargul = _G.Gargul

ns.isForever = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT

ns.MEDIA = "Interface\\AddOns\\" .. addonName .. "\\Media\\"
ns.logoIcon = "|T" .. ns.MEDIA .. "logo:16:16:0:0:0:0:0:0:0:0|t"
ns.logoIconSmall = "|T" .. ns.MEDIA .. "logo:12:12:0:0:0:0:0:0:0:0|t"

local DEFAULT_SETTINGS = {
    valueDisplay = "VALUE",
    difficultyMatch = "LENIENT",
    sharing = "NEWEST",
    autoSoftReserves = true,
    rollNotes = true,
    itemPanel = true,
    rollerPopup = true,
    tooltips = true
}

-- Tiny in-addon event bus, so modules don't have to know about each other.
local listeners = {}

function ns.On(event, callback)
    listeners[event] = listeners[event] or {}
    tinsert(listeners[event], callback)
end

function ns.Fire(event, ...)
    for _, callback in ipairs(listeners[event] or {}) do
        local ok, err = pcall(callback, ...)
        if not ok then
            geterrorhandler()(err)
        end
    end
end

function ns.DB()
    GargulWowauditDB = type(GargulWowauditDB) == "table" and GargulWowauditDB or {}
    local db = GargulWowauditDB
    db.settings = type(db.settings) == "table" and db.settings or {}
    db.awards = type(db.awards) == "table" and db.awards or {}
    return db
end

function ns.Setting(key)
    local value = ns.DB().settings[key]
    if value == nil then
        return DEFAULT_SETTINGS[key]
    end
    return value
end

function ns.SetSetting(key, value)
    ns.DB().settings[key] = value
    ns.Fire("SETTING_CHANGED", key, value)
end

function ns.Print(...)
    GW:Print(...)
end

-- Gargul's internals are not a public API. Everything we hook goes through
-- here so a renamed method turns into a missing feature instead of a Lua error.
function ns.GargulHas(path)
    local node = ns.Gargul
    for part in string.gmatch(path, "[^%.]+") do
        if type(node) ~= "table" then
            return false
        end
        node = node[part]
    end
    return node ~= nil
end

local optionsTable = {
    type = "group",
    name = "Gargul - wowaudit",
    args = {
        wishes = {
            type = "group",
            inline = true,
            order = 1,
            name = "Wish settings",
            args = {
                valueDisplay = {
                    type = "select",
                    order = 1,
                    name = "Display values as",
                    desc = "Choose how to display wish values in Gargul.",
                    values = {
                        VALUE = "Value",
                        PERCENTAGE = "Percentage"
                    },
                    get = function()
                        return ns.Setting("valueDisplay")
                    end,
                    set = function(_, value)
                        ns.SetSetting("valueDisplay", value)
                    end
                },
                difficultyMatch = {
                    type = "select",
                    order = 2,
                    name = "Difficulty leniency",
                    width = "double",
                    desc = "Choose what data to display when there are no wishes for the loot's difficulty.",
                    values = {
                        STRICT = "Don't display wishes from other difficulties",
                        LENIENT = "Display wishes from the next highest difficulty with wishes",
                        ANY = "Search for wishes in any higher difficulty, per player"
                    },
                    get = function()
                        return ns.Setting("difficultyMatch")
                    end,
                    set = function(_, value)
                        ns.SetSetting("difficultyMatch", value)
                    end
                },
                sharing = {
                    type = "select",
                    order = 3,
                    name = "Shared data",
                    width = "double",
                    desc = "Choose what data to display when there is both shared data and data from your own desktop client.",
                    values = {
                        NEWEST = "Display the most recently synced data, regardless of source",
                        SELF = "Prefer displaying data from own synced data, even if older"
                    },
                    get = function()
                        return ns.Setting("sharing")
                    end,
                    set = function(_, value)
                        ns.SetSetting("sharing", value)
                    end
                }
            }
        },
        gargul = {
            type = "group",
            inline = true,
            order = 2,
            name = "Gargul",
            args = {
                autoSoftReserves = {
                    type = "toggle",
                    order = 1,
                    width = "full",
                    name = "Load wowaudit soft reserves into Gargul automatically",
                    desc = "Only when Gargul has no soft reserves yet, or the ones it has were loaded from wowaudit. Use /gwa sr to replace soft reserves from another source.",
                    get = function()
                        return ns.Setting("autoSoftReserves")
                    end,
                    set = function(_, value)
                        ns.SetSetting("autoSoftReserves", value)
                    end
                },
                rollNotes = {
                    type = "toggle",
                    order = 2,
                    width = "full",
                    name = "Show wishes in the roll window's note column",
                    desc = "Also adds each player's wish to their tooltip in Gargul's Award and Assign windows.",
                    get = function()
                        return ns.Setting("rollNotes")
                    end,
                    set = function(_, value)
                        ns.SetSetting("rollNotes", value)
                    end
                },
                itemPanel = {
                    type = "toggle",
                    order = 3,
                    width = "full",
                    name = "Show the wowaudit panel next to the roll window",
                    desc = "Loot council members also get it next to their roll popup while they can vote.",
                    get = function()
                        return ns.Setting("itemPanel")
                    end,
                    set = function(_, value)
                        ns.SetSetting("itemPanel", value)
                    end
                },
                rollerPopup = {
                    type = "toggle",
                    order = 4,
                    width = "full",
                    name = "Show your own wishes on Gargul's roll popup",
                    get = function()
                        return ns.Setting("rollerPopup")
                    end,
                    set = function(_, value)
                        ns.SetSetting("rollerPopup", value)
                    end
                },
                tooltips = {
                    type = "toggle",
                    order = 5,
                    width = "full",
                    name = "Show wishes in item tooltips",
                    get = function()
                        return ns.Setting("tooltips")
                    end,
                    set = function(_, value)
                        ns.SetSetting("tooltips", value)
                    end
                }
            }
        }
    }
}

local COMMANDS = {
    {"wishes", "Show synchronised wishlist data from wowaudit"},
    {"sr", "Load wowaudit soft reserves into Gargul, replacing the current ones"},
    {"share", "Share your wishlist data with the group, or request it if you have none"},
    {"roll <item id>", "Open Gargul's roll window with an item, by ID or link"},
    {"test [count]", "Add fake rollers from your wishlist data to the open Gargul roll"},
    {"award <item id> [name]", "Award an item through Gargul without a roll, to whoever wants it most by default"},
    {"options", "Open the settings"}
}

function GW:OnInitialize()
    ns.DB()

    LibStub("AceConfigRegistry-3.0"):RegisterOptionsTable(addonName, optionsTable)
    self.optionsFrame = LibStub("AceConfigDialog-3.0"):AddToBlizOptions(addonName, "Gargul - wowaudit")

    self:RegisterChatCommand("gwa", "SlashCommand")
end

function GW:OpenOptions()
    if Settings and Settings.OpenToCategory and self.optionsFrame and self.optionsFrame.name then
        local category = self.optionsFrame.name
        if Settings.GetCategory then
            local found = Settings.GetCategory(category)
            category = found and found.ID or category
        end
        Settings.OpenToCategory(category)
    elseif InterfaceOptionsFrame_OpenToCategory then
        InterfaceOptionsFrame_OpenToCategory(self.optionsFrame)
        InterfaceOptionsFrame_OpenToCategory(self.optionsFrame)
    end
end

function GW:SlashCommand(input)
    local command, rest = self:GetArgs(input or "", 2)
    command = command and strlower(command) or ""

    if command == "wishes" or command == "wishlists" or command == "wowaudit" then
        self:GetModule("WishFrame"):Show()
    elseif command == "sr" or command == "softres" then
        self:GetModule("SoftReserves"):Import(true)
    elseif command == "share" then
        local share = self:GetModule("ShareData")
        if ns.isSource then
            share:BroadcastNow()
        else
            share:RequestNow()
        end
    elseif command == "roll" then
        self:GetModule("TestSession"):OpenRoll(input:match("^%s*%S+%s+(.+)$"))
    elseif command == "award" then
        self:GetModule("TestSession"):Award(input:match("^%s*%S+%s+(.+)$"))
    elseif command == "test" then
        self:GetModule("TestSession"):Run(tonumber(rest))
    elseif command == "options" or command == "config" then
        self:OpenOptions()
    else
        ns.Print("Commands:")
        for _, entry in ipairs(COMMANDS) do
            print("  |cff33ff99/gwa " .. entry[1] .. "|r - " .. entry[2])
        end
    end
end
