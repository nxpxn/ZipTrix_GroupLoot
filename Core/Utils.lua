local ADDON_NAME, NS = ...

-- Global namespace
local ZTGL = _G.ZipTrixGroupLoot or {}
_G.ZipTrixGroupLoot = ZTGL
NS.ZTGL = ZTGL

ZTGL.ADDON_NAME = ADDON_NAME
ZTGL.VERSION = "0.1.0-beta.1"
ZTGL.DEBUG = false

-- ZipTrix signature color palette
ZTGL.COLOR_HEX = "A330C9" -- ZipTrix Purple
ZTGL.COLOR = "|cffA330C9"
ZTGL.MSG = "|cffA330C9[ZipTrix GroupLoot]|r"
ZTGL.DEBUG_MSG = "|cffA330C9[ZTGL DEBUG]|r"

-- Rule enum (matches original GargulAutoRoll numeric values for easy migration)
local Utils = {
    ROLL = {
        MS = 0,     -- Need / Main Spec (/roll 100)
        OS = 1,     -- Greed / Off Spec (/roll 99)
        PASS = 2,   -- Pass
        SEARCH = 3, -- Unassigned search preview
    },
    CLASSES = {
        { file = "ANY",     label = "Any Class" },
        { file = "WARRIOR", label = "Warrior" },
        { file = "PALADIN", label = "Paladin" },
        { file = "HUNTER",  label = "Hunter" },
        { file = "ROGUE",   label = "Rogue" },
        { file = "PRIEST",  label = "Priest" },
        { file = "SHAMAN",  label = "Shaman" },
        { file = "MAGE",    label = "Mage" },
        { file = "WARLOCK", label = "Warlock" },
        { file = "DRUID",   label = "Druid" },
    },
}
ZTGL.Utils = Utils

-- ==========================================
-- Client API Shims (Warcraft Forever 16001 + Classic compatibility)
-- ==========================================
Utils.GetItemInfo = (C_Item and C_Item.GetItemInfo) or _G.GetItemInfo
Utils.GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
Utils.GetItemCount = (C_Item and C_Item.GetItemCount) or _G.GetItemCount
Utils.RequestLoadItemDataByID = C_Item and C_Item.RequestLoadItemDataByID
Utils.IsAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or _G.IsAddOnLoaded
Utils.GetContainerNumSlots = (C_Container and C_Container.GetContainerNumSlots) or _G.GetContainerNumSlots
Utils.GetContainerItemID = (C_Container and C_Container.GetContainerItemID) or _G.GetContainerItemID
Utils.GetContainerItemInfo = (C_Container and C_Container.GetContainerItemInfo) or _G.GetContainerItemInfo
Utils.GetNumBankSlots = _G.NUM_BANKBAGSLOTS or 6
Utils.GetNumBagSlots = _G.NUM_BAG_SLOTS or 4

function Utils:Trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s*(.-)%s*$", "%1"))
end

function Utils:Print(...)
    print(ZTGL.MSG, ...)
end

function Utils:Debug(...)
    if ZTGL.DEBUG then
        print(ZTGL.DEBUG_MSG, ...)
    end
end

function Utils:GetPlayerClassInfo()
    local localizedName, classFile = UnitClass("player")
    return localizedName or "Unknown", classFile or "ANY"
end

function Utils:GetClassColorHex(classFile)
    if not classFile or classFile == "ANY" then
        return "A330C9"
    end
    if C_ClassColor and C_ClassColor.GetClassColor then
        local c = C_ClassColor.GetClassColor(classFile)
        if c then
            return string.format("%02X%02X%02X", math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5), math.floor(c.b * 255 + 0.5))
        end
    end
    if RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile] then
        local c = RAID_CLASS_COLORS[classFile]
        return string.format("%02X%02X%02X", math.floor(c.r * 255 + 0.5), math.floor(c.g * 255 + 0.5), math.floor(c.b * 255 + 0.5))
    end
    return "FFFFFF"
end

function Utils:GetClassLabel(classFile)
    if not classFile or classFile == "ANY" then return "Any Class" end
    for _, c in ipairs(Utils.CLASSES) do
        if c.file == classFile then return c.label end
    end
    return classFile
end

-- ==========================================
-- Rule & Item Link Helpers
-- ==========================================
function Utils:IsItemLink(str)
    if type(str) ~= "string" then return false end
    return str:find("|Hitem:%d+:") ~= nil
end

