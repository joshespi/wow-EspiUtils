-- Expands the selected profession recipe down to raw materials for the number of
-- crafts in the Create box. Recipes are indexed by output item while a profession is
-- open and saved per character, so intermediates from other professions resolve too.
-- Recipes added to the craft list are summed into one breakdown instead.
-- Holds the data, settings and chat commands; the panel that shows them is MaterialsPanel.lua,
-- the line in item tooltips MaterialsTooltip.lua.

local _, EspiUtils = ...

local Print = EspiUtils.Printer("Materials", "66ccff")
local Core = EspiUtils.MaterialsCore   -- all loaded first (see the TOC)
local Panel = EspiUtils.MaterialsPanel
local Tooltip = EspiUtils.MaterialsTooltip

local DEFAULTS = {
    enabled = true,
    showPanel = true,
    countBank = true,
    useIntermediates = true,
    expandOthers = true,
    tooltip = true,
}

local db                    -- EspiUtilsDB.materials
local recipes               -- db.recipes: outputItemID -> { recipeID, yield, varies, profession, reagents }
local craftList             -- db.list: the craft list, { { recipeID, count, name }, ... }
local selectedRecipe        -- recipeID last shown in the crafting page
local indexed = {}          -- recipeID -> true once fully read this session

local view                  -- what MaterialsPanel's Attach returned; nil until the panel exists

local copyWindow            -- the shopping list window; nil until first opened
local RefreshCopy           -- brings an open copy window up to date; set below

-- Draws the same numbers again. The panel debounces its refreshes.
local function Redraw()
    if view then view.Refresh() end
    RefreshCopy()
end

-- Called after every change to what the panel shows.
local function OnChanged()
    Tooltip.Forget()
    Redraw()
end

-- Before adding to or clearing the craft list: a focused count box commits first, or it would
-- later write its text over the change.
local function CommitTyping()
    if view then view.CommitFocusedBox() end
end
local function OnListChanged()
    Tooltip.Forget()
    if view then view.ListChanged() end
    RefreshCopy()
end

local TS = C_TradeSkillUI
-- Needs the Dragonflight-era professions API. Without it init returns "unsupported" and
-- nothing else here runs.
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
    local id = ok and info and info.professionID
    return id and id ~= 0 and id or nil -- 0 until the window has its data
end

