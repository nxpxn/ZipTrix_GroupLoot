local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

local issecretvalue = _G.issecretvalue or function() return false end

-- ==========================================
-- LootLedger: Floating Scrollable Roll Tracker
--   Tracks:
--     1. Blizzard Group Loot rolls (Need / Greed / Disenchant / Pass / Winner)
--     2. Gargul Raid Chat rolls (/roll 100 MS, /roll 99 OS, Award)
--   Persists recent history across /reload in ZipTrixGroupLootDB.ledger.history
-- ==========================================
local LootLedger = {
    initialized = false,
    frame = nil,
    scrollFrame = nil,
    scrollChild = nil,
    headerPool = {},
    linePool = {},
    dividerPool = {},
    activeGargulSession = nil,
    activeGargulExpiresAt = 0,
    classCache = {},
    lastActivityAt = 0,
    idleCheckTicker = nil,
    isFadedOut = false,
    nextSessionId = 1,
}
ZTGL.LootLedger = LootLedger

local MIN_WIDTH, MAX_WIDTH = 240, 560
local MIN_HEIGHT, MAX_HEIGHT = 140, 520

local function Reg(kind, obj)
    if ZTGL.Interface and ZTGL.Interface.RegisterWidget then
        return ZTGL.Interface.RegisterWidget(kind, obj)
    end
    return obj
end

-- ==========================================
-- Safe String & Player Helpers
-- ==========================================
local function SafeString(val)
    if type(val) ~= "string" then return nil end
    if issecretvalue(val) then return nil end
    return val
end

local function StripRealm(name)
    if type(name) ~= "string" then return "" end
    local clean = name:gsub("|Hplayer:([^|]+)|h%[?([^%]|]+)%]?|h", "%2")
    clean = clean:gsub("|HlootHistory:[^|]*|h.-|h:?", "")
    clean = clean:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", "")
    clean = clean:gsub("%s*%+.*$", "") -- strip "+ Role Bonus" suffix if present
    clean = Utils:Trim(clean)
    clean = clean:gsub("%.$", "")
    local short = clean:match("^([^%-]+)") or clean
    return Utils:Trim(short)
end

local function IsValidPlayerName(name)
    if type(name) ~= "string" then return false end
    local trimmed = Utils:Trim(name)
    if trimmed == "" then return false end
    if trimmed:find("|Hitem:", 1, true) or trimmed:find("|HlootHistory:", 1, true) then return false end
    if trimmed:match("^%d+$") then return false end
    return true
end

local function ResolveSelfName(rawName)
    local clean = StripRealm(rawName)
    if clean == "" or clean:lower() == "you" then
        return UnitName("player") or "You"
    end
    return clean
end

local function StripLootHistory(str)
    if type(str) ~= "string" then return "" end
    local out = str:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", "")
    out = out:gsub("|HlootHistory:[^|]*|h.-|h:?", "")
    out = out:gsub("^%s+", ""):gsub("%s+$", "")
    return out
end

local function RefreshGroupClassCache()
    local myName = UnitName("player")
    local _, myClass = UnitClass("player")
    if myName and myClass then
        LootLedger.classCache[StripRealm(myName):lower()] = myClass
    end

    if IsInRaid and IsInRaid() then
        local count = GetNumGroupMembers and GetNumGroupMembers() or 40
        for i = 1, count do
            local unit = "raid" .. i
            if UnitExists(unit) then
                local n = UnitName(unit)
                local _, c = UnitClass(unit)
                if n and c then
                    LootLedger.classCache[StripRealm(n):lower()] = c
                end
            end
        end
    elseif IsInGroup and IsInGroup() then
        local count = GetNumSubgroupMembers and GetNumSubgroupMembers() or 4
        for i = 1, count do
            local unit = "party" .. i
            if UnitExists(unit) then
                local n = UnitName(unit)
                local _, c = UnitClass(unit)
                if n and c then
                    LootLedger.classCache[StripRealm(n):lower()] = c
                end
            end
        end
    end
end

local function LookupClassFile(playerName)
    local short = StripRealm(playerName)
    if short == "" then return nil end
    local key = short:lower()
    if LootLedger.classCache[key] then
        return LootLedger.classCache[key]
    end
    RefreshGroupClassCache()
    if LootLedger.classCache[key] then
        return LootLedger.classCache[key]
    end
    if UnitExists and UnitExists(short) then
        local _, c = UnitClass(short)
        if c then
            LootLedger.classCache[key] = c
            return c
        end
    end
    return nil
end

local function ColorizePlayerName(name, classFile)
    local short = StripRealm(name)
    if not classFile then
        classFile = LookupClassFile(short)
    end
    if classFile and classFile ~= "ANY" then
        local hex = Utils:GetClassColorHex(classFile)
        return "|cff" .. hex .. short .. "|r"
    end
    return "|cffe6e6f0" .. short .. "|r"
end

-- ==========================================
-- Settings Helpers
-- ==========================================
function LootLedger:GetDB()
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if not charDB then return nil end
    charDB.ledger = charDB.ledger or {}
    local db = charDB.ledger
    if db.enabled == nil then db.enabled = true end
    if db.visible == nil then db.visible = false end
    if db.winnersOnly == nil then db.winnersOnly = false end
    if db.showPasses == nil then db.showPasses = false end
    if db.autoHideIdle == nil then db.autoHideIdle = false end
    if db.idleTimeout == nil then db.idleTimeout = 45 end
    if db.locked == nil then db.locked = false end
    if db.quietAutoRollChat == nil then db.quietAutoRollChat = true end
    if db.maxItems == nil then db.maxItems = 50 end
    if type(db.history) ~= "table" then db.history = {} end
    return db
end

function LootLedger:IsEnabled()
    local db = self:GetDB()
    return db and db.enabled == true
end

function LootLedger:ShouldSilenceAutoRollChat()
    local db = self:GetDB()
    return db and db.enabled == true and db.quietAutoRollChat == true
end

-- ==========================================
-- Dynamic GlobalString Pattern Compiler
--   Strips WoW color codes AND |HlootHistory:%d|h[Loot]|h wrappers (start or end)
--   so 10.x+/Forever lootHistory IDs (e.g. 11157344 / 383427330) are never
--   misread as player names or roll values.
-- ==========================================
local function CompileGlobalPattern(fmt)
    if type(fmt) ~= "string" or fmt == "" then return nil end

    local stripped = StripLootHistory(fmt)
    if stripped == "" then return nil end

    local argOrder = {}
    local autoIdx = 0
    local parts = {}
    local pos = 1
    local len = #stripped

    while pos <= len do
        local s, e, explicitIdx, spec = stripped:find("%%(%d*)%$?([sdifux])", pos)
        if not s then
            local tail = stripped:sub(pos):gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
            table.insert(parts, tail)
            break
        end

        if s > pos then
            local lit = stripped:sub(pos, s - 1):gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
            table.insert(parts, lit)
        end

        local idx = tonumber(explicitIdx)
        if not idx then
            autoIdx = autoIdx + 1
            idx = autoIdx
        end
        table.insert(argOrder, idx)

        if spec == "d" or spec == "i" or spec == "u" then
            table.insert(parts, "(%d+)")
        else
            -- Non-greedy unless at the very end of the pattern
            if e < len then
                table.insert(parts, "(.-)")
            else
                table.insert(parts, "(.+)")
            end
        end

        pos = e + 1
    end

    return {
        pattern = "^" .. table.concat(parts) .. "$",
        order = argOrder,
    }
end

local function MatchCompiled(compiled, text)
    if not compiled or not text then return nil end
    local caps = { text:match(compiled.pattern) }
    if not caps[1] then return nil end
    local mapped = {}
    for i, argIdx in ipairs(compiled.order) do
        mapped[argIdx] = caps[i]
    end
    return mapped, caps
end

-- Extract (playerName, rollNumber) semantically from any GlobalString capture list,
-- immune to positional reordering (%2$s/%3$s/%4$d) and immune to lootHistory IDs / item links.
local function ExtractPlayerAndRoll(caps)
    if not caps then return nil, nil end
    local player, roll
    for _, v in ipairs(caps) do
        if type(v) == "string" and v ~= "" then
            if v:find("|Hitem:", 1, true) or v:find("|HlootHistory:", 1, true) then
                -- Item / lootHistory hyperlink: never a player or roll
            elseif v:match("^%d+$") then
                local n = tonumber(v)
                -- Real loot rolls are 1..100 (or <= 1000 with role bonus); reject 7-10 digit IDs
                if n and n <= 1000 and not roll then
                    roll = n
                end
            elseif not player then
                local candidate = ResolveSelfName(v)
                if IsValidPlayerName(candidate) then
                    player = candidate
                end
            end
        end
    end
    return player, roll
end

-- Build compiled GlobalString matchers lazily once
local PATTERNS = nil
local function GetPatterns()
    if PATTERNS then return PATTERNS end
    PATTERNS = {
        -- Roll results (1-100)
        rolledNeed       = CompileGlobalPattern(_G.LOOT_ROLL_ROLLED_NEED),
        rolledNeedBonus  = CompileGlobalPattern(_G.LOOT_ROLL_ROLLED_NEED_ROLE_BONUS),
        rolledNeedMinQ   = CompileGlobalPattern(_G.LOOT_ROLL_ROLLED_NEED_MIN_QUALITY),
        rolledGreed      = CompileGlobalPattern(_G.LOOT_ROLL_ROLLED_GREED),
        rolledDE         = CompileGlobalPattern(_G.LOOT_ROLL_ROLLED_DE),
        -- Winner announcements
        won              = CompileGlobalPattern(_G.LOOT_ROLL_WON),
        youWon           = CompileGlobalPattern(_G.LOOT_ROLL_YOU_WON),
        wonNoSpamNeed    = CompileGlobalPattern(_G.LOOT_ROLL_WON_NO_SPAM_NEED),
        wonNoSpamGreed   = CompileGlobalPattern(_G.LOOT_ROLL_WON_NO_SPAM_GREED),
        wonNoSpamDE      = CompileGlobalPattern(_G.LOOT_ROLL_WON_NO_SPAM_DE),
        youWonNoSpamNeed = CompileGlobalPattern(_G.LOOT_ROLL_YOU_WON_NO_SPAM_NEED),
        youWonNoSpamGreed= CompileGlobalPattern(_G.LOOT_ROLL_YOU_WON_NO_SPAM_GREED),
        youWonNoSpamDE   = CompileGlobalPattern(_G.LOOT_ROLL_YOU_WON_NO_SPAM_DE),
        -- Choices / Passes
        selectNeed       = CompileGlobalPattern(_G.LOOT_ROLL_NEED),
        selectNeedSelf   = CompileGlobalPattern(_G.LOOT_ROLL_NEED_SELF),
        selectGreed      = CompileGlobalPattern(_G.LOOT_ROLL_GREED),
        selectGreedSelf  = CompileGlobalPattern(_G.LOOT_ROLL_GREED_SELF),
        selectDE         = CompileGlobalPattern(_G.LOOT_ROLL_DISENCHANT),
        selectDESelf     = CompileGlobalPattern(_G.LOOT_ROLL_DISENCHANT_SELF),
        passed           = CompileGlobalPattern(_G.LOOT_ROLL_PASSED),
        passedSelf       = CompileGlobalPattern(_G.LOOT_ROLL_PASSED_SELF),
        passedAuto       = CompileGlobalPattern(_G.LOOT_ROLL_PASSED_AUTO),
        passedAutoF      = CompileGlobalPattern(_G.LOOT_ROLL_PASSED_AUTO_FEMALE),
        passedSelfAuto   = CompileGlobalPattern(_G.LOOT_ROLL_PASSED_SELF_AUTO),
        allPassed        = CompileGlobalPattern(_G.LOOT_ROLL_ALL_PASSED),
        -- /roll system message
        randomRoll       = CompileGlobalPattern(_G.RANDOM_ROLL_RESULT),
    }
    return PATTERNS
end