function Utils:GetItemIdFromLink(input)
    if type(input) == "number" then
        return math.floor(input)
    end
    if type(input) ~= "string" then
        return nil
    end
    local trimmed = self:Trim(input)
    if trimmed == "" then return nil end

    -- Direct item hyperlink (supports |c...|Hitem:ID... and |cnIQ4:|Hitem:ID...)
    local linkId = trimmed:match("|Hitem:(%d+)")
    if linkId then return tonumber(linkId) end

    -- Plain numeric item ID (optionally surrounded by whitespace or prefix like "item:12345")
    local itemPrefixId = trimmed:match("^item:(%d+)$")
    if itemPrefixId then return tonumber(itemPrefixId) end

    local pureNum = trimmed:match("^(%d+)$")
    if pureNum then return tonumber(pureNum) end

    -- Trailing item ID (e.g., "/auto ms 19379")
    local trailingNum = trimmed:match("%s(%d+)$")
    if trailingNum then return tonumber(trailingNum) end

    return nil
end

function Utils:ExtractItemLink(message)
    if type(message) ~= "string" then return nil, nil end
    local link = message:match("(|c%x%x%x%x%x%x%x%x|Hitem:%d+.-|h%[.-%]|h|r)")
        or message:match("(|cn[^:]+:|Hitem:%d+.-|h%[.-%]|h|r)")
        or message:match("(|Hitem:%d+.-|h%[.-%]|h)")
    if not link then return nil, nil end
    local itemId = tonumber(link:match("Hitem:(%d+)"))
    return link, itemId
end

function Utils:GetRuleValue(str)
    if type(str) == "number" then
        if str == Utils.ROLL.MS or str == Utils.ROLL.OS or str == Utils.ROLL.PASS or str == Utils.ROLL.SEARCH then
            return str
        end
        return nil
    end
    if type(str) == "string" then
        local lower = str:lower()
        if lower == "ms" or lower == "need" then return Utils.ROLL.MS end
        if lower == "os" or lower == "greed" then return Utils.ROLL.OS end
        if lower == "pass" then return Utils.ROLL.PASS end
        if lower == "search" then return Utils.ROLL.SEARCH end
    end
    return nil
end

function Utils:GetRuleString(num)
    if num == Utils.ROLL.MS then return "ms" end
    if num == Utils.ROLL.OS then return "os" end
    if num == Utils.ROLL.PASS then return "pass" end
    if num == Utils.ROLL.SEARCH then return "search" end
    return nil
end

function Utils:GetRuleDisplayLabel(num)
    if num == Utils.ROLL.MS then return "|cff00ff00MS/Need|r" end
    if num == Utils.ROLL.OS then return "|cffffd100OS/Greed|r" end
    if num == Utils.ROLL.PASS then return "|cff999999Pass|r" end
    return "|cff666666None|r"
end

function Utils:IsChatInputBoxOpen()
    return ChatEdit_GetActiveWindow and (ChatEdit_GetActiveWindow() ~= nil)
end

function Utils:CountTable(tbl)
    if type(tbl) ~= "table" then return 0 end
    local count = 0
    for _ in pairs(tbl) do
        count = count + 1
    end
    return count
end

-- ==========================================
-- Async Item Info Fetcher (Single Shared Dispatcher)
-- ==========================================
local pendingCallbacks = {}
local asyncFrame = CreateFrame("Frame")
asyncFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")

asyncFrame:SetScript("OnEvent", function(_, _, receivedId, success)
    local list = pendingCallbacks[receivedId]
    if not list then return end
    pendingCallbacks[receivedId] = nil

    if success then
        local itemName, itemLink, itemRarity, _, _, _, _, _, _, itemIcon = Utils.GetItemInfo(receivedId)
        for _, cb in ipairs(list) do
            pcall(cb, itemName, itemLink, itemRarity, itemIcon)
        end
    else
        for _, cb in ipairs(list) do
            pcall(cb, nil, nil, nil, nil)
        end
    end
end)

function Utils:GetItemInfoAsync(itemId, callback)
    itemId = tonumber(itemId)
    if not itemId or itemId <= 0 then
        if callback then callback(nil, nil, nil, nil) end
        return
    end

    local itemName, itemLink, itemRarity, _, _, _, _, _, _, itemIcon = self.GetItemInfo(itemId)
    if itemLink then
        if callback then callback(itemName, itemLink, itemRarity, itemIcon) end
        return
    end

    -- Trigger server query
    if self.RequestLoadItemDataByID then
        pcall(self.RequestLoadItemDataByID, itemId)
    end

    local list = pendingCallbacks[itemId]
    if not list then
        list = {}
        pendingCallbacks[itemId] = list
        -- Safety timeout so callers never hang forever
        C_Timer.After(2.5, function()
            local stillPending = pendingCallbacks[itemId]
            if not stillPending then return end
            pendingCallbacks[itemId] = nil
            local n, l, r, _, _, _, _, _, _, ic = Utils.GetItemInfo(itemId)
            for _, cb in ipairs(stillPending) do
                pcall(cb, n, l, r, ic)
            end
        end)
    end
    table.insert(list, callback)
