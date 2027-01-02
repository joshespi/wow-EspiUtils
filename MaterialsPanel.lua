-- The Raw Materials panel beside the professions window: the craft list with its buttons, the
-- materials table and the craft steps. Only widgets live here. The data and every change to it
-- go through the `model` table Materials.lua hands to Attach:
--
-- model = {
--     List        = function() -> the craft list, { { recipeID, count, name }, ... },
--     Entry       = function(recipeID) -> its entry in the craft list, or nil,
--     EntryName   = function(entry) -> name shown for a list entry,
--     SetCount    = function(recipeID, count), Remove = function(recipeID): these do nothing
--                   when the recipe is no longer listed,
--     Clear       = function(),
--     AddSelected = function(): adds the selected recipe at the Create box count,
--     Copy        = function(): opens the shopping list to copy,
--     Rendered    = function(): called after each render, so an open copy window keeps up,
--     Breakdown   = function(count) -> breakdown of the list, or of the selected recipe at count
--                   while the list is empty (see Breakdown in Materials.lua); nil when unreadable,
--     Selected    = function() -> selected recipeID or nil, Select = function(recipeID or nil),
--     IsShown     = function() -> the showPanel setting, SetShown = function(on),
-- }
-- Materials.lua calls Refresh or ListChanged after every change, so nothing here refreshes after a model call.

local _, EspiUtils = ...

local Core = EspiUtils.MaterialsCore -- loaded first (see the TOC)

local PANEL_WIDTH = 330
local ROW_HEIGHT = 18
local LIST_ROW_HEIGHT = 22
local LIST_TOP = -54        -- y of the first craft list row, below the Add and Clear buttons
local MATERIALS_TOP = -22   -- y of the first material row in the body, below the column headers
local NUMBERS_LEFT = 188    -- x of the Need column; Have and Short follow it
local NUMBER_WIDTH = 40
local NUMBER_GAP = 6
local SHIFT_STEP = 5        -- shift-click on - or + changes the count by this much

local model                 -- set by Attach
local panel, toggle
local body                  -- holds everything below the craft list, and moves as that grows
local listRows              -- pool of the craft list rows, filled in below
local shownRecipes = {}     -- recipeID each craft list row shows, by row index
local lastCount             -- Create box count at the last render
local listChanged = false   -- the craft list changed since the last render

-- Count from Blizzard's Create box; 1 when it isn't there.
local function CraftCount()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local box = page and page.CreateMultipleInputBox
    local value = box and box.GetValue and box:GetValue()
    return math.max(1, tonumber(value) or 1)
end

-- A count box being typed in commits now: clicking a button doesn't take the focus away, and a
-- focused box would later write its old text over a changed count.
local function CommitFocusedBox()
    for _, row in ipairs(listRows) do
        if row.box:HasFocus() then row.box:ClearFocus() end
    end
end

-- Before a render: a focused box whose row is about to show another recipe, or none, commits
-- while the row still stands for the recipe the count was typed for.
local function CommitMovedBox(list)
    for i, row in ipairs(listRows) do
        local recipeID = list[i] and list[i].recipeID
        if row.box:HasFocus() and shownRecipes[i] ~= recipeID then row.box:ClearFocus() end
    end
end

local function NewText(parent, template, justify)
    local fs = parent:CreateFontString(nil, "ARTWORK", template or "GameFontHighlightSmall")
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

-- Material and craft list rows hold nothing but their widgets.
local function SetRowShown(row, on)
    for _, widget in pairs(row) do widget:SetShown(on) end
end

-- The panel's buttons are all as tall as its count boxes.
local function NewButton(text, width)
    return EspiUtils.NewButton(panel, width, 18, text)
end

-- Material row i: icon, name, need, have, short. Its place in the body is fixed.
local rows = EspiUtils.NewPool(function(i)
    local row = {}
    local y = MATERIALS_TOP - (i - 1) * ROW_HEIGHT
    row.icon = body:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(14, 14)
    row.icon:SetPoint("TOPLEFT", 10, y)
    row.name = NewText(body)
    row.name:SetWidth(150)
    row.need = NewText(body, nil, "RIGHT")
    row.need:SetWidth(NUMBER_WIDTH)
    row.need:SetPoint("TOPLEFT", NUMBERS_LEFT, y - 1)
    row.have = NewText(body, nil, "RIGHT")
    row.have:SetWidth(NUMBER_WIDTH)
    row.short = NewText(body, nil, "RIGHT")
    row.short:SetWidth(NUMBER_WIDTH)
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
    row.have:SetPoint("LEFT", row.need, "RIGHT", NUMBER_GAP, 0)
    row.short:SetPoint("LEFT", row.have, "RIGHT", NUMBER_GAP, 0)
    return row
end, SetRowShown)

