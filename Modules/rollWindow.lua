local _, ns = ...

local Theme = ns.Theme
local SlotWishes = ns.SlotWishes
local Gargul = ns.Gargul

-- The loot master's side: wowaudit notes in Gargul's roll table, and a panel next
-- to the roll, award or assign window (or a council member's roll popup) ranking
-- every wish for the item.
local RollWindow = ns.addon:NewModule("RollWindow")

local PANEL_WIDTH = 280
local ROW_HEIGHT = 18
local MAX_ROWS = 14
local PADDING = 8
local HEADER_HEIGHT = 40
local FOOTER_HEIGHT = 20
local POLL_INTERVAL = 0.3

function ns.ClassColorHex(name, character)
    local class = character and ns.data.softReserveInfo.classes and ns.data.softReserveInfo.classes[character]
    if not class and name and Gargul and Gargul.playerClassByName then
        local ok, result = pcall(Gargul.playerClassByName, Gargul, name)
        class = ok and result or nil
    end
    if type(class) ~= "string" then
        return nil
    end
    local token = strupper((class:gsub("%s", "")))
    local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]
    if not color then
        return nil
    end
    return color.colorStr or format("ff%02x%02x%02x", color.r * 255, color.g * 255, color.b * 255)
end

function ns.ShortName(character)
    if not character then
        return "?"
    end
    return character:match("^([^%-]+)") or character
end

function ns.ColoredName(name, character)
    local hex = ns.ClassColorHex(name, character)
    local short = ns.ShortName(character or name)
    return hex and ("|c" .. hex .. short .. "|r") or short
end

local function rollWindow()
    if not ns.GargulHas("MasterLooterUI") or not ns.GargulHas("Interface.get") then
        return nil
    end
    local ok, window = pcall(Gargul.Interface.get, Gargul.Interface, Gargul.MasterLooterUI, "Window")
    return ok and window or nil
end

local function awardInterface()
    return Gargul.Interface and Gargul.Interface.Award and Gargul.Interface.Award.Award
end

local function assignInterface()
    return Gargul.Interface and Gargul.Interface.GargulMasterLoot and Gargul.Interface.GargulMasterLoot.Assign
end

-- Gargul's Award window (/gl award) hands out an item without a roll.
local function awardWindow()
    local Award = awardInterface()
    local frame = Award and Award.Window and Award.Window.frame
    if not frame or not frame:IsShown() or type(Award.itemLink) ~= "function" then
        return nil
    end
    local ok, link = pcall(Award.itemLink, Award)
    if not ok or type(link) ~= "string" or not link:find("|Hitem:", 1, true) then
        link = nil
    end
    return frame, link
end

-- Gargul's own master loot mode asks who gets an item before a countdown runs out.
local function assignWindow()
    local Assign = assignInterface()
    local frame = Assign and Assign.Window
    if not frame or not frame:IsShown() then
        return nil
    end
    local Monitor = Gargul.GargulMasterLoot and Gargul.GargulMasterLoot.Monitor
    local rolls = Monitor and Monitor.OpenRolls
    local roll = type(rolls) == "table" and Assign.rollKey and rolls[Assign.rollKey]
    return frame, type(roll) == "table" and roll.itemLink or nil
end

-- Loot council members vote from the roll popup's tracker, which has no room for
-- notes, so they get the panel next to the popup instead.
local function councilPopup()
    local LootCouncil = Gargul.LootCouncil
    if not LootCouncil or type(LootCouncil.userIsMember) ~= "function" then
        return nil
    end
    local ok, isMember = pcall(LootCouncil.userIsMember, LootCouncil)
    local session = LootCouncil.Session
    local popup = Gargul.RollerUI and Gargul.RollerUI.Window
    if not ok or not isMember or not session or not popup or not popup:IsShown() then
        return nil
    end
    return popup, session.itemLink
end

