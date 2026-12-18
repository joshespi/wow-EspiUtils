-- Expands the selected profession recipe down to raw materials for the number of
-- crafts in the Create box. Recipes are indexed by output item while a profession is
-- open and saved per character, so intermediates from other professions resolve too.
-- Recipes added to the craft list are summed into one breakdown instead.

local _, EspiUtils = ...

local Print = EspiUtils.Printer("Materials", "66ccff")
local Core = EspiUtils.MaterialsCore -- loaded first (see the TOC)

local DEFAULTS = {
    enabled = true,
    showPanel = true,
    countBank = true,
    useIntermediates = true,
    expandOthers = true,
}
local PANEL_WIDTH = 330
local ROW_HEIGHT = 18
local LIST_ROW_HEIGHT = 22
local LIST_TOP = -54        -- y of the first craft list row, below the Add and Clear buttons
local SHIFT_STEP = 5        -- shift-click on - or + changes the count by this much

local db                    -- EspiUtilsDB.materials
local recipes               -- db.recipes: outputItemID -> { recipeID, yield, varies, profession, reagents }
local craftList             -- db.list: the craft list, { { recipeID, count, name }, ... }
local selectedRecipe        -- recipeID last shown in the crafting page
local indexScheduled = false
local refreshScheduled = false

local TS = C_TradeSkillUI
-- Needs the Dragonflight-era professions API; checked once at init.
local supported = TS and TS.GetAllRecipeIDs and TS.GetRecipeInfo and TS.GetRecipeSchematic
    and TS.GetBaseProfessionInfo and true or false

-- Item helpers ------------------------------------------------------------------------

local function ItemName(id)
    local name = C_Item.GetItemNameByID(id)
    if not name then C_Item.RequestLoadItemDataByID(id) end
    return name or ("item:" .. id)
end

-- Recipe index ------------------------------------------------------------------------

local function CurrentProfession()
    local ok, info = pcall(TS.GetBaseProfessionInfo)
    return ok and info and info.professionID or nil
end

