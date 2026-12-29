local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- Minimap Button (LibDataBroker + LibDBIcon with Zero-Dependency Fallback)
-- ==========================================
local MinimapMod = {}
ZTGL.Minimap = MinimapMod

local ICON_PATH = "Interface\\AddOns\\ZipTrix_GroupLoot\\Assets\\logo-round"

local function PopulateTooltip(tooltip)
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    local prof = ZTGL.DB and ZTGL.DB:GetActiveProfile()
    tooltip:AddLine(ZTGL.COLOR .. "ZipTrix|r GroupLoot |cff967FD2v" .. ZTGL.VERSION .. "|r")
    if charDB then
        tooltip:AddDoubleLine("Auto-Roll:", charDB.enabled and "|cff00ff00Enabled|r" or "|cffA9A9A9Disabled|r", 0.75, 0.75, 0.75)
        tooltip:AddDoubleLine("Group Loot:", charDB.groupLootEnabled and "|cff00ff00On|r" or "|cff888888Off|r", 0.75, 0.75, 0.75)
        tooltip:AddDoubleLine("Gargul Chat:", charDB.gargulChatEnabled and "|cff00ff00On|r" or "|cff888888Off|r", 0.75, 0.75, 0.75)
    end
    if prof then
        tooltip:AddDoubleLine("Profile:", prof.name .. " (" .. Utils:CountTable(prof.rules) .. ")", 0.75, 0.75, 0.75, 1, 0.82, 0)
    end
    tooltip:AddLine(" ")
    tooltip:AddLine("|cff00ff00Left-Click:|r Open Loot Rules", 0.9, 0.9, 0.9)
    tooltip:AddLine("|cffffd100Right-Click:|r Toggle Enable / Disable", 0.9, 0.9, 0.9)
    tooltip:AddLine("|cffA330C9Shift+Right-Click:|r Open Options", 0.9, 0.9, 0.9)
end

local function OnMinimapClick(button)
    if button == "RightButton" then
        if IsShiftKeyDown() then
            if ZTGL.Dialogs then ZTGL.Dialogs:OpenSettings() end
        else
            if ZTGL.DB:GetCharDB().enabled then
                ZTGL:DisableRollListener()
            else
                ZTGL:EnableRollListener()
            end
        end
    else
        ZTGL:ToggleShow()
    end
end

local function CreateFallbackMinimapButton(minimapDB)
    local btn = CreateFrame("Button", "ZipTrixGroupLootMinimapButton", Minimap)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local overlay = btn:CreateTexture(nil, "OVERLAY")
    overlay:SetSize(53, 53)
    overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    overlay:SetPoint("TOPLEFT")
    btn.border = overlay

    local icon = btn:CreateTexture(nil, "BACKGROUND")
    icon:SetSize(20, 20)
    icon:SetTexture(ICON_PATH)
    icon:SetPoint("CENTER", 0, 1)
    btn.icon = icon

    local function UpdatePos()
        local angle = math.rad(minimapDB.minimapPos or 125)
        local radius = 80
        btn:ClearAllPoints()
        btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
    end

    btn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            cx, cy = cx / scale, cy / scale
            minimapDB.minimapPos = math.deg(math.atan2(cy - my, cx - mx))
            UpdatePos()
        end)
    end)
    btn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)
    btn:SetScript("OnClick", function(_, button) OnMinimapClick(button) end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        PopulateTooltip(GameTooltip)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    UpdatePos()
    if minimapDB.hide then btn:Hide() else btn:Show() end
    return btn
end

function MinimapMod:Initialize()
    local charDB = ZTGL.DB:GetCharDB()
    charDB.minimap = charDB.minimap or { hide = false, minimapPos = 125 }

    local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
    local LDBIcon = LibStub and LibStub("LibDBIcon-1.0", true)

    if LDB and LDBIcon then
        local dataObj = LDB:NewDataObject("ZipTrix_GroupLoot", {
            type = "data source",
            text = "ZipTrix GroupLoot",
            icon = ICON_PATH,
            OnClick = function(_, button)
                OnMinimapClick(button)
            end,
            OnTooltipShow = function(tooltip)
                PopulateTooltip(tooltip)
            end,
        })
        LDBIcon:Register("ZipTrix_GroupLoot", dataObj, charDB.minimap)
        if charDB.minimap.hide then
            LDBIcon:Hide("ZipTrix_GroupLoot")
        else
            LDBIcon:Show("ZipTrix_GroupLoot")
        end
        self.ldbIcon = LDBIcon
    else
        self.fallbackButton = CreateFallbackMinimapButton(charDB.minimap)
    end
end

function MinimapMod:Toggle()
    local charDB = ZTGL.DB:GetCharDB()
    charDB.minimap = charDB.minimap or { hide = false, minimapPos = 125 }
    charDB.minimap.hide = not charDB.minimap.hide

    if self.ldbIcon then
        if charDB.minimap.hide then
            self.ldbIcon:Hide("ZipTrix_GroupLoot")
            Utils:Print("Minimap button |cffA9A9A9Hidden|r")
        else
            self.ldbIcon:Show("ZipTrix_GroupLoot")
            Utils:Print("Minimap button |cff00ff00Shown|r")
        end
    elseif self.fallbackButton then
        if charDB.minimap.hide then
            self.fallbackButton:Hide()
            Utils:Print("Minimap button |cffA9A9A9Hidden|r")
        else
            self.fallbackButton:Show()
            Utils:Print("Minimap button |cff00ff00Shown|r")
        end
    end
end
