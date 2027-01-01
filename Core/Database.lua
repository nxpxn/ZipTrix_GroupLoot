local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

local DB = {}
ZTGL.DB = DB

local CHAR_DEFAULTS = {
    enabled = true,
    groupLootEnabled = true,
    gargulChatEnabled = true,
    autoGreedUnlisted = false,
    autoConfirmBoP = false,
    autoPassOnWin = true,
    classSafetyWarn = true,
    classSafetyBlockRoll = true,
    autoImportEnabled = true,
    rollDelay = 0.8,
    skinMode = "auto", -- "auto", "blizzard", "darkmode", "ellesmere", "elvui"
    minimap = {
        hide = false,
        minimapPos = 125,
    },
    width = 450,
    height = 450,
    bankItems = {},
    collapsedSections = {},
    ledger = {
        enabled = true,
        visible = false,
        winnersOnly = false,
        showPasses = false,
        autoHideIdle = false,
        idleTimeout = 45,
        locked = false,
        quietAutoRollChat = true,
        maxItems = 50,
        width = 320,
        height = 260,
        point = "RIGHT",
        relPoint = "RIGHT",
        x = -40,
        y = 0,
        history = {},
    },
    ledgerLog = {
        retentionDays = 90,
        maxEntries = 500,
        width = 430,
        height = 380,
        entries = {},
    },
}

local function CopyDefaults(dst, src)
    for k, v in pairs(src) do
        if dst[k] == nil then
            if type(v) == "table" then
                dst[k] = {}
                CopyDefaults(dst[k], v)
            else
                dst[k] = v
            end
        elseif type(v) == "table" and type(dst[k]) == "table" then
            CopyDefaults(dst[k], v)
        end
    end
end

local function NormalizeProfileRules(rules)
    if type(rules) ~= "table" then return {} end
    local clean = {}
    for k, v in pairs(rules) do
        local id = tonumber(k)
        local rv = Utils:GetRuleValue(v)
        if id and id > 0 and rv and rv ~= Utils.ROLL.SEARCH then
            clean[id] = rv
        end
    end
    return clean
end

function DB:Initialize()
    ZipTrixGroupLootGlobalDB = ZipTrixGroupLootGlobalDB or {}
    ZipTrixGroupLootGlobalDB.profiles = ZipTrixGroupLootGlobalDB.profiles or {}
    ZipTrixGroupLootGlobalDB.version = ZTGL.VERSION

    ZipTrixGroupLootDB = ZipTrixGroupLootDB or {}
    CopyDefaults(ZipTrixGroupLootDB, CHAR_DEFAULTS)

    local playerName = UnitName("player") or "Character"
    local className, classFile = Utils:GetPlayerClassInfo()
    ZipTrixGroupLootDB.playerClass = className
    ZipTrixGroupLootDB.playerClassFile = classFile

    -- Normalize any existing profiles loaded from SavedVariables (numeric keys sometimes deserialize cleanly, guard anyway)
    for profName, prof in pairs(ZipTrixGroupLootGlobalDB.profiles) do
        if type(prof) == "table" then
            prof.name = prof.name or profName
            prof.classTag = prof.classTag or "ANY"
            prof.rules = NormalizeProfileRules(prof.rules)
        end
    end

    -- Ensure this character has an active profile (defaulting to a class-specific per-character profile)
    local defaultProfileName = string.format("%s (%s)", playerName, className)
    if not ZipTrixGroupLootDB.activeProfile or not ZipTrixGroupLootGlobalDB.profiles[ZipTrixGroupLootDB.activeProfile] then
        if not ZipTrixGroupLootGlobalDB.profiles[defaultProfileName] then
            ZipTrixGroupLootGlobalDB.profiles[defaultProfileName] = {
                name = defaultProfileName,
                classTag = classFile,
                description = "Default profile for " .. playerName,
                rules = {},
            }
        end
        ZipTrixGroupLootDB.activeProfile = defaultProfileName
    end

    -- Legacy single-character rule migration if someone ever copies old rules into ZipTrixGroupLootDB.rules
    if type(ZipTrixGroupLootDB.rules) == "table" and next(ZipTrixGroupLootDB.rules) then
        local active = self:GetActiveProfile()
        for k, v in pairs(ZipTrixGroupLootDB.rules) do
            local id = tonumber(k)
            local rv = Utils:GetRuleValue(v)
            if id and rv and rv ~= Utils.ROLL.SEARCH and active.rules[id] == nil then
                active.rules[id] = rv
            end
        end
        ZipTrixGroupLootDB.rules = nil
    end
