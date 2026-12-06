-- Minimap button that opens the settings. Shown on every client, including WoW Forever,
-- which has no addon compartment.
-- No libraries. Settings: EspiUtilsAccountDB.minimap = { hide, angle }.
-- Nothing here touches a frame until EspiUtils.InitMinimapButton runs.

local _, EspiUtils = ...

local DEFAULTS = {
    hide = false, -- true hides the button
    angle = 225,  -- degrees around the minimap edge, counter-clockwise from the right (225: bottom left)
}
local ICON = "Interface\\Icons\\INV_Misc_Bag_08" -- same as the TOC IconTexture

-- math.atan2 is gone in newer Lua versions, where math.atan takes (y, x).
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

local settings = {} -- EspiUtils.InitMinimapButton replaces it with the saved settings
local button

-- Offset from the minimap centre for a point at angle degrees on a circle of radius.
local function PositionFor(angle, radius)
    local rad = math.rad(angle)
    return math.cos(rad) * radius, math.sin(rad) * radius
end

local function UpdatePosition()
    if not button then return end
    local x, y = PositionFor(settings.angle, Minimap:GetWidth() / 2 + 10)
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function UpdateShown()
    if not button then return end
    if settings.hide then button:Hide() else button:Show() end
end

-- While dragging: the angle from the minimap centre to the cursor.
local function OnDragUpdate()
    local mx, my = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    settings.angle = math.deg(atan2(cy / scale - my, cx / scale - mx)) % 360
    UpdatePosition()
end

local function ShowTooltip(self)
    EspiUtils.ShowSettingsTooltip(self, { "Drag to move.", 0.7, 0.7, 0.7 })
end

local function CreateButton()
    local b = CreateFrame("Button", "EspiUtilsMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    local background = b:CreateTexture(nil, "BACKGROUND")
    background:SetSize(20, 20)
    background:SetPoint("TOPLEFT", 7, -5)
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetSize(17, 17)
    icon:SetPoint("TOPLEFT", 7, -6)
    icon:SetTexture(ICON)

    b:SetScript("OnClick", function() EspiUtils.OpenOptions() end)
    b:SetScript("OnEnter", ShowTooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", OnDragUpdate)
    end)
    b:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)
    return b
end

-- API shared by the slash command and the options screen. Both setters refresh the
-- options pages, so neither caller has to.
EspiUtils.MinimapButton = {
    PositionFor = PositionFor,
    GetSettings = function() return settings end,
    SetShown = function(on)
        settings.hide = not on
        UpdateShown()
        EspiUtils.RefreshOptions()
    end,
    ResetPosition = function()
        settings.angle = DEFAULTS.angle
        UpdatePosition()
        EspiUtils.RefreshOptions()
    end,
}

-- account: EspiUtilsAccountDB; the button's settings live in account.minimap.
function EspiUtils.InitMinimapButton(account)
    local store = EspiUtils.SubTable(account, "minimap")
    -- A value of the wrong type falls back to its default.
    EspiUtils.ApplyDefaults(store, DEFAULTS, { typed = true })
    settings = store
    button = CreateButton()
    UpdatePosition()
    UpdateShown()
end
