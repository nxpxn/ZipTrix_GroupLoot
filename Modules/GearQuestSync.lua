local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- GearQuestForever Live Import & Sync Engine
-- ==========================================
-- Reads live GearQuestForever class catalogs (loading GearQuestForever_<CLASS>
-- on demand if needed), generates spec loot lists, and verifies/updates
-- existing profiles whenever GearQuestForever updates its data or weights.

local GQSync = {}
ZTGL.GearQuestSync = GQSync

local CLASS_TABLE_KEYS = {
    PALADIN = { picks = "paladinPicksPacked", facts = "itemFacts" },
    WARRIOR = { picks = "warriorPicksPacked", facts = "warriorItemFacts" },
    HUNTER  = { picks = "hunterPicksPacked",  facts = "hunterItemFacts" },
    DRUID   = { picks = "druidPicksPacked",   facts = "druidItemFacts" },
    SHAMAN  = { picks = "shamanPicksPacked",  facts = "shamanItemFacts" },
    ROGUE   = { picks = "roguePicksPacked",   facts = "rogueItemFacts" },
    PRIEST  = { picks = "priestPicksPacked",  facts = "priestItemFacts" },
    WARLOCK = { picks = "warlockPicksPacked", facts = "warlockItemFacts" },
    MAGE    = { picks = "magePicksPacked",    facts = "mageItemFacts" },
}

local DROP_SOURCES = {
    boss_drop = true,
    raid_trash = true,
    object_drop = true,
    rare_npc = true,
}

GQSync.MODES = {
    { id = "bis60",    label = "Level 60 BiS & Raid/Dungeon Drops" },
    { id = "level",    label = "Current Level Dungeon Drops" },
    { id = "allDrops", label = "All Level 55-60 Boss & Raid Drops" },
}

local function LoadAddOnCompat(name)
    if C_AddOns and C_AddOns.LoadAddOn then
        return C_AddOns.LoadAddOn(name)
    elseif _G.LoadAddOn then
        return _G.LoadAddOn(name)
    end
    return false
end

local function GetAddOnVersionCompat(name)
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        return C_AddOns.GetAddOnMetadata(name, "Version")
    elseif _G.GetAddOnMetadata then
        return _G.GetAddOnMetadata(name, "Version")
    end
    return nil
end

function GQSync:IsAvailable()
    return type(_G.GearQuest) == "table" and type(_G.GearQuest.Data) == "table"
end

function GQSync:GetLiveVersion()
    if not self:IsAvailable() then return nil, nil end
    local gq = _G.GearQuest
    local rev = gq.SCORING_WEIGHTS_REVISION or "unknown"
    local ver = GetAddOnVersionCompat("GearQuestForever") or "?"
    return rev, ver
end

function GQSync:GetModeLabel(modeId)
    for _, m in ipairs(self.MODES) do
        if m.id == modeId then return m.label end
    end
    return self.MODES[1].label
end

function GQSync:EnsureClassLoaded(classFile)
    if not self:IsAvailable() then
        return false, "GearQuestForever addon is not loaded."
    end
    classFile = tostring(classFile or ""):upper()
    local keys = CLASS_TABLE_KEYS[classFile]
    if not keys then
        return false, "Unsupported class: " .. classFile
    end

    local data = _G.GearQuest.Data
    if type(data[keys.picks]) == "table" and type(data[keys.facts]) == "table" then
        return true, data[keys.picks], data[keys.facts]
    end

    -- Load the LoadOnDemand class data module (e.g. GearQuestForever_MAGE)
    local addonName = "GearQuestForever_" .. classFile
    local ok = LoadAddOnCompat(addonName)
    if ok and type(data[keys.picks]) == "table" and type(data[keys.facts]) == "table" then
        return true, data[keys.picks], data[keys.facts]
    end

    return false, "Could not load " .. addonName .. " (is it installed and enabled?)."
end

