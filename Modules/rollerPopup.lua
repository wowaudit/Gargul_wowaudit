local _, ns = ...

local Theme = ns.Theme
local SlotWishes = ns.SlotWishes
local Gargul = ns.Gargul

-- The raider's side: a strip above Gargul's roll popup with their own wish for
-- the item, and an arrow that opens the other wishes in that slot.
local RollerPopup = ns.addon:NewModule("RollerPopup")

local STRIP_HEIGHT = 20
local ARROW_SIZE = 14

local function setArrowTexture(texture, expanded)
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("common-icon-forwardarrow") then
        texture:SetAtlas("common-icon-forwardarrow")
    else
        texture:SetTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
    end
    texture:SetTexCoord(expanded and 1 or 0, expanded and 0 or 1, 0, 1)
end

local function canExpand(info)
    return info and not info.emptySlotMessage and info.slotWishes and #info.slotWishes > 0
end

function RollerPopup:Attach(window, itemLink)
    if not window or not itemLink or not ns.Setting("rollerPopup") then
        return
    end

    local strip = CreateFrame("Frame", nil, window)
    strip:SetHeight(STRIP_HEIGHT)
    strip:SetPoint("BOTTOMLEFT", window, "TOPLEFT", 0, 1)
    strip:SetPoint("BOTTOMRIGHT", window, "TOPRIGHT", 0, 1)

    local background = strip:CreateTexture(nil, "BACKGROUND")
    background:SetColorTexture(0, 0, 0, .6)
    background:SetAllPoints()

    strip.text = strip:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    strip.text:SetPoint("LEFT", 6, 0)
    strip.text:SetJustifyH("LEFT")
    strip.text:SetTextColor(1, 1, 1)

    strip.arrow = CreateFrame("Button", nil, strip)
    strip.arrow:SetSize(ARROW_SIZE + 6, ARROW_SIZE + 2)
    strip.arrow:SetPoint("RIGHT", -4, 0)
    strip.arrow.icon = strip.arrow:CreateTexture(nil, "ARTWORK")
    strip.arrow.icon:SetSize(ARROW_SIZE, ARROW_SIZE)
    strip.arrow.icon:SetPoint("CENTER")
    strip.arrow.icon:SetVertexColor(Theme:Color("value"))
    setArrowTexture(strip.arrow.icon, false)
    strip.arrow:SetScript("OnClick", function()
        RollerPopup:TogglePopup(strip)
    end)

    strip.text:SetPoint("RIGHT", strip.arrow, "LEFT", -4, 0)
    strip.itemLink = itemLink
    strip:SetScript("OnHide", function(self)
        SlotWishes:HidePopup(self)
        setArrowTexture(self.arrow.icon, false)
    end)

    self.strip = strip
    self:Update(strip)
end

function RollerPopup:Update(strip)
    strip = strip or self.strip
    if not strip or not strip:IsShown() then
        return
    end

    local info = ns.WishDataFor(ns.PlayerKey(), strip.itemLink, ns.PlayerEquippedLinks())
    strip.info = info
    strip.text:SetText(ns.logoIconSmall .. " " .. ns.CompactSummary(info, true))

    if canExpand(info) then
        strip.arrow:Show()
    else
        strip.arrow:Hide()
        SlotWishes:HidePopup(strip)
    end

    if SlotWishes:PopupOwner() == strip then
        self:ShowPopup(strip)
    end
end

function RollerPopup:ShowPopup(strip)
    if not canExpand(strip.info) then
        return
    end
    SlotWishes:ShowPopup(strip, strip.info, "Wishes in this slot", "BOTTOMLEFT", "TOPLEFT", 0, 2, true)
    setArrowTexture(strip.arrow.icon, true)
end

function RollerPopup:TogglePopup(strip)
    if SlotWishes:PopupOwner() == strip then
        SlotWishes:HidePopup(strip)
        setArrowTexture(strip.arrow.icon, false)
        return
    end
    self:ShowPopup(strip)
end

function RollerPopup:OnInitialize()
    if not ns.GargulHas("RollerUI.draw") then
        return
    end

    hooksecurefunc(Gargul.RollerUI, "draw", function(rollerUI, _, itemLink)
        local ok, err = pcall(RollerPopup.Attach, RollerPopup, rollerUI.Window, itemLink)
        if not ok then
            geterrorhandler()(err)
        end
    end)

    local function refresh()
        RollerPopup:Update()
    end
    ns.On("DATA_CHANGED", refresh)
    ns.On("ITEM_LOADED", refresh)
    ns.On("SETTING_CHANGED", function(key)
        if key == "valueDisplay" or key == "difficultyMatch" then
            refresh()
        end
    end)
end