-- What the loot master is looking at: the running roll, otherwise the item box.
local function currentItemLink()
    local RollOff = Gargul.RollOff
    local current = RollOff and RollOff.CurrentRollOff
    local rolledLink = current and current.itemLink ~= "" and current.itemLink or nil

    if RollOff and RollOff.inProgress and rolledLink then
        return rolledLink, true
    end

    local ok, box = pcall(Gargul.Interface.get, Gargul.Interface, Gargul.MasterLooterUI, "EditBox.Item")
    local text = ok and box and box.GetText and box:GetText()
    if type(text) == "string" and text:find("|Hitem:", 1, true) then
        return text, text == rolledLink
    end
    return rolledLink, rolledLink ~= nil
end

local function rollsByCharacter(link, isRolled)
    local byCharacter = {}
    local current = Gargul.RollOff and Gargul.RollOff.CurrentRollOff
    if not isRolled or not current or type(current.Rolls) ~= "table" or current.itemLink ~= link then
        return byCharacter
    end
    for _, roll in ipairs(current.Rolls) do
        local key = ns.CharacterKey(roll.player)
        if key then
            local best = byCharacter[key]
            if not best or (tonumber(roll.priority) or 99) < (tonumber(best.priority) or 99) or
                ((roll.priority == best.priority) and (roll.amount or 0) > (best.amount or 0)) then
                byCharacter[key] = {
                    player = roll.player,
                    amount = roll.amount,
                    classification = roll.classification,
                    priority = roll.priority,
                    class = roll.class
                }
            end
        end
    end
    return byCharacter
end

-- Roll table notes -------------------------------------------------------------

function RollWindow:WrapRollData()
    local RollOff = Gargul.RollOff
    if self.wrappedRollData or not RollOff or type(RollOff.buildSortedRollData) ~= "function" then
        return
    end

    local original = RollOff.buildSortedRollData
    RollOff.buildSortedRollData = function(rollOff, ...)
        local rolls = original(rollOff, ...)
        local ok, err = pcall(RollWindow.Annotate, RollWindow, rolls, rollOff.CurrentRollOff)
        if not ok then
            geterrorhandler()(err)
        end
        return rolls
    end
    self.wrappedRollData = true
end

function RollWindow:Annotate(rolls, current)
    if not ns.Setting("rollNotes") or not ns.DataPresent() or type(rolls) ~= "table" or not current then
        return
    end
    local link = current.itemLink
    if not link or link == "" then
        return
    end

    local SoftRes = Gargul.SoftRes
    for _, entry in ipairs(rolls) do
        if type(entry) == "table" and type(entry.rollNotes) == "table" and entry.player then
            local info = ns.WishDataFor(ns.CharacterKey(entry.player), link)

            -- Gargul already prints "SR" for reserves it knows about.
            if info.priority and SoftRes and SoftRes.itemIDIsReservedByPlayer then
                local ok, reserved = pcall(SoftRes.itemIDIsReservedByPlayer, SoftRes, current.itemID,
                    strlower(Gargul:stripRealm(entry.player)))
                if ok and reserved then
                    info.priority = nil
                end
            end

            tinsert(entry.rollNotes, ns.CompactSummary(info))
        end
    end
end

-- Player tiles in the Award and Assign windows ----------------------------------

local function gridItemLink(grid)
    local Award, Assign = awardInterface(), assignInterface()
    local _, link
    if Award and grid == Award.Grid then
        _, link = awardWindow()
    elseif Assign and grid == Assign.Grid then
        _, link = assignWindow()
    end
    return link
end

local function addTileLine(grid, tile)
    if not ns.Setting("rollNotes") or not ns.DataPresent() or not tile.Player or not GameTooltip:IsOwned(tile) then
        return
    end
    local link = gridItemLink(grid)
    if not link then
        return
    end
    local info = ns.WishDataFor(ns.CharacterKey(tile.Player.name), link)
    GameTooltip:AddLine(ns.logoIconSmall .. " " .. ns.CompactSummary(info, true), 1, 1, 1)
    GameTooltip:Show()
end

