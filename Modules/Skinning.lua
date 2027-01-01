local _, NS = ...
local ZTGL = NS.ZTGL
local Utils = ZTGL.Utils

-- ==========================================
-- Universal Skinning Hub
--   1. EllesmereUI (official EllesmereUI.RegisterSkin API v4)
--   2. ElvUI (E:GetModule("Skins"))
--   3. DarkMode (live DMTAB color & desaturation bridge)
--   4. Public ZipTrixGroupLoot.SkinAPI for Aurora / Skinner / custom skins
-- ==========================================
local Skinning = {
    activeProvider = "blizzard", -- "ellesmere" | "elvui" | "darkmode" | "blizzard"
    euiFacade = nil,
    euiRegistered = false,
    darkModeTextures = setmetatable({}, { __mode = "k" }),
    externalCallbacks = {},
}
ZTGL.Skinning = Skinning

-- ==========================================
-- Public SkinAPI for Third-Party Skinners
-- ==========================================
local SkinAPI = {}
ZTGL.SkinAPI = SkinAPI

function SkinAPI:GetWidgets()
    return ZTGL.Interface and ZTGL.Interface.widgets or {}
end

function SkinAPI:GetActiveProvider()
    return Skinning.activeProvider
end

function SkinAPI:RegisterCallback(name, fn)
    if type(name) ~= "string" or type(fn) ~= "function" then return end
    Skinning.externalCallbacks[name] = fn
    if ZTGL.Interface and ZTGL.Interface:IsInitialized() then
        pcall(fn, self:GetWidgets(), self, false)
    end
end

-- ==========================================
-- 1. DarkMode Color Bridge (Reads DMTAB Live)
-- ==========================================
local DM_COLOR_MODES = {
    [1] = { 0.360, 0.360, 0.360, 1 }, -- Dark
    [2] = { 0.200, 0.200, 0.200, 1 }, -- More Dark
    [3] = { 0.140, 0.140, 0.140, 1 }, -- Darker
    [4] = { 0.080, 0.080, 0.080, 1 }, -- More Darker
    [5] = { 0.000, 0.000, 0.000, 1 }, -- Black
}

local function IsDarkModeAvailable()
    if type(_G.DMTAB) == "table" then return true end
    if Utils.IsAddOnLoaded and Utils.IsAddOnLoaded("DarkMode") then return true end
    return false
end

local function IsDarkModeDesaturate()
    if type(_G.DMTAB) == "table" and type(_G.DMTAB.PROFILES) == "table" then
        local profName = _G.DMTAB.CURRENTPROFILE or "DEFAULT"
        local prof = _G.DMTAB.PROFILES[profName]
        if prof and prof.ELES and prof.ELES.OPTIONS and prof.ELES.OPTIONS.DESATURATE then
            local en = prof.ELES.OPTIONS.DESATURATE.ENABLED
            if en ~= nil then return en == true end
        end
    end
    return true
end

local function GetDarkModeColor()
    local mode = 1
    local customKey = "CUSTOMFRC"
    if type(_G.DMTAB) == "table" and type(_G.DMTAB.VALUES) == "table" then
        -- Prefer Addons color mode if configured, otherwise Frames color mode
        local addonMode = _G.DMTAB.VALUES.COLORMODEFA
        local frameMode = _G.DMTAB.VALUES.COLORMODEF
        if type(addonMode) == "number" and addonMode ~= 8 then
            mode = addonMode
            customKey = "CUSTOMFRAC"
        elseif type(frameMode) == "number" then
            mode = frameMode
            customKey = "CUSTOMFRC"
        end
    end

    if mode == 8 then
        return nil, nil, nil, nil, false -- DarkMode Frames/Addons set to Off
    end
    if DM_COLOR_MODES[mode] then
        local c = DM_COLOR_MODES[mode]
        return c[1], c[2], c[3], c[4], IsDarkModeDesaturate()
    elseif mode == 6 then
        local _, classFile = Utils:GetPlayerClassInfo()
        if C_ClassColor and C_ClassColor.GetClassColor and classFile then
            local c = C_ClassColor.GetClassColor(classFile)
            if c then return c.r, c.g, c.b, 1, IsDarkModeDesaturate() end
        elseif RAID_CLASS_COLORS and classFile and RAID_CLASS_COLORS[classFile] then
            local c = RAID_CLASS_COLORS[classFile]
            return c.r, c.g, c.b, 1, IsDarkModeDesaturate()
        end
        return 0.2, 0.2, 0.2, 1, IsDarkModeDesaturate()
    elseif mode == 7 and type(_G.DMTAB) == "table" then
        return (_G.DMTAB[customKey .. "_r"] or 0.2),
               (_G.DMTAB[customKey .. "_g"] or 0.2),
               (_G.DMTAB[customKey .. "_b"] or 0.2),
               (_G.DMTAB[customKey .. "_a"] or 1),
               IsDarkModeDesaturate()
    end
    return 0.36, 0.36, 0.36, 1, true