-- ==========================================
-- Loot Roll Message Parser (Shared / Public)
-- Returns a structured event table or nil:
--   { kind = "roll"|"choice"|"pass"|"allpassed"|"won",
--     rollType = "Need"|"Greed"|"DE"|"Pass"|nil,
--     roll = number|nil,
--     player = string|nil,
--     itemLink = string,
--     itemId = number|nil }
-- ==========================================
function LootLedger:ParseGroupLootMessage(rawMsg)
    local msg = SafeString(rawMsg)
    if not msg then return nil end

    local itemLink, itemId = Utils:ExtractItemLink(msg)
    if not itemLink then return nil end

    -- Strip color codes & |HlootHistory:ID|h[Loot]|h wrappers (start or end) before matching
    local plain = StripLootHistory(msg)
    local fbPlain = plain:gsub("^|T.-|t%s*", ""):gsub("^%[[^%]]+%]:?%s*", "")
    fbPlain = Utils:Trim(fbPlain)
    local P = GetPatterns()

    -- 1. Winner (No-Spam variants with roll type & value first, because they are more specific than "%s won: %s")
    local m, caps
    m, caps = MatchCompiled(P.youWonNoSpamNeed, plain)
    if m then
        local _, rollNum = ExtractPlayerAndRoll(caps)
        return { kind = "won", rollType = "Need", roll = rollNum, player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end
    m, caps = MatchCompiled(P.youWonNoSpamGreed, plain)
    if m then
        local _, rollNum = ExtractPlayerAndRoll(caps)
        return { kind = "won", rollType = "Greed", roll = rollNum, player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end
    m, caps = MatchCompiled(P.youWonNoSpamDE, plain)
    if m then
        local _, rollNum = ExtractPlayerAndRoll(caps)
        return { kind = "won", rollType = "DE", roll = rollNum, player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end

    m, caps = MatchCompiled(P.wonNoSpamNeed, plain)
    if m then
        local who, rollNum = ExtractPlayerAndRoll(caps)
        if who then return { kind = "won", rollType = "Need", roll = rollNum, player = who, itemLink = itemLink, itemId = itemId } end
    end
    m, caps = MatchCompiled(P.wonNoSpamGreed, plain)
    if m then
        local who, rollNum = ExtractPlayerAndRoll(caps)
        if who then return { kind = "won", rollType = "Greed", roll = rollNum, player = who, itemLink = itemLink, itemId = itemId } end
    end
    m, caps = MatchCompiled(P.wonNoSpamDE, plain)
    if m then
        local who, rollNum = ExtractPlayerAndRoll(caps)
        if who then return { kind = "won", rollType = "DE", roll = rollNum, player = who, itemLink = itemLink, itemId = itemId } end
    end

    -- Helper for English fallback roll type tokens (Lua patterns do not support | alternation)
    local function NormalizeRollTypeWord(w)
        if not w then return nil end
        local lw = w:lower()
        if lw == "need" then return "Need" end
        if lw == "greed" then return "Greed" end
        if lw == "disenchant" then return "DE" end
        return nil
    end

    -- English fallback for No-Spam winner lines: "Player won: [Item] (Need - 10)"
    local fbWinner, fbType, fbRoll = fbPlain:match("^(.+)%s+won:%s+.+%(%s*(%a+)%s*%-%s*(%d+)%s*%)")
    local fbRt = NormalizeRollTypeWord(fbType)
    if fbWinner and fbRt and fbRoll then
        local who = ResolveSelfName(fbWinner)
        local nRoll = tonumber(fbRoll)
        if IsValidPlayerName(who) then
            return { kind = "won", rollType = fbRt, roll = (nRoll and nRoll <= 1000) and nRoll or nil, player = who, itemLink = itemLink, itemId = itemId }
        end
    end

    -- 2. Standard Roll Result Lines ("Need Roll - 10 for [Item] by Bill Nye" etc.)
    m, caps = MatchCompiled(P.rolledNeedBonus, plain)
    if not m then m, caps = MatchCompiled(P.rolledNeedMinQ, plain) end
    if not m then m, caps = MatchCompiled(P.rolledNeed, plain) end
    if m then
        local who, rollNum = ExtractPlayerAndRoll(caps)
        if who then return { kind = "roll", rollType = "Need", roll = rollNum, player = who, itemLink = itemLink, itemId = itemId } end
    end
    m, caps = MatchCompiled(P.rolledGreed, plain)
    if m then
        local who, rollNum = ExtractPlayerAndRoll(caps)
        if who then return { kind = "roll", rollType = "Greed", roll = rollNum, player = who, itemLink = itemLink, itemId = itemId } end
    end
    m, caps = MatchCompiled(P.rolledDE, plain)
    if m then
        local who, rollNum = ExtractPlayerAndRoll(caps)
        if who then return { kind = "roll", rollType = "DE", roll = rollNum, player = who, itemLink = itemLink, itemId = itemId } end
    end

    -- English fallbacks for Roll Result Lines
    local rType, rNum, rPlayer = fbPlain:match("^(%a+)%s+Roll%s*%-%s*(%d+)%s+for%s+.+%s+by%s+(.+)$")
    local rRt = NormalizeRollTypeWord(rType)
    if rRt and rNum and rPlayer then
        local who = ResolveSelfName(rPlayer)
        local nRoll = tonumber(rNum)
        if IsValidPlayerName(who) then
            return { kind = "roll", rollType = rRt, roll = (nRoll and nRoll <= 1000) and nRoll or nil, player = who, itemLink = itemLink, itemId = itemId }
        end
    end
    local rPlayer2, rNum2, rType2 = fbPlain:match("^(.+)%s+rolled%s+(%d+)%s+%((%a+)%)%s+for%s+")
    local rRt2 = NormalizeRollTypeWord(rType2)
    if rPlayer2 and rNum2 and rRt2 then
        local who = ResolveSelfName(rPlayer2)
        local nRoll = tonumber(rNum2)
        if IsValidPlayerName(who) then
            return { kind = "roll", rollType = rRt2, roll = (nRoll and nRoll <= 1000) and nRoll or nil, player = who, itemLink = itemLink, itemId = itemId }
        end
    end

    -- 3. Standard Winner Announcements ("You won: [Item]" / "Bill Nye won: [Item]")
    m, caps = MatchCompiled(P.youWon, plain)
    if m then return { kind = "won", player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId } end
    m, caps = MatchCompiled(P.won, plain)
    if m then
        local who = ExtractPlayerAndRoll(caps)
        if who then return { kind = "won", player = who, itemLink = itemLink, itemId = itemId } end
    end

    local wonWho = fbPlain:match("^(.+)%s+won:%s+")
    if wonWho then
        local who = ResolveSelfName(wonWho)
        if IsValidPlayerName(who) then
            return { kind = "won", player = who, itemLink = itemLink, itemId = itemId }
        end
    end

    -- 4. Everyone Passed
    if MatchCompiled(P.allPassed, plain) or fbPlain:lower():find("everyone passed on:", 1, true) then
        return { kind = "allpassed", itemLink = itemLink, itemId = itemId }
    end

    -- 5. Individual Passes
    if MatchCompiled(P.passedSelf, plain) or MatchCompiled(P.passedSelfAuto, plain) then
        return { kind = "pass", rollType = "Pass", player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end
    m, caps = MatchCompiled(P.passedAuto, plain)
    if not m then m, caps = MatchCompiled(P.passedAutoF, plain) end
    if not m then m, caps = MatchCompiled(P.passed, plain) end
    if m then
        local who = ExtractPlayerAndRoll(caps)
        if who then return { kind = "pass", rollType = "Pass", player = who, itemLink = itemLink, itemId = itemId } end
    end
    local passWho = fbPlain:match("^(.+)%s+automatically passed on:") or fbPlain:match("^(.+)%s+passed on:")
    if passWho then
        local who = ResolveSelfName(passWho)
        if IsValidPlayerName(who) then
            return { kind = "pass", rollType = "Pass", player = who, itemLink = itemLink, itemId = itemId }
        end
    end

    -- 6. Roll Selections (before numbers resolve)
    if MatchCompiled(P.selectNeedSelf, plain) then
        return { kind = "choice", rollType = "Need", player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end
    if MatchCompiled(P.selectGreedSelf, plain) then
        return { kind = "choice", rollType = "Greed", player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end
    if MatchCompiled(P.selectDESelf, plain) then
        return { kind = "choice", rollType = "DE", player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end

    m, caps = MatchCompiled(P.selectNeed, plain)
    if m then
        local who = ExtractPlayerAndRoll(caps)
        if who then return { kind = "choice", rollType = "Need", player = who, itemLink = itemLink, itemId = itemId } end
    end
    m, caps = MatchCompiled(P.selectGreed, plain)
    if m then
        local who = ExtractPlayerAndRoll(caps)
        if who then return { kind = "choice", rollType = "Greed", player = who, itemLink = itemLink, itemId = itemId } end
    end
    m, caps = MatchCompiled(P.selectDE, plain)
    if m then
        local who = ExtractPlayerAndRoll(caps)
        if who then return { kind = "choice", rollType = "DE", player = who, itemLink = itemLink, itemId = itemId } end
    end

    local selWho, selType = fbPlain:match("^(.+)%s+has selected%s+(%a+)%s+for:")
    local selRt = NormalizeRollTypeWord(selType)
    if selWho and selRt then
        local who = ResolveSelfName(selWho)
        if IsValidPlayerName(who) then
            return { kind = "choice", rollType = selRt, player = who, itemLink = itemLink, itemId = itemId }
        end
    end
    local selfSelType = fbPlain:match("^You%s+have selected%s+(%a+)%s+for:")
    local selfSelRt = NormalizeRollTypeWord(selfSelType)
    if selfSelRt then
        return { kind = "choice", rollType = selfSelRt, player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end

    return nil
end

local function ParseRandomRoll(rawMsg)
    local msg = SafeString(rawMsg)
    if not msg then return nil end
    local P = GetPatterns()
    local m = MatchCompiled(P.randomRoll, msg)
    if m then
        return ResolveSelfName(m[1]), tonumber(m[2]), tonumber(m[3]), tonumber(m[4])
    end
    local p, val, lo, hi = msg:match("^(.+)%s+rolls%s+(%d+)%s+%((%d+)%-(%d+)%)$")
    if p and val and lo and hi then
        return ResolveSelfName(p), tonumber(val), tonumber(lo), tonumber(hi)
    end
    return nil
end

-- ==========================================
-- Session Management & Persistence
-- ==========================================
local function GetItemDisplayMeta(itemLink, itemId)
    local name = itemLink and itemLink:match("|h%[(.-)%]|h")
    local rarity, icon
    if itemId and Utils.GetItemInfoInstant then
        local _, _, _, _, ic = Utils.GetItemInfoInstant(itemId)
        icon = ic
    end
    if itemLink and Utils.GetItemInfo then
        local n, _, r, _, _, _, _, _, _, ic = Utils.GetItemInfo(itemLink)
        name = name or n
        rarity = r
        icon = icon or ic
    end
    return name or ("Item #" .. tostring(itemId or "?")), rarity or 1, icon
end

local function TrimHistory(db)
    local maxItems = math.max(10, tonumber(db.maxItems) or 50)
    while #db.history > maxItems do
        table.remove(db.history, 1)
    end
end

local function FindOrCreateSession(itemLink, itemId, source, preferUnresolvedForPlayer, mustContainPlayer)
    local db = LootLedger:GetDB()
    if not db then return nil end
    local history = db.history
    local now = time and time() or 0

    -- Search recent sessions (newest first, or oldest unresolved when matching duplicate drops)
    local fallbackSession = nil
    for i = #history, 1, -1 do
        local s = history[i]
        local sameItem = (itemId and s.itemId == itemId) or (itemLink and s.itemLink == itemLink)
        if sameItem and (not source or s.source == source) then
            local age = (s.startedAt and now > 0) and (now - s.startedAt) or 0
            if not s.resolved and age <= 300 then
                if mustContainPlayer then
                    local key = mustContainPlayer:lower()
                    for _, r in ipairs(s.rolls or {}) do
                        if r.shortName and r.shortName:lower() == key then
                            return s
                        end
                    end
                    fallbackSession = fallbackSession or s
                elseif preferUnresolvedForPlayer then
                    local key = preferUnresolvedForPlayer:lower()
                    local hasRollNumber = false
                    for _, r in ipairs(s.rolls or {}) do
                        if r.shortName and r.shortName:lower() == key and r.roll ~= nil then
                            hasRollNumber = true
                            break
                        end
                    end
                    if not hasRollNumber then
                        return s
                    end
                    fallbackSession = fallbackSession or s
                else
                    return s
                end
            elseif age <= 15 and mustContainPlayer and s.winner and s.winner:lower() == mustContainPlayer:lower() then
                -- Exact duplicate win echo within a few seconds
                return s
            end
        end
    end

    if fallbackSession then
        return fallbackSession
    end

    -- Create new session
    local itemName, rarity, icon = GetItemDisplayMeta(itemLink, itemId)
    local session = {
        id = LootLedger.nextSessionId,
        source = source or "grouploot",
        itemId = itemId,
        itemLink = itemLink,
        itemName = itemName,
        itemRarity = rarity,
        itemIcon = icon,
        startedAt = now,
        resolved = false,
        allPassed = false,
        winner = nil,
        rolls = {},
    }
    LootLedger.nextSessionId = LootLedger.nextSessionId + 1
    table.insert(history, session)
    TrimHistory(db)
    return session
end

local function UpsertRollEntry(session, playerName, rollType, rollNum, isWinner)
    if not session or not playerName or playerName == "" then return end
    local short = StripRealm(playerName)
    if not IsValidPlayerName(short) then return end
    if rollNum ~= nil and (type(rollNum) ~= "number" or rollNum > 1000) then
        rollNum = nil
    end
    local key = short:lower()
    local classFile = LookupClassFile(short)

    for _, entry in ipairs(session.rolls) do
        if entry.shortName and entry.shortName:lower() == key then
            if rollType then entry.rollType = rollType end
            if rollNum ~= nil then entry.roll = rollNum end
            if classFile and not entry.classFile then entry.classFile = classFile end
            if isWinner then entry.isWinner = true end
            return entry
        end
    end

    local newEntry = {
        player = playerName,
        shortName = short,
        classFile = classFile,
        rollType = rollType or "Need",
        roll = rollNum,
        isWinner = isWinner and true or false,
    }
    table.insert(session.rolls, newEntry)
    return newEntry
end

-- Sanitize any legacy corrupted rows (numeric lootHistory IDs or itemLinks stored as player names)
local function SanitizeHistory(db)
    if not db or type(db.history) ~= "table" then return end
    for i = #db.history, 1, -1 do
        local s = db.history[i]
        if type(s) == "table" then
            if s.winner and not IsValidPlayerName(s.winner) then
                s.winner = nil
            end
            if type(s.rolls) == "table" then
                for j = #s.rolls, 1, -1 do
                    local r = s.rolls[j]
                    if type(r) ~= "table" or not IsValidPlayerName(r.shortName or r.player) then
                        table.remove(s.rolls, j)
                    elseif r.roll and (type(r.roll) ~= "number" or r.roll > 1000) then
                        r.roll = nil
                    end
                end
            end
            if s.resolved and not s.allPassed and not s.winner and #(s.rolls or {}) == 0 then
                table.remove(db.history, i)
            end
        end
    end
end

-- ==========================================
-- Persistent Historical GroupLoot Log (90-day / 500-entry capped, RAM-optimal)
--   Records Blizzard Group Loot (dungeons & open world) ONLY; never touches Gargul.
--   Stored in ZipTrixGroupLootDB.ledgerLog (separate from live LootLedger history
--   so clicking Clr on LootLedger never erases the persistent log).
-- ==========================================
local ROLL_TYPE_TO_CODE = { Need = "N", Greed = "G", DE = "D", Pass = "P" }
local CODE_TO_ROLL_TYPE = { N = "Need", G = "Greed", D = "DE", P = "Pass" }

function LootLedger:GetLogDB()
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    if not charDB then return nil end
    charDB.ledgerLog = charDB.ledgerLog or {}
    local ldb = charDB.ledgerLog
    if type(ldb.retentionDays) ~= "number" or ldb.retentionDays < 1 then ldb.retentionDays = 90 end
    if type(ldb.maxEntries) ~= "number" or ldb.maxEntries < 50 then ldb.maxEntries = 500 end
    if type(ldb.entries) ~= "table" then ldb.entries = {} end
    return ldb
end

function LootLedger:PruneLog(ldb)
    ldb = ldb or self:GetLogDB()
    if not ldb or type(ldb.entries) ~= "table" then return end
    local entries = ldb.entries
    local now = time and time() or 0
    local maxAge = (ldb.retentionDays or 90) * 86400
    local maxEntries = ldb.maxEntries or 500

    if now > 0 and maxAge > 0 then
        local cutoff = now - maxAge
        local writeIdx = 1
        for i = 1, #entries do
            local e = entries[i]
            if type(e) == "table" and (not e.t or e.t >= cutoff) then
                if writeIdx ~= i then entries[writeIdx] = e end
                writeIdx = writeIdx + 1
            end
        end
        for i = writeIdx, #entries do
            entries[i] = nil
        end
    end

    if #entries > maxEntries then
        local excess = #entries - maxEntries
        for i = 1, maxEntries do
            entries[i] = entries[i + excess]
        end
        for i = maxEntries + 1, #entries do
            entries[i] = nil
        end
    end
end

local function BuildCompactRolls(rolls)
    local out = {}
    for _, r in ipairs(rolls or {}) do
        local name = r.shortName or StripRealm(r.player)
        if IsValidPlayerName(name) then
            out[#out + 1] = {
                name,
                r.classFile or "",
                ROLL_TYPE_TO_CODE[r.rollType] or "N",
                (type(r.roll) == "number" and r.roll <= 1000) and r.roll or 0,
                r.isWinner and 1 or 0,
            }
        end
    end
    return out
end

function LootLedger:RecordToPersistentLog(session)
    if not session or session.source ~= "grouploot" then return end
    if not session.resolved then return end
    local ldb = self:GetLogDB()
    if not ldb then return end

    local winner = session.winner
    if winner and not IsValidPlayerName(winner) then
        winner = nil
    end
    local winnerClass = winner and LookupClassFile(winner) or nil
    if not winnerClass and winner then
        local wl = winner:lower()
        for _, r in ipairs(session.rolls or {}) do
            if r.shortName and r.shortName:lower() == wl and r.classFile then
                winnerClass = r.classFile
                break
            end
        end
    end

    local now = time and time() or (session.startedAt or 0)
    local zone = (GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText()) or ""
    if zone == "" and session.zone then zone = session.zone end

    local compactRolls = BuildCompactRolls(session.rolls)

    -- Update in-place if this session was already logged (e.g., late roll message arriving after win)
    if session._logEntry then
        local e = session._logEntry
        e.w = winner
        e.wc = winnerClass
        e.ap = session.allPassed and true or nil
        e.r = compactRolls
        if self.logFrame and self.logFrame:IsShown() then
            self:RenderLog()
        end
        return
    end

    local entry = {
        t = now,
        z = zone,
        id = session.itemId,
        l = session.itemLink,
        n = session.itemName,
        ic = session.itemIcon,
        w = winner,
        wc = winnerClass,
        ap = session.allPassed and true or nil,
        r = compactRolls,
    }
    session._logEntry = entry
    ldb.entries[#ldb.entries + 1] = entry
    self:PruneLog(ldb)

    if self.logFrame and self.logFrame:IsShown() then
        self:RenderLog()
    end
end

-- ==========================================
-- Activity & Idle Auto-Hide Management
-- ==========================================
function LootLedger:NoteActivity(shouldAutoShow)
    self.lastActivityAt = GetTime and GetTime() or 0
    local db = self:GetDB()
    if not db or not db.enabled then return end

    if shouldAutoShow and self.frame then
        self.isFadedOut = false
        self.frame:SetAlpha(1)
        if not self.frame:IsShown() then
            self.frame:Show()
            db.visible = true
        end
    end
end

local function CheckIdleAutoHide()
    local db = LootLedger:GetDB()
    local f = LootLedger.frame
    if not db or not f or not f:IsShown() then return end
    if not db.autoHideIdle then
        if LootLedger.isFadedOut then
            LootLedger.isFadedOut = false
            f:SetAlpha(1)
        end
        return
    end
    if f:IsMouseOver() then
        LootLedger.lastActivityAt = GetTime and GetTime() or LootLedger.lastActivityAt
        return
    end
    local timeout = math.max(10, tonumber(db.idleTimeout) or 45)
    local elapsed = (GetTime and GetTime() or 0) - (LootLedger.lastActivityAt or 0)
    if elapsed >= timeout then
        LootLedger.isFadedOut = true
        f:Hide()
    end
end

-- ==========================================
-- Event Handlers (Group Loot & Gargul Raid Rolls)
-- ==========================================
function LootLedger:OnStartLootRoll(rollID)
    if not self:IsEnabled() then return end
    if not rollID or not GetLootRollItemLink then return end
    local itemLink = GetLootRollItemLink(rollID)
    if not itemLink then return end
    local itemId = Utils:GetItemIdFromLink(itemLink)

    RefreshGroupClassCache()
    FindOrCreateSession(itemLink, itemId, "grouploot")
    self:NoteActivity(true)
    self:Render()
end

function LootLedger:OnLootMessage(rawMsg)
    if not self:IsEnabled() then return end
    local parsed = self:ParseGroupLootMessage(rawMsg)
    if not parsed then return end

    RefreshGroupClassCache()

    if parsed.kind == "choice" then
        local session = FindOrCreateSession(parsed.itemLink, parsed.itemId, "grouploot", parsed.player, nil)
        if session then
            UpsertRollEntry(session, parsed.player, parsed.rollType, nil, false)
            self:NoteActivity(true)
            self:Render()
        end
    elseif parsed.kind == "pass" then
        local session = FindOrCreateSession(parsed.itemLink, parsed.itemId, "grouploot", parsed.player, nil)
        if session then
            UpsertRollEntry(session, parsed.player, "Pass", nil, false)
            self:NoteActivity(true)
            self:Render()
        end
    elseif parsed.kind == "roll" then
        local session = FindOrCreateSession(parsed.itemLink, parsed.itemId, "grouploot", parsed.player, nil)
        if session then
            UpsertRollEntry(session, parsed.player, parsed.rollType, parsed.roll, false)
            if session.resolved then
                self:RecordToPersistentLog(session)
            end
            self:NoteActivity(true)
            self:Render()
        end
    elseif parsed.kind == "allpassed" then
        local session = FindOrCreateSession(parsed.itemLink, parsed.itemId, "grouploot", nil, nil)
        if session then
            session.resolved = true
            session.allPassed = true
            self:RecordToPersistentLog(session)
            self:NoteActivity(true)
            self:Render()
        end
    elseif parsed.kind == "won" then
        local session = FindOrCreateSession(parsed.itemLink, parsed.itemId, "grouploot", nil, parsed.player)
        if session then
            local cleanWinner = StripRealm(parsed.player)
            if IsValidPlayerName(cleanWinner) then
                session.resolved = true
                session.winner = cleanWinner
                -- Clear any stale winner flag on this session first
                for _, r in ipairs(session.rolls) do
                    r.isWinner = (r.shortName and r.shortName:lower() == session.winner:lower())
                end
                UpsertRollEntry(session, parsed.player, parsed.rollType, parsed.roll, true)
                self:RecordToPersistentLog(session)
            end
            self:NoteActivity(true)
            self:Render()
        end
    end
end

local function IsGargulRollCall(msg)
    local lower = msg:lower()
    if lower:find("roll on ", 1, true) then return true end
    if lower:find("um auf ", 1, true) or lower:find("roll sur ", 1, true)
        or lower:find("tirar por ", 1, true) or lower:find("tirare su ", 1, true)
        or lower:find("roll点", 1, true)
    then
        return true
    end
    return false
end

function LootLedger:OnRaidMessage(rawMsg)
    if not self:IsEnabled() then return end
    local msg = SafeString(rawMsg)
    if not msg then return end

    local itemLink, itemId = Utils:ExtractItemLink(msg)
    if not itemLink then return end

    RefreshGroupClassCache()

    -- 1. Gargul Roll Call
    if IsGargulRollCall(msg) then
        local now = GetTime and GetTime() or 0
        -- Deduplicate identical RW + Raid echoes within 4 seconds
        if self.activeGargulSession
            and self.activeGargulSession.itemId == itemId
            and not self.activeGargulSession.resolved
            and (self.activeGargulExpiresAt - now) > 56
        then
            return
        end

        local session = FindOrCreateSession(itemLink, itemId, "gargul")
        if session then
            self.activeGargulSession = session
            self.activeGargulExpiresAt = now + 60
            self:NoteActivity(true)
            self:Render()
        end
        return
    end

    -- 2. Gargul Award Announcement
    local awardedPlayer = msg:match("was awarded to ([^%.%s]+%-?[^%.%s]*)")
        or msg:match("gave .- to ([^%.%s]+%-?[^%.%s]*)")
        or msg:match("^([^%.%s]+%-?[^%.%s]*) won ")
    if awardedPlayer then
        local cleanWinner = StripRealm(awardedPlayer)
        local session = FindOrCreateSession(itemLink, itemId, "gargul", nil, cleanWinner)
        if session then
            session.resolved = true
            session.winner = cleanWinner
            for _, r in ipairs(session.rolls) do
                r.isWinner = (r.shortName and r.shortName:lower() == cleanWinner:lower())
            end
            UpsertRollEntry(session, cleanWinner, nil, nil, true)
            if self.activeGargulSession == session then
                self.activeGargulSession = nil
            end
            self:NoteActivity(true)
            self:Render()
        end
    end
end

function LootLedger:OnSystemMessage(rawMsg)
    if not self:IsEnabled() then return end
    local session = self.activeGargulSession
    if not session or session.resolved then return end

    local now = GetTime and GetTime() or 0
    if now > (self.activeGargulExpiresAt or 0) then
        self.activeGargulSession = nil
        return
    end

    local player, rollVal, lo, hi = ParseRandomRoll(rawMsg)
    if not player or not rollVal then return end
    if lo ~= 1 or (hi ~= 100 and hi ~= 99) then return end

    -- First roll per player counts (matches Gargul rules)
    local key = player:lower()
    for _, r in ipairs(session.rolls) do
        if r.shortName and r.shortName:lower() == key and r.roll ~= nil then
            return
        end
    end

    local rollType = (hi == 100) and "Need" or "Greed"
    UpsertRollEntry(session, player, rollType, rollVal, false)
    self:NoteActivity(true)
    self:Render()
end

-- ==========================================
-- Rendering Engine (Skinnable ScrollFrame + Real Texture Dividers)
--   Uses real UI Texture dividers, clickable item header rows, and a
--   UIPanelScrollFrameTemplate ScrollBar so EllesmereUI / ElvUI /
--   DarkMode / Blizzard Default skin every element natively.
-- ==========================================
local ROLL_TYPE_STYLE = {
    Need  = { color = "|cff33ff66", label = "Need" },
    Greed = { color = "|cffffd100", label = "Greed" },
    DE    = { color = "|cffb266ff", label = "DE" },
    Pass  = { color = "|cff888888", label = "Pass" },
}

local function FormatRollLine(entry)
    local style = ROLL_TYPE_STYLE[entry.rollType] or ROLL_TYPE_STYLE.Need
    local numStr
    if entry.roll ~= nil then
        numStr = string.format("|cffffffff(%03d)|r", entry.roll)
    elseif entry.rollType == "Pass" then
        numStr = "|cff666666(---)|r"
    else
        numStr = "|cff888888(...)|r"
    end

    local coloredName = ColorizePlayerName(entry.shortName or entry.player, entry.classFile)
    local winSuffix = entry.isWinner and " |cff00ff00<<|r" or ""
    return string.format("%s%s|r %s %s%s", style.color, style.label, numStr, coloredName, winSuffix)
end

local function HasAtlas(atlasName)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlasName) ~= nil
end

local function StyleDividerTexture(tex)
    if not tex then return end
    local sk = ZTGL.Skinning
    local provider = sk and sk.activeProvider or "blizzard"

    -- Reset atlas/texcoords cleanly before re-styling
    tex:SetTexture(nil)
    tex:SetTexCoord(0, 1, 0, 1)

    if provider == "ellesmere" then
        local r, g, b = 0.047, 0.824, 0.616
        if sk.euiFacade and sk.euiFacade.GetAccentColor then
            local ok, ar, ag, ab = pcall(sk.euiFacade.GetAccentColor)
            if ok and ar and ag and ab then
                r, g, b = ar, ag, ab
            end
        end
        -- Crisp 1px EllesmereUI hairline (matches ForeverCreateSheetDivider style)
        tex:SetColorTexture(r * 0.70 + 0.08, g * 0.70 + 0.08, b * 0.70 + 0.08, 0.45)
        tex:SetHeight(1)
    elseif provider == "elvui" then
        local r, g, b = 0.30, 0.30, 0.35
        if type(_G.ElvUI) == "table" then
            local ok, E = pcall(unpack, _G.ElvUI)
            if ok and type(E) == "table" and E.media and type(E.media.bordercolor) == "table" then
                local bc = E.media.bordercolor
                r = math.max(bc[1] or 0.25, 0.22)
                g = math.max(bc[2] or 0.25, 0.22)
                b = math.max(bc[3] or 0.28, 0.24)
            end
        end
        tex:SetColorTexture(r, g, b, 0.70)
        tex:SetHeight(1)
    elseif provider == "darkmode" then
        tex:SetColorTexture(0.35, 0.35, 0.40, 0.60)
        tex:SetHeight(1)
    else
        -- Blizzard Default: native Options_HorizontalDivider atlas
        if HasAtlas("Options_HorizontalDivider") then
            tex:SetAtlas("Options_HorizontalDivider", false)
            tex:SetVertexColor(1, 0.82, 0, 0.55)
            tex:SetHeight(2)
        else
            tex:SetColorTexture(0.55, 0.48, 0.36, 0.50)
            tex:SetHeight(1)
        end
    end
end

function LootLedger:AcquireDivider(index)
    local tex = self.dividerPool[index]
    if not tex then
        tex = self.scrollChild:CreateTexture(nil, "ARTWORK")
        self.dividerPool[index] = tex
    end
    StyleDividerTexture(tex)
    return tex
end

function LootLedger:AcquireHeaderRow(index)
    local row = self.headerPool[index]
    if not row then
        row = CreateFrame("Button", nil, self.scrollChild)
        row:SetHeight(18)

        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)

        local iconHolder = CreateFrame("Frame", nil, row)
        iconHolder:SetSize(14, 14)
        iconHolder:SetPoint("LEFT", row, "LEFT", 2, 0)
        row.iconHolder = iconHolder

        local icon = iconHolder:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints()
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.icon = icon
        Reg("icons", { texture = icon, parent = iconHolder })

        local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        txt:SetPoint("LEFT", iconHolder, "RIGHT", 5, 0)
        txt:SetPoint("RIGHT", row, "RIGHT", -2, 0)
        txt:SetJustifyH("LEFT")
        if txt.SetWordWrap then txt:SetWordWrap(false) end
        row.text = Reg("fontStrings", txt)

        row:SetScript("OnEnter", function(self)
            if self.itemLink and GameTooltip and LootLedger.frame then
                GameTooltip:SetOwner(LootLedger.frame, "ANCHOR_LEFT")
                pcall(GameTooltip.SetHyperlink, GameTooltip, self.itemLink)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        row:SetScript("OnClick", function(self, button)
            if not self.itemLink then return end
            if HandleModifiedItemClick and HandleModifiedItemClick(self.itemLink) then
                return
            end
            if SetItemRef then
                local linkData = self.itemLink:match("|H([^|]+)|h")
                if linkData then
                    SetItemRef(linkData, self.itemLink, button, self)
                end
            end
        end)

        self.headerPool[index] = row
    end
    return row
end

function LootLedger:AcquireLineRow(index)
    local fs = self.linePool[index]
    if not fs then
        fs = self.scrollChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetJustifyH("LEFT")
        if fs.SetWordWrap then fs:SetWordWrap(false) end
        fs = Reg("fontStrings", fs)
        self.linePool[index] = fs
    end
    return fs
end

function LootLedger:IsAtBottom()
    if not self.scrollFrame then return true end
    local maxScroll = self.scrollFrame:GetVerticalScrollRange() or 0
    if maxScroll <= 2 then return true end
    local curScroll = self.scrollFrame:GetVerticalScroll() or 0
    return curScroll >= (maxScroll - 6)
end

function LootLedger:ScrollToBottom()
    if not self.scrollFrame then return end
    self.scrollFrame:UpdateScrollChildRect()
    local maxScroll = math.max(0, self.scrollFrame:GetVerticalScrollRange() or 0)
    self.scrollFrame:SetVerticalScroll(maxScroll)
    self:UpdateScrollIndicator()
end

function LootLedger:UpdateScrollIndicator()
    if not self.scrollFrame or not self.bottomBtn then return end
    local atBottom = self:IsAtBottom()
    self.bottomBtn:SetShown(not atBottom)
end

function LootLedger:Render()
    if not self.scrollFrame or not self.scrollChild then return end
    local db = self:GetDB()
    if not db then return end

    local wasAtBottom = self:IsAtBottom()
    local prevScroll = self.scrollFrame:GetVerticalScroll() or 0

    local contentW = self.scrollFrame:GetWidth()
    if not contentW or contentW < 80 then
        contentW = ((self.frame and self.frame:GetWidth()) or 320) - 44
    end
    self.scrollChild:SetWidth(contentW)

    local winnersOnly = db.winnersOnly == true
    local showPasses = db.showPasses == true
    local renderedBlocks = 0
    local headerIdx, lineIdx, dividerIdx = 0, 0, 0
    local yOffset = 2

    for _, session in ipairs(db.history) do
        local linesToShow = {}
        local hasWinnerLine = false

        for _, entry in ipairs(session.rolls or {}) do
            if winnersOnly then
                if entry.isWinner then
                    table.insert(linesToShow, FormatRollLine(entry))
                    hasWinnerLine = true
                end
            else
                if entry.rollType ~= "Pass" or showPasses then
                    table.insert(linesToShow, FormatRollLine(entry))
                end
            end
        end

        local shouldShowBlock = false
        if winnersOnly then
            if hasWinnerLine then
                shouldShowBlock = true
            elseif session.winner and session.winner ~= "" then
                table.insert(linesToShow, string.format("|cff00ff00Won|r %s |cff00ff00<<|r", ColorizePlayerName(session.winner)))
                shouldShowBlock = true
            end
        else
            if #linesToShow > 0 then
                shouldShowBlock = true
            elseif session.allPassed then
                table.insert(linesToShow, "|cff777777Everyone passed|r")
                shouldShowBlock = true
            elseif not session.resolved then
                table.insert(linesToShow, "|cff888888Rolling...|r")
                shouldShowBlock = true
            end
        end

        if shouldShowBlock then
            if renderedBlocks > 0 then
                yOffset = yOffset + 4
                dividerIdx = dividerIdx + 1
                local div = self:AcquireDivider(dividerIdx)
                div:ClearAllPoints()
                div:SetPoint("TOPLEFT", self.scrollChild, "TOPLEFT", 4, -yOffset)
                div:SetPoint("TOPRIGHT", self.scrollChild, "TOPRIGHT", -4, -yOffset)
                div:Show()
                yOffset = yOffset + 6
            end

            -- Item Header Row
            headerIdx = headerIdx + 1
            local hdr = self:AcquireHeaderRow(headerIdx)
            hdr:ClearAllPoints()
            hdr:SetPoint("TOPLEFT", self.scrollChild, "TOPLEFT", 0, -yOffset)
            hdr:SetPoint("TOPRIGHT", self.scrollChild, "TOPRIGHT", 0, -yOffset)
            hdr.itemLink = session.itemLink
            if session.itemIcon then
                hdr.icon:SetTexture(session.itemIcon)
                hdr.iconHolder:Show()
                hdr.text:ClearAllPoints()
                hdr.text:SetPoint("LEFT", hdr.iconHolder, "RIGHT", 5, 0)
                hdr.text:SetPoint("RIGHT", hdr, "RIGHT", -2, 0)
            else
                hdr.iconHolder:Hide()
                hdr.text:ClearAllPoints()
                hdr.text:SetPoint("LEFT", hdr, "LEFT", 2, 0)
                hdr.text:SetPoint("RIGHT", hdr, "RIGHT", -2, 0)
            end
            local linkText = session.itemLink or ("|cffffffff[" .. tostring(session.itemName or "Item") .. "]|r")
            local sourceTag = (session.source == "gargul") and " |cff967FD2[Raid]|r" or ""
            hdr.text:SetText(linkText .. sourceTag)
            hdr:Show()
            yOffset = yOffset + 19

            -- Roll Lines
            for _, line in ipairs(linesToShow) do
                lineIdx = lineIdx + 1
                local fs = self:AcquireLineRow(lineIdx)
                fs:ClearAllPoints()
                fs:SetPoint("TOPLEFT", self.scrollChild, "TOPLEFT", 12, -yOffset)
                fs:SetPoint("TOPRIGHT", self.scrollChild, "TOPRIGHT", -2, -yOffset)
                fs:SetText(line)
                fs:Show()
                yOffset = yOffset + 15
            end

            renderedBlocks = renderedBlocks + 1
        end
    end

    -- Hide any unused pooled elements
    for i = headerIdx + 1, #self.headerPool do
        self.headerPool[i]:Hide()
    end
    for i = lineIdx + 1, #self.linePool do
        self.linePool[i]:Hide()
    end
    for i = dividerIdx + 1, #self.dividerPool do
        self.dividerPool[i]:Hide()
    end

    local viewH = (self.scrollFrame:GetHeight() or 180)
    self.scrollChild:SetHeight(math.max(viewH, yOffset + 6))
    self.scrollFrame:UpdateScrollChildRect()

    if self.emptyText then
        if renderedBlocks == 0 then
            if winnersOnly and #db.history > 0 then
                self.emptyText:SetText("No winning rolls yet.\nClick |cffffd100Win|r to view active rolls.")
            else
                self.emptyText:SetText("LootLedger is listening.\nGroup Loot & Gargul rolls will appear here.\n\nType |cffffd100/auto ledger test|r to preview.")
            end
            self.emptyText:Show()
        else
            self.emptyText:Hide()
        end
    end

    if wasAtBottom then
        self:ScrollToBottom()
    else
        local maxScroll = math.max(0, self.scrollFrame:GetVerticalScrollRange() or 0)
        self.scrollFrame:SetVerticalScroll(math.min(prevScroll, maxScroll))
    end

    self:UpdateToolbarVisuals()
    self:UpdateScrollIndicator()
end

-- ==========================================
-- Floating Window UI Construction
--   Uses BasicFrameTemplateWithInset registered with ZTGL.Skinning so
--   LootLedger follows the active skin (EllesmereUI > ElvUI > DarkMode > Blizzard).
--   Footer controls use borderless transparent text buttons matching
--   EllesmereUI's option-bar style (White when available, Yellow when active).
-- ==========================================
local COLOR_ACTIVE_R, COLOR_ACTIVE_G, COLOR_ACTIVE_B = 1.0, 0.82, 0.0   -- Yellow (#FFD100)
local COLOR_AVAIL_R,  COLOR_AVAIL_G,  COLOR_AVAIL_B  = 1.0, 1.0,  1.0   -- White  (#FFFFFF)
local COLOR_MUTED_R,  COLOR_MUTED_G,  COLOR_MUTED_B  = 0.55, 0.55, 0.55 -- Muted grey

local LOCK_ICON_LOCKED   = "Interface\\AddOns\\ZipTrix_GroupLoot\\Assets\\lock-locked"
local LOCK_ICON_UNLOCKED = "Interface\\AddOns\\ZipTrix_GroupLoot\\Assets\\lock-unlocked"

local function ApplyFooterButtonVisual(btn)
    if not btn or not btn._label then return end
    local textW = btn._label:GetStringWidth()
    if textW and textW > 0 then
        local targetW = math.max(20, math.ceil(textW + 10))
        if math.abs((btn:GetWidth() or 0) - targetW) > 1 then
            btn:SetWidth(targetW)
        end
    end
    local state = btn._state or "available"
    local hovering = btn._hovering == true
    if state == "active" then
        btn._label:SetTextColor(COLOR_ACTIVE_R, hovering and 0.90 or COLOR_ACTIVE_G, hovering and 0.25 or COLOR_ACTIVE_B, 1)
        if btn._underline then btn._underline:Show() end
    elseif state == "muted" then
        btn._label:SetTextColor(COLOR_MUTED_R, COLOR_MUTED_G, COLOR_MUTED_B, hovering and 0.80 or 0.60)
        if btn._underline then btn._underline:Hide() end
    else
        btn._label:SetTextColor(COLOR_AVAIL_R, COLOR_AVAIL_G, COLOR_AVAIL_B, hovering and 1.0 or 0.85)
        if btn._underline then btn._underline:Hide() end
    end
end

local function SetFooterButtonState(btn, state)
    if not btn then return end
    btn._state = state or "available"
    ApplyFooterButtonVisual(btn)
end

local function CreateFooterTextButton(parent, labelText, tooltipTitle, tooltipBody, onClick)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetHeight(22)

    local label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("CENTER", btn, "CENTER", 0, 1)
    label:SetText(labelText)
    btn._label = Reg("fontStrings", label)
    btn._state = "available"
    btn._hovering = false

    local textW = math.max(20, math.ceil((label:GetStringWidth() or 28) + 10))
    btn:SetWidth(textW)

    -- Subtle 2px yellow underline shown when toggle state is active (EllesmereUI option-bar style)
    local underline = btn:CreateTexture(nil, "ARTWORK")
    underline:SetColorTexture(COLOR_ACTIVE_R, COLOR_ACTIVE_G, COLOR_ACTIVE_B, 0.95)
    underline:SetHeight(2)
    underline:SetPoint("BOTTOMLEFT", btn, "BOTTOMLEFT", 3, 0)
    underline:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -3, 0)
    underline:Hide()
    btn._underline = underline

    btn:SetScript("OnClick", onClick)
    btn:SetScript("OnEnter", function(self)
        self._hovering = true
        ApplyFooterButtonVisual(self)
        if GameTooltip and tooltipTitle then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(tooltipTitle, 1, 0.82, 0)
            if tooltipBody then
                GameTooltip:AddLine(tooltipBody, 0.9, 0.9, 0.95, true)
            end
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function(self)
        self._hovering = false
        ApplyFooterButtonVisual(self)
        if GameTooltip and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)

    ApplyFooterButtonVisual(btn)
    return btn
end

local function ApplyLockButtonVisual(btn, isLocked)
    if not btn or not btn._icon then return end
    btn._locked = isLocked and true or false
    local hovering = btn._hovering == true
    if btn._locked then
        btn._icon:SetTexture(LOCK_ICON_LOCKED)
        btn._icon:SetVertexColor(COLOR_ACTIVE_R, hovering and 0.90 or COLOR_ACTIVE_G, hovering and 0.25 or COLOR_ACTIVE_B, 1)
    else
        btn._icon:SetTexture(LOCK_ICON_UNLOCKED)
        btn._icon:SetVertexColor(COLOR_AVAIL_R, COLOR_AVAIL_G, COLOR_AVAIL_B, hovering and 1.0 or 0.85)
    end
end

local function StyleChromeDivider(tex, isHeader)
    if not tex then return end
    local sk = ZTGL.Skinning
    local provider = sk and sk.activeProvider or "blizzard"

    tex:SetTexture(nil)
    tex:SetTexCoord(0, 1, 0, 1)

    if provider == "ellesmere" then
        tex:SetColorTexture(0.22, 0.22, 0.22, 0.90)
        tex:SetHeight(1)
        tex:Show()
    elseif provider == "elvui" then
        local r, g, b = 0.25, 0.25, 0.28
        if type(_G.ElvUI) == "table" then
            local ok, E = pcall(unpack, _G.ElvUI)
            if ok and type(E) == "table" and E.media and type(E.media.bordercolor) == "table" then
                local bc = E.media.bordercolor
                r = math.max(bc[1] or 0.22, 0.18)
                g = math.max(bc[2] or 0.22, 0.18)
                b = math.max(bc[3] or 0.25, 0.20)
            end
        end
        tex:SetColorTexture(r, g, b, 0.85)
        tex:SetHeight(1)
        tex:Show()
    elseif provider == "darkmode" then
        if isHeader then
            -- BasicFrameTemplateWithInset already draws its native title seam
            tex:Hide()
        else
            tex:SetColorTexture(0.30, 0.30, 0.34, 0.70)
            tex:SetHeight(1)
            tex:Show()
        end
    else
        if isHeader then
            tex:Hide()
        elseif HasAtlas("Options_HorizontalDivider") then
            tex:SetAtlas("Options_HorizontalDivider", false)
            tex:SetVertexColor(1, 0.82, 0, 0.65)
            tex:SetHeight(2)
            tex:Show()
        else
            tex:SetColorTexture(0.55, 0.48, 0.36, 0.60)
            tex:SetHeight(1)
            tex:Show()
        end
    end
end

function LootLedger:OnSkinApplied(provider)
    StyleChromeDivider(self.headerDivider, true)
    StyleChromeDivider(self.footerDivider, false)
    self:Render()
    if self.logFrame then
        StyleChromeDivider(self.logHeaderDivider, true)
        StyleChromeDivider(self.logFooterDivider, false)
        if self.logFrame:IsShown() then
            self:RenderLog()
        end
    end
end

function LootLedger:UpdateToolbarVisuals()
    local db = self:GetDB()
    if not db or not self.frame then return end

    if self.titleText then
        local count = #(db.history or {})
        self.titleText:SetText(string.format("|cffffd100LootLedger|r |cffcccccc(%d)|r", count))
    end

    if self.winnersBtn then
        SetFooterButtonState(self.winnersBtn, db.winnersOnly and "active" or "available")
    end

    if self.passBtn then
        if db.winnersOnly then
            SetFooterButtonState(self.passBtn, "muted")
        else
            SetFooterButtonState(self.passBtn, db.showPasses and "active" or "available")
        end
    end

    if self.logBtn then
        local logOpen = self.logFrame and self.logFrame:IsShown()
        SetFooterButtonState(self.logBtn, logOpen and "active" or "available")
    end

    if self.clearBtn then
        SetFooterButtonState(self.clearBtn, "available")
    end

    if self.lockBtn then
        ApplyLockButtonVisual(self.lockBtn, db.locked)
    end

    if self.resizeHandle then
        self.resizeHandle:SetShown(not db.locked)
    end
end

function LootLedger:Initialize()
    if self.initialized then return end
    local db = self:GetDB()
    if not db then return end

    -- Clean up any legacy corrupted entries (numeric lootHistory IDs / item links) & prune 90-day Log
    SanitizeHistory(db)
    self:PruneLog()

    -- Resume nextSessionId from saved history
    local maxId = 0
    for _, s in ipairs(db.history) do
        if type(s.id) == "number" and s.id > maxId then
            maxId = s.id
        end
    end
    self.nextSessionId = maxId + 1

    -- Standard Blizzard BasicFrameTemplateWithInset for universal skinnability
    -- (matches ZipTrixGroupLootFrame & Dialogs across EllesmereUI / ElvUI / DarkMode / Blizzard)
    local f = CreateFrame("Frame", "ZipTrixGroupLootLedgerFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(
        math.max(MIN_WIDTH, math.min(MAX_WIDTH, db.width or 320)),
        math.max(MIN_HEIGHT, math.min(MAX_HEIGHT, db.height or 260))
    )
    f:SetPoint(db.point or "RIGHT", UIParent, db.relPoint or "RIGHT", db.x or -40, db.y or 0)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT)
    elseif f.SetMinResize then
        f:SetMinResize(MIN_WIDTH, MIN_HEIGHT)
        f:SetMaxResize(MAX_WIDTH, MAX_HEIGHT)
    end

    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self)
        local cur = LootLedger:GetDB()
        if cur and not cur.locked then
            self:StartMoving()
        end
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local cur = LootLedger:GetDB()
        if cur then
            local pt, _, relPt, x, y = self:GetPoint(1)
            cur.point = pt or "RIGHT"
            cur.relPoint = relPt or "RIGHT"
            cur.x = math.floor((x or 0) + 0.5)
            cur.y = math.floor((y or 0) + 0.5)
        end
    end)

    -- EllesmereUI Shell options: matching 28px dark bottom footer strip
    -- (ignored by ElvUI / DarkMode / Blizzard Default, preserving skin priority)
    f.ztgl_shellOpts = { bottomBar = 28 }

    -- If the client template includes a child Inset frame, size it above the footer strip
    if f.Inset then
        f.Inset:ClearAllPoints()
        f.Inset:SetPoint("TOPLEFT", f, "TOPLEFT", 6, -26)
        f.Inset:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 28)
    end

    -- Wire built-in CloseButton to LootLedger:Hide() so visibility state stays in sync
    if f.CloseButton then
        f.CloseButton:SetScript("OnClick", function()
            LootLedger:Hide()
        end)
    end

    -- Register core chrome with Universal Skinning Hub
    Reg("frames", f)
    if f.Inset then Reg("insets", f.Inset) end
    if f.CloseButton then Reg("closeButtons", f.CloseButton) end

    -- Non-interactive overlay frame for custom chrome (logo + band dividers)
    -- Kept on a child frame so S.Shell FadeRegions/Restrip & DarkMode never alter them
    local chrome = CreateFrame("Frame", nil, f)
    chrome:SetAllPoints(f)
    chrome:SetFrameLevel(f:GetFrameLevel() + 2)
    self.chrome = chrome

    -- Header Band (0..-25px): Logo + Title + Lock Icon (left of Close X)
    local logo = chrome:CreateTexture(nil, "OVERLAY")
    logo:SetSize(14, 14)
    logo:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -5)
    logo:SetTexture("Interface\\AddOns\\ZipTrix_GroupLoot\\Assets\\logo-round")
    self.logo = logo

    local lockBtn = CreateFrame("Button", nil, f)
    lockBtn:SetSize(18, 18)
    lockBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -26, -3)
    lockBtn:SetFrameLevel(f:GetFrameLevel() + 8)
    local lockIcon = lockBtn:CreateTexture(nil, "OVERLAY")
    lockIcon:SetSize(13, 13)
    lockIcon:SetPoint("CENTER", lockBtn, "CENTER", 0, 0)
    lockBtn._icon = lockIcon
    lockBtn._hovering = false
    lockBtn:SetScript("OnClick", function()
        LootLedger:ToggleLock()
    end)
    lockBtn:SetScript("OnEnter", function(self)
        self._hovering = true
        ApplyLockButtonVisual(self, self._locked)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            if self._locked then
                GameTooltip:AddLine("Unlock LootLedger", 1, 0.82, 0)
                GameTooltip:AddLine("Window is locked. Click to allow moving and resizing.", 0.9, 0.9, 0.95, true)
            else
                GameTooltip:AddLine("Lock LootLedger", 1, 0.82, 0)
                GameTooltip:AddLine("Click to lock window position and size.", 0.9, 0.9, 0.95, true)
            end
            GameTooltip:Show()
        end
    end)
    lockBtn:SetScript("OnLeave", function(self)
        self._hovering = false
        ApplyLockButtonVisual(self, self._locked)
        if GameTooltip and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
    self.lockBtn = lockBtn

    local titleText = f.TitleText or chrome:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    titleText:ClearAllPoints()
    titleText:SetPoint("LEFT", logo, "RIGHT", 5, 0)
    titleText:SetPoint("RIGHT", lockBtn, "LEFT", -4, 0)
    titleText:SetJustifyH("LEFT")
    if titleText.SetWordWrap then titleText:SetWordWrap(false) end
    self.titleText = Reg("fontStrings", titleText)

    -- Header & Footer band hairlines
    local headerDivider = chrome:CreateTexture(nil, "ARTWORK")
    headerDivider:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -25)
    headerDivider:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -25)
    self.headerDivider = headerDivider

    local footerDivider = chrome:CreateTexture(nil, "ARTWORK")
    footerDivider:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 28)
    footerDivider:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, 28)
    self.footerDivider = footerDivider

    StyleChromeDivider(headerDivider, true)
    StyleChromeDivider(footerDivider, false)

    -- Dedicated ScrollFrame Body (anchored directly to f: strictly below the 25px header
    -- & CloseButton hit-rect, and strictly above the 28px footer bar & resize grip)
    local scrollFrame = CreateFrame("ScrollFrame", "ZipTrixGroupLootLedgerScroll", f, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -32)
    scrollFrame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -28, 32)
    scrollFrame:EnableMouseWheel(true)
    if scrollFrame.ScrollBar then
        Reg("scrollBars", scrollFrame.ScrollBar)
    end

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(260, 180)
    scrollFrame:SetScrollChild(scrollChild)

    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local maxScroll = math.max(0, self:GetVerticalScrollRange() or 0)
        if IsShiftKeyDown() then
            self:SetVerticalScroll(delta > 0 and 0 or maxScroll)
        else
            local cur = self:GetVerticalScroll() or 0
            local nextVal = math.max(0, math.min(maxScroll, cur - (delta * 36)))
            self:SetVerticalScroll(nextVal)
        end
        LootLedger:UpdateScrollIndicator()
    end)

    scrollFrame:HookScript("OnVerticalScroll", function()
        LootLedger:UpdateScrollIndicator()
    end)

    self.scrollFrame = scrollFrame
    self.scrollChild = scrollChild

    -- Empty state hint (centered in the scroll viewport)
    local emptyText = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    emptyText:SetPoint("CENTER", scrollFrame, "CENTER", 0, 0)
    emptyText:SetWidth(210)
    emptyText:SetJustifyH("CENTER")
    self.emptyText = Reg("fontStrings", emptyText)

    -- "v Latest" jump-to-bottom button (floats inside bottom-right of scroll viewport, above footer)
    local bottomBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    bottomBtn:SetSize(64, 18)
    bottomBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -32, 35)
    bottomBtn:SetFrameLevel(scrollFrame:GetFrameLevel() + 8)
    bottomBtn:SetText("v Latest")
    bottomBtn:SetScript("OnClick", function()
        LootLedger:ScrollToBottom()
    end)
    bottomBtn:Hide()
    self.bottomBtn = Reg("buttons", bottomBtn)

    -- Footer Band (0..28px): Borderless transparent text controls (EllesmereUI option-bar style)
    local toolbar = CreateFrame("Frame", nil, f)
    toolbar:SetHeight(22)
    toolbar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 3)
    toolbar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -20, 3)
    toolbar:SetFrameLevel(f:GetFrameLevel() + 4)
    self.toolbar = toolbar

    local winnersBtn = CreateFooterTextButton(toolbar, "Win", "Winners Only Filter", "Show only winning rolls and hide all other rolls.", function()
        LootLedger:ToggleWinnersOnly()
    end)
    winnersBtn:SetPoint("LEFT", toolbar, "LEFT", 2, 0)
    self.winnersBtn = winnersBtn

    local passBtn = CreateFooterTextButton(toolbar, "Pass", "Show / Hide Passes", "Toggle displaying Pass rolls in the LootLedger.", function()
        LootLedger:ToggleShowPasses()
    end)
    passBtn:SetPoint("LEFT", winnersBtn, "RIGHT", 10, 0)
    self.passBtn = passBtn

    local clearBtn = CreateFooterTextButton(toolbar, "Clr", "Clear Live Ledger", "Clear the live LootLedger list (does not erase your 90-day Log).", function()
        LootLedger:ClearHistory()
    end)
    clearBtn:SetPoint("RIGHT", toolbar, "RIGHT", 0, 0)
    self.clearBtn = clearBtn

    local logBtn = CreateFooterTextButton(toolbar, "Log", "GroupLoot Log (90 Days)", "Open the persistent Dungeon & Open World Group Loot history log.", function()
        LootLedger:ToggleLog()
    end)
    logBtn:SetPoint("RIGHT", clearBtn, "LEFT", -10, 0)
    self.logBtn = logBtn

    -- Resize Handle
    local resizeHandle = CreateFrame("Button", nil, f)
    resizeHandle:SetSize(14, 14)
    resizeHandle:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
    resizeHandle:SetFrameLevel(f:GetFrameLevel() + 10)
    resizeHandle:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeHandle:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeHandle:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeHandle:SetScript("OnMouseDown", function()
        local cur = LootLedger:GetDB()
        if cur and not cur.locked then
            f:StartSizing("BOTTOMRIGHT")
        end
    end)
    resizeHandle:SetScript("OnMouseUp", function() f:StopMovingOrSizing() end)
    self.resizeHandle = resizeHandle

    f:SetScript("OnSizeChanged", function(self, width, height)
        local clampedW = math.max(MIN_WIDTH, math.min(MAX_WIDTH, width))
        local clampedH = math.max(MIN_HEIGHT, math.min(MAX_HEIGHT, height))
        if math.abs(width - clampedW) > 0.5 then self:SetWidth(clampedW) end
        if math.abs(height - clampedH) > 0.5 then self:SetHeight(clampedH) end
        local cur = LootLedger:GetDB()
        if cur then
            local prevW = cur.width or 320
            cur.width = math.floor(clampedW + 0.5)
            cur.height = math.floor(clampedH + 0.5)
            if math.abs(cur.width - prevW) >= 4 then
                LootLedger:Render()
            end
        end
    end)

    self.frame = f
    self.initialized = true

    -- Dedicated event frame so LootLedger works even if Master Auto-Roll is paused!
    local ledgerEvents = CreateFrame("Frame", "ZipTrixGroupLootLedgerEventFrame")
    ledgerEvents:RegisterEvent("START_LOOT_ROLL")
    ledgerEvents:RegisterEvent("CHAT_MSG_LOOT")
    ledgerEvents:RegisterEvent("CHAT_MSG_RAID")
    ledgerEvents:RegisterEvent("CHAT_MSG_RAID_LEADER")
    ledgerEvents:RegisterEvent("CHAT_MSG_RAID_WARNING")
    ledgerEvents:RegisterEvent("CHAT_MSG_SYSTEM")
    ledgerEvents:RegisterEvent("GROUP_ROSTER_UPDATE")
    ledgerEvents:SetScript("OnEvent", function(_, event, arg1)
        if event == "GROUP_ROSTER_UPDATE" then
            RefreshGroupClassCache()
            return
        end
        if not LootLedger:IsEnabled() then return end
        if event == "START_LOOT_ROLL" then
            LootLedger:OnStartLootRoll(arg1)
        elseif event == "CHAT_MSG_LOOT" then
            LootLedger:OnLootMessage(arg1)
        elseif event == "CHAT_MSG_RAID" or event == "CHAT_MSG_RAID_LEADER" or event == "CHAT_MSG_RAID_WARNING" then
            LootLedger:OnRaidMessage(arg1)
        elseif event == "CHAT_MSG_SYSTEM" then
            LootLedger:OnSystemMessage(arg1)
        end
    end)
    self.eventFrame = ledgerEvents

    -- Idle auto-hide ticker (lightweight 2s poll)
    if C_Timer and C_Timer.NewTicker then
        self.idleCheckTicker = C_Timer.NewTicker(2, CheckIdleAutoHide)
    end

    RefreshGroupClassCache()
    self:Render()

    if db.enabled and db.visible then
        self.lastActivityAt = GetTime and GetTime() or 0
        f:Show()
    else
        f:Hide()
    end
