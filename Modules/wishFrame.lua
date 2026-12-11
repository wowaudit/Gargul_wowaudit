local _, ns = ...

local Theme = ns.Theme
local ST = LibStub("ScrollingTable")

-- Read-only browser of every synced wish and soft reserve (/gwa wishes).
local WishFrame = ns.addon:NewModule("WishFrame")

local ROW_HEIGHT = 20
local VISIBLE_ROWS = 25
local FRAME_NAME = "GargulWowauditWishFrame"

local DIFFICULTIES = {
    N = "Normal",
    H = "Heroic",
    M = "Mythic",
    R = "LFR"
}

local STATUSES = {
    b = "Best",
    n = "Not best",
    o = "Outdated"
}

local COL = {
    difficulty = 1,
    name = 2,
    item = 3,
    spec = 4,
    status = 5,
    value = 6,
    percent = 7
}

local function sortBy(kind)
    return function(st, rowa, rowb, sortbycol)
        local column = st.cols[sortbycol]
        local a, b = st:GetRow(rowa)[sortbycol].sortValue, st:GetRow(rowb)[sortbycol].sortValue
        local direction = column.sort or column.defaultsort or 1
        if kind == "number" then
            a, b = tonumber(a) or 0, tonumber(b) or 0
        else
            a, b = tostring(a or ""), tostring(b or "")
        end
        if direction == 1 then
            return a < b
        end
        return a > b
    end
end

local function setItemCell(rowFrame, cellFrame, data, cols, row, realrow, column)
    if not realrow or not data[realrow] then
        cellFrame.text:SetText("")
        return
    end
    local link = data[realrow][column].value
    cellFrame:SetScript("OnEnter", function(self)
        Theme:ShowItemTooltip(self, link)
    end)
    cellFrame:SetScript("OnLeave", function()
        Theme:HideItemTooltip()
    end)
    cellFrame.text:SetText(link)
end

local function columns()
    return {{
        name = "Difficulty",
        width = 60
    }, {
        name = "Name",
        width = 150
    }, {
        name = "Item",
        width = 200,
        comparesort = sortBy("string"),
        DoCellUpdate = setItemCell
    }, {
        name = "",
        width = 20
    }, {
        name = "Status",
        width = 60
    }, {
        name = "Value",
        width = 70,
        comparesort = sortBy("number")
    }, {
        name = "Percent",
        width = 60,
        comparesort = sortBy("number")
    }}
end

local function itemCell(itemID, bonus)
    local link = ns.WishItemLink(itemID, bonus)
    local name, fullLink = ns.GetItemInfo(link)
    if not name then
        ns.RequestItem(itemID)
    end
    return {
        value = fullLink or ("Loading ... (" .. itemID .. ")"),
        sortValue = name or ""
    }
end

function WishFrame:BuildRows()
    local data = ns.data
    local rows = {}
    local characters = {}
    local wishes = 0
    local seenPriorities = {}

    for character, diffs in pairs(data.wishlistData) do
        characters[character] = true
        for difficulty, items in pairs(diffs) do
            for _, item in ipairs(items) do
                item = ns.TransformWish(item)
                local row = {}
                local priority = ns.PriorityFor(item.id, character)
                local valueText = ns.WithColor(item.value, ns.WishDisplayColor(item))
                if priority then
                    valueText = ns.PriorityLabel(priority) .. ", " .. valueText
                    seenPriorities[character .. ":" .. item.id] = true
                end

                row[COL.difficulty] = DIFFICULTIES[difficulty] or difficulty
                row[COL.name] = character
                row[COL.item] = itemCell(item.id, item.bonus)
                row[COL.spec] = ns.SpecIcon(item.spec, 16)
                row[COL.status] = ns.WithColor(STATUSES[item.status] or "", item.status)
                row[COL.value] = {
                    value = valueText,
                    sortValue = tonumber(item.value) or 0
                }
                row[COL.percent] = {
                    value = tonumber(item.percent) and ns.WithColor(item.percent .. "%", item.status) or "",
                    sortValue = tonumber(item.percent) or 0
                }
                tinsert(rows, row)
                wishes = wishes + 1
            end
        end
    end

    for character, items in pairs(data.trinketPriorities) do
        characters[character] = true
        for itemID, rank in pairs(items) do
            if not seenPriorities[character .. ":" .. itemID] then
                local row = {}
                row[COL.difficulty] = ""
                row[COL.name] = character
                row[COL.item] = itemCell(tonumber(itemID))
                row[COL.spec] = ""
                row[COL.status] = ""
                row[COL.value] = {
                    value = ns.PriorityLabel(rank),
                    sortValue = 0
                }
                row[COL.percent] = {
                    value = "",
                    sortValue = 0
                }
                tinsert(rows, row)
                wishes = wishes + 1
            end
        end
    end

    local characterCount = 0
    for _ in pairs(characters) do
        characterCount = characterCount + 1
    end
    return rows, wishes, characterCount
