local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- Main Interface (BasicFrameTemplateWithInset + ZipTrix Flare)
-- ==========================================
local Interface = {
    initialized = false,
    entries = {},
    headers = {},
    visibleItemIds = {},
    searchCollapsed = {},
    collapsedFallback = {},
    widgets = {
        frames = {},
        buttons = {},
        editBoxes = {},
        checkBoxes = {},
        scrollBars = {},
        closeButtons = {},
        insets = {},
        icons = {},
        fontStrings = {},
    },
}
ZTGL.Interface = Interface

local MIN_WIDTH, MAX_WIDTH = 455, 680
local MIN_HEIGHT, MAX_HEIGHT = 420, 700

function Interface:IsInitialized()
    return self.initialized
end

local function CleanupFrame(frame)
    if frame then
        frame:Hide()
        frame:SetParent(nil)
        frame:ClearAllPoints()
        frame:UnregisterAllEvents()
    end
end

local function RegisterWidget(kind, obj)
    if not obj then return obj end
    local bucket = Interface.widgets[kind]
    if bucket then
        table.insert(bucket, obj)
    end
    if ZTGL.Skinning and ZTGL.Skinning.OnWidgetCreated then
        ZTGL.Skinning:OnWidgetCreated(kind, obj)
    end
    return obj
end
Interface.RegisterWidget = RegisterWidget

-- ==========================================
-- Boss Name Shortener & Priority Sorting
-- ==========================================
local SHORTEN_NAMES = {
    ["AQ opening"] = "AQ Opening",
    ["Ahn'Qiraj bosses"] = "AQ Bosses",
    ["Ahn'Qiraj enchants"] = "Enchants",
    ["Ahn'Qiraj scarabs"] = "Scarabs",
    ["Class books"] = "Books",
    ["General Rajaxx"] = "Rajaxx",
    ["Buru the Gorger"] = "Buru",
    ["Ayamiss the Hunter"] = "Ayamiss",
    ["Ossirian the Unscarred"] = "Ossirian",
    ["The Prophet Skeram"] = "Skeram",
    ["Battleguard Sartura"] = "Sartura",
    ["Fankriss the Unyielding"] = "Fankriss",
    ["Princess Huhuran"] = "Huhuran",
    ["Twin Emperors"] = "Emperors",
    ["Razorgore the Untamed"] = "Razorgore",
    ["Vaelastrasz the Corrupt"] = "Vaelastrasz",
    ["Broodlord Lashlayer"] = "Broodlord",
    ["High Priest Venoxis"] = "Venoxis",
    ["High Priestess Jeklik"] = "Jeklik",
    ["High Priestess Mar'li"] = "Mar'li",
    ["High Priest Thekal"] = "Thekal",
    ["High Priestess Arlokk"] = "Arlokk",
    ["Hakkar, the Soulflayer"] = "Hakkar",
    ["Bloodlord Mandokir"] = "Mandokir",
    ["Jin'do the Hexxer"] = "Jin'do",
    ["Edge of Madness"] = "Madness",
    ["Baron Geddon"] = "Baron",
    ["Golemagg the Incinerator"] = "Golemagg",
    ["Sulfuron Harbinger"] = "Sulfuron",
    ["Majordomo Executus"] = "Majordomo",
    ["Trash Drops"] = "Trash",
    -- Warcraft Forever Raids
    ["Khalith the Dreadspinner"] = "Khalith",
    ["Ravus and Darlissa"] = "Ravus & Darlissa",
    ["Elder Tangleclaw"] = "Tangleclaw",
    ["Del'lynar Songwood"] = "Del'lynar",
    ["Sonya Darkhallow"] = "Sonya",
    ["Kathris the Haunted"] = "Kathris",
    ["Sylvestris Dusksong"] = "Sylvestris",
    ["Gharalis the Abyssal"] = "Gharalis",
    ["Anara Chillwind"] = "Anara",
    ["Tracker Stillwind"] = "Stillwind",
    ["Nythus the Dreambound"] = "Nythus",
}

local function ShortenBossName(name)
    if SHORTEN_NAMES[name] then return SHORTEN_NAMES[name] end
    if #name > 22 then
        return name:sub(1, 20) .. "..."
    end
    return name
end

-- Reusable FontString for string truncation measurement (no leaked UIParent FontStrings!)
local measureFS = UIParent:CreateFontString(nil, "ARTWORK", "GameFontNormalTiny")
measureFS:Hide()

