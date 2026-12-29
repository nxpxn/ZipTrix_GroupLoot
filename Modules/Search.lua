local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- Search Engine (Item ID, Item Link, Item Name & Dungeon/Section Filter)
-- ==========================================
-- Supports:
--   - Direct Item ID (e.g. "19379")
--   - Shift-clicked / pasted Item Link
--   - Dungeon / Raid / Section filtering (e.g. "spire" -> "Blackrock Spire", "custom" -> "Custom / Other", "mc" -> "Molten Core")
--   - Fast name search across:
--       1. Active Profile rules
--       2. ForeverDungeonJournal instant name index (Warcraft Forever Raids & Dungeons)
--       3. Built-in Classic Raid DB + AtlasLoot (via client item cache)
--       4. Gargul_ItemData (if installed & populated)
--   - Respects Auto-Import vs Manual-Only setting!

local Search = {
    lastSearchTime = 0,
    throttleTimer = nil,
    searchToken = 0,
    isFiltered = false,
}
ZTGL.Search = Search

local MAX_NAME_RESULTS = 40

-- Common WoW raid/dungeon abbreviations (matched when query equals the alias)
local DUNGEON_ALIASES = {
    mc     = "molten core",
    bwl    = "blackwing lair",
    zg     = "zul'gurub",
    aq20   = "ruins of ahn'qiraj",
    aq40   = "temple of ahn'qiraj",
    aq     = "ahn'qiraj",
    naxx   = "naxxramas",
    ony    = "onyxia",
    ubrs   = "blackrock spire",
    lbrs   = "blackrock spire",
    brs    = "blackrock spire",
    brd    = "blackrock depths",
    dm     = "dire maul",
    strat  = "stratholme",
    scholo = "scholomance",
    sfk    = "shadowfang keep",
    sm     = "scarlet monastery",
    zf     = "zul'farrak",
    st     = "sunken temple",
    wc     = "wailing caverns",
    bfd    = "blackfathom deeps",
    rfk    = "razorfen kraul",
    rfd    = "razorfen downs",
    uld    = "uldaman",
    mara   = "maraudon",
    gnomer = "gnomeregan",
}

local function GetValidSearchText()
    if not (ZTGL.Interface and ZTGL.Interface.inputBox) then return "" end
    return Utils:Trim(ZTGL.Interface.inputBox:GetText() or "")
end

local function GetItemSectionHeaderLower(itemId)
    if ZTGL.Interface and ZTGL.Interface.entries and ZTGL.Interface.entries[itemId] then
        local h = ZTGL.Interface.entries[itemId].raidHeader
        if h and h ~= "" then
            return h:lower()
        end
    end
    local src = ZTGL.Importers and ZTGL.Importers:GetItemSources(itemId)
    if src and src.raids and #src.raids > 0 then
        return table.concat(src.raids, ", "):lower()
    end
    return "custom / other"
end

local function AsyncSearchByItemId(itemId, token)
    Utils:GetItemInfoAsync(itemId, function(itemName, itemLink, itemRarity, itemIcon)
        if token ~= Search.searchToken then return end
        if itemLink then
            local results = {}
            results[itemId] = {
                id = itemId,
                name = itemName,
                link = itemLink,
                rarity = itemRarity or 1,
                icon = itemIcon,
                rule = ZTGL.DB:GetRule(itemId) or Utils.ROLL.SEARCH,
            }
            if ZTGL.Interface then
                ZTGL.Interface:RefreshWithItems(results)
                if ZTGL.Interface.addButton then
                    ZTGL.Interface.addButton:Enable()
                end
            end
        else
            Utils:Debug("SearchByItemId not found:", itemId)
        end
    end)
end