-- The basic reagents of a schematic as { { id, qty }, ... }.
local function ReadReagents(schematic)
    -- Only optional and finishing slots are skipped; clients differ on how basic slots are typed.
    local kinds = Enum and Enum.CraftingReagentType
    local modifying, finishing = kinds and kinds.Modifying, kinds and kinds.Finishing
    local list = {}
    for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
        local reagent = slot.reagents and slot.reagents[1]
        if reagent and reagent.itemID and (slot.reagentType == nil or (slot.reagentType ~= modifying and slot.reagentType ~= finishing))
            and (slot.quantityRequired or 0) > 0 then
            list[#list + 1] = { id = reagent.itemID, qty = slot.quantityRequired }
        end
    end
    return list
end

local function IndexRecipes()
    indexScheduled = false
    local profession = CurrentProfession()
    for _, id in ipairs(TS.GetAllRecipeIDs() or {}) do
        local info = TS.GetRecipeInfo(id)
        if info and info.learned then
            local schematic = TS.GetRecipeSchematic(id, false)
            local output = schematic and schematic.outputItemID
            if output then
                local reagents = ReadReagents(schematic)
                local low = schematic.quantityMin or 1
                local yield = math.max(1, low)
                local old = recipes[output]
                -- Two recipes for one item: keep the higher yield.
                if #reagents > 0 and (not old or old.recipeID == id or yield > old.yield) then
                    recipes[output] = {
                        recipeID = id,
                        yield = yield,
                        varies = schematic.quantityMax ~= nil and schematic.quantityMax ~= low,
                        profession = profession,
                        reagents = reagents,
                    }
                end
            end
        end
    end
end

local function ScheduleIndex()
    if indexScheduled then return end
    indexScheduled = true
    C_Timer.After(0.5, IndexRecipes)
end

-- Expansion ---------------------------------------------------------------------------

local function RecipeName(id)
    local info = TS.GetRecipeInfo(id)
    return info and info.name
end

-- The src table MaterialsCore.ComputeList reads, built from the live WoW sources.
local function BuildSource(store, index)
    return {
        recipes = index,
        settings = store,
        profession = CurrentProfession(),
        reagents = function(id)
            local schematic = TS.GetRecipeSchematic(id, false)
            return schematic and ReadReagents(schematic) or nil
        end,
        recipeName = RecipeName,
        owned = function(id)
            return C_Item.GetItemCount(id, store.countBank, false, store.countBank) or 0
        end,
        itemName = ItemName,
    }
end

-- Combined breakdown of craft list entries (see MaterialsCore.lua); nil when none can be read.
-- Unsupported clients have no professions API to read from.
local function Compute(entries)
    return supported and entries and Core.ComputeList(BuildSource(db, recipes), entries) or nil
end

-- The selected recipe at count as a one-entry list, or nil when none is selected.
local function Preview(count)
    return selectedRecipe and { { recipeID = selectedRecipe, count = count } } or nil
end

-- Heading for a breakdown: "Craft list", or "name xN" for a preview.
local function BreakdownTitle(result, entries)
    if entries == craftList then return "Craft list" end
    local entry = result.entries[1]
    return ("%s x%d"):format(entry.name, entry.count)
end

local VARIES_NOTE = "Some yields vary; the minimum is assumed."

-- "Craft N x item" lines for a breakdown, intermediates first and the listed recipes last.
local function CraftLines(result)
    local lines = {}
    for _, step in ipairs(result.steps) do
        lines[#lines + 1] = ("Craft %d x %s"):format(step.crafts * step.yield, ItemName(step.id))
    end
    for _, entry in ipairs(result.entries) do
        lines[#lines + 1] = ("Craft %d x %s"):format(entry.count, entry.name)
    end
    return lines
end

-- Count from Blizzard's Create box; 1 when it isn't there.
local function CraftCount()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local box = page and page.CreateMultipleInputBox
    local value = box and box.GetValue and box:GetValue()
    return math.max(1, tonumber(value) or 1)
end

-- Craft list --------------------------------------------------------------------------

local ScheduleRefresh -- defined with the panel below

-- Name shown for a list entry: the one saved when it was added, else the live recipe name.
local function EntryName(entry)
    return entry.name or RecipeName(entry.recipeID) or ("recipe " .. entry.recipeID)
end

-- Adds count of recipeID to the list, or adds count to its entry if it's already listed.
local function AddToList(recipeID, count)
    -- Name saved now: it may not resolve later while another profession is open.
    local entry = Core.AddEntry(craftList, recipeID, count, RecipeName(recipeID))
    ScheduleRefresh()
    return entry
end

local function SetEntryCount(i, count)
    local entry = craftList[i]
    if not entry then return end
    entry.count = Core.ClampCount(count)
    ScheduleRefresh()
end

local listRows = {} -- craft list rows of the panel, by index

-- A count box being typed in commits now, while its row index still points at its entry:
-- clicking a button doesn't take the focus away, and removing an entry shifts the rows.
local function CommitFocusedBox()
    for _, row in ipairs(listRows) do
        if row.box:HasFocus() then row.box:ClearFocus() end
    end
end

local function RemoveEntry(i)
    if not craftList[i] then return end
    CommitFocusedBox()
    table.remove(craftList, i)
    ScheduleRefresh()
end

local function ClearList()
    CommitFocusedBox()
    wipe(craftList)
    ScheduleRefresh()
end

-- Panel -------------------------------------------------------------------------------

local panel, toggle
local rows = {}
local stepLines = {}
local lastCount

local function NewText(parent, template, justify)
    local fs = parent:CreateFontString(nil, "ARTWORK", template or "GameFontHighlightSmall")
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

local function NewButton(text, width)
    local button = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    button:SetSize(width, 18)
    button:SetText(text)
    return button
end

local function GetRow(i)
    local row = rows[i]
    if row then return row end
    row = {}
    row.icon = panel:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(14, 14)
    row.name = NewText(panel)
    row.name:SetWidth(150)
    row.need = NewText(panel, nil, "RIGHT")
    row.need:SetWidth(40)
    row.have = NewText(panel, nil, "RIGHT")
    row.have:SetWidth(40)
    row.short = NewText(panel, nil, "RIGHT")
    row.short:SetWidth(40)
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
    row.have:SetPoint("LEFT", row.need, "RIGHT", 6, 0)
    row.short:SetPoint("LEFT", row.have, "RIGHT", 6, 0)
    rows[i] = row
    return row
end

-- Material rows start below the craft list, so they're placed on every render.
local function PlaceRow(row, y)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("TOPLEFT", 10, y)
    row.need:ClearAllPoints()
    row.need:SetPoint("TOPLEFT", 188, y - 1)
end

-- Material and craft list rows hold nothing but their widgets.
local function SetRowShown(row, on)
    for _, widget in pairs(row) do widget:SetShown(on) end
end

-- Typed count: a whole number >= 1 is kept, anything else puts the saved count back.
local function CommitBox(box, i)
    local entry = craftList[i]
    if not entry then return end
    local value = tonumber(box:GetText())
    if value and value >= 1 then
        SetEntryCount(i, value)
    else
        box:SetText(entry.count)
    end
end

local function StepButtonClick(i, sign)
    local entry = craftList[i]
    if not entry then return end
    SetEntryCount(i, entry.count + sign * (IsShiftKeyDown() and SHIFT_STEP or 1))
end

-- Craft list row i: name, -, count box, +, x. Rows keep their index; the list reuses them.
local function GetListRow(i)
    local row = listRows[i]
    if row then return row end
    row = {}
    local y = LIST_TOP - (i - 1) * LIST_ROW_HEIGHT
    row.name = NewText(panel)
    row.name:SetWidth(180)
    row.name:SetWordWrap(false)
    row.name:SetPoint("TOPLEFT", 10, y - 3)
    row.minus = NewButton("-", 22)
    row.minus:SetPoint("TOPLEFT", 196, y)
    row.minus:SetScript("OnClick", function() StepButtonClick(i, -1) end)
    row.box = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    row.box:SetSize(34, 18)
    row.box:SetPoint("TOPLEFT", 228, y)
    row.box:SetAutoFocus(false)
    row.box:SetNumeric(true)
    row.box:SetMaxLetters(#tostring(Core.MAX_COUNT))
    row.box:SetJustifyH("CENTER")
    row.box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    row.box:SetScript("OnEditFocusLost", function(self) CommitBox(self, i) end)
    row.box:SetScript("OnEscapePressed", function(self)
        local entry = craftList[i]
        if entry then self:SetText(entry.count) end
        self:ClearFocus()
    end)
    row.plus = NewButton("+", 22)
    row.plus:SetPoint("TOPLEFT", 268, y)
    row.plus:SetScript("OnClick", function() StepButtonClick(i, 1) end)
    row.remove = NewButton("x", 22)
    row.remove:SetPoint("TOPLEFT", 294, y)
    row.remove:SetScript("OnClick", function() RemoveEntry(i) end)
    EspiUtils.SetTooltip(row.minus, function() return "Fewer", "Shift-click for " .. SHIFT_STEP .. " fewer." end)
    EspiUtils.SetTooltip(row.plus, function() return "More", "Shift-click for " .. SHIFT_STEP .. " more." end)
    EspiUtils.SetTooltip(row.remove, function() return "Remove", "Takes this recipe off the craft list." end)
    listRows[i] = row
    return row
end

local function GetStepLine(i, y)
    local fs = stepLines[i]
    if not fs then
        fs = NewText(panel)
        fs:SetWidth(PANEL_WIDTH - 20)
        stepLines[i] = fs
    end
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", 10, y)
    return fs
end

local function SetHeader(text)
    panel.title:SetText(text)
end

-- Fills the craft list rows; returns the y below them. Entries the breakdown left out
-- (reagents unreadable) are greyed.
local function RenderList(result)
    local readable = {}
    for _, entry in ipairs(result and result.entries or {}) do readable[entry.recipeID] = true end
    local y = LIST_TOP
    for i, entry in ipairs(craftList) do
        local row = GetListRow(i)
        SetRowShown(row, true)
        local name = EntryName(entry)
        row.name:SetText(readable[entry.recipeID] and name or ("|cff999999" .. name .. "|r"))
        if not row.box:HasFocus() then row.box:SetText(entry.count) end
        y = y - LIST_ROW_HEIGHT
    end
    if #craftList > 0 then y = y - 4 end
    return y
end

local function RenderPanel()
    if not (panel and panel:IsShown()) then return end
    local listed = #craftList > 0
    lastCount = CraftCount()
    -- An empty list previews the selected recipe at the Create box count.
    local entries = listed and craftList or Preview(lastCount)
    local result = entries and Compute(entries)
    for _, row in ipairs(rows) do SetRowShown(row, false) end
    for _, row in ipairs(listRows) do SetRowShown(row, false) end
    for _, fs in ipairs(stepLines) do fs:Hide() end
    panel.add:SetEnabled(selectedRecipe ~= nil)
    panel.clear:SetEnabled(listed)
    local y = RenderList(result)
    panel.columns:SetShown(result ~= nil)
    if not result then
        SetHeader(listed and "Craft list" or "Raw materials")
        panel.empty:SetText(listed and "No reagents found for the craft list."
            or selectedRecipe and "No reagents found for the selected recipe."
            or "Select a recipe to see its raw materials.")
        panel.empty:ClearAllPoints()
        panel.empty:SetPoint("TOPLEFT", 10, y)
        panel.empty:Show()
        panel:SetHeight(-y + 38)
        return
    end
    panel.empty:Hide()
    SetHeader(BreakdownTitle(result, entries))
    panel.firstColumn:ClearAllPoints()
    panel.firstColumn:SetPoint("TOPLEFT", 188, y)
    y = y - 22
    for i, item in ipairs(result.raw) do
        local row = GetRow(i)
        PlaceRow(row, y)
        SetRowShown(row, true)
        row.icon:SetTexture(C_Item.GetItemIconByID(item.id))
        row.name:SetText(item.name)
        row.need:SetText(item.need)
        row.have:SetText(item.have)
        if item.short > 0 then
            row.short:SetText("|cffff6060" .. item.short .. "|r")
        else
            row.short:SetText("|cff60ff60ok|r")
        end
        y = y - ROW_HEIGHT
    end
    y = y - 8
    local line = 0
    local function AddLine(text)
        line = line + 1
        local fs = GetStepLine(line, y)
        fs:SetText(text)
        fs:Show()
        y = y - ROW_HEIGHT
    end
    if #result.steps > 0 or #result.entries > 1 then AddLine("|cffffd100Craft in this order|r") end
    for _, text in ipairs(CraftLines(result)) do AddLine(text) end
    if result.varies then AddLine("|cff999999" .. VARIES_NOTE .. "|r") end
    panel:SetHeight(-y + 12)
end

local function Refresh()
    refreshScheduled = false
    if InCombatLockdown() then return end -- PLAYER_REGEN_ENABLED refreshes again
    RenderPanel()
end

function ScheduleRefresh()
    if refreshScheduled then return end
    refreshScheduled = true
    C_Timer.After(0.1, Refresh)
end

local function UpdateToggle()
    if not toggle then return end
    toggle:SetText(db.showPanel and "Mats <" or "Mats >")
end

local function SetPanelShown(on)
    db.showPanel = on and true or false
    if panel then panel:SetShown(db.enabled and db.showPanel) end
    UpdateToggle()
    ScheduleRefresh()
end

local attached = false
local function AttachPanel()
    if attached then return true end
    if InCombatLockdown() then return false end
    local frame = _G.ProfessionsFrame
    local page = frame and frame.CraftingPage
    local form = page and page.SchematicForm
    if not form then return false end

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
        if selectedRecipe then AddToList(selectedRecipe, CraftCount()) end
    end)
    EspiUtils.SetTooltip(panel.add, function()
        return "Add selected", "Adds the selected recipe to the craft list at the Create box count, or adds that many more if it's already listed."
    end)
    panel.clear = NewButton("Clear", 60)
    panel.clear:SetPoint("LEFT", panel.add, "RIGHT", 6, 0)
    panel.clear:SetScript("OnClick", ClearList)
    EspiUtils.SetTooltip(panel.clear, function() return "Clear", "Empties the craft list." end)
    panel.columns = CreateFrame("Frame", nil, panel)
    panel.columns:SetAllPoints()
    local previous
    for _, label in ipairs({ "Need", "Have", "Short" }) do
        local fs = NewText(panel.columns, nil, "RIGHT")
        fs:SetWidth(40)
        if previous then
            fs:SetPoint("LEFT", previous, "RIGHT", 6, 0)
        else
            fs:SetPoint("TOPLEFT", 188, LIST_TOP)
            panel.firstColumn = fs -- moved below the craft list on render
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
        if #craftList == 0 and CraftCount() ~= lastCount then ScheduleRefresh() end
    end)
    panel:SetScript("OnShow", ScheduleRefresh)

    toggle = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    toggle:SetSize(64, 20)
    toggle:SetPoint("TOPLEFT", frame, "TOPRIGHT", 70, -6)
    toggle:SetScript("OnClick", function() SetPanelShown(not db.showPanel) end)
    EspiUtils.SetTooltip(toggle, function()
        return "Raw materials", "Shows the raw materials for the selected recipe and the number in the Create box, or for everything on your craft list."
    end)

    hooksecurefunc(form, "Init", function(_, recipeInfo)
        selectedRecipe = recipeInfo and recipeInfo.recipeID or nil
        ScheduleRefresh()
    end)
    local box = page.CreateMultipleInputBox
    if box and box.SetValue then hooksecurefunc(box, "SetValue", ScheduleRefresh) end

    attached = true
    panel:SetShown(db.enabled and db.showPanel)
    toggle:SetShown(db.enabled)
    UpdateToggle()
    ScheduleRefresh()
    return true
end

local attacher = CreateFrame("Frame")
attacher:SetScript("OnEvent", function(self)
    if AttachPanel() then self:UnregisterAllEvents() end
end)

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
        ScheduleIndex()
    end
    ScheduleRefresh()
end)

local function Register()
    for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "BAG_UPDATE_DELAYED",
        "GET_ITEM_INFO_RECEIVED", "PLAYER_REGEN_ENABLED" }) do
        events:RegisterEvent(event)
    end
