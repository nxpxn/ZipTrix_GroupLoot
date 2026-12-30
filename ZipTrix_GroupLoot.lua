local ADDON_NAME, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- ZipTrix_GroupLoot Core Controller & Event Hub
-- ==========================================
local eventFrame = CreateFrame("Frame", "ZipTrixGroupLootEventFrame")
ZTGL.EventFrame = eventFrame

local function RegisterRollEvents()
    eventFrame:RegisterEvent("START_LOOT_ROLL")
    eventFrame:RegisterEvent("CHAT_MSG_RAID")
    eventFrame:RegisterEvent("CHAT_MSG_RAID_LEADER")
    eventFrame:RegisterEvent("CHAT_MSG_RAID_WARNING")
    eventFrame:RegisterEvent("CHAT_MSG_LOOT")
end

local function UnregisterRollEvents()
    eventFrame:UnregisterEvent("START_LOOT_ROLL")
    eventFrame:UnregisterEvent("CHAT_MSG_RAID")
    eventFrame:UnregisterEvent("CHAT_MSG_RAID_LEADER")
    eventFrame:UnregisterEvent("CHAT_MSG_RAID_WARNING")
    eventFrame:UnregisterEvent("CHAT_MSG_LOOT")
end

function ZTGL:EnableRollListener(silent)
    local charDB = self.DB:GetCharDB()
    charDB.enabled = true
    RegisterRollEvents()
    if not silent then
        Utils:Print("Auto-rolling |cff00ff00Enabled|r")
    end
    if self.Interface then self.Interface:RefreshHeaderControls() end
end

function ZTGL:DisableRollListener(silent)
    local charDB = self.DB:GetCharDB()
    charDB.enabled = false
    UnregisterRollEvents()
    if not silent then
        Utils:Print("Auto-rolling |cffA9A9A9Disabled|r")
    end
    if self.Interface then self.Interface:RefreshHeaderControls() end
end

function ZTGL:SaveRule(itemLink, ruleStr, silent)
    local itemId = Utils:GetItemIdFromLink(itemLink)
    if not itemId then return end

    if ruleStr == nil or ruleStr == "search" then
        if self.DB:GetRule(itemId) ~= nil then
            self.DB:SetRule(itemId, nil)
            if self.Interface then
                self.Interface:UpdateRowRuleVisuals(itemId, Utils.ROLL.SEARCH)
                self.Interface:RefreshHeaderControls()
            end
            if not silent then
                Utils:Print("Removed", itemLink)
            end
        elseif not silent then
            Utils:Print(itemLink, "is not in the active profile.")
        end
        return
    end

    local ruleVal = Utils:GetRuleValue(ruleStr)
    if not ruleVal or ruleVal == Utils.ROLL.SEARCH then return end

    self.DB:SetRule(itemId, ruleVal)
    if self.Interface then
        self.Interface:UpdateRowRuleVisuals(itemId, ruleVal)
        self.Interface:RefreshHeaderControls()
    end
    if not silent then
        Utils:Print("Set " .. Utils:GetRuleDisplayLabel(ruleVal) .. " for " .. itemLink)
    end
end

function ZTGL:SaveRuleAsync(itemInput, ruleStr, silent)
    local itemId = Utils:GetItemIdFromLink(itemInput)
    if not itemId then
        if not silent then
            Utils:Print("|cffff4040Could not parse item link or Item ID:|r " .. tostring(itemInput))
        end
        return
    end

    Utils:GetItemInfoAsync(itemId, function(itemName, itemLink, itemRarity, itemIcon)
        if itemLink then
            ZTGL:SaveRule(itemLink, ruleStr, silent)
            if ZTGL.Interface and ZTGL.MainFrame and ZTGL.MainFrame:IsShown() then
                if ruleStr == nil then
                    ZTGL.Interface:RefreshEntries()
                else
                    local one = {}
                    one[itemId] = {
                        id = itemId,
                        name = itemName,
                        link = itemLink,
                        rarity = itemRarity or 1,
                        icon = itemIcon,
                        rule = ZTGL.DB:GetRule(itemId) or Utils.ROLL.SEARCH,
                    }
                    ZTGL.Interface:RefreshWithItems(one)
                end
            end
        elseif not silent then
            Utils:Print("|cffff4040Item #" .. tostring(itemId) .. " could not be loaded from server cache.|r")
        end
    end)
end

function ZTGL:ToggleShow()
    if not self.MainFrame then return end
    if self.MainFrame:IsShown() then
        self.MainFrame:Hide()
    else
        self.MainFrame:Show()
        if self.Interface then
            if self.Interface.inputBox then self.Interface.inputBox:Clear() end
            self.Interface:RefreshWithItems()
        end
    end
end