end

local function ShouldSkipDarkModeTexture(tex)
    if not tex or not tex.SetVertexColor then return true end
    if tex.IsObjectType and not tex:IsObjectType("Texture") then return true end
    local okLayer, layer = pcall(tex.GetDrawLayer, tex)
    if okLayer and layer == "HIGHLIGHT" then return true end
    local okName, name = pcall(tex.GetName, tex)
    if okName and type(name) == "string" then
        local lower = name:lower()
        if lower:find("icon") or lower:find("portrait") or lower:find("highlight") then
            return true
        end
    end
    return false
end

local function ApplyDarkModeTexture(tex, r, g, b, a, desat)
    if ShouldSkipDarkModeTexture(tex) then return end
    if not tex.ztgl_dmOrig then
        local okVC, orR, orG, orB, orA = pcall(tex.GetVertexColor, tex)
        local okD, orD = pcall(function() return tex.IsDesaturated and tex:IsDesaturated() end)
        tex.ztgl_dmOrig = {
            r = (okVC and orR) or 1,
            g = (okVC and orG) or 1,
            b = (okVC and orB) or 1,
            a = (okVC and orA) or 1,
            desat = (okD and orD) or false,
        }
    end
    if tex.SetDesaturated then
        pcall(tex.SetDesaturated, tex, desat and true or false)
    end
    local okAlpha, curA = pcall(tex.GetAlpha, tex)
    local finalA = (okAlpha and curA and curA < 1) and curA or (a or 1)
    pcall(tex.SetVertexColor, tex, r, g, b, finalA)
    Skinning.darkModeTextures[tex] = true
end

local function RestoreDarkModeTextures()
    for tex in pairs(Skinning.darkModeTextures) do
        if tex and tex.ztgl_dmOrig then
            if tex.SetDesaturated then
                pcall(tex.SetDesaturated, tex, tex.ztgl_dmOrig.desat)
            end
            pcall(tex.SetVertexColor, tex, tex.ztgl_dmOrig.r, tex.ztgl_dmOrig.g, tex.ztgl_dmOrig.b, tex.ztgl_dmOrig.a)
        end
    end
    wipe(Skinning.darkModeTextures)
end

local DM_SUBKEYS = {
    "NineSlice", "Bg", "TitleBg", "Inset", "Border",
    "TopEdge", "BottomEdge", "LeftEdge", "RightEdge",
    "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
    "Left", "Middle", "Right", "TopLeft", "TopRight", "BottomLeft", "BottomRight",
}

local function ApplyDarkModeToObject(obj, r, g, b, a, desat, depth)
    depth = depth or 0
    if not obj or depth > 3 then return end
    if obj.GetRegions then
        local okReg, regions = pcall(function() return { obj:GetRegions() } end)
        if okReg and regions then
            for _, reg in ipairs(regions) do
                if reg and reg.IsObjectType and reg:IsObjectType("Texture") then
                    -- Never darken our own ZipTrix logo textures
                    local isLogo = (ZTGL.Interface and reg == ZTGL.Interface.logo)
                        or (ZTGL.LootLedger and reg == ZTGL.LootLedger.logo)
                    if not isLogo then
                        ApplyDarkModeTexture(reg, r, g, b, a, desat)
                    end
                end
            end
        end
    end
    if type(obj) == "table" then
        for _, key in ipairs(DM_SUBKEYS) do
            local sub = rawget(obj, key)
            if type(sub) == "table" then
                if sub.IsObjectType and sub:IsObjectType("Texture") then
                    ApplyDarkModeTexture(sub, r, g, b, a, desat)
                else
                    ApplyDarkModeToObject(sub, r, g, b, a, desat, depth + 1)
                end
            end
        end
    end
