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
    msgFrame = nil,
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
local MIN_HEIGHT, MAX_HEIGHT = 130, 520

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
    clean = clean:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    clean = Utils:Trim(clean)
    clean = clean:gsub("%.$", "")
    local short = clean:match("^([^%-]+)") or clean
    return Utils:Trim(short)
end

local function ResolveSelfName(rawName)
    local clean = StripRealm(rawName)
    if clean == "" or clean:lower() == "you" then
        return UnitName("player") or "You"
    end
    return clean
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
-- ==========================================
local function CompileGlobalPattern(fmt)
    if type(fmt) ~= "string" or fmt == "" then return nil end

    -- Strip WoW color codes inside format string so pattern matches both colored/uncolored variants
    local stripped = fmt:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", "")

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
    return mapped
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

    -- Create a plain version with color codes stripped outside the item link for reliable matching
    local plain = msg:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", "")
    local fbPlain = plain:gsub("^|T.-|t%s*", ""):gsub("^%[[^%]]+%]:?%s*", "")
    local P = GetPatterns()

    -- 1. Winner (No-Spam variants with roll type & value first, because they are more specific than "%s won: %s")
    local m
    m = MatchCompiled(P.youWonNoSpamNeed, plain)
    if m then return { kind = "won", rollType = "Need", roll = tonumber(m[1]), player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.youWonNoSpamGreed, plain)
    if m then return { kind = "won", rollType = "Greed", roll = tonumber(m[1]), player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.youWonNoSpamDE, plain)
    if m then return { kind = "won", rollType = "DE", roll = tonumber(m[1]), player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId } end

    m = MatchCompiled(P.wonNoSpamNeed, plain)
    if m then return { kind = "won", rollType = "Need", roll = tonumber(m[2]), player = ResolveSelfName(m[1]), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.wonNoSpamGreed, plain)
    if m then return { kind = "won", rollType = "Greed", roll = tonumber(m[2]), player = ResolveSelfName(m[1]), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.wonNoSpamDE, plain)
    if m then return { kind = "won", rollType = "DE", roll = tonumber(m[2]), player = ResolveSelfName(m[1]), itemLink = itemLink, itemId = itemId } end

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
        return { kind = "won", rollType = fbRt, roll = tonumber(fbRoll), player = ResolveSelfName(fbWinner), itemLink = itemLink, itemId = itemId }
    end

    -- 2. Standard Roll Result Lines ("Need Roll - 10 for [Item] by Bill Nye" etc.)
    m = MatchCompiled(P.rolledNeedBonus, plain) or MatchCompiled(P.rolledNeedMinQ, plain) or MatchCompiled(P.rolledNeed, plain)
    if m then return { kind = "roll", rollType = "Need", roll = tonumber(m[1]), player = ResolveSelfName(m[3]), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.rolledGreed, plain)
    if m then return { kind = "roll", rollType = "Greed", roll = tonumber(m[1]), player = ResolveSelfName(m[3]), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.rolledDE, plain)
    if m then return { kind = "roll", rollType = "DE", roll = tonumber(m[1]), player = ResolveSelfName(m[3]), itemLink = itemLink, itemId = itemId } end

    -- English fallbacks for Roll Result Lines
    local rType, rNum, rPlayer = fbPlain:match("^(%a+)%s+Roll%s*%-%s*(%d+)%s+for%s+.+%s+by%s+(.+)$")
    local rRt = NormalizeRollTypeWord(rType)
    if rRt and rNum and rPlayer then
        rPlayer = rPlayer:gsub("%s*%+.*$", "") -- strip "+ Role Bonus"
        return { kind = "roll", rollType = rRt, roll = tonumber(rNum), player = ResolveSelfName(rPlayer), itemLink = itemLink, itemId = itemId }
    end
    local rPlayer2, rNum2, rType2 = fbPlain:match("^(.+)%s+rolled%s+(%d+)%s+%((%a+)%)%s+for%s+")
    local rRt2 = NormalizeRollTypeWord(rType2)
    if rPlayer2 and rNum2 and rRt2 then
        return { kind = "roll", rollType = rRt2, roll = tonumber(rNum2), player = ResolveSelfName(rPlayer2), itemLink = itemLink, itemId = itemId }
    end

    -- 3. Standard Winner Announcements ("You won: [Item]" / "Bill Nye won: [Item]")
    m = MatchCompiled(P.youWon, plain)
    if m then return { kind = "won", player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.won, plain)
    if m then return { kind = "won", player = ResolveSelfName(m[1]), itemLink = itemLink, itemId = itemId } end

    local wonWho = fbPlain:match("^(.+)%s+won:%s+")
    if wonWho then
        return { kind = "won", player = ResolveSelfName(wonWho), itemLink = itemLink, itemId = itemId }
    end

    -- 4. Everyone Passed
    if MatchCompiled(P.allPassed, plain) or fbPlain:lower():find("everyone passed on:", 1, true) then
        return { kind = "allpassed", itemLink = itemLink, itemId = itemId }
    end

    -- 5. Individual Passes
    if MatchCompiled(P.passedSelf, plain) or MatchCompiled(P.passedSelfAuto, plain) then
        return { kind = "pass", rollType = "Pass", player = ResolveSelfName("You"), itemLink = itemLink, itemId = itemId }
    end
    m = MatchCompiled(P.passedAuto, plain) or MatchCompiled(P.passedAutoF, plain) or MatchCompiled(P.passed, plain)
    if m then
        return { kind = "pass", rollType = "Pass", player = ResolveSelfName(m[1]), itemLink = itemLink, itemId = itemId }
    end
    local passWho = fbPlain:match("^(.+)%s+automatically passed on:") or fbPlain:match("^(.+)%s+passed on:")
    if passWho then
        return { kind = "pass", rollType = "Pass", player = ResolveSelfName(passWho), itemLink = itemLink, itemId = itemId }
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

    m = MatchCompiled(P.selectNeed, plain)
    if m then return { kind = "choice", rollType = "Need", player = ResolveSelfName(m[1]), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.selectGreed, plain)
    if m then return { kind = "choice", rollType = "Greed", player = ResolveSelfName(m[1]), itemLink = itemLink, itemId = itemId } end
    m = MatchCompiled(P.selectDE, plain)
    if m then return { kind = "choice", rollType = "DE", player = ResolveSelfName(m[1]), itemLink = itemLink, itemId = itemId } end

    local selWho, selType = fbPlain:match("^(.+)%s+has selected%s+(%a+)%s+for:")
    local selRt = NormalizeRollTypeWord(selType)
    if selWho and selRt then
        return { kind = "choice", rollType = selRt, player = ResolveSelfName(selWho), itemLink = itemLink, itemId = itemId }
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
            self:NoteActivity(true)
            self:Render()
        end
    elseif parsed.kind == "allpassed" then
        local session = FindOrCreateSession(parsed.itemLink, parsed.itemId, "grouploot", nil, nil)
        if session then
            session.resolved = true
            session.allPassed = true
            self:NoteActivity(true)
            self:Render()
        end
    elseif parsed.kind == "won" then
        local session = FindOrCreateSession(parsed.itemLink, parsed.itemId, "grouploot", nil, parsed.player)
        if session then
            session.resolved = true
            session.winner = StripRealm(parsed.player)
            -- Clear any stale winner flag on this session first
            for _, r in ipairs(session.rolls) do
                r.isWinner = (r.shortName and r.shortName:lower() == session.winner:lower())
            end
            UpsertRollEntry(session, parsed.player, parsed.rollType, parsed.roll, true)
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
-- Rendering Engine (ScrollingMessageFrame)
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
    return string.format("  %s%s|r %s %s%s", style.color, style.label, numStr, coloredName, winSuffix)