end

function DB:GetCharDB()
    return ZipTrixGroupLootDB
end

function DB:GetGlobalDB()
    return ZipTrixGroupLootGlobalDB
end

-- ==========================================
-- Profile / Custom List Management
-- ==========================================
function DB:GetActiveProfileName()
    return ZipTrixGroupLootDB and ZipTrixGroupLootDB.activeProfile
end

function DB:GetActiveProfile()
    if not ZipTrixGroupLootGlobalDB or not ZipTrixGroupLootDB then return nil end
    local name = ZipTrixGroupLootDB.activeProfile
    local prof = name and ZipTrixGroupLootGlobalDB.profiles[name]
    if not prof then
        local playerName = UnitName("player") or "Character"
        local className, classFile = Utils:GetPlayerClassInfo()
        name = string.format("%s (%s)", playerName, className)
        prof = {
            name = name,
            classTag = classFile,
            description = "Default profile",
            rules = {},
        }
        ZipTrixGroupLootGlobalDB.profiles[name] = prof
        ZipTrixGroupLootDB.activeProfile = name
    end
    prof.rules = prof.rules or {}
    return prof
end

function DB:GetActiveRules()
    local prof = self:GetActiveProfile()
    return prof and prof.rules or {}
end

function DB:GetRule(itemId)
    itemId = tonumber(itemId)
    if not itemId then return nil end
    local rules = self:GetActiveRules()
    return rules[itemId]
end

function DB:SetRule(itemId, ruleVal)
    itemId = tonumber(itemId)
    if not itemId then return end
    local rules = self:GetActiveRules()
    rules[itemId] = ruleVal
end

function DB:GetProfileNames(sortByPlayerClass)
    local names = {}
    if not ZipTrixGroupLootGlobalDB or not ZipTrixGroupLootGlobalDB.profiles then return names end
    for name in pairs(ZipTrixGroupLootGlobalDB.profiles) do
        table.insert(names, name)
    end
    local _, playerClassFile = Utils:GetPlayerClassInfo()
    table.sort(names, function(a, b)
        if sortByPlayerClass then
            local pa = ZipTrixGroupLootGlobalDB.profiles[a]
            local pb = ZipTrixGroupLootGlobalDB.profiles[b]
            local aMatch = pa and (pa.classTag == playerClassFile)
            local bMatch = pb and (pb.classTag == playerClassFile)
            if aMatch ~= bMatch then return aMatch end
            local aAny = pa and (pa.classTag == "ANY")
            local bAny = pb and (pb.classTag == "ANY")
            if aAny ~= bAny then return aAny end
        end
        return a:lower() < b:lower()
    end)
    return names
end

function DB:GetProfile(name)
    if not name or not ZipTrixGroupLootGlobalDB or not ZipTrixGroupLootGlobalDB.profiles then return nil end
    return ZipTrixGroupLootGlobalDB.profiles[name]
end

function DB:IsProfileClassMismatch(profile)
    profile = profile or self:GetActiveProfile()
    if not profile then return false end
    local tag = profile.classTag
    if not tag or tag == "ANY" then return false end
    local _, playerClassFile = Utils:GetPlayerClassInfo()
    return tag ~= playerClassFile
end

function DB:SetActiveProfile(name)
    local prof = self:GetProfile(name)
    if not prof then
        return false, "Profile not found: " .. tostring(name)
    end
    ZipTrixGroupLootDB.activeProfile = name
    if self:IsProfileClassMismatch(prof) then
        Utils:Print(string.format("|cffffaa00Warning:|r Switched to profile |cffffd100%s|r (tagged for |cff%s%s|r). Class safety will guard incompatible Need rolls.",
            name, Utils:GetClassColorHex(prof.classTag), Utils:GetClassLabel(prof.classTag)))
    else
        Utils:Print("Active profile switched to |cffffd100" .. name .. "|r.")
    end
    return true
