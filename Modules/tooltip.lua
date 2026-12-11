local _, ns = ...

-- Who wishes for (or reserved) an item, under Gargul's own tooltip lines.
local Tooltip = ns.addon:NewModule("Tooltip")

local MAX_LINES = 8

local function addLines(tooltip, link)
    if not link or not ns.Setting("tooltips") or not ns.DataPresent() then
        return
    end
    if tooltip.gargulWowauditLink == link then
        return
    end
    tooltip.gargulWowauditLink = link

    local entries = ns.CharactersWishingFor(link)
    if #entries == 0 then
        return
    end

    tooltip:AddLine(" ")
    tooltip:AddLine(ns.logoIconSmall .. " wowaudit wishes", 0.13, 0.77, 0.37)
    for index, entry in ipairs(entries) do
        if index > MAX_LINES then
            tooltip:AddLine(("+%d more (/gwa wishes)"):format(#entries - MAX_LINES), 0.6, 0.6, 0.6)
            break
        end

        local parts = {}
        if entry.priority then
            tinsert(parts, ns.PriorityLabel(entry.priority))
        end
        for wishIndex, wish in ipairs(entry.wishes) do
            if wishIndex > 2 then
                break
            end
            tinsert(parts, ns.WishValueText(wish))
        end
        tooltip:AddDoubleLine(ns.ColoredName(nil, entry.name), table.concat(parts, " "), 1, 1, 1, 1, 1, 1)
    end
    tooltip:Show()
end

local function onTooltipItem(tooltip)
    if not tooltip or not tooltip.GetItem then
        return
    end
    local _, link = tooltip:GetItem()
    local ok, err = pcall(addLines, tooltip, link)
    if not ok then
        geterrorhandler()(err)
    end
end

local function clear(tooltip)
    tooltip.gargulWowauditLink = nil
end

function Tooltip:OnInitialize()
    local tooltips = {GameTooltip, ItemRefTooltip}

    for _, tooltip in ipairs(tooltips) do
        if tooltip then
            tooltip:HookScript("OnTooltipCleared", clear)
        end
    end

    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
            if tooltip == GameTooltip or tooltip == ItemRefTooltip then
                onTooltipItem(tooltip)
            end
        end)
    else
        for _, tooltip in ipairs(tooltips) do
            if tooltip then
                tooltip:HookScript("OnTooltipSetItem", onTooltipItem)
            end
        end
    end
end