end

local function SetEnabled(on)
    db.enabled = on and true or false
    if db.enabled and supported then Register() else events:UnregisterAllEvents() end
    if panel then panel:SetShown(db.enabled and db.showPanel) end
    if toggle then toggle:SetShown(db.enabled) end
    ScheduleRefresh()
end

function EspiUtils.InitializeMaterials(settings)
    db = EspiUtils.SubTable(settings, "materials")
    EspiUtils.ApplyDefaults(db, DEFAULTS, { typed = true })
    recipes = EspiUtils.SubTable(db, "recipes")
    db.list = Core.SanitizeList(EspiUtils.SubTable(db, "list"))
    craftList = db.list
    if not supported then return end
    if not AttachPanel() then
        attacher:RegisterEvent("ADDON_LOADED")
        attacher:RegisterEvent("PLAYER_REGEN_ENABLED")
    end
    if db.enabled then Register() end
end

EspiUtils.Materials = {
    GetSettings = function() return db end,
    SetEnabled = SetEnabled,
    BuildSource = BuildSource,
    Set = function(key, on)
        if key == "showPanel" then return SetPanelShown(on) end
        db[key] = on and true or false
        ScheduleRefresh()
    end,
    ResetDefaults = function()
        EspiUtils.ApplyDefaults(db, DEFAULTS, { overwrite = true })
        SetEnabled(db.enabled)
        SetPanelShown(db.showPanel)
    end,
}

