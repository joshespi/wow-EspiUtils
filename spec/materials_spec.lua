-- Unit specs for the pure Raw Materials breakdown in MaterialsCore.lua, run with: busted spec/materials_spec.lua
-- The core takes its data as plain tables and functions, so no WoW stubs are needed.

local helpers = require("helpers")

-- Item IDs used throughout.
local TOP, BOLT, THREAD = 100, 10, 20
local PLAYER_PROF = 1

-- opts: recipes (outputItemID -> index entry), top (reagents of recipe 1 as { {id, qty} }),
-- owned (itemID -> count), names (itemID -> name), settings (overrides for the materials db),
-- profession (what the open profession reports), recipeName (replaces the recipe name source)
local function Setup(opts)
    local owned = opts.owned or {}
    local names = opts.names or {}
    local top = {}
    for _, r in ipairs(opts.top) do top[#top + 1] = { id = r[1], qty = r[2] } end

    local settings = { useIntermediates = true, expandOthers = true }
    for k, v in pairs(opts.settings or {}) do settings[k] = v end

    local src = {
        recipes = opts.recipes or {},
        settings = settings,
        profession = opts.profession or PLAYER_PROF,
        reagents = function(id) if id == 1 then return top end end,
        recipeName = opts.recipeName or function(id) return "Recipe " .. id end,
        owned = function(id) return owned[id] or 0 end,
        itemName = function(id) return names[id] or ("item:" .. id) end,
    }
    local addon = {}
    assert(loadfile("MaterialsCore.lua"))("EspiUtils", addon)
    local core = addon.MaterialsCore
    return {
        MAX_DEPTH = core.MAX_DEPTH,
        Compute = function(recipeID, count) return core.Compute(src, recipeID, count) end,
    }
end

local function Entry(recipeID, yield, reagents, extra)
    local e = { recipeID = recipeID, yield = yield, reagents = reagents, profession = PLAYER_PROF }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

local RowOf, StepOf = helpers.RowOf, helpers.StepOf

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

    it("falls back to recipe <id> when the recipe name can't be read", function()
        local t = Setup({ recipes = {}, top = { { 61, 1 } }, recipeName = function() end })
        assert.equals("recipe 1", t.Compute(1, 1).name)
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
