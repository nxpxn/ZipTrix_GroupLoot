local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- Slash Commands: /auto, /zta, /al, /za, /zip (+ /ztgl)
-- ==========================================
SLASH_ZIPTRIXGROUPLOOT1 = "/auto"
SLASH_ZIPTRIXGROUPLOOT2 = "/zta"
SLASH_ZIPTRIXGROUPLOOT3 = "/al"
SLASH_ZIPTRIXGROUPLOOT4 = "/za"
SLASH_ZIPTRIXGROUPLOOT5 = "/zip"
SLASH_ZIPTRIXGROUPLOOT6 = "/ztgl"

SlashCmdList["ZIPTRIXGROUPLOOT"] = function(msg)
    local raw = Utils:Trim(msg or "")
    local cmd, rest = raw:match("^(%S+)%s*(.-)$")
    cmd = cmd and cmd:lower() or ""
    rest = Utils:Trim(rest or "")

    if cmd == "" then
        ZTGL:ToggleShow()
        return
    end

    if cmd == "enable" or cmd == "on" then
        ZTGL:EnableRollListener()
        return
    end

    if cmd == "disable" or cmd == "off" then
        ZTGL:DisableRollListener()
        return
    end

    if cmd == "grouploot" or cmd == "gl" then
        local charDB = ZTGL.DB:GetCharDB()
        charDB.groupLootEnabled = not charDB.groupLootEnabled
        Utils:Print("Blizzard Group Loot auto-roll " .. (charDB.groupLootEnabled and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
        if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        return
    end

    if cmd == "gargul" then
        local charDB = ZTGL.DB:GetCharDB()
        charDB.gargulChatEnabled = not charDB.gargulChatEnabled
        Utils:Print("Gargul Raid Chat auto-roll " .. (charDB.gargulChatEnabled and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
        if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        return
    end

    if cmd == "autogreed" or cmd == "greedall" then
        local charDB = ZTGL.DB:GetCharDB()
        charDB.autoGreedUnlisted = not charDB.autoGreedUnlisted
        Utils:Print("Group Loot Auto-Greed (unlisted items) " .. (charDB.autoGreedUnlisted and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
        if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        return
    end

    if cmd == "bop" or cmd == "confirmbop" or cmd == "autobop" then
        local charDB = ZTGL.DB:GetCharDB()
        charDB.autoConfirmBoP = not charDB.autoConfirmBoP
        Utils:Print("Auto-Confirm Bind on Pickup popups " .. (charDB.autoConfirmBoP and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
        if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        return
    end

    if cmd == "ms" or cmd == "need" or cmd == "os" or cmd == "greed" or cmd == "pass" then
        if rest == "" then
            Utils:Print("Usage: /auto " .. cmd .. " [item-link or itemID]")
            return
        end
        local normRule = (cmd == "need" and "ms") or (cmd == "greed" and "os") or cmd
        ZTGL:SaveRuleAsync(rest, normRule)
        return
    end

    if cmd == "remove" or cmd == "del" or cmd == "delete" then
        if rest == "" then
            Utils:Print("Usage: /auto remove [item-link or itemID]")
            return
        end
        ZTGL:SaveRuleAsync(rest, nil)
        return
    end

    if cmd == "rules" or cmd == "list" then
        local prof = ZTGL.DB:GetActiveProfile()
        local rules = ZTGL.DB:GetActiveRules()
        local total = Utils:CountTable(rules)
        Utils:Print(string.format("Rules in profile |cffffd100%s|r (%d items):", prof and prof.name or "Default", total))
        if total == 0 then return end

        local list = {}
        local pending = total
        for itemId, ruleVal in pairs(rules) do
            Utils:GetItemInfoAsync(itemId, function(itemName, itemLink, itemRarity)
                table.insert(list, {
                    id = itemId,
                    name = itemName or ("Item #" .. itemId),
                    link = itemLink or ("Item #" .. itemId),
                    rarity = itemRarity or 0,
                    rule = ruleVal,
                })
                pending = pending - 1
                if pending <= 0 then
                    table.sort(list, function(a, b)
                        if a.rarity ~= b.rarity then return a.rarity > b.rarity end
                        return a.name < b.name
                    end)
                    for _, item in ipairs(list) do
                        print("  " .. Utils:GetRuleDisplayLabel(item.rule) .. " — " .. item.link)
                    end
                end
            end)
        end
        return
    end

    if cmd == "profile" or cmd == "profiles" then
        if rest == "" then
            if ZTGL.Dialogs then ZTGL.Dialogs:ShowProfileManager() end
        else
            local ok, err = ZTGL.DB:SetActiveProfile(rest)
            if ok then
                if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
            else
                Utils:Print("|cffff4040" .. tostring(err) .. "|r")
            end
        end
        return
    end

    if cmd == "presets" or cmd == "wishlist" or cmd == "wishlists" or cmd == "gq" then
        if ZTGL.Dialogs then ZTGL.Dialogs:ShowPresetsDialog() end
        return
    end

    if cmd == "update" or cmd == "sync" then
        if not ZTGL.GearQuestSync then return end
        if rest:lower() == "all" then
            ZTGL.GearQuestSync:UpdateAllLinkedProfiles()
        else
            local target = (rest ~= "") and rest or ZTGL.DB:GetActiveProfileName()
            ZTGL.GearQuestSync:UpdateProfile(target)
        end
        return
    end

    if cmd == "import" or cmd == "export" then
        if ZTGL.Dialogs then ZTGL.Dialogs:ShowImportExportDialog() end
        return
    end

    if cmd == "options" or cmd == "config" or cmd == "settings" then
        if ZTGL.Dialogs then ZTGL.Dialogs:OpenSettings() end
        return
    end

    if cmd == "minimap" then
        if ZTGL.Minimap then ZTGL.Minimap:Toggle() end
        return
    end

    if cmd == "ledger" or cmd == "lootledger" or cmd == "ll" then
        if not ZTGL.LootLedger then return end
        local sub = rest:lower()
        if sub == "" or sub == "toggle" then
            ZTGL.LootLedger:Toggle()
            if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        elseif sub == "show" or sub == "open" then
            ZTGL.LootLedger:Show()
            if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        elseif sub == "hide" or sub == "close" then
            ZTGL.LootLedger:Hide()
            if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        elseif sub == "winners" or sub == "win" or sub == "winnersonly" then
            ZTGL.LootLedger:ToggleWinnersOnly()
        elseif sub == "pass" or sub == "passes" then
            ZTGL.LootLedger:ToggleShowPasses()
        elseif sub == "lock" or sub == "unlock" then
            ZTGL.LootLedger:ToggleLock()
        elseif sub == "clear" or sub == "reset" then
            ZTGL.LootLedger:ClearHistory()
        elseif sub == "log" or sub == "history" then
            ZTGL.LootLedger:ToggleLog()
        elseif sub == "autohide" or sub == "idle" then
            ZTGL.LootLedger:ToggleAutoHide()
        elseif sub == "quiet" or sub == "silence" then
            local ldb = ZTGL.LootLedger:GetDB()
            if ldb then
                ldb.quietAutoRollChat = not ldb.quietAutoRollChat
                Utils:Print("Silence Auto-Roll chat lines when Ledger is active: " .. (ldb.quietAutoRollChat and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
            end
        elseif sub == "test" or sub == "demo" then
            ZTGL.LootLedger:RunTestDemo()
            if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        else
            Utils:Print("LootLedger commands: /auto ledger [show|hide|log|winners|pass|lock|clear|autohide|quiet|test]")
        end
        return
    end

    if cmd == "log" or cmd == "lootlog" then
        if ZTGL.LootLedger then ZTGL.LootLedger:ToggleLog() end
        return
    end

    if cmd == "skin" then
        local valid = { auto = true, darkmode = true, ellesmere = true, elvui = true, blizzard = true }
        local target = rest:lower()
        if valid[target] then
            ZTGL.DB:GetCharDB().skinMode = target
            if ZTGL.Skinning then ZTGL.Skinning:ApplyActiveSkin(true) end
            Utils:Print("Skin mode set to |cffffd100" .. target .. "|r (active: " .. tostring(ZTGL.Skinning and ZTGL.Skinning.activeProvider) .. ").")
        else
            Utils:Print("Skin mode: " .. tostring(ZTGL.DB:GetCharDB().skinMode) .. " (active: " .. tostring(ZTGL.Skinning and ZTGL.Skinning.activeProvider) .. ").")
            Utils:Print("Usage: /auto skin <auto|darkmode|ellesmere|elvui|blizzard>")
        end
        return
    end

    if cmd == "test" or cmd == "status" then
        local stats = ZTGL.Importers and ZTGL.Importers.stats or {}
        local charDB = ZTGL.DB:GetCharDB()
        Utils:Print("=== ZipTrix GroupLoot Diagnostics ===")
        Utils:Print("  Active Profile:", ZTGL.DB:GetActiveProfileName(), "(" .. Utils:CountTable(ZTGL.DB:GetActiveRules()) .. " rules)")
        Utils:Print("  Modes: Master=" .. tostring(charDB.enabled) .. ", GroupLoot=" .. tostring(charDB.groupLootEnabled) .. ", AutoGreed=" .. tostring(charDB.autoGreedUnlisted) .. ", AutoBoP=" .. tostring(charDB.autoConfirmBoP) .. ", GargulChat=" .. tostring(charDB.gargulChatEnabled))
        Utils:Print("  Auto-Import DB:", tostring(charDB.autoImportEnabled),
            string.format("(Instances: %d, Bosses: %d, Items: %d)", stats.instances or 0, stats.bosses or 0, stats.items or 0))
        Utils:Print("  ForeverDungeonJournal:", (ZTGL.Importers and ZTGL.Importers.fdjImported) and ("Loaded (" .. (stats.fdjItems or 0) .. " items)") or "Not detected")
        Utils:Print("  AtlasLoot:", (ZTGL.Importers and ZTGL.Importers.atlasImported) and ("Loaded (" .. (stats.atlasItems or 0) .. " items)") or "Not detected")
        Utils:Print("  Gargul_ItemData:", (_G.Gargul_ItemData and _G.Gargul_ItemData._items) and "Loaded" or "Not detected")
        local gq = ZTGL.GearQuestSync
        if gq and gq:IsAvailable() then
            local rev, ver = gq:GetLiveVersion()
            Utils:Print("  GearQuestForever:", string.format("Loaded (v%s, rev %s)", tostring(ver or "?"), tostring(rev or "?")))
        else
            Utils:Print("  GearQuestForever: Not detected (using packaged presets rev " .. tostring(ZTGL.Presets and ZTGL.Presets.GQ_REVISION or "?") .. ")")
        end
        Utils:Print("  Active Skin Provider:", tostring(ZTGL.Skinning and ZTGL.Skinning.activeProvider), "(mode: " .. tostring(charDB.skinMode) .. ")")
        return
    end

    if cmd == "testraid" then
        if rest == "" then
            Utils:Print("Usage: /auto testraid <instance name | reset>")
            Utils:Print("  Examples: Hyjal Summit, Barrow Deeps, Onyxia's Lair, Blackwing Lair, Naxxramas")
            return
        end
        if rest:lower() == "reset" then
            ZTGL.playerInstance = nil
            Utils:Print("Simulated instance reset.")
        else
            ZTGL.playerInstance = rest
            Utils:Print("Simulating current instance: |cffffd100" .. rest .. "|r")
        end
        if ZTGL.Interface and ZTGL.MainFrame and ZTGL.MainFrame:IsShown() then
            ZTGL.Interface:RefreshEntries()
        end
        return
    end

    if cmd == "help" then
        ZTGL:PrintHelp()
        return
    end

    -- Fallback: open main window
    ZTGL:ToggleShow()
end