-- The basic reagents of a schematic as { { id, qty, otherRanks }, ... }. A slot lists one item
-- per quality rank: id is the first, otherRanks the rest (nil when there are none).
-- Also returns whether every needed slot had an item; one may not if its data isn't loaded.
local function ReadReagents(schematic)
    -- Only optional and finishing slots are skipped; clients differ on how basic slots are typed.
    local kinds = Enum and Enum.CraftingReagentType
    local modifying, finishing = kinds and kinds.Modifying, kinds and kinds.Finishing
    local list, complete = {}, true
    for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
        local reagent = slot.reagents and slot.reagents[1]
        local needed = (slot.reagentType == nil or (slot.reagentType ~= modifying and slot.reagentType ~= finishing))
            and (slot.quantityRequired or 0) > 0
        if needed and not (reagent and reagent.itemID) then
            complete = false
        elseif needed then
            local otherRanks
            for i = 2, #slot.reagents do
                local other = slot.reagents[i].itemID
                if other then
                    otherRanks = otherRanks or {}
                    otherRanks[#otherRanks + 1] = other
                end
            end
            list[#list + 1] = { id = reagent.itemID, qty = slot.quantityRequired, otherRanks = otherRanks }
        end
    end
    return list, complete
end

-- Items made per craft (the minimum), and whether that varies.
local function ReadYield(schematic)
    local low = schematic.quantityMin or 1
    return math.max(1, low), schematic.quantityMax ~= nil and schematic.quantityMax ~= low
end

-- Whether the open window lists this character's own recipes. Linked, guild and NPC windows
-- list someone else's as learned. Clients may lack any of these functions.
local function ShowsOwnRecipes()
    for _, name in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting" }) do
        if TS[name] and TS[name]() then return false end
    end
    return true
end

-- Reads the learned recipes not read yet this session into the index.
local function IndexRecipes()
    if not ShowsOwnRecipes() then return end
    -- Between two professions the lists may still be the old one's; a list update follows.
    if TS.IsDataSourceChanging and TS.IsDataSourceChanging() then return end
    local profession = CurrentProfession()
    local changed = false
    for _, id in ipairs(TS.GetAllRecipeIDs() or {}) do
        local info = not indexed[id] and TS.GetRecipeInfo(id)
        if info and info.learned then
            local schematic = TS.GetRecipeSchematic(id, false)
            local output = schematic and schematic.outputItemID
            if output then
                local reagents, complete = ReadReagents(schematic)
                local yield, varies = ReadYield(schematic)
                local old = recipes[output]
                -- Two recipes for one item: keep the higher yield.
                if #reagents > 0 and (not old or old.recipeID == id or yield > old.yield) then
                    recipes[output] = {
                        recipeID = id,
                        yield = yield,
                        varies = varies,
                        profession = profession,
                        reagents = reagents,
                    }
                    changed = true
                end
                -- Anything not loaded yet is read again on the next list update.
                if complete and #reagents > 0 and profession then indexed[id] = true end
            end
        end
    end
    if changed then OnChanged() end
end

local ScheduleIndex = EspiUtils.Debounce(IndexRecipes, 0.5)

-- Expansion ---------------------------------------------------------------------------

local function RecipeName(id)
    local info = TS.GetRecipeInfo(id)
    return info and info.name
end

-- The src table MaterialsCore.ComputeList reads, built from the live WoW sources. Its incomplete
-- field turns true when a listed recipe's reagents couldn't all be read (yet).
local function BuildSource(store, index)
    local src
    src = {
        recipes = index,
        settings = store,
        profession = CurrentProfession(),
        reagents = function(id)
            local schematic = TS.GetRecipeSchematic(id, false)
            local reagents, complete
            if schematic then reagents, complete = ReadReagents(schematic) end
            if not complete or #reagents == 0 then src.incomplete = true end
            if schematic then return reagents, ReadYield(schematic) end
        end,
        recipeName = RecipeName,
        owned = function(id)
            return C_Item.GetItemCount(id, store.countBank, false, store.countBank) or 0
        end,
        itemName = ItemName,
    }
    return src
end

-- Combined breakdown of craft list entries (see MaterialsCore.lua); nil when none can be read.
local function Compute(entries)
    return entries and Core.ComputeList(BuildSource(db, recipes), entries) or nil
end

-- The selected recipe at count as a one-entry list, or nil when none is selected.
local function Preview(count)
    return selectedRecipe and { { recipeID = selectedRecipe, count = count } } or nil
end

local VARIES_NOTE = "Some yields vary; the minimum is assumed."

-- N is the number of crafts; the items made are added when that is a different number.
local function CraftLine(crafts, name, yield)
    local line = ("Craft %d x %s"):format(crafts, name)
    return yield > 1 and ("%s (makes %d)"):format(line, crafts * yield) or line
end

-- The craft lines of a breakdown, intermediates first and the listed recipes last.
local function CraftLines(result)
    local lines = {}
    for _, step in ipairs(result.steps) do
        lines[#lines + 1] = CraftLine(step.crafts, ItemName(step.id), step.yield)
    end
    for _, entry in ipairs(result.entries) do
        lines[#lines + 1] = CraftLine(entry.count, entry.name, entry.yield)
    end
    return lines
end

-- ComputeList's result for entries plus what the panel and the chat both show: title ("Craft
-- list", or "name xN" for a preview), lines (the craft lines) and note (nil unless yields vary).
-- nil when none can be read.
local function Breakdown(entries)
    local result = Compute(entries)
    if not result then return nil end
    local first = result.entries[1]
    result.title = entries == craftList and "Craft list" or ("%s x%d"):format(first.name, first.count)
    result.lines = CraftLines(result)
    result.note = result.varies and VARIES_NOTE or nil
    return result
end

-- Craft list --------------------------------------------------------------------------

-- Adds count of recipeID to the list, or adds count to its entry if it's already listed.
local function AddToList(recipeID, count)
    CommitTyping()
    -- Name and profession saved now: they may not resolve later while another profession is open.
    local entry = Core.AddEntry(craftList, recipeID, count, RecipeName(recipeID), CurrentProfession())
    OnListChanged()
    return entry
end

-- recipeID's entry and its place in the list, or nil when it isn't listed.
local function FindEntry(recipeID)
    return Core.FindEntry(craftList, recipeID)
end

local function SetEntryCount(recipeID, count)
    local entry = FindEntry(recipeID)
    if not entry then return end
    entry.count = Core.ClampCount(count)
    OnListChanged()
end

local function RemoveEntry(recipeID)
    local _, i = FindEntry(recipeID)
    if not i then return end
    table.remove(craftList, i)
    OnListChanged()
end

local function ClearList()
    CommitTyping()
    wipe(craftList)
    OnListChanged()
end

-- The selected recipe's preview needs the window the selection was made in.
local function SelectedReady()
    if not selectedRecipe or not (ProfessionsFrame and ProfessionsFrame:IsShown()) then
        Print("open a profession and select a recipe first.")
        return false
    end
    return true
end

-- Shopping list -------------------------------------------------------------------------

-- What the panel shows: the craft list, or the selected recipe at count while it is empty.
local function ShownBreakdown(count)
    return Breakdown(#craftList > 0 and craftList or Preview(count))
end

local function CopyText()
    return Core.ShortageText(ShownBreakdown(Panel.CraftCount()))
end

local UpdateCopy = EspiUtils.Debounce(function()
    if copyWindow.IsShown() then copyWindow.Update(CopyText()) end
end, 0.1)

function RefreshCopy()
    if copyWindow and copyWindow.IsShown() then UpdateCopy() end
end

-- Opens the window with what's short, or prints why there is nothing to copy. Works without
-- the panel: the craft list needs no profession window.
local function CopyShoppingList()
    CommitTyping()
    local listed = #craftList > 0
    if not listed and not SelectedReady() then return end
    local result = ShownBreakdown(Panel.CraftCount())
    if not result then
        Print(("no reagents found for the %s."):format(listed and "craft list" or "selected recipe"))
        return
    end
    local text = Core.ShortageText(result)
    if not text then
        Print(("nothing is short for the %s."):format(listed and "craft list" or "selected recipe"))
        return
    end
    if not copyWindow then
        copyWindow = EspiUtils.NewCopyWindow("EspiUtilsShoppingList", "Shopping list", "Nothing is short.")
        -- Item names load late. Listened for here too: the module's events are off while it is.
        copyWindow.frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
        copyWindow.frame:SetScript("OnEvent", RefreshCopy)
    end
    copyWindow.Open(text)
end

-- Item tooltips -------------------------------------------------------------------------

-- What the tooltip line reads (see MaterialsTooltip.lua).
local tooltipSource = {
    IsOn = function() return #craftList > 0 and db.enabled and db.tooltip end,
    -- The craft list's breakdown (nil when none can be read), and whether all of it could be read.
    Breakdown = function()
        local src = BuildSource(db, recipes)
        return Core.ComputeList(src, craftList), not src.incomplete
    end,
}

-- Panel -------------------------------------------------------------------------------

-- Shows or hides the panel and its toggle button to match the settings, once attached.
local function UpdateShown()
    if view then view.UpdateShown(db.enabled) end
end

local function SetPanelShown(on)
    db.showPanel = on and true or false
    UpdateShown()
    OnChanged()
end

-- What the panel reads and changes (see MaterialsPanel.lua).
local model = {
    List = function() return craftList end,
    Entry = FindEntry,
    EntryName = function(entry) return Core.EntryName(entry, RecipeName) end,
    SetCount = SetEntryCount,
    Remove = RemoveEntry,
    Clear = ClearList,
    AddSelected = function() AddToList(selectedRecipe, Panel.CraftCount()) end,
    -- An empty list previews the selected recipe at the Create box count.
    Breakdown = ShownBreakdown,
    Copy = CopyShoppingList,
    Rendered = RefreshCopy,
    Selected = function() return selectedRecipe end,
    Select = function(recipeID)
        selectedRecipe = recipeID
        OnChanged()
    end,
    IsShown = function() return db.showPanel end,
    SetShown = SetPanelShown,
}

local function GetSchematicForm()
    local page = _G.ProfessionsFrame and _G.ProfessionsFrame.CraftingPage
    return page and page.SchematicForm
end

local function AttachPanel(form)
    view = Panel.Attach(form, model)
    UpdateShown()
    OnChanged()
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
        ScheduleIndex()
    end
    -- Item names (which load often) and the end of combat change no numbers.
    if event == "GET_ITEM_INFO_RECEIVED" or event == "PLAYER_REGEN_ENABLED" then Redraw() else OnChanged() end
end)

-- Crafting can use reagents straight from the bank. Not every client has both events.
local BANK_EVENTS = { "PLAYERBANKSLOTS_CHANGED", "PLAYERREAGENTBANKSLOTS_CHANGED" }

local function Register()
    for _, event in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "BAG_UPDATE_DELAYED",
        "GET_ITEM_INFO_RECEIVED", "PLAYER_REGEN_ENABLED" }) do
        events:RegisterEvent(event)
    end
    EspiUtils.RegisterEvents(events, BANK_EVENTS)
end

local function SetEnabled(on)
    db.enabled = on and true or false
    if db.enabled then
        Register()
        -- The window may have listed its recipes while the module was off.
        if ProfessionsFrame and ProfessionsFrame:IsShown() then ScheduleIndex() end
    else
        events:UnregisterAllEvents()
    end
    UpdateShown()
    OnChanged()
end

-- store: EspiUtilsDB.materials.
function EspiUtils.InitializeMaterials(store)
    db = store
    EspiUtils.ApplyDefaults(db, DEFAULTS)
    recipes = EspiUtils.SubTable(db, "recipes")
    local saved = EspiUtils.SubTable(db, "list")
    EspiUtils.CompactList(saved, function(entry) return entry end) -- SanitizeList stops at a hole
    db.list = Core.SanitizeList(saved)
    craftList = db.list
    if not supported then return "unsupported" end
    -- No message when the frame is missing: the chat commands work without the panel.
    EspiUtils.WhenFrame(GetSchematicForm, "Blizzard_Professions", AttachPanel, { combat = true })
    Tooltip.Attach(tooltipSource)
    if db.enabled then Register() end
end

EspiUtils.Materials = {
    GetSettings = function() return db end,
    SetEnabled = SetEnabled,
    BuildSource = BuildSource,
    Set = function(key, on)
        if key == "showPanel" then return SetPanelShown(on) end
        db[key] = on and true or false
        OnChanged()
    end,
    ResetDefaults = function()
        EspiUtils.ApplyDefaults(db, DEFAULTS, { overwrite = true })
        SetEnabled(db.enabled)
    end,
}

-- Chat ----------------------------------------------------------------------------------

-- Prints the breakdown of entries, or missing when none of it can be read.
local function PrintBreakdown(entries, missing)
    local result = Breakdown(entries)
    if not result then
        Print(missing)
        return
    end
    Print(result.title .. ":")
    for _, item in ipairs(result.raw) do
        Print(("  %s: need %d, have %d%s"):format(item.name, item.need, item.have,
            item.short > 0 and (", short " .. item.short) or ""))
    end
    for _, text in ipairs(result.lines) do Print("  " .. text) end
    if result.note then Print("  " .. result.note) end
end

-- A whole number >= 1 from text, or nil.
local function ParseCount(text)
    local n = text and tonumber(text)
    return n and Core.ClampCount(n) or nil
end

local USAGE = "[count | add [count] | list | copy | clear | on | off | status | panel | tooltip]"
EspiUtils.Materials.Usage = USAGE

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
    elseif action == "tooltip" then
        EspiUtils.Materials.Set("tooltip", not db.tooltip)
        Print(("craft list line in item tooltips %s."):format(EspiUtils.OnOff(db.tooltip)))
    elseif action == "add" then
        if not SelectedReady() then return end
        local count = ParseCount(value) or Panel.CraftCount()
        local entry = AddToList(selectedRecipe, count)
        Print(("added %d x %s (now %d)."):format(count, Core.EntryName(entry, RecipeName), entry.count))
    elseif action == "clear" then
        ClearList()
        Print("craft list cleared.")
    elseif action == "copy" then
        CopyShoppingList()
    elseif action == "list" then
        if #craftList == 0 then
            Print("the craft list is empty; select a recipe and use /espiutils mats add [count].")
        else
            PrintBreakdown(craftList, "no reagents found for the craft list.")
        end
    elseif action == "" or tonumber(action) then
        if not SelectedReady() then return end
        PrintBreakdown(Preview(ParseCount(action) or Panel.CraftCount()), "no reagents found for the selected recipe.")
    else
        Print("/espiutils mats " .. USAGE .. " - raw materials of the selected recipe or the craft list")
    end
end