function RollWindow:HookPlayerTiles()
    local PlayerGrid = Gargul.Interface and Gargul.Interface.PlayerGrid
    if self.hookedTiles or not PlayerGrid or type(PlayerGrid.tile) ~= "function" then
        return
    end

    local original = PlayerGrid.tile
    PlayerGrid.tile = function(grid, ...)
        local tile = original(grid, ...)
        if tile and not tile.gargulWowauditHooked then
            tile.gargulWowauditHooked = true
            tile:HookScript("OnEnter", function(self)
                local ok, err = pcall(addTileLine, grid, self)
                if not ok then
                    geterrorhandler()(err)
                end
            end)
        end
        return tile
    end
    self.hookedTiles = true
end

function RollWindow:RefreshRollTable()
    if ns.GargulHas("RollOff.refreshRollsTable") then
        pcall(Gargul.RollOff.refreshRollsTable, Gargul.RollOff)
    end
end

-- Side panel -------------------------------------------------------------------

function RollWindow:CreatePanel()
    if self.panel then
        return self.panel
    end

    local panel = Theme:Panel(UIParent, "GargulWowauditRollPanel")
    panel:SetWidth(PANEL_WIDTH)
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:Hide()

    local logo = panel:CreateTexture(nil, "ARTWORK")
    logo:SetTexture(ns.MEDIA .. "logo")
    logo:SetSize(16, 16)
    logo:SetPoint("TOPLEFT", PADDING, -PADDING)

    panel.title = Theme:Value(panel, 12, true)
    panel.title:SetPoint("LEFT", logo, "RIGHT", 6, 0)
    panel.title:SetText("wowaudit wishes")

    panel.help = Theme:WishColorHelp(panel, 16, 11)
    panel.help:SetPoint("TOPRIGHT", -PADDING, -PADDING)

    panel.valueToggle = Theme:Button(panel, "", 64, 16)
    panel.valueToggle.text:SetFont(Theme:Font(10))
    panel.valueToggle:SetPoint("RIGHT", panel.help, "LEFT", -4, 0)
    panel.valueToggle:SetScript("OnClick", function()
        ns.SetSetting("valueDisplay", ns.Setting("valueDisplay") == "VALUE" and "PERCENTAGE" or "VALUE")
    end)

    panel.item = Theme:ItemChip(panel, PANEL_WIDTH - PADDING * 2, 14)
    panel.item:SetPoint("TOPLEFT", logo, "BOTTOMLEFT", 0, -6)

    local divider = Theme:Divider(panel)
    divider:SetPoint("TOPLEFT", PADDING, -HEADER_HEIGHT - 2)
    divider:SetPoint("TOPRIGHT", -PADDING, -HEADER_HEIGHT - 2)

    panel.rows = {}
    for index = 1, MAX_ROWS do
        local row = CreateFrame("Button", nil, panel)
        row:SetHeight(ROW_HEIGHT)
        row:SetPoint("TOPLEFT", PADDING, -HEADER_HEIGHT - 6 - (index - 1) * ROW_HEIGHT)
        row:SetPoint("TOPRIGHT", -PADDING, -HEADER_HEIGHT - 6 - (index - 1) * ROW_HEIGHT)

        row.hover = Theme:Fill(row, "hover", "BACKGROUND")
        row.hover:SetAlpha(0)

        row.rank = Theme:Value(row, 11)
        row.rank:SetPoint("LEFT", 2, 0)
        row.rank:SetWidth(26)
        row.rank:SetTextColor(Theme:Color("dim"))

        row.name = Theme:Value(row, 12)
        row.name:SetPoint("LEFT", row.rank, "RIGHT", 2, 0)
        row.name:SetWidth(96)
        row.name:SetWordWrap(false)

        row.roll = Theme:Value(row, 11)
        row.roll:SetPoint("RIGHT", -2, 0)
        row.roll:SetWidth(52)
        row.roll:SetJustifyH("RIGHT")
        row.roll:SetTextColor(Theme:Color("label"))

        row.value = Theme:Value(row, 12)
        row.value:SetPoint("LEFT", row.name, "RIGHT", 4, 0)
        row.value:SetPoint("RIGHT", row.roll, "LEFT", -4, 0)
        row.value:SetJustifyH("LEFT")
        row.value:SetWordWrap(false)

        row:SetScript("OnEnter", function(self)
            self.hover:SetAlpha(1)
            if self.character and panel.link then
                local info = ns.WishDataFor(self.character, panel.link)
                SlotWishes:ShowPopup(self, info, ns.ShortName(self.character), "TOPRIGHT", "TOPLEFT", -PADDING - 2, 0)
            end
        end)
        row:SetScript("OnLeave", function(self)
            self.hover:SetAlpha(0)
            SlotWishes:HidePopup(self)
        end)

        panel.rows[index] = row
    end

    panel.empty = Theme:Value(panel, 11)
    panel.empty:SetPoint("TOPLEFT", PADDING, -HEADER_HEIGHT - 8)
    panel.empty:SetPoint("TOPRIGHT", -PADDING, -HEADER_HEIGHT - 8)
    panel.empty:SetJustifyH("LEFT")
    panel.empty:SetWordWrap(true)
    panel.empty:SetTextColor(Theme:Color("dim"))

    panel.footer = Theme:Value(panel, 10)
    panel.footer:SetPoint("BOTTOMLEFT", PADDING, PADDING - 2)
    panel.footer:SetPoint("BOTTOMRIGHT", -PADDING, PADDING - 2)
    panel.footer:SetTextColor(Theme:Color("label"))

    panel.offset = 0
    panel.entries = {}
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        local maxOffset = math.max(0, #panel.entries - MAX_ROWS)
        local offset = math.min(maxOffset, math.max(0, panel.offset - delta * 3))
        if offset ~= panel.offset then
            panel.offset = offset
            SlotWishes:HidePopup()
            RollWindow:RenderRows()
        end
    end)

    self.panel = panel
    return panel
