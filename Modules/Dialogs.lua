local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- Dialogs & Blizzard Options Panel
--   1. Profile Manager (New / Rename / Copy / Delete / Class Tag)
--   2. Predefined Class / Role / Spec Wishlist Browser
--   3. Import / Export Dialog
--   4. Blizzard Settings -> AddOns -> ZipTrix GroupLoot
-- ==========================================
local Dialogs = {}
ZTGL.Dialogs = Dialogs

local function Reg(kind, obj)
    if ZTGL.Interface and ZTGL.Interface.RegisterWidget then
        return ZTGL.Interface.RegisterWidget(kind, obj)
    end
    return obj
end

local function CreateBaseDialog(globalName, titleStr, width, height)
    local f = CreateFrame("Frame", globalName, UIParent, "BasicFrameTemplateWithInset")
    f:Hide()
    f:SetFrameStrata("DIALOG")
    f:SetSize(width, height)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    table.insert(UISpecialFrames, globalName)

    local title = f.TitleText or f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:ClearAllPoints()
    title:SetPoint("TOPLEFT", f.TitleBg or f, "TOPLEFT", 10, -5)
    title:SetText(ZTGL.COLOR .. "ZipTrix|r " .. titleStr)
    f.customTitle = title

    Reg("frames", f)
    if f.Inset then Reg("insets", f.Inset) end
    if f.CloseButton then Reg("closeButtons", f.CloseButton) end
    Reg("fontStrings", title)
    return f
end