--- Extracts loot rules for a Class + Spec + Mode directly from live GearQuestForever data.
--- Returns: rulesTable { [itemId] = 0|1 }, stats { total, ms, os, revision, addonVersion }, errMsg
function GQSync:ExtractSpecRules(classFile, specId, mode, factionOverride)
    local ok, packed, facts = self:EnsureClassLoaded(classFile)
    if not ok then
        return nil, nil, packed -- packed holds error message when ok == false
    end

    mode = mode or "bis60"
    local targetLevel = (mode == "level") and (UnitLevel("player") or 60) or 60
    local minQuality = (mode == "level") and 2 or 3
    local maxPerSlot = (mode == "allDrops") and 6 or 4
    local msCutoff = (mode == "allDrops") and 3 or 2

    -- Resolve target spec index in packed.specs
    local targetSpecIdx = nil
    for idx, sp in ipairs(packed.specs or {}) do
        if sp == specId then
            targetSpecIdx = idx
            break
        end
    end
    if not targetSpecIdx then
        return nil, nil, "Spec '" .. tostring(specId) .. "' not found in GearQuestForever for " .. tostring(classFile) .. "."
    end

    -- Precompute which extra indices carry origin == "guide"
    local guideExtras = {}
    for idx, extra in ipairs(packed.extras or {}) do
        if type(extra) == "table" and extra.origin == "guide" then
            guideExtras[idx] = true
        end
    end

    -- Pick faction row string(s)
    local faction = factionOverride or (UnitFactionGroup and UnitFactionGroup("player"))
    local rowStrings = {}
    if packed.rows then
        if faction and type(packed.rows[faction]) == "string" then
            table.insert(rowStrings, packed.rows[faction])
        else
            if type(packed.rows.Alliance) == "string" then table.insert(rowStrings, packed.rows.Alliance) end
            if type(packed.rows.Horde) == "string" then table.insert(rowStrings, packed.rows.Horde) end
        end
    end

    -- Scan rows: "itemId slotIdx lo hi rank specIdx score extraIdx\n"
    local bySlot = {}
    local pattern = "(%d+) (%d+) (%d+) (%d+) (%d+) (%d+) (%S+) (%d+)\n"
    for _, text in ipairs(rowStrings) do
        for itemStr, slotStr, loStr, hiStr, rankStr, specStr, scoreStr, extraStr in text:gmatch(pattern) do
            if tonumber(specStr) == targetSpecIdx then
                local lo = tonumber(loStr) or 0
                local hi = tonumber(hiStr) or 0
                local matchesLevel = false
                if mode == "allDrops" then
                    matchesLevel = (hi >= 55 and lo <= 60)
                else
                    matchesLevel = (lo <= targetLevel and hi >= targetLevel)
                end

                if matchesLevel then
                    local itemId = tonumber(itemStr)
                    local fact = itemId and facts[itemId]
                    if fact and DROP_SOURCES[fact.sourceType] and (fact.quality or 0) >= minQuality then
                        local slotIdx = tonumber(slotStr) or 0
                        local slotName = (packed.slots and packed.slots[slotIdx]) or tostring(slotIdx)
                        local rank = tonumber(rankStr) or 99
                        local score = tonumber(scoreStr) or 0
                        local extraIdx = tonumber(extraStr) or 0
                        local isGuide = guideExtras[extraIdx] == true

                        bySlot[slotName] = bySlot[slotName] or {}
                        table.insert(bySlot[slotName], {
                            itemId = itemId,
                            guidePrio = isGuide and 0 or 1,
                            rank = rank,
                            score = score,
                        })
                    end
                end
            end
        end
    end

    local rules = {}
    local msCount, osCount = 0, 0

    for _, items in pairs(bySlot) do
        table.sort(items, function(a, b)
            if a.guidePrio ~= b.guidePrio then return a.guidePrio < b.guidePrio end
            if a.rank ~= b.rank then return a.rank < b.rank end
            return a.score > b.score
        end)

        local seenSlot = {}
        local picked = 0
        for _, entry in ipairs(items) do
            if not seenSlot[entry.itemId] then
                seenSlot[entry.itemId] = true
                picked = picked + 1
                if picked <= maxPerSlot or entry.guidePrio == 0 then
                    local isMS = (entry.guidePrio == 0) or (picked <= msCutoff)
                    local desiredRule = isMS and Utils.ROLL.MS or Utils.ROLL.OS
                    local prev = rules[entry.itemId]
                    if prev == nil then
                        rules[entry.itemId] = desiredRule
                    elseif desiredRule == Utils.ROLL.MS and prev ~= Utils.ROLL.MS then
                        rules[entry.itemId] = Utils.ROLL.MS
                    end
                end
            end
        end
    end

    for _, rv in pairs(rules) do
        if rv == Utils.ROLL.MS then msCount = msCount + 1
        elseif rv == Utils.ROLL.OS then osCount = osCount + 1 end
    end

    local rev, ver = self:GetLiveVersion()
    return rules, {
        total = msCount + osCount,
        ms = msCount,
        os = osCount,
        revision = rev,
        addonVersion = ver,
        targetLevel = targetLevel,
    }
end

