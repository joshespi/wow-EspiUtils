-- Expands the selected profession recipe down to raw materials for the number of
-- crafts in the Create box. Recipes are indexed by output item while a profession is
-- open and saved per character, so intermediates from other professions resolve too.

local _, EspiUtils = ...

local Print = EspiUtils.Printer("Materials", "66ccff")

local DEFAULTS = {
    enabled = true,
    showPanel = true,
    countBank = true,
    useIntermediates = true,
    expandOthers = true,
}
local MAX_DEPTH = 6
local PANEL_WIDTH = 330
local ROW_HEIGHT = 18

local db                    -- EspiUtilsDB.materials
local recipes               -- db.recipes: outputItemID -> { recipeID, yield, varies, profession, reagents }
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

local function Owned(id)
    return C_Item.GetItemCount(id, db.countBank, false, db.countBank) or 0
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

local function Lookup(id, ctx)
    local entry = recipes[id]
    if not entry or entry.recipeID == ctx.topRecipe then return nil end
    if not db.expandOthers and entry.profession and ctx.profession and entry.profession ~= ctx.profession then
        return nil
    end
    return entry
end

-- Adds `need` of id to the material rows (raw mats, plus intermediates used from the bags).
local function AddRaw(id, need, ctx)
    if need <= 0 then return end
    if not ctx.rawNeed[id] then
        ctx.rawNeed[id] = 0
        ctx.raw[#ctx.raw + 1] = id
    end
    ctx.rawNeed[id] = ctx.rawNeed[id] + need
end

local function Expand(id, need, ctx, path, depth)
    local entry = depth <= MAX_DEPTH and not path[id] and Lookup(id, ctx)
    if not entry then
        AddRaw(id, need, ctx)
        return
    end
    if db.useIntermediates then
        if ctx.pool[id] == nil then ctx.pool[id] = Owned(id) end
        local take = math.min(ctx.pool[id], need)
        ctx.pool[id] = ctx.pool[id] - take
        need = need - take
        -- Intermediates used from the bags still get a row, or they vanish from the list.
        AddRaw(id, take, ctx)
    end
    if need <= 0 then return end
    local crafts = math.ceil(need / entry.yield)
    path[id] = true
    for _, reagent in ipairs(entry.reagents) do
        Expand(reagent.id, reagent.qty * crafts, ctx, path, depth + 1)
    end
    path[id] = nil
    if entry.varies then ctx.varies = true end
    local step = ctx.stepOf[id]
    if not step then
        step = { id = id, crafts = 0, yield = entry.yield }
        ctx.stepOf[id] = step
        ctx.steps[#ctx.steps + 1] = step
    end
    step.crafts = step.crafts + crafts
end

-- Breakdown of `count` crafts of recipeID: { name, count, raw = { {id, need, have, short} },
-- steps = { {id, crafts, yield} }, varies }. nil when the recipe can't be read.
local function Compute(recipeID, count)
    local schematic = TS.GetRecipeSchematic(recipeID, false)
    if not schematic then return nil end
    local reagents = ReadReagents(schematic)
    if #reagents == 0 then return nil end
    local ctx = {
        topRecipe = recipeID, profession = CurrentProfession(),
        raw = {}, rawNeed = {}, steps = {}, stepOf = {}, pool = {}, varies = false,
    }
    for _, reagent in ipairs(reagents) do
        Expand(reagent.id, reagent.qty * count, ctx, {}, 1)
    end
    local result = { count = count, raw = {}, steps = ctx.steps, varies = ctx.varies }
    local info = TS.GetRecipeInfo(recipeID)
    result.name = info and info.name or ("recipe " .. recipeID)
    for _, id in ipairs(ctx.raw) do
        local need = ctx.rawNeed[id]
        local have = Owned(id)
        result.raw[#result.raw + 1] = { id = id, need = need, have = have, short = math.max(0, need - have),
            name = ItemName(id) }
    end
    -- What you're missing first, then by name.
    table.sort(result.raw, function(a, b)
        if a.short ~= b.short then return a.short > b.short end
        return a.name < b.name
    end)
    return result
end

local VARIES_NOTE = "Some yields vary; the minimum is assumed."

-- "Craft N x item" lines for a breakdown, intermediates first and the recipe itself last.
local function CraftLines(result)
    local lines = {}
    for _, step in ipairs(result.steps) do
        lines[#lines + 1] = ("Craft %d x %s"):format(step.crafts * step.yield, ItemName(step.id))
    end
    lines[#lines + 1] = ("Craft %d x %s"):format(result.count, result.name)
    return lines
end

-- Count from Blizzard's Create box; 1 when it isn't there.
local function CraftCount()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local box = page and page.CreateMultipleInputBox
    local value = box and box.GetValue and box:GetValue()
    return math.max(1, tonumber(value) or 1)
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
    local y = -58 - (i - 1) * ROW_HEIGHT
    row.icon:SetPoint("TOPLEFT", 10, y)
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
    row.need:SetPoint("TOPLEFT", 188, y - 1)
    row.have:SetPoint("LEFT", row.need, "RIGHT", 6, 0)
    row.short:SetPoint("LEFT", row.have, "RIGHT", 6, 0)
    rows[i] = row
    return row
end

local function ShowRow(row, on)
    row.icon:SetShown(on)
    row.name:SetShown(on)
    row.need:SetShown(on)
    row.have:SetShown(on)
    row.short:SetShown(on)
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

local function RenderPanel()
    if not (panel and panel:IsShown()) then return end
    local count = CraftCount()
    lastCount = count
    local result = selectedRecipe and Compute(selectedRecipe, count)
    for _, row in ipairs(rows) do ShowRow(row, false) end
    for _, fs in ipairs(stepLines) do fs:Hide() end
    panel.columns:SetShown(result ~= nil)
    if not result then
        SetHeader("Raw materials")
        panel.empty:Show()
        panel:SetHeight(90)
        return
    end
    panel.empty:Hide()
    SetHeader(("%s x%d"):format(result.name, count))
    for i, item in ipairs(result.raw) do
        local row = GetRow(i)
        ShowRow(row, true)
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
    local y = -58 - #result.raw * ROW_HEIGHT - 8
    local line = 0
    local function AddLine(text)
        line = line + 1
        local fs = GetStepLine(line, y)
        fs:SetText(text)
        fs:Show()
        y = y - ROW_HEIGHT
    end
    if #result.steps > 0 then AddLine("|cffffd100Craft in this order|r") end
    for _, text in ipairs(CraftLines(result)) do AddLine(text) end
    if result.varies then AddLine("|cff999999" .. VARIES_NOTE .. "|r") end
    panel:SetHeight(-y + 12)
end

local function Refresh()
    refreshScheduled = false
    if InCombatLockdown() then return end -- PLAYER_REGEN_ENABLED refreshes again
    RenderPanel()
end

local function ScheduleRefresh()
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
    panel.columns = CreateFrame("Frame", nil, panel)
    panel.columns:SetAllPoints()
    local previous
    for _, label in ipairs({ "Need", "Have", "Short" }) do
        local fs = NewText(panel.columns, nil, "RIGHT")
        fs:SetWidth(40)
        if previous then fs:SetPoint("LEFT", previous, "RIGHT", 6, 0) else fs:SetPoint("TOPLEFT", 188, -36) end
        fs:SetText("|cffffd100" .. label .. "|r")
        previous = fs
    end
    panel.empty = NewText(panel)
    panel.empty:SetPoint("TOPLEFT", 10, -34)
    panel.empty:SetWidth(PANEL_WIDTH - 20)
    panel.empty:SetText("Select a recipe to see its raw materials.")
    panel:SetScript("OnUpdate", function(self, elapsed)
        self.elapsed = (self.elapsed or 0) + elapsed
        if self.elapsed < 0.25 then return end
        self.elapsed = 0
        if CraftCount() ~= lastCount then ScheduleRefresh() end
    end)
    panel:SetScript("OnShow", ScheduleRefresh)

    toggle = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    toggle:SetSize(64, 20)
    toggle:SetPoint("TOPLEFT", frame, "TOPRIGHT", 70, -6)
    toggle:SetScript("OnClick", function() SetPanelShown(not db.showPanel) end)
    EspiUtils.SetTooltip(toggle, function()
        return "Raw materials", "Shows the raw materials for the selected recipe and the number in the Create box."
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

-- Spec seam: only exists when a spec sets EspiUtils.__materialsTest before loading this file.
if EspiUtils.__materialsTest then
    EspiUtils.Materials._test = { Compute = Compute, MAX_DEPTH = MAX_DEPTH }
end

-- Chat ----------------------------------------------------------------------------------

local function PrintBreakdown(count)
    if not selectedRecipe or not (ProfessionsFrame and ProfessionsFrame:IsShown()) then
        Print("open a profession and select a recipe first.")
        return
    end
    count = count or CraftCount()
    local result = Compute(selectedRecipe, count)
    if not result then
        Print("no reagents found for the selected recipe.")
        return
    end
    Print(("%s x%d:"):format(result.name, count))
    for _, item in ipairs(result.raw) do
        Print(("  %s: need %d, have %d%s"):format(item.name, item.need, item.have,
            item.short > 0 and (", short " .. item.short) or ""))
    end
    for _, text in ipairs(CraftLines(result)) do Print("  " .. text) end
    if result.varies then Print("  " .. VARIES_NOTE) end
end

-- action is already lowercased by the /espiutils dispatcher.
function EspiUtils.HandleMaterialsCommand(action)
    if action == "on" then
        SetEnabled(true)
        Print("on.")
    elseif action == "off" then
        SetEnabled(false)
        Print("off.")
    elseif action == "status" then
        local n = 0
        for _ in pairs(recipes) do n = n + 1 end
        Print(("%s, panel %s, %d recipes known."):format(EspiUtils.OnOff(db.enabled), EspiUtils.OnOff(db.showPanel), n))
    elseif action == "debug" then
        local schematic = selectedRecipe and TS.GetRecipeSchematic(selectedRecipe, false)
        for i, slot in ipairs(schematic and schematic.reagentSlotSchematics or {}) do
            local reagent = slot.reagents and slot.reagents[1]
            Print(("slot %d: type %s, qty %s, item %s"):format(i, tostring(slot.reagentType),
                tostring(slot.quantityRequired), tostring(reagent and reagent.itemID)))
        end
    elseif action == "panel" then
        SetPanelShown(not db.showPanel)
    elseif action == "" or tonumber(action) then
        PrintBreakdown(tonumber(action) and math.max(1, math.floor(tonumber(action))) or nil)
    else
        Print("/espiutils mats [count | on | off | status | panel] - raw materials of the selected recipe")
    end
end