end

-- ==========================================
-- Public Controls & Toggles
-- ==========================================
function LootLedger:Show()
    if not self.initialized then self:Initialize() end
    local db = self:GetDB()
    if db then
        db.visible = true
        if not db.enabled then db.enabled = true end
    end
    self.lastActivityAt = GetTime and GetTime() or 0
    self.isFadedOut = false
    if self.frame then
        self.frame:SetAlpha(1)
        self.frame:Show()
    end
    self:Render()
    if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
end

function LootLedger:Hide()
    local db = self:GetDB()
    if db then db.visible = false end
    if self.frame then self.frame:Hide() end
    if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
end

function LootLedger:Toggle()
    if not self.initialized then self:Initialize() end
    if self.frame and self.frame:IsShown() then
        self:Hide()
    else
        self:Show()
    end
end

function LootLedger:SetEnabled(enabled)
    local db = self:GetDB()
    if not db then return end
    db.enabled = enabled and true or false
    if not db.enabled and self.frame then
        self.frame:Hide()
    elseif db.enabled and db.visible and self.frame then
        self:Show()
    end
end

function LootLedger:ToggleWinnersOnly(silent)
    local db = self:GetDB()
    if not db then return end
    db.winnersOnly = not db.winnersOnly
    self:Render()
    if not silent then
        Utils:Print("LootLedger Winners-Only filter " .. (db.winnersOnly and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
    end
end

function LootLedger:ToggleShowPasses(silent)
    local db = self:GetDB()
    if not db then return end
    db.showPasses = not db.showPasses
    self:Render()
    if not silent then
        Utils:Print("LootLedger Show Pass Rolls " .. (db.showPasses and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
    end
end

function LootLedger:ToggleLock(silent)
    local db = self:GetDB()
    if not db then return end
    db.locked = not db.locked
    self:UpdateToolbarVisuals()
    if not silent then
        Utils:Print("LootLedger window " .. (db.locked and "|cffffaa00Locked|r" or "|cff00ff00Unlocked|r"))
    end
end

function LootLedger:ToggleAutoHide(silent)
    local db = self:GetDB()
    if not db then return end
    db.autoHideIdle = not db.autoHideIdle
    self.lastActivityAt = GetTime and GetTime() or 0
    if not silent then
        Utils:Print("LootLedger Idle Auto-Hide " .. (db.autoHideIdle and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r"))
    end
end

function LootLedger:ClearHistory(silent)
    local db = self:GetDB()
    if not db then return end
    wipe(db.history)
    self.activeGargulSession = nil
    self:Render()
    if not silent then
        Utils:Print("LootLedger history cleared.")
    end
end

-- ==========================================
-- Persistent Historical Log Viewer Window (Lazy, Paginated, Searchable)
--   25 items/page so even 500 saved entries (90 days) use minimal RAM.
-- ==========================================
local LOG_PAGE_SIZE = 25
local LOG_MIN_W, LOG_MAX_W = 340, 620
local LOG_MIN_H, LOG_MAX_H = 220, 620

StaticPopupDialogs["ZTGL_CONFIRM_CLEAR_LOG"] = {
    text = "Clear all saved items from your persistent 90-day GroupLoot Log?\n\nThis cannot be undone.",
    button1 = "Clear Log",
    button2 = "Cancel",
    OnAccept = function()
        if ZTGL.LootLedger then
            ZTGL.LootLedger:ClearPersistentLog()
        end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

function LootLedger:ClearPersistentLog(silent)
    local ldb = self:GetLogDB()
    if not ldb then return end
    wipe(ldb.entries)
    self.logPage = 1
    if self.logFrame and self.logFrame:IsShown() then
        self:RenderLog()
    end
    if not silent then
        Utils:Print("GroupLoot persistent Log cleared.")
    end
end

function LootLedger:AcquireLogDivider(index)
    self.logDividerPool = self.logDividerPool or {}
    local tex = self.logDividerPool[index]
    if not tex then
        tex = self.logScrollChild:CreateTexture(nil, "ARTWORK")
        self.logDividerPool[index] = tex
    end
    StyleDividerTexture(tex)
    return tex
end

function LootLedger:AcquireLogHeaderRow(index)
    self.logHeaderPool = self.logHeaderPool or {}
    local row = self.logHeaderPool[index]
    if not row then
        row = CreateFrame("Button", nil, self.logScrollChild)
        row:SetHeight(18)

        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)

        local iconHolder = CreateFrame("Frame", nil, row)
        iconHolder:SetSize(14, 14)
        iconHolder:SetPoint("LEFT", row, "LEFT", 2, 0)
        row.iconHolder = iconHolder

        local icon = iconHolder:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints()
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.icon = icon
        Reg("icons", { texture = icon, parent = iconHolder })

        local meta = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        meta:SetPoint("RIGHT", row, "RIGHT", -2, 0)
        meta:SetJustifyH("RIGHT")
        if meta.SetWordWrap then meta:SetWordWrap(false) end
        row.meta = Reg("fontStrings", meta)

        local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        txt:SetPoint("LEFT", iconHolder, "RIGHT", 5, 0)
        txt:SetPoint("RIGHT", meta, "LEFT", -6, 0)
        txt:SetJustifyH("LEFT")
        if txt.SetWordWrap then txt:SetWordWrap(false) end
        row.text = Reg("fontStrings", txt)

        row:SetScript("OnEnter", function(self)
            if self.itemLink and GameTooltip and LootLedger.logFrame then
                GameTooltip:SetOwner(LootLedger.logFrame, "ANCHOR_LEFT")
                pcall(GameTooltip.SetHyperlink, GameTooltip, self.itemLink)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        row:SetScript("OnClick", function(self, button)
            if not self.itemLink then return end
            if HandleModifiedItemClick and HandleModifiedItemClick(self.itemLink) then
                return
            end
            if SetItemRef then
                local linkData = self.itemLink:match("|H([^|]+)|h")
                if linkData then
                    SetItemRef(linkData, self.itemLink, button, self)
                end
            end
        end)

        self.logHeaderPool[index] = row
    end
    return row
end

function LootLedger:AcquireLogLineRow(index)
    self.logLinePool = self.logLinePool or {}
    local fs = self.logLinePool[index]
    if not fs then
        fs = self.logScrollChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetJustifyH("LEFT")
        if fs.SetWordWrap then fs:SetWordWrap(false) end
        fs = Reg("fontStrings", fs)
        self.logLinePool[index] = fs
    end
    return fs
end

local function FormatLogTimestamp(ts, zone)
    local dateStr = (ts and ts > 0 and date) and date("%m/%d %H:%M", ts) or ""
    if zone and zone ~= "" then
        local shortZone = (#zone > 18) and (zone:sub(1, 16) .. "..") or zone
        return (dateStr ~= "") and (dateStr .. " · " .. shortZone) or shortZone
    end
    return dateStr
end

function LootLedger:EnsureLogFrame()
    if self.logFrame then return self.logFrame end
    local ldb = self:GetLogDB()

    self.logPage = 1
    self.logWinnersOnly = false
    self.logShowPasses = false
    self.logSearchQuery = ""
    self.logHeaderPool = {}
    self.logLinePool = {}
    self.logDividerPool = {}

    local f = CreateFrame("Frame", "ZipTrixGroupLootLedgerLogFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(
        math.max(LOG_MIN_W, math.min(LOG_MAX_W, (ldb and ldb.width) or 430)),
        math.max(LOG_MIN_H, math.min(LOG_MAX_H, (ldb and ldb.height) or 380))
    )
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(LOG_MIN_W, LOG_MIN_H, LOG_MAX_W, LOG_MAX_H)
    elseif f.SetMinResize then
        f:SetMinResize(LOG_MIN_W, LOG_MIN_H)
        f:SetMaxResize(LOG_MAX_W, LOG_MAX_H)
    end
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    table.insert(UISpecialFrames, "ZipTrixGroupLootLedgerLogFrame")

    f.ztgl_shellOpts = { bottomBar = 28 }
    if f.Inset then
        f.Inset:ClearAllPoints()
        f.Inset:SetPoint("TOPLEFT", f, "TOPLEFT", 6, -26)
        f.Inset:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 28)
    end

    f:SetScript("OnShow", function()
        LootLedger:UpdateToolbarVisuals()
    end)
    f:SetScript("OnHide", function()
        LootLedger:UpdateToolbarVisuals()
    end)

    Reg("frames", f)
    if f.Inset then Reg("insets", f.Inset) end
    if f.CloseButton then Reg("closeButtons", f.CloseButton) end

    local chrome = CreateFrame("Frame", nil, f)
    chrome:SetAllPoints(f)
    chrome:SetFrameLevel(f:GetFrameLevel() + 2)

    local logo = chrome:CreateTexture(nil, "OVERLAY")
    logo:SetSize(14, 14)
    logo:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -5)
    logo:SetTexture("Interface\\AddOns\\ZipTrix_GroupLoot\\Assets\\logo-round")

    local titleText = f.TitleText or chrome:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    titleText:ClearAllPoints()
    titleText:SetPoint("LEFT", logo, "RIGHT", 5, 0)
    titleText:SetPoint("RIGHT", f, "TOPRIGHT", -28, -12)
    titleText:SetJustifyH("LEFT")
    if titleText.SetWordWrap then titleText:SetWordWrap(false) end
    self.logTitleText = Reg("fontStrings", titleText)

    local headerDiv = chrome:CreateTexture(nil, "ARTWORK")
    headerDiv:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -25)
    headerDiv:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -25)
    self.logHeaderDivider = headerDiv

    local footerDiv = chrome:CreateTexture(nil, "ARTWORK")
    footerDiv:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 28)
    footerDiv:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, 28)
    self.logFooterDivider = footerDiv

    StyleChromeDivider(headerDiv, true)
    StyleChromeDivider(footerDiv, false)

    -- Search box below header (-31..-51px)
    local searchBox = CreateFrame("EditBox", "ZipTrixGroupLootLedgerLogSearch", f, "InputBoxTemplate")
    searchBox:SetHeight(20)
    searchBox:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -31)
    searchBox:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -31)
    searchBox:SetAutoFocus(false)
    searchBox:SetTextInsets(6, 20, 1, 0)
    Reg("editBoxes", searchBox)

    local placeholder = searchBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    placeholder:SetPoint("LEFT", searchBox, "LEFT", 8, 0)
    placeholder:SetText("Search item, winner, or dungeon...")
    Reg("fontStrings", placeholder)

    searchBox:SetScript("OnTextChanged", function(self)
        local txt = Utils:Trim(self:GetText() or "")
        placeholder:SetShown(txt == "" and not self:HasFocus())
        LootLedger.logSearchQuery = txt:lower()
        LootLedger.logPage = 1
        LootLedger:RenderLog()
    end)
    searchBox:SetScript("OnEditFocusGained", function(self)
        placeholder:Hide()
    end)
    searchBox:SetScript("OnEditFocusLost", function(self)
        placeholder:SetShown(Utils:Trim(self:GetText() or "") == "")
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    self.logSearchBox = searchBox

    -- ScrollFrame body (-58..+32px)
    local scrollFrame = CreateFrame("ScrollFrame", "ZipTrixGroupLootLedgerLogScroll", f, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -58)
    scrollFrame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -28, 32)
    scrollFrame:EnableMouseWheel(true)
    if scrollFrame.ScrollBar then
        Reg("scrollBars", scrollFrame.ScrollBar)
    end

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(380, 260)
    scrollFrame:SetScrollChild(scrollChild)

    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local maxScroll = math.max(0, self:GetVerticalScrollRange() or 0)
        local cur = self:GetVerticalScroll() or 0
        self:SetVerticalScroll(math.max(0, math.min(maxScroll, cur - (delta * 36))))
    end)

    self.logScrollFrame = scrollFrame
    self.logScrollChild = scrollChild

    local emptyText = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    emptyText:SetPoint("CENTER", scrollFrame, "CENTER", 0, 0)
    emptyText:SetWidth(280)
    emptyText:SetJustifyH("CENTER")
    self.logEmptyText = Reg("fontStrings", emptyText)

    -- Footer Band (0..28px): Borderless transparent text controls
    local footer = CreateFrame("Frame", nil, f)
    footer:SetHeight(22)
    footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 3)
    footer:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -20, 3)
    footer:SetFrameLevel(f:GetFrameLevel() + 4)

    local logWinBtn = CreateFooterTextButton(footer, "Win", "Winners Only", "Show only winning rolls in the Log.", function()
        LootLedger.logWinnersOnly = not LootLedger.logWinnersOnly
        LootLedger:RenderLog()
    end)
    logWinBtn:SetPoint("LEFT", footer, "LEFT", 2, 0)
    self.logWinBtn = logWinBtn

    local logPassBtn = CreateFooterTextButton(footer, "Pass", "Show Passes", "Toggle Pass rolls in the Log.", function()
        LootLedger.logShowPasses = not LootLedger.logShowPasses
        LootLedger:RenderLog()
    end)
    logPassBtn:SetPoint("LEFT", logWinBtn, "RIGHT", 10, 0)
    self.logPassBtn = logPassBtn

    local pageText = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pageText:SetPoint("CENTER", footer, "CENTER", 0, 1)
    pageText:SetTextColor(0.80, 0.80, 0.85, 1)
    self.logPageText = Reg("fontStrings", pageText)

    local prevBtn = CreateFooterTextButton(footer, "< Prev", "Previous Page", "View newer log entries.", function()
        if (LootLedger.logPage or 1) > 1 then
            LootLedger.logPage = LootLedger.logPage - 1
            LootLedger:RenderLog()
        end
    end)
    prevBtn:SetPoint("RIGHT", pageText, "LEFT", -6, 0)
    self.logPrevBtn = prevBtn

    local nextBtn = CreateFooterTextButton(footer, "Next >", "Next Page", "View older log entries.", function()
        LootLedger.logPage = (LootLedger.logPage or 1) + 1
        LootLedger:RenderLog()
    end)
    nextBtn:SetPoint("LEFT", pageText, "RIGHT", 6, 0)
    self.logNextBtn = nextBtn

    local clearLogBtn = CreateFooterTextButton(footer, "Clr Log", "Clear Persistent Log", "Permanently erase all saved entries in the 90-day GroupLoot Log.", function()
        StaticPopup_Show("ZTGL_CONFIRM_CLEAR_LOG")
    end)
    clearLogBtn:SetPoint("RIGHT", footer, "RIGHT", 0, 0)
    self.logClearBtn = clearLogBtn

    -- Resize Handle
    local resizeHandle = CreateFrame("Button", nil, f)
    resizeHandle:SetSize(14, 14)
    resizeHandle:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
    resizeHandle:SetFrameLevel(f:GetFrameLevel() + 10)
    resizeHandle:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeHandle:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeHandle:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeHandle:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
    resizeHandle:SetScript("OnMouseUp", function() f:StopMovingOrSizing() end)

    f:SetScript("OnSizeChanged", function(self, width, height)
        local cw = math.max(LOG_MIN_W, math.min(LOG_MAX_W, width))
        local ch = math.max(LOG_MIN_H, math.min(LOG_MAX_H, height))
        if math.abs(width - cw) > 0.5 then self:SetWidth(cw) end
        if math.abs(height - ch) > 0.5 then self:SetHeight(ch) end
        local curLog = LootLedger:GetLogDB()
        if curLog then
            local prevW = curLog.width or 430
            curLog.width = math.floor(cw + 0.5)
            curLog.height = math.floor(ch + 0.5)
            if math.abs(curLog.width - prevW) >= 4 then
                LootLedger:RenderLog()
            end
        end
    end)

    f:Hide()
    self.logFrame = f
    return f
