-- Specs for the WoW-facing side of Materials.lua: how BuildSource builds the src table for
-- MaterialsCore from the live API, the recipe index, the saved craft list on load, and the chat
-- commands that work without a selected recipe. Run with: busted spec/materials_adapter_spec.lua
-- The WoW APIs are stubbed; the owned, itemName, reagents, recipeName and profession members
-- of the src table returned by Materials.BuildSource are called directly.

local helpers = require("helpers")

local REAGENT = helpers.REAGENT_TYPE
local MODIFYING, FINISHING, BASIC = REAGENT.Modifying, REAGENT.Finishing, REAGENT.Basic
local BOLT, THREAD, DUST, TOOL = 10, 20, 30, 40

local restore

-- opts: slots (reagentSlotSchematics of recipe 1), info (GetRecipeInfo(1) result), noSchematic,
-- names (itemID -> name), counts (itemID -> count), profession (a function or a professionID),
-- settings (overrides for the materials db), recipes (the open profession's recipes, see
-- Recipe; GetAllRecipeIDs lists them by ID), noAPI (true: no C_TradeSkillUI at all, or the name
-- of a function it lacks), api (extra C_TradeSkillUI functions), window (a ProfessionsFrame exists)
-- Returns the addon, the settings table, and a record of what the stubs and core saw, with the
-- fake ui, timer and events and the ProfessionsFrame.
local function Setup(opts)
    opts = opts or {}
    local known = opts.recipes or {}
    local ui, timer, events = helpers.FakeUI(), helpers.FakeTimer(), helpers.FakeEvents()
    local frame = opts.window and helpers.FakeProfessionsFrame(ui) or nil
    local reads = {} -- schematic reads by recipe ID

    local seen = helpers.FakeCrafting({
        timer = timer, frame = frame, names = opts.names, counts = opts.counts,
        -- Frames without a parent only listen for events; the rest are the panel's widgets.
        CreateFrame = function(kind, name, parent, template)
            if parent then return ui.CreateFrame(kind, name, parent, template) end
            return events.CreateFrame()
        end,
        tradeSkill = {
            GetAllRecipeIDs = function()
                local ids = {}
                for id in pairs(known) do ids[#ids + 1] = id end
                table.sort(ids)
                return ids
            end,
            GetRecipeInfo = function(id)
                if known[id] then return { name = "Recipe " .. id, learned = known[id].learned } end
                if id == 1 then return opts.info end
                return { name = "Recipe " .. id, learned = true }
            end,
            GetRecipeSchematic = function(id)
                if known[id] then
                    reads[id] = (reads[id] or 0) + 1
                    return known[id].schematic
                end
                if id == 1 and not opts.noSchematic then
                    return { outputItemID = 100, reagentSlotSchematics = opts.slots or {} }
                end
            end,
            GetBaseProfessionInfo = function()
                if type(opts.profession) == "function" then return opts.profession() end
                return { professionID = opts.profession }
            end,
        },
    })
    seen.ui, seen.timer, seen.events, seen.frame, seen.reads = ui, timer, events, frame, reads
    for name, fn in pairs(opts.api or {}) do _G.C_TradeSkillUI[name] = fn end
    if opts.noAPI == true then
        _G.C_TradeSkillUI = nil
    elseif opts.noAPI then
        _G.C_TradeSkillUI[opts.noAPI] = nil
    end

    local addon = helpers.FakeAddon({ SetTooltip = function() end })
    helpers.LoadMaterials(addon)

    local settings = { materials = {} }
    for k, v in pairs(opts.settings or {}) do settings.materials[k] = v end
    addon.InitializeMaterials(settings.materials)
    return addon, settings, seen
end

local function Slot(id, qty, kind)
    return { reagents = { { itemID = id } }, quantityRequired = qty, reagentType = kind }
end

-- A learned recipe for opts.recipes making output from slots. extra overrides schematic fields.
local function Recipe(output, slots, extra)
    local schematic = { outputItemID = output, reagentSlotSchematics = slots, quantityMin = 1, quantityMax = 1 }
    for k, v in pairs(extra or {}) do schematic[k] = v end
    return { learned = true, schematic = schematic }
end

-- The professions window reports its recipes, and the debounced indexing runs.
local function ListUpdate(seen)
    seen.events.Fire("TRADE_SKILL_LIST_UPDATE")
    seen.timer.Flush()
end

-- The src table for the addon's current settings and an empty recipe index.
local function Src(addon)
    return addon.Materials.BuildSource(addon.Materials.GetSettings(), {})
end

describe("Materials adapter", function()
    after_each(function()
        if restore then restore() end
        restore = nil
    end)

    local function Run(opts)
        restore = helpers.SaveGlobals(helpers.CRAFTING_GLOBALS)
        return Setup(opts)
    end

    describe("Owned", function()
        it("counts a nil item count as 0", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) } })
            assert.equals(0, Src(addon).owned(BOLT))
        end)

        it("reports the count the API returns", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, counts = { [BOLT] = 5 } })
            assert.equals(5, Src(addon).owned(BOLT))
        end)

        it("passes countBank true as both the bank and reagent bank flags", function()
            local addon, _, seen = Run({ slots = { Slot(BOLT, 2, BASIC) }, settings = { countBank = true } })
            Src(addon).owned(BOLT)
            assert.is_true(#seen.countCalls > 0)
            for _, call in ipairs(seen.countCalls) do
                assert.same({ id = BOLT, true, false, true }, call)
            end
        end)

        it("passes countBank false as both the bank and reagent bank flags", function()
            local addon, _, seen = Run({ slots = { Slot(BOLT, 2, BASIC) }, settings = { countBank = false } })
            Src(addon).owned(BOLT)
            assert.is_true(#seen.countCalls > 0)
            for _, call in ipairs(seen.countCalls) do
                assert.same({ id = BOLT, false, false, false }, call)
            end
        end)
    end)

    describe("ItemName", function()
        it("uses the loaded name without requesting item data", function()
            local addon, _, seen = Run({ slots = { Slot(BOLT, 2, BASIC) }, names = { [BOLT] = "Bolt of Cloth" } })
            assert.equals("Bolt of Cloth", Src(addon).itemName(BOLT))
            assert.same({}, seen.requested)
        end)

        it("falls back to item:<id> and requests the item data when the name is not loaded", function()
            local addon, _, seen = Run({ slots = { Slot(BOLT, 2, BASIC) } })
            assert.equals("item:" .. BOLT, Src(addon).itemName(BOLT))
            assert.is_true(#seen.requested > 0)
            for _, id in ipairs(seen.requested) do assert.equals(BOLT, id) end
        end)
    end)

    describe("ReadReagents", function()
        it("leaves out modifying and finishing slots", function()
            local addon = Run({ slots = {
                Slot(BOLT, 2, BASIC),
                Slot(THREAD, 1, MODIFYING),
                Slot(DUST, 1, FINISHING),
            } })
            local list = Src(addon).reagents(1)
            assert.equals(1, #list)
            assert.equals(BOLT, list[1].id)
        end)

        it("keeps slots with no reagentType", function()
            local addon = Run({ slots = { Slot(BOLT, 2, nil) } })
            local list = Src(addon).reagents(1)
            assert.equals(1, #list)
            assert.equals(2, list[1].qty)
        end)

        it("drops slots with no item or a zero quantity", function()
            local addon = Run({ slots = {
                Slot(BOLT, 2, BASIC),
                { reagents = {}, quantityRequired = 3, reagentType = BASIC },
                { quantityRequired = 3, reagentType = BASIC },
                Slot(THREAD, 0, BASIC),
                { reagents = { { itemID = DUST } }, reagentType = BASIC },
            } })
            local list = Src(addon).reagents(1)
            assert.equals(1, #list)
            assert.equals(BOLT, list[1].id)
        end)

        it("keeps the item IDs of the other quality ranks", function()
            local addon = Run({ slots = {
                { reagents = { { itemID = BOLT }, { itemID = 11 }, { itemID = 12 } }, quantityRequired = 2, reagentType = BASIC },
                Slot(THREAD, 1, BASIC),
            } })
            assert.same({ { id = BOLT, qty = 2, otherRanks = { 11, 12 } }, { id = THREAD, qty = 1 } },
                Src(addon).reagents(1))
        end)

        it("returns an empty list when every slot is dropped", function()
            local addon = Run({ slots = { Slot(THREAD, 1, MODIFYING), Slot(BOLT, 0, BASIC) } })
            assert.same({}, Src(addon).reagents(1))
        end)
    end)

    describe("BuildSource", function()
        it("returns nil when the recipe has no schematic", function()
            local addon = Run({ noSchematic = true })
            assert.is_nil(Src(addon).reagents(1))
        end)

        it("names the result after the recipe info", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, info = { name = "Bolt Stew" } })
            assert.equals("Bolt Stew", Src(addon).recipeName(1))
        end)

        it("returns no name when the recipe info has no name", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, info = {} })
            assert.is_nil(Src(addon).recipeName(1))
        end)

        it("returns no name when there is no recipe info", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, info = nil })
            assert.is_nil(Src(addon).recipeName(1))
        end)

        it("passes the current profession ID as src.profession", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, profession = 7 })
            assert.equals(7, Src(addon).profession)
        end)

        it("passes nil as src.profession when GetBaseProfessionInfo errors", function()
            local addon = Run({
                slots = { Slot(BOLT, 2, BASIC) },
                profession = function() error("no profession open") end,
            })
            assert.is_nil(Src(addon).profession)
        end)

        it("passes nil as src.profession while the profession ID is 0", function()
            local addon = Run({ slots = { Slot(BOLT, 2, BASIC) }, profession = 0 })
            assert.is_nil(Src(addon).profession)
        end)

        it("passes nil as src.profession when no profession info comes back", function()
            local addon = Run({
                slots = { Slot(BOLT, 2, BASIC) },
                profession = function() return nil end,
            })
            assert.is_nil(Src(addon).profession)
        end)
    end)

    describe("recipe index", function()
        -- The saved index after one list update with these recipes. saved: the index loaded.
        local function Index(known, saved)
            local _, settings, seen = Run({ recipes = known, profession = 7, settings = { recipes = saved } })
            ListUpdate(seen)
            return settings.materials.recipes
        end

        it("saves a learned recipe under its output item", function()
            assert.same({ [BOLT] = {
                recipeID = 5, yield = 2, varies = false, profession = 7, reagents = { { id = THREAD, qty = 3 } },
            } }, Index({ [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }, { quantityMin = 2, quantityMax = 2 }) }))
        end)

        it("indexes when the professions window opens", function()
            local _, settings, seen = Run({ recipes = { [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }) } })
            seen.events.Fire("TRADE_SKILL_SHOW")
            seen.timer.Flush()
            assert.equals(5, settings.materials.recipes[BOLT].recipeID)
        end)

        it("leaves out recipes that aren't learned", function()
            local unlearned = Recipe(DUST, { Slot(THREAD, 1, BASIC) })
            unlearned.learned = false
            local index = Index({ [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }), [6] = unlearned })
            assert.equals(5, index[BOLT].recipeID)
            assert.is_nil(index[DUST])
        end)

        it("leaves out recipes with no output item or no basic reagents", function()
            assert.same({}, Index({
                [5] = Recipe(nil, { Slot(THREAD, 3, BASIC) }),
                [6] = Recipe(BOLT, { Slot(THREAD, 1, MODIFYING) }),
            }))
        end)

        it("keeps the higher yield of two recipes for one item, whichever is read first", function()
            local low = Recipe(BOLT, { Slot(THREAD, 1, BASIC) }, { quantityMin = 1, quantityMax = 1 })
            local high = Recipe(BOLT, { Slot(DUST, 1, BASIC) }, { quantityMin = 3, quantityMax = 3 })
            local index = Index({ [5] = low, [6] = high })
            assert.equals(6, index[BOLT].recipeID)
            assert.equals(3, index[BOLT].yield)
            restore()
            index = Index({ [5] = high, [6] = low })
            assert.equals(5, index[BOLT].recipeID)
            assert.equals(3, index[BOLT].yield)
        end)

        it("re-reads a recipe saved in an earlier session, even to a lower yield", function()
            local index = Index({ [5] = Recipe(BOLT, { Slot(THREAD, 4, BASIC) }) }, {
                [BOLT] = { recipeID = 5, yield = 9, varies = true, profession = 1, reagents = { { id = DUST, qty = 1 } } },
            })
            assert.same({ recipeID = 5, yield = 1, varies = false, profession = 7,
                reagents = { { id = THREAD, qty = 4 } } }, index[BOLT])
        end)

        it("keeps saved recipes of other professions", function()
            local saved = { recipeID = 8, yield = 1, varies = false, profession = 1, reagents = { { id = THREAD, qty = 1 } } }
            local index = Index({ [5] = Recipe(BOLT, { Slot(THREAD, 4, BASIC) }) }, { [DUST] = saved })
            assert.equals(saved, index[DUST])
            assert.equals(5, index[BOLT].recipeID)
        end)

        it("reads a quantityMin of 0 or nil as a yield of 1", function()
            local none = Recipe(DUST, { Slot(THREAD, 1, BASIC) })
            none.schematic.quantityMin = nil
            local index = Index({
                [5] = Recipe(BOLT, { Slot(THREAD, 1, BASIC) }, { quantityMin = 0, quantityMax = 0 }),
                [6] = none,
            })
            assert.equals(1, index[BOLT].yield)
            assert.is_false(index[BOLT].varies)
            assert.equals(1, index[DUST].yield)
            assert.is_false(index[DUST].varies)
        end)

        it("flags varies when the most made differs from the least", function()
            local noMax = Recipe(DUST, { Slot(THREAD, 1, BASIC) })
            noMax.schematic.quantityMax = nil
            local index = Index({
                [5] = Recipe(BOLT, { Slot(THREAD, 1, BASIC) }, { quantityMin = 2, quantityMax = 4 }),
                [6] = noMax,
            })
            assert.is_true(index[BOLT].varies)
            assert.equals(2, index[BOLT].yield)
            assert.is_false(index[DUST].varies)
        end)

        it("skips optional and finishing slots", function()
            local index = Index({ [5] = Recipe(BOLT, {
                Slot(DUST, 1, MODIFYING), Slot(THREAD, 3, BASIC), Slot(TOOL, 1, FINISHING),
            }) })
            assert.same({ { id = THREAD, qty = 3 } }, index[BOLT].reagents)
        end)

        describe("reading once per session", function()
            it("doesn't read a recipe again on later list updates", function()
                local _, _, seen = Run({ profession = 7, recipes = { [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }) } })
                ListUpdate(seen)
                ListUpdate(seen)
                assert.same({ [5] = 1 }, seen.reads)
            end)

            it("indexes a recipe learned later", function()
                local recipe = Recipe(BOLT, { Slot(THREAD, 3, BASIC) })
                recipe.learned = false
                local _, settings, seen = Run({ profession = 7, recipes = { [5] = recipe } })
                ListUpdate(seen)
                assert.same({}, settings.materials.recipes)
                recipe.learned = true
                ListUpdate(seen)
                assert.equals(5, settings.materials.recipes[BOLT].recipeID)
            end)

            -- Each case: a recipe whose data isn't all there yet, and what loading it does.
            local full = { Slot(THREAD, 3, BASIC), Slot(DUST, 1, BASIC) }
            local cases = {
                ["schematic"] = function(recipe) recipe.schematic = nil end,
                ["output item"] = function(recipe) recipe.schematic.outputItemID = nil end,
                ["reagent slots"] = function(recipe) recipe.schematic.reagentSlotSchematics = {} end,
                ["one slot's item"] = function(recipe)
                    recipe.schematic.reagentSlotSchematics = { full[1], { reagents = {}, quantityRequired = 1, reagentType = BASIC } }
                end,
            }
            for what, unload in pairs(cases) do
                it("reads a recipe again when its " .. what .. " wasn't loaded", function()
                    local known = { [5] = Recipe(BOLT, full) }
                    unload(known[5])
                    local _, settings, seen = Run({ profession = 7, recipes = known })
                    ListUpdate(seen)
                    known[5] = Recipe(BOLT, full)
                    ListUpdate(seen)
                    assert.same({ { id = THREAD, qty = 3 }, { id = DUST, qty = 1 } },
                        settings.materials.recipes[BOLT].reagents)
                end)
            end

            it("reads recipes again when the profession wasn't known", function()
                local profession = 0
                local _, settings, seen = Run({
                    profession = function() return { professionID = profession } end,
                    recipes = { [5] = Recipe(BOLT, full) },
                })
                ListUpdate(seen)
                profession = 7
                ListUpdate(seen)
                assert.equals(7, settings.materials.recipes[BOLT].profession)
            end)

            it("waits while the window switches professions", function()
                local changing = true
                local _, settings, seen = Run({
                    profession = 7, recipes = { [5] = Recipe(BOLT, full) },
                    api = { IsDataSourceChanging = function() return changing end },
                })
                ListUpdate(seen)
                assert.same({}, settings.materials.recipes)
                changing = false
                ListUpdate(seen)
                assert.equals(5, settings.materials.recipes[BOLT].recipeID)
            end)
        end)

        for _, name in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting" }) do
            it("leaves out someone else's recipes: " .. name, function()
                local foreign = true
                local _, settings, seen = Run({
                    profession = 7, recipes = { [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }) },
                    api = { [name] = function() return foreign end },
                })
                ListUpdate(seen)
                assert.same({}, settings.materials.recipes)
                foreign = false -- the character's own window
                ListUpdate(seen)
                assert.equals(5, settings.materials.recipes[BOLT].recipeID)
            end)
        end

        it("indexes when turned on with the professions window open", function()
            local addon, settings, seen = Run({
                window = true, recipes = { [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }) }, settings = { enabled = false },
            })
            ListUpdate(seen)
            assert.same({}, settings.materials.recipes)
            addon.Materials.SetEnabled(true)
            seen.timer.Flush()
            assert.equals(5, settings.materials.recipes[BOLT].recipeID)
        end)

        it("doesn't index when turned on with the professions window closed", function()
            local addon, settings, seen = Run({
                window = true, recipes = { [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }) }, settings = { enabled = false },
            })
            seen.frame:Hide()
            addon.Materials.SetEnabled(true)
            seen.timer.Flush()
            assert.same({}, settings.materials.recipes)
        end)

        it("saves the other quality ranks, and counts them in the breakdown", function()
            local ranked = Slot(THREAD, 3, BASIC)
            ranked.reagents[2] = { itemID = 21 }
            local addon, settings, seen = Run({
                slots = { Slot(BOLT, 1, BASIC) }, names = { [THREAD] = "Thread", [BOLT] = "Bolt" },
                counts = { [THREAD] = 1, [21] = 1 }, recipes = { [5] = Recipe(BOLT, { ranked }) },
                settings = { list = { { recipeID = 1, count = 1, name = "Saved" } } },
            })
            ListUpdate(seen)
            assert.same({ { id = THREAD, qty = 3, otherRanks = { 21 } } }, settings.materials.recipes[BOLT].reagents)
            addon.HandleMaterialsCommand("list", "")
            assert.equals("  Thread: need 3, have 2, short 1", addon.messages[2])
        end)

        it("expands an indexed reagent in the breakdown", function()
            local addon, _, seen = Run({
                slots = { Slot(BOLT, 2, BASIC) }, names = { [THREAD] = "Thread", [BOLT] = "Bolt" },
                recipes = { [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }) },
                settings = { list = { { recipeID = 1, count = 1, name = "Saved" } } },
            })
            ListUpdate(seen)
            addon.HandleMaterialsCommand("list", "")
            assert.same({ "Craft list:", "  Thread: need 6, have 0, short 6", "  Craft 2 x Bolt",
                "  Craft 1 x Saved" }, addon.messages)
        end)

        it("counts crafts, and adds the items made when a craft makes more than one", function()
            local addon, _, seen = Run({
                slots = { Slot(BOLT, 5, BASIC) }, names = { [THREAD] = "Thread", [BOLT] = "Bolt" },
                recipes = { [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }, { quantityMin = 2, quantityMax = 2 }) },
                settings = { list = { { recipeID = 1, count = 1, name = "Saved" } } },
            })
            local GetSchematic = _G.C_TradeSkillUI.GetRecipeSchematic
            _G.C_TradeSkillUI.GetRecipeSchematic = function(id, ...)
                local schematic = GetSchematic(id, ...)
                if id == 1 then schematic.quantityMin, schematic.quantityMax = 5, 6 end
                return schematic
            end
            ListUpdate(seen)
            addon.HandleMaterialsCommand("list", "")
            assert.same({ "Craft list:", "  Thread: need 9, have 0, short 9", "  Craft 3 x Bolt (makes 6)",
                "  Craft 1 x Saved (makes 5)", "  Some yields vary; the minimum is assumed." }, addon.messages)
        end)
    end)

    describe("ProfessionUsing", function()
        local NAMES = { [7] = "Tailoring", [9] = "Alchemy" }
        local api = { GetProfessionInfoBySkillLineID = function(id) return { professionName = NAMES[id] } end }
        local function Saved(profession, ...) return { recipeID = 5, profession = profession, reagents = { ... } } end

        it("names the profession, for other quality ranks too, and nil for an unused item", function()
            local addon = Setup({ api = api, settings = { recipes = {
                [BOLT] = Saved(7, { id = THREAD, qty = 1, otherRanks = { DUST } }) } } })
            assert.equals("Tailoring", addon.Materials.ProfessionUsing(THREAD))
            assert.equals("Tailoring", addon.Materials.ProfessionUsing(DUST))
            assert.is_nil(addon.Materials.ProfessionUsing(BOLT))
        end)

        it("always picks the same one of two professions", function()
            local addon = Setup({ api = api, settings = { recipes = {
                [BOLT] = Saved(9, { id = THREAD, qty = 1 }), [TOOL] = Saved(7, { id = THREAD, qty = 1 }) } } })
            assert.equals("Tailoring", addon.Materials.ProfessionUsing(THREAD))
        end)

        it("answers from the saved recipes while the module is off", function()
            local addon = Setup({ api = api, settings = { enabled = false, recipes = {
                [BOLT] = Saved(7, { id = THREAD, qty = 1 }) } } })
            assert.equals("Tailoring", addon.Materials.ProfessionUsing(THREAD))
        end)

        it("returns nil without the professions API or before init", function()
            local addon = Setup({ noAPI = true, settings = { recipes = { [BOLT] = Saved(7, { id = THREAD, qty = 1 }) } } })
            assert.is_nil(addon.Materials.ProfessionUsing(THREAD))
            local fresh = helpers.FakeAddon()
            helpers.LoadMaterials(fresh)
            assert.is_nil(fresh.Materials.ProfessionUsing(THREAD))
        end)

        it("knows a recipe learned later and tells its listeners", function()
            local restoreHandler = helpers.SaveGlobals({ "geterrorhandler" })
            _G.geterrorhandler = function() return error end
            local known = {}
            local addon, _, seen = Setup({ api = api, recipes = known, profession = 7 })
            local told = 0
            addon.Materials.OnRecipesChanged(function() told = told + 1 end)
            assert.is_nil(addon.Materials.ProfessionUsing(THREAD))
            known[5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) })
            for _ = 1, 2 do
                seen.events.Fire("TRADE_SKILL_LIST_UPDATE")
                seen.timer.Flush()
            end
            restoreHandler()
            assert.equals("Tailoring", addon.Materials.ProfessionUsing(THREAD))
            assert.equals(1, told)
        end)
    end)

    describe("unsupported client", function()
        local function Panels(seen)
            return #seen.ui.Find({ kind = "Frame", parent = seen.frame, template = "BackdropTemplate" })
        end

        it("shows the panel when every function is there", function()
            local _, _, seen = Run({ window = true })
            assert.equals(1, Panels(seen))
        end)

        for _, missing in ipairs({ true, "GetAllRecipeIDs", "GetRecipeInfo", "GetRecipeSchematic", "GetBaseProfessionInfo" }) do
            local what = missing == true and "C_TradeSkillUI" or missing
            it("raises no error, indexes nothing and shows no panel without " .. what, function()
                local addon, settings, seen = Run({
                    noAPI = missing, window = true, recipes = { [5] = Recipe(BOLT, { Slot(THREAD, 3, BASIC) }) },
                    settings = { list = { { recipeID = 1, count = 1, name = "Saved" } } },
                })
                addon.HandleMaterialsCommand("off", "")
                addon.HandleMaterialsCommand("on", "")
                ListUpdate(seen)
                addon.HandleMaterialsCommand("list", "")
                assert.equals("no reagents found for the craft list.", addon.messages[3])
                assert.same({}, settings.materials.recipes)
                assert.equals(0, Panels(seen))
            end)
        end
    end)

    describe("settings", function()
        it("Set stores a boolean", function()
            local addon, settings = Run()
            addon.Materials.Set("countBank", nil)
            assert.is_false(settings.materials.countBank)
            addon.Materials.Set("countBank", 1)
            assert.is_true(settings.materials.countBank)
        end)

        it("mats panel flips the panel setting, as Set does", function()
            local addon, settings = Run()
            addon.HandleMaterialsCommand("panel", "")
            assert.is_false(settings.materials.showPanel)
            addon.Materials.Set("showPanel", true)
            assert.is_true(settings.materials.showPanel)
        end)

        it("ResetDefaults turns the options back on and keeps the recipes and the craft list", function()
            local recipe = { recipeID = 7, yield = 1, reagents = {} }
            local addon, settings = Run({ settings = { enabled = false, countBank = false, recipes = { [BOLT] = recipe },
                list = { { recipeID = 1, count = 2 } } } })
            addon.Materials.ResetDefaults()
            assert.is_true(settings.materials.enabled)
            assert.is_true(settings.materials.countBank)
            assert.same({ [BOLT] = recipe }, settings.materials.recipes)
            assert.same({ { recipeID = 1, count = 2 } }, settings.materials.list)
        end)

        it("an unknown word prints the usage", function()
            local addon = Run()
            addon.HandleMaterialsCommand("bogus", "")
            assert.truthy(addon.messages[1]:find(addon.Materials.Usage, 1, true))
        end)
    end)

    describe("craft list", function()
        it("sanitizes the saved list on load", function()
            local _, settings = Run({ settings = { list = {
                { recipeID = 1, count = 2.5, name = "Saved" }, "junk", { recipeID = 1, count = 1 },
            } } })
            assert.same({ { recipeID = 1, count = 3, name = "Saved" } }, settings.materials.list)
        end)

        it("starts an empty list when none is saved", function()
            local _, settings = Run()
            assert.same({}, settings.materials.list)
        end)

        it("mats list says when the list is empty", function()
            local addon = Run()
            addon.HandleMaterialsCommand("list", "")
            assert.equals("the craft list is empty; select a recipe and use /espiutils mats add [count].",
                addon.messages[1])
        end)

        it("mats list prints the combined breakdown", function()
            local addon = Run({
                slots = { Slot(DUST, 4, BASIC) }, names = { [DUST] = "Dust" }, counts = { [DUST] = 1 },
                settings = { list = { { recipeID = 1, count = 2, name = "Saved" } } },
            })
            addon.HandleMaterialsCommand("list", "")
            assert.same({ "Craft list:", "  Dust: need 8, have 1, short 7", "  Craft 2 x Saved" }, addon.messages)
        end)

        it("mats list says when no entry can be read", function()
            local addon = Run({ noSchematic = true, settings = { list = { { recipeID = 1, count = 1 } } } })
            addon.HandleMaterialsCommand("list", "")
            assert.same({ "no reagents found for the craft list." }, addon.messages)
        end)

        it("mats clear empties the saved list in place", function()
            local addon, settings = Run({ settings = { list = { { recipeID = 1, count = 1 } } } })
            local list = settings.materials.list
            addon.HandleMaterialsCommand("clear", "")
            assert.equals(list, settings.materials.list)
            assert.same({}, list)
            assert.same({ "craft list cleared." }, addon.messages)
        end)

        it("mats status counts the craft list", function()
            local addon = Run({ settings = { list = { { recipeID = 1, count = 1 }, { recipeID = 2, count = 1 } } } })
            addon.HandleMaterialsCommand("status", "")
            assert.truthy(addon.messages[1]:find("0 recipes known, 2 on the craft list.", 1, true))
        end)
    end)
end)