--- Verifies a saved profile against live GearQuestForever data (non-mutating check).
function GQSync:VerifyProfile(profileName)
    local prof = profileName and ZTGL.DB:GetProfile(profileName) or ZTGL.DB:GetActiveProfile()
    if not prof then
        return { status = "error", message = "Profile not found." }
    end

    local meta = prof.sourceMeta
    if not meta or meta.provider ~= "GearQuestForever" or not meta.specId then
        return {
            status = "not_linked",
            profileName = prof.name,
            message = "Profile '" .. prof.name .. "' is a custom profile (not linked to a GearQuestForever spec).",
        }
    end

    if not self:IsAvailable() then
        return {
            status = "gq_missing",
            profileName = prof.name,
            savedRevision = meta.revision,
            message = "GearQuestForever addon is not loaded; cannot verify live updates.",
        }
    end

    local liveRules, stats, err = self:ExtractSpecRules(meta.classTag or prof.classTag, meta.specId, meta.mode or "bis60")
    if not liveRules then
        return {
            status = "class_missing",
            profileName = prof.name,
            message = err or "Failed to load GearQuestForever class data.",
        }
    end

    local curRules = prof.rules or {}
    local addedIds = {}
    local changedIds = {}
    local removedIds = {}

    for itemId, liveRule in pairs(liveRules) do
        local cur = curRules[itemId]
        if cur == nil then
            table.insert(addedIds, itemId)
        elseif cur ~= liveRule and cur ~= Utils.ROLL.PASS then
            table.insert(changedIds, itemId)
        end
    end

    for itemId in pairs(curRules) do
        if liveRules[itemId] == nil then
            table.insert(removedIds, itemId)
        end
    end

    local revChanged = (meta.revision ~= stats.revision)
    local hasDiff = (#addedIds > 0) or (#changedIds > 0) or revChanged

    return {
        status = hasDiff and "outdated" or "up_to_date",
        profileName = prof.name,
        classTag = meta.classTag or prof.classTag,
        specId = meta.specId,
        mode = meta.mode or "bis60",
        savedRevision = meta.revision,
        liveRevision = stats.revision,
        liveVersion = stats.addonVersion,
        liveCount = stats.total,
        addedIds = addedIds,
        changedIds = changedIds,
        removedIds = removedIds,
        liveRules = liveRules,
        revChanged = revChanged,
    }
end

--- Syncs/updates a GearQuest-linked profile with the current live GearQuestForever data.
--- Preserves PASS rules (items you already won) and custom manually added items by default.
function GQSync:UpdateProfile(profileName, options)
    options = options or {}
    local preservePass = (options.preservePass ~= false)
    local pruneRemoved = (options.pruneRemoved == true)

    local report = self:VerifyProfile(profileName)
    if report.status ~= "outdated" and report.status ~= "up_to_date" then
        if not options.silent then
            Utils:Print("|cffffaa00GearQuest Update:|r " .. tostring(report.message))
        end
        return false, report
    end

    local prof = ZTGL.DB:GetProfile(report.profileName)
    prof.rules = prof.rules or {}

    local addedCount, updatedCount, prunedCount = 0, 0, 0
    for itemId, liveRule in pairs(report.liveRules) do
        local existing = prof.rules[itemId]
        if existing == nil then
            prof.rules[itemId] = liveRule
            addedCount = addedCount + 1
        elseif existing ~= liveRule then
            if not (preservePass and existing == Utils.ROLL.PASS) then
                prof.rules[itemId] = liveRule
                updatedCount = updatedCount + 1
            end
        end
    end

    if pruneRemoved then
        for _, itemId in ipairs(report.removedIds) do
            if prof.rules[itemId] ~= nil then
                prof.rules[itemId] = nil
                prunedCount = prunedCount + 1
            end
        end
    end

    prof.sourceMeta.revision = report.liveRevision
    prof.sourceMeta.addonVersion = report.liveVersion
    prof.sourceMeta.lastSynced = time and time() or 0

    if not options.silent then
        if addedCount == 0 and updatedCount == 0 and prunedCount == 0 then
            Utils:Print(string.format("|cff00ff00Up to Date:|r |cffffd100%s|r matches GearQuestForever v%s (rev %s, %d items).",
                prof.name, tostring(report.liveVersion or "?"), tostring(report.liveRevision or "?"), report.liveCount or 0))
        else
            Utils:Print(string.format("|cff00ff00Updated|r |cffffd100%s|r from GearQuestForever v%s: +%d added, %d rank-updated%s (PASSes preserved).",
                prof.name, tostring(report.liveVersion or "?"), addedCount, updatedCount,
                prunedCount > 0 and (", -" .. prunedCount .. " pruned") or ""))
        end
    end

    if ZTGL.Interface and ZTGL.Interface:IsInitialized() then
        ZTGL.Interface:RebuildAllEntries()
    end

    report.appliedAdded = addedCount
    report.appliedUpdated = updatedCount
    report.appliedPruned = prunedCount
    return true, report
end

--- Updates ALL profiles that are linked to GearQuestForever.
function GQSync:UpdateAllLinkedProfiles()
    if not self:IsAvailable() then
        Utils:Print("|cffffaa00GearQuest Update:|r GearQuestForever is not loaded.")
        return 0, 0
    end

    local checked, changed = 0, 0
    local names = ZTGL.DB:GetProfileNames(false)
    for _, name in ipairs(names) do
        local prof = ZTGL.DB:GetProfile(name)
        if prof and prof.sourceMeta and prof.sourceMeta.provider == "GearQuestForever" then
            checked = checked + 1
            local ok, rep = self:UpdateProfile(name, { silent = true })
            if ok and rep and ((rep.appliedAdded or 0) > 0 or (rep.appliedUpdated or 0) > 0) then
                changed = changed + 1
            end
        end
    end

    if checked == 0 then
        Utils:Print("No GearQuestForever-linked profiles found yet. Use |cffffd100Presets / GQ|r to import a spec list!")
    else
        local rev, ver = self:GetLiveVersion()
        Utils:Print(string.format("Verified |cffffd100%d|r GearQuest profile(s) against GearQuestForever v%s (rev %s): |cff00ff00%d updated|r.",
            checked, tostring(ver or "?"), tostring(rev or "?"), changed))
    end
    return checked, changed
end