end

function LootLedger:RenderLog()
    if not self.logFrame or not self.logScrollFrame or not self.logScrollChild then return end
    local ldb = self:GetLogDB()
    if not ldb then return end

    local entries = ldb.entries or {}
    local q = self.logSearchQuery or ""
    local matched = {}

    -- Newest first
    for i = #entries, 1, -1 do
        local e = entries[i]
        if type(e) == "table" then
            if q == "" then
                matched[#matched + 1] = e
            else
                local hit = false
                if e.n and e.n:lower():find(q, 1, true) then hit = true end
                if not hit and e.l and e.l:lower():find(q, 1, true) then hit = true end
                if not hit and e.w and e.w:lower():find(q, 1, true) then hit = true end
                if not hit and e.z and e.z:lower():find(q, 1, true) then hit = true end
                if not hit and type(e.r) == "table" then
                    for _, rr in ipairs(e.r) do
                        if type(rr[1]) == "string" and rr[1]:lower():find(q, 1, true) then
                            hit = true
                            break
                        end
                    end
                end
                if hit then matched[#matched + 1] = e end
            end
        end
    end

    local totalMatched = #matched
    local totalPages = math.max(1, math.ceil(totalMatched / LOG_PAGE_SIZE))
    local page = math.max(1, math.min(totalPages, self.logPage or 1))
    self.logPage = page

    if self.logTitleText then
        self.logTitleText:SetText(string.format("|cffffd100LootLedger Log|r |cffcccccc(%d)|r", #entries))
    end
    if self.logPageText then
        self.logPageText:SetText(string.format("%d / %d", page, totalPages))
    end
    SetFooterButtonState(self.logWinBtn, self.logWinnersOnly and "active" or "available")
    SetFooterButtonState(self.logPassBtn, self.logWinnersOnly and "muted" or (self.logShowPasses and "active" or "available"))
    SetFooterButtonState(self.logPrevBtn, (page > 1) and "available" or "muted")
    SetFooterButtonState(self.logNextBtn, (page < totalPages) and "available" or "muted")
    SetFooterButtonState(self.logClearBtn, (#entries > 0) and "available" or "muted")

    local contentW = self.logScrollFrame:GetWidth()
    if not contentW or contentW < 100 then
        contentW = ((self.logFrame:GetWidth() or 430) - 44)
    end
    self.logScrollChild:SetWidth(contentW)

    local startIdx = (page - 1) * LOG_PAGE_SIZE + 1
    local endIdx = math.min(totalMatched, startIdx + LOG_PAGE_SIZE - 1)

    local headerIdx, lineIdx, dividerIdx = 0, 0, 0
    local renderedBlocks = 0
    local yOffset = 2

    for idx = startIdx, endIdx do
        local e = matched[idx]
        local linesToShow = {}
        local hasWinnerLine = false

        for _, rr in ipairs(e.r or {}) do
            local rType = CODE_TO_ROLL_TYPE[rr[3]] or "Need"
            local isWin = rr[5] == 1
            local rollNum = (type(rr[4]) == "number" and rr[4] > 0) and rr[4] or nil
            local entryObj = {
                shortName = rr[1],
                classFile = (rr[2] ~= "") and rr[2] or nil,
                rollType = rType,
                roll = rollNum,
                isWinner = isWin,
            }
            if self.logWinnersOnly then
                if isWin then
                    linesToShow[#linesToShow + 1] = FormatRollLine(entryObj)
                    hasWinnerLine = true
                end
            else
                if rType ~= "Pass" or self.logShowPasses then
                    linesToShow[#linesToShow + 1] = FormatRollLine(entryObj)
                end
            end
        end

        if #linesToShow == 0 then
            if e.w and e.w ~= "" then
                linesToShow[1] = string.format("|cff00ff00Won|r %s |cff00ff00<<|r", ColorizePlayerName(e.w, e.wc))
            elseif e.ap then
                if not self.logWinnersOnly then
                    linesToShow[1] = "|cff777777Everyone passed|r"
                end
            end
        elseif self.logWinnersOnly and not hasWinnerLine and e.w and e.w ~= "" then
            linesToShow[1] = string.format("|cff00ff00Won|r %s |cff00ff00<<|r", ColorizePlayerName(e.w, e.wc))
        end

        if #linesToShow > 0 then
            if renderedBlocks > 0 then
                yOffset = yOffset + 4
                dividerIdx = dividerIdx + 1
                local div = self:AcquireLogDivider(dividerIdx)
                div:ClearAllPoints()
                div:SetPoint("TOPLEFT", self.logScrollChild, "TOPLEFT", 4, -yOffset)
                div:SetPoint("TOPRIGHT", self.logScrollChild, "TOPRIGHT", -4, -yOffset)
                div:Show()
                yOffset = yOffset + 6
            end

            headerIdx = headerIdx + 1
            local hdr = self:AcquireLogHeaderRow(headerIdx)
            hdr:ClearAllPoints()
            hdr:SetPoint("TOPLEFT", self.logScrollChild, "TOPLEFT", 0, -yOffset)
            hdr:SetPoint("TOPRIGHT", self.logScrollChild, "TOPRIGHT", 0, -yOffset)
            hdr.itemLink = e.l
            hdr.meta:SetText("|cff888899" .. FormatLogTimestamp(e.t, e.z) .. "|r")
            if e.ic then
                hdr.icon:SetTexture(e.ic)
                hdr.iconHolder:Show()
                hdr.text:ClearAllPoints()
                hdr.text:SetPoint("LEFT", hdr.iconHolder, "RIGHT", 5, 0)
                hdr.text:SetPoint("RIGHT", hdr.meta, "LEFT", -6, 0)
            else
                hdr.iconHolder:Hide()
                hdr.text:ClearAllPoints()
                hdr.text:SetPoint("LEFT", hdr, "LEFT", 2, 0)
                hdr.text:SetPoint("RIGHT", hdr.meta, "LEFT", -6, 0)
            end
            hdr.text:SetText(e.l or ("|cffffffff[" .. tostring(e.n or "Item") .. "]|r"))
            hdr:Show()
            yOffset = yOffset + 19

            for _, line in ipairs(linesToShow) do
                lineIdx = lineIdx + 1
                local fs = self:AcquireLogLineRow(lineIdx)
                fs:ClearAllPoints()
                fs:SetPoint("TOPLEFT", self.logScrollChild, "TOPLEFT", 12, -yOffset)
                fs:SetPoint("TOPRIGHT", self.logScrollChild, "TOPRIGHT", -2, -yOffset)
                fs:SetText(line)
                fs:Show()
                yOffset = yOffset + 15
            end

            renderedBlocks = renderedBlocks + 1
        end
    end

    for i = headerIdx + 1, #(self.logHeaderPool or {}) do
        self.logHeaderPool[i]:Hide()
    end
    for i = lineIdx + 1, #(self.logLinePool or {}) do
        self.logLinePool[i]:Hide()
    end
    for i = dividerIdx + 1, #(self.logDividerPool or {}) do
        self.logDividerPool[i]:Hide()
    end

    local viewH = self.logScrollFrame:GetHeight() or 240
    self.logScrollChild:SetHeight(math.max(viewH, yOffset + 6))
    self.logScrollFrame:UpdateScrollChildRect()
    self.logScrollFrame:SetVerticalScroll(0)

    if self.logEmptyText then
        if renderedBlocks == 0 then
            if q ~= "" then
                self.logEmptyText:SetText("No matching log entries for \"" .. q .. "\".")
            elseif #entries == 0 then
                self.logEmptyText:SetText("No Group Loot history recorded yet.\n\nDungeon & open-world Group Loot rolls are saved here for up to 90 days (500 items max).\nRaid Gargul rolls are not touched.")
            else
                self.logEmptyText:SetText("No matching entries on this filter.")
            end
            self.logEmptyText:Show()
        else
            self.logEmptyText:Hide()
        end
    end
end

function LootLedger:ShowLog()
    if not self.initialized then self:Initialize() end
    self:PruneLog()
    local f = self:EnsureLogFrame()
    f:Show()
    self:RenderLog()
    self:UpdateToolbarVisuals()
end

function LootLedger:HideLog()
    if self.logFrame then
        self.logFrame:Hide()
    end
    self:UpdateToolbarVisuals()
end

function LootLedger:ToggleLog()
    if self.logFrame and self.logFrame:IsShown() then
        self:HideLog()
    else
        self:ShowLog()
    end
end

-- ==========================================
-- Built-In Interactive Test Demo (/auto ledger test)
-- ==========================================
function LootLedger:RunTestDemo()
    self:Show()
    local db = self:GetDB()
    if not db then return end

    -- Populate realistic class cache for demo characters
    self.classCache["tom riddle"] = "WARLOCK"
    self.classCache["jack sparrow"] = "ROGUE"
    self.classCache["bill nye"] = "MAGE"
    self.classCache["gandalf"] = "PRIEST"
    self.classCache["aragorn"] = "WARRIOR"

    local warglaiveLink = "|cffff8000|Hitem:32837::::::::60:::::::|h[Warglaive of Azzinoth]|h|r"
    local thunderfuryLink = "|cffff8000|Hitem:19019::::::::60:::::::|h[Thunderfury, Blessed Blade of the Windseeker]|h|r"

    Utils:Print("Running LootLedger demo (simulating 2 rolled items — also logged to Log)...")

    self:OnLootMessage("Greed Roll - 12 for " .. warglaiveLink .. " by Tom Riddle |HlootHistory:11157344|h[Loot]|h")
    self:OnLootMessage("Need Roll - 2 for " .. warglaiveLink .. " by Jack Sparrow |HlootHistory:11157344|h[Loot]|h")
    self:OnLootMessage("Need Roll - 10 for " .. warglaiveLink .. " by Bill Nye |HlootHistory:11157344|h[Loot]|h")
    self:OnLootMessage("Gandalf passed on: " .. warglaiveLink)
    self:OnLootMessage("Bill Nye won: " .. warglaiveLink .. " |HlootHistory:11157344|h[Loot]|h")

    C_Timer.After(0.6, function()
        LootLedger:OnLootMessage("Greed Roll - 47 for " .. thunderfuryLink .. " by Tom Riddle |HlootHistory:11157345|h[Loot]|h")
        LootLedger:OnLootMessage("Disenchant Roll - 63 for " .. thunderfuryLink .. " by Gandalf |HlootHistory:11157345|h[Loot]|h")
        LootLedger:OnLootMessage("Greed Roll - 88 for " .. thunderfuryLink .. " by Aragorn |HlootHistory:11157345|h[Loot]|h")
        LootLedger:OnLootMessage("Aragorn won: " .. thunderfuryLink .. " |HlootHistory:11157345|h[Loot]|h")
    end)
end