end

-- ==========================================
-- Class Usability & Safety Scanner (Reusable Tooltip)
-- ==========================================
local scanTooltip = CreateFrame("GameTooltip", "ZipTrixGroupLootScanTooltip", nil, "GameTooltipTemplate")
scanTooltip:SetOwner(WorldFrame, "ANCHOR_NONE")

-- Basic armor & weapon class eligibility table for extra safety warnings
local CLASS_ARMOR_MAX = {
    WARRIOR = 4, -- Plate
    PALADIN = 4, -- Plate
    HUNTER  = 3, -- Mail
    SHAMAN  = 3, -- Mail
    ROGUE   = 2, -- Leather
    DRUID   = 2, -- Leather
    PRIEST  = 1, -- Cloth
    MAGE    = 1, -- Cloth
    WARLOCK = 1, -- Cloth
}

-- Armor subclass IDs: 1=Cloth, 2=Leather, 3=Mail, 4=Plate, 6=Shield, 7=Libram, 8=Idol, 9=Totem
local RELIC_CLASS = {
    [7] = "PALADIN", -- Libram
    [8] = "DRUID",   -- Idol
    [9] = "SHAMAN",  -- Totem
}

local SHIELD_CLASSES = {
    WARRIOR = true,
    PALADIN = true,
    SHAMAN  = true,
}

--- Inspects whether an item is usable by the current player's class.
--- Returns: isUsable (boolean), reason (string|nil), isHardClassRestriction (boolean)
function Utils:CheckItemClassSafety(itemId)
    itemId = tonumber(itemId)
    if not itemId then return true, nil, false end

    local playerClassName, playerClassFile = self:GetPlayerClassInfo()

    -- 1. Check explicit "Classes: ..." tooltip line (hard restriction)
    scanTooltip:ClearLines()
    scanTooltip:SetOwner(UIParent, "ANCHOR_NONE")
    pcall(scanTooltip.SetItemByID, scanTooltip, itemId)

    local numLines = scanTooltip:NumLines() or 0
    for i = 1, numLines do
        local line = _G["ZipTrixGroupLootScanTooltipTextLeft" .. i]
        local text = line and line:GetText()
        if text then
            local classesList = text:match("^Classes:%s*(.+)$")
            if classesList then
                if classesList:find(playerClassName, 1, true) then
                    return true, nil, false
                else
                    return false, "Restricted to: " .. classesList, true
                end
            end
        end
    end

    -- 2. Check relic/shield/armor-type mismatch using instant item info
    if self.GetItemInfoInstant then
        local _, _, _, equipLoc, _, classID, subClassID = self.GetItemInfoInstant(itemId)
        -- Armor classID == 4
        if classID == 4 and equipLoc ~= "INVTYPE_CLOAK" and equipLoc ~= "INVTYPE_NON_EQUIP" then
            if RELIC_CLASS[subClassID] and RELIC_CLASS[subClassID] ~= playerClassFile then
                return false, "Relic for " .. self:GetClassLabel(RELIC_CLASS[subClassID]), true
            end
            if subClassID == 6 and not SHIELD_CLASSES[playerClassFile] then
                return false, playerClassName .. " cannot equip Shields", true
            end
            local maxArmor = CLASS_ARMOR_MAX[playerClassFile]
            if maxArmor and subClassID and subClassID >= 1 and subClassID <= 4 and subClassID > maxArmor then
                return false, "Armor type too heavy for " .. playerClassName, true
            end
        end
    end

    return true, nil, false
end

function Utils:IsItemUsableByClass(itemId)
    local usable = self:CheckItemClassSafety(itemId)
    return usable
end

-- ==========================================
-- Tooltip Font Size Helpers
-- ==========================================
function Utils:SetTooltipContentFontSize(tooltip, size)
    local originalFonts = {}
    local name = tooltip and tooltip:GetName()
    if not name then return originalFonts end

    local titleLine = _G[name .. "TextLeft1"]
    if titleLine then
        local font, oldSize, flags = titleLine:GetFont()
        if font then
            originalFonts[1] = { font, oldSize, flags }
            titleLine:SetFont(font, size + 3, flags)
        end
    end

    for i = 2, (tooltip:NumLines() or 1) do
        local line = _G[name .. "TextLeft" .. i]
        if line then
            local font, oldSize, flags = line:GetFont()
            if font then
                originalFonts[i] = { font, oldSize, flags }
                line:SetFont(font, size, flags)
            end
        end
        local rightLine = _G[name .. "TextRight" .. i]
        if rightLine then
            local font, oldSize, flags = rightLine:GetFont()
            if font then
                originalFonts["Right" .. i] = { font, oldSize, flags }
                rightLine:SetFont(font, size, flags)
            end
        end
    end

    return originalFonts
