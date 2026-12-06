-- Unit specs for the Raw Materials breakdown in Materials.lua, run with: busted spec/materials_spec.lua
-- Materials.lua is loaded fresh per test with WoW stubs; Compute is reached through the
-- EspiUtils.Materials._test seam, which only exists when __materialsTest is set first.

local GLOBALS = { "C_TradeSkillUI", "C_Item", "C_Timer", "CreateFrame", "Enum", "ProfessionsFrame",
    "InCombatLockdown" }

-- Item IDs used throughout.
local TOP, BOLT, THREAD = 100, 10, 20
local PLAYER_PROF = 1

-- opts: recipes (outputItemID -> index entry), top (reagents of recipe 1 as { {id, qty} }),
-- owned (itemID -> count), names (itemID -> name), settings (overrides for the materials db),
-- profession (what the open profession reports)
local saved = {}
local function Setup(opts)
    local owned = opts.owned or {}
    local names = opts.names or {}
    local slots = {}
    for _, r in ipairs(opts.top) do
        slots[#slots + 1] = { reagents = { { itemID = r[1] } }, quantityRequired = r[2], reagentType = 1 }
    end

    _G.Enum = { CraftingReagentType = { Modifying = 2, Finishing = 3 } }
    _G.ProfessionsFrame = nil
    _G.InCombatLockdown = function() return false end
    _G.C_Timer = { After = function() end }
    _G.C_Item = {
        GetItemNameByID = function(id) return names[id] end,
        RequestLoadItemDataByID = function() end,
        GetItemCount = function(id) return owned[id] end,
    }
    _G.C_TradeSkillUI = {
        GetAllRecipeIDs = function() return {} end,
        GetRecipeInfo = function(id) return { name = "Recipe " .. id, learned = true } end,
        GetRecipeSchematic = function(id)
            if id == 1 then return { outputItemID = TOP, reagentSlotSchematics = slots } end
        end,
        GetBaseProfessionInfo = function() return { professionID = opts.profession or PLAYER_PROF } end,
    }
    _G.CreateFrame = function()
        local f = {}
        function f.SetScript() end
        function f.RegisterEvent() end
        function f.UnregisterAllEvents() end
        return f
    end

    local addon = {
        __materialsTest = true,
        Printer = function() return function() end end,
        SubTable = function(store, key)
            store[key] = store[key] or {}
            return store[key]
        end,
        ApplyDefaults = function(db, defaults)
            for k, v in pairs(defaults) do
                if db[k] == nil then db[k] = v end
            end
        end,
    }
    assert(loadfile("Materials.lua"))("EspiUtils", addon)
    local settings = { materials = { recipes = opts.recipes or {} } }
    for k, v in pairs(opts.settings or {}) do settings.materials[k] = v end
    addon.InitializeMaterials(settings)
    return addon.Materials._test
end

local function Entry(recipeID, yield, reagents, extra)
    local e = { recipeID = recipeID, yield = yield, reagents = reagents, profession = PLAYER_PROF }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

-- Row and step lookups by item ID.
local function RowOf(result, id)
    for _, row in ipairs(result.raw) do if row.id == id then return row end end
end
local function StepOf(result, id)
    for _, step in ipairs(result.steps) do if step.id == id then return step end end
end

-- Top recipe 1 needs 5 bolts; a bolt recipe makes 2 from 3 thread.
local function BoltRecipes()
    return { [BOLT] = Entry(2, 2, { { id = THREAD, qty = 3 } }) }
end
local function BoltSetup(extra)
    local opts = { recipes = BoltRecipes(), top = { { BOLT, 5 } } }
    for k, v in pairs(extra or {}) do opts[k] = v end
    return Setup(opts)
end

describe("Materials Compute", function()
    before_each(function()
        for _, name in ipairs(GLOBALS) do saved[name] = _G[name] end
    end)
    after_each(function()
        for _, name in ipairs(GLOBALS) do _G[name] = saved[name] end
    end)

    it("is not exposed without the spec flag", function()
        _G.C_TradeSkillUI = nil
        local addon = { Printer = function() return function() end end }
        _G.CreateFrame = function() return { SetScript = function() end } end
        assert(loadfile("Materials.lua"))("EspiUtils", addon)
        assert.is_nil(addon.Materials._test)
    end)

    it("returns nil when the recipe has no schematic", function()
        local t = BoltSetup()
        assert.is_nil(t.Compute(999, 1))
    end)

    it("expands an unowned intermediate to raw mats with one craft step", function()
        local t = BoltSetup()
        local result = t.Compute(1, 1)
        assert.equals(1, #result.raw)
        local thread = RowOf(result, THREAD)
        assert.equals(9, thread.need) -- ceil(5 / 2) = 3 crafts x 3 thread
        assert.equals(9, thread.short)
        assert.is_nil(RowOf(result, BOLT))
        assert.equals(1, #result.steps)
        assert.same({ id = BOLT, crafts = 3, yield = 2 }, result.steps[1])
        assert.equals("Recipe 1", result.name)
        assert.equals(1, result.count)
    end)

    it("scales by the craft count", function()
        local t = BoltSetup()
        local result = t.Compute(1, 2)
        assert.equals(5, StepOf(result, BOLT).crafts) -- 10 bolts -> 5 crafts
        assert.equals(15, RowOf(result, THREAD).need)
    end)

    it("uses fully owned intermediates: own row, no craft, no raw mats", function()
        local t = BoltSetup({ owned = { [BOLT] = 10 } })
        local result = t.Compute(1, 1)
        assert.equals(1, #result.raw)
        local bolt = RowOf(result, BOLT)
        assert.equals(5, bolt.need)
        assert.equals(10, bolt.have)
        assert.equals(0, bolt.short)
        assert.is_nil(RowOf(result, THREAD))
        assert.equals(0, #result.steps)
    end)

    it("crafts only the remainder of a partly owned intermediate", function()
        local t = BoltSetup({ owned = { [BOLT] = 2 } })
        local result = t.Compute(1, 1)
        local bolt = RowOf(result, BOLT)
        assert.equals(2, bolt.need) -- only the bag part
        assert.equals(0, bolt.short)
        -- 3 bolts left at yield 2 -> 2 crafts -> 6 thread
        assert.equals(6, RowOf(result, THREAD).need)
        assert.equals(1, #result.steps)
        assert.equals(2, result.steps[1].crafts)
    end)

    it("gives no intermediate row when owned is 0", function()
        local t = BoltSetup({ owned = { [BOLT] = 0 } })
        local result = t.Compute(1, 1)
        assert.is_nil(RowOf(result, BOLT))
        assert.equals(9, RowOf(result, THREAD).need)
    end)

    it("treats a nil owned count as 0", function()
        local t = BoltSetup({ owned = {} })
        assert.is_nil(RowOf(t.Compute(1, 1), BOLT))
    end)

    it("ignores owned intermediates when useIntermediates is off", function()
        local t = BoltSetup({ owned = { [BOLT] = 10 }, settings = { useIntermediates = false } })
        local result = t.Compute(1, 1)
        assert.is_nil(RowOf(result, BOLT))
        assert.equals(9, RowOf(result, THREAD).need)
        assert.equals(3, StepOf(result, BOLT).crafts)
    end)

    describe("an intermediate reached by two reagents", function()
        -- A (x1) needs 2 bolts, B (x1) needs 3 bolts; bolts are made 2 per craft from 3 thread.
        local A, B = 11, 12
        local function TwoPaths(owned)
            return Setup({
                recipes = {
                    [BOLT] = Entry(2, 2, { { id = THREAD, qty = 3 } }),
                    [A] = Entry(3, 1, { { id = BOLT, qty = 2 } }),
                    [B] = Entry(4, 1, { { id = BOLT, qty = 3 } }),
                },
                top = { { A, 1 }, { B, 1 } },
                owned = { [BOLT] = owned },
            })
        end

        it("drains the owned pool once and sums both takes", function()
            local result = TwoPaths(4).Compute(1, 1)
            local bolt = RowOf(result, BOLT)
            assert.equals(4, bolt.need)  -- 2 from A + 2 left for B, not 2 + 3
            assert.equals(0, bolt.short)
            -- B still lacks 1 bolt -> 1 craft -> 3 thread
            assert.equals(3, RowOf(result, THREAD).need)
            assert.equals(1, StepOf(result, BOLT).crafts)
        end)

        it("merges the craft steps into one row with summed crafts", function()
            local result = TwoPaths(0).Compute(1, 1)
            assert.is_nil(RowOf(result, BOLT))
            local bolts = 0
            for _, step in ipairs(result.steps) do if step.id == BOLT then bolts = bolts + 1 end end
            assert.equals(1, bolts)
            -- ceil(2/2) + ceil(3/2) = 1 + 2 crafts -> 9 thread
            assert.equals(3, StepOf(result, BOLT).crafts)
            assert.equals(9, RowOf(result, THREAD).need)
        end)

        it("lists intermediates before the recipes that use them", function()
            local result = TwoPaths(0).Compute(1, 1)
            assert.equals(BOLT, result.steps[1].id)
            assert.equals(3, #result.steps)
        end)
    end)

    describe("recursion limits", function()
        it("stops at a cycle and lands the repeated item as a raw row", function()
            local X, Y = 40, 41
            local t = Setup({
                recipes = {
                    [X] = Entry(2, 1, { { id = Y, qty = 1 } }),
                    [Y] = Entry(3, 1, { { id = X, qty = 1 } }),
                },
                top = { { X, 1 } },
            })
            local result = t.Compute(1, 1)
            assert.equals(1, #result.raw)
            assert.equals(X, result.raw[1].id)
            assert.equals(1, result.raw[1].need)
            assert.equals(2, #result.steps)
            assert.equals(Y, result.steps[1].id)
            assert.equals(X, result.steps[2].id)
        end)

        it("treats the recipe being computed as raw for its own output", function()
            local t = Setup({
                recipes = { [TOP] = Entry(1, 1, { { id = THREAD, qty = 1 } }) },
                top = { { TOP, 2 } },
            })
            local result = t.Compute(1, 1)
            assert.equals(1, #result.raw)
            assert.equals(TOP, result.raw[1].id)
            assert.equals(0, #result.steps)
        end)

        it("stops past MAX_DEPTH and lands that item as a raw row", function()
            -- chain 51 -> 52 -> ... each needing one of the next; 51 is expanded at depth 1.
            local recipes = {}
            for i = 51, 70 do recipes[i] = Entry(100 + i, 1, { { id = i + 1, qty = 1 } }) end
            local t = Setup({ recipes = recipes, top = { { 51, 1 } } })
            local result = t.Compute(1, 1)
            local stop = 50 + t.MAX_DEPTH + 1 -- the item that would be at depth MAX_DEPTH + 1
            assert.equals(1, #result.raw)
            assert.equals(stop, result.raw[1].id)
            assert.equals(t.MAX_DEPTH, #result.steps)
            assert.is_nil(StepOf(result, stop))
        end)
    end)

    describe("expandOthers", function()
        local OTHER = 99
        local function Other(settings)
            return Setup({
                recipes = { [BOLT] = Entry(2, 2, { { id = THREAD, qty = 3 } }, { profession = OTHER }) },
                top = { { BOLT, 5 } },
                settings = settings,
            })
        end

        it("treats another profession's recipe as raw when off", function()
            local result = Other({ expandOthers = false }).Compute(1, 1)
            assert.equals(1, #result.raw)
            assert.equals(5, RowOf(result, BOLT).need)
            assert.equals(0, #result.steps)
        end)

        it("expands it when on", function()
            local result = Other({ expandOthers = true }).Compute(1, 1)
            assert.is_nil(RowOf(result, BOLT))
            assert.equals(9, RowOf(result, THREAD).need)
        end)

        it("still expands same-profession recipes when off", function()
            local t = BoltSetup({ settings = { expandOthers = false } })
            assert.equals(9, RowOf(t.Compute(1, 1), THREAD).need)
        end)

        it("expands recipes with no recorded profession when off", function()
            local t = Setup({
                recipes = { [BOLT] = Entry(2, 2, { { id = THREAD, qty = 3 } }, { profession = false }) },
                top = { { BOLT, 5 } },
                settings = { expandOthers = false },
            })
            assert.equals(9, RowOf(t.Compute(1, 1), THREAD).need)
        end)
    end)

    it("sorts short descending, then by name", function()
        local t = Setup({
            recipes = {},
            top = { { 61, 2 }, { 62, 2 }, { 63, 2 }, { 64, 3 } },
            owned = { [62] = 2, [63] = 5, [64] = 1 },
            names = { [61] = "Zeta", [62] = "Beta", [63] = "Alpha", [64] = "Mid" },
        })
        local result = t.Compute(1, 1)
        local order = {}
        for _, row in ipairs(result.raw) do order[#order + 1] = row.name .. ":" .. row.short end
        assert.same({ "Mid:2", "Zeta:2", "Alpha:0", "Beta:0" }, order)
    end)

    it("falls back to item:<id> for unloaded names", function()
        local t = Setup({ recipes = {}, top = { { 61, 1 } } })
        assert.equals("item:61", t.Compute(1, 1).raw[1].name)
    end)

    it("flags varies when a used recipe has a variable yield", function()
        local t = Setup({
            recipes = { [BOLT] = Entry(2, 2, { { id = THREAD, qty = 3 } }, { varies = true }) },
            top = { { BOLT, 5 } },
        })
        assert.is_true(t.Compute(1, 1).varies)
        assert.is_false(BoltSetup().Compute(1, 1).varies)
    end)
end)