local function SearchByName(queryLower, token)
    local activeRules = ZTGL.DB:GetActiveRules()
    local sectionQuery = DUNGEON_ALIASES[queryLower] or queryLower
    local isExplicitAlias = DUNGEON_ALIASES[queryLower] ~= nil

    local candidateIds = {}
    local candidateOrder = {}

    -- 1. Check if query matches any dungeon / raid / custom section in the active profile.
    --    When it does, filter out everything else so only matching section(s) are shown (uncapped).
    local sectionMatched = false
    for itemId in pairs(activeRules) do
        local headerLower = GetItemSectionHeaderLower(itemId)
        if headerLower:find(sectionQuery, 1, true) then
            sectionMatched = true
            if not candidateIds[itemId] then
                candidateIds[itemId] = true
                table.insert(candidateOrder, itemId)
            end
        end
    end

    -- 2. If no active profile section matched, fall back to item-name search & catalog dungeon browsing
    if not sectionMatched then
        local function AddCandidate(itemId, ignoreCap)
            if not itemId or candidateIds[itemId] then return end
            if not ignoreCap and #candidateOrder >= MAX_NAME_RESULTS then return end
            candidateIds[itemId] = true
            table.insert(candidateOrder, itemId)
        end

        local function AddCatalogInstanceMatches()
            if not (ZTGL.Importers and ZTGL.Importers.catalog) then return end
            for instanceName, bosses in pairs(ZTGL.Importers.catalog) do
                if #candidateOrder >= MAX_NAME_RESULTS then break end
                if type(instanceName) == "string" and instanceName:lower():find(sectionQuery, 1, true) then
                    for _, itemList in pairs(bosses) do
                        if #candidateOrder >= MAX_NAME_RESULTS then break end
                        for _, itemId in ipairs(itemList) do
                            if #candidateOrder >= MAX_NAME_RESULTS then break end
                            AddCandidate(itemId, false)
                        end
                    end
                end
            end
        end

        local charDB = ZTGL.DB:GetCharDB()
        local autoImportOn = charDB and charDB.autoImportEnabled ~= false and ZTGL.Importers

        -- 2a. Explicit dungeon alias with no active rules in that dungeon -> browse catalog instance directly
        if isExplicitAlias and autoImportOn then
            AddCatalogInstanceMatches()
        end

        if #candidateOrder == 0 then
            -- 2b. Search active profile items by item name (uncapped)
            for itemId in pairs(activeRules) do
                local name = ZTGL.Importers and ZTGL.Importers.itemNames[itemId]
                if not name then
                    name = Utils.GetItemInfo(itemId)
                end
                if name and name:lower():find(queryLower, 1, true) then
                    AddCandidate(itemId, true)
                end
            end

            -- 2c. Search Auto-Imported catalog (ForeverDungeonJournal + Classic Raids + AtlasLoot)
            if autoImportOn then
                -- Instant pre-indexed names (ForeverDungeonJournal raids & dungeons)
                for itemId, cachedName in pairs(ZTGL.Importers.itemNames) do
                    if #candidateOrder >= MAX_NAME_RESULTS then break end
                    if cachedName:lower():find(queryLower, 1, true) then
                        AddCandidate(itemId, false)
                    end
                end

                -- Remaining catalog items (Classic Raids & AtlasLoot via client item cache)
                if #candidateOrder < MAX_NAME_RESULTS then
                    for itemId in pairs(ZTGL.Importers.itemSources) do
                        if #candidateOrder >= MAX_NAME_RESULTS then break end
                        if not candidateIds[itemId] then
                            local cachedName = Utils.GetItemInfo(itemId)
                            if cachedName then
                                ZTGL.Importers.itemNames[itemId] = cachedName
                                if cachedName:lower():find(queryLower, 1, true) then
                                    AddCandidate(itemId, false)
                                end
                            end
                        end
                    end
                end

                -- Optional Gargul_ItemData fallback if installed and loaded
                if #candidateOrder < MAX_NAME_RESULTS and _G.Gargul_ItemData and type(_G.Gargul_ItemData._items) == "table" then
                    for itemId, gName in pairs(_G.Gargul_ItemData._items) do
                        if #candidateOrder >= MAX_NAME_RESULTS then break end
                        if type(gName) == "string" and gName:lower():find(queryLower, 1, true) then
                            AddCandidate(itemId, false)
                        end
                    end
                end

                -- Catalog dungeon/raid browsing fallback when active profile didn't have items from that instance
                if #candidateOrder < MAX_NAME_RESULTS then
                    AddCatalogInstanceMatches()
                end
            end
        end
    end

    if #candidateOrder == 0 then
        if ZTGL.Interface then
            ZTGL.Interface:RefreshWithItems({})
        end
        return
    end

    local results = {}
    local pending = #candidateOrder
    for _, itemId in ipairs(candidateOrder) do
        Utils:GetItemInfoAsync(itemId, function(itemName, itemLink, itemRarity, itemIcon)
            if token ~= Search.searchToken then return end
            if itemLink then
                results[itemId] = {
                    id = itemId,
                    name = itemName,
                    link = itemLink,
                    rarity = itemRarity or 1,
                    icon = itemIcon,
                    rule = ZTGL.DB:GetRule(itemId) or Utils.ROLL.SEARCH,
                }
            end
            pending = pending - 1
            if pending <= 0 and ZTGL.Interface then
                ZTGL.Interface:RefreshWithItems(results)
            end
        end)
    end
end

function Search:Perform(rawText)
    self.searchToken = self.searchToken + 1
    self.isFiltered = true
    local token = self.searchToken

    if ZTGL.Interface then
        ZTGL.Interface:ClearSearchCollapsed()
    end

    local itemId = Utils:GetItemIdFromLink(rawText)
    if itemId then
        if ZTGL.Interface and ZTGL.Interface.addButton then
            ZTGL.Interface.addButton:Enable()
        end
        AsyncSearchByItemId(itemId, token)
    else
        if ZTGL.Interface and ZTGL.Interface.addButton then
            ZTGL.Interface.addButton:Disable()
        end
        SearchByName(rawText:lower(), token)
    end
end

function Search:Execute()
    local rawText = GetValidSearchText()

    if self.throttleTimer then
        self.throttleTimer:Cancel()
        self.throttleTimer = nil
    end

    if #rawText == 0 then
        self.searchToken = self.searchToken + 1
        self.isFiltered = false
        if ZTGL.Interface then
            if ZTGL.Interface.addButton then ZTGL.Interface.addButton:Disable() end
            ZTGL.Interface:ClearSearchCollapsed()
            ZTGL.Interface:RefreshEntries()
        end
        return
    end

    -- Immediate lookup if it's an item link or numeric item ID
    local itemId = Utils:GetItemIdFromLink(rawText)
    if itemId then
        self:Perform(rawText)
        return
    end

    local lower = rawText:lower()
    -- Name/dungeon search requires at least 3 characters (or a known 2-char dungeon alias like "mc", "zg", "dm")
    if #rawText < 3 and not DUNGEON_ALIASES[lower] then
        if ZTGL.Interface and ZTGL.Interface.addButton then
            ZTGL.Interface.addButton:Disable()
        end
        if self.isFiltered then
            self.isFiltered = false
            self.searchToken = self.searchToken + 1
            if ZTGL.Interface then
                ZTGL.Interface:ClearSearchCollapsed()
                ZTGL.Interface:RefreshEntries()
            end
        end
        return
    end

    -- Light debounce (0.25s) so typing is snappy without hammering GetItemInfo
    self.throttleTimer = C_Timer.NewTimer(0.25, function()
        self.throttleTimer = nil
        local latest = GetValidSearchText()
        if #latest >= 3 or DUNGEON_ALIASES[latest:lower()] then
            self:Perform(latest)
        end
    end)
end
