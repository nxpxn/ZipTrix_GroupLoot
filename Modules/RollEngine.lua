local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- Dual Auto-Roll Engine
--   1. Blizzard Group Loot Popups (START_LOOT_ROLL -> RollOnLoot)
--   2. Gargul Raid Chat Calls (CHAT_MSG_RAID* -> RandomRoll 1-100 / 1-99)
-- ==========================================
local RollEngine = {
    recentChatRolls = {},   -- [itemId] = timestamp (dedupe RW + Raid echoes)
    pendingConfirmRolls = {}, -- [rollID] = rollType (only auto-confirm our own rolls)
}
ZTGL.RollEngine = RollEngine

local function IsMasterEnabled()
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    return charDB and charDB.enabled == true
end

local function GetRollDelay()
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    local delay = charDB and tonumber(charDB.rollDelay)
    if not delay or delay < 0 then return 0.8 end
    return math.min(delay, 3.0)
end

-- ==========================================
-- 1. Blizzard Group Loot Popup Handler
-- ==========================================
function RollEngine:OnStartLootRoll(rollID)
    if not IsMasterEnabled() then return end
    local charDB = ZTGL.DB:GetCharDB()
    if not charDB.groupLootEnabled then return end
    if not rollID or not GetLootRollItemLink or not GetLootRollItemInfo then return end

    local itemLink = GetLootRollItemLink(rollID)
    if not itemLink then return end

    local itemId = Utils:GetItemIdFromLink(itemLink)
    if not itemId then return end

    local rule = ZTGL.DB:GetRule(itemId)
    local isAutoGreedFallback = false
    if rule == nil or rule == Utils.ROLL.SEARCH then
        if charDB.autoGreedUnlisted then
            isAutoGreedFallback = true
        else
            return
        end
    end

    local _, _, _, _, bindOnPickUp, canNeed, canGreed = GetLootRollItemInfo(rollID)

    -- Class safety guard on Need/MS rolls
    if not isAutoGreedFallback and rule == Utils.ROLL.MS and charDB.classSafetyBlockRoll then
        local usable, reason, isHard = Utils:CheckItemClassSafety(itemId)
        if not usable and isHard then
            Utils:Print(string.format("|cffffaa00Class Safety:|r Skipped Need on %s (%s).", itemLink, reason or "ineligible class"))
            return
        end
    end

    local rollType, actionLabel
    if isAutoGreedFallback then
        if canGreed == false then
            Utils:Print(string.format("|cffffaa00Group Loot:|r Cannot Auto-Greed on %s; leaving popup open.", itemLink))
            return
        end
        rollType = 2 -- Greed
        actionLabel = "|cffffd100AUTO-GREED|r"
    elseif rule == Utils.ROLL.MS then
        if canNeed == false then
            Utils:Print(string.format("|cffffaa00Group Loot:|r Cannot Need on %s (class/eligibility restricted); leaving popup open.", itemLink))
            return
        end
        rollType = 1 -- Need
        actionLabel = "|cff00ff00NEED|r"
    elseif rule == Utils.ROLL.OS then
        if canGreed == false then
            Utils:Print(string.format("|cffffaa00Group Loot:|r Cannot Greed on %s; leaving popup open.", itemLink))
            return
        end
        rollType = 2 -- Greed
        actionLabel = "|cffffd100GREED|r"
    elseif rule == Utils.ROLL.PASS then
        rollType = 0 -- Pass
        actionLabel = "|cff999999PASS|r"
    else
        return
    end

    local delay = GetRollDelay()
    if not (ZTGL.LootLedger and ZTGL.LootLedger:ShouldSilenceAutoRollChat()) then
        Utils:Print(string.format("Group Loot: Rolling %s on %s", actionLabel, itemLink))
    end

    C_Timer.After(delay, function()
        if not IsMasterEnabled() or not charDB.groupLootEnabled then return end
        if isAutoGreedFallback and not charDB.autoGreedUnlisted then return end
        if GetLootRollTimeLeft and (GetLootRollTimeLeft(rollID) or 0) <= 0 then return end
        if RollOnLoot then
            if bindOnPickUp and charDB.autoConfirmBoP and rollType ~= 0 then
                self.pendingConfirmRolls[rollID] = rollType
            end
            RollOnLoot(rollID, rollType)
        end
    end)
end

function RollEngine:OnConfirmLootRoll(rollID, rollType)
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if not (charDB and charDB.autoConfirmBoP) then return end

    self.pendingConfirmRolls[rollID] = nil
    if ConfirmLootRoll then
        ConfirmLootRoll(rollID, rollType)
        if StaticPopup_Hide then
            StaticPopup_Hide("CONFIRM_LOOT_ROLL")
        end
    end
end

function RollEngine:OnLootBindConfirm(lootSlot)
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if not (charDB and charDB.autoConfirmBoP) then return end
    if not lootSlot then return end

    if ConfirmLootSlot then
        ConfirmLootSlot(lootSlot)
    end
    if StaticPopup_Hide then
        StaticPopup_Hide("LOOT_BIND")
        StaticPopup_Hide("LOOT_BIND_CONFIRM")
    end