local function TruncateCommaString(str, maxWidth)
    if not str or str == "" then return "" end
    maxWidth = math.max(80, maxWidth or 160)
    measureFS:SetText(str)
    if measureFS:GetStringWidth() <= maxWidth then
        return str
    end

    local temp = str
    while true do
        measureFS:SetText(temp .. "...")
        if measureFS:GetStringWidth() <= maxWidth then
            return temp .. "..."
        end
        local lastComma = temp:match(".*(),")
        if not lastComma then
            return temp:sub(1, math.max(1, math.floor(#temp * 0.7))) .. "..."
        end
        temp = temp:sub(1, lastComma - 1):gsub(",%s*$", "")
    end
end

local function GeneratePriorityMap()
    local order = {}
    local defaultList = (ZTGL.Importers and ZTGL.Importers.DEFAULT_PRIORITY_ORDER) or {}
    for i, name in ipairs(defaultList) do
        order[i] = name
    end

    local aliases = (ZTGL.Importers and ZTGL.Importers.INSTANCE_ALIASES) or {}
    local current = ZTGL.playerInstance and (aliases[ZTGL.playerInstance] or ZTGL.playerInstance)
    if current and current ~= "" then
        for i = #order, 1, -1 do
            if order[i] == current then
                table.remove(order, i)
                break
            end
        end
        table.insert(order, 1, current)
    end

    local map = {}
    for i, name in ipairs(order) do
        map[name] = i
    end
    return map
end

local function GetHeaderPriority(headerText, priorityMap)
    local best = math.huge
    local isCombined = headerText:find(",", 1, true) ~= nil
    for part in headerText:gmatch("[^,]+") do
        local clean = Utils:Trim(part)
        local p = priorityMap[clean]
        if p and p < best then best = p end
    end
    if isCombined and best < math.huge then
        best = best + 0.1
    end
    return best
end

-- ==========================================
-- Drag & Drop Item Handler
-- ==========================================
function Interface:HandleItemDrop()
    if not GetCursorInfo then return false end
    local infoType, itemID, itemLink = GetCursorInfo()
    if infoType ~= "item" then return false end

    ClearCursor()

    local id = tonumber(itemID) or Utils:GetItemIdFromLink(itemLink)
    if not id then return false end

    local charDB = ZTGL.DB:GetCharDB()
    local usable, reason, isHard = Utils:CheckItemClassSafety(id)

    if not usable and isHard and charDB and charDB.classSafetyWarn then
        Utils:Print(string.format("|cffffaa00Class Safety:|r %s (%s). Added as |cff999999PASS|r so you won't accidentally roll Need — click the Dice icon if you want to override.",
            itemLink or ("Item #" .. id), reason or "class restricted"))
        ZTGL:SaveRuleAsync(itemLink or tostring(id), "pass")
    else
        ZTGL:SaveRuleAsync(itemLink or tostring(id), "ms")
    end
    return true
end

-- ==========================================
-- Button Highlight Helpers
-- ==========================================
function Interface:UpdateRowRuleVisuals(itemId, rule)
    local entry = self.entries[itemId]
    if not entry or not entry.itemFrame then return end
    local f = entry.itemFrame
    if f.needButton then
        f.needButton:GetNormalTexture():SetVertexColor(rule == Utils.ROLL.MS and 1 or 0.3, rule == Utils.ROLL.MS and 1 or 0.3, rule == Utils.ROLL.MS and 1 or 0.3)
    end
    if f.greedButton then
        f.greedButton:GetNormalTexture():SetVertexColor(rule == Utils.ROLL.OS and 1 or 0.3, rule == Utils.ROLL.OS and 1 or 0.3, rule == Utils.ROLL.OS and 1 or 0.3)
    end
    if f.passButton then
        f.passButton:GetNormalTexture():SetVertexColor(rule == Utils.ROLL.PASS and 1 or 0.3, rule == Utils.ROLL.PASS and 1 or 0.3, rule == Utils.ROLL.PASS and 1 or 0.3)
    end
end

-- ==========================================
-- Header & Entry Management
-- ==========================================
local SortShownResults

local function IsSearchActive()
    return Interface.inputBox and Utils:Trim(Interface.inputBox:GetText() or "") ~= ""
end

function Interface:ClearSearchCollapsed()
    wipe(self.searchCollapsed)
end

local function IsSectionCollapsed(headerName)
    if IsSearchActive() then
        return Interface.searchCollapsed[headerName] == true
    end
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if charDB and type(charDB.collapsedSections) == "table" then
        return charDB.collapsedSections[headerName] == true
    end
    return Interface.collapsedFallback[headerName] == true
end

local function SetSectionCollapsed(headerName, collapsed)
    if IsSearchActive() then
        Interface.searchCollapsed[headerName] = collapsed and true or nil
        return
    end
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if charDB then
        charDB.collapsedSections = charDB.collapsedSections or {}
        charDB.collapsedSections[headerName] = collapsed and true or nil
    else
        Interface.collapsedFallback[headerName] = collapsed and true or nil
    end
end

local function ClearAllHeaders()
    if #Interface.headers > 0 then
        local deadFS = {}
        for _, h in ipairs(Interface.headers) do
            if h.text then deadFS[h.text] = true end
            CleanupFrame(h)
        end
        local fontStrings = Interface.widgets.fontStrings
        if fontStrings then
            for i = #fontStrings, 1, -1 do
                if deadFS[fontStrings[i]] then
                    table.remove(fontStrings, i)
                end
            end
        end
        wipe(Interface.headers)
    end
end

local function CreateHeader(raidHeader, lastWidget, itemCount, isCollapsed, topGap)
    local headerFrame = CreateFrame("Button", nil, Interface.list)
    headerFrame:SetHeight(22)
    headerFrame:EnableMouse(true)
    headerFrame:RegisterForClicks("LeftButtonUp")

    -- Subtle hover highlight across the header bar
    local hl = headerFrame:CreateTexture(nil, "HIGHLIGHT")
    hl:SetPoint("TOPLEFT", headerFrame, "TOPLEFT", 4, 0)
    hl:SetPoint("BOTTOMRIGHT", headerFrame, "BOTTOMRIGHT", -4, 2)
    hl:SetColorTexture(0.64, 0.19, 0.79, 0.16)

    -- Expand (+) / Collapse (-) icon aligned to the right of the title row
    local toggleIcon = headerFrame:CreateTexture(nil, "OVERLAY")
    toggleIcon:SetSize(16, 16)
    toggleIcon:SetPoint("RIGHT", headerFrame, "RIGHT", -8, 1)
    toggleIcon:SetTexture(isCollapsed and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
    toggleIcon:SetVertexColor(0.9, 0.9, 0.9, 0.95)
    headerFrame.toggleIcon = toggleIcon

    headerFrame.text = headerFrame:CreateFontString(nil, "OVERLAY", "GameTooltipHeaderText")
    headerFrame.text:SetPoint("LEFT", headerFrame, "LEFT", 8, 1)
    headerFrame.text:SetPoint("RIGHT", toggleIcon, "LEFT", -6, 0)
    headerFrame.text:SetJustifyH("LEFT")
    headerFrame.text:SetWordWrap(false)
    headerFrame.text:SetText(string.format("%s |cff999999(%d)|r", raidHeader, itemCount or 0))
    headerFrame.text:SetTextColor(1.0, 0.82, 0.0, 1)
    RegisterWidget("fontStrings", headerFrame.text)

    -- Subtle ZipTrix purple underline
    headerFrame.line = headerFrame:CreateTexture(nil, "ARTWORK")
    headerFrame.line:SetPoint("BOTTOMLEFT", headerFrame, "BOTTOMLEFT", 6, 1)
    headerFrame.line:SetPoint("BOTTOMRIGHT", headerFrame, "BOTTOMRIGHT", -6, 1)
    headerFrame.line:SetHeight(1)
    headerFrame.line:SetColorTexture(0.64, 0.19, 0.79, isCollapsed and 0.30 or 0.45)

    headerFrame:SetScript("OnClick", function()
        if GetCursorInfo and GetCursorInfo() == "item" then
            Interface:HandleItemDrop()
            return
        end
        SetSectionCollapsed(raidHeader, not IsSectionCollapsed(raidHeader))
        if PlaySound then PlaySound(856) end
        SortShownResults(true)
    end)

    headerFrame:SetScript("OnReceiveDrag", function()
        Interface:HandleItemDrop()
    end)

    headerFrame:SetScript("OnEnter", function(self)
        toggleIcon:SetVertexColor(1, 1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(raidHeader, 1, 0.82, 0)
        GameTooltip:AddLine(string.format("%d item%s — Click to %s", itemCount or 0, (itemCount == 1) and "" or "s", isCollapsed and "expand" or "collapse"), 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    headerFrame:SetScript("OnLeave", function()
        toggleIcon:SetVertexColor(0.9, 0.9, 0.9, 0.95)
        GameTooltip:Hide()
    end)

    headerFrame:ClearAllPoints()
    if lastWidget == Interface.list then
        headerFrame:SetPoint("TOPLEFT", Interface.list, "TOPLEFT", 0, -(topGap or 4))
    else
        headerFrame:SetPoint("TOPLEFT", lastWidget, "BOTTOMLEFT", 0, -(topGap or 8))
    end
    headerFrame:SetPoint("RIGHT", Interface.list, "RIGHT", -4, 0)

    table.insert(Interface.headers, headerFrame)
    return headerFrame
end

SortShownResults = function(preserveScroll)
    local prevScroll = (preserveScroll and Interface.scrollFrame and Interface.scrollFrame:GetVerticalScroll()) or 0
    ClearAllHeaders()

    local priorityMap = GeneratePriorityMap()
    local grouped = {}
    local shownCount = 0

    for itemId in pairs(Interface.visibleItemIds) do
        local entry = Interface.entries[itemId]
        if entry and entry.itemFrame then
            shownCount = shownCount + 1
            local h = (entry.raidHeader and entry.raidHeader ~= "") and entry.raidHeader or "Custom / Other"
            grouped[h] = grouped[h] or {}
            table.insert(grouped[h], entry)
        end
    end

    if Interface.emptyText then
        local isSearching = IsSearchActive()
        if shownCount == 0 then
            if isSearching then
                Interface.emptyText:SetText("No matching items or dungeons found.\nType an exact Item ID, shift-click an item link,\nor drag & drop an item icon into this window.")
            else
                Interface.emptyText:SetText("No loot rules in this profile yet.\n\nSearch above, type an Item ID, shift-click a link,\ndrag & drop an item here, or click |cffffd100Presets|r!")
            end
            Interface.emptyText:Show()
        else
            Interface.emptyText:Hide()
        end
    end

    local sortedHeaders = {}
    for h, items in pairs(grouped) do
        table.sort(items, function(a, b)
            if (a.itemRarity or 0) ~= (b.itemRarity or 0) then
                return (a.itemRarity or 0) > (b.itemRarity or 0)
            end
            return (a.itemName or "") < (b.itemName or "")
        end)
        table.insert(sortedHeaders, h)
    end

    table.sort(sortedHeaders, function(a, b)
        local pa, pb = GetHeaderPriority(a, priorityMap), GetHeaderPriority(b, priorityMap)
        if pa ~= pb then return pa < pb end
        return a < b
    end)

    local lastWidget = Interface.list
    local totalHeight = 4
    local prevWasCollapsed = false
    for idx, h in ipairs(sortedHeaders) do
        local items = grouped[h]
        local collapsed = IsSectionCollapsed(h)
        local topGap = (idx == 1) and 4 or (prevWasCollapsed and 4 or 8)
        lastWidget = CreateHeader(h, lastWidget, #items, collapsed, topGap)
        totalHeight = totalHeight + topGap + 22
        if collapsed then
            for _, entry in ipairs(items) do
                entry.itemFrame:Hide()
            end
            prevWasCollapsed = true
        else
            for _, entry in ipairs(items) do
                local frame = entry.itemFrame
                frame:ClearAllPoints()
                frame:SetPoint("TOPLEFT", lastWidget, "BOTTOMLEFT", 0, -4)
                frame:SetPoint("RIGHT", Interface.list, "RIGHT", -4, 0)
                frame:Show()
                lastWidget = frame
                totalHeight = totalHeight + 30
            end
            prevWasCollapsed = false
        end
    end

    Interface.list:SetHeight(math.max(100, totalHeight + 10))
    if Interface.scrollFrame then
        Interface.scrollFrame:UpdateScrollChildRect()
        if preserveScroll then
            local maxScroll = math.max(0, Interface.scrollFrame:GetVerticalScrollRange() or 0)
            Interface.scrollFrame:SetVerticalScroll(math.min(prevScroll, maxScroll))
        else
            Interface.scrollFrame:SetVerticalScroll(0)
        end
    end
end

local function HideAllEntries()
    wipe(Interface.visibleItemIds)
    for _, entry in pairs(Interface.entries) do
        if entry.itemFrame then
            entry.itemFrame:Hide()
        end
    end
end

local function RemoveEntry(itemId)
    local entry = Interface.entries[itemId]
    if entry and entry.itemFrame then
        CleanupFrame(entry.itemFrame)
    end
    Interface.entries[itemId] = nil
    Interface.visibleItemIds[itemId] = nil
    SortShownResults(true)
end

-- ==========================================
-- Item Row Widgets (Dice / Coin / Pass / Icon+Link / Owned Badges)
-- ==========================================
local function CreateNeedButton(itemFrame, itemId, itemLink, rule)
    local btn = CreateFrame("Button", nil, itemFrame)
    btn:SetSize(20, 20)
    btn:SetPoint("LEFT", itemFrame, "LEFT", 4, 0)
    btn:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Dice-Up")
    btn:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-Dice-Down")
    btn:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Dice-Highlight")

    if rule ~= Utils.ROLL.MS then
        btn:GetNormalTexture():SetVertexColor(0.3, 0.3, 0.3)
    end

    btn:SetScript("OnClick", function()
        ZTGL:SaveRule(itemLink, "ms")
    end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Roll |cff00ff00MS / Need|r for " .. itemLink)
        GameTooltip:AddLine("Group Loot: Need  |  Gargul: /roll 1-100", 0.75, 0.75, 0.75)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return btn
end

local function CreateGreedButton(itemFrame, itemId, itemLink, rule)
    local btn = CreateFrame("Button", nil, itemFrame)
    btn:SetSize(20, 20)
    btn:SetPoint("LEFT", itemFrame, "LEFT", 25, 0)
    btn:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Coin-Up")
    btn:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-Coin-Down")
    btn:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Coin-Highlight")

    if rule ~= Utils.ROLL.OS then
        btn:GetNormalTexture():SetVertexColor(0.3, 0.3, 0.3)
    end

    btn:SetScript("OnClick", function()
        ZTGL:SaveRule(itemLink, "os")
    end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Roll |cffffd100OS / Greed|r for " .. itemLink)
        GameTooltip:AddLine("Group Loot: Greed  |  Gargul: /roll 1-99", 0.75, 0.75, 0.75)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return btn
end

local function CreatePassButton(itemFrame, itemId, itemLink, rule)
    local btn = CreateFrame("Button", nil, itemFrame)
    btn:SetSize(16, 16)
    btn:SetPoint("LEFT", itemFrame, "LEFT", 46, 1)
    btn:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
    btn:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Down")
    btn:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Highlight")

    if rule ~= Utils.ROLL.PASS then
        btn:GetNormalTexture():SetVertexColor(0.3, 0.3, 0.3)
    end

    btn:SetScript("OnClick", function()
        if ZTGL.DB:GetRule(itemId) == Utils.ROLL.PASS then
            local wasSearching = IsSearchActive()
            ZTGL:SaveRule(itemLink, nil)
            if Interface.inputBox then Interface.inputBox:Clear() end
            RemoveEntry(itemId)
            if wasSearching then
                Interface:RefreshEntries()
            end
        else
            ZTGL:SaveRule(itemLink, "pass")
        end
    end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if ZTGL.DB:GetRule(itemId) == Utils.ROLL.PASS then
            GameTooltip:SetText("|cffff4040Click again to remove|r " .. itemLink)
        else
            GameTooltip:SetText("Set |cff999999PASS|r for " .. itemLink)
            GameTooltip:AddLine("Click twice on Pass to remove from list", 0.7, 0.7, 0.7)
        end
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return btn
end

local function CreateLootBadge(parent, anchorTo, itemLink, itemIcon, itemCount, itemLocation)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(16, 16)

    btn.text = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.text:SetPoint("BOTTOMRIGHT", btn, "BOTTOMLEFT", -1, -1)
    btn.text:SetText(tostring(itemCount))
    btn.text:SetTextColor(1, 1, 1)

    local txtW = btn.text:GetStringWidth() or 8
    btn:SetPoint("LEFT", anchorTo, "RIGHT", 4 + txtW, 0)
    btn:SetNormalTexture(itemIcon)
    local norm = btn:GetNormalTexture()
    if norm then norm:SetTexCoord(0.08, 0.92, 0.08, 0.92) end

    local savedFonts
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local id = Utils:GetItemIdFromLink(itemLink)
        if itemLocation == "equipped" then
            local shown = false
            for slot = (INVSLOT_FIRST_EQUIPPED or 1), (INVSLOT_LAST_EQUIPPED or 19) do
                if GetInventoryItemID("player", slot) == id then
                    GameTooltip:SetInventoryItem("player", slot)
                    shown = true
                    break
                end
            end
            if not shown then GameTooltip:SetHyperlink(itemLink) end
            GameTooltip:AddLine("\n" .. ZTGL.COLOR .. "Currently Equipped|r", 1, 1, 1, true)
        elseif itemLocation == "bag" then
            local shown = false
            for bag = 0, Utils.GetNumBagSlots do
                local slots = Utils.GetContainerNumSlots and Utils.GetContainerNumSlots(bag) or 0
                for slot = 1, slots do
                    if Utils.GetContainerItemID and Utils.GetContainerItemID(bag, slot) == id then
                        GameTooltip:SetBagItem(bag, slot)
                        shown = true
                        break
                    end
                end
                if shown then break end
            end
            if not shown then GameTooltip:SetHyperlink(itemLink) end
            GameTooltip:AddLine("\n" .. ZTGL.COLOR .. "Currently in your Bags|r", 1, 1, 1, true)
        elseif itemLocation == "bank" then
            GameTooltip:SetHyperlink(itemLink)
            GameTooltip:AddLine("\n" .. ZTGL.COLOR .. "Currently in your Bank|r", 1, 1, 1, true)
        else
            GameTooltip:SetHyperlink(itemLink)
            GameTooltip:AddLine("\n" .. ZTGL.COLOR .. "Owned Item|r", 1, 1, 1, true)
        end
        savedFonts = Utils:SetTooltipContentFontSize(GameTooltip, 10)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function()
        if savedFonts then Utils:RestoreTooltipFontSize(GameTooltip, savedFonts) end
        GameTooltip:Hide()
    end)
    return btn
end

local function CreateItemRowButton(entry, itemId, itemLink, itemIcon)
    local rowItem = CreateFrame("Button", nil, entry.itemFrame)
    rowItem:SetHeight(24)
    rowItem:SetPoint("LEFT", entry.itemFrame, "LEFT", 66, 0)
    rowItem:RegisterForDrag("LeftButton")

    local iconHolder = CreateFrame("Frame", nil, rowItem)
    iconHolder:SetSize(22, 22)
    iconHolder:SetPoint("LEFT", rowItem, "LEFT", 2, 0)

    local rowIcon = iconHolder:CreateTexture(nil, "ARTWORK")
    rowIcon:SetAllPoints()
    rowIcon:SetTexture(itemIcon)
    rowIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    RegisterWidget("icons", { texture = rowIcon, parent = iconHolder })

    local rowLink = rowItem:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    rowLink:SetJustifyH("LEFT")
    rowLink:SetText(itemLink)
    RegisterWidget("fontStrings", rowLink)

    local linkWidth = math.min(230, rowLink:GetStringWidth() or 120)
    rowLink:SetWidth(linkWidth + 4)
    rowLink:SetWordWrap(false)

    if entry.bossHeader and entry.bossHeader ~= "" then
        rowLink:SetPoint("TOPLEFT", iconHolder, "TOPRIGHT", 6, 1)
        local rowBoss = rowItem:CreateFontString(nil, "OVERLAY", "GameFontNormalTiny")
        rowBoss:SetJustifyH("LEFT")
        rowBoss:SetPoint("TOPLEFT", rowLink, "BOTTOMLEFT", 0, -1)
        rowBoss:SetText("|cff888888" .. TruncateCommaString(entry.bossHeader, linkWidth) .. "|r")
        entry.bossText = rowBoss
    else
        rowLink:SetPoint("LEFT", iconHolder, "RIGHT", 6, 0)
    end

    rowItem:SetWidth(linkWidth + 32)

    -- Class mismatch warning badge (e.g. Warrior inspecting a Mage-only item)
    local usable, reason, isHard = Utils:CheckItemClassSafety(itemId)
    if not usable and isHard then
        local warn = CreateFrame("Frame", nil, entry.itemFrame)
        warn:SetSize(14, 14)
        warn:SetPoint("LEFT", rowItem, "RIGHT", 2, 0)
        warn:EnableMouse(true)
        local tex = warn:CreateTexture(nil, "OVERLAY")
        tex:SetAllPoints()
        tex:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
        warn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("|cffffaa00Class Safety Notice|r")
            GameTooltip:AddLine(reason or "Restricted to another class.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        warn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        entry.classWarnFrame = warn
    end

    rowItem:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(itemLink)
        if entry.bossHeader and entry.bossHeader ~= "" then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(ZTGL.COLOR .. "Source:|r " .. entry.bossHeader, 0.9, 0.9, 0.9, true)
        end
        GameTooltip:Show()
    end)
    rowItem:SetScript("OnLeave", function() GameTooltip:Hide() end)

    rowItem:SetScript("OnMouseUp", function(_, button)
        if GetCursorInfo and GetCursorInfo() == "item" then
            Interface:HandleItemDrop()
            return
        end
        if IsShiftKeyDown() and button == "LeftButton" then
            if ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() then
                ChatEdit_InsertLink(itemLink)
            else
                if Interface.inputBox then
                    Interface.inputBox:SetText(itemLink)
                    Interface.inputBox:Focus()
                end
            end
        elseif IsControlKeyDown() and button == "LeftButton" then
            if DressUpItemLink then DressUpItemLink(itemLink) end
        end
    end)

    rowItem:SetScript("OnReceiveDrag", function()
        Interface:HandleItemDrop()
    end)

    return rowItem
end

local function RenderOwnedBadges(entry, itemId, itemLink, itemIcon)
    if entry.lootBadges then
        for _, b in ipairs(entry.lootBadges) do
            CleanupFrame(b)
        end
    end
    entry.lootBadges = {}

    local anchor = entry.classWarnFrame or entry.itemFrame.itemButton
    local eqCount, bagCount, bankCount = Utils:GetItemCounts(itemId)

    if eqCount > 0 then
        local b = CreateLootBadge(entry.itemFrame, anchor, itemLink, itemIcon, eqCount, "equipped")
        table.insert(entry.lootBadges, b)
        anchor = b
    end
    if bagCount > 0 then
        local b = CreateLootBadge(entry.itemFrame, anchor, itemLink, itemIcon, bagCount, "bag")
        table.insert(entry.lootBadges, b)
        anchor = b
    end
    if bankCount > 0 then
        local b = CreateLootBadge(entry.itemFrame, anchor, itemLink, itemIcon, bankCount, "bank")
        table.insert(entry.lootBadges, b)
        anchor = b
    end

    -- Check token reward items if this item is a known raid token
    if ZTGL.GetTokenRewards then
        local rewards = ZTGL.GetTokenRewards(itemId)
        for _, rewardId in ipairs(rewards) do
            local rCount = Utils.GetItemCount and Utils.GetItemCount(rewardId, true, false) or 0
            if rCount > 0 then
                Utils:GetItemInfoAsync(rewardId, function(_, rLink, _, rIcon)
                    if rLink and rIcon and Utils:IsItemUsableByClass(rewardId) and entry.itemFrame and entry.itemFrame:GetParent() then
                        local loc = select(1, Utils:GetItemLocation(rewardId))
                        local prev = entry.lootBadges[#entry.lootBadges] or anchor
                        local b = CreateLootBadge(entry.itemFrame, prev, rLink, rIcon, rCount, loc)
                        table.insert(entry.lootBadges, b)
                    end
                end)
            end
        end
    end
end

function Interface:RenderItem(item)
    if not item or not item.id or not item.link or not item.icon then return nil end

    local entry = self.entries[item.id]
    if not entry then
        local itemFrame = CreateFrame("Frame", nil, self.list)
        itemFrame:SetSize((self.list and self.list:GetWidth()) or 380, 26)
        itemFrame:Hide()
        itemFrame:EnableMouse(true)
        itemFrame:SetScript("OnReceiveDrag", function() Interface:HandleItemDrop() end)
        itemFrame:SetScript("OnMouseUp", function()
            if GetCursorInfo and GetCursorInfo() == "item" then
                Interface:HandleItemDrop()
            end
        end)

        -- Subtle hover highlight
        local hl = itemFrame:CreateTexture(nil, "BACKGROUND")
        hl:SetAllPoints()
        hl:SetColorTexture(0.64, 0.19, 0.79, 0.12)
        hl:Hide()
        itemFrame:SetScript("OnEnter", function() hl:Show() end)
        itemFrame:SetScript("OnLeave", function() hl:Hide() end)

        entry = {
            itemId = item.id,
            itemFrame = itemFrame,
            itemName = item.name,
            itemRarity = item.rarity or 1,
            raids = {},
            bosses = {},
        }
        self.entries[item.id] = entry

        -- Fast O(1) source lookup from Importers
        local src = ZTGL.Importers and ZTGL.Importers:GetItemSources(item.id)
        if src then
            local priorityMap = GeneratePriorityMap()
            for _, r in ipairs(src.raids) do table.insert(entry.raids, r) end
            table.sort(entry.raids, function(a, b)
                return (priorityMap[a] or math.huge) < (priorityMap[b] or math.huge)
            end)
            for _, b in ipairs(src.bosses) do table.insert(entry.bosses, ShortenBossName(b)) end
            entry.raidHeader = table.concat(entry.raids, ", ")
            entry.bossHeader = table.concat(entry.bosses, ", ")
        else
            entry.raidHeader = "Custom / Other"
            entry.bossHeader = ""
        end

        itemFrame.needButton = CreateNeedButton(itemFrame, item.id, item.link, item.rule)
        itemFrame.greedButton = CreateGreedButton(itemFrame, item.id, item.link, item.rule)
        itemFrame.passButton = CreatePassButton(itemFrame, item.id, item.link, item.rule)
        itemFrame.itemButton = CreateItemRowButton(entry, item.id, item.link, item.icon)
    else
        self:UpdateRowRuleVisuals(item.id, item.rule)
    end

    RenderOwnedBadges(entry, item.id, item.link, item.icon)
    return entry.itemFrame
end

-- ==========================================
-- Refresh & Show Methods
-- ==========================================
function Interface:RefreshEntries()
    if not self.initialized then return end
    HideAllEntries()
    local rules = ZTGL.DB:GetActiveRules()
    for itemId, ruleVal in pairs(rules) do
        local entry = self.entries[itemId]
        if entry and entry.itemFrame then
            self:UpdateRowRuleVisuals(itemId, ruleVal)
            self.visibleItemIds[itemId] = true
        end
    end
    SortShownResults(false)
end

function Interface:ShowResults(searchResults)
    HideAllEntries()
    for itemId in pairs(searchResults) do
        if self.entries[itemId] and self.entries[itemId].itemFrame then
            self.visibleItemIds[itemId] = true
        end
    end
    SortShownResults(false)
end

function Interface:RefreshWithItems(searchResults)
    if not self.initialized or not (ZTGL.MainFrame and ZTGL.MainFrame:IsShown()) then return end

    if searchResults == nil then
        local rules = ZTGL.DB:GetActiveRules()
        local total = Utils:CountTable(rules)
        if total == 0 then
            HideAllEntries()
            SortShownResults()
            return
        end

        local collected = {}
        local pending = total
        for itemId, ruleVal in pairs(rules) do
            Utils:GetItemInfoAsync(itemId, function(itemName, itemLink, itemRarity, itemIcon)
                if itemLink then
                    collected[itemId] = {
                        id = itemId,
                        name = itemName,
                        link = itemLink,
                        rarity = itemRarity or 1,
                        icon = itemIcon,
                        rule = ZTGL.DB:GetRule(itemId) or ruleVal,
                    }
                end
                pending = pending - 1
                if pending <= 0 then
                    for _, item in pairs(collected) do
                        Interface:RenderItem(item)
                    end
                    Interface:ShowResults(collected)
                end
            end)
        end
    else
        for _, item in pairs(searchResults) do
            self:RenderItem(item)
        end
        self:ShowResults(searchResults)
    end
end

function Interface:RebuildAllEntries()
    if not self.initialized then return end
    for _, entry in pairs(self.entries) do
        if entry.itemFrame then CleanupFrame(entry.itemFrame) end
    end
    wipe(self.entries)
    wipe(self.visibleItemIds)
    ClearAllHeaders()
    self:RefreshHeaderControls()
    if ZTGL.MainFrame and ZTGL.MainFrame:IsShown() then
        self:RefreshWithItems()
    end
end

function Interface:RefreshLootedItems(delay, itemId)
    C_Timer.After(delay or 0, function()
        if not Interface.initialized then return end
        if Interface.inputBox and not Interface.inputBox:HasFocus() then
            Interface.inputBox:Clear()
        end
        if itemId then
            local entry = Interface.entries[itemId]
            if entry and entry.itemFrame then
                CleanupFrame(entry.itemFrame)
                Interface.entries[itemId] = nil
            end
        else
            for _, entry in pairs(Interface.entries) do
                if entry.itemFrame then CleanupFrame(entry.itemFrame) end
            end
            wipe(Interface.entries)
        end
        if ZTGL.MainFrame and ZTGL.MainFrame:IsShown() then
            Interface:RefreshWithItems()
        end
    end)
end

-- ==========================================
-- Header / Profile / Toggle Sync
-- ==========================================
function Interface:RefreshHeaderControls()
    if not self.initialized then return end
    local charDB = ZTGL.DB:GetCharDB()
    local prof = ZTGL.DB:GetActiveProfile()

    if self.statusButton then
        if charDB.enabled then
            self.statusButton:SetText("|cff00ff00Enabled|r")
        else
            self.statusButton:SetText("|cffA9A9A9Disabled|r")
        end
    end

    if self.profileButton and prof then
        local hex = Utils:GetClassColorHex(prof.classTag)
        local mismatch = ZTGL.DB:IsProfileClassMismatch(prof)
        local prefix = mismatch and "|cffffaa00! |r" or ""
        local count = Utils:CountTable(prof.rules)
        local displayName = prof.name
        if #displayName > 18 then displayName = displayName:sub(1, 16) .. ".." end
        self.profileButton:SetText(string.format("%s|cff%s%s|r |cffaaaaaa(%d)|r", prefix, hex, displayName, count))
    end

    if self.updateButton then
        local meta = prof and prof.sourceMeta
        local gq = ZTGL.GearQuestSync
        if meta and meta.provider == "GearQuestForever" and gq and gq:IsAvailable() then
            local liveRev = gq:GetLiveVersion()
            if liveRev and meta.revision ~= liveRev then
                self.updateButton:SetText("|cffffd100Update!|r")
            else
                self.updateButton:SetText("|cff00ff88Update|r")
            end
        else
            self.updateButton:SetText("Update")
        end
    end

    if self.groupLootCheck then
        self.groupLootCheck:SetChecked(charDB.groupLootEnabled == true)
    end
    if self.gargulChatCheck then
        self.gargulChatCheck:SetChecked(charDB.gargulChatEnabled == true)
    end
    if self.autoImportCheck then
        self.autoImportCheck:SetChecked(charDB.autoImportEnabled ~= false)
    end
    if self.autoGreedCheck then
        self.autoGreedCheck:SetChecked(charDB.autoGreedUnlisted == true)
    end
    if self.autoConfirmBoPCheck then
        self.autoConfirmBoPCheck:SetChecked(charDB.autoConfirmBoP == true)
    end
    if self.ledgerButton and ZTGL.LootLedger then
        local shown = ZTGL.LootLedger.frame and ZTGL.LootLedger.frame:IsShown()
        self.ledgerButton:SetText(shown and "|cff00ff88Ledger|r" or "Ledger")
    end
end

-- ==========================================
-- Layout Updater (Resize-Safe!)
-- ==========================================
function Interface:UpdateLayout()
    if not self.initialized or not ZTGL.MainFrame then return end
    local w = ZTGL.MainFrame:GetWidth()
    if self.inputBox then
        self.inputBox:SetWidth(math.max(180, w - 82))
    end
    if self.profileButton then
        self.profileButton:SetWidth(math.max(135, w - 266))
    end
    if self.list then
        self.list:SetWidth(math.max(200, w - 46))
    end
end

-- ==========================================
-- Quick Profile Switcher Context Menu
-- ==========================================
local function OpenProfileQuickMenu(anchorBtn)
    local names = ZTGL.DB:GetProfileNames(true)
    local activeName = ZTGL.DB:GetActiveProfileName()

    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(anchorBtn, function(_, rootDescription)
            rootDescription:CreateTitle("|cffA330C9Switch Loot Profile|r")
            for _, name in ipairs(names) do
                local prof = ZTGL.DB:GetProfile(name)
                local hex = Utils:GetClassColorHex(prof and prof.classTag)
                local count = prof and Utils:CountTable(prof.rules) or 0
                local label = string.format("|cff%s%s|r |cff888888(%d)|r", hex, name, count)
                rootDescription:CreateRadio(label, function() return name == activeName end, function()
                    ZTGL.DB:SetActiveProfile(name)
                    Interface:RebuildAllEntries()
                end)
            end
            rootDescription:CreateDivider()
            rootDescription:CreateButton("|cff00ff88+ Manage / Create Profiles...|r", function()
                if ZTGL.Dialogs then ZTGL.Dialogs:ShowProfileManager() end
            end)
        end)
        return
    end

    -- Fallback: open full Profile Manager dialog directly
    if ZTGL.Dialogs then
        ZTGL.Dialogs:ShowProfileManager()
    end
end

-- ==========================================
-- Initialize Main Frame
-- ==========================================
function Interface:Initialize()
    if self.initialized then return end
    local charDB = ZTGL.DB:GetCharDB()

    -- Standard Blizzard BasicFrameTemplateWithInset for universal skinnability
    local frame = CreateFrame("Frame", "ZipTrixGroupLootFrame", UIParent, "BasicFrameTemplateWithInset")
    ZTGL.MainFrame = frame
    frame:Hide()
    frame:SetFrameStrata("HIGH")
    frame:SetSize(math.max(MIN_WIDTH, math.min(MAX_WIDTH, charDB.width or 450)),
                  math.max(MIN_HEIGHT, math.min(MAX_HEIGHT, charDB.height or 450)))
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:SetResizable(true)
    if frame.SetResizeBounds then
        frame:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT)
    elseif frame.SetMinResize then
        frame:SetMinResize(MIN_WIDTH, MIN_HEIGHT)
        frame:SetMaxResize(MAX_WIDTH, MAX_HEIGHT)
    end
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetScript("OnShow", function()
        if PlaySound then PlaySound(808) end
        Interface:RefreshHeaderControls()
        Interface:UpdateLayout()
    end)
    frame:SetScript("OnHide", function()
        if PlaySound then PlaySound(808) end
    end)

    -- Drag-and-drop item icon anywhere onto the window
    frame:SetScript("OnReceiveDrag", function() Interface:HandleItemDrop() end)
    frame:SetScript("OnMouseUp", function()
        if GetCursorInfo and GetCursorInfo() == "item" then
            Interface:HandleItemDrop()
        end
    end)

    table.insert(UISpecialFrames, "ZipTrixGroupLootFrame")

    RegisterWidget("frames", frame)
    if frame.Inset then RegisterWidget("insets", frame.Inset) end
    if frame.CloseButton then RegisterWidget("closeButtons", frame.CloseButton) end

    -- Subtle ZipTrix crest icon in Title bar
    local titleAnchor = frame.TitleBg or frame
    local logo = frame:CreateTexture(nil, "OVERLAY")
    logo:SetSize(16, 16)
    logo:SetPoint("TOPLEFT", titleAnchor, "TOPLEFT", 6, -3)
    logo:SetTexture("Interface\\AddOns\\ZipTrix_GroupLoot\\Assets\\logo-round")
    self.logo = logo

    local titleText = frame.TitleText or frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    titleText:ClearAllPoints()
    titleText:SetPoint("LEFT", logo, "RIGHT", 5, 0)
    titleText:SetJustifyH("LEFT")
    titleText:SetText(ZTGL.COLOR .. "ZipTrix|r GroupLoot |cff967FD2v" .. ZTGL.VERSION .. "|r")
    self.titleText = RegisterWidget("fontStrings", titleText)

    -- Help Button (top right next to Close)
    local helpBtn = CreateFrame("Button", "ZipTrixGroupLootHelpButton", frame, "UIPanelButtonTemplate")
    helpBtn:SetPoint("RIGHT", frame.CloseButton or titleAnchor, frame.CloseButton and "LEFT" or "RIGHT", frame.CloseButton and -2 or -26, 0)
    helpBtn:SetSize(46, 18)
    helpBtn:SetText("Help")
    helpBtn:SetScript("OnClick", function() ZTGL:PrintHelp() end)
    helpBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:ClearLines()
        GameTooltip:AddLine(ZTGL.COLOR .. "ZipTrix GroupLoot Help|r")
        GameTooltip:AddLine("Click to print slash commands in chat.", 0.65, 0.65, 0.65)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Add items:", 1, 0.82, 0)
        GameTooltip:AddLine("• Search by name or type an Item ID", 1, 1, 1)
        GameTooltip:AddLine("• Shift-click any item link", 1, 1, 1)
        GameTooltip:AddLine("• Drag & drop an item icon onto this window", 1, 1, 1)
        GameTooltip:AddLine("• Pick a Class/Spec Preset or Import a list", 1, 1, 1)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Remove an item:", 1, 0.82, 0)
        GameTooltip:AddLine("• Click twice on PASS, or /auto remove [item]", 1, 1, 1)
        GameTooltip:Show()
    end)
    helpBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.helpButton = RegisterWidget("buttons", helpBtn)

    -- Master Enable/Disable Button
    local statusBtn = CreateFrame("Button", "ZipTrixGroupLootStatusButton", frame, "UIPanelButtonTemplate")
    statusBtn:SetPoint("RIGHT", helpBtn, "LEFT", -2, 0)
    statusBtn:SetSize(72, 18)
    statusBtn:SetScript("OnClick", function()
        if ZTGL.DB:GetCharDB().enabled then
            ZTGL:DisableRollListener()
        else
            ZTGL:EnableRollListener()
        end
    end)
    statusBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Master Auto-Roll Toggle")
        GameTooltip:AddLine("Click to Enable or Disable all automatic rolling.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    statusBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.statusButton = RegisterWidget("buttons", statusBtn)

    -- ==========================================
    -- Row 1: Profile Selector + Presets + Import/Export
    -- ==========================================
    local profileBtn = CreateFrame("Button", "ZipTrixGroupLootProfileButton", frame, "UIPanelButtonTemplate")
    profileBtn:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -29)
    profileBtn:SetSize(210, 22)
    profileBtn:SetScript("OnClick", function(self)
        OpenProfileQuickMenu(self)
    end)
    profileBtn:SetScript("OnEnter", function(self)
        local prof = ZTGL.DB:GetActiveProfile()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Active Loot Profile", 1, 0.82, 0)
        if prof then
            GameTooltip:AddDoubleLine("Profile:", prof.name, 0.7, 0.7, 0.7, 1, 1, 1)
            GameTooltip:AddDoubleLine("Class Tag:", Utils:GetClassLabel(prof.classTag), 0.7, 0.7, 0.7, 1, 1, 1)
            GameTooltip:AddDoubleLine("Rules:", tostring(Utils:CountTable(prof.rules)), 0.7, 0.7, 0.7, 1, 1, 1)
            if ZTGL.DB:IsProfileClassMismatch(prof) then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("|cffffaa00Warning: Profile class tag does not match your current class!|r", 1, 0.7, 0, true)
            end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click to switch or manage custom profiles.", 0, 1, 0)
        GameTooltip:Show()
    end)
    profileBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.profileButton = RegisterWidget("buttons", profileBtn)

    local manageBtn = CreateFrame("Button", "ZipTrixGroupLootManageBtn", frame, "UIPanelButtonTemplate")
    manageBtn:SetPoint("LEFT", profileBtn, "RIGHT", 3, 0)
    manageBtn:SetSize(56, 22)
    manageBtn:SetText("Profiles")
    manageBtn:SetScript("OnClick", function()
        if ZTGL.Dialogs then ZTGL.Dialogs:ShowProfileManager() end
    end)
    self.manageButton = RegisterWidget("buttons", manageBtn)

    local presetsBtn = CreateFrame("Button", "ZipTrixGroupLootPresetsBtn", frame, "UIPanelButtonTemplate")
    presetsBtn:SetPoint("LEFT", manageBtn, "RIGHT", 3, 0)
    presetsBtn:SetSize(60, 22)
    presetsBtn:SetText("GQ Lists")
    presetsBtn:SetScript("OnClick", function()
        if ZTGL.Dialogs then ZTGL.Dialogs:ShowPresetsDialog() end
    end)
    presetsBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("GearQuestForever & Spec Wishlists")
        GameTooltip:AddLine("Import any of the 33 Warcraft Forever Class/Spec loot lists directly from GearQuestForever (or packaged presets).", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    presetsBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.presetsButton = RegisterWidget("buttons", presetsBtn)

    local updateBtn = CreateFrame("Button", "ZipTrixGroupLootUpdateBtn", frame, "UIPanelButtonTemplate")
    updateBtn:SetPoint("LEFT", presetsBtn, "RIGHT", 3, 0)
    updateBtn:SetSize(56, 22)
    updateBtn:SetText("Update")
    updateBtn:SetScript("OnClick", function()
        if not ZTGL.GearQuestSync then return end
        if IsShiftKeyDown() then
            ZTGL.GearQuestSync:UpdateAllLinkedProfiles()
            return
        end
        local prof = ZTGL.DB:GetActiveProfile()
        if prof and prof.sourceMeta and prof.sourceMeta.provider == "GearQuestForever" then
            ZTGL.GearQuestSync:UpdateProfile(prof.name)
        else
            Utils:Print("Active profile isn't linked to a GearQuestForever spec yet — opening |cffffd100GQ Lists|r to import one.")
            if ZTGL.Dialogs then ZTGL.Dialogs:ShowPresetsDialog() end
        end
    end)
    updateBtn:SetScript("OnEnter", function(self)
        local prof = ZTGL.DB:GetActiveProfile()
        local meta = prof and prof.sourceMeta
        local gq = ZTGL.GearQuestSync
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(ZTGL.COLOR .. "Verify & Update from GearQuestForever|r")
        if gq and gq:IsAvailable() then
            local liveRev, liveVer = gq:GetLiveVersion()
            GameTooltip:AddDoubleLine("GearQuestForever:", "|cff00ff00v" .. tostring(liveVer or "?") .. "|r (rev " .. tostring(liveRev or "?") .. ")", 0.75, 0.75, 0.75)
            if meta and meta.provider == "GearQuestForever" then
                GameTooltip:AddDoubleLine("Linked Spec:", tostring(meta.classTag) .. " / " .. tostring(meta.specId), 0.75, 0.75, 0.75, 1, 0.82, 0)
                GameTooltip:AddDoubleLine("Sync Mode:", gq:GetModeLabel(meta.mode), 0.75, 0.75, 0.75, 1, 1, 1)
                local statusStr = (meta.revision == liveRev) and "|cff00ff00Revision Matches|r" or "|cffffd100Update Available|r"
                GameTooltip:AddDoubleLine("Status:", statusStr, 0.75, 0.75, 0.75)
            else
                GameTooltip:AddLine("Active profile is custom (not linked to GearQuest).", 0.8, 0.8, 0.8, true)
            end
        else
            GameTooltip:AddLine("|cffffaa00GearQuestForever addon is not loaded.|r", 1, 0.7, 0)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff00ff00Click:|r Verify & update active profile (preserves PASSes)", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("|cffffd100Shift-Click:|r Verify & update ALL GearQuest profiles", 0.9, 0.9, 0.9)
        GameTooltip:Show()
    end)
    updateBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.updateButton = RegisterWidget("buttons", updateBtn)

    local impExpBtn = CreateFrame("Button", "ZipTrixGroupLootImpExpBtn", frame, "UIPanelButtonTemplate")
    impExpBtn:SetPoint("LEFT", updateBtn, "RIGHT", 3, 0)
    impExpBtn:SetSize(56, 22)
    impExpBtn:SetText("Imp/Exp")
    impExpBtn:SetScript("OnClick", function()
        if ZTGL.Dialogs then ZTGL.Dialogs:ShowImportExportDialog() end
    end)
    impExpBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Import / Export Lists")
        GameTooltip:AddLine("Share custom loot lists or paste item IDs/links.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    impExpBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.impExpButton = RegisterWidget("buttons", impExpBtn)

    -- ==========================================
    -- Row 2: Mode Checkboxes (Group Loot | Gargul Chat | Auto-Import | Options)
    -- ==========================================
    local function CreateModeCheck(name, labelText, anchorPoint, xOff, yOff, tooltipTitle, tooltipDesc, onClick)
        local cb = CreateFrame("CheckButton", name, frame, "UICheckButtonTemplate")
        cb:SetSize(22, 22)
        cb:SetPoint("TOPLEFT", anchorPoint, "BOTTOMLEFT", xOff, yOff)
        local lbl = cb.Text or cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:ClearAllPoints()
        lbl:SetPoint("LEFT", cb, "RIGHT", 2, 0)
        lbl:SetText(labelText)
        cb.Text = lbl
        cb:SetScript("OnClick", function(self)
            onClick(self:GetChecked() and true or false)
        end)
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(tooltipTitle, 1, 0.82, 0)
            GameTooltip:AddLine(tooltipDesc, 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        RegisterWidget("checkBoxes", cb)
        return cb
    end

    local glCheck = CreateModeCheck(
        "ZipTrixGroupLootModeGLCheck",
        "Group Loot",
        profileBtn, 0, -4,
        "Blizzard Group Loot Popups",
        "Automatically rolls Need, Greed, or Pass on standard WoW Group Loot popups (START_LOOT_ROLL) matching your active profile.",
        function(checked)
            ZTGL.DB:GetCharDB().groupLootEnabled = checked
            Utils:Print("Blizzard Group Loot auto-roll " .. (checked and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
        end
    )
    self.groupLootCheck = glCheck

    local gargulCheck = CreateModeCheck(
        "ZipTrixGroupLootModeGargulCheck",
        "Gargul Chat",
        profileBtn, 102, -4,
        "Gargul Raid Chat Rolls",
        "Automatically runs /roll 100 (MS) or /roll 99 (OS) when Gargul announces a roll call in Raid / Raid Warning chat.",
        function(checked)
            ZTGL.DB:GetCharDB().gargulChatEnabled = checked
            Utils:Print("Gargul Raid Chat auto-roll " .. (checked and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
        end
    )
    self.gargulChatCheck = gargulCheck

    local autoImpCheck = CreateModeCheck(
        "ZipTrixGroupLootAutoImportCheck",
        "Auto-Import DB",
        profileBtn, 206, -4,
        "Auto-Import Loot Catalog",
        "When checked, searches ForeverDungeonJournal, Classic Raids, AtlasLoot & Gargul_ItemData.\nUncheck for lightweight Manual-Only mode (Item ID, Shift-click, and Drag & Drop).",
        function(checked)
            ZTGL.DB:GetCharDB().autoImportEnabled = checked
            if ZTGL.Importers then
                ZTGL.Importers:Reinitialize()
            end
            Utils:Print("Auto-Import catalog " .. (checked and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled (Manual-only mode)|r"))
        end
    )
    self.autoImportCheck = autoImpCheck

    local optsBtn = CreateFrame("Button", "ZipTrixGroupLootOptsBtn", frame, "UIPanelButtonTemplate")
    optsBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -55)
    optsBtn:SetSize(64, 20)
    optsBtn:SetText("Options")
    optsBtn:SetScript("OnClick", function()
        if ZTGL.Dialogs then ZTGL.Dialogs:OpenSettings() end
    end)
    self.optionsButton = RegisterWidget("buttons", optsBtn)

    -- ==========================================
    -- Row 2b: Group Loot Convenience Checkboxes (Auto-Greed | Auto-Confirm BoP)
    -- ==========================================
    local autoGreedCheck = CreateModeCheck(
        "ZipTrixGroupLootAutoGreedCheck",
        "Auto-Greed (Unlisted)",
        glCheck, 0, -1,
        "Auto-Greed Unlisted Items (Group Loot)",
        "Automatically rolls Greed on Group Loot popups for items NOT in your active profile.\nProfile rules (Need/Greed/Pass) always take priority. Requires Master & Group Loot enabled.",
        function(checked)
            ZTGL.DB:GetCharDB().autoGreedUnlisted = checked
            Utils:Print("Group Loot Auto-Greed (unlisted items) " .. (checked and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
        end
    )
    self.autoGreedCheck = autoGreedCheck

    local autoConfirmBoPCheck = CreateModeCheck(
        "ZipTrixGroupLootAutoConfirmBoPCheck",
        "Auto-Confirm BoP",
        glCheck, 152, -1,
        "Auto-Confirm Bind on Pickup Prompts",
        "Automatically selects 'Yes' on 'this item will bind to you...' popups when rolling in Group Loot or looting Bind on Pickup items.",
        function(checked)
            ZTGL.DB:GetCharDB().autoConfirmBoP = checked
            Utils:Print("Auto-Confirm Bind on Pickup popups " .. (checked and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
        end
    )
    self.autoConfirmBoPCheck = autoConfirmBoPCheck

    local ledgerBtn = CreateFrame("Button", "ZipTrixGroupLootLedgerBtn", frame, "UIPanelButtonTemplate")
    ledgerBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -79)
    ledgerBtn:SetSize(64, 20)
    ledgerBtn:SetText("Ledger")
    ledgerBtn:SetScript("OnClick", function()
        if ZTGL.LootLedger then
            ZTGL.LootLedger:Toggle()
            Interface:RefreshHeaderControls()
        end
    end)
    ledgerBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(ZTGL.COLOR .. "Floating LootLedger|r")
        GameTooltip:AddLine("Open or hide the floating scrollable LootLedger window showing Group Loot & Gargul rolls and winners (<<).", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Tip: Use |cff00ff00/auto ledger test|r to preview.", 0.7, 0.85, 0.7)
        GameTooltip:Show()
    end)
    ledgerBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    self.ledgerButton = RegisterWidget("buttons", ledgerBtn)

    -- ==========================================
    -- Row 3: Search / Item ID / Drop Input Box + Add Button
    -- ==========================================
    local inputBox = CreateFrame("EditBox", "ZipTrixGroupLootSearchBox", frame, "InputBoxTemplate")
    inputBox:SetSize(350, 22)
    inputBox:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, -104)
    inputBox:SetAutoFocus(false)
    inputBox:SetTextInsets(16, 20, 1, 0)
    local fPath, fSize, fFlags = inputBox:GetFont()
    if fPath then inputBox:SetFont(fPath, math.max(10, fSize - 1), fFlags) end
    self.inputBox = RegisterWidget("editBoxes", inputBox)

    local mag = CreateFrame("Frame", nil, inputBox)
    mag:SetSize(14, 14)
    mag:SetPoint("LEFT", inputBox, "LEFT", 2, -1)
    mag.texture = mag:CreateTexture(nil, "ARTWORK")
    mag.texture:SetAllPoints()
    mag.texture:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
    mag.texture:SetVertexColor(0.6, 0.6, 0.6, 1)
    inputBox.magnifyingGlass = mag

    local placeholder = inputBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    placeholder:SetPoint("LEFT", inputBox, "LEFT", 18, 0)
    placeholder:SetText("Search item/dungeon, Item ID, shift-click, or drop icon")
    placeholder:SetTextColor(0.55, 0.55, 0.55, 1)
    inputBox.placeholder = placeholder

    local clearBtn = CreateFrame("Button", nil, inputBox)
    clearBtn:SetSize(16, 16)
    clearBtn:SetPoint("RIGHT", inputBox, "RIGHT", -4, 0)
    clearBtn.texture = clearBtn:CreateTexture(nil, "ARTWORK")
    clearBtn.texture:SetAllPoints()
    clearBtn.texture:SetTexture("Interface\\Buttons\\UI-StopButton")
    clearBtn:Hide()
    clearBtn:SetScript("OnEnter", function(self) self.texture:SetVertexColor(1, 0.4, 0.4) end)
    clearBtn:SetScript("OnLeave", function(self) self.texture:SetVertexColor(1, 1, 1) end)
    inputBox.clearButton = clearBtn

    function inputBox:Clear()
        self:SetText("")
        self:ClearFocus()
        self.placeholder:Show()
        self.clearButton:Hide()
        if Interface.addButton then Interface.addButton:Disable() end
        Interface:ClearSearchCollapsed()
        if ZTGL.Search then ZTGL.Search.isFiltered = false end
        self.magnifyingGlass.texture:SetVertexColor(0.6, 0.6, 0.6, 1)
    end

    function inputBox:Focus()
        self:SetFocus()
        self.placeholder:Hide()
        self.clearButton:Show()
        self.magnifyingGlass.texture:SetVertexColor(1, 1, 1, 1)
    end

    clearBtn:SetScript("OnClick", function()
        inputBox:Clear()
        Interface:RefreshEntries()
    end)

    inputBox:SetScript("OnEditFocusGained", function(self)
        self.placeholder:Hide()
        self.clearButton:Show()
        self.magnifyingGlass.texture:SetVertexColor(1, 1, 1, 1)
    end)
    inputBox:SetScript("OnEditFocusLost", function(self)
        if Utils:Trim(self:GetText() or "") == "" then
            self.placeholder:Show()
            self.clearButton:Hide()
            self.magnifyingGlass.texture:SetVertexColor(0.6, 0.6, 0.6, 1)
        end
    end)
    inputBox:SetScript("OnEscapePressed", function(self)
        self:Clear()
        Interface:RefreshEntries()
    end)
    inputBox:SetScript("OnTextChanged", function(self, userInput)
        local txt = self:GetText() or ""
        self.placeholder:SetShown(txt == "" and not self:HasFocus())
        self.clearButton:SetShown(txt ~= "" or self:HasFocus())
        if frame:IsShown() and (userInput or self:HasFocus()) then
            if ZTGL.Search then ZTGL.Search:Execute() end
        end
    end)
    inputBox:SetScript("OnReceiveDrag", function() Interface:HandleItemDrop() end)

    local function AddItemFromInput()
        local raw = Utils:Trim(inputBox:GetText() or "")
        local itemId = Utils:GetItemIdFromLink(raw)
        if itemId then
            local charDBLocal = ZTGL.DB:GetCharDB()
            local usable, reason, isHard = Utils:CheckItemClassSafety(itemId)
            if not usable and isHard and charDBLocal and charDBLocal.classSafetyWarn then
                Utils:Print(string.format("|cffffaa00Class Safety:|r Item #%d (%s). Added as |cff999999PASS|r — click Dice to override.", itemId, reason or "restricted"))
                ZTGL:SaveRuleAsync(raw, "pass")
            else
                ZTGL:SaveRuleAsync(raw, "ms")
            end
        else
            if Interface.addButton then Interface.addButton:Disable() end
        end
    end
    inputBox:SetScript("OnEnterPressed", AddItemFromInput)

    local addBtn = CreateFrame("Button", "ZipTrixGroupLootAddButton", frame, "UIPanelButtonTemplate")
    addBtn:SetPoint("LEFT", inputBox, "RIGHT", 6, 0)
    addBtn:SetSize(48, 22)
    addBtn:SetText("Add")
    addBtn:Disable()
    addBtn:SetScript("OnClick", AddItemFromInput)
    self.addButton = RegisterWidget("buttons", addBtn)

    -- Taint-safe Shift-Click hook (does not replace Blizzard global ChatEdit_InsertLink)
    if HandleModifiedItemClick then
        hooksecurefunc("HandleModifiedItemClick", function(link)
            if not link or not Utils:IsItemLink(link) then return end
            if frame:IsVisible() and IsShiftKeyDown() and not Utils:IsChatInputBoxOpen() then
                inputBox:SetText(link)
                inputBox:Focus()
                addBtn:Enable()
                if ZTGL.Search then ZTGL.Search:Execute() end
            end
        end)
    end

    -- ==========================================
    -- Scrollable Item List Area
    -- ==========================================
    local scrollFrame = CreateFrame("ScrollFrame", "ZipTrixGroupLootScrollFrame", frame, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -131)
    scrollFrame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -32, 14)
    scrollFrame:EnableMouse(true)
    scrollFrame:SetScript("OnReceiveDrag", function() Interface:HandleItemDrop() end)
    scrollFrame:SetScript("OnMouseUp", function()
        if GetCursorInfo and GetCursorInfo() == "item" then
            Interface:HandleItemDrop()
        end
    end)
    self.scrollFrame = scrollFrame
    if scrollFrame.ScrollBar then
        RegisterWidget("scrollBars", scrollFrame.ScrollBar)
    end

    local list = CreateFrame("Frame", "ZipTrixGroupLootContent", scrollFrame)
    list:SetSize(math.max(200, frame:GetWidth() - 46), 300)
    scrollFrame:SetScrollChild(list)
    self.list = list

    local emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("CENTER", scrollFrame, "CENTER", 0, 10)
    emptyText:SetJustifyH("CENTER")
    emptyText:SetWidth(340)
    self.emptyText = emptyText

    -- Subtle drag-over visual indicator when holding an item on cursor
    local dropHint = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    dropHint:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 3)
    dropHint:SetText("|cff888888Tip: Drag & drop any item icon here to add a rule|r")
    self.dropHint = dropHint

    -- ==========================================
    -- Resize Handle
    -- ==========================================
    local resizeHandle = CreateFrame("Button", nil, frame)
    resizeHandle:SetSize(16, 16)
    resizeHandle:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
    resizeHandle:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeHandle:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeHandle:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeHandle:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
    resizeHandle:SetScript("OnMouseUp", function() frame:StopMovingOrSizing() end)

    frame:SetScript("OnSizeChanged", function(self, width, height)
        local clampedW = math.max(MIN_WIDTH, math.min(MAX_WIDTH, width))
        local clampedH = math.max(MIN_HEIGHT, math.min(MAX_HEIGHT, height))
        if math.abs(width - clampedW) > 0.5 then self:SetWidth(clampedW) end
        if math.abs(height - clampedH) > 0.5 then self:SetHeight(clampedH) end
        charDB.width = math.floor(clampedW + 0.5)
        charDB.height = math.floor(clampedH + 0.5)
        Interface:UpdateLayout()
    end)

    self.initialized = true
    self:UpdateLayout()
    self:RefreshHeaderControls()
end
