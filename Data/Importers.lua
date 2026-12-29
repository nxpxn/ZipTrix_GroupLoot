local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- Loot Database & Auto-Importers
-- ==========================================
-- Combines:
--   1. ForeverDungeonJournal (Warcraft Forever Raids & Dungeons, instant name index!)
--   2. Built-in Classic Raid Database (Data\ClassicItems.lua)
--   3. AtlasLootClassic (optional, if loaded)
--   4. Gargul_ItemData (optional search fallback, if loaded)
--
-- Respects charDB.autoImportEnabled: when disabled, runs in lightweight Manual-Only
-- mode (item ID / shift-click / drag-and-drop only) while still letting you keep rules.

local Importers = {
    catalog = {},        -- [instanceName][bossName] = { itemId, ... }
    itemSources = {},    -- [itemId] = { raids = { ... }, bosses = { ... } }
    itemNames = {},      -- [itemId] = itemName (instant pre-cached names from FDJ)
    fdjImported = false,
    atlasImported = false,
    stats = {
        instances = 0,
        bosses = 0,
        items = 0,
        fdjItems = 0,
        atlasItems = 0,
    },
}
ZTGL.Importers = Importers

-- Priority order for raid/dungeon grouping in the UI (Warcraft Forever raids at top!)
Importers.DEFAULT_PRIORITY_ORDER = {
    -- Warcraft Forever Raids
    "Hyjal Summit",
    "Barrow Deeps",
    "Onyxia's Lair",
    -- Classic Raids
    "Naxxramas",
    "Temple of Ahn'Qiraj",
    "Ruins of Ahn'Qiraj",
    "Ahn'Qiraj Formulas",
    "Nightmare Grove",
    "Blackwing Lair",
    "Zul'Gurub",
    "Molten Core",
    "Onyxia",
    "World Bosses",
    -- Warcraft Forever Dungeons
    "Shaper's Terrace",
    "Blackmaw Hold",
    "Alcaz Prison",
    "Krol'dok Stronghold",
    "City of Dalaran",
    "Excavation Site: Wetlands",
    "Hall of Thanes",
    -- Fallback
    "Custom / Other",
    "Unknown",
}

-- Map GetInstanceInfo() zone names to catalog keys
Importers.INSTANCE_ALIASES = {
    ["Onyxia's Lair"] = "Onyxia's Lair",
    ["Onyxia"] = "Onyxia's Lair",
    ["Ahn'Qiraj"] = "Temple of Ahn'Qiraj",
    ["Ahn'Qiraj Temple"] = "Temple of Ahn'Qiraj",
    ["Ruins of Ahn'Qiraj"] = "Ruins of Ahn'Qiraj",
    ["Mount Hyjal"] = "Hyjal Summit",
    ["The Battle for Mount Hyjal"] = "Hyjal Summit",
}

local function AddUnique(list, val)
    for _, existing in ipairs(list) do
        if existing == val then return false end
    end
    table.insert(list, val)
    return true
end

function Importers:RegisterItem(instanceName, bossName, itemId, optionalName)
    itemId = tonumber(itemId)
    if not itemId or itemId <= 0 or not instanceName or not bossName then return false end

    self.catalog[instanceName] = self.catalog[instanceName] or {}
    self.catalog[instanceName][bossName] = self.catalog[instanceName][bossName] or {}

    local bossList = self.catalog[instanceName][bossName]
    local added = AddUnique(bossList, itemId)

    local src = self.itemSources[itemId]
    if not src then
        src = { raids = {}, bosses = {} }
        self.itemSources[itemId] = src
    end
    AddUnique(src.raids, instanceName)
    AddUnique(src.bosses, bossName)

    if optionalName and optionalName ~= "" and not self.itemNames[itemId] then
        self.itemNames[itemId] = optionalName
    end

    return added
end

function Importers:GetItemSources(itemId)
    itemId = tonumber(itemId)
    if not itemId then return nil end
    return self.itemSources[itemId]
end

function Importers:GetCatalog()
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if charDB and charDB.autoImportEnabled == false then
        return {}
    end
    return self.catalog
end

function Importers:RebuildStats()
    local instances, bosses, uniqueItems = 0, 0, 0
    for _, bossMap in pairs(self.catalog) do
        instances = instances + 1
        for _ in pairs(bossMap) do
            bosses = bosses + 1
        end
    end
    for _ in pairs(self.itemSources) do
        uniqueItems = uniqueItems + 1
    end
    self.stats.instances = instances
    self.stats.bosses = bosses
    self.stats.items = uniqueItems
end

-- 1. Built-in Classic Raid Database
function Importers:LoadBuiltInClassic()
    if not (ZTGL.Items and ZTGL.Items.Classic) then return 0 end
    local count = 0
    for raidName, bosses in pairs(ZTGL.Items.Classic) do
        -- Normalize Onyxia -> Onyxia's Lair so it merges cleanly with ForeverDungeonJournal
        local normalizedRaid = (raidName == "Onyxia") and "Onyxia's Lair" or raidName
        for bossName, itemIds in pairs(bosses) do
            for _, itemId in ipairs(itemIds) do
                if self:RegisterItem(normalizedRaid, bossName, itemId) then
                    count = count + 1
                end
            end
        end
    end
    self:RebuildStats()
    return count