function ZTGL:PrintHelp()
    Utils:Print("Commands (aliases: |cff00ff00/auto|r, |cff00ff00/zta|r, |cff00ff00/al|r, |cff00ff00/za|r, |cff00ff00/zip|r):")
    print("  |cff00ff00/auto|r — Show / Hide main window")
    print("  |cff00ff00/auto enable|r / |cff00ff00disable|r — Toggle master auto-roll")
    print("  |cff00ff00/auto grouploot|r / |cff00ff00gargul|r — Toggle Group Loot or Gargul Chat mode")
    print("  |cff00ff00/auto autogreed|r / |cff00ff00bop|r — Toggle Auto-Greed unlisted items or Auto-Confirm BoP popups")
    print("  |cff00ff00/auto ms|os|pass [itemLink or ID]|r — Add or update item rule")
    print("  |cff00ff00/auto remove [itemLink or ID]|r — Remove item rule")
    print("  |cff00ff00/auto rules|r — List active profile rules in chat")
    print("  |cff00ff00/auto profile [name]|r — Open Profile Manager or switch profile")
    print("  |cff00ff00/auto presets|r (or |cff00ff00/auto gq|r) — Browse & import GearQuestForever Class/Spec lists")
    print("  |cff00ff00/auto update|r / |cff00ff00/auto update all|r — Verify & sync profile(s) with live GearQuestForever")
    print("  |cff00ff00/auto import|r / |cff00ff00export|r — Open Import / Export dialog")
    print("  |cff00ff00/auto skin <auto|darkmode|ellesmere|elvui|blizzard>|r — Choose skin mode")
    print("  |cff00ff00/auto minimap|r — Toggle minimap button")
    print("  |cff00ff00/auto ledger [winners|pass|lock|clear|autohide|quiet|test]|r — Open/configure Floating LootLedger")
    print("  |cff00ff00/auto options|r — Open AddOn Settings panel")
    print("  |cff00ff00/auto test|r — Show database & skinning diagnostics")
end

-- ==========================================
-- Event Wiring
-- ==========================================
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("CONFIRM_LOOT_ROLL")
eventFrame:RegisterEvent("LOOT_BIND_CONFIRM")
eventFrame:RegisterEvent("BANKFRAME_OPENED")
eventFrame:RegisterEvent("BANKFRAME_CLOSED")
eventFrame:RegisterEvent("TRADE_CLOSED")
eventFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")

local loginInitialized = false

eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2, ...)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON_NAME then
            ZTGL.DB:Initialize()
            ZTGL.Interface:Initialize()
            if ZTGL.LootLedger then ZTGL.LootLedger:Initialize() end
            ZTGL.Dialogs:InitializeSettingsPanel()
            eventFrame:UnregisterEvent("ADDON_LOADED")
        end
        return
    elseif event == "PLAYER_LOGIN" then
        if not loginInitialized then
            loginInitialized = true
            ZTGL.Importers:Initialize()
            ZTGL.Minimap:Initialize()

            if ZTGL.DB:GetCharDB().enabled then
                ZTGL:EnableRollListener(true)
            else
                ZTGL:DisableRollListener(true)
            end

            -- Apply active skin after EllesmereUI/DarkMode/ElvUI finish PLAYER_LOGIN
            C_Timer.After(0.25, function()
                if ZTGL.Skinning then ZTGL.Skinning:ApplyActiveSkin(false) end
            end)
            C_Timer.After(1.5, function()
                if ZTGL.Skinning and ZTGL.Skinning.activeProvider == "darkmode" then
                    ZTGL.Skinning:RefreshDarkMode()
                end
            end)

            Utils:Print(string.format("v%s loaded. Type |cff00ff00/auto|r (or |cff00ff00/zip|r) to open.", ZTGL.VERSION))
        end
        return
    elseif event == "PLAYER_ENTERING_WORLD" then
        local instanceName = GetInstanceInfo and GetInstanceInfo()
        if type(instanceName) == "string" and instanceName ~= "" then
            ZTGL.playerInstance = instanceName
        else
            ZTGL.playerInstance = nil
        end
        if ZTGL.MainFrame and ZTGL.MainFrame:IsShown() and ZTGL.Interface then
            ZTGL.Interface:RefreshEntries()
        end
        return
    elseif event == "START_LOOT_ROLL" then
        if ZTGL.RollEngine then ZTGL.RollEngine:OnStartLootRoll(arg1) end
        return
    elseif event == "CONFIRM_LOOT_ROLL" then
        if ZTGL.RollEngine then ZTGL.RollEngine:OnConfirmLootRoll(arg1, arg2) end
        return
    elseif event == "LOOT_BIND_CONFIRM" then
        if ZTGL.RollEngine then ZTGL.RollEngine:OnLootBindConfirm(arg1) end
        return
    elseif event == "CHAT_MSG_RAID" or event == "CHAT_MSG_RAID_LEADER" or event == "CHAT_MSG_RAID_WARNING" then
        if ZTGL.RollEngine then ZTGL.RollEngine:OnRaidMessage(arg1) end
        return
    elseif event == "CHAT_MSG_LOOT" then
        if ZTGL.RollEngine then ZTGL.RollEngine:OnLootMessage(arg1) end
        return
    elseif event == "BANKFRAME_OPENED" then
        Utils:StoreBankItems()
        eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
        return
    elseif event == "BANKFRAME_CLOSED" then
        eventFrame:UnregisterEvent("BAG_UPDATE_DELAYED")
        return
    elseif event == "BAG_UPDATE_DELAYED" or event == "TRADE_CLOSED" or event == "PLAYER_EQUIPMENT_CHANGED" then
        if ZTGL.Interface and ZTGL.MainFrame and ZTGL.MainFrame:IsShown() then
            ZTGL.Interface:RefreshLootedItems(1.5)
        end
        return
    end
end)
