local _, EspiUtils = ...

-- Page and control builders shared by the settings pages: Options.lua, OptionsBags.lua and
-- OptionsMouseover.lua. Loaded before all three, which read EspiUtils.OptionsKit at load time.

local PAGE_WIDTH = 560
local NewButton = EspiUtils.NewButton

-- panel: a page, or the scrolling content of one (both share refreshers and FitHeight).
local function RefreshPanel(panel)
    for _, refresh in ipairs(panel.refreshers) do EspiUtils.SafeCall(refresh) end
    panel.FitHeight()
end

-- Fills page with a scroll child and returns it to build on (panel.outer is the page the
-- Settings window shows). Scrolling lets tall pages fit the smaller classic options window.
local function NewContent(page, title)
    local scroll = CreateFrame("ScrollFrame", nil, page, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 0, -4)
    scroll:SetPoint("BOTTOMRIGHT", -28, 4)
    local panel = CreateFrame("Frame", nil, scroll)
    panel:SetSize(PAGE_WIDTH + 32, 1)
    scroll:SetScrollChild(panel)
    panel.refreshers = page.refreshers
    panel.outer = page
    -- Builders move panel.y down as they add rows; panel.bottom is for lists
    -- that grow after the page is built.
    panel.FitHeight = function()
        panel:SetHeight(math.max(1, 16 - math.min(panel.y, panel.bottom or 0)))
    end
    page.FitHeight = panel.FitHeight
    local heading = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    heading:SetPoint("TOPLEFT", 16, -16)
    heading:SetText(title)
    panel.y = -52
    return panel
end

-- A text box at x, y on parent that drops focus on Escape.
local function PlaceEditBox(parent, width, x, y)
    local box = EspiUtils.NewEditBox(parent, width, 20)
    box:SetPoint("TOPLEFT", x, y)
    return box
end

local function AddNote(panel, text)
    local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetPoint("TOPLEFT", 16, panel.y)
    fs:SetWidth(PAGE_WIDTH)
    fs:SetJustifyH("LEFT")
    fs:SetText(text)
    panel.y = panel.y - math.max(fs:GetStringHeight(), 14) - 12
end

local function AddHeader(panel, text)
    local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    fs:SetPoint("TOPLEFT", 16, panel.y)
    fs:SetText(text)
    panel.y = panel.y - 24
end

local function Tooltip(widget, text)
    if text then EspiUtils.SetTooltip(widget, text) end
end

-- Greys out a check (and its label) whose setting only matters when another is on.
local function SetCheckEnabled(check, on)
    check:SetEnabled(on)
    check.label:SetFontObject(on and "GameFontHighlight" or "GameFontDisable")
end

-- opts.enabledIf: the check is greyed out while it returns false. The setter of the
-- setting it depends on must call RefreshPanel so this updates.
local function AddCheck(panel, label, tip, get, set, opts)
    local check = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", 12, panel.y)
    local text = check:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:SetPoint("LEFT", check, "RIGHT", 4, 0)
    text:SetText(label)
    check.label = text
    -- make the label part of the click target
    check:SetHitRectInsets(0, -(text:GetStringWidth() + 8), 0, 0)
    check:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    Tooltip(check, tip)
    local enabledIf = opts and opts.enabledIf
    panel.refreshers[#panel.refreshers + 1] = function()
        check:SetChecked(get())
        if enabledIf then SetCheckEnabled(check, enabledIf() and true or false) end
    end
    panel.y = panel.y - 28
end

-- A check for the boolean api.GetSettings()[key]; set(on) stores it.
local function AddSettingCheck(panel, label, tip, api, key, set)
    AddCheck(panel, label, tip, function() return api.GetSettings()[key] end, set)
end

-- One check per spec { key, label, tip, opts } for a boolean in settings(); set(key, on)
-- stores it. opts is passed to AddCheck.
local function AddChecks(panel, settings, set, specs)
    for _, spec in ipairs(specs) do
        local key = spec[1]
        AddCheck(panel, spec[2], spec[3],
            function() return settings()[key] end,
            function(on) set(key, on) end, spec[4])
    end
end

-- A whole-number box from min to max. set returns false for a value out of range,
-- which prints the range and restores the stored value.
local function AddNumber(panel, label, min, max, get, set)
    local range = ("Whole number from %d to %d."):format(min, max)
    local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:SetPoint("TOPLEFT", 16, panel.y - 4)
    text:SetText(label)
    local box = PlaceEditBox(panel, 50, 280, panel.y)
    box:SetNumeric(true)
    box:SetMaxLetters(4)
    local function refresh() box:SetText(tostring(get() or "")) end
    local function commit(self)
        local value = tonumber(self:GetText())
        -- Out of range: say why before the box snaps back.
        if value and set(value) == false then
            EspiUtils.Print(("%s: %s"):format(label, range))
        end
        refresh()
    end
    -- ClearFocus fires OnEditFocusLost, which commits.
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self) refresh() self:ClearFocus() end)
    box:SetScript("OnEditFocusLost", commit)
    Tooltip(box, range)
    panel.refreshers[#panel.refreshers + 1] = refresh
    panel.y = panel.y - 30
end

-- A read-only box that selects its text on focus so it can be copied.
local function AddCopyBox(panel, value, width)
    local box = PlaceEditBox(panel, width, 22, panel.y)
    local function reset() box:SetText(value) box:HighlightText() end
    box:SetScript("OnEditFocusGained", reset)
    box:SetScript("OnTextChanged", function(_, user) if user then reset() end end)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetText(value)
    box:SetCursorPosition(0)
    panel.y = panel.y - 30
end

local function AddButtons(panel, specs)
    local x = 16
    for _, spec in ipairs(specs) do
        local button = NewButton(panel, spec.width or 130, 22, spec.label)
        button:SetPoint("TOPLEFT", x, panel.y)
        button:SetScript("OnClick", spec.onClick)
        Tooltip(button, spec.tip)
        x = x + (spec.width or 130) + 8
    end
    panel.y = panel.y - 32
end

-- Adds a "Reset to defaults" button and wires the Settings window's own Defaults
-- button (the page's OnDefault, see NewPage) to the same reset.
local function AddDefaults(panel, reset)
    local function run()
        reset()
        RefreshPanel(panel)
    end
    panel.outer.reset = run
    AddButtons(panel, { { label = "Reset to defaults", width = 140, onClick = run } })
end

-- Button spec that runs a preview function; false means it couldn't show.
local function PreviewButton(preview, label, width, tip)
    return { label = label or "Preview", width = width, tip = tip, onClick = function()
        if not preview() then EspiUtils.PrintPreviewBlocked() end
    end }
end

EspiUtils.OptionsKit = {
    PAGE_WIDTH = PAGE_WIDTH,
    RefreshPanel = RefreshPanel,
    NewContent = NewContent,
    PlaceEditBox = PlaceEditBox,
    AddNote = AddNote,
    AddHeader = AddHeader,
    Tooltip = Tooltip,
    AddCheck = AddCheck,
    AddSettingCheck = AddSettingCheck,
    AddChecks = AddChecks,
    AddNumber = AddNumber,
    AddButtons = AddButtons,
    AddCopyBox = AddCopyBox,
    AddDefaults = AddDefaults,
    PreviewButton = PreviewButton,
}