end

local function FormatItemHeader(session)
    local iconPrefix = ""
    if session.itemIcon then
        iconPrefix = "|T" .. tostring(session.itemIcon) .. ":13:13:0:0:64:64:4:60:4:60|t "
    end
    local linkText = session.itemLink or ("|cffffffff[" .. tostring(session.itemName or "Item") .. "]|r")
    local sourceTag = (session.source == "gargul") and " |cff967FD2[Raid]|r" or ""
    return iconPrefix .. linkText .. sourceTag
end

function LootLedger:UpdateScrollIndicator()
    if not self.msgFrame or not self.bottomBtn then return end
    local atBottom = self.msgFrame:AtBottom()
    self.bottomBtn:SetShown(not atBottom)
end

function LootLedger:Render()
    if not self.msgFrame then return end
    local db = self:GetDB()
    if not db then return end

    local wasAtBottom = self.msgFrame:AtBottom()
    local prevOffset = self.msgFrame:GetScrollOffset()

    self.msgFrame:Clear()

    local winnersOnly = db.winnersOnly == true
    local showPasses = db.showPasses == true
    local renderedBlocks = 0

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
                -- Fallback if winner was recorded without a roll entry
                table.insert(linesToShow, string.format("  |cff00ff00Won|r %s |cff00ff00<<|r", ColorizePlayerName(session.winner)))
                shouldShowBlock = true
            end
        else
            if #linesToShow > 0 then
                shouldShowBlock = true
            elseif session.allPassed then
                table.insert(linesToShow, "  |cff777777Everyone passed|r")
                shouldShowBlock = true
            elseif not session.resolved then
                table.insert(linesToShow, "  |cff888888Rolling...|r")
                shouldShowBlock = true
            end
        end

        if shouldShowBlock then
            if renderedBlocks > 0 then
                self.msgFrame:AddMessage("|cff3d2452────────────────────────|r")
            end
            self.msgFrame:AddMessage(FormatItemHeader(session))
            for _, line in ipairs(linesToShow) do
                self.msgFrame:AddMessage(line)
            end
            renderedBlocks = renderedBlocks + 1
        end
    end

    if self.emptyText then
        if renderedBlocks == 0 then
            if winnersOnly and #db.history > 0 then
                self.emptyText:SetText("No winning rolls yet.\nUncheck |cff33ff66Win|r to view active rolls.")
            else
                self.emptyText:SetText("LootLedger is listening.\nGroup Loot & Gargul rolls will appear here.\n\nType |cff00ff00/auto ledger test|r to preview.")
            end
            self.emptyText:Show()
        else
            self.emptyText:Hide()
        end
    end

    if wasAtBottom then
        self.msgFrame:ScrollToBottom()
    else
        self.msgFrame:SetScrollOffset(prevOffset)
    end

    self:UpdateToolbarVisuals()
    self:UpdateScrollIndicator()