end

local function SkinWidgetWithDarkMode(kind, obj)
    local r, g, b, a, desat = GetDarkModeColor()
    if not r then return end
    if kind == "frames" or kind == "insets" or kind == "buttons" or kind == "editBoxes" or kind == "scrollBars" or kind == "closeButtons" then
        ApplyDarkModeToObject(obj, r, g, b, a, desat, 0)
        if kind == "frames" and obj.HookScript and not obj.ztgl_dmOnShowHooked then
            obj.ztgl_dmOnShowHooked = true
            obj:HookScript("OnShow", function()
                if Skinning.activeProvider == "darkmode" then
                    Skinning:RefreshDarkMode()
                end
            end)
        end
    end
end

function Skinning:RefreshDarkMode()
    if self.activeProvider ~= "darkmode" then return end
    local widgets = ZTGL.Interface and ZTGL.Interface.widgets
    if not widgets then return end
    local r, g, b, a, desat = GetDarkModeColor()
    if not r then
        RestoreDarkModeTextures()
        return
    end
    for _, kind in ipairs({ "frames", "insets", "buttons", "editBoxes", "scrollBars", "closeButtons" }) do
        for _, obj in ipairs(widgets[kind] or {}) do
            ApplyDarkModeToObject(obj, r, g, b, a, desat, 0)
        end
    end
    if ZTGL.LootLedger and ZTGL.LootLedger.OnSkinApplied then
        ZTGL.LootLedger:OnSkinApplied(self.activeProvider)
    end
end

-- ==========================================
-- 2. EllesmereUI Skinning Primitives (API v4)
-- ==========================================
local function SkinLegacyScrollBarForEllesmere(sb)
    if not sb or sb.ztgl_euiSlimScroll then return end
    -- MinimalScrollBar has .Track and is already handled by S.ScrollBar
    if sb.Track then return end
    sb.ztgl_euiSlimScroll = true

    local sbn = (sb.GetName and sb:GetName()) or ""
    for _, suffix in ipairs({ "ScrollUpButton", "ScrollDownButton" }) do
        local b = sb[suffix] or (sbn ~= "" and _G[sbn .. suffix])
        if b then
            for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
                local t = b[g] and b[g](b)
                if t and t.SetAlpha then t:SetAlpha(0) end
            end
            if b.GetRegions then
                local okReg, regs = pcall(function() return { b:GetRegions() } end)
                if okReg and regs then
                    for _, r in ipairs(regs) do
                        if r and r.IsObjectType and r:IsObjectType("Texture") then
                            r:SetAlpha(0)
                        end
                    end
                end
            end
        end
    end

    local thumb = sb.ThumbTexture or (sb.GetThumbTexture and sb:GetThumbTexture())
    if sb.GetRegions then
        local okReg, regs = pcall(function() return { sb:GetRegions() } end)
        if okReg and regs then
            for _, r in ipairs(regs) do
                if r and r ~= thumb and r.IsObjectType and r:IsObjectType("Texture") then
                    r:SetAlpha(0)
                end
            end
        end
    end
    if thumb then
        thumb:SetTexture("Interface\\Buttons\\WHITE8X8")
        thumb:SetVertexColor(1, 1, 1, 0.32)
        thumb:SetWidth(4)
        if sb.HookScript then
            sb:HookScript("OnEnter", function()
                if thumb then thumb:SetVertexColor(1, 1, 1, 0.55) end
            end)
            sb:HookScript("OnLeave", function()
                if thumb then thumb:SetVertexColor(1, 1, 1, 0.32) end
            end)
        end
    end