-- Chat ----------------------------------------------------------------------------------

local function SelectedReady()
    if not selectedRecipe or not (ProfessionsFrame and ProfessionsFrame:IsShown()) then
        Print("open a profession and select a recipe first.")
        return false
    end
    return true
end

-- Prints the breakdown of entries, or missing when none of it can be read.
local function PrintBreakdown(entries, missing)
    local result = Compute(entries)
    if not result then
        Print(missing)
        return
    end
    Print(BreakdownTitle(result, entries) .. ":")
    for _, item in ipairs(result.raw) do
        Print(("  %s: need %d, have %d%s"):format(item.name, item.need, item.have,
            item.short > 0 and (", short " .. item.short) or ""))
    end
    for _, text in ipairs(CraftLines(result)) do Print("  " .. text) end
    if result.varies then Print("  " .. VARIES_NOTE) end
end

-- A whole number >= 1 from text, or nil.
local function ParseCount(text)
    local n = text and tonumber(text)
    return n and Core.ClampCount(n) or nil
end

local USAGE = "/espiutils mats [count | add [count] | list | clear | on | off | status | panel] - raw materials of the selected recipe or the craft list"

-- action is already lowercased by the /espiutils dispatcher; value is the text after it.
function EspiUtils.HandleMaterialsCommand(action, value)
    if action == "on" then
        SetEnabled(true)
        Print("on.")
    elseif action == "off" then
        SetEnabled(false)
        Print("off.")
    elseif action == "status" then
        local n = 0
        for _ in pairs(recipes) do n = n + 1 end
        Print(("%s, panel %s, %d recipes known, %d on the craft list."):format(EspiUtils.OnOff(db.enabled),
            EspiUtils.OnOff(db.showPanel), n, #craftList))
    elseif action == "debug" then
        local schematic = selectedRecipe and TS.GetRecipeSchematic(selectedRecipe, false)
        for i, slot in ipairs(schematic and schematic.reagentSlotSchematics or {}) do
            local reagent = slot.reagents and slot.reagents[1]
            Print(("slot %d: type %s, qty %s, item %s"):format(i, tostring(slot.reagentType),
                tostring(slot.quantityRequired), tostring(reagent and reagent.itemID)))
        end
    elseif action == "panel" then
        SetPanelShown(not db.showPanel)
    elseif action == "add" then
        if not SelectedReady() then return end
        local count = ParseCount(value) or CraftCount()
        local entry = AddToList(selectedRecipe, count)
        Print(("added %d x %s (now %d)."):format(count, EntryName(entry), entry.count))
    elseif action == "clear" then
        ClearList()
        Print("craft list cleared.")
    elseif action == "list" then
        if #craftList == 0 then
            Print("the craft list is empty; select a recipe and use /espiutils mats add [count].")
        else
            PrintBreakdown(craftList, "no reagents found for the craft list.")
        end
    elseif action == "" or tonumber(action) then
        if not SelectedReady() then return end
        PrintBreakdown(Preview(ParseCount(action) or CraftCount()), "no reagents found for the selected recipe.")
    else
        Print(USAGE)
    end
end