end

-- ==========================================
-- Floating Window UI Construction
-- ==========================================
local function CreateMiniHeaderButton(parent, width, label, tooltipTitle, tooltipBody, onClick)
    local btn = CreateFrame("Button", nil, parent, "BackdropTemplate")
    btn:SetSize(width, 16)
    btn:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    btn:SetBackdropColor(0.14, 0.14, 0.18, 0.85)
    btn:SetBackdropBorderColor(0.32, 0.32, 0.38, 0.85)

    local txt = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    txt:SetPoint("CENTER", 0, 0)
    txt:SetText(label)
    btn.text = txt

    btn:SetScript("OnClick", onClick)
    btn:SetScript("OnEnter", function(self)
        self:SetBackdropBorderColor(0.64, 0.19, 0.79, 1)
        if GameTooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(tooltipTitle, 1, 0.82, 0)
            if tooltipBody then
                GameTooltip:AddLine(tooltipBody, 0.9, 0.9, 0.95, true)
            end
            GameTooltip:Show()
        end
    end)
    btn:SetScript("OnLeave", function(self)
        LootLedger:UpdateToolbarVisuals()
        if GameTooltip and GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
    return btn
end

function LootLedger:UpdateToolbarVisuals()
    local db = self:GetDB()
    if not db or not self.frame then return end

    if self.titleText then
        local count = #(db.history or {})
        self.titleText:SetText(string.format("%sLoot|rLedger |cff888899(%d)|r", ZTGL.COLOR, count))
    end

    if self.winnersBtn then
        if db.winnersOnly then
            self.winnersBtn:SetBackdropColor(0.08, 0.28, 0.14, 0.95)
            self.winnersBtn:SetBackdropBorderColor(0.20, 0.85, 0.40, 0.95)
            self.winnersBtn.text:SetText("|cff33ff66Win|r")
        else
            self.winnersBtn:SetBackdropColor(0.14, 0.14, 0.18, 0.85)
            self.winnersBtn:SetBackdropBorderColor(0.32, 0.32, 0.38, 0.85)
            self.winnersBtn.text:SetText("|cffaaaaaaWin|r")
        end
    end

    if self.passBtn then
        if db.winnersOnly then
            self.passBtn:SetAlpha(0.35)
        else
            self.passBtn:SetAlpha(1)
        end
        if db.showPasses then
            self.passBtn:SetBackdropColor(0.22, 0.18, 0.30, 0.95)
            self.passBtn:SetBackdropBorderColor(0.64, 0.19, 0.79, 0.95)
            self.passBtn.text:SetText("|cffffffffPass|r")
        else
            self.passBtn:SetBackdropColor(0.14, 0.14, 0.18, 0.85)
            self.passBtn:SetBackdropBorderColor(0.32, 0.32, 0.38, 0.85)
            self.passBtn.text:SetText("|cff888888Pass|r")
        end
    end

    if self.lockBtn then
        if db.locked then
            self.lockBtn:SetBackdropColor(0.30, 0.18, 0.08, 0.95)
            self.lockBtn:SetBackdropBorderColor(0.95, 0.65, 0.15, 0.95)
            self.lockBtn.text:SetText("|cffffaa22Lock|r")
        else
            self.lockBtn:SetBackdropColor(0.14, 0.14, 0.18, 0.85)
            self.lockBtn:SetBackdropBorderColor(0.32, 0.32, 0.38, 0.85)
            self.lockBtn.text:SetText("|cffaaaaaaLock|r")
        end
    end

    if self.clearBtn then
        self.clearBtn:SetBackdropColor(0.14, 0.14, 0.18, 0.85)
        self.clearBtn:SetBackdropBorderColor(0.32, 0.32, 0.38, 0.85)
    end

    if self.closeBtn then
        self.closeBtn:SetBackdropColor(0.22, 0.10, 0.12, 0.85)
        self.closeBtn:SetBackdropBorderColor(0.45, 0.22, 0.24, 0.85)
    end

    if self.resizeHandle then
        self.resizeHandle:SetShown(not db.locked)
    end

    if db.locked then
        self.frame:SetBackdropBorderColor(0.24, 0.24, 0.28, 0.80)
    else
        self.frame:SetBackdropBorderColor(0.64, 0.19, 0.79, 0.75)
    end
end

function LootLedger:Initialize()
    if self.initialized then return end
    local db = self:GetDB()
    if not db then return end

    -- Resume nextSessionId from saved history
    local maxId = 0
    for _, s in ipairs(db.history) do
        if type(s.id) == "number" and s.id > maxId then
            maxId = s.id
        end
    end
    self.nextSessionId = maxId + 1

    local f = CreateFrame("Frame", "ZipTrixGroupLootLedgerFrame", UIParent, "BackdropTemplate")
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

    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    f:SetBackdropColor(0.05, 0.05, 0.07, 0.86)
    f:SetBackdropBorderColor(0.64, 0.19, 0.79, 0.75)

    -- Header Bar (Drag handle)
    local header = CreateFrame("Frame", nil, f, "BackdropTemplate")
    header:SetHeight(24)
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
    header:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
    })
    header:SetBackdropColor(0.10, 0.08, 0.14, 0.94)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function()
        local cur = LootLedger:GetDB()
        if cur and not cur.locked then
            f:StartMoving()
        end
    end)
    header:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        local cur = LootLedger:GetDB()
        if cur then
            local pt, _, relPt, x, y = f:GetPoint(1)
            cur.point = pt or "RIGHT"
            cur.relPoint = relPt or "RIGHT"
            cur.x = math.floor((x or 0) + 0.5)
            cur.y = math.floor((y or 0) + 0.5)
        end
    end)
    self.header = header

    -- Divider under header
    local divider = f:CreateTexture(nil, "ARTWORK")
    divider:SetHeight(1)
    divider:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
    divider:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, 0)
    divider:SetColorTexture(0.64, 0.19, 0.79, 0.45)

    -- Logo & Title
    local logo = header:CreateTexture(nil, "OVERLAY")
    logo:SetSize(14, 14)
    logo:SetPoint("LEFT", header, "LEFT", 6, 0)
    logo:SetTexture("Interface\\AddOns\\ZipTrix_GroupLoot\\Assets\\logo-round")

    local titleText = header:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    titleText:SetPoint("LEFT", logo, "RIGHT", 5, 0)
    titleText:SetJustifyH("LEFT")
    self.titleText = titleText

    -- Header Buttons (right-to-left)
    local closeBtn = CreateMiniHeaderButton(header, 18, "|cffff6666X|r", "Hide LootLedger", "Close the floating LootLedger window. Reopen with /auto ledger.", function()
        LootLedger:Hide()
    end)
    closeBtn:SetPoint("RIGHT", header, "RIGHT", -4, 0)
    self.closeBtn = closeBtn

    local clearBtn = CreateMiniHeaderButton(header, 28, "|cffccccccClr|r", "Clear History", "Clear all saved items from the LootLedger.", function()
        LootLedger:ClearHistory()
    end)
    clearBtn:SetPoint("RIGHT", closeBtn, "LEFT", -3, 0)
    self.clearBtn = clearBtn

    local lockBtn = CreateMiniHeaderButton(header, 32, "Lock", "Lock / Unlock Window", "Prevent accidentally moving or resizing the LootLedger window.", function()
        LootLedger:ToggleLock()
    end)
    lockBtn:SetPoint("RIGHT", clearBtn, "LEFT", -3, 0)
    self.lockBtn = lockBtn

    local passBtn = CreateMiniHeaderButton(header, 34, "Pass", "Show / Hide Passes", "Toggle displaying Pass rolls in the LootLedger.", function()
        LootLedger:ToggleShowPasses()
    end)
    passBtn:SetPoint("RIGHT", lockBtn, "LEFT", -3, 0)
    self.passBtn = passBtn

    local winnersBtn = CreateMiniHeaderButton(header, 30, "Win", "Winners Only Filter", "Show only winning rolls and hide all other rolls.", function()
        LootLedger:ToggleWinnersOnly()
    end)
    winnersBtn:SetPoint("RIGHT", passBtn, "LEFT", -3, 0)
    self.winnersBtn = winnersBtn

    -- ScrollingMessageFrame body
    local msgFrame = CreateFrame("ScrollingMessageFrame", "ZipTrixGroupLootLedgerScroll", f)
    msgFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -30)
    msgFrame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 12)
    msgFrame:SetFontObject(ChatFontNormal)
    local fontPath, fontSize, fontFlags = msgFrame:GetFont()
    if fontPath then
        msgFrame:SetFont(fontPath, math.max(11, (fontSize or 12) - 1), fontFlags or "")
    end
    msgFrame:SetJustifyH("LEFT")
    msgFrame:SetFading(false)
    msgFrame:SetMaxLines(1000)
    msgFrame:SetInsertMode("BOTTOM")
    msgFrame:SetSpacing(2)
    msgFrame:SetHyperlinksEnabled(true)
    msgFrame:EnableMouseWheel(true)

    msgFrame:SetScript("OnMouseWheel", function(self, delta)
        if IsShiftKeyDown() then
            if delta > 0 then self:ScrollToTop() else self:ScrollToBottom() end
        else
            for _ = 1, 3 do
                if delta > 0 then self:ScrollUp() else self:ScrollDown() end
            end
        end
        LootLedger:UpdateScrollIndicator()
    end)

    msgFrame:SetScript("OnHyperlinkEnter", function(self, linkData)
        if not linkData or not GameTooltip then return end
        local linkType = linkData:match("^(%a+):")
        if linkType == "item" or linkType == "enchant" or linkType == "spell" then
            GameTooltip:SetOwner(f, "ANCHOR_LEFT")
            pcall(GameTooltip.SetHyperlink, GameTooltip, linkData)
            GameTooltip:Show()
        end
    end)

    msgFrame:SetScript("OnHyperlinkLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    msgFrame:SetScript("OnHyperlinkClick", function(self, linkData, text, button)
        if SetItemRef then
            SetItemRef(linkData, text, button, self)
        end
    end)
    self.msgFrame = msgFrame

    -- Empty state hint
    local emptyText = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    emptyText:SetPoint("CENTER", msgFrame, "CENTER", 0, 0)
    emptyText:SetWidth(220)
    emptyText:SetJustifyH("CENTER")
    self.emptyText = emptyText

    -- "↓ Latest" jump-to-bottom button (visible only when scrolled up)
    local bottomBtn = CreateFrame("Button", nil, f, "BackdropTemplate")
    bottomBtn:SetSize(58, 18)
    bottomBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -18, 6)
    bottomBtn:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = 1,
    })
    bottomBtn:SetBackdropColor(0.22, 0.08, 0.30, 0.92)
    bottomBtn:SetBackdropBorderColor(0.64, 0.19, 0.79, 0.95)
    local bTxt = bottomBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bTxt:SetPoint("CENTER", 0, 0)
    bTxt:SetText("v Latest")
    bottomBtn:SetScript("OnClick", function()
        msgFrame:ScrollToBottom()
        LootLedger:UpdateScrollIndicator()
    end)
    bottomBtn:Hide()
    self.bottomBtn = bottomBtn

    -- Resize Handle
    local resizeHandle = CreateFrame("Button", nil, f)
    resizeHandle:SetSize(14, 14)
    resizeHandle:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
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
            cur.width = math.floor(clampedW + 0.5)
            cur.height = math.floor(clampedH + 0.5)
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

    Utils:Print("Running LootLedger demo (simulating 2 rolled items)...")

    self:OnLootMessage("Greed Roll - 12 for " .. warglaiveLink .. " by Tom Riddle")
    self:OnLootMessage("Need Roll - 2 for " .. warglaiveLink .. " by Jack Sparrow")
    self:OnLootMessage("Need Roll - 10 for " .. warglaiveLink .. " by Bill Nye")
    self:OnLootMessage("Gandalf passed on: " .. warglaiveLink)
    self:OnLootMessage("Bill Nye won: " .. warglaiveLink)

    C_Timer.After(0.6, function()
        LootLedger:OnLootMessage("Greed Roll - 47 for " .. thunderfuryLink .. " by Tom Riddle")
        LootLedger:OnLootMessage("Disenchant Roll - 63 for " .. thunderfuryLink .. " by Gandalf")
        LootLedger:OnLootMessage("Greed Roll - 88 for " .. thunderfuryLink .. " by Aragorn")
        LootLedger:OnLootMessage("Aragorn won: " .. thunderfuryLink)
    end)
end