end

function DB:CreateProfile(name, classTag, initialRules, description, sourceMeta)
    name = Utils:Trim(name or "")
    if name == "" then
        return false, "Profile name cannot be empty."
    end
    if ZipTrixGroupLootGlobalDB.profiles[name] then
        return false, "A profile named '" .. name .. "' already exists."
    end
    local _, playerClassFile = Utils:GetPlayerClassInfo()
    local rulesCopy = {}
    if type(initialRules) == "table" then
        for k, v in pairs(initialRules) do
            local id = tonumber(k)
            local rv = Utils:GetRuleValue(v)
            if id and rv and rv ~= Utils.ROLL.SEARCH then
                rulesCopy[id] = rv
            end
        end
    end

    local metaCopy = nil
    if type(sourceMeta) == "table" then
        metaCopy = {}
        for mk, mv in pairs(sourceMeta) do
            metaCopy[mk] = mv
        end
    end

    ZipTrixGroupLootGlobalDB.profiles[name] = {
        name = name,
        classTag = classTag or playerClassFile or "ANY",
        description = description or "",
        sourceMeta = metaCopy,
        rules = rulesCopy,
    }
    return true, ZipTrixGroupLootGlobalDB.profiles[name]
end

function DB:RenameProfile(oldName, newName)
    newName = Utils:Trim(newName or "")
    if newName == "" then return false, "New name cannot be empty." end
    if oldName == newName then return true end
    local prof = self:GetProfile(oldName)
    if not prof then return false, "Profile not found." end
    if self:GetProfile(newName) then return false, "A profile named '" .. newName .. "' already exists." end

    prof.name = newName
    ZipTrixGroupLootGlobalDB.profiles[newName] = prof
    ZipTrixGroupLootGlobalDB.profiles[oldName] = nil
    if ZipTrixGroupLootDB.activeProfile == oldName then
        ZipTrixGroupLootDB.activeProfile = newName
    end
    return true
end

function DB:DeleteProfile(name)
    local prof = self:GetProfile(name)
    if not prof then return false, "Profile not found." end

    local allNames = self:GetProfileNames()
    if #allNames <= 1 then
        return false, "Cannot delete the last remaining profile."
    end

    ZipTrixGroupLootGlobalDB.profiles[name] = nil
    if ZipTrixGroupLootDB.activeProfile == name then
        local remaining = self:GetProfileNames(true)
        ZipTrixGroupLootDB.activeProfile = remaining[1]
    end
    return true
end

function DB:CopyProfile(sourceName, newName)
    local src = self:GetProfile(sourceName)
    if not src then return false, "Source profile not found." end
    return self:CreateProfile(newName, src.classTag, src.rules, src.description, src.sourceMeta)
end

function DB:MergeRulesIntoActive(rulesTable, overwriteExisting)
    local active = self:GetActiveProfile()
    if not active then return 0, 0 end
    local added, updated = 0, 0
    for k, v in pairs(rulesTable or {}) do
        local id = tonumber(k)
        local rv = Utils:GetRuleValue(v)
        if id and id > 0 and rv and rv ~= Utils.ROLL.SEARCH then
            if active.rules[id] == nil then
                active.rules[id] = rv
                added = added + 1
            elseif overwriteExisting and active.rules[id] ~= rv then
                active.rules[id] = rv
                updated = updated + 1
            end
        end
    end
    return added, updated
end

-- ==========================================
-- Export / Import Serializer (ZTGL1 Format + Flexible Paste)
-- ==========================================
local function SanitizeHeaderField(str)
    return (tostring(str or ""):gsub("[|\r\n]", " "))
end

function DB:ExportProfile(profileName)
    local prof = profileName and self:GetProfile(profileName) or self:GetActiveProfile()
    if not prof then return "" end

    local ids = {}
    for itemId in pairs(prof.rules or {}) do
        local n = tonumber(itemId)
        if n then table.insert(ids, n) end
    end
    table.sort(ids)

    local entries = {}
    for _, id in ipairs(ids) do
        local ruleStr = Utils:GetRuleString(prof.rules[id]) or "ms"
        table.insert(entries, tostring(id) .. "=" .. ruleStr)
    end

    return string.format("ZTGL1|%s|%s|%s",
        SanitizeHeaderField(prof.name),
        SanitizeHeaderField(prof.classTag or "ANY"),
        table.concat(entries, ",")
    )