end

local function footerText()
    if not ns.DataPresent() then
        return "No wishlist data. Use /gwa share to request it from the group."
    end
    local days = ns.WishlistAgeWarning()
    local updated = "Updated " .. date("%b %d, %H:%M", ns.data.timestamp)
    if days then
        return ns.WithColor(updated .. " (" .. days .. " days old)", "w")
    end
    return updated
end

function RollWindow:Render(link, isRolled)
    local panel = self:CreatePanel()
    if panel.link ~= link then
        panel.offset = 0
    end
    panel.link = link
    panel.valueToggle:SetLabel(ns.Setting("valueDisplay") == "VALUE" and "Show %" or "Show value")
    panel.item:SetItem(link, "No item selected")
    ns.RequestItem(link)

    local entries = {}
    local rolls = rollsByCharacter(link, isRolled)
    local listed = {}

    if link and ns.DataPresent() then
        for _, entry in ipairs(ns.CharactersWishingFor(link)) do
            entry.roll = rolls[entry.name]
            listed[entry.name] = true
            tinsert(entries, entry)
        end
    end
    for character, roll in pairs(rolls) do
        if not listed[character] then
            tinsert(entries, {
                name = character,
                wishes = {},
                roll = roll,
                value = 0
            })
        end
    end

    local rank = 0
    for _, entry in ipairs(entries) do
        if #entry.wishes > 0 or entry.priority then
            rank = rank + 1
            entry.rank = rank
        end
    end

    panel.entries = entries
    panel.offset = math.min(panel.offset, math.max(0, #entries - MAX_ROWS))
    self:RenderRows()
end

function RollWindow:RenderRows()
    local panel = self.panel
    local entries = panel.entries
    local link = panel.link

    for index, row in ipairs(panel.rows) do
        local entry = entries[panel.offset + index]
        if not entry then
            row:Hide()
            row.character = nil
        else
            row.character = entry.name
            row.rank:SetText(entry.rank and ("#" .. entry.rank) or "")
            row.name:SetText(ns.ColoredName(entry.roll and entry.roll.player, entry.name))

            local parts = {}
            if entry.priority then
                tinsert(parts, ns.PriorityLabel(entry.priority))
            end
            for wishIndex, wish in ipairs(entry.wishes) do
                if wishIndex > 2 then
                    break
                end
                tinsert(parts, ns.DisplayWish(wish))
            end
            if #parts == 0 then
                tinsert(parts, ns.WithColor("not on wishlist", "dim"))
            end
            row.value:SetText(table.concat(parts, " "))

            local roll = entry.roll
            row.roll:SetText(roll and ((roll.classification or "") .. " " .. (roll.amount or "")) or "")
            row:Show()
        end
    end

    local shown = math.min(#entries, MAX_ROWS)
    if not link then
        panel.empty:SetText("Put an item in the Gargul window to see who wishes for it.")
        panel.empty:Show()
        shown = 2
    elseif #entries == 0 then
        panel.empty:SetText(ns.DataPresent() and "Nobody has this item on their wishlist." or "")
        panel.empty:Show()
        shown = 2
    else
        panel.empty:Hide()
    end

    if link and #entries > MAX_ROWS then
        panel.footer:SetText(("%d-%d of %d, scroll for more"):format(panel.offset + 1, panel.offset + shown, #entries))
    else
        panel.footer:SetText(footerText())
    end

    panel:SetHeight(HEADER_HEIGHT + 8 + shown * ROW_HEIGHT + FOOTER_HEIGHT + PADDING)
end

-- The window the panel sits next to, the item it's for, and whether that item is
-- being rolled for. An open Assign window has a countdown running, so it goes first.
local function panelSource()
    local frame, link = assignWindow()
    if frame then
        return frame, link, false
    end

    frame, link = awardWindow()
    if frame then
        return frame, link, false
    end

    local window = rollWindow()
    frame = window and window.frame
    if frame and frame:IsShown() then
        local isRolled
        link, isRolled = currentItemLink()
        return frame, link, isRolled
    end

    frame, link = councilPopup()
    if frame then
        local current = Gargul.RollOff and Gargul.RollOff.CurrentRollOff
        local rolledLink = current and current.itemLink ~= "" and current.itemLink or nil
        link = link or rolledLink
        return frame, link, link ~= nil and link == rolledLink
    end
end

function RollWindow:Poll()
    local frame, link, isRolled = panelSource()

    if not ns.Setting("itemPanel") or not frame then
        if self.panel and self.panel:IsShown() then
            self.panel:Hide()
            SlotWishes:HidePopup()
        end
        self.signature = nil
        return
    end

    local current = Gargul.RollOff and Gargul.RollOff.CurrentRollOff
    local rollCount = (isRolled and current and type(current.Rolls) == "table") and #current.Rolls or 0
    local signature = table.concat({tostring(link), rollCount, tostring(ns.data.timestamp),
                                    ns.Setting("valueDisplay"), tostring(self.dirty)}, "|")

    local panel = self:CreatePanel()
    if signature ~= self.signature then
        self.signature = signature
        self:Render(link, isRolled)
    end

    if not panel:IsShown() or panel.anchor ~= frame then
        panel.anchor = frame
        panel:SetParent(UIParent)
        panel:SetFrameStrata(frame:GetFrameStrata())
        panel:ClearAllPoints()
        panel:SetPoint("TOPRIGHT", frame, "TOPLEFT", -4, 0)
        panel:Show()
    end
end

function RollWindow:Invalidate()
    self.dirty = (self.dirty or 0) + 1
    self:RefreshRollTable()
end

function RollWindow:OnInitialize()
    self:WrapRollData()
    self:HookPlayerTiles()

    local elapsed = 0
    self.driver = CreateFrame("Frame")
    self.driver:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + delta
        if elapsed < POLL_INTERVAL then
            return
        end
        elapsed = 0
        local ok, err = pcall(RollWindow.Poll, RollWindow)
        if not ok then
            RollWindow.driver:SetScript("OnUpdate", nil)
            geterrorhandler()(err)
        end
    end)

    ns.On("DATA_CHANGED", function()
        RollWindow:Invalidate()
    end)
    ns.On("ITEM_LOADED", function()
        if RollWindow.panel and RollWindow.panel:IsShown() then
            RollWindow.dirty = (RollWindow.dirty or 0) + 1
        end
    end)
    ns.On("SETTING_CHANGED", function(key)
        if key == "valueDisplay" or key == "difficultyMatch" or key == "rollNotes" then
            RollWindow:Invalidate()
        end
    end)
end