-- ==========================================
-- 1. Profile Manager Dialog
-- ==========================================
function Dialogs:ShowProfileManager()
    if not self.profileFrame then
        local f = CreateBaseDialog("ZipTrixGroupLootProfilesFrame", "Profile Manager", 420, 390)
        self.profileFrame = f

        local _, playerClassFile = Utils:GetPlayerClassInfo()
        f.selectedClassTag = playerClassFile

        local createLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        createLabel:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -32)
        createLabel:SetText("Create New Custom List / Profile:")

        local nameBox = CreateFrame("EditBox", "ZipTrixGroupLootNewProfileBox", f, "InputBoxTemplate")
        nameBox:SetSize(185, 22)
        nameBox:SetPoint("TOPLEFT", createLabel, "BOTTOMLEFT", 4, -6)
        nameBox:SetAutoFocus(false)
        nameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        f.nameBox = Reg("editBoxes", nameBox)

        local classBtn = CreateFrame("Button", "ZipTrixGroupLootNewProfileClassBtn", f, "UIPanelButtonTemplate")
        classBtn:SetSize(95, 22)
        classBtn:SetPoint("LEFT", nameBox, "RIGHT", 6, 0)
        f.classBtn = Reg("buttons", classBtn)

        local function UpdateClassBtnLabel()
            local hex = Utils:GetClassColorHex(f.selectedClassTag)
            classBtn:SetText("|cff" .. hex .. Utils:GetClassLabel(f.selectedClassTag) .. "|r")
        end
        UpdateClassBtnLabel()

        classBtn:SetScript("OnClick", function()
            local idx = 1
            for i, c in ipairs(Utils.CLASSES) do
                if c.file == f.selectedClassTag then idx = i break end
            end
            idx = (idx % #Utils.CLASSES) + 1
            f.selectedClassTag = Utils.CLASSES[idx].file
            UpdateClassBtnLabel()
        end)
        classBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Profile Class Tag", 1, 0.82, 0)
            GameTooltip:AddLine("Click to cycle class tag. Tagging a profile helps prevent rolling on another class's gear.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        classBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        local createBtn = CreateFrame("Button", "ZipTrixGroupLootCreateProfileBtn", f, "UIPanelButtonTemplate")
        createBtn:SetSize(84, 22)
        createBtn:SetPoint("LEFT", classBtn, "RIGHT", 6, 0)
        createBtn:SetText("Create")
        Reg("buttons", createBtn)

        local function DoCreate()
            local name = Utils:Trim(nameBox:GetText() or "")
            local ok, err = ZTGL.DB:CreateProfile(name, f.selectedClassTag)
            if ok then
                nameBox:SetText("")
                nameBox:ClearFocus()
                ZTGL.DB:SetActiveProfile(name)
                if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
                Dialogs:RefreshProfileManager()
            else
                Utils:Print("|cffff4040" .. tostring(err) .. "|r")
            end
        end
        createBtn:SetScript("OnClick", DoCreate)
        nameBox:SetScript("OnEnterPressed", DoCreate)

        -- Rename active profile row
        local renameLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        renameLabel:SetPoint("TOPLEFT", nameBox, "BOTTOMLEFT", -4, -10)
        renameLabel:SetText("Rename Active Profile:")

        local renameBox = CreateFrame("EditBox", "ZipTrixGroupLootRenameProfileBox", f, "InputBoxTemplate")
        renameBox:SetSize(210, 22)
        renameBox:SetPoint("TOPLEFT", renameLabel, "BOTTOMLEFT", 4, -4)
        renameBox:SetAutoFocus(false)
        renameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        f.renameBox = Reg("editBoxes", renameBox)

        local renameBtn = CreateFrame("Button", "ZipTrixGroupLootRenameBtn", f, "UIPanelButtonTemplate")
        renameBtn:SetSize(78, 22)
        renameBtn:SetPoint("LEFT", renameBox, "RIGHT", 6, 0)
        renameBtn:SetText("Rename")
        Reg("buttons", renameBtn)

        local copyBtn = CreateFrame("Button", "ZipTrixGroupLootCopyBtn", f, "UIPanelButtonTemplate")
        copyBtn:SetSize(78, 22)
        copyBtn:SetPoint("LEFT", renameBtn, "RIGHT", 6, 0)
        copyBtn:SetText("Duplicate")
        Reg("buttons", copyBtn)

        renameBtn:SetScript("OnClick", function()
            local oldName = ZTGL.DB:GetActiveProfileName()
            local newName = Utils:Trim(renameBox:GetText() or "")
            local ok, err = ZTGL.DB:RenameProfile(oldName, newName)
            if ok then
                renameBox:ClearFocus()
                Utils:Print("Renamed profile to |cffffd100" .. newName .. "|r.")
                if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
                Dialogs:RefreshProfileManager()
            else
                Utils:Print("|cffff4040" .. tostring(err) .. "|r")
            end
        end)

        copyBtn:SetScript("OnClick", function()
            local srcName = ZTGL.DB:GetActiveProfileName()
            local base = Utils:Trim(renameBox:GetText() or "")
            if base == "" or base == srcName then
                base = srcName .. " Copy"
            end
            local ok, err = ZTGL.DB:CopyProfile(srcName, base)
            if ok then
                ZTGL.DB:SetActiveProfile(base)
                if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
                Dialogs:RefreshProfileManager()
            else
                Utils:Print("|cffff4040" .. tostring(err) .. "|r")
            end
        end)

        -- Scroll list of saved profiles
        local scroll = CreateFrame("ScrollFrame", "ZipTrixGroupLootProfilesScroll", f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -138)
        scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -32, 14)
        if scroll.ScrollBar then Reg("scrollBars", scroll.ScrollBar) end

        local content = CreateFrame("Frame", nil, scroll)
        content:SetSize(360, 200)
        scroll:SetScrollChild(content)
        f.scroll = scroll
        f.content = content
        f.rows = {}
    end

    self:RefreshProfileManager()
    self.profileFrame:Show()
end

function Dialogs:RefreshProfileManager()
    local f = self.profileFrame
    if not f then return end

    local activeName = ZTGL.DB:GetActiveProfileName()
    f.renameBox:SetText(activeName or "")

    for _, row in ipairs(f.rows) do row:Hide() end

    local names = ZTGL.DB:GetProfileNames(true)
    local rowH = 28
    for i, name in ipairs(names) do
        local prof = ZTGL.DB:GetProfile(name)
        local row = f.rows[i]
        if not row then
            row = CreateFrame("Frame", nil, f.content)
            row:SetSize(360, rowH)

            row.bg = row:CreateTexture(nil, "BACKGROUND")
            row.bg:SetAllPoints()

            row.selectBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
            row.selectBtn:SetSize(56, 22)
            row.selectBtn:SetPoint("LEFT", row, "LEFT", 4, 0)
            Reg("buttons", row.selectBtn)

            row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            row.label:SetPoint("LEFT", row.selectBtn, "RIGHT", 8, 0)
            row.label:SetWidth(190)
            row.label:SetJustifyH("LEFT")
            row.label:SetWordWrap(false)

            row.tagBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
            row.tagBtn:SetSize(64, 20)
            row.tagBtn:SetPoint("RIGHT", row, "RIGHT", -34, 0)
            Reg("buttons", row.tagBtn)

            row.delBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
            row.delBtn:SetSize(26, 20)
            row.delBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
            row.delBtn:SetText("X")
            Reg("buttons", row.delBtn)

            f.rows[i] = row
        end

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", f.content, "TOPLEFT", 0, -((i - 1) * (rowH + 2)))
        local isActive = (name == activeName)
        row.bg:SetColorTexture(isActive and 0.25 or 0.08, isActive and 0.10 or 0.08, isActive and 0.35 or 0.08, 0.55)

        row.selectBtn:SetText(isActive and "|cff00ff00Active|r" or "Use")
        row.selectBtn:SetEnabled(not isActive)
        row.selectBtn:SetScript("OnClick", function()
            ZTGL.DB:SetActiveProfile(name)
            if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
            Dialogs:RefreshProfileManager()
        end)

        local count = prof and Utils:CountTable(prof.rules) or 0
        local gqBadge = (prof and prof.sourceMeta and prof.sourceMeta.provider == "GearQuestForever") and " |cff00ccff[GQ]|r" or ""
        row.label:SetText(string.format("%s |cff888888(%d)|r%s", name, count, gqBadge))

        local hex = Utils:GetClassColorHex(prof and prof.classTag)
        row.tagBtn:SetText("|cff" .. hex .. Utils:GetClassLabel(prof and prof.classTag) .. "|r")
        row.tagBtn:SetScript("OnClick", function()
            if not prof then return end
            local idx = 1
            for ci, c in ipairs(Utils.CLASSES) do
                if c.file == prof.classTag then idx = ci break end
            end
            idx = (idx % #Utils.CLASSES) + 1
            prof.classTag = Utils.CLASSES[idx].file
            if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
            Dialogs:RefreshProfileManager()
        end)

        row.delBtn:SetEnabled(#names > 1)
        row.delBtn:SetScript("OnClick", function()
            local ok, err = ZTGL.DB:DeleteProfile(name)
            if ok then
                Utils:Print("Deleted profile |cffffd100" .. name .. "|r.")
                if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
                Dialogs:RefreshProfileManager()
            else
                Utils:Print("|cffff4040" .. tostring(err) .. "|r")
            end
        end)

        row:Show()
    end

    f.content:SetHeight(math.max(100, #names * (rowH + 2) + 8))
    f.scroll:UpdateScrollChildRect()
end

-- ==========================================
-- 2. GearQuestForever Import & Spec Wishlists Browser
-- ==========================================
function Dialogs:ShowPresetsDialog()
    if not self.presetsFrame then
        local f = CreateBaseDialog("ZipTrixGroupLootPresetsFrame", "GearQuestForever & Spec Lists", 500, 450)
        self.presetsFrame = f

        local _, playerClassFile = Utils:GetPlayerClassInfo()
        f.filterClass = playerClassFile
        f.gqMode = "bis60"

        local statusLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        statusLine:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -30)
        statusLine:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -30)
        statusLine:SetJustifyH("LEFT")
        f.statusLine = statusLine

        local filterLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        filterLabel:SetPoint("TOPLEFT", statusLine, "BOTTOMLEFT", 0, -8)
        filterLabel:SetText("Class:")

        local filterBtn = CreateFrame("Button", "ZipTrixGroupLootPresetFilterBtn", f, "UIPanelButtonTemplate")
        filterBtn:SetSize(96, 22)
        filterBtn:SetPoint("LEFT", filterLabel, "RIGHT", 6, 0)
        f.filterBtn = Reg("buttons", filterBtn)

        local showAllBtn = CreateFrame("Button", "ZipTrixGroupLootPresetAllBtn", f, "UIPanelButtonTemplate")
        showAllBtn:SetSize(46, 22)
        showAllBtn:SetPoint("LEFT", filterBtn, "RIGHT", 4, 0)
        showAllBtn:SetText("All")
        Reg("buttons", showAllBtn)

        local modeBtn = CreateFrame("Button", "ZipTrixGroupLootPresetModeBtn", f, "UIPanelButtonTemplate")
        modeBtn:SetSize(166, 22)
        modeBtn:SetPoint("LEFT", showAllBtn, "RIGHT", 6, 0)
        f.modeBtn = Reg("buttons", modeBtn)

        local updateAllBtn = CreateFrame("Button", "ZipTrixGroupLootPresetUpdateAllBtn", f, "UIPanelButtonTemplate")
        updateAllBtn:SetSize(90, 22)
        updateAllBtn:SetPoint("LEFT", modeBtn, "RIGHT", 6, 0)
        updateAllBtn:SetText("|cff00ff88Update All|r")
        Reg("buttons", updateAllBtn)

        local MODE_SHORT = {
            bis60    = "Mode: L60 BiS Drops",
            level    = "Mode: Current Level",
            allDrops = "Mode: All L55-60 Drops",
        }

        local function UpdateControls()
            local hex = Utils:GetClassColorHex(f.filterClass)
            filterBtn:SetText("|cff" .. hex .. Utils:GetClassLabel(f.filterClass) .. "|r")
            modeBtn:SetText(MODE_SHORT[f.gqMode] or MODE_SHORT.bis60)

            local gq = ZTGL.GearQuestSync
            if gq and gq:IsAvailable() then
                local rev, ver = gq:GetLiveVersion()
                statusLine:SetText(string.format("|cff00ff00GearQuestForever v%s Detected|r (rev %s) — importing live faction-accurate spec drops.",
                    tostring(ver or "?"), tostring(rev or "?")))
            else
                statusLine:SetText("|cffffaa00GearQuestForever not loaded|r — using packaged L60 presets (rev " .. tostring(ZTGL.Presets.GQ_REVISION or "?") .. ").")
            end
            Dialogs:RefreshPresetsDialog()
        end
        f.UpdateControls = UpdateControls

        filterBtn:SetScript("OnClick", function()
            local idx = 1
            for i, c in ipairs(Utils.CLASSES) do
                if c.file == f.filterClass then idx = i break end
            end
            idx = (idx % #Utils.CLASSES) + 1
            f.filterClass = Utils.CLASSES[idx].file
            UpdateControls()
        end)
        showAllBtn:SetScript("OnClick", function()
            f.filterClass = "ANY"
            UpdateControls()
        end)
        modeBtn:SetScript("OnClick", function()
            local order = { "bis60", "level", "allDrops" }
            local idx = 1
            for i, id in ipairs(order) do
                if id == f.gqMode then idx = i break end
            end
            f.gqMode = order[(idx % #order) + 1]
            UpdateControls()
        end)
        modeBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("GearQuestForever Import Mode", 1, 0.82, 0)
            GameTooltip:AddLine("• L60 BiS Drops: Top Level 60 BiS & Raid/Dungeon drops (recommended).", 1, 1, 1, true)
            GameTooltip:AddLine("• Current Level: Dungeon drops matching your character's current level.", 1, 1, 1, true)
            GameTooltip:AddLine("• All L55-60 Drops: Broader endgame dungeon + raid loot table.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        modeBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        updateAllBtn:SetScript("OnClick", function()
            if ZTGL.GearQuestSync then
                ZTGL.GearQuestSync:UpdateAllLinkedProfiles()
            end
        end)
        updateAllBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Verify & Update All Linked Profiles", 1, 0.82, 0)
            GameTooltip:AddLine("Checks every GearQuestForever-linked profile against the latest live GearQuestForever data and adds any new/updated items while preserving PASSes.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        updateAllBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        local scroll = CreateFrame("ScrollFrame", "ZipTrixGroupLootPresetsScroll", f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -78)
        scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -32, 14)
        if scroll.ScrollBar then Reg("scrollBars", scroll.ScrollBar) end

        local content = CreateFrame("Frame", nil, scroll)
        content:SetSize(440, 300)
        scroll:SetScrollChild(content)
        f.scroll = scroll
        f.content = content
        f.rows = {}
    end

    self.presetsFrame.UpdateControls()
    self.presetsFrame:Show()
end

function Dialogs:RefreshPresetsDialog()
    local f = self.presetsFrame
    if not f then return end

    for _, r in ipairs(f.rows) do r:Hide() end

    local list = ZTGL.Presets:GetForClass(f.filterClass)
    local rowH = 56
    local gq = ZTGL.GearQuestSync

    local function ResolveRulesAndMeta(preset)
        local mode = f.gqMode or "bis60"
        if gq and gq:IsAvailable() and preset.specId then
            local liveRules, stats = gq:ExtractSpecRules(preset.classTag, preset.specId, mode)
            if liveRules and stats and stats.total > 0 then
                return liveRules, {
                    provider = "GearQuestForever",
                    classTag = preset.classTag,
                    specId = preset.specId,
                    mode = mode,
                    revision = stats.revision,
                    addonVersion = stats.addonVersion,
                    lastSynced = time and time() or 0,
                }, stats.total, true
            end
        end
        return preset.rules, {
            provider = "GearQuestForever",
            classTag = preset.classTag,
            specId = preset.specId,
            mode = preset.gqMode or "bis60",
            revision = preset.gqRevision or ZTGL.Presets.GQ_REVISION,
            lastSynced = 0,
        }, Utils:CountTable(preset.rules), false
    end

    for i, preset in ipairs(list) do
        local row = f.rows[i]
        if not row then
            row = CreateFrame("Frame", nil, f.content)
            row:SetSize(440, rowH)

            row.bg = row:CreateTexture(nil, "BACKGROUND")
            row.bg:SetAllPoints()

            row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 8, -6)
            row.title:SetJustifyH("LEFT")

            row.desc = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            row.desc:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -4)
            row.desc:SetWidth(285)
            row.desc:SetJustifyH("LEFT")
            row.desc:SetTextColor(0.75, 0.75, 0.78)

            row.newBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
            row.newBtn:SetSize(78, 22)
            row.newBtn:SetPoint("TOPRIGHT", row, "TOPRIGHT", -6, -6)
            row.newBtn:SetText("New List")
            Reg("buttons", row.newBtn)

            row.mergeBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
            row.mergeBtn:SetSize(78, 22)
            row.mergeBtn:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -6, 6)
            row.mergeBtn:SetText("Merge")
            Reg("buttons", row.mergeBtn)

            f.rows[i] = row
        end

        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", f.content, "TOPLEFT", 0, -((i - 1) * (rowH + 4)))
        row.bg:SetColorTexture(i % 2 == 0 and 0.11 or 0.07, i % 2 == 0 and 0.11 or 0.07, i % 2 == 0 and 0.13 or 0.09, 0.65)

        local hex = Utils:GetClassColorHex(preset.classTag)
        local itemCount = Utils:CountTable(preset.rules)
        row.title:SetText(string.format("|cff%s%s|r  |cffaaaaaa(%s • %d items)|r", hex, preset.name, preset.role or "Spec", itemCount))
        row.desc:SetText(preset.description or "")

        row.newBtn:SetScript("OnClick", function()
            local rulesToUse, meta, count, isLive = ResolveRulesAndMeta(preset)
            local baseName = preset.name
            if f.gqMode == "level" then
                baseName = baseName .. " (Lvl " .. tostring(UnitLevel("player") or 60) .. ")"
            elseif f.gqMode == "allDrops" then
                baseName = baseName .. " (All)"
            end
            local candidate = baseName
            local suffix = 2
            while ZTGL.DB:GetProfile(candidate) do
                candidate = baseName .. " (" .. suffix .. ")"
                suffix = suffix + 1
            end
            local ok, err = ZTGL.DB:CreateProfile(candidate, preset.classTag, rulesToUse, preset.description, meta)
            if ok then
                ZTGL.DB:SetActiveProfile(candidate)
                Utils:Print(string.format("Created profile |cffffd100%s|r (%d items, %s).",
                    candidate, count, isLive and "live GearQuestForever" or "packaged preset"))
                if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
                f:Hide()
            else
                Utils:Print("|cffff4040" .. tostring(err) .. "|r")
            end
        end)

        row.mergeBtn:SetScript("OnClick", function()
            local rulesToUse, meta, _, isLive = ResolveRulesAndMeta(preset)
            local activeProf = ZTGL.DB:GetActiveProfile()
            local added = ZTGL.DB:MergeRulesIntoActive(rulesToUse, false)
            if activeProf and not activeProf.sourceMeta then
                activeProf.sourceMeta = meta
            end
            Utils:Print(string.format("Merged |cff%s%s|r into |cffffd100%s|r (%d new items added, %s).",
                hex, preset.name, ZTGL.DB:GetActiveProfileName(), added, isLive and "live GearQuestForever" or "packaged preset"))
            if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
            f:Hide()
        end)

        row:Show()
    end

    f.content:SetHeight(math.max(100, #list * (rowH + 4) + 10))
    f.scroll:UpdateScrollChildRect()
end

-- ==========================================
-- 3. Import / Export Dialog
-- ==========================================
function Dialogs:ShowImportExportDialog()
    if not self.impExpFrame then
        local f = CreateBaseDialog("ZipTrixGroupLootImportFrame", "Import / Export List", 450, 360)
        self.impExpFrame = f

        local info = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        info:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -30)
        info:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -30)
        info:SetJustifyH("LEFT")
        info:SetText("Copy the exported string to share, or paste a ZTGL1 string, item links, or item IDs (e.g. '19379 ms') below.")

        local nameLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        nameLabel:SetPoint("TOPLEFT", info, "BOTTOMLEFT", 0, -10)
        nameLabel:SetText("New Profile Name (optional):")

        local nameBox = CreateFrame("EditBox", "ZipTrixGroupLootImportNameBox", f, "InputBoxTemplate")
        nameBox:SetSize(220, 20)
        nameBox:SetPoint("LEFT", nameLabel, "RIGHT", 8, 0)
        nameBox:SetAutoFocus(false)
        nameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        f.nameBox = Reg("editBoxes", nameBox)

        -- Scrollable MultiLine EditBox container
        local boxBg = CreateFrame("Frame", nil, f, "BackdropTemplate")
        boxBg:SetPoint("TOPLEFT", nameLabel, "BOTTOMLEFT", 0, -10)
        boxBg:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 46)
        boxBg:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = false, edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        boxBg:SetBackdropColor(0.05, 0.05, 0.07, 0.92)
        boxBg:SetBackdropBorderColor(0.4, 0.4, 0.45, 0.9)

        local scroll = CreateFrame("ScrollFrame", "ZipTrixGroupLootImportScroll", boxBg, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", boxBg, "TOPLEFT", 6, -6)
        scroll:SetPoint("BOTTOMRIGHT", boxBg, "BOTTOMRIGHT", -26, 6)
        if scroll.ScrollBar then Reg("scrollBars", scroll.ScrollBar) end

        local editBox = CreateFrame("EditBox", "ZipTrixGroupLootImportEditBox", scroll)
        editBox:SetMultiLine(true)
        editBox:SetWidth(380)
        editBox:SetFontObject("ChatFontNormal")
        editBox:SetAutoFocus(false)
        editBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        scroll:SetScrollChild(editBox)
        f.editBox = editBox

        boxBg:SetScript("OnMouseDown", function() editBox:SetFocus() end)

        -- Action Buttons
        local exportBtn = CreateFrame("Button", "ZipTrixGroupLootExportBtn", f, "UIPanelButtonTemplate")
        exportBtn:SetSize(116, 24)
        exportBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 14)
        exportBtn:SetText("Export Active")
        Reg("buttons", exportBtn)
        exportBtn:SetScript("OnClick", function()
            local str = ZTGL.DB:ExportProfile()
            editBox:SetText(str)
            editBox:SetFocus()
            editBox:HighlightText()
            Utils:Print("Exported profile |cffffd100" .. ZTGL.DB:GetActiveProfileName() .. "|r — press Ctrl+C to copy.")
        end)

        local importNewBtn = CreateFrame("Button", "ZipTrixGroupLootImportNewBtn", f, "UIPanelButtonTemplate")
        importNewBtn:SetSize(136, 24)
        importNewBtn:SetPoint("LEFT", exportBtn, "RIGHT", 8, 0)
        importNewBtn:SetText("Import New List")
        Reg("buttons", importNewBtn)
        importNewBtn:SetScript("OnClick", function()
            local parsed, err = ZTGL.DB:ParseImportString(editBox:GetText(), "ms")
            if not parsed then
                Utils:Print("|cffff4040Import failed:|r " .. tostring(err))
                return
            end
            local customName = Utils:Trim(nameBox:GetText() or "")
            local targetName = (customName ~= "" and customName) or (parsed.name and parsed.name ~= "" and parsed.name) or "Imported List"
            local candidate = targetName
            local n = 2
            while ZTGL.DB:GetProfile(candidate) do
                candidate = targetName .. " (" .. n .. ")"
                n = n + 1
            end
            local _, playerClassFile = Utils:GetPlayerClassInfo()
            local ok, createErr = ZTGL.DB:CreateProfile(candidate, parsed.classTag or playerClassFile, parsed.rules)
            if ok then
                ZTGL.DB:SetActiveProfile(candidate)
                Utils:Print(string.format("Imported |cffffd100%s|r (%d rules).", candidate, parsed.count))
                if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
                f:Hide()
            else
                Utils:Print("|cffff4040" .. tostring(createErr) .. "|r")
            end
        end)

        local mergeBtn = CreateFrame("Button", "ZipTrixGroupLootImportMergeBtn", f, "UIPanelButtonTemplate")
        mergeBtn:SetSize(136, 24)
        mergeBtn:SetPoint("LEFT", importNewBtn, "RIGHT", 8, 0)
        mergeBtn:SetText("Merge Into Active")
        Reg("buttons", mergeBtn)
        mergeBtn:SetScript("OnClick", function()
            local parsed, err = ZTGL.DB:ParseImportString(editBox:GetText(), "ms")
            if not parsed then
                Utils:Print("|cffff4040Import failed:|r " .. tostring(err))
                return
            end
            local added, updated = ZTGL.DB:MergeRulesIntoActive(parsed.rules, true)
            Utils:Print(string.format("Merged into |cffffd100%s|r (%d added, %d updated).",
                ZTGL.DB:GetActiveProfileName(), added, updated))
            if ZTGL.Interface then ZTGL.Interface:RebuildAllEntries() end
            f:Hide()
        end)
    end

    self.impExpFrame.nameBox:SetText("")
    self.impExpFrame.editBox:SetText(ZTGL.DB:ExportProfile())
    self.impExpFrame:Show()
    self.impExpFrame.editBox:HighlightText()
end

-- ==========================================
-- 4. Blizzard Options Panel (Settings -> AddOns -> ZipTrix GroupLoot)
-- ==========================================
function Dialogs:InitializeSettingsPanel()
    if self.settingsPanel then return end

    local panel = CreateFrame("Frame", "ZipTrixGroupLootOptionsPanel")
    panel:Hide()
    panel.name = "ZipTrix GroupLoot"
    self.settingsPanel = panel

    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(ZTGL.COLOR .. "ZipTrix|r GroupLoot |cff967FD2v" .. ZTGL.VERSION .. "|r")

    local subtitle = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    subtitle:SetText("Automated Group Loot & Gargul Raid Chat rolling with class-safe custom profiles and multi-skinner support.")

    local checkboxes = {}
    local function AddOptionCheck(anchor, yOff, dbKey, label, desc, callback)
        local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
        cb:SetSize(24, 24)
        cb:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, yOff)
        local text = cb.Text or cb:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        text:ClearAllPoints()
        text:SetPoint("LEFT", cb, "RIGHT", 6, 0)
        text:SetText(label)
        cb.Text = text
        cb.dbKey = dbKey
        cb:SetScript("OnClick", function(self)
            local val = self:GetChecked() and true or false
            ZTGL.DB:GetCharDB()[dbKey] = val
            if callback then callback(val) end
            if ZTGL.Interface then ZTGL.Interface:RefreshHeaderControls() end
        end)
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(label, 1, 0.82, 0)
            GameTooltip:AddLine(desc, 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        table.insert(checkboxes, cb)
        return cb
    end

    local c1 = AddOptionCheck(subtitle, -12, "enabled", "Master Auto-Roll Enabled", "Enable or disable all automatic rolling.", function(v)
        if v then ZTGL:EnableRollListener(true) else ZTGL:DisableRollListener(true) end
    end)
    local c2 = AddOptionCheck(c1, -2, "groupLootEnabled", "Blizzard Group Loot Popups (START_LOOT_ROLL)", "Automatically Need, Greed, or Pass on Group Loot windows matching your active profile.")
    local c2b = AddOptionCheck(c2, -2, "autoGreedUnlisted", "Auto-Greed Unlisted Items (Group Loot)", "Automatically rolls Greed on Group Loot items not in your active profile (requires Master & Group Loot enabled).")
    local c3 = AddOptionCheck(c2b, -2, "gargulChatEnabled", "Gargul Raid Chat Rolls (/roll 100 & /roll 99)", "Listen to Raid / Raid Leader / Raid Warning messages for Gargul roll calls.")
    local c4 = AddOptionCheck(c3, -2, "autoConfirmBoP", "Auto-Confirm Bind on Pickup ('This item will bind to you...')", "Automatically selects Yes on Bind on Pickup confirmation popups for Group Loot rolls and BoP looting.")
    local c5 = AddOptionCheck(c4, -2, "autoPassOnWin", "Auto-Switch Won Items to PASS", "Automatically sets an item rule to PASS once you win or receive the item.")
    local c6 = AddOptionCheck(c5, -2, "classSafetyWarn", "Class Safety Warning on Add / Drag-and-Drop", "Warns and defaults to PASS when you drop or add an item restricted to another class.")
    local c7 = AddOptionCheck(c6, -2, "classSafetyBlockRoll", "Class Safety Roll Guard (Block Cross-Class Need/MS)", "Prevents auto-rolling Need/MS on items explicitly restricted to another class.")
    local c8 = AddOptionCheck(c7, -2, "autoImportEnabled", "Auto-Import Loot Database (ForeverDungeonJournal + Classic Raids)", "Index Warcraft Forever & Classic dungeon/raid loot for search and grouping. Uncheck for Manual-Only mode.", function()
        if ZTGL.Importers then ZTGL.Importers:Reinitialize() end
    end)

    -- LootLedger Options Subsection
    local ledgerHeader = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    ledgerHeader:SetPoint("TOPLEFT", c8, "BOTTOMLEFT", 0, -10)
    ledgerHeader:SetText(ZTGL.COLOR .. "LootLedger|r (Floating Scrollable Roll Window)")

    local ledgerChecks = {}
    local function AddLedgerCheck(anchor, yOff, ledgerKey, label, desc, callback)
        local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
        cb:SetSize(22, 22)
        cb:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, yOff)
        local text = cb.Text or cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:ClearAllPoints()
        text:SetPoint("LEFT", cb, "RIGHT", 6, 0)
        text:SetText(label)
        cb.Text = text
        cb.ledgerKey = ledgerKey
        cb:SetScript("OnClick", function(self)
            local val = self:GetChecked() and true or false
            local ldb = ZTGL.LootLedger and ZTGL.LootLedger:GetDB()
            if ldb then
                ldb[ledgerKey] = val
                if callback then callback(val) end
                if ZTGL.LootLedger then ZTGL.LootLedger:Render() end
            end
        end)
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(label, 1, 0.82, 0)
            GameTooltip:AddLine(desc, 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        table.insert(ledgerChecks, cb)
        return cb
    end

    local l1 = AddLedgerCheck(ledgerHeader, -6, "enabled", "Enable Floating LootLedger (Group Loot + Gargul Rolls)", "Tracks rolled items, roll values, and winners (<<) in a scrollable floating window. History persists across /reload.", function(v)
        if ZTGL.LootLedger then ZTGL.LootLedger:SetEnabled(v) end
    end)
    local l2 = AddLedgerCheck(l1, -1, "winnersOnly", "Winners Only Filter (Hide Non-Winning Rolls)", "Only display winning rolls (marked with <<) in the LootLedger window.")
    local l3 = AddLedgerCheck(l2, -1, "showPasses", "Show Pass Rolls in Ledger", "Include Pass entries alongside Need, Greed, and Disenchant rolls.")
    local l4 = AddLedgerCheck(l3, -1, "autoHideIdle", "Auto-Hide Floating Window When Idle (45s)", "Automatically hides the LootLedger after 45 seconds of no roll activity (pauses while hovered) and re-shows on the next roll.")
    local l5 = AddLedgerCheck(l4, -1, "quietAutoRollChat", "Silence Auto-Roll Chat Lines When LootLedger Is Active", "Suppresses ZipTrix GroupLoot's own 'Rolling AUTO-GREED/NEED' chat prints while LootLedger is enabled (warnings still print).")

    -- Skin Mode Selector (applies to Main Window, Dialogs, and Floating LootLedger)
    local skinLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    skinLabel:SetPoint("TOPLEFT", l5, "BOTTOMLEFT", 0, -10)
    skinLabel:SetText("Interface Skinning Mode (Main Window & LootLedger):")

    local SKIN_MODES = {
        { id = "auto",      label = "Auto (EllesmereUI > ElvUI > DarkMode > Blizzard)" },
        { id = "darkmode",  label = "DarkMode (Sync with DarkMode colors)" },
        { id = "ellesmere", label = "EllesmereUI (Use EllesmereUI Skin API)" },
        { id = "elvui",     label = "ElvUI (Use ElvUI Skins Module)" },
        { id = "blizzard",  label = "Blizzard Default Frame (Unskinned)" },
    }

    local skinBtn = CreateFrame("Button", "ZipTrixGroupLootSkinModeBtn", panel, "UIPanelButtonTemplate")
    skinBtn:SetSize(340, 24)
    skinBtn:SetPoint("TOPLEFT", skinLabel, "BOTTOMLEFT", 0, -6)

    local function RefreshSkinLabel()
        local cur = (ZTGL.DB:GetCharDB() and ZTGL.DB:GetCharDB().skinMode) or "auto"
        for _, m in ipairs(SKIN_MODES) do
            if m.id == cur then
                skinBtn:SetText(m.label)
                return
            end
        end
        skinBtn:SetText(SKIN_MODES[1].label)
    end

    skinBtn:SetScript("OnClick", function()
        local charDB = ZTGL.DB:GetCharDB()
        local cur = charDB.skinMode or "auto"
        local idx = 1
        for i, m in ipairs(SKIN_MODES) do
            if m.id == cur then idx = i break end
        end
        idx = (idx % #SKIN_MODES) + 1
        charDB.skinMode = SKIN_MODES[idx].id
        RefreshSkinLabel()
        if ZTGL.Skinning then ZTGL.Skinning:ApplyActiveSkin(true) end
        Utils:Print("Skinning mode set to |cffffd100" .. SKIN_MODES[idx].id .. "|r (some themes may require /reload to fully remove).")
    end)

    -- Quick Action Buttons
    local openBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    openBtn:SetSize(130, 24)
    openBtn:SetPoint("TOPLEFT", skinBtn, "BOTTOMLEFT", 0, -12)
    openBtn:SetText("Open Main Window")
    openBtn:SetScript("OnClick", function() ZTGL:ToggleShow() end)

    local ledgerToggleBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    ledgerToggleBtn:SetSize(124, 24)
    ledgerToggleBtn:SetPoint("LEFT", openBtn, "RIGHT", 8, 0)
    ledgerToggleBtn:SetText("Toggle LootLedger")
    ledgerToggleBtn:SetScript("OnClick", function()
        if ZTGL.LootLedger then ZTGL.LootLedger:Toggle() end
    end)

    local ledgerTestBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    ledgerTestBtn:SetSize(96, 24)
    ledgerTestBtn:SetPoint("LEFT", ledgerToggleBtn, "RIGHT", 8, 0)
    ledgerTestBtn:SetText("Test Ledger")
    ledgerTestBtn:SetScript("OnClick", function()
        if ZTGL.LootLedger then ZTGL.LootLedger:RunTestDemo() end
    end)

    local minimapBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    minimapBtn:SetSize(130, 24)
    minimapBtn:SetPoint("LEFT", ledgerTestBtn, "RIGHT", 8, 0)
    minimapBtn:SetText("Toggle Minimap Icon")
    minimapBtn:SetScript("OnClick", function()
        if ZTGL.Minimap then ZTGL.Minimap:Toggle() end
    end)

    panel:SetScript("OnShow", function()
        local charDB = ZTGL.DB:GetCharDB()
        for _, cb in ipairs(checkboxes) do
            cb:SetChecked(charDB[cb.dbKey] == true)
        end
        local ldb = ZTGL.LootLedger and ZTGL.LootLedger:GetDB()
        if ldb then
            for _, cb in ipairs(ledgerChecks) do
                cb:SetChecked(ldb[cb.ledgerKey] == true)
            end
        end
        RefreshSkinLabel()
    end)

    if Settings and Settings.RegisterCanvasLayoutCategory then
        local cat = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
        Settings.RegisterAddOnCategory(cat)
        self.settingsCategory = cat
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

function Dialogs:OpenSettings()
    if InCombatLockdown and InCombatLockdown() then
        Utils:Print("|cffff4040Cannot open Settings panel while in combat.|r")
        return
    end
    if Settings and Settings.OpenToCategory and self.settingsCategory and self.settingsCategory.GetID then
        pcall(Settings.OpenToCategory, self.settingsCategory:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory and self.settingsPanel then
        InterfaceOptionsFrame_OpenToCategory(self.settingsPanel)
        InterfaceOptionsFrame_OpenToCategory(self.settingsPanel)
    end
end