end

local function SkinWidgetWithEllesmere(S, kind, obj)
    if not S or not obj then return end
    if kind == "frames" then
        pcall(S.Shell, obj, obj.ztgl_shellOpts)
    elseif kind == "insets" then
        pcall(S.Inset, obj)
    elseif kind == "closeButtons" then
        pcall(S.CloseButton, obj)
    elseif kind == "buttons" then
        pcall(S.Button, obj)
    elseif kind == "editBoxes" then
        pcall(S.EditBox, obj)
    elseif kind == "checkBoxes" then
        pcall(S.Checkbox, obj)
    elseif kind == "scrollBars" then
        pcall(S.ScrollBar, obj)
        SkinLegacyScrollBarForEllesmere(obj)
    elseif kind == "icons" and type(obj) == "table" and obj.texture then
        pcall(S.SquareIcon, obj.texture, obj.parent)
    elseif kind == "fontStrings" then
        pcall(S.Font, obj)
    end
end

local function ApplyEllesmereAll()
    local S = Skinning.euiFacade
    if not S then return end
    local widgets = ZTGL.Interface and ZTGL.Interface.widgets
    if not widgets then return end
    for _, kind in ipairs({ "frames", "insets", "closeButtons", "buttons", "editBoxes", "checkBoxes", "scrollBars", "icons", "fontStrings" }) do
        for _, obj in ipairs(widgets[kind] or {}) do
            SkinWidgetWithEllesmere(S, kind, obj)
        end
    end
end

-- Register with EllesmereUI immediately at load time so EUI lists ZipTrix_GroupLoot in Third-Party Addons!
if _G.EllesmereUI and type(_G.EllesmereUI.RegisterSkin) == "function" then
    Skinning.euiRegistered = true
    _G.EllesmereUI.RegisterSkin("ZipTrix_GroupLoot", function(S)
        Skinning.euiFacade = S
        local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
        local mode = (charDB and charDB.skinMode) or "auto"
        if mode == "auto" or mode == "ellesmere" then
            Skinning.activeProvider = "ellesmere"
            RestoreDarkModeTextures()
            ApplyEllesmereAll()
            if ZTGL.LootLedger and ZTGL.LootLedger.OnSkinApplied then
                ZTGL.LootLedger:OnSkinApplied(Skinning.activeProvider)
            end
        end
        if S and S.OnLooksChanged and not Skinning.euiLooksHooked then
            Skinning.euiLooksHooked = true
            pcall(S.OnLooksChanged, function()
                if Skinning.activeProvider == "ellesmere" and ZTGL.LootLedger and ZTGL.LootLedger.OnSkinApplied then
                    ZTGL.LootLedger:OnSkinApplied(Skinning.activeProvider)
                end
            end)
        end
    end)
end

-- ==========================================
-- 3. ElvUI Skins Module Integration
-- ==========================================
local function GetElvUISkins()
    if type(_G.ElvUI) ~= "table" then return nil end
    local ok, E = pcall(unpack, _G.ElvUI)
    if not ok or type(E) ~= "table" then return nil end
    if E.private and E.private.skins and E.private.skins.blizzard and E.private.skins.blizzard.enable == false then
        return nil
    end
    local okS, S = pcall(E.GetModule, E, "Skins", true)
    if okS and type(S) == "table" then
        return S
    end
    return nil
end

local function SkinWidgetWithElvUI(S, kind, obj)
    if not S or not obj or obj.ztgl_elvSkinned then return end
    if kind == "frames" and S.HandleFrame then
        pcall(S.HandleFrame, S, obj, true)
        obj.ztgl_elvSkinned = true
    elseif kind == "buttons" and S.HandleButton then
        pcall(S.HandleButton, S, obj)
        obj.ztgl_elvSkinned = true
    elseif kind == "editBoxes" and S.HandleEditBox then
        pcall(S.HandleEditBox, S, obj)
        obj.ztgl_elvSkinned = true
    elseif kind == "checkBoxes" and S.HandleCheckBox then
        pcall(S.HandleCheckBox, S, obj)
        obj.ztgl_elvSkinned = true
    elseif kind == "scrollBars" and S.HandleScrollBar then
        pcall(S.HandleScrollBar, S, obj)
        obj.ztgl_elvSkinned = true
    elseif kind == "closeButtons" and S.HandleCloseButton then
        pcall(S.HandleCloseButton, S, obj)
        obj.ztgl_elvSkinned = true
    end