end

--- Parses either a ZTGL1 export string OR flexible item lists (item links, item IDs, "19379 ms", etc.)
--- Returns: parsedTable { name, classTag, rules, count } or nil, errorMsg
function DB:ParseImportString(rawText, defaultRuleStr)
    local text = Utils:Trim(rawText or "")
    if text == "" then
        return nil, "Import text is empty."
    end

    local defaultRule = Utils:GetRuleValue(defaultRuleStr or "ms") or Utils.ROLL.MS
    local result = {
        name = nil,
        classTag = nil,
        rules = {},
        count = 0,
    }

    -- Format 1: Native ZTGL1|ProfileName|ClassTag|id=rule,id=rule...
    local headerName, headerClass, body = text:match("^ZTGL1|([^|]*)|([^|]*)|(.*)$")
    if headerName then
        result.name = Utils:Trim(headerName)
        result.classTag = Utils:Trim(headerClass)
        if result.classTag == "" then result.classTag = "ANY" end

        for token in (body or ""):gmatch("[^,%s;]+") do
            local idStr, ruleStr = token:match("^(%d+)=([%a]+)$")
            if idStr then
                local id = tonumber(idStr)
                local rv = Utils:GetRuleValue(ruleStr) or defaultRule
                if id and id > 0 and rv ~= Utils.ROLL.SEARCH then
                    if result.rules[id] == nil then result.count = result.count + 1 end
                    result.rules[id] = rv
                end
            else
                local id = tonumber(token:match("^(%d+)$"))
                if id and id > 0 then
                    if result.rules[id] == nil then result.count = result.count + 1 end
                    result.rules[id] = defaultRule
                end
            end
        end
        return result
    end

    -- Format 2: Flexible lines / links / CSV (e.g. "[Item Link]", "19379 ms", "19382=os", "19379, 19382")
    -- First extract any WoW item hyperlinks
    local withoutLinks = text:gsub("|c%x+|Hitem:(%d+)[^|]*|h%[[^%]]*%]|h|r%s*([%a]*)", function(idStr, optRule)
        local id = tonumber(idStr)
        local rv = Utils:GetRuleValue(optRule) or defaultRule
        if id and id > 0 and rv ~= Utils.ROLL.SEARCH then
            if result.rules[id] == nil then result.count = result.count + 1 end
            result.rules[id] = rv
        end
        return " "
    end)

    withoutLinks = withoutLinks:gsub("|cn[^:]+:|Hitem:(%d+)[^|]*|h%[[^%]]*%]|h|r%s*([%a]*)", function(idStr, optRule)
        local id = tonumber(idStr)
        local rv = Utils:GetRuleValue(optRule) or defaultRule
        if id and id > 0 and rv ~= Utils.ROLL.SEARCH then
            if result.rules[id] == nil then result.count = result.count + 1 end
            result.rules[id] = rv
        end
        return " "
    end)

    -- Parse remaining lines/tokens
    for line in withoutLinks:gmatch("[^\r\n,;]+") do
        local trimmed = Utils:Trim(line)
        if trimmed ~= "" then
            local idStr, ruleStr = trimmed:match("^(%d+)%s*[=:%s]+%s*([%a]+)")
            if not idStr then
                ruleStr, idStr = trimmed:match("^([%a]+)%s*[=:%s]+%s*(%d+)")
            end
            if idStr then
                local id = tonumber(idStr)
                local rv = Utils:GetRuleValue(ruleStr) or defaultRule
                if id and id > 0 and rv ~= Utils.ROLL.SEARCH then
                    if result.rules[id] == nil then result.count = result.count + 1 end
                    result.rules[id] = rv
                end
            else
                for numStr in trimmed:gmatch("%f[%d](%d%d%d+)%f[%D]") do
                    local id = tonumber(numStr)
                    if id and id > 0 then
                        if result.rules[id] == nil then result.count = result.count + 1 end
                        result.rules[id] = defaultRule
                    end
                end
            end
        end
    end

    if result.count == 0 then
        return nil, "No valid item IDs or links found in import text."
    end

    return result
end