end

function Utils:RestoreTooltipFontSize(tooltip, originalFonts)
    if not tooltip or not originalFonts then return end
    local name = tooltip:GetName()
    if not name then return end

    for i, fontData in pairs(originalFonts) do
        local line
        if type(i) == "number" then
            line = _G[name .. "TextLeft" .. i]
        else
            local idx = tonumber(tostring(i):match("Right(%d+)"))
            if idx then line = _G[name .. "TextRight" .. idx] end
        end
        if line and fontData and fontData[1] then
            line:SetFont(unpack(fontData))
        end
    end
end

-- ==========================================
-- Inventory / Bank / Equipped Tracking
-- ==========================================
function Utils:StoreBankItems()
    if not ZTGL.DB then return end
    local charDB = ZTGL.DB:GetCharDB()
    if not charDB then return end
    charDB.bankItems = charDB.bankItems or {}
    wipe(charDB.bankItems)

    local numBagSlots = self.GetNumBagSlots
    local numBankBags = self.GetNumBankSlots

    for bankBagSlot = numBagSlots + 1, numBagSlots + numBankBags do
        local slots = self.GetContainerNumSlots and self.GetContainerNumSlots(bankBagSlot) or 0
        for slot = 1, slots do
            local itemId = self.GetContainerItemID and self.GetContainerItemID(bankBagSlot, slot)
            if itemId then
                charDB.bankItems[itemId] = "bank"
            end
        end
    end

    -- Generic bank container (-1) or BankButtonIDToInvSlotID fallback
    local genericSlots = self.GetContainerNumSlots and self.GetContainerNumSlots(-1) or 0
    if genericSlots > 0 then
        for slot = 1, genericSlots do
            local itemId = self.GetContainerItemID and self.GetContainerItemID(-1, slot)
            if itemId then
                charDB.bankItems[itemId] = "bank"
            end
        end
    elseif NUM_BANKGENERIC_SLOTS and BankButtonIDToInvSlotID then
        for bankSlot = 1, NUM_BANKGENERIC_SLOTS do
            local invSlot = BankButtonIDToInvSlotID(bankSlot)
            local itemId = GetInventoryItemID("player", invSlot)
            if itemId then
                charDB.bankItems[itemId] = "bank"
            end
        end
    end
end

function Utils:GetItemLocation(itemId)
    for slot = (INVSLOT_FIRST_EQUIPPED or 1), (INVSLOT_LAST_EQUIPPED or 19) do
        if GetInventoryItemID("player", slot) == itemId then
            return "equipped", slot
        end
    end

    for bag = 0, self.GetNumBagSlots do
        local slots = self.GetContainerNumSlots and self.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            if self.GetContainerItemID and self.GetContainerItemID(bag, slot) == itemId then
                return "bag", bag, slot
            end
        end
    end

    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if charDB and charDB.bankItems and charDB.bankItems[itemId] then
        return "bank"
    end

    return nil
end

function Utils:GetItemCounts(itemId)
    local equippedCount = 0
    for slot = (INVSLOT_FIRST_EQUIPPED or 1), (INVSLOT_LAST_EQUIPPED or 19) do
        if GetInventoryItemID("player", slot) == itemId then
            equippedCount = equippedCount + 1
        end
    end

    local bagCount = 0
    for bag = 0, self.GetNumBagSlots do
        local slots = self.GetContainerNumSlots and self.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local info = self.GetContainerItemInfo and self.GetContainerItemInfo(bag, slot)
            if type(info) == "table" and info.itemID == itemId then
                bagCount = bagCount + (info.stackCount or 1)
            elseif self.GetContainerItemID and self.GetContainerItemID(bag, slot) == itemId then
                bagCount = bagCount + 1
            end
        end
    end

    local bankCount = 0
    if self.GetItemCount then
        local totalNoBank = self.GetItemCount(itemId, false, false) or 0
        local totalWithBank = self.GetItemCount(itemId, true, false) or 0
        bankCount = math.max(0, totalWithBank - totalNoBank)
    end

    return equippedCount, bagCount, bankCount
end