end

local function ApplyElvUIAll()
    local S = GetElvUISkins()
    if not S then return false end
    local widgets = ZTGL.Interface and ZTGL.Interface.widgets
    if not widgets then return false end
    for _, kind in ipairs({ "frames", "closeButtons", "buttons", "editBoxes", "checkBoxes", "scrollBars" }) do
        for _, obj in ipairs(widgets[kind] or {}) do
            SkinWidgetWithElvUI(S, kind, obj)
        end
    end
    return true
end

-- ==========================================
-- Dispatcher & Live Widget Hook
-- ==========================================
function Skinning:OnWidgetCreated(kind, obj)
    if self.activeProvider == "ellesmere" and self.euiFacade then
        SkinWidgetWithEllesmere(self.euiFacade, kind, obj)
    elseif self.activeProvider == "elvui" then
        local S = GetElvUISkins()
        if S then SkinWidgetWithElvUI(S, kind, obj) end
    elseif self.activeProvider == "darkmode" then
        SkinWidgetWithDarkMode(kind, obj)
    end

    for _, fn in pairs(self.externalCallbacks) do
        pcall(fn, { [kind] = { obj } }, SkinAPI, true)
    end
end

function Skinning:ApplyActiveSkin(isManualSwitch)
    local charDB = ZTGL.DB and ZTGL.DB:GetCharDB()
    local mode = (charDB and charDB.skinMode) or "auto"

    if mode == "blizzard" then
        RestoreDarkModeTextures()
        self.activeProvider = "blizzard"
        if ZTGL.LootLedger and ZTGL.LootLedger.OnSkinApplied then
            ZTGL.LootLedger:OnSkinApplied(self.activeProvider)
        end
        return
    end

    if mode == "ellesmere" then
        if self.euiFacade then
            RestoreDarkModeTextures()
            self.activeProvider = "ellesmere"
            ApplyEllesmereAll()
            if ZTGL.LootLedger and ZTGL.LootLedger.OnSkinApplied then
                ZTGL.LootLedger:OnSkinApplied(self.activeProvider)
            end
        elseif isManualSwitch then
            Utils:Print("EllesmereUI Skin API is not active (enable third-party skinning in EllesmereUI options).")
        end
        return
    end

    if mode == "elvui" then
        if ApplyElvUIAll() then
            RestoreDarkModeTextures()
            self.activeProvider = "elvui"
            if ZTGL.LootLedger and ZTGL.LootLedger.OnSkinApplied then
                ZTGL.LootLedger:OnSkinApplied(self.activeProvider)
            end
        elseif isManualSwitch then
            Utils:Print("ElvUI is not loaded.")
        end
        return
    end

    if mode == "darkmode" then
        self.activeProvider = "darkmode"
        self:RefreshDarkMode()
        return
    end

    -- Auto detection priority: EllesmereUI > ElvUI > DarkMode > Blizzard Default
    if self.euiFacade then
        RestoreDarkModeTextures()
        self.activeProvider = "ellesmere"
        ApplyEllesmereAll()
    elseif GetElvUISkins() then
        RestoreDarkModeTextures()
        self.activeProvider = "elvui"
        ApplyElvUIAll()
    elseif IsDarkModeAvailable() then
        self.activeProvider = "darkmode"
        self:RefreshDarkMode()
        return
    else
        RestoreDarkModeTextures()
        self.activeProvider = "blizzard"
    end
    if ZTGL.LootLedger and ZTGL.LootLedger.OnSkinApplied then
        ZTGL.LootLedger:OnSkinApplied(self.activeProvider)
    end
end