end

function WishFrame:Show()
    local frame = self:GetFrame()
    local rows, wishes, characters = self:BuildRows()

    if not ns.DataPresent() then
        frame.info:SetText(ns.WithColor(
            "No wishlist data found. Run the wowaudit desktop client, or request data from your group.", "o"))
    else
        frame.info:SetText(wishes .. " wishes, " .. characters .. " characters. Updated " ..
                               date("%b %d, %H:%M", ns.data.timestamp))
    end

    frame.st:SetData(rows, true)
    self:UpdateShareStatus()
    frame:Show()
end

function WishFrame:GetFrame()
    if self.frame then
        return self.frame
    end

    local frame = Theme:Panel(UIParent, FRAME_NAME)
    frame:SetFrameStrata("HIGH")
    frame:SetPoint("CENTER")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:Hide()

    local logo = frame:CreateTexture(nil, "ARTWORK")
    logo:SetTexture(ns.MEDIA .. "logo")
    logo:SetSize(18, 18)
    logo:SetPoint("TOPLEFT", 10, -10)

    local title = Theme:Value(frame, 14, true)
    title:SetPoint("LEFT", logo, "RIGHT", 6, 0)
    title:SetText("Gargul - wowaudit - Wishes")

    local st = ST:CreateST(columns(), VISIBLE_ROWS, ROW_HEIGHT, nil, frame)
    st.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -50)
    frame.st = st
    frame:SetSize(st.frame:GetWidth() + 20, 50 + VISIBLE_ROWS * ROW_HEIGHT + 90)

    local close = Theme:Button(frame, "Close", 90, 22)
    close:SetPoint("BOTTOMRIGHT", -10, 10)
    close:SetScript("OnClick", function()
        frame:Hide()
    end)

    local action = Theme:Button(frame, "", 110, 22)
    action:SetPoint("RIGHT", close, "LEFT", -8, 0)
    action:SetScript("OnClick", function()
        local share = ns.addon:GetModule("ShareData")
        if ns.isSource then
            share:BroadcastNow()
        else
            share:RequestNow()
        end
    end)
    frame.action = action

    frame.info = Theme:Value(frame, 12)
    frame.info:SetPoint("BOTTOMLEFT", 12, 16)

    frame.status = Theme:Value(frame, 11)
    frame.status:SetPoint("BOTTOMLEFT", frame.info, "TOPLEFT", 0, 10)
    frame.status:SetTextColor(Theme:Color("label"))

    frame.statusBar = Theme:Bar(frame, 200, 3)
    frame.statusBar:SetPoint("LEFT", frame.status, "RIGHT", 10, 0)

    tinsert(UISpecialFrames, FRAME_NAME)
    self.frame = frame
    return frame
end

function WishFrame:UpdateShareStatus()
    local frame = self.frame
    if not frame then
        return
    end

    local view = ns.addon:GetModule("ShareData"):ShareStatusView()
    frame.action:SetLabel(ns.isSource and "Share data" or "Request data")
    frame.status:SetText(view.text)
    if view.inProgress and view.total > 0 then
        frame.statusBar:SetProgress(view.sent / view.total, Theme:Color("accent"))
        frame.statusBar:Show()
    else
        frame.statusBar:Hide()
    end
end

function WishFrame:OnInitialize()
    ns.On("SHARE_STATUS_CHANGED", function()
        WishFrame:UpdateShareStatus()
    end)
    ns.On("DATA_CHANGED", function()
        if WishFrame.frame and WishFrame.frame:IsShown() then
            WishFrame:Show()
        end
    end)
    ns.On("ITEM_LOADED", function()
        if WishFrame.frame and WishFrame.frame:IsShown() and not WishFrame.refreshQueued then
            WishFrame.refreshQueued = true
            C_Timer.After(0.5, function()
                WishFrame.refreshQueued = nil
                if WishFrame.frame:IsShown() then
                    WishFrame:Show()
                end
            end)
        end
    end)
end
