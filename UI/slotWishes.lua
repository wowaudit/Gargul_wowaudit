local _, ns = ...

local Theme = ns.Theme

-- Ranked "Wishes in this slot" list, used by the roller popup and the roll window panel.
local SlotWishes = {}
ns.SlotWishes = SlotWishes

SlotWishes.MAX = 5
SlotWishes.WIDTH = 250
SlotWishes.WIDE_WIDTH = 330

local MAX_SPEC_WISHES_SHOWN = 3
local NOTE_ICON = "Interface/BUTTONS/UI-GuildButton-PublicNote-Up.png"
local NOTE_SIZE = 14

local function createNoteIcon(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(NOTE_SIZE, NOTE_SIZE)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetAllPoints()
    button.icon:SetTexture(NOTE_ICON)
    Theme:AttachTooltip(button)

    function button:SetNote(title, ...)
        if not title or select("#", ...) == 0 then
            self:SetWidth(0.01)
            self:SetTooltip()
            self:Hide()
            return
        end
        self:SetWidth(NOTE_SIZE)
        self:SetTooltip(title, ...)
        self:Show()
    end

    button:Hide()
    return button
end

local function wishCommentLines(wishes)
    local lines = {}
    for _, wish in ipairs(wishes or {}) do
        wish = ns.TransformWish(wish)
        if wish.comment and wish.comment ~= "" then
            tinsert(lines, ns.SpecIcon(wish.spec, 12) .. " " .. wish.comment)
        end
    end
    return lines
end

local function specWishesText(wishes, both)
    if not wishes or #wishes == 0 then
        return nil
    end

    local parts = {}
    for index, wish in ipairs(wishes) do
        if index > MAX_SPEC_WISHES_SHOWN then
            tinsert(parts, ns.WithColor("+" .. (#wishes - MAX_SPEC_WISHES_SHOWN), "dim"))
            break
        end
        tinsert(parts, ns.DisplayWish(wish, both))
    end
    return table.concat(parts, "  ")
end

function SlotWishes.WishValueText(wish, both)
    if not wish then
        return nil
    end

    local text = specWishesText(wish.wishes, both)
    if not text then
        text = ns.DataPresent() and "Not on wishlist" or ns.WithColor("No wowaudit data", "o")
    end
    if wish.priority then
        text = ns.PriorityLabel(wish.priority) .. " " .. text
    end
    local difficulty = wish.difficulty or (wish.wishes and wish.wishes[1] and wish.wishes[1].difficulty)
    if difficulty then
        text = text .. " " .. ns.WithColor("(" .. difficulty .. ")", "dim")
    end
    return text
end

function SlotWishes:Create(parent, width, opts)
    opts = opts or {}
    local lineHeight = opts.lineHeight or 16
    local muteAlternatives = opts.muteAlternatives
    if muteAlternatives == nil then
        muteAlternatives = true
    end

    local block = CreateFrame("Frame", nil, parent)
    block:SetSize(width, lineHeight * SlotWishes.MAX)
    block.lineHeight = lineHeight
    block.muteAlternatives = muteAlternatives

    block.empty = Theme:Value(block, 11)
    block.empty:SetTextColor(Theme:Color("dim"))
    block.empty:SetPoint("TOPLEFT")
    block.empty:SetWidth(width)
    block.empty:SetJustifyH("LEFT")
    block.empty:SetWordWrap(true)
    block.empty:Hide()

    block.lines = {}
    for index = 1, SlotWishes.MAX do
        local line = CreateFrame("Frame", nil, block)
        line:SetSize(width, lineHeight)
        line:SetPoint("TOPLEFT", 0, -(index - 1) * lineHeight)

        line.rank = Theme:Value(line, 11)
        line.rank:SetPoint("LEFT")
        line.rank:SetWidth(22)
        line.rank:SetJustifyH("LEFT")
        line.rank:SetTextColor(Theme:Color("dim"))

        line.value = Theme:Value(line, 12)
        line.value:SetPoint("RIGHT")
        line.value:SetJustifyH("RIGHT")
        line.value:SetWordWrap(false)

        line.note = createNoteIcon(line)
        line.note:SetPoint("RIGHT", line.value, "LEFT", -3, 0)

        line.chip = Theme:ItemChip(line, width, 14)
        line.chip:SetPoint("LEFT", line.rank, "RIGHT", 2, 0)
        line.chip:SetPoint("RIGHT", line.note, "LEFT", -4, 0)

        block.lines[index] = line
    end

    return block
end

function SlotWishes:Set(block, info, both)
    local message = info.emptySlotMessage
    if message then
        for _, line in ipairs(block.lines) do
            line:Hide()
        end
        block.empty:SetText(message)
        block.empty:SetTextColor(Theme:Color(ns.IsAlreadyEquippedMessage(message) and "warning" or "dim"))
        block.empty:Show()
        block:Show()
        return
    end
    block.empty:Hide()

    local entries = info.slotWishes or {}
    for index, line in ipairs(block.lines) do
        local wish = entries[index]
        if not wish then
            line:Hide()
        else
            local link = wish.link or ns.WishItemLink(wish.id, wish.bonus)
            local mute = block.muteAlternatives and not wish.isDropped
            line.chip:SetItem(link)
            line.chip:SetMuted(mute)
            if mute then
                line.rank:SetFont(Theme:Font(11))
                line.rank:SetTextColor(Theme:Color("dim"))
                line.value:SetFont(Theme:Font(11))
            else
                line.rank:SetFont(Theme:Font(12))
                line.rank:SetTextColor(Theme:Color("value"))
                line.value:SetFont(Theme:Font(12))
            end
            line.value:SetTextColor(Theme:Color("value"))
            line.value:SetAlpha(mute and 0.55 or 1)
            line.rank:SetText(wish.rank and ("#" .. wish.rank) or "")

            line.value:SetText(SlotWishes.WishValueText(wish, both))
            line.value:SetWidth(math.max(1, line.value:GetStringWidth()))

            local comments = wishCommentLines(wish.wishes)
            if #comments > 0 then
                line.note:SetNote("Wishlist comment", unpack(comments))
            else
                line.note:SetNote()
            end

            ns.RequestItem(link)
            line:Show()
        end
    end

    block:Show()
end

-- Floating "Wishes in this slot" popup, shared by the roller popup and the panel.
local POPUP_PADDING = 8
local POPUP_LINE = 16
local POPUP_HEADER = 22
local popup

local function getPopup()
    if popup then
        return popup
    end

    popup = Theme:Panel(UIParent)
    popup:SetFrameStrata("FULLSCREEN_DIALOG")
    popup:EnableMouse(true)
    popup:SetClampedToScreen(true)
    popup:Hide()

    popup.header = CreateFrame("Frame", nil, popup)
    popup.header:SetHeight(POPUP_HEADER)
    popup.header:SetPoint("TOPLEFT", POPUP_PADDING, -POPUP_PADDING)
    popup.header:SetPoint("TOPRIGHT", -POPUP_PADDING, -POPUP_PADDING)

    popup.header.label = popup.header:CreateFontString(nil, "OVERLAY")
    popup.header.label:SetFont(Theme:Font(11))
    popup.header.label:SetTextColor(Theme:Color("label"))
    popup.header.label:SetJustifyH("LEFT")
    popup.header.label:SetWordWrap(false)

    popup.header.help = Theme:WishColorHelp(popup.header, POPUP_HEADER, 11)
    popup.header.help:SetPoint("RIGHT", 0, 0)

    popup.header.label:SetPoint("LEFT", 0, 0)
    popup.header.label:SetPoint("RIGHT", popup.header.help, "LEFT", -6, 0)

    local divider = Theme:Divider(popup.header)
    divider:SetPoint("BOTTOMLEFT")
    divider:SetPoint("BOTTOMRIGHT")

    popup.list = SlotWishes:Create(popup, SlotWishes.WIDTH, {
        lineHeight = POPUP_LINE,
        muteAlternatives = false
    })
    popup.list:SetPoint("TOPLEFT", popup.header, "BOTTOMLEFT", 0, -6)

    return popup
end

-- Pass `both` where there is no value/percentage toggle, like the raider's roll popup.
function SlotWishes:ShowPopup(owner, info, title, point, relativePoint, x, y, both)
    local frame = getPopup()
    frame.owner = owner
    frame.header.label:SetText(strupper(title or "Wishes in this slot"))

    local width = both and SlotWishes.WIDE_WIDTH or SlotWishes.WIDTH
    frame.list:SetWidth(width)
    for _, line in ipairs(frame.list.lines) do
        line:SetWidth(width)
    end
    SlotWishes:Set(frame.list, info, both)

    local lines = info.emptySlotMessage and 2 or math.max(2, #(info.slotWishes or {}))
    frame:SetSize(width + POPUP_PADDING * 2, POPUP_PADDING * 2 + POPUP_HEADER + 6 + lines * POPUP_LINE)
    frame:ClearAllPoints()
    frame:SetPoint(point or "TOPLEFT", owner, relativePoint or "TOPRIGHT", x or 2, y or 0)
    frame:Show()
    frame:Raise()
end

function SlotWishes:HidePopup(owner)
    if popup and (not owner or popup.owner == owner) then
        popup:Hide()
        popup.owner = nil
    end
end

function SlotWishes:PopupOwner()
    return popup and popup:IsShown() and popup.owner or nil
end