end

-- ==========================================
-- 2. Gargul Raid Chat Roll Handler
-- ==========================================
local function IsRollCallMessage(msg)
    if type(msg) ~= "string" then return false end
    local lower = msg:lower()
    if lower:find("roll on ", 1, true) then return true end
    -- Common localized Gargul roll call phrases
    if lower:find("um auf ", 1, true) or lower:find("roll sur ", 1, true)
        or lower:find("tirar por ", 1, true) or lower:find("tirare su ", 1, true)
        or lower:find("roll点", 1, true)
    then
        return true
    end
    return false
end

function RollEngine:HandleGargulRollCall(message)
    if not IsMasterEnabled() then return end
    local charDB = ZTGL.DB:GetCharDB()
    if not charDB.gargulChatEnabled then return end
    if not IsRollCallMessage(message) then return end

    local itemLink, itemId = Utils:ExtractItemLink(message)
    if not itemId or not itemLink then return end

    local rule = ZTGL.DB:GetRule(itemId)
    if rule == nil or rule == Utils.ROLL.SEARCH then return end

    -- Deduplicate identical roll calls within 4 seconds (e.g. Raid Warning + Raid chat echo)
    local now = GetTime()
    if self.recentChatRolls[itemId] and (now - self.recentChatRolls[itemId]) < 4 then
        return
    end
    self.recentChatRolls[itemId] = now

    if rule == Utils.ROLL.PASS then
        if not (ZTGL.LootLedger and ZTGL.LootLedger:ShouldSilenceAutoRollChat()) then
            Utils:Print("Gargul Chat: Passing on " .. itemLink)
        end
        return
    end

    if rule == Utils.ROLL.MS and charDB.classSafetyBlockRoll then
        local usable, reason, isHard = Utils:CheckItemClassSafety(itemId)
        if not usable and isHard then
            Utils:Print(string.format("|cffffaa00Class Safety:|r Skipped MS roll on %s (%s).", itemLink, reason or "ineligible class"))
            return
        end
    end

    local delay = math.max(0.5, GetRollDelay())
    local quiet = ZTGL.LootLedger and ZTGL.LootLedger:ShouldSilenceAutoRollChat()
    if rule == Utils.ROLL.MS then
        if not quiet then
            Utils:Print("Gargul Chat: Rolling |cff00ff00MS (1-100)|r for " .. itemLink)
        end
        C_Timer.After(delay, function()
            if IsMasterEnabled() and charDB.gargulChatEnabled then
                RandomRoll(1, 100)
            end
        end)
    elseif rule == Utils.ROLL.OS then
        if not quiet then
            Utils:Print("Gargul Chat: Rolling |cffffd100OS (1-99)|r for " .. itemLink)
        end
        C_Timer.After(delay, function()
            if IsMasterEnabled() and charDB.gargulChatEnabled then
                RandomRoll(1, 99)
            end
        end)
    end
end

-- ==========================================
-- 3. Auto-Pass on Item Awarded / Given / Looted
-- ==========================================
local function HandleWonItem(itemLink, itemId)
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if not (charDB and charDB.autoPassOnWin) then return end
    if not itemId then return end

    local existing = ZTGL.DB:GetRule(itemId)
    if existing == Utils.ROLL.MS or existing == Utils.ROLL.OS then
        ZTGL:SaveRuleAsync(itemLink or tostring(itemId), "pass", true)
        if ZTGL.Interface and ZTGL.Interface:IsInitialized() then
            ZTGL.Interface:RefreshLootedItems(2, itemId)
        end
    end
end

function RollEngine:HandleGargulAwardMessage(message)
    if type(message) ~= "string" then return end
    local playerName = UnitName("player")
    if not playerName then return end

    local itemLink, itemId = Utils:ExtractItemLink(message)
    if not itemId then return end

    local awardedPlayer = message:match("was awarded to ([^%.%s]+%-?[^%.%s]*)")
        or message:match("gave .- to ([^%.%s]+%-?[^%.%s]*)")
    if not awardedPlayer then return end

    local stripped = awardedPlayer:match("^([^%-%.]+)")
    if stripped and stripped:lower() == playerName:lower() then
        HandleWonItem(itemLink, itemId)
    end
end

function RollEngine:OnRaidMessage(message)
    self:HandleGargulRollCall(message)
    self:HandleGargulAwardMessage(message)
end

function RollEngine:OnLootMessage(message)
    if type(message) ~= "string" then return end
    local lower = message:lower()
    if not (lower:find("you receive loot:", 1, true) or lower:find("you won:", 1, true)) then
        return
    end
    local itemLink, itemId = Utils:ExtractItemLink(message)
    if itemId then
        HandleWonItem(itemLink, itemId)
    end
end