end

-- 2. ForeverDungeonJournal Auto-Importer (Warcraft Forever Raids & Dungeons)
local fdjAttempts = 0
function Importers:ImportForeverDungeonJournal()
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if charDB and charDB.autoImportEnabled == false then return end

    local FDJ = _G.ForeverDungeonJournal_NS
    if FDJ and type(FDJ.DB) == "table" and next(FDJ.DB) then
        local addedCount = 0
        for instanceName, instData in pairs(FDJ.DB) do
            if type(instData) == "table" and type(instData.bosses) == "table" then
                for _, bossData in ipairs(instData.bosses) do
                    if type(bossData) == "table" and bossData.name and type(bossData.loot) == "table" then
                        for _, lootEntry in ipairs(bossData.loot) do
                            if type(lootEntry) == "table" then
                                local itemId = tonumber(lootEntry[1])
                                local itemName = type(lootEntry[2]) == "string" and lootEntry[2] or nil
                                if itemId and itemId > 0 then
                                    if self:RegisterItem(instanceName, bossData.name, itemId, itemName) then
                                        addedCount = addedCount + 1
                                    elseif itemName and not self.itemNames[itemId] then
                                        self.itemNames[itemId] = itemName
                                    end
                                end
                            elseif type(lootEntry) == "number" then
                                if self:RegisterItem(instanceName, bossData.name, lootEntry) then
                                    addedCount = addedCount + 1
                                end
                            end
                        end
                    end
                end
            end
        end
        self.fdjImported = true
        self.stats.fdjItems = addedCount
        self:RebuildStats()
        Utils:Debug("Imported ForeverDungeonJournal:", addedCount, "new item mappings; total unique:", self.stats.items)
        if ZTGL.Interface and ZTGL.Interface:IsInitialized() and ZTGL.MainFrame and ZTGL.MainFrame:IsShown() then
            ZTGL.Interface:RebuildAllEntries()
        end
    else
        fdjAttempts = fdjAttempts + 1
        if fdjAttempts < 6 then
            C_Timer.After(1.5, function()
                Importers:ImportForeverDungeonJournal()
            end)
        end
    end
end

-- 3. AtlasLoot Optional Importer
local ATLAS_RAID_MAP = {
    Naxxramas = "Naxxramas",
    TheTempleofAhnQiraj = "Temple of Ahn'Qiraj",
    TheRuinsofAhnQiraj = "Ruins of Ahn'Qiraj",
    NightmareGrove = "Nightmare Grove",
    BlackwingLair = "Blackwing Lair",
    ["Zul'Gurub"] = "Zul'Gurub",
    MoltenCore = "Molten Core",
    Onyxia = "Onyxia's Lair",
    WorldBosses = "World Bosses",
}

local atlasAttempts = 0
function Importers:ImportAtlasLoot()
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if charDB and charDB.autoImportEnabled == false then return end

    local ready = _G.AtlasLoot and _G.AtlasLoot.ItemDB and _G.AtlasLoot.ItemDB.Storage and _G.AtlasLoot.ItemDB.Storage.AtlasLootClassic_DungeonsAndRaids
    if ready then
        local added = 0
        for atlasKey, raidData in pairs(_G.AtlasLoot.ItemDB.Storage.AtlasLootClassic_DungeonsAndRaids) do
            local raidName = ATLAS_RAID_MAP[atlasKey]
            if raidName and type(raidData) == "table" and type(raidData.items) == "table" then
                for _, bossData in pairs(raidData.items) do
                    if type(bossData) == "table" and bossData.name and bossData.name ~= "Tier 2 Tokens" then
                        for diffKey, lootTable in pairs(bossData) do
                            if type(diffKey) == "number" and type(lootTable) == "table" then
                                for _, itemEntry in pairs(lootTable) do
                                    if type(itemEntry) == "table" and type(itemEntry[2]) == "number" then
                                        if self:RegisterItem(raidName, bossData.name, itemEntry[2]) then
                                            added = added + 1
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        self.atlasImported = true
        self.stats.atlasItems = added
        self:RebuildStats()
        Utils:Debug("Imported AtlasLoot:", added, "new items.")
    else
        atlasAttempts = atlasAttempts + 1
        if atlasAttempts < 4 then
            C_Timer.After(1.5, function()
                Importers:ImportAtlasLoot()
            end)
        end
    end
end

function Importers:Initialize()
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if charDB and charDB.autoImportEnabled == false then
        Utils:Debug("Auto-import disabled (Manual-only mode).")
        return
    end
    self:LoadBuiltInClassic()
    self:ImportForeverDungeonJournal()
    self:ImportAtlasLoot()
end

function Importers:Reinitialize()
    wipe(self.catalog)
    wipe(self.itemSources)
    wipe(self.itemNames)
    self.fdjImported = false
    self.atlasImported = false
    fdjAttempts = 0
    atlasAttempts = 0
    self:Initialize()
end