-- Typed count: a whole number >= 1 is kept, anything else puts the saved count back.
local function CommitBox(box, recipeID)
    local entry = model.Entry(recipeID)
    if not entry then return end
    local value = tonumber(box:GetText())
    if value and value >= 1 then
        model.SetCount(recipeID, value)
    else
        box:SetText(entry.count)
    end
end

local function StepButtonClick(recipeID, sign)
    CommitFocusedBox()
    local entry = model.Entry(recipeID)
    if not entry then return end
    model.SetCount(recipeID, entry.count + sign * (IsShiftKeyDown() and SHIFT_STEP or 1))
end

-- Craft list row i: name, -, count box, +, x. Rows keep their index; the list reuses them, so
-- they act on the recipe they show (shownRecipes), not on the entry at their index.
listRows = EspiUtils.NewPool(function(i)
    local row = {}
    local y = LIST_TOP - (i - 1) * LIST_ROW_HEIGHT
    row.name = NewText(panel)
    row.name:SetWidth(180)
    row.name:SetWordWrap(false)
    row.name:SetPoint("TOPLEFT", 10, y - 3)
    row.minus = NewButton("-", 22)
    row.minus:SetPoint("TOPLEFT", 196, y)
    row.minus:SetScript("OnClick", function() StepButtonClick(shownRecipes[i], -1) end)
    row.box = EspiUtils.NewEditBox(panel, 34, 18)
    row.box:SetPoint("TOPLEFT", 228, y)
    row.box:SetNumeric(true)
    row.box:SetMaxLetters(#tostring(Core.MAX_COUNT))
    row.box:SetJustifyH("CENTER")
    row.box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    row.box:SetScript("OnEditFocusLost", function(self) CommitBox(self, shownRecipes[i]) end)
    row.box:SetScript("OnEscapePressed", function(self)
        local entry = model.Entry(shownRecipes[i])
        if entry then self:SetText(entry.count) end
        self:ClearFocus()
    end)
    row.plus = NewButton("+", 22)
    row.plus:SetPoint("TOPLEFT", 268, y)
    row.plus:SetScript("OnClick", function() StepButtonClick(shownRecipes[i], 1) end)
    row.remove = NewButton("x", 22)
    row.remove:SetPoint("TOPLEFT", 294, y)
    row.remove:SetScript("OnClick", function() model.Remove(shownRecipes[i]) end)
    EspiUtils.SetTooltip(row.minus, function() return "Fewer", "Shift-click for " .. SHIFT_STEP .. " fewer." end)
    EspiUtils.SetTooltip(row.plus, function() return "More", "Shift-click for " .. SHIFT_STEP .. " more." end)
    EspiUtils.SetTooltip(row.remove, function() return "Remove", "Takes this recipe off the craft list." end)
    return row
end, SetRowShown)

-- Each line hangs off the one above, so only the first is placed on render.
local stepLines
stepLines = EspiUtils.NewPool(function(i)
    local fs = NewText(body)
    fs:SetWidth(PANEL_WIDTH - 20)
    if i > 1 then fs:SetPoint("TOPLEFT", stepLines[i - 1], "TOPLEFT", 0, -ROW_HEIGHT) end
    return fs
end)

-- Fills the craft list rows; returns the y below them. Entries the breakdown left out
-- (reagents unreadable) are greyed.
local function RenderList(list, result)
    local readable = {}
    for _, entry in ipairs(result and result.entries or {}) do readable[entry.recipeID] = true end
    -- Only the unused ones: hiding a count box takes the focus from someone typing in it.
    listRows:HideFrom(#list + 1)
    shownRecipes = {}
    local y = LIST_TOP
    for i, entry in ipairs(list) do
        local row = listRows:Get(i)
        shownRecipes[i] = entry.recipeID
        local name = model.EntryName(entry)
        row.name:SetText(readable[entry.recipeID] and name or ("|cff999999" .. name .. "|r"))
        if not row.box:HasFocus() then row.box:SetText(entry.count) end
        y = y - LIST_ROW_HEIGHT
    end
    if #list > 0 then y = y - 4 end
    return y
end

-- The panel at y without a breakdown: a line saying why.
local function RenderEmpty(listed, y)
    rows:HideFrom(1)
    stepLines:HideFrom(1)
    panel.title:SetText(listed and "Craft list" or "Raw materials")
    panel.empty:SetText(listed and "No reagents found for the craft list."
        or model.Selected() and "No reagents found for the selected recipe."
        or "Select a recipe to see its raw materials.")
    panel.empty:ClearAllPoints()
    panel.empty:SetPoint("TOPLEFT", 10, y)
    panel:SetHeight(-y + 38)
end

-- Fills the material rows; returns the y below them in the body.
local function RenderMaterials(raw)
    rows:HideFrom(#raw + 1)
    for i, item in ipairs(raw) do
        local row = rows:Get(i)
        row.icon:SetTexture(C_Item.GetItemIconByID(item.id))
        row.name:SetText(item.name)
        row.need:SetText(item.need)
        row.have:SetText(item.have)
        if item.short > 0 then
            row.short:SetText("|cffff6060" .. item.short .. "|r")
        else
            row.short:SetText("|cff60ff60ok|r")
        end
    end
    return MATERIALS_TOP - #raw * ROW_HEIGHT
end

-- Fills the step lines from y in the body down; returns the y below them.
local function RenderSteps(result, y)
    local line = 0
    local function AddLine(text)
        line = line + 1
        stepLines:Get(line):SetText(text)
    end
    if #result.steps > 0 or #result.entries > 1 then AddLine("|cffffd100Craft in this order|r") end
    for _, text in ipairs(result.lines) do AddLine(text) end
    if result.note then AddLine("|cff999999" .. result.note .. "|r") end
    stepLines:HideFrom(line + 1)
    if line > 0 then
        stepLines[1]:ClearAllPoints()
        stepLines[1]:SetPoint("TOPLEFT", 10, y)
    end
    return y - line * ROW_HEIGHT
end

local function RenderPanel()
    -- Not IsShown: that stays true while the professions window is closed. OnShow refreshes.
    if not panel:IsVisible() then return end
    local list = model.List()
    CommitMovedBox(list) -- may change a count, so before anything reads the list
    listChanged = false
    local listed = #list > 0
    lastCount = CraftCount()
    local result = model.Breakdown(lastCount)
    panel.add:SetEnabled(model.Selected() ~= nil)
    panel.clear:SetEnabled(listed)
    panel.copy:SetEnabled(Core.ShortageText(result) ~= nil)
    model.Rendered()
    local y = RenderList(list, result)
    panel.columns:SetShown(result ~= nil)
    panel.empty:SetShown(result == nil)
    if not result then return RenderEmpty(listed, y) end
    panel.title:SetText(result.title)
    body:ClearAllPoints()
    body:SetPoint("TOPLEFT", 0, y)
    local bottom = RenderSteps(result, RenderMaterials(result.raw) - 8)
    panel:SetHeight(-(y + bottom) + 12)
end

local Refresh = EspiUtils.Debounce(function()
    -- PLAYER_REGEN_ENABLED refreshes again. A changed list can't wait: the rows would show old
    -- counts and removed recipes, whose buttons do nothing.
    if InCombatLockdown() and not listChanged then return end
    RenderPanel()
end, 0.1)

local function ListChanged()
    listChanged = true
    Refresh()
end

-- Shows or hides the panel and its toggle button to match the settings. enabled: the module is on.
local function UpdateShown(enabled)
    panel:SetShown(enabled and model.IsShown())
    toggle:SetShown(enabled)
    toggle:SetText(model.IsShown() and "Mats <" or "Mats >")
end

-- Builds the panel beside ProfessionsFrame, once. form is the crafting page's SchematicForm.
-- Returns { Refresh, ListChanged, UpdateShown, CommitFocusedBox }: call CommitFocusedBox before
-- adding to or clearing the list, and ListChanged after every change to it.
local function Attach(form, source)
    model = source
    local frame = _G.ProfessionsFrame
    local page = frame.CraftingPage

    panel = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    panel:SetSize(PANEL_WIDTH, 90)
    panel:SetPoint("TOPLEFT", frame, "TOPRIGHT", 70, -30)
    panel:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    panel:SetBackdropColor(0, 0, 0, 0.85)
    panel:SetFrameStrata(frame:GetFrameStrata())

    panel.title = NewText(panel, "GameFontNormal")
    panel.title:SetPoint("TOPLEFT", 10, -10)
    panel.title:SetWidth(PANEL_WIDTH - 20)
    panel.add = NewButton("Add selected", 100)
    panel.add:SetPoint("TOPLEFT", 10, -30)
    panel.add:SetScript("OnClick", function()
        if model.Selected() then model.AddSelected() end
    end)
    EspiUtils.SetTooltip(panel.add, function()
        return "Add selected", "Adds the selected recipe to the craft list at the Create box count, or adds that many more if it's already listed."
    end)
    panel.clear = NewButton("Clear", 60)
    panel.clear:SetPoint("LEFT", panel.add, "RIGHT", 6, 0)
    panel.clear:SetScript("OnClick", function() model.Clear() end)
    EspiUtils.SetTooltip(panel.clear, function() return "Clear", "Empties the craft list." end)
    panel.copy = NewButton("Copy list", 80)
    panel.copy:SetPoint("LEFT", panel.clear, "RIGHT", 6, 0)
    panel.copy:SetScript("OnClick", function() model.Copy() end)
    EspiUtils.SetTooltip(panel.copy, function()
        return "Copy list", "Shows what you're short of as text you can copy."
    end)
    body = CreateFrame("Frame", nil, panel)
    body:SetSize(PANEL_WIDTH, 1) -- contents hang below it; the size only gives it a valid rect
    body:SetPoint("TOPLEFT", 0, LIST_TOP) -- moved below the craft list on render
    panel.columns = CreateFrame("Frame", nil, body)
    panel.columns:SetAllPoints()
    local previous
    for _, label in ipairs({ "Need", "Have", "Short" }) do
        local fs = NewText(panel.columns, nil, "RIGHT")
        fs:SetWidth(NUMBER_WIDTH)
        if previous then
            fs:SetPoint("LEFT", previous, "RIGHT", NUMBER_GAP, 0)
        else
            fs:SetPoint("TOPLEFT", NUMBERS_LEFT, 0)
        end
        fs:SetText("|cffffd100" .. label .. "|r")
        previous = fs
    end
    panel.empty = NewText(panel) -- text and position set on render
    panel.empty:SetWidth(PANEL_WIDTH - 20)
    panel:SetScript("OnUpdate", function(self, elapsed)
        self.elapsed = (self.elapsed or 0) + elapsed
        if self.elapsed < 0.25 then return end
        self.elapsed = 0
        -- The Create box only matters while the list is empty.
        if #model.List() == 0 and CraftCount() ~= lastCount then Refresh() end
    end)
    panel:SetScript("OnShow", Refresh)

    toggle = EspiUtils.NewButton(frame, 64, 20) -- text set by UpdateShown
    toggle:SetPoint("TOPLEFT", frame, "TOPRIGHT", 70, -6)
    toggle:SetScript("OnClick", function() model.SetShown(not model.IsShown()) end)
    EspiUtils.SetTooltip(toggle, function()
        return "Raw materials", "Shows the raw materials for the selected recipe and the number in the Create box, or for everything on your craft list."
    end)

    hooksecurefunc(form, "Init", function(_, recipeInfo)
        model.Select(recipeInfo and recipeInfo.recipeID or nil)
    end)
    local box = page.CreateMultipleInputBox
    if box and box.SetValue then hooksecurefunc(box, "SetValue", Refresh) end
    -- A window first opened in combat already has a recipe selected by now.
    local current = form.GetRecipeInfo and form:GetRecipeInfo()
    model.Select(current and current.recipeID or nil)

    return { Refresh = Refresh, ListChanged = ListChanged, UpdateShown = UpdateShown, CommitFocusedBox = CommitFocusedBox }
end

EspiUtils.MaterialsPanel = {
    Attach = Attach,
    CraftCount = CraftCount,
}
